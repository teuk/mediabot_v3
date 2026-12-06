package Mediabot::Plugin::WorkshopV3;

use strict;
use warnings;
use Encode qw(encode_utf8);
use File::Spec;
use JSON::PP ();
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::IRC::CaseMapping qw(fold_irc);
use Mediabot::IRC::Target qw(is_channel);
use Mediabot::Plugin::WorkshopFixture ();

# Stock USER_LEVEL rows from install/mediabot.sql, kept in this offline process.
my %role_level = (owner => 0, master => 1, administrator => 2, user => 3);
my $denied_metric = 'mediabot_plugin_command_denied_total';

sub offline_runtime {
    my ($directory) = @_;
    require Mediabot::Mediabot;
    require IO::Async::Loop;
    require Mediabot::Scheduler;

    my $bot = Mediabot->new({ conf => Mediabot::Plugin::WorkshopFixture::offline_config() });
    my $loop = IO::Async::Loop->new;
    $bot->setLoop($loop);
    $bot->{scheduler} = Mediabot::Scheduler->new(loop => $loop);
    my $manager = $bot->{plugin_manager}
        = Mediabot::PluginManager->new(bot => $bot, plugin_dir => $directory,
            v3_http_service => bless({}, 'Mediabot::Plugin::WorkshopV3::HTTP'));
    return ($bot, $manager, $loop);
}

sub _validate_package_options {
    my ($name, $grants) = @_;
    my %allowed_grants = map { $_ => 1 } qw(irc.reply irc.notice irc.channel_message events.subscribe scheduler.jobs storage.kv http.fetch);
    for my $grant (@$grants) {
        die "Unsupported fixture grant '$grant'\n"
            unless $allowed_grants{$grant};
    }
    die "Invalid package name\n" unless $name =~ /\A[a-z0-9][a-z0-9-]{0,47}\z/;
}

sub _read_package_fixture {
    my ($name, $directory, $fixture, $grants) = @_;
    _validate_package_options($name, $grants);
    $fixture //= File::Spec->catfile($directory, $name, 'workshop.test.json');
    die "Test fixture '$fixture' is not a file; select one with --fixture\n" unless -f $fixture;
    return Mediabot::Plugin::WorkshopFixture::read_steps(
        $fixture, max_bytes => Mediabot::Plugin::WorkshopFixture::MAX_V3_FIXTURE_BYTES,
        max_steps => Mediabot::Plugin::WorkshopFixture::MAX_V3_FIXTURE_STEPS);
}

sub _step_kind {
    my ($step, $number) = @_;
    my @kinds = ref($step) eq 'HASH'
        ? grep { exists $step->{$_} } qw(command event job restart lifecycle event_batch) : ();
    die "Step $number must declare one command, event, job, restart, lifecycle or event_batch and a replies array\n"
        unless @kinds == 1 && ref($step->{replies}) eq 'ARRAY';
    return $kinds[0];
}

sub list_steps {
    my (%args) = @_;
    my $steps = _read_package_fixture(@args{qw(name directory fixture)}, []);
    my @listed;
    for my $step (@$steps) {
        my $number = @listed + 1;
        my $kind = _step_kind($step, $number);
        my $resource = $step->{$kind};
        my $info = { number => $number, kind => $kind };
        $info->{resource} = $resource if defined($resource) && !ref($resource) && $kind ne 'restart';
        $info->{actions} = scalar @$resource if $kind eq 'event_batch' && ref($resource) eq 'ARRAY';
        $info->{mode} = $step->{mode} if defined($step->{mode}) && !ref($step->{mode});
        push @listed, $info;
    }
    return \@listed;
}

sub test_package {
    my (%args) = @_;
    my ($name, $directory, $grants, $report) = @args{qw(name directory grants report)};
    my $steps = _read_package_fixture($name, $directory, $args{fixture}, $grants);
    my $total = @$steps;
    $report->{total_steps} = $total if $report;
    my $limit = $args{through} // $total;
    die "--through must be a step number from 1 to $total\n"
        unless !ref($limit) && $limit =~ /\A[1-9][0-9]?\z/ && $limit <= $total;
    $report->{selected_steps} = 0 + $limit if $report;

    return _with_package($name, $directory, $grants, sub {
        my ($bot, $manager, $loop, $entry, $processes) = @_;
        my ($count, $events, $jobs, $restarts, $lifecycle) = (0, 0, 0, 0, 0);
        for my $step (@$steps) {
            last if $count == $limit;
            $count++;
            $bot->{workshop_replies} = [];
            delete $bot->{logger}{error};
            my $attempt;
            if ($report) {
                # The shared reply array remains available if an assertion dies.
                $attempt = { number => $count, status => 'failed', captured_replies => $bot->{workshop_replies} };
                push @{ $report->{steps} }, $attempt;
            }
            my $kind = _step_kind($step, $count);
            if ($attempt) {
                $attempt->{kind} = $kind;
                $attempt->{expected_replies} = $step->{replies};
            }
            my $storage;
            if (exists $step->{storage}) {
                die "Step $count: storage assertions require --grant storage.kv\n"
                    unless $entry->{metadata}{plugin_context}->has_capability('storage.kv');
                $step = { %$step };
                $storage = _storage_expectations(delete $step->{storage}, $count);
            }
            if ($kind eq 'restart') {
                $entry = _test_restart_step($manager, $name, $count, $step);
                $processes = $entry->{metadata}{external_script}
                    ? $manager->v3_runtime->script_processes : undef;
                $restarts++;
            } elsif ($kind eq 'lifecycle') {
                _test_lifecycle_step($manager, $entry, $count, $step);
                $lifecycle++;
            } elsif ($kind eq 'job') {
                _test_job_step($bot, $manager, $entry, $count, $step);
                $jobs++;
            } elsif ($kind eq 'event') {
                _test_event_step($bot, $manager, $loop, $processes, $entry, $count, $step);
                $events++;
            } elsif ($kind eq 'event_batch') {
                _test_event_batch($bot, $manager, $loop, $processes, $entry, $count, $step);
                $events++;
            } else {
                _test_command_step($bot, $manager, $loop, $processes, $name, $count, $step);
            }
            Mediabot::Plugin::WorkshopFixture::assert_replies(
                $count, $step->{replies}, $bot->{workshop_replies});
            _assert_storage($manager, $name, $count, $storage) if $storage;
            $attempt->{status} = 'passed' if $attempt;
        }
        return {
            steps => $count, event_steps => $events, job_steps => $jobs,
            restart_steps => $restarts, lifecycle_steps => $lifecycle,
            ($count < $total ? (fixture_steps => $total) : ()),
        };
    });
}

sub try_command {
    my (%args) = @_;
    my ($name, $directory, $grants, $step) = @args{qw(name directory grants step)};
    _validate_package_options($name, $grants);
    my %fields = map { $_ => 1 } qw(command mode config data caller http_response);
    die "Command request must declare command and may include mode, config, data, caller or http_response\n"
        unless ref($step) eq 'HASH' && defined($step->{command}) && !ref($step->{command})
            && length($step->{command}) && !grep { !$fields{$_} } keys %$step;

    return _with_package($name, $directory, $grants, sub {
        my ($bot, $manager, $loop, undef, $processes) = @_;
        return _capture_command($bot, $manager, $loop, $processes, $name, 1, $step);
    });
}

sub command_session {
    my (%args) = @_;
    my ($name, $directory, $grants, $run) = @args{qw(name directory grants run)};
    _validate_package_options($name, $grants);
    return _with_package($name, $directory, $grants, sub {
        my ($bot, $manager, $loop, $entry, $processes) = @_;
        my @commands = sort map { $_->{name}, @{ $_->{aliases} } }
            grep { ($_->{plugin} // '') eq $name } $bot->command_registry->list('public');
        die "No public commands mounted for '$name' in the workshop\n" unless @commands;
        my $number = 0;
        my $capture = sub {
            return _capture_command($bot, $manager, $loop, $processes, $name, ++$number, $_[0]);
        };
        return $run->($capture, \@commands, $entry->{metadata}{config_schema});
    });
}

sub _capture_command {
    my ($bot, $manager, $loop, $processes, $name, $number, $step) = @_;
    $bot->{workshop_replies} = [];
    delete $bot->{logger}{error};
    my $result = _test_command_step($bot, $manager, $loop, $processes, $name, $number, $step, 1);
    $result->{step} = { %$step, replies => $bot->{workshop_replies} };
    $result->{step}{expect} = 'denied' if $result->{outcome} eq 'denied';
    # A regular fixture requires a supplied HTTP response to be consumed.
    delete $result->{step}{http_response} unless $result->{http_requests};
    return $result;
}

sub try_event {
    my (%args) = @_;
    my ($name, $directory, $grants, $step) = @args{qw(name directory grants step)};
    _validate_package_options($name, $grants);
    my %fields = map { $_ => 1 } qw(event version mode config data);
    die "Event request must declare event and may include version, mode, config or data\n"
        unless ref($step) eq 'HASH' && defined($step->{event}) && !ref($step->{event})
            && length($step->{event}) && !grep { !$fields{$_} } keys %$step;

    return _with_package($name, $directory, $grants, sub {
        my ($bot, $manager, $loop, $entry, $processes) = @_;
        $bot->{workshop_replies} = [];
        my $http = $manager->v3_http_service;
        local $http->{calls} = 0;
        my $outcome = _test_event_step($bot, $manager, $loop, $processes, $entry, 1, $step);
        return {
            outcome => $outcome, http_requests => $http->{calls},
            step => { %$step, replies => $bot->{workshop_replies} },
        };
    });
}

sub _with_package {
    my ($name, $directory, $grants, $run) = @_;
    my ($bot, $manager, $loop) = offline_runtime($directory);
    require Mediabot::Metrics;
    bless $bot, 'Mediabot::Plugin::WorkshopV3::Bot';
    $bot->{logger} = bless {}, 'Mediabot::Plugin::WorkshopV3::Log';
    $bot->{metrics} = Mediabot::Metrics->new(enabled => 1);
    $bot->{_user_level_cache} = { %role_level };
    if (grep { $_ eq 'scheduler.jobs' } @$grants) {
        # Job timers live on a loop the workshop never drives. Command children
        # and deferred events keep using the normal offline bot loop.
        $bot->{scheduler} = Mediabot::Plugin::WorkshopV3::JobScheduler->new(
            loop => IO::Async::Loop->really_new, logger => $bot->{logger});
    }
    my $entry = $manager->load_package_v3($name, grants => $grants);
    my $result;
    my $ok = eval {
        my $processes = $entry->{metadata}{external_script}
            ? $manager->v3_runtime->script_processes : undef;
        $manager->enable($name) or die "Could not enable '$name' in the workshop\n";
        $result = $run->($bot, $manager, $loop, $entry, $processes);
        1;
    };
    my $error = $@;
    my $unloaded = eval { $manager->unregister_plugin($name) };
    my $unload_error = $@;
    my $stopped = eval { $manager->shutdown_v3_scripts };
    die $error unless $ok;
    die($unload_error || "Could not unload '$name' in the workshop\n") unless $unloaded;
    die($@ || "Workshop script cleanup incomplete\n") unless $stopped;
    return $result;
}

sub _test_lifecycle_step {
    my ($manager, $entry, $number, $step) = @_;
    die "Step $number: unknown lifecycle step field\n"
        if grep { $_ ne 'lifecycle' && $_ ne 'replies' } keys %$step;
    my $action = $step->{lifecycle};
    die "Step $number: lifecycle must be enable or disable\n"
        unless defined($action) && !ref($action) && $action =~ /\A(?:enable|disable)\z/;

    my $name = $entry->{name};
    my $changed = eval { $manager->$action($name) };
    my $error = $@;
    die "Step $number: cannot $action '$name': " . ($error || "operation refused\n")
        unless $changed;
    die "Step $number: $action did not leave '$name' loaded in the expected state\n"
        unless ($manager->plugin($name) // 0) == $entry
            && $manager->is_enabled($name) == ($action eq 'enable' ? 1 : 0);
    return;
}

sub _test_restart_step {
    my ($manager, $name, $number, $step) = @_;
    die "Step $number: unknown restart step field\n"
        if grep { $_ ne 'restart' && $_ ne 'replies' } keys %$step;
    die "Step $number: restart must be JSON true\n"
        unless JSON::PP::is_bool($step->{restart}) && $step->{restart};

    my $before = $manager->v3_runtime_state_snapshot;
    my ($saved, $error) = $manager->store_v3_runtime_state;
    die "Step $number: cannot save runtime state: $error\n" unless $saved;

    # Save before stopping so the persisted enabled flag is kept. Disable
    # explicitly so a failing stop hook is surfaced by the workshop.
    my $removed = eval {
        $manager->disable($name) && $manager->unregister_plugin($name);
    };
    my $detail = $@;
    die "Step $number: cannot stop or unload '$name': " . ($detail || "operation refused\n")
        unless $removed;

    my $report = $manager->restore_v3_runtime_state;
    if (@{ $report->{errors} }) {
        my $error = $report->{errors}[0]{error};
        die "Step $number: cannot restore '$name': $error\n";
    }
    my $entry = $manager->plugin($name);
    die "Step $number: restore did not load '$name'\n"
        unless $entry && @{ $report->{loaded} } == 1 && $report->{loaded}[0]{package} eq $name;
    Mediabot::Plugin::WorkshopFixture::assert_json(
        $number, 'restored runtime state', $before, $manager->v3_runtime_state_snapshot);
    return $entry;
}

sub _storage_expectations {
    my ($storage, $number) = @_;
    die "Step $number: storage must contain global or channel snapshots\n"
        unless ref($storage) eq 'HASH' && keys(%$storage)
            && !grep { $_ ne 'global' && $_ ne 'channels' } keys %$storage;
    my @checks;
    push @checks, [undef, $storage->{global}] if exists $storage->{global};
    if (exists $storage->{channels}) {
        my $channels = $storage->{channels};
        die "Step $number: storage channels must be a non-empty object\n"
            unless ref($channels) eq 'HASH' && keys %$channels;
        for my $channel (sort keys %$channels) {
            die "Step $number: invalid storage channel '$channel'\n" unless is_channel($channel);
            push @checks, [$channel, $channels->{$channel}];
        }
    }
    for my $check (@checks) {
        my ($channel, $snapshot) = @$check;
        my $label = defined($channel) ? "channel storage '$channel'" : 'global storage';
        die "Step $number: $label expects a revision and a values object\n"
            unless ref($snapshot) eq 'HASH' && keys(%$snapshot) == 2
                && defined($snapshot->{revision}) && !ref($snapshot->{revision})
                && "$snapshot->{revision}" =~ /\A(?:0|[1-9][0-9]{0,14})\z/
                && ref($snapshot->{values}) eq 'HASH'
                && !grep { !defined($_) || ref($_) } values %{ $snapshot->{values} };
    }
    return \@checks;
}

sub _assert_storage {
    my ($manager, $name, $number, $checks) = @_;
    for my $check (@$checks) {
        my ($channel, $expected) = @$check;
        my $label = defined($channel) ? "channel storage '$channel'" : 'global storage';
        my $actual = eval {
            my $repository = defined($channel)
                ? $manager->_v3_channel_repository($name, { channel => $channel })
                : $manager->_v3_repository_for($name);
            $repository->snapshot;
        };
        die "Step $number: cannot read $label: $@" unless $actual;
        Mediabot::Plugin::WorkshopFixture::assert_json($number, $label, $expected, $actual);
    }
    return;
}

sub _command_input {
    my ($bot, $name, $number, $step) = @_;
    my $command = $step->{command};
    die "Step $number: command must be a scalar\n" unless defined($command) && !ref($command);
    my $registration = $bot->command_registry->command_for($command, 'public');
    die "Step $number: command is not registered by '$name'\n"
        unless $registration && ($registration->{plugin} // '') eq $name;
    die "Step $number: unsupported access level '$registration->{level}'\n"
        unless $registration->{level} eq '0' || exists $role_level{lc $registration->{level}};

    my $data = exists($step->{data}) ? $step->{data} : {};
    my %input_fields = map { $_ => 1 } qw(channel nick args);
    die "Step $number: data must contain only channel, nick or args\n"
        unless ref($data) eq 'HASH' && !grep { !$input_fields{$_} } keys %$data;
    my %input = (channel => '#workshop', nick => 'Pablo', args => [], %$data);
    my ($channel, $nick, $arguments) = @input{qw(channel nick args)};
    die "Step $number: expected a channel, a nick and an array of scalar arguments\n"
        unless defined($channel) && !ref($channel) && is_channel($channel)
            && defined($nick) && !ref($nick) && $nick =~ /\A[^\s\x00,:]+\z/
            && ref($arguments) eq 'ARRAY' && !grep { !defined($_) || ref($_) } @$arguments;
    return ($registration, \%input);
}

sub _workshop_command_context {
    my ($bot, $number, $step, $input) = @_;
    my ($channel, $nick) = @$input{qw(channel nick)};
    my $message = exists($step->{caller})
        ? _caller_message($bot, $step->{caller}, $number, $nick, $channel) : undef;
    return Mediabot::Context->new(
        %$input, bot => $bot, command => $step->{command}, message => $message);
}

sub _test_command_step {
    my ($bot, $manager, $loop, $processes, $name, $number, $step, $capture) = @_;
    my %fields = map { $_ => 1 } qw(command mode config data caller expect replies failure http_response);
    die "Step $number: unknown field\n" if grep { !$fields{$_} } keys %$step;
    my ($registration, $input) = _command_input($bot, $name, $number, $step);
    my $channel = $input->{channel};
    my $mode = _step_mode($step, $number);
    my $default_expect = $mode eq 'off' ? 'off' : 'ran';
    $default_expect = 'disabled' unless $manager->is_enabled($name);
    my $expect = exists($step->{expect}) ? $step->{expect} : $default_expect;
    my @valid_expectations = ($default_expect);
    push @valid_expectations, 'denied' if $default_expect eq 'ran';
    die "Step $number: expect must be " . join(' or ', @valid_expectations) . "\n"
        unless defined($expect) && !ref($expect) && grep { $_ eq $expect } @valid_expectations;
    my $failure = _expected_failure($step, $number, $channel);
    die "Step $number: failure requires an active command expected to run\n"
        if $failure && $expect ne 'ran';

    local $bot->{_user_cache} = {};
    local $bot->{_user_cache_ts} = {};
    my $ctx = _workshop_command_context($bot, $number, $step, $input);
    _configure_policy($manager, $name, $channel, $mode, $step);
    _mark_script_channel_joined($bot, $processes, $channel);
    my $before = $manager->v3_failure_report($name);
    my $labels = { plugin => $name, command => $registration->{name} };
    my $before_denied = $bot->{metrics}->get($denied_metric, $labels) // 0;
    my $http = $manager->v3_http_service;
    local $http->{calls} = 0;
    local $http->{response} = exists($step->{http_response})
        ? _fixture_http_response($step->{http_response}, $number) : undef;
    $registration->{handler}->($ctx);
    die "Step $number: HTTP fixture was not used exactly once\n"
        if $http->{response} && $http->{calls} != 1 && (!$capture || $http->{calls});
    die "Step $number: expected '$expect' but a script started\n"
        if !$capture && $expect ne 'ran' && $processes && $processes->pending_count;
    _wait_pending($loop, $processes, $number, 'interpreter') if $processes;
    my $ran = _completed_count($bot, $manager, $name, $number, $before,
        kind => 'command', resource => $registration->{name}, failure => $failure);
    my $denied = ($bot->{metrics}->get($denied_metric, $labels) // 0) - $before_denied;
    if ($capture) {
        my $outcome = $mode eq 'off' && !$ran && !$denied ? 'off'
            : $mode ne 'off' && $ran == 1 && !$denied ? 'ran'
            : $mode ne 'off' && !$ran && $denied == 1 ? 'denied' : undef;
        die "Step $number: unexpected command outcome in '$mode', saw $ran execution(s) and $denied access denial(s)\n"
            unless defined $outcome;
        return { outcome => $outcome, http_requests => $http->{calls} };
    }
    die "Step $number: expected '$expect' in '$mode', saw $ran execution(s) and $denied access denial(s)\n"
        unless $ran == ($expect eq 'ran' && !$failure ? 1 : 0)
            && $denied == ($expect eq 'denied' ? 1 : 0);
    return;
}

sub _fixture_http_response {
    my ($response, $number) = @_;
    die "Step $number: http_response needs a 200-599 status and a body of at most 2048 bytes\n"
        unless ref($response) eq 'HASH' && keys(%$response) == 2
            && defined($response->{status}) && !ref($response->{status})
            && $response->{status} =~ /\A[2-5][0-9]{2}\z/
            && defined($response->{body}) && !ref($response->{body})
            && length(encode_utf8($response->{body})) <= 2048;
    return $response;
}

sub _test_batch_command {
    my ($bot, $manager, $processes, $name, $label, $action, $busy_metric) = @_;
    die "Step $label: unknown batch command field\n"
        if grep { $_ ne 'command' && $_ ne 'data' && $_ ne 'caller' && $_ ne 'expect' } keys %$action;
    my @outcomes = qw(accepted denied package_busy);
    my $expect = $action->{expect};
    die "Step $label: command expect must be accepted, denied or package_busy\n"
        if exists($action->{expect})
            && !(defined($expect) && !ref($expect) && grep { $_ eq $expect } @outcomes);

    my ($registration, $input) = _command_input($bot, $name, $label, $action);
    local $bot->{_user_cache} = {};
    local $bot->{_user_cache_ts} = {};
    my $ctx = _workshop_command_context($bot, $label, $action, $input);
    _mark_script_channel_joined($bot, $processes, $input->{channel});
    if (!defined($expect)) {
        $registration->{handler}->($ctx);
        return;
    }

    my $metrics = $bot->{metrics};
    my $denied_labels = { plugin => $name, command => $registration->{name} };
    my $sample = sub {
        return {
            # Native handlers finish inline. A script holds its slot until the loop runs.
            accepted => $processes ? $processes->pending_count
                : $manager->v3_failure_report($name)->{total_successes},
            denied => $metrics->get($denied_metric, $denied_labels) // 0,
            package_busy => $metrics->get(@$busy_metric) // 0,
        };
    };
    my $before = $sample->();
    $registration->{handler}->($ctx);
    my $after = $sample->();
    my @seen = grep { $after->{$_} > $before->{$_} } @outcomes;
    return if @seen == 1 && $seen[0] eq $expect;

    my $seen = @seen ? join(', ', @seen) : 'no tracked outcome';
    die "Step $label: command '$action->{command}' expected '$expect', saw '$seen'\n";
}

sub _event_input {
    my ($entry, $processes, $number, $step) = @_;
    my $name = $entry->{name};
    my $event = $step->{event};
    my $version = exists($step->{version}) ? $step->{version} : 1;
    die "Step $number: expected an event name and an integer version\n"
        unless defined($event) && !ref($event) && defined($version) && !ref($version)
            && "$version" =~ /\A[1-9][0-9]*\z/;
    die "Step $number: event '$event' version $version is not declared by '$name'\n"
        unless grep { $_->{name} eq $event && $_->{version} eq $version } @{ $entry->{manifest}{events} };
    require Mediabot::Plugin::EventCatalogV3;
    my $catalog = 'Mediabot::Plugin::EventCatalogV3';
    my $schema = $catalog->schema($event, $version);
    die "Step $number: event fixtures require a channel-scoped event\n"
        unless $schema && exists $schema->{fields}{channel};
    my $data = exists($step->{data}) ? $step->{data} : {};
    die "Step $number: event data must be an object\n" unless ref($data) eq 'HASH';
    my %raw = (channel => '#workshop', nick => 'Pablo', %$data);
    for my $field (sort keys %raw) {
        my $rule = $schema->{fields}{$field}
            or die "Step $number: unknown event data field '$field'\n";
        if ($rule->[0] eq 'bool' && JSON::PP::is_bool($raw{$field})) {
            $raw{$field} = $raw{$field} ? 1 : 0;
        }
    }
    my $channel = $raw{channel};
    die "Step $number: expected an event channel and a nick\n"
        unless defined($channel) && !ref($channel) && is_channel($channel)
            && defined($raw{nick}) && !ref($raw{nick}) && $raw{nick} =~ /\A[^\s\x00,:]+\z/;
    my $normalized = $catalog->normalize_data($event, $version, \%raw);
    for my $field (sort keys %raw) {
        die "Step $number: invalid event data field '$field'\n"
            unless exists $normalized->{$field};
    }
    die "Step $number: event channel exceeds the catalogue limit\n"
        unless $normalized->{channel} eq $channel;
    die "Step $number: topic fixtures need data.topic (use an empty string to clear it)\n"
        if $processes && $event eq 'irc.channel.topic' && !exists $normalized->{topic};
    die "Step $number: kick fixtures need data.kicked\n"
        if $processes && $event eq 'irc.channel.kick' && !exists $normalized->{kicked};
    return ($schema, \%raw, $normalized);
}

sub _publish_event {
    my ($bot, $number, $event, $schema, $raw) = @_;
    my $report;
    if ($event eq 'irc.channel.word') {
        $report = $bot->observe_public_word(undef, $raw->{channel}, $raw->{nick}, $raw->{word}, 0);
    } elsif ($schema->{bus_event} =~ /\Achannel_(join|part|topic|kick)_observed\z/) {
        my $type = $1;
        $report = $bot->observe_channel_event($type, %$raw);
    } else {
        $report = $bot->emit_event_report($schema->{bus_event}, $raw);
    }
    die "Step $number: event '$event' did not reach its bus listener\n"
        unless $report && $report->{ran} == 1;
    if (@{ $report->{errors} }) {
        die "Step $number failed: $report->{errors}[0]{error}\n";
    }
    return;
}

sub _test_event_step {
    my ($bot, $manager, $loop, $processes, $entry, $number, $step) = @_;
    my %fields = map { $_ => 1 } qw(event version mode config data replies failure);
    die "Step $number: unknown event step field\n" if grep { !$fields{$_} } keys %$step;
    my $queue = $entry->{event_queue}
        or die "Step $number: event fixture requires --grant events.subscribe\n";
    my ($schema, $raw, $normalized) = _event_input($entry, $processes, $number, $step);
    my $name = $entry->{name};
    my $event = $step->{event};
    my $channel = $raw->{channel};

    my $mode = _step_mode($step, $number);
    _configure_policy($manager, $name, $channel, $mode, $step);
    _mark_script_channel_joined($bot, $processes, $channel);
    my $before = $manager->v3_failure_report($name);
    my $gate = $manager->is_enabled($name) ? $mode : 'disabled';
    $gate = 'self-event' if $processes && $normalized->{is_self}
        && ($event eq 'irc.channel.part' || $event eq 'irc.channel.kick');
    my $expected = $gate eq 'on' || $gate eq 'observe' ? 1 : 0;
    my $failure = _expected_failure($step, $number, $channel);
    die "Step $number: failure requires an active event handler\n" if $failure && !$expected;
    _publish_event($bot, $number, $event, $schema, $raw);
    die "Step $number: event '$event' entered the queue in '$gate'\n"
        if !$expected && $queue->pending_count;
    _wait_pending($loop, $queue, $number, 'event queue');
    _wait_pending($loop, $processes, $number, 'interpreter') if $processes;
    my $ran = _completed_count($bot, $manager, $name, $number, $before,
        kind => 'event', resource => $event, failure => $failure);
    $expected-- if $failure;
    die "Step $number: expected $expected execution(s) for event '$event' in '$gate', saw $ran\n"
        unless $ran == $expected;
    return $ran ? 'ran' : $gate;
}

sub _test_batch_event {
    my ($bot, $entry, $processes, $queue, $label, $action) = @_;
    die "Step $label: unknown batch event field\n"
        if grep { $_ ne 'event' && $_ ne 'version' && $_ ne 'data' && $_ ne 'expect' } keys %$action;
    my $expect = $action->{expect};
    die "Step $label: event expect must be queued, dropped or ignored\n"
        if exists($action->{expect})
            && !(defined($expect) && !ref($expect) && $expect =~ /\A(?:queued|dropped|ignored)\z/);

    my ($schema, $raw) = _event_input($entry, $processes, $label, $action);
    _mark_script_channel_joined($bot, $processes, $raw->{channel});
    my $pending = $queue->pending_count;
    my $dropped = $queue->dropped_count;
    _publish_event($bot, $label, $action->{event}, $schema, $raw);
    return unless defined $expect;

    # Publication is synchronous. The loop drains only after the action.
    my @outcomes;
    push @outcomes, 'queued' if $queue->pending_count > $pending;
    push @outcomes, 'dropped' if $queue->dropped_count > $dropped;
    my $seen = @outcomes ? join(', ', @outcomes) : 'ignored';
    die "Step $label: event '$action->{event}' expected '$expect', saw '$seen'\n"
        unless $seen eq $expect;
    return;
}

sub _batch_count_expectations {
    my ($source, $label, %expected) = @_;
    for my $field (qw(completed dropped package_busy)) {
        next unless exists($source->{$field}) || exists($expected{$field});
        $expected{$field} = $source->{$field} if exists $source->{$field};
        my $count = $expected{$field};
        die "Step $label: $field must be an integer from 0 to 64\n"
            unless defined($count) && !ref($count) && "$count" =~ /\A(?:0|[1-9][0-9]?)\z/ && $count <= 64;
    }
    return \%expected;
}

sub _test_event_batch {
    my ($bot, $manager, $loop, $processes, $entry, $number, $step) = @_;
    my %fields = map { $_ => 1 } qw(event_batch completed dropped package_busy replies);
    die "Step $number: unknown event batch field\n" if grep { !$fields{$_} } keys %$step;
    my $actions = $step->{event_batch};
    die "Step $number: event_batch must be an array of 1 to 64 actions\n"
        unless ref($actions) eq 'ARRAY' && @$actions && @$actions <= 64;

    my $expected = _batch_count_expectations($step, $number,
        completed => undef, dropped => 0, package_busy => 0);

    my $queue = $entry->{event_queue}
        or die "Step $number: event fixture requires --grant events.subscribe\n";
    my $name = $entry->{name};
    my $before = $manager->v3_failure_report($name);
    my $dropped = $queue->dropped_count;
    my @busy = ('mediabot_plugin_v3_script_admission_refused_total',
        { plugin => $name, reason => 'package_busy' });
    my $busy = $bot->{metrics}->get(@busy) // 0;
    my $check_counts = sub {
        my ($label, $wanted) = @_;
        my $completed = _completed_count($bot, $manager, $name, $label, $before, kind => 'batch');
        for my $check (
            ['completed', 'completed handlers', $completed],
            ['dropped', 'queue drops', $queue->dropped_count - $dropped],
            ['package_busy', 'package_busy refusals', ($bot->{metrics}->get(@busy) // 0) - $busy],
        ) {
            my ($field, $description, $got) = @$check;
            next unless exists $wanted->{$field};
            my $want = $wanted->{$field};
            die "Step $label: expected $want $description, saw $got\n" unless $want == $got;
        }
    };
    my $index = 0;
    # Drive the loop only at explicit start and drain actions and at batch end.
    for my $action (@$actions) {
        my $label = "$number." . ++$index;
        my @kinds = ref($action) eq 'HASH'
            ? grep { exists $action->{$_} } qw(event command policy part disconnect start_event drain checkpoint) : ();
        die "Step $label: expected exactly one action in the batch\n"
            unless @kinds == 1;
        my ($kind) = @kinds;
        if ($kind eq 'command') {
            _test_batch_command($bot, $manager, $processes, $name, $label, $action, \@busy);
            next;
        }
        if ($kind eq 'start_event') {
            _start_batch_event($loop, $queue, $processes, $label, $action);
            next;
        }
        if ($kind eq 'drain') {
            die "Step $label: drain must be JSON true and the only field\n"
                unless keys(%$action) == 1 && JSON::PP::is_bool($action->{drain}) && $action->{drain};
            _drain_event_batch($loop, $queue, $processes, $label);
            next;
        }
        if ($kind eq 'checkpoint') {
            my $checkpoint = $action->{checkpoint};
            die "Step $label: checkpoint must be a non-empty object and the only field\n"
                unless keys(%$action) == 1 && ref($checkpoint) eq 'HASH' && keys %$checkpoint;
            die "Step $label: unknown checkpoint field\n"
                if grep { $_ ne 'completed' && $_ ne 'dropped' && $_ ne 'package_busy' && $_ ne 'replies' }
                    keys %$checkpoint;
            die "Step $label: checkpoint replies must be an array\n"
                if exists($checkpoint->{replies}) && ref($checkpoint->{replies}) ne 'ARRAY';
            $check_counts->($label, _batch_count_expectations($checkpoint, $label));
            Mediabot::Plugin::WorkshopFixture::assert_replies(
                $label, $checkpoint->{replies}, $bot->{workshop_replies}) if exists $checkpoint->{replies};
            next;
        }
        if ($kind eq 'part' || $kind eq 'disconnect') {
            _change_batch_membership($bot, $processes, $label, $kind, $action);
            next;
        }
        if ($kind eq 'policy') {
            die "Step $label: unknown batch policy field\n"
                if grep { $_ ne 'policy' && $_ ne 'mode' && $_ ne 'config' } keys %$action;
            my $channel = $action->{policy};
            die "Step $label: expected a policy channel\n"
                unless defined($channel) && !ref($channel) && is_channel($channel);
            my $mode = _step_mode($action, $label);
            eval {
                $manager->set_v3_channel_policy($name, $channel, mode => $mode,
                    (exists($action->{config}) ? (config => $action->{config}) : ()));
                1;
            } or die "Step $label: $@";
            next;
        }

        _test_batch_event($bot, $entry, $processes, $queue, $label, $action);
    }
    _drain_event_batch($loop, $queue, $processes, $number);
    $check_counts->($number, $expected);
    return;
}

sub _drain_event_batch {
    my ($loop, $queue, $processes, $label) = @_;
    _wait_pending($loop, $queue, $label, 'event queue');
    _wait_pending($loop, $processes, $label, 'interpreter') if $processes;
    return;
}

sub _start_batch_event {
    my ($loop, $queue, $processes, $label, $action) = @_;
    die "Step $label: start_event requires a Python or Tcl package\n" unless $processes;
    die "Step $label: start_event must be JSON true and the only field\n"
        unless keys(%$action) == 1 && JSON::PP::is_bool($action->{start_event}) && $action->{start_event};
    die "Step $label: start_event requires an idle interpreter\n" if $processes->pending_count;
    die "Step $label: start_event requires exactly one queued event\n" unless $queue->pending_count == 1;

    # The deferred queue runs after I/O. Stop after dispatch, before the next
    # I/O turn can collect the child's output.
    _wait_pending($loop, $queue, $label, 'event queue');
    die "Step $label: queued event did not start an interpreter\n" unless $processes->pending_count == 1;
    return;
}

sub _change_batch_membership {
    my ($bot, $processes, $label, $kind, $action) = @_;
    die "Step $label: $kind requires a Python or Tcl package\n" unless $processes;
    die "Step $label: unexpected field in $kind action\n" unless keys(%$action) == 1;

    my $runtime = $bot->{wit_runtime_state};
    if ($kind eq 'disconnect') {
        die "Step $label: disconnect must be JSON true\n"
            unless JSON::PP::is_bool($action->{disconnect}) && $action->{disconnect};
        $runtime->mark_disconnected;
        return;
    }

    my $channel = $action->{part};
    die "Step $label: part expects a public #channel\n"
        unless defined($channel) && !ref($channel) && $channel =~ /\A#[^\s,:\x00-\x1f\x7f]{1,127}\z/;
    $runtime->mark_left($channel);
    return;
}

sub _step_mode {
    my ($step, $number) = @_;
    my $mode = exists($step->{mode}) ? $step->{mode} : 'on';
    die "Step $number: mode must be on, observe or off\n"
        unless defined($mode) && !ref($mode) && $mode =~ /\A(?:on|observe|off)\z/;
    return $mode;
}

sub _test_job_step {
    my ($bot, $manager, $entry, $number, $step) = @_;
    my %fields = map { $_ => 1 } qw(job channels replies failure);
    die "Step $number: unknown job step field\n" if grep { !$fields{$_} } keys %$step;
    my $job = $step->{job};
    my $name = $entry->{name};
    my $jobs = $entry->{manifest}{jobs} // {};
    die "Step $number: job must be declared by '$name'\n"
        unless defined($job) && !ref($job) && exists($jobs->{$job});
    my ($mounted) = grep { $_->{name} eq $job } @{ $entry->{mounted_jobs} };
    die "Step $number: job fixture requires --grant scheduler.jobs\n" unless $mounted;
    my $channels = $step->{channels};
    die "Step $number: job channels must be an object\n" unless ref($channels) eq 'HASH';
    my $failure = _expected_failure($step, $number, undef);

    $manager->reset_v3_channel_policy($name, $_->{channel}) for $manager->v3_channel_policies($name);
    my $expected = 0;
    for my $channel (sort keys %$channels) {
        my $policy = $channels->{$channel};
        die "Step $number: expected a policy with mode or config for '$channel'\n"
            unless is_channel($channel) && ref($policy) eq 'HASH'
                && !grep { $_ ne 'mode' && $_ ne 'config' } keys %$policy;
        my $mode = _step_mode($policy, $number);
        $manager->set_v3_channel_policy($name, $channel, mode => $mode,
            (exists($policy->{config}) ? (config => $policy->{config}) : ()));
        $expected++ if $mode ne 'off';
    }
    my @configured = $manager->v3_channel_policies($name);
    die "Step $number: duplicate IRC channel in job policies\n" if @configured != keys %$channels;
    my $enabled = $manager->is_enabled($name);
    die "Step $number: failure requires an active job channel\n"
        if $failure && (!$enabled || $manager->v3_channel_policy($name, $failure->{channel})->{mode} eq 'off');

    my $scheduler = $bot->{scheduler};
    my $before = $manager->v3_failure_report($name);
    my $task = $mounted->{task};
    my $previous = $scheduler->task_info($task);
    die "Step $number: job '$job' has no matching scheduler registration\n"
        unless $previous && $previous->{task_id} == $mounted->{task_id};
    my $ticked = $scheduler->tick_workshop_job($task, $mounted->{task_id});
    die "Step $number: enabled job '$job' has no active scheduler registration\n"
        if $enabled && !$ticked;
    die "Step $number: disabled job '$job' is still active\n"
        if !$enabled && ($previous->{started} || $ticked);
    $expected = 0 unless $enabled;
    my $current = $scheduler->task_info($task);
    die "Step $number: unexpected scheduler tick count for job '$job'\n"
        unless $current && $current->{task_id} == $previous->{task_id}
            && $current->{ticks} == $previous->{ticks} + $enabled;
    if ($current->{callback_exceptions} != $previous->{callback_exceptions}) {
        my $detail = $bot->{logger}{error} // 'scheduler callback failed';
        die "Step $number failed: $detail\n";
    }
    my $ran = _completed_count($bot, $manager, $name, $number, $before,
        kind => 'job', resource => $job, failure => $failure);
    $expected-- if $failure;
    die "Step $number: expected $expected execution(s) for job '$job', saw $ran\n"
        unless $ran == $expected;
    return;
}

sub _configure_policy {
    my ($manager, $name, $channel, $mode, $step) = @_;
    $manager->reset_v3_channel_policy($name, $channel);
    $manager->set_v3_channel_policy($name, $channel, mode => $mode,
        (exists($step->{config}) ? (config => $step->{config}) : ()));
    return;
}

sub _mark_script_channel_joined {
    my ($bot, $processes, $channel) = @_;
    return unless $processes && $channel =~ /^#/;
    # Provide the membership that guards script output on a live channel.
    $bot->{wit_runtime_state}->mark_connected;
    $bot->{wit_runtime_state}->mark_joined($channel);
    return;
}

sub _wait_pending {
    my ($loop, $pending, $number, $resource) = @_;
    return unless $pending->pending_count;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
    while ($pending->pending_count) {
        die "Step $number: $resource did not finish\n" if clock_gettime(CLOCK_MONOTONIC) >= $deadline;
        $loop->loop_once(0.1);
    }
    return;
}

sub _expected_failure {
    my ($step, $number, $channel) = @_;
    return unless exists $step->{failure};
    my $failure = $step->{failure};
    my $job = !defined($channel);
    my $description = $job ? 'contains and a job channel' : 'only contains';
    die "Step $number: failure must specify $description with a non-empty error fragment\n"
        unless ref($failure) eq 'HASH' && keys(%$failure) == ($job ? 2 : 1)
            && defined($failure->{contains}) && !ref($failure->{contains})
            && $failure->{contains} =~ /\S/ && $failure->{contains} !~ /[\0\r\n]/
            && length($failure->{contains}) <= 240
            && (!$job || (defined($failure->{channel}) && !ref($failure->{channel})
                && is_channel($failure->{channel})));
    return { contains => $failure->{contains}, channel => $job ? $failure->{channel} : $channel };
}

sub _completed_count {
    my ($bot, $manager, $name, $number, $before, %run) = @_;
    my $after = $manager->v3_failure_report($name);
    my $failures = $after->{total_failures} - $before->{total_failures};
    my $detail = $bot->{logger}{error} // "API v3 $run{kind} failed";
    if (my $expected = $run{failure}) {
        die "Step $number: expected one $run{kind} failure, saw $failures\n"
            unless $failures == 1;
        my $record = $after->{recent}[-1];
        die "Step $number: failure did not match $run{kind} '$run{resource}' in '$expected->{channel}'\n"
            unless $record && $record->{kind} eq $run{kind}
                && $record->{resource} eq $run{resource}
                && fold_irc($record->{channel}) eq fold_irc($expected->{channel});
        die "Step $number: expected failure containing '$expected->{contains}', got: $detail\n"
            if index($bot->{logger}{error} // '', $expected->{contains}) < 0;
    } elsif ($failures) {
        die "Step $number failed: $detail\n";
    }
    return $after->{total_successes} - $before->{total_successes};
}

sub _caller_message {
    my ($bot, $caller, $number, $nick, $channel) = @_;
    die "Step $number: caller must have a stock role and a JSON authenticated boolean\n"
        unless ref($caller) eq 'HASH' && keys(%$caller) == 2
            && defined($caller->{role}) && !ref($caller->{role})
            && exists $role_level{lc $caller->{role}}
            && JSON::PP::is_bool($caller->{authenticated});
    die "Step $number: caller nick must not contain ! or @\n" if $nick =~ /[!@]/;

    require Protocol::IRC::Message;
    my $prefix = "$nick!offline\@workshop.invalid";
    my $role = lc $caller->{role};
    my $level = $role_level{$role};
    my $user = Mediabot::User->new({
        id_user => 1, nickname => $nick, id_user_level => $level + 1,
        auth => $caller->{authenticated} ? 1 : 0,
    });
    $user->{level} = $level;
    $user->{level_desc} = ucfirst $role;
    # Seed the regular hostmask cache so authorization and the v3 principal
    # both resolve the same synthetic user via the normal helper.
    $bot->{_user_cache}{$prefix} = $user;
    $bot->{_user_cache_ts}{$prefix} = time;
    return Protocol::IRC::Message->new_from_line(":$prefix PRIVMSG $channel :workshop");
}

package Mediabot::Plugin::WorkshopV3::Bot;

our @ISA = ('Mediabot');
sub botPrivmsg { push @{ $_[0]{workshop_replies} }, ['PRIVMSG', $_[1], $_[2]]; return 1 }
sub botNotice { push @{ $_[0]{workshop_replies} }, ['NOTICE', $_[1], $_[2]]; return 1 }
sub plugin_channel_message { shift->botPrivmsg(@_) }
sub getUserChannelLevel { return 0 } # No per-channel privileges in the offline fixture.

package Mediabot::Plugin::WorkshopV3::Log;

sub log { $_[0]{error} = $_[2] if $_[1] == 1; return 1 }

package Mediabot::Plugin::WorkshopV3::HTTP;

sub fetch {
    my ($self, $plugin, $request, $callback) = @_;
    require Mediabot::Plugin::HTTPResponseV3;
    $self->{calls}++;
    my $fixture = $self->{response} || {status => 0, body => ''};
    $callback->(Mediabot::Plugin::HTTPResponseV3->new(
        %$fixture, ok => $fixture->{status} >= 200 && $fixture->{status} < 300));
    return {accepted => 1};
}

sub cancel_plugin { 0 }

package Mediabot::Plugin::WorkshopV3::JobScheduler;

our @ISA = ('Mediabot::Scheduler');

sub tick_workshop_job {
    my ($self, $name, $id) = @_;
    my $task = $self->{_tasks}{$name};
    return 0 unless $task && $task->{task_id} == $id && $task->{started}
        && $task->{mode} eq 'periodic' && $task->{timer}->is_running;
    # Invoke the native tick event so the Scheduler and PluginManager
    # both apply their normal ownership, accounting and dispatch checks.
    $task->{timer}->invoke_event('on_tick');
    return 1;
}

1;
