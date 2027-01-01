package Mediabot::DB;

use strict;
use warnings;
use DBI;
use Scalar::Util qw(weaken refaddr);
use Time::HiRes ();

# CHARSET_MODE:
#   utf8mb4 (défaut) -> SET NAMES utf8mb4, etc.
#   latin1           -> SET NAMES latin1 (compat héritage)
#   off              -> ne touche pas au charset/collation de session

# Classify transport errors independently of the supervisor policy.
sub _startup_transport_error {
    my ($error) = @_;
    return defined($error) && $error =~ /\A(?:2002|2003|2006|2013|2055)\z/;
}

sub _startup_connect_exit {
    my ($error) = @_;
    return 1 unless ($ENV{MEDIABOT_SYSTEMD_DB_RETRY} // '') eq '1';
    return _startup_transport_error($error) ? 69 : 1;
}

sub _startup_connect_hint {
    my ($error) = @_;
    return "Database connection unavailable (DBI $error). Check MariaDB availability, host and port."
        if _startup_transport_error($error);
    return 'Access denied (DBI 1045). Check your credentials in mediabot.conf and MariaDB account permissions.'
        if defined($error) && $error eq '1045';
    return 'Unknown database (DBI 1049). Check MAIN_PROG_DDBNAME in mediabot.conf.'
        if defined($error) && $error eq '1049';
    return 'Check the DBI error above and the [mysql] settings in mediabot.conf.';
}

sub new {
    my ($class, $conf, $logger) = @_;
    my $self = {
        conf   => $conf,
        logger => $logger,
        dbh    => undef,
    };
    bless $self, $class;

    my $dbname = $conf->get('mysql.MAIN_PROG_DDBNAME') || '';
    my $dbhost = $conf->get('mysql.MAIN_PROG_DBHOST')  || 'localhost';
    my $dbuser = $conf->get('mysql.MAIN_PROG_DBUSER')  || '';
    my $dbpass = $conf->get('mysql.MAIN_PROG_DBPASS')  || '';
    my $dbport = $conf->get('mysql.MAIN_PROG_DBPORT')  || 3306;

    # Commutateur de compatibilité (configurable dans mediabot.conf)
    my $mode = lc($conf->get('mysql.CHARSET_MODE') // 'utf8mb4');   # utf8mb4 | latin1 | off
    $self->{charset_mode} = $mode;

    unless ($dbname && $dbuser) {
 $logger->log(0, " Missing DB configuration: DDBNAME or DBUSER is undefined.");
        $logger->log(0, "Check your [mysql] section in mediabot.conf");
        exit 1;
    }

    $logger->log(1, "Connecting to DB: $dbname at $dbhost:$dbport (charset_mode=$mode)");

    # DBD::MariaDB refuses port when host=localhost (uses Unix socket instead)
    # Force TCP by converting localhost to 127.0.0.1
    my $tcp_host = ($dbhost eq 'localhost') ? '127.0.0.1' : $dbhost;

    # mb548-B1: bound every network wait. Without these, a silently dropped
    # idle connection (NAT/conntrack/wait_timeout) can stall the FIRST db
    # access after quiet hours for tens of seconds — observed as "the first
    # command lags, the next ones are fine". Configurable, sane defaults.
    my $t_connect = _bounded_timeout($conf->get('mysql.CONNECT_TIMEOUT'), 5, 1, 60);
    my $t_read    = _bounded_timeout($conf->get('mysql.READ_TIMEOUT'),   30, 5, 300);
    my $t_write   = _bounded_timeout($conf->get('mysql.WRITE_TIMEOUT'),  30, 5, 300);

    my $dsn = "DBI:MariaDB:database=$dbname;host=$tcp_host;port=$dbport"
        . ";mariadb_connect_timeout=$t_connect"
        . ";mariadb_read_timeout=$t_read"
        . ";mariadb_write_timeout=$t_write";

    # MB1653: DBD::MariaDB can segfault inside execute when an implicit
    # reconnect fails. Only ensure_connected may replace a lost session.
    # A forked child can exit without ever calling ensure_connected.
    # Let DBI skip implicit disconnects on handles from another PID.
    my %attrs = (
        RaiseError           => 0,
        PrintError           => 0,
        AutoCommit           => 1,
        AutoInactiveDestroy    => 1,
        mariadb_auto_reconnect => 0,
        mariadb_init_command => _session_init_sql($mode),
    );

    my $dbh = DBI->connect($dsn, $dbuser, $dbpass, \%attrs);
    if (!$dbh) {
        my ($error, $detail) = ($DBI::err, $DBI::errstr);
        my $status = _startup_connect_exit($error);
        $logger->log(0, "DBI connect failed: " . ($detail // 'unknown error'));
        if ($status == 69) {
            $logger->log(0, "Database unavailable at startup (DBI $error), deferring retry to systemd");
        } else {
            $logger->log(0, _startup_connect_hint($error));
        }
        $logger->log(0, "Aborting startup.");
        exit $status;
    }

    # Appliquer le charset/collation de session selon le mode choisi
    # Only an explicitly initialized connection may become canonical.
    my $session_error;
    unless (_initialize_session($dbh, $logger, $mode, \$session_error)) {
        eval { $dbh->disconnect };
        if (_startup_connect_exit($session_error) == 69) {
            $logger->log(0, "Database unavailable during session initialization (DBI $session_error), deferring retry to systemd");
            exit 69;
        }
        die "DB session initialization failed\n";
    }

    my $lost = _check_startup_collation($dbh, $logger);
    if (defined $lost) {
        eval { $dbh->disconnect };
        my $status = _startup_connect_exit($lost);
        $logger->log(0, "Database connection lost during collation check (DBI $lost)"
            . ($status == 69 ? ", deferring retry to systemd" : ", aborting startup"));
        exit $status;
    }

    $self->{dbh} = $dbh;
    $self->{dbh_pid} = $$;
    $logger->log(3, " DBI connection successful");

    return $self;
}

# SHOW is diagnostic only. A transport failure, however, invalidates the
# handle before it can become the primary connection.
sub _check_startup_collation {
    my ($dbh, $logger) = @_;
    my ($sth, $value, $code);
    my $ok = eval {
        $sth = $dbh->prepare("SHOW VARIABLES LIKE 'collation_connection'") or die "prepare failed\n";
        $sth->execute or die "execute failed\n";
        (undef, $value) = $sth->fetchrow_array;
        $code = $sth->err;
        !$code && defined $value;
    };
    $code //= eval { ($sth || $dbh)->err } unless $ok;
    eval { $sth->finish } if $sth;
    return $code if _startup_transport_error($code);
    if ($ok) {
        $logger->log(3, "  DB collation in use: $value");
    } else {
        $logger->log(1, "Warn: couldn't read collation_connection");
    }
    return undef;
}

# Pass mariadb_init_command as an attribute, never in the DSN: its UTC
# colon is a legacy DSN separator. Each connection gets one static SET
# statement using only the supported modes.
sub _session_init_sql {
    my ($mode) = @_;
    my @set = (q{time_zone = '+00:00'});
    unless ($mode eq 'off') {
        my $charset = $mode eq 'latin1' ? 'latin1' : 'utf8mb4';
        my $collation = $charset eq 'latin1' ? 'latin1_swedish_ci' : 'utf8mb4_unicode_ci';
        push @set, "character_set_client = '$charset'", "character_set_results = '$charset'",
            "collation_connection = '$collation'";
    }
    return 'SET SESSION ' . join(', ', @set);
}

# Check each session statement before publishing a new handle.
sub _session_statement {
    my ($dbh, $logger, $sql, $phase, $error) = @_;
    my ($sth, $code);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "session prepare failed\n";
        $sth->execute or die "session execute failed\n";
        $code = $sth->err;
        die "session statement failed\n" if $code;
        1;
    };
    # Read the failing handle before finish or disconnect replaces its error.
    if (!$ok && $error) {
        $$error = $code // eval { ($sth || $dbh)->err };
    }
    eval { $sth->finish } if $sth;
    eval { $logger->log(1, "DB session $phase initialization failed") }
        if !$ok && $logger;
    return $ok ? 1 : 0;
}

sub _apply_session_charset {
    my ($dbh, $logger, $mode, $error) = @_;
    return 1 if $mode eq 'off';
    my $charset = $mode eq 'latin1' ? 'latin1' : 'utf8mb4';
    if ($mode ne 'latin1' && $mode ne 'utf8mb4') {
        eval { $logger->log(0, "Unknown CHARSET_MODE '$mode', falling back to utf8mb4 -- check [mysql] in mediabot.conf") }
            if $logger;
    }
    my $collation = $charset eq 'latin1' ? 'latin1_swedish_ci' : 'utf8mb4_unicode_ci';
    my @sql = (
        $charset eq 'latin1' ? 'SET NAMES latin1' : "SET NAMES $charset COLLATE $collation",
        "SET CHARACTER SET $charset",
        "SET COLLATION_CONNECTION = $collation",
    );
    for my $sql (@sql) {
        return 0 unless _session_statement($dbh, $logger, $sql, 'charset', $error);
    }
    return 1;
}

# CHANNEL_LOG.ts is a TIMESTAMP. Require UTC for every application connection;
# channel-specific civil-time conversion happens explicitly at the query layer.
sub _apply_session_timezone {
    my ($dbh, $logger, $error) = @_;
    return _session_statement($dbh, $logger, q{SET time_zone = '+00:00'}, 'timezone', $error);
}

sub _initialize_session {
    my ($dbh, $logger, $mode, $error) = @_;
    return 0 unless _apply_session_charset($dbh, $logger, $mode, $error);
    return _apply_session_timezone($dbh, $logger, $error);
}

# Reconnexion (même signature que l'implémentation précédente si tu l'appelais)
sub _connect {
    my ($self) = @_;
    my $conf   = $self->{conf};
    my $logger = $self->{logger};

    my $dbname = $conf->get('mysql.MAIN_PROG_DDBNAME') || '';
    my $dbhost = $conf->get('mysql.MAIN_PROG_DBHOST')  || 'localhost';
    my $dbuser = $conf->get('mysql.MAIN_PROG_DBUSER')  || '';
    my $dbpass = $conf->get('mysql.MAIN_PROG_DBPASS')  || '';
    my $dbport = $conf->get('mysql.MAIN_PROG_DBPORT')  || 3306;
    my $mode   = $self->{charset_mode} // 'utf8mb4';

    # DBD::MariaDB refuses port when host=localhost (uses Unix socket instead)
    # Force TCP by converting localhost to 127.0.0.1
    my $tcp_host = ($dbhost eq 'localhost') ? '127.0.0.1' : $dbhost;

    # mb548-B1: bound every network wait. Without these, a silently dropped
    # idle connection (NAT/conntrack/wait_timeout) can stall the FIRST db
    # access after quiet hours for tens of seconds — observed as "the first
    # command lags, the next ones are fine". Configurable, sane defaults.
    my $t_connect = _bounded_timeout($conf->get('mysql.CONNECT_TIMEOUT'), 5, 1, 60);
    my $t_read    = _bounded_timeout($conf->get('mysql.READ_TIMEOUT'),   30, 5, 300);
    my $t_write   = _bounded_timeout($conf->get('mysql.WRITE_TIMEOUT'),  30, 5, 300);

    my $dsn = "DBI:MariaDB:database=$dbname;host=$tcp_host;port=$dbport"
        . ";mariadb_connect_timeout=$t_connect"
        . ";mariadb_read_timeout=$t_read"
        . ";mariadb_write_timeout=$t_write";
    my %attrs = (
        RaiseError           => 0,
        PrintError           => 0,
        AutoCommit           => 1,
        AutoInactiveDestroy    => 1,
        mariadb_auto_reconnect => 0,
        mariadb_init_command => _session_init_sql($mode),
    );

    $logger->log(1, "Connecting to DB: $dbname at $dbhost:$dbport (charset_mode=$mode)");
    my $dbh = DBI->connect($dsn, $dbuser, $dbpass, \%attrs);
    unless ($dbh) {
        # mb549-B1: a failed reconnect must not leave the old dead handle
        # looking usable to ensure_connected or legacy callers.
        $self->{dbh} = undef;
        $logger->log(0, "DBI connect failed: $DBI::errstr");
        return;
    }

    unless (_initialize_session($dbh, $logger, $mode)) {
        eval { $dbh->disconnect };
        $self->{dbh} = undef;
        return;
    }
    $self->{dbh} = $dbh;
    $self->{dbh_pid} = $$;
    return $dbh;
}

# mb559-B1: create a DB handle dedicated to a forked worker. This method
# never mutates the parent wrapper's canonical handle and never exits. The
# caller must ensure that any inherited parent DBI handle is marked
# InactiveDestroy in the child before using this new connection.
sub connect_isolated_handle {
    my ($self) = @_;
    my $conf = $self->{conf};
    return (undef, 'missing database configuration')
        unless $conf && eval { $conf->can('get') };

    my $dbname = $conf->get('mysql.MAIN_PROG_DDBNAME') || '';
    my $dbhost = $conf->get('mysql.MAIN_PROG_DBHOST')  || 'localhost';
    my $dbuser = $conf->get('mysql.MAIN_PROG_DBUSER')  || '';
    my $dbpass = $conf->get('mysql.MAIN_PROG_DBPASS')  || '';
    my $dbport = $conf->get('mysql.MAIN_PROG_DBPORT')  || 3306;
    my $mode   = $self->{charset_mode} // 'utf8mb4';
    return (undef, 'missing database name or user') unless $dbname && $dbuser;

    my $tcp_host = ($dbhost eq 'localhost') ? '127.0.0.1' : $dbhost;
    my $t_connect = _bounded_timeout($conf->get('mysql.CONNECT_TIMEOUT'), 5, 1, 60);
    my $t_read    = _bounded_timeout($conf->get('mysql.READ_TIMEOUT'),   30, 5, 300);
    my $t_write   = _bounded_timeout($conf->get('mysql.WRITE_TIMEOUT'),  30, 5, 300);

    my $dsn = "DBI:MariaDB:database=$dbname;host=$tcp_host;port=$dbport"
        . ";mariadb_connect_timeout=$t_connect"
        . ";mariadb_read_timeout=$t_read"
        . ";mariadb_write_timeout=$t_write";
    my %attrs = (
        RaiseError             => 0,
        PrintError             => 0,
        AutoCommit             => 1,
        AutoInactiveDestroy    => 1,
        mariadb_auto_reconnect => 0,
        mariadb_init_command => _session_init_sql($mode),
    );

    my $dbh = DBI->connect($dsn, $dbuser, $dbpass, \%attrs);
    return (undef, ($DBI::errstr || 'isolated DB connect failed')) unless $dbh;

    unless (_initialize_session($dbh, $self->{logger}, $mode)) {
        eval { $dbh->disconnect };
        return (undef, 'isolated DB session initialization failed');
    }

    return ($dbh, undef);
}

sub dbh {
    my ($self) = @_;
    return undef if ($self->{dbh_pid} // $$) != $$;
    return undef if $self->_probe_owner_replaced;
    return $self->{dbh};
}

# Legacy consumers keep a DBI handle across events. Publish only initialized
# replacements, even when a command reconnects before the next timer tick.
sub bind_legacy_bot {
    my ($self, $bot) = @_;
    # A completion from an earlier binding must not act on the next bot.
    # Preserve the pending probe when refreshing the same binding.
    delete $self->{pending_probe}
        if (refaddr($self->{legacy_bot}) // 0) != (refaddr($bot) // 0);
    $self->{legacy_bot} = $bot;
    weaken($self->{legacy_bot});
    $self->_refresh_legacy_handles;
}

sub _refresh_legacy_handles {
    my ($self) = @_;
    my $bot = $self->{legacy_bot} or return;
    my $dbh = $self->dbh or return;
    $bot->{dbh} = $dbh;
    $bot->{auth}{dbh} = $dbh if $bot->{auth};
}

# mb550-B1: optional Prometheus projection, injected after construction.
# Strictly best-effort: without it, health behavior is unchanged.
sub set_metrics {
    my ($self, $metrics) = @_;
    return 0 if $self->_probe_owner_replaced;
    $self->{metrics} = $metrics;
    $self->_publish_health($self->{dbh} ? 1 : 0);
    return 1;
}

sub _health_metric {
    my ($self, $method, @args) = @_;
    my $metrics = $self->{metrics};
    return 0 unless $metrics && eval { $metrics->can($method) };
    eval { $metrics->$method(@args); 1 } or return 0;
    return 1;
}

sub _publish_health {
    my ($self, $up) = @_;
    $self->_health_metric('set', $_, $up) for qw(mediabot_db_up mediabot_db_connected);
}

sub _monotonic { Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) }

# A timer or command may retain a DB owner after the bot replaces it.
# Only enforce ownership in the IRC process that enabled async probes.
sub _probe_owner_replaced {
    my ($self) = @_;
    return 0 unless ($self->{probe_pid} // 0) == $$;
    my $bot = $self->{legacy_bot};
    return !$bot || !$bot->{db} || $bot->{db} != $self;
}

# Passive handle reads must not cancel probes or start new work.
sub _retired_probe_owner {
    my ($self) = @_;
    return 0 unless $self->_probe_owner_replaced;
    delete $self->{pending_probe};
    return 1;
}

# Periodic probes have their own adaptive delay. A foreground caller
# always validates an existing handle, even while probes are paused.
sub keepalive_tick {
    my ($self) = @_;
    if (defined $self->{probe_after} && _monotonic() < $self->{probe_after}) {
        return if $self->_retired_probe_owner;
        $self->_health_metric('inc', 'mediabot_db_keepalive_skips_total');
        return;
    }
    return $self->ensure_connected;
}

sub _record_check {
    my ($self, $up, $elapsed) = @_;
    if (!$up || $elapsed > 0.25) {
        my $delay = 2 * ($self->{probe_delay} // 5);
        $self->{probe_delay} = $delay > 30 ? 30 : $delay;
        $self->{probe_after} = _monotonic() + $self->{probe_delay};
    } else {
        delete @{$self}{qw(probe_delay probe_after)};
    }
    $self->_publish_health($up);
}

# mb548-B1: bounded numeric timeout with default (0 or garbage -> default).
sub _bounded_timeout {
    my ($raw, $default, $min, $max) = @_;
    return $default unless defined $raw && !ref($raw) && "$raw" =~ /\A[0-9]+\z/;
    my $v = int($raw);
    return $default if $v == 0;
    $v = $min if $v < $min;
    $v = $max if $v > $max;
    return $v;
}

# Only the live IRC process opts in. A forked worker must never dispatch
# more work through an inherited event loop.
sub enable_reconnect_probe {
    my ($self, $loop) = @_;
    # Repeated setup must not orphan the active worker. A fork or a new
    # loop still needs its own token, even if the other identity matches.
    return if ($self->{probe_pid} // 0) == $$ && ref($loop)
        && (refaddr($self->{probe_loop}) // 0) == refaddr($loop);
    $self->{probe_loop} = $loop;
    weaken($self->{probe_loop});
    $self->{probe_pid} = $$;
    delete $self->{pending_probe};
}

# Match the IRC disconnect handler: a requested reconnect is not a final QUIT.
sub _probe_stopping {
    my ($self) = @_;
    my $bot = $self->{legacy_bot};
    return $bot && $bot->{Quit} && !$bot->{irc_reconnect_requested};
}

sub _start_reconnect_probe {
    my ($self, $ping_s) = @_;
    my $token = $self->{pending_probe} = {};
    $self->_publish_health(0);
    if ($self->_probe_stopping) {
        delete $self->{pending_probe};
        return undef;
    }
    my $started = _monotonic();
    my $deadline;
    my $done = sub {
        my ($result) = @_;
        return unless ($self->{pending_probe} // 0) == $token;
        delete $self->{pending_probe};
        my $bot = $self->{legacy_bot};
        return if $self->{dbh} || !$self->{probe_loop} || $self->{probe_pid} != $$;
        return if !$bot || !$bot->{db} || $bot->{db} != $self;
        return if $self->_probe_stopping;
        # A stalled loop can dispatch completion before the timeout timer.
        my $now = _monotonic();
        if ($result && $result->{ok} && ($result->{value} // '') eq 'ready'
            && defined($deadline) && $now < $deadline) {
            # DBI handles belong to their process. Open a new parent session
            # only after the isolated connection and session setup succeeded.
            $self->_reconnect_primary($ping_s, undef, $started);
            return;
        }
        $self->{reconnect_after} = $now + 5;
        $self->_record_check(0, $now - $started);
        if ($self->{logger}) {
            # Preserve the operational signal without forwarding driver details.
            if ($result && $result->{ok} && ($result->{value} // '') eq 'unavailable') {
                $self->{logger}->log(0, 'DBI connect failed: isolated session unavailable, reconnect deferred');
            } else {
                $self->{logger}->log(1, 'DB probe unavailable, reconnect deferred');
            }
        }
    };
    my $worker = eval {
        require Mediabot::AsyncWorker;
        my $timeout = _bounded_timeout($self->{conf}->get('mysql.CONNECT_TIMEOUT'), 5, 1, 60) + 1;
        $deadline = $started + $timeout;
        Mediabot::AsyncWorker->start(
            loop => $self->{probe_loop}, label => 'db_reconnect_probe', timeout => $timeout,
            child => sub {
                my ($dbh) = eval { $self->connect_isolated_handle };
                return 'unavailable' unless $dbh;
                eval { $dbh->disconnect };
                return 'ready';
            },
            on_done => $done,
        );
    };
    # Admission can fail inline, throw, or return nothing during shutdown.
    $done->(undef) unless $worker;
    return undef;
}

sub _drop_session {
    my ($self, $dbh, $bot) = @_;
    # Drop only aliases of the failed session before dispatching a probe.
    # A different handle may already be installed in either consumer.
    if ($bot && ref($dbh) && $bot->{db} && $bot->{db} == $self) {
        my $failed = refaddr($dbh);
        for my $consumer ($bot, $bot->{auth}) {
            next unless $consumer && ref($consumer->{dbh});
            $consumer->{dbh} = undef if refaddr($consumer->{dbh}) == $failed;
        }
    }
    $self->{dbh} = undef;
    delete $self->{dbh_pid};
}

# ensure_connected() — verify DB handle is alive, reconnect if needed
# Call this before any critical DB operation in long-running event loops
# mb548-B1: every path is TIMED — a slow ping (dying socket) and a reconnect
# both log their duration, so a laggy first command after idle hours shows
# its cause in the log instead of staying a mystery.
sub ensure_connected {
    my ($self) = @_;
    return undef if $self->_retired_probe_owner;
    my $dbh = $self->{dbh};
    # A failed reconnect leaves no handle. Do not repeat that wait in
    # later hooks of this message. Always validate a restored handle.
    my $bot = $self->{legacy_bot};
    # Never ping or disconnect a socket opened before fork. Detach the
    # child copy before any early return, including a retry cooldown.
    if ($dbh && ($self->{dbh_pid} // $$) != $$) {
        $dbh->{InactiveDestroy} = 1;
        $self->_drop_session($dbh, $bot);
        $dbh = undef;
    }
    my $scope = $bot && $bot->{_privmsg_db};
    return undef if !$dbh && $scope && ($scope->{failed_owner} // 0) == $self;

    if ($self->{pending_probe}) {
        # A fork copies the token, but only the IRC parent receives its result.
        return undef if !$dbh && ($self->{probe_pid} // 0) == $$;
        delete $self->{pending_probe};
    }
    my $t0 = _monotonic();
    # MB2250: consecutive events must not each pay a full connection
    # timeout. Skips neither extend the deadline nor count as attempts.
    return undef if !$dbh && defined($self->{reconnect_after})
        && $t0 < $self->{reconnect_after};
    delete $self->{reconnect_after};

    my $alive = $dbh && eval { $dbh->ping };
    my $ping_s = _monotonic() - $t0;

    if ($alive) {
        if ($ping_s > 0.25) {
            $self->{logger}->log(3, sprintf('DB ping slow: %.2fs (connection degrading?)', $ping_s))
                if $self->{logger};
            $self->_health_metric('inc', 'mediabot_db_slow_pings_total');
        }
        $self->_record_check(1, $ping_s);
        return $dbh;
    }

    $self->_drop_session($dbh, $bot) if $dbh;
    if (($self->{probe_pid} // 0) == $$) {
        # The weak loop can disappear during teardown. Stay asynchronous
        # until a replacement loop is installed in this process.
        return $self->_start_reconnect_probe($ping_s) if $self->{probe_loop};
        $self->_publish_health(0);
        return undef;
    }
    return $self->_reconnect_primary($ping_s, $scope);
}

sub _reconnect_primary {
    my ($self, $ping_s, $scope, $probe_started) = @_;
    $self->{logger}->log(1, 'DB connection lost, reconnecting...') if $self->{logger};
    my $t1 = _monotonic();
    my $new_dbh;
    my $connect_eval_ok = eval {
        $new_dbh = $self->_connect;
        1;
    };
    my $reconnect_ok = $connect_eval_ok && $new_dbh ? 1 : 0;
    $self->{dbh} = undef unless $reconnect_ok;
    $scope->{failed_owner} = $self if $scope && !$reconnect_ok;
    $self->_refresh_legacy_handles if $reconnect_ok;

    my $finished = _monotonic();
    my $reconnect_s = $finished - $t1;
    # Count the isolated probe toward the failed attempt's retry budget.
    # Keep parent-only timings for the event loop health signal and logs.
    my $attempt_s = $finished - ($probe_started // $t1);
    $self->{reconnect_after} = $finished + 5 if !$reconnect_ok && $attempt_s >= 1;
    # mb550-B1: reconnects and availability become Prometheus series.
    $self->_health_metric('inc', 'mediabot_db_reconnects_total',
        { result => ($reconnect_ok ? 'ok' : 'failed') });
    $self->_record_check($reconnect_ok ? 1 : 0, $ping_s + $reconnect_s);
    if ($self->{logger}) {
        my $state = $reconnect_ok ? 'ok' : 'FAILED';
        $self->{logger}->log(1, sprintf('DB reconnect %s in %.2fs (ping wait was %.2fs)',
            $state, $reconnect_s, $ping_s));
    }
    return $reconnect_ok ? $new_dbh : undef;
}

1;
