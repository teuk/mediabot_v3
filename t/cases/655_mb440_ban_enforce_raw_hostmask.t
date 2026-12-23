use strict;
use warnings;
use utf8;
use Test::More;
use DBI;
use File::Temp qw(tempdir);
use Mediabot::ChannelBan;
use Mediabot::ChannelCommands ();
use Future ();

my @warnings;
local $SIG{__WARN__}=sub {push @warnings,@_};
my $dir=tempdir(CLEANUP=>1);
my $dsn="dbi:SQLite:dbname=$dir/join.sqlite";
my $db=DBI->connect($dsn,'','',{
    RaiseError=>1,PrintError=>0,sqlite_unicode=>1});
my $bans=Mediabot::ChannelBan->new(dbh=>$db);
my $raw='spammer!~sp@host.com';
my $normal=$bans->mask_from_hostmask($raw);
is($bans->_mask_matches_irc('spammer!*@host.com',$raw),1,
    'native nickname ban matches the real joining hostmask');
is($bans->_mask_matches_irc('spammer!*@host.com',$normal),0,
    'normalizing away the joining nickname would still lose a nickname-specific ban');
is_deeply([map {$bans->_mask_matches_irc('*!*sp@host.com',$_)} ($raw,$normal)],[1,1],
    'native user/host bans retain their real and normalized mask behavior');

my @cases=(
    ['N[ic]k!*@host.example','n[IC]K!user@HOST.EXAMPLE',1],
    ['N[ic]k!*@host.example','nick!user@host.example',0],
    ['nick!id\\ent@host.(test)+com','NICK!ID\\ENT@HOST.(TEST)+COM',1],
    ['nick!id@host.com','nick!id@hostXcom',0],
    ['?ser!*@host','Éser!user@HOST',1],
    ['?ser!*@host','ser!user@host',0],
    ['?ser!*@host','XXser!user@host',0],
    ['ÉCOLE!*@host','école!user@HOST',1],
    ['ß!*@host','SS!user@host',1],
    ['***nick**!*@**host***','NICK!id@HOST',1],
    ['spammer!*@host.com','xspammer!id@host.com',0],
    ['spammer!*@host.com','spammer!id@host.com.evil',0],
    ['', '',1],['*','',1],['?','',0],[undef,'nick!id@host',0],['*',undef,0],
);
is_deeply([map {$bans->_mask_matches_irc($_->[0],$_->[1])} @cases],
    [map {$_->[2]} @cases],
    'literal regex punctuation, question marks, star runs, anchoring, Unicode case and empty inputs keep their semantics');

# A generous interruption budget prevents a regressed matcher hanging the
# suite. Completion is checked separately: the legacy matcher catches alarm's
# exception and returns a false non-match, which must not count as success.
sub bounded655 {
    my ($code)=@_;my ($value,$expired,$error)=(undef,0,'');
    local $SIG{ALRM}=sub {$expired=1;die "matcher interruption budget\n"};
    my $ok=eval {alarm 5;$value=$code->();1};
    $error=$@ unless $ok;
    alarm 0;
    return [$expired,$error,$value];
}
my $host='a'x70;
my $slow='*!*@'.('*a'x25).'b';
$db->do(q{CREATE TABLE CHANNEL_BAN (
    id_channel_ban INTEGER PRIMARY KEY,id_channel INTEGER,mask TEXT,ban_level INTEGER,
    reason TEXT,created_by INTEGER,created_by_nick TEXT,created_at TEXT,expires_at TEXT,
    active INTEGER,source TEXT,removed_by INTEGER,removed_by_nick TEXT,removed_at TEXT,remove_reason TEXT)});
for my $r ([10,1,'*!*sp@'.$host,1],[30,1,'spammer!*@'.$host,1],
    [40,1,$slow,1],[50,1,'spammer!*@'.$host,0],[60,2,'spammer!*@'.$host,1]) {
    $db->do('INSERT INTO CHANNEL_BAN(id_channel_ban,id_channel,mask,active) VALUES(?,?,?,?)',undef,@$r);
}
my $before=$db->selectall_arrayref('SELECT * FROM CHANNEL_BAN ORDER BY id_channel_ban');
my $lookup=bounded655(sub {$bans->active_ban_for_mask(1,'spammer!~sp@'.$host)});
my $other=$bans->active_ban_for_mask(2,'spammer!~sp@'.$host);
is_deeply([$lookup->[0],$lookup->[1],$lookup->[2]{id_channel_ban},$other->{id_channel_ban},
    $bans->active_ban_for_mask(99,$raw),
    $db->selectall_arrayref('SELECT * FROM CHANNEL_BAN ORDER BY id_channel_ban')],
    [0,'',30,60,undef,$before],
    'native SQLite lookup skips the hostile non-match, keeps channel/active/latest precedence and never changes stored bans');
my $hard=bounded655(sub {$bans->_mask_matches_irc($slow,'nick!ident@'.$host)});
my $positive=$hard->[0] ? undef : $bans->_mask_matches_irc($slow,'nick!ident@'.$host.'b');
is_deeply([$hard->[0],$hard->[1],$hard->[2],$positive],[0,'',0,1],
    'repeated-star late failure completes without interruption while its positive variant still matches');

# MB1704: live JOIN lookup, transport completion and expiry share one mask.
my $now = '2026-12-15 12:00:00';
$db->sqlite_create_function('NOW',0,sub { $now });
for my $row (
    [71,'Alice!*@*.example','2026-12-15 12:01:00'],
    [72,'*!*@edge.example',$now],
    [73,'*!uid123@*','2026-12-15 12:01:00'],
    [74,'*!*@pool.irccloud.com',undef],
    [75,'*!*uid123@pool.irccloud.com',undef],
    [76,'*!*@shared.example',undef],
    [77,'*!~uid123@*',undef],
) {
    $db->do('INSERT INTO CHANNEL_BAN(id_channel_ban,id_channel,mask,expires_at,active) VALUES(?,3,?,?,1)',undef,@$row);
}
my $ordinary = $bans->active_ban_for_join(3,'Alice!~user@edge.example');
is($ordinary->{id_channel_ban},71,'expired newest ban does not hide a live nickname match');
my $cloud = $bans->active_ban_for_join(3,'Bob!uid123@pool.irccloud.com');
is($cloud->{id_channel_ban},73,'old gateway rows cannot hide the exact UID');
is($bans->active_ban_for_join(3,'Bob!uid123@shared.example')->{id_channel_ban},73,
    'same UID on a different host ignores newer host bans');
is($bans->active_ban_for_join(3,'Bob!~uid123@shared.example')->{id_channel_ban},77,
    'tilde remains part of the stored ident');
is($bans->active_ban_for_join(3,'Bob!uid1234@pool.irccloud.com'),undef,'neighboring UID is unaffected');
is($bans->active_ban_for_join(3,'Bob!other@pool.irccloud.com'),undef,'no host fallback on a shared gateway');
is($bans->active_ban_for_join(4,'Alice!user@edge.example'),undef,'JOIN is channel scoped');

{
    package MB1704::Transport;
    sub is_connected { 1 }
    sub send_message {
        my ($self,@args) = @_;
        push @{$self->{sent}}, \@args;
        return $args[0] eq 'MODE' ? $self->{mode} : 1;
    }
    package MB1704::Logger;
    sub log { 1 }
}
for my $case (qw(nick uid failure cancelled replacement)) {
    my $irc = bless {sent=>[], mode=>Future->new}, 'MB1704::Transport';
    my $bot = {irc=>$irc, logger=>bless({},'MB1704::Logger')};
    my ($nick,$ban,$expected) = $case eq 'uid' ? ('Bob',$cloud,'*!uid123@*') : ('Alice',$ordinary,'Alice!*@*.example');
    Mediabot::ChannelCommands::enforce_join_ban($bot,'#room',$nick,$ban);
    my @wire = (['MODE',undef,'#room','+b',$expected]);
    is_deeply($irc->{sent},\@wire,"$case sends exact stored mask and waits");
    if ($case eq 'failure') { $irc->{mode}->fail('write failed') }
    elsif ($case eq 'cancelled') { $irc->{mode}->cancel }
    else {
        $bot->{irc} = bless {sent=>[]},'MB1704::Transport' if $case eq 'replacement';
        $irc->{mode}->done;
        push @wire,['KICK',undef,'#room',$nick,'Banned'] unless $case eq 'replacement';
    }
    is_deeply($irc->{sent},\@wire,"$case KICK requires a completed write on the same connection");
}
# MB1976: an outstanding JOIN ban can outlive the channel on the same socket.
require Mediabot::AI::ConversationRuntimeState;
for my $case (qw(replaced removed rejoin absent other kick_rejoin)) {
    no warnings 'redefine';
    my ($mode,$kick) = (Future->new,Future->new);
    my (@wire,@logs);
    local *MB1704::Transport::send_message = sub {
        push @wire,$_[1];
        return $_[1] eq 'MODE' ? $mode : $kick;
    };
    local *MB1704::Logger::log = sub { push @logs,$_[2] };
    my $state = Mediabot::AI::ConversationRuntimeState->new;
    $state->mark_connected;
    $state->mark_joined('#room') unless $case eq 'absent';
    $state->mark_joined('#other');
    my $bot = {irc=>bless({},'MB1704::Transport'), logger=>bless({},'MB1704::Logger'),
        channels=>{'#room'=>{}}, wit_runtime_state=>$state};
    Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','Alice',$ordinary);
    $mode->done if $case eq 'kick_rejoin';
    if ($case eq 'replaced') { $bot->{channels}{'#room'} = {} }
    elsif ($case eq 'removed') { delete $bot->{channels}{'#room'} }
    elsif ($case ne 'absent') {
        my $target = $case eq 'other' ? '#other' : '#room';
        $state->mark_left($target);
        $state->mark_joined($target);
    }
    $mode->done unless $mode->is_ready;
    $kick->done;
    my $expected = $case eq 'absent' ? [] : $case eq 'other' || $case eq 'kick_rejoin'
        ? [qw(MODE KICK)] : ['MODE'];
    is_deeply(\@wire,$expected,"$case JOIN enforcement stays on the original channel");
    is(scalar(grep { /MODE and KICK sent/ } @logs),$case eq 'other' ? 1 : 0,
        "$case only a current KICK reports success");
    ok(!$bot->{_join_kicks},"$case releases the pending JOIN");
}
# MB1960: unban while the earlier JOIN write still awaits completion.
{
    no warnings qw(once redefine);
    local *MB1704::Transport::message = sub { undef };
    my (@replies,@audit);
    local *Mediabot::ChannelCommands::_channelban_reply = sub { push @replies, $_[1] };
    local *Mediabot::ChannelCommands::logBot = sub { push @audit, $_[3] };
    # MB1962: change the selected row while MODE -b is outstanding.
    my %changes = (renewed => "expires_at='2027-01-01 00:00:00'",
        remasked => q{mask='*!*@TEST.example'}, raised => 'ban_level=125');
    for my $case (qw(success timed refused unchanged renewed remasked raised)) {
        @replies=();
        @audit=();
        my $removed = $case eq 'success' || $case eq 'timed';
        my $irc=bless {sent=>[],mode=>Future->new},'MB1704::Transport';
        my $bot={irc=>$irc,channel_ban=>$bans,logger=>bless({},'MB1704::Logger')};
        local *Mediabot::ChannelCommands::_channelban_prepare = sub {
            return ($bot,'Admin',undef,'#ROOM',3,100,[78]);
        };
        $db->do("INSERT INTO CHANNEL_BAN(id_channel_ban,id_channel,mask,ban_level,active) VALUES(78,3,'*!*\@test.example',75,1)");
        $db->do("UPDATE CHANNEL_BAN SET expires_at='2026-12-31 00:00:00' WHERE id_channel_ban=78")
            if $case eq 'timed' || $case eq 'renewed';
        my $ban=$bans->active_ban_for_join(3,'One!id@test.example');
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room',$_,$ban) for qw(One Two);
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','Alice',$ordinary);
        my $pending=$irc->{mode};
        $irc->{mode}=Future->new;
        Mediabot::ChannelCommands::channelUnban_ctx($irc);
        $db->do("UPDATE CHANNEL_BAN SET $changes{$case} WHERE id_channel_ban=78")
            if exists $changes{$case};
        $db->do(q{CREATE TRIGGER keep_ban BEFORE UPDATE ON CHANNEL_BAN
            WHEN OLD.id_channel_ban=78 BEGIN SELECT RAISE(IGNORE); END}) if $case eq 'unchanged';
        $case eq 'refused' ? $irc->{mode}->fail('refused') : $irc->{mode}->done;
        $db->do('DROP TRIGGER keep_ban') if $case eq 'unchanged';
        $pending->done;
        is($db->selectrow_array('SELECT active FROM CHANNEL_BAN WHERE id_channel_ban=78'),
            $removed ? 0 : 1,"$case unban persistence");
        is_deeply([sort map { $_->[3] } grep { $_->[0] eq 'KICK' } @{$irc->{sent}}],
            $removed ? ['Alice'] : [qw(Alice One Two)],"$case unban scopes pending kicks by ban ID");
        if (exists $changes{$case}) {
            like($replies[0],qr/MODE -b sent.*No active database row changed/,"$case reports the conflict");
            is_deeply(\@audit,[],"$case never records a successful unban");
        }
        $db->do('DELETE FROM CHANNEL_BAN WHERE id_channel_ban=78');
    }
    # MB1963: the old MODE completion must not affect a replacement session.
    for my $case (qw(done failed cancelled absent)) {
        @replies=();
        @audit=();
        my @logs;
        local *MB1704::Logger::log = sub { push @logs,$_[2] };
        my $old=bless {sent=>[],mode=>Future->new},'MB1704::Transport';
        my $live=bless {sent=>[],mode=>Future->new},'MB1704::Transport';
        my $bot={irc=>$old,channel_ban=>$bans,logger=>bless({},'MB1704::Logger')};
        local *Mediabot::ChannelCommands::_channelban_prepare = sub {
            return ($bot,'Admin',undef,'#room',3,100,[71]);
        };
        $db->do('SAVEPOINT old_unban');
        $db->do('UPDATE CHANNEL_BAN SET ban_level=75 WHERE id_channel_ban=71');
        Mediabot::ChannelCommands::channelUnban_ctx($old);
        $bot->{irc}=$live;
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','Alice',$ordinary);
        delete $bot->{irc} if $case eq 'absent';
        $old->{mode}->done if $case eq 'done' || $case eq 'absent';
        $old->{mode}->fail('write failed') if $case eq 'failed';
        $old->{mode}->cancel if $case eq 'cancelled';
        is_deeply(\@logs,['channelban: ignored stale unban result for #71'],
            "detached $case produces one local diagnostic");
        $bot->{irc}=$live if $case eq 'absent';
        $live->{mode}->done;
        is($db->selectrow_array('SELECT active FROM CHANNEL_BAN WHERE id_channel_ban=71'),
            1,"detached $case leaves SQL active");
        is_deeply([@replies,@audit],[],"detached $case sends no notice or success audit");
        is_deeply([map {$_->[0]} @{$live->{sent}}],[qw(MODE KICK)],"detached $case preserves new JOIN");
        $db->do('ROLLBACK TO old_unban');
        $db->do('RELEASE old_unban');
    }
    # MB1974: the connection survives a channel departure or replacement.
    for my $case (qw(rejoin replaced other absent_channel)) {
        @replies=();
        @audit=();
        my $irc=bless {sent=>[],mode=>Future->new},'MB1704::Transport';
        my $bot={irc=>$irc,channel_ban=>$bans,logger=>bless({},'MB1704::Logger')};
        $bot->{channels}{'#room'} = {};
        my $state = $bot->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
        $state->mark_connected;
        $state->mark_joined($_) for ('#room', '#other');
        local *Mediabot::ChannelCommands::_channelban_prepare = sub {
            return ($bot,'Admin',undef,'#room',3,100,[71]);
        };
        $db->do('SAVEPOINT old_unban');
        $db->do('UPDATE CHANNEL_BAN SET ban_level=75 WHERE id_channel_ban=71');
        $state->mark_left('#room') if $case eq 'absent_channel';
        Mediabot::ChannelCommands::channelUnban_ctx($irc);
        if ($case eq 'absent_channel') {
            is_deeply($irc->{sent}, [], 'no MODE without a live channel generation');
            like($replies[0], qr/membership unavailable/, 'operator sees the membership failure');
            is_deeply(\@audit, [], 'no successful audit for absent channel');
            $db->do('ROLLBACK TO old_unban');
            $db->do('RELEASE old_unban');
            next;
        }
        my $pending = $irc->{mode};
        $irc->{mode} = Future->new;
        if ($case eq 'replaced') {
            $bot->{channels}{'#room'} = {};
        } else {
            my $channel = $case eq 'other' ? '#other' : '#room';
            $state->mark_left($channel);
            $state->mark_joined($channel);
        }
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','Alice',$ordinary);
        $pending->done;
        $irc->{mode}->done;
        my $stale = $case ne 'other';
        is($db->selectrow_array('SELECT active FROM CHANNEL_BAN WHERE id_channel_ban=71'),
            $stale ? 1 : 0,"$case manual unban respects channel identity");
        is_deeply([scalar @replies,scalar @audit], $stale ? [0,0] : [1,1],
            "$case only current unban reports success");
        is_deeply([map {$_->[0]} @{$irc->{sent}}], $stale ? [qw(MODE MODE KICK)] : [qw(MODE MODE)],
            "$case manual unban scopes the subsequent JOIN");
        $db->do('ROLLBACK TO old_unban');
        $db->do('RELEASE old_unban');
    }
}
# A channel departure is local, a nick change or QUIT is network-wide.
for my $case (qw(part other quit rename spelling incoming self superseded)) {
    my $old = Future->new;
    my $irc = bless {sent=>[], mode=>$old}, 'MB1704::Transport';
    my $bot = {irc=>$irc, logger=>bless({},'MB1704::Logger')};
    Mediabot::ChannelCommands::enforce_join_ban($bot,'#Room','Alice',$ordinary);
    my %args = (part=>['#room','ALICE'], other=>['#other','Alice'], quit=>[undef,'alice'],
        rename=>[undef,'Alice','Other'], spelling=>[undef,'ALICE','alice'],
        incoming=>[undef,'Other','Alice'], self=>['#room',undef]);
    if ($case eq 'superseded') {
        $irc->{mode}=Future->new;
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','alice',$ordinary);
    } else {
        Mediabot::ChannelCommands::retire_join_kick($bot,@{$args{$case}});
    }
    $old->done;
    my @kicks = map { $_->[3] } grep { $_->[0] eq 'KICK' } @{$irc->{sent}};
    is_deeply(\@kicks, $case =~ /^(other|spelling)$/ ? ['Alice'] : [], "$case scopes delayed KICK");
    if ($case eq 'superseded') {
        $irc->{mode}->done;
        is_deeply($irc->{sent}[-1],['KICK',undef,'#room','alice','Banned'],'new write retains its own KICK');
    }
    ok(!exists $bot->{_join_kicks},"$case releases pending state");
}
$now = '2026-12-15 12:01:00';
is($bans->active_ban_for_join(3,'Alice!user@edge.example'),undef,'expiry boundary blocks reapplication');
my %expired = map { $_->{id_channel_ban} => $_->{mask} } $bans->expired_bans(1);
is_deeply([@expired{71,73}],['Alice!*@*.example','*!uid123@*'],'expiry gets the exact two MODE masks');

open my $fh,'<:encoding(UTF-8)','mediabot.pl' or die $!;
my $source=do {local $/;<$fh>};close $fh;
# MB1958: use the actual 005 handler while a ban write is outstanding.
{
    my ($numeric) = $source =~ /(^sub on_message_005 \{.*?^\})/ms;
    my $dispatch = eval q{
        package MB1958::Hooks;
        use Scalar::Util ();
        our $mediabot;
        sub log_debug_args {}
        sub _irc_message_args { @{$_[0]} }
    } . $numeric . q{ sub { $mediabot=shift; on_message_005(@_) } };
    die $@ unless $dispatch;
    no warnings 'once';
    local *MB1704::Transport::isupport = sub { $_[0]{mapping} };

    # MB1964: a live transport can cross network boundaries during -b.
    {
        no warnings 'redefine';
        local *MB1704::Transport::message = sub { undef };
        for my $case ([0,'NETWORK=Beta'], [0,'NETWORK=Beta','NETWORK=Alpha'],
                      [0,'-NETWORK'], [1,'NETWORK=ALPHA'], [1,'MODES=4'],
                      # MB1965: identity folding can change on the same connection.
                      [0,'CASEMAPPING=rfc1459'], [0,'-CASEMAPPING'],
                      [0,'CASEMAPPING=rfc1459','CASEMAPPING=ascii'],
                      [1,'CASEMAPPING=ASCII']) {
            my ($valid,@tokens)=@$case;
            my (@replies,@audit);
            my $alias = $tokens[-1] eq 'CASEMAPPING=rfc1459' || $tokens[-1] eq '-CASEMAPPING';
            my $irc=bless {sent=>[],mode=>Future->new},'MB1704::Transport';
            my $bot={irc=>$irc,channel_ban=>$bans,logger=>bless({},'MB1704::Logger')};
            local *Mediabot::ChannelCommands::_channelban_prepare = sub {
                return ($bot,'Admin',undef,'#[room]',3,100,[71]);
            };
            local *Mediabot::ChannelCommands::_channelban_reply = sub { push @replies,$_[1] };
            local *Mediabot::ChannelCommands::logBot = sub { push @audit,$_[3] };
            $db->do('SAVEPOINT network_unban');
            $db->do('UPDATE CHANNEL_BAN SET ban_level=75 WHERE id_channel_ban=71');
            $dispatch->($bot,$irc,['Guard','NETWORK=Alpha','CASEMAPPING=ascii'],{});
            Mediabot::ChannelCommands::channelUnban_ctx($irc);
            $dispatch->($bot,$irc,['Guard',$_],{}) for @tokens;
            my $old=$irc->{mode};
            $irc->{mode}=Future->new;
            Mediabot::ChannelCommands::enforce_join_ban($bot,$alias ? '#{room}' : '#[room]','Alice',$ordinary);
            $old->done;
            $irc->{mode}->done;
            is_deeply([$db->selectrow_array('SELECT active FROM CHANNEL_BAN WHERE id_channel_ban=71'),
                scalar @replies,scalar @audit,scalar grep { $_->[0] eq 'KICK' } @{$irc->{sent}}],
                $valid ? [0,1,1,0] : [1,0,0,1],"manual unban after @tokens");
            unless ($valid) {
                $irc->{mode}=Future->new;
                Mediabot::ChannelCommands::channelUnban_ctx($irc);
                $irc->{mode}->done;
                is_deeply(\@audit,['unban'],"fresh manual unban works after @tokens");
            }
            $db->do('ROLLBACK TO network_unban');
            $db->do('RELEASE network_unban');
        }
    }
    for my $case (
        ['rfc1459', 0, 'CASEMAPPING=ascii'],
        ['rfc1459', 0, 'CASEMAPPING=ascii', 'CASEMAPPING=rfc1459'],
        ['ascii', 0, '-CASEMAPPING'],
        ['rfc1459', 1, '-CASEMAPPING'],
        ['strict-rfc1459', 1, 'CASEMAPPING=STRICT-RFC1459', 'MODES=4'],
        ['ascii', 1, 'detached'],
    ) {
        my ($initial,$kick,@tokens)=@$case;
        my $irc=bless {mapping=>$initial,sent=>[],mode=>Future->new},'MB1704::Transport';
        my $bot={irc=>$irc,logger=>bless({},'MB1704::Logger')};
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','N[ck]',$ordinary);
        for my $token (@tokens) {
            my $source_irc=$token eq 'detached' ? bless({},'MB1704::Transport') : $irc;
            $dispatch->($bot,$source_irc,['Guard',$token eq 'detached' ? 'CASEMAPPING=rfc1459' : $token],{});
        }
        $irc->{mode}->done;
        is_deeply([map {$_->[0]} @{$irc->{sent}}],$kick ? [qw(MODE KICK)] : ['MODE'],
            "delayed JOIN ban from $initial after @tokens");
        next unless $tokens[-1] eq 'CASEMAPPING=ascii' || $tokens[-1] eq '-CASEMAPPING';
        $irc->{sent}=[];
        $irc->{mode}=Future->new;
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','N[ck]',$ordinary);
        Mediabot::ChannelCommands::retire_join_kick($bot,'#room','N{ck}');
        $irc->{mode}->done;
        is_deeply([map {$_->[0]} @{$irc->{sent}}],
            $tokens[-1] eq 'CASEMAPPING=ascii' ? [qw(MODE KICK)] : ['MODE'],
            "next JOIN uses the negotiated rule after @tokens");
    }
    {
        local *MB1704::Transport::get = sub { 'Alpha' };
        my $irc=bless {sent=>[],mode=>Future->new},'MB1704::Transport';
        my $bot={irc=>$irc,conf=>$irc,logger=>bless({},'MB1704::Logger')};
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','Alice',$ordinary);
        $dispatch->($bot,$irc,['Guard','NETWORK=ALPHA'],{});
        $irc->{mode}->done;
        is_deeply([map {$_->[0]} @{$irc->{sent}}],[qw(MODE KICK)],
            'first announcement matching the configured network preserves the kick');
    }
    # MB1959: an old write cannot authorize a kick on a different network.
    for my $case (
        [0,'NETWORK=Beta'], [0,'NETWORK=Beta','NETWORK=Alpha'],
        [0,'-NETWORK'], [1,'NETWORK=ALPHA'], [1,'detached'], [1,'MODES=4'],
    ) {
        my ($kick,@tokens)=@$case;
        my $irc=bless {sent=>[],mode=>Future->new},'MB1704::Transport';
        my $bot={irc=>$irc,logger=>bless({},'MB1704::Logger')};
        $dispatch->($bot,$irc,['Guard','NETWORK=Alpha'],{});
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','Alice',$ordinary);
        my $source_irc=$tokens[0] eq 'detached' ? bless({},'MB1704::Transport') : $irc;
        $dispatch->($bot,$source_irc,['Guard',$source_irc == $irc ? @tokens : 'NETWORK=Beta'],{});
        $irc->{mode}->done;
        is_deeply([map {$_->[0]} @{$irc->{sent}}],$kick ? [qw(MODE KICK)] : ['MODE'],
            "delayed JOIN ban after @tokens");
        $irc->{sent}=[];
        $irc->{mode}=Future->new;
        Mediabot::ChannelCommands::enforce_join_ban($bot,'#room','Alice',$ordinary);
        $irc->{mode}->done;
        is_deeply([map {$_->[0]} @{$irc->{sent}}],[qw(MODE KICK)],"fresh ban works after @tokens");
    }
}
my ($join) = $source =~ /(^sub on_message_JOIN \{.*?^\})/ms;
ok($join =~ /my \$raw_hostmask = "\$sNick!\$sIdent\\\@\$sHost";/
    && $join =~ /active_ban_for_join\(\$id_channel, \$raw_hostmask\)/
    && $join =~ /if \(\$@\).*?\$join_is_banned = 1;.*?enforce_join_ban\(.*?\$ban\).*?!\$join_is_banned/s
    && $join !~ /mask_from_hostmask/, 'JOIN checks raw identity and suppresses automatic op on failure or match');
# MB1765: older wildcard bans must not prevent an enforceable UID ban.
{
    my $insert = $db->prepare(q{INSERT INTO CHANNEL_BAN
        (id_channel_ban,id_channel,mask,expires_at,active) VALUES(?,65,?,?,1)});
    $insert->execute(101,'*!UID123@*',undef);
    $insert->execute(102,'*!uid456@*',$now);
    $insert->execute(103,'*!uid*@*',undef);
    $insert->execute(104,'*!*@pool.irccloud.com',undef);
    is($bans->active_ban_for_mask(65,'*!uid1234@*',1),undef,
        'legacy wildcard is not an exact duplicate');
    is($bans->active_ban_for_mask(65,'*!~uid123@*',1),undef,
        'unverified ident is distinct');
    is($bans->active_ban_for_mask(65,'*!uid123@*',1)->{id_channel_ban},101,
        'exact duplicate survives newer globs and case changes');
    is($bans->active_ban_for_mask(65,'*!uid456@*',1)->{id_channel_ban},102,
        'exact duplicate still reserved until expiry cleanup');
    my $live = $bans->live_op_masks(65);
    for my $ident (qw(uid123 uid1234 ~uid123 uid456)) {
        my $match = $bans->active_ban_for_join(65,"Alice!$ident\@pool.irccloud.com");
        is($match && $match->{id_channel_ban},$ident eq 'uid123' ? 101 : undef,
            "shared gateway JOIN isolates $ident");
        is($bans->permits_auto_op($live,'Alice',$ident,'pool.irccloud.com'),
            $ident eq 'uid123' ? 0 : 1,"same auto-op decision for $ident");
    }
}
# MB1789: exercise JOIN dispatch, SQLite lookup and native IRC serialization
# together. A marker after the JOINs bounds the negative wire assertions.
{
    package MB1789::IRC;
    use mro 'c3';
    our @ISA = ('Mediabot::IRC::Transport');
    sub is_connected { defined getpeername($_[0]->read_handle) }

    package MB1789::Fixture;
    sub get { 0 }
    sub get_id { 89 }
    sub gethChannelNicks { $_[0]{names} }
    sub sethChannelNicks { $_[0]{names} = $_[1] }
    sub getMessageNickIdentHost { Mediabot::getMessageNickIdentHost(@_) }
    sub handle_join { push @{$_[0]{eligible}}, $_[2] }
    sub logBotAction { push @{$_[0]{joined}}, $_[3] }
    sub observe_channel_event {}
    sub userOnJoin {}
    sub updateUserSeen {}

    package MB1789::Hooks;
    our $mediabot;
    sub log_debug_args {}
}
{
    require Mediabot::Mediabot;
    require Mediabot::IRC::Transport;
    require IO::Async::Loop;
    require IO::Async::Stream;
    require Socket;
    require Time::HiRes;
    my $handler = eval "package MB1789::Hooks; our \$mediabot;\n" . $join . q{ \&on_message_JOIN };
    die $@ unless $handler;
    no warnings qw(once redefine);
    local *Mediabot::UserCommands::deliverReminders = sub {};
    my $loop = IO::Async::Loop->new;
    socketpair(my $client,my $server,Socket::AF_UNIX(),Socket::SOCK_STREAM(),Socket::PF_UNSPEC()) or die $!;
    my @wire;
    my $peer = IO::Async::Stream->new(handle=>$server,on_read=>sub {
        my ($stream,$buffer)=@_;
        while ($$buffer =~ s/^(.*?)\r\n//) { push @wire,$1 }
        return 0;
    });
    my $irc = MB1789::IRC->new(handle=>$client,nick=>'Guard',on_message_JOIN=>$handler);
    $irc->_set_nick('Guard');
    $loop->add($peer);
    $loop->add($irc);
    my $observer = bless {eligible=>[]}, 'MB1789::Fixture';
    my $bot = bless {irc=>$irc, channel_ban=>$bans, fullop=>$observer,
        conf=>$observer, channels=>{'#room'=>$observer}, joined=>[], names=>{},
        logger=>bless({},'MB1704::Logger')}, 'MB1789::Fixture';
    local $MB1789::Hooks::mediabot = $bot;
    my $pump = sub {
        my ($ready)=@_;
        my $until=Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC())+5;
        until ($ready->()) {
            die "JOIN wire timeout\n" if Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) >= $until;
            $loop->loop_once(0.01);
        }
    };
    my $host='pool.irccloud.com';
    my $mask=$bans->mask_from_hostmask("Original!uid123\@$host");
    is($mask,'*!uid123@*','shared gateway produces an exact ident ban');
    my $insert=$db->prepare(q{INSERT INTO CHANNEL_BAN
        (id_channel_ban,id_channel,mask,expires_at,active) VALUES(?,89,?,?,1)});
    $insert->execute(201,$mask,'2026-12-15 12:02:00');
    $insert->execute(202,'*!*@pool.irccloud.com',undef);
    $insert->execute(203,'*!uid*@*',undef);
    $peer->write(":Neighbor!uid1234\@$host JOIN :#room\r\n"
        . ":Renamed!uid123\@$host JOIN :#room\r\n"
        . ":Other!~uid123\@$host JOIN :#room\r\n");
    $pump->(sub { @{$bot->{joined}} == 3 && @wire >= 2 });
    is_deeply(\@wire,['MODE #room +b *!uid123@*','KICK #room Renamed Banned'],
        'only the exact UID receives MODE then KICK, even under a new nick');
    is_deeply($observer->{eligible},[qw(Neighbor Other)],
        'neighboring and tilde idents alone reach Fullop');
    $now='2026-12-15 12:02:00';
    $peer->write(":Returned!uid123\@$host JOIN :#room\r\n");
    $pump->(sub { @{$bot->{joined}} == 4 });
    $irc->send_message('NOTICE',undef,'Guard','finished');
    $pump->(sub { grep { /^NOTICE Guard finished$/ } @wire });
    is_deeply($bot->{joined},[qw(Neighbor Renamed Other Returned)],'all four JOINs handled');
    is_deeply($observer->{eligible},[qw(Neighbor Other Returned)],'expiry restores Fullop eligibility');
    is_deeply([splice @wire,2],['NOTICE Guard finished'],'no gateway fallback after expiry');
    # MB1938: run membership automodes through the actual JOIN handler.
    require Mediabot::UserCommands;
    local *MB1789::Fixture::userOnJoin = \&Mediabot::UserCommands::userOnJoin;
    my @resolved;
    local *MB1789::Fixture::get_user_from_message = sub { push @resolved, $_[1]->prefix; $observer };
    local *MB1789::Fixture::id = sub { 42 };
    # Isolate membership data so a locked ban table cannot hide a stray +v.
    my $members=DBI->connect('dbi:SQLite:dbname=:memory:','','',{RaiseError=>1,PrintError=>0});
    local $bot->{dbh} = $members;
    $members->do('CREATE TABLE CHANNEL (id_channel INTEGER, name TEXT, notice TEXT)');
    $members->do('CREATE TABLE USER_CHANNEL (id_channel INTEGER, id_user INTEGER, automode TEXT, greet TEXT)');
    $members->do("INSERT INTO CHANNEL VALUES (89,'#room',NULL)");
    $members->do("INSERT INTO USER_CHANNEL VALUES (89,42,'OP',NULL)");
    $insert->execute(204,'Blocked!*@edge.example',undef);
    @wire=();
    my $check_join=sub {
        my ($nick)=@_;
        my $before=@{$bot->{joined}};
        $peer->write(":$nick!user\@edge.example JOIN :#room\r\n");
        $pump->(sub { @{$bot->{joined}} > $before });
        # The KICK follows completion of the asynchronous +b write.
        $pump->(sub { grep { /^KICK #room Blocked / } @wire }) if $nick eq 'Blocked';
        $irc->send_message('NOTICE',undef,'Guard','marker');
        $pump->(sub { grep { /^NOTICE Guard marker$/ } @wire });
        pop @wire;
        return [splice @wire];
    };
    is_deeply($check_join->('Blocked'),['MODE #room +b Blocked!*@edge.example','KICK #room Blocked Banned'],
        'active ban precedes any membership op');
    is_deeply($check_join->('Allowed'),['MODE #room +o Allowed'],'clear lookup retains membership op');
    $members->do("UPDATE USER_CHANNEL SET automode='VOICE'");
    is_deeply($check_join->('Voiced'),['MODE #room +v Voiced'],'clear lookup retains voice');
    {
        my $writer=DBI->connect($dsn,'','',{RaiseError=>1,PrintError=>0});
        $db->sqlite_busy_timeout(5);
        $writer->do('BEGIN EXCLUSIVE');
        my $result=$check_join->('Unknown');
        my $code=$db->err;
        $writer->do('ROLLBACK');
        is($code,5,'ban lookup encountered an actual SQLite lock');
        is_deeply($result,[],'unavailable ban lookup blocks voice without kicking');
        is_deeply($check_join->('Unknown'),['MODE #room +v Unknown'],'next JOIN retries after unlock');
    }
    is_deeply($observer->{eligible},[qw(Neighbor Other Returned Voiced Unknown)],'only clear JOINs without a membership op reach Fullop');
    is_deeply(\@resolved,['Allowed!user@edge.example','Voiced!user@edge.example','Unknown!user@edge.example'],
        'blocked and uncertain JOINs skip the entire welcome lookup');
    # MB1939: inspect actual IRC output when membership and Fullop overlap.
    require Mediabot::Fullop;
    my $enabled = 1;
    local $bot->{fullop} = Mediabot::Fullop->new(bot=>$bot, enabled_cb=>sub { $enabled });
    $members->do("UPDATE USER_CHANNEL SET automode='OP'");
    is_deeply($check_join->('Both'),['MODE #room +o Both'],'one op for overlapping JOIN policies');
    is_deeply($check_join->('Both'),['MODE #room +o Both'],'later JOIN by the same nick gets its own op');
    my $send = $irc->can('send_message');
    for my $case (qw(refused failed cancelled pending done)) {
        my $attempts = 0;
        my $write = Future->new;
        $write->fail('write failed') if $case eq 'failed';
        $write->cancel if $case eq 'cancelled';
        $write->done if $case eq 'done';
        local *MB1789::IRC::send_message = sub {
            if ($_[1] eq 'MODE' && $_[4] eq '+o' && ++$attempts == 1) {
                return $case eq 'refused' ? 0 : $write;
            }
            return $send->(@_);
        };
        my $fallback = $case ne 'done' && $case ne 'pending';
        is_deeply([$check_join->('Retry'), $attempts],
            $fallback ? [['MODE #room +o Retry'],2] : [[],1],"$case membership op fallback");
        $write->done if $case eq 'pending';
    }
    # MB1955: the transport may have accepted MODE before throwing.
    for my $mode (qw(OP VOICE)) {
        $members->do('UPDATE USER_CHANNEL SET automode=?',undef,$mode);
        my $nick="Uncertain$mode";
        my (@effects,@errors);
        local *MB1789::Fixture::updateUserSeen = sub { push @effects,'seen' };
        local *Mediabot::UserCommands::deliverReminders = sub { push @effects,'reminders' };
        local *MB1704::Logger::log = sub { push @errors,$_[2] if $_[1]==1 };
        local *MB1789::IRC::send_message = sub {
            my $sent = $send->(@_);
            die "private transport detail" if $_[1] eq 'MODE';
            return $sent;
        };
        my $flag = $mode eq 'OP' ? '+o' : '+v';
        is_deeply($check_join->($nick),["MODE #room $flag $nick"],"$mode exception avoids a Fullop retry");
        is_deeply(\@effects,[qw(seen reminders)],"$mode exception preserves presence and reminders");
        is($bot->{names}{'#room'}[-1],$nick,"$mode exception preserves channel membership");
        is_deeply(\@errors,['JOIN welcome failed'], "$mode exception logs one safe diagnostic");
    }
    $members->do("UPDATE USER_CHANNEL SET automode='OP'");
    # MB1956: a synchronous callback may replace the active transport.
    {
        local $observer->{nickname}='Old';
        local *MB1789::Fixture::prefix = sub { 'Old!user@edge.example' };
        local *MB1789::Fixture::is_connected = sub { 1 };
        my @effects;
        local *MB1789::Fixture::send_message = sub { push @effects,"new $_[4]"; 1 };
        local *MB1789::Fixture::updateUserSeen = sub { push @effects,'seen' };
        local *Mediabot::UserCommands::botNotice = sub { push @effects,'notice' };
        $members->do("UPDATE CHANNEL SET notice='welcome'");
        $members->do("UPDATE USER_CHANNEL SET automode='VOICE',greet='hello'");
        for my $stage (qw(observer mode greeting reminders)) {
            local $bot->{irc}=$irc;
            local $bot->{names}={};
            local $bot->{joined}=[];
            @effects=();
            my $swap=sub { $bot->{irc}=$observer if $_[0] eq $stage };
            local *MB1789::Fixture::observe_channel_event = sub { $swap->('observer') };
            local *MB1789::IRC::send_message = sub { push @effects,"old $_[4]"; $swap->('mode'); 1 };
            local *Mediabot::UserCommands::botPrivmsg = sub { push @effects,'greet'; $swap->('greeting') };
            local *Mediabot::UserCommands::deliverReminders = sub { push @effects,'reminders'; $swap->('reminders') };
            $handler->($irc,$observer,{target_name=>'#room'});
            my %expected=(observer=>[],mode=>['old +v'],greeting=>['old +v','greet'],
                reminders=>['old +v',qw(greet notice seen reminders)]);
            is_deeply(\@effects,$expected{$stage},"replacement during $stage ends old JOIN output");
            is_deeply([$bot->{names},$bot->{joined}],[{},[]],"replacement during $stage preserves new membership");
        }
        $members->do("UPDATE CHANNEL SET notice=NULL");
        $members->do("UPDATE USER_CHANNEL SET automode='OP',greet=NULL");
    }
    # MB1957: a delayed +b completion must not kick a new holder of the nick.
    {
        my $pending=Future->new;
        local *MB1789::IRC::send_message = sub {
            my $sent=$send->(@_);
            return $pending if $_[1] eq 'MODE' && $_[4] eq '+b';
            return $sent;
        };
        my $before=@{$bot->{joined}};
        $peer->write(":Blocked!user\@edge.example JOIN :#room\r\n"
            . ":blocked!other\@safe.example JOIN :#room\r\n");
        $pump->(sub { @{$bot->{joined}} >= $before+2 });
        $pending->done;
        $irc->send_message('NOTICE',undef,'Guard','boundary');
        $pump->(sub { grep { /^NOTICE Guard boundary$/ } @wire });
        pop @wire;
        is_deeply([splice @wire],['MODE #room +b Blocked!*@edge.example','MODE #room +o blocked'],
            'late ban confirmation cannot kick a replacement user');
    }
    # MB1941: hold the membership acknowledgement while NAMES finishes.
    {
        local $bot->{fullop}{channel_ban}=$bans;
        local $bot->{fullop}{channel_id_cb}=sub { 999 };
        my $pending=Future->new;
        my $held=0;
        local *MB1789::IRC::send_message = sub {
            my $sent=$send->(@_);
            return $pending if $_[1] eq 'MODE' && $_[4] eq '+o' && !$held++;
            return $sent;
        };
        my $barrier=sub {
            $irc->send_message('NOTICE',undef,'Guard','boundary');
            $pump->(sub { grep { /^NOTICE Guard boundary$/ } @wire });
            pop @wire;
            return [splice @wire];
        };
        is_deeply($check_join->('Joined'),['MODE #room +o Joined'],'membership op submitted once');
        $bot->{fullop}->sweep_channel('#ROOM','joined','Other');
        is_deeply($barrier->(),['MODE #ROOM +o Other'],'NAMES skips only the outstanding membership op');
        $pending->done;
        $bot->{fullop}->sweep_channel('#room','Joined');
        is_deeply($barrier->(),['MODE #room +o Joined'],'completion releases the nick for later sweeps');
    }
    $enabled = 0;
    is_deeply($check_join->('Member'),['MODE #room +o Member'],'membership still grants op alone');
    $enabled = 1;
    $members->do("UPDATE USER_CHANNEL SET automode='VOICE'");
    is_deeply($check_join->('Voice'),['MODE #room +v Voice','MODE #room +o Voice'],'voice remains independent of Fullop');
    $members->do("UPDATE USER_CHANNEL SET automode=NULL");
    is_deeply($check_join->('Open'),['MODE #room +o Open'],'Fullop alone still grants op');
    $irc->close_now;
    $peer->close_now;
    $loop->loop_once(0) for 1..3;
}
is_deeply(\@warnings,[],'no warnings from JOIN lookup and transport cases');
$db->disconnect;
done_testing;
