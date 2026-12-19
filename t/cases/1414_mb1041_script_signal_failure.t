use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use POSIX ();
use Mediabot::ScriptRunner;
use Mediabot::ScriptActionRunner;

{
    package MB1041::IRC;
    sub send_message { push @{$_[0]{messages}}, [@_[1..$#_]]; 1 }
    package MB1041::Log;
    sub log { push @{$_[0]{entries}}, [@_[1..$#_]]; 1 }
}
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };
my $dir = tempdir(CLEANUP => 1);
my $json = q{{"protocol":"mediabot-script-v1","ok":true,"actions":[{"type":"reply","text":"fixture reply"},{"type":"log","text":"fixture log"},{"type":"store","data":{"fixture":1}}]}};
sub script_1414 {
    my ($name, $ending, $close, $invalid) = @_;
    open my $fh, '>', "$dir/$name.pl" or die $!;
    print {$fh} "use strict; use warnings; use IO::Handle;\n";
    print {$fh} 'my $input = do { local $/; <STDIN> }; STDOUT->autoflush(1);' . "\n";
    print {$fh} 'print q{' . ($invalid ? 'not json' : $json) . '};' . "\n";
    print {$fh} 'print STDERR "fixture stderr\\n";' . "\n";
    print {$fh} "close STDOUT; close STDERR;\n" if $close;
    print {$fh} "$ending\n";
    close $fh or die $!;
}
my $runner = Mediabot::ScriptRunner->new(script_dir => $dir, timeout => 1);
my $context = {event => 'public_command', channel => '#test', target => '#test',
    nick => 'Observer', command => 'fixture', args => []};
sub run_1414 { $runner->run_script($_[0], 'public_command', %$context) }
sub status_1414 {
    my ($r) = @_;
    return [$r->{ok} ? 1 : 0, $r->{timeout} ? 1 : 0, $r->{exit_code}, $r->{signal}];
}
sub apply_1414 {
    my ($r) = @_;
    my $irc = bless {messages => []}, 'MB1041::IRC';
    my $log = bless {entries => []}, 'MB1041::Log';
    my $applier = Mediabot::ScriptActionRunner->new(bot => {irc => $irc, logger => $log});
    my $dry = $applier->apply_actions_dry($r, $context);
    my $stores = 0;
    my $applied = $applier->apply_actions($r, $context,
        apply => 1, allow_irc => 1, allow_store => 1,
        store_sink => sub { $stores++; return (1, undef) });
    return [$dry->{ok} ? 1 : 0, scalar(@{$dry->{planned}}),
        $applied->{ok} ? 1 : 0, scalar(@{$applied->{applied}}),
        scalar(@{$irc->{messages}}), scalar(@{$log->{entries}}), $stores];
}
for my $case (['TERM', POSIX::SIGTERM(), 0], ['INT', POSIX::SIGINT(), 1], ['KILL', POSIX::SIGKILL(), 0]) {
    my ($name, $number, $close) = @$case;
    # A real child flushes valid JSON, then terminates itself. No status mock,
    # parent signal, shell invocation or external service is involved.
    script_1414(lc($name), '$SIG{' . $name . '} = "DEFAULT"; kill "' . $name . '", $$; exit 99;', $close, 0);
    my $r = run_1414(lc($name) . '.pl');
    is_deeply(status_1414($r), [0,0,undef,$number],
        "$name termination is failure with its real signal and no fictitious exit code zero");
    is_deeply([$r->{response}{ok} ? 1 : 0, scalar(@{$r->{response}{actions}}), $r->{stdout}, $r->{stderr}],
        [1,3,$json,"fixture stderr\n"],
        "$name preserves the parsed response and captured streams for diagnostics");
    is_deeply(apply_1414($r), [0,0,0,0,0,0,0],
        "$name cannot plan or apply reply, log or storage actions through the real action runner");
    is($r->{error}, "script terminated by signal $number", "$name has a bounded numeric process-failure diagnostic");
}
script_1414('healthy', 'exit 0;', 0, 0);
my $healthy = run_1414('healthy.pl');
is_deeply([status_1414($healthy), apply_1414($healthy)], [[1,0,0,0],[1,3,1,3,1,1,1]],
    'normal exit zero still admits and applies the same valid reply, log and storage actions');
script_1414('nonzero', 'exit 42;', 0, 0);
my $nonzero = run_1414('nonzero.pl');
is_deeply([status_1414($nonzero), apply_1414($nonzero)], [[0,0,42,0],[0,0,0,0,0,0,0]],
    'ordinary nonzero exit remains distinct from a signal and cannot apply its valid JSON actions');
script_1414('invalid', 'exit 0;', 0, 1);
my $invalid = run_1414('invalid.pl');
is_deeply([status_1414($invalid), $invalid->{response}{ok} ? 1 : 0, apply_1414($invalid)],
    [[0,0,0,0],0,[0,0,0,0,0,0,0]],
    'clean process exit still cannot turn an invalid protocol response into success');
script_1414('slow', 'sleep 3; exit 0;', 0, 0);
my $slow = run_1414('slow.pl');
is_deeply(status_1414($slow), [0,1,undef,undef], 'runner-enforced timeout keeps its existing distinct result fields');
is_deeply(apply_1414($slow), [0,0,0,0,0,0,0], 'a valid JSON prefix before timeout still cannot apply any action');
# A real V2 sidecar shares command/event storage and the native process
# budget with V3. Its valid output is actionable only after a clean exit.
{
    package MB1838::Bot;
    sub getLoop { $_[0]{loop} }
    sub registry { $_[0]{registry} }
    sub events { $_[0]{bus} }
    sub script_runner { $_[0]{runner} }
    sub script_action_runner { $_[0]{actions} }
    package MB1838::Config;
    sub get { $_[1] eq 'plugins.DATA_DIR' ? $_[0]{dir} : undef }
    package MB1838::Ctx;
    sub nick { 'Observer' }
    sub channel { '#test' }
    sub args { [] }
    sub message { {} }
}
{
    require Mediabot::PluginManager;
    require Mediabot::CommandRegistry;
    require Mediabot::EventBus;
    require Mediabot::AI::ConversationRuntimeState;
    require IO::Async::Loop;
    require IO::Async::Stream;
    require Socket;
    require MB1787RSSLatency;
    my $loop = IO::Async::Loop->really_new;
    socketpair(my $client,my $server,Socket::AF_UNIX(),Socket::SOCK_STREAM(),0) or die $!;
    my $irc = MB1787RSSLatency::Transport->new(handle=>$client,nick=>'fixture');
    my @wire;
    my $peer = IO::Async::Stream->new(handle=>$server,on_read=>sub {
        my (undef,$buf) = @_;
        push @wire,$1 while $$buf =~ s/^(.*?)\r\n//;
        return 0;
    });
    $loop->add($_) for ($irc,$peer);
    my $state = Mediabot::AI::ConversationRuntimeState->new;
    $state->mark_connected;
    $state->mark_joined('#test');
    my $bot = bless {loop=>$loop, irc=>$irc, runner=>$runner, wit_runtime_state=>$state,
        conf=>bless({dir=>"$dir/data"},'MB1838::Config'), logger=>bless({},'MB1041::Log'),
        bus=>Mediabot::EventBus->new, registry=>Mediabot::CommandRegistry->new}, 'MB1838::Bot';
    $bot->{actions} = Mediabot::ScriptActionRunner->new(bot=>$bot);
    my $pm = Mediabot::PluginManager->new(bot=>$bot,plugin_dir=>$dir);
    my $pool = $pm->v3_runtime->script_processes;
    my $pump = sub {
        my ($ready) = @_;
        my $end = MB1787RSSLatency::now()+4;
        $loop->loop_once(0.01) while !$ready->() && MB1787RSSLatency::now() < $end;
        die "sidecar fixture did not settle" unless $ready->();
    };
    my $drain = sub { $pump->(sub { !$pool->pending_count && !keys %{$pm->{sidecars}} }) };
    open my $manifest,'>',"$dir/watch.pl.manifest.json" or die $!;
    print $manifest '{"api":2,"name":"watch","version":"1.0","commands":{"watch":{"level":0,"help":"Observe"}},"events":["channel_join_observed"]}';
    close $manifest;
    open my $script,'>',"$dir/watch.pl" or die $!;
    print $script <<'SCRIPT';
use JSON::PP;
my $in = decode_json(do { local $/; <STDIN> });
my $history = ($in->{data}{storage}{history} // '') . $in->{event} . ',';
select undef,undef,undef,0.25;
print encode_json({protocol=>'mediabot-script-v1', ok=>JSON::PP::true,
    actions=>[{type=>'store',data=>{history=>$history}}]});
SCRIPT
    close $script;
    my $entry = $pm->load_script_v2('watch.pl');
    my $ctx = bless {},'MB1838::Ctx';
    my $command = $bot->registry->handler_for('watch','public');
    my $event = sub { $bot->events->emit('channel_join_observed',{nick=>'Observer',channel=>'#test'}) };
    my $history = sub { ($pm->_read_plugin_data('watch') || {})->{history} // '' };
    my $started = MB1787RSSLatency::now();
    $peer->write("PING :mb1838\r\n");
    $command->($ctx);
    $event->();
    is($pool->pending_count,1,'event waits behind active command');
    $pump->(sub { @wire });
    is(shift @wire,'PONG mb1838','real IRC heartbeat progresses');
    note sprintf('MB1838 PONG %.2f ms', 1000*(MB1787RSSLatency::now()-$started));
    is($history->(),'','PONG precedes first store');
    is($pool->pending_count,1,'script still active during PONG');
    $drain->();
    is($history->(),'public_command,channel_join_observed,','queued event reads committed command storage');
    $pm->clear_plugin_data('watch');
    $command->($ctx);
    $state->mark_left('#test');
    $state->mark_joined('#test');
    $drain->();
    is($history->(),'','rejoin discards stale actions');
    {
        no warnings 'redefine';
        my $allowed = 1;
        local *Mediabot::PluginManager::_plugin_command_authorized = sub {
            return $allowed ? (1) : (0, 'revoked');
        };
        $command->($ctx);
        is($pool->pending_count,1,'authorized command starts');
        $allowed = 0;
        $drain->();
        is($history->(),'','revocation blocks apply even with a nonempty denial reason');
    }
    {
        my @owners = map { {} } 1..4;
        for my $owner (@owners) {
            is($pool->start($owner, $runner->run_dry('watch.pl','public_command'), sub {}),
                'accepted','reserve one shared process slot');
        }
        $event->();
        is($pool->pending_count,4,'sidecar respects shared admission cap');
        ok(!exists $pm->{sidecars}{watch},'refusal retires the queue without a synchronous fallback');
        $pool->cancel($_) for @owners;
        $drain->();
        is($history->(),'','no action after refusal');
    }
    $event->() for 1..10;
    is(scalar @{$pm->{sidecars}{watch}{turns}},8,'bounded FIFO includes active turn');
    $pm->disable('watch');
    $pm->enable('watch');
    $drain->();
    is($history->(),'','disable and re-enable cancel pending and active events');
    $event->();
    $pm->clear_plugin_data('watch');
    $drain->();
    is($history->(),'','clear cannot be undone by stale storage');
    $event->();
    $entry = $pm->load_script_v2('watch.pl',replace=>1);
    $drain->();
    is($history->(),'','reload retires old actions');
    for my $bad (qw(nonzero invalid slow term)) {
        local $entry->{metadata}{script_path} = "$bad.pl";
        $event->();
        $drain->();
        ok(!$pm->_read_plugin_data('watch'),"$bad cannot commit output");
    }
    $event->();
    ok($pm->shutdown_v3_scripts && !$pool->pending_count,'shutdown reaps active sidecars');
    is($history->(),'','shutdown suppresses callbacks');
    $loop->remove($_) for ($peer,$irc);
}
is_deeply(\@warnings, [], 'native signal, normal exit, protocol failure and timeout paths are warning-free');
done_testing;
