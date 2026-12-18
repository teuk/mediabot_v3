package Mediabot::ChannelLog::Writer;

use strict;
use warnings;
use IO::Handle ();
use Scalar::Util qw(weaken);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();

use constant CAPACITY => 4096;
use constant BATCH => 64;

sub _warn {
    my ($bot, $reason) = @_;
    eval { $bot->{logger}->log(1, "CHANNEL_LOG writer: $reason") };
}

sub _queue_metrics {
    my ($bot, $q) = @_;
    my $metrics = $bot->{metrics} or return;
    my $rows = $q->{rows};
    eval { $metrics->set_channel_log_queue(scalar @$rows, @$rows ? $rows->[0][2] : undef) };
}

sub enqueue {
    my ($bot, $channel, $type, $nick, $host, $text) = @_;
    return if $bot->{Quit};
    my $q = $bot->{_channel_log_writer} ||= { rows => [] };
    if (@{$q->{rows}} >= CAPACITY) {
        eval { $bot->{metrics}->inc('mediabot_channel_log_rejections_total') } if $bot->{metrics};
        _warn($bot, 'queue full, rejecting new events') unless $q->{full}++;
        return;
    }
    my $cached = defined($channel) && $bot->{channels} ? $bot->{channels}{lc $channel} : undef;
    my $id = $cached ? eval { $cached->get_id } : undef;
    push @{$q->{rows}}, [$channel, $id, time(), map { substr($_ // '', 0, 255) }
        ($type, $nick, $host)];
    push @{$q->{rows}[-1]}, $text;
    _queue_metrics($bot, $q);
    _arm($bot, $q, 0.1) unless $q->{busy};
    return 1;
}

sub _arm {
    my ($bot, $q, $delay) = @_;
    return if $bot->{Quit};
    $q->{busy} = 1;
    my $loop = $bot->{loop};
    weaken($bot);
    my $ok = eval {
        $loop->watch_time(after => $delay, code => sub {
            return unless $bot && !$bot->{Quit} && ($bot->{_channel_log_writer} // 0) == $q;
            _drain($bot, $q);
        });
        1;
    };
    unless ($ok) {
        delete $q->{busy};
        _warn($bot, 'timer unavailable');
    }
}

# The whole prefix commits in one InnoDB transaction. Send its first generated
# key before COMMIT so a lost worker reply can be reconciled on a new session.
sub _transaction {
    my ($db, $batch, $receipt, $pipe) = @_;
    if ($receipt) {
        my ($exists) = $db->selectrow_array(
            'SELECT id_channel_log FROM CHANNEL_LOG WHERE id_channel_log=? FOR UPDATE',
            undef, $receipt);
        return 0 if defined $exists;
    }
    my (%ids, @bind, @values);
    my $missing = 0;
    for my $row (@$batch) {
        my ($name, $cached, @event) = @$row;
        my $id;
        if (defined $name) {
            unless (exists $ids{$name}) {
                ($ids{$name}) = $db->selectrow_array(
                    'SELECT id_channel FROM CHANNEL WHERE name=? LOCK IN SHARE MODE', undef, $name);
            }
            $id = $ids{$name};
            if (!defined($id) || (defined($cached) && $cached ne $id)) {
                ++$missing;
                next;
            }
        }
        push @values, '(?,FROM_UNIXTIME(?),?,?,?,?)';
        push @bind, $id, @event;
    }
    if (@values) {
        my $n = $db->do('INSERT INTO CHANNEL_LOG (id_channel,ts,event_type,nick,userhost,publictext) VALUES '
            . join(',', @values), undef, @bind);
        die "incomplete insert\n" unless $n == @values;
        if ($pipe) {
            my ($id) = $db->selectrow_array('SELECT LAST_INSERT_ID()');
            die "missing receipt\n" unless $id && $id =~ /\A[0-9]{1,20}\z/;
            die "receipt failed\n" unless syswrite($pipe, $id) == length($id);
        }
    }
    return $missing;
}

sub _write {
    my ($bot, $batch, $receipt, $pipe) = @_;
    my ($db) = $bot->{db}->connect_isolated_handle;
    die "connection unavailable\n" unless $db;
    my $missing;
    my $ok = eval {
        $db->{RaiseError} = 1;
        $db->do('SET SESSION innodb_lock_wait_timeout=1, lock_wait_timeout=1');
        $db->begin_work;
        $missing = _transaction($db, $batch, $receipt, $pipe);
        $db->commit;
        1;
    };
    eval { $db->rollback unless $db->{AutoCommit} } unless $ok;
    eval { $db->disconnect };
    die "log write failed\n" unless $ok;
    return { committed => scalar @$batch, missing => $missing };
}

sub _batch {
    my ($q) = @_;
    my $n = @{$q->{rows}};
    $q->{count} ||= $n > BATCH ? BATCH : $n;
    return [ @{$q->{rows}}[0 .. $q->{count}-1] ];
}

sub _harvest {
    my ($q) = @_;
    my $reader = $q->{reader} or return 1;
    my $n = sysread($reader, my $id, 64);
    return 0 unless defined $n;
    delete $q->{reader};
    $q->{receipt} = $id if $n;
    return 1;
}

sub _ack {
    my ($bot, $q, $value) = @_;
    _warn($bot, "skipped $value->{missing} stale channel events") if $value->{missing};
    splice @{$q->{rows}}, 0, $q->{count};
    _queue_metrics($bot, $q);
    delete @$q{qw(count receipt failures full)};
    delete $bot->{_channel_log_writer} unless @{$q->{rows}};
}

sub _retry {
    my ($bot, $q) = @_;
    eval { $bot->{metrics}->inc('mediabot_channel_log_retries_total') } if $bot->{metrics};
    my $n = ++$q->{failures};
    _warn($bot, 'batch pending, retrying') if $n == 1 || $n % 60 == 0;
    _arm($bot, $q, $n > 5 ? 5 : 0.1 * (2 ** $n));
}

sub _drain {
    my ($bot, $q) = @_;
    return _retry($bot, $q) unless _harvest($q);
    my $batch = _batch($q);
    pipe(my $reader, my $writer) or return _retry($bot, $q);
    $reader->blocking(0);
    $q->{reader} = $reader;
    my $finished;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        close $writer if defined fileno($writer);
        my $value = $result->{value};
        return _retry($bot, $q) unless _harvest($q) && $result->{ok}
            && ref($value) eq 'HASH' && ($value->{committed} // 0) == @$batch;
        _ack($bot, $q, $value);
        _arm($bot, $q, 0.01) if @{$q->{rows}};
    };
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->{loop}, label => 'channel_log_write', timeout => 10,
            child => sub {
                $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh};
                $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db}{dbh};
                return _write($bot, $batch, $q->{receipt}, $writer);
            },
            on_done => $done,
        );
    };
    close $writer if defined fileno($writer);
    $done->({ok => 0}) unless $worker;
}

# Called only after shutdown_loop has retired all children and callbacks.
sub finish {
    my ($bot) = @_;
    my $q = $bot->{_channel_log_writer} or return;
    my $end = clock_gettime(CLOCK_MONOTONIC) + 3;
    while (@{$q->{rows}} && clock_gettime(CLOCK_MONOTONIC) < $end && _harvest($q)) {
        my $value = eval { _write($bot, _batch($q), $q->{receipt}) } or last;
        _ack($bot, $q, $value);
    }
    _warn($bot, scalar(@{$q->{rows}}) . ' events unconfirmed at exit') if @{$q->{rows}};
}

1;
