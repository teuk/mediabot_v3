#!/usr/bin/env perl
# Run only inside a disposable, unprivileged copy prepared by the Debian gate.
use strict;
use warnings;
use Cwd qw(getcwd);
use IO::Socket::INET;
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
my $reconnect;
if ($phase eq 'candidate') {
    require DBI;
    $reconnect = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>0,
        Proto=>'tcp', Listen=>1) or die $!;
    my $dbh = DBI->connect('DBI:MariaDB:database=mb1786;mariadb_socket=/run/mysqld/mysqld.sock',
        'mb1786', $password, {RaiseError=>1, PrintError=>0, AutoCommit=>1});
    $settings{CONN_SERVER_NETWORK} = 'mb1792-loopback';
    $settings{RECONNECT_DELAY} = 5;
    $dbh->do('INSERT INTO NETWORK (network_name) VALUES (?)', undef, $settings{CONN_SERVER_NETWORK});
    $dbh->do('INSERT INTO SERVERS (id_network,server_hostname) VALUES (LAST_INSERT_ID(),?)',
        undef, '127.0.0.1:' . $reconnect->sockport);
    $dbh->disconnect;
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
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    close $listener;
    close $reconnect if $reconnect;
    open STDOUT, '>', 'run/console' or die $!;
    open STDERR, '>&', \*STDOUT or die $!;
    exec $^X, '-I.', 'mediabot.pl', '--conf', "$root/restart.conf", '--server', $endpoint;
    die "exec: $!";
}
my $stage = 'connect';
my $reaped = 0;
local $SIG{PIPE} = 'IGNORE';
local $SIG{ALRM} = sub { die "timeout during $stage\n" };
my $exchange = sub {
    my ($server, $round) = @_;
    my $peer = $server->accept or die "accept: $!";
    $peer->autoflush(1);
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
    return $peer;
};
my $ok = eval {
    alarm 35;
    my $peer = $exchange->($listener, 1);
    if ($reconnect) {
        close $peer or die "drop first connection: $!";
        close $listener or die "close initial listener: $!";
        $stage = 'reconnect';
        # Allow the normal 15-second grace period, timer tick and 5-second delay.
        alarm 50;
        $peer = $exchange->($reconnect, 2);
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
my $rounds = $reconnect ? 2 : 1;
print "MB1786_IRC=OK phase=$phase version=$actual join=$rounds pong=$rounds shutdown=clean\n";
print "MB1792_IRC_RECONNECT=OK version=$actual pid=$pid logins=2 joins=2 pongs=2\n" if $reconnect;
