#!/usr/bin/perl

# +---------------------------------------------------------------------------+
# !          MEDIABOT V3   (Net::Async::IRC bot)                              !
# +---------------------------------------------------------------------------+

# +---------------------------------------------------------------------------+
# !          MODULES                                                          !
# +---------------------------------------------------------------------------+
BEGIN {push @INC, '.';}
use strict;
use warnings;
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use diagnostics;
use POSIX qw/setsid strftime mktime/;
use Getopt::Long;
use File::Basename;
use Mediabot::Mediabot;
use Mediabot::IRC::JoinSchedule ();
use Mediabot::Helpers ();
use Mediabot::IRC::Text ();
use Mediabot::Conf;
use Mediabot::Log;
use Mediabot::Metrics;
use Mediabot::AsyncWorker ();
use Mediabot::ChannelReport ();
use Mediabot::Retention ();
use Mediabot::BirthdayCheck ();
use Mediabot::Achievements;
use Mediabot::AI::ConversationObserver ();
use Mediabot::AI::ConversationExclusion ();
use Mediabot::AI::ConversationDryRun ();
use Mediabot::AI::ConversationEmission ();
use Mediabot::AI::ConversationSender ();
use Mediabot::AI::MetaRuntime ();
use Mediabot::AI ();
use Mediabot::IRC::CaseMapping ();
use Mediabot::Spark::State ();
use Mediabot::Spark::Observer ();
use Mediabot::Spark::Orchestrator ();
use Mediabot::Spark::Generator ();
use Mediabot::Spark::DryRun ();
use Mediabot::Spark::Sender ();
use Mediabot::Spark::Portal ();
use Mediabot::Spark::Mosaic qw(
    mosaic_target_for_regime
    mosaic_opening_generation
);
use Mediabot::Spark::Identity ();
use Mediabot::Spark::Event qw(
    spark_event_requires_response spark_event_is_momentum
);
use Mediabot::VDM::Runtime ();
use Mediabot::DTC::AsyncFetcher ();
use Mediabot::Radio::Icecast;
use Mediabot::DB;
use Mediabot::Channel;
use Mediabot::Partyline;
use Mediabot::ChannelBan;
use Mediabot::Fullop;
use Mediabot::DCC qw(parse_ctcp_payload parse_dcc_payload is_ctcp_chat is_dcc_chat
                      is_dcc_active is_dcc_passive ip_int_to_ipv4);
use IO::Async::Loop;
use IO::Async::Timer::Periodic;
use Time::HiRes ();
use Scalar::Util ();
use Mediabot::Scheduler;
use Mediabot::RSS::Runtime;
use Mediabot::RandomQuote::Runtime;
use Mediabot::Diagnostics::Publisher;
use IO::Async::Timer::Countdown;
use Net::Async::IRC;
use Mediabot::IRC::Transport ();
use Mediabot::IRC::Recovery ();
use utf8;
use Encode qw(encode);

use open qw(:std :encoding(UTF-8));
binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');

# +---------------------------------------------------------------------------+
# !          SETTINGS                                                         !
# +---------------------------------------------------------------------------+
my $CONFIG_FILE;
my $MAIN_PROG_VERSION;
my $MAIN_GIT_VERSION;
my $MAIN_PROG_CHECK_CONFIG = 0;
my $MAIN_PID_FILE;
my $MAIN_PROG_DAEMON = 0;

# +---------------------------------------------------------------------------+
# !          GLOBAL VARS                                                      !
# +---------------------------------------------------------------------------+
my $BOTNICK_WASNOT_TRIGGERED = 0;
my $BOTNICK_WAS_TRIGGERED = 1;

# +---------------------------------------------------------------------------+
# !          SUBS DECLARATION                                                 !
# +---------------------------------------------------------------------------+
sub usage;
sub log_message;
sub log_info;
sub log_warn;
sub log_error;
sub catch_hup;
sub catch_term;
sub catch_int;
sub reconnect;
sub _reset_irc_reconnect_state;
sub getVersion;
sub _build_irc;
sub _wit_send_transport;
sub _wit_sync_sender_arm;
sub _conversation_busy;
sub _spark_runtime;
sub _spark_ai_dryrun;
sub _spark_sender;
sub _spark_sync_sender_arm;
sub _spark_action_arm_enabled;
sub _spark_game_active;
sub _spark_delivery_state;
sub _spark_handle_candidate;
sub _spark_portal_runtime;
sub _spark_mosaic_runtime;
sub _spark_submit_portal_close;
sub _spark_handle_portal_completion;
sub _spark_fail_portal_close;
sub _spark_submit_mosaic_close;
sub _spark_handle_mosaic_completion;
sub _spark_fail_mosaic_close;
sub _spark_tick_mosaic_lifecycle;
sub _spark_vdm_runtime;
sub _spark_handle_vdm_candidate;
sub _spark_dtc_fetcher;
sub _spark_handle_dtc_candidate;
sub _spark_finish_human_event;
sub _spark_observe_public_line;
sub _spark_tick_all;

sub _wit_send_transport {
    my ($bot, $channel, $text) = @_;
    return 0 unless $bot && defined($channel) && defined($text) && $text ne q{};
    # One conversational turn must fit one wire message, including Unicode.
    # Do not let the ordinary helper splitter turn it into several replies.
    my $wire_bytes = utf8::is_utf8($text) ? length(Encode::encode('UTF-8', $text)) : length($text);
    return 0 if $wire_bytes > 400;

    my $ok = eval {
        Mediabot::Helpers::botPrivmsg($bot, $channel, $text, { no_defer => 1 });
    };
    return $ok ? 1 : 0;
}

sub _wit_sync_sender_arm {
    my ($bot, $sender) = @_;
    return 0 unless $bot && $sender;

    # MB701-D-C: a second, process-wide master switch controls whether the
    # dedicated sender may deliver. Missing/malformed config fails closed.
    # +Wit remains a separate per-channel authorization gate.
    my $want_armed = eval {
        $bot->{conf}->get_int(
            'main.WIT_SEND_ARMED',
            default => 0,
            min     => 0,
            max     => 1,
        );
    } ? 1 : 0;

    my $ok = eval {
        if ($want_armed) {
            $sender->arm();
        } else {
            $sender->disarm();
        }
        1;
    };

    # Any synchronization failure must leave the sender disarmed.
    unless ($ok) {
        eval { $sender->disarm(); };
        return 0;
    }

    return eval { $sender->is_armed() } ? 1 : 0;
}

sub _spark_runtime {
    my ($bot) = @_;
    return undef unless $bot;

    $bot->{spark_state} ||= Mediabot::Spark::State->new();
    $bot->{spark_observer} ||= Mediabot::Spark::Observer->new();

    require Mediabot::Spark::Config;
    my $options = Mediabot::Spark::Config::orchestrator_options($bot->{conf});
    $bot->{spark_orchestrator} ||= Mediabot::Spark::Orchestrator->new(
        state    => $bot->{spark_state},
        observer => $bot->{spark_observer},
        %$options,
    );

    return $bot->{spark_orchestrator};
}

sub _spark_ai_dryrun {
    my ($bot) = @_;
    return undef unless $bot;

    $bot->{spark_generator} ||= Mediabot::Spark::Generator->new(
        conf       => $bot->{conf},
        loop_owner => $bot,
    );
    $bot->{spark_ai_dryrun} ||= Mediabot::Spark::DryRun->new(
        generator => $bot->{spark_generator},
    );

    return $bot->{spark_ai_dryrun};
}

sub _spark_sender {
    my ($bot) = @_;
    return undef unless $bot;

    $bot->{spark_sender} ||= Mediabot::Spark::Sender->new(
        command_char_cb => sub {
            $bot->{conf}->get('main.MAIN_PROG_CMD_CHAR')
        },
        send_cb => sub {
            my ($channel, $text) = @_;
            return 0 unless defined($channel) && defined($text) && length($text);
            my $ok = eval {
                Mediabot::Helpers::botPrivmsg($bot, $channel, $text, { no_defer => 1 });
            };
            return $ok ? 1 : 0;
        },
    );
    return $bot->{spark_sender};
}

sub _spark_portal_runtime {
    my ($bot) = @_;
    return undef unless $bot;
    $bot->{spark_portal} ||= Mediabot::Spark::Portal->new();
    return $bot->{spark_portal};
}

sub _spark_mosaic_runtime {
    my ($bot) = @_;
    return undef unless $bot;
    $bot->{spark_mosaic} ||= Mediabot::Spark::Mosaic->new();
    return $bot->{spark_mosaic};
}

sub _spark_sync_sender_arm {
    my ($bot, $sender) = @_;
    return 0 unless $bot && $sender;

    my $want_armed = eval {
        $bot->{conf}->get_int(
            'main.SPARK_SEND_ARMED',
            default => 0,
            min     => 0,
            max     => 1,
        );
    } ? 1 : 0;

    my $ok = eval {
        $want_armed ? $sender->arm() : $sender->disarm();
        1;
    };
    unless ($ok) {
        eval { $sender->disarm(); };
        return 0;
    }
    return eval { $sender->is_armed() } ? 1 : 0;
}

sub _spark_action_arm_enabled {
    my ($bot) = @_;
    return 0 unless $bot;
    return eval {
        $bot->{conf}->get_int(
            'main.SPARK_ACTION_SEND_ARMED',
            default => 0,
            min     => 0,
            max     => 1,
        ) ? 1 : 0;
    } || 0;
}

sub _spark_game_active {
    my ($bot, $channel) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;

    for my $key ($channel, lc($channel)) {
        return 1 if ref($bot->{_trivia}{$key}) eq 'HASH'
            && $bot->{_trivia}{$key}{active};
        return 1 if ref($bot->{_trivia_fetch}{$key}) eq 'HASH';
        return 1 if ref($bot->{_quotegame}{$key}) eq 'HASH'
            && $bot->{_quotegame}{$key}{active};
    }

    return 0;
}

sub _conversation_busy {
    my ($bot, $channel) = @_;
    return 1 unless $bot && defined($channel) && $channel =~ /^#/;
    return 1 if _spark_game_active($bot, $channel);
    if ($bot->{spark_state}) {
        my $state = eval { $bot->{spark_state}->snapshot($channel) };
        return 1 unless ref($state) eq 'HASH';
        return 1 if $state->{event_active};
    }
    if ($bot->{spark_ai_dryrun}) {
        my $pending = eval { $bot->{spark_ai_dryrun}->channel_inflight($channel) };
        return 1 if $@ || $pending;
    }
    for my $key ($channel, lc($channel)) {
        return 1 if ref($bot->{_flood_outq}{$key}{items}) eq 'ARRAY'
            && @{ $bot->{_flood_outq}{$key}{items} };
        return 1 if ($bot->{_af}{$key}{silenced_until} // 0) > time();
    }
    return 0;
}

sub _spark_delivery_state {
    my ($bot, $channel) = @_;
    return {} unless $bot && defined($channel) && $channel =~ /^#/;

    my $enabled = eval {
        Mediabot::Helpers::chanset_enabled($bot, $channel, 'Spark', default => 0)
    } ? 1 : 0;
    my $action_enabled = eval {
        Mediabot::Helpers::chanset_enabled(
            $bot, $channel, 'SparkAction', default => 0,
        )
    } ? 1 : 0;

    my $irc_state = eval { $bot->{wit_runtime_state}->snapshot($channel) };
    $irc_state = {} unless ref($irc_state) eq 'HASH';

    my $wit_pending = 0;
    if ($bot->{wit_dryrun}
        && eval { $bot->{wit_dryrun}->can('channel_inflight') }) {
        $wit_pending = eval { $bot->{wit_dryrun}->channel_inflight($channel) } ? 1 : 0;
    }

    my $current_generation = eval {
        $bot->{spark_state}->capture_event_generation($channel)
    };

    my $flood_suppressed = 1;
    if ($bot->{spark_orchestrator}) {
        $flood_suppressed = eval {
            $bot->{spark_orchestrator}->flood_suppressed($channel) ? 1 : 0
        };
        $flood_suppressed = 1 if $@;
    }

    my $pending_reply = $bot->{_meta_ai_runtime}
        && $bot->{_meta_ai_runtime}->channel_inflight($channel);
    my $pressure = eval { $bot->{spark_orchestrator}->delivery_pressure($channel) };
    $pressure = { bot_pressure => 1, action_bot_pressure => 1 }
        unless ref($pressure) eq 'HASH';

    return {
        enabled            => $enabled,
        action_enabled     => $action_enabled,
        action_armed       => _spark_action_arm_enabled($bot),
        runtime_active     => $irc_state->{runtime_active} ? 1 : 0,
        irc_connected      => $irc_state->{irc_connected} ? 1 : 0,
        channel_joined     => $irc_state->{channel_joined} ? 1 : 0,
        flood_suppressed   => $flood_suppressed ? 1 : 0,
        game_active        => _spark_game_active($bot, $channel) ? 1 : 0,
        wit_pending        => $wit_pending,
        current_generation => $current_generation,
        bot_pressure       => ($pending_reply || $pressure->{bot_pressure}) ? 1 : 0,
        action_bot_pressure => ($pending_reply || $pressure->{action_bot_pressure}) ? 1 : 0,
    };
}

sub _spark_finish_ambient_delivery {
    my ($bot, $channel, $kind) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    return 0 unless defined($kind) && !ref($kind);

    my $requires_response = eval { spark_event_requires_response($kind) };
    return 0 if $@ || $requires_response;

    my $momentum_kind = eval { spark_event_is_momentum($kind) } ? 1 : 0;
    my $action_cooldown = $momentum_kind
        ? eval {
            $bot->{spark_orchestrator}->action_cooldown_seconds($channel)
        }
        : ($kind eq 'vdm' || $kind eq 'dtc') ? 2_400
        : undef;

    my $done = eval {
        $bot->{spark_state}->finish_event(
            channel => $channel,
            outcome => 'delivered',
            (defined($action_cooldown)
                ? (cooldown_seconds => $action_cooldown)
                : ()),
        )
    };
    return 0 unless ref($done) eq 'HASH';

    my $action_pacing;
    if ($momentum_kind && $bot->{spark_orchestrator}) {
        $action_pacing = eval {
            $bot->{spark_orchestrator}->mark_action_delivered($channel)
        };
    }

    $bot->{logger}->log(
        3,
        '[SPARK_EVENT] channel=' . $channel
            . ' outcome=delivered kind=' . $kind
            . ' participation=not_applicable'
            . ' miss_streak=' . int($done->{miss_streak} // 0)
            . ' cooldown_seconds=' . int($done->{cooldown_seconds} // 0)
            . (ref($action_pacing) eq 'HASH'
                ? ' action_cooldown_seconds='
                    . int($action_pacing->{cooldown_seconds} // 0)
                : '')
    );
    return 1;
}

sub _spark_handle_candidate {
    my ($bot, $channel, $duration_seconds, $candidate) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    return 0 unless ref($candidate) eq 'HASH';

    my $kind = $candidate->{kind};
    my $generated = $candidate->{generated};
    return 0 unless defined($kind) && ref($generated) eq 'HASH';
    my $momentum_kind = eval { spark_event_is_momentum($kind) } ? 1 : 0;

    my $sender = eval { _spark_sender($bot) };
    unless ($sender) {
        $bot->{logger}->log(1, "Spark sender unavailable channel=$channel");
        return 0;
    }

    unless (_spark_sync_sender_arm($bot, $sender)) {
        my $line = Mediabot::Spark::Sender::format_sender_log($channel, {
            action => 'no_send', reason => 'kill_switch', kind => $kind,
        });
        $bot->{logger}->log(3, $line) if defined $line;
        return 0;
    }

    my $pre = _spark_delivery_state($bot, $channel);
    my $blocked = !$pre->{enabled}        ? 'disabled'
                : $momentum_kind && !$pre->{action_enabled}
                    ? 'action_disabled'
                : $momentum_kind && !$pre->{action_armed}
                    ? 'action_kill_switch'
                : !$pre->{runtime_active} ? 'runtime_inactive'
                : !$pre->{irc_connected}  ? 'irc_disconnected'
                : !$pre->{channel_joined} ? 'not_joined'
                : $pre->{flood_suppressed} ? 'flood_suppressed'
                : $pre->{game_active}     ? 'game_active'
                : $pre->{wit_pending}     ? 'wit_pending'
                : ($momentum_kind ? $pre->{action_bot_pressure} : $pre->{bot_pressure})
                    ? 'bot_pressure'
                : undef;
    if (defined $blocked) {
        my $line = Mediabot::Spark::Sender::format_sender_log($channel, {
            action => 'no_send', reason => $blocked, kind => $kind,
        });
        $bot->{logger}->log(3, $line) if defined $line;
        return 0;
    }

    my $generation = eval {
        $bot->{spark_state}->begin_event(
            channel          => $channel,
            kind             => $kind,
            duration_seconds => $duration_seconds,
        )
    };
    unless ($generation) {
        my $line = Mediabot::Spark::Sender::format_sender_log($channel, {
            action => 'no_send', reason => 'event_unavailable', kind => $kind,
        });
        $bot->{logger}->log(3, $line) if defined $line;
        return 0;
    }

    my ($portal, $mosaic);
    if ($kind eq 'portal') {
        $portal = eval { _spark_portal_runtime($bot) };
        my $collector = $portal
            ? eval {
                $portal->begin(
                    channel => $channel,
                    generation => $generation,
                )
            }
            : undef;
        unless (ref($collector) eq 'HASH'
            && ($collector->{action} // '') eq 'begin') {
            eval { $bot->{spark_state}->invalidate_event($channel); };
            my $line = Mediabot::Spark::Sender::format_sender_log($channel, {
                action => 'no_send', reason => 'portal_collector_error',
                kind => $kind, generation => $generation,
            });
            $bot->{logger}->log(3, $line) if defined $line;
            return 0;
        }
    }
    elsif ($kind eq 'mosaic') {
        $mosaic = eval { _spark_mosaic_runtime($bot) };
        my $collector = $mosaic
            ? eval {
                $mosaic->begin(
                    channel => $channel,
                    generation => $generation,
                    target => $candidate->{target},
                )
            }
            : undef;
        unless (ref($collector) eq 'HASH'
            && ($collector->{action} // '') eq 'begin') {
            eval { $bot->{spark_state}->invalidate_event($channel); };
            my $line = Mediabot::Spark::Sender::format_sender_log($channel, {
                action => 'no_send', reason => 'mosaic_collector_error',
                kind => $kind, generation => $generation,
            });
            $bot->{logger}->log(3, $line) if defined $line;
            return 0;
        }
        my $mosaic_log = Mediabot::Spark::Mosaic::format_mosaic_log(
            $channel, $collector,
        );
        $bot->{logger}->log(3, $mosaic_log) if defined $mosaic_log;
    }

    my $send = eval {
        $sender->attempt_send(
            channel    => $channel,
            kind       => $kind,
            generation => $generation,
            generated  => $generated,
            state_cb   => sub { _spark_delivery_state($bot, $channel) },
        )
    };
    $send = {
        action => 'no_send', reason => 'sender_exception',
        kind => $kind, generation => $generation,
    } unless ref($send) eq 'HASH';

    if (($send->{action} // '') ne 'sent') {
        eval { $bot->{spark_state}->invalidate_event($channel); };
        eval { $portal->forget_channel($channel); } if $portal;
        eval { $mosaic->forget_channel($channel); } if $mosaic;
    }

    my $line = Mediabot::Spark::Sender::format_sender_log($channel, $send);
    $bot->{logger}->log(3, $line) if defined $line;
    _spark_finish_ambient_delivery($bot, $channel, $kind)
        if ($send->{action} // '') eq 'sent';
    return (($send->{action} // '') eq 'sent') ? 1 : 0;
}

sub _spark_fail_portal_close {
    my ($bot, $channel, $generation, $reason) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    $reason = 'portal_close_error'
        unless defined($reason) && !ref($reason)
            && $reason =~ /^[a-z_]{1,64}\z/;

    my $portal = eval { _spark_portal_runtime($bot) };
    my $portal_state = $portal ? eval { $portal->snapshot($channel) } : {};
    my $count = ref($portal_state) eq 'HASH'
        ? int($portal_state->{count} // 0)
        : 0;

    my $state = eval { $bot->{spark_state}->snapshot($channel) };
    if (ref($state) eq 'HASH'
        && $state->{event_active}
        && ($state->{event_kind} // '') eq 'portal'
        && int($state->{current_generation} // 0) == int($generation // 0)) {
        eval {
            $bot->{spark_state}->finish_event(
                channel => $channel,
                outcome => 'error',
            );
        };
    }

    eval { $portal->forget_channel($channel); } if $portal;

    my $line = Mediabot::Spark::Portal::format_portal_log($channel, {
        action => 'close_failed',
        reason => $reason,
        generation => int($generation // 0),
        count => $count,
        target => 3,
    });
    $bot->{logger}->log(3, $line) if defined $line;
    return 1;
}

sub _spark_handle_portal_completion {
    my ($bot, $channel, $generation, $candidate) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    return _spark_fail_portal_close(
        $bot, $channel, $generation, 'invalid_candidate',
    ) unless ref($candidate) eq 'HASH'
        && ($candidate->{kind} // '') eq 'portal'
        && ref($candidate->{generated}) eq 'HASH';

    my $sender = eval { _spark_sender($bot) };
    return _spark_fail_portal_close(
        $bot, $channel, $generation, 'sender_unavailable',
    ) unless $sender && _spark_sync_sender_arm($bot, $sender);

    my $portal = eval { _spark_portal_runtime($bot) };
    my $portal_state = $portal ? eval { $portal->snapshot($channel) } : {};
    my $count = ref($portal_state) eq 'HASH'
        ? int($portal_state->{count} // 0)
        : 0;

    my $send = eval {
        $sender->attempt_send(
            channel      => $channel,
            kind         => 'portal',
            generation   => $generation,
            continuation => 1,
            generated    => $candidate->{generated},
            state_cb     => sub { _spark_delivery_state($bot, $channel) },
        )
    };
    $send = {
        action => 'no_send', reason => 'sender_exception',
        kind => 'portal', generation => $generation, continuation => 1,
    } unless ref($send) eq 'HASH';

    my $sender_log = Mediabot::Spark::Sender::format_sender_log(
        $channel, $send,
    );
    $bot->{logger}->log(3, $sender_log) if defined $sender_log;

    unless (($send->{action} // '') eq 'sent') {
        return _spark_fail_portal_close(
            $bot,
            $channel,
            $generation,
            $send->{reason} // 'send_failed',
        );
    }

    my $done = eval {
        $bot->{spark_state}->finish_event(
            channel => $channel,
            outcome => 'engaged',
        )
    };
    eval { $portal->forget_channel($channel); } if $portal;

    my $portal_log = Mediabot::Spark::Portal::format_portal_log($channel, {
        action => 'close_sent',
        reason => 'synthesis_delivered',
        generation => $generation,
        count => $count,
        target => 3,
    });
    $bot->{logger}->log(3, $portal_log) if defined $portal_log;

    if (ref($done) eq 'HASH') {
        $bot->{logger}->log(
            3,
            '[SPARK_EVENT] channel=' . $channel
                . ' outcome=engaged kind=portal'
                . ' interaction=contributions'
                . ' contributions=' . $count
                . ' close=sent'
                . ' miss_streak=' . int($done->{miss_streak} // 0)
                . ' cooldown_seconds=' . int($done->{cooldown_seconds} // 0)
        );
    }
    return ref($done) eq 'HASH' ? 1 : 0;
}

sub _spark_submit_portal_close {
    my ($bot, $channel, $generation, $trigger) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    $trigger = 'target_reached'
        unless defined($trigger) && !ref($trigger)
            && $trigger =~ /^(?:target_reached|deadline_fallback)\z/;

    my $portal = eval { _spark_portal_runtime($bot) };
    return _spark_fail_portal_close(
        $bot, $channel, $generation, 'collector_unavailable',
    ) unless $portal;

    my $portal_state = eval { $portal->snapshot($channel) };
    my $contributions = eval {
        $portal->contributions(
            channel => $channel,
            generation => $generation,
        )
    };
    return _spark_fail_portal_close(
        $bot, $channel, $generation, 'insufficient_contributions',
    ) unless ref($portal_state) eq 'HASH'
        && ($portal_state->{phase} // '') eq 'closing'
        && ref($contributions) eq 'ARRAY'
        && @$contributions >= 2;

    my $state = eval { $bot->{spark_state}->snapshot($channel) };
    return _spark_fail_portal_close(
        $bot, $channel, $generation, 'stale_generation',
    ) unless ref($state) eq 'HASH'
        && $state->{event_active}
        && ($state->{event_kind} // '') eq 'portal'
        && int($state->{current_generation} // 0) == int($generation);

    my $dryrun = eval { _spark_ai_dryrun($bot) };
    return _spark_fail_portal_close(
        $bot, $channel, $generation, 'generator_unavailable',
    ) unless $dryrun;

    my $completed = 0;
    my $started = eval {
        $dryrun->submit_candidate(
            channel => $channel,
            kind => 'portal',
            language => Mediabot::Helpers::channel_lang($bot, $channel),
            context => [],
            contributions => $contributions,
            provider => 'auto',
            on_candidate => sub {
                my ($candidate) = @_;
                $completed = 1;
                _spark_handle_portal_completion(
                    $bot, $channel, $generation, $candidate,
                );
            },
            on_result => sub {
                my ($ai_summary) = @_;
                $ai_summary = {
                    action => 'no_content',
                    reason => 'invalid_generator_result',
                    kind => 'portal',
                } unless ref($ai_summary) eq 'HASH';
                my $ai_log = Mediabot::Spark::DryRun::format_ai_dryrun_log(
                    $channel, $ai_summary,
                );
                $bot->{logger}->log(3, $ai_log) if defined $ai_log;

                unless (($ai_summary->{action} // '') eq 'ready') {
                    $completed = 1;
                    _spark_fail_portal_close(
                        $bot,
                        $channel,
                        $generation,
                        $ai_summary->{reason} // 'generation_failed',
                    );
                }
            },
        )
    };

    if ($@) {
        return _spark_fail_portal_close(
            $bot, $channel, $generation, 'submit_exception',
        );
    }
    if (!$started && !$completed) {
        return _spark_fail_portal_close(
            $bot, $channel, $generation, 'submit_rejected',
        );
    }

    my $line = Mediabot::Spark::Portal::format_portal_log($channel, {
        action => 'close_submit',
        reason => $trigger,
        generation => $generation,
        count => scalar(@$contributions),
        target => 3,
    });
    $bot->{logger}->log(3, $line) if defined $line;
    return $started ? 1 : 0;
}

sub _spark_fail_mosaic_close {
    my ($bot, $channel, $generation, $reason) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    $reason = 'mosaic_close_error'
        unless defined($reason) && !ref($reason)
            && $reason =~ /^[a-z_]{1,64}\z/;

    my $mosaic = eval { _spark_mosaic_runtime($bot) };
    my $mosaic_state = $mosaic ? eval { $mosaic->snapshot($channel) } : {};
    my $count = ref($mosaic_state) eq 'HASH'
        ? int($mosaic_state->{count} // 0)
        : 0;
    my $target = ref($mosaic_state) eq 'HASH'
        ? int($mosaic_state->{target} // 0)
        : 0;

    my $state = eval { $bot->{spark_state}->snapshot($channel) };
    if (ref($state) eq 'HASH'
        && $state->{event_active}
        && ($state->{event_kind} // '') eq 'mosaic'
        && int($state->{current_generation} // 0) == int($generation // 0)) {
        eval {
            $bot->{spark_state}->finish_event(
                channel => $channel,
                outcome => 'error',
            );
        };
    }

    eval { $mosaic->forget_channel($channel); } if $mosaic;
    my $line = Mediabot::Spark::Mosaic::format_mosaic_log($channel, {
        action => 'close_failed', reason => $reason,
        generation => int($generation // 0),
        count => $count, target => $target,
    });
    $bot->{logger}->log(3, $line) if defined $line;
    return 1;
}

sub _spark_handle_mosaic_completion {
    my ($bot, $channel, $generation, $candidate) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    return _spark_fail_mosaic_close(
        $bot, $channel, $generation, 'invalid_candidate',
    ) unless ref($candidate) eq 'HASH'
        && ($candidate->{kind} // '') eq 'mosaic'
        && ref($candidate->{generated}) eq 'HASH';

    my $sender = eval { _spark_sender($bot) };
    return _spark_fail_mosaic_close(
        $bot, $channel, $generation, 'sender_unavailable',
    ) unless $sender && _spark_sync_sender_arm($bot, $sender);

    my $mosaic = eval { _spark_mosaic_runtime($bot) };
    my $mosaic_state = $mosaic ? eval { $mosaic->snapshot($channel) } : {};
    my $count = ref($mosaic_state) eq 'HASH'
        ? int($mosaic_state->{count} // 0)
        : 0;
    my $target = ref($mosaic_state) eq 'HASH'
        ? int($mosaic_state->{target} // 0)
        : 0;

    my $send = eval {
        $sender->attempt_send(
            channel => $channel,
            kind => 'mosaic',
            generation => $generation,
            continuation => 1,
            generated => $candidate->{generated},
            state_cb => sub { _spark_delivery_state($bot, $channel) },
        )
    };
    $send = {
        action => 'no_send', reason => 'sender_exception',
        kind => 'mosaic', generation => $generation, continuation => 1,
    } unless ref($send) eq 'HASH';

    my $sender_log = Mediabot::Spark::Sender::format_sender_log(
        $channel, $send,
    );
    $bot->{logger}->log(3, $sender_log) if defined $sender_log;
    unless (($send->{action} // '') eq 'sent') {
        return _spark_fail_mosaic_close(
            $bot, $channel, $generation,
            $send->{reason} // 'send_failed',
        );
    }

    my $done = eval {
        $bot->{spark_state}->finish_event(
            channel => $channel,
            outcome => 'engaged',
        )
    };
    eval { $mosaic->forget_channel($channel); } if $mosaic;

    my $mosaic_log = Mediabot::Spark::Mosaic::format_mosaic_log($channel, {
        action => 'close_sent', reason => 'synthesis_delivered',
        generation => $generation, count => $count, target => $target,
    });
    $bot->{logger}->log(3, $mosaic_log) if defined $mosaic_log;

    if (ref($done) eq 'HASH') {
        $bot->{logger}->log(
            3,
            '[SPARK_EVENT] channel=' . $channel
                . ' outcome=engaged kind=mosaic'
                . ' interaction=word_mosaic'
                . ' contributions=' . $count
                . ' target=' . $target
                . ' close=sent'
                . ' miss_streak=' . int($done->{miss_streak} // 0)
                . ' cooldown_seconds=' . int($done->{cooldown_seconds} // 0)
        );
    }
    return ref($done) eq 'HASH' ? 1 : 0;
}

sub _spark_submit_mosaic_close {
    my ($bot, $channel, $generation, $trigger) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    $trigger = 'target_reached'
        unless defined($trigger) && !ref($trigger)
            && $trigger =~ /^(?:target_reached|deadline_fallback)\z/;

    my $mosaic = eval { _spark_mosaic_runtime($bot) };
    return _spark_fail_mosaic_close(
        $bot, $channel, $generation, 'collector_unavailable',
    ) unless $mosaic;

    my $mosaic_state = eval { $mosaic->snapshot($channel) };
    my $contributions = eval {
        $mosaic->contributions(
            channel => $channel,
            generation => $generation,
        )
    };
    return _spark_fail_mosaic_close(
        $bot, $channel, $generation, 'insufficient_contributions',
    ) unless ref($mosaic_state) eq 'HASH'
        && ($mosaic_state->{phase} // '') eq 'closing'
        && ref($contributions) eq 'ARRAY'
        && @$contributions >= int($mosaic_state->{minimum} // 2);

    my $state = eval { $bot->{spark_state}->snapshot($channel) };
    return _spark_fail_mosaic_close(
        $bot, $channel, $generation, 'stale_generation',
    ) unless ref($state) eq 'HASH'
        && $state->{event_active}
        && ($state->{event_kind} // '') eq 'mosaic'
        && int($state->{current_generation} // 0) == int($generation);

    my $dryrun = eval { _spark_ai_dryrun($bot) };
    return _spark_fail_mosaic_close(
        $bot, $channel, $generation, 'generator_unavailable',
    ) unless $dryrun;

    my $completed = 0;
    my $started = eval {
        $dryrun->submit_candidate(
            channel => $channel,
            kind => 'mosaic',
            language => Mediabot::Helpers::channel_lang($bot, $channel),
            context => [],
            contributions => $contributions,
            provider => 'auto',
            on_candidate => sub {
                my ($candidate) = @_;
                $completed = 1;
                _spark_handle_mosaic_completion(
                    $bot, $channel, $generation, $candidate,
                );
            },
            on_result => sub {
                my ($ai_summary) = @_;
                $ai_summary = {
                    action => 'no_content',
                    reason => 'invalid_generator_result',
                    kind => 'mosaic',
                } unless ref($ai_summary) eq 'HASH';
                my $ai_log = Mediabot::Spark::DryRun::format_ai_dryrun_log(
                    $channel, $ai_summary,
                );
                $bot->{logger}->log(3, $ai_log) if defined $ai_log;
                unless (($ai_summary->{action} // '') eq 'ready') {
                    $completed = 1;
                    _spark_fail_mosaic_close(
                        $bot,
                        $channel,
                        $generation,
                        $ai_summary->{reason} // 'generation_failed',
                    );
                }
            },
        )
    };

    if ($@) {
        return _spark_fail_mosaic_close(
            $bot, $channel, $generation, 'submit_exception',
        );
    }
    if (!$started && !$completed) {
        return _spark_fail_mosaic_close(
            $bot, $channel, $generation, 'submit_rejected',
        );
    }

    my $line = Mediabot::Spark::Mosaic::format_mosaic_log($channel, {
        action => 'close_submit', reason => $trigger,
        generation => $generation,
        count => scalar(@$contributions),
        target => int($mosaic_state->{target} // 0),
    });
    $bot->{logger}->log(3, $line) if defined $line;
    return $started ? 1 : 0;
}

sub _spark_tick_mosaic_lifecycle {
    my ($bot, $channel, %gates) = @_;
    return 0 unless $bot && $bot->{spark_mosaic};

    my $mosaic_state = eval { $bot->{spark_mosaic}->snapshot($channel) };
    my $event_state = eval { $bot->{spark_state}->snapshot($channel) };
    $mosaic_state = {} unless ref($mosaic_state) eq 'HASH';
    $event_state = {} unless ref($event_state) eq 'HASH';
    return 0 unless $mosaic_state->{active};

    my $generation = int($mosaic_state->{generation} // 0);
    my $event_matches = $event_state->{event_active}
        && ($event_state->{event_kind} // '') eq 'mosaic'
        && int($event_state->{current_generation} // 0) == $generation;
    unless ($event_matches) {
        eval { $bot->{spark_mosaic}->forget_channel($channel); };
        return 0;
    }

    unless ($gates{enabled}
        && $gates{ai_available}
        && $gates{runtime_active}
        && $gates{irc_connected}
        && $gates{channel_joined}
        && !$gates{game_active}
        && !$gates{wit_pending}) {
        eval {
            $bot->{spark_ai_dryrun}->invalidate_channel($channel)
                if $bot->{spark_ai_dryrun};
        };
        _spark_fail_mosaic_close(
            $bot, $channel, $generation, 'runtime_gate_changed',
        );
        return 1;
    }

    if (($mosaic_state->{phase} // '') eq 'closing') {
        if ($mosaic_state->{closing_timed_out}) {
            eval {
                $bot->{spark_ai_dryrun}->invalidate_channel($channel)
                    if $bot->{spark_ai_dryrun};
            };
            _spark_fail_mosaic_close(
                $bot, $channel, $generation, 'closing_timeout',
            );
        }
        return 1;
    }

    if (int($event_state->{event_remaining_seconds} // 0) == 0
        && int($mosaic_state->{count} // 0)
            >= int($mosaic_state->{minimum} // 2)) {
        my $closing = eval {
            $bot->{spark_mosaic}->mark_closing(
                channel => $channel,
                generation => $generation,
            )
        };
        if (ref($closing) eq 'HASH'
            && ($closing->{action} // '') eq 'close') {
            _spark_submit_mosaic_close(
                $bot, $channel, $generation, 'deadline_fallback',
            );
            return 1;
        }
    }
    return 0;
}

sub _spark_vdm_runtime {
    my ($bot) = @_;
    return undef unless $bot;

    my $runtime = $bot->{_vdm_runtime};
    unless ($runtime && eval { $runtime->can('request_spark') }) {
        my $loop = eval { $bot->getLoop } || $bot->{loop};
        $runtime = Mediabot::VDM::Runtime->new(bot => $bot, loop => $loop);
        $bot->{_vdm_runtime} = $runtime;
    }
    return $runtime;
}

sub _spark_handle_vdm_candidate {
    my ($bot, $channel, $duration_seconds, $item) = @_;
    return { action => 'no_send', reason => 'invalid_candidate', kind => 'vdm' }
        unless $bot && defined($channel) && $channel =~ /^#/ && ref($item) eq 'HASH';

    my $sender = eval { _spark_sender($bot) };
    return { action => 'no_send', reason => 'sender_unavailable', kind => 'vdm' }
        unless $sender;

    unless (_spark_sync_sender_arm($bot, $sender)) {
        return { action => 'no_send', reason => 'kill_switch', kind => 'vdm' };
    }

    my $pre = _spark_delivery_state($bot, $channel);
    my $vdm_enabled = eval {
        Mediabot::Helpers::chanset_enabled($bot, $channel, 'VDM', default => 0)
    } ? 1 : 0;

    my $blocked = !$pre->{enabled}        ? 'disabled'
                : !$vdm_enabled           ? 'vdm_disabled'
                : !$pre->{runtime_active} ? 'runtime_inactive'
                : !$pre->{irc_connected}  ? 'irc_disconnected'
                : !$pre->{channel_joined} ? 'not_joined'
                : $pre->{game_active}     ? 'game_active'
                : $pre->{wit_pending}     ? 'wit_pending'
                : undef;
    return { action => 'no_send', reason => $blocked, kind => 'vdm' }
        if defined $blocked;

    my $generation = eval {
        $bot->{spark_state}->begin_event(
            channel          => $channel,
            kind             => 'vdm',
            duration_seconds => $duration_seconds,
        )
    };
    return { action => 'no_send', reason => 'event_unavailable', kind => 'vdm' }
        unless $generation;

    my $generated = {
        action => 'ready',
        reason => 'vdm_source',
        kind   => 'vdm',
        content => {
            id    => $item->{id},
            story => $item->{story},
        },
    };

    my $send = eval {
        $sender->attempt_send(
            channel    => $channel,
            kind       => 'vdm',
            generation => $generation,
            generated  => $generated,
            state_cb   => sub {
                my $state = _spark_delivery_state($bot, $channel);
                $state->{enabled} = 0 unless eval {
                    Mediabot::Helpers::chanset_enabled($bot, $channel, 'VDM', default => 0)
                };
                return $state;
            },
        )
    };
    $send = {
        action => 'no_send', reason => 'sender_exception',
        kind => 'vdm', generation => $generation,
    } unless ref($send) eq 'HASH';

    if (($send->{action} // '') ne 'sent') {
        eval { $bot->{spark_state}->invalidate_event($channel); };
    }

    my $line = Mediabot::Spark::Sender::format_sender_log($channel, $send);
    $bot->{logger}->log(3, $line) if defined $line;
    _spark_finish_ambient_delivery($bot, $channel, 'vdm')
        if ($send->{action} // '') eq 'sent';
    return $send;
}

sub _spark_dtc_fetcher {
    my ($bot) = @_;
    return undef unless $bot;
    $bot->{_spark_dtc_fetcher} ||= Mediabot::DTC::AsyncFetcher->new(
        loop => (eval { $bot->getLoop } || $bot->{loop}),
    );
    return $bot->{_spark_dtc_fetcher};
}

sub _spark_handle_dtc_candidate {
    my ($bot, $channel, $duration_seconds, $quote) = @_;
    return { action => 'no_send', reason => 'invalid_candidate', kind => 'dtc' }
        unless $bot && defined($channel) && $channel =~ /^#/
            && ref($quote) eq 'HASH';

    my $sender = eval { _spark_sender($bot) };
    return { action => 'no_send', reason => 'sender_unavailable', kind => 'dtc' }
        unless $sender && _spark_sync_sender_arm($bot, $sender);

    my $pre = _spark_delivery_state($bot, $channel);
    my $dtc_enabled = eval {
        Mediabot::Helpers::chanset_enabled($bot, $channel, 'DansTonChat', default => 0)
    } ? 1 : 0;
    my $blocked = !$pre->{enabled}          ? 'disabled'
                : !$dtc_enabled             ? 'dtc_disabled'
                : !$pre->{runtime_active}   ? 'runtime_inactive'
                : !$pre->{irc_connected}    ? 'irc_disconnected'
                : !$pre->{channel_joined}   ? 'not_joined'
                : $pre->{flood_suppressed}  ? 'flood_suppressed'
                : $pre->{game_active}       ? 'game_active'
                : $pre->{wit_pending}       ? 'wit_pending'
                : undef;
    return { action => 'no_send', reason => $blocked, kind => 'dtc' }
        if defined $blocked;

    my $generation = eval {
        $bot->{spark_state}->begin_event(
            channel => $channel, kind => 'dtc',
            duration_seconds => $duration_seconds,
        )
    };
    return { action => 'no_send', reason => 'event_unavailable', kind => 'dtc' }
        unless $generation;

    my $send = eval {
        $sender->attempt_send(
            channel => $channel, kind => 'dtc', generation => $generation,
            generated => {
                action => 'ready', kind => 'dtc',
                content => { id => $quote->{id}, text => $quote->{text} },
            },
            state_cb => sub {
                my $state = _spark_delivery_state($bot, $channel);
                $state->{enabled} = 0 unless eval {
                    Mediabot::Helpers::chanset_enabled(
                        $bot, $channel, 'DansTonChat', default => 0,
                    )
                };
                return $state;
            },
        )
    };
    $send = { action => 'no_send', reason => 'sender_exception', kind => 'dtc' }
        unless ref($send) eq 'HASH';
    eval { $bot->{spark_state}->invalidate_event($channel) }
        unless ($send->{action} // '') eq 'sent';
    my $line = Mediabot::Spark::Sender::format_sender_log($channel, $send);
    $bot->{logger}->log(3, $line) if defined $line;
    _spark_finish_ambient_delivery($bot, $channel, 'dtc')
        if ($send->{action} // '') eq 'sent';
    return $send;
}

sub _spark_finish_human_event {
    my ($bot, $channel, $observation, $nick, $line, $bot_nick) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;
    return 0 unless ref($observation) eq 'HASH';
    return 0 unless ($observation->{reason} // '') eq 'human_context';

    my $before = eval { $bot->{spark_state}->snapshot($channel) };
    return 0 unless ref($before) eq 'HASH' && $before->{event_active};

    my $kind = $before->{event_kind} // 'unknown';
    my $choice;
    if ($kind eq 'mosaic') {
        return 0 unless int($before->{event_remaining_seconds} // 0) > 0;

        my $mosaic = eval { _spark_mosaic_runtime($bot) };
        return 0 unless $mosaic;
        my $collected = eval {
            $mosaic->collect(
                channel => $channel,
                generation => $before->{current_generation},
                nick => $nick,
                bot_nick => $bot_nick,
                message => $line,
            )
        };
        return 0 unless ref($collected) eq 'HASH';

        my $mosaic_log = Mediabot::Spark::Mosaic::format_mosaic_log(
            $channel, $collected,
        );
        $bot->{logger}->log(3, $mosaic_log) if defined $mosaic_log;

        # Ordinary conversation and malformed +word attempts never become
        # event participation. Only one explicit, valid +word is consumed.
        return 0 unless ($collected->{action} // '') eq 'collect';
        return 1 unless $collected->{ready};

        my $closing = eval {
            $mosaic->mark_closing(
                channel => $channel,
                generation => $before->{current_generation},
            )
        };
        return 0 unless ref($closing) eq 'HASH'
            && ($closing->{action} // '') eq 'close';
        return _spark_submit_mosaic_close(
            $bot,
            $channel,
            $before->{current_generation},
            'target_reached',
        );
    }

    if ($kind eq 'portal') {
        return 0 unless int($before->{event_remaining_seconds} // 0) > 0;

        my $portal = eval { _spark_portal_runtime($bot) };
        return 0 unless $portal;
        my $collected = eval {
            $portal->collect(
                channel => $channel,
                generation => $before->{current_generation},
                nick => $nick,
                bot_nick => $bot_nick,
                message => $line,
                command_char => $bot->{conf}->get('main.MAIN_PROG_CMD_CHAR'),
            )
        };
        return 0 unless ref($collected) eq 'HASH';

        my $portal_log = Mediabot::Spark::Portal::format_portal_log(
            $channel, $collected,
        );
        $bot->{logger}->log(3, $portal_log) if defined $portal_log;

        return 0 unless ($collected->{action} // '') eq 'collect';
        return 1 unless $collected->{ready};

        my $closing = eval {
            $portal->mark_closing(
                channel => $channel,
                generation => $before->{current_generation},
            )
        };
        return 0 unless ref($closing) eq 'HASH'
            && ($closing->{action} // '') eq 'close';
        return _spark_submit_portal_close(
            $bot,
            $channel,
            $before->{current_generation},
            'target_reached',
        );
    }

    if ($kind eq 'fork') {
        return 0 unless int($before->{event_remaining_seconds} // 0) > 0;
        $choice = Mediabot::Spark::Sender::parse_fork_choice($line);
        return 0 unless defined $choice;

        my $done = eval {
            $bot->{spark_state}->finish_event(channel => $channel, outcome => 'engaged')
        };
        return 0 unless ref($done) eq 'HASH';

        my $ack = Mediabot::Spark::Sender::render_fork_choice_ack($nick, $choice);
        my $ack_sent = 0;
        if (defined $ack) {
            $ack_sent = eval {
                Mediabot::Helpers::botPrivmsg($bot, $channel, $ack) ? 1 : 0
            } ? 1 : 0;
        }
        my $extra = ' interaction=choice choice=' . $choice
            . ' ack=' . ($ack_sent ? 'sent' : 'failed');

        $bot->{logger}->log(
            3,
            '[SPARK_EVENT] channel=' . $channel
                . ' outcome=engaged kind=' . $kind
                . $extra
                . ' miss_streak=' . int($done->{miss_streak} // 0)
                . ' cooldown_seconds=' . int($done->{cooldown_seconds} // 0)
        );
        return 1;
    }

    # Ambient families have already closed as delivered at transport time.
    # A later human line must never be reclassified as their participation.
    return 0;
}

sub _spark_observe_public_line {
    my ($bot, $bot_nick, $channel, $nick, $line, $from_bot, $reads) = @_;
    return 0 unless $bot && defined($channel) && $channel =~ /^#/;

    my $enabled = eval {
        Mediabot::Helpers::chanset_enabled($bot, $channel, 'Spark', default => 0, _reads => ($reads || {}))
    } ? 1 : 0;
    return 0 unless $enabled;

    my $runtime = _spark_runtime($bot);
    return 0 unless $runtime;

    # MB703-E: any new public human activity invalidates a pending Spark AI
    # dry-run generation. The provider may still finish asynchronously, but its
    # generation token will be stale and only a metadata-only revoked result can
    # be logged. No candidate survives a conversation that has resumed.
    my $portal_closing = 0;
    if ($bot->{spark_portal}) {
        my $portal_state = eval { $bot->{spark_portal}->snapshot($channel) };
        $portal_closing = 1
            if ref($portal_state) eq 'HASH'
                && ($portal_state->{phase} // '') eq 'closing';
    }
    my $mosaic_closing = 0;
    if ($bot->{spark_mosaic}) {
        my $mosaic_state = eval { $bot->{spark_mosaic}->snapshot($channel) };
        $mosaic_closing = 1
            if ref($mosaic_state) eq 'HASH'
                && ($mosaic_state->{phase} // '') eq 'closing';
    }
    if ($bot->{spark_ai_dryrun} && !$portal_closing && !$mosaic_closing) {
        eval { $bot->{spark_ai_dryrun}->invalidate_channel($channel); };
    }

    my $summary = eval {
        $runtime->observe_public_line(
            enabled      => 1,
            channel      => $channel,
            nick         => $nick,
            bot_nick     => $bot_nick,
            message      => $line,
            command_char => $bot->{conf}->get('main.MAIN_PROG_CMD_CHAR'),
            initial_trigger_enabled =>
                $bot->{conf}->get('main.MAIN_PROG_INITIAL_TRIGGER'),
            from_bot     => $from_bot ? 1 : 0,
        )
    };

    if ($@ || ref($summary) ne 'HASH') {
        my $error = $@ || 'invalid observer result';
        $error =~ s/[\r\n\x00]+/ /g;
        $error = substr($error, 0, 240);
        $bot->{logger}->log(1, 'Spark observer runtime error: ' . $error);
        return 0;
    }

    eval {
        _spark_finish_human_event(
            $bot, $channel, $summary, $nick, $line, $bot_nick,
        );
    };
    return 1;
}

sub _spark_tick_all {
    my ($bot) = @_;
    return 0 unless $bot && $bot->{spark_orchestrator};

    my $runtime = $bot->{spark_orchestrator};
    my $channels = eval { $runtime->channels() };
    return 0 unless ref($channels) eq 'ARRAY' && @$channels;

    my $ai_available = eval {
        scalar(Mediabot::AI::configured_providers($bot)) > 0 ? 1 : 0
    } ? 1 : 0;

    my $logged = 0;
    for my $channel (@$channels) {
        my $enabled = eval {
            Mediabot::Helpers::chanset_enabled($bot, $channel, 'Spark', default => 0)
        } ? 1 : 0;
        my $action_enabled = eval {
            Mediabot::Helpers::chanset_enabled(
                $bot, $channel, 'SparkAction', default => 0,
            )
        } ? 1 : 0;
        my $vdm_enabled = eval {
            Mediabot::Helpers::chanset_enabled($bot, $channel, 'VDM', default => 0)
        } ? 1 : 0;
        my $dtc_enabled = eval {
            Mediabot::Helpers::chanset_enabled($bot, $channel, 'DansTonChat', default => 0)
        } ? 1 : 0;

        my $irc_state = eval { $bot->{wit_runtime_state}->snapshot($channel) };
        $irc_state = {
            runtime_active => 0,
            irc_connected  => 0,
            channel_joined => 0,
        } unless ref($irc_state) eq 'HASH';

        my $wit_pending = 0;
        if ($bot->{wit_dryrun}
            && eval { $bot->{wit_dryrun}->can('channel_inflight') }) {
            $wit_pending = eval {
                $bot->{wit_dryrun}->channel_inflight($channel)
            } ? 1 : 0;
        }

        my $game_active = _spark_game_active($bot, $channel);

        my $skip_event_expiry = 0;
        if ($bot->{spark_portal}) {
            my $portal_state = eval { $bot->{spark_portal}->snapshot($channel) };
            my $event_state = eval { $bot->{spark_state}->snapshot($channel) };
            $portal_state = {} unless ref($portal_state) eq 'HASH';
            $event_state = {} unless ref($event_state) eq 'HASH';

            if ($portal_state->{active}) {
                my $portal_generation = int($portal_state->{generation} // 0);
                my $event_matches = $event_state->{event_active}
                    && ($event_state->{event_kind} // '') eq 'portal'
                    && int($event_state->{current_generation} // 0)
                        == $portal_generation;

                unless ($event_matches) {
                    eval { $bot->{spark_portal}->forget_channel($channel); };
                }
                elsif (!$enabled
                    || !$ai_available
                    || !$irc_state->{runtime_active}
                    || !$irc_state->{irc_connected}
                    || !$irc_state->{channel_joined}
                    || $game_active
                    || $wit_pending) {
                    eval {
                        $bot->{spark_ai_dryrun}->invalidate_channel($channel)
                            if $bot->{spark_ai_dryrun};
                    };
                    _spark_fail_portal_close(
                        $bot,
                        $channel,
                        $portal_generation,
                        'runtime_gate_changed',
                    );
                    $skip_event_expiry = 1;
                }
                elsif (($portal_state->{phase} // '') eq 'closing') {
                    if ($portal_state->{closing_timed_out}) {
                        eval {
                            $bot->{spark_ai_dryrun}->invalidate_channel($channel)
                                if $bot->{spark_ai_dryrun};
                        };
                        _spark_fail_portal_close(
                            $bot,
                            $channel,
                            $portal_generation,
                            'closing_timeout',
                        );
                    }
                    $skip_event_expiry = 1;
                }
                elsif (int($event_state->{event_remaining_seconds} // 0) == 0
                    && int($portal_state->{count} // 0)
                        >= int($portal_state->{minimum} // 2)) {
                    my $closing = eval {
                        $bot->{spark_portal}->mark_closing(
                            channel => $channel,
                            generation => $portal_generation,
                        )
                    };
                    if (ref($closing) eq 'HASH'
                        && ($closing->{action} // '') eq 'close') {
                        _spark_submit_portal_close(
                            $bot,
                            $channel,
                            $portal_generation,
                            'deadline_fallback',
                        );
                        $skip_event_expiry = 1;
                    }
                }
            }
        }

        if (!$skip_event_expiry && $bot->{spark_mosaic}) {
            $skip_event_expiry = _spark_tick_mosaic_lifecycle(
                $bot,
                $channel,
                enabled => $enabled,
                ai_available => $ai_available,
                runtime_active => $irc_state->{runtime_active},
                irc_connected => $irc_state->{irc_connected},
                channel_joined => $irc_state->{channel_joined},
                game_active => $game_active,
                wit_pending => $wit_pending,
            );
        }

        my $expired = $skip_event_expiry
            ? undef
            : eval { $bot->{spark_state}->expire_due_event($channel) };
        if (ref($expired) eq 'HASH') {
            eval { $bot->{spark_portal}->forget_channel($channel); }
                if $bot->{spark_portal};
            eval { $bot->{spark_mosaic}->forget_channel($channel); }
                if $bot->{spark_mosaic};
            $bot->{logger}->log(
                3,
                '[SPARK_EVENT] channel=' . $channel
                    . ' outcome=miss'
                    . ' miss_streak=' . int($expired->{miss_streak} // 0)
                    . ' cooldown_seconds=' . int($expired->{cooldown_seconds} // 0)
            );
        }

        # Late generation gate: channel opt-ins, process arms and live IRC
        # truth remain authoritative while a provider request is in flight.
        # Public activity invalidates even earlier in
        # _spark_observe_public_line().
        if ($bot->{spark_ai_dryrun}
            && eval { $bot->{spark_ai_dryrun}->channel_inflight($channel) }) {
            my $inflight_kind = eval {
                $bot->{spark_ai_dryrun}->capture_kind($channel)
            } // '';
            unless ($enabled
                && $ai_available
                && $irc_state->{runtime_active}
                && $irc_state->{irc_connected}
                && $irc_state->{channel_joined}
                && !$game_active
                && !$wit_pending
                && (!eval { spark_event_is_momentum($inflight_kind) }
                    || ($action_enabled && _spark_action_arm_enabled($bot)))) {
                eval { $bot->{spark_ai_dryrun}->invalidate_channel($channel); };
            }
        }

        # Service active event timers above, but do not start a spontaneous
        # event while a direct answer is pending in this room.
        next if $bot->{_meta_ai_runtime}
            && $bot->{_meta_ai_runtime}->channel_inflight($channel);

        # The momentum lane owns a small contextual ambient repertoire.
        # Evaluation remains metadata-only; provider work starts only behind
        # the dedicated process arm, and every mutable gate is checked again
        # immediately before the guarded sender reaches IRC transport.
        my $action_started = 0;
        if ($enabled && $action_enabled) {
            my $action_summary = eval {
                $runtime->evaluate_action_channel(
                    spark_enabled => 1,
                    action_enabled => 1,
                    channel        => $channel,
                    runtime_active => $irc_state->{runtime_active},
                    irc_connected  => $irc_state->{irc_connected},
                    channel_joined => $irc_state->{channel_joined},
                    game_active    => $game_active,
                    wit_pending    => $wit_pending,
                    ai_available   => $ai_available,
                )
            };

            if ($@ || ref($action_summary) ne 'HASH') {
                my $error = $@ || 'invalid action tick result';
                $error =~ s/[\r\n\x00]+/ /g;
                $error = substr($error, 0, 240);
                $bot->{logger}->log(
                    1,
                    "SparkAction tick runtime error channel=$channel: $error",
                );
            }
            else {
                my $action_line =
                    Mediabot::Spark::Orchestrator::format_action_candidate_log(
                        $channel, $action_summary,
                    );
                if (defined $action_line) {
                    $bot->{logger}->log(3, $action_line);
                    $logged++;
                }

                if (($action_summary->{action} // '') eq 'action_candidate'
                    && _spark_action_arm_enabled($bot)) {
                    my $context = eval { $runtime->context_lines($channel) };
                    $context = [] unless ref($context) eq 'ARRAY';
                    my $dryrun = eval { _spark_ai_dryrun($bot) };

                    if (!$dryrun) {
                        my $error = $@ || 'Spark action generator unavailable';
                        $error =~ s/[\r\n\x00]+/ /g;
                        $error = substr($error, 0, 240);
                        $bot->{logger}->log(
                            1,
                            "SparkAction submit runtime error channel=$channel: $error",
                        );
                    }
                    else {
                        my $started = eval {
                            $dryrun->submit_candidate(
                                channel  => $channel,
                                kind     => $action_summary->{kind},
                                language => Mediabot::Helpers::channel_lang(
                                    $bot, $channel,
                                ),
                                context  => $context,
                                provider => 'auto',
                                on_candidate => sub {
                                    my ($candidate) = @_;
                                    _spark_handle_candidate(
                                        $bot,
                                        $channel,
                                        $action_summary->{duration_seconds},
                                        $candidate,
                                    );
                                },
                                on_result => sub {
                                    my ($ai_summary) = @_;
                                    my $ai_log =
                                        Mediabot::Spark::DryRun::format_ai_dryrun_log(
                                            $channel, $ai_summary,
                                        );
                                    $bot->{logger}->log(3, $ai_log)
                                        if defined $ai_log;
                                },
                            );
                        };
                        if ($@) {
                            my $error = $@;
                            $error =~ s/[\r\n\x00]+/ /g;
                            $error = substr($error, 0, 240);
                            $bot->{logger}->log(
                                1,
                                "SparkAction submit runtime error channel=$channel: $error",
                            );
                        }
                        elsif ($started) {
                            $action_started = 1;
                            $logged++;
                        }
                    }
                }
            }
        }

        # One channel receives at most one Spark provider submission per tick.
        next if $action_started;

        my $summary = eval {
            $runtime->evaluate_channel(
                enabled        => $enabled,
                channel        => $channel,
                runtime_active => $irc_state->{runtime_active},
                irc_connected  => $irc_state->{irc_connected},
                channel_joined => $irc_state->{channel_joined},
                game_active    => $game_active,
                wit_pending    => $wit_pending,
                ai_available   => $ai_available,
                vdm_enabled    => $vdm_enabled,
                dtc_enabled    => $dtc_enabled,
            )
        };

        if ($@ || ref($summary) ne 'HASH') {
            my $error = $@ || 'invalid tick result';
            $error =~ s/[\r\n\x00]+/ /g;
            $error = substr($error, 0, 240);
            $bot->{logger}->log(1, "Spark tick runtime error channel=$channel: $error");
            next;
        }

        my $line = Mediabot::Spark::Orchestrator::format_dryrun_log(
            $channel, $summary
        );
        if (defined $line) {
            $bot->{logger}->log(3, $line);
            $logged++;
        }

        next unless ($summary->{action} // '') eq 'dryrun_candidate';

        if (($summary->{kind} // '') eq 'dtc') {
            next unless $dtc_enabled;
            my $sender = eval { _spark_sender($bot) };
            next unless $sender && _spark_sync_sender_arm($bot, $sender);
            my $fetcher = eval { _spark_dtc_fetcher($bot) };
            next unless $fetcher && !$fetcher->inflight;
            my $candidate_state = eval { $bot->{spark_state}->snapshot($channel) };
            next unless ref($candidate_state) eq 'HASH';
            my $last_human_at = $candidate_state->{last_human_at};
            my $started = eval {
                $fetcher->fetch(on_done => sub {
                    my ($result) = @_;
                    return unless ref($result) eq 'HASH' && $result->{ok};
                    my $id = $result->{id};
                    my $key = lc $channel;
                    return if defined($id) && !ref($id)
                        && "$id" =~ /\A\d+\z/
                        && defined($bot->{_spark_dtc_last_id}{$key})
                        && $bot->{_spark_dtc_last_id}{$key} eq "$id";
                    my $current = eval { $bot->{spark_state}->snapshot($channel) };
                    return unless ref($current) eq 'HASH'
                        && defined($last_human_at)
                        && defined($current->{last_human_at})
                        && $current->{last_human_at} == $last_human_at;
                    my $delivery = _spark_handle_dtc_candidate(
                        $bot, $channel, $summary->{duration_seconds}, $result,
                    );
                    $bot->{_spark_dtc_last_id}{$key} = "$id"
                        if ref($delivery) eq 'HASH'
                            && ($delivery->{action} // '') eq 'sent'
                            && defined($id) && !ref($id)
                            && "$id" =~ /\A\d+\z/;
                })
            };
            $bot->{logger}->log(3,
                '[SPARK_DTC] channel=' . $channel . ' action=fetch_started')
                if $started;
            $logged++ if $started;
            next;
        }

        if (($summary->{kind} // '') eq 'vdm') {
            my $vdm = eval { _spark_vdm_runtime($bot) };
            unless ($vdm) {
                my $error = $@ || 'VDM runtime unavailable';
                $error =~ s/[\r\n\x00]+/ /g;
                $error = substr($error, 0, 240);
                $bot->{logger}->log(1, "Spark VDM runtime error channel=$channel: $error");
                next;
            }

            my $candidate_state = eval { $bot->{spark_state}->snapshot($channel) };
            $candidate_state = {} unless ref($candidate_state) eq 'HASH';
            my $candidate_last_human_at = $candidate_state->{last_human_at};

            my $started = eval {
                $vdm->request_spark(
                    channel => $channel,
                    activity_current_cb => sub {
                        my $current = eval { $bot->{spark_state}->snapshot($channel) };
                        return 0 unless ref($current) eq 'HASH';
                        return 0 unless defined($candidate_last_human_at)
                            && defined($current->{last_human_at});
                        return $current->{last_human_at} == $candidate_last_human_at ? 1 : 0;
                    },
                    spark_enabled_cb => sub {
                        return eval {
                            Mediabot::Helpers::chanset_enabled($bot, $channel, 'Spark', default => 0)
                        } ? 1 : 0;
                    },
                    deliver_cb => sub {
                        my ($item) = @_;
                        return _spark_handle_vdm_candidate(
                            $bot,
                            $channel,
                            $summary->{duration_seconds},
                            $item,
                        );
                    },
                );
            };
            if ($@) {
                my $error = $@;
                $error =~ s/[\r\n\x00]+/ /g;
                $error = substr($error, 0, 240);
                $bot->{logger}->log(1, "Spark VDM submit runtime error channel=$channel: $error");
                next;
            }
            $logged++ if $started;
            next;
        }

        if (($summary->{kind} // '') eq 'mosaic') {
            next unless $ai_available;
            my $target = mosaic_target_for_regime(
                $summary->{audience_regime},
            );
            unless ($target) {
                $bot->{logger}->log(
                    3,
                    '[SPARK_MOSAIC] channel=' . $channel
                        . ' action=skip reason=unsupported_audience_regime',
                );
                next;
            }
            my $generated = mosaic_opening_generation(
                language => Mediabot::Helpers::channel_lang($bot, $channel),
                target => $target,
            );
            my $delivered = _spark_handle_candidate(
                $bot,
                $channel,
                $summary->{duration_seconds},
                {
                    kind => 'mosaic',
                    generated => $generated,
                    target => $target,
                },
            );
            $logged++ if $delivered;
            next;
        }

        next unless $ai_available;

        my $context = eval { $runtime->context_lines($channel) };
        $context = [] unless ref($context) eq 'ARRAY';

        my $dryrun = eval { _spark_ai_dryrun($bot) };
        unless ($dryrun) {
            my $error = $@ || 'Spark AI dry-run unavailable';
            $error =~ s/[\r\n\x00]+/ /g;
            $error = substr($error, 0, 240);
            $bot->{logger}->log(1, "Spark AI dry-run runtime error channel=$channel: $error");
            next;
        }

        my $started = eval {
            $dryrun->submit_candidate(
                channel  => $channel,
                kind     => $summary->{kind},
                language => Mediabot::Helpers::channel_lang($bot, $channel),
                context  => $context,
                provider => 'auto',
                on_candidate => sub {
                    my ($candidate) = @_;
                    _spark_handle_candidate(
                        $bot,
                        $channel,
                        $summary->{duration_seconds},
                        $candidate,
                    );
                },
                on_result => sub {
                    my ($ai_summary) = @_;
                    my $ai_log = Mediabot::Spark::DryRun::format_ai_dryrun_log(
                        $channel, $ai_summary
                    );
                    $bot->{logger}->log(3, $ai_log) if defined $ai_log;
                },
            );
        };

        if ($@) {
            my $error = $@;
            $error =~ s/[\r\n\x00]+/ /g;
            $error = substr($error, 0, 240);
            $bot->{logger}->log(1, "Spark AI submit runtime error channel=$channel: $error");
            next;
        }

        # A zero return is fail-closed: duplicate inflight or async unavailable.
        # The DryRun object owns any provider-result metadata callback.
        $logged++ if $started;
    }

    return $logged;
}

# +---------------------------------------------------------------------------+
# !          IRC FUNCTIONS                                                    !
# +---------------------------------------------------------------------------+
sub on_timer_tick;
sub on_login;
sub on_private;
sub on_motd;
sub on_message_INVITE;
sub on_message_KICK;
sub on_message_MODE;
sub on_message_NICK;
sub on_message_NOTICE;
sub on_message_QUIT;
sub on_message_PART;
sub on_message_PRIVMSG;
sub on_message_ctcp_DCC;
sub on_message_TOPIC;
sub on_message_LIST;
sub on_message_RPL_NAMEREPLY;
sub on_message_RPL_ENDOFNAMES;
sub on_message_WHO;
sub on_message_WHOIS;
sub on_message_WHOWAS;
sub on_message_JOIN;
sub on_message_001;
sub on_message_002;
sub on_message_003;
sub on_message_004;
sub on_message_005;
sub on_message_RPL_WHOISACCOUNT;
sub on_message_221;
sub on_message_RPL_CHANNELMODEIS;
sub on_message_251;
sub on_message_252;
sub on_message_253;
sub on_message_254;
sub on_message_255;
sub on_message_265;
sub on_message_266;
sub on_message_RPL_WHOISUSER;
sub on_message_PING;
sub on_message_PONG;
sub on_message_ERROR;
sub on_message_KILL;
sub on_message_SERVER;
sub on_message_RPL_TOPIC;
sub on_message_RPL_TOPICWHOTIME;
sub on_message_RPL_LIST;
sub on_message_RPL_LISTEND;
sub on_message_RPL_WHOREPLY;
sub on_message_RPL_ENDOFWHO;
sub on_message_RPL_WHOISCHANNELS;
sub on_message_RPL_WHOISSERVER;
sub on_message_RPL_WHOISIDLE;
sub on_message_ERR_NICKNAMEINUSE;
sub on_message_ERR_NOSUCHNICK;
sub on_message_ERR_NEEDMOREPARAMS;
sub on_message_RPL_INVITING;         # 341
sub on_message_RPL_INVITELIST;       # 346
sub on_message_RPL_ENDOFINVITELIST;  # 347

# +---------------------------------------------------------------------------+
# !          MAIN                                                             !
# +---------------------------------------------------------------------------+
my $sFullParams = join(" ",@ARGV);
my $sServer;

# Set UTF-8 output for STDOUT and STDERR
set_utf8_output();

# Check command line parameters
my $result = GetOptions (
"conf=s" => \$CONFIG_FILE,
"daemon" => \$MAIN_PROG_DAEMON,
"check" => \$MAIN_PROG_CHECK_CONFIG,
"server=s" => \$sServer,
);

unless ($result) {
    usage("Invalid command-line parameters");
}

# Check if config file is defined
unless (defined($CONFIG_FILE)) {
    usage("You must specify a config file");
}

# Create Mediabot instance
my $mediabot = Mediabot->new({
    config_file => $CONFIG_FILE,
    server      => $sServer,   # explicit requested server override, if any
});

# Load configuration before anything else
unless ($mediabot->readConfigFile()) {
    print "[FATAL] Could not load configuration, aborting.\n";
    exit 1;
}

# Now that we have the config, we can initialize the logger
$mediabot->init_log();

# Logger initialization
$mediabot->{logger} = Mediabot::Log->new(
    debug_level => $mediabot->{conf}->get('main.MAIN_PROG_DEBUG'),
    logfile     => $mediabot->{conf}->get('main.MAIN_LOG_FILE'),
);

# Trap signals
init_signals($mediabot->{logger});

# mb449-B1: contrôle d'intégrité de l'installation au démarrage.
# Cause réelle (crash instance Undernet, 04/07/2026) : un déploiement partiel
# laisse un mediabot.pl plus récent que les modules Mediabot/*.pm — l'appel
# d'une méthode ajoutée depuis (ex. hailo_record_activity, mb370) explose en
# "Can't locate object method" au premier message concerné, tue la boucle
# IO::Async et donc tout le bot, parfois des heures après le start.
# `perl -c` ne détecte PAS ce désync (résolution de méthode = runtime).
# Ici : on inventorie toutes les méthodes que CE fichier appelle sur
# $mediabot (auto-dérivé du source, aucune liste à maintenir) et on vérifie
# qu'elles se résolvent. Sinon on échoue IMMÉDIATEMENT avec un message
# actionnable, au lieu de mourir en plein trafic.
{
    my %called_methods;
    my $self_source = __FILE__;
    my $fh_self;
    unless (open $fh_self, '<', $self_source) {
        $mediabot->{logger}->log(0,
            "FATAL: startup integrity check could not read $self_source: $!");
        exit 1;
    }
    while (my $line = <$fh_self>) {
        next if $line =~ /^\s*#/;
        $called_methods{$1} = 1
            while $line =~ /\$mediabot->([a-zA-Z_][A-Za-z0-9_]*)\(/g;
    }
    close $fh_self;
    unless (keys %called_methods) {
        $mediabot->{logger}->log(0,
            "FATAL: startup integrity check found no Mediabot method calls in $self_source");
        exit 1;
    }
    # mb456-B2: fail closed. The mb449 guard must never report success after
    # an unreadable/empty scan, otherwise a deployment mismatch can slip
    # through behind a misleading "0 methods resolved OK" line.
    my @missing = grep { !Mediabot->can($_) } sort keys %called_methods;
    if (@missing) {
        $mediabot->{logger}->log(0,
            "FATAL: installation mismatch — mediabot.pl calls method(s) not provided by the installed Mediabot modules: "
            . join(', ', @missing));
        $mediabot->{logger}->log(0,
            "Your Mediabot/*.pm tree is older (or newer) than mediabot.pl. Redeploy the FULL tree, then restart.");
        exit 1;
    }
    $mediabot->{logger}->log(3,
        "Startup integrity check: " . scalar(keys %called_methods) . " cross-module method(s) resolved OK");
}


# mb172-B1: optional trusted Perl plugin autoload. This is disabled unless
# plugins.AUTOLOAD (or compatible flat key) is explicitly truthy in config.
my $plugin_load_report = $mediabot->load_configured_plugins_if_enabled();
$mediabot->log_plugin_load_report($plugin_load_report);

# Check config
if ( $MAIN_PROG_CHECK_CONFIG != 0 ) {
    $mediabot->dumpConfig();
    $mediabot->clean_and_exit(0);
}

# MB390-B1: PID ownership is acquired atomically after daemonisation (or
# immediately in foreground mode).  The process keeps the advisory lock until
# clean shutdown, closing the duplicate-start race in the old read/kill/write
# sequence.

# MB389: startup must be deterministic and independent of DNS/GitHub.
# Remote release checks are performed only by the explicit `version` command.
$MAIN_PROG_VERSION = $mediabot->getLocalVersion();
$mediabot->{boot_version} = $MAIN_PROG_VERSION;
$MAIN_GIT_VERSION  = 'Undefined';



log_info("mediabot_v3 Copyright (C) 2019-2026 teuk");
log_info("Mediabot v$MAIN_PROG_VERSION starting with config file $CONFIG_FILE");

# Daemon mode actions
if ($MAIN_PROG_DAEMON) {
    $mediabot->{logger}->log(0, "Starting in daemon mode...");
    $mediabot->{logger}->log(1, "Logfile: " . $mediabot->getLogFile());

    umask 0;

    # Redirect STDIN, STDOUT, STDERR to /dev/null
    open STDIN,  '<', '/dev/null' or do {
        $mediabot->{logger}->log(0, "Can't open /dev/null for STDIN: $!");
        $mediabot->clean_and_exit(1);
    };

    open STDOUT, '>', '/dev/null' or do {
        $mediabot->{logger}->log(0, "Can't open /dev/null for STDOUT: $!");
        $mediabot->clean_and_exit(1);
    };

    open STDERR, '>', '/dev/null' or do {
        $mediabot->{logger}->log(0, "Can't open /dev/null for STDERR: $!");
        $mediabot->clean_and_exit(1);
    };

    defined(my $pid = fork) or do {
        $mediabot->{logger}->log(0, "Can't fork process: $!");
        $mediabot->clean_and_exit(1);
    };

    if ($pid) {
        # Parent process exits quietly
        exit(0);
    }

    unless (setsid) {
        $mediabot->{logger}->log(0, "Can't start a new session with setsid: $!");
        $mediabot->clean_and_exit(1);
    }

    $mediabot->{logger}->log(1, "Daemon process started successfully.");
}

# Acquire the final process PID after fork/setsid in daemon mode and
# immediately in foreground/systemd mode.
unless ($mediabot->acquirePidFile()) {
    $mediabot->{logger}->log(0, "Failed to acquire PID file, aborting.");
    $mediabot->clean_and_exit(1);
}
$mediabot->{logger}->log(1, "PID file locked at " . $mediabot->getPidFile());

my $sStartedMode = ( $MAIN_PROG_DAEMON ? "background" : "foreground");
my $MAIN_PROG_DEBUG = $mediabot->getDebugLevel();
$mediabot->{logger}->log(0,"Mediabot v$MAIN_PROG_VERSION started in $sStartedMode with debug level $MAIN_PROG_DEBUG");

# mb404-R1: ORDRE D'INITIALISATION REQUIS (ne pas réordonner sans réflexion) :
#   1. DB           — tout le reste lit/écrit la base ;
#   2. ChannelBan   — a besoin de dbh ;
#   3. dbCheckTables— échoue vite si le schéma est absent, AVANT tout usage ;
#   4. init_auth    — l'auth lit USER ; dbLogoutUsers suppose l'auth prête ;
#   5. dbLogoutUsers— purge les sessions d'un run précédent avant tout login ;
#   6. populateChannels — construit le cache canaux utilisé par pickServer,
#      les timers de nicklist et les gauges initiales ;
#   7. loop, PUIS Metrics (Metrics->new exige le loop pour son serveur HTTP) ;
#   8. Partyline / Scheduler — s'appuient sur bot+loop+metrics ;
#   9. _build_irc / _do_login en dernier : les handlers IRC supposent tout le
#      reste en place ($SIG{TERM/INT/HUP} sont posés dans _do_login).
# Les gauges Prometheus initiales sont posées en un seul endroit, après
# start_http_server() (cf. mb403).

# Initialize Database instance
$mediabot->{db} = Mediabot::DB->new($mediabot->{conf}, $mediabot->{logger});
$mediabot->{db}->bind_legacy_bot($mediabot);

# mb403-R1: le bloc "set mediabot_db_connected" qui suivait était MORT :
# $mediabot->{metrics} n'existe pas encore ici (l'objet Metrics est créé plus
# bas, après le loop). Les gauges initiales sont réellement posées dans le
# bloc unique qui suit start_http_server(). Supprimé pour ne plus laisser
# croire qu'elles sont disponibles dès la connexion DB.

# Initialize persistent channel ban helper
$mediabot->{channel_ban} = Mediabot::ChannelBan->new(
    bot    => $mediabot,
    dbh    => $mediabot->{dbh},
    logger => $mediabot->{logger},
);
$mediabot->{logger}->log(4, "ChannelBan helper initialized");

# +Fullop reuses the persistent ChannelBan store for its ten-minute sanctions
# and learns the live IRCd mode grammar from numeric 005.
$mediabot->{fullop} = Mediabot::Fullop->new(
    bot         => $mediabot,
    channel_ban => $mediabot->{channel_ban},
);
$mediabot->{logger}->log(4, "Fullop helper initialized (disabled unless +Fullop)");

# Check USER table and fail if not present
$mediabot->dbCheckTables();

# Init authentication object
$mediabot->init_auth();

# Log out all user at start
$mediabot->dbLogoutUsers();

# Populate channels from database
$mediabot->populateChannels();

# mb403-R1: idem — le set 'mediabot_channels_managed' qui suivait était mort
# (metrics pas encore créé) ; la gauge est posée après start_http_server().

# Pick IRC Server
$mediabot->pickServer();

# Initialize last_responder_ts
$mediabot->setLastReponderTs(0);

# Initialize hailo
$mediabot->init_hailo();

# Initialize IO::Async loop
my $loop = IO::Async::Loop->new;
$mediabot->setLoop($loop);
require Mediabot::IRC::OutputRules;
$mediabot->{_output_rules_pid} = $$;
$mediabot->setup_channel_nicklist_timers();

# Initialize Metrics
$mediabot->{metrics} = Mediabot::Metrics->new(
    enabled => $mediabot->{conf}->get('metrics.METRICS_ENABLED') || 0,
    bind    => $mediabot->{conf}->get('metrics.METRICS_BIND')    || '127.0.0.1',
    port    => $mediabot->{conf}->get('metrics.METRICS_PORT')    || 9108,
    loop    => $loop,
    logger  => $mediabot->{logger},
);
Mediabot::AsyncWorker->set_metrics($mediabot->{metrics}) if $mediabot->{metrics}->enabled;
# mb550-B1: give the DB layer its Prometheus projection (best-effort).
$mediabot->{db}->set_metrics($mediabot->{metrics})
    if $mediabot->{db} && $mediabot->{db}->can('set_metrics');
$mediabot->{metrics}->set_build_info(
    version => $MAIN_PROG_VERSION || 'unknown',
    network => $mediabot->{conf}->get('connection.CONN_SERVER_NETWORK') || 'unknown',
    nick    => $mediabot->{conf}->get('connection.CONN_NICK') || 'unknown',
);

# mb362-B1: Auth is created before the IO::Async loop and Metrics object. Attach
# Metrics now and synchronise mediabot_auth_sessions_total instead of leaving
# the otherwise implemented Auth gauge permanently disconnected.
if ($mediabot->{auth} && $mediabot->{auth}->can('set_metrics')) {
    $mediabot->{auth}->set_metrics($mediabot->{metrics});
}

# mb115 / mb646: Initialize Achievements system.
# The database is now the durable source of truth when the mb646 migration is
# installed. ACHIEVEMENTS_PATH is retained only for one-time legacy JSON import
# and a compatibility fallback on databases not migrated yet.
$mediabot->{achievements} = Mediabot::Achievements->new(
    path   => $mediabot->{conf}->get('main.ACHIEVEMENTS_PATH') || 'var/achievements.json',
    logger => $mediabot->{logger},
    bot    => $mediabot,
);
$mediabot->{logger}->log(0, "Achievements: system initialized");

if ($mediabot->{metrics}) {
    $mediabot->{metrics}->set_radio_status_provider(sub {
        my $conf = $mediabot->{conf};

        my $base_url      = $conf->get('radio.RADIO_ICECAST_STATUS_BASE_URL') || 'http://127.0.0.1:8000';
        my $public_base   = $conf->get('radio.RADIO_ICECAST_PUBLIC_BASE_URL') || $base_url;
        my $primary_mount = $conf->get('radio.RADIO_ICECAST_PRIMARY_MOUNT')    || '/radio.mp3';
        my $timeout       = $conf->get('radio.RADIO_ICECAST_TIMEOUT');

        $timeout = 5 unless defined $timeout && $timeout =~ /^\d+$/ && $timeout > 0;

        my $radio = Mediabot::Radio::Icecast->new(
            base_url => $base_url,
            timeout  => $timeout,
            logger   => $mediabot->{logger},
        );

        return $radio->get_summary(
            primary_mount => $primary_mount,
            public_base   => $public_base,
        );
    });
}

$mediabot->{metrics}->start_http_server();

if ($mediabot->{metrics}) {
    $mediabot->{metrics}->set('mediabot_db_connected', $mediabot->{dbh} ? 1 : 0);
    $mediabot->{metrics}->set('mediabot_channels_managed', scalar(keys %{ $mediabot->{channels} || {} }));
    $mediabot->{metrics}->set('mediabot_users_known', scalar(keys %{ $mediabot->{users} || {} })) if ref $mediabot->{users} eq 'HASH';
    $mediabot->{metrics}->set('mediabot_timers_current',
        scalar(keys %{ $mediabot->{channel_nicklist_timers} || {} }));
}

# Initialize Partyline
my $partyline = Mediabot::Partyline->new(
    bot  => $mediabot,
    loop => $loop,
    port => $mediabot->{conf}->get("main.PARTYLINE_PORT"),
);
$mediabot->{partyline} = $partyline;
my $partyline_port = $mediabot->{partyline}->get_port;
$mediabot->{logger}->log(4, "Partyline port is: $partyline_port");

# ── Centralised scheduler ────────────────────────────────────────────────────

# mb353-B1: calculs calendaires pour les rapports daily/weekly.
#
# Contrairement à mb351, on ne renvoie plus un simple délai fondé sur 86400s.
# On renvoie l'epoch du PROCHAIN créneau local. Le Scheduler rappelle le helper
# après chaque exécution et réarme un one-shot : les changements DST sont donc
# absorbés au prochain tick au lieu de laisser une dérive jusqu'au redémarrage.
sub _local_epoch_for_day_offset {
    my ($now, $days_ahead, $hour, $min) = @_;

    # mb355-B1: advance the CALENDAR date, not the epoch by N * 86400.
    # A fall-back day can last 25 hours: adding 86400 seconds from Sunday
    # 00:30 may still land on Sunday 23:30, which made the weekly helper use
    # the wrong date (and in one case skip the coming Monday entirely).
    # POSIX::mktime normalises an out-of-range tm_mday while respecting the
    # local timezone and DST rules.
    my @base = localtime($now);
    my $epoch = mktime(
        0,
        $min,
        $hour,
        $base[3] + $days_ahead,
        $base[4],
        $base[5],
        0,
        0,
        -1,
    );

    die "cannot calculate local calendar epoch\n"
        unless defined($epoch) && $epoch >= 0;

    return int($epoch);
}

sub _next_daily_epoch {
    my ($now, $hour, $min) = @_;
    $now  = time() unless defined $now;
    $hour = 0      unless defined $hour;
    $min  = 0      unless defined $min;

    for my $days_ahead (0 .. 2) {
        my $epoch = eval {
            _local_epoch_for_day_offset($now, $days_ahead, $hour, $min)
        };
        return $epoch if defined($epoch) && $epoch > $now;
    }

    die "cannot calculate next daily report epoch\n";
}

sub _next_weekly_epoch {
    my ($now, $target_wday, $hour, $min) = @_;
    $now         = time() unless defined $now;
    $target_wday = 1      unless defined $target_wday;
    $hour        = 0      unless defined $hour;
    $min         = 0      unless defined $min;

    my @lt = localtime($now);
    my $days_ahead = ($target_wday - $lt[6]) % 7;

    for my $extra_week (0 .. 1) {
        my $offset = $days_ahead + ($extra_week * 7);
        my $epoch = eval {
            _local_epoch_for_day_offset($now, $offset, $hour, $min)
        };
        return $epoch if defined($epoch) && $epoch > $now;
    }

    die "cannot calculate next weekly report epoch\n";
}

# mb354-B1: report wall-clock slots are configurable. Values are read once at
# startup, validated by Mediabot::Conf and logged with the effective process
# timezone. Existing installations keep the historical defaults.
my $report_daily_hour = eval {
    $mediabot->{conf}->get_int('main.REPORT_DAILY_HOUR',
        default => 0, min => 0, max => 23)
} // 0;
my $report_daily_minute = eval {
    $mediabot->{conf}->get_int('main.REPORT_DAILY_MINUTE',
        default => 0, min => 0, max => 59)
} // 0;
my $report_weekly_wday = eval {
    $mediabot->{conf}->get_int('main.REPORT_WEEKLY_WDAY',
        default => 1, min => 0, max => 6)
} // 1;
my $report_weekly_hour = eval {
    $mediabot->{conf}->get_int('main.REPORT_WEEKLY_HOUR',
        default => 0, min => 0, max => 23)
} // 0;
my $report_weekly_minute = eval {
    $mediabot->{conf}->get_int('main.REPORT_WEEKLY_MINUTE',
        default => 0, min => 0, max => 59)
} // 0;
# MB2294: compare the service clock with UTC using a single instant.
sub _report_clock {
    my ($epoch) = @_;
    my @local = localtime($epoch);
    return strftime('%Z %z', @local)
        . strftime(' local=%Y-%m-%dT%H:%M:%S', @local)
        . strftime(' utc=%Y-%m-%dT%H:%M:%SZ', gmtime($epoch));
}
my $report_timezone = _report_clock(time());
$mediabot->{logger}->log(2, sprintf(
    'Report schedule: daily=%02d:%02d weekly=wday%d %02d:%02d timezone=%s',
    $report_daily_hour, $report_daily_minute,
    $report_weekly_wday, $report_weekly_hour, $report_weekly_minute,
    $report_timezone,
));

my $scheduler = Mediabot::Scheduler->new(
    loop   => $loop,
    logger => $mediabot->{logger},
);
$mediabot->{scheduler} = $scheduler;
Mediabot::Diagnostics::Publisher->install($mediabot,$scheduler);
# mb556-B1 / mb557-B1: Metrics already exists at this point. Attach it now,
# after Scheduler construction, so task histograms are actually populated.
$scheduler->set_metrics($mediabot->{metrics})
    if $mediabot->{metrics} && $scheduler->can('set_metrics');

# MB766: replay the validated, core-owned API v3 operator state only after the
# event loop, metrics and scheduler boundaries exist. This stage remains after
# historical v1/v2 autoload, performs no network lookup, and isolates a rejected
# package instead of aborting bot startup.
my $v3_restore_report = $mediabot->restore_v3_plugins_from_state();
$mediabot->log_v3_restore_report($v3_restore_report);

# Register and keep the main timer handle for setMainTimerTick compatibility
my $timer = IO::Async::Timer::Periodic->new(interval => 5, on_tick => \&on_timer_tick);
$mediabot->setMainTimerTick($timer);
$loop->add($timer);
$timer->start;

$scheduler->add(
    name      => 'channel_cache_refresh',
    interval  => 60,
    cb        => sub {
        $mediabot->refresh_channel_hashes;
        Mediabot::IRC::OutputRules::warm($mediabot, keys %{$mediabot->{channels} // {}}) if $mediabot->{_output_rules_pid};
    },
    autostart => 1,
);

# mb693: lightweight discovery only. Every network/parse/DB-heavy poll runs
# in a bounded isolated AsyncWorker owned by RSS::Runtime. _start_time keeps
# this task inert until the IRC login has fully completed.
my $rss_runtime = Mediabot::RSS::Runtime->new(
    bot            => $mediabot,
    loop           => $loop,
    max_workers    => 4,
    dispatch_limit => 20,
    worker_timeout => 60,
    output_delay   => 2,
);
$mediabot->{rss_runtime} = $rss_runtime;

# MB813: persistent, per-channel quote attempts. Selection runs in isolated
# workers; only the parent may send, after current JOIN/chanset revalidation.
my $randomquote_runtime = Mediabot::RandomQuote::Runtime->new(bot=>$mediabot, loop=>$loop);
$mediabot->{randomquote_runtime} = $randomquote_runtime;
$scheduler->add(
    name => 'randomquote_dispatch', interval => 30, first_interval => 30,
    cb => sub { $randomquote_runtime->tick }, autostart => 1,
);

$scheduler->add(
    name           => 'rss_poll_dispatch',
    interval       => 15,
    first_interval => 20,
    cb             => sub { $rss_runtime->tick },
    autostart      => 1,
);

$scheduler->add(
    name      => 'achievements_check',
    interval  => 1,
    cb        => sub {
        # mb559-B1: start at most one isolated worker and return immediately.
        # The worker owns a fresh DB connection; no CHANNEL_LOG aggregation
        # runs in the IO::Async event-loop process.
        $mediabot->{achievements}->start_next_check_async
            if $mediabot->{achievements}
            && $mediabot->{achievements}->can('start_next_check_async');
    },
    autostart => 1,
);

$scheduler->add(
    name      => 'channel_log_archive',
    interval  => 86400,
    cb        => sub {
        # mb569-B1 + mb571-B1: age-based catch-up, but always in an isolated
        # child so a large archive pass cannot block the IRC event loop.
        $mediabot->start_channel_log_archive_async()
            if $mediabot->can('start_channel_log_archive_async');
    },
    autostart => 1,
);

$scheduler->add(
    name      => 'channel_log_purge',
    interval  => 86400,
    cb        => Mediabot::Retention::callback($mediabot, 'channel_log_purge', sub {
        my ($bot, $notify) = @_;
        $bot->purge_channel_log($notify);
    }),
    autostart => 1,
);


$scheduler->add(
    name      => 'health_check',
    interval  => 21600,  # W6: every 6 hours
    cb        => sub {
        my $uptime = time() - (($mediabot->{metrics} ? $mediabot->{metrics}->{started} : undef) // time());  # mb384-B1: pas d'autoviv
        my $d = int($uptime/86400); my $h = int(($uptime%86400)/3600);
        my $m = int(($uptime%3600)/60);
        my $uptime_str = "${d}d ${h}h ${m}m";
        my $hist_count = scalar keys %{ $mediabot->{_claude_history} // {} };
        my $cd_count   = scalar keys %{ $mediabot->{_karma_cooldown}  // {} };
        # Report the last owner state without a second network round trip.
        my $db_ok = eval { $mediabot->{db}->dbh } ? 1 : 0;
        # FF10: update uptime gauge outside the log string construction.
        eval {
            my $up = time() - ($mediabot->{_start_time} // time());
            $mediabot->{metrics}->set('mediabot_uptime_seconds', $up)
                if $mediabot->{metrics} && $mediabot->{metrics}->can('set');
        };

        $mediabot->{logger}->log(3,
            "[health_check] uptime=$uptime_str last_db=" . ($db_ok ? 'ok' : 'FAIL')
            . " claude_sessions=$hist_count karma_cooldowns=$cd_count"
        ) if $mediabot->{logger};
    },
    autostart => 1,
);

$scheduler->add(
    name      => 'karma_log_purge',
    interval  => 86400,  # V6: daily purge of KARMA_LOG older than 90 days
    cb        => Mediabot::Retention::callback($mediabot, 'karma_log_purge', sub {
        my ($mediabot) = @_;
        my $dbh = Mediabot::Helpers::current_dbh($mediabot);
        return unless $dbh;
        eval {
            my $sth = $dbh->prepare(
                'DELETE FROM KARMA_LOG WHERE ts < NOW() - INTERVAL 90 DAY');
            return unless $sth;
            my $ok = $sth->execute;
            $sth->finish;
            return unless $ok;
            $mediabot->{logger}->log(3, 'karma_log_purge: old KARMA_LOG entries removed')
                if $mediabot->{logger};
        };  # graceful: table may not exist
    }),
    autostart => 1,
);

# mb496: daily "on this day" digest — calendar task that fires once a day at a
# configurable local hour (main.ONTHISDAY_DIGEST_HOUR, default 12h; set <0 to
# disable). Posts only to channels that opted in via the OnThisDayDigest
# chanset, and stays silent where there is no history for the day.
{
    my $otd_hour = int(eval { $mediabot->{conf}->get('main.ONTHISDAY_DIGEST_HOUR') } // 12);
    if ($otd_hour >= 0 && $otd_hour <= 23) {
        my $next_daily_at = sub {
            my ($now) = @_;
            my @lt = localtime($now);
            # today at HH:00:00 local
            my $today = $now - ($lt[2]*3600 + $lt[1]*60 + $lt[0]) + $otd_hour*3600;
            return $today > $now ? $today : $today + 86400;   # next occurrence
        };
        $scheduler->add(
            name        => 'onthisday_digest',
            interval    => 86400,
            next_run_cb => $next_daily_at,
            cb          => sub { eval { $mediabot->post_onthisday_digest }; },
            autostart   => 1,
        );
    }
    else {
        $mediabot->{logger}->log(3, "onthisday_digest disabled (ONTHISDAY_DIGEST_HOUR=$otd_hour)")
            if $mediabot->{logger};
    }
}

$scheduler->add(
    name      => 'claude_history_purge',
    interval  => 3600,  # N3: every hour, purge Claude history/persona for offline nicks
    cb        => sub {
        my %online_nicks;
        for my $chan (keys %{ $mediabot->{channels} // {} }) {
            my @nicks = eval { $mediabot->gethChannelsNicksOnChan($chan) } // ();
            $online_nicks{lc($_)} = 1 for @nicks;
        }
        my $purged_h = 0;
        for my $key (keys %{ $mediabot->{_claude_history} // {} }) {
            my ($nick_k) = split /\x00/, $key, 2;
            unless ($online_nicks{lc($nick_k)}) {
                delete $mediabot->{_claude_history}{$key};
                $purged_h++;
            }
        }
        my $purged_p = 0;
        for my $key (keys %{ $mediabot->{_claude_persona} // {} }) {
            my ($nick_k) = split /\x00/, $key, 2;
            unless ($online_nicks{lc($nick_k)}) {
                delete $mediabot->{_claude_persona}{$key};
                $purged_p++;
            }
        }
        # IMP12: also purge _ai_last_active and stale URL display cache
        for my $key (keys %{ $mediabot->{_ai_last_active} // {} }) {
            my ($nick_k) = split /\x00/, $key, 2;
            delete $mediabot->{_ai_last_active}{$key}
                unless $online_nicks{lc($nick_k)};
        }
        { my $c = $mediabot->{_url_display_cache} // {};
          my $ct = time();
          delete @{$c}{grep { ($c->{$_}//0) < $ct - 600 } keys %$c}; }
        $mediabot->{logger}->log(3, "claude_history_purge: $purged_h history, $purged_p persona orphan(s) removed")
            if $purged_h + $purged_p > 0;
    },
    autostart => 1,
);

$scheduler->add(
    name      => 'weekly_channel_report',
    interval  => 604800,  # U7: every 7 days
    next_run_cb => sub {
        _next_weekly_epoch(
            $_[0], $report_weekly_wday,
            $report_weekly_hour, $report_weekly_minute,
        )
    },  # mb353-B1 / mb354-B1
    cb        => Mediabot::ChannelReport::callback($mediabot, 'weekly', sub {
        my ($mediabot, $publish) = @_;
        my $logger = $mediabot->{logger};
        for my $chan (sort keys %{ $mediabot->{channels} // {} }) {
            my $dbh = Mediabot::Helpers::current_dbh($mediabot);
            next unless $dbh;
            # mb473: per-channel opt-out via +ChannelReport (default on for
            # backward compat). `chanset #chan -ChannelReport` silences reports.
            next unless eval {
                Mediabot::Helpers::chanset_enabled($mediabot, $chan, 'ChannelReport', default => 1)
            } // 1;
            my (@top_msg, @top_karma);
            # mb357-B1: chaque section dans son propre eval -> un échec "speakers"
            # ne prive plus le canal de son "karma" (et inversement). Départage
            # déterministe (nick ASC) pour des ex æquo stables d'un run à l'autre.
            eval {
                # mb346-B1: ne compter que les vrais messages (cf. daily).
                my $sth = $dbh->prepare(q{
                    SELECT cl.nick, COUNT(*) AS cnt FROM CHANNEL_LOG cl
                    JOIN CHANNEL c USING (id_channel)
                    WHERE c.name = ?
                      AND cl.event_type IN ('public','action')
                      AND cl.ts >= NOW() - INTERVAL 7 DAY
                    GROUP BY cl.nick ORDER BY cnt DESC, cl.nick ASC LIMIT 3
                });
                if ($sth && $sth->execute($chan)) {
                    while (my $r = $sth->fetchrow_hashref) { push @top_msg, "$r->{nick}($r->{cnt})" }
                    $sth->finish;
                }
                1;
            } or do {
                (my $e = $@ || 'error') =~ s/\s+/ /g;
                $logger->log(1, "weekly_channel_report: speakers section failed for $chan: $e");
            };
            eval {
                # mb346-B1: karma hebdo = VARIATION nette des 7 derniers jours
                # (SUM(delta) de KARMA_LOG), pas le score cumulé all-time de KARMA.
                my $sth2 = $dbh->prepare(q{
                    SELECT kl.nick, SUM(kl.delta) AS net FROM KARMA_LOG kl
                    JOIN CHANNEL c ON c.id_channel = kl.id_channel
                    WHERE c.name = ? AND kl.ts >= NOW() - INTERVAL 7 DAY
                    GROUP BY kl.nick HAVING net <> 0
                    ORDER BY ABS(net) DESC, kl.nick ASC LIMIT 3
                });
                if ($sth2 && $sth2->execute($chan)) {
                    while (my $r = $sth2->fetchrow_hashref) {
                        my $net  = $r->{net} // 0;
                        my $sign = $net > 0 ? '+' : '';
                        push @top_karma, "$r->{nick}(${sign}$net)";
                    }
                    $sth2->finish;
                }
                1;
            } or do {
                (my $e = $@ || 'error') =~ s/\s+/ /g;
                $logger->log(1, "weekly_channel_report: karma section failed for $chan: $e");
            };
            next unless @top_msg || @top_karma;
            my $msg_str   = @top_msg   ? join(' | ', @top_msg)   : 'N/A';
            my $karma_str = @top_karma ? join(' | ', @top_karma) : 'N/A';
            $publish->($chan,
                "\x{2728} Weekly report — Top speakers (7d): $msg_str");
            $publish->($chan,
                "\x{2728} Weekly report — Top karma (7d): $karma_str");
        }
    }),
    autostart => 1,
);

$scheduler->add(
    name      => 'daily_channel_report',
    interval  => 86400,   # I5: once per day — top 3 msgs + karma per channel
    next_run_cb => sub {
        _next_daily_epoch(
            $_[0], $report_daily_hour, $report_daily_minute,
        )
    },  # mb353-B1 / mb354-B1
    cb        => Mediabot::ChannelReport::callback($mediabot, 'daily', sub {
        my ($mediabot, $publish) = @_;
        my $dbh = Mediabot::Helpers::current_dbh($mediabot);
        return unless $dbh;
        my $logger = $mediabot->{logger};

        for my $chan (sort keys %{ $mediabot->{channels} // {} }) {
            # mb473: per-channel opt-out via +ChannelReport (default on for
            # backward compat). `chanset #chan -ChannelReport` silences reports.
            next unless eval {
                Mediabot::Helpers::chanset_enabled($mediabot, $chan, 'ChannelReport', default => 1)
            } // 1;
            # mb357-B1: isolation PAR CANAL — une erreur DB sur un canal (coupure,
            # RaiseError, table absente…) ne doit plus avorter toute la boucle et
            # priver les canaux suivants de leur rapport.
            eval {
                my @top_msgs;
                # --- Section "speakers" (isolée) ---------------------------
                # mb346-B1: ne compter que les vrais messages (event_type IN
                # ('public','action'), cf. !words / seen).
                # mb357-B1: départage déterministe (cl.nick ASC) pour que les
                # ex æquo et la coupe à LIMIT 3 soient stables d'un run à l'autre.
                eval {
                    my $sth_msgs = $dbh->prepare(q{
                        SELECT cl.nick, COUNT(*) AS cnt
                        FROM CHANNEL_LOG cl
                        JOIN CHANNEL c ON c.id_channel = cl.id_channel
                        WHERE c.name = ?
                          AND cl.event_type IN ('public','action')
                          AND cl.ts >= DATE_SUB(NOW(), INTERVAL 1 DAY)
                        GROUP BY cl.nick ORDER BY cnt DESC, cl.nick ASC LIMIT 3
                    });
                    if ($sth_msgs && $sth_msgs->execute($chan)) {
                        my $rank = 1;
                        while (my $r = $sth_msgs->fetchrow_hashref) {
                            push @top_msgs, "$rank. $r->{nick} ($r->{cnt})";
                            $rank++;
                        }
                        $sth_msgs->finish;
                    }
                    1;
                } or do {
                    (my $e = $@ || 'error') =~ s/\s+/ /g;
                    $logger->log(1, "daily_channel_report: speakers section failed for $chan: $e");
                };

                my @top_karma;
                # --- Section "karma" (isolée) ------------------------------
                # mb346-B1: karma du jour = VARIATION nette des 24h (SUM(delta)
                # de KARMA_LOG), pas le cumul all-time de KARMA.
                # mb357-B1: départage déterministe (nick ASC).
                eval {
                    my $sth_chan = $dbh->prepare('SELECT id_channel FROM CHANNEL WHERE name = ?');
                    my $id_chan;
                    if ($sth_chan && $sth_chan->execute($chan)) {
                        my $r = $sth_chan->fetchrow_hashref; $sth_chan->finish;
                        $id_chan = $r->{id_channel} if $r;
                    }
                    if ($id_chan) {
                        my $sth_k = $dbh->prepare(q{
                            SELECT nick, SUM(delta) AS net
                            FROM KARMA_LOG
                            WHERE id_channel = ?
                              AND ts >= DATE_SUB(NOW(), INTERVAL 1 DAY)
                            GROUP BY nick
                            HAVING net <> 0
                            ORDER BY ABS(net) DESC, nick ASC LIMIT 3
                        });
                        if ($sth_k && $sth_k->execute($id_chan)) {
                            while (my $r = $sth_k->fetchrow_hashref) {
                                my $net  = $r->{net} // 0;
                                my $sign = $net > 0 ? '+' : '';
                                push @top_karma, "$r->{nick} (${sign}$net)";
                            }
                            $sth_k->finish;
                        }
                    }
                    1;
                } or do {
                    (my $e = $@ || 'error') =~ s/\s+/ /g;
                    $logger->log(1, "daily_channel_report: karma section failed for $chan: $e");
                };

                if (@top_msgs || @top_karma) {
                    my $msg_str   = @top_msgs  ? join(' | ', @top_msgs)  : '(no activity)';
                    my $karma_str = @top_karma ? join(' | ', @top_karma) : '(no karma change)';
                    $publish->($chan,
                        "📊 Daily report — Top speakers (24h): $msg_str  ·  Top karma (24h): $karma_str");
                }
                1;
            } or do {
                (my $e = $@ || 'error') =~ s/\s+/ /g;
                $logger->log(1, "daily_channel_report: channel $chan failed: $e");
            };
        }
    }),
    autostart => 1,
);

$scheduler->add(
    name      => 'birthday_check',
    interval  => 86400,   # once per day
    cb        => sub { Mediabot::BirthdayCheck::run($mediabot) },
    autostart => 1,
);

$scheduler->add(
    name      => 'reminder_purge',
    interval  => 86400,   # S6: once per day — delete delivered/cancelled reminders older than 7 days
    cb        => Mediabot::Retention::callback($mediabot, 'reminder_purge', sub {
        my ($mediabot) = @_;
        my $dbh = Mediabot::Helpers::current_dbh($mediabot);
        return unless $dbh;
        my $sth = $dbh->prepare(q{
            DELETE FROM REMINDERS
            WHERE delivered > 0
              AND created_at < DATE_SUB(NOW(), INTERVAL 7 DAY)
        });
        if ($sth && $sth->execute()) {
            my $n = $sth->rows; $sth->finish;
            $mediabot->{logger}->log(2, "reminder_purge: deleted $n reminder(s) older than 7 days");
        }
    }),
    autostart => 1,
);

$scheduler->add(
    name      => 'auth_session_cleanup',
    interval  => 3600,   # hourly — purge sessions older than 24h
    cb        => sub {
        if ($mediabot->{auth} && $mediabot->{auth}->can('cleanup_stale_sessions')) {
            $mediabot->{auth}->cleanup_stale_sessions();
        }
    },
    autostart => 1,
);

$scheduler->add(
    name      => 'user_seen_purge',
    interval  => 86400,
    cb        => Mediabot::Retention::callback($mediabot, 'user_seen_purge', sub {
        my ($bot, $notify) = @_;
        $bot->purge_user_seen($notify);
    }),
    autostart => 1,
);

$scheduler->add(
    name      => 'channel_ban_expire',
    interval  => 60,
    cb        => sub {
        my $removed = eval { $mediabot->process_expired_channel_bans };
        if ($@) {
            (my $err = $@) =~ s/\s+/ /g;
            $mediabot->{logger}->log(1, "channelban: expiration timer failed: $err");
            return;
        }
        if ($removed && $removed > 0) {
            $mediabot->{logger}->log(2, "channelban: expiration timer removed $removed ban(s)");
        }
    },
    autostart => 1,
);

# Build IRC object and connect (initial connection)
my ($irc, $bind_ip) = _build_irc($loop);
$mediabot->setIrc($irc);

my $sConnectionNick = $mediabot->getConnectionNick();
my $sServerPass = $mediabot->getServerPass();
my $sServerPassDisplay = ( $sServerPass eq "" ? "none defined" : "configured (hidden)" );
my $bNickTriggerCommand = $mediabot->getNickTrigger();
$mediabot->{logger}->log(0,"Trying to connect to " . $mediabot->getServerHostname() . ":" . $mediabot->getServerPort() . " (pass : $sServerPassDisplay)");

my $login = _do_login($irc, $bind_ip);
eval { $login->get }; if ($@) { my $err = $@; $err =~ s/\n/ /g; $mediabot->{logger}->log(0, "Login Future failed: $err"); $mediabot->clean_and_exit(1); }

# Start main loop
$mediabot->{_start_time} = time();  # FF10: bot start time
$mediabot->{db}->enable_reconnect_probe($loop);
$loop->run;

# +---------------------------------------------------------------------------+
# !          SUBS                                                             !
# +---------------------------------------------------------------------------+

# +---------------------------------------------------------------------------+
# ! _build_irc($loop)                                                        !
# ! Creates and registers a fresh Net::Async::IRC object into $loop.         !
# ! Returns ($irc, $bind_ip).                                                !
# +---------------------------------------------------------------------------+
sub _build_irc {
    my ($loop) = @_;

    # Reset before construction/registration: even a failed attempt cannot retain
    # Fullop observations from the previous transport.
    $mediabot->{fullop}->reset_connection() if $mediabot->{fullop};

    my $bind_ip = $mediabot->{conf}->get('connection.CONN_BIND_IP');

    my $irc = Mediabot::IRC::Transport->new(
        on_ping_timeout => sub { Mediabot::IRC::Recovery::ping_timeout($mediabot, $_[0]); },
        on_message_text                  => \&on_private,
        on_message_motd                  => \&on_motd,
        on_message_INVITE                => \&on_message_INVITE,
        on_message_KICK                  => \&on_message_KICK,
        on_message_MODE                  => \&on_message_MODE,
        on_message_NICK                  => \&on_message_NICK,
        on_message_NOTICE                => \&on_message_NOTICE,
        on_message_QUIT                  => \&on_message_QUIT,
        on_message_PART                  => \&on_message_PART,
        on_message_PRIVMSG               => \&on_message_PRIVMSG,
        on_message_ctcp_DCC              => \&on_message_ctcp_DCC,
        on_message_TOPIC                 => \&on_message_TOPIC,
        on_message_LIST                  => \&on_message_LIST,
        on_message_RPL_NAMEREPLY         => \&on_message_RPL_NAMEREPLY,
        on_message_RPL_ENDOFNAMES        => \&on_message_RPL_ENDOFNAMES,
        on_message_WHO                   => \&on_message_WHO,
        on_message_WHOIS                 => \&on_message_WHOIS,
        on_message_WHOWAS                => \&on_message_WHOWAS,
        on_message_JOIN                  => \&on_message_JOIN,
        on_message_001                   => \&on_message_001,
        on_message_002                   => \&on_message_002,
        on_message_003                   => \&on_message_003,
        on_message_004                   => \&on_message_004,
        on_message_005                   => \&on_message_005,
        on_message_RPL_CHANNELMODEIS     => \&on_message_RPL_CHANNELMODEIS,
        on_message_251                   => \&on_message_251,
        on_message_252                   => \&on_message_252,
        on_message_253                   => \&on_message_253,
        on_message_254                   => \&on_message_254,
        on_message_255                   => \&on_message_255,
        on_message_265                   => \&on_message_265,
        on_message_266                   => \&on_message_266,
        on_message_RPL_WHOISUSER         => \&on_message_RPL_WHOISUSER,
        on_message_RPL_WHOISACCOUNT      => \&on_message_RPL_WHOISACCOUNT,
        on_message_221           => \&on_message_221,
        on_message_ERROR                 => \&on_message_ERROR,
        on_message_KILL                  => \&on_message_KILL,
        on_message_SERVER                => \&on_message_SERVER,
        on_message_RPL_TOPIC             => \&on_message_RPL_TOPIC,
        on_message_RPL_TOPICWHOTIME      => \&on_message_RPL_TOPICWHOTIME,
        on_message_RPL_LIST              => \&on_message_RPL_LIST,
        on_message_RPL_LISTEND           => \&on_message_RPL_LISTEND,
        on_message_RPL_WHOREPLY          => \&on_message_RPL_WHOREPLY,
        on_message_RPL_ENDOFWHO          => \&on_message_RPL_ENDOFWHO,
        on_message_RPL_WHOISCHANNELS     => \&on_message_RPL_WHOISCHANNELS,
        on_message_RPL_WHOISSERVER       => \&on_message_RPL_WHOISSERVER,
        on_message_RPL_WHOISIDLE         => \&on_message_RPL_WHOISIDLE,
        on_message_RPL_ENDOFWHOIS        => \&on_message_RPL_ENDOFWHOIS,
        on_message_ERR_NICKNAMEINUSE     => \&on_message_ERR_NICKNAMEINUSE,
        on_message_ERR_NOSUCHNICK        => \&on_message_ERR_NOSUCHNICK,
        on_message_RPL_INVITING          => \&on_message_RPL_INVITING,
        on_message_RPL_INVITELIST        => \&on_message_RPL_INVITELIST,
        on_message_RPL_ENDOFINVITELIST   => \&on_message_RPL_ENDOFINVITELIST,
        on_message_ERR_NEEDMOREPARAMS    => \&on_message_ERR_NEEDMOREPARAMS,
    );

    $loop->add($irc);

    return ($irc, $bind_ip);
}

# +---------------------------------------------------------------------------+
# ! _do_login($irc, $bind_ip)                                                !
# ! Issues irc->login() with current server settings.                       !
# ! Returns the login Future.                                                !
# +---------------------------------------------------------------------------+
sub _do_login {
    my ($irc, $bind_ip) = @_;

    my $sConnectionNick = $mediabot->getConnectionNick();
    my $sServerPass     = $mediabot->getServerPass();

    return $irc->login(
        pass     => $sServerPass,
        nick     => $sConnectionNick,
        host     => $mediabot->getServerHostname(),
        service  => $mediabot->getServerPort(),
        user     => $mediabot->getUserName(),
        realname => $mediabot->getIrcName(),

        # Bind IP (optional - set CONN_BIND_IP in [connection] section)
        ( $bind_ip ? (
            local_host => $bind_ip,
            connect    => { local_host => $bind_ip },
            ( $bind_ip =~ /:/ ? ( family => 'inet6' ) : () ),
        ) : () ),

        on_login => \&on_login,
    );
}

# Display usage information
sub usage {
    my ($strErr) = @_;
    if (defined($strErr)) {
        log_error("Error : " . $strErr);
    }
    log_error("Usage: " . basename($0) . " --conf=<config_file> [--check] [--daemon] [--server=<hostname>]");
    exit 4;
}

# Initialize signals
sub init_signals {
    my ($logger) = @_;
    $logger->log(4, "Registering signal handler for TERM");
    $SIG{TERM} = \&catch_term;

    $logger->log(4, "Registering signal handler for INT");
    $SIG{INT}  = \&catch_int;

    $logger->log(4, "Registering signal handler for HUP");
    $SIG{HUP}  = \&catch_hup;
}


# Set UTF-8 output for STDOUT and STDERR
sub set_utf8_output {
    binmode STDOUT, ':utf8';
    binmode STDERR, ':utf8';
}

# Get timestamp for logging
sub log_timestamp {
    return strftime("[%d/%m/%Y %H:%M:%S]", localtime);
}

# Log a message with a specific level
sub log_message {
    my ($level, $msg) = @_;
    $level //= 0;
    
    if ($mediabot) {
        $mediabot->{logger}->log($level,$msg);
    } else {
        my $ts = POSIX::strftime("[%d/%m/%Y %H:%M:%S]", localtime);
        print "$ts $msg\n" if $level <= 0;
    }
}

# mb382-B1: Net::Async::IRC/Protocol::IRC expose message args as a list.
# Calling ->args in scalar context returns the argument count (for example 1),
# not an ARRAY reference. Keep one compatibility shim for current list-returning
# messages and older/test doubles that return a single ARRAY reference.
sub _irc_message_args {
    my ($message) = @_;

    return () unless defined $message && ref($message);
    return () unless eval { $message->can('args') };

    my @args;
    my $ok = eval {
        @args = $message->args;
        1;
    };

    return () unless $ok;

    if (@args == 1 && ref($args[0]) eq 'ARRAY') {
        return @{ $args[0] };
    }

    return @args;
}

# mb384-B1: keep inbound private payloads out of debug logs.  Login,
# password and passive-DCC tokens are credentials even when printed as hex.
sub _irc_target_is_channel {
    my ($target) = @_;
    return defined($target) && $target =~ /^[#&!+]/ ? 1 : 0;
}

sub _private_payload_log_summary {
    my ($text) = @_;

    $text = '' unless defined $text;
    my $bytes = utf8::is_utf8($text)
        ? length(encode('UTF-8', $text))
        : length($text);

    return "[private payload redacted bytes=$bytes]";
}

sub _private_message_is_sensitive {
    my ($text) = @_;

    return 0 unless defined $text;

    $text =~ s/^\s+//;
    my ($command, $arg1) = split /\s+/, lc($text), 3;
    return 0 unless defined $command && $command ne '';

    return 1 if $command =~ /^(?:login|register|pass|newpass|ident|identify|auth|xlogin|xauth|setpass|password|ghost|recover|release)$/;
    return 1 if $command eq 'set' && defined($arg1) && $arg1 eq 'password';

    return 0;
}

sub log_debug_args {
    my ($context, $message, %options) = @_;
    return unless defined $message && ref($message) && $mediabot;

    my @args = _irc_message_args($message);
    if ($options{redact_last_arg} && @args) {
        $args[-1] = _private_payload_log_summary($args[-1]);
    }

    my $args_str = join(', ', map { defined $_ ? "'$_'" : 'undef' } @args);
    $mediabot->{logger}->log(5, "$context args: [$args_str]");
}

sub log_info {
    my ($msg) = @_;
    print STDOUT log_timestamp() . " [INFO] $msg\n";
}

sub log_warn {
    my ($msg) = @_;
    print STDERR log_timestamp() . " [WARN] $msg\n";
}

sub log_error {
    my ($msg) = @_;
    print STDERR log_timestamp() . " [ERROR] $msg\n";
}

sub on_timer_tick {
    # mb550-B1: measure our own lateness first — any blocked loop shows here.
    eval { $mediabot->note_tick_for_stall_detection(5); };
    # mb543-B1: keep the network gauges fresh (throttled inside).
    eval { $mediabot->flush_network_stats(); };
    eval { $mediabot->maybe_request_lusers(); };
    eval { $mediabot->xauth->tick; }; # MB838: bounded five-minute X checks
    # mb599-B1: plugin cron heartbeat — emits plugin_cron_observed once per
    # minute (no-op without listeners). Eval-guarded like every observer.
    eval { $mediabot->observe_cron_event(); };
    my @params = @_;

    $mediabot->{logger}->log(5, "on_timer_tick() params: " . scalar(@params) . " args");
    $mediabot->{logger}->log(5,"on_timer_tick() tick");
    
    # Sync $irc with $mediabot->{irc} in case restart_irc() cleared it
    $irc = undef if defined $irc && !defined $mediabot->{irc};
    $irc //= $mediabot->{irc};

    # A4 / mb549-B1: this existing five-second health check is the single
    # canonical DB keepalive. The DB owner also refreshes legacy handles
    # when a command restores the connection between ticks.
    if ($mediabot->{db}) {
        my $previous_dbh = $mediabot->{dbh};
        my $live_dbh = eval { $mediabot->{db}->keepalive_tick() };
        if ($live_dbh && (!$previous_dbh || $live_dbh != $previous_dbh)) {
            $mediabot->{logger}->log(2, "on_timer_tick: dbh refreshed after DB reconnect");
        }
    }

    # Check connection status and reconnect if not connected
    # Grace period of 15s after login to let Net::Async::IRC finish CAP negotiation
    my $grace = (time - ($mediabot->getConnectionTimestamp() // 0)) < 15;
    my $irc_connected = (defined($irc) && $irc->is_connected) ? 1 : 0;

    eval { Mediabot::Helpers::expire_user_whois($mediabot, $irc_connected); };
    $mediabot->{fullop}->expire_op_who
        if $mediabot->{fullop} && $mediabot->{fullop}->can('expire_op_who');
    Mediabot::Partyline::Commands::expire_ban_whois($mediabot, $irc_connected)
        if $mediabot->{_partyline_ban} || $mediabot->{_ban_wait_end};

    # mb701-B: transport truth wins immediately, even before the reconnect
    # grace/scheduler logic. mark_disconnected() is idempotent and invalidates
    # every currently joined Wit generation on the first observed loss.
    if (!$irc_connected) {
        $mediabot->{auth}->retire_irc_sessions if $mediabot->{auth};
        eval { $mediabot->{wit_runtime_state}->mark_disconnected() if $mediabot->{wit_runtime_state}; };
    }

    # MB703-G: Spark may exercise the provider-neutral AI path and owns a
    # guarded sender, but delivery remains fail-closed behind both +Spark and
    # the process-wide SPARK_SEND_ARMED switch (default 0). Event expiry and
    # adaptive cooldowns are maintained from this existing timer tick.
    eval { _spark_tick_all($mediabot); };
    if ($@) {
        my $error = $@;
        $error =~ s/[\r\n\x00]+/ /g;
        $error = substr($error, 0, 240);
        $mediabot->{logger}->log(1, 'Spark timer runtime error: ' . $error);
    }

    my $reconnect_needed = !$mediabot->{irc_reconnect_in_progress} && ($mediabot->{irc_reconnect_requested} || (!$grace && !$irc_connected));

    $mediabot->{logger}->log(0,
        "on_timer_tick(): reconnect state "
        . "grace=$grace "
        . "irc_connected=$irc_connected "
        . "quit=" . ($mediabot->getQuit() // 'undef') . " "
        . "restart_in_progress=" . ($mediabot->{irc_restart_in_progress} // 'undef') . " "
        . "reconnect_requested=" . ($mediabot->{irc_reconnect_requested} // 'undef') . " "
        . "reconnect_in_progress=" . ($mediabot->{irc_reconnect_in_progress} // 'undef') . " "
        . "timer_present=" . ($mediabot->{irc_reconnect_timer} ? 1 : 0)
    ) if $mediabot->{irc_reconnect_requested};

    if ($reconnect_needed) {
        if ($mediabot->getQuit() && !$mediabot->{irc_reconnect_requested}) {
            $mediabot->{logger}->log(0,"Disconnected from server");
            $mediabot->clean_and_exit($mediabot->getShutdownExitCode());
        }
        else {
            my $delay = int($mediabot->{conf}->get('main.RECONNECT_DELAY') // 30);
            $delay = 30 if $delay < 5 || $delay > 600;

            if (!$mediabot->{irc_reconnect_timer}) {
                $mediabot->setServer(undef);

                my $why = $mediabot->{irc_reconnect_requested}
                    ? "IRC restart requested"
                    : "Lost connection to server";

                $mediabot->{logger}->log(0, "$why. Scheduling reconnect in $delay seconds");

                if ($mediabot->{metrics}) {
                    $mediabot->{metrics}->set('mediabot_irc_connected', 0);
                    $mediabot->{metrics}->inc('mediabot_irc_reconnect_total');
                }

                my $reconnect_timer = IO::Async::Timer::Countdown->new(
                    delay => $delay,
                    on_expire => sub {
                        $mediabot->{logger}->log(0, "reconnect countdown expired");
                        # Detach before reconnect(), including when DB revocation
                        # fails and the next tick must schedule another attempt.
                        my $expired = delete $mediabot->{irc_reconnect_timer};
                        $loop->remove($expired) if $expired;
                        reconnect();
                    },
                );

                $mediabot->{irc_reconnect_timer} = $reconnect_timer;
                $loop->add($reconnect_timer);
                $reconnect_timer->start;
            }
        }
    }
}

sub on_message_NOTICE {
    my ($self,$message,$hints) = @_;

    log_debug_args('on_message_NOTICE', $message);
    my ($who, $what) = @{$hints}{qw<prefix_name text>};
    my ($sNick,$sIdent,$sHost) = $mediabot->getMessageNickIdentHost($message);
    my @tArgs = _irc_message_args($message);
    if (defined($who) && ($who ne "")) {
        if (defined($tArgs[0]) && _irc_target_is_channel($tArgs[0])) {
            $mediabot->{logger}->log(0,"-$who:" . $tArgs[0] . "- $what");
            $mediabot->logBotAction($message,"notice",$sNick,$tArgs[0],$what);
        }
        else {
            $mediabot->{logger}->log(0,"-$who- $what");
        }
        # MB838: localized or spoofed X notices never establish authentication.
        # The server's self-WHOIS account numeric drives that state instead.
        if (defined($mediabot->{conf}->get('connection.CONN_NETWORK_TYPE')) && ( $mediabot->{conf}->get('connection.CONN_NETWORK_TYPE') == 2 ) && defined($mediabot->{conf}->get('libera.LIBERA_NICKSERV_PASSWORD')) && ($mediabot->{conf}->get('libera.LIBERA_NICKSERV_PASSWORD') ne "")) {
            if (($who eq "NickServ") && (($what =~ /This nickname is registered/) && defined($mediabot->{conf}->get('connection.CONN_NETWORK_TYPE')) && ($mediabot->{conf}->get('connection.CONN_NETWORK_TYPE') == 2))) {
                $mediabot->botPrivmsg("NickServ","identify " . $mediabot->{conf}->get('libera.LIBERA_NICKSERV_PASSWORD'));
                $mediabot->joinChannels();
                $mediabot->{logger}->log(0, "on_login(): joinChannels() called");
            }
        }
    }
    else {
        $mediabot->{logger}->log(0,"$what");
    }
}

sub on_login {
    my ( $self, $message, $hints ) = @_;
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});
    Mediabot::Helpers::expire_user_whois($mediabot, 0);
    Mediabot::Partyline::Commands::expire_ban_whois($mediabot, 0)
        if $mediabot->{_partyline_ban} || $mediabot->{_ban_wait_end};
    eval { $mediabot->_network_stats_exporter->reset; };

    $mediabot->{logger}->log(0,"on_login() Connected to irc server " . $mediabot->getServerHostname());
    # mb701-B: a successful login restores transport connectivity only. No
    # channel is considered joined until its own self-JOIN event arrives.
    eval { $mediabot->{wit_runtime_state}->mark_connected() if $mediabot->{wit_runtime_state}; };
    if ($mediabot->{metrics}) {
        $mediabot->{metrics}->inc('mediabot_irc_login_total');
        $mediabot->{metrics}->set('mediabot_irc_connected', 1);
    }
    $mediabot->setQuit(0);
    $mediabot->setConnectionTimestamp(time);
    $mediabot->setLastRandomQuote(time);
    $mediabot->onStartTimers();

    # mb673: a private `update now` can only report success after the new
    # process is connected. Channel notifications wait for the matching JOIN.
    eval {
        require Mediabot::Update;
        Mediabot::Update::update_completion_on_login($mediabot);
    };
    $mediabot->{logger}->log(1, "update completion login hook error: $@") if $@;
    
    # MB838: reuse the confirmed account controller for connect/manual/tick.
    $mediabot->xauth->on_login($self);
    my $defer_x_joins=$mediabot->xauth->defer_joins;
    my $connect_modes=$mediabot->xauth->connect_modes;
    if (length($connect_modes)) {
        $mediabot->{logger}->log(0,"on_login() Setting user mode $connect_modes");
        $self->send_message('MODE',undef,$self->nick_folded,$connect_modes);
    }

    # First join the console channel from the populated channels
    my $console_channel;
    foreach my $chan (values %{ $mediabot->{channels} }) {
        my $desc = eval { $chan->get_description } // '';
        if ($desc eq 'console') {
            $console_channel = $chan;
            last;
        }
    }

    if (defined($console_channel) && !$defer_x_joins) {
        my $name = $console_channel->get_name;
        my $key  = $console_channel->get_key;
        $mediabot->{logger}->log(1, "Joining console channel $name");
        $mediabot->joinChannel($name, $key);
    } elsif (!defined($console_channel)) {
        $mediabot->{logger}->log(1, "Warning: no console channel found in database (description = 'console'). You may want to run configure script again.");
    }

    # Join other channels
    unless ($defer_x_joins || (($mediabot->{conf}->get('connection.CONN_NETWORK_TYPE') == 2) && defined($mediabot->{conf}->get('libera.LIBERA_NICKSERV_PASSWORD')) && ($mediabot->{conf}->get('libera.LIBERA_NICKSERV_PASSWORD') ne ""))) {
        # NS3: throttled JOIN flood prevention — stagger joins every 1.5s
        # Prevents server-side flood kick on large channel lists after a split.
        my @chans_to_join = sort grep {
            my $c = $mediabot->{channels}{lc $_};
            $c && $c->get_auto_join
            && (($c->get_description // '') ne 'console')
        } keys %{ $mediabot->{channels} // {} };
        # MB1264 / MB1780: each callback belongs to one login, even when
        # a later login reuses the same transport.
        my $schedule = Mediabot::IRC::JoinSchedule->new($mediabot, $loop);
        my $join_delay = 0;
        for my $chan_name (@chans_to_join) {
            my $c = $mediabot->{channels}{lc $chan_name};
            my $key = $c->get_key // '';
            $join_delay += 1500;
            $schedule->after($join_delay / 1000, sub {
                $mediabot->{logger}->log(1, "NS3: joining $chan_name (throttled)");
                return unless $schedule->current;
                eval { $mediabot->joinChannel($chan_name, $key) };
                $schedule->after(3, sub {
                    my $bot_irc = $mediabot->{irc};
                    eval { $bot_irc->send_message('WHO', undef, $chan_name) };
                    $mediabot->{logger}->log(2, "NS4: WHO sent for $chan_name after join");
                });
            });
        }
        $mediabot->{logger}->log(1, 'NS3: scheduled ' . scalar(@chans_to_join) . ' throttled joins (' . ($join_delay/1000) . 's total)');
    }
}

sub on_private {
    my ($self,$message,$hints) = @_;
    my ($who, $what) = @{$hints}{qw<prefix_name text>};

    # on_message_text can be emitted in addition to on_message_PRIVMSG. Never
    # duplicate a private command or credential in this generic callback log.
    log_debug_args('on_private', $message, redact_last_arg => 1);
    $mediabot->{logger}->log(
        2,
        "on_private() -" . ($who // '?') . "- " . _private_payload_log_summary($what)
    );
}

sub on_message_INVITE {
    my ($self,$message,$hints) = @_;

    log_debug_args('on_message_INVITE', $message);
    my ($inviter_nick,$invited_nick,$target_name) = @{$hints}{qw<inviter_nick invited_nick target_name>};
    unless ($self->is_nick_me($inviter_nick)) {
        $mediabot->{logger}->log(1,"* $inviter_nick invites you to join $target_name");
        $mediabot->logBotAction($message,"invite",$inviter_nick,undef,$target_name);
        my $inviter_user = $mediabot->get_user_from_message($message);
        my $is_auth      = $inviter_user && $inviter_user->is_authenticated ? 1 : 0;
        my $auth_label   = $is_auth ? 'authenticated' : 'not authenticated';
        $mediabot->{logger}->log(1,"$invited_nick has been invited to join $target_name by $inviter_nick ($auth_label)");
        # Auto-join disabled - uncomment to re-enable:
        # $mediabot->joinChannel($target_name) if $is_auth;
    }
    else {
        $mediabot->{logger}->log(1,"$invited_nick has been invited to join $target_name");
    }
}
    
sub on_message_KICK {
    my ($self,$message,$hints) = @_;
    # Membership and moderation events belong to the installed transport.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_KICK', $message);
    my ($kicker_nick,$target_name,$kicked_nick,$text) = @{$hints}{qw<kicker_nick target_name kicked_nick text>};
    Mediabot::ChannelCommands::retire_join_kick($mediabot, $target_name, $kicked_nick eq $self->nick ? undef : $kicked_nick)
        if $mediabot->{_join_kicks} || $mediabot->{_pending_ban_writes};
    $mediabot->{fullop}->forget_op_candidate($target_name, $kicked_nick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('forget_op_candidate');
    $mediabot->{fullop}->forget_departed_op($target_name, $kicked_nick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('forget_departed_op');

    # mb535-B1: expose channel lifecycle to the EventBus (plugin bridge).
    # is_self couvre les deux roles: le bot auteur du kick ne se commente pas,
    # et le bot victime ne peut de toute facon plus parler dans le canal.
    eval { $mediabot->observe_channel_event('kick',
        channel => $target_name, nick => $kicker_nick,
        kicked  => $kicked_nick,
        message => (defined($text) ? $text : ''),
        is_self => (($self->is_nick_me($kicker_nick) || $self->is_nick_me($kicked_nick)) ? 1 : 0)); };

    if ($self->is_nick_me($kicked_nick)) {
        eval { $mediabot->{fullop}->reset_channel($target_name) if $mediabot->{fullop}; };
        # mb701-B: invalidate the channel generation before requesting rejoin.
        Mediabot::IRC::OutputRules::invalidate($mediabot, $target_name) if $mediabot->{_output_rules};
        eval { $mediabot->{wit_runtime_state}->mark_left($target_name) if $mediabot->{wit_runtime_state}; };
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] * you were kicked from $target_name by $kicker_nick ($text)");
        }
        $mediabot->joinChannel($target_name);
    }
    else {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] $target_name: $kicked_nick was kicked by $kicker_nick ($text)");
        }
        $mediabot->channelNicksRemove($target_name,$kicked_nick);
        # mb144-B1: ne logout que si le user kick n'est plus present sur AUCUN
        # autre canal partage avec le bot. Avant ce fix, on faisait logout
        # global des qu'un user etait kick d'UN canal, exactement comme
        # avant mb128-B1 pour PART. Le user kick est encore sur IRC et
        # peut etre legitimement present sur d'autres canaux ou son auth
        # doit perdurer. channelNicksRemove ci-dessus a deja retire le nick
        # du canal kick, donc on cherche dans les AUTRES canaux.
        if ($mediabot->{auth}) {
            my $still_present = 0;
            my $hn = eval { $mediabot->gethChannelNicks() };
            if (ref($hn) eq 'HASH') {
                my $lc_target = lc($kicked_nick);
                OUTER_KICK: for my $chan (keys %$hn) {
                    next unless ref($hn->{$chan}) eq 'ARRAY';
                    for my $n (@{ $hn->{$chan} }) {
                        if (lc($n) eq $lc_target) {
                            $still_present = 1;
                            last OUTER_KICK;
                        }
                    }
                }
            }
            unless ($still_present) {
                eval { $mediabot->{auth}->logout($kicked_nick) };
            }
        }
    }
    $mediabot->logBotAction($message,"kick",$kicker_nick,$target_name,"$kicked_nick ($text)");
}

sub on_message_MODE {
    my ($self,$message,$hints) = @_;
    # Membership and moderation events belong to the installed transport.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_MODE', $message);
    my ($target_name,$modechars,$modeargs) = @{$hints}{qw<target_name modechars modeargs>};
    my ($sNick,$sIdent,$sHost) = $mediabot->getMessageNickIdentHost($message);
    my @tArgs = _irc_message_args($message);
    if (_irc_target_is_channel($target_name)) {
        shift @tArgs;
        my $sModes = $tArgs[0];
        shift @tArgs;
        my $sTargetNicks = join(" ",@tArgs);
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] <$target_name> $sNick sets mode $sModes $sTargetNicks");
        }

        # FULL01: apply the network-aware +Fullop policy before recording the
        # event.  One incoming MODE line yields at most one sanction, even when
        # it contains several protected mode changes.
        if ($mediabot->{fullop} && defined($sModes) && $sModes ne '') {
            my $result = eval {
                $mediabot->{fullop}->handle_mode(
                    message     => $message,
                    prefix      => ($message->prefix // ''),
                    channel     => $target_name,
                    mode_string => $sModes,
                    mode_args   => \@tArgs,
                );
            };
            if ($@) {
                (my $err = $@) =~ s/\s+/ /g;
                $mediabot->{logger}->log(1,
                    "Fullop MODE guard failed closed on $target_name: $err");
            }
        }
        $mediabot->logBotAction($message,"mode",$sNick,$target_name,"$sModes $sTargetNicks");
    }
    else {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] $target_name sets mode " . $tArgs[1]);
        }
    }
}


# ---------------------------------------------------------------------------
# purge_claude_session_for_nick
# mb126-B2: Claude history keys are case-sensitive and use the raw IRC nick,
# while persona/activity keys are lower-cased. Keep both conventions when
# cleaning runtime memory on real QUIT/NICK.
# ---------------------------------------------------------------------------
sub purge_claude_session_for_nick {
    my ($bot, $nick) = @_;
    return unless $bot && defined($nick) && $nick ne '';

    my $hist_prefix    = "$nick\x00";
    my $persona_prefix = lc($nick) . "\x00";

    if ($bot->{_claude_history}) {
        delete $bot->{_claude_history}{$_}
            for grep { index($_, $hist_prefix) == 0 } keys %{ $bot->{_claude_history} };
    }

    if ($bot->{_claude_persona}) {
        delete $bot->{_claude_persona}{$_}
            for grep { index($_, $persona_prefix) == 0 } keys %{ $bot->{_claude_persona} };
    }

    if ($bot->{_ai_last_active}) {
        delete $bot->{_ai_last_active}{$_}
            for grep { index($_, $persona_prefix) == 0 } keys %{ $bot->{_ai_last_active} };
    }

    # mb143-B1: purger aussi _claude_pinned (pin context, key lc(nick)\x00chan).
    # Avant ce fix, sur QUIT/NICK on purgeait history+persona+last_active mais
    # pas le pin. Si Bob QUIT (vraie deconnexion, pas netsplit), son pin
    # context restait actif. Quand un autre user (ou Bob via un nouveau
    # hostmask non-autologin) reprenait le nick `bob`, il heritait du pin
    # de l'ancien Bob. C'est l'analogue automatique du bug mb141-B1 que
    # nous avions fixe pour la commande explicite `!ai forget`.
    if ($bot->{_claude_pinned}) {
        delete $bot->{_claude_pinned}{$_}
            for grep { index($_, $persona_prefix) == 0 } keys %{ $bot->{_claude_pinned} };
    }
}


sub on_message_NICK {
    my ($self,$message,$hints) = @_;
    # Membership and moderation events belong to the installed transport.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_NICK', $message);
    my %hChannelsNicks = ();
    if (defined($mediabot->gethChannelNicks())) {
        %hChannelsNicks = %{$mediabot->gethChannelNicks()};
    }
    my ($old_nick,$new_nick) = @{$hints}{qw<old_nick new_nick>};
    Mediabot::ChannelCommands::retire_join_kick($mediabot, undef, $old_nick, $new_nick)
        if $mediabot->{_join_kicks} || $mediabot->{_pending_ban_writes};
    $mediabot->{fullop}->handle_nick($old_nick, $new_nick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('handle_nick');
    # mb599-B1: expose nick changes to the EventBus (network-wide event, no
    # channel field — same reality as mb582's NULL id_channel). nick = the
    # OLD nick, new_nick = the new one; is_self covers the bot's own rename.
    {
        my (undef, $sIdent_o, $sHost_o) = $mediabot->getMessageNickIdentHost($message);
        eval { $mediabot->observe_channel_event('nick',
            nick => $old_nick, new_nick => $new_nick,
            ident => $sIdent_o, host => $sHost_o,
            is_self => ($self->is_nick_me($old_nick) ? 1 : 0)); };
    }
    if ($self->is_nick_me($old_nick)) {
        $mediabot->{logger}->log(1,"* Your nick is now $new_nick");
        $self->_set_nick($new_nick);
    }
    else {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] * $old_nick is now known as $new_nick");
        }
    }
    # Track last seen on NICK change + purge Claude history for old nick
    {
        my ($sNick_n, $sIdent_n, $sHost_n) = $mediabot->getMessageNickIdentHost($message);
        Mediabot::AI::MetaRuntime::note_rename(
            $mediabot,$old_nick,$new_nick,$sIdent_n,$sHost_n);
        # mb377-B1: a NICK change preserves the IRC connection. Move any
        # authenticated session to the new live nickname so a later QUIT/PART/
        # KICK can close the correct session and clear persistent USER.auth.
        if ($mediabot->{auth} && $old_nick && $new_nick) {
            my $new_fullmask = $new_nick;
            $new_fullmask .= "!$sIdent_n" if defined($sIdent_n) && $sIdent_n ne '';
            $new_fullmask .= "\@$sHost_n" if defined($sHost_n) && $sHost_n ne '';

            my $renamed = eval {
                $mediabot->{auth}->rename_session(
                    $old_nick,
                    $new_nick,
                    hostmask => $new_fullmask,
                );
            };
            if ($@) {
                (my $err = $@) =~ s/\s+/ /g;
                $mediabot->{logger}->log(1,
                    "Auth session rename failed for $old_nick -> $new_nick: $err");
            }
            elsif ($renamed) {
                $mediabot->{logger}->log(3,
                    "Auth session renamed $old_nick -> $new_nick");
            }
        }

        # mb126-B2: purge Claude history/persona/activity for the old nick.
        purge_claude_session_for_nick($mediabot, $old_nick);
        eval { $mediabot->updateUserSeen(
            nick       => $old_nick,
            channel    => '',
            userhost   => "$sIdent_n\@$sHost_n",
            event_type => 'nick',
            new_nick   => $new_nick,
        ) } if $old_nick;
    }

    # MB1265: 366 will publish the buffered list, so a rename must also
    # update every occurrence in chunks already received, even on channels
    # with no published nicklist yet. Keep the existing exact-nick comparison.
    if (ref($mediabot->{hChannelsNicksTmp}) eq 'HASH') {
        for my $list (values %{$mediabot->{hChannelsNicksTmp}}) {
            next unless ref($list) eq 'ARRAY';
            for my $nick (@$list) {
                $nick = $new_nick if defined($nick) && $nick eq $old_nick;
            }
        }
    }

    # Change nick in %hChannelsNicks
    for my $sChannel (keys %hChannelsNicks) {
        # mb107-B2: guard contre canal dont la nicklist n'est pas un ARRAY
        next unless defined $hChannelsNicks{$sChannel}
                 && ref($hChannelsNicks{$sChannel}) eq 'ARRAY';
        my $index;
        for ($index=0;$index<=$#{$hChannelsNicks{$sChannel}};$index++ ) {
            my $currentNick = ${$hChannelsNicks{$sChannel}}[$index];
            if ( $currentNick eq $old_nick) {
                ${$hChannelsNicks{$sChannel}}[$index] = $new_nick;
                last;
            }
        }
    }
    $mediabot->sethChannelNicks(\%hChannelsNicks);
    # mb108-IMP3: Prometheus counter — nick changes
    $mediabot->{metrics}->inc('mediabot_nick_changes_total')
        if $mediabot->{metrics};
    $mediabot->logBotAction($message,"nick",$old_nick,undef,$new_nick);
}

sub on_message_QUIT {
    my ($self,$message,$hints) = @_;
    # Membership and moderation events belong to the installed transport.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_QUIT', $message);
    my %nick_channels;
    for my $lists (@{$mediabot}{qw(hChannelsNicks hChannelsNicksTmp)}) {
        next unless ref($lists) eq 'HASH';
        $nick_channels{lc $_} = 1 for keys %$lists;
    }
    my ($text) = @{$hints}{qw<text>};
    unless(defined($text)) { $text="";}
    my ($sNick,$sIdent,$sHost) = $mediabot->getMessageNickIdentHost($message);
    Mediabot::ChannelCommands::retire_join_kick($mediabot, undef, $sNick)
        if $mediabot->{_join_kicks} || $mediabot->{_pending_ban_writes};
    $mediabot->{fullop}->forget_op_candidate(undef, $sNick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('forget_op_candidate');
    $mediabot->{fullop}->forget_departed_op(undef, $sNick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('forget_departed_op');

    # NS1: detect netsplit QUIT — message matches "server1.net server2.net"
    # During a netsplit, dozens of QUITs arrive with this pattern.
    # Skip expensive DB operations (logBotAction, updateUserSeen) for these.
    my $is_netsplit = ($text =~ /^\S+\.\S+\s+\S+\.\S+$/);
    # mb599-B1: expose real quits to the EventBus. NEVER on netsplits — NS1
    # exists precisely to skip expensive work during splits, and spawning
    # external script processes by the dozen would be worse than the DB
    # writes NS1 already suppresses. message = quit reason.
    unless ($is_netsplit) {
        eval { $mediabot->observe_channel_event('quit',
            nick => $sNick, ident => $sIdent, host => $sHost,
            message => $text,
            is_self => ($self->is_nick_me($sNick) ? 1 : 0)); };
    }
    if ($is_netsplit) {
        $mediabot->{logger}->log(2, "NS1: netsplit QUIT suppressed for $sNick (msg: $text)");
        # NS5: do NOT purge Claude history on netsplit QUITs — user will rejoin
        # Only remove from in-memory nicklist (fast, no DB)
        for my $sChannel (keys %nick_channels) {
            $mediabot->channelNicksRemove($sChannel, $sNick);
        }
        # Track netsplit counter
        $mediabot->{_netsplit_quit_count} = ($mediabot->{_netsplit_quit_count} // 0) + 1;
        $mediabot->{metrics}->inc('mediabot_netsplit_quits_total')
            if $mediabot->{metrics};
        return;
    }

    # NS5/mb126-B2: only purge Claude history/persona/activity for genuine QUITs
    # (not netsplits). History uses raw nick; persona/activity use lc(nick).
    purge_claude_session_for_nick($mediabot, $sNick);
    if (defined($text) && ($text ne "")) {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] * Quits: $sNick ($sIdent\@$sHost) ($text)");
        }
        $mediabot->logBotAction($message,"quit",$sNick,undef,$text);
    }
    else {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] * Quits: $sNick ($sIdent\@$sHost) ()");
        }
        $mediabot->logBotAction($message,"quit",$sNick,undef,"");
    }
    # Track last seen on genuine QUIT
    eval { $mediabot->updateUserSeen(
        nick       => $sNick,
        channel    => '',
        userhost   => "$sIdent\@$sHost",
        event_type => 'quit',
        last_msg   => $text,
    ) };

    for my $sChannel (keys %nick_channels) {
        $mediabot->channelNicksRemove($sChannel,$sNick);
    }
    # Clear in-memory auth session on genuine QUIT
    eval { $mediabot->{auth}->logout($sNick) } if $mediabot->{auth};
}

sub on_message_PART {
    my ($self, $message, $hints) = @_;
    # Membership and moderation events belong to the installed transport.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_PART', $message);
    my ($target_name, $text) = @{$hints}{qw<target_name text>};
    unless (defined($text)) { $text = ""; }

    my ($sNick, $sIdent, $sHost) = $mediabot->getMessageNickIdentHost($message);
    Mediabot::ChannelCommands::retire_join_kick($mediabot, $target_name, $sNick eq $self->nick ? undef : $sNick)
        if $mediabot->{_join_kicks} || $mediabot->{_pending_ban_writes};
    $mediabot->{fullop}->forget_op_candidate($target_name, $sNick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('forget_op_candidate');
    $mediabot->{fullop}->forget_departed_op($target_name, $sNick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('forget_departed_op');
    my @tArgs = _irc_message_args($message);
    shift @tArgs;

    # mb529-B1: expose channel lifecycle to the EventBus (plugin bridge).
    eval { $mediabot->observe_channel_event('part',
        channel => $target_name, nick => $sNick, ident => $sIdent,
        host    => $sHost,
        message => (defined($tArgs[0]) && $tArgs[0] ne '' ? $tArgs[0] : ''),
        is_self => ($sNick eq $self->nick ? 1 : 0)); };

    # mb701-B: self-PART revokes the generation immediately.
    if ($sNick eq $self->nick) {
        eval { $mediabot->{fullop}->reset_channel($target_name) if $mediabot->{fullop}; };
        Mediabot::IRC::OutputRules::invalidate($mediabot, $target_name) if $mediabot->{_output_rules};
        eval { $mediabot->{wit_runtime_state}->mark_left($target_name) if $mediabot->{wit_runtime_state}; };
    }

    if (defined($tArgs[0]) && ($tArgs[0] ne "")) {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0, "[LIVE] <$target_name> * Parts: $sNick ($sIdent\@$sHost) (" . $tArgs[0] . ")");
        }
        $mediabot->logBotAction($message, "part", $sNick, $target_name, $tArgs[0]);
    }
    else {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0, "[LIVE] <$target_name> * Parts: $sNick ($sIdent\@$sHost)");
        }
        $mediabot->logBotAction($message, "part", $sNick, $target_name, "");
    }

    $mediabot->channelNicksRemove($target_name, $sNick);

    # Track last seen on PART
    eval { $mediabot->updateUserSeen(
        nick       => $sNick,
        channel    => $target_name,
        userhost   => "$sIdent\@$sHost",
        event_type => 'part',
        last_msg   => '',
    ) };

    # Clear in-memory auth session on PART (only for other nicks, not the bot itself)
    # mb128-B1: ne logout que si le user n'est plus present sur AUCUN canal partage
    # avec le bot. Avant ce fix, un user authentifie qui PART d'un seul canal
    # (parmi plusieurs partages avec le bot) etait logout globalement. Trop severe :
    # il reste sur l'IRC et possiblement sur d'autres canaux ou son auth est
    # legitime. NOTE: channelNicksRemove ci-dessus a deja retire le nick de
    # $target_name, donc on cherche le user dans les AUTRES canaux.
    if ($mediabot->{auth} && $sNick ne $self->nick) {
        my $still_present = 0;
        my $hn = eval { $mediabot->gethChannelNicks() };
        if (ref($hn) eq 'HASH') {
            my $lc_target = lc($sNick);
            OUTER: for my $chan (keys %$hn) {
                next unless ref($hn->{$chan}) eq 'ARRAY';
                for my $n (@{ $hn->{$chan} }) {
                    if (lc($n) eq $lc_target) {
                        $still_present = 1;
                        last OUTER;
                    }
                }
            }
        }
        unless ($still_present) {
            eval { $mediabot->{auth}->logout($sNick) };
        }
    }
    if ($sNick eq $self->nick && $mediabot->{metrics}) {
        $mediabot->{metrics}->set('mediabot_channel_joined', 0, { channel => $target_name });
        $mediabot->{metrics}->set('mediabot_current_channels',
            scalar(keys %{ $mediabot->{channels} || {} }));
    } elsif ($mediabot->{metrics}) {
        # mb109-IMP2: Prometheus counter — other nick parts
        $mediabot->{metrics}->inc('mediabot_parts_total', { channel => $target_name });
    }
}

# mb548-B1: end-to-end timing wrapper. Any PRIVMSG whose full processing
# exceeds one second logs its duration and origin at level 3 — the tool that
# turns "the first command lagged ten seconds" from a mystery into a log line
# naming the culprit path.
sub on_message_PRIVMSG {
    my ($self, $message, $hints) = @_;

    # Scope failed reconnects and confirmed guest misses to this dispatch,
    # including when a nested PRIVMSG interrupts the current one.
    local $mediabot->{_privmsg_db} = {};
    local $mediabot->{_unresolved_achievement};
    local $mediabot->{_hostmask_event} = { message => $message };
    my $want_547 = wantarray;
    my (@ret_547, $ret_547);
    my $t0_548 = [ Time::HiRes::gettimeofday() ];
    # MB1099: local scope keeps nested messages and later callbacks separate.
    local $mediabot->{_privmsg_received_at} =
        Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC());

    if (!defined $want_547) {
        _on_message_PRIVMSG_body($self, $message, $hints);
    }
    elsif ($want_547) {
        @ret_547 = _on_message_PRIVMSG_body($self, $message, $hints);
    }
    else {
        $ret_547 = _on_message_PRIVMSG_body($self, $message, $hints);
    }

    my $elapsed_548 = Time::HiRes::tv_interval($t0_548);
    # mb551-B1: full latency distribution, not just the slow tail.
    eval { $mediabot->{metrics}->observe('mediabot_privmsg_processing_seconds', $elapsed_548); };
    if ($elapsed_548 > 1.0) {
        my $who_548 = $hints ? ($hints->{prefix_nick} // '?') : '?';
        eval {
            $mediabot->{logger}->log(3,
                sprintf('SLOW PRIVMSG: processing took %.2fs (from %s)', $elapsed_548, $who_548));
        };
    }

    return unless defined $want_547;
    return $want_547 ? @ret_547 : $ret_547;
}

sub _on_message_PRIVMSG_body {
    my ($self, $message, $hints) = @_;

    my ($who, $where, $what) = @{$hints}{qw<prefix_nick targets text>};

    my $is_channel = _irc_target_is_channel($where);

    # mb644-B1: Net::Async::IRC exposes PRIVMSG text as wire bytes. Normalize
    # valid UTF-8 exactly once at the IRC/application boundary so command args,
    # DB text binds, Hailo and logs all see Perl characters. Invalid legacy
    # byte strings are deliberately preserved unchanged. Credential-bearing
    # private commands keep their historical byte representation so existing
    # password hashes/authentication semantics cannot change under this fix.
    $what = Mediabot::Helpers::decode_irc_text($what)
        if defined($what) && ($is_channel || !_private_message_is_sensitive($what));

    log_debug_args(
        'on_message_PRIVMSG',
        $message,
        redact_last_arg => ($is_channel ? 0 : 1),
    );

    my $followup_window = $is_channel && $mediabot->{_meta_ai_runtime}
        ? eval { Mediabot::AI::MetaRuntime::take_followup($mediabot,$who,$where,$what) } : undef;
    if ( $mediabot->isIgnored($message,$where,$who,$what)) {
        return undef;
    }
    $mediabot->{metrics}->inc('mediabot_privmsg_in_total') if $mediabot->{metrics};
    if ($is_channel) {
        # Message on channel
        # MB765: one channel-scoped exclusion barrier precedes every public
        # interaction hook. Declared automation, direct addresses to it and
        # exact external-bot commands therefore cannot feed achievements,
        # games, Wit/Quip, Spark/SparkAction, Hailo, responders or URL hooks.
        my $conversation_exclusion;
        eval {
            $mediabot->{conversation_exclusion} ||=
                Mediabot::AI::ConversationExclusion->new(
                    conf => $mediabot->{conf},
                );
            $conversation_exclusion =
                $mediabot->{conversation_exclusion}->classify_public_line(
                    channel  => $where,
                    nick     => $who,
                    bot_nick => $self->nick,
                    message  => $what,
                );
        };
        if ($@) {
            my $error = $@;
            $error =~ s/[\r\n\x00]+/ /g;
            $error = substr($error, 0, 200);
            $mediabot->{logger}->log(1,
                'Conversation exclusion error: ' . $error);
        }
        if (ref($conversation_exclusion) eq 'HASH'
            && $conversation_exclusion->{excluded}) {
            my $reason = $conversation_exclusion->{reason} // 'unknown';
            $reason = 'unknown'
                unless $reason =~ /\A(?:declared_bot|bot_address|bot_command)\z/;
            if ($mediabot->{metrics}) {
                $mediabot->{metrics}->inc(
                    'mediabot_channel_lines_in_total',
                    { channel => $where },
                );
                $mediabot->{metrics}->inc(
                    'mediabot_conversation_excluded_total',
                    { reason => $reason },
                );
            }
            if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE'))
                && $mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1) {
                $mediabot->{logger}->log(0,
                    "[LIVE] $where: <$who> $what");
            }
            $mediabot->{logger}->log(3,
                '[CONVERSATION_IGNORE] channel=' . $where
                . ' action=drop reason=' . $reason
                . ' nick=' . $who);
            return undef;
        }

        # Track last seen on public message
        # mb85-B1 / mb86-port: bloc updateUserSeen fermé avant deliverReminders
        eval { $mediabot->observe_public_word($message, $where, $who, $what,
            ($who eq $self->nick ? 1 : 0)); };

        {
            my ($sn,$si,$sh) = $mediabot->getMessageNickIdentHost($message);
            my $userhost = "$si\@$sh";
            eval { $mediabot->updateUserSeen(
                nick       => $sn,
                channel    => $where,
                userhost   => $userhost,
                event_type => 'message',
                last_msg   => $what,
            ) } if $sn;

            # mb646: bind the live IRC triplet to a durable achievement profile
            # BEFORE trivia/quotegame/command hooks can mutate progress. Exact
            # user@host follows nick changes; same nick accepts only compatible
            # ident/host changes; registered USER id is authoritative.
            my $achievement_identity_ready = 0;
            if ($sn && $mediabot->{achievements}
                && $mediabot->{achievements}->can('observe_identity')) {
                eval {
                    my $profile = $mediabot->{achievements}->observe_identity(
                        $sn, $where, $userhost, $message
                    );
                    $achievement_identity_ready = defined($profile) ? 1 : 0;
                };
                $mediabot->{_unresolved_achievement} = [$sn, $where] unless $achievement_identity_ready;
                if ($@) {
                    $mediabot->{logger}->log(1,
                        "achievements observe_identity error: $@");
                }
            }

            # mb656: a comeback candidate is consumed only after mb646 has
            # resolved the current live identity. This prevents a JOIN alone
            # from creating merit and prevents a stale nick record from being
            # attached to an unverified Achievement profile.
            if ($achievement_identity_ready
                && $mediabot->{achievements}
                && $mediabot->{achievements}->can('consume_comeback_candidate')) {
                eval {
                    $mediabot->{achievements}->consume_comeback_candidate(
                        $sn, $where
                    );
                };
                if ($@) {
                    $mediabot->{logger}->log(1,
                        "achievements comeback consume error: $@");
                }
            }
        }
        # F13: deliver pending reminders on every public channel message
        eval { Mediabot::UserCommands::deliverReminders($mediabot, $who, $where) };
        if ($@) { $mediabot->{logger}->log(1, "deliverReminders error: $@"); }
        # F38: check trivia answers on every public message — $@ distinct (mb85-B1)
        eval { Mediabot::UserCommands::checkTriviaAnswer($mediabot, $who, $where, $what) };
        if ($@) { $mediabot->{logger}->log(1, "checkTriviaAnswer error: $@"); }
        # mb117: check quotegame answers (same flow, very cheap if no active game)
        eval { Mediabot::UserCommands::checkQuotegameAnswer($mediabot, $who, $where, $what) };
        if ($@) { $mediabot->{logger}->log(1, "checkQuotegameAnswer error: $@"); }
        # mb115: hook achievements (msg-based) — limité par cache 5min en interne
        if ($mediabot->{achievements}) {
            # mb558-B1: enqueue only — the CHANNEL_LOG aggregations behind the
            # 48s calc incident now run from the achievements_check scheduler
            # task, never inside the PRIVMSG path.
            eval { $mediabot->{achievements}->queue_check($who, $where) };
            if ($@) { $mediabot->{logger}->log(1, "achievements queue_check error: $@"); }
        }
        if ($mediabot->{metrics}) {
            $mediabot->{metrics}->inc(
                'mediabot_channel_lines_in_total',
                { channel => $where }
            );
        }

        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] $where: <$who> $what");
        }
        
        my $line = defined($what) ? $what : '';
        $line =~ s/^\s+//;
        $line =~ s/\s+$//;

        # Ignore blank / whitespace-only IRC messages.
        # Without this guard, split() leaves $sCommand undefined and later
        # substr()/eq checks emit warnings in the daemon logs.
        return undef if $line eq '';

        # A single generic identity decision feeds every conversational lane.
        # The configured BOT_NICKS list supplements the bot's own live nick;
        # neither Spark nor Wit may promote known automation to a participant.
        my $from_conversation_bot =
            Mediabot::Spark::Identity::is_known_bot_nick(
                nick => $who,
                casemapping => $mediabot->{wit_runtime_state}
                    ? $mediabot->{wit_runtime_state}->casemapping : 'ascii',
                bot_nick => $self->nick,
                configured_bot_nicks =>
                    $mediabot->{conf}->get('main.BOT_NICKS'),
            );

        # MB720-E: one Hailo identity decision covers context, activity,
        # replies and learning. It extends the generic bot list with the live
        # bot nick, HAILO_IGNORE_NICKS and the historical SQL exclusions. IRC
        # echo-message can therefore never feed Mediabot's own RSS output back
        # into a channel brain.
        my $hailo_gate = !$from_conversation_bot && $mediabot->{loop} && $mediabot->{db}
            ? Mediabot::Hailo::ExclusionQueue::request($mediabot, $where, $who)
            : undef;
        my $from_hailo_ignored = $from_conversation_bot
            || (!$hailo_gate && ($mediabot->is_hailo_excluded_nick($who) // 1));

        # MB720-D: retain only a bounded, in-memory, payload-only context for
        # channels where Hailo is enabled. Commands and known bots never enter
        # the provider context, and no nick or channel name is sent with it.
        my $hailo_timeouts = {};
        my $hailo_line = $line;
        eval {
            Mediabot::Hailo::ExclusionQueue::when_allowed($mediabot, $hailo_gate, sub {
                my ($mediabot) = @_;
                $mediabot->hailo_observe_public_line(
                    channel  => $where,
                    text     => $hailo_line,
                    from_bot => $from_hailo_ignored,
                    _timeouts => $hailo_timeouts,
                );
            });
        };
        if ($@) {
            my $error = $@;
            $error =~ s/[\r\n\x00]+/ /g;
            $error = substr($error, 0, 200);
            $mediabot->{logger}->log(1, 'Hailo context observation error: ' . $error);
        }

        # Snapshot now. A delayed exclusion callback must not change Spark.
        my $spark_reads = { stop_on_chanset_timeout => 1, %$hailo_timeouts };
        my $mention = !$from_conversation_bot && Mediabot::IRC::CaseMapping::mentions_nick(
            $line, $self->nick, lc(eval { $self->isupport('CASEMAPPING') }
                // eval { $mediabot->{wit_runtime_state}->casemapping } // 'ascii')
        );
        # Treat an accepted implicit request like a direct address for ambient
        # cancellation, without manufacturing a nickname in the prompt.
        my $implicit = !$mention && !$from_conversation_bot
            && eval {
                ($followup_window
                    && substr($line,0,1) ne ($mediabot->{conf}->get('main.MAIN_PROG_CMD_CHAR') // '')
                    && Mediabot::AI::MetaRuntime::handle_followup(
                        $mediabot,$followup_window,$message,$who,$where,$line))
                || Mediabot::AI::MetaRuntime::handle_unaddressed(
                    $mediabot,$message,$who,$where,$line)
            };
        $mention ||= $implicit;
        eval {
            _spark_observe_public_line(
                $mediabot, $self->nick, $where, $who, $line,
                ($from_conversation_bot || $mention), $spark_reads,
            );
        };
        if ($@) {
            my $error = $@;
            $error =~ s/[\r\n\x00]+/ /g;
            $error = substr($error, 0, 240);
            $mediabot->{logger}->log(1, 'Spark public-line runtime error: ' . $error);
        }

        # mb700-G: +Wit remains explicit opt-in; MB732 shares this existing
        # asynchronous request budget and sender with +Quip. Both flags select
        # one mixed-tone request, never two independent conversational lanes.
        my ($wit_enabled, $quip_enabled) =
            Mediabot::Helpers::wit_quip_enabled($mediabot, $where, $spark_reads);
        if ($wit_enabled || $quip_enabled) {
            # A dedicated ignore list can exclude a game bot from context
            # without classifying it as a bot for every unrelated feature.
            my $wit_ignore_nicks = eval {
                $mediabot->{conf}->get('main.WIT_IGNORE_NICKS')
            };
            $wit_ignore_nicks = 'Coin'
                unless defined($wit_ignore_nicks) && !ref($wit_ignore_nicks);
            my $from_wit_ignored = $from_conversation_bot || $mention
                || Mediabot::Spark::Identity::is_known_bot_nick(
                    nick => $who,
                    casemapping => $mediabot->{wit_runtime_state}
                        ? $mediabot->{wit_runtime_state}->casemapping : 'ascii',
                    configured_bot_nicks => $wit_ignore_nicks,
                );
            eval {
                $mediabot->{wit_dryrun} ||= Mediabot::AI::ConversationDryRun->new(
                    runtime_state => $mediabot->{wit_runtime_state},
                    conf       => $mediabot->{conf},
                    loop_owner => $mediabot,
                );

                my $wit_request_generation;
                my $conversation_style = $quip_enabled ? ($wit_enabled ? 'mixed' : 'quip') : 'wit';

                $mediabot->{wit_dryrun}->handle_public_line(
                    enabled                 => 1,
                    style                   => $conversation_style,
                    addressed               => $mention,
                    context_blocked         => (($mediabot->{_meta_ai_runtime}
                        && $mediabot->{_meta_ai_runtime}->channel_inflight($where))
                        || ($quip_enabled && _conversation_busy($mediabot, $where))),
                    room_generation         => eval { $mediabot->{wit_runtime_state}->capture_generation($where) },
                    channel                 => $where,
                    nick                    => $who,
                    bot_nick                => $self->nick,
                    message                 => $line,
                    language                => Mediabot::Helpers::channel_lang($mediabot, $where, $spark_reads),
                    command_char            => $mediabot->{conf}->get('main.MAIN_PROG_CMD_CHAR'),
                    initial_trigger_enabled => $mediabot->{conf}->get('main.MAIN_PROG_INITIAL_TRIGGER'),
                    from_bot               => $from_wit_ignored,
                    on_observation          => sub {
                        my ($wit_summary) = @_;

                        # The event loop cannot process JOIN/PART/KICK between
                        # this synchronous callback and submit_dryrun(). Capture
                        # the exact channel generation only for an eligible line.
                        if (ref($wit_summary) eq 'HASH'
                            && ($wit_summary->{action} // '') eq 'consider') {
                            $wit_request_generation = eval {
                                $mediabot->{wit_runtime_state}->capture_generation($where)
                            };
                        }

                        my $wit_log = Mediabot::AI::ConversationObserver::format_dryrun_log(
                            $where, $wit_summary
                        );
                        $mediabot->{logger}->log(3, $wit_log) if defined $wit_log;
                    },
                    on_candidate            => sub {
                        my ($candidate) = @_;

                        # MB1909: check the required switches independently at
                        # candidate evaluation and again just before delivery.
                        # A denied Wit check already rules out mixed delivery.
                        my $wit_state_cb = sub {
                            return { enabled => 0 } if $mediabot->{_meta_ai_runtime}
                                && $mediabot->{_meta_ai_runtime}->channel_inflight($where);
                            # MB1910: reject obsolete work before a possible SQL wait.
                            # Recheck the live snapshot below after the switch reads.
                            my $generation = eval {
                                $mediabot->{wit_runtime_state}->capture_generation($where)
                            };
                            unless (defined($generation) && defined($wit_request_generation)
                                && $generation eq $wit_request_generation) {
                                $mediabot->{logger}->log(3, "Wit/Quip $where: inactive or stale IRC generation");
                                return { enabled => 0 };
                            }
                            return { enabled => 0 }
                                if $conversation_style ne 'wit' && _conversation_busy($mediabot, $where);

                            my $enabled_now = 1;
                            if ($conversation_style ne 'quip') {
                                $enabled_now = eval {
                                    Mediabot::Helpers::chanset_enabled(
                                        $mediabot, $where, 'Wit', default => 0
                                    );
                                } ? 1 : 0;
                            }
                            if ($enabled_now && $conversation_style ne 'wit') {
                                $enabled_now = eval {
                                    Mediabot::Helpers::chanset_enabled(
                                        $mediabot, $where, 'Quip', default => 0
                                    );
                                } ? 1 : 0;
                            }
                            if ($conversation_style ne 'wit') {
                                $enabled_now = 0 if _conversation_busy($mediabot, $where);
                                $enabled_now = 0 unless eval {
                                    $mediabot->{wit_dryrun}->room_current(
                                        $where, $candidate->{context_fingerprint}, $candidate->{context_started_at}
                                    );
                                };
                            }

                            my $runtime = eval {
                                $mediabot->{wit_runtime_state}->snapshot($where)
                            };
                            $runtime = {
                                runtime_active     => 0,
                                irc_connected      => 0,
                                channel_joined     => 0,
                                current_generation => 0,
                            } unless ref($runtime) eq 'HASH';

                            return {
                                enabled            => $enabled_now,
                                runtime_active     => $runtime->{runtime_active},
                                irc_connected      => $runtime->{irc_connected},
                                channel_joined     => $runtime->{channel_joined},
                                current_generation => $runtime->{current_generation},
                            };
                        };

                        my $state = eval { $wit_state_cb->() };
                        $state = {
                            enabled            => 0,
                            runtime_active     => 0,
                            irc_connected      => 0,
                            channel_joined     => 0,
                            current_generation => 0,
                        } unless ref($state) eq 'HASH';

                        my $emission = eval {
                            Mediabot::AI::ConversationEmission::evaluate_emission(
                                enabled            => $state->{enabled},
                                runtime_active     => $state->{runtime_active},
                                irc_connected      => $state->{irc_connected},
                                channel_joined     => $state->{channel_joined},
                                request_generation => $wit_request_generation,
                                current_generation => $state->{current_generation},
                                channel            => $where,
                                text               => $candidate->{text},
                            );
                        };
                        $emission = {
                            action => 'no_emit',
                            reason => 'runtime_guard_error',
                        } unless ref($emission) eq 'HASH';

                        my $emit_summary = Mediabot::AI::ConversationEmission::emission_summary(
                            $emission
                        ) || {
                            action => 'no_emit',
                            reason => 'invalid_emission_result',
                        };
                        my $emit_log = Mediabot::AI::ConversationEmission::format_emission_dryrun_log(
                            $where, $emit_summary
                        );
                        $mediabot->{logger}->log(3, $emit_log) if defined $emit_log;

                        # MB701-D-B wires the dedicated sender into the runtime,
                        # but deliberately leaves it disarmed. An authorized
                        # dry-run candidate therefore reaches the sender boundary
                        # and must stop at the independent kill switch.
                        if (($emit_summary->{action} // q{}) eq 'emit') {
                            $mediabot->{wit_sender} ||= Mediabot::AI::ConversationSender->new(
                                send_cb => sub {
                                    my ($channel, $text) = @_;
                                    return _wit_send_transport($mediabot, $channel, $text);
                                },
                            );

                            # MB701-D-C: synchronize the sender kill switch from
                            # config immediately before every delivery attempt.
                            # The key defaults to OFF and may be changed through
                            # Mediabot's normal config rehash path.
                            _wit_sync_sender_arm($mediabot, $mediabot->{wit_sender});

                            my $send_result = eval {
                                $mediabot->{wit_sender}->attempt_send(
                                    casemapping        => $mediabot->{wit_runtime_state}->casemapping,
                                    channel            => $where,
                                    text               => $candidate->{text},
                                    request_generation => $wit_request_generation,
                                    state_cb            => $wit_state_cb,
                                );
                            };
                            $send_result = {
                                action => 'no_send',
                                reason => 'sender_runtime_error',
                            } unless ref($send_result) eq 'HASH';

                            my $send_log = Mediabot::AI::ConversationSender::format_sender_log(
                                $where, $send_result
                            );
                            $mediabot->{logger}->log(3, $send_log) if defined $send_log;
                            if (($send_result->{action} // '') eq 'sent') {
                                eval { $mediabot->{wit_dryrun}->note_delivery($where, $candidate->{text}); };
                            }
                            if ($conversation_style ne 'wit') {
                                $mediabot->{logger}->log(3, '[QUIP_SEND] channel=' . $where
                                    . ' style=' . $conversation_style . ' action=' . $send_result->{action}
                                    . ' reason=' . $send_result->{reason});
                            }
                        }
                    },
                    on_result               => sub {
                        my ($ai_summary) = @_;
                        my $ai_log = Mediabot::AI::ConversationDryRun::format_ai_dryrun_log(
                            $where, $ai_summary
                        );
                        $mediabot->{logger}->log(3, $ai_log) if defined $ai_log;
                    },
                );
            };
            if ($@) {
                my $error = $@;
                $error =~ s/[\r\n\x00]+/ /g;
                $error = substr($error, 0, 240);
                $mediabot->{logger}->log(1, 'Wit/Quip runtime error: ' . $error);
            }
        }
        elsif ($mediabot->{wit_dryrun}) {
            eval { $mediabot->{wit_dryrun}->forget_room($where); };
        }

        return undef if $implicit;
        my ($sCommand,@tArgs) = split(/\s+/,$line);
        # Accept compact addresses without rewriting the original IRC line.
        if ($mention && $sCommand =~ /\A([^,:]+[,:])(.+)\z/) {
            my ($prefix,$word)=($1,$2);
            if ($self->casefold_name(substr($prefix,0,-1)) eq $self->nick_folded) {
                $sCommand=$prefix;
                unshift @tArgs,$word;
            }
        }
        # Compare addressed nicknames with the same CASEMAPPING as nick_folded.
        # Keep the original token and message intact for command args/AI input.
        my $sFoldedCommand = $self->casefold_name($sCommand // '');
        my $punctuated = @tArgs && (($sFoldedCommand eq $self->nick_folded . ":")
            || ($sFoldedCommand eq $self->nick_folded . ","));
        if (defined($sCommand) && substr($sCommand, 0, 1) eq $mediabot->{conf}->get('main.MAIN_PROG_CMD_CHAR')){
            $sCommand = substr($sCommand,1);
            $sCommand =~ tr/A-Z/a-z/;
            if (defined($sCommand) && ($sCommand ne "")) {
                $mediabot->mbCommandPublic($message,$where,$who,$BOTNICK_WASNOT_TRIGGERED,$sCommand,@tArgs);
            }
        }
        elsif (defined($sCommand) && $sCommand =~ /^\?([A-Za-z0-9_.\-]{1,64})$/ && !@tArgs) {
            # mb477: factoid quick recall — "?keyword" behaves like "!whatis keyword".
            # Only a bare "?word" (no extra args) triggers it, so normal text
            # containing a question mark is never captured. Reuses the whatis
            # handler, which is channel-gated by the +Factoids chanset.
            my $keyword = lc($1);
            $mediabot->mbCommandPublic($message,$where,$who,$BOTNICK_WASNOT_TRIGGERED,'whatis','__quiet__',$keyword);
        }
        elsif ($sFoldedCommand eq $self->nick_folded && @tArgs && !$bNickTriggerCommand
               && !$from_conversation_bot
               && Mediabot::AI::MetaRuntime::handle_bare($mediabot,$message,$who,$where,@tArgs)) {
            return undef;
        }
        elsif ((($sFoldedCommand eq $self->nick_folded) && @tArgs && $bNickTriggerCommand) || (($sFoldedCommand eq substr($self->nick_folded, 0, 1)) && (defined($mediabot->{conf}->get('main.MAIN_PROG_INITIAL_TRIGGER')) && $mediabot->{conf}->get('main.MAIN_PROG_INITIAL_TRIGGER')))) {
            my $botNickTriggered = (($sFoldedCommand eq $self->nick_folded) ? 1 : 0);
            return undef if $botNickTriggered && $from_conversation_bot;
            $sCommand = shift @tArgs;
            if (defined($sCommand) && ($sCommand ne "")) {
                $sCommand =~ tr/A-Z/a-z/ unless $botNickTriggered;
                # Keep the ingress veto through synchronous nick-command fallback.
                local $mediabot->{_hailo_ingress_gate} = $hailo_gate;
                local $mediabot->{_hailo_ingress_blocked} = $from_hailo_ignored;
                $mediabot->mbCommandPublic($message,$where,$who,$botNickTriggered,$sCommand,@tArgs);
            }
        }
        elsif ($punctuated
               && ($from_conversation_bot || Mediabot::AI::MetaRuntime::handle_punctuated(
                   $mediabot,$message,$who,$where,@tArgs))) {
            return undef if $from_conversation_bot;
        }
        # The bare prefix has already had its turn. For a mention elsewhere
        # keep the complete sentence, including names and punctuation.
        elsif ($mention && !$punctuated && (!@tArgs || $sFoldedCommand ne $self->nick_folded)
               && Mediabot::AI::MetaRuntime::handle_bare($mediabot,$message,$who,$where,split(/\s+/,$line))) {
            return undef;
        }
        elsif ( $what =~ /https?:\/\//i ) {
            # Single entry point for all URL types.
            # displayUrlTitle() handles routing internally:
            #   YouTube (watch/shorts/live/youtu.be) → chanset Youtube → YouTube Data API v3
            #   Instagram, Spotify                   → chanset UrlTitle
            #   Apple Music                          → chanset AppleMusic
            #   Generic pages                        → chanset UrlTitle → <title> scrape
            $mediabot->displayUrlTitle($message,$who,$where,$what);
        }
        else {
            # Shorthand belongs to ordinary channel text. A command argument,
            # URL preview, CTCP action or bot echo must not become a vote.
            unless ($from_conversation_bot || index($line, "\x01") >= 0) {
                my $ok = eval {
                    Mediabot::UserCommands::processKarma($mediabot, $who, $where, $line);
                    1;
                };
                $mediabot->{logger}->log(1, 'Karma shorthand processing failed') unless $ok;
            }
            # mb370-B1: enregistre le débit de conversation du canal (en mémoire)
            # pour piloter le taux de chatter HailoChatter adaptatif.
            Mediabot::Hailo::ExclusionQueue::when_allowed($mediabot, $hailo_gate, sub {
                my ($mediabot) = @_;
                $mediabot->hailo_record_activity($where)
                    unless $from_hailo_ignored;
            });
            my $luckyShot = rand(100);
            # Capture text before the ACTION logging path normalizes it.
            my $original = $what;
            my $decide = sub {
                my ($mediabot, $chance) = @_;
                my $what = $original;
                if ( $luckyShot >= $chance ) {
                    $mediabot->{logger}->log(4,"Found responder [$where] for $what with luckyShot : $luckyShot");
                    $mediabot->{logger}->log(4,"I have a lucky shot to answer for $what");
                    $mediabot->{logger}->log(4,"time : " . time . " getLastReponderTs() " . $mediabot->getLastReponderTs() . " delta " . (time - $mediabot->getLastReponderTs()));
                    $mediabot->scheduleResponder($message,$who,$where,$what,@tArgs);
                }
                # Exclusions apply only to Hailo, after the responder gets its turn.
                elsif ($from_hailo_ignored) {
                    return;
                }
                # A pending responder lookup can outlive a channel setting change.
                elsif (!eval { Mediabot::Helpers::chanset_enabled($mediabot, $where, 'Hailo', default => 0) }) {
                    return;
                }
                # Reuse the ingress decision after asynchronous exclusions.
                elsif ($mention) {
                    my $id_chanset_list = $mediabot->getIdChansetList("Hailo");
                    if (defined($id_chanset_list)) {
                        my $id_channel_set = $mediabot->getIdChannelSet($where,$id_chanset_list);
                        if (defined($id_channel_set)) {
                            unless ((substr($what, 0, 1) eq "!") || (substr($what, 0, 1) eq $mediabot->{conf}->get('main.MAIN_PROG_CMD_CHAR'))) {
                                # mb361-B1: a failed Hailo initialization must not
                                # crash this IRC callback. Skip the path cleanly.
                                my $hailo = $mediabot->get_hailo_runtime($where);
                                if ($hailo) {
                                    my $result = $mediabot->hailo_process_turn(
                                        channel => $where,
                                        speaker => $who,
                                        text    => $what,
                                        mode    => 'mention',
                                        brain   => $hailo,
                                        excluded => 0,
                                    );
                                    my $sAnswer = ref($result) eq 'HASH' ? $result->{candidate} : undef;
                                    if (defined($sAnswer) && ($sAnswer ne "")) {
                                        $mediabot->{logger}->log(4,
                                            'Hailo mention candidate queued for bounded post-edit');
                                        $mediabot->hailo_submit_candidate(
                                            channel   => $where,
                                            trigger   => $what,
                                            candidate => $sAnswer,
                                            mode      => 'mention',
                                        );
                                    }
                                }
                            }
                        }
                    }
                }
                elsif ( $mediabot->hailo_should_chatter($where) ) {
                    my $id_chanset_list = $mediabot->getIdChansetList("HailoChatter");
                    if (defined($id_chanset_list)) {
                        my $id_channel_set = $mediabot->getIdChannelSet($where,$id_chanset_list);
                        if (defined($id_channel_set)) {
                            unless ((substr($what, 0, 1) eq "!") || (substr($what, 0, 1) eq $mediabot->{conf}->get('main.MAIN_PROG_CMD_CHAR'))) {
                                # mb361-B1: unavailable Hailo is a disabled feature,
                                # not a fatal message-processing error.
                                my $hailo = $mediabot->get_hailo_runtime($where);
                                if ($hailo) {
                                    my $result = $mediabot->hailo_process_turn(
                                        channel => $where,
                                        speaker => $who,
                                        text    => $what,
                                        mode    => 'chatter',
                                        brain   => $hailo,
                                        excluded => 0,
                                    );
                                    my $sAnswer = ref($result) eq 'HASH' ? $result->{candidate} : undef;
                                    if (defined($sAnswer) && ($sAnswer ne "")) {
                                        $mediabot->{logger}->log(4,
                                            'Hailo chatter candidate queued for bounded post-edit');
                                        $mediabot->hailo_submit_candidate(
                                            channel   => $where,
                                            trigger   => $what,
                                            candidate => $sAnswer,
                                            mode      => 'chatter',
                                        );
                                    }
                                }
                            }
                        }
                    }
                }
                else {
                    my $id_chanset_list = $mediabot->getIdChansetList("Hailo");
                    if (defined($id_chanset_list)) {
                        my $id_channel_set = $mediabot->getIdChannelSet($where,$id_chanset_list);
                        if (defined($id_channel_set)) {
                            unless ((substr($what, 0, 1) eq "!") || (substr($what, 0, 1) eq $mediabot->{conf}->get('main.MAIN_PROG_CMD_CHAR'))) {
                                my $min_words = (defined($mediabot->{conf}->get('hailo.HAILO_LEARN_MIN_WORDS')) ? $mediabot->{conf}->get('hailo.HAILO_LEARN_MIN_WORDS') : 3);
                                my $max_words = (defined($mediabot->{conf}->get('hailo.HAILO_LEARN_MAX_WORDS')) ? $mediabot->{conf}->get('hailo.HAILO_LEARN_MAX_WORDS') : 20);
                                my $num;
                                $num++ while $what =~ /\S+/g;
                                if (($num >= $min_words) && ($num <= $max_words)) {
                                    # mb361-B1: learning is optional when the brain
                                    # could not be initialized. Keep the bot online.
                                    my $hailo = $mediabot->get_hailo_runtime($where);
                                    if ($hailo) {
                                        my $result = $mediabot->hailo_process_turn(
                                            channel => $where,
                                            speaker => $who,
                                            text    => $what,
                                            mode    => 'ambient',
                                            brain   => $hailo,
                                            excluded => 0,
                                        );
                                        $mediabot->{logger}->log(4,"learnt channel message from $who")
                                            if ref($result) eq 'HASH' && $result->{learned};
                                    }
                                }
                                else {
                                    $mediabot->{logger}->log(4,"word count is out of range to learn $what from $who");
                                }
                            }
                        }
                   }
               }
            };
            if ($mediabot->{loop} && $mediabot->{db}) {
                my $epoch = $mediabot->{_responder_epoch} // 0;
                Mediabot::ResponderQueue::enqueue($mediabot, $where, $what, sub {
                    my ($bot, $chance) = @_;
                    # A winning responder never waits for the Hailo worker.
                    return $decide->($bot, $chance) if $luckyShot >= $chance;
                    Mediabot::Hailo::ExclusionQueue::when_allowed($bot, $hailo_gate, sub {
                        my ($bot) = @_;
                        return unless ($bot->{_responder_epoch} // 0) == $epoch;
                        $decide->($bot, $chance);
                    });
                });
            } else {
                $decide->($mediabot, $mediabot->checkResponder($message,$who,$where,$what,@tArgs));
            }
        }
        if ((ord(substr($what,0,1)) == 1) && ($what =~ /^.ACTION /)) {
            $what =~ s/(.)/(ord($1) == 1) ? "" : $1/egs;
            $what =~ s/^ACTION //;
            $mediabot->logBotAction($message,"action",$who,$where,$what);
        }
        else {
            $mediabot->logBotAction($message,"public",$who,$where,$what);
        }
    }
    else {
        # Private-message diagnostics must never contain the payload. Hex is
        # reversible and previously exposed login passwords and passive-DCC
        # tokens at debug level 4.
        my $private_parse = parse_ctcp_payload($what);
        my $private_type  = $private_parse->{type} // 'unknown';
        $mediabot->{logger}->log(4, sprintf(
            "[PRIVATE_DEBUG] type=%s where='%s' who='%s' %s",
            $private_type,
            defined($where) ? $where : '?',
            defined($who)   ? $who   : '?',
            _private_payload_log_summary($what),
        ));

        # DCC/CTCP parser module path.
        #
        # Handles fragile CTCP/DCC payloads before the private command parser
        # can mistake raw DCC CHAT for a private command named "dcc":
        #   \x01CHAT\x01
        #   \x01DCC CHAT chat <ip_int> <port>\x01
        #   \x01DCC CHAT chat 0 0 <token>\x01
        #   CHAT chat <ip_int> <port>
        if (!$is_channel && defined($what)) {
            my $dcc_parse = $private_parse;

            if (is_ctcp_chat($dcc_parse)) {
                $mediabot->{logger}->log(2, "CTCP CHAT request from $who via Mediabot::DCC parser");
                $mediabot->_handle_ctcp_chat_request($message, $who);
                return undef;
            }

            if (is_dcc_chat($dcc_parse)) {
                my $ip_int = $dcc_parse->{ip_int};
                my $port   = $dcc_parse->{port};
                my $token  = $dcc_parse->{token};

                $mediabot->{logger}->log(
                    2,
                    "DCC CHAT request from $who via Mediabot::DCC parser ip=$ip_int port=$port"
                    . (defined($token) && $token ne '' ? " token_present=1" : "")
                );

                $mediabot->_handle_dcc_chat_request($message, $who, $ip_int, $port, $token);
                return undef;
            }
        }



        # Keep ordinary private-message visibility, but never log credential
        # commands. Match the first command token exactly so leading spaces and
        # aliases such as xlogin/identify cannot bypass the guard.
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            if (_private_message_is_sensitive($what)) {
                $mediabot->{logger}->log(
                    0,
                    "[LIVE] $where: <$who> " . _private_payload_log_summary($what)
                );
            }
            else {
                $mediabot->{logger}->log(0,"[LIVE] $where: <$who> $what");
            }
        }
        my $private_line = defined($what) ? $what : '';
        $private_line =~ s/^\s+//;
        $private_line =~ s/\s+$//;

        # Ignore blank / whitespace-only private IRC messages.
        return undef if $private_line eq '';

        my ($sCommand,@tArgs) = split(/\s+/,$private_line);
        $sCommand =~ tr/A-Z/a-z/;
        $mediabot->{logger}->log(4,"sCommands = $sCommand");
        if (defined($sCommand) && ($sCommand ne "")) {
            if ($sCommand =~ /restart/i) {
                    if ($MAIN_PROG_DAEMON) {
                        $mediabot->mbRestart($message,$who,($sFullParams));
                    }
                    else {
                        $mediabot->botNotice($who,"restart command can only be used in daemon mode (use --daemon to launch the bot)");
                    }
                }
                elsif ($sCommand =~ /jump/i) {
                    if ($MAIN_PROG_DAEMON) {
                        $mediabot->mbJump($message,$who,($sFullParams,$tArgs[0]));
                    }
                    else {
                        $mediabot->botNotice($who,"jump command can only be used in daemon mode (use --daemon to launch the bot)");
                    }
                }
                else {
                    $mediabot->mbCommandPrivate($message,$who,$sCommand,@tArgs);
                }
        }
    }
}

sub on_message_ctcp_CHAT {
    my ($self, $message, $hints) = @_;

    my $who = $hints->{prefix_nick}        // return;
    my $to  = ($hints->{targets} // [])->[0] // '';

    # Only handle CTCP CHAT directed to the bot, not a channel.
    return if _irc_target_is_channel($to);

    $mediabot->{logger}->log(2, "CTCP CHAT request from $who");

    $mediabot->_handle_ctcp_chat_request($message, $who);

    return undef;
}

sub on_message_ctcp_DCC {
    my ($self, $message, $hints) = @_;

    my $dcc_debug_hints = eval { $mediabot->{conf}->get('main.DCC_DEBUG_HINTS') } || 0;

    # High-level CTCP DCC diagnostics.
    # Disabled by default; enable main.DCC_DEBUG_HINTS=1 when debugging client payloads.
    if ($dcc_debug_hints) {
        my $who_dbg = (ref($hints) eq 'HASH' ? ($hints->{prefix_nick} // '?') : '?');
        $mediabot->{logger}->log(4, "[CTCP_DCC_DEBUG] handler called from $who_dbg");

        for my $k (sort keys %{ $hints || {} }) {
            my $v = $hints->{$k};
            my $description;

            if ($k eq 'prefix_nick') {
                $description = defined($v) ? $v : 'undef';
            }
            elsif ($k eq 'targets' && ref($v) eq 'ARRAY') {
                $description = '[' . join(',', @$v) . ']';
            }
            elsif (ref($v)) {
                $description = ref($v);
            }
            else {
                $description = _private_payload_log_summary($v);
            }

            $mediabot->{logger}->log(4, "[CTCP_DCC_DEBUG] hint $k=$description");
        }

        my $raw = eval { $message->as_string } // '';
        $mediabot->{logger}->log(
            4,
            "[CTCP_DCC_DEBUG] raw_message=" . _private_payload_log_summary($raw)
        );
    }

    my $who  = $hints->{prefix_nick}        // return;
    my $to   = ($hints->{targets} // [])->[0] // '';

    # Try both known hint key names — Net::Async::IRC version-dependent.
    # Parsing itself is centralized in Mediabot::DCC.
    my $args = $hints->{ctcp_args}
            // $hints->{text}
            // $hints->{ctcp_data}
            // '';

    # Only handle DCC CHAT directed to the bot (not to a channel)
    return if _irc_target_is_channel($to);

    my $dcc_parse = parse_dcc_payload($args);
    my $dcc_type = $dcc_parse->{type} // 'invalid';
    my $dcc_mode = $dcc_parse->{mode} // 'unknown';
    my $token_present = defined($dcc_parse->{token}) && $dcc_parse->{token} ne '' ? 1 : 0;

    $mediabot->{logger}->log(
        3,
        "CTCP DCC from $who: type=$dcc_type mode=$dcc_mode token_present=$token_present"
    );

    if (is_dcc_chat($dcc_parse)) {
        my $ip_int = $dcc_parse->{ip_int};
        my $port   = $dcc_parse->{port};
        my $token  = $dcc_parse->{token};

        $mediabot->{logger}->log(
            2,
            "CTCP DCC CHAT request from $who via Mediabot::DCC parser ip=$ip_int port=$port"
            . (defined($token) && $token ne '' ? " token_present=1" : "")
        );

        $mediabot->_handle_dcc_chat_request($message, $who, $ip_int, $port, $token);
    }
    else {
        $mediabot->{logger}->log(2, "DCC from $who: unhandled DCC type '$dcc_type' - ignored");
    }

    return undef;
}

sub on_message_TOPIC {
    my ($self,$message,$hints) = @_;
    # A retired transport cannot publish an event on the current session.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_TOPIC', $message);
    my ($target_name,$text) = @{$hints}{qw<target_name text>};
    my ($sNick,$sIdent,$sHost) = $mediabot->getMessageNickIdentHost($message);
    unless(defined($text)) { $text="";}

    # mb529-B1: expose channel lifecycle to the EventBus (plugin bridge).
    eval { $mediabot->observe_channel_event('topic',
        channel => $target_name, nick => $sNick, ident => $sIdent,
        host    => $sHost, topic => $text,
        is_self => ($sNick eq $self->nick ? 1 : 0)); };
    if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
        my $display_topic = Mediabot::IRC::Text::decode_irc_text($text);
        $mediabot->{logger}->log(0,"[LIVE] <$target_name> * $sNick changes topic to '$display_topic'");
    }
    $mediabot->logBotAction($message,"topic",$sNick,$target_name,$text);
}

sub on_message_LIST {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_message_LIST', $message);
    my ($target_name) = @{$hints}{qw<target_name>};
    $mediabot->{logger}->log(4,"on_message_LIST() $target_name");
}

sub on_message_RPL_NAMEREPLY {
    my ($self, $message, $hints) = @_;
    # Only the installed transport may contribute to or complete this snapshot.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_RPL_NAMEREPLY', $message);

    my @args = _irc_message_args($message);
    my ($target_name) = @{$hints}{qw<target_name>};

    return unless defined $target_name && $target_name ne '';
    return unless defined $args[3] && $args[3] ne '';

    my $names_blob = $args[3];

    # FULL01: strip exactly the live PREFIX characters learned from ISUPPORT,
    # including multi-prefix entries. Keep the legacy common set only as a
    # defensive fallback during an unusually early NAMES reply.
    my @tNicklist = $mediabot->{fullop}
        ? $mediabot->{fullop}->names_from_blob($names_blob)
        : do {
            $names_blob =~ s/[@+%&~]//g;
            grep { defined($_) && $_ ne '' } split(/\s+/, $names_blob);
        };

    my %tmp_nicklists = ();
    if (defined($mediabot->{hChannelsNicksTmp})) {
        %tmp_nicklists = %{ $mediabot->{hChannelsNicksTmp} };
    }

    push @{ $tmp_nicklists{$target_name} }, @tNicklist;
    %{ $mediabot->{hChannelsNicksTmp} } = %tmp_nicklists;

    $mediabot->sethChannelsNicksEndOnChan($target_name, 0);
    $mediabot->{logger}->log(4, "Buffered NAMES chunk for $target_name (" . scalar(@tNicklist) . " nicks)");
}

# Numeric 366 RPL_ENDOFNAMES
sub on_message_RPL_ENDOFNAMES {
    my ($self, $message, $hints) = @_;
    # Only the installed transport may contribute to or complete this snapshot.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});

    log_debug_args('on_message_RPL_ENDOFNAMES', $message);

    my @args = _irc_message_args($message);
    my $channel = $args[1] // '<unknown>';

    $mediabot->{logger}->log(4, "on_message_RPL_ENDOFNAMES() $channel");

    if (defined($channel) && $channel ne '' && $channel ne '<unknown>') {
        my %tmp_nicklists = ();
        if (defined($mediabot->{hChannelsNicksTmp})) {
            %tmp_nicklists = %{ $mediabot->{hChannelsNicksTmp} };
        }

        my @buffered = ();
        if (defined($tmp_nicklists{$channel})) {
            @buffered = @{ $tmp_nicklists{$channel} };
        }

        my %seen;
        my @deduped = grep { defined($_) && $_ ne '' && !$seen{$_}++ } @buffered;

        $mediabot->sethChannelsNicksOnChan($channel, @deduped);
        delete $tmp_nicklists{$channel};
        %{ $mediabot->{hChannelsNicksTmp} } = %tmp_nicklists;

        $mediabot->sethChannelsNicksEndOnChan($channel, 1);
        if ($mediabot->{metrics}) {
            $mediabot->{metrics}->set('mediabot_channel_nick_count',
                scalar(@deduped), { channel => $channel });
        }
        if ($mediabot->{fullop}) {
            eval { $mediabot->{fullop}->sweep_channel($channel, @deduped); };
            if ($@) {
                (my $err = $@) =~ s/\s+/ /g;
                $mediabot->{logger}->log(1,
                    "Fullop NAMES sweep failed on $channel: $err");
            }
        }
        $mediabot->{logger}->log(4, "Finalized NAMES for $channel (" . scalar(@deduped) . " unique nicks)");
    }
}

sub on_message_WHO {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_message_WHO', $message);
    my ($target_name) = @{$hints}{qw<target_name>};
    $mediabot->{logger}->log(3,"on_message_WHO() $target_name");
}

sub on_message_WHOIS {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_message_WHOIS', $message);
    $mediabot->{logger}->log(4, "on_message_WHOIS() prefix=" . ($message->prefix // "?") . " command=" . ($message->command // "?"));
    my ($target_name) = @{$hints}{qw<target_name>};
    $mediabot->{logger}->log(3,"on_message_WHOIS() $target_name");
}

sub on_message_WHOWAS {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_message_WHOWAS', $message);
    my ($target_name) = @{$hints}{qw<target_name>};
    $mediabot->{logger}->log(3,"on_message_WHOWAS() $target_name");
}
                
sub on_message_JOIN {
    my ($self,$message,$hints) = @_;
    # Membership and moderation events belong to the installed transport.
    # Recheck after callbacks that can replace the connection mid-JOIN.
    my $current = sub {
        return ref($self) && ref($mediabot->{irc})
            && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});
    };
    return unless $current->();

    log_debug_args('on_message_JOIN', $message);
    my %hChannelsNicks = ();
    if (defined($mediabot->gethChannelNicks())) {
        %hChannelsNicks = %{$mediabot->gethChannelNicks()};
    }
    my ($target_name) = @{$hints}{qw<target_name>};
    my ($sNick,$sIdent,$sHost) = $mediabot->getMessageNickIdentHost($message);
    Mediabot::ChannelCommands::retire_join_kick($mediabot, $target_name, $sNick eq $self->nick ? undef : $sNick)
        if $mediabot->{_join_kicks} || $mediabot->{_pending_ban_writes};
    $mediabot->{fullop}->forget_op_candidate($target_name, $sNick)
        if $mediabot->{fullop} && $mediabot->{fullop}->can('forget_op_candidate');
    my $is_self = 0;
    if ( $sNick eq $self->nick ) {
        eval { $mediabot->{fullop}->reset_channel($target_name) if $mediabot->{fullop}; };
        $is_self = 1;
        # A new membership starts with no old NAMES data. Until this JOIN's
        # nicklist arrives, stale entries must not authorize shorthand votes.
        my $channel_key = lc $target_name;
        for my $lists (@{$mediabot}{qw(hChannelsNicks hChannelsNicksTmp)}) {
            next unless ref($lists) eq 'HASH';
            delete $lists->{$_} for grep { lc($_) eq $channel_key } keys %$lists;
        }
        # Deferred JOIN observers bind to the membership established here.
        eval { $mediabot->{wit_runtime_state}->mark_joined($target_name) if $mediabot->{wit_runtime_state}; };
        Mediabot::IRC::OutputRules::warm($mediabot, $target_name) if $mediabot->{_output_rules_pid};
    }

    # mb529-B1: expose channel lifecycle to the EventBus (plugin bridge).
    # Eval-guarded: an observer failure must never break core JOIN handling.
    eval { $mediabot->observe_channel_event('join',
        channel => $target_name, nick => $sNick, ident => $sIdent,
        host    => $sHost, is_self => $is_self); };

    return unless $current->();
    if ($is_self) {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] * Now talking in $target_name");
        }
        if ($mediabot->{metrics}) {
            $mediabot->{metrics}->set('mediabot_channel_joined', 1, { channel => $target_name });
            $mediabot->{metrics}->set('mediabot_current_channels',
                scalar(keys %{ $mediabot->{channels} || {} }));
        }

        # mb673: channel-scoped `update now` completion is emitted only once
        # the restarted bot has actually rejoined the command channel.
        eval {
            require Mediabot::Update;
            Mediabot::Update::update_completion_on_join($mediabot, $target_name);
        };
        $mediabot->{logger}->log(1, "update completion JOIN hook error: $@") if $@;
        return unless $current->();
        eval { $mediabot->{fullop}->activate_channel($target_name) if $mediabot->{fullop}; };
        if ($@) {
            (my $err = $@) =~ s/\s+/ /g;
            $mediabot->{logger}->log(1,
                "Fullop activation after self JOIN failed on $target_name: $err");
        }
    }
    else {
        if (defined($mediabot->{conf}->get('main.MAIN_PROG_LIVE')) && ($mediabot->{conf}->get('main.MAIN_PROG_LIVE') == 1)) {
            $mediabot->{logger}->log(0,"[LIVE] <$target_name> * Joins $sNick ($sIdent\@$sHost)");
        }
        # mb656: sample USER_SEEN before the JOIN upsert refreshes seen_at.
        # This only records a transient candidate; it does not create/touch an
        # Achievement profile until the user later speaks.
        if ($mediabot->{achievements}
            && $mediabot->{achievements}->can('note_comeback_candidate')) {
            eval {
                $mediabot->{achievements}->note_comeback_candidate(
                    $sNick, "$sIdent\@$sHost"
                );
            };
            if ($@) {
                $mediabot->{logger}->log(1,
                    "achievements comeback candidate error: $@");
            }
        }

        return unless $current->();
        # Enforce active ChannelBans on JOIN: MODE +b + KICK if mask matches.
        # Resolve this once before membership modes, welcome messages and Fullop.
        my $join_is_banned = 0;
        if ($mediabot->{channel_ban} && (!length($sIdent // '') || !length($sHost // ''))) {
            $join_is_banned = 1;
        } elsif ($mediabot->{channel_ban}) {
            my $chan_obj = $mediabot->{channels}{lc $target_name};
            my $id_channel = eval { $chan_obj->get_id } // 0;
            if (!$id_channel) {
                $join_is_banned = 1;
            } else {
                my $raw_hostmask = "$sNick!$sIdent\@$sHost";
                my $ban = eval {
                    $mediabot->{channel_ban}->active_ban_for_join($id_channel, $raw_hostmask);
                };
                if ($@) {
                    # A failed lookup cannot authorize an automatic +o.
                    $join_is_banned = 1;
                    $mediabot->{logger}->log(1, "ChannelBan: JOIN lookup unavailable on $target_name, deferring Fullop");
                } elsif ($ban) {
                    $join_is_banned = 1;
                    return unless $current->();
                    Mediabot::ChannelCommands::enforce_join_ban($mediabot, $target_name, $sNick, $ban);
                }
            }
        }

        return unless $current->();
        my ($op_write, $welcome_failed);
        unless ($join_is_banned) {
            # MODE may already be on the wire when the welcome throws.
            # Preserve JOIN bookkeeping without issuing another automatic op.
            local $@;
            unless (eval { $mediabot->userOnJoin($message,$target_name,$sNick, \$op_write, $current); 1 }) {
                $welcome_failed = 1;
                $mediabot->{logger}->log(1, 'JOIN welcome failed') if $mediabot->{logger};
            }
        }

        return unless $current->();
        # Track last seen on JOIN
        eval { $mediabot->updateUserSeen(
            nick       => $sNick,
            channel    => $target_name,
            userhost   => "$sIdent\@$sHost",
            event_type => 'join',
        ) };

        return unless $current->();
        # mb474: deliver pending reminders/tells on JOIN, not only when the
        # target speaks. Before this, `!remind <nick> <msg>` (which doubles as
        # a "tell") only fired when the recipient talked on this channel; a nick
        # who rejoined and read silently never got the message. Delivery is
        # per-channel and idempotent (rows are marked delivered), so firing here
        # AND on message causes no double delivery.
        eval { Mediabot::UserCommands::deliverReminders($mediabot, $sNick, $target_name, 'join') };
        if ($@) { $mediabot->{logger}->log(1, "deliverReminders on JOIN error: $@"); }

        # A queued membership +o covers only this JOIN. A refused write
        # can still fall back to Fullop. Never infer server-side op status.
        return unless $current->();
        my $op_submitted = ref($op_write) && eval { $op_write->isa('Future') }
            ? (!$op_write->is_ready || $op_write->is_done) : $op_write;
        if ($mediabot->{fullop} && !$join_is_banned && !$welcome_failed && !$op_submitted) {
            eval { $mediabot->{fullop}->handle_join($target_name, $sNick); };
            if ($@) {
                (my $err = $@) =~ s/\s+/ /g;
                $mediabot->{logger}->log(1,
                    "Fullop JOIN op failed on $target_name for $sNick: $err");
            }
        }

        return unless $current->();
        push @{$hChannelsNicks{$target_name}}, $sNick;
        # MB1265: preserve JOINs observed during an in-progress NAMES reply.
        # Match channel spelling as channelNicksRemove does; do not create a
        # pending list when no NAMES chunks are being collected.
        if (ref($mediabot->{hChannelsNicksTmp}) eq 'HASH') {
            for my $channel (keys %{$mediabot->{hChannelsNicksTmp}}) {
                next unless lc($channel) eq lc($target_name);
                my $list = $mediabot->{hChannelsNicksTmp}{$channel};
                push @$list, $sNick if ref($list) eq 'ARRAY';
            }
        }
        $mediabot->sethChannelNicks(\%hChannelsNicks);
        # mb109-IMP2: Prometheus counter — other nick joins
        $mediabot->{metrics}->inc('mediabot_joins_total', { channel => $target_name })
            if $mediabot->{metrics};
    }
    return unless $current->();
    $mediabot->logBotAction($message,"join",$sNick,$target_name,"");
}
        
sub on_message_001 {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_message_001', $message);
    my ($text) = @{$hints}{qw<text>};
    $mediabot->{logger}->log(4,"001 $text");
}
        
sub on_message_002 {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_message_002', $message);
    my ($text) = @{$hints}{qw<text>};
    $mediabot->{logger}->log(4,"002 $text");
}
        
sub on_message_003 {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_message_003', $message);
    my ($text) = @{$hints}{qw<text>};
    $mediabot->{logger}->log(4,"003 $text");
}
        
# Numeric 004 - Server version/info
sub on_message_004 {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_004', $message);
    my @args = _irc_message_args($message);
    my $server = $args[0] // '<unknown>';
    my $version = $args[1] // '<unknown>';
    my $user_modes = $args[2] // '';
    my $chan_modes = $args[3] // '';
    $mediabot->{logger}->log(4, "004 server=$server version=$version user_modes=$user_modes chan_modes=$chan_modes");
}
        
# Numeric 005 - ISUPPORT
sub on_message_005 {
    my ($self, $message, $hints) = @_;
    # Negotiated observations belong only to the installed transport.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});
    log_debug_args('on_message_005', $message);
    my @args = _irc_message_args($message);
    shift @args; # Remove nickname (first arg)
    my $features = join(" ", @args);
    # Pending ban writes were keyed under the previous identity rules.
    # Process transitions in order, even if a later token restores the old rule.
    for my $token (@args) {
        next unless defined $token;
        if ($token =~ /\A-NETWORK\z/i) {
            delete @{$mediabot}{qw(_join_kicks _pending_ban_writes _join_kick_network)};
            ++$mediabot->{_ban_identity_epoch};
            next;
        }
        if ($token =~ /\ANETWORK=(\S+)\z/i) {
            my $network = lc $1;
            my $previous = $mediabot->{_join_kick_network}
                // eval { $mediabot->{conf}->get('connection.CONN_SERVER_NETWORK') }
                // '';
            if (lc($previous) ne $network) {
                delete @{$mediabot}{qw(_join_kicks _pending_ban_writes)};
                ++$mediabot->{_ban_identity_epoch};
            }
            $mediabot->{_join_kick_network} = $network;
            next;
        }
        my $mapping = $token =~ /\A-CASEMAPPING\z/i ? 'rfc1459'
            : $token =~ /\ACASEMAPPING=(ascii|strict-rfc1459|rfc1459)\z/i ? lc($1)
            : next;
        if (($mediabot->{_join_kick_mapping} // 'rfc1459') ne $mapping) {
            delete @{$mediabot}{qw(_join_kicks _pending_ban_writes)};
            ++$mediabot->{_ban_identity_epoch};
        }
        $mediabot->{_join_kick_mapping} = $mapping;
    }
    $mediabot->{logger}->log(4, "005 $features");
    eval {
        $mediabot->{wit_runtime_state}->update_isupport(@args)
            if $mediabot->{wit_runtime_state};
    };
    $mediabot->{logger}->log(1, 'Conversation runtime ISUPPORT parse failed') if $@;
    eval { $mediabot->{fullop}->update_isupport(@args) if $mediabot->{fullop}; };
    if ($@) {
        (my $err = $@) =~ s/\s+/ /g;
        $mediabot->{logger}->log(1, "Fullop ISUPPORT parse failed: $err");
    }
}

# Numeric 324 - current channel modes.  This seeds parameter-bearing state
# (keys, limits, redirects, throttles) so an unauthorized removal can be
# restored with the previous value rather than guessed.
sub on_message_RPL_CHANNELMODEIS {
    my ($self, $message, $hints) = @_;
    # Negotiated observations belong only to the installed transport.
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});
    log_debug_args('on_message_RPL_CHANNELMODEIS', $message);
    my @args = _irc_message_args($message);
    my $channel = $args[1] // '';
    my $modes   = $args[2] // '';
    my @params  = @args > 3 ? @args[3 .. $#args] : ();
    return unless _irc_target_is_channel($channel) && $modes ne '';
    eval {
        $mediabot->{fullop}->remember_channel_modes($channel, $modes, @params)
            if $mediabot->{fullop};
    };
    if ($@) {
        (my $err = $@) =~ s/\s+/ /g;
        $mediabot->{logger}->log(1,
            "Fullop channel-mode snapshot failed on $channel: $err");
    }
}

# mb543-B1: LUSERS numerics -> network gauges. Thin, eval-guarded handlers;
# all parsing lives in Mediabot::update_network_metrics_from_numeric.
sub _on_lusers_numeric {
    my ($numeric, $message, $hints) = @_;
    my ($text) = @{$hints}{qw<text>};
    my @args = _irc_message_args($message);
    shift @args;  # own nick
    eval { $mediabot->update_network_metrics_from_numeric($numeric, \@args, $text); };
}
sub on_message_251 { my ($self,$message,$hints) = @_; _on_lusers_numeric('251', $message, $hints); }
sub on_message_252 { my ($self,$message,$hints) = @_; _on_lusers_numeric('252', $message, $hints); }
sub on_message_253 { my ($self,$message,$hints) = @_; _on_lusers_numeric('253', $message, $hints); }
sub on_message_254 { my ($self,$message,$hints) = @_; _on_lusers_numeric('254', $message, $hints); }
sub on_message_255 { my ($self,$message,$hints) = @_; _on_lusers_numeric('255', $message, $hints); }
sub on_message_265 { my ($self,$message,$hints) = @_; _on_lusers_numeric('265', $message, $hints); }
sub on_message_266 { my ($self,$message,$hints) = @_; _on_lusers_numeric('266', $message, $hints); }
        
sub on_motd {
    my ($self,$message,$hints) = @_;
    log_debug_args('on_motd', $message);
    my @motd_lines = @{$hints}{qw<motd>};
    foreach my $line (@{$motd_lines[0]}) {
        $mediabot->{logger}->log(4,"-motd- $line");
    }
}
    
# A nick can be reused immediately after reconnect. Reject replies from
# the previous socket before any Partyline, XAuth or user lookup dispatch.
sub _current_whois_transport {
    my ($source) = @_;
    return ref($source) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($source) == Scalar::Util::refaddr($mediabot->{irc});
}

# MB838: explicit numeric hooks also work through Net::Async::IRC's named
# Protocol::IRC dispatch. Keep all account proof parsing in the controller.
sub on_message_RPL_WHOISACCOUNT {
    my ($self,$message,$hints)=@_;
    return unless _current_whois_transport($self);
    eval { $mediabot->xauth->numeric($self,'330',$message->prefix,[_irc_message_args($message)]); };
}
sub on_message_221 {
    my ($self,$message,$hints)=@_;
    eval { $mediabot->xauth->numeric($self,'221',$message->prefix,[_irc_message_args($message)]); };
}

sub on_message_RPL_WHOISUSER {
    my ($self,$message,$hints) = @_;
    return unless _current_whois_transport($self);
    log_debug_args('on_message_RPL_WHOISUSER', $message);
    my $xauth_reply=eval { $mediabot->xauth->numeric($self,'311',$message->prefix,[_irc_message_args($message)]); };
    my $whois_ref = $mediabot->getWhoisVar();
    my %WHOIS_VARS = (ref($whois_ref) eq 'HASH') ? %{$whois_ref} : ();
    my @tArgs = _irc_message_args($message);
    my $sHostname = $tArgs[3];
    my ($target_name,$ident,$host,$flags,$realname) = @{$hints}{qw<target_name ident host flags realname>};
    $mediabot->{logger}->log(2,"$target_name is $ident\@$sHostname $flags $realname");
    # B1/A1: route to Partyline if .whois was issued from a session
    _partyline_whois_write($target_name, "[311] $target_name $ident\@$sHostname * :$realname");
    # MB838: an owned self-probe must not replay stale user-auth/ban callbacks.
    # Partyline visibility above remains available; unrelated WHOIS retains its
    # normal dispatch below. No Mediabot user-session or SQL auth mutation.
    return if $xauth_reply;
    Mediabot::Partyline::Commands::ban_whois_reply($mediabot, $self, 311, @tArgs)
        if $mediabot->{_partyline_ban};
    if (defined($WHOIS_VARS{'nick'}) && defined($WHOIS_VARS{'sub'})) {
        if (my $request = Mediabot::Helpers::take_user_whois($mediabot, $self, $tArgs[0], $target_name)) {
            Mediabot::Helpers::handle_user_whois(
                $mediabot, $request, $target_name, "$ident\@$sHostname");
        }
        elsif ($WHOIS_VARS{'nick'} ne $target_name) {
            return; # Other consumers keep their exact target match.
        }
        elsif ($WHOIS_VARS{'sub'} eq "mbWhereis") {
                $mediabot->{logger}->log(4,"WHOIS mbWhereis");

                # MB316: capture the request context before starting the
                # asynchronous DNS/API lookup. WHOIS_VARS is shared mutable state
                # and may be replaced by a later WHOIS command before the callback.
                my $whereis_caller = $WHOIS_VARS{'caller'} // '';
                my $whereis_nick   = $WHOIS_VARS{'nick'}   // $target_name;
                my $reply_target   = defined($WHOIS_VARS{'channel'})
                                  && $WHOIS_VARS{'channel'} ne ''
                    ? $WHOIS_VARS{'channel'}
                    : $whereis_caller;

                if (defined($reply_target) && $reply_target ne '') {
                    my $binding = capture_delivery_context($mediabot, $reply_target);
                    $mediabot->whereis_async(
                        $sHostname,
                        sub {
                            my ($country) = @_;
                            return unless delivery_context_current($mediabot, $binding);
                            $country = 'N/A'
                                unless defined($country)
                                    && !ref($country)
                                    && $country ne '';

                            $mediabot->botPrivmsg(
                                $reply_target,
                                "($whereis_caller whereis $whereis_nick) Country : $country"
                            );
                        },
                    );
                }
                else {
                    $mediabot->{logger}->log(1,
                        "WHOIS mbWhereis: no reply target for $target_name");
                }
            }
        elsif ($WHOIS_VARS{'sub'} eq "statPartyline") {
               $mediabot->{logger}->log(4, "WHOIS statPartyline");

               my $fd = $WHOIS_VARS{'caller'};
               my $stream = $mediabot->{partyline}->{streams}{$fd};
               unless ($stream) {
                   $mediabot->{logger}->log(1, "statPartyline: stream $fd not found");
                   return;
               }

               my @args = _irc_message_args($message);
               my $channels_str = $args[2] // "";

               my %joined = map { $_ => 1 } grep { /^#/ } split /\s+/, $channels_str;

               my $txt = "Mediabot channel status:\n";
               foreach my $chan (sort keys %{ $mediabot->{channels} }) {
                   if ($joined{$chan}) {
                       $txt .= " - $chan : joined\n";
                   } else {
                       $txt .= " - $chan : not joined\n";
                   }
               }
               $stream->write($txt);
           }
    }
}

sub on_message_ERROR {
    my ($self, $message, $hints) = @_;
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});
    eval { $mediabot->xauth->reset; };
    $mediabot->{auth}->retire_irc_sessions if $mediabot->{auth};
    log_debug_args('on_message_ERROR', $message);
    my @error_args = _irc_message_args($message);
    my $err_msg = @error_args ? join(" ", @error_args) : 'IRC connection closed';
    $mediabot->{logger}->log(0, "ERROR from server: $err_msg");
    eval { $mediabot->{wit_runtime_state}->mark_disconnected() if $mediabot->{wit_runtime_state}; };

    if ($mediabot->getQuit()) {
        $mediabot->clean_and_exit($mediabot->getShutdownExitCode());
        return;
    }

    # Do NOT call $loop->stop here.
    # Stopping the loop from a callback kills the main $loop->run,
    # which terminates the process (and the Partyline) entirely.
    # on_timer_tick detects is_connected=false and schedules reconnect()
    # via IO::Async::Timer::Countdown - let it handle this.
    $mediabot->setServer(undef);

    if ($mediabot->{metrics}) {
        $mediabot->{metrics}->set('mediabot_irc_connected', 0);
        $mediabot->{metrics}->inc('mediabot_irc_reconnect_total');
    }

    $mediabot->{logger}->log(0, "on_message_ERROR: IRC connection lost - on_timer_tick will reconnect");
}

sub on_message_KILL {
    my ($self, $message, $hints) = @_;
    return unless ref($self) && ref($mediabot->{irc})
        && Scalar::Util::refaddr($self) == Scalar::Util::refaddr($mediabot->{irc});
    eval { $mediabot->xauth->reset; };
    $mediabot->{auth}->retire_irc_sessions if $mediabot->{auth};
    log_debug_args('on_message_KILL', $message);
    my @kill_args = _irc_message_args($message);
    my ($killer, $victim, $reason) = @kill_args;
    $mediabot->{logger}->log(0, "Killed by $killer: $reason - will reconnect.");
    eval { $mediabot->{wit_runtime_state}->mark_disconnected() if $mediabot->{wit_runtime_state}; };

    if ($mediabot->getQuit()) {
        $mediabot->clean_and_exit($mediabot->getShutdownExitCode());
        return;
    }

    # Same as on_message_ERROR: do NOT call $loop->stop.
    # on_timer_tick will detect is_connected=false and schedule reconnect().
    $mediabot->setServer(undef);
    $mediabot->{logger}->log(0, "on_message_KILL: IRC connection lost - on_timer_tick will reconnect");
}

sub on_message_SERVER {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_SERVER', $message);
    my @srv_args = _irc_message_args($message);
    $mediabot->{logger}->log(1, "SERVER message: " . join(" ", @srv_args));
}

# Numeric 332 RPL_TOPIC
sub on_message_RPL_TOPIC {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_TOPIC', $message);
    my @args = _irc_message_args($message);
    my $channel = $args[1] // '<unknown>';
    my $topic = Mediabot::IRC::Text::decode_irc_text($args[2] // '<none>');
    $mediabot->{logger}->log(1, "Topic for $channel: $topic");
}

# Numeric 333 RPL_TOPICWHOTIME
sub on_message_RPL_TOPICWHOTIME {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_TOPICWHOTIME', $message);
    my @args = _irc_message_args($message);
    my $channel = $args[1] // '<unknown>';
    my $setter  = $args[2] // '<unknown>';
    my $ts      = $args[3] // time;
    my $time    = scalar localtime($ts);
    $mediabot->{logger}->log(1, "Topic for $channel set by $setter on $time");
}

sub on_message_RPL_LIST {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_LIST', $message);
    my @list_args = _irc_message_args($message);
    # RPL_LIST normally includes the recipient before the channel.
    shift @list_args if @list_args >= 4;
    my ($chan, $users, $topic) = @list_args;
    $topic = Mediabot::IRC::Text::decode_irc_text($topic // '');
    $mediabot->{logger}->log(2, "Channel $chan ($users users): $topic");
}

sub on_message_RPL_LISTEND {
    $mediabot->{logger}->log(4, "End of channel list.");
}

sub on_message_RPL_WHOREPLY {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_WHOREPLY', $message);

    my @who_args = _irc_message_args($message);
    if ($mediabot->{fullop} && $mediabot->{irc} && $self == $mediabot->{irc}) {
        $mediabot->{fullop}->op_who_numeric($self, 352, @who_args);
    }

    # WHO replies can be very noisy during joins/reconnects. They are useful
    # when debugging presence/userhost state, but not at DEBUG2. Also avoid
    # logging a useless "WHO reply:" line when the IRC library exposes no
    # parsed args for this numeric.
    if (@who_args) {
        $mediabot->{logger}->log(4, "WHO reply: " . join(" ", @who_args));
    }
    else {
        $mediabot->{logger}->log(5, "WHO reply received without parsed args.");
    }
}

sub on_message_RPL_ENDOFWHO {
    my ($self, $message) = @_;
    if ($mediabot->{fullop} && $mediabot->{irc} && $self == $mediabot->{irc}) {
        $mediabot->{fullop}->op_who_numeric($self, 315, _irc_message_args($message));
    }
    # End-of-WHO is routine IRC noise; keep it out of DEBUG2.
    $mediabot->{logger}->log(4, "End of WHO list.");
}


# ---------------------------------------------------------------------------
# _partyline_whois_clear() — internal
# Clear pending Partyline WHOIS state.
# ---------------------------------------------------------------------------
sub _partyline_whois_clear {
    delete $mediabot->{$_} for qw(
        _partyline_whois_fd
        _partyline_whois_nick
        _partyline_whois_ts
    );
}

# ---------------------------------------------------------------------------
# _partyline_whois_write($nick, $line, %opts) — internal
# Write a WHOIS reply line to the active Partyline session, if it matches
# the nick requested by that session.
#
# Options:
#   clear => 1   clear pending state after writing
#
# This prevents an unrelated WHOIS reply from leaking into the Partyline
# session that requested a different nick.
# ---------------------------------------------------------------------------
sub _partyline_whois_write {
    my ($nick, $line, %opts) = @_;

    my $fd      = $mediabot->{_partyline_whois_fd}   // return 0;
    my $wanted  = $mediabot->{_partyline_whois_nick} // '';
    my $ts      = $mediabot->{_partyline_whois_ts}   // 0;

    # Timeout: clean up stale state.
    if (time() - $ts > 30) {
        $mediabot->{logger}->log(3, "Partyline .whois: timed out, clearing state");
        _partyline_whois_clear();
        return 0;
    }

    $nick //= '';

    if ($wanted ne '' && lc($nick) ne lc($wanted)) {
        $mediabot->{logger}->log(
            4,
            "Partyline .whois: ignoring WHOIS line for $nick while waiting for $wanted"
        );
        return 0;
    }

    my $stream = eval { $mediabot->{partyline}->{streams}{$fd} };

    unless ($stream) {
        $mediabot->{logger}->log(3, "Partyline .whois: stream fd=$fd disappeared, clearing state");
        _partyline_whois_clear();
        return 0;
    }

    eval { $stream->write($line . "\r\n") };

    if ($@) {
        my $err = $@;
        chomp $err;
        $mediabot->{logger}->log(1, "Partyline .whois: failed to write to fd=$fd: $err");
        _partyline_whois_clear();
        return 0;
    }

    _partyline_whois_clear() if $opts{clear};

    return 1;
}

sub on_message_RPL_WHOISCHANNELS {
    my ($self, $message, $hints) = @_;
    return unless _current_whois_transport($self);

    my @args = _irc_message_args($message);
    my $nick  = $args[1] // '<undef>';
    my $chans = $args[2] // '';

    # A5: log at DEBUG4 to avoid leaking secret/private channel names
    $mediabot->{logger}->log(4, "$nick on channels: $chans");
    # B1/A1: route to Partyline
    _partyline_whois_write($nick, "[319] $nick :$chans") if $chans ne '';
}

sub on_message_RPL_WHOISSERVER {
    my ($self, $message, $hints) = @_;
    return unless _current_whois_transport($self);

    my @args   = _irc_message_args($message);
    my $nick   = $args[1] // '';
    my $server = $args[2] // '';
    my $info   = $args[3] // '';
    $mediabot->{logger}->log(2, "$nick server $server ($info)");
    _partyline_whois_write($nick, "[312] $nick $server :$info");
}

sub on_message_RPL_WHOISIDLE {
    my ($self, $message, $hints) = @_;
    return unless _current_whois_transport($self);

    my @args   = _irc_message_args($message);
    my $nick   = $args[1] // '';
    my $idle   = $args[2] // 0;
    my $signon = $args[3] // time;
    $mediabot->{logger}->log(2, "$nick idle for ${idle}s, signon: " . scalar localtime($signon));
    _partyline_whois_write($nick, "[317] $nick idle=${idle}s signon=" . scalar localtime($signon));
}

sub on_message_RPL_ENDOFWHOIS {
    my ($self, $message, $hints) = @_;
    return unless _current_whois_transport($self);
    my @args = _irc_message_args($message);
    my $xauth_reply = eval { $mediabot->xauth->numeric($self, '318', $message->prefix, \@args) };
    my $nick = $args[1] // '';
    $mediabot->{logger}->log(3, "WHOIS end for $nick");
    # B1/A1: send closing line and clear Partyline whois state
    _partyline_whois_write($nick, "[318] $nick :End of WHOIS", clear => 1);
    return if $xauth_reply;
    Mediabot::Partyline::Commands::ban_whois_reply($mediabot, $self, 318, @args)
        if $mediabot->{_partyline_ban} || $mediabot->{_ban_wait_end};
    Mediabot::Helpers::end_user_whois($mediabot, $self, $args[0], $nick, 318);
}


sub on_message_ERR_NOSUCHNICK {
    my ($self, $message, $hints) = @_;
    return unless _current_whois_transport($self);

    log_debug_args('on_message_ERR_NOSUCHNICK', $message);

    my @args = _irc_message_args($message);

    # Typical numeric 401 shape:
    #   <me> <nick> :No such nick/channel
    my $nick   = $args[1] // '';
    my $reason = $args[2] // 'No such nick/channel';

    my $wanted = $mediabot->{_partyline_whois_nick};

    # Partyline and a user command may be waiting for the same nick.
    my $partyline = defined($wanted) && lc($nick) eq lc($wanted);
    if ($partyline) {
        $mediabot->{logger}->log(3, "Partyline WHOIS no such nick: $nick ($reason)");
        _partyline_whois_write($nick, "[401] $nick :$reason", clear => 1);
    }

    Mediabot::Partyline::Commands::ban_whois_reply($mediabot, $self, 401, @args)
        if $mediabot->{_partyline_ban} || $mediabot->{_ban_wait_end};
    return if Mediabot::Helpers::end_user_whois($mediabot, $self, $args[0], $nick, 401);
    return if $partyline;
    $mediabot->{logger}->log(4, "Ignoring unrelated ERR_NOSUCHNICK for $nick ($reason)");
}



sub on_message_ERR_NICKNAMEINUSE {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_ERR_NICKNAMEINUSE', $message);
    my @args = _irc_message_args($message);
    my $conflict = $args[1] // '';
    my $new_nick = $self->nick_folded . "_";
    $self->change_nick($new_nick);
    $mediabot->{logger}->log(0, "Nick \"$conflict\" in use, switched to $new_nick");
}

sub on_message_RPL_MYINFO {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_MYINFO', $message);
    my @a = _irc_message_args($message);
    $mediabot->{logger}->log(4,"Server info: host=$a[0], ver=$a[1], umodes=$a[2], cmodes=$a[3]");
}

sub on_message_RPL_ISUPPORT {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_ISUPPORT', $message);
    $mediabot->{logger}->log(5, "ISUPPORT tokens: " . join(' ', _irc_message_args($message)));
}

sub on_message_RPL_INVITING {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_INVITING', $message);
    my @_margs_2172 = _irc_message_args($message);
    my ($nick, $channel) = @_margs_2172[1,2];
    $mediabot->{logger}->log(2, "You have been invited: $nick -> $channel");
}

sub on_message_RPL_INVITELIST {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_INVITELIST', $message);
    my @_margs_2179 = _irc_message_args($message);
    my ($channel, $nick) = @_margs_2179[1,2];
    $mediabot->{logger}->log(4, "Invite list for $channel: $nick");
}

sub on_message_RPL_ENDOFINVITELIST {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_RPL_ENDOFINVITELIST', $message);
    my @args = _irc_message_args($message);
    my $channel = $args[1] // '';
    $mediabot->{logger}->log(4, "End of invite list for $channel");
}

sub on_message_ERR_NEEDMOREPARAMS {
    my ($self, $message, $hints) = @_;
    log_debug_args('on_message_ERR_NEEDMOREPARAMS', $message);
    my @_margs_2193 = _irc_message_args($message);
    my ($me, $cmd) = @_margs_2193[0,1];
    $mediabot->{logger}->log(1, "ERR_NEEDMOREPARAMS for $cmd - vérifiez la syntaxe.");
}

# MB390-B2: every completed reconnect attempt must release all lifecycle
# guards.  The successful path previously left irc_reconnect_in_progress set
# forever, preventing a second network loss from ever scheduling a reconnect.
sub _reset_irc_reconnect_state {
    my ($bot) = @_;
    return 0 unless $bot;

    $bot->{irc_restart_in_progress}   = 0;
    $bot->{irc_reconnect_requested}   = 0;
    $bot->{irc_reconnect_in_progress} = 0;
    return 1;
}

sub reconnect {
    return if $mediabot->{irc_reconnect_in_progress};
    delete @{$mediabot}{qw(_join_kicks _pending_ban_writes _join_kick_mapping _join_kick_network)};
    eval { $mediabot->xauth->reset; };
    $mediabot->{auth}->retire_irc_sessions if $mediabot->{auth};

    # mb701-B: defensive invalidation also covers reconnects reached without a
    # protocol ERROR/KILL callback. Repeated invalidation is a no-op.
    eval { $mediabot->{wit_runtime_state}->mark_disconnected() if $mediabot->{wit_runtime_state}; };

    if ($mediabot->{auth} && !$mediabot->{auth}->flush_retired_irc_sessions) {
        # The existing countdown is rearmed by the main tick. Do not start
        # an authenticated IRC transport with stale persistent flags.
        $mediabot->{irc_reconnect_requested} = 1;
        $mediabot->{logger}->log(1, 'reconnect(): session revocation unconfirmed, retry scheduled');
        return;
    }
    $mediabot->{irc_reconnect_in_progress} = 1;
    $mediabot->{logger}->log(0, "reconnect(): entered");

    # Clear pending async reconnect marker first
    if (my $pending = delete $mediabot->{irc_reconnect_timer}) {
        eval {
            $pending->stop if $pending->can('stop');
            $loop->remove($pending);
        };
    }

    # Pick a (possibly different) IRC server
    $mediabot->pickServer();
    unless ($mediabot->getServerSource()) {
        # The main tick owns the countdown, including after a DB outage.
        $mediabot->{irc_reconnect_in_progress} = 0;
        $mediabot->{irc_reconnect_requested} = 1;
        $mediabot->{logger}->log(1, 'reconnect(): server lookup unconfirmed, retry scheduled');
        return;
    }

    $mediabot->{logger}->log(0, "reconnect(): picked server " . $mediabot->getServerHostname() . ":" . $mediabot->getServerPort());

    # Reuse the existing IO::Async loop - do NOT create a new one.
    # This keeps the Partyline listener alive across IRC reconnects.

    # Remove the old IRC object from the loop before adding a fresh one.
    if ($irc) {
        eval { $loop->remove($irc) };
        $irc = undef;
    }

    # NS2: clear in-memory antiflood/cooldown state on reconnect
    # Silenced channels must be reset — they may be joinable again after the split.
    $mediabot->{_af}              = {};  # AF1: outgoing flood state
    $mediabot->{_af_params}       = {};  # AF1: params cache
    $mediabot->{_chan_flood}       = {};  # AF4: input flood state
    $mediabot->{_nick_flood}       = {};  # AF3: per-nick flood state
    $mediabot->{_nick_mute}        = {};  # CC3: auto-mutes
    $mediabot->{_cmd_cooldown}     = {};  # CC1: command cooldowns
    $mediabot->{_netsplit_quit_count} = 0;  # NS1: counter
    $mediabot->{logger}->log(1, 'NS2: antiflood/cooldown state cleared on reconnect');

    # Rebuild nicklist timers on the current loop
    $mediabot->setup_channel_nicklist_timers();

    # Remove old main timer from loop before creating a new one.
    # Without this, each reconnect adds a new timer while the old one
    # stays in the loop -> on_timer_tick fires N times per tick after N restarts.
    my $old_timer = $mediabot->getMainTimerTick();
    if ($old_timer) {
        eval {
            $old_timer->stop if $old_timer->can('stop');
            $loop->remove($old_timer);
        };
    }

    # Fresh timer
    $timer = IO::Async::Timer::Periodic->new(
        interval => 5,
        on_tick  => \&on_timer_tick,
    );
    $mediabot->setMainTimerTick($timer);
    $loop->add($timer);
    $timer->start;

    $mediabot->{logger}->log(0, "reconnect(): building fresh IRC object");

    # Build a fresh IRC object and add it to the existing loop
    my ($new_irc, $new_bind_ip) = _build_irc($loop);
    $irc = $new_irc;
    $mediabot->setIrc($irc);

    $mediabot->{logger}->log(0, "reconnect(): fresh IRC object installed");

    # Refresh connection-related variables from config
    $sConnectionNick     = $mediabot->getConnectionNick();
    $sServerPass         = $mediabot->getServerPass();
    $sServerPassDisplay  = ( $sServerPass eq "" ? "none defined" : "configured (hidden)" );
    $bNickTriggerCommand = $mediabot->getNickTrigger();

    $mediabot->{logger}->log(0,"Trying to connect to " . $mediabot->getServerHostname() . ":" . $mediabot->getServerPort() . " (pass : $sServerPassDisplay)");

    my $login = _do_login($irc, $new_bind_ip);
    eval { $login->get };
    if ($@) {
        my $err = $@;
        $err =~ s/\n/ /g;
        $mediabot->{logger}->log(0, "Login Future failed: $err");

        # Allow another reconnect attempt later.
        _reset_irc_reconnect_state($mediabot);

        $mediabot->{logger}->log(0, "reconnect(): completed");
        return;
    }

    _reset_irc_reconnect_state($mediabot);

    $mediabot->{logger}->log(0, "reconnect(): completed");

    return 1;
}

sub catch_hup {
    my ($signal) = @_;
    if ( $mediabot->readConfigFile ) {
        $mediabot->noticeConsoleChan("Caught SIGHUP - configuration reloaded successfully");
    }
    else {
        $mediabot->noticeConsoleChan("Caught SIGHUP - FAILED to reload configuration");
    }
}

sub catch_term {
    my ($signal) = @_;
    log_message(0,"Received SIGTERM. Initiating clean shutdown.");
    $mediabot && $mediabot->clean_and_exit(0);
    exit 0;
}

sub catch_int {
    my ($signal) = @_;
    log_message(0,"Received SIGINT (Ctrl+C). Initiating clean shutdown.");
    $mediabot && $mediabot->clean_and_exit(0);
    exit 0;
}
