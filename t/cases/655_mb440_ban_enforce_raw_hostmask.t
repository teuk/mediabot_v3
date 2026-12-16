use strict;
use warnings;
use utf8;
use Test::More;
use DBI;
use Mediabot::ChannelBan;
use Mediabot::ChannelCommands ();
use Future ();

my @warnings;
local $SIG{__WARN__}=sub {push @warnings,@_};
my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',{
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
    active INTEGER,source TEXT)});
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
$now = '2026-12-15 12:01:00';
is($bans->active_ban_for_join(3,'Alice!user@edge.example'),undef,'expiry boundary blocks reapplication');
my %expired = map { $_->{id_channel_ban} => $_->{mask} } $bans->expired_bans(1);
is_deeply([@expired{71,73}],['Alice!*@*.example','*!uid123@*'],'expiry gets the exact two MODE masks');

open my $fh,'<:encoding(UTF-8)','mediabot.pl' or die $!;
my $source=do {local $/;<$fh>};close $fh;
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
is_deeply(\@warnings,[],'no warnings from JOIN lookup and transport cases');
$db->disconnect;
done_testing;
