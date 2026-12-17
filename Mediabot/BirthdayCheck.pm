package Mediabot::BirthdayCheck;

use strict;
use warnings;
use Scalar::Util qw(weaken refaddr);
use Mediabot::AsyncWorker ();
use Mediabot::Helpers ();
use Mediabot::Hailo ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

sub _day {
    my @now = localtime;
    return join('-', @now[5,7]);
}

# Keep the daily scheduler cadence. Only failed reads and known-unsent
# greetings get another chance, at most twice on the same local date.
sub _retry {
    my ($bot, $state) = @_;
    return if $bot->getQuit || $state->{attempts} >= 3 || _day() ne $state->{day};
    my $loop = $bot->getLoop;
    weaken($bot);
    $loop->watch_time(after => 60, code => sub {
        return unless $bot && $bot->{_birthday_run} && $bot->{_birthday_run} == $state;
        return if $bot->getQuit || _day() ne $state->{day};
        _attempt($bot, $state);
    });
}

sub run {
    my ($bot) = @_;
    return if $bot->getQuit;
    my $day = _day();
    return if $bot->{_birthday_run} && $bot->{_birthday_run}{day} eq $day;
    my $state = $bot->{_birthday_run} = { day => $day, attempts => 0, sent => {} };
    _attempt($bot, $state);
}

sub _attempt {
    my ($bot, $state) = @_;
    ++$state->{attempts};
    my %targets;
    for my $name (keys %{ $bot->{channels} // {} }) {
        my $channel = $bot->{channels}{lc $name} or next;
        next unless $channel->get_auto_join;
        $targets{$name} = [$channel, capture_delivery_context($bot, $name)];
    }
    return unless keys %targets;
    return _retry($bot, $state) unless $bot->{irc};

    my $finished;
    my $finish = sub {
        my ($result) = @_;
        return if $finished++ || $bot->getQuit || $bot->{_birthday_run} != $state;
        return if _day() ne $state->{day};
        unless ($result->{ok} && ref($result->{value}) eq 'ARRAY') {
            eval { $bot->{logger}->log(1, 'birthday_check: lookup unavailable') };
            return _retry($bot, $state);
        }
        my $retry;
        for my $name (keys %targets) {
            my ($channel, $binding) = @{$targets{$name}};
            my %seen;
            for my $nick (@{$result->{value}}) {
                next if !defined($nick) || ref($nick) || !length($nick) || $seen{lc $nick}++;
                next if $state->{sent}{$name}{lc $nick};
                my $live = $bot->{channels}{lc $name};
                last unless $live && $live->get_auto_join;
                if (refaddr($live) != refaddr($channel)
                    || !delivery_context_current($bot, $binding)) {
                    $retry = 1;
                    last;
                }
                # An exception may follow a partial write. Replay only an
                # explicit pre-send refusal, never an ambiguous outcome.
                my $accepted = eval {
                    Mediabot::Helpers::botPrivmsg($bot, $name,
                        Mediabot::Hailo::_birthday_message($nick),
                        {delivery_context => $binding});
                };
                if ($@ || $accepted) {
                    $state->{sent}{$name}{lc $nick} = 1;
                } else {
                    $retry = 1;
                }
            }
        }
        _retry($bot, $state) if $retry;
    };
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->getLoop, label => 'birthday_check', timeout => 30,
            max_output => 262144,
            child => sub {
                my $owner = $bot->{db};
                $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh};
                $owner->{dbh}{InactiveDestroy} = 1 if $owner->{dbh};
                my ($dbh) = $owner->connect_isolated_handle;
                die "birthday connection unavailable\n" unless $dbh;
                local $bot->{db};
                local $bot->{dbh} = $dbh;
                my $names = eval { Mediabot::Hailo::check_birthdays_today($bot, 1) };
                eval { $dbh->disconnect };
                die "birthday lookup failed\n" unless ref($names) eq 'ARRAY';
                return $names;
            },
            on_done => $finish,
        );
    };
    $finish->({ok => 0}) unless $worker;
}

1;
