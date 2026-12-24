use strict;
use warnings;
use utf8;
use Test::More;
use DBI;
use Mediabot::Mediabot;
use Mediabot::ChannelBan;
use Mediabot::Fullop ();
use Mediabot::ChannelCommands ();
use Mediabot::Channel;
use Mediabot::Partyline::Commands ();
use Future ();

{
    package MB1050::Log;
    sub log {push @{$_[0]{rows}}, $_[2]; 1}
    package MB1050::Metrics;
    sub inc {push @{$_[0]{events}}, $_[1]; 1}
    package MB1050::IRC;
    sub is_connected {die "connection state unavailable\n" if $_[0]{state_error}; $_[0]{connected}}
    sub nick_folded {'mediabot'}
    sub send_message {
        my ($self, @args) = @_;
        die "transport unavailable\n" if $self->{send_error};
        $self->{before_send}->() if $self->{before_send};
        push @{$self->{sent}}, \@args;
        return $self->{pending} if exists $self->{pending};
        return 1;
    }
    package MB1050::Bans;
    our @ISA = ('Mediabot::ChannelBan');
    sub mark_expired_batch {
        my ($self, $rows) = @_;
        die "write failed\n" if $self->{write_error};
        return 0 if $self->{zero_rows};
        return $self->SUPER::mark_expired_batch($rows);
    }
    sub mark_removed {
        my ($self, %args) = @_;
        return (0, 'database execute error') if $self->{write_error};
        return ('0E0', undef) if $self->{zero_rows};
        return $self->SUPER::mark_removed(%args);
    }
}

sub fixture_1423 {
    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '',
        {RaiseError => 1, PrintError => 0, AutoCommit => 1});
    $dbh->sqlite_create_function('NOW', 0, sub {'2026-10-31 23:00:00'});
    $dbh->do(q{CREATE TABLE CHANNEL_BAN(
        id_channel_ban INTEGER PRIMARY KEY, id_channel INTEGER, mask TEXT,
        ban_level INTEGER, reason TEXT, created_by INTEGER, created_by_nick TEXT,
        created_at TEXT, expires_at TEXT, active INTEGER, source TEXT,
        removed_by INTEGER, removed_by_nick TEXT, removed_at TEXT, remove_reason TEXT)});
    for my $row (
        [1, 10, '*!*one@host.example', '2026-10-31 22:59:00', 1],
        [2, 20, '*!*two@other.example', '2026-10-31 22:59:00', 1],
        [3, 10, '*!*future@host.example', '2026-11-01 01:00:00', 1],
        [4, 10, '*!*permanent@host.example', undef, 1],
        [5, 10, '*!*removed@host.example', '2026-10-31 22:59:00', 0]) {
        $dbh->do(q{INSERT INTO CHANNEL_BAN
            (id_channel_ban,id_channel,mask,expires_at,active,ban_level,source)
            VALUES(?,?,?,?,?,100,'irc')}, undef, @$row);
    }
    my $bot = bless {
        dbh => $dbh,
        logger => bless({rows => []}, 'MB1050::Log'),
        metrics => bless({events => []}, 'MB1050::Metrics'),
        irc => bless({connected => 1, sent => []}, 'MB1050::IRC'),
        channels => {
            '#one' => Mediabot::Channel->new({id => 10, name => '#one'}),
            '#two' => Mediabot::Channel->new({id => 20, name => '#two'}),
        },
        hChannelsNicks => {'#one' => ['alice'], '#two' => ['bob']},
    }, 'Mediabot';
    $bot->{channel_ban} = MB1050::Bans->new(dbh => $dbh, logger => $bot->{logger});
    return $bot;
}
sub active_1423 {
    return $_[0]{dbh}->selectcol_arrayref(
        'SELECT id_channel_ban FROM CHANNEL_BAN WHERE active=1 ORDER BY id_channel_ban');
}
sub release_1423 {
    my ($bot) = @_;
    $bot->{dbh}->disconnect;
    delete $bot->{channel_ban};
}

my @warnings;
local $SIG{__WARN__} = sub {push @warnings, @_};
# MB1961: hold the JOIN +b across automatic expiry.
for my $case (qw(immediate deferred failed cancelled retry mixed renewed)) {
    my $b=fixture_1423();
    $b->{hChannelsNicks}{'#one'}=['mediabot'];
    my $now='2026-10-31 22:58:00';
    $b->{dbh}->sqlite_create_function('NOW',0,sub { $now });
    my $pending=Future->new;
    {
        local $b->{irc}{pending}=$pending;
        for my $nick (qw(one future)) {
            my $ban=$b->{channel_ban}->active_ban_for_join(10,"$nick!$nick\@host.example");
            Mediabot::ChannelCommands::enforce_join_ban($b,'#one',$nick,$ban);
        }
    }
    $now='2026-10-31 23:00:00';
    my ($unban,$other)=(Future->new,Future->new);
    $b->{channel_ban}{write_error}=1 if $case eq 'retry';
    if ($case eq 'mixed') {
        $b->{hChannelsNicks}{'#two'}=['mediabot'];
        my @writes=($unban,$other);
        $b->{irc}{before_send}=sub { $b->{irc}{pending}=shift @writes };
    } elsif ($case ne 'immediate' && $case ne 'retry') {
        $b->{irc}{pending}=$unban;
    }
    $b->process_expired_channel_bans;
    delete @{$b->{irc}}{qw(before_send pending)};
    if ($case eq 'renewed') {
        $b->{dbh}->do("UPDATE CHANNEL_BAN SET expires_at='2026-11-02 00:00:00' WHERE id_channel_ban=1");
        my $new=$b->{channel_ban}->active_ban_for_join(10,'one!one@host.example');
        local $b->{irc}{pending}=$pending;
        Mediabot::ChannelCommands::enforce_join_ban($b,'#one','one',$new);
    }
    $unban->done if $case =~ /^(deferred|mixed|renewed)$/;
    $unban->fail('write failed') if $case eq 'failed';
    $unban->cancel if $case eq 'cancelled';
    $pending->done;
    my @kicks=sort map { $_->[3] } grep { $_->[0] eq 'KICK' } @{$b->{irc}{sent}};
    is_deeply(\@kicks,$case =~ /^(failed|cancelled|renewed)$/ ? [qw(future one)] : ['future'],
        "$case expiry suppresses only the kick covered by a successful -b");
    if ($case eq 'retry') {
        delete $b->{channel_ban}{write_error};
        is($b->process_expired_channel_bans,1,'SQL retry still retires the expired row');
        is(scalar(grep { $_->[3] eq '-b' } @{$b->{irc}{sent}}),1,'retry never repeats -b');
    }
    $other->fail('other channel unavailable') if $case eq 'mixed';
    is_deeply(active_1423($b),$case =~ /^(failed|cancelled|renewed)$/ ? [1,2,3,4] : [2,3,4],
        "$case expiry preserves SQL accounting");
    release_1423($b);
}
# MB1970: validate each MODE at completion, not when the whole page settles.
for my $case (qw(replaced identity rejoin channel_replaced unchanged)) {
    my $b = fixture_1423();
    $b->{hChannelsNicks}{'#one'} = $b->{hChannelsNicks}{'#two'} = ['mediabot'];
    my $state = $b->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
    $state->mark_connected;
    $state->mark_joined($_) for ('#one', '#two');
    my ($first, $second) = (Future->new, Future->new);
    my @writes = ($first, $second);
    my $irc = $b->{irc};
    $irc->{before_send} = sub { $irc->{pending} = shift @writes };
    $b->process_expired_channel_bans;
    delete @{$irc}{qw(before_send pending)};
    $first->done;
    $b->{irc} = bless {connected => 1, sent => []}, 'MB1050::IRC' if $case eq 'replaced';
    $b->{_ban_identity_epoch}++ if $case eq 'identity';
    if ($case eq 'rejoin') {
        $state->mark_left('#two');
        $state->mark_joined('#two');
    }
    $b->{channels}{'#two'} = Mediabot::Channel->new({id=>20,name=>'#two'}) if $case eq 'channel_replaced';
    $second->done;
    my $same = $case eq 'unchanged';
    is_deeply(active_1423($b), $same ? [3,4] : [2,3,4], "$case preserves only unconfirmed bans");
    is(scalar @{$b->{metrics}{events}}, $same ? 2 : 1, "$case counts current confirmations only");
    is($b->process_expired_channel_bans, 1, "$case retries the remaining ban") unless $same;
    release_1423($b);
}

{
    my $b = fixture_1423();
    $b->{hChannelsNicks}{'#one'} = $b->{hChannelsNicks}{'#two'} = ['mediabot'];
    my $irc = $b->{irc};
    $irc->{before_send} = sub { $b->{irc} = bless {connected => 1, sent => []}, 'MB1050::IRC' };
    is($b->process_expired_channel_bans, 0, 'replacement during synchronous MODE invalidates its result');
    delete $irc->{before_send};
    is_deeply([scalar @{$irc->{sent}}, scalar @{$b->{irc}{sent}}, active_1423($b)],
        [1,0,[1,2,3,4]], 'replacement stops the page without committing or forwarding MODE');
    release_1423($b);
}

# MB1969: a manual +b may still be pending when the expiry sweep removes it.
for my $case (qw(kb ban refused retry unrelated permanent)) {
    no warnings qw(once redefine);
    my $b=fixture_1423();
    $b->{hChannelsNicks}{'#one'}=['mediabot'];
    my (@effects,$plus,$minus);
    my $id=$case eq 'permanent' ? 4 : $case eq 'unrelated' ? 3 : 1;
    my $duration=$id == 4 ? 'perm' : $id == 3 ? '122m' : '1m';
    $b->{fullop}=bless {},'MB1969::Fullop';
    local *MB1969::Fullop::authorize_delegated_ban=sub { push @effects,'delegate' };
    local *MB1050::IRC::message=sub { undef };
    local *Mediabot::ChannelCommands::_channelban_prepare=sub {
        return ($b,'Admin',undef,'#one',10,100,['Alice',$duration,'75']);
    };
    local *Mediabot::ChannelCommands::_channelban_known_target_level=sub { return };
    local *Mediabot::ChannelCommands::_channelban_latest_hostmask_for_nick=sub { 'Alice!id@host.example' };
    local *Mediabot::ChannelCommands::_channelban_reply=sub { push @effects,'notice' };
    local *Mediabot::ChannelCommands::logBot=sub { push @effects,$_[3] };
    local *MB1050::Bans::add_ban=sub {
        my ($self,%args)=@_;
        $self->{dbh}->do('UPDATE CHANNEL_BAN SET mask=? WHERE id_channel_ban=?',undef,$args{mask},$id);
        return ($id,undef);
    };
    my $now='2026-10-31 22:58:00';
    $b->{dbh}->sqlite_create_function('NOW',0,sub { $now });
    $b->{irc}{pending}=$plus=Future->new;
    if ($case eq 'ban') { Mediabot::ChannelCommands::channelBan_ctx($b->{irc}) }
    else { Mediabot::ChannelCommands::channelKickBan_ctx($b->{irc}) }
    $now='2026-10-31 23:00:00';
    $b->{channel_ban}{write_error}=1 if $case eq 'retry';
    $b->{irc}{pending}=$minus=Future->new;
    $b->process_expired_channel_bans;
    delete $b->{irc}{pending};
    $case eq 'refused' ? $minus->fail('write failed') : $minus->done;
    $plus->done;
    my @wire=map { $_->[0] eq 'MODE' ? $_->[3] : $_->[0] } @{$b->{irc}{sent}};
    is_deeply([@wire,@effects],($case eq 'refused' || $id != 1)
        ? [qw(+b -b KICK delegate notice ban kickban)] : [qw(+b -b)],
        "$case late manual ban respects the expiry write");
    if ($case eq 'retry') {
        delete $b->{channel_ban}{write_error};
        is($b->process_expired_channel_bans,1,'SQL expiry can still complete on retry');
    }
    ok(!$b->{_pending_ban_writes},"$case releases completed manual writes");
    release_1423($b);
}

{
    my $b = fixture_1423();
    is($b->process_expired_channel_bans, 0, 'absence from both channels defers expiration');
    is_deeply(active_1423($b), [1,2,3,4], 'expired bans stay active in SQL until IRC removal can be sent');
    is_deeply($b->{irc}{sent}, [], 'absence never emits a MODE to an unjoined channel');
    is_deeply($b->{metrics}{events}, [], 'deferred bans do not increase the expiration counter');
    $b->{hChannelsNicks}{'#ONE'} = ['MeDiAbOt'];
    delete $b->{hChannelsNicks}{'#one'};
    my @active_at_send;
    $b->{irc}{before_send} = sub {push @active_at_send, active_1423($b)};
    is($b->process_expired_channel_bans, 1, 'the next tick retries the joined channel independently');
    is_deeply($b->{irc}{sent}, [['MODE',undef,'#one','-b','*!*one@host.example']],
        'retry sends the exact original mask to the original channel');
    is_deeply(\@active_at_send, [[1,2,3,4]], 'SQL is changed only after the IRC dispatch');
    is_deeply(active_1423($b), [2,3,4], 'other-channel, permanent and future bans are preserved');
    my $removed = $b->{dbh}->selectrow_arrayref(q{SELECT removed_by_nick,remove_reason,removed_at
        FROM CHANNEL_BAN WHERE id_channel_ban=1});
    is_deeply($removed, ['system','expired','2026-10-31 23:00:00'], 'normal removal audit fields are retained');
    $b->{hChannelsNicks}{'#two'} = ['mediabot'];
    is($b->process_expired_channel_bans, 1, 'a later join recovers the second pending expiration');
    is($b->process_expired_channel_bans, 0, 'a completed expiration is not repeated');
    is_deeply($b->{metrics}{events}, [('mediabot_channel_bans_expired_total') x 2],
        'exactly the two completed removals are counted');
    release_1423($b);
}
for my $state (qw(disconnected state_error)) {
    my $b = fixture_1423();
    $b->{hChannelsNicks} = {'#one' => ['mediabot'], '#two' => ['mediabot']};
    $b->{irc}{connected} = 0 if $state eq 'disconnected';
    $b->{irc}{state_error} = 1 if $state eq 'state_error';
    is($b->process_expired_channel_bans, 0, "$state refuses expiration despite a stale nick list");
    is_deeply([$b->{irc}{sent}, active_1423($b), $b->{metrics}{events}],
        [[],[1,2,3,4],[]], "$state preserves IRC, SQL and counters");
    delete $b->{irc}{state_error}; $b->{irc}{connected} = 1;
    is($b->process_expired_channel_bans, 2, "$state recovers on the next connected tick");
    release_1423($b);
}
for my $failure (qw(send_error write_error zero_rows)) {
    my $b = fixture_1423();
    $b->{hChannelsNicks}{'#one'} = ['mediabot'];
    my $owner = $failure eq 'send_error' ? $b->{irc} : $b->{channel_ban};
    $owner->{$failure} = 1;
    is($b->process_expired_channel_bans, 0, "$failure cannot report a completed expiration");
    is_deeply([active_1423($b), $b->{metrics}{events}], [[1,2,3,4],[]],
        "$failure preserves pending bans and success counters");
    delete $owner->{$failure};
    is($b->process_expired_channel_bans, 1, "$failure is retried after recovery");
    release_1423($b);
}
{
    my $b = fixture_1423();
    delete $b->{channels}{'#one'};
    $b->{hChannelsNicks}{'#two'} = ['mediabot'];
    is($b->process_expired_channel_bans, 1, 'one unknown channel does not prevent other expirations');
    is_deeply(active_1423($b), [1,3,4], 'the unknown-channel ban remains pending');
    release_1423($b);
}
{
    package MB1699::Stream;
    sub write { push @{$_[0]{lines}}, $_[1]; 1 }
    package MB1699::Interrupted;
    sub prepare { $_[0] }
    sub execute { 1 }
    sub fetchrow_hashref { return {id_channel=>10,name=>'#one',id_channel_ban=>1,mask=>'*!*one@host.example'} }
    sub err { 1 }
    sub finish { ++$_[0]{finished}; 1 }
}
sub party_1699 {
    my $b=fixture_1423();
    my $db=$b->{dbh};
    $db->do('CREATE TABLE CHANNEL(id_channel INTEGER PRIMARY KEY,name TEXT COLLATE NOCASE)');
    $db->do("INSERT INTO CHANNEL VALUES (10,'#one'),(20,'#two')");
    $db->do('CREATE TABLE USER_LEVEL(id_user_level INTEGER PRIMARY KEY,level INTEGER)');
    $db->do('INSERT INTO USER_LEVEL VALUES (1,1)');
    $db->do('CREATE TABLE USER(id_user INTEGER PRIMARY KEY,nickname TEXT,id_user_level INTEGER)');
    $db->do("INSERT INTO USER VALUES (7,'Operator',1)");
    my $session={authenticated=>1,level=>1,login=>'Operator',id_user=>7};
    my $party={bot=>$b,users=>{4=>$session},_stat_cache=>{old=>1}};
    my $out=bless {lines=>[]},'MB1699::Stream';
    my $run=sub { Mediabot::Partyline::Commands::_cmd_unban($party,$out,4,'#one',$_[0]) };
    return ($b,$party,$out,$run);
}
for my $target ('1','*!*one@host.example') {
    my ($b,$party,$out,$run)=party_1699();
    $b->{irc}{pending}=Future->new;
    $run->($target);
    is_deeply($b->{irc}{sent},[['MODE',undef,'#one','-b','*!*one@host.example']],
        "$target sends the stored mask once");
    is_deeply(active_1423($b),[1,2,3,4],'pending local write leaves the record active');
    $b->{irc}{pending}->done;
    is_deeply(active_1423($b),[2,3,4],'confirmed write changes only the selected active record');
    is_deeply($b->{dbh}->selectrow_arrayref('SELECT removed_by,removed_by_nick FROM CHANNEL_BAN WHERE id_channel_ban=1'),
        [7,'Operator'],'real mark_removed records the Partyline actor');
    like($out->{lines}[-1],qr/marked inactive/,'confirmed update is acknowledged');
    ok(!exists $party->{_stat_cache},'successful removal invalidates statistics');
    release_1423($b);
}
for my $case (qw(other_channel inactive wrong_role demoted disconnected interrupted send_error failed_future zero_rows write_error)) {
    my ($b,$party,$out,$run)=party_1699();
    my $target=$case eq 'other_channel' ? 2 : $case eq 'inactive' ? 5 : 1;
    $party->{users}{4}{level}=2 if $case eq 'wrong_role';
    $b->{dbh}->do('UPDATE USER_LEVEL SET level=2') if $case eq 'demoted';
    $b->{irc}{connected}=0 if $case eq 'disconnected';
    $b->{irc}{send_error}=1 if $case eq 'send_error';
    $b->{irc}{pending}=Future->new if $case eq 'failed_future';
    $b->{channel_ban}{$case}=1 if $case eq 'zero_rows' || $case eq 'write_error';
    if ($case eq 'interrupted') {
        local $b->{dbh}=bless {},'MB1699::Interrupted';
        $run->($target);
        is($b->{dbh}{finished},1,'failed fetch closes statement');
    } else {
        $run->($target);
    }
    $b->{irc}{pending}->fail('write failed') if $case eq 'failed_future';
    my $sent=$case =~ /^(?:zero_rows|write_error|failed_future)$/ ? 1 : 0;
    is(scalar @{$b->{irc}{sent}},$sent,"$case dispatch count");
    is_deeply(active_1423($b),[1,2,3,4],"$case leaves records unchanged");
    is(scalar @{$out->{lines}},1,"$case has one response");
    unlike($out->{lines}[0],qr/marked inactive/,"$case has no success acknowledgement");
    like($out->{lines}[0],qr/No active database row changed/,'zero affected rows reported') if $case eq 'zero_rows';
    like($out->{lines}[0],qr/update unconfirmed/,'uncertain update reported') if $case eq 'write_error';
    release_1423($b);
}
{
    package MB1700::DB;
    sub prepare {
        my ($db,$sql)=@_;
        push @{$db->{queries}},$sql;
        return undef if $db->{fault} eq 'prepare';
        die 'private diagnostic' if $db->{fault} eq 'prepare_die';
        return bless {db=>$db,seen=>0},'MB1700::Statement';
    }
    package MB1700::Statement;
    sub execute {
        my ($s)=@_;
        die 'private diagnostic' if $s->{db}{fault} eq 'execute_die';
        return $s->{db}{fault} ne 'execute';
    }
    sub fetchrow_hashref {
        my ($s)=@_;
        my $fault=$s->{db}{fault};
        if ($fault eq 'fetch' || ($s->{seen} && $fault eq 'late')) {
            $s->{err}=1;
            return undef;
        }
        return {id_channel_ban=>1,id_channel=>10,mask=>'*!*one@host.example'} unless $s->{seen}++;
        die 'private diagnostic' if $fault eq 'fetch_die';
        return undef;
    }
    sub err { $_[0]{err} }
    sub finish {
        my ($s)=@_;
        ++$s->{db}{finished};
        $s->{err}=0;
        die 'private diagnostic' if $s->{db}{fault} eq 'finish_die';
        return 1;
    }
    package MB1700::Context;
    sub bot { $_[0]{bot} }
    sub nick { 'Operator' }
}
for my $fault (qw(prepare prepare_die execute execute_die fetch late fetch_die finish_die)) {
    my $b=fixture_1423();
    $b->{hChannelsNicks}{'#one'}=['mediabot'];
    my $fake=bless {fault=>$fault,queries=>[],finished=>0},'MB1700::DB';
    my $stream=bless {lines=>[]},'MB1699::Stream';
    my @notices;
    {
        local $b->{channel_ban}{dbh}=$fake;
        is($b->process_expired_channel_bans,0,"$fault aborts expiry");
        is_deeply($b->{irc}{sent},[],"$fault sends no MODE from a partial batch");
        is_deeply($b->{metrics}{events},[],"$fault never counts a removal");
        Mediabot::Partyline::Commands::_cmd_bans({bot=>$b},$stream,4,'#one');
        no warnings qw(redefine once);
        local *Mediabot::ChannelCommands::_channelban_prepare=sub {($b,'Operator',undef,'#one',10,500,[])};
        local *Mediabot::ChannelCommands::botNotice=sub {push @notices,$_[2]};
        Mediabot::ChannelCommands::channelBans_ctx(bless({bot=>$b},'MB1700::Context'));
        is_deeply([$b->{channel_ban}->list_active_bans(10,11)],[],"$fault legacy list discards partial rows");
        is_deeply([$b->{channel_ban}->expired_bans],[],"$fault legacy expiry discards partial rows");
    }
    is_deeply($stream->{lines},["Active ban list unavailable for #one.\r\n"],"$fault Partyline reports unavailable");
    is_deeply(\@notices,['Active ban list unavailable for #one.'],"$fault IRC reports unavailable privately");
    is($fake->{finished},$fault =~ /^prepare/ ? 0 : 5,"$fault cleans each prepared statement once");
    like($fake->{queries}[1],qr/LIMIT 11/,"$fault list keeps overflow probe");
    is_deeply(active_1423($b),[1,2,3,4],"$fault changes no records");
    is($b->process_expired_channel_bans,1,"$fault next tick recovers");
    release_1423($b);
}
{
    my $b=fixture_1423();
    my $stream=bless {lines=>[]},'MB1699::Stream';
    $b->{dbh}->do('UPDATE CHANNEL_BAN SET active=0');
    Mediabot::Partyline::Commands::_cmd_bans({bot=>$b},$stream,4,'#one');
    is_deeply($stream->{lines},["No active bans on #one.\r\n"],'confirmed empty list stays distinct from a failed read');
    release_1423($b);
}
{
    package MB1701::Context;
    our @ISA = ('MB1700::Context');
    sub message { undef }
    package MB1701::User;
    sub nickname { 'Operator' }
    sub id { 12 }
}
for my $case (qw(missing ambiguous interrupted low disconnected throw false failed cancelled
                 zero db_error db_die multiple deferred)) {
    my $b = fixture_1423();
    my $mask = '*!*one@host.example';
    my $selector = $case eq 'missing' ? 99 : $mask;
    my $level = $case eq 'low' ? 75 : 100;
    my (@notices, @audit);
    no warnings qw(redefine once);
    local *Mediabot::ChannelCommands::_channelban_prepare = sub {
        return ($b, 'Operator', bless({}, 'MB1701::User'), '#one', 10, $level, [$selector]);
    };
    local *Mediabot::ChannelCommands::botNotice = sub { push @notices, $_[2] };
    local *Mediabot::ChannelCommands::logBot = sub { push @audit, $_[3] };
    $b->{dbh}->do('UPDATE CHANNEL_BAN SET mask=? WHERE id_channel_ban=3', undef, $mask)
        if $case eq 'ambiguous';
    $b->{irc}{connected} = 0 if $case eq 'disconnected';
    $b->{irc}{send_error} = 1 if $case eq 'throw';
    $b->{irc}{pending} = 0 if $case eq 'false';
    $b->{channel_ban}{zero_rows} = 1 if $case eq 'zero';
    $b->{channel_ban}{write_error} = 1 if $case eq 'db_error';
    my $future;
    $b->{irc}{pending} = $future = Future->new if $case =~ /^(failed|cancelled|deferred)$/;
    {
        local $b->{channel_ban}{dbh} = $case eq 'interrupted'
            ? bless({fault=>'late',queries=>[]}, 'MB1700::DB') : $b->{dbh};
        my $original = \&MB1050::Bans::mark_removed;
        local *MB1050::Bans::mark_removed = sub {
            die "private diagnostic\n" if $case eq 'db_die';
            return (2, undef) if $case eq 'multiple';
            goto &$original;
        };
        Mediabot::ChannelCommands::channelUnban_ctx(bless({bot=>$b}, 'MB1701::Context'));
        if (defined $future) {
            is_deeply(active_1423($b), [1,2,3,4], "$case keeps SQL active while pending");
            is_deeply([@notices,@audit], [], "$case waits before reporting");
            $future->fail('write failed') if $case eq 'failed';
            $future->cancel if $case eq 'cancelled';
            $future->done if $case eq 'deferred';
        }
    }
    my $success = $case eq 'deferred';
    my $no_send = $case =~ /^(missing|ambiguous|interrupted|low|disconnected|throw)$/;
    is_deeply($b->{irc}{sent}, $no_send ? [] : [['MODE',undef,'#one','-b',$mask]],
        "$case sends at most one scoped MODE");
    is_deeply(active_1423($b), $success ? [2,3,4] : [1,2,3,4], "$case database outcome");
    is_deeply(\@audit, $success ? ['unban'] : [], "$case audit requires a confirmed update");
    is(scalar @notices, 1, "$case reports once");
    my %expected = (
        missing => qr/No active ban found/, ambiguous => qr/Specify a ban ID/,
        interrupted => qr/lookup unavailable/, low => qr/below this ban level/,
        disconnected => qr/IRC unavailable/, zero => qr/No active database row changed/,
        deferred => qr/MODE -b sent .*Ban #1 marked inactive/,
    );
    like($notices[0], $expected{$case} // ($case =~ /^(db_|multiple)/ ?
        qr/Database update unconfirmed/ : qr/IRC write failed/), "$case accurate private status");
    release_1423($b);
}
{
    package MB1705::IRC;
    our @ISA = ('MB1050::IRC');
    sub nick { 'mediabot' }
    sub isupport { 'ascii' }
    package MB1705::Bans;
    our @ISA = ('MB1050::Bans');
    sub add_ban {
        my ($self,%args) = @_;
        push @{$self->{inserted}}, \%args;
        return ('0E0',undef) if $self->{invalid_id};
        $self->{dbh}->do('INSERT INTO CHANNEL_BAN(id_channel_ban,id_channel,mask,active) VALUES(9,?,?,1)',
            undef,@args{qw(id_channel mask)});
        die "lost insert acknowledgement\n" if $self->{lost_ack};
        return (9,undef);
    }
}
for my $case (qw(uid lost_ack stale wrong_link wrong_nick wrong_recipient replaced token revoked
                 no_uid missing end disconnect failed_whois bad_id pending failed_mode
                 correction_error closed_stream)) {
    my ($b,$party,$out) = party_1699();
    $b->{partyline} = $party;
    $party->{streams}{4} = $out;
    my $irc = bless $b->{irc}, 'MB1705::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1705::Bans';
    $b->{WHOIS_VARS} = {nick=>'Other',sub=>'mbWhereis'};
    $irc->{send_error} = 1 if $case eq 'failed_whois';
    my $start = sub { Mediabot::Partyline::Commands::_cmd_ban($party,$out,4,'#one','Visitor','10m','fixture') };
    $start->();
    my @args = ('mediabot','Visitor','uid987','pool.irccloud.com');
    my $reply = sub { Mediabot::Partyline::Commands::ban_whois_reply($b,@_) };
    $b->{_partyline_ban}{deadline} = 0 if $case eq 'stale';
    $party->{users}{4} = {%{$party->{users}{4}}} if $case eq 'replaced';
    $party->{users}{4}{pending_whois_token}++ if $case eq 'token';
    $b->{dbh}->do('UPDATE USER_LEVEL SET level=2') if $case eq 'revoked';
    $args[0] = 'OtherBot' if $case eq 'wrong_recipient';
    $args[1] = 'SomeoneElse' if $case eq 'wrong_nick';
    $args[2] = 'other' if $case eq 'no_uid';
    $cb->{invalid_id} = 1 if $case eq 'bad_id';
    $cb->{lost_ack} = 1 if $case eq 'lost_ack';
    $cb->{write_error} = 1 if $case eq 'correction_error';
    $reply->($irc,401,@args) if $case eq 'missing';
    $reply->($irc,318,@args) if $case eq 'end';
    Mediabot::Partyline::Commands::expire_ban_whois($b,0) if $case eq 'disconnect';
    my $link = $case eq 'wrong_link' ? bless({connected=>1},'MB1705::IRC') : $irc;
    my $async = $case =~ /^(pending|failed_mode|correction_error|closed_stream)$/;
    $irc->{pending} = Future->new if $async;
    $reply->($link,311,@args) for 1..2;
    if ($case eq 'stale') {
        $start->();
        ok(!$b->{_partyline_ban},'timed out nick cannot be reused until WHOIS ends');
        $reply->($irc,318,@args);
        $start->();
        ok($b->{_partyline_ban},'new lookup accepted after terminal numeric');
    }
    if ($async) {
        is(scalar @{$out->{lines}},1,"$case no premature MODE confirmation");
        delete $party->{streams}{4} if $case eq 'closed_stream';
        if ($case eq 'pending') { $irc->{pending}->done }
        else { $irc->{pending}->fail('write failed') }
    }
    my $sent = $case eq 'uid' || $async;
    my @modes = grep { $_->[0] eq 'MODE' } @{$irc->{sent}};
    is_deeply(\@modes,$sent ? [['MODE',undef,'#one','+b','*!uid987@*']] : [],"$case one scoped MODE or none");
    is_deeply(active_1423($b), $case =~ /^(uid|lost_ack|pending|correction_error)$/ ?
        [1,2,3,4,9] : [1,2,3,4],"$case correct durable result");
    is_deeply($b->{WHOIS_VARS},{nick=>'Other',sub=>'mbWhereis'},"$case independent WHOIS untouched");
    if ($case eq 'lost_ack') {
        is(scalar @{$cb->{inserted}},1,'duplicate 311 after lost acknowledgement never retries INSERT');
        like($out->{lines}[-1],qr/storage unconfirmed/,'ambiguous commit prompts a check, not a success notice');
    }
    if ($sent) {
        is_deeply([@{$cb->{inserted}[0]}{qw(actor_level channel_name)}],[1,'#one'],
            "$case passes the original role and channel for write-time validation");
        is_deeply([@{$cb->{inserted}[0]}{qw(id_channel mask created_by expires_seconds)}],
            [10,'*!uid987@*',7,600],"$case uses exact UID, actor and SQL duration");
    }
    like($out->{lines}[-1],qr/MODE \+b sent/, "$case confirms write") if $case eq 'uid' || $case eq 'pending';
    like($out->{lines}[-1],qr/correction unconfirmed/,'failed correction is explicit') if $case eq 'correction_error';
    is(scalar @{$out->{lines}},1,'no reply after stream replacement') if $case eq 'closed_stream';
    delete $b->{partyline};
    release_1423($b);
}
{
    package MB1706::IRC;
    our @ISA = ('MB1050::IRC');
    sub send_message {
        my ($self, @args) = @_;
        push @{$self->{sent}}, \@args;
        my $command = $args[0];
        die "write interrupted\n" if ($self->{throws} // '') eq $command;
        return exists $self->{$command} ? $self->{$command} : 1;
    }
    package MB1706::Bans;
    our @ISA = ('MB1705::Bans');
    sub add_ban {
        my ($self, %args) = @_;
        return (undef, 'an active ban already exists') if $self->{duplicate};
        return $self->SUPER::add_ban(%args);
    }
}
for my $case (qw(success false exception failure cancelled zero db_error kick_error kick_fail
                 reset rejoin replaced offline existing expired shared invalid_id)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb,
        channel_id_cb=>sub {10}, announce_cb=>sub {1});
    my $prefix = 'Visitor!uid987@pool.irccloud.com';
    $irc->{connected} = 0 if $case eq 'offline';
    $cb->{zero_rows} = 1 if $case eq 'zero';
    $cb->{write_error} = 1 if $case eq 'db_error';
    $cb->{invalid_id} = 1 if $case eq 'invalid_id';
    if ($case =~ /^(existing|expired|shared)$/) {
        $cb->{duplicate} = 1;
        $b->{dbh}->do('UPDATE CHANNEL_BAN SET mask=? WHERE id_channel_ban=?', undef,
            $case eq 'shared' ? '*!*@pool.irccloud.com' : '*!uid987@*', $case eq 'expired' ? 1 : 3);
    }
    my $pending = $case =~ /^(success|failure|cancelled|zero|db_error|reset|rejoin|replaced|existing)$/;
    $irc->{MODE} = Future->new if $pending;
    $irc->{MODE} = 0 if $case eq 'false';
    $irc->{throws} = 'MODE' if $case eq 'exception';
    $irc->{throws} = 'KICK' if $case eq 'kick_error';
    $irc->{KICK} = Future->new if $case eq 'success' || $case eq 'kick_fail';
    my $result = {sanctioned=>0};
    $guard->_sanction('#one', $prefix, $result);
    if ($pending) {
        if ($case eq 'failure') {
            $cb->{duplicate} = 1;
            is($guard->_sanction('#one', $prefix),0,'overlap cannot reissue a pending ban');
        }
        is_deeply($irc->{sent},[['MODE',undef,'#one','+b','*!uid987@*']],"$case waits on exact UID ban");
        is_deeply($b->{metrics}{events},[],"$case no premature sanction counter");
        $guard->reset_connection if $case eq 'reset';
        if ($case eq 'rejoin') {
            $guard->reset_channel('#one');
            $guard->_state_for('#one');
        }
        $b->{irc} = bless {connected=>1,sent=>[]},'MB1706::IRC' if $case eq 'replaced';
        if ($case eq 'cancelled') { $irc->{MODE}->cancel }
        elsif ($case =~ /^(failure|zero|db_error|existing)$/) { $irc->{MODE}->fail('write failed') }
        else { $irc->{MODE}->done }
    }
    if (exists $irc->{KICK}) {
        is($result->{sanctioned},0,"$case no success while KICK pending");
        if ($case eq 'success') { $irc->{KICK}->done } else { $irc->{KICK}->fail('kick failed') }
    }
    my $fallback = $case =~ /^(shared|expired|invalid_id)$/;
    my @commands = $case eq 'offline' ? () : $fallback ? ('KICK')
        : $case =~ /^(success|kick_fail|kick_error)$/ ? ('MODE','KICK') : ('MODE');
    is_deeply([map {$_->[0]} @{$irc->{sent}}],\@commands,"$case exact command order");
    is_deeply($b->{irc}{sent},[],'replacement receives nothing') if $case eq 'replaced';
    my $kept = $case =~ /^(success|kick_fail|kick_error|reset|rejoin|replaced|zero|db_error)$/;
    is_deeply(active_1423($b),$kept ? [1,2,3,4,9] : [1,2,3,4],"$case preserves unrelated records");
    is_deeply($b->{metrics}{events},$case eq 'success' ? ['mediabot_fullop_sanctions_total'] : [],
        "$case counts only a complete kickban");
    is_deeply($result,{sanctioned=>($case eq 'success' ? 1 : 0)},"$case settled result");
    like(join(' ',@{$b->{logger}{rows}}),qr/correction unconfirmed/,"$case explicit correction failure")
        if $case eq 'zero' || $case eq 'db_error';
    release_1423($b);
}
# MB2002: wall-clock adjustments must not stretch a one-shot approval.
for my $case (qw(default rollback partial invalid boundary expired)) {
    my $actor = 'Relay!service@relay.example';
    my $mask = '*!uid123@*';
    my $now = 100;
    require Time::HiRes;
    no warnings qw(once redefine);
    local *Time::HiRes::clock_gettime = sub { $now };
    my $guard = Mediabot::Fullop->new(enabled_cb=>sub {1}, delegated_service_masks=>[$actor],
        ($case eq 'default' ? () : (now_cb=>sub { $now })));
    my $arm = sub { $guard->authorize_delegated_ban(channel=>'#one',mask=>$mask) };
    my $consume = sub {
        $guard->_consume_delegated_ban('#one',$actor,
            {sign=>'+',mode=>'b',category=>'A',arg=>$_[0] // $mask});
    };
    ok($arm->(),"$case arms a fresh delegation");
    if ($case eq 'partial' || $case eq 'invalid') {
        $now = $case eq 'invalid' ? undef : 104;
        $consume->('*!uid987@*');
    }
    $now = $case eq 'rollback' ? 99 : $case eq 'partial' || $case eq 'invalid' ? 101
        : $case eq 'boundary' ? 105 : 105.001;
    is($consume->(),$case eq 'boundary' ? 1 : 0,"$case enforces the original time window");
    $now = 106;
    ok($arm->() && $consume->() && !$consume->(),"$case permits fresh one-shot approval");
}
# MB2001: a callback can arm the next relay reply in the same clock tick.
for my $case (qw(policy privilege clock mixed)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $actor = 'Relay!service@relay.example';
    my ($mask,$early) = ('*!uid123@*','*!uid987@*');
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, now_cb=>sub {100},
        privileged_cb=>sub {0}, delegated_service_masks=>[$actor]);
    my $mixed = $case eq 'mixed';
    $guard->authorize_delegated_ban(channel=>'#one',mask=>$early) if $mixed;
    my $arm = sub {
        local $guard->{enabled_cb} = sub {1};
        local $guard->{now_cb} = sub {100};
        $guard->authorize_delegated_ban(channel=>'#one',mask=>$mask);
    };
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    my %event = (channel=>'#one',prefix=>$actor,mode_string=>'+b',mode_args=>[$mask]);
    my $result;
    {
        local $guard->{enabled_cb} = sub { $arm->() if $case eq 'policy'; 1 };
        local $guard->{privileged_cb} = sub { $arm->() if $case eq 'privilege' || $mixed; 0 };
        local $guard->{now_cb} = sub { $arm->() if $case eq 'clock'; 100 };
        $result = $mixed ? $guard->handle_mode(%event,mode_string=>'+bb',mode_args=>[$early,$mask])
            : $guard->handle_mode(%event);
    }
    is_deeply([$result->{delegated},$result->{corrected}],[$mixed ? 1 : 0,1],
        "$case honors only authorizations present at MODE entry");
    is_deeply($irc->{sent},[['MODE',undef,'#one','-b',$mask]],"$case corrects the earlier event");
    is($guard->handle_mode(%event)->{delegated},1,"$case reserves the token for a later event");
    is($guard->handle_mode(%event)->{delegated},0,"$case cannot replay the token");
    release_1423($b);
}
# MB2000: an accepted relay +b is part of the same MODE sequence.
{
    my $actor = 'Relay!service@relay.example';
    my ($mask,$other) = ('*!uid123@*','*!uid1234@*');
    for my $case (
        ['-b+b', [$mask,$mask], []],
        ['-bb+b', [$mask,$other,$mask], [['+b',$other]]],
        ['-b+bm', [$mask,$mask], [['-m']]],
        ['-b+bo-o', [$mask,$mask,'Alice','ALICE'], [['+o','ALICE']]],
        ['+b-b', [$mask,$mask], [['+b',$mask]]],
        ['-b+b-b', [$mask,$mask,$mask], [['+b',$mask]]],
        ['-b+b', [$other,$mask], [['+b',$other]]],
    ) {
        my ($modes,$args,$expected) = @$case;
        my $b = fixture_1423();
        my $irc = bless $b->{irc}, 'MB1706::IRC';
        my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1},
            privileged_cb=>sub {0}, delegated_service_masks=>[$actor]);
        $guard->authorize_delegated_ban(channel=>'#one',mask=>$mask);
        my $sanctions = 0;
        no warnings 'redefine';
        local *Mediabot::Fullop::_sanction = sub { ++$sanctions };
        my $result = $guard->handle_mode(channel=>'#one',prefix=>$actor,
            mode_string=>$modes,mode_args=>$args);
        is_deeply([map { [@{$_}[3..$#$_]] } @{$irc->{sent}}],$expected,
            "$modes repairs only outstanding relay changes");
        is_deeply([$result->{corrected},$result->{delegated},$sanctions],
            [scalar @$expected,1,1],"$modes keeps delegation and sanction accounting separate");
        is_deeply($b->{metrics}{events},['mediabot_fullop_delegated_bans_total',
            ('mediabot_fullop_corrections_total') x scalar @$expected],"$modes reports only sent repairs");
        ok($guard->_state_for('#one')->{list}{b}{$mask},"$modes retains the authorized ban");
        is_deeply($guard->{pending_delegated_bans},[],"$modes consumes the token once");
        release_1423($b);
    }
}
# MB1999: one final status per PREFIX mode and folded nickname.
for my $case (
    ['-o+o', ['[Alice','{alice'], []],
    ['-oo', ['[Alice','{alice'], [['+o','{alice']]],
    ['-oo+o', ['[Alice','Bob','{alice'], [['+o','Bob']]],
    ['-o+o-o', ['[Alice','{alice','[ALICE'], [['+o','[ALICE']]],
    ['+o-o', ['[Alice','{alice'], [['+o','{alice']]],
    ['-o+o', ['[Alice','{alice'], [['+o','[Alice']], 'ascii'],
    ['+q-q', ['[Alice','{alice'], []],
    ['-q+q', ['[Alice','{alice'], []],
    ['+qq', ['[Alice','{alice'], [['-q','{alice']]],
    ['+q-q', ['[Alice','{alice'], [['+q','{alice']], 'known'],
    ['-o+q-q', ['[Alice','{alice','[Alice'], [['+o','[Alice']]],
) {
    my ($modes,$args,$expected,$option) = @$case;
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, privileged_cb=>sub {0});
    $guard->update_isupport('PREFIX=(qov)~@+');
    $guard->update_isupport('CASEMAPPING=ascii') if ($option // '') eq 'ascii';
    $guard->remember_channel_modes('#one','+q','[Alice') if ($option // '') eq 'known';
    my $sanctions = 0;
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { ++$sanctions };
    my $result = $guard->handle_mode(channel=>'#one',prefix=>'Actor!u@host',
        mode_string=>$modes,mode_args=>$args);
    is_deeply([map { [@{$_}[3..$#$_]] } @{$irc->{sent}}],$expected,"$modes repairs only final status");
    is_deeply([$result->{corrected},scalar @{$b->{metrics}{events}},$sanctions],
        [scalar @$expected,scalar @$expected,1],"$modes counts repairs and preserves sanctions");
    release_1423($b);
}
{
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, privileged_cb=>sub {0});
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    my $pending = $irc->{MODE} = Future->new;
    my %args = (channel=>'#one',prefix=>'Actor!u@host');
    my $result = $guard->handle_mode(%args,mode_string=>'+o-o',mode_args=>['Alice','ALICE']);
    my $state = $guard->_state_for('#one');
    ok(!$state->{status}{o}{alice},'intermediate +o cannot confirm a pending grant');
    $pending->fail('write refused');
    ok(!$state->{status}{o}{alice},'failed repair leaves no invented operator');
    is($result->{corrected},0,'failed repair receives no credit');
    $guard->handle_mode(%args,mode_string=>'-o+o',mode_args=>['Alice','ALICE']);
    is($state->{status}{o}{alice},'ALICE','final +o records the observed spelling');
    is(scalar @{$irc->{sent}},1,'final +o needs no duplicate repair');
    release_1423($b);
}
# MB1998: intermediate keys and limits never become restoration values.
for my $case (
    ['+k-k', [qw(temp temp)], []],
    ['+l-l', [20], []],
    ['+kk', [qw(temp final)], [['-k','final']]],
    ['+ll', [20,30], [['-l']]],
    ['-k+k', [qw(old final)], [['-k','final'],['+k','old']]],
    ['-k+k', [qw(old old)], []],
    ['-k+k-k', [qw(* temp temp)], []],
    ['+kk', [qw(temp old)], [], 1],
    ['+ll', [20,10], [], 1],
    ['+k-k', [qw(temp temp)], [['+k','old']], 1],
    ['+l-l', [20], [['+l','10']], 1],
    ['+klkl', [qw(temp 20 final 30)], [['-k','final'],['+k','old'],['-l'],['+l','10']], 1],
) {
    my ($modes,$args,$expected,$known) = @$case;
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, privileged_cb=>sub {0});
    $guard->remember_channel_modes('#one','+kl','old','10') if $known;
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    my $result = $guard->handle_mode(channel=>'#one',prefix=>'Actor!u@host',
        mode_string=>$modes,mode_args=>$args);
    is_deeply([map { [@{$_}[3..$#$_]] } @{$irc->{sent}}],$expected,"$modes repairs only final parameters");
    is($result->{corrected},scalar @$expected,"$modes counts only necessary writes");
    release_1423($b);
}
{
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, privileged_cb=>sub {0});
    $guard->remember_channel_modes('#one','+k','old');
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    my $pending = $irc->{MODE} = Future->new;
    my $result = $guard->handle_mode(channel=>'#one',prefix=>'Actor!u@host',
        mode_string=>'+kk',mode_args=>['temp','final']);
    is_deeply($irc->{sent},[['MODE',undef,'#one','-k','final']],'only final key removal in flight');
    $guard->remember_channel_modes('#one','+k','newer');
    $pending->done;
    is(scalar @{$irc->{sent}},1,'newer 324 cancels restoration');
    is($guard->_prior_scalar_arg('#one','k'),'newer','late completion preserves new key');
    ok(!$result->{corrected} && !$result->{corrections_pending},'superseded sequence settles without credit');
    release_1423($b);
}
# MB1997: undo the net flag/list change, not each intermediate toggle.
for my $case (
    ['+m-m', [], []],
    ['-m+m', [], []],
    ['+mm-m+i', [], [['-i']]],
    ['+b-b', ['A','A'], []],
    ['-b+b', ['A','A'], []],
    ['+bb-b', ['A','B','A'], [['-b','B']]],
    ['+b-b+b', ['A','A','A'], [['-b','A']]],
    ['+m-m', [], [['+m']], 1],
    ['+b-b', ['A','A'], [['+b','A']], 1],
) {
    my ($modes,$args,$expected,$known) = @$case;
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, privileged_cb=>sub {0});
    $guard->remember_channel_modes('#one','+mb','A') if $known;
    my $sanctions = 0;
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { ++$sanctions };
    my $result = $guard->handle_mode(channel=>'#one',prefix=>'Actor!u@host',
        mode_string=>$modes,mode_args=>$args);
    is_deeply([map { [@{$_}[3..$#$_]] } @{$irc->{sent}}],$expected,"$modes repairs only net changes");
    is_deeply([$result->{corrected},scalar @{$b->{metrics}{events}},$sanctions],
        [scalar @$expected,scalar @$expected,1],"$modes counts repairs and preserves sanction policy");
    release_1423($b);
}
{
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, privileged_cb=>sub {0});
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    my $pending = $irc->{MODE} = Future->new;
    my %args = (channel=>'#one',prefix=>'Actor!u@host');
    my $old = $guard->handle_mode(%args,mode_string=>'+m');
    $guard->handle_mode(%args,mode_string=>'+m-m');
    $pending->done;
    is(scalar @{$irc->{sent}},1,'net zero sends no additional writes');
    is($old->{corrected},0,'net zero still supersedes an earlier pending repair');
    release_1423($b);
}
# MB1996: nested MODE and 324 observations can precede a later repair.
for my $case (qw(policy between snapshot other neighbor trusted)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1});
    my $state = $guard->_state_for('#one');
    my $nested = sub {
        local $guard->{privileged_cb} = sub { 1 };
        return $guard->remember_channel_modes('#ONE','+n') if $case eq 'snapshot';
        $guard->handle_mode(channel=>$case eq 'other' ? '#two' : '#ONE',
            prefix=>'Admin!u@host', mode_string=>'-o',
            mode_args=>[$case eq 'neighbor' ? 'Other' : '{visitor']);
    };
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    local *MB1706::IRC::send_message = sub {
        my ($self,@args) = @_;
        push @{$self->{sent}},\@args;
        $nested->() if $case eq 'between' && $args[-1] eq 'Bob';
        return 1;
    };
    local $guard->{privileged_cb} = sub {
        $nested->() unless $case eq 'between';
        return $case eq 'trusted';
    };
    my $trusted = $case eq 'trusted';
    my $result = $guard->handle_mode(channel=>'#one',prefix=>'Actor!u@host',
        mode_string=>$trusted ? '+oo' : '-oo+m',mode_args=>['Bob','[Visitor']);
    my $visitor = $case =~ /^(other|neighbor|snapshot)$/;
    my @expected = $trusted ? () : ('Bob', ($visitor ? ('[Visitor') : ()),
        ($case eq 'snapshot' ? () : ('-m')));
    is_deeply([map { $_->[-1] } @{$irc->{sent}}],\@expected,"$case skips superseded writes");
    is($result->{corrected},scalar @expected,"$case counts only live corrections");
    is_deeply($state->{status}{o},$visitor ? {bob=>'Bob','{visitor'=>'[Visitor'} : {bob=>'Bob'},
        "$case preserves newer status and unrelated targets");
    release_1423($b);
}
{
    my $b = fixture_1423();
    my $actor = 'Relay!service@relay.example';
    my $mask = '*!uid123@*';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, delegated_service_masks=>[$actor]);
    my $state = $guard->_state_for('#one');
    $guard->authorize_delegated_ban(channel=>'#one',mask=>$mask);
    local $guard->{privileged_cb} = sub {
        local $guard->{privileged_cb} = sub { 1 };
        $guard->handle_mode(channel=>'#one',prefix=>'Admin!u@host',mode_string=>'-b',mode_args=>[$mask]);
        return 0;
    };
    my $result = $guard->handle_mode(channel=>'#one',prefix=>$actor,mode_string=>'+b',mode_args=>[$mask]);
    is($result->{delegated},1,'superseded relay event consumes its authorization');
    ok(!$state->{list}{b}{$mask},'older delegated ban cannot revive a removed mask');
    release_1423($b);
}
# MB1994: a repair of -o belongs to the member who lost the status.
for my $case (qw(policy between part quit rename reuse other neighbor)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1});
    my $later = Future->new;
    my $depart = sub { $guard->forget_op_candidate('#ONE','{visitor') };
    my $sent = $irc->{sent};
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    local *MB1706::IRC::send_message = sub {
        my ($self,@args) = @_;
        push @$sent,\@args;
        $depart->() if $case eq 'between' && $args[-1] eq 'Bob';
        return $args[-1] eq 'Bob' ? 1 : $later;
    };
    local $guard->{privileged_cb} = sub { $depart->() if $case eq 'policy'; 0 };
    my $result = $guard->handle_mode(channel=>'#one',prefix=>'Actor!ident@host.example',
        mode_string=>'-oo',mode_args=>['Bob','[Visitor']);
    if ($case eq 'rename') {
        $guard->handle_nick('{visitor','NewNick');
    } elsif ($case eq 'reuse') {
        $guard->handle_nick('Another','{visitor');
    } elsif ($case ne 'policy' && $case ne 'between') {
        my $channel = $case eq 'quit' ? undef : $case eq 'other' ? '#two' : '#one';
        $guard->forget_op_candidate($channel,$case eq 'neighbor' ? 'Other' : '{visitor');
    }
    $later->done;
    my $valid = $case eq 'other' || $case eq 'neighbor';
    is_deeply([map { $_->[-1] } @$sent],$case =~ /^(policy|between)$/ ? ['Bob'] : ['Bob','[Visitor'],
        "$case dispatches only live repairs");
    my $state = $guard->_state_for('#one');
    is_deeply($state->{status}{o},$valid ? {bob=>'Bob','{visitor'=>'[Visitor'} : {bob=>'Bob'},
        "$case keeps only current status evidence");
    is_deeply([$result->{corrected},scalar @{$b->{metrics}{events}}],$valid ? [2,2] : [1,1],
        "$case counts only current repairs");
    ok(!$result->{corrections_pending} && !$state->{pending_corrections},"$case settles every repair");
    release_1423($b);
}
for my $rank (0,1) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $guard = Mediabot::Fullop->new(bot=>$b, enabled_cb=>sub {1}, privileged_cb=>sub {0});
    $guard->update_isupport($rank ? 'PREFIX=(qov)~@+' : 'CHANMODES=bqeI,k,l,imnpst');
    my $later = $irc->{MODE} = Future->new;
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub { 0 };
    my $result = $guard->handle_mode(channel=>'#one',prefix=>'Actor!ident@host.example',
        mode_string=>'+q',mode_args=>['Visitor']);
    $guard->forget_op_candidate('#one','Visitor');
    $later->done;
    is($result->{corrected},$rank ? 0 : 1,$rank ? 'discard stale owner repair' : 'preserve quiet list repair');
    release_1423($b);
}
# MB2011: a busy retry must not bypass a pending MODE with a fallback KICK.
for my $case (qw(success failed cancelled reused neighbor changed reload)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb, announce_cb=>sub { 1 });
    my $insert = $cb->can('add_ban');
    my $calls = 0;
    no warnings 'redefine';
    local *MB1706::Bans::add_ban = sub {
        return (undef,'database busy') if ++$calls > 1;
        goto &$insert;
    };
    my $mode = $irc->{MODE} = Future->new;
    my $prefix = '[Visitor!uid987@pool.irccloud.com';
    $guard->_sanction('#one',$prefix);
    $guard->forget_op_candidate('#ONE','{visitor') if $case eq 'reused';
    $b->{channels}{'#one'} = Mediabot::Channel->new({id=>10,name=>'#one'}) if $case eq 'reload';
    my $next = $case eq 'neighbor' ? 'Other!uid987@pool.irccloud.com'
        : $case eq 'changed' ? '{visitor!uid988@pool.irccloud.com' : '{visitor!uid987@pool.irccloud.com';
    $guard->_sanction('#one',$next);
    my $same = $case =~ /^(success|failed|cancelled)$/;
    is($calls,$same ? 1 : 2,"$case skips storage only for an identical pending sanction");
    is_deeply([map { $_->[0] } @{$irc->{sent}}],$same ? ['MODE'] : [qw(MODE KICK)],
        "$case never falls back for an identical pending MODE");
    if ($case eq 'failed') { $mode->fail('write refused') }
    elsif ($case eq 'cancelled') { $mode->cancel }
    else { $mode->done }
    if ($same) {
        is_deeply([map { $_->[0] } @{$irc->{sent}}],$case eq 'success' ? [qw(MODE KICK)] : ['MODE'],
            "$case lets the original write decide whether to kick");
        is_deeply(active_1423($b),$case eq 'success' ? [1,2,3,4,9] : [1,2,3,4],
            "$case preserves database rollback");
        $guard->_sanction('#one',$prefix);
        is($calls,2,"$case releases the storage guard for a fresh attempt");
    }
    release_1423($b);
}
# MB2016: a delayed MODE failure must not retire a different mask at the same ID.
for my $case (qw(unchanged changed case_only cancelled)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb, announce_cb=>sub { 1 });
    my $mode = $irc->{MODE} = Future->new;
    $guard->_sanction('#one','Visitor!uid987@pool.irccloud.com');
    my $same = $case eq 'unchanged';
    my $mask = $case eq 'case_only' ? '*!UID987@*' : '*!uid988@*';
    $b->{dbh}->do('UPDATE CHANNEL_BAN SET mask=? WHERE id_channel_ban=9',undef,$mask) unless $same;
    $case eq 'cancelled' ? $mode->cancel : $mode->fail('write refused');
    is_deeply(active_1423($b),$same ? [1,2,3,4] : [1,2,3,4,9],
        "$case only rolls back the original mask");
    is($b->{dbh}->selectrow_array('SELECT removed_by_nick FROM CHANNEL_BAN WHERE id_channel_ban=9'),
        $same ? 'Mediabot +Fullop' : undef,"$case preserves unrelated removal metadata");
    like(join(' ',@{$b->{logger}{rows}}),$same ? qr/new row marked inactive/ : qr/correction unconfirmed/,
        "$case reports only confirmed rollback");
    release_1423($b);
}
# MB2015: a failed MODE still owns its row during the rollback callback.
for my $case (qw(before after busy cancelled exception shared)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb, announce_cb=>sub { 1 });
    my $mode = $irc->{MODE} = Future->new;
    my $result = {sanctioned=>0};
    $guard->_sanction('#one','[Visitor!uid987@pool.irccloud.com',$result);
    $irc->{MODE} = 1;
    $cb->{duplicate} = 1;
    my $insert = $cb->can('add_ban');
    my $remove = $cb->can('mark_removed');
    my $calls = 0;
    no warnings qw(redefine once);
    local *MB1706::Bans::add_ban = sub {
        ++$calls;
        return (undef,'database busy') if $case eq 'busy';
        goto &$insert;
    };
    local *MB1706::Bans::mark_removed = sub {
        my @rows;
        @rows = $remove->(@_) if $case eq 'after';
        my $nick = $case eq 'shared' ? 'Other' : '{visitor';
        $guard->_sanction('#one',$nick.'!uid987@pool.irccloud.com');
        die "rollback unavailable" if $case eq 'exception';
        return @rows if $case eq 'after';
        goto &$remove;
    };
    $case eq 'cancelled' ? $mode->cancel : $mode->fail('write refused');
    is($calls,$case eq 'shared' ? 1 : 0,"$case avoids duplicate storage during rollback");
    is_deeply([map { $_->[0] } @{$irc->{sent}}],['MODE'],"$case never replays the retiring rule");
    is_deeply(active_1423($b),$case eq 'exception' ? [1,2,3,4,9] : [1,2,3,4],
        "$case preserves the actual rollback outcome");
    is_deeply($result,{sanctioned=>0},"$case settles the original failure");
    my $before = $calls;
    $guard->_sanction('#one','{visitor!uid987@pool.irccloud.com');
    is($calls,$before + 1,"$case permits storage after rollback returns");
    release_1423($b);
}
# MB2014: storage callbacks can re-enter before a ban row is confirmed.
for my $case (qw(insert lookup exception failed changed reused)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb, announce_cb=>sub { 1 });
    my $insert = $cb->can('add_ban');
    my $lookup = $cb->can('active_ban_for_join');
    my $calls = 0;
    my $alias = '{visitor!uid987@pool.irccloud.com';
    if ($case eq 'lookup') {
        $cb->{duplicate} = 1;
        $b->{dbh}->do('UPDATE CHANNEL_BAN SET mask=? WHERE id_channel_ban=3',undef,'*!uid987@*');
    }
    no warnings qw(redefine once);
    local *MB1706::Bans::add_ban = sub {
        return (undef,'database busy') if ++$calls > 1;
        $guard->forget_op_candidate('#one','{visitor') if $case eq 'reused';
        $guard->_sanction('#one',$case eq 'changed' ? '{visitor!uid988@pool.irccloud.com' : $alias)
            unless $case eq 'lookup';
        die "storage unavailable" if $case eq 'exception';
        goto &$insert;
    };
    local *MB1706::Bans::active_ban_for_join = sub {
        $guard->_sanction('#one',$alias);
        goto &$lookup;
    };
    $irc->{MODE} = 0 if $case eq 'failed';
    $irc->{KICK} = Future->new if $case eq 'changed';
    $guard->_sanction('#one','[Visitor!uid987@pool.irccloud.com');
    my $distinct = $case eq 'changed' || $case eq 'reused';
    $irc->{KICK}->done if $case eq 'changed';
    is($calls,$distinct ? 2 : 1,"$case isolates storage by membership and mask");
    my @expected = $case eq 'exception' ? ('KICK') : $case eq 'failed' ? ('MODE')
        : $distinct ? qw(KICK MODE) : qw(MODE KICK);
    is_deeply([map { $_->[0] } @{$irc->{sent}}],\@expected,"$case keeps the original dispatch order");
    is_deeply(active_1423($b),$case =~ /^(lookup|failed|exception)$/ ? [1,2,3,4] : [1,2,3,4,9],
        "$case preserves stored rules and rollback");
    my $before = $calls;
    $guard->_sanction('#one',$alias);
    is($calls,$before + 1,"$case releases the guard for a later attempt");
    release_1423($b);
}
# MB2010: the warning itself may trigger another sanction before MODE.
for my $case (qw(pending nested delayed failed busy busy_failed fallback neighbor)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $fallback = $case eq 'fallback' || $case eq 'neighbor';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb,
        channel_id_cb=>sub { $fallback ? 0 : 10 });
    # MB2013: a second storage attempt inside the warning can be busy.
    my $calls = 0;
    my $insert = $cb->can('add_ban');
    no warnings 'redefine';
    local *MB1706::Bans::add_ban = sub {
        return (undef,'database busy') if ++$calls > 1 && $case =~ /^busy/;
        goto &$insert;
    };
    my $warnings = 0;
    my $alias = '{visitor!uid987@pool.irccloud.com';
    $guard->{announce_cb} = sub {
        return if ++$warnings > 1 || $case eq 'pending';
        $cb->{duplicate} = 1;
        $guard->_sanction('#one',$case eq 'neighbor' ? 'Other!u@host' : $alias);
    };
    $irc->{MODE} = Future->new if $case eq 'pending' || $case eq 'delayed';
    $irc->{MODE} = 0 if $case eq 'failed' || $case eq 'busy_failed';
    my $result = {sanctioned=>0};
    $guard->_sanction('#one','[Visitor!uid987@pool.irccloud.com',$result);
    if ($case eq 'pending') {
        $cb->{duplicate} = 1;
        $guard->_sanction('#one',$alias);
        $irc->{MODE}->done;
    }
    if ($case eq 'delayed') {
        ok($result->{sanction_pending},'original writer owns the pending MODE');
        $irc->{MODE}->fail('write refused');
    }
    my $failed = $case eq 'failed' || $case eq 'delayed' || $case eq 'busy_failed';
    is($calls,1,"$case uses one storage attempt for the managed sanction") unless $fallback;
    is($warnings,$case eq 'neighbor' ? 2 : 1,"$case warns once per sanction");
    my @expected = $case eq 'neighbor' ? qw(KICK KICK) : $fallback ? ('KICK')
        : $failed ? ('MODE') : qw(MODE KICK);
    is_deeply([map { $_->[0] } @{$irc->{sent}}],\@expected,"$case keeps one dispatch per target");
    is_deeply(active_1423($b),$fallback || $failed ? [1,2,3,4] : [1,2,3,4,9],
        "$case leaves rollback with the original writer");
    is(scalar @{$b->{metrics}{events}},$fallback || $failed ? 0 : 1,
        "$case counts only the original successful sanction");
    delete $guard->{announce_cb};
    release_1423($b);
}
for my $case (qw(reused changed exception)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb);
    my ($calls,$warnings) = (0,0);
    my $insert = $cb->can('add_ban');
    no warnings 'redefine';
    local *MB1706::Bans::add_ban = sub { ++$calls; goto &$insert };
    my $prefix = 'Visitor!uid987@pool.irccloud.com';
    $guard->{announce_cb} = sub {
        return if ++$warnings > 1;
        $cb->{duplicate} = 1;
        die "warning unavailable\n" if $case eq 'exception';
        $guard->forget_op_candidate('#one','Visitor') if $case eq 'reused';
        $guard->_sanction('#one',$case eq 'changed' ? 'Visitor!uid988@pool.irccloud.com' : $prefix);
    };
    $guard->_sanction('#one',$prefix);
    $guard->_sanction('#one',$prefix) if $case eq 'exception';
    is($calls,2,"$case permits a distinct or later storage attempt");
    ok(!keys %{$guard->_state_for('#one')->{announcing}},"$case releases warning guards");
    delete $guard->{announce_cb};
    release_1423($b);
}
# MB2009: the MODE may be complete while its KICK is still pending.
for my $case (qw(success failed cancelled fallback reuse neighbor changed)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $fallback = $case eq 'fallback';
    my $warnings = 0;
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb,
        channel_id_cb=>sub { $fallback ? 0 : 10 }, announce_cb=>sub { ++$warnings });
    # MB2012: count storage calls even when the wire output is identical.
    my ($adds,$reads) = (0,0);
    my $insert = $cb->can('add_ban');
    my $lookup = $cb->can('active_ban_for_join');
    no warnings qw(redefine once);
    local *MB1706::Bans::add_ban = sub { ++$adds; goto &$insert };
    local *MB1706::Bans::active_ban_for_join = sub { ++$reads; goto &$lookup };
    my $first = $irc->{KICK} = Future->new;
    my $prefix = '[Visitor!uid987@pool.irccloud.com';
    $guard->_sanction('#one',$prefix);
    $cb->{duplicate} = 1;
    my $second = $irc->{KICK} = Future->new;
    $guard->forget_op_candidate('#ONE','{visitor') if $case eq 'reuse';
    my $next = $case eq 'neighbor' ? 'Other!uid987@pool.irccloud.com'
        : $case eq 'changed' ? '{visitor!uid988@pool.irccloud.com' : '{visitor!uid987@pool.irccloud.com';
    $guard->_sanction('#one',$next);
    my $independent = $case eq 'reuse' || $case eq 'neighbor';
    my $distinct = $independent || $case eq 'changed';
    is_deeply([$adds,$reads],$fallback ? [0,0] : $distinct ? [2,1] : [1,0],
        "$case avoids repeat storage only for the same pending managed KICK");
    my @commands = $fallback ? ('KICK') : $independent ? qw(MODE KICK MODE KICK) : qw(MODE KICK);
    is_deeply([map { $_->[0] } @{$irc->{sent}}],\@commands,"$case isolates pending KICK by membership");
    is($warnings,$independent ? 2 : 1,"$case warns once per pending sanction");
    if ($case eq 'failed') { $first->fail('write refused') }
    elsif ($case eq 'cancelled') { $first->cancel }
    else { $first->done }
    if ($case eq 'reuse') {
        $guard->_sanction('#one',$next);
        is(scalar @{$irc->{sent}},4,'late completion leaves the replacement KICK protected');
    }
    $second->done;
    my $count = $fallback || $case =~ /^(failed|cancelled)$/ ? 0 : $independent ? 2 : 1;
    is(scalar @{$b->{metrics}{events}},$count,"$case counts each completed sanction once");
    is_deeply([$adds,$reads],[2,1],'old completion keeps replacement storage protected') if $case eq 'reuse';
    my $before = scalar @{$irc->{sent}};
    $irc->{KICK} = 1;
    my $before_adds = $adds;
    $guard->_sanction('#one',$case eq 'changed' ? $prefix : $next);
    is($adds - $before_adds,1,"$case releases storage after completion") unless $fallback;
    is(scalar @{$irc->{sent}} - $before,$fallback ? 1 : 2,"$case permits a later retry");
    release_1423($b);
}
{
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $id = 0;
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb,
        channel_id_cb=>sub { $id }, announce_cb=>sub { 1 });
    my $kick = $irc->{KICK} = Future->new;
    my $prefix = 'Visitor!uid987@pool.irccloud.com';
    $guard->_sanction('#one',$prefix);
    $id = 10;
    my $result = {sanctioned=>0};
    $guard->_sanction('#one',$prefix,$result);
    is_deeply([map { $_->[0] } @{$irc->{sent}}],[qw(KICK MODE)],
        'a pending fallback permits the managed ban without a second KICK');
    $kick->done;
    is_deeply(active_1423($b),[1,2,3,4,9],'the managed rule remains active');
    ok(!$result->{sanction_pending},'no second KICK result left pending');
    release_1423($b);
}
# MB2008: storage and diagnostic callbacks can outlive the original target.
for my $case (qw(store_reload store_transport log_part log_nick log_rejoin log_transport log_other)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $stored = $case =~ /^store_/;
    my $warnings = 0;
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb,
        channel_id_cb=>sub { $stored ? 10 : 0 }, announce_cb=>sub { ++$warnings });
    my $insert = $cb->can('add_ban');
    no warnings 'redefine';
    local *MB1706::Bans::add_ban = sub {
        my @result = $insert->(@_);
        $b->{channels}{'#one'} = Mediabot::Channel->new({id=>10,name=>'#one'}) if $case eq 'store_reload';
        $b->{irc} = bless {connected=>1,sent=>[]},'MB1706::IRC' if $case eq 'store_transport';
        return @result;
    };
    local *MB1050::Log::log = sub {
        return 1 unless $_[2] =~ /attempting KICK only/;
        $guard->forget_op_candidate('#ONE','{visitor') if $case eq 'log_part';
        $guard->handle_nick('Another','{visitor') if $case eq 'log_nick';
        $guard->reset_channel('#one') if $case eq 'log_rejoin';
        $guard->reset_channel('#two') if $case eq 'log_other';
        $b->{irc} = bless {connected=>1,sent=>[]},'MB1706::IRC' if $case eq 'log_transport';
        return 1;
    };
    $guard->_sanction('#one','[Visitor!uid987@pool.irccloud.com');
    is($warnings,$stored ? 0 : 1,"$case warns only on the original channel and transport");
    my @sent = @{$irc->{sent}};
    push @sent,@{$b->{irc}{sent}} if $irc != $b->{irc};
    is_deeply([map { $_->[0] } @sent],$case eq 'log_other' ? ['KICK'] : [],
        "$case dispatches only a current fallback KICK");
    is_deeply(active_1423($b),$stored ? [1,2,3,4,9] : [1,2,3,4],"$case preserves storage outcome");
    release_1423($b);
}
# MB1993: a sanction can lose its nickname before the MODE write starts.
for my $case (qw(policy lookup warning fallback failed other neighbor)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb);
    my $warnings = 0;
    $guard->{enabled_cb} = sub {
        $guard->forget_op_candidate('#ONE','{visitor') if $case eq 'policy';
        return 1;
    };
    $guard->{privileged_cb} = sub { 0 };
    $guard->{channel_id_cb} = sub {
        $guard->handle_nick('Another','{visitor') if $case eq 'lookup';
        return $case eq 'fallback' ? 0 : 10;
    };
    $guard->{announce_cb} = sub {
        ++$warnings;
        $guard->forget_op_candidate($case eq 'other' ? '#two' : '#one',
            $case eq 'neighbor' ? 'Other' : '{visitor');
    };
    my $prefix = '[Visitor!uid987@pool.irccloud.com';
    $irc->{MODE} = 0 if $case eq 'failed';
    my $result = {sanctioned=>0};
    if ($case eq 'policy') {
        $result = $guard->handle_mode(channel=>'#one',prefix=>$prefix,mode_string=>'+m');
        is($result->{corrected},1,'membership change preserves mode correction');
    } else {
        $guard->_sanction('#one',$prefix,$result);
    }
    my $valid = $case eq 'other' || $case eq 'neighbor';
    my @expected = $case eq 'fallback' ? () : $valid ? qw(MODE KICK)
        : $case eq 'policy' ? qw(MODE MODE) : ('MODE');
    is_deeply([map { $_->[0] } @{$irc->{sent}}],\@expected,"$case skips stale KICK only");
    is($warnings,$case =~ /^(policy|lookup)$/ ? 0 : 1,"$case warns only the original member");
    is_deeply(active_1423($b),$case =~ /^(fallback|failed)$/ ? [1,2,3,4] : [1,2,3,4,9],
        "$case preserves mask handling");
    is($result->{sanctioned},$valid ? 1 : 0,"$case reports only a complete sanction");
    delete @$guard{qw(enabled_cb channel_id_cb announce_cb)};
    release_1423($b);
}
# MB1992: MODE confirms a mask, not the current owner of the nickname.
for my $case (qw(part quit rename reuse join failure other neighbor)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb, announce_cb=>sub {1});
    my $result = {sanctioned=>0};
    my $mode = $irc->{MODE} = Future->new;
    $guard->_sanction('#one','[Visitor!uid987@pool.irccloud.com',$result);
    if ($case eq 'rename') {
        $guard->handle_nick('{visitor','NewNick');
    } elsif ($case eq 'reuse') {
        $guard->handle_nick('Another','{visitor');
    } else {
        my $channel = $case eq 'quit' ? undef : $case eq 'other' ? '#two' : '#ONE';
        my $nick = $case eq 'neighbor' ? 'Another' : '{visitor';
        $guard->forget_op_candidate($channel,$nick);
        $guard->forget_departed_op($channel,$nick) unless $case eq 'join';
    }
    $case eq 'failure' ? $mode->fail('write refused') : $mode->done;
    my $valid = $case eq 'other' || $case eq 'neighbor';
    is_deeply([map { $_->[0] } @{$irc->{sent}}],$valid ? [qw(MODE KICK)] : ['MODE'],
        "$case only kicks the original member");
    is_deeply(active_1423($b),$case eq 'failure' ? [1,2,3,4] : [1,2,3,4,9],
        "$case handles the stored ban independently");
    is_deeply($result,{sanctioned=>($valid ? 1 : 0)},"$case settles pending sanction");
    is_deeply($b->{metrics}{events},$valid ? ['mediabot_fullop_sanctions_total'] : [],
        "$case counts only complete sanctions");
    ok(!$guard->_state_for('#one')->{pending_kicks} && !keys %{$guard->{pending_ban_writes}},
        "$case releases both pending writes");
    release_1423($b);
}
# MB1977: either write can complete after the original Fullop channel is gone.
for my $case (qw(announce_reload mode_channel mode_reset_fail kick_channel kick_rejoin kick_transport kick_other)) {
    my $b = fixture_1423();
    my $irc = bless $b->{irc}, 'MB1706::IRC';
    my $cb = bless $b->{channel_ban}, 'MB1706::Bans';
    my $guard = Mediabot::Fullop->new(bot=>$b, channel_ban=>$cb, announce_cb=>sub {
        $b->{channels}{'#one'} = Mediabot::Channel->new({id=>10,name=>'#one'})
            if $case eq 'announce_reload';
    });
    my $result = {sanctioned=>0};
    my $mode = $irc->{MODE} = Future->new;
    my $kick = $irc->{KICK} = Future->new;
    $guard->_sanction('#one','Visitor!uid987@pool.irccloud.com',$result);
    $mode->done if $case =~ /^kick_/;
    if ($case =~ /_channel$/) {
        $b->{channels}{'#one'} = Mediabot::Channel->new({id=>10,name=>'#one'});
    } elsif ($case eq 'kick_transport') {
        $b->{irc} = bless {connected=>1,sent=>[]},'MB1706::IRC';
    } elsif ($case eq 'mode_reset_fail') {
        $guard->reset_connection;
    } elsif ($case =~ /^kick_/) {
        my $channel = $case eq 'kick_other' ? '#two' : '#one';
        $guard->reset_channel($channel);
        $guard->_state_for($channel);
    }
    $mode->fail('write failed') if $case eq 'mode_reset_fail';
    $mode->done unless $mode->is_ready;
    $kick->done;
    my $valid = $case eq 'kick_other';
    my $expected = $case eq 'announce_reload' ? [] : $case =~ /^kick_/ ? [qw(MODE KICK)] : ['MODE'];
    is_deeply([map { $_->[0] } @{$irc->{sent}}],$expected,
        "$case dispatches only current writes");
    is_deeply(active_1423($b),[1,2,3,4,9],"$case preserves the stored rule");
    is_deeply($result,{sanctioned=>($valid ? 1 : 0)},"$case settles the original result");
    is_deeply($b->{metrics}{events},$valid ? ['mediabot_fullop_sanctions_total'] : [],
        "$case counts only a current sanction");
    ok(!keys %{$guard->{pending_ban_writes}},"$case releases the pending write");
    release_1423($b);
}
{
    package MB1827::Owner;
    sub ensure_connected { ++$_[0]{pings}; $_[0]{dbh} }
    package MB1827::Loop;
    sub watch_time { my ($s,%args)=@_; push @{$s->{tasks}}, $args{code} }
}
sub burst_1827 {
    my ($absent) = @_;
    my $b = fixture_1423();
    $b->{hChannelsNicks}{'#one'} = ['mediabot'];
    $b->{dbh}->do('DELETE FROM CHANNEL_BAN');
    my $insert = $b->{dbh}->prepare(q{INSERT INTO CHANNEL_BAN
        (id_channel_ban,id_channel,mask,expires_at,active)
        VALUES(?,?,?,'2026-10-31 22:00:00',1)});
    $insert->execute($_, $_ <= $absent ? 20 : 10, "*!*$_\@example.org") for 1..100;
    return $b;
}
{
    my $b = burst_1827(0);
    $b->{loop} = bless {tasks=>[]}, 'MB1827::Loop';
    my $db = bless {dbh=>$b->{dbh}}, 'MB1827::Owner';
    $b->{channel_ban}{bot} = {db=>$db};
    my @sql;
    $b->{dbh}{Callbacks} = {prepare=>sub { push @sql, $_[1]; return }};
    is($b->process_expired_channel_bans,25,'one tick handles a bounded prefix');
    is(scalar @{$b->{irc}{sent}},25,'next page yields to the loop');
    for (1..3) {
        my $resume = shift @{$b->{loop}{tasks}};
        ok($resume,'continuation scheduled');
        $resume->();
    }
    is(scalar @{$b->{loop}{tasks}},0,'no empty continuation for an exact multiple');
    is(scalar(grep {/SELECT/} @sql),4,'four reads for 100 expirations');
    is(scalar(grep {/UPDATE/} @sql),4,'one update per page');
    is($db->{pings},8,'one connection check per read and per write');
    is_deeply([map {$_->[-1]} @{$b->{irc}{sent}}],
        [map {"*!*$_\@example.org"} 1..100], 'stable tie order without duplicates');
    is(scalar @{$b->{metrics}{events}},100,'metrics use confirmed row count');
    is_deeply(active_1423($b),[],'burst completed');
    release_1423($b);
}
{
    my $b = burst_1827(25);
    is_deeply([map { $b->process_expired_channel_bans } 1..4], [0,25,25,25],
        'a full page of absent channels does not starve later rows');
    $b->{hChannelsNicks}{'#two'} = ['mediabot'];
    is($b->process_expired_channel_bans,25,'next sweep revisits deferred prefix');
    release_1423($b);
}
for my $result (qw(false failed cancelled done stalled)) {
    my $b = fixture_1423();
    $b->{hChannelsNicks}{'#one'} = ['mediabot'];
    my $future = Future->new;
    $b->{irc}{pending} = $result eq 'false' ? 0 : $future;
    is($b->process_expired_channel_bans,0,"$result is not an immediate confirmation");
    if ($result ne 'false') {
        is($b->process_expired_channel_bans,0,'overlap suppressed');
        is(scalar @{$b->{irc}{sent}},1,'only one MODE while pending');
        $future->fail('write failed') if $result eq 'failed';
        $future->cancel if $result eq 'cancelled';
        $future->done if $result eq 'done';
        if ($result eq 'stalled') {
            $b->{_expiry_batch}{started} -= 61;
            $b->process_expired_channel_bans;
            $future->done;
        }
    }
    is_deeply(active_1423($b), $result eq 'done' ? [2,3,4] : [1,2,3,4],
        "$result only confirmed writes retire a ban");
    release_1423($b);
}
{
    my $b = fixture_1423();
    $b->{hChannelsNicks}{'#one'} = $b->{hChannelsNicks}{'#two'} = ['mediabot'];
    my $f = Future->new;
    my @writes = (1,$f);
    $b->{irc}{before_send} = sub { $b->{irc}{pending} = shift @writes };
    is($b->process_expired_channel_bans,0,'mixed batch waits for final write');
    $f->fail('second failed');
    is_deeply(active_1423($b),[2,3,4],'only completed MODE included');
    delete $b->{irc}{before_send};
    release_1423($b);
}
for my $field (qw(mask expires_at id_channel active)) {
    my $b = fixture_1423();
    $b->{hChannelsNicks}{'#one'} = ['mediabot'];
    my %new = (mask=>'*!*ONE@host.example', expires_at=>'2026-11-02 00:00:00',
               id_channel=>20, active=>0);
    $b->{irc}{before_send} = sub {
        $b->{dbh}->do("UPDATE CHANNEL_BAN SET $field=? WHERE id_channel_ban=1",undef,$new{$field});
    };
    is($b->process_expired_channel_bans,0,"concurrent $field change is preserved");
    is_deeply($b->{metrics}{events},[],'no stale metric');
    delete $b->{irc}{before_send};
    release_1423($b);
}
{
    my $b=burst_1827(0);
    $b->{dbh}->do(q{CREATE TRIGGER blocked BEFORE UPDATE ON CHANNEL_BAN
        BEGIN SELECT RAISE(ABORT, 'locked'); END});
    is($b->process_expired_channel_bans,0,'failed SQL batch remains uncounted');
    $b->{dbh}->do('DROP TRIGGER blocked');
    is($b->process_expired_channel_bans,25,'recovery retries the SQL batch');
    is(scalar @{$b->{irc}{sent}},25,'SQL recovery never repeats MODE');
    release_1423($b);
}
# Exercise the parent state machine independently from the real MariaDB
# workers in MB1814WriteRecovery. A late reply must not retire another job.
{
    require Mediabot::AsyncWorker;
    no warnings 'redefine';
    my (@jobs, $refuse);
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        if ($refuse) {
            $args{on_done}->({ok=>0,error=>'worker_busy'});
            return;
        }
        push @jobs, \%args;
        return 1;
    };
    my $fixture = sub {
        my $b = fixture_1423();
        $b->{hChannelsNicks}{'#one'} = ['mediabot'];
        $b->{loop} = bless {tasks=>[]}, 'MB1827::Loop';
        $b->{db} = bless {}, 'MB1827::Owner';
        my $state = $b->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
        $state->mark_connected;
        $state->mark_joined('#one');
        return $b;
    };
    # MB1972: revalidate each channel when its MODE write completes.
    for my $case (qw(rejoin replaced other unchanged)) {
        my $b = $fixture->();
        my $state = $b->{wit_runtime_state};
        $state->mark_joined('#two');
        $b->{hChannelsNicks}{'#two'} = ['mediabot'];
        my ($first, $second) = (Future->new, Future->new);
        my @writes = ($first, $second);
        my $irc = $b->{irc};
        $irc->{before_send} = sub { $irc->{pending} = shift @writes };
        $b->process_expired_channel_bans;
        (shift @jobs)->{on_done}->({ok=>1,value=>[$b->{channel_ban}->expiry_page()]});
        delete @{$irc}{qw(before_send pending)};
        $first->done;
        if ($case eq 'rejoin' || $case eq 'other') {
            my $channel = $case eq 'other' ? '#one' : '#two';
            $state->mark_left($channel);
            $state->mark_joined($channel);
        }
        $b->{channels}{'#two'} = Mediabot::Channel->new({id=>20,name=>'#two'}) if $case eq 'replaced';
        $second->done;
        my $count = $b->{channel_ban}->mark_expired_batch($b->{_expiry_batch}{sent});
        (shift @jobs)->{on_done}->({ok=>1,value=>$count});
        my $stale = $case eq 'rejoin' || $case eq 'replaced';
        is_deeply(active_1423($b), $stale ? [2,3,4] : [3,4], "$case commits only current channel writes");
        is(scalar @{$b->{metrics}{events}}, $stale ? 1 : 2, "$case counts confirmed rows");
        if ($stale) {
            $b->process_expired_channel_bans;
            (shift @jobs)->{on_done}->({ok=>1,value=>[$b->{channel_ban}->expiry_page()]});
            is_deeply([map { $_->[2] } @{$irc->{sent}}], ['#one','#two','#two'],
                "$case retries only the outstanding channel");
            my $retry = $b->{channel_ban}->mark_expired_batch($b->{_expiry_batch}{sent});
            (shift @jobs)->{on_done}->({ok=>1,value=>$retry});
            is_deeply(active_1423($b), [3,4], "$case fresh write completes the expiry");
        }
        release_1423($b);
    }
    # MB1971: a transport can change identity while the read worker runs.
    {
        my $b = $fixture->();
        my $page = [$b->{channel_ban}->expiry_page()];
        $b->process_expired_channel_bans;
        ++$b->{_ban_identity_epoch};
        (shift @jobs)->{on_done}->({ok=>1,value=>$page});
        is(scalar @{$b->{irc}{sent}}, 0, 'old identity cannot dispatch MODE -b');
        is_deeply([map { $_->{label} } @jobs], [], 'discarded read schedules no SQL write');
        $b->process_expired_channel_bans;
        my $retry = shift @jobs;
        is($retry->{label}, 'ban_expiry_read', 'next sweep reads under the new identity');
        $retry->{on_done}->({ok=>1,value=>$page});
        is(scalar @{$b->{irc}{sent}}, 1, 'fresh read dispatches exactly once');
        my $write = shift @jobs;
        is($write->{label}, 'ban_expiry_write', 'fresh confirmation schedules SQL');
        $write->{on_done}->({ok=>1,value=>1}) if $write->{on_done};
        release_1423($b);
    }
    for my $case (qw(rejoin transport quit replace leave edit)) {
        my $b = $fixture->();
        my $page = [$b->{channel_ban}->expiry_page()];
        my $original = $b->{irc};
        $b->process_expired_channel_bans;
        $b->process_expired_channel_bans;
        is(scalar @jobs, 1, "$case one outstanding read");
        my $read = shift @jobs;
        is($read->{label}, 'ban_expiry_read', "$case delegated read");
        if ($case eq 'rejoin') {
            $b->{wit_runtime_state}->mark_left('#one');
            $b->{wit_runtime_state}->mark_joined('#one');
        }
        $b->{irc} = bless {connected=>1,sent=>[]}, 'MB1050::IRC' if $case eq 'transport';
        $b->{Quit} = 1 if $case eq 'quit';
        $b->{channels}{'#one'} = Mediabot::Channel->new({id=>10,name=>'#one'}) if $case eq 'replace';
        $b->{hChannelsNicks}{'#one'} = [] if $case eq 'leave';
        $b->{channel_ban}->mark_removed(id_channel=>10,selector=>1) if $case eq 'edit';
        $read->{on_done}->({ok=>1,value=>$page});
        is(scalar(@{$original->{sent}})+scalar(@{$b->{irc}{sent}}),0,"$case invalidates dispatch");
        ok(!@jobs && !$b->{_expiry_worker}, "$case settles without SQL update");
        release_1423($b);
    }
    my $b = $fixture->();
    my $page = [$b->{channel_ban}->expiry_page()];
    $refuse = 1;
    $b->process_expired_channel_bans;
    ok(!$b->{_expiry_worker} && !@{$b->{irc}{sent}}, 'read refusal never falls back to inline SQL');
    $refuse = 0;
    $b->process_expired_channel_bans;
    my $read = shift @jobs;
    $refuse = 1;
    $read->{on_done}->({ok=>1,value=>$page});
    ok($b->{_expiry_batch} && !$b->{_expiry_worker}, 'write refusal preserves sent rows');
    $refuse = 0;
    $b->process_expired_channel_bans;
    my $write = shift @jobs;
    is($write->{label}, 'ban_expiry_write', 'only SQL is retried');
    $b->process_expired_channel_bans;
    ok(!@jobs, 'no second write during confirmation');
    is($b->{channel_ban}->mark_expired_batch($b->{_expiry_batch}{sent}),1,'first update committed');
    $write->{on_done}->({ok=>0,error=>'timeout'});
    $b->process_expired_channel_bans;
    my $retry = shift @jobs;
    $write->{on_done}->({ok=>1,value=>1});
    ok($b->{_expiry_worker} && $b->{_expiry_batch}, 'late reply ignored');
    my $n = $b->{channel_ban}->mark_expired_batch($b->{_expiry_batch}{sent});
    is($n,0,'retry of committed SQL is idempotent');
    $retry->{on_done}->({ok=>1,value=>$n});
    ok(!$b->{_expiry_worker} && !$b->{_expiry_batch}, 'zero affected rows completes retry');
    is(scalar @{$b->{irc}{sent}},1,'lost reply does not repeat MODE');
    is_deeply($b->{metrics}{events},[],'unconfirmed counts never inflate metrics');
    release_1423($b);
    # A late Future after the 30s settlement deadline cannot start a second
    # SQL worker or add an unconfirmed mask to a batch already being written.
    $b = $fixture->();
    $b->{hChannelsNicks}{'#two'} = ['mediabot'];
    $b->{wit_runtime_state}->mark_joined('#two');
    my $late = Future->new;
    my $irc = $b->{irc};
    $irc->{before_send} = sub { $irc->{pending} = $late if @{$irc->{sent}} };
    $b->process_expired_channel_bans;
    (shift @jobs)->{on_done}->({ok=>1,value=>[$b->{channel_ban}->expiry_page()]});
    ok(!@jobs && $b->{_expiry_batch}, 'confirmation waits for pending MODE');
    $b->{_expiry_batch}{started} -= 31;
    $b->process_expired_channel_bans;
    $late->done;
    is(scalar @jobs,1,'late Future does not start a parallel update');
    is(scalar @{$b->{_expiry_batch}{sent}},1,'only confirmed MODE included');
    (shift @jobs)->{on_done}->({ok=>1,value=>1});
    is_deeply($b->{metrics}{events}, ['mediabot_channel_bans_expired_total'], 'count committed rows once');
    delete $irc->{before_send};
    release_1423($b);
}
is_deeply(\@warnings, [], 'normal, deferred and failed expiry paths are warning-free');
done_testing;
