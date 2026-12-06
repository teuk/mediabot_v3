# MB742 — explicit API v3 loading, lifecycle and registry integration.

use strict;
use warnings;
use utf8;
use File::Temp qw(tempdir);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..";
}

{
    package T1068::Log;
    sub new { bless { lines => [] }, shift }
    sub log { push @{ $_[0]{lines} }, $_[2]; 1 }
}

{
    package T1068::Bot;
    sub new {
        require Mediabot::CommandRegistry;
        return bless {
            registry => Mediabot::CommandRegistry->new,
            logger   => T1068::Log->new,
        }, shift;
    }
    sub command_registry { $_[0]{registry} }
    sub registry { $_[0]{registry} }
    sub getLoop { $_[0]{loop} }
}

{
    package T1068::Context;
    sub new { my ($class, %args) = @_; bless { %args, replies => [], notices => [] }, $class }
    sub nick { $_[0]{nick} }
    sub channel { $_[0]{channel} }
    sub command { $_[0]{command} }
    sub args { $_[0]{args} || [] }
    sub is_private { 0 }
    sub reply { push @{ $_[0]{replies} }, $_[1]; 1 }
    sub reply_private { push @{ $_[0]{notices} }, $_[1]; 1 }
}

{
    package T1068::IRC;
    sub is_connected { 1 }
}

{
    package T1068::ManagedHTTP;
    sub fetch {
        my ($self, $package, $request, $callback) = @_;
        push @{ $self->{requests} }, $request;
        push @{ $self->{callbacks} }, $callback;
        return {accepted => 1};
    }
    sub cancel_plugin { $_[0]{cancellations}++; 1 }
}

sub drain_script_1068 {
    my ($bot, $processes) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
    while (keys %{ $processes->{active} }) {
        die "API v3 script subprocess was never reaped" if clock_gettime(CLOCK_MONOTONIC) > $deadline;
        $bot->{loop}->loop_once(0.1);
    }
    return;
}

sub write_script_1068 {
    my ($path, $source) = @_;
    open my $fh, '>:encoding(UTF-8)', $path or die "open script fixture: $!";
    print {$fh} $source;
    close $fh or die "close script fixture: $!";
    return;
}

sub script_commands_1068 {
    my ($assert) = @_;
    require IO::Async::Loop;
    require Mediabot::Metrics;
    require Mediabot::Plugin::ScaffoldV3;
    my $root = tempdir(CLEANUP => 1);
    my $bot = T1068::Bot->new;
    $bot->{loop} = IO::Async::Loop->new;
    $bot->{metrics} = Mediabot::Metrics->new(enabled => 1);
    my $refused = 'mediabot_plugin_v3_script_admission_refused_total';
    my $manager = Mediabot::PluginManager->new(bot => $bot, plugin_dir => $root);

    for my $language (qw(python tcl)) {
        my $name = "hello-$language";
        my $command = "hello_$language";
        Mediabot::Plugin::ScaffoldV3::create(
            directory => $root, name => $name, language => $language);
        if ($language eq 'tcl') {
            # Tcllib is optional. Exercise the generated template when it is installed.
            open my $tcl, '|-', 'tclsh' or die "cannot launch tclsh: $!";
            print {$tcl} "if {[catch {package require json; package require json::write}]} {exit 1}\nexit 0\n";
            unless (close $tcl) {
                write_script_1068("$root/$name/lib/greeting.tcl", <<'TCL');
fconfigure stdin -encoding utf-8
fconfigure stdout -encoding utf-8
set request [read stdin]
if {![string match {*Élodie*} $request] || ![string match {*Salut*} $request]} {exit 1}
puts {{"protocol":"mediabot-script-v1","ok":true,"actions":[{"type":"reply","text":"Salut, Élodie!"}]}}
TCL
            }
        }
        my $entry = $manager->load_package_v3($name, grants => ['irc.reply']);
        my $handler = $bot->{registry}->handler_for($command, 'public');
        my $ctx = T1068::Context->new(nick => 'Tangy', channel => '#v3',
            args => ['Élodie']);
        my $processes = $manager->v3_runtime->script_processes;
        $handler->($ctx);
        $assert->is(scalar(keys %{ $processes->{active} }), 0, "$language stays off after load");
        $manager->enable($name);
        $handler->($ctx);
        $assert->is(scalar(keys %{ $processes->{active} }), 0, "$language runs only on channels opted in");
        $manager->set_v3_channel_policy($name, '#v3', mode => 'observe', config => {greeting => 'Salut'});
        $handler->($ctx);
        $assert->is(scalar(keys %{ $processes->{active} }), 1, "$language runs asynchronously in observe");
        $handler->($ctx);
        $assert->is($bot->{metrics}->get($refused, {plugin => $name, reason => 'package_busy'}) // 0,
            1, "$language reports a busy package in observe");
        drain_script_1068($bot, $processes);
        $assert->is(scalar @{ $ctx->{replies} }, 0, "$language observe suppresses output");
        $manager->set_v3_channel_policy($name, '#v3', mode => 'on');
        $manager->set_v3_channel_policy($name, '#other', mode => 'on');
        my $other = T1068::Context->new(nick => 'Cino', channel => '#other',
            args => ['Lune']);
        $handler->($ctx);
        $handler->($other);
        $manager->set_v3_channel_policy($name, '#other', mode => 'off');
        drain_script_1068($bot, $processes);
        $assert->is(join('|', @{ $ctx->{replies} }), 'Salut, Élodie!',
            "$language preserves the first invocation when the refused channel policy changes");
        $assert->is($bot->{metrics}->get($refused, {plugin => $name, reason => 'package_busy'}) // 0,
            2, "$language counts each busy admission once");
        my $report = $manager->v3_failure_report($name);
        $assert->is(join(',', $report->{total_successes}, $report->{total_failures},
                scalar @{$ctx->{notices}}, scalar @{$other->{replies}}, scalar @{$other->{notices}}),
            '2,0,0,0,0', "$language capacity refusals do not enter the ledger or send IRC output");
        $handler->($ctx);
        $manager->set_v3_channel_policy($name, '#V3', mode => 'off');
        $manager->set_v3_channel_policy($name, '#v3', mode => 'on');
        drain_script_1068($bot, $processes);
        $assert->is(scalar @{ $ctx->{replies} }, 1, "$language discards work on policy change");
        $handler->($ctx);
        $manager->unregister_plugin($name);
        $handler->($ctx);
        drain_script_1068($bot, $processes);
        $assert->is(scalar @{ $ctx->{replies} }, 1, "$language unload cancels work and old callbacks");
    }

    my $name = 'hello-python';
    my $path = "$root/$name/lib/greeting.py";
    write_script_1068($path, <<'PYTHON');
import json
import sys
import time
data = json.load(sys.stdin.buffer)["data"]
assert set(data) == {"channel", "nick", "command", "args", "handler", "activation", "config"}
assert data["handler"] == "command_greet"
mode = data["args"][0]
if mode == "large":
    sys.stderr.write("x" * 17000)
if mode == "slow":
    time.sleep(30)
actions = [{"type": "reply", "text": "ready"}]
if mode == "bad":
    actions.append({"type": "notice", "text": "ungranted"})
if mode == "twice":
    actions.append({"type": "reply", "text": "second reply"})
print(json.dumps({"protocol": "mediabot-script-v1", "actions": actions}))
PYTHON
    my $script_entry = $manager->load_package_v3($name, grants => ['irc.reply']);
    $manager->enable($name);
    $manager->set_v3_channel_policy($name, '#v3', mode => 'on');
    my $handler = $bot->{registry}->handler_for('hello_python', 'public');
    my $processes = $manager->v3_runtime->script_processes;
    my $legacy = eval {
        $script_entry->{object}->dispatch($processes,
            $script_entry->{metadata}{plugin_context}, undef, 'command_greet', sub {});
        1;
    };
    $assert->like($legacy ? '' : $@, qr/script dispatcher signature mismatch; restart Mediabot/,
        'the pre-MB1480 signature gives a restart diagnostic before launching a child');
    for my $case (['bad', qr/actions were refused/, 'script_actions_refused'],
                   ['large', qr/output exceeds the byte limit/, 'script_output_limit'],
                   ['slow', qr/script timed out/, 'script_timeout']) {
        my ($mode, $failure, $reason) = @$case;
        my $ctx = T1068::Context->new(channel => '#v3', nick => 'Tangy', args => [$mode]);
        $handler->($ctx);
        drain_script_1068($bot, $processes);
        $assert->is(scalar @{ $ctx->{replies} }, 0, "$mode script response cannot leak a partial reply");
        $assert->like($bot->{logger}{lines}[-1] // '', $failure, "$mode script failure is reported");
        $assert->is($manager->v3_diagnostic_report($name)->{execution}{last_failure_reason},
            $reason, "$mode script failure has a fixed operator reason");
        if ($mode ne 'slow') {
            $ctx->{args} = ['valid'];
            $handler->($ctx);
            drain_script_1068($bot, $processes);
            $assert->is($ctx->{replies}[0] // '', 'ready', "script can recover after $mode failure");
        }
    }

    {
        require Mediabot::AI::ConversationRuntimeState;
        my $membership = Mediabot::AI::ConversationRuntimeState->new;
        $membership->mark_connected;
        $membership->mark_joined('#v3');
        local $bot->{wit_runtime_state} = $membership;
        local $bot->{irc} = bless {}, 'T1068::IRC';

        my $old_transport = T1068::Context->new(channel => '#v3', nick => 'Tangy', args => ['valid']);
        $handler->($old_transport);
        $assert->is($processes->pending_count, 1, 'a command has an interpreter in flight at replacement');
        $bot->{irc} = bless {}, 'T1068::IRC';
        drain_script_1068($bot, $processes);
        $assert->is(scalar @{ $old_transport->{replies} }, 0,
            'a command cannot reply on a replacement IRC connection');

        my $old_membership = T1068::Context->new(channel => '#v3', nick => 'Tangy', args => ['valid']);
        $handler->($old_membership);
        $membership->mark_left('#v3');
        $membership->mark_joined('#v3');
        drain_script_1068($bot, $processes);
        $assert->is(scalar @{ $old_membership->{replies} }, 0,
            'part and rejoin invalidate an in-flight command');

        my $two_actions = T1068::Context->new(channel => '#v3', nick => 'Tangy', args => ['twice']);
        $handler->($two_actions);
        {
            no warnings 'redefine';
            my $reply = T1068::Context->can('reply');
            local *T1068::Context::reply = sub {
                $reply->(@_);
                $manager->set_v3_channel_policy($name, '#V3', mode => 'on', config => { greeting => 'Apres' });
                return 1;
            };
            drain_script_1068($bot, $processes);
        }
        $assert->is(JSON::PP::encode_json($two_actions->{replies}), '["ready"]',
            'editing the channel policy during one command action suppresses the rest');

        my $fresh = T1068::Context->new(channel => '#v3', nick => 'Tangy', args => ['twice']);
        $handler->($fresh);
        drain_script_1068($bot, $processes);
        $assert->is(JSON::PP::encode_json($fresh->{replies}), '["ready","second reply"]',
            'a fresh command can reply under the new connection, membership and policy');

        my $long_channel = '#' . ('z' x 127);
        $membership->mark_joined($long_channel);
        $manager->set_v3_channel_policy($name, $long_channel, mode => 'on');
        my $long_context = T1068::Context->new(
            channel => $long_channel, nick => 'Tangy', args => ['valid']);
        $handler->($long_context);
        drain_script_1068($bot, $processes);
        $assert->is(JSON::PP::encode_json($long_context->{replies}), '["ready"]',
            'command delivery accepts the full channel name length allowed by policy');
    }

    $manager->unregister_plugin($name);

    # Fill the bot-wide pool without pumping the loop. Each package owns a
    # different registered command, so the fifth refusal is pool-wide.
    my @slots;
    for my $slot (1 .. 5) {
        my $package = "slot-$slot";
        my $command = "script_slot_$slot";
        Mediabot::Plugin::ScaffoldV3::create(
            directory => $root, name => $package, language => 'python', command => $command);
        $manager->load_package_v3($package, grants => ['irc.reply']);
        $manager->enable($package);
        $manager->set_v3_channel_policy($package, '#v3', mode => 'on');
        my $callback = $bot->{registry}->handler_for($command, 'public');
        my $ctx = T1068::Context->new(channel => '#v3', nick => 'Tangy');
        $callback->($ctx);
        push @slots, [$package, $callback, $ctx];
    }
    my ($last_package, $last_callback, $last_ctx) = @{ $slots[-1] };
    $assert->is($processes->pending_count, 4, 'four packages occupy the bot script pool');
    $assert->is($bot->{metrics}->get($refused, {plugin => $last_package, reason => 'bot_busy'}) // 0,
        1, 'a fifth package reports bot-wide saturation');
    drain_script_1068($bot, $processes);
    $assert->is(join(',', map { scalar @{$_->[2]{replies}} } @slots),
        '1,1,1,1,0', 'a refused script is not queued and the accepted four complete');
    $last_callback->($last_ctx);
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{$last_ctx->{replies}}, 1, 'a fresh call can use the freed slot');
    $assert->ok($manager->shutdown_v3_scripts, 'script runtime can shut down after child cleanup');
    $last_callback->($last_ctx);
    $assert->is($bot->{metrics}->get($refused, {plugin => $last_package, reason => 'closing'}) // 0,
        1, 'shutdown refusal is counted separately from busy capacity');
    my $report = $manager->v3_failure_report($last_package);
    $assert->is(join(',', $processes->pending_count, $report->{total_successes}, $report->{total_failures},
            scalar @{$last_ctx->{replies}}, scalar @{$last_ctx->{notices}}),
        '0,1,0,1,0', 'pool and shutdown refusals emit no IRC output and record no command outcome');
    $manager->unregister_plugin($_->[0]) for @slots;
}

sub managed_http_1068 {
    my ($assert) = @_;
    require Mediabot::Plugin::HTTPResponseV3;
    require Mediabot::AI::ConversationRuntimeState;
    my $bot = T1068::Bot->new;
    $bot->{loop} = IO::Async::Loop->new;
    $bot->{irc} = bless {}, 'T1068::IRC';
    my $membership = $bot->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
    $membership->mark_connected;
    $membership->mark_joined('#v3');
    my $http = bless {requests => [], callbacks => [], cancellations => 0}, 'T1068::ManagedHTTP';
    my $manager = Mediabot::PluginManager->new(bot => $bot,
        plugin_dir => 'plugins/examples-v3/lune-http', v3_http_service => $http);
    my $name = 'lune-http-python-v3';
    my $processes = $manager->v3_runtime->script_processes;
    my $ctx = T1068::Context->new(nick => 'Tangy', channel => '#v3',
        args => ['https://example.net/ignored']);
    my $load = sub {
        $manager->load_package_v3($name, grants => ['irc.reply', @_]);
        $manager->enable($name);
        $manager->set_v3_channel_policy($name, '#v3', mode => 'on');
        return $bot->{registry}->handler_for('lune_http_demo', 'public');
    };
    my $handler = $load->();
    $handler->($ctx);
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{ $http->{requests} }, 0, 'missing HTTP grant prevents network work');
    $assert->is($ctx->{replies}[-1],
        'USNO sample 2026-12-06 | New Moon 2026-12-09 00:52 UTC | local reference (HTTPS 0, not_granted)',
        'missing HTTP grant yields the script fallback');
    $manager->unregister_plugin($name);

    $handler = $load->('http.fetch');
    $ctx->{replies} = [];
    my $response = Mediabot::Plugin::HTTPResponseV3->new(ok => 1, status => 200,
        body => '{"source":"USNO","sample_date":"2026-12-06",'
              . '"phase":"First Quarter","at_utc":"2026-12-17 05:42"}');
    my $complete = sub {
        my $callback = shift @{ $http->{callbacks} } or die "missing managed HTTP callback\n";
        $callback->($response);
    };
    $handler->($ctx);
    $assert->is($processes->pending_count, 0, 'the interpreter waits for the managed GET');
    $assert->is($http->{requests}[0]{url},
        'https://raw.githubusercontent.com/teuk/mediabot_v3/master/plugins/examples-v3/lune-http/sample.json',
        'arguments cannot select the managed destination');
    $assert->is($http->{requests}[0]{max_bytes}, 2048, 'managed body has an explicit byte cap');
    $complete->();
    drain_script_1068($bot, $processes);
    $assert->is($ctx->{replies}[0],
        'USNO sample 2026-12-06 | First Quarter 2026-12-17 05:42 UTC | HTTPS 200',
        'the normal interpreter receives the fetched data');

    $handler->($ctx);
    $manager->set_v3_channel_policy($name, '#v3', mode => 'observe');
    $manager->set_v3_channel_policy($name, '#v3', mode => 'on');
    $complete->();
    $assert->is($processes->pending_count, 0, 'a stale policy discards the fetch before script launch');
    $handler->($ctx);
    $membership->mark_left('#v3');
    $membership->mark_joined('#v3');
    $complete->();
    $assert->is($processes->pending_count, 0, 'a rejoin revokes the outstanding fetch');
    $handler->($ctx);
    $manager->disable($name);
    $manager->enable($name);
    $complete->();
    $assert->is($processes->pending_count, 0, 'disable and enable revoke the outstanding fetch');
    $assert->ok($http->{cancellations}, 'lifecycle cancellation reaches the shared HTTP service');
    $assert->is(scalar @{ $ctx->{replies} }, 1, 'stale responses add no IRC output');
    $manager->unregister_plugin($name);
}

sub script_channel_events_1068 {
    my ($assert) = @_;
    require Mediabot::Plugin::ManifestV3;
    require Mediabot::Plugin::WorkshopV3;
    my $root = tempdir(CLEANUP => 1);
    my $name = 'join-lifecycle';
    my $event = 'irc.channel.join';
    my ($bot, $manager, $loop) = Mediabot::Plugin::WorkshopV3::offline_runtime($root);
    bless $bot, 'Mediabot::Plugin::WorkshopV3::Bot';
    $bot->{workshop_replies} = [];
    $bot->{logger} = T1068::Log->new;
    $bot->{metrics} = Mediabot::Metrics->new(enabled => 1);
    my $state = $bot->{wit_runtime_state};
    $state->mark_connected;
    $state->mark_joined($_) for ('#one', '#two', '#off');

    Mediabot::Plugin::ScaffoldV3::create(
        directory => $root, name => $name, language => 'python', command => 'join_test');
    my $path = "$root/$name/plugin.json";
    open my $manifest_file, '<:raw', $path or die $!;
    my $manifest = JSON::PP::decode_json(do { local $/; <$manifest_file> });
    close $manifest_file or die $!;
    $manifest->{events} = [{ name => $event, version => 1, handler => 'on_join' }];
    my $valid = eval { Mediabot::Plugin::ManifestV3->validate($manifest); 1 };
    $assert->like($valid ? '' : $@, qr/declared events require capability 'events.subscribe'/,
        'external JOIN declarations require the subscription capability');
    push @{ $manifest->{capabilities} }, 'events.subscribe', 'irc.notice';
    for my $unsupported (['irc.nick.change', 1], [$event, 2], ['irc.channel.part', 2],
            ['irc.channel.topic', 2], ['irc.channel.kick', 2]) {
        local $manifest->{events} = [{
            name => $unsupported->[0], version => $unsupported->[1], handler => 'on_join',
        }];
        $valid = eval { Mediabot::Plugin::ManifestV3->validate($manifest); 1 };
        $assert->like($valid ? '' : $@, qr/do not support event '\Q$unsupported->[0]\E' version '$unsupported->[1]'/,
            "external event $unsupported->[0] version $unsupported->[1] is rejected");
    }
    push @{ $manifest->{events} },
        { name => 'irc.channel.part', version => 1, handler => 'on_part' },
        { name => 'irc.channel.topic', version => 1, handler => 'on_topic' },
        { name => 'irc.channel.kick', version => 1, handler => 'on_kick' };
    $manifest->{commands}{join_admin} = {
        %{ $manifest->{commands}{join_test} }, level => 'master', aliases => ['admin_join'],
    };
    write_script_1068($path, JSON::PP->new->encode($manifest));
    write_script_1068("$root/$name/lib/greeting.py", <<'PYTHON');
import json
import sys
import time

request = json.load(sys.stdin.buffer)
assert request["protocol"] == "mediabot-script-v1"
data = request["data"]
event = request["event"]
if event == "public_command":
    assert data["command"] == "join_test" and data["handler"] == "command_greet"
    text = "Commande : " + data["config"]["greeting"]
    print(json.dumps({"protocol": "mediabot-script-v1", "actions": [{"type": "reply", "text": text}]}))
    sys.exit(0)
handlers = {"irc.channel.join": "on_join", "irc.channel.part": "on_part",
            "irc.channel.topic": "on_topic", "irc.channel.kick": "on_kick"}
fields = {"version", "channel", "nick", "is_self", "handler", "activation", "config"}
if event == "irc.channel.topic":
    fields.add("topic")
if event == "irc.channel.kick":
    fields.add("kicked")
assert set(data) == fields
assert data["version"] == 1 and data["handler"] == handlers[event]
assert data["is_self"] == 0
assert data["activation"] in {"on", "observe"}
if data["nick"] == "Slow":
    time.sleep(30)
if data["nick"] == "Delayed":
    time.sleep(0.25)
text = data["channel"]
if event == "irc.channel.topic":
    topic = data["topic"]
    expected = "" if data["nick"] == "Cleared" else "Prefix OK" + "\u00e9" * 391
    assert topic == expected
    text = f"topic length={len(topic)}"
if event == "irc.channel.kick":
    text = f"kicked={data['kicked']}"
actions = [{"type": "reply", "text": text},
           {"type": "notice", "text": data["config"]["greeting"]}]
if data["nick"] == "Bad":
    actions.append({"type": "notice", "target": "#else", "text": "refuse all actions"})
if event == "irc.channel.kick" and data["nick"] == "BadAction":
    actions.append({"type": "kick", "nick": data["kicked"]})
print(json.dumps({"protocol": "mediabot-script-v1", "actions": actions}))
PYTHON
    my $entry = $manager->load_package_v3($name, grants => ['irc.reply', 'irc.notice']);
    $assert->is(scalar @{ $entry->{event_listeners} }, 0, 'ungranted external listeners stay unmounted');
    $manager->unregister_plugin($name);
    $entry = $manager->load_package_v3($name,
        grants => ['events.subscribe', 'irc.reply', 'irc.notice']);
    my $queue = $entry->{event_queue};
    my $processes = $manager->v3_runtime->script_processes;
    my $join = sub {
        my ($channel, $nick) = @_;
        $bot->observe_channel_event('join', channel => $channel, nick => $nick,
            ident => 'local-ident', host => 'offline.invalid', is_self => 0);
    };
    my $part = sub {
        my ($channel, $nick, $is_self) = @_;
        $bot->observe_channel_event('part', channel => $channel, nick => $nick,
            ident => 'local-ident', host => 'offline.invalid', message => 'private reason',
            is_self => $is_self // 0);
    };
    my $drain_queue = sub {
        Mediabot::Plugin::WorkshopV3::_wait_pending($loop, $queue, 1, 'event queue');
    };
    $manager->set_v3_channel_policy($name, '#one', mode => 'on', config => { greeting => 'Un' });
    $manager->set_v3_channel_policy($name, '#two', mode => 'on', config => { greeting => 'Deux' });
    $manager->enable($name);

    $join->('#off', 'Unconfigured');
    $join->(undef, 'Missing');
    $join->('#one', 'Other,Target');
    $assert->is($queue->pending_count, 0, 'disabled channels and malformed JOINs do not enter the queue');

    $join->('#one', 'Stale');
    $state->mark_left('#one');
    $state->mark_joined('#one');
    $drain_queue->();
    $assert->is($processes->pending_count, 0, 'a previous membership cannot launch a queued JOIN');

    $join->('#one', 'First');
    $part->('#two', 'Second');
    $assert->is($queue->pending_count, 2, 'JOIN and PART enqueue before launching an interpreter');
    $drain_queue->();
    my $refused = 'mediabot_plugin_v3_script_admission_refused_total';
    my $labels = { plugin => $name, reason => 'package_busy' };
    $assert->is($bot->{metrics}->get($refused, $labels), 1, 'JOIN and PART share the package slot');
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json($bot->{workshop_replies}),
        '[["PRIVMSG","#one","#one"],["NOTICE","First","Un"]]',
        'Mediabot fixes both output targets and supplies the channel settings');

    $join->('#two', 'Bad');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{ $bot->{workshop_replies} }, 2, 'a script-supplied target prevents partial IRC output');
    $assert->like($bot->{logger}{lines}[-1],
        qr/API v3 event 'irc\.channel\.join' failed: .*actions were refused/,
        'invalid script output is reported as an event failure');

    $join->('#one', 'Slow');
    $drain_queue->();
    $assert->is($processes->pending_count, 1, 'a JOIN can have an interpreter in flight');
    my $handler = $bot->command_registry->handler_for('join_test', 'public');
    $handler->(T1068::Context->new(nick => 'Tester', channel => '#two'));
    $assert->is($bot->{metrics}->get($refused, $labels), 2, 'commands and JOINs share the same package slot');
    $join->('#two', 'Queued');
    $manager->disable($name);
    $manager->enable($name);
    $assert->is($queue->pending_count, 0, 'disable clears pending JOINs before re-enable');
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{ $bot->{workshop_replies} }, 2, 'disable cancels the active interpreter output');

    $join->('#two', 'Recovered');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json([@{ $bot->{workshop_replies} }[2, 3]]),
        '[["PRIVMSG","#two","#two"],["NOTICE","Recovered","Deux"]]',
        'another channel can run a fresh JOIN after cancellation');
    my $report = $manager->v3_failure_report($name);
    $assert->is("$report->{total_successes},$report->{total_failures}", '2,1',
        'only completed JOIN handlers enter the failure ledger');

    $part->('#two', 'Mediabot', 1);
    $part->(undef, 'Missing');
    $part->('#off', 'Unconfigured');
    $assert->is($queue->pending_count, 0,
        'self-PART, malformed PART and inactive channels do not launch scripts');
    $part->('#two', 'Delayed');
    $drain_queue->();
    $assert->is($processes->pending_count, 1, 'a user PART can have an interpreter in flight');
    $state->mark_left('#two');
    $state->mark_joined('#two');
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{ $bot->{workshop_replies} }, 4, 'rejoining invalidates a delayed PART result');

    $part->('#two', 'Leaving');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json([@{ $bot->{workshop_replies} }[4, 5]]),
        '[["PRIVMSG","#two","#two"],["NOTICE","Leaving","Deux"]]',
        'a fresh PART supplies the scoped fields without ident, host or departure message');

    $bot->observe_channel_event('topic', channel => '#one', nick => 'Missing');
    $assert->is($queue->pending_count, 0, 'a TOPIC without its topic field is dropped');
    for my $case (['Cleared', '', 0], ['Editor', "Prefix\r\n\0OK" . ('é' x 420), 400]) {
        my ($nick, $topic, $length) = @$case;
        $bot->{workshop_replies} = [];
        $bot->observe_channel_event('topic', channel => '#one', nick => $nick, topic => $topic,
            ident => 'local-ident', host => 'offline.invalid', message => 'internal note');
        $drain_queue->();
        drain_script_1068($bot, $processes);
        $assert->is(JSON::PP::encode_json($bot->{workshop_replies}),
            qq{[["PRIVMSG","#one","topic length=$length"],["NOTICE","$nick","Un"]]},
            "$nick receives current-channel TOPIC output with only the allowed fields");
    }

    my $kick = sub {
        my ($nick, $kicked, $is_self) = @_;
        $bot->observe_channel_event('kick', channel => '#one', nick => $nick, kicked => $kicked,
            is_self => $is_self // 0, message => 'internal reason',
            ident => 'local-ident', host => 'offline.invalid');
    };
    $kick->('Oper', undef);
    $kick->('Oper', 'Relay,Other');
    $kick->('Oper', 'Relay' x 20);
    $kick->('Mediabot', 'Relay', 1);
    $kick->('Oper', 'Mediabot', 1);
    $assert->is($queue->pending_count, 0,
        'malformed KICKs and KICKs involving the bot never enter the external queue');
    $bot->{workshop_replies} = [];
    $kick->('Oper', 'Relay');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json($bot->{workshop_replies}),
        '[["PRIVMSG","#one","kicked=Relay"],["NOTICE","Oper","Un"]]',
        'KICK projects the expelled nick and routes a notice to the actor without exposing the reason');
    $kick->('BadAction', 'Relay');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{ $bot->{workshop_replies} }, 2, 'a moderation action blocks the entire response');
    $assert->like($bot->{logger}{lines}[-1],
        qr/API v3 event 'irc\.channel\.kick' failed: .*actions were refused/,
        'forbidden moderation is recorded as a KICK handler failure');

    $bot->{workshop_replies} = [];
    $manager->set_v3_channel_policy($name, '#one', mode => 'observe');
    $join->('#one', 'Observed');
    $part->('#two', 'OtherChannel');
    $manager->set_v3_channel_policy($name, '#ONE', mode => 'on');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json($bot->{workshop_replies}),
        '[["PRIVMSG","#two","#two"],["NOTICE","OtherChannel","Deux"]]',
        'observe to on drops the old JOIN and preserves the other channel slot');
    $assert->is($bot->{metrics}->get($refused, $labels), 2,
        'an event invalidated by a policy change never reaches interpreter admission');

    $bot->{workshop_replies} = [];
    $join->('#one', 'BeforeReset');
    $manager->reset_v3_channel_policy($name, '#ONE');
    $manager->set_v3_channel_policy($name, '#one', mode => 'on', config => { greeting => 'Apres' });
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{ $bot->{workshop_replies} }, 0,
        'reset then recreate does not revive pending events');

    $join->('#one', 'BeforeConfig');
    $manager->set_v3_channel_policy($name, '#one', mode => 'on', config => { greeting => 'Actuel' });
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(scalar @{ $bot->{workshop_replies} }, 0,
        'changing channel settings without changing mode discards old events');

    $bot->{workshop_replies} = [];
    $join->('#one', 'FailedWrite');
    {
        no warnings 'redefine';
        local *Mediabot::PluginManager::store_v3_runtime_state = sub { (0, 'test write failure') };
        my $saved = eval {
            $manager->set_v3_channel_policy_persistent($name, '#one', mode => 'observe');
            1;
        };
        $assert->like($saved ? '' : $@, qr/was not persisted: test write failure/,
            'a rejected persistent update reports its write failure');
    }
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json($bot->{workshop_replies}),
        '[["PRIVMSG","#one","#one"],["NOTICE","FailedWrite","Actuel"]]',
        'a rejected persistent update preserves the queued event and its settings');

    $bot->{workshop_replies} = [];
    $join->('#one', 'TwoActions');
    $drain_queue->();
    {
        no warnings 'redefine';
        my $send = Mediabot::Plugin::WorkshopV3::Bot->can('botPrivmsg');
        local *Mediabot::Plugin::WorkshopV3::Bot::botPrivmsg = sub {
            $send->(@_);
            $manager->set_v3_channel_policy($name, '#one', mode => 'on', config => { greeting => 'Nouveau' });
            return 1;
        };
        drain_script_1068($bot, $processes);
    }
    $assert->is(JSON::PP::encode_json($bot->{workshop_replies}), '[["PRIVMSG","#one","#one"]]',
        'a policy change during one action suppresses the rest of the response');

    $join->('#one', 'FreshPolicy');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json([@{ $bot->{workshop_replies} }[-2, -1]]),
        '[["PRIVMSG","#one","#one"],["NOTICE","FreshPolicy","Nouveau"]]',
        'a fresh event uses the committed policy settings');

    $bot->{workshop_replies} = [];
    $join->('#one', 'Backlog') for 1 .. $queue->max_pending;
    $assert->is($queue->pending_count, $queue->max_pending, 'the channel fills the external queue');
    my $dropped = $queue->dropped_count;
    $manager->set_v3_channel_policy($name, '#ONE', mode => 'on', config => { greeting => 'Apres' });
    $assert->is($queue->pending_count, 0,
        'the policy change immediately frees the invalidated channel slots');
    $part->('#two', 'AfterBacklog');
    $assert->is($queue->pending_count, 1, 'another channel can enqueue before the old callback runs');
    $assert->is($queue->dropped_count, $dropped, 'policy invalidation does not count as backpressure');
    $drain_queue->();
    drain_script_1068($bot, $processes);
    $assert->is(JSON::PP::encode_json($bot->{workshop_replies}),
        '[["PRIVMSG","#two","#two"],["NOTICE","AfterBacklog","Deux"]]',
        'the existing callback can dispatch work admitted into the freed queue');

    $manager->unregister_plugin($name);

    my $command = {command => 'join_test', data => {channel => '#one', nick => 'Author'},
        expect => 'accepted'};
    my $competing = {command => 'admin_join', data => $command->{data},
        caller => {role => 'master', authenticated => JSON::PP::true}, expect => 'package_busy'};
    my $fixture = "$root/mixed.test.json";
    my $scenario = {steps => [
        {
            event_batch => [
                {policy => '#one', config => {greeting => 'Un'}},
                {event => $event, data => {channel => '#one', nick => 'Reader'}},
                {start_event => JSON::PP::true},
                {%$competing, caller => {role => 'user', authenticated => JSON::PP::true},
                    expect => 'denied'},
                $competing, {drain => JSON::PP::true}, $command,
            ],
            completed => 2, package_busy => 1,
            replies => [
                ['PRIVMSG', '#one', '#one'], ['NOTICE', 'Reader', 'Un'],
                ['PRIVMSG', '#one', 'Commande : Un'],
            ],
        },
        {
            event_batch => [$command, {disconnect => JSON::PP::true}],
            completed => 1, replies => [],
        },
        {
            event_batch => [$command],
            completed => 1, replies => [['PRIVMSG', '#one', 'Commande : Un']],
        },
    ]};
    my $run = sub {
        write_script_1068($fixture, JSON::PP->new->ascii->encode($scenario));
        return Mediabot::Plugin::WorkshopV3::test_package(
            directory => $root, name => $name, fixture => $fixture,
            grants => [qw(events.subscribe irc.reply irc.notice)]);
    };
    my $mixed = eval { $run->() };
    $assert->is($mixed ? $mixed->{steps} : $@, 3,
        'workshop checks command contention, drain and recovery on the shared slot');

    $competing->{expect} = 'denied';
    my $matched = eval { $run->(); 1 };
    $assert->like($matched ? '' : $@,
        qr/Step 1\.5: command 'admin_join' expected 'denied', saw 'package_busy'/,
        'a busy interpreter cannot satisfy an access-denied expectation on the command alias');
}

return sub {
    my ($assert) = @_;

    require Mediabot::PluginManager;
    my $bot = T1068::Bot->new;
    my $manager = Mediabot::PluginManager->new(
        bot => $bot, plugin_dir => 'plugins');

    my @packages = $manager->discover_v3_packages;
    $assert->ok(grep($_->{name} eq 'hello-v3', @packages),
        'manager exposes read-only v3 discovery');
    $assert->is($manager->count, 0,
        'discovery neither registers nor activates a package');

    my $entry = $manager->load_package_v3(
        'hello-v3', grants => ['irc.reply']);
    $assert->is($entry->{metadata}{api}, 3,
        'explicit load registers API v3 metadata');
    $assert->is($manager->is_enabled('hello-v3'), 0,
        'explicit load still leaves package disabled');
    $assert->is($bot->{registry}->has_command('v3hello', 'public'), 1,
        'declared command is mounted through CommandRegistry');
    $assert->is($entry->{metadata}{effective_capabilities}[0], 'irc.reply',
        'entry records the effective capability set');
    $assert->ok(!exists($entry->{object}{bot})
            && !$entry->{metadata}{plugin_context}->can('bot'),
        'plugin object and PluginContext contain no bot reference');

    my $handler = $bot->{registry}->handler_for('v3hello', 'public');
    my $ctx = T1068::Context->new(
        nick => 'Tangy', channel => '#i/o', command => 'v3hello', args => []);
    $handler->($ctx);
    $assert->is(scalar @{ $ctx->{replies} }, 0,
        'loaded but disabled command stays silent');

    $manager->enable('hello-v3');
    $assert->is($entry->{object}{started}, 1,
        'explicit enable invokes start');
    $handler->($ctx);
    $assert->is(scalar @{ $ctx->{replies} }, 0,
        'global enable does not opt any channel into API v3 behavior');
    $manager->set_v3_channel_policy('hello-v3', '#i/o', mode => 'on');
    $handler->($ctx);
    $assert->like($ctx->{replies}[0] // '', qr/capability-scoped API v3 plugin/,
        'enabled witness replies through its granted facade');

    $manager->disable('hello-v3');
    $assert->is($entry->{object}{started}, 0,
        'disable invokes stop before leaving the plugin silent');
    $handler->($ctx);
    $assert->is(scalar @{ $ctx->{replies} }, 1,
        'disabled command remains mounted but emits nothing');

    $manager->unregister_plugin('hello-v3');
    $assert->is($bot->{registry}->has_command('v3hello', 'public'), 0,
        'unregister transactionally unmounts v3 command');

    my $no_grant = $manager->load_package_v3('hello-v3', grants => []);
    $manager->enable('hello-v3');
    $manager->set_v3_channel_policy('hello-v3', '#i/o', mode => 'on');
    my $denied = $bot->{registry}->handler_for('v3hello', 'public');
    my $ok = eval { $denied->($ctx); 1 };
    $assert->ok($ok && !$@,
        'ungranted output capability is contained by the core');
    $assert->is(scalar @{ $ctx->{replies} }, 1,
        'capability failure emits no IRC line');
    $assert->like($bot->{logger}{lines}[-1] // '',
        qr/capability 'irc\.reply' was not granted/,
        'contained capability failure remains operator-visible');
    $manager->unregister_plugin('hello-v3');

    $ok = eval {
        $manager->load_package_v3('hello-v3', grants => ['http.fetch']);
        1;
    };
    $assert->like($@ // '', qr/was not requested/,
        'operator cannot grant a capability absent from manifest');
    $assert->is($manager->count, 0,
        'failed grant validation leaves no registered plugin');
    # MB909: service scopes stay attached to their exact runtime registration.
    require JSON::PP;
    open my $probe, '-|', $^X, '-I.', '-It/lib', '-MMB909PluginFixture',
        '-MJSON::PP', '-e',
        'print JSON::PP->new->encode(MB909PluginFixture::run_contracts())'
        or die "MB909 service fixture: $!";
    my $json = do { local $/; <$probe> };
    close $probe or die "MB909 service fixture failed: $?";
    my $contracts = JSON::PP->new->decode($json);
    die "MB909 service fixture returned an invalid matrix"
        unless ref($contracts) eq 'ARRAY' && @$contracts == 13;
    for my $contract (@$contracts) {
        $assert->ok($contract->{ok}, "mb909: $contract->{case}");
    }
    {
        # MB910: partial starts own real timers/listeners and need best-effort stop.
        require JSON::PP;
        open my $probe, '-|', $^X, '-I.', '-It/lib', '-MMB910PluginFixture',
            '-MJSON::PP', '-e',
            'print JSON::PP->new->encode(MB910PluginFixture::run_contracts())'
            or die "MB910 activation fixture: $!";
        my $json = do { local $/; <$probe> };
        close $probe or die "MB910 activation fixture failed: $?";
        my $contracts = JSON::PP->new->decode($json);
        die "MB910 activation fixture returned an invalid matrix"
            unless ref($contracts) eq 'ARRAY' && @$contracts == 9;
        for my $contract (@$contracts) {
            $assert->ok($contract->{ok}, "mb910: $contract->{case}");
        }
    }
    script_commands_1068($assert);
    managed_http_1068($assert);
    script_channel_events_1068($assert);
};
