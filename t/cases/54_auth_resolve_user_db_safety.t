# t/cases/54_auth_resolve_user_db_safety.t
# =============================================================================
# Exercise Auth::_resolve_user through DBI and interrupted statement reads.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use DBI;
use Mediabot::Auth ();

{
    package MB1710::Log;
    sub log { push @{$_[0]}, $_[2] }

    package MB1710::User;
    sub id { $_[0]{id} }
    sub nickname { $_[0]{nickname} }

    package MB1710::DB;
    sub prepare {
        my ($db,$sql) = @_;
        my $kind = $sql =~ /FROM USER_HOSTMASK/ ? 'masks' : 'user';
        push @{$db->{queries}}, $kind;
        my $fault = $db->{kind} eq $kind ? $db->{fault} : '';
        die "private diagnostic\n" if $fault eq 'prepare_die';
        return undef if $fault eq 'prepare';
        return bless {db=>$db, fault=>$fault, seen=>0}, 'MB1710::Statement';
    }

    package MB1710::Statement;
    sub execute {
        my ($self) = @_;
        die "private diagnostic\n" if $self->{fault} eq 'execute_die';
        return $self->{fault} ne 'execute';
    }
    sub fetchrow_hashref {
        my ($self) = @_;
        die "private diagnostic\n" if $self->{fault} eq 'fetch_die';
        $self->{err} = 1 if $self->{fault} eq 'fetch';
        return undef if $self->{err};
        return {id_user=>7, nickname=>'Example', username=>'#AUTOLOGIN#', auth=>0};
    }
    sub fetchrow_arrayref {
        my ($self) = @_;
        return ['*!ident@one.example'] unless $self->{seen}++;
        die "private diagnostic\n" if $self->{fault} eq 'fetch_die';
        $self->{err} = 1 if $self->{fault} eq 'fetch';
        return undef;
    }
    sub err { $_[0]{err} }
    sub finish {
        my ($self) = @_;
        ++$self->{db}{finished};
        $self->{err} = 0;
        die "private diagnostic\n" if $self->{fault} eq 'finish_die';
        return $self->{fault} ne 'finish';
    }
}

return sub {
    my ($assert) = @_;
    my $log = bless [], 'MB1710::Log';
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:', '', '',
        {RaiseError=>1, PrintError=>0, AutoCommit=>1});
    $db->do('CREATE TABLE USER(id_user INTEGER PRIMARY KEY,nickname TEXT,username TEXT,auth INTEGER)');
    $db->do('CREATE TABLE USER_HOSTMASK(id_user_hostmask INTEGER PRIMARY KEY,id_user INTEGER,hostmask TEXT)');
    $db->do("INSERT INTO USER VALUES(7,'Example','example',0)");
    my $auth = Mediabot::Auth->new(dbh=>$db,logger=>$log);
    my ($absent,$missing) = $auth->_resolve_user('Absent');
    $assert->ok(!defined($absent) && $missing eq 'not_found:scalar_nick:Absent',
        'only a successful empty user read reports not found');
    my ($empty,$err) = $auth->_resolve_user(7);
    $assert->ok(!defined($err) && $empty->{hostmasks} eq '', 'a confirmed empty mask list is valid');
    $db->do('INSERT INTO USER_HOSTMASK VALUES(2,7,?),(1,7,?)',undef,'second','first');
    for my $input (7,'Example',bless({id=>7},'MB1710::User'),bless({nickname=>'Example'},'MB1710::User')) {
        my ($row,$error) = $auth->_resolve_user($input);
        $assert->ok(!defined($error) && $row->{id_user} == 7 && $row->{hostmasks} eq 'first,second',
            'scalar and object lookups preserve mask order');
    }

    for my $kind (qw(user masks)) {
        for my $fault (qw(prepare prepare_die execute execute_die fetch fetch_die finish finish_die)) {
            my $fake = bless {kind=>$kind,fault=>$fault,queries=>[],finished=>0},'MB1710::DB';
            my ($row,$error) = $auth->_resolve_user(7,$fake);
            (my $stage = $fault) =~ s/_die$//;
            my $label = $kind eq 'user' ? 'scalar_id:7' : 'hostmasks';
            $assert->ok(!defined($row) && $error eq $stage . "_failed:$label",
                "$kind $fault discards the whole result and reports the failed step");
            my $queries = $kind eq 'user' ? 1 : 2;
            $assert->is(scalar @{$fake->{queries}},$queries,"$kind $fault stops without replay");
            $assert->is($fake->{finished},$queries - ($stage eq 'prepare' ? 1 : 0),
                "$kind $fault finishes each prepared statement once");
        }
    }
    my $partial = bless {kind=>'masks',fault=>'fetch',queries=>[],finished=>0},'MB1710::DB';
    {
        local $auth->{dbh} = $partial;
        my ($ok,$reason) = $auth->maybe_autologin(7,'Example!ident@one.example');
        $assert->ok(!$ok && $reason eq 'resolve_user_failed: fetch_failed:hostmasks'
            && join(',',@{$partial->{queries}}) eq 'user,masks',
            'a matching first mask cannot trigger an update after a late fetch error');
        my ($ready) = $auth->_resolve_user($empty);
        $assert->ok($ready == $empty && @{$partial->{queries}} == 2,
            'materialized rows still bypass SQL');
    }
    my ($again,$recovery) = $auth->_resolve_user(7);
    $assert->ok(!defined($recovery) && $again->{hostmasks} eq 'first,second',
        'a later request can use the current connection');
    $assert->ok(!grep(/private diagnostic/, @$log), 'database exception text stays out of logs');
    $db->disconnect;
};
