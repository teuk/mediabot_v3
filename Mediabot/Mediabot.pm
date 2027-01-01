package Mediabot;

use strict;
use warnings;
# mb315-C1: 'use diagnostics' retiré. Pragma de debug coûteux en prod (charge
# tout perldiag, verbeux sur chaque warning) ; t/test_commands.pl le désactivait
# déjà explicitement après chargement. strict + warnings ci-dessus suffisent.
use Mediabot::Auth;
use Mediabot::User;
use Mediabot::Channel;
use Mediabot::Channel::NicklistTimers ();
use Mediabot::Conf;
use Mediabot::NetworkStats qw(parse_numeric);
use Mediabot::XAuth;
use Mediabot::IRC::JoinSchedule ();
use Mediabot::IRC::DeliveryContext ();
use Mediabot::Log;
use Mediabot::Context;
use Mediabot::Command;
use Mediabot::CommandRegistry;
use Mediabot::Help::Catalogue ();
use Mediabot::BuiltinCommandCatalog qw(catalogue_entries);
use Mediabot::CommandAsync;
use Mediabot::EventBus;
use Mediabot::AI::ConversationRuntimeState;
use Mediabot::PluginManager;
use Mediabot::ScriptRunner;
use Mediabot::ScriptActionRunner;
use Mediabot::Hailo;
use Mediabot::Hailo::ExclusionQueue ();
use Mediabot::Quotes;
use Mediabot::RSS::Commands;
use Mediabot::RandomQuote::Commands;
use Mediabot::VDM::Runtime ();
use Mediabot::DTC::Commands ();
use Mediabot::LoginCommands;
use Mediabot::Helpers;
use Mediabot::ProcessLock;
use Mediabot::ChannelCommands;
use Mediabot::UserCommands;
use Mediabot::External;
use Mediabot::External::Wikipedia qw(mbWikipedia_ctx);
use Mediabot::External::DuckDuckGo qw(mbDDG_ctx);
use Mediabot::External::Daylight ();
use Mediabot::External::ISS ();
use Mediabot::External::OpenLibrary ();
use Mediabot::DCC qw(validate_dcc_active_target);
use Mediabot::DBCommands;
use Mediabot::AdminCommands;
use Time::HiRes qw(usleep);
use Config::Simple;
use Date::Parse;
use DBI;
# mb315-C2: 'use Switch' retiré. Aucun bloc switch/case dans le module ; Switch
# est un source-filter déprécié (risque de parsing) chargé pour rien.
use IO::Async::Timer::Periodic;
use IO::Async::Timer::Countdown;
use String::IRC;
use POSIX qw(setsid strftime WNOHANG);
use DateTime;
use DateTime::TimeZone;
use utf8;
use HTML::Tree;
use URL::Encode qw(url_encode_utf8 url_encode url_decode_utf8);
use HTML::Entities '%entity2char';
# Let's comment this out for now (in case noone reads the README)
#use MP3::Tag;
use File::Basename;
use Encode;
# mb315-C3: 'use Moose' retiré. L'objet Mediabot est construit par bless manuel
# (sub new) ; aucun keyword Moose (has/extends/with/before/after/around/meta) ni
# méthode Moose::Object n'est utilisé. blessed/confess ne sont pas appelés ici, et
# croak vient de Carp (importé plus bas). Retire l'arbre de deps Moose et accélère
# le démarrage du bot.
use Hailo;
use Socket;
use JSON::MaybeXS;
use Try::Tiny;
use URI::Escape qw(uri_escape_utf8 uri_escape);
use List::Util qw/min/;
use Scalar::Util qw(refaddr);
use Carp qw(croak);
use IO::Socket::SSL;
use HTTP::Tiny;


# --- Top of Mediabot.pm (near other 'my' / 'our' declarations)
my $ALREADY_EXITING = 0;  # re-entrance guard for clean_and_exit

# Constructor for Mediabot object
sub new {
    my ($class, $args) = @_;

        my $self = bless {
        config_file             => $args->{config_file}      // undef,
        requested_server        => $args->{server}           // undef,
        server                  => $args->{server}           // undef,
        server_hostname         => undef,
        server_port             => undef,
        server_source           => undef,
        network_name            => undef,
        dbh                     => $args->{dbh}              // undef,
        conf                    => $args->{conf}             // undef,
        channels                => {},
        channel_nicklist_timers => {},
        command_registry        => Mediabot::CommandRegistry->new(),
        event_bus               => Mediabot::EventBus->new(),
        wit_runtime_state       => Mediabot::AI::ConversationRuntimeState->new(),
        plugin_manager          => undef,
        script_runner           => undef,
        script_action_runner    => undef,
        shutdown_exit_code      => 0,
        WHOIS_VARS              => {},
    }, $class;

    # mb169-B1: create PluginManager after bless so it can hold a safe reference
    # to the Mediabot object. It loads no plugin by default.
    $self->{plugin_manager} = Mediabot::PluginManager->new(bot => $self);

    # External script runtime: validates and executes trusted Perl/Python/Tcl
    # scripts through the bounded mediabot-script-v1 JSON protocol.
    $self->{script_runner} = Mediabot::ScriptRunner->new(bot => $self);

    # Action layer: validates/plans every script response and can apply the
    # explicitly gated reply/notice/log actions used by ScriptDryRun apply mode.
    $self->{script_action_runner} = Mediabot::ScriptActionRunner->new(bot => $self);

    # MB749: every built-in command and executable handler is registered before
    # plugins load. There is no secondary public/private compatibility dispatch.
    $self->_register_builtin_command_catalogue();

    # Minimal logging setup
    require Mediabot::Log;
    $self->{logger} = Mediabot::Log->new(
        debug_level => 0,
        logfile     => undef
    );

    return $self;
}







sub _flatten_local_config_values {
    my ($value) = @_;

    return () unless defined $value;

    # mb282-B1: boot-time plugin autoload config follows the same scalar/list
    # contract as PluginManager and ScriptDryRun config. Config::Simple can hand
    # section values back as ARRAY refs; keep ARRAY support, but never stringify
    # HASH/blessed refs into HASH(...)/Object(...) pseudo values.
    my @queue = ($value);
    my @out;

    while (@queue) {
        my $entry = shift @queue;
        next unless defined $entry;

        if (ref($entry) eq 'ARRAY') {
            unshift @queue, @$entry;
            next;
        }

        next if ref($entry);
        push @out, $entry;
    }

    return @out;
}

sub _local_conf_value_has_meaningful_scalar {
    my ($value) = @_;

    for my $candidate (_flatten_local_config_values($value)) {
        next unless defined $candidate;

        my $v = "$candidate";
        $v =~ s/^\s+|\s+$//g;
        return 1 if length $v;
    }

    return 0;
}

sub _conf_get_first_local {
    my ($self, @keys) = @_;

    my $conf = $self->{conf};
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
        return $value if _local_conf_value_has_meaningful_scalar($value);
    }

    return undef;
}

sub _truthy_config_value {
    my ($value) = @_;

    for my $candidate (_flatten_local_config_values($value)) {
        next unless defined $candidate;

        my $v = lc "$candidate";
        $v =~ s/^\s+|\s+$//g;
        next unless length $v;

        return 1 if $v =~ /\A(?:1|yes|true|on|enabled|enable)\z/;
        return 0 if $v =~ /\A(?:0|no|false|off|disabled|disable)\z/;
    }

    return 0;
}

# Controlled boot-time plugin loading gate.
# mb172-B1: plugins are loaded at boot only when explicitly enabled in config.
sub plugin_autoload_enabled {
    my ($self) = @_;

    my $value = $self->_conf_get_first_local(
        'plugins.AUTOLOAD',
        'plugins.autoload',
        'plugins.ENABLED_AUTOLOAD',
        'PLUGIN_AUTOLOAD',
        'PLUGINS_AUTOLOAD',
    );

    return _truthy_config_value($value);
}

sub load_configured_plugins_if_enabled {
    my ($self, %opts) = @_;

    unless ($self->plugin_autoload_enabled) {
        return {
            skipped => 1,
            reason  => 'plugin autoload disabled',
            loaded  => [],
            errors  => [],
            invalid => [],
        };
    }

    my $report = $self->load_configured_plugins(%opts);
    $report->{skipped} = 0 if ref($report) eq 'HASH';

    return $report;
}

sub log_plugin_load_report {
    my ($self, $report) = @_;

    return unless ref($report) eq 'HASH';

    if ($report->{skipped}) {
        $self->{logger}->log(3, "Plugin autoload skipped: " . ($report->{reason} || 'disabled'))
            if $self->{logger};
        return 1;
    }

    my $loaded = ref($report->{loaded}) eq 'ARRAY' ? scalar @{ $report->{loaded} } : 0;
    $self->{logger}->log(1, "Plugin autoload: loaded $loaded plugin(s)")
        if $self->{logger};

    if (ref($report->{invalid}) eq 'ARRAY') {
        for my $invalid (@{ $report->{invalid} }) {
            $self->{logger}->log(1, "Plugin autoload: invalid module name '$invalid'")
                if $self->{logger};
        }
    }

    if (ref($report->{errors}) eq 'ARRAY') {
        for my $err (@{ $report->{errors} }) {
            next unless ref($err) eq 'HASH';
            my $msg = $err->{error} || 'unknown error';
            if (defined $err->{script} && length $err->{script}) {
                $self->{logger}->log(1,
                    "Plugin autoload: failed to load script $err->{script}: $msg")
                    if $self->{logger};
                next;
            }
            my $module = $err->{module} || 'unknown';
            $self->{logger}->log(1, "Plugin autoload: failed to load $module: $msg")
                if $self->{logger};
        }
    }

    return 1;
}

# MB766: API v3 operator state is restored independently from the legacy
# plugins.AUTOLOAD switch.  The manager validates the complete local document
# before loading any package and reports per-package failures without turning a
# broken optional plugin into a bot-wide startup failure.
sub restore_v3_plugins_from_state {
    my ($self) = @_;
    return $self->{plugin_manager}->restore_v3_runtime_state;
}

sub log_v3_restore_report {
    my ($self, $report) = @_;
    return unless ref($report) eq 'HASH';

    if ($report->{skipped}) {
        $self->{logger}->log(3,
            'API v3 boot restore skipped: '
                . ($report->{reason} || 'no persisted state'))
            if $self->{logger};
        return 1;
    }

    my $loaded = ref($report->{loaded}) eq 'ARRAY'
        ? scalar @{ $report->{loaded} } : 0;
    $self->{logger}->log(1,
        "API v3 boot restore: loaded $loaded package(s)")
        if $self->{logger};

    if (ref($report->{errors}) eq 'ARRAY') {
        for my $failure (@{ $report->{errors} }) {
            next unless ref($failure) eq 'HASH';
            my $package = defined($failure->{package})
                ? " package '$failure->{package}'" : '';
            my $error = $failure->{error} || 'unknown restore error';
            $error =~ s/[\x00-\x1f\x7f]+/ /g;
            $error =~ s/\s+/ /g;
            $error = substr($error, 0, 197) . '...'
                if length($error) > 200;
            $self->{logger}->log(1,
                "API v3 boot restore failed for$package: $error")
                if $self->{logger};
        }
    }
    return 1;
}


# Explicit plugin loading entry point for future boot integration.
# mb170-B1 does not call this automatically from the constructor.
sub load_configured_plugins {
    my ($self, %opts) = @_;

    my $manager = $self->plugin_manager;
    return {
        loaded  => [],
        errors  => [ { error => 'plugin manager is not initialized' } ],
        invalid => [],
    } unless $manager && $manager->can('load_configured_plugins');

    return $manager->load_configured_plugins($self->{conf}, %opts);
}





# Run an external script through ScriptRunner, then validate its returned actions
# through ScriptActionRunner without applying any real side effect.
sub run_script_actions_dry {
    my ($self, $script_path, $event, %data) = @_;

    my $script_runner = $self->script_runner;
    my $action_runner = $self->script_action_runner;

    return {
        ok      => 0,
        dry_run => 1,
        error   => 'script runner is not initialized',
    } unless $script_runner && $script_runner->can('run_script');

    return {
        ok      => 0,
        dry_run => 1,
        error   => 'script action runner is not initialized',
    } unless $action_runner && $action_runner->can('apply_actions_dry');

    # mb178-B1: full dry-run pipeline only. External script execution is allowed
    # through ScriptRunner, but the resulting actions are only validated/planned.
    # No IRC message, DB write, timer creation or runtime mutation is applied here.
    my $script_result = $script_runner->run_script($script_path, $event, %data);
    my $context = {
        event   => $event,
        channel => $data{channel},
        target  => $data{target},
        nick    => $data{nick},
        command => $data{command},
        args    => $data{args},
    };

    my $action_plan = $action_runner->apply_actions_dry($script_result, $context);

    return {
        ok            => ($script_result->{ok} && $action_plan->{ok}) ? 1 : 0,
        dry_run       => 1,
        script_result => $script_result,
        action_plan   => $action_plan,
    };
}


# Return the active script action validator/applier.
sub script_action_runner {
    my ($self) = @_;
    return $self->{script_action_runner};
}

# Short alias for script action runner access.
sub script_actions {
    my ($self) = @_;
    return $self->{script_action_runner};
}


# Return the active external Perl/Python/Tcl script runtime.
sub script_runner {
    my ($self) = @_;
    return $self->{script_runner};
}

# Short alias for script runner access.
sub scripts {
    my ($self) = @_;
    return $self->{script_runner};
}


# Return the active plugin manager.
sub plugin_manager {
    my ($self) = @_;
    return $self->{plugin_manager};
}

# Short alias for plugin manager access.
sub plugins {
    my ($self) = @_;
    return $self->{plugin_manager};
}


# Return the active internal event bus used by hooks and plugins.
sub event_bus {
    my ($self) = @_;
    return $self->{event_bus};
}

# Short alias for event bus access.
sub events {
    my ($self) = @_;
    return $self->{event_bus};
}



# Emit an internal event through EventBus and log listener errors without
# changing the caller's normal control flow.
sub emit_event_report {
    my ($self, $event, @args) = @_;

    my $bus = $self->event_bus;
    return {
        event  => $event,
        ran    => 0,
        errors => [],
    } unless $bus && $bus->can('emit_report');

    my $report = eval { $bus->emit_report($event, @args) };
    if (!$report) {
        my $err = $@ || 'unknown EventBus error';
        $err =~ s/\s+/ /g;
        $self->{logger}->log(1, "EventBus '$event' failed: $err")
            if $self->{logger};
        return {
            event  => $event,
            ran    => 0,
            errors => [ { event => $event, error => $err } ],
        };
    }

    if (ref($report) eq 'HASH' && ref($report->{errors}) eq 'ARRAY' && @{ $report->{errors} }) {
        for my $e (@{ $report->{errors} }) {
            next unless ref($e) eq 'HASH';
            my $who = $e->{name} || $e->{plugin} || 'anonymous-listener';
            my $err = $e->{error} || 'unknown listener error';
            $self->{logger}->log(1, "EventBus '$event' listener '$who' failed: $err")
                if $self->{logger};
        }
    }

    return $report;
}

# mb529-B1: single core entry point for observed channel lifecycle events.
# Called (eval-guarded) from the mediabot.pl JOIN/PART/TOPIC handlers; builds a
# small scalar-only context and emits channel_<type>_observed on the EventBus.
# Listener errors are isolated by emit_event_report; with no listeners this is
# a no-op, so the historical IRC handlers keep their exact behavior.
# mb535-B1: kick ajoute — canal + auteur (nick) + victime (kicked) + raison.
# mb599-B1: nick et quit rejoignent la famille observable. Ce sont des
# evenements RESEAU — pas de champ channel fiable (la meme realite que les
# id_channel NULL de mb582 : un quit n'appartient a aucun canal). Le champ
# new_nick porte la cible d'un renommage.
my %OBSERVABLE_CHANNEL_EVENTS = map { $_ => 1 } qw(join part topic kick nick quit);

# mb599-B1: l'evenement periodique des plugins — le bind time d'Eggdrop
# reincarne. Appele par le tick 5 s ; n'emet qu'au CHANGEMENT de minute
# (jitter <= 5 s), et emit_event_report est deja un no-op sans listener :
# zero cout quand aucun plugin cron n'est charge. Le contexte donne au
# script tout ce qu'un cron sait : minute, hour, dow (0=dimanche), mday,
# month (1..12) et year. Le script decide s'il agit — exactement bind time.
# mb605-B1: le stamp inclut la date complete et le contexte inclut l'annee ;
# un plugin persistant ne doit pas confondre le 4 aout 2026 avec celui de 2027.
sub observe_cron_event {
    my ($self) = @_;

    my @lt = localtime(time());
    my ($min, $hour, $mday, $mon, $year, $dow) = @lt[1, 2, 3, 4, 5, 6];
    $year += 1900;
    my $month = $mon + 1;
    my $stamp = sprintf('%04d-%02d-%02dT%02d:%02d',
        $year, $month, $mday, $hour, $min);
    return undef if defined $self->{_last_cron_stamp}
        && $self->{_last_cron_stamp} eq $stamp;
    $self->{_last_cron_stamp} = $stamp;

    my $ctx = { event_type => 'cron',
                minute => $min, hour => $hour,
                dow => $dow, mday => $mday, month => $month,
                year => $year };
    return $self->emit_event_report('plugin_cron_observed', $ctx);
}

# Public word candidates are observed after the conversation exclusion barrier.
# The original Context remains inside the core for authentication and notices.
sub observe_public_word {
    my ($self, $message, $channel, $nick, $text, $is_self) = @_;
    return if $is_self || !defined($channel) || $channel !~ /\A[#&+!]/;
    return unless defined($text) && !ref($text) && length($text) <= 40;
    return unless $text =~ /\A\s*([\p{L}\p{M}]{2,32})\s*\z/;
    my $word = $1;
    my $bus = $self->event_bus;
    return unless $bus && $bus->listener_count('public_word_observed');
    my $ctx = Mediabot::Context->new(bot => $self, message => $message,
        channel => $channel, nick => $nick, args => []);
    $ctx->{word} = $word;
    return $self->emit_event_report('public_word_observed', $ctx);
}

sub observe_channel_event {
    my ($self, $type, %data) = @_;

    return undef unless defined $type && !ref($type) && $OBSERVABLE_CHANNEL_EVENTS{$type};

    my $ctx = { event_type => $type };
    for my $key (qw(channel nick ident host message topic kicked is_self new_nick)) {
        my $value = $data{$key};
        next unless defined $value && !ref($value);
        $ctx->{$key} = "$value";
    }
    $ctx->{is_self} = $ctx->{is_self} ? 1 : 0;

    return $self->emit_event_report("channel_${type}_observed", $ctx);
}

# mb543-B1: network-wide stats from the LUSERS numerics. Called (eval-guarded)
# by the thin on_message_251/252/254/265/266 handlers in mediabot.pl; parses
# defensively and updates the mediabot_network_* gauges best-effort. Returns a
# hashref of what was updated (empty on unknown/garbage input) so the logic is
# unit-testable without an IRC connection.
sub update_network_metrics_from_numeric {
    my ($self, $numeric, $args, $text) = @_;

    $numeric = defined $numeric && !ref($numeric) ? "$numeric" : '';
    $args    = ref($args) eq 'ARRAY' ? $args : [];
    $text    = defined $text && !ref($text) ? "$text" : '';

    my %updated;
    my $set = sub {
        my ($name, $value) = @_;
        return unless defined $value && "$value" =~ /\A[0-9]+\z/;
        $updated{$name} = int($value);
        # mb544-B1: cache coeur — source de verite pour la partyline et les
        # logs, disponible meme sans le systeme Metrics.
        my $short = $name;
        $short =~ s/^mediabot_network_//;
        $self->{network_stats}{$short} = int($value);
        $self->{network_stats}{updated_at} = time();
        if ($self->{metrics} && eval { $self->{metrics}->can('set') }) {
            eval { $self->{metrics}->set($name, int($value)); 1 };
        }
    };

    my $extra = parse_numeric($numeric, $args, $text);
    if ($numeric eq '251') {
        if (exists $extra->{users}) {
            $set->('mediabot_network_users', $extra->{users});
            $set->('mediabot_network_servers', $extra->{servers});
        } else {
            # Keep accepting partial text replies for the live gauges.
            if ($text =~ /There are\s+([0-9]+)\s+users\s+and\s+([0-9]+)\s+invisible/i) {
                $set->('mediabot_network_users', $1 + $2);
            }
            if ($text =~ /on\s+([0-9]+)\s+servers?/i) {
                $set->('mediabot_network_servers', $1);
            }
        }
    }
    elsif ($numeric eq '252') {
        my ($count) = grep { defined && /\A[0-9]+\z/ } @$args;
        $set->('mediabot_network_operators', $count);
    }
    elsif ($numeric eq '254') {
        my ($count) = grep { defined && /\A[0-9]+\z/ } @$args;
        $set->('mediabot_network_channels', $count);
    }
    elsif ($numeric eq '266') {
        # Preferred source for users: global current/max, either as numeric
        # args (current, max) or in the trailing text.
        my @nums = grep { defined && /\A[0-9]+\z/ } @$args;
        if (@nums >= 2) {
            $set->('mediabot_network_users',     $nums[0]);
            $set->('mediabot_network_users_max', $nums[1]);
        }
        elsif ($text =~ /global users[:\s]+([0-9]+)[,\s]+max[:\s]+([0-9]+)/i) {
            $set->('mediabot_network_users',     $1);
            $set->('mediabot_network_users_max', $2);
        }
    }

    # MB827: additional aggregate counts, independent of metrics enablement.
    for my $field (qw(visible_users invisible_users unknown_connections local_users local_users_max local_servers global_users)) {
        $set->('mediabot_network_' . $field, $extra->{$field}) if exists $extra->{$field};
    }
    eval { $self->_network_stats_exporter->observe($numeric, $args, $text); };

    # mb544-B1: les details du LUSERS en debug 3 — une ligne par numeric
    # ayant extrait quelque chose, avec les paires cle=valeur.
    if (%updated && $self->{logger}) {
        my $detail = join ' ', map {
            my $short = $_; $short =~ s/^mediabot_network_//;
            "$short=$updated{$_}";
        } sort keys %updated;
        $self->{logger}->log(3, "LUSERS $numeric: $detail");
    }

    return \%updated;
}

# MB827: no network I/O on the IRC loop; a separate publisher handles delivery.
# MB838: shared, connection-bound Undernet/X authentication controller.
sub xauth {
    my ($self)=@_;
    return $self->{xauth_controller} ||= Mediabot::XAuth->new(bot=>$self);
}

sub _network_stats_exporter {
    my ($self) = @_;
    return $self->{network_stats_exporter} ||= Mediabot::NetworkStats->new(
        conf=>$self->{conf}, logger=>$self->{logger});
}

sub flush_network_stats {
    my ($self) = @_;
    my $exporter = $self->_network_stats_exporter;
    unless ($self->{irc} && eval { $self->{irc}->is_connected }) {
        $exporter->reset;
        return 0;
    }
    return $exporter->flush;
}

# mb544-B1: instantane du cache reseau (copie) pour la partyline et les
# integrations; updated_at = epoch de la derniere valeur recue.
sub network_stats {
    my ($self) = @_;
    my $stats = $self->{network_stats};
    return {} unless ref($stats) eq 'HASH';
    return { %$stats };
}

# mb544-B1: requete LUSERS immediate (commande operateur), sans throttle mais
# alignant le compteur pour que le refresh periodique reparte proprement.
sub request_lusers_now {
    my ($self) = @_;

    return 0 unless $self->{irc} && eval { $self->{irc}->is_connected };
    eval { $self->{irc}->send_message('LUSERS', undef); 1 } or return 0;
    # mb553-B1: only a successful send makes the cached network snapshot
    # eligible to age behind a new throttle window.
    $self->{network_lusers_last_request} = time();
    $self->{logger}->log(3, 'LUSERS refresh requested (partyline)') if $self->{logger};
    return 1;
}

# mb550-B1: event-loop stall detector. The periodic tick calls this with its
# expected interval; any drift beyond STALL_THRESHOLD means the loop was
# blocked (synchronous SQL, DNS, disk...) — log it loudly, count it, and keep
# the last stall for operator views. Catches freezes that never touch the
# PRIVMSG path. First call only arms the reference point.
use constant LOOP_STALL_THRESHOLD => 2;

sub note_tick_for_stall_detection {
    my ($self, $expected_interval) = @_;

    $expected_interval = 5
        unless defined $expected_interval && "$expected_interval" =~ /\A[0-9]+(?:\.[0-9]+)?\z/
            && $expected_interval > 0;

    my $now  = Time::HiRes::time();
    my $last = $self->{loop_last_tick_at};
    $self->{loop_last_tick_at} = $now;
    return 0 unless defined $last;

    my $drift = ($now - $last) - $expected_interval;
    return 0 if $drift <= LOOP_STALL_THRESHOLD;

    my $stall = sprintf('%.2f', $drift);
    $self->{loop_last_stall} = { at => int($now), seconds => 0 + $stall };
    $self->{logger}->log(1, "event loop stalled ~${stall}s (tick expected every ${expected_interval}s) — a synchronous operation blocked the bot")
        if $self->{logger};
    if ($self->{metrics} && eval { $self->{metrics}->can('inc') }) {
        eval { $self->{metrics}->inc('mediabot_loop_stalls_total'); 1 };
    }
    return 0 + $stall;
}

# mb550-B1: read-only copy of the last detected stall (for .status and tests).
sub last_loop_stall {
    my ($self) = @_;
    my $stall = $self->{loop_last_stall};
    return ref($stall) eq 'HASH' ? { %$stall } : undef;
}

# mb543-B1: periodic LUSERS refresh so the network gauges stay current after
# the connection burst. Called from the main tick (eval-guarded); throttled by
# main.LUSERS_REFRESH (seconds, default 300, bounded 60..3600, 0 disables).
sub maybe_request_lusers {
    my ($self) = @_;

    my $raw = eval { $self->{conf} ? $self->{conf}->get('main.LUSERS_REFRESH') : undef };
    my $interval = 300;
    if (defined $raw && !ref($raw) && "$raw" =~ /\A[0-9]+\z/) {
        $interval = int($raw);
    }
    return 0 if $interval == 0;
    $interval = 60   if $interval < 60;
    $interval = 3600 if $interval > 3600;

    return 0 unless $self->{irc} && eval { $self->{irc}->is_connected };

    my $now  = time();
    my $last = $self->{network_lusers_last_request} || 0;
    return 0 if ($now - $last) < $interval;

    eval { $self->{irc}->send_message('LUSERS', undef); 1 } or return 0;
    # mb553-B1: a connection race must leave the previous timestamp untouched
    # so the next tick can retry instead of serving stale data for a full window.
    $self->{network_lusers_last_request} = $now;
    $self->{logger}->log(3, 'LUSERS refresh requested') if $self->{logger};
    return 1;
}


# Register the complete built-in public/private catalogue in CommandRegistry.
# MB749 gives every entry its executable CODE handler here; command dispatch no
# longer performs a second lookup in historical public/private hashes.
sub _register_builtin_command_catalogue {
    my ($self) = @_;

    return 1 if $self->{_builtin_command_catalogue_registered};

    my $registry = $self->commands;
    return 0 unless $registry;

    my %help = _mbHelpInternalCommands();
    my %handler_for = (
        public  => { _builtin_public_command_handlers() },
        private => { _builtin_private_command_handlers() },
    );

    for my $definition (catalogue_entries()) {
        my $name     = $definition->{name};
        my $source   = $definition->{source};
        my $dispatch = $definition->{dispatch};
        my $help     = $help{$name} || {};

        my $handler = $handler_for{$source}{$name};
        die "Missing registry-native built-in handler '$source/$name'\n"
            unless ref($handler) eq 'CODE';

        $registry->register_command(
            name        => $name,
            source      => $source,
            category    => 'core',
            description => $help->{desc} // 'Built-in Mediabot command',
            level       => $help->{level},
            handler     => $handler,
            metadata    => {
                builtin  => 1,
                dispatch => $dispatch,
                syntax   => $help->{syntax} // $name,
                ($definition->{migration_fallback}
                    ? (migration_fallback => 1) : ()),
            },
        );
    }

    $self->{_builtin_command_catalogue_registered} = 1;
    return 1;
}

# Compatibility entry point for out-of-tree code written during the mb166
# transition. It now registers the complete MB741 catalogue.
sub _register_builtin_public_core_commands {
    my ($self) = @_;
    return $self->_register_builtin_command_catalogue();
}


# Return the active command registry used by built-ins and plugin dispatch.
sub command_registry {
    my ($self) = @_;
    return $self->{command_registry};
}

# Short alias for command registry access.
sub commands {
    my ($self) = @_;
    return $self->{command_registry};
}



# Log info with timestamp
sub my_log_info {
    my ($self, $msg) = @_;
    my $ts = POSIX::strftime("[%d/%m/%Y %H:%M:%S]", localtime);
    print STDOUT "$ts [INFO] $msg\n";
}

# Log error with timestamp
sub my_log_error {
    my ($self, $msg) = @_;
    my $ts = POSIX::strftime("[%d/%m/%Y %H:%M:%S]", localtime);
    print STDERR "$ts [ERROR] $msg\n";
}

# Read the configuration file and populate the $self->{conf} object
sub readConfigFile {
    my ($self, $file) = @_;

    $file //= $self->{config_file}
        or croak "No config file specified (\$self->{config_file} is empty)";

    unless (-e $file) {
        $self->my_log_error("Config file '$file' does not exist");
        return;
    }
    unless (-r $file) {
        $self->my_log_error("Cannot read config file '$file'");
        return;
    }

    $self->my_log_info("Loading configuration from '$file'");

    my $conf;
    eval {
        require Mediabot::Conf;
        $conf = Mediabot::Conf->new(undef, $file);
    };
    if ($@ or not $conf) {
        $self->my_log_error("Failed to load configuration: $@");
        return;
    }

    $self->{conf} = $conf;

    $self->my_log_info("Configuration loaded successfully");
    return 1;
}

sub reload_logger_from_config {
    my ($self) = @_;

    my $conf = $self->{conf};
    unless ($conf) {
        $self->my_log_error("reload_logger_from_config() called without loaded config");
        return;
    }

    my $debug_level = $conf->get('main.MAIN_PROG_DEBUG');
    $debug_level = 0 unless defined $debug_level && $debug_level =~ /^\d+$/;

    my $log_path = $conf->get('main.MAIN_LOG_FILE');
    unless (defined $log_path && $log_path ne '') {
        $self->my_log_error("reload_logger_from_config() MAIN_LOG_FILE is empty");
        return;
    }

    # Prepare both logging destinations before replacing either live owner.
    # A rejected candidate must leave legacy raw writes and object logs usable.
    open(my $LOG, ">>", $log_path) or do {
        $self->my_log_error("Could not reopen log file '$log_path': $!");
        return;
    };
    select((select($LOG), $| = 1)[0]);

    # Recreate object logger with fresh config values
    my $new_logger;
    eval {
        require Mediabot::Log;
        $new_logger = Mediabot::Log->new(
            debug_level => $debug_level,
            logfile     => $log_path,
        );
        die "logger constructor returned no object\n" unless $new_logger;
        1;
    } or do {
        my $err = $@ || 'unknown error';
        close $LOG;
        $self->my_log_error("Failed to recreate logger from config: $err");
        return;
    };

    if ($self->{logger} && $self->{logger}->{_console_hooks}) {
        $new_logger->{_console_hooks} = $self->{logger}->{_console_hooks};
    }

    my $previous_log = $self->{LOG};
    $self->{LOG} = $LOG;
    $self->{logger} = $new_logger;
    close $previous_log if defined($previous_log) && defined(fileno($previous_log));
    $self->{logger}->log(1, "Logger reloaded from config (debug=$debug_level, logfile=$log_path)");

    return 1;
}

sub rebuild_channel_cache {
    my ($self) = @_;

    $self->{logger}->log(1, "Rebuilding channel cache from database");
    # Stage a complete replacement before changing live channels or timers.
    my $channels = {};
    return unless $self->populateChannels($channels);
    $self->{channels} = $channels;

	# Start per-channel nicklist refresh timers
    unless ($self->setup_channel_nicklist_timers()) {
        $self->{logger}->log(1,
            'Rehash: channel snapshot published; nicklist timer setup incomplete');
        return;
    }

    my $count = scalar keys %{ $self->{channels} };
    $self->{logger}->log(1, "Channel cache rebuilt ($count channel objects)");

    return 1;
}

sub refresh_channel_nicklist {
    my ($self, $channel_name) = @_;
    return unless defined $channel_name && $channel_name ne '';

    unless ($self->{irc}) {
        $self->{logger}->log(4, "refresh_channel_nicklist() skipped for $channel_name: no IRC object");
        return;
    }

    $self->{logger}->log(4, "Refreshing nicklist for $channel_name via NAMES");
    eval {
        $self->{irc}->send_message('NAMES', undef, $channel_name);
        1;
    } or do {
        my $err = $@ || 'unknown error';
        $self->{logger}->log(1, "Failed to refresh nicklist for $channel_name: $err");
    };

    return 1;
}

sub stop_all_channel_nicklist_timers {
    return Mediabot::Channel::NicklistTimers::stop_all(@_);
}

sub stop_channel_nicklist_timer {
    return Mediabot::Channel::NicklistTimers::stop_one(@_);
}

sub setup_channel_nicklist_timers {
    return Mediabot::Channel::NicklistTimers::setup(@_);
}

sub rehash_runtime_state {
    my ($self) = @_;

    if ($self->{metrics}) {
        $self->{metrics}->inc('mediabot_rehash_total');
    }

    my @done;

    unless ($self->readConfigFile()) {
        return;
    }
    push @done, 'config';

    unless ($self->reload_logger_from_config()) {
        return;
    }
    push @done, 'logger';

    # F4: update debug_level at runtime if logger supports it
    my $new_level = $self->{conf}->get('main.MAIN_PROG_DEBUG') // 0;
    if ($self->{logger} && $self->{logger}->can('set_level')) {
        $self->{logger}->set_level(int($new_level));
        $self->{logger}->log(2, "Rehash: debug_level updated to $new_level");
    }

    unless ($self->rebuild_channel_cache()) {
        return;
    }
    push @done, 'channels';

    $self->{logger}->log(1, "Rehash runtime state completed: " . join(', ', @done));
    return 1;
}
# ---------------------------------------------------------------------------
# restart_irc() - reconnect to IRC without killing the process
# The Partyline stays alive. Called from Partyline .restart command.
# ---------------------------------------------------------------------------
sub restart_irc {
    my ($self, %opts) = @_;

    my $reason = $opts{reason} // "Restarting IRC connection";
    my $server = $opts{server} // undef;   # optional jump target

    if ($self->{irc_restart_in_progress}) {
        $self->{logger}->log(1, "restart_irc(): restart already in progress, ignoring duplicate request");
        return 0;
    }

    $self->{irc_restart_in_progress} = 1;
    Mediabot::IRC::JoinSchedule::cancel_for($self);
    $self->{auth}->retire_irc_sessions if $self->{auth};

    # mb701-B: an explicit IRC restart immediately revokes every outstanding
    # proactive-Wit channel generation. Do this before best-effort QUIT so an
    # AI callback cannot race the transport teardown.
    eval { $self->{wit_runtime_state}->mark_disconnected() if $self->{wit_runtime_state}; };

    $self->{logger}->log(1, "restart_irc(): initiating IRC restart ($reason)");

    # Override server if jumping
    if (defined $server && $server ne '') {
        $self->{requested_server} = $server;
        $self->{logger}->log(1, "restart_irc(): will connect to $server after restart");
    }

    # This is NOT a final exit.
    $self->{Quit} = 0;

    if (my $pending = delete $self->{irc_reconnect_timer}) {
        my $loop = $self->can('getLoop') ? $self->getLoop : undef;
        eval {
            $pending->stop if $pending->can('stop');
            $loop->remove($pending) if $loop;
        };
    }

    # Ask for an IRC reconnect through the normal runtime path.
    # We do NOT stop the main loop and we do NOT tear down the Partyline.
    $self->{irc_reconnect_requested} = 1;

    $self->{logger}->log(0,
        "restart_irc(): flags set "
        . "restart_in_progress=" . ($self->{irc_restart_in_progress} // 'undef')
        . " reconnect_requested=" . ($self->{irc_reconnect_requested} // 'undef')
        . " reconnect_in_progress=" . ($self->{irc_reconnect_in_progress} // 'undef')
    );

    # Invalidate connection timestamp so the reconnect grace period does not block us.
    $self->setConnectionTimestamp(0) if $self->can('setConnectionTimestamp');

    # Best-effort QUIT.
    # Do not remove the IRC object from the loop immediately: that can prevent
    # the QUIT from being flushed and also defeats the goal of keeping the process alive cleanly.
    eval {
        if ($self->{irc} && $self->{irc}->is_connected) {
            $self->{irc}->send_message("QUIT", undef, $reason);
            $self->{logger}->log(0, "restart_irc(): QUIT sent (best effort)");
        }
        1;
    } or do {
        my $err = $@ || 'unknown error';
        $self->{logger}->log(1, "restart_irc(): QUIT send failed: $err");
    };

    if ($self->{metrics}) {
        $self->{metrics}->inc('mediabot_restart_total');
    }

    $self->{logger}->log(1, "restart_irc(): reconnect requested - Partyline remains active");

    return 1;
}

# get debug level from configuration
sub getDebugLevel {
	my $self = shift;
	return $self->{conf}->get('main.MAIN_PROG_DEBUG');
}

# Get the log file path from the configuration
sub getLogFile {
	my $self = shift;
	return $self->{conf}->get('main.MAIN_LOG_FILE');
}

# Dump the configuration to STDERR
sub dumpConfig {
    my ($self) = @_;

    my %conf = $self->{conf}->all;
    return unless %conf;

    print STDERR "\e[1m=== Mediabot configuration dump ===\e[0m\n";

    foreach my $key (sort keys %conf) {
        my $val = $conf{$key};

        # Formattage section.clé en deux parties si souhaité
        if ($key =~ /^(.+?)\.(.+)$/) {
            my ($section, $subkey) = ($1, $2);
            printf STDERR "  \e[1;36m[%s]\e[0m \e[1;33m%-18s\e[0m : %s\n", $section, $subkey, _format_val($val);
        } else {
            printf STDERR "  \e[1;34m%-20s\e[0m : %s\n", $key, _format_val($val);
        }
    }

    print STDERR "\n\e[1m===================================\e[0m\n";
}

# Format a single value with color
sub _format_val {
    my ($val) = @_;
    return "\e[31m(undef)\e[0m" unless defined $val;
    return "\e[33m[empty]\e[0m" if $val eq '';
    return "\e[32m$val\e[0m";
}

# Get the main configuration object
sub getMainConfCfg {
    my $self = shift;
    return $self->{conf};
}

# Get pid file path from configuration
sub getPidFile {
	my $self = shift;
	return $self->{conf}->get('main.MAIN_PID_FILE');
}

# MB390-B1: acquire and retain an advisory PID lock for the whole process
# lifetime.  ProcessLock also recognises legacy live PID files that predate the
# lock protocol.
sub acquirePidFile {
    my ($self) = @_;

    my $lock = $self->{pid_file_lock} || Mediabot::ProcessLock->new(
        path => $self->getPidFile(),
        pid  => $$,
    );

    unless ($lock->acquire()) {
        my $error = $lock->error() // 'unknown PID lock error';
        $self->{logger}->log(0, "Failed to acquire PID file: $error");
        return 0;
    }

    $self->{pid_file_lock} = $lock;
    return 1;
}

# Historical public name retained for callers outside the main program.
sub writePidFile {
    my ($self) = @_;
    return $self->acquirePidFile();
}

sub releasePidFile {
    my ($self) = @_;
    my $lock = delete $self->{pid_file_lock};
    return 1 unless $lock;

    unless ($lock->release()) {
        my $error = $lock->error() // 'unknown PID release error';
        $self->{logger}->log(1, "Failed to release PID file: $error")
            if $self->{logger};
        return 0;
    }

    return 1;
}

# Get PID from the PID file
sub getPidFromFile {
    my $self = shift;
    my $pidfile = $self->{conf}->get('main.MAIN_PID_FILE');

    my $fh_pid;
    unless (open $fh_pid, '<', $pidfile) {
        return undef;
    }
    my $line;
    if (defined($line = <$fh_pid>)) {
        chomp($line);
        close $fh_pid;
        return $line;
    }
    else {
        $self->{logger}->log(1, "getPidFromFile() couldn't read PID from $pidfile");
        close $fh_pid;
        return undef;
    }
}

# Initialize the log file for Mediabot
sub init_log {
    my ($self) = @_;

    my $log_path = $self->{conf}->get('main.MAIN_LOG_FILE');
    unless (defined $log_path && $log_path ne '') {
        print STDERR "[ERROR] Log file path not defined in config.\n";
        clean_and_exit($self, 1);
    }

    open(my $LOG, ">>", $log_path) or do {
        print STDERR "[ERROR] Could not open log file '$log_path' for writing: $!\n";
        clean_and_exit($self, 1);
    };

    # Autoflush enabled
    select((select($LOG), $| = 1)[0]);

    # Optional: timestamp or header
    print $LOG "+--------------------------------------------------------------------------------+\n";
    print $LOG "| Mediabot log started at " . scalar(localtime) . "\n";
    print $LOG "+--------------------------------------------------------------------------------+\n";

    # Store filehandle in object
    $self->{LOG} = $LOG;
}


# Populate the channels from the database and create Channel objects
sub populateChannels {
    my ($self, $destination) = @_;
    $destination //= ($self->{channels} //= {});

    $self->{logger}->log( 3, "populateChannels: Populating channels from database");

    my $sQuery = "SELECT id_channel, name, description, topic, tmdb_lang, timezone, `key`, auto_join FROM CHANNEL";
    my $dbh = Mediabot::Helpers::current_dbh($self) or return;
    my $sth = $dbh->prepare($sQuery);
    unless ($sth && $sth->execute()) {
        $self->{logger}->log( 1, "SQL Error: " . $DBI::errstr . " Query: $sQuery");
        $sth->finish if $sth;
        return;
    }

    my $i = 0;
    while (my $ref = $sth->fetchrow_hashref()) {
        $i++ == 0 and $self->{logger}->log( 0, "Populating channel objects");

        my $channel_obj = Mediabot::Channel->new({
            id          => $ref->{id_channel},
            name        => $ref->{name},
            description => $ref->{description},
            topic       => $ref->{topic},
            tmdb_lang   => $ref->{tmdb_lang},
            timezone    => $ref->{timezone},
            key         => $ref->{key},
            db          => $self->{db},
            dbh         => $dbh,
            irc         => $self->{irc},
            logger      => $self->{logger},
            auto_join   => $ref->{auto_join},
        });

        # mb407-B1: clé CANONIQUE lc — un canal ajouté en live (chanadd, déjà lc)
        # et le même canal rechargé au restart doivent partager LA MÊME clé, et
        # les lookups par nom reçu d'IRC/utilisateur (casse libre, wrappés lc)
        # doivent toujours le trouver. Le nom d'affichage canonique reste dans
        # l'objet (get_name).
        $destination->{ lc($ref->{name}) } = $channel_obj;
    }

    # DBI returns undef for both EOF and a failed fetch with RaiseError off.
    # Capture the error before finish can clear the diagnostic.
    my $fetch_error = $sth->err;
    my $finished = $sth->finish;
    if ($fetch_error || !$finished) {
        $self->{logger}->log(1, "Channel cache read did not complete");
        return;
    }

    if ($i == 0) {
        $self->{logger}->log( 0, "No channel found in database.");
    }
    return 1;
}

# Clean up resources and exit the program with the given return value
sub clean_and_exit {
    my ($self, $iRetValue) = @_;
    $iRetValue = 0 unless defined $iRetValue;

    # Re-entrance guard without 'state'
    if ($ALREADY_EXITING) { CORE::exit($iRetValue); }
    $ALREADY_EXITING = 1;

    # MB1254: retire generic worker delivery before final saves and DB teardown.
    # No event-loop iteration: callbacks must not restart work or publish replies.
    my $worker_shutdown = eval {
        require Mediabot::AsyncWorker;
        Mediabot::AsyncWorker->shutdown_loop($self->{loop});
    };
    unless (ref($worker_shutdown) eq 'HASH' && $worker_shutdown->{ok}) {
        eval {
            $self->{logger}->log(1, 'AsyncWorker final cleanup incomplete')
                if $self->{logger};
        };
    } elsif ($self->{_channel_log_writer}) {
        eval { Mediabot::ChannelLog::Writer::finish($self) };
    }

    if ($self->{plugin_manager} && !eval { $self->{plugin_manager}->shutdown_v3_scripts }) {
        eval { $self->{logger}->log(1, 'API v3 script final cleanup incomplete') };
    }

    # mb701-B: revoke proactive-Wit authorization before final saves.
    # clean_and_exit() is the common final path, including admin-triggered exits.
    eval { $self->{wit_runtime_state}->mark_shutdown() if $self->{wit_runtime_state}; };

    # Log if possible (best-effort)
    eval {
        $self->{logger}->log(1, "Cleaning and exiting...")
            if $self->{logger} && $self->{logger}->can('log');
        1;
    };

    # --- Graceful IRC QUIT via Net::Async::IRC ---
    eval {
        my $irc = $self->{irc};
        if ($irc) {
            my $quit_msg = "Mediabot shutting down";
            if ($self->{conf} && $self->{conf}->can('get')) {
                my $cfg = eval { $self->{conf}->get('main.MAIN_PROG_QUIT_MSG') };
                $quit_msg = $cfg if defined($cfg) && $cfg ne '';
            }
            $irc->can('do_QUIT') ? $irc->do_QUIT( reason => $quit_msg )
                                 : 0;
        }
        1;
    };

    # --- mb571-B1: stop/reap the isolated CHANNEL_LOG archive worker ---
    eval {
        _stop_channel_log_archive_worker($self);
        1;
    };

    # --- mb559-B1: stop an isolated achievement worker before DB teardown ---
    eval {
        if ($self->{achievements} && $self->{achievements}->can('shutdown_worker')) {
            $self->{achievements}->shutdown_worker;
        }
        1;
    };

    # --- mb120-B2: flush des achievements avant le shutdown ---
    # Le save() est habituellement debounce 10s — sans flush forcé au shutdown,
    # les unlocks récents (< 10s avant le SIGTERM) seraient perdus.
    eval {
        if ($self->{achievements} && $self->{achievements}->can('save')) {
            $self->{achievements}->save(1);   # force = bypass debounce
            $self->{logger}->log(3, "Achievements: final save() before exit")
                if $self->{logger} && $self->{logger}->can('log');
        }
        1;
    };

    # Persist every lazily opened per-channel Hailo brain before database and
    # logger teardown. Hailo also saves on object destruction; this explicit
    # pass makes the shutdown boundary observable and reports a partial save.
    eval {
        if ($self->can('save_hailo_brains')) {
            my $saved = $self->save_hailo_brains();
            $self->{logger}->log($saved ? 3 : 1,
                $saved
                    ? 'Hailo: per-channel brains saved before exit'
                    : 'Hailo: one or more per-channel brains failed to save')
                if $self->{logger} && $self->{logger}->can('log');
        }
        1;
    };

    # --- DB: safe disconnect ---
    eval {
        if (defined $self->{dbh} && $self->{dbh}) {
            if ($iRetValue != 1146) { } # keep original no-op
            my $dbh = $self->{dbh};
            if (ref($dbh) && eval { $dbh->{Active} }) {
                eval { $dbh->disconnect(); 1 };
            }
        }
        1;
    };

    # --- MB390-B1: release the process-lifetime PID lock and remove only
    # the PID file still owned by this process. ---
    eval {
        $self->releasePidFile() if $self->can('releasePidFile');
        1;
    };

    # --- Raw LOG filehandle: safe close ---
    eval {
        if (defined $self->{LOG}) {
            my $fh = $self->{LOG};
            if (defined(fileno($fh))) {
                eval { local $| = 1; 1; }; # opportunistic flush
                close $fh;
            }
        }
        1;
    };

    # --- Flush object logger if available ---
    eval {
        $self->{logger}->flush()
            if $self->{logger} && $self->{logger}->can('flush');
        1;
    };

    CORE::exit($iRetValue);
}


# Connect to the database
sub dbConnect {
    my ($self) = @_;
    my $conf = $self->{conf};
    my $LOG  = $self->{LOG};

    my $dbname = $conf->get('mysql.MAIN_PROG_DDBNAME');
    my $dbhost = $conf->get('mysql.MAIN_PROG_DBHOST') // 'localhost';
    my $dbport = $conf->get('mysql.MAIN_PROG_DBPORT') // 3306;
    my $dbuser = $conf->get('mysql.MAIN_PROG_DBUSER');
    my $dbpass = $conf->get('mysql.MAIN_PROG_DBPASS');

    my $connectionInfo = "DBI:MariaDB:database=$dbname;host=$dbhost;port=$dbport";

    $self->{logger}->log( 1, "dbConnect() Connecting to Database: $dbname");

    my $dbh;
    unless ($dbh = DBI->connect($connectionInfo, $dbuser, $dbpass, { RaiseError => 0, PrintError => 0 })) {
        $self->{logger}->log( 0, "dbConnect() DBI Error: " . $DBI::errstr);
        $self->{logger}->log( 0, "dbConnect() DBI Native error code: " . ($DBI::err // 'undef'));
        clean_and_exit($self, 3) if defined $DBI::err;
    }

    # MB1653: never attempt driver reconnection inside a statement.
    $dbh->{mariadb_auto_reconnect} = 0;
    $self->{logger}->log( 1, "dbConnect() Connected to $dbname.");

    foreach my $sql (
        "SET NAMES 'utf8'",
        "SET CHARACTER SET utf8",
        "SET COLLATION_CONNECTION = 'utf8_general_ci'",
        "SET time_zone = '+00:00'"
    ) {
        my $sth = $dbh->prepare($sql);
        unless ($sth && $sth->execute()) {
            $self->{logger}->log( 1, "dbConnect() SQL Error: $DBI::errstr Query: $sql");
        }
        $sth->finish;
    }

    $self->{dbh} = $dbh;
}

# Get the database handle
sub getDbh {
	my $self = shift;
	return $self->{dbh};
}

# Check if the USER table exists in the database
sub dbCheckTables {
    my ($self) = shift;
    my $LOG = $self->{LOG};
    my $dbh = $self->{dbh};

    $self->{logger}->log(4, "Checking database schema");

    unless (defined $dbh) {
 $self->{logger}->log(0, " No DBI handle found (dbh is undef). Aborting DB check.");
        $self->{logger}->log(0, "Check your database credentials in mediabot.conf and ensure the user has proper access.");
        clean_and_exit($self, 1);
    }

    # Check USER table exists
    my $sth = $dbh->prepare("SELECT 1 FROM USER LIMIT 1");
    unless ($sth && $sth->execute) {
        $self->{logger}->log(0, "dbCheckTables() SQL Error: $DBI::errstr ($DBI::err)");
        if (defined($DBI::err) && $DBI::err == 1146) {
            $self->{logger}->log(0, "USER table does not exist. Check your database installation.");
            clean_and_exit($self, 1146);
        }
    }
    else {
        $self->{logger}->log(4, "USER table exists");
    }
    $sth->finish;

    # Check USER_HOSTMASK table exists - required since schema migration
    # If missing, the bot cannot match user hostmasks and auth will be broken.
    my $hm_sth = $dbh->prepare(
        "SELECT 1 FROM INFORMATION_SCHEMA.TABLES " .
        "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'USER_HOSTMASK' LIMIT 1"
    );
    $hm_sth->execute;
    my $hm_exists = $hm_sth->fetchrow_arrayref;
    $hm_sth->finish;

    unless ($hm_exists) {
        $self->{logger}->log(0, "");
 $self->{logger}->log(0, "" x 65);
        $self->{logger}->log(0, "  DATABASE MIGRATION REQUIRED");
 $self->{logger}->log(0, "" x 65);
        $self->{logger}->log(0, "  The USER_HOSTMASK table is missing.");
        $self->{logger}->log(0, "  Your database schema needs to be migrated before");
        $self->{logger}->log(0, "  the bot can start.");
        $self->{logger}->log(0, "");
        $self->{logger}->log(0, "  Run as root:");
        $self->{logger}->log(0, "    sudo ./install/db_migrate.sh -c mediabot.conf");
 $self->{logger}->log(0, "" x 65);
        $self->{logger}->log(0, "");
        clean_and_exit($self, 1);
    }

    $self->{logger}->log(4, "USER_HOSTMASK table exists - schema OK");

    # Check USER.hostmasks column is gone (renamed to hostmasks_legacy)
    # This is a soft warning only - the bot can still run.
    my $col_sth = $dbh->prepare(
        "SELECT 1 FROM INFORMATION_SCHEMA.COLUMNS " .
        "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'USER' AND COLUMN_NAME = 'hostmasks' LIMIT 1"
    );
    $col_sth->execute;
    if ($col_sth->fetchrow_arrayref) {
 $self->{logger}->log(0, " USER.hostmasks column still present (not yet renamed to hostmasks_legacy).");
        $self->{logger}->log(0, "  Run sudo ./install/db_migrate.sh -c mediabot.conf to complete migration.");
    }
    $col_sth->finish;
}

# Set the server hostname
sub setServer {
	my ($self, $sServer) = @_;
	$self->{requested_server} = $sServer;
	$self->{server} = $sServer;
}

sub getRequestedServer {
    my ($self) = @_;
    return $self->{requested_server};
}

sub getServerSource {
    my ($self) = @_;
    return $self->{server_source};
}

sub getNetworkName {
    my ($self) = @_;
    return $self->{network_name};
}

sub getServerHostPort {
    my ($self) = @_;
    return ($self->{server_hostname}, $self->{server_port});
}

# Pick a server from the database based on the configured network
sub pickServer {
    my ($self) = @_;
    my $conf = $self->{conf};
    my $dbh  = $self->{dbh};

    $self->{network_name}  = undef;
    $self->{server_source} = undef;

    my $requested_server = $self->{requested_server};

    if (!defined($requested_server) || $requested_server eq "") {
        my $network_name = $conf->get('connection.CONN_SERVER_NETWORK');
        $self->{network_name} = $network_name;

        unless ($network_name) {
            $self->{logger}->log(0, "No CONN_SERVER_NETWORK defined in $self->{config_file}");
            _log_configure_hint($self);
            clean_and_exit($self, 4);
        }

        my $count_query = "
            SELECT COUNT(*) AS server_count
            FROM NETWORK
            JOIN SERVERS ON SERVERS.id_network = NETWORK.id_network
            WHERE NETWORK.network_name = ?
        ";
        # COUNT always returns one row. Only a confirmed zero warrants
        # configuration advice. Never fall back to a previous selection.
        delete @{$self}{qw(server server_hostname server_port)};
        my $stage = 'count';
        my $ok = eval {
            my ($count) = $dbh->selectrow_array($count_query, undef, $network_name);
            die "missing count" unless defined($count) && $count =~ /\A[0-9]+\z/;
            if ($count > 0) {
                $stage = 'select';
                my $offset = int(rand($count));
                my $sQuery = "
                    SELECT SERVERS.server_hostname
                    FROM NETWORK
                    JOIN SERVERS ON SERVERS.id_network = NETWORK.id_network
                    WHERE NETWORK.network_name = ?
                    ORDER BY SERVERS.id_server
                    LIMIT 1 OFFSET $offset
                ";
                my ($host) = $dbh->selectrow_array($sQuery, undef, $network_name);
                die "missing server row" unless defined($host) && length($host);
                $self->{server} = $host;
                $self->{server_source} = 'network-db';
            }
            1;
        };
        unless ($ok) {
            $self->{logger}->log(0, "IRC server lookup failed at SQL $stage for network '$network_name'");
            return if $self->{irc_reconnect_in_progress};
            return clean_and_exit($self, 1);
        }

        unless ($self->{server}) {
            $self->{logger}->log(0, "No server found for network $network_name defined in $self->{config_file}");
            _log_configure_hint($self);
            clean_and_exit($self, 4);
        }

        $self->{logger}->log(1, "Picked $self->{server} from network '$network_name'");
    } else {
        $self->{server} = $requested_server;
        $self->{server_source} = 'requested-server';
        $self->{network_name} = $conf->get('connection.CONN_SERVER_NETWORK');

        $self->{logger}->log(1, "Picked $self->{server} from requested server override");
    }

    # Parse hostname[:port]
    if ($self->{server} =~ /:/) {
        ($self->{server_hostname}, $self->{server_port}) = split(/:/, $self->{server}, 2);
    } else {
        $self->{server_hostname} = $self->{server};
        $self->{server_port} = 6667;
    }

    $self->{logger}->log(
        4,
        "Using host $self->{server_hostname}, port $self->{server_port}, source=$self->{server_source}, network=" .
        (defined $self->{network_name} ? $self->{network_name} : '<undef>')
    );
}

# Log a hint to run ./configure if no server is set
sub _log_configure_hint {
    my ($self) = @_;
    $self->{logger}->log(1, "Run ./configure at first use or ./configure -s to set it properly");
}

# Get server hostname
sub getServerHostname {
	my $self = shift;
	return $self->{server_hostname};
}

# Get server port
sub getServerPort {
	my $self = shift;
	return $self->{server_port};
}

# Set loop
sub setLoop {
	my ($self,$loop) = @_;
	$self->{loop} = $loop;
}

# Get loop
sub getLoop {
	my $self = shift;
	return $self->{loop};
}

# Refresh channel information from the database and update the Channel objects
sub refresh_channel_hashes {
    my ($self) = @_;
    return if $self->getQuit || $self->{_channel_refresh_pending};
    my @fields = qw(description topic tmdb_lang timezone key);
    my %before;
    for my $name (keys %{ $self->{channels} // {} }) {
        my $obj = $self->{channels}{lc $name} or next;
        $before{lc $name} = {
            object => $obj, revision => $obj->{_cache_revision} // 0,
            values => { map { $_ => $obj->{$_} } @fields },
        };
    }
    return unless keys %before;

    my $read = sub {
        my $owner = $self->{db};
        $self->{dbh}{InactiveDestroy} = 1 if $self->{dbh};
        $owner->{dbh}{InactiveDestroy} = 1 if $owner->{dbh};
        my ($dbh) = $owner->connect_isolated_handle;
        die "channel cache connection unavailable\n" unless $dbh;
        my ($sth, %db_info);
        my $ok = eval {
            $sth = $dbh->prepare(q{
                SELECT id_channel, name, description, topic, tmdb_lang, timezone, `key`
                FROM CHANNEL
            }) or die;
            $sth->execute or die;
            while (my $ref = $sth->fetchrow_hashref) {
                die unless defined $ref->{name} && defined $ref->{id_channel};
                next unless exists $before{lc $ref->{name}};
                die if exists $db_info{lc $ref->{name}};
                die if grep { !exists $ref->{$_} || ref($ref->{$_}) } @fields;
                $db_info{ lc($ref->{name}) } = $ref;
            }
            die if $sth->err;
            1;
        };
        eval { $sth->finish } if $sth;
        eval { $dbh->disconnect };
        die "incomplete channel cache read\n" unless $ok;
        return \%db_info;
    };

    my $token = $self->{_channel_refresh_pending} = {};
    my $finish = sub {
        my ($result) = @_;
        return unless $self->{_channel_refresh_pending}
            && $self->{_channel_refresh_pending} == $token;
        delete $self->{_channel_refresh_pending};
        return if $self->getQuit;
        unless ($result->{ok} && ref($result->{value}) eq 'HASH') {
            $self->{logger}->log(1, 'refresh_channel_hashes: cache retained (' .
                ($result->{error} // 'worker unavailable') . ')');
            return;
        }
        my %db_info = %{ $result->{value} };
        CHANNEL: for my $chan_name (keys %before) {
            my $chan_key = lc($chan_name);
            my $chan_obj = $self->{channels}{lc $chan_name} or next;
            my $old = $before{$chan_key};
            next unless refaddr($chan_obj) == refaddr($old->{object});
            next unless ($chan_obj->{_cache_revision} // 0) == $old->{revision};
            unless (exists $db_info{$chan_key}) {
                $self->{logger}->log(1, "Channel $chan_name not found in DB during refresh");
                next;
            }
            my $ref = $db_info{$chan_key};
            next unless ref($ref) eq 'HASH' && defined $chan_obj->{id}
                && defined $ref->{id_channel} && $chan_obj->{id} eq $ref->{id_channel};
            # Also protect direct changes outside the confirmed setters.
            for my $field (@fields) {
                my ($then, $now) = ($old->{values}{$field}, $chan_obj->{$field});
                next CHANNEL if defined($then) != defined($now)
                    || (defined($then) && $then ne $now);
                next CHANNEL unless exists $ref->{$field} && !ref($ref->{$field});
            }
            $ref->{timezone} ||= 'UTC';
            @{$chan_obj}{@fields} = @{$ref}{@fields};
        }
    };
    my $worker = eval {
        require Mediabot::AsyncWorker;
        Mediabot::AsyncWorker->start(
            loop => $self->getLoop, label => 'channel_cache_refresh',
            timeout => 30, max_output => 2 * 1024 * 1024,
            child => $read, on_done => $finish,
        );
    };
    $finish->({ok => 0}) unless $worker;
    return;
}

# Set IRC object
sub setIrc {
    my ($self, $irc) = @_;
    if ((refaddr($self->{irc}) // 0) != (refaddr($irc) // 0)) {
        my $old_irc = $self->{irc};
        my $notices = delete $self->{_notice_queue_timers};
        my $flood = delete $self->{_flood_outq};
        delete @{$self}{qw(_output_rules _output_rules_batch)};
        my $privmsg = delete $self->{_external_ai_output_queues};
        # Membership, partial NAMES and completion markers describe the old
        # transport. Retire them before cleanup can publish successor state.
        delete @{$self}{qw(hChannelsNicks hChannelsNicksTmp hChannelsNicksEnd)};
        # Publish before cleanup: reentrant sends belong to the new transport,
        # and a nested setIrc must not be overwritten after cleanup returns.
        $self->{irc} = $irc;
        if ($old_irc && $self->{rss_runtime}) {
            $self->{rss_runtime}->retire_irc_output;
        }
        if ($old_irc && eval { $old_irc->can('retire_output') }) {
            eval { $old_irc->retire_output; 1 } or do {
                eval { $self->{logger}->log(1, 'IRC output retirement cleanup failed') if $self->{logger}; };
            };
        }
        if ($flood) {
            require Mediabot::IRC::DeferredOutput;
            Mediabot::IRC::DeferredOutput::retire_flood_queues($self, $flood);
        }
        if ($notices || $privmsg) {
            require Mediabot::IRC::PacedOutput;
            Mediabot::IRC::PacedOutput::retire_privmsg_queues($self, $privmsg);
            Mediabot::IRC::PacedOutput::retire_notice_timers($self, $notices);
        }
    } else {
        $self->{irc} = $irc;
    }
    return $irc;
}

# Get IRC object
sub getIrc {
	my $self = shift;
	return $self->{irc};
}

# Get connection nick
sub getConnectionNick {
	my $self = shift;
	my $conf = $self->{conf};

	my $sConnectionNick = $conf->get('connection.CONN_NICK');
	my $network_type    = $conf->get('connection.CONN_NETWORK_TYPE');
	my $usermode        = $conf->get('connection.CONN_USERMODE');

	if (defined($network_type) && $network_type == 1 && defined($usermode) && $usermode =~ /x/) {
		my @chars = ("A".."Z", "a".."z");
		my $string;
		$string .= $chars[rand @chars] for 1..8;
		$sConnectionNick = $string . (int(rand(100)) + 10);
	}

	$self->{logger}->log( 0, "Connection nick: $sConnectionNick");
	return $sConnectionNick;
}

# Get server password
sub getServerPass {
	my $self = shift;
	my $conf = $self->{conf};
	return $conf->get('connection.CONN_PASS') // "";
}

# Get nick trigger status
sub getNickTrigger {
	my $self = shift;
	my $conf = $self->{conf};
	return $conf->get('main.NICK_TRIGGER') // 0;
}

# Get IRC username from configuration
sub getIrcName {
	my $self = shift;
	my $conf = $self->{conf};
	return $conf->get('connection.CONN_IRCNAME');
}

# Get nick info from a message
sub getMessageNickIdentHost {
	my ($self,$message) = @_;
	my $sNick = $message->prefix;
	$sNick =~ s/!.*$//;
	my $sIdent = $message->prefix;
	$sIdent =~ s/^.*!//;
	$sIdent =~ s/@.*$//;
	my $sHost = $message->prefix;
	$sHost =~ s/^.*@//;
	return ($sNick,$sIdent,$sHost);
}

# DEPRECATED: use $self->{channels}{lc $name}->get_id instead
sub joinChannels {
    my ($self) = @_;

    my $loop = eval { $self->getLoop };
    my $schedule = Mediabot::IRC::JoinSchedule->new($self, $loop);
    my @channels = sort {
        (($a->get_name // '') cmp ($b->get_name // ''))
    } grep {
        $_->get_auto_join && (($_->get_description // '') ne 'console')
    } values %{ $self->{channels} // {} };

    if (!@channels) {
        $self->{logger}->log(0, "No channel to auto join");
        return;
    }

    $self->{logger}->log(0, "Auto join channels");

    my $join_step = 1.5;
    my $who_delay = 3;

    for my $idx (0 .. $#channels) {
        my $chan = $channels[$idx];
        my $name = $chan->get_name;
        my $key  = $chan->get_key;

        if ($self->{metrics}) {
            $self->{metrics}->set('mediabot_channel_autojoin', 1, { channel => $name });
        }

        my $do_join = sub {
            return unless $schedule->current;

            joinChannel($self, $name, $key);
            $self->{logger}->log(2, "NS3: joining channel $name (throttled)");

            $self->{metrics}->inc('mediabot_netsplit_rejoins_total', { channel => $name })
                if $self->{metrics};

            # NS4: refresh nicklist quickly after JOIN instead of waiting for
            # the periodic nicklist refresh interval.
            if ($loop) {
                $schedule->after($who_delay, sub {
                    eval { $self->{irc}->send_message('WHO', undef, $name) };
                    $self->{logger}->log(4, "NS4: WHO requested for $name after JOIN")
                        if $self->{logger};
                });
            }
        };

        my $delay = $idx * $join_step;

        if ($loop && $delay > 0) {
            $schedule->after($delay, $do_join);

            $self->{logger}->log(2, sprintf("NS3: scheduled JOIN %s in %.1fs", $name, $delay));
        }
        else {
            $do_join->();
        }
    }
}

# mb86-R1: _dispatch_radio — sous-handler centralisé pour toutes les commandes radio
# Évite de dupliquer 17 entrées sub { handler($ctx) } dans la dispatch table.
sub _dispatch_radio {
    my ($ctx, $cmd) = @_;
    if ($cmd eq 'deltrack') {
        require Mediabot::Radio::Public;
        return Mediabot::Radio::Public::delete_track($ctx);
    }
    if ($cmd eq 'radioqueue' || $cmd eq 'nextsong' || $cmd eq 'queue') {
        require Mediabot::Radio::Public;
        return Mediabot::Radio::Public::inspect_queue($ctx, $cmd)
            if Mediabot::Radio::Public::enabled($ctx);
        return if $cmd eq 'queue';
    }
    # MB734: guests may request tracks only on a +Radio channel.
    # Existing private/Master controls keep their historical access checks.
    if ($cmd eq 'play' || $cmd eq 'rplay') {
        require Mediabot::Radio::Public;
        return Mediabot::Radio::Public::submit($ctx, $cmd)
            if Mediabot::Radio::Public::enabled($ctx);
        return if $cmd eq 'rplay';
    }
    my %radio_map = (
        song            => \&song_ctx,
        radiostatus     => \&radioStatus_ctx,
        radiomounts     => \&radioMounts_ctx,
        listeners       => \&displayRadioListeners_ctx,
        nextsong        => \&radioNext_ctx,
        play            => \&radioPlay_ctx,
        radioimport     => \&radioImport_ctx,
        radioimportdir  => \&radioImportDir_ctx,
        radioqueue      => \&radioQueue_ctx,
        radiocheck      => \&radioCheck_ctx,
        radiocache      => \&radioCache_ctx,
        radiocacheprune => \&radioCachePrune_ctx,
        radiodlstatus   => \&radioDlStatus_ctx,
        radiodlcancel   => \&radioDlCancel_ctx,
        radiopush       => \&radioPush_ctx,
        radioskip       => \&radioSkip_ctx,
        radioflush      => \&radioFlush_ctx,
    );
    my $handler = $radio_map{$cmd};
    return $handler->($ctx) if $handler;
}

# Handle public commands
# mb614-B1: replie un nom de commande sur sa forme ASCII minuscule.
# Accepte indifféremment des OCTETS utf-8 (ce que livre la socket IRC), une
# chaîne de caractères déjà décodée, ou du latin-1, et rend une clé sans
# diacritique : « actualités », « actualitÃ©s » et « ACTUALITES » tombent tous
# sur 'actualites'. Un nom déjà ASCII ressort inchangé — le chemin normal ne
# paie rien.
sub _fold_command_name {
    my ($name) = @_;
    return '' unless defined $name && !ref $name;
    return lc $name if $name !~ /[^\x00-\x7F]/;   # ASCII pur : rien à faire

    my $text = $name;
    unless (utf8::is_utf8($text)) {
        my $decoded = eval { Encode::decode('UTF-8', $text, Encode::FB_CROAK()) };
        $text = defined $decoded ? $decoded
              : eval { Encode::decode('iso-8859-1', $name) } // $name;
    }
    $text = lc $text;

    my %fold = (
        "\x{e0}" => 'a', "\x{e1}" => 'a', "\x{e2}" => 'a', "\x{e3}" => 'a',
        "\x{e4}" => 'a', "\x{e5}" => 'a', "\x{e7}" => 'c',
        "\x{e8}" => 'e', "\x{e9}" => 'e', "\x{ea}" => 'e', "\x{eb}" => 'e',
        "\x{ec}" => 'i', "\x{ed}" => 'i', "\x{ee}" => 'i', "\x{ef}" => 'i',
        "\x{f1}" => 'n',
        "\x{f2}" => 'o', "\x{f3}" => 'o', "\x{f4}" => 'o', "\x{f5}" => 'o',
        "\x{f6}" => 'o',
        "\x{f9}" => 'u', "\x{fa}" => 'u', "\x{fb}" => 'u', "\x{fc}" => 'u',
        "\x{fd}" => 'y', "\x{ff}" => 'y',
    );
    $text =~ s/([^\x00-\x7F])/$fold{$1} \/\/ $1/ge;
    return $text;
}

# MB749: executable public built-ins live in the registry itself.
# Each closure receives the current Mediabot::Context explicitly.
sub _builtin_public_command_handlers {
    return (
        die          => sub { my ($ctx) = @_; mbQuit_ctx($ctx) },
        nick         => sub { my ($ctx) = @_; mbChangeNick_ctx($ctx) },
        addtimer     => sub { my ($ctx) = @_; mbAddTimer_ctx($ctx) },
        remtimer     => sub { my ($ctx) = @_; mbRemTimer_ctx($ctx) },
        timers       => sub { my ($ctx) = @_; mbTimers_ctx($ctx) },
        msg          => sub { my ($ctx) = @_; msgCmd_ctx($ctx) },
        say          => sub { my ($ctx) = @_; sayChannel_ctx($ctx) },
        act          => sub { my ($ctx) = @_; actChannel_ctx($ctx) },
        cstat        => sub { my ($ctx) = @_; userCstat_ctx($ctx) },
        status       => sub { my ($ctx) = @_; mbStatus_ctx($ctx) },
        echo         => sub { my ($ctx) = @_; mbEcho($ctx) },
        adduser      => sub { my ($ctx) = @_; addUser_ctx($ctx) },
        useradd      => sub { my ($ctx) = @_; addUser_ctx($ctx) }, # legacy alias
        deluser      => sub { my ($ctx) = @_; delUser_ctx($ctx) },
        users        => sub { my ($ctx) = @_; userStats_ctx($ctx) },
        userinfo     => sub { my ($ctx) = @_; userInfo_ctx($ctx) },
        addhost      => sub { my ($ctx) = @_; addUserHost_ctx($ctx) },
        addchan      => sub { my ($ctx) = @_; addChannel_ctx($ctx) },
        chanset      => sub { my ($ctx) = @_; channelSet_ctx($ctx) },
        purge        => sub { my ($ctx) = @_; purgeChannel_ctx($ctx) },
        part         => sub { my ($ctx) = @_; channelPart_ctx($ctx) },
        join         => sub { my ($ctx) = @_; channelJoin_ctx($ctx) },
        add          => sub { my ($ctx) = @_; channelAddUser_ctx($ctx) },
        del          => sub { my ($ctx) = @_; channelDelUser_ctx($ctx) },
        modinfo      => sub { my ($ctx) = @_; userModinfo_ctx($ctx) },
        op           => sub { my ($ctx) = @_; userOpChannel_ctx($ctx) },
        deop         => sub { my ($ctx) = @_; userDeopChannel_ctx($ctx) },
        invite       => sub { my ($ctx) = @_; userInviteChannel_ctx($ctx) },
        voice        => sub { my ($ctx) = @_; userVoiceChannel_ctx($ctx) },
        devoice      => sub { my ($ctx) = @_; userDevoiceChannel_ctx($ctx) },
        kick         => sub { my ($ctx) = @_; userKickChannel_ctx($ctx) },
        ban          => sub { my ($ctx) = @_; channelBan_ctx($ctx) },
        kickban      => sub { my ($ctx) = @_; channelKickBan_ctx($ctx) },
        kb           => sub { my ($ctx) = @_; channelKickBan_ctx($ctx) },
        unban        => sub { my ($ctx) = @_; channelUnban_ctx($ctx) },
        bans         => sub { my ($ctx) = @_; channelBans_ctx($ctx) },
        showcommands => sub { my ($ctx) = @_; userShowcommandsChannel_ctx($ctx) },
        chaninfo     => sub { my ($ctx) = @_; userChannelInfo_ctx($ctx) },
        chanlist     => sub { my ($ctx) = @_; channelList_ctx($ctx) },
        channels     => sub { my ($ctx) = @_; channelList_ctx($ctx) },
        channellist  => sub { my ($ctx) = @_; channelList_ctx($ctx) },
        whoami       => sub { my ($ctx) = @_; userWhoAmI_ctx($ctx) },
        auth         => sub { my ($ctx) = @_; userAuthNick_ctx($ctx) },
        verify       => sub { my ($ctx) = @_; userVerifyNick_ctx($ctx) },
        access       => sub { my ($ctx) = @_; userAccessChannel_ctx($ctx) },
        addcmd       => sub { my ($ctx) = @_; mbDbAddCommand_ctx($ctx) },
        remcmd       => sub { my ($ctx) = @_; mbDbRemCommand_ctx($ctx) },
        modcmd       => sub { my ($ctx) = @_; mbDbModCommand_ctx($ctx) },
        mvcmd        => sub { my ($ctx) = @_; mbDbMvCommand_ctx($ctx) },
        chowncmd     => sub { my ($ctx) = @_; mbChownCommand_ctx($ctx) },
        showcmd      => sub { my ($ctx) = @_; mbDbShowCommand_ctx($ctx) },
        testcmd      => sub { my ($ctx) = @_; mbDbTestCommand_ctx($ctx) },
        cmdvars      => sub { my ($ctx) = @_; mbDbCommandVars_ctx($ctx) },
        chanstatlines => sub { my ($ctx) = @_; channelStatLines_ctx($ctx) },
        whotalk      => sub { my ($ctx) = @_; whoTalk_ctx($ctx) },
        whotalks     => sub { my ($ctx) = @_; whoTalk_ctx($ctx) },
        countcmd     => sub { my ($ctx) = @_; mbCountCommand_ctx($ctx) },
        topcmd       => sub { my ($ctx) = @_; mbTopCommand_ctx($ctx) },
        popcmd       => sub { my ($ctx) = @_; mbPopCommand_ctx($ctx) },
        searchcmd    => sub { my ($ctx) = @_; mbDbSearchCommand_ctx($ctx) },
        lastma      => sub { my ($ctx) = @_; require Mediabot::AI::MetaRuntime; Mediabot::AI::MetaRuntime::lastma_ctx($ctx) },
        lastcmd      => sub { my ($ctx) = @_; mbLastCommand_ctx($ctx) },
        owncmd       => sub { my ($ctx) = @_; mbDbOwnersCommand_ctx($ctx) },
        holdcmd      => sub { my ($ctx) = @_; mbDbHoldCommand_ctx($ctx) },
        addcatcmd    => sub { my ($ctx) = @_; mbDbAddCategoryCommand_ctx($ctx) },
        chcatcmd     => sub { my ($ctx) = @_; mbDbChangeCategoryCommand_ctx($ctx) },
        topsay       => sub { my ($ctx) = @_; userTopSay_ctx($ctx) },
        checkhostchan => sub { my ($ctx) = @_; mbDbCheckHostnameNickChan_ctx($ctx) },
        checkhost    => sub { my ($ctx) = @_; mbDbCheckHostnameNick_ctx($ctx) },
        checknick    => sub { my ($ctx) = @_; mbDbCheckNickHostname_ctx($ctx) },
        greet        => sub { my ($ctx) = @_; userGreet_ctx($ctx) },
        nicklist     => sub { my ($ctx) = @_; channelNickList_ctx($ctx) },
        rnick        => sub { my ($ctx) = @_; randomChannelNick_ctx($ctx) },
        birthdate    => sub { my ($ctx) = @_; displayBirthDate_ctx($ctx) },
        colors       => sub { my ($ctx) = @_; mbColors_ctx($ctx) },
        seen         => sub { my ($ctx) = @_; mbSeen_ctx($ctx) },
        # mb583-B1: les commandes CARRIERE (scans/GROUP BY sur CHANNEL_LOG
        # potentiellement enorme) partent en worker forke — la boucle
        # d'evenements ne gele plus jamais (terrain : « m lb » a fige le bot
        # 60 s puis MariaDB a tue la requete). Les subs restent INCHANGEES :
        # l'enfant collecte leurs botPrivmsg/botNotice en intents, le parent
        # les rejoue (AntiFlood/NoColors/file mb568 s'appliquent au rejeu).
        # last/seen/quotes restent synchrones : LIMIT indexes, rapides.
        stats        => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'stats',     sub { mbStats_ctx($ctx) }) },
        top          => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'top',       sub { mbTop_ctx($ctx) }) },
        calc         => sub { my ($ctx) = @_; mbCalc_ctx($ctx) },
        convert      => sub { my ($ctx) = @_; mbConvert_ctx($ctx) },     # mb479: unit conversion
        '8ball'      => sub { my ($ctx) = @_; mb8ball_ctx($ctx) },
        remind       => sub { my ($ctx) = @_; mbRemind_ctx($ctx) },
        remindlist   => sub { my ($ctx) = @_; mbRemindList_ctx($ctx) },
        tell         => sub { my ($ctx) = @_; mbRemind_ctx($ctx) },   # mb474: leave a message, delivered when the target returns
        calclast     => sub { my ($ctx) = @_; mbCalcLast_ctx($ctx) },
        wordcount    => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'wordcount', sub { mbWordCount_ctx($ctx) }) },
        alias        => sub { my ($ctx) = @_; mbAlias_ctx($ctx) },
        streak       => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'streak',    sub { mbStreak_ctx($ctx) }) },
        slap         => sub { my ($ctx) = @_; mbSlap_ctx($ctx) },
        karma        => sub { my ($ctx) = @_; mbKarma_ctx($ctx) },
        karmatop     => sub { my ($ctx) = @_; mbKarmaTop_ctx($ctx) },
        karmareset   => sub { my ($ctx) = @_; mbKarmaReset_ctx($ctx) },
        karmadiff    => sub { my ($ctx) = @_; mbKarmaDiff_ctx($ctx) },
        karmgraph    => sub { my ($ctx) = @_; mbKarmaGraph_ctx($ctx) },
        triviastop   => sub { my ($ctx) = @_; mbTriviaStop_ctx($ctx) },
        karmawatch   => sub { my ($ctx) = @_; mbKarmaWatch_ctx($ctx) },
        remindsnooze => sub { my ($ctx) = @_; mbRemindSnooze_ctx($ctx) },
        karmainfo    => sub { my ($ctx) = @_; mbKarmaInfo_ctx($ctx) },
        triviareset  => sub { my ($ctx) = @_; mbTriviaReset_ctx($ctx) },
        triviatop    => sub { my ($ctx) = @_; mbTriviaTop_ctx($ctx) },
        pollextend   => sub { my ($ctx) = @_; mbPollExtend_ctx($ctx) },
        karmahist    => sub { my ($ctx) = @_; mbKarmaHist_ctx($ctx) },
        roll         => sub { my ($ctx) = @_; mbRoll_ctx($ctx) },
        flip         => sub { my ($ctx) = @_; mbFlip_ctx($ctx) },
        choose       => sub { my ($ctx) = @_; mbChoose_ctx($ctx) },
        morse        => sub { my ($ctx) = @_; mbMorse_ctx($ctx) },
        abbrev       => sub { my ($ctx) = @_; mbAbbrev_ctx($ctx) },
        compare      => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'compare',   sub { mbCompare_ctx($ctx) }) },
        heatmap      => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'heatmap',   sub { mbHeatmap_ctx($ctx) }) },
        monthstats   => sub { my ($ctx) = @_; mbMonthStats_ctx($ctx) },
        define       => sub { my ($ctx) = @_; mbDefine_ctx($ctx) },
        wikipedia    => sub { my ($ctx) = @_; mbWikipedia_ctx($ctx) },
        ddg          => sub { my ($ctx) = @_; mbDDG_ctx($ctx) },
        trivia       => sub { my ($ctx) = @_; mbTrivia_ctx($ctx) },
        triviascore  => sub { my ($ctx) = @_; mbTriviaScore_ctx($ctx) },
        active       => sub { my ($ctx) = @_; mbActive_ctx($ctx) },
        when         => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'when',      sub { mbWhen_ctx($ctx) }) },
        # mb115: système d'achievements + profil + radar
        achievements => sub { my ($ctx) = @_; mbAchievements_ctx($ctx) },
        achievs      => sub { my ($ctx) = @_; mbAchievements_ctx($ctx) },   # alias court
        profil       => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'profil',    sub { mbProfil_ctx($ctx) }) },
        profile      => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'profil',    sub { mbProfil_ctx($ctx) }) },          # alias en anglais
        radar        => sub { my ($ctx) = @_; mbRadar_ctx($ctx) },

        # mb613-B1: actualites (Tavily + synthese Claude). Deux appels reseau
        # a la suite -> worker, comme les commandes de carriere (mb583).
        # mb614-B1: clés ASCII seulement — 'actualités' et 'actualité' y
        # arrivent par le repliement de _fold_command_name. Singulier et
        # pluriel sont acceptés : c'est le même geste.
        actualites   => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'actualites', sub { Mediabot::External::News::mbNews_ctx($ctx) }) },
        actualite    => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'actualites', sub { Mediabot::External::News::mbNews_ctx($ctx) }) },
        actu         => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'actualites', sub { Mediabot::External::News::mbNews_ctx($ctx) }) },
        news         => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'actualites', sub { Mediabot::External::News::mbNews_ctx($ctx) }) },
        rss          => sub { my ($ctx) = @_; Mediabot::RSS::Commands::mbRss_ctx($ctx) },
        randomquote  => sub { my ($ctx) = @_; Mediabot::RandomQuote::Commands::mbRandomQuote_ctx($ctx) },
        vdm          => sub { my ($ctx) = @_; Mediabot::VDM::Runtime::mbVdm_ctx($ctx) },
        dtc          => sub { my ($ctx) = @_; Mediabot::DTC::Commands::dispatch_ctx($ctx) },
        bashfr       => sub { my ($ctx) = @_; Mediabot::DTC::Commands::dispatch_ctx($ctx) },

        # mb116: dashboard de canal + duel + horoscope
        dashboard    => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'dashboard', sub { mbDashboard_ctx($ctx) }) },
        chanstats    => sub { my ($ctx) = @_; mbDashboard_ctx($ctx) },        # alias
        duel         => sub { my ($ctx) = @_; mbDuel_ctx($ctx) },
        # mb620-B1: la commande interroge une API -> worker (la facade de
        # sortie couvre les deux chemins d'appel depuis mb615).
        horoscope    => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'horoscope', sub { mbHoroscope_ctx($ctx) }) },
        horo         => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'horoscope', sub { mbHoroscope_ctx($ctx) }) }, # alias court, meme worker

        # mb117: compat + quotegame + mood
        compat       => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'compat',    sub { mbCompat_ctx($ctx) }) },
        affinity     => sub { my ($ctx) = @_; mbCompat_ctx($ctx) },           # alias EN
        quotegame    => sub { my ($ctx) = @_; mbQuotegame_ctx($ctx) },
        qg           => sub { my ($ctx) = @_; mbQuotegame_ctx($ctx) },        # alias court
        mood         => sub { my ($ctx) = @_; mbMood_ctx($ctx) },
        milestone    => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'milestone', sub { mbMilestone_ctx($ctx) }) },
        milestones   => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'milestone', sub { mbMilestone_ctx($ctx) }) },
        ambiance     => sub { my ($ctx) = @_; mbMood_ctx($ctx) },             # alias FR

        # mb118: leaderboard + chronos
        # Keep the historical !top command mapped to mbTop_ctx above.
        # Leaderboard aliases are !leaderboard and !lb.
        # mb629-B1: le palmares est reserve aux Administrateurs. La porte est
        # posee AVANT le fork : un refus ne doit pas couter un worker, et le
        # message de refus part du parent comme pour toute autre commande de
        # niveau.
        leaderboard  => sub { my ($ctx) = @_; $ctx->require_level('Administrator')
                              && Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'leaderboard', sub { mbLeaderboard_ctx($ctx) }) },
        lb           => sub { my ($ctx) = @_; $ctx->require_level('Administrator')
                              && Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'leaderboard', sub { mbLeaderboard_ctx($ctx) }) },      # alias court
        awards       => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'awards', sub { mbAwards_ctx($ctx) }) }, # mb666
        yearbook     => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'yearbook', sub { mbYearbook_ctx($ctx) }) }, # mb667
        chronos      => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'chronos',  sub { mbChronos_ctx($ctx) }) },
        chrono       => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'chronos',  sub { mbChronos_ctx($ctx) }) },          # alias court
        timeline     => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'chronos',  sub { mbChronos_ctx($ctx) }) },          # alias EN
        features     => sub { my ($ctx) = @_; mbFeatures_ctx($ctx) },
        capabilities => sub { my ($ctx) = @_; mbFeatures_ctx($ctx) },
        caps         => sub { my ($ctx) = @_; mbFeatures_ctx($ctx) },
        observatory  => sub { my ($ctx) = @_; mbObservatory_ctx($ctx) },
        obs          => sub { my ($ctx) = @_; mbObservatory_ctx($ctx) },
        recap        => sub { my ($ctx) = @_; mbRecap_ctx($ctx) },       # mb472: catch-up summary
        onthisday    => sub { my ($ctx) = @_; mbOnThisDay_ctx($ctx) },    # mb489: history nostalgia
        otd          => sub { my ($ctx) = @_; mbOnThisDay_ctx($ctx) },
        memory       => sub { my ($ctx) = @_; Mediabot::CommandAsync::run_ctx_async($ctx->bot, $ctx, 'memory', sub { mbMemory_ctx($ctx) }) }, # mb664
        learn        => sub { my ($ctx) = @_; mbLearn_ctx($ctx) },        # mb476: factoids
        whatis       => sub { my ($ctx) = @_; mbWhatis_ctx($ctx) },
        forget       => sub { my ($ctx) = @_; mbForget_ctx($ctx) },
        factoids     => sub { my ($ctx) = @_; mbFactoids_ctx($ctx) },
        factoid      => sub { my ($ctx) = @_; mbFactoid_ctx($ctx) },     # mb478: factoid details
        quotecount   => sub { my ($ctx) = @_;
            my @a = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
            mbQuoteCount_ctx($ctx->bot, $ctx->nick, $ctx->channel, @a) },

        topquote     => sub { my ($ctx) = @_;
            my @a = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
            mbTopQuote_ctx($ctx->bot, $ctx->nick, $ctx->channel, @a) },
        halloffame   => sub { my ($ctx) = @_;
            my @a = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
            mbTopQuote_ctx($ctx->bot, $ctx->nick, $ctx->channel, @a) },

        last         => sub { my ($ctx) = @_; mbLast_ctx($ctx) },
        poll         => sub { my ($ctx) = @_; mbPoll_ctx($ctx) },
        vote         => sub { my ($ctx) = @_; mbVote_ctx($ctx) },
        pollresult   => sub { my ($ctx) = @_; mbPollResult_ctx($ctx) },
        pollstatus   => sub { my ($ctx) = @_; mbPollStatus_ctx($ctx) },
        pollvoters   => sub { my ($ctx) = @_; mbPollVoters_ctx($ctx) },
        unvote       => sub { my ($ctx) = @_; mbUnvote_ctx($ctx) },
        pollstop     => sub { my ($ctx) = @_; mbPollStop_ctx($ctx) },
        note         => sub { my ($ctx) = @_; mbNote_ctx($ctx) },
        notes        => sub { my ($ctx) = @_; mbNotes_ctx($ctx) },
        date         => sub { my ($ctx) = @_; displayDate_ctx($ctx) },
        lumiere      => sub { my ($ctx) = @_; Mediabot::External::Daylight::dispatch_ctx($ctx) },
        daylight     => sub { my ($ctx) = @_; Mediabot::External::Daylight::dispatch_ctx($ctx) },
        iss          => sub { my ($ctx) = @_; Mediabot::External::ISS::dispatch_ctx($ctx) },
        livre        => sub { my ($ctx) = @_; Mediabot::External::OpenLibrary::dispatch_ctx($ctx) },
        book         => sub { my ($ctx) = @_; Mediabot::External::OpenLibrary::dispatch_ctx($ctx) },
        weather      => sub { my ($ctx) = @_; Mediabot::External::Weather::dispatch_ctx($ctx) },
        meteo        => sub { my ($ctx) = @_; Mediabot::External::Weather::dispatch_ctx($ctx) },
        previsions   => sub { my ($ctx) = @_; Mediabot::External::Weather::dispatch_ctx($ctx) },
        addbadword   => sub { my ($ctx) = @_; channelAddBadword_ctx($ctx) },
        rembadword   => sub { my ($ctx) = @_; channelRemBadword_ctx($ctx) },
        ignores      => sub { my ($ctx) = @_; IgnoresList_ctx($ctx) },
        ignore       => sub { my ($ctx) = @_; addIgnore_ctx($ctx) },
        unignore     => sub { my ($ctx) = @_; delIgnore_ctx($ctx) },
        yt           => sub { my ($ctx) = @_;
            my @a = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
            if (@a && lc($a[0]) eq 'search') {
                shift @{ $ctx->args };
                ytSearch_ctx($ctx);
            } else {
                youtubeSearch_ctx($ctx);
            }
        },
        # mb86-R1: commandes radio regroupées via _dispatch_radio
        song           => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiostatus    => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiomounts    => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        listeners      => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        nextsong       => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        deltrack       => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        play           => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        rplay         => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radioimport    => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radioimportdir => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radioqueue     => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        queue          => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiocheck     => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiocache     => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiocacheprune => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiodlstatus  => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiodlcancel  => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radiopush      => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radioskip      => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        radioflush     => sub { my ($ctx) = @_; _dispatch_radio($ctx, $ctx->command) },
        addresponder => sub { my ($ctx) = @_; addResponder_ctx($ctx) },
        delresponder => sub { my ($ctx) = @_; delResponder_ctx($ctx) },
        lastcom      => sub { my ($ctx) = @_; lastCom_ctx($ctx) },
        q            => sub { my ($ctx) = @_; mbQuotes_ctx($ctx) },
        quote        => sub { my ($ctx) = @_;
            my @a = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
            if (@a && lc($a[0]) eq 'add') {
                return mbQuotes_ctx($ctx);
            } elsif (@a && lc($a[0]) eq 'count') {
                shift @a;
                mbQuoteCount_ctx($ctx->bot, $ctx->nick, $ctx->channel, @a);
            } else { mbQuoteByNick($ctx) }
        },
        moduser      => sub { my ($ctx) = @_; mbModUser_ctx($ctx) },
        antifloodset => sub { my ($ctx) = @_; setChannelAntiFloodParams_ctx($ctx) },
        leet         => sub { my ($ctx) = @_; displayLeetString_ctx($ctx) },
        rehash       => sub { my ($ctx) = @_; mbRehash_ctx($ctx) },
        mp3          => sub { my ($ctx) = @_; mp3_ctx($ctx) },
        exec         => sub { my ($ctx) = @_; mbExec_ctx($ctx) },
        qlog         => sub { my ($ctx) = @_; mbChannelLog_ctx($ctx) },
        hailo          => sub { my ($ctx) = @_; Mediabot::Hailo::BrainInfo::hailo_command($ctx) },
        hailo_ignore   => sub { my ($ctx) = @_; hailo_ignore_ctx($ctx) },
        hailo_unignore => sub { my ($ctx) = @_; hailo_unignore_ctx($ctx) },
        hailo_status   => sub { my ($ctx) = @_; hailo_status_ctx($ctx) },
        hailo_chatter  => sub { my ($ctx) = @_; hailo_chatter_ctx($ctx) },
        whereis      => sub { my ($ctx) = @_; mbWhereis_ctx($ctx) },
        birthday     => sub { my ($ctx) = @_; userBirthday_ctx($ctx) },
        f            => sub { my ($ctx) = @_; fortniteStats_ctx($ctx) },
        xlogin       => sub { my ($ctx) = @_; xLogin_ctx($ctx) },
        xauth        => sub { my ($ctx) = @_; xLogin_ctx($ctx) },
        tellme       => sub { my ($ctx) = @_; chatGPT_ctx($ctx) },
        chatgpt      => sub { my ($ctx) = @_; chatGPT_ctx($ctx) },
        openai       => sub { my ($ctx) = @_; openai_ctx($ctx) },
        ai           => sub { my ($ctx) = @_; claude_ctx($ctx) },
        claude       => sub { my ($ctx) = @_; claude_ctx($ctx) },
        gemini       => sub { my ($ctx) = @_; gemini_ctx($ctx) },
        yomomma      => sub { my ($ctx) = @_; Yomomma_ctx($ctx) },
        resolve      => sub { my ($ctx) = @_; resolve_ctx($ctx) },
        tmdb         => sub { my ($ctx) = @_; mbTMDBSearch_ctx($ctx) },
        tmdblangset  => sub { my ($ctx) = @_; setTMDBLangChannel_ctx($ctx) },
        debug        => sub { my ($ctx) = @_; debug_ctx($ctx) },
        version      => sub { my ($ctx) = @_; versionCheck($ctx) },
        uptime       => sub { my ($ctx) = @_; mbUptime_ctx($ctx) },
        ping         => sub { my ($ctx) = @_; mbPing_ctx($ctx) },
        help         => sub { my ($ctx) = @_; mbHelp_ctx($ctx) },
        commands     => sub { my ($ctx) = @_;
            $ctx->{args} = [ 'commands' ];
            mbHelp_ctx($ctx);
        },
        spike        => sub { my ($ctx) = @_; $ctx->reply("https://teuk.org/In_Spike_Memory.jpg") },
        # mb631-B1: « m update » sur le canal, « /msg bot update » en prive —
        # meme fonction (update_ctx), la sortie suit le lieu de l'appel.
        update       => sub { my ($ctx) = @_; update_ctx($ctx) },
    );
}

sub mbCommandPublic {
    my ($self, $message, $sChannel, $sNick, $botNickTriggered, $sCommand, @tArgs) = @_;

    # Keep the original first word for conversation if no command claims it.
    my $first_word = $sCommand;
    $sCommand =~ tr/A-Z/a-z/ if $botNickTriggered && defined $sCommand;

    # Preserve the IRC receipt time; direct dispatch callers start here.
    local $self->{_privmsg_received_at} = $self->{_privmsg_received_at}
        // Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC());

    # AF4: global per-channel rate limit — all nicks combined
    return if checkChanFlood($self, $sChannel);
    # Per-nick flood protection (AF2: notify, AF3: sliding window)
    return if checkNickFlood($self, $sNick, $sChannel);

    # Normalize command once
    # mb614-B1: ... accents compris. Ce fichier a « use utf8 », donc une clé
    # littérale accentuée est une chaîne de CARACTÈRES, alors qu'IRC livre des
    # OCTETS utf-8 : 'actualités' tapé sur le canal arrivait en
    # "actualit\xC3\xA9s" et ne trouvait aucune entrée (constaté en prod sur
    # #test, la commande tombait silencieusement dans le chemin inconnu).
    # On replie donc le nom de commande sur son équivalent ASCII avant TOUTE
    # recherche : la table ne contient que des clés ASCII, et la prochaine
    # commande accentuée fonctionnera sans y penser.
    my $cmd = _fold_command_name($sCommand);

    # DD2: per-command invocation counter
    $self->{metrics}->inc_label('mediabot_command_total', $cmd)
        if $self->{metrics} && $self->{metrics}->can('inc_label');

    # CC1: per-command cooldown for expensive commands
    {
        my $wait = checkCmdCooldown($self, $sChannel, $cmd);
        if ($wait > 0) {
            # IMP11: human-readable wait time
            my $wait_str = $wait >= 60
                ? do { my $m = int($wait/60); my $s = $wait%60;
                       $s ? "${m}m ${s}s" : "${m}m"; }
                : "${wait}s";
            botNotice($self, $sNick,
                "!$cmd is cooling down on $sChannel — wait $wait_str.");
            return;
        }
    }

    # Build Context once for all handlers
    my $ctx = Mediabot::Context->new(
        bot     => $self,
        message => $message,
        nick    => $sNick,
        channel => $sChannel,
        command => $cmd,
        args    => \@tArgs,
    );

    # Attach a Command object to the Context for handlers that want it
    $ctx->{command_obj} = Mediabot::Command->new(
        name    => $cmd,
        args    => \@tArgs,
        raw     => join(" ", $sCommand, @tArgs),
        context => $ctx,
        source  => 'public',
    );

    # mb168-B1: first low-risk EventBus integration point. This only observes
    # public commands after Context/Command construction; with no listeners it
    # is a no-op, and listener failures are reported but never break dispatch.
    $self->emit_event_report('public_command_observed', $ctx);

    my $scriptdryrun_handled = eval { $ctx->{scriptdryrun_handled} } ? 1 : 0;

    if ($self->{metrics} && defined $cmd && length $cmd) {
        $self->{metrics}->inc(
            'mediabot_commands_public_total',
            { command => $cmd }
        );

        if (defined $sChannel && $sChannel =~ /^#/) {
            $self->{metrics}->inc(
                'mediabot_channel_commands_total',
                { channel => $sChannel }
            );

            $self->{metrics}->inc(
                'mediabot_channel_commands_by_name_total',
                { channel => $sChannel, command => $cmd }
            );
        }
    }

    if ($scriptdryrun_handled) {
        $self->{logger}->log(4, "PUBLIC(scriptdryrun): $sNick triggered $sCommand on $sChannel")
            if $self->{logger};
        return;
    }

    # A4: track per-command usage in Prometheus
    if ($self->{metrics}) {
        $self->{metrics}->inc('mediabot_commands_by_name_total', { command => $cmd });
    }

    # MB749: CommandRegistry owns both the command identity and the executable
    # handler. Built-ins and mounted plugins now cross one dispatch doorway.
    if (my $entry = $self->commands->command_for($cmd, 'public')) {
        my $dispatch = $entry->{metadata}{dispatch} // 'registry';
        my $handler = $entry->{handler};

        $self->{logger}->log(4,
            "PUBLIC($dispatch): $sNick triggered $sCommand on $sChannel");
        eval {
            die "Missing registry handler for '$entry->{name}'\n"
                unless ref($handler) eq 'CODE';
            $handler->($ctx);
        };
        if ($@) {
            $self->{logger}->log(1, "PUBLIC command '$cmd' error: $@");
            $self->{metrics}->inc('mediabot_command_errors_total', { command => $cmd })
                if $self->{metrics};
        }
        return;
    }

    # Check database for custom commands
    my $bFound = mbDbCommand($self, $message, $sChannel, $sNick, $sCommand, @tArgs);
    return if $bFound;

    # Bot nick triggered - natural language / Hailo fallback
    if ($botNickTriggered) {
        require Mediabot::AI::MetaRuntime;
        return if Mediabot::AI::MetaRuntime::handle_bare(
            $self, $message, $sNick, $sChannel, $first_word, @tArgs
        );
        mbHandleNickTriggered($ctx, join(" ", $sCommand, @tArgs));
    } else {
        $self->{logger}->log(4, "Public command '$sCommand' not found");
        # mb475: "did you mean?" — suggest the closest known public command on a
        # genuine typo, instead of staying silent. Conservative: only for a
        # channel command, only a close single suggestion, and rate-limited.
        _mbSuggestCommand($self, $ctx, $sChannel, $sNick, $sCommand);
    }
}

# Handle help command

# ---------------------------------------------------------------------------
# mb475: "did you mean?" suggestion for a mistyped public command.
#
# _levenshtein($a, $b) — Damerau-Levenshtein edit distance (pure Perl). Unlike
# plain Levenshtein, an adjacent transposition ("hlep" -> "help") costs 1, which
# matches real typing mistakes far better. Bounded by caller to short tokens, so
# the O(len_a*len_b) cost is trivial. Name kept for callers/tests.
# ---------------------------------------------------------------------------
sub _levenshtein {
    my ($a, $b) = @_;
    $a = defined $a ? $a : '';
    $b = defined $b ? $b : '';
    return length($b) if $a eq '';
    return length($a) if $b eq '';

    my @a = split //, $a;
    my @b = split //, $b;
    my ($la, $lb) = (scalar @a, scalar @b);

    # full matrix for Damerau (need row i-2 / col j-2 for transposition)
    my @d;
    for my $i (0 .. $la) { $d[$i][0] = $i }
    for my $j (0 .. $lb) { $d[0][$j] = $j }

    for my $i (1 .. $la) {
        for my $j (1 .. $lb) {
            my $cost = ($a[$i-1] eq $b[$j-1]) ? 0 : 1;
            my $min = $d[$i-1][$j] + 1;                      # deletion
            $min = $d[$i][$j-1] + 1     if $d[$i][$j-1] + 1     < $min; # insertion
            $min = $d[$i-1][$j-1] + $cost if $d[$i-1][$j-1] + $cost < $min; # substitution
            # transposition of two adjacent characters
            if ($i > 1 && $j > 1
                && $a[$i-1] eq $b[$j-2]
                && $a[$i-2] eq $b[$j-1]) {
                my $t = $d[$i-2][$j-2] + 1;
                $min = $t if $t < $min;
            }
            $d[$i][$j] = $min;
        }
    }
    return $d[$la][$lb];
}

# ---------------------------------------------------------------------------
# _mbSuggestCommand($self, $ctx, $channel, $nick, $typed)
# On an unknown PUBLIC command, if a single close known public command exists,
# reply "Unknown command 'x'. Did you mean 'y'?". Conservative by design:
#   - only in a channel (skip private, which is quieter anyway);
#   - the typed token must look like a command word (letters/digits, 2..24);
#   - suggestion distance must be small AND relative to length (avoid absurd
#     matches on very short tokens);
#   - at most one suggestion, no list spam;
#   - per-channel cooldown to avoid becoming a flood vector.
# Returns 1 if a suggestion was sent, 0 otherwise.
# ---------------------------------------------------------------------------
sub _mbSuggestCommand {
    my ($self, $ctx, $channel, $nick, $typed) = @_;

    return 0 unless Mediabot::Helpers::isIrcChannelTarget($channel);
    return 0 unless defined $typed;
    my $t = lc $typed;
    # only plausible command words: letters/digits/_, length 3..24. Two-letter
    # tokens (hi, ok, no, lol-typos) are conversational noise, not command typos,
    # and would produce false suggestions — require at least 3 characters.
    return 0 unless $t =~ /^[a-z0-9_]{3,24}$/;

    # opt-out per channel via chanset (default on for a friendly bot).
    return 0 unless eval {
        Mediabot::Helpers::chanset_enabled($self, $channel, 'DidYouMean', default => 1)
    } // 1;

    # per-channel cooldown (default 15s), bounded memory.
    my $now = time();
    my $cooldown = int(eval { $self->{conf}->get('main.DIDYOUMEAN_COOLDOWN_S') } // 15);
    $cooldown = 15 if $cooldown < 0;
    $self->{_didyoumean_cd} ||= {};
    if ($cooldown > 0) {
        my $last = $self->{_didyoumean_cd}{lc $channel};
        return 0 if defined $last && ($now - $last) < $cooldown;
    }

    # candidate set = known PUBLIC commands (help metadata is the source of truth)
    my %help = eval { _mbHelpInternalCommands() };
    return 0 unless %help;
    my @public = grep { ($help{$_}{level} // '') eq 'public' } keys %help;
    return 0 unless @public;

    # find the closest command by edit distance.
    my ($best, $best_d);
    for my $cmd (@public) {
        # cheap length prefilter: skip candidates whose length differs a lot.
        next if abs(length($cmd) - length($t)) > 2;
        my $d = _levenshtein($t, $cmd);
        if (!defined $best_d || $d < $best_d) {
            $best_d = $d;
            $best   = $cmd;
        }
    }
    return 0 unless defined $best;

    # acceptance: distance <= 2 AND not more than ~1/3 of the length, so that
    # short tokens need an almost-exact match (e.g. don't map "hi" -> "help").
    my $max_d = length($t) <= 4 ? 1 : 2;
    return 0 if $best_d > $max_d;
    return 0 if $best_d == 0;   # exact match shouldn't reach here, but be safe

    $self->{_didyoumean_cd}{lc $channel} = $now;
    # bound memory
    if (scalar(keys %{ $self->{_didyoumean_cd} }) > 256) {
        for my $k (keys %{ $self->{_didyoumean_cd} }) {
            delete $self->{_didyoumean_cd}{$k}
                if ($now - $self->{_didyoumean_cd}{$k}) > 3600;
        }
    }

    my $cc = eval { $self->{conf}->get('main.MAIN_PROG_CMD_CHAR') } // '!';
    botPrivmsg($self, $channel,
        "$nick: unknown command '$cc$typed'. Did you mean $cc$best?");
    $self->{metrics}->inc('mediabot_didyoumean_total', { channel => $channel })
        if $self->{metrics};
    return 1;
}


# MB1099: the sender renders this fixed reply after output policy/SQL work.
# Only a scalar monotonic stamp is retained if AntiFlood defers the reply.
sub mbPing_ctx {
    my ($ctx) = @_;
    my $self = $ctx->bot;
    my $started = $self->{_privmsg_received_at}
        // Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC());
    return botPrivmsg($self, $ctx->channel, 'POng ! [0.000s]',
        { ping_started_at => $started });
}

# ---------------------------------------------------------------------------
# mbUptime_ctx — !uptime
# ---------------------------------------------------------------------------
sub mbUptime_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $start = getProcessStartTimestamp($self);

    my $uptime_secs = time() - $start;
    $uptime_secs = 0 if $uptime_secs < 0;
    my $d = int($uptime_secs / 86400);
    my $h = int(($uptime_secs % 86400) / 3600);
    my $m = int(($uptime_secs % 3600) / 60);
    my $s = $uptime_secs % 60;

    my $uptime_str = '';
    $uptime_str .= "${d}d " if $d;
    $uptime_str .= "${h}h " if $h;
    $uptime_str .= "${m}m " if $m;
    $uptime_str .= "${s}s";
    $uptime_str =~ s/\s+$//;

    my $nick = eval { $self->{irc}->nick_folded } // 'mediabotv3';

    # F23: enrich with RAM and load average
    my ($rss_kb, $load) = (0, '');
    if (open my $fh, '<', '/proc/self/status') {
        while (<$fh>) { if (/^VmRSS:\s+(\d+)/) { $rss_kb = $1; last; } }
        close $fh;
    }
    if (open my $fh2, '<', '/proc/loadavg') {
        my $line = <$fh2>; close $fh2;
        my @la = split /\s+/, ($line // '');
        $load = "$la[0] $la[1] $la[2]" if @la >= 3;
    }
    my $mem_str  = $rss_kb ? sprintf('%.1f MB', $rss_kb/1024) : '?';
    my $load_str = $load || '?';
    # F54: add Claude request counter from Prometheus metrics
    my $claude_str = '';
    if ($self->{metrics}) {
        my $reqs = eval { $self->{metrics}->get('mediabot_claude_requests_total') } // 0;
        $claude_str = " | AI $reqs req(s)" if $reqs;
    }
    # LL1: compute since string before botPrivmsg
    my @_st = localtime($start);
    my $since_str = sprintf(' (since %02d:%02d)', $_st[2], $_st[1]);
    $ctx->reply(
        "$nick: up $uptime_str$since_str | RAM $mem_str | load $load_str$claude_str"
    );
}

sub _mbHelpInternalCommands {
    return Mediabot::Help::Catalogue::internal_commands();
}

sub _mbHelpPublicCommandExists {
    my ($self, $cmd) = @_;

    return 0 unless defined $cmd && $cmd ne '';
    my ($read_ok, $row) = Mediabot::DBCommands::_read_public_command_row(
        $self, 'SELECT 1 FROM PUBLIC_COMMANDS WHERE command = ? LIMIT 1', $cmd
    );
    return undef unless $read_ok;
    return defined $row ? 1 : 0;
}

sub _mbHelpChannelManager {
    my ($ctx) = @_;
    return undef unless isIrcChannelTarget($ctx->channel // '');
    return scalar eval { $ctx->bot->plugin_manager };
}

sub _mbHelpSendInternalCommand {
    my ($ctx, $cmd, $entry) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    $entry = Mediabot::Help::Catalogue::command_entry(
        _mbHelpChannelManager($ctx), $ctx, $cmd, $entry);
    if ($entry->{plugin}) {
        botNotice($self, $nick, "Plugin command: $cmd ($entry->{plugin})");
        botNotice($self, $nick, $entry->{desc});
        return 1;
    }

    botNotice($self, $nick, "Internal command: $cmd");
    botNotice($self, $nick, "Syntax: " . ($entry->{syntax} // $cmd));
    botNotice($self, $nick, "Level: " . ($entry->{level} // 'unknown'));
    botNotice($self, $nick, "Description: " . ($entry->{desc} // 'No description available yet.'));

    return 1;
}

sub _mbHelpSendChunkedList {
    my ($self, $nick, $prefix, @items) = @_;

    return unless @items;

    my $max_len = 360;
    my $line = $prefix;

    for my $item (@items) {
        my $piece = ($line eq $prefix) ? $item : ", $item";

        if (length($line) + length($piece) > $max_len) {
            botNotice($self, $nick, $line);
            $line = $prefix . $item;
        } else {
            $line .= $piece;
        }
    }

    botNotice($self, $nick, $line) if $line ne $prefix;

    return 1;
}


sub _mbHelpBuildChunkedList {
    my ($prefix, @items) = @_;

    return () unless @items;

    my $max_len = 360;
    my @lines;
    my $line = $prefix;

    for my $item (@items) {
        my $piece = ($line eq $prefix) ? $item : ", $item";

        if (length($line) + length($piece) > $max_len) {
            # mb462-B1: ne pas pousser une ligne réduite au seul préfixe quand un
            # item dépasse à lui seul la limite (sinon une ligne vide de contenu
            # est émise avant celle de l'item). Latent avec les noms de commandes
            # courts actuels ; correct pour tout réemploi avec des items longs.
            push @lines, $line if $line ne $prefix;
            $line = $prefix . $item;
        } else {
            $line .= $piece;
        }
    }

    push @lines, $line if $line ne $prefix;

    return @lines;
}

sub _mbHelpSendNoticeQueue {
    my ($self, $nick, @lines) = @_;
    return queueBotNotices($self, $nick, @lines);
}

sub _mbHelpSendSearchResults {
    my ($ctx, $term) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    $term //= '';
    $term =~ s/^\s+|\s+\z//g;

    unless ($term ne '') {
        botNotice($self, $nick, "Syntax: help search <term>");
        return 1;
    }

    my %internal = _mbHelpInternalCommands();
    my @matches = Mediabot::Help::Catalogue::search_commands(
        _mbHelpChannelManager($ctx), $ctx, \%internal, $term);

    unless (@matches) {
        botNotice($self, $nick, "No internal command help matched '$term'.");
        botNotice($self, $nick, "Try: searchcmd $term");
        return 1;
    }

    botNotice($self, $nick, "Internal help matches for '$term':");
    _mbHelpSendChunkedList($self, $nick, "Matches: ", @matches[0 .. (@matches > 25 ? 24 : $#matches)]);

    if (@matches > 25) {
        botNotice($self, $nick, "Showing 25 of " . scalar(@matches) . " matches. Use a narrower term.");
    }

    botNotice($self, $nick, "Use: help <command> for syntax and explanation.");

    return 1;
}

sub _mbHelpSendLevelResults {
    my ($ctx, $level_query) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    $level_query //= '';
    $level_query =~ s/^\s+|\s+\z//g;

    unless ($level_query ne '') {
        botNotice($self, $nick, "Syntax: help level <public|private|admin|owner|master|authorized|operator>");
        return 1;
    }

    my %internal = _mbHelpInternalCommands();
    my @matches;

    for my $cmd (sort keys %internal) {
        my $level = lc($internal{$cmd}->{level} // '');

        next unless $level =~ /\Q@{[lc($level_query)]}\E/;

        push @matches, $cmd;
    }

    unless (@matches) {
        botNotice($self, $nick, "No internal command help matched level '$level_query'.");
        return 1;
    }

    botNotice($self, $nick, "Internal commands for level '$level_query':");
    _mbHelpSendChunkedList($self, $nick, "Commands: ", @matches);

    return 1;
}


sub _mbHelpExplicitCategory {
    # mb485: explicit command -> category map. Consulted BEFORE the heuristic
    # regexes so commands land in the right place regardless of wording. Only
    # list commands the heuristic would misclassify or that deserve a precise
    # home; everything else falls through to the heuristic below.
    return (
        # factoids family (was scattered across channel/moderation/general)
        learn    => 'factoids',
        whatis   => 'factoids',
        forget   => 'factoids',
        factoids => 'factoids',
        factoid  => 'factoids',
        # channel memory / catch-up
        recap    => 'social',
        onthisday => 'social',
        otd      => 'social',
        memory   => 'social',
        awards   => 'social',
        yearbook => 'social',
        # messaging (tell was landing in admin via "delivered"/"nick")
        tell     => 'general',
        # tools
        convert  => 'stats',
        # quotes hall of fame (mb503: were mistakenly in category-aliases map)
        topquote    => 'ai_fun',
        halloffame  => 'ai_fun',
        # public commands the heuristic wrongly put in 'admin'
        remind      => 'general',
        slap        => 'ai_fun',
        heatmap     => 'stats',
        milestone   => 'stats',
        milestones  => 'stats',
        karmadiff   => 'stats',
        karmawatch  => 'stats',
        karmgraph   => 'stats',
        lastcom     => 'stats',
        monthstats  => 'stats',
        pollstatus  => 'general',
    );
}

sub _mbHelpCategoryForCommand {
    my ($cmd, $entry) = @_;

    # mb485: explicit map wins over heuristics.
    my %explicit = _mbHelpExplicitCategory();
    return $explicit{$cmd} if exists $explicit{$cmd};

    my $level  = lc($entry->{level}  // '');
    my $syntax = lc($entry->{syntax} // '');
    my $desc   = lc($entry->{desc}   // '');
    my $hay    = "$cmd $syntax $level $desc";

    return 'social' if $cmd =~ /^(?:achievements|achievs|profil|profile|radar|dashboard|chanstats|leaderboard|lb|awards|yearbook|chronos|chrono|timeline|features|capabilities|caps|observatory|obs|mood|ambiance)$/;
    return 'games' if $cmd =~ /^(?:duel|horoscope|horo|compat|affinity|quotegame|qg)$/;
    return 'settings' if $cmd =~ /^(?:chanset)$/;

    return 'radio' if $hay =~ /\b(?:radio|song|mp3|icecast|liquidsoap|listener|yt|youtube|tmdb|play|queue)\b/;
    return 'dynamic' if $hay =~ /\b(?:cmd|public_commands|category|timer|responder)\b/
        || $cmd eq 'cmdvars' || $cmd =~ /cmd$/ || $cmd =~ /^(?:addcmd|modcmd|remcmd|showcmd|showcommands|searchcmd|topcmd|popcmd|lastcmd|countcmd|owncmd|chowncmd|mvcmd|holdcmd|addcatcmd|chcatcmd|addtimer|remtimer|timers|addresponder|delresponder)$/;
    return 'moderation' if $hay =~ /\b(?:ban|kick|ignore|voice|op|deop|devoice|invite|topic|mode)\b/;
    return 'channel' if $hay =~ /\b(?:channel|chan|access|chanset|owner)\b/
        || $cmd =~ /^(?:add|del|access|chan|channels|chanlist|channellist|chaninfo|chanset|addchan|part|join|purge|nicklist)$/;
    return 'auth' if $hay =~ /\b(?:login|logout|password|pass|auth|register|verify|hostmask|whoami|ident|xlogin|xauth|user)\b/;
    return 'stats' if $hay =~ /\b(?:stats|stat|seen|top|log|lines|talk|date|weather|meteo|lumiere|daylight|previsions|iss|livre|book|resolve|whereis)\b/;
    return 'ai_fun' if $hay =~ /\b(?:hailo|openai|chatgpt|claude|gemini|tellme|quote|joke|dice|leet|yomomma|greet|birthday|birthdate|q)\b/;
    return 'admin' if $level =~ /\b(?:admin|master|owner|authorized)\b/
        || $hay =~ /\b(?:debug|exec|rehash|die|dump|update|status|version|nick)\b/;

    return 'general';
}

sub _mbHelpCategoryLabels {
    return (
        general    => 'General/status',
        auth       => 'Auth/users',
        channel    => 'Channels/access',
        moderation => 'Moderation',
        dynamic    => 'Dynamic commands',
        radio      => 'Radio/media',
        stats      => 'Stats/logs/tools',
        social     => 'Social/channel memory',
        factoids   => 'Factoids (learn/whatis)',
        games      => 'Games/playful commands',
        settings   => 'Chansets/settings',
        ai_fun     => 'AI/fun/quotes',
        admin      => 'Admin/ops',
    );
}

sub _mbHelpCategoryAliases {
    return (
        general    => 'general',
        status     => 'general',
        auth       => 'auth',
        users      => 'auth',
        user       => 'auth',
        channel    => 'channel',
        channels   => 'channel',
        access     => 'channel',
        moderation => 'moderation',
        mod        => 'moderation',
        dynamic    => 'dynamic',
        commands   => 'dynamic',
        cmd        => 'dynamic',
        radio      => 'radio',
        media      => 'radio',
        stats      => 'stats',
        logs       => 'stats',
        tools      => 'stats',
        social     => 'social',
        memory     => 'social',
        factoid    => 'factoids',
        factoids   => 'factoids',
        facts      => 'factoids',
        learn      => 'factoids',
        profile    => 'social',
        profiles   => 'social',
        games      => 'games',
        game       => 'games',
        playful    => 'games',
        chanset    => 'settings',
        chansets   => 'settings',
        settings   => 'settings',
        flags      => 'settings',
        ai         => 'ai_fun',
        fun        => 'ai_fun',
        quotes     => 'ai_fun',
        admin      => 'admin',
        ops        => 'admin',
    );
}

sub _mbHelpBuildCategories {
    my %internal = _mbHelpInternalCommands();

    my %cats;
    for my $cmd (sort keys %internal) {
        my $cat = _mbHelpCategoryForCommand($cmd, $internal{$cmd});
        push @{ $cats{$cat} }, $cmd;
    }

    return %cats;
}

sub _mbHelpCategoryIndexLines {
    # mb486: build the category index as a list of lines (reused by both the
    # "help commands" index and the bare "help" welcome screen).
    my %cats   = _mbHelpBuildCategories();
    my %labels = _mbHelpCategoryLabels();

    my @order = qw(general auth channel moderation dynamic radio stats social factoids games settings ai_fun admin);

    my @lines;
    for my $cat (@order) {
        my $count = scalar @{ $cats{$cat} || [] };
        next unless $count;
        push @lines, sprintf("  %-10s - %s (%d command%s)",
            $cat,
            $labels{$cat} || $cat,
            $count,
            $count == 1 ? '' : 's',
        );
    }
    return @lines;
}

sub _mbHelpSendCategoryIndex {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @lines;
    push @lines, "Internal command categories:";
    push @lines, _mbHelpCategoryIndexLines();
    push @lines, "Use: help commands <category>  Example: help commands radio";
    push @lines, "Other filters: help search <term> / help level <level> / help <command>";

    return _mbHelpSendNoticeQueue($self, $nick, @lines);
}

sub _mbHelpCategoryIndexCompact {
    # mb488: dense one-token-per-category index ("name(count)"), chunked so the
    # whole set fits in a couple of lines. Used by the welcome screen, which must
    # stay under the notice-queue cap so the navigation section is never cut off.
    my %cats = _mbHelpBuildCategories();
    my @order = qw(general auth channel moderation dynamic radio stats social factoids games settings ai_fun admin);
    my @tokens;
    for my $cat (@order) {
        my $count = scalar @{ $cats{$cat} || [] };
        next unless $count;
        push @tokens, "$cat($count)";
    }
    return _mbHelpBuildChunkedList("", @tokens);
}

sub _mbHelpSendWelcome {
    # mb486/mb488: the bare "help" entry point. Surfaces the whole internal help
    # structure (categories + navigation) at once. Kept COMPACT (<= the notice
    # queue cap) so the navigation lines are never truncated away (mb488 fix).
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my $cc = eval { $self->{conf}->get('main.MAIN_PROG_CMD_CHAR') };
    $cc = '!' unless defined $cc && $cc ne '';

    # Read the local VERSION file directly — cheap and offline. getVersion()
    # may reach out for a remote comparison, which must not sit in the help path.
    my $version = '';
    if (open(my $vfh, '<', 'VERSION')) {
        local $/;
        my $v = <$vfh>;
        close $vfh;
        $v =~ s/^\s+|\s+$//g if defined $v;
        $version = $v if defined $v && $v ne '';
    }
    my $banner  = "Mediabot help" . ($version ne '' ? " ($version)" : '');

    my @lines;
    push @lines, $banner;
    push @lines, "Categories (name = command count):";
    push @lines, _mbHelpCategoryIndexCompact();
    push @lines, "Navigate:";
    push @lines, "  ${cc}help <category>      list a category   (e.g. ${cc}help radio)";
    push @lines, "  ${cc}help <command>       syntax + details  (e.g. ${cc}help memory for channel memories)";
    push @lines, "  ${cc}help search <term>   find commands by keyword";
    push @lines, "  ${cc}help level <role>    commands for an access level";
    push @lines, "  ${cc}help chansets        channel behaviour flags   /   ${cc}help #channel  custom cmds";
    push @lines, "Docs: https://github.com/teuk/mediabot_v3/wiki";

    return _mbHelpSendNoticeQueue($self, $nick, @lines);
}

sub _mbHelpSendCategoryCommands {
    my ($ctx, $category) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    $category //= '';
    $category =~ s/^\s+|\s+$//g;
    $category = lc $category;
    $category =~ s/[\s-]+/_/g;

    my %aliases = _mbHelpCategoryAliases();
    $category = $aliases{$category} if exists $aliases{$category};

    my %cats = _mbHelpBuildCategories();
    my %labels = _mbHelpCategoryLabels();

    unless ($category ne '' && exists $cats{$category}) {
        botNotice($self, $nick, "Unknown help category '$category'. Use: help commands");
        return 1;
    }

    my @cmds = @{ $cats{$category} || [] };

    my @lines;
    push @lines, "Internal commands category: " . ($labels{$category} || $category);

    # mb487: for a small category, show a one-line "name - short description"
    # per command (far more useful than a bare list). For a large category,
    # keep the compact chunked list to avoid flooding. Threshold chosen so the
    # biggest detailed category stays well under a dozen NOTICE lines.
    my $DETAILED_MAX = 12;

    if (@cmds && @cmds <= $DETAILED_MAX) {
        my %internal = _mbHelpInternalCommands();
        my $w = 0;
        for my $c (@cmds) { $w = length($c) if length($c) > $w; }
        for my $c (@cmds) {
            my $desc = $internal{$c}{desc} // '';
            $desc =~ s/\s+/ /g;
            $desc =~ s/^\s+|\s+$//g;
            # keep each line comfortably within IRC limits
            $desc = Mediabot::Helpers::truncate_utf8($desc, 90, '...');
            push @lines, $desc ne ''
                ? sprintf("  %-*s - %s", $w, $c, $desc)
                : sprintf("  %s", $c);
        }
    }
    else {
        push @lines, _mbHelpBuildChunkedList("Commands: ", @cmds);
    }

    push @lines, "Use: help <command> for full syntax/details.";

    return _mbHelpSendNoticeQueue($self, $nick, @lines);
}


sub _mbHelpSendInternalList {
    my ($ctx, $category) = @_;

    $category //= '';
    $category =~ s/^\s+|\s+$//g;

    if ($category ne '') {
        return _mbHelpSendCategoryCommands($ctx, $category);
    }

    return _mbHelpSendCategoryIndex($ctx);
}


sub _mbHelpSendChansetsTopic {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @lines = (
        "Chansets / channel behavior flags:",
        "  Syntax: chanset #channel +Name / chanset #channel -Name",
        "  +AchievementAnnounce : publicly announce achievement unlocks. Without it, achievements still unlock silently.",
        "  +Games               : allow playful public commands: duel, horoscope, compat, quotegame.",
        "  +UrlTitle            : enable URL title fetching.",
        "  +Youtube             : enable YouTube URL details.",
        "  +YoutubeSearch       : enable YouTube search commands.",
        "  +RandomQuote         : periodically publish a quote; randomquote #channel every 60m sets frequency.",
        "  +Claude              : enable Claude-related behavior if configured.",
        "  +NoColors            : strip colors from bot output where supported.",
        "  +AntiFlood           : enable channel anti-flood checks.",
        "  +ChannelReport       : receive automatic daily/weekly channel reports (on by default; -ChannelReport to silence).",
        "  +DidYouMean          : suggest the closest command on a typo (on by default; -DidYouMean to silence).",
        "  +Factoids            : allow shared learn/whatis channel facts (on by default; -Factoids to silence).",
        "  +OnThisDay           : allow onthisday/otd and memory channel-history features (on by default; -OnThisDay to silence).",
        "  +OnThisDayDigest     : post a daily 'on this day' recap to the channel (OFF by default; +OnThisDayDigest to enable).",
        "Use: help commands settings  /  help chansets  /  help chanset",
    );

    return _mbHelpSendNoticeQueue($self, $nick, @lines);
}


sub mbHelp_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $first = defined $args[0] ? $args[0] : '';

    if ($first =~ /^(?:wiki|doc|docs|documentation)$/i) {
        botNotice($self, $nick, "Mediabot documentation: https://github.com/teuk/mediabot_v3/wiki");
        return 1;
    }

    if ($first =~ /^(?:internal|internals|commands)$/i) {
        my $category = join(' ', @args[1 .. $#args]);
        return _mbHelpSendInternalList($ctx, $category);
    }

    # mb123: direct themed help shortcuts for the new social/game layer.
    if ($first =~ /^(?:social|profiles?)$/i) {
        return _mbHelpSendInternalList($ctx, 'social');
    }

    if ($first =~ /^(?:games?|playful)$/i) {
        return _mbHelpSendInternalList($ctx, 'games');
    }

    if ($first =~ /^(?:chansets?|settings|flags)$/i) {
        return _mbHelpSendChansetsTopic($ctx);
    }

    # mb490: command/category collision rule must be real, not only simulated
    # in tests. "help stats" is an actual command and must show command help;
    # "help logs/tools" remain convenient aliases for the stats category.
    if ($first =~ /^(?:logs|tools)$/i) {
        return _mbHelpSendInternalList($ctx, 'stats');
    }

    if ($first =~ /^(?:search|find|grep)$/i) {
        my $term = join(' ', @args[1 .. $#args]);
        return _mbHelpSendSearchResults($ctx, $term);
    }

    if ($first =~ /^(?:level|role)$/i) {
        my $level_query = join(' ', @args[1 .. $#args]);
        return _mbHelpSendLevelResults($ctx, $level_query);
    }

    # mb488: "help <category>" (e.g. help general, help radio, help factoids)
    # lists that category — the names shown by the category index. A command of
    # the same name still wins (help stats -> the stats command), so we only
    # route to a category when $first names a category AND is NOT a command.
    if ($first ne '' && !isIrcChannelTarget($first) && @args == 1) {
        my $key = lc $first;
        $key =~ s/[\s-]+/_/g;
        my %cats    = _mbHelpBuildCategories();
        my %aliases = _mbHelpCategoryAliases();
        my $canon   = exists $aliases{$key} ? $aliases{$key} : $key;
        my %internal = _mbHelpInternalCommands();
        if (exists $cats{$canon} && !exists $internal{$key}) {
            return _mbHelpSendCategoryCommands($ctx, $canon);
        }
    }

    if ($first ne '' && !isIrcChannelTarget($first)) {
        my $cmd = lc $first;
        my %internal = _mbHelpInternalCommands();

        # Resolve built-in names as dispatch does, while keeping the original
        # lookup key for dynamic commands that can have accented names.
        my $internal_cmd = exists $internal{$cmd} ? $cmd : _fold_command_name($first);
        if (my $entry = $internal{$internal_cmd}) {
            return _mbHelpSendInternalCommand($ctx, $internal_cmd, $entry);
        }

        my $exists = _mbHelpPublicCommandExists($self, $cmd);
        unless (defined $exists) {
            botNotice($self, $nick, "Database error while reading command.");
            return 1;
        }
        if ($exists) {
            return mbDbShowCommand_ctx($ctx);
        }

        botNotice($self, $nick, "No internal help or PUBLIC_COMMANDS entry found for '$cmd'.");
        botNotice($self, $nick, "Try: searchcmd $cmd");
        botNotice($self, $nick, "Try: showcommands #channel");
        botNotice($self, $nick, "Documentation: https://github.com/teuk/mediabot_v3/wiki");
        return 1;
    }

    my $channel = $ctx->channel // '';

    # mb486: an explicit "help #channel" still lists that channel's dynamic
    # PUBLIC_COMMANDS. A bare "help" (no argument) now shows the welcome screen
    # — categories + navigation — instead of a dead-end syntax line (in private)
    # or silently dumping the channel's custom commands (on a channel).
    if (isIrcChannelTarget($first)) {
        return userShowcommandsChannel_ctx($ctx);
    }

    return _mbHelpSendWelcome($ctx);
}

# Handle bot nick triggered messages - natural patterns + Hailo fallback
sub mbHandleNickTriggered {
    my ($ctx, $what) = @_;

    my $self     = $ctx->bot;
    my $sNick    = $ctx->nick;
    my $sChannel = $ctx->channel;

    if ($what =~ /how\s+old\s+(are|r)\s+(you|u)/i) {
        displayBirthDate_ctx($ctx);
    }
    elsif ($what =~ /who.*(your daddy|is your daddy)/i) {
        my $owner = getChannelOwner($self, $sChannel);
        my $reply = defined $owner && $owner ne ""
            ? "Well I'm registered to $owner on $sChannel, but Te[u]K's my daddy"
            : "I have no clue of who is $sChannel\'s owner, but Te[u]K's my daddy";
        botPrivmsg($self, $sChannel, $reply);
    }
    elsif ($what =~ /^(thx|thanx|thank you|thanks)$/i) {
        botPrivmsg($self, $sChannel, "you're welcome $sNick");
    }
    elsif ($what =~ /who.*StatiK/i) {
        botPrivmsg($self, $sChannel, "StatiK is my big brother $sNick, he's awesome !");
    }
    else {
        # 🧠 Hailo fallback
        return if $self->{_hailo_ingress_blocked};
        my $gate = $self->{_hailo_ingress_gate};
        return if !$gate && (is_hailo_excluded_nick($self, $sNick) // 1);
        return Mediabot::Hailo::ExclusionQueue::when_allowed($self, $gate, sub {
            my ($self) = @_;
            my $id_chanset_list = getIdChansetList($self, "Hailo");
            my $id_channel_set  = getIdChannelSet($self, $sChannel, $id_chanset_list);

            unless (
                $what =~ /^[!]/
                || $what =~ /^@{[$self->{conf}->get('main.MAIN_PROG_CMD_CHAR')]}/
            ) {
                # mb361-B1: Hailo initialization is allowed to fail without taking
                # IRC message handling down or incrementing the timeout metric.
                my $hailo = get_hailo_runtime($self, $sChannel);
                return unless $hailo;

                # mb644-B1: normal path is already decoded in mediabot.pl; keep
                # this direct-entry fallback idempotent for tests/internal callers.
                $what = Mediabot::Helpers::decode_irc_text($what);

                # MegaHAL-compatible local turn: normalize and placeholder nicks,
                # apply independent per-channel learn/respond policy, generate from
                # prior training, then learn. Provider post-edit remains MB720-D.
                $self->{metrics}->inc('mediabot_hailo_learn_reply_total') if $self->{metrics};
                my $result = eval {
                    hailo_process_turn(
                        $self,
                        channel => $sChannel,
                        speaker => $sNick,
                        text    => $what,
                        mode    => 'mention',
                        brain   => $hailo,
                        excluded => 0,
                    );
                };
                if ($@) {
                    $self->{logger}->log(1, "Hailo channel turn error: $@");
                } elsif (ref($result) eq 'HASH'
                    && defined($result->{candidate})
                    && $result->{candidate} ne '') {
                    my $sAnswer = $result->{candidate};
                    $self->{logger}->log(4,
                        'Hailo local candidate queued for bounded post-edit');
                    hailo_submit_candidate(
                        $self,
                        channel   => $sChannel,
                        trigger   => $what,
                        candidate => $sAnswer,
                        mode      => 'mention',
                    );
                }
            }
        });
    }
}


# Handle private commands (same as public but with channel = nick)
# MB749: private built-ins use the same registry-native contract.
sub _builtin_private_command_handlers {
    return (
        xlogin => sub { my ($ctx) = @_; xLogin_ctx($ctx) },
        xauth  => sub { my ($ctx) = @_; xLogin_ctx($ctx) },
        randomquote => sub { my ($ctx) = @_; Mediabot::RandomQuote::Commands::mbRandomQuote_ctx($ctx) },

        # --- Legacy handlers (not yet migrated to Context) ---
        pass        => sub { my ($ctx) = @_; userPass_ctx($ctx) },
        ident       => sub { my ($ctx) = @_; userIdent_ctx($ctx) },
        topic       => sub { my ($ctx) = @_; userTopicChannel_ctx($ctx) },
        update      => sub { my ($ctx) = @_; update_ctx($ctx) },
        debug       => sub { my ($ctx) = @_; debug_ctx($ctx) },

        # --- Context-based handlers ---
        status      => sub { my ($ctx) = @_; mbStatus_ctx($ctx) },
        radiostatus => sub { my ($ctx) = @_; radioStatus_ctx($ctx) },
        radiomounts => sub { my ($ctx) = @_; radioMounts_ctx($ctx) },
        echo        => sub { my ($ctx) = @_; mbEcho($ctx) },
        die         => sub { my ($ctx) = @_; mbQuit_ctx($ctx) },
        nick        => sub { my ($ctx) = @_; mbChangeNick_ctx($ctx) },
        addtimer    => sub { my ($ctx) = @_; mbAddTimer_ctx($ctx) },
        remtimer    => sub { my ($ctx) = @_; mbRemTimer_ctx($ctx) },
        timers      => sub { my ($ctx) = @_; mbTimers_ctx($ctx) },
        register    => sub { my ($ctx) = @_; mbRegister_ctx($ctx) },
        msg         => sub { my ($ctx) = @_; msgCmd_ctx($ctx) },
        dump        => sub { my ($ctx) = @_; dumpCmd_ctx($ctx) },
        say         => sub { my ($ctx) = @_; sayChannel_ctx($ctx) },
        act         => sub { my ($ctx) = @_; actChannel_ctx($ctx) },
        song        => sub { my ($ctx) = @_; song_ctx($ctx) },
        play        => sub { my ($ctx) = @_; radioPlay_ctx($ctx) },
        radioimport => sub { my ($ctx) = @_; radioImport_ctx($ctx) },
        commands    => sub { my ($ctx) = @_;
            $ctx->{args} = [ 'commands' ];
            mbHelp_ctx($ctx);
        },
        radioqueue  => sub { my ($ctx) = @_; radioQueue_ctx($ctx) },
        radiopush   => sub { my ($ctx) = @_; radioPush_ctx($ctx) },
        radioskip   => sub { my ($ctx) = @_; radioSkip_ctx($ctx) },
        radioflush  => sub { my ($ctx) = @_; radioFlush_ctx($ctx) },
        adduser     => sub { my ($ctx) = @_; addUser_ctx($ctx) },
        useradd     => sub { my ($ctx) = @_; addUser_ctx($ctx) }, # legacy alias
        deluser     => sub { my ($ctx) = @_; delUser_ctx($ctx) },
        users       => sub { my ($ctx) = @_; userStats_ctx($ctx) },
        cstat       => sub { my ($ctx) = @_; userCstat_ctx($ctx) },
        login       => sub { my ($ctx) = @_; userLogin_ctx($ctx) },
        logout      => sub { my ($ctx) = @_; userLogout_ctx($ctx) },
        userinfo    => sub { my ($ctx) = @_; userInfo_ctx($ctx) },
        addhost     => sub { my ($ctx) = @_; addUserHost_ctx($ctx) },
        addchan     => sub { my ($ctx) = @_; addChannel_ctx($ctx) },
        chanset     => sub { my ($ctx) = @_; channelSet_ctx($ctx) },
        purge       => sub { my ($ctx) = @_; purgeChannel_ctx($ctx) },
        part        => sub { my ($ctx) = @_; channelPart_ctx($ctx) },
        join        => sub { my ($ctx) = @_; channelJoin_ctx($ctx) },
        add         => sub { my ($ctx) = @_; channelAddUser_ctx($ctx) },
        del         => sub { my ($ctx) = @_; channelDelUser_ctx($ctx) },
        modinfo     => sub { my ($ctx) = @_; userModinfo_ctx($ctx) },
        op          => sub { my ($ctx) = @_; userOpChannel_ctx($ctx) },
        deop        => sub { my ($ctx) = @_; userDeopChannel_ctx($ctx) },
        invite      => sub { my ($ctx) = @_; userInviteChannel_ctx($ctx) },
        voice       => sub { my ($ctx) = @_; userVoiceChannel_ctx($ctx) },
        devoice     => sub { my ($ctx) = @_; userDevoiceChannel_ctx($ctx) },
        kick        => sub { my ($ctx) = @_; userKickChannel_ctx($ctx) },
        showcommands => sub { my ($ctx) = @_; userShowcommandsChannel_ctx($ctx) },
        chaninfo    => sub { my ($ctx) = @_; userChannelInfo_ctx($ctx) },
        chanlist    => sub { my ($ctx) = @_; channelList_ctx($ctx) },
        channels    => sub { my ($ctx) = @_; channelList_ctx($ctx) },
        channellist => sub { my ($ctx) = @_; channelList_ctx($ctx) },
        whoami      => sub { my ($ctx) = @_; userWhoAmI_ctx($ctx) },
        auth        => sub { my ($ctx) = @_; userAuthNick_ctx($ctx) },
        verify      => sub { my ($ctx) = @_; userVerifyNick_ctx($ctx) },
        access      => sub { my ($ctx) = @_; userAccessChannel_ctx($ctx) },
        addcmd      => sub { my ($ctx) = @_; mbDbAddCommand_ctx($ctx) },
        remcmd      => sub { my ($ctx) = @_; mbDbRemCommand_ctx($ctx) },
        modcmd      => sub { my ($ctx) = @_; mbDbModCommand_ctx($ctx) },
        mvcmd       => sub { my ($ctx) = @_; mbDbMvCommand_ctx($ctx) },
        chowncmd    => sub { my ($ctx) = @_; mbChownCommand_ctx($ctx) },
        showcmd     => sub { my ($ctx) = @_; mbDbShowCommand_ctx($ctx) },
        testcmd      => sub { my ($ctx) = @_; mbDbTestCommand_ctx($ctx) },
        cmdvars      => sub { my ($ctx) = @_; mbDbCommandVars_ctx($ctx) },
        chanstatlines => sub { my ($ctx) = @_; channelStatLines_ctx($ctx) },
        whotalk     => sub { my ($ctx) = @_; whoTalk_ctx($ctx) },
        whotalks    => sub { my ($ctx) = @_; whoTalk_ctx($ctx) },
        countcmd    => sub { my ($ctx) = @_; mbCountCommand_ctx($ctx) },
        topcmd      => sub { my ($ctx) = @_; mbTopCommand_ctx($ctx) },
        popcmd      => sub { my ($ctx) = @_; mbPopCommand_ctx($ctx) },
        searchcmd   => sub { my ($ctx) = @_; mbDbSearchCommand_ctx($ctx) },
        lastma      => sub { my ($ctx) = @_; require Mediabot::AI::MetaRuntime; Mediabot::AI::MetaRuntime::lastma_ctx($ctx) },
        lastcmd     => sub { my ($ctx) = @_; mbLastCommand_ctx($ctx) },
        owncmd      => sub { my ($ctx) = @_; mbDbOwnersCommand_ctx($ctx) },
        holdcmd     => sub { my ($ctx) = @_; mbDbHoldCommand_ctx($ctx) },
        addcatcmd   => sub { my ($ctx) = @_; mbDbAddCategoryCommand_ctx($ctx) },
        chcatcmd    => sub { my ($ctx) = @_; mbDbChangeCategoryCommand_ctx($ctx) },
        topsay      => sub { my ($ctx) = @_; userTopSay_ctx($ctx) },
        checkhostchan => sub { my ($ctx) = @_; mbDbCheckHostnameNickChan_ctx($ctx) },
        checkhost   => sub { my ($ctx) = @_; mbDbCheckHostnameNick_ctx($ctx) },
        checknick   => sub { my ($ctx) = @_; mbDbCheckNickHostname_ctx($ctx) },
        greet       => sub { my ($ctx) = @_; userGreet_ctx($ctx) },
        nicklist    => sub { my ($ctx) = @_; channelNickList_ctx($ctx) },
        rnick       => sub { my ($ctx) = @_; randomChannelNick_ctx($ctx) },
        birthdate   => sub { my ($ctx) = @_; displayBirthDate_ctx($ctx) },
        ignores     => sub { my ($ctx) = @_; IgnoresList_ctx($ctx) },
        ignore      => sub { my ($ctx) = @_; addIgnore_ctx($ctx) },
        unignore    => sub { my ($ctx) = @_; delIgnore_ctx($ctx) },
        lastcom     => sub { my ($ctx) = @_; lastCom_ctx($ctx) },
        moduser     => sub { my ($ctx) = @_; mbModUser_ctx($ctx) },
        antifloodset => sub { my ($ctx) = @_; setChannelAntiFloodParams_ctx($ctx) },
        rehash      => sub { my ($ctx) = @_; mbRehash_ctx($ctx) },
        ai           => sub { my ($ctx) = @_; claude_ctx($ctx) },  # P4: !ai in private (no chanset gate)
        claude       => sub { my ($ctx) = @_; claude_ctx($ctx) },
    );
}

sub mbCommandPrivate {
    my ($self, $message, $sNick, $sCommand, @tArgs) = @_;

    # Antiflood note:
    # AF4/checkChanFlood is intentionally public-channel only.
    # Private commands have no channel context here and include login/admin
    # workflows that should not be silently blocked by a channel flood guard.

    # Use the same case/accent folding as public command dispatch.
    $sCommand = _fold_command_name($sCommand);

    # DD5: log private command dispatch at DEBUG3
    $self->{logger}->log(3, "mbCommandPrivate: !$sCommand from $sNick")
        if $self->{logger} && $sCommand ne 'q';

    # CC1: per-command cooldown for expensive commands
    {
        my $wait = checkCmdCooldown($self, undef, $sCommand, undef, $sNick);
        if ($wait > 0) {
            # IMP11
            my $wait_str2 = $wait >= 60
                ? do { my $m = int($wait/60); my $s = $wait%60;
                       $s ? "${m}m ${s}s" : "${m}m"; }
                : "${wait}s";
            botNotice($self, $sNick,
                "!$sCommand is cooling down — wait $wait_str2.");
            return;
        }
    }

    # Build Context once, used by all handlers
    my $ctx = Mediabot::Context->new(
        bot     => $self,
        message => $message,
        nick    => $sNick,
        channel => $sNick,   # private context: reply target is the nick
        command => $sCommand,
        args    => \@tArgs,
    );

    # Attach a Command object to the Context for handlers that want it
    $ctx->{command_obj} = Mediabot::Command->new(
        name    => $sCommand,
        args    => \@tArgs,
        raw     => join(" ", $sCommand, @tArgs),
        context => $ctx,
        source  => 'private',
    );

    if ($self->{metrics} && defined $sCommand && length $sCommand) {
        $self->{metrics}->inc(
            'mediabot_commands_private_total',
            { command => $sCommand }
        );
    }

    # MB749: private built-ins use the handler stored in CommandRegistry too.
    if (my $entry = $self->commands->command_for($sCommand, 'private')) {
        my $dispatch = $entry->{metadata}{dispatch} // 'registry';
        my $handler = $entry->{handler};

        $self->{logger}->log(4,
            "PRIVATE($dispatch): $sNick triggered $sCommand");
        die "Missing registry handler for '$entry->{name}'\n"
            unless ref($handler) eq 'CODE';
        return $handler->($ctx);
    }

    $self->{logger}->log(4, $message->prefix . " Private command '$sCommand' not found");
    return undef;
}

# Set connection timestamp (used for uptime calculation)
sub setConnectionTimestamp {
	my ($self,$iConnectionTimestamp) = @_;
	$self->{iConnectionTimestamp} = $iConnectionTimestamp;
}

# Get connection timestamp
sub getConnectionTimestamp {
	my $self = shift;
	return $self->{iConnectionTimestamp};
}

# Exit code reserved by the mb645 systemd contract for an intentional final
# shutdown.  IMPORTANT: old systemd templates use Restart=on-failure, where a
# bare exit 75 would restart `die` by mistake.  The new template therefore
# advertises its policy explicitly; without that marker (old unit or manual
# foreground run), keep the historical clean exit 0.
sub getNoRestartExitCode {
    my ($self, $env) = @_;
    $env ||= \%ENV;
    return 75
        if defined($env->{MEDIABOT_SYSTEMD_UPDATE_SAFE})
        && $env->{MEDIABOT_SYSTEMD_UPDATE_SAFE} eq '1';
    return 0;
}

sub setShutdownExitCode {
    my ($self, $code) = @_;
    $code = 0 unless defined($code) && "$code" =~ /\A\d+\z/;
    $self->{shutdown_exit_code} = int($code);
    return $self->{shutdown_exit_code};
}

sub getShutdownExitCode {
    my ($self) = @_;
    return int($self->{shutdown_exit_code} // 0);
}

# Set quit flag (used to signal shutdown)
sub setQuit {
	my ($self,$iQuit) = @_;
	$self->{Quit} = $iQuit;
}

# Get quit flag
sub getQuit {
	my $self = shift;
	return $self->{Quit};
}


# ---------------------------------------------------------------------------
# process_expired_channel_bans()
#
# Called periodically by the main event loop.
#
# For each active CHANNEL_BAN whose expires_at is in the past:
#   - resolve channel id -> channel name
#   - send MODE #channel -b mask
#   - mark the ban inactive in DB
#
# This method is deliberately conservative:
#   - if the IRC object is not ready, it does nothing
#   - if a channel cannot be resolved, it logs and skips
#   - if MODE -b fails, it keeps the ban active for a later retry
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# purge_channel_log() — delete CHANNEL_LOG entries older than N days
# ---------------------------------------------------------------------------
# =============================================================================
# mb569-B1: archive_channel_log() — archivage quotidien vers une base SQL
# jumelle, REQUETABLE (pas un gzip mort). Politique: les event_types
# configures (defaut: la presence — join/quit/mode/part/nick/kick) plus
# vieux que N jours (defaut 7) sont DEPLACES vers
# `<ARCHIVE_DBNAME>`.CHANNEL_LOG_ARCHIVE (meme schema, creee si absente).
#
# Resilience voulue par teuk (« s'il a ete offline quelques jours ») : le
# predicat est « ts < NOW() - N DAY », jamais « hier » — un bot qui revient
# apres une semaine rattrape tout ce qui est devenu eligible, borne par
# MAX_PER_RUN par passage pour ne pas s'emballer.
#
# Surete de rejeu : INSERT IGNORE (meme PK) puis VERIFICATION que chaque id
# du lot existe dans l'archive AVANT le DELETE — un crash entre les deux
# etapes se rejoue sans perte ni doublon. Lots de 5000, jamais de DELETE
# monolithique. Vide ou invalide => desactive, log niveau 4 seulement.
# mb571-B1: run the potentially massive daily archive outside the IO::Async
# event loop. A configured 2,000,000-row catch-up must never freeze IRC while
# SQL batches are copied and verified. The child owns a fresh bounded DB handle;
# inherited DBI handles are marked InactiveDestroy and never used.
# Final exit or rejected watcher setup: never drive unrelated loop callbacks,
# and never wait indefinitely for a child stuck in uninterruptible work.
sub _stop_channel_log_archive_worker {
    my ($self, $immediate_kill) = @_;
    my $pid = $self->{_channel_log_archive_pid};
    return 1 unless $pid;
    my ($collected, $wait_error) = (0, 0);
    SIGNAL: for my $signal ($immediate_kill ? ('KILL') : ('TERM', 'KILL')) {
        my $sent = 0;
        for (1 .. 10) {
            my $seen = waitpid($pid, WNOHANG);
            if ($seen == $pid || ($seen == -1 && $!{ECHILD})) {
                $collected = 1;
                last SIGNAL;
            }
            if ($seen == -1 && !$!{EINTR}) {
                $wait_error = 1;
                last SIGNAL;
            }
            if ($seen == 0 && !$sent) { kill $signal, $pid; $sent = 1; }
            usleep(50_000);
        }
    }
    unless ($collected || $wait_error) {
        my $seen = waitpid($pid, WNOHANG);
        $collected = 1 if $seen == $pid || ($seen == -1 && $!{ECHILD});
    }
    if ($collected) {
        eval { $self->{loop}->unwatch_process($pid) } if $self->{loop};
        if (($self->{_channel_log_archive_pid} // 0) == $pid) {
            delete $self->{_channel_log_archive_pid};
            delete $self->{_channel_log_archive_started};
        }
        return 1;
    }
    eval { $self->{logger}->log(1,
        'channel_log_archive: child reap unconfirmed; retaining process ownership')
        if $self->{logger}; };
    return 0;
}

sub start_channel_log_archive_async {
    my ($self) = @_;

    return 0 if $self->{_channel_log_archive_pid};

    my $adb = eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_DBNAME') } // '';
    $adb = '' if ref $adb;
    return 0 unless length $adb;

    my $loop = $self->{loop};
    unless ($loop && eval { $loop->can('watch_process') }) {
        $self->{logger}->log(1,
            'channel_log_archive: IO::Async watch_process unavailable; refusing synchronous fallback')
            if $self->{logger};
        return 0;
    }

    my $pid = fork();
    unless (defined $pid) {
        $self->{logger}->log(1, "channel_log_archive: fork failed: $!") if $self->{logger};
        return 0;
    }

    if ($pid == 0) {
        local $SIG{TERM} = 'DEFAULT';
        local $SIG{INT}  = 'DEFAULT';
        local $SIG{HUP}  = 'DEFAULT';

        my $parent_dbh = $self->{dbh};
        eval { $parent_dbh->{InactiveDestroy} = 1 if $parent_dbh };
        my $db_obj = $self->{db};
        eval { $db_obj->{dbh}{InactiveDestroy} = 1 if $db_obj && $db_obj->{dbh} };

        # A connector exception must not return the child to the scheduler.
        # Keep driver diagnostics out of the archive log.
        my $can_connect = $db_obj && eval { $db_obj->can('connect_isolated_handle') };
        my ($dbh) = $can_connect ? eval { $db_obj->connect_isolated_handle } : ();
        unless ($dbh) {
            my $reason = $can_connect ? 'isolated DB connection failed'
                : 'database wrapper has no isolated connector';
            eval { $self->{logger}->log(1, "channel_log_archive worker: $reason") if $self->{logger} };
            POSIX::_exit(2);
        }

        my %worker = %$self;
        $worker{dbh}  = $dbh;
        $worker{db}   = undef;
        $worker{loop} = undef;
        $worker{irc}  = undef;
        my $child = bless \%worker, ref($self) || 'Mediabot';
        my $moved = eval { $child->archive_channel_log };
        my $ok = defined $moved;
        if (!$ok) {
            my $reason = $@ ? 'archive routine threw an exception' : 'archive routine reported a hard failure';
            eval { $self->{logger}->log(1, "channel_log_archive worker: $reason") if $self->{logger} };
        }
        eval { $dbh->disconnect };
        POSIX::_exit($ok ? 0 : 3);
    }

    $self->{_channel_log_archive_pid} = $pid;
    $self->{_channel_log_archive_started} = Time::HiRes::time();
    my $watch_ok = eval {
        $loop->watch_process($pid, sub {
            my ($seen_pid, $status) = @_;
            return unless defined($seen_pid) && $seen_pid == $pid;
            return unless ($self->{_channel_log_archive_pid} // 0) == $pid;
            delete $self->{_channel_log_archive_pid};
            my $started = delete($self->{_channel_log_archive_started}) // Time::HiRes::time();
            my $elapsed = Time::HiRes::time() - $started;
            my $signal = $status & 127;
            my $exit = ($status >> 8) & 255;
            my $level = (!$signal && $exit == 0) ? 3 : 1;
            # mb573-B1: memorise pour .status (observabilite operateur).
            $self->{_archive_last_run} = {
                at => time(), exit => $exit, signal => $signal,
                elapsed => $elapsed,
            };
            $self->{logger}->log($level, sprintf(
                'channel_log_archive worker finished: exit=%d signal=%d elapsed=%.2fs',
                $exit, $signal, $elapsed)) if $self->{logger};
        });
        1;
    };
    unless ($watch_ok) {
        _stop_channel_log_archive_worker($self, 1);
        $self->{logger}->log(1,
            'channel_log_archive: could not register child watcher')
            if $self->{logger};
        return 0;
    }

    $self->{logger}->log(3, "channel_log_archive worker started pid=$pid") if $self->{logger};
    return 1;
}

sub archive_channel_log {
    my ($self) = @_;

    my $adb = eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_DBNAME') } // '';
    $adb = '' if ref $adb;
    return 0 unless length $adb;
    unless ($adb =~ /\A[A-Za-z0-9_]{1,64}\z/) {
        $self->{logger}->log(1, "archive_channel_log: invalid ARCHIVE_DBNAME");
        return undef;
    }

    # mb570-B1 + mb571-B1: DEUX politiques de retention. La presence part
    # vite (defaut 7 jours) ; le CONTENU (public/action/notice/topic) ne part
    # que si CONTENT_DAYS > 0 — opt-in explicite. Seul onthisday lit aujourd'hui
    # l'archive en complement. Les autres commandes/statistiques historiques
    # restent volontairement bornees a la table vive : l'operateur doit donc
    # traiter CONTENT_DAYS comme une fenetre de retention, pas comme une memoire
    # transparente pour toutes les fonctions.
    my $p_days = int(eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_PRESENCE_DAYS') } // 7);
    $p_days = 1    if $p_days < 1;
    $p_days = 3650 if $p_days > 3650;

    my $p_events_raw = eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_EVENTS') }
        // 'join,quit,mode,part,nick,kick';
    $p_events_raw = join(',', @$p_events_raw) if ref($p_events_raw) eq 'ARRAY';
    my @p_events = grep { /\A[a-z_]{1,16}\z/ } map { lc } grep { length }
        split /\s*,\s*/, $p_events_raw;
    unless (@p_events) {
        $self->{logger}->log(1, "archive_channel_log: no valid event in ARCHIVE_EVENTS");
        return undef;
    }

    my $c_days = int(eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_CONTENT_DAYS') } // 0);
    $c_days = 0     if $c_days < 0;
    $c_days = 36500 if $c_days > 36500;

    my $c_events_raw = eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_CONTENT_EVENTS') }
        // 'public,action,notice,topic,invite';
    $c_events_raw = join(',', @$c_events_raw) if ref($c_events_raw) eq 'ARRAY';
    my @c_events = grep { /\A[a-z_]{1,16}\z/ } map { lc } grep { length }
        split /\s*,\s*/, $c_events_raw;
    if ($c_days > 0 && !@c_events) {
        $self->{logger}->log(1,
            "archive_channel_log: CONTENT_DAYS is enabled but CONTENT_EVENTS has no valid event");
        return undef;
    }

    my $max_run = int(eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_MAX_PER_RUN') } // 200000);
    $max_run = 5000    if $max_run < 5000;
    $max_run = 2000000 if $max_run > 2000000;

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        $self->{logger}->log(1, "archive_channel_log: no database handle available")
            if $self->{logger};
        return undef;
    }

    # mb569-B1: pas de backticks — $adb est valide [A-Za-z0-9_]{1,64} plus
    # haut, le quoting d'identifiant est superflu (et l'audit securite
    # interdit les backticks apparies dans les chaines interpolees).
    my $atable = "$adb.CHANNEL_LOG_ARCHIVE";

    # Idempotent : meme schema que la table vivante.
    my $created = eval { $dbh->do("CREATE TABLE IF NOT EXISTS $atable LIKE CHANNEL_LOG") };
    unless (defined $created) {
        $self->{logger}->log(1, "archive_channel_log: cannot ensure $atable — check GRANTs on $adb");
        return undef;
    }

    my @policies = ( [ $p_days, \@p_events ] );
    push @policies, [ $c_days, \@c_events ] if $c_days > 0 && @c_events;

    my $total = 0;
    POLICY: for my $pol (@policies) {
    my ($days, $events_ref) = @$pol;
    my @events = @$events_ref;
    my $in_events = join(',', ('?') x @events);
    my $sel = $dbh->prepare(
        "SELECT id_channel_log FROM CHANNEL_LOG"
        . " WHERE ts < DATE_SUB(NOW(), INTERVAL ? DAY)"
        . " AND event_type IN ($in_events)"
        . " ORDER BY id_channel_log LIMIT 5000");
    unless ($sel) {
        $self->{logger}->log(1, "archive_channel_log: SELECT prepare failed") if $self->{logger};
        return undef;
    }

    while ($total < $max_run) {
        unless ($sel->execute($days, @events)) {
            $self->{logger}->log(1, "archive_channel_log: SELECT execute failed") if $self->{logger};
            return undef;
        }
        my @ids;
        # DBI returns an empty list for both EOF and failure. Check err
        # before finish can clear it, even when some IDs were returned.
        my $read_ok = eval {
            while (my ($id) = $sel->fetchrow_array) { push @ids, $id }
            !$sel->err;
        };
        my $finished = eval { $sel->finish };
        unless ($read_ok && $finished) {
            my $stage = $read_ok ? 'finish' : 'fetch';
            $self->{logger}->log(1, "archive_channel_log: SELECT $stage failed") if $self->{logger};
            return undef;
        }
        last unless @ids;

        # mb571-B1: MAX_PER_RUN is a strict ceiling even when it is not a
        # multiple of the 5000-row SQL batch size.
        my $remaining = $max_run - $total;
        splice(@ids, $remaining) if @ids > $remaining;

        my $in_ids = join(',', ('?') x @ids);
        # Only fixed stage names may enter the log, never driver text.
        my $stage = 'insert';
        my $removed = eval {
            my $inserted = $dbh->do(
                "INSERT IGNORE INTO $atable SELECT * FROM CHANNEL_LOG"
              . " WHERE id_channel_log IN ($in_ids)", undef, @ids);
            die "archive step failed\n"
                unless defined $inserted;
            # mb571-B1: existence of the same primary key is not enough. A
            # misconfigured shared archive database could already contain an unrelated
            # row with that id. Verify the copied row identity before deleting live data.
            $stage = 'verify';
            my ($present) = $dbh->selectrow_array(
                "SELECT COUNT(*) FROM $atable arch"
              . " JOIN CHANNEL_LOG live ON live.id_channel_log = arch.id_channel_log"
              . " WHERE live.id_channel_log IN ($in_ids)"
              . " AND arch.id_channel <=> live.id_channel"
              . " AND arch.ts <=> live.ts"
              . " AND BINARY COALESCE(arch.event_type,'') = BINARY COALESCE(live.event_type,'')"
              . " AND BINARY COALESCE(arch.nick,'') = BINARY COALESCE(live.nick,'')"
              . " AND BINARY COALESCE(arch.userhost,'') = BINARY COALESCE(live.userhost,'')"
              . " AND BINARY COALESCE(arch.publictext,'') = BINARY COALESCE(live.publictext,'')",
                undef, @ids);
            die "archive step failed\n"
                unless defined $present && $present == scalar(@ids);
            $stage = 'delete';
            my $deleted = $dbh->do(
                "DELETE FROM CHANNEL_LOG WHERE id_channel_log IN ($in_ids)",
                undef, @ids);
            die "archive step failed\n"
                unless defined $deleted;
            $deleted;
        };
        unless (defined $removed) {
            $self->{logger}->log(1, "archive_channel_log: batch aborted ($stage failed) — nothing lost, will retry next run");
            return undef;
        }
        # A true zero or an unknown DBI count cannot confirm a full batch.
        if ($removed != scalar(@ids)) {
            $self->{logger}->log(1, sprintf(
                'archive_channel_log: delete count mismatch (expected=%d reported=%d), stopping archive run',
                scalar(@ids), $removed));
            return undef;
        }
        $total += $removed;
        last if scalar(@ids) < 5000;
    }
    }

    $self->{logger}->log(3, "archive_channel_log: moved $total row(s) to $atable")
        if $total;
    return $total;
}

sub purge_channel_log {
    my ($self, $notify) = @_;
    my $days = int(eval { $self->{conf}->get('main.CHANNEL_LOG_RETENTION_DAYS') } // 90);
    return if $days <= 0;

    # mb571-B1: the legacy purge is monolithic and not archive-aware. Running it
    # after a bounded archive pass could delete eligible rows that MAX_PER_RUN
    # did not reach. Fail closed whenever the twin archive is configured.
    my $archive_db = eval { $self->{conf}->get('mysql.CHANNEL_LOG_ARCHIVE_DBNAME') } // '';
    $archive_db = '' if ref $archive_db;
    if (length $archive_db) {
        $self->{logger}->log(1,
            'purge_channel_log: disabled while CHANNEL_LOG_ARCHIVE_DBNAME is configured; keep retention at 0')
            if $self->{logger};
        return 0;
    }
    my $dbh = Mediabot::Helpers::current_dbh($self) or return;
    my ($sth, $rows);
    my $ok = eval {
        $sth = $dbh->prepare(
            "DELETE FROM CHANNEL_LOG WHERE ts < DATE_SUB(NOW(), INTERVAL ? DAY)"
        ) or die "prepare failed";
        $sth->execute($days) or die "execute failed";
        $rows = $sth->rows;
        die "unknown row count" unless defined($rows) && $rows >= 0;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, "purge_channel_log: deletion not confirmed") if $self->{logger};
        return;
    }

    if ($rows) {
        my $msg = "purge_channel_log: $rows row(s) deleted (>${days}d)";
        $self->{logger}->log(2, $msg);
        if ($notify) { $notify->($msg) }
        else { noticeConsoleChan($self, $msg) }
    }

    return $rows;
}

# ---------------------------------------------------------------------------
# post_onthisday_digest() — mb496
# Daily "on this day" digest: once a day, proactively post the onthisday recap
# to every joined channel that opted IN via the OnThisDayDigest chanset. This
# turns the reactive !onthisday (mb489) into a channel ritual that sparks
# conversation on its own. Shares _onthisday_lines() with the command, so the
# two never drift. Opt-IN (default off): a spontaneous post is more intrusive
# than a command, so channels must ask for it.
# Read-only against CHANNEL_LOG; silent on channels with no history that day.
# ---------------------------------------------------------------------------
sub post_onthisday_digest {
    my ($self) = @_;
    # Keep the synchronous API for offline callers only.
    return $self->_collect_daily_digest unless $self->{loop};
    return if $self->{_daily_digest_pending} || !$self->{irc} || $self->getQuit;

    my %targets;
    my $token = {};
    for my $obj (values %{ $self->{channels} // {} }) {
        my $name = eval { $obj->get_name };
        next unless defined $name && $name =~ /^#/;
        my $id = eval { $obj->get_id };
        next unless defined $id;
        my $ctx = Mediabot::IRC::DeliveryContext::capture_delivery_context($self, $name);
        next unless Mediabot::IRC::DeliveryContext::delivery_context_current($self, $ctx);
        $ctx->{digest_target} = [lc($name), $id, $token];
        $targets{lc $name} = $ctx;
    }
    return unless keys %targets;
    $self->{_daily_digest_targets} = { map { $_ => $token } keys %targets };
    $self->{_daily_digest_pending} = $token;
    my $finish = sub {
        my ($result) = @_;
        return unless ($self->{_daily_digest_pending} // 0) == $token;
        delete $self->{_daily_digest_pending};
        $self->{logger}->log(1, 'Daily digest worker failed or unavailable') unless $result->{ok};
    };
    my %delivered;
    my $worker = eval {
        require Mediabot::AsyncWorker;
        Mediabot::AsyncWorker->start(
            loop => $self->{loop}, label => 'onthisday_digest',
            timeout => 60, max_output => 262144,
            child => sub {
                my ($emit) = @_;
                my $owner = $self->{db};
                for my $handle ($self->{dbh}, $owner->{dbh}) {
                    $handle->{InactiveDestroy} = 1 if $handle;
                }
                my ($dbh) = $owner->connect_isolated_handle;
                die "digest connection unavailable\n" unless $dbh;
                local $self->{db};
                local $self->{dbh} = $dbh;
                local $self->{_chanset_cache} = {};
                local $self->{_chansetlist_cache} = {};
                my $ok = eval {
                    $dbh->do('SET SESSION innodb_lock_wait_timeout=1, lock_wait_timeout=1')
                        or die "digest timeout setup failed\n";
                    $self->_collect_daily_digest($emit, \%targets);
                    1;
                };
                eval { $dbh->disconnect };
                die "digest collection failed\n" unless $ok;
                return 1;
            },
            on_progress => sub {
                my ($row) = @_;
                return unless ($self->{_daily_digest_pending} // 0) == $token && ref($row) eq 'HASH';
                my ($name, $lines) = @$row{qw(channel lines)};
                return unless defined $name && !ref($name) && ref($lines) eq 'ARRAY'
                    && @$lines && @$lines <= 8 && !grep { !defined || ref } @$lines;
                my $ctx = $targets{lc $name} or return;
                return if $delivered{lc $name}++;
                $self->_deliver_daily_digest($name, $lines, $ctx);
            },
            on_done => $finish,
        );
    };
    $finish->({ok => 0}) unless $worker;
    return;
}

sub _collect_daily_digest {
    my ($self, $emit, $targets) = @_;
    my $dbh = Mediabot::Helpers::current_dbh($self) or return;
    my $posted = 0;
    for my $obj (values %{ $self->{channels} // {} }) {
        my $channel = eval { $obj->get_name };
        next unless defined $channel && $channel =~ /^#/;
        next if $emit && !$targets->{lc $channel};
        my $id_channel = eval { $obj->get_id };
        next unless defined $id_channel;
        next unless eval {
            Mediabot::Helpers::chanset_enabled($self, $channel, 'OnThisDayDigest', default => 0)
        };
        my @lines = eval {
            Mediabot::UserCommands::_onthisday_lines($self, $id_channel, $channel,
                dbh => $dbh, strict_live => !!$emit)
        };
        if ($@) {
            $self->{logger}->log(1, "Daily digest history unavailable for $channel");
            next;
        }
        next unless @lines;
        splice @lines, 8 if @lines > 8;
        if ($emit) {
            # Recheck after aggregation, independent of the child's first lookup.
            local $self->{_chanset_cache} = {};
            next unless Mediabot::Helpers::chanset_enabled($self, $channel, 'OnThisDayDigest', default => 0);
            $emit->({channel => $channel, lines => \@lines}) or die "digest output failed\n";
        } else {
            $self->_deliver_daily_digest($channel, \@lines);
        }
        $posted++;
    }
    return $posted;
}

sub _deliver_daily_digest {
    my ($self, $channel, $lines, $ctx) = @_;
    for my $line ("\x02On this day\x02 — a look back at $channel:", @$lines) {
        return if $ctx && !Mediabot::IRC::DeliveryContext::delivery_context_current($self, $ctx);
        Mediabot::Helpers::botPrivmsg($self, $channel, $line, {delivery_context => $ctx});
    }
}
# ---------------------------------------------------------------------------
sub purge_user_seen {
    my ($self, $notify) = @_;
    my $days = int(eval { $self->{conf}->get('main.USER_SEEN_RETENTION_DAYS') } // 180);
    return if $days <= 0;
    my $dbh = Mediabot::Helpers::current_dbh($self) or return;
    my ($sth, $rows);
    my $ok = eval {
        $sth = $dbh->prepare(
            "DELETE FROM USER_SEEN WHERE seen_at < DATE_SUB(NOW(), INTERVAL ? DAY)"
        ) or die "prepare failed";
        $sth->execute($days) or die "execute failed";
        $rows = $sth->rows;
        die "unknown row count" unless defined($rows) && $rows >= 0;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, "purge_user_seen: deletion not confirmed") if $self->{logger};
        return;
    }

    if ($rows) {
        my $msg = "purge_user_seen: $rows stale nick(s) purged (>${days}d)";
        $self->{logger}->log(2, $msg);
        if ($notify) { $notify->($msg) }
        else { noticeConsoleChan($self, $msg) }
    }

    return $rows;
}

# Keep at most one page in flight. A regular timer tick also recovers a
# stalled transport or an unconfirmed database update.
# Only the parent owns the IRC batch. A refused start may call on_done
# synchronously, so retire the token before admitting the next operation.
sub _expiry_worker {
    my ($self, $label, $work, $accept) = @_;
    my $token = $self->{_expiry_worker} = {};
    my $done = sub {
        my ($result) = @_;
        return unless ($self->{_expiry_worker} // 0) == $token;
        delete $self->{_expiry_worker};
        return if $self->getQuit;
        local $self->{_expiry_running} = 1;
        unless ($result->{ok}) {
            $self->{logger}->log(1, "channelban: $label unconfirmed, retrying next tick");
            return;
        }
        $accept->($result->{value});
    };
    my $worker = eval {
        require Mediabot::AsyncWorker;
        Mediabot::AsyncWorker->start(
            loop => $self->{loop}, label => $label, timeout => 5, max_output => 131072,
            child => sub {
                my $owner = $self->{db};
                for my $handle ($self->{dbh}, $owner->{dbh}, $self->{channel_ban}{dbh}) {
                    $handle->{InactiveDestroy} = 1 if $handle;
                }
                my ($db) = $owner->connect_isolated_handle;
                die "expiry connection unavailable
" unless $db;
                $db->do('SET SESSION innodb_lock_wait_timeout=1, lock_wait_timeout=1')
                    or die "expiry timeout setup failed
";
                my $store = Mediabot::ChannelBan->new(dbh => $db);
                my $value = $work->($store);
                $db->disconnect;
                return $value;
            },
            on_done => $done,
        );
    };
    $done->({ok => 0}) unless $worker;
    return 0;
}

sub process_expired_channel_bans {
    my ($self) = @_;
    my $bans = $self->{channel_ban} or return 0;
    return 0 if $self->{_expiry_running} || $self->{_expiry_worker} || $self->getQuit;
    local $self->{_expiry_running} = 1;

    if (my $batch = $self->{_expiry_batch}) {
        return $self->_finish_expiry_batch($batch);
    }
    my $irc = $self->{irc} or return 0;
    return 0 unless eval { $irc->is_connected };
    if ($self->{loop} && $self->{db}) {
        my $after = $self->{_expiry_cursor};
        my $epoch = $self->{_ban_identity_epoch} // 0;
        my $revision = $bans->{expiry_revision} // 0;
        my %snapshot;
        for my $name (keys %{$self->{channels} || {}}) {
            my $ch = $self->{channels}{lc $name} or next;
            my $target = eval { $ch->get_name } || $name;
            $snapshot{$target} = [$ch, Mediabot::IRC::DeliveryContext::capture_delivery_context($self, $target)];
        }
        return $self->_expiry_worker('ban_expiry_read', sub {
            return [$_[0]->expiry_page($after)];
        }, sub {
            my ($page) = @_;
            return unless ref($page) eq 'ARRAY' && ref($page->[0]) eq 'ARRAY';
            return unless $self->{irc} && refaddr($self->{irc}) == refaddr($irc)
                && eval { $irc->is_connected } && $self->{channel_ban} == $bans
                && ($self->{_ban_identity_epoch} // 0) == $epoch
                && ($bans->{expiry_revision} // 0) == $revision;
            $self->_dispatch_expiry_page($irc, @$page, \%snapshot);
        });
    }
    my ($rows, $cursor) = eval { $bans->expiry_page($self->{_expiry_cursor}) };
    unless ($rows) {
        $self->{logger}->log(1, 'channelban: failed to fetch expired bans');
        return 0;
    }
    return $self->_dispatch_expiry_page($irc, $rows, $cursor);
}

sub _dispatch_expiry_page {
    my ($self, $irc, $rows, $cursor, $snapshot) = @_;
    # Advance past unavailable channels too. Start over at the next sweep.
    $self->{_expiry_cursor} = $cursor;
    return 0 unless @$rows;

    # A direct SQL read can still produce deferred IRC writes. Bind those
    # channels before the first send, keeping SQL settlement synchronous.
    my $async = defined $snapshot;
    $snapshot //= {};
    my %names;
    for my $name (sort keys %{$self->{channels} || {}}) {
        my $ch = $self->{channels}{lc $name} or next;
        my $id = eval { $ch->get_id } or next;
        next if exists $names{$id};
        my $target = $names{$id} = eval { $ch->get_name } || $name;
        $snapshot->{$target} = [$ch, Mediabot::IRC::DeliveryContext::capture_delivery_context($self, $target)]
            unless $async;
    }
    my $batch = $self->{_expiry_batch} = {
        async => $async,
        started => Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()),
        sent => [], pending => [],
    };
    # A page may straddle a reconnect or a NETWORK/CASEMAPPING change.
    # Check each write as it settles, before waiting for its peers.
    my ($owner, $source) = ($self, $irc);
    Scalar::Util::weaken($owner);
    Scalar::Util::weaken($source);
    my $epoch = $self->{_ban_identity_epoch} // 0;
    my $current = sub {
        return $owner && $source && $owner->{irc}
            && refaddr($owner->{irc}) == refaddr($source)
            && ($owner->{_ban_identity_epoch} // 0) == $epoch
            && eval { $source->is_connected };
    };
    for my $ban (@$rows) {
        my ($id, $channel_id, $mask) = @$ban{qw(id_channel_ban id_channel mask)};
        my $channel = $names{$channel_id // ''};
        next unless $channel && $id && defined($mask) && length($mask)
            && $mask !~ /[\x00-\x20\x7f]/;
        last unless $current->();
        my $entry = $snapshot->{$channel} or next;
        # The pending list owns the context until settlement. A late
        # Future must not keep the transport alive through its callback.
        my $binding = $entry;
        Scalar::Util::weaken($binding);
        my $channel_current = sub {
            return unless $binding && $current->();
            my $live = $owner->{channels}{lc $channel} or return;
            return refaddr($live) == refaddr($binding->[0])
                && Mediabot::IRC::DeliveryContext::delivery_context_current($owner, $binding->[1]);
        };
        next unless $channel_current->();
        my $nick = eval { $irc->nick_folded };
        next unless defined($nick) && length($nick)
            && grep { lc($_) eq lc($nick) } $self->gethChannelsNicksOnChan($channel);

        my @writes = Mediabot::ChannelCommands::pending_expiry_writes($self, $channel, $ban);
        my $write = eval { $irc->send_message('MODE', undef, $channel, '-b', $mask) };
        if (ref($write) && eval { $write->isa('Future') }) {
            # Retire at write completion, independent of other channels and SQL retries.
            my $confirmed = 0;
            $write->on_done(sub {
                return unless $channel_current->();
                $confirmed = 1;
                $_->{expired} = 1 for @writes;
            });
            push @{$batch->{pending}}, [$write, $ban, \$confirmed, $entry];
        } elsif ($write && $channel_current->()) {
            $_->{expired} = 1 for @writes;
            push @{$batch->{sent}}, $ban;
        } else {
            $self->{logger}->log(1, "channelban: MODE -b failed for expired ban #$id");
        }
    }

    # Register only after dispatch, so synchronous completions cannot flush
    # a partial page. The batch owns its Futures until settlement or timeout.
    my ($weak, $job) = ($self, $batch);
    Scalar::Util::weaken($weak);
    Scalar::Util::weaken($job);
    for my $entry (@{$batch->{pending}}) {
        next if $entry->[0]->is_ready;
        $entry->[0]->on_ready(sub {
            return unless $weak && $job && !$weak->{_expiry_running} && !$weak->{_expiry_worker}
                && ($weak->{_expiry_batch} // 0) == $job;
            local $weak->{_expiry_running} = 1;
            $weak->_finish_expiry_batch($job);
        });
    }
    return $self->_finish_expiry_batch($batch);
}

sub _finish_expiry_batch {
    my ($self, $batch) = @_;
    my $pending = $batch->{pending};
    my $age = Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) - $batch->{started};
    return 0 if $age < 30 && grep { !$_->[0]->is_ready } @$pending;
    my $sent = $batch->{sent};
    for my $entry (@$pending) {
        my ($write, $ban, $confirmed) = @$entry;
        if ($write->is_done && $$confirmed) {
            push @$sent, $ban;
        } else {
            $write->failure if $write->is_failed;
            $self->{logger}->log(1, "channelban: unconfirmed MODE -b for #$ban->{id_channel_ban}");
        }
    }
    @$pending = ();
    # Keep the settled rows until SQL confirms the conditional update.
    # A timeout or lost reply retries only this update, never MODE.
    if (@$sent && $batch->{async}) {
        return 0 unless $self->{loop} && $self->{db} && !$self->getQuit;
        return $self->_expiry_worker('ban_expiry_write', sub {
            return $_[0]->mark_expired_batch($sent);
        }, sub {
            my ($count) = @_;
            return unless ($self->{_expiry_batch} // 0) == $batch
                && defined($count) && $count =~ /\A[0-9]+\z/ && $count <= @$sent;
            $self->_complete_expiry_batch($count);
            $self->{logger}->log(2, "channelban: expiration timer removed $count ban(s)") if $count;
        });
    }
    my $count = @$sent ? eval { $self->{channel_ban}->mark_expired_batch($sent) } : 0;
    unless (defined $count) {
        $self->{logger}->log(1, 'channelban: expiry update unconfirmed, retrying SQL next tick');
        return 0;
    }
    return $self->_complete_expiry_batch($count);
}

sub _complete_expiry_batch {
    my ($self, $count) = @_;
    delete $self->{_expiry_batch};
    if ($self->{metrics}) {
        $self->{metrics}->inc('mediabot_channel_bans_expired_total') for 1 .. $count;
    }

    # Yield between pages. A superseded continuation must not start a new sweep.
    my $cursor = $self->{_expiry_cursor};
    if ($cursor && $self->{loop}) {
        my $bot = $self;
        Scalar::Util::weaken($bot);
        eval {
            $self->{loop}->watch_time(after => 2, code => sub {
                return unless $bot && !$bot->{Quit} && !$bot->{_expiry_batch}
                    && ($bot->{_expiry_cursor} // 0) == $cursor;
                $bot->process_expired_channel_bans;
            });
        };
    }
    return $count;
}

# ---------------------------------------------------------------------------
# _fetch_user_for_dcc($nick)
#
# Shared DB lookup for DCC CHAT validation.
# Returns hashref {id_user, nickname, level, description} or undef.
# ---------------------------------------------------------------------------
sub _fetch_user_for_dcc {
    my ($self, $nick) = @_;

    my ($sth, $row);
    my $ok = eval {
        my $dbh = Mediabot::Helpers::current_dbh($self) or die 'connection';
        $sth = $dbh->prepare(q{
            SELECT u.id_user, u.nickname, ul.level, ul.description
            FROM USER u
            JOIN USER_LEVEL ul ON ul.id_user_level = u.id_user_level
            WHERE u.nickname = ?
            LIMIT 1
        }) or die 'prepare';
        $sth->execute($nick) or die 'execute';
        $row = $sth->fetchrow_hashref;
        die 'fetch' if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, 'DCC: account lookup failed') if $self->{logger};
        return undef;
    }
    # Keep invalid levels out of the numeric comparisons in both handlers.
    return undef unless ref($row) eq 'HASH' && defined($row->{level})
        && !ref($row->{level}) && $row->{level} =~ /\A[0-9]+\z/;
    return $row;
}

# ---------------------------------------------------------------------------
# _handle_ctcp_chat_request($message, $nick)
#
# Called when a simple Eggdrop-style CTCP CHAT request is received:
#   /ctcp <botnick> CHAT
#
# The requester must be a known Mediabot user with global level <= 1
# before we offer a DCC CHAT Partyline session.
# ---------------------------------------------------------------------------
sub _handle_ctcp_chat_request {
    my ($self, $message, $nick) = @_;

    my $logger = $self->{logger};

    unless ($self->{partyline} && $self->{partyline}->can('offer_dcc_chat')) {
        $logger->log(1, "CTCP CHAT from $nick: Partyline not available - ignored");
        return;
    }

    my $row = $self->_fetch_user_for_dcc($nick);

    unless ($row) {
        $logger->log(2, "CTCP CHAT from $nick: unknown user or DB error - ignored");
        return;
    }

    unless (defined($row->{level}) && $row->{level} <= 1) {
        $logger->log(2, sprintf(
            "CTCP CHAT from %s: insufficient level (%s=%d) - ignored",
            $nick, $row->{description} // '?', $row->{level} // -1
        ));
        return;
    }

    $logger->log(2, sprintf(
        "CTCP CHAT from %s (level=%s): offering DCC CHAT",
        $nick, $row->{description}
    ));

    $self->{partyline}->offer_dcc_chat($nick);
}

# ---------------------------------------------------------------------------
# _handle_dcc_chat_request($message, $nick, $ip_int, $port)
#
# Called when a CTCP DCC CHAT request is received as a private PRIVMSG.
# Validates the requesting user (must be known in DB with level <= 1),
# then delegates the actual TCP connection to Partyline->accept_dcc_chat().
# ---------------------------------------------------------------------------

sub _dcc_token_hint {
    my ($token) = @_;

    return 'none' unless defined $token && $token ne '';

    my $s = "$token";
    return 'redacted' if length($s) <= 4;

    my $prefix = substr($s, 0, 2);
    my $suffix = substr($s, -2);

    return $prefix . '...' . $suffix;
}


sub _handle_dcc_chat_request {
    my ($self, $message, $nick, $ip_int, $port, $token) = @_;

    my $logger = $self->{logger};

    # ── Detect passive DCC CHAT (ip=0 port=0 token=opaque-safe-id) ───────────────────────
    # mb142-B2: token alphanumerique accepte, pas seulement numerique
    my $is_passive = (defined $ip_int && !ref($ip_int) && $ip_int =~ /\A0+\z/
                   && defined $port && !ref($port) && $port =~ /\A0+\z/
                   && defined $token  && length($token) > 0
                   && $token =~ /^[A-Za-z0-9._-]+$/);

    # MB332-B1: an active DCC request controls an outbound connection made by
    # the bot. Validate both the 32-bit address and the destination class before
    # looking up the user or delegating to Partyline. Passive DCC keeps its
    # historical token-based flow and does not provide an outbound target here.
    my ($active_target_ok, $active_ip, $active_target_reason) = (1, undef, 'passive');
    unless ($is_passive) {
        ($active_target_ok, $active_ip, $active_target_reason)
            = validate_dcc_active_target($ip_int, $port);

        unless ($active_target_ok) {
            my $safe_ip = defined($active_ip) ? $active_ip : 'invalid';
            my $safe_port = !defined($port) ? 'undef'
                : !ref($port) && length($port) <= 16 && $port =~ /\A[0-9]+\z/
                ? $port : 'invalid';
            $logger->log(
                1,
                "DCC CHAT from $nick: rejected active target "
                . "$safe_ip:$safe_port reason=$active_target_reason"
            );
            return;
        }
    }

    # ── Partyline must be available ──────────────────────────────────────────
    unless ($self->{partyline} && $self->{partyline}->can('accept_dcc_chat')) {
        $logger->log(1, "DCC CHAT from $nick: Partyline not available - ignored");
        return;
    }

    # ── Look up user in DB - must exist and have level <= 1 ─────────────────
    my $row = $self->_fetch_user_for_dcc($nick);

    unless ($row) {
        $logger->log(2, "DCC CHAT from $nick: unknown user or DB error - ignored");
        return;
    }

    unless (defined($row->{level}) && $row->{level} <= 1) {
        $logger->log(2, sprintf(
            "DCC CHAT from %s: insufficient level (%s=%d) - ignored",
            $nick, $row->{description} // '?', $row->{level} // -1
        ));
        return;
    }

    # ── Delegate to Partyline ────────────────────────────────────────────────
    if ($is_passive) {
        my $token_hint = _dcc_token_hint($token);
        $logger->log(2, sprintf(
            "DCC CHAT from %s (level=%s): passive mode - token=%s",
            $nick, $row->{description}, $token_hint
        ));
        $self->{partyline}->accept_dcc_chat_passive($nick, $token);
    }
    else {
        $logger->log(2, sprintf(
            "DCC CHAT from %s (level=%s): active mode - target=%s:%d",
            $nick, $row->{description}, $active_ip, $port
        ));
        $self->{partyline}->accept_dcc_chat($nick, $ip_int, $port);
    }
}

1;
