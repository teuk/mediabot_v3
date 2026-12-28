#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use Cwd qw(abs_path);
use Fcntl qw(LOCK_EX LOCK_NB);

my $root = abs_path('.') || '.';
my $cpan_script = "$root/install/cpan_install.sh";
my $configure = "$root/configure";

ok(-f $cpan_script, 'cpan installer exists');
ok(-f $configure, 'configure exists');

my $cpan_src = do {
    open my $fh, '<', $cpan_script or die $!;
    local $/;
    <$fh>;
};
my $configure_src = do {
    open my $fh, '<', $configure or die $!;
    local $/;
    <$fh>;
};

like($cpan_src, qr/SCRIPT_DIR=.*BASH_SOURCE/, 'installer resolves its own directory');
like($cpan_src, qr/INSTALL_HELPER="\$SCRIPT_DIR\/install_perl_module\.sh"/, 'helper path is anchored to installer directory');
like($cpan_src, qr/SCRIPT_LOGFILE="\$SCRIPT_DIR\/cpan_install\.log"/, 'summary log path is anchored');
like($cpan_src, qr/CPAN_LOGFILE="\$SCRIPT_DIR\/cpan_install_details\.log"/, 'detail log path is anchored');
like($cpan_src, qr/wait_for_cmd "\$INSTALL_HELPER" "\$perl_module"/, 'module install invokes anchored helper');
unlike($cpan_src, qr/wait_for_cmd \.[\/]install_perl_module\.sh/, 'no caller-cwd helper path remains');
unlike($cpan_src, qr/\b(?:apt|apt-get|dpkg|dnf|yum)\b/, 'Perl installer does not use system packages');

for my $cmd (qw(cpan make gcc)) {
    like($configure_src, qr/need_cmd \Q$cmd\E\b/, "configure checks $cmd before fresh install");
}
like($configure_src, qr/command -v curl.*command -v wget/s, 'configure accepts curl or wget as download tool');

my $tmp = tempdir(CLEANUP => 1);
# Exercise the real quick wizard and its two helpers with local stand-ins.
{
    my $dir = "$tmp/quick";
    make_path("$dir/bin", "$dir/install", "$dir/tools");
    for my $file (qw(configure mediabot.sample.conf install/configure_config.pl
                     install/configure.pl)) {
        copy("$root/$file", "$dir/$file") or die $!;
        chmod 0755, "$dir/$file";
    }
    my $stub = sub {
        my ($path, $body) = @_;
        open my $fh, '>', "$dir/$path" or die $!;
        print {$fh} $body;
        close $fh or die $!;
        chmod 0755, "$dir/$path";
    };
    make_path("$dir/Mediabot/IRC", "$dir/Mediabot/Channel");
    $stub->('mediabot.pl', <<'BOT');
BEGIN { die "quick setup must not run the bot" }
use Mediabot::Conf;
use Mediabot::IRC::Recovery ();
use External::Missing;
require Mediabot::IRC::OutputRules;
eval { require Mediabot::Update; };
# use Mediabot::Comment;
__DATA__
use Mediabot::Data;
BOT
    $stub->('Mediabot/IRC/OutputRules.pm', 'use Mediabot::Channel::FloodRules ();');
    $stub->('Mediabot/Channel/FloodRules.pm', 'die "do not load FloodRules";');
    $stub->('Mediabot/Conf.pm', 'die "do not load Conf";');
    $stub->('Mediabot/IRC/Recovery.pm', <<'MODULE');
=head1 EXAMPLE
use Mediabot::Example;
=cut
use Mediabot::IRC::JoinSchedule ();
use Mediabot::IRC::Timer;
MODULE
    $stub->('Mediabot/IRC/JoinSchedule.pm', 'use Mediabot::IRC::Timer qw(countdown);');
    $stub->('Mediabot/IRC/Timer.pm', 'use Mediabot::IRC::Recovery;');
    my $schema_sql = <<'SQL';
CREATE TABLE NETWORK (
    id_network INT AUTO_INCREMENT,
    network_name VARCHAR(255),
    PRIMARY KEY (id_network)
) ENGINE=InnoDB;
CREATE TABLE `SERVERS` (
    id_server INT auto_increment,
    id_network INT,
    `server_hostname` VARCHAR(255),
    PRIMARY KEY (`id_server`)
) ENGINE=InnoDB;
CREATE TABLE CHANNEL (
    id_channel INT AUTO_INCREMENT,
    name VARCHAR(255),
    description VARCHAR(255),
    `key` VARCHAR(255),
    chanmode VARCHAR(255),
    auto_join INT,
    PRIMARY KEY (id_channel),
    KEY idx_name (name)
) ENGINE=InnoDB;
COMMIT;
-- END OF SCHEMA
SQL
    local $ENV{MB87_SCHEMA} = $schema_sql;
    chomp $ENV{MB87_SCHEMA};
    $stub->('install/mediabot.sql', $schema_sql);
    $stub->('tools/check_schema_drift.pl', 'exit ($ENV{MB53_DRIFT} || 0);');
    for my $tool (qw(bin/cpan bin/make bin/gcc bin/mariadb_config bin/curl install/cpan_install.sh install/install_perl_module.sh)) {
        $stub->($tool, "#!/bin/sh\nexit 0\n");
    }
    $stub->('bin/id', '#!/bin/sh' . "\n" . 'echo "${MB51_UID:-1000}"');
    $stub->('bin/sudo', <<'SH');
#!/bin/sh
echo sudo >> "$MB51_DIR/events"
if [ "${MB53_STOP:-0}" = 1 ] && [ "$1" = "$MB51_DIR/install/cpan_install.sh" ]; then exit 47; fi
MB51_UID=0 exec "$@"
SH
    $stub->('bin/mysql', <<'SH');
#!/bin/sh
case "$*" in
    *information_schema*)
        if [ "${MB86_CUT:-}" = yes ]; then echo "SELECT 1;" > "$MB51_DIR/install/mediabot.sql"; fi
        echo "$MB51_BUSY"; exit 0 ;;
    *--execute*) exit 0 ;;
esac
sql=$(cat)
case "$sql" in
    "$MB87_SCHEMA")
        case "${MB60_COLLISION:-}" in
            file) printf 'keep me\n' > "$MB51_DIR/run/file.conf.quick-resume" ;;
            link) ln -s absent "$MB51_DIR/run/link.conf.quick-resume" ;;
        esac
        exit "${MB59_IMPORT_RC:-0}" ;;
    *DROP*|*ALTER*) echo unexpected >> "$MB51_DIR/events"; exit 9 ;;
    *"CREATE DATABASE"*)
        if [ "${MB86_CUT:-}" = replace ]; then echo "SELECT 2;" > "$MB51_DIR/install/mediabot.sql"; fi
        echo create >> "$MB51_DIR/events"; exit "${MB51_RC:-0}" ;;
    *) exit 88 ;;
esac
SH
    $stub->('bin/DBI.pm', <<'PERL');
package DBI;
sub available_drivers { 'MariaDB' }
sub connect { bless {}, 'DBI' }
sub do { 1 }
sub break_irc_log {
    require POSIX;
    for my $path (glob '/proc/self/fd/*') {
        next unless (readlink($path) // '') eq "$ENV{MB51_DIR}/install/configure.log";
        my ($fd) = $path =~ m{/(\d+)$};
        open my $full, '>', '/dev/full' or die $!;
        POSIX::dup2(fileno($full), $fd) == $fd or die $!;
        return;
    }
    die "IRC log descriptor missing";
}
sub begin_work {
    die "sensitive driver detail\n" if ($ENV{MB98_BEGIN} // '') eq 'exception';
    return 0 if ($ENV{MB98_BEGIN} // '') eq 'false';
    break_irc_log() if ($ENV{MB72_LOG} // '') =~ /^(before|rollback)$/;
    return 1;
}
sub err { 1234 }
sub rollback {
    warn "rollback attempt\n" if $ENV{MB96_SQL};
    die "fixture rollback refused" if ($ENV{MB72_LOG} // '') eq 'rollback' || $ENV{MB95_FAIL};
    warn "fixture rollback\n";
    return 1;
}
sub selectall_arrayref {
    die "unexpected metadata query" unless $_[1] =~ /information_schema\.TABLES/;
    return [map { [$_, ($_ eq ($ENV{MB93_ENGINE} // '') ? 'MyISAM' : 'InnoDB')] }
            qw(NETWORK SERVERS CHANNEL)];
}
sub selectrow_array {
    my ($db, $sql, undef, $network, $server, $channel) = @_;
    return undef if ($ENV{MB99_READ} // '') eq 'missing' && $sql =~ /^SELECT EXISTS/;
    return $ENV{MB53_CONFLICT} || $ENV{MB94_SAVED} || 0 if $sql =~ /^SELECT EXISTS/;
    die "unexpected verification query" unless $sql =~ /JOIN SERVERS USING/ && $sql =~ /BINARY name/;
    return '0E0' if ($ENV{MB99_READ} // '') eq 'invalid';
    return 0 if $ENV{MB53_CONFLICT};
    return 1 if $ENV{MB94_SAVED};
    return $db->{NETWORK}[0] eq $network && $db->{SERVERS}[1] eq $server
        && $db->{CHANNEL}[0] eq $channel ? 1 : 0;
}
sub prepare { bless { Database => $_[0], query => $_[1] }, 'DBI' }
sub fetchrow_hashref { return }
sub execute {
    my ($self, @values) = @_;
    die "sensitive SQL values\n" if $ENV{MB96_SQL} && $self->{query} =~ /^INSERT INTO SERVERS/;
    if ($self->{query} =~ /^INSERT INTO (\w+)/) {
        $values[0] = '#wrong' if $ENV{MB94_CHANGE} && $1 eq 'CHANNEL';
        $self->{Database}{$1} = [@values];
        open my $fh, '>>', "$ENV{MB51_DIR}/events" or die $!;
        print {$fh} "$1 @values\n";
        close $fh;
    }
    return 1;
}
sub last_insert_id {
    die "unexpected server ID lookup" if $_[0]{SERVERS};
    return 1 unless defined $ENV{MB2100_ID};
    return undef if $ENV{MB2100_ID} eq 'missing';
    return $ENV{MB2100_ID};
}
sub commit {
    warn "unexpected commit\n" if $ENV{MB98_BEGIN} || $ENV{MB99_READ} || defined $ENV{MB2100_ID};
    die "lost connection with sensitive detail\n" if ($ENV{MB97_COMMIT} // '') eq 'lost';
    return 0 if ($ENV{MB97_COMMIT} // '') eq 'false';
    warn "unexpected commit\n" if $ENV{MB94_CHANGE} || $ENV{MB96_SQL};
    if ($ENV{MB72_LOG}) {
        warn "fixture commit\n";
        break_irc_log() if $ENV{MB72_LOG} eq 'after';
    }
    if (my $path = $ENV{MB61_SWAP}) {
        open my $fh, '>', "$path.new" or die $!;
        print {$fh} "replacement\n";
        close $fh or die $!;
        rename "$path.new", $path or die $!;
    }
    return 1;
}
sub disconnect { 1 }
1;
PERL
    local $ENV{MB51_DIR} = $dir;
    local $ENV{MB51_UID} = 1000;
    local $ENV{PATH} = "$dir/bin:$ENV{PATH}";
    local $ENV{PERL5LIB} = "$dir/bin";
    local $ENV{MB51_BUSY} = 0;
    local $ENV{MB51_RC} = 0;
    my $run = 'bash "$MB51_DIR/configure" --quick';
    {
        local $ENV{MB51_BUSY} = 1; # prevent provisioning even if the guard regresses
        for my $file (qw(mediabot.pl install/mediabot.sql install/configure.pl tools/check_schema_drift.pl
                         install/cpan_install.sh install/install_perl_module.sh)) {
            my $path = "$dir/$file";
            rename $path, "$path.saved" or die $!;
            mkdir $path or die $! if $file eq 'install/mediabot.sql';
            my $check = qx{$run --check </dev/null 2>&1};
            isnt($?, 0, "reject incomplete archive: $file");
            like($check, qr/\Q$file\E/, 'identify the file to restore');
            if ($file eq 'mediabot.pl') {
                my $real = qx{$run </dev/null 2>&1};
                is($?, 1 << 8, 'missing bot stops quick setup before questions');
                like($real, qr/mediabot\.pl/, 'identify missing bot in real setup');
                unlike($real, qr/IRC server hostname/, 'no prompts for an incomplete installation');
            }
            rmdir $path or die $! if -d $path;
            rename "$path.saved", $path or die $!;
        }
        {
            my @paths = map { "$dir/Mediabot/$_.pm" } qw(Conf IRC/Recovery);
            rename $_, "$_.saved" or die $! for @paths;
            for my $mode ('--check', '') {
                my $out = qx{$run $mode </dev/null 2>&1};
                is($?, 1 << 8, 'incomplete module tree blocks quick setup');
                like($out, qr{Mediabot/Conf\.pm.*Mediabot/IRC/Recovery\.pm}s, 'list all missing direct imports');
                unlike($out, qr/Prerequisites OK|IRC server hostname|External|Comment|Data/, 'no prompts or unrelated dependencies');
            }
            rename "$_.saved", $_ or die $! for @paths;
        }
        {
            my $timer = "$dir/Mediabot/IRC/Timer.pm";
            rename $timer, "$timer.saved" or die $!;
            for my $mode ('--check', '') {
                my $out = qx{$run $mode </dev/null 2>&1};
                is($?, 1 << 8, 'missing indirect import stops quick setup');
                is(() = $out =~ m{Mediabot/IRC/Timer\.pm}g, 1, 'report shared dependency once');
                unlike($out, qr/Example|Prerequisites OK|IRC server hostname/, 'ignore POD and stop before prompts');
            }
            rename "$timer.saved", $timer or die $!;
        }
        for my $file (qw(Mediabot/IRC/OutputRules.pm Mediabot/Channel/FloodRules.pm)) {
            my $path = "$dir/$file";
            rename $path, "$path.saved" or die $!;
            for my $mode ('--check', '') {
                my $out = qx{$run $mode </dev/null 2>&1};
                is($?, 1 << 8, 'missing startup dependency stops quick setup');
                like($out, qr/\Q$file\E/, 'name missing startup file');
                unlike($out, qr/Update\.pm|Prerequisites OK|IRC server hostname/, 'skip optional require and stop before prompts');
            }
            rename "$path.saved", $path or die $!;
        }
        {
            my $file = 'Mediabot/Conf.pm';
            rename "$dir/$file", "$dir/$file.saved" or die $!;
            for my $body (" \t\r\n", "# header only\n", "=head1 Intro\n\n1;\n\n=cut\n__DATA__\n1;\n") {
                $stub->($file, $body);
                my $check = qx{$run --check </dev/null 2>&1};
                is($?, 1 << 8, 'nonempty module without code blocks preview');
                like($check, qr/\Q$file\E \(no code found\)/, 'identify code-free module');
            }
            rename "$dir/$file.saved", "$dir/$file" or die $!;
        }
        {
            my $file = 'Mediabot/Conf.pm';
            rename "$dir/$file", "$dir/$file.saved" or die $!;
            my $block = "<<<<<<< HEAD\r\n1;\r\n=======\r\n2;\r\n>>>>>>> topic\r\n";
            $stub->($file, "package Mediabot::Conf;\n$block");
            for my $mode ('--check', '') {
                my $out = qx{$run $mode </dev/null 2>&1};
                is($?, 1 << 8, 'unresolved conflict stops quick setup');
                like($out, qr/\Q$file\E:2 \(unresolved Git conflict\)/, 'show opening line');
                unlike($out, qr/Prerequisites OK|IRC server hostname|topic/, 'no prompts or conflict contents');
            }
            $stub->($file, "=head1 Sample\n$block\n=cut\n1;\n__DATA__\n$block");
            my $out = qx{$run --check </dev/null 2>&1};
            is($?, 0, 'ignore markers in documentation and data') or diag $out;
            rename "$dir/$file.saved", "$dir/$file" or die $!;
        }
        for my $cut ("SELECT 1;\n", "COMMIT;\n", "SELECT 1;\n-- END OF SCHEMA\n") {
            $stub->('install/mediabot.sql', $cut);
            my $out = qx{$run --check </dev/null 2>&1};
            isnt($?, 0, 'reject incomplete SQL footer');
            like($out, qr/Incomplete .*mediabot\.sql/, 'identify truncated schema');
            unlike($out, qr/Prerequisites OK/, 'no false ready message');
        }
        for my $table (qw(NETWORK SERVERS CHANNEL)) {
            my $broken = $schema_sql;
            $broken =~ s/^CREATE TABLE `?\Q$table\E`? .*$/-- $&/m;
            $broken = "/*\nCREATE TABLE $table (id INT);\n*/\nCREATE TABLE ${table}_LOG (id INT);\n" . $broken;
            $stub->('install/mediabot.sql', $broken);
            my $out = qx{$run --check </dev/null 2>&1};
            isnt($?, 0, "missing $table blocks preview despite intact footer");
            like($out, qr/Missing IRC table declarations: \Q$table\E\./, 'identify exact missing table');
        }
        my $missing = qx{$run </dev/null 2>&1};
        like($missing, qr/Missing IRC table declarations: CHANNEL/, 'real setup checks the same schema');
        unlike($missing, qr/IRC server hostname/, 'stop before prompts');
        for my $field (qw(NETWORK.id_network NETWORK.network_name SERVERS.id_server SERVERS.id_network SERVERS.server_hostname
                          CHANNEL.id_channel CHANNEL.name CHANNEL.description CHANNEL.key CHANNEL.chanmode CHANNEL.auto_join)) {
            my ($table, $column) = split /\./, $field;
            my $broken = $schema_sql;
            $broken =~ s/(CREATE TABLE `?\Q$table\E`? \(\n.*?)(^    `?\Q$column\E`? )/$1-- $2/ms;
            $stub->('install/mediabot.sql', $broken);
            my $out = qx{$run --check </dev/null 2>&1};
            like($out, qr/Missing IRC columns: \Q$field\E\./, "identify missing $field in its own table");
        }
        my $bad_column = qx{$run </dev/null 2>&1};
        isnt($?, 0, 'missing column blocks installation');
        like($bad_column, qr/Missing IRC columns: CHANNEL\.auto_join/, 'name missing field during installation');
        unlike($bad_column, qr/IRC server hostname/, 'stop before prompting for IRC settings');
        for my $field (qw(NETWORK.id_network SERVERS.id_server CHANNEL.id_channel)) {
            my ($column) = $field =~ /\.(\w+)$/;
            my $broken = $schema_sql;
            $broken =~ s/($column INT) AUTO_INCREMENT/$1 COMMENT 'AUTO_INCREMENT' \/\* AUTO_INCREMENT *\//i;
            $stub->('install/mediabot.sql', $broken);
            my $out = qx{$run --check </dev/null 2>&1};
            isnt($?, 0, "reject missing AUTO_INCREMENT on $field");
            like($out, qr/Missing AUTO_INCREMENT: \Q$field\E\./, 'ignore comments and other tables');
        }
        my $bad_id = qx{$run </dev/null 2>&1};
        like($bad_id, qr/Missing AUTO_INCREMENT: CHANNEL\.id_channel/, 'real setup checks generated IDs');
        unlike($bad_id, qr/IRC server hostname/, 'stop before prompts for missing ID generation');
        for my $field (qw(NETWORK.id_network SERVERS.id_server CHANNEL.id_channel)) {
            my ($column) = $field =~ /\.(\w+)$/;
            my $broken = $schema_sql;
            $broken =~ s/^(    PRIMARY KEY \(`?$column`?\))/-- $1/m;
            $stub->('install/mediabot.sql', $broken);
            my $out = qx{$run --check </dev/null 2>&1};
            isnt($?, 0, "missing primary key blocks preview for $field");
            like($out, qr/single-column PRIMARY KEY: \Q$field\E\./, 'identify the table and expected ID');
        }
        for my $key ('PRIMARY KEY (id_network)', 'PRIMARY KEY (id_server, id_network)', 'KEY (id_server)') {
            my $broken = $schema_sql;
            $broken =~ s/PRIMARY KEY \(`id_server`\)/$key/;
            $stub->('install/mediabot.sql', $broken);
            my $out = qx{$run </dev/null 2>&1};
            like($out, qr/PRIMARY KEY: SERVERS\.id_server/, "reject $key on SERVERS before setup");
            unlike($out, qr/IRC server hostname/, 'stop before prompts');
        }
        my $inline = $schema_sql;
        $inline =~ s/id_server INT auto_increment,/id_server INT auto_increment primary key,/;
        $inline =~ s/,\n    PRIMARY KEY \(`id_server`\)//;
        $stub->('install/mediabot.sql', $inline);
        my $out_inline = qx{$run --check </dev/null 2>&1};
        is($?, 0, 'accept an inline primary key') or diag $out_inline;
        for my $table (qw(NETWORK SERVERS CHANNEL)) {
            my $broken = $schema_sql;
            $broken =~ s/(CREATE TABLE `?\Q$table\E`? \(.*?\) ENGINE=)InnoDB/${1}MyISAM COMMENT='ENGINE=InnoDB'/s;
            $stub->('install/mediabot.sql', $broken);
            my $out = qx{$run --check </dev/null 2>&1};
            isnt($?, 0, "reject MyISAM on $table");
            like($out, qr/Expected ENGINE=InnoDB for \Q$table\E\./, 'name affected IRC table');
        }
        my $boundary = $schema_sql;
        for my $spec ([network_name => 253], [server_hostname => 253], [name => 64],
                      [description => 7], [chanmode => 4]) {
            my ($column, $min) = @$spec;
            my $short = $min - 1;
            my $broken = $schema_sql;
            $broken =~ s/^(    `?$column`? )VARCHAR\(255\)/${1}VARCHAR($short)/m;
            $stub->('install/mediabot.sql', $broken);
            my $out = qx{$run --check </dev/null 2>&1};
            isnt($?, 0, "reject short $column");
            like($out, qr/\.$column \(need at least $min characters\)/, 'report required capacity');
            $boundary =~ s/^(    `?$column`? )VARCHAR\(255\)/${1}varchar ($min)/m;
        }
        $stub->('install/mediabot.sql', $boundary);
        my $valid = qx{$run --check </dev/null 2>&1};
        is($?, 0, 'exact capacities accepted') or diag $valid;
        $boundary =~ s/chanmode varchar \(4\)/chanmode INT/;
        $stub->('install/mediabot.sql', $boundary);
        my $wrong = qx{$run </dev/null 2>&1};
        like($wrong, qr/CHANNEL\.chanmode .*need at least 4/, 'reject numeric modes before installation');
        unlike($wrong, qr/IRC server hostname/, 'stop before prompts');
        for my $attr ('DEFAULT NULL', 'null default (null)', "COMMENT 'NOT NULL DEFAULT 0'",
                      "COMMENT 'label' NOT NULL", 'NOT NULL', "DEFAULT ''", "DEFAULT 'NULL'", "DEFAULT 'private-value'") {
            my $sql = $schema_sql;
            $sql =~ s/(`key` VARCHAR\(255\))/$1 $attr/;
            $stub->('install/mediabot.sql', $sql);
            my $out = qx{$run --check </dev/null 2>&1};
            if ($attr =~ /^(?:NOT|DEFAULT '|COMMENT 'label')/) {
                isnt($?, 0, 'reject channel key incompatible with recovery');
                like($out, qr/CHANNEL\.key must allow NULL and default to NULL/, 'explain required key semantics');
                unlike($out, qr/Prerequisites OK|private-value/, 'no success or key disclosure');
            } else {
                is($?, 0, 'accept nullable key with SQL NULL default') or diag $out;
            }
        }
        my $bad_key = qx{$run </dev/null 2>&1};
        like($bad_key, qr/CHANNEL\.key must allow NULL/, 'real quick setup checks channel key');
        unlike($bad_key, qr/IRC server hostname/, 'stop before prompts for incompatible key');
        $stub->('install/mediabot.sql', $schema_sql);
        chmod 0600, "$dir/install/cpan_install.sh" or die $!;
        my $out = qx{printf '%s\\n' '' '' '' y | $run 2>&1};
        like($out, qr/cpan_install\.sh/, 'real quick setup checks executable permissions');
        ok(!-e "$dir/events" && !-e "$dir/mediabot.conf" && !-e "$dir/configure.log",
            'broken installer stops before sudo, log and configuration');
        chmod 0755, "$dir/install/cpan_install.sh" or die $!;
    }
    {
        local $ENV{MB51_BUSY} = 1;
        $stub->('blocked', "keep\n");
        make_path("$dir/bad-run", "$dir/bad-backup", "$dir/linked", "$dir/target");
        symlink '../target', "$dir/linked/run" or die $!;
        $stub->('bad-run/run', "keep\n");
        symlink 'missing', "$dir/bad-backup/config-backups" or die $!;
        for my $dest (qw(blocked/sub/bot.conf bad-run/bot.conf bad-backup/bot.conf linked/bot.conf new/run new/config-backups)) {
            local $ENV{MB67_DEST} = "$dir/$dest";
            my $check = qx{$run --check -c "\$MB67_DEST" </dev/null 2>&1};
            isnt($?, 0, "reject blocked quick destination $dest");
            unlike($check, qr/Prerequisites OK/, 'no false preview success');
            my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB67_DEST" 2>&1};
            like($out, qr/ERROR: .*directory/i, 'explain the directory conflict');
            unlike($out, qr/IRC server hostname/, 'stop before the first question');
        }
        ok(!-e "$dir/events" && !-e "$dir/configure.log", 'no sudo or log on directory conflicts');
        my $fresh = qx{$run --check -c "$dir/new/nested/bot.conf" </dev/null 2>&1};
        is($?, 0, 'allow creatable nested destination') or diag $fresh;
        ok(!-e "$dir/new", 'preview does not create missing directories');
    }
    {
        symlink "$dir/install", "$dir/installer-alias" or die $!;
        for my $dest (qw(configure.log install/configure.log installer-alias/cpan_install.log
                         install/cpan_install_details.log nested/mediabot.pid nested/mediabot.log)) {
            local $ENV{MB68_DEST} = "$dir/$dest";
            my $check = qx{$run --check -c "\$MB68_DEST" </dev/null 2>&1};
            isnt($?, 0, "reject output collision $dest");
            like($check, qr/Configuration path conflicts/, 'explain filename conflict');
        }
        my $db = qx{bash "$dir/configure" --check -c "$dir/db_install.log" </dev/null 2>&1};
        like($db, qr/Configuration path conflicts/, 'classic database installer reserves its own log');
        my $skip = qx{bash "$dir/configure" --check --skip-db -c "$dir/db_install.log" </dev/null 2>&1};
        is($?, 0, 'skip-db leaves unused database log available') or diag $skip;
        my $real = qx{$run -c "$dir/./configure.log" </dev/null 2>&1};
        unlike($real, qr/IRC server hostname/, 'catch log alias before prompts');
        my $allowed = qx{$run --check -c "$dir/target/configure.log" </dev/null 2>&1};
        is($?, 0, 'allow unrelated file with the same basename');
        ok(!-e "$dir/configure.log" && !-e "$dir/events", 'no side effects on conflicts');
    }
    {
        $stub->('keep.txt', "untouched\n");
        for my $log (qw(configure.log install/configure.log)) {
            my $path = "$dir/$log";
            $stub->($log, "previous log\n");
            chmod 0400, $path or die $!;
            if (!-w $path) {
                my $readonly = qx{$run --check </dev/null 2>&1};
                isnt($?, 0, "reject read-only $log");
                like($readonly, qr/\Q$path\E/, 'name read-only log');
            }
            chmod 0600, $path or die $!;
            my $valid = qx{$run --check </dev/null 2>&1};
            is($?, 0, "accept writable $log") or diag $valid;
            open my $kept, '<', $path or die $!;
            is(scalar <$kept>, "previous log\n", 'preview preserves existing log');
            close $kept;
            unlink $path or die $!;
            for my $kind (qw(directory symlink hardlink)) {
                mkdir $path or die $! if $kind eq 'directory';
                symlink "$dir/keep.txt", $path or die $! if $kind eq 'symlink';
                link "$dir/keep.txt", $path or die $! if $kind eq 'hardlink';
                my $check = qx{$run --check </dev/null 2>&1};
                isnt($?, 0, "reject $kind at $log");
                like($check, qr/\Q$path\E/, 'identify blocked log');
                my $out = qx{$run </dev/null 2>&1};
                unlike($out, qr/IRC server hostname/, 'stop before prompting');
                if (-d $path) { rmdir $path or die $! }
                else { unlink $path or die $! }
            }
        }
        ok(!-e "$dir/events" && !-e "$dir/mediabot.conf", 'no sudo or configuration on log conflicts');
    }
    {
        for my $args ("-c", "-c ''", "--config --quick", "-c 'test.conf\n'") {
            my $out = qx{$run --check $args </dev/null 2>&1};
            is($?, 2 << 8, 'reject missing or ambiguous configuration path');
            like($out, qr/requires a file path|control characters/, 'explain the path error');
            unlike($out, qr/Prerequisites OK|Continue in Bash|unbound variable/, 'no misleading preview');
        }
        my $resume = qx{bash "\$MB51_DIR/configure" --resume --config '' </dev/null 2>&1};
        is($?, 2 << 8, 'empty resume path cannot select the default checkpoint');
        my $dash = qx{$run --check -c ./-name.conf </dev/null 2>&1};
        is($?, 0, 'allow explicitly qualified dash-prefixed filename') or diag $dash;
        like($dash, qr{Config: .*?/-name\.conf}, 'keep dash-prefixed filename');
        ok(!-e "$dir/events" && !-e "$dir/configure.log" && !-e "$dir/mediabot.conf",
            'path validation precedes setup and logging');
    }
    {
        $stub->('install/conf_servers.pl', <<'LEGACY');
#!/usr/bin/perl
print "legacy invoked: @ARGV\n";
exit($ENV{MB2108_RC} // 0);
LEGACY
        chmod 0644, "$dir/install/conf_servers.pl" or die $!;
        $stub->('--check', 'fixture');
        for my $args ("-s", "-s '' --check --sync-only", "-s --check", "-s './--check\n'") {
            my $out = qx{cd "\$MB51_DIR" && bash ./configure $args </dev/null 2>&1};
            is($?, 2 << 8, 'reject invalid legacy configuration argument');
            unlike($out, qr/legacy invoked|Prerequisites OK/, 'no legacy dispatch or fallback');
        }
        for my $args ('--check --quick -c first.conf --config second.conf',
                      '--resume --config first.conf -c second.conf',
                      '-s mediabot.sample.conf -s ./--check -l',
                      '-c first.conf -s ./--check', '-s ./--check --config ./--check') {
            my $out = qx{cd "\$MB51_DIR" && bash ./configure $args </dev/null 2>&1};
            is($?, 2 << 8, "reject conflicting selection: $args");
            like($out, qr/Conflicting configuration paths|Cannot combine -s/, 'explain the conflict');
            unlike($out, qr/legacy invoked|Prerequisites OK/, 'no dispatch or silent selection');
        }
        for my $args ('-s mediabot.sample.conf --skip-db',
                      '--sync-only -s mediabot.sample.conf',
                      '-s mediabot.sample.conf -l --drift-only') {
            my $out = qx{cd "\$MB51_DIR" && bash ./configure $args </dev/null 2>&1};
            is($?, 2 << 8, "reject incompatible legacy workflow: $args");
            like($out, qr/-s requires database access.*Use -c/, 'explain how to select the intended workflow');
            unlike($out, qr/legacy invoked/, 'stop before the legacy database connection');
        }
        my $same = qx{$run --check --config first.conf -c first.conf 2>&1};
        is($?, 0, 'allow repeated identical paths across aliases') or diag $same;
        my $repeat = qx{cd "\$MB51_DIR" && bash ./configure -s ./--check -s ./--check -l 2>&1};
        is($?, 0, 'allow repeated identical legacy paths') or diag $repeat;
        ok(!-e "$dir/events" && !-e "$dir/configure.log", 'no provisioning or wizard log on conflict');
        my $list = qx{cd "\$MB51_DIR" && bash ./configure -s ./--check -l 2>&1};
        is($?, 0, 'allow qualified legacy filename starting with a dash');
        like($list, qr{legacy invoked: --conf=\Q$dir/./--check\E --list}, 'preserve legacy list arguments');
        local $ENV{MB2108_RC} = 42;
        my $edit = qx{cd "\$MB51_DIR" && bash ./configure -s ./--check 2>&1};
        is($?, 42 << 8, 'propagate legacy helper exit status');
        like($edit, qr{legacy invoked: --conf=\Q$dir/./--check\E$}, 'omit list flag in edit mode');
        $stub->('install/conf_servers.pl', '');
        for my $state (qw(empty missing)) {
            unlink "$dir/install/conf_servers.pl" or die $! if $state eq 'missing';
            my $out = qx{cd "\$MB51_DIR" && bash ./configure -s ./--check -l 2>&1};
            is($?, 1 << 8, "stop on $state legacy helper");
            like($out, qr{Missing, empty or unreadable file: .*install/conf_servers\.pl.*Restore},
                'identify the helper to restore');
        }
        unlink "$dir/--check" or die $!;
    }
    {
        my $legacy = "$dir/legacy";
        make_path("$legacy/Date");
        copy("$root/install/conf_servers.pl", "$dir/install/conf_servers.pl") or die $!;
        $stub->('legacy/Date/Format.pm', <<'FORMAT');
package Date::Format;
sub import { *main::time2str = sub { 'fixture' } }
1;
FORMAT
        $stub->('legacy/DBI.pm', <<'DRIVER');
package DBI;
use Fcntl qw(LOCK_EX LOCK_NB);
sub probe_writer {
    my ($stage) = @_;
    open my $probe, '+<', 'writer.conf.lock' or die $!;
    warn "writer lock held at $stage\n" unless flock($probe, LOCK_EX | LOCK_NB);
}
sub import {
    return unless ($ENV{MB2123} // '') eq 'close';
    # Report a delayed I/O failure only for the log, after releasing its descriptor.
    *CORE::GLOBAL::close = sub (*) {
        my $fd = fileno($_[0]);
        my $path = readlink("/proc/self/fd/$fd") // '';
        my $ok = CORE::close($_[0]);
        return $ok unless $path eq "$ENV{MB51_DIR}/legacy/conf_servers.log";
        $! = 5;
        return 0;
    };
}
sub break_server_log {
    require POSIX;
    for my $path (glob '/proc/self/fd/*') {
        next unless (readlink($path) // '') eq "$ENV{MB51_DIR}/legacy/conf_servers.log";
        my ($fd) = $path =~ m{/(\d+)$};
        open my $full, '>', '/dev/full' or die $!;
        POSIX::dup2(fileno($full), $fd) == $fd or die $!;
        return;
    }
    die "server log descriptor missing";
}
sub connect {
    probe_writer('connect') if $ENV{MB2125};
    warn "fixture connect\n" if $ENV{MB2123};
    $errstr = 'private driver message';
    die "$errstr\n" if $ENV{MB2109} eq 'throw';
    $err = 1045 if $ENV{MB2109} eq 'code';
    return bless {}, 'DBI' if $ENV{MB2109} eq 'ok';
    return undef;
}
sub selectrow_array {
    my ($db, $sql, $attr, $network) = @_;
    if ($sql =~ /^SELECT EXISTS/) {
        return 0 unless $ENV{MB2133};
        die "wrong switch scope" unless $network eq 'Undernet' && $_[4] == 2;
        return undef if $ENV{MB2133} eq 'error';
        return 1;
    }
    if ($sql =~ /^SELECT COUNT\(\*\), MAX/) {
        die "wrong removal scope" unless $db->{held} && $_[4] == 2;
        return () if ($ENV{MB2132} // '') eq 'error';
        return (2, undef) if $_[3] eq '42';
        my $name = ($ENV{MB2132} // '') eq 'swap' && $db->{checked}++ ? 'other.test' : 'irc.test';
        return ($ENV{MB2132} ? 1 : 2, $name);
    }
    if ($sql =~ /^SELECT COUNT\(\*\) FROM NETWORK/) {
        return undef if ($ENV{MB2130} // '') eq 'error';
        return $ENV{MB2130} ? 0 : 1;
    }
    my $mode = $ENV{MB2126} // '';
    die "wrong lock scope" unless $network == 2 && $sql =~ /CONCAT\('mediabot.servers.', DATABASE\(\), '\.', \?\)/;
    if ($sql =~ /GET_LOCK\(.*?, 5\)/) {
        warn "guard acquire\n" if $mode;
        return 0 if $mode eq 'busy';
        return undef if $mode eq 'null';
        die "private lock exception" if $mode eq 'throw';
        die "recursive lock" if $db->{held};
        return $db->{held} = 1;
    }
    die "unexpected release" unless $sql =~ /RELEASE_LOCK/ && delete $db->{held};
    warn "guard release\n" if $mode;
    return $mode eq 'lost' ? 0 : 1;
}
my $server_reads = 0;
my $network_reads = 0;
sub prepare {
    if (($ENV{MB2110} // '') eq 'prepare') {
        $_[0]{err} = 2013;
        return undef;
    }
    if (defined $ENV{MB2121} && $_[1] =~ /FROM SERVERS/ && ++$server_reads == 2) {
        return undef if $ENV{MB2121} eq 'prepare';
        return bless { table => 'SERVERS', sql => $_[1], final => 1 }, 'DBI';
    }
    if ($_[1] =~ /^INSERT INTO NETWORK/ && !$ENV{MB2119}) {
        warn "INSERT attempted\n";
        return undef;
    }
    warn "choice query\n" if $ENV{MB2139};
    if ($_[1] =~ /FROM NETWORK\b.*ORDER BY (?:n\.)?id_network/s) {
        return undef if ($ENV{MB2138} // '') eq 'prepare';
        return bless { choices => 1, sql => $_[1], table => 'NETWORK' }, 'DBI';
    }
    if (($ENV{MB2112} // '') eq 'prepare') {
        $_[0]{err} = 2013;
        return undef;
    }
    return bless { Database => $_[0], sql => $_[1], table => $_[1] =~ /FROM NETWORK/ ? 'NETWORK' : 'SERVERS' }, 'DBI';
}
sub execute {
    my ($sth, $value) = @_;
    if ($sth->{choices}) {
        return undef if ($ENV{MB2138} // '') eq 'execute';
        return 1;
    }
    if (($ENV{MB2110} // '') =~ /\Aexecute/) {
        $sth->{err} = $ENV{MB2110} eq 'execute' ? 2013 : 'private driver code';
        return undef;
    }
    return undef if $sth->{final} && $ENV{MB2121} eq 'execute';
    warn "network lookup\n" if $ENV{MB2120} && $sth->{table} eq 'NETWORK';
    probe_writer('server list') if $ENV{MB2125} && $sth->{sql} =~ /FROM SERVERS/;
    break_server_log() if ($ENV{MB2123} // '') eq 'saved' && $sth->{sql} =~ /FROM SERVERS/;
    if ($ENV{MB2128} && $sth->{table} eq 'NETWORK') {
        warn "fixture network read\n";
        if (++$network_reads == 2) {
            $sth->{row} = {id_network => $ENV{MB2128} eq 'bad_id' ? 0 : 42, network_name => 'RaceNet'}
                unless $ENV{MB2128} eq 'missing' || $ENV{MB2128} eq 'read_error';
            $sth->{err} = 2013 if $ENV{MB2128} eq 'read_error';
        }
        return 1;
    }
    if ($ENV{MB2119}) {
        if ($sth->{sql} =~ /^INSERT INTO (NETWORK|SERVERS)/) {
            warn "fixture insert $1\n";
            if ($ENV{MB2128}) {
                $sth->{err} = $ENV{MB2128} eq 'other' ? 2013 : 1062;
                return undef;
            }
            break_server_log() if ($ENV{MB2123} // '') eq 'insert';
            return '0E0' if $ENV{MB2119} eq 'none';
            return 2 if $ENV{MB2119} eq 'many';
            return 1;
        }
        $sth->{row} = {id_network => 2, network_name => 'Undernet'}
            if $sth->{table} eq 'NETWORK' && $ENV{MB2119_SERVER};
        return 1;
    }
    if ($ENV{MB2126} && $sth->{sql} =~ /^(SELECT id_server FROM|INSERT INTO) SERVERS/) {
        warn $sth->{sql} =~ /^INSERT/ ? "guard insert\n" : "guard lookup\n";
    }
    if ($ENV{MB2115} && $sth->{sql} =~ /^(SELECT id_server FROM|INSERT INTO) SERVERS/) {
        if ($sth->{sql} =~ /^INSERT/) {
            die "unguarded server insert" unless @_ == 4 && $_[2] == 2 && $_[3] eq 'Undernet'
                && $sth->{sql} =~ /FROM NETWORK WHERE id_network=\? AND BINARY network_name=\?/;
            return '0E0' if $ENV{MB2130};
            warn "insert server $value on network $_[2]\n";
            if (($ENV{MB2126} // '') eq 'gone') {
                $sth->{err} = 1452;
                return undef;
            }
            $sth->{Database} = $sth;
            return 1;
        }
        die "wrong server parameters" unless $value == 2 && @_ == 1 + ($sth->{sql} =~ tr/?/?/);
        warn "lookup $_[2]\n" if $ENV{MB2118};
        die "unexpected lookup" unless $sth->{sql} =~ /WHERE id_network=\? AND server_hostname IN \(\?(?:, \?)*\)/;
        my $stored = $ENV{MB2131} // 'ircX1.example.org';
        $sth->{row} = {id_server => 7} if grep { lc($_) eq lc($stored) } @_[2..$#_];
        $sth->{err} = 2013 if $ENV{MB2115} eq 'error';
        return 1;
    }
    if ($ENV{MB2114} && $sth->{sql} =~ /^DELETE/) {
        die "unscoped delete" unless $sth->{sql} =~ /WHERE id_server=\? AND id_network=\?/
            && @_ == 5 && $_[2] == 2 && $_[3] eq 'Undernet' && $_[4] eq 'irc.test' && $sth->{Database}{held}
            && $sth->{sql} =~ /id_network=SERVERS\.id_network AND BINARY network_name=\?/;
        return '0E0' if $ENV{MB2130};
        warn "delete request $value on network $_[2]\n";
        return undef if $ENV{MB2114} eq 'error';
        return $value eq '42' ? '0E0' : 1;
    }
    if ($ENV{MB2113}) {
        if ($sth->{table} eq 'NETWORK') {
            if (($ENV{MB2117_SWAP} // '') eq 'edit') {
                open my $change, '+<', 'atomic.conf' or die $!;
                print {$change} '!' or die $!;
                close $change or die $!;
            } elsif ($ENV{MB2117_SWAP}) {
                rename 'replacement.conf', 'atomic.conf' or die $!;
            }
            die "expected a bound network name" unless $value eq $ENV{MB2113};
            $sth->{row} = $sth->{sql} =~ /network_name = \?/
                ? {id_network => 2, network_name => ($ENV{MB2120_ROW} // $value)}
                : {id_network => 1, network_name => 'NetX1'};
        } else {
            die "wrong network ID" unless $value == 2;
        }
    }
    return 1;
}
sub fetchrow_hashref {
    my ($sth) = @_;
    if ($sth->{choices}) {
        if ($ENV{MB2139}) {
            my $i = $sth->{seen}++;
            my @names = ('Undernet', 'undernet', 'Undernet-Test', "R\x{e9}seau");
            return if $i >= @names;
            utf8::upgrade($names[3]);
            return {id_network => $i+1, network_name => $names[$i], server_count => $i};
        }
        return unless $ENV{MB2138};
        return {id_network => 2, network_name => 'Other Net', server_count => 1} unless $sth->{seen}++;
        $sth->{err} = 2013 if $ENV{MB2138} eq 'partial';
        return;
    }
    if ($sth->{final}) {
        my $n = ++$sth->{seen};
        my $partial = $ENV{MB2121} eq 'partial';
        return {id_server => $n, server_hostname => "irc$n.example.org"}
            if $n <= ($partial ? 1 : $ENV{MB2121});
        $sth->{err} = 2013 if $partial;
        return;
    }
    return delete $sth->{row} if $ENV{MB2113} || $ENV{MB2119};
    if ($ENV{MB2112}) {
        $sth->{err} = 2013 if $ENV{MB2112} eq 'fetch';
        return;
    }
    if ($ENV{MB2111} && $sth->{table} eq 'NETWORK') {
        my @names = qw(Undernet Undernet-Test Net[1] Net1 Open[);
        my $i = $sth->{seen}++;
        return if $i >= @names;
        return {id_network => $i + 1, network_name => $names[$i]};
    }
    my $mode = $ENV{MB2110} // '';
    return unless $mode;
    if (!$sth->{seen}++) {
        return {id_network => 1, network_name => 'Undernet'} if $sth->{table} eq 'NETWORK';
        return {id_server => 2, server_hostname => 'irc.example.org'} unless $mode eq 'SERVERS' || $mode eq 'empty';
    }
    $sth->{err} = 2013 if $mode eq $sth->{table} || ($mode eq 'partial' && $sth->{table} eq 'SERVERS');
    return;
}
sub last_insert_id {
    return 8 unless $ENV{MB2119};
    warn "fixture ID requested\n";
    die "private driver detail" if $ENV{MB2119} eq 'throw';
    return undef if $ENV{MB2119} eq 'missing';
    return $ENV{MB2119_ID};
}
sub err { $_[0]{err} }
sub finish { 1 }
1;
DRIVER
        local $ENV{PERL5LIB} = $legacy;
        for my $mode (qw(missing code throw ok)) {
            local $ENV{MB2109} = $mode;
            my $out = qx{cd "\$MB51_DIR/legacy" && bash ../configure -s ../mediabot.sample.conf -l 2>&1};
            my $rc = $?;
            if ($mode eq 'ok') {
                is($rc, 0, 'successful legacy listing') or diag $out;
                like($out, qr/Connected to mediabot\./, 'report a confirmed connection');
                next;
            }
            is($rc, 9 << 8, "legacy connection failure exits 9 ($mode)") or diag $out;
            open my $log, '<', "$legacy/conf_servers.log" or die $!;
            my $logged = do { local $/; <$log> };
            close $log;
            unlink "$legacy/conf_servers.log" or die $!;
            for my $text ($out, $logged) {
                like($text, qr/Database connection failed/, 'explain connection failure');
                unlike($text, qr/Connected to|private driver message|uninitialized|Current network set|prepare/, 'no false success or driver details');
                like($text, qr/DBI error 1045/, 'retain numeric DBI error') if $mode eq 'code';
            }
        }
        local $ENV{MB2109} = 'ok';
        for my $mode (qw(NETWORK SERVERS partial empty prepare execute execute_text)) {
            local $ENV{MB2110} = $mode;
            unlink "$legacy/conf_servers.log" or die $!;
            my $out = qx{cd "\$MB51_DIR/legacy" && bash ../configure -s ../mediabot.sample.conf -l 2>&1};
            if ($mode eq 'empty') {
                is($?, 0, 'genuinely empty server list succeeds');
                like($out, qr/No irc server found/, 'report an empty result after a clean fetch');
                next;
            }
            is($?, 10 << 8, "fail on incomplete list ($mode)") or diag $out;
            my $table = $mode eq 'partial' || $mode eq 'SERVERS' ? 'SERVERS' : 'NETWORK';
            like($out, qr/irc\.example\.org/, 'server row preceded the error') if $mode eq 'partial';
            open my $log, '<', "$legacy/conf_servers.log" or die $!;
            my $logged = do { local $/; <$log> };
            close $log;
            for my $text ($out, $logged) {
                my $detail = $mode eq 'execute_text' ? '' : ' (DBI error 2013)';
                like($text, qr/Incomplete IRC list: failed to read \Q$table$detail\E\./, 'identify incomplete result');
                unlike($text, qr/private driver|SELECT id_network|undefined value/, 'omit driver details, SQL and Perl exceptions');
                unlike($text, qr/No irc server found|No server defined|If your current network/, 'no false empty list or completion advice');
            }
        }
        local $ENV{MB2111} = 1;
        open my $input, '<', "$dir/mediabot.sample.conf" or die $!;
        my $sample = do { local $/; <$input> };
        close $input;
        for my $name ('Undernet', 'Net[1]', 'Open[', '', 'undernet') {
            my $conf = $sample;
            $conf =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=$name/m;
            $stub->('legacy/list.conf', $conf);
            my $out = qx{cd "\$MB51_DIR/legacy" && bash ../configure -s list.conf -l 2>&1};
            is($?, 0, "list literal network '$name'") or diag $out;
            my @marked = $out =~ /Network : (.*?) +<= Current network/g;
            my $expected = $name eq '' || $name eq 'undernet' ? [] : [$name];
            is_deeply(\@marked, $expected, "mark only the exact nonempty name '$name'");
        }
        $stub->('legacy/edit.conf', $sample);
        for my $case (['fetch', "y\n"], ['fetch', "n\nOtherNet\n"], ['prepare', "y\n"], ['absent', "y\n"]) {
            local $ENV{MB2112} = $case->[0];
            local $ENV{MB2112_INPUT} = $case->[1];
            my $out = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2112_INPUT" | bash ../configure -s edit.conf 2>&1};
            if ($case->[0] eq 'absent') {
                like($out, qr/INSERT attempted/, 'only a clean miss reaches the insert');
                next;
            }
            is($?, 10 << 8, 'failed lookup stops interactive setup') or diag $out;
            like($out, qr/IRC network lookup failed .*DBI error 2013/, 'report network lookup failure');
            unlike($out, qr/INSERT attempted|Added network|Going on with|private driver message/, 'no insert, continuation or raw error');
            open my $file, '<', "$legacy/edit.conf" or die $!;
            is(do { local $/; <$file> }, $sample, 'preserve the configuration after a failed lookup');
            close $file;
        }
        for my $name ('Net_1', 'Net%1') {
            local $ENV{MB2113} = $name;
            my $conf = $sample;
            $conf =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=Net_1/m;
            $stub->('legacy/literal.conf', $conf);
            local $ENV{MB2113_INPUT} = $name eq 'Net_1' ? "y\nq\n" : "n\n$name\nq\n";
            my $out = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2113_INPUT" | bash ../configure -s literal.conf 2>&1};
            is($?, 0, "select literal network $name") or diag $out;
            like($out, qr/Going on with IRC Network \Q$name\E \(id_network : 2\)/, 'use the intended network ID');
            open my $file, '<', "$legacy/literal.conf" or die $!;
            like(do { local $/; <$file> }, qr/^CONN_SERVER_NETWORK=\Q$name\E$/m, 'write the literal name');
            close $file;
        }
        {
            local $ENV{MB2113} = 'Undernet';
            local $ENV{MB2114} = 'remove';
            $stub->('legacy/remove.conf', $sample);
            my $out = qx{cd "\$MB51_DIR/legacy" && printf 'y\\nr\\n42\\n7x\\n7\\nq\\n' | bash ../configure -s remove.conf 2>&1};
            is($?, 0, 'retry removal on selected network') or diag $out;
            my @requests = $out =~ /delete request (\S+) on network 2/g;
            is_deeply(\@requests, [7], 'skip absent and malformed server IDs before deletion');
            like($out, qr/42 not found on this network.*Deleted server id : 7/s, 'retry succeeds for a local server');
            unlike($out, qr/Deleted server id : 42/, 'no success for a zero-row deletion');
            my $cancel = qx{cd "\$MB51_DIR/legacy" && printf 'y\\nr\\nq\\nq\\n' | bash ../configure -s remove.conf 2>&1};
            is($?, 0, 'cancel removal');
            unlike($cancel, qr/delete request|Deleted server/, 'cancel before SQL deletion');
            {
                local $ENV{MB2115} = 'add';
                my $run_menu = sub {
                    local $ENV{MB2135_INPUT} = "y\n" . shift;
                    my $text = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2135_INPUT" | bash ../configure -s remove.conf 2>&1};
                    is($?, 0, 'server menu completes') or diag $text;
                    return $text;
                };
                for my $input ("Q\nr\n7\n", " q\t\na\nirc.new.test\n") {
                    my $text = $run_menu->($input);
                    unlike($text, qr/Enter server|insert server|delete request/, 'quit ignores queued actions');
                }
                my $back = $run_menu->("r\n Q \n7\nq\n");
                unlike($back, qr/delete request|positive numeric/, 'Q cancels removal before queued ID');
                is(scalar(() = $back =~ /Enter server id/g), 1, 'leave the ID prompt immediately');
                like($run_menu->(" R \r\n7\r\nQ\r\n"), qr/delete request 7 on network 2/, 'uppercase remove with padding');
                like($run_menu->("\tA \r\nIrc.New.Test\r\nQ\r\n"), qr/insert server Irc\.New\.Test on network 2/,
                    'uppercase add preserves hostname case');
                unlike($run_menu->("   \nq\n"), qr/Enter server hostname|insert server/, 'spaces alone do not select add');
                like($run_menu->("\nirc.new.test\nq\n"), qr/insert server irc\.new\.test/, 'empty line still selects add');
                unlike($run_menu->("r\n 7 \nq\nq\n"), qr/delete request/, 'do not trim numeric IDs');
            }
            for my $case (['last', ''], ['last', "n\n"], ['last', "\n"], ['last', 'y'],
                          ['last', "yes\n"], ['last', "y\n"], ['swap', "y\n"], ['error', "y\n"]) {
                my ($mode, $answer) = @$case;
                local $ENV{MB2132} = $mode;
                local $ENV{MB2126} = 'trace';
                local $ENV{MB2132_INPUT} = "y\nr\n7\n$answer";
                my $text = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2132_INPUT" | bash ../configure -s remove.conf 2>&1};
                is($?, $mode eq 'last' ? 0 : 10 << 8, "last server removal ($mode)") or diag $text;
                my $confirmed = $mode eq 'last' && $answer eq "y\n";
                is(scalar(() = $text =~ /delete request/g), $confirmed ? 1 : 0, 'only confirmed, unchanged target deleted');
                like($text, qr/guard release.*last server.*irc\.test.*Undernet.*\[y\/N\]/s, 'release lock and warn before confirmation')
                    unless $mode eq 'error';
                unlike($text, qr/Deleted server id/, 'no false success') unless $confirmed;
                like($text, qr/guard acquire.*guard release.*guard acquire.*guard release/s, 'reacquire and release on confirmation')
                    if $answer eq "y\n" && $mode ne 'error';
            }
            local $ENV{MB2114} = 'error';
            my $failed = qx{cd "\$MB51_DIR/legacy" && printf 'y\\nr\\n7\\nq\\n' | bash ../configure -s remove.conf 2>&1};
            is($?, 10 << 8, 'fail on rejected deletion');
            like($failed, qr/Could not confirm server deletion/, 'report uncertain outcome');
            unlike($failed, qr/Deleted server id/, 'no false success on SQL error');
        }
        {
            local $ENV{MB2113} = 'Undernet';
            local $ENV{MB2115} = 'add';
            $stub->('legacy/add.conf', $sample);
            {
                local $ENV{MB2126} = 'trace';
                for my $case (["/cancel\nq\n", 0, []], ["bad:0\n /CANCEL\t\r\nq\r\n", 0, []],
                              ["ircX1.example.org\n/cancel\nq\n", 1, []],
                              ["/cancel\na\nq\nq\n", 1, ['q']]) {
                    my ($answers, $expected_locks, $hosts) = @$case;
                    local $ENV{MB2136_INPUT} = "y\na\n$answers";
                    my $out = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2136_INPUT" | bash ../configure -s add.conf 2>&1};
                    is($?, 0, 'cancel server addition') or diag $out;
                    like($out, qr{Enter server hostname[^\n]*/cancel.*Addition cancelled.*Choose what to do}s,
                        'offer cancellation and return to menu');
                    is(scalar(() = $out =~ /guard acquire/g), $expected_locks, 'no lock for cancellation');
                    is(scalar(() = $out =~ /guard lookup/g), $expected_locks, 'no lookup for cancellation');
                    my @added = $out =~ /insert server (\S+) on network 2/g;
                    is_deeply(\@added, $hosts, 'only a new add command can insert the literal hostname q');
                }
            }
            for my $host (qw(irc.example.org irc_1.example.org irc%1.example.org)) {
                local $ENV{MB2115_INPUT} = "y\na\nircX1.example.org\n$host\nq\n";
                my $out = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2115_INPUT" | bash ../configure -s add.conf 2>&1};
                is($?, 0, "add $host after a local duplicate") or diag $out;
                like($out, qr/Server already exists \(id_server : 7\)/, 'reject local duplicate');
                my @added = $out =~ /insert server (\S+) on network 2/g;
                is_deeply(\@added, [$host], 'only insert requested hostname on selected network');
            }
            {
                local $ENV{MB2118} = 1;
                my $label = 'a' x 63;
                my $host = "$label.$label.$label." . ('b' x 61);
                my @bad = ('', 'irc:0', 'irc:65536', 'irc:70000', 'irc:', 'irc:tls', ':6667',
                    'irc://bad/path', 'bad host', 'bad..host', '-bad', 'bad-', '::1',
                    '[::1]:6667', '256.0.0.1', '1.2.3', "${label}a.net", "$host:12");
                my @good = ('localhost:1', '192.0.2.1:65535', 'irc.example.org:6667', "$host:1");
                local $ENV{MB2118_INPUT} = join("\n", 'y', 'a', @bad, $good[0],
                    (map { ('a', $_) } @good[1..$#good]), 'q', '');
                my $out = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2118_INPUT" | bash ../configure -s add.conf 2>&1};
                is($?, 0, 'retry invalid server entries in the same prompt') or diag $out;
                my @queries = $out =~ /lookup ([^\n]+)/g;
                my @added = $out =~ /insert server (\S+) on network 2/g;
                is_deeply(\@queries, \@good, 'only valid endpoints reach the lookup');
                is_deeply(\@added, \@good, 'preserve valid hosts and boundary ports');
                like($out, qr/Port must be .*1 to 65535/, 'explain port bounds');
                like($out, qr/Invalid IPv4 address/, 'explain IPv4 bounds');
                like($out, qr/without a URL scheme or path/, 'explain how to correct a URL');
            }
            for my $case (['irc.test', 'IRC.TEST:6667'], ['irc.test:6667', 'irc.test'],
                          ['irc.test:06667', 'irc.test'], ['irc.test:80', 'irc.test:00080'],
                          ['irc.test:00001', 'irc.test:1'], ['irc.test:6667', 'irc.test:06667'],
                          ['irc.test', 'irc.test:6697', 1], ['irc.test:80', 'irc.test', 1],
                          ['irc.test', 'irc.test.', 1], ['irc.test', 'irc.test:00669', 1]) {
                my ($stored, $requested, $distinct) = @$case;
                local $ENV{MB2131} = $stored;
                local $ENV{MB2131_INPUT} = "y\na\n$requested\n";
                my $text = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2131_INPUT" | bash ../configure -s add.conf 2>&1};
                is($?, 0, "compare $requested with $stored") or diag $text;
                is_deeply([$text =~ /insert server (\S+) on network 2/g], $distinct ? [$requested] : [],
                    'only insert a distinct endpoint and preserve its spelling');
                is(scalar(() = $text =~ /Server already exists \(id_server : 7\)/g), $distinct ? 0 : 1,
                    'report the existing ID for equivalent spellings');
            }
            for my $mode (qw(busy null throw lost duplicate lookup gone)) {
                local $ENV{MB2126} = $mode;
                local $ENV{MB2115} = $mode eq 'lookup' ? 'error' : 'add';
                local $ENV{MB2126_INPUT} = "y\na\n" . ($mode eq 'duplicate' ? "ircX1.example.org\n" : '') . "irc.example.org\nq\n";
                my $text = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2126_INPUT" | bash ../configure -s add.conf 2>&1};
                is($?, $mode eq 'duplicate' ? 0 : 10 << 8, "server lock outcome ($mode)") or diag $text;
                my @events = $text =~ /guard (\w+)/g;
                my @expected = $mode eq 'duplicate' ? qw(acquire lookup release acquire lookup insert release)
                    : ($mode eq 'lost' || $mode eq 'gone') ? qw(acquire lookup insert release)
                    : $mode eq 'lookup' ? qw(acquire lookup release) : qw(acquire);
                is_deeply(\@events, \@expected, "only touch SERVERS inside the lock ($mode)");
                unlike($text, qr/private lock exception|added in SERVERS|Configuration written/, 'no false success or driver detail')
                    unless $mode eq 'duplicate';
                if ($mode eq 'gone') {
                    open my $log, '<', "$legacy/conf_servers.log" or die $!;
                    my $last = (readline $log)[-1];
                    close $log;
                    for my $message ($text, $last) {
                        like($message, qr/No server added.*select the network again/i, 'explain missing network');
                        unlike($message, qr/row may already exist|private driver/, 'no ambiguous insert warning');
                    }
                }
                like($text, qr/Check the server list before retrying/, 'warn about a possible saved row') if $mode eq 'lost';
            }
            local $ENV{MB2115} = 'error';
            my $out = qx{cd "\$MB51_DIR/legacy" && printf 'y\\na\\nirc.example.org\\nq\\n' | bash ../configure -s add.conf 2>&1};
            is($?, 10 << 8, 'stop on failed server lookup');
            like($out, qr/IRC server lookup failed/, 'explain lookup failure');
            unlike($out, qr/insert server|added in SERVERS/, 'no insertion on read error');
        }
        {
            local $ENV{MB2113} = 'Undernet';
            $stub->('legacy/eof.conf', $sample);
            my $edit = 'cd "$MB51_DIR/legacy" && printf "%s" "$MB2116_INPUT" | timeout 5 bash ../configure -s eof.conf 2>&1';
            {
                local $ENV{MB2120} = 1;
                for my $empty (0, 1) {
                    my $conf = $sample;
                    $conf =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=/m if $empty;
                    $stub->('legacy/eof.conf', $conf);
                    local $ENV{MB2116_INPUT} = $empty ? "/cancel\ny\n" : "n\n /CANCEL\t\r\n";
                    my $out = qx{$edit};
                    is($?, 2 << 8, 'cancel without completing a network selection');
                    like($out, qr{Enter network name[^\n]*/cancel.*Network selection cancelled}s, 'show cancellation');
                    unlike($out, qr/network lookup|INSERT attempted|Set CONN_SERVER_NETWORK|Choose what to do/,
                        'no network lookup, insertion or save on cancel');
                    open my $in, '<', "$legacy/eof.conf" or die $!;
                    is(do { local $/; <$in> }, $conf, 'preserve original file');
                    close $in;
                }
                for my $case (["n\n/cancel\ny\n", 'Undernet'], ["n\n/cancel\nn\nOther\n", 'Other'],
                              ["n\n//Cancel\n", '/Cancel'], ["n\n///cancel\n", '//cancel'],
                              ["n\n/cancel.net\n", '/cancel.net']) {
                    $stub->('legacy/eof.conf', $sample);
                    local $ENV{MB2116_INPUT} = $case->[0] . "q\n";
                    local $ENV{MB2113} = $case->[1];
                    my $out = qx{$edit};
                    is($?, 0, 'resume selection or use a literal name') or diag $out;
                    is(scalar(() = $out =~ /network lookup/g), 1, 'one lookup for confirmed name only');
                    like($out, qr/Configuration written for network \Q$case->[1]\E\./, 'selected expected name');
                }
                $stub->('legacy/eof.conf', $sample);
            }
            {
                local $ENV{MB2139} = 1;
                local $ENV{MB2116_INPUT} = "n\n/cancel\n";
                for my $name ('Undernet', "R\xc3\xa9seau", 'Unknown') {
                    my $conf = $sample;
                    $conf =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=$name/m;
                    $stub->('legacy/eof.conf', $conf);
                    my $out = qx{$edit};
                    is($?, 2 << 8, 'exit after listing and cancelling');
                    is(scalar(() = $out =~ /choice query/g), 1, 'one statement for all network counts');
                    like($out, qr/1 - Undernet \(0 servers\)(?: \[current\])? \[incomplete\]/, 'empty network stays visible');
                    like($out, qr/2 - undernet \(1 server\)\n.*3 - Undernet-Test \(2 servers\)\n/s, 'singular and plural, no false markers');
                    my @marked = $out =~ /(\d+) - [^\n]* \[current\]/g;
                    is_deeply(\@marked, $name eq 'Undernet' ? [1] : $name eq 'Unknown' ? [] : [4], 'exact current name including UTF-8');
                }
                $stub->('legacy/eof.conf', $sample);
            }
            {
                local $ENV{MB2138} = 'ok';
                local $ENV{MB2120} = 1;
                local $ENV{MB2116_INPUT} = "n\n/id 99\n/id bad\n/id 0\n /ID 2\t\r\nq\n";
                my $text = qx{$edit};
                is($?, 0, 'retry invalid IDs and select a displayed network') or diag $text;
                like($text, qr{2 - Other Net.*Enter network name.*/id.*Configuration written for network Other Net\.}s,
                    'list before prompt and save stored name');
                is(scalar(() = $text =~ /Choose a listed network ID/g), 3, 'reject unknown and malformed IDs');
                unlike($text, qr/network lookup|INSERT attempted/, 'ID selection never enters lookup by name or creation');
                for my $case (['42', '42'], ['//id 2', '/id 2'], ['/idea', '/idea']) {
                    $stub->('legacy/eof.conf', $sample);
                    local $ENV{MB2113} = $case->[1];
                    local $ENV{MB2116_INPUT} = "n\n$case->[0]\nq\n";
                    my $out = qx{$edit};
                    is($?, 0, 'literal network name accepted') or diag $out;
                    like($out, qr/Configuration written for network \Q$case->[1]\E\./, 'preserve literal spelling');
                }
                $stub->('legacy/eof.conf', $sample);
                for my $mode (qw(prepare execute partial stale)) {
                    local $ENV{MB2138} = $mode;
                    local $ENV{MB2130} = 'stale' if $mode eq 'stale';
                    local $ENV{MB2116_INPUT} = "n\n/id 2\nq\n";
                    my $out = qx{$edit};
                    is($?, 10 << 8, "fail closed on $mode choice") or diag $out;
                    like($out, $mode eq 'stale' ? qr/renamed or removed/ : qr/Incomplete IRC list.*NETWORK/,
                        'explain unsafe choice');
                    unlike($out, qr/INSERT attempted|Set CONN_SERVER_NETWORK|Choose what to do/, 'no edit after failure');
                    open my $in, '<', "$legacy/eof.conf" or die $!;
                    is(do { local $/; <$in> }, $sample, 'unchanged configuration');
                    close $in;
                }
            }
            for my $reply ('N', 'no', 'No', "n\r", '?', 'yes please', "n\r\r") {
                local $ENV{MB2116_INPUT} = "$reply\n";
                my $out = qx{$edit};
                is($?, 2 << 8, 'no implicit acceptance before EOF') or diag $out;
                unlike($out, qr/Keeping |Going on with|Set CONN_SERVER_NETWORK/, 'avoid editing the wrong network');
                like($out, $reply =~ /\An(?:o|\r)?\z/i ? qr/Enter network name/ : qr/Please answer/,
                    'ask for a network or repeat malformed answer');
            }
            {
                local $ENV{MB2113} = 'OtherNet';
                local $ENV{MB2116_INPUT} = "?\r\nNO\r\nOtherNet\r\nq\r\n";
                my $out = qx{$edit};
                is($?, 0, 'retry invalid answer and accept CRLF selection') or diag $out;
                like($out, qr/Please answer.*Configuration written for network OtherNet/s, 'switch after explicit no');
                $stub->('legacy/eof.conf', $sample);
            }
            for my $input ('', 'y', "n\n", "n\n\n", "n\nPartial") {
                local $ENV{MB2116_INPUT} = $input;
                my $out = qx{$edit};
                is($?, 2 << 8, 'closed input cancels incomplete network selection');
                like($out, qr/Input closed before network selection/, 'explain cancellation');
                unlike($out, qr/uninitialized|Keeping |INSERT attempted|Going on with|Set CONN_SERVER_NETWORK/,
                    'no implicit acceptance or network change');
            }
            open my $saved, '<', "$legacy/eof.conf" or die $!;
            is(do { local $/; <$saved> }, $sample, 'preserve configuration on interrupted selection');
            close $saved;
            local $ENV{MB2114} = 'remove';
            local $ENV{MB2115} = 'add';
            for my $input ("\n", "YeS\r\nq\r\n", "y\nx\n", "y\na\npartial", "y\nr\n7") {
                local $ENV{MB2116_INPUT} = $input;
                my $out = qx{$edit};
                is($?, 0, 'closed input exits menu after network selection');
                like($out, qr/Configuration written for network Undernet/, 'keep confirmed network');
                unlike($out, qr/uninitialized|insert server|delete request/, 'discard incomplete server action');
            }
        }
        {
            local $ENV{MB2113} = 'OtherNet';
            my $path = "$legacy/atomic.conf";
            my $initial = $sample . "\n; " . ('x' x 8192) . "\n";
            $stub->('legacy/atomic.conf', $initial);
            chmod 0640, $path or die $!;
            my $read_conf = sub {
                open my $fh, '<:raw', $path or die $!;
                local $/;
                return scalar <$fh>;
            };
            my @before = stat $path;
            my $edit = q{printf 'n\\nOtherNet\\nq\\n' | bash ../configure -s atomic.conf 2>&1};
            unlink "$legacy/conf_servers.log" or die $!;
            my $failed = qx{cd "\$MB51_DIR/legacy" && bash -c 'ulimit -f 2 || exit 1; exec bash ../configure -s atomic.conf' 2>&1 <<EOF
n
OtherNet
q
EOF};
            is($?, 11 << 8, 'file size limit stops atomic save') or diag $failed;
            like($failed, qr/Could not save .* atomically/, 'explain failed write');
            unlike($failed, qr/Set CONN_SERVER_NETWORK|Configuration written/, 'no false save confirmation');
            is($read_conf->(), $initial, 'failed write leaves every original byte intact');
            is((stat $path)[1], $before[1], 'original inode retained on failure');
            is((stat $path)[2] & 0777, 0640, 'original mode retained on failure');
            my $out = qx{cd "\$MB51_DIR/legacy" && $edit};
            is($?, 0, 'save after removing the file size limit') or diag $out;
            my $expected = $initial;
            $expected =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=OtherNet/m;
            is($read_conf->(), $expected, 'change only the network line');
            isnt((stat $path)[1], $before[1], 'publish a new inode');
            is((stat $path)[2] & 0777, 0640, 'preserve permissions on replacement');
            for my $kind (qw(symlink hardlink)) {
                my $alias = "$legacy/alias.conf";
                if ($kind eq 'symlink') { symlink $path, $alias or die $! }
                else { link $path, $alias or die $! }
                my $linked = qx{cd "\$MB51_DIR/legacy" && bash ../configure -s alias.conf </dev/null 2>&1};
                is($?, 11 << 8, "reject $kind before editing");
                unlike($linked, qr/Connect to database/, 'stop before database access');
                unlink $alias or die $!;
            }
            local $ENV{MB2117_SWAP} = 'edit';
            my $same_size = qx{cd "\$MB51_DIR/legacy" && $edit};
            is($?, 11 << 8, 'detect in-place change of equal length');
            is($read_conf->(), '!' . substr($expected, 1), 'retain concurrent in-place edit');
            $stub->('legacy/replacement.conf', "concurrent edit\n");
            $ENV{MB2117_SWAP} = 1;
            my $swap = qx{cd "\$MB51_DIR/legacy" && $edit};
            is($?, 11 << 8, 'reject a replacement during network selection');
            is($read_conf->(), "concurrent edit\n", 'leave concurrent replacement intact');
            opendir my $dh, $legacy or die $!;
            is_deeply([grep { /^\.conf_servers\./ } readdir $dh], [], 'no leftover staging files');
            closedir $dh;
        }
        {
            my $edit = 'cd "$MB51_DIR/legacy" && printf "%s" "$MB2119_INPUT" | bash ../configure -s ids.conf 2>&1';
            for my $case (['keep', 'missing'], ['new', 'missing'], ['server', 'missing'],
                          ['new', 'none'], ['server', 'many'], ['server', 'throw'],
                          ['keep', 'id', '0'], ['new', 'id', '12x'], ['server', 'id', '18446744073709551616']) {
                my ($action, $mode, $id) = @$case;
                local $ENV{MB2119} = $mode;
                local $ENV{MB2119_ID} = $id // 8;
                local $ENV{MB2119_SERVER} = $action eq 'server';
                local $ENV{MB2119_INPUT} = $action eq 'server' ? "y\na\nirc.example.org\nq\n"
                    : $action eq 'new' ? "n\nOtherNet\nq\n" : "y\nq\n";
                $stub->('legacy/ids.conf', $sample);
                my $out = qx{$edit};
                is($?, 10 << 8, "unconfirmed insert stops $action ($mode)") or diag $out;
                my $table = $action eq 'server' ? 'SERVERS' : 'NETWORK';
                is_deeply([$out =~ /fixture insert (\w+)/g], [$table], 'one insert without retry');
                like($out, qr/Cannot confirm $table insertion.*before retrying/, 'warn about possible saved row');
                unlike($out, qr/Added network|added in SERVERS|Configuration written|private driver detail|uninitialized/, 'no false success or raw error');
                unlike($out, qr/fixture ID requested/, 'no stale ID lookup') if $mode eq 'none' || $mode eq 'many';
                unlike($out, qr/Set CONN_SERVER_NETWORK|Choose what to do/, 'stop before network save and menu') unless $action eq 'server';
            }
            local $ENV{MB2119} = 'id';
            local $ENV{MB2119_ID} = '18446744073709551615';
            local $ENV{MB2119_INPUT} = "n\nOtherNet\nq\n";
            my $out = qx{$edit};
            is($?, 0, 'accept maximum unsigned BIGINT') or diag $out;
            like($out, qr/Added network OtherNet .*18446744073709551615/, 'preserve exact ID digits');
        }
        {
            local $ENV{MB2120} = 1;
            my $edit = 'cd "$MB51_DIR/legacy" && printf "%s" "$MB2120_INPUT" | bash ../configure -s names.conf 2>&1';
            my $accent = "\xc3\xa9";
            for my $case (['keep', 'Bad '], ['row', "Bad\nOther=1"],
                          map { ['new', $_] } ('   ', ' Net', "Net\tLab", "Net\rLab", "\xff", $accent x 256)) {
                my ($mode, $name) = @$case;
                my $conf = $sample;
                $conf =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=$name/m if $mode eq 'keep';
                $stub->('legacy/names.conf', $conf);
                local $ENV{MB2120_INPUT} = $mode eq 'new' ? "n\n$name\nq\n" : "y\nq\n";
                local $ENV{MB2113} = 'Undernet' if $mode eq 'row';
                local $ENV{MB2120_ROW} = $name if $mode eq 'row';
                my $out = qx{$edit};
                is($?, ($mode eq 'row' ? 10 : 2) << 8, "reject invalid network ($mode)") or diag $out;
                like($out, qr/Invalid IRC network name/, 'explain invalid selection');
                unlike($out, qr/network lookup|INSERT attempted/, 'reject before lookup') unless $mode eq 'row';
                open my $file, '<', "$legacy/names.conf" or die $!;
                is(do { local $/; <$file> }, $conf, 'leave config unchanged');
                close $file;
            }
            for my $name ('Undernet', "R${accent}seau Test", $accent x 255) {
                local $ENV{MB2113} = $name;
                my $conf = $sample;
                my $keep = $name eq 'Undernet';
                $conf =~ s/^(CONN_SERVER_NETWORK=.*)$/$1\r/m if $keep;
                local $ENV{MB2120_INPUT} = $keep ? "y\nq\n" : "n\n$name\nq\n";
                $stub->('legacy/names.conf', $conf);
                my $out = qx{$edit};
                is($?, 0, 'accept CRLF config or valid UTF-8 selection') or diag $out;
                open my $file, '<', "$legacy/names.conf" or die $!;
                like(do { local $/; <$file> }, qr/^CONN_SERVER_NETWORK=\Q$name\E$/m, 'preserve UTF-8 bytes');
                close $file;
            }
        }
        {
            local $ENV{MB2113} = 'Undernet';
            for my $mode (qw(0 1 2 partial prepare execute)) {
                local $ENV{MB2121} = $mode;
                $stub->('legacy/summary.conf', $sample);
                unlink "$legacy/conf_servers.log" or die $!;
                my $out = qx{cd "\$MB51_DIR/legacy" && printf 'y\\nq\\n' | bash ../configure -s summary.conf 2>&1};
                my $failed = $mode !~ /^\d+$/;
                is($?, $failed ? 10 << 8 : 0, "final server read ($mode)") or diag $out;
                open my $log, '<', "$legacy/conf_servers.log" or die $!;
                for my $text ($out, do { local $/; scalar <$log> }) {
                    unlike($text, qr/with servers :/, 'no premature server claim');
                    if ($failed) {
                        like($text, qr/Incomplete IRC list.*SERVERS/, 'explain final read failure');
                        unlike($text, qr/Configuration written|IRC setup incomplete/, 'no conclusion on partial read');
                    } elsif ($mode eq '0') {
                        like($text, qr/IRC setup incomplete.*configure -s.*\(a\)dd/, 'explain how to add a server');
                    } else {
                        my $label = $mode == 1 ? 'server' : 'servers';
                        like($text, qr/Configuration written for network Undernet.*$mode IRC $label\b/, 'count final rows');
                        unlike($text, qr/IRC setup incomplete/, 'no warning for a populated network');
                    }
                }
                close $log;
            }
        }
        SKIP: {
            skip 'Linux log fault injection unavailable', 21 unless -d '/proc/self/fd' && -w '/dev/full';
            local $ENV{MB2119} = 'id';
            local $ENV{MB2119_ID} = 8;
            for my $stage (qw(start insert saved)) {
                local $ENV{MB2123} = $stage;
                $stub->('legacy/log.conf', $sample);
                unlink "$legacy/conf_servers.log" or die $!;
                # Use a real log at the size limit so the first write still fails
                # after the helper starts rejecting symlinks to /dev/full.
                my $run = 'bash ../configure -s log.conf';
                if ($stage eq 'start') {
                    $stub->('legacy/conf_servers.log', 'x' x 1024);
                    $run = q{bash -c 'ulimit -f 1 || exit 99; exec bash ../configure -s log.conf'};
                }
                my $out = qx{cd "\$MB51_DIR/legacy" && printf 'n\\nOtherNet\\nq\\n' | $run 2>&1};
                is($?, 1 << 8, "fail on log write error ($stage)") or diag $out;
                like($out, qr/Could not write conf_servers\.log/, 'identify the failed log');
                unlike($out, qr/Choose what to do|Configuration written/, 'stop before the menu and summary');
                if ($stage eq 'start') {
                    unlike($out, qr/fixture connect/, 'fail before DBI connect');
                } else {
                    like($out, qr/Check the database and configuration before retrying/, 'warn about saved changes');
                    is_deeply([$out =~ /fixture insert (\w+)/g], ['NETWORK'], 'do not repeat the insert');
                }
                my $expected = $sample;
                $expected =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=OtherNet/m if $stage eq 'saved';
                open my $file, '<', "$legacy/log.conf" or die $!;
                is(do { local $/; <$file> }, $expected, "preserve config at failure point ($stage)");
                close $file;
            }
            local $ENV{MB2123} = 'close';
            for my $mode ('ok', 'missing') {
                local $ENV{MB2109} = $mode;
                my $out = qx{cd "\$MB51_DIR/legacy" && bash ../configure -s log.conf -l 2>&1};
                is($?, ($mode eq 'ok' ? 1 : 9) << 8, "log close failure respects $mode connection status") or diag $out;
                like($out, qr/Could not close conf_servers\.log/, 'report delayed log failure');
            }
        }
        {
            require POSIX;
            my $log = "$legacy/conf_servers.log";
            my $cfg = "$legacy/source.conf";
            local $ENV{MB2123} = 'trace';
            for my $kind (qw(symlink hardlink same reverse dangling fifo)) {
                unlink $log or die $!;
                unlink $cfg if -e $cfg || -l $cfg;
                $stub->('legacy/source.conf', $sample);
                if ($kind eq 'symlink') { symlink $cfg, $log or die $! }
                if ($kind eq 'hardlink') { link $cfg, $log or die $! }
                if ($kind eq 'same' || $kind eq 'reverse') {
                    rename $cfg, $log or die $!;
                    symlink $log, $cfg or die $! if $kind eq 'reverse';
                }
                if ($kind eq 'dangling') { symlink 'absent.log', $log or die $! }
                if ($kind eq 'fifo') { POSIX::mkfifo($log, 0600) or die $! }
                my $file = $kind eq 'same' ? $log : $cfg;
                local $ENV{MB2124_CONFIG} = $file;
                my $out = qx{cd "\$MB51_DIR/legacy" && timeout 3 bash ../configure -s "\$MB2124_CONFIG" -l 2>&1};
                is($?, 1 << 8, "reject unsafe server log ($kind)") or diag $out;
                like($out, qr/Unsafe conf_servers\.log/, 'identify unsafe log');
                unlike($out, qr/fixture connect/, 'reject before database access');
                open my $in, '<', $file or die $!;
                is(do { local $/; <$in> }, $sample, "configuration intact ($kind)");
                close $in;
                ok(!-e "$legacy/absent.log", 'never create a dangling link target') if $kind eq 'dangling';
            }
            unlink $log or die $!;
            my $list = 'cd "$MB51_DIR/legacy" && umask 000 && bash ../configure -s source.conf -l 2>&1';
            my $out = qx{$list};
            is($?, 0, 'create log with permissive umask') or diag $out;
            is((stat $log)[2] & 0777, 0600, 'new server log is private');
            my $before = -s $log;
            $out = qx{$list};
            is($?, 0, 'reuse regular log') or diag $out;
            cmp_ok(-s $log, '>', $before, 'append to existing log');
        }
        {
            my $lock = "$legacy/writer.conf.lock";
            $stub->('legacy/writer.conf', $sample);
            my $edit = q{cd "$MB51_DIR/legacy" && printf 'n\\nOtherNet\\nq\\n' | timeout 5 bash ../configure -s writer.conf 2>&1};
            local $ENV{MB2119} = 'id';
            local $ENV{MB2119_ID} = 8;
            open my $owner, '>', $lock or die $!;
            flock($owner, LOCK_EX | LOCK_NB) or die $!;
            my $out = qx{$edit};
            is($?, 11 << 8, 'busy writer lock fails without waiting') or diag $out;
            like($out, qr/Cannot lock configuration/, 'explain lock contention');
            unlike($out, qr/Connect to database|fixture insert|keep that network/, 'no connection, insert or prompt');
            open my $in, '<', "$legacy/writer.conf" or die $!;
            is(do { local $/; <$in> }, $sample, 'busy writer leaves the configuration intact');
            close $in;
            $out = qx{cd "\$MB51_DIR/legacy" && timeout 5 bash ../configure -s writer.conf -l 2>&1};
            is($?, 0, 'listing remains available under the writer lock') or diag $out;
            close $owner or die $!;
            local $ENV{MB2125} = 1;
            $out = qx{$edit};
            is($?, 0, 'edit succeeds after release') or diag $out;
            like($out, qr/writer lock held at connect/, 'acquire before DBI connect');
            is(scalar(() = $out =~ /writer lock held at server list/g), 2, 'hold across rename through final server read');
            open my $again, '+<', $lock or die $!;
            ok(flock($again, LOCK_EX | LOCK_NB), 'release on exit without deleting lock file');
            close $again;
            unlink $lock or die $!;
            symlink 'writer.conf', $lock or die $!;
            $out = qx{$edit};
            is($?, 11 << 8, 'reject a symlink at the lock path') or diag $out;
            unlike($out, qr/Connect to database/, 'unsafe lock stops before database access');
        }
        {
            local $ENV{MB2119} = 'id';
            for my $mode (qw(new keep missing bad_id read_error other)) {
                local $ENV{MB2128} = $mode;
                my $conf = $sample;
                $conf =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=racenet/m if $mode eq 'keep';
                $stub->('legacy/race.conf', $conf);
                local $ENV{MB2128_INPUT} = $mode eq 'keep' ? "y\nq\n" : "n\nracenet\nq\n";
                my $out = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2128_INPUT" | bash ../configure -s race.conf 2>&1};
                my $found = $mode eq 'new' || $mode eq 'keep';
                is($?, $found ? 0 : 10 << 8, "network insert race ($mode)") or diag $out;
                is(scalar(() = $out =~ /fixture insert NETWORK/g), 1, 'never retry the insert');
                is(scalar(() = $out =~ /fixture network read/g), $mode eq 'other' ? 1 : 2, 'only recheck a duplicate key');
                unlike($out, qr/Added network|fixture ID requested/, 'no new ID claimed on failed insertion');
                like($out, qr/Going on with IRC Network RaceNet \(id_network : 42\)/, 'reuse the confirmed row') if $found;
                $conf =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=RaceNet/m if $found;
                open my $in, '<', "$legacy/race.conf" or die $!;
                is(do { local $/; <$in> }, $conf, 'publish only the stored network name on success');
                close $in;
            }
        }
        {
            local $ENV{MB2113} = 'Undernet';
            local $ENV{MB2114} = 'remove';
            local $ENV{MB2115} = 'add';
            for my $mode (qw(add remove quit error)) {
                local $ENV{MB2130} = $mode;
                local $ENV{MB2130_INPUT} = $mode eq 'add' ? "y\na\nirc.example.org\nq\n"
                    : $mode eq 'remove' ? "y\nr\n7\nq\n" : "y\nq\n";
                $stub->('legacy/rename.conf', $sample);
                my $text = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2130_INPUT" | bash ../configure -s rename.conf 2>&1};
                is($?, 10 << 8, "stop on stale or unverifiable network ($mode)") or diag $text;
                like($text, $mode eq 'error' ? qr/Cannot verify/ : qr/select the network again/i, 'actionable diagnostic');
                unlike($text, qr/Configuration written|added in SERVERS|Deleted server|not found on this network/, 'no stale success or retry');
            }
        }
        {
            local $ENV{MB2113} = 'OtherNet';
            for my $mode (qw(quit eof ready partial error)) {
                local $ENV{MB2133} = $mode;
                local $ENV{MB2121} = $mode eq 'partial' ? 'partial' : $mode eq 'ready' ? 1 : 0;
                local $ENV{MB2133_INPUT} = "n\nOtherNet\n" . ($mode eq 'eof' ? '' : "q\n");
                $stub->('legacy/switch.conf', $sample);
                my $text = qx{cd "\$MB51_DIR/legacy" && printf '%s' "\$MB2133_INPUT" | bash ../configure -s switch.conf 2>&1};
                is($?, $mode =~ /partial|error/ ? 10 << 8 : 0, "switch exit ($mode)") or diag $text;
                my $expected = $sample;
                $expected =~ s/^CONN_SERVER_NETWORK=.*$/CONN_SERVER_NETWORK=OtherNet/m if $mode eq 'ready';
                open my $in, '<', "$legacy/switch.conf" or die $!;
                is(do { local $/; <$in> }, $expected, "switch only after a complete nonempty list ($mode)");
                close $in;
                unlike($text, qr/Configuration written/, 'no premature success') unless $mode eq 'ready';
                like($text, qr/Network not switched.*choose \(a\)dd/, 'explain how to finish') if $mode =~ /quit|eof/;
            }
        }
        unlink "$dir/install/conf_servers.pl" or die $!;
    }
    my $preview = qx{$run --check </dev/null 2>&1};
    is($?, 0, 'quick preview accepts a new installation') or diag $preview;
    like($preview, qr/Continue .*--quick/, 'preview keeps quick mode');
    {
        local $ENV{MB2103_CONF} = "$dir/My Bot's.conf";
        chmod 0644, "$dir/configure" or die $!;
        my $check = qx{$run --check -c "\$MB2103_CONF" </dev/null 2>&1};
        is($?, 0, 'preview works with a readable non-executable wizard') or diag $check;
        my ($command) = $check =~ /^Continue [^:]*: (.+)$/m;
        local $ENV{MB2103_RUN} = $command // 'exit 1';
        my $out = qx{cd "\$MB51_DIR" && printf '\\n\\n\\nn\\n' | bash -c "\$MB2103_RUN" 2>&1};
        is($?, 2 << 8, 'printed command reaches quick review without execute permission') or diag $out;
        $out = qx{cd "\$MB51_DIR/bin" && printf '\\n\\n\\nn\\n' | bash -c "\$MB2103_RUN" 2>&1};
        is($?, 2 << 8, 'same command can be cancelled from another directory') or diag $out;
        like($out, qr/Configuration: \Q$ENV{MB2103_CONF}\E.*Cancelled/s, 'review keeps the exact custom path');
        ok(!-e $ENV{MB2103_CONF} && !-e "$dir/events", 'no writes or sudo on cancellation');
        chmod 0755, "$dir/configure" or die $!;
    }
    for my $reply ("\n", "n\n", "", "y") {
        local $ENV{MB51_INPUT} = "\n\n\n$reply";
        my $out = qx{printf '%s' "\$MB51_INPUT" | $run --yes 2>&1};
        is($?, 2 << 8, 'only a complete explicit yes can install');
        like($out, qr/irc\.undernet\.org.*#mediabot/, 'show defaults before confirmation');
        ok(!-e "$dir/events" && !-e "$dir/mediabot.conf" && !-e "$dir/configure.log",
            'no writes or privileged calls before confirmation');
    }
    my $conflict = qx{$run --skip-db </dev/null 2>&1};
    is($?, 2 << 8, 'quick setup rejects incompatible phases');
    {
        for my $case (['/1', 'Undernet (irc.undernet.org)'], [" /2\t", 'Libera (irc.libera.chat)'],
                      ['irc.custom.test', 'irc.custom.test (irc.custom.test)'], ['2', '2 (2)']) {
            local $ENV{MB2140_INPUT} = "$case->[0]\r\nQuickBot\r\nroom\r\nn\r\n";
            my $text = qx{printf '%s' "\$MB2140_INPUT" | $run 2>&1};
            is($?, 2 << 8, 'cancel after reviewing network choice');
            like($text, qr{/1 Undernet.*?/2 Libera.*?IRC server hostname}s, 'offer presets before hostname input');
            like($text, qr/IRC: \Q$case->[1]\E, nick QuickBot, console #room,/, 'review resolved host and preserve answer order');
            unlike($text, qr/Invalid IRC server hostname/, 'one host answer suffices');
        }
        my $switch = qx{printf '%s\\n' /2 First room e /1 '' '' e '' '' '' n | $run --yes 2>&1};
        is($?, 2 << 8, 'editing presets still requires explicit approval');
        my @profiles = $switch =~ /IRC: (\w+) \(/g;
        is_deeply(\@profiles, [qw(Libera Undernet Undernet)], 'switch presets and retain last choice on Enter');
        my $retry = qx{printf '%s\\n' /3 /2:6697 /2 QuickBot room n | $run 2>&1};
        like($retry, qr/Invalid IRC server hostname.*Invalid IRC server hostname.*IRC: Libera .*nick QuickBot/s,
            'unsupported choices and port suffixes retry before nickname');
        ok(!-e "$dir/events" && !-e "$dir/mediabot.conf" && !-e "$dir/configure.log",
            'preset review and cancellation leave installation untouched');
    }
    my $bad = qx{printf '%s\\n' 'invalid server' | $run 2>&1};
    like($bad, qr/Invalid IRC server hostname/, 'invalid hostname requires another answer');
    my $long = 'a' x 63;
    my $limit = "$long.$long.$long." . ('b' x 61);
    for my $host ('irc..libera.chat', 'irc.-bad.net', 'irc-.example', "${long}a.org", "${limit}a") {
        my $retry = qx{printf '%s\\n' '$host' irc.libera.chat. MyBot '' n | $run 2>&1};
        like($retry, qr/Invalid IRC server hostname.*Libera \(irc\.libera\.chat\), nick MyBot/s,
            'retry malformed host before nickname and normalize final dot');
    }
    for my $host ('localhost', "$limit.") {
        my $review = qx{printf '%s\\n' '$host' '' '' n | $run 2>&1};
        like($review, qr/IRC: .*nick mediabot/, 'accept single label and maximum hostname length');
    }
    my $paste = qx{printf ' \\tirc.libera.chat. \\r\\nMyBot\\n\\nn\\n' | $run 2>&1};
    like($paste, qr/Libera \(irc\.libera\.chat\), nick MyBot/, 'trim pasted hostname before profile selection');
    for my $input ('ircs://hidden@irc.libera.chat:6697', 'irc.libera.chat:6667', 'irc.example/#room') {
        my $out = qx{printf '%s\\n' '$input' localhost MyBot '' n | $run 2>&1};
        like($out, qr/hostname only.*localhost \(localhost\), nick MyBot/s, 'explain unsupported address and prompt again');
        unlike($out, qr/\Q$input\E/, 'do not echo pasted address');
    }
    my $spaces = qx{printf '%s\\n' '   ' 'irc. libera.chat' | $run 2>&1};
    is(() = $spaces =~ /Invalid IRC server hostname/g, 2, 'reject blank padding and internal whitespace');
    for my $reply ("\r\n", "n\r\n", "yes\r", "y\r\r\n") {
        local $ENV{MB51_INPUT} = "\r\n\r\n\r\n$reply";
        my $out = qx{printf '%s' "\$MB51_INPUT" | $run --yes 2>&1};
        is($?, 2 << 8, 'CRLF defaults still require explicit complete confirmation');
        like($out, qr/irc\.undernet\.org.*nick mediabot, console #mediabot.*Cancelled/s,
            'empty Windows answers preserve defaults and reach cancellation');
    }
    my $custom = qx{printf '%s\\r\\n' irc.libera.chat MyBot '#room' n | $run 2>&1};
    like($custom, qr/Libera .*nick MyBot, console #room.*Cancelled/s, 'CRLF preserves a custom channel');
    my $bare = qx{printf '%s\\n' '' MyBot room n | $run 2>&1};
    is($?, 2 << 8, 'cancel after entering a bare channel');
    like($bare, qr/nick MyBot, console #room,.*Cancelled/s, 'review shows the normalized channel');
    my $long_room = 'a' x 63;
    my $retry = qx{printf '%s\\n' '' 1Bot MyBot '#' '##room' 'two rooms' '${long_room}a' '$long_room' n | $run 2>&1};
    like($retry, qr/Invalid Bot nickname.*Start with a letter/s, 'explain nickname syntax');
    is(() = $retry =~ /Invalid Console channel\. Use 1-63/g, 4, 'explain malformed channel names');
    like($retry, qr/console #$long_room, prefix/, 'allow a 63-character bare name');
    my $eof = qx{printf '%s\\n' '' MyBot room | $run --yes 2>&1};
    is($?, 2 << 8, 'bare channel still requires explicit confirmation');
    like($eof, qr/Cancelled/, 'missing confirmation cancels before sudo');
    my $edit = qx{printf '%s\\r\\n' '' First '' e irc.libera.chat Second '' E '' '' room '' | $run --yes 2>&1};
    is($?, 2 << 8, 'empty confirmation cancels after repeated edits');
    like($edit, qr/Undernet .*nick First, console #First.*Libera .*nick Second, console #First.*Libera .*nick Second, console #room.*Cancelled/s,
        'edits recompute network and retain every unchanged field');
    my $cut = qx{printf '%s\\n' '' First room e '' | $run --yes 2>&1};
    is($?, 2 << 8, 'interrupted edit cannot approve setup');
    ok(!-e "$dir/mediabot.conf" && !-e "$dir/configure.log", 'edits before approval leave files untouched');
    my $pipe = qx{printf '%s\\n' '' First room yse yes | $run --yes 2>&1};
    is($?, 2 << 8, 'invalid piped confirmation cannot consume a later yes');
    unlike($pipe, qr/Invalid choice/, 'redirected input never retries confirmation');
    like($pipe, qr/IRC: Undernet \(irc\.undernet\.org\), nick First, console #room, prefix !.*Create this configuration and install\? \[y\/N\/e to edit\]/s,
        'redirected input retains compact review and confirmation');
    unlike($pipe, qr/Mediabot quick setup/, 'no terminal layout in redirected output');
    SKIP: {
        skip 'requires util-linux script for terminal input', 10 unless -x '/usr/bin/script' && $^O eq 'linux';
        local $ENV{SHELL} = '/bin/sh';
        my $tty = qx{printf '%s\\n' '' First room yse e /2 Second '' no | /usr/bin/script -qec '$run --yes' /dev/null 2>&1};
        is($?, 2 << 8, 'explicit no cancels after terminal retry and edit');
        $tty =~ s/\r\n/\n/g;
        like($tty, qr/IRC network +Undernet\nIRC server +irc\.undernet\.org\nBot nickname +First\n/, 'show initial IRC settings');
        like($tty, qr/Invalid choice.*IRC network +Libera\nIRC server +irc\.libera\.chat\nBot nickname +Second\nConsole channel +#room\nCommand prefix +!\n.*Cancelled/s,
            'retry can edit prior choices and keep the channel');
        is(() = $tty =~ /\[y\] Install  \[e\] Edit  \[N\] Cancel/g, 3, 'ask again after typo and after edit');
        is(() = $tty =~ /Bot nickname \[/g, 2, 'only edit repeats the nickname prompt');
        is(() = $tty =~ /Mediabot quick setup/g, 2, 'render summary only after entering or editing settings');
        like($tty, qr/Config file +\Q$dir\E\/mediabot\.conf\n/, 'show exact configuration path');
        like($tty, qr/MariaDB +Local socket.*mediabot.*generated password.*sudo.*CPAN.*bot will stay stopped/s,
            'review local database, privileges and installation effects');
        unlike($tty, qr/MAIN_PROG_DBPASS|IRC: Undernet/, 'no credentials or duplicate compact review');
        my $cancel = qx{printf '%s\\n' '' '' '' '' | /usr/bin/script -qec '$run --yes' /dev/null 2>&1};
        ok($? == 2 << 8 && $cancel =~ /Enter cancels.*Cancelled/s, 'Enter cancels even with --yes');
    }
    ok(!-e "$dir/events", 'no sudo on invalid input');
    my $output = qx{printf '%s\\r\\n' /2 MyBot '' y | $run 2>&1};
    is($?, 0, 'quick install completes with no more answers') or diag $output;
    like($output, qr/Libera.*MyBot.*#MyBot/, 'review inferred network and channel');
    my $read = sub {
        open my $fh, '<', "$dir/$_[0]" or die $!;
        local $/;
        return <$fh>;
    };
    for my $text ($output, $read->('install/configure.log')) {
        like($text, qr/Pending IRC commit: Network .*Pending IRC commit: IRC server .*Pending IRC commit: Console channel .*IRC settings saved/s,
            'provisional messages precede successful commit');
        like($text, qr/Pending IRC commit: IRC server irc\.libera\.chat$/m,
            'identify the server by hostname without fetching its ID');
    }
    my $events = $read->('events');
    like($events, qr/NETWORK Libera.*SERVERS 1 irc\.libera\.chat.*CHANNEL #MyBot/s, 'apply reviewed IRC values');
    like($events, qr/sudo\nsudo\ncreate\nsudo\n/, 'preflight and provision before dependency install');
    unlike($events, qr/unexpected/, 'no DROP or ALTER');
    my $config = $read->('mediabot.conf');
    like($config, qr/^CONN_NICK=MyBot$/m, 'persist selected nickname');
    like($config, qr/^CONN_NETWORK_TYPE=2$/m, 'select Libera profile');
    my ($password) = $config =~ /^MAIN_PROG_DBPASS=(\w+)$/m;
    ok($password && length($password) >= 12, 'private configuration has a generated password');
    if ($password) {
        unlike($output . $read->('configure.log') . $read->('install/configure.log'),
            qr/\Q$password\E/, 'generated password absent from output and logs');
    }
    {
        $stub->('swap-log', <<'SH');
mkdir() {
    command mkdir "$@" || return
    command mv "$MB51_DIR/configure.log" "$MB51_DIR/saved.log" || return
    case "$MB70_KIND" in
        symlink) command ln -s "$MB51_DIR/keep.txt" "$MB51_DIR/configure.log" ;;
        hardlink) command ln "$MB51_DIR/keep.txt" "$MB51_DIR/configure.log" ;;
        replacement) command cp "$MB51_DIR/keep.txt" "$MB51_DIR/configure.log" ;;
    esac
}
SH
        local $ENV{BASH_ENV} = "$dir/swap-log";
        for my $kind (qw(symlink hardlink replacement)) {
            local $ENV{MB70_KIND} = $kind;
            my $out = qx{bash "$dir/configure" --sync-only --yes -c "$dir/alias.conf" 2>&1};
            isnt($?, 0, "stop after late log swap ($kind)");
            is($read->('configure.log'), "untouched\n", 'late swap never redirects writes');
            ok(!-e "$dir/alias.conf", 'stop before generating configuration');
            unlink "$dir/configure.log" or die $!;
            rename "$dir/saved.log", "$dir/configure.log" or die $!;
        }
    }
    {
        my $log = "$dir/install/configure.log";
        rename $log, "$log.saved" or die $!;
        for my $kind (qw(symlink hardlink)) {
            if ($kind eq 'symlink') { symlink "$dir/keep.txt", $log or die $! }
            else { link "$dir/keep.txt", $log or die $! }
            my $out = qx{perl "$dir/install/configure.pl" --conf="$dir/mediabot.conf" --quick-server=irc.libera.chat --quick-channel='#MyBot' 2>&1};
            isnt($?, 0, "IRC helper rejects $kind without relying on preview");
            is($read->('keep.txt'), "untouched\n", 'IRC helper leaves target intact');
            unlink $log or die $!;
        }
        rename "$log.saved", $log or die $!;
    }
    my $again = qx{$run </dev/null 2>&1};
    isnt($?, 0, 'reject existing configuration');
    is($read->('events'), $events, 'no repeat setup');
    local $ENV{MB51_BUSY} = 1;
    my $busy = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/other.conf" 2>&1};
    isnt($?, 0, 'existing database or account blocks quick setup');
    ok(!-e "$dir/other.conf", 'account conflict leaves no new configuration');
    is($read->('events'), $events . "sudo\n", 'no changes to existing database or account');
    $ENV{MB51_BUSY} = 0;
    {
        local $ENV{MB86_CUT} = 'yes';
        my $before = $read->('events');
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/cut.conf" 2>&1};
        isnt($?, 0, 'schema truncated after preview blocks creation');
        like($out, qr/Database setup has not started/, 'explain late schema failure');
        is(substr($read->('events'), length $before), "sudo\n", 'only account check before late failure');
        ok(!glob("$dir/run/.schema.*") && !glob("$dir/run/.quick.*"), 'clean staging files on failure');
        $stub->('install/mediabot.sql', $schema_sql);
    }
    for my $tool (qw(mktemp mv)) {
        my ($real) = grep { -x $_ } map { "$_/$tool" } split /:/, $ENV{PATH};
        local $ENV{MB59_REAL} = $real;
        $stub->("bin/$tool", <<'SH');
#!/bin/sh
case "$*" in *"/run/.quick."*) exit 61 ;; esac
exec "$MB59_REAL" "$@"
SH
        my $before = $read->('events');
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/$tool.conf" 2>&1};
        isnt($?, 0, "checkpoint $tool failure stops setup");
        my $delta = substr($read->('events'), length $before);
        if ($tool eq 'mktemp') {
            is($delta, "sudo\n", 'only read-only preflight before failed checkpoint staging');
            like($out, qr/Cannot prepare.*database setup has not started/i, 'explain pre-import failure');
        } else {
            is($delta, "sudo\nsudo\ncreate\n", 'stop after import if checkpoint publication fails');
            like($out, qr/Database import completed.*cannot publish.*checkpoint/i, 'explain post-import failure');
        }
        ok(!-e "$dir/run/$tool.conf.quick-resume", 'no invalid checkpoint');
        ok(!glob("$dir/run/.quick.*"), 'no staging file left after failure');
        unlink "$dir/bin/$tool" or die $!;
    }
    $ENV{MB51_RC} = 44;
    my $failed = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/failed.conf" 2>&1};
    isnt($?, 0, 'failed provisioning stops quick setup');
    unlike($failed, qr/Configuration completed/, 'no false success after provisioning failure');
    like($read->('events'), qr/create\n\z/, 'no CPAN or IRC activity after failed provisioning');
    ok(!glob("$dir/run/.quick.*"), 'clean staged checkpoint after database failure');
    # Stop in the CPAN phase after provisioning. Verify resume never
    # regenerates credentials, provisions again or repeats an IRC import.
    $ENV{MB51_RC} = 0;
    SKIP: {
        skip 'requires util-linux script for progress checks', 22 unless -x '/usr/bin/script' && $^O eq 'linux';
        local $ENV{SHELL} = '/bin/sh';
        my $start = sub {
            local $ENV{MB2142_FILE} = "$dir/$_[0].conf";
            return scalar qx{printf '%s\\n' '' '' '' y | /usr/bin/script -qec '$run -c "\$MB2142_FILE"' /dev/null 2>&1};
        };
        my $full = $start->('progress');
        is($?, 0, 'terminal setup completes') or diag $full;
        my @stages = $full =~ /\[(\d)\/6\] [^\n]*? (IN PROGRESS|OK)\r?$/mg;
        is_deeply(\@stages, [map { ($_, 'IN PROGRESS', $_, 'OK') } 1..6], 'six ordered starts and completions');
        like($full, qr/Configuration completed.*\[6\/6\] Verify configuration OK.*start manually/s,
            'finish only after checkpoint cleanup');
        unlike($output, qr/IN PROGRESS|\[6\/6\] Verify configuration OK/, 'keep redirected output compact');
        {
            local $ENV{MB51_RC} = 44;
            my $sql = $start->('progress-db');
            is($?, 44 << 8, 'retain database exit status');
            like($sql, qr{\[2/6\] Set up the database and application user FAILED \(exit 44\)}, 'identify failed provisioning');
            unlike($sql, qr{--resume|\[3/6\]}, 'no resume before import or later step');
        }
        {
            local $ENV{MB61_SWAP} = "$dir/run/progress-swap.conf.quick-resume";
            my $changed = $start->('progress-swap');
            isnt($?, 0, 'replacement stops final cleanup');
            like($changed, qr{\[6/6\] Verify configuration FAILED}, 'attribute cleanup failure to final step');
            unlike($changed, qr{Resume with:|\[6/6\] Verify configuration OK}, 'never repeat advice for a replaced checkpoint');
        }
        local $ENV{MB53_STOP} = 1;
        my $cpan = $start->('progress-cpan');
        is($?, 47 << 8, 'retain CPAN exit status');
        like($cpan, qr{\[3/6\] Install and verify Perl modules FAILED \(exit 47\).*Resume with: .*--resume -c \Q$dir/progress-cpan.conf\E}s,
            'repeat recovery command after failure');
        unlike($cpan, qr{\[3/6\].*modules OK|\[4/6\]}, 'no false completion or later stage');
        my $retry = 'bash "$MB51_DIR/configure" --resume -c "$MB51_DIR/progress-cpan.conf"';
        {
            local $ENV{MB53_DRIFT} = 42;
            my $blocked = qx{/usr/bin/script -qec '$retry' /dev/null </dev/null 2>&1};
            is($?, 42 << 8, 'retain resume schema error');
            like($blocked, qr{\[3/5\] Check database credentials and schema FAILED \(exit 42\).*Resume with: .*--resume -c \Q$dir/progress-cpan.conf\E}s,
                'repeat command on verified resume failure');
            unlike($blocked, qr{\[4/5\]|start manually}, 'stop before IRC and launch advice');
        }
        my $done = qx{/usr/bin/script -qec '$retry' /dev/null </dev/null 2>&1};
        is($?, 0, 'terminal resume completes') or diag $done;
        my @steps = $done =~ /\[(\d)\/5\] [^\n]*? (IN PROGRESS|OK)\r?$/mg;
        is_deeply(\@steps, [map { ($_, 'IN PROGRESS', $_, 'OK') } 1..5], 'five ordered resume steps');
        unlike($done, qr/Set up the database|FAILED/, 'no provisioning on resume');
        my $bad = qx{/usr/bin/script -qec '$retry' /dev/null </dev/null 2>&1};
        isnt($?, 0, 'missing checkpoint stops resume');
        like($bad, qr{\[1/5\] .*FAILED}, 'identify failed checkpoint verification');
        unlike($bad, qr{Resume with:|\[2/5\]}, 'no advice for missing checkpoint');
    }
    {
        local $ENV{MB86_CUT} = 'replace';
        local $ENV{MB59_IMPORT_RC} = 52;
        my $before = $read->('events');
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/import.conf" 2>&1};
        is($?, 52 << 8, 'import validated SQL despite replacement and propagate its failure');
        is($read->('install/mediabot.sql'), "SELECT 2;\n", 'source changed during CREATE');
        ok(!glob("$dir/run/.schema.*"), 'no staging file left after import');
        $stub->('install/mediabot.sql', $schema_sql);
        is(substr($read->('events'), length $before), "sudo\nsudo\ncreate\n", 'no CPAN after failed import');
        unlike($out, qr/If interrupted, resume/, 'never offer recovery after failed import');
        ok(!-e "$dir/run/import.conf.quick-resume" && !glob("$dir/run/.quick.*"),
            'failed import leaves no checkpoint or staging file');
    }
    for my $kind (qw(file link)) {
        local $ENV{MB60_COLLISION} = $kind;
        my $marker = "$dir/run/$kind.conf.quick-resume";
        my $before = $read->('events');
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/$kind.conf" 2>&1};
        isnt($?, 0, "stop on late checkpoint collision ($kind)");
        like($out, qr/Database import completed.*checkpoint/i, 'warn about existing database');
        unlike($out, qr/If interrupted, resume|Configuration completed/, 'no misleading success or resume advice');
        is(substr($read->('events'), length $before), "sudo\nsudo\ncreate\n", 'no CPAN or IRC after conflict');
        ok($kind eq 'link' ? (-l $marker && readlink($marker) eq 'absent')
                           : (-f $marker && $read->("run/$kind.conf.quick-resume") eq "keep me\n"),
            'preserve the entry created during import');
        ok(!glob("$dir/run/.quick.*"), 'clean staging file on conflict');
    }
    {
        local $ENV{MB61_SWAP} = "$dir/run/late.conf.quick-resume";
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/late.conf" 2>&1};
        isnt($?, 0, 'quick setup detects replacement after IRC commit');
        unlike($out, qr/Configuration completed/, 'no false quick success');
        ok(-f $ENV{MB61_SWAP} && $read->('run/late.conf.quick-resume') eq "replacement\n",
            'preserve late replacement after quick setup');
    }
    {
        my ($real) = grep { -x $_ } map { "$_/mv" } split /:/, $ENV{PATH};
        local $ENV{MB71_MV} = $real;
        $stub->('bin/mv', <<'SH');
#!/bin/sh
"$MB71_MV" "$@" || exit $?
case "$4" in
    */.cleanup.*/checkpoint)
        printf 'replacement\n' > "$MB51_DIR/new.log"
        "$MB71_MV" "$MB51_DIR/new.log" "$MB51_DIR/configure.log" ;;
esac
SH
        my $file = "$dir/log-loss.conf";
        my $marker = "$dir/run/log-loss.conf.quick-resume";
        my $start = length $read->('events');
        for my $mode (qw(quick resume)) {
            my $out = $mode eq 'quick'
                ? qx{printf '%s\\n' '' '' '' y | $run -c "$file" 2>&1}
                : qx{bash "$dir/configure" --resume -c "$file" </dev/null 2>&1};
            isnt($?, 0, "late log replacement stops $mode");
            unlike($out, qr/Configuration completed/, 'no false success');
            is($read->('configure.log'), "replacement\n", 'replacement log untouched');
            ok(-f $marker, "checkpoint available after $mode log failure");
            like($out, qr/Restored .*log-loss\.conf\.quick-resume/, 'report restored path');
        }
        unlink "$dir/bin/mv" or die $!;
        my $retry = qx{bash "$dir/configure" --resume -c "$file" </dev/null 2>&1};
        is($?, 0, 'resume after repairing log') or diag $retry;
        ok(!-e $marker, 'successful retry clears checkpoint');
        my @creates = substr($read->('events'), $start) =~ /^create$/mg;
        is(scalar @creates, 1, 'no repeat provisioning');
    }
    {
        my ($real) = grep { -x $_ } map { "$_/rm" } split /:/, $ENV{PATH};
        local $ENV{MB71_RM} = $real;
        $stub->('bin/rm', <<'SH');
#!/bin/sh
"$MB71_RM" "$@" || exit $?
case "$2" in
    */.cleanup.*/checkpoint)
        printf 'replacement\n' > "$MB51_DIR/new.log"
        mv "$MB51_DIR/new.log" "$MB51_DIR/configure.log" ;;
esac
SH
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "$dir/after.conf" 2>&1};
        isnt($?, 0, 'report failure of final log write');
        like($out, qr/checkpoint removed.*Do not repeat database setup/, 'distinguish completed cleanup');
        unlike($out, qr/Configuration completed|Restored /, 'no false success or restoration');
        ok(!-e "$dir/run/after.conf.quick-resume", 'do not recreate a completed checkpoint');
        unlink "$dir/bin/rm" or die $!;
    }
    {
        local $ENV{MB79_PATH} = "$dir/O'Brien test.conf";
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB79_PATH" 2>&1};
        is($?, 0, 'quick setup with spaces and apostrophe') or diag $out;
        my @commands = $out =~ /^  (\(cd -- .*\))$/mg;
        is(scalar @commands, 2, 'separate checks from manual startup');
        local $ENV{MB79_COMMANDS} = join "\n", @commands;
        my $args = qx{bash -c 'function perl { printf "%s\\n" "\$PWD" "\$@"; }; cd / && eval "\$MB79_COMMANDS"'};
        is($args, join("\n", $dir, qw(-I. -c mediabot.pl), $dir, 'tools/check_schema_drift.pl',
            "--conf=$ENV{MB79_PATH}", qw(--strict --types --indexes), $dir, 'mediabot.pl',
            "--conf=$ENV{MB79_PATH}", ''), 'Bash passes exact paths to simulated Perl from outside project');
    }
    {
        local $ENV{MB93_ENGINE} = 'CHANNEL';
        my $before = $read->('events');
        my $out = qx{printf '%s\\n' '' '' '' y | $run -c "\$MB51_DIR/engine.conf" 2>&1};
        isnt($?, 0, 'unexpected engine after import blocks initial IRC setup');
        like($out, qr/fixture rollback.*requires InnoDB for CHANNEL/s, 'rollback before IRC inserts');
        unlike(substr($read->('events'), length $before), qr/NETWORK|SERVERS|CHANNEL/, 'no partial IRC records');
        ok(-f "$dir/run/engine.conf.quick-resume", 'keep recovery point after import');
    }
    {
        my $offset = length $read->('install/configure.log');
        local $ENV{MB94_CHANGE} = 1;
        my $out = qx{printf '%s\\n' '' First room y | $run -c "\$MB51_DIR/readback.conf" 2>&1};
        isnt($?, 0, 'reject changed channel before commit');
        like($out, qr/fixture rollback.*IRC records differ/s, 'roll back mismatched new rows');
        unlike($out, qr/unexpected commit|IRC settings saved|Configuration completed/, 'no commit or success on mismatch');
        ok(-f "$dir/run/readback.conf.quick-resume", 'retain checkpoint on readback failure');
        for my $text ($out, substr($read->('install/configure.log'), $offset)) {
            like($text, qr/Pending IRC commit: Console channel .*IRC transaction rolled back/s, 'report rollback after provisional writes');
            unlike($text, qr/Network .* added|IRC Server .* added|Console channel .* created/, 'no premature creation notices');
        }
        my $retry = 'bash "$MB51_DIR/configure" --resume -c "$MB51_DIR/readback.conf"';
        my $repeat = qx{$retry </dev/null 2>&1};
        isnt($?, 0, 'resume verifies newly inserted rows too');
        like($repeat, qr/fixture rollback.*IRC records differ/s, 'rollback on repeated mismatch');
        {
            local $ENV{MB95_FAIL} = 1;
            my $failed = qx{$retry </dev/null 2>&1};
            isnt($?, 0, 'rollback refusal stops recovery');
            like($failed, qr/Rollback failed.*Check the database/, 'report uncertain outcome');
            unlike($failed, qr/transaction rolled back|IRC settings saved/, 'no false rollback or commit');
            like($read->('install/configure.log'), qr/Rollback failed.*Check the database/, 'log rollback refusal');
            ok(-f "$dir/run/readback.conf.quick-resume", 'retain recovery state on rollback refusal');
        }
        local $ENV{MB94_CHANGE} = 0;
        local $ENV{MB94_SAVED} = 1;
        my $before = $read->('events');
        my $saved = qx{$retry </dev/null 2>&1};
        is($?, 0, 'resume accepts previously saved matching records') or diag $saved;
        like($saved, qr/IRC settings already saved/, 'explain reuse');
        is($read->('events'), $before, 'no duplicate inserts on matching resume');
    }
    {
        local $ENV{MB96_SQL} = 1;
        for my $retry (0, 1) {
            local $ENV{MB95_FAIL} = $retry;
            my $offset = length $read->('install/configure.log');
            my $out = $retry
                ? qx{bash "\$MB51_DIR/configure" --resume -c "\$MB51_DIR/sqlfail.conf" </dev/null 2>&1}
                : qx{printf '%s\\n' '' First room y | $run -c "\$MB51_DIR/sqlfail.conf" 2>&1};
            isnt($?, 0, 'server insert error stops setup');
            is(scalar(() = $out =~ /rollback attempt/g), 1, 'attempt rollback exactly once');
            ok(-f "$dir/run/sqlfail.conf.quick-resume", 'keep checkpoint after SQL error');
            my $result = $retry ? qr/Rollback failed\. Check the database/ : qr/IRC transaction rolled back/;
            for my $text ($out, substr($read->('install/configure.log'), $offset)) {
                like($text, qr/Pending IRC commit: Network.*failed before commit \(DBI error 1234\).*--resume.*$result/s,
                    'resolve pending network write with explicit transaction outcome');
                unlike($text, qr/sensitive SQL values|unexpected commit|IRC settings saved|Configuration completed/,
                    'no raw SQL values, commit or success');
                unlike($text, qr/transaction rolled back/, 'no false rollback') if $retry;
            }
        }
    }
    {
        my $retry = 'bash "$MB51_DIR/configure" --resume -c "$MB51_DIR/commit.conf"';
        my $before;
        for my $mode (qw(lost false)) {
            local $ENV{MB97_COMMIT} = $mode;
            local $ENV{MB94_SAVED} = $mode eq 'false';
            my $offset = length $read->('install/configure.log');
            my $out = $mode eq 'lost'
                ? qx{printf '%s\\n' '' First room y | $run -c "\$MB51_DIR/commit.conf" 2>&1}
                : qx{$retry </dev/null 2>&1};
            isnt($?, 0, "unconfirmed commit stops setup ($mode)");
            ok(-f "$dir/run/commit.conf.quick-resume", 'retain checkpoint for verification');
            for my $text ($out, substr($read->('install/configure.log'), $offset)) {
                like($text, qr/IRC commit outcome unknown .*DBI error 1234.*check the database.*--resume/,
                    'explain uncertain outcome and recovery');
                unlike($text, qr/sensitive detail|rollback|rolled back|IRC settings (?:already )?saved|Configuration completed/i,
                    'no driver details, rollback or false success');
            }
            $before = $read->('events') if $mode eq 'lost';
        }
        local $ENV{MB94_SAVED} = 1;
        my $out = qx{$retry </dev/null 2>&1};
        is($?, 0, 'recover after lost commit acknowledgement') or diag $out;
        like($out, qr/IRC settings already saved/, 'matching rows confirmed');
        is($read->('events'), $before, 'neither retry duplicates the inserts');
        ok(!-e "$dir/run/commit.conf.quick-resume", 'clear checkpoint after successful recovery');
    }
    {
        my $retry = 'bash "$MB51_DIR/configure" --resume -c "$MB51_DIR/begin.conf"';
        for my $mode (qw(false exception)) {
            local $ENV{MB98_BEGIN} = $mode;
            my $offset = length $read->('install/configure.log');
            my $before = length $read->('events');
            my $out = $mode eq 'false'
                ? qx{printf '%s\\n' '' First room y | $run -c "\$MB51_DIR/begin.conf" 2>&1}
                : qx{$retry </dev/null 2>&1};
            isnt($?, 0, "failed transaction start stops setup ($mode)");
            unlike(substr($read->('events'), $before), qr/NETWORK|SERVERS|CHANNEL/, 'no IRC inserts');
            ok(-f "$dir/run/begin.conf.quick-resume", 'retain checkpoint after failed start');
            for my $text ($out, substr($read->('install/configure.log'), $offset)) {
                like($text, qr/Cannot start IRC transaction \(DBI error 1234\).*No IRC settings written.*--resume/,
                    'explain transaction start failure and recovery');
                unlike($text, qr/sensitive driver detail|rollback|rolled back|unexpected commit|Pending IRC commit|IRC settings saved|Configuration completed/i,
                    'no raw error, rollback, commit or success');
            }
        }
        my $out = qx{$retry </dev/null 2>&1};
        is($?, 0, 'resume when transaction start succeeds') or diag $out;
        like($out, qr/IRC settings saved/, 'confirm recovered setup');
        ok(!-e "$dir/run/begin.conf.quick-resume", 'clear checkpoint after recovery');
    }
    {
        my $retry = 'bash "$MB51_DIR/configure" --resume -c "$MB51_DIR/reads.conf"';
        for my $mode (qw(missing invalid)) {
            local $ENV{MB99_READ} = $mode;
            my $offset = length $read->('install/configure.log');
            my $before = length $read->('events');
            my $out = $mode eq 'missing'
                ? qx{printf '%s\\n' '' First room y | $run -c "\$MB51_DIR/reads.conf" 2>&1}
                : qx{$retry </dev/null 2>&1};
            isnt($?, 0, "reject $mode IRC query result");
            if ($mode eq 'missing') {
                unlike(substr($read->('events'), $before), qr/NETWORK|SERVERS|CHANNEL/, 'unknown occupancy blocks inserts');
            } else {
                like($out, qr/Pending IRC commit: Console channel/, 'verification follows provisional writes');
            }
            my $reason = $mode eq 'missing' ? qr/Cannot determine whether IRC settings exist/ : qr/Cannot verify IRC settings/;
            for my $text ($out, substr($read->('install/configure.log'), $offset)) {
                like($text, qr/$reason.*--resume.*IRC transaction rolled back/, 'explain failed read and rollback');
                unlike($text, qr/unexpected commit|IRC settings saved|Configuration completed/, 'no commit or success');
            }
            ok(-f "$dir/run/reads.conf.quick-resume", 'preserve checkpoint after failed read');
        }
        my $out = qx{$retry </dev/null 2>&1};
        is($?, 0, 'recover with valid SQL results') or diag $out;
    }
    {
        my $retry = 'bash "$MB51_DIR/configure" --resume -c "$MB51_DIR/network-id.conf"';
        for my $id (qw(missing 0 12x)) {
            local $ENV{MB2100_ID} = $id;
            my $offset = length $read->('install/configure.log');
            my $before = length $read->('events');
            my $out = $id eq 'missing'
                ? qx{printf '%s\\n' '' First room y | $run -c "\$MB51_DIR/network-id.conf" 2>&1}
                : qx{$retry </dev/null 2>&1};
            isnt($?, 0, "reject network ID $id");
            my $events = substr($read->('events'), $before);
            like($events, qr/^NETWORK /m, 'network insert attempted');
            unlike($events, qr/^(?:SERVERS|CHANNEL) /m, 'no dependent IRC inserts');
            like($out, qr/fixture rollback/, 'roll back network insert');
            unlike($out, qr/uninitialized value|unexpected commit|IRC settings saved|Configuration completed/i,
                'no undefined ID warning, commit or success');
            like(substr($read->('install/configure.log'), $offset),
                qr/invalid IRC network ID.*--resume.*IRC transaction rolled back/, 'log reason and recovery');
            ok(-f "$dir/run/network-id.conf.quick-resume", 'keep checkpoint for valid network ID');
        }
        my $out = qx{$retry </dev/null 2>&1};
        is($?, 0, 'recover with valid network ID') or diag $out;
        like($out, qr/Pending IRC commit: IRC server irc\.undernet\.org$/m,
            'resume identifies the server without an ID lookup');
    }
    {
        local $ENV{MB53_STOP} = 1;
        local $ENV{MB2102_CONF} = "$dir/other user's.conf";
        mkdir "$dir/outside" or die $!;
        my $partial = qx{printf '%s\\n' '' First room y | $run -c "\$MB2102_CONF" 2>&1};
        is($?, 47 << 8, 'interrupt setup with a custom path');
        my ($command) = $partial =~ /^If interrupted, resume with: (.+)$/m;
        my $check = qx{bash "\$MB51_DIR/configure" --check -c "\$MB2102_CONF" 2>&1};
        my ($advice) = $check =~ /Unfinished quick installation\. Use (.+)$/m;
        is($advice, $command, 'preflight repeats the same recovery command');
        local $ENV{MB2102_RETRY} = $command // 'exit 1';
        my $out = qx{cd "\$MB51_DIR/outside" && bash -c "\$MB2102_RETRY" </dev/null 2>&1};
        is($?, 0, 'printed command resumes from outside the project') or diag $out;
        like($out, qr/Configuration completed after resume/, 'recover the selected configuration');
    }
    local $ENV{MB53_STOP} = 1;
    my $resume = 'bash "$MB51_DIR/configure" --resume -c "$MB51_DIR/resume.conf"';
    my $partial = qx{printf '%s\\n' '' WrongBot old e /2 RetryBot retry y | $run -c "\$MB51_DIR/resume.conf" 2>&1};
    is($?, 47 << 8, 'interrupt quick install after database setup');
    unlike($partial, qr/start manually/, 'no launch advice while interrupted');
    like($partial, qr/--resume/, 'show the recovery command');
    my $marker = 'run/resume.conf.quick-resume';
    ok(-f "$dir/$marker", 'save private checkpoint after provisioning');
    ok(!-e "$dir/run/failed.conf.quick-resume", 'no checkpoint on failed SQL');
    ok(!-e "$dir/run/mediabot.conf.quick-resume", 'no checkpoint after success');
    if (-f "$dir/$marker") {
        my $before = $read->('events');
        my $original = $read->('resume.conf');
        my $log = $read->('configure.log');
        for my $mode ('--check', '--quick', '--sync-only --yes', '') {
            my $out = qx{bash "\$MB51_DIR/configure" $mode -c "\$MB51_DIR/resume.conf" </dev/null 2>&1};
            isnt($?, 0, "unfinished setup stops wizard ($mode)");
            like($out, qr{[.]/configure --resume -c \Q$dir/resume.conf\E}, "exact recovery command ($mode)");
        }
        ok($read->('configure.log') eq $log, 'keep interruption log');
        ok($read->('resume.conf') eq $original, 'leave resumable configuration untouched');
        is($read->('events'), $before, 'no installer activity before explicit resume');
        {
            my $verifier = 'install/cpan_install.sh';
            my $helper = 'install/install_perl_module.sh';
            my $normal = $read->($verifier);
            chmod 0600, "$dir/$verifier" or die $!;
            my $broken = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'unusable verifier stops resume');
            like($broken, qr/Missing or non-executable .*cpan_install\.sh/, 'identify the broken verifier');
            $stub->($verifier, "#!/bin/sh\nexit 42\n");
            my $error = qx{$resume </dev/null 2>&1};
            is($?, 42 << 8, 'preserve unexpected verifier status');
            like($error, qr/verification failed.*42/, 'report verifier failure');
            $stub->($verifier, "#!/bin/sh\nexit 1\n");
            unlink "$dir/$helper" or die $!;
            my $missing = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'missing install helper stops recovery');
            like($missing, qr/Missing or non-executable .*install_perl_module\.sh/, 'identify the missing helper');
            is($read->('events'), $before, 'no sudo or SQL for broken installer files');
            ok(-f "$dir/$marker", 'keep checkpoint for repair');
            $stub->($helper, "#!/bin/sh\nexit 0\n");
            {
                my $bin = "$dir/resume-bin";
                make_path($bin);
                for my $tool (qw(bash id dirname flock stat cat sha256sum perl date tee sudo mariadb_config)) {
                    my ($path) = grep { -x $_ } map { "$_/$tool" } split /:/, $ENV{PATH};
                    symlink $path, "$bin/$tool" or die "link $tool: $!";
                }
                local $ENV{PATH} = $bin;
                my $tools = qx{$resume </dev/null 2>&1};
                is($?, 1 << 8, 'stop before CPAN when build tools are missing');
                like($tools, qr/apt-get install coreutils perl build-essential tar curl\n/,
                    'one package list for missing build tools, no database client');
                is($read->('events'), $before, 'no sudo before build prerequisites pass');
                ok(-f "$dir/$marker", 'keep checkpoint while tools are missing');
                unlink "$bin/sudo" or die $!;
                my $no_sudo = qx{$resume </dev/null 2>&1};
                like($no_sudo, qr/Required command not found: sudo/, 'include missing sudo in advice');
                $stub->($verifier, $normal);
                local $ENV{MB53_DRIFT} = 42;
                my $ready = qx{$resume </dev/null 2>&1};
                is($?, 42 << 8, 'verified modules reach schema check without build tools or sudo') or diag $ready;
                $stub->($verifier, "#!/bin/sh\nexit 1\n");
            }
            $stub->($helper, '');
            my $empty = qx{$resume </dev/null 2>&1};
            like($empty, qr/install_perl_module\.sh/, 'identify empty CPAN helper');
            is($read->('events'), $before, 'empty helper never reaches sudo');
            $stub->($helper, "#!/bin/sh\nexit 0\n");
            my $retry = qx{$resume </dev/null 2>&1};
            is($?, 47 << 8, 'missing modules still trigger CPAN and propagate interruption');
            is($read->('events'), $before . "sudo\n", 'one CPAN attempt only');
            $before = $read->('events');
            $stub->($verifier, $normal);
            unlink "$dir/$helper" or die $!;
        }
        SKIP: {
            my $checkpoint = $read->($marker);
            skip 'Linux descriptor fault injection unavailable', 17 unless -d '/proc/self/fd' && -w '/dev/full';
            for my $phase (qw(before rollback after)) {
                local $ENV{MB72_LOG} = $phase;
                my $out = qx{$resume </dev/null 2>&1};
                isnt($?, 0, "IRC log failure $phase commit stops resume");
                like($out, qr/Cannot write .*install\/configure\.log/, 'identify failed IRC log');
                unlike($out, qr/IRC settings saved|Configuration completed/, 'no false success');
                ok(-f "$dir/$marker" && $read->($marker) eq $checkpoint, 'preserve recovery checkpoint');
                if ($phase eq 'before') {
                    like($out, qr/fixture rollback/, 'roll back on failed log');
                    unlike($out, qr/fixture commit/, 'no commit on failed log');
                } elsif ($phase eq 'rollback') {
                    like($out, qr/Rollback failed.*Check the database/, 'require review if rollback fails');
                    unlike($out, qr/fixture commit|transaction rolled back/, 'no incorrect transaction outcome');
                } else {
                    like($out, qr/fixture commit.*already committed/s, 'report committed transaction');
                }
            }
            $before = $read->('events');
        }
        my ($secret) = $original =~ /^MAIN_PROG_DBPASS=(\w+)$/m;
        unlike($read->($marker), qr/\Q$secret\E/, 'no credentials in checkpoint');
        is((stat "$dir/$marker")[2] & 0777, 0600, 'private checkpoint');
        {
            open my $owner, '<', "$dir/resume.conf" or die $!;
            flock($owner, LOCK_EX | LOCK_NB) or die $!;
            my $locked = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'reject concurrent resume');
            like($locked, qr/Another quick installation/, 'explain active installation');
            close $owner;
        }
        $stub->('resume.conf', $original . "# changed\n");
        chmod 0600, "$dir/resume.conf";
        my $preview_changed = qx{bash "$dir/configure" --check -c "$dir/resume.conf" 2>&1};
        like($preview_changed, qr/Configuration or checkpoint changed/, 'preview detects configuration drift');
        unlike($preview_changed, qr/--resume|Prerequisites OK/, 'no unusable recovery advice');
        my $changed = qx{$resume </dev/null 2>&1};
        isnt($?, 0, 'reject changed configuration');
        is($read->('events'), $before, 'no actions on mismatch');
        $stub->('resume.conf', $original);
        chmod 0600, "$dir/resume.conf";
        {
            local $ENV{MB53_DRIFT} = 42;
            my $drift = qx{$resume </dev/null 2>&1};
            is($?, 42 << 8, 'preserve failed database recheck status');
            ok(-e "$dir/$marker", 'retain checkpoint on failed recheck');
            is($read->('events'), $before, 'no IRC writes before a clean recheck');
        }
        {
            local $ENV{MB53_CONFLICT} = 1;
            my $mismatch = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'stop on conflicting IRC settings');
            is($read->('events'), $before, 'no overwrites on IRC mismatch');
            ok(-e "$dir/$marker", 'retain checkpoint for review');
        }
        my $checkpoint = $read->($marker);
        for my $table (qw(NETWORK SERVERS CHANNEL)) {
            local $ENV{MB93_ENGINE} = $table;
            my $out = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'nontransactional imported table blocks resume');
            like($out, qr/requires InnoDB for \Q$table\E\./, 'identify actual engine mismatch');
            is($read->('events'), $before, 'no IRC writes on wrong engine');
            ok($read->($marker) eq $checkpoint, 'preserve checkpoint on engine mismatch');
        }
        for my $file (qw(mediabot.pl Mediabot/IRC/Recovery.pm Mediabot/IRC/Timer.pm
                         Mediabot/IRC/OutputRules.pm Mediabot/Channel/FloodRules.pm
                         mediabot.sample.conf install/configure.pl tools/check_schema_drift.pl install/configure_config.pl
                         install/cpan_install.sh)) {
            my $body = $read->($file);
            $stub->($file, '');
            my $check = qx{bash "$dir/configure" --check -c "$dir/resume.conf" </dev/null 2>&1};
            like($check, qr/\Q$file\E/, "preview identifies empty $file");
            unlike($check, qr/--resume|Prerequisites OK/, 'no unusable recovery command');
            my $out = qx{$resume </dev/null 2>&1};
            isnt($?, 0, "reject empty $file during resume");
            like($out, qr/\Q$file\E/, 'name the damaged file');
            unlike($out, qr/Configuration completed/, 'no false completion');
            ok(-f "$dir/$marker" && $read->($marker) eq $checkpoint, 'preserve recovery state');
            is($read->('events'), $before, 'no sudo or IRC changes');
            $stub->($file, $body);
        }
        {
            my $file = 'Mediabot/IRC/Timer.pm';
            my $body = $read->($file);
            $stub->($file, "# truncated\n__END__\n1;\n");
            my $out = qx{$resume </dev/null 2>&1};
            is($?, 1 << 8, 'code-free indirect dependency blocks resume');
            like($out, qr/\Q$file\E \(no code found\)/, 'resume identifies truncated module');
            ok($read->($marker) eq $checkpoint, 'preserve checkpoint for repair');
            is($read->('events'), $before, 'no installer activity before repair');
            $stub->($file, "# one\n# two\n<<<<<<< HEAD\n1;\n||||||| base\n0;\n=======\n2;\n>>>>>>> topic\n");
            my $conflict = qx{$resume </dev/null 2>&1};
            is($?, 1 << 8, 'diff3 conflict blocks resume');
            like($conflict, qr/\Q$file\E:3 \(unresolved Git conflict\)/, 'line numbers restart in indirect modules');
            ok($read->($marker) eq $checkpoint, 'conflict preserves checkpoint');
            is($read->('events'), $before, 'no installer activity on conflict');
            $stub->($file, $body);
        }
        {
            my $verifier = 'install/cpan_install.sh';
            my $normal = $read->($verifier);
            $stub->($verifier, <<'SH');
#!/bin/sh
echo changed >> "$MB51_DIR/run/resume.conf.quick-resume"
SH
            my $out = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'checkpoint edit during verification stops resume');
            like($out, qr/Checkpoint changed/, 'explain checkpoint conflict');
            is($read->('events'), $before, 'no IRC writes after checkpoint edit');
            ok(-f "$dir/$marker" && $read->($marker) eq $checkpoint . "changed\n", 'keep edited checkpoint');
            $stub->($verifier, $normal);
            $stub->($marker, $checkpoint);
            chmod 0600, "$dir/$marker" or die $!;
        }
        {
            local $ENV{MB61_SWAP} = "$dir/$marker";
            my $out = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'resume detects replacement after IRC commit');
            unlike($out, qr/Configuration completed/, 'no false resume success');
            ok(-f "$dir/$marker" && $read->($marker) eq "replacement\n", 'preserve replacement after resume');
            $stub->($marker, $checkpoint);
            chmod 0600, "$dir/$marker" or die $!;
            $before = $read->('events');
        }
        {
            # Inject a replacement at the final filesystem operation, after stat.
            local $ENV{MB62_PATH} = "$dir/$marker";
            local $ENV{MB62_MV};
            for my $tool (qw(rm mv)) {
                my ($real) = grep { -x $_ } map { "$_/$tool" } split /:/, $ENV{PATH};
                $ENV{MB62_MV} = $real if $tool eq 'mv';
                $stub->("bin/$tool", "#!/bin/sh\nreal='$real'\n" . <<'SH');
if [ "$2" = "$MB62_PATH" ] || { [ "$3" = "$MB62_PATH" ] && [ "$1" = "-T" ]; }; then
    printf 'late entry\n' > "$MB62_PATH.new"
    "$MB62_MV" -T -- "$MB62_PATH.new" "$MB62_PATH"
    "$real" "$@" || exit $?
    if [ "$MB62_SECOND" = yes ]; then printf 'new owner\n' > "$MB62_PATH"; fi
    exit 0
fi
exec "$real" "$@"
SH
            }
            for my $second (qw(no yes)) {
                local $ENV{MB62_SECOND} = $second;
                my $out = qx{$resume </dev/null 2>&1};
                isnt($?, 0, 'detect replacement at cleanup');
                unlike($out, qr/Configuration completed/, 'no success on cleanup conflict');
                my $expected = $second eq 'yes' ? "new owner\n" : "late entry\n";
                ok(-f "$dir/$marker" && $read->($marker) eq $expected, 'preserve current entry');
                if ($second eq 'no') {
                    ok(!glob("$dir/run/.cleanup.*"), 'remove private directory after restoration');
                } else {
                    my @held = glob("$dir/run/.cleanup.*/checkpoint");
                    ok(@held == 1 && index($out, $held[0]) >= 0, 'report private copy when name is occupied');
                    ok(@held == 1 && $read->(substr($held[0], length($dir) + 1)) eq "late entry\n",
                        'preserve displaced entry');
                }
                $stub->($marker, $checkpoint);
                chmod 0600, "$dir/$marker" or die $!;
            }
            unlink "$dir/bin/rm", "$dir/bin/mv";
            $before = $read->('events');
        }
        {
            my ($real) = grep { -x $_ } map { "$_/rm" } split /:/, $ENV{PATH};
            local $ENV{MB63_RM} = $real;
            local $ENV{MB63_PATH} = "$dir/$marker";
            $stub->('bin/rm', <<'SH');
#!/bin/sh
case "$2" in
    */.cleanup.*/checkpoint)
        if [ "$MB63_BUSY" = yes ]; then printf 'new owner\n' > "$MB63_PATH"; fi
        exit 62 ;;
esac
exec "$MB63_RM" "$@"
SH
            for my $busy (qw(no yes)) {
                local $ENV{MB63_BUSY} = $busy;
                my @prior = glob("$dir/run/.cleanup.*/checkpoint");
                my $out = qx{$resume </dev/null 2>&1};
                isnt($?, 0, 'interrupted cleanup fails');
                unlike($out, qr/Configuration completed/, 'no false success after removal failure');
                my @after = glob("$dir/run/.cleanup.*/checkpoint");
                if ($busy eq 'no') {
                    ok(-f "$dir/$marker" && $read->($marker) eq $checkpoint, 'restore original recovery data');
                    is(scalar @after, scalar @prior, 'no stranded private checkpoint');
                    like($out, qr/Restored.*resume\.conf\.quick-resume/, 'explain restoration');
                } else {
                    ok(-f "$dir/$marker" && $read->($marker) eq "new owner\n", 'never replace a new owner');
                    is(scalar @after, 1 + @prior, 'keep private checkpoint on collision');
                    like($out, qr/Checkpoint conflict.*resume\.conf\.quick-resume.*cleanup\./, 'report both paths');
                }
                $stub->($marker, $checkpoint);
                chmod 0600, "$dir/$marker" or die $!;
            }
            unlink "$dir/bin/rm" or die $!;
            $before = $read->('events');
        }
        {
            # Kill only the isolated Bash cleanup subshell before its private unlink.
            $stub->('stop-cleanup', <<'SH');
rm() {
    case "$2" in
        */.cleanup.*/checkpoint) kill -KILL "$BASHPID" ;;
        *) command rm "$@" ;;
    esac
}
SH
            my @prior = glob("$dir/run/.cleanup.*/checkpoint");
            my %prior = map { $_ => 1 } @prior;
            local $ENV{BASH_ENV} = "$dir/stop-cleanup";
            my $out = qx{$resume </dev/null 2>&1};
            isnt($?, 0, 'abrupt cleanup stop fails');
            ok(!-e "$dir/$marker", 'public checkpoint already moved');
            my @held = grep { !$prior{$_} } glob("$dir/run/.cleanup.*/checkpoint");
            is(scalar @held, 1, 'one new private checkpoint');
            delete $ENV{BASH_ENV};
            if (@held == 1) {
                my $check = qx{bash "$dir/configure" --check -c "$dir/resume.conf" 2>&1};
                like($check, qr/--resume/, 'guide ordinary checks to recovery');
                my $other = qx{bash "$dir/configure" --resume -c "$dir/mediabot.conf" 2>&1};
                isnt($?, 0, 'another configuration cannot claim the checkpoint');
                my $copy = "$dir/run/.cleanup.12345678";
                mkdir $copy, 0700 or die $!;
                (my $note = $held[0]) =~ s{/checkpoint$}{/resume.conf.quick-resume};
                copy($note, "$copy/resume.conf.quick-resume") or die $!;
                copy($held[0], "$copy/checkpoint") or die $!;
                chmod 0600, "$copy/resume.conf.quick-resume", "$copy/checkpoint";
                my $preview = 'bash "$MB51_DIR/configure" --check -c "$MB51_DIR/resume.conf"';
                my $log_before = $read->('configure.log');
                my $events_before = $read->('events');
                chmod 0644, "$copy/checkpoint" or die $!;
                for my $command ($preview, $resume) {
                    my $unsafe = qx{$command </dev/null 2>&1};
                    isnt($?, 0, 'do not choose a copy beside an unsafe candidate');
                    like($unsafe, qr/Unsafe cleanup files/, 'explain permissions conflict');
                    unlike($unsafe, qr/--resume|Prerequisites OK/, 'no unsafe recovery suggestion');
                }
                chmod 0600, "$copy/checkpoint" or die $!;
                my $multiple = qx{$preview </dev/null 2>&1};
                like($multiple, qr/Multiple interrupted cleanups/, 'preview reports ambiguous cleanup');
                unlike($multiple, qr/--resume|Prerequisites OK/, 'do not suggest ambiguous recovery');
                my $ambiguous = qx{$resume </dev/null 2>&1};
                isnt($?, 0, 'reject ambiguous recovery');
                like($ambiguous, qr/Multiple interrupted cleanups/, 'explain ambiguity');
                ok(-f $held[0] && -f "$copy/checkpoint" && !-e "$dir/$marker", 'neither copy moved');
                unlink "$copy/resume.conf.quick-resume", "$copy/checkpoint";
                rmdir $copy or die $!;
                open my $edit, '>>', $held[0] or die $!;
                print {$edit} "changed\n";
                close $edit;
                my $broken = qx{$preview </dev/null 2>&1};
                like($broken, qr/Invalid cleanup checkpoint/, 'preview reports corrupted private copy');
                unlike($broken, qr/--resume|Prerequisites OK/, 'no advice to resume corrupt data');
                is($read->('events'), $events_before, 'no installer activity for invalid previews');
                ok($read->('configure.log') eq $log_before, 'invalid previews preserve log');
                my $changed = qx{$resume </dev/null 2>&1};
                isnt($?, 0, 'reject changed private checkpoint');
                ok(-f $held[0] && !-e "$dir/$marker", 'changed file stays private');
                truncate $held[0], length($checkpoint) or die $!;
                my $irc_log = "$dir/install/configure.log";
                rename $irc_log, "$irc_log.saved" or die $!;
                mkdir $irc_log or die $!;
                for my $command ($preview, $resume) {
                    my $blocked = qx{$command </dev/null 2>&1};
                    like($blocked, qr/\Q$irc_log\E/, 'identify unusable IRC log before recovery');
                    ok(-f $held[0] && !-e "$dir/$marker", 'blocked log keeps private checkpoint in place');
                }
                rmdir $irc_log or die $!;
                rename "$irc_log.saved", $irc_log or die $!;
                my $irc = "$dir/install/configure.pl";
                rename $irc, "$irc.saved" or die $!;
                for my $command ($preview, $resume) {
                    my $missing = qx{$command </dev/null 2>&1};
                    isnt($?, 0, 'missing IRC script blocks recovery');
                    like($missing, qr/install\/configure\.pl/, 'name missing IRC script before restoration');
                    unlike($missing, qr/--resume|Recovered interrupted cleanup/, 'no premature recovery');
                    ok(-f $held[0] && !-e "$dir/$marker", 'leave private checkpoint in place');
                }
                rename "$irc.saved", $irc or die $!;
                is($read->('events'), $events_before, 'no installer activity before repair');
                ok($read->('configure.log') eq $log_before, 'preserve log before repair');
            }
            $before = $read->('events');
        }
        my $result = qx{$resume </dev/null 2>&1};
        is($?, 0, 'resume when dependencies are available') or diag $result;
        like($result, qr/Configuration completed after resume.*start manually.*mediabot\.pl --conf=\Q$dir\/resume.conf\E/s, 'resume prints startup with selected configuration');
        like($result, qr/Recovered interrupted cleanup/, 'explain recovery after forced stop');
        is($read->('resume.conf') eq $original ? 1 : 0, 1, 'configuration and password unchanged');
        my $delta = substr($read->('events'), length $before);
        unlike($delta, qr/sudo|create/, 'no database creation or CPAN reinstall');
        like($delta, qr/NETWORK Libera.*SERVERS 1 irc\.libera\.chat.*CHANNEL #retry/s, 'resume reviewed IRC settings');
        ok(!-e "$dir/$marker", 'remove checkpoint on success');
        my $repeat = qx{$resume </dev/null 2>&1};
        isnt($?, 0, 'completed run cannot be resumed again');
    }

}

# Exercise the real config helper without any build, database or sudo tools.
{
    my $wizard = "$tmp/wizard";
    my $bin = "$wizard/bin";
    make_path($bin, "$wizard/install");
    for my $file (qw(configure mediabot.sample.conf install/configure_config.pl)) {
        copy("$root/$file", "$wizard/$file") or die $!;
    }
    chmod 0755, "$wizard/install/configure_config.pl";
    for my $tool (qw(bash dirname date tee chmod mktemp mkdir cat rm perl)) {
        my ($path) = grep { -x $_ } map { "$_/$tool" } split /:/, $ENV{PATH};
        symlink $path, "$bin/$tool" or die "link $tool: $!";
    }
    open my $uid, '>', "$bin/id" or die $!;
    print {$uid} "#!/bin/sh\necho 1000\n";
    close $uid;
    chmod 0755, "$bin/id";
    local $ENV{PATH} = $bin;
    local $ENV{MB_WIZARD} = $wizard;
    my $run = 'bash "$MB_WIZARD/configure" --yes';
    my $check = qx{$run --check 2>&1};
    is($?, 1 << 8, 'missing tools fail preflight');
    like($check, qr/command not found: cpan.*command not found: gcc.*command not found: mysql/s,
        'report build and database tools together');
    like($check, qr/apt-get install [^\n]*build-essential[^\n]*mariadb-client/, 'one Debian command');
    my @sudo_missing = $check =~ /Required command not found: sudo/g;
    is(scalar @sudo_missing, 1, 'report shared sudo requirement once');
    ok(!-e "$wizard/configure.log" && !-e "$wizard/run" && !-e "$wizard/mediabot.conf",
        'failed check writes nothing');
    chmod 0644, "$wizard/install/configure_config.pl" or die $!;
    my $lite = qx{bash "$wizard/configure" --sync-only --check </dev/null 2>&1};
    is($?, 0, 'config-only preflight works without install tools or stdin') or diag $lite;
    like($lite, qr/Prerequisites OK.*sync-only/s, 'preview selected mode');
    unlike($lite, qr/apt-get|Configuration completed/, 'no install instructions or false completion');
    ok(!-e "$wizard/configure.log" && !-e "$wizard/config-backups", 'successful check writes nothing');
    my $quoted = qx{$run --check --sync-only -c "My Bot/test.conf" 2>&1};
    like($quoted, qr{\./configure -c .*My\\ Bot/test\.conf --sync-only --yes}, 'keep flags and escape spaces in continuation');
    ok(!-e "$wizard/My Bot", 'no new config parent during preview');
    my $full = qx{$run 2>&1};
    isnt($?, 0, 'full install still requires CPAN');
    like($full, qr/Required command not found: cpan/, 'missing CPAN reported before setup');
    ok(!-e "$wizard/mediabot.conf", 'failed preflight leaves config untouched');
    for my $case (['--skip-cpan', 'mysql'], ['--skip-db', 'cpan'],
                  ['--drift-only', 'mysql'], ['--sync-only --drift-only', 'mysql']) {
        my ($flags, $required) = @$case;
        my $output = qx{$run $flags 2>&1};
        isnt($?, 0, "$flags still checks enabled phases");
        like($output, qr/Required command not found: \Q$required\E/, "$flags requires $required");
        ok(!-e "$wizard/mediabot.conf", "$flags stops before config changes");
    }
    # Simulate mktemp failing before either allocation, including stray stdout.
    rename "$bin/mktemp", "$bin/mktemp.real" or die $!;
    open my $allocator, '>', "$bin/mktemp" or die $!;
    print {$allocator} <<'SH';
#!/bin/sh
if [ "$MB2038_FAIL" = second ] && [ ! -e "$MB_WIZARD/first.tmp" ]; then
    : > "$MB_WIZARD/first.tmp" || exit 1
    echo "$MB_WIZARD/first.tmp"
    exit 0
fi
echo "$MB_WIZARD/keep"
exit 43
SH
    close $allocator;
    chmod 0755, "$bin/mktemp";
    for my $stage (qw(first second)) {
        local $ENV{MB2038_FAIL} = $stage;
        local $ENV{OVERLAY_FILE} = "$wizard/keep";
        open my $keep, '>', "$wizard/keep" or die $!;
        close $keep;
        my $output = qx{$run --sync-only 2>&1};
        is($?, 43 << 8, "preserve $stage allocation failure") or diag $output;
        ok(!-e "$wizard/first.tmp", "no leftover defaults file after $stage failure");
        ok(-f "$wizard/keep", 'only remove successfully allocated files');
        ok(!-e "$wizard/mediabot.conf", 'failed allocation leaves configuration untouched');
    }
    rename "$bin/mktemp.real", "$bin/mktemp" or die $!;
    for my $mode (qw(fresh existing)) {
        my $output = qx{$run --sync-only 2>&1};
        is($?, 0, "sync-only succeeds without install tools ($mode)") or diag $output;
        like($output, qr/Configuration synchronization completed/, "sync-only completes audit ($mode)");
        ok(-s "$wizard/mediabot.conf", "configuration present ($mode)");
    }
    # Keep real merge/audit behavior and fail only the post-merge lookup.
    my $helper = "$wizard/install/configure_config.pl";
    rename $helper, "$helper.real" or die $!;
    open my $wrapper, '>', $helper or die $!;
    print {$wrapper} <<'PERL';
if (defined $ENV{MB2036_RC} && $ARGV[-1] eq 'main.PARTYLINE_EVAL_ENABLED') {
    print "partial-value" if $ENV{MB2036_RC} == 42;
    exit $ENV{MB2036_RC};
}
if (my $case = $ENV{MB2037_CASE}) {
    my $marker = "$ENV{MB_WIZARD}/$case.overlay";
    if (grep { $_ eq '--overlay' } @ARGV) {
        open my $fh, '>', $marker or die $!;
        close $fh;
        exit 0 if $case eq 'unchanged';
    }
    if ($case eq 'unreadable' && -e $marker && $ARGV[-1] eq 'main.PARTYLINE_EVAL_ENABLED') {
        print "0";
        exit 42;
    }
}
exec $^X, "$0.real", @ARGV or die $!;
PERL
    close $wrapper;
    chmod 0755, $helper;
    for my $rc (1, 42) {
        local $ENV{MB2036_RC} = $rc;
        my $output = qx{$run --sync-only 2>&1};
        is($?, $rc << 8, "failed eval lookup preserves exit $rc");
        like($output, qr/Cannot read main\.PARTYLINE_EVAL_ENABLED/, 'identify the failed lookup');
        unlike($output, qr/partial-value|Configuration synchronization completed|Auditing configuration coverage/,
            'discard partial output and stop before audit or success');
    }
    # Exercise confirmed disablement when the write or its verification fails.
    for my $case (qw(unchanged unreadable)) {
        local $ENV{MB2037_CASE} = $case;
        my $file = "$wizard/$case.conf";
        open my $conf, '>', $file or die $!;
        print {$conf} "[main]\nPARTYLINE_EVAL_ENABLED=1\n";
        close $conf;
        my $output = qx{$run -c "$file" --sync-only 2>&1};
        is($?, ($case eq 'unchanged' ? 1 : 42) << 8, "fail closed after eval update ($case)");
        ok(-e "$wizard/$case.overlay", 'attempted the confirmed update');
        like($output, qr/Cannot verify main\.PARTYLINE_EVAL_ENABLED/, 'identify verification failure');
        unlike($output, qr/Configuration synchronization completed|Auditing configuration coverage/,
            'stop before audit or success when disablement is unverified');
    }
    rename "$helper.real", $helper or die $!;
    # Existing disabled values should agree with strict audit, even at EOF.
    for my $value ('0', 'off', 'No', 'FALSE', 'off  ', '', 'on', 'unknown') {
        my $file = "$wizard/alias-$value.conf";
        open my $conf, '>', $file or die $!;
        print {$conf} "[main]\nPARTYLINE_EVAL_ENABLED=$value\n";
        close $conf;
        my $output = qx{bash "\$MB_WIZARD/configure" -c "$file" --sync-only </dev/null 2>&1};
        my $rc = $?;
        my $audit_output = qx{perl "\$MB_WIZARD/install/configure_config.pl" --config "$file" --sample "\$MB_WIZARD/mediabot.sample.conf" --mode audit --strict 2>&1};
        is($rc == 0 ? 1 : 0, $? == 0 ? 1 : 0, "sync and strict audit agree for '$value'") or diag $audit_output;
        if ($value eq 'on' || $value eq 'unknown') {
            is($rc, 2 << 8, "confirmation still required for '$value'");
            like($output, qr/WARNING: PARTYLINE_EVAL_ENABLED=/, "warn for '$value'");
            next;
        }
        is($rc, 0, "sync accepts disabled '$value' without input");
        unlike($output, qr/WARNING: PARTYLINE_EVAL_ENABLED=/, "no false warning for '$value'");
        my $auto = qx{$run -c "$file" --sync-only 2>&1};
        is($?, 0, "automatic sync accepts '$value'") or diag $auto;
        my $stored = qx{perl "\$MB_WIZARD/install/configure_config.pl" --config "$file" --get main.PARTYLINE_EVAL_ENABLED};
        is($stored, "$value\n", "automatic sync preserves '$value'");
    }
    # A default-yes prompt still needs a complete line in interactive mode.
    for my $case (qw(eof partial_yes partial_no enter yes automatic)) {
        my $file = "$wizard/$case.conf";
        open my $conf, '>', $file or die $!;
        print {$conf} "[main]\nPARTYLINE_EVAL_ENABLED=1\n";
        close $conf;
        my %answers = (partial_yes => 'y', partial_no => 'n', enter => "\n", yes => "yes\n");
        local $ENV{MB2034_INPUT} = $answers{$case} // '';
        my $flags = $case eq 'automatic' ? '--yes' : '';
        my $output = qx{printf '%s' "\$MB2034_INPUT" | bash "\$MB_WIZARD/configure" -c "$file" --sync-only $flags 2>&1};
        my $rc = $?;
        my $value = qx{perl "\$MB_WIZARD/install/configure_config.pl" --config "$file" --get main.PARTYLINE_EVAL_ENABLED};
        chomp $value;
        if ($case =~ /^(?:eof|partial_)/) {
            is($rc, 2 << 8, "interrupted confirmation stops sync ($case)");
            is($value, '1', "no unconfirmed setting change ($case)");
            unlike($output, qr/Configuration synchronization completed/, "no false completion ($case)");
        } else {
            is($rc, 0, "complete confirmation succeeds ($case)");
            is($value, '0', "confirmed safe default applied ($case)");
        }
    }
    # An existing config previously let the drift-only branch exit successfully
    # without invoking a checker when database operations were disabled.
    my $target = "$wizard/isolated";
    make_path($target);
    copy("$wizard/mediabot.conf", "$target/existing.conf") or die $!;
    open my $log, '>', "$wizard/configure.log" or die $!;
    print {$log} "previous run\n";
    close $log;
    for my $flags ('--drift-only --skip-db', '--skip-db --drift-only') {
        my $output = qx{$run -c "$target/existing.conf" $flags 2>&1};
        is($?, 2 << 8, "reject conflicting options ($flags)");
        like($output, qr/--drift-only cannot be combined with --skip-db/, 'report both conflicting options');
    }
    ok(!-e "$target/run" && !-e "$target/config-backups", 'invalid request creates no directories');
    open my $previous, '<', "$wizard/configure.log" or die $!;
    is(do { local $/; <$previous> }, "previous run\n", 'invalid request preserves the previous log');
    close $previous;
    # Invalid destinations must not be treated as new configuration files.
    make_path("$target/directory");
    symlink 'absent.conf', "$target/dangling" or die $!;
    for my $name ('directory', 'dangling', 'missing/') {
        my $output = qx{$run --sync-only -c "$target/$name" 2>&1};
        is($?, 1 << 8, "reject invalid configuration destination ($name)");
        like($output, qr/Invalid configuration file path/, "explain invalid path ($name)");
        unlike($output, qr/Fresh installation detected/, "no fresh install ($name)");
    }
    ok(-l "$target/dangling" && !-e "$target/absent.conf", 'preserve dangling link');
    ok(!-e "$target/run" && !-e "$target/config-backups" && !-e "$target/missing",
        'invalid destinations create no directories');
    open my $saved, '<', "$wizard/configure.log" or die $!;
    is(do { local $/; <$saved> }, "previous run\n", 'invalid destinations preserve previous log');
    close $saved;
    my $invalid = qx{$run --check --sync-only -c "$target/directory" 2>&1};
    isnt($?, 0, 'check rejects invalid destination');
    my $legacy = qx{$run --check -s "$target/existing.conf" 2>&1};
    is($?, 2 << 8, 'check never starts the legacy wizard');
    open my $kept, '<', "$wizard/configure.log" or die $!;
    is(do { local $/; <$kept> }, "previous run\n", 'preflight errors leave existing log intact');
    close $kept;
    link "$wizard/configure.log", "$target/log-alias.conf" or die $!;
    my $alias = qx{$run --sync-only -c "$target/log-alias.conf" </dev/null 2>&1};
    isnt($?, 0, 'refuse hard link to active log');
    like($alias, qr/Configuration path conflicts/, 'diagnose hard link');
    open my $preserved, '<', "$wizard/configure.log" or die $!;
    is(do { local $/; <$preserved> }, "previous run\n", 'alias does not truncate prior log');
    close $preserved;
    unlink "$target/log-alias.conf" or die $!;
    my $audit = qx{$run --skip-cpan --skip-db 2>&1};
    is($?, 0, 'existing config can skip both installers') or diag $audit;
    like($audit, qr/Final strict configuration audit/, 'skipping installers retains strict audit');
    like($audit, qr/Configuration completed/, 'existing config completes without installer tools');
    # Real config generation and audit, stub all external installation phases.
    make_path("$wizard/tools");
    for my $name (qw(cpan gcc make curl sudo mysql find mariadb_config tar sha256sum)) {
        symlink "$bin/id", "$bin/$name" or die $!;
    }
    for my $file (qw(install/configure.pl tools/check_schema_drift.pl install/cpan_install.sh)) {
        open my $stub, '>', "$wizard/$file" or die $!;
        print {$stub} "#!/bin/sh\nexit 0\n" if $file =~ /sh$/;
        close $stub;
        chmod 0755, "$wizard/$file";
    }
    my $preview = qx{bash "$wizard/configure" --check -c "$target/new.conf" </dev/null 2>&1};
    is($?, 0, 'ready fresh preflight');
    like($preview, qr/Prerequisites OK.*fresh/s, 'identify fresh setup');
    ok(!-e "$target/new.conf" && !-e "$target/run", 'preview leaves destination untouched');
    my $fresh = qx{$run -c "$target/new.conf" 2>&1};
    is($?, 0, 'simulated fresh wizard completes') or diag $fresh;
    my @steps = $fresh =~ /\[(\d+\/\d+)\]/g;
    is(join(',', @steps), '1/6,2/6,3/6,4/6,5/6,6/6', 'all fresh steps in order');
    like($fresh, qr/Configuration completed.*perl -I\. -c mediabot\.pl/s, 'offer a first syntax check');
    ok(-s "$target/new.conf", 'real config written only by wizard');
    my $short = qx{$run --skip-cpan --skip-db -c "$target/short.conf" 2>&1};
    is($?, 0, 'fresh wizard can skip database and CPAN') or diag $short;
    my @short_steps = $short =~ /\[(\d+\/\d+)\]/g;
    is(join(',', @short_steps), '1/3,2/3,3/3', 'count only active steps');
    unlike($short, qr/Next check.*check_schema_drift/, 'no database instructions when skipped');
    my $again = qx{bash "$wizard/configure" --check -c "$target/new.conf" </dev/null 2>&1};
    like($again, qr/Prerequisites OK.*existing/s, 'recognize an existing installation');
    my @backups = glob "$target/config-backups/*";
    is(scalar @backups, 0, 'preview does not back up or merge an existing file');
}

my $install = "$tmp/install";
my $outside = "$tmp/outside";
my $fakebin = "$tmp/fakebin";
make_path($install, $outside, $fakebin);
copy($cpan_script, "$install/cpan_install.sh") or die $!;
chmod 0755, "$install/cpan_install.sh";

open my $helper, '>', "$install/install_perl_module.sh" or die $!;
print {$helper} <<'SH';
#!/usr/bin/env bash
set -eu
printf '%s\n' "$PWD" > "$(dirname "$0")/helper.cwd"
printf '%s\n' "$1" >> "$(dirname "$0")/helper.modules"
touch "$(dirname "$0")/io_async.installed"
SH
close $helper;
chmod 0755, "$install/install_perl_module.sh";

open my $perl, '>', "$fakebin/perl" or die $!;
print {$perl} <<'SH';
#!/usr/bin/env bash
set -eu
case "$*" in
  Makefile.PL) test -f Makefile.PL || exit 2 ;;
  *'-MHailo'*)
    if [ -n "${MB2020_FAIL:-}" ]; then
      test -f "$MB380_INSTALL_DIR/hailo.installed" || exit 1
    fi
    ;;
  *'-MIO::Async::Loop'*)
    if [ ! -f "${MB380_INSTALL_DIR}/io_async.installed" ]; then
      exit 1
    fi
    ;;
esac
exit 0
SH
close $perl;
chmod 0755, "$fakebin/perl";

# The fake helper completes locally; spinner sleeps are not this test's subject.
# wait_for_cmd still checks/reaps the actual helper PID and its exit status.
for my $name (qw(cpan wget tar chown make sleep)) {
    open my $fh, '>', "$fakebin/$name" or die $!;
    print {$fh} "#!/usr/bin/env bash\nexit 0\n";
    close $fh;
    chmod 0755, "$fakebin/$name";
}

# The real fresh installer invokes cpan_install.sh through sudo.  This dynamic
# test deliberately runs as the repository owner, so emulate only the root UID
# check while leaving every CPAN/helper operation inside the temporary tree.
open my $id, '>', "$fakebin/id" or die $!;
print {$id} <<'SH';
#!/usr/bin/env bash
if [ "${1:-}" = "-u" ]; then
    printf '0\n'
    exit 0
fi
exit 1
SH
close $id;
chmod 0755, "$fakebin/id";

ok(-x "$fakebin/id", 'dynamic test provides a fake root uid command');
my $fake_uid = qx{PATH=\Q$fakebin\E:\$PATH id -u};
is($fake_uid, "0\n", 'dynamic test models the sudo invocation used by configure');

my $cmd = join ' ',
    'cd', quotemeta($outside), '&&',
    'PATH=' . quotemeta($fakebin) . ':$PATH',
    'MB380_INSTALL_DIR=' . quotemeta($install),
    quotemeta("$install/cpan_install.sh"),
    '>', quotemeta("$tmp/stdout.log"), '2>&1';
my $rc = system('bash', '-c', $cmd);
is($rc, 0, 'CPAN installer succeeds when invoked outside its own directory');

ok(-f "$install/helper.modules", 'anchored helper was executed');
if (-f "$install/helper.modules") {
    open my $fh, '<', "$install/helper.modules" or die $!;
    my $mods = do { local $/; <$fh> };
    like($mods, qr/^IO::Async::Loop$/m, 'first missing module reached helper successfully');
}

ok(-f "$install/helper.cwd", 'helper recorded its working directory');
if (-f "$install/helper.cwd") {
    open my $fh, '<', "$install/helper.cwd" or die $!;
    chomp(my $cwd = <$fh> // '');
    is($cwd, $install, 'installer changes to its own install directory');
}

ok(-f "$install/cpan_install.log", 'summary log is written under install directory');
ok(-f "$install/cpan_install_details.log", 'detail log is written under install directory');
ok(!-e "$outside/cpan_install.log", 'no summary log leaks into caller directory');
ok(!-e "$outside/cpan_install_details.log", 'no detail log leaks into caller directory');

# Leave a previous build behind and fail each preparation stage in turn.
make_path("$install/Hailo-0.75");
# First archive lacks the build script but passes gzip verification.
system('tar', 'czf', "$install/incomplete.tgz", '-C', $install, 'Hailo-0.75') == 0
    or die "cannot create incomplete Hailo fixture";
open my $build_script, '>', "$install/Hailo-0.75/Makefile.PL" or die $!;
print {$build_script} "1;\n";
close $build_script;
# Real gzip data, with a second copy missing its trailer. Both transfers
# return success so the installer must check the data before extraction.
system('tar', 'czf', "$install/good.tgz", '-C', $install, 'Hailo-0.75') == 0
    or die "cannot create Hailo fixture";
copy("$install/good.tgz", "$install/short.tgz") or die $!;
truncate("$install/short.tgz", (-s "$install/good.tgz") - 8) or die $!;
for my $name (qw(wget curl tar make timeout)) {
    open my $fh, '>', "$fakebin/$name" or die $!;
    print {$fh} <<'SH';
#!/usr/bin/env bash
set -eu
case "${0##*/}" in
  timeout)
    # Check the production limits, then exercise real timeouts in milliseconds.
    test "$1" = --kill-after=5s
    test "$2" = 120s
    shift 2
    case "$MB2020_FAIL" in
      *_stall) exec "$MB_REAL_TIMEOUT" --kill-after=1s 0.5s "$@" ;;
      *) exec "$@" ;;
    esac
    ;;
  wget|curl)
    tool=${0##*/}
    url=${!#}
    archive=Hailo-0.75.tar.gz
    test ! -e "$archive"
    if [ "$tool" = curl ]; then
        test "$*" = "-q -fsSL --proto =https -o $archive $url"
    else
        test "$*" = "$url"
    fi
    echo "$tool $url" >> "$MB380_INSTALL_DIR/transfers"
    echo partial > "$archive"
    case "$MB2020_FAIL" in
      wget_stall) [[ "$url" == https://www.cpan.org/* ]] || "$MB_REAL_SLEEP" 2 ;;
      curl_both_stall) "$MB_REAL_SLEEP" 2 ;;
      wget) exit 4 ;;
      curl) exit 22 ;;
      *_retry) [[ "$url" == https://www.cpan.org/* ]] || exit 7 ;;
    esac
    if [[ "$MB2020_FAIL" == curl_both_short ||
          ( "$MB2020_FAIL" == *_short && "$url" == https://cpan.metacpan.org/* ) ]]; then
        cp "$MB380_INSTALL_DIR/short.tgz" "$archive"
    elif [[ "$MB2020_FAIL" == curl_both_incomplete ||
            ( "$MB2020_FAIL" == *_incomplete && "$url" == https://cpan.metacpan.org/* ) ]]; then
        cp "$MB380_INSTALL_DIR/incomplete.tgz" "$archive"
    else
        cp "$MB380_INSTALL_DIR/good.tgz" "$archive"
    fi
    ;;
  tar)
    if [ "$1" = xzf ]; then
        [ "$MB2020_FAIL" != tar ] || exit 2
        echo extraction >> "$MB380_INSTALL_DIR/extractions"
    fi
    exec "$MB_REAL_TAR" "$@"
    ;;
  make)
    echo "$PWD" >> "$MB380_INSTALL_DIR/build.cwd"
    if [ "${1:-}" = install ]; then touch "$MB380_INSTALL_DIR/hailo.installed"; fi
    ;;
esac
SH
    close $fh;
}
chmod 0755, "$fakebin/curl", "$fakebin/timeout";
# Restrict PATH so a host wget cannot hide the curl-only case.
for my $tool (qw(bash dirname touch chmod date tee mktemp rm mkdir gzip cp)) {
    my ($path) = grep { -x $_ } map { "$_/$tool" } split /:/, $ENV{PATH};
    symlink $path, "$fakebin/$tool" or die "link $tool: $!";
}
my ($real_tar) = grep { -x $_ } map { "$_/tar" } split /:/, $ENV{PATH};
local $ENV{MB_REAL_TAR} = $real_tar or die "tar unavailable";
my ($timeout) = grep { -x $_ } map { "$_/timeout" } split /:/, $ENV{PATH};
my ($sleep) = grep { -x $_ } map { "$_/sleep" } split /:/, $ENV{PATH};
local $ENV{MB_REAL_TIMEOUT} = $timeout or die "timeout unavailable";
local $ENV{MB_REAL_SLEEP} = $sleep or die "sleep unavailable";
local $ENV{PATH} = $fakebin;
my %failure = (wget => 4, tar => 2, curl => 22, curl_both_short => 1, curl_both_incomplete => 2,
               curl_both_stall => 124, missing => 127);
for my $stage (qw(wget tar success wget_retry wget_short wget_incomplete wget_stall
                  curl curl_ok curl_retry curl_short curl_both_short curl_both_incomplete curl_both_stall missing)) {
    unlink "$fakebin/wget" or die $! if $stage eq 'curl';
    unlink "$fakebin/curl" or die $! if $stage eq 'missing';
    local $ENV{MB2020_FAIL} = $stage;
    unlink "$install/extractions", "$install/transfers", "$install/build.cwd", "$install/hailo.installed";
    my $status = system('bash', '-c', $cmd);
    if ($stage ne 'missing') {
        my $tool = $stage =~ /^curl/ ? 'curl' : 'wget';
        my @hosts = ('cpan.metacpan.org');
        push @hosts, 'www.cpan.org' if $stage =~ /^(wget|curl)(_retry|_(both_)?(short|incomplete|stall))?$/;
        open my $log, '<', "$install/transfers" or die $!;
        my @calls = <$log>;
        is_deeply(\@calls, [map { "$tool https://$_/authors/id/A/AV/AVAR/Hailo-0.75.tar.gz\n" } @hosts],
            "pinned sources in order ($stage)");
    }
    if ($stage =~ /_(short|incomplete|stall)$/) {
        my $count = 0;
        if (open my $extract, '<', "$install/extractions") {
            $count++ while <$extract>;
        }
        is($count, exists $failure{$stage} ? 0 : 1, "only extract a usable archive ($stage)");
    }
    if (!exists $failure{$stage}) {
        is($status, 0, "fresh Hailo fallback succeeds ($stage)") or next;
        open my $fh, '<', "$install/build.cwd" or die $!;
        chomp(my $build = <$fh> // '');
        isnt($build, "$install/Hailo-0.75", 'build ignores stale source tree');
        ok(!-e $build, 'temporary build removed');
    } else {
        is($status, $failure{$stage} << 8, "propagates $stage failure");
        ok(!-e "$install/build.cwd", "no stale build after $stage failure");
    }
    ok(-d "$install/Hailo-0.75", 'previous tree left alone');
}

done_testing();
