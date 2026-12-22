# t/cases/591_mb372_auth_session_lifecycle.t
#
# mb372 — Authentication must be tracked by the live IRC nickname, and a
# genuine disconnect must clear USER.auth once the account has no other live
# session.  Before this round several Auth methods expected by LoginCommands
# did not exist, explicit login used the DB handle as session key, and logout
# only removed memory state.

use strict;
use warnings;
use Test::More;
use FindBin qw($Bin);

BEGIN {
    unshift @INC, "$Bin/../..";
}

use Mediabot::Auth;
use Mediabot::Helpers ();
use Mediabot::User ();

{
    package MB372::Metrics;
    sub new { bless { sets => [] }, shift }
    sub set {
        my ($self, $name, $value) = @_;
        push @{ $self->{sets} }, [$name, $value];
        return 1;
    }
    sub last {
        my ($self) = @_;
        return undef unless @{ $self->{sets} };
        return $self->{sets}[-1][1];
    }
}

{
    package MB372::STH;
    sub new {
        my ($class, $dbh, $sql) = @_;
        return bless { dbh => $dbh, sql => $sql }, $class;
    }
    sub execute {
        my ($self, @bind) = @_;
        push @{ $self->{dbh}{executions} }, [$self->{sql}, @bind];
        return 1;
    }
    sub finish { 1 }
}

{
    package MB372::DBH;
    sub new { bless { AutoCommit=>1, prepared => [], executions => [] }, shift }
    sub do { my ($self,$sql,undef,@ids)=@_; push @{$self->{executions}},[$sql,0,@ids]; return 1 }
    sub selectrow_array { return 0 }
    sub err { return 0 }
    sub prepare {
        my ($self, $sql) = @_;
        push @{ $self->{prepared} }, $sql;
        return MB372::STH->new($self, $sql);
    }
}

{
    package MB372::Bot;
    sub new {
        return bless {
            cache_clears       => [],
            logged_in          => {},
            logged_in_by_nick  => {},
            sessions           => {},
            users_by_id        => {},
            users_by_nick      => {},
        }, shift;
    }
    sub clear_user_cache {
        my ($self, $mask) = @_;
        push @{ $self->{cache_clears} }, defined($mask) ? $mask : '<all>';
        Mediabot::Helpers::clear_user_cache($self, $mask);
        return 1;
    }
}

sub read_file {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

my $dbh     = MB372::DBH->new;
my $metrics = MB372::Metrics->new;
my $bot     = MB372::Bot->new;
my $auth    = Mediabot::Auth->new(dbh => $dbh, metrics => $metrics, bot => $bot);

ok($auth->can('is_logged_in_id'), 'Auth exposes is_logged_in_id');
ok($auth->can('set_logged_in'),   'Auth exposes set_logged_in');
ok($auth->can('set_session_user'),'Auth exposes set_session_user');

ok($auth->set_session_user('LiveNick', {
    id_user  => 42,
    nickname => 'DatabaseHandle',
    hostmask => 'LiveNick!ident@example.test',
}), 'live IRC session is registered through the public API');
ok(exists $auth->{sessions}{livenick}, 'session key is the live IRC nickname');
ok(!exists $auth->{sessions}{databasehandle}, 'DB handle is not used as session key');
ok($auth->is_logged_in_id(42), 'account is marked logged in');
is($metrics->last, 1, 'session gauge is updated on registration');

# Fill mirrored bot caches to prove logout invalidates all related state.
$bot->{logged_in}{42} = 1;
$bot->{logged_in_by_nick}{livenick} = 1;
$bot->{sessions}{livenick} = { id_user => 42 };
$bot->{users_by_id}{42} = { auth => 1 };
$bot->{users_by_nick}{livenick} = { auth => 1 };

ok($auth->logout('LiveNick'), 'logout by live IRC nickname succeeds');
is(scalar @{ $dbh->{executions} }, 1, 'last live session triggers one DB auth reset');
is_deeply($dbh->{executions}[0],
    ['UPDATE USER SET auth=? WHERE id_user=?', 0, 42],
    'DB auth is cleared for the disconnected account');
ok(!$auth->is_logged_in_id(42), 'logged_in state is cleared');
ok(!exists $auth->{sessions}{livenick}, 'Auth session is removed');
is($metrics->last, 0, 'session gauge returns to zero');
is_deeply($bot->{cache_clears}, ['LiveNick!ident@example.test', '<all>'],
    'session mask and account-wide resolution cache are invalidated');
ok(!exists $bot->{logged_in}{42}, 'bot logged_in cache is cleared');
ok(!exists $bot->{sessions}{livenick}, 'bot live-nick session cache is cleared');
ok(!exists $bot->{users_by_id}{42}, 'bot user-by-id cache is cleared');

# Two live IRC nicks may represent the same account.  Closing one must not
# clear USER.auth while the second session is still alive.
$dbh->{executions} = [];
$auth->set_session_user('FirstNick', {
    id_user => 77, nickname => 'Shared', hostmask => 'FirstNick!a@host',
});
$auth->set_session_user('SecondNick', {
    id_user => 77, nickname => 'Shared', hostmask => 'SecondNick!b@host',
});
is($metrics->last, 2, 'two live nicknames produce two sessions');
ok($auth->logout('FirstNick'), 'first concurrent session closes');
is(scalar @{ $dbh->{executions} }, 0,
    'DB auth remains set while another session for the UID survives');
ok($auth->is_logged_in_id(77), 'shared account remains logged in');
is($metrics->last, 1, 'gauge keeps the surviving session');
ok($auth->logout('SecondNick'), 'last concurrent session closes');
is(scalar @{ $dbh->{executions} }, 1,
    'last concurrent session clears DB auth once');
is_deeply($dbh->{executions}[0],
    ['UPDATE USER SET auth=? WHERE id_user=?', 0, 77],
    'correct UID is deauthenticated after its last session');

# Explicit logout already performs its SQL update in LoginCommands and uses
# skip_db only for the in-memory cleanup.
$dbh->{executions} = [];
$auth->set_session_user('ManualNick', {
    id_user => 88, nickname => 'Manual', hostmask => 'ManualNick!x@host',
});
ok($auth->logout('ManualNick', skip_db => 1), 'skip_db logout clears memory');
is(scalar @{ $dbh->{executions} }, 0, 'skip_db avoids a duplicate UPDATE');

# Reusing the same live nickname for another account must retire the previous
# account instead of overwriting its only session silently.
$dbh->{executions} = [];
$auth->set_session_user('SwitchNick', {
    id_user => 100, nickname => 'OldAccount', hostmask => 'SwitchNick!x@old',
});
$auth->set_session_user('SwitchNick', {
    id_user => 101, nickname => 'NewAccount', hostmask => 'SwitchNick!x@new',
});
is_deeply($dbh->{executions}[0],
    ['UPDATE USER SET auth=? WHERE id_user=?', 0, 100],
    'replacing a live nick deauthenticates the displaced account');
ok(!$auth->is_logged_in_id(100), 'displaced UID is no longer logged in');
ok($auth->is_logged_in_id(101), 'replacement UID is logged in');
is($auth->{sessions}{switchnick}{id_user}, 101,
    'live nick now points only to the replacement account');
$auth->logout('SwitchNick');

# Stale cleanup must persist logout only for accounts with no fresh session.
$dbh->{executions} = [];
$auth->set_session_user('OldOnly', {
    id_user => 90, nickname => 'OldOnly', hostmask => 'OldOnly!x@host',
    logged_in_at => time() - 500,
});
$auth->set_session_user('OldShared', {
    id_user => 91, nickname => 'Shared', hostmask => 'OldShared!x@host',
    logged_in_at => time() - 500,
});
$auth->set_session_user('FreshShared', {
    id_user => 91, nickname => 'Shared', hostmask => 'FreshShared!x@host',
    logged_in_at => time(),
});
is($auth->cleanup_stale_sessions(100), 2, 'two stale sessions are purged');
my @cleanup_uids = map { $_->[2] } @{ $dbh->{executions} };
is_deeply(\@cleanup_uids, [90],
    'cleanup clears DB auth only for UID without another fresh session');
ok($auth->is_logged_in_id(91), 'fresh sibling session keeps shared UID authenticated');

my $auth_src  = read_file("$Bin/../../Mediabot/Auth.pm");
my $login_src = read_file("$Bin/../../Mediabot/LoginCommands.pm");
my $help_src  = read_file("$Bin/../../Mediabot/Helpers.pm");

like($auth_src, qr/sub logout\s*\{.*?_set_db_auth\(\$uid, 0\)/s,
    'logout persists auth=0 when the last session disappears');
like($auth_src, qr/sub set_session_user\s*\{.*?irc_nick/s,
    'Auth public API records the live IRC nickname');
like($auth_src, qr/sub cleanup_stale_sessions\s*\{.*?_confirm_revocations/s,
    'stale cleanup also clears persistent auth');
like($login_src, qr/set_session_user\(\$sNick,\s*\{/s,
    'explicit login registers the caller live IRC nickname');
unlike($login_src, qr/\{sessions\}\{lc \$db_nick\}/,
    'explicit login no longer writes a session under the DB handle');
like($login_src, qr/logout\(\$nick, skip_db => 1\)/,
    'explicit logout reuses Auth cleanup without duplicate SQL');
like($login_src, qr/auth session unavailable/,
    'explicit login rolls back instead of leaving DB auth without a live session');
unlike($login_src, qr/->update_last_login\(\$uid\)/,
    'memory synchronisation no longer rewrites last_login on ordinary messages');

my $constructors = () = $help_src =~ /Mediabot::Auth->new\s*\(/g;
my $bot_links    = () = $help_src =~ /bot\s*=>\s*\$self/g;
is($constructors, 4, 'four lazy Auth constructors remain in Helpers');
is($bot_links, $constructors, 'every lazy Auth constructor now receives the bot');

# MB1273: account retirement must reach aliases not recorded as live sessions.
for my $mode (qw(last numeric skip_db)) {
    my $b = MB372::Bot->new;
    my $d = MB372::DBH->new;
    my $a = Mediabot::Auth->new(dbh=>$d, bot=>$b);
    if ($mode eq 'numeric') { $a->set_logged_in(42,1); }
    else { $a->set_session_user('Live', {id_user=>42, hostmask=>'Live!i@host'}); }
    my $cached = Mediabot::User->new({id_user=>42, nickname=>'Account', auth=>1});
    for my $mask ('Live!i@host', 'LIVE!i@host', 'OlderNick!i@host') {
        $b->{_user_cache}{$mask}=$cached;
        $b->{_user_cache_ts}{$mask}=time;
    }
    $b->{_user_cache}{'Other!i@other'}=Mediabot::User->new({id_user=>99,auth=>1});
    $b->{_user_cache_ts}{'Other!i@other'}=time;
    $a->set_session_user('Other', {id_user=>99,hostmask=>'Other!i@other'});
    ok($a->logout($mode eq 'numeric' ? 42 : 'Live', skip_db=>$mode eq 'skip_db'), "$mode: account logout succeeds");
    is_deeply($b->{_user_cache},{},"$mode: no fullmask alias can return a cached authenticated user");
    is_deeply($b->{_user_cache_ts},{},"$mode: timestamps retire with the objects");
    ok($a->is_logged_in_id(99),"$mode: unrelated account remains authenticated");
    ok(exists $a->{sessions}{other},"$mode: unrelated live session survives cache expiry");
    is(scalar @{$d->{executions}},$mode eq 'skip_db'?0:1,"$mode: database update count retained");
}
{
    my $b=MB372::Bot->new;
    my $d=MB372::DBH->new;
    my $a=Mediabot::Auth->new(dbh=>$d,bot=>$b);
    $a->set_session_user('First',{id_user=>42,hostmask=>'First!i@host'});
    $a->set_session_user('Second',{id_user=>42,hostmask=>'Second!i@host'});
    my $cached=Mediabot::User->new({id_user=>42,auth=>1});
    $b->{_user_cache}{'Second!i@host'}=$cached;
    $b->{_user_cache_ts}{'Second!i@host'}=time;
    $a->logout('First');
    is($b->{_user_cache}{'Second!i@host'},$cached,'surviving same-account session retains its lookup');
    is(scalar @{$d->{executions}},0,'partial logout does not reset account authentication');
}


{
    package MB1781::DB;
    sub do {
        my ($self,$sql,undef,@ids)=@_;
        push @{$self->{writes}},[$sql,@ids];
        die "write interrupted\n" if $self->{fail};
        return '0E0';
    }
    sub selectrow_array { return $_[0]{remaining} }
    sub err { return $_[0]{error} }
}
{
    my $b=MB372::Bot->new;
    my $d=bless {AutoCommit=>0,writes=>[]},'MB1781::DB';
    my $g=MB372::Metrics->new;
    my $a=Mediabot::Auth->new(dbh=>$d,bot=>$b,metrics=>$g);
    $a->set_session_user('First',{id_user=>42});
    $a->set_session_user('Second',{id_user=>42});
    $a->set_logged_in(43,1);
    $a->{whois_auth_uids}{44}=1;
    $b->{sessions}{legacy}={id_user=>45};
    $b->{logged_in}{46}=1;
    $b->{$_}{old}=1 for qw(users_by_id users_by_nick logged_in_by_nick _user_cache _user_cache_ts);
    $b->{WHOIS_VARS}={sub=>'userAuthNick',nick=>'Target'};
    $a->retire_irc_sessions;
    $a->retire_irc_sessions;
    is($a->session_count,0,'all nicks retired');
    is($g->last,0,'session count reset');
    ok(!$a->is_logged_in_id(43),'UID-only state retired');
    for my $slot (qw(sessions logged_in logged_in_by_nick users_by_id users_by_nick _user_cache _user_cache_ts WHOIS_VARS)) {
        is_deeply($b->{$slot},{},"lost transport drops $slot");
    }
    ok(!$a->flush_retired_irc_sessions,'no write in a caller transaction');
    is_deeply($d->{writes},[],'disconnect and transaction check are SQL-free');
    $d->{AutoCommit}=1;
    $d->{fail}=1;
    ok(!$a->flush_retired_irc_sessions,'interrupted update keeps pending accounts');
    $d->{fail}=0;
    $d->{remaining}=1;
    ok(!$a->flush_retired_irc_sessions,'persistent authentication blocks reconnect');
    $d->{remaining}=0;
    $d->{error}=1;
    ok(!$a->flush_retired_irc_sessions,'driver error invalidates apparent zero');
    $d->{error}=0;
    ok($a->flush_retired_irc_sessions,'verified zero permits reconnect');
    is_deeply($d->{writes}[-1],['UPDATE USER SET auth=0 WHERE id_user IN (?,?,?,?,?) AND auth<>0',42,43,44,45,46],
        'scoped update deduplicates all retired identities across retries');
    ok($a->flush_retired_irc_sessions,'nothing left to flush');
    is(scalar @{$d->{writes}},4,'no repeated update after confirmation');
}
{
    # MB1919: count actual survivor reads rather than relying on wall time.
    package MB1919::Session;
    sub TIEHASH { bless { reads=>0 }, shift }
    sub FETCH {
        my ($self,$key)=@_;
        return time if $key eq 'logged_in_at';
        return unless $key eq 'id_user';
        ++$self->{reads};
        return '0007';
    }
}
{
    my $db = bless {AutoCommit=>1,writes=>[],remaining=>0},'MB1781::DB';
    my $sweep = Mediabot::Auth->new(dbh=>$db);
    $sweep->set_session_user("old$_",{id_user=>$_,logged_in_at=>1}) for 1..64;
    $sweep->set_session_user('duplicate',{id_user=>8,logged_in_at=>1});
    my $counter = tie my %fresh, 'MB1919::Session';
    $sweep->{sessions}{fresh} = \%fresh;
    is($sweep->cleanup_stale_sessions(100),65,'expire all stale nicks including duplicates');
    cmp_ok($counter->{reads},'<=',1,'read surviving session ID at most once per sweep');
    ok($sweep->is_logged_in_id(7),'numeric sibling ID keeps the account logged in');
    is(scalar @{$db->{writes}},1,'one revocation batch for unshared accounts');
    my (undef,@ids) = @{$db->{writes}[0]};
    is_deeply([sort {$a <=> $b} @ids],[1..6,8..64],'revoke each expired account once except the live sibling');
    $counter->{reads}=0;
    $sweep->cleanup_stale_sessions(100);
    is($counter->{reads},0,'no survivor scan when nothing expired');
}
{
    require Mediabot::LoginCommands;
    my $db = bless {AutoCommit=>1,writes=>[],fail=>1},'MB1781::DB';
    my $a = Mediabot::Auth->new(dbh=>$db);
    $a->set_session_user("n$_",{id_user=>$_,logged_in_at=>1}) for 1..105;
    is($a->cleanup_stale_sessions,105,'expire every local session immediately');
    is(scalar @{$db->{writes}[0]},101,'one statement with at most 100 IDs');
    is(scalar keys %{$a->{expired_uids}},105,'retain failed and deferred revocations');
    my $u={id_user=>1,auth=>1};
    Mediabot::LoginCommands::_ensure_logged_in_state({auth=>$a,dbh=>$db},$u,'n1','n1!u@host');
    ok(!$u->{auth} && !$a->session_count,'pending flag cannot restore stale login');
    $a->set_session_user('again',{id_user=>1});
    $db->{fail}=0;
    $db->{remaining}=0;
    is($a->cleanup_stale_sessions,0,'retry without newly expired sessions');
    is(scalar keys %{$a->{expired_uids}},4,'one more batch needed');
    $a->cleanup_stale_sessions;
    is(scalar keys %{$a->{expired_uids}},0,'confirmed retries drained');
    ok(!(grep { $_ == 1 } map { @$_[1..$#$_] } @{$db->{writes}}[1,2]),'new login exempt');
    $a->set_session_user('old',{id_user=>106,logged_in_at=>1});
    $db->{remaining}=1;
    $a->cleanup_stale_sessions;
    $a->retire_irc_sessions;
    ok($a->{retired_irc_uids}{106} && !$a->{expired_uids}{106},'reconnect owns unconfirmed expiry');
}
{package MB1781::Log; sub log {1}}

{
    my $main=read_file("$Bin/../../mediabot.pl");
    my ($start)=$main =~ /(^sub reconnect \{.*?)(?=    \$mediabot->pickServer\(\);)/ms;
    die 'missing reconnect boundary' unless $start;
    my $run=eval q{
        package MB1781::Reconnect;
        our ($mediabot,$loop);
    }.$start.q!
        return 'ready';
    }
    sub { $mediabot=shift; return reconnect() }
    !;
    die $@ unless $run;
    my $b=MB372::Bot->new;
    my $d=bless {AutoCommit=>1,remaining=>1},'MB1781::DB';
    $b->{logger}=bless {},'MB1781::Log';
    $b->{auth}=Mediabot::Auth->new(dbh=>$d,bot=>$b);
    $b->{auth}->set_session_user('Old',{id_user=>42});
    ok(!$run->($b),'unconfirmed revocation stops before server selection');
    ok($b->{irc_reconnect_requested} && !$b->{irc_reconnect_in_progress},'main tick can retry');
    $d->{remaining}=0;
    is($run->($b),'ready','confirmed retry reaches normal server selection');
    is($b->{auth}->session_count,0,'reconnect cannot resurrect old session');
}
# Run the real ingress wrapper with the real resolver and a counted DBI cursor.
{
    package MB1826::Message;
    sub prefix { $_[0]{mask} }
    package MB1826::Log;
    sub log {}
    package MB1826::Bot;
    sub get_user_from_message { goto &Mediabot::Helpers::get_user_from_message }
    sub _dbg_auth_snapshot {}
    sub _ensure_logged_in_state {}
    package MB1826::DB;
    sub prepare {
        my ($db, $sql) = @_;
        die "unexpected query" unless $sql =~ /GROUP_CONCAT/;
        ++$db->{reads};
        return if $db->{fault} eq 'prepare';
        return bless {db=>$db}, 'MB1826::Cursor';
    }
    package MB1826::Cursor;
    sub execute { $_[0]{db}{fault} ne 'execute' }
    sub fetchrow_hashref {
        my ($s) = @_;
        return if $s->{read}++ || !$s->{db}{match};
        return {id_user=>42, nickname=>'Known', hostmasks=>'Guest!id@host'};
    }
    sub err { $_[0]{db}{fault} eq 'fetch' ? 1205 : undef }
    sub finish { $_[0]{db}{fault} ne 'finish' }
}
{
    require Mediabot::Context;
    require Time::HiRes;
    no warnings qw(once redefine);
    my ($wrapper) = read_file('mediabot.pl') =~ /(sub on_message_PRIVMSG \{.*?^\})/ms;
    die 'missing PRIVMSG wrapper' unless $wrapper;
    eval 'package MB1826::Ingress; our ($mediabot,$body);'
        .'sub _on_message_PRIVMSG_body { return $body->(@_) } '.$wrapper;
    die $@ if $@;
    my $db = bless {AutoCommit=>1, fault=>'', reads=>0}, 'MB1826::DB';
    my $bot = bless {dbh=>$db,logger=>bless({},'MB1826::Log')}, 'MB1826::Bot';
    local $MB1826::Ingress::mediabot = $bot;
    my $msg = bless {mask=>'Guest!id@host'}, 'MB1826::Message';
    my $lookup = sub { $bot->get_user_from_message($msg) };
    my $dispatch = sub {
        local $MB1826::Ingress::body = shift;
        MB1826::Ingress::on_message_PRIVMSG(undef,$msg,{});
    };
    my $repeat = sub {
        my $ctx = Mediabot::Context->new(bot=>$bot,message=>$msg);
        $ctx->user // $lookup->();
    };
    $dispatch->($repeat);
    is($db->{reads},1,'context and direct fallback share one guest scan');
    $dispatch->($repeat);
    is($db->{reads},2,'next event rechecks even a reused message object');
    $dispatch->(sub {
        $lookup->();
        $dispatch->($repeat);
        $lookup->();
    });
    is($db->{reads},4,'nested event gets its own lookup and restores outer scope');
    $dispatch->(sub {
        $lookup->();
        $bot->get_user_from_message(bless {%$msg}, 'MB1826::Message');
        local $msg->{mask} = 'Guest!id@other';
        $lookup->();
    });
    is($db->{reads},7,'different message or changed prefix cannot borrow a miss');
    $dispatch->(sub {
        $lookup->();
        my $guest;
        $bot->get_user_from_message($msg, \$guest);
        ok($guest,'confirmed event miss supplies explicit guest evidence');
        $bot->{_unresolved_achievement}=['Guest','#one'];
        $dispatch->(sub {ok(!$bot->{_unresolved_achievement},'nested event independent')});
        ok($bot->{_unresolved_achievement},'outer deferral restored');
    });
    ok(!$bot->{_unresolved_achievement},'deferral ends with dispatch');
    for my $mode (qw(prepare execute fetch finish transaction clear reconnect)) {
        my $before = $db->{reads};
        $dispatch->(sub {
            local $db->{fault} = $mode;
            local $db->{AutoCommit} = $mode ne 'transaction';
            $lookup->();
            if ($mode eq 'clear') {
                Mediabot::Helpers::clear_user_cache($bot);
            } elsif ($mode eq 'reconnect') {
                $db = $bot->{dbh} = bless {%$db}, 'MB1826::DB';
            }
            $lookup->();
        });
        my $expected = $mode eq 'fetch' ? 1 : 2; # fetch reports lock timeout 1205
        is($db->{reads}-$before,$expected,"$mode lookup attempts in one dispatch");
    }
    # MB1935: a failed lookup must report its own handle, even without DBI globals.
    {
        my $unrelated = "unrelated DB error";
        local *DBI::errstr = \$unrelated;
        my (@warnings,@errors);
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        local *MB1826::Log::log = sub { push @errors,$_[2] if $_[1] == 1 };
        local *MB1826::DB::errstr = sub { 'prepare rejected' };
        local *MB1826::Cursor::errstr = sub { $_[0]{db}{detail} };
        for my $case (['prepare'], ['execute','execute rejected'], ['execute']) {
            local $db->{fault} = $case->[0];
            local $db->{detail} = $case->[1];
            $dispatch->($lookup);
        }
        is_deeply(\@errors,[map { " get_user_from_message() SQL Error: $_" }
            'prepare rejected','execute rejected','execute failed'],
            'prepare and execute diagnostics stay local to the failed handle');
        is_deeply(\@warnings,[],'missing SQL detail emits no Perl warning');
    }
    # MB1936: the cursor can time out after a matching row, then lose err on finish.
    {
        local *MB1826::Cursor::err = sub { $_[0]{db}{fetch_code} };
        local *MB1826::Cursor::finish = sub { delete $_[0]{db}{fetch_code}; 1 };
        for my $case (['MariaDB',1205,1,1], ['SQLite',5,1,1],
                      ['MariaDB',5,1,2], ['MariaDB',1064,1,2], ['MariaDB',1205,0,2]) {
            my ($driver,$code,$auto,$expected) = @$case;
            my $before = $db->{reads};
            $dispatch->(sub {
                local $db->{Driver} = {Name=>$driver};
                local $db->{AutoCommit} = $auto;
                local $db->{match} = 1;
                for (1..2) {
                    local $db->{fetch_code} = $code;
                    my $guest = 1;
                    my $user = $bot->get_user_from_message($msg, \$guest);
                    ok(!$user && !$guest,'partial result supplies neither identity nor guest evidence');
                }
            });
            is($db->{reads}-$before,$expected,"$driver fetch $code AutoCommit=$auto attempts");
            my $after = $db->{reads};
            $dispatch->($repeat);
            is($db->{reads}-$after,1,'next message checks the account again');
        }
    }
    # MB1920: an opening lock timeout is uncertainty, never guest evidence.
    {
        local *MB1826::DB::err = sub { $_[0]{lock_error} };
        local *MB1826::Cursor::err = sub { $_[0]{db}{lock_error} };
        for my $stage (qw(prepare execute)) {
            my $before = $db->{reads};
            $dispatch->(sub {
                local $db->{fault} = $stage;
                local $db->{lock_error} = 1205;
                $lookup->();
                my $guest = 1;
                my $user = $bot->get_user_from_message($msg, \$guest);
                ok(!$user && !$guest,"$stage timeout grants neither a user nor guest evidence");
                is($db->{reads}-$before,1,"$stage lock waited only once");
            });
            $dispatch->($repeat);
            is($db->{reads}-$before,2,"$stage timeout ends with the message");
        }
        for my $driver (qw(SQLite MariaDB)) {
            require Mediabot::Metrics;
            my $meter = Mediabot::Metrics->new(enabled=>1);
            local $bot->{metrics} = $meter;
            local $db->{Driver} = {Name=>$driver};
            local $db->{fault} = 'execute';
            local $db->{lock_error} = 5;
            my $before = $db->{reads};
            $dispatch->($repeat);
            my $expected = $driver eq 'SQLite' ? 1 : 2;
            is($db->{reads}-$before,$expected,"$driver handles error 5 according to the driver");
            is($meter->get('mediabot_account_lookup_duration_seconds')->{count},$expected,
                "$driver samples only attempted lookups");
            is($meter->get('mediabot_account_lookups_total',{result=>'error'}),2,
                "$driver retains uncertain outcomes");
        }
        for my $case (qw(transaction revision handle mask nested other_error)) {
            my $before = $db->{reads};
            $dispatch->(sub {
                local $db->{fault} = 'execute';
                local $db->{lock_error} = $case eq 'other_error' ? 1064 : 1205;
                local $db->{AutoCommit} = $case ne 'transaction';
                local $msg->{mask} = $msg->{mask};
                $lookup->();
                Mediabot::Helpers::clear_user_cache($bot) if $case eq 'revision';
                $msg->{mask} = 'Other!id@host' if $case eq 'mask';
                if ($case eq 'handle') {
                    local $bot->{dbh} = bless {%$db}, 'MB1826::DB';
                    $lookup->();
                    $db->{reads} = $bot->{dbh}{reads};
                } elsif ($case eq 'nested') {
                    $dispatch->($lookup);
                    $lookup->();
                } else {
                    $lookup->();
                }
            });
            is($db->{reads}-$before,2,"$case uses an independent lookup");
        }
    }
    my $before = $db->{reads};
    eval { $dispatch->(sub { $lookup->(); die "end event\n" }) };
    like($@,qr/end event/,'ingress exception propagates');
    $lookup->() for 1..2;
    is($db->{reads}-$before,3,'no negative result escapes exception unwinding');
    # MB1879: one result per resolver invocation. No identity labels.
    require Mediabot::Metrics;
    my $boot = Mediabot::Metrics->new(enabled=>1)->render_prometheus;
    my @series = $boot =~ /^(mediabot_account_\S+ 0)$/mg;
    is(scalar @series,21,'five outcomes, rows and entire histogram exported at zero');
    my $meter = Mediabot::Metrics->new(enabled=>1);
    my $outcomes = sub {
        [map { $meter->get('mediabot_account_lookups_total',{result=>$_}) }
            qw(positive_cache event_guest matched guest error)]
    };
    is_deeply($outcomes->(),[0,0,0,0,0],'account lookup counters start at zero');
    my $duration = 'mediabot_account_lookup_duration_seconds';
    my $rows = 'mediabot_account_candidates_total';
    is($meter->get($rows),0,'no candidates at boot');
    is($meter->get($duration)->{count},0,'no artificial timing at boot');
    local $bot->{metrics} = $meter;
    $dispatch->(sub { $lookup->(); $lookup->() });
    is_deeply($outcomes->(),[0,1,0,1,0],'guest and confirmed per-event reuse separate');
    for my $mode (qw(prepare execute fetch finish)) {
        local $db->{fault}=$mode;
        local $db->{match}=1;
        $dispatch->($lookup);
    }
    {
        local $bot->{dbh};
        $dispatch->($lookup);
    }
    {
        local *MB1826::Cursor::fetchrow_hashref = sub { die "cursor exception\n" };
        eval { $dispatch->($lookup) };
        is($@,"cursor exception\n",'metrics preserve original exception');
    }
    is_deeply($outcomes->(),[0,1,0,1,6],'failures and exceptions never count as guests');
    is($meter->get($rows),2,'partial and unfinished scans retain actual candidate counts');
    my $autologins = 0;
    local *Mediabot::User::maybe_autologin = sub { ++$autologins };
    $dispatch->(sub {
        local $db->{match} = 1;
        local $db->{fault} = 'fetch';
        ok(!scalar $lookup->(), 'a partial candidate cannot grant authority');
        is($autologins,0,'incomplete scan never reaches autologin');
    });
    $dispatch->(sub {
        my $before = $db->{reads};
        $lookup->();
        $dispatch->(sub { Mediabot::Helpers::invalidate_hostmask_miss($bot) });
        $lookup->();
        is($db->{reads}-$before,2,'nested mutation invalidates the outer result');
    });
    $dispatch->(sub {
        $lookup->();
        $db->{match} = 1;
        Mediabot::Helpers::clear_user_cache($bot,$msg->prefix);
        my $user = $lookup->();
        is($user && $user->id,42,'registration becomes visible on invalidation');
        is(scalar $lookup->(),$user,'existing positive cache is retained');
    });
    is($autologins,1,'normal autologin path still runs once');
    is_deeply($outcomes->(),[1,1,1,4,7],'registration, cache hits, failures and invalidations counted');
    is($meter->get($rows),4,'one candidate per visited account');
    is($meter->get($duration)->{count},12,'only uncached attempts receive timing samples');
    {
        local $bot->{metrics}=Mediabot::Metrics->new(enabled=>0);
        my $user = $dispatch->($lookup);
        is($user && $user->id,42,'disabled metrics preserve the account');
        unlike($bot->{metrics}->render_prometheus,qr/mediabot_account_/,'disabled exporter stays empty');
    }
    my $text=$meter->render_prometheus;
    like($text,qr/^mediabot_account_lookup_duration_seconds_bucket\{le="\+Inf"\} 12$/m,'complete latency histogram');
    unlike($text,qr/^mediabot_account_.*(?:Guest!|Known|id\@host|cursor exception)/m,'no identity or diagnostic data');
    {
        local *Mediabot::Metrics::inc = sub { die "broken exporter" };
        my $user = $dispatch->($lookup);
        is($user && $user->id,42,'telemetry failures cannot block a cached account');
    }

}

{
    package MB1846::DB;
    sub ensure_connected { ++$_[0]{checks}; return $_[0] }
    sub selectrow_array {
        my ($db,$sql,undef,$id) = @_;
        die 'unexpected SQL' unless $sql =~ /^SELECT auth FROM USER WHERE id_user=\?$/ && $id == 42;
        ++$db->{reads};
        die 'diagnostic read failed' if $db->{fault};
        return $db->{active};
    }
}
{
    require Mediabot::Log;
    require Mediabot::LoginCommands;
    my $db = bless {active=>0}, 'MB1846::DB';
    my $log = Mediabot::Log->new(debug_level=>0);
    my $bot = {logger=>$log, db=>$db};
    my $user = {id_user=>42, nickname=>'Known', auth=>0};
    my @lines;
    $log->add_console_hook('test',5,sub { push @lines, $_[0] });
    my $probe = sub {
        my ($level,$want) = @_;
        $log->set_level($level);
        @lines = ();
        @$db{qw(checks reads)} = (0,0);
        {
            local *STDOUT;
            open STDOUT, '>:encoding(UTF-8)', \my $out or die $!;
            for my $stage (qw(pre-auto post-auto post-ensure return)) {
                Mediabot::LoginCommands::_dbg_auth_snapshot($bot,$stage,$user,'Live','Live!id@host');
            }
        }
        is_deeply([@$db{qw(checks reads)}],[$want,$want],"level $level connection checks and SQL reads");
        is_deeply([map { /AUTH\[([^]]+)\]/ } @lines],
            $want ? [qw(pre-auto post-auto post-ensure return)] : [], "level $level console diagnostics");
    };
    $probe->(0,0);
    $probe->(3,4);
    {
        local $db->{fault} = 1;
        $probe->(4,4);
        like($lines[0],qr/db\.auth=err/,'failed diagnostic remains visible');
    }
    $probe->(2,0);
    my $ensure = sub {
        Mediabot::LoginCommands::_ensure_logged_in_state($bot,$user,'Live','Live!id@host');
    };
    $ensure->();
    ok(!$bot->{sessions}{live}{auth},'inactive account stays logged out');
    $db->{active} = 1;
    $ensure->();
    ok($bot->{sessions}{live}{auth},'confirmed active session restored with diagnostics off');
    is($db->{reads},2,'both authoritative reads remain');
    local $bot->{logger} = bless {}, 'MB1826::Log';
    Mediabot::LoginCommands::_dbg_auth_snapshot($bot,'return',$user,'Live','Live!id@host');
    is($db->{reads},3,'log-only adapters retain diagnostic behavior');
}

# MB1921: exercise all four diagnostic stages through the real resolver.
{
    no warnings qw(once redefine);
    local *MB1826::Bot::_dbg_auth_snapshot = \&Mediabot::LoginCommands::_dbg_auth_snapshot;
    local *MB1826::Bot::_ensure_logged_in_state = \&Mediabot::LoginCommands::_ensure_logged_in_state;
    local *Mediabot::User::maybe_autologin = sub { 0 };
    local *MB1826::DB::err = sub { $_[0]{error} };
    local *MB1826::DB::selectrow_array = sub {
        my ($db,$sql) = @_;
        die 'unexpected SQL' unless $sql =~ /^SELECT auth FROM USER WHERE id_user=\?$/;
        if (++$db->{auth_reads} == 1) {
            $db->{error}=1205;
            die "lock timeout\n" if $db->{throws};
            return;
        }
        $db->{error}=undef;
        return 1;
    };
    for my $throws (0,1) {
        my @lines;
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, shift };
        local *MB1826::Log::log = sub { push @lines,$_[2] if $_[2] =~ /AUTH\[/ };
        my $db = bless {match=>1, fault=>'', AutoCommit=>1, throws=>$throws}, 'MB1826::DB';
        my $bot = bless {dbh=>$db, logger=>bless({},'MB1826::Log')}, 'MB1826::Bot';
        my $msg = bless {mask=>'Guest!id@host'}, 'MB1826::Message';
        $bot->get_user_from_message($msg);
        is($db->{auth_reads},2,'one timed-out diagnostic plus the independent session check');
        ok($bot->{sessions}{guest}{auth},'confirmed session restored despite diagnostic failure');
        is_deeply([map { /db\.auth=(\S+)/ } @lines],[qw(err skipped skipped skipped)],
            'all stages remain visible without inventing account state');
        is_deeply(\@warnings,[],'no undefined diagnostic warnings');
        Mediabot::Helpers::clear_user_cache($bot);
        $bot->get_user_from_message($msg);
        is($db->{auth_reads},7,'next resolution retries every stage and the session check');
    }
}

# MB1932: reuse prefix variants only within one ordered account scan.
{
    no warnings qw(once redefine);
    my $db = bless {AutoCommit=>1, fault=>'', reads=>0}, 'MB1826::DB';
    my $bot = bless {dbh=>$db,logger=>bless({},'MB1826::Log')}, 'MB1826::Bot';
    my $build = \&Mediabot::Auth::_hostmask_candidates;
    my (@built,@logins);
    local *Mediabot::Auth::_hostmask_candidates = sub { push @built,$_[0]; goto &$build };
    local *Mediabot::User::load_level = sub {};
    local *Mediabot::User::maybe_autologin = sub { push @logins,$_[0]->id };
    my @masks = ('*!*@other.test','*!ident@*.example.org','Live!ident@a.example.org',
        'LIVE!IDENT@A.EXAMPLE.ORG','Different!*@*.org');
    local *MB1826::Cursor::fetchrow_hashref = sub {
        my $i = $_[0]{read}++;
        return if $i >= @masks;
        return {id_user=>$i+1, nickname=>"Account$i", hostmasks=>$masks[$i]};
    };
    my $msg = bless {mask=>'Live!~ident@a.example.org'}, 'MB1826::Message';
    my $user = $bot->get_user_from_message($msg);
    is_deeply([$user && $user->id,@logins],[3,3],'specific mask wins first tie and reaches autologin once');
    is_deeply(\@built,[$msg->{mask}],'one lazy prefix expansion across matching and nonmatching accounts');
    my $next = bless {mask=>'Other!~ident@a.example.org'}, 'MB1826::Message';
    my $other = $bot->get_user_from_message($next);
    is_deeply([$other && $other->id,@built],[2,$msg->{mask},$next->{mask}],
        'a new prefix on the same host gets independent variants');
    @masks = ('*!*@other.test','*!*@else.test');
    my $guest;
    $bot->get_user_from_message(bless({mask=>'Guest!id@none.test'},'MB1826::Message'),\$guest);
    ok($guest && @built==2,'disjoint hosts need no prefix variants');
}

done_testing();
