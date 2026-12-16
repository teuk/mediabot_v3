use strict;
use warnings;
use utf8;
use Encode qw(encode_utf8);
use English qw(-no_match_vars);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/../..";
use IPC::Open3 qw(open3);
use JSON::PP qw(decode_json encode_json);
use POSIX qw(strftime);
use Symbol qw(gensym);
use Test::More;

my $root = File::Spec->rel2abs("$Bin/../..");
my $package = "$root/plugins/lune-tcl-v3";
my $temp = tempdir(CLEANUP => 1);
my $shim = "$temp/bin";
mkdir $shim or die "mkdir $shim: $!";
open my $curl, '>', "$shim/curl" or die "open fake curl: $!";
print {$curl} <<'SH';
#!/bin/sh
: > "$MB1499_API_CALLED"
for arg do
    if [ "$arg" = --show-error ]; then
        printf '%s\n' 'curl: (28) Simulated timeout' >&2
    fi
done
exit 28
SH
close $curl or die "close fake curl: $!";
chmod 0700, "$shim/curl" or die "chmod fake curl: $!";

local $ENV{MB1499_API_CALLED} = "$temp/network-attempt";
local $ENV{MB1499_SCRIPT} = "$package/lib/moon.tcl";
local $ENV{XDG_CACHE_HOME} = $temp;
local $ENV{PATH} = "$shim:$ENV{PATH}";

# Exercise a fresh interpreter for each CLI mode. Subsequent --try and
# --test runs inherit only the loaded dependencies, never a previous run's
# plugin registry, arguments or sidecar state.
my %workshop_seen;
sub run {
    my ($input, @argv) = @_;
    my ($in, $out, $err) = (undef, undef, gensym());
    my $preload = @argv >= 3 && $argv[0] eq $EXECUTABLE_NAME
        && $argv[1] eq "$root/tools/plugin_v3_workshop.pl"
        && ($argv[2] eq '--try' || $argv[2] eq '--test')
        && $workshop_seen{$argv[2]}++;
    if ($preload) {
        require Mediabot::Plugin::WorkshopV3;
        require Mediabot::Mediabot;
        require IO::Async::Loop;
        require Mediabot::Scheduler;
    }
    # open3's single dash forks with the same three pipes as the exec path.
    my $pid = open3($in, $out, $err, $preload ? ('-') : @argv);
    if (!$pid) {
        local $0 = $argv[1];
        local @ARGV = @argv[2..$#argv];
        FindBin::again();
        $CHILD_ERROR = 0;
        local $! = 0;
        my $result = do $0;
        die $@ if length $@;
        die "Cannot read $0: $!" if !defined($result) && $!;
        exit 0;
    }
    print {$in} encode_utf8($input);
    close $in or die "close test input: $!";
    local $/;
    my $output = <$out> // '';
    my $errors = <$err> // '';
    waitpid($pid, 0);
    return ($CHILD_ERROR, $output, $errors);
}

my @phase_names = ('New Moon', 'First Quarter', 'Full Moon', 'Last Quarter');
my @december = (
    [9, 12, 2026, '00:52'], [17, 12, 2026, '05:42'],
    [24, 12, 2026, '01:28'], [30, 12, 2026, '18:59'],
    [7, 1, 2027, '20:24'], [15, 1, 2027, '20:34'],
    [22, 1, 2027, '12:17'], [29, 1, 2027, '10:55'],
);
sub payload {
    my ($dates) = @_;
    return encode_json({ phasedata => [
        map { +{ phase => $phase_names[$_ % 4], day => $dates->[$_][0], month => $dates->[$_][1],
            year => $dates->[$_][2], time => $dates->[$_][3] } } 0 .. $#$dates
    ] });
}
local $ENV{MB1499_BODY} = payload(\@december);
my ($status, $out, $err) = run(<<'TCL', 'tclsh', '/dev/stdin');
source $::env(MB1499_SCRIPT)
proc expect {actual wanted label} {
    if {$actual ne $wanted} { error "$label: expected <$wanted>, got <$actual>" }
    puts "ok $label"
}
set now [clock scan "2026-12-06 00:00" -format {%Y-%m-%d %H:%M} -gmt 1]
set cache [::moon::cache_path]
set calls 0
proc fixture_fetch {now} { incr ::calls; return $::env(MB1499_BODY) }
proc outage {now} { incr ::calls; error "offline" }
proc broken {now} { incr ::calls; return {{"error":"unavailable"}} }
set french {handler moon_fr args {}}
set english {handler moon_en args {FULL}}
expect [::moon::command $french $now $cache fixture_fetch] \
    [list reply {🌑 Nouvelle lune · 2026-12-09 à 00:52 UTC · USNO}] {first lookup}
file mtime $cache $now
expect [::moon::command $english $now $cache outage] \
    [list reply {🌕 Full Moon · 2026-12-24 at 01:28 UTC · USNO}] {full moon from cache}
expect $calls 1 {fresh cache avoids the request}
set boundary [clock scan "2026-12-24 01:28" -format {%Y-%m-%d %H:%M} -gmt 1]
expect [lindex [::moon::lookup $boundary 1 $cache outage] 0] $boundary {inclusive phase boundary}
expect [clock format [lindex [::moon::lookup [expr {$boundary + 1}] 1 $cache outage] 0] \
    -gmt 1 -format {%Y-%m-%d}] 2027-01-22 {roll into next year}
file mtime $cache [expr {$now - 86400}]
set saved [::moon::read_cache $cache]
expect [::moon::command $english $now $cache broken] \
    [list reply {🌕 Full Moon · 2026-12-24 at 01:28 UTC · USNO}] {invalid refresh preserves usable prediction}
expect [::moon::read_cache $cache] $saved {failed refresh preserves cache bytes}
set later [clock scan "2026-12-10 12:00" -format {%Y-%m-%d %H:%M} -gmt 1]
file mtime $cache [expr {$later + 1}]
file mtime "$cache.retry" $later
set before $calls
expect [::moon::command $french $later $cache outage] \
    [list reply {🌓 Premier quartier · 2026-12-17 à 05:42 UTC · USNO}] {bundled phases during the retry delay}
expect $calls $before {retry delay skips HTTPS}
set after [expr {$later + 300}]
expect [::moon::command $english $after "" outage] \
    [list reply {🌕 Full Moon · 2026-12-24 at 01:28 UTC · USNO}] {cold cache uses the bundled full moon}
set january [clock scan "2027-01-01" -format {%Y-%m-%d} -gmt 1]
expect [::moon::command $english $january "" outage] \
    [list reply {🌕 Full Moon · 2027-01-22 at 12:17 UTC · USNO}] {bundled full moon across years}
set expired [clock scan "2028-01-01" -format {%Y-%m-%d} -gmt 1]
expect [::moon::command $english $expired "" outage] \
    [list notice {Lunar phases are temporarily unavailable.}] {expired calendar yields no date}
set before_calendar [clock scan "2025-12-30" -format {%Y-%m-%d} -gmt 1]
expect [::moon::bundled_phase $before_calendar 0] {} {bundled calendar has a starting boundary}
expect [::moon::status $now ""] 1 {status accepts the bundled calendar without a cache}
expect [::moon::status $expired ""] 0 {status rejects an expired offline calendar}
# The fixture ends with a last quarter after its final full moon.
set cutoff [clock scan "2027-01-23" -format {%Y-%m-%d} -gmt 1]
set partial "$cache.partial"
set saved_calendar $::moon::calendar
set ::moon::calendar "$partial.no-bundled-calendar"
set before $calls
expect [::moon::command $english $cutoff $partial fixture_fetch] \
    [list notice {Lunar phases are temporarily unavailable.}] {full moon unavailable}
expect [::moon::read_cache $partial] $::env(MB1499_BODY) {remaining quarter cached}
expect [file exists "$partial.retry"] 1 {full moon retry is bounded}
file mtime $partial $cutoff
file mtime "$partial.retry" $cutoff
set again [expr {$cutoff + 1}]
expect [::moon::command $french $again $partial outage] \
    [list reply {🌗 Dernier quartier · 2027-01-29 à 10:55 UTC · USNO}] {remaining quarter delivered}
expect [::moon::command $english $again $partial outage] \
    [list notice {Lunar phases are temporarily unavailable.}] {full moon still unavailable}
expect [expr {$calls - $before}] 1 {both selectors share one provider request}
expect [::moon::status $again $partial] 1 {last quarter still available offline}
expect [::moon::status $again $partial 1] 0 {full moon unavailable despite remaining quarter}
set ::moon::calendar $saved_calendar
set directory_cache "$cache.directory"
file mkdir $directory_cache
expect [catch {::moon::write_cache $directory_cache test}] 1 {directory cache destination rejected}
expect [glob -nocomplain -directory $directory_cache -types f *] {} {no visible file misplaced}
expect [glob -nocomplain -directory $directory_cache -types {hidden f} *] {} {no hidden file misplaced}
expect [::moon::command $french $now $directory_cache fixture_fetch] \
    [list reply {🌑 Nouvelle lune · 2026-12-09 à 00:52 UTC · USNO}] {valid online phase survives failed cache write}
file delete $directory_cache
::moon::write_cache $directory_cache first
::moon::write_cache $directory_cache second
expect [::moon::read_cache $directory_cache] second {regular cache file can be replaced}
set retry_cache "$cache.marker-test"
set marker "$retry_cache.retry"
file mkdir $marker
file mtime $marker $now
set before $calls
::moon::command $french $now $retry_cache fixture_fetch
expect [expr {$calls - $before}] 1 {directory mtime cannot postpone provider lookup}
expect [file isdirectory $marker] 1 {successful lookup leaves unrelated directory in place}
file delete $marker
::moon::write_cache $marker ""
file mtime $marker [expr {$now - $::moon::retry_seconds}]
file mtime $retry_cache [expr {$now - $::moon::fresh_seconds}]
set before $calls
::moon::command $french $now $retry_cache fixture_fetch
expect [expr {$calls - $before}] 1 {lookup resumes at the real marker deadline}
expect [file exists $marker] 0 {successful refresh clears expired regular marker}
::moon::write_cache $marker ""
file mtime $marker [expr {$now - $::moon::retry_seconds + 1}]
expect [::moon::status $now $retry_cache] 1 {active cooldown preserves offline availability}
expect [::moon::retry_remaining [expr {$now + 1}] $retry_cache] 0 {cooldown expires at its deadline}
file mtime $marker [expr {$now + 1}]
expect [::moon::retry_remaining $now $retry_cache] 0 {future marker imposes no cooldown}
set impossible [string map [list {"day":9} {"day":32}] $::env(MB1499_BODY)]
expect [catch {::moon::parse $impossible}] 1 {invalid provider date}
set missing [string map [list {"First Quarter"} {"Bad Phase"}] $::env(MB1499_BODY)]
expect [catch {::moon::parse $missing}] 1 {unknown phase}
set jump [string map [list {"phase":"New Moon"} {"phase":"First Quarter"}] $::env(MB1499_BODY)]
expect [catch {::moon::parse $jump}] 1 {incomplete phase sequence}
TCL
is($status, 0, 'Tcl command, validation and cache tests pass') or diag $err, $out;
like($out, qr/ok incomplete phase sequence/, 'Tcl assertions ran through the end');
like($out, qr/Bundled USNO calendar: New Moon on 2026-12-09 00:52 UTC/,
    'Offline status describes the available bundled phase');
like($out, qr/Bundled coverage ends: 2027-12-\d\d \d\d:\d\d UTC/,
    'Offline status reports the end of bundled coverage');
like($out, qr/^Automatic USNO requests deferred for 1s\.$/m,
    'Offline status shows the exact remaining automatic retry delay');
is($err, '', 'Tcl tests have no interpreter errors');

($status, $out, $err) = run('', $EXECUTABLE_NAME, "$root/tools/plugin_v3_workshop.pl",
    '--test', 'lune-tcl-v3', '--directory', "$root/plugins", '--grant', 'irc.reply', '--grant', 'irc.notice');
is($status, 0, 'The shipped offline workshop fixture passes') or diag $out, $err;
like($out, qr/passed 4 offline API v3 command step\(s\)/, 'The fixture checks both commands and silent channel modes');

# Seed a fresh synthetic calendar for a full dispatch through the script
# process and IRC action validator, using future dates on any test host.
my $now = time;
my @calendar = map {
    my @stamp = gmtime($now + ($_ + 1) * 7 * 86400);
    [$stamp[3], $stamp[4] + 1, $stamp[5] + 1900, '12:00']
} 0 .. 7;
my $cache = "$temp/mediabot/lune-tcl-v3/phases.json";
open my $file, '>:raw', $cache or die "seed cache: $!";
print {$file} payload(\@calendar);
close $file or die "close cache: $!";
my ($y0, $m0, $d0) = @{$calendar[0]}[2, 1, 0];
my ($y2, $m2, $d2) = @{$calendar[2]}[2, 1, 0];
my $next = sprintf('🌑 Nouvelle lune · %04d-%02d-%02d à 12:00 UTC · USNO', $y0, $m0, $d0);
my $full = sprintf('🌕 Full Moon · %04d-%02d-%02d at 12:00 UTC · USNO', $y2, $m2, $d2);
my $fixture = "$temp/replies.json";
open $file, '>:raw', $fixture or die "write fixture: $!";
print {$file} encode_json({ steps => [
    {command => 'lune', replies => [['PRIVMSG', '#workshop', $next]]},
    {command => 'moon', data => {args => ['full']}, replies => [['PRIVMSG', '#workshop', $full]]},
] });
close $file or die "close fixture: $!";
($status, $out, $err) = run('', $EXECUTABLE_NAME, "$root/tools/plugin_v3_workshop.pl",
    '--test', 'lune-tcl-v3', '--directory', "$root/plugins", '--fixture', $fixture,
    '--grant', 'irc.reply', '--grant', 'irc.notice');
is($status, 0, 'Both real interpreter commands publish the expected IRC reply') or diag $out, $err;
like($out, qr/passed 2 offline API v3 command step\(s\)/, 'Both language variants reach the workshop output');
($status, $out, $err) = run('', 'tclsh', "$package/lib/moon.tcl", '--status');
is($status, 0, 'The offline status CLI succeeds with a fresh cache') or diag $out, $err;
like($out, qr/Cache \(fresh\): New Moon on \Q$y0\E-\d\d-\d\d 12:00 UTC/,
    'The status CLI reports the next phase from the cache');
($status, $out, $err) = run('', 'tclsh', "$package/lib/moon.tcl", '--status', 'full');
is($status, 0, 'Full-moon status accepts a locally available full moon');
my $full_date = sprintf('%04d-%02d-%02d', $y2, $m2, $d2);
like($out, qr/Cache \(fresh\): Full Moon on \Q$full_date\E 12:00 UTC/, 'Full-moon status selects the requested event');
($status, $out, $err) = run('', 'tclsh', "$package/lib/moon.tcl", '--status', 'typo');
is($status >> 8, 2, 'Unknown status selector reports a usage error');
for my $args (['--refresh', 'full'], ['--stats']) {
    ($status, $out, $err) = run('{"data":{"handler":"moon_en","args":[]}}',
        'tclsh', "$package/lib/moon.tcl", @$args);
    is($status >> 8, 2, "@$args exits with a usage error");
    is($out, '', "@$args emits no plugin response");
    like($err, qr/^Usage: .*--status .*--refresh/m, "@$args lists the supported modes");
}
ok(!-e $ENV{MB1499_API_CALLED}, 'All workshop tests run offline');

($status, $out, $err) = run('', 'tclsh', "$package/lib/moon.tcl", '--refresh');
is($status >> 8, 1, 'A failed explicit refresh exits unsuccessfully');
like($err, qr/USNO cache refresh: HTTPS request failed \(curl exit code 28\)\./,
    'Refresh reports the stage and curl exit code');
like($err, qr/curl: \(28\) Simulated timeout/, 'Explicit refresh preserves the curl diagnostic');

my $managed = "$root/plugins/examples-v3/lune-http";
unlink $ENV{MB1499_API_CALLED};
my @try_workshop = ($EXECUTABLE_NAME, "$root/tools/plugin_v3_workshop.pl", '--try');
($status, $out, $err) = run('', @try_workshop, 'lune-tcl-v3',
    '--directory', "$root/plugins", '--command', 'lune', '--arg', 'demain',
    '--grant', 'irc.reply', '--grant', 'irc.notice');
my $notice = eval { decode_json($out) };
is($status, 0, 'Rehearsal runs the Tcl usage check') or diag $out, $err;
is_deeply($notice && $notice->{step}{replies},
    [['NOTICE', 'Pablo', 'Syntaxe : !lune [pleine]']],
    'Rehearsal captures a private notice separately from channel replies');

($status, $out, $err) = run('', $EXECUTABLE_NAME, "$root/tools/plugin_v3_workshop.pl",
    '--create', 'noisy-perl', '--directory', $temp);
is($status, 0, 'Create a native command to check rehearsal diagnostics') or diag $out, $err;
open my $diagnostic, '>>:raw', "$temp/noisy-perl/lib/Greeting.pm" or die $!;
print {$diagnostic} "print qq(Native plugin diagnostic\n);\n1;\n" or die $!;
close $diagnostic or die $!;
($status, $out, $err) = run('', @try_workshop, 'noisy-perl', '--directory', $temp,
    '--command', 'noisy_perl', '--grant', 'irc.reply');
my $native_trial = eval { decode_json($out) };
is_deeply($native_trial && $native_trial->{step}{replies},
    [['PRIVMSG', '#workshop', 'Hello from this channel.']],
    'Standard output remains JSON when native code prints during loading');
like($err, qr/^Native plugin diagnostic$/m, 'Native output goes to standard error');

my $read_json = sub {
    open my $input, '<:raw', $_[0] or die "$_[0]: $!";
    local $/;
    return JSON::PP::decode_json(<$input>);
};
my $sample = $read_json->("$managed/sample.json");
my $sample_fixture = $read_json->("$managed/workshop.test.json");
my $sample_body = $sample_fixture->{steps}[0]{http_response}{body};
cmp_ok(length($sample_body), '<=', 2048, 'The sample fits the managed HTTPS budget');
is_deeply(JSON::PP::decode_json($sample_body), $sample,
    'The offline fixture replays the sample published over HTTPS');
my $usno_calendar = $read_json->("$package/data/usno-phases-2026-2027.json");
ok(scalar(grep {
    $_->{phase} eq $sample->{phase}
        && sprintf('%04d-%02d-%02d %s', @{$_}{qw(year month day time)}) eq $sample->{at_utc}
} @{ $usno_calendar->{phasedata} }), 'The tutorial sample phase belongs to the bundled USNO calendar');

my @try_http = (@try_workshop, 'lune-http-python-v3', '--directory', $managed,
    '--request', '-', '--grant', 'irc.reply', '--grant', 'http.fetch');
my $request = {
    command => 'lune_http_demo',
    data => {channel => '#atelier', nick => 'Léa'},
    http_response => {status => 200, body => $sample_body},
};
for my $mode (qw(on observe off)) {
    ($status, $out, $err) = run(
        JSON::PP->new->encode({%$request, mode => $mode}), @try_http);
    my $trial = eval { decode_json($out) };
    is($status, 0, "One managed HTTPS command can be tried in $mode mode") or diag $out, $err;
    is_deeply($trial, {
        outcome => $mode eq 'off' ? 'off' : 'ran',
        http_requests => $mode eq 'off' ? 0 : 1,
        step => {
            command => $request->{command}, data => $request->{data}, mode => $mode,
            ($mode eq 'off' ? () : (http_response => $request->{http_response})),
            replies => $mode eq 'on'
                ? [['PRIVMSG', '#atelier', 'USNO sample 2026-12-06 | New Moon 2026-12-09 00:52 UTC | HTTPS 200']]
                : [],
        },
    }, "Rehearsal reports the HTTPS use and actual replies in $mode mode");
}
($status, $out, $err) = run(
    JSON::PP->new->encode({%$request, replies => []}), @try_http);
ok($status && $out eq '' && $err =~ /Command request must declare command/,
    'Rehearsal rejects assertion fields rather than silently ignoring them');
($status, $out, $err) = run(' ' x 65537, @try_http);
ok($status && $out eq '' && $err =~ /Workshop request exceeds 65536 bytes/,
    'Standard input uses the same bounded JSON reader as fixture files');

my $recorded = "$temp/captured-http.test.json";
($status, $out, $err) = run(JSON::PP->new->encode($request), @try_http, '--record', $recorded);
my $capture = eval { decode_json($out) };
is($status, 0, 'A managed HTTPS rehearsal records a new fixture') or diag $out, $err;
my $original = $read_json->($recorded);
is_deeply($original, {steps => [$capture->{step}]},
    'Recording preserves the HTTP response and captured replies in the fixture format');
($status, $out, $err) = run(JSON::PP->new->encode($request), @try_http, '--record', $recorded);
ok($status && $err =~ /already exists/, 'Recording refuses an existing fixture');
is_deeply($read_json->($recorded), $original, 'Refusal preserves the first fixture');
my $linked = "$temp/local-link.test.json";
symlink "$temp/untouched.json", $linked or die $!;
($status, $out, $err) = run(JSON::PP->new->encode($request), @try_http, '--record', $linked);
ok($status && $err =~ /already exists/ && -l $linked && !-e "$temp/untouched.json",
    'Recording leaves a dangling symlink and its target untouched');
my $rejected = "$temp/invalid-command.test.json";
($status, $out, $err) = run(JSON::PP->new->encode({%$request, command => 'unknown_captured_command'}),
    @try_http, '--record', $rejected);
ok($status && $err =~ /command is not registered/ && !-e $rejected,
    'A failed rehearsal never publishes a fixture');

my $joins = "$root/plugins/examples-v3/join-notice";
my @try_join = (@try_workshop, 'join-notice-tcl-v3', '--directory', $joins,
    '--request', '-', '--grant', 'irc.notice', '--grant', 'events.subscribe');
my $join = {
    event => 'irc.channel.join',
    version => 1,
    data => {channel => '#atelier', nick => 'Élodie'},
    config => {greeting => 'Salut'},
};
for my $mode (qw(on observe off)) {
    my $step = {%$join, mode => $mode};
    my $destination = "$temp/captured-join-$mode.test.json";
    ($status, $out, $err) = run(JSON::PP->new->encode($step), @try_join,
        '--record', $destination);
    my $result = eval { decode_json($out) };
    is($status, 0, "A Tcl JOIN can be rehearsed in $mode mode") or diag $out, $err;
    is_deeply($result, {
        outcome => $mode eq 'off' ? 'off' : 'ran',
        http_requests => 0,
        step => { %$step, replies => $mode eq 'on'
            ? [['NOTICE', 'Élodie', 'Salut, Élodie !']] : [] },
    }, "The JSON report reflects JOIN delivery in $mode mode");
    is_deeply($read_json->($destination), {steps => [$result->{step}]},
        "Recording serializes the $mode result as a regular fixture");
    ($status, $out, $err) = run('', $EXECUTABLE_NAME, "$root/tools/plugin_v3_workshop.pl",
        '--test', 'join-notice-tcl-v3', '--directory', $joins, '--fixture', $destination,
        '--grant', 'irc.notice', '--grant', 'events.subscribe');
    is($status, 0, "The recorded $mode event can be replayed as a test") or diag $out, $err;
}
($status, $out, $err) = run(JSON::PP->new->encode({%$join, command => 'lune'}), @try_join);
ok($status && $err =~ /Event request must declare event/,
    'A single rehearsal rejects a mixture of command and event');

for my $language (qw(python tcl)) {
    ($status, $out, $err) = run('', $EXECUTABLE_NAME, "$root/tools/plugin_v3_workshop.pl",
        '--test', "lune-http-$language-v3", '--directory', $managed,
        '--fixture', "$managed/workshop.test.json", '--grant', 'irc.reply', '--grant', 'http.fetch');
    is($status, 0, "Managed HTTP has an offline $language workshop scenario") or diag $out, $err;
    like($out, qr/passed 8 offline API v3 command step\(s\)/,
        "$language receives success and failure and keeps observe/off silent");

    ($status, $out, $err) = run('', $EXECUTABLE_NAME, "$root/tools/plugin_v3_workshop.pl",
        '--test', "http-probe-$language-v3", '--directory', "$root/plugins/examples-v3/http-check",
        '--grant', 'irc.reply', '--grant', 'http.fetch');
    is($status, 0, "The HTTPS probe works in the $language workshop") or diag $out, $err;
    like($out, qr/passed 5 offline API v3 command step\(s\)/,
        "$language verifies the body, handles failure and respects observe/off");
}
ok(!-e $ENV{MB1499_API_CALLED}, 'The managed HTTP samples do not invoke curl');

done_testing();
