package Mediabot::Hailo;

# =============================================================================
# Mediabot::Hailo — Hailo AI chatter integration
#
# Provides all Hailo-related commands and helpers:
#   init_hailo, get_hailo, is_hailo_excluded_nick,
#   hailo_ignore_ctx, hailo_unignore_ctx, hailo_status_ctx,
#   hailo_chatter_ctx, get_hailo_channel_ratio, set_hailo_channel_ratio
#
# All subs are called as methods on the Mediabot object ($self).
# External dependencies (botNotice, logBot, etc.) remain in Mediabot.pm
# and are called via $self->method() or as package functions.
# =============================================================================

use strict;
use warnings;

use Exporter 'import';
use Unicode::Normalize qw(NFC);
use Mediabot::AI::ConversationExclusion;
use Mediabot::Helpers;
use Mediabot::Hailo::BrainRegistry;
use Mediabot::Hailo::BrainInfo qw(brain_info);
use Mediabot::Hailo::Normalizer qw(
    normalize_hailo_input
    rehydrate_hailo_output
);
use Mediabot::Hailo::Policy;
use Mediabot::Hailo::PostEditor;
use Mediabot::Hailo::PostEditRuntime;
use Mediabot::Hailo::ReplyQueue;
use Mediabot::Users::Birthdays qw(_birthday_mmdd_from_value);
use Hailo;

our @EXPORT = qw(
    init_hailo
    get_hailo
    get_hailo_runtime
    save_hailo_brains
    hailo_reply_before_learning
    hailo_channel_policy
    hailo_process_turn
    hailo_preview_turn
    hailo_post_edit_runtime
    hailo_observe_public_line
    hailo_submit_candidate
    is_hailo_excluded_nick
    hailo_ignore_ctx
    hailo_unignore_ctx
    hailo_status_ctx
    hailo_chatter_ctx
    get_hailo_channel_ratio
    set_hailo_channel_ratio
    check_birthdays_today
    hailo_record_activity
    hailo_should_chatter
);

sub init_hailo {
	my ($self) = shift;
	$self->{logger}->log(1, "Initialize per-channel Hailo brain registry");

    my $conf = $self->{conf};
    my $root = eval { $conf->get('hailo.HAILO_BRAIN_DIR') } || 'var/hailo';
    my $legacy = eval { $conf->get('hailo.HAILO_LEGACY_BRAIN') };
    $legacy = 'mediabot_v3.brn' unless defined($legacy) && $legacy ne '';
    my $max_open = eval { $conf->get('hailo.HAILO_MAX_OPEN_BRAINS') } || 32;
    my $network = eval { $conf->get('connection.CONN_SERVER_NETWORK') }
        || $self->{network_name}
        || 'unknown';

	my $registry = eval {
        Mediabot::Hailo::BrainRegistry->new(
            root         => $root,
            network      => $network,
            legacy_brain => $legacy,
            max_open     => $max_open,
            logger       => $self->{logger},
            factory      => sub {
                my ($path) = @_;
                return Hailo->new(
                    brain        => $path,
                    save_on_exit => 1,
                );
            },
        );
	};
	if ($@ || !$registry) {
        my $error = $@ || 'unknown registry initialization failure';
        $error =~ s/[\r\n]+/ /g;
		$self->{logger}->log(0, " Hailo init failed: $error");
		$self->{hailo_registry} = undef;
		$self->{hailo} = undef;
		return;
	}
	$self->{hailo_registry} = $registry;
    $self->{hailo} = undef; # compatibility alias: last channel brain opened

    my $conf_int = sub {
        my ($key, $default) = @_;
        my $value = eval { $conf->get("hailo.$key") };
        return $default unless defined($value) && !ref($value) && "$value" =~ /^\d+\z/;
        return int($value);
    };

    $self->{hailo_policy} = Mediabot::Hailo::Policy->new(
        learn_interval => $conf_int->('HAILO_LEARN_INTERVAL_SECONDS', 5),
        reply_interval => $conf_int->('HAILO_REPLY_INTERVAL_SECONDS', 5),
        flood_max      => $conf_int->('HAILO_FLOOD_MAX_REPLIES', 4),
        flood_window   => $conf_int->('HAILO_FLOOD_WINDOW_SECONDS', 30),
        min_words      => $conf_int->('HAILO_LEARN_MIN_WORDS', 3),
        max_words      => $conf_int->('HAILO_LEARN_MAX_WORDS', 20),
        key_reply_rate => $conf_int->('HAILO_KEY_REPLY_RATE', 95),
    );
    $self->{hailo_reply_queue} = Mediabot::Hailo::ReplyQueue->new(
        max_total       => $conf_int->('HAILO_REPLY_QUEUE_MAX_TOTAL', 32),
        max_per_channel => $conf_int->('HAILO_REPLY_QUEUE_MAX_PER_CHANNEL', 3),
        ttl_seconds     => $conf_int->('HAILO_REPLY_QUEUE_TTL_SECONDS', 30),
        typing_coeff    => $conf_int->('HAILO_TYPING_DELAY_COEFFICIENT_PERCENT', 35) / 100,
        typing_offset   => $conf_int->('HAILO_TYPING_DELAY_OFFSET_MS', 500) / 1000,
    );
	delete $self->{_hailo_runtime_unavailable_logged};
}

# Get the Hailo object for a channel. Calls without a channel retain the narrow
# compatibility contract used by older internal diagnostics: the last opened
# channel brain is returned, but no global writable brain is created.
sub get_hailo {
	my ($self, $channel) = @_;
    return $self->{hailo} unless defined($channel) && $channel ne '';

    my $registry = $self->{hailo_registry};
    return undef unless $registry;

    my $hailo = eval { $registry->brain_for($channel) };
    if ($@ || !$hailo) {
        my $error = $@ || 'unknown per-channel brain failure';
        $error =~ s/[\r\n]+/ /g;
        $self->{logger}->log(1, "Hailo brain unavailable for channel: $error")
            if $self->{logger};
        return undef;
    }

    $self->{hailo} = $hailo;
    return $hailo;
}

# mb361-B1: runtime paths must tolerate an unavailable Hailo brain. init_hailo()
# already logs the initialization failure; this helper adds at most one concise
# runtime diagnostic and lets message handling continue without dereferencing
# undef or misclassifying the failure as a timeout.
sub get_hailo_runtime {
    my ($self, $channel) = @_;

    my $hailo = get_hailo($self, $channel);
    return $hailo if $hailo;

    unless ($self->{_hailo_runtime_unavailable_logged}) {
        $self->{_hailo_runtime_unavailable_logged} = 1;
        $self->{logger}->log(2,
            "Hailo runtime unavailable; skipping per-channel reply and learning paths")
            if $self->{logger};
    }

    return undef;
}

sub save_hailo_brains {
    my ($self) = @_;
    my $registry = $self->{hailo_registry};
    return 1 unless $registry;
    return eval { $registry->save_all } ? 1 : 0;
}

# Only a confirmed catalogue miss can inherit the master switch.
sub _optional_id {
    my ($self, $name, $fallback, $fresh, $reads) = @_;
    my $now = time();
    my $cache = $self->{_hailo_optional_chanset_ids} ||= {};
    my $id;
    if (!$fresh && exists($cache->{$name}) && ($now - $cache->{$name}{ts}) < 30) {
        $id = $cache->{$name}{id};
    }
    else {
        my $missing;
        $id = eval { getIdChansetList($self, $name, \$missing, $reads) };
        if ($@ || (!defined($id) && !$missing)) {
            # A failed forced refresh must also retire an earlier legacy miss.
            delete $cache->{$name};
            return (undef, 0);
        }
        $cache->{$name} = { ts => $now, id => $id };
    }
    return ($id, $fallback ? 1 : 0);
}

sub _optional_value {
    my ($self, $channel, $reads, $id, $fallback) = @_;
    return $fallback unless defined $id;
    my $enabled = eval { getIdChannelSet($self, $channel, $id, $reads) };
    return $enabled ? 1 : 0;
}

sub _hailo_optional_chanset {
    my ($self, $channel, $name, $fallback, $fresh, $reads) = @_;
    return _optional_value($self, $channel, $reads,
        _optional_id($self, $name, $fallback, $fresh, $reads));
}

sub _learn_and_respond {
    my ($self, $channel, $reads) = @_;
    my @names = qw(HailoLearn HailoRespond);
    unless ($reads) {
        return map { _hailo_optional_chanset($self, $channel, $_, 1, 1, undef) } @names;
    }
    my @flags = map { [ _optional_id($self, $_, 1, 0, $reads) ] } @names;
    my @pair = Mediabot::Helpers::_paired_memberships($self, $channel, $reads,
        $flags[0][0], $flags[1][0]);
    return @pair if @pair;
    return map { _optional_value($self, $channel, $reads, @$_) } @flags;
}

sub _hailo_master_enabled {
    my ($self, $channel, $reads) = @_;
    return 0 unless defined($channel) && !ref($channel) && $channel =~ /^#/;
    return eval {
        Mediabot::Helpers::chanset_enabled($self, $channel, 'Hailo', default => 0, _reads => $reads)
    } ? 1 : 0;
}

sub hailo_channel_policy {
    my ($self, $channel, %opts) = @_;
    # Forced checks (operator commands and delayed delivery) stay independent.
    my $reads = $opts{fresh} ? undef : { stop_on_chanset_timeout => 1 };
    my $master = _hailo_master_enabled($self, $channel, $reads);
    return {
        master  => 0,
        learn   => 0,
        respond => 0,
        chatter => 0,
    } unless $master;

    # HailoLearn and HailoRespond are data-only additions. Before their
    # migration exists, both inherit the historical +Hailo switch so an
    # upgrade cannot silently stop an established brain from learning or
    # answering direct mentions.
    my ($learn, $respond) = _learn_and_respond($self, $channel, $reads);
    my $chatter = eval {
        Mediabot::Helpers::chanset_enabled($self, $channel, 'HailoChatter', default => 0, _reads => $reads)
    } ? 1 : 0;

    return {
        master  => 1,
        learn   => $learn,
        respond => $respond,
        chatter => $chatter,
    };
}

sub _hailo_channel_nicks {
    my ($self, $channel) = @_;
    return [] unless defined($channel) && !ref($channel);
    my $lists = $self->{hChannelsNicks};
    return [] unless ref($lists) eq 'HASH';

    my $list = $lists->{$channel} || $lists->{lc($channel)};
    return [] unless ref($list) eq 'ARRAY';
    my %seen;
    return [ grep {
        defined($_) && !ref($_) && length($_) && !$seen{lc($_)}++
    } @$list ];
}

sub _hailo_command_prefixes {
    my ($self) = @_;
    my @prefixes = ('!');
    my $configured = eval { $self->{conf}->get('main.MAIN_PROG_CMD_CHAR') };
    push @prefixes, "$configured"
        if defined($configured) && !ref($configured) && length("$configured") == 1;
    my %seen;
    return [ grep { !$seen{$_}++ } @prefixes ];
}

sub _hailo_conf_bool {
    my ($self, $key, $default) = @_;
    my $value = eval { $self->{conf}->get("hailo.$key") };
    return $default ? 1 : 0
        unless defined($value) && !ref($value) && "$value" =~ /^(?:0|1)\z/;
    return $value ? 1 : 0;
}

sub _hailo_safe_log_value {
    my ($value, $default) = @_;
    return $default unless defined($value) && !ref($value);
    my $safe = lc "$value";
    $safe =~ s/[^a-z0-9_.-]+/_/g;
    $safe = substr($safe, 0, 64);
    return length($safe) ? $safe : $default;
}

sub _hailo_schedule_post_edit {
    my ($self, $delay, $callback) = @_;
    return 0 unless ref($callback) eq 'CODE';
    return $callback->() || 1 unless defined($delay) && $delay > 0;

    my $loop = eval { $self->getLoop } || $self->{loop};
    return 0 unless $loop;

    require IO::Async::Timer::Countdown;
    my $id = ++$self->{_hailo_post_edit_timer_id};
    my $timer;
    $timer = IO::Async::Timer::Countdown->new(
        delay     => $delay,
        on_expire => sub {
            delete $self->{_hailo_post_edit_timers}{$id};
            eval { $loop->remove($timer) };
            eval { $callback->() };
        },
    );
    $self->{_hailo_post_edit_timers}{$id} = $timer;
    $loop->add($timer);
    $timer->start;
    return 1;
}

sub hailo_post_edit_runtime {
    my ($self) = @_;
    return $self->{hailo_post_edit_runtime}
        if $self->{hailo_post_edit_runtime};

    my $editor = eval {
        Mediabot::Hailo::PostEditor->new(
            conf       => $self->{conf},
            loop_owner => $self,
        );
    };
    if ($@ || !$editor) {
        my $error = $@ || 'unknown post-editor initialization failure';
        $error =~ s/[\r\n\x00]+/ /g;
        $error = substr($error, 0, 200);
        $self->{logger}->log(1, "Hailo post-editor unavailable: $error")
            if $self->{logger};
        return undef;
    }

    my $runtime = eval {
        Mediabot::Hailo::PostEditRuntime->new(
            post_editor       => $editor,
            queue             => $self->{hailo_reply_queue},
            max_context_lines => _hailo_conf_int(
                $self, 'hailo.HAILO_POST_EDIT_CONTEXT_LINES', 4, 1, 8
            ),
            max_inflight      => _hailo_conf_int(
                $self, 'hailo.HAILO_POST_EDIT_MAX_INFLIGHT', 4, 1, 16
            ),
            typing_enabled    => _hailo_conf_bool(
                $self, 'HAILO_TYPING_DELAY_ENABLED', 1
            ),
            schedule_cb       => sub {
                my ($delay, $callback) = @_;
                return _hailo_schedule_post_edit($self, $delay, $callback);
            },
            metric_cb         => sub {
                my ($summary) = @_;
                return unless $self->{metrics} && ref($summary) eq 'HASH';
                my $result = _hailo_safe_log_value(
                    ($summary->{action} // 'dropped') . '_' . ($summary->{reason} // 'unknown'),
                    'dropped_unknown',
                );
                $self->{metrics}->inc(
                    'mediabot_hailo_post_edit_total', { result => $result }
                );
                my $stats = eval { $self->{hailo_post_edit_runtime}->stats };
                if (ref($stats) eq 'HASH') {
                    $self->{metrics}->set(
                        'mediabot_hailo_post_edit_inflight', $stats->{inflight} || 0
                    );
                    $self->{metrics}->set(
                        'mediabot_hailo_post_edit_queue_depth',
                        ref($stats->{queue}) eq 'HASH' ? ($stats->{queue}{queued} || 0) : 0,
                    );
                }
            },
            log_cb            => sub {
                my ($summary) = @_;
                return unless $self->{logger} && ref($summary) eq 'HASH';
                my $channel = defined($summary->{channel}) && !ref($summary->{channel})
                    && $summary->{channel} =~ /^#/ ? $summary->{channel} : '#?';
                my $action = _hailo_safe_log_value($summary->{action}, 'dropped');
                my $reason = _hailo_safe_log_value($summary->{reason}, 'unknown');
                my $edit = _hailo_safe_log_value($summary->{edit_reason}, 'unknown');
                my $language = _hailo_safe_log_value($summary->{language}, 'en');
                my $provider = _hailo_safe_log_value($summary->{provider}, 'fallback');
                $self->{logger}->log(3, sprintf(
                    '[HAILO_POST_EDIT] channel=%s action=%s reason=%s edit=%s language=%s provider=%s',
                    $channel, $action, $reason, $edit, $language, $provider,
                ));
            },
        );
    };
    if ($@ || !$runtime) {
        my $error = $@ || 'unknown post-edit runtime failure';
        $error =~ s/[\r\n\x00]+/ /g;
        $error = substr($error, 0, 200);
        $self->{logger}->log(1, "Hailo post-edit runtime unavailable: $error")
            if $self->{logger};
        return undef;
    }

    $self->{hailo_post_editor} = $editor;
    $self->{hailo_post_edit_runtime} = $runtime;
    return $runtime;
}

sub hailo_observe_public_line {
    my ($self, %args) = @_;
    # PostEditRuntime rejects these lines regardless of channel policy.
    return 0 if $args{from_bot};
    my $channel = $args{channel};

    my $text = $args{text};
    return 0 unless defined($text) && !ref($text) && length($text);
    my $prefixes = _hailo_command_prefixes($self);
    my $is_command = scalar grep {
        defined($_) && !ref($_) && length($_) == 1 && index($text, $_) == 0
    } @$prefixes;

    return 0 if $is_command;
    # Context needs only the master. Learning and replies check their own
    # switches when they actually run, potentially after a responder.
    my $reads = { stop_on_chanset_timeout => 1 };
    unless (_hailo_master_enabled($self, $channel, $reads)) {
        # Export only confirmed lock failures, never the checked DB handle.
        if (ref($args{_timeouts}) eq 'HASH') {
            for my $key (qw(catalogue_timeout membership_timeout)) {
                $args{_timeouts}{$key} = 1 if $reads->{$key};
            }
        }
        return 0;
    }

    my $runtime = hailo_post_edit_runtime($self);
    return 0 unless $runtime;
    return $runtime->observe_public_line(
        channel    => $channel,
        text       => $text,
        from_bot   => $args{from_bot} ? 1 : 0,
        is_command => 0,
    );
}

sub hailo_submit_candidate {
    my ($self, %args) = @_;
    my $channel = $args{channel};
    my $candidate = $args{candidate};
    my $trigger = $args{trigger};
    my $mode = defined($args{mode}) && !ref($args{mode})
        ? lc "$args{mode}" : 'mention';
    return 0 unless defined($channel) && !ref($channel) && $channel =~ /^#/;
    return 0 unless defined($candidate) && !ref($candidate) && length($candidate);
    return 0 unless defined($trigger) && !ref($trigger) && length($trigger);

    my $blocked = sub {
        return $mode eq 'chatter' && $self->{_meta_ai_runtime}
            && $self->{_meta_ai_runtime}->channel_inflight($channel);
    };
    return 0 if $blocked->();
    my $runtime = hailo_post_edit_runtime($self);
    return 0 unless $runtime;
    my $generation = eval {
        $self->{wit_runtime_state}->capture_generation($channel)
    };
    unless (defined($generation) && $generation =~ /^[1-9]\d*\z/) {
        $self->{metrics}->inc(
            'mediabot_hailo_post_edit_total', { result => 'dropped_runtime_unready' }
        ) if $self->{metrics};
        return 0;
    }

    my $state_cb = sub {
        return { enabled => 0 } if $blocked->();
        my $policy = hailo_channel_policy($self, $channel, fresh => 1);
        my $enabled = $policy->{master}
            && ($mode eq 'chatter' ? $policy->{chatter} : $policy->{respond});
        my $state = eval { $self->{wit_runtime_state}->snapshot($channel) };
        $state = {} unless ref($state) eq 'HASH';
        return {
            enabled            => $enabled ? 1 : 0,
            runtime_active     => $state->{runtime_active} ? 1 : 0,
            irc_connected      => $state->{irc_connected} ? 1 : 0,
            channel_joined     => $state->{channel_joined} ? 1 : 0,
            current_generation => $state->{current_generation} || 0,
        };
    };

    my $provider = eval {
        $self->{conf}->get('hailo.HAILO_POST_EDIT_PROVIDER')
    };
    $provider = 'auto' unless defined($provider) && !ref($provider)
        && $provider =~ /^(?:auto|anthropic|openai|gemini)\z/i;

    my $queued = $runtime->submit(
        channel            => $channel,
        trigger            => $trigger,
        candidate          => $candidate,
        channel_language   => Mediabot::Helpers::channel_lang($self, $channel),
        provider           => lc "$provider",
        mode               => $mode,
        post_edit_enabled  => _hailo_conf_bool(
            $self, 'HAILO_POST_EDIT_ENABLED', 1
        ),
        request_generation => $generation,
        command_prefixes   => _hailo_command_prefixes($self),
        state_cb           => $state_cb,
        send_cb            => sub {
            my ($target, $line) = @_;
            return Mediabot::Helpers::botPrivmsg(
                $self, $target, $line, { no_defer => 1 }
            ) ? 1 : 0;
        },
    );
    return ref($queued) eq 'HASH' && $queued->{accepted} ? 1 : 0;
}

# Compare words only. Keep the original text for both learning and delivery.
sub _echo_words {
    my ($text) = @_;
    $text = lc NFC($text);
    $text =~ tr/\x{2019}/'/;
    return $text =~ /([\p{L}\p{N}_][\p{L}\p{M}\p{N}_]*(?:'[\p{L}\p{M}\p{N}_]+)*)/gu;
}

sub _hailo_echo {
    my ($input, $line) = @_;
    return 1 if $line =~ /^\Q$input\E\s*[.]?\s*\z/i;
    my @reply = _echo_words($line);
    return 0 unless @reply;
    my @source = _echo_words($input);
    my $key = join ' ', @reply;
    return 1 if $key eq join(' ', @source);

    # Only a single missing edge word qualifies. Short fragments and
    # responses that add words may be intentional conversational turns.
    return 0 unless @reply >= 4 && @source == @reply + 1;
    return $key eq join(' ', @source[1 .. $#source])
        || $key eq join(' ', @source[0 .. $#source - 1]);
}

sub hailo_process_turn {
    my ($self, %args) = @_;
    my $channel = $args{channel};
    my $speaker = $args{speaker};
    my $raw = $args{text};
    return { ok => 0, reason => 'invalid_turn' }
        unless defined($channel) && !ref($channel) && defined($speaker)
            && !ref($speaker) && defined($raw) && !ref($raw);

    my $policy_state = hailo_channel_policy($self, $channel);
    my $nicks = _hailo_channel_nicks($self, $channel);
    my $bot_nick = eval { $self->{irc}->nick_folded } || '';
    my $prefixes = _hailo_command_prefixes($self);
    my $max_input = eval { $self->{conf}->get('hailo.HAILO_MAX_INPUT_CHARS') };

    my $normalized = normalize_hailo_input(
        channel          => $channel,
        speaker          => $speaker,
        bot_nick         => $bot_nick,
        nicks            => $nicks,
        text             => $raw,
        command_prefixes => $prefixes,
        max_chars        => $max_input,
    );
    return { ok => 0, reason => $normalized->{reason} || 'normalization_failed' }
        unless $normalized->{ok};

    my $policy = $self->{hailo_policy};
    return { ok => 0, reason => 'policy_unavailable' }
        unless $policy && eval { $policy->can('decide') };

    my $excluded = exists($args{excluded}) ? $args{excluded}
        : is_hailo_excluded_nick($self, $speaker);
    return { ok => 0, reason => 'exclusion_unavailable' } unless defined $excluded;
    my $decision = $policy->decide(
        channel          => $channel,
        speaker          => $speaker,
        text             => $normalized->{text},
        mode             => $args{mode} || 'ambient',
        master_enabled   => $policy_state->{master},
        learn_enabled    => $policy_state->{learn},
        respond_enabled  => $policy_state->{respond},
        chatter_enabled  => $policy_state->{chatter},
        excluded         => $excluded,
        is_command       => $normalized->{is_command},
        force_authorized => $args{force_authorized} ? 1 : 0,
    );

    return {
        ok         => 1,
        reason     => 'policy_denied',
        decision   => $decision,
        normalized => $normalized,
        policy     => $policy_state,
    } unless $decision->{reply} || $decision->{learn};

    my $result = hailo_reply_before_learning(
        $self,
        channel => $channel,
        text    => $decision->{text},
        reply   => $decision->{reply},
        learn   => $decision->{learn},
        (defined($args{brain}) ? (brain => $args{brain}) : ()),
    );
    return { ok => 0, reason => 'brain_unavailable', decision => $decision }
        unless ref($result) eq 'HASH';

    $policy->record_learn(channel => $channel, speaker => $speaker)
        if $result->{learned};

    my $candidate;
    my $output_reason = 'no_candidate';
    if (defined($result->{candidate}) && !ref($result->{candidate})
        && length($result->{candidate})) {
        my $max_output = eval { $self->{conf}->get('hailo.HAILO_MAX_OUTPUT_CHARS') };
        my $output = rehydrate_hailo_output(
            channel          => $channel,
            speaker          => $speaker,
            bot_nick         => $bot_nick,
            nicks            => $nicks,
            bucket_nicks     => $normalized->{bucket_nicks},
            command_prefixes => $prefixes,
            max_chars        => $max_output,
            text             => $result->{candidate},
        );
        $output_reason = $output->{reason} || 'output_rejected';
        if ($output->{ok} && !_hailo_echo($decision->{text}, $output->{line})) {
            $candidate = $output->{line};
            $output_reason = 'accepted';
            $policy->record_reply(channel => $channel, speaker => $speaker);
        }
        elsif ($output->{ok}) {
            $output_reason = 'echo_rejected';
        }
    }

    return {
        ok            => 1,
        reason        => defined($candidate) ? 'candidate' : $output_reason,
        candidate     => $candidate,
        learned       => $result->{learned} ? 1 : 0,
        decision      => $decision,
        normalized    => $normalized,
        policy        => $policy_state,
        output_reason => $output_reason,
    };
}

# Private policy rehearsal for an operator. It reads the same exclusion,
# normalization and channel policy as a public line, but never opens a brain,
# learns, requests a provider answer or sends to the channel. No input text
# leaves this call in its return value.
sub hailo_preview_turn {
    my ($self, %args) = @_;
    my ($channel, $speaker, $text, $mode) = @args{qw(channel speaker text mode)};
    return { ok => 0, reason => 'invalid_input' }
        unless defined($channel) && !ref($channel)
            && $channel =~ /\A\#[^\s,\x00-\x1f\x7f]{1,79}\z/
            && defined($speaker) && !ref($speaker)
            && length($speaker) && length($speaker) <= 100
            && $speaker !~ /[\s,;:=+\x00-\x1f\x7f]/
            && defined($text) && !ref($text)
            && length($text) && length($text) <= 600
            && $text !~ /[\x00-\x1f\x7f]/
            && defined($mode) && !ref($mode)
            && $mode =~ /\A(?:ambient|mention|chatter)\z/;

    my $policy = $self->{hailo_policy};
    return { ok => 0, reason => 'policy_unavailable' }
        unless $policy && $policy->can('preview_decide');
    my $bot_nick = eval { $self->{irc}->nick_folded } || '';
    my $exclusion = eval {
        Mediabot::AI::ConversationExclusion->new(conf => $self->{conf})
            ->classify_public_line(
                channel => $channel, nick => $speaker,
                bot_nick => $bot_nick, message => $text,
            );
    };
    return { ok => 0, reason => 'exclusion_unavailable' }
        if $@ || ref($exclusion) ne 'HASH';
    if ($exclusion->{excluded}) {
        my $reason = $exclusion->{reason} // '';
        $reason = 'excluded' unless $reason =~ /\A(?:declared_bot|bot_address|bot_command)\z/;
        return { ok => 1, learn => 0, reply => 0,
            learn_reason => $reason, reply_reason => $reason };
    }

    my $excluded = eval { is_hailo_excluded_nick($self, $speaker) };
    return { ok => 0, reason => 'exclusion_unavailable' } if $@ || !defined $excluded;
    my $normalized = normalize_hailo_input(
        channel          => $channel,
        speaker          => $speaker,
        bot_nick         => $bot_nick,
        nicks            => _hailo_channel_nicks($self, $channel),
        text             => $text,
        command_prefixes => _hailo_command_prefixes($self),
        max_chars        => eval { $self->{conf}->get('hailo.HAILO_MAX_INPUT_CHARS') },
    );
    return { ok => 0, reason => 'normalization_failed' }
        unless ref($normalized) eq 'HASH' && $normalized->{ok};
    my $switches = eval { hailo_channel_policy($self, $channel, fresh => 1) };
    return { ok => 0, reason => 'policy_unavailable' }
        if $@ || ref($switches) ne 'HASH';
    my $decision = eval { $policy->preview_decide(
        channel => $channel, speaker => $speaker,
        text => $normalized->{text}, mode => $mode,
        master_enabled => $switches->{master},
        learn_enabled => $switches->{learn},
        respond_enabled => $switches->{respond},
        chatter_enabled => $switches->{chatter},
        excluded => $excluded ? 1 : 0,
        is_command => $normalized->{is_command},
        force_authorized => 0,
    ) };
    return { ok => 0, reason => 'policy_unavailable' }
        if $@ || ref($decision) ne 'HASH';

    return { ok => 1,
        learn => $decision->{learn} ? 1 : 0,
        reply => $decision->{reply} ? 1 : 0,
        rate_pending => $decision->{rate_pending} ? 1 : 0,
        learn_reason => $decision->{learn_reason} // $decision->{reason} // 'unknown',
        reply_reason => $decision->{reply_reason} // $decision->{reason} // 'unknown',
        key_reply_rate => $policy->operator_settings->{key_reply_rate},
    };
}

# Generate before learning. This deliberately does not use learn_reply(): the
# triggering line must not become eligible material for its own answer.
sub hailo_reply_before_learning {
    my ($self, %args) = @_;
    my $channel = $args{channel};
    my $text = $args{text};
    return undef unless defined($channel) && $channel ne '';
    return undef unless defined($text) && !ref($text) && $text ne '';

    my $hailo = $args{brain} || get_hailo_runtime($self, $channel);
    return undef unless $hailo;

    my $timeout = eval { $self->{conf}->get('hailo.HAILO_OPERATION_TIMEOUT') };
    $timeout = 5 unless defined($timeout) && !ref($timeout)
        && "$timeout" =~ /^\d+\z/ && $timeout >= 1 && $timeout <= 10;

    my $candidate;
    my $reply_error;
    if ($args{reply}) {
        my $ok = eval {
            local $SIG{ALRM} = sub { die "Hailo reply timeout\n" };
            alarm($timeout);
            $candidate = $hailo->reply($text);
            alarm(0);
            1;
        };
        alarm(0);
        if (!$ok) {
            my $error = $@ || 'unknown Hailo reply failure';
            $error =~ s/[\r\n]+/ /g;
            $self->{logger}->log(1, "Hailo per-channel reply failed: $error")
                if $self->{logger};
            $self->{metrics}->inc('mediabot_hailo_timeout_total')
                if $self->{metrics} && $error =~ /timeout/i;
            $reply_error = $error;
            $candidate = undef;
        }
    }

    my $learned = 0;
    my $learn_error;
    if ($args{learn}) {
        my $ok = eval {
            local $SIG{ALRM} = sub { die "Hailo learn timeout\n" };
            alarm($timeout);
            $hailo->learn($text);
            alarm(0);
            1;
        };
        alarm(0);
        if ($ok) {
            $learned = 1;
        }
        else {
            my $error = $@ || 'unknown Hailo learn failure';
            $error =~ s/[\r\n]+/ /g;
            $self->{logger}->log(1, "Hailo per-channel learn failed: $error")
                if $self->{logger};
            $self->{metrics}->inc('mediabot_hailo_timeout_total')
                if $self->{metrics} && $error =~ /timeout/i;
            $learn_error = $error;
        }
    }

    return {
        candidate => $candidate,
        learned   => $learned,
        (defined($reply_error) ? (reply_error => $reply_error) : ()),
        (defined($learn_error) ? (learn_error => $learn_error) : ()),
    };
}

# Return one RFC1459-casemapped key for a plain IRC nickname. Configuration
# lists share this representation so []\\^ and {}|~ variants cannot bypass an
# explicit HAILO_IGNORE_NICKS or known-bot decision.
sub _hailo_irc_nick_key {
    my ($nick) = @_;

    return undef unless defined($nick) && !ref($nick);
    $nick = "$nick";
    $nick =~ s/^\s+|\s+$//g;
    return undef unless length($nick) >= 1
        && length($nick) <= 100
        && $nick !~ /[\s,:\x00-\x1f\x7f]/;

    my $key = lc($nick);
    $key =~ tr/[]\\^/{}|~/;
    return $key;
}

# Configuration exclusions are evaluated before the SQL cache on every call.
# A SIGHUP/.reloadconf therefore applies HAILO_IGNORE_NICKS immediately and
# removing a nick from the list cannot leave a stale positive cache entry.
sub _hailo_config_ignores_nick {
    my ($self, $wanted) = @_;
    return 0 unless defined($wanted) && $self;

    my %ignored;
    my $live_nick = eval { $self->{irc}->nick_folded };
    my $live_key = _hailo_irc_nick_key($live_nick);
    $ignored{$live_key} = 1 if defined $live_key;

    my $configured_nick = eval {
        $self->{conf}->get('connection.CONN_NICK')
    };
    my $configured_key = _hailo_irc_nick_key($configured_nick);
    $ignored{$configured_key} = 1 if defined $configured_key;

    for my $config_key ('main.BOT_NICKS', 'hailo.HAILO_IGNORE_NICKS') {
        my $list = eval { $self->{conf}->get($config_key) };
        next unless defined($list) && !ref($list);
        for my $raw (split /,/, "$list") {
            my $key = _hailo_irc_nick_key($raw);
            $ignored{$key} = 1 if defined $key;
        }
    }

    return $ignored{$wanted} ? 1 : 0;
}

# Keep the historical SQL cache aligned with the database collation. The SQL
# table does not store an RFC1459 canonical column, so bracket variants must
# not share a negative cache entry with a different literal database value.
sub _hailo_sql_cache_key {
    my ($nick) = @_;
    return undef unless defined($nick) && !ref($nick);
    $nick = "$nick";
    $nick =~ s/^\s+|\s+$//g;
    return length($nick) ? lc($nick) : undef;
}

# Distinguish an empty SELECT from a failed fetch before finish clears err.
# A cleanup exception must not turn a confirmed write into a retry.
sub _hailo_statement {
    my ($self, $dbh, $operation, $sql, @bind) = @_;
    my ($sth, $row);
    my $stage = 'prepare';
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $stage = 'execute';
        $sth->execute(@bind) or die "execute failed\n";
        if ($operation eq 'select') {
            $stage = 'fetch';
            $row = $sth->fetchrow_hashref;
            die "fetch failed\n" if $sth->can('err') && $sth->err;
        }
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        eval { $self->{logger}->log(1, "Hailo SQL $operation $stage failed") }
            if $self->{logger};
        return undef;
    }
    return $operation eq 'select' ? { row => $row } : 1;
}

use constant HAILO_EXCLUSION_LIMIT => 4096;
use constant HAILO_EXCLUSION_TTL   => 30;
use constant HAILO_EXCLUSION_SWEEP => 8;

# The FIFO and lookup table share entry references. An ignore/unignore
# command may invalidate and replace a key before its old slot reaches
# the head, even within the same second.
sub _hailo_drop_exclusion_head {
    my ($cache, $fifo) = @_;
    my $old = shift @$fifo;
    my $current = $cache->{$old->{key}};
    delete $cache->{$old->{key}} if $current && $current == $old;
}

# Check whether Hailo should ignore a nick. The live bot identity, BOT_NICKS
# and HAILO_IGNORE_NICKS are authoritative even if the database is unavailable.
# Only a defined zero permits Hailo. An unavailable decision is retryable.
sub is_hailo_excluded_nick {
    my ($self, $nick, %opts) = @_;

    my $identity_key = _hailo_irc_nick_key($nick);
    return undef unless defined $identity_key;
    return 1 if _hailo_config_ignores_nick($self, $identity_key);

    # mb122-B1: cache TTL 30s. La table HAILO_EXCLUSION_NICK utilise
    # utf8mb4_unicode_ci, so its cache remains lowercase and literal.
    my $cache_key = _hailo_sql_cache_key($nick);
    return undef unless defined $cache_key;
    my $now = time();
    my $cache = $self->{_hailo_excl_cache} ||= {};
    my $fifo = $self->{_hailo_excl_fifo} ||= [];
    for (1 .. HAILO_EXCLUSION_SWEEP) {
        my $head = $fifo->[0] or last;
        my $current = $cache->{$head->{key}};
        last if $current && $current == $head && $now - $head->{ts} < HAILO_EXCLUSION_TTL;
        _hailo_drop_exclusion_head($cache, $fifo);
    }

    # Always check the requested entry, even when the sweep budget ran out.
    my $entry = $cache->{$cache_key};
    my $hit = $entry && $now - $entry->{ts} < HAILO_EXCLUSION_TTL;
    # A local ignore returns above, before any probe of the SQL cache.
    ${$opts{cache_hit}} = $hit ? 1 : 0 if $opts{cache_hit};
    return $entry->{val} if $hit;

    return undef if $opts{cache_only};

    my $dbh = Mediabot::Helpers::current_dbh($self) or return undef;
    my $sQuery = "SELECT 1 FROM HAILO_EXCLUSION_NICK WHERE nick = ?";
    my $result = _hailo_statement($self, $dbh, 'select', $sQuery, $nick) or return undef;
    my $excluded = $result->{row} ? 1 : 0;

    return _remember_exclusion($self, $cache_key, $excluded, $now);
}

sub _remember_exclusion {
    my ($self, $cache_key, $excluded, $now) = @_;
    my $cache = $self->{_hailo_excl_cache} ||= {};
    my $fifo = $self->{_hailo_excl_fifo} ||= [];
    # Only a successful read can displace a live decision.
    _hailo_drop_exclusion_head($cache, $fifo) if @$fifo >= HAILO_EXCLUSION_LIMIT;
    my $new = { key => $cache_key, val => $excluded, ts => $now };
    $cache->{$cache_key} = $new;
    push @$fifo, $new;

    return $excluded;
}


# hailo_ignore <nick>
# Add a nick to HAILO_EXCLUSION_NICK so Hailo will ignore it
# Requires: authenticated + Master
# hailo_ignore <nick>
# Add a nick to HAILO_EXCLUSION_NICK so Hailo will ignore it
# Requires: authenticated + Master
sub hailo_ignore_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $caller  = $ctx->nick;
    my $message = $ctx->message;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user // eval { $self->get_user_from_message($message) };

    unless ($user && $user->is_authenticated) {
        my $who = eval { $user->nickname } // $caller // "unknown";
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_ignore command attempt (user $who is not logged in)";
        noticeConsoleChan($self, $msg);
        botNotice(
            $self,
            $caller,
            "You must be logged to use this command - /msg "
              . $self->{irc}->nick_folded
              . " login username password"
        );
        return;
    }

    unless (eval { $user->has_level('Master') }) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || 'undef';
        my $who = eval { $user->nickname } // $caller;
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_ignore command attempt (command level [Master] for user $who [$lvl])";
        noticeConsoleChan($self, $msg);
        botNotice($self, $caller, "Your level does not allow you to use this command.");
        return;
    }

    unless (defined $args[0] && $args[0] ne '') {
        botNotice($self, $caller, "Syntax: hailo_ignore <nick>");
        return;
    }

    my $target_nick = $args[0];

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $caller, 'Database unavailable.'); return; }
    my $sql = "SELECT id_hailo_exclusion_nick FROM HAILO_EXCLUSION_NICK WHERE nick = ?";
    my $result = _hailo_statement($self, $dbh, 'select', $sql, $target_nick);
    unless ($result) {
        botNotice($self, $caller, 'Database error while checking Hailo ignore.');
        return;
    }
    if (my $ref = $result->{row}) {
        botNotice($self, $caller, "Nick $target_nick is already ignored by Hailo (id $ref->{id_hailo_exclusion_nick}).");
        return;
    }

    $sql = "INSERT INTO HAILO_EXCLUSION_NICK (nick) VALUES (?)";
    unless (_hailo_statement($self, $dbh, 'insert', $sql, $target_nick)) {
        botNotice($self, $caller, "Database error while adding Hailo ignore for $target_nick.");
        return;
    }

    # mb122-B1: invalidate cache after INSERT
    my $cache_key = _hailo_sql_cache_key($target_nick);
    ++$self->{_hailo_excl_epoch}; # Discard earlier in-flight reads.
    delete $self->{_hailo_excl_cache}{$cache_key} if defined $cache_key;

    botNotice($self, $caller, "Hailo will now ignore nick $target_nick.");
    logBot($self, $message, $ctx->channel, "hailo_ignore", $target_nick);

    return 1;
}


# hailo_unignore <nick>
# Remove a nick from HAILO_EXCLUSION_NICK so Hailo will reply again
# Requires: authenticated + Master
# hailo_unignore <nick>
# Remove a nick from HAILO_EXCLUSION_NICK so Hailo will reply again
# Requires: authenticated + Master
sub hailo_unignore_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $caller  = $ctx->nick;
    my $chan    = $ctx->channel;
    my $message = $ctx->message;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user // eval { $self->get_user_from_message($message) };

    unless ($user && $user->is_authenticated) {
        my $who = eval { $user->nickname } // $caller // "unknown";
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_unignore command attempt (user $who is not logged in)";
        noticeConsoleChan($self, $msg);
        botNotice(
            $self,
            $caller,
            "You must be logged to use this command - /msg "
              . $self->{irc}->nick_folded
              . " login username password"
        );
        return;
    }

    unless (eval { $user->has_level('Master') }) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || 'undef';
        my $who = eval { $user->nickname } // $caller;
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_unignore command attempt (command level [Master] for user $who [$lvl])";
        noticeConsoleChan($self, $msg);
        botNotice($self, $caller, "Your level does not allow you to use this command.");
        return;
    }

    unless (defined $args[0] && $args[0] ne '') {
        botNotice($self, $caller, "Syntax: hailo_unignore <nick>");
        return;
    }

    my $target_nick = $args[0];

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $caller, 'Database unavailable.'); return; }
    my $sql = "SELECT id_hailo_exclusion_nick FROM HAILO_EXCLUSION_NICK WHERE nick = ?";
    my $result = _hailo_statement($self, $dbh, 'select', $sql, $target_nick);
    unless ($result) {
        botNotice($self, $caller, 'Database error while checking Hailo ignore.');
        return;
    }
    my $row = $result->{row};

    unless ($row) {
        botNotice($self, $caller, "Nick $target_nick is not ignored by Hailo.");
        return;
    }

    my $id_excl = $row->{id_hailo_exclusion_nick};

    $sql = "DELETE FROM HAILO_EXCLUSION_NICK WHERE id_hailo_exclusion_nick = ?";
    unless (_hailo_statement($self, $dbh, 'delete', $sql, $id_excl)) {
        botNotice($self, $caller, "Database error while removing Hailo ignore for $target_nick.");
        return;
    }

    # mb122-B1: invalidate cache after DELETE
    my $cache_key = _hailo_sql_cache_key($target_nick);
    ++$self->{_hailo_excl_epoch}; # Discard earlier in-flight reads.
    delete $self->{_hailo_excl_cache}{$cache_key} if defined $cache_key;

    botNotice($self, $caller, "Hailo will no longer ignore nick $target_nick.");
    logBot($self, $message, $chan, "hailo_unignore", $target_nick);

    return 1;
}


# hailo_status
# Show Hailo brain statistics (tokens, expressions, links, etc.)
# Requires: authenticated + Master
sub hailo_status_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;

    my $user = $ctx->user // eval { $self->get_user_from_message($message) };

    # --- Auth check ---
    unless ($user && $user->is_authenticated) {
        my $who = eval { $user->nickname } // $nick // "unknown";
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_status command attempt (user $who is not logged in)";
        noticeConsoleChan($self, $msg);
        botNotice(
            $self,
            $nick,
            "You must be logged to use this command - /msg "
              . $self->{irc}->nick_folded
              . " login username password"
        );
        return;
    }

    # --- Permission check: Master+ ---
    unless (eval { $user->has_level('Master') }) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || 'undef';
        my $who = eval { $user->nickname } // $nick;
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_status command attempt (command level [Master] for user $who [$lvl])";
        noticeConsoleChan($self, $msg);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    my @args = ref($ctx->args) eq 'ARRAY' ? @{ $ctx->args } : ();
    my $target = @args ? $args[0] : $channel;
    unless (@args <= 1 && defined($target) && !ref($target)
            && $target =~ /\A\#[^\s,\x00-\x1f\x7f]{1,79}\z/) {
        botNotice($self, $nick, 'Syntax: hailo_status [#channel] (channel required in private)');
        return;
    }

    my $policy = hailo_channel_policy($self, $target, fresh => 1);
    my $info = brain_info($self->{hailo_registry}, $target, $policy);
    unless ($info->{ok}) {
        botNotice($self, $nick, "Hailo stats unavailable: $info->{error}");
        return;
    }

    if (defined($channel) && $channel ne '' && !@args) {
        botPrivmsg($self, $channel, $info->{text});
        logBot($self, $message, $channel, 'hailo_status', undef);
    } else {
        botNotice($self, $nick, $info->{text});
        logBot($self, $message, $target, 'hailo_status', undef);
    }

    return 1;
}

# Get the Hailo chatter ratio for a specific channel
# Get the Hailo chatter ratio for a specific channel
sub get_hailo_channel_ratio {
    my ($self, $sChannel) = @_;

    return -1 unless defined($sChannel) && $sChannel ne '';

    # mb432-R1: cache avec TTL. hailo_should_chatter() est appelé à CHAQUE
    # message public d'un canal ; sans cache, get_hailo_channel_ratio faisait
    # un SELECT+JOIN par message. Le ratio ne change que par commande
    # (set_hailo_channel_ratio, qui invalide ce cache) -> on peut le mémoriser.
    # Clé lc (mb407). TTL 60 s : une modif externe de la table est prise en
    # compte au prochain rafraîchissement.
    my $ckey = lc $sChannel;
    my $now  = time();
    my $cached = $self->{_hailo_ratio_cache}{$ckey};
    if ($cached && ($now - $cached->{ts}) < 60) {
        return $cached->{ratio};
    }

    my $dbh = Mediabot::Helpers::current_dbh($self) or return -1;
    my $sQuery = "SELECT HAILO_CHANNEL.ratio FROM HAILO_CHANNEL JOIN CHANNEL ON CHANNEL.id_channel = HAILO_CHANNEL.id_channel WHERE CHANNEL.name = ?";
    my $result = _hailo_statement($self, $dbh, 'select', $sQuery, $sChannel) or return -1;
    my $ratio = $result->{row} ? $result->{row}{ratio} : -1;

    # mb432-R1: mémoriser (y compris -1 = non configuré, pour éviter de
    # re-SELECT à chaque message sur un canal sans ratio).
    $self->{_hailo_ratio_cache}{$ckey} = { ts => $now, ratio => $ratio };
    return $ratio;
}


# Set the Hailo chatter ratio for a specific channel
# Set the Hailo chatter ratio for a specific channel
sub set_hailo_channel_ratio {
    my ($self, $sChannel, $ratio) = @_;

    return undef unless defined($sChannel) && $sChannel ne '';
    return undef unless defined($ratio);

    # A4: validate ratio is an integer in [0, 100]
    unless ($ratio =~ /^\d+$/ && $ratio >= 0 && $ratio <= 100) {
        $self->{logger}->log(1, "set_hailo_channel_ratio() invalid ratio '$ratio' -- must be 0-100");
        return undef;
    }
    $ratio = int($ratio);

    my $channel_obj = $self->{channels}{lc $sChannel} || $self->{channels}{lc($sChannel)};

    unless (defined $channel_obj) {
        $self->{logger}->log(1, "set_hailo_channel_ratio() unknown channel: $sChannel")
            if $self->{logger};
        return undef;
    }

    my $id_channel = $channel_obj->get_id;

    unless (defined $id_channel) {
        $self->{logger}->log(1, "set_hailo_channel_ratio() cannot resolve id_channel for $sChannel")
            if $self->{logger};
        return undef;
    }

    my $dbh = Mediabot::Helpers::current_dbh($self) or return undef;
    my $sQuery = "SELECT ratio FROM HAILO_CHANNEL WHERE id_channel = ?";
    my $result = _hailo_statement($self, $dbh, 'select', $sQuery, $id_channel) or return undef;
    my $ref_check = $result->{row};

    if ($ref_check) {
        $sQuery = "UPDATE HAILO_CHANNEL SET ratio = ? WHERE id_channel = ?";
        return undef unless _hailo_statement($self, $dbh, 'update', $sQuery, $ratio, $id_channel);
        # mb435-B2: mb432 invalidated the cache only after INSERT. The common
        # UPDATE path returned first, leaving the old ratio active for up to
        # 60 seconds. Invalidate here too so an existing channel changes now.
        delete $self->{_hailo_ratio_cache}{lc $sChannel};
        $self->{logger}->log(3, "set_hailo_channel_ratio updated hailo chatter ratio to $ratio for $sChannel")
            if $self->{logger};
        return 0;
    }

    $sQuery = "INSERT INTO HAILO_CHANNEL (id_channel, ratio) VALUES (?, ?)";
    return undef unless _hailo_statement($self, $dbh, 'insert', $sQuery, $id_channel, $ratio);
    # mb432-R1: invalider le cache de ratio pour ce canal afin qu'un changement
    # prenne effet immédiatement (sinon le TTL pouvait retarder l'application).
    delete $self->{_hailo_ratio_cache}{lc $sChannel};
    $self->{logger}->log(3, "set_hailo_channel_ratio set hailo chatter ratio to $ratio for $sChannel")
        if $self->{logger};
    return 0;
}


# =============================================================================
# mb370-B1 — Décision de chatter HailoChatter : taux ADAPTATIF au débit du canal.
#
# Avant, la décision (dans mediabot.pl) était `rand(100) >= ratio`, ce qui était :
#   (a) INVERSÉ — ratio=97 donnait ~3 % de réponses au lieu de 97 % ;
#   (b) AVEUGLE AU DÉBIT — une probabilité par-message fixe inonde un canal très
#       actif et reste muette sur un canal calme.
#
# Désormais le `ratio` (0-100, stocké en base, INCHANGÉ) reste la cible, et la
# probabilité EFFECTIVE est modulée par le débit récent du canal :
#   - canal au rythme de référence ou plus calme  -> proba effective = ratio ;
#   - canal plus rapide que la référence           -> proba réduite
#     proportionnellement (ref/count), avec un plancher -> anti-flood.
#
# Tout l'état de débit est EN MÉMOIRE (aucune table, aucune colonne ajoutée).
# Paramètres réglables via [hailo] (get_int, défauts = comportement de référence) :
#   HAILO_CHATTER_RATE_WINDOW     fenêtre de mesure du débit, en secondes (60)
#   HAILO_CHATTER_REFERENCE_MSGS  nb de messages/fenêtre au-delà duquel on bride (10)
#   HAILO_CHATTER_MIN_FACTOR_PCT  plancher du facteur, en % (10) -> proba mini = ratio*10%
# =============================================================================

# Enregistre un message de conversation sur un canal (pour le calcul de débit).
# À appeler pour CHAQUE message public conversationnel.
sub hailo_record_activity {
    my ($self, $channel) = @_;
    return unless defined($channel) && $channel ne '';
    my $now = time();
    my $buf = ($self->{_hailo_activity}{$channel} //= []);
    push @$buf, $now;
    # Bornage mémoire : on ne conserve que la dernière heure, et au plus 600 entrées.
    my $cutoff = $now - 3600;
    shift @$buf while @$buf && $buf->[0] < $cutoff;
    splice(@$buf, 0, scalar(@$buf) - 600) if @$buf > 600;
    return;
}

# Nombre de messages enregistrés dans la fenêtre des $window dernières secondes.
sub _hailo_recent_count {
    my ($self, $channel, $window) = @_;
    my $buf = $self->{_hailo_activity}{$channel} or return 0;
    my $cutoff = time() - $window;
    my $n = 0;
    for my $ts (@$buf) { $n++ if $ts >= $cutoff; }
    return $n;
}

# Lecture entière de config avec repli (utilise get_int si dispo).
sub _hailo_conf_int {
    my ($self, $key, $default, $min, $max) = @_;
    my $conf = $self->{conf};
    return $default unless $conf && $conf->can('get_int');
    return $conf->get_int($key, default => $default, min => $min, max => $max);
}

# Probabilité effective (0-100) modulée par le débit récent du canal.
sub _hailo_effective_pct {
    my ($self, $channel, $base) = @_;
    return 0 if !defined($base) || $base <= 0;
    $base = 100 if $base > 100;

    my $window = _hailo_conf_int($self, 'hailo.HAILO_CHATTER_RATE_WINDOW',    60,  5, 3600);
    my $ref    = _hailo_conf_int($self, 'hailo.HAILO_CHATTER_REFERENCE_MSGS', 10,  1, 10000);
    my $minpct = _hailo_conf_int($self, 'hailo.HAILO_CHATTER_MIN_FACTOR_PCT', 10,  1, 100);

    my $count  = _hailo_recent_count($self, $channel, $window);
    # Facteur de débit : 1.0 jusqu'à la référence, puis décroît en ref/count.
    my $factor = ($count <= $ref) ? 1.0 : ($ref / $count);
    my $floor  = $minpct / 100;
    $factor = $floor if $factor < $floor;

    my $eff = $base * $factor;
    $eff = 100 if $eff > 100;
    $eff = 0   if $eff < 0;
    return $eff;
}

# Décision finale : le bot doit-il chatter (HailoChatter) sur ce canal maintenant ?
# Renvoie 0 si le canal n'a pas de ratio configuré (-1) -> on retombe sur la
# branche d'apprentissage, comme avant.
sub hailo_should_chatter {
    my ($self, $channel) = @_;
    return 0 if $self->{_meta_ai_runtime}
        && $self->{_meta_ai_runtime}->channel_inflight($channel);
    my $ratio = $self->get_hailo_channel_ratio($channel);
    return 0 unless defined($ratio) && $ratio >= 0;   # -1 = non configuré
    my $eff = _hailo_effective_pct($self, $channel, $ratio);
    return (rand(100) < $eff) ? 1 : 0;
}



# hailo_chatter
# Get or set Hailo chatter ratio for a given channel.
# - Query: hailo_chatter [#channel]
# - Set:   hailo_chatter [#channel] <ratio 0-100>
#
# mb371-B1: since mb370 the value stored in HAILO_CHANNEL.ratio is the direct
# user-facing reply percentage.  The command must therefore read and write the
# same value.  Keeping the former `100 - ratio` conversion here would undo the
# mb370 runtime fix (for example, asking for 97% would store 3 and chatter at
# roughly 3% on a calm channel).
sub hailo_chatter_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # --- Auth / permission checks (Master+) ---
    my $user = $ctx->user // eval { $self->get_user_from_message($message) };

    unless ($user && $user->is_authenticated) {
        my $who = eval { $user->nickname } // $nick // "unknown";
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_chatter command attempt (user $who is not logged in)";
        noticeConsoleChan($self, $msg);
        botNotice(
            $self,
            $nick,
            "You must be logged to use this command - /msg "
              . $self->{irc}->nick_folded
              . " login username password"
        );
        return;
    }

    unless (eval { $user->has_level('Master') }) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || 'undef';
        my $who = eval { $user->nickname } // $nick;
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx hailo_chatter command attempt (command level [Master] for user $who [$lvl])";
        noticeConsoleChan($self, $msg);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # --- Resolve target channel ---
    my $target_chan = undef;

    # First arg can be a channel name
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        $target_chan = $channel if defined $channel && $channel =~ /^#/;
    }

    unless (defined $target_chan && $target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: hailo_chatter [#channel] <ratio 0-100>");
        return;
    }

    # --- If no numeric arg: just display current ratio ---
    my $is_query_only = 1;
    if (@args && defined $args[0] && $args[0] =~ /^\d+$/) {
        $is_query_only = 0;
    }

    if ($is_query_only) {
        my $stored_ratio = eval { get_hailo_channel_ratio($self, $target_chan) };
        if (!defined $stored_ratio || $stored_ratio == -1) {
            botNotice($self, $nick, "No Hailo chatter ratio set for $target_chan (using default behaviour).");
        } else {
            botNotice(
                $self,
                $nick,
                "Hailo chatter reply chance on $target_chan is currently ${stored_ratio}%."
            );
        }
        logBot($self, $message, $target_chan, "hailo_chatter", "show $target_chan");
        return 1;
    }

    # --- Set mode: hailo_chatter [#channel] <ratio> ---
    my $ratio = $args[0];

    unless (defined $ratio && $ratio =~ /^\d+$/) {
        botNotice($self, $nick, "Syntax: hailo_chatter [#channel] <ratio 0-100>");
        return;
    }
    if ($ratio > 100) {
        botNotice($self, $nick, "Syntax: hailo_chatter [#channel] <ratio 0-100>");
        botNotice($self, $nick, "ratio must be between 0 and 100");
        return;
    }

    # Check that chanset +HailoChatter is enabled
    my $id_chanset_list = eval { getIdChansetList($self, "HailoChatter") };
    unless ($id_chanset_list) {
        botNotice($self, $nick, "Chanset list HailoChatter is not defined.");
        return;
    }

    my $id_channel_set = eval { getIdChannelSet($self, $target_chan, $id_chanset_list) };
    unless ($id_channel_set) {
        botNotice($self, $nick, "Chanset +HailoChatter is not set on $target_chan (use: chanset $target_chan +HailoChatter).");
        return;
    }

    # mb371-B1: store the direct user-facing percentage.  The adaptive runtime
    # consumes this same value as its base probability.
    my $ret = eval { set_hailo_channel_ratio($self, $target_chan, $ratio) };
    if ($@) {
        $self->{logger}->log(1, "hailo_chatter_ctx(): set_hailo_channel_ratio died: $@");
        botNotice($self, $nick, "Internal error while setting Hailo chatter ratio.");
        return;
    }

    # set_hailo_channel_ratio returns 0 on success and undef on error
    if (defined $ret) {
        botNotice($self, $nick, "HailoChatter's ratio is now set to ${ratio}% on $target_chan");
        logBot($self, $message, $target_chan, "hailo_chatter", "set $target_chan $ratio");
        return 1;
    } else {
        botNotice($self, $nick, "Failed to update HailoChatter ratio on $target_chan.");
        return;
    }
}

# whereis <hostname|IP>


# ---------------------------------------------------------------------------
# check_birthdays_today()
# The scheduler collects nicknames in an isolated reader. Direct callers
# retain the synchronous announcement interface.
# ---------------------------------------------------------------------------
sub _birthday_message {
    my ($nick) = @_;
    return "Happy Birthday, $nick! \x034\x02<3\x0f";
}

sub check_birthdays_today {
    my ($self, $collect_only) = @_;

    my $dbh = Mediabot::Helpers::current_dbh($self);
    return unless $dbh;

    my @t   = localtime;
    my $mmdd = sprintf("%02d-%02d", $t[4]+1, $t[3]);  # MM-DD today

    # mb433-B1: les personnes nées un 29 février n'ont pas de date le
    # 3 années sur 4. Sans traitement, elles ne sont JAMAIS fêtées hors année
    # bissextile (le MM-DD du jour ne vaut jamais "02-29"). Convention (cohérente
    # avec le "prochain 29 février valide" de mb399) : on observe leur
    # anniversaire le 28 février des années NON bissextiles. On construit donc
    # la liste des MM-DD à faire matcher aujourd'hui.
    my $year    = $t[5] + 1900;
    my $is_leap = ($year % 4 == 0 && ($year % 100 != 0 || $year % 400 == 0)) ? 1 : 0;
    my @match_mmdd = ($mmdd);
    push @match_mmdd, '02-29' if !$is_leap && $mmdd eq '02-28';

    # Match both MM-DD and YYYY-MM-DD formats, pour chaque MM-DD observé.
    my $where = join(' OR ', ('birthday = ? OR birthday LIKE ?') x scalar(@match_mmdd));
    my @binds = map { ($_, "%-$_") } @match_mmdd;
    my %observed = map { $_ => 1 } @match_mmdd;
    my ($sth, @bdays);
    my $read_ok = eval {
        $sth = $dbh->prepare(qq{
            SELECT nickname, birthday
            FROM USER
            WHERE birthday IS NOT NULL
              AND ($where)
        }) or die "prepare failed\n";
        $sth->execute(@binds) or die "execute failed\n";
        while (my $row = $sth->fetchrow_hashref) {
            my ($month, $day) = _birthday_mmdd_from_value($row->{birthday});
            next unless defined($month) && $observed{"$month-$day"};
            push @bdays, $row->{nickname};
        }
        # A failed fetch can look like EOF until the statement error is checked.
        die "fetch failed\n" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($read_ok) {
        eval { $self->{logger}->log(1, "check_birthdays_today() database read failed.") }
            if $self->{logger};
        return;
    }

    return \@bdays if $collect_only;
    return unless @bdays;

    # Announce on all auto-join channels
    for my $chan_name (keys %{ $self->{channels} || {} }) {
        my $chan = $self->{channels}{lc $chan_name};
        next unless $chan && $chan->get_auto_join;

        for my $nick (@bdays) {
            $self->{logger}->log(2, "Birthday: $nick on $chan_name");
            Mediabot::Helpers::botPrivmsg($self, $chan_name,
                _birthday_message($nick));
        }
    }
}


1;
