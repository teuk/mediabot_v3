package Mediabot::Reminder::Dispatch;

use strict;
use warnings;
use Scalar::Util qw(blessed weaken refaddr);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::Helpers ();
use Mediabot::Reminder::Repository ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

# A write may commit even if its acknowledgement is lost. Rotate the
# per-bot map before writing. Readers started earlier can only fill their
# detached map, never the one a later message will consult.
sub invalidate { delete $_[0]{_reminder_empty}; return }

sub _now { clock_gettime(CLOCK_MONOTONIC) }

sub _remember_empty {
    my ($cache, $item, $until, $id) = @_;
    return unless $item->{object} && _now() < $until;
    if (keys(%$cache) >= 256) {
        my $now = _now();
        delete $cache->{$_} for grep { $cache->{$_}{expires} <= $now } keys %$cache;
        return if keys(%$cache) >= 256;
    }
    # Do not keep retired IRC transports, channel objects or bots alive.
    my $binding = { %{$item->{binding}} };
    weaken($binding->{irc});
    weaken($binding->{runtime}) if $binding->{runtime};
    my $hit = $cache->{$item->{key}} = {
        expires => $until, binding => $binding, channel => $item->{channel},
        object => $item->{object}, channel_id => $id,
    };
    weaken($hit->{object});
}

sub _cached {
    my ($bot, $key) = @_;
    my $cache = $bot->{_reminder_empty} or return;
    my $hit = $cache->{$key} or return;
    return 1 if $hit->{object} && $hit->{binding}{irc}
        && (!$hit->{binding}{generation} || $hit->{binding}{runtime})
        && _current($bot, $hit);
    delete $cache->{$key};
    return;
}

# Metrics are optional. Never include a recipient or channel in a label.
sub _depth {
    my ($bot, $queue) = @_;
    my $metrics = $bot->{metrics} or return;
    $metrics->set('mediabot_reminder_queue_depth', $queue ? scalar @{$queue->{order}} : 0,
        {tier => 'primary'});
    $metrics->set('mediabot_reminder_queue_depth', $queue ? scalar @{$queue->{overflow}} : 0,
        {tier => 'overflow'});
}

# Both lists share the same deduplication index, timer and worker. Never
# create another reader to absorb a burst or let new arrivals jump the line.
sub _queue_key {
    my ($bot, $queue, $key, $expires) = @_;
    # Recheck channel generations once per membership change under pressure.
    # A PART/JOIN can invalidate work without changing the IRC transport.
    my ($changed, $check_objects);
    if (@{$queue->{overflow}} >= 256) {
        my $state = $bot->{wit_runtime_state};
        my $revision = $state && $state->can('membership_revision')
            ? refaddr($state) . ':' . $state->membership_revision : '';
        $changed = ($queue->{checked_revision} // '') ne $revision;
        $queue->{checked_revision} = $revision;
        # A replacement on any queued channel can free space for this JOIN.
        # Compare distinct channels only and stop at the first mismatch.
        my $seen = $queue->{checked_objects};
        $check_objects = !$seen;
        if ($seen && !$changed) {
            for my $name (keys %$seen) {
                next if $seen->{$name} eq _channel_identity($bot->{channels}{lc $name});
                $check_objects = 1;
                last;
            }
        }
    }
    # Renewals and removals can leave an early lower bound. Only scan
    # on saturation, then skip further scans until a slot can expire.
    if (@{$queue->{overflow}} >= 256 && ($changed || $check_objects || _now() >= ($queue->{earliest} // 0))) {
        my $now = _now();
        my @live;
        my (%objects, %current);
        # A previous scan with one distinct channel per slot cannot benefit
        # from memoization. New admissions invalidate checked_objects.
        my $seen = $queue->{checked_objects};
        my $unique = $seen && keys(%$seen) == keys(%{$queue->{waiting}});
        delete $queue->{earliest};
        for my $old (@{$queue->{order}}, @{$queue->{overflow}}) {
            my $item = $queue->{waiting}{$old};
            my $until = $item->{expires};
            if ($until <= $now) {
                delete $queue->{waiting}{$old};
                $bot->{metrics}->inc('mediabot_reminder_expirations_total') if $bot->{metrics};
                next;
            }
            my $name = lc $item->{channel};
            my $identity = $objects{$name} //= _channel_identity($bot->{channels}{lc $name});
            # Only cache immutable admission data under pressure. A renewal
            # replaces the item. Live identities and decisions stay scan-local.
            my $admitted = $item->{admitted_identity} //= _channel_identity($item->{object}, $item->{channel_id});
            my $valid = $identity eq $admitted;
            if ($valid && $changed && $unique) {
                $valid = delivery_context_current($bot, $item->{binding});
            } elsif ($valid && $changed) {
                # Share checks only within this synchronous scan. A rejoined
                # channel may have both retired and live generations queued.
                my $b = $item->{binding};
                my $context = $item->{context_key} //= join "\0", refaddr($b->{irc}), refaddr($b->{runtime}) // 0,
                    $item->{channel}, $b->{generation} // '';
                $valid = $current{$context} //= delivery_context_current($bot, $b);
            }
            unless ($valid) {
                delete $queue->{waiting}{$old};
                next;
            }
            push @live, $old;
            $queue->{earliest} = $until unless defined $queue->{earliest} && $queue->{earliest} <= $until;
        }
        $queue->{checked_objects} = \%objects;
        $queue->{order} = [splice @live, 0, 256];
        $queue->{overflow} = \@live;
    }
    my $list = @{$queue->{order}} < 256 ? $queue->{order} : $queue->{overflow};
    if (@$list >= 256) {
        $bot->{metrics}->inc('mediabot_reminder_rejections_total') if $bot->{metrics};
        $bot->{logger}->log(1, 'reminder lookup queue full') unless $queue->{warned}++;
        return;
    }
    $queue->{earliest} = $expires unless defined $queue->{earliest} && $queue->{earliest} <= $expires;
    delete $queue->{checked_objects};
    push @$list, $key;
    _depth($bot, $queue);
    return 1;
}

# Snapshot the known ID without resolving an uncached channel in the parent.
sub _channel_id {
    my ($object) = @_;
    return blessed($object) && $object->can('get_id') ? $object->get_id : undef;
}

# Store only scalar identities in the saturation index. A supplied ID is
# the admission snapshot, including when it was undefined.
sub _channel_identity {
    my ($object, $id) = @_;
    $id = _channel_id($object) if @_ == 1;
    return (refaddr($object) // 0) . ':' . ($id // '');
}

# Coalesce bursts of JOIN and speech. Only read in the child. No claim
# exists until the parent has validated both the snapshot and its destination.
sub enqueue {
    my ($bot, $nick, $channel, $deliver, $trigger) = @_;
    return unless $bot->{irc} && defined($nick) && length($nick)
        && defined($channel) && length($channel);
    my $binding = capture_delivery_context($bot, $channel);
    return unless delivery_context_current($bot, $binding);
    my $key = lc($channel) . "\0" . lc($nick);
    my $fresh = ($trigger // '') eq 'join';
    return if !$fresh && _cached($bot, $key);
    delete $bot->{_reminder_empty}{$key} if $fresh && $bot->{_reminder_empty};
    my $transport = refaddr($binding->{irc});
    my $queue = $bot->{_reminder_reads} //= {};
    if (($queue->{transport} // 0) != $transport) {
        # Keep the timer or reader in charge. Only the waiting lookups belong
        # to the retired connection here. In-flight results still check _current.
        delete $queue->{checked_revision};
        @$queue{qw(transport order overflow waiting warned earliest)} = ($transport, [], [], {}, 0, undef);
    }
    # Revoke the earlier read before admission: even a refused JOIN
    # must leave the next speech event free to retry.
    delete $queue->{cacheable}{$key} if $fresh && $queue->{cacheable};
    my $expires = _now() + 30;
    unless (exists $queue->{waiting}{$key}) {
        return unless _queue_key($bot, $queue, $key, $expires);
    } else {
        $fresh ||= $queue->{waiting}{$key}{fresh};
    }
    my $object = $bot->{channels}{lc $channel};
    my $id = _channel_id($object);
    # Coalescing bypasses _queue_key. Retire a checked snapshot if a
    # renewal changes identity, even if the channel later changes back.
    my $seen = $queue->{checked_objects};
    delete $queue->{checked_objects}
        if $seen && ($seen->{lc $channel} // '') ne _channel_identity($object, $id);
    $queue->{waiting}{$key} = {
        fresh => $fresh, key => $key, nick => $nick, channel => $channel, binding => $binding,
        object => $object, channel_id => $id, deliver => $deliver,
        expires => $expires,
    };
    _arm($bot, $queue) unless $queue->{busy};
    return;
}

# Publish the action only after registration succeeds. Consume it before
# invoking user code, even when the same queue survives into the next batch.
sub _schedule_once {
    my ($bot, $delay, $action) = @_;
    my $pending;
    my $callback = sub {
        my $run = $pending or return;
        undef $pending;
        $run->();
    };
    my $ok = eval {
        my $loop = $bot->getLoop;
        if (defined $delay) {
            $loop->watch_time(after => $delay, code => $callback);
        } else {
            $loop->later($callback);
        }
        1;
    };
    return unless $ok;
    $pending = $action;
    return 1;
}

# Only an explicit refusal followed by a lock timeout reaches this path.
# Repair the conditional write, never replay the IRC output.
sub retry_release {
    my ($bot, $dbh, @snapshot) = @_;
    return unless $bot->{loop} && $dbh->{AutoCommit};
    weaken($dbh);
    weaken($bot);
    return _schedule_once($bot, 0.2, sub {
        return unless $bot && !$bot->getQuit;
        my $released = eval {
            my $live = Mediabot::Helpers::current_dbh($bot);
            if ($live && $dbh && refaddr($live) == refaddr($dbh) && $live->{AutoCommit}) {
                invalidate($bot);
                scalar Mediabot::Reminder::Repository::release_claim($live, @snapshot);
            }
        };
        eval { $bot->{logger}->log($released ? 3 : 1, $released
            ? "deliverReminders: release retry restored pending id=$snapshot[0]"
            : "deliverReminders: release retry not confirmed id=$snapshot[0]") };
    });
}

sub _arm {
    my ($bot, $queue, $retried) = @_;
    if ($bot->getQuit || !@{$queue->{order}}) {
        delete $bot->{_reminder_reads};
        _depth($bot, undef);
        return;
    }
    $queue->{busy} = 1;
    weaken($bot);
    return if _schedule_once($bot, 0.2, sub {
        return unless $bot && $bot->{_reminder_reads} && $bot->{_reminder_reads} == $queue;
        _drain($bot, $queue);
    });

    # Keep both tiers busy until the next loop turn.
    unless ($retried) {
        my $deferred = _schedule_once($bot, undef, sub {
            return unless $bot && $bot->{_reminder_reads} && $bot->{_reminder_reads} == $queue;
            _arm($bot, $queue, 1);
        });
        if ($deferred) {
            eval { $bot->{logger}->log(1, 'reminder timer failed; retry scheduled') };
            return;
        }
    }
    my $count = scalar keys %{$queue->{waiting}};
    delete $bot->{_reminder_reads};
    _depth($bot, undef);
    eval { $bot->{logger}->log(1, "reminder timer unavailable; dropped $count lookups, rows remain pending") };
}

sub _current {
    my ($bot, $item) = @_;
    if (_now() >= $item->{expires}) {
        # Negative cache entries have no key and a separate two-second TTL.
        $bot->{metrics}->inc('mediabot_reminder_expirations_total')
            if $bot->{metrics} && exists $item->{key};
        return;
    }
    return unless delivery_context_current($bot, $item->{binding});
    my $live = $bot->{channels}{lc $item->{channel}};
    return _channel_identity($live) eq _channel_identity($item->{object}, $item->{channel_id});
}

sub _deliver_batch {
    my ($bot, $queue, $batch, $rows, $cache, $until, $first) = @_;
    for my $i ($first .. $#$batch) {
        my $item = $batch->[$i];
        my $entry = $rows->[$i];
        next unless ref($entry) eq 'HASH' && $entry->{id}
            && ref($entry->{rows}) eq 'ARRAY';
        next unless _current($bot, $item);
        next if $item->{object} && $item->{object}->get_id ne $entry->{id};
        unless (@{$entry->{rows}}) {
            next unless $queue->{cacheable}{$item->{key}};
            _remember_empty($cache, $item, $until, $entry->{id});
            next;
        }
        my $status = eval {
            $item->{deliver}->($bot, $item->{nick}, $item->{channel},
                $entry->{id}, $entry->{rows}, $item->{binding});
        };
        if ($@) {
            eval { $bot->{logger}->log(1, 'reminder delivery failed') };
            next;
        }
        next unless ($status // '') eq 'claim_lock_timeout' && $i < $#$batch;

        # Keep the queue busy and the original expiry. Resume only untouched
        # recipients, checking their IRC context again after the loop yields.
        my $next = $i + 1;
        my $owner = $bot;
        weaken($owner);
        my $resume = sub {
            return unless $owner && $owner->{_reminder_reads}
                && $owner->{_reminder_reads} == $queue;
            _deliver_batch($owner, $queue, $batch, $rows, $cache, $until, $next);
        };
        return if _schedule_once($bot, 0.01, $resume);
        # IO::Async can run a first 'later' in the current timer round.
        # Nest one more to let ready I/O run before another blocking claim.
        return if _schedule_once($bot, undef, sub {
            return unless $owner && $owner->{_reminder_reads}
                && $owner->{_reminder_reads} == $queue;
            $resume->() unless _schedule_once($owner, undef, $resume);
        });
        # Continue inline only if neither scheduling mechanism is available.
    }
    _arm($bot, $queue);
}

sub _drain {
    my ($bot, $queue) = @_;
    my @batch;
    while (@{$queue->{order}} && @batch < 16) {
        my $key = shift @{$queue->{order}};
        my $item = delete $queue->{waiting}{$key};
        # A read may have completed after this speech event was queued.
        # Preserve a JOIN even if more speech coalesced behind it.
        next if !$item->{fresh} && _cached($bot, $key);
        delete $bot->{_reminder_empty}{$key} if $item->{fresh} && $bot->{_reminder_empty};
        push @batch, $item if _current($bot, $item);
    }
    # Refill before starting the worker so events received during its
    # read cannot overtake older JOINs. Keep original expiry and context.
    if (@{$queue->{overflow}}) {
        my @promoted = splice(@{$queue->{overflow}}, 0, 256 - @{$queue->{order}});
        push @{$queue->{order}}, @promoted;
        $bot->{metrics}->add('mediabot_reminder_promotions_total', scalar @promoted)
            if $bot->{metrics};
    }
    _depth($bot, $queue);
    return _arm($bot, $queue) unless @batch;
    # Only the single active batch (at most 16 keys) may publish misses.
    $queue->{cacheable} = { map { $_->{key} => 1 } @batch };
    my $cache = $bot->{_reminder_empty} //= {};
    my $started = _now();
    my $until = $started + 2;
    my $finished;
    my $finish = sub {
        my ($result) = @_;
        return if $finished++;
        $bot->{metrics}->observe('mediabot_reminder_batch_duration_seconds', _now() - $started)
            if $bot->{metrics};
        my $rows = $result->{value};
        if ($result->{ok} && ref($rows) eq 'ARRAY' && @$rows == @batch) {
            return _deliver_batch($bot, $queue, \@batch, $rows, $cache, $until, 0);
        } else {
            eval { $bot->{logger}->log(1, 'reminder lookup failed; rows remain pending') };
            # No output or write has started. Give a silent JOIN one more
            # chance, without displacing a newer trigger for the same pair.
            for my $item (@batch) {
                my $key = $item->{key};
                next if $item->{retried} || exists $queue->{waiting}{$key};
                next unless _current($bot, $item);
                # Count every eligible refusal, even when the first retry finds both tiers full.
                next unless _queue_key($bot, $queue, $key, $item->{expires});
                $bot->{metrics}->inc('mediabot_reminder_retries_total') if $bot->{metrics};
                $item->{retried} = 1;
                $queue->{waiting}{$key} = $item;
            }
        }
        _arm($bot, $queue);
    };
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->getLoop, label => 'reminder_lookup',
            timeout => 10, max_output => 1024 * 1024,
            child => sub {
                my $owner = $bot->{db};
                $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh};
                $owner->{dbh}{InactiveDestroy} = 1 if $owner->{dbh};
                my ($dbh) = $owner->connect_isolated_handle;
                die "reminder connection unavailable\n" unless $dbh;
                local $bot->{db};
                local $bot->{dbh} = $dbh;
                my @results;
                my $ok = eval {
                    for my $item (@batch) {
                        my $id = Mediabot::Helpers::channel_id_cached($bot, $item->{channel});
                        my $rows = $id ? Mediabot::Reminder::Repository::pending_candidates(
                            $dbh, $id, $item->{nick}) : [];
                        die "lookup failed\n" unless defined $rows;
                        push @results, {id => $id, rows => $rows};
                    }
                    1;
                };
                eval { $dbh->disconnect };
                die "reminder read failed\n" unless $ok;
                return \@results;
            },
            on_done => $finish,
        );
    };
    $finish->({ok => 0}) unless $worker;
}

1;
