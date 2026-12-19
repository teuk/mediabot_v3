package Mediabot::PluginManager;

use strict;
use warnings;
use Mediabot::Plugin::RuntimeStateFile ();
use File::Spec;
use Hash::Util::FieldHash qw(fieldhash);
use JSON::PP ();
use Mediabot::IRC::CaseMapping qw(fold_irc);
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

our $V3_RUNTIME_STATE_SCHEMA       = 1;
our $V3_RUNTIME_STATE_MAX_BYTES    = 1_048_576;
our $V3_RUNTIME_STATE_MAX_PACKAGES = 64;

# mb593-B1: evenements routables vers les scripts sidecar — la liste blanche
# exacte de ce que le bot emet aujourd'hui (public_command_observed au
# dispatch public, channel_<type>_observed via observe_channel_event pour
# join/part/topic/kick). Etendre cette table quand le bot emettra plus.
our %ROUTABLE_SCRIPT_EVENTS = map { $_ => 1 } qw(
    public_command_observed
    channel_join_observed
    channel_part_observed
    channel_topic_observed
    channel_kick_observed
    channel_nick_observed
    channel_quit_observed
    plugin_cron_observed
);

use utf8;

use Scalar::Util qw(refaddr blessed reftype);

# ---------------------------------------------------------------------------
# Mediabot::PluginManager
# ---------------------------------------------------------------------------
# Active manager for trusted in-process Perl plugins and declarative external
# script plugins.
#
# It owns registration, replacement, unregister cleanup and configuration-driven
# loading behind Mediabot's explicit plugins.AUTOLOAD boot gate. External
# Perl/Python/Tcl scripts stay out of process: ScriptDryRun and plugin-v2 sidecars
# delegate execution to ScriptRunner across the mediabot-script-v1 boundary.
# ---------------------------------------------------------------------------

sub new {
    my ($class, %args) = @_;

    my $invocation_authority = bless {},
        'Mediabot::Plugin::InvocationAuthorityV3';
    # One observed key/id per live invocation. Weak keys never retain commands.
    fieldhash my %factoid_reads;
    return bless {
        bot        => $args{bot},
        plugin_dir => $args{plugin_dir},
        plugins    => {}, # canonical name -> entry
        order      => [],
        v3_http_service => $args{v3_http_service},
        v3_dictionary_service => $args{v3_dictionary_service},
        v3_repositories => {},
        v3_quote_service => $args{v3_quote_service},
        v3_quote_write_service => $args{v3_quote_write_service},
        v3_factoid_service => $args{v3_factoid_service},
        v3_factoid_write_service => $args{v3_factoid_write_service},
        v3_factoid_reads => \%factoid_reads,
        v3_channel_activity_service => $args{v3_channel_activity_service},
        v3_invocation_authority => $invocation_authority,
        v3_failure_ledgers => {},
        v3_quarantines => {},
    }, $class;
}

sub bot {
    my ($self) = @_;
    return $self->{bot};
}

sub plugin_dir {
    my ($self) = @_;
    return $self->{plugin_dir};
}

# MB742: API v3 packages are deliberately outside the historical AUTOLOAD
# path. Discovery is read-only and loading is an explicit operator action.
sub v3_runtime {
    my ($self) = @_;
    return $self->{v3_runtime} if $self->{v3_runtime};

    require Mediabot::Plugin::RuntimeV3;
    $self->{v3_runtime} = Mediabot::Plugin::RuntimeV3->new(
        manager    => $self,
        plugin_dir => ($self->{plugin_dir} // 'plugins'),
    );
    return $self->{v3_runtime};
}

sub shutdown_v3_scripts {
    my ($self) = @_;
    $self->_cancel_sidecar($_) for keys %{$self->{sidecars} || {}};
    return !$self->{v3_runtime} || $self->{v3_runtime}->shutdown_scripts;
}

# MB746: one core-owned outbound HTTP boundary is shared by every API v3
# package. Plugins never receive a socket, HTTP client, resolver or event loop.
sub v3_http_service {
    my ($self) = @_;
    return $self->{v3_http_service} if $self->{v3_http_service};
    my $bot = $self->{bot};
    my $loop = $bot && eval { $bot->can('getLoop') }
        ? eval { $bot->getLoop } : eval { $bot->{loop} };
    require Mediabot::Plugin::HTTPServiceV3;
    $self->{v3_http_service} = Mediabot::Plugin::HTTPServiceV3->new(
        loop => $loop,
        on_metric => sub { _pm_metric($bot, $_[0], $_[1]) },
        on_log => sub {
            my ($level, $message) = @_;
            eval { $bot->{logger}->log($level, $message) };
        },
    );
    return $self->{v3_http_service};
}

sub _cancel_v3_http {
    my ($self, $name) = @_;
    return 0 unless $self->{v3_http_service};
    return eval { $self->{v3_http_service}->cancel_plugin($name) } || 0;
}

# MB751: runtime failures are remembered only for the lifetime of one loaded
# API v3 instance. The ledger is bounded and returns detached summaries; its
# own observability must never become a new failure mode for plugin dispatch.
sub _v3_failure_ledger {
    my ($self, $name) = @_;
    return $self->{v3_failure_ledgers}{$name}
        if $self->{v3_failure_ledgers}{$name};
    require Mediabot::Plugin::FailureLedgerV3;
    return $self->{v3_failure_ledgers}{$name} =
        Mediabot::Plugin::FailureLedgerV3->new(
            max_recent => 16, max_resources => 128);
}

sub _record_v3_failure {
    my ($self, $name, %args) = @_;
    return eval {
        $self->_v3_failure_ledger($name)->record_failure(%args);
        1;
    } ? 1 : 0;
}

sub _record_v3_success {
    my ($self, $name, %args) = @_;
    return eval {
        $self->_v3_failure_ledger($name)->record_success(%args);
        1;
    } ? 1 : 0;
}

# MB752: quarantine is a separate, operator-controlled state. It is bounded,
# instance-local and never inferred from failure counts. Runtime checks are
# best-effort and fail open so the safety control cannot break core dispatch.
sub _v3_quarantine_ledger {
    my ($self, $name) = @_;
    return $self->{v3_quarantines}{$name}
        if $self->{v3_quarantines}{$name};
    require Mediabot::Plugin::QuarantineV3;
    return $self->{v3_quarantines}{$name} =
        Mediabot::Plugin::QuarantineV3->new(max_entries => 64);
}

sub _v3_declares_resource {
    my ($entry, $kind, $resource) = @_;
    my $manifest = ref($entry->{manifest}) eq 'HASH'
        ? $entry->{manifest} : {};
    return exists($manifest->{commands}{$resource}) ? 1 : 0
        if $kind eq 'command' && ref($manifest->{commands}) eq 'HASH';
    if ($kind eq 'event' && ref($manifest->{events}) eq 'ARRAY') {
        return scalar grep {
            ref($_) eq 'HASH' && ($_->{name} // '') eq $resource
        } @{ $manifest->{events} };
    }
    return exists($manifest->{jobs}{$resource}) ? 1 : 0
        if $kind eq 'job' && ref($manifest->{jobs}) eq 'HASH';
    if ($kind eq 'http_callback' && $resource eq 'callback'
        && ref($manifest->{capabilities}) eq 'ARRAY') {
        return scalar grep { defined($_) && $_ eq 'http.fetch' }
            @{ $manifest->{capabilities} };
    }
    return 0;
}

sub _v3_validate_quarantine_target {
    my ($self, $name, $kind, $resource, $channel) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    die "PluginManager: invalid quarantine kind\n"
        unless defined($kind) && !ref($kind)
            && $kind =~ /\A(?:command|event|http_callback|job)\z/;
    die "PluginManager: invalid quarantine resource\n"
        unless defined($resource) && !ref($resource)
            && length($resource) >= 1 && length($resource) <= 128
            && $resource =~ /\A[a-zA-Z0-9][a-zA-Z0-9_.:-]*\z/;
    die "PluginManager: invalid quarantine channel\n"
        unless defined($channel) && !ref($channel)
            && length($channel) >= 2 && length($channel) <= 128
            && $channel =~ /\A[#&+!][^\x00\x07\r\n ,:]+\z/;
    die "PluginManager: API v3 resource '$kind:$resource' is not declared by '$entry->{name}'\n"
        unless _v3_declares_resource($entry, $kind, $resource);
    return $entry;
}

sub set_v3_quarantine {
    my ($self, $name, $kind, $resource, $channel) = @_;
    my $entry = $self->_v3_validate_quarantine_target(
        $name, $kind, $resource, $channel);
    my $result = $self->_v3_quarantine_ledger($entry->{name})->quarantine(
        kind => $kind, resource => $resource, channel => $channel);
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_quarantine_total', {
        plugin => $entry->{name}, kind => $kind, action => 'set',
    }) if $result->{created};
    return $result;
}

sub reset_v3_quarantine {
    my ($self, $name, $kind, $resource, $channel) = @_;
    my $entry = $self->_v3_validate_quarantine_target(
        $name, $kind, $resource, $channel);
    my $removed = $self->_v3_quarantine_ledger($entry->{name})->release(
        kind => $kind, resource => $resource, channel => $channel);
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_quarantine_total', {
        plugin => $entry->{name}, kind => $kind, action => 'release',
    }) if $removed;
    return $removed;
}

sub v3_quarantine_report {
    my ($self, $name) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    my $report = $self->_v3_quarantine_ledger($entry->{name})->report;
    return { plugin => "$entry->{name}", %$report };
}

sub _v3_resource_quarantined {
    my ($self, $name, %args) = @_;
    return eval {
        $self->_v3_quarantine_ledger($name)->is_quarantined(%args);
    } ? 1 : 0;
}

sub _v3_quarantine_blocked {
    my ($self, $name, $kind) = @_;
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_quarantine_total', {
        plugin => $name, kind => $kind, action => 'blocked',
    });
    return;
}

sub _v3_invocation_policy {
    my ($self, $entry, $invocation) = @_;
    return { channel => '', mode => 'off', config => {} }
        unless $entry && ref($invocation) && eval { $invocation->can('channel') };
    return $self->_v3_policy_for_entry($entry, scalar($invocation->channel));
}

sub _v3_http_fetch {
    my ($self, $name, $invocation, $request, $callback) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    die "PluginManager: API v3 HTTP callback must be CODE\n"
        unless ref($callback) eq 'CODE';
    return { accepted => 0, error => 'disabled' }
        unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    return { accepted => 0, error => 'channel_off' }
        if $policy->{mode} eq 'off';
    if ($self->_v3_resource_quarantined($name,
            kind => 'http_callback', resource => 'callback',
            channel => $policy->{channel})) {
        $self->_v3_quarantine_blocked($name, 'http_callback');
        return { accepted => 0, error => 'quarantined' };
    }
    my $entry_id = refaddr($entry);
    return $self->v3_http_service->fetch($name, $request, sub {
        my ($response) = @_;
        my $current = $self->plugin($name) or return;
        return unless refaddr($current) == $entry_id && $current->{enabled};
        my $current_policy = $self->_v3_invocation_policy(
            $current, $invocation);
        return if $current_policy->{mode} eq 'off';
        if ($self->_v3_resource_quarantined($name,
                kind => 'http_callback', resource => 'callback',
                channel => $current_policy->{channel})) {
            $self->_v3_quarantine_blocked($name, 'http_callback');
            return;
        }
        my $ok = eval { $callback->($response); 1 };
        unless ($ok) {
            my $error = _plugin_error_text($@, 'API v3 HTTP callback failed');
            $self->_record_v3_failure($name,
                kind => 'http_callback', resource => 'callback',
                channel => $current_policy->{channel}, error => $error);
            _pm_metric($self->{bot}, 'mediabot_plugin_v3_failure_total',
                { plugin => $name, kind => 'http_callback' });
            eval { $self->{bot}{logger}->log(1,
                "plugin '$name' API v3 HTTP callback failed: $error") };
        }
        else {
            $self->_record_v3_success($name,
                kind => 'http_callback', resource => 'callback',
                channel => $current_policy->{channel});
        }
    });
}

# MB959: dictionaries run on a fresh child-owned MariaDB connection.
sub v3_dictionary_service {
    my ($self) = @_;
    return $self->{v3_dictionary_service} if $self->{v3_dictionary_service};
    my $bot = $self->{bot};
    my $loop = $bot && eval { $bot->can('getLoop') }
        ? eval { $bot->getLoop } : eval { $bot->{loop} };
    require Mediabot::Plugin::DictionaryServiceV3;
    require Mediabot::Plugin::DictionaryV3;
    return $self->{v3_dictionary_service} = Mediabot::Plugin::DictionaryServiceV3->new(
        loop => $loop,
        settings_provider => sub { Mediabot::Plugin::DictionaryV3->settings($bot->{conf}) },
    );
}

sub _cancel_v3_dictionary {
    my ($self, $name) = @_;
    return unless $self->{v3_dictionary_service};
    eval { $self->{v3_dictionary_service}->cancel_plugin($name) };
    return;
}

sub _v3_policy_epoch {
    my ($entry, $channel) = @_;
    return $entry->{metadata}{channel_policy_epoch}{fold_irc($channel)}
        //= ++$entry->{metadata}{channel_policy_serial};
}

sub _v3_policy_epoch_current {
    my ($entry, $channel, $epoch) = @_;
    return defined($epoch)
        && ($entry->{metadata}{channel_policy_epoch}{fold_irc($channel)} // 0) == $epoch;
}

sub _v3_notify_policy_change {
    my ($self, $entry, $channel) = @_;
    my $policy = $self->_v3_policy_object($entry)->observation_for($channel);
    my $key = fold_irc($policy->{channel});
    if ($policy->{configured}) {
        $entry->{metadata}{channel_policy_epoch}{$key} = ++$entry->{metadata}{channel_policy_serial};
    }
    else { delete $entry->{metadata}{channel_policy_epoch}{$key} }
    if ($entry->{metadata}{external_script} && $entry->{event_queue}) {
        $entry->{event_queue}->discard_channel($policy->{channel});
    }
    eval { $self->{v3_dictionary_service}->cancel_scope($entry->{name}, $channel) }
        if $self->{v3_dictionary_service};
    my $object = $entry->{object};
    if (ref($object) && eval { $object->can('policy_changed') }) {
        my $ok = eval {
            $object->policy_changed(context => $entry->{metadata}{plugin_context},
                channel => $channel, mode => $policy->{mode});
            1;
        };
        eval { $self->{bot}{logger}->log(1, "plugin policy change hook failed") } unless $ok;
    }
    return;
}

sub _v3_dictionary_cancel {
    my ($self, $name, $invocation) = @_;
    my $entry = $self->plugin($name) or return 0;
    return 0 unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    return 0 if $policy->{mode} ne 'on';
    return 1 unless $self->{v3_dictionary_service};
    return $self->{v3_dictionary_service}->cancel_scope($name, $policy->{channel});
}

sub _v3_dictionary_solve {
    my ($self, $name, $invocation, $letters, $callback) = @_;
    my $entry = $self->plugin($name) or die "PluginManager: plugin is not registered\n";
    return { accepted => 0, error => 'disabled' } unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    return { accepted => 0, error => 'channel_off' } if $policy->{mode} eq 'off';
    my $epoch = _v3_policy_epoch($entry, $policy->{channel});
    # Word events share InvocationV3 with commands. Its command accessor also
    # holds event names; preserve that origin for quarantine and diagnostics.
    my $kind = $invocation->can('command')
        ? ($invocation->source eq 'event' ? 'event' : 'command') : 'job';
    my $resource = $kind eq 'job' ? $invocation->name : $invocation->command;
    return { accepted => 0, error => 'quarantined' }
        if $self->_v3_resource_quarantined($name, kind => $kind,
            resource => $resource, channel => $policy->{channel});
    return $self->v3_dictionary_service->solve($name, $policy->{channel}, $letters, sub {
        my ($result) = @_;
        return unless $self->_v3_entry_is_current($name, $entry) && $entry->{enabled};
        return unless _v3_policy_epoch_current($entry, $policy->{channel}, $epoch);
        my $current = $self->_v3_invocation_policy($entry, $invocation);
        return if $current->{mode} eq 'off';
        return if $self->_v3_resource_quarantined($name, kind => $kind,
            resource => $resource, channel => $current->{channel});
        my $ok = eval { $callback->($result); 1 };
        unless ($ok) {
            $self->_record_v3_failure($name, kind => $kind, resource => $resource,
                channel => $current->{channel}, error => 'motlong callback failed');
        }
        else {
            $self->_record_v3_success($name, kind => $kind, resource => $resource,
                channel => $current->{channel});
        }
    });
}

sub _v3_storage_key {
    my ($name) = @_;
    my $key = "v3-$name";
    return $key if length($key) <= 32;
    require Digest::SHA;
    my $suffix = substr(Digest::SHA::sha256_hex($name), 0, 10);
    return 'v3-' . substr($name, 0, 18) . "-$suffix";
}

sub _v3_repository_for {
    my ($self, $name) = @_;
    return $self->{v3_repositories}{$name}
        if $self->{v3_repositories}{$name};
    require Mediabot::Plugin::RepositoryV3;
    my $storage_key = _v3_storage_key($name);
    $self->{v3_repositories}{$name} = Mediabot::Plugin::RepositoryV3->new(
        plugin => $storage_key,
        reader => sub { $self->_read_plugin_data($_[0]) },
        writer => sub { $self->_store_plugin_data($_[0], $_[1]) },
    );
    return $self->{v3_repositories}{$name};
}

sub _v3_storage_snapshot {
    my ($self, $name, $invocation) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    return { revision => 0, values => {}, error => 'disabled' }
        unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    return { revision => 0, values => {}, error => 'channel_off' }
        if $policy->{mode} eq 'off';
    my $snapshot = eval { $self->_v3_repository_for($name)->snapshot };
    unless ($snapshot) {
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_storage_total',
            { plugin => $name, outcome => 'read_error' });
        die _plugin_error_text($@, 'API v3 storage read failed') . "\n";
    }
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_storage_total',
        { plugin => $name, outcome => 'read' });
    return $snapshot;
}

sub _v3_storage_commit {
    my ($self, $name, $invocation, %args) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    return { ok => 0, error => 'disabled' } unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    if ($policy->{mode} ne 'on') {
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_storage_total',
            { plugin => $name, outcome => 'suppressed' });
        return { ok => 0, error => $policy->{mode} eq 'observe'
            ? 'observe' : 'channel_off' };
    }
    my $result = eval { $self->_v3_repository_for($name)->commit(%args) };
    unless ($result) {
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_storage_total',
            { plugin => $name, outcome => 'write_error' });
        die _plugin_error_text($@, 'API v3 storage write failed') . "\n";
    }
    my $outcome = $result->{ok} ? 'commit'
        : ($result->{error} // '') eq 'conflict' ? 'conflict' : 'write_error';
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_storage_total',
        { plugin => $name, outcome => $outcome });
    return $result;
}

sub _v3_channel_repository {
    my ($self, $name, $policy) = @_;
    require Mediabot::Plugin::ChannelRepositoryV3;
    my $directory = eval { $self->{bot}{conf}->get('plugins.DATA_DIR') };
    $directory = 'plugin-data' unless defined($directory) && !ref($directory) && length($directory);
    return Mediabot::Plugin::ChannelRepositoryV3->new(
        directory => $directory, plugin => $name, channel => $policy->{channel});
}
sub _v3_channel_storage_snapshot {
    my ($self, $name, $inv) = @_;
    my $entry = $self->plugin($name) or die "channel_storage_unregistered\n";
    return { error => 'disabled' } unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $inv);
    return { error => 'channel_off' } if $policy->{mode} eq 'off';
    return $self->_v3_channel_repository($name, $policy)->snapshot;
}
sub _v3_channel_storage_commit {
    my ($self, $name, $inv, %args) = @_;
    my $entry = $self->plugin($name) or die "channel_storage_unregistered\n";
    return { ok => 0, error => 'disabled' } unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $inv);
    return { ok => 0, error => $policy->{mode} } unless $policy->{mode} eq 'on' && $inv->output_allowed;
    return $self->_v3_channel_repository($name, $policy)->commit(%args);
}

# Resolve at query time so cached services follow database reconnects.
sub _v3_current_dbh {
    my ($bot) = @_;
    return unless $bot;
    require Mediabot::Helpers;
    return Mediabot::Helpers::current_dbh($bot);
}

# MB747: approved quote reads cross a domain facade owned by the core. The
# invocation selects the channel; plugins cannot supply SQL, a database handle
# or a different channel. Read-only calls are useful in observe mode.
sub v3_quote_service {
    my ($self) = @_;
    return $self->{v3_quote_service} if $self->{v3_quote_service};
    require Mediabot::Plugin::QuoteServiceV3;
    $self->{v3_quote_service} = Mediabot::Plugin::QuoteServiceV3->new(
        dbh_provider => sub { _v3_current_dbh($self->{bot}) },
    );
    return $self->{v3_quote_service};
}

sub _v3_quotes_read {
    my ($self, $name, $invocation, $operation, $args) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    return { ok => 0, error => 'disabled' } unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    return { ok => 0, error => 'channel_off' }
        if $policy->{mode} eq 'off';
    die "PluginManager: quote data operation requires an object\n"
        unless ref($args) eq 'HASH';
    my %methods = (
        by_id => 'by_id', random => 'random', search => 'search',
        by_author => 'by_author', random_by_author => 'random_by_author',
        count => 'count', top => 'top', stats => 'stats',
    );
    my $method = $methods{$operation // ''}
        or die "PluginManager: unsupported quote data operation\n";
    my $result = eval {
        $self->v3_quote_service->$method(
            %$args, channel => $policy->{channel});
    };
    unless ($result) {
        my $error = _plugin_error_text($@, 'quote data read failed');
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
            plugin => $name, domain => 'quotes', operation => $operation,
            outcome => 'error',
        });
        eval { $self->{bot}{logger}->log(
            1, "plugin '$name' API v3 quote read failed: $error") };
        return { ok => 0, error => 'unavailable' };
    }
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
        plugin => $name, domain => 'quotes', operation => $operation,
        outcome => 'read',
    });
    return $result;
}

# MB758: factoid reads are the second approved domain facade. The invocation
# policy remains the only channel authority and observe mode stays read-only.
sub v3_factoid_service {
    my ($self) = @_;
    return $self->{v3_factoid_service} if $self->{v3_factoid_service};
    require Mediabot::Plugin::FactoidServiceV3;
    $self->{v3_factoid_service} = Mediabot::Plugin::FactoidServiceV3->new(
        dbh_provider => sub { _v3_current_dbh($self->{bot}) },
    );
    return $self->{v3_factoid_service};
}

sub _v3_factoids_read {
    my ($self, $name, $invocation, $operation, $args) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    return { ok => 0, error => 'disabled' } unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    return { ok => 0, error => 'channel_off' }
        if $policy->{mode} eq 'off';
    die "PluginManager: factoid data operation requires an object\n"
        unless ref($args) eq 'HASH';
    my %methods = (
        by_keyword => 'by_keyword', list => 'list', top => 'top',
    );
    my $method = $methods{$operation // ''}
        or die "PluginManager: unsupported factoid data operation\n";
    delete $self->{v3_factoid_reads}{$invocation} if $method eq 'by_keyword';
    my $result = eval {
        my $read = $self->v3_factoid_service->$method(
            %$args, channel => $policy->{channel});
        if ($method eq 'by_keyword' && $policy->{mode} eq 'on'
                && $read && $read->{ok} && $read->{record}) {
            my $record = $read->{record};
            $self->{v3_factoid_reads}{$invocation} = {
                $record->keyword => $record->id,
            };
        }
        $read;
    };
    unless ($result) {
        my $error = _plugin_error_text($@, 'factoid data read failed');
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
            plugin => $name, domain => 'factoids', operation => $operation,
            outcome => 'error',
        });
        eval { $self->{bot}{logger}->log(
            1, "plugin '$name' API v3 factoid read failed: $error") };
        return { ok => 0, error => 'unavailable' };
    }
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
        plugin => $name, domain => 'factoids', operation => $operation,
        outcome => 'read',
    });
    return $result;
}

# MB769: channel activity becomes the first domain in the second extraction
# wave. Only two bounded, read-only aggregates cross this core-owned facade.
# The invocation policy supplies the channel and observe may read safely.
sub v3_channel_activity_service {
    my ($self) = @_;
    return $self->{v3_channel_activity_service}
        if $self->{v3_channel_activity_service};
    require Mediabot::Plugin::ChannelActivityServiceV3;
    my $bot = $self->{bot};
    $self->{v3_channel_activity_service} =
        Mediabot::Plugin::ChannelActivityServiceV3->new(
            dbh_provider => sub { _v3_current_dbh($bot) },
            bot_provider => sub { $bot },
        );
    return $self->{v3_channel_activity_service};
}

sub _v3_channel_activity_read {
    my ($self, $name, $invocation, $operation, $args) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    return { ok => 0, error => 'disabled' } unless $entry->{enabled};
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    return { ok => 0, error => 'channel_off' }
        if $policy->{mode} eq 'off';
    die "PluginManager: channel activity operation requires an object\n"
        unless ref($args) eq 'HASH';
    my %methods = (compare => 'compare', heatmap => 'heatmap');
    my $method = $methods{$operation // ''}
        or die "PluginManager: unsupported channel activity operation\n";
    my $result = eval {
        $self->v3_channel_activity_service->$method(
            %$args, channel => $policy->{channel});
    };
    unless ($result) {
        my $error = _plugin_error_text(
            $@, 'channel activity data read failed');
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
            plugin => $name, domain => 'channel_activity',
            operation => $operation, outcome => 'error',
        });
        eval { $self->{bot}{logger}->log(
            1, "plugin '$name' API v3 channel activity read failed: $error") };
        return { ok => 0, error => 'unavailable' };
    }
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
        plugin => $name, domain => 'channel_activity',
        operation => $operation, outcome => 'read',
    });
    return $result;
}

# MB760/MB762: factoid mutations use a separate core-owned service. As with
# quote writes, only a runtime-issued invocation in explicit on mode may cross
# this boundary; the policy owns the channel and the command context owns
# identity. MB762 adds only the exact recall-counter operation; no command is
# adopted by that authority in this milestone.
sub v3_factoid_write_service {
    my ($self) = @_;
    return $self->{v3_factoid_write_service}
        if $self->{v3_factoid_write_service};
    require Mediabot::Plugin::FactoidWriteServiceV3;
    my $bot = $self->{bot};
    $self->{v3_factoid_write_service} =
        Mediabot::Plugin::FactoidWriteServiceV3->new(
            dbh_provider => sub { _v3_current_dbh($bot) },
            on_stored => sub {
                my (%stored) = @_;
                return 1 unless $bot->{achievements};
                my $ok = eval {
                    $bot->{achievements}->check_community_contributions(
                        ($stored{actor_nick} // ''), $stored{channel},
                        $stored{actor_id});
                    1;
                };
                unless ($ok) {
                    my $error = _plugin_error_text(
                        $@, 'factoid contribution check failed');
                    eval { $bot->{logger}->log(1,
                        "API v3 factoid contribution check failed: $error") };
                }
                return 1;
            },
        );
    return $self->{v3_factoid_write_service};
}

sub _v3_factoids_write {
    my ($self, $name, $invocation, $operation, $args) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    return { ok => 0, error => 'disabled' } unless $entry->{enabled};
    die "PluginManager: untrusted factoid write invocation\n"
        unless ref($invocation)
            && eval { $invocation->_authorized_by(
                $self->{v3_invocation_authority}) };
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    if ($policy->{mode} ne 'on') {
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
            plugin => $name, domain => 'factoids', operation => $operation,
            outcome => 'suppressed',
        });
        return { ok => 0, error => $policy->{mode} eq 'observe'
            ? 'observe' : 'channel_off' };
    }
    die "PluginManager: factoid write operation requires an object\n"
        unless ref($args) eq 'HASH';
    my %methods = (
        upsert => 'upsert', delete => 'delete', recall => 'recall',
    );
    my $method = $methods{$operation // ''}
        or die "PluginManager: unsupported factoid write operation\n";
    if ($method eq 'recall') {
        # Only the core can supply the identity seen by this invocation.
        $args = { keyword => $args->{keyword} };
        my $seen = $self->{v3_factoid_reads}{$invocation};
        $args->{observed_ids} = $seen if $seen;
    }
    my $principal = eval { $invocation->principal };
    my $result = eval {
        $self->v3_factoid_write_service->$method(
            %$args,
            channel => $policy->{channel},
            principal => $principal,
            actor_nick => scalar(eval { $invocation->nick }),
            delete_level => 400,
        );
    };
    unless ($result) {
        my $error = _plugin_error_text($@, 'factoid data write failed');
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
            plugin => $name, domain => 'factoids', operation => $operation,
            outcome => 'error',
        });
        eval { $self->{bot}{logger}->log(
            1, "plugin '$name' API v3 factoid write failed: $error") };
        return { ok => 0, error => 'unavailable' };
    }
    my $outcome = $result->{ok}
        ? ($result->{status} // 'write') : ($result->{error} // 'error');
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
        plugin => $name, domain => 'factoids', operation => $operation,
        outcome => $outcome,
    });
    return $result;
}

# MB753: quote mutations cross a distinct capability and a distinct core-owned
# service. The invocation policy supplies the channel and writes are permitted
# only in explicit on mode; observe remains a side-effect-free shadow.
sub v3_quote_write_service {
    my ($self) = @_;
    return $self->{v3_quote_write_service}
        if $self->{v3_quote_write_service};
    require Mediabot::Plugin::QuoteWriteServiceV3;
    my $bot = $self->{bot};
    $self->{v3_quote_write_service} =
        Mediabot::Plugin::QuoteWriteServiceV3->new(
            dbh_provider => sub { _v3_current_dbh($bot) },
            on_created => sub {
                my (%created) = @_;
                return 1 unless $bot->{achievements}
                    && $created{author_id};
                my $ok = eval {
                    $bot->{achievements}->check_community_contributions(
                        ($created{account} // ''), $created{channel},
                        $created{author_id});
                    1;
                };
                unless ($ok) {
                    my $error = _plugin_error_text(
                        $@, 'quote contribution check failed');
                    eval { $bot->{logger}->log(1,
                        "API v3 quote contribution check failed: $error") };
                }
                return 1;
            },
        );
    return $self->{v3_quote_write_service};
}

sub _v3_quote_delete_level {
    my ($self) = @_;
    my $level = eval {
        $self->{bot}{conf}->get_int(
            'main.QUOTE_DELETE_CHANNEL_LEVEL',
            default => 100, min => 0, max => 500)
    };
    return defined($level) && !ref($level) && "$level" =~ /\A[0-9]+\z/
        ? 0 + $level : 100;
}

sub _v3_quotes_write {
    my ($self, $name, $invocation, $operation, $args) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: API v3 plugin '$name' is not registered\n";
    return { ok => 0, error => 'disabled' } unless $entry->{enabled};
    die "PluginManager: untrusted quote write invocation\n"
        unless ref($invocation)
            && eval { $invocation->_authorized_by(
                $self->{v3_invocation_authority}) };
    my $policy = $self->_v3_invocation_policy($entry, $invocation);
    if ($policy->{mode} ne 'on') {
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
            plugin => $name, domain => 'quotes', operation => $operation,
            outcome => 'suppressed',
        });
        return { ok => 0, error => $policy->{mode} eq 'observe'
            ? 'observe' : 'channel_off' };
    }
    die "PluginManager: quote write operation requires an object\n"
        unless ref($args) eq 'HASH';
    my %methods = (add => 'add', delete => 'delete', recall => 'recall');
    my $method = $methods{$operation // ''}
        or die "PluginManager: unsupported quote write operation\n";
    my $principal = eval { $invocation->principal };
    my $result = eval {
        $self->v3_quote_write_service->$method(
            %$args,
            channel => $policy->{channel},
            principal => $principal,
            delete_level => $self->_v3_quote_delete_level,
        );
    };
    unless ($result) {
        my $error = _plugin_error_text($@, 'quote data write failed');
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
            plugin => $name, domain => 'quotes', operation => $operation,
            outcome => 'error',
        });
        eval { $self->{bot}{logger}->log(
            1, "plugin '$name' API v3 quote write failed: $error") };
        return { ok => 0, error => 'unavailable' };
    }
    my $outcome = $result->{ok}
        ? ($result->{status} // 'write') : ($result->{error} // 'error');
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_data_total', {
        plugin => $name, domain => 'quotes', operation => $operation,
        outcome => $outcome,
    });
    return $result;
}

sub _v3_principal_from_context {
    my ($self, $ctx, $channel) = @_;
    require Mediabot::Plugin::PrincipalV3;
    my $user = eval { $ctx->user };
    return Mediabot::Plugin::PrincipalV3->anonymous
        unless $user && eval { $user->is_authenticated };

    my $id = eval { $user->id };
    my $account = eval { $user->nickname };
    return Mediabot::Plugin::PrincipalV3->anonymous
        unless defined($id) && !ref($id) && "$id" =~ /\A[1-9][0-9]*\z/
            && defined($account) && !ref($account) && length($account);

    my $global = 'user';
    for my $candidate (qw(Owner Master Administrator User)) {
        if (eval { $user->has_level($candidate) }) {
            $global = lc($candidate);
            last;
        }
    }
    my $channel_level = 0;
    if (defined($channel) && $channel =~ /\A[#&+!]/
        && eval { $self->{bot}->can('getUserChannelLevel') }) {
        my $message = eval { $ctx->message };
        $channel_level = eval {
            $self->{bot}->getUserChannelLevel(
                $message, $channel, 0 + $id)
        } // 0;
    }
    $channel_level = 0
        unless !ref($channel_level) && "$channel_level" =~ /\A[0-9]+\z/
            && $channel_level >= 0 && $channel_level <= 500;
    return Mediabot::Plugin::PrincipalV3->new(
        authenticated => 1,
        user_id => 0 + $id,
        account => "$account",
        global_level => $global,
        channel_level => 0 + $channel_level,
    );
}

sub discover_v3_packages {
    my ($self) = @_;
    return $self->v3_runtime->discover_packages;
}

sub load_package_v3 {
    my ($self, $name, %opts) = @_;
    return $self->v3_runtime->load_package($name, %opts);
}

sub _restore_command_entry {
    my ($registry, $entry) = @_;
    return 0 unless $registry && ref($entry) eq 'HASH';
    $registry->register_command(
        name        => $entry->{name},
        source      => $entry->{source},
        aliases     => [ @{ $entry->{aliases} || [] } ],
        handler     => $entry->{handler},
        category    => $entry->{category},
        description => $entry->{description},
        level       => $entry->{level},
        chanset     => $entry->{chanset},
        plugin      => $entry->{plugin},
        metadata    => { %{ $entry->{metadata} || {} } },
        replace     => 1,
    );
    return 1;
}

sub _v3_channel_message {
    my ($self, $channel, $text) = @_;
    my $bot = $self->{bot};
    return $bot->plugin_channel_message($channel, $text)
        if $bot && eval { $bot->can('plugin_channel_message') };
    require Mediabot::Helpers;
    return Mediabot::Helpers::botPrivmsg(
        $bot, $channel, $text, { no_defer => 1 });
}

# MB744: channel policy is core-owned and deliberately separate from the
# package lifecycle. Loading and enabling a v3 package never opts a channel in.
sub _v3_policy_object {
    my ($self, $entry) = @_;
    return undef unless $entry && ref($entry->{metadata}) eq 'HASH'
        && ($entry->{metadata}{api} // 0) == 3;
    my $policy = $entry->{metadata}{channel_policy};
    return undef unless blessed($policy)
        && $policy->isa('Mediabot::Plugin::ChannelPolicyV3');
    return $policy;
}

sub _change_v3_channel_policy {
    my ($self, $name, $channel, $operation, $persist, %args) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: plugin '$name' is not registered\n";
    my $policy = $self->_v3_policy_object($entry)
        or die "PluginManager: plugin '$name' is not an API v3 package\n";
    $policy = $policy->copy if $persist;
    my $result = $policy->$operation($channel, %args);
    if ($persist) {
        # Serialize the candidate with the regular snapshot path before any
        # hook, epoch change or cancellation can affect the live package.
        my ($stored, $error) = do {
            local $entry->{metadata}{channel_policy} = $policy;
            $self->store_v3_runtime_state;
        };
        unless ($stored) {
            my $change = $operation eq 'reset' ? 'policy reset' : 'policy';
            die "PluginManager: API v3 $change was not persisted: $error\n";
        }
        $entry->{metadata}{channel_policy} = $policy;
    }
    $self->_v3_notify_policy_change($entry, $channel);
    return $result;
}

sub set_v3_channel_policy {
    my ($self, $name, $channel, %args) = @_;
    return $self->_change_v3_channel_policy($name, $channel, 'set', 0, %args);
}

sub reset_v3_channel_policy {
    my ($self, $name, $channel) = @_;
    return $self->_change_v3_channel_policy($name, $channel, 'reset', 0);
}

sub v3_channel_policy {
    my ($self, $name, $channel) = @_;
    my $entry = $self->plugin($name) or return undef;
    my $policy = $self->_v3_policy_object($entry) or return undef;
    return $policy->policy_for($channel);
}

sub v3_channel_policies {
    my ($self, $name, %opts) = @_;
    my $entry = $self->plugin($name) or return ();
    my $policy = $self->_v3_policy_object($entry) or return ();
    return $opts{active} ? $policy->active_policies : $policy->policies;
}

# MB766: API v3 operator intent survives a clean service restart.  This is a
# core-owned document, separate from plugin KV repositories and from the
# historical plugins.AUTOLOAD gate.  Only validated package names, exact
# grants, typed channel policies and the enabled bit cross the boot boundary.
sub _v3_entry_state {
    my ($self, $entry) = @_;
    return undef unless ref($entry) eq 'HASH'
        && ref($entry->{metadata}) eq 'HASH'
        && ($entry->{metadata}{api} // 0) == 3;

    my @policies = $self->v3_channel_policies($entry->{name});
    my %policies = map {
        $_->{channel} => {
            mode   => "$_->{mode}",
            config => { %{ $_->{config} || {} } },
        }
    } @policies;
    # During interrupted reload the disabled instance is only a cleanup bridge.
    my $boot_enabled = $entry->{metadata}{reload_enabled} // $entry->{enabled};
    return {
        grants => [ @{ $entry->{metadata}{granted_capabilities} || [] } ],
        enabled => $boot_enabled ? JSON::PP::true : JSON::PP::false,
        policies => \%policies,
    };
}

sub v3_runtime_state_snapshot {
    my ($self) = @_;
    my %packages;
    for my $entry ($self->list) {
        my $state = $self->_v3_entry_state($entry) or next;
        $packages{$entry->{name}} = $state;
    }
    die "PluginManager: API v3 runtime state exceeds $V3_RUNTIME_STATE_MAX_PACKAGES packages\n"
        if keys(%packages) > $V3_RUNTIME_STATE_MAX_PACKAGES;
    return {
        schema   => $V3_RUNTIME_STATE_SCHEMA,
        packages => \%packages,
    };
}

sub _v3_runtime_state_path {
    my ($self, %opts) = @_;
    my ($dir, $err) = $self->_plugin_data_dir(
        create => ($opts{create} ? 1 : 0));
    return (undef, $err) unless defined $dir;
    return (File::Spec->catfile($dir, '.api-v3-runtime-state.json'), undef);
}

sub _v3_plain_scalar {
    my ($value) = @_;
    return defined($value) && !ref($value) ? 1 : 0;
}

sub _validate_v3_runtime_state {
    my ($document) = @_;
    return (0, 'state must be an object') unless ref($document) eq 'HASH';
    for my $field (keys %$document) {
        return (0, "unknown top-level field '$field'")
            unless $field eq 'schema' || $field eq 'packages';
    }
    return (0, 'unsupported state schema')
        unless _v3_plain_scalar($document->{schema})
            && "$document->{schema}" eq "$V3_RUNTIME_STATE_SCHEMA";
    return (0, 'packages must be an object')
        unless ref($document->{packages}) eq 'HASH';
    return (0, 'too many persisted packages')
        if keys(%{ $document->{packages} }) > $V3_RUNTIME_STATE_MAX_PACKAGES;

    for my $name (sort keys %{ $document->{packages} }) {
        return (0, "invalid package name '$name'")
            unless $name =~ /\A[a-z0-9][a-z0-9-]{0,47}\z/;
        my $state = $document->{packages}{$name};
        return (0, "state for '$name' must be an object")
            unless ref($state) eq 'HASH';
        for my $field (keys %$state) {
            return (0, "unknown state field '$field' for '$name'")
                unless $field eq 'grants' || $field eq 'enabled'
                    || $field eq 'policies';
        }
        return (0, "grants for '$name' must be an array")
            unless ref($state->{grants}) eq 'ARRAY';
        return (0, "too many grants for '$name'")
            if @{ $state->{grants} } > 64;
        my %grant;
        for my $capability (@{ $state->{grants} }) {
            return (0, "invalid grant for '$name'")
                unless _v3_plain_scalar($capability)
                    && $capability =~ /\A[a-z][a-z0-9_.:-]{0,127}\z/;
            return (0, "duplicate grant for '$name'")
                if $grant{$capability}++;
        }
        return (0, "enabled for '$name' must be a JSON boolean")
            unless ref($state->{enabled})
                && eval { $state->{enabled}->isa('JSON::PP::Boolean') };
        return (0, "policies for '$name' must be an object")
            unless ref($state->{policies}) eq 'HASH';
        return (0, "too many policies for '$name'")
            if keys(%{ $state->{policies} }) > 128;
        for my $channel (sort keys %{ $state->{policies} }) {
            return (0, "invalid policy channel for '$name'")
                unless length($channel) >= 2 && length($channel) <= 128
                    && $channel =~ /\A[#&+!][^\x00\x07\r\n ,:]+\z/;
            my $policy = $state->{policies}{$channel};
            return (0, "policy for '$name' must be an object")
                unless ref($policy) eq 'HASH';
            for my $field (keys %$policy) {
                return (0, "unknown policy field '$field' for '$name'")
                    unless $field eq 'mode' || $field eq 'config';
            }
            return (0, "invalid policy mode for '$name'")
                unless _v3_plain_scalar($policy->{mode})
                    && $policy->{mode} =~ /\A(?:off|observe|on)\z/;
            return (0, "policy config for '$name' must be an object")
                unless ref($policy->{config}) eq 'HASH';
        }
    }
    return (1, undef);
}

my $ledger_recovery_error = 'boot ledger unreadable or invalid; repair it and restore before saving';

sub _require_v3_ledger_writable {
    my ($self) = @_;
    die "PluginManager: $ledger_recovery_error\n" if $self->{v3_ledger_read_failed};
}

sub store_v3_runtime_state {
    my ($self, %opts) = @_;
    return (0, $ledger_recovery_error) if $self->{v3_ledger_read_failed};
    my $document = eval { $self->v3_runtime_state_snapshot };
    return (0, _plugin_error_text($@, 'cannot snapshot API v3 state'))
        unless $document;
    my $pending = $self->{unrestored_v3_packages} || {};
    my $packages = $document->{packages};
    my @resolved;
    for my $name (keys %$pending) {
        my $entry = $self->plugin($name);
        my $recovered = exists($packages->{$name}) && !$entry->{metadata}{job_cleanup_pending};
        if ($recovered || $name eq ($opts{forget} // '')) {
            push @resolved, $name;
        } else {
            $packages->{$name} = $pending->{$name};
        }
    }
    return (0, "API v3 runtime state exceeds $V3_RUNTIME_STATE_MAX_PACKAGES packages")
        if keys(%$packages) > $V3_RUNTIME_STATE_MAX_PACKAGES;
    my ($stored, $error) = Mediabot::Plugin::RuntimeStateFile::store($document,
        max_bytes => $V3_RUNTIME_STATE_MAX_BYTES,
        path => sub { $self->_v3_runtime_state_path(@_) });
    delete @{$pending}{@resolved} if $stored;
    return ($stored, $error);
}

sub _read_v3_runtime_state {
    my ($self) = @_;
    return Mediabot::Plugin::RuntimeStateFile::read(
        max_bytes => $V3_RUNTIME_STATE_MAX_BYTES,
        path => sub { $self->_v3_runtime_state_path },
        validate => sub { _validate_v3_runtime_state(@_) });
}

sub restore_v3_runtime_state {
    my ($self, %opts) = @_;
    my $report = $self->_restore_v3_packages_from_ledger(%opts);
    my @failed = map { $_->{package} } grep { defined $_->{package} } @{ $report->{errors} };
    my @loaded = map { $_->{package} } @{ $report->{loaded} };
    my $status = 'complete';
    if ($report->{skipped}) {
        $status = 'no_ledger';
    } elsif (@{ $report->{errors} } && !@failed) {
        $status = 'ledger_error';
    } elsif (@failed) {
        $status = (@loaded || @{$report->{retained} || []}) ? 'partial' : 'failed';
    }
    $self->{last_v3_restore} = { status => $status, loaded => \@loaded, failed => \@failed,
        retained => [ @{$report->{retained} || []} ] };
    return $report;
}

sub last_v3_restore {
    my ($self) = @_;
    my $last = $self->{last_v3_restore}
        or return { status => 'not_run', loaded => [], failed => [] };
    return {
        status => $last->{status},
        loaded => [ @{ $last->{loaded} } ],
        failed => [ @{ $last->{failed} } ],
        retained => [ @{ $last->{retained} || [] } ],
    };
}

sub _restore_v3_packages_from_ledger {
    my ($self, %opts) = @_;
    die "No rejected boot ledger awaiting recovery\n"
        if $opts{after_repair} && !$self->{v3_ledger_read_failed};
    my ($document, $error, $missing) = $self->_read_v3_runtime_state;
    my %retained;
    if ($opts{after_repair}) {
        die "Repaired boot ledger is missing\n" if $missing;
        die "Repaired boot ledger is unreadable or invalid\n" unless $document;
        my $json = JSON::PP->new->canonical;
        for my $name (sort keys %{$document->{packages}}) {
            my $entry = $self->plugin($name) or next;
            my $live = $self->_v3_entry_state($entry);
            my $saved = $document->{packages}{$name};
            # Grants are a set. Typed configuration and activation must match.
            my $matches = $live && !$entry->{metadata}{job_cleanup_pending}
                && $json->encode({ %$live, grants => [sort @{$live->{grants}}] })
                    eq $json->encode({ %$saved, grants => [sort @{$saved->{grants}}] });
            die "Package '$name' is already registered with conflicting state; restart to apply this ledger\n"
                unless $matches;
            $retained{$name} = 1;
        }
    }
    # A rejected document may contain intent for packages absent from memory.
    $self->{v3_ledger_read_failed} = !$document && !$missing;
    delete $self->{unrestored_v3_packages} if $missing;
    return {
        skipped => 1, reason => 'no persisted API v3 state',
        loaded => [], errors => [],
    } if $missing;
    return {
        skipped => 0, loaded => [],
        errors => [ { package => undef, error => $error } ],
    } unless $document;

    my @loaded;
    my @errors;
    for my $name (sort keys %{ $document->{packages} }) {
        next if $retained{$name};
        my $state = $document->{packages}{$name};
        my $entry = eval { $self->_load_v3_saved_package($name, $state) };
        if ($entry) {
            my @policies = $self->v3_channel_policies($name);
            push @loaded, {
                package => $name,
                enabled => $entry->{enabled} ? 1 : 0,
                policies => scalar(@policies),
            };
            next;
        }
        push @errors, {
            package => $name,
            error => _plugin_error_text($@, 'API v3 restore failed'),
        };
    }
    $self->{unrestored_v3_packages} = {
        map { $_->{package} => $document->{packages}{$_->{package}} } @errors
    };
    return {
        skipped => 0,
        loaded  => \@loaded,
        retained => [sort keys %retained],
        errors  => \@errors,
    };
}

sub _load_v3_saved_package {
    my ($self, $name, $state) = @_;
    return $self->load_package_v3($name,
        grants => [ @{ $state->{grants} } ],
        channel_policies => { %{ $state->{policies} } },
        enable => $state->{enabled} ? 1 : 0,
    );
}

sub retry_v3_restore {
    my ($self, $name) = @_;
    $name = _name($name);
    die "Missing package name\n" unless defined $name;
    die "Package '$name' is already registered\n" if $self->is_registered($name);
    my $pending = $self->{unrestored_v3_packages} || {};
    my $state = $pending->{$name} or die "No pending restore for '$name'\n";
    my $entry = $self->_load_v3_saved_package($name, $state)
        or die "Package '$name' could not be restored\n";
    delete $pending->{$name};
    return $entry;
}

sub load_package_v3_persistent {
    my ($self, $name, %opts) = @_;
    $self->_require_v3_ledger_writable;
    my $entry = $self->load_package_v3($name, %opts);
    return $self->_persist_loaded_v3_entry($name, $entry);
}

sub _persist_loaded_v3_entry {
    my ($self, $name, $entry) = @_;
    my ($stored, $error) = $self->store_v3_runtime_state;
    unless ($stored) {
        $self->unregister_plugin($name);
        die "PluginManager: API v3 state was not persisted: $error\n";
    }
    return $entry;
}

sub set_v3_channel_policy_persistent {
    my ($self, $name, $channel, %args) = @_;
    return $self->_change_v3_channel_policy($name, $channel, 'set', 1, %args);
}

sub reset_v3_channel_policy_persistent {
    my ($self, $name, $channel) = @_;
    return $self->_change_v3_channel_policy($name, $channel, 'reset', 1);
}

sub set_v3_enabled_persistent {
    my ($self, $name, $enabled) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    $self->_require_v3_ledger_writable;
    my $before = $entry->{enabled} ? 1 : 0;
    $enabled ? $self->enable($name) : $self->disable($name);
    my $previous_intent = $entry->{metadata}{reload_enabled};
    $entry->{metadata}{reload_enabled} = $enabled ? 1 : 0 if defined $previous_intent;
    my ($stored, $error) = $self->store_v3_runtime_state;
    unless ($stored) {
        $entry->{metadata}{reload_enabled} = $previous_intent if defined $previous_intent;
        eval { $before ? $self->enable($name) : $self->disable($name) };
        die "PluginManager: API v3 lifecycle was not persisted: $error\n";
    }
    return 1;
}

sub reload_package_v3_persistent {
    my ($self, $name) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    $self->_require_v3_ledger_writable;
    my $state = $self->_v3_entry_state($entry);
    my $enable = $state->{enabled} ? 1 : 0;

    # The detached interval is part of reload, not an operator-requested unload.
    my $removed = eval { $self->unregister_plugin($name); 1 };
    unless ($removed) {
        my $error = _plugin_error_text($@, 'unload failed');
        if ($self->_v3_entry_is_current($name, $entry) && $entry->{metadata}{job_cleanup_pending}) {
            # Teardown disabled this instance. A retry needs the pre-reload intent.
            $entry->{metadata}{reload_enabled} = $enable;
        }
        die "API v3 reload failed before replacement: $error\n";
    }
    my $replacement = eval {
        $self->load_package_v3($name, grants => $state->{grants},
            channel_policies => $state->{policies}, enable => $enable);
    };
    unless ($replacement) {
        my $error = _plugin_error_text($@, 'replacement failed');
        # Preserve the existing cold-start outcome after a completed failure.
        # An interrupted load, in contrast, never publishes the temporary gap.
        unless ($self->is_registered($name)) {
            my ($stored, $why) = $self->store_v3_runtime_state;
            $error .= "; removal could not be persisted: $why" unless $stored;
        }
        die "API v3 replacement failed: $error\n";
    }
    return $self->_persist_loaded_v3_entry($name, $replacement);
}

sub unregister_plugin_persistent {
    my ($self, $name) = @_;
    $name = _name($name);
    return 0 unless defined $name;
    my $entry = $self->plugin($name);
    unless ($entry) {
        return 0 unless exists $self->{unrestored_v3_packages}{$name};
        my ($stored, $error) = $self->store_v3_runtime_state(forget => $name);
        die "PluginManager: API v3 unload was not persisted: $error\n" unless $stored;
        return 1;
    }
    $self->_require_v3_ledger_writable if ($entry->{metadata}{api} // 1) == 3;
    delete $entry->{metadata}{reload_enabled};
    my $state = $self->_v3_entry_state($entry);
    return $self->unregister_plugin($name) unless $state;

    $self->unregister_plugin($name);
    my ($stored, $error) = $self->store_v3_runtime_state(forget => $name);
    unless ($stored) {
        my $restored = eval {
            $self->load_package_v3(
                $name,
                grants => $state->{grants},
                channel_policies => $state->{policies},
                enable => $state->{enabled} ? 1 : 0,
            );
            1;
        };
        my $suffix = $restored ? '' : '; in-memory rollback also failed';
        die "PluginManager: API v3 unload was not persisted: $error$suffix\n";
    }
    return 1;
}

# MB750: operator diagnostics are detached, read-only snapshots. They explain
# the effective capability intersection and channel decision without exposing
# configuration values, plugin objects or core-owned service handles.
sub _v3_diagnostic_entry {
    my ($self, $name) = @_;
    my $entry = $self->plugin($name)
        or die "PluginManager: plugin '$name' is not registered\n";
    die "PluginManager: plugin '$name' is not an API v3 package\n"
        unless ref($entry->{metadata}) eq 'HASH'
            && ($entry->{metadata}{api} // 0) == 3;
    return $entry;
}

sub v3_permissions_report {
    my ($self, $name) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    require Mediabot::Plugin::DiagnosticsV3;
    return Mediabot::Plugin::DiagnosticsV3->permissions(entry => $entry);
}

sub channel_diagnostic_snapshot {
    my ($self,$channel)=@_;
    require Mediabot::Diagnostics::Plugins;
    return Mediabot::Diagnostics::Plugins->collect($self,$channel);
}

sub v3_diagnostic_report {
    my ($self, $name) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    my @policies = $self->v3_channel_policies($entry->{name});
    my $failures = $self->v3_failure_report($entry->{name});
    my $quarantine = $self->v3_quarantine_report($entry->{name});
    require Mediabot::Plugin::DiagnosticsV3;
    return Mediabot::Plugin::DiagnosticsV3->report(
        entry => $entry, policies => \@policies, failures => $failures,
        quarantine => $quarantine);
}

# MB764: one bounded portfolio gives operators the complete API v3 posture
# without loading a package or exposing manifest paths/configuration values.
# It combines installed package discovery with the detached diagnostics of
# already loaded instances, including a loaded package whose directory has
# disappeared since load.  This is evidence only: no lifecycle or policy is
# changed by the report.
sub v3_portfolio_report {
    my ($self) = @_;
    require Mediabot::Plugin::DiagnosticsV3;
    return Mediabot::Plugin::DiagnosticsV3->portfolio(
        discover => sub { $self->discover_v3_packages },
        list => sub { $self->list },
        entry => sub { $self->plugin(@_) },
        report => sub { $self->v3_diagnostic_report(@_) });
}

sub v3_failure_report {
    my ($self, $name) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    my $report = $self->_v3_failure_ledger($entry->{name})->report;
    return { plugin => "$entry->{name}", %$report };
}

sub v3_channel_explanation {
    my ($self, $name, $channel) = @_;
    my $entry = $self->_v3_diagnostic_entry($name);
    die "PluginManager: invalid diagnostic channel\n"
        unless defined($channel) && !ref($channel)
            && length($channel) >= 2 && length($channel) <= 128
            && $channel =~ /\A[#&+!][^\x00\x07\r\n ,:]+\z/;
    my @policies = $self->v3_channel_policies($entry->{name});
    my $policy = $self->_v3_policy_for_entry($entry, $channel);
    require Mediabot::Plugin::DiagnosticsV3;
    return Mediabot::Plugin::DiagnosticsV3->explain_channel(
        entry => $entry, channel => $channel, policy => $policy,
        policies => \@policies);
}

# A package name can be reused after unload. Retained v3 callbacks and output
# scopes belong to the exact registered entry, never its same-name successor.
sub _v3_entry_is_current {
    my ($self, $key, $entry) = @_;
    my $current = $self->plugin($key) or return 0;
    return refaddr($current) == refaddr($entry) ? 1 : 0;
}

sub _v3_policy_for_entry {
    my ($self, $entry, $channel) = @_;
    my $policy = $self->_v3_policy_object($entry);
    return { channel => '', mode => 'off', config => {} } unless $policy;
    return $policy->policy_for($channel);
}

sub _v3_active_policies {
    my ($self, $entry) = @_;
    my $policy = $self->_v3_policy_object($entry);
    return () unless $policy;
    return $policy->active_policies;
}

sub v2_adapter_for {
    my ($self, $name) = @_;
    my $entry = $self->plugin($name) or return undef;
    require Mediabot::Plugin::V2Adapter;
    return Mediabot::Plugin::V2Adapter->describe_entry($entry);
}

# mb698-P4D: resolve the real Mediabot command-registry API first.
# Historical plugin fixtures exposed ->registry(), while the production
# Mediabot object exposes ->command_registry() and ->commands().  Keep the
# legacy fixture alias as a final compatibility fallback, but never require
# production to grow a third registry accessor just for PluginManager.
sub _command_registry {
    my ($self) = @_;

    my $bot = $self->{bot} or return;

    for my $method (qw(command_registry commands registry)) {
        next unless eval { $bot->can($method) };

        my $registry = eval { $bot->$method() };
        return $registry if $registry;
    }

    return;
}

sub _same_plugin_object {
    my ($left, $right) = @_;

    # mb258-B1: plugin lifecycle identity must be reference identity, not
    # stringification. Plugin objects may overload stringification; two
    # different objects can stringify to the same value and must still be
    # treated as different instances for unregister/replace cleanup.
    return 0 unless ref($left) && ref($right);

    my $left_id  = eval { refaddr($left) };
    my $right_id = eval { refaddr($right) };

    return 0 unless defined $left_id && defined $right_id;
    return $left_id == $right_id ? 1 : 0;
}


sub _plugin_error_text {
    my ($err, $fallback) = @_;

    # mb279-B1: plugin lifecycle diagnostics are rendered to operators and
    # commit/preflight reports. Perl can die with HASH/ARRAY/blessed refs; do
    # not stringify those into HASH(...)/ARRAY(...) placeholders. Keep useful
    # scalar errors single-line and bounded, otherwise use a stable fallback.
    $fallback ||= 'plugin error';
    return $fallback unless defined $err;
    return $fallback if ref($err);

    my $text = "$err";
    $text =~ s/[\r\n\0]+/ /g;
    $text =~ s/\s+/ /g;
    $text =~ s/^\s+|\s+$//g;

    return $fallback unless length $text;
    return substr($text, 0, 240);
}

sub _name {
    my ($name) = @_;

    # mb276-B1: plugin names are plugin-manager identifiers, not arbitrary
    # Perl references.  Do not let ARRAY/HASH/blessed refs stringify into
    # pseudo plugin names such as ARRAY(0x...) or HASH(0x...).
    return undef unless defined $name;
    return undef if ref($name);

    $name =~ s/^\s+|\s+$//g;
    return undef unless length $name;
    return lc $name;
}

sub register_plugin {
    my ($self, %args) = @_;

    die "PluginManager: plugin name must be scalar\n" if ref($args{name});

    my $name = _name($args{name});
    die "PluginManager: missing plugin name\n" unless defined $name;

    die "PluginManager: plugin '$name' has pending job removal; retry unload first\n"
        if $self->{plugins}{$name}
            && $self->{plugins}{$name}{metadata}{job_cleanup_pending};

    if (exists $self->{plugins}{$name} && !$args{replace}) {
        die "PluginManager: plugin '$name' already registered\n";
    }

    # mb247-B1: direct register_plugin(..., replace => 1) must also clean the
    # replaced plugin object's runtime hooks.  load_perl_module() already has
    # a deferred cleanup path because it must avoid destructive pre-cleanup if
    # require/register fails; direct register_plugin() has no such load phase,
    # so the old object can be unregistered immediately after the replacement
    # entry is installed.
    my $previous_entry = ($args{replace} && exists $self->{plugins}{$name})
        ? $self->{plugins}{$name}
        : undef;

    my $entry = {
        name        => $name,
        module      => $args{module},
        object      => $args{object},
        version     => $args{version},
        description => $args{description},
        enabled     => exists $args{enabled} ? ($args{enabled} ? 1 : 0) : 1,
        metadata    => (ref($args{metadata}) eq 'HASH') ? { %{ $args{metadata} } } : {},
        # mb586-B1: manifest v2 valide (undef pour un plugin v1 legacy).
        manifest    => (ref($args{manifest}) eq 'HASH') ? $args{manifest} : undef,
        # mb600-B1: config effective d'un plugin script (defaults sidecar +
        # surcharges conf), snapshotee au load.
        plugin_config => (ref($args{plugin_config}) eq 'HASH') ? $args{plugin_config} : undef,
    };
    $entry->{metadata}{api} ||= $entry->{manifest} ? 2 : 1;

    if (!exists $self->{plugins}{$name}) {
        push @{ $self->{order} }, $name;
    }

    $self->_cancel_sidecar($name) if $previous_entry;
    $self->{plugins}{$name} = $entry;

    # mb248-B1: a same-object replace is a metadata refresh, not an unload.
    # If register_plugin(..., replace => 1) is called with the exact same
    # plugin object that is already registered, calling unregister() here would
    # tear down the still-current object's EventBus listener. Only clean up when
    # the replacement object is different from the previous one.
    my $previous_object = $previous_entry ? $previous_entry->{object} : undef;
    my $replacement_object = $entry->{object};
    my $replacement_is_same_object = _same_plugin_object($previous_object, $replacement_object);

    # mb587-B1: replace avec objet different = les commandes montees de
    # l'ancien objet tombent (le chemin de load remontera celles du nouveau).
    # Un same-object refresh les conserve (metadata refresh mb248).
    if ($previous_entry
        && !$replacement_is_same_object
        && !$args{defer_command_cleanup}) {
        $self->_unmount_entry_commands($previous_entry);
    }
    elsif ($previous_entry
        && $replacement_is_same_object
        && !$args{defer_command_cleanup}) {
        $entry->{mounted_commands} = $previous_entry->{mounted_commands};
    }

    if ($previous_entry
        && !$args{defer_unregister_cleanup}
        && ref($previous_object)
        && !$replacement_is_same_object
        && eval { $previous_object->can('unregister') }) {
        my $ok = eval { $previous_object->unregister(manager => $self); 1 };
        if (!$ok) {
            $entry->{metadata}{replace_cleanup_error} = _plugin_error_text($@, 'plugin unregister failed');
        }
    }

    return $entry;
}

sub register {
    my ($self, %args) = @_;
    return $self->register_plugin(%args);
}

sub unregister_plugin {
    my ($self, $name) = @_;

    my $key = _name($name);
    return 0 unless defined $key;
    return 0 unless exists $self->{plugins}{$key};

    $self->_cancel_sidecar($key);
    my $entry = $self->{plugins}{$key};

    # MB742: API v3 teardown is lifecycle-scoped and receives only its bounded
    # PluginContext. A failing stop never leaves the plugin enabled and never
    # prevents command cleanup.
    my $api = ref($entry->{metadata}) eq 'HASH'
        ? ($entry->{metadata}{api} // 1) : 1;
    if ($api == 3) {
        # A partial unload must remain disabled and owned until removal succeeds.
        $entry->{metadata}{job_cleanup_pending} = 1;
        my $was_enabled = $entry->{enabled} ? 1 : 0;
        $entry->{enabled} = 0;
        $self->_cancel_v3_http($key);
        $self->_cancel_v3_dictionary($key);
        $self->_clear_v3_event_queue($entry);
        my $jobs_ok = eval { $self->_stop_v3_jobs($entry); 1 };
        $entry->{metadata}{job_stop_error} = _plugin_error_text(
            $@, 'plugin job stop failed') unless $jobs_ok;
        my $object = $entry->{object};
        my $context = $entry->{metadata}{plugin_context};
        if ($was_enabled && ref($object) && eval { $object->can('stop') }) {
            my $ok = eval { $object->stop(context => $context); 1 };
            $entry->{metadata}{stop_error} = _plugin_error_text(
                $@, 'plugin stop failed') unless $ok;
        }
    }

    # mb587-B1: demonter les commandes du registry AVANT le teardown objet —
    # une commande fantome qui dispatche vers un plugin retire serait le
    # jumeau exact des listeners fantomes mb233.
    $self->_unmount_entry_commands($entry);
    # mb593-B1: et desabonner les events routes des scripts, au meme point.
    $self->_unsubscribe_entry_events($entry);
    $self->_remove_v3_jobs($entry) if $api == 3;

    # mb244-B1: explicit plugin unregister must also give the plugin object a
    # chance to remove runtime hooks such as EventBus listeners.  MB242 already
    # cleaned the replace=>1 path; this closes the direct unregister_plugin()
    # path so a disabled/unloaded plugin cannot leave ghost observers behind.
    if ($api != 3 && $entry && ref($entry->{object})
        && eval { $entry->{object}->can('unregister') }) {
        my $ok = eval { $entry->{object}->unregister(manager => $self); 1 };
        if (!$ok) {
            $entry->{metadata}{unregister_error} = _plugin_error_text($@, 'plugin unregister failed');
        }
    }

    delete $self->{plugins}{$key};
    delete $self->{v3_repositories}{$key};
    delete $self->{v3_failure_ledgers}{$key};
    delete $self->{v3_quarantines}{$key};
    @{ $self->{order} } = grep { $_ ne $key } @{ $self->{order} };

    return 1;
}

sub plugin {
    my ($self, $name) = @_;

    my $key = _name($name);
    return undef unless defined $key;

    return $self->{plugins}{$key};
}

sub object_for {
    my ($self, $name) = @_;

    my $entry = $self->plugin($name);
    return undef unless $entry;

    return $entry->{object};
}

sub is_registered {
    my ($self, $name) = @_;
    return defined $self->plugin($name) ? 1 : 0;
}

sub enable {
    my ($self, $name) = @_;

    my $entry = $self->plugin($name) or return 0;
    die "PluginManager: plugin '$entry->{name}' has pending job removal; retry unload first\n"
        if $entry->{metadata}{job_cleanup_pending};
    return 1 if $entry->{enabled};

    my $api = ref($entry->{metadata}) eq 'HASH'
        ? ($entry->{metadata}{api} // 1) : 1;
    if ($api == 3) {
        my $object = $entry->{object};
        my $context = $entry->{metadata}{plugin_context};
        my $start_attempted = 0;
        my $ok = eval {
            if (ref($object) && eval { $object->can('start') }) {
                $start_attempted = 1;
                $object->start(context => $context);
            }
            $self->_start_v3_jobs($entry);
            1;
        };
        unless ($ok) {
            my $error = _plugin_error_text($@, 'plugin activation failed');
            eval { $self->_stop_v3_jobs($entry) };
            # A throwing start may already own resources. Give stop a chance
            # to release them without replacing the original activation error.
            eval { $object->stop(context => $context) }
                if $start_attempted && ref($object)
                    && eval { $object->can('stop') };
            die "PluginManager: failed to start API v3 plugin '$entry->{name}': $error\n";
        }
    }
    $entry->{enabled} = 1;

    return 1;
}

sub disable {
    my ($self, $name) = @_;

    my $entry = $self->plugin($name) or return 0;
    return 1 unless $entry->{enabled};

    my $api = ref($entry->{metadata}) eq 'HASH'
        ? ($entry->{metadata}{api} // 1) : 1;
    $self->_cancel_sidecar($entry->{name});
    $entry->{enabled} = 0;
    if ($api == 3) {
        delete $entry->{metadata}{channel_policy_epoch};
        $self->_cancel_v3_http($entry->{name});
        $self->_cancel_v3_dictionary($entry->{name});
        $self->_clear_v3_event_queue($entry);
        my $job_error;
        eval { $self->_stop_v3_jobs($entry); 1 }
            or $job_error = _plugin_error_text($@, 'plugin job stop failed');
        my $object = $entry->{object};
        my $context = $entry->{metadata}{plugin_context};
        my $stop_error;
        if (ref($object) && eval { $object->can('stop') }) {
            my $ok = eval { $object->stop(context => $context); 1 };
            $stop_error = _plugin_error_text($@, 'plugin stop failed')
                unless $ok;
        }
        die "PluginManager: failed to stop API v3 plugin '$entry->{name}': $job_error\n"
            if defined $job_error;
        die "PluginManager: failed to stop API v3 plugin '$entry->{name}': $stop_error\n"
            if defined $stop_error;
    }

    return 1;
}

sub is_enabled {
    my ($self, $name) = @_;

    my $entry = $self->plugin($name) or return 0;
    return $entry->{enabled} ? 1 : 0;
}

sub list {
    my ($self, %opts) = @_;

    my @names = @{ $self->{order} };
    my @entries;

    for my $name (@names) {
        my $entry = $self->{plugins}{$name} or next;
        next if exists $opts{enabled} && (($entry->{enabled} ? 1 : 0) != ($opts{enabled} ? 1 : 0));
        push @entries, $entry;
    }

    return @entries;
}

sub names {
    my ($self, %opts) = @_;
    return map { $_->{name} } $self->list(%opts);
}

sub count {
    my ($self, %opts) = @_;
    my @entries = $self->list(%opts);
    return scalar @entries;
}

sub _valid_module_name {
    my ($module) = @_;

    # mb276-B2: module names are Perl module identifiers and must be scalars.
    # Reject references before regex validation so diagnostics do not contain
    # stringified ARRAY(...)/HASH(...) pseudo module names.
    return 0 unless defined $module;
    return 0 if ref($module);
    return 0 unless length $module;
    return $module =~ /\A[A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)*\z/ ? 1 : 0;
}

sub _split_plugin_list {
    my ($value) = @_;

    return () unless defined $value;

    # mb193-B2: Config::Simple may return ARRAY refs for comma-separated
    # configuration values. Flatten nested ARRAY refs before applying the
    # historical comma/whitespace split logic.
    my @queue = ($value);
    my @raw;

    while (@queue) {
        my $entry = shift @queue;
        next unless defined $entry;

        if (ref($entry) eq 'ARRAY') {
            unshift @queue, @$entry;
            next;
        }

        # mb266-B1: plugin list configuration is a scalar/list contract.  A
        # HASH/blessed ref must not be stringified into HASH(0x...) and reported
        # as an invalid plugin module, nor should it be considered meaningful by
        # fallback selection.  Keep ARRAY support, skip every other reference.
        next if ref($entry);

        push @raw, $entry;
    }

    my @items;
    for my $entry (@raw) {
        push @items, split /[,\s]+/, "$entry";
    }

    @items = map {
        my $v = $_;
        $v =~ s/^\s+|\s+$//g;
        $v;
    } @items;

    return grep { length $_ } @items;
}


sub _plugin_conf_has_meaningful_scalar {
    my ($value) = @_;

    # mb266-B2: fallback-key selection must use the same scalar/list contract as
    # _split_plugin_list().  Empty ARRAY refs and HASH/blessed refs from an early
    # config spelling must not mask a later legacy/alias key that contains the
    # real plugin list.
    return scalar(_split_plugin_list($value)) ? 1 : 0;
}

sub _conf_get_first {
    my ($conf, @keys) = @_;

    return undef unless $conf;

    for my $key (@keys) {
        next unless defined $key && length $key;

        my $value;
        my $ok = eval {
            if (ref($conf) eq 'HASH') {
                $value = $conf->{$key};
            }
            elsif ($conf->can('get')) {
                $value = $conf->get($key);
            }
            1;
        };

        next unless $ok;
        return $value if _plugin_conf_has_meaningful_scalar($value);
    }

    return undef;
}

sub configured_modules_from_conf {
    my ($self, $conf, %opts) = @_;

    # mb170-B1: accept several key spellings to stay compatible with
    # Config::Simple section.key style and older flat-style configs.
    my $raw = _conf_get_first(
        $conf,
        $opts{key} || (),
        'plugins.ENABLED',
        'plugins.enabled',
        'plugins.PLUGINS',
        'plugins.plugins',
        'PLUGINS_ENABLED',
        'PLUGIN_ENABLED',
        'PLUGINS',
    );

    my @modules = _split_plugin_list($raw);
    my @valid;
    my @invalid;

    for my $module (@modules) {
        if (_valid_module_name($module)) {
            push @valid, $module;
        }
        else {
            push @invalid, $module;
        }
    }

    return wantarray ? (@valid) : {
        modules => \@valid,
        invalid => \@invalid,
        raw     => $raw,
    };
}

sub configured_scripts_from_conf {
    my ($self, $conf, %opts) = @_;

    # mb698-P2: v2 sidecar plugins have an explicit boot list distinct from
    # trusted in-process Perl modules. Paths remain relative to plugins/scripts
    # and are validated by ScriptRunner/load_script_v2 at load time.
    my $raw = _conf_get_first(
        $conf,
        $opts{script_key} || (),
        'plugins.SCRIPTS',
        'plugins.scripts',
        'PLUGINS_SCRIPTS',
        'PLUGIN_SCRIPTS',
    );

    my @scripts = _split_plugin_list($raw);

    return wantarray ? @scripts : {
        scripts => \@scripts,
        raw     => $raw,
    };
}

sub load_configured_plugins {
    my ($self, $conf, %opts) = @_;

    # Explicit configuration-loading entry point. The constructor never autoloads;
    # Mediabot calls this method only after the plugins.AUTOLOAD boot gate passes.
    # mb698-P2: the same gate now covers both trusted Perl modules (ENABLED)
    # and v2 sidecar scripts (SCRIPTS), while keeping the two lists separate.
    my $parsed = $self->configured_modules_from_conf($conf, %opts);
    my $script_parsed = $self->configured_scripts_from_conf($conf, %opts);
    my @modules = @{ $parsed->{modules} || [] };
    my @scripts = @{ $script_parsed->{scripts} || [] };
    my @loaded;
    my @errors;

    for my $module (@modules) {
        my $entry = eval {
            $self->load_perl_module($module, replace => $opts{replace});
        };

        if ($entry) {
            push @loaded, $entry;
        }
        else {
            my $err = _plugin_error_text($@, 'unknown plugin load error');
            push @errors, {
                module => $module,
                error  => $err,
            };
        }
    }

    for my $script (@scripts) {
        my $entry = eval {
            $self->load_script_v2($script, replace => $opts{replace});
        };

        if ($entry) {
            push @loaded, $entry;
        }
        else {
            my $err = _plugin_error_text($@, 'unknown script plugin load error');
            push @errors, {
                script => $script,
                error  => $err,
            };
        }
    }

    return {
        loaded     => \@loaded,
        errors     => \@errors,
        invalid    => $parsed->{invalid} || [],
        raw        => $parsed->{raw},
        scripts    => \@scripts,
        script_raw => $script_parsed->{raw},
    };
}


# ---------------------------------------------------------------------------
# mb586-B1: contrat plugin v2 — le MANIFEST.
#
# Un plugin v2 expose une sub manifest retournant un HASH declaratif :
#   { api => 2, name => 'demo', version => '0.001',
#     description => '...',
#     commands => { hello => { help => 'Say hello.', level => 0 } },
#     events   => [ 'public_command_observed' ] }
#
# La validation est FAIL-CLOSED et se joue AVANT $module->register() : un
# manifest invalide ne produit AUCUN effet de bord (meme discipline que le
# refus de doublon mb233 place avant require/register). Un module SANS
# manifest reste un plugin v1 legacy, accepte tel quel (api=1) — zero
# regression sur l'existant. Ce round pose le contrat et ses gardes ; le
# montage automatique des commandes declarees dans le CommandRegistry est
# l'increment suivant de l'arc v2.
# ---------------------------------------------------------------------------
sub _validate_manifest {
    my ($self, $module, $key, $m, %vopt) = @_;

    return 'manifest must return a HASH reference' unless ref($m) eq 'HASH';
    return 'manifest api must be the integer 2'
        unless defined $m->{api} && !ref($m->{api}) && $m->{api} =~ /\A2\z/;

    my $name = $m->{name};
    return 'manifest name is required'
        unless defined $name && !ref($name) && length $name;
    return "manifest name '$name' is not a valid slug"
        unless $name =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/;
    # le manifest ne peut pas usurper une autre identite : son name doit
    # correspondre au nom d'enregistrement, complet ou dernier segment.
    my $short = lc($module); $short =~ s/.*:://;
    # mb590-B1: pour un script, l'identite courte = basename sans extension
    # (plugins/hello.py -> hello) ; pour un module Perl, dernier segment.
    (my $script_short = $short) =~ s{.*/}{}; $script_short =~ s/\.[a-z0-9]+\z//;
    return "manifest name '$name' does not match registration '$key'"
        unless lc($name) eq $key || lc($name) eq $short
            || lc($name) eq $script_short;

    return 'manifest version is required (digits and dots, e.g. 0.001)'
        unless defined $m->{version} && !ref($m->{version})
            && $m->{version} =~ /\A[0-9]+(?:\.[0-9]+){0,3}\z/;

    if (defined $m->{description}) {
        return 'manifest description must be a short scalar'
            if ref($m->{description}) || length($m->{description}) > 200;
    }

    if (defined $m->{commands}) {
        return 'manifest commands must be a HASH' unless ref($m->{commands}) eq 'HASH';
        my $registry = $self->_command_registry;
        for my $cmd (sort keys %{ $m->{commands} }) {
            return "manifest command '$cmd' is not a valid command name"
                unless $cmd =~ /\A[a-z][a-z0-9_]{0,23}\z/;
            my $spec = $m->{commands}{$cmd};
            return "manifest command '$cmd' spec must be a HASH"
                unless ref($spec) eq 'HASH';
            return "manifest command '$cmd' needs a short help string"
                unless defined $spec->{help} && !ref($spec->{help})
                    && length($spec->{help}) && length($spec->{help}) <= 200;
            # mb589-B1: le pont d'autorisation est la — le contrat level
            # devient auto-documente : 0 = commande publique, sinon une
            # DESCRIPTION de la table USER_LEVEL de l'instance ('Owner',
            # 'Master', 'Administrator', 'User'...), verifiee au dispatch
            # via checkUserLevel (semantique maison : plus petit = plus
            # fort). Les entiers >0 du contrat mb586 n'ont JAMAIS ete
            # montables (refus mb587) : les refuser avec un message de
            # migration ne casse aucun plugin existant.
            return "manifest command '$cmd' level must be 0 (public) or a"
                 . " USER_LEVEL description string such as 'Master'"
                unless defined $spec->{level} && !ref($spec->{level});
            if ($spec->{level} =~ /\A[0-9]+\z/) {
                return "manifest command '$cmd' has numeric level"
                     . " $spec->{level}: since mb589 declare 0 (public) or a"
                     . " USER_LEVEL description string such as 'Master'"
                    if $spec->{level} > 0;
            }
            else {
                return "manifest command '$cmd' level '$spec->{level}' is not"
                     . " a valid USER_LEVEL description"
                    unless $spec->{level} =~ /\A[A-Za-z][A-Za-z ]{1,31}\z/;
            }
            # collision fail-closed : ni le registry du bot... — SAUF si la
            # commande enregistree appartient deja a CE plugin (mb588 : un
            # reload/replace de soi-meme n'est pas une collision ; l'entry
            # registry porte plugin=>$key depuis le montage mb587).
            if ($registry && eval { $registry->can('command_for') }) {
                my $existing = eval { $registry->command_for($cmd) };
                if ($existing
                    && !(defined $existing->{plugin} && $existing->{plugin} eq $key)) {
                    return "manifest command '$cmd' collides with an existing bot command";
                }
            }
            # ...ni un autre plugin deja enregistre.
            for my $other (@{ $self->{order} }) {
                next if $other eq $key;
                my $om = $self->{plugins}{$other}{manifest} or next;
                return "manifest command '$cmd' collides with plugin '$other'"
                    if ref($om->{commands}) eq 'HASH' && exists $om->{commands}{$cmd};
            }
            # fail-closed : un manifest qui declare une commande que le module
            # n'implemente pas (sub command_<nom>) est un manifest menteur.
            # mb590-B1: pour un SCRIPT hors process il n'y a pas de methode a
            # verifier — le mensonge ne se detecte qu'a l'execution (le run
            # echoue et le canal recoit un message sobre) ; skip documente.
            return "manifest command '$cmd' has no matching method command_$cmd"
                unless $vopt{skip_method_check} || $module->can("command_$cmd");
        }
    }

    # mb600-B1: bloc config du sidecar — les DEFAULTS de l'auteur. Memes
    # bornes que _normalize_config_map du runner (<=32 cles, cle style conf
    # MAJUSCULES, valeur scalaire <=512 octets) mais ici FAIL-CLOSED : un
    # bloc invalide refuse le manifest au lieu d'etre silencieusement
    # filtre — l'auteur apprend tout de suite.
    if (defined $m->{config}) {
        return 'manifest config must be a HASH of defaults'
            unless ref($m->{config}) eq 'HASH';
        my @ckeys = keys %{ $m->{config} };
        return 'manifest config allows at most 32 keys' if @ckeys > 32;
        for my $ckey (sort @ckeys) {
            return "manifest config key '$ckey' must match [A-Z][A-Z0-9_]{0,31}"
                unless $ckey =~ /\A[A-Z][A-Z0-9_]{0,31}\z/;
            my $cval = $m->{config}{$ckey};
            return "manifest config value for '$ckey' must be a scalar"
                if !defined $cval || ref($cval);
            return "manifest config value for '$ckey' exceeds 512 bytes"
                if length("$cval") > 512;
        }
    }

    if (defined $m->{events}) {
        return 'manifest events must be an ARRAY' unless ref($m->{events}) eq 'ARRAY';
        my %seen_event;
        for my $ev (@{ $m->{events} }) {
            return 'manifest events must be simple event names'
                unless defined $ev && !ref($ev) && $ev =~ /\A[a-z][a-z0-9_]*\z/;
            return "manifest event '$ev' is declared more than once"
                if $vopt{script_events_routable} && $seen_event{$ev}++;
            # mb593-B1: pour un SCRIPT, un event declare est un ROUTAGE reel
            # (le PluginManager s'abonne et lance le script) — seule la liste
            # blanche des evenements observables du bot est acceptee. Les
            # plugins in-process gardent leur liberte : ils s'abonnent
            # eux-memes dans register() et leur liste reste informationnelle.
            if ($vopt{script_events_routable}
                && !$ROUTABLE_SCRIPT_EVENTS{$ev}) {
                return "manifest event '$ev' is not routable to scripts"
                     . " (routable: " . join(', ', sort keys %ROUTABLE_SCRIPT_EVENTS) . ")";
            }
        }
    }

    return undef;
}

# mb587-B1: montage des commandes du manifest dans le CommandRegistry
# (source 'public'). Le handler enregistre est un wrapper qui verifie
# l'etat enabled du plugin a CHAQUE dispatch (un plugin disable se tait
# sans etre decharge), puis appelle $object->command_<nom>($ctx). La
# validation mb586/587 a deja garanti l'absence de collision et l'existence
# des methodes ; un echec residuel demonte ce qui vient d'etre monte
# (atomicite) et remonte l'erreur. L'entry memorise mounted_commands pour
# le demontage a l'unregister/replace.
# mb589-B1: verification d'autorisation d'une commande de plugin a niveau.
# Retourne (1) si le dispatch peut continuer, (0, raison courte) sinon.
# L'identite vient de get_user_from_message (le meme chemin que logBot et
# les commandes du bot) ; le niveau est compare par checkUserLevel — la
# methode du bot si elle existe (fixtures comprises), sinon le helper
# qualifie. Fail-closed de bout en bout : pas de message dans le ctx, user
# inconnu, non authentifie, ou niveau insuffisant = refus.
# mb601-B1: persistance KV par plugin — LE BOT ecrit, jamais le script.
# Fichier <DATA_DIR>/<key>.json (DATA_DIR = conf plugins.DATA_DIR, defaut
# 'plugin-data' relatif au CWD du bot, cree 0700 a la demande). $key est le
# nom d'enregistrement deja valide (slug) : aucune traversee possible.
# Ecriture ATOMIQUE (temp + rename), re-verification de la borne 16K a
# l'ecriture (defense en profondeur apres validate_action). Lecture a
# CHAQUE dispatch (l'etat doit etre frais, contrairement a la config
# snapshotee) ; un fichier invalide est journalise et ignore — jamais un
# die sur le chemin d'un dispatch. Deux dispatchs concurrents : dernier
# ecrit gagne, documente au cookbook.
sub _plugin_storage_log {
    my ($self, $level, $message) = @_;
    eval { $self->{bot}{logger}->log($level, $message) };
    return;
}

sub _plugin_data_dir {
    my ($self, %opts) = @_;

    my $dir = eval { $self->{bot}{conf}->get('plugins.DATA_DIR') };
    $dir = 'plugin-data' unless defined $dir && length $dir && !ref($dir);

    if (-e $dir && !-d $dir) {
        return (undef, "plugin data path '$dir' exists but is not a directory");
    }
    return ($dir, undef) if -d $dir;

    # mb602-B1: reads and .plugins info are genuinely read-only. The
    # directory is created only when a store action needs to write.
    return (undef, undef) unless $opts{create};

    mkdir $dir, 0700
        or return (undef, "cannot create plugin data dir '$dir': $!");
    return ($dir, undef);
}

sub _plugin_data_key {
    my ($name) = @_;

    my $key = _name($name);
    return undef unless defined $key;
    return undef unless $key =~ /\A[a-z0-9][a-z0-9_-]{0,31}\z/;
    return $key;
}

sub _plugin_data_path {
    my ($self, $name, %opts) = @_;

    my $key = _plugin_data_key($name);
    return (undef, 'invalid plugin storage name') unless defined $key;

    my ($dir, $err) = $self->_plugin_data_dir(create => ($opts{create} ? 1 : 0));
    return (undef, $err) unless defined $dir;
    return (File::Spec->catfile($dir, "$key.json"), undef);
}

sub _validate_plugin_data_object {
    my ($obj) = @_;

    my $loaded = eval { require Mediabot::ScriptActionRunner; 1 };
    return (0, 'storage validator unavailable') unless $loaded;
    return Mediabot::ScriptActionRunner::validate_storage_object($obj);
}

sub _mark_plugin_storage_invalid {
    my ($self, $key) = @_;
    return unless defined $key;
    _pm_metric($self->{bot}, 'mediabot_plugin_storage_read_invalid_total',
        { plugin => $key });
    # mb605-B1: a rejected file is not a current usable document. Reset the
    # gauge instead of leaving a stale pre-corruption value in Prometheus.
    _pm_gauge($self->{bot}, 'mediabot_plugin_storage_bytes', 0,
        { plugin => $key });
    return;
}

sub _read_plugin_data {
    my ($self, $name) = @_;

    my $key = _plugin_data_key($name);
    return undef unless defined $key;

    my ($path, $path_err) = $self->_plugin_data_path($key);
    if (defined $path_err && length $path_err) {
        $self->_plugin_storage_log(2,
            "PluginManager: cannot resolve storage for '$key': $path_err");
        return undef;
    }
    unless (defined $path && -f $path) {
        # mb605-B1: initialize/reconcile the gauge after restart and after a
        # missing file. A gauge called storage_bytes must describe NOW.
        _pm_gauge($self->{bot}, 'mediabot_plugin_storage_bytes', 0,
            { plugin => $key });
        return undef;
    }

    # A storage file is bot-owned state, never a redirect to another file.
    if (-l $path) {
        $self->_plugin_storage_log(1,
            "PluginManager: ignoring symlink storage file for '$key'");
        $self->_mark_plugin_storage_invalid($key);
        return undef;
    }

    open my $fh, '<:raw', $path or do {
        $self->_plugin_storage_log(2,
            "PluginManager: cannot read storage file for '$key': $!");
        return undef;
    };
    local $/;
    my $raw = <$fh>;
    close $fh;

    unless (defined $raw && length($raw) <= 16384 + 1024) {
        $self->_plugin_storage_log(2,
            "PluginManager: ignoring oversized storage file for '$key'");
        $self->_mark_plugin_storage_invalid($key);
        return undef;
    }

    my $obj = eval { JSON::PP->new->decode($raw) };
    my ($valid, $why) = _validate_plugin_data_object($obj);
    unless ($valid) {
        $self->_plugin_storage_log(2,
            "PluginManager: ignoring invalid storage file for '$key': "
            . _plugin_error_text($why, 'invalid storage object'));
        # mb604-B1: un fichier local abime n'est plus seulement une ligne de
        # journal — il devient une serie visible dans Grafana.
        $self->_mark_plugin_storage_invalid($key);
        return undef;
    }

    # mb605-B1: after a restart there has been no store call yet, but the
    # existing valid document is still current state and must seed the gauge.
    _pm_gauge($self->{bot}, 'mediabot_plugin_storage_bytes', length($raw),
        { plugin => $key });
    return $obj;
}

sub _store_plugin_data {
    my ($self, $name, $obj) = @_;

    my $key = _plugin_data_key($name);
    return (0, 'invalid plugin storage name') unless defined $key;

    # mb602-B1: repeat the COMPLETE storage contract at the disk boundary,
    # not only the 16 KiB check. This protects direct/internal sink callers
    # and keeps malformed local state out of future dispatch envelopes.
    my ($valid, $why) = _validate_plugin_data_object($obj);
    return (0, $why) unless $valid;

    # Preserve historical ASCII/Latin-1 bytes, but escape wider code points.
    # Raw print would otherwise UTF-8-encode the whole document while the
    # existing byte-oriented reader decodes it as Latin-1, corrupting text.
    my $json = eval { JSON::PP->new->canonical->latin1->encode($obj) };
    return (0, 'storage object is not JSON-serializable') unless defined $json;

    my ($path, $err) = $self->_plugin_data_path($key, create => 1);
    return (0, $err) unless defined $path;

    my $tmp = "$path.tmp.$$";
    open my $fh, '>:raw', $tmp or return (0, "cannot write '$tmp': $!");
    unless (chmod 0600, $tmp) {
        my $chmod_err = $!;
        close $fh;
        unlink $tmp;
        return (0, "cannot chmod '$tmp': $chmod_err");
    }

    unless (print {$fh} $json) {
        my $write_err = $!;
        close $fh;
        unlink $tmp;
        return (0, "cannot write '$tmp': $write_err");
    }
    close $fh or do { unlink $tmp; return (0, "cannot close '$tmp': $!") };
    rename $tmp, $path
        or do { unlink $tmp; return (0, "cannot rename into '$path': $!") };
    # mb604-B1: une ecriture reussie = un compteur et la TAILLE COURANTE du
    # document (gauge : la valeur remplace la precedente, comme le document).
    _pm_metric($self->{bot}, 'mediabot_plugin_store_total', { plugin => $key });
    _pm_gauge($self->{bot}, 'mediabot_plugin_storage_bytes',
        length($json), { plugin => $key });
    return (1, undef);
}

sub plugin_data_info {
    my ($self, $name) = @_;

    my $key = _plugin_data_key($name);
    return (undef, 'invalid plugin storage name') unless defined $key;

    my ($path, $err) = $self->_plugin_data_path($key);
    return (undef, $err) if defined $err && length $err;
    return (undef, undef) unless defined $path && -f $path && !-l $path;

    my $size = -s $path;
    return ({ path => $path, size => (defined $size ? $size : 0) }, undef);
}

sub clear_plugin_data {
    my ($self, $name) = @_;

    my $key = _plugin_data_key($name);
    return (0, 0, 'invalid plugin storage name') unless defined $key;

    my ($path, $err) = $self->_plugin_data_path($key);
    return (0, 0, $err) if defined $err && length $err;
    $self->_cancel_sidecar($key);
    unless (defined $path && -f $path && !-l $path) {
        _pm_gauge($self->{bot}, 'mediabot_plugin_storage_bytes', 0,
            { plugin => $key });
        return (1, 0, undef);
    }

    if (unlink $path) {
        # mb605-B1: clear means zero bytes now, not the last value written.
        _pm_gauge($self->{bot}, 'mediabot_plugin_storage_bytes', 0,
            { plugin => $key });
        return (1, 1, undef);
    }
    return (0, 0, "cannot clear storage for '$key': $!");
}

sub clear_v3_plugin_data {
    my ($self, $name) = @_;

    return (0, 0, 'invalid API v3 package name')
        unless defined($name) && !ref($name)
            && $name =~ /\A[a-z0-9][a-z0-9-]{0,47}\z/;

    # The repository boundary deliberately hides its on-disk namespace from
    # plugins and operators. Derive the same bounded key used by RuntimeV3 so
    # short and hashed package names are cleared through one exact path.
    my $directory = eval { $self->{bot}{conf}->get('plugins.DATA_DIR') };
    $directory = 'plugin-data' unless defined($directory) && !ref($directory) && length($directory);
    require Mediabot::Plugin::ChannelRepositoryV3;
    my $collections = eval { Mediabot::Plugin::ChannelRepositoryV3->clear_plugin(
        directory => $directory, plugin => $name) };
    return (0, 0, 'cannot clear channel collections') if $@;
    my ($ok, $cleared, $error) = $self->clear_plugin_data(_v3_storage_key($name));
    return ($ok, ($collections || $cleared) ? 1 : 0, $error);
}

# mb604-B1: un refus d'ecriture doit dire POURQUOI, en cardinalite bornee.
# Les refus naissent a deux endroits : au PLAN (bornes du contrat, avant
# toute application) et a l'APPLICATION (gate fermee, second store, panne
# du sink). On les ramene a un petit vocabulaire fixe — un label libre
# tire du message d'erreur ferait exploser les series Prometheus.
sub _store_rejection_reason {
    my ($text) = @_;
    $text = '' unless defined $text && !ref($text);
    return 'too_large'      if $text =~ /exceeds \d+ bytes/;
    return 'too_deep'       if $text =~ /deeper than/;
    return 'too_many_keys'  if $text =~ /more than \d+ keys|longer than \d+ items/;
    return 'key_too_long'   if $text =~ /key longer than/;
    return 'not_an_object'  if $text =~ /must be an object|unsupported reference|not JSON-serializable|not a plain scalar/;
    return 'duplicate'      if $text =~ /only one store action/;
    return 'no_sink'        if $text =~ /require allow_store/;
    return 'invalid_name'   if $text =~ /invalid plugin storage name/;
    return 'write_failed'   if $text =~ /cannot (?:write|close|rename|create|chmod)/;
    return 'other';
}

sub _pm_store_rejections {
    my ($bot, $key, $plan) = @_;
    return unless ref($plan) eq 'HASH';

    # mb605-B1: observability is never allowed to change dispatch semantics.
    # A legacy/custom action runner may return malformed diagnostic fields;
    # inspect only real arrays and keep the collector itself fail-safe.
    my $errors = ref($plan->{errors}) eq 'ARRAY' ? $plan->{errors} : [];
    for my $err (@$errors) {
        my $text = ref($err) eq 'HASH' ? ($err->{error} // '')
                 : !ref($err)          ? ($err // '')
                 :                       '';
        next unless length($text) && $text =~ /store action rejected/;
        _pm_metric($bot, 'mediabot_plugin_store_rejected_total',
            { plugin => $key, reason => _store_rejection_reason($text) });
    }

    my $apply_errors = ref($plan->{apply_errors}) eq 'ARRAY'
        ? $plan->{apply_errors} : [];
    for my $err (@$apply_errors) {
        next unless ref($err) eq 'HASH' && ($err->{type} // '') eq 'store';
        _pm_metric($bot, 'mediabot_plugin_store_rejected_total',
            { plugin => $key, reason => _store_rejection_reason($err->{error}) });
    }
    return;
}

# mb604-B1: pose d'une gauge best-effort — meme discipline que _pm_metric
# (sans metrics, le dispatch est inchange et rien ne meurt).
sub _pm_gauge {
    my ($bot, $name, $value, $labels) = @_;
    return unless $bot;
    my $metrics = eval { $bot->{metrics} } or return;
    return unless eval { $metrics->can('set') };
    eval { $metrics->set($name, $value, $labels) };
    return;
}

# mb598-B1: increment de metrique best-effort — jamais un die, jamais un
# prerequis : sans objet metrics (fixtures, conf sans exporter) le dispatch
# continue exactement comme avant.
sub _pm_metric {
    my ($bot, $name, $labels) = @_;
    my $metrics = eval { $bot->{metrics} };
    return unless $metrics && eval { $metrics->can('inc') };
    eval { $metrics->inc($name, $labels) };
    return;
}

sub _plugin_command_authorized {
    my ($bot, $ctx, $required) = @_;

    return 1 if !defined($required) || $required eq '0';

    my $message = eval { $ctx->message };
    return (0, 'no message context') unless $message;

    my $user = eval { Mediabot::Helpers::get_user_from_message($bot, $message) };
    return (0, 'unknown user') unless $user;
    return (0, 'not authenticated')
        unless eval { $user->is_authenticated };

    my $ok = eval {
        $bot->can('checkUserLevel')
            ? $bot->checkUserLevel($user->level, $required)
            : Mediabot::Helpers::checkUserLevel($bot, $user->level, $required);
    };
    return (0, "requires $required level") unless $ok;
    return 1;
}

sub _mount_manifest_commands {
    my ($self, $key, $entry) = @_;

    my $manifest = $entry->{manifest};
    return 1 unless $manifest && ref($manifest->{commands}) eq 'HASH'
                 && %{ $manifest->{commands} };
    my $registry = $self->_command_registry;
    die "PluginManager: cannot mount commands for plugin '$key': command registry unavailable\n"
        unless $registry;

    my $object = $entry->{object};
    my $kind   = $entry->{metadata}{kind} // 'module';
    if ($kind ne 'script') {
        die "PluginManager: plugin '$key' commands require a registered object\n"
            unless blessed($object);
    }
    my @mounted;
    for my $cmd (sort keys %{ $manifest->{commands} }) {
        my $spec   = $manifest->{commands}{$cmd};
        my $method = "command_$cmd";
        my $ok = eval {
            $registry->register_command(
                name        => $cmd,
                source      => 'public',
                plugin      => $key,
                level       => $spec->{level},
                description => $spec->{help},
                handler     => sub {
                    my ($ctx) = @_;
                    unless ($self->is_enabled($key)) {
                        # plugin disable : la commande se tait, tracee bas.
                        eval { $self->{bot}{logger}->log(4,
                            "plugin '$key' disabled — command '$cmd' ignored") };
                        return;
                    }
                    # mb589-B1: pont d'autorisation — verifie a CHAQUE
                    # dispatch, jamais fige au montage.
                    my ($authorized, $deny) =
                        _plugin_command_authorized($self->{bot}, $ctx, $spec->{level});
                    unless ($authorized) {
                        _pm_metric($self->{bot},
                            'mediabot_plugin_command_denied_total',
                            { plugin => $key, command => $cmd });
                        my $nick = eval { $ctx->nick } // '';
                        eval { $self->{bot}{logger}->log(3,
                            "plugin '$key' command '$cmd' denied: $deny") };
                        eval { Mediabot::Helpers::botNotice($self->{bot}, $nick,
                            "Access denied: '$cmd' requires $spec->{level} level.") }
                            if length $nick && $deny ne 'no message context';
                        return;
                    }
                    _pm_metric($self->{bot}, 'mediabot_plugin_command_total',
                        { plugin => $key, command => $cmd });
                    # mb590-B1: un plugin SCRIPT dispatche vers le protocole
                    # mediabot-script-v1 existant (run hors process + actions
                    # appliquees par ScriptActionRunner) ; un module appelle
                    # sa methode in-process comme depuis mb587.
                    return $kind eq 'script'
                        ? $self->_dispatch_script_command($key, $entry, $cmd, $ctx)
                        : $object->$method($ctx);
                },
            );
            1;
        };
        unless ($ok) {
            my $err = _plugin_error_text($@, 'register_command failed');
            $registry->unregister_command($_, 'public') for @mounted;
            die "PluginManager: mounting command '$cmd' for plugin '$key' failed: $err\n";
        }
        push @mounted, $cmd;
    }
    $entry->{mounted_commands} = \@mounted;
    return 1;
}

# MB742: mount API v3 commands through the authoritative CommandRegistry.
# The core authorizes the raw Mediabot::Context, then replaces it with a
# bounded InvocationV3. The plugin receives neither the bot, message object,
# socket nor database handle; output crosses capability-checked sinks only.
sub _v3_command_policy {
    my ($self, $key, $entry, $ctx, $command, $channel, $level) = @_;
    return (undef, 'disabled') unless $self->is_enabled($key);
    my $policy = $self->_v3_policy_for_entry($entry, $channel);
    return (undef, 'off') if $policy->{mode} eq 'off';
    my ($allowed) = _plugin_command_authorized($self->{bot}, $ctx, $level);
    return (undef, 'denied') unless $allowed;
    return (undef, 'quarantined') if $self->_v3_resource_quarantined($key,
        kind => 'command', resource => $command, channel => $policy->{channel});
    return ($policy, '');
}

sub migrated_command_help {
    my ($self, $ctx, $command) = @_;
    my $registry = $self->_command_registry or return;
    my $mounted = $registry->command_for($command, 'public') or return;
    return unless ($mounted->{metadata}{migration} // '') eq 'legacy-public-fallback';
    my $key = $mounted->{plugin};
    my $entry = $self->plugin($key) or return;
    my ($policy) = $self->_v3_command_policy(
        $key, $entry, $ctx, $mounted->{name}, $ctx->channel, $mounted->{level});
    return unless $policy && $policy->{mode} eq 'on';
    return $mounted;
}

sub _mount_v3_commands {
    my ($self, $key, $entry) = @_;

    my $manifest = $entry->{manifest};
    die "PluginManager: API v3 manifest missing for '$key'\n"
        unless ref($manifest) eq 'HASH' && ($manifest->{api} // 0) == 3;
    return 1 unless ref($manifest->{commands}) eq 'HASH'
        && %{ $manifest->{commands} };

    my $registry = $self->_command_registry;
    die "PluginManager: cannot mount API v3 commands for '$key': command registry unavailable\n"
        unless $registry;
    my $object = $entry->{object};
    die "PluginManager: API v3 plugin '$key' has no object\n"
        unless blessed($object);
    my $plugin_context = $entry->{metadata}{plugin_context};
    die "PluginManager: API v3 plugin '$key' has no PluginContext\n"
        unless blessed($plugin_context)
            && $plugin_context->isa('Mediabot::PluginContext');

    require Mediabot::Plugin::InvocationV3;
    my $external = $entry->{metadata}{external_script};
    my @mounted;
    for my $command (sort keys %{ $manifest->{commands} }) {
        my $spec = $manifest->{commands}{$command};
        my $source = $spec->{source};
        my $method = $spec->{handler};
        my $migration = $spec->{migration} // '';
        my $previous;
        my $fallback_handler;
        my $registration;
        my $ok = eval {
            if ($migration eq 'legacy-public-fallback') {
                $previous = $registry->command_for($command, $source);
                die "migration target is not a registry-native migratable public built-in\n"
                    unless $previous
                        && ($previous->{metadata}{builtin} // 0)
                        && ($previous->{metadata}{dispatch} // '') eq 'registry'
                        && ($previous->{metadata}{migration_fallback} // 0)
                        && ref($previous->{handler}) eq 'CODE'
                        && !defined($previous->{plugin});
                $fallback_handler = $previous->{handler};
            }
            $registration = $registry->register_command(
                name        => $command,
                source      => $source,
                aliases     => ($spec->{aliases} || []),
                plugin      => $key,
                level       => $spec->{level},
                description => $spec->{help},
                metadata    => {
                    api       => 3,
                    dispatch  => 'plugin-v3',
                    ($migration ? (migration => $migration) : ()),
                },
                replace     => $migration ? 1 : 0,
                handler     => sub {
                    my ($ctx) = @_;
                    return unless $self->_v3_entry_is_current($key, $entry);
                    return if $external && eval { $ctx->is_private };
                    my $fallback = $migration && $fallback_handler
                        ? sub { $fallback_handler->($ctx) } : undef;
                    my $channel = scalar(eval { $ctx->channel });
                    my ($policy, $reason) = $self->_v3_command_policy(
                        $key, $entry, $ctx, $command, $channel, $spec->{level});
                    unless ($policy) {
                        _pm_metric($self->{bot}, 'mediabot_plugin_command_denied_total',
                            { plugin => $key, command => $command }) if $reason eq 'denied';
                        $self->_v3_quarantine_blocked($key, 'command') if $reason eq 'quarantined';
                        return $fallback ? $fallback->() : undef;
                    }

                    my $policy_epoch = $external ? _v3_policy_epoch($entry, $channel) : undef;
                    my $delivery = $external ? capture_delivery_context($self->{bot}, $channel) : undef;
                    my $scope_current = sub {
                        return 0 unless $self->_v3_entry_is_current($key, $entry);
                        return 0 unless $self->is_enabled($key);
                        return 0 if $external
                            && (!_v3_policy_epoch_current($entry, $channel, $policy_epoch)
                                || !delivery_context_current($self->{bot}, $delivery));
                        my $current = $self->_v3_policy_for_entry($entry, $channel);
                        return 0 if $self->_v3_resource_quarantined($key,
                            kind => 'command', resource => $command,
                            channel => $current->{channel});
                        return $current->{mode} eq $policy->{mode} ? 1 : 0;
                    };
                    my $args = eval { $ctx->args };
                    my $invocation = Mediabot::Plugin::InvocationV3->new(
                        nick       => scalar(eval { $ctx->nick }),
                        channel    => $channel,
                        command    => $command,
                        args       => (ref($args) eq 'ARRAY' ? $args : []),
                        source     => $source,
                        is_private => scalar(eval { $ctx->is_private }) ? 1 : 0,
                        authority  => $plugin_context,
                        activation => $policy->{mode},
                        config     => $policy->{config},
                        principal  => $self->_v3_principal_from_context(
                            $ctx, $channel),
                        origin_token => $self->{v3_invocation_authority},
                        output_guard => $scope_current,
                        reply_sink => sub { $ctx->reply($_[0]) },
                        notice_sink => sub { $ctx->reply_private($_[0]) },
                    );
                    _pm_metric($self->{bot}, 'mediabot_plugin_command_total',
                        { plugin => $key, command => $command });
                    _pm_metric($self->{bot}, 'mediabot_plugin_v3_observe_total',
                        { plugin => $key, kind => 'command' })
                        if $policy->{mode} eq 'observe';
                    if ($external) {
                        if (exists $spec->{http_get}) {
                            return $self->_dispatch_v3_http_script($key, $entry,
                                $invocation, $method, $spec->{http_get}, $scope_current);
                        }
                        return $self->_dispatch_v3_script($key, $entry, $invocation, $method);
                    }
                    my ($called, $result);
                    $called = eval {
                        $result = $object->$method($plugin_context, $invocation);
                        1;
                    };
                    unless ($called) {
                        my $error = _plugin_error_text(
                            $@, 'API v3 command failed');
                        $self->_v3_handler_failed($key, 'command', $command, $channel, $error);
                        return $fallback ? $fallback->() : undef
                            if $policy->{mode} eq 'observe';
                        return;
                    }
                    $self->_record_v3_success($key,
                        kind => 'command', resource => $command,
                        channel => $channel);
                    return $fallback->()
                        if $fallback && $policy->{mode} eq 'observe';
                    return $result;
                },
            );
            1;
        };
        unless ($ok) {
            my $error = _plugin_error_text($@, 'register_command failed');
            for my $mounted (reverse @mounted) {
                _unmount_command_registration($registry, $mounted);
            }
            die "PluginManager: mounting API v3 command '$command' for '$key' failed: $error\n";
        }
        push @mounted, {
            name => $command, source => $source,
            registration => $registration,
            ($previous ? (restore => $previous) : ()),
        };
    }
    $entry->{mounted_commands} = \@mounted;
    return 1;
}

sub _v3_handler_failed {
    my ($self, $key, $kind, $resource, $channel, $error, $reason) = @_;
    $self->_record_v3_failure($key, kind => $kind, resource => $resource,
        channel => $channel, error => $error, reason => $reason);
    _pm_metric($self->{bot}, 'mediabot_plugin_v3_failure_total',
        { plugin => $key, kind => $kind });
    eval { $self->{bot}{logger}->log(1,
        "plugin '$key' API v3 $kind '$resource' failed: $error") };
}

# These messages are generated by ScriptProcessV3 and ScriptCommandV3, not by
# the child. Keep only the corresponding category in operator reports.
my %v3_script_failure_reason = (
    'script dispatcher signature mismatch; restart Mediabot' => 'dispatcher_mismatch',
    'script could not start'                 => 'script_start_failed',
    'script process failed'                  => 'script_process_failed',
    'script timed out'                       => 'script_timeout',
    'script input failed'                    => 'script_input_failed',
    'script output failed'                   => 'script_output_failed',
    'script output exceeds the byte limit'   => 'script_output_limit',
    'script returned an invalid or failed response' => 'invalid_script_response',
    'script actions were refused or failed'  => 'script_actions_refused',
);

sub _dispatch_v3_script {
    my ($self, $key, $entry, $invocation, $handler, $event, $http) = @_;
    my $kind = $event ? 'event' : 'command';
    my $resource = $event ? $event->name : $invocation->command;
    my $channel = $invocation->channel;
    my $complete = sub {
        my ($error) = @_;
        return unless $self->_v3_entry_is_current($key, $entry) && $entry->{enabled};
        if ($error) {
            my $reason = $v3_script_failure_reason{$error} // 'dispatch_failed';
            $self->_v3_handler_failed($key, $kind, $resource, $channel, $error, $reason);
        } else {
            $self->_record_v3_success($key, kind => $kind, resource => $resource,
                channel => $channel);
        }
    };
    my $admission;
    my $called = eval {
        $admission = $entry->{object}->dispatch($self->v3_runtime->script_processes,
            $entry->{metadata}{plugin_context}, $invocation, $handler, $event, $complete, $http);
        1;
    };
    if (!$called) {
        $complete->(_plugin_error_text($@, 'API v3 script dispatch failed'));
    } elsif ($admission ne 'accepted') {
        _pm_metric($self->{bot}, 'mediabot_plugin_v3_script_admission_refused_total',
            { plugin => $key, reason => $admission });
    }
    return;
}

sub _dispatch_v3_http_script {
    my ($self, $key, $entry, $invocation, $handler, $url, $scope_current) = @_;
    my $context = $entry->{metadata}{plugin_context};
    my %scope = (kind => 'http_callback', resource => 'callback',
        channel => $invocation->channel);
    my $completed;
    my $finish = sub {
        my ($response, $error) = @_;
        return if $completed++ || !$scope_current->();
        if ($self->_v3_resource_quarantined($key, %scope)) {
            $self->_v3_quarantine_blocked($key, 'http_callback');
            $response = undef;
            $error = 'quarantined';
        }
        my $http = $response && $response->ok
            ? {ok => 1, status => $response->status, body => $response->body}
            : {ok => 0, status => ($response ? $response->status : 0),
                error => $error // 'request_failed'};
        $self->_dispatch_v3_script($key, $entry, $invocation, $handler, undef, $http);
        return;
    };
    return $finish->(undef, 'not_granted') unless $context->has_capability('http.fetch');
    return $finish->(undef, 'quarantined') if $self->_v3_resource_quarantined($key, %scope);

    # The canonical manifest supplies the entire URL. IRC arguments and script
    # output do not participate in this GET. The native service owns the worker.
    my $admission = eval {
        $self->v3_http_service->fetch($key,
            {url => $url, max_bytes => 2048}, $finish);
    };
    $finish->(undef, 'request_failed') unless $admission && $admission->{accepted};
    return;
}

sub _dispatch_v3_script_event {
    my ($self, $key, $entry, $event, $handler, $delivery, $epoch) = @_;
    my $bot = $self->{bot};
    return unless delivery_context_current($bot, $delivery);
    require Mediabot::Plugin::InvocationV3;
    my $channel = $event->policy_channel;
    my $nick = $event->get('nick');
    my $invocation = Mediabot::Plugin::InvocationV3->new(
        nick => $nick, channel => $channel, command => $event->name, source => 'event',
        authority => $entry->{metadata}{plugin_context},
        activation => $event->activation_mode, config => $event->config,
        output_guard => sub {
            return 0 unless $self->_v3_entry_is_current($key, $entry) && $entry->{enabled}
                && _v3_policy_epoch_current($entry, $channel, $epoch)
                && delivery_context_current($bot, $delivery);
            return 0 if $self->_v3_resource_quarantined($key, kind => 'event',
                resource => $event->name, channel => $channel);
            return $self->_v3_policy_for_entry($entry, $channel)->{mode} eq 'on';
        },
        reply_sink => sub { $self->_v3_channel_message($channel, $_[0]) },
        notice_sink => sub { $bot->botNotice($nick, $_[0]) },
    );
    return $self->_dispatch_v3_script($key, $entry, $invocation, $handler, $event);
}

# MB743: API v3 events are translated from the existing EventBus into a
# versioned, copied envelope. Delivery is deferred through a bounded queue so
# one plugin cannot recursively consume an unbounded event burst. The queue is
# owned by the plugin entry and is cleared before disable/unload.
sub _v3_monotonic_now {
    require Time::HiRes;
    return Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC());
}

sub _v3_external_nick_matches {
    my ($nick, $raw) = @_;
    return defined($nick) && defined($raw) && !ref($raw) && $nick eq $raw
        && $nick !~ /\A[#&+!]/ && $nick =~ /\A[^\s\x00-\x1f\x7f,:!*?@]+\z/;
}

sub _mount_v3_events {
    my ($self, $key, $entry) = @_;

    my $manifest = $entry->{manifest};
    my $events = ref($manifest) eq 'HASH' ? $manifest->{events} : undef;
    $entry->{event_listeners} = [];
    return 1 unless ref($events) eq 'ARRAY' && @$events;

    my $context = $entry->{metadata}{plugin_context};
    return 1 unless $context
        && $context->has_capability('events.subscribe');

    my $bot = $self->{bot};
    my $bus = $bot && eval { $bot->can('events') }
        ? eval { $bot->events } : undef;
    die "PluginManager: cannot mount API v3 events for '$key': event bus unavailable\n"
        unless $bus && eval { $bus->can('on') && $bus->can('off') };

    my $loop = $bot && eval { $bot->can('getLoop') }
        ? eval { $bot->getLoop } : eval { $bot->{loop} };
    die "PluginManager: cannot mount API v3 events for '$key': deferred loop unavailable\n"
        unless $loop && eval { $loop->can('later') };

    require Mediabot::Plugin::EventCatalogV3;
    require Mediabot::Plugin::EventQueueV3;

    my $object = $entry->{object};
    my $external = $entry->{metadata}{external_script};
    my $queue = Mediabot::Plugin::EventQueueV3->new(
        max_pending => 32,
        batch_size  => 8,
        defer       => sub { $loop->later($_[0]) },
        dispatch    => sub {
            my ($item) = @_;
            return unless $self->_v3_entry_is_current($key, $entry);
            return unless $self->is_enabled($key);
            # A queued event cannot run under a later operator policy.
            return if $external
                && !_v3_policy_epoch_current($entry, $item->{channel}, $item->{policy_epoch});
            my $policy = $self->_v3_policy_for_entry(
                $entry, $item->{channel});
            return if $policy->{mode} eq 'off';
            my $event_name = eval { $item->{envelope}->name } // 'unknown';
            if ($self->_v3_resource_quarantined($key,
                    kind => 'event', resource => $event_name,
                    channel => $policy->{channel})) {
                $self->_v3_quarantine_blocked($key, 'event');
                return;
            }
            my $method = $item->{method};
            my $scoped = $item->{envelope}->with_policy(
                channel => $policy->{channel},
                mode    => $policy->{mode},
                config  => $policy->{config},
            );
            _pm_metric($bot, 'mediabot_plugin_v3_observe_total',
                { plugin => $key, kind => 'event' })
                if $policy->{mode} eq 'observe';
            return if $policy->{mode} eq 'on' && $item->{word_invocation}
                && !$item->{word_invocation}->output_allowed;
            return $self->_dispatch_v3_script_event($key, $entry, $scoped, $method,
                $item->{delivery}, $item->{policy_epoch})
                if $external;
            my $result = $item->{word_invocation}
                ? $object->$method($context, $scoped, $item->{word_invocation})
                : $object->$method($context, $scoped);
            $self->_record_v3_success($key,
                kind => 'event', resource => $event_name,
                channel => $policy->{channel});
            return $result;
        },
        on_drop     => sub {
            my ($item) = @_;
            my $name = eval { $item->{envelope}->name } // 'unknown';
            _pm_metric($bot, 'mediabot_plugin_v3_event_dropped_total',
                { plugin => $key, event => $name });
            eval { $bot->{logger}->log(2,
                "plugin '$key' API v3 event '$name' dropped by backpressure") };
        },
        on_error    => sub {
            my ($item, $error) = @_;
            my $name = eval { $item->{envelope}->name } // 'unknown';
            my $clean = _plugin_error_text($error, 'API v3 event failed');
            $self->_v3_handler_failed($key, 'event', $name, $item->{channel}, $clean);
        },
    );

    my @subscribed;
    for my $spec (@$events) {
        my ($name, $version, $method) =
            @$spec{qw(name version handler)};
        my $bus_event = Mediabot::Plugin::EventCatalogV3->bus_event(
            $name, $version);
        my $external_fields = $external
            ? Mediabot::Plugin::EventCatalogV3->external_fields($name, $version) : undef;
        my $listener = eval {
            $bus->on($bus_event, sub {
                my ($raw) = @_;
                return unless $self->_v3_entry_is_current($key, $entry);
                return unless $self->is_enabled($key);
                return unless $context->has_capability('events.subscribe');
                my $envelope = Mediabot::Plugin::EventCatalogV3->envelope(
                    $name, $version, $raw);
                my $event_channel = $envelope->get('channel');
                if ($external) {
                    # The bot's own departure or involvement in a KICK
                    # should not trigger an external response.
                    return 0 if $envelope->get('is_self')
                        && ($name eq 'irc.channel.part' || $name eq 'irc.channel.kick');
                    return 0 unless ref($raw) eq 'HASH'
                        && defined($event_channel) && $event_channel =~ /\A#[^\s,:\x00-\x1f\x7f]{1,79}\z/
                        && $event_channel eq $raw->{channel}
                        && _v3_external_nick_matches($envelope->get('nick'), $raw->{nick});
                    return 0 if grep { !defined($envelope->get($_)) } @$external_fields;
                    return 0 if $name eq 'irc.channel.kick'
                        && !_v3_external_nick_matches($envelope->get('kicked'), $raw->{kicked});
                }
                my @policies;
                if (defined($event_channel) && !ref($event_channel)
                    && length($event_channel)) {
                    my $policy = $self->_v3_policy_for_entry(
                        $entry, $event_channel);
                    @policies = ($policy) unless $policy->{mode} eq 'off';
                }
                else {
                    @policies = $self->_v3_active_policies($entry);
                }

                my $accepted = 0;
                for my $policy (@policies) {
                    my $word_invocation;
                    if ($name eq 'irc.channel.word') {
                        # Only this event receives a scoped reply/principal facade.
                        # Authentication comes from the native Context, never data fields.
                        # A first lookup must reuse the epoch already captured by
                        # this invocation, including on a restored channel.
                        my $serial = _v3_policy_epoch($entry, $policy->{channel});
                        $word_invocation = Mediabot::Plugin::InvocationV3->new(
                            nick => $envelope->get('nick'), channel => $policy->{channel},
                            command => $name, source => 'event', args => [],
                            observed_at => _v3_monotonic_now(),
                            principal => $self->_v3_principal_from_context($raw, $policy->{channel}),
                            authority => $context, activation => $policy->{mode}, config => $policy->{config},
                            origin_token => $self->{v3_invocation_authority},
                            output_guard => sub {
                                return 0 unless $self->_v3_entry_is_current($key, $entry) && $entry->{enabled};
                                return 0 unless _v3_policy_epoch_current($entry, $policy->{channel}, $serial);
                                return 0 if $self->_v3_resource_quarantined($key, kind => 'event',
                                    resource => $name, channel => $policy->{channel});
                                return $self->_v3_policy_for_entry($entry, $policy->{channel})->{mode} eq 'on';
                            },
                            reply_sink => sub { $self->_v3_channel_message($policy->{channel}, $_[0]) },
                            notice_sink => sub { $raw->reply_private($_[0]) },
                        );
                    }
                    my $queued = $queue->enqueue({
                        word_invocation => $word_invocation,
                        method   => $method,
                        envelope => $envelope,
                        channel  => $policy->{channel},
                        ($external ? (
                            delivery     => capture_delivery_context($bot, $event_channel),
                            policy_epoch => _v3_policy_epoch($entry, $policy->{channel}),
                        ) : ()),
                    });
                    if ($queued) {
                        $accepted++;
                        _pm_metric($bot, 'mediabot_plugin_event_total',
                            { plugin => $key, event => $name });
                    }
                }
                return $accepted;
            },
            plugin => $key,
            name   => "plugin-v3:$key:$name:v$version");
        };
        unless ($listener) {
            my $error = _plugin_error_text($@, 'event subscribe failed');
            $bus->off(@$_) for @subscribed;
            die "PluginManager: subscribing API v3 event '$name' for '$key' failed: $error\n";
        }
        push @subscribed, [ $bus_event, $listener ];
    }

    $entry->{event_queue} = $queue;
    $entry->{event_listeners} = \@subscribed;
    return 1;
}

sub _clear_v3_event_queue {
    my ($self, $entry) = @_;
    return 0 unless $entry && ref($entry->{event_queue});
    return $entry->{event_queue}->clear;
}

# MB743: declarative jobs are registered in the central Scheduler under a
# namespaced owner key. Loading reserves them but never starts them. Enable,
# disable and unload own the complete timer lifecycle.
sub _mount_v3_jobs {
    my ($self, $key, $entry) = @_;

    my $manifest = $entry->{manifest};
    my $jobs = ref($manifest) eq 'HASH' ? ($manifest->{jobs} || {}) : {};
    $entry->{mounted_jobs} = [];
    return 1 unless ref($jobs) eq 'HASH' && keys %$jobs;

    my $context = $entry->{metadata}{plugin_context};
    return 1 unless $context
        && $context->has_capability('scheduler.jobs');

    my $bot = $self->{bot};
    my $scheduler = eval { $bot->{scheduler} };
    die "PluginManager: cannot mount API v3 jobs for '$key': scheduler unavailable\n"
        unless $scheduler && eval {
            $scheduler->can('add') && $scheduler->can('start')
                && $scheduler->can('stop') && $scheduler->can('remove')
                && $scheduler->can('registration_id') && $scheduler->can('task_info')
        };

    require Mediabot::Plugin::JobInvocationV3;
    my $object = $entry->{object};
    my @mounted;
    $entry->{mounted_jobs} = \@mounted;

    for my $job (sort keys %$jobs) {
        my $spec = $jobs->{$job};
        my $task_name = "plugin.v3.$key.$job";
        my $method = $spec->{handler};
        my $interval = int($spec->{interval_seconds});
        my $first = exists($spec->{first_delay_seconds})
            ? int($spec->{first_delay_seconds}) : $interval;
        my $clock = {
            first         => $first,
            interval      => $interval,
            next_expected => undef,
            sequence      => 0,
        };

        my $owner = {name=>$job, task=>$task_name, clock=>$clock,
            scheduler_id=>refaddr($scheduler)};
        my $callback = sub {
                    return unless defined($owner->{task_id})
                        && _owns_v3_job($scheduler, $owner);
                    return unless $self->_v3_entry_is_current($key, $entry);
                    return unless $self->is_enabled($key);
                    return unless $context->has_capability('scheduler.jobs');
                    my $fired_at = time();
                    my $scheduled_at = defined($clock->{next_expected})
                        ? $clock->{next_expected} : $fired_at;
                    my $sequence = ++$clock->{sequence};
                    $clock->{next_expected} = $fired_at + $interval;
                    for my $policy ($self->_v3_active_policies($entry)) {
                        last unless $self->_v3_entry_is_current($key, $entry)
                            && $self->is_enabled($key) && _owns_v3_job($scheduler, $owner);
                        if ($self->_v3_resource_quarantined($key,
                                kind => 'job', resource => $job,
                                channel => $policy->{channel})) {
                            $self->_v3_quarantine_blocked($key, 'job');
                            next;
                        }
                        my $invocation = Mediabot::Plugin::JobInvocationV3->new(
                            name         => $job,
                            sequence     => $sequence,
                            scheduled_at => $scheduled_at,
                            fired_at     => $fired_at,
                            channel      => $policy->{channel},
                            activation   => $policy->{mode},
                            config       => $policy->{config},
                            authority    => $context,
                            output_guard => sub {
                                return 0 unless _owns_v3_job($scheduler, $owner);
                                return 0 unless $self->_v3_entry_is_current($key, $entry);
                                return 0 unless $self->is_enabled($key);
                                my $current = $self->_v3_policy_for_entry(
                                    $entry, $policy->{channel});
                                return 0 if $self->_v3_resource_quarantined(
                                    $key, kind => 'job', resource => $job,
                                    channel => $current->{channel});
                                return $current->{mode} eq 'on' ? 1 : 0;
                            },
                            channel_message_sink => sub {
                                $self->_v3_channel_message(
                                    $policy->{channel}, $_[0]);
                            },
                        );
                        _pm_metric($bot, 'mediabot_plugin_v3_job_total',
                            { plugin => $key, job => $job });
                        _pm_metric($bot, 'mediabot_plugin_v3_observe_total',
                            { plugin => $key, kind => 'job' })
                            if $policy->{mode} eq 'observe';
                        my $called = eval {
                            $object->$method($context, $invocation);
                            1;
                        };
                        unless ($called) {
                            my $error = _plugin_error_text(
                                $@, 'API v3 job failed');
                            $self->_record_v3_failure($key,
                                kind => 'job', resource => $job,
                                channel => $policy->{channel}, error => $error);
                            _pm_metric($bot, 'mediabot_plugin_v3_failure_total',
                                { plugin => $key, kind => 'job' });
                            eval { $bot->{logger}->log(1,
                                "plugin '$key' API v3 job '$job' failed for '$policy->{channel}': $error") };
                        }
                        else {
                            $self->_record_v3_success($key,
                                kind => 'job', resource => $job,
                                channel => $policy->{channel});
                        }
                    }
                    return;
                };
        my $ok = eval {
            $scheduler->add(name=>$task_name, interval=>$interval,
                first_interval=>$first, autostart=>0, cb=>$callback);
            1;
        };
        my $error = $ok ? undef : _plugin_error_text($@, 'job registration failed');
        # A throwing add may still have registered our exact callback. Capture
        # only that registration, never whatever now occupies the same name.
        my $identified = eval {
            $owner->{task_id} = $scheduler->registration_id($task_name, $callback);
            1;
        };
        push @mounted, $owner if defined $owner->{task_id};
        unless ($ok && $identified && defined $owner->{task_id}) {
            $error //= 'job registration ownership lost';
            my $cleaned = eval {$self->_remove_v3_jobs($entry); 1};
            $error .= '; job cleanup incomplete, retry unload' unless $cleaned;
            die "PluginManager: mounting API v3 job '$job' for '$key' failed: $error\n";
        }
    }

    $entry->{mounted_jobs} = \@mounted;
    return 1;
}

# Job names are reusable; only the scheduler instance and registration ID
# captured by mount authorize lifecycle changes. Unknown ownership fails closed.
sub _owns_v3_job {
    my ($scheduler, $job) = @_;
    die "PluginManager: unknown API v3 job ownership\n"
        unless defined($job->{task_id}) && defined($job->{scheduler_id})
            && refaddr($scheduler) == $job->{scheduler_id};
    my $info = $scheduler->task_info($job->{task});
    return $info && defined($info->{task_id})
        && $info->{task_id} == $job->{task_id} ? 1 : 0;
}

sub _start_v3_jobs {
    my ($self, $entry) = @_;
    return 1 unless $entry && ref($entry->{mounted_jobs}) eq 'ARRAY';
    my $scheduler = eval { $self->{bot}{scheduler} };
    return 1 unless @{ $entry->{mounted_jobs} };
    die "PluginManager: scheduler unavailable while starting API v3 jobs\n"
        unless $scheduler;

    my @started;
    for my $job (@{ $entry->{mounted_jobs} }) {
        $job->{clock}{next_expected} = time() + $job->{clock}{first}
            if ref($job->{clock}) eq 'HASH';
        unless (_owns_v3_job($scheduler, $job)
            && $scheduler->start($job->{task}) && _owns_v3_job($scheduler, $job)) {
            for my $started (reverse @started) {
                $scheduler->stop($started->{task}) if _owns_v3_job($scheduler, $started);
            }
            $_->{clock}{next_expected} = undef
                for grep { ref($_->{clock}) eq 'HASH' } @started;
            $job->{clock}{next_expected} = undef
                if ref($job->{clock}) eq 'HASH';
            die "PluginManager: failed to start API v3 job '$job->{name}'\n";
        }
        push @started, $job;
    }
    return 1;
}

sub _stop_v3_jobs {
    my ($self, $entry) = @_;
    return 1 unless $entry && ref($entry->{mounted_jobs}) eq 'ARRAY';
    return 1 unless @{ $entry->{mounted_jobs} };
    my $scheduler = eval { $self->{bot}{scheduler} }
        or die "PluginManager: scheduler unavailable while stopping API v3 jobs\n";

    my @failed;
    for my $job (reverse @{ $entry->{mounted_jobs} }) {
        if (!_owns_v3_job($scheduler, $job) || $scheduler->stop($job->{task})) {
            $job->{clock}{next_expected} = undef
                if ref($job->{clock}) eq 'HASH';
        }
        else {
            push @failed, $job->{name};
        }
    }
    die "PluginManager: failed to stop API v3 jobs: " . join(', ', @failed) . "\n"
        if @failed;
    return 1;
}

sub _remove_v3_jobs {
    my ($self, $entry) = @_;
    return 0 unless $entry && ref($entry->{mounted_jobs}) eq 'ARRAY';
    return 0 unless @{ $entry->{mounted_jobs} };
    my $scheduler = eval { $self->{bot}{scheduler} };
    unless ($scheduler) {
        $entry->{metadata}{job_cleanup_pending} = 1;
        $entry->{metadata}{job_remove_error} = 'scheduler unavailable';
        die "PluginManager: scheduler unavailable while removing API v3 jobs\n";
    }

    my ($removed, @remaining, @failed) = (0);
    for my $job (reverse @{ $entry->{mounted_jobs} }) {
        my $ok = eval {
            # A missing or superseded registration no longer belongs to us.
            if (!_owns_v3_job($scheduler, $job)) {
                1;
            }
            else {
                $scheduler->remove($job->{task});
            }
        };
        if ($ok) {
            $removed++;
        }
        else {
            # Continue cleaning other jobs, but never discard unresolved ownership.
            unshift @remaining, $job;
            push @failed, $job->{name};
        }
    }
    $entry->{mounted_jobs} = \@remaining;
    if (@failed) {
        $entry->{metadata}{job_cleanup_pending} = 1;
        my $error = 'failed to remove API v3 jobs: ' . join(', ', @failed);
        $entry->{metadata}{job_remove_error} = $error;
        die "PluginManager: $error; retry unload\n";
    }
    delete $entry->{metadata}{job_remove_error};
    return $removed;
}

# Teardown owns an exact registration, not every future use of its name.
# A vacant slot may still recover its saved built-in; a successor stays intact.
sub _unmount_command_registration {
    my ($registry, $mounted) = @_;
    if (ref($mounted->{registration})) {
        my $current = $registry->command_for($mounted->{name}, $mounted->{source});
        return 0 if $current
            && refaddr($current) != refaddr($mounted->{registration});
    }
    # register_command validates the saved aliases before replacing the slot.
    # A conflict leaves the disabled bridge callable through its native fallback.
    return _restore_command_entry($registry, $mounted->{restore}) if $mounted->{restore};
    $registry->unregister_command($mounted->{name}, $mounted->{source});
    return 1;
}

sub _unmount_entry_commands {
    my ($self, $entry) = @_;
    return 0 unless $entry && ref($entry->{mounted_commands}) eq 'ARRAY';
    my $registry = $self->_command_registry;
    return 0 unless $registry;
    my (@pending, @errors);
    for my $mounted (@{ $entry->{mounted_commands} }) {
        my $ok = eval {
            if (ref($mounted) eq 'HASH') {
                _unmount_command_registration($registry, $mounted);
            }
            else {
                $registry->unregister_command($mounted, 'public');
            }
            1;
        };
        unless ($ok) {
            my $detail = _plugin_error_text($@, 'command cleanup failed');
            my $name = ref($mounted) eq 'HASH' ? $mounted->{name} : $mounted;
            push @errors, "$name: $detail";
            push @pending, $mounted;
        }
    }
    # Completed registrations have returned to the registry. A retry no
    # longer owns them, even if somebody subsequently vacates their slot.
    $entry->{mounted_commands} = \@pending;
    die "PluginManager: command cleanup pending: " . join('; ', @errors) . "\n"
        if @errors;
    return 1;
}

# mb593-B1: abonnement des events du manifest d'un plugin SCRIPT sur
# l'EventBus. Chaque listener verifie is_enabled a CHAQUE evenement (un
# plugin disable observe en silence... c'est-a-dire pas du tout), puis
# route vers le script par le protocole v1. Les entries rendues par on()
# sont memorisees dans l'entry pour le desabonnement exact (off() par
# reference, discipline mb242) sur tout le cycle de vie — un listener
# fantome de script serait le retour des fantomes mb233. Atomicite : un
# echec d'abonnement desabonne ceux deja poses et remonte l'erreur.
sub _subscribe_manifest_events {
    my ($self, $key, $entry) = @_;

    my $manifest = $entry->{manifest};
    return 1 unless $manifest && ref($manifest->{events}) eq 'ARRAY'
                 && @{ $manifest->{events} };
    my $bus = $self->{bot} && eval { $self->{bot}->can('events') }
        ? eval { $self->{bot}->events } : undef;
    die "PluginManager: cannot subscribe events for plugin '$key': event bus unavailable\n"
        unless $bus && eval { $bus->can('on') && $bus->can('off') };

    my @subscribed;
    for my $event (@{ $manifest->{events} }) {
        my $listener = eval {
            $bus->on($event, sub {
                my ($ctx) = @_;
                return unless $self->is_enabled($key);
                _pm_metric($self->{bot}, 'mediabot_plugin_event_total',
                    { plugin => $key, event => $event });
                return $self->_dispatch_script_event($key, $entry, $event, $ctx);
            },
            plugin => $key,
            name   => "script:" . ($entry->{metadata}{script_path} // $key) . ":$event");
        };
        unless ($listener) {
            my $err = _plugin_error_text($@, 'event subscribe failed');
            $bus->off(@$_) for @subscribed;
            die "PluginManager: subscribing event '$event' for plugin '$key' failed: $err\n";
        }
        push @subscribed, [ $event, $listener ];
    }
    $entry->{event_listeners} = \@subscribed;
    return 1;
}

sub _unsubscribe_entry_events {
    my ($self, $entry) = @_;
    return 0 unless $entry && ref($entry->{event_listeners}) eq 'ARRAY';
    my $bus = $self->{bot} && eval { $self->{bot}->can('events') }
        ? eval { $self->{bot}->events } : undef;
    return 0 unless $bus;
    $bus->off(@$_) for @{ $entry->{event_listeners} };
    $entry->{event_listeners} = [];
    return 1;
}

# mb597-B1: normaliser le contexte EventBus avant la frontiere JSON.
# Les evenements de canal portent un HASH simple, mais
# public_command_observed porte un Mediabot::Context (HASH beni). L'ancien
# test ref($ctx) eq 'HASH' vidait donc completement ce dernier. On expose une
# liste blanche de champs scalaires et args (ARRAY de scalaires), puis target
# suit channel comme dans le chemin des commandes.
sub _script_event_data {
    my ($ctx) = @_;

    my %data;
    my $storage = eval { reftype($ctx) } // '';
    if ($storage eq 'HASH') {
        for my $key (qw(event_type channel target nick ident host message topic kicked is_self command
                        new_nick minute hour dow mday month year)) {
            my $value = $ctx->{$key};
            $data{$key} = "$value" if defined $value && !ref($value);
        }
        if (ref($ctx->{args}) eq 'ARRAY') {
            my @args;
            for my $value (@{ $ctx->{args} }) {
                next unless defined $value && !ref($value);
                push @args, "$value";
                last if @args >= 64;
            }
            $data{args} = \@args;
        }
    }
    elsif (blessed($ctx)) {
        for my $key (qw(channel nick command)) {
            my $value = eval { $ctx->$key() };
            $data{$key} = "$value" if defined $value && !ref($value);
        }
        my $args = eval { $ctx->args };
        if (ref($args) eq 'ARRAY') {
            my @clean;
            for my $value (@$args) {
                next unless defined $value && !ref($value);
                push @clean, "$value";
                last if @clean >= 64;
            }
            $data{args} = \@clean;
        }
    }

    $data{target} = $data{channel}
        if !defined($data{target}) && defined($data{channel});
    return \%data;
}

sub _script_result_error {
    my ($result, $eval_error) = @_;

    if (ref($result) eq 'HASH') {
        for my $container ($result,
            (ref($result->{response}) eq 'HASH' ? $result->{response} : ())) {
            for my $key (qw(error detail stage)) {
                my $value = $container->{$key};
                return _plugin_error_text($value, 'script failed')
                    if defined $value && !ref($value) && length($value);
            }
            if (ref($container->{errors}) eq 'ARRAY') {
                my @errors;
                for my $value (@{ $container->{errors} }) {
                    next unless defined $value && !ref($value) && length($value);
                    push @errors, _plugin_error_text($value, 'script failed');
                    last if @errors >= 3;
                }
                return join('; ', @errors) if @errors;
            }
        }
        return 'script timed out' if $result->{timeout};
    }
    return _plugin_error_text($eval_error, 'script failed');
}

sub _script_event_apply_error {
    my ($plan, $eval_error) = @_;

    return _plugin_error_text($eval_error, 'action apply failed')
        unless ref($plan) eq 'HASH';
    my @errors;
    if (ref($plan->{apply_errors}) eq 'ARRAY') {
        for my $item (@{ $plan->{apply_errors} }) {
            my $value = ref($item) eq 'HASH' ? $item->{error}
                      : !ref($item)          ? $item
                      :                       undef;
            next unless defined $value && length($value);
            push @errors, _plugin_error_text($value, 'action failed');
            last if @errors >= 3;
        }
    }
    return @errors ? join('; ', @errors) : 'action apply failed';
}

# Commands and events from a single sidecar share a FIFO. Build the input
# only at the head so a preceding store action is visible to the next turn.
sub _sidecar_input {
    my ($self, $key, $entry, $event, $data) = @_;
    my $st = $self->_read_plugin_data($key);
    return ($entry->{metadata}{script_path}, $event, %$data,
        (ref($entry->{plugin_config}) eq 'HASH' && %{$entry->{plugin_config}}
            ? (config => $entry->{plugin_config}) : ()),
        (defined $st ? (storage => $st) : ()));
}

sub _cancel_sidecar {
    my ($self, $key) = @_;
    my $queue = delete $self->{sidecars}{$key} or return;
    $queue->{processes}->cancel($queue);
}

sub _run_sidecar {
    my ($self, $key, $entry, $runner, $event, $data, $ctx, $finish) = @_;
    my $bot = $self->{bot};
    # Offline tools without an IRC loop retain the immediate result contract.
    unless (eval { $bot->getLoop } || eval { $bot->{loop} }) {
        my $result = eval { $runner->run_script($self->_sidecar_input($key, $entry, $event, $data)) };
        return $finish->($result, $@);
    }
    my $binding = capture_delivery_context($bot, $data->{channel});
    my $valid = sub {
        return 0 unless ($self->{plugins}{$key} // 0) == $entry && $entry->{enabled}
            && delivery_context_current($bot, $binding);
        if ($ctx) {
            my $spec = $entry->{manifest}{commands}{$data->{command}} or return 0;
            my ($allowed) = _plugin_command_authorized($bot, $ctx, $spec->{level});
            return 0 unless $allowed;
        }
        return 1;
    };
    my $processes = eval { $self->v3_runtime->script_processes }
        or return $finish->(undef, 'script process manager unavailable');
    my $queue = $self->{sidecars}{$key} ||= { processes => $processes, turns => [] };
    my $turns = $queue->{turns};
    return $finish->(undef, 'script queue full') if @$turns >= 8;
    push @$turns, { valid => $valid, finish => $finish, runner => $runner,
        input => sub { $self->_sidecar_input($key, $entry, $event, $data) } };
    $self->_start_sidecar($key, $queue) if @$turns == 1;
    return 1;
}

sub _start_sidecar {
    my ($self, $key, $queue) = @_;
    my $turn = $queue->{turns}[0];
    my $runner = $turn->{runner};
    my ($settled, $started);
    my $done = sub {
        my ($error, $stdout) = @_;
        return if $settled++ || ($self->{sidecars}{$key} // 0) != $queue;
        if ($started && eval { $turn->{valid}->() }) {
            my $response = !$error && eval { $runner->decode_script_response($stdout) };
            my $result = ref($response) eq 'HASH'
                ? {ok => $response->{ok}, response => $response, exit_code => 0}
                : {ok => 0, error => $error || 'invalid script response'};
            eval { $turn->{finish}->($result, $error); 1 } or do {
                eval { $self->{bot}{logger}->log(1, "plugin '$key' script completion failed") };
            };
        }
        return unless ($self->{sidecars}{$key} // 0) == $queue;
        shift @{$queue->{turns}};
        if (@{$queue->{turns}}) {
            $self->_start_sidecar($key, $queue);
        } else {
            delete $self->{sidecars}{$key};
        }
    };
    my $admission = eval {
        die "stale script turn\n" unless $turn->{valid}->();
        $started = 1;
        my $plan = $runner->run_dry($turn->{input}->());
        die "invalid script plan\n" if defined $runner->_validate_execution_plan_for_run($plan)
            || Mediabot::ScriptRunner::_validate_stdin_json_object($plan->{stdin});
        $queue->{processes}->start($queue, $plan, $done);
    };
    $done->('script could not start') unless ($admission // '') eq 'accepted';
}

# mb593-B1: dispatch d'un EVENEMENT vers un plugin SCRIPT. Meme protocole
# et memes gates que les commandes (apply + allow_irc seulement) ; en
# revanche PAS de notice en cas d'echec — un evenement n'a pas d'appelant
# a prevenir, l'echec va au journal et c'est tout. Le contexte transmis au
# script est une copie bornee du ctx observe (dont command/args pour
# public_command_observed).
sub _dispatch_script_event {
    my ($self, $key, $entry, $event, $ctx) = @_;

    my $bot    = $self->{bot};
    my $runner = eval { $bot->script_runner };
    my $ar     = eval { $bot->script_action_runner };
    return unless $runner && $ar;

    my $data = _script_event_data($ctx);

    return $self->_run_sidecar($key, $entry, $runner, $event, $data, undef, sub {
        $self->_finish_script_event($key, $event, $data, $ar, @_);
    });
}

sub _finish_script_event {
    my ($self, $key, $event, $data, $ar, $result, $run_error) = @_;
    my $bot = $self->{bot};
    unless (ref($result) eq 'HASH' && $result->{ok}) {
        my $why = _script_result_error($result, $run_error);
        _pm_metric($bot, 'mediabot_plugin_script_failure_total',
            { plugin => $key, kind => 'event' });
        eval { $bot->{logger}->log(1,
            "plugin '$key' script event '$event' failed: $why") };
        return;
    }

    my $context = { event => $event,
                    channel => $data->{channel}, target => $data->{target},
                    nick => $data->{nick} };
    my $plan;
    my $applied = eval {
        $plan = $ar->apply_actions($result, $context,
            apply => 1, allow_irc => 1,
            # mb601-B1: la gate store s'ouvre pour les plugins v2, le sink
            # ecrit atomiquement sous le nom du plugin.
            allow_store => 1,
            store_sink  => sub { $self->_store_plugin_data($key, $_[0]) });
        # mb604-B1: pourquoi une ecriture n'a pas eu lieu (plan ou application).
        _pm_store_rejections($bot, $key, $plan);
        1;
    };
    my $apply_error = $@;
    unless ($applied && ref($plan) eq 'HASH' && $plan->{applied_ok}) {
        my $why = !$applied
            ? _plugin_error_text($apply_error, 'action apply failed')
            : ref($plan) eq 'HASH'
                ? _script_event_apply_error($plan, $apply_error)
                : 'invalid action apply result';
        eval { $bot->{logger}->log(1,
            "plugin '$key' script event '$event' action apply failed: $why") };
        _pm_metric($bot, 'mediabot_plugin_script_failure_total',
            { plugin => $key, kind => 'event' });
        return;
    }
    return 1;
}

# mb590-B1: dispatch d'une commande de plugin SCRIPT — reutilise le chemin
# d'execution mediabot-script-v1 de bout en bout : run_script (gardes de
# chemin, langage perl/python/tcl, timeout, bornes stdout/actions du runner)
# puis apply_actions en vif avec apply+allow_irc SEULEMENT — les gates
# intrusives (topic/kick/ban) restent fermees par defaut, exactement comme
# le veut leur modele mb545/554/564.
sub _dispatch_script_command {
    my ($self, $key, $entry, $cmd, $ctx) = @_;

    my $bot    = $self->{bot};
    my $runner = eval { $bot->script_runner };
    my $ar     = eval { $bot->script_action_runner };
    my $nick    = eval { $ctx->nick }    // '';
    my $channel = eval { $ctx->channel } // '';
    unless ($runner && $ar) {
        eval { $bot->{logger}->log(1,
            "plugin '$key': script runtime unavailable for '$cmd'") };
        return;
    }

    my @args = eval { @{ $ctx->args || [] } };
    my $data = {channel => $channel, target => $channel, nick => $nick,
                command => $cmd, args => \@args};
    return $self->_run_sidecar($key, $entry, $runner, 'public_command', $data, $ctx, sub {
        $self->_finish_script_command($key, $data, $ar, @_);
    });
}

sub _finish_script_command {
    my ($self, $key, $data, $ar, $result, $run_error) = @_;
    my $bot = $self->{bot};
    my ($cmd, $nick) = @$data{qw(command nick)};
    unless (ref($result) eq 'HASH' && $result->{ok}) {
        my $why = _script_result_error($result, $run_error);
        eval { $bot->{logger}->log(1,
            "plugin '$key' script command '$cmd' failed: $why") };
        _pm_metric($bot, 'mediabot_plugin_script_failure_total',
            { plugin => $key, kind => 'command' });
        eval { Mediabot::Helpers::botNotice($bot, $nick,
            "Command '$cmd' failed (script error).") } if length $nick;
        return;
    }

    my $context = { event => 'public_command', %$data };
    my $plan;
    my $applied = eval {
        $plan = $ar->apply_actions($result, $context,
            apply => 1, allow_irc => 1,
            # mb601-B1: la gate store s'ouvre pour les plugins v2, le sink
            # ecrit atomiquement sous le nom du plugin.
            allow_store => 1,
            store_sink  => sub { $self->_store_plugin_data($key, $_[0]) });
        # mb604-B1: pourquoi une ecriture n'a pas eu lieu (plan ou application).
        _pm_store_rejections($bot, $key, $plan);
        1;
    };
    unless ($applied && ref($plan) eq 'HASH' && $plan->{applied_ok}) {
        # mb591-B3: ScriptActionRunner failures are an external contract.
        # Never assume a HASH result or HASH-shaped apply_errors: old/custom
        # runners may return a scalar, and diagnostics may be plain strings.
        my $why;
        if (!$applied) {
            $why = $@ || 'action apply failed';
        }
        elsif (ref($plan) ne 'HASH') {
            $why = 'invalid action apply result';
        }
        else {
            my @errors;
            if (ref($plan->{apply_errors}) eq 'ARRAY') {
                for my $error (@{ $plan->{apply_errors} }) {
                    my $message =
                        ref($error) eq 'HASH' ? $error->{error}
                      : !ref($error)          ? $error
                      :                        undef;
                    $message = 'action failed'
                        unless defined($message) && length($message);
                    $message =~ s/[\r\n\0]+/ /g;
                    push @errors, $message;
                }
            }
            $why = @errors ? join('; ', @errors) : 'action apply failed';
        }
        $why = 'action apply failed' unless defined($why) && length($why);
        $why =~ s/[\r\n\0]+/ /g;
        eval { $bot->{logger}->log(1,
            "plugin '$key' script command '$cmd' action apply failed: $why") };
        _pm_metric($bot, 'mediabot_plugin_script_failure_total',
            { plugin => $key, kind => 'command' });
        eval { Mediabot::Helpers::botNotice($bot, $nick,
            "Command '$cmd' completed with action errors.") } if length $nick;
        return;
    }
    return 1;
}

# mb590-B1: chargement d'un plugin SCRIPT v2 — le manifest vit dans un
# fichier SIDECAR JSON obligatoire (<script>.manifest.json a cote du
# script). Le chemin passe par validate_script_path du runner (les memes
# gardes anti-traversal que toute execution), le JSON est borne et decode
# strictement, la validation reutilise _validate_manifest (method-check
# saute, documente). L'entry porte kind=script + script_path ; montage,
# cycle de vie, autorisation et demontage sont EXACTEMENT ceux des plugins
# in-process.
our $MAX_SIDECAR_BYTES = 8192;

sub load_script_v2 {
    my ($self, $rel_path, %opts) = @_;

    die "PluginManager: script path must be a plain scalar\n"
        if !defined($rel_path) || ref($rel_path) || !length($rel_path);

    my $runner = eval { $self->{bot}->script_runner }
        or die "PluginManager: no script runner available\n";

    my ($path_ok, $path_err, $language, $full_path) =
        $runner->validate_script_path($rel_path);
    die "PluginManager: invalid script path: $path_err\n" unless $path_ok;
    die "PluginManager: unsupported script language for '$rel_path'\n"
        unless $language;
    die "PluginManager: script file not found or not regular: $rel_path\n"
        unless defined $full_path && -f $full_path;

    # Use the normalized path validated by ScriptRunner for the sidecar and
    # for later execution metadata. This avoids validating one spelling and
    # opening another one.
    $rel_path = File::Spec->abs2rel($full_path, $runner->script_dir);
    $rel_path =~ s{\\}{/}g;

    (my $base = $rel_path) =~ s{.*/}{};
    $base =~ s/\.[A-Za-z0-9]+\z//;
    my $name = $opts{name} || $base;
    my $key  = _name($name);
    die "PluginManager: missing plugin name\n" unless defined $key;
    die "PluginManager: plugin '$key' already registered\n"
        if exists $self->{plugins}{$key} && !$opts{replace};

    my $sidecar = File::Spec->catfile($runner->script_dir, $rel_path)
        . '.manifest.json';
    die "PluginManager: sidecar manifest not found: $rel_path.manifest.json\n"
        unless -f $sidecar;
    my ($sidecar_ok, $sidecar_err) = $runner->_path_within_script_dir($sidecar);
    die "PluginManager: invalid sidecar path: $sidecar_err\n"
        unless $sidecar_ok;

    my $sidecar_size = -s $sidecar;
    die "PluginManager: cannot stat sidecar manifest\n"
        unless defined $sidecar_size;
    die "PluginManager: sidecar manifest larger than $MAX_SIDECAR_BYTES bytes\n"
        if $sidecar_size > $MAX_SIDECAR_BYTES;

    open my $fh, '<:raw', $sidecar
        or die "PluginManager: cannot read sidecar: $!\n";
    my $json = '';
    while (length($json) <= $MAX_SIDECAR_BYTES) {
        my $want = $MAX_SIDECAR_BYTES + 1 - length($json);
        my $n = read($fh, my $chunk, $want);
        die "PluginManager: cannot read sidecar: $!\n" unless defined $n;
        last if $n == 0;
        $json .= $chunk;
    }
    close $fh;
    die "PluginManager: sidecar manifest larger than $MAX_SIDECAR_BYTES bytes\n"
        if length($json) > $MAX_SIDECAR_BYTES;
    my $manifest = eval { JSON::PP->new->decode($json) };
    die "PluginManager: sidecar manifest is not valid JSON: "
      . _plugin_error_text($@, 'decode failed') . "\n"
        unless ref($manifest) eq 'HASH';

    my $why = $self->_validate_manifest($rel_path, $key, $manifest,
        skip_method_check => 1, script_events_routable => 1);
    die "PluginManager: manifest rejected for $rel_path: $why\n"
        if defined $why;

    # mb600-B1: config effective = defaults du sidecar surcharges par les
    # cles plugins.<name>.<KEY> de la conf du bot. SNAPSHOT au load — meme
    # philosophie que data.config des routes v1 (mb552 : config snapshotee,
    # network frais) ; .plugins reload relit sidecar ET surcharges. Une
    # surcharge invalide (ref, >512 octets) est ignoree avec trace : la
    # conf de l'operateur ne doit jamais empecher un plugin de charger.
    my $plugin_config;
    if (ref($manifest->{config}) eq 'HASH' && %{ $manifest->{config} }) {
        my %effective = %{ $manifest->{config} };
        my $conf = eval { $self->{bot}{conf} };
        if ($conf && eval { $conf->can('get') }) {
            for my $ckey (sort keys %effective) {
                my $ov = eval { $conf->get("plugins.$key.$ckey") };
                next unless defined $ov;
                if (ref($ov) || length("$ov") > 512) {
                    eval { $self->{bot}{logger}->log(2,
                        "PluginManager: ignoring invalid override plugins.$key.$ckey") };
                    next;
                }
                $effective{$ckey} = "$ov";
            }
        }
        $plugin_config = \%effective;
    }

    my $previous_entry = ($opts{replace} && exists $self->{plugins}{$key})
        ? $self->{plugins}{$key} : undef;

    my $effective_enabled = exists $opts{enabled}
        ? ($opts{enabled} ? 1 : 0)
        : ($previous_entry ? ($previous_entry->{enabled} ? 1 : 0) : 1);

    my $entry = $self->register_plugin(
        name        => $key,
        module      => "script:$rel_path",
        object      => undef,
        version     => $manifest->{version},
        description => $opts{description} // $manifest->{description},
        enabled     => $effective_enabled,
        manifest    => $manifest,
        metadata    => { kind => 'script', script_path => $rel_path },
        plugin_config => $plugin_config,
        replace     => $opts{replace},
        defer_unregister_cleanup => 1,
        defer_command_cleanup    => 1,
    );
    $entry->{metadata}{api}  = 2;
    $entry->{metadata}{kind} = 'script';
    $entry->{metadata}{script_path} = $rel_path;

    # Transactional replace: keep the previous entry/object alive until the
    # new manifest is validated and registered, then swap the registry
    # commands. If mounting fails, restore the previous entry and commands.
    # mb593-B1: les abonnements d'evenements suivent exactement le meme
    # cycle transactionnel que les commandes montees.
    if ($previous_entry) {
        $self->_unmount_entry_commands($previous_entry);
        $self->_unsubscribe_entry_events($previous_entry);
    }

    my $mounted_ok = eval {
        $self->_mount_manifest_commands($key, $entry);
        $self->_subscribe_manifest_events($key, $entry);
        1;
    };
    unless ($mounted_ok) {
        my $mount_err = _plugin_error_text($@, 'command mount failed');
        $self->_unmount_entry_commands($entry);
        $self->_unsubscribe_entry_events($entry);

        if ($previous_entry) {
            $self->{plugins}{$key} = $previous_entry;
            my $restored = eval {
                $self->_mount_manifest_commands($key, $previous_entry);
                $self->_subscribe_manifest_events($key, $previous_entry);
                1;
            };
            unless ($restored) {
                my $rollback_err = _plugin_error_text($@, 'rollback mount failed');
                die "PluginManager: $mount_err; rollback failed: $rollback_err\n";
            }
        }
        else {
            delete $self->{plugins}{$key};
            @{ $self->{order} } = grep { $_ ne $key } @{ $self->{order} };
        }
        die "PluginManager: $mount_err\n";
    }
    return $entry;
}

sub load_perl_module {
    my ($self, $module, %opts) = @_;

    die "PluginManager: module name must be scalar\n" if ref($module);

    die "PluginManager: missing module name\n"
        unless defined $module && length $module;

    # Only allow normal Perl module names here. No paths, no arbitrary eval text.
    die "PluginManager: invalid module name '$module'\n"
        unless _valid_module_name($module);

    my $name = $opts{name} || $module;
    die "PluginManager: plugin name must be scalar\n" if ref($name);

    my $key  = _name($name);
    die "PluginManager: missing plugin name\n" unless defined $key;

    # mb233-B1: reject duplicate plugin loads before require/register. A plugin
    # module may perform registration side effects from its register() method,
    # for example adding EventBus listeners. The old flow called register()
    # first and only rejected the duplicate in register_plugin(), which meant a
    # failed duplicate load could still leave runtime side effects behind.
    die "PluginManager: plugin '$key' already registered\n"
        if exists $self->{plugins}{$key} && !$opts{replace};

    # mb242-B3: when replacing a plugin, remember the old object so it can
    # unregister its own runtime hooks after the replacement has registered.
    # This keeps reloads from accumulating EventBus listeners while avoiding a
    # destructive pre-cleanup if the new module fails to load/register.
    my $previous_entry = ($opts{replace} && exists $self->{plugins}{$key})
        ? $self->{plugins}{$key}
        : undef;

    my $file = $module;
    $file =~ s{::}{/}g;
    $file .= '.pm';

    my $ok = eval {
        require $file;
        1;
    };

    die "PluginManager: failed to load $module: " . _plugin_error_text($@, 'require failed') . "\n" unless $ok;

    # mb586-B1: manifest v2 valide AVANT tout register() (fail-closed, aucun
    # effet de bord si refus). Absence de manifest = plugin v1 legacy.
    my ($manifest, $api) = (undef, 1);
    if ($module->can('manifest')) {
        my $got = eval { $module->manifest };
        die "PluginManager: manifest call failed for $module: "
          . _plugin_error_text($@, 'manifest died') . "\n"
            unless defined $got || !$@;
        my $why = $self->_validate_manifest($module, $key, $got);
        die "PluginManager: manifest rejected for $module: $why\n" if defined $why;
        $manifest = $got;
        $api = 2;
    }

    my $object;
    if ($module->can('register')) {
        # mb245-B2: tell the plugin the manager-facing name used for this
        # registration.  Plugins such as ScriptDryRun can then honour the
        # PluginManager enabled/disabled flag even when loaded under a custom
        # explicit name.  This does not change the historical default module
        # name registration path.
        # mb279-B2: plugin register() may die with a HASH/ARRAY/blessed ref.
        # Convert that boundary failure into a scalar diagnostic before it can
        # be stringified by load_configured_plugins() or direct callers.
        my $registered = eval {
            $object = $module->register($self->{bot}, manager => $self, name => $name);
            1;
        };
        die "PluginManager: failed to register $module: "
          . _plugin_error_text($@, 'plugin register failed') . "\n"
            unless $registered;
    }

    my $effective_enabled = exists $opts{enabled}
        ? ($opts{enabled} ? 1 : 0)
        : ($previous_entry ? ($previous_entry->{enabled} ? 1 : 0) : 1);

    my $entry = $self->register_plugin(
        name        => $name,
        module      => $module,
        object      => $object,
        version     => $manifest ? $manifest->{version}
                     : ($module->can('VERSION') ? $module->VERSION : undef),
        description => $opts{description}
                     // ($manifest ? $manifest->{description} : undef),
        enabled     => $effective_enabled,
        metadata    => $opts{metadata},
        manifest    => $manifest,
        replace     => $opts{replace},
        defer_unregister_cleanup => 1,
        defer_command_cleanup    => 1,
    );
    $entry->{metadata}{api} = $api;

    # Transactional replace: do not destroy the previous command surface until
    # the new object and manifest are ready. Swap the registry commands, and
    # restore the previous entry if mounting fails.
    my $previous_object = $previous_entry ? $previous_entry->{object} : undef;
    my $replacement_object = $entry->{object};
    my $replacement_is_same_object =
        _same_plugin_object($previous_object, $replacement_object);

    $self->_unmount_entry_commands($previous_entry) if $previous_entry;

    my $mounted_ok = eval { $self->_mount_manifest_commands($key, $entry); 1 };
    unless ($mounted_ok) {
        my $mount_err = _plugin_error_text($@, 'command mount failed');
        $self->_unmount_entry_commands($entry);

        if (ref($replacement_object)
            && !$replacement_is_same_object
            && eval { $replacement_object->can('unregister') }) {
            eval { $replacement_object->unregister(manager => $self) };
        }

        if ($previous_entry) {
            $self->{plugins}{$key} = $previous_entry;
            my $restored = eval {
                $self->_mount_manifest_commands($key, $previous_entry);
                1;
            };
            unless ($restored) {
                my $rollback_err = _plugin_error_text($@, 'rollback mount failed');
                die "PluginManager: $mount_err; rollback failed: $rollback_err\n";
            }
        }
        else {
            delete $self->{plugins}{$key};
            @{ $self->{order} } = grep { $_ ne $key } @{ $self->{order} };
        }
        die "PluginManager: $mount_err\n";
    }

    # mb249-B1: load_perl_module(..., replace => 1) must mirror the
    # same-object guard already present in direct register_plugin(). Some
    # plugins may return a singleton/current object from register(); in that
    # case the replacement is only a metadata refresh and calling unregister()
    # on the previous object would tear down the still-current plugin hooks.
    if ($previous_entry
        && ref($previous_object)
        && !$replacement_is_same_object
        && eval { $previous_object->can('unregister') }) {
        my $ok = eval { $previous_object->unregister(manager => $self); 1 };
        if (!$ok) {
            $entry->{metadata}{replace_cleanup_error} = _plugin_error_text($@, 'plugin unregister failed');
        }
    }

    return $entry;
}

1;
