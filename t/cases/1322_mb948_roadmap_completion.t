use strict;
use warnings;
use utf8;
use Test::More;
use DBI;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use File::Temp qw(tempdir);
use File::Spec;
use JSON::PP;
use Mediabot::Conversation::Profiles;
use Mediabot::Plugin::ScaffoldV3;
use Mediabot::Plugin::WorkshopFixture ();
use Mediabot::ChannelCommands;
use Mediabot::Context;
{
    package MB948::DBI;our @ISA=('DBI');
    package MB948::DBI::db;our @ISA=('DBI::db');
    sub prepare {
        my ($db,$sql,@rest)=@_;
        push @{$db->{private_mb948}{sql}},$sql;
        $sql =~ s/\s+FOR UPDATE\s*\z//;
        return $db->SUPER::prepare($sql,@rest);
    }
    sub commit {
        my ($db)=@_;
        return if $db->{private_mb948}{fail_commit};
        return $db->SUPER::commit;
    }
    package MB948::DBI::st;our @ISA=('DBI::st');
    sub execute {
        my ($st,@bind)=@_;
        my $s=$st->{Database}{private_mb948};
        if ($st->{Statement} =~ /\A\s*(?:INSERT|UPDATE|DELETE)\b/) {
            $s->{writes}++;
            return if $s->{fail_write} && $s->{writes}==$s->{fail_write};
        }
        return $st->SUPER::execute(@bind);
    }
    package MB948::User;
    sub is_authenticated {$_[0]{auth}}
    sub id {1}
    sub has_level {$_[1] eq 'Master' ? $_[0]{master} : 1}
    package MB948::Channel;sub get_id {37}
    package MB948::Wrapper;sub ensure_connected {$_[0]{db}}
    package MB948::Bot;sub get_user_from_message {$_[0]{test_user}}
}
my $make=sub {
    my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',{
        RaiseError=>1,PrintError=>0,AutoCommit=>1,RootClass=>'MB948::DBI'});
    $db->{private_mb948}={sql=>[],writes=>0};
    $db->do('CREATE TABLE CHANNEL(id_channel INTEGER PRIMARY KEY,name TEXT)');
    $db->do('CREATE TABLE CHANSET_LIST(id_chanset_list INTEGER PRIMARY KEY,chanset TEXT)');
    $db->do('CREATE TABLE CHANNEL_SET(id_channel_set INTEGER PRIMARY KEY,id_channel INTEGER,id_chanset_list INTEGER)');
    $db->do('CREATE TABLE HAILO_CHANNEL(id_hailo_channel INTEGER PRIMARY KEY,id_channel INTEGER UNIQUE,ratio INTEGER)');
    $db->do("INSERT INTO CHANNEL VALUES (37,'#test'),(38,'#other')");
    $db->do("INSERT INTO CHANSET_LIST VALUES (1,'HailoChatter'),(2,'Spark'),(3,'SparkAction'),(4,'OtherFlag')");
    $db->do('INSERT INTO CHANNEL_SET(id_channel,id_chanset_list) VALUES (37,1),(37,4),(38,1)');
    $db->do('INSERT INTO HAILO_CHANNEL(id_channel,ratio) VALUES (37,17),(38,65)');
    $db->{private_mb948}={sql=>[],writes=>0};
    return bless {dbh=>$db,channels=>{'#test'=>bless({},'MB948::Channel')},
        _chanset_cache=>{"#Test\x001"=>1,"#other\x001"=>2},
        _hailo_ratio_cache=>{'#test'=>17,'#other'=>65}},'MB948::Bot';
};
my $state=sub {
    my ($db)=@_;
    return [$db->selectall_arrayref('SELECT id_channel,id_chanset_list FROM CHANNEL_SET ORDER BY id_channel,id_chanset_list'),
        $db->selectall_arrayref('SELECT id_channel,ratio FROM HAILO_CHANNEL ORDER BY id_channel')];
};
my $op=sub {Mediabot::Conversation::Profiles::operate($_[0],37,'#test',$_[1])};
my $bot=$make->();my $db=$bot->{dbh};my $original=$state->($db);
my $r=$op->($bot,'show');ok($r->{ok} && !$r->{changed},'profile show reads the current custom state');
is_deeply($state->($db),$original,'show changes no stored settings');
is($db->{private_mb948}{writes},0,'show issues no DML');
$r=$op->($bot,'quiet');ok($r->{ok} && $r->{changed},'quiet profile applies');
is_deeply([@{$r->{state}}{qw(HailoChatter Spark SparkAction ratio)}],[0,0,0,17],
    'quiet suppresses three spontaneous gates and preserves ratio');
ok(!exists($bot->{_chanset_cache}{"#Test\x001"}) && !exists($bot->{_hailo_ratio_cache}{'#test'}),
    'committed changes invalidate channel flag and ratio caches');
ok(exists($bot->{_chanset_cache}{"#other\x001"}) && exists($bot->{_hailo_ratio_cache}{'#other'}),
    'another channel cache remains intact');
$r=$op->($bot,'quiet');ok($r->{ok} && !$r->{changed} && $r->{undo_available},'repeat application preserves the previous undo point');
$r=$op->($bot,'restore');ok($r->{ok},'restore succeeds against the exact expected current settings');
is_deeply($state->($db),$original,'restore returns all prior flag presence and ratio values, preserving unrelated settings');
is($op->($bot,'restore')->{code},'no_previous_profile','restore consumes its one previous state');
for my $mode (qw(balanced animated)) {
    $bot=$make->();$db=$bot->{dbh};$original=$state->($db);$r=$op->($bot,$mode);
    is_deeply([@{$r->{state}}{qw(HailoChatter Spark SparkAction ratio)}],
        $mode eq 'balanced' ? [0,1,1,17] : [1,1,1,3],"$mode applies its explicit gates and chatter chance");
    ok($op->($bot,'restore')->{ok},"$mode can restore");
    is_deeply($state->($db),$original,"$mode restore retains unrelated channel state");
}
$bot=$make->();$db=$bot->{dbh};$db->do('DELETE FROM HAILO_CHANNEL WHERE id_channel=37');
$original=$state->($db);ok($op->($bot,'animated')->{ok},'animated can create a missing ratio');
ok($op->($bot,'restore')->{ok},'the previously absent ratio can be restored');
is_deeply($state->($db),$original,'restore recovers initial ratio absence');
$bot=$make->();$db=$bot->{dbh};$op->($bot,'balanced');$db->do('UPDATE HAILO_CHANNEL SET ratio=18 WHERE id_channel=37');
$original=$state->($db);is($op->($bot,'restore')->{code},'settings_changed','concurrent edit refuses whole restore');
is_deeply($state->($db),$original,'a refused restore leaves the foreign edit and flags intact');
for my $failure (1,2,3) {
    $bot=$make->();$db=$bot->{dbh};$original=$state->($db);
    $db->{private_mb948}{fail_write}=$failure;$r=$op->($bot,'animated');
    ok(!$r->{ok},"write failure $failure refuses the transaction");
    is_deeply($state->($db),$original,"write failure $failure rolls back earlier writes");
    ok(!exists($bot->{_conversation_profile_undo}),"failed write $failure publishes no undo state");
}
$bot=$make->();$db=$bot->{dbh};$original=$state->($db);$db->{private_mb948}{fail_commit}=1;
ok(!$op->($bot,'balanced')->{ok},'false-returning commit is a failure');
is_deeply($state->($db),$original,'failed commit restores the previous settings');
$bot=$make->();$db=$bot->{dbh};$db->begin_work;$db->do('UPDATE HAILO_CHANNEL SET ratio=19 WHERE id_channel=38');
ok(!$op->($bot,'balanced')->{ok},'caller-owned transaction is refused');
is($db->selectrow_array('SELECT ratio FROM HAILO_CHANNEL WHERE id_channel=38'),19,'refusal does not roll back the caller transaction');
$db->rollback;
$bot=$make->();$db=$bot->{dbh};$db->do('DELETE FROM CHANSET_LIST WHERE chanset=\'Spark\'');$original=$state->($db);
ok(!$op->($bot,'balanced')->{ok},'missing catalogue is refused instead of silently creating a new flag');
is_deeply($state->($db),$original,'invalid catalogue changes nothing');
$bot=$make->();$op->($bot,'quiet');my $newdb=$make->()->{dbh};$bot->{db}=bless({db=>$newdb},'MB948::Wrapper');
is($op->($bot,'restore')->{code},'connection_changed','undo cannot cross to another DB handle');

my @notices;my $run=sub {
    my ($bot,$user,@args)=@_;
    $bot->{test_user}=$user;
    return Mediabot::ChannelCommands::channelSet_ctx(Mediabot::Context->new(bot=>$bot,nick=>'Pablo',
        channel=>'#test',command=>'chanset',args=>['#test','profile',@args],user=>$user));
};
{
 no warnings 'redefine';
 local *Mediabot::ChannelCommands::checkUserChannelLevel=sub {1};
 local *Mediabot::ChannelCommands::botNotice=sub {push @notices,$_[2];1};
 local *Mediabot::ChannelCommands::logBot=sub {1};
 $bot=$make->();$original=$state->($bot->{dbh});
 $run->($bot,bless({auth=>1,master=>0},'MB948::User'),'animated');
 like($notices[-1] // '',qr/require Master/,'Administrator/channel access cannot bypass stricter Hailo profile authority');
 is_deeply($state->($bot->{dbh}),$original,'denied user changes no profile setting');
 $run->($bot,bless({auth=>1,master=>1},'MB948::User'),'balanced');
 like(join(' ',@notices),qr/Spark=on SparkAction=on/,'existing chanset handler exposes the native profile result');
 @notices=();$run->($bot,bless({auth=>1,master=>1},'MB948::User'),'animated','extra');
 like(join(' ',@notices),qr/Syntax: chanset/,'ambiguous extra arguments are refused');
}
my $tmp=tempdir(CLEANUP=>1);my $out=Mediabot::Plugin::ScaffoldV3::create(directory=>$tmp,name=>'first-v3',command=>'first_greeting');
ok(-f "$out->{directory}/plugin.json" && -f "$out->{directory}/lib/Greeting.pm",'scaffold creates a complete minimal package');
my $manifest=do {open my $fh,'<',"$out->{directory}/plugin.json" or die $!;local $/;decode_json(<$fh>)};
is_deeply($manifest->{capabilities},['irc.reply'],'generated example requests only its required capability');
is($manifest->{activation}{default},'off','generated example stays default off');
ok(!eval {Mediabot::Plugin::ScaffoldV3::create(directory=>$tmp,name=>'first-v3');1},'existing package is never overwritten');
for my $name ('../escape','a/b','Bad Name','x;touch') {
 ok(!eval {Mediabot::Plugin::ScaffoldV3::create(directory=>$tmp,name=>$name);1},'unsafe package names are refused before writing');
}
my $link="$tmp/linked";symlink($out->{directory},$link) or die $!;
ok(!eval {Mediabot::Plugin::ScaffoldV3::create(directory=>$link,name=>'other');1},'symlink parent is refused');
open my $workshop,'-|',$^X,'tools/plugin_v3_workshop.pl','--check' or die $!;
my $report=do {local $/;<$workshop>};my $closed=close $workshop;
ok($closed,'generated package completes its real native runtime lifecycle');
like($report,qr/observe\/on\/off.*unload and stale-handler refusal/,'workshop verifies activation, isolation, unload and stale callbacks');

my $accepted_command = 'g' x 24;
my $boundary = Mediabot::Plugin::ScaffoldV3::create(
    directory => $tmp, name => 'limit-v3', command => $accepted_command);
ok(-f "$boundary->{directory}/plugin.json", 'scaffold accepts the runtime command length limit');
for my $args (
    { name => 'over-limit-v3', command => 'g' x 25 },
    { name => 'a' x 25 },
) {
    my $created = eval { Mediabot::Plugin::ScaffoldV3::create(directory => $tmp, %$args); 1 };
    ok(!$created && $@ =~ /invalid command name/,
        'scaffold rejects an overlong explicit or derived command through ManifestV3');
    ok(!-e "$tmp/$args->{name}", 'the rejected scaffold leaves no package directory');
}

sub workshop_cli_1322 {
    return workshop_process_1322(undef, @_);
}

my $appels_workshop = 0;
sub workshop_process_1322 {
    my ($input, @args) = @_;
    my $cli_reelle = (++$appels_workshop == 1);
    unless ($cli_reelle) {
        require Mediabot::Plugin::WorkshopV3;
        require Mediabot::Mediabot;
        require IO::Async::Loop;
        require Mediabot::Scheduler;
        # Share compiled CLI dependencies across forks. Keep the first exec
        # cold and defer the ZIP stack until the archive scenarios begin.
        require Getopt::Long;
        require FindBin;
        require Mediabot::Plugin::WorkshopChat if $args[0] eq '--chat';
        require Mediabot::Plugin::WorkshopGuide if $args[0] =~ /\A--(?:start|ready|unpack)\z/;
        require Mediabot::Plugin::WorkshopBundle if $args[0] =~ /\A--(?:pack|unpack|check-bundle)\z/;
    }
    my $pid = open my $child, '-|';
    die "cannot fork workshop validator: $!" unless defined $pid;
    if (!$pid) {
        open STDIN, '<:raw', $input or die $! if defined $input;
        open STDERR, '>&STDOUT' or die $!;
        if ($cli_reelle) {
            exec $^X, 'tools/plugin_v3_workshop.pl', @args or die $!;
        }

        local $0 = File::Spec->rel2abs('tools/plugin_v3_workshop.pl');
        local @ARGV = @args;
        FindBin::again();
        local $! = 0;
        my $result = do $0;
        die $@ if length $@;
        die "Cannot read $0: $!" if !defined($result) && $!;
        exit 0;
    }
    my $output = do { local $/; <$child> };
    my $ok = close $child;
    return ($ok, $output // '', $?);
}

sub workshop_chat_1322 {
    my ($text, @args) = @_;
    my $input = "$tmp/workshop-chat-input";
    open my $chat_file, '>:encoding(UTF-8)', $input or die $!;
    print {$chat_file} $text or die $!;
    close $chat_file or die $!;
    return workshop_process_1322($input, '--chat', @args);
}

sub validate_workshop_1322 {
    return workshop_cli_1322('--validate', @_);
}

my ($valid, $validation) = validate_workshop_1322('first-v3',
    '--directory', $tmp, '--grant', 'irc.reply');
ok($valid, 'the author can validate their generated package in a custom directory');
like($validation, qr/first-v3 0\.1\.0 loaded disabled and unloaded.*commands: 1\/1 mounted/s,
    'the validator exercises the real command registration');

($valid, $validation) = validate_workshop_1322('hello-v3');
ok($valid, 'an existing package validates without any test grants');
like($validation, qr/events: 0\/1 mounted.*jobs: 0\/1 mounted.*grants: none/s,
    'declared resources without a test grant remain unmounted');

($valid, $validation) = validate_workshop_1322('hello-v3',
    '--grant', 'events.subscribe', '--grant', 'scheduler.jobs');
ok($valid, 'the validator mounts and unloads real listeners and jobs with requested grants');
like($validation, qr/events: 1\/1 mounted.*jobs: 1\/1 mounted/s,
    'the report shows mounted listener and job counts');

($valid, $validation) = validate_workshop_1322('first-v3',
    '--directory', $tmp, '--grant', 'http.fetch');
ok(!$valid, 'the offline runtime rejects an unrequested test grant');
like($validation, qr/capability 'http\.fetch' was not requested/,
    'the validator returns the runtime grant error');

Mediabot::Plugin::ScaffoldV3::create(directory => $tmp, name => 'collision-v3', command => 'choose');
($valid, $validation) = validate_workshop_1322('collision-v3', '--directory', $tmp);
ok(!$valid, 'a conflicting command is checked against the actual built-in registry');
like($validation, qr/mounting API v3 command 'choose'/, 'the report identifies the conflicting command');

sub write_fixture_1322 {
    my ($path, $steps) = @_;
    open my $fixture, '>:raw', $path or die $!;
    print {$fixture} encode_json({steps => $steps}) or die $!;
    close $fixture or die $!;
}

sub read_report_1322 {
    my ($path) = @_;
    open my $report, '<:raw', $path or die "$path: $!";
    my $contents = do { local $/; <$report> };
    close $report or die $!;
    return decode_json($contents);
}

my ($tested, $test_report) = workshop_cli_1322('--test', 'first-v3',
    '--directory', $tmp, '--grant', 'irc.reply');
ok($tested, 'generated Perl package passes its editable default fixture');
like($test_report, qr/passed 4 offline API v3 command step/, 'fixture exercises on, observe and off');

my ($tried, $trial) = workshop_cli_1322('--try', 'first-v3', '--directory', $tmp,
    '--command', 'first_greeting', '--grant', 'irc.reply');
ok($tried, 'one native command can run without an existing fixture') or diag($trial);
is_deeply(eval { decode_json($trial) }, {
    outcome => 'ran', http_requests => 0,
    step => {command => 'first_greeting', data => {args => []},
        replies => [['PRIVMSG', '#workshop', 'Hello from this channel.']]},
}, 'native rehearsal exports the captured IRC message');

my $python = Mediabot::Plugin::ScaffoldV3::create(
    directory => $tmp, name => 'test-python', language => 'python');
($tested, $test_report) = workshop_cli_1322('--test', 'test-python',
    '--directory', $tmp, '--grant', 'irc.reply');
ok($tested && $test_report =~ /passed 4 offline API v3 command step/,
    'Python package runs its generated Unicode fixture through the subprocess runtime');

my $custom_fixture = "$tmp/alternate.test.json";
($tried, $trial) = workshop_cli_1322('--try', 'test-python', '--directory', $tmp,
    '--command', 'test_python', '--arg', encode_utf8('Élodie'), '--grant', 'irc.reply');
my $unicode_trial = eval { decode_json($trial) };
is_deeply($unicode_trial && $unicode_trial->{step},
    {command => 'test_python', data => {args => ['Élodie']},
        replies => [['PRIVMSG', '#workshop', 'Bonjour, Élodie!']]},
    'repeatable argument options feed UTF-8 input to the real interpreter') or diag($trial);
if ($tried && $unicode_trial) {
    write_fixture_1322($custom_fixture, [$unicode_trial->{step}]);
    my ($roundtrip, $report) = workshop_cli_1322('--test', 'test-python',
        '--directory', $tmp, '--fixture', $custom_fixture, '--grant', 'irc.reply');
    ok($roundtrip && $report =~ /passed 1 offline API v3 command step/,
        'the generated step can become a regular regression test') or diag($report);
}
write_fixture_1322($custom_fixture, [{command => 'test_python',
    data => {nick => 'Karo', channel => '#chosen'},
    replies => [['PRIVMSG', '#chosen', 'Bonjour, Karo!']]}]);
my @custom = ('--test', 'test-python', '--directory', $tmp, '--fixture', $custom_fixture);
($tested, $test_report) = workshop_cli_1322(@custom, '--grant', 'irc.reply');
ok($tested && $test_report =~ /passed 1 offline API v3 command step/,
    'an existing Python plugin can use an explicit fixture with channel and nick');
($tested, $test_report) = workshop_cli_1322(@custom);
ok(!$tested && $test_report =~ /Step 1 failed:.*actions were refused/,
    'an ungranted subprocess reply fails the fixture with the runtime error');

write_fixture_1322($custom_fixture, [{command => 'test_python',
    replies => [['PRIVMSG', '#workshop', 'wrong greeting']]}]);
($tested, $test_report) = workshop_cli_1322(@custom, '--grant', 'irc.reply');
ok(!$tested && $test_report =~ /Step 1 reply mismatch.*wrong greeting.*Bonjour, Pablo!/s,
    'mismatches contain the expected and captured replies');

open my $crashing_script, '>:raw', "$python->{directory}/lib/greeting.py" or die $!;
print {$crashing_script} "raise SystemExit(1)\n" or die $!;
close $crashing_script or die $!;
write_fixture_1322($custom_fixture, [{command => 'test_python', mode => 'observe', replies => []}]);
($tested, $test_report) = workshop_cli_1322(@custom, '--grant', 'irc.reply');
ok(!$tested && $test_report =~ /Step 1 failed:.*script process failed/,
    'a failed interpreter cannot pass a silent observe test');

write_fixture_1322($custom_fixture, [{command => 'test_python', mode => 'observe',
    failure => {contains => 'script process failed'}, replies => []}]);
($tested, $test_report) = workshop_cli_1322(@custom, '--grant', 'irc.reply');
ok($tested, 'an expected asynchronous interpreter failure is recorded before the step completes')
    or diag($test_report);

my $guard_dir = Mediabot::Plugin::ScaffoldV3::create(
    directory => $tmp, name => 'guard-python', language => 'python')->{directory};
my $guard_path = "$guard_dir/plugin.json";
open my $guard_read, '<:raw', $guard_path or die $!;
my $guard_manifest = decode_json(do { local $/; <$guard_read> });
close $guard_read or die $!;
$guard_manifest->{commands}{guard_python}{level} = 'Master';
$guard_manifest->{commands}{guard_python}{aliases} = ['guard_alias'];
open my $guard_write, '>:raw', $guard_path or die $!;
print {$guard_write} encode_json($guard_manifest) or die $!;
close $guard_write or die $!;

my $master = {role => 'Master', authenticated => JSON::PP::true};
my $owner = {role => 'Owner', authenticated => JSON::PP::true};
($tried, $trial) = workshop_cli_1322('--try', 'guard-python', '--directory', $tmp,
    '--command', 'guard_alias', '--grant', 'irc.reply');
is_deeply(eval { decode_json($trial) }, {
    outcome => 'denied', http_requests => 0,
    step => {command => 'guard_alias', data => {args => []}, expect => 'denied', replies => []},
}, 'a refused command has a distinct outcome and exports the access assertion') or diag($trial);

($tried, $trial) = workshop_cli_1322('--try', 'guard-python', '--directory', $tmp,
    '--command', 'guard_alias', '--request', $custom_fixture);
ok(!$tried && $trial =~ /Usage:/, 'rehearsal rejects simultaneous command and request options');
my @access = ('--test', 'guard-python', '--directory', $tmp,
    '--fixture', $custom_fixture, '--grant', 'irc.reply');
write_fixture_1322($custom_fixture, [
    {command => 'guard_python', expect => 'denied', replies => []},
    {command => 'guard_alias', caller => {%$owner, authenticated => JSON::PP::false},
        expect => 'denied', replies => []},
    {command => 'guard_python', caller => {%$master, role => 'Administrator'},
        expect => 'denied', replies => []},
    {command => 'guard_alias', caller => $master,
        replies => [['PRIVMSG', '#workshop', 'Bonjour, Pablo!']]},
    {command => 'guard_python', caller => $owner, mode => 'observe', replies => []},
    {command => 'guard_python', caller => $owner, mode => 'off', replies => []},
    {command => 'guard_python', expect => 'denied', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@access);
ok($tested && $test_report =~ /passed 7 offline API v3 command step/,
    'the registry enforces identification, role order and activation on commands and aliases');

write_fixture_1322($custom_fixture, [
    {command => 'guard_alias', mode => 'observe', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@access);
ok(!$tested && $test_report =~ /expected 'ran' in 'observe'.*1 access denial/,
    'an unexpected access denial cannot pass as a silent observe result');

write_fixture_1322($custom_fixture, [
    {command => 'guard_python', caller => $master, mode => 'observe', expect => 'denied', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@access);
ok(!$tested && $test_report =~ /expected 'denied' but a script started/,
    'a false denial expectation fails even if the command produces no reply');

write_fixture_1322($custom_fixture, [
    {command => 'guard_python', caller => {%$master, authenticated => 'false'}, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@access);
ok(!$tested && $test_report =~ /caller must have a stock role and a JSON authenticated boolean/,
    'a string cannot stand in for a boolean authentication state');

my @observer = ('--test', 'channel-observer-v3', '--directory', 'plugins/examples-v3');
($tested, $test_report) = workshop_cli_1322(@observer, '--grant', 'events.subscribe', '--grant', 'irc.reply');
ok($tested && $test_report =~ /passed 13 offline API v3 command\/event step/,
    'one package observes joins, reports its state per channel and replies only to active word events');

my @event_fixture = (@observer, '--fixture', $custom_fixture);
write_fixture_1322($custom_fixture, [
    {event => 'irc.channel.join', mode => 'off', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /requires --grant events\.subscribe/,
    'no subscription cannot be mistaken for an off event that was ignored');

write_fixture_1322($custom_fixture, [
    {event => 'irc.channel.join', version => 2, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'events.subscribe');
ok(!$tested && $test_report =~ /version 2 is not declared/,
    'an unsupported version cannot enter the event bus');

write_fixture_1322($custom_fixture, [
    {event => 'irc.channel.join', data => {is_self => 'false'}, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'events.subscribe');
ok(!$tested && $test_report =~ /invalid event data field 'is_self'/,
    'ambiguous join booleans fail before emission');

write_fixture_1322($custom_fixture, [
    {event => 'irc.channel.word', data => {word => 'two words'}, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'events.subscribe');
ok(!$tested && $test_report =~ /did not reach its bus listener/,
    'the actual word producer rejects non-word input');

write_fixture_1322($custom_fixture, [
    {event => 'irc.channel.word', mode => 'observe', data => {word => 'salut'}, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'events.subscribe');
ok(!$tested && $test_report =~ /Step 1 failed:.*API v3 event.*capability 'irc\.reply' was not granted/,
    'a deferred handler failure is reported even for an observe step expecting silence');

write_fixture_1322($custom_fixture, [
    {event => 'irc.channel.word', mode => 'observe', data => {word => 'salut'},
        failure => {contains => "capability 'irc.reply' was not granted"}, replies => []},
    {event => 'irc.channel.join', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'events.subscribe');
ok($tested, 'a matched deferred handler failure allows the next event to run')
    or diag($test_report);

my @job_grants = ('--grant', 'scheduler.jobs', '--grant', 'irc.channel_message');
($tested, $test_report) = workshop_cli_1322(@observer,
    '--fixture', 'plugins/examples-v3/channel-observer-v3/jobs.test.json',
    '--grant', 'events.subscribe', '--grant', 'irc.reply', @job_grants);
ok($tested && $test_report =~ /passed 8 offline API v3 command\/event\/job step/,
    'one fixture exercises native job ticks, cross-channel policies and suppression of real timers');

write_fixture_1322($custom_fixture, [{job => 'pulse', channels => {}, replies => []}]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /job fixture requires --grant scheduler\.jobs/,
    'a missing registration cannot pass as a scheduled job with no eligible channels');

write_fixture_1322($custom_fixture, [{job => 'undeclared', channels => {}, replies => []}]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, @job_grants);
ok(!$tested && $test_report =~ /job must be declared by 'channel-observer-v3'/,
    'workshop cannot tick an undeclared scheduler task');

write_fixture_1322($custom_fixture, [
    {job => 'pulse', channels => {'#a[1]' => {}, '#a{1}' => {}}, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, @job_grants);
ok(!$tested && $test_report =~ /duplicate IRC channel in job policies/,
    'RFC1459 equivalent channels may not specify two policies for one tick');

write_fixture_1322($custom_fixture, [
    {job => 'pulse', channels => {'#workshop' => {mode => 'observe'}}, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'scheduler.jobs');
ok(!$tested && $test_report =~ /Step 1 failed:.*API v3 job.*capability 'irc\.channel_message' was not granted/,
    'a job failure remains visible in observe even when replies are empty');

my $job_failure = {channel => '#Atelier{1}', contains => "capability 'irc.channel_message' was not granted"};
write_fixture_1322($custom_fixture, [
    {job => 'pulse', channels => {'#atelier[1]' => {}}, failure => $job_failure, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'scheduler.jobs');
ok($tested, 'job failures can target a single channel using RFC1459 identity')
    or diag($test_report);

write_fixture_1322($custom_fixture, [
    {job => 'pulse', channels => {'#atelier[1]' => {}, '#other' => {}},
        failure => $job_failure, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'scheduler.jobs');
ok(!$tested && $test_report =~ /Step 1: expected one job failure, saw 2/,
    'an expected job failure does not mask an additional channel failure');

my @storage_grant = ('--grant', 'storage.kv');
{
    my $storage_tmp = "$tmp/storage-run";
    mkdir $storage_tmp or die $!;
    local $ENV{TMPDIR} = $storage_tmp;
    my @storage_fixture = (@observer,
        '--fixture', 'plugins/examples-v3/channel-observer-v3/storage.test.json', @storage_grant);
    for (1 .. 2) {
        ($tested, $test_report) = workshop_cli_1322(@storage_fixture);
        ok($tested && $test_report =~ /passed 8 offline API v3 command step/,
            'each storage run starts empty and checks writes, RFC1459 channel scopes and suppression');
    }
    opendir my $temp_entries, $storage_tmp or die $!;
    my @leftovers = grep { $_ ne '.' && $_ ne '..' } readdir $temp_entries;
    closedir $temp_entries or die $!;
    is_deeply(\@leftovers, [], 'workshop removes both run directories and their storage files');
}

my $empty_storage = {global => {revision => 0, values => {}}};
write_fixture_1322($custom_fixture, [
    {command => 'workshop_remember', mode => 'off', replies => [], storage => $empty_storage},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /storage assertions require --grant storage\.kv/,
    'a silent command does not allow assertions without the explicit storage grant');

write_fixture_1322($custom_fixture, [
    {command => 'workshop_remember', data => {args => ['channel', 'reel']}, replies => [],
        storage => {channels => {'#workshop' => {revision => 1, values => {note => 'autre'}}}}},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, @storage_grant);
ok(!$tested && $test_report =~ /Step 1 channel storage '#workshop' mismatch.*autre.*reel/s,
    'a storage mismatch identifies the channel and shows expected and captured documents');

($tested, $test_report) = workshop_cli_1322(@observer,
    '--fixture', 'plugins/examples-v3/channel-observer-v3/failures.test.json', @storage_grant);
ok($tested && $test_report =~ /passed 3 offline API v3 command step/,
    'an expected command failure preserves storage and the next write succeeds')
    or diag($test_report);

my $failing_command = {command => 'workshop_remember', data => {args => ['unknown', 'value']},
    failure => {contains => 'Expected a global or channel value'}, replies => []};
write_fixture_1322($custom_fixture, [
    $failing_command,
    {%$failing_command, data => {args => ['global', 'value']}},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, @storage_grant);
ok(!$tested && $test_report =~ /Step 2: expected one command failure, saw 0/,
    'failure history from a previous step cannot satisfy a missing new failure');

write_fixture_1322($custom_fixture, [
    {%$failing_command, failure => {contains => 'Expected .* channel value'}},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, @storage_grant);
ok(!$tested && $test_report =~ /Step 1: expected failure containing .*got: .*Expected a global or channel value/,
    'a different diagnostic fails and the expected fragment is literal');

write_fixture_1322($custom_fixture, [{%$failing_command, mode => 'off'}]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /Step 1: failure requires an active command/,
    'a suppressed invocation cannot be declared as a failure');

write_fixture_1322($custom_fixture, [
    {event => 'irc.channel.join', replies => [], storage => $empty_storage},
    {job => 'pulse', channels => {}, replies => [], storage => $empty_storage},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture, '--grant', 'events.subscribe',
    '--grant', 'scheduler.jobs', @storage_grant);
ok($tested && $test_report =~ /passed 2 offline API v3 command\/event\/job step/,
    'the same read-only storage assertions work on event and job steps');

my $restart_fixture = 'plugins/examples-v3/channel-observer-v3/restart.test.json';
my @restart_grants = ('--grant', 'events.subscribe', '--grant', 'irc.reply', @job_grants, @storage_grant);
($tested, $test_report) = workshop_cli_1322(@observer, '--fixture', $restart_fixture, @restart_grants);
ok($tested && $test_report =~ /passed 10 offline API v3 command\/event\/job\/restart step/,
    'restart restores persisted policy and storage, renews jobs and resumes event and command dispatch');

my ($steps_listed, $step_list) = workshop_cli_1322('--list-steps', 'channel-observer-v3',
    '--directory', 'plugins/examples-v3', '--fixture', $restart_fixture);
ok($steps_listed && $step_list =~ /\(10\s+steps\).*^\s*3\s+event\s+"irc\.channel\.join".*
    ^\s*5\s+job\s+"pulse".*^\s*6\s+restart.*^\s*10\s+command\s+"workshop_remember"/msx,
    'listing an explicit fixture identifies the event, job and restart by original number') or diag($step_list);

open my $restart_input, '<:raw', $restart_fixture or die $!;
my $restart_steps = decode_json(do { local $/; <$restart_input> })->{steps};
close $restart_input or die $!;
$restart_steps->[6]{replies}[0][2] = 'Deliberately incorrect expected reply.';
write_fixture_1322($custom_fixture, $restart_steps);
my @limited_restart = (@observer, '--fixture', $custom_fixture, @restart_grants);
my $passed_report = "$tmp/passed-report.json";
($tested, $test_report) = workshop_cli_1322(@limited_restart, '--through', 6, '--report', $passed_report);
ok($tested && $test_report =~ /passed 6 offline API v3 command\/event\/job\/restart step.*\(steps 1-6 of 10\)/,
    'prefix replay restores and verifies storage after restart before stopping') or diag($test_report);
my $passed_run = read_report_1322($passed_report);
is_deeply([@{$passed_run}{qw(version package status total_steps selected_steps)}],
    [1, 'channel-observer-v3', 'passed', 10, 6], 'a successful report identifies the fixture range');
is_deeply([map { [$_->{number}, $_->{status}] } @{ $passed_run->{steps} }],
    [map { [$_, 'passed'] } 1..6], 'the report lists only the six executed steps');
is_deeply($passed_run->{steps}[5],
    {number => 6, kind => 'restart', status => 'passed', expected_replies => [], captured_replies => []},
    'a simulated restart receives its own report entry');

my $failed_report = "$tmp/failed-report.json";
my (undef, $bare_error, $bare_status) = workshop_cli_1322(@limited_restart, '--through', 8);
my $reported_status;
($tested, $test_report, $reported_status) = workshop_cli_1322(
    @limited_restart, '--through', 8, '--report', $failed_report);
ok(!$tested && $test_report =~ /Step 7 reply mismatch.*Deliberately incorrect expected reply/s,
    'writing the report preserves the failing exit status and original diagnostic') or diag($test_report);
is_deeply([$reported_status, $test_report], [$bare_status, $bare_error],
    'reporting preserves the exact process status and diagnostic of the same failed execution');
my $failed_run = read_report_1322($failed_report);
is_deeply([@{$failed_run}{qw(status total_steps selected_steps)}, scalar @{ $failed_run->{steps} }],
    ['failed', 10, 8, 7], 'the report separates the selected range from the steps attempted');
like($failed_run->{error}, qr/Step 7 reply mismatch/, 'the report retains the original error');
is_deeply($failed_run->{steps}[-1], {
    number => 7, kind => 'command', status => 'failed',
    expected_replies => [['PRIVMSG', '#relance', 'Deliberately incorrect expected reply.']],
    captured_replies => [['PRIVMSG', '#relance', 'Aucune arrivée observée.']],
}, 'expected and captured replies remain machine-readable on a mismatch');

($tested, $test_report) = workshop_cli_1322(@limited_restart, '--through', 6, '--report', $failed_report);
ok(!$tested && $test_report =~ /Workshop report .* already exists/,
    'reusing a report path is refused before running the test') or diag($test_report);
is_deeply(read_report_1322($failed_report), $failed_run, 'an earlier failure report is preserved');

my $setup_report = "$tmp/setup-report.json";
($tested, $test_report) = workshop_cli_1322(@observer, '--fixture', "$tmp/missing.test.json",
    '--report', $setup_report);
ok(!$tested && $test_report =~ /Test fixture .* is not a file/, 'a missing fixture still fails the test');
my $setup_run = read_report_1322($setup_report);
ok($setup_run->{status} eq 'failed' && @{ $setup_run->{steps} } == 0
    && $setup_run->{error} =~ /Test fixture .* is not a file/,
    'a setup failure is present in the report without inventing steps');

($tested, $test_report) = workshop_cli_1322(@limited_restart, '--through', 7,
    '--report', "$tmp/missing-directory/report.json");
ok(!$tested && $test_report =~ /Step 7 reply mismatch.*missing-directory/s,
    'a report write error retains the original scenario failure') or diag($test_report);

for my $invalid ('0', '11', '2.5') {
    ($tested, $test_report) = workshop_cli_1322(@limited_restart, '--through', $invalid);
    ok(!$tested && $test_report =~ /--through must be a step number from 1 to 10/,
        "prefix limit $invalid is rejected") or diag($test_report);
}
($steps_listed, $step_list) = workshop_cli_1322('--list-steps', 'channel-observer-v3',
    '--directory', 'plugins/examples-v3', '--fixture', $restart_fixture, '--through', 6);
ok(!$steps_listed && $step_list =~ /Usage:/, 'listing refuses an execution-only prefix limit');

write_fixture_1322($custom_fixture, [
    {restart => JSON::PP::false, replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /restart must be JSON true/,
    'restart requires an explicit JSON true');

write_fixture_1322($custom_fixture, [
    {restart => JSON::PP::true, command => 'last_workshop_join', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /declare one command, event, job, restart, lifecycle or event_batch/,
    'restart is a distinct fixture step');

($tested, $test_report) = workshop_cli_1322(@observer,
    '--fixture', 'plugins/examples-v3/channel-observer-v3/lifecycle.test.json',
    '--grant', 'events.subscribe', '--grant', 'irc.reply', @job_grants, @storage_grant);
ok($tested && $test_report =~ /passed 11 offline API v3 command\/event\/job\/lifecycle step/,
    'disable blocks dispatch and ticks; enable retains observer state, the job sequence and storage')
    or diag($test_report);

write_fixture_1322($custom_fixture, [
    {lifecycle => 'pause', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /Step 1: lifecycle must be enable or disable/,
    'lifecycle accepts only the two activation actions');

write_fixture_1322($custom_fixture, [
    {command => 'last_workshop_join', expect => 'disabled', replies => []},
]);
($tested, $test_report) = workshop_cli_1322(@event_fixture);
ok(!$tested && $test_report =~ /Step 1: expect must be ran or denied/,
    'an enabled package cannot satisfy an explicit disabled expectation');

Mediabot::Plugin::ScaffoldV3::create(
    directory => $tmp, name => 'restart-python', language => 'python');
write_fixture_1322($custom_fixture, [
    {command => 'restart_python', replies => [['PRIVMSG', '#workshop', 'Bonjour, Pablo!']]},
    {lifecycle => 'disable', replies => []},
    {command => 'restart_python', expect => 'disabled', replies => []},
    {restart => JSON::PP::true, replies => []},
    {command => 'restart_python', mode => 'observe', expect => 'disabled', replies => []},
    {lifecycle => 'enable', replies => []},
    {command => 'restart_python', data => {args => ['Élodie']},
        replies => [['PRIVMSG', '#workshop', 'Bonjour, Élodie!']]},
]);
($tested, $test_report) = workshop_cli_1322('--test', 'restart-python', '--directory', $tmp,
    '--fixture', $custom_fixture, '--grant', 'irc.reply');
ok($tested && $test_report =~ /passed 7 offline API v3 command\/restart\/lifecycle step/,
    'a disabled external command stays blocked after restart and runs once re-enabled')
    or diag($test_report);

my ($listed, $catalog) = workshop_cli_1322('--list-templates');
ok($listed, 'the workshop lists available templates') or diag($catalog);
my (undef, @catalog_rows) = split /\n/, $catalog;
is_deeply([map { [split /\s{2,}/] } @catalog_rows], [
    ['command', 'public command', 'perl/python/tcl', 'irc.reply'],
    ['https', 'HTTPS command', 'python/tcl', 'http.fetch, irc.reply'],
    ['icebreaker', 'conversation cards', 'perl/python/tcl', 'irc.reply, irc.notice'],
    ['join', 'irc.channel.join', 'python/tcl', 'events.subscribe, irc.notice'],
    ['kick', 'irc.channel.kick', 'python/tcl', 'events.subscribe, irc.reply'],
    ['part', 'irc.channel.part', 'python/tcl', 'events.subscribe, irc.reply'],
    ['topic', 'irc.channel.topic', 'python/tcl', 'events.subscribe, irc.reply'],
], 'the catalogue shows the resource, languages and grants of each template');
my ($mixed_mode, $mixed_report) = workshop_cli_1322(
    '--list-templates', '--create', 'unexpected-package', '--directory', $tmp);
ok(!$mixed_mode && $mixed_report =~ /Usage:/ && !-e "$tmp/unexpected-package",
    'listing refuses a create operation in the same invocation');
($mixed_mode, $mixed_report) = workshop_cli_1322('--list-templates', '--verify');
ok(!$mixed_mode && $mixed_report =~ /Usage:/, 'verification requires creation');

my $starter_dir = "$tmp/first workshop";
mkdir $starter_dir or die "mkdir $starter_dir: $!";
for my $language (qw(perl python tcl)) {
    my $name = "quickstart-$language";
    my ($created, $report) = workshop_cli_1322('--create', $name, '--language', $language,
        '--directory', $starter_dir, '--verify');
    ok($created && $report =~ /Created default-off package $name.*passed 4 offline API v3 command step/s,
        "create and verify a $language starter in a directory with spaces") or diag($report);
}

for my $language (qw(perl python tcl)) {
    my $name = "created-icebreaker-$language";
    my ($created, $report) = workshop_cli_1322('--create', $name,
        '--template', 'icebreaker', '--language', $language, '--command', 'briseglace',
        '--directory', $starter_dir, '--verify');
    ok($created && $report =~ /$name; command briseglace.*passed 10 offline API v3 command step/s,
        "the generated $language exercise verifies its renamed command and both reply grants")
        or diag($report);

    my $chat_fixture = "$tmp/chat-$language.json";
    my $chat_text = <<'CHAT';
:channel #Lounge
:config {"default_topic":"games"}
:config {"default_topic":"invalid"}
!unknown
!briseglace
:channel #lounge
:nick Élodie
!briseglace help
CHAT
    my ($chatted, $transcript) = workshop_chat_1322($chat_text,
        $name, '--directory', $starter_dir, '--grant', 'irc.reply', '--grant', 'irc.notice',
        '--record', $chat_fixture);
    my @expected = ('Config unchanged:', 'Unknown plugin command.',
        'PRIVMSG #Lounge | Which game would you teach a friend in five minutes?',
        encode_utf8('NOTICE Élodie | Topics: games, music. Pick question 1 or 2.'),
        'Recorded 2 step(s).');
    ok($chatted && !(grep { index($transcript, $_) < 0 } @expected),
        "chat runs $language commands through real dispatch and captures the channel and caller at EOF")
        or diag($transcript);
    my ($replayed, $replay) = workshop_cli_1322('--test', $name, '--directory', $starter_dir,
        '--grant', 'irc.reply', '--grant', 'irc.notice', '--fixture', $chat_fixture);
    ok($replayed && $replay =~ /passed 2 offline API v3 command step/,
        "the $language chat recording replays as a Workshop fixture") or diag($replay);
}

my @counter_chat = ('counter-v3', '--directory', 'plugins/examples-v3',
    '--grant', 'irc.reply', '--grant', 'storage.kv');
my $chat_record = "$tmp/counter chat.json";
my ($chatted, $transcript) = workshop_chat_1322(<<'CHAT', @counter_chat, '--record', $chat_record);
:commands
!v3compteur +1
!v3compteur +1
:channel #other
!v3compteur
:channel #workshop
:mode observe
!v3compteur +1
:mode on
!v3compteur
:mode off
!v3compteur
:quit
!v3compteur +1
CHAT
ok($chatted, 'a stateful chat records the whole dialogue') or diag($transcript);
my @chat_replies = grep { /\A(?:PRIVMSG |\()/ } split /\n/, $transcript;
is_deeply(\@chat_replies, [
    'PRIVMSG #workshop | Compteur du canal : 1.',
    'PRIVMSG #workshop | Compteur du canal : 2.',
    'PRIVMSG #other | Compteur du canal : 0.',
    '(observe, ran; no reply)',
    'PRIVMSG #workshop | Compteur du canal : 2.',
    '(off, off; no reply)',
], 'one chat preserves state, isolates channels and captures both silent modes');
my ($replayed, $replay) = workshop_cli_1322('--test', @counter_chat, '--fixture', $chat_record);
ok($replayed && $replay =~ /passed 6 offline API v3 command step/,
    'the stateful chat replays from a fresh runtime') or diag($replay);
my $recording = Mediabot::Plugin::WorkshopFixture::read_request($chat_record);
($chatted, $transcript) = workshop_chat_1322("!v3compteur\n", @counter_chat, '--record', $chat_record);
ok(!$chatted && $transcript =~ /already exists/ && $transcript !~ /Offline chat/,
    'an existing recording is refused before code runs');
is_deeply(Mediabot::Plugin::WorkshopFixture::read_request($chat_record), $recording,
    'the existing recording is preserved');

my $no_chat_record = "$tmp/empty chat.json";
($chatted, $transcript) = workshop_chat_1322(":quit\n", @counter_chat, '--record', $no_chat_record);
ok($chatted && $transcript =~ /No commands captured/ && !-e $no_chat_record,
    'leaving without a command creates no empty fixture');
($chatted, $transcript) = workshop_chat_1322(("!v3compteur\n" x 33), @counter_chat,
    '--record', "$tmp/full chat.json");
ok($chatted && $transcript =~ /Recording has 32 steps.*Recorded 32 step/s,
    'a full recording retains 32 valid steps without running another command');

my $guide_directory = "$tmp/l'apprenti";
mkdir $guide_directory or die $!;
my $guide_input = "$tmp/guide-input";
open my $guide_lines, '>:raw', $guide_input or die $!;
print {$guide_lines} "!briseglace games 2\n!briseglace help\n:quit\n" or die $!;
close $guide_lines or die $!;
for my $language (qw(perl python tcl)) {
    my $name = "guided-$language";
    my @create = ('--start', $name, '--language', $language, '--command', 'briseglace',
        '--directory', $guide_directory);
    my ($started, $progress) = workshop_process_1322($guide_input, @create);
    ok($started && $progress =~ /passed 10 offline steps.*NOTICE Pablo .*Recorded 2 step.*passed 2 offline steps.*--ready $name/s,
        "the $language guided start creates, tests, chats and replays its own session")
        or diag($progress);
    my $session = "$guide_directory/$name/workshop.session.json";
    my @ready = ('--ready', $name, '--directory', $guide_directory, '--channel', '#dev-test',
        '--grant', 'irc.reply', '--grant', 'irc.notice');
    my ($ready, $plan) = workshop_cli_1322(@ready, '--fixture', $session);
    ok($ready && $plan =~ /passed 10 offline steps.*passed 2 offline steps.*\.plugins policy $name #dev-test observe.*\.plugins enable $name.*\.plugins policy $name #dev-test on.*\.plugins unload $name/s,
        "the $language guide checks both scenarios before printing the requested channel plan")
        or diag($plan);
    ok(!-e "plugins/$name", "the $language guide leaves the bot's plugins directory alone");

    my $archive = "$tmp/$name.zip";
    my $received = "$tmp/received $language";
    mkdir $received or die $!;
    my @pack = ('--pack', $name, '--directory', $guide_directory, '--output', $archive,
        '--grant', 'irc.reply', '--grant', 'irc.notice', '--fixture', $session);
    my @include;
    if ($language eq 'python') {
        my $lib = "$guide_directory/$name/lib";
        open my $asset, '>:raw', "$lib/card.txt" or die $!;
        print {$asset} 'card' or die $!;
        close $asset or die $!;
        open my $entry, '<:raw', "$lib/icebreaker.py" or die $!;
        my $source = do { local $/; <$entry> };
        close $entry or die $!;
        open $entry, '>:raw', "$lib/icebreaker.py" or die $!;
        print {$entry} <<'PYTHON', $source or die $!;
from pathlib import Path
directory = Path(__file__).parent
assert (directory / "card.txt").read_text() == "card"
(directory / "ran.txt").write_text("tested")
PYTHON
        close $entry or die $!;
        my ($built, $status) = workshop_cli_1322(@pack);
        ok(!$built && !-e $archive, 'export rejects a package that depends on a file omitted from the ZIP')
            or diag($status);
        @include = ('--include', 'lib/card.txt');
    }

    my ($built, $status) = workshop_cli_1322(@pack, @include);
    my ($signature) = $status =~ /SHA-256: ([0-9a-f]{64})/;
    ok($built && $signature && $status =~ /Staged package passed 10 offline steps.*Staged extra fixture passed 2 offline steps/s,
        "export tests the selected $language files and the extra fixture") or diag($status);
    my $bundle_report = "$tmp/bundle-$language.json";
    my $disposable = "$tmp/check-$language";
    mkdir $disposable or die $!;
    {
        local $ENV{TMPDIR} = $disposable;
        my ($checked, $log) = workshop_cli_1322('--check-bundle', $archive,
            '--sha256', $signature // '', '--report', $bundle_report);
        ok($checked && $log =~ /Bundle $name verified.*workshop\.test\.json passed 10.*workshop\.extra\.test\.json passed 2/s,
            "the recipient tests both $language scenarios directly from the ZIP") or diag($log);
    }
    my $checked_bundle = Mediabot::Plugin::WorkshopFixture::read_request($bundle_report);
    is_deeply([@{$checked_bundle}{qw(kind package sha256 phase status)},
            map { @{$_}{qw(name status total_steps)} } @{ $checked_bundle->{fixtures} }],
        ['bundle', $name, $signature, 'complete', 'passed',
            'workshop.test.json', 'passed', 10, 'workshop.extra.test.json', 'passed', 2],
        "the $language report names both fixtures, step counts and the checked archive");
    opendir my $workspace, $disposable or die $!;
    my @left = grep { $_ ne '.' && $_ ne '..' } readdir $workspace;
    closedir $workspace or die $!;
    is_deeply(\@left, [], "the $language check removes its temporary workspaces");
    my ($imported, $receipt) = workshop_cli_1322('--unpack', $archive, '--directory', $received,
        '--sha256', $signature // '');
    ok($imported && $receipt =~ /file checksums verified.*--ready $name.*workshop\.extra\.test\.json/s,
        "import verifies the $language archive and prints the command for its extra fixture")
        or diag($receipt);
    my ($rerun, $result) = workshop_cli_1322('--ready', $name, '--directory', $received,
        '--grant', 'irc.reply', '--grant', 'irc.notice',
        '--fixture', "$received/$name/workshop.extra.test.json");
    ok($rerun && $result =~ /passed 10 offline steps.*passed 2 offline steps.*Development IRC plan/s,
        "the imported $language package passes both scenarios") or diag($result);
    if ($language eq 'python') {
        ok(!-e "$guide_directory/$name/lib/ran.txt",
            'export uses a staged copy and leaves the original source directory untouched');
        ok(-f "$received/$name/lib/card.txt" && !-e "$received/$name/workshop.session.json",
            'the selected helper is included and the original session file is left out');
        my $pristine = "$tmp/imported without execution";
        mkdir $pristine or die $!;
        ($imported, $receipt) = workshop_cli_1322('--unpack', $archive, '--directory', $pristine);
        ok($imported && !-e "$pristine/$name/lib/ran.txt",
            'importing files does not execute the plugin');
        ($imported, $receipt) = workshop_cli_1322('--unpack', $archive, '--directory', $pristine);
        ok(!$imported && $receipt =~ /Destination exists/ && -f "$pristine/$name/lib/card.txt",
            'repeated import preserves the existing package');
        my $bad_parent = "$tmp/wrong digest";
        mkdir $bad_parent or die $!;
        ($imported, $receipt) = workshop_cli_1322('--unpack', $archive, '--directory', $bad_parent,
            '--sha256', '0' x 64);
        ok(!$imported && $receipt =~ /SHA-256 mismatch/ && !-e "$bad_parent/$name",
            'a wrong archive checksum prevents importing any files');
        ($built, $status) = workshop_cli_1322(@pack, @include);
        ok(!$built && $status =~ /already exists/ && -f $archive,
            'repeated export preserves the existing archive');

        require IO::Compress::Zip;
        my $changed = "$tmp/changed bundle.zip";
        my $zip = IO::Compress::Zip->new($changed, Name => 'workshop-bundle.json') or die 'ZIP open';
        $zip->print(encode_json({
            format => 'mediabot-workshop-zip-v1', package => 'changed-v3', grants => [],
            files => { 'plugin.json' => ('0' x 64) },
        })) or die 'ZIP index';
        $zip->newStream(Name => 'changed-v3/plugin.json') or die 'ZIP member';
        $zip->print('{}') or die 'ZIP contents';
        $zip->close or die 'ZIP close';
        ($imported, $receipt) = workshop_cli_1322('--unpack', $changed, '--directory', $bad_parent);
        ok(!$imported && $receipt =~ /member checksum mismatch/ && !-e "$bad_parent/changed-v3",
            'a changed package member fails the internal inventory check before import');

        my $bad_digest_report = "$tmp/bad-digest.json";
        my ($checked, $log) = workshop_cli_1322('--check-bundle', $archive,
            '--sha256', '0' x 64, '--report', $bad_digest_report);
        ok(!$checked && $log =~ /Bundle SHA-256 mismatch/,
            'checking a wrong ZIP digest fails before running fixtures');
        my $bad_digest = Mediabot::Plugin::WorkshopFixture::read_request($bad_digest_report);
        is_deeply([@{$bad_digest}{qw(phase status sha256 fixtures)}],
            ['archive', 'failed', $signature, []], 'the digest failure report contains no runtime attempts');

        ($checked, $log) = workshop_cli_1322('--check-bundle', $archive, '--report', $bundle_report);
        ok(!$checked && $log =~ /already exists/,
            'checking with an existing report destination fails closed');
        is_deeply(Mediabot::Plugin::WorkshopFixture::read_request($bundle_report), $checked_bundle,
            'an existing bundle report is preserved');

        require Mediabot::Plugin::WorkshopBundle;
        my ($index, $files) = Mediabot::Plugin::WorkshopBundle::_read_bundle($archive);
        my $extra_path = 'workshop.extra.test.json';
        my $extra_test = decode_json($files->{$extra_path});
        $extra_test->{steps}[1]{replies}[0][2] = 'An intentionally different reply.';
        $files->{$extra_path} = encode_json($extra_test);
        $index->{files}{$extra_path} = sha256_hex($files->{$extra_path});
        my $regression = "$tmp/reply-regression.zip";
        open my $zip_file, '>:raw', $regression or die $!;
        print {$zip_file} Mediabot::Plugin::WorkshopBundle::_encode_zip($index, $files) or die $!;
        close $zip_file or die $!;
        my $failure_report = "$tmp/bad-reply.json";
        ($checked, $log) = workshop_cli_1322('--check-bundle', $regression, '--report', $failure_report);
        ok(!$checked && $log =~ /workshop\.extra\.test\.json: Step 2 reply mismatch/,
            'an internally valid archive can fail on an identified fixture and step');
        my $regressed = Mediabot::Plugin::WorkshopFixture::read_request($failure_report);
        is_deeply([@{$regressed}{qw(phase status)}, map { $_->{status} } @{ $regressed->{fixtures} }],
            ['replay', 'failed', 'passed', 'failed'], 'the report retains the successful baseline');
        my $failed_step = $regressed->{fixtures}[1]{steps}[1];
        is_deeply([$failed_step->{number}, $failed_step->{expected_replies}[0][2],
            $failed_step->{captured_replies}[0][2]],
            [2, 'An intentionally different reply.', 'Topics: games, music. Pick question 1 or 2.'],
            'the report contains both sides of the failing assertion');
    }
    next unless $language eq 'perl';

    ($started, $progress) = workshop_process_1322($guide_input, @create);
    ok(!$started && $progress =~ /Destination exists/,
        'starting again preserves the edited package and session');
    my $bad_session = "$guide_directory/bad-session.json";
    write_fixture_1322($bad_session, [{command => 'briseglace', replies => []}]);
    ($ready, $plan) = workshop_cli_1322(@ready, '--fixture', $bad_session);
    ok(!$ready && $plan =~ /Step 1 reply mismatch/ && $plan !~ /Development IRC plan/,
        'the guide withholds the IRC plan on a failing extra scenario');
}
{
    local $ENV{TMPDIR} = $tmp;
    open my $stop_input, '>:raw', $guide_input or die $!;
    print {$stop_input} ":quit\n" or die $!;
    close $stop_input or die $!;
    my ($started, $progress) = workshop_process_1322($guide_input, '--start', 'hands-on-v3');
    my ($directory) = $progress =~ /Created an offline starter at ([^\n]+)\/hands-on-v3\n/;
    ok($started && defined($directory) && -f "$directory/hands-on-v3/plugin.json"
            && !-e "$directory/hands-on-v3/workshop.session.json"
            && $progress =~ /No commands captured/,
        'the one-argument start keeps a fresh workspace even when the learner exits the console')
        or diag($progress);
}

for my $language (qw(python tcl)) {
    my $name = "created-https-$language";
    my $command = $language eq 'tcl' ? 'mon_https' : 'created_https_python';
    my @create = ('--create', $name, '--template', 'https', '--directory', $tmp, '--verify',
        ($language eq 'tcl' ? ('--language', 'tcl', '--command', $command) : ()));
    my ($created, $report) = workshop_cli_1322(@create);
    ok($created && $report =~ /default-off package $name; command $command\./,
        "HTTPS template generates a default-off $language package") or diag($report);
    like($report, qr/passed 5 offline API v3 command step/,
        "HTTPS template uses its declared grants and offline HTTP fixture in $language");
    my ($inspected, $summary) = workshop_cli_1322('--inspect', $name, '--directory', $tmp);
    my @expected = ('manifest only', "Runtime: $language", 'Default activation: off',
        'Requested grants: http.fetch, irc.reply', 'Workshop fixture: workshop.test.json',
        "Command $command", 'Managed HTTPS input: data.http');
    ok($inspected && !(grep { index($summary, $_) < 0 } @expected),
        "the $language report describes the generated command and its fixture") or diag($summary);
    ($tested, $test_report) = workshop_cli_1322('--test', $name, '--directory', $tmp,
        '--grant', 'irc.reply', '--grant', 'http.fetch');
    ok($tested && $test_report =~ /passed 5 offline API v3 command step/,
        "the generated $language fixture exercises the renamed HTTPS command") or diag($test_report);
    ($created, $report) = workshop_cli_1322(@create);
    ok(!$created && $report =~ /Destination exists/,
        "repeating $language generation preserves the existing package") or diag($report);
}
for my $invalid (
    [['--language', 'perl'], qr/https template supports Python or Tcl/],
    [['--command', 'a' x 25], qr/invalid command name/],
) {
    my ($created, $report) = workshop_cli_1322('--create', 'bad-https', '--template', 'https',
        '--directory', $tmp, @{ $invalid->[0] });
    ok(!$created && $report =~ $invalid->[1] && !-e "$tmp/bad-https",
        'invalid HTTPS creation arguments leave no package') or diag($report);
}
my $inspect_package = Mediabot::Plugin::ScaffoldV3::create(
    directory => $tmp, name => 'inspect-only', language => 'perl');
my $inspect_script = "$inspect_package->{directory}/lib/Greeting.pm";
open my $invalid_code, '>', $inspect_script or die $!;
print {$invalid_code} "die qq(The workshop must not load this file);\n";
close $invalid_code or die $!;
my ($inspected, $summary) = workshop_cli_1322('--inspect', 'inspect-only', '--directory', $tmp);
ok($inspected && $summary =~ /Runtime: perl .*Config greeting \(string\)/s,
    'inspect reads a native manifest without importing the plugin') or diag($summary);
($steps_listed, $step_list) = workshop_cli_1322('--list-steps', 'inspect-only', '--directory', $tmp);
ok($steps_listed && $step_list =~ /\(4\s+steps\).*^\s*1\s+command\s+"inspect_only".*
    ^\s*3\s+command\s+"inspect_only"\s+mode="observe".*^\s*4\s+command\s+"inspect_only"\s+mode="off"/msx,
    'listing reads the default fixture without importing even invalid plugin code') or diag($step_list);
unlink $inspect_script or die $!;
($inspected, $summary) = workshop_cli_1322('--inspect', 'inspect-only', '--directory', $tmp);
ok($inspected && $summary =~ /missing or unsafe file/, 'inspect reports a missing entrypoint');
($inspected, $summary) = workshop_cli_1322('--inspect', '../inspect-only', '--directory', $tmp);
ok(!$inspected && $summary =~ /package name must be a lowercase slug/,
    'inspect shares the runtime package-name check');
($inspected, $summary) = workshop_cli_1322('--inspect', 'inspect-only',
    '--directory', $tmp, '--grant', 'irc.reply');
ok(!$inspected && $summary =~ /Usage:/, 'inspect refuses runtime-only grant options');

my $join_examples = 'plugins/examples-v3/join-notice';
for my $language (qw(python tcl)) {
    ($tested, $test_report) = workshop_cli_1322(
        '--test', "join-notice-$language-v3", '--directory', $join_examples,
        '--fixture', "$join_examples/workshop.test.json",
        '--grant', 'events.subscribe', '--grant', 'irc.notice');
    ok($tested && $test_report =~ m{passed 10 offline API v3 command/event/lifecycle step},
        "the published $language JOIN example passes the shared fixture")
        or diag($test_report);

    my $name = "created-join-$language";
    my @create_join = ('--create', $name, '--template', 'join', '--directory', $tmp, '--verify',
        ($language eq 'tcl' ? ('--language', 'tcl') : ()));
    my ($created, $create_report) = workshop_cli_1322(@create_join);
    ok($created && $create_report =~ /default-off package $name; event irc\.channel\.join/,
        "the workshop generates a $language JOIN package")
        or diag($create_report);
    like($create_report, qr{passed 10 offline API v3 command/event/lifecycle step},
        "JOIN template verifies the generated $language event handler with both grants");
    ($valid, $validation) = validate_workshop_1322($name, '--directory', $tmp,
        '--grant', 'events.subscribe', '--grant', 'irc.notice');
    ok($valid && $validation =~ m{loaded disabled and unloaded.*commands: 0/0 mounted.*events: 1/1 mounted}s,
        "the generated $language package mounts its only event without a command")
        or diag($validation);
    ($tested, $test_report) = workshop_cli_1322('--test', $name, '--directory', $tmp,
        '--grant', 'events.subscribe', '--grant', 'irc.notice');
    ok($tested && $test_report =~ m{passed 10 offline API v3 command/event/lifecycle step},
        "the generated $language package runs its own fixture without an explicit path")
        or diag($test_report);
    ($created, $create_report) = workshop_cli_1322(@create_join);
    ok(!$created && $create_report =~ /Destination exists/,
        "a repeated $language creation leaves the existing package in place");
}

for my $invalid (
    [['--template', 'join', '--command', 'intro'], qr/--command belongs to the command template/],
    [['--template', 'join', '--language', 'perl'], qr/join template supports Python or Tcl/],
    [['--template', 'part', '--command', 'intro'], qr/--command belongs to the command template/],
    [['--template', 'topic', '--language', 'perl'], qr/topic template supports Python or Tcl/],
    [['--template', 'unknown'], qr/Unknown package template.*--list-templates/],
) {
    my ($created, $create_report) = workshop_cli_1322('--create', 'bad-join', '--directory', $tmp,
        @{ $invalid->[0] });
    ok(!$created && $create_report =~ $invalid->[1] && !-e "$tmp/bad-join",
        'invalid template arguments fail before the destination is created')
        or diag($create_report);
}
my ($wrong_mode, $wrong_mode_report) = workshop_cli_1322(
    '--create-script', 'bad-sidecar', '--template', 'join', '--directory', $tmp);
ok(!$wrong_mode && $wrong_mode_report =~ /Usage:/ && !-e "$tmp/bad-sidecar",
    'API v2 sidecar creation refuses an API v3 template option');

my @event_reply_grants = ('--grant', 'events.subscribe', '--grant', 'irc.reply');
for my $template (qw(part topic kick)) {
    my $steps = $template eq 'kick' ? 8 : 7;
    for my $language (qw(python tcl)) {
        my $name = "created-$template-$language";
        my ($created, $create_report) = workshop_cli_1322(
            '--create', $name, '--template', $template, '--language', $language,
            '--directory', $tmp);
        ok($created && $create_report =~ /default-off package $name; event irc\.channel\.$template\./,
            "$template produces a default-off $language package") or diag($create_report);
        ($tested, $test_report) = workshop_cli_1322(
            '--test', $name, '--directory', $tmp, @event_reply_grants);
        ok($tested && $test_report =~ m{passed $steps offline API v3 command/event step},
            "$template passes its generated $language fixture") or diag($test_report);
        my $guide = do {
            open my $file, '<:encoding(UTF-8)', "$tmp/$name/README.md" or die $!;
            local $/;
            <$file>;
        };
        like($guide, qr/--test $name --grant events\.subscribe --grant irc\.reply.*\.plugins loadv3 $name events\.subscribe,irc\.reply/s,
            "$template documents the generated $language package's grants");
    }
}

my $part_examples = 'plugins/examples-v3/part-watch';
for my $language (qw(python tcl)) {
    ($tested, $test_report) = workshop_cli_1322(
        '--test', "part-watch-$language-v3", '--directory', $part_examples,
        '--fixture', "$part_examples/workshop.test.json",
        '--grant', 'events.subscribe', '--grant', 'irc.reply');
    ok($tested && $test_report =~ m{passed 7 offline API v3 command/event step},
        "the published $language PART example passes the shared fixture")
        or diag($test_report);
}

my $topic_examples = 'plugins/examples-v3/topic-watch';
($steps_listed, $step_list) = workshop_cli_1322('--list-steps', 'topic-watch-python-v3',
    '--directory', $topic_examples, '--fixture', "$topic_examples/event-batch.test.json");
ok($steps_listed && $step_list =~ /\(9 steps\).*^\s*1\s+event_batch 7 action\(s\).*^\s*2\s+event_batch 2 action\(s\)/ms,
    'batch actions are counted without changing the enclosing fixture step number') or diag($step_list);
for my $language (qw(python tcl)) {
    ($tested, $test_report) = workshop_cli_1322(
        '--test', "topic-watch-$language-v3", '--directory', $topic_examples,
        '--fixture', "$topic_examples/workshop.test.json", @event_reply_grants);
    ok($tested && $test_report =~ m{passed 7 offline API v3 command/event step},
        "the published $language TOPIC example passes its shared fixture")
        or diag($test_report);
    ($tested, $test_report) = workshop_cli_1322(
        '--test', "topic-watch-$language-v3", '--directory', $topic_examples,
        '--fixture', "$topic_examples/event-batch.test.json", @event_reply_grants);
    ok($tested && $test_report =~ m{passed 9 offline API v3 command/event step},
        "the published $language batch checks pending and running event handlers")
        or diag($test_report);
}
my @batch_fixture = ('--test', 'topic-watch-python-v3', '--directory', $topic_examples,
    '--fixture', $custom_fixture, @event_reply_grants);
my $stale_topic = {event => 'irc.channel.topic', data => {channel => '#salon', topic => ''}};
my $other_topic = {event => 'irc.channel.topic', data => {channel => '#atelier', topic => ''}};
my $saturated_batch = {
    event_batch => [
        {policy => '#salon'}, {policy => '#atelier'},
        (map { {%$stale_topic, expect => 'queued'} } 1..32),
        {%$stale_topic, expect => 'dropped'},
        {checkpoint => {dropped => 1, completed => 0}},
        {event => 'irc.channel.topic', data => {channel => '#off', topic => ''}, expect => 'ignored'},
        {policy => '#SALON', mode => 'off'},
        {%$other_topic, expect => 'queued'},
    ],
    completed => 1,
    dropped => 1,
    replies => [['PRIVMSG', '#atelier', 'Sujet effacé. Texte attendu : Règles']],
};
write_fixture_1322($custom_fixture, [$saturated_batch]);
($tested, $test_report) = workshop_cli_1322(@batch_fixture);
ok($tested && $test_report =~ m{passed 1 offline API v3 command/event step},
    'one full-queue rejection is counted and a different channel enters the freed slot')
    or diag($test_report);
write_fixture_1322($custom_fixture, [{%$saturated_batch, dropped => 0}]);
($tested, $test_report) = workshop_cli_1322(@batch_fixture);
ok(!$tested && $test_report =~ /expected 0 queue drops, saw 1/,
    'an unexpected full-queue rejection fails the batch explicitly') or diag($test_report);
my @wrong_admission = @{ $saturated_batch->{event_batch} };
$wrong_admission[34] = {%{ $wrong_admission[34] }, expect => 'ignored'};
write_fixture_1322($custom_fixture, [{%$saturated_batch, event_batch => \@wrong_admission}]);
($tested, $test_report) = workshop_cli_1322(@batch_fixture);
ok(!$tested && $test_report =~ /Step 1\.35: event 'irc\.channel\.topic' expected 'ignored', saw 'dropped'/,
    'a matching batch total cannot hide the wrong admission for one event') or diag($test_report);
my @wrong_checkpoint = @{ $saturated_batch->{event_batch} };
$wrong_checkpoint[35] = {checkpoint => {dropped => 0}};
write_fixture_1322($custom_fixture, [{%$saturated_batch, event_batch => \@wrong_checkpoint}]);
($tested, $test_report) = workshop_cli_1322(@batch_fixture);
ok(!$tested && $test_report =~ /Step 1\.36: expected 0 queue drops, saw 1/,
    'a mismatched checkpoint fails at its own position with the batch total still correct')
    or diag($test_report);
write_fixture_1322($custom_fixture, [{
    event_batch => [{policy => '#salon'}, {%$stale_topic, mode => 'on'}],
    completed => 0, replies => [],
}]);
($tested, $test_report) = workshop_cli_1322(@batch_fixture);
ok(!$tested && $test_report =~ /Step 1\.2: unknown batch event field/,
    'a batch event cannot silently reconfigure its channel') or diag($test_report);
for my $invalid_drain ({drain => JSON::PP::false}, {drain => JSON::PP::true, data => {}}) {
    write_fixture_1322($custom_fixture, [{
        event_batch => [$invalid_drain], completed => 0, replies => [],
    }]);
    ($tested, $test_report) = workshop_cli_1322(@batch_fixture);
    ok(!$tested && $test_report =~ /Step 1\.1: drain must be JSON true and the only field/,
        'drain rejects false and extra fields') or diag($test_report);
}
for my $invalid (
    [{part => '&local'}, qr/Step 1\.1: part expects a public #channel/],
    [{disconnect => 'true'}, qr/Step 1\.1: disconnect must be JSON true/],
    [{part => '#salon', disconnect => JSON::PP::true}, qr/Step 1\.1: .*exactly one action/],
) {
    write_fixture_1322($custom_fixture, [{
        event_batch => [$invalid->[0]], completed => 0, replies => [],
    }]);
    ($tested, $test_report) = workshop_cli_1322(@batch_fixture);
    ok(!$tested && $test_report =~ $invalid->[1], 'batch rejects an invalid IRC membership action')
        or diag($test_report);
}
for my $invalid_start (
    [[{start_event => JSON::PP::true}], qr/Step 1\.1: start_event requires exactly one queued event/],
    [[{policy => '#salon'}, $stale_topic, {part => '#salon'}, {start_event => JSON::PP::true}],
        qr/Step 1\.4: queued event did not start an interpreter/],
) {
    write_fixture_1322($custom_fixture, [{
        event_batch => $invalid_start->[0], completed => 0, replies => [],
    }]);
    ($tested, $test_report) = workshop_cli_1322(@batch_fixture);
    ok(!$tested && $test_report =~ $invalid_start->[1],
        'start_event fails if there is no eligible handler to start') or diag($test_report);
}
write_fixture_1322($custom_fixture, [{
    event_batch => [
        {policy => '#workshop', config => {greeting => 'Salut'}},
        {command => 'last_workshop_join', expect => 'accepted'},
        {policy => '#atelier'},
        {event => 'irc.channel.join', data => {nick => 'Ada'}, expect => 'queued'},
        {event => 'irc.channel.join', data => {channel => '#atelier', nick => 'Bob'}},
        {policy => '#atelier', mode => 'off'},
        {drain => JSON::PP::true},
        {checkpoint => {
            completed => 2, replies => [['PRIVMSG', '#workshop', 'Aucune arrivée observée.']],
        }},
        {command => 'last_workshop_join', expect => 'accepted'},
    ],
    completed => 3,
    replies => [
        ['PRIVMSG', '#workshop', 'Aucune arrivée observée.'],
        ['PRIVMSG', '#workshop', 'Salut, Ada [on]'],
    ],
}, {
    command => 'last_workshop_join',
    replies => [['PRIVMSG', '#workshop', 'Salut, Ada [on]']],
}]);
($tested, $test_report) = workshop_cli_1322(@observer, '--fixture', $custom_fixture,
    '--grant', 'events.subscribe', '--grant', 'irc.reply');
ok($tested && $test_report =~ m{passed 2 offline API v3 command/event step},
    'a native Perl command sees the state before and after the drain in the same batch')
    or diag($test_report);
write_fixture_1322($custom_fixture, [{event => 'irc.channel.topic', replies => []}]);
($tested, $test_report) = workshop_cli_1322(
    '--test', 'topic-watch-python-v3', '--directory', $topic_examples,
    '--fixture', $custom_fixture, @event_reply_grants);
ok(!$tested && $test_report =~ /topic fixtures need data\.topic/,
    'workshop distinguishes a missing topic fixture field from an intentional clear')
    or diag($test_report);

my $kick_examples = 'plugins/examples-v3/kick-watch';
for my $language (qw(python tcl)) {
    ($tested, $test_report) = workshop_cli_1322(
        '--test', "kick-watch-$language-v3", '--directory', $kick_examples,
        '--fixture', "$kick_examples/workshop.test.json", @event_reply_grants);
    ok($tested && $test_report =~ m{passed 8 offline API v3 command/event step},
        "the published $language KICK example passes its shared fixture")
        or diag($test_report);
}
write_fixture_1322($custom_fixture, [{event => 'irc.channel.kick', replies => []}]);
($tested, $test_report) = workshop_cli_1322(
    '--test', 'kick-watch-python-v3', '--directory', $kick_examples,
    '--fixture', $custom_fixture, @event_reply_grants);
ok(!$tested && $test_report =~ /kick fixtures need data\.kicked/,
    'workshop reports a KICK fixture with no expelled nick')
    or diag($test_report);

my $links_examples = 'plugins/examples-v3/lienscanal';
for my $language (qw(perl python tcl)) {
    ($tested, $test_report) = workshop_cli_1322(
        '--test', "lienscanal-$language-v3", '--directory', $links_examples,
        '--fixture', "$links_examples/workshop.test.json",
        '--grant', 'irc.reply', '--grant', 'irc.notice');
    ok($tested && $test_report =~ /passed 11 offline API v3 command step/,
        "the published $language API v3 tutorial passes the shared fixture")
        or diag($test_report);
}

$manifest->{commands}{first_greeting}{handler} = 'command_missing';
open my $edited_manifest, '>:raw', "$out->{directory}/plugin.json" or die $!;
print {$edited_manifest} encode_json($manifest) or die $!;
close $edited_manifest or die $!;
($valid, $validation) = validate_workshop_1322('first-v3', '--directory', $tmp);
ok(!$valid, 'the validator reads the author-edited package instead of the witness');
like($validation, qr/command 'first_greeting' has no handler 'command_missing'/,
    'the report identifies the missing method');
done_testing;
