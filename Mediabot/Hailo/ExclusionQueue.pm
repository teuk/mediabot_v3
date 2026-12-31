package Mediabot::Hailo::ExclusionQueue;

use strict;
use warnings;
use Scalar::Util qw(weaken);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::Hailo ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

use constant CAPACITY => 128;
use constant BATCH => 16;
use constant MAX_AGE => 3;

# Metrics are parent-only. Never let a failing exporter change admission.
sub _count {
    my ($bot, $name, $value) = @_;
    return unless $bot->{metrics};
    eval { $bot->{metrics}->add("mediabot_hailo_exclusion_${name}_total", $value // 1) };
}

sub _depth {
    my ($bot) = @_;
    return unless $bot->{metrics};
    my $depth = scalar @{$bot->{_hailo_excl_queue} || []};
    eval { $bot->{metrics}->set('mediabot_hailo_exclusion_queue_depth', $depth) };
}

sub _settled {
    my ($bot, $turn) = @_;
    my $age = clock_gettime(CLOCK_MONOTONIC) - $turn->{start};
    eval { $bot->{metrics}->observe('mediabot_hailo_exclusion_queue_duration_seconds', $age) }
        if $bot->{metrics};
    return $age;
}

sub _warn {
    my ($bot, $reason) = @_;
    my $now = clock_gettime(CLOCK_MONOTONIC);
    return if ($bot->{_hailo_excl_warn_after} // 0) > $now;
    $bot->{_hailo_excl_warn_after} = $now + 30;
    eval { $bot->{logger}->log(1, "Hailo exclusion: $reason") };
}

sub _current {
    my ($bot, $turn) = @_;
    return clock_gettime(CLOCK_MONOTONIC) - $turn->{start} < MAX_AGE
        && $turn->{epoch} == ($bot->{_hailo_excl_epoch} // 0)
        && delivery_context_current($bot, $turn->{binding});
}

# The responder and exclusion workers can finish in either order. Only
# Hailo continuations wait here. Never retry a failed turn in the parent.
sub when_allowed {
    my ($bot, $turn, $callback) = @_;
    return $callback->($bot) unless $turn; # synchronous caller
    return push @{$turn->{waiting}}, $callback if $turn->{waiting};
    # A cache hit skips _drain. Protect both paths here, preserving the
    # caller's context and distinguishing a false return from an exception.
    local $@;
    my $want = wantarray;
    my (@values, $value);
    eval {
        if (!defined $want) { _deliver(@_) }
        elsif ($want)       { @values = _deliver(@_) }
        else                { $value = _deliver(@_) }
        1;
    } or do {
        _warn($bot, 'deferred callback failed');
        return;
    };
    return $want ? @values : $value;
}

sub _deliver {
    my ($bot, $turn, $callback) = @_;
    return unless $turn->{allowed} && _current($bot, $turn);
    return if Mediabot::Hailo::is_hailo_excluded_nick($bot, $turn->{nick}, cache_only => 1) // 1;
    return $callback->($bot);
}

sub request {
    my ($bot, $channel, $nick) = @_;
    my $hit;
    my $cached = Mediabot::Hailo::is_hailo_excluded_nick($bot, $nick,
        cache_only => 1, cache_hit => \$hit);
    _count($bot, 'cache_lookups') if defined $hit;
    _count($bot, 'cache_hits') if $hit;
    return {} if $cached || !defined Mediabot::Hailo::_hailo_irc_nick_key($nick);
    my $turn = {
        nick => $nick, start => clock_gettime(CLOCK_MONOTONIC),
        epoch => $bot->{_hailo_excl_epoch} // 0,
        binding => capture_delivery_context($bot, $channel),
    };
    unless (_current($bot, $turn)) {
        _count($bot, 'invalidations');
        return {};
    }
    my $queue = $bot->{_hailo_excl_queue};
    if (!$queue && defined $cached) {
        $turn->{allowed} = 1;
        return $turn;
    }
    # Queue hits behind earlier misses to preserve public context order.
    if ($queue && @$queue >= CAPACITY) {
        # The worker owns the prefix until its completion splices it out.
        # Inspect only the oldest waiting turn, even during a burst.
        my $first = $queue->[0]{batch_size} // 0;
        my $waiting = $queue->[$first];
        if (!$waiting || _current($bot, $waiting)) {
            _count($bot, 'rejections');
            _warn($bot, 'queue full');
            return {};
        }
        splice @$queue, $first, 1;
        delete $waiting->{waiting};
        my $age = _settled($bot, $waiting);
        _count($bot, $age >= MAX_AGE ? 'expirations' : 'invalidations');
    }
    $turn->{waiting} = [];
    if ($queue) {
        push @$queue, $turn;
    } else {
        $bot->{_hailo_excl_queue} = [$turn];
    }
    _depth($bot);
    _arm($bot) unless $queue;
    return $turn;
}

sub _arm {
    my ($bot) = @_;
    my $loop = $bot->{loop};
    weaken($bot);
    # A late or repeated expiry must not drain a newer batch.
    my $finished;
    eval {
        $loop->watch_time(after => 0.02, code => sub {
            return if $finished++;
            _drain($bot) if $bot;
        });
        1;
    } or do {
        return if $finished++; # revoke even if the loop retained the callback
        _warn($bot, 'timer unavailable');
        my $queue = delete $bot->{_hailo_excl_queue};
        _count($bot, 'discards', scalar @$queue);
        _depth($bot);
        _settled($bot, $_) for @$queue;
        delete $_->{waiting} for @$queue;
    };
}

sub _read {
    my ($db, $nicks) = @_;
    my $sth = $db->prepare('SELECT 1 FROM HAILO_EXCLUSION_NICK WHERE nick = ?')
        or die "exclusion prepare failed\n";
    my @values;
    for my $nick (@$nicks) {
        $sth->execute($nick) or die "exclusion execute failed\n";
        my $row = $sth->fetchrow_hashref;
        die "exclusion fetch failed\n" if $sth->err;
        $sth->finish or die "exclusion finish failed\n";
        push @values, $row ? 1 : 0;
    }
    return \@values;
}

sub _drain {
    my ($bot) = @_;
    my $queue = $bot->{_hailo_excl_queue} or return;
    my @batch = @$queue[0 .. (@$queue < BATCH ? scalar @$queue : BATCH) - 1];
    # Keep the active length on the head so it follows this queue only.
    $batch[0]{batch_size} = scalar @batch if @batch;
    _count($bot, 'batches');
    _count($bot, 'messages', scalar @batch);
    my (@nicks, %index);
    for my $turn (@batch) {
        next unless _current($bot, $turn);
        my $nick = $turn->{nick};
        next if defined Mediabot::Hailo::is_hailo_excluded_nick($bot, $nick, cache_only => 1);
        my $key = Mediabot::Hailo::_hailo_sql_cache_key($nick);
        _count($bot, 'coalesced') if exists $index{$key};
        $index{$key} //= push(@nicks, $nick) - 1;
        $turn->{index} = $index{$key};
    }
    my $start = time;
    my $finished;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        my $values = $result->{ok} ? $result->{value} : undef;
        unless (ref($values) eq 'ARRAY' && @$values == @nicks) {
            _warn($bot, 'batch unavailable');
            $values = [];
        }
        if (@nicks) {
            my $sql = ($result->{error} // '') eq 'worker_exception'
                && ($result->{detail} // '') =~ /\Ahailo_exclusion_sql_error\s*\z/;
            if (@$values == @nicks && !grep { !defined($_) || ref($_) || !/\A[01]\z/ } @$values) {
                _count($bot, 'queries', scalar @nicks);
            } else {
                _count($bot, $sql ? 'sql_errors' : 'worker_errors');
            }
        }
        my %published;
        for my $turn (@batch) {
            my $waiting = delete $turn->{waiting};
            my $age = _settled($bot, $turn);
            unless (_current($bot, $turn)) {
                _count($bot, $age >= MAX_AGE ? 'expirations' : 'invalidations');
                next;
            }
            my $i = $turn->{index};
            if (defined $i) {
                my $value = $values->[$i];
                next unless defined($value) && !ref($value) && $value =~ /\A[01]\z/;
                # A failed cache write invalidates only this shared decision.
                # _remember_exclusion returns zero for an allowed nick.
                unless (exists $published{$i}) {
                    my $blocked;
                    my $ok = eval {
                        my $key = Mediabot::Hailo::_hailo_sql_cache_key($turn->{nick});
                        # A direct lookup can confirm an exclusion after dispatch,
                        # even within the same second. Keep its original expiry.
                        $blocked = !$value && $bot->{_hailo_excl_cache}{$key}
                            && Mediabot::Hailo::is_hailo_excluded_nick(
                                $bot, $turn->{nick}, cache_only => 1);
                        Mediabot::Hailo::_remember_exclusion($bot, $key, $value, $start)
                            unless $blocked;
                        1;
                    };
                    $published{$i} = $ok && !$blocked;
                    _warn($bot, 'cache update failed') unless $ok;
                }
                next if !$published{$i} || $value;
            }
            $turn->{allowed} = 1;
            for my $cb (@$waiting) {
                when_allowed($bot, $turn, $cb);
            }
        }
        splice @$queue, 0, scalar @batch;
        _depth($bot);
        return _arm($bot) if @$queue;
        delete $bot->{_hailo_excl_queue};
    };
    return $done->({ok => 1, value => []}) unless @nicks;
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->{loop}, label => 'hailo_exclusion', timeout => 2,
            child => sub {
                my $owner = $bot->{db};
                for my $h ($bot->{dbh}, $owner->{dbh}) {
                    $h->{InactiveDestroy} = 1 if $h;
                }
                my $values = eval {
                    my ($db) = $owner->connect_isolated_handle;
                    die unless $db;
                    $db->{HandleError} = sub { die "exclusion SQL failed\n" };
                    $db->do('SET SESSION lock_wait_timeout=1, innodb_lock_wait_timeout=1') or die;
                    my $rows = _read($db, \@nicks);
                    $db->disconnect;
                    $rows;
                };
                die "hailo_exclusion_sql_error\n" if $@;
                return $values;
            },
            on_done => $done,
        );
    };
    $done->({ok => 0}) unless $worker;
}

1;
