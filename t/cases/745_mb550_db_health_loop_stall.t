# t/cases/745_mb550_db_health_loop_stall.t
# =============================================================================
# mb550 — la boucle observabilité de l'incident Undernet se referme : la
# santé DB et les gels de l'event loop deviennent des séries Prometheus (et
# le dashboard overview gagne sa rangée Infrastructure).
#
# Contrats :
#   [1] Metrics déclare db_up (gauge), db_reconnects_total, db_slow_pings_total,
#       loop_stalls_total ;
#   [2] DB : set_metrics best-effort (sans lui, comportement inchangé) ; ping
#       vivant -> db_up=1 ; ping lent -> slow_pings++ ; reconnexion ratée ->
#       reconnects{failed}++ et db_up=0 (cohérent avec le fix stale-handle
#       mb549) ; injection câblée dans mediabot.pl après la création de
#       Metrics ;
#   [3] détecteur de stall : premier appel = armement silencieux ; tick à
#       l'heure = 0 ; retard au-delà du seuil (2 s) -> valeur du drift
#       retournée, log niveau 1 explicite, compteur incrémenté,
#       last_loop_stall (copie) renseigné ; câblé EN TÊTE du tick sous eval ;
#   [4] dashboard : les nouvelles séries sont affichées ET (via le contrat
#       740 existant) déclarées — assertion locale de présence en plus.
# =============================================================================

use strict;
use warnings;
BEGIN { use FindBin qw($Bin); unshift @INC, "$Bin/../lib", "$Bin/../.."; }
use File::Spec;

sub _slurp_745 { my ($p)=@_; open my $fh,'<:encoding(UTF-8)',$p or die "$p: $!"; local $/; <$fh> }

{
    package L745;
    sub new { bless { lines => [] }, shift }
    sub log { my ($self, $level, $msg) = @_; push @{ $self->{lines} }, [ $level, $msg ]; 1 }
    sub at_level { my ($self, $level) = @_; grep { $_->[0] == $level } @{ $_[0]->{lines} } }
}

{
    package M745;
    sub new { bless { sets => {}, counts => {} }, shift }
    sub can { 1 }
    sub set { my ($self, $n, $v) = @_; $self->{sets}{$n} = $v; 1 }
    sub inc {
        my ($self, $n, $labels) = @_;
        my $k = ref($labels) eq 'HASH' && %$labels
            ? join(',', map { "$_=$labels->{$_}" } sort keys %$labels) : '';
        $self->{counts}{$n}{$k} += 1; 1;
    }
}

{
    package DBH745;
    sub new { my ($class, %h) = @_; bless { %h }, $class }
    sub ping {
        my ($self) = @_;
        select(undef, undef, undef, $self->{ping_delay}) if $self->{ping_delay};
        return $self->{alive} ? 1 : 0;
    }
}

return sub {
    my ($assert) = @_;

    # ------------------------------------------------------------------
    # [1] Déclarations
    # ------------------------------------------------------------------
    {
        my $src = _slurp_745(File::Spec->catfile('Mediabot', 'Metrics.pm'));
        $assert->like($src, qr/'mediabot_db_up',\s+'gauge'/, 'declare: db_up gauge');
        $assert->like($src, qr/'mediabot_db_reconnects_total',\s+'counter'/, 'declare: reconnects');
        $assert->like($src, qr/'mediabot_db_slow_pings_total',\s+'counter'/, 'declare: slow pings');
        $assert->like($src, qr/'mediabot_loop_stalls_total',\s+'counter'/, 'declare: loop stalls');
    }

    # ------------------------------------------------------------------
    # [2] Émissions DB
    # ------------------------------------------------------------------
    my $db_ok = eval { require Mediabot::DB; 1 };
    if (!$db_ok) {
        $assert->ok(1, 'SKIP DB: module non chargeable');
    }
    else {
        # Sans metrics: rien ne casse.
        my $plain = bless { dbh => DBH745->new(alive => 1), logger => L745->new }, 'Mediabot::DB';
        $assert->ok($plain->ensure_connected && 1, 'sans metrics: comportement inchange');

        # set_metrics pose db_up selon l'etat courant.
        my $m = M745->new;
        my $db = bless { dbh => DBH745->new(alive => 1), logger => L745->new }, 'Mediabot::DB';
        $db->set_metrics($m);
        $assert->ok($m->{sets}{mediabot_db_up} == 1, 'set_metrics: db_up initialise');

        # Ping vivant rapide: up=1, aucun compteur.
        $db->ensure_connected;
        $assert->ok($m->{sets}{mediabot_db_up} == 1
            && !exists $m->{counts}{mediabot_db_slow_pings_total},
            'vivant: up=1, pas de slow ping');

        # Ping lent: compteur.
        my $m2 = M745->new;
        my $slow = bless { dbh => DBH745->new(alive => 1, ping_delay => 0.3),
                           logger => L745->new }, 'Mediabot::DB';
        $slow->set_metrics($m2);
        $slow->ensure_connected;
        $assert->ok($m2->{counts}{mediabot_db_slow_pings_total}{''} == 1,
            'lent: slow_pings incremente');

        # Reconnexion ratee (conf degeneree): reconnects{failed}, up=0.
        my $m3 = M745->new;
        my $dead = bless { dbh => DBH745->new(alive => 0), logger => L745->new,
                           conf => undef }, 'Mediabot::DB';
        $dead->set_metrics($m3);
        eval { $dead->ensure_connected };
        $assert->ok(($m3->{counts}{mediabot_db_reconnects_total}{'result=failed'} || 0) == 1,
            'mort: reconnect failed compte');
        $assert->ok($m3->{sets}{mediabot_db_up} == 0, 'mort: db_up=0 (pas de faux succes)');

        # Simulate completed network calls with a monotonic clock. Only the
        # timer may defer. Commands still validate the very same handle.
        {
            no warnings qw(redefine once);
            my ($now, $duration, $pings, $attempts) = (100, 0.25, 0, 0);
            local *Mediabot::DB::_monotonic = sub { $now };
            local *DBH745::ping = sub {
                ++$pings;
                $now += $duration;
                return $_[0]{alive};
            };
            my $next;
            local *Mediabot::DB::_connect = sub {
                ++$attempts;
                return $_[0]{dbh} = $next;
            };
            my $handle = DBH745->new(alive=>1);
            my $owner = bless {dbh=>$handle, logger=>L745->new}, 'Mediabot::DB';
            my $bot = {auth=>{}};
            $owner->bind_legacy_bot($bot);
            require Mediabot::Metrics;
            my $metrics = Mediabot::Metrics->new(enabled=>1);
            $owner->set_metrics($metrics);
            my $skips = sub { $metrics->get('mediabot_db_keepalive_skips_total') };
            my $healthy = sub {
                my ($expected) = @_;
                return !grep { ($metrics->get($_) // -1) != $expected }
                    qw(mediabot_db_connected mediabot_db_up);
            };
            $assert->ok($owner->keepalive_tick == $handle && !$skips->(), 'threshold is inclusive for normal checks');
            $duration = 0.5;
            for my $delay (10,20,30,30) {
                my $before = $pings;
                $assert->ok($owner->keepalive_tick == $handle && $pings == $before+1,
                    "due tick probes once before $delay second pause");
                $now += $delay - 0.125;
                $assert->ok(!defined($owner->keepalive_tick) && $pings == $before+1 && $healthy->(1),
                    "no early ping or synthetic status before $delay seconds");
                $now += 0.125;
            }
            $assert->ok($skips->() == 4 && $metrics->get('mediabot_db_slow_pings_total') == 4,
                'deferrals and observed slow pings counted separately');
            $duration = 0;
            $assert->ok($owner->ensure_connected == $handle && $owner->keepalive_tick == $handle
                && $pings == 7, 'fast foreground check resets backoff');
            $handle->{alive} = 0;
            $assert->ok(!defined($owner->keepalive_tick) && !$owner->dbh && $healthy->(0),
                'failed reconnect clears both health gauges');
            $now += 5;
            $assert->ok(!defined($owner->keepalive_tick) && $attempts == 1 && $skips->() == 5 && $healthy->(0),
                'offline tick skips reconnect without claiming recovery');
            $next = DBH745->new(alive=>1);
            $assert->ok($owner->ensure_connected == $next && $attempts == 2 && $healthy->(1)
                && $bot->{dbh} == $next && $bot->{auth}{dbh} == $next,
                'foreground recovery bypasses pause and republishes initialized handles');
            $duration = 0.5;
            $owner->ensure_connected;
            $now += 5;
            $duration = 0;
            $assert->ok(!defined($owner->keepalive_tick) && $owner->ensure_connected == $next
                && $pings == 10, 'on-demand checks also report slow calls and never use the timer shortcut');
            $assert->like($metrics->render_prometheus,qr/^mediabot_db_keepalive_skips_total 6$/m,
                'Prometheus counts skipped timer probes');
        }
        {
            no warnings qw(once redefine);
            my $owner = bless {dbh=>DBH745->new(alive=>0)}, 'Mediabot::DB';
            my $bot = {db=>$owner, auth=>{}};
            $owner->bind_legacy_bot($bot);
            my $metrics = M745->new;
            $owner->set_metrics($metrics);
            my ($attempts, $next) = (0, undef);
            local *Mediabot::DB::_connect = sub {
                ++$attempts;
                die "connection refused\n" if $attempts == 1;
                return $_[0]{dbh} = $next;
            };
            {
                local $bot->{_privmsg_db} = {};
                my @results = map { scalar $owner->ensure_connected } 1..3;
                $assert->ok($attempts == 1 && !grep({ defined } @results),
                    'one failed reconnect per PRIVMSG, no stale handle');
                $assert->ok(!defined($bot->{dbh}) && !defined($bot->{auth}{dbh}),
                    'MB2278: synchronous failure retires both dead aliases');
                {
                    local $bot->{_privmsg_db} = {};
                    $owner->ensure_connected;
                }
                $owner->ensure_connected;
                $assert->ok($attempts == 2 && !$owner->dbh,
                    'nested message retries independently and restores outer failure');
            }
            $assert->ok($metrics->{counts}{mediabot_db_reconnects_total}{'result=failed'} == 2
                && !$metrics->{sets}{mediabot_db_up}, 'only actual attempts affect health');
            $next = DBH745->new(alive=>1);
            local $bot->{_privmsg_db} = {};
            $assert->ok($owner->ensure_connected == $next && $attempts == 3
                && $bot->{dbh} == $next && $bot->{auth}{dbh} == $next,
                'next message recovers immediately and refreshes legacy handles');
        }
        # MB2250: a timer and distinct messages share a slow failure deadline.
        {
            no warnings qw(once redefine);
            my ($now, $wait, $attempts, $next) = (100, 5, 0, undef);
            local *Mediabot::DB::_monotonic = sub { $now };
            local *Mediabot::DB::_connect = sub {
                ++$attempts;
                $now += $wait;
                die "timeout\n" if $wait == 1;
                return $_[0]{dbh} = $next;
            };
            my $owner = bless {}, 'Mediabot::DB';
            my $bot = {auth=>{}};
            $owner->bind_legacy_bot($bot);
            my $metrics = M745->new;
            $owner->set_metrics($metrics);
            $owner->keepalive_tick;
            for (1..2) {
                local $bot->{_privmsg_db} = {};
                $assert->ok(!defined($owner->ensure_connected), "message $_ sees unavailable DB");
            }
            $assert->ok($attempts == 1 && $now == 105, 'one five-second wait across three events');
            $now = 109.875;
            $assert->ok(!defined($owner->ensure_connected) && $attempts == 1
                && $metrics->{counts}{mediabot_db_reconnects_total}{'result=failed'} == 1
                && !$metrics->{sets}{mediabot_db_up}, 'skips preserve counters and down state');
            my $other = bless {}, 'Mediabot::DB';
            $wait = 0;
            $next = DBH745->new(alive=>1);
            $assert->ok($other->ensure_connected == $next, 'another owner can reconnect');
            $now = 110;
            $assert->ok($owner->ensure_connected == $next && $attempts == 3
                && $bot->{auth}{dbh} == $next && $metrics->{sets}{mediabot_db_up},
                'foreground retry at deadline restores handles before next periodic probe');
            $next->{alive} = 0;
            $next = undef;
            $wait = 1;
            $owner->ensure_connected;
            $assert->ok(!defined($owner->ensure_connected) && $attempts == 4,
                'one-second exception also starts a pause');
            $owner->{dbh} = DBH745->new(alive=>1);
            $assert->ok($owner->ensure_connected && $attempts == 4, 'restored handle is checked immediately');
            $owner->{dbh}{alive} = 0;
            $wait = 0.875;
            $owner->ensure_connected;
            $owner->ensure_connected;
            $assert->ok($attempts == 6, 'fast failures remain immediately retryable');
        }
        # MB2251: drive worker admission, isolated session and parent independently.
        {
            require Mediabot::AsyncWorker;
            no warnings qw(once redefine);
            my ($now, $opens, $closed, $mode) = (100, 0, 0, 'queue');
            my @jobs;
            local *Mediabot::DB::_monotonic = sub { $now };
            local *Conf2251::get = sub { 5 };
            local *Session2251::disconnect = sub { ++$closed };
            local *Mediabot::DB::connect_isolated_handle = sub {
                die "private driver detail" if $mode eq 'offline';
                return bless {}, 'Session2251';
            };
            local *Mediabot::DB::_connect = sub {
                ++$opens;
                return if $mode eq 'lost';
                return $_[0]{dbh} = DBH745->new(alive=>1);
            };
            local *Mediabot::AsyncWorker::start = sub {
                my ($class, %args) = @_;
                die "setup" if $mode eq 'throw';
                return if $mode eq 'shutdown';
                if ($mode eq 'busy') {
                    $args{on_done}->({ok=>0,error=>'worker_busy'});
                    return;
                }
                push @jobs, \%args;
                return 1;
            };
            my $loop = bless {}, 'Loop2251';
            my $owner = bless {logger=>L745->new, conf=>bless({},'Conf2251'), dbh=>DBH745->new(alive=>0)}, 'Mediabot::DB';
            my $bot = {db=>$owner,auth=>{}};
            $owner->bind_legacy_bot($bot);
            $owner->enable_reconnect_probe($loop);
            my $metrics = M745->new;
            $owner->set_metrics($metrics);
            $owner->keepalive_tick;
            my @answers = map { scalar $owner->ensure_connected } 1..3;
            $assert->ok(@jobs == 1 && !$opens && !$owner->dbh && !$metrics->{sets}{mediabot_db_up}
                && !grep({defined} @answers), 'one pending probe, no blocking fallback or stale result');
            $assert->ok(!defined($bot->{dbh}) && !defined($bot->{auth}{dbh}),
                'MB2278: no dead aliases while the isolated probe is pending');
            my $first = shift @jobs;
            $mode = 'offline';
            my $value = $first->{child}->();
            $first->{on_done}->({ok=>1,value=>$value});
            $assert->ok($value eq 'unavailable' && !$owner->ensure_connected && !@jobs && !$opens,
                'failed child reports only availability and starts a pause');
            my @failure = $owner->{logger}->at_level(0);
            $assert->ok(@failure == 1 && $failure[0][1] =~ /^DBI connect failed/
                && $failure[0][1] !~ /private driver detail/, 'session outage keeps a sanitized DBI diagnostic');
            $now += 5;
            $mode = 'queue';
            $owner->ensure_connected;
            my $second = shift @jobs;
            $first->{on_done}->({ok=>1,value=>'ready'});
            $assert->ok(!$opens && $owner->{pending_probe}, 'old result cannot consume the new attempt');
            my $ready = {ok=>1,value=>$second->{child}->()};
            $second->{on_done}->($ready) for 1..2;
            $assert->ok($closed == 1 && $opens == 1 && $owner->dbh && $bot->{dbh} == $owner->dbh
                && $bot->{auth}{dbh} == $owner->dbh && $metrics->{sets}{mediabot_db_up},
                'child closes its handle and parent publishes its own exactly once');
            $owner->{dbh}{alive} = 0;
            my $independent = $bot->{auth}{dbh} = DBH745->new(alive=>1);
            for my $failure (qw(busy throw shutdown)) {
                $mode = $failure;
                $owner->ensure_connected;
                $assert->ok(!$owner->{pending_probe} && !$owner->dbh && $opens == 1
                    && $owner->{reconnect_after} == $now + 5, "$mode defers without synchronous retry");
                $now += 5;
            }
            $assert->ok(!defined($bot->{dbh}) && $bot->{auth}{dbh} == $independent,
                'MB2278: a different auth handle survives failed probe admission');
            $mode = 'queue';
            $owner->ensure_connected;
            (shift @jobs)->{on_done}->({ok=>0,error=>'worker_timeout'});
            $assert->ok(!$owner->{pending_probe} && !$owner->ensure_connected && !@jobs && $opens == 1,
                'timeout releases ownership and defers demand retries');
            $now += 5;
            $assert->ok(scalar($owner->{logger}->at_level(0)) == 1,
                'worker refusal and timeout do not claim a DBI failure');
            $mode = 'lost';
            $owner->ensure_connected;
            (shift @jobs)->{on_done}->($ready);
            $assert->ok($opens == 2 && !$owner->dbh && !$metrics->{sets}{mediabot_db_up},
                'parent failure after probe leaves database down');
            $owner->ensure_connected;
            # MB2273: an immediate failure still permits the next probe,
            # but a slow probe followed by a fast parent failure must pause.
            my $slow = shift @jobs;
            $now += 2;
            $slow->{on_done}->($ready) for 1..2;
            $now += 4.875;
            $owner->ensure_connected for 1..3;
            $assert->ok(!@jobs && $opens == 3 && !$metrics->{sets}{mediabot_db_up},
                'MB2273: slow probe and failed parent share one five-second pause');
            $now += 0.125;
            $owner->ensure_connected;
            $assert->ok(@jobs == 1, 'MB2273: one probe admitted at the original deadline');
            # MB2274: after a loop stall, completion may beat the timeout callback.
            my $late = shift @jobs;
            $now += $late->{timeout};
            $mode = 'queue';
            $late->{on_done}->($ready) for 1..2;
            $assert->ok(!$owner->{pending_probe} && !$owner->dbh && $opens == 3
                && !$metrics->{sets}{mediabot_db_up} && $owner->{reconnect_after} == $now + 5,
                'expired readiness never opens the parent session');
            $now += 5;
            $owner->ensure_connected;
            $assert->ok(@jobs == 1, 'fresh probe admitted after expired readiness cooldown');
            # MB2275: an operator QUIT can precede final worker cleanup.
            my $stopping = shift @jobs;
            $bot->{Quit} = 1;
            $stopping->{on_done}->($ready) for 1..2;
            $assert->ok(!$owner->{pending_probe} && !$owner->dbh && $opens == 3
                && !$metrics->{sets}{mediabot_db_up}, 'QUIT discards pending readiness');
            $owner->ensure_connected;
            $assert->ok(!@jobs && !$owner->{pending_probe}, 'QUIT admits no new probe');
            $bot->{irc_reconnect_requested} = 1;
            $owner->ensure_connected;
            $assert->ok(@jobs == 1, 'explicit IRC reconnect still permits probing');
            my $stale = shift @jobs;
            $bot->{db} = bless {}, 'Mediabot::DB';
            $stale->{on_done}->($ready) if $stale;
            $assert->ok(!$owner->{pending_probe} && $opens == 3, 'replaced owner ignores late success');

            # MB2276: old timers and consumers can still hold the retired owner.
            my $live = $bot->{db};
            $live->{dbh} = DBH745->new(alive=>1);
            $live->bind_legacy_bot($bot);
            $live->enable_reconnect_probe($loop);
            $live->set_metrics($metrics);
            $now += 60;
            $owner->keepalive_tick;
            $owner->ensure_connected;
            $assert->ok(!@jobs && !$owner->{pending_probe} && $metrics->{sets}{mediabot_db_up}
                && $metrics->{sets}{mediabot_db_connected}, 'retired owner cannot probe or mark live DB down');
            $owner->{dbh} = DBH745->new(alive=>1);
            $assert->ok(!$owner->ensure_connected && $live->ensure_connected == $bot->{auth}{dbh},
                'only the active owner returns its handle');
            # MB2277: passive reads and late bindings must respect the same owner.
            $assert->ok(!defined($owner->dbh) && $live->dbh == $bot->{dbh},
                'passive lookup hides the retired connection');
            $owner->bind_legacy_bot($bot);
            $assert->ok($bot->{dbh} == $live->dbh && $bot->{auth}{dbh} == $live->dbh,
                'late binding preserves both live handles');
            $owner->{dbh} = undef;
            $owner->set_metrics($metrics);
            $assert->ok($metrics->{sets}{mediabot_db_up} && $metrics->{sets}{mediabot_db_connected},
                'late metrics binding cannot publish a false outage');

            # MB2279: a probe belongs to the bot that requested it.
            my $db = bless {conf=>bless({},'Conf2251')}, 'Mediabot::DB';
            my $old = {db=>$db,auth=>{}};
            my $new = {db=>$db,auth=>{}};
            $db->bind_legacy_bot($old);
            $db->enable_reconnect_probe($loop);
            $db->ensure_connected;
            my $prior = shift @jobs;
            $db->bind_legacy_bot($new);
            $db->ensure_connected;
            $assert->ok(@jobs == 1, 'replacement bot can start its own probe');
            $prior->{on_done}->($ready) for 1..2;
            $assert->ok($opens == 3 && !$new->{dbh} && $db->{pending_probe},
                'previous bot cannot publish a connection or consume the new probe');
            $db->bind_legacy_bot($new);
            # MB2280: repeating activation on this loop must keep the same worker.
            $db->enable_reconnect_probe($loop);
            $db->ensure_connected;
            $assert->ok(@jobs == 1, 'same loop activation preserves one pending probe');
            my $current = shift @jobs;
            $current->{on_done}->($ready) if $current;
            $assert->ok($current && $opens == 4 && $db->dbh && $new->{dbh} == $db->dbh
                && $new->{auth}{dbh} == $db->dbh && !$old->{dbh},
                'rebinding the same bot preserves its probe and refreshes only its handles');

            # MB2281: losing the weak loop must not switch IRC to blocking DBI.
            my $temporary = bless {}, 'Loop2251';
            $db->enable_reconnect_probe($temporary);
            my $health = M745->new;
            $db->set_metrics($health);
            undef $temporary;
            $new->{Quit} = 1;
            $assert->ok($db->ensure_connected && $opens == 4, 'live session still usable for final saves');
            $db->dbh->{alive} = 0;
            $db->ensure_connected;
            $assert->ok(!$db->dbh && !$new->{dbh} && !$new->{auth}{dbh} && $opens == 4 && !@jobs,
                'lost loop during QUIT cannot reopen the dead session');
            $assert->ok(!$health->{sets}{mediabot_db_up} && !$health->{sets}{mediabot_db_connected},
                'missing loop publishes the loss of the session');
            $new->{Quit} = 0;
            $db->keepalive_tick;
            $assert->ok($opens == 4 && !@jobs && !$db->{pending_probe},
                'missing IRC loop never falls back to a synchronous connect');
            $db->enable_reconnect_probe($loop);
            $db->ensure_connected;
            my $resumed = shift @jobs;
            $resumed->{on_done}->($ready) if $resumed;
            $assert->ok($resumed && !@jobs && $opens == 5 && $db->dbh && $health->{sets}{mediabot_db_up},
                'replacement loop restores asynchronous recovery');

            # MB2282: a child cannot receive the parent's pending completion.
            $db->dbh->{alive} = 0;
            $db->ensure_connected;
            my $parent_job = shift @jobs;
            my $pending = $db->{pending_probe};
            my $child = bless { %$db, probe_pid => $$ + 1 }, 'Mediabot::DB';
            my $child_bot = {auth=>{}};
            $child->{legacy_bot} = $child_bot;
            $assert->ok($child->ensure_connected && !$child->{pending_probe} && $opens == 6 && !@jobs,
                'child reconnects without waiting for or dispatching an IRC probe');
            $assert->ok($parent_job && $pending && !$db->ensure_connected && !@jobs
                && $db->{pending_probe} == $pending && !$new->{dbh},
                'parent continues waiting for its own probe');
            $parent_job->{on_done}->($ready) if $parent_job;
            $assert->ok($opens == 7 && $db->dbh && $child->dbh && $db->dbh != $child->dbh,
                'parent completion opens a separate session');

            # MB2283: do not ping an inherited session, even if it looks alive.
            my $inherited = DBH745->new(alive=>1);
            my $copy = bless {dbh=>$inherited, dbh_pid=>$$ + 1, reconnect_after=>$now + 5}, 'Mediabot::DB';
            my $consumer = {db=>$copy,auth=>{}};
            $copy->bind_legacy_bot($consumer);
            $assert->ok(!$copy->dbh && !$consumer->{dbh}, 'passive reads hide a foreign session');
            # MB2285: attaching metrics must respect passive handle visibility.
            my $child_metrics = M745->new;
            $copy->set_metrics($child_metrics);
            $assert->ok(($child_metrics->{sets}{mediabot_db_up} // -1) == 0
                && ($child_metrics->{sets}{mediabot_db_connected} // -1) == 0
                && !$inherited->{InactiveDestroy} && $opens == 7,
                'inherited session is down for both gauges without starting recovery');
            $consumer->{dbh} = $consumer->{auth}{dbh} = $inherited;
            my $pings = 0;
            local *DBH745::ping = sub { ++$pings; 1 };
            $assert->ok(!$copy->ensure_connected && !$pings && $inherited->{InactiveDestroy}
                && !$consumer->{dbh} && !$consumer->{auth}{dbh} && $opens == 7,
                'child detaches inherited aliases without pinging or bypassing cooldown');
            $now += 5;
            my $private = $copy->ensure_connected;
            $assert->ok($private && $private != $inherited && $opens == 8 && !$pings
                && $consumer->{dbh} == $private && $consumer->{auth}{dbh} == $private,
                'child opens its own session at the retry deadline');
            $assert->ok($child_metrics->{sets}{mediabot_db_up}
                && $child_metrics->{sets}{mediabot_db_connected},
                'both gauges recover with the child session');
        }
        # Injection cablee dans mediabot.pl.
        my $main_src = _slurp_745('mediabot.pl');
        $assert->like($main_src, qr/sub on_message_PRIVMSG \{[^}]*?local \$mediabot->\{_privmsg_db\} = \{\};/s,
            'PRIVMSG scopes reconnect failures to synchronous dispatch');
        $assert->like($main_src, qr/\$mediabot->\{db\}->set_metrics\(\$mediabot->\{metrics\}\)/,
            'mediabot.pl: injection metrics -> DB apres creation');
        my ($health) = $main_src =~ /name\s*=>\s*'health_check'(.*?)autostart/s;
        $assert->like($health // '', qr/my \$db_ok = eval \{ \$mediabot->\{db\}->dbh \} \? 1 : 0;/,
            'health_check reports the last owner state without probing twice');
        for my $task (qw(karma_log_purge reminder_purge daily_channel_report weekly_channel_report)) {
            my ($body) = $main_src =~ /name\s*=>\s*'\Q$task\E'(.*?)autostart/s;
            $assert->like($body // '', qr/Mediabot::Helpers::current_dbh\(\$mediabot\)/,
                "MB1654 $task checks the connection owner before scheduling SQL");
        }
    }

    # ------------------------------------------------------------------
    # [3] Détecteur de stall
    # ------------------------------------------------------------------
    {
        my $core_ok = eval { require Mediabot::Mediabot; 1 };
        if (!$core_ok) {
            $assert->ok(1, 'SKIP stall: coeur non chargeable');
        }
        else {
            my $logger = L745->new;
            my $m = M745->new;
            my $core = bless { logger => $logger, metrics => $m }, 'Mediabot';

            $assert->ok($core->note_tick_for_stall_detection(5) == 0,
                'premier appel: armement silencieux');
            $assert->ok($core->note_tick_for_stall_detection(5) == 0,
                'tick immediat: drift negatif, pas de stall');

            # Simuler un gel de ~9s: reculer la reference.
            $core->{loop_last_tick_at} = Time::HiRes::time() - 14;  # 14 - 5 = 9s drift
            my $stall = $core->note_tick_for_stall_detection(5);
            $assert->ok($stall > 8.5 && $stall < 9.5, 'gel simule: drift ~9s retourne');
            my ($l1) = $logger->at_level(1);
            $assert->like(($l1->[1] || ''),
                qr/^event loop stalled ~\d+\.\d+s \(tick expected every 5s\)/,
                'gel: log niveau 1 explicite');
            $assert->ok($m->{counts}{mediabot_loop_stalls_total}{''} == 1,
                'gel: compteur incremente');
            my $last = $core->last_loop_stall;
            $assert->ok($last && $last->{seconds} > 8.5 && abs(time() - $last->{at}) <= 5,
                'gel: last_loop_stall renseigne');
            $last->{seconds} = 0;
            $assert->ok($core->last_loop_stall->{seconds} > 8.5, 'last_loop_stall: copie');

            # Seuil: 1s de retard sur 5s attendu -> pas de stall (<= 2s).
            $core->{loop_last_tick_at} = Time::HiRes::time() - 6;
            $assert->ok($core->note_tick_for_stall_detection(5) == 0,
                'retard 1s: sous le seuil, silence');

            # Garde statique: appele en tete du tick sous eval.
            my $main_src = _slurp_745('mediabot.pl');
            $assert->like($main_src,
                qr/sub on_timer_tick \{\n    # mb550-B1[^\n]*\n    eval \{ \$mediabot->note_tick_for_stall_detection\(5\); \};/,
                'tick: detecteur en tete sous eval');
        }
    }

    # ------------------------------------------------------------------
    # [4] Dashboard
    # ------------------------------------------------------------------
    {
        my $raw = _slurp_745(File::Spec->catfile('contrib', 'grafana', 'grafana_mediabot_overview_v1.json'));
        for my $s (qw(mediabot_db_up mediabot_db_reconnects_total
                      mediabot_db_slow_pings_total mediabot_loop_stalls_total)) {
            $assert->like($raw, qr/\Q$s\E/, "overview: $s affichee");
        }
    }
    # MB1815: control both timer and completion to cover in-flight replacement.
    {
        require Mediabot::Helpers;
        require Mediabot::Users::Seen;
        require Mediabot::Achievements;
        require Mediabot::UserCommands;
        no warnings qw(once redefine);
        my $clock = 5;
        local *Mediabot::Users::SeenWriter::_now = sub { $clock };
        my (@work, @timers);
        local *MB1815::Loop::watch_time = sub {
            my ($loop,%args) = @_;
            push @timers,$args{code};
            return 1;
        };
        local *MB1815::Owner::connect_isolated_handle = sub { die 'unexpected SQL in parent' };
        local *MB1815::Owner::ensure_connected = sub { return bless {},'MB1815::DB' };
        local *MB1815::Bot::gethChannelNicks = sub { {} };
        local *Mediabot::AsyncWorker::start = sub {
            my ($class,%args) = @_;
            push @work,$args{on_done};
            return 1;
        };
        my $bot = bless {loop=>bless({},'MB1815::Loop'),db=>bless({},'MB1815::Owner'),
            logger=>L745->new}, 'MB1815::Bot';
        require Mediabot::Metrics;
        my $metrics = $bot->{metrics} = Mediabot::Metrics->new(enabled=>1);
        my $value = sub { $metrics->get("mediabot_user_seen_$_[0]") };
        my $idle = $metrics->render_prometheus;
        for my $suffix (qw(queue_depth replacements_total deferrals_total retries_total
                expirations_total rejections_total exhausted_total discards_total)) {
            $assert->like($idle,qr/^mediabot_user_seen_$suffix 0$/m,"MB1819 idle $suffix without labels");
        }
        my $enqueue = sub {
            my ($nick,$text,@args) = @_;
            Mediabot::Helpers::updateUserSeen($bot,nick=>$nick,channel=>'#test',
                userhost=>'u@host', last_msg=>$text,@args);
        };
        my $pending = sub { scalar Mediabot::Users::SeenWriter::pending($bot,$_[0]) };
        my $tick = sub { (shift @timers)->() };
        my $complete = sub { (shift @work)->({ok=>1,value=>{written=>$_[0]}}) };
        $enqueue->('Alice','old');
        $enqueue->('ALICE','x' x 600);
        $assert->is(scalar @timers,1,'one timer per bot');
        $assert->is(length($pending->('alice')->{last_msg}),512,'pending text has SQL width');
        $tick->();
        $enqueue->('alice','latest',channel=>'#other');
        $assert->is(scalar @timers,0,'no concurrent writer');
        my $old = $work[0];
        $complete->(1);
        $assert->is($pending->('Alice')->{last_msg},'latest','older success cannot erase newer activity');
        $assert->is($value->('queue_depth'),1,'one nickname survives stale completion');
        $assert->is($value->('replacements_total'),2,'pending and active replacements counted');
        my $ctx = bless {},'MB1815::Context';
        local *MB1815::Context::bot = sub { $bot };
        local *MB1815::Context::args = sub { ['Alice'] };
        local *MB1815::Context::channel = sub { '#other' };
        local *MB1815::Context::nick = sub { 'Bob' };
        local *MB1815::Context::message = sub { undef };
        my $reply;
        local *Mediabot::Users::Seen::botPrivmsg = sub { $reply = $_[2] };
        local *Mediabot::Users::Seen::botNotice = sub { $reply = $_[2] };
        local *Mediabot::Users::Seen::logBot = sub {};
        Mediabot::Users::Seen::mbSeen_ctx($ctx);
        $assert->like($reply,qr/on #other saying: latest/,'exact seen sees the latest pending message');
        local *MB1815::Context::channel = sub { '#elsewhere' };
        Mediabot::Users::Seen::mbSeen_ctx($ctx);
        $assert->is($reply,'Database error.','other channels still require the scoped SQL read');
        $assert->ok(Mediabot::Users::SeenWriter::deletion_busy($bot,undef,'ALICE'),
            'deletion cannot race a pending UPSERT');
        my $ach = bless {bot=>$bot},'Mediabot::Achievements';
        $assert->is($ach->note_comeback_candidate('Alice','u@host'),0,'recent activity blocks stale comeback evidence');
        $bot->{hChannelsNicks}={'#other'=>['Alice']};
        my @checked;
        {
            local *Mediabot::UserCommands::_adduser_irc_glob_match = sub { push @checked,$_[1]; return 0 };
            my $warning = Mediabot::UserCommands::_adduser_notify_online_guard($bot,'Alice','*!other@host');
            $assert->like($warning,qr/does not match/,'mismatched pending userhost blocks notification');
        }
        $assert->is(join(',',@checked),'Alice!u@host,u@host','guard checks the pending userhost');
        $tick->();
        $old->({ok=>0});
        $enqueue->('Alice',undef,event_type=>'nick',new_nick=>'Zed');
        (shift @work)->({ok=>0});
        $assert->is($pending->('alice')->{new_nick},'Zed','failed older batch never requeues stale activity');
        $tick->();
        $complete->(1);
        $assert->ok(!$bot->{_seen_writer},'successful drain releases the queue');
        $assert->is($value->('retries_total'),0,'obsolete failures do not spend retries');
        $assert->is($value->('queue_depth'),0,'depth returns to zero after success');
        $enqueue->($_,'message') for qw(first locked last);
        $tick->();
        $complete->(1);
        $assert->ok(!$pending->('first') && $pending->('locked')->{retried}
            && !$pending->('last')->{retried},'partial batch only charges the failed row');
        $assert->is($value->('retries_total'),1,'only the failed update is retried');
        $assert->is($value->('queue_depth'),2,'retry and untouched suffix remain pending');
        $tick->();
        $complete->(1);
        $assert->ok(!$bot->{_seen_writer},'healthy suffix precedes the failed retry');
        $assert->is($value->('exhausted_total'),1,'one exhausted retry');
        $enqueue->("user$_",'test') for 1..513;
        $assert->ok(!$pending->('user513'),'new nick refused at capacity');
        $enqueue->('user1','replacement');
        $assert->is($pending->('user1')->{last_msg},'replacement','existing nick still accepted at capacity');
        $enqueue->('another','refused');
        $assert->is($value->('rejections_total'),2,'count refusals independently of warning suppression');
        $assert->is($value->('queue_depth'),512,'replacements do not increase depth');
        $tick->();
        $complete->(16);
        $assert->is(scalar keys %{$bot->{_seen_writer}{latest}},496,'one batch removes exactly 16 entries');
        $clock += 30;
        $tick->();
        $assert->ok(!$bot->{_seen_writer} && !@work,'expired rows release storage without a worker');
        $assert->is($value->('expirations_total'),496,'all expired entries counted');
        $assert->is($value->('queue_depth'),0,'expiry resets depth');
        {
            my $attempts = 0;
            local *Mediabot::AsyncWorker::start = sub {
                my ($class,%args)=@_;
                $args{on_done}->({ok=>0,error=>++$attempts==1 ? 'worker_busy' : 'worker_failure'});
                return undef;
            };
            $enqueue->('x','sample');
            $tick->();
            $tick->();
            $assert->is(scalar @timers,1,'capacity refusal neither spends a retry nor double-arms');
            $tick->();
            $assert->ok(!$bot->{_seen_writer} && !@timers,'only one failed write retry');
            $assert->is($value->('deferrals_total'),1,'busy worker counted once per batch');
            $assert->is($value->('retries_total'),2,'only one additional retry');
            $assert->is($value->('exhausted_total'),2,'one additional exhaustion');
        }
        $enqueue->('y','sample');
        $bot->{Quit}=1;
        $tick->();
        $assert->ok(!$bot->{_seen_writer} && !@work,'quit does not start another child');
        $assert->is($value->('discards_total'),1,'observed quit discards one update');
        $bot->{Quit}=0;
        local *MB1815::Loop::watch_time = sub { die 'timer unavailable' };
        $enqueue->('z','sample');
        $assert->is($value->('discards_total'),2,'timer failure accounted for');
        $assert->is($value->('queue_depth'),0,'discard releases depth');
    }
};
