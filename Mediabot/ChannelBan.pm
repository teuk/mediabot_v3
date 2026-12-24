package Mediabot::ChannelBan;

use strict;
use warnings;
use Mediabot::IRC::Glob qw(glob_pattern);
use utf8;   # mb621-B1: les litteraux de ce fichier sont des CARACTERES.
            # Sans cela ils sont des OCTETS, et interpoler une variable
            # venue d'IRC (mediabot.pl decode les messages entrants) fait
            # basculer toute la chaine : les octets sont relus en latin-1
            # puis re-encodes a l'envoi -> mojibake (« humeur Ã©lectrique »).

# mb401-R1: POSIX::strftime n'est plus importé — son seul utilisateur était
# expires_sql_from_seconds(), supprimée.

# =============================================================================
# Mediabot::ChannelBan
#
# Persistent channel bans for Mediabot v3.
#
# This module intentionally does not dispatch IRC commands by itself.
# It provides safe helpers used by command handlers:
#   - duration parsing
#   - ban level validation
#   - mask validation
#   - DB insert/list/remove/expire helpers
# =============================================================================

use constant MIN_BAN_LEVEL => 75;
use constant MAX_BAN_SECONDS => 2_147_483_647;

# Compare decimal text before coercion or multiplication. In particular, a
# huge digit string must never become Inf/scientific notation and later be
# mistaken for SQL NULL (a permanent ban).
sub _duration_seconds {
    my ($digits, $factor) = @_;
    return unless defined($digits) && !ref($digits) && $digits =~ /\A[0-9]+\z/;
    $digits =~ s/\A0+//;
    $digits = '0' if $digits eq '';
    my $limit = '' . int(MAX_BAN_SECONDS / $factor);
    return if length($digits) > length($limit)
        || (length($digits) == length($limit) && $digits gt $limit);
    return $digits * $factor;
}


sub _log {
    my ($self, $level, $msg) = @_;
    $self->{logger}->log($level, $msg) if $self->{logger};
}


sub new {
    my ($class, %args) = @_;

    my $self = {
        bot    => $args{bot},
        dbh    => $args{dbh},
        logger => $args{logger},
    };

    die "Mediabot::ChannelBan requires dbh" unless $self->{dbh};

    return bless $self, $class;
}

# MB922: the bot may replace its DBI handle after a reconnect. Follow the
# existing connection owner before each SQL operation; never retain a stale
# fallback when that owner is unavailable. Keep standalone dbh-only callers.
sub _current_dbh {
    my ($self) = @_;
    my $db = $self->{bot} && $self->{bot}{db};
    if ($db && $db->can('ensure_connected')) {
        $self->{dbh} = $db->ensure_connected();
    }
    return $self->{dbh};
}

sub min_ban_level {
    return MIN_BAN_LEVEL;
}

# -----------------------------------------------------------------------------
# parse_duration($text)
#
# Accepted examples:
#   10m, 2h, 3d, 1w
#   30     -> minutes
#   0      -> permanent
#   perm, permanent, never -> permanent
#
# Returns:
#   (seconds, normalized_label, error)
# -----------------------------------------------------------------------------
sub parse_duration {
    my ($self, $text) = @_;

    $text = '' unless defined $text;
    return (undef, undef, 'duration must be plain text') if ref($text);
    $text =~ s/^\s+|\s+$//g;

    return (0, 'permanent', undef) if $text eq '';
    return (0, 'permanent', undef) if $text =~ /^(?:perm|permanent|never)$/i;

    unless ($text =~ /\A([0-9]+)([mhdw]?)\z/i) {
        return (undef, undef, "invalid duration '$text' (use 10m, 2h, 3d, 1w, or permanent)");
    }
    my ($digits, $suffix) = ($1, lc($2));
    my $unit = $suffix || 'm';

    my %mult = (
        m => 60,
        h => 3600,
        d => 86400,
        w => 604800,
    );

    my $seconds = _duration_seconds($digits, $mult{$unit});
    return (undef, undef, 'duration exceeds maximum of 2147483647 seconds; use perm for a permanent ban')
        unless defined $seconds;
    return (undef, undef, $suffix eq ''
        ? "duration cannot be zero — use 'perm' for permanent bans"
        : 'duration must be positive') unless $seconds > 0;
    my $n = int($digits); # now known to fit before formatting the label
    return ($seconds, "$n$unit", undef);
}

# mb401-R1: expires_sql_from_seconds() supprimée. Plus aucun appelant depuis
# mb350 (l'expiration est calculée en SQL via NOW() + INTERVAL ? SECOND) et la
# garder invitait à réintroduire le bug de double horloge (Perl localtime vs
# NOW() MySQL) qu'elle incarnait.

# -----------------------------------------------------------------------------
# parse_ban_level($text, $actor_channel_level)
#
# Default ban level is actor channel level, with minimum 75.
# Explicit level must be:
#   >= 75
#   <= actor channel level
# -----------------------------------------------------------------------------
sub parse_ban_level {
    my ($self, $text, $actor_level) = @_;

    $actor_level = int($actor_level || 0);

    return (undef, "channel level $actor_level is below minimum ban level " . MIN_BAN_LEVEL)
        if $actor_level < MIN_BAN_LEVEL;

    if (!defined($text) || $text eq '') {
        my $level = $actor_level;
        $level = MIN_BAN_LEVEL if $level < MIN_BAN_LEVEL;
        return ($level, undef);
    }

    unless ($text =~ /^\d+$/) {
        return (undef, "invalid ban level '$text'");
    }

    my $level = int($text);

    return (undef, "ban level must be at least " . MIN_BAN_LEVEL)
        if $level < MIN_BAN_LEVEL;

    return (undef, "you cannot set a ban level higher than your channel level ($actor_level)")
        if $level > $actor_level;

    return ($level, undef);
}

# -----------------------------------------------------------------------------
# looks_like_duration($arg)
# looks_like_level($arg)
# -----------------------------------------------------------------------------
sub looks_like_duration {
    my ($self, $arg) = @_;
    return 0 unless defined $arg;
    return $arg =~ /^(?:\d+[mhdw]?|perm|permanent|never)$/i ? 1 : 0;
}

sub looks_like_level {
    my ($self, $arg) = @_;
    return 0 unless defined $arg;
    return $arg =~ /^\d+$/ ? 1 : 0;
}

# -----------------------------------------------------------------------------
# mask_from_hostmask($hostmask)
#
# Input examples:
#   nick!ident@host
#   ident@host
#
# Output:
#   *!ident@host
# -----------------------------------------------------------------------------
# An IRCCloud gateway can serve many users. Match the entire ident,
# including any unverified "~" prefix, independently of the gateway.
sub _uid_ban_mask {
    my ($ident) = @_;
    return unless defined $ident && $ident =~ /\A~?uid[0-9]+\z/i;
    return "*!$ident\@*";
}

sub _irccloud_gateway {
    my ($host) = @_;
    return defined($host) && $host =~ /(?:\A|[.\/])irccloud\.com\.?\z/i;
}

# Explicit host globs can cover the shared domain even without a literal
# ".irccloud.com" suffix. Check domain patterns at label/glob boundaries.
sub _irccloud_host_pattern {
    my ($host) = @_;
    return 1 if _irccloud_gateway($host);
    return 0 unless $host =~ /[*?]/;
    for my $offset (0 .. length($host) - 1) {
        next if $offset && substr($host, $offset - 1, 1) !~ m{[./*?]};
        my $suffix = substr($host, $offset);
        next unless $suffix =~ /[a-z]/i;
        my $pattern = glob_pattern($suffix);
        return 1 if 'irccloud.com' =~ /\A$pattern\z/i || 'irccloud.com.' =~ /\A$pattern\z/i;
    }
    return 0;
}

sub mask_from_hostmask {
    my ($self, $hostmask) = @_;
    return unless defined $hostmask;
    $hostmask =~ s/^\s+|\s+$//g;
    return unless $hostmask =~ /\A(?:[^!\s@]+!)?([^!@\s*?]+)\@([^!@\s*?]+)\z/;
    my ($ident, $host) = ($1, $2);
    my $uid_mask = _uid_ban_mask($ident);
    return $uid_mask if defined $uid_mask;
    return if _irccloud_gateway($host);
    $ident =~ s/^~//;
    return unless length $ident;
    return "*!*$ident\@$host";
}

# -----------------------------------------------------------------------------
# normalize_mask($target)
#
# If a full mask is given, keep it normalized.
# If a plain nick is given, command handler should resolve it to a hostmask first.
# -----------------------------------------------------------------------------
sub normalize_mask {
    my ($self, $mask) = @_;

    return unless defined $mask;

    $mask =~ s/^\s+|\s+$//g;
    return if $mask eq '';

    # Basic nick-like input: let caller resolve nick -> hostmask.
    return $mask if $mask !~ /[!@*?]/;

    # Explicit ident@host and nick!ident@host follow the same UID rule.
    if ($mask =~ /\A(?:[^!@\s]+!)?\*?(~?uid[0-9]+)\@[^!@\s]+\z/i) {
        return _uid_ban_mask($1);
    }

    # user@host -> *!user@host
    if ($mask !~ /!/ && $mask =~ /\@/) {
        $mask = "*!$mask";
    }

    return $mask;
}

# -----------------------------------------------------------------------------
# validate_mask($mask)
#
# Refuses dangerous broad masks.
# This is intentionally conservative.
# -----------------------------------------------------------------------------
sub validate_mask {
    my ($self, $mask) = @_;

    return "empty ban mask" unless defined $mask && $mask ne '';

    $mask =~ s/^\s+|\s+$//g;

    return "empty ban mask" unless $mask ne '';
    return "ban mask too long" if length($mask) > 255;

    # Use index() instead of regex for @ to avoid escaping/interpolation traps.
    return 'ban mask must contain a host part' unless index($mask, '@') >= 0;
    return 'ban mask must contain nick!user@host form' unless index($mask, '!') >= 0;

    my ($left, $host) = split(/\@/, $mask, 2);
    return "ban mask has empty host" unless defined $host && $host ne '';

    my ($nick, $user) = split(/!/, $left, 2);
    $nick = '' unless defined $nick;
    $user = '' unless defined $user;

    return "ban mask has empty nick part" unless $nick ne '';
    return "ban mask has empty user part" unless $user ne '';

    return 'malformed ban mask' if $mask =~ /[\x00-\x20\x7f]/ || $user =~ /!/ || $host =~ /[!@]/;
    return undef if $mask =~ /\A\*!~?uid[0-9]+\@\*\z/i;
    return 'IRCCloud bans require an exact UID ident' if _irccloud_host_pattern($host);
    return 'use an exact UID ban without a host' if $user =~ /\A\*?~?uid[0-9]+\z/i;

    my $compact = lc($mask);
    $compact =~ s/\s+//g;

    my %forbidden = map { $_ => 1 } (
        '*!*@*',
        '*!*@*.*',
        '*!*@?',
        '*!*@??',
        '*@*',
        '*!*',
        '*',
    );

    return "ban mask is too broad: $mask" if $forbidden{$compact};

    return "ban mask host is too broad" if $host =~ /^\*+$/;

    # Refuse masks where both user and host are basically wildcard-only.
    return "ban mask user/host is too broad"
        if $user =~ /^[\*\?]+$/ && $host =~ /^[\*\?\.]+$/;

    # Require at least some fixed host material.
    my $host_material = $host;
    $host_material =~ s/[\*\?\.:-]//g;
    return "ban mask host has no useful fixed part" if length($host_material) < 2;

    return undef;
}

# ---------------------------------------------------------------------------
# _mask_matches_irc($pattern, $hostmask)
# Apply IRC-style wildcard matching (* and ?) to a ban mask pattern.
# ---------------------------------------------------------------------------
sub _mask_matches_irc {
    my ($self, $pattern, $hostmask) = @_;
    return 0 unless defined $pattern && defined $hostmask;

    # Shared wildcard compilation; keep this caller's existing /i and anchors.
    my $re = glob_pattern($pattern);

    my $ok = eval { $hostmask =~ /^$re$/i };
    return 0 if $@;
    return $ok ? 1 : 0;
}

# ---------------------------------------------------------------------------
# active_ban_for_mask($id_channel, $hostmask)
#
# B3/A3: check all active bans for the channel with IRC wildcard matching,
# not SQL equality. The $hostmask argument is a full nick!ident@host string
# (or a normalised mask). Returns the most recent matching ban row or undef.
# Optional $require_complete makes reported read errors fatal for callers that
# must distinguish a confirmed non-match from an incomplete lookup before writing.
# Ordinary readers retain the same single row-or-undef result in every context.
# ---------------------------------------------------------------------------
# NAMES provides nicknames, not identities. Read one complete live set
# per channel, including a final check when WHO has finished.
sub live_op_masks {
    my ($self, $id) = @_;
    die "invalid channel\n" unless ($id // '') =~ /\A[1-9][0-9]*\z/;
    my @rows = $self->_read_ban_rows(1, q{
        SELECT mask FROM CHANNEL_BAN
        WHERE id_channel = ? AND active = 1
          AND (expires_at IS NULL OR expires_at > NOW())
    }, $id);
    my @masks;
    for my $row (@rows) {
        my $mask = $row->{mask};
        die "invalid stored ban\n" unless defined($mask) && $mask =~ /\A[^\x00-\x20\x7f]{1,255}\z/;
        push @masks, $mask;
    }
    return \@masks;
}

sub permits_auto_op {
    my ($self, $masks, $nick, $ident, $host) = @_;
    for ($nick, $ident, $host) {
        return 0 unless defined($_) && /\A[^!@*?\s\x00\x7f]+\z/;
    }
    my $uid = _uid_ban_mask($ident);
    return 0 if !defined($uid) && _irccloud_gateway($host);
    my $raw = "$nick!$ident\@$host";
    for my $mask (@$masks) {
        # Shared gateways never identify a particular IRCCloud account.
        next if defined($uid) && lc($mask) ne lc($uid);
        return 0 if $self->_mask_matches_irc($mask, $raw);
    }
    return 1;
}

sub active_ban_for_join {
    my ($self, $id_channel, $raw_hostmask) = @_;
    return $self->active_ban_for_mask($id_channel, $raw_hostmask, 1, 1);
}

sub active_ban_for_mask {
    my ($self, $id_channel, $hostmask, $require_complete, $joining) = @_;

    my $dbh = $self->_current_dbh;
    die "active ban lookup has no database handle\n" if !$dbh && $require_complete;
    return undef unless $dbh;
    return undef unless defined($id_channel) && $id_channel ne '';
    return undef unless defined($hostmask)   && $hostmask   ne '';

    # Only JOIN needs the live time window. Duplicate detection must
    # continue to see expired records until MODE -b has been processed.
    my $window = $joining ? 'AND (expires_at IS NULL OR expires_at > NOW())' : '';
    my $uid_mask;
    if ($joining) {
        return undef unless $hostmask =~ /\A[^!@\s]+!([^!@\s]+)\@([^!@\s]+)\z/;
        my ($ident, $host) = ($1, $2);
        $uid_mask = _uid_ban_mask($ident);
        return undef if !defined($uid_mask) && _irccloud_gateway($host);
    }
    # A canonical UID being added is a mask, not a joining identity.
    # Legacy globs ignored on JOIN cannot stand in for an exact ban.
    elsif ($hostmask =~ /\A\*!~?uid[0-9]+\@\*\z/i) {
        $uid_mask = $hostmask;
    }
    my $sql = qq{
        SELECT
            id_channel_ban,
            id_channel,
            mask,
            ban_level,
            reason,
            created_by,
            created_by_nick,
            created_at,
            expires_at,
            active,
            source
        FROM CHANNEL_BAN
        WHERE id_channel = ?
          AND active = 1
          $window
        ORDER BY id_channel_ban DESC
    };

    my $sth = $self->{dbh}->prepare($sql);

    unless ($sth) {
        $self->_log(1, "active_ban_for_mask() SQL prepare error: $DBI::errstr Query: $sql");
        die "active ban prepare failed\n" if $require_complete;
        return undef;
    }

    unless ($sth && $sth->execute($id_channel)) {
        $self->_log(1, "active_ban_for_mask() SQL execute error: $DBI::errstr Query: $sql");
        $sth->finish;
        die "active ban execute failed\n" if $require_complete;
        return undef;
    }

    my $best;

    while (my $row = $sth->fetchrow_hashref) {
        next if defined($uid_mask) && lc($row->{mask} // '') ne lc($uid_mask);
        if ($joining) {
            my $mask = $row->{mask} // '';
            next unless $mask =~ /\A[^\x00-\x20\x7f]{1,255}\z/;
            # Never revive an old shared gateway ban or synthesize an
            # untracked UID mask. A newer unsafe row cannot hide a safe one.
            next if $self->validate_mask($mask);
        }
        if ($self->_mask_matches_irc($row->{mask}, $hostmask)) {
            $best = $row;
            last;   # most recent matching ban wins
        }
    }

    # Capture the fetch error before finish() can clear DBI diagnostics. In
    # strict mode, a partial scan cannot prove that no matching ban exists.
    my $fetch_error = $sth->can('err') && $sth->err
        ? ($sth->errstr // 'unknown fetch error') : undef;
    my $finished = $sth->finish;
    unless ($finished) {
        $self->_log(1, "active_ban_for_mask() SQL finish failed");
        die "join ban lookup incomplete\n" if $joining;
        die "active ban lookup incomplete\n" if $require_complete;
        return undef;
    }
    if (defined $fetch_error) {
        $self->_log(1, "active_ban_for_mask() SQL fetch error: $fetch_error");
        die "active ban fetch failed\n" if $require_complete;
        return undef;
    }
    return $best;
}


# -----------------------------------------------------------------------------
# add_ban(...)
# -----------------------------------------------------------------------------
sub add_ban {
    my ($self, %args) = @_;

    # Even an ambiguous write invalidates an in-flight expiry snapshot.
    ++$self->{expiry_revision};
    my $id_channel = $args{id_channel};
    my $mask       = $args{mask};
    my $ban_level  = $args{ban_level} || MIN_BAN_LEVEL;

    return (undef, "no database handle") unless $self->_current_dbh;
    return (undef, "missing id_channel") unless $id_channel;
    return (undef, "missing mask")       unless $mask;

    my $expires_seconds;
    if (defined $args{expires_seconds}) {
        $expires_seconds = _duration_seconds($args{expires_seconds}, 1);
        return (undef, 'invalid ban duration: expected 0 to 2147483647 whole seconds')
            unless defined $expires_seconds;
        $expires_seconds = undef if $expires_seconds == 0;
    }

    if (my $err = $self->validate_mask($mask)) {
        return (undef, $err);
    }

    my $existing;
    my $checked = eval {
        $existing = $self->active_ban_for_mask($id_channel, $mask, 1);
        1;
    };
    unless ($checked) {
        (my $error = $@ || 'unknown lookup error') =~ s/\s+/ /g;
        $self->_log(1, "add_ban() existing ban lookup failed: $error");
        return (undef, 'Cannot verify existing channel bans; ban cancelled.');
    }
    if ($existing) {
        return (undef, "an active ban already exists for $mask (id $existing->{id_channel_ban})");
    }

    # mb350-B1: l'expiration est calculée EN SQL (NOW() + INTERVAL ? SECOND) au
    # lieu d'une chaîne pré-formatée côté Perl via localtime. Avant, expires_at
    # était écrit avec l'horloge du process Perl, puis comparé à NOW() côté
    # MariaDB (expired_bans) : si le fuseau de la session SQL diffère du fuseau
    # système (ex. DB en UTC, ou déplacée en conteneur), les bans temporisés
    # duraient trop/pas assez. En le calculant côté serveur, les deux côtés
    # partagent la même horloge. expires_seconds = nombre de secondes, ou undef
    # pour un ban permanent (NOW() + INTERVAL NULL SECOND => NULL en MySQL).
    my $sql = q{
        INSERT INTO CHANNEL_BAN
            (
                id_channel,
                mask,
                ban_level,
                reason,
                created_by,
                created_by_nick,
                expires_at,
                active,
                source
            )
    };
    my $values = q{?, ?, ?, ?, ?, ?, (NOW() + INTERVAL ? SECOND), 1, ?};
    my @guard;
    if (($args{source} // '') eq 'partyline') {
        # The WHOIS lookup and duplicate scan may precede a change of DB
        # connection, account, channel or ban state. Check again at INSERT.
        return (undef, 'Partyline authority unavailable')
            unless $self->{dbh}{AutoCommit}
                && ($args{actor_level} // '') =~ /\A[01]\z/
                && ($args{created_by} // '') =~ /\A[1-9][0-9]*\z/
                && length($args{created_by_nick} // '') && length($args{channel_name} // '');
        $sql .= qq{
            SELECT $values
            FROM USER u
            JOIN USER_LEVEL ul ON ul.id_user_level=u.id_user_level
            JOIN CHANNEL c ON c.id_channel=?
            WHERE c.name=? AND u.id_user=? AND u.nickname=? AND ul.level=?
              AND NOT EXISTS (
                  SELECT 1 FROM CHANNEL_BAN prior_ban
                  WHERE prior_ban.id_channel=c.id_channel AND prior_ban.mask=? AND prior_ban.active=1
              )
        };
        @guard = ($id_channel, @args{qw(channel_name created_by created_by_nick actor_level)}, $mask);
    }
    else {
        $sql .= " VALUES ($values)";
    }

    return $self->_insert_under_channel_lock($id_channel, $mask, sub {
        my $sth = $self->{dbh}->prepare($sql);

        unless ($sth) {
            $self->_log(1, "add_ban() SQL prepare error: $DBI::errstr Query: $sql");
            return (undef, "database prepare error");
        }

        # Rétro-compat : si un appelant fournit encore expires_seconds non défini mais
        # un ancien expires_at, on retombe sur "permanent" (NULL) — les deux appelants
        # internes passent désormais expires_seconds.

        unless ($sth && $sth->execute(
            $id_channel,
            $mask,
            $ban_level,
            $args{reason},
            $args{created_by},
            $args{created_by_nick},
            $expires_seconds,
            $args{source} || 'irc',
            @guard,
        )) {
            $self->_log(1, "add_ban() SQL execute error: $DBI::errstr Query: $sql");
            $sth->finish;
            return (undef, "database execute error");
        }

        my $rows = $sth->rows;
        my $failed = $sth->err;
        my $finished = $sth->finish;
        return (undef, "Ban insert unconfirmed. Check active bans before retrying.")
            if $failed || !$finished || !defined($rows) || "$rows" ne '1';

        my $id = $self->{dbh}->last_insert_id(undef, undef, undef, undef);
        $id //= $self->{dbh}->{mysql_insertid};
        return (undef, "Ban ID unavailable. Check active bans before retrying.")
            unless ($id // '') =~ /\A[1-9][0-9]*\z/;

        return ($id, undef);
    });
}

# All native writers (IRC, Fullop and Partyline) serialize on the same
# existing channel row. NOWAIT keeps a contended ban off the IRC event loop.
sub _insert_under_channel_lock {
    my ($self, $channel, $mask, $insert) = @_;
    my $dbh = $self->{dbh};
    my $driver = $dbh->{Driver} && $dbh->{Driver}{Name};
    return $insert->() unless ($driver // '') =~ /\A(?:MariaDB|mysql)\z/i;
    return (undef, 'Ban requires an independent transaction.') unless $dbh->{AutoCommit};

    my ($owned, $id, $error);
    my $ok = eval {
        $dbh->begin_work or die "begin failed\n";
        $owned = 1;
        my ($locked) = $dbh->selectrow_array(
            'SELECT id_channel FROM CHANNEL WHERE id_channel=? FOR UPDATE NOWAIT',
            undef, $channel);
        die "channel lock unavailable\n" unless defined($locked) && $locked == $channel && !$dbh->err;

        # The preflight scan can be stale. Use the locked handle directly,
        # without calling the bot's reconnect helper inside this transaction.
        my $reader = Mediabot::ChannelBan->new(dbh=>$dbh);
        my $existing = $reader->active_ban_for_mask($channel, $mask, 1);
        if ($existing) {
            $error = "an active ban already exists for $mask (id $existing->{id_channel_ban})";
        } else {
            ($id, $error) = $insert->();
        }
        if ($id && !$error) {
            $dbh->commit or die "commit failed\n";
        } else {
            $dbh->rollback or die "rollback failed\n";
        }
        $owned = 0;
        1;
    };
    unless ($ok) {
        eval { $dbh->rollback if $owned && !$dbh->{AutoCommit} };
        $self->_log(1, 'add_ban() channel transaction unconfirmed');
        return (undef, 'Ban not confirmed. Check active bans before retrying.');
    }
    return ($id, $error);
}



# -----------------------------------------------------------------------------
# list_active_bans($id_channel)
# -----------------------------------------------------------------------------
# Publish rows only after a complete fetch. Commands and the expiry worker
# request an exception on failure. Legacy list callers still get an empty list.
sub _read_ban_rows {
    my ($self, $require_complete, $sql, @bind) = @_;
    my ($sth, @rows);
    my $stage = 'connection';
    my $ok = eval {
        my $dbh = $self->_current_dbh or die 'connection';
        $stage = 'prepare';
        $sth = $dbh->prepare($sql) or die 'prepare';
        $stage = 'execute';
        $sth->execute(@bind) or die 'execute';
        $stage = 'fetch';
        while (defined(my $row = $sth->fetchrow_hashref)) {
            die 'invalid ban row' unless ref($row) eq 'HASH';
            push @rows, $row;
        }
        # Some drivers reset err during finish.
        die 'fetch' if $sth->err;
        1;
    };
    my $finished = !$sth || eval { $sth->finish };
    unless ($ok && $finished) {
        $stage = 'finish' if $ok;
        $self->_log(1, "ChannelBan list SQL $stage error");
        die "channel ban list unavailable\n" if $require_complete;
        return ();
    }
    return @rows;
}

# Require a complete result and let the caller distinguish zero matches
# from ambiguous masks. Only the column name is selected locally.
sub active_unban_candidates {
    my ($self, $id_channel, $selector) = @_;
    die "invalid channel\n" unless ($id_channel // '') =~ /\A[1-9][0-9]*\z/;
    my $key = $selector =~ /\A[0-9]+\z/ ? 'id_channel_ban' : 'mask';
    return $self->_read_ban_rows(1, qq{
        SELECT id_channel_ban, mask, ban_level, expires_at
        FROM CHANNEL_BAN
        WHERE id_channel = ? AND $key = ? AND active = 1
        LIMIT 2
    }, $id_channel, $selector);
}

sub list_active_bans {
    my ($self, $id_channel, $limit, $require_complete) = @_;

    return () unless defined($id_channel) && $id_channel ne '';

    # A1: optional $limit — avoids loading all bans into memory
    my $_limit_sql = (defined $limit && $limit =~ /^\d+$/ && $limit > 0)
        ? ' LIMIT ' . int($limit) : '';
    my $sql = qq{
        SELECT
            id_channel_ban,
            id_channel,
            mask,
            ban_level,
            reason,
            created_by,
            created_by_nick,
            created_at,
            expires_at,
            active,
            source
        FROM CHANNEL_BAN
        WHERE id_channel = ?
          AND active = 1
        ORDER BY id_channel_ban ASC$_limit_sql
    };

    return $self->_read_ban_rows($require_complete, $sql, $id_channel);
}


# -----------------------------------------------------------------------------
# mark_removed(...)
# -----------------------------------------------------------------------------
sub mark_removed {
    my ($self, %args) = @_;

    # Even an ambiguous write invalidates an in-flight expiry snapshot.
    ++$self->{expiry_revision};
    my $id_channel = $args{id_channel};
    my $selector   = $args{selector};

    return (0, "no database handle") unless $self->_current_dbh;
    return (0, "missing id_channel") unless $id_channel;
    return (0, "missing selector")   unless defined $selector && $selector ne '';

    my ($where, @bind);

    if ($selector =~ /^\d+$/) {
        $where = "id_channel_ban = ?";
        @bind  = ($selector);
    }
    else {
        $where = "mask = ?";
        @bind  = ($selector);
    }

    # Fullop knows the mask sent to IRC, but the database computes its
    # expiry. Match the bytes in the UPDATE even on case-insensitive columns.
    if (exists $args{expected_mask}) {
        $where .= ' AND HEX(mask) = HEX(?)';
        push @bind, $args{expected_mask};
    }

    # A deferred manual -b must still match the rule authorized before
    # the IRC write. Creation rollback callers do not use this snapshot.
    if (exists $args{expected_ban}) {
        my $expected = $args{expected_ban};
        $where .= ' AND HEX(mask) = HEX(?) AND ban_level = ?';
        push @bind, @$expected{qw(mask ban_level)};
        if (defined $expected->{expires_at}) {
            $where .= ' AND expires_at = ?';
            push @bind, $expected->{expires_at};
        } else {
            $where .= ' AND expires_at IS NULL';
        }
    }

    my $sql = qq{
        UPDATE CHANNEL_BAN
        SET
            active = 0,
            removed_by = ?,
            removed_by_nick = ?,
            removed_at = NOW(),
            remove_reason = ?
        WHERE id_channel = ?
          AND active = 1
          AND $where
    };

    my $sth = $self->{dbh}->prepare($sql);

    unless ($sth) {
        $self->_log(1, "mark_removed() SQL prepare error: $DBI::errstr Query: $sql");
        return (0, "database prepare error");
    }

    unless ($sth && $sth->execute(
        $args{removed_by},
        $args{removed_by_nick},
        $args{remove_reason} || 'manual unban',
        $id_channel,
        @bind,
    )) {
        $self->_log(1, "mark_removed() SQL execute error: $DBI::errstr Query: $sql");
        $sth->finish;
        return (0, "database execute error");
    }

    my $rows = $sth->rows;
    my $failed = $sth->err;
    my $finished = $sth->finish;
    # A failed finish does not imply a rollback. Never retry this UPDATE
    # here or report an unknown count as a successful removal.
    if ($failed || !$finished || !defined($rows) || "$rows" !~ /\A[0-9]+\z/) {
        $self->_log(1, "mark_removed() database update unconfirmed");
        return (0, "database update unconfirmed");
    }

    return ($rows, undef);
}


# The legacy reader below still returns the complete list. The timer only
# needs a bounded keyset page and one lookahead row, never an OFFSET.
use constant EXPIRY_BATCH => 25;

sub expiry_page {
    my ($self, $cursor) = @_;
    my ($after, @bind) = ('');
    if ($cursor) {
        $after = 'AND (expires_at > ? OR (expires_at = ? AND id_channel_ban > ?)) AND expires_at <= ?';
        @bind = ($cursor->[0], @$cursor);
    }
    my $limit = EXPIRY_BATCH + 1;
    my @rows = $self->_read_ban_rows(1, qq{
        SELECT id_channel_ban, id_channel, mask, expires_at, NOW() AS cutoff
        FROM CHANNEL_BAN
        WHERE active = 1 AND expires_at IS NOT NULL AND expires_at <= NOW()
          $after
        ORDER BY expires_at, id_channel_ban LIMIT $limit
    }, @bind);
    my $next;
    if (@rows > EXPIRY_BATCH) {
        pop @rows;
        # Freeze the horizon so continuous arrivals cannot postpone retries.
        my $cutoff = $cursor ? $cursor->[2] : $rows[0]{cutoff};
        $next = [ @{$rows[-1]}{qw(expires_at id_channel_ban)}, $cutoff ];
    }
    return (\@rows, $next);
}

# Only update the exact rows dispatched to IRC. HEX avoids the default
# case-insensitive mask comparison. Replaying a lost reply is idempotent.
sub mark_expired_batch {
    my ($self, $rows) = @_;
    return 0 unless @$rows;
    die "invalid expiry batch\n" if @$rows > EXPIRY_BATCH;
    my $dbh = $self->_current_dbh or die "expiry connection unavailable\n";
    die "expiry requires AutoCommit\n" unless $dbh->{AutoCommit};
    my $match = join ' OR ', map {
        '(id_channel_ban=? AND id_channel=? AND expires_at=? AND HEX(mask)=HEX(?))'
    } @$rows;
    my @bind = map { @$_{qw(id_channel_ban id_channel expires_at mask)} } @$rows;
    my $sth = $dbh->prepare(qq{
        UPDATE CHANNEL_BAN
        SET active=0, removed_by=NULL, removed_by_nick='system',
            removed_at=NOW(), remove_reason='expired'
        WHERE active=1 AND expires_at <= NOW() AND ($match)
    }) or die "expiry prepare failed\n";
    my $changed = eval {
        $sth->execute(@bind) or die "expiry write failed\n";
        my $n = $sth->rows;
        die "expiry count unavailable\n" if $sth->err || !defined($n)
            || "$n" !~ /\A[0-9]+\z/ || $n > @$rows;
        0 + $n;
    };
    my $finished = eval { $sth->finish };
    die "expiry update unconfirmed\n" unless defined($changed) && $finished;
    return $changed;
}

# -----------------------------------------------------------------------------
# expired_bans()
# -----------------------------------------------------------------------------
sub expired_bans {
    my ($self, $require_complete) = @_;

    my $sql = q{
        SELECT
            id_channel_ban,
            id_channel,
            mask,
            ban_level,
            reason,
            created_by,
            created_by_nick,
            created_at,
            expires_at,
            active,
            source
        FROM CHANNEL_BAN
        WHERE active = 1
          AND expires_at IS NOT NULL
          AND expires_at <= NOW()
        ORDER BY expires_at ASC
    };

    return $self->_read_ban_rows($require_complete, $sql);
}


1;

__END__

=head1 NAME

Mediabot::ChannelBan - Persistent channel bans for Mediabot v3

=head1 DESCRIPTION

This module stores and validates channel bans. It does not directly dispatch IRC
commands. Public command handlers call this module to create, list, remove and
expire bans.

=head1 SECURITY

The minimum ban level is 75. Dangerous masks such as C<*!*@*> are refused.

=cut
