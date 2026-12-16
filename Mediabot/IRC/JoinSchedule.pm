package Mediabot::IRC::JoinSchedule;

use strict;
use warnings;
use Scalar::Util qw(refaddr weaken);
use Mediabot::IRC::Timer qw(countdown cancel_countdown);

# One staggered JOIN/WHO sequence per login, including re-authentication
# on the same transport. Revocation precedes potentially reentrant cleanup.
sub cancel_for {
    my ($bot) = @_;
    my $old = delete $bot->{_join_schedule} or return;
    my $timers = delete $old->{timers};
    cancel_countdown($_) for values %$timers;
}

sub new {
    my ($class, $bot, $loop) = @_;
    cancel_for($bot);
    my $self = bless { bot => $bot, irc => $bot->{irc}, loop => $loop, timers => {} }, $class;
    weaken($self->{bot});
    weaken($self->{irc}) if ref $self->{irc};
    $bot->{_join_schedule} = $self;
    return $self;
}

sub current {
    my ($self) = @_;
    my $bot = $self->{bot} or return 0;
    return $bot->{_join_schedule} && refaddr($bot->{_join_schedule}) == refaddr($self)
        && $self->{irc} && $bot->{irc} && refaddr($self->{irc}) == refaddr($bot->{irc})
        && !$bot->{irc_restart_in_progress} && !$bot->{Quit}
        && eval { $self->{irc}->is_connected };
}

sub after {
    my ($self, $delay, $run) = @_;
    return unless $self->current;
    my $id = ++$self->{next};
    my $timer = countdown(
        loop => $self->{loop}, delay => $delay,
        on_expire => sub {
            delete $self->{timers}{$id} if $self->{timers};
            $run->() if $self->current;
        },
    );
    return unless $timer; # inline expiry
    return cancel_countdown($timer) unless $self->{timers};
    $self->{timers}{$id} = $timer;
    weaken($self->{timers}{$id}); # the loop owns the live notifier
    return;
}

1;
