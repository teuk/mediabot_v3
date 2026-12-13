package Mediabot::Plugin::InvocationV3;

use strict;
use warnings;
use utf8;

use Scalar::Util qw(refaddr);
use Mediabot::IRC::Text qw(decode_irc_text);

my %STATE;

sub _state {
    my ($self) = @_;
    return $STATE{ refaddr($self) };
}

sub _safe_scalar {
    my ($value, $limit) = @_;
    return '' unless defined($value) && !ref($value);
    my $text = "$value";
    $text =~ s/[\r\n\0]+/ /g;
    return substr($text, 0, $limit);
}

# Keep the first token separate so a subcommand consumes none of the
# payload budget. One extra character distinguishes overflow from an exact fit.
sub _argument_parts {
    my ($args) = @_;
    my ($first, $tail);
    for my $value (@$args) {
        next unless defined($value) && !ref($value);
        if (!defined $first) {
            $first = _safe_scalar(decode_irc_text($value), 512);
            next;
        }
        $tail = defined($tail) ? $tail . ' ' : '';
        $tail .= _safe_scalar(decode_irc_text($value), 513 - length($tail));
        last if length($tail) >= 513;
    }
    return [ $first // '', $tail ];
}

sub _copy_config {
    my ($config) = @_;
    return {} unless ref($config) eq 'HASH';
    my %copy;
    for my $key (keys %$config) {
        my $value = $config->{$key};
        next if ref($value);
        $copy{$key} = $value;
    }
    return \%copy;
}

sub new {
    my ($class, %args) = @_;

    require Mediabot::Plugin::PrincipalV3;
    my $principal = $args{principal};
    $principal = Mediabot::Plugin::PrincipalV3->anonymous
        unless ref($principal);
    die "InvocationV3: invalid principal\n"
        unless eval { $principal->isa('Mediabot::Plugin::PrincipalV3') };

    my @clean_args;
    my $parts;
    if (ref($args{args}) eq 'ARRAY') {
        my $clipped = @{ $args{args} } > 32;
        for my $value (@{ $args{args} }) {
            next unless defined($value) && !ref($value);
            $clipped = 1 if length($value) > 256;
            push @clean_args, _safe_scalar($value, 256);
            last if @clean_args >= 32;
        }
        # Only keep a second, bounded copy when the token view can lose text.
        $parts = _argument_parts($args{args})
            if $clipped && ($args{source} // '') eq 'public' && !$args{is_private};
    }

    die "InvocationV3: reply sink must be CODE\n"
        unless ref($args{reply_sink}) eq 'CODE';
    die "InvocationV3: notice sink must be CODE\n"
        unless ref($args{notice_sink}) eq 'CODE';
    die "InvocationV3: PluginContext authority is required\n"
        unless ref($args{authority})
            && eval { $args{authority}->isa('Mediabot::PluginContext') };
    my $activation = defined($args{activation}) ? $args{activation} : 'off';
    die "InvocationV3: invalid activation mode\n"
        unless !ref($activation) && $activation =~ /\A(?:off|observe|on)\z/;
    die "InvocationV3: output guard must be CODE\n"
        if exists($args{output_guard}) && ref($args{output_guard}) ne 'CODE';

    my $opaque = 0;
    my $self = bless \$opaque, $class;
    $STATE{ refaddr($self) } = {
        observed_at => defined($args{observed_at}) && !ref($args{observed_at})
            && "$args{observed_at}" =~ /\A[0-9]+(?:\.[0-9]+)?\z/ ? 0 + $args{observed_at} : undef,
        nick        => _safe_scalar($args{nick}, 64),
        channel     => _safe_scalar($args{channel}, 128),
        command     => _safe_scalar($args{command}, 32),
        args        => \@clean_args,
        public_argument_parts => $parts,
        source      => _safe_scalar($args{source}, 16),
        is_private  => $args{is_private} ? 1 : 0,
        reply_sink  => $args{reply_sink},
        notice_sink => $args{notice_sink},
        authority   => $args{authority},
        activation  => "$activation",
        config      => _copy_config($args{config}),
        output_guard => $args{output_guard},
        principal    => $principal,
        origin_token => $args{origin_token},
    };
    return $self;
}

sub observed_at { _state($_[0])->{observed_at} }
sub nick       { _state($_[0])->{nick} }
sub channel    { _state($_[0])->{channel} }
sub command    { _state($_[0])->{command} }
sub source     { _state($_[0])->{source} }
sub is_private { _state($_[0])->{is_private} ? 1 : 0 }
sub args       { [ @{ _state($_[0])->{args} } ] }

sub _public_argument_parts {
    my $state = _state($_[0]);
    return if $state->{is_private} || $state->{source} ne 'public';
    return @{ $state->{public_argument_parts} // _argument_parts($state->{args}) };
}

sub public_argument_text {
    my ($first, $tail) = _public_argument_parts($_[0]);
    return undef unless defined $first;
    return $first unless defined $tail;
    return substr($first . ' ' . $tail, 0, 512);
}

sub public_argument_tail {
    my ($first, $tail) = _public_argument_parts($_[0]);
    return undef unless defined $first;
    return '' unless defined $tail;
    return length($tail) > 512 ? undef : $tail;
}

sub activation_mode { _state($_[0])->{activation} }
sub config { _copy_config(_state($_[0])->{config}) }
sub principal { _state($_[0])->{principal} }

sub _authorized_by {
    my ($self, $token) = @_;
    my $origin = _state($self)->{origin_token};
    return 0 unless ref($origin) && ref($token);
    return refaddr($origin) == refaddr($token) ? 1 : 0;
}

sub config_value {
    my ($self, $key) = @_;
    return undef unless defined($key) && !ref($key);
    return _state($self)->{config}{$key};
}

sub output_allowed {
    my ($self) = @_;
    my $state = _state($self);
    return 0 unless $state->{activation} eq 'on';
    return 1 unless ref($state->{output_guard}) eq 'CODE';
    return $state->{output_guard}->() ? 1 : 0;
}

sub _emit_reply {
    my ($self, $text) = @_;
    my $state = _state($self);
    $state->{authority}->require_capability('irc.reply');
    return 0 unless $self->output_allowed;
    return $state->{reply_sink}->($text);
}

sub _emit_notice {
    my ($self, $text) = @_;
    my $state = _state($self);
    $state->{authority}->require_capability('irc.notice');
    return 0 unless $self->output_allowed;
    return $state->{notice_sink}->($text);
}

sub DESTROY {
    my ($self) = @_;
    delete $STATE{ refaddr($self) };
}

1;
