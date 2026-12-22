package Mediabot::UserCommands;

# =============================================================================
# Mediabot::UserCommands
# =============================================================================

use strict;
use warnings;
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::IRC::TextBudget qw(_utf8_text_bytes);
use utf8;   # mb621-B1: les litteraux de ce fichier sont des CARACTERES.
            # Sans cela ils sont des OCTETS, et interpoler une variable
            # venue d'IRC (mediabot.pl decode les messages entrants) fait
            # basculer toute la chaine : les octets sont relus en latin-1
            # puis re-encodes a l'envoi -> mojibake (« humeur Ã©lectrique »).

use POSIX qw(strftime);
use Time::Local qw(timegm timelocal);
use Time::Piece;
use Time::HiRes ();
use Mediabot::CalcHistory ();
use Encode ();   # mb630-B1: _irc_bytes appelle Encode::encode directement.
use Exporter 'import';

# mb348-B1: les statistiques basees sur CHANNEL_LOG filtrent les VRAIS messages
# via event_type IN ('public','action'), et non l'ancien faux proxy
# publictext IS NOT NULL (qui comptait aussi join/part/kick/mode/topic/notice).
# Le viewer de log brut .logs (_cmd_chanlog) reste volontairement non filtre.
use Try::Tiny;
use Mediabot::Helpers;
# Keep legacy lookup symbols; Wiktionary owns source and async adaptation.
use Mediabot::External::Wiktionary qw(_define_pick_entry _define_lookup_sync _define_lookup_async _define_word_text);
use Mediabot::External::OpenTriviaDB qw(_trivia_parse_api_content _trivia_fetch_sync);
use Mediabot::External::Weather qw(_weather_location);
# Account-level readers and profile views keep their historical facade names.
use Mediabot::Users::Levels qw(
    getIdUserLevel
    getLevelUser
    getUserLevelDesc
    getUserChannelLevel
);
use Mediabot::Users::Profiles qw(
    userStats_ctx
    userInfo_ctx
    userGreet_ctx
);

# Engagement views have their own owners; historical commands/helpers stay here.
use Mediabot::Users::AchievementView qw(
    mbAchievements_ctx
    _ach_bar
    _ach_num
    _ach_goal_line
);
use Mediabot::Users::Horoscope qw(
    mbHoroscope_ctx
    _horoscope_slug_from_sign
    _horoscope_sign_from_slug
    _horoscope_zodiac_sign
    _horoscope_zodiac_from_birthday
    %HOROSCOPE_SLUG_OF
);

# User-facing calendar and presence commands have dedicated source owners.
use Mediabot::Users::Birthdays qw(
    userBirthday_ctx
    _birthday_add_ctx
    _birthday_del_ctx
    _birthday_valid_date
    _birthday_mmdd_from_value
    _birthday_days_ahead
    _birthday_next_ctx
);
use Mediabot::Users::Seen qw(mbSeen_ctx);
use Mediabot::IRC::Glob qw(glob_pattern);

# Game implementations have dedicated owners; legacy command and helper names
# stay available here for dispatch, plugins and existing callers.
use Mediabot::Games::Trivia qw(
    _trivia_fetch_async
    mbTrivia_ctx
    checkTriviaAnswer
    mbTriviaTop_ctx
    mbTriviaReset_ctx
    mbTriviaStop_ctx
    mbTriviaScore_ctx
);
use Mediabot::Games::QuoteGame qw(
    _quotegame_cancel_timer
    _quotegame_start_timer
    mbQuotegame_ctx
    checkQuotegameAnswer
);

use Mediabot::Games::Chance qw(
    mb8ball_ctx
    mbSlap_ctx
    mbRoll_ctx
    mbFlip_ctx
    mbChoose_ctx
);
use Mediabot::Games::Duel qw(
    mbDuel_ctx
);

# Channel statistics have dedicated owners; imported legacy names keep the
# registry, bot methods and existing integrations stable.
use Mediabot::Stats::Activity qw(
    mbStats_ctx
    mbTop_ctx
    mbActive_ctx
    mbWhen_ctx
    mbCompare_ctx
    mbHeatmap_ctx
    mbMonthStats_ctx
);
use Mediabot::Stats::History qw(
    mbWordCount_ctx
    mbStreak_ctx
    mbLast_ctx
    userTopSay_ctx
);

use Mediabot::Stats::Affinity qw(mbCompat_ctx);
use Mediabot::Stats::Radar qw(mbRadar_ctx);
use Mediabot::Diagnostics::Commands qw(
    mbFeatures_ctx
    _mbFeatures_chanset_state
    mbObservatory_ctx
    _mbObservatory_uptime
    _mbObservatory_energy_label
);

# mb670-A: the newest channel-history implementations live in a dedicated
# module while their historical UserCommands symbols remain imported here.
# This keeps dispatch and plugin/test call sites stable during the staged split.
use Mediabot::SocialHistory qw(
    _fmt_n
    _awards_add
    _awards_pick
    mbAwards_ctx
    _yearbook_best_key
    _yearbook_month_label
    _yearbook_day_label
    _yearbook_collect
    mbYearbook_ctx
    mbMemory_ctx
    _memory_rand_bounded
    _memory_lines
    _profile_community_footprint
    mbProfil_ctx
    mbDashboard_ctx
    mbMood_ctx
    mbLeaderboard_ctx
    mbChronos_ctx
    _recap_text
    _recap_parse
    _ach_progress
    mbRecap_ctx
    mbOnThisDay_ctx
    _onthisday_lines
    mbMilestone_ctx
    _milestone_next
    _milestone_last
    _group_int
    _humanize_days
);
use Mediabot::Karma qw(
    mbKarma_ctx
    processKarma
    mbKarmaHist_ctx
    _karma_current_score
    mbKarmaWatch_ctx
    mbKarmaInfo_ctx
    mbKarmaGraph_ctx
    mbKarmaReset_ctx
    mbKarmaDiff_ctx
    mbKarmaTop_ctx
);
use Mediabot::CommunityState qw(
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

our @EXPORT = qw(
    _del_user_tz
    _get_user_tz
    _sendModUserSyntax
    _set_user_tz
    addUserHost_ctx
    addUser_ctx
    dbLogoutUsers
    delUser_ctx
    getIdUserLevel
    getLevelUser
    getUserChannelLevel
    getUserLevelDesc
    getUserName
    mbModUser_ctx
    mbSeen_ctx
    mbStats_ctx
    mbTop_ctx
    mb8ball_ctx
    mbRemind_ctx
    mbRemindList_ctx
    mbRemindCancel_ctx
    mbRemindSnooze_ctx
    deliverReminders
    mbCalcLast_ctx
    mbWordCount_ctx
    mbAlias_ctx
    mbStreak_ctx
    mbSlap_ctx
    mbKarma_ctx
    mbKarmaTop_ctx
    mbKarmaHist_ctx
    processKarma
    mbRoll_ctx
    mbFlip_ctx
    mbActive_ctx
    mbWhen_ctx
    mbWeatherCompare_ctx
    mbChoose_ctx
    mbMorse_ctx
    mbAbbrev_ctx
    mbCompare_ctx
    mbHeatmap_ctx
    mbMonthStats_ctx
    mbDefine_ctx
    mbTrivia_ctx
    mbTriviaScore_ctx
    checkTriviaAnswer
    mbLast_ctx
    mbPoll_ctx
    mbVote_ctx
    mbPollResult_ctx
    mbPollStop_ctx
    mbNote_ctx
    mbNotes_ctx
    setUserLevel
    userBirthday_ctx
    userCstat_ctx
    userGreet_ctx
    userInfo_ctx
    userModinfoSyntax
    userModinfo_ctx
    userOnJoin
    userStats_ctx
    userTopSay_ctx
    mbKarmaWatch_ctx
    mbKarmaDiff_ctx
    mbKarmaGraph_ctx
    mbKarmaInfo_ctx
    mbKarmaReset_ctx
    mbPollExtend_ctx
    mbPollStatus_ctx
    mbPollVoters_ctx
    mbTriviaReset_ctx
    mbTriviaStop_ctx
    mbTriviaTop_ctx
    mbUnvote_ctx
    mbAchievements_ctx
    mbProfil_ctx
    mbRadar_ctx
    mbDashboard_ctx
    mbDuel_ctx
    mbHoroscope_ctx
    mbCompat_ctx
    mbQuotegame_ctx
    checkQuotegameAnswer
    mbMood_ctx
    mbMilestone_ctx
    mbLeaderboard_ctx
    mbAwards_ctx
    mbYearbook_ctx
    mbChronos_ctx
    mbFeatures_ctx
    mbObservatory_ctx
    mbRecap_ctx
    mbLearn_ctx
    mbWhatis_ctx
    mbForget_ctx
    mbFactoids_ctx
    mbFactoid_ctx
    mbOnThisDay_ctx
    mbMemory_ctx

);

sub dbLogoutUsers {
    my ($self) = @_;

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        $self->{logger}->log(1, "dbLogoutUsers() no database handle")
            if $self->{logger};
        return 0;
    }

    my $sLogoutQuery = "UPDATE USER SET auth=0 WHERE auth=1";
    my $sth = $dbh->prepare($sLogoutQuery);

    unless ($sth) {
        $self->{logger}->log(1, "dbLogoutUsers() SQL prepare error : " . $DBI::errstr . " Query : " . $sLogoutQuery)
            if $self->{logger};
        return 0;
    }

    unless ($sth->execute()) {
        $self->{logger}->log(1, "dbLogoutUsers() SQL execute error : " . $DBI::errstr . "(" . $DBI::errstr . ") Query : " . $sLogoutQuery)
            if $self->{logger};
        $sth->finish;
        return 0;
    }

    $sth->finish;
    $self->{logger}->log(1, "Logged out all users")
        if $self->{logger};

    return 1;
}


# Set server attribute
sub getUserName {
    my $self = shift;
    my $conf = $self->{conf};
    return $conf->get('connection.CONN_USERNAME');
}

# Get IRC real name from configuration
sub userOnJoin {
    my ($self, $message, $sChannel, $sNick, $op_write, $current) = @_;

    # mb123-B1 (defensive): early return if $sChannel is not a valid channel.
    # Avant ce fix, un appel avec un $sChannel vide ou bizarre pouvait quand
    # meme essayer de fetcher un notice (Q2) avec un WHERE name = '' qui
    # retourne 0 rows. Inoffensif mais bruite les logs.
    unless (defined $sChannel && $sChannel ne '' && $sChannel =~ /^[#&!+]/) {
        $self->{logger}->log(2,
            "userOnJoin() bogus channel arg: " . (defined $sChannel ? "'$sChannel'" : '(undef)'))
            if $self->{logger};
        return;
    }
    unless (defined $sNick && $sNick ne '') {
        $self->{logger}->log(2, "userOnJoin() missing nick")
            if $self->{logger};
        return;
    }

    # As for PRIVMSG, require a complete candidate scan before using an
    # account. A lock timeout is not a guest result. Keep the scope local
    # to this lookup so a nested JOIN cannot consume another event's state.
    my $user;
    {
        local $self->{_hostmask_event} = { message => $message };
        # Keep a resolver exception local to the welcome. The caller still
        # records presence and checks reminders. Never log raw DBI exceptions.
        local $@;
        unless (eval { $user = $self->get_user_from_message($message); 1 }) {
            $self->{logger}->log(1, 'userOnJoin() account lookup failed')
                if $self->{logger};
            return;
        }
        return if $self->{_hostmask_event}{lookup_timeout};
    }

    $self->{logger}->log(4,
        "userOnJoin() channel='$sChannel' nick='$sNick' user_id="
        . ($user ? $user->id : '(none)'))
        if $self->{logger};

    return if $current && !$current->();
    my $dbh = Mediabot::Helpers::current_dbh($self) or return;
    my $channel_notice;
    my $channel_notice_fetched = 0;

    if ($user) {
        # Keep the account predicate in ON so a missing membership still
        # returns the channel notice with NULL mode and greeting.
        my $sql = q{
            SELECT uc.greet AS uc_greet, uc.automode AS uc_automode, c.notice AS c_notice
            FROM CHANNEL AS c
            LEFT JOIN USER_CHANNEL AS uc
                ON uc.id_channel = c.id_channel AND uc.id_user = ?
            WHERE c.name = ?
        };
        my $id = $user->id;
        $self->{logger}->log(4, "userOnJoin() Q1 bind: id_user=$id name='$sChannel'")
            if $self->{logger};

        my ($sth, $ref);
        my $ok = eval {
            $sth = $dbh->prepare($sql) or die "prepare";
            $sth->execute($id, $sChannel) or die "execute";
            $ref = $sth->fetchrow_hashref();
            die "fetch" if $sth->err;
            1;
        };
        my $timeout = !$ok && Mediabot::Helpers::_sql_lock_timed_out($dbh, $sth);
        eval { $sth->finish } if $sth;
        unless ($ok) {
            $self->{logger}->log(1, $timeout
                ? 'userOnJoin() membership lock timeout'
                : 'userOnJoin() membership read failed; trying channel notice')
                if $self->{logger};
            return if $timeout;
        }
        else {
            return unless $ref; # The channel itself is absent.
            $channel_notice = $ref->{c_notice};
            $channel_notice_fetched = 1;
            return if $current && !$current->();
            my $auto_mode = $ref->{uc_automode} // '';
            if ($auto_mode eq 'OP') {
                my $irc = $self->{irc};
                my $write = $irc->send_message("MODE", undef, ($sChannel, "+o", $sNick));
                $$op_write = $write if ref($op_write) eq 'SCALAR';
                my $fullop = $self->{fullop};
                $fullop->track_membership_op($sChannel, $sNick, $write)
                    if $fullop && $fullop->can('track_membership_op') && $self->{irc} && $self->{irc} == $irc;
            }
            elsif ($auto_mode eq 'VOICE') {
                $self->{irc}->send_message("MODE", undef, ($sChannel, "+v", $sNick));
            }

            return if $current && !$current->();
            my $greet = $ref->{uc_greet};
            if (defined $greet && $greet ne '') {
                botPrivmsg($self, $sChannel, "($user->{nickname}) $greet");
            }
        }
    }

    # Q2 is for guests and non-lock errors reading membership.
    unless ($channel_notice_fetched) {
        my $sql_channel = "SELECT notice FROM CHANNEL WHERE name = ?";

        $self->{logger}->log(4, "userOnJoin() Q2 bind: name='$sChannel'")
            if $self->{logger};

        my ($sth, $row);
        my $error = 'userOnJoin() channel SQL prepare error';
        my $ok = eval {
            $sth = $dbh->prepare($sql_channel) or die "prepare";
            $error = 'userOnJoin() channel SQL execute error';
            $sth->execute($sChannel) or die "execute";
            $error = 'userOnJoin() channel SQL fetch error';
            $row = $sth->fetchrow_hashref();
            die "fetch" if $sth->err;
            1;
        };
        # finish can clear the statement diagnostic. Only trust a complete read.
        my $detail = $ok ? undef : eval { ($sth || $dbh)->errstr };
        eval { $sth->finish; } if $sth;
        unless ($ok) {
            $self->{logger}->log(1, $error . (defined($detail) ? ": $detail" : ''))
                if $self->{logger};
            return;
        }
        $channel_notice = $row->{notice} if $row;
    }

    # Send the notice to the user who just joined.
    # mb123-B1: log explicitly which channel's notice is being sent and to whom.
    if (defined $channel_notice && $channel_notice ne '') {
        $self->{logger}->log(3,
            "userOnJoin() sending '$sChannel' notice to '$sNick'")
            if $self->{logger};
        return if $current && !$current->();
        botNotice($self, $sNick, $channel_notice);
    }

    return;
}




sub userCstat_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    # Administrator only
    return unless $ctx->require_level('Administrator');

    my $query = q{
        SELECT USER.nickname, USER_LEVEL.description
        FROM USER JOIN USER_LEVEL ON USER_LEVEL.id_user_level = USER.id_user_level
        WHERE USER.auth = 1
        ORDER BY USER_LEVEL.level, USER.nickname
    };

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database unavailable.'); return; }
    my $sth = $dbh->prepare($query);
    unless ($sth && $sth->execute) {
        $self->{logger}->log(1, "userCstat_ctx() SQL Error: $DBI::errstr");
        botNotice($self, $nick, 'Internal error (DB query failed).');
        $sth->finish if $sth;
        return;
    }

    my @entries;
    while (my $ref = $sth->fetchrow_hashref()) {
        my $u = $ref->{nickname}    // '';
        my $d = $ref->{description} // '';
        push @entries, "$u($d)" if $u ne '';
    }
    $sth->finish;

    unless (@entries) {
        botNotice($self, $nick, "Authenticated users: none");
        logBot($self, $ctx->message, undef, 'cstat', undef);
        return 0;
    }

    my $count = scalar(@entries);
    # JJ3: group by level — parse 'nick(Level)' format in @entries
    my %by_level;
    for my $e (@entries) {
        my ($lvl) = $e =~ /\(([^)]+)\)$/;
        $by_level{$lvl // 'Unknown'}++ if defined $lvl;
    }
    my $level_summary = %by_level
        ? join(', ', map { "$_:$by_level{$_}" } sort keys %by_level)
        : '';
    my $summary_str = $level_summary ? " ($level_summary)" : '';
    botNotice($self, $nick, "Authenticated users: $count$summary_str");

    my $per_line = 5;
    my $page     = 1;

    while (@entries) {
        my @chunk = splice(@entries, 0, $per_line);
        my $line  = sprintf("cstat[%02d]: %s", $page, join(' ', @chunk));

        if (length($line) > 360) {
            $line = truncate_utf8($line, 357);
        }

        botNotice($self, $nick, $line);
        $page++;
    }

    logBot($self, $ctx->message, undef, 'cstat', undef);
    return $count;
}


# Context-based: Add a new user with a specified hostmask and optional level
sub addUser_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    return unless $ctx->require_level("Master");
    my $user = $ctx->user;
    return unless $user;

    # Optional -n flag means: notify the added IRC nick.
    #
    # Supported forms:
    #   adduser <handle> <hostmask> [level]
    #   adduser <handle> -n <hostmask> [level]
    #   adduser -n <handle> <hostmask> [level]
    #
    # "handle" is the nickname stored in the Mediabot USER table, Eggdrop-style.
    my $notify_added_user = 0;
    @args = grep {
        if (defined($_) && $_ eq '-n') {
            $notify_added_user = 1;
            0;
        }
        else {
            1;
        }
    } @args;

    my ($name, $mask, $level) = @args;
    $level //= 'User';

    unless ($name && $mask && $mask =~ /@/) {
        botNotice($self, $nick, "Syntax: adduser <handle> [-n] <hostmask> [level]");
        return;
    }

    my $lookup_complete;
    my $existing_id = getIdUser($self, $name, \$lookup_complete);
    unless ($lookup_complete) {
        botNotice($self, $nick, "Unable to verify whether user $name already exists");
        return;
    }
    if (defined $existing_id) {
        botNotice($self, $nick, "User $name already exists");
        return;
    }

    my $id = userAdd($self, $mask, $name, undef, $level);
    unless ($id) {
        botNotice($self, $nick, "Unable to add user $name");
        return;
    }

    botNotice($self, $nick, "User $name added (id=$id, level=$level)");

    if ($notify_added_user) {
        my $warning = _adduser_notify_online_guard($self, $name, $mask);

        if (defined($warning) && $warning ne '') {
            $self->{logger}->log(1, $warning) if $self->{logger};

            my (undef, $console_chan) = eval { $self->getConsoleChan() };
            if (defined($console_chan) && $console_chan ne '') {
                botNotice($self, $console_chan, "WARNING: $warning");
            }

            botNotice($self, $nick, "User $name added, but not notified: $warning");
        }
        else {
            my $botnick = eval { $self->{irc}->nick_folded } || 'mediabot';
            my $login_handle = $name;

            botNotice(
                $self,
                $name,
                "You have been added as a Mediabot user with level $level. "
              . "Your Mediabot handle is '$login_handle'. "
              . "Set your password with: /msg $botnick pass my_fonky_password "
              . "then login with: /msg $botnick login $login_handle my_fonky_password"
            );

            botNotice($self, $nick, "User $name notified with password/login instructions.");
        }
    }

    logBot($self, $ctx->message, undef, "adduser", $name);
}

sub _adduser_irc_glob_match {
    my ($pattern, $value) = @_;
    return 0 unless defined($pattern) && defined($value);

    my $re = glob_pattern($pattern);
    return $value =~ /\A$re\z/i ? 1 : 0;
}

sub _adduser_notify_online_guard {
    my ($self, $name, $mask) = @_;

    $name //= '';
    $mask //= '';

    my %nicklists = ();
    if (defined($self->{hChannelsNicks}) && ref($self->{hChannelsNicks}) eq 'HASH') {
        %nicklists = %{ $self->{hChannelsNicks} };
    }
    else {
        my $ref = eval { $self->gethChannelNicks() };
        %nicklists = %{$ref} if $ref && ref($ref) eq 'HASH';
    }

    my @online_channels;
    for my $chan (sort keys %nicklists) {
        my @nicks = ();
        if (ref($nicklists{$chan}) eq 'ARRAY') {
            @nicks = @{ $nicklists{$chan} };
        }
        else {
            @nicks = eval { $self->gethChannelsNicksOnChan($chan) };
        }

        if (grep { defined($_) && lc($_) eq lc($name) } @nicks) {
            push @online_channels, $chan;
        }
    }

    unless (@online_channels) {
        my @known_channels = sort keys %nicklists;
        my $known = @known_channels ? join(', ', @known_channels) : 'none';
        return "adduser -n requested for '$name', but that nick is not currently visible in live nicklists (known channels: $known)";
    }

    my $seen = Mediabot::Users::SeenWriter::pending($self, $name);
    if (!$seen && (my $dbh = Mediabot::Helpers::current_dbh($self))) {
        # Account creation already committed. A failed lookup must suppress
        # the optional notification without interrupting the audit trail.
        my $rows = eval {
            Mediabot::Users::Seen::read_seen_rows($dbh, q{
                SELECT nick, channel, userhost, event_type, seen_at
                FROM USER_SEEN
                WHERE LOWER(nick) = LOWER(?)
                ORDER BY seen_at DESC
                LIMIT 1
            }, $name);
        };
        $seen = $rows->[0] if $rows;
    }

    # QUIT and NICK describe the previous holder of a possibly reused nick.
    return "adduser -n requested for '$name', but the last identity left or changed nick"
        if ($seen->{event_type} // '') =~ /\A(?:quit|nick)\z/i;

    my $userhost = $seen->{userhost} // '';
    unless ($userhost =~ /\A[^!\s\@\x00]+\@[^!\s\@\x00]+\z/) {
        return "adduser -n requested for '$name', visible on " . join(',', @online_channels)
             . ", but no USER_SEEN userhost is available to validate hostmask '$mask'";
    }

    my $fullmask = "$name!$userhost";

    unless (_adduser_irc_glob_match($mask, $fullmask) || _adduser_irc_glob_match($mask, $userhost)) {
        return "adduser -n requested for '$name', visible on " . join(',', @online_channels)
             . ", but current hostmask '$fullmask' does not match configured mask '$mask'";
    }

    return undef;
}




# Context-based addhost command: add a new hostmask to an existing user (Master only)
sub addUserHost_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    # Require Master privilege
    $ctx->require_level('Master') or return;

    # Expected: addhost <username> <hostmask>
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $target_user  = $args[0] // '';
    my $new_hostmask = $args[1] // '';

    if ($target_user eq '' || $new_hostmask eq '') {
        botNotice($self, $nick, "Syntax: addhost <username> <hostmask>");
        return;
    }

    # Basic sanitization (keep behavior: strip ';')
    $new_hostmask =~ s/;//g;
    $new_hostmask =~ s/^\s+|\s+$//g;

    unless (length $new_hostmask) {
        botNotice($self, $nick, "Syntax: addhost <username> <hostmask>");
        return;
    }

    my $complete;
    my $id_user = getIdUser($self, $target_user, \$complete);
    unless ($complete) {
        botNotice($self, $nick, 'Database unavailable.');
        return;
    }
    unless (defined $id_user) {
        botNotice($self, $nick, "User $target_user does not exist");
        logBot($self, $ctx->message, undef, "addhost", "User $target_user does not exist");
        return;
    }

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh && $dbh->{AutoCommit}) {
        botNotice($self, $nick, 'Database unavailable.');
        return;
    }

    my ($chk, $duplicate);
    my $checked = eval {
        $chk = $dbh->prepare(
            "SELECT id_user_hostmask FROM USER_HOSTMASK WHERE id_user=? AND hostmask=? LIMIT 1"
        ) or die "prepare failed\n";
        $chk->execute($id_user, $new_hostmask) or die "execute failed\n";
        $duplicate = $chk->fetchrow_arrayref;
        die "fetch failed\n" if $chk->err;
        1;
    };
    my $closed = $chk && eval { $chk->finish };
    unless ($checked && $closed) {
        $self->{logger}->log(1, 'addUserHost_ctx() hostmask lookup failed') if $self->{logger};
        botNotice($self, $nick, 'Database unavailable.');
        return;
    }
    if ($duplicate) {
        my $msg = $ctx->message->prefix . " Hostmask $new_hostmask already exists for user $target_user";
        $self->{logger}->log(0, $msg) if $self->{logger};
        noticeConsoleChan($self, $msg);
        logBot($self, $ctx->message, undef, "addhost", $msg);
        return;
    }

    Mediabot::Helpers::invalidate_hostmask_miss($self);
    # Recheck the account in the write itself in case it changed after lookup.
    my $ins;
    my $written = eval {
        $ins = $dbh->prepare(q{
            INSERT INTO USER_HOSTMASK (id_user, hostmask)
            SELECT id_user, ? FROM USER WHERE id_user = ? AND nickname = ?
        }) or die "prepare failed\n";
        my $count = $ins->execute($new_hostmask, $id_user, $target_user);
        defined($count) && "$count" eq '1' && !$ins->err;
    };
    my $finished = $ins && eval { $ins->finish };
    unless ($written && $finished) {
        $self->{logger}->log(1, 'addUserHost_ctx() hostmask insert unconfirmed') if $self->{logger};
        botNotice($self, $nick, "Unable to confirm hostmask addition for user $target_user");
        return;
    }

    my $msg = $ctx->message->prefix . " Hostmask $new_hostmask added for user $target_user";
    $self->{logger}->log(0, $msg);
    noticeConsoleChan($self, $msg);
    logBot($self, $ctx->message, undef, "addhost", $msg);

    botNotice($self, $nick, "Hostmask added for user $target_user");
}



# Delete a user from a channel
# Requires: authenticated + (Administrator+ OR channel-level >= 400)
sub userModinfoSyntax {
    my ($self, $message, $sNick, @tArgs) = @_;

    botNotice($self, $sNick, "Syntax: modinfo [#channel] automode <user> <OP|VOICE|NONE>");
    botNotice($self, $sNick, "Syntax: modinfo [#channel] greet <user> <greet> (use \"none\" to remove it)");
    botNotice($self, $sNick, "Syntax: modinfo [#channel] level <user> <level>");
}

# Modify user info (level, automode, greet) on a specific channel
sub userModinfo_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;

    # Require authentication
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " modinfo command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Resolve channel:
    # - If first arg is a #channel, use it
    # - Else fallback to ctx->channel if it is a channel
    my $channel = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $channel = shift @args;
    }
    else {
        my $ctx_chan = $ctx->channel // '';
        $channel = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($channel =~ /^#/) {
        userModinfoSyntax($self, $ctx->message, $nick, @args);
        return;
    }

    # Ensure channel object exists (case-insensitive)
    my $channel_obj = $self->{channels}{lc $channel} || $self->{channels}{lc($channel)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $channel does not exist");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || undef;
    unless (defined $id_channel) {
        $self->{logger}->log(1, "userModinfo_ctx(): could not resolve id_channel for $channel")
            if $self->{logger};
        botNotice($self, $nick, "Internal error: channel id not found.");
        return;
    }

    # Minimal syntax: <type> <handle> <value...>
    unless (
        defined $args[0] && $args[0] ne '' &&
        defined $args[1] && $args[1] ne '' &&
        defined $args[2] && $args[2] ne ''
    ) {
        userModinfoSyntax($self, $ctx->message, $nick, @args);
        return;
    }

    my $type          = lc($args[0]);
    my $target_handle = $args[1];

    my ($value, $success);
    if ($type eq 'level') {
        unless ($args[2] =~ /\A[0-9]+\z/ && $args[2] <= 500) {
            botNotice($self, $nick, "Cannot set user access higher than 500.");
            return;
        }
        $value = int($args[2]);
        $success = "Set level $args[2] on $channel for $target_handle";
    } elsif ($type eq 'automode' && $args[2] =~ /\A(?:OP|VOICE|NONE)\z/i) {
        $value = uc($args[2]);
        $success = "Set automode $value on $channel for $target_handle";
    } elsif ($type eq 'greet') {
        $value = @args == 3 && $args[2] =~ /\Anone\z/i ? undef : join(' ', @args[2..$#args]);
        $success = "Set greet (" . ($value // 'none') . ") on $channel for $target_handle";
    } else {
        userModinfoSyntax($self, $ctx->message, $nick, @args);
        return;
    }

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh && $dbh->{AutoCommit}) {
        botNotice($self, $nick, 'Database unavailable.');
        return;
    }

    my $admin = eval { $user->has_level('Administrator') } || 0;
    my $issuer_handle = eval { $user->handle } || eval { $user->nickname };
    my ($owned, $committing, $sth, $refusal, $denied, $issuer, $target);
    my $stage = 'lookup';
    my $finish = sub {
        my $cursor = $sth;
        undef $sth;
        $cursor->finish or die "cleanup failed\n";
    };
    my $ok = eval {
        my $uid = $user->id;
        $dbh->begin_work or die "begin failed\n";
        $owned = 1;

        # Lock identities, authority and the exact membership together. A
        # missing grant is distinct from a grant whose stored level is zero.
        my $sql = q{
            SELECT r.description AS actor_role, a.level AS actor_level,
                   t.id_user_channel AS membership_id, recipient.id_user AS target_id,
                   t.level AS target_level, t.automode AS target_mode, t.greet AS target_greet
              FROM CHANNEL c
              JOIN USER actor ON actor.id_user = ? AND actor.nickname = ?
              JOIN USER_LEVEL r ON r.id_user_level = actor.id_user_level
              LEFT JOIN USER_CHANNEL a ON a.id_channel = c.id_channel AND a.id_user = actor.id_user
              LEFT JOIN USER recipient ON recipient.nickname = ?
              LEFT JOIN USER_CHANNEL t ON t.id_channel = c.id_channel AND t.id_user = recipient.id_user
             WHERE c.id_channel = ? AND c.name = ?
        };
        $sql .= ' FOR UPDATE' unless $dbh->{Driver}{Name} eq 'SQLite';
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $sth->execute($uid, $issuer_handle, $target_handle, $id_channel, $channel)
            or die "execute failed\n";
        my $row = $sth->fetchrow_hashref;
        die "account lookup failed\n" if $sth->err || !$row;
        die "ambiguous lookup\n" if $sth->fetchrow_hashref || $sth->err;
        $finish->();

        $target = $row->{target_id};
        unless (defined $row->{membership_id}) {
            delete $self->{_uchan_level_cache}{"$target\x00" . lc($channel)} if defined $target;
            $refusal = "User $target_handle does not exist on $channel";
            die "missing membership\n";
        }
        $issuer = $row->{actor_level} // 0;
        my $current = $row->{target_level};
        die "invalid membership\n" unless defined($target) && defined($current)
            && $current =~ /\A[0-9]+\z/ && $issuer =~ /\A[0-9]+\z/;
        $admin &&= ($row->{actor_role} // '') =~ /\A(?:Owner|Master|Administrator)\z/i;
        unless ($admin) {
            if ($issuer < ($type eq 'greet' ? 1 : 400)) {
                $denied = 1;
                $refusal = "Your level does not allow you to use this command.";
            } elsif ($type eq 'greet') {
                $refusal = "Your level does not allow you to perform this command."
                    if $issuer < 400 && $uid ne $target;
            } elsif ($issuer <= $current) {
                $refusal = "Cannot modify a user with equal or higher access than your own.";
            } elsif ($type eq 'level' && $value >= $issuer) {
                $refusal = "You can't assign a level equal or higher than yours.";
            }
            die "permission denied\n" if defined $refusal;
        }

        my %previous = (level => $current, automode => $row->{target_mode}, greet => $row->{target_greet});
        my $old = $previous{$type};
        if (defined($old) ? defined($value) && $old eq $value : !defined($value)) {
            $refusal = "No change needed for $target_handle on $channel ($type).";
            die "unchanged\n";
        }

        $stage = 'update';
        # The three literal keys above are the only SQL column names allowed.
        die "invalid column\n" unless exists $previous{$type};
        $sth = $dbh->prepare("UPDATE USER_CHANNEL SET $type=? "
            . "WHERE id_user_channel=? AND id_user=? AND id_channel=? AND level=?")
            or die "prepare failed\n";
        my $count = $sth->execute($value, $row->{membership_id}, $target, $id_channel, $current);
        die "write unconfirmed\n" unless defined($count) && "$count" eq '1' && !$sth->err;
        $finish->();
        $committing = 1;
        $dbh->commit or die "commit failed\n";
        1;
    };
    unless ($ok) {
        eval { $sth->finish } if $sth;
        my $clean = !$owned || eval { $dbh->{AutoCommit} || $dbh->rollback };
        if ($committing || !$clean) {
            delete $self->{_uchan_level_cache}{"$target\x00" . lc($channel)}
                if defined($target) && $type eq 'level';
            botNotice($self, $nick, "Change unconfirmed. Check $target_handle on $channel before retrying.");
            return;
        }
        if ($denied) {
            my $prefix = $ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick;
            my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
            noticeConsoleChan($self, "$prefix modinfo command denied for user $issuer_handle"
                . " [level=$lvl] on $channel (chan_level=$issuer)");
        }
        unless (defined $refusal) {
            $self->{logger}->log(1, "userModinfo_ctx() $stage failed") if $self->{logger};
            $refusal = "Internal error (DB $stage failed).";
        }
        botNotice($self, $nick, $refusal);
        return;
    }

    delete $self->{_uchan_level_cache}{"$target\x00" . lc($channel)} if $type eq 'level';
    botNotice($self, $nick, $success);
    logBot($self, $ctx->message, $channel, "modinfo", @args);
    return $id_channel;
}




# Get timezone for a user (nickname / handle)
sub _get_user_tz {
    my ($self, $nick) = @_;

    my $dbh = Mediabot::Helpers::current_dbh($self) or return undef;
    my $sth = $dbh->prepare("SELECT tz FROM USER WHERE nickname = ?");
    unless ($sth && $sth->execute($nick)) {
        $sth->finish if $sth;
        return undef;
    }

    my $ref = $sth->fetchrow_hashref();
    $sth->finish;

    return $ref ? $ref->{tz} : undef;
}

# Set timezone for a user
sub _set_user_tz {
    my ($self, $nick, $tz) = @_;

    my $dbh = Mediabot::Helpers::current_dbh($self) or return 0;
    my $sth = $dbh->prepare("UPDATE USER SET tz=? WHERE nickname = ?");
    # C3/fix: guard prepare result before execute
    my $ok = ($sth && $sth->execute($tz, $nick)) ? 1 : 0;
    $sth->finish if $sth;

    return $ok;
}

# Clear timezone for a user
sub _del_user_tz {
    my ($self, $nick) = @_;

    my $dbh = Mediabot::Helpers::current_dbh($self) or return 0;
    my $sth = $dbh->prepare("UPDATE USER SET tz=NULL WHERE nickname = ?");
    # C3/fix: guard prepare result before execute
    my $ok = ($sth && $sth->execute($nick)) ? 1 : 0;
    $sth->finish if $sth;

    return $ok;
}

# date [tz|nick|alias|list|me|user add/del ...]
sub mbModUser_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;        # caller IRC nick
    my $channel = $ctx->channel;     # may be undef (private)
    my $message = $ctx->message;

    # A stored hostmask can resolve to a privileged user object even when the
    # caller is not authenticated.  Every moduser branch mutates account state,
    # so enforce both authentication and the documented Administrator level at
    # the command boundary before looking up a target or touching the database.
    $ctx->require_level('Administrator') or return;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # ---------------------------------------------------------
    # Resolve caller user object (Context first, then legacy)
    # ---------------------------------------------------------
    my $user = $ctx->user || eval { $self->get_user_from_message($message) };

    unless ($user) {
        botNotice($self, $nick, "User not found.");
        return;
    }

    my $uid    = eval { $user->id };
    my $handle = eval { $user->nickname } || $nick;
    my $level  = eval { $user->level };

    # ---------------------------------------------------------
    # Arguments dispatch
    # moduser <user> level <Owner|Master|Administrator|User> [force]
    # moduser <user> autologin <on|off>
    # moduser <user> fortniteid <id>
    # ---------------------------------------------------------
    unless (@args) {
        _sendModUserSyntax($self, $nick);
        return;
    }

    my $target_nick = shift @args;
    my $complete;
    my $target_uid = getIdUser($self, $target_nick, \$complete);
    unless ($complete) {
        botNotice($self, $nick, "Internal error (DB lookup failed).");
        return;
    }

    unless ($target_uid) {
        botNotice($self, $nick, "User: $target_nick does not exist");
        return;
    }

    unless (@args) {
        _sendModUserSyntax($self, $nick);
        return;
    }

    my $subcmd = shift @args;
    my @original_args_for_log = ($target_nick, $subcmd, @args);

    # =========================================================
    # LEVEL MODIFICATION
    # =========================================================
    if ($subcmd =~ /^level$/i) {

        my $target_level_str = lc($args[0] // '');
        unless ($target_level_str =~ /^(owner|master|administrator|user)$/) {
            botNotice($self, $nick, "moduser $target_nick level <Owner|Master|Administrator|User>");
            return;
        }

        my $dbh = Mediabot::Helpers::current_dbh($self);
        my $roles = $dbh && $dbh->{AutoCommit}
            ? _moduser_roles($dbh, $uid, $handle, $target_uid, $target_nick, $target_level_str)
            : undef;
        unless ($roles && defined($level) && "$level" eq "$roles->{actor_rank}") {
            botNotice($self, $nick, "Internal error (DB lookup failed).");
            return;
        }
        my $target_level  = $roles->{requested_rank};
        my $current_level = $roles->{current_rank};

        # Safety: avoid accidental ownership transfer
        if ($target_level == 0 && $level == 0 && (!defined($args[1]) || $args[1] !~ /^force$/i)) {
            botNotice($self, $nick, "Do you really want to do that?");
            botNotice($self, $nick, "If you know what you're doing: moduser $target_nick level Owner force");
            return;
        }

        # Only allow if caller has strictly higher privileges (numeric "lower") than both
        if ($level < $current_level && $level < $target_level) {
            if ($target_level == $current_level) {
                botNotice($self, $nick, "User $target_nick is already a global $target_level_str.");
            }
            else {
                if (_moduser_change_level($self, $dbh, $roles, $uid, $handle, $target_uid, $target_nick)) {
                    botNotice($self, $nick, "User $target_nick is now a global $target_level_str.");
                    logBot($self, $message, $channel, "moduser", @original_args_for_log);
                }
                else {
                    botNotice($self, $nick, "Could not set $target_nick as global $target_level_str.");
                }
            }
        }
        else {
            my $target_desc = $roles->{current_name};
            if ($target_level == $current_level) {
                botNotice($self, $nick, "You can't set $target_nick to $target_level_str: they're already $target_desc.");
            }
            else {
                botNotice($self, $nick, "You can't set $target_nick ($target_desc) to $target_level_str.");
            }
        }

        return;
    }

    # =========================================================
    # AUTOLOGIN and FORTNITEID share the same write confirmation rules.
    # =========================================================
    if ($subcmd =~ /\A(?:autologin|fortniteid)\z/i) {
        my $auto = lc($subcmd) eq 'autologin';
        my $value = $args[0] // '';
        my ($lookup, $update, $already, $success, $event);
        my (@read_bind, @write_bind);
        if ($auto) {
            my $flag = uc($value);
            unless ($flag eq 'ON' || $flag eq 'OFF') {
                botNotice($self, $nick, "moduser $target_nick autologin <on|off>");
                return;
            }
            $lookup = q{SELECT CASE WHEN username = '#AUTOLOGIN#' THEN 'ON' ELSE 'OFF' END AS flag
                        FROM USER WHERE id_user = ? AND nickname = ?};
            $update = $flag eq 'ON'
                ? q{UPDATE USER SET username = '#AUTOLOGIN#' WHERE id_user = ? AND nickname = ?}
                : q{UPDATE USER SET username = NULL WHERE id_user = ? AND nickname = ? AND username = '#AUTOLOGIN#'};
            $already = "Autologin is already $flag for $target_nick";
            $success = "Set autologin $flag for $target_nick";
            $event = 'moduser';
        } else {
            unless (length $value) {
                botNotice($self, $nick, "moduser $target_nick fortniteid <id>");
                return;
            }
            $lookup = q{SELECT CASE WHEN fortniteid = ? THEN 'ON' ELSE 'OFF' END AS flag
                        FROM USER WHERE id_user = ? AND nickname = ?};
            $update = 'UPDATE USER SET fortniteid = ? WHERE id_user = ? AND nickname = ?';
            @read_bind = @write_bind = ($value);
            $already = "fortniteid is already $value for $target_nick";
            $success = "Set fortniteid $value for $target_nick";
            $event = 'fortniteid';
        }
        my $dbh = Mediabot::Helpers::current_dbh($self);
        unless ($dbh && $dbh->{AutoCommit}) {
            botNotice($self, $nick, "Internal error (DB lookup failed).");
            return;
        }
        my $select_one = sub {
            my ($sth, $row);
            my $ok = eval {
                $sth = $dbh->prepare($lookup) or die "prepare failed\n";
                $sth->execute(@read_bind, $target_uid, $target_nick) or die "execute failed\n";
                $row = $sth->fetchrow_hashref;
                die "lookup failed\n" if $sth->err || !$row;
                1;
            };
            my $finished = $sth && eval { $sth->finish };
            return undef unless $ok && $finished && ($row->{flag} // '') =~ /\A(?:ON|OFF)\z/;
            return $row->{flag} eq ($auto ? uc($value) : 'ON') ? 1 : 0;
        };
        my $matches = $select_one->();
        unless (defined $matches) {
            botNotice($self, $nick, "Internal error (DB lookup failed).");
            return;
        }
        if ($matches) {
            botNotice($self, $nick, $already);
            return;
        }

        my ($sth, $count);
        my $ok = eval {
            $sth = $dbh->prepare($update) or die "prepare failed\n";
            $count = $sth->execute(@write_bind, $target_uid, $target_nick);
            defined($count) && !$sth->err;
        };
        my $finished = $sth && eval { $sth->finish };
        # A concurrent update can make this a no-op. Never repeat the write
        # or claim credit for a value that was only confirmed by a reread.
        if ($ok && $finished && ($count eq '0E0' || $count eq '0') && $select_one->()) {
            botNotice($self, $nick, $already);
            return;
        }
        unless ($ok && $finished && $count eq '1') {
            botNotice($self, $nick, "Internal error (DB update failed).");
            return;
        }
        botNotice($self, $nick, $success);
        logBot($self, $message, $channel, $event, @original_args_for_log);
        return $count;
    }

    # =========================================================
    # Unknown subcommand
    # =========================================================
    botNotice($self, $nick, "Unknown moduser command: $subcmd");
    return;
}

# Helper: print moduser usage
sub _sendModUserSyntax {
    my ($self, $sNick) = @_;
    botNotice($self, $sNick, "moduser <user> level <Owner|Master|Administrator|User>");
    botNotice($self, $sNick, "moduser <user> autologin <on|off>");
    botNotice($self, $sNick, "moduser <user> fortniteid <id>");
}

# Read the actor, target and requested role together. USER_LEVEL.description
# has no unique constraint, so a second match is not a usable decision.
sub _moduser_roles {
    my ($dbh, $uid, $handle, $target_uid, $target_nick, $requested) = @_;
    my ($sth, $row);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            SELECT a.id_user_level AS actor_id, a.level AS actor_rank, a.description AS actor_name,
                   c.id_user_level AS current_id, c.level AS current_rank, c.description AS current_name,
                   r.id_user_level AS requested_id, r.level AS requested_rank, r.description AS requested_name
            FROM USER op
            JOIN USER_LEVEL a ON a.id_user_level = op.id_user_level
            JOIN USER t ON t.id_user = ? AND t.nickname = ?
            JOIN USER_LEVEL c ON c.id_user_level = t.id_user_level
            JOIN USER_LEVEL r ON LOWER(r.description) = ?
            WHERE op.id_user = ? AND op.nickname = ?
            LIMIT 2
        }) or die "prepare failed\n";
        $sth->execute($target_uid, $target_nick, $requested, $uid, $handle) or die "execute failed\n";
        $row = $sth->fetchrow_hashref;
        die "missing role\n" if $sth->err || !$row;
        die "ambiguous role\n" if $sth->fetchrow_hashref || $sth->err;
        1;
    };
    my $finished = $sth && eval { $sth->finish };
    return undef unless $ok && $finished;
    my %rank = (owner => 0, master => 1, administrator => 2, user => 3);
    for my $part (qw(actor current requested)) {
        my $name = lc($row->{"${part}_name"} // '');
        return undef unless exists $rank{$name}
            && ($row->{"${part}_rank"} // '') eq $rank{$name}
            && ($row->{"${part}_id"} // '') =~ /\A[1-9][0-9]*\z/;
    }
    return undef unless lc($row->{requested_name}) eq $requested;
    return $row;
}

sub _moduser_change_level {
    my ($self, $dbh, $roles, $uid, $handle, $target_uid, $target_nick) = @_;
    my ($sth, $count);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            UPDATE USER SET id_user_level = ?
            WHERE id_user = ? AND nickname = ? AND id_user_level = ?
              AND EXISTS (SELECT 1 FROM USER op
                          WHERE op.id_user = ? AND op.nickname = ? AND op.id_user_level = ?)
        }) or die "prepare failed\n";
        $count = $sth->execute($roles->{requested_id}, $target_uid, $target_nick,
                               $roles->{current_id}, $uid, $handle, $roles->{actor_id});
        defined($count) && "$count" eq '1' && !$sth->err;
    };
    my $finished = $sth && eval { $sth->finish };
    # An applied change still invalidates cached roles if cleanup fails.
    _refresh_global_roles($self) if $ok;
    return $ok && $finished;
}

sub _refresh_global_roles {
    my ($self) = @_;
    # SQL handle matching may differ from Perl nickname comparisons. Expire all
    # short-lived fullmask lookups so every alias reloads its confirmed role.
    # An exception during statement cleanup must not preserve stale grants.
    Mediabot::Helpers::clear_user_cache($self);
    if ($self->{partyline} && $self->{partyline}->can('refresh_account_authority')) {
        $self->{partyline}->refresh_account_authority;
    }
}

# Set global user level (Owner/Master/Administrator/User)
sub setUserLevel {
    my ($self, $sUser, $id_user_level) = @_;

    my $sQuery = "UPDATE USER SET id_user_level=? WHERE nickname = ?";
    my $dbh = Mediabot::Helpers::current_dbh($self) or return 0;
    my $sth = $dbh->prepare($sQuery);

    unless ($sth && $sth->execute($id_user_level, $sUser)) {
        $self->{logger}->log(1, "SQL Error : " . $DBI::errstr . " Query : " . $sQuery);
        $sth->finish if $sth;
        return 0;
    }
    _refresh_global_roles($self);
    $sth->finish;
    return 1;
}



# Delete a registered account and its channel relations after authorization.
sub delUser_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $message = $ctx->message;
    my $nick    = $ctx->nick;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Remove caller nick if injected
    shift @args if @args && lc($args[0]) eq lc($nick);

    return unless $ctx->require_level("Master");
    my $user = $ctx->user;
    return unless $user;

    my $target = $args[0] // '';
    $target =~ s/^\s+|\s+$//g;

    if ($target eq '') {
        botNotice($self, $nick, "Syntax: deluser <username>");
        return;
    }

    # Consume the old request even if the lookup fails. A later retry must
    # never confirm a different account that inherited either nickname.
    my $confirm_key = "_deluser_pending_${nick}_${target}";
    my $pending = delete $self->{$confirm_key};
    my $operator_id = $user->id;
    my $complete;
    my $id_user = getIdUser($self, $target, \$complete);
    unless ($complete && defined($operator_id) && $operator_id =~ /\A[1-9][0-9]*\z/) {
        botNotice($self, $nick, 'Unable to verify accounts. Deletion cancelled.');
        return;
    }
    unless (defined $id_user) {
        botNotice($self, $nick, "Undefined user $target");
        return;
    }

    my $now_confirm = time();
    if (!$pending
        || ($pending->{operator_id} // '') ne $operator_id
        || ($pending->{target_id} // '') ne $id_user
        || ($pending->{at} // 0) > $now_confirm
        || ($now_confirm - ($pending->{at} // 0)) > 30)
    {
        $self->{$confirm_key} = {
            at => $now_confirm, operator_id => $operator_id, target_id => $id_user,
        };
        botNotice($self, $nick,
            "WARNING: This will permanently delete user '$target' (id=$id_user). "
          . "Repeat the command within 30s to confirm.");
        return;
    }

    # B2/B3/A2: atomic transaction + cascade + eval safety
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database unavailable.'); return; }
    if ($self->{_seen_writer} && Mediabot::Users::SeenWriter::deletion_busy($self, $dbh, $target)) {
        botNotice($self, $nick, 'Activity update pending. Retry deletion shortly.');
        return;
    }
    # MB928: DBI normally returns failure with RaiseError disabled. Check
    # every step, and roll back only a transaction started by this command.
    my $transaction_started = 0;
    my $ok = eval {
        $dbh->begin_work or die "begin_work failed: " . $dbh->errstr . "\n";
        $transaction_started = 1;
        $dbh->do("DELETE FROM USER_CHANNEL  WHERE id_user=?", undef, $id_user)
            or die "delete USER_CHANNEL failed: " . $dbh->errstr . "\n";
        $dbh->do("DELETE FROM USER_HOSTMASK WHERE id_user=?", undef, $id_user)
            or die "delete USER_HOSTMASK failed: " . $dbh->errstr . "\n";
        $dbh->do("DELETE FROM USER_SEEN     WHERE nick = ?",  undef, lc($target))
            or die "delete USER_SEEN failed: " . $dbh->errstr . "\n";
        my $deleted = $dbh->do("DELETE FROM USER WHERE id_user=? AND nickname=?",
            undef, $id_user, $target);
        die "delete USER unconfirmed\n"
            unless defined($deleted) && "$deleted" eq '1' && !$dbh->err;
        $dbh->commit or die "commit failed: " . $dbh->errstr . "\n";
        1;
    };
    if (!$ok) {
        my $error = $@;
        eval { $dbh->rollback } if $transaction_started;
        $self->{logger}->log(0, "delUser_ctx: transaction failed for $target: $error");
 botNotice($self, $nick, "Database error -- user not deleted.");
        return;
    }

    # Revoke only after commit: rolled-back deletions retain their live state.
    Mediabot::Helpers::clear_user_cache($self);
    my $grant_prefix = "$id_user\x00";
    for my $key (keys %{ $self->{_uchan_level_cache} || {} }) {
        delete $self->{_uchan_level_cache}{$key} if index($key, $grant_prefix) == 0;
    }
    if ($self->{auth} && $self->{auth}->can('logout')) {
        $self->{auth}->logout($id_user, skip_db => 1);
    }
    if ($self->{partyline} && $self->{partyline}->can('refresh_account_authority')) {
        $self->{partyline}->refresh_account_authority;
    }

    my $msg = "User $target (id_user: $id_user) has been deleted";
    $self->{logger}->log(0, "delUser_ctx: $msg (by $nick)");
    botNotice($self, $nick, $msg);
    logBot($self, $message, undef, "deluser", $msg);
}







# mb677: reminders implementation moved to Mediabot::CommunityState.


# ---------------------------------------------------------------------------
# mbCalcLast_ctx --- !calclast [n]
# Show the last N calc results for the calling nick (default 3).
# ---------------------------------------------------------------------------
sub mbCalcLast_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    if (@args == 1 && defined($args[0]) && lc($args[0]) eq 'clear') {
        Mediabot::CalcHistory::clear($self, $nick);
        $ctx->reply_private('Your calc history is now empty.');
        return 1;
    }

    my $limit;
    if (@args) {
        unless (@args == 1 && defined($args[0]) && $args[0] =~ /\A[1-3]\z/) {
            $ctx->reply_private('Syntax: calclast [1-3 or clear]');
            return 1;
        }
        $limit = int($args[0]);
    }

    my @entries = Mediabot::CalcHistory::recent($self, $nick, $limit);
    my $shown = scalar @entries;
    unless ($shown) {
        $ctx->reply_private('No calc history yet.');
        return 1;
    }

    $ctx->reply('Last ' . $shown . ' calc(s) for ' . $nick . ':');
    for my $entry (@entries) {
        $ctx->reply('  ' . $entry);
    }

    return 1;
}


# ---------------------------------------------------------------------------
# mbAlias_ctx --- !alias <alias> <command>
# Create/delete/list IRC command aliases (Owner only). Stored in BOT_ALIAS.
# Requires: CREATE TABLE BOT_ALIAS (
#   id_alias INT AUTO_INCREMENT PRIMARY KEY,
#   alias VARCHAR(32) NOT NULL UNIQUE,
#   command VARCHAR(64) NOT NULL,
#   created_by VARCHAR(64),
#   created_at DATETIME DEFAULT NOW()
# ) ENGINE=InnoDB;
# ---------------------------------------------------------------------------
sub mbAlias_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    return unless $ctx->require_level('Owner');

    # B6/fix: lazy-load alias cache from DB on first use
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database unavailable.'); return; }
    unless ($self->{_alias_cache_loaded}) {
        my ($sth_l, %aliases);
        my $loaded = eval {
            $sth_l = $dbh->prepare('SELECT alias, command FROM BOT_ALIAS')
                or die "alias prepare failed\n";
            $sth_l->execute() or die "alias execute failed\n";
            while (my $r = $sth_l->fetchrow_hashref) {
                $aliases{$r->{alias}} = $r->{command};
            }
            die "alias fetch failed\n" if $sth_l->can('err') && $sth_l->err;
            1;
        };
        eval { $sth_l->finish } if $sth_l;
        unless ($loaded) {
            botNotice($self, $nick, 'Database error.');
            return;
        }
        $self->{_alias_cache} = \%aliases;
        $self->{_alias_cache_loaded} = 1;
    }

    my $subcmd = lc(shift @args // '');

    if ($subcmd eq 'list') {
        my $sth = $dbh->prepare('SELECT alias, command FROM BOT_ALIAS ORDER BY alias');
        unless ($sth && $sth->execute()) {
            botNotice($self, $nick, 'Database error.'); $sth->finish if $sth; return;
        }
        my @rows;
        while (my $r = $sth->fetchrow_hashref) { push @rows, $r; }
        $sth->finish;
        unless (@rows) { botNotice($self, $nick, 'No aliases defined.'); return 1; }
        # W7: show total count in header
        botNotice($self, $nick, scalar(@rows) . ' alias(es) defined:');
        botNotice($self, $nick, "  $_->{alias} => $_->{command}") for @rows;
        return 1;
    }

    if ($subcmd eq 'del') {
        my $alias = lc(shift @args // '');
        unless ($alias =~ /^[a-z0-9_-]+$/) {
            botNotice($self, $nick, 'Syntax: alias del <alias>'); return;
        }
        my $sth = $dbh->prepare('DELETE FROM BOT_ALIAS WHERE alias = ?');
        if ($sth && $sth->execute($alias) && $sth->rows > 0) {
            $sth->finish;
            delete $self->{_alias_cache}{$alias};
            botNotice($self, $nick, "Alias '$alias' deleted.");
        } else {
            $sth->finish if $sth;
            botNotice($self, $nick, "Alias '$alias' not found.");
        }
        return 1;
    }

    # alias set <alias> <command>
    my $alias   = lc($subcmd);
    my $command = lc(shift @args // '');
    unless ($alias =~ /^[a-z0-9_-]{1,32}$/ && $command =~ /^[a-z0-9_-]{1,64}$/) {
        botNotice($self, $nick, 'Syntax: alias <alias> <command> | alias del <alias> | alias list');
        return;
    }

    my $sth = $dbh->prepare(q{
        INSERT INTO BOT_ALIAS (alias, command, created_by)
        VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE command = VALUES(command), created_by = VALUES(created_by)
    });
    unless ($sth && $sth->execute($alias, $command, $nick)) {
        botNotice($self, $nick, 'Database error.'); $sth->finish if $sth; return;
    }
    $sth->finish;
    $self->{_alias_cache}{$alias} = $command;
    botNotice($self, $nick, "Alias '$alias' => '$command' set.");
    return 1;
}



# ---------------------------------------------------------------------------
# _seconds_to_human($secs) — convert seconds to '3h 14m' style string
# B19/fix: was missing, caused crash in mbKarmaHist_ctx
# ---------------------------------------------------------------------------
sub _seconds_to_human {
    my ($secs) = @_;
    $secs = int($secs // 0);
    return '0s' unless $secs > 0;
    my $d = int($secs / 86400); $secs %= 86400;
    my $h = int($secs / 3600);  $secs %= 3600;
    my $m = int($secs / 60);    $secs %= 60;
    my $s = $secs;
    return "${d}d ${h}h" if $d;
    return "${h}h ${m}m" if $h;
    return "${m}m ${s}s" if $m;
    return "${s}s";
}


# mb677: polls implementation moved to Mediabot::CommunityState.

# mb677: notes implementation moved to Mediabot::CommunityState.


# ---------------------------------------------------------------------------
# mbKarmaReset_ctx --- !karmareset <nick>  (V3)
# Reset a nick's karma to 0. Requires Admin level.
# ---------------------------------------------------------------------------







# ---------------------------------------------------------------------------
# mbWeatherCompare_ctx --- !weather compare <city1> <city2>
# Compare cached weather for two cities. Use | between multiword locations.
# ---------------------------------------------------------------------------
sub mbWeatherCompare_ctx {
    my ($ctx, $args) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    $args //= $ctx->args;
    my @args    = (ref($args) eq 'ARRAY') ? @$args : ();

    my $query = join(' ', @args);
    my @cities = $query =~ /\|/ ? split(/\|/, $query, -1) : @args;
    @cities = map { _weather_location($_) } @cities if @cities == 2;
    if (@cities != 2 || $cities[0] eq '' || $cities[1] eq '') {
        botNotice($self, $nick, 'Syntax: weather compare <city1> <city2> (use | between multiword locations)');
        return;
    }

    # Match the maximum stale-fallback age in displayWeather_ctx.
    my $now = time();
    my $max_age = 900;
    my @parts;
    for my $city (@cities) {
        my $cache_key = lc($city);
        my $cache     = $self->{_weather_cache}{$cache_key};
        if ($cache && defined($cache->{ts}) && $cache->{ts} <= $now
            && $now - $cache->{ts} <= $max_age && ($cache->{text} // '') ne '') {
            push @parts, $cache->{text};
        } else {
            push @parts, "$city: no cached data (use !weather $city first)";
        }
    }

    botPrivmsg($self, $channel, join('  ||  ', @parts));
    return 1;
}


# ---------------------------------------------------------------------------
# mbMorse_ctx --- !morse <text>
# ---------------------------------------------------------------------------
sub mbMorse_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $decode = @args && lc($args[0]) eq '-d';
    shift @args if $decode;
    my $text = uc(join(' ', @args));
    $text =~ s/^\s+|\s+$//g;
    if ($decode && !length $text) { botNotice($self, $nick, 'Syntax: morse -d <Morse code>'); return; }
    unless ($text ne '') { botNotice($self, $nick, 'Syntax: morse <text>'); return; }
    if (!$decode && length($text) > 80) { botNotice($self, $nick, 'Text too long (max 80 chars).'); return; }
    my %code = (
        A=>'.-',   B=>'-...',  C=>'-.-.',  D=>'-..',   E=>'.',
        F=>'..-.',  G=>'--.',   H=>'....',  I=>'..',    J=>'.---',
        K=>'-.-',   L=>'.-..',  M=>'--',    N=>'-.',    O=>'---',
        P=>'.--.',  Q=>'--.-',  R=>'.-.',   S=>'...',   T=>'-',
        U=>'..-',   V=>'...-',  W=>'.--',   X=>'-..-',  Y=>'-.--',
        Z=>'--..',  '0'=>'-----','1'=>'.----','2'=>'..---','3'=>'...--',
        '4'=>'....-','5'=>'.....','6'=>'-....','7'=>'--...','8'=>'---..',
        '9'=>'----.',
    );
    if ($decode) {
        my $too_long = 'Morse input too long. Split it into shorter messages.';
        if (length($text) > 2400) { botNotice($self, $nick, $too_long); return; }
        my %letters = (reverse(%code), '?' => '?');
        my @decoded;
        for my $word (split m{/}, $text, -1) {
            my @symbols = split ' ', $word;
            if (!@symbols || grep { !exists $letters{$_} } @symbols) {
                botNotice($self, $nick, 'Invalid Morse. Separate letters with spaces and words with /.');
                return;
            }
            push @decoded, join('', map { $letters{$_} } @symbols);
        }
        my $message = join(' ', @decoded);
        if (length($message) > 400) { botNotice($self, $nick, $too_long); return; }
        botPrivmsg($self, $channel, $message);
        return 1;
    }
    my @words = split /\s+/, $text;
    my @enc   = map {
        join(' ', map { $code{$_} // '?' } split //, $_)
    } @words;
    my $result = join(' / ', @enc);
    botPrivmsg($self, $channel, $result);
    return 1;
}

# ---------------------------------------------------------------------------
# mbAbbrev_ctx --- !abbrev <text>
# Extract initials to form an acronym.
# ---------------------------------------------------------------------------
sub mbAbbrev_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $text = join(' ', @args);
    $text =~ s/^\s+|\s+$//g;
    unless ($text ne '') { botNotice($self, $nick, 'Syntax: abbrev <text>'); return; }
    my @words  = split /\s+/, $text;
    my $abbrev = join('', map { uc(substr($_, 0, 1)) } @words);
    # HH1: show source word count for context
    my $wcount = scalar @words;
    botPrivmsg($self, $channel, "$nick: $abbrev ($wcount word(s))");
    logBot($self, $ctx->message, $channel, 'abbrev', $abbrev);  # Q1
    return 1;
}




# ---------------------------------------------------------------------------
# mbDefine_ctx --- !define <word>
# Fetch a definition from Wiktionary without blocking the IRC event loop.
# ---------------------------------------------------------------------------
sub mbDefine_ctx {
    my ($ctx) = @_;
    my $self = $ctx->bot;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Decode each argument before joining: command callers can supply both
    # UTF-8 bytes and character strings, which Perl cannot mix implicitly.
    my @words = map { scalar _define_word_text($_) } @args;
    if (grep { !defined($_) || /[\x00-\x1f\x7f-\x9f]/ } @words) {
        $ctx->reply_private('Invalid word.');
        return;
    }
    my $word = join('_', @words);
    $word =~ s/^\s+|\s+$//g;

    unless ($word ne '') {
        $ctx->reply_private('Syntax: define <word>');
        return;
    }

    if ($word =~ /[^\w\s-]/ || _utf8_text_bytes($word) > 64) {
        $ctx->reply_private('Invalid word.');
        return;
    }

    my $lang = eval { $self->{conf}->get('main.DEFINE_LANG') } // 'en';
    $lang = 'en' unless $lang =~ /\A[a-z]{2,5}\z/;

    my $binding = capture_delivery_context($self, scalar eval { $ctx->channel });
    return _define_lookup_async(
        $self,
        $word,
        $lang,
        sub {
            my ($message) = @_;
            return unless delivery_context_current($self, $binding);
            $message = "define: could not fetch definition for '$word'."
                unless defined($message) && !ref($message) && $message ne '';
            $ctx->reply($message);
        },
    );
}


# Game implementation: Mediabot::Games::Trivia (imported above).

# =============================================================================
# mb115: Achievements / Profil / Radar
# =============================================================================

# Achievement presentation: Mediabot::Users::AchievementView (imported above).

# ---------------------------------------------------------------------------
# mbProfil_ctx --- !profil [nick]
# Fiche d'identité complète d'un nick sur le canal courant.
# ---------------------------------------------------------------------------
# mb665: compact contribution counters from existing community tables.
# Keep this outside mbProfil_ctx so the profile's historical/SQL contract stays
# easy to audit: no additional CHANNEL_LOG gather and one isolated, fail-soft
# read for QUOTES + FACTOID only.
# mb670-B: implementation moved to Mediabot::SocialHistory (_profile_community_footprint).
# mb670-B: implementation moved to Mediabot::SocialHistory (mbProfil_ctx).
# Helper : formate les grands nombres (1234 → 1.2k, 12345 → 12k)
# mb629-B1: poids RÉEL d'une ligne sur le fil IRC. Ce fichier declare
# « use utf8 » : ses chaines sont des CARACTERES, or la limite IRC est en
# OCTETS. Un emoji pese 4 octets pour une seule case de largeur — compter
# avec length() surestimerait la place disponible d'un cote et la
# sous-estimerait de l'autre, et une ligne tronquee par le serveur couperait
# une sequence de couleur en deux.
sub _irc_bytes {
    return _utf8_text_bytes(@_);
}


# Channel activity radar: Mediabot::Stats::Radar (imported above).

# =============================================================================
# mb116: Dashboard / Duel / Horoscope
# =============================================================================

# ---------------------------------------------------------------------------
# mbDashboard_ctx --- !dashboard / !chanstats
# Tableau de bord complet du canal courant : activité, top contributeurs,
# top mots, sparkline 7 jours, karma vortex, ambiance globale.
# ---------------------------------------------------------------------------
# mb670-B: implementation moved to Mediabot::SocialHistory (mbDashboard_ctx).

# Horoscope command and zodiac helpers: Mediabot::Users::Horoscope (imported above).

# Game implementation: Mediabot::Games::QuoteGame (imported above).

# ---------------------------------------------------------------------------
# mbMood_ctx --- !mood
# Détection d'humeur du canal sur la dernière heure.
# Patterns FR + EN.
# ---------------------------------------------------------------------------
# mb670-B: implementation moved to Mediabot::SocialHistory (mbMood_ctx).
# =============================================================================
# mb118: Leaderboard / Chronos
# =============================================================================

# ---------------------------------------------------------------------------
# mbLeaderboard_ctx --- !leaderboard [msgs|karma|trivia|duels|achievs]
# Classement consolidé multi-métriques du canal courant.
# Par défaut : affiche le top 3 dans chaque catégorie.
# ---------------------------------------------------------------------------

# mb670-B: implementation moved to Mediabot::SocialHistory (mbLeaderboard_ctx).
# ---------------------------------------------------------------------------
# mbAwards_ctx --- !awards [7d|30d]
# mb666: compact cross-feature channel awards. This is deliberately NOT a
# second leaderboard: each category names one role from a bounded recent
# window. Heavy reads run under CommandAsync from the public dispatcher.
# ---------------------------------------------------------------------------





# ---------------------------------------------------------------------------
# mbYearbook_ctx --- !yearbook [YYYY]
# mb667: one bounded annual portrait of the current channel. Historical data
# is merged through channel_log_gather(), so a year split between live and the
# archive is counted exactly once per source. No random scan, no persistence.
# ---------------------------------------------------------------------------






# ---------------------------------------------------------------------------
# mbChronos_ctx --- !chronos
# Chronologie ASCII des événements marquants du canal :
#   - premier message du canal
#   - jour record (plus de messages)
#   - heure record (plus de messages dans une heure)
#   - dernier message
#   - karma all-time leader
#   - trivia all-time champion
#   - première mention de chaque "veteran" (top 5 messages)
# ---------------------------------------------------------------------------
# mb670-B: implementation moved to Mediabot::SocialHistory (mbChronos_ctx).
# Channel capability/state views: Mediabot::Diagnostics::Commands (imported above).

# ===========================================================================
# mbRecap_ctx --- !recap [<window>] [ai]
# mb472 : résume en NOTICE privé ce qui s'est dit sur un canal pendant une
# fenêtre de temps. Fonctionnalité vitrine prévue par la direction 3.3 (§5).
#
# Fenêtre :
#   - !recap            -> depuis la dernière activité connue de l'appelant sur
#                          ce canal (USER_SEEN.seen_at), plafonnée à RECAP_MAX_H ;
#                          à défaut de seen, RECAP_DEFAULT_H heures.
#   - !recap 2h / 30m / 90m -> fenêtre explicite, plafonnée à RECAP_MAX_H.
#   - !recap ai         -> résumé en langage naturel via Claude (si configuré),
#                          sinon repli sur le résumé statistique.
#
# Sortie : statistique par défaut (nb messages, top parleurs, plage, échantillon),
# toujours en NOTICE privé pour ne pas flooder le canal.
#
# Garde-fous : fenêtre bornée (RECAP_MAX_H, défaut 24h), lignes lues bornées
# (RECAP_MAX_ROWS, défaut 2000), cooldown par nick (RECAP_COOLDOWN_S, défaut 30s).
# Lecture seule ; s'appuie sur l'index composite idx_channel_log_channel_ts (A4).
# ===========================================================================
# mb609-B1: texte de service localise, avec repli sur la formulation
# historique anglaise si le module Claude n'est pas charge.
# mb670-B: implementation moved to Mediabot::SocialHistory (_recap_text).
# mb624-B1: LA syntaxe de recap, ecrite UNE fois — l'aide et les messages
# d'erreur la lisent au meme endroit (meme discipline que 'ai summary', mb623).
our @RECAP_USAGE_LINES = (
    'Syntaxe: recap [fenetre] [ai] [en|fr|es]   (l\'ordre est libre)',
    'Fenetre: <N>m (minutes) ou <N>h (heures), ex. 30m, 2h. Defaut: la fenetre du canal.',
    'Options: ai = resume par l\'IA au lieu des statistiques | en|fr|es ou lang=fr = langue du resume.',
    'Exemples: recap | recap 2h | recap 2h ai | recap ai fr | recap 45m ai lang=en',
);
our @RECAP_KEYWORDS = qw(ai);

# mb624-B1: lecture STRICTE des arguments de recap. Meme maladie que celle
# corrigee dans 'ai summary' : ici, tout jeton non reconnu etait IGNORE EN
# SILENCE — « recap 2h ia » (faute de frappe sur 'ai') rendait les
# statistiques au lieu du resume, sans un mot, et « recap 30min » retombait
# sur la fenetre par defaut sans le dire. Un utilisateur ne peut pas deviner
# qu'il s'est trompe si le bot repond quelque chose de plausible.
# mb670-B: implementation moved to Mediabot::SocialHistory (_recap_parse).
# mb610-B1: increment du registre de progression persistant des
# achievements, avec repli silencieux si le systeme n'est pas la (rend
# undef, l'appelant garde alors sa valeur historique).
# mb670-B: implementation moved to Mediabot::SocialHistory (_ach_progress).
# mb670-B: implementation moved to Mediabot::SocialHistory (mbRecap_ctx).
# mb677: factoids implementation moved to Mediabot::CommunityState.

# ===========================================================================
# mbOnThisDay_ctx --- !onthisday  (alias !otd)
# mb489: "on this day" — resurface what happened on this channel on the same
# calendar day (month+day) in previous years/months. A nostalgia/engagement
# feature for long-lived channels, built entirely on CHANNEL_LOG (uses the
# composite (id_channel, ts) index). Read-only, channel-gated, throttled.
#
# Output (private NOTICE, no channel flood):
#   - which past date(s) had activity, how many messages, top talker;
#   - one representative message from that day (a longer line, to avoid "lol").
# ===========================================================================
# mb670-B: implementation moved to Mediabot::SocialHistory (mbOnThisDay_ctx).
# ---------------------------------------------------------------------------
# _onthisday_lines($id_channel, $channel_label) -> @lines
# mb496: the pure computation behind !onthisday, factored out so both the
# command and the daily digest tick share ONE implementation. Read-only.
# Returns an empty list when there is no past activity on this calendar day.
# ---------------------------------------------------------------------------
# mb670-B: implementation moved to Mediabot::SocialHistory (_onthisday_lines).
# ===========================================================================
# mbMemory_ctx --- !memory
# mb664: take the user somewhere in the channel's history rather than looking
# at one fixed calendar date. The expensive/history work runs through
# CommandAsync at dispatch level; this command body stays read-only and reuses
# the existing +OnThisDay opt-out contract.
# ===========================================================================

# ===========================================================================
# _memory_lines($self, $id_channel, $channel_label, %opts) -> @lines
# mb664 step 1: bounded random channel-memory selector.
#
# This deliberately reuses channel_log_gather() as the live/archive source of
# truth. Selection is an indexed timestamp seek; all follow-up work is limited
# to one concrete day. No ORDER BY RAND(), no schema change, read-only only.
# ===========================================================================


# ===========================================================================
# mbMilestone_ctx --- !milestone
# mb502: channel milestones — total public messages logged, the next round
# milestone, progress toward it, and an ETA based on the recent daily rate.
# A celebratory, engagement-oriented read of how far the channel has come.
# Read-only against CHANNEL_LOG (uses the composite (id_channel, ts) index).
# ===========================================================================
# mb670-B: implementation moved to Mediabot::SocialHistory (mbMilestone_ctx).
# next round milestone above $n (adaptive step)
# mb670-B: implementation moved to Mediabot::SocialHistory (_milestone_next).
# last round milestone already reached at or below $n (same adaptive steps).
# Returns 0 when the channel hasn't reached its first step yet.
# mb670-B: implementation moved to Mediabot::SocialHistory (_milestone_last).
# 1234567 -> "1,234,567"
# mb670-B: implementation moved to Mediabot::SocialHistory (_group_int).
# a day count -> friendly "3 years", "5 months", "12 days"
# mb670-B: implementation moved to Mediabot::SocialHistory (_humanize_days).
1;
