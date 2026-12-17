package Mediabot::Reminder::Dispatch;

use strict;
use warnings;
use Scalar::Util qw(weaken refaddr);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::Helpers ();
use Mediabot::Reminder::Repository ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

# Coalesce bursts of JOIN and speech. Only read in the child. No claim
# exists until the parent has validated both the snapshot and its destination.
sub enqueue {
    my ($bot, $nick, $channel, $deliver) = @_;
    return unless $bot->{irc} && defined($nick) && length($nick)
        && defined($channel) && length($channel);
    my $binding = capture_delivery_context($bot, $channel);
    return unless delivery_context_current($bot, $binding);
    my $queue = $bot->{_reminder_reads} //= { order => [], waiting => {} };
    my $key = lc($channel) . "\0" . lc($nick);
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
        expires => clock_gettime(CLOCK_MONOTONIC) + 30,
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
    return unless clock_gettime(CLOCK_MONOTONIC) < $item->{expires}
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
                    && ref($entry->{rows}) eq 'ARRAY' && @{$entry->{rows}};
                next unless _current($bot, $item);
                next if $item->{object} && $item->{object}->get_id ne $entry->{id};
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
