package Mediabot::Retention;

use strict;
use warnings;
use Mediabot::AsyncWorker ();
use Mediabot::Helpers ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

# The daily timers can fire together. Queue each fixed task once per bot
# and use only one ordinary worker slot across all four deletes.
sub callback {
    my ($bot, $label, $purge) = @_;
    return sub {
        return if $bot->getQuit;
        my $queue = $bot->{_retention} //= { waiting => [], pending => {} };
        return if $queue->{pending}{$label};
        $queue->{pending}{$label} = 1;
        push @{$queue->{waiting}}, [$label, $purge];
        _next($bot, $queue) unless $queue->{active};
        return;
    };
}

sub _next {
    my ($bot, $queue) = @_;
    if ($bot->getQuit || !@{$queue->{waiting}}) {
        delete $bot->{_retention};
        return;
    }
    my ($label, $purge) = @{shift @{$queue->{waiting}}};
    $queue->{active} = $label;
    my (undef, $console) = eval { Mediabot::Helpers::getConsoleChan($bot) };
    my $binding = defined $console ? capture_delivery_context($bot, $console) : undef;
    my $finished;
    my $finish = sub {
        my ($result) = @_;
        return if $finished++;
        # Failure after execute may mean an unknown commit outcome. Never replay.
        eval {
            if (!$result->{ok}) {
                $bot->{logger}->log(1, "$label: purge unconfirmed (" .
                    ($result->{error} // 'worker unavailable') . ')');
            } elsif ($binding && $bot->{irc} && delivery_context_current($bot, $binding)) {
                my $notice = $result->{value}{notice};
                if (defined $notice && !ref($notice) && length $notice) {
                    my (undef, $current) = Mediabot::Helpers::getConsoleChan($bot);
                    Mediabot::Helpers::noticeConsoleChan($bot, $notice)
                        if defined $current && $current eq $console;
                }
            }
        };
        delete $queue->{pending}{$label};
        _next($bot, $queue);
    };
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->getLoop, label => $label, timeout => 60,
            child => sub {
                my $owner = $bot->{db};
                $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh};
                $owner->{dbh}{InactiveDestroy} = 1 if $owner->{dbh};
                my ($dbh) = $owner->connect_isolated_handle;
                die "purge connection unavailable\n" unless $dbh;
                local $bot->{db};
                local $bot->{dbh} = $dbh;
                my $notice;
                my $ok = eval {
                    $purge->($bot, sub { $notice = shift });
                    1;
                };
                eval { $dbh->disconnect };
                die "purge failed\n" unless $ok;
                return {notice => $notice};
            },
            on_done => $finish,
        );
    };
    $finish->({ok => 0}) unless $worker;
}

1;
