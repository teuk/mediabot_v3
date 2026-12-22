# MB960: run the real updater with real Git URL rewrites, entirely offline.
use strict;
use warnings;
use utf8;
use Test::More;
use File::Path qw(make_path remove_tree);
use Fcntl qw(LOCK_EX LOCK_NB);
use File::Temp qw(tempdir);
use Cwd qw(abs_path);
use JSON::PP ();

sub slurp_1336 {
    open my $fh, '<:raw', $_[0] or die "$_[0]: $!";
    local $/;
    return <$fh>;
}
sub write_1336 {
    my ($path, $content, $mode) = @_;
    open my $fh, '>:raw', $path or die "$path: $!";
    print {$fh} $content;
    close $fh or die "$path: $!";
    chmod $mode, $path or die "chmod $path: $!";
}
sub run_1336 {
    my ($cwd, @command) = @_;
    my $log = "$cwd.command.log";
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        chdir $cwd or die "chdir $cwd: $!";
        open STDOUT, '>:raw', $log or die "$log: $!";
        open STDERR, '>&', STDOUT or die "dup stderr: $!";
        exec { $command[0] } @command or die "exec: $!";
    }
    waitpid($pid, 0);
    my $rc = $?;
    my $output = slurp_1336($log);
    unlink $log;
    return ($rc, $output);
}
sub must_1336 {
    my ($cwd, @command) = @_;
    my ($rc, $output) = run_1336($cwd, @command);
    die "fixture command failed ($rc): @command\n$output" if $rc;
    $output =~ s/\r?\n\z//;
    return $output;
}
sub commit_1336 {
    my ($repo, $version) = @_;
    write_1336("$repo/VERSION", "$version\n", 0644);
    must_1336($repo, 'git', 'add', '.');
    must_1336($repo, 'git', '-c', 'commit.gpgsign=false', 'commit', '-qm', $version);
    return must_1336($repo, 'git', 'rev-parse', 'HEAD');
}

my $deploy = slurp_1336('install/deploy_update.sh');
my $tmp = tempdir('mb960-XXXXXX', TMPDIR => 1, CLEANUP => 1);
$tmp = abs_path($tmp);
local %ENV = %ENV;
delete @ENV{grep { /\AGIT_/ || /\AMEDIABOT_UPDATE_/ } keys %ENV};
$ENV{GIT_CONFIG_NOSYSTEM} = 1;
$ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
$ENV{GIT_TERMINAL_PROMPT} = 0;
# Even a broken rewrite cannot open the network during this regression.
$ENV{GIT_ALLOW_PROTOCOL} = 'file';
$ENV{LC_ALL} = 'C';

my $source = "$tmp/canonical repository";
make_path("$source/install", "$source/Mediabot/Version");
write_1336("$source/install/deploy_update.sh", $deploy, 0755);
write_1336("$source/install/release_retention.py", slurp_1336('install/release_retention.py'), 0644);
write_1336("$source/Mediabot/Version/Format.pm", slurp_1336('Mediabot/Version/Format.pm'), 0644);
# Config is a fixture; Git, clone, validation, rotation and status are real.
write_1336("$source/Mediabot/Conf.pm", <<'CONF', 0644);
package Mediabot::Conf;
sub new { bless {}, shift }
sub get { undef }
1;
CONF
write_1336("$source/mediabot.pl", "use strict; use warnings; 1;\n", 0644);
must_1336($source, 'git', 'init', '-q', '--initial-branch=master');
must_1336($source, 'git', 'config', 'user.name', 'MB960 Fixture');
must_1336($source, 'git', 'config', 'user.email', 'mb960@example.invalid');
my $old = commit_1336($source, '3.6dev-mb960-old');
my $canonical = "file://$source";

for my $case (
    ['file', $canonical],
    ['https', 'https://example.invalid/team/mediabot_v3'],
    ['ssh', 'git@example.invalid:team/mediabot_v3.git'],
) {
    my ($name, $configured) = @$case;
    my $live = "$tmp/mb960-$name";
    must_1336($tmp, 'git', 'clone', '-q', $source, $live);
    must_1336($live, 'git', 'reset', '--hard', $old);
    must_1336($live, 'git', 'remote', 'set-url', 'origin', $configured);
    # Git fetch uses the first URL. A trailing URL must never become the clone.
    must_1336($live, 'git', 'config', '--add', 'remote.origin.url', "$tmp/absent-origin");
    write_1336("$live/mediabot.conf", "# private fixture\n", 0600);
    make_path("$live/plugin-data", { mode => 0700 });
    write_1336("$live/plugin-data/scores.json", "{\"total\":13}\n", 0600);

    my $mirror = "$tmp/mirror-$name";
    must_1336($tmp, 'git', 'clone', '-q', $source, $mirror);
    must_1336($mirror, 'git', 'config', 'user.name', 'MB960 Fixture');
    must_1336($mirror, 'git', 'config', 'user.email', 'mb960@example.invalid');
    my $target = commit_1336($mirror, "3.6dev-mb960-$name");

    {
        local $ENV{GIT_CONFIG_COUNT} = 1;
        local $ENV{GIT_CONFIG_KEY_0} = "url.file://$mirror.insteadOf";
        local $ENV{GIT_CONFIG_VALUE_0} = $configured;
        is(must_1336($live, 'git', 'remote', 'get-url', 'origin'), "file://$mirror",
            "$name: transport resolves to the disposable mirror");
        my ($rc, $output) = run_1336($live, 'bash', 'install/deploy_update.sh');
        is($rc, 0, "$name: real updater completes through the rewrite") or diag $output;
    }
    is(must_1336($live, 'git', 'rev-parse', 'HEAD'), $target,
        "$name: candidate actually came from the mirror, not canonical HEAD");
    is(must_1336($live, 'git', 'config', '--get-all', 'remote.origin.url'), $configured,
        "$name: installed origin retains the first configured URL");
    is(must_1336($live, 'git', 'remote', 'get-url', 'origin'), $configured,
        "$name: effective origin returns to canonical after rewrite expires");
    is(slurp_1336("$live/plugin-data/scores.json"), "{\"total\":13}\n",
        "$name: saved points survive rotation");
    is(slurp_1336("$live/mediabot.conf"), "# private fixture\n",
        "$name: private configuration survives rotation");
    is(must_1336("$live.1", 'git', 'rev-parse', 'HEAD'), $old,
        "$name: previous source remains in its archive");
    my $status = JSON::PP->new->decode(slurp_1336("$tmp/.mb960-$name.update-status.json"));
    is($status->{state}, 'success', "$name: durable status confirms success");

    remove_tree($mirror);
    if ($name eq 'file') {
        my $next = commit_1336($source, '3.6dev-mb960-next');
        my ($rc, $output) = run_1336($live, 'bash', 'install/deploy_update.sh');
        is($rc, 0, 'second update works after the mirror is deleted') or diag $output;
        is(must_1336($live, 'git', 'rev-parse', 'HEAD'), $next,
            'second update fetches the new canonical revision');
        is(slurp_1336("$live/plugin-data/scores.json"), "{\"total\":13}\n",
            'saved points also survive the second rotation');

        # Only disposable sibling clones with matching Git identity are eligible.
        my @plan = ('python3','-I','install/release_retention.py');
        must_1336($tmp,'git','clone','-q',$canonical,"$live.$_") for (3,8,9,10);
        make_path("$live.new.pending","$live.failed.11","$live.07","$live.6");
        symlink($live, "$live.4") or die $!;
        must_1336($tmp,'git','clone','-q',$source,"$live.5");
        must_1336("$live.5",'git','remote','set-url','origin','file:///unrelated');
        symlink("$live/plugin-data", "$live.2/linked") or die $!;
        my ($preview_rc,$preview) = run_1336($live,@plan);
        is($preview_rc,0,'preview succeeds') or diag $preview;
        is_deeply([ $preview =~ /^KEEP .*?\.(\d+)$/mg ],[10,9,8],'keep three real archives by number');
        is_deeply([ $preview =~ /^WOULD_REMOVE .*?\.(\d+)$/mg ],[3,2,1],'plan covers every older archive');
        ok(-d "$live.1" && -d "$live.3",'preview does not prune');
        for my $bad ('0','-1','1x','') {
            isnt((run_1336($live,@plan,'--apply','--keep',$bad))[0],0,'invalid retention rejected');
        }
        {
            open my $lock, '>>', "$tmp/.mb960-file.update.lock" or die $!;
            flock($lock, LOCK_EX | LOCK_NB) or die $!;
            isnt((run_1336($live,@plan,'--apply'))[0],0,'standalone cleanup respects updater lock');
        }
        symlink("$live.2/VERSION", "$live/needed") or die $!;
        isnt((run_1336($live,@plan,'--apply'))[0],0,'live symlink dependency blocks removal');
        ok(-f "$live/needed" && -d "$live.1" && -d "$live.3",'dependency check precedes all deletions');
        unlink "$live/needed" or die $!;
        write_1336("$live.2/.mediabot-keep","",0600);
        like(must_1336($live,@plan),qr/^KEEP mb960-file\.2$/m,'explicitly pinned archive is protected');
        unlink "$live.2/.mediabot-keep" or die $!;
        my ($normal_rc,$normal) = run_1336($live,'bash','install/deploy_update.sh');
        is($normal_rc,0,'ordinary update succeeds') or diag $normal;
        ok(-d "$live.1" && -d "$live.11",'retention is opt-in');
        {
            local $ENV{MEDIABOT_UPDATE_PRUNE} = 1;
            my ($auto_rc,$auto) = run_1336($live,'bash','install/deploy_update.sh');
            is($auto_rc,0,'update succeeds with retention') or diag $auto;
            like($auto,qr/^REMOVED mb960-file\.1$/m,'retention ran under updater lock') or diag $auto;
            ok(!grep(-e "$live.$_",1,2,3,8,9),'all older eligible releases removed');
            ok(!grep(!-d "$live.$_",10,11,12),'three most recent rollback trees retained');
            ok(-l "$live.4" && -d "$live.5" && -d "$live.6" && -d "$live.07"
                && -d "$live.failed.11" && -d "$live.new.pending",'unsafe and unrelated siblings untouched');
            is(slurp_1336("$live/plugin-data/scores.json"),"{\"total\":13}\n",'active data survives cleanup');
            is(slurp_1336("$live.12/mediabot.conf"),"# private fixture\n",'rollback keeps private config');
        }
        is((run_1336($live,@plan,'--keep','2','--apply'))[0],0,'explicit retention override');
        ok(!-d "$live.10" && -d "$live.11" && -d "$live.12",'override keeps two backups');
        unlike(must_1336($live,@plan),qr/^WOULD_REMOVE/m,'second pass is idempotent');
        # MB1950: supervised activation hands off to the service monitor.
        {
            local $ENV{MEDIABOT_UPDATE_SUPERVISED} = 1;
            local $ENV{MEDIABOT_UPDATE_PRUNE} = 1;
            local $ENV{MEDIABOT_UPDATE_KEEP} = 1;
            local $ENV{MEDIABOT_UPDATE_NOTIFY_KIND} = 'channel';
            local $ENV{MEDIABOT_UPDATE_NOTIFY_TARGET} = '#test';
            my ($rc,$out) = run_1336($live,'bash','install/deploy_update.sh');
            is($rc,0,'supervised activation returns to the monitor') or diag $out;
            my $pending = JSON::PP->new->decode(slurp_1336("$tmp/.mb960-$name.update-status.json"));
            is_deeply([@$pending{qw(state phase installed_version finished_at)}],
                ['running','restart',slurp_1336("$live/VERSION") =~ s/\s+\z//r,undef],
                'activated version waits for service confirmation without a finish time');
            ok(!-e "$live/var/update.completed.json",'no premature IRC completion notice');
            ok(-d "$live.11" && -d "$live.12",'no pruning before service confirmation');
            unlike($out,qr/Deployment complete/,'activation alone does not announce completion');
        }


    }
}

# Missing or empty origins fail before cloning or rotating the current tree.
for my $empty (0, 1) {
    my $live = "$tmp/mb960-missing-$empty";
    must_1336($tmp, 'git', 'clone', '-q', $source, $live);
    must_1336($live, 'git', 'config', '--unset-all', 'remote.origin.url');
    must_1336($live, 'git', 'config', '--add', 'remote.origin.url', '') if $empty;
    write_1336("$live/mediabot.conf", "# unchanged\n", 0600);
    my $head = must_1336($live, 'git', 'rev-parse', 'HEAD');
    my ($rc, $output) = run_1336($live, 'bash', 'install/deploy_update.sh');
    isnt($rc, 0, "empty=$empty: origin failure is explicit");
    like($output, qr/Git remote 'origin' is not configured/,
        "empty=$empty: missing-origin reason is retained");
    is(must_1336($live, 'git', 'rev-parse', 'HEAD'), $head,
        "empty=$empty: source is untouched");
    ok(!-e "$live.1", "empty=$empty: no release rotation");
}

# Stable deployments must use the tag commit even when origin HEAD has moved.
{
    my $stable_source = "$tmp/stable-origin";
    must_1336($tmp, 'git', 'clone', '-q', $source, $stable_source);
    must_1336($stable_source, 'git', 'config', 'user.name', 'MB1520 Fixture');
    must_1336($stable_source, 'git', 'config', 'user.email', 'mb1520@example.invalid');
    my $installed = commit_1336($stable_source, '3.7');
    my $release = commit_1336($stable_source, '3.9');
    must_1336($stable_source, 'git', '-c', 'tag.gpgsign=false', 'tag', '-a', '3.9', '-m', 'Stable 3.9');
    must_1336($stable_source, 'git', 'tag', '3.10', $release);
    must_1336($stable_source, 'git', '-c', 'tag.gpgsign=false', 'tag', '-a', '3.11', '-m', 'Wrong VERSION', $release);
    my $dev = commit_1336($stable_source, '3.10dev-20261207_120000');
    my $live = "$tmp/mb1520-live";
    must_1336($tmp, 'git', 'clone', '-q', $stable_source, $live);
    must_1336($live, 'git', 'checkout', '--quiet', '--detach', $installed);
    write_1336("$live/mediabot.conf", "# stable private fixture\n", 0600);
    make_path("$live/plugin-data");
    write_1336("$live/plugin-data/scores.json", "{\"total\":34}\n", 0600);
    my @command = ('bash', 'install/deploy_update.sh');
    my $status_path = "$tmp/.mb1520-live.update-status.json";

    my ($check_rc, $check_output) = run_1336($live, @command, '--release','3.9','--check');
    is($check_rc, 0, 'stable staging check completes') or diag $check_output;
    like($check_output, qr/^STABLE_CHECK=OK version=3\.9 commit=\Q$release\E$/m,
        'the check reports the tag commit, even when origin HEAD is on development');
    ok(!-e $status_path, 'staging check leaves the durable updater status absent');
    ok(!-e "$tmp/.mb1520-live.update.lock", 'staging check leaves no lock file');
    is(must_1336($live, 'git', 'rev-parse', 'HEAD'), $installed, 'staging check leaves checkout untouched');
    ok(!-e "$live.1", 'staging check did not rotate');

    # MB1951: emulate filesystem counters without filling the CI volume.
    {
        my $bin = "$tmp/space-bin";
        make_path($bin, "$live/var/hailo", "$live/mp3");
        write_1336("$bin/stat", <<'STAT', 0755);
#!/bin/sh
if [ "$1" = "-f" ] && [ "$3" = "%S %a %c %d" ]; then
    echo "$MB1951_COUNTERS"
    exit 0
fi
exec /usr/bin/stat "$@"
STAT
        local $ENV{PATH} = "$bin:$ENV{PATH}";
        for my $file (qw(root.brn var/hailo/channel.brn mp3/track plugin-data/item var/achievements.json)) {
            write_1336("$live/$file", 'x' x 65536, 0600);
        }
        for my $case (
            ['4096 16460 50000 10000', 'bytes'],
            ['4096 50000 50000 264', 'inodes'],
            ['unknown', 'counters'],
        ) {
            local $ENV{MB1951_COUNTERS} = $case->[0];
            my ($rc,$out) = run_1336($live,@command,'--release','3.9','--check');
            isnt($rc,0,"capacity refuses insufficient or invalid $case->[1]");
            like($out,qr/capacity check failed/, 'capacity failure is explicit');
            unlike($out,qr/STABLE_CHECK=OK/, 'no approval on capacity failure');
        }
        ok(!-e $status_path && !-e "$live.1", 'capacity preview changes neither status nor releases');
        local $ENV{MB1951_COUNTERS} = '4096 50000 50000 0';
        my ($rc,$out) = run_1336($live,@command,'--release','3.9','--commit',$release);
        isnt($rc,0,'apply rejects zero free inodes before process discovery');
        my $failed = JSON::PP->new->decode(slurp_1336($status_path));
        is_deeply([@$failed{qw(state phase)}],['failed','capacity'],'durable capacity refusal');
        ok(!-e "$live.1" && -f "$live/root.brn",'live tree remains in place');
        unlink $status_path or die $!;
        rename "$live/mp3","$tmp/external-media" or die $!;
        symlink "$tmp/external-media","$live/mp3" or die $!;
        $ENV{MB1951_COUNTERS} = '4096 16463 50000 265';
        my ($media_rc,$media_out) = run_1336($live,@command,'--release','3.9','--check');
        is($media_rc,0,'media symlink does not charge external contents') or diag $media_out;
        unlink "$live/mp3" or die $!;
        rename "$tmp/external-media","$live/mp3" or die $!;
        unlink "$live/$_" or die $! for qw(root.brn var/hailo/channel.brn mp3/track plugin-data/item var/achievements.json);
    }

    for my $bad (
        [ [], qr/stable installation requires --release/, 'stable cannot use the development path' ],
        [ ['--release','3.9'], qr/stable update requires --commit/, 'apply must name the exact commit' ],
        [ ['--release','3.9','--commit',$dev], qr/resolves to \Q$release\E, expected \Q$dev\E/, 'unexpected commit never installs' ],
        [ ['--release','3.10','--check'], qr/must be annotated/, 'lightweight tag fails' ],
        [ ['--release','3.11','--check'], qr/does not contain matching VERSION/, 'wrong tag VERSION fails' ],
        [ ['--release','3.12','--check'], qr/could not be fetched from origin/, 'missing tag has no fallback' ],
        [ ['--release','3.5','--check'], qr/must be newer than installed VERSION/, 'downgrade is refused' ],
        [ ['--release','3.7','--check'], qr/must be newer than installed VERSION/, 'same release is refused' ],
        [ ['--release','3.9-rc1','--check'], qr/canonical X\.Y/, 'release candidate spelling is refused' ],
    ) {
        my ($opts,$error,$name) = @$bad;
        my ($rc,$output)=run_1336($live,@command,@$opts);
        isnt($rc,0,$name);
        like($output,$error,"$name: gives the reason");
        is(must_1336($live,'git','rev-parse','HEAD'),$installed,"$name: checkout untouched");
        ok(!-e "$live.1","$name: no rotation");
    }

    my $failed_status = -f $status_path ? slurp_1336($status_path) : q{};
    {
        open my $lock, '>>', "$tmp/.mb1520-live.update.lock" or die $!;
        flock($lock, LOCK_EX | LOCK_NB) or die $!;
        my ($rc,$output)=run_1336($live,@command,'--release','3.9','--commit',$release);
        isnt($rc,0,'a concurrent install is refused');
        like($output,qr/another updater holds the instance lock/,'contention is diagnosed');
        is(slurp_1336($status_path),$failed_status,'contender preserves the previous status') if -f $status_path;
    }

    {
        # Fail only the staged-tree activation. Status writes and rollback use real mv.
        my $fault_dir = "$tmp/fault-bin";
        make_path($fault_dir);
        write_1336("$fault_dir/mv", <<'FAIL_MV', 0755);
#!/usr/bin/env bash
set -eu
from=${@: -2:1}
into=${@: -1}
if [[ "$from" == "$MB1520_LIVE".new.* && "$into" == "$MB1520_LIVE" ]]; then
    echo 'Fixture: activation move failed' >&2
    exit 1
fi
exec /usr/bin/mv "$@"
FAIL_MV
        local $ENV{MEDIABOT_UPDATE_PRUNE} = 1;
        local $ENV{MB1520_LIVE} = $live;
        local $ENV{PATH} = "$fault_dir:$ENV{PATH}";
        my ($rc,$output)=run_1336($live,@command,'--release','3.9','--commit',$release);
        isnt($rc,0,'activation move fault is reported');
        unlike($output,qr/REMOVED|archive cleanup|^KEEP /m,'rollback never starts retention');
        like($output,qr/Fixture: activation move failed/,'fixture reached the second rename');
        my $failed = JSON::PP->new->decode(slurp_1336($status_path));
        is($failed->{state},'rolled_back','activation move fault reports a successful rollback');
        is($failed->{installed_version},'3.7','rollback reports the installed old version');
        ok(-d "$live/.git",'previous checkout is back at its original path');
        ok(!-e "$live.1",'automatic rollback moved the archived tree back');
        if (-d "$live/.git") {
            is(must_1336($live,'git','rev-parse','HEAD'),$installed,'automatic rollback restores the old commit');
            is(slurp_1336("$live/mediabot.conf"),"# stable private fixture\n",'automatic rollback restores private config');
        } else {
            # Restore the fixture so the remaining regression checks can run on the old code.
            rename "$live.1", $live or die $!;
            fail('automatic rollback restores the old commit');
            fail('automatic rollback restores private config');
        }
    }

    my ($rc,$output)=run_1336($live,@command,'--release','3.9','--commit',$release);
    is($rc,0,'stable update completes in the isolated checkout') or diag $output;
    is(must_1336($live,'git','rev-parse','HEAD'),$release,'stable install matches reviewed commit');
    is(slurp_1336("$live/VERSION"),"3.9\n",'stable install has matching VERSION');
    is(slurp_1336("$live/mediabot.conf"),"# stable private fixture\n",'private configuration survived');
    is(slurp_1336("$live/plugin-data/scores.json"),"{\"total\":34}\n",'saved plugin data survived');
    is(must_1336("$live.1",'git','rev-parse','HEAD'),$installed,'rollback tree retains the exact previous commit');
    is(JSON::PP->new->decode(slurp_1336($status_path))->{state},'success','durable status confirms stable install');
    rename $live, "$live-updated" or die $!;
    rename "$live.1", $live or die $!;
    is(must_1336($live,'git','rev-parse','HEAD'),$installed,'restoring the archived tree brings back the old commit');
    is(slurp_1336("$live/mediabot.conf"),"# stable private fixture\n",'restored tree keeps its original config');
    is(slurp_1336("$live/plugin-data/scores.json"),"{\"total\":34}\n",'restored tree keeps its plugin state');
}

done_testing;
