#!/usr/bin/env perl
# Only run against the disposable upgrade fixture after the dump comparisons.
use strict;
use warnings;
use DBI;
use IO::Async::Loop;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::DB ();
use Mediabot::Helpers ();
use Mediabot::Channel ();
use Mediabot::Metrics ();

my ($name, $socket) = @ARGV;
die "disposable Debian fixture required\n" unless $ENV{GITHUB_ACTIONS} && $ENV{CI}
    && ($name // '') eq 'mediabot_rc311_upgrade'
    && ($socket // '') eq '/run/mysqld/mysqld.sock';
my $dsn = "DBI:MariaDB:database=$name;mariadb_socket=$socket";
sub connect_fixture {
    return DBI->connect($dsn, 'root', '', {
        AutoCommit => 1, RaiseError => 1, PrintError => 0, mariadb_auto_reconnect => 0,
    });
}

{
    package MB1814::Logger;
    sub log {}
    package MB1814::Owner;
    our @ISA = ('Mediabot::DB');
    # Keep ensure_connected, legacy handle refresh and metrics from production.
    # Substitute the disposable socket and one explicitly failed connection.
    sub _connect {
        my ($self) = @_;
        return if delete $self->{fail_once};
        my $db = main::connect_fixture();
        $db->do('SET SESSION innodb_lock_wait_timeout=1, lock_wait_timeout=1');
        $db->{RaiseError} = 0;
        my $errors = $self->{errors};
        $db->{HandleError} = sub {
            my (undef, $handle) = @_;
            push @$errors, $handle->err;
            return 0;
        };
        return $self->{dbh} = $db;
    }
}

my $peer = connect_fixture();
die "unexpected database" unless $peer->selectrow_array('SELECT DATABASE()') eq $name;
my $loop = IO::Async::Loop->really_new;
my $channel = '#mb1814';
my $nick = 'mb1814';
$peer->do('INSERT INTO CHANNEL (id_channel,name) VALUES (18140,?)',undef,$channel);
my $log = bless {}, 'MB1814::Logger';
my $metrics = Mediabot::Metrics->new(enabled=>1);
my $owner = bless {logger=>$log, errors=>[]}, 'MB1814::Owner';
$owner->set_metrics($metrics);
$owner->_connect;
my $bot = {db=>$owner,logger=>$log,auth=>{},
    channels=>{$channel=>Mediabot::Channel->new({id=>18140,name=>$channel})}};
$owner->bind_legacy_bot($bot);

sub write_event {
    my ($table, $text) = @_;
    if ($table eq 'USER_SEEN') {
        Mediabot::Helpers::updateUserSeen($bot,nick=>$nick,channel=>$channel,last_msg=>$text);
    } else {
        Mediabot::Helpers::logBotAction($bot,undef,'public',$nick,$channel,$text);
    }
}

sub verify {
    my ($table, @expected) = @_;
    my $rows = $peer->selectcol_arrayref($table eq 'USER_SEEN'
        ? 'SELECT last_msg FROM USER_SEEN WHERE nick=?'
        : 'SELECT publictext FROM CHANNEL_LOG WHERE id_channel=18140 AND nick=? ORDER BY id_channel_log',
        undef,$nick);
    die "$table unexpected committed row count" unless @$rows == @expected;
    for my $i (0..$#expected) {
        die "$table wrong payload or order" unless $rows->[$i] eq $expected[$i];
    }
}

my $count = 0;
for my $table (qw(USER_SEEN CHANNEL_LOG)) {
    my $seen = $table eq 'USER_SEEN';
    write_event($table,'before');
    verify($table,'before');
    if ($seen) {
        $peer->begin_work;
        $peer->selectrow_array('SELECT nick FROM USER_SEEN WHERE nick=? FOR UPDATE',undef,$nick);
    } else {
        $peer->do('LOCK TABLES CHANNEL_LOG READ');
    }

    # Measure a queued callback behind the write without a machine-speed threshold.
    my ($start,$done,$resumed);
    $loop->later(sub {
        $start = clock_gettime(CLOCK_MONOTONIC);
        $loop->later(sub { $resumed = clock_gettime(CLOCK_MONOTONIC) });
        write_event($table,'blocked');
        $done = clock_gettime(CLOCK_MONOTONIC);
    });
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
    $loop->loop_once(0.1) while !$resumed && clock_gettime(CLOCK_MONOTONIC) < $deadline;
    $seen ? $peer->rollback : $peer->do('UNLOCK TABLES');
    die "$table callback did not resume" unless $done && $resumed && $resumed >= $done;
    die "$table expected one lock timeout" unless join(',',@{$owner->{errors}}) eq '1205';
    @{$owner->{errors}} = ();
    verify($table,'before');
    write_event($table,'after-lock');
    my @expected = $seen ? ('after-lock') : ('before','after-lock');
    verify($table,@expected);

    die "$table unexpected write error" if @{$owner->{errors}};
    die "$table expected healthy session" unless $metrics->get('mediabot_db_up') == 1;
    my ($old) = $bot->{dbh}->selectrow_array('SELECT CONNECTION_ID()');
    die "invalid writer session" unless defined($old) && $old =~ /\A[0-9]+\z/
        && $old != $peer->selectrow_array('SELECT CONNECTION_ID()');
    $peer->do("KILL CONNECTION $old");
    $owner->{fail_once} = 1;
    write_event($table,'offline');
    die "$table failed connection retained" if $owner->{dbh}
        || ($metrics->get('mediabot_db_up') // -1) != 0;
    verify($table,@expected);
    write_event($table,'after-reconnect');
    verify($table,($seen ? () : @expected),'after-reconnect');
    my ($new) = $owner->{dbh}->selectrow_array('SELECT CONNECTION_ID()');
    die "$table stale connection" unless $new && $new != $old
        && $bot->{dbh} == $owner->{dbh} && $bot->{auth}{dbh} == $owner->{dbh};
    ++$count;
    die "$table database health not restored" unless $metrics->get('mediabot_db_up') == 1;
    for my $result (qw(failed ok)) {
        die "$table wrong reconnect count" unless
            $metrics->get('mediabot_db_reconnects_total',{result=>$result}) == $count;
    }
    printf "MB1814 table=%s lock_error=1205 write_ms=%.1f callback_ms=%.1f reconnect=ok\n",
        $table, 1000*($done-$start), 1000*($resumed-$start);
}
$owner->{dbh}->disconnect;
$peer->disconnect;
print "MB1814_WRITE_RECOVERY=OK tables=2 timeouts=2 reconnects=2\n";
