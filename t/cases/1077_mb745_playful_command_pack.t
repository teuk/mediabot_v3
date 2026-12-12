# MB745 — the first-party playful pack keeps the six command contracts bounded.

use strict;
use warnings;
use utf8;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..", "$Bin/../../plugins/playful-v3/lib";
}

return sub {
    my ($assert) = @_;
    require Mediabot::PluginContext;
    require Mediabot::Plugin::InvocationV3;
    require Playful;

    my $authority = Mediabot::PluginContext->new(
        plugin => 'playful-v3',
        requested => [qw(irc.reply irc.notice)],
        granted => [qw(irc.reply irc.notice)]);
    my $plugin = Mediabot::Plugin::Playful->new(context => $authority);

    my (@replies, @notices);
    my $invoke = sub {
        my ($command, $args) = @_;
        return Mediabot::Plugin::InvocationV3->new(
            nick => 'Tangy', channel => '#development', command => $command,
            args => $args, source => 'public', is_private => 0,
            authority => $authority, activation => 'on',
            config => { language => 'fr' },
            reply_sink => sub { push @replies, $_[0]; 1 },
            notice_sink => sub { push @notices, $_[0]; 1 },
        );
    };

    $plugin->command_abbrev($authority, $invoke->('abbrev', [qw(quiet little channel)]));
    $assert->is($replies[-1], 'Tangy: QLC (3 word(s))',
        'abbrev preserves the compact acronym contract');

    $plugin->command_morse($authority, $invoke->('morse', ['SOS']));
    $assert->is($replies[-1], '... --- ...',
        'morse keeps the expected alphabet mapping');

    $plugin->command_morse($authority, $invoke->('morse', ['decode']));
    $assert->is($replies[-1], '-.. . -.-. --- -.. .',
        'morse encodes decode as ordinary text');

    for my $case (
        [[qw(-d ... --- ... / .- .. -.. .)], 'SOS AIDE'],
        [[qw(-D .-/.---- ----- ?)], 'A 10?'],
        [['-d', ('.') x 30], 'E' x 30],
    ) {
        my ($args, $expected) = @$case;
        $plugin->command_morse($authority, $invoke->('morse', $args));
        $assert->is($replies[-1], $expected,
            'morse decodes letters, digits, placeholders and word boundaries');
    }
    for my $case (
        [['-d'], qr/Syntax:.*-d/],
        [[qw(-d ... ......)], qr/Invalid Morse/],
        [[qw(-d ... / / ---)], qr/Invalid Morse/],
        [['-d', ('.') x 32], qr/Morse input too long/],
        [['-d', './' x 128 . '.'], qr/Morse input too long/],
    ) {
        my ($args, $expected) = @$case;
        my $before = @replies;
        $plugin->command_morse($authority, $invoke->('morse', $args));
        $assert->ok(@replies == $before && ($notices[-1] // '') =~ $expected,
            'invalid or truncated Morse receives a private notice before any decoded reply');
    }

    my @long_input = ('0' x 40, '9' x 39);
    my $encoded = join ' / ', join(' ', ('-----') x 40), join(' ', ('----.') x 39);
    my $reply_start = @replies;
    $plugin->command_morse($authority, $invoke->('morse', \@long_input));
    my @morse_lines = @replies[$reply_start .. $#replies];
    $assert->is(join(' ', @morse_lines), $encoded,
        'Playful sends every Morse symbol and the word separator for valid long input');
    $assert->ok(@morse_lines == 2 && !grep({ length($_) > 400 } @morse_lines),
        'Playful splits long Morse into two bounded replies');

    require Mediabot::Mediabot;
    require Mediabot::Context;
    my $bot = Mediabot->new({});
    my $ctx = Mediabot::Context->new(bot=>$bot,nick=>'Tangy',channel=>'#development',
        command=>'morse',args=>\@long_input);
    my $native_reply;
    {
        no warnings qw(redefine once);
        local *Mediabot::UserCommands::botPrivmsg = sub { $native_reply = $_[2]; 1 };
        $bot->command_registry->handler_for('morse','public')->($ctx);
    }
    $assert->is($native_reply, $encoded, 'native Morse hands the complete encoding to the IRC sender');

    for my $case (
        [[qw(-d ... --- ... / .- .. -.. .)], 'reply', 'SOS AIDE'],
        [[qw(-D .-/.---- ----- ?)], 'reply', 'A 10?'],
        [['-d'], 'notice', 'Syntax: morse -d <Morse code>'],
        [[qw(-d ... / / ---)], 'notice', 'Invalid Morse. Separate letters with spaces and words with /.'],
        [['-d', ('.') x 401], 'notice', 'Morse input too long. Split it into shorter messages.'],
    ) {
        my ($args, $sink, $expected) = @$case;
        my @sent;
        my $request = Mediabot::Context->new(bot=>$bot, nick=>'Tangy', channel=>'#development',
            command=>'morse', args=>$args);
        {
            no warnings qw(redefine once);
            local *Mediabot::UserCommands::botPrivmsg = sub { push @sent, ['reply', @_[1, 2]]; 1 };
            local *Mediabot::UserCommands::botNotice = sub { push @sent, ['notice', @_[1, 2]]; 1 };
            $bot->command_registry->handler_for('morse','public')->($request);
        }
        my $dest = $sink eq 'reply' ? '#development' : 'Tangy';
        $assert->is(scalar @sent, 1, 'native Morse sends exactly one response');
        $assert->is(join('|', @{$sent[0] // []}), join('|', $sink, $dest, $expected),
            "native Morse sends $expected to $dest");
    }

    {
        my $manager = $bot->plugin_manager;
        $manager->load_package_v3('playful-v3', grants => [qw(irc.reply irc.notice)]);
        $manager->set_v3_channel_policy('playful-v3', '#pilot', mode => 'on');
        $manager->enable('playful-v3');
        my (@help, @wire);
        no warnings qw(redefine once);
        local *Mediabot::botNotice = sub { push @help, [@_[1, 2]]; 1 };
        local *Mediabot::botPrivmsg = sub { push @wire, ['playful', @_[1, 2]]; 1 };
        local *Mediabot::UserCommands::botPrivmsg = sub { push @wire, ['native', @_[1, 2]]; 1 };
        my $check = sub {
            my ($channel, $owner) = @_;
            @help = @wire = ();
            for my $call (['help', 'morse'], ['morse', qw(-d ... --- ...)]) {
                my ($name, @args) = @$call;
                my $request = Mediabot::Context->new(bot=>$bot, nick=>'Tangy',
                    channel=>$channel, command=>$name, args=>\@args);
                $bot->command_registry->handler_for($name, 'public')->($request);
            }
            my $title = $owner eq 'native' ? 'Internal command: morse' : 'Plugin command: morse (playful-v3)';
            $assert->is($help[0][1], $title, "$channel identifies the visible $owner handler");
            $assert->ok(@help && !grep({ $_->[0] ne 'Tangy' } @help), 'help is private');
            $assert->like(join(' ', map { $_->[1] } @help), qr/morse -d/i, 'help explains decoding');
            $assert->is(scalar @wire, 1, 'one visible Morse reply');
            $assert->is(join('|', @{$wire[0] // []}), "$owner|$channel|SOS",
                "$channel decodes through the advertised handler");
            for my $query (['AdVaNtAgE', 'playful'], ['Defaults to 1d6', 'native']) {
                @help = ();
                my $request = Mediabot::Context->new(bot=>$bot, nick=>'Tangy',
                    channel=>$channel, command=>'help', args=>['search', $query->[0]]);
                $bot->command_registry->handler_for('help', 'public')->($request);
                my @found = grep { $_->[1] =~ /^Matches: .*\broll\b/ } @help;
                $assert->is(scalar @found, $owner eq $query->[1] ? 1 : 0,
                    "$channel search for '$query->[0]' follows $owner help");
                $assert->ok(@help && !grep({ $_->[0] ne 'Tangy' } @help), 'search replies privately');
            }
        };
        $check->('#pilot', 'playful');
        $check->('#other', 'native');
        $manager->set_v3_channel_policy('playful-v3', '#pilot', mode => 'observe');
        $check->('#pilot', 'native');
        $manager->set_v3_channel_policy('playful-v3', '#pilot', mode => 'on');
        $manager->disable('playful-v3');
        $check->('#pilot', 'native');
        $manager->unregister_plugin('playful-v3');
        $check->('#pilot', 'native');
    }

    $plugin->command_choose($authority,
        $invoke->('choose', ['tea', '|', 'coffee', '|', 'tea']));
    $assert->like($replies[-1], qr/Tangy: I choose\.\.\. (?:tea|coffee)!/,
        'choose returns one deduplicated option');
    $assert->like($notices[-1], qr/duplicate option/,
        'choose reports duplicate removal privately');

    $plugin->command_flip($authority, $invoke->('flip', ['3']));
    $assert->like($replies[-1], qr/flipped 3 coins: [HT]{3}/,
        'flip supports the bounded multi-flip form');
    $plugin->command_flip($authority, $invoke->('flip', ['stats']));
    $assert->like($replies[-1], qr/3 total\z/,
        'flip maintains channel-local statistics');

    $plugin->command_roll($authority, $invoke->('roll', ['1d20', '+2', 'adv']));
    $assert->like($replies[-1], qr/rolled 1d20 \(adv\).*→/,
        'roll preserves modifier and advantage rendering');
    $plugin->command_roll($authority, $invoke->('roll', ['history']));
    $assert->like($replies[-1], qr/^Last rolls:/,
        'roll retains a bounded channel history');

    $plugin->command_8ball($authority,
        $invoke->('8ball', ['Est-ce', 'raisonnable', '?']));
    $assert->like($replies[-1], qr/\[8ball\].*Tangy:/,
        '8ball emits one language-scoped answer');

    $plugin->command_morse($authority, $invoke->('morse', ['x' x 81]));
    $assert->like($notices[-1], qr/max 80 chars/,
        'morse rejects oversized input through the notice sink');
};
