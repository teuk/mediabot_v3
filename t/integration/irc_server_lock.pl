#!/usr/bin/env perl
# Run only against the disposable Debian 13 fresh-install database.
use strict;
use warnings;
use DBI;
use File::Temp qw(tempdir);
use IPC::Open2 qw(open2);
use IO::Handle;
use Time::HiRes qw(time sleep);

die "Requires disposable Debian CI database\n"
    unless ($ENV{MEDIABOT_TEST_FRESH_DB} // '') eq '1' && $> != 0;
umask 0077;
$| = 1;
alarm 40;
my $root = '/home/mediabot/mediabot_v3';
open my $in, '<', "$root/mediabot.conf" or die $!;
my $config = do { local $/; <$in> };
close $in or die $!;
my ($password) = $config =~ /^MAIN_PROG_DBPASS=(.+)$/m;
die "Missing fixture credentials\n" unless defined $password;
my $network = "mb2127_$$";
my $host = 'race.example.test';
my $dir = tempdir(CLEANUP => 1);
chdir $dir or die $!;
# Only use the loopback test server, even if a config default changes.
my $fixture = join "\n", "MAIN_PROG_DDBNAME=mediabot", "MAIN_PROG_DBUSER=mediabot",
    "MAIN_PROG_DBPASS=$password", "MAIN_PROG_DBHOST=127.0.0.1", "MAIN_PROG_DBPORT=3306",
    "CONN_SERVER_NETWORK=$network", '';

sub connect_db {
    return DBI->connect('DBI:MariaDB:database=mediabot;host=127.0.0.1;port=3306',
        'mediabot', $password, {RaiseError => 1, PrintError => 0, AutoCommit => 1});
}

sub start_helper {
    my ($name, $answers) = @_;
    open my $file, '>', "$name.conf" or die $!;
    print {$file} $fixture or die $!;
    close $file or die $!;
    my $pid = open2(my $out, my $input, 'timeout', '15', 'bash', "$root/configure", '-s', "$name.conf");
    $answers //= "y\na\n$host\n";
    print {$input} $answers or die $!;
    close $input or die $!;  # EOF exits both the menu and a duplicate retry prompt.
    return [$pid, $out];
}

sub finish_helper {
    my ($child, $expected) = @_;
    my ($pid, $out) = @$child;
    my $text = do { local $/; <$out> };
    close $out;
    waitpid($pid, 0) == $pid or die $!;
    die "Unexpected helper wait status $? (expected exit $expected)\n" unless $? == ($expected << 8);
    return $text;
}

my $db = connect_db();
$db->do('INSERT INTO NETWORK (network_name) VALUES (?)', undef, $network);
my $id = $db->last_insert_id(undef, undef, undef, undef);
die "Missing fixture network ID\n" unless $id;
my $key = "mediabot.servers.mediabot.$id";
my $count = sub {
    return $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=? AND server_hostname=?',
        undef, $id, $host);
};
my $holder = connect_db();
die "Could not hold fixture lock\n" unless $holder->selectrow_array('SELECT GET_LOCK(?, 0)', undef, $key);
my $start = time;
my $blocked = finish_helper(start_helper('blocked'), 10);
my $elapsed = time - $start;
die "Expected a five-second timeout without insertion\n"
    unless $blocked =~ /Cannot lock IRC server list/ && $elapsed >= 4.8 && $elapsed < 12 && $count->() == 0;
printf "MB2127 timeout after %.2fs, zero inserts\n", $elapsed;

my @children = map { start_helper($_) } qw(first second);
# Observe both sessions waiting rather than inferring concurrency from a sleep.
my $deadline = time + 4;
while (1) {
    my ($waiting) = $db->selectrow_array(q{
        SELECT COUNT(*) FROM information_schema.PROCESSLIST
        WHERE ID <> CONNECTION_ID() AND DB = DATABASE()
          AND (STATE = 'User lock' OR INFO LIKE '%GET_LOCK(%')
    });
    last if $waiting == 2;
    die "Two assistants did not reach GET_LOCK together\n" if time >= $deadline;
    sleep 0.05;
}
print "MB2127 both assistants waiting, disconnecting lock holder\n";
$holder->disconnect;  # Deliberately omit RELEASE_LOCK.
my @results = map { finish_helper($_, 0) } @children;
die "Expected one insert and one duplicate\n"
    unless (grep { /added in SERVERS table/ } @results) == 1
        && (grep { /Server already exists/ } @results) == 1 && $count->() == 1;
die "Server lock still held\n" unless $db->selectrow_array('SELECT IS_FREE_LOCK(?)', undef, $key);
# An uncommitted row is invisible to the initial SELECT but blocks the
# competing unique-key INSERT until we commit it.
my $winner = "RaceNet_$$";
$db->begin_work;
$db->do('INSERT INTO NETWORK (network_name) VALUES (?)', undef, $winner);
my $winner_id = $db->last_insert_id(undef, undef, undef, undef);
my $racer = start_helper('racer', "n\n" . lc($winner) . "\nq\n");
$deadline = time + 7;
while (1) {
    my ($waiting) = $db->selectrow_array(q{
        SELECT COUNT(*) FROM information_schema.PROCESSLIST
        WHERE ID <> CONNECTION_ID() AND DB = DATABASE()
          AND INFO LIKE '%INSERT INTO NETWORK%'
    });
    last if $waiting;
    die "Competing network insert not observed\n" if time >= $deadline;
    sleep 0.05;
}
$db->commit;
my $result = finish_helper($racer, 0);
die "Expected the existing network and ID\n" unless $result =~
    /Going on with IRC Network \Q$winner\E \(id_network : \Q$winner_id\E\)/ && $result !~ /Added network/;
open my $saved, '<', 'racer.conf' or die $!;
die "Wrong network spelling saved\n" unless grep { /^CONN_SERVER_NETWORK=\Q$winner\E$/ } <$saved>;
close $saved or die $!;
print "MB2128 observed competing INSERT and reused committed network ID and spelling\n";

# The unique key covers only the first 191 characters of the 255-character name.
my $prefix = 'x' x 191;
$db->do('INSERT INTO NETWORK (network_name) VALUES (?)', undef, $prefix . 'A');
my $prefix_id = $db->last_insert_id(undef, undef, undef, undef);
my $collision = finish_helper(start_helper('collision', "n\n${prefix}B\nq\n"), 10);
die "Wrong prefix collision diagnostic\n" unless $collision =~ /Cannot confirm NETWORK insertion/;
open my $unchanged, '<', 'collision.conf' or die $!;
die "Prefix collision changed configuration\n" unless do { local $/; <$unchanged> } eq $fixture;
close $unchanged or die $!;
print "MB2128 rejected 191-character prefix collision and preserved configuration\n";
$db->do('DELETE FROM NETWORK WHERE id_network IN (?,?)', undef, $winner_id, $prefix_id);
$db->do('DELETE FROM SERVERS WHERE id_network=?', undef, $id);
$db->do('DELETE FROM NETWORK WHERE id_network=?', undef, $id);
$db->disconnect;
chdir $root or die $!;
print "MB2127 verified disconnect release, one inserted row and one duplicate detected\n";
