# MB750 — PluginManager exposes read-only operational truth for API v3.

use strict;
use warnings;
use utf8;
use File::Temp qw(tempdir);

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..";
}

{
    package T1092::Logger;
    sub new { bless {}, shift }
    sub log { 1 }
}

{
    package T1092::Bot;
    sub new {
        require Mediabot::CommandRegistry;
        return bless {
            registry => Mediabot::CommandRegistry->new,
            logger => T1092::Logger->new,
        }, shift;
    }
    sub command_registry { $_[0]{registry} }
    sub registry { $_[0]{registry} }
}

{
    package T1092::Stream;
    sub write { $_[0]{output} .= $_[1] }
}

return sub {
    my ($assert) = @_;
    require Mediabot::PluginManager;

    my $bot = T1092::Bot->new;
    my $manager = Mediabot::PluginManager->new(
        bot => $bot, plugin_dir => 'plugins');
    $manager->load_package_v3('hello-v3', grants => ['irc.reply']);
    $manager->set_v3_channel_policy('hello-v3', '#i/o',
        mode => 'observe', config => {
            greeting => 'Lumos', enthusiasm => 1, mention_nick => 0,
        });
    $manager->enable('hello-v3');

    my $permissions = $manager->v3_permissions_report('hello-v3');
    $assert->is(join(',', @{ $permissions->{effective} }), 'irc.reply',
        'manager reports the effective runtime intersection');
    $assert->is(join(',', @{ $permissions->{missing} }),
        'events.subscribe,scheduler.jobs',
        'manager names every requested but ungranted capability');

    my $report = $manager->v3_diagnostic_report('hello-v3');
    $assert->is($report->{status}, 'limited',
        'doctor reports an enabled partial-grant package as limited');
    $assert->is($report->{policies}{observe}, 1,
        'doctor sees the configured observe channel');
    $assert->is($report->{runtime}{mounted}{commands}, 1,
        'doctor counts the mounted command');
    $assert->is($report->{runtime}{mounted}{events}, 0,
        'ungranted event subscription is not mounted');
    $assert->is($report->{runtime}{mounted}{jobs}, 0,
        'ungranted scheduler job is not mounted');
    $assert->is($report->{failures}{total}, 0,
        'doctor starts with an empty instance-scoped failure summary');
    $assert->is($report->{execution}{status}, 'untested',
        'mounting a package does not imply a successful execution');
    $assert->is($report->{quarantine}{total}, 0,
        'doctor starts with no manually quarantined resource');
    $assert->is($report->{quarantine}{max_entries}, 64,
        'doctor publishes the fixed quarantine bound');

    my $failures = $manager->v3_failure_report('hello-v3');
    $assert->is($failures->{max_recent}, 16,
        'manager publishes the fixed recent-history bound');
    $assert->is($failures->{total_failures}, 0,
        'manager failure view is initially empty');

    my $quarantine = $manager->v3_quarantine_report('hello-v3');
    $assert->is($quarantine->{total}, 0,
        'manager quarantine view is initially empty');
    $manager->set_v3_quarantine(
        'hello-v3', 'command', 'v3hello', '#i/o');
    $report = $manager->v3_diagnostic_report('hello-v3');
    $assert->is($report->{status}, 'limited',
        'doctor keeps a partially granted quarantined package limited');
    $assert->is($report->{reason}, 'missing_capabilities',
        'missing capabilities keep precedence over quarantine');
    $manager->reset_v3_quarantine(
        'hello-v3', 'command', 'v3hello', '#i/o');

    my $why = $manager->v3_channel_explanation(
        'hello-v3', '#I/O');
    $assert->is($why->{decision}, 'shadow',
        'manager explains current observe execution');
    $assert->is($why->{configured}, 1,
        'manager explanation follows policy casemapping');
    $assert->is($why->{output_allowed}, 0,
        'manager explanation reflects late output suppression');

    $why = $manager->v3_channel_explanation('hello-v3', '#elsewhere');
    $assert->is($why->{reason}, 'channel_off',
        'manager explains an unconfigured channel as default-off');

    my $ok = eval { $manager->v3_channel_explanation('hello-v3', 'bad'); 1 };
    $assert->like($@ // '', qr/invalid diagnostic channel/,
        'invalid diagnostic channel fails closed');
    $ok = eval { $manager->v3_diagnostic_report('missing'); 1 };
    $assert->like($@ // '', qr/not registered/,
        'unknown plugin diagnosis is explicit');

    require Mediabot::Partyline::PluginAdmin;
    require Mediabot::Version::Local;
    my $directory = tempdir(CLEANUP => 1);
    my $version_file = "$directory/VERSION";
    open my $version, '>', $version_file or die $!;
    print {$version} "3.8dev-20261206_091517\n";
    close $version or die $!;
    my $boot = '3.8dev-20261203_201834';
    my $read_partyline = sub {
        my ($command) = @_;
        my $stream = bless { output => '' }, 'T1092::Stream';
        Mediabot::Partyline::PluginAdmin::run($stream, $command,
            manager => $manager,
            version_status => sub {
                Mediabot::Version::Local::runtime_status($boot, $version_file);
            });
        return $stream->{output};
    };

    $manager->load_package_v3('lune-tcl-v3', grants => [qw(irc.reply irc.notice)]);
    $manager->set_v3_channel_policy('lune-tcl-v3', '#radiocapsule', mode => 'on');
    $manager->enable('lune-tcl-v3');
    $manager->_record_v3_failure('lune-tcl-v3', kind => 'command',
        resource => 'lune', channel => '#radiocapsule',
        error => "private token and script path", reason => 'dispatcher_mismatch');
    my $doctor = $read_partyline->('doctor lune-tcl-v3');
    $assert->like($doctor, qr/configuration=ready.*\n  execution: failing successes=0 last_failure=dispatcher_mismatch/,
        'doctor distinguishes ready configuration from the observed lunar failure');
    $assert->like($doctor,
        qr/core: boot=3\.8dev-20261203_201834 disk=3\.8dev-20261206_091517 status=restart_required/,
        'doctor calls for a restart when the boot and installed releases differ');
    my $history = $read_partyline->('failures lune-tcl-v3');
    $assert->like($history, qr/command lune channel=#radiocapsule .* reason=dispatcher_mismatch streak=1/,
        'failure history names a fixed reason for the affected command and channel');
    $assert->unlike($doctor . $history, qr/private token|script path/,
        'Partyline never displays the raw exception');
    $manager->_record_v3_success('lune-tcl-v3', kind => 'command',
        resource => 'lune', channel => '#radiocapsule');
    $boot = '3.8dev-20261206_091517';
    $doctor = $read_partyline->('doctor lune-tcl-v3');
    $assert->like($doctor, qr/execution: succeeded successes=1.*\n  core: .*status=same_version/,
        'successful execution clears the streak and a matching release clears the restart hint');
    open $version, '>', $version_file or die $!;
    print {$version} "malformed private VERSION\n";
    close $version or die $!;
    $doctor = $read_partyline->('doctor lune-tcl-v3');
    $assert->like($doctor, qr/core: .* disk=- status=unknown/,
        'an invalid installed version cannot create a restart hint');
    $assert->unlike($doctor, qr/malformed private/,
        'doctor never prints arbitrary VERSION file contents');
};
