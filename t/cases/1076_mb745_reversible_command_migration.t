# MB745/MB749 — a v3 pilot may shadow one eligible built-in and restore it exactly.

use strict;
use warnings;
use utf8;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..";
}

use Scalar::Util qw(refaddr);

{
    package T1076::Logger;
    sub new { bless { lines => [] }, shift }
    sub log { push @{ $_[0]{lines} }, $_[2]; 1 }
}

{
    package T1076::Scheduler;
    sub task_info { $_[0]{tasks}{$_[1]} }
    sub registration_id {
        my ($self, $name, $callback) = @_;
        my $task = $self->{tasks}{$name} or return;
        return unless Scalar::Util::refaddr($task->{cb}) == Scalar::Util::refaddr($callback);
        return $task->{task_id};
    }
    sub new { bless { tasks => {} }, shift }
    sub add { my ($s, %a) = @_; $s->{tasks}{$a{name}} = { %a, task_id => ++$s->{serial} }; $s }
    sub start { $_[0]{tasks}{$_[1]}{started} = 1; 1 }
    sub stop { $_[0]{tasks}{$_[1]}{started} = 0; 1 }
    sub remove { delete($_[0]{tasks}{$_[1]}) ? 1 : 0 }
}

{
    package T1076::Bot;
    sub new {
        require Mediabot::CommandRegistry;
        bless {
            registry => Mediabot::CommandRegistry->new,
            scheduler => T1076::Scheduler->new,
            logger => T1076::Logger->new,
            messages => [],
        }, shift;
    }
    sub command_registry { $_[0]{registry} }
    sub registry { $_[0]{registry} }
    sub plugin_channel_message { push @{ $_[0]{messages} }, [$_[1], $_[2]]; 1 }
}

{
    package T1076::Context;
    sub new { my ($c, %a) = @_; bless { %a, replies => [], notices => [] }, $c }
    sub nick { $_[0]{nick} }
    sub channel { $_[0]{channel} }
    sub command { $_[0]{command} }
    sub args { $_[0]{args} || [] }
    sub is_private { 0 }
    sub reply { push @{ $_[0]{replies} }, $_[1]; 1 }
    sub reply_private { push @{ $_[0]{notices} }, $_[1]; 1 }
}

{
    package T1076::Stream;
    sub write { $_[0]{output} .= $_[1] }
}

return sub {
    my ($assert) = @_;
    require Mediabot::PluginManager;

    my $bot = T1076::Bot->new;
    my %original;
    my %aliases = (abbrev => ['acronym'], roll => ['dice']);
    my $legacy_calls = 0;
    for my $name (qw(8ball abbrev choose flip morse roll)) {
        my $handler = sub { $legacy_calls++; 1 };
        $original{$name} = $handler;
        $bot->{registry}->register_command(
            name => $name, source => 'public', handler => $handler,
            aliases => $aliases{$name} || [],
            category => 'core', metadata => {
                builtin => 1, dispatch => 'registry', syntax => $name,
                migration_fallback => 1,
            });
    }

    my $manager = Mediabot::PluginManager->new(
        bot => $bot, plugin_dir => 'plugins');
    my $entry = $manager->load_package_v3('playful-v3', grants => [
        qw(irc.reply irc.notice irc.channel_message scheduler.jobs)
    ]);
    my $mounted = $bot->{registry}->command_for('abbrev', 'public');
    $assert->is($mounted->{metadata}{migration}, 'legacy-public-fallback',
        'pilot replaces only through the explicit migration bridge');

    my $ctx = T1076::Context->new(
        nick => 'Tangy', channel => '#development', command => 'abbrev',
        args => [qw(quiet little channel)]);
    $mounted->{handler}->($ctx);
    $assert->is($legacy_calls, 1,
        'disabled v3 package preserves the legacy command');

    $manager->set_v3_channel_policy('playful-v3', '#development',
        mode => 'observe');
    $manager->enable('playful-v3');
    $mounted->{handler}->($ctx);
    $assert->is($legacy_calls, 2,
        'observe executes a visible legacy fallback');
    $assert->is(scalar @{ $ctx->{replies} }, 0,
        'observe suppresses the v3 shadow reply');

    $manager->set_v3_channel_policy('playful-v3', '#development',
        mode => 'on');
    $mounted->{handler}->($ctx);
    $assert->is($legacy_calls, 2,
        'on makes the plugin authoritative for the pilot channel');
    $assert->is($ctx->{replies}[0], 'Tangy: QLC (3 word(s))',
        'on returns the migrated command result');

    my $morse = $bot->{registry}->handler_for('morse', 'public');
    my $on = T1076::Context->new(
        nick => 'Tangy', channel => '#development', command => 'morse',
        args => [qw(-d ... --- ...)]);
    $morse->($on);
    $assert->is($on->{replies}[0], 'SOS',
        'morse -d reaches Playful through the public command registry');
    my $off = T1076::Context->new(
        nick => 'Tangy', channel => '#other', command => 'morse',
        args => [qw(-d ... --- ...)]);
    $morse->($off);
    $assert->ok($legacy_calls == 3 && !@{ $off->{replies} },
        'other channels still use the existing native handler');

    require Mediabot::Help::Catalogue;
    my %catalogue = Mediabot::Help::Catalogue::internal_commands();
    for my $name (sort keys %original) {
        my $pilot = Mediabot::Help::Catalogue::command_entry(
            $manager, $on, $name, $catalogue{$name});
        $assert->is($pilot->{plugin}, 'playful-v3', "$name uses pilot help");
        my $other = Mediabot::Help::Catalogue::command_entry(
            $manager, $off, $name, $catalogue{$name});
        $assert->is($other->{desc}, $catalogue{$name}{desc}, "$name keeps native help elsewhere");
    }

    for my $example ([$on, 'AdVaNtAgE', 1], [$off, 'advantage', 0],
                     [$on, 'Defaults to 1d6', 0], [$off, 'Defaults to 1d6', 1]) {
        my ($context, $term, $expected) = @$example;
        my @names = Mediabot::Help::Catalogue::search_commands(
            $manager, $context, \%catalogue, $term);
        $assert->is(scalar(grep { $_ eq 'roll' } @names), $expected,
            "roll discovery for '$term' on " . $context->channel);
    }

    require Mediabot::Partyline::PluginAdmin;
    my $read_admin = sub {
        my ($command) = @_;
        my $stream = bless { output => '' }, 'T1076::Stream';
        Mediabot::Partyline::PluginAdmin::run($stream, $command, manager => $manager);
        return $stream->{output};
    };
    $assert->unlike($read_admin->('doctor playful-v3'), qr/cleanup_pending|retry: /,
        'normal operation does not suggest unloading the plugin');

    # Another command can acquire a native alias omitted by the plugin.
    my $registry = $bot->command_registry;
    my $bridge = $registry->command_for('roll', 'public');
    my $successor = $registry->register_command(
        name => 'dice', source => 'public', handler => sub { 1 });
    $registry->register_command(name => 'acronym', source => 'public', handler => sub { 1 });
    my $unloaded = eval { $manager->unregister_plugin('playful-v3'); 1 };
    my $error = $@;
    $assert->ok(!$unloaded && $error =~ /alias 'dice' conflicts/,
        'unload reports the alias that blocks native restoration');
    $assert->is(refaddr($registry->command_for('roll', 'public')), refaddr($bridge),
        'failed restoration keeps the mounted bridge');
    $assert->is(refaddr($registry->command_for('dice', 'public')), refaddr($successor),
        'failed restoration preserves the other registration');
    $assert->like($error, qr/alias 'acronym' conflicts/,
        'unload also identifies the earlier independent conflict');
    $assert->is(refaddr($registry->handler_for('choose', 'public')), refaddr($original{choose}),
        'commands after the first conflict already returned to native dispatch');

    my $doctor = $read_admin->('doctor playful-v3');
    $assert->like($doctor, qr/configuration=limited \(cleanup_pending\)/,
        'doctor distinguishes incomplete unload from an ordinary disabled package');
    $assert->like($doctor, qr/cleanup commands \(2\): abbrev, roll\r?\n/,
        'doctor names only outstanding command restorations');
    $assert->like($doctor, qr/retry: \.plugins unload playful-v3/,
        'doctor provides the existing recovery command');

    # A later owner may retire a restored command before the operator retries.
    $registry->unregister_command('choose', 'public');
    $registry->unregister_command('acronym', 'public');
    my $retry = eval { $manager->unregister_plugin('playful-v3'); 1 };
    my $retry_error = $@;
    $assert->ok(!$retry && $retry_error =~ /alias 'dice' conflicts/,
        'second unload reports the remaining conflict');
    $assert->is(refaddr($registry->handler_for('acronym', 'public')), refaddr($original{abbrev}),
        'second unload recovers the alias that became available');
    $assert->ok(!$registry->has_command('choose', 'public'),
        'retry cannot resurrect a previously retired registration');

    $assert->like($read_admin->('doctor playful-v3'), qr/cleanup commands \(1\): roll\r?\n/,
        'doctor follows cleanup progress on the next request');

    my $before = $legacy_calls;
    my $roll = $registry->handler_for('roll', 'public');
    $roll->(T1076::Context->new(nick => 'Tangy', channel => '#development',
        command => 'roll')) if $roll;
    $assert->is($legacy_calls, $before + 1,
        'the disabled bridge still serves the native command while unload is pending');

    $registry->unregister_command('dice', 'public');
    $manager->unregister_plugin('playful-v3');
    $assert->is(refaddr($registry->handler_for('dice', 'public')), refaddr($original{roll}),
        'retry restores the native alias and handler together');
    my $restored = $bot->{registry}->command_for('abbrev', 'public');
    $assert->is(refaddr($restored->{handler}), refaddr($original{abbrev}),
        'unload restores the exact built-in handler reference');
    $assert->is($restored->{metadata}{dispatch}, 'registry',
        'unload restores registry-native dispatch metadata');
    $assert->ok(!$bot->{registry}->command_for('abbrev', 'public')->{plugin},
        'no plugin ownership remains after rollback');
};
