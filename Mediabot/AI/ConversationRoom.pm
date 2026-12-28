package Mediabot::AI::ConversationRoom;

use strict;
use warnings;
use utf8;
use Mediabot::IRC::CaseMapping qw(fold_irc);
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);
use Encode qw(encode);
use Mediabot::Spark::Observer;

# Reuse the bounded observer, with a short conversational window. Identity
# stays local; only per-request speaker labels cross the provider boundary.
sub new {
    my ($class, %args) = @_;
    my $clock = $args{clock} || sub { time() };
    return bless {
        clock => $clock,
        runtime_state => $args{runtime_state},
        mapping => $args{runtime_state} ? $args{runtime_state}->casemapping : 'rfc1459',
        observer => Mediabot::Spark::Observer->new(
            clock => $clock, max_channels => 256, max_lines => 8,
            max_line_chars => 240, max_age_seconds => 300,
        ),
        quiet_until => {},
        generations => {},
        previous => {},
        serial => 0,
        versions => {},
    }, $class;
}

sub _channel_key {
    my ($self, $channel) = @_;
    my $mapping = $self->{runtime_state} ? $self->{runtime_state}->casemapping : 'rfc1459';
    if ($mapping ne $self->{mapping}) {
        # Folded channels and speakers cannot be split back into their
        # original identities. Keep the serial monotonic for pending replies.
        $self->{observer}->forget_channel($_) for @{ $self->{observer}->channels };
        $self->{$_} = {} for qw(previous generations versions quiet_until);
        $self->{mapping} = $mapping;
    }
    return _fold($channel, $self->{mapping});
}

sub _fold {
    my ($raw, $mapping) = @_;
    return '' unless defined($raw) && !ref($raw);
    return fold_irc("$raw", $mapping);
}

sub forget_channel {
    my ($self, $channel) = @_;
    my $key = $self->_channel_key($channel);
    $self->{observer}->forget_channel($key);
    delete $self->{previous}{$key};
    delete $self->{generations}{$key};
    delete $self->{versions}{$key};
    delete $self->{quiet_until}{$key};
    return 1;
}

# Only an isolated laugh leaves a pending joke's context intact. A mixed
# line such as "lol, but seriously ..." must still change the room.
sub _reaction {
    my ($text)=@_;
    return '' unless defined($text) && !ref($text);
    $text=lc $text;
    $text =~ s/\x03\d{0,2}(?:,\d{1,2})?|[\x02\x0f\x16\x1d\x1f]//g;
    $text =~ tr/’/'/;
    return 'pause' if $text =~ /\b(?:
        (?:stop|arr[eê]te(?:z)?|fini)\s+(?:les\s+)?(?:vannes|blagues)
        |(?:pas|plus)\s+de\s+(?:vannes|blagues)\s+(?:maintenant|svp|stp)
        |(?:stop\s+(?:joking|the\s+jokes)|no\s+more\s+jokes|basta\s+de\s+bromas)
        |(?:je\s+suis\s+en\s+deuil|i[' ]m\s+grieving|estoy\s+de\s+luto)
        |(?:je\s+viens\s+de\s+perdre|j'ai\s+perdu)\s+(?:mon|ma)\s+
            (?:p[eè]re|m[eè]re|fr[eè]re|s(?:œ|oe)ur|fils|fille|enfant|mari|femme|ami[e]?|chien|chat)
        |i\s+(?:just\s+)?lost\s+my\s+(?:father|mother|dad|mom|mum|brother|sister|son|daughter|wife|husband)
        |j'ai\s+besoin\s+d'aide\s+(?:urgente|tout\s+de\s+suite)
        |i\s+need\s+urgent\s+help|necesito\s+ayuda\s+urgente
    )\b/x;
    return 'laugh' if length($text)<=24 && $text =~
        /\A\s*(?:mdr+|ptdr+|lol+|lmao|(?:ha|hé|ja){2,5}|[😂🤣]\x{fe0f}?)\s*[!.]*\z/;
    return '';
}

sub observe_public_line {
    my ($self, %args) = @_;
    my $key = $self->_channel_key($args{channel});
    my $generation = $args{room_generation};
    if (defined($generation) && !ref($generation) && "$generation" =~ /^\d+\z/) {
        if (exists($self->{generations}{$key})
            && $self->{generations}{$key} != $generation) {
            $self->forget_channel($key);
        }
        $self->{generations}{$key} = $generation;
    }
    my %line=(%args,channel=>$key,nick=>_fold($args{nick},$self->{mapping}),
        bot_nick=>_fold($args{bot_nick},$self->{mapping}));
    my $reaction=_reaction($args{message});
    if ($reaction) {
        # Use the observer's own command and bot exclusions without recording
        # the potentially sensitive line in provider context.
        # Ingress marks human mentions as bot pressure. A direct request to
        # stop joking still applies, but an IRC command argument never does.
        my $direct=$args{addressed} && $reaction eq 'pause';
        my $probe=$self->{observer}->observe_public_line(%line,record=>0,
            ($direct ? (from_bot=>0) : ()));
        my $reason=$probe->{reason}//'';
        $reaction='' unless $reason eq 'human_context' || ($direct && $reason eq 'bot_trigger');
    }
    my $now=$self->{clock}->();
    if ($reaction eq 'pause') {
        $self->{observer}->forget_channel($key);
        delete $self->{previous}{$key};
        delete $self->{versions}{$key};
        $self->note_bot_pressure($key);
        $self->{quiet_until}{$key}=$now+30;
    }
    my $quiet=($self->{quiet_until}{$key}//0)>$now;
    delete $self->{quiet_until}{$key} unless $quiet;
    unless ($quiet || $reaction eq 'laugh') {
        my $observed=$self->{observer}->observe_public_line(%line);
        $self->{versions}{$key}=++$self->{serial}
            if ($observed->{reason}//'') eq 'human_context';
    }
    my %live = map { $_ => 1 } @{ $self->{observer}->channels() };
    for my $store (qw(generations previous versions quiet_until)) {
        delete $self->{$store}{$_} for grep { !$live{$_} } keys %{ $self->{$store} };
    }
    my $room=$self->snapshot($key);
    $room->{reaction}=$quiet ? 'pause' : $reaction if $quiet || $reaction;
    return $room;
}

sub snapshot {
    my ($self, $channel) = @_;
    my $key = $self->_channel_key($channel);
    my $lines = $self->{observer}->context_lines($key);
    my $activity = $self->{observer}->activity_summary($key, window_seconds => 300);
    my (%speakers, @context);
    for my $line (@$lines) {
        my ($nick, $text) = $line =~ /^([^:]+): (.*)\z/s;
        next unless defined $text;
        unless (exists $speakers{$nick}) {
            my $label = 'speaker' . (1 + scalar keys %speakers);
            $speakers{$nick} = $label;
        }
        push @context, { speaker => $speakers{$nick}, text => $text };
    }
    my $reason = @context < 3 || keys(%speakers) < 2 ? 'room_warming'
        : defined($activity->{last_bot_pressure_at})
            && $activity->{bot_pressure_quiet_seconds} < 30 ? 'room_busy'
        : 'room_ready';
    my $previous = $self->{previous}{$key};
    my $now = $self->{clock}->();
    my $previous_reply = ref($previous) eq 'HASH'
        && $now >= $previous->{at} && $now - $previous->{at} <= 300
        ? $previous->{text} : '';
    return {
        ready => $reason eq 'room_ready' ? 1 : 0,
        reason => $reason,
        context => \@context,
        fingerprint => sha256_hex(encode('UTF-8', join "\x00", $self->{versions}{$key} // 0, @$lines)),
        previous_reply => $previous_reply,
    };
}

sub note_delivery {
    my ($self, $channel, $text) = @_;
    return 0 unless defined($text) && !ref($text) && length($text) <= 280
        && $text !~ /[\x00-\x1f\x7f]/;
    my $key = $self->_channel_key($channel);
    $self->note_bot_pressure($key);
    $self->{previous}{$key} = { at => $self->{clock}->(), text => "$text" };
    return 1;
}

sub note_bot_pressure {
    my ($self, $channel) = @_;
    $self->{observer}->observe_public_line(
        channel => $self->_channel_key($channel), nick => 'conversation-bot', bot_nick => 'conversation-bot',
        message => 'delivery', from_bot => 1,
    );
    return 1;
}

1;
