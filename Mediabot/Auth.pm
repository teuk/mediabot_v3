package Mediabot::Auth;
use strict;
use warnings;
use Mediabot::IRC::Glob qw(glob_pattern);
use Digest::SHA qw(sha1 sha1_hex);
my $HAVE_BCRYPT = eval { require Crypt::Bcrypt; 1 } ? 1 : 0;
use Scalar::Util qw(blessed);

# ------------------------------------------------------------------------------
# Simple logger wrapper (falls back to STDOUT if no logger was provided)
# ------------------------------------------------------------------------------
sub _log {
    my ($self, $level, $msg) = @_;

    # MB304: level 0 is a valid and important severity. Using ||= here
    # changed every level-0 authentication error into DEBUG (3), which could
    # hide failures whenever the runtime debug level was below 3.
    $level = 3 unless defined $level; # 0=ERROR 1=WARN 2=INFO 3=DEBUG
    if ($self->{logger} && $self->{logger}->can('log')) {
        $self->{logger}->log($level, $msg);
    } else {
        my $lvl = ('ERROR','WARN','INFO','DEBUG')[$level] // $level;
        my ($sec,$min,$hour,$mday,$mon,$year) = (localtime())[0..5];
        $year += 1900; $mon += 1;
        printf STDERR "[%02d/%02d/%04d %02d:%02d:%02d] [%s] %s\n",
            $mday,$mon,$year,$hour,$min,$sec,$lvl,$msg;
    }
}

# ------------------------------------------------------------------------------
# Constructor
# ------------------------------------------------------------------------------
sub new {
    my ($class, %args) = @_;
    my $self = bless {
        dbh     => $args{dbh},       # DBI handle
        logger  => $args{logger},    # optional object with ->log($level,$msg)
        conf    => $args{conf} || {},# optional config hash
        bot     => $args{bot},       # A1/B1: optional bot ref for noticeConsoleChan
        metrics => $args{metrics},   # mb362-B1: optional Metrics object, may be attached later
    }, $class;

    # mb362-B1: alternate construction paths may already have Metrics ready.
    # Publish an explicit zero immediately instead of waiting for a login/logout.
    $self->set_metrics($args{metrics}) if $args{metrics};

    return $self;
}

# A standalone Auth may have only its own DBI handle. With a connection
# owner, never fall back to the handle captured during construction.
sub _current_dbh {
    my ($self) = @_;
    my $bot = $self->{bot};
    return $self->{dbh} unless $bot && defined $bot->{db};
    require Mediabot::Helpers;
    return Mediabot::Helpers::current_dbh($bot);
}

# ------------------------------------------------------------------------------
# Public API
# ------------------------------------------------------------------------------

# verify_credentials($user_id_or_nick, $login_nickname, $clear_password)
# Returns: boolean
# verify_credentials($user_id_or_nick, $login_nickname, $clear_password)
# Returns: boolean
sub verify_credentials {
    my ($self, $user_id_or_nick, $login_nick, $clear) = @_;
    my $dbh = $self->_current_dbh;

    unless ($dbh) {
        $self->_log(0, "verify_credentials: no database handle");
        return 0;
    }

    unless (defined($user_id_or_nick) && $user_id_or_nick ne '') {
        $self->_log(2, "verify_credentials: empty user lookup key");
        return 0;
    }

    # Resolve the user row.
    # Determine lookup key: numeric = id_user, otherwise nickname.
    my ($sql, $val);
    if ($user_id_or_nick =~ /^\d+$/) {
        $sql = "SELECT id_user, nickname, password, HEX(password) AS password_hex FROM USER WHERE id_user = ?";
        $val = $user_id_or_nick;
    }
    else {
        $sql = "SELECT id_user, nickname, password, HEX(password) AS password_hex FROM USER WHERE nickname = ?";
        $val = $user_id_or_nick;
    }

    my $sth = $dbh->prepare($sql);
    unless ($sth) {
        $self->_log(0, "verify_credentials: DB prepare error while fetching user ($val): $DBI::errstr");
        return 0;
    }

    unless ($sth->execute($val)) {
        $self->_log(0, "verify_credentials: DB execute error while fetching user ($val): $DBI::errstr");
        $sth->finish;
        return 0;
    }

    my $row = $sth->fetchrow_hashref;
    $sth->finish;

    unless ($row) {
        $self->_log(2, "verify_credentials: no such user for '$val'");
        return 0;
    }

    my $stored = $row->{password} // '';
    my $uid    = $row->{id_user};
    my $nick   = $row->{nickname};

    # Handle empty password in DB
    unless (defined $stored && length $stored) {
        $self->_log(2, "verify_credentials: user id=$uid nick=$nick has no password set");
        return 0;
    }

    # Compare against multiple formats
    my ($ok, $why) = _password_matches($clear, $stored);
    $self->_log(3, sprintf(" verify_credentials: id=%s nick=%s login_nick=%s match=%s (%s)",
                           $uid, $nick, ($login_nick//''), $ok ? 'YES' : 'NO', $why));

    # mb465-B3 / mb466-B2 (bcrypt lazy, plan §2.5): on a SUCCESSFUL login against
    # a legacy hash, immediately replace the stored hash with a fresh bcrypt one.
    # Best-effort and shared with the `ident` path (checkAuthByUser) via
    # maybe_upgrade_hash() so both routes migrate consistently.
    if ($ok) {
        $self->maybe_upgrade_hash($uid, $clear, $why, $nick, $row->{password_hex});
    }

    return $ok ? 1 : 0;
}


# Undernet cloak login is independent of the #AUTOLOGIN# flag.
sub _cloak_matches {
    my ($nick, $fullmask) = @_;
    my ($host) = ($fullmask // '') =~ /@(.+)$/;
    $host = lc($host // '');
    return 0 unless $host =~ /(^|\.)users\.undernet\.org\z/i;
    my ($leftmost) = split /\./, $host, 2;
    return length($nick // '') && lc($leftmost) eq lc($nick);
}

# maybe_autologin($user_like, $fullmask) returns (boolean, reason_string)
sub maybe_autologin {
    my ($self, $user_like, $fullmask) = @_;
    my $dbh = $self->_current_dbh;

    unless ($dbh) {
        return (0, "no_dbh");
    }

    my ($user, $err) = $self->_resolve_user($user_like, $dbh, autologin_for => $fullmask);
    if (!$user) {
        return (0, "resolve_user_failed: $err");
    }

    my $uid      = $user->{id_user};
    my $nick     = $user->{nickname} // '';
    my $username = $user->{username} // '';

    # Already authenticated in the current row/object state
    if ($user->{auth}) {
        return (0, "already_authenticated");
    }

    my $cloak_ok = _cloak_matches($nick, $fullmask);
    return (0, "autologin_disabled") unless $username eq '#AUTOLOGIN#' || $cloak_ok;

    my ($mask_ok, $matched_mask) = $self->hostmask_matches($user, $fullmask);
    my $reason;
    if ($mask_ok && $username eq '#AUTOLOGIN#') {
        $reason = "flag+hostmask:$matched_mask";
    }
    elsif ($cloak_ok) {
        $reason = "undernet_cloak";
    }
    else {
        return (0, "no_mask_matched");
    }

    my $sql_update = "UPDATE USER SET auth=1, last_login=NOW() WHERE id_user=?";
    my ($rows, $write_error) = $self->_write_auth_state($dbh, $uid, 1, $sql_update, $uid);
    return (0, $write_error) if defined $write_error;

    # mb372-B1: keep the session under the live IRC nickname, not only under
    # the registered database handle. QUIT/PART/KICK callbacks receive the
    # live nick and must be able to close the exact session later.
    my ($irc_nick) = ($fullmask // '') =~ /^([^!]+)/;
    $irc_nick = $nick unless defined($irc_nick) && $irc_nick ne '';

    $self->set_logged_in($uid, 1);
    $self->set_session_user($irc_nick, {
        id_user      => $uid,
        nickname     => $nick,
        irc_nick     => $irc_nick,
        auth         => 1,
        hostmask     => $fullmask,
        logged_in_at => time(),
    });

    $self->_log(3, "AUTOLOGIN: success uid=$uid nick=$nick irc_nick=$irc_nick reason=$reason rows=$rows");
    return (1, $reason);
}


# One input per ordered scan. No row, match result or authentication
# state is shared, and disjoint literal hosts never need IRC variants.
sub _hostmask_input {
    my ($fullmask) = @_;
    my $host = defined($fullmask) && $fullmask =~ /\@([A-Za-z0-9._-]+)\z/
        ? lc($1) : undef;
    return { prefix => $fullmask, host => $host };
}

# Checks if the given full hostmask matches any of the stored hostmask patterns for the user.
sub hostmask_matches {
    my ($self, $user_like, $fullmask, $input) = @_;

    my ($user, $err) = $self->_resolve_user($user_like);
    return (0, undef, undef, -1) unless $user;

    my @stored_masks = grep { length } map { _trim($_) } split /,/, ($user->{hostmasks} // '');
    return (0, undef, undef, -1) unless @stored_masks;

    my $best_mask;
    my $best_rx;
    my $best_score = -1;

    # All candidates retain a trailing literal @host. Only reject a known
    # ASCII mismatch. Equal or ambiguous hosts still need the full glob.
    $input = _hostmask_input($fullmask) unless $input && defined($fullmask)
        && defined($input->{prefix}) && $input->{prefix} eq $fullmask;
    my $host = $input->{host};
    for my $mask (@stored_masks) {
        next if defined($host) && $mask =~ /\@([A-Za-z0-9._-]+)\z/ && lc($1) ne $host;
        my $candidates = $input->{variants} //= [_hostmask_candidates($fullmask)];
        my $rx = _glob_to_re($mask);
        for my $candidate (@$candidates) {
            next unless defined $candidate && $candidate ne '';
            next unless $candidate =~ $rx;

            my $score = _mask_specificity($mask);
            if ($score > $best_score) {
                $best_mask  = $mask;
                $best_rx    = $rx;
                $best_score = $score;
            }
            # Specificity belongs to this mask, independent of the variant.
            last;
        }
    }

    return (1, $best_mask, $best_rx, $best_score) if defined $best_mask;
    return (0, undef, undef, -1);
}


# logout($nick_or_uid, %opts) — close the live IRC session and, when the
# account has no other live session, clear USER.auth as well.
#
# mb372-B1: the former implementation only removed an in-memory hash entry.
# USER.auth stayed at 1, so get_user_from_message() could recreate authenticated
# state after a genuine QUIT/PART/KICK. It also keyed explicit logins by the DB
# handle instead of the live IRC nick, making many disconnects miss the session.
sub logout {
    my ($self, $nick_or_uid, %opts) = @_;
    return 0 unless defined $nick_or_uid;

    my $sessions = $self->{sessions} ||= {};
    my @keys;
    my $uid;

    if (!ref($nick_or_uid) && $nick_or_uid =~ /^\d+$/) {
        $uid = 0 + $nick_or_uid;
        @keys = grep {
            defined($sessions->{$_}{id_user})
                && $sessions->{$_}{id_user} =~ /^\d+$/
                && $sessions->{$_}{id_user} == $uid
        } keys %$sessions;
    }
    else {
        my $needle = lc("$nick_or_uid");
        @keys = grep {
            my $sess = $sessions->{$_} || {};
            lc($_) eq $needle
                || lc($sess->{irc_nick} // '') eq $needle
        } keys %$sessions;

        $uid = $sessions->{$keys[0]}{id_user} if @keys;
    }

    # A numeric logout is also a valid request when only the legacy logged_in
    # flag exists and no session hash survived.
    my $had_state = @keys || (defined($uid) && exists($self->{logged_in}{$uid}));

    for my $key (@keys) {
        my $sess = delete $sessions->{$key};
        $self->_invalidate_bot_session($key, $sess);
    }

    if (defined $uid && !$self->_has_session_for_uid($uid)) {
        delete $self->{logged_in}{$uid};
        $self->_set_db_auth($uid, 0) unless $opts{skip_db};
        $self->_invalidate_bot_uid($uid);
    }

    $self->_update_auth_session_metric() if $had_state || @keys;
    return $had_state ? 1 : 0;
}

# A network loss has no per-user QUIT events. Retire local authority now,
# but leave SQL to the reconnect boundary, outside the transport callback.
sub retire_irc_sessions {
    my ($self) = @_;
    my $bot = $self->{bot};
    my $pending = $self->{retired_irc_uids} ||= {};
    my @ids = keys %{ $self->{logged_in} || {} };
    push @ids, keys %{ delete($self->{expired_uids}) || {} };
    push @ids, keys %{ $self->{whois_auth_uids} || {} };
    delete $self->{whois_auth_uids};
    for my $owner ($self, $bot) {
        next unless $owner;
        for my $session (values %{ $owner->{sessions} || {} }) {
            push @ids, $session->{id_user} if ref($session) eq 'HASH';
        }
    }
    if ($bot) {
        push @ids, keys %{ $bot->{logged_in} || {} };
        for my $slot (qw(logged_in logged_in_by_nick sessions users_by_id users_by_nick
                         _user_cache _user_cache_ts)) {
            %{$bot->{$slot}} = () if ref($bot->{$slot}) eq 'HASH';
        }
        my $request = $bot->{WHOIS_VARS};
        %$request = () if ref($request) eq 'HASH'
            && ($request->{sub} // '') =~ /\A(?:userAuthNick|userVerifyNick|userAccessChannel)\z/;
    }
    for my $id (@ids) {
        $pending->{$id} = 1 if defined($id) && !ref($id) && $id =~ /\A[1-9][0-9]*\z/;
    }
    my $had_sessions = $self->session_count;
    $self->{sessions} = {};
    $self->{logged_in} = {};
    eval { $self->_update_auth_session_metric() } if $had_sessions;
    return 1;
}

# USER.auth can reconstruct a live session. Confirm revocation before login,
# including retries after an ambiguous acknowledgement or a lost DB handle.
sub flush_retired_irc_sessions {
    my ($self) = @_;
    my $pending = $self->{retired_irc_uids} || {};
    my @ids = sort keys %$pending;
    return $self->_confirm_revocations($pending, @ids);
}

sub _confirm_revocations {
    my ($self, $pending, @ids) = @_;
    return 1 unless @ids;
    my $ok = eval {
        my $dbh = $self->_current_dbh or die 'no database';
        die 'caller transaction' unless $dbh->{AutoCommit};
        my $marks = join(',', ('?') x @ids);
        my $where = "id_user IN ($marks) AND auth<>0";
        $dbh->do("UPDATE USER SET auth=0 WHERE $where", undef, @ids) or die 'update';
        my ($remaining) = $dbh->selectrow_array("SELECT COUNT(*) FROM USER WHERE $where", undef, @ids);
        die 'unconfirmed' unless defined($remaining) && "$remaining" eq '0' && !$dbh->err;
        1;
    };
    return 0 unless $ok;
    delete @$pending{@ids};
    return 1;
}

# session_count() — return number of in-memory authenticated sessions
sub session_count {
    my ($self) = @_;
    return scalar keys %{ $self->{sessions} || {} };
}

# mb362-B1: Auth is initialized before Mediabot::Metrics in the main startup
# sequence because Metrics needs the IO::Async loop. Allow the metrics object to
# be attached afterwards and immediately publish the current session count.
sub set_metrics {
    my ($self, $metrics) = @_;

    unless ($metrics && ref($metrics) && $metrics->can('set')) {
        $self->{metrics} = undef;
        return 0;
    }

    $self->{metrics} = $metrics;
    $self->_update_auth_session_metric();
    return 1;
}

# is_logged_in_id($uid) — API already expected by LoginCommands.
# Before mb372 those calls were hidden inside eval and silently failed because
# the methods did not exist.
sub is_logged_in_id {
    my ($self, $uid) = @_;
    return 0 unless defined($uid) && !ref($uid) && $uid =~ /^\d+$/;
    return $self->{logged_in}{$uid} ? 1 : 0;
}

sub set_logged_in {
    my ($self, $uid, $value) = @_;
    return 0 unless defined($uid) && !ref($uid) && $uid =~ /^\d+$/;

    if ($value) {
        delete $self->{expired_uids}{$uid};
        $self->{logged_in}{$uid} = 1;
    }
    else {
        delete $self->{logged_in}{$uid};
    }

    return 1;
}

sub set_session_user {
    my ($self, $irc_nick, $session) = @_;
    return 0 unless defined($irc_nick) && !ref($irc_nick) && $irc_nick ne '';
    return 0 unless ref($session) eq 'HASH';

    my $uid = $session->{id_user};
    return 0 unless defined($uid) && !ref($uid) && $uid =~ /^\d+$/;

    my $key = lc($irc_nick);
    my $old = $self->{sessions}{$key};
    my $old_uid = ref($old) eq 'HASH' ? $old->{id_user} : undef;

    my %copy = %$session;
    $copy{irc_nick}     = $irc_nick;
    $copy{auth}         = 1 unless defined $copy{auth};
    $copy{logged_in_at} = time() unless defined $copy{logged_in_at};

    # A cache refresh rebuilds the row. Preserve a pending WHOIS proof only
    # for the same live identity, never across logout or explicit login.
    delete $copy{whois_proof};
    if (ref($old) eq 'HASH' && $old->{whois_proof} && !exists($session->{logged_in_at})
        && ($old_uid // '') eq $uid && ($old->{hostmask} // '') eq ($copy{hostmask} // '')
        && ($old->{nickname} // '') eq ($copy{nickname} // '') && $old->{auth} && $copy{auth}) {
        $copy{whois_proof} = $old->{whois_proof};
    }
    delete $self->{expired_uids}{$uid};
    $self->{sessions}{$key} = \%copy;
    $self->{logged_in}{$uid} = 1;

    # If the same live IRC nickname changes account, do not leave the previous
    # account authenticated forever after its only session was overwritten.
    if (defined($old_uid) && "$old_uid" =~ /^\d+$/ && $old_uid != $uid) {
        $self->_invalidate_bot_session($key, $old);
        unless ($self->_has_session_for_uid($old_uid)) {
            delete $self->{logged_in}{$old_uid};
            $self->_set_db_auth($old_uid, 0);
            $self->_invalidate_bot_uid($old_uid);
        }
    }

    $self->_update_auth_session_metric();
    return 1;
}

# mb372-B1: return true when another live session still represents the account.
# mb377-B1: re-key an authenticated session when the live IRC nickname
# changes.  The NICK event does not end the IRC connection, so it must preserve
# the account authentication while replacing the old live-nick key.  Without
# this migration, a later QUIT under the new nickname cannot find the session;
# the stale old-nick session then keeps USER.auth set indefinitely.
sub rename_session {
    my ($self, $old_nick, $new_nick, %opts) = @_;

    return 0 unless defined($old_nick) && !ref($old_nick) && $old_nick ne '';
    return 0 unless defined($new_nick) && !ref($new_nick) && $new_nick ne '';

    my $sessions = ($self->{sessions} //= {});
    my $old_key  = lc($old_nick);
    my $new_key  = lc($new_nick);

    my $source_key;
    if (ref($sessions->{$old_key}) eq 'HASH') {
        $source_key = $old_key;
    }
    else {
        ($source_key) = grep {
            my $sess = $sessions->{$_};
            ref($sess) eq 'HASH'
                && lc($sess->{irc_nick} // '') eq $old_key
        } keys %$sessions;
    }

    return 0 unless defined $source_key;

    my $session = delete $sessions->{$source_key};
    return 0 unless ref($session) eq 'HASH';

    # Remove old live-nick/cache aliases before publishing the new session.
    $self->_invalidate_bot_session($source_key, $session);

    my %copy = %$session;
    $copy{irc_nick} = $new_nick;

    if (exists $opts{hostmask} && defined($opts{hostmask}) && !ref($opts{hostmask})) {
        $copy{hostmask} = $opts{hostmask};
    }
    elsif (defined($copy{hostmask}) && !ref($copy{hostmask})) {
        $copy{hostmask} =~ s/^[^!]+!/$new_nick!/;
    }

    # set_session_user() also handles a stale destination nickname safely and
    # keeps the Auth session gauge aligned with the final session map.
    return $self->set_session_user($new_nick, \%copy);
}

sub _has_session_for_uid {
    my ($self, $uid) = @_;
    return 0 unless defined $uid;

    for my $sess (values %{ $self->{sessions} || {} }) {
        next unless ref($sess) eq 'HASH';
        return 1 if defined($sess->{id_user})
            && "$sess->{id_user}" =~ /^\d+$/
            && $sess->{id_user} == $uid;
    }

    return 0;
}

# Execute once on the caller's connection. A successful zero-row UPDATE
# may mean an unchanged value or a missing user. Resolve it without replay.
sub _write_auth_state {
    my ($self, $dbh, $uid, $expected, $sql, @bind) = @_;
    return (undef, 'db_update_invalid_uid') unless ($uid // '') =~ /\A[1-9][0-9]*\z/;

    my ($sth, $rows);
    my $stage = 'prepare';
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die 'prepare';
        $stage = 'execute';
        my $rv = $sth->execute(@bind) or die 'execute';
        $stage = 'count';
        $rows = $sth->can('rows') ? $sth->rows : $rv;
        die 'statement error' if $sth->can('err') && $sth->err;
        die 'invalid row count' unless defined($rows) && "$rows" =~ /\A(?:1|0|0E0)\z/;
        1;
    };
    my $finished = !$sth || eval { $sth->finish };
    unless ($ok && $finished) {
        $stage = 'finish' if $ok;
        $self->_log(1, "Auth: database update $stage failed for uid=$uid");
        return (undef, "db_update_" . $stage . "_failed");
    }
    return (1, undef) if "$rows" eq '1';

    my $check = 'SELECT auth FROM USER WHERE id_user = ?';
    $check .= ' AND last_login IS NOT NULL' if $expected;
    my ($row, $error) = $self->_read_user_data($dbh, $check, $uid, 'auth_state', 'user');
    unless (!$error && $row && defined($row->{auth}) && "$row->{auth}" eq "$expected") {
        $self->_log(1, "Auth: database update unconfirmed for uid=$uid");
        return (undef, 'db_update_unconfirmed');
    }
    return (0, undef);
}

sub _set_db_auth {
    my ($self, $uid, $value) = @_;
    my $dbh = $self->_current_dbh;
    unless ($dbh) {
        $self->_log(1, "Auth: database unavailable for auth update");
        return undef;
    }
    my $expected = $value ? 1 : 0;
    my (undef, $error) = $self->_write_auth_state($dbh, $uid, $expected,
        "UPDATE USER SET auth=? WHERE id_user=?", $expected, $uid);
    return defined($error) ? 0 : 1;
}

sub _invalidate_bot_session {
    my ($self, $key, $sess) = @_;
    my $bot = $self->{bot};
    return unless $bot;

    my $hostmask = ref($sess) eq 'HASH' ? ($sess->{hostmask} // '') : '';

    if ($bot->can('clear_user_cache')) {
        eval {
            if ($hostmask ne '') {
                $bot->clear_user_cache($hostmask);
            }
            else {
                $bot->clear_user_cache();
            }
            1;
        };
    }

    for my $slot (qw(logged_in_by_nick sessions users_by_nick)) {
        next unless ref($bot->{$slot}) eq 'HASH';
        delete $bot->{$slot}{$key};
    }

    return 1;
}

sub _invalidate_bot_uid {
    my ($self, $uid) = @_;
    my $bot = $self->{bot};
    return unless $bot;

    # Account retirement also revokes cached fullmasks absent from sessions
    # (case variants, old nicks, or legacy UID-only login state).
    eval { $bot->clear_user_cache(); 1 } if $bot->can('clear_user_cache');

    delete $bot->{logged_in}{$uid} if ref($bot->{logged_in}) eq 'HASH';
    delete $bot->{users_by_id}{$uid} if ref($bot->{users_by_id}) eq 'HASH';
    return 1;
}

# ------------------------------------------------------------------------------
# Metrics helpers
# ------------------------------------------------------------------------------

sub _update_auth_session_metric {
    my ($self) = @_;

    return unless $self->{metrics} && $self->{metrics}->can('set');

    $self->{metrics}->set(
        'mediabot_auth_sessions_total',
        scalar keys %{ $self->{sessions} || {} }
    );

    return 1;
}

# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

# Resolve both reads on the same connection. Never attach a partial mask list.
sub _resolve_user {
    my ($self, $user_like, $dbh, %options) = @_;
    if (ref $user_like eq 'HASH' && exists $user_like->{id_user}) {
        return ($user_like, undef);
    }
    $dbh //= $self->_current_dbh;
    return (undef, "no_dbh") unless $dbh;

    my ($by_id, $value, $kind);
    if (blessed($user_like)) {
        my $uid = eval { $user_like->id } // eval { $user_like->{id} } // eval { $user_like->{id_user} };
        my $nick = eval { $user_like->nickname } // eval { $user_like->{nickname} };
        return (undef, "unknown_object_type") unless $uid || $nick;
        ($by_id, $value, $kind) = ($uid, $uid || $nick, 'object');
    } elsif (defined $user_like && $user_like ne '') {
        $by_id = $user_like =~ /^\d+$/;
        ($value, $kind) = ($user_like, 'scalar');
    } else {
        return (undef, "undef_input");
    }

    my $label = $kind . ($by_id ? '_id:' : '_nick:') . $value;
    my $sql = $by_id
        ? "SELECT id_user, nickname, username, auth FROM USER WHERE id_user = ?"
        : "SELECT id_user, nickname, username, auth FROM USER WHERE nickname = ?";
    my ($row, $err) = $self->_read_user_data($dbh, $sql, $value, $label, 'user');
    return (undef, $err) if defined $err;
    return (undef, "not_found:$label") unless $row;
    return (undef, "invalid_user_row") unless ($row->{id_user} // '') =~ /\A[1-9][0-9]*\z/;

    # Only a freshly read account can rule out a login before the mask
    # query. Every possible login, including a cloak, still needs a complete
    # read on this handle. Ordinary resolution always includes the masks.
    if (exists $options{autologin_for}) {
        return ($row, undef) if $row->{auth}
            || (($row->{username} // '') ne '#AUTOLOGIN#'
                && !_cloak_matches($row->{nickname}, $options{autologin_for}));
    }

    my ($masks, $mask_err) = $self->_read_user_data($dbh,
        "SELECT hostmask FROM USER_HOSTMASK WHERE id_user = ? ORDER BY id_user_hostmask",
        $row->{id_user}, 'hostmasks', 'masks');
    return (undef, $mask_err) if defined $mask_err;
    $row->{hostmasks} = $masks;
    return ($row, undef);
}

sub _read_user_data {
    my ($self, $dbh, $sql, $value, $label, $kind) = @_;
    my ($sth, $result);
    my $stage = 'prepare';
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die 'prepare';
        $stage = 'execute';
        $sth->execute($value) or die 'execute';
        $stage = 'fetch';
        if ($kind eq 'user') {
            $result = $sth->fetchrow_hashref;
            die 'invalid row' if defined($result) && ref($result) ne 'HASH';
        } else {
            my @masks;
            while (defined(my $row = $sth->fetchrow_arrayref)) {
                die 'invalid mask row' unless ref($row) eq 'ARRAY';
                push @masks, $row->[0] if defined $row->[0] && $row->[0] ne '';
            }
            $result = join(',', @masks);
        }
        # Some DBI drivers clear the error indicator during finish.
        die 'fetch' if $sth->err;
        1;
    };
    my $finished = !$sth || eval { $sth->finish };
    unless ($ok && $finished) {
        $stage = 'finish' if $ok;
        $self->_log(0, "_resolve_user: $kind $stage failed");
        return (undef, $stage . "_failed:$label");
    }
    return ($result, undef);
}

sub _hostmask_candidates {
    my ($fullmask) = @_;

    my @candidates;
    my %seen;

    my $raw = defined($fullmask) ? $fullmask : '';
    if ($raw ne '' && !$seen{$raw}++) {
        push @candidates, $raw;
    }

    my ($nick, $userhost) = $raw =~ /^([^!]+)!(.+)$/;
    if (defined $userhost && $userhost ne '') {
        if (!$seen{$userhost}++) {
            push @candidates, $userhost;
        }

        my $userhost_no_tilde = $userhost;
        $userhost_no_tilde =~ s/^~//;
        if ($userhost_no_tilde ne '' && !$seen{$userhost_no_tilde}++) {
            push @candidates, $userhost_no_tilde;
        }

        my $star_userhost = '*' . $userhost_no_tilde;
        if ($star_userhost ne '' && !$seen{$star_userhost}++) {
            push @candidates, $star_userhost;
        }

        if (defined $nick && $nick ne '') {
            my $full_no_tilde = $nick . '!' . $userhost_no_tilde;
            if ($full_no_tilde ne '' && !$seen{$full_no_tilde}++) {
                push @candidates, $full_no_tilde;
            }
        }
    }

    return @candidates;
}

sub _mask_specificity {
    my ($mask) = @_;
    return -1 unless defined $mask;

    my $score = length($mask);

    my $stars = () = $mask =~ /\*/g;
    my $qms   = () = $mask =~ /\?/g;

    $score -= ($stars * 10);
    $score -= ($qms * 3);

    $score += 5 if $mask =~ /!/;
    $score += 5 if $mask =~ /\@/;

    return $score;
}

sub _password_matches {
    my ($clear, $stored) = @_;

    return (0, 'no_clear_password') unless defined $clear && length $clear;
    return (0, 'no_stored_password') unless defined $stored && length $stored;

    # Supported hash formats (in order of check):
    #   1. MySQL PASSWORD(): 41 chars, starts with '*', SHA1(SHA1(pass)) — legacy
    #   2. BCrypt: starts with '$2y$' or '$2b$' — preferred for new accounts
    # A2: SHA1 plain (legacy '#' prefix) is NOT supported — intentional security decision
    # MySQL old PASSWORD() format: 41 chars, starts with '*', uppercase hex of SHA1(SHA1(pass))
    if ($stored =~ /^\*[0-9A-F]{40}\z/) {
        my $hash1 = sha1($clear);
        my $hash2 = sha1($hash1);
        my $calc  = '*' . uc(unpack('H*', $hash2));
        return ($calc eq $stored ? 1 : 0, 'mysql_password_hash');
    }

    # phpMyAdmin / other variants: lowercase hex of double sha1 without '*'
    if ($stored =~ /^[0-9a-f]{40}\z/) {
        my $hash1 = sha1_hex($clear);
        my $hash2 = sha1_hex(pack('H*',$hash1));
        return ($hash2 eq $stored ? 1 : 0, 'double_sha1_hex');
    }

    # BCrypt: $2b$, $2y$, $2a$ prefixes
    if ($stored =~ /^\$2[aby]\$/) {
        if ($HAVE_BCRYPT) {
            my $ok = eval { Crypt::Bcrypt::bcrypt_check($clear, $stored) };
            return $@ ? (0, 'bcrypt_check_error') : ($ok ? 1 : 0, 'bcrypt');
        } else {
            # Crypt::Bcrypt not installed — refuse rather than fall through
            return (0, 'bcrypt_not_available');
        }
    }

    # Fallback: compare plaintext (some historical rows)
    return ($clear eq $stored ? 1 : 0, 'plaintext_compare');
}

# mb465-B2: public, format-aware password check (bcrypt/double-SHA1/plaintext).
# For callers that used to re-hash and compare with eq — that breaks with salted
# bcrypt hashes and silently broke password changes for bcrypt accounts.
sub password_matches {
    my ($clear, $stored) = @_;
    my ($ok, $why) = _password_matches($clear, $stored);
    return wantarray ? (($ok ? 1 : 0), $why) : ($ok ? 1 : 0);
}

# ---------------------------------------------------------------------------
# maybe_upgrade_hash($self, $uid, $clear, $why, $nick, $verified_hex)
# mb466-B2 (bcrypt lazy, plan §2.5): shared lazy re-hash helper. After a
# SUCCESSFUL verification against a LEGACY hash, replace the stored password
# with a fresh bcrypt one. Factored out of verify_credentials (mb465-B3) so the
# `login` path AND the `ident` path (checkAuthByUser) migrate identically.
#
# Contract:
#   - only acts when Crypt::Bcrypt is available and $why is NOT already 'bcrypt'
#     (nothing to upgrade for an account already stored in bcrypt);
#   - best-effort: any error is caught and logged, NEVER propagated — the caller
#     has already authenticated the user, so a failed upgrade must not matter;
#   - only writes if the password still has the bytes read alongside it;
#   - no schema change: the hash prefix identifies the algorithm.
# Returns 1 if the row was upgraded, 0 otherwise (skipped or failed).
# ---------------------------------------------------------------------------
sub maybe_upgrade_hash {
    my ($self, $uid, $clear, $why, $nick, $verified_hex) = @_;
    # mb466-B2: shared lazy bcrypt upgrade (login + ident).

    return 0 unless $HAVE_BCRYPT;
    return 0 unless defined $why && $why ne 'bcrypt';
    return 0 unless defined $uid;
    return 0 unless defined($verified_hex) && length($verified_hex);

    my $dbh = $self->_current_dbh or return 0;
    my $upgraded = eval {
        require Mediabot::Helpers;
        my $new_hash = Mediabot::Helpers::make_password_hash($clear);
        if (defined $new_hash && $new_hash =~ /^\$2[aby]\$/) {
            # Compare bytes as read by the database, independent of the
            # password column's collation and client-side character decoding.
            local $dbh->{PrintError} = 0;
            my $sth_up = $dbh->prepare(
                'UPDATE USER SET password = ? WHERE id_user = ? AND HEX(password) = ?')
                or die "password update prepare failed\n";
            my $affected = $sth_up->execute($new_hash, $uid, $verified_hex);
            $sth_up->finish;
            die "password update failed\n" unless defined $affected;
            $affected == 1;
        } else {
            0;   # bcrypt indisponible côté Helpers -> on réessaiera au prochain login
        }
    };

    if ($@) {
        $self->_log(2, "maybe_upgrade_hash: lazy bcrypt upgrade failed for id=$uid");
        return 0;
    }
    elsif ($upgraded) {
        my $who = defined $nick ? " nick=$nick" : '';
        $self->_log(2, "maybe_upgrade_hash: password hash upgraded to bcrypt for id=$uid$who (was: $why)");
        return 1;
    }
    return 0;
}

sub _glob_to_re {
    my ($glob) = @_;

    # Share predictable wildcard matching without relaxing Auth's strict end.
    my $re = glob_pattern($glob);
    return qr/^$re\z/i;
}

sub _trim {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/^\s+//;
    $s =~ s/\s+$//;
    return $s;
}


# ---------------------------------------------------------------------------
# cleanup_stale_sessions($max_age_secs)
# Remove in-memory sessions older than $max_age_secs (default: 86400 = 24h).
# Called from the Scheduler or on every autologin attempt.
# ---------------------------------------------------------------------------
sub cleanup_stale_sessions {
    my ($self, $max_age) = @_;
    $max_age //= 86400;
    my $now  = time();
    my $gone = 0;
    my %affected_uid;

    for my $nick (keys %{ $self->{sessions} || {} }) {
        my $sess = $self->{sessions}{$nick};
        next unless ref($sess) eq 'HASH';

        my $age = $now - ($sess->{logged_in_at} // $now);
        next unless $age > $max_age;

        my $uid = $sess->{id_user};
        delete $self->{sessions}{$nick};
        $affected_uid{$uid} = 1 if defined $uid;
        $self->_invalidate_bot_session($nick, $sess);
        $gone++;
    }

    my $pending = $self->{expired_uids} ||= {};
    # MB1919: index survivors once after removing stale nicknames. Preserve
    # the numeric ID comparison used by _has_session_for_uid, including
    # zero-padded IDs. No additional walk during an idle retry sweep.
    my %live_uid;
    if (%affected_uid) {
        for my $session (values %{ $self->{sessions} || {} }) {
            next unless ref($session) eq 'HASH';
            my $id = $session->{id_user};
            $live_uid{0 + $id} = 1 if defined($id) && $id =~ /^\d+$/;
        }
    }
    for my $uid (keys %affected_uid) {
        next if $uid =~ /^\d+$/ && $live_uid{0 + $uid};
        delete $self->{logged_in}{$uid};
        $self->_invalidate_bot_uid($uid);
        $pending->{$uid} = ++$self->{expiry_ticket} if $uid =~ /\A[1-9][0-9]*\z/;
    }

    # One bounded batch per sweep, including sweeps with no new expiry.
    # Rotate a failed batch so one locked row cannot starve the rest.
    my @ids = sort { $pending->{$a} <=> $pending->{$b} } keys %$pending;
    splice @ids, 100 if @ids > 100;
    if (!$self->_confirm_revocations($pending, @ids)) {
        $pending->{$_} = ++$self->{expiry_ticket} for @ids;
        $self->_log(1, "Auth: expired session revocation pending");
    }

    if ($gone) {
        $self->_log(2, "cleanup_stale_sessions: removed $gone session(s) older than ${max_age}s");
        # A5: also notify console channel if bot is connected
        if ($self->{bot} && $self->{bot}->can("noticeConsoleChan")) {
            eval { $self->{bot}->noticeConsoleChan(
                "auth: $gone stale session(s) purged (max_age=${max_age}s)") };
        }
        $self->_update_auth_session_metric();
    }
    return $gone;
}


1;

__END__

=head1 NAME

Mediabot::Auth - Authentication helpers for Mediabot (with verbose debug)

=head1 DESCRIPTION

This module centralizes credential verification and autologin logic and
produces detailed debug logs so you can see exactly why a login/autologin
succeeds or fails. It is defensive and never dies; callers always get a
boolean and a short "why" string.
