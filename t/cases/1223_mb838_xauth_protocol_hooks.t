use strict;
use warnings;
use Test::More;
use lib '.', 't/lib';
use IO::Async::Loop;
use Mediabot::IRC::Transport;
use Protocol::IRC::Message;
use Mediabot::Mediabot;
use Mediabot::Context;
use Mediabot::Auth ();
use Mediabot::AI::ConversationRuntimeState;
use Mediabot::Update;
use Mediabot::XAuth;
use Scalar::Util qw(refaddr);

# Evaluate the actual executable callbacks, without booting the application or
# connecting to an external network. Feed real Protocol::IRC message objects
# through Net::Async::IRC's named numeric dispatch.
open my $fh,'<','mediabot.pl' or die $!;local $/;my $source=<$fh>;close $fh;
sub extract {
 my ($name)=@_;my ($s)=$source=~/^(sub\s+\Q$name\E\s*\{.*?^\})/ms;
 die "Missing callback $name" unless defined $s;return $s;
}
{package XH838Conf;sub get{$_[0]{$_[1]}}}
{package XH838Log;sub log{push @{$_[0]{lines}},$_[2];1}}
{package XH838IRC;use mro 'c3';our @ISA=('Mediabot::IRC::Transport');sub is_connected{1}sub send_message{push @{$_[0]{sent}},[@_[1..$#_]];1}}
{package XH838Channel;sub get_description{$_[0]{description}}sub get_name{$_[0]{name}}sub get_key{''}sub get_auto_join{1}}
{package XH838Bot;our @ISA=('Mediabot');sub getServerHostname{'server.undernet.org'}sub onStartTimers{1}sub setLastRandomQuote{1}
 sub joinChannels{$_[0]{joined}++}sub joinChannel{push @{$_[0]{console}},$_[1]}sub get_user_from_whois{$_[0]{legacy_auth_lookup}++;return undef}
 sub botPrivmsg{push @{$_[0]{legacy}},[@_[1..$#_]]}sub getLoop{$_[0]{loop}}
}
{
 package XH838Hooks;
 our ($mediabot,$loop);
 sub log_debug_args{1}
 sub _partyline_whois_write{push @{$mediabot->{partyline_lines}},[@_];1}
}
my @hooks=qw(_current_whois_transport on_message_ERROR _irc_message_args _irc_target_is_channel on_login on_message_NOTICE on_message_RPL_WHOISCHANNELS on_message_RPL_WHOISSERVER on_message_RPL_WHOISIDLE on_message_RPL_WHOISUSER on_message_RPL_WHOISACCOUNT on_message_RPL_ENDOFWHOIS on_message_ERR_NOSUCHNICK on_message_221);
my $compiled=eval 'package XH838Hooks; use strict; use warnings; our ($mediabot,$loop); '.join("\n",map{extract($_)}@hooks).';1;';
ok($compiled,'actual startup, notice and WHOIS/mode callbacks compile') or diag $@;
die $@ unless $compiled;
no warnings qw(redefine once);
local *Mediabot::Update::update_completion_on_login=sub{1};
my $loop=IO::Async::Loop->new;
my %bind;
for my $name (qw(on_message_RPL_WHOISCHANNELS on_message_RPL_WHOISSERVER on_message_RPL_WHOISIDLE on_message_RPL_WHOISUSER on_message_RPL_WHOISACCOUNT on_message_RPL_ENDOFWHOIS on_message_ERR_NOSUCHNICK on_message_221 on_message_NOTICE)) {
 like($source,qr/\Q$name\E\s*=>\s*\\&\Q$name\E/,"$name registered on the real IRC constructor");
 $bind{$name}=XH838Hooks->can($name);
}
my $irc=XH838IRC->new(%bind);$irc->_set_nick('Bot');
my $conf=bless {'connection.CONN_NETWORK_TYPE'=>1,'connection.CONN_USERMODE'=>'+iwx',
 'connection.CONN_NICK'=>'PreferredNick','undernet.UNET_CSERVICE_LOGIN'=>'x@channels.undernet.org',
 'undernet.UNET_CSERVICE_USERNAME'=>'TestAccount','undernet.UNET_CSERVICE_PASSWORD'=>'YOUR_X_TEST_PASSWORD'},'XH838Conf';
my $bot=bless {conf=>$conf,irc=>$irc,logger=>bless({lines=>[]},'XH838Log'),loop=>$loop,
 channels=>{console=>bless({name=>'#console',description=>'console'},'XH838Channel')}},'XH838Bot';
my $clock=100;$bot->{xauth_controller}=Mediabot::XAuth->new(bot=>$bot,now=>sub{$clock});
$XH838Hooks::mediabot=$bot;$XH838Hooks::loop=$loop;
XH838Hooks::on_login($irc,undef,{});
is_deeply($irc->{sent},[['WHOIS',undef,'bot'],['MODE',undef,'bot','+iw']],'real startup verifies live nick and sends one valid initial mode token');
is(scalar @{$bot->{console}||[]},0,'real startup does not join console before cloak proof');
is($bot->{joined}//0,0,'real startup does not join other channels before proof');
sub feed {my($line)=@_;$irc->incoming_message(Protocol::IRC::Message->new_from_line($line))}
feed(':X!not-service@fake.example NOTICE Bot :AUTHENTICATION SUCCESSFUL as TestAccount');
is($bot->{joined}//0,0,'spoofed/localized success NOTICE cannot authenticate or join');
$bot->{WHOIS_VARS}={nick=>'Bot',sub=>'userAuthNick',caller=>'operator'};
feed(':server.undernet.org 311 Bot Bot ident actual.example * :Bot');
is($bot->{legacy_auth_lookup}//0,0,'owned self-probe cannot replay a stale bot-user authentication callback');
feed(':server.undernet.org 318 Bot Bot :End of WHOIS');
is($bot->{WHOIS_VARS}{nick},'Bot','XAuth owns its 318 as well as its 311');
$bot->{WHOIS_VARS}={};
is($irc->{sent}[-1][0],'PRIVMSG','real WHOIS end starts LOGIN on a completed negative result');
is($irc->{sent}[-1][2],'x@channels.undernet.org','credentials use the configured server-qualified service');
$clock+=5;$bot->xauth->tick;
feed(':server.undernet.org 311 Bot Bot ident actual.example * :Bot');
feed(':server.undernet.org 330 Bot Bot TestAccount :is logged in as');
feed(':server.undernet.org 318 Bot Bot :End of WHOIS');
is($bot->xauth->status->{state},'checking_cloak','real numeric 330 drives account verification');
feed(':server.undernet.org 221 Bot +iw');
is_deeply($irc->{sent}[-2],['MODE',undef,'bot','+x'],'real mode query requests +x on actual nick');
feed(':server.undernet.org 221 Bot +iwx');
is($bot->xauth->status->{state},'authenticated','real 311/330/318/221 dispatch completes authentication and cloak');
is($bot->{joined},1,'normal channels released once by executable handlers');
is_deeply($bot->{console},['#console'],'console released after confirmed cloak');
my $sent=scalar @{$irc->{sent}};
feed(':X!cservice@undernet.org NOTICE Bot :AUTHENTICATION SUCCESSFUL as TestAccount');
is(scalar @{$irc->{sent}},$sent,'late X notice does not reset nick or duplicate joins');
like(extract('on_timer_tick'),qr/xauth->tick/,'existing five-second heartbeat drives the bounded controller');
for my $hook (qw(on_message_ERROR on_message_KILL reconnect)) {like(extract($hook),qr/xauth->reset/,'transport lifecycle invalidates pending authentication')}

# MB1655: an unrelated numeric leaves the waiting command intact. The
# existing lookup double reports no completed read, as on a failed DB check.
{
 my @notices;
 local *XH838Bot::botNotice=sub {push @notices, [@_[1,2]]};
 my $proof={};
 local $bot->{auth}={sessions=>{operator=>{id_user=>9,auth=>1,whois_proof=>$proof}}};
 $bot->{WHOIS_VARS}={nick=>'Live',sub=>'userAuthNick',caller=>'operator',
     actor=>{uid=>9,handle=>'Chief',proof=>$proof}};
 feed(':server.undernet.org 311 Bot Other ident other.example * :Other');
 is($bot->{WHOIS_VARS}{nick},'Live','unrelated 311 preserves the pending request');
 feed(':server.undernet.org 311 Bot Live ident actual.example * :Live') for 1..2;
 is($bot->{legacy_auth_lookup},1,'matching WHOIS is consumed once even on failure');
 is_deeply(\@notices,[['operator','auth: database unavailable.']],'duplicate 311 cannot replay auth');
}

# MB1659: a failed WHOIS must not leave the original command armed for
# a later lookup of the same nickname. Use the actual numeric callbacks.
{
    my @notices;
    local *XH838Bot::botNotice = sub { push @notices, [@_[1,2]] };
    my $lookups = $bot->{legacy_auth_lookup};
    my $late = ':server.undernet.org 311 Bot Live ident actual.example * :Live';
    my $end  = ':server.undernet.org 318 Bot Live :End of WHOIS';
    my $miss = ':server.undernet.org 401 Bot Live :No such nick/channel';
    for my $pair ([userAuthNick => 'auth'], [userVerifyNick => 'verify'], [userAccessChannel => 'access']) {
        my ($route, $command) = @$pair;
        my $pending = { nick => 'Live', sub => $route, caller => 'operator', channel => '#lab' };
        $bot->{WHOIS_VARS} = { %$pending };
        @notices = ();
        feed(':server.undernet.org 401 Bot Other :No such nick');
        feed(':server.undernet.org 318 Else Live :End of WHOIS');
        is_deeply($bot->{WHOIS_VARS}, $pending, "$command ignores unrelated nick and recipient");
        feed($miss);
        is_deeply($bot->{WHOIS_VARS}, {}, "$command consumes 401 immediately");
        feed($end);
        feed($miss);
        feed($late);
        is_deeply(\@notices, [['operator', "$command: Live is not online."]],
            "$command reports one private failure even after a late 311");

        $bot->{WHOIS_VARS} = { %$pending };
        @notices = ();
        feed($end);
        feed($late);
        feed($end);
        is_deeply(\@notices, [['operator', "$command: WHOIS returned no user information for Live."]],
            "$command handles an end without a 311 or 401");
    }
    my $ctx = Mediabot::Context->new(bot => $bot, nick => 'operator', args => ['Live']);
    @notices = ();
    Mediabot::Helpers::userVerifyNick_ctx($ctx);
    is_deeply($irc->{sent}[-1], ['WHOIS', undef, 'Live'], 'verify sends a single nick');
    ok($bot->{WHOIS_VARS}{deadline}, 'real verify request has a deadline');
    Mediabot::Helpers::expire_user_whois($bot, 1);
    is($bot->{WHOIS_VARS}{nick}, 'Live', 'a fresh request survives the heartbeat');
    $bot->{WHOIS_VARS}{deadline} = 0;
    Mediabot::Helpers::expire_user_whois($bot, 1) for 1..2;
    feed($late);
    is_deeply(\@notices, [['operator','verify: WHOIS timed out for Live.']], 'silent WHOIS expires once');
    like(extract('on_timer_tick'), qr/expire_user_whois/, 'heartbeat expires unanswered WHOIS requests');

    @notices = ();
    Mediabot::Helpers::userVerifyNick_ctx($ctx);
    $bot->{WHOIS_VARS}{deadline} = 0;
    feed($late);
    is_deeply(\@notices, [['operator','verify: WHOIS timed out for Live.']], 'deadline enforced between ticks');
    @notices = ();
    Mediabot::Helpers::userVerifyNick_ctx($ctx);
    Mediabot::Helpers::expire_user_whois($bot, 0);
    feed($late);
    is_deeply(\@notices, [], 'disconnect discards a pending caller silently');

    {
        local *XH838IRC::send_message = sub { die 'synthetic write failure' };
        Mediabot::Helpers::userVerifyNick_ctx($ctx);
    }
    feed($late);
    is_deeply(\@notices, [['operator','verify: WHOIS unavailable.']], 'failed dispatch cannot leave a pending lookup');
    is($bot->{legacy_auth_lookup}, $lookups, 'failed lookups never reach account selection');

    @notices = ();
    Mediabot::Helpers::userVerifyNick_ctx($ctx);
    local $bot->{_partyline_whois_nick} = 'live';
    feed(':server.undernet.org 401 bOt LIVE :No such nick');
    is_deeply($bot->{partyline_lines}[-1], ['LIVE', '[401] LIVE :No such nick', clear => 1],
        'Partyline still receives its own closing line');
    is_deeply(\@notices, [['operator','verify: LIVE is not online.']], 'case differences match the IRC request');

    @notices = ();
    Mediabot::Helpers::userVerifyNick_ctx($ctx);
    feed(':server.undernet.org 311 Bot LIVE ident actual.example * :Live');
    feed($end);
    is_deeply(\@notices, [['operator','verify: database unavailable.']], 'matching 311 takes precedence over 318');
    is($bot->{legacy_auth_lookup}, $lookups + 1, 'positive and negative replies use the same nick comparison');

    {
        local $bot->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
        my $special = Mediabot::Context->new(bot => $bot, nick => 'operator', args => ['A[B]']);
        @notices = ();
        Mediabot::Helpers::userVerifyNick_ctx($special);
        feed(':server.undernet.org 401 Bot a{b} :No such nick');
        is($bot->{WHOIS_VARS}{nick}, 'A[B]', 'ASCII mode keeps brackets distinct');
        $bot->{wit_runtime_state}->update_isupport('CASEMAPPING=rfc1459');
        my $old = XH838IRC->new(%bind);
        $old->_set_nick('Bot');
        my $line = ':server.undernet.org 401 Bot a{b} :No such nick';
        $old->incoming_message(Protocol::IRC::Message->new_from_line($line));
        is_deeply(\@notices, [], 'an old transport cannot cancel a current lookup');
        feed($line);
        is_deeply(\@notices, [['operator','verify: a{b} is not online.']], 'RFC1459 maps equivalent nicks');
    }

    for my $route (qw(mbWhereis statPartyline partylineBan)) {
        my $pending = { nick => 'Live', sub => $route, caller => 'other', deadline => 0 };
        $bot->{WHOIS_VARS} = { %$pending };
        feed($miss);
        feed($end);
        Mediabot::Helpers::expire_user_whois($bot, 1);
        is_deeply($bot->{WHOIS_VARS}, $pending, "$route retains its own state");
    }
    $bot->{WHOIS_VARS} = {};
}

# Preserve the existing Libera path; Undernet credentials are not sent there.
$conf->{'connection.CONN_NETWORK_TYPE'}=2;$conf->{'libera.LIBERA_NICKSERV_PASSWORD'}='YOUR_LIBERA_TEST_PASSWORD';
$irc->{sent}=[];delete $bot->{joined};$bot->{console}=[];
XH838Hooks::on_login($irc,undef,{});
is(scalar(grep{$_->[0] eq 'PRIVMSG'}@{$irc->{sent}}),0,'Libera startup does not send X credentials');
is_deeply($bot->{console},['#console'],'Libera keeps its existing console join');
feed(':NickServ!service@services.libera.chat NOTICE Bot :This nickname is registered');
is_deeply($bot->{legacy}[-1],['NickServ','identify YOUR_LIBERA_TEST_PASSWORD'],'existing Libera NickServ handler remains intact');
is($bot->{joined},1,'Libera joins still follow its own service flow');

# MB1785: carry the same bot through ERROR, a failed revocation, retry and
# login. Replace only server selection and the physical connection.
{
    package XH1785DB;
    sub do { my ($db,$sql,undef,@ids)=@_; push @{$db->{writes}}, [@ids]; return 1 }
    sub selectrow_array { return $_[0]{remaining} }
    sub err { return 0 }
}
{
    my ($gate) = $source =~ /(^sub reconnect \{.*?)(?=    \$mediabot->pickServer\(\);)/ms;
    die 'missing reconnect boundary' unless $gate;
    my $retry = eval 'package XH838Hooks; our ($mediabot,$loop); ' . $gate
        . 'return 1; } \&reconnect';
    die $@ unless $retry;

    my $db = bless { AutoCommit=>1, remaining=>1, writes=>[] }, 'XH1785DB';
    local $bot->{db};
    local $bot->{auth} = Mediabot::Auth->new(bot=>$bot, dbh=>$db);
    $bot->{auth}->set_session_user('operator', {id_user=>42});
    $bot->{WHOIS_VARS} = {caller=>'operator', nick=>'Live', sub=>'userAuthNick'};
    XH838Hooks::on_message_ERROR($irc, Protocol::IRC::Message->new_from_line('ERROR :closed'), {});
    is($bot->{auth}->session_count, 0, 'disconnect retires the operator');
    is_deeply($bot->{WHOIS_VARS}, {}, 'disconnect cancels deferred authentication');
    ok(!$retry->(), 'unconfirmed revocation blocks the next connection');
    $db->{remaining} = 0;
    ok($retry->(), 'confirmed retry reaches server selection');
    is_deeply($db->{writes}, [[42],[42]], 'only the retired account is retried');

    my $next = XH838IRC->new(%bind);
    $next->_set_nick('Bot');
    $bot->{irc} = $next;
    $bot->{console} = [];
    XH838Hooks::on_login($next,undef,{});
    is_deeply($bot->{console}, ['#console'], 'successor rejoins console exactly once');
    is($bot->{auth}->session_count, 0, 'login does not restore operator privileges');

    local $bot->{_partyline_whois_nick} = 'Live';
    local $bot->{partyline_lines} = [];
    my @notices;
    local *XH838Bot::botNotice = sub { push @notices, [@_[1,2]] };
    my $ctx = Mediabot::Context->new(bot=>$bot, nick=>'operator', args=>['Live']);
    Mediabot::Helpers::userVerifyNick_ctx($ctx);
    is($bot->{WHOIS_VARS}{nick}, 'Live', 'successor owns a new lookup for the same nick');
    my @late = ('311 Bot Live ident old.example * :Live', '312 Bot Live irc.example :server',
                '317 Bot Live 42 100 :idle', '319 Bot Live :#old', '330 Bot Live account :logged in',
                '318 Bot Live :End of WHOIS', '401 Bot Live :No such nick');
    feed(":server.example $_") for @late; # feed still targets the first transport
    is_deeply($bot->{partyline_lines}, [], 'no old numeric reaches the replacement Partyline request');
    is_deeply(\@notices, [], 'old replies cannot notify the new caller');
    is($bot->{WHOIS_VARS}{nick}, 'Live', 'late replies leave successor lookup intact');
    $next->incoming_message(Protocol::IRC::Message->new_from_line(":server.example $late[-1]"));
    is_deeply(\@notices, [['operator','verify: Live is not online.']], 'current transport completes verify once');
    is_deeply($bot->{partyline_lines}, [['Live','[401] Live :No such nick',clear=>1]],
        'only the current reply closes the Partyline request');
    is_deeply($db->{writes}, [[42],[42]], 'late numerics do not restore authentication');
}
# MB2249: run the real reconnect gate through selection, stopping before IRC.
{
    package XH2249DB;
    sub selectrow_array {
        my ($self, $sql) = @_;
        my $stage = $sql =~ /COUNT/ ? 'count' : 'select';
        die "simulated outage" if $self->{mode} eq "throw-$stage";
        return if $self->{mode} eq "missing-$stage";
        return 0 if $self->{mode} eq 'empty';
        return $stage eq 'count' ? 1 : 'new.example:7000';
    }
}
{
    my ($gate) = $source =~ /(^sub reconnect \{.*?)(?=    \$mediabot->\{logger\}->log\(0, "reconnect\(\): picked)/ms;
    die 'missing transport boundary' unless $gate;
    my $retry = eval 'package XH2249; our ($mediabot,$loop); ' . $gate
        . 'return 1; } \&reconnect';
    die $@ unless $retry;
    local *Mediabot::clean_and_exit = sub { die "exit $_[1]\n" };
    my $db = bless {}, 'XH2249DB';
    my $log = bless {lines=>[]}, 'XH838Log';
    local $XH2249::mediabot = my $b = bless {
        dbh=>$db, logger=>$log, config_file=>'test.conf',
        conf=>bless({'connection.CONN_SERVER_NETWORK'=>'Test'}, 'XH838Conf'),
        server=>'old.example', server_hostname=>'old.example', server_port=>6667,
        server_source=>'network-db',
    }, 'Mediabot';
    for my $mode (qw(missing-count throw-count missing-select throw-select)) {
        $db->{mode} = $mode;
        ok(!$retry->() && $b->{irc_reconnect_requested} && !$b->{irc_reconnect_in_progress}
            && !$b->{server} && !$b->{server_hostname} && !$b->getServerSource,
            "$mode defers transport and leaves the main tick free to retry");
    }
    unlike(join("\n", @{$log->{lines}}), qr/configure|No server found/, 'outage gives no configuration advice');
    $db->{mode} = 'available';
    ok($retry->() && $b->{server_hostname} eq 'new.example' && $b->{server_port} == 7000,
        'recovered lookup reaches transport with fresh endpoint');
    $db->{mode} = 'empty';
    eval { $b->pickServer };
    is($@, "exit 4\n", 'confirmed empty network still fails configuration');
    like($log->{lines}[-1], qr/configure/, 'empty network retains setup advice');
    $b->{irc_reconnect_in_progress} = 0;
    $db->{mode} = 'throw-count';
    eval { $b->pickServer };
    is($@, "exit 1\n", 'cold startup reports database failure separately');
    $b->{requested_server} = 'override.example';
    $b->pickServer;
    is($b->getServerSource, 'requested-server', 'explicit server bypasses unavailable DB');
}
done_testing;
