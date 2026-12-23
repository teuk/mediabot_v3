package Mediabot::ChannelCommands;

# =============================================================================
# Mediabot::ChannelCommands — Channel management commands and helpers
#
# Provides all channel-related commands:
#   channel info/set/join/part/list, user op/deop/kick/voice,
#   badwords, antiflood, chanlog, topic, TMDB language, etc.
#
# External dependencies (botNotice, botPrivmsg, logBot, checkUserChannelLevel,
# noticeConsoleChan, etc.) remain in Mediabot.pm.
# =============================================================================

use strict;
use warnings;

use utf8;   # mb621-B1: les litteraux de ce fichier sont des CARACTERES.
            # Sans cela ils sont des OCTETS, et interpoler une variable
            # venue d'IRC (mediabot.pl decode les messages entrants) fait
            # basculer toute la chaine : les octets sont relus en latin-1
            # puis re-encodes a l'envoi -> mojibake (« humeur Ã©lectrique »).

use Exporter 'import';
use List::Util qw(min);
use Scalar::Util qw(refaddr weaken);
use Mediabot::Helpers;
use Mediabot::IRC::CaseMapping qw(fold_irc);
use Mediabot::Channel::FloodRules ();
use Mediabot::Channel::Registration ();
use Mediabot::Channel::Flags ();
use Mediabot::Channel::Badwords ();
use Mediabot::IRC::Target ();
use Mediabot::IRC::DeliveryContext ();
use Mediabot::DynamicTemplate qw(normalize_name);
use Mediabot::IRC::TextBudget qw(_irc_wire_bytes _split_text_for_irc);

our @EXPORT = qw(
    getChannel
    getIdChannel
    get_channel_by_name
    getChannelById
    channelList_ctx
    registerChannel
    sayChannel_ctx
    actChannel_ctx
    mbChangeNick_ctx
    addChannel_ctx
    channelSetSyntax_ctx
    channelSet_ctx
    getIdChansetList
    getIdChannelSet
    purgeChannel_ctx
    channelPart_ctx
    channelJoin_ctx
    channelAddUser_ctx
    channelDelUser_ctx
    userOpChannel_ctx
    userDeopChannel_ctx
    userInviteChannel_ctx
    userVoiceChannel_ctx
    userDevoiceChannel_ctx
    userKickChannel_ctx
    channelBan_ctx
    channelKickBan_ctx
    channelUnban_ctx
    channelBans_ctx
    userTopicChannel
    userShowcommandsChannel_ctx
    userChannelInfo_ctx
    channelStatLines_ctx
    mbDbChangeCategoryCommand_ctx
    mbDbCheckHostnameNickChan_ctx
    userAccessChannel_ctx
    channelNickList_ctx
    randomChannelNick_ctx
    channelAddBadword_ctx
    channelRemBadword_ctx
    setChannelAntiFloodParams_ctx
    getChannelOwner
    userTopicChannel_ctx
    mbChannelLog_ctx
    setTMDBLangChannel_ctx
    getTMDBLangChannel
);

sub _valid_iana_timezone {
    my ($timezone) = @_;
    return 0 unless defined($timezone) && !ref($timezone)
        && $timezone ne '' && length($timezone) <= 64;
    my $valid = eval {
        require DateTime::TimeZone;
        DateTime::TimeZone->is_valid_name($timezone) ? 1 : 0;
    };
    return $valid ? 1 : 0 if defined $valid;
    return 1 if $timezone eq 'UTC';
    return 0 unless $timezone =~ m{\A[A-Za-z][A-Za-z0-9._+-]*/[A-Za-z0-9._+/-]+\z}
        && $timezone !~ m{(?:\A|/)\.\.?(/|\z)};
    return -f "/usr/share/zoneinfo/$timezone" ? 1 : 0;
}

sub getChannel {
    my ($self, $chan_name) = @_;
    return $self->{channels}{lc $chan_name};
}

# Get PID file path from configuration
sub getIdChannel {
    my ($self, $sChannel) = @_;
 $self->{logger}->log(1, " getIdChannel() is deprecated. Use channel object instead.");
    return $self->{channels}{lc $sChannel} ? $self->{channels}{lc $sChannel}->get_id : undef;
}

# Let interactive commands report a failed connection check privately.
sub _channel_command_dbh {
    my ($self, $nick) = @_;
    my $dbh = Mediabot::Helpers::current_dbh($self);
    botNotice($self, $nick, 'Database unavailable.') unless $dbh;
    return $dbh;
}

sub get_channel_by_name {
    my ($self, $name) = @_;

    return undef unless defined($name) && $name ne '';

    my $sql = "SELECT id_channel, timezone FROM CHANNEL WHERE name = ?";
    my $dbh = Mediabot::Helpers::current_dbh($self) or return undef;
    my $sth = $dbh->prepare($sql);

    unless ($sth) {
        $self->{logger}->log(1, "get_channel_by_name() SQL prepare error: $DBI::errstr Query: $sql")
            if $self->{logger};
        return undef;
    }

    unless ($sth && $sth->execute($name)) {
        $self->{logger}->log(1, "get_channel_by_name() SQL execute error: $DBI::errstr Query: $sql")
            if $self->{logger};
        $sth->finish if $sth;
        return undef;
    }

    my $ref = $sth->fetchrow_hashref;
    $sth->finish;

    if ($ref) {
        require Mediabot::Channel;
        return Mediabot::Channel->new({
            db     => $self->{db},
            dbh    => $dbh,
            logger => $self->{logger},
            id     => $ref->{id_channel},
            name   => $name,
            timezone => $ref->{timezone},
            irc    => $self->{irc},
        });
    }

    return undef;
}


# Get channel object by id
sub getChannelById {
	my ($self, $id_channel) = @_;
	foreach my $chan_name (keys %{ $self->{channels} }) {
		my $chan = $self->{channels}{lc $chan_name};
		return $chan if $chan->{id} == $id_channel;
	}
	return undef;
}


# Get console channel from description
sub channelList_ctx {
    my ($ctx) = @_;

    return unless $ctx->require_level('Master');

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        $self->{logger}->log(1, "channelList_ctx() no database handle")
            if $self->{logger};
        botNotice($self, $nick, "Internal error (DB unavailable).");
        return;
    }

    # BB2: also fetch active chansets for each channel
    my $sql = q{
        SELECT
            C.name AS name,
            COUNT(DISTINCT UC.id_user) AS nbUsers,
            GROUP_CONCAT(DISTINCT CL.chanset ORDER BY CL.chanset SEPARATOR ',') AS chansets
        FROM CHANNEL C
        LEFT JOIN USER_CHANNEL UC ON UC.id_channel = C.id_channel
        LEFT JOIN CHANNEL_SET CS ON CS.id_channel = C.id_channel
        LEFT JOIN CHANSET_LIST CL ON CL.id_chanset_list = CS.id_chanset_list
        GROUP BY C.id_channel, C.name, C.creation_date
        ORDER BY C.creation_date
    };

    my $sth;
    my @items;
    my $phase = 'prepare';
    my $read_ok = eval {
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $phase = 'execute';
        $sth->execute() or die "execute failed\n";

        $phase = 'fetch';
        while (my $ref = $sth->fetchrow_hashref()) {
            my $name    = $ref->{name}    // next;
            my $nbUsers = $ref->{nbUsers} // 0;

            my $csets = $ref->{chansets} // '';
            my $cset_str = $csets ne '' ? "+$csets" : '';
            $cset_str =~ s/,/,+/g if $cset_str;  # +foo,+bar
            push @items, $cset_str ne '' ? "$name($nbUsers)[$cset_str]" : "$name($nbUsers)";
        }
        # DBI can return undef for both EOF and an error. Check before finish.
        die "fetch failed\n" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($read_ok) {
        $self->{logger}->log(1, "channelList_ctx() SQL $phase error")
            if $self->{logger};
        botNotice($self, $nick, "Internal error (query failed).");
        return;
    }

    unless (@items) {
        botNotice($self, $nick, "No channel registered.");
        logBot($self, $ctx->message, undef, "chanlist");
        return 1;
    }

    my $count = scalar(@items);
    botNotice($self, $nick, "Registered channels: $count result(s)");

    my $per_line = 8;
    # Pack entries before numbering: truncating a fixed eight-channel slice
    # discarded its tail. Measure wire bytes for both decoded and raw UTF-8.
    my $page_bound = $count;
    my @pages;
    while (1) {
        my $label_bytes = length(sprintf('chanlist[%02d/%02d]: ', $page_bound, $page_bound));
        my $body_budget = 360 - $label_bytes;
        @pages = ();
        my @chunk;
        for my $entry (@items) {
            if (@chunk && (@chunk >= $per_line
                    || _irc_wire_bytes(join(' ', @chunk, $entry)) > $body_budget)) {
                push @pages, join(' ', @chunk);
                @chunk = ();
            }
            if (_irc_wire_bytes($entry) > $body_budget) {
                # Preserve even a single channel with a long chanset list.
                push @pages, _split_text_for_irc($entry, $body_budget);
            } else {
                push @chunk, $entry;
            }
        }
        push @pages, join(' ', @chunk) if @chunk;
        # Continuations can outnumber channels. Repack only when their page
        # count needs more digits than the label space already reserved.
        $page_bound = scalar @pages;
        last if length(sprintf('chanlist[%02d/%02d]: ', $page_bound, $page_bound)) <= $label_bytes;
    }
    my $total_pages = scalar @pages;
    my $page = 1;
    for my $body (@pages) {
        my $line = sprintf("chanlist[%02d/%02d]: %s", $page, $total_pages, $body);
        botNotice($self, $nick, $line);
        $page++;
    }

    logBot($self, $ctx->message, undef, "chanlist");
    return 1;
}


# versionCheck() - sends version info in channel and alerts if update is available
sub registerChannel {
    my ($self, $message, $nick, $cid, $uid, $console, $owner) = @_;
    my $dbh = Mediabot::Helpers::current_dbh($self);
    return 0 unless $dbh && $dbh->{AutoCommit};
    my ($sth, $count);
    my $ok = eval {
        my $sql = 'INSERT INTO USER_CHANNEL (id_user,id_channel,level) VALUES (?,?,500)';
        my @bind = ($uid, $cid);
        if (defined $console || defined $owner) {
            # Never grant from a stale console cache or a replaced account.
            $sql = q{
                INSERT INTO USER_CHANNEL (id_user,id_channel,level)
                SELECT u.id_user,c.id_channel,500 FROM USER u JOIN CHANNEL c ON c.id_channel=?
                 WHERE c.name=? AND c.description='console'
                   AND u.id_user=? AND u.nickname=? AND u.id_user_level=1
            };
            @bind = ($cid, $console, $uid, $owner);
        }
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $count = $sth->execute(@bind);
        defined($count) && "$count" eq '1' && !$sth->err;
    };
    my $finished = $sth && eval { $sth->finish };
    return 0 unless $ok && $finished;
    delete $self->{_uchan_level_cache}{"$uid\x00" . lc($console)} if defined $console;
    logBot($self, $message, undef, "registerChannel", "$nick registered user : $uid level 500 on channel : $cid");
    return 1;
}

# Context-based register command: allows first user creation: register <nickname_in_db> <password>
sub sayChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    return unless $ctx->require_level('Administrator');

    # tolerate "nick injected as first arg"
    shift @args if @args && defined($args[0]) && lc($args[0]) eq lc($nick);

    my $chan = shift(@args) // '';
    my $text = join(' ', @args);

    for ($chan, $text) { $_ //= ''; s/^\s+|\s+$//g; }

    unless ($chan ne '' && $text ne '') {
        $self->botNotice($nick, "Syntax: say <#channel> <text>");
        return;
    }

    $chan = "#$chan" unless $chan =~ /^#/;

    botPrivmsg($self, $chan, $text);
    logBot($self, $ctx->message, undef, 'say', $chan, $text);
}

# Context-based: Allows an Administrator to send an /me action to a channel
sub actChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    return unless $ctx->require_level('Administrator');

    # tolerate "nick injected as first arg"
    shift @args if @args && defined($args[0]) && lc($args[0]) eq lc($nick);

    my $chan = shift(@args) // '';
    my $text = join(' ', @args);

    for ($chan, $text) { $_ //= ''; s/^\s+|\s+$//g; }

    unless ($chan ne '' && $text ne '') {
        $self->botNotice($nick, "Syntax: act <#channel> <text>");
        return;
    }

    $chan = "#$chan" unless $chan =~ /^#/;

    botAction($self, $chan, $text);
    logBot($self, $ctx->message, undef, 'act', $chan, $text);
}

sub mbChangeNick_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $new_nick = $args[0];

    return unless $ctx->require_level('Owner');

    unless (defined $new_nick && $new_nick ne '') {
        $self->botNotice($nick, "Syntax: nick <new_nick>");
        return;
    }

    $self->{irc}->change_nick($new_nick);
    logBot($self, $ctx->message, undef, 'nick', $new_nick);
}

# Own both writes on the supplied connection. No IRC, cache publication,
# reconnecting helpers or audit writes until the transaction has committed.
sub _create_registered_channel {
    my ($dbh, $name, $handle, $uid) = @_;
    return (undef, 'busy') unless $dbh->{AutoCommit};

    my ($owned, $committing, $id, $sth);
    my $failure = 'database';
    my $lookup = sub {
        my ($sql, @bind) = @_;
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $sth->execute(@bind) or die "execute failed\n";
        my $row = $sth->fetchrow_arrayref;
        die "fetch failed\n" if $sth->err;
        my $found = $row ? $row->[0] : undef;
        my $cursor = $sth;
        undef $sth;
        $cursor->finish or die "cleanup failed\n";
        return $found;
    };
    my $ok = eval {
        $dbh->begin_work or die "begin failed\n";
        $owned = 1;
        # MariaDB locks the selected account until the grant is committed.
        # SQLite has no FOR UPDATE and serializes writers itself.
        my $lock = $dbh->{Driver}{Name} eq 'SQLite' ? '' : ' FOR UPDATE';
        my $account = $lookup->(
            "SELECT id_user FROM USER WHERE id_user = ? AND nickname = ?$lock", $uid, $handle);
        die "account changed\n" unless defined($account) && $account eq $uid;
        if (defined $lookup->('SELECT id_channel FROM CHANNEL WHERE name = ?', $name)) {
            $failure = 'exists';
            die "duplicate channel\n";
        }

        # CHANNEL.name also protects against a concurrent insert after the read.
        my $created = $dbh->do(
            'INSERT INTO CHANNEL (name, description, auto_join) VALUES (?, ?, 1)',
            undef, $name, $name);
        die "channel unconfirmed\n" unless defined($created) && "$created" eq '1' && !$dbh->err;
        $id = $dbh->last_insert_id(undef, undef, undef, undef);
        die "missing channel ID\n" unless defined($id) && $id =~ /\A[1-9][0-9]*\z/;
        my $granted = $dbh->do(
            'INSERT INTO USER_CHANNEL (id_user, id_channel, level) VALUES (?, ?, 500)',
            undef, $uid, $id);
        die "grant unconfirmed\n" unless defined($granted) && "$granted" eq '1' && !$dbh->err;

        $committing = 1;
        $dbh->commit or die "commit failed\n";
        1;
    };
    unless ($ok) {
        eval { $sth->finish } if $sth;
        my $clean = !$owned || eval { $dbh->{AutoCommit} || $dbh->rollback };
        return (undef, 'uncertain') if $committing || !$clean;
        return (undef, $failure);
    }
    return ($id, undef);
}

# Administrator command: addchan <#channel> <user>
sub addChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    # Require Administrator privilege
    $ctx->require_level('Administrator') or return;

    # Args: addchan <#channel> <user>
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    $self->{logger}->log(4, "addChannel_ctx() raw args: " . join(' ', map { defined $_ ? $_ : '<undef>' } @args));

    # Take last 2 args to avoid any parser quirks
    my ($sChannel, $sUser) = @args >= 2 ? @args[-2, -1] : ('','');

    $sChannel //= '';
    $sUser    //= '';
    $sChannel =~ s/^\s+|\s+$//g;
    $sUser    =~ s/^\s+|\s+$//g;

    unless ($sChannel ne '' && $sUser ne '' && $sChannel =~ /^#/) {
        $self->{logger}->log(2, "addChannel_ctx() missing/malformed args: channel='$sChannel' user='$sUser'");
        botNotice($self, $nick, "Syntax: addchan <#channel> <user>");
        return;
    }

    $self->{logger}->log(1, "$nick issued addchan command: $sChannel $sUser");

    my $complete;
    my $id_target_user = getIdUser($self, $sUser, \$complete);
    unless ($complete) {
        botNotice($self, $nick, 'Database unavailable.');
        return;
    }
    unless (defined $id_target_user) {
        botNotice($self, $nick, "User $sUser does not exist");
        return;
    }

    my $dbh = _channel_command_dbh($self, $nick) or return;
    my ($id_channel, $failure) = _create_registered_channel($dbh, $sChannel, $sUser, $id_target_user);
    if ($failure) {
        my $message = $failure eq 'exists' ? "Channel $sChannel already exists"
            : $failure eq 'uncertain' ? "Registration of $sChannel is unconfirmed. Check the channel and its owner before retrying."
            : $failure eq 'busy' ? 'Database unavailable.'
            : "Error: failed to create channel $sChannel in DB.";
        $self->{logger}->log(1, "addChannel_ctx() registration stopped: $failure");
        botNotice($self, $nick, $message);
        return;
    }

    $self->{channels}{lc($sChannel)} = Mediabot::Channel->new({
        id => $id_channel, name => $sChannel, description => $sChannel, auto_join => 1,
        db => $self->{db}, dbh => $dbh, irc => $self->{irc}, logger => $self->{logger},
    });
    delete $self->{_uchan_level_cache}{"$id_target_user\x00" . lc($sChannel)};
    my $sent = eval { joinChannel($self, $sChannel, undef) };
    botNotice($self, $nick, "Channel $sChannel added and linked to $sUser.");
    unless ($sent) {
        $self->{logger}->log(1, "addChannel_ctx() JOIN unconfirmed for $sChannel");
        botNotice($self, $nick, "Registration saved, but JOIN for $sChannel was not confirmed locally.");
    }
    logBot($self, $ctx->message, undef, "registerChannel",
        "$nick registered user : $id_target_user level 500 on channel : $id_channel");

    # mb129-B1: setup_channel_nicklist_timers est appele uniquement au demarrage
    # et a chaque reconnect IRC. Sans intervention ici, un canal ajoute via
    # !chanadd n'aura pas de timer de refresh nicklist jusqu'au prochain
    # reconnect. On (re)lance la passe complete pour inclure le nouveau canal.
    # Note : la fn fait stop_all + recreation, donc tous les timers existants
    # sont reset proprement (interval identique, decalage temporel mineur).
    eval { $self->setup_channel_nicklist_timers() };
    if ($@) {
        $self->{logger}->log(1, "addChannel_ctx(): setup_channel_nicklist_timers() failed: $@");
    }

    logBot($self, $ctx->message, undef, "addchan", $sChannel, $sUser);
    noticeConsoleChan($self, $ctx->message->prefix . " addchan command: added $sChannel (id_channel: $id_channel) linked to $sUser");

    return $id_channel;
}

# Display syntax help for chanset command (Context-based)
sub channelSetSyntax_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    botNotice($self, $nick, "Syntax: chanset [#channel] key <key>");
    botNotice($self, $nick, "Syntax: chanset [#channel] chanmode <+chanmode>");
    botNotice($self, $nick, "Syntax: chanset [#channel] description <description>");
    botNotice($self, $nick, "Syntax: chanset [#channel] auto_join <on|off>");
    botNotice($self, $nick, "Syntax: chanset [#channel] timezone <Area/City>");
    botNotice($self, $nick, "Syntax: chanset [#channel] <+value|-value>");
    botNotice($self, $nick, "Syntax: chanset #channel profile <show|quiet|balanced|animated|restore> (Master+)");
}

# Context-based chanset command (Administrator OR channel-level >= 450)
sub _invalidate_chanset_cache {
    my ($bot, $channel, $id) = @_;
    delete $bot->{_daily_digest_targets}{lc $channel}
        if $bot->{_daily_digest_targets} && ($bot->{_chansetlist_cache}{onthisdaydigest} // '') eq $id;
    my $cache = $bot->{_chanset_cache} or return;
    my $changed = lc($channel) . "\x00$id";
    # The channel name in a settings command may have different casing from
    # the name on an IRC message that populated the cache.
    for my $key (keys %$cache) {
        delete $cache->{$key} if lc($key) eq $changed;
    }
}

# Command decisions need a fresh read, independent of the delivery caches.
# undef means the read failed, {} means no catalogue entry, and a NULL
# membership ID means a known option is off for this channel.
sub _chanset_state {
    my ($dbh, $channel_id, $name) = @_;
    my ($sth, $row);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            SELECT cl.id_chanset_list, cs.id_channel_set
            FROM CHANSET_LIST cl
            LEFT JOIN CHANNEL_SET cs ON cs.id_chanset_list = cl.id_chanset_list
                AND cs.id_channel = ?
            WHERE cl.chanset = ?
            LIMIT 2
        }) or die 'prepare';
        $sth->execute($channel_id, $name) or die 'execute';
        $row = $sth->fetchrow_hashref;
        die 'fetch' if $sth->err;
        if (defined $row) {
            die 'invalid state' unless ref($row) eq 'HASH'
                && defined($row->{id_chanset_list}) && !ref($row->{id_chanset_list})
                && $row->{id_chanset_list} =~ /\A[1-9][0-9]*\z/
                && exists $row->{id_channel_set};
            my $id = $row->{id_channel_set};
            die 'invalid membership' if defined($id) && (ref($id) || $id !~ /\A[1-9][0-9]*\z/);
            die 'ambiguous state' if defined($sth->fetchrow_hashref) || $sth->err;
        }
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok ? ($row // {}) : undef;
}

sub _write_chanset {
    my ($dbh, $sql, @bind) = @_;
    my $sth;
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die 'prepare';
        $sth->execute(@bind) or die 'execute';
        my $rows = $sth->rows;
        die 'unconfirmed write' unless defined($rows) && $rows eq '1' && !$sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok;
}

sub channelSet_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # If first arg is a channel, it overrides target channel (legacy syntax)
    my $target_channel = $ctx->channel // '';
    if (@args && defined($args[0]) && $args[0] =~ /^#/) {
        $target_channel = shift @args;
    }

    # In private messages, ctx->channel is often the nick, so require explicit #channel
    unless (defined($target_channel) && $target_channel ne '' && $target_channel =~ /^#/) {
        channelSetSyntax_ctx($ctx);
        return;
    }

    # Must be logged in at least (require_level will enforce auth)
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        botNotice($self, $nick, "You must be logged in to use this command.");
        return;
    }

    # Permission: Administrator OR per-channel level >= 450
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;
    my $is_chan  = checkUserChannelLevel($self, $ctx->message, $target_channel, $user->id, 450) ? 1 : 0;

    unless ($is_admin || $is_chan) {
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Must have at least: key/chanmode/auto_join/description <value...>
    # or a single +Something / -Something
    unless (
        (@args >= 2 && defined($args[0]) && $args[0] ne '' && defined($args[1]) && $args[1] ne '')
        || (@args >= 1 && defined($args[0]) && $args[0] =~ /^[+-]/)
    ) {
        channelSetSyntax_ctx($ctx);
        return;
    }

    # Resolve channel object.
    # Historical caches may be keyed either by the exact DB channel name
    # (#WatchDog.Test) or by lowercase (#watchdog.test). Accept both.
    my $k = lc($target_channel);
    my $channel = $self->{channels}{lc $target_channel} || $self->{channels}{lc $k};

    unless ($channel) {
        botNotice($self, $nick, "Unknown channel $target_channel");
        return;
    }
    my $id_channel = eval { $channel->get_id } // undef;
    unless ($id_channel) {
        botNotice($self, $nick, "Internal error: channel id unavailable for $target_channel");
        return;
    }

    # Profiles include Hailo ratio changes: retain its stricter Master gate.
    if ($args[0] eq 'profile') {
        unless (eval { $user->has_level('Master') }) {
            botNotice($self, $nick, 'Conversation profiles require Master or Owner.');
            return;
        }
        unless (@args == 2 && defined($args[1]) && !ref($args[1])
            && $args[1] =~ /\A(?:show|quiet|balanced|animated|restore)\z/) {
            channelSetSyntax_ctx($ctx);return;
        }
        require Mediabot::Conversation::Profiles;
        my $r=Mediabot::Conversation::Profiles::operate($self,$id_channel,$target_channel,$args[1]);
        unless ($r->{ok}) {
            botNotice($self,$nick,'Conversation profile refused: '.$r->{code}.'.');return;
        }
        my $state=$r->{state};
        botNotice($self,$nick,'Conversation profile '.$target_channel.': '
            .join(' ',map {$_.'='.($state->{$_} ? 'on':'off')} qw(HailoChatter Spark SparkAction))
            .'; chatter='. (defined($state->{ratio}) ? $state->{ratio}.'%' : 'unset')
            .'; changed='.$r->{changed}.'; undo='.($r->{undo_available} ? 'available':'none').'.');
        botNotice($self,$nick,'Hailo master/respond/learn, global Spark arming and existing delivery guards still apply.');
        logBot($self,$ctx->message,$target_channel,'chanset','profile',$args[1]);
        return 1;
    }

    # Only a confirmed change reaches the success audit below.
    my $confirmed = sub {
        my ($field, $value) = @_;
        my $setter = "set_$field";
        my $status;
        my $ok = eval { $channel->$setter($value, \$status) };
        unless ($ok) {
            botNotice($self, $nick, ($status // '') eq 'missing'
                ? "Channel $target_channel no longer exists in the database."
                : "Could not confirm $field for $target_channel.");
            return 0;
        }
        if (($status // '') eq 'unchanged') {
            botNotice($self, $nick, "No change needed for $target_channel $field.");
            return 0;
        }
        return 1;
    };
    if ($args[0] eq 'key') {
        my $val = $args[1] // '';
        # B3/A2: validate key — no spaces, max 64 chars
        if ($val ne '' && ($val =~ /\s/ || length($val) > 64)) {
            botNotice($self, $nick, "Invalid key: no spaces allowed, max 64 chars.");
            return;
        }
        return unless $confirmed->('key', $val);
        @args = ('key', '[redacted]');
        botNotice($self, $nick, "Set $target_channel key");
    }
    elsif ($args[0] eq 'chanmode') {
        my $val = $args[1] // '';
        # mb143-B2: validate chanmode — accepter modes IRC mixtes (+stn-k, +ms-Lr)
        # Ancien regex /^[+-]?[a-zA-Z]+$/ rejetait les modes legitimes mixed.
        if ($val ne '' && ($val !~ /^([+-][a-zA-Z]+)+$/ || length($val) > 32)) {
            botNotice($self, $nick, "Invalid chanmode '$val'. Use IRC mode format e.g. +nst or +stn-k");
            return;
        }
        return unless $confirmed->('chanmode', $val);
        botNotice($self, $nick, "Set $target_channel chanmode $val");
    }
    elsif ($args[0] eq 'auto_join') {
        my $v = lc($args[1] // '');
        my $flag = ($v eq 'on') ? 1 : (($v eq 'off') ? 0 : undef);
        unless (defined $flag) {
            channelSetSyntax_ctx($ctx);
            return;
        }
        return unless $confirmed->('auto_join', $flag);
        botNotice($self, $nick, "Set $target_channel auto_join $v");
    }
    elsif ($args[0] eq 'description') {
        my $desc = join(' ', @args[1 .. $#args]);
        if ($desc =~ /console/i) {
            botNotice($self, $nick, "You cannot set $target_channel description to $desc");
            return;
        }
        return unless $confirmed->('description', $desc);
        botNotice($self, $nick, "Set $target_channel description $desc");
    }
    elsif ($args[0] eq 'timezone') {
        my $timezone = $args[1] // '';
        unless (!ref($timezone)
                && $timezone ne ''
                && length($timezone) <= 64
                && _valid_iana_timezone($timezone)) {
            botNotice($self, $nick,
                "Invalid timezone '$timezone'. Use an IANA name such as Europe/Paris or America/Montreal.");
            return;
        }

        my $sql_timezone = $timezone eq 'UTC' ? '+00:00' : $timezone;
        my $dbh = _channel_command_dbh($self, $nick) or return;
        my $probe = eval {
            my $sth = $dbh->prepare(q{
                SELECT CONVERT_TZ('2026-01-15 12:00:00', '+00:00', ?)
                    AS converted
            });
            my $converted;
            if ($sth && $sth->execute($sql_timezone)) {
                my $row = $sth->fetchrow_hashref;
                $converted = $row ? $row->{converted} : undef;
            }
            $sth->finish if $sth;
            $converted;
        };
        unless (defined($probe) && $probe ne '') {
            botNotice($self, $nick,
                "MariaDB cannot convert to $timezone. Load its system timezone tables before changing the channel policy.");
            return;
        }

        my $previous = eval { $channel->get_timezone } || 'UTC';
        my $status;
        my $saved = eval { $channel->set_timezone($timezone, \$status, $previous) };
        unless ($saved && defined $status && ($status eq 'changed' || $status eq 'unchanged')) {
            botNotice($self, $nick, ($status // '') eq 'missing'
                ? "Channel $target_channel no longer exists in the database."
                : "Could not confirm $target_channel timezone.");
            return;
        }
        if ($status eq 'unchanged') {
            botNotice($self, $nick, "No change needed for $target_channel timezone.");
            return;
        }

        my $reset = { unlocks => 0, progress => 0 };
        if ($previous ne $timezone && $self->{achievements}
                && $self->{achievements}->can('reset_channel_hourbands')) {
            my $ok = eval {
                $reset = $self->{achievements}->reset_channel_hourbands(
                    $target_channel, $id_channel
                );
                1;
            };
            unless ($ok && ref($reset) eq 'HASH') {
                my $error = $@ || 'unknown reconciliation error';
                $error =~ s/[\r\n\0]+/ /g;
                my $rolled_back = eval { $channel->set_timezone($previous, undef, $timezone) } ? 1 : 0;
                $self->{logger}->log(1,
                    "channelSet_ctx timezone reconciliation failed for $target_channel: $error")
                    if $self->{logger};
                botNotice($self, $nick,
                    $rolled_back
                        ? "Timezone change rolled back because achievement reconciliation failed; check the application log."
                        : "Achievement reconciliation failed. Could not confirm timezone rollback for $target_channel. Stop the bot and check the application log.");
                return $id_channel;
            }
        }

        my $suffix = $previous ne $timezone
            ? sprintf(' Time-based achievement state reset: %d unlock(s), %d progress counter(s).',
                $reset->{unlocks} // 0, $reset->{progress} // 0)
            : '';
        botNotice($self, $nick, "Set $target_channel timezone $timezone.$suffix");
    }
    elsif ($args[0] =~ /^([+-])(\w+)$/) {
        my ($op, $chanset) = ($1, $2);
        $chanset = 'AppleMusicFallback' if lc($chanset) eq 'applemusicfallback';
        $chanset = 'Reddit' if lc($chanset) eq 'reddit';
        $chanset = 'MixCloud' if lc($chanset) eq 'mixcloud';
        $chanset = 'Wikipedia' if lc($chanset) eq 'wikipedia';
        $chanset = 'ddg' if lc($chanset) eq 'ddg';

        my $dbh = _channel_command_dbh($self, $nick) or return;
        my $state = _chanset_state($dbh, $id_channel, $chanset);
        unless ($state) {
            botNotice($self, $nick, "Could not verify $chanset for $target_channel.");
            return;
        }
        if (!$state->{id_chanset_list} && $op eq '+'
                && $chanset =~ /\A(?:Wikipedia|ddg|MixCloud|AppleMusicFallback|Reddit)\z/) {
            my $registered;
            if ($chanset eq 'Wikipedia' || $chanset eq 'ddg') {
                require Mediabot::External::SearchCommand;
                $registered = Mediabot::External::SearchCommand::register_chanset($self, $chanset);
            } else {
                $registered = Mediabot::Helpers::register_preview_chanset($self, $chanset);
            }
            unless ($registered) {
                botNotice($self, $nick, "Could not register $chanset. Channel settings unchanged.");
                return;
            }
            # Registration can reconnect. Recheck on the handle used for the write.
            $dbh = _channel_command_dbh($self, $nick) or return;
            $state = _chanset_state($dbh, $id_channel, $chanset);
            unless ($state && $state->{id_chanset_list}) {
                botNotice($self, $nick, "Could not verify $chanset. Channel settings unchanged.");
                return;
            }
        }
        my $id_chanset_list = $state->{id_chanset_list};
        unless ($id_chanset_list) {
            delete $self->{_chansetlist_cache}{lc $chanset};
            botNotice($self, $nick, "Undefined chanset $chanset");
            return;
        }
        $self->{_chansetlist_cache}{lc $chanset} = $id_chanset_list;
        my $id_channel_set = $state->{id_channel_set};
        # Discard stale delivery decisions even on a no-op or a lost write reply.
        _invalidate_chanset_cache($self, $target_channel, $id_chanset_list);
        Mediabot::IRC::OutputRules::invalidate($self, $target_channel)
            if $self->{_output_rules} && $chanset =~ /^(?:NoColors|AntiFlood)$/i;
        if ($op eq '+' && $id_channel_set) {
            botNotice($self, $nick, "Chanset +$chanset is already set");
            return;
        }
        if ($op eq '-' && !$id_channel_set) {
            botNotice($self, $nick, "Chanset +$chanset is not set");
            return;
        }

        my $stored = $op eq '+'
            ? _write_chanset($dbh, 'INSERT INTO CHANNEL_SET (id_channel, id_chanset_list) VALUES (?, ?)',
                $id_channel, $id_chanset_list)
            : _write_chanset($dbh, 'DELETE FROM CHANNEL_SET WHERE id_channel_set=? AND id_channel=? AND id_chanset_list=?',
                $id_channel_set, $id_channel, $id_chanset_list);
        unless ($stored) {
            $self->{logger}->log(1, 'channelSet_ctx write not confirmed') if $self->{logger};
            botNotice($self, $nick, "Could not confirm $op$chanset on $target_channel. Check the current setting.");
            return;
        }

        if ($op eq '+') {
            botNotice($self, $nick, "Chanset +$chanset applied to $target_channel");

            # Keep legacy side effects
            setChannelAntiFlood($self, $ctx->message, $nick, $target_channel, @args) if $chanset =~ /^AntiFlood$/i;
            set_hailo_channel_ratio($self, $target_channel, 97) if $chanset =~ /^HailoChatter$/i;

            # FULL01: +Fullop is opt-in.  Apply it immediately to the current
            # nicklist, then refresh MODE/NAMES so the live shield starts from
            # authoritative server state without waiting for another join.
            if ($chanset =~ /^Fullop$/i && $self->{fullop}) {
                eval {
                    $self->{fullop}->activate_channel(
                        $target_channel,
                        refresh_names => 1,
                    );
                };
                if ($@) {
                    (my $err = $@) =~ s/\s+/ /g;
                    $self->{logger}->log(1,
                        "channelSet_ctx: Fullop activation failed on $target_channel: $err");
                    botNotice($self, $nick,
                        "Fullop was stored but its immediate IRC sweep failed; check the log.");
                }
            }
        }
        else {
            botNotice($self, $nick, "Chanset -$chanset removed from $target_channel");
        }
    }
    else {
        channelSetSyntax_ctx($ctx);
        return;
    }

    if ($args[0] =~ /^[+-]AppleMusicFallback$/i) {
        require Mediabot::External::AppleMusicFallback;
        Mediabot::External::AppleMusicFallback::note_policy_change($self,$target_channel);
        if ($args[0] =~ /^\+/) {
            my $ready = Mediabot::External::AppleMusicFallback::prerequisites($self);
            botNotice($self,$nick,'AppleMusicFallback needs tavily.API_KEY for searches; main.YOUTUBE_APIKEY also enables YouTube verification.')
                unless $ready->{tavily} && $ready->{youtube};
        }
    }
    if ($args[0] =~ /^[+-](Wikipedia|ddg)$/i) {
        my $name=lc($1) eq 'wikipedia' ? 'Wikipedia' : 'ddg';
        require Mediabot::External::SearchCommand;
        Mediabot::External::SearchCommand::note_policy_change($self,$target_channel,$name);
    }
    if ($args[0] =~ /^[+-]MixCloud$/i) {
        require Mediabot::External::MixCloud;
        Mediabot::External::MixCloud::note_policy_change($self,$target_channel);
    }
    if ($args[0] =~ /^[+-]Reddit$/i) {
        require Mediabot::External::Reddit;
        Mediabot::External::Reddit::note_policy_change($self,$target_channel);
    }
    if ($args[0] =~ /^[+-]MetaAI$/i) {
        require Mediabot::AI::MetaActivation;
        Mediabot::AI::MetaActivation::note_policy_change($self,$target_channel);
    }

    # Log (keep legacy-ish payload)
    logBot($self, $ctx->message, $target_channel, "chanset", $target_channel, @args);
    return $id_channel;
}

# Retrieve the ID of a chanset from the CHANSET_LIST table
sub purgeChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    $self->{logger}->log(4, "🔍 purgeChannel_ctx() called by $nick with args: @args");

    # Privilege gate
    return unless $ctx->require_level('Administrator');

    # Validate channel argument
    my $sChannel = $args[0] // '';
    unless ($sChannel =~ /^#/) {
        Mediabot::botNotice($self, $nick, "Syntax: purge <#channel>");
        return;
    }

    # Normalize key (your channel hash may be stored lowercased)
    my $key = lc($sChannel);

    # Check if bot knows about this channel
    my $channel_obj = $self->{channels}{lc $sChannel} || $self->{channels}{lc $key};
    unless ($channel_obj) {
        Mediabot::botNotice($self, $nick, "Channel $sChannel does not exist");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || eval { $channel_obj->id } || undef;
    unless ($id_channel) {
        $self->{logger}->log(1, "purgeChannel_ctx(): could not resolve id_channel for $sChannel");
        Mediabot::botNotice($self, $nick, "Internal error: cannot resolve channel id for $sChannel");
        return;
    }

 $self->{logger}->log(1, " $nick issued a purge command on $sChannel (id=$id_channel)");

    # Retrieve channel info from DB
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { Mediabot::botNotice($self, $nick, 'Database unavailable.'); return; }
    my $sth = $dbh->prepare("SELECT auto_join, chanmode, description, `key` FROM CHANNEL WHERE id_channel = ?");
    unless ($sth && $sth->execute($id_channel)) {
 $self->{logger}->log(1, " SQL Error: $DBI::errstr while fetching channel info");
        Mediabot::botNotice($self, $nick, "SQL error while fetching channel info.");
        $sth->finish if $sth;
        return;
    }

    my $ref = $sth->fetchrow_hashref();
    $sth->finish;

    unless ($ref) {
        Mediabot::botNotice($self, $nick, "Channel $sChannel does not exist in DB (id_channel=$id_channel)");
        return;
    }

    # Safe values for archiving
    my $desc      = defined $ref->{description} ? $ref->{description} : '';
    my $ckey      = defined $ref->{key}         ? $ref->{key}         : '';
    my $chanmode  = defined $ref->{chanmode}    ? $ref->{chanmode}    : '';
    my $auto_join = defined $ref->{auto_join}   ? $ref->{auto_join}   : 0;

    # B1/A1: atomic transaction — cascade all related tables
    my $transaction_started = 0;
    my $purge_ok = eval {
        # MB933: never commit or roll back a transaction owned by the caller.
        die "existing transaction\n" unless $dbh->{AutoCommit};
        $dbh->begin_work or die "begin_work failed: " . ($dbh->errstr || 'unknown DBI error');
        $transaction_started = 1;

        # Archive first (before deleting, so we have the data)
        my $sth_arch = $dbh->prepare(q{
            INSERT IGNORE INTO CHANNEL_PURGED
                (id_channel, name, description, `key`, chanmode, auto_join, purged_by, purged_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, NOW())
        });

        unless ($sth_arch && $sth_arch->execute($id_channel, $sChannel, $desc, $ckey, $chanmode, $auto_join, $nick)) {
            my $err = $DBI::errstr || 'unknown DBI error';
            $sth_arch->finish if $sth_arch;
            die "archive CHANNEL_PURGED failed: $err";
        }
        $sth_arch->finish if $sth_arch;

        # Cascade — order matters for FK constraints
        for my $table (qw(CHANNEL_BAN CHANNEL_SET CHANNEL_LOG BADWORDS QUOTES USER_CHANNEL)) {
            my $rv = $dbh->do("DELETE FROM $table WHERE id_channel = ?", undef, $id_channel);
            die "delete from $table failed: " . ($DBI::errstr || 'unknown DBI error')
                unless $rv;
        }

        my $rv = $dbh->do("DELETE FROM CHANNEL WHERE id_channel = ?", undef, $id_channel);
        die "delete from CHANNEL failed: " . ($DBI::errstr || 'unknown DBI error')
            unless $rv;

        $dbh->commit or die "commit failed: " . ($dbh->errstr || 'unknown DBI error');
        $transaction_started = 0;
        1;
    };

    unless ($purge_ok) {
        my $error = $@ || 'unknown channel purge error';
        if ($transaction_started) {
            my $rolled_back = eval { $dbh->rollback or die 'rollback returned failure'; 1 };
            $error .= "; rollback failed: " . ($@ || 'unknown DBI error') unless $rolled_back;
        }
        $self->{logger}->log(0, "purgeChannel_ctx: transaction failed for $sChannel: $error");
 Mediabot::botNotice($self, $nick, "Database error during purge -- channel not deleted.");
        return;
    }

    # B2: correct send_message syntax (undef prefix, channel as first param)
    eval { $self->{irc}->send_message("PART", undef, $sChannel, "Channel purged by $nick") };

    # A5/B1: delete from in-memory channel registry and every channel-scoped cache.
    # The DB transaction removed CHANNEL_SET/BADWORDS/USER_CHANNEL/etc.; keep runtime
    # memory in sync so the purged channel cannot survive through TTL caches.
    my @purged_channel_keys = ($sChannel, lc($sChannel));

    # mb407-B1: clé canonique lc — un seul delete suffit désormais.
    Mediabot::IRC::OutputRules::invalidate($self, $sChannel) if $self->{_output_rules};
    delete $self->{channels}{lc($sChannel)};

    if (my $hn = eval { $self->gethChannelNicks }) {
        if (ref($hn) eq 'HASH') {
            delete $hn->{$sChannel};
            delete $hn->{lc($sChannel)};
            eval { $self->sethChannelNicks($hn) };
        }
    }

    # mb129-B2: arreter le timer nicklist du canal purge. Sans ce stop, le
    # timer continue a envoyer un NAMES sur un canal ou le bot n'est plus,
    # ce qui pollue les logs et compte vers les limites du serveur.
    eval { $self->stop_channel_nicklist_timer($sChannel) };
    eval { $self->stop_channel_nicklist_timer(lc($sChannel)) }
        if lc($sChannel) ne $sChannel;

    for my $chan_key (@purged_channel_keys) {
        delete $self->{_badword_cache}{$chan_key}      if $self->{_badword_cache};
        delete $self->{_af_params}{$chan_key}          if $self->{_af_params};
        delete $self->{_chan_flood}{$chan_key}         if $self->{_chan_flood};
        delete $self->{_chan_flood_conf}{$chan_key}    if $self->{_chan_flood_conf};
        delete $self->{_cmd_cooldown}{$chan_key}       if $self->{_cmd_cooldown};
        delete $self->{_cmd_cooldown_conf}{$chan_key}  if $self->{_cmd_cooldown_conf};
    }

    # Command admission stores timestamps as "command:channel", unlike the
    # channel-keyed overrides above. Retire every command for this exact
    # channel identity only after the purge transaction has committed.
    if (my $cooldowns = $self->{_cmd_cooldown}) {
        for my $cooldown_key (keys %$cooldowns) {
            my $colon = index($cooldown_key, ':');
            next if $colon < 0;
            delete $cooldowns->{$cooldown_key}
                if lc(substr($cooldown_key, $colon + 1)) eq $key;
        }
    }

    if ($self->{_chanset_cache}) {
        for my $ck (keys %{ $self->{_chanset_cache} }) {
            delete $self->{_chanset_cache}{$ck}
                if index($ck, "$sChannel\x00") == 0 || index($ck, lc($sChannel) . "\x00") == 0;
        }
    }

    if ($self->{_uchan_level_cache}) {
        for my $ck (keys %{ $self->{_uchan_level_cache} }) {
            delete $self->{_uchan_level_cache}{$ck}
                if $ck =~ /\x00\Q$sChannel\E\z/i;
        }
    }

    # mb128-B2: caches additionnels oublies par le fix initial mb125-B1.
    # Tous indexes par nom de canal directement, ou par "channel:nick".
    for my $chan_key (@purged_channel_keys) {
        delete $self->{_quote_last_rand}{$chan_key}  if $self->{_quote_last_rand};
        delete $self->{_quotegame}{$chan_key}        if $self->{_quotegame};
        delete $self->{_karma_log}{$chan_key}        if $self->{_karma_log};

        # _duel_* (mb116) : cle channel
        for my $duel_cache (qw(_duel_stats _duel_cooldown _duel_streak _duel_last_result)) {
            delete $self->{$duel_cache}{$chan_key} if $self->{$duel_cache};
        }
    }

    # _quote_bynick_last: cle composite "channel:nick"
    if ($self->{_quote_bynick_last}) {
        for my $bk (keys %{ $self->{_quote_bynick_last} }) {
            my $colon = index($bk, ':');
            next if $colon < 0;
            my $bk_chan = substr($bk, 0, $colon);
            delete $self->{_quote_bynick_last}{$bk}
                if $bk_chan eq $sChannel || lc($bk_chan) eq lc($sChannel);
        }
    }

    # _karma_brigade: cle "brigade:target:channel"
    if ($self->{_karma_brigade}) {
        for my $bk (keys %{ $self->{_karma_brigade} }) {
            # Format "brigade:<target>:<channel>", channel apres le dernier ':'
            my $last_colon = rindex($bk, ':');
            next if $last_colon < 0;
            my $bk_chan = substr($bk, $last_colon + 1);
            delete $self->{_karma_brigade}{$bk}
                if $bk_chan eq $sChannel || lc($bk_chan) eq lc($sChannel);
        }
    }

    # _karma_cooldown: cle channel a 1er niveau, "$nick:$target" a 2e
    if ($self->{_karma_cooldown}) {
        for my $chan_key (@purged_channel_keys) {
            delete $self->{_karma_cooldown}{$chan_key};
        }
    }

    delete $self->{_ignore_cache}; # mb131-B4: purge may remove channel-scoped IGNORES rows

    $self->{logger}->log(3, "purgeChannel_ctx(): cleared runtime caches for $sChannel");

    logBot($self, $ctx->message, undef, "purge", "$nick purged $sChannel (id_channel=$id_channel)");
    Mediabot::botNotice($self, $nick, "Channel $sChannel purged.");
}

# Part a channel (Administrator+ OR channel-level >= 500)
sub channelPart_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $user = $ctx->user;

    # Require authentication (do NOT require Administrator here because channel-level may allow it)
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " part command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Target channel resolution:
    # - If first arg is a #channel, use it
    # - Else fallback to ctx->channel if it's a channel
    my $target = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target =~ /^#/) {
        botNotice($self, $nick, "Syntax: part <#channel>");
        return;
    }

    # Ensure the bot knows the channel BEFORE checking per-channel access
    my $channel_obj = $self->{channels}{lc $target} || $self->{channels}{lc($target)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target does not exist");
        return;
    }

    # Check privileges:
    # - Administrator+ globally
    # - OR channel-level >= 500
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            $has_chan_level = checkUserChannelLevel($self, $ctx->message, $target, $user->id, 500) ? 1 : 0;
            1;
        } or do {
            $self->{logger}->log(1, "channelPart_ctx(): checkUserChannelLevel failed for $target: $@");
            $has_chan_level = 0;
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " part command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Execute: call the LEGACY partChannel() that actually parts on IRC
    $self->{logger}->log(1, "$nick issued a part $target command");
    partChannel($self, $target, "At the request of " . ($user->nickname // $nick));

    # mb129-B2: arreter le timer nicklist tant qu'on n'est pas dans le canal.
    # Sans ce stop, le timer envoie un NAMES sur un canal ou le bot n'est plus
    # present (le serveur peut repondre publiquement si le canal n'est pas +s,
    # mais c'est inutile et bruite les logs). Le timer sera recree au prochain
    # !join via channelJoin_ctx (cf. setup_channel_nicklist_timers).
    eval { $self->stop_channel_nicklist_timer($target) };
    eval { $self->stop_channel_nicklist_timer(lc($target)) }
        if lc($target) ne $target;

    logBot($self, $ctx->message, $target, "part", "At the request of " . ($user->nickname // $nick));
}

# Part a channel on IRC (network helper)
# NOTE: This is NOT a _ctx handler. It is a low-level helper.
sub channelJoin_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;

    # Require authentication (do NOT require Administrator here because channel-level may allow it)
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " join command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged in to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Resolve target channel
    my $target = $args[0] // '';
    unless ($target =~ /^#/) {
        botNotice($self, $nick, "Syntax: join <#channel>");
        return;
    }

    # Ensure the bot knows the channel BEFORE checking per-channel access (avoids noisy SQL)
    my $channel_obj = $self->{channels}{lc $target} || $self->{channels}{lc($target)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target does not exist");
        return;
    }

    # Privileges:
    # - Administrator+ globally
    # - OR channel-level >= 450
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            $has_chan_level = checkUserChannelLevel($self, $ctx->message, $target, $user->id, 450) ? 1 : 0;
            1;
        } or do {
            $self->{logger}->log(1, "channelJoin_ctx(): checkUserChannelLevel failed for $target: $@");
            $has_chan_level = 0;
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " join command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Fetch channel key (DB truth)
    my $id_channel = eval { $channel_obj->get_id } || undef;
    my $key;

    if (defined $id_channel) {
        my $dbh = _channel_command_dbh($self, $nick) or return;
        my $sth = $dbh->prepare("SELECT `key` FROM CHANNEL WHERE id_channel = ?");
        if ($sth && $sth->execute($id_channel)) {
            if (my $ref = $sth->fetchrow_hashref) {
                $key = $ref->{key};
            }
            $sth->finish;
        } else {
            $self->{logger}->log(1, "channelJoin_ctx(): SQL error while fetching key for $target: $DBI::errstr");
        }
    } else {
        $self->{logger}->log(1, "channelJoin_ctx(): could not resolve id_channel for $target (channel object missing get_id?)");
    }

    # Execute JOIN (with key if any)
    $self->{logger}->log(1, "$nick issued a join $target command");
    joinChannel($self, $target, (defined($key) && $key ne '' ? $key : undef));

    # mb129-B2: relancer setup_channel_nicklist_timers pour creer le timer
    # du canal qu'on vient de rejoindre (channelPart_ctx l'a arrete). Pour
    # un canal deja present dans channels{} la fn stop_all + recreate avec
    # l'interval identique. Cas typique : !part #chan puis !join #chan.
    eval { $self->setup_channel_nicklist_timers() };
    if ($@) {
        $self->{logger}->log(1, "channelJoin_ctx(): setup_channel_nicklist_timers() failed: $@");
    }

    logBot($self, $ctx->message, $target, "join", "");
}

# A defined grant (including zero) adds a membership. Undef removes it.
# Lock the authority and membership rows until the write has committed.
sub _change_channel_access {
    my ($ctx, $user, $channel, $cid, $handle, $grant) = @_;
    my ($self, $nick) = ($ctx->bot, $ctx->nick);
    my $add = defined $grant;
    my $command = $add ? 'add' : 'del';
    my $complete;
    my $target = getIdUser($self, $handle, \$complete);
    unless ($complete) {
        botNotice($self, $nick, 'Internal error (DB lookup failed).');
        return;
    }
    unless (defined $target) {
        botNotice($self, $nick, "User $handle does not exist");
        return;
    }

    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $admin = eval { $user->has_level('Administrator') } || 0;
    my ($owned, $sth, $refusal, $issuer, $denied, $committing);
    my $stage = 'lookup';
    my $ok = eval {
        die "caller transaction\n" unless $dbh->{AutoCommit};
        $dbh->begin_work or die "begin failed\n";
        $owned = 1;
        my $sql = q{
            SELECT r.description AS actor_role, a.level AS actor_level, t.level AS target_level
              FROM CHANNEL c
              JOIN USER actor ON actor.id_user = ? AND actor.nickname = ?
              JOIN USER_LEVEL r ON r.id_user_level = actor.id_user_level
              JOIN USER recipient ON recipient.id_user = ? AND recipient.nickname = ?
              LEFT JOIN USER_CHANNEL a ON a.id_channel = c.id_channel AND a.id_user = actor.id_user
              LEFT JOIN USER_CHANNEL t ON t.id_channel = c.id_channel AND t.id_user = recipient.id_user
             WHERE c.id_channel = ? AND c.name = ?
        };
        $sql .= ' FOR UPDATE' unless $dbh->{Driver}{Name} eq 'SQLite';
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $sth->execute($user->id, $user->nickname, $target, $handle, $cid, $channel)
            or die "execute failed\n";
        my $row = $sth->fetchrow_hashref;
        die "missing or interrupted access read\n" if $sth->err || !$row;
        die "ambiguous access read\n" if $sth->fetchrow_hashref || $sth->err;
        my $cursor = $sth;
        undef $sth;
        $cursor->finish or die "cleanup failed\n";

        $issuer = $row->{actor_level} // 0;
        my $current = $row->{target_level};
        die "invalid level\n" if grep { defined($_) && !/\A[0-9]+\z/ } ($issuer, $current);
        # A stale session alone cannot confer the global exception.
        $admin &&= ($row->{actor_role} // '') =~ /\A(?:Owner|Master|Administrator)\z/i;
        if (!$admin && $issuer < 400) {
            $denied = 1;
            $refusal = 'Your level does not allow you to use this command.';
        } elsif ($add && defined $current) {
            $refusal = "User $handle is already on $channel with level $current";
        } elsif (!$add && !defined $current) {
            $refusal = "User $handle does not appear to have access on $channel";
        } elsif (!$admin && ($add ? $grant : $current) >= $issuer) {
            $refusal = $add ? "You can't assign a level equal or higher than yours."
                            : "You can't del a user with a level equal or greater than yours";
        }
        die "no change\n" if defined $refusal;

        $stage = $add ? 'insert' : 'delete';
        my $count = $add
            ? $dbh->do('INSERT INTO USER_CHANNEL (id_user, id_channel, level) VALUES (?, ?, ?)',
                       undef, $target, $cid, $grant)
            : $dbh->do('DELETE FROM USER_CHANNEL WHERE id_user=? AND id_channel=? AND level=?',
                       undef, $target, $cid, $current);
        die "write unconfirmed\n" unless defined($count) && "$count" eq '1' && !$dbh->err;
        $committing = 1;
        $dbh->commit or die "commit failed\n";
        1;
    };
    return $target if $ok;

    eval { $sth->finish } if $sth;
    my $clean = !$owned || eval { $dbh->{AutoCommit} || $dbh->rollback };
    if ($committing || !$clean) {
        # The server may have applied the write. Force a fresh lookup, never replay.
        delete $self->{_uchan_level_cache}{"$target\x00" . lc($channel)};
        botNotice($self, $nick, "Access change unconfirmed. Check $handle on $channel before retrying.");
        return;
    }
    if ($denied) {
        my $prefix = $ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        noticeConsoleChan($self, "$prefix $command user command denied for user " . ($user->nickname // '?')
            . " [level=$lvl] on $channel (chan_level=$issuer)");
    }
    unless (defined $refusal) {
        $self->{logger}->log(1, "Channel access $command: $stage failed") if $self->{logger};
        $refusal = "Internal error (DB $stage failed).";
    }
    botNotice($self, $nick, $refusal);
    return;
}

# Add a user to a channel with a specific level
# Requires: authenticated + (Administrator+ OR channel-level >= 400)
sub channelAddUser_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;

    # Require authentication (do NOT require Administrator because channel-level may allow it)
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " add user command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Resolve target channel:
    # - If first arg is a #channel, use it
    # - Else fallback to ctx->channel if it's a channel
    my $channel = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $channel = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $channel = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($channel =~ /^#/) {
        botNotice($self, $nick, "Syntax: add <#channel> <handle> <level>");
        return;
    }

    # Syntax: add <#channel> <handle> <level>
    my ($target_handle, $target_level) = @args;
    unless (defined($target_handle) && $target_handle ne '' && defined($target_level) && $target_level =~ /^\d+$/) {
        botNotice($self, $nick, "Syntax: add <#channel> <handle> <level>");
        return;
    }
    # Match modinfo's absolute ceiling, including administrator grants.
    if ($target_level > 500) {
        botNotice($self, $nick, "Cannot set user access higher than 500.");
        return;
    }
    $target_level = int($target_level);

    # Ensure the bot knows the channel BEFORE doing any DB access checks
    my $channel_obj = $self->{channels}{lc $channel} || $self->{channels}{lc($channel)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $channel does not exist");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || undef;
    unless (defined $id_channel) {
        $self->{logger}->log(1, "channelAddUser_ctx(): could not resolve id_channel for $channel");
        botNotice($self, $nick, "Internal error: channel id not found.");
        return;
    }

    my $id_target_user = _change_channel_access(
        $ctx, $user, $channel, $id_channel, $target_handle, $target_level);
    return unless defined $id_target_user;

    # mb112-IMP2 / mb328-B1: invalider le cache checkUserChannelLevel pour ce
    # user/chan. Clé normalisée en minuscules (cf. checkUserChannelLevel) pour
    # ne pas rater une entrée stockée sous une autre casse de canal.
    delete $self->{_uchan_level_cache}{"$id_target_user\x00" . lc($channel)};

    $self->{logger}->log(1, "$nick added $target_handle to $channel at level $target_level");
    logBot($self, $ctx->message, $channel, "add", $channel, $target_handle, $target_level);

    botNotice($self, $nick, "Added $target_handle to $channel at level $target_level");
}

# Get a user's level on a specific channel
sub channelDelUser_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;

    # Require authentication (do NOT require Administrator because channel-level may allow it)
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " del user command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Resolve target channel:
    # - If first arg is a #channel, use it
    # - Else fallback to ctx->channel if it's a channel
    my $channel = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $channel = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $channel = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    # Syntax: del <#channel> <handle>
    my ($target_handle) = @args;
    unless ($channel =~ /^#/ && defined($target_handle) && $target_handle ne '') {
        botNotice($self, $nick, "Syntax: del <#channel> <handle>");
        return;
    }

    # Ensure the bot knows the channel BEFORE doing per-channel logic
    my $channel_obj = $self->{channels}{lc $channel} || $self->{channels}{lc($channel)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $channel does not exist");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || undef;
    unless (defined $id_channel) {
        $self->{logger}->log(1, "channelDelUser_ctx(): could not resolve id_channel for $channel");
        botNotice($self, $nick, "Internal error: channel id not found.");
        return;
    }

    my $id_target = _change_channel_access(
        $ctx, $user, $channel, $id_channel, $target_handle, undef);
    return unless defined $id_target;

    # mb112-IMP2 / mb328-B1: invalider le cache checkUserChannelLevel pour ce
    # user/chan. Clé normalisée en minuscules (cf. checkUserChannelLevel).
    delete $self->{_uchan_level_cache}{"$id_target\x00" . lc($channel)};

    logBot($self, $ctx->message, $channel, "del", $channel, $target_handle);
    botNotice($self, $nick, "User $target_handle removed from $channel");
}

# User modinfo syntax notification
sub userOpChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require authentication (Context/User handles autologin already)
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " op command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged in to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login <username> <password>"
        );
        return;
    }

    # Resolve target channel:
    # - if first arg is a #channel => use it
    # - else fallback to ctx->channel if it is a channel
    my $target_chan = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target_chan = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: op [#channel] <nick>");
        return;
    }

    # Ensure bot knows the channel BEFORE per-channel level checks (avoids noisy SQL on unknown channel)
    my $channel_obj = $self->{channels}{lc $target_chan} || $self->{channels}{lc($target_chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }

    # Permission check:
    # - Administrator+ globally OR channel-level >= 100
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            my $uid = eval { $user->id } // 0;
            $has_chan_level = checkUserChannelLevel($self, $ctx->message, $target_chan, $uid, 100) ? 1 : 0;
            1;
        } or do {
            # Safe deny on failure
            $self->{logger}->log(1, "userOpChannel_ctx(): checkUserChannelLevel failed for $target_chan: $@");
            $has_chan_level = 0;
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " op command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target_chan";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Target nick to +o (default to caller)
    my $target_nick = (@args && defined $args[0] && $args[0] ne '') ? $args[0] : $nick;

    # Execute MODE +o
    $self->{irc}->send_message("MODE", undef, ($target_chan, "+o", $target_nick));
    logBot($self, $ctx->message, $target_chan, "op", $target_chan, $target_nick);

    return $channel_obj->get_id;
}

# Remove operator (-o) from a nick on a channel.
# Requires: authenticated user AND (Administrator+ OR channel-level >= 100).
sub userDeopChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require authentication (Context/User handles autologin already)
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " deop command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged in to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login <username> <password>"
        );
        return;
    }

    # Resolve target channel:
    # - if first arg is a #channel => use it
    # - else fallback to ctx->channel if it is a channel
    my $target_chan = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target_chan = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: deop [#channel] <nick>");
        return;
    }

    # Ensure bot knows the channel BEFORE per-channel level checks (avoids noisy SQL on unknown channel)
    my $channel_obj = $self->{channels}{lc $target_chan} || $self->{channels}{lc($target_chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }

    # Permission check:
    # - Administrator+ globally OR channel-level >= 100
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            my $uid = eval { $user->id } // 0;
            $has_chan_level = checkUserChannelLevel($self, $ctx->message, $target_chan, $uid, 100) ? 1 : 0;
            1;
        } or do {
            # Safe deny on failure
            $self->{logger}->log(1, "userDeopChannel_ctx(): checkUserChannelLevel failed for $target_chan: $@");
            $has_chan_level = 0;
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " deop command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target_chan";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Target nick to -o (default to caller)
    my $target_nick = (@args && defined $args[0] && $args[0] ne '') ? $args[0] : $nick;

    # Execute MODE -o
    $self->{irc}->send_message("MODE", undef, ($target_chan, "-o", $target_nick));
    logBot($self, $ctx->message, $target_chan, "deop", $target_chan, $target_nick);

    return $channel_obj->get_id;
}

# Invite a nick to a channel.
# Requires: authenticated user AND (Administrator+ OR channel-level >= 100).
sub userInviteChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require authentication (Context/User handles autologin already)
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " invite command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login <username> <password>"
        );
        return;
    }

    # Resolve target channel:
    # - if first arg is a #channel => use it
    # - else fallback to ctx->channel if it is a channel
    my $target_chan = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target_chan = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: invite [#channel] <nick>");
        return;
    }

    # Ensure the bot knows the channel BEFORE per-channel checks (avoid noisy SQL)
    my $channel_obj = $self->{channels}{lc $target_chan} || $self->{channels}{lc($target_chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }
    my $id_channel = $channel_obj->get_id;

    # Permission check:
    # - Administrator+ globally OR channel-level >= 100
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            my $uid = eval { $user->id } // 0;
            $has_chan_level = checkUserChannelLevel($self, $ctx->message, $target_chan, $uid, 100) ? 1 : 0;
            1;
        } or do {
            $self->{logger}->log(1, "userInviteChannel_ctx(): checkUserChannelLevel failed for $target_chan: $@");
            $has_chan_level = 0; # safe deny
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " invite command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target_chan";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Who to invite (default: caller)
    my $target_nick = (@args && defined $args[0] && $args[0] ne '') ? $args[0] : $nick;

    # Execute INVITE
    $self->{irc}->send_message("INVITE", undef, ($target_nick, $target_chan));
    logBot($self, $ctx->message, $target_chan, "invite", $target_chan, $target_nick);

    return $id_channel;
}

# Give +v (voice) to a user on a channel.
# Requires: authenticated user AND (Administrator+ OR channel-level >= 25)
sub userVoiceChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require authentication (Context/User already handled autologin)
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " voice command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged in to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login <username> <password>"
        );
        return;
    }

    # Resolve target channel:
    # - first argument if it is a #channel
    # - otherwise fallback to ctx->channel
    my $target_chan = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target_chan = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: voice [#channel] <nick>");
        return;
    }

    # Ensure the channel exists in bot memory (avoid useless SQL errors)
    my $channel_obj = $self->{channels}{lc $target_chan} || $self->{channels}{lc($target_chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }
    my $id_channel = $channel_obj->get_id;

    # Permission check:
    # - Administrator+ globally
    # - OR channel-level >= 25
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            my $uid = eval { $user->id } // 0;
            $has_chan_level = checkUserChannelLevel(
                $self, $ctx->message, $target_chan, $uid, 25
            ) ? 1 : 0;
            1;
        } or do {
            # Safe deny if channel-level check fails
            $self->{logger}->log(
                1,
                "userVoiceChannel_ctx(): checkUserChannelLevel failed for $target_chan: $@"
            );
            $has_chan_level = 0;
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " voice command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target_chan";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Target nick (+v); default is the caller
    my $target_nick = (@args && defined $args[0] && $args[0] ne '') ? $args[0] : $nick;

    # Execute MODE +v
    $self->{irc}->send_message("MODE", undef, ($target_chan, "+v", $target_nick));
    logBot($self, $ctx->message, $target_chan, "voice", $target_chan, $target_nick);

    return $id_channel;
}

# Remove +v (voice) from a user on a channel.
# Requires: authenticated user AND (Administrator+ OR channel-level >= 25)
sub userDevoiceChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require authentication (Context/User already handled autologin)
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " devoice command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged in to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login <username> <password>"
        );
        return;
    }

    # Resolve target channel:
    # - first argument if it is a #channel
    # - otherwise fallback to ctx->channel
    my $target_chan = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target_chan = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: devoice [#channel] <nick>");
        return;
    }

    # Ensure the channel exists in bot memory (avoid useless SQL errors)
    my $channel_obj = $self->{channels}{lc $target_chan} || $self->{channels}{lc($target_chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }
    my $id_channel = $channel_obj->get_id;

    # Permission check:
    # - Administrator+ globally
    # - OR channel-level >= 25
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            my $uid = eval { $user->id } // 0;
            $has_chan_level = checkUserChannelLevel(
                $self, $ctx->message, $target_chan, $uid, 25
            ) ? 1 : 0;
            1;
        } or do {
            # Safe deny if channel-level check fails
            $self->{logger}->log(
                1,
                "userDevoiceChannel_ctx(): checkUserChannelLevel failed for $target_chan: $@"
            );
            $has_chan_level = 0;
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " devoice command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target_chan";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Target nick (-v); default is the caller
    my $target_nick = (@args && defined $args[0] && $args[0] ne '') ? $args[0] : $nick;

    # Execute MODE -v
    $self->{irc}->send_message("MODE", undef, ($target_chan, "-v", $target_nick));
    logBot($self, $ctx->message, $target_chan, "devoice", $target_chan, $target_nick);

    return $id_channel;
}

# Kick a user from a channel, with an optional reason.
# Requires: authenticated user AND (Administrator+ OR channel-level >= 50)
sub userKickChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require authentication (Context/User already handled autologin)
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " kick command attempt (unauthenticated)";
        noticeConsoleChan($self, $notice);
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login <username> <password>"
        );
        return;
    }

    # Resolve target channel:
    # - If first arg is a #channel, use it
    # - Else fallback to ctx->channel if it's a #channel
    my $target_chan = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target_chan = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: kick [#channel] <nick> [reason]");
        return;
    }

    # Ensure the bot knows the channel BEFORE doing per-channel privilege checks
    my $channel_obj = $self->{channels}{lc $target_chan} || $self->{channels}{lc($target_chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }
    my $id_channel = $channel_obj->get_id;

    # Target nick is mandatory
    my $kick_nick = shift @args;
    unless (defined $kick_nick && $kick_nick ne '') {
        botNotice($self, $nick, "Syntax: kick [#channel] <nick> [reason]");
        return;
    }

    # Permission check:
    # - Administrator+ globally
    # - OR channel-level >= 50
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $has_chan_level = 0;
    unless ($is_admin) {
        eval {
            my $uid = eval { $user->id } // 0;
            $has_chan_level = checkUserChannelLevel(
                $self, $ctx->message, $target_chan, $uid, 50
            ) ? 1 : 0;
            1;
        } or do {
            # Safe deny if channel-level check fails
            $self->{logger}->log(
                1,
                "userKickChannel_ctx(): checkUserChannelLevel failed for $target_chan: $@"
            );
            $has_chan_level = 0;
        };
    }

    unless ($is_admin || $has_chan_level) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " kick command denied for user " . ($user->nickname // '?')
                   . " [level=$lvl] on $target_chan";
        noticeConsoleChan($self, $notice);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Optional reason
    my $reason = join(' ', @args);
    my $issuer = eval { $user->nickname } || $nick;
    my $final  = "(" . $issuer . ")" . (length($reason) ? " $reason" : "");

    # Execute KICK
    $self->{logger}->log(1, "$nick issued a kick $target_chan command");
    $self->{irc}->send_message("KICK", undef, ($target_chan, $kick_nick, $final));

    logBot($self, $ctx->message, $target_chan, "kick", $target_chan, $kick_nick, $reason);

    return $id_channel;
}

# =============================================================================
# Channel ban / kickban / unban commands
# =============================================================================

sub _channelban_reply {
    my ($ctx, $msg) = @_;
    botNotice($ctx->bot, $ctx->nick, $msg);
}

sub _channelban_resolve_channel {
    my ($ctx, $args_ref) = @_;

    my @args = @$args_ref;
    my $target_chan = '';

    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    }
    else {
        my $ctx_chan = $ctx->channel // '';
        $target_chan = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    @$args_ref = @args;
    return $target_chan;
}

sub _channelban_channel_obj {
    my ($self, $channel) = @_;
    return $self->{channels}{lc $channel} || $self->{channels}{lc($channel || '')};
}

sub _channelban_actor_level {
    my ($self, $ctx, $channel, $user) = @_;

    my $uid = eval { $user->id } // 0;
    my $level = 0;

    eval {
        my (undef, $chan_level) = getIdUserChannelLevel($self, eval { $user->nickname } || '', $channel);
        $level = int($chan_level || 0);
        1;
    } or do {
        $self->{logger}->log(1, "channelban: getIdUserChannelLevel failed for $channel: $@");
    };

    # Global Administrator+ remains a safe emergency bypass, but normal access
    # is channel-level based, Undernet-style.
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;
    $level = 500 if $is_admin && $level < 75;

    return $level;
}

sub _channelban_known_target_level {
    my ($self, $channel, $target) = @_;

    return unless defined $target && $target ne '';
    return if $target =~ /[!@*?]/;

    # Returns (row, error); a successful empty lookup retains implicit level 0.
    my ($sth, $row);
    my $ok = eval {
        my $dbh = Mediabot::Helpers::current_dbh($self) or die "target level database unavailable\n";
        $sth = $dbh->prepare(q{
        SELECT
            u.id_user,
            u.nickname,
            uc.level
        FROM USER u
        JOIN USER_CHANNEL uc ON uc.id_user = u.id_user
        JOIN CHANNEL c ON c.id_channel = uc.id_channel
        WHERE c.name = ?
          AND u.nickname = ?
        LIMIT 1
        }) or die "target level prepare failed: $DBI::errstr";
        $sth->execute($channel, $target)
            or die "target level execute failed: $DBI::errstr";
        $row = $sth->fetchrow_hashref;
        # An empty result means no channel level; a failed read does not.
        # Capture DBI's diagnostic before finish() can clear it.
        die "target level fetch failed: " . ($sth->errstr // 'unknown error')
            if $sth->can('err') && $sth->err;
        $sth->finish;
        1;
    };
    unless ($ok) {
        my $error = $@ || 'unknown database error';
        eval { $sth->finish } if $sth;
        $error =~ s/\s+/ /g;
        $self->{logger}->log(1, "channelban: target level lookup failed on $channel: $error")
            if $self->{logger};
        return (undef, 'Cannot verify target channel level; ban cancelled.');
    }

    return ($row, undef);
}

sub _channelban_latest_hostmask_for_nick {
    my ($self, $channel, $nick) = @_;
    return unless defined $nick && $nick =~ /\A[^!@*?\s]+\z/;

    # Examine only the newest observation. Filtering invalid rows in SQL
    # could silently resurrect a previous holder of this nickname.
    my ($sth, $hostmask, $age);
    my $ok = eval {
        my $dbh = Mediabot::Helpers::current_dbh($self) or die 'connection';
        $sth = $dbh->prepare(q{
            SELECT cl.userhost, TIMESTAMPDIFF(SECOND, cl.ts, NOW())
            FROM CHANNEL_LOG cl
            JOIN CHANNEL c ON c.id_channel = cl.id_channel
            WHERE c.name = ? AND cl.nick = ?
            ORDER BY cl.ts DESC, cl.id_channel_log DESC
            LIMIT 1
        }) or die 'prepare';
        $sth->execute($channel, $nick) or die 'execute';
        ($hostmask, $age) = $sth->fetchrow_array;
        die 'fetch' if $sth->err;
        1;
    };
    my $finished = !$sth || eval { $sth->finish };
    return unless $ok && $finished;
    return unless defined($age) && $age =~ /\A[0-9]+\z/ && $age <= 300;
    return unless defined($hostmask) && $hostmask =~ /\A\Q$nick\E![^!@\s*?]+\@[^!@\s*?]+\z/i;
    return $hostmask;
}

sub _channelban_parse_args {
    my ($self, $ctx, $args_ref, $need_target) = @_;

    my @args = @$args_ref;

    my $target = shift @args;
    if ($need_target && (!defined($target) || $target eq '')) {
        return (undef, "missing target");
    }

    my ($duration_arg, $level_arg);

    if (@args && $self->{channel_ban}->looks_like_duration($args[0])) {
        $duration_arg = shift @args;
    }

    if (@args && $self->{channel_ban}->looks_like_level($args[0])) {
        $level_arg = shift @args;
    }

    my $reason = join(' ', @args);
    $reason = undef if !defined($reason) || $reason eq '';

    return ({
        target       => $target,
        duration_arg => $duration_arg,
        level_arg    => $level_arg,
        reason       => $reason,
    }, undef);
}

sub _channelban_prepare {
    my ($ctx, %opts) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        _channelban_reply($ctx, "You must be logged to use this command.");
        return;
    }

    unless ($self->{channel_ban}) {
        _channelban_reply($ctx, "ChannelBan helper is not initialized.");
        return;
    }

    my $target_chan = _channelban_resolve_channel($ctx, \@args);
    unless ($target_chan =~ /^#/) {
        _channelban_reply($ctx, "Syntax: $opts{syntax}");
        return;
    }

    my $channel_obj = _channelban_channel_obj($self, $target_chan);
    unless ($channel_obj) {
        _channelban_reply($ctx, "Channel $target_chan does not exist");
        return;
    }

    my $id_channel = $channel_obj->get_id;

    my $actor_level = _channelban_actor_level($self, $ctx, $target_chan, $user);
    if ($actor_level < 75) {
        _channelban_reply($ctx, "Your channel level on $target_chan must be at least 75 to use ban commands.");
        return;
    }

    return ($self, $nick, $user, $target_chan, $id_channel, $actor_level, \@args);
}

# Do not retain an old transport through its write Future. NETWORK and
# CASEMAPPING can also change and revert without replacing the transport.
sub _channelban_session_guard {
    my ($self, $target) = @_;
    my $channel = _channelban_channel_obj($self, $target);
    my $bound = ref $channel;
    weaken($channel) if $bound;
    my $delivery = Mediabot::IRC::DeliveryContext::capture_delivery_context($self, $target);
    return if $delivery->{runtime} && !defined $delivery->{generation};
    weaken($delivery->{irc});
    my $epoch = $self->{_ban_identity_epoch} // 0;
    return sub {
        my ($action, $id) = @_;
        my $live = _channelban_channel_obj($self, $target);
        return 1 if ref($delivery->{irc})
            && ($self->{_ban_identity_epoch} // 0) == $epoch
            && (!$bound || ($channel && $live && refaddr($live) == refaddr($channel)))
            && Mediabot::IRC::DeliveryContext::delivery_context_current($self, $delivery);
        $self->{logger}->log(1, "channelban: ignored stale $action result for #$id");
        return 0;
    };
}

sub _channelban_apply {
    my ($ctx, %opts) = @_;

    my ($self, $nick, $user, $target_chan, $id_channel, $actor_level, $args_ref) =
        _channelban_prepare($ctx, syntax => $opts{syntax});

    return unless $self;

    my ($parsed, $parse_err) = _channelban_parse_args($self, $ctx, $args_ref, 1);
    if ($parse_err) {
        _channelban_reply($ctx, "Syntax: $opts{syntax}");
        return;
    }

    my $target = $parsed->{target};

    my ($duration_seconds, $duration_label, $duration_err) =
        $self->{channel_ban}->parse_duration($parsed->{duration_arg});

    if ($duration_err) {
        _channelban_reply($ctx, $duration_err);
        return;
    }

    my ($ban_level, $level_err) =
        $self->{channel_ban}->parse_ban_level($parsed->{level_arg}, $actor_level);

    if ($level_err) {
        _channelban_reply($ctx, $level_err);
        return;
    }

    my ($target_level_row, $target_level_error) =
        _channelban_known_target_level($self, $target_chan, $target);
    if ($target_level_error) {
        _channelban_reply($ctx, $target_level_error);
        return;
    }
    if ($target_level_row && defined $target_level_row->{level}) {
        my $target_level = int($target_level_row->{level});
        if ($target_level >= $actor_level) {
            _channelban_reply(
                $ctx,
                "Refusing to ban $target: target channel level ($target_level) is >= your level ($actor_level)."
            );
            return;
        }
    }

    my $mask = $self->{channel_ban}->normalize_mask($target);

    if (defined $mask && $mask !~ /[!@*?]/) {
        my $latest = _channelban_latest_hostmask_for_nick($self, $target_chan, $mask);
        unless ($latest) {
            _channelban_reply($ctx, "No verified hostmask for '$target' in the last 5 minutes. Check the current ident.");
            return;
        }

        my $resolved = $self->{channel_ban}->mask_from_hostmask($latest);
        unless ($resolved) {
            _channelban_reply($ctx, "Cannot build a safe mask for '$target'. IRCCloud requires an exact UID ident.");
            return;
        }

        $mask = $resolved;
    }

    if (my $mask_err = $self->{channel_ban}->validate_mask($mask)) {
        _channelban_reply($ctx, $mask_err);
        return;
    }

    # mb350-B1: on passe les secondes ; l'expiration est calculée côté SQL.
    my $issuer     = eval { $user->nickname } || $nick;
    my $uid        = eval { $user->id } || undef;
    my $reason     = $parsed->{reason};

    my $irc = $self->{irc};
    unless (eval { $irc->is_connected }) {
        _channelban_reply($ctx, "IRC unavailable. Ban not stored.");
        return;
    }
    my $current = _channelban_session_guard($self, $target_chan);
    unless ($current) {
        _channelban_reply($ctx, "Channel membership unavailable for $target_chan. Ban not stored.");
        return;
    }
    my $bans = $self->{channel_ban};
    my ($id_ban, $add_err) = eval {
        $bans->add_ban(
            id_channel      => $id_channel,
            mask            => $mask,
            ban_level       => $ban_level,
            reason          => $reason,
            created_by      => $uid,
            created_by_nick => $issuer,
            expires_seconds => $duration_seconds,
            source          => 'irc',
        );
    };
    if ($@ || (!$add_err && ($id_ban // '') !~ /\A[1-9][0-9]*\z/)) {
        $self->{logger}->log(1, "channelban: unconfirmed insert on $target_chan");
        _channelban_reply($ctx, "Ban storage unconfirmed. Check active bans before retrying.");
        return;
    }
    if ($add_err) {
        _channelban_reply($ctx, $add_err);
        return;
    }

    return unless $current->('ban', $id_ban);
    # A confirmed unban retires the whole pending write. A membership
    # change only retires its optional nick target, leaving the mask valid.
    my $ticket = { id_channel => $id_channel };
    $ticket->{expiry_mask} = $mask if $duration_seconds;
    if ($opts{kick} && $target !~ /[!@*?]/) {
        $ticket->{channel} = _join_ban_key($self, $target_chan);
        $ticket->{nick} = _join_ban_key($self, $target);
    }
    $self->{_pending_ban_writes}{$id_ban} = $ticket;
    my $release = sub {
        my $pending = $self->{_pending_ban_writes} or return;
        return unless $pending->{$id_ban} && $pending->{$id_ban} == $ticket;
        delete $pending->{$id_ban};
        delete $self->{_pending_ban_writes} unless keys %$pending;
        return 1;
    };
    my $live = sub {
        if ($ticket->{expired} || !$current->('ban', $id_ban)) {
            $release->();
            return;
        }
        my $pending = $self->{_pending_ban_writes} or return;
        return $pending->{$id_ban} && $pending->{$id_ban} == $ticket;
    };
    my $mode = eval { $irc->send_message("MODE", undef, $target_chan, "+b", $mask) };
    return _channelban_after_write($mode, sub {
        my ($sent) = @_;
        return unless $live->();
        unless ($sent) {
            $release->();
            # Never remove by mask or send a compensating MODE -b. Another
            # operator may have set the same mask independently.
            my ($rows, $error) = eval {
                $bans->mark_removed(
                    id_channel => $id_channel, selector => $id_ban,
                    removed_by => $uid, removed_by_nick => $issuer,
                    remove_reason => 'MODE +b write failed',
                );
            };
            my $detail = !$@ && !$error && defined($rows) && "$rows" eq '1'
                ? "Ban #$id_ban marked inactive."
                : "Database correction unconfirmed. Check ban #$id_ban.";
            $self->{logger}->log(1, "channelban: MODE +b write failed on $target_chan. $detail");
            _channelban_reply($ctx, "MODE +b write failed on $target_chan. $detail");
            return;
        }

        # A network service may mirror a public, already-authorized ban command.
        # Arm only after both durable storage and Mediabot's own MODE succeeded.
        # Fullop keeps this as a one-shot, short-lived delegation bound to the
        # channel and target host or UID; it never grants the service general privilege.
        if ($self->{fullop}) {
            my $ok = eval {
                $self->{fullop}->authorize_delegated_ban(
                    channel => $target_chan,
                    mask    => $mask,
                    ban_id  => $id_ban,
                );
                1;
            };
            if (!$ok) {
                (my $err = $@ || 'unknown error') =~ s/\s+/ /g;
                $self->{logger}->log(1,
                    "channelban: Fullop delegation could not be armed on $target_chan: $err");
            }
        }

        return unless $live->();
        my $duration_txt = $duration_label || 'permanent';
        my $msg = "Ban #$id_ban added on $target_chan: $mask level=$ban_level duration=$duration_txt";
        $msg .= " reason=$reason" if defined $reason && $reason ne '';

        _channelban_reply($ctx, $msg);
        return unless $live->();
        logBot($self, $ctx->message, $target_chan, "ban", $target_chan, $mask, $duration_txt, $ban_level);

        return unless $release->() && !$ticket->{expired};
        if ($opts{kick}) {
            return unless $current->('kickban', $id_ban);
            my $kick_nick = $target;
            if ($kick_nick =~ /[!@*?]/) {
                _channelban_reply($ctx, "Kick skipped: target is a mask, not a nick.");
                return $id_ban;
            }

            unless (defined $ticket->{nick}) {
                _channelban_reply($ctx, "Kick skipped: channel membership changed. Ban #$id_ban remains active.");
                return $id_ban;
            }
            my $kick_reason = "(" . $issuer . ")" . (defined($reason) && $reason ne '' ? " $reason" : " banned");
            my $kick = eval { $self->{irc}->send_message("KICK", undef, $target_chan, $kick_nick, $kick_reason) };
            _channelban_after_write($kick, sub {
                my ($kicked) = @_;
                return unless $current->('kickban', $id_ban);
                unless ($kicked) {
                    $self->{logger}->log(1, "channelban: KICK write failed on $target_chan for ban #$id_ban");
                    _channelban_reply($ctx, "KICK write failed. Ban #$id_ban remains active.");
                    return;
                }
                logBot($self, $ctx->message, $target_chan, "kickban", $target_chan, $kick_nick, $mask, $duration_txt, $ban_level);
            });
        }
        return $id_ban;
    });
}

# A completed transport write does not prove that the server accepted the mode.
sub _channelban_after_write {
    my ($write, $complete) = @_;
    if (ref($write) && eval { $write->isa('Future') }) {
        $write->on_ready(sub { $complete->($_[0]->is_done) });
        $write->retain unless $write->is_ready;
        return;
    }
    return $complete->($write ? 1 : 0);
}

# A +b write can finish after the targeted membership has ended. Keep
# only outstanding writes, scoped by channel and IRC nickname.
sub _join_ban_key {
    my ($self, $name) = @_;
    # Keep one folding rule for the entire lifetime of the pending keys.
    my $mapping = $self->{_join_kick_mapping} //=
        lc(eval { $self->{irc}->isupport('CASEMAPPING') } || 'rfc1459');
    return fold_irc($name, $mapping);
}

sub retire_join_kick {
    my ($self, $channel, $nick, $new_nick) = @_;
    return unless $self->{_join_kicks} || $self->{_pending_ban_writes};
    my $key = _join_ban_key($self, $nick);
    my $next = defined $new_nick ? _join_ban_key($self, $new_nick) : undef;
    return if defined $next && $next eq $key; # Same user, spelling change.
    if (my $manual = $self->{_pending_ban_writes}) {
        my $scope = defined $channel ? _join_ban_key($self, $channel) : undef;
        for my $id (keys %$manual) {
            my $target = $manual->{$id};
            next unless defined $target->{nick};
            next if defined $scope && $scope ne $target->{channel};
            delete $target->{nick} if !defined $nick || $key eq $target->{nick}
                || (defined $next && $next eq $target->{nick});
        }
    }
    my $pending = $self->{_join_kicks} or return;
    my @channels = defined $channel ? (_join_ban_key($self, $channel)) : keys %$pending;
    for my $ch (@channels) {
        my $entries = $pending->{$ch} or next;
        delete $entries->{$key};
        delete $entries->{$next} if defined $next;
        delete $pending->{$ch} if !defined $nick || !keys %$entries;
    }
    delete $self->{_join_kicks} unless keys %$pending;
}

# Capture matching writes before sending -b. Only these tickets can be
# retired when the write completes, even if a later ban reuses the ID.
sub pending_expiry_writes {
    my ($self, $channel, $ban) = @_;
    my @writes;
    if (my $manual = $self->{_pending_ban_writes}) {
        my $ticket = $manual->{$ban->{id_channel_ban}};
        push @writes, $ticket if $ticket && defined $ticket->{expiry_mask}
            && $ticket->{expiry_mask} eq $ban->{mask}
            && $ticket->{id_channel} eq $ban->{id_channel};
    }
    my $pending = $self->{_join_kicks} or return @writes;
    my $entries = $pending->{_join_ban_key($self, $channel)} or return @writes;
    push @writes, grep {
        defined($_->{expires_at}) && $_->{expires_at} eq $ban->{expires_at}
            && $_->{ban_id} eq $ban->{id_channel_ban}
            && $_->{id_channel} eq $ban->{id_channel}
            && $_->{mask} eq $ban->{mask}
    } values %$entries;
    return @writes;
}

# The expiry worker and manual removal both use the persisted mask verbatim.
sub enforce_join_ban {
    my ($self, $channel, $nick, $ban) = @_;
    my ($id, $mask, $reason) = @$ban{qw(id_channel_ban mask reason)};
    my $irc = $self->{irc} or return;
    my $current = _channelban_session_guard($self, $channel) or return;
    my $ch = _join_ban_key($self, $channel);
    my $key = _join_ban_key($self, $nick);
    my $token = { ban_id => $id, mask => $mask,
        id_channel => $ban->{id_channel}, expires_at => $ban->{expires_at} };
    $self->{_join_kicks}{$ch}{$key} = $token;
    my $mode = eval { $irc->send_message('MODE', undef, $channel, '+b', $mask) };
    _channelban_after_write($mode, sub {
        my ($sent) = @_;
        my $pending = $self->{_join_kicks} or return;
        my $entries = $pending->{$ch} or return;
        return unless $entries->{$key} && $entries->{$key} == $token;
        delete $entries->{$key};
        delete $pending->{$ch} unless keys %$entries;
        delete $self->{_join_kicks} unless keys %$pending;
        return if $token->{expired};
        return unless $current->('JOIN MODE', $id);
        unless ($sent) {
            $self->{logger}->log(1, "ChannelBan: JOIN MODE +b unconfirmed for #$id on $channel");
            return;
        }
        my $kick = eval { $self->{irc}->send_message('KICK', undef, $channel, $nick, $reason // 'Banned') };
        _channelban_after_write($kick, sub {
            my ($kicked) = @_;
            return unless $current->('JOIN KICK', $id);
            $self->{logger}->log($kicked ? 2 : 1, "ChannelBan: JOIN ban #$id on $channel "
                . ($kicked ? 'MODE and KICK sent' : 'KICK write failed'));
        });
    });
    return;
}

sub channelBan_ctx {
    my ($ctx) = @_;
    return _channelban_apply(
        $ctx,
        kick   => 0,
        syntax => "ban [#channel] <nick|mask> [duration] [level] [reason] — e.g. !ban badnick 2h | durations: 10m 2h 3d 1w perm"
    );
}

sub channelKickBan_ctx {
    my ($ctx) = @_;
    return _channelban_apply(
        $ctx,
        kick   => 1,
        syntax => "kickban [#channel] <nick|mask> [duration] [level] [reason] — e.g. !kickban badnick 2h spamming"
    );
}

sub channelBans_ctx {
    my ($ctx) = @_;

    my ($self, $nick, $user, $target_chan, $id_channel, $actor_level, $args_ref) =
        _channelban_prepare($ctx, syntax => "bans [#channel]");

    return unless $self;

    # A3: fetch up to 11 — detect overflow without loading all bans into memory
    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { _channelban_reply($ctx, 'Database unavailable.'); return; }
    my @bans = eval { $self->{channel_ban}->list_active_bans($id_channel, 11, 1) };
    if ($@) {
        _channelban_reply($ctx, "Active ban list unavailable for $target_chan.");
        return;
    }

    unless (@bans) {
        _channelban_reply($ctx, "No active bans on $target_chan.");
        return;
    }
    my $total_fetched = scalar(@bans);
    my $has_more = $total_fetched > 10;
    @bans = @bans[0..9] if $has_more;

    # B3/A3: prepare once outside the loop — avoids N prepare() calls
    my $sth_now = eval { $dbh->prepare('SELECT TIMESTAMPDIFF(SECOND, NOW(), ?) AS secs') };

    my $count = 0;
    for my $ban (@bans) {
        last if $count >= 10;
        $count++;

        my $expires_txt;
        if ($ban->{expires_at}) {
            my $secs = eval {
                $sth_now && $sth_now->execute($ban->{expires_at}) or die 'execute';
                my $r = $sth_now->fetchrow_hashref;
                die 'fetch' if $sth_now->err || !$r || ($r->{secs} // '') !~ /\A-?[0-9]+\z/;
                $r->{secs};
            };
            eval { $sth_now->finish } if $sth_now;
            if (!defined $secs) {
                $expires_txt = 'unavailable';
            } elsif ($secs <= 0) {
                $expires_txt = 'expiring soon';
            } else {
                # A4: show human-readable delta instead of absolute date
                my $d = int($secs / 86400);
                my $h = int(($secs % 86400) / 3600);
                my $m = int(($secs % 3600) / 60);
                $expires_txt = 'in ';
                $expires_txt .= "${d}d " if $d;
                $expires_txt .= "${h}h " if $h;
                $expires_txt .= "${m}m"  if $m || (!$d && !$h);
                $expires_txt =~ s/\s+$//;
            }
        } else {
            $expires_txt = 'permanent';
        }

        my $reason  = defined($ban->{reason}) && $ban->{reason} ne '' ? " reason=$ban->{reason}" : '';

        _channelban_reply(
            $ctx,
            sprintf(
                "#%s %s level=%s by=%s expires=%s%s",
                $ban->{id_channel_ban},
                $ban->{mask},
                $ban->{ban_level},
                $ban->{created_by_nick} || '?',
                $expires_txt,
                $reason
            )
        );
    }

    my $more_txt = $has_more ? " (more bans exist, showing first $count)" : '';
    _channelban_reply($ctx, "Showing $count active ban(s) on $target_chan.$more_txt");
    logBot($self, $ctx->message, $target_chan, "bans", $target_chan);

    return scalar(@bans);
}

# One persisted ban may have matched several JOINs before its removal.
sub _retire_unbanned_kicks {
    my ($self, $channel, $ban_id) = @_;
    my $pending = $self->{_join_kicks} or return;
    my $ch = _join_ban_key($self, $channel);
    my $entries = $pending->{$ch} or return;
    for my $key (keys %$entries) {
        delete $entries->{$key} if ($entries->{$key}{ban_id} // '') eq $ban_id;
    }
    delete $pending->{$ch} unless keys %$entries;
    delete $self->{_join_kicks} unless keys %$pending;
}

sub channelUnban_ctx {
    my ($ctx) = @_;

    my ($self, $nick, $user, $target_chan, $id_channel, $actor_level, $args_ref) =
        _channelban_prepare($ctx, syntax => "unban [#channel] <id|mask>");

    return unless $self;

    my @args = @$args_ref;
    my $selector = shift @args;

    unless (defined $selector && $selector =~ /\A[^\x00-\x20\x7f]{1,255}\z/) {
        _channelban_reply($ctx, "Syntax: unban [#channel] <id|mask>");
        return;
    }

    my $bans = $self->{channel_ban};
    my @matches = eval { $bans->active_unban_candidates($id_channel, $selector) };
    if ($@) {
        _channelban_reply($ctx, "Active ban lookup unavailable for $target_chan.");
        return;
    }
    unless (@matches) {
        _channelban_reply($ctx, "No active ban found for '$selector' on $target_chan.");
        return;
    }
    if (@matches > 1) {
        _channelban_reply($ctx, "Multiple active bans match on $target_chan. Specify a ban ID.");
        return;
    }
    my ($ban_id, $mask, $ban_level) = @{$matches[0]}{qw(id_channel_ban mask ban_level)};
    unless (($ban_id // '') =~ /\A[1-9][0-9]*\z/ && ($mask // '') =~ /\A[^\x00-\x20\x7f]{1,255}\z/
            && ($ban_level // '') =~ /\A[0-9]+\z/) {
        _channelban_reply($ctx, "Invalid ban record on $target_chan. No change made.");
        return;
    }
    if ($actor_level < $ban_level) {
        _channelban_reply($ctx, "Your channel level ($actor_level) is below this ban level ($ban_level).");
        return;
    }
    my $irc = $self->{irc};
    unless (eval { $irc->is_connected }) {
        _channelban_reply($ctx, "IRC unavailable. Ban record left active.");
        return;
    }

    my $issuer = eval { $user->nickname } || $nick;
    my $uid    = eval { $user->id } || undef;
    my $current = _channelban_session_guard($self, $target_chan);
    unless ($current) {
        _channelban_reply($ctx, "Channel membership unavailable for $target_chan. Ban record left active.");
        return;
    }
    my $complete = sub {
        my ($sent) = @_;
        return unless $current->('unban', $ban_id);
        unless ($sent) {
            $self->{logger}->log(1, "channelban: MODE -b write failed for #$ban_id on $target_chan");
            _channelban_reply($ctx, "IRC write failed. Ban record left active.");
            return;
        }
        my ($rows, $err) = eval {
            $bans->mark_removed(
                id_channel      => $id_channel,
                selector        => $ban_id,
                removed_by      => $uid,
                removed_by_nick => $issuer,
                remove_reason   => 'manual unban',
                expected_ban    => $matches[0],
            );
        };
        if ($@ || $err || !defined($rows) || "$rows" ne '1') {
            my $detail = !$@ && !$err && defined($rows) && "$rows" =~ /\A(?:0|0E0)\z/
                ? 'No active database row changed' : 'Database update unconfirmed';
            $self->{logger}->log(1, "channelban: $detail for #$ban_id on $target_chan");
            _channelban_reply($ctx, "MODE -b sent. $detail for ban #$ban_id on $target_chan.");
            return;
        }
        if (my $pending = $self->{_pending_ban_writes}) {
            my $ticket = $pending->{$ban_id};
            if ($ticket && $ticket->{id_channel} eq $id_channel) {
                delete $pending->{$ban_id};
                delete $self->{_pending_ban_writes} unless keys %$pending;
            }
        }
        _retire_unbanned_kicks($self, $target_chan, $ban_id);
        _channelban_reply($ctx, "MODE -b sent for $mask on $target_chan. Ban #$ban_id marked inactive.");
        logBot($self, $ctx->message, $target_chan, "unban", $target_chan, $mask);
        return $rows;
    };

    # A local write can finish later and does not imply server acceptance.
    my $write = eval { $irc->send_message('MODE', undef, $target_chan, '-b', $mask) };
    return _channelban_after_write($write, $complete);
}


# Set the topic of a channel if the user has the appropriate privileges
sub userTopicChannel {
    my ($self, $message, $sNick, $sChannel, @tArgs) = @_;

    my $prefix = eval { $message->prefix } // '';
    my $user   = eval { $self->get_user_from_message($message) };

    unless ($user) {
        $self->noticeConsoleChan("$prefix topic: no user object from get_user_from_message()");
        botNotice($self, $sNick, "Internal error: no user");
        return;
    }

    # --- Safe getters (compat champs/méthodes) ---
    my $uid        = eval { $user->id }                // eval { $user->{id_user} }       // 0;
    my $handle     = eval { $user->nickname }          // eval { $user->{nickname} }      // $sNick;
    my $auth       = eval { $user->auth }              // eval { $user->{auth} }          // 0;
    my $level      = eval { $user->level }             // eval { $user->{level} }         // undef;
    my $level_desc = eval { $user->level_description } // eval { $user->{level_desc} }    // 'unknown';

    $self->noticeConsoleChan("$prefix AUTH[topic-enter] uid=$uid nick=$handle auth=$auth level=$level_desc");

    # ---------- tentative d'auto-login si auth=0 ----------
    if (!$auth) {
        my ($username, @masks) = ('');
        my $dbh = _channel_command_dbh($self, $sNick) or return;
        eval {
            my $sth = $dbh->prepare("SELECT username FROM USER WHERE id_user=?");
            unless ($sth && $sth->execute($uid)) {
                $self->{logger}->log(1, "userTopicChannel() username SQL Error: $DBI::errstr")
                    if $self->{logger};
                $sth->finish if $sth;
                die "username lookup failed";
            }
            ($username) = $sth->fetchrow_array;
            $sth->finish if $sth;

            # Fetch hostmasks row-by-row instead of GROUP_CONCATing everything
            # into one large string.
            my $hm_sth = $dbh->prepare(
                "SELECT hostmask FROM USER_HOSTMASK WHERE id_user=? ORDER BY id_user_hostmask"
            );

            if ($hm_sth && $hm_sth->execute($uid)) {
                while (my ($mask) = $hm_sth->fetchrow_array) {
                    next unless defined($mask) && $mask ne '';
                    $mask =~ s/^\s+|\s+$//g;
                    push @masks, $mask if $mask ne '';
                }
                $hm_sth->finish;
            }
            else {
                $self->{logger}->log(1, "userTopicChannel() hostmask SQL Error: $DBI::errstr")
                    if $self->{logger};
                $hm_sth->finish if $hm_sth;
            }
        };

        my $userhost = $prefix; $userhost =~ s/^.*?!(.+)$/$1/;
        my $matched_mask;
        for my $mask (@masks) {
            my $re = do {
                my $q = quotemeta($mask);
                $q =~ s/\\\*/.*/g; # '*' -> '.*'
                $q =~ s/\\\?/./g;  # '?' -> '.'
                qr/^$q$/i;
            };
            if ($userhost =~ $re) { $matched_mask = $mask; last; }
        }

        $self->noticeConsoleChan("$prefix topic: auth=0; username='".($username//'')."'; mask check => ".($matched_mask ? "matched '$matched_mask'" : "no match"));

        if (defined $username && $username eq '#AUTOLOGIN#' && $matched_mask) {
            my ($ok,$why) = eval { $self->{auth}->maybe_autologin($user, $prefix) };
            $ok //= 0; $why //= ($@ ? "exception: $@" : "unknown");
            $self->noticeConsoleChan("$prefix topic: maybe_autologin => ".($ok?'OK':'NO')." ($why)");

            # rafraîchir l’état utilisateur
            $user  = eval { $self->get_user_from_message($message) } || $user;
            $auth  = eval { $user->auth } // eval { $user->{auth} } // 0;
            $level = eval { $user->level } // eval { $user->{level} } // $level;
            $level_desc = eval { $user->level_description } // eval { $user->{level_desc} } // $level_desc;
            $self->noticeConsoleChan("$prefix topic: after autologin => auth=$auth level=$level_desc");
        } else {
            $self->noticeConsoleChan("$prefix topic: autologin not eligible");
        }
    }

    # Abort if still not authenticated
    unless ($auth) {
        my $notice = "$prefix topic command attempt (unauthenticated)";
        $self->noticeConsoleChan($notice);
        botNotice($self, $sNick, "You must be logged to use this command - /msg " . $self->{irc}->nick_folded . " login <username> <password>");
        return;
    }

    # Extract channel from arguments if provided
    if (defined $tArgs[0] && $tArgs[0] =~ /^#/) {
        $sChannel = shift @tArgs;
    }

    unless (defined $sChannel) {
        botNotice($self, $sNick, "Syntax: topic #channel <topic>");
        return;
    }

    # Check permissions: Administrator or per-channel level >= 50
    my $user_id_for_check = eval { $user->id } // $uid;
    unless (
        checkUserLevel($self, $level, "Administrator")
        || checkUserChannelLevel($self, $message, $sChannel, $user_id_for_check, 50)
    ) {
        my $notice = "$prefix topic command attempt by $handle [level: $level_desc]";
        $self->noticeConsoleChan($notice);
        botNotice($self, $sNick, "Your level does not allow you to use this command.");
        return;
    }

    # Ensure a topic is provided
    unless (defined $tArgs[0] && $tArgs[0] ne "") {
        botNotice($self, $sNick, "Syntax: topic #channel <topic>");
        return;
    }

    # Get channel object and verify existence
    my $channel_obj = $self->{channels}{lc $sChannel};
    unless (defined $channel_obj) {
        botNotice($self, $sNick, "Channel $sChannel does not exist");
        return;
    }

    my $id_channel = $channel_obj->get_id;
    my $new_topic  = join(" ", @tArgs);

    # Log and send IRC topic command
    $self->{logger}->log(1, "$sNick issued a topic $sChannel command");
    $self->{irc}->send_message("TOPIC", undef, ($sChannel, $new_topic));
    logBot($self, $message, $sChannel, "topic", @tArgs);

    return $id_channel;
}

# Show available commands to the user for a specific channel (Context-based)
sub userShowcommandsChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Always-available public commands line
    my $public_line = "Level   0: access chaninfo login pass newpass ident showcommands";

    # If we can't resolve a user, show only public commands
    my $user = $ctx->user;
    unless ($user) {
        return queueBotNotices($self, $nick, $public_line);
    }

    # Require authentication to show level-dependent commands
    unless ($user->is_authenticated) {
        my $notice = ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick)
                   . " showcommands attempt (user "
                   . (eval { $user->nickname } || eval { $user->handle } || $nick)
                   . " is not logged in)";
        noticeConsoleChan($self, $notice);
        logBot($self, $ctx->message, $ctx->channel, "showcommands", @args);

        return queueBotNotices(
            $self,
            $nick,
            "You must be logged to see available commands for your level - /msg "
                . $self->{irc}->nick_folded
                . " login username password",
            $public_line,
        );
    }

    # Resolve target channel using all standard IRC channel prefixes.
    my $target = '';
    if (@args && isIrcChannelTarget($args[0])) {
        $target = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target = isIrcChannelTarget($ctx_chan) ? $ctx_chan : '';
    }

    unless (isIrcChannelTarget($target)) {
        botNotice($self, $nick, "Syntax: showcommands #channel");
        return;
    }

    # If the bot doesn't know this channel, don't try DB lookups (avoid noisy SQL)
    my $channel_obj = $self->{channels}{lc $target} || $self->{channels}{lc($target)};
    unless ($channel_obj) {
        return queueBotNotices(
            $self,
            $nick,
            "Channel $target does not exist",
            $public_line,
        );
    }

    # Global admin?
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    my $header = "Available commands on $target";
    $header .= " (because you are a global admin)" if $is_admin;

    noticeConsoleChan($self, ($ctx->message && $ctx->message->can('prefix') ? $ctx->message->prefix : $nick) . " showcommands on $target");
    logBot($self, $ctx->message, $target, "showcommands", $target);

    # Get user handle for channel-level lookup
    my $handle = eval { $user->handle }
              || eval { $user->nickname }
              || $nick;

    # Get user level on the channel (safe default 0)
    my (undef, $level) = eval { getIdUserChannelLevel($self, $handle, $target) };
    $level //= 0;

    my @lines = ($header);
    push @lines, "Level 500: part"            if ($is_admin || $level >= 500);
    push @lines, "Level 450: join chanset"    if ($is_admin || $level >= 450);
    push @lines, "Level 400: add del modinfo" if ($is_admin || $level >= 400);
    push @lines, "Level 100: op deop invite"  if ($is_admin || $level >= 100);
    push @lines, "Level  75: ban kickban kb unban bans" if ($is_admin || $level >= 75);
    push @lines, "Level  50: kick topic"      if ($is_admin || $level >= 50);
    push @lines, "Level  25: voice devoice"   if ($is_admin || $level >= 25);
    push @lines, $public_line;

    return queueBotNotices($self, $nick, @lines);
}

# Show detailed info about a registered channel (Context-based)
sub userChannelInfo_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Resolve target channel:
    # - If first arg is a #channel, use it
    # - Else fallback to ctx->channel if it's a #channel
    my $sChannel = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $sChannel = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $sChannel = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($sChannel =~ /^#/) {
        botNotice($self, $nick, "Syntax: chaninfo #channel");
        return;
    }

    # Require the channel to exist in the bot cache/hash first
    my $channel_obj = $self->{channels}{lc $sChannel} || $self->{channels}{lc($sChannel)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $sChannel does not exist");
        logBot($self, $ctx->message, $sChannel, "chaninfo", $sChannel);
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || 0;
    unless ($id_channel) {
        botNotice($self, $nick, "Internal error: channel object has no id for $sChannel");
        logBot($self, $ctx->message, $sChannel, "chaninfo", $sChannel);
        return;
    }

    # --- Main SQL query: channel info + owner (level 500) ---
    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $registration = Mediabot::Channel::Registration::read_for_info(
        $dbh, $id_channel,
    );
    my $sql1 = $registration->{sql};
    my $sth1 = $registration->{statement};
    if ($registration->{status} eq 'error') {
        $self->{logger}->log(1, "userChannelInfo_ctx() SQL Error: $DBI::errstr | Query: $sql1");
        botNotice($self, $nick, "Internal error (query failed).");
        $sth1->finish if $sth1;
        return;
    }

    my $ref = $registration->{row};
    $sth1->finish;

    unless ($ref) {
        botNotice($self, $nick, "The channel $sChannel doesn't appear to be registered");
        logBot($self, $ctx->message, $sChannel, "chaninfo", $sChannel);
        return;
    }

    my $sUsername     = $ref->{nickname}       // '?';
    my $sLastLogin    = defined $ref->{last_login}    ? $ref->{last_login}    : "Never";
    my $creation_date = defined $ref->{creation_date} ? $ref->{creation_date} : "Unknown";
    my $description   = defined $ref->{description}   ? $ref->{description}   : "No description";

    my $sKey      = defined $ref->{c_key}    ? $ref->{c_key}    : "Not set";
    my $chanmode  = defined $ref->{chanmode} ? $ref->{chanmode} : "Not set";
    my $sAutoJoin = ($ref->{auto_join} ? "True" : "False");
    my $timezone  = $ref->{timezone} || 'UTC';

    botNotice($self, $nick, "$sChannel is registered by $sUsername - last login: $sLastLogin");
    botNotice($self, $nick, "Creation date : $creation_date - Description : $description");
    botNotice($self, $nick, "Channel timezone : $timezone");

    # Optional Master+ info (no legacy checkUserLevel)
    my $user = $ctx->user;
    if ($user && $user->is_authenticated && eval { $user->has_level('Master') }) {
        botNotice($self, $nick, "Chan modes : $chanmode - Key : $sKey - Auto join : $sAutoJoin");
    }

    # --- List CHANSET flags (by channel id) ---
    my $flag_result = Mediabot::Channel::Flags::read_for_info(
        $dbh, $id_channel,
    );
    my $sql2 = $flag_result->{sql};
    my $sth2 = $flag_result->{statement};
    if ($flag_result->{status} ne 'error') {
        my $flags = '';
        my $hasFlags = 0;
        my $hasAntiFlood = 0;

        for my $r (@{$flag_result->{rows}}) {
            my $chanset = $r->{chanset};
            next unless defined $chanset && $chanset ne '';
            $flags .= "+$chanset ";
            $hasFlags = 1;
            $hasAntiFlood = 1 if $chanset =~ /AntiFlood/i;
        }
        $sth2->finish;

        botNotice($self, $nick, "Channel flags $flags") if $hasFlags;

        # If AntiFlood flag is present, fetch flood parameters
        if ($hasAntiFlood) {
            my $result = Mediabot::Channel::FloodRules::read_for_channel_info(
                $dbh, $id_channel,
            );
            my $sth3 = $result->{statement};
            my $sql3 = $result->{sql};
            if ($result->{status} ne 'error') {
                if (my $rf = $result->{row}) {
                    my $nbmsg_max  = $rf->{nbmsg_max};
                    my $duration   = $rf->{duration};
                    my $timetowait = $rf->{timetowait};
                    my $notif      = ($rf->{notification} ? "ON" : "OFF");

                    botNotice(
                        $self, $nick,
                        "Antiflood parameters : $nbmsg_max lines burst, full refill over $duration seconds, wait for $timetowait seconds, notification : $notif"
                    );
                } else {
                    botNotice($self, $nick, "Antiflood parameters : not set ?");
                }
                $sth3->finish;
            } else {
                $self->{logger}->log(1, "userChannelInfo_ctx() SQL Error: $DBI::errstr | Query: $sql3");
            }
        }
    } else {
        $self->{logger}->log(1, "userChannelInfo_ctx() SQL Error: $DBI::errstr | Query: $sql2");
    }

    logBot($self, $ctx->message, $sChannel, "chaninfo", $sChannel);
    return 1;
}

# Return detailed information about the currently authenticated user (Context-based)
sub channelStatLines_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Auth + level (Context handles the deny messaging cleanly)
    return unless $ctx->require_level("Administrator");
    my $user = $ctx->user;
    return unless $user;

    # Resolve target channel: first arg if #chan, else ctx->channel
    my $target_channel = '';
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_channel = shift @args;
    } else {
        my $ctx_chan = $ctx->channel // '';
        $target_channel = ($ctx_chan =~ /^#/) ? $ctx_chan : '';
    }

    unless ($target_channel =~ /^#/) {
        botNotice($self, $nick, "Usage: chanstatlines <#channel>");
        return;
    }

    # (small improvement) If we don't know the channel internally, say it early (no pointless SQL)
    my $chan_obj = $self->{channels}{lc $target_channel} || $self->{channels}{lc($target_channel)};
    unless ($chan_obj) {
        botNotice($self, $nick, "Channel $target_channel doesn't seem to be registered.");
        logBot($self, $ctx->message, undef, "chanstatlines", $target_channel, "No such channel");
        return;
    }

    my $sql = q{
        SELECT COUNT(*) AS nb_lines
        FROM CHANNEL_LOG CL
        JOIN CHANNEL C ON CL.id_channel = C.id_channel
        WHERE C.name = ?
          AND CL.ts > (NOW() - INTERVAL 1 HOUR)
    };

    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $sth = $dbh->prepare($sql);
    unless ($sth && $sth->execute($target_channel)) {
        $self->{logger}->log(1, "SQL Error: $DBI::errstr Query: $sql");
        botNotice($self, $nick, "Internal error (SQL).");
        $sth->finish if $sth;
        return;
    }

    my ($count) = $sth->fetchrow_array;
    $sth->finish;

    $count ||= 0;

    # (small improvement) Do NOT talk in-channel by default; report to the requester.
    # Avoids spamming the channel / leaking admin activity.
    my $msg =
        ($count == 0)
            ? "Last hour on $target_channel: 0 lines."
            : "Last hour on $target_channel: $count " . ($count == 1 ? "line" : "lines") . ".";

    botNotice($self, $nick, $msg);
    logBot($self, $ctx->message, undef, "chanstatlines", $target_channel, $count);

    return $count;
}

# Display top talkers in a channel during the last hour (Administrator+)
# Improvements:
# - Uses Context (auth/deny handled centrally)
# - Avoids spamming/embarrassing users: sends result to requester by NOTICE (and only posts in-channel if invoked in that channel)
# - Truncates to stay within a safe IRC line length (adds "...")
# - Early exit if channel not known by the bot (avoid noisy SQL / mismatched channel names)
sub mbDbChangeCategoryCommand_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;

    # Require authentication
    unless ($user && $user->is_authenticated) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        noticeConsoleChan($self, "$pfx chcatcmd attempt (not logged in)");
        botNotice($self, $nick, "You must be logged in to use this command.");
        return;
    }

    # Require Administrator+
    unless (eval { $user->has_level('Administrator') }) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        noticeConsoleChan($self, "$pfx chcatcmd attempt (Administrator required for " . ($user->nickname // '?') . " [$lvl])");
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Args
    unless (defined $args[0] && $args[0] ne '' && defined $args[1] && $args[1] ne '') {
        botNotice($self, $nick, "Syntax: chcatcmd <new_category> <command>");
        return;
    }

    my ($category_name, $command_name) = eval { map { normalize_name($_) } @args[0,1] };
    if ($@) {
        botNotice($self, $nick, 'Category and command must be valid UTF-8.');
        return;
    }

    # 1) Resolve category id
    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $sth = $dbh->prepare(
        "SELECT id_public_commands_category FROM PUBLIC_COMMANDS_CATEGORY WHERE description = ?"
    );
    unless ($sth && $sth->execute($category_name)) {
        $self->{logger}->log(1, "mbDbChangeCategoryCommand_ctx() SQL Error: $DBI::errstr Query: SELECT category");
        botNotice($self, $nick, "Database error while checking category.");
        $sth->finish if $sth;
        return;
    }

    my $cat = $sth->fetchrow_hashref();
    $sth->finish;

    unless ($cat && defined $cat->{id_public_commands_category}) {
        botNotice($self, $nick, "Category '$category_name' does not exist.");
        return;
    }

    my $category_id = $cat->{id_public_commands_category};

    # 2) Ensure command exists
    $sth = $dbh->prepare("SELECT id_public_commands FROM PUBLIC_COMMANDS WHERE command = ?");
    unless ($sth && $sth->execute($command_name)) {
        $self->{logger}->log(1, "mbDbChangeCategoryCommand_ctx() SQL Error: $DBI::errstr Query: SELECT command");
        botNotice($self, $nick, "Database error while checking command.");
        $sth->finish if $sth;
        return;
    }

    my $cmd = $sth->fetchrow_hashref();
    $sth->finish;

    unless ($cmd && defined $cmd->{id_public_commands}) {
        botNotice($self, $nick, "Command '$command_name' does not exist.");
        return;
    }

    # 3) Update category
    $sth = $dbh->prepare(
        "UPDATE PUBLIC_COMMANDS SET id_public_commands_category = ? WHERE command = ?"
    );
    unless ($sth && $sth->execute($category_id, $command_name)) {
        $self->{logger}->log(1, "mbDbChangeCategoryCommand_ctx() SQL Error: $DBI::errstr Query: UPDATE command category");
        botNotice($self, $nick, "Failed to update category for '$command_name'.");
        $sth->finish if $sth;
        return;
    }
    $sth->finish if $sth;

    botNotice($self, $nick, "Category changed to '$category_name' for command '$command_name'.");
    logBot($self, $ctx->message, $ctx->channel, "chcatcmd", "Changed category to '$category_name' for '$command_name'");

    return 1;
}

# Show the most frequently used phrases by a given nick on a given channel
# Requires: authenticated + Administrator+
sub mbDbCheckHostnameNickChan_ctx {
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
        noticeConsoleChan($self, "$pfx checkhostchan attempt (unauthenticated " . ($user->nickname // '?') . ")");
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
        noticeConsoleChan($self, "$pfx checkhostchan attempt (Administrator required for " . ($user->nickname // '?') . " [$lvl])");
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Resolve target channel:
    # - If first arg is a #channel, use it
    # - Else fallback to ctx->channel
    my $target_chan;
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    } else {
        my $cc = $ctx->channel // '';
        $target_chan = ($cc =~ /^#/) ? $cc : undef;
    }

    unless (defined $target_chan && $target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: checkhostchan [#channel] <hostname>");
        return;
    }

    # Hostname argument
    my $hostname = (defined $args[0] && $args[0] ne '') ? $args[0] : '';
    $hostname =~ s/^\s+|\s+$//g;

    unless ($hostname ne '') {
        botNotice($self, $nick, "Syntax: checkhostchan [#channel] <hostname>");
        return;
    }

    # Ensure the bot knows this channel (avoid noisy SQL / ambiguous errors elsewhere)
    my $channel_obj = $self->{channels}{lc $target_chan} || $self->{channels}{lc($target_chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || 0;
    unless ($id_channel) {
        botNotice($self, $nick, "Channel $target_chan does not exist");
        return;
    }

    # Output destination:
    # - If command issued in private, reply by notice
    # - Else reply in channel
    my $is_private = !defined($ctx->channel) || $ctx->channel eq '';
    my $dest_chan  = $ctx->channel // $target_chan;

    # Optimization:
    # - Avoid JOIN on CHANNEL.name, use id_channel directly
    # - Avoid SUBSTRING_INDEX (it forces computation per row)
    #   Use LIKE on userhost tail: '%@hostname' (still wildcard, but cheaper than SUBSTRING_INDEX)
    #
    # Best real optimization long-term:
    #   store host separately (or generated column) + index it.
    my $sql = <<'SQL';
SELECT nick, COUNT(*) AS hits
FROM CHANNEL_LOG
WHERE id_channel = ?
  AND userhost IS NOT NULL
  AND userhost LIKE ? ESCAPE '!'
GROUP BY nick
ORDER BY hits DESC
LIMIT 10
SQL

    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $sth = $dbh->prepare($sql);
    unless ($sth) {
        $self->{logger}->log(1, "mbDbCheckHostnameNickChan_ctx(): failed to prepare SQL");
        return;
    }

    # Match host suffix inside full userhost like 'nick!ident@host'.
    # Escape user input so '%' and '_' are treated literally.
    my $hostname_like = $hostname;
    $hostname_like =~ s/!/!!/g;
    $hostname_like =~ s/%/!%/g;
    $hostname_like =~ s/_/!_/g;

    my $mask = '%@' . $hostname_like;

    unless ($sth && $sth->execute($id_channel, $mask)) {
        $self->{logger}->log(1, "mbDbCheckHostnameNickChan_ctx() SQL Error: $DBI::errstr Query: $sql");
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
        my $resp = "No result found for hostname $hostname on $target_chan.";

        if ($is_private) {
            botNotice($self, $nick, $resp);
        }
        else {
            botPrivmsg($self, $dest_chan, $resp);
        }

        logBot($self, $ctx->message, $dest_chan, "checkhostchan", $hostname);
        return 1;
    }

    my @items = map { "$_->[0]($_->[1])" } @rows;
    my $count = scalar(@items);
    my $summary = "Nicks for host $hostname on $target_chan: $count result(s), showing max 10";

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
        my $line  = sprintf("checkhostchan[%02d/%02d]: %s", $page, $total_pages, join(' ', @chunk));

        if (length($line) > 360) {
            $line = truncate_utf8($line, 357);
        }

        botNotice($self, $nick, $line);
        $page++;
    }

    logBot($self, $ctx->message, $dest_chan, "checkhostchan", $hostname);
    return 1;
}

# access [#channel] <handle|=nick>
# A private request needs an explicit channel. Only =nick requires WHOIS.
sub userAccessChannel_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $here = $ctx->channel // '';
    my $chan = @args && ($args[0] // '') =~ /^#/ ? shift @args : $here;
    my $target = $args[0] // '';

    unless ($chan =~ /^#./ && length($target) && $target ne '=') {
        my $syntax = $here =~ /^#./ ? '[#channel]' : '#channel';
        botNotice($self, $nick, "Syntax: access $syntax <handle|=nick>");
        return;
    }

    if (substr($target, 0, 1) eq '=') {
        Mediabot::Helpers::start_user_whois($ctx, 'userAccessChannel', substr($target, 1), $chan);
        return;
    }

    my $dbh = Mediabot::Helpers::current_dbh($self);
    my $lines = Mediabot::Helpers::channel_access_notices($dbh, $chan, $target);
    unless ($lines) {
        $self->{logger}->log(1, 'Channel access lookup failed') if $self->{logger};
        botNotice($self, $nick, 'access: database unavailable.');
        return;
    }

    botNotice($self, $nick, $_) for @$lines;
    eval { logBot($self, $ctx->message, $chan, 'access', $chan, $target); 1 }
        or $self->{logger}->log(1, 'Channel access audit failed');
    return;
}

# Get user channel level by channel name and nick handle
sub channelNickList_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;
    unless ($user) {
        botNotice($self, $nick, "Unable to identify you.");
        return;
    }

    # Auth required
    unless ($user->is_authenticated) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        noticeConsoleChan($self, "$pfx nicklist attempt (unauthenticated " . ($user->nickname // '?') . ")");
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Admin required
    unless (eval { $user->has_level('Administrator') }) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        noticeConsoleChan($self, "$pfx nicklist attempt (Administrator required for " . ($user->nickname // '?') . " [$lvl])");
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Resolve target channel:
    # - If first arg has a supported IRC channel prefix, use it
    # - Else fallback to ctx->channel (only if it's a channel)
    my $target_chan = '';
    if (@args && Mediabot::IRC::Target::is_channel($args[0])) {
        $target_chan = shift @args;
    } else {
        my $cc = $ctx->channel // '';
        $target_chan = Mediabot::IRC::Target::is_channel($cc) ? $cc : '';
    }

    unless (Mediabot::IRC::Target::is_channel($target_chan)) {
        botNotice($self, $nick, "Syntax: nicklist #channel");
        return;
    }

    # Normalize
    $target_chan =~ s/^\s+|\s+$//g;
    my $target_lc = lc($target_chan);

    # Fetch from memory (try exact, then lc)
    my $nicklist_ref = $self->{hChannelsNicks}{$target_chan}
                    || $self->{hChannelsNicks}{$target_lc};

    unless ($nicklist_ref && ref($nicklist_ref) eq 'ARRAY') {
        $self->{logger}->log(2, "nicklist requested for unknown channel $target_chan");
        botNotice($self, $nick, "No nicklist known for $target_chan.");
        logBot($self, $ctx->message, undef, "nicklist", $target_chan);
        return;
    }

    my @nicks = grep { defined($_) && $_ ne '' } @$nicklist_ref;
    unless (@nicks) {
        botNotice($self, $nick, "Nicklist for $target_chan is empty.");
        logBot($self, $ctx->message, undef, "nicklist", $target_chan);
        return;
    }

    # Paginated output: stable, readable, no silent truncation of the full list.
    my $count = scalar(@nicks);
    botNotice($self, $nick, "Users on $target_chan: $count result(s)");

    my $per_line = 10;
    # MB1044: pack whole nicknames before numbering pages. Truncating a
    # ten-nick slice lost its tail; character length also missed UTF-8 bytes.
    # At most $count pages are needed, so this label reserves enough digits.
    my $body_budget = 360 - _irc_wire_bytes(sprintf('nicklist[%02d/%02d]: ', $count, $count));
    my (@pages, @chunk);
    for my $entry (@nicks) {
        if (@chunk && (@chunk >= $per_line
                || _irc_wire_bytes(join(' ', @chunk, $entry)) > $body_budget)) {
            push @pages, join(' ', @chunk);
            @chunk = ();
        }
        push @chunk, $entry;
    }
    push @pages, join(' ', @chunk) if @chunk;
    my $total_pages = scalar @pages;
    my $page = 1;
    for my $body (@pages) {
        my $line = sprintf("nicklist[%02d/%02d]: %s", $page, $total_pages, $body);
        botNotice($self, $nick, $line);
        $page++;
    }

    $self->{logger}->log(4, "nicklist $target_chan => $count users");
    logBot($self, $ctx->message, undef, "nicklist", $target_chan);

    return 1;
}

# /rnick [#channel]
# Returns a random nick from the bot's memory list for a given channel (hChannelsNicks)
# Requires: authenticated + Administrator+
sub randomChannelNick_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;
    unless ($user) {
        botNotice($self, $nick, "Unable to identify you.");
        return;
    }

    # Auth required
    unless ($user->is_authenticated) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        noticeConsoleChan($self, "$pfx rnick attempt (unauthenticated " . ($user->nickname // '?') . ")");
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        return;
    }

    # Admin required
    unless (eval { $user->has_level('Administrator') }) {
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        noticeConsoleChan($self, "$pfx rnick attempt (Administrator required for " . ($user->nickname // '?') . " [$lvl])");
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # Resolve target channel:
    # - If first arg has a supported IRC channel prefix, use it
    # - Else fallback to ctx->channel (only if it's a channel)
    my $target_chan = '';
    if (@args && Mediabot::IRC::Target::is_channel($args[0])) {
        $target_chan = shift @args;
    } else {
        my $cc = $ctx->channel // '';
        $target_chan = Mediabot::IRC::Target::is_channel($cc) ? $cc : '';
    }

    unless (Mediabot::IRC::Target::is_channel($target_chan)) {
        botNotice($self, $nick, "Syntax: rnick #channel");
        return;
    }

    # Normalize
    $target_chan =~ s/^\s+|\s+$//g;
    my $target_lc = lc($target_chan);

    # Fetch from memory (try exact, then lc)
    my $nicklist_ref = $self->{hChannelsNicks}{$target_chan}
                    || $self->{hChannelsNicks}{$target_lc};

    unless ($nicklist_ref && ref($nicklist_ref) eq 'ARRAY') {
        botNotice($self, $nick, "No known nicklist for $target_chan.");
        $self->{logger}->log(2, "rnick: no nicklist for $target_chan");
        logBot($self, $ctx->message, undef, "rnick", $target_chan);
        return;
    }

    # Sanitize list (avoid empty/undef)
    my @pool = grep { defined($_) && $_ ne '' } @$nicklist_ref;

    unless (@pool) {
        botNotice($self, $nick, "Nicklist for $target_chan is empty.");
        $self->{logger}->log(2, "rnick: empty nicklist for $target_chan");
        logBot($self, $ctx->message, undef, "rnick", $target_chan);
        return;
    }

    my $random_nick = $pool[ int(rand(@pool)) ];

    botNotice($self, $nick, "Random nick on $target_chan: $random_nick");
    $self->{logger}->log(4, "rnick $target_chan => $random_nick");
    logBot($self, $ctx->message, undef, "rnick", $target_chan);

    return 1;
}

# Get a random nick from a channel's nick list
sub channelAddBadword_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;

    # Require authentication
    unless ($user && $user->is_authenticated) {
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        noticeConsoleChan($self, "$pfx addbadword command attempt (unauthenticated)");
        return;
    }

    # Master only
    unless (eval { $user->has_level('Master') } ) {
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || 'unknown';
        noticeConsoleChan($self, "$pfx addbadword command attempt (level [Master] required for " . ($user->nickname // '?') . " [$lvl])");
        return;
    }

    # Resolve target channel:
    # - If first arg has a supported IRC channel prefix, use it
    # - else fallback to ctx->channel
    my $chan;
    if (@args && Mediabot::IRC::Target::is_channel($args[0])) {
        $chan = shift @args;
    } else {
        my $cc = $ctx->channel // '';
        $chan = Mediabot::IRC::Target::is_channel($cc) ? $cc : undef;
    }

    unless (Mediabot::IRC::Target::is_channel($chan)) {
        botNotice($self, $nick, "Syntax: addbadword <#channel> <badword>");
        return;
    }

    # Channel must be registered in memory
    my $channel_obj = $self->{channels}{lc $chan} || $self->{channels}{lc($chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $chan is not registered");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || 0;
    unless ($id_channel) {
        botNotice($self, $nick, "Channel $chan is not registered");
        return;
    }

    # Badword text
    my $badword = join(" ", grep { defined && $_ ne '' } @args);
    $badword =~ s/^\s+|\s+$//g;

    unless ($badword ne '') {
        botNotice($self, $nick, "Syntax: addbadword <#channel> <badword>");
        return;
    }

    # Use the registered display name for compatibility cleanup; outgoing
    # rules are keyed by its lowercase channel identity (MB1098).
    my $canon_chan = eval { $channel_obj->get_name } || $chan;

    # Already exists?
    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $result = Mediabot::Channel::Badwords::find_for_add($dbh, $id_channel, $badword);
    my $sth = $result->{statement};
    unless ($result->{ok}) {
        $self->{logger}->log(1, "channelAddBadword_ctx() SQL Error: $DBI::errstr");
        $sth->finish if $sth;
        return;
    }

    # MB1374: a failed fetch is neither an absent word nor a confirmed row.
    # Capture the diagnostic before finish() can clear it, including RaiseError.
    my $ref;
    my $read_ok = eval {
        $ref = $sth->fetchrow_hashref();
        die "badword lookup fetch failed\n" if $sth->err;
        1;
    };
    unless ($read_ok) {
        eval { $sth->finish };
        $self->{logger}->log(1, 'channelAddBadword_ctx() badword lookup failed.');
        botNotice($self, $nick, 'Database error.');
        return;
    }
    if ($ref) {
        # mb162-B1: pas d'invalidation de cache ici — rien n'a change en DB.
        # L'ancien code invalidait le cache dans CETTE branche (no-op) et
        # oubliait de le faire apres l'INSERT (la branche qui change les
        # donnees). Resultat : un badword fraichement ajoute n'etait pas
        # filtre pendant jusqu'a 5 minutes (TTL du cache botPrivmsg).
        botNotice($self, $nick, "Badword [$ref->{id_badwords}] '$ref->{badword}' is already defined on $chan");
        logBot($self, $ctx->message, $chan, "addbadword", "$chan $badword");
        $sth->finish;
        return;
    }
    $sth->finish;

    # Insert
    $result = Mediabot::Channel::Badwords::insert($dbh, $id_channel, $badword);
    $sth = $result->{statement};
    unless ($result->{ok}) {
        $self->{logger}->log(1, "channelAddBadword_ctx() SQL Error: $DBI::errstr");
        $sth->finish if $sth;
        return;
    }

    # mb162-B1: invalider le cache botPrivmsg APRES l'insertion reussie, pour
    # que le nouveau badword soit filtre immediatement (au lieu d'attendre
    # l'expiration du TTL 5 min).
    Mediabot::IRC::OutputRules::invalidate($self, $canon_chan) if $self->{_output_rules};
    delete $self->{_badword_cache}{lc($canon_chan)};
    delete $self->{_badword_cache}{$canon_chan};
    delete $self->{_badword_cache}{$chan} if $chan ne $canon_chan;

    botNotice($self, $nick, "Added badword '$badword' to $chan");
    logBot($self, $ctx->message, $chan, "addbadword", "$chan $badword");
    $sth->finish if $sth;

    return 1;
}

# Remove a badword from a channel
sub channelRemBadword_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    my $user = $ctx->user;

    # Require authentication
    unless ($user && $user->is_authenticated) {
        botNotice(
            $self, $nick,
            "You must be logged to use this command - /msg "
            . $self->{irc}->nick_folded
            . " login username password"
        );
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        noticeConsoleChan($self, "$pfx rembadword command attempt (unauthenticated)");
        return;
    }

    # Master only
    unless (eval { $user->has_level('Master') }) {
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        my $pfx = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // $nick) : $nick;
        my $lvl = eval { $user->level_description } || eval { $user->level } || 'unknown';
        noticeConsoleChan($self, "$pfx rembadword command attempt (level [Master] required for " . ($user->nickname // '?') . " [$lvl])");
        return;
    }

    # Resolve target channel
    my $chan;
    if (@args && Mediabot::IRC::Target::is_channel($args[0])) {
        $chan = shift @args;
    } else {
        my $cc = $ctx->channel // '';
        $chan = Mediabot::IRC::Target::is_channel($cc) ? $cc : undef;
    }

    unless (Mediabot::IRC::Target::is_channel($chan)) {
        botNotice($self, $nick, "Syntax: rembadword <#channel> <badword>");
        return;
    }

    # Channel must be registered in memory
    my $channel_obj = $self->{channels}{lc $chan} || $self->{channels}{lc($chan)};
    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $chan is not registered");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || 0;
    unless ($id_channel) {
        botNotice($self, $nick, "Channel $chan is not registered");
        return;
    }

    # Badword text
    my $badword = join(" ", grep { defined && $_ ne '' } @args);
    $badword =~ s/^\s+|\s+$//g;

    unless ($badword ne '') {
        botNotice($self, $nick, "Syntax: rembadword <#channel> <badword>");
        return;
    }

    # Find badword id
    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $result = Mediabot::Channel::Badwords::find_for_remove($dbh, $id_channel, $badword);
    my $sql_sel = $result->{sql};
    my $sth = $result->{statement};
    unless ($result->{ok}) {
        $self->{logger}->log(1, "channelRemBadword_ctx() SQL Error: $DBI::errstr Query: $sql_sel");
        $sth->finish if $sth;
        return;
    }

    # MB1374: do not delete or report a normal no-op after an uncertain read.
    my $ref;
    my $read_ok = eval {
        $ref = $sth->fetchrow_hashref();
        die "badword lookup fetch failed\n" if $sth->err;
        1;
    };
    unless ($read_ok) {
        eval { $sth->finish };
        $self->{logger}->log(1, 'channelRemBadword_ctx() badword lookup failed.');
        botNotice($self, $nick, 'Database error.');
        return;
    }
    $sth->finish;

    unless ($ref && $ref->{id_badwords}) {
        botNotice($self, $nick, "Badword '$badword' is not set on $chan");
        return 0;
    }

    my $id_badwords = $ref->{id_badwords};

    # Delete
    $result = Mediabot::Channel::Badwords::delete_by_id($dbh, $id_badwords);
    my $sql_del = $result->{sql};
    $sth = $result->{statement};
    unless ($result->{ok}) {
        $self->{logger}->log(1, "channelRemBadword_ctx() SQL Error: $DBI::errstr Query: $sql_del");
        $sth->finish if $sth;
        return;
    }

    # Invalidate the shared identity after a confirmed deletion, while
    # retaining cleanup of the historical display/typed spellings.
    my $canon_chan = eval { $channel_obj->get_name } || $chan;
    Mediabot::IRC::OutputRules::invalidate($self, $canon_chan) if $self->{_output_rules};
    delete $self->{_badword_cache}{lc($canon_chan)};
    delete $self->{_badword_cache}{$canon_chan};
    delete $self->{_badword_cache}{$chan} if $chan ne $canon_chan;
    botNotice($self, $nick, "Removed badword '$badword' from $chan");
    logBot($self, $ctx->message, $chan, "rembadword", "$chan $badword");
    $sth->finish if $sth;

    return 1;
}

# Check if a message is from an ignored user
sub setChannelAntiFloodParams_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;        # caller IRC nick
    my $channel = $ctx->channel;     # may be undef in private
    my $message = $ctx->message;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    return unless $ctx->require_level('Master');

    my $user   = $ctx->user;
    my $handle = eval { $user->nickname } || $nick;



    # ---------------------------------------------------------
    # Resolve target channel
    # - If first argument is a #channel, use it
    # - Else fallback to context channel
    # ---------------------------------------------------------
    my $target_channel = undef;

    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_channel = shift @args;
    } else {
        my $cc = $channel // '';
        $target_channel = ($cc =~ /^#/) ? $cc : undef;
    }

    unless ($target_channel) {
        botNotice($self, $nick, "Undefined channel.");
        botNotice($self, $nick, "Syntax: antifloodset [#channel] <max_msg> <period_sec> <wait_sec>");
        return;
    }

    # ---------------------------------------------------------
    # Resolve channel object from in-memory map
    # ---------------------------------------------------------
    my $channel_obj = $self->{channels}{lc $target_channel}
                   || $self->{channels}{lc $target_channel};

    unless ($channel_obj) {
        botNotice($self, $nick, "Channel $target_channel is not registered.");
        return;
    }

    my $id_channel = eval { $channel_obj->get_id } || 0;
    unless ($id_channel) {
        botNotice($self, $nick, "Channel $target_channel is not registered.");
        return;
    }

    # ---------------------------------------------------------
    # If no args: display current antiflood parameters
    # ---------------------------------------------------------
    if (@args == 0) {
        $self->{logger}->log(4, "Fetching antiflood settings for $target_channel");

        my $dbh = _channel_command_dbh($self, $nick) or return;
        my $result = Mediabot::Channel::FloodRules::read_for_display(
            $dbh, $target_channel
        );
        my $sth = $result->{statement};
        if ($result->{status} eq 'error') {
            $self->{logger}->log(1, "SQL Error: $DBI::errstr");
            $sth->finish if $sth;
            return;
        }

        if (my $row = $result->{row}) {
            my $max    = $row->{nbmsg_max}  // 0;
            my $period = $row->{duration}   // 0;
            my $wait   = $row->{timetowait} // 0;

            my $msg = "antifloodset for $target_channel: "
                    . "$max lines burst, full refill over $period seconds"
                    . ", wait $wait second"    . ($wait   == 1 ? "" : "s")
                    . " if breached";

            botNotice($self, $nick, $msg);
        } else {
            botNotice($self, $nick, "No antiflood settings found for $target_channel");
        }

        $sth->finish if $sth;
        return 0;
    }

    # ---------------------------------------------------------
    # We expect 3 numeric arguments: <max_msg> <period_sec> <wait_sec>
    # ---------------------------------------------------------
    for my $i (0..2) {
        unless (defined($args[$i]) && $args[$i] =~ /^\d+$/) {
            botNotice($self, $nick, "Syntax: antifloodset [#channel] <max_msg> <period_sec> <wait_sec>");
            return;
        }
    }

    my ($max_msg, $period_sec, $wait_sec) = @args[0..2];

    # ---------------------------------------------------------
    # Check that AntiFlood is enabled via chanset
    # ---------------------------------------------------------
    my $id_chanset    = getIdChansetList($self, "AntiFlood");
    my $id_channelset = $id_chanset ? getIdChannelSet($self, $target_channel, $id_chanset) : undef;

    unless ($id_chanset && $id_channelset) {
        botNotice($self, $nick, "You must enable AntiFlood first: chanset $target_channel +AntiFlood");
        return;
    }

    # ---------------------------------------------------------
    # Update CHANNEL_FLOOD values for this channel
    # ---------------------------------------------------------
    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $result = Mediabot::Channel::FloodRules::write(
        $dbh, $id_channel, $max_msg, $period_sec, $wait_sec
    );
    if ($result->{status} eq 'prepare_error') {
        $self->{logger}->log(1, "SQL Error (prepare): $DBI::errstr");
        return;
    }

    my $sth = $result->{statement};
    if ($result->{status} eq 'updated') {
        $sth->finish;

        # mb162-B2: invalider le cache runtime de checkAntiFlood. Sans ca,
        # les nouveaux parametres ne prenaient effet qu'a l'expiration du
        # TTL du cache _af_params (OUTPUT_PARAMS_CACHE_TTL, 60s par defaut
        # mais configurable jusqu'a 24h) — silencieusement. On invalide la
        # toutes les casses du meme canal, plus _chan_flood_conf (overrides
        # per-channel de checkChanFlood) par coherence.
        my $canon_chan = eval { $channel_obj->get_name } || $target_channel;
        Mediabot::IRC::OutputRules::invalidate($self, $canon_chan) if $self->{_output_rules};
        my %channel_keys = map { lc($_) => 1 } ($canon_chan, $target_channel);
        for my $cache (qw(_af_params _chan_flood_conf)) {
            next unless $self->{$cache};
            for my $key (keys %{ $self->{$cache} }) {
                delete $self->{$cache}{$key} if $channel_keys{lc $key};
            }
        }

        botNotice(
            $self,
            $nick,
            "Antiflood parameters set for $target_channel: "
              . "$max_msg lines burst, full refill over $period_sec sec, wait $wait_sec sec"
        );
        return 0;
    } else {
        $self->{logger}->log(1, "SQL Error (execute): $DBI::errstr");
        $sth->finish;
        return;
    }
}

# Get the owner of a channel
sub getChannelOwner {
	my ($self, $sChannel) = @_;

	my $channel_obj = $self->{channels}{lc $sChannel};

	unless (defined $channel_obj) {
		$self->{logger}->log(1, "getChannelOwner() unknown channel: $sChannel");
		return undef;
	}

	my $id_channel = $channel_obj->get_id;

	my $sQuery = "SELECT USER.nickname FROM USER JOIN USER_CHANNEL ON USER_CHANNEL.id_user = USER.id_user WHERE USER_CHANNEL.id_channel = ? AND USER_CHANNEL.level = 500";
	my $dbh = Mediabot::Helpers::current_dbh($self) or return undef;
	my $sth = $dbh->prepare($sQuery);

	unless ($sth && $sth->execute($id_channel)) {
		$self->{logger}->log(1, "SQL Error : $DBI::errstr | Query : $sQuery");
		$sth->finish if $sth;
		return undef;
	}

	my $ref = $sth->fetchrow_hashref();
	$sth->finish;
	return $ref ? $ref->{nickname} : undef;
}

# Convert a string to leet-speak.
# Backward compatible: leet($self, "text") or leet("text")
sub userTopicChannel_ctx {
    my ($ctx) = @_;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    userTopicChannel($ctx->bot, $ctx->message, $ctx->nick, $ctx->channel, @args);
}

sub mbChannelLog_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # ---- Resolve user and permissions ----
    my $user = $ctx->user // eval { $self->get_user_from_message($message) };

    unless ($user && $user->is_authenticated) {
        my $who = eval { $user->nickname } // $nick // "unknown";
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx qlog command attempt (user $who is not logged in)";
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

    unless (eval { $user->has_level("Administrator") }) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || 'undef';
        my $who = eval { $user->nickname } // $nick;
        my $pfx = eval { $message->prefix } // $who;
        my $msg = "$pfx qlog command attempt (command level [Administrator] for user $who [$lvl])";
        noticeConsoleChan($self, $msg);
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    # ---- Optional #channel as first arg (allows: qlog #chan foo bar) ----
    my $target_chan = $channel;
    if (@args && defined $args[0] && $args[0] =~ /^#/) {
        $target_chan = shift @args;
    }

    unless (defined $target_chan && $target_chan =~ /^#/) {
        botNotice($self, $nick, "Syntax: qlog [-n nickname] [#channel] <word1> <word2> ...");
        return;
    }

    # ---- Optional -n nickname filter ----
    my $target_nick;
    if (@args && defined $args[0] && $args[0] eq '-n') {
        shift @args; # remove -n
        $target_nick = shift @args; # nickname
        unless (defined $target_nick && $target_nick ne '') {
            botNotice($self, $nick, "Syntax: qlog [-n nickname] [#channel] <word1> <word2> ...");
            return;
        }
    }

    # Remaining args = search terms
    my @terms = @args;

    # If no terms and no nick => nothing to search
    unless (@terms || $target_nick) {
        botNotice($self, $nick, "Syntax: qlog [-n nickname] [#channel] <word1> <word2> ...");
        return;
    }

    # ---- Output routing: chan vs private ----
    my $is_private = !defined($channel) || $channel eq '';
    my $dest       = $target_chan; # we always display in the target channel when it exists

    my $send = $is_private
        ? sub { my ($msg) = @_; botNotice($self, $nick, $msg) }
        : sub { my ($msg) = @_; botPrivmsg($self, $dest, $msg) };

    # ---- Build SQL grep-like query ----
    # We search in CHANNEL_LOG / CHANNEL for the target channel,
    # optional nick, and optional pattern in publictext.
    #
    # Use ESCAPE '!' so user-supplied %, _ and ! are treated literally.
    # For the text search, terms are still chained as:
    #   %word1%word2%word3%
    my @where = (
        'c.name = ?',                            # channel
        q{cl.publictext NOT LIKE ? ESCAPE '!'},  # avoid matching qlog itself
    );
    my @bind  = ($target_chan, '%qlog%');

    if (defined $target_nick) {
        my $nick_like = $target_nick;
        $nick_like =~ s/!/!!/g;
        $nick_like =~ s/%/!%/g;
        $nick_like =~ s/_/!_/g;

        push @where, q{cl.nick LIKE ? ESCAPE '!'};
        push @bind,  $nick_like;
    }

    if (@terms) {
        my @safe_terms = map {
            my $t = $_;
            $t =~ s/!/!!/g;
            $t =~ s/%/!%/g;
            $t =~ s/_/!_/g;
            $t;
        } @terms;

        # Build a LIKE pattern: word1%word2%word3 ...
        my $pattern = '%' . join('%', @safe_terms) . '%';
        push @where, q{cl.publictext LIKE ? ESCAPE '!'};
        push @bind,  $pattern;
    }

    # $where_sql contains only hardcoded column references with ? placeholders
    # All user-supplied values go into @bind — no interpolation of user data
    my $where_sql = join(' AND ', @where);

    my $limit = 5;    # show up to 5 matches
    $limit = int($limit < 1 ? 1 : $limit);  # ensure positive integer

    my $sql = "SELECT cl.ts, cl.nick, cl.publictext\n"
            . "FROM CHANNEL_LOG cl\n"
            . "JOIN CHANNEL c ON c.id_channel = cl.id_channel\n"
            . "WHERE $where_sql\n"
            . "ORDER BY cl.ts DESC\n"
            . "LIMIT $limit\n";

    my $dbh = _channel_command_dbh($self, $nick) or return;
    my $sth = $dbh->prepare($sql);
    unless ($sth && $sth->execute(@bind)) {
        $self->{logger}->log(1, "mbChannelLog_ctx() SQL Error: $DBI::errstr | Query: $sql");
        $sth->finish if $sth;
        return;
    }

    my @rows;
    while (my $row = $sth->fetchrow_hashref) {
        push @rows, $row;
    }
    $sth->finish;

    unless (@rows) {
        $send->("($nick qlog) No result.");
        logBot($self, $message, $dest, "qlog", @args);
        return;
    }

    my $total = scalar @rows;

    # ---- Display results, first match highlighted as "main" ----
    my $idx = 0;
    for my $row (@rows) {
        my $ts   = $row->{ts}        // '';
        my $n    = $row->{nick}      // '';
        my $text = $row->{publictext} // '';

        # Compact whitespace and truncate to avoid flooding
        $text =~ s/\s+/ /g;
        # mb429-R1: troncature UTF-8-safe (publictext en octets UTF-8).
        $text = Mediabot::Helpers::truncate_utf8($text, 297);

        my $pos = $idx + 1;
        my $tag = ($pos == 1)
            ? "[1/$total] latest match"
            : "[$pos/$total]";

        $send->("($nick qlog $tag) $ts <$n> $text");
        $idx++;
    }

    logBot($self, $message, $dest, "qlog", @args);
    return 1;
}

# Check if a nick is in the HAILO_EXCLUSION_NICK table
sub setTMDBLangChannel_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Syntax: tmdblangset [#channel] <lang>
    # Si le premier arg commence par #, c'est un channel cible explicite
    my ($target_channel, $lang);
    if (defined($args[0]) && $args[0] =~ /^#/) {
        $target_channel = shift @args;
        $lang           = shift @args;
    } else {
        $target_channel = $channel;
        $lang           = shift @args;
    }

    unless (defined($lang) && $lang ne "") {
        botNotice($self, $nick, "Syntax: tmdblangset [#channel] <lang>  (ex: fr-FR, en-US)");
        return;
    }

    # B2/A2: validate ISO 639-1 format (e.g. fr, en-US, fr-FR)
    unless ($lang =~ /^[a-z]{2}(-[A-Z]{2})?$/) {
        botNotice($self, $nick, "Invalid lang format '$lang'. Use ISO 639-1 e.g. fr or fr-FR.");
        return;
    }

    # Vérification d'authentification
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        botNotice($self, $nick, "You must be logged in to use this command.");
        return;
    }

    # Administrator+ bypasse tout ; sinon il faut être owner du channel cible (level 500)
    my $is_admin = eval { $user->has_level('Administrator') ? 1 : 0 } || 0;

    unless ($is_admin) {
        my $has_chan_level = eval {
            checkUserChannelLevel($self, $message, $target_channel, $user->id, 500) ? 1 : 0;
        } || 0;
        unless ($has_chan_level) {
            botNotice($self, $nick, "Your level does not allow you to use this command.");
            return;
        }
    }

    my $channel_obj_tmdb = $self->{channels}{lc $target_channel};
    unless ($channel_obj_tmdb && defined eval { $channel_obj_tmdb->get_id }) {
        botNotice($self, $nick, "Unknown channel: $target_channel");
        return;
    }

    my $status;
    my $ok = eval { $channel_obj_tmdb->set_tmdb_lang($lang, \$status) };
    unless ($ok && defined $status && ($status eq 'changed' || $status eq 'unchanged')) {
        botNotice($self, $nick, ($status // '') eq 'missing'
            ? "Channel $target_channel no longer exists in the database."
            : "Could not confirm tmdb_lang for $target_channel.");
        return;
    }
    if ($status eq 'unchanged') {
        botNotice($self, $nick, "No change needed for $target_channel tmdb_lang.");
        return;
    }

    botNotice($self, $nick, "tmdb_lang set to '$lang' for $target_channel");
    logBot($self, $message, $target_channel, "tmdblangset", ($target_channel, $lang));
}

sub getTMDBLangChannel {
	my ($self, $sChannel) = @_;
	my $sQuery = "SELECT tmdb_lang FROM CHANNEL WHERE name = ?";
	my $dbh = Mediabot::Helpers::current_dbh($self) or return undef;
	my $sth = $dbh->prepare($sQuery);
	unless ($sth && $sth->execute($sChannel)) {
		$self->{logger}->log(1,"SQL Error : " . $DBI::errstr . " Query : " . $sQuery);
		$sth->finish if $sth;
		return undef;
	}
	else {
		if (my $ref = $sth->fetchrow_hashref()) {
			my $tmdb_lang = $ref->{'tmdb_lang'};
			$sth->finish;
			return $tmdb_lang || 'en-US';
		}
		else {
			$sth->finish;
			return undef;
		}
	}
}

# Get detailed TMDB info for the first matching result

1;
