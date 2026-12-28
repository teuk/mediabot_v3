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
    my ($name, $answers, $at_menu, $at_selection) = @_;
    open my $file, '>', "$name.conf" or die $!;
    print {$file} $fixture or die $!;
    close $file or die $!;
    my $pid = open2(my $out, my $input, 'timeout', '15', 'bash', "$root/configure", '-s', "$name.conf");
    $answers //= "y\na\n$host\n";
    if ($at_menu) {
        my $wait_for = $at_selection ? qr/Enter network name/ : qr/Choose what to do/;
        print {$input} ($at_selection ? "n\n" : "y\n") or die $!;
        $input->flush or die $!;
        my $prompt = '';
        until ($prompt =~ $wait_for) {
            sysread($out, my $chunk, 4096) or die "Server menu not reached\n";
            $prompt .= $chunk;
        }
        $at_menu->();
    }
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

sub wait_for_helpers {
    my ($db, $expected) = @_;
    my $deadline = time + 4;
    while (1) {
        my ($waiting) = $db->selectrow_array(q{
            SELECT COUNT(*) FROM information_schema.PROCESSLIST
            WHERE ID <> CONNECTION_ID() AND DB = DATABASE()
              AND (STATE = 'User lock' OR INFO LIKE '%GET_LOCK(%')
        });
        last if $waiting == $expected;
        die "Expected $expected assistant(s) waiting for GET_LOCK\n" if time >= $deadline;
        sleep 0.05;
    }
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
wait_for_helpers($db, 2);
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
my $deadline = time + 7;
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
sub check_config {
    my ($name, $expected) = @_;
    open my $saved, '<', "$name.conf" or die $!;
    die "Unexpected network configuration ($name)\n" unless do { local $/; <$saved> } eq $expected;
    close $saved or die $!;
}
die "Missing empty network warning\n" unless $result =~ /Network not switched/ && $result !~ /Configuration written/;
check_config('racer', $fixture);
my $eof = finish_helper(start_helper('empty', "n\n$winner\n"), 0);
die "EOF switched to empty network\n" unless $eof =~ /Network not switched/;
check_config('empty', $fixture);
die "Incorrect network counts before first server\n"
    unless $eof =~ /^\s*\Q$id - $network\E \(1 server\) \[current\]$/m
        && $eof =~ /^\s*\Q$winner_id - $winner\E \(0 servers\) \[incomplete\]$/m;
print "MB2128 observed competing INSERT and reused committed network ID and spelling\n";

my $before_cancel = $db->selectrow_array('SELECT COUNT(*) FROM NETWORK');
my $back = finish_helper(start_helper('network-back', "n\n /CANCEL\t\r\ny\nq\n"), 0);
die "Did not return to configured network\n" unless $back =~ /Network selection cancelled.*Keeping \Q$network\E,/s;
check_config('network-back', $fixture);
die "Unexpected network created on cancellation\n"
    unless $db->selectrow_array('SELECT COUNT(*) FROM NETWORK') == $before_cancel;
print "MB2137 verified cancellation and return to current network without creating a row\n";

# Reuse the two isolated networks. EOF ends a duplicate retry prompt.
my $alias = uc($host) . ':6667';
my $ports = finish_helper(start_helper('ports', "y\na\n$alias\n$host:6697\nq\n"), 0);
die "Expected duplicate default port followed by a distinct port\n"
    unless $ports =~ /Server already exists .*?added in SERVERS table/s;
my $endpoints = $db->selectcol_arrayref(
    'SELECT server_hostname FROM SERVERS WHERE id_network=? ORDER BY id_server', undef, $id);
die "Unexpected server spelling or count\n"
    unless @$endpoints == 2 && $endpoints->[0] eq $host && $endpoints->[1] eq "$host:6697";
$db->do('DELETE FROM SERVERS WHERE id_network=? AND server_hostname=?', undef, $id, "$host:6697");

my $other = finish_helper(start_helper('other', "N\r\n$winner\r\n A\t\r\n$host:06667\r\na\r\n$host\r\n"), 0);
die "Expected an independent insert then a duplicate on the second network\n"
    unless $other =~ /added in SERVERS table.*?Server already exists /s;
my $saved_hosts = $db->selectcol_arrayref('SELECT server_hostname FROM SERVERS WHERE id_network=?', undef, $winner_id);
die "Padded port was changed or duplicated\n" unless @$saved_hosts == 1 && $saved_hosts->[0] eq "$host:06667";
my $switched = $fixture;
$switched =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=$winner/m;
check_config('other', $switched);
my $picked = finish_helper(start_helper('pick-id', "n\n/id 0\n/id $winner_id\nq\n"), 0);
die "ID selection failed\n" unless $picked =~ /\Q$winner_id - $winner\E.*Choose a listed network ID/s
    && $db->selectrow_array('SELECT COUNT(*) FROM NETWORK') == $before_cancel;
check_config('pick-id', $switched);
my $stale_pick = start_helper('stale-id', "/id $winner_id\nq\n", sub {
    $db->do('UPDATE NETWORK SET network_name=? WHERE id_network=?', undef, uc($winner), $winner_id);
}, 1);
my $rejected = finish_helper($stale_pick, 10);
die "Stale selection accepted\n" unless $rejected =~ /renamed or removed/ && $rejected !~ /Set CONN_SERVER_NETWORK/;
check_config('stale-id', $fixture);
$db->do('UPDATE NETWORK SET network_name=? WHERE id_network=?', undef, $winner, $winner_id);
print "MB2138 verified network ID selection, retry and rejection after case-only rename\n";
die "Original network changed during CRLF selection\n"
    unless $count->() == 1 && $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=?', undef, $id) == 1;
print "MB2134 verified uppercase N and CRLF add on the selected network\n";
print "MB2133 verified original file on quit and EOF, then switch after adding a server\n";
print "MB2131 verified implicit, explicit and padded default ports, distinct port and network isolation\n";

# Cancel at the initial prompt and after both kinds of retry.
my $cancel_add = finish_helper(start_helper('cancel-add',
    "n\n$winner\na\n/cancel\na\nbad:0\n /CANCEL\t\r\na\n$host\n/cancel\nq\n"), 0);
die "Unexpected insert during cancelled addition\n"
    unless scalar(() = $cancel_add =~ /Addition cancelled/g) == 3 && $cancel_add =~ /Server already exists/
        && $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=?', undef, $winner_id) == 1;
my $literal = finish_helper(start_helper('literal-q', "n\n$winner\na\nq\nq\n"), 0);
die "Literal q hostname not saved\n" unless $literal =~ /IRC Server q added in SERVERS/
    && $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=? AND server_hostname=?',
        undef, $winner_id, 'q') == 1;
print "MB2136 verified three cancellations and literal hostname q\n";

# Two different configurations try to remove the two remaining servers.
# Both inputs end after the ID, so only the first deletion may succeed.
my $ids = $db->selectcol_arrayref('SELECT id_server FROM SERVERS WHERE id_network=?', undef, $winner_id);
die "Expected two removal targets\n" unless @$ids == 2;
# Queued lines after quit must never delete either of the two test servers.
for my $case (['quit', "Q\nr\n$ids->[0]\n"], ['cancel', " R \n\tQ \n$ids->[1]\nq\n"]) {
    my ($action, $input) = @$case;
    my $text = finish_helper(start_helper("menu-$action", "n\n$winner\n$input"), 0);
    die "Incorrect network count after adding two servers\n"
        unless $text =~ /^\s*\Q$winner_id - $winner\E \(2 servers\)$/m;
    die "Unexpected removal prompt count ($action)\n"
        unless scalar(() = $text =~ /Enter server id/g) == ($action eq 'quit' ? 0 : 1);
    die "Server removed after $action\n" unless $db->selectrow_array(
        'SELECT COUNT(*) FROM SERVERS WHERE id_network=?', undef, $winner_id) == 2;
}
print "MB2139 verified zero, one and two registered servers and network labels\n";
print "MB2135 verified menu quit and removal cancellation with queued input\n";

my $remove_key = "mediabot.servers.mediabot.$winner_id";
die "Cannot queue removals\n" unless $db->selectrow_array('SELECT GET_LOCK(?, 0)', undef, $remove_key);
my @removers = map { start_helper("remove-$_", "n\n$winner\nr\n$_\n") } @$ids;
wait_for_helpers($db, 2);
die "Cannot release removal lock\n" unless $db->selectrow_array('SELECT RELEASE_LOCK(?)', undef, $remove_key);
my @removed = map { finish_helper($_, 0) } @removers;
my $left = $db->selectcol_arrayref('SELECT id_server FROM SERVERS WHERE id_network=?', undef, $winner_id);
die "Concurrent removals must keep the last server on EOF\n"
    unless @$left == 1 && (grep { /Deleted server id/ } @removed) == 1
        && (grep { /last server/ } @removed) == 1;
my $remove = "n\n$winner\nr\n$left->[0]\n";
my $declined = finish_helper(start_helper('declined', $remove . "n\nq\n"), 0);
die "Negative answer removed the last server\n" unless $declined =~ /last server/
    && $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=?', undef, $winner_id) == 1;
my $confirmed = finish_helper(start_helper('confirmed', $remove . "y\nq\n"), 0);
die "Confirmed last removal failed\n" unless $confirmed =~ /Deleted server id/
    && $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=?', undef, $winner_id) == 0;
check_config('confirmed', $fixture);
print "MB2132 verified concurrent removals, EOF protection, decline and explicit confirmation\n";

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

# Pause at the actual prompt and rename only the case. The network ID
# and case-insensitive SQL equality both survive this change.
my ($server_id) = $db->selectrow_array('SELECT id_server FROM SERVERS WHERE id_network=?', undef, $id);
die "No fixture server\n" unless $server_id;
for my $case (['add', "a\nrename.example.test\n"], ['remove', "r\n$server_id\n"], ['quit', "q\n"]) {
    my ($action, $answers) = @$case;
    my $child = start_helper("rename-$action", $answers, sub {
        die "Rename failed\n" unless $db->do('UPDATE NETWORK SET network_name=? WHERE id_network=?',
            undef, uc($network), $id) == 1;
    });
    my $text = finish_helper($child, 10);
    die "Missing stale network diagnostic ($action)\n" unless $text =~ /select the network again/i
        && $text !~ /Configuration written|added in SERVERS|Deleted server/;
    my ($rows) = $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=?', undef, $id);
    die "Server list changed ($action)\n" unless $rows == 1 && $count->() == 1;
    $db->do('UPDATE NETWORK SET network_name=? WHERE id_network=?', undef, $network, $id);
    print "MB2130 rejected stale $action after case-only rename, server preserved\n";
}

# Hold the add lock until the helper has selected the network. The foreign
# key must cascade the existing server and reject a subsequent stale insert.
die "Could not hold deletion fixture lock\n" unless $db->selectrow_array('SELECT GET_LOCK(?, 0)', undef, $key);
my $stale = start_helper('stale', "y\na\nstale.example.test\n");
wait_for_helpers($db, 1);
die "Expected one deleted network\n" unless $db->do('DELETE FROM NETWORK WHERE id_network=?', undef, $id) == 1;
die "Existing server did not cascade\n" unless $count->() == 0;
die "Cannot release deletion fixture lock\n" unless $db->selectrow_array('SELECT RELEASE_LOCK(?)', undef, $key);
my $refused = finish_helper($stale, 10);
die "Incorrect missing-network diagnostic\n" unless $refused =~ /No server added.*select the network again/i
    && $refused !~ /row may already exist|added in SERVERS table/;
my ($remaining) = $db->selectrow_array('SELECT COUNT(*) FROM SERVERS WHERE id_network=?', undef, $id);
die "Orphaned server after network deletion\n" unless $remaining == 0;
die "Server lock still held after refusal\n" unless $db->selectrow_array('SELECT IS_FREE_LOCK(?)', undef, $key);
print "MB2129 verified cascading delete, stale server refusal, zero orphans and free lock\n";
$db->disconnect;
chdir $root or die $!;
print "MB2127 verified disconnect release, one inserted row and one duplicate detected\n";
