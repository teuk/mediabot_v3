# t/cases/629_mb411_channel_id_cached_helper.t
# =============================================================================
# mb411 — Helper central channel_id_cached() : cache interne d'abord (clé lc,
# mb407), SELECT en repli. Trois handlers convertis ce round (karma reset,
# trivia top, trivia score reset) ; les autres occurrences du motif recopié
# seront migrées progressivement.
# =============================================================================

use strict;
use warnings;
BEGIN { use FindBin qw($Bin); unshift @INC, "$Bin/../lib", "$Bin/../.."; }
use File::Spec;

sub _slurp_629 { my ($p)=@_; open my $fh,'<:encoding(UTF-8)',$p or die "$p: $!"; local $/; <$fh> }

return sub {
    my ($assert) = @_;

    # --- 1. Le helper, exécuté en réel -------------------------------------
    require Mediabot::Helpers;
    $assert->ok(Mediabot::Helpers->can('channel_id_cached'), 'helper défini');

    # objet Channel minimal + bot minimal (pas de DB nécessaire : cache hit).
    { package T629::Chan; sub new { bless { id => $_[1] }, $_[0] } sub get_id { $_[0]{id} } }
    my $bot = { channels => { '#teuk' => T629::Chan->new(42) }, dbh => undef };

    $assert->is(Mediabot::Helpers::channel_id_cached($bot, '#teuk'), 42, 'cache hit (casse exacte)');
    {
        package T629::Loop;
        sub watch_time { my ($self,%args) = @_; push @$self, $args{code} }
        package T629::Owner;
        sub connect_isolated_handle { die "unexpected parent connection" }
        package T629::Logger;
        sub log { push @{$_[0]}, $_[2] }
    }
    {
        no warnings 'redefine';
        my $timers = bless [], 'T629::Loop';
        my $logger = bless [], 'T629::Logger';
        my $b = {loop=>$timers, logger=>$logger, db=>bless({},'T629::Owner'),
            channels=>$bot->{channels}};
        require Mediabot::Metrics;
        my $metrics = $b->{metrics} = Mediabot::Metrics->new(enabled=>1);
        my $metric = sub { $metrics->get("mediabot_channel_log_$_[0]") };
        my (@reply, $attempt);
        local *Mediabot::AsyncWorker::start = sub {
            my ($class,%args) = @_;
            if (++$attempt == 1) {
                $args{on_done}->({ok=>0,error=>'worker_busy'});
                return;
            }
            push @reply, $args{on_done};
            return 1;
        };
        my $log = sub { Mediabot::Helpers::logBotAction($b,undef,'public','n','#TeUk',$_[0]) };
        $log->('repeat') for 1..2;
        my $q = $b->{_channel_log_writer};
        $assert->is($q->{rows}[0][1],42,'MB1817 snapshots channel identity');
        shift(@$timers)->();
        $assert->is(scalar @$timers,1,'inline refusal schedules one retry');
        $assert->is($metric->('retries_total'),1,'MB1818 one retry for one inline refusal');
        $log->('later');
        shift(@$timers)->();
        $assert->is($q->{count},2,'retry freezes original prefix');
        $assert->is($metric->('queue_depth'),3,'active prefix included in depth');
        $reply[0]->({ok=>1,value=>{committed=>2}});
        $reply[0]->({ok=>1,value=>{committed=>2}});
        $assert->is(scalar @{$q->{rows}},1,'late duplicate acknowledgement ignored');
        $assert->is($q->{rows}[0][-1],'later','suffix preserved');
        $assert->is($metric->('queue_depth'),1,'only acknowledged events leave the gauge');
        my $enqueue = \&Mediabot::ChannelLog::Writer::enqueue;
        $enqueue->($b,undef,'nick','n','','next') for 2..4096;
        $assert->ok(!$enqueue->($b,undef,'nick','n','','overflow'),'queue refuses overflow');
        $assert->is(scalar @{$q->{rows}},4096,'bounded history');
        $enqueue->($b,undef,'nick','n','','overflow');
        $assert->is($metric->('rejections_total'),2,'count every refusal even when warnings are suppressed');
        $assert->is($metric->('queue_depth'),4096,'rejections leave depth at capacity');
        local *Mediabot::ChannelLog::Writer::_write = sub { return {committed=>scalar @{$_[1]}} };
        Mediabot::ChannelLog::Writer::finish($b);
        $assert->is($metric->('queue_depth'),0,'final drain resets depth');
        shift(@$timers)->();
        $assert->ok(!$b->{_channel_log_writer} && $attempt == 2,'exit drain retires timer');
    }
    $assert->is(Mediabot::Helpers::channel_id_cached($bot, '#TeUk'), 42, 'cache hit (casse libre, clé lc)');
    $assert->ok(!defined Mediabot::Helpers::channel_id_cached($bot, ''),    'canal vide -> undef');
    $assert->ok(!defined Mediabot::Helpers::channel_id_cached($bot, undef), 'undef -> undef');

    # mb416-B3: un cache miss utilise le handle ACTUEL de Mediabot::DB, pas le
    # handle de compatibilité potentiellement périmé dans $bot->{dbh}.
    {
        package T629::STH;
        sub new { bless { id => $_[1] }, $_[0] }
        sub execute { 1 }
        sub fetchrow_hashref { { id_channel => $_[0]{id} } }
        sub finish { 1 }
        package T629::DBH;
        sub new { bless { id => $_[1], prepares => 0 }, $_[0] }
        sub prepare { $_[0]{prepares}++; T629::STH->new($_[0]{id}) }
        package T629::DB;
        sub new { bless { dbh => $_[1], calls => 0 }, $_[0] }
        sub ensure_connected {
            my ($self) = @_;
            ++$self->{calls};
            die "connection failed\n" if $self->{throws};
            return $self->{dbh};
        }
        package T629::Stale;
        sub prepare { die 'stale compatibility handle used' }
    }
    my $fresh_dbh = T629::DBH->new(77);
    my $db_wrap   = T629::DB->new($fresh_dbh);
    my $fallback_bot = {
        channels => {}, db => $db_wrap, dbh => bless({}, 'T629::Stale'),
    };
    $assert->is(Mediabot::Helpers::channel_id_cached($fallback_bot, '#fallback'), 77,
        'cache miss utilise le handle reconnecté');
    $assert->is($db_wrap->{calls}, 1, 'ensure_connected appelé une fois sur cache miss');
    $assert->ok(!defined Mediabot::Helpers::channel_id_cached({ channels => {} }, '#missing'),
        'cache miss sans DB -> undef, sans exception');

    {
        my $old = T629::DBH->new(99);
        my $owner = T629::DB->new(undef);
        my $probe = {channels => $bot->{channels}, db => $owner, dbh => $old};
        $assert->is(Mediabot::Helpers::channel_id_cached($probe, '#TEUK'), 42,
            'MB1654 cached channel ID still works without a database check');
        $assert->is($owner->{calls}, 0, 'MB1654 cache hit does not ping');
        for my $throws (0, 1) {
            $owner->{throws} = $throws;
            my $id = Mediabot::Helpers::channel_id_cached($probe, '#miss');
            $assert->ok(!defined($id) && !$old->{prepares},
                "MB1654 failed connection check cannot read a stale channel ID (throws=$throws)");
        }
        $owner->{throws} = 0;
        $owner->{dbh} = $fresh_dbh;
        $assert->is(Mediabot::Helpers::channel_id_cached($probe, '#miss'), 77,
            'MB1654 subsequent lookup uses the recovered session');
        $assert->is($owner->{calls}, 3, 'MB1654 one connection check per cache miss');
        $probe->{db} = undef;
        $assert->is(Mediabot::Helpers::channel_id_cached($probe, '#miss'), 99,
            'MB1654 a worker with no connection owner can use its dedicated handle');
    }

    # --- 2. Le helper est exporté ------------------------------------------
    my $h = _slurp_629(File::Spec->catfile('.', 'Mediabot', 'Helpers.pm'));
    $assert->like($h, qr/^\s+channel_id_cached$/m, 'présent dans @EXPORT');
    my ($body) = $h =~ /(sub channel_id_cached \{.*?\n\}\n)/s; $body //= '';
    $assert->like($body, qr/\{channels\}\{lc \$channel\}/, 'cache interne consulté d\'abord');
    $assert->like($body, qr/SELECT id_channel FROM CHANNEL WHERE name = \?/, 'SELECT en repli');
    $assert->like($body, qr/current_dbh\(\$self\)/, 'fallback utilise le handle DB courant (mb416)');

    (my $h_code = $h) =~ s/^\s*#.*$//mg;
    my $nhsel = () = $h_code =~ /SELECT id_channel FROM CHANNEL WHERE name/g;
    $assert->is($nhsel, 1,
        'Helpers: seul le SELECT de repli du helper subsiste');
    my ($log_body) = $h =~ /(sub logBotAction \{.*?
\}
)/s; $log_body //= '';
    $assert->like($log_body, qr/channel_id_cached\(\$self, \$sChannel\)/,
        'logBotAction utilise le cache au lieu d un SELECT par événement');

    # --- 3. Les 3 sites convertis + budget de migration ---------------------
    my $uc = _slurp_629(File::Spec->catfile('.', 'Mediabot', 'UserCommands.pm'));
    my $karma = _slurp_629(File::Spec->catfile('.', 'Mediabot', 'Karma.pm'));
    my $stats = _slurp_629(File::Spec->catfile('.', 'Mediabot', 'Stats', 'Activity.pm'))
              . "\n" . _slurp_629(File::Spec->catfile('.', 'Mediabot', 'Stats', 'History.pm'));
    my $duel = _slurp_629(File::Spec->catfile('.', 'Mediabot', 'Games', 'Duel.pm'));
    my $uc_karma = join("\n", $uc, $karma, $stats, $duel);
    my $ncalls = () = $uc_karma =~ /Mediabot::Helpers::channel_id_cached\(/g;
    $assert->ok($ncalls >= 3, 'handlers UserCommands/Stats/Games/Karma convertis au helper');
    my $nsel = () = $uc_karma =~ /SELECT id_channel FROM CHANNEL WHERE name/g;
    $assert->is($nsel, 2, "migration UserCommands+Stats+Games+Karma: seuls les 2 replis mb410 restent (actuel: $nsel, mb414)");

    # mb412: le lot Partyline est intégralement migré — verrouillé à zéro.
    my $pl = _slurp_629(File::Spec->catfile('.', 'Mediabot', 'Partyline.pm'))
           . "\n" . _slurp_629(File::Spec->catfile('.', 'Mediabot', 'Partyline', 'Commands.pm'));
    my $npl = () = $pl =~ /SELECT id_channel FROM CHANNEL WHERE name/g;
    $assert->is($npl, 0, 'Partyline: plus aucun SELECT id_channel par nom (mb412)');
    for my $cmd (qw(_cmd_remind _cmd_stats _cmd_bans)) {
        my ($body) = $pl =~ /(^sub \Q$cmd\E\b.*?^\})/ms;
        $assert->like($body // '', qr/Mediabot::Helpers::channel_id_cached\(/,
            "Partyline: $cmd utilise le cache du canal");
    }

    # MB1699: .unban vérifie les droits et le canal dans la même requête.
    my ($lookup) = $pl =~ /(^sub _partyline_unban_row\b.*?^\})/ms;
    $assert->like($lookup // '',
        qr/FROM USER u JOIN USER_LEVEL ul\b.*?JOIN CHANNEL c ON c\.name=\?.*?JOIN CHANNEL_BAN b ON b\.id_channel=c\.id_channel.*?WHERE u\.id_user=\? AND u\.nickname=\? AND ul\.level=\?/s,
        'Partyline: .unban vérifie ensemble le compte, le niveau et le canal du ban');

    $assert->like($h, qr/mb411-R1/, 'tag mb411-R1');
};
