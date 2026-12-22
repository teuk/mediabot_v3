package Mediabot::CommunityState;

# =============================================================================
# Mediabot::CommunityState
# =============================================================================
# mb677: cohesive extraction of community-state commands from UserCommands.
#
# The historical Mediabot::UserCommands symbols remain imported there so the
# dispatcher, plugins, tests and external callers keep the same API while the
# implementation lives here. Runtime helper trampolines deliberately resolve
# through Mediabot::UserCommands so existing local mocks/overrides keep working.
# =============================================================================

use strict;
use warnings;
use utf8;
use Unicode::Normalize qw(NFC);
use Mediabot::IRC::Text qw(decode_irc_text);
use Exporter 'import';
use Time::Local ();
use Mediabot::Helpers ();
use Mediabot::Reminder::Repository ();
use Mediabot::Reminder::Dispatch ();
use Mediabot::IRC::DeliveryContext qw(delivery_context_current);

our @EXPORT_OK = qw(
    mbRemind_ctx
    mbRemindList_ctx
    mbRemindCancel_ctx
    mbRemindSnooze_ctx
    deliverReminders
    mbPoll_ctx
    mbVote_ctx
    mbPollResult_ctx
    mbPollStop_ctx
    mbPollExtend_ctx
    mbPollStatus_ctx
    mbPollVoters_ctx
    mbUnvote_ctx
    _notes_ensure_loaded
    mbNote_ctx
    mbNotes_ctx
    _factoid_id_channel
    _factoid_enabled
    mbLearn_ctx
    mbWhatis_ctx
    mbForget_ctx
    mbFactoids_ctx
    mbFactoid_ctx
);

# Compatibility bridges: resolve through UserCommands at CALL time. This is
# intentional: old tests/plugins may locally override these historical symbols.
sub botPrivmsg            { goto &Mediabot::UserCommands::botPrivmsg }
sub botNotice             { goto &Mediabot::UserCommands::botNotice }
sub logBot                { goto &Mediabot::UserCommands::logBot }
sub _seconds_to_human     { goto &Mediabot::UserCommands::_seconds_to_human }
sub isIrcChannelTarget    { goto &Mediabot::UserCommands::isIrcChannelTarget }
sub truncate_utf8         { goto &Mediabot::UserCommands::truncate_utf8 }
sub getIdUserChannelLevel { goto &Mediabot::UserCommands::getIdUserChannelLevel }

# MB963: HH:MM schedules follow the server's local calendar, not fixed 24-hour
# durations. Use UTC noon only to advance calendar dates, then resolve each
# requested wall time locally. Time::Local normalizes a DST gap forward and
# selects the first occurrence of a repeated time. Keep the existing >60s guard.
sub _reminder_next_epoch {
    my ($now, $hour, $minute, $weekday, $next_week) = @_;
    die "reminder_calendar\n" unless $hour >= 0 && $hour < 24
        && $minute >= 0 && $minute < 60
        && (!defined($weekday) || ($weekday >= 0 && $weekday <= 6));
    my @today = localtime($now);
    my $days = defined($weekday) ? ($weekday - $today[6] + 7) % 7 : 0;
    $days = 7 if defined($weekday) && $next_week && $days == 0;
    my $date = Time::Local::timegm(0, 0, 12, $today[3], $today[4], $today[5] + 1900);
    for (1 .. 2) {
        my @day = gmtime($date + $days * 86400);
        my $epoch = Time::Local::timelocal(0, $minute, $hour, $day[3], $day[4], $day[5] + 1900);
        return $epoch if $epoch > $now + 60;
        $days += defined($weekday) ? 7 : 1;
    }
    die "reminder_calendar\n";
}

# Parse an entire relative duration. Each unit may appear once.
sub _reminder_duration_seconds {
    my ($token) = @_;
    return unless $token =~ /\A\+?(?:[0-9]+[dhms])+\z/;
    my %scale = (d => 86400, h => 3600, m => 60, s => 1);
    my %seen;
    my $seconds = 0;
    while ($token =~ /([0-9]+)([dhms])/g) {
        my ($amount, $unit) = ($1, $2);
        return if $seen{$unit}++;
        $seconds += $amount * $scale{$unit};
    }
    return $seconds;
}

# Resolve a one-off prefix against the supplied time. Return the message
# to store and its delay, or a notice explaining why it cannot be stored.
sub _reminder_one_off_schedule {
    my ($message, $now) = @_;
    my $delay_secs;
    # Recognize complete duration-shaped tokens, including negative and
    # fractional amounts, so invalid schedules reach the existing rejection.
    my $amount = qr/[+-]?(?:\d+(?:[.,]\d+)?|[.,]\d+)/;
    if ($message =~ s/^(?:dans|in)\s+((?:${amount}[wdhms])+)(?:\s+|\z)//i) {
        my $token = lc($1);
        if ($token =~ /\A\+?([0-9]+)w\z/) {
            $delay_secs = $1 * 7 * 86400;
        } else {
            $delay_secs = _reminder_duration_seconds($token) // 0;
        }
    } elsif ($message =~ s/^tomorrow\s+//i) {
        $delay_secs = 86400;
    } elsif ($message =~ s/^at\s+(\d+(?::\d*)+)(?:\s+|\z)//i) {
        # Reserve numeric clock tokens so typos cannot become immediate reminders.
        my $clock = $1;
        my ($hh, $mm) = $clock =~ /\A([0-9]{1,2}):([0-9]{2})\z/;
        unless (defined($hh) && $hh < 24 && $mm < 60) {
            return (undef, undef, 'Invalid time. Use: at HH:MM (00:00-23:59)');
        }
        $delay_secs = _reminder_next_epoch($now, $hh, $mm) - $now;
    } else {
        return ($message, 0, undef);
    }

    my $deliver_at = $now + $delay_secs;
    return (undef, undef, 'Invalid delay. Use a positive, representable delay.')
        unless $delay_secs > 0 && "$deliver_at" =~ /\A[0-9]+\z/;
    return (undef, undef, 'Missing reminder text after the schedule.')
        unless length $message;
    return ("[at:$deliver_at] $message", $delay_secs, undef);
}

# The compact formatter already includes minutes below a day and seconds
# below an hour. Restore the remaining nonzero units for reminder deadlines.
sub _reminder_duration_text {
    my ($seconds) = @_;
    my $text = _seconds_to_human($seconds);
    my $minutes = int(($seconds % 3600) / 60);
    my $remainder = $seconds % 60;
    $text .= " ${minutes}m" if $seconds >= 86400 && $minutes;
    $text .= " ${remainder}s" if $seconds >= 3600 && $remainder;
    return $text;
}

# Keep BIGINT UNSIGNED identifiers exact when binding SQL parameters.
sub _reminder_id {
    my ($raw) = @_;
    return unless defined($raw) && !ref($raw);
    my ($id) = $raw =~ /\A0*([1-9][0-9]{0,19})\z/;
    return unless defined $id;
    return if length($id) == 20 && $id gt '18446744073709551615';
    return $id;
}

# SQL DATETIME values use the local clock. Older date-only rows retain
# their noon reference because their creation time is unknown.
sub _reminder_age_label {
    my ($created_at, $now) = @_;
    return '' unless defined $created_at;
    my ($year, $month, $day, $hour, $minute, $second) = $created_at =~
        /\A([0-9]{4})-([0-9]{2})-([0-9]{2})(?: ([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.[0-9]+)?)?\z/;
    return '' unless defined $year;
    my $epoch = eval {
        Time::Local::timelocal($second // 0, $minute // 0, $hour // 12,
            $day, $month - 1, $year);
    };
    return '' unless defined($epoch) && $now >= $epoch;
    my $elapsed = $now - $epoch;
    my $years = int($elapsed / 31536000);
    my $months = int(($elapsed % 31536000) / 2592000);
    my $days = int(($elapsed % 2592000) / 86400);
    return ", ${years}y ${months}m ago" if $years;
    return ", ${months}m ${days}d ago" if $months;
    return $days ? ", ${days}d ago" : '';
}

# List and delivery must agree on which leading text is recurrence metadata.
# Return the body and its display label first; delivery also needs the schedule.
sub _reminder_read_recurrence {
    my ($body) = @_;
    if ($body =~ s/^\[daily:([0-9]{2}:[0-9]{2})\]\s*//) {
        my $time = $1;
        return ($body, " [daily $time]", 'daily', $time, undef);
    }
    if ($body =~ s/^\[weekly:([0-6]):([0-9]{2}:[0-9]{2})\]\s*//) {
        my ($day, $time) = ($1, $2);
        my @days = qw(Sun Mon Tue Wed Thu Fri Sat);
        return ($body, " [weekly $days[$day] $time]", 'weekly', $time, $day);
    }
    return ($body, '', undef, undef, undef);
}

# Creation can put the deadline after recurrence or urgency; snooze puts it
# first. Remove only that deadline, preserving the remaining tags and body.
sub _reminder_without_deadline {
    my ($text) = @_;
    $text //= '';
    return (undef, $text) unless $text =~ s{
        \A ( (?: \[(?:!|daily:[0-9]{2}:[0-9]{2}|weekly:[0-6]:[0-9]{2}:[0-9]{2})\]\s+ )* )
        \[at:([0-9]+)\] (?:\s+|\z)
    }{$1}x;
    return ($2, $text);
}

# ---------------------------------------------------------------------------
# mbRemind_ctx --- !remind <nick> <message>
# Store a memo in DB; deliver it next time the target nick speaks.
# Requires table: CREATE TABLE REMINDERS (
#   id_reminder INT AUTO_INCREMENT PRIMARY KEY,
#   id_channel INT NOT NULL,
#   from_nick VARCHAR(64) NOT NULL,
#   to_nick VARCHAR(64) NOT NULL,
#   message VARCHAR(512) NOT NULL,
#   created_at DATETIME DEFAULT NOW(),
#   delivered TINYINT DEFAULT 0
# );
# ---------------------------------------------------------------------------
sub mbRemind_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # V9: !remind show — see reminders set FOR the caller (by others)
    if (@args && lc($args[0]) eq 'show') {
        my $scope = isIrcChannelTarget($channel) ? $channel : undef;
        my $dbh = Mediabot::Helpers::current_dbh($self);
        unless ($dbh) { botNotice($self, $nick, 'Database error.'); return; }
        my $rows = Mediabot::Reminder::Repository::incoming_summary($dbh, $nick, $scope);
        unless (defined $rows) {
            eval { $self->{logger}->log(1, "mbRemind_ctx(show) database read failed.") }
                if $self->{logger};
            botNotice($self, $nick, 'Database error.');
            return;
        }
        if (@$rows) {
            botNotice($self, $nick, 'Reminders set for you:');
            for my $r (@$rows) {
                botNotice($self, $nick, "  [#$r->{id_reminder}] from $r->{from_nick}: $r->{message}");
            }
        } else {
            botNotice($self, $nick, 'No pending reminders set for you.');
        }
        return 1;
    }

    # K1: subcommands list and cancel
    if (@args && lc($args[0]) eq 'list') {
        my $scope = isIrcChannelTarget($channel) ? $channel : undef;
        my $dbh = Mediabot::Helpers::current_dbh($self);
        unless ($dbh) { botNotice($self, $nick, 'Database error.'); return; }
        my $rows = Mediabot::Reminder::Repository::outgoing_summary($dbh, $nick, $scope);
        unless (defined $rows) {
            eval { $self->{logger}->log(1, "mbRemind_ctx(list) database read failed.") }
                if $self->{logger};
            botNotice($self, $nick, 'Database error.');
            return;
        }
        if (@$rows) {
            botNotice($self, $nick, 'Pending reminders:');
            for my $r (@$rows) {
                botNotice($self, $nick,
                    "  [#$r->{id_reminder}] for $r->{to_nick}: $r->{message}");
            }
        } else {
            botNotice($self, $nick, 'No pending reminders.');
        }
        return 1;
    }

    if (@args && lc($args[0]) eq 'cancel') {
        shift @args;
        return mbRemindCancel_ctx($ctx, \@args);
    }

    # X6: !remind ! <nick> <msg> — high-priority reminder
    my $remind_urgent = (@args && $args[0] eq '!') ? do { shift @args; 1 } : 0;

    # mb87-IMP1: !remind daily HH:MM <msg> — rappel récurrent quotidien (auto-recréé à la livraison)
    my $remind_daily = 0;
    my $daily_hhmm   = '';
    if (@args && lc($args[0]) eq 'daily') {
        shift @args;
        if (@args && $args[0] =~ /\A([0-9]{1,2}):([0-9]{2})\z/) {
            my ($hh, $mm) = (int($1), int($2));
            if ($hh < 24 && $mm < 60) {
                $daily_hhmm  = sprintf('%02d:%02d', $hh, $mm);
                $remind_daily = 1;
                shift @args;
            } else {
                botNotice($self, $nick, "Invalid time for daily remind. Use: remind daily HH:MM <nick> <msg>");
                return;
            }
        } else {
            botNotice($self, $nick, "Syntax: remind daily HH:MM <nick> <message>");
            return;
        }
    }

    # mb90-IMP1: !remind weekly <DOW> HH:MM <nick> <msg> — rappel récurrent hebdomadaire
    my $remind_weekly = 0;
    my $weekly_dow    = '';   # 0=Sun..6=Sat
    my $weekly_hhmm   = '';
    if (@args && lc($args[0]) eq 'weekly') {
        shift @args;
        my %dow_map = ( sun => 0, mon => 1, tue => 2, wed => 3, thu => 4, fri => 5, sat => 6,
                        sunday=>0, monday=>1, tuesday=>2, wednesday=>3, thursday=>4, friday=>5, saturday=>6,
                        lun=>1, mar=>2, mer=>3, jeu=>4, ven=>5, sam=>6, dim=>0 );
        if (@args && exists $dow_map{lc($args[0])}) {
            $weekly_dow = $dow_map{lc(shift @args)};
            if (@args && $args[0] =~ /\A([0-9]{1,2}):([0-9]{2})\z/) {
                my ($hh, $mm) = (int($1), int($2));
                if ($hh < 24 && $mm < 60) {
                    $weekly_hhmm  = sprintf('%02d:%02d', $hh, $mm);
                    $remind_weekly = 1;
                    shift @args;
                } else {
                    botNotice($self, $nick, "Invalid time. Use: remind weekly <day> HH:MM <nick> <msg>");
                    return;
                }
            } else {
                botNotice($self, $nick, "Syntax: remind weekly <day> HH:MM <nick> <msg>  (day: mon, tue, wed...)");
                return;
            }
        } else {
            botNotice($self, $nick, "Syntax: remind weekly <day> HH:MM <nick> <msg>  (day: mon, tue, wed...)");
            return;
        }
    }

    my $target  = shift @args;
    my $message = join(' ', @args);
    $message =~ s/^\s+|\s+$//g;
    # MB961: control tags are metadata, never a substitute for message text.
    unless (defined $target && $target ne '' && $message ne '') {
        botNotice($self, $nick, "Syntax: remind <nick> <msg>  |  remind daily HH:MM <nick> <msg>  |  remind weekly <day> HH:MM <nick> <msg>  |  remind list  |  remind cancel <id>/all");
        return;
    }
    $message = '[!] ' . $message if $remind_urgent;
    # mb87-IMP1: tag daily pour réinsertion automatique lors de la livraison
    $message = "[daily:$daily_hhmm] $message" if $remind_daily;
    # mb90-IMP1: tag weekly pour réinsertion hebdomadaire
    $message = "[weekly:$weekly_dow:$weekly_hhmm] $message" if $remind_weekly;

    # mb161-B2: calculer la PREMIERE occurrence des le depart.
    #
    # Avant ce fix, un `!remind daily 09:00 bob standup` cree a 14h00
    # n'inserait AUCUN tag [at:TS] -> deliverReminders le delivrait
    # immediatement (des que bob parlait, ex. 14h05) au lieu d'attendre
    # 09:00 le lendemain. Seules les RE-insertions (apres premiere
    # livraison) portaient le [at:TS] correct. Idem weekly : cree un mardi
    # pour 'weekly mon 10:00', il partait le mardi meme au premier message.
    #
    # On reutilise exactement la meme logique de calcul que la reinsertion
    # dans deliverReminders pour garantir la coherence.
    if ($remind_daily) {
        my ($hh, $mm) = split /:/, $daily_hhmm;
        my $first_ts = _reminder_next_epoch(time(), $hh, $mm);
        $message =~ s/^(\[daily:\d{2}:\d{2}\])\s*/$1 [at:$first_ts] /;
    }
    elsif ($remind_weekly) {
        my ($hh, $mm) = split /:/, $weekly_hhmm;
        my $first_ts = _reminder_next_epoch(time(), $hh, $mm, $weekly_dow);
        $message =~ s/^(\[weekly:\d:\d{2}:\d{2}\])\s*/$1 [at:$first_ts] /;
    }

    # IMP8: limit pending reminders per sender (max 10) to prevent spam
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database error.'); return; }
    {
        my $pending = Mediabot::Reminder::Repository::pending_count_for_sender($dbh, $nick);
        unless (defined $pending) {
            eval { $self->{logger}->log(1, 'mbRemind_ctx() reminder quota read failed.') }
                if $self->{logger};
            botNotice($self, $nick, 'Database error.');
            return;
        }
        if ($pending >= 10) {
            botNotice($self, $nick,
                "You already have 10 pending reminders. Cancel some before adding more.");
            return 1;
        }
    }

    if (length($message) > 512) {
        botNotice($self, $nick, "Message too long (max 512 chars).");
        return;
    }

    if (lc($target) eq lc($nick)) {
        botNotice($self, $nick, "You can't remind yourself.");
        return;
    }

    # mb92-B3: valider que le nick destinataire est connu (nicklist canal OU USER_SEEN)
    # On évite de créer des reminders pour des nicks fantômes mal orthographiés.
    {
        my $target_known = 0;
        # 1. Vérifier la nicklist en mémoire (le plus rapide)
        if (isIrcChannelTarget($channel)) {
            my @chan_nicks = eval { $self->gethChannelsNicksOnChan($channel) };
            $target_known = 1 if grep { defined($_) && lc($_) eq lc($target) } @chan_nicks;
        }
        $target_known = 1 if !$target_known && $self->{_seen_writer}
            && Mediabot::Users::SeenWriter::pending($self, $target);
        # 2. Sinon, vérifier USER_SEEN (nick a déjà parlé sur un canal commun)
        unless ($target_known) {
            my $sth_seen = $dbh->prepare(
                'SELECT 1 FROM USER_SEEN WHERE nick = ? LIMIT 1'
            );
            if ($sth_seen && $sth_seen->execute(lc($target))) {
                $target_known = 1 if $sth_seen->fetchrow_array;
                $sth_seen->finish;
            }
        }
        # 3. Sinon, vérifier la table USER (nick enregistré)
        unless ($target_known) {
            my $sth_user = $dbh->prepare(
                'SELECT 1 FROM USER WHERE nickname = ? LIMIT 1'
            );
            if ($sth_user && $sth_user->execute(lc($target))) {
                $target_known = 1 if $sth_user->fetchrow_array;
                $sth_user->finish;
            }
        }
        unless ($target_known) {
            botNotice($self, $nick,
                "Unknown nick '$target'. The remind was not created.");
            return;
        }
    }

    # Urgency is metadata, not part of a one-off reminder's scheduling text.
    # Recurring reminders already carry their own calendar metadata.
    my $urgent_delay = $remind_urgent && !$remind_daily && !$remind_weekly;
    $message =~ s/^\[!\] // if $urgent_delay;

    my ($scheduled_message, $delay_secs, $schedule_error) =
        _reminder_one_off_schedule($message, time());
    if (defined $schedule_error) {
        botNotice($self, $nick, $schedule_error);
        return;
    }
    $message = $scheduled_message;
    $message = '[!] ' . $message if $urgent_delay;
    # Include scheduling metadata in the existing VARCHAR(512) budget.
    if (length($message) > 512) {
        botNotice($self, $nick, "Message too long (max 512 chars).");
        return;
    }

    # Fetch id_channel inline (getIdChannel is in ChannelCommands scope)
    # mb414-R1: id canal via le helper central (cache d'abord, mb411).
    my $id_channel = Mediabot::Helpers::channel_id_cached($self, $channel);
    unless ($id_channel) {
        botNotice($self, $nick, "Channel not found.");
        return;
    }

    Mediabot::Reminder::Dispatch::invalidate($self);
    unless (Mediabot::Reminder::Repository::insert_pending($dbh, $id_channel, lc($nick), lc($target), $message)) {
        eval { $self->{logger}->log(1, 'mbRemind_ctx() reminder insert not confirmed.') };
        botNotice($self, $nick, "Database error.");
        return;
    }

    # S2: include delay info in confirmation
    # mb161-IMP1: pour daily/weekly, afficher la premiere occurrence calculee
    # (le [at:TS] insere par mb161-B2) au lieu d'un message generique.
    my $delay_info = '';
    if ($delay_secs > 0) {
        $delay_info = ' (due in ' . _reminder_duration_text($delay_secs) . ')';
    }
    elsif (($remind_daily || $remind_weekly) && $message =~ /\[at:(\d+)\]/) {
        my $first_in = $1 - time();
        $delay_info = ' (first due in ' . _reminder_duration_text($first_in)
            . "; delivered when $target joins or speaks here)"
            if $first_in > 0;
    }
    botNotice($self, $nick, "Reminder set for $target$delay_info.");
    logBot($self, $ctx->message, $channel, 'remind', "$target: $message");
    return 1;
}

# ---------------------------------------------------------------------------
# deliverReminders($self, $nick, $channel)
# Public messages and JOIN events share this delivery path.
# ---------------------------------------------------------------------------
sub deliverReminders {
    my ($self, $nick, $channel, $trigger) = @_;

    if ($self->{loop}) {
        return Mediabot::Reminder::Dispatch::enqueue($self, $nick, $channel, \&_deliver_candidates, $trigger);
    }
    # Direct callers without an event loop retain synchronous delivery.

    my $dbh = Mediabot::Helpers::current_dbh($self);
    return unless $dbh;
    # mb414-R1: id canal via le helper central (cache d'abord, mb411).
    my $id_channel = Mediabot::Helpers::channel_id_cached($self, $channel);
    return unless $id_channel;

    my $candidates = Mediabot::Reminder::Repository::pending_candidates($dbh, $id_channel, $nick);
    unless (defined $candidates) {
        eval { $self->{logger}->log(1, 'deliverReminders: pending reminder read failed') };
        return;
    }

    return _deliver_candidates($self, $nick, $channel, $id_channel, $candidates);
}

sub _deliver_candidates {
    my ($self, $nick, $channel, $id_channel, $candidates, $binding) = @_;
    # Later due rows can follow scheduled rows within the 20-row scan.
    my @pending;
    for my $row (@$candidates) {
        my ($deadline, $message) = _reminder_without_deadline($row->{message});
        next if defined($deadline) && time() < $deadline;
        push @pending, [$row, $message];
        last if @pending >= 3;     # limite anti-flood preservee
    }
    return unless @pending;

    for my $pending (@pending) {
        last if $binding && !delivery_context_current($self, $binding);
        my $dbh = Mediabot::Helpers::current_dbh($self) or last;
        my ($r, $message) = @$pending;
        my $stored_message = $r->{message};
        # Claim BEFORE offering output: a transport exception may follow a partial
        # send. Only an explicit refusal below permits a conditional release.
        my ($claimed, $error, $lock_timeout) = Mediabot::Reminder::Repository::claim_pending(
            $dbh, $r->{id_reminder}, $stored_message, $id_channel, $nick, $r->{from_nick});
        if (defined $error) {
            $self->{logger}->log(1, "deliverReminders: UPDATE failed for id=$r->{id_reminder}: $error");
            return 'claim_lock_timeout' if $lock_timeout && $binding;
            last if $lock_timeout;
        }
        next unless $claimed;
        my $ago_str = _reminder_age_label($r->{created_at}, time());
        my ($display_msg, $recur_tag, $schedule, $hhmm, $weekday) =
            _reminder_read_recurrence($message);
        my $accepted = botPrivmsg($self, $channel,
            "$nick: reminder from $r->{from_nick} ($r->{created_at}$ago_str)$recur_tag: $display_msg",
            ($binding ? ({delivery_context => $binding}) : ()));
        unless ($accepted) {
            # MB1100: filtering/full queues refuse before any wire attempt.
            my $live = Mediabot::Helpers::current_dbh($self);
            Mediabot::Reminder::Dispatch::invalidate($self);
            my @snapshot = ($r->{id_reminder}, $id_channel, $nick, $r->{from_nick}, $stored_message);
            my ($pending, $timeout) = $live && Mediabot::Reminder::Repository::release_claim(
                $live, @snapshot);
            eval { $self->{logger}->log($pending ? 3 : 1,
                "deliverReminders: output refused; "
                . ($pending ? "reminder kept pending" : "claim release not confirmed")
                . " id=$r->{id_reminder}") } if $self->{logger};
            if ($timeout) {
                Mediabot::Reminder::Dispatch::retry_release($self, $live, @snapshot);
                return 'claim_lock_timeout' if $binding;
                last;
            }
            next; # No recurrence until output has accepted this occurrence.
        }

        # Only recurring reminders need the post-send state check.
        next unless defined $schedule;

        $dbh = Mediabot::Helpers::current_dbh($self);
        my $delivered = $dbh && Mediabot::Reminder::Repository::was_delivered($dbh, $r->{id_reminder});
        unless (defined $delivered) {
            eval { $self->{logger}->log(1,
                "deliverReminders: recurrence state unavailable id=$r->{id_reminder}") }
                if $self->{logger};
            next;
        }
        next unless $delivered;
        my ($hh, $mm) = split /:/, $hhmm;
        my @week = defined($weekday) ? ($weekday, 1) : ();
        my $next_ts = eval { _reminder_next_epoch(time(), $hh, $mm, @week) };
        unless (defined $next_ts) {
            $self->{logger}->log(1, "$schedule remind has an invalid local schedule");
            next;
        }
        my $when = defined($weekday) ? "dow=$weekday $hhmm" : $hhmm;
        my $tag = defined($weekday) ? "[weekly:$weekday:$hhmm]" : "[daily:$hhmm]";
        my $next_msg = "$tag [at:$next_ts] $display_msg";
        Mediabot::Reminder::Dispatch::invalidate($self);
        if (Mediabot::Reminder::Repository::insert_pending($dbh, $id_channel, $r->{from_nick}, lc($nick), $next_msg)) {
            $self->{logger}->log(3, "$schedule remind re-scheduled for $nick at $when (next: $next_ts)");
        } else {
            eval { $self->{logger}->log(1,
                "deliverReminders: $schedule recurrence insert not confirmed id=$r->{id_reminder}") };
        }
    }  # end for @pending
}  # end sub _deliver_candidates

# ---------------------------------------------------------------------------
# mbRemindList_ctx --- !remindlist
# Show pending reminders sent by the calling nick.
# ---------------------------------------------------------------------------
sub mbRemindList_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    my $scope = isIrcChannelTarget($channel) ? $channel : undef;
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database error.'); return; }
    my $rows = Mediabot::Reminder::Repository::outgoing_chronological($dbh, $nick, $scope);
    unless (defined $rows) {
        eval { $self->{logger}->log(1, "mbRemindList_ctx() database read failed.") }
            if $self->{logger};
        botNotice($self, $nick, 'Database error.');
        return;
    }

    unless (@$rows) {
        botNotice($self, $nick, 'No pending reminders.');
        return 1;
    }

    # CC7: enriched listing — remaining time + urgent flag
    my $total = scalar(@$rows);
    botNotice($self, $nick, "$total pending reminder(s) you have set:");
    for my $r (@$rows) {
        my ($deadline, $msg) = _reminder_without_deadline($r->{message});
        $msg =~ s/^\s+|\s+$//g;
        my $recur_tag;
        ($msg, $recur_tag) = _reminder_read_recurrence($msg);
        my $due_str = '';
        if (defined $deadline) {
            my $sl = $deadline - time();
            $due_str = $sl > 0
                ? ' [in ' . _reminder_duration_text($sl) . ']'
                : ' [overdue ' . _reminder_duration_text(-$sl) . ' ago]';
        }
        my $urgent = ($msg =~ /^\[!\]/) ? ' [URGENT]' : '';
        $msg =~ s/^\[!\]\s*//;
        botNotice($self, $nick, sprintf('  #%s -> %s%s%s: "%s"%s',
            $r->{id_reminder}, $r->{to_nick}, $due_str, $recur_tag, $msg, $urgent));
    }
    return 1;
}


# ---------------------------------------------------------------------------
# mbRemindSnooze_ctx --- !remindsnooze <id> <+delay>  (FF7)
# Postpone a pending reminder. Delay format: 1h, 30m, 2h30m, 1d.
# ---------------------------------------------------------------------------
sub mbRemindSnooze_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $id = _reminder_id(shift @args);
    my $delay_str = shift @args;
    unless (defined($id)
        && defined($delay_str) && !ref($delay_str) && !@args) {
        botNotice($self, $nick, 'Syntax: remindsnooze <id> <delay>  (e.g. 10 30m or 3 2h)');
        return;
    }
    my $secs = _reminder_duration_seconds($delay_str);
    my $new_ts = defined($secs) ? time() + $secs : undef;
    # A huge delay can overflow to Inf/scientific notation, which the delivery
    # parser would not recognize as an [at:digits] tag and could deliver now.
    unless (defined($secs) && $secs > 0 && "$new_ts" =~ /\A[0-9]+\z/) {
        botNotice($self, $nick, "Invalid delay '$delay_str'. Use 1h, 30m, 2h30m, 1d...");
        return;
    }
    # Keep snooze SQL simple and portable: fetch current message, rewrite the
    # [at:TS] prefix in Perl, then update the message with a normal placeholder.
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database error.'); return; }
    my $read_pending = sub {
        my $sth_get = $dbh->prepare(
            'SELECT message FROM REMINDERS WHERE id_reminder = ? AND from_nick = ? AND delivered = 0'
        ) or die 'reminder lookup prepare failed';
        my $row;
        my $ok = eval {
            $sth_get->execute($id, lc($nick)) or die 'reminder lookup execute failed';
            $row = $sth_get->fetchrow_hashref;
            die 'reminder lookup fetch failed' if $sth_get->err;
            1;
        };
        my $error = $@;
        eval { $sth_get->finish };
        die $error unless $ok;
        return $row;
    };
    my $row;
    my $read_ok = eval { $row = $read_pending->(); 1 };
    unless ($read_ok) {
        botNotice($self, $nick, 'DB error.'); return;
    }
    unless ($row) {
        botNotice($self, $nick, "Reminder #$id not found or already delivered."); return;
    }
    my $stored_message = $row->{message} // '';
    my (undef, $msg) = _reminder_without_deadline($stored_message);
    $msg =~ s/^\s+|\s+$//g;           # trim
    my $new_msg = "[at:$new_ts] $msg";
    # MB1373: adding a deadline (or replacing it with more digits) can exceed
    # VARCHAR(512), even when the original reminder fit at creation.
    if (length($new_msg) > 512) {
        botNotice($self, $nick, 'Cannot snooze: message too long with the new deadline (max 512 chars).');
        return;
    }
    my ($sth2, $rows);
    Mediabot::Reminder::Dispatch::invalidate($self);
    my $update_ok = eval {
        $sth2 = $dbh->prepare(
            # Match the exact snapshot even under a case-insensitive SQL collation.
            'UPDATE REMINDERS SET message = ? WHERE id_reminder = ? AND from_nick = ? AND delivered = 0 AND HEX(message) = HEX(?)'
        ) or die 'reminder update prepare failed';
        $sth2->execute($new_msg, $id, lc($nick), $stored_message) or die 'reminder update execute failed';
        $rows = $sth2->rows;
        1;
    };
    eval { $sth2->finish } if $sth2;
    unless ($update_ok) {
        botNotice($self, $nick, 'DB error updating reminder.'); return;
    }
    if (!defined($rows) || $rows <= 0) {
        # Delivery/cancellation may win after the initial SELECT. A DBI 0E0
        # is also valid for an identical snooze: acknowledge that only after
        # verifying the same pending message, without reviving a claimed row.
        my $current;
        my $confirmed = eval { $current = $read_pending->(); 1 };
        unless ($confirmed) {
            botNotice($self, $nick, 'DB error updating reminder.'); return;
        }
        unless ($current && defined($current->{message}) && $current->{message} eq $new_msg) {
            botNotice($self, $nick, "Reminder #$id changed or is no longer pending."); return;
        }
    }
    my $duration = $secs < 60 ? "${secs}s"
        : sprintf('%dh%02dm', int($secs/3600), int(($secs%3600)/60));
    $duration .= sprintf('%02ds', $secs % 60) if $secs >= 60 && $secs % 60;
    botNotice($self, $nick, "Reminder #$id snoozed for $duration.");
    return 1;
}

# ---------------------------------------------------------------------------
# mbRemindCancel_ctx --- !remind cancel <id>|all
# Only pending reminders created by the calling nick can be cancelled.
# ---------------------------------------------------------------------------
sub mbRemindCancel_ctx {
    my ($ctx, $args) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    $args //= $ctx->args;
    my ($id, $all);
    if (ref($args) eq 'ARRAY' && @$args == 1 && defined($args->[0]) && !ref($args->[0])) {
        my $arg = $args->[0];
        $all = lc($arg) eq 'all';
        $id = _reminder_id($arg) unless $all;
    }
    unless ($all || defined($id)) {
        botNotice($self, $nick, 'Syntax: remind cancel <id>|all  (see !remindlist)');
        return;
    }

    my $target = $all ? 'all' : $id;
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database error.'); return; }
    my $rows = Mediabot::Reminder::Repository::cancel_pending($dbh, $nick, $target);
    unless (defined $rows) {
        eval { $self->{logger}->log(1, 'mbRemindCancel_ctx() database write failed.') }
            if $self->{logger};
        botNotice($self, $nick, 'Database error.');
        return;
    }

    if ($all) {
        botNotice($self, $nick, sprintf('%d pending reminder(s) cancelled.', $rows));
    } elsif ($rows > 0) {
        botNotice($self, $nick, "Reminder #$id cancelled.");
    } else {
        botNotice($self, $nick, "Reminder #$id not found or already delivered.");
    }
    eval { logBot($self, $ctx->message, $channel, 'remind_cancel', $target) }
        if $rows > 0;
    return 1;
}

# ---------------------------------------------------------------------------
# mbPoll_ctx --- !poll <question> | opt1 | opt2 ...
# mbVote_ctx --- !vote <n>


# ---------------------------------------------------------------------------
# mbPollVoters_ctx --- !pollvoters  (EE7)
# Show detailed vote breakdown. Requires Master level.
# ---------------------------------------------------------------------------
# MB1034: all poll operations share the lc-based channel-cache identity.
# Keep the original target for replies/audit; do not guess a server's
# negotiated punctuation mapping or merge unrelated channel names.
sub mbPollVoters_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    return unless $ctx->require_level('Master');
    my $poll = $self->{_polls}{lc($channel // '')};
    # Like pollresult, observe expiry while keeping the final ballots readable.
    _expire_poll_if_due($self, $channel, $poll, 1);
    unless ($poll && %{ $poll->{votes} // {} }) {
        botNotice($self, $nick, 'No poll or no votes on this channel.'); return 1;
    }
    botNotice($self, $nick,
        "Vote breakdown for \"$poll->{question}\":");
    # Group voters by option index
    my %by_opt;
    for my $voter (sort keys %{ $poll->{votes} }) {
        my $idx = $poll->{votes}{$voter};
        push @{ $by_opt{$idx} }, $voter;
    }
    for my $idx (sort { $a <=> $b } keys %by_opt) {
        my $label   = $poll->{options}[$idx] // "option $idx";
        my @voters  = @{ $by_opt{$idx} };
        botNotice($self, $nick,
            sprintf('  [%d] %s (%d): %s',
                $idx+1, $label, scalar @voters, join(', ', @voters)));
    }
    return 1;
}

# ---------------------------------------------------------------------------
# mbPollStatus_ctx --- !pollstatus  (W8)
# Show live results until the deadline; expire overdue polls once.
# ---------------------------------------------------------------------------
# MB1090: one ballot pass and one option pass feed every poll view. Keep
# voter counts separate from weighted scores, with ties in option order.
sub _poll_tally {
    my ($poll) = @_;
    my $votes = $poll->{votes} // {};
    my %counts;
    $counts{$_}++ for values %$votes;
    my $total = scalar keys %$votes;
    my $weighted = $poll->{weighted} ? 1 : 0;
    my $weights = $poll->{weights} // [];
    my (@voters, @scores, @winners);
    my ($score_total, $best) = (0, -1);
    for my $idx (0 .. $#{ $poll->{options} }) {
        my $count = $counts{$idx} // 0;
        my $score = $weighted ? $count * ($weights->[$idx] // 1) : $count;
        push @voters, $count;
        push @scores, $score;
        $score_total += $score;
        next unless $total;
        if ($score > $best) {
            $best = $score;
            @winners = ($idx);
        } elsif ($score == $best) {
            push @winners, $idx;
        }
    }
    # Round as pollresult does, then reuse each share in every view.
    my @percentages = map { $score_total > 0 ? sprintf('%.0f', 100 * $_ / $score_total) : 0 } @scores;
    return { total => $total, weighted => $weighted, voters => \@voters,
        scores => \@scores, score_total => $score_total, percentages => \@percentages,
        winners => \@winners };
}

sub _poll_live_lines {
    my ($poll, $tally) = @_;
    my $weights = $poll->{weights} // [];
    my @lines;
    for my $idx (0 .. $#{ $poll->{options} }) {
        my $label = $poll->{options}[$idx];
        my $voters = $tally->{voters}[$idx];
        my $pct = $tally->{percentages}[$idx];
        if ($tally->{weighted}) {
            push @lines, sprintf('[%d] %s (x%d): %d=%d (%d%%)',
                $idx + 1, $label, $weights->[$idx] // 1, $voters, $tally->{scores}[$idx], $pct);
        } else {
            push @lines, sprintf('[%d] %s: %d (%d%%)', $idx + 1, $label, $voters, $pct);
        }
    }
    return @lines;
}

sub mbPollStatus_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $poll = $self->{_polls}{lc($channel // '')};
    return 1 if _expire_poll_if_due($self, $channel, $poll);
    unless ($poll && $poll->{active}) {
        botPrivmsg($self, $channel, 'No active poll.'); return 1;
    }
    my $tally = _poll_tally($poll);
    my $total = $tally->{total};
    my $weighted_label = $tally->{weighted} ? ' [weighted]' : '';
    botPrivmsg($self, $channel, "\"$poll->{question}\"${weighted_label} -- $total vote(s) so far:");
    for my $line (_poll_live_lines($poll, $tally)) {
        botPrivmsg($self, $channel, "  $line");
    }
    return 1;
}


# ---------------------------------------------------------------------------
# mbUnvote_ctx --- !unvote  (Y6)
# ---------------------------------------------------------------------------
# Vote mutations and read views share the lazy-expiry boundary. Closing the
# poll preserves its ballots; withdrawing one after the deadline must not
# change the final tally. Keep the historical strict > deadline rule.
sub _expire_poll_if_due {
    my ($self, $channel, $poll, $quiet) = @_;
    return 0 unless $poll && $poll->{active}
        && time() > ($poll->{deadline} // 0);
    $poll->{active} = 0;
    botPrivmsg($self, $channel, 'Poll expired. Use !pollresult to see results.') unless $quiet;
    return 1;
}

sub mbUnvote_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $poll    = $self->{_polls}{lc($channel // '')};
    return if _expire_poll_if_due($self, $channel, $poll);
    unless ($poll && $poll->{active}) {
        botPrivmsg($self, $channel, 'No active poll.'); return 1;
    }
    my $args = $ctx->args;
    if (ref($args) eq 'ARRAY' && @$args) {
        botNotice($self, $nick, 'Syntax: !unvote');
        return 1;
    }
    unless (exists $poll->{votes}{lc $nick}) {
        botNotice($self, $nick, 'You have not voted yet.'); return 1;
    }
    delete $poll->{votes}{lc $nick};
    my $total = scalar keys %{ $poll->{votes} };
    botPrivmsg($self, $channel,
        "$nick cancelled their vote ($total vote(s) remaining).");
    return 1;
}

sub mbPollExtend_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $poll = $self->{_polls}{lc($channel // '')};
    unless ($poll && $poll->{active}) {
        botPrivmsg($self, $channel, 'No active poll.'); return 1;
    }
    if (@args > 1) {
        botNotice($self, $nick, 'Syntax: !pollextend [seconds]');
        return 1;
    }
    my $extra   = defined($args[0]) && $args[0] =~ /\A[0-9]+\z/ ? int($args[0]) : 60;
    $extra = 10 if $extra < 10; $extra = 600 if $extra > 600;
    # mb431-B1: si la deadline est déjà passée (l'expiration est paresseuse,
    # le sondage reste actif tant qu'aucune commande n'a constaté l'échéance),
    # repartir de maintenant. Sinon `deadline_passée + $extra` restait dans le
    # passé -> "remaining" négatif et aucune vraie réouverture du vote.
    my $base = $poll->{deadline} // time();
    $base = time() if $base < time();
    $poll->{deadline} = $base + $extra;
    Mediabot::Helpers::botPrivmsg($self, $channel,
        sprintf('Poll extended by %ds (%ds remaining).', $extra, $poll->{deadline} - time()));
    return 1;
}

# mbPollResult_ctx --- !pollresult
# mbPollStop_ctx --- !pollstop  (Master+)
# In-memory polls, one active per channel.
# ---------------------------------------------------------------------------
sub mbPoll_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    return unless $ctx->require_level('Master');

    my $raw = join(' ', @args);
    # V2: optional leading number sets poll timeout (10–3600s, default 300)
    my $poll_timeout = 300;
    # BB7: optional 'weighted' keyword enables weighted voting mode
    my $poll_weighted = 0;
    if ($raw =~ s/^weighted\s+//i) { $poll_weighted = 1; }
    # MB1370: Perl's numeric coercion does not consume Unicode digits. Only
    # ASCII tokens may set a duration; leave other tokens in the question.
    if ($raw =~ s/\A([0-9]+)\s+//) {
        $poll_timeout = int($1); $poll_timeout = 10 if $poll_timeout < 10;
        $poll_timeout = 3600 if $poll_timeout > 3600;
    }
    # Accept the documented timeout-first order as well as weighted-first.
    # Once enabled, leave any further "weighted" in the question untouched.
    if (!$poll_weighted && $raw =~ s/^weighted\s+//i) { $poll_weighted = 1; }
    # Retain trailing empty fields so a malformed poll cannot replace the
    # current question and ballots with an empty question or option.
    my @parts = map { s/^\s+|\s+$//gr } split(/\|/, $raw, -1);
    unless (@parts >= 3 && !grep { $_ eq '' } @parts) {
        botNotice($self, $nick, 'Syntax: poll <question> | option1 | option2 ...');
        return;
    }

    my $question = shift @parts;
    # BB7: build weighted option list
    my @weighted_parts;
    for my $opt (@parts) {
        if ($poll_weighted && $opt =~ /\A(.+?):([0-9]+)\z/ && $2 >= 1 && $2 <= 10) {
            push @weighted_parts, { label => $1, weight => int($2) };
        } else {
            push @weighted_parts, { label => $opt, weight => 1 };
        }
    }
    # mb84-B3: supprimé le double inc() de poll_created_total (était appelé avant et après @weighted_parts)
    $self->{metrics}->inc('mediabot_poll_created_total') if $self->{metrics};  # Z10
    $self->{_polls}{lc($channel // '')} = {
        question => $question,
        options  => [ map { $_->{label}  } @weighted_parts ],
        weights  => [ map { $_->{weight} } @weighted_parts ],
        weighted => $poll_weighted,
        votes    => {},
        started  => time(),
        deadline => time() + $poll_timeout,  # V2: configurable timeout
        active   => 1,
    };
    # mb84-B3b: $opts utilisait @parts (après shift question) au lieu des labels @weighted_parts
    my @opt_labels = map { $_->{label} } @weighted_parts;
    my $opts = join('  ', map { '[' . ($_+1) . '] ' . $opt_labels[$_] } 0..$#opt_labels);
    botPrivmsg($self, $channel, "Poll: \"$question\"  $opts  -- vote with !vote <n>");
    logBot($self, $ctx->message, $channel, 'poll', $question);  # S2/fix
    return 1;
}

sub mbVote_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $poll = $self->{_polls}{lc($channel // '')};
    return if _expire_poll_if_due($self, $channel, $poll);
    unless ($poll && $poll->{active}) {
        botNotice($self, $nick, 'No active poll on this channel.'); return;
    }

    my $n = $args[0] // '';
    # Match the whole ASCII number before Perl's numeric comparisons: mixed
    # Unicode digits can otherwise be partly converted and replace a ballot.
    unless (@args == 1 && $n =~ /\A[0-9]+\z/ && $n >= 1 && $n <= scalar @{ $poll->{options} }) {
        botNotice($self, $nick, 'Vote: use !vote <number> (1 to ' . scalar(@{ $poll->{options} }) . ')');
        return;
    }

    $poll->{votes}{lc $nick} = $n - 1;
    my $choice = $poll->{options}[$n-1];
    my $total  = scalar keys %{ $poll->{votes} };
    botPrivmsg($self, $channel, "$nick voted for \"$choice\" ($total vote(s) cast)");
    # Y9: Prometheus counter for poll votes
    $self->{metrics}->inc('mediabot_poll_votes_total') if $self->{metrics};

    my $tally = _poll_tally($poll);
    botPrivmsg($self, $channel, 'Live tally: ' . join('  ', _poll_live_lines($poll, $tally)));
    logBot($self, $ctx->message, $channel, 'vote', $choice);  # S2/fix
    return 1;
}

sub mbPollResult_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    my $poll = $self->{_polls}{lc($channel // '')};
    unless ($poll) {
        botNotice($self, $nick, 'No poll found for this channel.'); return;
    }

    # Results are a read of the final ballot set after the same deadline
    # boundary used by vote/unvote, without an extra expiry announcement.
    _expire_poll_if_due($self, $channel, $poll, 1);
    my @options = @{ $poll->{options} };
    my $tally = _poll_tally($poll);
    my $total = $tally->{total};
    my $weighted = $tally->{weighted};
    my $weights = $poll->{weights} // [];
    my $status = $poll->{active} ? 'Active' : 'Closed';
    my @winner_opts = @{ $tally->{winners} };

    my $winner_str = '';
    if (@winner_opts == 1) {
        my $winner_opt   = $winner_opts[0];
        my $winner_label = $options[$winner_opt] // 'option ' . ($winner_opt + 1);
        my $pct = $tally->{percentages}[$winner_opt];
        my $basis = $weighted ? ' weighted' : '';
        $winner_str = "  Winner: $winner_label ($pct%$basis)";
    }
    elsif (@winner_opts > 1) {
        my @winner_labels = map {
            $options[$_] // 'option ' . ($_ + 1)
        } @winner_opts;
        $winner_str = '  Tie: ' . join(', ', @winner_labels);
    }
    my $weighted_label = $weighted ? ' [weighted]' : '';
    botPrivmsg($self, $channel, "$status poll${weighted_label}: \"$poll->{question}\" ($total vote(s))$winner_str");
    for my $i (0 .. $#options) {
        my $c   = $tally->{voters}[$i];
        my $pct = $tally->{percentages}[$i];
        if ($weighted) {
            my $w     = $weights->[$i] // 1;
            my $score = $tally->{scores}[$i];
            botPrivmsg($self, $channel,
                sprintf('  [%d] %-20s (x%d) %d vote(s) = %d (%d%%)',
                    $i+1, $options[$i], $w, $c, $score, $pct));
        } else {
            botPrivmsg($self, $channel,
                sprintf('  [%d] %-20s %d vote(s) (%d%%)', $i+1, $options[$i], $c, $pct));
        }
    }
    logBot($self, $ctx->message, $channel, 'pollresult', '');  # Q1
    return 1;
}

sub mbPollStop_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    return unless $ctx->require_level('Master');

    my $poll = $self->{_polls}{lc($channel // '')};
    return 1 if _expire_poll_if_due($self, $channel, $poll);
    unless ($poll && $poll->{active}) {
        botNotice($self, $nick, 'No active poll.'); return;
    }
    my $args = $ctx->args;
    if (ref($args) eq 'ARRAY' && @$args) {
        botNotice($self, $nick, 'Syntax: !pollstop');
        return;
    }
    $poll->{active} = 0;
    $self->{metrics}->inc('mediabot_poll_closed_total') if $self->{metrics};

    # MB306: keep !pollstop consistent with !pollresult.
    # The old code announced the zero-based option index as the winner and
    # ignored weighted poll scores entirely.
    my $opts = $poll->{options} // [];
    my $tally = _poll_tally($poll);
    my $weighted = $tally->{weighted};
    my $total = $tally->{total};

    my $duration = int(time() - ($poll->{started} // time()));
    $duration = 0 if $duration < 0;
    $self->{metrics}->set('mediabot_poll_duration_seconds', $duration)
        if $self->{metrics};

    if ($total > 0) {
        my @winners = @{ $tally->{winners} };
        my $score_total = $tally->{score_total};

        if (@winners > 1) {
            my @labels = map { $opts->[$_] // 'option ' . ($_ + 1) } @winners;
            my $basis = $weighted ? 'weighted score' : 'votes';
            botPrivmsg($self, $channel,
                "Poll closed ($total vote(s)). Tie on $basis: "
                . join(', ', @labels)
                . ". Use !pollresult for details.");
        }
        else {
            my $winner       = $winners[0];
            my $winner_label = $opts->[$winner] // 'option ' . ($winner + 1);
            my $winner_votes = $tally->{voters}[$winner];
            my $winner_score = $tally->{scores}[$winner];
            my $pct = $tally->{percentages}[$winner];

            my $details = $weighted
                ? "$winner_votes vote(s), weighted score $winner_score/$score_total, ${pct}%"
                : "$winner_votes/$total, ${pct}%";

            botPrivmsg($self, $channel,
                "Poll closed ($total vote(s)). Winner: $winner_label "
                . "($details). Use !pollresult for details.");
        }
    } else {
        botPrivmsg($self, $channel, "Poll closed. No votes cast.");
    }
    logBot($self, $ctx->message, $channel, 'pollstop', '');  # S2/fix
    return 1;
}

# ---------------------------------------------------------------------------
# mbNote_ctx --- !note <message>
# mbNotes_ctx --- !notes [del <id>]
# Personal notes stored in memory per nick.
# ---------------------------------------------------------------------------
# mb437-B1: charge les notes d'un nick depuis la DB dans le cache mémoire si
# celui-ci est vide (typiquement après un restart). Partagé par mbNote_ctx
# (ajout) et mbNotes_ctx (liste) : sans ce chargement côté ajout, le plafond
# de 10 notes était évalué contre une liste mémoire vide au premier !note
# suivant un redémarrage -> plafond contourné et notes au-delà de 10
# invisibles (SELECT ... LIMIT 10).
sub _notes_ensure_loaded {
    my ($self, $nick) = @_;
    my $key = lc $nick;
    return 1 if @{ $self->{_notes}{$key} // [] } && !$self->{_notes_reload}{$key};
    my $dbh = Mediabot::Helpers::current_dbh($self) or return 0;
    my ($sth, @db_notes);
    my $loaded = eval {
        $sth = $dbh->prepare(
            'SELECT id_note, text FROM NOTE WHERE nick = ? ORDER BY id_note ASC LIMIT 10'
        ) or die 'note read prepare failed';
        $sth->execute($key) or die 'note read execute failed';
        while (my $r = $sth->fetchrow_hashref) {
            push @db_notes, { id => $r->{id_note}, text => $r->{text} };
        }
        die 'note read fetch failed' if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return 0 unless $loaded;
    # Publish only a complete read, including a confirmed empty result.
    $self->{_notes}{$key} = \@db_notes;
    delete $self->{_notes_reload}{$key};
    return 1;
}

sub mbNote_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Decode each argument before join can promote UTF-8 bytes to characters
    # alongside an already decoded word. Count and persist the same text.
    my $text = join(' ', map { decode_irc_text($_) } @args);
    $text =~ s/^\s+|\s+$//g;
    unless ($text ne '') {
        botNotice($self, $nick, 'Syntax: note <message>  or  note search <word>'); return;
    }
    my ($search_text) = $text =~ /\Asearch\s+(.+)\z/is;
    # Normalize only comparison copies. Keep the original note and its ordinal.
    $search_text = NFC($search_text) if defined $search_text;
    my $length = length($search_text // $text);
    if ($length > 200) {
        my $subject = defined($search_text) ? 'Search' : 'Note';
        botNotice($self, $nick, "$subject too long ($length chars, max 200). Please shorten it.");
        return 1;
    }
    # mb456-B1: all note operations must see the persisted state after a
    # restart. mb437 loaded the DB before add/list, but export/search still
    # inspected the empty in-memory cache and falsely reported no notes.
    my $loaded = _notes_ensure_loaded($self, $nick);
    unless ($loaded) {
        botNotice($self, $nick, 'Notes unavailable: database error.'); return 1;
    }

    # Y3: !note export — send all notes in one private message
    if ($text =~ /^export$/i) {
        my $notes = $self->{_notes}{lc $nick} // [];
        unless (@$notes) {
            botNotice($self, $nick, 'No notes to export.'); return 1;
        }
        my $export = join(' | ', map {
            my $n = $notes->[$_];
            my $txt = ref($n) eq 'HASH' ? ($n->{text} // '') : ($n // '');
            ($_ + 1) . ". $txt"
        } 0..$#$notes);
        botNotice($self, $nick, "Notes: $export");
        return 1;
    }

    # W7: !note search <mot> — search through notes
    if (defined $search_text) {
        my $query = NFC(lc($search_text));
        my $notes = $self->{_notes}{lc $nick} // [];
        # mb460-B1: keep each hit's index in the FULL notes list. The displayed
        # [N] must match the index that `!notes del <N>` expects; numbering hits
        # positionally (1..@hits) pointed the user at the wrong note to delete
        # when the matches weren't the first notes.
        my @hits;
        for my $idx (0 .. $#$notes) {
            my $n   = $notes->[$idx];
            my $txt = ref($n) eq 'HASH' ? ($n->{text} // '') : ($n // '');
            my $candidate = NFC(decode_irc_text($txt));
            push @hits, [ $idx, $n ] if index(NFC(lc($candidate)), $query) >= 0;
        }

        unless (@hits) {
            botNotice($self, $nick, "No notes matching '$query'."); return 1;
        }

        # II17: show count + search term
        botNotice($self, $nick, scalar(@hits) . "/" . scalar(@$notes)
            . " note(s) matching '$query':");
        for my $h (@hits) {
            my ($idx, $n) = @$h;
            my $txt = ref($n) eq 'HASH' ? ($n->{text} // '') : ($n // '');
            # [idx+1] = position in the full list = the !notes del index
            botNotice($self, $nick, "  [" . ($idx + 1) . "] $txt");
        }
        return 1;
    }
    # mb437/mb456: the persisted notes were loaded above before every
    # branch, including export/search and the add cap.
    if (scalar @{ $self->{_notes}{lc $nick} } >= 10) {
        botNotice($self, $nick, 'Max 10 notes reached. Delete some with !notes del <id>.'); return;
    }
    # MB965: the UI ordinal is never a substitute for a persistent id. Keep
    # the displayed cache unchanged until both the write and id are confirmed.
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Notes unavailable: database error.'); return 1; }
    my ($sth, $db_note_id);
    my $saved = eval {
        $sth = $dbh->prepare(
            'INSERT INTO NOTE (nick, text) VALUES (?, ?)'
        ) or die 'note insert prepare failed';
        $sth->execute(lc($nick), $text) or die 'note insert execute failed';
        my $rows = $sth->rows;
        die 'note insert not confirmed' unless defined($rows) && $rows == 1;
        $db_note_id = $dbh->last_insert_id(undef, undef, 'NOTE', 'id_note');
        die 'note insert identity unavailable' unless defined($db_note_id)
            && !ref($db_note_id) && "$db_note_id" =~ /\A[0-9]+\z/ && "$db_note_id" =~ /[1-9]/;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($saved) {
        # The server may have committed before a lost acknowledgement or id
        # lookup failure. Re-read before displaying or mutating notes again.
        $self->{_notes_reload}{lc $nick} = 1;
        botNotice($self, $nick, 'Could not confirm note save. Use !notes before retrying.');
        return 1;
    }
    push @{ $self->{_notes}{lc $nick} }, { id => $db_note_id, text => $text };
    my $n = scalar @{ $self->{_notes}{lc $nick} };
    botNotice($self, $nick, "Note saved (#$n total). Use !notes to list.");
    return 1;
}

sub mbNotes_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $deleting = @args && lc($args[0]) eq 'del';
    if ($deleting && @args > 2) {
        botNotice($self, $nick, 'Syntax: notes del <n>');
        return 1;
    }

    # BB1 / mb437-B1: load from DB if memory is empty (e.g. after restart)
    my $loaded = _notes_ensure_loaded($self, $nick);
    unless ($loaded) {
        botNotice($self, $nick, 'Notes unavailable: database error.'); return 1;
    }
    my $notes = $self->{_notes}{lc $nick} // [];

    # !notes del <index>
    if ($deleting) {
        # MB921: an ordinal must be a complete decimal integer. Bound its
        # significant digits before arithmetic; partial/fractional coercion
        # must never choose a different note. Keep legacy +/zero/space forms.
        my $ordinal = $args[1] // 1;
        my $idx = -1;
        if (!ref($ordinal) && $ordinal =~ /\A[ \t]*\+?([0-9]+)[ \t]*\z/) {
            my $digits = $1;
            $digits =~ s/\A0+//;
            $idx = $digits - 1
                if length($digits) && length($digits) <= length(scalar @$notes);
        }
        if ($idx >= 0 && $idx < scalar @$notes) {
            my $del_id = $notes->[$idx]{id};
            my $dbh = Mediabot::Helpers::current_dbh($self);
            unless ($dbh) { botNotice($self, $nick, 'Notes unavailable: database error.'); return 1; }
            my ($sth, $rows);
            my $deleted = eval {
                $sth = $dbh->prepare('DELETE FROM NOTE WHERE nick = ? AND id_note = ?')
                    or die 'note delete prepare failed';
                $sth->execute(lc($nick), $del_id) or die 'note delete execute failed';
                $rows = $sth->rows;
                die 'note delete not confirmed' unless defined($rows) && "$rows" =~ /\A[0-9]+\z/;
                1;
            };
            eval { $sth->finish } if $sth;
            unless ($deleted) {
                $self->{_notes_reload}{lc $nick} = 1;
                botNotice($self, $nick, 'Could not confirm note deletion. Use !notes to check.');
                return 1;
            }
            unless ($rows > 0) {
                $self->{_notes_reload}{lc $nick} = 1;
                botNotice($self, $nick, 'Note is no longer available. Use !notes to refresh the list.');
                return 1;
            }
            splice @$notes, $idx, 1;
            botNotice($self, $nick, 'Note deleted.');
        } else {
            botNotice($self, $nick, 'Note not found.');
        }
        return 1;
    }

    unless (@$notes) {
        botNotice($self, $nick, 'No notes. Use !note <message> to add one.'); return 1;
    }
    botNotice($self, $nick, scalar(@$notes) . ' note(s):');
    for my $i (0 .. $#$notes) {
        botNotice($self, $nick, sprintf('  [%d] %s', $i+1, $notes->[$i]{text}));
    }
    return 1;
}

# ===========================================================================
# Factoids — shared per-channel key/value facts (mb476).
#   !learn <keyword> = <value>   store or update a fact (anyone can)
#   !whatis <keyword>            recall it (also increments a hit counter)
#   !forget <keyword>            delete it (author or channel op/admin)
#   !factoids [pattern]          list keywords (optionally filtered)
#
# Backed by the FACTOID table (unique per channel+keyword). Channel only.
# Gated by the +Factoids chanset (default on). Values are length-capped and
# newline-sanitised. Keyword is normalised to lowercase.
# ===========================================================================

# helper: resolve id_channel for the ctx channel, or undef.
sub _factoid_id_channel {
    my ($self, $channel) = @_;
    return undef unless isIrcChannelTarget($channel);
    my $cid = eval { Mediabot::Helpers::channel_id_cached($self, $channel) };
    return $cid if $cid;
    my $obj = $self->{channels}{lc $channel};
    return $obj ? (eval { $obj->get_id } || undef) : undef;
}

# helper: is the factoids feature enabled on this channel?
sub _factoid_enabled {
    my ($self, $channel) = @_;
    return eval {
        Mediabot::Helpers::chanset_enabled($self, $channel, 'Factoids', default => 1)
    } // 1;
}

sub mbLearn_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    unless (isIrcChannelTarget($channel)) {
        botNotice($self, $nick, "Syntax: learn <keyword> = <value>  (use it in a channel)");
        return;
    }
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, "learn: database unavailable."); return; }
    return unless _factoid_enabled($self, $channel);

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $raw  = join(' ', @args);
    $raw =~ s/^\s+|\s+$//g;

    # Format: <keyword> = <value>
    unless ($raw =~ /^(.+?)\s*=\s*(.+)$/) {
        botNotice($self, $nick, "Syntax: learn <keyword> = <value>");
        return;
    }
    my ($keyword, $value) = ($1, $2);
    $keyword =~ s/^\s+|\s+$//g;
    $keyword = lc $keyword;
    $value   =~ s/[\r\n\0]+/ /g;
    $value   =~ s/^\s+|\s+$//g;

    unless ($keyword =~ /^[a-z0-9_.\-]{1,64}$/) {
        botNotice($self, $nick, "learn: keyword must be 1-64 chars of letters/digits/_.- (no spaces).");
        return;
    }
    if ($value eq '') {
        botNotice($self, $nick, "learn: value cannot be empty.");
        return;
    }
    $value = truncate_utf8($value, 400, '');


    my $id_channel = _factoid_id_channel($self, $channel);
    unless ($id_channel) { botNotice($self, $nick, "learn: channel not known to the bot."); return; }

    # Account recognition alone is not authentication. Anonymous learns keep
    # their IRC display nick but must not acquire a matched account's identity.
    my $uid = eval {
        my $user = $ctx->user;
        my $id = $user && $user->is_authenticated ? $user->id : undef;
        defined($id) && !ref($id) && "$id" =~ /\A[1-9][0-9]*\z/ ? $id : undef;
    };

    # UPSERT on (id_channel, keyword). On update, keep original author but
    # refresh value/updated_at (ON DUPLICATE preserves created_by/created_at).
    my $sth;
    my $stored = eval {
        $sth = $dbh->prepare(q{
            INSERT INTO FACTOID (id_channel, keyword, value, created_by, created_by_nick)
            VALUES (?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE value = VALUES(value), updated_at = CURRENT_TIMESTAMP
        }) or die 'factoid store prepare failed';
        $sth->execute($id_channel, $keyword, $value, $uid, $nick)
            or die 'factoid store execute failed';
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($stored) {
        botNotice($self, $nick, "learn: could not store the factoid.");
        return;
    }

    # mb668: derive community achievements from the persisted FACTOID/QUOTES
    # state. An update of an existing factoid therefore cannot inflate merit.
    if ($self->{achievements}) {
        my $ok = eval {
            $self->{achievements}->check_community_contributions(
                $nick, $channel, $uid
            );
            1;
        };
        if (!$ok && $self->{logger}) {
            my $err = $@ || 'unknown error';
            $err =~ s/[\r\n\0]+/ /g;
            $self->{logger}->log(
                1, "achievements community check after factoid learn failed: $err"
            );
        }
    }

    botNotice($self, $nick, "Learned '$keyword' for $channel.");
    $self->{metrics}->inc('mediabot_factoid_total', { channel => $channel, op => 'learn' })
        if $self->{metrics};
    return 1;
}

# Return a complete detached result, including an empty array for absence.
# DBI can signal a failed fetch without throwing; inspect its error before
# cleanup and discard partial rows instead of publishing an incomplete result.
sub _factoid_read_rows {
    my ($dbh, $sql, @bind) = @_;
    my ($sth, @rows);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die 'factoid read prepare failed';
        $sth->execute(@bind) or die 'factoid read execute failed';
        while (my $row = $sth->fetchrow_hashref) {
            push @rows, { %$row };
        }
        die 'factoid read fetch failed' if $sth->can('err') && $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok ? \@rows : undef;
}

sub mbWhatis_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    # mb477: "?keyword" quick recall passes a leading __quiet__ sentinel so that
    # a spontaneous "?word" stays silent when nothing is known (no syntax/error
    # spam), while an explicit "!whatis word" still gives feedback.
    # A lone "__quiet__" is itself a valid keyword for explicit !whatis.
    my $quiet = (@args == 2 && $args[0] eq '__quiet__') ? 1 : 0;
    shift @args if $quiet;

    unless (isIrcChannelTarget($channel)) {
        botNotice($self, $nick, "Syntax: whatis <keyword>  (use it in a channel)") unless $quiet;
        return;
    }
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, "whatis: database unavailable.") unless $quiet; return; }
    return unless _factoid_enabled($self, $channel);

    my $keyword = lc(join(' ', @args));
    $keyword =~ s/^\s+|\s+$//g;
    unless ($keyword ne '' && $keyword =~ /^[a-z0-9_.\-]{1,64}$/) {
        botNotice($self, $nick, "Syntax: whatis <keyword>") unless $quiet;
        return;
    }

    my $id_channel = _factoid_id_channel($self, $channel);
    unless ($id_channel) { botNotice($self, $nick, "whatis: channel not known to the bot.") unless $quiet; return; }

    my $rows = _factoid_read_rows($dbh, q{
        SELECT id_factoid, value, created_by_nick FROM FACTOID
        WHERE id_channel = ? AND keyword = ? LIMIT 1
    }, $id_channel, $keyword);
    unless ($rows) {
        botNotice($self, $nick, "whatis: lookup failed.") unless $quiet;
        return;
    }
    my $row = $rows->[0];

    unless ($row) {
        botNotice($self, $nick, "I don't know '$keyword'. Teach me: learn $keyword = ...") unless $quiet;
        return;
    }

    # Count the row that was actually read. A replacement under the same
    # keyword must not inherit this recall. Counter failures stay non-fatal.
    my $up;
    eval {
        my $id = $row->{id_factoid};
        die 'factoid recall identity unavailable'
            unless defined($id) && !ref($id) && "$id" =~ /\A[1-9][0-9]*\z/;
        # Keep MariaDB's ON UPDATE timestamp at the last edit on a recall.
        $up = $dbh->prepare(q{UPDATE FACTOID SET hits = hits + 1, updated_at = updated_at
                              WHERE id_factoid = ? AND id_channel = ?});
        $up->execute($id, $id_channel) if $up;
    };
    eval { $up->finish } if $up;

    botPrivmsg($self, $channel, "$keyword: $row->{value}");
    $self->{metrics}->inc('mediabot_factoid_total', { channel => $channel, op => 'whatis' })
        if $self->{metrics};
    return 1;
}

sub mbForget_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    unless (isIrcChannelTarget($channel)) {
        botNotice($self, $nick, "Syntax: forget <keyword>  (use it in a channel)");
        return;
    }
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, "forget: database unavailable."); return; }
    return unless _factoid_enabled($self, $channel);

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $keyword = lc(join(' ', @args));
    $keyword =~ s/^\s+|\s+$//g;
    unless ($keyword ne '' && $keyword =~ /^[a-z0-9_.\-]{1,64}$/) {
        botNotice($self, $nick, "Syntax: forget <keyword>");
        return;
    }

    my $id_channel = _factoid_id_channel($self, $channel);
    unless ($id_channel) { botNotice($self, $nick, "forget: channel not known to the bot."); return; }

    # Read the identity as well as authorship: a replacement under the same
    # keyword must not inherit this row's deletion authorization.
    my ($sth, $row);
    my $loaded = eval {
        $sth = $dbh->prepare('SELECT id_factoid, created_by, created_by_nick FROM FACTOID WHERE id_channel = ? AND keyword = ? LIMIT 1')
            or die 'factoid lookup prepare failed';
        $sth->execute($id_channel, $keyword) or die 'factoid lookup execute failed';
        $row = $sth->fetchrow_hashref;
        die 'factoid lookup fetch failed' if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($loaded) {
        botNotice($self, $nick, "forget: lookup failed.");
        return;
    }
    unless ($row) {
        botNotice($self, $nick, "I don't know '$keyword'.");
        return;
    }

    # MB966: a recorded account owns the fact even after an IRC nick change.
    # Nickname ownership remains only for legacy facts with a NULL author id.
    my $user = eval { $ctx->user };
    my $authenticated = $user && eval { $user->is_authenticated };
    my $uid = $authenticated ? eval { $user->id } : undef;
    my $is_author = defined($row->{created_by})
        ? (defined($uid) && !ref($uid) && "$uid" =~ /\A[1-9][0-9]*\z/
            && "$uid" eq "$row->{created_by}" ? 1 : 0)
        : (defined($row->{created_by_nick}) && lc($row->{created_by_nick}) eq lc($nick) ? 1 : 0);
    my $is_op = 0;
    if (!$is_author && $authenticated) {
        my $handle = eval { $user->nickname };
        if (defined $handle && $handle ne '') {
            my (undef, $lvl) = eval { getIdUserChannelLevel($self, $handle, $channel) };
            # USER_CHANNEL.level is the per-channel scale; >=400 is operator+.
            $is_op = 1 if defined $lvl && $lvl >= 400;
        }
    }
    unless ($is_author || $is_op) {
        botNotice($self, $nick, "forget: only the author or a channel op can forget '$keyword'.");
        return;
    }

    my ($del, $rows);
    my $deleted = eval {
        my $id = $row->{id_factoid};
        die 'factoid identity unavailable' unless defined($id) && !ref($id)
            && "$id" =~ /\A[1-9][0-9]*\z/;
        $del = $dbh->prepare('DELETE FROM FACTOID WHERE id_factoid = ? AND id_channel = ?')
            or die 'factoid delete prepare failed';
        $del->execute($id, $id_channel) or die 'factoid delete execute failed';
        $rows = $del->rows;
        die 'factoid delete not confirmed' unless defined($rows) && "$rows" =~ /\A[0-9]+\z/;
        1;
    };
    eval { $del->finish } if $del;
    unless ($deleted) {
        botNotice($self, $nick, "forget: could not confirm deletion.");
        return;
    }
    unless ($rows > 0) {
        botNotice($self, $nick, "forget: '$keyword' changed or is already gone. Please retry.");
        return;
    }

    botNotice($self, $nick, "Forgot '$keyword' on $channel.");
    $self->{metrics}->inc('mediabot_factoid_total', { channel => $channel, op => 'forget' })
        if $self->{metrics};
    return 1;
}

sub mbFactoids_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    unless (isIrcChannelTarget($channel)) {
        botNotice($self, $nick, "Syntax: factoids [pattern]  (use it in a channel)");
        return;
    }
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, "factoids: database unavailable."); return; }
    return unless _factoid_enabled($self, $channel);

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $pattern = lc(join(' ', @args));
    $pattern =~ s/^\s+|\s+$//g;
    # A supplied but invalid filter must never become an unfiltered listing.
    if (length($pattern) && $pattern !~ /\A[a-z0-9_.?*-]{1,64}\z/) {
        botNotice($self, $nick, 'factoids: invalid pattern (1-64 chars: a-z, 0-9, _, ., -, *, ?).');
        return;
    }

    my $id_channel = _factoid_id_channel($self, $channel);
    unless ($id_channel) { botNotice($self, $nick, "factoids: channel not known to the bot."); return; }

    # mb478: "factoids top" — most consulted facts (uses the hits counter).
    if ($pattern eq 'top') {
        my $rows = _factoid_read_rows($dbh, q{
            SELECT keyword, hits FROM FACTOID
            WHERE id_channel = ? AND hits > 0
            ORDER BY hits DESC, keyword ASC LIMIT 10
        }, $id_channel);
        unless ($rows) {
            botNotice($self, $nick, "factoids: listing failed.");
            return;
        }
        my @top = map { "$_->{keyword} ($_->{hits})" } @$rows;
        unless (@top) {
            botNotice($self, $nick, "No factoids have been recalled yet on $channel.");
            return;
        }
        botNotice($self, $nick, "Top factoids on $channel: " . join(', ', @top));
        return 1;
    }

    my ($sql, @bind);
    if ($pattern ne '') {
        # Match the v3 service: escape literals before translating glob wildcards.
        my $like = $pattern;
        $like =~ s/([!%_])/!$1/g;
        $like =~ tr/*?/%_/;
        $sql = q{SELECT keyword FROM FACTOID WHERE id_channel = ? AND keyword LIKE ? ESCAPE '!' ORDER BY keyword ASC LIMIT 60};
        @bind = ($id_channel, $like);
    }
    else {
        $sql  = 'SELECT keyword FROM FACTOID WHERE id_channel = ? ORDER BY keyword ASC LIMIT 60';
        @bind = ($id_channel);
    }

    my $rows = _factoid_read_rows($dbh, $sql, @bind);
    unless ($rows) {
        botNotice($self, $nick, "factoids: listing failed.");
        return;
    }
    my @keys = map { $_->{keyword} } @$rows;

    unless (@keys) {
        botNotice($self, $nick, $pattern ne ''
            ? "No factoids matching '$pattern' on $channel."
            : "No factoids on $channel yet. Add one: learn <keyword> = <value>");
        return;
    }
    botNotice($self, $nick, scalar(@keys) . " factoid(s) on $channel: " . join(', ', @keys));
    return 1;
}

# ---------------------------------------------------------------------------
# mbFactoid_ctx --- !factoid <keyword>
# mb478: detailed info about one factoid: value, author, created/updated dates,
# and how many times it has been recalled. Read-only, channel-gated.
# ---------------------------------------------------------------------------
sub mbFactoid_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    unless (isIrcChannelTarget($channel)) {
        botNotice($self, $nick, "Syntax: factoid <keyword>  (use it in a channel)");
        return;
    }
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, "factoid: database unavailable."); return; }
    return unless _factoid_enabled($self, $channel);

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $keyword = lc(join(' ', @args));
    $keyword =~ s/^\s+|\s+$//g;
    unless ($keyword ne '' && $keyword =~ /^[a-z0-9_.\-]{1,64}$/) {
        botNotice($self, $nick, "Syntax: factoid <keyword>");
        return;
    }

    my $id_channel = _factoid_id_channel($self, $channel);
    unless ($id_channel) { botNotice($self, $nick, "factoid: channel not known to the bot."); return; }

    my $rows = _factoid_read_rows($dbh, q{
        SELECT value, created_by_nick,
               DATE_FORMAT(created_at, '%Y-%m-%d') AS created_d,
               DATE_FORMAT(updated_at, '%Y-%m-%d') AS updated_d,
               hits
        FROM FACTOID
        WHERE id_channel = ? AND keyword = ? LIMIT 1
    }, $id_channel, $keyword);
    unless ($rows) {
        botNotice($self, $nick, "factoid: lookup failed.");
        return;
    }
    my $row = $rows->[0];
    unless ($row) {
        botNotice($self, $nick, "I don't know '$keyword'.");
        return;
    }

    my $author  = defined($row->{created_by_nick}) && $row->{created_by_nick} ne ''
                ? $row->{created_by_nick} : 'unknown';
    my $created = $row->{created_d} // '?';
    my $updated = $row->{updated_d} // '?';
    my $hits    = $row->{hits} // 0;
    my $date_part = ($updated ne $created)
                  ? "created $created by $author, updated $updated"
                  : "created $created by $author";

    botNotice($self, $nick, "factoid '$keyword': $date_part, $hits recall(s).");
    botNotice($self, $nick, "value: $row->{value}");
    return 1;
}

1;
