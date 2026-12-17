package Mediabot::Reminder::Dispatch;

use strict;
use warnings;
use Scalar::Util qw(weaken refaddr);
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
    my ($cache, $item, $until) = @_;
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
        object => $item->{object},
    };
    weaken($hit->{object});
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
    if (my $cache = $bot->{_reminder_empty}) {
        if (my $hit = $cache->{$key}) {
            return if ($trigger // '') ne 'join' && $hit->{object}
                && $hit->{binding}{irc}
                && (!$hit->{binding}{generation} || $hit->{binding}{runtime})
                && _current($bot, $hit);
            delete $cache->{$key};
        }
    }
    my $queue = $bot->{_reminder_reads} //= { order => [], waiting => {} };
    unless (exists $queue->{waiting}{$key}) {
        if (@{$queue->{order}} >= 256) {
            $bot->{logger}->log(1, 'reminder lookup queue full') unless $queue->{warned}++;
            return;
        }
        push @{$queue->{order}}, $key;
    }
    $queue->{waiting}{$key} = {
        key => $key, nick => $nick, channel => $channel, binding => $binding,
        object => $bot->{channels}{lc $channel}, deliver => $deliver,
        expires => _now() + 30,
    };
    _arm($bot, $queue) unless $queue->{busy};
    return;
}

sub _arm {
    my ($bot, $queue) = @_;
    if ($bot->getQuit || !@{$queue->{order}}) {
        delete $bot->{_reminder_reads};
        return;
    }
    $queue->{busy} = 1;
    my $loop = $bot->getLoop;
    weaken($bot);
    my $ok = eval {
        $loop->watch_time(after => 0.2, code => sub {
            return unless $bot && $bot->{_reminder_reads} && $bot->{_reminder_reads} == $queue;
            _drain($bot, $queue);
        });
        1;
    };
    delete $bot->{_reminder_reads} unless $ok;
}

sub _current {
    my ($bot, $item) = @_;
    return unless _now() < $item->{expires}
        && delivery_context_current($bot, $item->{binding});
    my $live = $bot->{channels}{lc $item->{channel}};
    return (refaddr($live) // 0) == (refaddr($item->{object}) // 0);
}

sub _drain {
    my ($bot, $queue) = @_;
    my @batch;
    while (@{$queue->{order}} && @batch < 16) {
        my $key = shift @{$queue->{order}};
        my $item = delete $queue->{waiting}{$key};
        push @batch, $item if _current($bot, $item);
    }
    return _arm($bot, $queue) unless @batch;
    my $cache = $bot->{_reminder_empty} //= {};
    my $until = _now() + 2;
    my $finished;
    my $finish = sub {
        my ($result) = @_;
        return if $finished++;
        my $rows = $result->{value};
        if ($result->{ok} && ref($rows) eq 'ARRAY' && @$rows == @batch) {
            for my $i (0 .. $#batch) {
                my $item = $batch[$i];
                my $entry = $rows->[$i];
                next unless ref($entry) eq 'HASH' && $entry->{id}
                    && ref($entry->{rows}) eq 'ARRAY';
                next unless _current($bot, $item);
                next if $item->{object} && $item->{object}->get_id ne $entry->{id};
                unless (@{$entry->{rows}}) {
                    _remember_empty($cache, $item, $until)
                        unless exists $queue->{waiting}{$item->{key}};
                    next;
                }
                eval {
                    $item->{deliver}->($bot, $item->{nick}, $item->{channel},
                        $entry->{id}, $entry->{rows}, $item->{binding});
                };
                eval { $bot->{logger}->log(1, 'reminder delivery failed') } if $@;
            }
        } else {
            eval { $bot->{logger}->log(1, 'reminder lookup failed; rows remain pending') };
            # No output or write has started. Give a silent JOIN one more
            # chance, without displacing a newer trigger for the same pair.
            for my $item (@batch) {
                last if @{$queue->{order}} >= 256;
                my $key = $item->{key};
                next if $item->{retried} || exists $queue->{waiting}{$key};
                next unless _current($bot, $item);
                $item->{retried} = 1;
                $queue->{waiting}{$key} = $item;
                push @{$queue->{order}}, $key;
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
