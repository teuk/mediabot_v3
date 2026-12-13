# MB742 — bounded invocation and requested-intersect-granted capabilities.

use strict;
use warnings;
use utf8;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..";
}

return sub {
    my ($assert) = @_;

    require Mediabot::PluginContext;
    require Mediabot::Plugin::InvocationV3;

    my (@replies, @notices);
    my $output_allowed = 1;
    my @source_args = ('one', 'two');
    my $context = Mediabot::PluginContext->new(
        plugin    => 'hello-v3',
        requested => [qw(irc.reply irc.notice)],
        granted   => [qw(irc.reply http.fetch)],
    );
    my $invocation = Mediabot::Plugin::InvocationV3->new(
        nick        => "Tangy\r\n",
        channel     => '#i/o',
        command     => 'v3hello',
        args        => \@source_args,
        source      => 'public',
        is_private  => 0,
        authority   => $context,
        activation  => 'on',
        config      => { greeting => 'hello' },
        output_guard => sub { $output_allowed },
        reply_sink  => sub { push @replies, $_[0]; 1 },
        notice_sink => sub { push @notices, $_[0]; 1 },
    );

    $assert->is(join(',', $context->requested_capabilities),
        'irc.notice,irc.reply', 'requested capabilities are deterministic');
    $assert->is(join(',', $context->effective_capabilities),
        'irc.reply', 'effective capability is the strict intersection');
    $assert->is($context->has_capability('http.fetch'), 0,
        'an unrequested grant never becomes effective');
    $assert->is($invocation->nick, 'Tangy ',
        'invocation sanitizes line breaks in copied identity');
    $assert->is($invocation->activation_mode, 'on',
        'invocation carries its bounded channel activation snapshot');
    $assert->is($invocation->config_value('greeting'), 'hello',
        'invocation exposes only its copied typed configuration');

    $context->reply($invocation, "  hello\nworld  ");
    $assert->is($replies[0], 'hello world',
        'reply crosses the bounded capability-checked sink');
    $assert->is(scalar @notices, 0, 'reply does not cross notice sink');

    $output_allowed = 0;
    $assert->is($context->reply($invocation, 'late'), 0,
        'late output revocation returns without reaching IRC');
    $assert->is(scalar @replies, 1,
        'late output revocation leaves the sink untouched');

    my $ok = eval { $context->notice($invocation, 'secret'); 1 };
    $assert->like($@ // '', qr/capability 'irc\.notice' was not granted/,
        'missing capability fails closed');
    $assert->is(scalar @notices, 0, 'failed notice emits nothing');

    push @source_args, 'late';
    my $copied = $invocation->args;
    push @$copied, 'local';
    $assert->is(join(',', @{ $invocation->args }), 'one,two',
        'invocation arguments are copied on input and output');
    $assert->is($invocation->public_argument_text, 'one two',
        'short text is reconstructed from the detached argument copy');
    $assert->is($invocation->public_argument_tail, 'two',
        'the first argument is excluded from a subcommand payload');

    my @long_args = ("a\r\nb\0c", undef, {}, 'x' x 600, ('z') x 40);
    my %params = (
        nick => 'Tangy', channel => '#i/o', command => 'v3hello',
        authority => $context, args => \@long_args, source => 'public',
        reply_sink => sub { 1 }, notice_sink => sub { 1 },
    );
    my $long = Mediabot::Plugin::InvocationV3->new(%params);
    my $private = Mediabot::Plugin::InvocationV3->new(%params, is_private => 1);
    my $event = Mediabot::Plugin::InvocationV3->new(%params, source => 'event');
    @long_args = ('changed');
    $assert->is(scalar @{ $long->args }, 32, 'the token count stays bounded');
    $assert->is(length($long->args->[1]), 256, 'the token size stays bounded');
    $assert->is($long->public_argument_text, 'a b c ' . ('x' x 506),
        'the detached line is sanitized, scalar-only and capped at 512 characters');
    $assert->ok(!defined($long->public_argument_tail),
        'an overlong payload never exposes a shortened value for storage');
    my @input = ('add', 'a' x 255, 'b' x 256);
    my $exact = Mediabot::Plugin::InvocationV3->new(%params, args => \@input);
    push @input, 'extra';
    $assert->is($exact->public_argument_tail, ('a' x 255) . ' ' . ('b' x 256),
        'a detached 512-character tail counts the space between arguments');
    $assert->is(length($exact->public_argument_text), 512,
        'the existing whole-line accessor retains its own limit');
    my $over = Mediabot::Plugin::InvocationV3->new(%params, args => \@input);
    $assert->ok(!defined($over->public_argument_tail),
        'overflow is detected even when no individual token is clipped');
    $assert->ok(!defined($private->public_argument_tail) && !defined($event->public_argument_tail),
        'private messages and events expose no public subcommand payload');
    $assert->ok(!defined($private->public_argument_text) && !defined($event->public_argument_text),
        'private messages and events expose no public command text');
    $assert->ok(!$context->can('bot') && !$context->can('database')
            && !$invocation->can('message'),
        'v3 surfaces expose no bot, database or raw message accessor');

    $ok = eval { $context->reply($invocation, 'x' x 401); 1 };
    $assert->like($@ // '', qr/exceeds 400 bytes/,
        'output remains bounded before it reaches IRC');
};
