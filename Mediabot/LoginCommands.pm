package Mediabot::LoginCommands;

# =============================================================================
# Mediabot::Auth — User authentication and registration
#
# Provides all auth-related commands and helpers:
#   init_auth, checkAuth, checkAuthByUser, getUserAutologin,
#   userLogin_ctx, mbRegister_ctx, userPass, userIdent,
#   userPass_ctx, userIdent_ctx, xLogin_ctx,
#   userWhoAmI_ctx, _ensure_logged_in_state, _dbg_auth_snapshot
#
# External dependencies (botNotice, logBot, getMessageHostmask, userAdd, etc.)
# remain in Mediabot.pm and are available as package functions.
# =============================================================================

use strict;
use warnings;
use utf8;   # mb621-B1: les litteraux de ce fichier sont des CARACTERES.
            # Sans cela ils sont des OCTETS, et interpoler une variable
            # venue d'IRC (mediabot.pl decode les messages entrants) fait
            # basculer toute la chaine : les octets sont relus en latin-1
            # puis re-encodes a l'envoi -> mojibake (« humeur Ã©lectrique »).

use POSIX qw(strftime);
use Digest::SHA ();      # mb465-B5: legacy fallback hash in checkAuth
use Mediabot::Auth ();   # mb465-B4: format-aware password_matches in userPass

use Exporter 'import';
use List::Util qw(min);
use Mediabot::Helpers;
use Mediabot::IRC::TextBudget qw(_irc_wire_bytes);
use Mediabot::ChannelCommands;

our @EXPORT = qw(
    init_auth
    checkAuth
    checkAuthByUser
    getUserAutologin
    userLogin_ctx
    userLogout_ctx
    mbRegister_ctx
    userPass
    userIdent
    userPass_ctx
    userIdent_ctx
    xLogin_ctx
    userWhoAmI_ctx
    _ensure_logged_in_state
    _dbg_auth_snapshot
);


sub init_auth {
    my ($self) = @_;

    $self->{auth} = Mediabot::Auth->new(
        dbh    => Mediabot::Helpers::current_dbh($self),
        logger => $self->{logger},
        bot     => $self,   # needed for noticeConsoleChan in cleanup_stale_sessions
        conf    => $self->{conf},  # B1: consistency with User::maybe_autologin
        metrics => $self->{metrics}, # mb362-B1: available in alternate/re-init paths
    );

    $self->{logger}->log(1, "Authentication module initialized");
}


# Get autologin status for a user handle (returns 1 if username='#AUTOLOGIN#', else 0)
# Get autologin status for a user handle (returns 1 if username='#AUTOLOGIN#', else 0)
sub getUserAutologin {
    my ($self, $sMatchingUserHandle) = @_;

    return 0 unless defined($sMatchingUserHandle) && $sMatchingUserHandle ne '';

    my $sQuery = "SELECT 1 FROM USER WHERE nickname = ? AND username = '#AUTOLOGIN#'";
    my $dbh = Mediabot::Helpers::current_dbh($self) or return 0;
    my $sth = $dbh->prepare($sQuery);

    unless ($sth) {
        $self->{logger}->log(1, "getUserAutologin() SQL prepare error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        return 0;
    }

    unless ($sth->execute($sMatchingUserHandle)) {
        $self->{logger}->log(1, "getUserAutologin() SQL execute error : " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        $sth->finish;
        return 0;
    }

    my $ok = $sth->fetchrow_hashref() ? 1 : 0;
    $sth->finish;

    return $ok;
}


# Get user id from user handle
sub checkAuth {
    my ($self, $iUserId, $sUserHandle, $sPassword) = @_;

    # B4: eval around the hash computation in case imports are broken.
    # mb465-B5: this value only feeds the LEGACY SQL-equality fallback below
    # (used when Auth is unavailable). It must stay the deterministic historical
    # double-SHA1 — make_password_hash now emits salted bcrypt (mb465-B1), which
    # can never match by equality.
    my $sHashedPw = eval { '*' . uc(Digest::SHA::sha1_hex(Digest::SHA::sha1($sPassword))) };
    unless (defined $sHashedPw) {
        $self->{logger}->log(1, "checkAuth() legacy hash compute failed: $@");
        return 0;
    }

    # A3: prefer Auth::verify_credentials (supports BCrypt) when available
    if ($self->{auth} && $self->{auth}->can('verify_credentials')) {
        my $ok = eval { $self->{auth}->verify_credentials($iUserId, $sUserHandle, $sPassword) };
        return $ok ? 1 : 0;
    }

    # Fallback: legacy make_password_hash path (MD5/SHA)
    my $dbh = Mediabot::Helpers::current_dbh($self) or return 0;
    my $sth = $dbh->prepare(
        "SELECT id_user FROM USER WHERE id_user = ? AND nickname = ? AND password = ?"
    );
    unless ($sth && $sth->execute($iUserId, $sUserHandle, $sHashedPw)) {
        $self->{logger}->log(1, "checkAuth() SQL Error: $DBI::errstr");
        $sth->finish if $sth;
        return 0;
    }

    my $found = $sth->fetchrow_hashref;
    $sth->finish;

    unless ($found) { return 0; }

    my $sth2 = $dbh->prepare(
        "UPDATE USER SET auth=1, last_login=NOW() WHERE id_user=?"
    );
    unless ($sth2 && $sth2->execute($iUserId)) {
        $self->{logger}->log(1, "checkAuth() UPDATE SQL Error: $DBI::errstr");
        $sth2->finish if $sth2;
        return 0;
    }
    $sth2->finish;
    delete $self->{auth}{expired_uids}{$iUserId} if $self->{auth};
    return 1;
}

# Context-based: Handle user login via private message (strictly DB nickname + password)
sub userLogin_ctx {
    my ($ctx) = @_;

    my $self  = $ctx->bot;
    my $sNick = $ctx->nick;

    my @tArgs = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # If parser prepended caller nick: [caller, user, pass] -> shift caller
    if (@tArgs >= 3 && defined $sNick && $sNick ne '' && defined $tArgs[0] && lc($tArgs[0]) eq lc($sNick)) {
        shift @tArgs;
    }

    # Expect: login <nickname_in_db> <password>
    unless (defined $tArgs[0] && $tArgs[0] ne "" && defined $tArgs[1] && $tArgs[1] ne "") {
        botNotice($self, $sNick, "Syntax error: /msg " . $self->{irc}->nick_folded . " login <username> <password>");
        return;
    }

    # MB923: a failed attempt counts once per normalized identity. The live
    # nick and requested account often coincide; sharing their key must not
    # turn the five-failure limit into a three-attempt limit.
    my %failure_key_seen;
    my @failure_keys = grep { length($_) && !$failure_key_seen{$_}++ }
        map { lc($_ // '') } ($sNick, $tArgs[0]);

    # B2/A2: brute-force throttle — tracked by IRC nick AND DB username
    # Protects the account even if the attacker changes nick between attempts.
    {
        my $now      = time();
        my $window   = 60;
        my $max_fail = 5;

        $self->{_login_failures} //= {};

        # A3: periodic cleanup of expired entries (older than 2x window)
        if (!$self->{_login_fail_cleanup} || ($now - ($self->{_login_fail_cleanup} // 0)) >= 120) {
            for my $k (keys %{ $self->{_login_failures} }) {
                delete $self->{_login_failures}{$k}
                    if ($now - ($self->{_login_failures}{$k}{ts} // 0)) > 120;
            }
            $self->{_login_fail_cleanup} = $now;
        }

        # Check both IRC nick and DB username
        for my $fail_key (@failure_keys) {
            next unless $fail_key ne '';
            my $rec = $self->{_login_failures}{$fail_key} //= { ts => $now, count => 0 };
            if ($now - $rec->{ts} >= $window) {
                $rec->{ts} = $now;
                $rec->{count} = 0;
            }
            if ($rec->{count} >= $max_fail) {
                my $wait = $window - ($now - $rec->{ts});
                $self->{logger}->log(2, "Login throttle: key=$fail_key blocked ($rec->{count} failures, ${wait}s remaining)")
                    if $self->{logger};
                botNotice($self, $sNick, "Too many failed login attempts. Please wait " . int($wait + 1) . " seconds.");
                return;
            }
        }
    }

    my $typed_user = $tArgs[0];     # MUST match USER.nickname strictly (e.g., 'teuk')
    my $typed_pass = $tArgs[1];

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        botNotice($self, $sNick, "Internal error (DB unavailable).");
        return;
    }

    my $run_select_one = sub {
        my ($sql, @bind) = @_;

        my $sth = $dbh->prepare($sql);
        unless ($sth) {
            $self->{logger}->log(1, "userLogin_ctx() SQL prepare error: $DBI::errstr Query: $sql")
                if $self->{logger};
            return (undef, "prepare");
        }

        unless ($sth->execute(@bind)) {
            $self->{logger}->log(1, "userLogin_ctx() SQL execute error: $DBI::errstr Query: $sql")
                if $self->{logger};
            $sth->finish;
            return (undef, "execute");
        }

        my $row = $sth->fetchrow_hashref;
        $sth->finish;

        return ($row, undef);
    };

    my $run_update = sub {
        my ($sql, @bind) = @_;

        my $sth = $dbh->prepare($sql);
        unless ($sth) {
            $self->{logger}->log(1, "userLogin_ctx() update SQL prepare error: $DBI::errstr Query: $sql")
                if $self->{logger};
            return (0, "prepare");
        }

        unless ($sth->execute(@bind)) {
            $self->{logger}->log(1, "userLogin_ctx() update SQL execute error: $DBI::errstr Query: $sql")
                if $self->{logger};
            $sth->finish;
            return (0, "execute");
        }

        my $rows = $sth->rows;
        $sth->finish;

        return ($rows, undef);
    };

    # 1) Fetch account strictly by DB nickname.
    # Do not SELECT the password/hash here; credential verification belongs to
    # Mediabot::Auth::verify_credentials().
    my ($row, $select_err) = $run_select_one->(q{
        SELECT
            id_user,
            nickname,
            CASE
                WHEN password IS NOT NULL AND password <> '' THEN 1
                ELSE 0
            END AS has_password,
            id_user_level
        FROM USER
        WHERE nickname = ?
        LIMIT 1
    }, $typed_user);

    if ($select_err) {
        botNotice($self, $sNick, "Internal error (query failed).");
        return;
    }

    unless ($row) {
        for my $k (@failure_keys) {
            next unless defined($k) && $k ne '';
            my $r = ($self->{_login_failures}{$k} //= { ts => time(), count => 0 });
            $r->{count}++;
            $r->{ts} //= time();
        }

        botNotice($self, $sNick, "Login failed (Unknown user).");
        $self->{metrics}->inc('mediabot_auth_failure_total') if $self->{metrics};

        my $msg = (($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // '') : '')
                . " Failed login (Unknown user: $typed_user)";
        $self->noticeConsoleChan($msg) if $self->can('noticeConsoleChan');
        logBot($self, $ctx->message, undef, "login", $typed_user, "Failed (Unknown user)");
        return;
    }

    my $id_user      = $row->{id_user};
    my $db_nick      = $row->{nickname};
    my $has_password = defined($row->{has_password}) ? int($row->{has_password}) : 0;
    my $level_id     = $row->{id_user_level};

    unless ($has_password) {
        botNotice($self, $sNick, "Your password is not set. Use /msg " . $self->{irc}->nick_folded . " pass <password>");
        return;
    }

    unless ($self->{auth} && $self->{auth}->can('verify_credentials')) {
        $self->{logger}->log(1, "userLogin_ctx() Auth module unavailable for credential verification")
            if $self->{logger};
        botNotice($self, $sNick, "Internal error (auth module unavailable).");
        return;
    }

    # 2) Verify credentials through Mediabot::Auth.
    if ($self->{auth}->verify_credentials($id_user, $db_nick, $typed_pass)) {
        # 3) Mark authenticated and stamp last_login
        my ($rows, $upd_err) = $run_update->(
            "UPDATE USER SET auth=1, last_login=NOW() WHERE id_user=?",
            $id_user,
        );

        if ($upd_err) {
            botNotice($self, $sNick, "Internal error (auth update failed).");
            return;
        }

        # 4) Register the caller's hostmask in USER_HOSTMASK if not already present
        my $fullmask = ($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // '') : '';
        my $hostmask = getMessageHostmask($self, $ctx->message);

        if ($hostmask && $hostmask ne '') {
            my ($hm_row, $hm_err) = $run_select_one->(
                "SELECT id_user_hostmask FROM USER_HOSTMASK WHERE id_user=? AND hostmask=? LIMIT 1",
                $id_user,
                $hostmask,
            );

            if ($hm_err) {
                $self->{logger}->log(1, "login: failed to check hostmask registration for id_user=$id_user hostmask=$hostmask")
                    if $self->{logger};
            }
            elsif (!$hm_row) {
                my ($hm_rows, $hm_ins_err) = $run_update->(
                    "INSERT INTO USER_HOSTMASK (id_user, hostmask) VALUES (?, ?)",
                    $id_user,
                    $hostmask,
                );

                if ($hm_ins_err) {
                    $self->{logger}->log(1, "login: failed to register hostmask '$hostmask' for id_user=$id_user")
                        if $self->{logger};
                }
                else {
                    $self->{logger}->log(2, "login: registered hostmask '$hostmask' for id_user=$id_user")
                        if $self->{logger};
                    clear_user_cache($self, $fullmask);
                }
            }
        }

        # mb372-B1: register the live IRC nickname through the real Auth API.
        # The former direct hash write used the DB handle as key, so QUIT/PART/
        # KICK callbacks using the live nick could not close the session.
        my $auth_state_ok = eval {
            die "set_logged_in failed"
                unless $self->{auth}->set_logged_in($id_user, 1);
            die "set_session_user failed"
                unless $self->{auth}->set_session_user($sNick, {
                    id_user        => $id_user,
                    nickname       => $db_nick,
                    irc_nick       => $sNick,
                    id_user_level  => $level_id,
                    auth           => 1,
                    hostmask       => $fullmask,
                    logged_in_at   => time(),
                });
            1;
        };
        unless ($auth_state_ok) {
            my $err = $@ || 'Auth session registration failed';
            $err =~ s/\s+/ /g;
            $self->{logger}->log(1, "login: failed to register live Auth session for '$sNick': $err")
                if $self->{logger};

            # Do not leave persistent auth=1 behind when the in-memory session
            # could not be established.
            $run_update->("UPDATE USER SET auth=0 WHERE id_user=?", $id_user);
            botNotice($self, $sNick, "Internal error (auth session unavailable).");
            return;
        }

        # The same prefix may have been cached as auth=0 immediately before the
        # login command.  Drop it now so the next command sees auth=1 at once.
        clear_user_cache($self, $fullmask) if $fullmask;

        # Resolve level description from USER_LEVEL
        my $level_desc = $level_id // "unknown";
        my ($level_row, $level_err) = $run_select_one->(
            "SELECT description FROM USER_LEVEL WHERE id_user_level=?",
            $level_id,
        );

        if (!$level_err && $level_row && defined $level_row->{description}) {
            $level_desc = $level_row->{description};
        }

        delete $self->{_login_failures}{lc($sNick // '')};       # reset on success
        delete $self->{_login_failures}{lc($typed_user // '')};  # reset target account too

        botNotice($self, $sNick, "Login successful as $db_nick (Level: $level_desc)");
        $self->{metrics}->inc('mediabot_auth_success_total') if $self->{metrics};

        my $msg = (($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // '') : '')
                . " Successful login as $db_nick (Level: $level_desc)";
        $self->noticeConsoleChan($msg) if $self->can('noticeConsoleChan');
        logBot($self, $ctx->message, undef, "login", $typed_user, "Success");
    }
    else {
        for my $k (@failure_keys) {
            next unless $k ne '';
            my $r = ($self->{_login_failures}{$k} //= { ts => time(), count => 0 });
            $r->{count}++;
        }

        botNotice($self, $sNick, "Login failed (Bad password).");
        $self->{metrics}->inc('mediabot_auth_failure_total') if $self->{metrics};

        my $msg = (($ctx->message && $ctx->message->can('prefix')) ? ($ctx->message->prefix // '') : '')
                . " Failed login (Bad password)";
        $self->noticeConsoleChan($msg) if $self->can('noticeConsoleChan');
        logBot($self, $ctx->message, undef, "login", $typed_user, "Failed (Bad password)");
    }
}



# Context-based logout command
sub userLogout_ctx {
    my ($ctx) = @_;
    return unless $ctx;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my $user = $ctx->user;

    unless ($user && $user->is_authenticated) {
        botNotice($self, $nick, "You are not logged in.");
        return;
    }

    my $uid      = eval { $user->id } // 0;
    my $username = eval { $user->nickname } // $nick;

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        $self->{logger}->log(1, "userLogout_ctx() no database handle")
            if $self->{logger};
        botNotice($self, $nick, "Internal error during logout.");
        return;
    }

    my $sql = "UPDATE USER SET auth=0 WHERE id_user=?";
    my $sth = $dbh->prepare($sql);

    unless ($sth) {
        $self->{logger}->log(1, "userLogout_ctx() SQL prepare error: $DBI::errstr Query: $sql")
            if $self->{logger};
        botNotice($self, $nick, "Internal error during logout.");
        return;
    }

    unless ($sth->execute($uid)) {
        $self->{logger}->log(1, "userLogout_ctx() SQL execute error: $DBI::errstr Query: $sql")
            if $self->{logger};
        $sth->finish;
        botNotice($self, $nick, "Internal error during logout.");
        return;
    }

    $sth->finish;

    # mb372-B1: clear the live Auth session and metrics as well.  The SQL update
    # above already persisted auth=0, hence skip_db avoids a duplicate UPDATE.
    eval { $self->{auth}->logout($nick, skip_db => 1) }
        if $self->{auth} && $self->{auth}->can('logout');

    # Invalidate user cache so subsequent commands see auth=0 immediately
    my $logout_mask = eval { $ctx->message->prefix } // '';
    clear_user_cache($self, $logout_mask) if $logout_mask;

    $self->{logger}->log(1, "logout: $username (id=$uid) logged out")
        if $self->{logger};
    botNotice($self, $nick, "Logged out successfully.");
    logBot($self, $ctx->message, undef, "logout", $username);
    return 1;
}


# check user Level
sub mbRegister_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my ($user, $pass) = @args;

    unless (defined($user) && $user ne '' && defined($pass) && $pass ne '') {
        $self->botNotice($nick, "Syntax: register <username> <password>");
        return;
    }

    my $count = userCount($self);
    unless (defined $count) {
        $self->botNotice($nick, "Registration unavailable. Try again later.");
        return;
    }
    if ($count > 0) {
        $self->{logger}->log(1, "Register attempt ignored (users already exist): " . ($ctx->message->prefix // ''));
        return;
    }

    my $mask = getMessageHostmask($self, $ctx->message);
    my $status;
    my $id = Mediabot::Helpers::register_first_owner($self, $mask, $user, $pass, \$status);
    unless (defined $id) {
        return if $status eq 'occupied';
        if ($status eq 'uncertain') {
            botNotice($self, $nick, "Registration unconfirmed. Verify the account before retrying.");
            logBot($self, $ctx->message, undef, 'register', 'Unconfirmed');
            return;
        }
        botNotice($self, $nick, "Register failed");
        logBot($self, $ctx->message, undef, 'register', 'Failed');
        return;
    }

    # The Owner and mask are committed. The console is optional and its
    # outcome must never invite a second registration of the account.
    my ($cid, $console) = eval { getConsoleChan($self) };
    my $lookup_error = $@;
    my $audit = 'Success';
    my $warning;
    if ($lookup_error || defined($cid) || defined($console)) {
        my $granted = !$lookup_error && defined($cid) && defined($console) && eval {
            registerChannel($self, $ctx->message, $nick, $cid, $id, $console, $user);
        };
        if ($granted) {
            $self->{logger}->log(1, "Register: auto-registered $user (id=$id) on console channel $console at level 500");
        } else {
            $audit = 'Owner created, console grant unconfirmed';
            $warning = "Owner created. Console level 500 unconfirmed. Check console access separately.";
            $self->{logger}->log(1, "Register: console grant unconfirmed for id_user=$id");
        }
    } else {
        $self->{logger}->log(1, "Register: no console channel configured for id_user=$id");
    }
    botNotice($self, $nick, "Registered $user as Owner (id_user: $id) with hostmask $mask");
    botNotice($self, $nick, $warning) if defined $warning;
    logBot($self, $ctx->message, undef, 'register', $audit);
}

# Context-based: Allows the bot Owner to send a raw IRC command manually
sub userPass {
    my ($self, $message, $sNick, @tArgs) = @_;

    my $user = $self->get_user_from_message($message);

    unless (defined($user) && defined($user->nickname)) {
        my $msg = $message->prefix . " Failed pass command, unknown user $sNick (" . $message->prefix . ")";
        noticeConsoleChan($self, $msg);
        logBot($self, $message, undef, "pass", "Failed - unknown user $sNick");
        botNotice($self, $sNick, "You must be known by the bot before setting a password.");
        return 0;
    }

    my $uid = $user->id;

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        botNotice($self, $sNick, "Internal error (DB unavailable).");
        return 0;
    }
    my $sth_current = $dbh->prepare(
        "SELECT password FROM USER WHERE id_user = ? LIMIT 1"
    );

    unless ($sth_current && $sth_current->execute($uid)) {
        $self->{logger}->log(1, "userPass() SQL error while reading current password: $DBI::errstr")
            if $self->{logger};
        $sth_current->finish if $sth_current;
        botNotice($self, $sNick, "Internal error (password check failed).");
        return 0;
    }

    my ($stored_hash) = $sth_current->fetchrow_array;
    $sth_current->finish;

    my $has_password = defined($stored_hash) && $stored_hash ne '' ? 1 : 0;

    my ($old_password, $new_password);

    if ($has_password) {
        ($old_password, $new_password) = @tArgs;

        unless (defined($old_password) && $old_password ne '' && defined($new_password) && $new_password ne '') {
            botNotice($self, $sNick, "Syntax: pass <oldpassword> <newpassword>");
            return 0;
        }

        # mb465-B4: verify the OLD password with the format-aware matcher.
        # The previous check re-hashed and compared with `eq`, which (a) breaks
        # by design with salted bcrypt hashes — a bcrypt account could NEVER
        # change its password — and (b) would break for every account once
        # make_password_hash emits bcrypt (mb465-B1).
        my $old_ok = eval { Mediabot::Auth::password_matches($old_password, $stored_hash) };
        if ($@) {
            my $err = $@; chomp $err;
            $self->{logger}->log(1, "userPass() old password check failed: $err")
                if $self->{logger};
            botNotice($self, $sNick, "Internal error (password check failed).");
            logBot($self, $message, undef, "pass", "Failed - old hash error");
            return 0;
        }
        unless ($old_ok) {
            botNotice($self, $sNick, "Current password is invalid.");
            logBot($self, $message, undef, "pass", "Failed - bad old password");
            return 0;
        }
    }
    else {
        ($new_password) = @tArgs;

        unless (defined($new_password) && $new_password ne '') {
            botNotice($self, $sNick, "Syntax: pass <newpassword>");
            return 0;
        }
    }

    my $sHashedNewPw;
    my $hash_ok = eval {
        $sHashedNewPw = make_password_hash($new_password);
        1;
    };

    unless ($hash_ok && defined $sHashedNewPw) {
        my $err = $@ || 'make_password_hash returned undef';
        chomp $err;

        $self->{logger}->log(1, "userPass() make_password_hash failed: $err")
            if $self->{logger};

        botNotice($self, $sNick, "Internal error (hash compute failed).");
        logBot($self, $message, undef, "pass", "Failed - hash error");
        return 0;
    }

    my $sQuery = "UPDATE USER SET password=? WHERE id_user=?";
    my $sth = $dbh->prepare($sQuery);

    unless ($sth && $sth->execute($sHashedNewPw, $uid)) {
        $self->{logger}->log(1, "SQL Error: $DBI::errstr - Query: $sQuery")
            if $self->{logger};
        $sth->finish if $sth;
        botNotice($self, $sNick, "Internal error (password update failed).");
        return 0;
    }

    $sth->finish;

    my $msg = "userPass() Set password for $sNick (user_id: $uid, host: " . $message->prefix . ")";
    $self->{logger}->log(3, $msg) if $self->{logger};
    noticeConsoleChan($self, $msg);

    botNotice($self, $sNick, "Password set.");
    botNotice($self, $sNick, "You may now login with /msg " . $self->{irc}->nick_folded . " login " . $user->nickname . " <password>");
    logBot($self, $message, undef, "pass", "Success");

    return 1;
}



sub userIdent {
	my ($self,$message,$sNick,@tArgs) = @_;
	#login <username> <password>
	if (defined($tArgs[0]) && ($tArgs[0] ne "") && defined($tArgs[1]) && ($tArgs[1] ne "")) {
		my ($id_user,$bAlreadyExists) = checkAuthByUser($self,$message,$tArgs[0],$tArgs[1]);
		if ( $bAlreadyExists ) {
			botNotice($self,$sNick,"This hostmask is already set");
		}
		elsif ( $id_user ) {
			botNotice($self,$sNick,"Ident successfull as " . $tArgs[0] . " new hostmask added");
			my $sNoticeMsg = $message->prefix . " Ident successfull from $sNick as " . $tArgs[0] . " id_user : $id_user";
			noticeConsoleChan($self,$sNoticeMsg);
			logBot($self,$message,undef,"ident",$tArgs[0]);
		}
		else {
			my $sNoticeMsg = $message->prefix . " Ident failed (Bad password)";
			$self->{logger}->log(0,$sNoticeMsg);
			noticeConsoleChan($self,$sNoticeMsg);
			logBot($self,$message,undef,"ident",$sNoticeMsg);
		}
	}
}

sub checkAuthByUser {
    my ($self, $message, $sUserHandle, $sPassword) = @_;

    return (0, 0) unless defined($sUserHandle) && $sUserHandle ne '';
    return (0, 0) unless defined($sPassword)   && $sPassword   ne '';

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        $self->{logger}->log(1, "checkAuthByUser() no database handle")
            if $self->{logger};
        return (0, 0);
    }

    # mb465-B6: fetch the stored hash and verify with the format-aware matcher.
    # The previous `WHERE nickname=? AND password=?` SQL equality only worked
    # for deterministic legacy hashes — it was already broken for accounts
    # stored in bcrypt, and would break for everyone once make_password_hash
    # emits salted bcrypt (mb465-B1).
    my $sCheckAuthQuery = "SELECT id_user, password, HEX(password) AS password_hex FROM USER WHERE nickname = ?";
    my $sth = $dbh->prepare($sCheckAuthQuery);

    unless ($sth) {
        $self->{logger}->log(1, "checkAuthByUser() SQL prepare error: " . $DBI::errstr . " Query: " . $sCheckAuthQuery)
            if $self->{logger};
        return (0, 0);
    }

    unless ($sth->execute($sUserHandle)) {
        $self->{logger}->log(1, "checkAuthByUser() SQL execute error: " . $DBI::errstr . " Query: " . $sCheckAuthQuery)
            if $self->{logger};
        $sth->finish;
        return (0, 0);
    }

    my $ref = $sth->fetchrow_hashref();
    unless ($ref) {
        $sth->finish;
        return (0, 0);
    }

    my $id_user     = $ref->{id_user};
    my $stored_pw   = $ref->{password};
    $sth->finish;

    my ($pw_ok, $pw_why) = eval { Mediabot::Auth::password_matches($sPassword, $stored_pw // '') };
    if ($@) {
        my $err = $@; chomp $err;
        $self->{logger}->log(1, "checkAuthByUser() password check failed: $err")
            if $self->{logger};
        return (0, 0);
    }
    return (0, 0) unless $pw_ok;

    # mb466-B2 (bcrypt lazy, plan §2.5): the `ident` path verifies with the
    # format-aware matcher (mb465-B6) but historically never migrated legacy
    # hashes, unlike the `login` path. Trigger the SAME shared lazy upgrade so a
    # user who only ever idents still ends up stored in bcrypt. Best-effort:
    # maybe_upgrade_hash() swallows and logs any error and never dies.
    if ($self->{auth} && $self->{auth}->can('maybe_upgrade_hash')) {
        eval { $self->{auth}->maybe_upgrade_hash($id_user, $sPassword, $pw_why, $sUserHandle, $ref->{password_hex}) };
    }

    my $sHostmask = getMessageHostmask($self, $message);
    unless (defined($sHostmask) && $sHostmask ne '') {
        $self->{logger}->log(1, "checkAuthByUser() could not resolve hostmask for $sUserHandle")
            if $self->{logger};
        return (0, 0);
    }

    $self->{logger}->log(3, "checkAuthByUser() Hostmask : $sHostmask to add to $sUserHandle")
        if $self->{logger};

    my $sql_check_hostmask = "SELECT id_user_hostmask FROM USER_HOSTMASK WHERE id_user=? AND hostmask=? LIMIT 1";
    my $chk = $dbh->prepare($sql_check_hostmask);

    unless ($chk) {
        $self->{logger}->log(1, "checkAuthByUser() hostmask SQL prepare error: " . $DBI::errstr . " Query: " . $sql_check_hostmask)
            if $self->{logger};
        return (0, 0);
    }

    unless ($chk->execute($id_user, $sHostmask)) {
        $self->{logger}->log(1, "checkAuthByUser() hostmask SQL execute error: " . $DBI::errstr . " Query: " . $sql_check_hostmask)
            if $self->{logger};
        $chk->finish;
        return (0, 0);
    }

    if ($chk->fetchrow_arrayref) {
        $chk->finish;
        return ($id_user, 1);
    }

    $chk->finish;

    Mediabot::Helpers::invalidate_hostmask_miss($self);
    my $sql_insert_hostmask = "INSERT INTO USER_HOSTMASK (id_user, hostmask) VALUES (?, ?)";
    my $ins = $dbh->prepare($sql_insert_hostmask);

    unless ($ins) {
        $self->{logger}->log(1, "checkAuthByUser() insert hostmask SQL prepare error: " . $DBI::errstr . " Query: " . $sql_insert_hostmask)
            if $self->{logger};
        return (0, 0);
    }

    unless ($ins->execute($id_user, $sHostmask)) {
        $self->{logger}->log(1, "checkAuthByUser() insert hostmask SQL execute error: " . $DBI::errstr . " Query: " . $sql_insert_hostmask)
            if $self->{logger};
        $ins->finish;
        return (0, 0);
    }

    $ins->finish;
    return ($id_user, 0);
}


# Context-based cstat: one-line output, truncated with "..."
sub userWhoAmI_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;
    my $user = $ctx->user;

    # Ensure we have a user object
    unless ($user && defined(eval { $user->id })) {
        botNotice($self, $nick, "User not found with this hostmask");
        return;
    }

    # Require authentication (whoami is meant for "current logged-in identity")
    unless ($user->is_authenticated) {
        botNotice(
            $self, $nick,
            "You must be logged in: /msg "
            . $self->{irc}->nick_folded
            . " login <username> <password>"
        );
        return;
    }

    my $uid   = eval { $user->id } // 0;
    my $uname = eval { $user->nickname } // eval { $user->handle } // $nick;

    my $lvl_desc = eval { $user->level_description } || eval { $user->level } || 'Unknown';

    # Base line
    botNotice($self, $nick, "User: $uname (Id: $uid - $lvl_desc)");

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) {
        $self->{logger}->log(1, "userWhoAmI_ctx() no database handle")
            if $self->{logger};
        botNotice($self, $nick, "Internal error (DB unavailable).");
        return;
    }

    # Pull DB details.
    # Do not SELECT the password/hash value here: whoami only needs to know
    # whether a password exists.
    my $sql = q{
        SELECT
            username,
            CASE
                WHEN password IS NOT NULL AND password <> '' THEN 1
                ELSE 0
            END AS has_password,
            creation_date,
            last_login,
            auth
        FROM USER
        WHERE id_user = ?
        LIMIT 1
    };
    my $sth = $dbh->prepare($sql);

    unless ($sth) {
        $self->{logger}->log(1, "userWhoAmI_ctx() SQL prepare error: $DBI::errstr | Query: $sql")
            if $self->{logger};
        botNotice($self, $nick, "Internal error (query failed).");
        return;
    }

    unless ($sth->execute($uid)) {
        $self->{logger}->log(1, "userWhoAmI_ctx() SQL execute error: $DBI::errstr | Query: $sql")
            if $self->{logger};
        $sth->finish;
        botNotice($self, $nick, "Internal error (query failed).");
        return;
    }

    my $ref = $sth->fetchrow_hashref();
    $sth->finish;

    unless ($ref) {
        botNotice($self, $nick, "User record not found in database (id=$uid)");
        logBot($self, $ctx->message, undef, "whoami");
        return;
    }

    my $created    = $ref->{creation_date} // 'N/A';
    my $last_login = $ref->{last_login}    // 'never';

    # Fetch hostmasks from USER_HOSTMASK.
    # Do not GROUP_CONCAT everything into one huge IRC line: hostmasks can
    # grow over time, so we paginate them below.
    my @hostmasks;
    my $hm_sql = "SELECT hostmask FROM USER_HOSTMASK WHERE id_user=? ORDER BY id_user_hostmask LIMIT 20";
    my $hm_sth = $dbh->prepare($hm_sql);

    unless ($hm_sth) {
        $self->{logger}->log(1, "userWhoAmI_ctx() hostmask SQL prepare error: $DBI::errstr | Query: $hm_sql")
            if $self->{logger};
    }
    elsif (!$hm_sth->execute($uid)) {
        $self->{logger}->log(1, "userWhoAmI_ctx() hostmask SQL execute error: $DBI::errstr | Query: $hm_sql")
            if $self->{logger};
        $hm_sth->finish;
    }
    else {
        while (my $hm_ref = $hm_sth->fetchrow_hashref) {
            push @hostmasks, $hm_ref->{hostmask}
                if defined($hm_ref->{hostmask}) && $hm_ref->{hostmask} ne '';
        }

        $hm_sth->finish;
    }

    my $db_auth = $ref->{auth} ? 1 : 0;

    # Password set: use the SQL boolean, never the password/hash value.
    my $has_password = defined($ref->{has_password}) ? int($ref->{has_password}) : 0;
    my $pass_set     = $has_password ? "Password set" : "Password not set";

    # AUTOLOGIN status
    my $db_username = defined($ref->{username}) ? $ref->{username} : '';
    my $autologin   = ($db_username eq '#AUTOLOGIN#') ? "ON" : "OFF";

    my $auth_status = $db_auth ? "logged in" : "not logged in";

    # Compact — 2 NOTICE lines to avoid Excess Flood
    my $info1 = eval { $user->info1 } // eval { $user->{info1} } // '';
    my $info2 = eval { $user->info2 } // eval { $user->{info2} } // '';

    botNotice($self, $nick, "$pass_set | Status: $auth_status | AUTOLOGIN: $autologin");

    if (@hostmasks) {
        my $mask_count = scalar(@hostmasks);
        botNotice($self, $nick, "Masks: $mask_count shown, max 20");

        # Reserve the widest possible page prefix before consuming another mask.
        # An oversized single mask keeps its own page and the existing truncation.
        my $body_budget = 360 - _irc_wire_bytes(
            sprintf("whoami-masks[%02d/%02d]: ", $mask_count, $mask_count));
        my @pages;
        while (@hostmasks) {
            my $body = shift @hostmasks;
            if (@hostmasks && _irc_wire_bytes($body . ' | ' . $hostmasks[0]) <= $body_budget) {
                $body .= ' | ' . shift @hostmasks;
            }
            push @pages, $body;
        }

        my $total_pages = scalar @pages;
        my $page = 1;
        for my $body (@pages) {
            my $line = sprintf("whoami-masks[%02d/%02d]: %s", $page, $total_pages, $body);
            if (_irc_wire_bytes($line) > 360) {
                $line = truncate_utf8($line, 357);
            }

            botNotice($self, $nick, $line);
            $page++;
        }
    }
    else {
        botNotice($self, $nick, "Masks: N/A");
    }

    botNotice(
        $self,
        $nick,
        "Created: $created | Last: $last_login"
        . ($info1 ne '' && $info1 ne 'N/A' ? " | $info1" : "")
        . ($info2 ne '' && $info2 ne 'N/A' ? " | $info2" : "")
    );

    logBot($self, $ctx->message, undef, "whoami");
    return 1;
}


# Add a new public command to the database (Administrator+)
sub userPass_ctx {
    my ($ctx) = @_;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    userPass($ctx->bot, $ctx->message, $ctx->nick, @args);
}

sub userIdent_ctx {
    my ($ctx) = @_;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    userIdent($ctx->bot, $ctx->message, $ctx->nick, @args);
}

sub xLogin_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;

    my $conf = $self->{conf};

    # --- Resolve user from context ---
    my $user = $ctx->user;
    unless ($user && $user->is_authenticated) {
        my $who = $user ? $user->nickname : "unknown";
        my $sNoticeMsg = $message->prefix . " xLogin command attempt (user $who is not logged in)";
        noticeConsoleChan($self, $sNoticeMsg);
        botNotice(
            $self,
            $nick,
            "You must be logged to use this command : /msg "
              . $self->{irc}->nick_folded
              . " login username password"
        );
        logBot($self, $message, undef, "xLogin", $sNoticeMsg);
        return;
    }

    # --- Check privileges (Master+) ---
    unless (eval { $user->has_level("Master") }) {
        my $lvl = eval { $user->level_description } || eval { $user->level } || '?';
        my $sNoticeMsg = $message->prefix
            . " xLogin command attempt (command level [Master] for user "
            . $user->nickname . " [$lvl])";
        noticeConsoleChan($self, $sNoticeMsg);
        botNotice(
            $self,
            $nick,
            "This command is not available for your level. Contact a bot master."
        );
        logBot($self, $message, undef, "xLogin", $sNoticeMsg);
        return;
    }

    # MB838: the same controller handles startup and periodic recovery. Never
    # accept account/password arguments from IRC and never claim login success
    # merely because a LOGIN was queued.
    my @args=ref($ctx->args) eq 'ARRAY'?@{$ctx->args}:();
    if (@args && (@args!=1 || lc($args[0]) ne 'status')) {
        botNotice($self,$nick,'Syntax: xauth [status] (xlogin is also accepted). Credentials come from private configuration.');
        return;
    }
    my $controller=$self->xauth;
    if (@args) {
        my $s=$controller->status;
        botNotice($self,$nick,'XAUTH state='.$s->{state}
            .' | +x='.($s->{want_x}?($s->{cloak}?'confirmed':'unconfirmed'):'not requested')
            .' | check interval='.$s->{interval}.'s'
            .' | last verified='.(defined($s->{verified_age})?$s->{verified_age}.'s ago':'never'));
        return 1;
    }
    my $ok=$controller->request;
    botNotice($self,$nick,$ok
        ? 'X authentication check requested. Recovery and configured +x require server confirmation; use xauth status.'
        : 'X authentication check unavailable. Check the Undernet network type, private service settings and IRC connection.');
    logBot($self,$message,undef,'xLogin',$ok?'check_requested':'check_unavailable');
    return $ok;

}

# yomomma
# Send a random "Yomomma" joke, or a specific one by ID.
# Usage:
#   yomomma           -> random joke
#   yomomma <id>      -> joke with given id_yomomma
sub _dbg_auth_snapshot {
    my ($self, $stage, $user, $nick, $fullmask, $diagnostics) = @_;

    # This read is diagnostic only. Keep log-only adapters working.
    my $log = $self->{logger};
    return if $log->can('is_level_enabled') && !$log->is_level_enabled(3);

    my $uid = eval { $user && $user->can('id') ? $user->id : undef } // ($user->{id_user} // $user->{id} // undef);
    my $user_auth = $user ? $user->{auth} : undef;

    my $db_auth = 'n/a';
    if ($uid && $diagnostics && $diagnostics->{timed_out}) {
        $db_auth = 'skipped';
    }
    elsif ($uid) {
        my $dbh = Mediabot::Helpers::current_dbh($self);
        if (!$dbh) { $db_auth = 'err'; }
        else {
            my $value;
            my $ok = eval {
                ($value) = $dbh->selectrow_array('SELECT auth FROM USER WHERE id_user=?', undef, $uid);
                1;
            };
            # DBI can return an empty list or throw, depending on RaiseError.
            if ((!$ok || !defined $value) && Mediabot::Helpers::_sql_lock_timed_out($dbh)) {
                $diagnostics->{timed_out} = 1 if $diagnostics;
                $db_auth = 'err';
            } else {
                $db_auth = $ok ? _bool_str($value) : 'err';
            }
        }
    }

    my $auth_mod = 'n/a';
    if ($self->{auth} && $uid) {
        my $ok = eval { $self->{auth}->is_logged_in_id($uid) };
        $auth_mod = defined $ok ? $ok : 'err';
    }

    my $sess_auth = eval { $self->{sessions}{lc($nick)}{auth} } // undef;
    my $cache_id  = eval { $self->{logged_in}{$uid} } // undef;

    $self->{logger}->log(
        3,
        sprintf("🔎 AUTH[%s] uid=%s user.auth=%s db.auth=%s authmod=%s cache.logged_in=%s session[%s].auth=%s mask='%s'",
            $stage,
            (defined $uid ? $uid : 'undef'),
            _bool_str($user_auth),
            $db_auth,
            ( $auth_mod eq 'n/a' || $auth_mod eq 'err' ? $auth_mod : _bool_str($auth_mod) ),
            _bool_str($cache_id),
            (defined $nick ? $nick : ''),
            _bool_str($sess_auth),
            (defined $fullmask ? $fullmask : '')
        )
    );
}

# Force les caches mémoire si la DB dit auth=1 (utile si du vieux code lit ailleurs)
sub _ensure_logged_in_state {
    my ($self, $user, $nick, $fullmask) = @_;
    return unless $user;

    my $uid = eval { $user->can('id') ? $user->id : undef } // ($user->{id_user} // $user->{id} // undef);
    return unless $uid;

    # Never rebuild a session from an unconfirmed expired database flag.
    if ($self->{auth} && $self->{auth}{expired_uids}{$uid}) {
        $user->{auth} = 0;
        return;
    }
    my $dbh = Mediabot::Helpers::current_dbh($self) or return;
    my ($auth_db) = $dbh->selectrow_array('SELECT auth FROM USER WHERE id_user=?', undef, $uid);
    return unless $auth_db;

    $user->{auth} = 1;

    if ($self->{auth}) {
        eval { $self->{auth}->set_logged_in($uid, 1) };
        eval {
            $self->{auth}->set_session_user($nick, {
                id_user        => $uid,
                nickname       => $user->{nickname},
                username       => $user->{username},
                id_user_level  => $user->{id_user_level},
                auth           => 1,
                hostmask       => $fullmask,
            })
        };
        # last_login is stamped by the real login/autologin SQL path.  Merely
        # rebuilding in-memory state must not write it again on every message.
    }

    $self->{logged_in}{$uid}           = 1;
    $self->{logged_in_by_nick}{lc $nick} = 1;
    $self->{sessions}{lc $nick} = {
        id_user        => $uid,
        nickname       => $user->{nickname},
        username       => $user->{username},
        id_user_level  => $user->{id_user_level},
        auth           => 1,
        hostmask       => $fullmask,
    };
    $self->{users_by_id}{$uid} = {
        id_user        => $uid,
        nickname       => $user->{nickname},
        username       => $user->{username},
        id_user_level  => $user->{id_user_level},
        auth           => 1,
        hostmask       => $fullmask,
    };
    $self->{users_by_nick}{lc $nick} = {
        id_user        => $uid,
        nickname       => $user->{nickname},
        username       => $user->{username},
        id_user_level  => $user->{id_user_level},
        auth           => 1,
        hostmask       => $fullmask,
    };
}

# Simple echo command using Mediabot::Context as a first integration step

1;
