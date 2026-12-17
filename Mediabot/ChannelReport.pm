package Mediabot::ChannelReport;

use strict;
use warnings;
use Mediabot::AsyncWorker ();
use Mediabot::Helpers ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

# One bounded job per calendar callback. Only the parent owns IRC output.
sub callback {
    my ($bot, $period, $collect) = @_;
    my $label = $period . '_channel_report';
    my $pending;
    return sub {
        return if $pending || !$bot->{irc} || eval { $bot->getQuit };
        my %bindings;
        for my $chan (keys %{ $bot->{channels} // {} }) {
            my $context = capture_delivery_context($bot, $chan);
            $bindings{$chan} = $context if delivery_context_current($bot, $context);
        }
        return unless keys %bindings;

        my $token = $pending = {};
        my $finish = sub {
            my ($result) = @_;
            return unless $pending && $pending == $token;
            undef $pending;
            $bot->{logger}->log(1, "$label: " . ($result->{error} // 'worker unavailable'))
                unless $result->{ok};
        };
        my $worker = eval {
            Mediabot::AsyncWorker->start(
                loop => $bot->getLoop, label => $label, timeout => 60,
                max_output => 262144,
                child => sub {
                    my ($emit) = @_;
                    my $owner = $bot->{db};
                    $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh};
                    $owner->{dbh}{InactiveDestroy} = 1 if $owner->{dbh};
                    my ($dbh) = $owner->connect_isolated_handle;
                    die "report connection unavailable\n" unless $dbh;
                    local $bot->{db};
                    local $bot->{dbh} = $dbh;
                    local $bot->{_chanset_cache} = {};
                    my $channels = $bot->{channels};
                    local $bot->{channels} = { map { $_ => $channels->{$_} } keys %bindings };
                    my $ok = eval {
                        $collect->($bot, sub {
                            my ($chan, $text) = @_;
                            # An operator may have opted out during aggregation.
                            local $bot->{_chanset_cache} = {};
                            return unless Mediabot::Helpers::chanset_enabled(
                                $bot, $chan, 'ChannelReport', default => 1);
                            $emit->({channel => $chan, text => $text});
                        });
                        1;
                    };
                    eval { $dbh->disconnect };
                    die "report collection failed\n" unless $ok;
                    return 1;
                },
                on_progress => sub {
                    my ($line) = @_;
                    return unless $pending && $pending == $token && ref($line) eq 'HASH';
                    my ($chan, $text) = @$line{qw(channel text)};
                    return unless defined $chan && !ref($chan) && exists $bindings{$chan};
                    return unless defined $text && !ref($text) && length $text;
                    return unless exists $bot->{channels}{lc $chan}
                        && delivery_context_current($bot, $bindings{$chan});
                    eval {
                        Mediabot::Helpers::botPrivmsg($bot, $chan, $text,
                            {delivery_context => $bindings{$chan}});
                        1;
                    } or $bot->{logger}->log(1, "$label: delivery failed for $chan");
                },
                on_done => $finish,
            );
        };
        $finish->({ok => 0}) unless $worker;
        return;
    };
}

1;
