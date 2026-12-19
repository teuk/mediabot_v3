#!/usr/bin/env perl
# Run only inside a disposable, unprivileged copy prepared by the Debian gate.
use strict;
use warnings;
use Cwd qw(getcwd);
use IO::Socket::INET;
use IO::Select;
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC);
use POSIX qw(WNOHANG);

my ($phase, $expected) = @ARGV;
my $root = getcwd();
die "invalid restart fixture\n" unless $> && $root =~ m{\A/tmp/mb1786\.\w+/app\z}
    && $phase =~ /\A(?:candidate|rollback|reapply)\z/ && $ENV{HOME} eq $root;
open my $version, '<', 'VERSION' or die $!;
chomp(my $actual = <$version>);
die "wrong tree for $phase\n" unless $actual eq $expected;
my $password = <STDIN>;
chomp $password;
die "missing fixture password\n" unless $password =~ /\A[0-9a-f]{32}\z/;
umask 0077;
mkdir 'run' unless -d 'run';
my %settings = (
    MAIN_PROG_DBUSER => 'mb1786', MAIN_PROG_DBPASS => $password,
    MAIN_PROG_DDBNAME => 'mb1786', MAIN_PROG_DBHOST => 'localhost',
    MAIN_PID_FILE => "$root/run/bot.pid", MAIN_LOG_FILE => "$root/run/bot.log",
    CONN_NICK => 'FixtureBot', CONN_NETWORK_TYPE => 0,
    PARTYLINE_STATUS_JSON => "$root/run/partyline.json",
);
# The reconnect timer clears --server. Keep the replacement endpoint
# on loopback and distinct from the initial command-line override.
my $connect_db = sub {
    require DBI;
    return DBI->connect('DBI:MariaDB:database=mb1786;mariadb_socket=/run/mysqld/mysqld.sock',
        'mb1786', $password, {RaiseError=>1, PrintError=>0, AutoCommit=>1});
};
# Interrupt the bot's DB path only. The observer keeps its own Unix socket.
# No protocol parsing or buffering of database traffic outside this process.
sub run_db_link {
    my ($listener,$control) = @_;
    local $SIG{PIPE} = 'IGNORE';
    my $reads = IO::Select->new($listener,$control);
    my (%other,$offline,$rejected);
    my $drop = sub {
        my ($fh) = @_;
        my $mate = delete $other{$fh} or return;
        delete $other{$mate};
        $reads->remove($fh,$mate);
        close $fh;
        close $mate;
    };
    while (1) {
        for my $fh ($reads->can_read) {
            next unless defined fileno($fh);
            if ($fh == $control) {
                my $n = sysread($control,my $command,1);
                return unless $n;
                $offline = $command eq 'D';
                if ($offline) {
                    my @active = values %other;
                    $drop->($_) for @active;
                }
                syswrite($control, $offline ? 'D' : $rejected ? 'U' : 'E', 1) or die $!;
            } elsif ($fh == $listener) {
                my $client = $listener->accept or die $!;
                if ($offline) {
                    ++$rejected;
                    close $client;
                    next;
                }
                my $db = IO::Socket::INET->new(PeerAddr=>'127.0.0.1',PeerPort=>3306,
                    Proto=>'tcp',Timeout=>5) or die "fixture database unavailable";
                $reads->add($client,$db);
                $other{$client} = $db;
                $other{$db} = $client;
            } else {
                my $n = sysread($fh,my $bytes,16384);
                unless ($n) { $drop->($fh); next }
                for (my $offset=0; $offset<$n;) {
                    my $w = syswrite($other{$fh},$bytes,$n-$offset,$offset);
                    unless ($w) { $drop->($fh); last }
                    $offset += $w;
                }
            }
        }
    }
}

my ($control,$link_pid);
sub switch_db_link {
    my ($command) = @_;
    syswrite($control,$command,1) == 1 or die "DB link control failed\n";
    my $ack;
    sysread($control,$ack,1) == 1 && $ack eq $command
        or die "DB link transition unconfirmed or no rejected reconnect\n";
}

my $identity = 'ProbeOp!operator@fixture.invalid';
my $reconnect;
if ($phase eq 'candidate') {
    $reconnect = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>0,
        Proto=>'tcp', Listen=>1) or die $!;
    my $dbh = $connect_db->();
    $settings{CONN_SERVER_NETWORK} = 'mb1792-loopback';
    $settings{RECONNECT_DELAY} = 5;
    $dbh->do('INSERT INTO NETWORK (network_name) VALUES (?)', undef, $settings{CONN_SERVER_NETWORK});
    $dbh->do('INSERT INTO SERVERS (id_network,server_hostname) VALUES (LAST_INSERT_ID(),?)',
        undef, '127.0.0.1:' . $reconnect->sockport);
    $dbh->do(q{INSERT INTO USER (id_user,nickname,username,id_user_level,auth)
        SELECT 91793,'ProbeOp','#AUTOLOGIN#',id_user_level,0
        FROM USER_LEVEL WHERE description='Administrator'}) == 1 or die "missing test role\n";
    $dbh->do('INSERT INTO USER_HOSTMASK (id_user,hostmask) VALUES (91793,?)',undef,$identity);
    $dbh->disconnect;
    my $front = IO::Socket::INET->new(LocalAddr=>'127.0.0.1',LocalPort=>0,
        Proto=>'tcp',Listen=>8) or die $!;
    $settings{MAIN_PROG_DBPORT} = $front->sockport;
    $settings{MAIN_PROG_DEBUG} = 1;
    socketpair($control,my $child,AF_UNIX,SOCK_STREAM,PF_UNSPEC) or die $!;
    $link_pid = fork();
    die "DB link fork failed" unless defined $link_pid;
    if (!$link_pid) {
        close $control;
        close $reconnect;
        run_db_link($front,$child);
        POSIX::_exit(0);
    }
    close $front;
    close $child;
}
open my $in, '<', 'mediabot.sample.conf' or die $!;
open my $out, '>', 'restart.conf' or die $!;
while (<$in>) {
    if (/^(\w+)\s*=/ && exists $settings{$1}) {
        my $key = $1;
        $_ = "$key=" . delete($settings{$key}) . "\n";
    }
    print {$out} $_ or die $!;
}
close $out or die $!;
die "missing sample settings: " . join(',', sort keys %settings) if keys %settings;

my $listener = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>0,
    Proto=>'tcp', Listen=>1) or die $!;
my $endpoint = '127.0.0.1:' . $listener->sockport;
# Observe only timers installed directly by mediabot.pl. Weak references
# must not extend their lifetime. Sample at each transport installation.
if ($reconnect) {
    open my $probe, '>', 'run/MB1795Probe.pm' or die $!;
    print {$probe} <<'PROBE' or die $!;
package MB1795Probe;
use strict;
use warnings;
use IO::Async::Loop ();
use Scalar::Util qw(weaken);
my $add = IO::Async::Loop->can('add') or die "missing loop add";
my @timers;
# Include process watching in every baseline. The first periodic cache
# worker otherwise initializes it only after the 60-second tick.
sub pipe_count {
    my @pipes = grep { (readlink($_) // '') =~ /^pipe:/ } glob('/proc/self/fd/*');
    return scalar @pipes;
}
# Sample between loop callbacks, after the peer has verified account state.
# Physical worker ownership can outlive delivery of a worker's result.
my $generation = 0;
sub idle_fd {
    my ($state) = @_;
    if (Mediabot::AsyncWorker->capacity_snapshot->{occupied}) {
        ++$state->{busy};
        delete $state->{last};
        return;
    }
    opendir my $dir, '/proc/self/fd' or die "open fd table: $!";
    my $own = fileno($dir) // die "missing directory descriptor";
    my $fd = grep { /^\d+$/ && $_ != $own } readdir $dir;
    closedir $dir or die "close fd table: $!";
    $state->{same} = defined($state->{last}) && $state->{last} == $fd
        ? $state->{same} + 1 : 1;
    $state->{last} = $fd;
    return $state->{same} >= 3 ? $fd : undef;
}

sub wait_sample {
    my ($loop,$round,$state) = @_;
    my $path = "run/sample-$round";
    if (-e "$path.request") {
        my $fd = idle_fd($state);
        if (defined $fd) {
            open my $fh, '>', "$path.tmp" or die $!;
            print {$fh} "$fd $state->{busy}\n" or die $!;
            close $fh or die $!;
            rename "$path.tmp", "$path.ready" or die $!;
            return;
        }
    }
    $loop->watch_time(after=>0.05, code=>sub { wait_sample($loop,$round,$state) });
}
no warnings 'redefine';
*IO::Async::Loop::add = sub {
    my ($loop,$item) = @_;
    if (caller eq 'main') {
        if ($item->isa('IO::Async::Timer')) {
            push @timers, $item;
            weaken($timers[-1]);
        } elsif ($item->isa('Mediabot::IRC::Transport')) {
            my $round = ++$generation;
            my @attached = grep { defined($_) && $_->loop } @timers;
            my $ticks = grep { $_->isa('IO::Async::Timer::Periodic') } @attached;
            my $delays = grep { $_->isa('IO::Async::Timer::Countdown') } @attached;
            open my $out, '>>', 'run/timers' or die $!;
            print {$out} "$ticks $delays\n" or die $!;
            close $out or die $!;
            $loop->later(sub {
                require Mediabot::AsyncWorker;
                my $before = pipe_count();
                Mediabot::AsyncWorker->start(
                    loop => $loop, label => 'reconnect_probe', timeout => 5,
                    child => sub { return 1 },
                    on_done => sub {
                        my ($result) = @_;
                        my $ok = $result->{ok} && $result->{value} ? 1 : 0;
                        $loop->later(sub {
                            my $after = pipe_count();
                            open my $fh, '>>', 'run/workers' or die $!;
                            print {$fh} "$ok $before $after\n" or die $!;
                            close $fh or die $!;
                            wait_sample($loop,$round,{busy=>0});
                        });
                    },
                );
            });
        }
    }
    goto &$add;
};
1;
PROBE
    close $probe or die $!;
    unlink 'run/workers' or die $! if -e 'run/workers';
    unlink 'run/timers' or die $! if -e 'run/timers';
}
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    close $listener;
    close $reconnect if $reconnect;
    close $control if $control;
    open STDOUT, '>', 'run/console' or die $!;
    open STDERR, '>&', \*STDOUT or die $!;
    exec $^X, '-I.', ($reconnect ? ('-Irun','-MMB1795Probe') : ()), 'mediabot.pl', '--conf', "$root/restart.conf", '--server', $endpoint;
    die "exec: $!";
}
my $stage = 'connect';
my $reaped = 0;
local $SIG{PIPE} = 'IGNORE';
local $SIG{ALRM} = sub { die "timeout during $stage\n" };
# Use a fresh observer after fork. The bot must clear auth itself even
# though the observer demotes the account and disables future autologin.
my $observer;
my $check_account = sub {
    my ($expected_auth,$role) = @_;
    my ($auth,$description) = $observer->selectrow_array(q{
        SELECT u.auth,l.description FROM USER u JOIN USER_LEVEL l USING (id_user_level)
        WHERE u.id_user=91793
    });
    die "unexpected account state during $stage\n"
        unless defined($auth) && $auth == $expected_auth && $description eq $role;
};
my $exercise_access = sub {
    my ($peer,$round) = @_;
    $stage = $round == 1 ? 'authorized command' : 'revoked command';
    my $token = "mb1793-$round";
    print {$peer} ":$identity PRIVMSG FixtureBot :msg ProbeSink $token\r\n" or die $!;
    my $confirmed;
    while (my $line = <$peer>) {
        $line =~ s/[\r\n]+$//;
        die "unexpected extra JOIN\n" if $line =~ /^JOIN :?#release-rss(?: |$)/i;
        if ($line =~ /^PRIVMSG ProbeSink :?(\S+)$/i) {
            die "unexpected privileged delivery during $stage\n" if $round != 1 || $1 ne $token;
            $confirmed = 1;
            last;
        }
        if ($line =~ /^NOTICE ProbeOp :?You must be logged in to use this command\./i) {
            die "first command denied\n" unless $round >= 2;
            $confirmed = 1;
            last;
        }
    }
    die "no command result during $stage\n" unless $confirmed;
    $check_account->($round == 1 ? (1,'Administrator') : (0,'User'));
    my ($count,$args) = $observer->selectrow_array(q{
        SELECT COUNT(*),MIN(args) FROM ACTIONS_LOG WHERE id_user=91793 AND action='msg'
    });
    die "unexpected privileged action history during $stage\n"
        unless $count == 1 && $args eq 'ProbeSink mb1793-1';
};
my $exchange = sub {
    my ($server, $round) = @_;
    my $peer = $server->accept or die "accept: $!";
    $peer->autoflush(1);
    $check_account->(0,'User') if $round >= 2;  # before the new welcome
    $stage = 'register';
    my ($nick, $user, $joined, $pong);
    my $token = "mb1786-$phase-$pid-$round";
    while (my $line = <$peer>) {
        $line =~ s/[\r\n]+$//;
        $nick = 1 if $line =~ /^NICK :?FixtureBot$/i;
        $user = 1 if $line =~ /^USER /i;
        if ($stage eq 'register' && $nick && $user) {
            print {$peer} ":fixture.invalid 001 FixtureBot :Welcome\r\n",
                          ":fixture.invalid 422 FixtureBot :No MOTD\r\n" or die $!;
            $stage = 'join';
        }
        if ($line =~ /^JOIN :?#release-rss(?: |$)/i) {
            die "unexpected JOIN\n" unless $stage eq 'join' && !$joined++;
            print {$peer} ":FixtureBot!bot\@localhost JOIN :#release-rss\r\n",
                          "PING :$token\r\n" or die $!;
            $stage = 'pong';
        }
        if ($stage eq 'pong' && $line =~ /^PONG (?:\S+ )?:?\Q$token\E$/i) {
            $pong = 1;
            last;
        }
    }
    die "premature IRC EOF\n" unless $pong;
    # On Debian, verify the client socket belongs to the original child.
    # A surviving parent with a replacement worker must not pass this check.
    my $local = sprintf '0100007F:%04X', $peer->peerport;
    my $remote = sprintf '0100007F:%04X', $peer->sockport;
    open my $tcp, '<', "/proc/$pid/net/tcp" or die "TCP table: $!";
    my %sockets;
    while (<$tcp>) {
        my @fields = split;
        $sockets{"socket:[$fields[9]]"} = 1
            if $fields[1] eq $local && $fields[2] eq $remote && $fields[3] eq '01';
    }
    die "connection $round not owned by child $pid\n"
        unless grep { $sockets{readlink($_) // ''} } glob "/proc/$pid/fd/*";
    die "foreground process lost during round $round\n" unless waitpid($pid, WNOHANG) == 0;
    $exercise_access->($peer,$round) if $reconnect;
    return $peer;
};
my $rounds = $reconnect ? 5 : 1;
my $cycles = $rounds - 1;
my ($warm_fd,$warm_kb);
my $sample = sub {
    my ($round) = @_;
    $stage = "resource check $round";
    open my $trace, '<', 'run/timers' or die "timer trace: $!";
    my @trace = <$trace>;
    die "unexpected transport count at round $round\n" unless @trace == $round;
    chomp(my $timers = $trace[-1]);
    my @workers;
    for (1..200) {
        if (open my $fh, '<', 'run/workers') {
            @workers = <$fh>;
            close $fh;
            last if @workers >= $round;
        }
        select undef, undef, undef, 0.01;
    }
    die "missing or failed worker at round $round\n"
        unless @workers == $round && $workers[-1] =~ /^1 (\d+) (\d+)$/;
    print "MB1805_WORKER round=$round pipes_before=$1 pipes_after=$2\n";
    my $path = "run/sample-$round";
    opendir my $dir, "/proc/$pid/fd" or die $!;
    my $initial = grep { /^\d+$/ } readdir $dir;
    closedir $dir or die $!;
    die "stale resource sample" if -e "$path.ready" || -e "$path.request";
    open my $request, '>', "$path.request" or die $!;
    close $request or die $!;
    for (1..300) {
        last if -e "$path.ready";
        select undef, undef, undef, 0.01;
    }
    open my $ready, '<', "$path.ready" or die "no stable idle sample at round $round\n";
    my $line = <$ready> // '';
    die "invalid idle sample" unless $line =~ /\A([1-9]\d*) (\d+)\n\z/;
    my ($fd,$busy) = ($1,$2);
    print "MB1847_IDLE round=$round initial_fd=$initial busy_polls=$busy fd=$fd\n";
    open my $status, '<', "/proc/$pid/status" or die $!;
    my ($kb) = map { /^VmRSS:\s+(\d+)/ } <$status>;
    die "missing VmRSS\n" unless $kb;
    print "MB1795_SAMPLE round=$round pid=$pid fd=$fd rss_KiB=$kb timers(tick,delay)=$timers\n";
    die "unexpected main timers at round $round\n" unless $timers eq '1 0';
    # Compare like-for-like after DB recovery, allowing allocator headroom.
    return if $round == 1;
    $warm_fd //= $fd;
    $warm_kb //= $kb;
    die "descriptor growth at round $round\n" if $fd > $warm_fd;
    die "RSS growth over 16 MiB at round $round\n" if $kb > $warm_kb + 16 * 1024;
};
my $ok = eval {
    alarm 35;
    $observer = $connect_db->() if $reconnect;
    my $peer = $exchange->($listener, 1);
    if ($reconnect) {
        $sample->(1);
        $stage = 'DB interruption';
        switch_db_link('D');
        close $peer or die "drop first connection: $!";
        close $listener or die "close initial listener: $!";
        $stage = 'revoke';
        $observer->do(q{UPDATE USER SET username=NULL,
            id_user_level=(SELECT id_user_level FROM USER_LEVEL WHERE description='User')
            WHERE id_user=91793 AND username='#AUTOLOGIN#'}) == 1 or die "demotion failed\n";
        $stage = 'waiting for blocked revocation';
        alarm 55;
        my $pending = IO::Select->new($reconnect);
        open my $log, '<', 'run/bot.log' or die "missing bot log: $!";
        my ($lost,$blocked);
        until ($lost && $blocked) {
            die "premature IRC connection during DB outage\n" if $pending->can_read(0.1);
            die "bot exited during DB outage\n" unless waitpid($pid,WNOHANG) == 0;
            seek($log,0,1) or die $!; # clear EOF as the foreground process logs
            while (my $line=<$log>) {
                $lost = 1 if $line =~ /DBI connect failed/;
                $blocked = 1 if $lost && $line =~ /session revocation unconfirmed, retry scheduled/;
            }
        }
        close $log;
        $check_account->(1,'User');
        die "IRC resumed before DB restoration\n" if $pending->can_read(0);
        switch_db_link('U');
        for my $round (2 .. $rounds) {
            $stage = "reconnect $round";
            if ($round > 2) {
                close $peer or die "drop connection: $!";
            }
            # Each drop has its own grace period, timer tick and delay.
            alarm 50;
            $peer = $exchange->($reconnect, $round);
            die "duplicate IRC connection\n" if $pending->can_read(0);
            $sample->($round);
        }
    }
    $stage = 'shutdown';
    kill 'TERM', $pid or die "TERM: $!";
    alarm 10;
    waitpid($pid, 0) == $pid or die "wait: $!";
    $reaped = 1;
    die "unclean shutdown ($?)\n" if $?;
    alarm 0;
    1;
};
my $error = $@;
alarm 0;
if ($link_pid) {
    close $control;
    kill 'TERM',$link_pid unless $ok;
    waitpid($link_pid,0) == $link_pid or die "DB link wait failed";
    die "DB link failed" if $ok && $?;
}
unless ($ok) {
    if (!$reaped && waitpid($pid, WNOHANG) == 0) {
        kill 'KILL', $pid;
        waitpid($pid, 0);
    }
    if (open my $log, '<', 'run/console') {
        while (<$log>) {
            next unless /fatal|error|failed|can't locate|denied|invalid/i;
            s/\Q$password\E/[redacted]/g;
            warn substr($_, 0, 240);
        }
    }
    die "$phase failed at $stage: $error";
}
print "MB1786_IRC=OK phase=$phase version=$actual join=$rounds pong=$rounds shutdown=clean\n";
print "MB1792_IRC_RECONNECT=OK version=$actual pid=$pid logins=$rounds joins=$rounds pongs=$rounds\n" if $reconnect;
print "MB1793_PRIVILEGE_REVOCATION=OK pid=$pid allowed=1 denied=$cycles actions=1\n" if $reconnect;
print "MB1794_DB_RECOVERY=OK pid=$pid blocked=1 retry=1 revoked=1\n" if $reconnect;
print "MB1795_RECONNECT_CYCLES=OK pid=$pid cycles=$cycles\n" if $reconnect;
