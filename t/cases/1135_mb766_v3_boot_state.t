# MB766 — exact API v3 operator posture survives a clean manager restart.

use strict;
use warnings;
use utf8;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..";
}

use File::Temp qw(tempdir);
use JSON::PP ();
use POSIX ();

{
    package T1135::Conf;
    sub new { bless { dir => $_[1] }, $_[0] }
    sub get { $_[1] eq 'plugins.DATA_DIR' ? $_[0]{dir} : undef }
}

{
    package T1135::Log;
    sub new { bless { lines => [] }, shift }
    sub log { push @{ $_[0]{lines} }, $_[2]; 1 }
}

{
    package T1135::Bot;
    sub new {
        my ($class, $dir) = @_;
        require Mediabot::CommandRegistry;
        return bless {
            conf => T1135::Conf->new($dir),
            logger => T1135::Log->new,
            registry => Mediabot::CommandRegistry->new,
        }, $class;
    }
    sub command_registry { $_[0]{registry} }
    sub registry { $_[0]{registry} }
}

{
    package T1135::Stream;
    sub write { $_[0]{output} .= $_[1] }
}

sub manager_1135 {
    my ($dir) = @_;
    require Mediabot::PluginManager;
    return Mediabot::PluginManager->new(
        bot => T1135::Bot->new($dir), plugin_dir => 'plugins');
}

return sub {
    my ($assert) = @_;
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/.api-v3-runtime-state.json";
    my %config = (
        endpoint => 'https://example.net/mb766.json',
        json_path => 'name', language => 'en',
        cache_ttl_seconds => 120, max_chars => 200, prefix => 'MB766: ',
    );

    {
        require Mediabot::Partyline::PluginAdmin;
        my $boot_dir = tempdir(CLEANUP => 1);
        my $manager = manager_1135($boot_dir);
        my $show = sub {
            my $stream = bless { output => '' }, 'T1135::Stream';
            Mediabot::Partyline::PluginAdmin::run($stream, 'bootv3', manager => $manager);
            return $stream->{output};
        };
        $assert->like($show->(), qr/not_run loaded=0 failed=0/, 'boot view before first restore');
        $manager->restore_v3_runtime_state;
        $assert->like($show->(), qr/no_ledger/, 'boot view distinguishes absent state');
        {
            no warnings 'redefine';
            local *Mediabot::PluginManager::_read_v3_runtime_state = sub {
                return (undef, 'private path to bad ledger', 0);
            };
            $manager->restore_v3_runtime_state;
        }
        $assert->like($show->(), qr/ledger_error/, 'boot view identifies a rejected ledger');
        $assert->unlike($show->(), qr/private path/, 'boot view omits raw ledger diagnostics');
        my $writer = manager_1135($boot_dir);
        $writer->load_package_v3_persistent('hello-python-v3', grants => ['irc.reply']);
        $writer->load_package_v3_persistent('short-content-v3', grants => [qw(http.fetch irc.reply storage.kv)]);
        $writer->set_v3_channel_policy_persistent('short-content-v3', '#test', mode => 'on', config => \%config);
        $writer->set_v3_enabled_persistent('short-content-v3', 1);
        {
            no warnings 'redefine';
            my $load = Mediabot::PluginManager->can('load_package_v3');
            local *Mediabot::PluginManager::load_package_v3 = sub {
                die "private loader detail" if $_[1] eq 'short-content-v3';
                return $load->(@_);
            };
            $manager->restore_v3_runtime_state;
        }
        $manager->set_v3_enabled_persistent('hello-python-v3', 1);
        my $cold = manager_1135($boot_dir);
        my $recovered = $cold->restore_v3_runtime_state;
        $assert->is(scalar @{$recovered->{loaded}}, 2, 'unrelated save keeps the failed package at boot');
        $assert->ok($cold->is_enabled('hello-python-v3'), 'unrelated change is also durable');
        my $json = JSON::PP->new->canonical;
        $assert->is($json->encode($cold->v3_runtime_state_snapshot->{packages}{'short-content-v3'}),
            $json->encode($writer->v3_runtime_state_snapshot->{packages}{'short-content-v3'}),
            'restored package retains its saved posture');

        my $retry = sub {
            my ($name, $level) = @_;
            my $stream = bless { output => '' }, 'T1135::Stream';
            Mediabot::Partyline::PluginAdmin::run($stream, "retryv3 $name",
                manager => $manager, level => sub { $level });
            return $stream->{output};
        };
        my $healthy = $manager->plugin('hello-python-v3');
        my $boot_history = $show->();
        $assert->like($retry->('short-content-v3', 1), qr/requires Owner/, 'retry requires Owner');
        $assert->like($retry->('missing-v3', 0), qr/No pending restore/, 'retry requires a pending record');
        {
            no warnings 'redefine';
            local *Mediabot::PluginManager::load_package_v3 = sub { die "still unavailable" };
            $assert->like($retry->('short-content-v3', 0), qr/retry failed/, 'failed retry can be repeated');
        }
        $assert->like($retry->('short-content-v3', 0), qr/Restored 'short-content-v3' \(enabled\)/,
            'retry restores the saved activation');
        $assert->is($json->encode($manager->v3_runtime_state_snapshot->{packages}{'short-content-v3'}),
            $json->encode($writer->v3_runtime_state_snapshot->{packages}{'short-content-v3'}),
            'hot recovery uses the same grants and channel configuration as cold boot');
        $assert->ok($healthy == $manager->plugin('hello-python-v3'), 'healthy peer keeps the same instance');
        $assert->is($show->(), $boot_history, 'targeted retry preserves historical boot results');
        $assert->like($retry->('short-content-v3', 0), qr/already registered/, 'retry cannot replace a live package');
        $manager->unregister_plugin('short-content-v3');
        $assert->like($retry->('short-content-v3', 0), qr/No pending restore/, 'successful retry consumes the record');

        my $forgetter = manager_1135($boot_dir);
        {
            no warnings 'redefine';
            local *Mediabot::PluginManager::load_package_v3 = sub { die "package unavailable" };
            $forgetter->restore_v3_runtime_state;
        }
        {
            no warnings 'redefine';
            local *Mediabot::Plugin::RuntimeStateFile::store = sub { return (0, 'disk full') };
            my $ok = eval { $forgetter->unregister_plugin_persistent('short-content-v3'); 1 };
            $assert->ok(!$ok && $@ =~ /disk full/, 'failed forget can be retried');
        }
        my $stream = bless { output => '' }, 'T1135::Stream';
        Mediabot::Partyline::PluginAdmin::run($stream, 'unload short-content-v3',
            manager => $forgetter, level => sub { 0 });
        $assert->like($stream->{output}, qr/Removed 'short-content-v3' from the next API v3 boot/,
            'owner explicitly forgets an unavailable package');
        my $after_forget = manager_1135($boot_dir)->restore_v3_runtime_state;
        $assert->is(join(',', map { $_->{package} } @{$after_forget->{loaded}}), 'hello-python-v3',
            'explicit forget preserves the other unavailable package');
        $manager->unregister_plugin('hello-python-v3');
        my $copy = $manager->last_v3_restore;
        pop @{$copy->{failed}};
        $assert->is($show->(), "Last API v3 restore: partial loaded=1 failed=1\r\n"
            . "  failed: short-content-v3\r\n  loaded: hello-python-v3\r\n",
            'boot facts survive unload and caller edits, with no raw loader error');
        $manager->restore_v3_runtime_state;
        $assert->like($show->(), qr/complete loaded=1 failed=0/, 'new restore supersedes old result');
    }

    {
        my $broken_dir = tempdir(CLEANUP => 1);
        my $ledger = "$broken_dir/.api-v3-runtime-state.json";
        my $damaged = '{"schema":1,"packages":{"short-content-v3":';
        open my $out, '>:raw', $ledger or die $!;
        print {$out} $damaged;
        close $out or die $!;

        my $manager = manager_1135($broken_dir);
        $manager->restore_v3_runtime_state;
        $assert->is($manager->last_v3_restore->{status}, 'ledger_error', 'truncated ledger rejected');
        my $active = $manager->load_package_v3('short-content-v3', grants => ['irc.reply']);
        {
            no warnings 'redefine';
            my $calls = 0;
            my $unexpected = sub { ++$calls; die "unexpected lifecycle call" };
            local *Mediabot::PluginManager::load_package_v3 = $unexpected;
            local *Mediabot::PluginManager::unregister_plugin = $unexpected;
            local *Mediabot::PluginManager::enable = $unexpected;
            local *Mediabot::PluginManager::disable = $unexpected;
            for my $action (
                sub { $manager->load_package_v3_persistent('hello-python-v3', grants => ['irc.reply']) },
                sub { $manager->set_v3_enabled_persistent('short-content-v3', 1) },
                sub { $manager->set_v3_enabled_persistent('short-content-v3', 0) },
                sub { $manager->reload_package_v3_persistent('short-content-v3') },
                sub { $manager->unregister_plugin_persistent('short-content-v3') },
            ) {
                my $ok = eval { $action->(); 1 };
                $assert->ok(!$ok && $@ =~ /repair it and restore/, 'known ledger failure reported before mutation');
            }
            $assert->is($calls, 0, 'blocked requests invoke no package lifecycle operation');
        }
        $assert->ok($manager->plugin('short-content-v3') == $active, 'original instance remains registered');
        my $recover = sub {
            my ($level) = @_;
            my $stream = bless { output => '' }, 'T1135::Stream';
            Mediabot::Partyline::PluginAdmin::run($stream, 'recoverv3',
                manager => $manager, level => sub { $level });
            return $stream->{output};
        };
        $assert->like($recover->(1), qr/requires Owner/, 'repair requires Owner');
        $assert->like($recover->(0), qr/unreadable or invalid/, 'invalid repair stays locked');
        open my $in, '<:raw', $ledger or die $!;
        my $after = do { local $/; <$in> };
        close $in;
        $assert->is($after, $damaged, 'failed save leaves the damaged document byte-for-byte intact');

        unlink $ledger or die $!;
        $assert->like($recover->(0), qr/ledger is missing/, 'missing repair stays locked');
        my $saved = { enabled => JSON::PP::false, grants => ['irc.reply'], policies => {} };
        my $records = { 'hello-python-v3' => $saved, 'short-content-v3' => { %$saved, enabled => JSON::PP::true } };
        open $out, '>:raw', $ledger or die $!;
        print {$out} JSON::PP->new->encode({schema => 1, packages => $records});
        close $out or die $!;
        $assert->like($recover->(0), qr/short-content-v3.*already registered/, 'collision reported before loading');
        $assert->ok(!$manager->is_registered('hello-python-v3'), 'earlier package was not partially installed');
        $assert->ok($manager->plugin('short-content-v3') == $active, 'collision leaves running instance intact');
        my ($premature) = $manager->store_v3_runtime_state;
        $assert->ok(!$premature, 'refused repair keeps writes blocked');

        $records->{'short-content-v3'} = $saved;
        open $out, '>:raw', $ledger or die $!;
        print {$out} JSON::PP->new->encode({schema => 1, packages => $records});
        close $out or die $!;
        {
            local $active->{metadata}{job_cleanup_pending} = 1;
            $assert->like($recover->(0), qr/already registered/, 'pending teardown cannot be retained');
        }
        $assert->like($recover->(0), qr/accepted: loaded=1 failed=0 retained=1/, 'only absent package is loaded');
        $assert->is(join(',', @{$manager->last_v3_restore->{retained}}), 'short-content-v3',
            'report names the retained live instance');
        $assert->ok($manager->plugin('short-content-v3') == $active, 'matching package retains its original instance');
        $assert->like($recover->(0), qr/No rejected boot ledger/, 'duplicate recovery is refused');
        $manager->set_v3_enabled_persistent('hello-python-v3', 1);
        my $cold = manager_1135($broken_dir);
        $cold->restore_v3_runtime_state;
        $assert->ok($cold->is_enabled('hello-python-v3'), 'persistence resumes after recovery');
    }

    my $first = manager_1135($dir);
    $first->load_package_v3_persistent('short-content-v3', grants => [
        qw(http.fetch irc.reply storage.kv)
    ]);
    $first->set_v3_channel_policy_persistent(
        'short-content-v3', '#test', mode => 'on', config => \%config);
    $first->set_v3_enabled_persistent('short-content-v3', 1);

    $assert->ok(-f $path && !-l $path,
        'core-owned runtime ledger is a regular file');
    $assert->is((stat($path))[2] & 07777, 0600,
        'runtime ledger is private');
    open my $fh, '<:raw', $path or die "$path: $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    my $document = JSON::PP->new->decode($raw);
    $assert->is($document->{schema}, 1,
        'runtime ledger carries an explicit schema');
    $assert->ok(!exists($document->{packages}{'short-content-v3'}{package_dir}),
        'runtime ledger contains no package path');
    $assert->is(
        join(',', @{ $document->{packages}{'short-content-v3'}{grants} }),
        'http.fetch,irc.reply,storage.kv',
        'exact capability grants are persisted');

    my $second = manager_1135($dir);
    my $report = $second->restore_v3_runtime_state;
    $assert->is(scalar @{ $report->{loaded} }, 1,
        'one persisted package restores');
    $assert->is(scalar @{ $report->{errors} }, 0,
        'valid restore reports no error');
    $assert->ok($second->is_enabled('short-content-v3'),
        'enabled lifecycle survives restart');
    my $policy = $second->v3_channel_policy('short-content-v3', '#test');
    $assert->is($policy->{mode}, 'on',
        'authoritative channel policy survives restart');
    $assert->is($policy->{config}{endpoint}, $config{endpoint},
        'typed policy configuration survives restart');

    # Stop in the actual detach/attach gap, bypassing normal Perl cleanup.
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    unless ($pid) {
        no warnings 'redefine';
        local *Mediabot::PluginManager::load_package_v3 = sub {
            POSIX::_exit($second->is_registered('short-content-v3') ? 72 : 73);
        };
        eval { $second->reload_package_v3_persistent('short-content-v3') };
        POSIX::_exit(74);
    }
    waitpid($pid, 0) == $pid or die "waitpid: $!";
    $assert->is($?, 73 << 8, 'reload interrupted with the old instance detached');
    my $after_crash = manager_1135($dir);
    my $boot = $after_crash->restore_v3_runtime_state;
    $assert->ok(!@{$boot->{errors}} && $after_crash->is_enabled('short-content-v3'),
        'cold start recovers the enabled package after interrupted replacement');
    my $json = JSON::PP->new->canonical;
    $assert->is($json->encode($after_crash->v3_runtime_state_snapshot),
        $json->encode($document), 'cold start recovers the exact grants and channel policies');

    for my $explicit_disable (0, 1) {
        {
            no warnings 'redefine';
            local *Mediabot::PluginManager::_unmount_entry_commands = sub { die "alias conflict\n" };
            my $ok = eval { $second->reload_package_v3_persistent('short-content-v3'); 1 };
            $assert->ok(!$ok && $@ =~ /alias conflict/, 'reload reports interrupted removal');
        }
        $assert->ok(!$second->is_enabled('short-content-v3'), 'pending instance stays disabled');
        my $doctor = $second->v3_diagnostic_report('short-content-v3');
        $assert->is($doctor->{cleanup}{retry}, 'reload', 'doctor remembers the requested operation');
        {
            no warnings 'redefine';
            local *Mediabot::PluginManager::store_v3_runtime_state = sub { return (0, 'disk full') };
            my $ok = eval { $second->set_v3_enabled_persistent('short-content-v3', 0); 1 };
            $assert->ok(!$ok && $@ =~ /disk full/, 'rejected disable reports the write failure');
        }
        $second->set_v3_enabled_persistent('short-content-v3', 0) if $explicit_disable;
        $second->load_package_v3_persistent('hello-python-v3', grants => ['irc.reply']);
        my $during = manager_1135($dir);
        my $reboot = $during->restore_v3_runtime_state;
        $assert->is(scalar @{$reboot->{loaded}}, 2, 'independent package and pending package both restore');
        $assert->is($during->is_enabled('short-content-v3') ? 1 : 0, $explicit_disable ? 0 : 1,
            'another package save preserves the last accepted activation before retry');
        $assert->ok(!$second->is_enabled('short-content-v3'), 'pending live instance stays inactive');
        $second->unregister_plugin_persistent('hello-python-v3');
        $second->reload_package_v3_persistent('short-content-v3');
        my $cold = manager_1135($dir);
        my $result = $cold->restore_v3_runtime_state;
        $assert->is(scalar @{$result->{loaded}}, 1, 'retried reload persists the replacement');
        $assert->is($cold->is_enabled('short-content-v3') ? 1 : 0, $explicit_disable ? 0 : 1,
            'restart respects original activation and any later explicit disable');
        $assert->is($cold->v3_channel_policy('short-content-v3', '#test')->{config}{endpoint},
            $config{endpoint}, 'retried reload preserves channel configuration');
    }

    {
        my $failure_dir = tempdir(CLEANUP => 1);
        my $manager = manager_1135($failure_dir);
        $manager->load_package_v3_persistent('short-content-v3', grants => [qw(irc.reply)]);
        {
            no warnings 'redefine';
            local *Mediabot::PluginManager::load_package_v3 = sub { die "replacement rejected\n" };
            my $ok = eval { $manager->reload_package_v3_persistent('short-content-v3'); 1 };
            $assert->ok(!$ok && $@ =~ /replacement rejected/, 'completed load failure reaches operator');
        }
        my $restart = manager_1135($failure_dir)->restore_v3_runtime_state;
        $assert->ok(!@{$restart->{loaded}} && !@{$restart->{errors}},
            'a completed failed replacement leaves the package unloaded at boot');
    }

    $second->unregister_plugin_persistent('short-content-v3');
    my $third = manager_1135($dir);
    my $empty = $third->restore_v3_runtime_state;
    $assert->is(scalar @{ $empty->{loaded} }, 0,
        'persistent unload removes the next-boot package');
    $assert->is($third->count, 0,
        'persistent unload leaves a cold manager empty');

    {
        my $data_dir = tempdir(CLEANUP => 1);
        my $name = 'short-content-v3';
        my $writer = manager_1135($data_dir);
        $writer->load_package_v3_persistent($name, grants => [qw(irc.reply http.fetch storage.kv)]);
        $writer->set_v3_channel_policy_persistent($name, '#active',
            mode => 'on', config => \%config);
        my $parked = $writer->set_v3_channel_policy_persistent($name, '#inactive', mode => 'off');
        $writer->set_v3_enabled_persistent($name, 1);
        $assert->ok(!exists($parked->{config}{endpoint}),
            'an explicit off policy can be saved before its required endpoint is configured');

        my $reader = manager_1135($data_dir);
        my $restored = $reader->restore_v3_runtime_state;
        $assert->ok(!@{$restored->{errors}} && $reader->is_enabled($name),
            'an unconfigured off channel does not prevent the package restoring enabled');
        my $json = JSON::PP->new->canonical;
        $assert->is($json->encode($reader->v3_runtime_state_snapshot),
            $json->encode($writer->v3_runtime_state_snapshot),
            'restart keeps both the active channel and the explicit off channel with their exact settings');
    }

    # MB912: real disk and cold restores must retain Unicode config/channel keys.
    for my $vector (
        ['ascii', '#test', 'ASCII prefix', 'on'],
        ['latin1', '#caf'.chr(0xe9), 'café', 'observe'],
        ['bmp', '#東京', '東京', 'on'],
        ['supplementary', '#test', '🦉 café 東京', 'off'],
        ['combining', '#test', "Cafe\x{301} 🪄", 'on'],
    ) {
        my ($label, $channel, $text, $mode) = @$vector;
        my $data_dir = tempdir(CLEANUP => 1);
        my $state_path = "$data_dir/.api-v3-runtime-state.json";
        my $writer = manager_1135($data_dir);
        my (@warnings, $reader, $raw, $decoded, $report, $error);
        {
            local $SIG{__WARN__} = sub { push @warnings, @_ };
            eval {
                $writer->load_package_v3_persistent('short-content-v3', grants => [
                    qw(http.fetch irc.reply storage.kv)
                ]);
                $writer->set_v3_channel_policy_persistent('short-content-v3',
                    $channel, mode => $mode, config => { %config, prefix => $text });
                $writer->set_v3_enabled_persistent('short-content-v3', 1);
                open my $stored, '<:raw', $state_path or die "$state_path: $!";
                $raw = do { local $/; <$stored> };
                close $stored or die "$state_path: $!";
                $decoded = JSON::PP->new->utf8->decode($raw);
                $reader = manager_1135($data_dir);
                $report = $reader->restore_v3_runtime_state;
                1;
            } or $error = $@ || 'roundtrip failed';
        }
        my $restored = $reader && $reader->v3_channel_policy('short-content-v3', $channel);
        my $wire_policy = $decoded && $decoded->{packages}{'short-content-v3'}{policies}{$channel};
        my $same = !$error && !@warnings && $restored && $wire_policy
            && $restored->{channel} eq $channel && $restored->{mode} eq $mode
            && $restored->{config}{prefix} eq $text && $wire_policy->{config}{prefix} eq $text
            && $reader->is_enabled('short-content-v3') && @{$report->{loaded}} == 1
            && !@{$report->{errors}} && ((stat($state_path))[2] & 07777) == 0600;
        if ($label eq 'ascii' && defined $raw) {
            $same &&= $raw eq JSON::PP->new->canonical->encode($writer->v3_runtime_state_snapshot);
        }
        $assert->ok($same, "mb912: $label survives persistent policy, enable and a cold restore without warnings");
        $writer->unregister_plugin('short-content-v3');
        $reader->unregister_plugin('short-content-v3') if $reader;
    }

    {
        my $data_dir = tempdir(CLEANUP => 1);
        my $writer = manager_1135($data_dir);
        $writer->load_package_v3('short-content-v3', grants => []);
        $writer->set_v3_channel_policy('short-content-v3', '#test', mode => 'on',
            config => { %config, prefix => '🦉 東京' });
        my ($stored, $why) = $writer->store_v3_runtime_state;
        die $why unless $stored;
        my $state_path = "$data_dir/.api-v3-runtime-state.json";
        open my $fh, '<:raw', $state_path or die "$state_path: $!";
        my $before = do { local $/; <$fh> }; close $fh;
        {
            local $Mediabot::PluginManager::V3_RUNTIME_STATE_MAX_BYTES = length($before);
            ($stored, $why) = $writer->store_v3_runtime_state;
            $assert->ok($stored, 'mb912: serialized state is accepted at its exact byte limit');
        }
        $writer->set_v3_channel_policy('short-content-v3', '#test', mode => 'on',
            config => { %config, prefix => '🦊 東京' });
        {
            local $Mediabot::PluginManager::V3_RUNTIME_STATE_MAX_BYTES = length($before) - 1;
            ($stored, $why) = $writer->store_v3_runtime_state;
        }
        open $fh, '<:raw', $state_path or die "$state_path: $!";
        my $after = do { local $/; <$fh> }; close $fh;
        $assert->ok(!$stored && $why =~ /byte limit/ && $after eq $before
                && !-e "$state_path.tmp.$$",
            'mb912: one byte over the limit refuses before changing the saved state');
        $writer->unregister_plugin('short-content-v3');
    }

    {
        # The reader is unchanged: keep previously emitted Latin-1 state readable.
        my $data_dir = tempdir(CLEANUP => 1);
        my $writer = manager_1135($data_dir);
        $writer->load_package_v3('short-content-v3', grants => []);
        $writer->set_v3_channel_policy('short-content-v3', '#test', mode => 'on',
            config => { %config, prefix => 'café' });
        my $legacy = JSON::PP->new->canonical->encode($writer->v3_runtime_state_snapshot);
        utf8::downgrade($legacy, 1) or die 'Latin-1 witness must fit in bytes';
        open my $fh, '>:raw', "$data_dir/.api-v3-runtime-state.json" or die $!;
        print {$fh} $legacy; close $fh or die $!;
        my $reader = manager_1135($data_dir);
        my $report = $reader->restore_v3_runtime_state;
        my $policy = $reader->v3_channel_policy('short-content-v3', '#test');
        $assert->ok(!@{$report->{errors}} && @{$report->{loaded}} == 1
                && $policy && $policy->{config}{prefix} eq 'café',
            'mb912: historical Latin-1 state still restores through the existing reader');
        $writer->unregister_plugin('short-content-v3');
        $reader->unregister_plugin('short-content-v3');
    }
    # MB1215: actual file component, without a manager, bot or plugin runtime.
    {
        require Mediabot::Plugin::RuntimeStateFile;
        my $dir = tempdir(CLEANUP => 1);
        my $path = "$dir/state.json";
        my $document = {schema=>1, packages=>{}, label=>"café 漢"};
        my @calls;
        my $resolver = sub {push @calls, {@_}; return ($path, undef)};
        my %args = (max_bytes=>4096, path=>$resolver,
            validate=>sub {return (1, undef)});
        my ($ok,$error) = Mediabot::Plugin::RuntimeStateFile::store($document,%args);
        $assert->ok($ok && !defined $error,'mb1215: standalone component stores Unicode state');
        $assert->is((stat($path))[2] & 0777,0600,'mb1215: state file remains private');
        open my $fh,'<:raw',$path or die $!;my $raw=do {local $/;<$fh>};close $fh;
        $assert->is($raw,JSON::PP->new->canonical->ascii->encode($document),'mb1215: canonical ASCII JSON bytes unchanged');
        my ($read,$why,$missing)=Mediabot::Plugin::RuntimeStateFile::read(%args);
        $assert->ok($read && $read->{label} eq $document->{label} && !defined($why) && !$missing,'mb1215: standalone roundtrip retains Unicode');
        $assert->ok(@calls==2 && $calls[0]{create}==1 && !keys(%{$calls[1]}),'mb1215: path resolution retains write/read intent');
        @calls=();
        ($ok,$error)=Mediabot::Plugin::RuntimeStateFile::store({bad=>sub {}},%args);
        $assert->ok(!$ok && $error eq 'API v3 state is not JSON-serializable' && !@calls,'mb1215: encoding failure precedes path creation');
        ($ok,$error)=Mediabot::Plugin::RuntimeStateFile::store($document,%args,max_bytes=>length($raw)-1);
        $assert->ok(!$ok && $error eq 'API v3 state exceeds the byte limit' && !@calls,'mb1215: size refusal precedes path creation');
        ($ok,$error)=Mediabot::Plugin::RuntimeStateFile::store($document,%args,max_bytes=>length($raw));
        $assert->ok($ok,'mb1215: exact byte limit accepted');
        ($read,$why,$missing)=Mediabot::Plugin::RuntimeStateFile::read(%args,validate=>sub {(0,'fixture rejected')});
        $assert->ok(!defined($read) && $why eq 'invalid API v3 state: fixture rejected' && !$missing,'mb1215: manager validation remains authoritative');
        ($read,$why,$missing)=Mediabot::Plugin::RuntimeStateFile::read(%args,path=>sub {(undef,'path denied')});
        $assert->ok(!defined($read) && $why eq 'path denied' && !$missing,'mb1215: path error is not absence');
        ($read,$why,$missing)=Mediabot::Plugin::RuntimeStateFile::read(%args,path=>sub {(undef,undef)});
        $assert->ok(!defined($read) && !defined($why) && $missing,'mb1215: absent path retains missing result');
        my $temporary="$path.tmp.$$";
        open $fh,'>',$temporary or die $!;print {$fh} 'reserved';close $fh;
        ($ok,$error)=Mediabot::Plugin::RuntimeStateFile::store($document,%args);
        $assert->ok(!$ok && $error =~ /^cannot write API v3 state:/ && -f $temporary,'mb1215: exclusive temporary-file collision is preserved');
        unlink $temporary;
        my $link="$dir/link";symlink $path,$link or die $!;
        ($ok,$error)=Mediabot::Plugin::RuntimeStateFile::store($document,%args,path=>sub {($link,undef)});
        $assert->ok(!$ok && $error eq 'API v3 state path is a symlink','mb1215: writer refuses symlink');
        ($read,$why,$missing)=Mediabot::Plugin::RuntimeStateFile::read(%args,path=>sub {($link,undef)});
        $assert->ok(!defined($read) && $why eq 'API v3 state path is not a regular file' && !$missing,'mb1215: reader refuses symlink');
        mkdir "$dir/destination" or die $!;
        ($ok,$error)=Mediabot::Plugin::RuntimeStateFile::store($document,%args,path=>sub {("$dir/destination",undef)});
        $assert->ok(!$ok && $error =~ /^cannot publish API v3 state:/ && !-e "$dir/destination.tmp.$$",'mb1215: publication failure removes only owned temporary file');
        open $fh,'<:raw',$path or die $!;my $after=do {local $/;<$fh>};close $fh;
        $assert->is($after,$raw,'mb1215: refused writes preserve the existing document');
    }

};
