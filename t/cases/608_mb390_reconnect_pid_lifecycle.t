# t/cases/608_mb390_reconnect_pid_lifecycle.t
# =============================================================================
# MB390 release blocker regression:
# - a successful reconnect must release every reconnect guard;
# - foreground and daemon instances must acquire an atomic process-lifetime
#   PID lock before runtime initialisation;
# - clean shutdown removes only the PID file owned by the current process.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../..";
}

use File::Spec;
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Mediabot::ProcessLock;

sub _slurp_mb390 {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub _extract_sub_mb390 {
    my ($src, $name) = @_;
    return undef unless $src =~ /^sub\s+\Q$name\E\s*\{/mg;

    my $begin = $-[0];
    my $pos   = pos($src);
    my $depth = 1;
    my $len   = length($src);

    while ($pos < $len) {
        my $char = substr($src, $pos, 1);
        $depth++ if $char eq '{';
        $depth-- if $char eq '}';
        return substr($src, $begin, $pos + 1 - $begin) if $depth == 0;
        $pos++;
    }

    return undef;
}

return sub {
    my ($assert) = @_;

    my $main = _slurp_mb390(File::Spec->catfile('.', 'mediabot.pl'));
    $assert->like($main, qr/on_ping_timeout\s*=>\s*sub\s*\{\s*Mediabot::IRC::Recovery::ping_timeout\(\$mediabot, \$_\[0\]\)/, 'native builder wires the current-transport recovery hook');
    my $core = _slurp_mb390(File::Spec->catfile('.', 'Mediabot', 'Mediabot.pm'));

    my $reset_sub = _extract_sub_mb390($main, '_reset_irc_reconnect_state');
    $assert->ok(defined $reset_sub, 'shared reconnect-state reset helper exists');

    my $compiled = eval "package MB390::ReconnectHarness; $reset_sub; 1;";
    $assert->ok($compiled, 'reconnect-state reset helper compiles in isolation');

    my $state = {
        irc_restart_in_progress   => 1,
        irc_reconnect_requested   => 1,
        irc_reconnect_in_progress => 1,
    };
    $assert->ok(
        MB390::ReconnectHarness::_reset_irc_reconnect_state($state),
        'reconnect-state helper accepts a bot state'
    );
    $assert->is($state->{irc_restart_in_progress}, 0, 'restart guard is released');
    $assert->is($state->{irc_reconnect_requested}, 0, 'reconnect request is consumed');
    $assert->is($state->{irc_reconnect_in_progress}, 0, 'reconnect in-progress guard is released');

    my $reset_calls = () = $main =~ /_reset_irc_reconnect_state\(\$mediabot\)/g;
    $assert->is($reset_calls, 2, 'both failed and successful reconnect paths reset lifecycle guards');

    $assert->like(
        $main,
        qr/unless \(\$mediabot->acquirePidFile\(\)\)/,
        'main process acquires the PID lock explicitly'
    );
    $assert->like(
        $main,
        qr/Acquire the final process PID after fork\/setsid/s,
        'PID lock is acquired after daemonisation'
    );
    $assert->unlike(
        $main,
        qr/# Update pid file.*?open my \$pid_fh/s,
        'periodic timer no longer rewrites the PID file'
    );
    $assert->like(
        $core,
        qr/\$self->releasePidFile\(\)/,
        'clean shutdown releases the PID lock'
    );

    my $tmp = tempdir(CLEANUP => 1);
    my $pidfile = File::Spec->catfile($tmp, 'mediabot.pid');
    my $lock = Mediabot::ProcessLock->new(path => $pidfile, pid => $$);

    $assert->ok($lock->acquire(), 'first process acquires PID lock');
    $assert->ok(-e $pidfile, 'PID file is created immediately');

    open my $read_fh, '<', $pidfile or die "cannot read $pidfile: $!";
    my $stored = <$read_fh>;
    close $read_fh;
    $stored =~ s/\s+\z//;
    $assert->is($stored, $$, 'PID file contains the owning process PID');

    my $child = fork();
    die "fork failed: $!" unless defined $child;
    if ($child == 0) {
        my $other = Mediabot::ProcessLock->new(path => $pidfile, pid => $$);
        _exit($other->acquire() ? 1 : 0);
    }
    waitpid($child, 0);
    $assert->is($? >> 8, 0, 'concurrent process cannot acquire the locked PID file');

    $assert->ok($lock->release(), 'owner releases PID lock cleanly');
    $assert->ok(!-e $pidfile, 'owned PID file is removed on release');

    open my $stale, '>', $pidfile or die "cannot write stale PID file: $!";
    print {$stale} "2147483647\n";
    close $stale;

    my $replacement = Mediabot::ProcessLock->new(path => $pidfile, pid => $$);
    $assert->ok($replacement->acquire(), 'stale unlocked PID file is replaced');
    $assert->ok($replacement->release(), 'replacement PID lock releases cleanly');
    $assert->ok(!-e $pidfile, 'replacement removes its own PID file');
    # MB1847: a live worker or a still-owned child invalidates the entire
    # idle window. A persistent extra descriptor must remain in the count.
    if ($^O eq 'linux' && -d '/proc/self/fd') {
        require Mediabot::AsyncWorker;
        my $fixture = _slurp_mb390('t/lib/MB1786Restart.pl');
        my $idle = _extract_sub_mb390($fixture,'idle_fd') or die 'missing idle sampler';
        my $read_fd = eval "package MB1847::Probe; $idle; \\&idle_fd" or die $@;
        local %Mediabot::AsyncWorker::ACTIVE;
        local %Mediabot::AsyncWorker::CHILDREN;
        my $state = {busy=>0};
        my $sample = sub { scalar $read_fd->($state) };
        $assert->ok(!defined $sample->() && !defined $sample->(), 'two polls cannot confirm idle state');
        my $baseline = $sample->();
        $assert->ok($baseline >= 3, 'three idle polls establish the baseline');
        open my $extra, '<', '/dev/null' or die $!;
        $assert->ok(!defined $sample->(), 'descriptor change restarts sampling');
        {
            local $Mediabot::AsyncWorker::ACTIVE{probe} = {owner_pid=>$$};
            $assert->ok(!defined $sample->(), 'active worker blocks sampling');
        }
        {
            local $Mediabot::AsyncWorker::CHILDREN{probe} = {owner_pid=>$$};
            $assert->ok(!defined $sample->(), 'child awaiting reap blocks sampling');
        }
        $assert->is($state->{busy},2,'busy polls recorded');
        $assert->ok(!defined $sample->() && !defined $sample->(), 'idle window restarts after reap');
        $assert->is($sample->(),$baseline+1,'persistent extra descriptor remains visible');
        close $extra or die $!;
        $assert->ok(!defined $sample->() && !defined $sample->(), 'close resets window');
        $assert->is($sample->(),$baseline,'released descriptor returns to baseline');
    }
    my $keepalive = do './t/lib/MB1277KeepaliveRecovery.pl' or die $@ || $!;
    $keepalive->($assert);
};
