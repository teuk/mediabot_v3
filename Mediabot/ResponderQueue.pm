package Mediabot::ResponderQueue;

use strict;
use warnings;
use Digest::SHA ();
use Scalar::Util qw(weaken);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

use constant CAPACITY => 128;
use constant BATCH => 16;
use constant MAX_AGE => 3;

# Keep the original SQL collation, scope and first-row selection.
use constant SCOPE => ' FROM RESPONDERS LEFT JOIN CHANNEL ON CHANNEL.id_channel = RESPONDERS.id_channel WHERE ((CHANNEL.name = ? AND CHANNEL.id_channel IS NOT NULL) OR RESPONDERS.id_channel = 0) AND RESPONDERS.responder = ?';
use constant LOOKUP => 'SELECT RESPONDERS.answer, RESPONDERS.chance' . SCOPE;
use constant DELIVERY => 'SELECT RESPONDERS.id_responders, RESPONDERS.answer, RESPONDERS.hits' . SCOPE;

sub now { clock_gettime(CLOCK_MONOTONIC) }

sub key {
    my ($channel, $text) = @_;
    my $bytes = (utf8::is_utf8($channel) ? 1 : 0)
        . (utf8::is_utf8($text) ? 1 : 0) . length($channel) . ':' . $channel . $text;
    utf8::encode($bytes);
    return Digest::SHA::sha256($bytes);
}

sub cached {
    my ($bot, $key, $now) = @_;
    my $cache = $bot->{_responder_misses} or return 0;
    # Expiry mutates both structures. A failed eviction must not escape
    # the IRC handler or leave a batch permanently busy.
    my $hit;
    eval {
        my ($queue, $seen) = @$cache{qw(order seen)};
        while (@$queue && $now - $seen->{$queue->[0]} >= 1) {
            delete $seen->{shift @$queue};
        }
        $hit = exists $seen->{$key};
        1;
    } or do {
        delete $bot->{_responder_misses};
        _warn($bot, 'cache read failed');
        return 0;
    };
    return $hit;
}

sub remember {
    my ($bot, $key, $start) = @_;
    my $cache = $bot->{_responder_misses} ||= {order => [], seen => {}};
    my ($queue, $seen) = @$cache{qw(order seen)};
    return if exists $seen->{$key};
    delete $seen->{shift @$queue} if @$queue >= 256;
    push @$queue, $key;
    $seen->{$key} = $start;
}

# Publish only in the parent. Telemetry must never affect the IRC decision.
sub _count {
    my ($bot, $name, $value) = @_;
    return unless $bot->{metrics};
    eval { $bot->{metrics}->add("mediabot_responder_${name}_total", $value // 1) };
}

sub _depth {
    my ($bot, $rows) = @_;
    return unless $bot->{metrics};
    eval { $bot->{metrics}->set('mediabot_responder_queue_depth', scalar @$rows) };
}

sub _warn {
    my ($bot, $reason) = @_;
    eval { $bot->{logger}->log(1, "Responder: $reason") };
}

# Worker refusal may call on_done inline. Always settle exactly once.
sub run {
    my ($bot, $label, $work, $callback) = @_;
    my $finished;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        unless ($result->{ok}) {
            my $sql = ($result->{error} // '') eq 'worker_exception'
                && ($result->{detail} // '') eq 'responder_sql_error';
            _count($bot, $sql ? 'sql_errors' : 'worker_errors');
            _warn($bot, "$label unavailable");
        }
        eval { $callback->($result->{ok} ? $result->{value} : undef); 1 }
            or _warn($bot, "$label callback failed");
    };
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->{loop}, label => $label, timeout => 2,
            child => sub {
                $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh};
                $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db}{dbh};
                my ($db) = eval { $bot->{db}->connect_isolated_handle };
                die "responder_sql_error\n" unless $db;
                # Send a fixed marker across the pipe, never the driver diagnostic.
                $db->{HandleError} = sub { die "responder_sql_error\n" };
                $db->{RaiseError} = 1;
                $db->do('SET SESSION innodb_lock_wait_timeout=1, lock_wait_timeout=1')
                    or die "responder_sql_error\n";
                my $value = $work->($db);
                $db->disconnect;
                return $value;
            },
            on_done => $done,
        );
    };
    $done->({ok => 0}) unless $worker;
}

# A cached miss runs in the IRC receive handler, outside the worker guard.
# A false return is valid; only an exception should produce a diagnostic.
sub _invoke_turn {
    my ($bot, $callback, $chance) = @_;
    my $want = wantarray;
    my (@results, $result);
    eval {
        if (!defined $want) { $callback->($bot, $chance) }
        elsif ($want)       { @results = $callback->($bot, $chance) }
        else                { $result = $callback->($bot, $chance) }
        1;
    } or do {
        _warn($bot, 'turn failed');
        return;
    };
    return $want ? @results : $result;
}

sub enqueue {
    my ($bot, $channel, $text, $callback) = @_;
    my $binding = capture_delivery_context($bot, $channel);
    return unless delivery_context_current($bot, $binding);
    my $q = $bot->{_responder_queue} ||= {rows => []};
    if (@{$q->{rows}} >= CAPACITY) {
        # FIFO timestamps are monotonic. Only inspect the oldest waiting
        # turn, leaving the prefix owned by the active lookup untouched.
        my $first = $q->{in_flight} // 0;
        my $waiting = $q->{rows}[$first];
        if (!$waiting || now() - $waiting->{start} < MAX_AGE) {
            _count($bot, 'rejections');
            _warn($bot, 'queue full, dropping new turns') unless $q->{full}++;
            return;
        }
        splice @{$q->{rows}}, $first, 1;
        _count($bot, 'expirations');
    }
    _count($bot, 'lookups');
    my $key = key($channel, $text);
    my $start = now();
    if (!$q->{busy} && cached($bot, $key, $start)) {
        _count($bot, 'cache_hits');
        return _invoke_turn($bot, $callback, 100);
    }
    push @{$q->{rows}}, {
        channel => $channel, text => $text, key => $key, binding => $binding,
        callback => $callback, start => $start, epoch => $bot->{_responder_epoch} // 0,
    };
    _depth($bot, $q->{rows});
    return 1 if $q->{busy};
    return _arm($bot, $q);
}

sub _arm {
    my ($bot, $q) = @_;
    $q->{busy} = 1;
    my $loop = $bot->{loop};
    weaken($bot);
    # The same queue can outlive several timers. Consume each expiry once.
    my $finished;
    eval {
        $loop->watch_time(after => 0.05, code => sub {
            return if $finished++;
            return unless $bot && ($bot->{_responder_queue} // 0) == $q;
            _drain($bot, $q);
        });
        1;
    } or do {
        # An inline expiry already accepted the turn, even if watch_time
        # subsequently threw. Reporting rejection could invite a replay.
        return 1 if $finished++;
        # Registration may have installed a replacement before throwing.
        if (!$bot->{_responder_queue} || $bot->{_responder_queue} == $q) {
            delete $bot->{_responder_queue};
            _depth($bot, []);
        }
        _count($bot, 'discards', scalar @{$q->{rows}});
        _warn($bot, 'timer unavailable');
        return;
    };
    return 1;
}

sub _current {
    my ($bot, $row) = @_;
    return now() - $row->{start} < MAX_AGE
        && $row->{epoch} == ($bot->{_responder_epoch} // 0)
        && delivery_context_current($bot, $row->{binding});
}

# Count only on removal. _current is also used to validate cache entries.
sub _discard {
    my ($bot, $row) = @_;
    _count($bot, now() - $row->{start} >= MAX_AGE ? 'expirations' : 'invalidations');
}

sub _drain {
    my ($bot, $q) = @_;
    my $rows = $q->{rows};
    # Different channels can lose membership independently. Keep the active
    # prefix in the queue for capacity accounting until the worker returns.
    my @batch;
    while (@batch < BATCH && @batch < @$rows) {
        my $row = $rows->[scalar @batch];
        if (_current($bot, $row)) {
            push @batch, $row;
        } else {
            splice @$rows, scalar(@batch), 1;
            _discard($bot, $row);
        }
    }
    _depth($bot, $rows);
    return delete $bot->{_responder_queue} unless @batch;
    $q->{in_flight} = scalar @batch;
    my $start = now();
    my @indices = grep { !cached($bot, $batch[$_]{key}, $start) } 0 .. $#batch;
    my @reads = @batch[@indices];
    _count($bot, 'batches');
    _count($bot, 'messages', scalar @batch);
    _count($bot, 'cache_hits', @batch - @reads) if @batch > @reads;
    my $done = sub {
        my ($report) = @_;
        my $values = ref($report) eq 'HASH' ? $report->{values} : undef;
        return unless ($bot->{_responder_queue} // 0) == $q;
        my @answers;
        if (ref($values) eq 'ARRAY' && @$values == @reads) {
            my $queries = $report->{queries};
            _count($bot, 'queries', $queries);
            _count($bot, 'cache_hits', @reads - $queries) if @reads > $queries;
            my $cache_failed;
            for my $index (@indices) {
                my $row = $batch[$index];
                my $value = $answers[$index] = shift @$values;
                next if defined($value) || $cache_failed;
                next unless now() - $start < 1 && _current($bot, $row);
                eval { remember($bot, $row->{key}, $start); 1 } or do {
                    # The FIFO and lookup table may be out of sync. Keep the
                    # SQL results and let the next batch rebuild the cache.
                    delete $bot->{_responder_misses};
                    $cache_failed = 1;
                    _warn($bot, 'cache update failed');
                };
            }
        }
        splice @$rows, 0, scalar @batch;
        delete $q->{in_flight};
        _depth($bot, $rows);
        delete $q->{full};
        for my $index (0 .. $#batch) {
            my $row = $batch[$index];
            unless (_current($bot, $row)) {
                _discard($bot, $row);
                next;
            }
            _invoke_turn($bot, $row->{callback}, $answers[$index] // 100);
            # A turn can replace the queue synchronously. Stop before
            # the next turn, timer registration or queue cleanup.
            return unless ($bot->{_responder_queue} // 0) == $q;
        }
        return _arm($bot, $q) if @$rows;
        delete $bot->{_responder_queue};
    };
    return $done->(undef) unless @reads;
    run($bot, 'responder_lookup', sub {
        my ($db) = @_;
        my $sth = $db->prepare(LOOKUP) or die "responder_sql_error\n";
        my (@values, %empty);
        my $queries = 0;
        for my $row (@reads) {
            my $match;
            unless ($empty{$row->{key}}) {
                ++$queries;
                $sth->execute($row->{channel}, $row->{text}) or die "responder_sql_error\n";
                $match = $sth->fetchrow_hashref;
                # An interrupted fetch also returns undef. Check before finish
                # can clear the error and turn it into a cached miss.
                die "responder_sql_error\n" if $sth->err;
                $sth->finish or die "responder_sql_error\n";
                $empty{$row->{key}} = 1 unless $match;
            }
            push @values, $match ? $match->{chance} : undef;
        }
        return {values => \@values, queries => $queries};
    }, $done);
}

1;
