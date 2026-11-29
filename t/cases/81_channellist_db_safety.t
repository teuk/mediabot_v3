use strict;
use warnings;
use Test::More;
use Mediabot::ChannelCommands ();

{
    package MB1449::Context;
    sub bot { return $_[0]{bot} }
    sub nick { return 'Caller' }
    sub message { return undef }
    sub require_level { return $_[1] eq 'Master' && $_[0]{authorized} }

    package MB1449::Logger;
    sub log { push @{$_[0]{messages}}, $_[2]; return 1 }

    package MB1449::DB;
    sub prepare {
        my ($self, $sql) = @_;
        push @{$self->{queries}}, $sql;
        die "prepare exception\n" if $self->{failure} eq 'prepare_die';
        return undef if $self->{failure} eq 'prepare_return';
        return $self->{statement};
    }

    package MB1449::Statement;
    sub execute {
        my ($self) = @_;
        die "execute exception\n" if $self->{failure} eq 'execute_die';
        return $self->{failure} ne 'execute_return';
    }
    sub fetchrow_hashref {
        my ($self) = @_;
        return shift @{$self->{rows}} if @{$self->{rows}};
        die "fetch exception\n" if $self->{failure} eq 'fetch_die';
        $self->{err} = 1 if $self->{failure} eq 'fetch_return';
        return undef;
    }
    sub err { return $_[0]{err} }
    sub finish {
        my ($self) = @_;
        $self->{finished}++;
        $self->{err} = undef;
        return 1;
    }
}

sub run_chanlist {
    my ($failure, $rows, %opts) = @_;
    my $statement = bless {
        failure => $failure, rows => [@$rows], finished => 0,
    }, 'MB1449::Statement';
    my $db = bless {
        failure => $failure, statement => $statement, queries => [],
    }, 'MB1449::DB';
    my $logger = bless {messages => []}, 'MB1449::Logger';
    my $ctx = bless {
        bot => {dbh => $opts{no_db} ? undef : $db, logger => $logger},
        authorized => !$opts{unauthorized},
    }, 'MB1449::Context';
    my (@notices, @audit);
    no warnings qw(redefine once);
    local *Mediabot::ChannelCommands::botNotice = sub {
        push @notices, [$_[1], $_[2], $statement->{finished}];
        return 1;
    };
    local *Mediabot::ChannelCommands::logBot = sub {
        push @audit, $_[3];
        return 1;
    };
    my $ok = eval { Mediabot::ChannelCommands::channelList_ctx($ctx); 1 };
    return {
        ok => $ok ? 1 : 0, notices => \@notices, audit => \@audit,
        finished => $statement->{finished}, queried => $db->{queries},
        logs => $logger->{messages},
    };
}

my $row = {name => '#alpha', nbUsers => 2, chansets => 'AI,Quotes'};
for my $phase (qw(prepare execute fetch)) {
    for my $mode (qw(return die)) {
        my $expected_finish = $phase eq 'prepare' ? 0 : 1;
        my $result = run_chanlist("${phase}_$mode", [$row]);
        is_deeply(
            [@$result{qw(ok notices finished audit)}],
            [1, [['Caller', 'Internal error (query failed).', $expected_finish]], $expected_finish, []],
            "$phase $mode reports the database error once without a partial list or success audit",
        );
        like($result->{logs}[0] // '', qr/channelList_ctx\(\).*SQL $phase error/,
            "$phase $mode identifies the failing database operation");
    }
}

my $failed_first_fetch = run_chanlist('fetch_return', []);
is_deeply($failed_first_fetch->{notices}, [['Caller', 'Internal error (query failed).', 1]],
    'an error before the first row cannot be reported as an empty channel registry');

my $empty = run_chanlist('', []);
is_deeply([@$empty{qw(ok notices finished audit)}],
    [1, [['Caller', 'No channel registered.', 1]], 1, ['chanlist']],
    'a clean empty cursor still returns the established empty message');

my $listed = run_chanlist('', [$row, {name => '#beta'}]);
is_deeply([@$listed{qw(ok notices finished audit)}], [
    1, [
        ['Caller', 'Registered channels: 2 result(s)', 1],
        ['Caller', 'chanlist[01/01]: #alpha(2)[+AI,+Quotes] #beta(0)', 1],
    ], 1, ['chanlist'],
], 'complete results retain the count, formatting, ordering and private pagination');
like($listed->{queried}[0], qr/FROM CHANNEL C\s+LEFT JOIN USER_CHANNEL UC ON UC\.id_channel = C\.id_channel/,
    'channel enumeration counts users against the existing channel registry');

my $offline = run_chanlist('', [], no_db => 1);
is_deeply($offline->{notices}, [['Caller', 'Internal error (DB unavailable).', 0]],
    'an absent database handle still has its dedicated error');

my $denied = run_chanlist('', [$row], unauthorized => 1);
is_deeply([@$denied{qw(queried notices)}], [[], []],
    'a caller without Master access never reaches the query');

done_testing;
