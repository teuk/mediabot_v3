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
        || ($metrics->get('mediabot_db_up') // -1) != 0
        || ($metrics->get('mediabot_db_connected') // -1) != 0;
    die "$table timer bypassed reconnect pause" if $owner->keepalive_tick || $owner->{dbh}
        || $metrics->get('mediabot_db_keepalive_skips_total') != $count + 1;
    verify($table,@expected);
    write_event($table,'after-reconnect');
    verify($table,($seen ? () : @expected),'after-reconnect');
    my ($new) = $owner->{dbh}->selectrow_array('SELECT CONNECTION_ID()');
    die "$table stale connection" unless $new && $new != $old
        && $bot->{dbh} == $owner->{dbh} && $bot->{auth}{dbh} == $owner->{dbh};
    ++$count;
    die "$table database health not restored" unless $metrics->get('mediabot_db_up') == 1
        && $metrics->get('mediabot_db_connected') == 1;
    for my $result (qw(failed ok)) {
        die "$table wrong reconnect count" unless
            $metrics->get('mediabot_db_reconnects_total',{result=>$result}) == $count;
    }
    printf "MB1814 table=%s lock_error=1205 write_ms=%.1f callback_ms=%.1f reconnect=ok\n",
        $table, 1000*($done-$start), 1000*($resumed-$start);
}
# Reuse the same row, driver and parent connection as the baseline above.
# Only the second pass attaches the native writer to the bot.
require MB1787RSSLatency;
require IO::Async::Stream;
require Socket;
{
    package MB1814::Owner;
    sub connect_isolated_handle {
        my ($self) = @_;
        die "parent opened an isolated connection" if $$ == $self->{parent};
        my $db = main::connect_fixture();
        $db->{RaiseError} = 0;
        return ($db, undef);
    }
}
$owner->{parent} = $$;
socketpair(my $client,my $server,Socket::AF_UNIX(),Socket::SOCK_STREAM(),0) or die $!;
my @wire;
my $remote = IO::Async::Stream->new(handle=>$server,on_read=>sub {
    my ($stream,$buffer) = @_;
    push @wire,$1 while $$buffer =~ s/^(.*?)\r\n//;
    return 0;
});
my $irc = MB1787RSSLatency::Transport->new(handle=>$client,nick=>'qualifier');
$loop->add($remote);
$loop->add($irc);
sub until_ready {
    my ($ready) = @_;
    my $end = clock_gettime(CLOCK_MONOTONIC) + 10;
    while (!$ready->()) {
        die "seen probe timed out" if clock_gettime(CLOCK_MONOTONIC) >= $end;
        $loop->loop_once(0.01);
    }
}
sub pong {
    my ($token, $run) = @_;
    my $start = clock_gettime(CLOCK_MONOTONIC);
    $remote->write("PING :$token\r\n");
    $run->();
    until_ready(sub { scalar @wire });
    die "unexpected PONG" unless shift(@wire) eq "PONG $token";
    return 1000 * (clock_gettime(CLOCK_MONOTONIC) - $start);
}
$peer->begin_work;
$peer->selectrow_array('SELECT nick FROM USER_SEEN WHERE nick=? FOR UPDATE',undef,$nick);
my $sync = pong('sync',sub { write_event('USER_SEEN','blocked-again') });
die "missing baseline timeout" unless $owner->{errors}[-1] == 1205;
$bot->{loop} = $loop;
my $async = pong('async',sub { write_event('USER_SEEN','event-1') });
write_event('USER_SEEN',"event-$_") for 2..1000;
my $latest = Mediabot::Users::SeenWriter::pending($bot,$nick);
die "burst not combined" unless $latest && $latest->{last_msg} eq 'event-1000'
    && keys(%{$bot->{_seen_writer}{latest}}) == 1;
until_ready(sub { $latest->{active} });
my $busy = pong('busy',sub {});
until_ready(sub { $latest->{retried} });
verify('USER_SEEN','after-reconnect');
$peer->rollback;
until_ready(sub { !$bot->{_seen_writer} });
verify('USER_SEEN','event-1000');
my ($stamp) = $peer->selectrow_array('SELECT UNIX_TIMESTAMP(seen_at) FROM USER_SEEN WHERE nick=?',undef,$nick);
die "retry changed event time" unless $stamp == $latest->{seen_uts};
# Replace the active version while the first row is locked. The companion
# nick must not spend its retry on that lock or disappear with the old row.
$peer->begin_work;
$peer->selectrow_array('SELECT nick FROM USER_SEEN WHERE nick=? FOR UPDATE',undef,$nick);
write_event('USER_SEEN','obsolete');
my $older = Mediabot::Users::SeenWriter::pending($bot,$nick);
Mediabot::Helpers::updateUserSeen($bot,nick=>'Guest1815',channel=>$channel,event_type=>'join');
until_ready(sub { $older->{active} });
write_event('USER_SEEN','replacement');
die "deletion guard failed" unless Mediabot::Users::SeenWriter::deletion_busy($bot,$peer,"gu\x{e9}st1815")
    && !Mediabot::Users::SeenWriter::deletion_busy($bot,$peer,'unrelated');
$peer->rollback;
until_ready(sub { !$bot->{_seen_writer} });
verify('USER_SEEN','replacement');
die "lost companion" unless $peer->selectrow_array(
    "SELECT COUNT(*) FROM USER_SEEN WHERE nick='guest1815' AND event_type='join'") == 1;
die "parent lost its connection" unless $owner->{dbh}->ping;
printf "MB1815_SEEN=OK events=1000 sync_pong_ms=%.2f async_pong_ms=%.2f active_pong_ms=%.2f retry=ok\n",
    $sync,$async,$busy;
my @history = qw(before after-lock after-reconnect);
my @burst = map { $_ % 5 < 2 ? 'repeat' : "event-$_" } 1..1000;
$peer->do('LOCK TABLES CHANNEL_LOG READ');
my $sync_log = pong('log-sync', sub {
    local $bot->{loop};
    write_event('CHANNEL_LOG','blocked');
});
die "missing log timeout" unless $owner->{errors}[-1] == 1205;
my $async_log = pong('log-async', sub { write_event('CHANNEL_LOG',$burst[0]) });
my $queue = $bot->{_channel_log_writer};
my $event_time = $queue->{rows}[0][2];
write_event('CHANNEL_LOG',$burst[$_]) for 1..$#burst;
until_ready(sub { $queue->{reader} });
my $active_log = pong('log-active', sub { write_event('CHANNEL_LOG','while-active') });
until_ready(sub { $queue->{failures} });
verify('CHANNEL_LOG',@history);
$peer->do('UNLOCK TABLES');
until_ready(sub { !$bot->{_channel_log_writer} });
push @history, @burst, 'while-active';
verify('CHANNEL_LOG',@history);
my ($first_time) = $peer->selectrow_array(
    'SELECT UNIX_TIMESTAMP(ts) FROM CHANNEL_LOG WHERE id_channel=18140 ORDER BY id_channel_log LIMIT 3,1');
die "log retry changed timestamp" unless $first_time == $event_time;
{
    no warnings 'redefine';
    my $write = \&Mediabot::ChannelLog::Writer::_write;
    local *Mediabot::ChannelLog::Writer::_write = sub {
        $write->(@_);
        die "simulate lost acknowledgement\n";
    };
    write_event('CHANNEL_LOG','same') for 1..2;
    until_ready(sub { $bot->{_channel_log_writer}{receipt} });
}
push @history, 'same', 'same';
verify('CHANNEL_LOG',@history);
{
    local $bot->{channels} = {};
    write_event('CHANNEL_LOG','same');
    Mediabot::Helpers::logBotAction($bot,undef,'quit',$nick,undef,'global');
    Mediabot::Helpers::logBotAction($bot,undef,'join',$nick,'#unknown','missing');
}
until_ready(sub { !$bot->{_channel_log_writer} });
verify('CHANNEL_LOG',@history,'same');
die "wrong global history" unless $peer->selectrow_array(
    'SELECT COUNT(*) FROM CHANNEL_LOG WHERE id_channel IS NULL') == 1
    && $peer->selectrow_array("SELECT COUNT(*) FROM CHANNEL_LOG WHERE id_channel IS NULL AND publictext='global'");
die "log parent disconnected" unless $owner->{dbh}->ping;
printf "MB1817_LOG=OK burst=1000 sync_pong_ms=%.2f async_pong_ms=%.2f active_pong_ms=%.2f order=ok retry=ok lost_ack=ok\n",
    $sync_log,$async_log,$active_log;


# Run the real IRC transport while a responder worker waits on another session.
require Mediabot::ResponderQueue;
$bot->{metrics} = $metrics;
Mediabot::AsyncWorker->set_metrics($metrics);
$peer->do("INSERT INTO RESPONDERS(id_channel,responder,answer,chance) VALUES(18140,'mb1825','answer',25)");
$peer->do('LOCK TABLES RESPONDERS WRITE');
my @decisions;
my $lookup = sub {
    Mediabot::ResponderQueue::enqueue($bot, $channel, $_[0], sub { push @decisions, $_[1] });
};
$lookup->('mb1825');
until_ready(sub {
    scalar grep { $_->{label} eq 'responder_lookup' } Mediabot::AsyncWorker->active_workers($loop);
});
my $lookup_pong = pong('responder-active', sub {});
die "responder blocked PONG" if @decisions;
until_ready(sub { scalar @decisions });
die "responder timeout cached" unless "@decisions" eq '100' && !$bot->{_responder_misses};
$peer->do('UNLOCK TABLES');
@decisions = ();
$lookup->($_) for qw(MB1825 absent absent mb1825);
until_ready(sub { !$bot->{_responder_queue} });
die "responder recovery failed" unless "@decisions" eq '25 100 100 25'
    && $bot->{_responder_misses} && $owner->{dbh}->ping;
printf "MB1825_RESPONDER=OK active_pong_ms=%.2f recovery=ok order=ok\n", $lookup_pong;

my %expected = (lookups_total=>5, queries_total=>3, cache_hits_total=>1,
    messages_total=>5, batches_total=>2, queue_depth=>0, sql_errors_total=>1,
    worker_errors_total=>0, rejections_total=>0, expirations_total=>0);
for my $key (sort keys %expected) {
    die "unexpected responder metric $key" unless
        ($metrics->get("mediabot_responder_$key") // -1) == $expected{$key};
}
die "missing lookup durations" unless $metrics->render_prometheus =~
    /^mediabot_async_task_duration_seconds_count\{task="responder_lookup"\} 2$/m;
print "MB1830_METRICS=OK batches=2 messages=5 queries=3 cache_hits=1 sql_errors=1\n";

# The main connection must stay free while an exclusion lookup waits for a lock.
{
    require Mediabot::Hailo::ExclusionQueue;
    # The responder scrape above is cached for five seconds. Give this scenario its own exporter.
    my $metrics = Mediabot::Metrics->new(enabled=>1);
    my $test = { loop=>$loop, db=>$owner, dbh=>$owner->{dbh}, irc=>$irc, logger=>$log, metrics=>$metrics };
    my @accepted;
    my $submit = sub {
        my ($speaker) = @_;
        my $turn = Mediabot::Hailo::ExclusionQueue::request($test, $channel, $speaker);
        Mediabot::Hailo::ExclusionQueue::when_allowed($test, $turn, sub { push @accepted, $speaker });
    };
    $peer->do("INSERT INTO HAILO_EXCLUSION_NICK(nick) VALUES('mb1861blocked')");
    $peer->do('LOCK TABLES HAILO_EXCLUSION_NICK WRITE');
    $submit->('mb1861guest');
    until_ready(sub {
        scalar grep { $_->{label} eq 'hailo_exclusion' } Mediabot::AsyncWorker->active_workers($loop);
    });
    my $latency = pong('hailo-exclusion-active', sub {});
    die "exclusion blocked PONG" unless $test->{_hailo_excl_queue};
    until_ready(sub { !$test->{_hailo_excl_queue} });
    die "failed lookup admitted or cached" if @accepted || keys %{$test->{_hailo_excl_cache}};
    $peer->do('UNLOCK TABLES');
    $submit->($_) for qw(mb1861guest mb1861blocked MB1861Guest mb1861other);
    until_ready(sub { !$test->{_hailo_excl_queue} });
    die "exclusion recovery or order failed" unless "@accepted" eq 'mb1861guest MB1861Guest mb1861other'
        && $test->{_hailo_excl_cache}{mb1861blocked}{val} && $owner->{dbh}->ping;
    $peer->do("DELETE FROM HAILO_EXCLUSION_NICK WHERE nick='mb1861blocked'");
    my %checks = (queue_depth=>0, queue_capacity=>128, batches_total=>2, messages_total=>5,
        cache_lookups_total=>5, cache_hits_total=>0, queries_total=>3, coalesced_total=>1,
        sql_errors_total=>1, worker_errors_total=>0);
    for my $key (sort keys %checks) {
        die "unexpected Hailo exclusion metric $key" unless
            ($metrics->get("mediabot_hailo_exclusion_$key") // -1) == $checks{$key};
    }
    die "missing exclusion durations" unless $metrics->render_prometheus =~
        /^mediabot_hailo_exclusion_queue_duration_seconds_count 5$/m;
    print "MB1862_METRICS=OK batches=2 queries=3 coalesced=1 sql_errors=1 durations=5\n";
    printf "MB1861_EXCLUSION=OK active_pong_ms=%.2f recovery=ok order=ok\n", $latency;
}

# A failed catalogue read must never inherit an enabled Hailo master.
{
    my $test = {db=>$owner, logger=>$log};
    my $lookup = sub {
        return Mediabot::Hailo::_hailo_optional_chanset($test, $channel, 'HailoLearn', 1, 0);
    };
    my $before = scalar @{$owner->{errors}};
    $peer->do('LOCK TABLES CHANSET_LIST WRITE');
    my $learn = $lookup->();
    $peer->do('UNLOCK TABLES');
    die "catalogue timeout enabled learning" if $learn;
    die "expected a real catalogue lock timeout" unless @{$owner->{errors}} > $before
        && $owner->{errors}[-1] == 1205;
    die "stale Hailo fallback after recovery" if $lookup->();
    die "Hailo catalogue not retried" unless $test->{_chansetlist_cache}{hailolearn};
    print "MB1865_POLICY=OK lock_error=1205 learn=off recovery=immediate\n";
}

# Both switches must remain retryable after a failed paired catalogue read.
{
    my $test = {db=>$owner, logger=>$log};
    my $before = scalar @{$owner->{errors}};
    $peer->do('LOCK TABLES CHANSET_LIST WRITE');
    my @blocked = Mediabot::Helpers::wit_quip_enabled($test, $channel);
    $peer->do('UNLOCK TABLES');
    die "expected paired catalogue timeout" unless @{$owner->{errors}} > $before
        && $owner->{errors}[-1] == 1205 && join('', @blocked) eq '00'
        && !keys %{$test->{_chansetlist_cache}};
    my @flags = Mediabot::Helpers::wit_quip_enabled($test, $channel);
    die "paired catalogue recovery failed" unless join('', @flags) eq '00'
        && $test->{_chansetlist_cache}{wit} && $test->{_chansetlist_cache}{quip};
    print "MB1870_CATALOGUE=OK lock_error=1205 recovery=immediate\n";
}

# The earlier MB1787 workload leaves 1,000 enabled feeds due in this disposable
# schema. Capture dispatch instead of starting HTTP requests against fixtures.
{
    no warnings qw(once redefine);
    my @polls;
    local *Mediabot::RSS::Runtime::_start_feed_worker = sub {
        push @polls, $_[1]{id_rss_feed};
        return 1;
    };
    my $runtime = Mediabot::RSS::Runtime->new(loop=>$loop,
        bot=>{_start_time=>1, metrics=>$metrics, db=>$owner, dbh=>$owner->{dbh}, irc=>$irc, logger=>$log});
    $peer->do('LOCK TABLES RSS_FEED WRITE');
    $runtime->tick;
    until_ready(sub {
        my $rows = $owner->{dbh}->selectall_arrayref('SHOW FULL PROCESSLIST', {Slice=>{}});
        return scalar grep { ($_->{Info} // '') =~ /\bRSS_FEED\b/i
            && ($_->{State} // '') =~ /lock/i } @$rows;
    });
    my $latency = pong('rss-discovery', sub { $runtime->tick });
    die "lost discovery while blocked" unless $runtime->{discovery};
    die "duplicate discovery" unless 1 == grep { $_->{label} eq 'rss_discovery' }
        Mediabot::AsyncWorker->active_workers($loop);
    until_ready(sub { !$runtime->{discovery} });
    $peer->do('UNLOCK TABLES');
    die "RSS polls launched from failed discovery" if @polls;
    $runtime->tick;
    until_ready(sub { !$runtime->{discovery} });
    my %unique = map { $_ => 1 } @polls;
    die "RSS discovery recovery failed" unless @polls == 4 && keys(%unique) == 4
        && $owner->{dbh}->ping;
    printf "MB1866_DISCOVERY=OK locked_pong_ms=%.2f recovery=ok distinct_polls=4\n", $latency;
}

# MB1888: compare the former synchronous fallback with an isolated writer
# against the same locked row. The poll itself never opens a network socket.
{
    my $id = 20999;
    my $feed = {id_rss_feed=>$id, channel=>'#mb1787', last_poll_at=>undef};
    my $rt = Mediabot::RSS::Runtime->new(loop=>$loop,
        bot=>{_start_time=>1, db=>$owner, dbh=>$owner->{dbh}, irc=>$irc, logger=>$log});
    my $repo = Mediabot::RSS::Repository->new(dbh=>$owner->{dbh});
    $peer->do('UPDATE RSS_FEED SET last_poll_at=NULL WHERE id_rss_feed=?',undef,$id);
    $peer->begin_work;
    die "missing RSS lock fixture" unless $peer->selectrow_array(
        'SELECT id_rss_feed FROM RSS_FEED WHERE id_rss_feed=? FOR UPDATE',undef,$id);
    my $before = @{$owner->{errors}};
    my $baseline = pong('rss-error-sync', sub {
        eval { $repo->record_poll_error($id,'baseline') };
    });
    die "RSS baseline did not hit lock timeout" unless @{$owner->{errors}} > $before
        && $owner->{errors}[-1] == 1205;
    my $dispatch = pong('rss-error-dispatch', sub {
        $rt->_worker_done($feed,{ok=>0,error=>'timeout'});
    });
    until_ready(sub {
        my $rows = $owner->{dbh}->selectall_arrayref('SHOW FULL PROCESSLIST', {Slice=>{}});
        return scalar grep { ($_->{Info} // '') =~ /UPDATE\s+RSS_FEED\b/i } @$rows;
    });
    my $active = pong('rss-error-active', sub {});
    die "RSS failure blocked PONG" unless $rt->{poll_errors}{$id}{active}
        && $dispatch < $baseline && $active < $baseline;
    until_ready(sub { !$rt->{poll_errors}{$id}{active} });
    die "lost RSS retry" unless $rt->{poll_errors}{$id}{retried};
    $peer->rollback;
    $rt->_pump_poll_error($id);
    until_ready(sub { !$rt->{poll_errors}{$id} });
    die "RSS failure not recorded" unless $peer->selectrow_array(q{
        SELECT last_error='RSS worker failed (timeout)' AND last_poll_at=last_error_at
        FROM RSS_FEED WHERE id_rss_feed=?},undef,$id);
    $peer->do('UPDATE RSS_FEED SET last_poll_at=NOW(),last_success_at=NOW(),last_error=NULL WHERE id_rss_feed=?',undef,$id);
    $rt->_worker_done($feed,{ok=>0,error=>'timeout'});
    until_ready(sub { !$rt->{poll_errors}{$id} });
    die "late error replaced RSS success" unless $peer->selectrow_array(q{
        SELECT last_error IS NULL AND last_poll_at=last_success_at FROM RSS_FEED WHERE id_rss_feed=?},undef,$id)
        && $owner->{dbh}->ping;
    printf "MB1888_RSS_ERROR=OK sync_ms=%.2f dispatch_ms=%.2f locked_pong_ms=%.2f retry=ok stale=ok\n",
        $baseline,$dispatch,$active;
}

# Use one MB1787 article. Accept it locally while its SQL receipt is locked.
{
    require File::Temp;
    no warnings qw(once redefine);
    my $dir = File::Temp::tempdir(CLEANUP=>1);
    my $policy = Mediabot::RSS::Pacing->new(path=>"$dir/receipt.json");
    my $rt = Mediabot::RSS::Runtime->new(loop=>$loop,pacing=>$policy,
        bot=>{_start_time=>1,db=>$owner,dbh=>$owner->{dbh},irc=>$irc,logger=>$log});
    my ($key) = $peer->selectrow_array('SELECT item_key FROM RSS_ITEM WHERE id_rss_feed=20001 AND announced_at IS NULL');
    die "missing pending article" unless $key;
    my $qid = "20001:$key";
    my $sent = 0;
    local *Mediabot::Helpers::botPrivmsg = sub { ++$sent; return 1 };
    # MB1890: a cooldown must not reach the parent DB. Use the real
    # MariaDB row at expiry to catch a disable during the wait.
    {
        my $now = 1000000;
        my $gap = Mediabot::RSS::Pacing->new(path=>"$dir/gap.json",now=>sub { $now });
        $gap->configure('#mb1787',gap=>5);
        $gap->reserve('#mb1787',feed_id=>20002);
        my $paced = Mediabot::RSS::Runtime->new(loop=>$loop,pacing=>$gap,bot=>$rt->{bot});
        my $opens = 0;
        my $parent = $paced->can('_launch_delivery');
        local *Mediabot::RSS::Runtime::_launch_delivery = sub { ++$opens; goto &$parent };
        $paced->_enqueue_announcements(channel=>'#mb1787',feed_id=>20001,id_channel=>17870,
            exclusion_signature=>'',items=>[{item_key=>$key,line=>'waiting'}]);
        $now += 299;
        $paced->_drain_ready_channels;
        die "waiting feed reached SQL" unless !$opens && !$sent && $paced->queued_count == 1;
        $peer->do('UPDATE RSS_FEED SET enabled=0 WHERE id_rss_feed=20001');
        ++$now;
        $paced->_drain_ready_channels;
        until_ready(sub { !$paced->{outq}{'#mb1787'} || !$paced->{outq}{'#mb1787'}{reading} });
        die "disabled feed passed deadline check" unless $opens == 1 && !$sent
            && !$paced->queued_count && $gap->status('#mb1787')->{used} == 1;
        $peer->do('UPDATE RSS_FEED SET enabled=1 WHERE id_rss_feed=20001');
        print "MB1890_RSS_WAIT=OK waiting_reads=0 due_checks=1 disabled_sent=0\n";
    }
    my $offer = sub {
        $rt->_enqueue_announcements(channel=>'#mb1787',feed_id=>20001,
            items=>[{item_key=>$key,line=>'fixture'}]);
    };
    $peer->do('LOCK TABLES RSS_ITEM WRITE');
    $offer->();
    until_ready(sub {
        my $rows = $owner->{dbh}->selectall_arrayref('SHOW FULL PROCESSLIST', {Slice=>{}});
        return scalar grep { ($_->{Info} // '') =~ /UPDATE\s+RSS_ITEM\b/i
            && ($_->{State} // '') =~ /lock/i } @$rows;
    });
    my $latency = pong('rss-ack', $offer);
    die "receipt did not stay active during PONG" unless $rt->{ack_active} && $sent == 1;
    until_ready(sub { !$rt->{ack_active} });
    die "receipt lost after lock" unless $rt->{unconfirmed}{$qid} && $rt->{ack_retry}{$qid};
    $peer->do('UNLOCK TABLES');
    my $marked = sub { $peer->selectrow_array(
        'SELECT announced_at IS NOT NULL FROM RSS_ITEM WHERE id_rss_feed=20001 AND item_key=?',undef,$key) };
    die "locked receipt changed article" if $marked->();
    $rt->retire_irc_output;
    $offer->();
    until_ready(sub { !$rt->{ack_active} });
    die "recovery failed" unless $marked->() && $sent == 1 && !keys %{$rt->{unconfirmed}};
    # Model a lost result after commit. Reconfirm without a second output.
    $rt->{unconfirmed}{$qid} = '#mb1787';
    $rt->{ack_retry}{$qid} = 1;
    push @{$rt->{ack_order}}, $qid;
    $offer->();
    until_ready(sub { !$rt->{ack_active} });
    die "repeat receipt failed" unless $sent == 1 && !@{$rt->{ack_order}}
        && !keys %{$rt->{unconfirmed}} && $owner->{dbh}->ping;
    printf "MB1874_ACK=OK locked_pong_ms=%.2f recovery=ok repeat=ok sent=1\n", $latency;
}

# MB1891: hold each delivery read separately. RSS_FEED also participates
# in the paced join, so lock only on entry to the method under test.
{
    no warnings qw(once redefine);
    my $dir = File::Temp::tempdir(CLEANUP=>1);
    my $id = 20010;
    for my $plan (
        # method, table, paced, retained in memory after timeout
        ['exclusion_rules',     'RSS_EXCLUSION', 1, 0],
        ['paced_delivery_keys', 'RSS_ITEM',      1, 1],
        ['is_feed_enabled',     'RSS_FEED',      1, 1],
        ['is_feed_enabled',     'RSS_FEED',      0, 0],
    ) {
        my ($method,$table,$paced,$retain) = @$plan;
        my $read = Mediabot::RSS::Repository->can($method) or die "missing $method";
        for my $trial (1..3) {
            ++$id;
            my $label = "$method paced=$paced trial=$trial";
            my ($key) = $peer->selectrow_array(
                'SELECT item_key FROM RSS_ITEM WHERE id_rss_feed=? AND announced_at IS NULL',undef,$id);
            die "missing article for $label" unless $key;
            my $marked = sub { $peer->selectrow_array(
                'SELECT announced_at IS NOT NULL FROM RSS_ITEM WHERE id_rss_feed=? AND item_key=?',undef,$id,$key) };
            my $policy = Mediabot::RSS::Pacing->new(path=>"$dir/$id.json");
            $policy->configure('#mb1787',gap=>5) if $paced;
            my $meter = Mediabot::Metrics->new(enabled=>1);
            my $rt = Mediabot::RSS::Runtime->new(loop=>$loop,pacing=>$policy,
                bot=>{_start_time=>1,metrics=>$meter,db=>$owner,dbh=>$owner->{dbh},irc=>$irc,logger=>$log});
            my $sent = 0;
            local *Mediabot::Helpers::botPrivmsg = sub { ++$sent; return 1 };
            my $offer = sub {
                $rt->_enqueue_announcements(channel=>'#mb1787',feed_id=>$id,id_channel=>17870,
                    exclusion_signature=>'',items=>[{item_key=>$key,line=>'fixture'}]);
            };
            my $reading = sub {
                my $q = $rt->{outq}{'#mb1787'};
                return $q && $q->{reading};
            };
            my $latency;
            {
                no strict 'refs';
                my $locker;
                local *{"Mediabot::RSS::Repository::$method"} = sub {
                    die "delivery read in parent" if $$ == $owner->{parent};
                    $locker = connect_fixture();
                    $locker->do("LOCK TABLES $table WRITE");
                    $_[0]->dbh->{HandleError} = sub {
                        my (undef,$handle) = @_;
                        open my $fh,'>>',"$dir/$id.err" or die $!;
                        print $fh $handle->err, "\n";
                        close $fh or die $!;
                        return 0;
                    };
                    goto &$read;
                };
                $offer->();
                until_ready(sub {
                    my $rows = $peer->selectall_arrayref('SHOW FULL PROCESSLIST',{Slice=>{}});
                    return scalar grep { ($_->{Info} // '') =~ /\b$table\b/i
                        && ($_->{State} // '') =~ /lock/i } @$rows;
                });
                $latency = pong("rss-read-$id",sub {});
                die "read finished before PONG for $label" unless $reading->() && !-e "$dir/$id.err";
                until_ready(sub { !$reading->() });
            }
            open my $fh,'<',"$dir/$id.err" or die "missing lock timeout for $label";
            my @errors = <$fh>;
            close $fh;
            die "expected one lock timeout for $label" unless @errors == 1 && $errors[0] == 1205;
            die "unsafe timeout for $label" unless !$sent && !$marked->()
                && !$rt->{ack_active} && !@{$rt->{ack_order}} && !keys %{$rt->{unconfirmed}}
                && $rt->queued_count == $retain && !$policy->status('#mb1787')->{used};

            # A discarded copy must be offered afresh from the pending row.
            my $recovery = pong("rss-retry-$id",sub {
                if ($retain) { $rt->_drain_ready_channels }
                else { $offer->() }
            });
            until_ready(sub { !$reading->() && !$rt->{ack_active} });
            $rt->_drain_ready_channels;
            die "failed recovery for $label" unless $sent == 1 && $marked->()
                && !$rt->queued_count && !@{$rt->{ack_order}} && !keys %{$rt->{unconfirmed}}
                && $policy->status('#mb1787')->{used} == $paced;
            my $stage = $table eq 'RSS_EXCLUSION' ? 'exclusions'
                      : $table eq 'RSS_ITEM' ? 'selection' : 'enabled';
            die "incorrect delivery metrics for $label" unless
                $meter->get('mediabot_rss_delivery_results_total',{result=>$stage.'_error'}) == 1
                && $meter->get('mediabot_rss_delivery_results_total',{result=>'eligible'}) == 1
                && $meter->get('mediabot_rss_delivery_reads_total',{stage=>$stage}) == 2;
            printf "MB1892_RSS_READ=OK method=%s table=%s paced=%d trial=%d locked_pong_ms=%.2f recovery_pong_ms=%.2f retained=%d sent=1\n",
                $method,$table,$paced,$trial,$latency,$recovery,$retain;
        }
    }
}

# Exercise the real discovery child with a temporary schedule and without
# publishing a quote. Only the test channel is joined in this IRC session.
{
    require Mediabot::RandomQuote::Runtime;
    require Mediabot::AI::ConversationRuntimeState;
    require File::Temp;
    my $dir = File::Temp::tempdir(CLEANUP=>1);
    my $now = 1000000;
    my $state = Mediabot::RandomQuote::State->new(path=>"$dir/quotes.json", now=>sub { $now });
    $state->configure($channel,900,10800);
    $now += 900;
    my $joins = Mediabot::AI::ConversationRuntimeState->new;
    $joins->mark_connected;
    $joins->mark_joined($channel);
    my $runtime = Mediabot::RandomQuote::Runtime->new(loop=>$loop,state=>$state,
        bot=>{_start_time=>1, metrics=>$metrics, db=>$owner, dbh=>$owner->{dbh}, irc=>$irc, logger=>$log,
            wit_runtime_state=>$joins});
    $peer->do(q{INSERT INTO CHANNEL_SET(id_channel,id_chanset_list)
        SELECT 18140,id_chanset_list FROM CHANSET_LIST WHERE chanset='RandomQuote'});
    no warnings qw(once redefine);
    my @started;
    local *Mediabot::RandomQuote::Runtime::_start = sub { push @started, $_[1]; return 1 };
    $peer->do('LOCK TABLES CHANNEL_SET WRITE');
    $runtime->tick;
    until_ready(sub {
        my $rows = $owner->{dbh}->selectall_arrayref('SHOW FULL PROCESSLIST', {Slice=>{}});
        return scalar grep { ($_->{Info} // '') =~ /\bCHANNEL_SET\b/i
            && ($_->{State} // '') =~ /lock/i } @$rows;
    });
    my $latency = pong('quote-discovery', sub { $runtime->tick });
    die "lost quote discovery" unless $runtime->{discovery};
    die "duplicate quote discovery" unless 1 == grep { $_->{label} eq 'randomquote_discovery' }
        Mediabot::AsyncWorker->active_workers($loop);
    until_ready(sub { !$runtime->{discovery} });
    $peer->do('UNLOCK TABLES');
    die "quote dispatched under lock" if @started;
    for (1..2) {
        $runtime->tick;
        until_ready(sub { !$runtime->{discovery} });
        die "expected one due quote after recovery" unless @started == 1 && $started[0] eq $channel;
    }
    die "parent connection lost" unless $owner->{dbh}->ping;
    printf "MB1867_DISCOVERY=OK locked_pong_ms=%.2f recovery=ok attempts=1\n", $latency;

    $peer->do("INSERT INTO CHANNEL (id_channel,name) VALUES (18830,'#mb1883')");
    $peer->do(q{INSERT INTO CHANNEL_SET(id_channel,id_chanset_list)
        SELECT 18830,id_chanset_list FROM CHANSET_LIST WHERE chanset='RandomQuote'});
    $joins->mark_joined('#mb1883');
    $state->configure('#mb1883',900,10800);
    my ($reads,$seen) = (0,0);
    my $locked = $state->can('_locked');
    my $joined = $runtime->can('_joined');
    local *Mediabot::RandomQuote::State::_locked = sub { ++$reads; goto &$locked };
    local *Mediabot::RandomQuote::Runtime::_joined = sub { ++$seen; goto &$joined };
    $runtime->tick;
    until_ready(sub { !$runtime->{discovery} });
    die "unexpected waiting quote scan" unless $reads == 1 && $seen == 2 && @started == 1;
    $peer->do('DELETE FROM CHANNEL_SET WHERE id_channel=18830');
    $peer->do('DELETE FROM CHANNEL WHERE id_channel=18830');
    print "MB1883_CALENDAR=OK channels=2 reads=1 extra_attempts=0\n";

    for my $check (['rss',1,4], ['randomquote',3,1]) {
        my ($source,$batches,$starts) = @$check;
        my $labels = {source=>$source};
        die "missing $source discovery failure" unless
            $metrics->get('mediabot_discovery_results_total',{%$labels,result=>'error'}) == 1;
        die "unexpected $source recovery batches" unless
            $metrics->get('mediabot_discovery_results_total',{%$labels,result=>'nonempty'}) == $batches;
        die "unexpected $source starts" unless
            $metrics->get('mediabot_discovery_starts_total',$labels) == $starts;
        die "missing $source callback timings" unless
            $metrics->get('mediabot_discovery_callback_seconds',$labels)->{count} == $batches + 1;
        print "MB1884_DISCOVERY=OK source=$source errors=1 batches=$batches starts=$starts\n";
    }
}

# Stable achievement activity uses its own connection and never owns identity.
{
    require Mediabot::Achievements;
    my ($speaker,$host) = ('Activity68','test@fixture.invalid');
    my $old = '2001-01-01 00:00:00';
    $peer->do('INSERT INTO ACHIEVEMENT_PROFILE(id_channel,display_nick,last_seen_at) VALUES(18140,?,?)',
        undef,$speaker,$old);
    my ($pid) = $peer->selectrow_array('SELECT LAST_INSERT_ID()');
    $peer->do(q{INSERT INTO ACHIEVEMENT_IDENTITY(id_achievement_profile,id_channel,nick,userhost,last_seen_at)
        VALUES(?,18140,?,?,?)},undef,$pid,$speaker,$host,$old);
    $peer->do(q{INSERT INTO ACHIEVEMENT_PROGRESS(id_achievement_profile,progress_kind,progress_value)
        VALUES(?,'msg_count',73)},undef,$pid);
    my $key = Mediabot::Achievements::_identity_cache_key(18140,$speaker,$host);
    my $a = bless {storage=>'db',bot=>{loop=>$loop,db=>$owner,dbh=>$owner->{dbh}},logger=>$log,
        _channel_ids=>{$channel=>18140},_identity_exact=>{$key=>$pid},
        _profiles=>{$pid=>{display_nick=>$speaker,id_channel=>18140}}}, 'Mediabot::Achievements';
    my $observe = sub {
        die "lost achievement identity" unless $a->observe_identity($speaker,$channel,$host) == $pid;
    };
    my $verify = sub {
        my ($name,$recent) = @_;
        my $row = $peer->selectrow_arrayref(q{
            SELECT p.display_nick,p.last_seen_at>?,i.last_seen_at>?,g.progress_value
            FROM ACHIEVEMENT_PROFILE p JOIN ACHIEVEMENT_IDENTITY i USING(id_achievement_profile)
            JOIN ACHIEVEMENT_PROGRESS g USING(id_achievement_profile)
            WHERE p.id_achievement_profile=?},undef,$old,$old,$pid);
        die "unexpected activity or progress" unless $row && join(',',@$row) eq "$name,$recent,$recent,73";
    };
    $peer->do('LOCK TABLES ACHIEVEMENT_PROFILE WRITE');
    $observe->() for 1..100;
    until_ready(sub {
        my $rows = $owner->{dbh}->selectall_arrayref('SHOW FULL PROCESSLIST', {Slice=>{}});
        return scalar grep { ($_->{Info} // '') =~ /\bACHIEVEMENT_PROFILE\b/i
            && ($_->{State} // '') =~ /lock/i } @$rows;
    });
    my $latency = pong('achievement-activity', $observe);
    die "activity not coalesced" unless $a->{_activity_queue} && @{$a->{_activity_queue}{items}} == 1;
    until_ready(sub { !$a->{_activity_queue} });
    $peer->do('UNLOCK TABLES');
    die "failed write throttled activity" if $a->{_identity_touch_ts}{$key};
    $verify->($speaker,0);
    $observe->();
    until_ready(sub { !$a->{_activity_queue} });
    $verify->($speaker,1);
    die "missing activity confirmation" unless $a->{_identity_touch_ts}{$key};
    $observe->();
    die "hourly throttle bypassed" if $a->{_activity_queue};
    delete $a->{_identity_touch_ts}{$key};
    $peer->do('UPDATE ACHIEVEMENT_PROFILE SET display_nick=?,last_seen_at=? WHERE id_achievement_profile=?',
        undef,'Renamed68',$old,$pid);
    $peer->do('UPDATE ACHIEVEMENT_IDENTITY SET last_seen_at=? WHERE id_achievement_profile=?',undef,$old,$pid);
    $observe->();
    until_ready(sub { !$a->{_activity_queue} });
    $verify->('Renamed68',0);
    die "obsolete alias acknowledged" if $a->{_identity_touch_ts}{$key};
    die "parent connection lost" unless $owner->{dbh}->ping;
    printf "MB1868_ACTIVITY=OK locked_pong_ms=%.2f recovery=ok rename=ok progress=73\n", $latency;
}

# Count real candidate scans on a guest prefix across two event scopes.
{
    package MB1826::Message;
    sub prefix { 'guest1826!id@unmatched.invalid' }
}
{
    my $message = bless {}, 'MB1826::Message';
    local $bot->{auth};
    my $db = $owner->{dbh};
    my $reads = 0;
    $db->{Callbacks} = {prepare => sub { ++$reads if $_[1] =~ /GROUP_CONCAT/; return }};
    for my $event (1..2) {
        local $bot->{_hostmask_event} = {message=>$message};
        for (1..3) {
            die "unexpected guest match" if Mediabot::Helpers::get_user_from_message($bot,$message);
        }
        die "wrong guest scan count" unless $reads == $event;
    }
    $db->{Callbacks} = {};
    print "MB1826_HOSTMASK=OK events=2 calls=6 scans=$reads\n";
}

# Use the disposable upgrade database and a local MODE sink. Four equal-time
# pages exercise MariaDB's DATETIME comparison and real affected-row counts.
{
    package MB1827::IRC;
    sub is_connected { 1 }
    sub nick_folded { 'qualifier' }
    sub send_message {
        my ($self, $cmd, undef, $target, $mode, $mask) = @_;
        die "unexpected MODE" unless $cmd eq 'MODE' && $mode eq '-b' && $target eq '#mb1814';
        push @{$self->{sent}}, $mask;
        return 1;
    }
}
{
    require Mediabot::Mediabot;
    require Mediabot::ChannelBan;
    my @masks = map { "*!*mb1827-$_\@example.invalid" } 1..100;
    my $insert = $peer->prepare(q{INSERT INTO CHANNEL_BAN(id_channel,mask,expires_at,active)
        VALUES(18140,?,'2001-01-01 00:00:00',1)});
    $insert->execute($_) for @masks;
    my $test = bless { db=>$owner, logger=>$log, channels=>$bot->{channels},
        irc=>bless({sent=>[]},'MB1827::IRC'), hChannelsNicks=>{$channel=>['qualifier']} }, 'Mediabot';
    my $db = $owner->{dbh};
    $test->{channel_ban}=Mediabot::ChannelBan->new(dbh=>$db,bot=>$test,logger=>$log);
    my ($reads,$writes,$checks) = (0,0,0);
    $db->{Callbacks} = {
        ping => sub { ++$checks; return },
        prepare => sub {
            ++$reads if $_[1] =~ /FROM CHANNEL_BAN/;
            ++$writes if $_[1] =~ /UPDATE CHANNEL_BAN/;
            return;
        },
    };
    for (1..4) {
        die "wrong expiry count" unless $test->process_expired_channel_bans == 25;
    }
    $db->{Callbacks} = {};
    die "wrong expiry order" unless "@masks" eq "@{$test->{irc}{sent}}";
    die "unexpected expiry SQL" unless $reads == 4 && $writes == 4 && $checks == 8;
    die "wrong expiry audit" unless $peer->selectrow_array(q{SELECT COUNT(*) FROM CHANNEL_BAN
        WHERE id_channel=18140 AND active=0 AND removed_by_nick='system' AND remove_reason='expired'}) == 100;
    # MB1836: the IRC transport must answer while each SQL operation is
    # still blocked. Confirm the lock timeouts and retry the write alone.
    $test->{loop} = $loop;
    my $async_mask = '*!*mb1836@example.invalid';
    $insert->execute($async_mask);
    my $running = sub {
        my ($label) = @_;
        return scalar grep { $_->{label} eq $label } Mediabot::AsyncWorker->active_workers($loop);
    };
    $peer->do('LOCK TABLES CHANNEL_BAN WRITE');
    $test->process_expired_channel_bans;
    until_ready(sub { $running->('ban_expiry_read') });
    my $read_ms = pong('expiry-read', sub {});
    die "PONG waited for expiry read" unless $running->('ban_expiry_read');
    until_ready(sub { !$test->{_expiry_worker} });
    $peer->do('UNLOCK TABLES');
    die "unexpected MODE on failed read" unless @{$test->{irc}{sent}} == 100;
    $peer->do('LOCK TABLES CHANNEL_BAN READ');
    $test->process_expired_channel_bans;
    until_ready(sub { $running->('ban_expiry_write') });
    my $write_ms = pong('expiry-write', sub {});
    die "PONG waited for expiry update" unless $running->('ban_expiry_write');
    until_ready(sub { !$test->{_expiry_worker} });
    $peer->do('UNLOCK TABLES');
    die "lost SQL retry" unless $test->{_expiry_batch} && $test->{irc}{sent}[100] eq $async_mask;
    my $active = sub { $peer->selectrow_array(
        'SELECT active FROM CHANNEL_BAN WHERE id_channel=18140 AND mask=?', undef, $async_mask) };
    die "unexpected SQL success" unless $active->();
    $test->process_expired_channel_bans;
    until_ready(sub { !$test->{_expiry_batch} });
    die "expiry recovery failed" if $active->() || @{$test->{irc}{sent}} != 101 || !$db->ping;
    printf "MB1836_EXPIRY=OK read_pong_ms=%.2f write_pong_ms=%.2f modes=1 retry=sql_only\n",
        $read_ms, $write_ms;
    delete $test->{channel_ban};
    print "MB1827_EXPIRY=OK bans=100 reads=$reads updates=$writes pings=$checks\n";
}

# The daily digest must leave the transport responsive even before opt-in
# has been established. Use a real child and intercept only final delivery.
{
    no warnings 'redefine';
    my @sent;
    local *Mediabot::Helpers::botPrivmsg = sub { push @sent, $_[2]; 1 };
    my $test = bless { db=>$owner, logger=>$log, channels=>$bot->{channels},
        loop=>$loop, irc=>bless({}, 'MB1827::IRC') }, 'Mediabot';
    my $ready = sub { !$test->{_daily_digest_pending} };
    my $probe = sub {
        my ($table) = @_;
        $peer->do("LOCK TABLES $table WRITE");
        my $ms = pong("digest-$table", sub { $test->post_onthisday_digest });
        die "missing digest worker" unless grep { $_->{label} eq 'onthisday_digest' }
            Mediabot::AsyncWorker->active_workers($loop);
        until_ready($ready);
        $peer->do('UNLOCK TABLES');
        die "unexpected digest after lock timeout" if @sent;
        return $ms;
    };
    my $policy = $probe->('CHANNEL_SET');
    $peer->do(q{INSERT INTO CHANNEL_SET(id_channel,id_chanset_list)
        SELECT 18140,id_chanset_list FROM CHANSET_LIST WHERE chanset='OnThisDayDigest'});
    $peer->do(q{INSERT INTO CHANNEL_LOG(id_channel,ts,event_type,nick,userhost,publictext)
        VALUES(18140,DATE_SUB(CURDATE(), INTERVAL 4 YEAR),'public','tester','fixture','digest')});
    my $history = $probe->('CHANNEL_LOG');
    $test->post_onthisday_digest;
    $test->post_onthisday_digest;
    until_ready($ready);
    die "missing or duplicate digest" unless @sent == 3 && $sent[2] =~ /most active: tester/;
    printf "MB1839_DIGEST=OK policy_pong_ms=%.2f history_pong_ms=%.2f\n", $policy, $history;
}

# The sender must answer PING while each policy read waits in a real worker.
{
    package MB1844::IRC;
    sub is_connected { 1 }
    sub nick_folded { 'qualifier' }
    sub do_PRIVMSG { my ($self,%args)=@_; push @{$self->{sent}}, $args{text}; 1 }
}
{
    no warnings qw(once redefine);
    require Mediabot::IRC::OutputRules;
    local *Mediabot::Helpers::logBotAction = sub { 1 };
    local *Mediabot::Helpers::noticeConsoleChan = sub { 1 };
    my $sink = bless {sent=>[]}, 'MB1844::IRC';
    my $test = bless { db=>$owner, logger=>$log, channels=>$bot->{channels},
        loop=>$loop, irc=>$sink, metrics=>Mediabot::Metrics->new(enabled=>1), _output_rules_pid=>$$ }, 'Mediabot';
    $peer->do(q{INSERT INTO CHANNEL_SET(id_channel,id_chanset_list)
        SELECT 18140,id_chanset_list FROM CHANSET_LIST WHERE chanset IN ('NoColors','AntiFlood')});
    $peer->do(q{INSERT INTO CHANNEL_FLOOD(id_channel,nbmsg_max) VALUES(18140,10)});
    $peer->do(q{INSERT INTO BADWORDS(id_channel,badword) VALUES(18140,'forbidden')});
    my $pending = sub { $test->{_output_rules}{$channel}{pending} };
    my $invalidate = sub { Mediabot::IRC::OutputRules::invalidate($test,$channel) };
    my @times;
    for my $table (qw(CHANSET_LIST CHANNEL_SET BADWORDS CHANNEL_FLOOD)) {
        $invalidate->();
        $peer->do("LOCK TABLES $table WRITE");
        Mediabot::Helpers::botPrivmsg($test,$channel,'forbidden');
        Mediabot::Helpers::botAction($test,$channel,'unverified');
        until_ready(sub { scalar grep { $_->{label} eq 'output_rules' }
            Mediabot::AsyncWorker->active_workers($loop) });
        # Observe the actual lock wait before submitting the probe.
        until_ready(sub {
            my $rows = $owner->{dbh}->selectall_arrayref('SHOW FULL PROCESSLIST', {Slice=>{}});
            return scalar grep { ($_->{Info} // '') =~ /\b$table\b/i
                && ($_->{State} // '') =~ /lock/i } @$rows;
        });
        push @times, sprintf('%.2f',pong("rules-$table", sub {}));
        die "PONG waited for rules" unless $pending->();
        until_ready(sub { !$pending->() });
        $peer->do('UNLOCK TABLES');
        die "unexpected delivery after failed rule load" if @{$sink->{sent}};
    }
    $invalidate->();
    Mediabot::Helpers::botPrivmsg($test,$channel,"\x02first\x02");
    Mediabot::Helpers::botPrivmsg($test,$channel,'forbidden');
    Mediabot::Helpers::botAction($test,$channel,'last');
    until_ready(sub { !$pending->() });
    die "lost or unfiltered output" unless @{$sink->{sent}} == 2
        && $sink->{sent}[0] eq 'first' && $sink->{sent}[1] eq "\1ACTION last\1";
    die "parent connection lost" unless $owner->{dbh}->ping;
    my $counts = join ',', map { $test->{metrics}->get("mediabot_output_rule_${_}_total") // 'absent' }
        qw(successes errors discards immediate_misses);
    die "unexpected rule counts $counts" unless $counts eq '1,4,8,0';
    print "MB1853_OUTPUT_METRICS=OK successes=1 errors=4 discards=8 immediate_misses=0\n";
    print "MB1844_OUTPUT_RULES=OK locked_pong_ms=@times recovery=ok\n";
}

# MB1877: hide the mask column on one disposable connection only.
{
    package MB1877::Bot;
    sub get_user_from_message { goto &Mediabot::Helpers::get_user_from_message }
    package MB1877::Message;
    sub prefix { 'Guest77!id@fixture.invalid' }
}
{
    my $db = bless {logger=>$log,errors=>[]},'MB1814::Owner';
    my $h = $db->_connect;
    my $meter = Mediabot::Metrics->new(enabled=>1);
    my $b = bless {db=>$db,dbh=>$h,logger=>$log,metrics=>$meter},'MB1877::Bot';
    my $a = bless {storage=>'db',bot=>$b,logger=>$log,
        _channel_ids=>{$channel=>18140}},'Mediabot::Achievements';
    my $observe = sub {
        my $msg = bless {},'MB1877::Message';
        local $b->{_hostmask_event} = {message=>$msg};
        return $a->observe_identity('Guest77',$channel,'id@fixture.invalid',$msg);
    };
    my $count = sub {
        return $peer->selectrow_array(q{SELECT COUNT(*) FROM ACHIEVEMENT_PROFILE
            WHERE id_channel=18140 AND display_nick='Guest77'});
    };
    $h->do('CREATE TEMPORARY TABLE USER_HOSTMASK (id_user BIGINT, id_user_hostmask BIGINT)')
        or die "cannot isolate masks";
    die "unexpected guest profile" if defined($observe->()) || $count->();
    die "missing mask failure" unless grep { $_ == 1054 } @{$db->{errors}};
    $h->do('DROP TEMPORARY TABLE USER_HOSTMASK') or die "mask recovery";
    $h->do('CREATE TEMPORARY TABLE USER_HOSTMASK (id_user BIGINT, id_user_hostmask BIGINT, hostmask VARCHAR(255))') or die "empty masks";
    my $aliases = 0;
    $h->{Callbacks} = {prepare => sub {
        ++$aliases if $_[1] =~ /FROM ACHIEVEMENT_IDENTITY\s+WHERE id_channel = \? AND (?:userhost|nick) =/;
        return;
    }};
    my $pid = $observe->();
    die "guest recovery" unless $pid && $count->()==1 && $observe->()==$pid;
    $h->{Callbacks} = {};
    die "guest alias reads=$aliases" unless $aliases == 1;
    print "MB1899_ALIAS=OK reads=1 repeat=warm\n";
    my ($accounts) = $peer->selectrow_array('SELECT COUNT(*) FROM USER');
    die "unexpected resolver outcomes" unless
        $meter->get('mediabot_account_lookups_total',{result=>'error'}) == 1
        && $meter->get('mediabot_account_lookups_total',{result=>'guest'}) == 1
        && $meter->get('mediabot_account_candidates_total') == $accounts
        && $meter->get('mediabot_account_lookup_duration_seconds')->{count} == 2;
    print "MB1879_ACCOUNT=OK errors=1 guests=1 timed=2 candidates=$accounts\n";
    $h->disconnect;
    print "MB1877_IDENTITY=OK error=1054 deferred=1 retry=ok profiles=1\n";
}

# MB1875: count DBI round trips with real channel rows, then retire the
# connection between two reads without disturbing the main fixture owner.
{
    my $room = '#mb1875';
    $peer->do('INSERT INTO CHANNEL (id_channel,name) VALUES (18750,?)',undef,$room);
    $peer->do(q{INSERT INTO CHANNEL_SET(id_channel,id_chanset_list)
        SELECT 18750,id_chanset_list FROM CHANSET_LIST WHERE chanset IN ('Hailo','Quip')});
    my $db = bless {logger=>$log,errors=>[]},'MB1814::Owner';
    my $h = $db->_connect;
    my $test = {db=>$db,logger=>$log};
    my ($pings,$reads)=(0,0);
    $h->{Callbacks} = {
        ping=>sub { ++$pings; return },
        prepare=>sub { ++$reads; return },
    };
    my $check = sub {
        my $policy=Mediabot::Hailo::hailo_channel_policy($test,$room);
        die "unexpected Hailo policy" unless join('', @{$policy}{qw(master learn respond chatter)}) eq '1000';
        die "unexpected ratio" unless Mediabot::Hailo::get_hailo_channel_ratio($test,$room)==-1;
        die "unexpected admission" unless join('',Mediabot::Helpers::wit_quip_enabled($test,$room)) eq '01';
    };
    $check->();
    die "cold reads=$reads pings=$pings" unless $reads==10 && $pings==3;
    ($reads,$pings)=(0,0);
    $check->();
    die "warm reads=$reads pings=$pings" if $reads || $pings;
    delete @$test{qw(_chanset_cache _hailo_ratio_cache _hailo_optional_chanset_ids)};
    $check->();
    die "refresh reads=$reads pings=$pings" unless $reads==5 && $pings==3;
    # MB1901: retain the master and expire all three optional memberships.
    $peer->do(q{INSERT INTO CHANNEL_SET(id_channel,id_chanset_list)
        SELECT 18750,id_chanset_list FROM CHANSET_LIST WHERE chanset = 'HailoChatter'});
    for my $case (
        ['MB1901', [qw(hailolearn hailorespond hailochatter)]],
        ['MB1902', [qw(hailorespond hailochatter)]],
    ) {
        my ($label, $expired) = @$case;
        for my $name (@$expired) {
            my $id = $test->{_chansetlist_cache}{$name} or die "missing $name";
            delete $test->{_chanset_cache}{"$room\x00$id"};
        }
        $reads = 0;
        my $before = scalar @{$db->{errors}};
        $peer->do('LOCK TABLES CHANNEL_SET WRITE');
        my $locked = Mediabot::Hailo::hailo_channel_policy($test,$room);
        $peer->do('UNLOCK TABLES');
        die "$label Hailo timeout reads=$reads" unless $reads == 1
            && @{$db->{errors}} > $before && $db->{errors}[-1] == 1205
            && join('', @{$locked}{qw(master learn respond chatter)}) eq '1000';
        my $retry = Mediabot::Hailo::hailo_channel_policy($test,$room);
        die "Hailo recovery" unless join('', @{$retry}{qw(master learn respond chatter)}) eq '1001';
        print "${label}_HAILO=OK timeout=1205 reads=1 recovery=immediate\n";
    }
    # MB1903: warm master, no optional catalogue IDs. Verify the lock
    # does not suppress an independent membership read for a known ID.
    for my $mixed (0,1) {
        my $respond = $test->{_chansetlist_cache}{hailorespond} or die "missing Respond";
        delete $test->{_hailo_optional_chanset_ids};
        delete @{$test->{_chansetlist_cache}}{qw(hailolearn hailochatter)};
        if ($mixed) {
            delete $test->{_chanset_cache}{"$room\x00$respond"};
        } else {
            delete $test->{_chansetlist_cache}{hailorespond};
        }
        $reads = 0;
        my $before = scalar @{$db->{errors}};
        $peer->do('LOCK TABLES CHANSET_LIST WRITE');
        my $blocked = Mediabot::Hailo::hailo_channel_policy($test,$room);
        $peer->do('UNLOCK TABLES');
        die "catalogue timeout mixed=$mixed reads=$reads" unless $reads == 1 + $mixed
            && @{$db->{errors}} == $before + 1 && $db->{errors}[-1] == 1205
            && join('', @{$blocked}{qw(master learn respond chatter)}) eq '1000';
        die "independent membership skipped" if $mixed
            && !exists $test->{_chanset_cache}{"$room\x00$respond"};
        my $retry = Mediabot::Hailo::hailo_channel_policy($test,$room);
        die "catalogue recovery" unless join('', @{$retry}{qw(master learn respond chatter)}) eq '1001'
            && $test->{_chansetlist_cache}{hailorespond} && $test->{_chansetlist_cache}{hailolearn};
    }
    print "MB1903_HAILO=OK catalogue_timeout=1205 mixed=ok recovery=immediate\n";
    # MB1904: start with cold IDs, then expire only the memberships.
    $peer->do(q{INSERT INTO CHANNEL_SET(id_channel,id_chanset_list)
        SELECT 18750,id_chanset_list FROM CHANSET_LIST WHERE chanset = 'LangES'});
    my $lang = sub { Mediabot::Helpers::channel_lang($test,$room) };
    for my $table (qw(CHANSET_LIST CHANNEL_SET)) {
        if ($table eq 'CHANNEL_SET') {
            for my $name (qw(langfr langes)) {
                my $id = $test->{_chansetlist_cache}{$name} or die "missing $name";
                delete $test->{_chanset_cache}{"$room\x00$id"};
            }
        }
        $reads = 0;
        my $before = scalar @{$db->{errors}};
        $peer->do("LOCK TABLES $table WRITE");
        my $fallback = $lang->();
        $peer->do('UNLOCK TABLES');
        die "language timeout $table reads=$reads" unless $reads == 1 && $fallback eq 'en'
            && @{$db->{errors}} == $before + 1 && $db->{errors}[-1] == 1205;
        die "language recovery $table" unless $lang->() eq 'es';
    }
    print "MB1904_LANG=OK catalogue=1 membership=1 recovery=es\n";
    delete $test->{_chanset_cache};
    ($reads,$pings)=(0,0);
    $peer->do('LOCK TABLES CHANNEL_SET WRITE');
    my @blocked = Mediabot::Helpers::wit_quip_enabled($test,$room);
    $peer->do('UNLOCK TABLES');
    die "paired membership timeout reads=$reads" unless join('',@blocked) eq '00'
        && $reads == 1 && $db->{errors}[-1] == 1205;
    die "membership recovery" unless join('',Mediabot::Helpers::wit_quip_enabled($test,$room)) eq '01';
    print "MB1898_MEMBERSHIP=OK timeout=1205 reads=1 recovery=immediate\n";
    # MB1905: the Quip catalogue is accessible, but a cold grant would
    # require returning to the same locked membership table.
    delete $test->{_chanset_cache};
    delete $test->{_chansetlist_cache}{quip};
    my $before_wit = scalar @{$db->{errors}};
    $reads = 0;
    $peer->do('LOCK TABLES CHANNEL_SET WRITE');
    my @mixed = Mediabot::Helpers::wit_quip_enabled($test,$room);
    $peer->do('UNLOCK TABLES');
    die "mixed Wit timeout reads=$reads" unless $reads == 1 && join('',@mixed) eq '00'
        && @{$db->{errors}} == $before_wit + 1 && $db->{errors}[-1] == 1205
        && !exists $test->{_chansetlist_cache}{quip};
    die "mixed Quip recovery" unless join('',Mediabot::Helpers::wit_quip_enabled($test,$room)) eq '01';
    print "MB1905_WIT=OK timeout=1205 reads=1 recovery=immediate\n";
    # MB1908: Quip remains enabled while Wit times out before language selection.
    for my $table (qw(CHANSET_LIST CHANNEL_SET)) {
        my $bot = {db=>$db,logger=>$log};
        my $line = sub {
            my $scope = {stop_on_chanset_timeout=>1};
            my @flags = Mediabot::Helpers::wit_quip_enabled($bot,$room,$scope);
            return join('',@flags).'/'.Mediabot::Helpers::channel_lang($bot,$room,$scope);
        };
        die "language fixture" unless $line->() eq '01/es';
        for my $name (qw(wit langfr langes)) {
            my $id = $bot->{_chansetlist_cache}{$name} or die "missing $name";
            delete $bot->{_chanset_cache}{"$room\x00$id"};
            delete $bot->{_chansetlist_cache}{$name} if $table eq 'CHANSET_LIST';
        }
        $reads = 0;
        my $before = scalar @{$db->{errors}};
        $peer->do("LOCK TABLES $table WRITE");
        my $result = $line->();
        $peer->do('UNLOCK TABLES');
        die "Quip language $table reads=$reads" unless $result eq '01/en' && $reads == 1
            && @{$db->{errors}} == $before + 1 && $db->{errors}[-1] == 1205;
        die "Quip language retry" unless $line->() eq '01/es';
    }
    print "MB1908_LANG=OK catalogue=1 membership=1 recovery=es\n";
    # MB1906: only the current public line shares Spark lock failures.
    for my $table (qw(CHANSET_LIST CHANNEL_SET)) {
        my $bot = {db=>$db,logger=>$log};
        my $line = sub {
            my $scope = {stop_on_chanset_timeout=>1};
            Mediabot::Helpers::chanset_enabled($bot,$room,'Spark',_reads=>$scope);
            return join('',Mediabot::Helpers::wit_quip_enabled($bot,$room,$scope));
        };
        if ($table eq 'CHANNEL_SET') {
            die "Spark fixture" unless $line->() eq '01' && $bot->{_chansetlist_cache}{spark};
            delete $bot->{_chanset_cache};
        }
        my $before = scalar @{$db->{errors}};
        $reads = 0;
        $peer->do("LOCK TABLES $table WRITE");
        my $flags = $line->();
        $peer->do('UNLOCK TABLES');
        die "Spark $table reads=$reads" unless $reads == 1 && $flags eq '00'
            && @{$db->{errors}} == $before + 1 && $db->{errors}[-1] == 1205;
        die "Spark $table recovery" unless $line->() eq '01';
    }
    print "MB1906_SPARK=OK catalogue=1 membership=1 recovery=immediate\n";
    # MB1907: Hailo runs inline when the exclusion check is already resolved.
    for my $table (qw(CHANSET_LIST CHANNEL_SET)) {
        my $bot = {db=>$db,logger=>$log};
        if ($table eq 'CHANNEL_SET') {
            for my $flag (qw(Hailo Spark Wit Quip)) {
                die "missing $flag" unless Mediabot::Helpers::getIdChansetList($bot,$flag);
            }
        }
        my $before = scalar @{$db->{errors}};
        $reads = 0;
        $peer->do("LOCK TABLES $table WRITE");
        my $timeouts = {};
        Mediabot::Hailo::hailo_observe_public_line($bot,channel=>$room,text=>'hello',_timeouts=>$timeouts);
        my $scope = {stop_on_chanset_timeout=>1, %$timeouts};
        Mediabot::Helpers::chanset_enabled($bot,$room,'Spark',_reads=>$scope);
        my $flags = join('',Mediabot::Helpers::wit_quip_enabled($bot,$room,$scope));
        $peer->do('UNLOCK TABLES');
        die "Hailo to Spark $table reads=$reads" unless $reads == 1 && $flags eq '00'
            && @{$db->{errors}} == $before + 1 && $db->{errors}[-1] == 1205;
        die "Quip retry" unless join('',Mediabot::Helpers::wit_quip_enabled($bot,$room)) eq '01';
    }
    print "MB1907_CONTEXT=OK catalogue=1 membership=1 recovery=immediate\n";
    $h->{Callbacks}={};
    my $scope={};
    my $probe={db=>$db};
    my $id=Mediabot::Helpers::getIdChansetList($probe,'Quip',undef,$scope);
    die "missing Quip ID" unless $id;
    my $old=$h->selectrow_array('SELECT CONNECTION_ID()');
    $h->disconnect;
    die "failed to recover membership" unless Mediabot::Helpers::getIdChannelSet($probe,$room,$id,$scope);
    die "stale session" if $db->{dbh}->selectrow_array('SELECT CONNECTION_ID()') == $old;
    $db->{dbh}->disconnect;
    print "MB1875_CHECKS=OK SQL/ping cold=10/3 warm=0/0 refresh=5/3 reconnect=ok\n";
}

# MB1897: fail one grouped revocation, then retry after a fresh login.
{
    require Mediabot::Auth;
    my $db = bless {logger=>$log,errors=>[]},'MB1814::Owner';
    my $h = $db->_connect;
    my $a = Mediabot::Auth->new(dbh=>$h,logger=>$log);
    $peer->do('UPDATE USER SET auth=1 WHERE id_user IN (97811,97812)');
    $a->set_session_user("n$_",{id_user=>$_,logged_in_at=>1}) for 97811,97812;
    $peer->begin_work;
    $peer->selectrow_array('SELECT auth FROM USER WHERE id_user=97811 FOR UPDATE');
    die "expiry lock" unless $a->cleanup_stale_sessions == 2 && !$a->session_count
        && $db->{errors}[-1] == 1205 && keys(%{$a->{expired_uids}})==2;
    $peer->rollback;
    $a->set_session_user('fresh',{id_user=>97812});
    $a->cleanup_stale_sessions;
    die "expiry retry" if keys(%{$a->{expired_uids}})
        || $peer->selectrow_array('SELECT auth FROM USER WHERE id_user=97811') != 0
        || $peer->selectrow_array('SELECT auth FROM USER WHERE id_user=97812') != 1;
    $h->disconnect;
    print "MB1897_EXPIRY=OK timeout=1205 retry=ok fresh=preserved\n";
}

# MB1933: exercise Mediabot::DB::_connect itself, including the session
# statements, on the disposable socket. Keep this probe's counters separate.
{
    package MB1933::Config;
    sub get { $_[0]{$_[1]} }
}
{
    my $conf = bless {
        'mysql.MAIN_PROG_DDBNAME' => $name,
        'mysql.MAIN_PROG_DBUSER' => 'root',
    }, 'MB1933::Config';
    my $meter = Mediabot::Metrics->new(enabled=>1);
    my $db = bless {conf=>$conf, logger=>$log, charset_mode=>'utf8mb4'}, 'Mediabot::DB';
    my $connect = DBI->can('connect');
    my @opened;
    no warnings 'redefine';
    local *DBI::connect = sub {
        my ($class, $requested, $user, $pass, $attrs) = @_;
        die "unexpected reconnect configuration" unless $requested =~ /^DBI:MariaDB:database=\Q$name\E;/
            && $user eq 'root' && $pass eq '' && $attrs->{AutoCommit}
            && defined($attrs->{mariadb_auto_reconnect}) && !$attrs->{mariadb_auto_reconnect};
        my $h = $connect->($class, $dsn, $user, $pass, $attrs) or die "fixture connect failed";
        push @opened, $h;
        return $h;
    };
    my $old = $db->_connect or die "initial session failed";
    my $client = {db=>$db, logger=>$log, auth=>{}};
    $db->bind_legacy_bot($client);
    $db->set_metrics($meter);
    my ($id,$schema) = $old->selectrow_array('SELECT CONNECTION_ID(), DATABASE()');
    die "unexpected fixture session" unless $schema eq $name && $id =~ /\A[1-9][0-9]*\z/
        && $id != $peer->selectrow_array('SELECT CONNECTION_ID()');
    $peer->do("KILL CONNECTION $id");

    my $rejected;
    {
        # Reject only the final SET. MariaDB executes the invalid statement.
        my $statement = \&Mediabot::DB::_session_statement;
        local *Mediabot::DB::_session_statement = sub {
            my ($h,$logger,$sql,$phase) = @_;
            if ($phase eq 'timezone') {
                $sql = q{SET time_zone = '+99:99'};
                $h->{HandleError} = sub {
                    $rejected = $_[1]->err;
                    return 0;
                };
            }
            return $statement->($h,$logger,$sql,$phase);
        };
        die "bad session accepted" if $db->ensure_connected;
    }
    die "rejected session published or left open" unless ($rejected // 0) == 1298 && @opened == 2
        && !$opened[1]{Active} && !$db->dbh
        && !defined($client->{dbh}) && !defined($client->{auth}{dbh});
    for my $gauge (qw(mediabot_db_up mediabot_db_connected)) {
        die "missing down state" unless ($meter->get($gauge) // -1) == 0;
    }
    die "premature periodic retry" if $db->keepalive_tick || @opened != 2
        || $meter->get('mediabot_db_keepalive_skips_total') != 1;

    my $live = Mediabot::Helpers::current_dbh($client) or die "foreground recovery failed";
    my ($new,$zone,$charset,$collation) = $live->selectrow_array(
        'SELECT CONNECTION_ID(), @@session.time_zone, @@session.character_set_client, @@session.collation_connection');
    die "incorrect replacement session" unless $new && $new != $id && $zone eq '+00:00'
        && $charset eq 'utf8mb4' && $collation eq 'utf8mb4_unicode_ci'
        && $live == $client->{dbh} && $live == $client->{auth}{dbh}
        && $db->ensure_connected == $live && @opened == 3;
    for my $gauge (qw(mediabot_db_up mediabot_db_connected)) {
        die "missing recovery" unless $meter->get($gauge) == 1;
    }
    for my $result (qw(failed ok)) {
        die "incorrect reconnect count" unless $meter->get('mediabot_db_reconnects_total',{result=>$result}) == 1;
    }
    $live->disconnect;
    print "MB1933_RECONNECT=OK error=1298 rejected=1 skipped=1 recovered=1 reused=1 utc=ok utf8mb4=ok\n";
}

$owner->{dbh}->disconnect;
$peer->disconnect;
print "MB1814_WRITE_RECOVERY=OK tables=2 timeouts=2 reconnects=2\n";
