#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/..";
use Encode qw(decode FB_CROAK);
use File::Spec ();
use Getopt::Long qw(GetOptions);
use File::Temp qw(tempdir);
use JSON::PP ();
use Mediabot::Plugin::ManifestV3 ();
use Mediabot::Plugin::ScaffoldV3;
my $usage = <<'USAGE';
Usage:
  perl tools/plugin_v3_workshop.pl --check
  perl tools/plugin_v3_workshop.pl --start NAME [--language perl|python|tcl] [--command NAME] [--directory DIR]
  perl tools/plugin_v3_workshop.pl --ready NAME [--channel #test] [--directory DIR] [--grant CAPABILITY ...] [--fixture FILE]
  perl tools/plugin_v3_workshop.pl --pack NAME [--output FILE] [--directory DIR] [--grant CAPABILITY ...] [--include RELATIVE ...] [--fixture FILE]
  perl tools/plugin_v3_workshop.pl --unpack ZIP [--directory DIR] [--sha256 HEX]
  perl tools/plugin_v3_workshop.pl --check-bundle ZIP [--sha256 HEX] [--report FILE]
  perl tools/plugin_v3_workshop.pl --list-templates
  perl tools/plugin_v3_workshop.pl --create NAME [--language perl|python|tcl] [--command NAME] [--directory DIR] [--verify]
  perl tools/plugin_v3_workshop.pl --create NAME --template https [--language python|tcl] [--command NAME] [--directory DIR] [--verify]
  perl tools/plugin_v3_workshop.pl --create NAME --template icebreaker [--language perl|python|tcl] [--command NAME] [--directory DIR] [--verify]
  perl tools/plugin_v3_workshop.pl --create NAME --template join|part|topic|kick [--language python|tcl] [--directory DIR] [--verify]
  perl tools/plugin_v3_workshop.pl --inspect NAME [--directory DIR]
  perl tools/plugin_v3_workshop.pl --validate NAME [--grant CAPABILITY ...] [--directory DIR]
  perl tools/plugin_v3_workshop.pl --list-steps NAME [--fixture FILE] [--directory DIR]
  perl tools/plugin_v3_workshop.pl --test NAME [--fixture FILE] [--through N] [--report FILE] [--grant CAPABILITY ...] [--directory DIR]
  perl tools/plugin_v3_workshop.pl --try NAME --command NAME [--arg TEXT ...] [--grant CAPABILITY ...] [--directory DIR] [--record FILE]
  perl tools/plugin_v3_workshop.pl --try NAME --request FILE|- [--grant CAPABILITY ...] [--directory DIR] [--record FILE]
  perl tools/plugin_v3_workshop.pl --chat NAME [--grant CAPABILITY ...] [--directory DIR] [--record FILE]
  perl tools/plugin_v3_workshop.pl --create-script NAME [--language perl|python|tcl] [--command NAME] [--directory DIR]
  perl tools/plugin_v3_workshop.pl --test-script RELATIVE_PATH [--fixture FILE] [--directory DIR]

--validate mounts a trusted API v3 package in a disposable, disabled runtime.
--start creates a working starter, tests it and records your first offline chat.
--ready runs the package fixture and an optional extra fixture, then prints a development IRC plan.
--pack tests the selected files in a clean workspace and writes a shareable ZIP.
--unpack verifies the ZIP and imports its files for review into a private workspace by default.
--check-bundle verifies and executes the fixtures in a trusted ZIP in a temporary workspace.
--inspect reads the manifest without loading plugin code.
HTTPS and event templates create a default-off handler and fixture (Python by default).
--create with --verify also runs the generated fixture offline using the template's grants.
--test runs trusted local API v3 fixtures with commands, events, jobs, lifecycle and simulated restarts.
--list-steps reads the fixture and lists its numbered top-level steps without loading the plugin.
--through runs and checks steps 1 to N, including their setup and state changes.
--report saves the test outcome and attempted steps as JSON, including on failure.
--try rehearses one public command or one channel event and prints the captured replies.
--request takes a JSON command or event without assertions. Use - to read it from standard input.
--chat rehearses public commands in one offline session. Type :help in the session.
--record writes a new fixture from --try or --chat and refuses an existing destination.
--directory is the package root (plugins for API v3, plugins/scripts for API v2 scripts).
--test-script runs trusted local code against the fixture beside the script by default.
USAGE

my ($check, $name, $package, $command, $help) = (0);
my $list_templates = 0;
my $verify = 0;
my ($directory, $script_name, $test_script, $test_package, $inspect, $language, $fixture, $template);
my ($list_steps, $through, $report_file);
my ($try_package, $chat_package, $request, $record, @grants, @arguments);
my ($start_package, $ready_package, $channel);
my ($pack_package, $unpack_zip, $output, $sha256, @include);
my $check_zip;
GetOptions(
    'check'       => \$check,
    'list-templates' => \$list_templates,
    'start=s'     => \$start_package,
    'ready=s'     => \$ready_package,
    'pack=s'      => \$pack_package,
    'unpack=s'    => \$unpack_zip,
    'check-bundle=s' => \$check_zip,
    'output=s'    => \$output,
    'sha256=s'    => \$sha256,
    'include=s@'  => \@include,
    'channel=s'   => \$channel,
    'create=s'    => \$name,
    'verify'      => \$verify,
    'validate=s'  => \$package,
    'inspect=s'   => \$inspect,
    'test=s'      => \$test_package,
    'list-steps=s' => \$list_steps,
    'through=s'   => \$through,
    'report=s'    => \$report_file,
    'try=s'       => \$try_package,
    'chat=s'      => \$chat_package,
    'request=s'   => \$request,
    'record=s'    => \$record,
    'arg=s@'      => \@arguments,
    'create-script=s' => \$script_name,
    'test-script=s'   => \$test_script,
    'language=s'  => \$language,
    'template=s'  => \$template,
    'fixture=s'   => \$fixture,
    'command=s'   => \$command,
    'grant=s@'    => \@grants,
    'directory=s' => \$directory,
    'help'        => \$help,
) or die $usage;
if ($help) {
    print $usage;
    exit 0;
}
my $mode_count = $check + $list_templates + defined($name) + defined($package)
    + defined($script_name) + defined($test_script) + defined($test_package) + defined($inspect)
    + defined($try_package) + defined($chat_package) + defined($list_steps)
    + defined($start_package) + defined($ready_package) + defined($pack_package)
    + defined($unpack_zip) + defined($check_zip);
die $usage if @ARGV || $mode_count != 1
    || (defined($command) && !defined($name) && !defined($script_name)
        && !defined($try_package) && !defined($start_package))
    || (@grants && !defined($package) && !defined($test_package)
        && !defined($try_package) && !defined($chat_package)
        && !defined($ready_package) && !defined($pack_package))
    || (defined($language) && !defined($name) && !defined($script_name) && !defined($start_package))
    || (defined($channel) && !defined($ready_package))
    || ((defined($output) || @include) && !defined($pack_package))
    || (defined($sha256) && !defined($unpack_zip) && !defined($check_zip))
    || (defined($directory) && defined($check_zip))
    || (defined($template) && !defined($name))
    || ($verify && !defined($name))
    || ($list_templates && defined($directory))
    || (defined($fixture) && !defined($test_script) && !defined($test_package)
        && !defined($list_steps) && !defined($ready_package) && !defined($pack_package))
    || (defined($through) && !defined($test_package))
    || (defined($report_file) && !defined($test_package) && !defined($check_zip))
    || ((defined($request) || @arguments) && !defined($try_package))
    || (defined($record) && !defined($try_package) && !defined($chat_package))
    || (defined($try_package) && (defined($command) == defined($request)))
    || (defined($request) && @arguments);

if ($list_templates) {
    printf "%-11s %-19s %-17s %s\n", qw(Template Resource Languages Grants);
    for my $item (Mediabot::Plugin::ScaffoldV3::template_catalog()) {
        printf "%-11s %-19s %-17s %s\n", @{$item}{qw(name resource)},
            join('/', @{ $item->{languages} }), join(', ', @{ $item->{grants} });
    }
    exit 0;
}

if (defined($script_name) || defined($test_script)) {
    require Mediabot::Plugin::ScriptWorkshop;
    $directory //= 'plugins/scripts';
    if (defined $script_name) {
        my $path = Mediabot::Plugin::ScriptWorkshop::create(
            directory => $directory, name => $script_name, command => $command,
            language => $language);
        print "[OK] Created $path with its manifest and test fixture.\n";
    } else {
        my $steps = Mediabot::Plugin::ScriptWorkshop::test_script(
            directory => $directory, script => $test_script, fixture => $fixture);
        print "[OK] $test_script passed $steps offline test step(s).\n";
    }
    exit 0;
}

if (defined $start_package) {
    require Mediabot::Plugin::WorkshopGuide;
    Mediabot::Plugin::WorkshopGuide::start(name => $start_package, directory => $directory,
        language => $language, command => $command);
    exit 0;
}

if (defined $unpack_zip) {
    require Mediabot::Plugin::WorkshopBundle;
    require Mediabot::Plugin::WorkshopGuide;
    my $import = Mediabot::Plugin::WorkshopBundle::unpack(
        archive => $unpack_zip, directory => $directory, sha256 => $sha256);
    print "[OK] Bundle manifest and file checksums verified.\n";
    print "Imported $import->{name} into $import->{path} for review.\n";
    print "\nAfter reviewing the files, run the tests and print the development IRC plan:\n  ",
        Mediabot::Plugin::WorkshopGuide::ready_command(
            name => $import->{name}, directory => $import->{directory},
            grants => $import->{grants}, fixture => $import->{extra}), "\n";
    exit 0;
}

if (defined $check_zip) {
    require Mediabot::Plugin::WorkshopBundle;
    require Mediabot::Plugin::WorkshopFixture;
    my $details = { version => 1, kind => 'bundle', fixtures => [] };
    my $run = sub {
        return Mediabot::Plugin::WorkshopBundle::check(
            archive => $check_zip, sha256 => $sha256, report => $details);
    };
    defined($report_file) ? run_with_report($details, $report_file, $run) : $run->();
    print "[OK] Bundle $details->{package} verified (SHA-256 $details->{sha256}).\n";
    for my $fixture (@{ $details->{fixtures} }) {
        printf "[OK] %s passed %d offline steps.\n", $fixture->{name}, $fixture->{selected_steps};
    }
    exit 0;
}

$directory //= 'plugins';

if (defined $pack_package) {
    require Mediabot::Plugin::WorkshopBundle;
    my $bundle = Mediabot::Plugin::WorkshopBundle::pack(
        name => $pack_package, directory => $directory, grants => \@grants,
        output => $output, fixture => $fixture, include => \@include);
    print "[OK] Staged package passed $bundle->{steps} offline steps.\n";
    print "[OK] Staged extra fixture passed $bundle->{extra_steps} offline steps.\n"
        if $bundle->{extra_steps};
    print "[OK] Created $bundle->{path}\nSHA-256: $bundle->{sha256}\n";
    exit 0;
}

if (defined $ready_package) {
    require Mediabot::Plugin::WorkshopGuide;
    Mediabot::Plugin::WorkshopGuide::ready(name => $ready_package, directory => $directory,
        channel => $channel, grants => \@grants, fixture => $fixture);
    exit 0;
}

if (defined $name) {
    my $r = Mediabot::Plugin::ScaffoldV3::create(
        directory => $directory, name => $name, command => $command,
        language => $language, template => $template);
    my $resource = $r->{event} ? "event $r->{event}" : "command $r->{command}";
    print "[OK] Created default-off package $r->{name}; $resource. No bot was loaded or changed.\n";
    if ($verify) {
        require Mediabot::Plugin::WorkshopV3;
        my $report = Mediabot::Plugin::WorkshopV3::test_package(
            name => $r->{name}, directory => $directory, grants => $r->{grants});
        print_test_summary($r->{name}, $report);
    }
    exit 0;
}

if (defined $package) {
    validate_package($package, $directory, \@grants);
    exit 0;
}

if (defined $inspect) {
    inspect_package($inspect, $directory);
    exit 0;
}

if (defined $list_steps) {
    require Mediabot::Plugin::WorkshopV3;
    my $steps = Mediabot::Plugin::WorkshopV3::list_steps(
        name => $list_steps, directory => $directory, fixture => $fixture);
    printf "Workshop fixture for %s (%d steps)\n", $list_steps, scalar @$steps;
    my $json = JSON::PP->new->ascii->allow_nonref;
    for my $step (@$steps) {
        my @details;
        push @details, $json->encode($step->{resource}) if exists $step->{resource};
        push @details, "$step->{actions} action(s)" if exists $step->{actions};
        push @details, 'mode=' . $json->encode($step->{mode}) if exists $step->{mode};
        printf "  %2d  %s\n", $step->{number}, join(' ', $step->{kind}, @details);
    }
    exit 0;
}

if (defined $test_package) {
    require Mediabot::Plugin::WorkshopV3;
    my %test = (
        name => $test_package, directory => $directory, grants => \@grants,
        fixture => $fixture, through => $through);
    my $report = defined($report_file) ? test_with_report(\%test, $report_file)
        : Mediabot::Plugin::WorkshopV3::test_package(%test);
    print_test_summary($test_package, $report);
    exit 0;
}

sub print_test_summary {
    my ($name, $report) = @_;
    my $kind = 'command';
    $kind .= '/event' if $report->{event_steps};
    $kind .= '/job' if $report->{job_steps};
    $kind .= '/restart' if $report->{restart_steps};
    $kind .= '/lifecycle' if $report->{lifecycle_steps};
    my $range = exists($report->{fixture_steps})
        ? " (steps 1-$report->{steps} of $report->{fixture_steps})" : '';
    print "[OK] $name passed $report->{steps} offline API v3 $kind step(s)$range.\n";
}

sub test_with_report {
    my ($test, $path) = @_;
    my $details = { version => 1, package => $test->{name}, steps => [] };
    return run_with_report($details, $path, sub {
        return Mediabot::Plugin::WorkshopV3::test_package(%$test, report => $details);
    });
}

sub run_with_report {
    my ($details, $path, $run) = @_;
    die "--report needs a file path\n" unless length($path) && $path ne '-';
    {
        local $!;
        die "Workshop report '$path' already exists\n" if -e $path || -l $path;
    }

    my $summary = eval { $run->() };
    my ($test_error, $test_errno, $test_child_status) = ($@, 0 + $!, $?);
    $details->{status} = $summary ? 'passed' : 'failed';
    $details->{error} = "$test_error" unless $summary;

    my $saved = eval { Mediabot::Plugin::WorkshopFixture::record_report($path, $details); 1 };
    my $write_error = $@;
    if (!$summary) {
        # Perl uses errno and the last child status to choose die's exit code.
        $! = $test_errno;
        $? = $test_child_status;
        die $saved ? $test_error : "$test_error$write_error";
    }
    die $write_error unless $saved;
    return $summary;
}

if (defined $record) {
    die "--record needs a file path\n" unless length($record) && $record ne '-';
    die "Test fixture '$record' already exists\n" if -e $record || -l $record;
}

if (defined $chat_package) {
    require Mediabot::Plugin::WorkshopChat;
    Mediabot::Plugin::WorkshopChat::run(
        name => $chat_package, directory => $directory, grants => \@grants, record => $record);
    exit 0;
}

if (defined $try_package) {
    require Mediabot::Plugin::WorkshopV3;
    my $step = defined($request)
        ? Mediabot::Plugin::WorkshopFixture::read_request($request)
        : { command => $command, data => { args => [
            map { utf8::is_utf8($_) ? $_ : decode('UTF-8', $_, FB_CROAK | Encode::LEAVE_SRC) } @arguments
        ] } };
    my $result;
    {
        # A native plugin may print diagnostics directly while it runs.
        local *STDOUT;
        open STDOUT, '>&', \*STDERR or die "Cannot redirect plugin diagnostics: $!\n";
        my $try = exists($step->{event}) ? \&Mediabot::Plugin::WorkshopV3::try_event
            : \&Mediabot::Plugin::WorkshopV3::try_command;
        $result = $try->(name => $try_package, directory => $directory, grants => \@grants, step => $step);
    }
    Mediabot::Plugin::WorkshopFixture::record_step($record, $result->{step}) if defined $record;
    binmode STDOUT, ':raw' or die "Cannot set standard output to byte mode: $!\n";
    print JSON::PP->new->utf8->canonical->pretty->encode($result);
    exit 0;
}

sub inspect_package {
    my ($name, $directory) = @_;
    my ($path, $manifest) = Mediabot::Plugin::ManifestV3->load_package($directory, $name);
    my $runtime = $manifest->{runtime};
    my $fixture = File::Spec->catfile($path, 'workshop.test.json');
    my $entrypoint = eval { Mediabot::Plugin::ManifestV3->resolve_entrypoint($path, $manifest) };
    print "API v3 package $name $manifest->{version} (manifest only)\n";
    print "  Runtime: $runtime->{kind} ($runtime->{entrypoint})",
        ($entrypoint ? '' : ' [missing or unsafe file]'), "\n";
    print "  Default activation: $manifest->{activation}{default}\n";
    print "  Requested grants: ", (@{ $manifest->{capabilities} }
        ? join(', ', @{ $manifest->{capabilities} }) : 'none'), "\n";
    print "  Workshop fixture: ", (-f $fixture ? 'workshop.test.json' : 'none'), "\n";
    my $commands = $manifest->{commands};
    for my $command (sort keys %$commands) {
        my $spec = $commands->{$command};
        print "  Command $command ($spec->{source}, level $spec->{level}) -> $spec->{handler}\n";
        print "    Managed HTTPS input: data.http\n" if exists $spec->{http_get};
        print "    Aliases: ", join(', ', @{ $spec->{aliases} }), "\n" if @{ $spec->{aliases} || [] };
    }
    for my $event (@{ $manifest->{events} }) {
        print "  Event $event->{name} v$event->{version} -> $event->{handler}\n";
    }
    my $jobs = $manifest->{jobs} || {};
    for my $job (sort keys %$jobs) {
        print "  Job $job ($jobs->{$job}{interval_seconds}s) -> $jobs->{$job}{handler}\n";
    }
    my $config = $manifest->{config_schema} || {};
    for my $key (sort keys %$config) {
        print "  Config $key ($config->{$key}{type})\n";
    }
}

sub validate_package {
    my ($name, $directory, $grants) = @_;
    require Mediabot::Plugin::WorkshopV3;
    my ($bot, $manager) = Mediabot::Plugin::WorkshopV3::offline_runtime($directory);
    $manager->load_package_v3($name, grants => $grants);

    my $report = $manager->v3_diagnostic_report($name);
    my ($declared, $mounted) = @{$report->{runtime}}{qw(declared mounted)};
    die "Package was unexpectedly enabled\n" unless $report->{lifecycle} eq 'disabled';

    $manager->unregister_plugin($name) or die "Package could not be unloaded\n";
    die "Package left runtime registrations after unload\n"
        if $manager->count || $bot->{scheduler}->task_names || $bot->events->events
        || grep { ($_->{plugin} // '') eq $name } $bot->command_registry->list;

    print "[OK] $report->{plugin} $report->{version} loaded disabled and unloaded.\n";
    for my $kind (qw(commands events jobs)) {
        print "  $kind: $mounted->{$kind}/$declared->{$kind} mounted\n";
    }
    print "  grants: ", (@$grants ? join(', ', sort @$grants) : 'none'), "\n";
}

{
    package Workshop::Bot;
    sub command_registry {$_[0]{registry}}
    sub registry {$_[0]{registry}}
    package Workshop::Caller;
    sub nick {'Pablo'} sub channel {$_[0]{channel} // '#test'}
    sub command {'workshop_greet'} sub args {[]} sub is_private {0}
    sub reply {push @{$_[0]{replies}},$_[1];1}
    sub reply_private {die 'unexpected notice'}
}
require Mediabot::CommandRegistry;
require Mediabot::PluginManager;
my $tmp=tempdir('mediabot-workshop-XXXXXX',TMPDIR=>1,CLEANUP=>1);
Mediabot::Plugin::ScaffoldV3::create(directory=>$tmp,name=>'workshop-v3',command=>'workshop_greet');
my $bot=bless {registry=>Mediabot::CommandRegistry->new},'Workshop::Bot';
my $m=Mediabot::PluginManager->new(bot=>$bot,plugin_dir=>$tmp);
my $p=$m->load_package_v3('workshop-v3',grants=>['irc.reply']);
my $handler=$bot->{registry}->handler_for('workshop_greet','public');
my $c=bless {replies=>[]},'Workshop::Caller';
$handler->($c);die "Disabled output escaped\n" if @{$c->{replies}};
$m->enable('workshop-v3');$handler->($c);die "Unconfigured output escaped\n" if @{$c->{replies}};
$m->set_v3_channel_policy('workshop-v3','#test',mode=>'observe');
$handler->($c);die "Observe output escaped\n" if @{$c->{replies}};
$m->set_v3_channel_policy('workshop-v3','#test',mode=>'on');
$handler->($c);die "Configured greeting missing\n" unless @{$c->{replies}}==1 && $c->{replies}[0] eq 'Hello from this channel.';
$c->{channel}='#other';$handler->($c);die "Cross-channel output escaped\n" unless @{$c->{replies}}==1;
$c->{channel}='#test';$m->set_v3_channel_policy('workshop-v3','#test',mode=>'off');
$handler->($c);die "Off output escaped\n" unless @{$c->{replies}}==1;
$m->disable('workshop-v3');die "Stop missing\n" if $p->{object}{started};
$m->unregister_plugin('workshop-v3');$handler->($c);
die "Unload leaked ownership\n" if $m->count || $bot->{registry}->has_command('workshop_greet','public') || @{$c->{replies}}!=1;
print "[OK] Generated package: load disabled, explicit enable, observe/on/off, channel isolation, stop, unload and stale-handler refusal.\n";
print "[OK] Native API v3 runtime exercised offline; no database, IRC connection, live configuration or service touched.\n";
