#!/usr/bin/perl

# +---------------------------------------------------------------------------+
# !          MEDIABOT SERVERS CONFIG (Net::Async::IRC bot)                    !
# +---------------------------------------------------------------------------+

# +---------------------------------------------------------------------------+
# !          MODULES                                                          !
# +---------------------------------------------------------------------------+

use strict;
use warnings;
use diagnostics;
use Date::Format;
use Encode qw(decode FB_CROAK);
use File::Basename;
use File::Temp ();
use Fcntl qw(LOCK_EX LOCK_NB O_RDWR O_WRONLY O_APPEND O_NOFOLLOW O_NONBLOCK O_CREAT O_EXCL S_ISREG);
use IO::Handle ();
use Getopt::Long;
use DBI;

# +---------------------------------------------------------------------------+
# !          SUBS                                                             !
# +---------------------------------------------------------------------------+

sub log_messageln;
sub log_message;
sub log_messageln_wots;
sub init_log;
sub dbConnect;
sub getNetworkInfos;
sub addIrcNetwork;
sub getIrcserversNetwork;
sub addIrcServer;
sub menuServers;
sub getIrcServerId;
sub writeNetworkToConf;
sub displayAll;

# +---------------------------------------------------------------------------+
# !          MAIN                                                             !
# +---------------------------------------------------------------------------+
my $CONN_SERVER_NETWORK;
my $CONN_SERVER_NETWORK_CLAUSE_FOUND;
my $MAIN_PROG_DDBNAME;
my $MAIN_PROG_DBUSER;
my $MAIN_PROG_DBPASS;
my $MAIN_PROG_DBHOST;
my $MAIN_PROG_DBPORT;
my $CONFIG_FILE;
my $CONFIG_LIST;
my $log_file = 'conf_servers.log';
my ($log_fh, $log_failed, $changes_possible);

# Check command line parameters
my $result = GetOptions (
        "conf=s" => \$CONFIG_FILE,
        "list" => \$CONFIG_LIST,
);

unless (defined($CONFIG_FILE) && ($CONFIG_FILE ne "")) {
	print STDERR "Usage: " . basename($0) . " --conf=<configuration_file> [--list]\n";
	exit 1;
}

# Identify the actual config before even the first log entry.
open my $config_in, '<:raw', $CONFIG_FILE or do {
	print STDERR "Could not open $CONFIG_FILE: $!\n";
	exit 2;
};
my @original = stat($config_in);
unless (@original) {
	print STDERR "Could not inspect $CONFIG_FILE: $!\n";
	exit 2;
}
init_log();
log_messageln("Get database connection settings");
if (!$CONFIG_LIST && (!-f $config_in || !-w $config_in || -l $CONFIG_FILE ||
                      $original[3] != 1 || $original[4] != $>)) {
	log_messageln("Cannot safely replace $CONFIG_FILE. Use a writable regular file without links owned by the current user.");
	exit 11;
}
# Match Mediabot::Conf's persistent writer lock. Keep the handle alive
# through the server menu even after rename replaces the config inode.
my $writer_lock;
unless ($CONFIG_LIST) {
	my $path = "$CONFIG_FILE.lock";
	unless (sysopen($writer_lock, $path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0600)
	        && flock($writer_lock, LOCK_EX | LOCK_NB)) {
		log_messageln("Cannot lock configuration $CONFIG_FILE: $!. Check for another writer and retry.");
		exit 11;
	}
	my @held = stat($writer_lock);
	my @named = lstat($path);
	unless (@held && @named && S_ISREG($held[2]) && $held[3] == 1 && $held[4] == $>
	        && $held[0] == $named[0] && $held[1] == $named[1]) {
		log_messageln("Unsafe configuration lock $path. Check ownership and links.");
		exit 11;
	}
	# A previous writer may have replaced the file between open and flock.
	my @current = lstat($CONFIG_FILE);
	unless (@current && $current[0] == $original[0] && $current[1] == $original[1]) {
		log_messageln("Configuration changed before locking. Reopen $CONFIG_FILE and retry.");
		exit 11;
	}
}
my @config_lines;
my $line;
while (defined($line = <$config_in>)) {
	push @config_lines, $line unless $CONFIG_LIST;
	my $terminated = chomp($line);
	if ( $line =~ /^CONN_SERVER_NETWORK=(.*)$/ ) {
		$CONN_SERVER_NETWORK = $1;
		$CONN_SERVER_NETWORK =~ s/\r\z// if $terminated;
		$CONN_SERVER_NETWORK_CLAUSE_FOUND = 1;
	}
	if ( $line =~ /^MAIN_PROG_DDBNAME=(.*)$/ ) {
		$MAIN_PROG_DDBNAME = $1;
	}
	if ( $line =~ /^MAIN_PROG_DBUSER=(.*)$/ ) {
		$MAIN_PROG_DBUSER = $1;
	}
	if ( $line =~ /^MAIN_PROG_DBPASS=(.*)$/ ) {
		$MAIN_PROG_DBPASS = $1;
	}
	if ( $line =~ /^MAIN_PROG_DBHOST=(.*)$/ ) {
		$MAIN_PROG_DBHOST = $1;
	}
	if ( $line =~ /^MAIN_PROG_DBPORT=(.*)$/ ) {
		$MAIN_PROG_DBPORT = $1;
	}
}
if ($config_in->error || ($CONFIG_LIST && !close $config_in)) {
	log_messageln("Could not finish reading $CONFIG_FILE: $!");
	exit 2;
}

unless (defined($MAIN_PROG_DDBNAME)) {
	log_messageln("MAIN_PROG_DDBNAME was not found in $CONFIG_FILE");
	exit 3;
}

unless (defined($MAIN_PROG_DBUSER)) {
	log_messageln("MAIN_PROG_DBUSER was not found in $CONFIG_FILE");
	exit 4;
}

unless (defined($MAIN_PROG_DBPASS)) {
	log_messageln("MAIN_PROG_DBPASS was not found in $CONFIG_FILE");
	exit 5;
}

unless (defined($MAIN_PROG_DBHOST)) {
	log_messageln("MAIN_PROG_DBHOST was not found in $CONFIG_FILE");
	exit 6;
}

unless (defined($MAIN_PROG_DBPORT)) {
	log_messageln("MAIN_PROG_DBPORT was not found in $CONFIG_FILE");
	exit 7;
}

unless (defined($CONN_SERVER_NETWORK_CLAUSE_FOUND) && $CONN_SERVER_NETWORK_CLAUSE_FOUND) {
	log_messageln("Clause CONN_SERVER_NETWORK=<network> not found in config file. Did you run ./configure without options before first use ?");
	exit 8;
}



# Establish a MySQL connection
log_messageln("Connect to database $MAIN_PROG_DDBNAME");
my $dbh = dbConnect($MAIN_PROG_DDBNAME,$MAIN_PROG_DBHOST,$MAIN_PROG_DBPORT,$MAIN_PROG_DBUSER,$MAIN_PROG_DBPASS);

if ( $CONFIG_LIST ) {
	displayAll($CONN_SERVER_NETWORK);
	log_messageln("------------------------------------------------------------");
	log_messageln("If your current network does not appear run ./configure -s to add it");
	exit 0;
}

my $id_network;
my $CONN_SERVER_NETWORK_OLD = $CONN_SERVER_NETWORK;
if (defined($CONN_SERVER_NETWORK) && ($CONN_SERVER_NETWORK ne "")) {
	my $display = valid_network_name($CONN_SERVER_NETWORK) ? $CONN_SERVER_NETWORK : '[invalid name]';
	log_messageln("Current defined network : $display");
	while (1) {
		my $answer = lc read_network_answer("Do you want to keep that network (y/n) [y] : ");
		if ($answer eq "n" || $answer eq "no") {
			my @selected = addIrcNetwork();
			next unless @selected;
			($id_network,$CONN_SERVER_NETWORK) = @selected;
			last;
		}
		unless ($answer eq "" || $answer eq "y" || $answer eq "yes") {
			log_messageln("Please answer y/yes or n/no. Press Enter to keep this network.");
			next;
		}
		log_messageln("Keeping $display, checking database");
		($id_network,$CONN_SERVER_NETWORK) = getNetworkInfos($CONN_SERVER_NETWORK);
		if (defined($id_network)) {
			log_messageln("Network $CONN_SERVER_NETWORK already exists in database (id_network : $id_network)");
		}
		else {
			($id_network, $CONN_SERVER_NETWORK) = insert_network($CONN_SERVER_NETWORK_OLD);
		}
		last;
	}
}
else {
	log_messageln("No current defined network");
	my @selected = addIrcNetwork();
	exit 2 unless @selected;
	($id_network,$CONN_SERVER_NETWORK) = @selected;
}

log_messageln("Going on with IRC Network $CONN_SERVER_NETWORK (id_network : $id_network)");
# Keep the original file until the final list is complete, even on EOF.
my $defer_switch = 0;
if (valid_network_name($CONN_SERVER_NETWORK_OLD) && $CONN_SERVER_NETWORK_OLD ne $CONN_SERVER_NETWORK) {
	# Compare IDs too: MariaDB can return a different spelling of the same network.
	$defer_switch = eval {
		$dbh->selectrow_array('SELECT EXISTS(SELECT 1 FROM NETWORK n JOIN SERVERS s ON s.id_network=n.id_network WHERE n.network_name=? AND n.id_network<>?)',
			undef, $CONN_SERVER_NETWORK_OLD, $id_network);
	};
	unless (defined($defer_switch) && $defer_switch =~ /\A[01]\z/) {
		log_messageln("Cannot check the previous IRC network. Configuration unchanged. Check MariaDB and retry.");
		exit 10;
	}
}
if ($defer_switch) {
	log_messageln("Network switch pending. Add a server if needed. The configuration will change on exit only if servers are listed.");
}
else {
	writeNetworkToConf($CONFIG_FILE,$CONN_SERVER_NETWORK);
}
getIrcserversNetwork($id_network);
my $sChoice = menuServers($id_network);
while ( $sChoice ne "q" ) {
	getIrcserversNetwork($id_network);
	$sChoice = menuServers($id_network);
}
log_messageln("---------------------------------------------------------------------");
my $server_count = getIrcserversNetwork($id_network);
verify_selected_network($id_network);
if ($defer_switch) {
	unless ($server_count) {
		log_messageln("Network not switched. $CONN_SERVER_NETWORK has no servers. Configuration unchanged. Run ./configure -s again with the same file, select $CONN_SERVER_NETWORK and choose (a)dd.");
		exit 0;
	}
	writeNetworkToConf($CONFIG_FILE,$CONN_SERVER_NETWORK);
}
my $label = $server_count == 1 ? 'server' : 'servers';
log_messageln("Configuration written for network $CONN_SERVER_NETWORK. Configured: $server_count IRC $label.");
unless ($server_count) {
	log_messageln("IRC setup incomplete. Run ./configure -s again with the same file, keep this network and choose (a)dd to add a server.");
}
log_messageln("---------------------------------------------------------------------");

# +---------------------------------------------------------------------------+
# !          SUBS                                                             !
# +---------------------------------------------------------------------------+
sub log_error {
	my ($operation) = @_;
	print STDERR "Could not $operation $log_file: $!\n";
	print STDERR "Changes may already be saved. Check the database and configuration before retrying.\n"
		if $changes_possible;
}

sub write_log {
	my ($text) = @_;
	local $SIG{XFSZ} = 'IGNORE';
	unless ((print {$log_fh} $text) && $log_fh->flush) {
		$log_failed = 1;
		log_error('write');
		exit 1;
	}
}

END {
	# Check both normal completion and early exits without masking an earlier failure.
	local $SIG{XFSZ} = 'IGNORE';
	if (defined($log_fh) && defined(fileno($log_fh)) && !close($log_fh) && !$log_failed) {
		log_error('close');
		$? ||= 1;
	}
}

sub unsafe_log {
	print STDERR "Unsafe conf_servers.log. Use a separate regular file owned by the current user without links.\n";
	exit 1;
}

sub init_log {
	my @prior = lstat($log_file);
	unsafe_log() if @prior && (!S_ISREG($prior[2]) || $prior[3] != 1 || $prior[4] != $>);
	my $flags = O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK;
	$flags |= O_CREAT | O_EXCL unless @prior;
	unless (sysopen($log_fh, $log_file, $flags, 0600)) {
		log_error('open');
		exit 1;
	}

	# A path check alone cannot establish what sysopen actually opened.
	my @opened = stat($log_fh);
	unsafe_log() unless @opened && S_ISREG($opened[2]) && $opened[3] == 1 && $opened[4] == $>;
	unsafe_log() if $opened[0] == $original[0] && $opened[1] == $original[1];
	unsafe_log() if @prior && ($opened[0] != $prior[0] || $opened[1] != $prior[1]);
	STDOUT->autoflush(1);
	write_log("+--------------------------------------------------------------------------------------------------+\n");
}

sub log_messageln {
	my ($sMsg) = @_;
	log_message("$sMsg\n") if defined($sMsg) && length($sMsg);
}

sub log_message {
	my ($sMsg) = @_;
	return unless defined($sMsg) && length($sMsg);
	my $text = time2str("[%d/%m/%Y %H:%M:%S]",time) . " $sMsg";
	write_log($text);
	print $text;
}

sub log_messageln_wots {
	my ($sMsg) = @_;
	return unless defined($sMsg) && length($sMsg);
	write_log("$sMsg\n");
	print "$sMsg\n";
}

sub dbConnect {
	my ($dbname,$dbhost,$dbport,$dbuser,$dbpasswd) = @_;
	$dbhost = 'localhost' unless defined($dbhost) && length($dbhost);
	$dbport = 3306 unless defined($dbport) && $dbport =~ /^\d+$/;
	my $tcp_host = ($dbhost eq 'localhost') ? '127.0.0.1' : $dbhost;
	my $connectionInfo="DBI:MariaDB:database=$dbname;host=$tcp_host;port=$dbport";
	my $dbh = eval {
		DBI->connect($connectionInfo, $dbuser, $dbpasswd, { RaiseError => 0, PrintError => 0 });
	};
	unless ($dbh) {
		# Driver messages can contain connection details. Keep only the numeric code.
		my $code = defined($DBI::err) ? $DBI::err : "";
		my $detail = $code =~ /\A[0-9]+\z/ ? " (DBI error $code)" : "";
		log_messageln("Database connection failed$detail. Check MariaDB and the configured credentials.");
		exit 9;
	}
	log_messageln("Connected to $dbname.");
	return $dbh;
}

sub valid_network_name {
	my ($name) = @_;
	return 0 unless defined $name;
	# STDIN and the config provide bytes. DBI may already return characters.
	# Decode only the local copy to count VARCHAR characters, preserving the original.
	unless (utf8::is_utf8($name)) {
		$name = eval { decode('UTF-8', $name, FB_CROAK) };
		return 0 unless defined $name;
	}
	return length($name) && length($name) <= 255
	    && $name !~ /\A\s|\s\z|[\p{Cc}\p{Zl}\p{Zp}]/u;
}

sub getNetworkInfos {
	my ($sNetworkParam) = @_;
	unless (valid_network_name($sNetworkParam)) {
		log_messageln("Invalid IRC network name. Use 1-255 UTF-8 characters without leading or trailing whitespace, control characters or line breaks.");
		exit 2;
	}
	my $sQuery = "SELECT id_network, network_name FROM NETWORK WHERE network_name = ?";
	my $sth = $dbh->prepare($sQuery);
	if ($sth && $sth->execute($sNetworkParam)) {
		my $ref = $sth->fetchrow_hashref();
		if ($ref && !valid_network_name($ref->{'network_name'})) {
			log_messageln("Invalid IRC network name returned by MariaDB. Check NETWORK before retrying.");
			exit 10;
		}
		return ($ref->{'id_network'}, $ref->{'network_name'}) if $ref;
		return (undef, undef) unless $sth->err;
	}

	# An unsuccessful lookup cannot establish that the network is absent.
	my $code = $sth ? $sth->err : $dbh->err;
	my $detail = defined($code) && $code =~ /\A[0-9]+\z/ ? " (DBI error $code)" : "";
	log_messageln("IRC network lookup failed$detail. No network added. Check MariaDB and retry.");
	exit 10;
}

# Accept LF and CRLF, but never treat a partial line at EOF as a reply.
sub read_server_line {
	my $line = <STDIN>;
	return undef unless defined($line) && $line =~ s/\r?\n\z//;
	return $line;
}

sub read_network_answer {
	my ($prompt) = @_;
	log_message($prompt);
	my $answer = read_server_line();
	unless (defined $answer) {
		log_messageln("Input closed before network selection. No changes made.");
		exit 2;
	}
	return $answer;
}

sub network_choices {
	# Count the non-NULL IDs so a network with no matching server shows zero.
	my $sth = $dbh->prepare(
		'SELECT n.id_network, n.network_name, COUNT(s.id_server) AS server_count '
		. 'FROM NETWORK n LEFT JOIN SERVERS s ON s.id_network=n.id_network '
		. 'GROUP BY n.id_network, n.network_name ORDER BY n.id_network'
	);
	unless ($sth && $sth->execute()) {
		fail_list_read("NETWORK", $sth ? $sth->err : $dbh->err);
	}
	my (@lines, %names);
	while (my $row = $sth->fetchrow_hashref()) {
		my ($id, $name) = @$row{qw(id_network network_name)};
		unless (valid_irc_id($id) && valid_network_name($name)) {
			log_messageln("Skipping an invalid IRC network entry.");
			next;
		}
		my $count = $row->{server_count};
		fail_list_read("NETWORK") unless defined($count) && $count =~ /\A[0-9]+\z/;
		$names{$id} = $name;
		# Compare the display copy with the raw UTF-8 bytes from the configuration.
		utf8::encode($name) if utf8::is_utf8($name);
		my $label = $count == 1 ? 'server' : 'servers';
		my $line = "  $id - $name ($count $label)";
		$line .= " [current]" if defined($CONN_SERVER_NETWORK) && $name eq $CONN_SERVER_NETWORK;
		$line .= " [incomplete]" if $count == 0;
		push @lines, $line;
	}
	check_list_fetch($sth, "NETWORK");
	log_messageln(@lines ? "Available IRC networks:" : "No selectable IRC networks. Enter a new name.");
	log_messageln_wots($_) for @lines;
	return \%names;
}

sub addIrcNetwork {
	my $names = network_choices();
	my $line;
	while (1) {
		$line = read_network_answer("Enter network name, /id NUMBER or /cancel (double / for literal commands) : ");
		next unless length $line;
		if ($line =~ m{\A[ \t]*/cancel[ \t]*\z}i) {
			log_messageln("Network selection cancelled. No changes made.");
			return ();
		}
		if ($line =~ m{\A[ \t]*/id(?:[ \t]|\z)}i) {
			my ($id) = $line =~ m{\A[ \t]*/id[ \t]+([0-9]+)[ \t]*\z}i;
			unless (valid_irc_id($id) && exists $names->{$id}) {
				log_messageln("Choose a listed network ID with /id NUMBER, or enter a network name.");
				next;
			}
			# The operator may have waited while another session renamed the network.
			verify_selected_network($id, $names->{$id});
			return ($id, $names->{$id});
		}
		last;
	}
	# Escape only names that would otherwise collide with a command.
	$line =~ s{\A/(?=/+(?:cancel\z|id(?:[ \t]|\z)))}{}i;
	my ($id_network,$sNetworkName) = getNetworkInfos($line);
	if (defined($id_network)) {
		log_messageln("Network $sNetworkName already exists in database (id_network : $id_network)");
	}
	else {
		($id_network, $sNetworkName) = insert_network($line);
	}
	return ($id_network,$sNetworkName);
}

sub valid_irc_id {
	my ($id) = @_;
	# Compare BIGINT UNSIGNED as decimal text to avoid rounding large IDs.
	return defined($id) && $id =~ /\A[1-9][0-9]{0,19}\z/
		&& (length($id) < 20 || $id le '18446744073709551615');
}

sub verify_selected_network {
	my ($id, $name) = @_;
	$name //= $CONN_SERVER_NETWORK;
	my $match = eval {
		$dbh->selectrow_array('SELECT COUNT(*) FROM NETWORK WHERE id_network=? AND BINARY network_name=?',
			undef, $id, $name);
	};
	return if defined($match) && $match eq '1';
	my $reason = defined($match) ? "Selected IRC network was renamed or removed." : "Cannot verify the selected IRC network.";
	log_messageln("$reason Run ./configure -s with the same file and select the network again.");
	exit 10;
}

sub insert_irc_row {
	my ($sql, @values) = @_;
	my ($error, $rows);
	my $id = eval {
		my $sth = $dbh->prepare($sql) or die;
		$changes_possible = 1;
		$rows = $sth->execute(@values);
		$error = $sth->err unless defined $rows;
		# DBI's zero-row result "0E0" is true in boolean context.
		die unless defined($rows) && $rows eq '1';
		$dbh->last_insert_id(undef, undef, undef, undef);
	};

	return (valid_irc_id($id) ? $id : undef, $error, $rows);
}

sub unconfirmed_insert {
	my ($table) = @_;
	# AutoCommit may already have saved the row. Never repeat the insert here.
	log_messageln("Cannot confirm $table insertion. The row may already exist. Check the database before retrying.");
	exit 10;
}

sub insert_network {
	my ($name) = @_;
	my ($id, $error) = insert_irc_row('INSERT INTO NETWORK (network_name) VALUES (?)', $name);
	if (defined $error && $error eq '1062') {
		# The unique index covers only 191 characters. Ask MariaDB to compare
		# the entire name under its collation before reusing a concurrent row.
		my ($existing, $stored) = getNetworkInfos($name);
		if (valid_irc_id($existing)) {
			log_messageln("Network $stored already exists in database (id_network : $existing)");
			return ($existing, $stored);
		}
	}
	unconfirmed_insert("NETWORK") unless defined $id;
	log_messageln("Added network $name in database (id_network : $id)");
	return ($id, $name);
}

# Coordinate all interactive writers, including those using different files.
sub lock_server_list {
	my ($id_network) = @_;
	my $key = "CONCAT('mediabot.servers.', DATABASE(), '.', ?)";
	my $locked = eval { $dbh->selectrow_array("SELECT GET_LOCK($key, 5)", undef, $id_network) };
	unless (defined($locked) && $locked eq '1') {
		log_messageln("Cannot lock IRC server list. No change made. Check MariaDB and retry.");
		exit 10;
	}

	return $key;
}

sub unlock_server_list {
	my ($key, $id_network) = @_;
	my $released = eval { $dbh->selectrow_array("SELECT RELEASE_LOCK($key)", undef, $id_network) };
	unless (defined($released) && $released eq '1') {
		log_messageln("Cannot confirm IRC lock release. Check the server list before retrying.");
		exit 10;
	}
}

sub addIrcServer {
	my ($id_network, $server_hostname) = @_;
	my $key = lock_server_list($id_network);
	my ($existing, $id_server, $insert_error, $rows);
	my $ok = eval {
		$existing = getIrcServerId($id_network, $server_hostname);
		# Test the stored spelling in the write itself, even under a case-insensitive collation.
		($id_server, $insert_error, $rows) = insert_irc_row(
			'INSERT INTO SERVERS (id_network,server_hostname) SELECT id_network, ? FROM NETWORK WHERE id_network=? AND BINARY network_name=?',
			$server_hostname, $id_network, $CONN_SERVER_NETWORK)
			unless defined $existing;
		1;
	};
	unlock_server_list($key, $id_network);
	unless ($ok) {
		log_messageln("IRC server lookup failed. No server added. Check MariaDB and retry.");
		exit 10;
	}
	if (defined $existing) {
		verify_selected_network($id_network);
		log_messageln("Server already exists (id_server : $existing)");
		return undef;
	}
	# A filtered-out INSERT returns zero affected rows. A concurrent delete can also fail the FK check.
	if ((defined($rows) && $rows eq '0E0') || (defined($insert_error) && $insert_error eq '1452')) {
		log_messageln("Selected IRC network was renamed or removed. No server added. Run ./configure -s with the same file and select the network again.");
		exit 10;
	}
	unconfirmed_insert("SERVERS") unless defined $id_server;
	log_messageln("IRC Server $server_hostname added in SERVERS table with id : $id_server");
	return $id_server;
}

sub getIrcServerId {
	my ($id_network, $hostname) = @_;
	# Input is validated. Compare every accepted decimal spelling (1-5 digits)
	# under the column collation, without rewriting the value used for INSERT.
	my ($host, $port) = split /:/, $hostname, 2;
	$port = 0 + ($port // 6667);
	my @variants = map { sprintf('%s:%0*d', $host, $_, $port) } length($port) .. 5;
	push @variants, $host if $port == 6667;
	my @names = ($hostname, grep { $_ ne $hostname && length($_) <= 255 } @variants);
	my $marks = join ', ', ('?') x @names;
	my $sth = $dbh->prepare("SELECT id_server FROM SERVERS WHERE id_network=? AND server_hostname IN ($marks) ORDER BY id_server LIMIT 1");
	if ($sth && $sth->execute($id_network, @names)) {
		my $row = $sth->fetchrow_hashref();
		return $row->{'id_server'} if $row && defined $row->{'id_server'};
		return undef unless $row || $sth->err;
	}

	die "server lookup failed\n";  # Caller releases the lock before reporting failure.
}

sub fail_list_read {
	my ($table, $code) = @_;
	my $detail = defined($code) && $code =~ /\A[0-9]+\z/ ? " (DBI error $code)" : "";
	log_messageln("Incomplete IRC list: failed to read $table$detail. Check MariaDB and retry.");
	exit 10;
}

sub check_list_fetch {
	my ($sth, $table) = @_;
	# DBI returns undef both at end of data and on a failed fetch.
	my $code = $sth->err;
	fail_list_read($table, $code) if $code;
}

sub getIrcserversNetwork {
	my ($id_network) = @_;
	my $sQuery = "SELECT id_server, server_hostname FROM SERVERS WHERE id_network=?";
	my $sth = $dbh->prepare($sQuery);
	unless ($sth && $sth->execute($id_network)) {
		log_messageln("Incomplete IRC list: failed to read SERVERS. Check MariaDB and retry.");
		exit 10;
	}
	my $count = 0;
	while (my $ref = $sth->fetchrow_hashref()) {
		log_messageln("Server id : " . $ref->{'id_server'} . "\t" . $ref->{'server_hostname'});
		$count++;
	}
	# A partial fetch cannot establish the final server count.
	check_list_fetch($sth, "SERVERS");
	log_messageln("No irc server found for this network") unless $count;
	return $count;
}

sub server_input_error {
	my ($input) = @_;
	return "Server entry exceeds 255 characters." if length($input) > 255;
	# The runtime splits on the first colon and defaults to port 6667.
	return "Enter the server hostname without a URL scheme or path." if $input =~ m{/};
	my ($host, $port) = split /:/, $input, 2;
	return "Enter a hostname or IPv4 address, optionally followed by :port."
		if !defined($host) || !length($host) || (defined($port) && $port =~ /:/);
	return "Port must be a decimal number from 1 to 65535."
		if defined($port) && ($port !~ /\A[0-9]{1,5}\z/ || $port < 1 || $port > 65535);

	$host =~ s/\.\z//;
	return "Host must contain 1 to 253 characters." unless length($host) && length($host) <= 253;
	my @labels = split /\./, $host, -1;
	for my $label (@labels) {
		# Preserve literal underscore and percent in legacy server names.
		return "Invalid host label. Use 1-63 characters without leading or trailing hyphens."
			unless $label =~ /\A(?!-)[A-Za-z0-9_%\-]{1,63}(?<!-)\z/;
	}
	if ($host =~ /\A[0-9.]+\z/ && @labels > 1) {
		return "Invalid IPv4 address. Use four decimal octets from 0 to 255."
			if @labels != 4 || grep { length($_) > 3 || $_ > 255 } @labels;
	}
	return;
}

sub remove_server {
	my ($id_network, $id_server) = @_;
	my $confirmed;
	while (1) {
		my $key = lock_server_list($id_network);
		# A single read gives the network count and the selected server, if present.
		my ($count, $host) = eval {
			$dbh->selectrow_array('SELECT COUNT(*), MAX(CASE WHEN id_server=? THEN server_hostname END) '
				. 'FROM SERVERS WHERE id_network=?', undef, $id_server, $id_network);
		};
		unless (defined $count) {
			unlock_server_list($key, $id_network);
			log_messageln("Cannot check server count. Nothing deleted. Check MariaDB and retry.");
			exit 10;
		}
		if (defined($confirmed) && (!defined($host) || $host ne $confirmed)) {
			unlock_server_list($key, $id_network);
			log_messageln("Server changed during confirmation. Nothing deleted. Check the server list.");
			exit 10;
		}
		if (!defined $host) {
			unlock_server_list($key, $id_network);
			verify_selected_network($id_network);
			log_messageln("Server id $id_server not found on this network. Nothing deleted.");
			return 0;
		}
		if ($count == 1 && !defined $confirmed) {
			# Never hold the database lock across a prompt. Recheck on confirmation.
			unlock_server_list($key, $id_network);
			verify_selected_network($id_network);
			log_messageln("Removing the last server $host from $CONN_SERVER_NETWORK prevents startup without a server override.");
			log_message("Remove server $id_server anyway? [y/N] ");
			my $answer = read_server_line();
			unless (defined($answer) && $answer =~ /\Ay\z/i) {
				log_messageln("Removal cancelled. Nothing deleted.");
				return 1;
			}
			$confirmed = $host;
			next;
		}

		my $rows = eval {
			my $sth = $dbh->prepare('DELETE FROM SERVERS WHERE id_server=? AND id_network=? '
				. 'AND EXISTS (SELECT 1 FROM NETWORK WHERE id_network=SERVERS.id_network AND BINARY network_name=?) '
				. 'AND BINARY server_hostname=?') or die;
			$sth->execute($id_server, $id_network, $CONN_SERVER_NETWORK, $host);
		};
		unlock_server_list($key, $id_network);
		if (defined($rows) && $rows eq '1') {
			log_messageln("Deleted server id : $id_server");
			return 1;
		}
		if (defined($rows) && $rows eq '0E0') {
			verify_selected_network($id_network);
			log_messageln("Server changed before deletion. Nothing deleted. Check the server list.");
			exit 10;
		}
		log_messageln("Could not confirm server deletion. Check the server list before retrying.");
		exit 10;
	}
}

sub menuServers {
	my ($id_network) = @_;
	my $sResponse;
	do {
		log_message("Choose what to do (a)dd, (r)emove or (q)uit [a] : ");
		$sResponse = read_server_line();
		return "q" unless defined $sResponse;
		$sResponse = "a" if $sResponse eq "";
		# Normalize only a single menu command. Whitespace alone is not Enter.
		$sResponse = lc($1) if $sResponse =~ /\A[ \t]*([aArRqQ])[ \t]*\z/;
	} until ($sResponse eq "a" || $sResponse eq "r" || $sResponse eq "q");
	if ( $sResponse eq "a" ) {
		while (1) {
			log_message("Enter server hostname (or hostname:port), /cancel to return to menu : ");
			my $hostname = read_server_line();
			return "q" unless defined $hostname;
			if ($hostname =~ m{\A[ \t]*/cancel[ \t]*\z}i) {
				log_messageln("Addition cancelled. No server added.");
				last;
			}
			my $error = server_input_error($hostname);
			if ($error) {
				log_messageln($error);
				next;
			}
			last if defined addIrcServer($id_network, $hostname);
		}
		return "a";
	}
	elsif ( $sResponse eq "r" ) {
		while (1) {
			log_message("Enter server id or (q)uit : ");
			my $id_server = read_server_line();
			return "q" unless defined $id_server;
			last if $id_server =~ /\A[ \t]*[qQ][ \t]*\z/;
			unless ($id_server =~ /\A[1-9][0-9]*\z/) {
				log_messageln("Enter a positive numeric server ID.");
				next;
			}

			last if remove_server($id_network, $id_server);
		}
		return "r";
	}
	else {
		return "q";
	}
}

sub writeNetworkToConf {
	my ($CONFIG_FILE, $sNetworkName) = @_;

	unless (defined($CONFIG_FILE) && $CONFIG_FILE ne '' && -f $CONFIG_FILE) {
		log_messageln("Could not write CONN_SERVER_NETWORK to config file: missing config file");
		exit 11;
	}

	unless (defined($sNetworkName) && $sNetworkName ne '') {
		log_messageln("Could not write CONN_SERVER_NETWORK to config file: missing network name");
		exit 11;
	}

	# Keep unrelated configuration bytes exactly as read.
	my @lines = @config_lines;
	utf8::encode($sNetworkName) if utf8::is_utf8($sNetworkName);
	my $updated = 0;

	for my $line (@lines) {
		if ($line =~ /^CONN_SERVER_NETWORK=/) {
			$line = "CONN_SERVER_NETWORK=$sNetworkName\n";
			$updated = 1;
			last;
		}
	}

	unless ($updated) {
		push @lines, "\n[connection]\n" unless grep { /^\[connection\]\s*$/ } @lines;
		push @lines, "CONN_SERVER_NETWORK=$sNetworkName\n";
	}

	my $saved = eval {
		# Convert file-size limits into a checked write error.
		local $SIG{XFSZ} = 'IGNORE';
		my $out = File::Temp->new(TEMPLATE => '.conf_servers.XXXXXXXX',
			DIR => dirname($CONFIG_FILE), UNLINK => 1);
		my $tmp = $out->filename;
		print {$out} @lines or die "write: $!\n";
		$out->flush && $out->sync or die "flush: $!\n";
		my @staged = stat($out);
		die "cannot inspect temporary file\n" unless @staged;
		if ($staged[5] != $original[5]) {
			chown -1, $original[5], $out or die "preserve group: $!\n";
		}
		chmod($original[2] & 0777, $out) or die "preserve permissions: $!\n";
		close $out or die "close: $!\n";
		# Compare the open original too: a same-size edit may share its timestamp.
		seek($config_in, 0, 0) or die "recheck: $!\n";
		for my $expected (@config_lines) {
			my $actual = <$config_in>;
			die "configuration changed during setup\n" unless defined($actual) && $actual eq $expected;
		}
		die "configuration changed during setup\n" if defined(readline $config_in) || $config_in->error;
		close $config_in or die "close original: $!\n";
		my @ready = lstat($tmp);
		die "temporary file changed during setup\n" unless @ready && $ready[3] == 1 &&
			$ready[0] == $staged[0] && $ready[1] == $staged[1] && $ready[7] == $staged[7];
		my @current = lstat($CONFIG_FILE);
		die "configuration changed during setup\n" unless @current &&
			!grep { $current[$_] != $original[$_] } (0, 1, 2, 3, 4, 5, 7, 9, 10);
		rename $tmp, $CONFIG_FILE or die "rename: $!\n";
		$changes_possible = 1;
		1;
	};
	unless ($saved) {
		my $error = $@;
		chomp $error;
		log_messageln("Could not save $CONFIG_FILE atomically: $error");
		exit 11;
	}

	log_messageln("Set CONN_SERVER_NETWORK to $sNetworkName in config file");
}

sub displayAll {
	my ($CONN_SERVER_NETWORK) = @_;
	my $has_network = defined($CONN_SERVER_NETWORK) && length($CONN_SERVER_NETWORK);
	unless ($has_network) {
		log_messageln("No current network set in $CONFIG_FILE ! Run ./configure -s to add one");
	}
	else {
		log_messageln("Current network set : $CONN_SERVER_NETWORK");
	}
	my $sQuery = "SELECT id_network, network_name FROM NETWORK";
	my $sth = $dbh->prepare($sQuery);
	unless ($sth && $sth->execute()) {
		# A failed prepare has no statement handle to report the error.
		fail_list_read("NETWORK", $sth ? $sth->err : $dbh->err);
	}
	else {
		while (my $ref = $sth->fetchrow_hashref()) {
			my $id_network = $ref->{'id_network'};
			my $sNetworkName = $ref->{'network_name'};
			log_messageln("------------------------------------------------------------");
			log_message("Network : $sNetworkName ");
			if ($has_network && $sNetworkName eq $CONN_SERVER_NETWORK) {
				log_messageln_wots(" <= Current network");
			}
			else {
				log_messageln_wots(" ");
			}
			unless (getIrcserversNetwork($id_network)) {
				log_messageln("No server defined for this network");
			}
		}
		check_list_fetch($sth, "NETWORK");
	}
}