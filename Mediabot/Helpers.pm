package Mediabot::Helpers;

# =============================================================================
# Mediabot::Helpers — Shared utility functions
#
# This module exports all helper functions that are called as plain functions
# (not OO methods) from command modules (ChannelCommands, LoginCommands, etc.)
#
# Used by:
#   use Mediabot::Helpers;
# in every command module that needs these helpers.
# =============================================================================

use strict;
use warnings;

use utf8;   # mb621-B1: les litteraux de ce fichier sont des CARACTERES.
            # Sans cela ils sont des OCTETS, et interpoler une variable
            # venue d'IRC (mediabot.pl decode les messages entrants) fait
            # basculer toute la chaine : les octets sont relus en latin-1
            # puis re-encodes a l'envoi -> mojibake (« humeur Ã©lectrique »).

use Exporter 'import';
use URI::Escape qw(uri_escape);
use JSON::MaybeXS;
use HTTP::Tiny;
use Try::Tiny;
use Socket;
use POSIX qw(strftime WNOHANG);
use Digest::SHA qw(sha1 sha1_hex);
use List::Util qw(min);
use Scalar::Util qw(refaddr);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Fcntl qw(F_GETFL F_SETFL O_NONBLOCK);
use IO::Async::Timer::Countdown;
use IO::Async::Stream;
use Encode qw(encode);
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Mediabot::AsyncWorker;
use Mediabot::Users::SeenWriter ();
use Mediabot::ChannelLog::Writer ();
use Mediabot::IRC::CaseMapping qw(fold_irc);
use Mediabot::Version::Local ();
use Mediabot::DynamicTemplate qw(render_template);

our @EXPORT = qw(
    botNotice
    botPrivmsg
    botAction
    clear_user_cache
    noticeConsoleChan
    logBot
    checkUserLevel
    checkUserChannelLevel
    getIdUser
    getIdUserChannelLevel
    getUserChannelLevelByName
    getUserhandle
    getMessageHostmask
    get_user_from_message
    joinChannel
    partChannel
    setChannelAntiFlood
    userAdd
    userCount
    getDetailedVersion
    getLocalVersion
    getVersion
    getVersion_async
    getProcessStartTimestamp
    isIrcChannelTarget
    queueBotNotices
    make_password_hash
    checkAntiFlood
    checkNickFlood
    checkChanFlood
    checkCmdCooldown
    getIdChannelSet
    getIdChansetList
    evalAction
    mbWhereis_ctx
    displayBirthDate_ctx
    mbColors_ctx
    mbDbCheckNickHostname_ctx
    sethChannelsNicksOnChan
    gethChannelNicks
    updateUserSeen
    userAuthNick_ctx
    getWhoisVar
    gethChannelsNicksEndOnChan
    _bool_str
    mbDbCheckHostnameNick_ctx
    whoTalk_ctx
    make_colors_pretty
    displayDate_ctx
    mp3_ctx
    isIgnored
    sethChannelsNicksEndOnChan
    displayLeetString_ctx
    gethChannelsNicksOnChan
    mbEcho
    getRandomNick
    resolve_ctx
    _tz_exists
    userVerifyNick_ctx
    sethChannelNicks
    getLevel
    get_user_from_whois
    getNickInfoWhois
    channelNicksRemove
    whereis
    whereis_async
    getConsoleChan
    channel_id_cached
    truncate_utf8
    leet
    logBotAction
    versionCheck
);

# A nested command may change the account catalogue while an outer event
# is suspended. Keep the revision outside the dynamically scoped event.
sub invalidate_hostmask_miss {
    my ($self) = @_;
    ++$self->{_hostmask_revision};
}

sub clear_user_cache {
    my ($self, $fullmask) = @_;
    invalidate_hostmask_miss($self);
    if (defined $fullmask) {
        delete $self->{_user_cache}{$fullmask};
        delete $self->{_user_cache_ts}{$fullmask};
    } else {
        $self->{_user_cache}    = {};
        $self->{_user_cache_ts} = {};
    }
}

# One synchronous call owns this sample. Default to failure on early
# return or exception. Never capture the message, account or DBI statement.
{
    package Mediabot::Helpers::AccountSample;
    sub DESTROY {
        my ($sample) = @_;
        local ($@, $!, $?);
        eval {
            my $metrics = $sample->{metrics};
            my $elapsed;
            $elapsed = Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC())
                - $sample->{start} if defined $sample->{start};
            $metrics->inc('mediabot_account_lookups_total',{result=>$sample->{result}});
            $metrics->add('mediabot_account_candidates_total',$sample->{rows}) if $sample->{rows};
            $metrics->observe('mediabot_account_lookup_duration_seconds',$elapsed)
                if defined $elapsed && $elapsed >= 0;
        };
    }
}

sub get_user_from_message {
    my ($self, $message, $guest) = @_;
    # Only a complete, successful scan proves absence for Achievements.
    $guest = undef unless ref($guest) eq 'SCALAR';
    $$guest = 0 if $guest;

    return unless $message;

    my $sample;
    if (my $metrics = $self->{metrics}) {
        local $@;
        $sample = bless {metrics=>$metrics, result=>'error', rows=>0},
            'Mediabot::Helpers::AccountSample' if eval { $metrics->enabled };
    }
    my $fullmask = $message->prefix // '';
    my ($nick)   = $fullmask =~ /^([^!]+)/;
    $nick ||= '';

    my ($host) = $fullmask =~ /@(.+)$/;
    $host = lc($host // '');

    $self->{logger}->log(3, "🔍 get_user_from_message() called with hostmask: '$fullmask'");

    # ── Hostmask cache — avoid GROUP_CONCAT query on every PRIVMSG ──────
    my $cache_key = $fullmask;
    my $now       = time;
    my $TTL       = 5;    # seconds

    if (   defined $self->{_user_cache}{$cache_key}
        && ($now - ($self->{_user_cache_ts}{$cache_key} // 0)) < $TTL)
    {
        $self->{logger}->log(3, "🔍 get_user_from_message() cache hit for '$fullmask'");
        $sample->{result} = 'positive_cache' if $sample;
        return $self->{_user_cache}{$cache_key};
    }
    # ─────────────────────────────────────────────────────────────────────

    my $event = $self->{_hostmask_event};
    my $revision = $self->{_hostmask_revision} // 0;
    my $scoped = $event && ref($message) && ref($event->{message})
        && refaddr($message) == refaddr($event->{message}) && length($fullmask);
    if ($scoped && (my $miss = $event->{miss})) {
        if ($miss->{mask} eq $fullmask && $miss->{revision} == $revision
            && ref($self->{dbh}) && refaddr($self->{dbh}) == refaddr($miss->{dbh})
            && $self->{dbh}{AutoCommit}) {
            $sample->{result} = 'event_guest' if $sample;
            $$guest = 1 if $guest;
            return;
        }
        delete $event->{miss};
    }

    if ($sample) {
        local $@;
        $sample->{start} = eval { clock_gettime(CLOCK_MONOTONIC) };
    }
    require Mediabot::Auth;
    require Mediabot::User;

    my $dbh = current_dbh($self) or return;
    # A lock timeout establishes neither identity nor absence. Only suppress
    # another attempt for this exact dispatch and checked connection.
    if ($scoped && (my $timeout = $event->{lookup_timeout})) {
        if ($timeout->{mask} eq $fullmask && $timeout->{revision} == $revision
            && refaddr($dbh) == refaddr($timeout->{dbh}) && $dbh->{AutoCommit}) {
            delete $sample->{start} if $sample; # error outcome, no second SQL sample
            return;
        }
        delete $event->{lookup_timeout};
    }
    $self->{auth} ||= Mediabot::Auth->new(
        dbh     => $dbh,
        logger  => $self->{logger},
        bot     => $self,            # mb372-B1: allow logout to invalidate bot caches
        metrics => $self->{metrics}, # mb362-B1: preserve Auth gauge on lazy init
    );

    require Mediabot::User::Lookup;
    my $lookup = Mediabot::User::Lookup::open_candidates($dbh);
    my $sth = $lookup->{statement};
    unless ($lookup->{ok}) {
        # Only legacy adapters without errstr need the global diagnostic.
        my $failed = $sth || $dbh;
        my $error = $failed->can('errstr') ? $failed->errstr : $DBI::errstr;
        $error = $sth ? 'execute failed' : 'prepare failed'
            unless defined($error) && length($error);
        if ($scoped && $dbh->{AutoCommit} && _sql_lock_timed_out($dbh, $sth)) {
            $event->{lookup_timeout} = {mask=>$fullmask, revision=>$revision, dbh=>$dbh};
        }
        $self->{logger}->log(1, " get_user_from_message() SQL Error: $error");
        return;
    }

    require Mediabot::User::Candidate;
    my $input = Mediabot::Auth::_hostmask_input($fullmask);
    my ($best_row, $best_reason, $best_score) =
        Mediabot::User::Candidate::select_best(
            $sth, $fullmask, $host,
            sub { ++$sample->{rows} if $sample; $self->{auth}->hostmask_matches(@_, $input) },
        );

    # finish can clear a fetch error. Never reuse an incomplete scan.
    my $checked = ($scoped || $guest) && $sth->can('err');
    my $fetch_code = $checked ? $sth->err : undef;
    my $fetch_error = defined $fetch_code;
    if ($fetch_error && $scoped && $dbh->{AutoCommit}
        && $fetch_code =~ /\A[0-9]+\z/ && _sql_lock_code($dbh, $fetch_code)) {
        $event->{lookup_timeout} = {mask=>$fullmask, revision=>$revision, dbh=>$dbh};
    }
    # Unscoped legacy callers keep their original result and finish policy.
    if (!$checked && $sample && $sth->can('err')) {
        local $@;
        $fetch_error = eval { defined($sth->err) } || $@;
    }
    my $finished = $sth->finish;

    my $incomplete = $fetch_error || !$finished || ($checked && defined($sth->err));
    if ($checked && $incomplete) {
        $self->{logger}->log(1, 'Incomplete hostmask lookup');
        return;
    }

    unless ($best_row) {
        $sample->{result} = 'guest' if $sample && !$incomplete;
        $$guest = 1 if $guest && $checked && length($fullmask);
        if ($scoped && $checked && $dbh->{AutoCommit}) {
            $event->{miss} = {mask=>$fullmask, revision=>$revision, dbh=>$dbh};
        }
        $self->{logger}->log(3, "🚫 No user matched hostmask '$fullmask'");
        return;
    }

    my $user = Mediabot::User->new({
        %$best_row,
        dbh => $dbh,
    });
    $user->load_level($dbh);

    # Diagnostics share a timeout only within this resolution. The actual
    # autologin and session checks never consult this flag.
    my $diagnostics = {};
    $self->_dbg_auth_snapshot('pre-auto', $user, $nick, $fullmask, $diagnostics);

    if ($user->can('maybe_autologin')) {
        $user->maybe_autologin($self, $nick, $fullmask);
    }

    $self->_dbg_auth_snapshot('post-auto', $user, $nick, $fullmask, $diagnostics);

    $self->_ensure_logged_in_state($user, $nick, $fullmask);

    $self->_dbg_auth_snapshot('post-ensure', $user, $nick, $fullmask, $diagnostics);

    # Store in cache
    $self->{_user_cache}{$cache_key}    = $user;
    $self->{_user_cache_ts}{$cache_key} = $now;

    $self->{logger}->log(
        3,
        "🎯 Matched user id="
          . ($user->can('id') ? $user->id : $user->{id_user})
          . ", nickname='"
          . $user->nickname
          . "', level='"
          . ($user->level_description // 'undef')
          . "', reason='"
          . $best_reason
          . "', score='"
          . $best_score
          . "'"
    );

    $self->_dbg_auth_snapshot('return', $user, $nick, $fullmask, $diagnostics);

    $sample->{result} = 'matched' if $sample && !$incomplete;
    return $user;
}


# Log info with timestamp
sub getUserhandle {
    my ($self, $id_user) = @_;

    # unvalid user => undef
    return unless defined $id_user && $id_user =~ /^\d+$/ && $id_user > 0;

    my $logger = $self->{logger};

    # 1) If user already loaded in memory
    if (my $users = $self->{users}) {

        # a) hash indexed by id_user
        if (exists $users->{$id_user}) {
            my $user = $users->{$id_user};
            my $handle = eval { $user->handle } // eval { $user->nickname };
            return $handle if defined $handle && $handle ne '';
        }

        # b) Old-style : browse all users
        foreach my $k (keys %$users) {
            my $user = $users->{$k} or next;
            my $uid  = eval { $user->id } // $user->{id_user};
            next unless defined $uid && $uid =~ /^\d+$/;
            next unless $uid == $id_user;

            my $handle = eval { $user->handle } // eval { $user->nickname };
            return $handle if defined $handle && $handle ne '';
        }
    }

    # 2) Fallback DB direct
    my $dbh = current_dbh($self);
    return unless $dbh;

    my $row = eval {
        $dbh->selectrow_hashref(
            "SELECT nickname FROM USER WHERE id_user = ?",
            undef, $id_user
        );
    };
    if ($@) {
        $logger->log(1, "SQL Error in getUserhandle(): $@") if $logger;
        return;
    }
    return unless $row;

    my $nickname = $row->{nickname} // '';
    return $nickname ne '' ? $nickname : undef;
}

# Get user ID from nickname (userhandle)
sub getIdUser {
    my ($self, $sUserhandle, $complete) = @_;
    $$complete = 0 if ref($complete) eq 'SCALAR';
    return undef unless defined($sUserhandle) && $sUserhandle ne '';

    my $dbh = current_dbh($self) or return undef;
    my ($sth, $id_user);
    my $stage = 'prepare';
    my $ok = eval {
        $sth = $dbh->prepare('SELECT id_user FROM USER WHERE nickname = ?')
            or die "prepare failed\n";
        $stage = 'execute';
        $sth->execute($sUserhandle) or die "execute failed\n";
        $stage = 'fetch';
        my $row = $sth->fetchrow_hashref;
        die "fetch failed\n" if $sth->err;
        if (defined $row) {
            $id_user = $row->{id_user};
            die "invalid user id\n" unless defined($id_user) && $id_user =~ /\A[1-9][0-9]*\z/;
        }
        1;
    };
    my $finished = $sth && eval { $sth->finish };
    unless ($ok && $finished) {
        $stage = 'finish' if $ok;
        $self->{logger}->log(1, "getIdUser() SQL $stage error") if $self->{logger};
        return undef;
    }
    $$complete = 1 if ref($complete) eq 'SCALAR';
    return $id_user;
}


# Get channel object by name
sub noticeConsoleChan {
    my ($self, $sMsg) = @_;

    $self->{logger}->log(4, "noticeConsoleChan() called with message: $sMsg");

    my ($id_channel, $name, $chanmode, $key) = getConsoleChan($self);

    $self->{logger}->log(4, "getConsoleChan() returned: id_channel=" . ($id_channel // 'undef') . ", name=" . 
        (defined $name ? $name : 'undef') . ", mode=" . 
        (defined $chanmode ? $chanmode : 'undef') . ", key=" . 
        (defined $key ? $key : 'undef'));

    if (defined $name && $name ne '') {
        $self->{logger}->log(4, "Sending notice to console channel: $name");
        botNotice($self, $name, $sMsg);
    } else {
        $self->{logger}->log(1, "No console channel defined! Run ./configure to set up the bot.");
    }
}


# Log a bot command to the ACTIONS_LOG table, optionally linked to a user and/or channel
sub logBot {
    my ($self, $message, $channel, $action, @args) = @_;

    my $dbh = current_dbh($self) or return;

    # Try to retrieve the User object from the message
    my $user = $self->get_user_from_message($message);

    my $user_id   = $user ? $user->id       : undef;
    my $user_name = $user ? $user->nickname : 'Unknown user';
    my $hostmask  = $message->prefix        // 'unknown';

    # Retrieve the channel ID from the channel object if available
    my $channel_id;
    if (defined $channel && exists $self->{channels}{lc $channel}) {
        $channel_id = $self->{channels}{lc $channel}->get_id;
    }

    # Normalize the argument string (handle undefined values)
    my $args_string = @args ? join(' ', map { defined($_) ? $_ : '' } @args) : '';

    # Prepare the SQL query
    my $sql = "INSERT INTO ACTIONS_LOG (ts, id_user, id_channel, hostmask, action, args) VALUES (?, ?, ?, ?, ?, ?)";
    my $sth = $dbh->prepare($sql) or do {
        $self->{logger}->log(0, "logBot() SQL prepare failed: $DBI::errstr");
        return;
    };

    # Generate current timestamp in SQL format
    my $timestamp = strftime('%Y-%m-%d %H:%M:%S', localtime(time));

    # Execute the insert with bound parameters
    unless ($sth->execute($timestamp, $user_id, $channel_id, $hostmask, $action, $args_string)) {
        $self->{logger}->log(0, "logBot() SQL error: $DBI::errstr  Query: $sql");
        $sth->finish;
        return;
    }

    # Format and display a console log message
    my $log_msg = "($user_name : $hostmask) command $action";
    $log_msg .= " $args_string" if $args_string ne '';
    $log_msg .= " on $channel"  if defined $channel;

    $self->noticeConsoleChan($log_msg);
    $self->{logger}->log(4, "logBot() $log_msg");

    $sth->finish;
}



# Log bot action into the CHANNEL_LOG table
# Handles JOIN, PART, PUBLIC, ACTION, NOTICE, KICK, QUIT, etc.
# ---------------------------------------------------------------------------
# _redact_irc_service_secret_for_log
# mb133-B7: keep outbound private-message logs safe across PRIVMSG/ACTION/NOTICE.
# The original message must remain unchanged for the IRC wire; only log copies
# are redacted.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# _is_irc_channel_target
# mb135-B9: IRC channels are not only "#channel". RFC-style channel prefixes
# include #, &, ! and +. Keep outbound helper classification consistent.
# ---------------------------------------------------------------------------
sub _is_irc_channel_target {
    require Mediabot::IRC::Target;
    return Mediabot::IRC::Target::is_channel(@_);
}

# MB391: public wrapper used by Context and command modules. Keep the RFC-style
# channel-prefix contract in one place for release-critical reply routing.
sub isIrcChannelTarget {
    return _is_irc_channel_target(@_);
}

# Return the process start timestamp used by every user-facing uptime command.
# The IRC connection timestamp is only a compatibility fallback: reconnecting
# must not reset the advertised bot/process uptime.
sub getProcessStartTimestamp {
    my ($self, $now) = @_;

    $now = time()
        unless defined($now) && !ref($now) && $now =~ /\A\d+(?:\.\d+)?\z/;

    my @candidates = (
        # mb384-B1: NE PAS autovivifier $self->{metrics} en {} non blessé si undef.
        # L'accès hash ->{started} sur un undef crée {} (truthy), ce qui faisait
        # ensuite passer tous les gardes "if $self->{metrics}" et planter les
        # appels $self->{metrics}->inc(...) ("method inc on unblessed reference").
        eval { $self->{metrics} ? $self->{metrics}->{started} : undef },
        eval { $self->{_start_time} },
        eval { $self->{iConnectionTimestamp} },
    );

    for my $candidate (@candidates) {
        next unless defined($candidate) && !ref($candidate);
        next unless $candidate =~ /\A\d+(?:\.\d+)?\z/;
        next if $candidate <= 0 || $candidate > $now + 1;
        return 0 + $candidate;
    }

    return 0 + $now;
}

# Queue NOTICE lines through the IO::Async loop so help/command listings cannot
# generate a release-blocking burst. Multiple callers share the same pending
# queue: a second help request is scheduled after already queued lines.
sub queueBotNotices {
    require Mediabot::IRC::PacedOutput;
    return Mediabot::IRC::PacedOutput::queue_notices(@_);
}


# ---------------------------------------------------------------------------
# _sanitize_irc_text
# mb386-B1: normalise outbound IRC text before any log, database history,
# badword check or wire split. CR/LF could previously forge extra log lines
# because botPrivmsg() and botAction() only flattened them immediately before
# sending. NUL was not removed at all. Keep the visible payload and every
# recorded copy identical by replacing all forbidden line controls up front.
# ---------------------------------------------------------------------------
sub _sanitize_irc_text {
    require Mediabot::IRC::TextBudget;
    return Mediabot::IRC::TextBudget::_sanitize_irc_text(@_);
}


sub _redact_irc_service_secret_for_log {
    require Mediabot::IRC::Text;
    return Mediabot::IRC::Text::redact_service_secret(@_);
}


# mb325-B1: découpage de message sûr en octets pour PRIVMSG/NOTICE.
#
# botPrivmsg() et botNotice() découpaient tous deux à 400 *caractères* puis
# encodaient chaque chunk en UTF-8 juste avant l'envoi. Le commentaire affirmait
# que découper avant l'encodage évitait de couper un caractère multi-octets en
# deux — vrai, mais 400 caractères ≠ 400 octets : du texte accentué (é/è/à =
# 2 octets) ou des emojis (4 octets) produisaient un chunk de 500 à 1600 octets,
# dépassant la limite IRC d'environ 512 octets. Le serveur tronquait alors la
# ligne — et coupait, lui, en plein milieu d'une séquence UTF-8, exactement le
# défaut qu'on prétendait éviter. La logique était de plus dupliquée dans les
# deux chemins jumeaux (classe de bug récurrente « fix d'un côté, oublié de
# l'autre »).
#
# Ce helper partagé découpe sur des frontières de caractères (donc jamais au
# milieu d'un multi-octets) tout en garantissant que chaque chunk, une fois
# transmis, tient dans le budget d'octets. Il respecte le flag utf8 du scalaire :
#   - chaîne de caractères (is_utf8 vrai)  -> coût = longueur UTF-8 du codepoint
#   - chaîne d'octets déjà encodée (faux)  -> coût = 1 octet par élément
# ce qui correspond exactement à ce que font do_PRIVMSG/do_NOTICE en aval
# (encode("UTF-8", ...) seulement si utf8::is_utf8). Pour de l'ASCII, le résultat
# est identique octet pour octet à l'ancien découpage (équivalence vérifiée).
sub _split_text_for_irc {
    require Mediabot::IRC::TextBudget;
    return Mediabot::IRC::TextBudget::_split_text_for_irc(@_);
}

# Compatibility entry points; implementations belong to ChannelLog::Reader.
sub channel_log_archive_table {
    require Mediabot::ChannelLog::Reader;
    return Mediabot::ChannelLog::Reader::channel_log_archive_table(@_);
}

sub channel_log_sources {
    require Mediabot::ChannelLog::Reader;
    return Mediabot::ChannelLog::Reader::channel_log_sources(@_);
}

sub channel_log_gather {
    require Mediabot::ChannelLog::Reader;
    return Mediabot::ChannelLog::Reader::channel_log_gather(@_);
}

# mb568-B1: l'anti-flood JETAIT les messages du bot lui-meme — un
# leaderboard de 6 lignes sur un canal +AntiFlood perdait sa fin en
# silence. Les messages regules sont desormais DIFFERES : file bornee par
# canal, drainee un message toutes les 2 s par un timer countdown. Chaque
# envoi differe repasse par le chemin complet (NoColors, badword, log) au
# moment reel de l'emission ; s'il est re-bloque, il reprend sa place en
# TETE de file (l'ordre d'affichage est preserve). File pleine -> le
# nouveau message est abandonne avec un log niveau 3 (comportement
# historique, mais trace).
sub _defer_flooded_send {
    require Mediabot::IRC::DeferredOutput;
    return Mediabot::IRC::DeferredOutput::_defer_flooded_send(@_);
}

sub _arm_flood_drain {
    require Mediabot::IRC::DeferredOutput;
    return Mediabot::IRC::DeferredOutput::_arm_flood_drain(@_);
}

sub _drain_flood_queue {
    require Mediabot::IRC::DeferredOutput;
    return Mediabot::IRC::DeferredOutput::_drain_flood_queue(@_);
}

sub botPrivmsg {
    require Mediabot::IRC::Sender;
    return Mediabot::IRC::Sender::botPrivmsg(@_);
}



# Send a private message to a target (action)
sub botAction {
    require Mediabot::IRC::Sender;
    return Mediabot::IRC::Sender::botAction(@_);
}


# Send a notice to a target (user or channel)
sub botNotice {
    require Mediabot::IRC::Sender;
    return Mediabot::IRC::Sender::botNotice(@_);
}

# Join a channel with an optional key
sub joinChannel {
	my ($self,$channel,$key) = @_;
	if (defined($key) && ($key ne "")) {
		$self->{logger}->log(1,"Trying to join $channel with key [redacted]");
		$self->{irc}->send_message("JOIN", undef, ($channel,$key));
	}
	else {
		$self->{logger}->log(1,"Trying to join $channel");
		$self->{irc}->send_message("JOIN", undef, $channel);
	}
}

# Join channels with auto_join enabled, except console
sub checkUserLevel {
    my ($self, $iUserLevel, $sLevelRequired) = @_;

    return 0 unless defined($iUserLevel);
    return 0 unless defined($sLevelRequired) && $sLevelRequired ne '';

    # mb111-IMP4: cache la table USER_LEVEL (statique — change jamais en runtime)
    unless ($self->{_user_level_cache}) {
        my $dbh = current_dbh($self) or return 0;
        my ($sth, %levels);
        my $ok = eval {
            $sth = $dbh->prepare("SELECT description, level FROM USER_LEVEL") or die "prepare failed\n";
            $sth->execute or die "execute failed\n";
            while (my $r = $sth->fetchrow_hashref) {
                $levels{lc($r->{description})} = $r->{level};
            }
            die "fetch failed\n" if $sth->can('err') && $sth->err;
            1;
        };
        eval { $sth->finish } if $sth;
        return 0 unless $ok && keys %levels;
        $self->{_user_level_cache} = \%levels;
    }

    my $required_level = $self->{_user_level_cache}{lc($sLevelRequired)};
    return 0 unless defined $required_level;

    $self->{logger}->log(4, "checkUserLevel() $iUserLevel vs $sLevelRequired ($required_level)")
        if $self->{logger};

    return ($iUserLevel <= $required_level) ? 1 : 0;
}


# Count the number of users in the database
# Count the number of users in the database
sub userCount {
    my ($self) = @_;

    # Registration needs a confirmed count. An unavailable count is not zero.
    my $dbh = current_dbh($self) or return undef;
    my ($sth, $count);
    my $ok = eval {
        $sth = $dbh->prepare("SELECT count(*) as nbUser FROM USER") or die "prepare failed\n";
        $sth->execute or die "execute failed\n";
        my $row = $sth->fetchrow_hashref or die "missing count\n";
        die "fetch failed\n" if $sth->can('err') && $sth->err;
        $count = $row->{nbUser};
        die "invalid count\n" unless defined($count) && $count =~ /\A[0-9]+\z/;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, "userCount() database read failed") if $self->{logger};
        return undef;
    }
    return $count;
}


sub getMessageHostmask {
	my ($self,$message) = @_;
	my $sHostmask = $message->prefix;
	$sHostmask =~ s/.*!//;
	if (substr($sHostmask,0,1) eq '~') {
		$sHostmask =~ s/.//;
	}
	return ("*" . $sHostmask);
}

# The Owner role exists even on an empty installation. Serializing on that
# row avoids relying on gap locks or on the initial, advisory userCount().
sub _first_owner_available {
    my ($dbh) = @_;
    my $sqlite = $dbh->{Driver}{Name} eq 'SQLite';
    my $lock = $sqlite ? '' : ' FOR UPDATE';
    # Acquire SQLite's writer reservation before reading either table.
    if ($sqlite) {
        $dbh->do('UPDATE USER_LEVEL SET level=level WHERE 0') or die "writer unavailable\n";
    }
    my $read = sub {
        my ($sql) = @_;
        my ($sth, $row);
        my $ok = eval {
            $sth = $dbh->prepare($sql . $lock) or die "prepare failed\n";
            $sth->execute or die "execute failed\n";
            $row = $sth->fetchrow_arrayref;
            die "fetch failed\n" if $sth->err;
            1;
        };
        my $finished = $sth && eval { $sth->finish };
        die "registration lookup failed\n" unless $ok && $finished;
        return defined $row;
    };
    die "owner role unavailable\n" unless $read->(
        q{SELECT id_user_level FROM USER_LEVEL WHERE id_user_level=1 AND level=0 AND description='Owner'});
    return !$read->('SELECT id_user FROM USER LIMIT 1');
}

sub userAdd {
    my ($self, $hostmask, $nickname, $plain_password, $level_name, $username) = @_;
    return _create_account($self, $hostmask, $nickname, $plain_password, $level_name, $username);
}

sub register_first_owner {
    my ($self, $mask, $nickname, $password, $status) = @_;
    $$status = 'failed';
    return undef unless defined($mask) && length($mask) && defined($password) && length($password);
    return _create_account($self, $mask, $nickname, $password, 'Owner', undef, $status);
}

sub _create_account {
    my ($self, $hostmask, $nickname, $plain_password, $level_name, $username, $bootstrap) = @_;
    my $dbh    = current_dbh($self);
    my $logger = $self->{logger};

    return undef unless $dbh;

    my %LEVEL = ( owner => 1, master => 2, administrator => 3, user => 4 );
    my $level_id = $LEVEL{ lc($level_name // 'user') } // 4;

    # password: si undef => NULL (évite PASSWORD(NULL))
    my $hashed_pw  = defined $plain_password ? make_password_hash($plain_password) : undef;
    return undef if $bootstrap && !length($hashed_pw // '');
    my $pass_sql   = defined $hashed_pw ? '?' : 'NULL';

    my $sql = qq{
        INSERT INTO USER (creation_date, nickname, password, username, id_user_level, auth)
        VALUES (NOW(), ?, $pass_sql, ?, ?, 0)
    };

    my @bind = ($nickname);
    push @bind, $hashed_pw if defined $hashed_pw;
    push @bind, ($username, $level_id);

    # MB933: account + initial hostmask are one operation. DBI can return
    # failure without throwing; do not leave an orphan or report a false success.
    my ($id, $transaction_started, $committing);
    my $ok = eval {
        die "existing transaction\n" unless $dbh->{AutoCommit};
        invalidate_hostmask_miss($self);
        $dbh->begin_work or die "begin_work failed: " . ($dbh->errstr || 'unknown DBI error');
        $transaction_started = 1;
        if ($bootstrap && !_first_owner_available($dbh)) {
            $$bootstrap = 'occupied';
            die "registration closed\n";
        }

        my $sth = $dbh->prepare($sql)
            or die "USER prepare failed: " . ($dbh->errstr || 'unknown DBI error');
        my $written = $sth->execute(@bind);
        die "USER insert unconfirmed\n" unless defined($written) && "$written" eq '1' && !$sth->err;

        # Capture id ONCE immediately after INSERT USER, before any other write.
        $id = $dbh->last_insert_id(undef, undef, undef, undef);
        die "last_insert_id returned no valid user id\n"
            unless defined($id) && "$id" =~ /\A[1-9][0-9]*\z/;
        $sth->finish or die "USER finish failed\n";

        if (defined $hostmask && $hostmask ne '') {
            my $hm_sth = $dbh->prepare(
                "INSERT INTO USER_HOSTMASK (id_user, hostmask) VALUES (?, ?)"
            ) or die "USER_HOSTMASK prepare failed: " . ($dbh->errstr || 'unknown DBI error');
            $written = $hm_sth->execute($id, $hostmask);
            die "USER_HOSTMASK insert unconfirmed\n"
                unless defined($written) && "$written" eq '1' && !$hm_sth->err;
            $hm_sth->finish or die "USER_HOSTMASK finish failed\n";
        }

        $committing = 1;
        $dbh->commit or die "commit failed: " . ($dbh->errstr || 'unknown DBI error');
        $transaction_started = 0;
        1;
    };
    unless ($ok) {
        # A failed commit can restore DBI's AutoCommit flag before the
        # driver has discarded pending rows. Ownership decides cleanup.
        my $clean = !$transaction_started || eval { $dbh->rollback or die "rollback failed\n"; 1 };
        if ($bootstrap) {
            $$bootstrap = 'uncertain' if $committing || !$clean;
            return undef if $$bootstrap eq 'occupied';
        }
        my $reason = $committing || !$clean ? 'outcome unconfirmed' : 'transaction failed';
        $logger->log(1, "userAdd() $reason") if $logger;
        return undef;
    }

    $$bootstrap = 'created' if $bootstrap;
    $logger->log(1, "userAdd() created user '$nickname' (id_user=$id, level_id=$level_id)") if $logger;
    return $id;
}





sub partChannel {
    my ($self, $channel, $reason) = @_;

    $channel //= '';
    $reason  //= '';

    return unless $channel =~ /^#/;

    # Default reason if empty
    $reason = "Leaving" if $reason eq '';

    # Send PART
    eval {
        # Net::Async::IRC style
        $self->{irc}->send_message("PART", undef, ($channel, $reason));
        1;
    } or do {
        my $err = $@ || 'unknown error';
        $self->{logger}->log(1, "partChannel(): failed to PART $channel: $err");
        return;
    };

    $self->{logger}->log(4, "partChannel(): PART sent for $channel (reason='$reason')");
    return 1;
}

# Check if a user has a specific level on a channel
sub checkUserChannelLevel {
    my ($self, $message, $sChannel, $id_user, $level) = @_;

    return 0 unless defined($sChannel) && $sChannel ne '';
    return 0 unless defined($id_user)  && $id_user  ne '';
    return 0 unless defined($level);

    # mb328-B1: clé de cache normalisée en minuscules sur le nom de canal. Les
    # canaux IRC sont insensibles à la casse (et le SQL matche en collation _ci),
    # mais la clé brute "$id\x00$sChannel" différenciait #Foo et #foo. Les
    # invalidations par-utilisateur de channelAddUser/DelUser (match exact)
    # rataient alors l'entrée stockée sous une autre casse → niveau de privilège
    # périmé jusqu'à 60s (TTL). On canonicalise ici ET côté invalidation.
    my $cache_key = "$id_user\x00" . lc($sChannel);
    my $now       = time();
    my $ttl       = 60;
    my $cached_level;
    if (exists $self->{_uchan_level_cache}{$cache_key}) {
        my $entry = $self->{_uchan_level_cache}{$cache_key};
        if (($now - $entry->{ts}) < $ttl) {
            $cached_level = $entry->{val};
            return (defined $cached_level && $cached_level >= $level) ? 1 : 0;
        }
    }

    my $sQuery = "SELECT level FROM CHANNEL JOIN USER_CHANNEL ON USER_CHANNEL.id_channel = CHANNEL.id_channel WHERE CHANNEL.name = ? AND USER_CHANNEL.id_user = ?";
    my $dbh = current_dbh($self) or return 0;
    my $sth = $dbh->prepare($sQuery);

    unless ($sth) {
        $self->{logger}->log(1, "checkUserChannelLevel() SQL prepare error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        return 0;
    }

    unless ($sth->execute($sChannel, $id_user)) {
        $self->{logger}->log(1, "checkUserChannelLevel() SQL execute error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        $sth->finish;
        return 0;
    }

    my $ok = 0;
    if (my $ref = $sth->fetchrow_hashref()) {
        my $iLevel = $ref->{level};
        # Stocker dans le cache
        $self->{_uchan_level_cache}{$cache_key} = { ts => $now, val => $iLevel };
        $ok = 1 if defined($iLevel) && $iLevel >= $level;
    } else {
        $self->{_uchan_level_cache}{$cache_key} = { ts => $now, val => undef };
    }

    $sth->finish;
    return $ok;
}


# Join a channel (Administrator+ OR channel-level >= 450)
sub getIdUserChannelLevel {
    my ($self, $sUserHandle, $sChannel) = @_;

    return (undef, undef) unless defined($sUserHandle) && $sUserHandle ne '';
    return (undef, undef) unless defined($sChannel)    && $sChannel    ne '';

    my $sQuery = "SELECT USER.id_user, USER_CHANNEL.level FROM CHANNEL JOIN USER_CHANNEL ON USER_CHANNEL.id_channel = CHANNEL.id_channel JOIN USER ON USER.id_user = USER_CHANNEL.id_user WHERE USER.nickname = ? AND CHANNEL.name = ?";
    my $dbh = current_dbh($self) or return (undef, undef);
    my $sth = $dbh->prepare($sQuery);

    unless ($sth) {
        $self->{logger}->log(1, "getIdUserChannelLevel() SQL prepare error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        return (undef, undef);
    }

    unless ($sth->execute($sUserHandle, $sChannel)) {
        $self->{logger}->log(1, "getIdUserChannelLevel() SQL execute error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        $sth->finish;
        return (undef, undef);
    }

    my ($id_user, $level) = (undef, undef);
    if (my $ref = $sth->fetchrow_hashref()) {
        $id_user = $ref->{id_user};
        $level   = $ref->{level};
        $self->{logger}->log(4, "getIdUserChannelLevel() $id_user $level")
            if $self->{logger};
    }

    $sth->finish;
    return ($id_user, $level);
}


# Give operator (+o) to a nick on a channel.
# Requires: authenticated user AND (Administrator+ OR channel-level >= 100).
sub getUserChannelLevelByName {
    my ($self, $sChannel, $sHandle) = @_;

    return 0 unless defined($sChannel) && $sChannel ne '';
    return 0 unless defined($sHandle)  && $sHandle  ne '';

    my $sQuery = "SELECT USER_CHANNEL.level FROM USER JOIN USER_CHANNEL ON USER_CHANNEL.id_user = USER.id_user JOIN CHANNEL ON CHANNEL.id_channel = USER_CHANNEL.id_channel WHERE CHANNEL.name = ? AND USER.nickname = ?";
    my $dbh = current_dbh($self) or return 0;
    my $sth = $dbh->prepare($sQuery);

    unless ($sth) {
        $self->{logger}->log(1, "getUserChannelLevelByName() SQL prepare error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        return 0;
    }

    unless ($sth->execute($sChannel, $sHandle)) {
        $self->{logger}->log(1, "getUserChannelLevelByName() SQL execute error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        $sth->finish;
        return 0;
    }

    my $iChannelUserLevel = 0;
    if (my $ref = $sth->fetchrow_hashref()) {
        $iChannelUserLevel = $ref->{level} // 0;
    }

    $sth->finish;

    $self->{logger}->log(4, "getUserChannelLevelByName() iChannelUserLevel = $iChannelUserLevel")
        if $self->{logger};

    return $iChannelUserLevel;
}


sub setChannelAntiFlood {
	my ($self, $message, $sNick, $sChannel, @tArgs) = @_;

	my $channel_obj = $self->{channels}{lc $sChannel};

	unless (defined $channel_obj) {
		botNotice($self, $sNick, "Channel $sChannel is not registered to me");
		return;
	}

	my $id_channel = $channel_obj->get_id;

	my $sQuery = "SELECT duration, first, latest, nbmsg, nbmsg_max, notification, timetowait FROM CHANNEL_FLOOD WHERE id_channel = ?";
	my $dbh = current_dbh($self) or return;
	my $sth = $dbh->prepare($sQuery);

	unless ($sth && $sth->execute($id_channel)) {
		$self->{logger}->log(1, "SQL Error : $DBI::errstr | Query : $sQuery");
		$sth->finish if $sth;
		return;
	}

	if (my $ref = $sth->fetchrow_hashref()) {
		my $nbmsg_max = $ref->{'nbmsg_max'};
		my $duration  = $ref->{'duration'};
		my $timetowait = $ref->{'timetowait'};

		$self->{logger}->log(4, "setChannelAntiFlood() AntiFlood record exists (id_channel $id_channel) nbmsg_max : $nbmsg_max duration : $duration seconds timetowait : $timetowait seconds");
		botNotice($self, $sNick, "Chanset parameters already exist and will be used for $sChannel (nbmsg_max : $nbmsg_max duration : $duration seconds timetowait : $timetowait seconds)");

	} else {
		$sQuery = "INSERT INTO CHANNEL_FLOOD (id_channel) VALUES (?)";
		$sth->finish if $sth;  # B26h/fix2: close 1st sth before reuse
		$sth = $dbh->prepare($sQuery);

		unless ($sth && $sth->execute($id_channel)) {
			$self->{logger}->log(1, "SQL Error : $DBI::errstr | Query : $sQuery");
			$sth->finish if $sth;
			return;
		}

		my $id_channel_flood = $sth->{Database}->last_insert_id(undef, undef, undef, undef);
		$self->{logger}->log(4, "setChannelAntiFlood() AntiFlood record created, id_channel_flood : $id_channel_flood");

		$sQuery = "SELECT duration, first, latest, nbmsg, nbmsg_max, notification, timetowait FROM CHANNEL_FLOOD WHERE id_channel = ?";
		my $sth2 = $dbh->prepare($sQuery);

		unless ($sth2 && $sth2->execute($id_channel)) {
			$self->{logger}->log(1, "SQL Error : $DBI::errstr | Query : $sQuery");
		} elsif (my $ref = $sth2->fetchrow_hashref()) {
			my $nbmsg_max = $ref->{'nbmsg_max'};
			my $duration  = $ref->{'duration'};
			my $timetowait = $ref->{'timetowait'};

			botNotice($self, $sNick, "Chanset parameters for $sChannel (nbmsg_max : $nbmsg_max duration : $duration seconds timetowait : $timetowait seconds)");
		} else {
			botNotice($self, $sNick, "Something funky happened, could not find record id_channel_flood : $id_channel_flood in Table CHANNEL_FLOOD for channel $sChannel (id_channel : $id_channel)");
		}

		$sth2->finish if $sth2;
	}

	$sth->finish;
}

# Check the anti-flood status for a channel

# ---------------------------------------------------------------------------
# make_password_hash($plain)
# mb465-B1 (bcrypt lazy, plan §2.5 de la direction 3.3) : les NOUVEAUX hashes
# sont créés en bcrypt ($2b$, coût 12) quand Crypt::Bcrypt est disponible.
# Fallback : l'historique double-SHA1 MySQL ('*' + 40 hex) si le module manque,
# pour ne jamais bloquer la création de compte. L'algorithme se reconnaît au
# préfixe du hash — aucune colonne de version nécessaire (password VARCHAR(255)).
# NOTE : bcrypt est salé donc NON déterministe — ne jamais vérifier un mot de
# passe par égalité avec make_password_hash(); utiliser
# Mediabot::Auth::password_matches($clear, $stored).
my $HAVE_BCRYPT_H = eval { require Crypt::Bcrypt; 1 } ? 1 : 0;

sub _bcrypt_salt16 {
    my $salt = '';
    if (open(my $ur, '<:raw', '/dev/urandom')) {
        read($ur, $salt, 16);
        close $ur;
    }
    # Fallback (plateformes sans /dev/urandom) : moins fort mais fonctionnel.
    while (length($salt) < 16) { $salt .= chr(int(rand(256))); }
    return substr($salt, 0, 16);
}

sub make_password_hash {
    my ($plain) = @_;
    return undef unless defined $plain && length $plain;
    if ($HAVE_BCRYPT_H) {
        my $hash = eval { Crypt::Bcrypt::bcrypt($plain, '2b', 12, _bcrypt_salt16()) };
        return $hash if !$@ && defined $hash && $hash =~ /^\$2b\$/;
        # en cas d'échec inattendu, retomber sur le legacy plutôt que bloquer
    }
    return '*' . uc(sha1_hex(sha1($plain)));
}


# mb644-B1: frontière d'encodage IRC -> application. Net::Async::IRC livre
# le texte PRIVMSG sous forme d'OCTETS. Le reste de Mediabot (DBD::MariaDB,
# JSON, Hailo, litteraux sous use utf8, botPrivmsg) travaille en chaines Perl
# de CARACTERES. Decodage strict UNE fois : UTF-8 valide -> caracteres ;
# entree deja decodee -> inchangee ; octets invalides/legacy -> laisses tels
# quels pour ne jamais detruire une entree IRC non UTF-8. LEAVE_SRC garantit
# que le diagnostic/decodage ne consomme jamais la chaine source.
sub decode_irc_text {
    require Mediabot::IRC::Text;
    return Mediabot::IRC::Text::decode_irc_text(@_);
}

# mb411-R1: résolution CENTRALE de l'id d'un canal — cache interne d'abord
# (clé canonique lc, mb407), SELECT en repli. Remplace le motif
# « prepare('SELECT id_channel FROM CHANNEL WHERE name = ?') » recopié dans
# ~20 handlers (une requête SQL PAR COMMANDE). Renvoie l'id, ou undef si le
# canal est inconnu du cache ET de la base.
# mb429-R1: troncature UTF-8-safe partagée. Le helper accepte les deux
# représentations encore rencontrées dans le projet : chaines Perl Unicode
# (notamment les colonnes texte rendues par DBD::MariaDB actuel et les JSON)
# et octets UTF-8 provenant de chemins legacy. Le budget reste exprime en
# octets du fil IRC et aucune sequence multi-octets n'est coupee.
# Généralise le _quote_excerpt de mb428 (Quotes.pm délègue ici).
# mb435-B1/mb644: the representation-safe implementation now lives in
# IRC::TextBudget; retain this exported legacy entry point and suffix contract.
sub truncate_utf8 {
    require Mediabot::IRC::TextBudget;
    return Mediabot::IRC::TextBudget::truncate_utf8(@_);
}

# MB1654: the connection owner is authoritative even when it fails.
# An isolated worker can instead have a dedicated dbh and no owner.
sub current_dbh {
    my ($bot) = @_;
    my $db = $bot->{db};
    return $bot->{dbh} unless defined $db;

    local $@;
    my $dbh = eval { $db->ensure_connected };
    if ($@ && $bot->{logger}) {
        eval { $bot->{logger}->log(1, 'Database connection check failed') };
    }
    return $dbh;
}

sub channel_id_cached {
    my ($self, $channel) = @_;
    return undef unless defined $channel && $channel ne '';

    my $obj = $self->{channels}{lc $channel};
    return $obj->get_id if $obj;

    my $dbh = current_dbh($self);
    return undef unless $dbh;

    my $sth = eval {
        $dbh->prepare('SELECT id_channel FROM CHANNEL WHERE name = ?')
    };
    unless ($sth) {
        my $err = $@ || $DBI::errstr || 'unknown error';
        $err =~ s/\s+/ /g;
        $self->{logger}->log(1,
            "channel_id_cached() SQL prepare failed for $channel: $err")
            if $self->{logger};
        return undef;
    }

    my $ok = eval { $sth->execute($channel) };
    unless ($ok) {
        my $err = $@ || $DBI::errstr || 'unknown error';
        $err =~ s/\s+/ /g;
        eval { $sth->finish };
        $self->{logger}->log(1,
            "channel_id_cached() SQL execute failed for $channel: $err")
            if $self->{logger};
        return undef;
    }

    my $ref = eval { $sth->fetchrow_hashref };
    eval { $sth->finish };
    return $ref->{id_channel} if $ref;
    return undef;
}

sub getConsoleChan {
    my ($self) = @_;

    foreach my $chan (values %{ $self->{channels} }) {
        if (defined $chan->get_description && $chan->get_description eq 'console') {
            return (
                $chan->get_id,
                $chan->get_name,
                $chan->get_chanmode,
                $chan->get_key,
            );
        }
    }

    # If no console channel is found
    return undef;
}

# Send a notice to the console channel
sub logBotAction {
    my ($self, $message, $eventtype, $sNick, $sChannel, $sText) = @_;

    my $sUserhost = "";
    $sUserhost = $message->prefix if defined $message;

    if (defined $sChannel) {
        $self->{logger}->log(5, "logBotAction() eventtype = $eventtype chan = $sChannel nick = $sNick text = $sText");
    }
    else {
        $self->{logger}->log(5, "logBotAction() eventtype = $eventtype nick = $sNick text = $sText");
    }

    $self->{logger}->log(5, "logBotAction() prefix=" . ($message->prefix // "?") . " command=" . ($message->command // "?"))
        if defined($message) && defined($self->{logger}->{debug}) && $self->{logger}->{debug} >= 5;

    if ($self->{loop} && Scalar::Util::blessed($self->{db})
            && $self->{db}->can('connect_isolated_handle')) {
        return Mediabot::ChannelLog::Writer::enqueue(
            $self, $sChannel, $eventtype, $sNick, $sUserhost, $sText);
    }

    my $id_channel;

    if (defined $sChannel) {
        # mb416-B3: logBotAction is a hot path (public/action/join/part/etc.).
        # Resolve the channel id from the canonical in-memory cache instead of
        # issuing an extra SELECT before every CHANNEL_LOG INSERT.
        $id_channel = channel_id_cached($self, $sChannel);

        unless (defined $id_channel) {
            $self->{logger}->log(4, "logBotAction() channel not found: $sChannel")
                if $self->{logger};
            return;
        }
    }

    my $insert_query = <<'SQL';
INSERT INTO CHANNEL_LOG (id_channel, event_type, nick, userhost, publictext)
VALUES (?, ?, ?, ?, ?)
SQL

    my $dbh = current_dbh($self) or return;
    my $sth_insert = $dbh->prepare($insert_query);

    unless ($sth_insert) {
        $self->{logger}->log(1, "logBotAction() SQL insert prepare error: $DBI::errstr Query: $insert_query")
            if $self->{logger};
        return;
    }

    unless ($sth_insert->execute($id_channel, $eventtype, $sNick, $sUserhost, $sText)) {
        $self->{logger}->log(1, "logBotAction() SQL insert execute error: $DBI::errstr Query: $insert_query")
            if $self->{logger};
        $sth_insert->finish;
        return;
    }

    $sth_insert->finish;
    $self->{logger}->log(5, "logBotAction() inserted $eventtype event into CHANNEL_LOG")
        if $self->{logger};
}



# MB388: version identity must not depend on the process working directory.
# Resolve the repository root from this module once, while the source tree is
# still available, and keep a stable absolute path to VERSION.
my $HELPERS_SOURCE_FILE = abs_path(__FILE__) || File::Spec->rel2abs(__FILE__);
my $MEDIABOT_ROOT_DIR   = dirname(dirname($HELPERS_SOURCE_FILE));
my $LOCAL_VERSION_FILE  = File::Spec->catfile($MEDIABOT_ROOT_DIR, 'VERSION');

sub _usable_local_version {
    require Mediabot::Version::Format;
    return Mediabot::Version::Format::_usable_local_version(@_);
}

# Local owns the file/cache policy; the facade supplies its stable source path
# and resolves legacy overrides at call time rather than capturing them at load.
sub _cached_local_version {
    return Mediabot::Version::Local::cached($_[0], sub { _usable_local_version(@_) });
}

sub _read_local_version {
    return Mediabot::Version::Local::read($_[0], $LOCAL_VERSION_FILE,
        sub { _usable_local_version(@_) });
}

sub getLocalVersion {
    return Mediabot::Version::Local::getLocalVersion($_[0], $LOCAL_VERSION_FILE,
        normalize => sub { _usable_local_version(@_) },
        read => sub { _read_local_version(@_) });
}

sub _version_parts {
    require Mediabot::Version::Format;
    return Mediabot::Version::Format::_version_parts(@_);
}

sub _compare_digit_strings {
    require Mediabot::Version::Format;
    return Mediabot::Version::Format::_compare_digit_strings(@_);
}

# Return -1 when left is older, 0 when equal, 1 when left is newer, and undef
# when either version does not follow Mediabot's stable/devel format.
sub _compare_mediabot_versions {
    require Mediabot::Version::Format;
    return Mediabot::Version::Format::_compare_mediabot_versions(@_);
}

# Send a private message to a target
sub versionCheck {
    require Mediabot::Version::Command;
    return Mediabot::Version::Command::run($_[0], {
        normalize => sub { _usable_local_version(@_) },
        cached    => sub { _cached_local_version(@_) },
        local     => sub { getLocalVersion(@_) },
        compare   => sub { _compare_mediabot_versions(@_) },
        audit     => sub { logBot(@_) },
        remote    => sub { getVersion_async(@_) },
    });
}


# 🧙‍♂️ Handle private commands with centralized dispatching and full command set.

# ---------------------------------------------------------------------------
# checkNickFlood($self, $nick) — per-nick rate limit
# Max 5 commands per 5 seconds, independent of channel AntiFlood.
# Returns 1 if the nick is flooding (caller should silently drop), 0 if ok.
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# checkChanFlood($self, $channel) → 1 si le canal est en flood, 0 sinon  (AF4)
#
# Rate limiter GLOBAL par canal — compte toutes les commandes bot reçues
# sur ce canal, toutes sources confondues. Purement en mémoire, zéro DB.
#
# Paramètres (hardcodés, ajustables sans schéma) :
#   WINDOW    : 10s  — fenêtre glissante
#   MAX_CMDS  : 8    — commandes max toutes sources dans la fenêtre
#   SILENCE   : 30s  — durée du silencing du canal en cas de flood
#   NOTIFY    : 60s  — délai min entre deux notifications console
#
# Cas d'usage : #quebec — plusieurs nicks invoquent le bot en rafale,
# ce qui déclenche un burst de réponses. Ce guard bloque les ENTRÉES
# avant même que botPrivmsg soit appelé.
# ---------------------------------------------------------------------------
sub _af_conf_int {
    require Mediabot::IRC::CommandThrottle;
    return Mediabot::IRC::CommandThrottle::_af_conf_int(@_);
}

# ---------------------------------------------------------------------------
# checkCmdCooldown($self, $channel, $cmd, [$seconds]) → 0 OK, N secs restant (CC1)
#
# Per-command, per-channel cooldown for expensive commands (!ai, !trivia).
# Entirely in memory. Default cooldowns:
#   ai      → 10s per channel
#   trivia  → 5s per channel
#   poll    → 0s (no cooldown — managed by poll active flag)
#   awards  → 20s per channel (mb666 cross-feature aggregation)
#   yearbook → 60s per channel (mb667 annual archive-aware aggregation)
#
# Operators (.chanset) can override via _cmd_cooldown config (CC2).
# ---------------------------------------------------------------------------
sub checkCmdCooldown {
    require Mediabot::IRC::CommandThrottle;
    return Mediabot::IRC::CommandThrottle::checkCmdCooldown(@_);
}


sub checkChanFlood {
    require Mediabot::IRC::CommandThrottle;
    return Mediabot::IRC::CommandThrottle::checkChanFlood(@_);
}


sub checkNickFlood {
    require Mediabot::IRC::CommandThrottle;
    return Mediabot::IRC::CommandThrottle::checkNickFlood(@_);
}

sub checkAntiFlood {
    my ($self, $channel, $cost) = @_;
    require Mediabot::IRC::OutputPolicy;
    return Mediabot::IRC::OutputPolicy::checkAntiFlood($self, $channel, $cost, {
        clock      => sub { time() },
        config_int => sub { _af_conf_int(@_) },
        current_dbh => sub { current_dbh(@_) },
        reply      => sub { botPrivmsg(@_) },
        console    => sub { noticeConsoleChan(@_) },
    });
}

# Set or display anti-flood parameters for a given channel (Context version)
sub leet {
    my ($maybe_self, @rest) = @_;

    # If called as leet($self, "text"), $maybe_self is the bot object.
    # Build the input string from everything after the first arg.
    my $input;
    if (@rest) {
        $input = join(' ', @rest);
    } else {
        $input = $maybe_self // '';
    }

    Encode::_utf8_on($input);

    my @english = (
        "ph", "i", "I", "l", "a", "e", "s", "S",
        "A", "o", "O", "t", "y", "H", "W", "M",
        "D", "V", "x",
    );
    my @leet = (
        "f",  "1", "1", "|", "4", "3", "5", "Z",
        "4", "0", "0", "7", "Y", "|-|", "\\/\\/", "|\\/|",
        "|)", "\\/", "><",
    );

    for my $i (0 .. $#english) {
        my $c = $english[$i];
        my $l = $leet[$i];
        # Use \Q...\E to avoid regex side-effects
        $input =~ s/\Q$c\E/$l/g;
    }

    return $input;
}

# /leet <string>
# Convert the given string to leet-speak and display it.

# Remote VERSION checks are owned by Version::Remote; preserve the historical
# mutable URL list and every Helpers entry point used by commands and extensions.
our @VERSION_URLS = do {
    require Mediabot::Version::Remote;
    Mediabot::Version::Remote::_default_version_urls();
};

sub _remote_version_urls {
    require Mediabot::Version::Remote;
    return Mediabot::Version::Remote::_remote_version_urls(@_);
}

sub _remote_version_timeout {
    require Mediabot::Version::Remote;
    return Mediabot::Version::Remote::_remote_version_timeout(@_);
}

sub _remote_version_worker_timeout {
    require Mediabot::Version::Remote;
    return Mediabot::Version::Remote::_remote_version_worker_timeout(@_);
}

sub fetch_remote_version {
    require Mediabot::Version::Remote;
    return Mediabot::Version::Remote::fetch_remote_version(@_);
}

sub getVersion {
    require Mediabot::Version::Remote;
    return Mediabot::Version::Remote::getVersion(@_);
}

sub _version_asyncworker_reason {
    require Mediabot::Version::Remote;
    return Mediabot::Version::Remote::_version_asyncworker_reason(@_);
}

sub getVersion_async {
    require Mediabot::Version::Remote;
    return Mediabot::Version::Remote::getVersion_async(@_);
}

# getDetailedVersion – parses a version string and returns its components

sub getDetailedVersion {
    require Mediabot::Version::Format;
    return Mediabot::Version::Format::getDetailedVersion(@_);
}

# Get the debug level from the configuration

# ---------------------------------------------------------------------------
# mb118-IMP3: chanset_enabled($self, $channel, $chanset_name, %opts)
#
# Helper utilitaire pour vérifier de manière compacte si un chanset est actif
# sur un canal. Factorise le pattern :
#   getIdChansetList -> getIdChannelSet -> bool
#
# Options:
#   default      => 0|1   valeur si chanset absent de CHANSET_LIST
#                         (legacy/backward-compat). Défaut: 0.
#
# Retour: 1 si actif, 0 sinon.
#
# Exemples:
#   chanset_enabled($self, $chan, 'AchievementAnnounce', default => 1)
#   chanset_enabled($self, $chan, 'Games')
# ---------------------------------------------------------------------------
# mb563-B1: per-channel language. +LangFR forces French, +LangES Spanish
# (FR wins if both are set — pick one per channel); with neither flag the
# global main.LANG applies (default 'en'). Private messages have no channel,
# so they follow the global setting. Data-only migration seeds the chansets;
# on an unmigrated database chanset_enabled returns its default (0) and the
# behaviour is exactly the historical global one.
# mb624-B1: distance d'edition « une faute » — une SEULE implementation pour
# tout le bot. Elle est nee dans 'ai summary' (mb623) pour transformer un
# « todya » muet en suggestion ; les autres commandes en ont le meme besoin,
# et deux copies auraient divergé au premier ajustement.
sub edit_distance_1 {
    my ($a, $b) = @_;
    return 0 unless defined $a && defined $b;
    return 0 if abs(length($a) - length($b)) > 1;
    return 0 if $a eq $b;
    my @a = split //, $a; my @b = split //, $b;
    if (@a == @b) {                       # substitution ou transposition
        my @diff = grep { $a[$_] ne $b[$_] } 0 .. $#a;
        return 1 if @diff == 1;
        return 1 if @diff == 2 && $diff[1] == $diff[0] + 1
                 && $a[$diff[0]] eq $b[$diff[1]] && $a[$diff[1]] eq $b[$diff[0]];
        return 0;
    }
    my ($long, $short) = @a > @b ? (\@a, \@b) : (\@b, \@a);   # insertion/suppression
    my ($i, $j, $skips) = (0, 0, 0);
    while ($i < @$long && $j < @$short) {
        if ($long->[$i] eq $short->[$j]) { $i++; $j++ }
        else { return 0 if $skips++; $i++ }
    }
    return 1;
}

# Le mot-cle le plus proche a une faute pres, ou undef.
sub suggest_keyword {
    my ($token, @keywords) = @_;
    return undef unless defined $token && length $token;
    my $t = lc $token;
    for my $kw (@keywords) {
        return $kw if edit_distance_1($t, lc $kw);
    }
    return undef;
}

# Only lock outcomes follow a public line across decisions. Each check
# still validates its own handle and can use confirmed cache hits.
sub _chanset_reads {
    my ($prior) = @_;
    my $reads = { stop_on_chanset_timeout => 1 };
    if (ref($prior) eq 'HASH') {
        $reads->{membership_timeout} = 1 if $prior->{membership_timeout};
        $reads->{catalogue_timeout} = 1 if $prior->{catalogue_timeout};
    }
    return $reads;
}

sub channel_lang {
    my ($self, $channel, $prior) = @_;
    my $global = eval { $self->{conf}->get('main.LANG') } // 'en';
    return $global unless defined $channel && $channel =~ /^#/;
    my $reads = _chanset_reads($prior);
    return 'fr' if eval { chanset_enabled($self, $channel, 'LangFR', default => 0, _reads => $reads) };
    return 'es' if eval { chanset_enabled($self, $channel, 'LangES', default => 0, _reads => $reads) };
    return $global;
}

# Preview admission and delayed delivery both require a fresh opt-in.
# Do not populate the catalogue or consult the command cache on this path.
sub preview_chanset_enabled {
    my ($bot, $channel, $name) = @_;
    return 0 unless defined($channel) && !ref($channel)
        && $channel =~ /\A#[^\x00-\x20\x7f,:]{1,254}\z/;
    my ($sth, $row);
    my $ok = eval {
        my $dbh = current_dbh($bot) or die 'connection';
        $sth = $dbh->prepare(q{SELECT CS.id_channel_set FROM CHANNEL_SET CS
            JOIN CHANNEL C ON C.id_channel=CS.id_channel
            JOIN CHANSET_LIST CL ON CL.id_chanset_list=CS.id_chanset_list
            WHERE C.name=? AND CL.chanset=?}) or die 'prepare';
        $sth->execute($channel, $name) or die 'execute';
        $row = $sth->fetchrow_arrayref;
        die 'fetch' if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok && ref($row) eq 'ARRAY' && defined($row->[0])
        && !ref($row->[0]) && $row->[0] =~ /\A[1-9][0-9]*\z/ ? 1 : 0;
}

# Only the explicit, authorized +chanset path registers a preview name.
# The INSERT may legitimately affect zero rows if another caller got there first.
sub register_preview_chanset {
    my ($bot, $name) = @_;
    return unless defined($name) && !ref($name)
        && $name =~ /\A(?:AppleMusicFallback|MixCloud|Reddit)\z/;
    my $sth;
    my $ok = eval {
        my $dbh = current_dbh($bot) or die 'connection';
        $sth = $dbh->prepare(q{INSERT INTO CHANSET_LIST(chanset)
            SELECT ? WHERE NOT EXISTS(SELECT 1 FROM CHANSET_LIST WHERE chanset=?)}) or die 'prepare';
        $sth->execute($name, $name) or die 'execute';
        die 'insert' if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok ? 1 : undef;
}

# A caller may pass a private hash for one synchronous policy decision.
# Consume its last successful read before doing anything that might fail.
# Never lend the connection to unrelated helpers or across callbacks.
sub _chanset_dbh {
    my ($self, $reads) = @_;
    my $last = $reads && delete $reads->{dbh};
    if ($last && $self->{db} && eval {
        ref($self->{db}{dbh}) && refaddr($self->{db}{dbh}) == refaddr($last)
            && $last->{Active} && $last->{AutoCommit}
    }) {
        return $last;
    }
    return current_dbh($self);
}

# Inspect the failing statement before finish clears DBI diagnostics.
sub _sql_lock_timed_out {
    my ($dbh, $sth) = @_;
    return 0 unless $dbh;
    my $error = eval { ($sth && $sth->err) || $dbh->err } // 0;
    return _sql_lock_code($dbh, $error);
}

sub _sql_lock_code {
    my ($dbh, $error) = @_;
    return $error == 1205
        || ($error == 5 && eval { $dbh->{Driver}{Name} eq 'SQLite' });
}

# Only group two known, distinct IDs with simultaneous membership misses.
# An empty return delegates to the existing per-switch checks, including
# warm, mixed, partially migrated and caller-owned transaction paths.
sub _paired_memberships {
    my ($self, $channel, $reads, $first, $second) = @_;
    return if $reads && $reads->{membership_timeout};
    for ($first, $second) {
        return unless defined && !ref && /\A[1-9][0-9]*\z/;
    }
    return if $first eq $second;
    my $now = time();
    my $cache = $self->{_chanset_cache} ||= {};
    for ($first, $second) {
        my $entry = $cache->{"$channel\x00$_"};
        return if $entry && $now - $entry->{ts} < 120;
    }
    my $owner = eval { $self->{db} ? $self->{db}{dbh} : $self->{dbh} };
    return unless eval { $owner && $owner->{AutoCommit} };
    my ($dbh, $sth, %values, %seen);
    my $ok = eval {
        $dbh = _chanset_dbh($self,$reads) or die 'connection';
        $sth = $dbh->prepare(q{
            SELECT cs.id_chanset_list, COUNT(*), MIN(cs.id_channel_set)
              FROM CHANNEL_SET cs JOIN CHANNEL c ON c.id_channel = cs.id_channel
             WHERE c.name = ? AND cs.id_chanset_list IN (?,?)
             GROUP BY cs.id_chanset_list
        }) or die 'prepare';
        $sth->execute($channel,$first,$second) or die 'execute';
        while (my $row = $sth->fetchrow_arrayref) {
            my ($key,$count,$value) = @$row;
            die 'unexpected membership' unless defined($key) && ($key eq $first || $key eq $second);
            $seen{$key}++;
            $values{$key} = $value if $count == 1 && defined($value) && $value =~ /\A[1-9][0-9]*\z/;
        }
        die 'fetch' if $sth->err;
        $reads->{dbh} = $dbh;
        1;
    };
    my $timeout = !$ok && _sql_lock_timed_out($dbh, $sth);
    eval { $sth->finish } if $sth;
    unless ($ok) {
        # The previous path still checked the second flag after a failed
        # first read. Do not retry a known lock timeout on the same table.
        if ($timeout) {
            $reads->{membership_timeout} = 1 if $reads;
            return (0,0);
        }
        return (0, eval { getIdChannelSet($self,$channel,$second,$reads) } ? 1 : 0);
    }
    for my $id ($first,$second) {
        if ($seen{$id} && ($seen{$id} != 1 || !exists $values{$id})) {
            delete $values{$id};
            next;
        }
        $cache->{"$channel\x00$id"} = {ts=>$now,val=>$values{$id}};
    }
    return map { $values{$_} ? 1 : 0 } ($first,$second);
}

sub wit_quip_enabled {
    my ($self, $channel, $prior) = @_;
    return (0, 0) unless defined($channel) && !ref($channel) && $channel =~ /^#/;
    my $reads = _chanset_reads($prior);
    my $cache = $self->{_chansetlist_cache} ||= {};
    if (exists $cache->{wit} || exists $cache->{quip}) {
        my @pair = _paired_memberships($self,$channel,$reads,map { $cache->{$_} // undef } qw(wit quip));
        return @pair if @pair;
        my @flags = map { eval { chanset_enabled($self, $channel, $_, default => 0, _reads => $reads) } ? 1 : 0 }
            qw(Wit Quip);
        # A warm grant can admit this line even when its peer timed out.
        if (ref($prior) eq 'HASH') {
            for my $key (qw(membership_timeout catalogue_timeout)) {
                $prior->{$key} = 1 if $reads->{$key};
            }
        }
        return @flags;
    }

    return (0,0) if $reads->{catalogue_timeout} || $reads->{membership_timeout};

    # Let the database compare names using its own collation. A duplicate
    # disables only its switch. Publish neither ID until the read completes.
    my ($dbh, $sth, $rows);
    my $ok = eval {
        $dbh = current_dbh($self) or die 'connection';
        $sth = $dbh->prepare(q{
            SELECT CASE WHEN chanset=? THEN 'wit' ELSE 'quip' END AS switch_name,
                   COUNT(*), MIN(id_chanset_list)
            FROM CHANSET_LIST WHERE chanset IN (?,?)
            GROUP BY switch_name
        }) or die 'prepare';
        $sth->execute('Wit', 'Wit', 'Quip') or die 'execute';
        $rows = $sth->fetchall_arrayref;
        die 'fetch' if $sth->err || !$rows || @$rows > 2;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, 'Wit/Quip catalogue lookup failed') if $self->{logger};
        return (0, 0);
    }
    $reads->{dbh} = $dbh;
    for my $row (@$rows) {
        my ($key, $count, $id) = @$row;
        next unless $count == 1 && defined($id) && !ref($id) && $id =~ /\A[1-9][0-9]*\z/;
        $cache->{$key} = $id;
    }
    my @pair = _paired_memberships($self,$channel,$reads,map { $cache->{$_} // undef } qw(wit quip));
    return @pair if @pair;
    return map {
        my $id = $cache->{$_};
        defined($id) && eval { getIdChannelSet($self, $channel, $id, $reads) } ? 1 : 0
    } qw(wit quip);
}

sub chanset_enabled {
    my ($self, $channel, $chanset_name, %opts) = @_;
    return 0 unless defined $channel && $channel =~ /^#/ && defined $chanset_name;

    my $default = exists $opts{default} ? $opts{default} : 0;

    my $id_chanset = getIdChansetList($self, $chanset_name, undef, $opts{_reads});
    return $default unless defined $id_chanset && $id_chanset ne '';

    my $id_channel_set = getIdChannelSet($self, $channel, $id_chanset, $opts{_reads});
    return $id_channel_set ? 1 : 0;
}

# Both cache owners need a confirmed miss, a unique ID, or a retryable failure.
# Keep the error check before finish, which may clear DBI diagnostics.
sub _read_chanset_id {
    my ($self, $reads, $column, $sql, @bind) = @_;
    # A membership timeout makes further cold options unusable
    # for this decision. Cache hits above this layer remain available.
    return if $reads && $reads->{membership_timeout};
    # A catalogue lock only blocks further catalogue queries. A known ID
    # can still be checked against CHANNEL_SET in this decision.
    return if $reads && $reads->{catalogue_timeout} && $column eq 'id_chanset_list';
    my $dbh = _chanset_dbh($self, $reads) or return;
    my ($sth, $id);
    my $stage = 'prepare';
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die 'prepare';
        $stage = 'execute';
        $sth->execute(@bind) or die 'execute';
        $stage = 'fetch';
        my $row = $sth->fetchrow_hashref;
        die 'fetch' if $sth->err;
        if (defined $row) {
            $id = $row->{$column};
            die 'invalid ID' unless defined($id) && !ref($id) && $id =~ /\A[1-9][0-9]*\z/;
            die 'ambiguous result' if defined($sth->fetchrow_hashref) || $sth->err;
        }
        1;
    };
    if (!$ok && $reads && $reads->{stop_on_chanset_timeout}
        && _sql_lock_timed_out($dbh, $sth)) {
        my $key = $column eq 'id_channel_set' ? 'membership_timeout' : 'catalogue_timeout';
        $reads->{$key} = 1;
    }
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, "Chanset lookup $column SQL $stage error") if $self->{logger};
        return;
    }
    $reads->{dbh} = $dbh if $reads;
    return (1, $id);
}

sub getIdChannelSet {
    my ($self, $sChannel, $id_chanset_list, $reads) = @_;

    unless (defined $sChannel && $sChannel ne '') {
 $self->{logger}->log(2, " getIdChannelSet() called without a channel name")
            if $self->{logger};
        return undef;
    }

    unless (defined $id_chanset_list && $id_chanset_list ne '') {
 $self->{logger}->log(2, " getIdChannelSet() called without an id_chanset_list")
            if $self->{logger};
        return undef;
    }

    # mb110-IMP1: cache TTL 120s — évite 2 requêtes SQL par botPrivmsg sur canal actif
    my $cache_key = "$sChannel\x00$id_chanset_list";
    my $now       = time();
    my $ttl       = 120;
    if (exists $self->{_chanset_cache}{$cache_key}) {
        my $entry = $self->{_chanset_cache}{$cache_key};
        if (($now - $entry->{ts}) < $ttl) {
            return $entry->{val};
        }
    }

    $self->{logger}->log(4, "getIdChannelSet() DB lookup chan=$sChannel id_chanset=$id_chanset_list")
        if $self->{logger};

    my $sQuery = q{
        SELECT id_channel_set
        FROM CHANNEL_SET
        JOIN CHANNEL ON CHANNEL_SET.id_channel = CHANNEL.id_channel
        WHERE name = ? AND id_chanset_list = ? LIMIT 2
    };

    my ($ok, $id_channel_set) = _read_chanset_id(
        $self, $reads, 'id_channel_set', $sQuery, $sChannel, $id_chanset_list
    );
    return undef unless $ok;

    # Only a completed empty read can cache an inactive option.
    $self->{_chanset_cache}{$cache_key} = { ts => $now, val => $id_channel_set };
    return $id_channel_set;
}

sub getIdChansetList {
    my ($self, $sChansetValue, $missing, $reads) = @_;
    # Preserve the ID-or-undef API. Only a completed empty read proves absence.
    $$missing = 0 if ref($missing) eq 'SCALAR';

    unless (defined $sChansetValue && $sChansetValue ne '') {
        $self->{logger}->log(2, "getIdChansetList() called without a chanset value")
            if $self->{logger};
        return undef;
    }

    # mb702-B1: cache only successful lookups. CHANSET_LIST can gain new rows
    # while the process remains alive (for example after an idempotent migration).
    # Caching a miss as undef would hide that new chanset until process restart.
    my $cache_key = lc($sChansetValue);
    if (exists $self->{_chansetlist_cache}{$cache_key}) {
        return $self->{_chansetlist_cache}{$cache_key};
    }

    $self->{logger}->log(4, "getIdChansetList() looking up chanset: '$sChansetValue'")
        if $self->{logger};

    my $sQuery = "SELECT id_chanset_list FROM CHANSET_LIST WHERE chanset=? LIMIT 2";
    my ($ok, $id_chanset_list) = _read_chanset_id(
        $self, $reads, 'id_chanset_list', $sQuery, $sChansetValue
    );
    return undef unless $ok;

    $$missing = 1 if !defined($id_chanset_list) && ref($missing) eq 'SCALAR';
    $self->{_chansetlist_cache}{$cache_key} = $id_chanset_list
        if defined $id_chanset_list;
    return $id_chanset_list;
}


# Retrieve the ID of a channel set from CHANNEL_SET table for a given channel and chanset list ID

sub evalAction {
    my ($self, $message, $nick, $channel, $command, $text, @args) = @_;
    my $result = eval {
        render_template($text // '', nick => $nick, channel => $channel,
            command => $command, args => \@args,
            random_nick => sub {
                return $nick unless defined($channel) && $channel =~ /^[#&!+]/;
                getRandomNick($self, $channel);
            });
    };
    if ($@) {
        $self->{logger}->log(1, "evalAction(): invalid dynamic template: $@") if $self->{logger};
        return;
    }
    return $result;
}


sub mbWhereis_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;

    # Normalize args
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    unless (@args && defined $args[0] && $args[0] ne '') {
        botNotice($self, $nick, "Syntax: whereis <nick>");
        return;
    }

    my $target_nick = $args[0];

    # Prepare WHOIS context for the async handler
    my %whois = (
        nick    => $target_nick,
        sub     => 'mbWhereis',      # kept for compatibility with existing WHOIS handler
        caller  => $nick,
        channel => $channel,
        message => $message,
        ts      => time,
    );

    # Store in bot state (same semantics as before: re-use the existing hashref)
    %{$self->{WHOIS_VARS}} = %whois;

    # Send WHOIS to IRC server
    $self->{irc}->send_message("WHOIS", undef, $target_nick);

    $self->{logger}->log(3, "mbWhereis_ctx(): WHOIS requested for $target_nick by $nick"
                             . (defined $channel ? " on $channel" : " (private)"));

    return 1;
}

# birthday:
#   add user <username> <dd/mm|dd/mm/YYYY>
#   del user <username>
#   next
#   <username>

sub displayBirthDate_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    # Output destination: notice in private, privmsg in channel
    my $is_private = !defined($ctx->channel) || $ctx->channel eq '';
    my $dest_chan  = $ctx->channel;

    my $birth_ts = eval { $self->{conf}->get('main.MAIN_PROG_BIRTHDATE') };

    unless (defined $birth_ts && $birth_ts =~ /^\d+$/ && $birth_ts > 0) {
        my $msg = "Birthdate is not configured (main.MAIN_PROG_BIRTHDATE).";
        $is_private ? botNotice($self, $nick, $msg) : botPrivmsg($self, $dest_chan, $msg);
        return;
    }

    my $sBirthDate = "I was born on " . strftime("%d/%m/%Y at %H:%M:%S.", localtime($birth_ts));

    my $d = time() - $birth_ts;
    $d = 0 if $d < 0; # clock skew safety

    my @int = (
        [ 'second', 1                 ],
        [ 'minute', 60                ],
        [ 'hour',   60*60             ],
        [ 'day',    60*60*24          ],
        [ 'week',   60*60*24*7        ],
        [ 'month',  60*60*24*30.5     ],
        [ 'year',   60*60*24*30.5*12  ],
    );

    my $i = $#int;
    my @r;

    while ($i >= 0 && $d) {
        my $unit = $int[$i]->[0];
        my $sec  = $int[$i]->[1];

        if ($d / $sec >= 1) {
            my $n = int($d / $sec);
            push @r, sprintf("%d %s%s", $n, $unit, ($n > 1 ? 's' : ''));
        }
        $d %= $sec;
        $i--;
    }

    my $runtime = @r ? join(", ", @r) : "0 seconds";

    my $msg = "$sBirthDate I am $runtime old";
    $is_private ? botNotice($self, $nick, $msg) : botPrivmsg($self, $dest_chan, $msg);

    return 1;
}

# Rename a public command (Master+)
# Syntax: mvcmd <old_command> <new_command>

sub mbColors_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $text = join(' ', grep { defined && $_ ne '' } @args);

    unless (defined $text && $text ne '') {
        botNotice($self, $nick, "Syntax: colors <text>");
        return;
    }

    my $out = make_colors_pretty($self, $text);

    # In channel => privmsg ; in private => notice
    if (defined($ctx->channel) && $ctx->channel =~ /^#/) {
        botPrivmsg($self, $ctx->channel, $out);
    } else {
        botNotice($self, $nick, $out);
    }

    return 1;
}

# seen <nick> [#channel]
# - In channel: defaults to current channel for part checks, replies in channel
# - In private: you can pass an optional #channel; replies by notice

# YouTube badge with safe colors

sub mbDbCheckNickHostname_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        noticeConsoleChan($self, "$pfx checknick attempt (unauthenticated)");
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    unless (eval { $user->has_level('Master') }) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        noticeConsoleChan($self, "$pfx checknick attempt (Master required for " . ($user->nickname // '?') . " [$lvl])");
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    my $search = (defined $args[0] && $args[0] ne '') ? $args[0] : '';
    $search =~ s/^\s+|\s+$//g;

    unless ($search ne '') {
        botNotice($self, $nick, "Syntax: checknick <nick>");
        return;
    }

    # If someone passes a full hostmask, keep only the nick part
    $search =~ s/!.*$//;

    # Reply destination
    my $is_private = !defined($ctx->channel) || $ctx->channel eq '';
    my $dest_chan  = $ctx->channel;

    # Exact nick lookup.
    # checknick is not a wildcard search command: '%' and '_' must be treated
    # as literal nick characters, not SQL LIKE wildcards.
    my $sql = <<'SQL';
SELECT userhost, COUNT(*) AS hits
FROM CHANNEL_LOG
WHERE nick = ?
GROUP BY userhost
ORDER BY hits DESC
LIMIT 10
SQL

    my $dbh = current_dbh($self) or return;
    my $sth = $dbh->prepare($sql);
    unless ($sth) {
        $self->{logger}->log(1, "mbDbCheckNickHostname_ctx(): failed to prepare SQL");
        return;
    }

    unless ($sth->execute($search)) {
        $self->{logger}->log(1, "mbDbCheckNickHostname_ctx() SQL Error: $DBI::errstr Query: $sql");
        $sth->finish;
        return;
    }

    my @rows;
    while (my $ref = $sth->fetchrow_hashref()) {
        my $uh = $ref->{userhost} // next;
        my $hits = $ref->{hits} // 0;

        # Display ident@host only (drop leading "nick!")
        $uh =~ s/^.*!//;

        push @rows, [$uh, $hits];
    }
    $sth->finish;

    if (!@rows) {
        my $resp = "No result found for nick: $search";

        if ($is_private) {
            botNotice($self, $nick, $resp);
        }
        else {
            botPrivmsg($self, $dest_chan, $resp);
        }

        logBot($self, $ctx->message, $dest_chan, "checknick", $search);
        return 1;
    }

    my @items = map { "$_->[0]($_->[1])" } @rows;
    my $count = scalar(@items);
    my $summary = "Hostmasks for $search: $count result(s), showing max 10";

    if ($is_private) {
        botNotice($self, $nick, $summary);
    }
    else {
        botPrivmsg($self, $dest_chan, "$summary - details sent by notice to $nick");
    }

    my $per_line    = 5;
    my $total_pages = int((scalar(@items) + $per_line - 1) / $per_line);
    my $page        = 1;

    while (@items) {
        my @chunk = splice(@items, 0, $per_line);
        my $line  = sprintf("checknick[%02d/%02d]: %s", $page, $total_pages, join(' ', @chunk));

        if (length($line) > 360) {
            $line = truncate_utf8($line, 357);
        }

        botNotice($self, $nick, $line);
        $page++;
    }

    logBot($self, $ctx->message, $dest_chan, "checknick", $search);
    return 1;
}

# greet [#channel] <nick>
# If called in private: greet #channel <nick>

sub sethChannelsNicksOnChan {
	my ($self,$sChannel,@tNicklist) = @_;
	my %hChannelsNicks;
	if (defined($self->{hChannelsNicks})) {
		%hChannelsNicks = %{$self->{hChannelsNicks}};
	}
	@{$hChannelsNicks{$sChannel}} = @tNicklist;
	%{$self->{hChannelsNicks}} = %hChannelsNicks;
}



# ---------------------------------------------------------------------------
# updateUserSeen($self, %args)
# UPSERT USER_SEEN for a nick. One row per nick (PK = nick).
# Safe to call from any IRC event handler — errors are logged silently.
# ---------------------------------------------------------------------------
sub updateUserSeen {
    my ($self, %args) = @_;

    my $nick       = lc($args{nick}   // return);
    my $channel    = $args{channel}    // '';
    my $userhost   = $args{userhost}   // '';
    my $event_type = $args{event_type} // 'message';
    my $last_msg   = $args{last_msg};
    my $new_nick   = $args{new_nick};

    # Trim to column sizes
    $nick     = substr($nick,     0,  64) if length($nick)     >  64;
    $channel  = substr($channel,  0,  64) if length($channel)  >  64;
    $userhost = substr($userhost, 0, 128) if length($userhost) > 128;
    $last_msg = substr($last_msg, 0, 512)
        if defined $last_msg && length($last_msg) > 512;
    $new_nick = substr($new_nick, 0,  64)
        if defined $new_nick && length($new_nick) > 64;

    # Direct callers without an event loop keep the synchronous contract.
    if ($self->{loop} && Scalar::Util::blessed($self->{db})
            && $self->{db}->can('connect_isolated_handle')) {
        return Mediabot::Users::SeenWriter::enqueue($self, {
            nick=>$nick, channel=>$channel, userhost=>$userhost, event_type=>$event_type,
            last_msg=>$last_msg, new_nick=>$new_nick, seen_uts=>time(),
        });
    }

    my $dbh = current_dbh($self) or return;

    my $sth = $dbh->prepare(q{
        INSERT INTO USER_SEEN
            (nick, channel, userhost, event_type, last_msg, new_nick, seen_at)
        VALUES (?, ?, ?, ?, ?, ?, NOW())
        ON DUPLICATE KEY UPDATE
            channel    = VALUES(channel),
            userhost   = VALUES(userhost),
            event_type = VALUES(event_type),
            last_msg   = VALUES(last_msg),
            new_nick   = VALUES(new_nick),
            seen_at    = NOW()
    }) or return;

    eval {
        unless ($sth->execute($nick, $channel, $userhost, $event_type, $last_msg, $new_nick)) {
            die $DBI::errstr || 'unknown DBI error';
        }
    };
    $self->{logger}->log(3, "updateUserSeen: $@") if $@ && $self->{logger};
    $sth->finish;
}

sub gethChannelNicks {
	my $self = shift;
	return $self->{hChannelsNicks};
}


sub userAuthNick_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Administrator+ required (and must be logged in)
    $ctx->require_level('Administrator') or return;

    unless (defined $args[0] && $args[0] ne '') {
        botNotice($self, $nick, "Syntax: auth <nick>");
        return;
    }

    start_user_whois($ctx, 'userAuthNick', $args[0]);
    return;
}

sub getWhoisVar {
	my $self = shift;
	return $self->{WHOIS_VARS};
}

# access #channel <nickhandle>
# access #channel =<nick>

sub gethChannelsNicksEndOnChan {
	my ($self,$Schannel) = @_;
	my %hChannelsNicksEnd;
	if (defined($self->{hChannelsNicksEnd})) {
		%hChannelsNicksEnd = %{$self->{hChannelsNicksEnd}};
	}
	if (defined($hChannelsNicksEnd{$Schannel})) {
		return $hChannelsNicksEnd{$Schannel};
	}
	else {
		return 0;
	}
}


sub _bool_str {  # affiche joliment undef/0/1
    return 'undef' if !defined $_[0];
    return $_[0] ? '1' : '0';
}

# Dump l'état d'auth partout (objet, DB, module Auth, caches)

sub mbDbCheckHostnameNick_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;
    unless ($user) {
        botNotice($self, $nick, "User not found.");
        return;
    }

    # Require authentication
    unless ($user->is_authenticated) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        noticeConsoleChan($self, "$pfx checkhost attempt (unauthenticated " . ($user->nickname // '?') . ")");
        botNotice(
            $self, $nick,
            "You must be logged in to use this command: /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Require Administrator+
    unless (eval { $user->has_level('Administrator') }) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        noticeConsoleChan($self, "$pfx checkhost attempt (Administrator required for " . ($user->nickname // '?') . " [$lvl])");
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Argument
    my $raw = (defined $args[0] && $args[0] ne '') ? $args[0] : '';
    $raw =~ s/^\s+|\s+$//g;

    unless ($raw ne '') {
        botNotice($self, $nick, "Syntax: checkhost <hostname>");
        return;
    }

    # Normalize input:
    # - nick!ident@host  -> host
    # - *@host           -> host
    # - ident@host       -> host
    # - host             -> host
    my $host = $raw;
    $host =~ s/^.*\@// if $host =~ /\@/;   # keep part after last '@'
    $host =~ s/^\*\@//;                    # strip leading '*@' if present
    $host =~ s/^\s+|\s+$//g;

    unless ($host ne '') {
        botNotice($self, $nick, "Syntax: checkhost <hostname>");
        return;
    }

    # Output destination:
    # - Private command => Notice
    # - Public command  => Privmsg in channel
    my $is_private = !defined($ctx->channel) || $ctx->channel eq '';
    my $dest_chan  = $ctx->channel;

    # Optimization:
    # - No JOIN
    # - Pattern matches the host part inside full userhost: 'nick!ident@host'
    # - LIMIT keeps it bounded
    #
    # Index hints (if logs are big):
    #   CHANNEL_LOG(userhost), CHANNEL_LOG(nick)
    my $sql = <<'SQL';
SELECT nick, COUNT(*) AS hits
FROM CHANNEL_LOG
WHERE userhost IS NOT NULL
  AND userhost LIKE ? ESCAPE '!'
GROUP BY nick
ORDER BY hits DESC
LIMIT 20
SQL

    my $dbh = current_dbh($self) or return;
    my $sth = $dbh->prepare($sql);
    unless ($sth) {
        $self->{logger}->log(1, "mbDbCheckHostnameNick_ctx(): failed to prepare SQL");
        return;
    }

    my $host_like = $host;
    $host_like =~ s/!/!!/g;
    $host_like =~ s/%/!%/g;
    $host_like =~ s/_/!_/g;

    my $mask = '%@' . $host_like;

    unless ($sth && $sth->execute($mask)) {
        $self->{logger}->log(1, "mbDbCheckHostnameNick_ctx() SQL Error: $DBI::errstr Query: $sql");
        $sth->finish if $sth;
        return;
    }

    my @rows;
    while (my $ref = $sth->fetchrow_hashref()) {
        my $n = $ref->{nick};
        my $h = $ref->{hits} // 0;
        next unless defined $n && $n ne '';
        push @rows, [$n, $h];
    }
    $sth->finish;

    if (!@rows) {
        my $resp = "No result found for hostname $host.";

        if ($is_private) {
            botNotice($self, $nick, $resp);
        }
        else {
            botPrivmsg($self, $dest_chan, $resp);
        }

        logBot($self, $ctx->message, $dest_chan, "checkhost", $host);
        return 1;
    }

    my @items = map { "$_->[0]($_->[1])" } @rows;
    my $count = scalar(@items);
    my $summary = "Nicks for host $host: $count result(s), showing max 20";

    if ($is_private) {
        botNotice($self, $nick, $summary);
    }
    else {
        botPrivmsg($self, $dest_chan, "$summary - details sent by notice to $nick");
    }

    my $per_line    = 5;
    my $total_pages = int((scalar(@items) + $per_line - 1) / $per_line);
    my $page        = 1;

    while (@items) {
        my @chunk = splice(@items, 0, $per_line);
        my $line  = sprintf("checkhost[%02d/%02d]: %s", $page, $total_pages, join(' ', @chunk));

        if (length($line) > 360) {
            $line = truncate_utf8($line, 357);
        }

        botNotice($self, $nick, $line);
        $page++;
    }

    logBot($self, $ctx->message, $dest_chan, "checkhost", $host);
    return 1;
}

# checknick <nick> - Show top 10 hostmasks for a given nickname
# Requires: authenticated + Master+

sub whoTalk_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Auth + level
    return unless $ctx->require_level("Administrator");
    my $user = $ctx->user;
    return unless $user;

    # Resolve target channel: first arg if #chan, else ctx->channel
    my $target = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target =~ /^#/) {
        botNotice($self, $nick, "Syntax: whotalk <#channel>");
        return;
    }

    # Prefer our internal channel hash (avoid mismatches / useless SQL)
    my $chan_obj = $self->{channels}{lc $target} || $self->{channels}{lc($target)};
    unless ($chan_obj) {
        botNotice($self, $nick, "Channel $target doesn't seem to be registered.");
        logBot($self, $ctx->message, undef, "whotalk", $target, "No such channel");
        return;
    }

    my $target_lc = lc($target);

    my $sql = q{
        SELECT CL.nick, COUNT(*) AS nbLines
        FROM CHANNEL_LOG CL
        JOIN CHANNEL C ON CL.id_channel = C.id_channel
        WHERE (CL.event_type = 'public' OR CL.event_type = 'action')
          AND LOWER(TRIM(C.name)) = ?
          AND CL.ts > (NOW() - INTERVAL 1 HOUR)
        GROUP BY CL.nick
        ORDER BY nbLines DESC
        LIMIT 20
    };

    my $dbh = current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database unavailable.'); return; }
    my $sth = $dbh->prepare($sql);
    unless ($sth && $sth->execute($target_lc)) {
        $self->{logger}->log(1, "whoTalk_ctx() SQL Error: $DBI::errstr Query: $sql");
        botNotice($self, $nick, "Internal error (SQL).");
        $sth->finish if $sth;
        return;
    }

    my @rows;
    while (my $r = $sth->fetchrow_hashref) {
        next unless defined $r->{nick} && $r->{nick} ne '';
        my $lines = $r->{nbLines} // 0;
        push @rows, [ $r->{nick}, $lines ];
    }
    $sth->finish;

    # Decide where to output:
    # - if command issued IN the same channel, we can post in-channel
    # - else: only NOTICE the requester (less noisy)
    my $out_chan = '';
    my $ctx_chan = $ctx->channel // '';
    if ($ctx_chan =~ /^#/ && lc($ctx_chan) eq $target_lc) {
        $out_chan = $target;   # safe to speak in-channel
    }

    if (!@rows) {
        my $msg = "No messages recorded on $target during the last hour.";
        $out_chan ? botPrivmsg($self, $out_chan, $msg) : botNotice($self, $nick, $msg);
        logBot($self, $ctx->message, undef, "whotalk", $target, "empty");
        return;
    }

    # Paginated output:
    # - in-channel call: short public summary, details by NOTICE
    # - private/off-channel call: summary and details by NOTICE
    my @talkers = map { "$_->[0]($_->[1])" } @rows;
    my $count   = scalar(@talkers);
    my $summary = "Top talkers last hour on $target: $count result(s), showing max 20";

    if ($out_chan) {
        botPrivmsg($self, $out_chan, "$summary - details sent by notice to $nick");
    }
    else {
        botNotice($self, $nick, $summary);
    }

    my $per_line = 5;
    my $page     = 1;

    while (@talkers) {
        my @chunk = splice(@talkers, 0, $per_line);
        # KK5: @talkers contains strings like "nick(N)" — join directly
        my $line  = sprintf("whotalk[%02d]: %s", $page,
            join('  ', @chunk));

        if (length($line) > 360) {
            $line = truncate_utf8($line, 357);
        }

        botNotice($self, $nick, $line);
        $page++;
    }

    # Optional gentle warning, but only if we are already speaking in-channel
    if ($out_chan && $rows[0][1] >= 25) {
 botPrivmsg($self, $out_chan, "$rows[0][0]: please slow down a bit -- you're flooding the channel.");
    }

    logBot($self, $ctx->message, undef, "whotalk", $target);
    return scalar(@rows);
}

# Check and execute a public command from the database

sub make_colors_pretty {
    my ($self, $string) = @_;

    # Keep UTF-8 flag (as you did)
    Encode::_utf8_on($string);

    # mIRC color codes (avoid 0/8/15/14: too bright/low-contrast on some themes)
    # 02 blue, 03 green, 04 red, 05 brown, 06 purple, 07 orange, 10 cyan, 13 pink
    my @palette = (2, 3, 4, 6, 7, 10, 13, 5);
    my $num = scalar(@palette);

    my $new = '';
    my $i   = 0;

    for my $char (split //, $string) {
        if ($char eq ' ') {
            $new .= ' ';
            next;
        }

        my $c = $palette[$i % $num];

        # \003 = mIRC color introducer, \017 = reset
        $new .= "\003" . sprintf("%02d", $c) . $char;
        $i++;
    }

    # Reset formatting at end
    $new .= "\017";

    return $new;
}

# colors <text>  (Context version)

sub displayDate_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    @args = grep { defined && $_ ne '' } @args;

    my $is_private = !defined($ctx->channel) || $ctx->channel eq '';
    my $dest_chan  = $ctx->channel; # only when not private

    # Helper: send output to correct place
    my $say = sub {
        my ($txt) = @_;
        if ($is_private) { botNotice($self, $nick, $txt); }
        else             { botPrivmsg($self, $dest_chan, $txt); }
    };

    my $default_tz = 'America/New_York';

    # Aliases
    my %alias = (
        fr     => 'Europe/Paris',
        moscow => 'Europe/Moscow',
        la     => 'America/Los_Angeles',
        dk     => 'Europe/Copenhagen',
    );

    # No arg => default TZ
    if (!@args) {
        my $dt = DateTime->now(time_zone => $default_tz);
        $say->("$default_tz : " . $dt->format_cldr("cccc dd/MM/yyyy HH:mm:ss"));
        return 1;
    }

    my $arg0 = $args[0];

    # Easter egg
    if ($arg0 =~ /^me$/i) {
        my @answers = (
            "Ok $nick, I'll pick you up at eight ;>",
            "I have to ask my daddy first $nick ^^",
            "let's skip that $nick, and go to your place :P~",
        );
        $say->($answers[int(rand(@answers))]);
        return 1;
    }

    # List
    if ($arg0 =~ /^list$/i) {
        $say->("Available Timezones: https://pastebin.com/4p4pby3y");
        return 1;
    }

    # Admin subcommands: date user add <nick> <tz> | date user del <nick>
    if ($arg0 =~ /^user$/i) {
        my $user = $ctx->user;

        # Require authenticated + Administrator+
        unless ($user && $user->is_authenticated) {
            noticeConsoleChan($self, (($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick) . " date user attempt (unauthenticated)");
            botNotice($self, $nick, "You must be logged to use this command - /msg " . $self->{irc}->nick_folded . " login username password");
            return;
        }
        unless (eval { $user->has_level('Administrator') }) {
            my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
            noticeConsoleChan($self, (($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick) . " date user attempt (Administrator required for " . ($user->nickname // '?') . " [$lvl])");
            botNotice($self, $nick, "Your level does not allow you to use this command.");
            return;
        }

        my $sub = $args[1] // '';
        if ($sub =~ /^add$/i) {
            my ($targetNick, $targetTZ) = @args[2, 3];

            unless (defined $targetNick && $targetNick ne '' && defined $targetTZ && $targetTZ ne '') {
                $say->("Usage:");
                $say->("  date user add <nick> <timezone>");
                return;
            }

            my $current = $self->_get_user_tz($targetNick);
            if (defined $current && $current ne '') {
                $say->("$targetNick already has timezone $current. Delete it first.");
                return;
            }

            # allow alias on tz too
            my $tz_in = $targetTZ;
            $tz_in = $alias{lc $tz_in} if exists $alias{lc $tz_in};

            unless ($self->_tz_exists($tz_in)) {
                $say->("Timezone $tz_in not found. See: https://pastebin.com/4p4pby3y");
                return;
            }

            if ($self->_set_user_tz($targetNick, $tz_in)) {
                my $now = DateTime->now(time_zone => $tz_in);
                $say->("Updated timezone for $targetNick: $tz_in " . $now->format_cldr("cccc dd/MM/yyyy HH:mm:ss"));
                logBot($self, $ctx->message, $ctx->channel, "date", @args);
            } else {
                $say->("Failed to update timezone for $targetNick.");
            }
            return 1;

        } elsif ($sub =~ /^del$/i) {
            my $targetNick = $args[2];

            unless (defined $targetNick && $targetNick ne '') {
                $say->("Usage:");
                $say->("  date user del <nick>");
                return;
            }

            my $tz = $self->_get_user_tz($targetNick);
            unless (defined $tz && $tz ne '') {
                $say->("$targetNick has no defined timezone.");
                return;
            }

            if ($self->_del_user_tz($targetNick)) {
                $say->("Deleted timezone for $targetNick.");
                logBot($self, $ctx->message, $ctx->channel, "date", @args);
            } else {
                $say->("Failed to delete timezone for $targetNick.");
            }
            return 1;

        } else {
            $say->("Usage:");
            $say->("  date user add <nick> <timezone>");
            $say->("  date user del <nick>");
            return 1;
        }
    }

    # Apply alias (for tz/user lookup too)
    $arg0 = $alias{lc $arg0} if exists $alias{lc $arg0};

    # If arg0 is a known user => show their tz
    my $user_tz = $self->_get_user_tz($arg0);
    if ($user_tz) {
        my $now = DateTime->now(time_zone => $user_tz);
        $say->("Current date for $arg0 ($user_tz): " . $now->format_cldr("cccc dd/MM/yyyy HH:mm:ss"));
        return 1;
    }

    # If arg0 is a valid timezone => show it
    if ($self->_tz_exists($arg0)) {
        my $now = DateTime->now(time_zone => $arg0);
        $say->("$arg0 : " . $now->format_cldr("cccc dd/MM/yyyy HH:mm:ss"));
        return 1;
    }

    $say->("Unknown user or timezone: $arg0");
    return 1;
}

# Responder functions

sub mp3_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # --- Resolve user from context ---
    my $user = $ctx->user // eval { $self->get_user_from_message($message) };

    unless ($user) {
        botNotice($self, $nick, "User not found.");
        return;
    }

    # Must be authenticated
    unless ($user->is_authenticated) {
        my $who = eval { $user->nickname } // $nick;
        my $pfx = eval { $message->prefix } // $who;
        noticeConsoleChan($self, "$pfx mp3 command attempt (user $who is not logged in)");
        botNotice(
            $self,
            $nick,
            "You must be logged to use this command - /msg "
              . $self->{irc}->nick_folded
              . " login username password"
        );
        return;
    }



    # --- No arguments => syntax ---
    unless (@args) {
        botNotice($self, $nick, "Syntax: mp3 <title>");
        botNotice($self, $nick, "        mp3 count");
        botNotice($self, $nick, "        mp3 id <LibraryID>");
        return;
    }

    my $dbh = current_dbh($self);
    unless ($dbh) { botNotice($self, $nick, 'Database unavailable.'); return; }
    my $sub = lc $args[0];

    # =========================
    #  mp3 count
    # =========================
    if ($sub eq 'count') {
        my $sql = "SELECT COUNT(*) AS nbMp3 FROM MP3";
        my $sth = $dbh->prepare($sql);

        unless ($sth && $sth->execute()) {
            $self->{logger}->log(1, "SQL Error: $DBI::errstr Query: $sql");
            botPrivmsg($self, $channel, "($nick mp3 count) unexpected error") if $channel;
            $sth->finish if $sth;
            return;
        }

        my $nb = 0;
        if (my $ref = $sth->fetchrow_hashref()) {
            $nb = $ref->{nbMp3} // 0;
        }
        $sth->finish;

        my $dst = $channel ? sub { botPrivmsg($self, $channel, @_) }
                           : sub { botNotice($self, $nick, @_) };

        $dst->("($nick mp3 count) $nb in local library");
        logBot($self, $message, $channel, "mp3", @args);
        return;
    }

    # =========================
    #  mp3 id <id>
    # =========================
    if ($sub eq 'id' && defined $args[1] && $args[1] =~ /^\d+$/) {
        my $id = int($args[1]);

        my $sql = "SELECT id_mp3, id_youtube, artist, title, folder, filename FROM MP3 WHERE id_mp3 = ?";
        $self->{logger}->log(4, "mp3_ctx(): $sql (id=$id)");

        my $sth = $dbh->prepare($sql);
        unless ($sth && $sth->execute($id)) {
            $self->{logger}->log(1, "SQL Error: $DBI::errstr Query: $sql");
            $sth->finish if $sth;
            return;
        }

        if (my $ref = $sth->fetchrow_hashref()) {
            my $id_mp3    = $ref->{id_mp3};
            my $id_yt     = $ref->{id_youtube};
            my $artist    = defined($ref->{artist}) ? $ref->{artist} : "Unknown";
            my $title     = defined($ref->{title})  ? $ref->{title}  : "Unknown";
            my $sMsgSong  = "$artist - $title";
            my $duration  = 0;

            if (defined($id_yt) && $id_yt ne "") {
                # Reuse existing helper. It may override $sMsgSong with better info.
                ($duration, $sMsgSong) = getYoutubeDetails($self, "https://www.youtube.com/watch?v=$id_yt");
                botPrivmsg(
                    $self,
                    $channel,
                    "($nick mp3 search) (Library ID : $id_mp3 YTID : $id_yt) / $sMsgSong - https://www.youtube.com/watch?v=$id_yt"
                );
            } else {
                botPrivmsg(
                    $self,
                    $channel,
                    "($nick mp3 search) First result (Library ID : $id_mp3) / $artist - $title"
                );
            }

            logBot($self, $message, $channel, "mp3", @args);
        } else {
            botPrivmsg($self, $channel, "($nick mp3 search) ID $id not found");
        }

        $sth->finish;
        return;
    }

    # =========================
    #  mp3 <search string>
    # =========================

    my $text = join(' ', @args);
    unless (defined $text && $text ne '') {
        botNotice($self, $nick, "Syntax: mp3 <title>");
        return;
    }

    # Build a LIKE pattern safely:
    #   - split on spaces
    #   - escape SQL LIKE wildcards from user input
    #   - join with '%' so "foo bar" -> "%foo%bar%"
    #   - bind as param instead of interpolating raw
    #
    # Use ESCAPE '!' so literal %, _ and ! in the search are not treated as
    # SQL wildcards.
    my @tokens = grep { length } split(/\s+/, $text);
    my @safe_tokens = map {
        my $t = $_;
        $t =~ s/!/!!/g;
        $t =~ s/%/!%/g;
        $t =~ s/_/!_/g;
        $t;
    } @tokens;

    my $pattern = '%' . join('%', @safe_tokens) . '%';

    # 1) Count matching MP3s
    my $sql_count = "SELECT COUNT(*) AS nbMp3 FROM MP3 WHERE CONCAT(artist, ' ', title) LIKE ? ESCAPE '!'";
    $self->{logger}->log(4, "mp3_ctx(): $sql_count (pattern=$pattern)");
    my $sth = $dbh->prepare($sql_count);

    my $nbMp3 = 0;
    unless ($sth && $sth->execute($pattern)) {
        $self->{logger}->log(1, "SQL Error: $DBI::errstr Query: $sql_count");
        $sth->finish if $sth;
        return;
    }

    if (my $ref = $sth->fetchrow_hashref()) {
        $nbMp3 = $ref->{nbMp3} // 0;
    }
    $sth->finish;

    unless ($nbMp3 > 0) {
        botPrivmsg($self, $channel, "($nick mp3 search) $text not found");
        return;
    }

    # 2) Fetch first matching result
    my $sql_first = "SELECT id_mp3, id_youtube, artist, title, folder, filename FROM MP3 ".
                    "WHERE CONCAT(artist, ' ', title) LIKE ? ESCAPE '!' LIMIT 1";
    $self->{logger}->log(4, "mp3_ctx(): $sql_first (pattern=$pattern)");
    $sth = $dbh->prepare($sql_first);

    unless ($sth && $sth->execute($pattern)) {
        $self->{logger}->log(1, "SQL Error: $DBI::errstr Query: $sql_first");
        $sth->finish if $sth;
        return;
    }

    if (my $ref = $sth->fetchrow_hashref()) {
        my $id_mp3    = $ref->{id_mp3};
        my $id_yt     = $ref->{id_youtube};
        my $artist    = defined($ref->{artist}) ? $ref->{artist} : "Unknown";
        my $title     = defined($ref->{title})  ? $ref->{title}  : "Unknown";
        my $duration  = 0;
        my $sMsgSong  = "$artist - $title";
        my $word      = ($nbMp3 > 1 ? "matches" : "match");

        if (defined($id_yt) && $id_yt ne "") {
            ($duration, $sMsgSong) = getYoutubeDetails($self, "https://www.youtube.com/watch?v=$id_yt");
            botPrivmsg(
                $self,
                $channel,
                "($nick mp3 search) $nbMp3 $word, first result : ".
                "(Library ID : $id_mp3 YTID : $id_yt) / $sMsgSong - https://www.youtube.com/watch?v=$id_yt"
            );
        } else {
            botPrivmsg(
                $self,
                $channel,
                "($nick mp3 search) $nbMp3 $word, first result : ".
                "(Library ID : $id_mp3) / $artist - $title"
            );
        }

        # 3) If multiple matches, show up to 10 IDs
        if ($nbMp3 > 1) {
            my $sql_list = "SELECT id_mp3, id_youtube, artist, title, folder, filename ".
                           "FROM MP3 WHERE CONCAT(artist, ' ', title) LIKE ? ESCAPE '!' LIMIT 10";
            $self->{logger}->log(4, "mp3_ctx(): $sql_list (pattern=$pattern)");
            my $sth2 = $dbh->prepare($sql_list);

            unless ($sth2 && $sth2->execute($pattern)) {
                $self->{logger}->log(1, "SQL Error: $DBI::errstr Query: $sql_list");
            } else {
                my $output = "";
                while (my $r = $sth2->fetchrow_hashref()) {
                    my $id2 = $r->{id_mp3};
                    $output .= "$id2 ";
                }
                # B26h/fix: execute failed — cursor not open

                if ($nbMp3 > 10) {
                    $output .= "And " . ($nbMp3 - 10) . " more...";
                }

                botPrivmsg(
                    $self,
                    $channel,
                    "($nick mp3 search) Next 10 Library IDs : $output"
                );
            }

            logBot($self, $message, $channel, "mp3", @args);
        }
    } else {
        # Extremely unlikely, because count>0, but keep a fallback
        botPrivmsg($self, $channel, "($nick mp3 search) unexpected error, please try again");
    }

    $sth->finish if $sth;  # B-68-1/fix: ensure sth_first cursor is closed
    return;
}

# Only publish complete snapshots. A lock timeout is distinct from an
# ordinary query failure, where separate reads can still recover one scope.
sub _read_ignore_pair {
    my ($dbh, $channel) = @_;
    my ($sth, @global, @local);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            SELECT hostmask, 1 AS is_global FROM IGNORES WHERE id_channel = 0
            UNION ALL
            SELECT i.hostmask, 0 FROM IGNORES i
            JOIN CHANNEL c ON c.id_channel = i.id_channel WHERE c.name = ?
        }) or die "ignore prepare failed";
        $sth->execute($channel) or die "ignore execute failed";
        while (my $row = $sth->fetchrow_hashref) {
            my $masks = $row->{is_global} ? \@global : \@local;
            push @$masks, ($row->{hostmask} // '');
        }
        die "ignore fetch failed" if $sth->err;
        1;
    };
    my $timeout = !$ok && _sql_lock_timed_out($dbh, $sth);
    eval { $sth->finish } if $sth;
    return (undef, undef, $timeout) unless $ok;
    return (\@global, \@local);
}

# Check if a message should be ignored based on the IGNORES table
# (both channel-specific and global ignores).
sub isIgnored {
    my ($self,$message,$sChannel,$sNick,$sMsg) = @_;

    return 0 unless $message;

    require Mediabot::Auth;
    my $dbh;
    unless ($self->{auth}) {
        $dbh = current_dbh($self) or return 0;
    }
    $self->{auth} ||= Mediabot::Auth->new(
        dbh     => $dbh,
        logger  => $self->{logger},
        bot     => $self,            # mb372-B1: allow logout to invalidate bot caches
        metrics => $self->{metrics}, # mb362-B1: preserve Auth gauge on lazy init
    );

    my $now = time();
    my $ttl = 30; # mb131-B4: short TTL, invalidated explicitly by ignore/unignore

    $self->{_ignore_cache} ||= {};

    my $fresh = sub {
        my $entry = $self->{_ignore_cache}{$_[0]};
        return $entry && $now - ($entry->{ts} // 0) < $ttl;
    };
    my $channel_key = defined($sChannel) && $sChannel =~ /^[#&!+]/ ? lc($sChannel) : undef;
    my $key = defined($channel_key) ? "chan\x00$channel_key" : undef;
    my $drop_on_timeout = sub {
        $self->{logger}->log(1, 'isIgnored() public message dropped on ignore lock timeout')
            if $self->{logger};
        return 1;
    };
    if (defined($key) && !$fresh->('global') && !$fresh->($key)) {
        $dbh //= current_dbh($self);
        return 0 unless $dbh;
        if ($dbh->{AutoCommit}) {
            my ($global, $local, $timeout) = _read_ignore_pair($dbh, $sChannel);
            return $drop_on_timeout->() if $timeout;
            if ($global) {
                $self->{_ignore_cache}{global} = {ts => $now, masks => $global};
                $self->{_ignore_cache}{$key} = {ts => $now, masks => $local};
            }
        }
    }

    my $load_ignores = sub {
        my ($cache_key, $sql, @bind) = @_;

        my $cached = $self->{_ignore_cache}{$cache_key};
        if ($fresh->($cache_key)) {
            return $cached->{masks} || [];
        }

        my @masks;
        $dbh //= current_dbh($self);
        return [] unless $dbh;
        # Only undef means a public lock timeout. An empty list is a valid snapshot.
        my ($sth, $executed);
        local $@;
        my $ok = eval {
            $sth = $dbh->prepare($sql);
            $executed = $sth && $sth->execute(@bind);
            if ($executed) {
                while (my $ref = $sth->fetchrow_hashref()) {
                    push @masks, ($ref->{hostmask} // '');
                }
            }
            $executed && !($sth->can('err') && $sth->err);
        };
        unless ($ok) {
            my $exception = $@;
            if (defined($key) && $dbh->{AutoCommit} && _sql_lock_timed_out($dbh, $sth)) {
                eval { $sth->finish } if $sth;
                return undef;
            }
            die $exception if length $exception;
            $self->{logger}->log(1, "isIgnored() SQL Error : " . ($DBI::errstr // 'unknown') . " Query : " . $sql)
                unless $executed;
            $sth->finish if $sth;
            return [];
        }
        $sth->finish;

        $self->{_ignore_cache}{$cache_key} = {
            ts    => $now,
            masks => \@masks,
        };

        return \@masks;
    };

    my $global_masks = $load_ignores->(
        'global',
        'SELECT hostmask FROM IGNORES WHERE id_channel = 0'
    );

    return $drop_on_timeout->() unless defined $global_masks;

    # Auth expects a resolved user-like hash. Ignore masks have no account:
    # the sentinel ID prevents a hash-string lookup in USER for each message.
    for my $stored (@$global_masks) {
        my ($ok, $matched_mask) = $self->{auth}->hostmask_matches({ id_user => 0, hostmasks => $stored }, $message->prefix);

        if ($ok) {
            $self->{logger}->log(4,"isIgnored() (allchans/private) $matched_mask matches " . $message->prefix);
            my $chan_label = (defined($sChannel) && $sChannel =~ /^[#&!+]/) ? "$sChannel:" : "";
            $self->{logger}->log(1,"[IGNORED] " . $stored . " (allchans/private) " . $chan_label . "<$sNick> $sMsg");
            return 1;
        }
    }

    # mb132-B6: channel-scoped ignores are meaningful only for real IRC
    # channels. Private messages already use global ignores above. Avoid an
    # unnecessary CHANNEL join with undef/empty channel and avoid noisy warnings.
    return 0 unless defined($sChannel) && $sChannel =~ /^[#&!+]/;

    my $channel_masks = $load_ignores->(
        $key,
        'SELECT IGNORES.hostmask FROM IGNORES JOIN CHANNEL ON CHANNEL.id_channel = IGNORES.id_channel WHERE CHANNEL.name = ?',
        $sChannel
    );

    return $drop_on_timeout->() unless defined $channel_masks;
    for my $stored (@$channel_masks) {
        my ($ok, $matched_mask) = $self->{auth}->hostmask_matches({ id_user => 0, hostmasks => $stored }, $message->prefix);

        if ($ok) {
            $self->{logger}->log(4,"isIgnored() $matched_mask matches " . $message->prefix);
            $self->{logger}->log(1,"[IGNORED] " . $stored . " $sChannel:<$sNick> $sMsg");
            return 1;
        }
    }

    return 0;
}


# List ignores

# Get the current song from the radio stream

sub sethChannelsNicksEndOnChan {
	my ($self,$sChannel,$end) = @_;
	my %hChannelsNicksEnd;
	if (defined($self->{hChannelsNicksEnd})) {
		%hChannelsNicksEnd = %{$self->{hChannelsNicksEnd}};
	}
	$hChannelsNicksEnd{$sChannel} = $end;
	%{$self->{hChannelsNicksEnd}} = %hChannelsNicksEnd;
}


sub displayLeetString_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require a non-empty argument
    unless (@args && defined $args[0] && $args[0] ne '') {
        botNotice($self, $nick, "Syntax: leet <string>");
        return;
    }

    my $raw_text = join(' ', @args);

    # Safety: avoid flooding if someone pastes a book
    my $max_len = 300;
    if (length($raw_text) > $max_len) {
        $raw_text = substr($raw_text, 0, $max_len) . '...';
    }

    my $leet_text = leet($self, $raw_text);

    my $prefix = "l33t($nick) : ";

    if (defined $channel && $channel ne '') {
        # Called from a channel -> reply in channel
        botPrivmsg($self, $channel, $prefix . $leet_text);
    } else {
        # Called in private -> reply by notice
        botNotice($self, $nick, $prefix . $leet_text);
    }

    return 1;
}

# Reload the bot configuration file (rehash), restricted to Master-level users.
# Context-based version.

sub gethChannelsNicksOnChan {
	my ($self,$sChannel) = @_;
	return () unless defined($sChannel) && $sChannel ne '';
	my %hChannelsNicks;
	if (defined($self->{hChannelsNicks})) {
		%hChannelsNicks = %{$self->{hChannelsNicks}};
	}
	# Keep exact entries authoritative, but a PRIVMSG target may spell the
	# same channel with different letter case from its JOIN/NAMES snapshot.
	if (defined($hChannelsNicks{$sChannel})) {
		return ref($hChannelsNicks{$sChannel}) eq 'ARRAY'
			? @{$hChannelsNicks{$sChannel}} : ();
	}
	my $key = lc($sChannel);
	for my $stored (sort keys %hChannelsNicks) {
		return @{$hChannelsNicks{$stored}}
			if lc($stored) eq $key && ref($hChannelsNicks{$stored}) eq 'ARRAY';
	}
	return ();
}


sub mbEcho {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $chan = $ctx->channel;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $text = join(' ', @args);

    return unless length $text;

    botPrivmsg($self, $chan, $text);
}

# Context-based status (Master only)

sub getRandomNick {
	my ($self,$sChannel) = @_;
    # mb106-B1: guard contre canal inexistant ou liste vide
	my @tChannelNicks = gethChannelsNicksOnChan($self, $sChannel);
	return '' unless @tChannelNicks;
	my $sRandomNick = $tChannelNicks[rand @tChannelNicks];
	return $sRandomNick;
}


sub resolve_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    unless (@args && defined $args[0] && $args[0] ne '') {
        botNotice($self, $nick, "Syntax: resolve <hostname|IP>");
        return;
    }

    my $input = $args[0];
    $input =~ s/^\s+|\s+$//g;

    unless ($input ne '') {
        botNotice($self, $nick, "Syntax: resolve <hostname|IP>");
        return;
    }

    if (length($input) > 253) {
        botPrivmsg($self, $channel, "($nick) Invalid hostname/IP: input is too long");
        return;
    }

    my $mode;

    if ($input =~ /^\d{1,3}(?:\.\d{1,3}){3}$/) {
        my @octets = split /\./, $input;

        unless (@octets == 4 && !grep { $_ > 255 } @octets) {
            botPrivmsg($self, $channel, "($nick) Invalid IPv4 format: $input");
            return;
        }

        $mode = 'reverse';
    }
    else {
        unless ($input =~ /\A(?=.{1,253}\z)(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)*[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.?\z/) {
            botPrivmsg($self, $channel, "($nick) Invalid hostname: $input");
            return;
        }

        $mode = 'forward';
    }

    # MB311: both forward and reverse DNS are potentially blocking libc calls.
    # Run either lookup in a child and consume its pipe as soon as data arrives,
    # rather than blocking the IRC loop or waiting a fixed three seconds before
    # checking a lookup that may already have completed.
    my $resolver_code = q{
        use Socket;

        my ($mode, $value) = @ARGV;

        if ($mode eq 'reverse') {
            my $packed = inet_aton($value);
            my $host = $packed ? gethostbyaddr($packed, AF_INET) : undef;
            print defined($host) ? $host : '';
            exit 0;
        }

        my @answer = gethostbyname($value);
        if (@answer) {
            my %seen;
            my @ips = grep { !$seen{$_}++ }
                map { Socket::inet_ntoa($_) } @answer[4 .. $#answer];
            print join(',', @ips);
        }
    };

    my $child_pid = open(
        my $pipe,
        '-|',
        $^X,
        '-e',
        $resolver_code,
        $mode,
        $input,
    );

    unless (defined $child_pid) {
        botPrivmsg($self, $channel, "($nick) resolve: could not spawn lookup process");
        return;
    }

    my $loop = $self->getLoop;
    my $msg  = $ctx->message;

    my $state = {
        output       => '',
        pipe_eof     => 0,
        child_done   => 0,
        finalized    => 0,
        timed_out    => 0,
        wait_status  => undef,
        term_sent    => 0,
        kill_sent    => 0,
    };

    my ($stream, $timeout_timer, $kill_timer, $reap_timer);
    my ($finish, $schedule_reap);

    my $remove_timer = sub {
        my ($timer) = @_;
        return unless $timer;

        eval { $timer->stop };
        eval { $loop->remove($timer) };
    };

    $finish = sub {
        return if $state->{finalized};
        return unless $state->{child_done};
        return unless $state->{pipe_eof} || $state->{timed_out};

        $state->{finalized} = 1;

        $remove_timer->($timeout_timer);
        $remove_timer->($kill_timer);
        $remove_timer->($reap_timer);

        eval { $loop->remove($stream) } if $stream;
        eval { close $pipe };

        my $reply;

        if ($state->{timed_out}) {
            $reply = "($nick) DNS lookup timed out for: $input";
        }
        else {
            my $status = $state->{wait_status} // 0;
            my $signal = $status & 127;
            my $exit   = ($status >> 8) & 255;

            if ($signal || $exit != 0) {
                $reply = "($nick) DNS lookup failed for: $input";
            }
            elsif ($mode eq 'reverse') {
                my $host = $state->{output} // '';
                $host =~ s/[\r\n]+\z//;
                $host =~ s/^\s+|\s+$//g;

                $reply = length($host)
                    ? "($nick) $input => $host"
                    : "($nick) No reverse DNS entry for $input";
            }
            else {
                my %seen;
                my @ips = grep {
                    /^\d{1,3}(?:\.\d{1,3}){3}\z/ && !$seen{$_}++
                } split /,/, ($state->{output} // '');

                $reply = @ips
                    ? "($nick) $input => " . join(', ', @ips)
                    : "($nick) Hostname could not be resolved: $input";
            }
        }

        botPrivmsg($self, $channel, $reply);
        eval { logBot($self, $msg, $channel, "resolve", $input) };

        # Break lexical callback cycles once the request is complete.
        $finish        = undef;
        $schedule_reap = undef;
    };

    $schedule_reap = sub {
        return if $state->{finalized} || $state->{child_done};
        return if $reap_timer;

        $reap_timer = IO::Async::Timer::Countdown->new(
            delay     => 0.05,
            on_expire => sub {
                my $expired = $reap_timer;
                $reap_timer = undef;
                $remove_timer->($expired);

                return if $state->{finalized};

                my $waited = waitpid($child_pid, WNOHANG);

                if ($waited == $child_pid) {
                    $state->{wait_status} = $?;
                    $state->{child_done}  = 1;
                    $finish->();
                    return;
                }

                if ($waited == -1) {
                    # The child was already collected elsewhere. Preserve any
                    # pipe output and finish without treating this as success
                    # or failure solely from an unavailable wait status.
                    $state->{wait_status} = 0;
                    $state->{child_done}  = 1;
                    $finish->();
                    return;
                }

                $schedule_reap->();
            },
        );

        $loop->add($reap_timer);
        $reap_timer->start;
    };

    $timeout_timer = IO::Async::Timer::Countdown->new(
        delay     => 3,
        on_expire => sub {
            return if $state->{finalized};

            $state->{timed_out} = 1;

            unless ($state->{term_sent}) {
                kill 'TERM', $child_pid;
                $state->{term_sent} = 1;
            }

            $schedule_reap->();

            $kill_timer = IO::Async::Timer::Countdown->new(
                delay     => 0.2,
                on_expire => sub {
                    return if $state->{finalized} || $state->{child_done};

                    my $waited = waitpid($child_pid, WNOHANG);

                    if ($waited == $child_pid) {
                        $state->{wait_status} = $?;
                        $state->{child_done}  = 1;
                        $finish->();
                        return;
                    }

                    if ($waited == -1) {
                        $state->{wait_status} = 0;
                        $state->{child_done}  = 1;
                        $finish->();
                        return;
                    }

                    unless ($state->{kill_sent}) {
                        kill 'KILL', $child_pid;
                        $state->{kill_sent} = 1;
                    }

                    $schedule_reap->();
                },
            );

            $loop->add($kill_timer);
            $kill_timer->start;
        },
    );

    $loop->add($timeout_timer);
    $timeout_timer->start;

    $stream = IO::Async::Stream->new(
        read_handle => $pipe,
        # MB900: EOF must not close a Perl '-|' pipe before async reaping.
        close_on_read_eof => 0,
        on_read     => sub {
            my ($io, $buffref, $eof) = @_;

            if (length $$buffref) {
                my $remaining = 4096 - length($state->{output});

                if ($remaining > 0) {
                    $state->{output} .= substr($$buffref, 0, $remaining);
                }

                $$buffref = '';
            }

            if ($eof && !$state->{pipe_eof}++) {
                eval { $loop->remove($io) };
                $schedule_reap->();
            }

            return 0;
        },
    );

    $loop->add($stream);

    return 1;
}

# set tmdb_lang for a channel (Administrator+ or channel owner)

sub _tz_exists {
    my ($self, $tz) = @_;

    return undef unless defined($tz) && $tz ne '';

    my $sql = "SELECT tz FROM TIMEZONE WHERE tz = ?";
    my $dbh = current_dbh($self) or return undef;
    my $sth = $dbh->prepare($sql);

    unless ($sth) {
        $self->{logger}->log(1, "_tz_exists() SQL prepare error: $DBI::errstr Query: $sql")
            if $self->{logger};
        return undef;
    }

    unless ($sth->execute($tz)) {
        $self->{logger}->log(1, "_tz_exists() SQL execute error: $DBI::errstr Query: $sql")
            if $self->{logger};
        $sth->finish;
        return undef;
    }

    my $ref = $sth->fetchrow_hashref();
    $sth->finish;

    return $ref;
}


# verify <nick> checks a live IRC user by hostmask.
sub userVerifyNick_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # NOTE: original code had no auth/level restriction, so we keep it open.
    # If you later want to restrict it, add: $ctx->require_level('Administrator') or return;

    unless (defined $args[0] && $args[0] ne '') {
        botNotice($self, $nick, "Syntax: verify <nick>");
        return;
    }

    start_user_whois($ctx, 'userVerifyNick', $args[0]);
    return;
}

# /nicklist [#channel]
# Shows the list of known users on a specific channel from memory (hChannelsNicks)
# Requires: authenticated + Administrator+

sub sethChannelNicks {
	my ($self,$phChannelsNicks) = @_;
	%{$self->{hChannelsNicks}} = %$phChannelsNicks;
}


sub getLevel {
    my ($self, $sLevel) = @_;

    return undef unless defined($sLevel) && $sLevel ne '';

    my $sQuery = "SELECT level FROM USER_LEVEL WHERE description = ?";
    my $dbh = current_dbh($self) or return undef;
    my $sth = $dbh->prepare($sQuery);

    unless ($sth) {
        $self->{logger}->log(1, "getLevel() SQL prepare error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        return undef;
    }

    unless ($sth->execute($sLevel)) {
        $self->{logger}->log(1, "getLevel() SQL execute error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        $sth->finish;
        return undef;
    }

    my $level;
    if (my $ref = $sth->fetchrow_hashref()) {
        $level = $ref->{level};
    }

    $sth->finish;
    return $level;
}


# Get user info by matching hostmask (for WHOIS response)
# ---------------------------------------------------------------------------
# get_user_from_whois($hostmask, [\$complete]) returns a user or undef.
# Only a completed scan can distinguish an unknown mask from a failed read.
# Keep the selected account and subsequent command on the same connection.
# ---------------------------------------------------------------------------
sub get_user_from_whois {
    my ($self, $whois_hostmask, $complete, $actor) = @_;
    $$complete = 0 if $complete;
    return undef unless defined $whois_hostmask && $whois_hostmask ne '';
    my $dbh = current_dbh($self) or return undef;

    require Mediabot::User;
    require Mediabot::Auth;
    $self->{auth} ||= Mediabot::Auth->new(
        dbh     => $dbh,
        logger  => $self->{logger},
        bot     => $self,
        metrics => $self->{metrics},
    );

    my $sql = q{
        SELECT u.id_user, u.nickname, u.id_user_level, u.auth, u.info1, u.info2,
            ul.level, ul.description AS level_desc,
            GROUP_CONCAT(uh.hostmask ORDER BY uh.id_user_hostmask SEPARATOR ',') AS hostmasks
        FROM USER u
        LEFT JOIN USER_HOSTMASK uh ON uh.id_user = u.id_user
        LEFT JOIN USER_LEVEL ul ON ul.id_user_level = u.id_user_level
        GROUP BY u.id_user, u.nickname, u.id_user_level, u.auth, u.info1, u.info2,
                 ul.level, ul.description
        ORDER BY u.id_user
    };

    my ($sth, $best);
    my $best_score = -1;
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die 'prepare';
        $sth->execute or die 'execute';
        while (my $row = $sth->fetchrow_hashref) {
            # The existing account scan already includes the caller's live role.
            if ($actor && ($row->{id_user} // '') eq $actor->{uid}
                && ($row->{nickname} // '') eq $actor->{handle} && ($row->{auth} // '') eq '1'
                && ($row->{level_desc} // '') =~ /\A(?:Administrator|Master|Owner)\z/i) {
                $actor->{authorized} = 1;
            }
            my ($matches, undef, undef, $score) =
                $self->{auth}->hostmask_matches($row, $whois_hostmask);
            next unless $matches && $score > $best_score;
            $best = { %$row };
            $best_score = $score;
        }
        # A later row may be a more specific match. Check before finish.
        die 'fetch' if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, 'get_user_from_whois() account lookup failed') if $self->{logger};
        return undef;
    }
    $$complete = 1 if $complete;
    return undef unless $best;

    my $user = Mediabot::User->new({
        id_user       => $best->{id_user},
        nickname      => $best->{nickname},
        username      => $best->{nickname},
        hostmasks     => $best->{hostmasks},
        info1         => $best->{info1},
        info2         => $best->{info2},
        id_user_level => $best->{id_user_level},
        auth          => $self->{auth}{expired_uids}{$best->{id_user}} ? 0 : $best->{auth},
        dbh           => $dbh,
    });
    $user->{level}      = $best->{level};
    $user->{level_desc} = $best->{level_desc};
    return $user;
}

# Bind the matched identity. A successful zero-row execute ("0E0") does
# not confirm this write. Never replay a write after losing its reply.
sub _whois_authenticate {
    my ($user, $actor) = @_;
    my $sth;
    my $ok = eval {
        $sth = $user->{dbh}->prepare(q{
            UPDATE USER AS target
            JOIN USER AS actor ON actor.id_user <> target.id_user
            JOIN USER_LEVEL AS ul ON ul.id_user_level=actor.id_user_level
            SET target.auth=1
            WHERE target.id_user=? AND target.nickname=? AND target.auth=0
              AND actor.id_user=? AND actor.nickname=? AND actor.auth=1
              AND ul.description IN ('Administrator','Master','Owner')
        }) or die 'prepare';
        $sth->execute($user->id, $user->nickname, $actor->{uid}, $actor->{handle}) or die 'execute';
        my $count = $sth->rows;
        defined($count) && $count == 1 && !$sth->err;
    };
    eval { $sth->finish } if $sth;
    return $ok;
}

# Direct lookups bind a handle and channel. WHOIS must also match the ID
# selected by the hostmask scan on this connection, even after a rename.
# Return all notices together, or undef if the read could not be confirmed.
sub channel_access_notices {
    my ($dbh, $channel, $handle, @id) = @_;
    return undef unless $dbh;
    return undef if @id && (@id != 1 || !defined $id[0] || !length $id[0]);

    my $sql = q{
        SELECT uc.level, uc.automode, uc.greet
        FROM USER_CHANNEL uc
        JOIN USER u ON u.id_user = uc.id_user
        JOIN CHANNEL c ON c.id_channel = uc.id_channel
        WHERE } . (@id ? 'uc.id_user = ? AND ' : '') . 'u.nickname = ? AND c.name = ?';

    my ($sth, $row);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die 'prepare';
        $sth->execute(@id, $handle, $channel) or die 'execute';
        $row = $sth->fetchrow_hashref;
        die 'fetch' if $sth->err;
        die 'incomplete row' if $row && (!defined $row->{level}
            || !exists $row->{automode} || !exists $row->{greet});
        1;
    };
    eval { $sth->finish } if $sth;
    return undef unless $ok;
    return ['No Match!'] unless $row && $row->{level};

    return [
        "USER: $handle ACCESS: $row->{level}",
        "CHANNEL: $channel -- Automode: " . ($row->{automode} // 'None'),
        'GREET MESSAGE: ' . ($row->{greet} // 'None'),
    ];
}

# Only these commands own the user lookup. Other WHOIS consumers (including
# Partyline and whereis) have different callers and completion rules.
my %user_whois_commands = (
    userAuthNick      => 'auth',
    userVerifyNick    => 'verify',
    userAccessChannel => 'access',
);

sub start_user_whois {
    my ($ctx, $route, $target, $channel) = @_;
    my $self = $ctx->bot;
    my $command = $user_whois_commands{$route} or return;
    my $actor;
    if ($route eq 'userAuthNick') {
        my $user = $ctx->user;
        my $session = $self->{auth} && $self->{auth}{sessions}{lc $ctx->nick};
        my $mask = eval { $ctx->message->prefix };
        unless ($session && $session->{auth} && $user && length($mask // '')
            && ($session->{hostmask} // '') eq $mask
            && ($session->{id_user} // '') eq $user->id
            && ($session->{nickname} // '') eq $user->nickname) {
            $self->botNotice($ctx->nick, 'auth: active administrator session required.');
            return;
        }
        $actor = { uid => $user->id, handle => $user->nickname,
            proof => ($session->{whois_proof} ||= {}) };
    }
    my $request = $self->{WHOIS_VARS} = {
        ($actor ? (actor => $actor) : ()),
        nick     => $target,
        sub      => $route,
        caller   => $ctx->nick,
        channel  => $channel,
        message  => $ctx->message,
        deadline => clock_gettime(CLOCK_MONOTONIC) + 30,
    };
    $self->{logger}->log(4, "Triggering WHOIS on $target for $request->{caller} via $command");
    unless (eval { $self->{irc}->send_message('WHOIS', undef, $target); 1 }) {
        # A synchronous send exception must not leave an actionable request.
        %$request = ();
        $self->botNotice($ctx->nick, "$command: WHOIS unavailable.");
    }
    return;
}

sub _pending_user_whois {
    my ($self) = @_;
    my $request = $self->getWhoisVar;
    return unless ref($request) eq 'HASH' && $user_whois_commands{$request->{sub} // ''};
    return $request;
}

# The five-second heartbeat also handles servers that send no terminal
# numeric. Drop old callers silently when a connection ends or is replaced.
sub expire_user_whois {
    my ($self, $connected) = @_;
    my $request = _pending_user_whois($self) or return;
    return if $connected && (!defined $request->{deadline}
        || clock_gettime(CLOCK_MONOTONIC) < $request->{deadline});

    my ($route, $caller, $target) = @$request{qw(sub caller nick)};
    %$request = ();
    if ($connected && defined($caller) && length($caller)) {
        $self->botNotice($caller, "$user_whois_commands{$route}: WHOIS timed out for $target.");
    }
    return 1;
}

# Claim a matching reply before sending a notice or running SQL. Compare both
# the addressee and the target with the server's advertised nick mapping.
sub take_user_whois {
    my ($self, $irc, $recipient, $target) = @_;
    my $request = _pending_user_whois($self) or return;
    return unless ref($irc) && ref($self->{irc}) && refaddr($irc) == refaddr($self->{irc});
    return unless $irc->is_connected && length($recipient // '') && length($target // '');
    # The runtime also handles removal of CASEMAPPING on the current link.
    my $mapping = $self->{wit_runtime_state}
        ? $self->{wit_runtime_state}->casemapping : lc($irc->isupport('CASEMAPPING') // 'ascii');
    return unless fold_irc($recipient, $mapping) eq fold_irc($irc->nick, $mapping)
        && fold_irc($target, $mapping) eq fold_irc($request->{nick}, $mapping);
    # A reply may arrive after the deadline but before the next tick.
    return if expire_user_whois($self, 1);
    my %copy = %$request;
    %$request = ();
    return \%copy;
}

sub end_user_whois {
    my ($self, $irc, $recipient, $target, $code) = @_;
    my $request = take_user_whois($self, $irc, $recipient, $target) or return;
    my $caller = $request->{caller};
    return 1 unless defined($caller) && length($caller);
    my $command = $user_whois_commands{$request->{sub}};
    my $reason = $code == 401 ? "$target is not online." : "WHOIS returned no user information for $target.";
    $self->botNotice($caller, "$command: $reason");
    return 1;
}

sub handle_user_whois {
    my ($self, $request, $target, $mask) = @_;
    my $caller = $request->{caller};
    return unless defined($caller) && length($caller);
    my $action = $request->{sub};
    my $access = $action eq 'userAccessChannel';
    my $auth = $action eq 'userAuthNick';
    my $command = $user_whois_commands{$action} or return;

    my $actor;
    if ($auth) {
        $actor = $request->{actor};
        my $session = $self->{auth} && $self->{auth}{sessions}{lc $caller};
        # Do not send account information to a reused nickname.
        return unless $session && $session->{auth} && $actor && ref($actor->{proof})
            && ref($session->{whois_proof}) && refaddr($session->{whois_proof}) == refaddr($actor->{proof})
            && ($session->{id_user} // '') eq $actor->{uid};
        delete $actor->{authorized};
    }
    my $complete;
    my $user = $self->get_user_from_whois($mask, \$complete, $actor);
    unless ($complete) {
        $self->botNotice($caller, "$command: database unavailable.");
        return;
    }

    if ($auth && !$actor->{authorized}) {
        $self->botNotice($caller, 'auth: administrator access no longer confirmed.');
        return;
    }
    my @notices;
    if (!$user) {
        push @notices, $access ? 'No Match!' : "$target is not a known user with this hostmask : $mask";
    }
    elsif ($access) {
        my $lines = channel_access_notices(
            $user->{dbh}, $request->{channel}, $user->nickname, $user->id
        );
        unless ($lines) {
            $self->{logger}->log(1, 'WHOIS access lookup failed');
            $self->botNotice($caller, 'access: database unavailable.');
            return;
        }
        push @notices, @$lines;
    }
    else {
        my $account = $user->nickname . ' (' . ($user->{level_desc} // 'Unknown') . ')';
        if ($user->is_authenticated) {
            my $state = $auth ? 'already authenticated' : 'authenticated';
            push @notices, "$target is $state as $account";
        }
        elsif (!$auth) {
            push @notices, "$target is not authenticated. User $account";
        }
        else {
            # The target may never speak before disconnect. Remember the UID
            # even if the acknowledgement is lost after a committed update.
            $self->{auth}{whois_auth_uids}{$user->id} = 1 if $self->{auth};
            my $confirmed = _whois_authenticate($user, $actor);
            # A lost acknowledgement can follow a committed update.
            clear_user_cache($self, "$target!$mask");
            unless ($confirmed) {
                $self->{logger}->log(1, 'WHOIS authentication update not confirmed');
                $self->botNotice($caller, "Authentication not confirmed. Use verify $target.");
                return;
            }
            delete $self->{auth}{expired_uids}{$user->id} if $self->{auth};
            push @notices, "$target has been authenticated. User $account";
        }
    }

    $self->botNotice($caller, $_) for @notices;
    my @args = $access ? ($request->{channel}, "=$target") : ($target);
    eval { $self->logBot($request->{message}, undef, $command, @args); 1 }
        or $self->{logger}->log(1, "WHOIS $command audit failed");
    return;
}

sub getNickInfoWhois {
    my ($self, $sWhoisHostmask) = @_;

    my $iMatchingUserId        = undef;
    my $iMatchingUserLevel     = undef;
    my $iMatchingUserLevelDesc = undef;
    my $iMatchingUserAuth      = undef;
    my $sMatchingUserHandle    = undef;
    my $sMatchingUserPasswd    = undef; # legacy return slot, intentionally not populated
    my $sMatchingUserInfo1     = undef;
    my $sMatchingUserInfo2     = undef;

    require Mediabot::Auth;
    my $dbh = current_dbh($self) or return (undef, undef, undef, undef, undef, undef, undef, undef);
    $self->{auth} ||= Mediabot::Auth->new(
        dbh     => $dbh,
        logger  => $self->{logger},
        bot     => $self,            # mb372-B1: allow logout to invalidate bot caches
        metrics => $self->{metrics}, # mb362-B1: preserve Auth gauge on lazy init
    );

    my $sCheckQuery = q{
        SELECT
            u.id_user,
            u.nickname,
            u.id_user_level,
            u.auth,
            u.info1,
            u.info2,
            GROUP_CONCAT(uh.hostmask ORDER BY uh.id_user_hostmask SEPARATOR ',') AS hostmasks
        FROM USER u
        LEFT JOIN USER_HOSTMASK uh ON uh.id_user = u.id_user
        GROUP BY
            u.id_user,
            u.nickname,
            u.id_user_level,
            u.auth,
            u.info1,
            u.info2
        ORDER BY u.id_user
    };

    my $sth = $dbh->prepare($sCheckQuery);

    unless ($sth) {
        $self->{logger}->log(1, "getNickInfoWhois() SQL prepare error : " . $DBI::errstr . " Query : " . $sCheckQuery)
            if $self->{logger};
        return (undef, undef, undef, undef, undef, undef, undef, undef);
    }

    unless ($sth->execute) {
        $self->{logger}->log(1, "getNickInfoWhois() SQL execute error : " . $DBI::errstr . " Query : " . $sCheckQuery)
            if $self->{logger};
        $sth->finish;
        return (undef, undef, undef, undef, undef, undef, undef, undef);
    }
    else {
        my $best_ref;
        my $best_mask;
        my $best_score = -1;

        while (my $ref = $sth->fetchrow_hashref()) {
            my ($ok, $matched_mask, undef, $score) = $self->{auth}->hostmask_matches($ref, $sWhoisHostmask);
            next unless $ok;

            if ($score > $best_score) {
                $best_ref   = { %$ref };
                $best_mask  = $matched_mask;
                $best_score = $score;
            }
        }

        if ($best_ref) {
            $self->{logger}->log(
                4,
                "getNickInfoWhois() matched hostmask '$sWhoisHostmask' with stored mask '$best_mask' for nick '$best_ref->{nickname}' score=$best_score"
            );

            $sMatchingUserHandle = $best_ref->{nickname};
            $iMatchingUserId     = $best_ref->{id_user};
            $iMatchingUserAuth   = $best_ref->{auth};
            $sMatchingUserInfo1  = $best_ref->{info1} if defined $best_ref->{info1};
            $sMatchingUserInfo2  = $best_ref->{info2} if defined $best_ref->{info2};

            my $iMatchingUserLevelId = $best_ref->{id_user_level};
            my $sGetLevelQuery = "SELECT level, description FROM USER_LEVEL WHERE id_user_level = ?";
            my $sth2 = $dbh->prepare($sGetLevelQuery);

            unless ($sth2) {
                $self->{logger}->log(1, "getNickInfoWhois() level SQL prepare error : " . $DBI::errstr . " Query : " . $sGetLevelQuery)
                    if $self->{logger};
            }
            elsif ($sth2->execute($iMatchingUserLevelId)) {
                while (my $ref2 = $sth2->fetchrow_hashref()) {
                    $iMatchingUserLevel     = $ref2->{level};
                    $iMatchingUserLevelDesc = $ref2->{description};
                }
                $sth2->finish;
            }
            else {
                $self->{logger}->log(1, "getNickInfoWhois() level SQL execute error : " . $DBI::errstr . " Query : " . $sGetLevelQuery)
                    if $self->{logger};
                $sth2->finish;
            }
        }
    }

    $sth->finish;

    if (defined($iMatchingUserId)) {
        $self->{logger}->log(4, "getNickInfoWhois() iMatchingUserId : $iMatchingUserId");
    }
    else {
        $self->{logger}->log(4, "getNickInfoWhois() iMatchingUserId is undefined with this host : " . $sWhoisHostmask);
        return (undef, undef, undef, undef, undef, undef, undef, undef);
    }

    if (defined($iMatchingUserLevel)) {
        $self->{logger}->log(4, "getNickInfoWhois() iMatchingUserLevel : $iMatchingUserLevel");
    }
    if (defined($iMatchingUserLevelDesc)) {
        $self->{logger}->log(4, "getNickInfoWhois() iMatchingUserLevelDesc : $iMatchingUserLevelDesc");
    }
    if (defined($iMatchingUserAuth)) {
        $self->{logger}->log(4, "getNickInfoWhois() iMatchingUserAuth : $iMatchingUserAuth");
    }
    if (defined($sMatchingUserHandle)) {
        $self->{logger}->log(4, "getNickInfoWhois() sMatchingUserHandle : $sMatchingUserHandle");
    }
    if (defined($sMatchingUserInfo1)) {
        $self->{logger}->log(4, "getNickInfoWhois() sMatchingUserInfo1 : $sMatchingUserInfo1");
    }
    if (defined($sMatchingUserInfo2)) {
        $self->{logger}->log(4, "getNickInfoWhois() sMatchingUserInfo2 : $sMatchingUserInfo2");
    }

    return (
        $iMatchingUserId,
        $iMatchingUserLevel,
        $iMatchingUserLevelDesc,
        $iMatchingUserAuth,
        $sMatchingUserHandle,
        $sMatchingUserPasswd,
        $sMatchingUserInfo1,
        $sMatchingUserInfo2
    );
}

# auth => sub { userAuthNick_ctx($ctx) },

# /auth <nick> — Triggers a WHOIS to identify if a user is known/authenticated

sub channelNicksRemove {
    my ($self, $channel, $nick) = @_;
    return unless defined($channel) && length($channel) && defined($nick) && length($nick);
    my ($channel_key, $nick_key) = (lc($channel), lc($nick));
    # PART/KICK/QUIT may spell the target differently from NAMES. Remove it
    # from every matching list, including chunks awaiting end-of-NAMES.
    for my $lists (@{$self}{qw(hChannelsNicks hChannelsNicksTmp)}) {
        next unless ref($lists) eq 'HASH';
        for my $stored (keys %$lists) {
            next unless lc($stored) eq $channel_key && ref($lists->{$stored}) eq 'ARRAY';
            @{$lists->{$stored}} = grep { !defined($_) || lc($_) ne $nick_key } @{$lists->{$stored}};
        }
    }
    return;
}


# Country lookup has one implementation; retain both historical entry points.
sub whereis {
    require Mediabot::External::Country;
    return Mediabot::External::Country::whereis(@_);
}

sub whereis_async {
    require Mediabot::External::Country;
    return Mediabot::External::Country::whereis_async(@_);
}
# whereis <nick>
# Triggers a WHOIS and lets the WHOIS handler call whereis() on the hostname/IP.

1;
