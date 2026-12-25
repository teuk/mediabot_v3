# t/cases/719_mb509_configure_drift_fail_closed.t
# =============================================================================
# mb509 — configure must detect drift and fail closed on unresolved DB state.
# =============================================================================

use strict;
use warnings;
BEGIN { use FindBin qw($Bin); unshift @INC, "$Bin/../lib", "$Bin/../.."; }
use File::Spec;
use File::Temp ();
use File::Glob ();
use File::Path ();
use File::Copy ();
use IPC::Open2 ();

sub _slurp_719 {
    my ($p) = @_;
    open my $fh, '<:encoding(UTF-8)', $p or die "$p: $!";
    local $/;
    return <$fh>;
}

return sub {
    my ($assert) = @_;

    my $configure = _slurp_719(File::Spec->catfile('.', 'configure'));
    my $tool      = _slurp_719(File::Spec->catfile('.', 'tools', 'check_schema_drift.pl'));
    my $cfgdoc    = _slurp_719(File::Spec->catfile('.', 'docs', 'CONFIGURE.md'));
    my $readme    = _slurp_719(File::Spec->catfile('.', 'README.md'));
    my $dbdoc     = _slurp_719(File::Spec->catfile('.', 'docs', 'DB_MIGRATIONS.md'));
    my $migread   = _slurp_719(File::Spec->catfile('.', 'install', 'migrations', 'README.md'));

    $assert->like($configure,
        qr/perl "\$DRIFT_TOOL" --conf "\$CONFIG_FILE" --strict --types --indexes\n\s*local rc=\$\?/,
        'initial configure drift check is strict, type-aware and index-aware');
    $assert->like($configure,
        qr/--generate-migration --types --indexes >"\$preview"/,
        'generated review plan includes type and index drift');
    $assert->like($configure,
        qr/Re-running drift check after guided migration step"\s+rc=0\s+perl "\$DRIFT_TOOL" --conf "\$CONFIG_FILE" --strict --types --indexes\b/,
        'post-migration configure check uses the complete strict mode');

    $assert->unlike($configure, qr/run_drift_workflow \|\| true/,
        'existing-install workflow no longer swallows drift-check failures');
    $assert->like($configure,
        qr/Database drift remains unresolved.*?return 1/s,
        'declining migrations leaves configure in a non-success state');

    $assert->like($tool,
        qr/SQL preview\s+:.*--generate-migration --types --indexes/,
        'drift-tool hint generates a complete type/index-aware report');

    for my $pair (
        [ 'README', $readme ],
        [ 'DB migration doc', $dbdoc ],
        [ 'migration README', $migread ],
    ) {
        my ($label, $text) = @$pair;
        $assert->like($text, qr/--generate-migration --types --indexes/,
            "$label documents complete migration-plan generation");
    }

    $assert->like($cfgdoc,
        qr/--strict --types --indexes/,
        'configure documentation matches full drift validation');
    $assert->like($cfgdoc,
        qr/exits\s+non-zero/i,
        'configure documentation states fail-closed behavior');

    # Exercise the actual wizard with a local checker and no database access.
    my $tmp = File::Temp::tempdir(CLEANUP => 1);
    File::Path::make_path("$tmp/bin", "$tmp/tools", "$tmp/install/migrations");
    File::Copy::copy('configure', "$tmp/configure") or die $!;
    for my $file (qw(mediabot.conf mediabot.sample.conf install/configure_config.pl
                     install/migrations/20260101_example.sql bin/id bin/mysql bin/sudo)) {
        open my $fh, '>', "$tmp/$file" or die $!;
        print {$fh} $file eq 'bin/id' ? "#!/bin/sh\necho 1000\n" : "#!/bin/sh\nexit 99\n";
        close $fh;
        chmod 0755, "$tmp/$file";
    }
    open my $checker, '>', "$tmp/tools/check_schema_drift.pl" or die $!;
    print {$checker} <<'PERL';
if (grep { $_ eq '--strict' } @ARGV) {
    exit(-e "$ENV{MB2029_ROOT}/applied" ? $ENV{MB2033_RC} : 1);
}
warn "generator diagnostic\n";
print "report output\n" unless $ENV{MB2029_CASE} eq 'empty';
exit($ENV{MB2029_CASE} eq 'failure' ? 42 : 0);
PERL
    close $checker;
    local $ENV{PATH} = "$tmp/bin:$ENV{PATH}";
    local $ENV{MB2029_ROOT} = $tmp;
    for my $case (qw(failure empty success)) {
        local $ENV{MB2029_CASE} = $case;
        my $output = qx{bash "\$MB2029_ROOT/configure" --drift-only --yes 2>&1};
        my $rc = $?;
        my @reports = File::Glob::bsd_glob("$tmp/run/schema_drift_*.txt");
        my @partial = File::Glob::bsd_glob("$tmp/run/*.partial");
        $assert->is(scalar @partial, 0, "no partial report after $case");
        $assert->like($output, qr/generator diagnostic/, "diagnostic remains visible ($case)");
        if ($case eq 'success') {
            $assert->is($rc, 1 << 8, 'valid preview still leaves unresolved drift');
            $assert->like($output, qr/20260101_example\.sql/, 'valid preview lists official migrations');
            $assert->is(scalar @reports, 1, 'one review report published');
        } else {
            $assert->is($rc, ($case eq 'failure' ? 42 : 2) << 8, "report $case status propagated");
            $assert->unlike($output, qr/Official migration files|20260101_example/, "no selector after report $case");
            $assert->is(scalar @reports, 0, "no review report published after $case");
        }
    }

    # Control the temporary name so the final path can already exist.
    {
        local $ENV{MB2029_CASE} = 'success';
        my $base = "$tmp/run/schema_drift_fixture";
        open my $alloc, '>', "$tmp/bin/mktemp" or die $!;
        print {$alloc} <<'SH';
#!/bin/sh
path="$MB2029_ROOT/run/schema_drift_fixture.partial"
: > "$path" || exit 1
echo "$path"
SH
        close $alloc;
        chmod 0755, "$tmp/bin/mktemp";
        for my $case (qw(error file directory)) {
            if ($case eq 'error') {
                open my $mv, '>', "$tmp/bin/mv" or die $!;
                print {$mv} "#!/bin/sh\nexit 39\n";
                close $mv;
                chmod 0755, "$tmp/bin/mv";
            } elsif ($case eq 'file') {
                open my $old, '>', "$base.txt" or die $!;
                print {$old} "previous report\n";
                close $old;
            } else {
                mkdir "$base.txt" or die $!;
            }
            my $output = qx{bash "\$MB2029_ROOT/configure" --drift-only --yes 2>&1};
            my $status = $?;
            $assert->ok($case eq 'error' ? $status == (39 << 8) : $status != 0, "publication failure status ($case)");
            $assert->like($output, qr/Cannot publish drift report/, "explain failed publication ($case)");
            $assert->unlike($output, qr/Review-only report written|Official migration files/, "stop before selection ($case)");
            $assert->ok(!-e "$base.partial", "discard temporary report ($case)");
            if ($case eq 'error') {
                unlink "$tmp/bin/mv" or die $!;
            } elsif ($case eq 'file') {
                $assert->is(_slurp_719("$base.txt"), "previous report\n", 'keep the previous report');
                unlink "$base.txt" or die $!;
            } else {
                $assert->ok(-d "$base.txt" && !-e "$base.txt/schema_drift_fixture.partial", 'leave destination directory untouched');
            }
        }
        unlink "$tmp/bin/mktemp" or die $!;
    }

    # Feed the interactive selector decimal row numbers and decline every change.
    for my $row (2 .. 10) {
        my $file = sprintf '%s/install/migrations/202601%02d_example.sql', $tmp, $row;
        open my $fh, '>', $file or die $!;
        print {$fh} "SELECT 1;\n";
        close $fh;
    }
    # Even a complete confirmation must not reach fake sudo (exit 99)
    # when the database lookup fails or returns an unusable identifier.
    for my $case (qw(error empty invalid)) {
        local $ENV{MB2029_CASE} = 'success';
        open my $lookup, '>', "$tmp/install/configure_config.pl" or die $!;
        print {$lookup} $case eq 'error' ? 'print "fixture_db"; exit 41;'
                      : $case eq 'empty' ? 'print "\n";' : 'print "bad-name";';
        close $lookup;
        my $output = qx{printf '%s\\n' y 1 y '' | bash "\$MB2029_ROOT/configure" -c "\$MB2029_ROOT/mediabot.conf" --drift-only 2>&1};
        my $expected = $case eq 'error' ? 41 : 2;
        $assert->is($?, $expected << 8, "stop before sudo on $case database lookup");
        $assert->like($output, qr/mysql\.MAIN_PROG_DDBNAME/, "identify database setting ($case)");
        $assert->unlike($output, qr/Migration: |bad-name/, "no confirmation or invalid value ($case)");
    }

    open my $helper, '>', "$tmp/install/configure_config.pl" or die $!;
    print {$helper} 'print "fixture_db";';
    close $helper;
    local $ENV{MB2029_CASE} = 'success';
    for my $choice (qw(1 08 09 010 10 00010 0 11 18446744073709551617)) {
        local $ENV{MB2030_CHOICE} = $choice;
        my $output = qx{printf '%s\\n' y "\$MB2030_CHOICE" n '' | bash "\$MB2029_ROOT/configure" -c "\$MB2029_ROOT/mediabot.conf" --drift-only 2>&1};
        $assert->is($?, 1 << 8, "unresolved drift after choice $choice");
        if ($choice =~ /^(?:0|11|18446744073709551617)$/) {
            $assert->like($output, qr/Out of range/, "reject out-of-range choice $choice");
            $assert->unlike($output, qr/Migration: /, "no migration selected for $choice");
        } else {
            my $expected = sprintf '202601%02d_example.sql', $choice;
            $assert->like($output, qr/Migration: \Q$expected\E/, "decimal choice $choice selects $expected");
        }
    }

    # Change the listed file while the selector is open. The fake sudo exits
    # 99, so a stale selection must fail before reaching it.
    File::Copy::copy('install/db_migrate.sh', "$tmp/install/db_migrate.sh") or die $!;
    open my $mysql, '>', "$tmp/bin/mysql" or die $!;
    print {$mysql} "#!/bin/sh\necho mysql-called\nexit \"\${MB2044_RC:-0}\"\n";
    close $mysql;
    open my $mutator, '>', "$tmp/install/configure_config.pl" or die $!;
    print {$mutator} <<'PERL';
my $sql = 'install/migrations/20260101_example.sql';
unlink $sql or die $! unless $ENV{MB2032_CASE} eq 'valid';
if ($ENV{MB2032_CASE} eq 'link') {
    symlink '20260102_example.sql', $sql or die $!;
}
if ($ENV{MB2032_CASE} eq 'empty') {
    open my $empty, '>', $sql or die $!;
    close $empty;
}
print 'fixture_db';
PERL
    close $mutator;
    for my $case (qw(valid empty missing link)) {
        local $ENV{MB2032_CASE} = $case;
        open my $row, '>', "$tmp/install/migrations/20260101_example.sql" or die $!;
        print {$row} "SELECT 1;\n";
        close $row;
        my $output = qx{printf '%s\\n' y 1 y '' | bash "\$MB2029_ROOT/configure" -c "\$MB2029_ROOT/mediabot.conf" --drift-only 2>&1};
        if ($case eq 'valid') {
            $assert->is($?, 99 << 8, 'confirmed nonempty migration reaches fake sudo');
        } else {
            $assert->is($?, 2 << 8, "block $case migration before sudo");
            $assert->like($output, qr/Migration file unavailable or empty/, "explain $case selection");
        }
        my $file = 'install/migrations/20260101_example.sql';
        for my $path ($file, "$tmp/$file") {
            local $ENV{MB2043_SQL} = $path;
            my $direct = qx{bash "\$MB2029_ROOT/install/db_migrate.sh" fixture_db "\$MB2043_SQL" 2>&1};
            if ($case eq 'valid') {
                $assert->is($?, 0, "helper accepts regular file $path");
                $assert->like($direct, qr/mysql-called/, "regular file reaches fake mysql ($path)");
                next;
            }
            $assert->is($?, 1 << 8, "helper rejects $case migration ($path)");
            $assert->unlike($direct, qr/mysql-called|Migration applied successfully/, "no mysql or success for $case ($path)");
            $assert->like($direct, qr/symbolic link/, "explain rejected link ($path)") if $case eq 'link';
        }
        unlink "$tmp/$file" or die $! if $case eq 'link';
    }

    local $ENV{MB2032_CASE} = 'valid';
    open my $first, '>', "$tmp/install/migrations/20260101_example.sql" or die $!;
    print {$first} "SELECT 1;\n";
    close $first;
    {
        local $ENV{MB2044_RC} = 43;
        my $failed = qx{bash "\$MB2029_ROOT/install/db_migrate.sh" fixture_db install/migrations/20260101_example.sql 2>&1};
        $assert->is($?, 43 << 8, 'propagate client failure for a valid path');
        $assert->unlike($failed, qr/Migration applied successfully/, 'no success after client failure');
    }
    # Wait for the selected row before replacing the SQL with same-size
    # content. Do not send confirmation until the write has completed.
    {
        local $SIG{ALRM} = sub { die "Timed out waiting for migration confirmation" };
        alarm 15;
        my $pid = IPC::Open2::open2(my $out, my $in, 'bash', "$tmp/configure",
            '-c', "$tmp/mediabot.conf", '--drift-only');
        print {$in} "y\n1\n";
        my $transcript = '';
        while (my $line = <$out>) {
            $transcript .= $line;
            next unless $line =~ /^Migration: 20260101_example\.sql/;
            open my $sql, '>', "$tmp/install/migrations/20260101_example.sql" or die $!;
            print {$sql} "SELECT 2;\n";
            close $sql or die $!;
            print {$in} "y\n\n";
            last;
        }
        close $in;
        $transcript .= join '', <$out>;
        close $out;
        waitpid $pid, 0;
        alarm 0;
        $assert->is($?, 2 << 8, 'changed SQL does not reach fake sudo');
        $assert->like($transcript, qr/Migration: 20260101_example\.sql/, 'observed the selected row');
        $assert->like($transcript, qr/Migration file changed/, 'explain stale confirmation');
    }

    # Simulate one completed migration, then close input instead of sending
    # a blank menu choice. The strict check must still decide the outcome.
    open my $sudo, '>', "$tmp/bin/sudo" or die $!;
    print {$sudo} <<'SH';
#!/bin/sh
echo applied >> "$MB2029_ROOT/applied"
SH
    close $sudo;
    for my $case (qw(clean unresolved error unconfirmed partial)) {
        local $ENV{MB2033_RC} = $case eq 'error' ? 42 : $case eq 'clean' ? 0 : 1;
        local $ENV{MB2033_INPUT} = $case eq 'unconfirmed' ? "y\n1\n" : "y\n1\ny\n";
        $ENV{MB2033_INPUT} = "y\n1\ny" if $case eq 'partial';
        my $output = qx{printf '%s' "\$MB2033_INPUT" | bash "\$MB2029_ROOT/configure" -c "\$MB2029_ROOT/mediabot.conf" --drift-only 2>&1};
        $assert->is($?, $ENV{MB2033_RC} << 8, "EOF preserves the strict recheck status ($case)");
        $assert->like($output, qr/Re-running drift check/, "EOF reaches the strict recheck ($case)");
        my $log = _slurp_719("$tmp/configure.log");
        my $expected = $case eq 'clean' ? 'in sync (exit 0)'
                     : $case eq 'error' ? 'checker failed (exit 42)'
                     : 'unresolved drift (exit 1)';
        my @results = $log =~ /Final drift check: ([^\n]+)/g;
        $assert->is(join('|', @results), $expected, "log one final result ($case)");
        if ($case eq 'unconfirmed' || $case eq 'partial') {
            $assert->ok(!-e "$tmp/applied", 'EOF at confirmation never approves a migration');
        } else {
            $assert->is(_slurp_719("$tmp/applied"), "applied\n", "one confirmed call before EOF ($case)");
        }
        unlink "$tmp/applied" or die $! if -e "$tmp/applied";
    }

    # Record actual row paths, including a padded repeat followed by a
    # different selection. A declined row must remain available.
    open my $recorder, '>', "$tmp/bin/sudo" or die $!;
    print {$recorder} <<'SH';
#!/bin/sh
echo "$3" >> "$MB2029_ROOT/applied"
if [ "$3" = "$MB2046_FAIL" ]; then exit 43; fi
SH
    close $recorder;
    my $one = "install/migrations/20260101_example.sql\n";
    my $two = "install/migrations/20260102_example.sql\n";
    for my $scenario (
        [repeat => "y\n1\ny\n1\ny\n\n", $one],
        [padded => "y\n1\ny\n001\n2\ny\n\n", $one . $two],
        [declined => "y\n1\nn\n01\ny\n\n", $one],
    ) {
        my ($label, $input, $expected) = @$scenario;
        local $ENV{MB2045_INPUT} = $input;
        local $ENV{MB2033_RC} = 42;
        my $output = qx{printf '%s' "\$MB2045_INPUT" | bash "\$MB2029_ROOT/configure" -c "\$MB2029_ROOT/mediabot.conf" --drift-only 2>&1};
        $assert->is($?, 42 << 8, "preserve strict recheck after $label");
        $assert->is(_slurp_719("$tmp/applied"), $expected, "apply only intended rows ($label)");
        my $skips = () = $output =~ /already applied in this session/g;
        $assert->is($skips, $label eq 'declined' ? 0 : 1, "report only successful repeats ($label)");
        unlink "$tmp/applied" or die $!;
    }

    # A failed second import must leave the operator a usable record even
    # when the helper itself prints nothing. Never run the queued third row.
    {
        local $ENV{MB2046_FAIL} = 'install/migrations/20260102_example.sql';
        local $ENV{MB2033_RC} = 0;
        my $output = qx{printf '%s\\n' y 1 y 2 y 3 y '' | bash "\$MB2029_ROOT/configure" -c "\$MB2029_ROOT/mediabot.conf" --drift-only 2>&1};
        $assert->is($?, 43 << 8, 'preserve the second import failure');
        $assert->is(_slurp_719("$tmp/applied"), $one . $two, 'stop before the third import');
        my $log = _slurp_719("$tmp/configure.log");
        $assert->like($log, qr/Migration helper completed: 20260101_example\.sql/, 'record the completed import');
        $assert->like($log, qr/Migration failed: 20260102_example\.sql \(exit 43\)/, 'record failed row and status');
        $assert->unlike($log, qr/Migration helper completed: 20260102/, 'no completion for failed import');
        $assert->like($output, qr/Check database state before retrying/, 'warn about partial changes');
        $assert->unlike($output, qr/Re-running drift check/, 'no clean recheck masking a failed import');
        unlink "$tmp/applied" or die $!;
    }

    # A typo during a follow-up check must not destroy the partial import log.
    {
        my $prior = _slurp_719("$tmp/configure.log");
        my $output = qx{bash "\$MB2029_ROOT/configure" -c "\$MB2029_ROOT/typo/missing.conf" --drift-only 2>&1};
        $assert->is($?, 1 << 8, 'missing drift config still fails');
        $assert->like($output, qr/Configuration not found: .*missing\.conf/, 'identify the missing config');
        $assert->ok(!-e "$tmp/typo", 'no directory tree for a mistyped path');
        $assert->is(scalar _slurp_719("$tmp/configure.log"), $prior, 'missing config preserves partial import history');
        my $eof = qx{bash "\$MB2029_ROOT/configure" --drift-only </dev/null 2>&1};
        $assert->ok($? != 0, 'closed input cancels configuration selection');
        $assert->is(scalar _slurp_719("$tmp/configure.log"), $prior, 'closed prompt preserves partial import history');
    }

    # A single filename must never create extra rows or redraw the menu.
    for my $char ("\n", "\r", "\t") {
        my $name = "$tmp/install/migrations/extra$char" . "row.sql";
        open my $file, '>', $name or die $!;
        print {$file} "SELECT 1;\n";
        close $file;
        my $output = qx{bash "\$MB2029_ROOT/configure" --drift-only --yes 2>&1};
        my $code = ord $char;
        $assert->is($?, 2 << 8, "reject filename containing control byte $code");
        $assert->unlike($output, qr/Official migration files|row\.sql/, "hide menu for control byte $code");
        $assert->like($output, qr/control character/, "explain invalid filename ($code)");
        local $ENV{MB2044_PATH} = $name;
        my $direct = qx{bash "\$MB2029_ROOT/install/db_migrate.sh" fixture_db "\$MB2044_PATH" 2>&1};
        $assert->is($?, 1 << 8, "helper rejects control byte $code");
        $assert->unlike($direct, qr/mysql-called|Migration applied successfully|row\.sql/, "no import or raw filename ($code)");
        $assert->like($direct, qr/control character/, "helper explains invalid path ($code)");
        unlink $name or die $!;
    }

    # A producer may emit valid rows before reporting a read or sort error.
    for my $stage (qw(find sort cut)) {
        my $stub = "$tmp/bin/$stage";
        open my $cmd, '>', $stub or die $!;
        print {$cmd} "#!/bin/sh\n";
        print {$cmd} $stage eq 'find' ? "printf '20260101_example.sql\\000'\n" : "cat\n";
        print {$cmd} "exit 37\n";
        close $cmd;
        chmod 0755, $stub;
        my $output = qx{bash "\$MB2029_ROOT/configure" --drift-only --yes 2>&1};
        $assert->is($?, 37 << 8, "propagate $stage failure after partial output");
        $assert->unlike($output, qr/Official migration files|20260101_example/, "hide partial list after $stage failure");
        $assert->like($output, qr/Cannot list official migrations/, "explain $stage failure");
        unlink $stub or die $!;
    }
    unlink $_ or die $! for File::Glob::bsd_glob("$tmp/install/migrations/*.sql");
    my $empty = qx{bash "\$MB2029_ROOT/configure" --drift-only --yes 2>&1};
    $assert->is($?, 1 << 8, 'empty directory leaves unresolved drift');
    $assert->unlike($empty, qr/Cannot list official migrations|^\s*1\)/m, 'no phantom row or error on empty list');
};
