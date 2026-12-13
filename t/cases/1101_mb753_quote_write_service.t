# MB753 — quote mutations stay bounded, channel-scoped and core-authorized.

use strict;
use warnings;
use utf8;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..";
}

{
    package T1101::DBH;
    sub new {
        bless { plans => [], sql => [], binds => [], last_id => 77 }, shift;
    }
    sub plan { push @{ $_[0]{plans} }, $_[1]; $_[0] }
    sub prepare {
        my ($self, $sql) = @_;
        push @{ $self->{sql} }, $sql;
        my $plan = shift @{ $self->{plans} } || { rows => [] };
        return undef if $plan->{prepare_fail};
        return T1101::STH->new($self, $plan);
    }
    sub last_insert_id { $_[0]{last_id} }
}

{
    package T1101::STH;
    sub new {
        my ($class, $dbh, $plan) = @_;
        bless { dbh => $dbh, plan => $plan, at => 0 }, $class;
    }
    sub execute {
        my ($self, @bind) = @_;
        push @{ $self->{dbh}{binds} }, \@bind;
        return 0 if $self->{plan}{execute_fail};
        return $self->{plan}{execute_result} // 1;
    }
    sub fetchrow_hashref {
        my ($self) = @_;
        my $row = $self->{plan}{rows}[ $self->{at}++ ];
        return defined($row) ? { %$row } : undef;
    }
    sub err { $_[0]{plan}{err} }
    sub rows {
        my $plan = $_[0]{plan};
        die "private driver detail\n" if $plan->{rows_die};
        return exists $plan->{affected} ? $plan->{affected} : 1;
    }
    sub finish {
        my $plan = $_[0]{plan};
        $plan->{finished}++;
        delete $plan->{err};
        return 1;
    }
}

return sub {
    my ($assert) = @_;
    require Mediabot::Plugin::PrincipalV3;
    require Mediabot::Plugin::QuoteWriteServiceV3;

    my $user = Mediabot::Plugin::PrincipalV3->new(
        authenticated => 1, user_id => 5, account => 'Hermione',
        global_level => 'user', channel_level => 25);
    my $admin = Mediabot::Plugin::PrincipalV3->new(
        authenticated => 1, user_id => 9, account => 'Kingsley',
        global_level => 'administrator', channel_level => 0);
    my $anonymous = Mediabot::Plugin::PrincipalV3->anonymous;

    my $dbh = T1101::DBH->new;
    $dbh->plan({ rows => [] });
    $dbh->plan({ rows => [ { id => 4 } ] });
    $dbh->plan({ rows => [] });
    my @created;
    my $service = Mediabot::Plugin::QuoteWriteServiceV3->new(
        dbh => $dbh, on_created => sub { push @created, { @_ } });

    my $added = $service->add(
        channel => '#test', principal => $user, text => 'Alohomora');
    $assert->is($added->{status}, 'created',
        'bounded add returns a detached created outcome');
    $assert->is($added->{id}, 77, 'inserted identifier is copied');
    $assert->is(join(',', @{ $dbh->{binds}[0] }), '#test,Alohomora',
        'duplicate lookup binds channel and literal text');
    $assert->is(join(',', @{ $dbh->{binds}[2] }), '4,5,Alohomora',
        'insert receives only core channel and principal author ids');
    $assert->is($created[0]{account}, 'Hermione',
        'post-create hook receives bounded attribution, not a user object');

    $dbh->plan({ rows => [ { id => 77 } ] });
    my $duplicate = $service->add(
        channel => '#test', principal => $anonymous, text => 'Alohomora');
    $assert->is($duplicate->{status}, 'duplicate',
        'duplicate add is idempotent and performs no insert');

    $dbh->{last_id} = 78;
    $dbh->plan({ rows => [] });
    $dbh->plan({ rows => [ { id => 4 } ] });
    $dbh->plan({ rows => [] });
    my $anonymous_add = $service->add(
        channel => '#test', principal => $anonymous,
        text => 'Anonymous Patronus');
    $assert->is($anonymous_add->{status}, 'created',
        'anonymous add stays supported through the bounded service');
    $assert->ok(!defined($dbh->{binds}[-1][1]),
        'anonymous insert binds SQL NULL instead of a fake USER id zero');
    $assert->ok(!defined($created[-1]{author_id}),
        'post-create attribution preserves the anonymous NULL identity');

    $dbh->plan({ rows => [
        { id => 77, author_id => 5, channel_id => 4 } ] });
    $dbh->plan({ rows => [] });
    my $deleted = $service->delete(
        channel => '#test', principal => $user, id => 77,
        delete_level => 100);
    $assert->is($deleted->{status}, 'deleted',
        'quote author may delete the exact channel-scoped quote');
    $assert->is(join(',', @{ $dbh->{binds}[-1] }), '77,4',
        'delete binds both quote and channel identifiers');

    $dbh->plan({ rows => [
        { id => 88, author_id => 6, channel_id => 4 } ] });
    my $forbidden = $service->delete(
        channel => '#test', principal => $user, id => 88,
        delete_level => 100);
    $assert->is($forbidden->{error}, 'forbidden',
        'unprivileged non-author deletion fails closed');

    $dbh->plan({ rows => [
        { id => 88, author_id => 6, channel_id => 4 } ] });
    $dbh->plan({ rows => [] });
    $assert->is($service->delete(
        channel => '#test', principal => $admin, id => 88,
        delete_level => 100)->{status}, 'deleted',
        'Administrator may delete through the same core policy');

    my $sql_before = scalar @{ $dbh->{sql} };
    $assert->is($service->delete(
        channel => '#test', principal => $anonymous, id => 88,
        delete_level => 100)->{error}, 'unauthorized',
        'anonymous deletion is rejected');
    $assert->is(scalar @{ $dbh->{sql} }, $sql_before,
        'anonymous deletion does not touch the database');

    my $channel_operator = Mediabot::Plugin::PrincipalV3->new(
        authenticated => 1, user_id => 10, account => 'Pomona',
        global_level => 'user', channel_level => 150);
    $dbh->plan({ rows => [
        { id => 90, author_id => 6, channel_id => 4 } ] });
    $dbh->plan({ rows => [] });
    $assert->is($service->delete(
        channel => '#test', principal => $channel_operator, id => 90,
        delete_level => 100)->{status}, 'deleted',
        'configured channel privilege authorizes deletion');

    for my $affected (1, 0) {
        my $plan = { affected => $affected, execute_result => $affected ? 1 : '0E0' };
        my $before = scalar @{ $dbh->{sql} };
        $dbh->plan($plan);
        my $result = $service->recall(channel => '#test', id => 77);
        $assert->ok($result->{ok} && $result->{id} == 77,
            'confirmed recall outcome retains the requested id');
        $assert->is($result->{status}, $affected ? 'recalled' : 'not_found',
            'only a confirmed increment counts as a recall');
        $assert->is(scalar @{ $dbh->{sql} }, $before + 1,
            'the counter uses one statement even when the quote has gone');
        $assert->like($dbh->{sql}[-1], qr/WHERE c\.name = \? AND q\.id_quotes = \?/,
            'the update requires both channel and quote id');
        $assert->is(join(',', @{ $dbh->{binds}[-1] }), '#test,77',
            'recall binds both the policy channel and returned quote id');
        $assert->is($plan->{finished}, 1, 'confirmed recall releases its statement');
    }

    for my $plan (
        { affected => undef }, { affected => -1 }, { affected => 2 },
        { affected => 1, err => 1 }, { affected => 0, err => 1 },
        { rows_die => 1 }, { execute_fail => 1 },
    ) {
        my $before = scalar @{ $dbh->{sql} };
        $dbh->plan($plan);
        eval { $service->recall(channel => '#test', id => 77) };
        my $error = $@;
        $assert->is($error, "QuoteWriteServiceV3: data service unavailable\n",
            'an unconfirmed increment yields only the bounded service error');
        $assert->is(scalar @{ $dbh->{sql} }, $before + 1,
            'an uncertain write is never retried');
        $assert->is($plan->{finished}, 1, 'a failed recall releases its statement');
    }

    eval { $service->add(
        channel => '#test', principal => $user, text => "bad\nquote") };
    $assert->like($@ // '', qr/invalid quote text/,
        'control-bearing quote text fails before SQL');
    eval { $service->delete(
        channel => '#test', principal => $user, id => 1,
        delete_level => 501) };
    $assert->like($@ // '', qr/invalid delete level/,
        'out-of-range authorization thresholds fail closed');
};
