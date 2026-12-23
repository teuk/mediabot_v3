# t/cases/09_channel_ban_commands.t
# =============================================================================
#  Tests d'intégration des commandes ChannelBan
#  - ban / kickban / kb / unban / bans
#  - vérifie les niveaux channel, les masks dangereux, MODE +b/-b, KICK
#  - sans MariaDB réelle, sans IRC réel
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use MockBot;
use MockIRC;
use MockUser;
use MockMessage;

use Mediabot::Context;
use Mediabot::ChannelCommands;
use Mediabot::ChannelBan;

# -----------------------------------------------------------------------------
# Local mock channel object
# -----------------------------------------------------------------------------
{
    package TestChannel;
    sub new {
        my ($class, %args) = @_;
        return bless {
            id   => $args{id}   // 1,
            name => $args{name} // '#test',
        }, $class;
    }
    sub get_id   { $_[0]->{id} }
    sub get_name { $_[0]->{name} }
}

# -----------------------------------------------------------------------------
# Fake DBH/STH only for the SQL paths used by ChannelCommands.pm:
#   - getIdUserChannelLevel()
#   - _channelban_known_target_level()
#   - _channelban_latest_hostmask_for_nick()
#   - unban SELECT in channelUnban_ctx()
#   - logBot INSERT
# -----------------------------------------------------------------------------
{
    package TestChannelBanDBH;

    sub new {
        my ($class, %args) = @_;
        return bless {
            actor_level   => $args{actor_level} // 75,
            actor_id      => $args{actor_id}    // 1,
            target_levels => $args{target_levels} || {},
            hostmasks     => $args{hostmasks}     || {},
            unban_row     => $args{unban_row},
        }, $class;
    }

    sub prepare {
        my ($self, $sql) = @_;
        return bless {
            dbh  => $self,
            sql  => $sql,
            bind => [],
        }, 'TestChannelBanSTH';
    }

    sub mysql_insertid { 1 }

    package TestChannelBanSTH;

    sub execute {
        my ($self, @bind) = @_;
        $self->{bind} = \@bind;
        return 1;
    }

    sub fetchrow_hashref {
        my ($self) = @_;
        my $sql = $self->{sql};
        my $dbh = $self->{dbh};

        # getIdUserChannelLevel($self, $handle, $channel)
        if ($sql =~ /SELECT\s+USER\.id_user,\s+USER_CHANNEL\.level/is) {
            return {
                id_user => $dbh->{actor_id},
                level   => $dbh->{actor_level},
            };
        }

        # _channelban_known_target_level($channel, $target)
        if ($sql =~ /SELECT\s+u\.id_user,\s+u\.nickname,\s+uc\.level/is) {
            my $target = $self->{bind}[1];
            return unless exists $dbh->{target_levels}{$target};
            return {
                id_user  => 999,
                nickname => $target,
                level    => $dbh->{target_levels}{$target},
            };
        }

        # channelUnban_ctx SELECT
        if ($sql =~ /FROM\s+CHANNEL_BAN/is) {
            return undef if $self->{fetched}++;
            return $dbh->{unban_row};
        }

        return undef;
    }

    sub fetchrow_array {
        my ($self) = @_;
        my $sql = $self->{sql};
        my $dbh = $self->{dbh};

        # _channelban_latest_hostmask_for_nick($channel, $nick)
        if ($sql =~ /SELECT\s+cl\.userhost/is) {
            my $nick = $self->{bind}[1];
            return ($dbh->{hostmasks}{$nick}, $dbh->{age} // 0);
        }

        return;
    }

    sub err { undef }
    sub rows { 1 }
    sub finish { 1 }
}

# -----------------------------------------------------------------------------
# TestChannelBan inherits pure validation/parsing from Mediabot::ChannelBan,
# but stores bans in memory instead of MariaDB.
# -----------------------------------------------------------------------------
{
    package TestChannelBan;
    our @ISA = ('Mediabot::ChannelBan');

    sub new {
        my ($class, %args) = @_;
        return bless {
            next_id => 1,
            bans    => $args{bans} || [],
            added   => [],
            removed => [],
        }, $class;
    }

    sub active_ban_for_mask {
        my ($self, $id_channel, $mask) = @_;
        for my $b (@{ $self->{bans} }) {
            next unless $b->{active};
            next unless $b->{id_channel} == $id_channel;
            next unless $b->{mask} eq $mask;
            return $b;
        }
        return;
    }

    sub add_ban {
        my ($self, %args) = @_;

        if (my $err = $self->validate_mask($args{mask})) {
            return (undef, $err);
        }

        if (my $existing = $self->active_ban_for_mask($args{id_channel}, $args{mask})) {
            return (undef, "an active ban already exists for $args{mask} (id $existing->{id_channel_ban})");
        }

        my $id = $self->{next_id}++;
        my $row = {
            id_channel_ban => $id,
            id_channel     => $args{id_channel},
            mask           => $args{mask},
            ban_level      => $args{ban_level},
            reason         => $args{reason},
            created_by     => $args{created_by},
            created_by_nick => $args{created_by_nick},
            expires_at     => $args{expires_at},
            active         => 1,
            source         => $args{source} || 'irc',
        };

        push @{ $self->{bans} },  $row;
        push @{ $self->{added} }, $row;

        return ($id, undef);
    }

    sub list_active_bans {
        my ($self, $id_channel) = @_;
        return grep { $_->{active} && $_->{id_channel} == $id_channel } @{ $self->{bans} };
    }

    sub mark_removed {
        my ($self, %args) = @_;

        my $selector = $args{selector};
        my $count = 0;

        for my $b (@{ $self->{bans} }) {
            next unless $b->{active};
            next unless $b->{id_channel} == $args{id_channel};

            if (
                (defined $selector && $selector =~ /^\d+$/ && $b->{id_channel_ban} == $selector)
                ||
                (defined $selector && $b->{mask} eq $selector)
            ) {
                $b->{active}          = 0;
                $b->{removed_by}      = $args{removed_by};
                $b->{removed_by_nick} = $args{removed_by_nick};
                $b->{remove_reason}   = $args{remove_reason};
                push @{ $self->{removed} }, $b;
                $count++;
            }
        }

        return ($count, undef);
    }
}

{
    package TestFullopDelegation;
    sub new { bless { calls => [] }, $_[0] }
    sub authorize_delegated_ban {
        my ($self, %args) = @_;
        push @{ $self->{calls} }, { %args };
        return 1;
    }
}

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
sub _make_test_bot {
    my (%args) = @_;

    my $user = $args{user} || MockUser->new(
        id    => 1,
        nick  => 'teuk',
        # Keep this as a non-admin global user.
        # ChannelBan access must be driven by USER_CHANNEL.level in the fake DB.
        level => 'User',
        auth  => 1,
    );

    my $irc = $args{irc} || MockIRC->new(nick => 'mediabotv3');

    my $dbh = $args{dbh} || TestChannelBanDBH->new(
        actor_level => $args{actor_level} // 75,
        hostmasks   => $args{hostmasks}   || {},
    );

    my $channel_ban = $args{channel_ban} || TestChannelBan->new(
        bans => $args{bans} || [],
    );

    my $chan = TestChannel->new(id => 1, name => '#test');

    my $bot = MockBot->new(
        mock_user   => $user,
        irc         => $irc,
        dbh         => $dbh,
        channel_ban => $channel_ban,
        channels    => {
            '#test' => $chan,
            '#Test' => $chan,
            '#TEST' => $chan,
        },
    );
    $bot->{fullop} = $args{fullop} if $args{fullop};

    return ($bot, $irc, $dbh, $channel_ban);
}

sub _ctx {
    my (%args) = @_;

    my $bot     = $args{bot};
    my $nick    = $args{nick}    || 'teuk';
    my $channel = $args{channel} || '#test';
    my $command = $args{command} || 'ban';
    my $argsref = $args{args}    || [];

    my $msg = MockMessage->from_channel(
        prefix  => "$nick!$nick\@example.org",
        channel => $channel,
        text    => '!' . $command . ' ' . join(' ', @$argsref),
    );

    return Mediabot::Context->new(
        bot     => $bot,
        message => $msg,
        nick    => $nick,
        channel => $channel,
        command => $command,
        args    => $argsref,
    );
}

sub _notice_texts {
    my ($irc) = @_;
    return map { $_->{text} // '' } @{ $irc->{sent_notices} || [] };
}

sub _sent_commands {
    my ($irc) = @_;
    return map { $_->{command} // '' } @{ $irc->{sent_messages} || [] };
}

return sub {
    my ($assert) = @_;
    no warnings qw(once redefine);
    local *MockIRC::is_connected = sub { 1 };

    # -------------------------------------------------------------------------
    # 1. level 74 -> ban refused
    # -------------------------------------------------------------------------
    {
        my ($bot, $irc) = _make_test_bot(actor_level => 74);
        my $ctx = _ctx(
            bot     => $bot,
            command => 'ban',
            args    => [ '*!*bad@example.org', '10m', '75', 'too low' ],
        );

        channelBan_ctx($ctx);

        my @cmds = _sent_commands($irc);
        my @notices = _notice_texts($irc);

        $assert->is(scalar @cmds, 0, 'ban level 74 : no IRC MODE sent');
        $assert->ok(join("\n", @notices) =~ /at least 75/i, 'ban level 74 : refusal notice');
    }

    # -------------------------------------------------------------------------
    # 2. level 75 -> explicit mask ban accepted, MODE +b sent
    # -------------------------------------------------------------------------
    {
        my ($bot, $irc, undef, $cb) = _make_test_bot(actor_level => 75);
        my $ctx = _ctx(
            bot     => $bot,
            command => 'ban',
            args    => [ '*!*bad@example.org', '10m', '75', 'test ban' ],
        );

        channelBan_ctx($ctx);

        my @m = @{ $irc->{sent_messages} };
        my @notices = _notice_texts($irc);

        $assert->is(scalar @m, 1, 'ban explicit mask : one IRC message');
        $assert->is($m[0]{command}, 'MODE', 'ban explicit mask : MODE sent');
        $assert->is($m[0]{params}[0], '#test', 'ban explicit mask : channel');
        $assert->is($m[0]{params}[1], '+b', 'ban explicit mask : +b');
        $assert->is($m[0]{params}[2], '*!*bad@example.org', 'ban explicit mask : mask');
        $assert->ok(join("\n", @notices) =~ /Ban #1 added/, 'ban explicit mask : success notice');
        $assert->is(scalar @{ $cb->{added} }, 1, 'ban explicit mask : stored in ChannelBan');
    }

    # -------------------------------------------------------------------------
    # 3. dangerous mask refused before MODE
    # -------------------------------------------------------------------------
    {
        my ($bot, $irc) = _make_test_bot(actor_level => 100);
        my $ctx = _ctx(
            bot     => $bot,
            command => 'ban',
            args    => [ '*!*@*', '10m', '75', 'too broad' ],
        );

        channelBan_ctx($ctx);

        my @cmds = _sent_commands($irc);
        my @notices = _notice_texts($irc);

        $assert->is(scalar @cmds, 0, 'ban broad mask : no IRC MODE sent');
        $assert->ok(join("\n", @notices) =~ /too broad|host part|useful fixed part/i,
            'ban broad mask : refusal notice');
    }

    # -------------------------------------------------------------------------
    # 4. explicit ban level above actor level refused
    # -------------------------------------------------------------------------
    {
        my ($bot, $irc) = _make_test_bot(actor_level => 100);
        my $ctx = _ctx(
            bot     => $bot,
            command => 'ban',
            args    => [ '*!*bad@example.org', '10m', '500', 'too high' ],
        );

        channelBan_ctx($ctx);

        my @cmds = _sent_commands($irc);
        my @notices = _notice_texts($irc);

        $assert->is(scalar @cmds, 0, 'ban level too high : no IRC MODE sent');
        $assert->ok(join("\n", @notices) =~ /higher than your channel level/i,
            'ban level too high : refusal notice');
    }

    # -------------------------------------------------------------------------
    # 5. kickban nick -> resolve hostmask, MODE +b then KICK
    # -------------------------------------------------------------------------
    {
        my $fullop = TestFullopDelegation->new;
        my $dbh = TestChannelBanDBH->new(
            actor_level => 100,
            hostmasks   => {
                badnick => 'badnick!~evil@evil.example.org',
            },
        );

        my ($bot, $irc, undef, $cb) = _make_test_bot(
            actor_level => 100,
            dbh         => $dbh,
            fullop      => $fullop,
        );

        my $ctx = _ctx(
            bot     => $bot,
            command => 'kickban',
            args    => [ 'badnick', '10m', '75', 'test kickban' ],
        );

        channelKickBan_ctx($ctx);

        my @m = @{ $irc->{sent_messages} };

        $assert->is(scalar @m, 2, 'kickban nick : MODE + KICK sent');
        $assert->is($m[0]{command}, 'MODE', 'kickban nick : first command MODE');
        $assert->is($m[0]{params}[1], '+b', 'kickban nick : +b');
        $assert->is($m[0]{params}[2], '*!*evil@evil.example.org', 'kickban nick : resolved mask');
        $assert->is($m[1]{command}, 'KICK', 'kickban nick : second command KICK');
        $assert->is($m[1]{params}[1], 'badnick', 'kickban nick : kicked nick');
        $assert->is(scalar @{ $cb->{added} }, 1, 'kickban nick : stored in ChannelBan');
        $assert->is(scalar @{ $fullop->{calls} }, 1,
            'kickban nick : one service delegation is armed');
        $assert->is($fullop->{calls}[0]{channel}, '#test',
            'kickban nick : delegation is bound to the command channel');
        $assert->is($fullop->{calls}[0]{mask}, '*!*evil@evil.example.org',
            'kickban nick : delegation uses the persisted target mask');
        $assert->is($fullop->{calls}[0]{ban_id}, 1,
            'kickban nick : delegation refers to the durable ban id');
    }

    # -------------------------------------------------------------------------
    # 6. bans lists active bans
    # -------------------------------------------------------------------------
    {
        my $ban = {
            id_channel_ban => 42,
            id_channel     => 1,
            mask           => '*!*listed@example.org',
            ban_level      => 75,
            reason         => 'listed test',
            created_by_nick => 'teuk',
            created_at     => '2026-05-02 00:00:00',
            expires_at     => undef,
            active         => 1,
        };

        my ($bot, $irc) = _make_test_bot(
            actor_level => 75,
            bans        => [ $ban ],
        );

        my $ctx = _ctx(
            bot     => $bot,
            command => 'bans',
            args    => [],
        );

        channelBans_ctx($ctx);

        my $txt = join("\n", _notice_texts($irc));
        $assert->ok($txt =~ /#42 \*!\*listed\@example\.org/, 'bans : lists ban id and mask');
        $assert->ok($txt =~ /Showing 1\/1 active bans/, 'bans : summary line');
    }

    # -------------------------------------------------------------------------
    # 7. unban by id -> MODE -b + mark_removed()
    # -------------------------------------------------------------------------
    {
        my $row = {
            id_channel_ban => 51,
            mask           => '*!*remove@example.org',
            ban_level      => 75,
        };

        my $dbh = TestChannelBanDBH->new(
            actor_level => 100,
            unban_row   => $row,
        );

        my $cb = TestChannelBan->new(
            bans => [
                {
                    id_channel_ban => 51,
                    id_channel     => 1,
                    mask           => '*!*remove@example.org',
                    ban_level      => 75,
                    active         => 1,
                }
            ],
        );

        my ($bot, $irc) = _make_test_bot(
            actor_level => 100,
            dbh         => $dbh,
            channel_ban => $cb,
        );

        my $ctx = _ctx(
            bot     => $bot,
            command => 'unban',
            args    => [ '51' ],
        );

        $cb->{dbh} = $dbh;
        channelUnban_ctx($ctx);

        my @m = @{ $irc->{sent_messages} };
        my $txt = join("\n", _notice_texts($irc));

        $assert->is(scalar @m, 1, 'unban : one IRC message');
        $assert->is($m[0]{command}, 'MODE', 'unban : MODE sent');
        $assert->is($m[0]{params}[1], '-b', 'unban : -b');
        $assert->is($m[0]{params}[2], '*!*remove@example.org', 'unban : mask');
        $assert->ok($txt =~ /MODE -b sent .*Ban #51 marked inactive/, 'unban : success notice');
        $assert->is(scalar @{ $cb->{removed} }, 1, 'unban : mark_removed called');
    }
    # MB1103: the real command parser must refuse before storing or issuing MODE/KICK.
    {
        require JSON::PP;
        my (@actual,@wanted);
        for my $command (qw(ban kickban kb)) {
            for my $duration ('35791395m',('9'x32).'w',('9'x309).'h') {
                my ($bot,$irc,undef,$cb)=_make_test_bot(actor_level=>100);
                my $ctx=_ctx(bot=>$bot,command=>$command,args=>['*!*bad@evil.example',$duration]);
                my $ok=eval {$command eq 'ban'?channelBan_ctx($ctx):channelKickBan_ctx($ctx);1};
                push @actual,[$ok?1:0,scalar(@{$cb->{added}}),$irc->{sent_messages},[_notice_texts($irc)]];
                push @wanted,[1,0,[],['duration exceeds maximum of 2147483647 seconds; use perm for a permanent ban']];
            }
        }
        $assert->is(JSON::PP->new->canonical->encode(\@actual),JSON::PP->new->canonical->encode(\@wanted),
            'ban/kickban/kb reject overlarge durations with one notice and no storage, MODE or KICK');
    }

    # MB1703: only the most recent, channel-specific observation is usable.
    for my $case (
        [0, 'badnick!uid123@pool.irccloud.com', '*!uid123@*'],
        [300, 'badnick!~uid123@other.example', '*!~uid123@*'],
        [301, 'badnick!uid123@pool.irccloud.com', undef],
        [-1, 'badnick!uid123@pool.irccloud.com', undef],
        [0, 'someone!uid123@pool.irccloud.com', undef],
        [0, 'badnick!other@pool.irccloud.com', undef],
    ) {
        my ($age,$raw,$expected) = @$case;
        my $dbh = TestChannelBanDBH->new(actor_level=>100,hostmasks=>{badnick=>$raw});
        $dbh->{age} = $age;
        my ($bot,$irc,undef,$cb) = _make_test_bot(dbh=>$dbh);
        channelKickBan_ctx(_ctx(bot=>$bot,command=>'kb',args=>['badnick','10m','75','fixture']));
        $assert->is(scalar @{$cb->{added}}, defined($expected) ? 1 : 0, "age=$age storage for $raw");
        $assert->is(join(',',_sent_commands($irc)), defined($expected) ? 'MODE,KICK' : '', "age=$age wire for $raw");
        if (defined $expected) {
            $assert->is($cb->{added}[0]{mask},$expected,'SQL uses the exact UID');
            $assert->is($irc->{sent_messages}[0]{params}[2],$expected,'MODE uses the exact UID');
        }
    }

    require Future;
    require Mediabot::AI::ConversationRuntimeState;
    # A transport can also survive the original channel membership.
    for my $case (qw(replace network replace_fail kick_done kick_fail
                     rejoin channel_replaced rejoin_fail kick_rejoin)) {
        my $fullop=TestFullopDelegation->new;
        my ($bot,$irc,undef,$cb)=_make_test_bot(actor_level=>100,fullop=>$fullop,
            hostmasks=>{badnick=>'badnick!~evil@evil.example.org'});
        my $state = $bot->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
        $state->mark_connected;
        $state->mark_joined('#test');
        my ($mode,$kick)=(Future->new,Future->new);
        my (@wire,@audit,@notices,@stale);
        local *Mediabot::Log::log=sub { push @stale,$_[2] if $_[1]==1 && $_[2] =~ /ignored stale/ };
        local *Mediabot::ChannelCommands::logBot=sub { push @audit,$_[3] };
        local *Mediabot::ChannelCommands::_channelban_reply=sub { push @notices,$_[1] };
        local *MockIRC::send_message=sub {
            push @wire,($_[0] == $irc ? 'old' : 'new')." $_[1]";
            return $_[1] eq 'MODE' ? $mode : $kick;
        };
        channelKickBan_ctx(_ctx(bot=>$bot,command=>'kb',args=>['badnick','10m','75','fixture']));
        my $late_kick=$case =~ /^kick_/;
        $mode->done if $late_kick;
        if ($case eq 'network') { ++$bot->{_ban_identity_epoch} }
        elsif ($case =~ /rejoin/) {
            $state->mark_left('#test');
            $state->mark_joined('#test');
        } elsif ($case eq 'channel_replaced') {
            $bot->{channels}{'#test'} = TestChannel->new(id=>1, name=>'#test');
        } else { $bot->{irc}=MockIRC->new(nick=>'mediabotv3') }
        if ($late_kick) {
            $case ne 'kick_fail' ? $kick->done : $kick->fail('write failed');
        } else {
            $case =~ /_fail$/ ? $mode->fail('write failed') : $mode->done;
        }
        $assert->is(join(',',@wire),$late_kick ? 'old MODE,old KICK' : 'old MODE',"$case wire scope");
        $assert->is(join(',',scalar @notices,scalar @{$fullop->{calls}},@audit),
            $late_kick ? '1,1,ban' : '0,0',"$case notices, delegations and audit stay on original session");
        $assert->is(scalar @{$cb->{removed}},0,"$case leaves stored ban untouched");
        my $action=$late_kick ? 'kickban' : 'ban';
        $assert->is(join(',',@stale),"channelban: ignored stale $action result for #1",
            "$case logs one local warning");
        $assert->ok(!$bot->{_pending_ban_writes},"$case releases pending writes");
        $kick->cancel unless $kick->is_ready;
    }

    for my $case (qw(absent other)) {
        my ($bot,$irc,undef,$cb)=_make_test_bot(actor_level=>100,
            hostmasks=>{badnick=>'badnick!~evil@evil.example.org'});
        my $state = $bot->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
        $state->mark_connected;
        $state->mark_joined('#test') unless $case eq 'absent';
        $state->mark_joined('#other');
        my $mode = Future->new;
        my @wire;
        local *MockIRC::send_message = sub { push @wire,$_[1]; return $_[1] eq 'MODE' ? $mode : 1 };
        channelKickBan_ctx(_ctx(bot=>$bot,command=>'kb',args=>['badnick','10m','75','fixture']));
        $state->mark_left('#other');
        $mode->done;
        $assert->is(scalar @{$cb->{added}},$case eq 'absent' ? 0 : 1,"$case checks membership before storage");
        $assert->is(join(',',@wire),$case eq 'absent' ? '' : 'MODE,KICK',"$case checks only the target channel");
    }

    # MB1967: membership can end before the manual +b write completes.
    for my $case (
        [0,'#TEST','BadNick'], [0,undef,'badnick'], [0,undef,'badnick','Other'],
        [0,undef,'Other','badnick'], [0,'#test',undef],
        [1,'#other','badnick'], [1,'#test','Other'], [1,undef,'badnick','BADNICK'],
    ) {
        my ($kick,@event)=@$case;
        my $label=join '/',map { $_ // '*' } @event;
        my ($bot,$irc,undef,$cb)=_make_test_bot(actor_level=>100,
            hostmasks=>{badnick=>'badnick!~evil@evil.example.org'});
        my $mode=Future->new;
        my (@wire,@audit);
        local *Mediabot::ChannelCommands::logBot=sub { push @audit,$_[3] };
        local *MockIRC::send_message=sub {
            push @wire,$_[1];
            return $_[1] eq 'MODE' ? $mode : 1;
        };
        channelKickBan_ctx(_ctx(bot=>$bot,command=>'kb',args=>['badnick','10m','75','fixture']));
        Mediabot::ChannelCommands::retire_join_kick($bot,@event);
        $mode->done;
        $assert->is(join(',',@wire,@audit),$kick ? 'MODE,KICK,ban,kickban' : 'MODE,ban',
            "manual kick follows membership for $label");
        $assert->is(scalar @{$cb->{removed}},0,"$label keeps the stored ban");
        my @skips=grep { /Kick skipped: channel membership changed/ } _notice_texts($irc);
        $assert->is(scalar @skips,$kick ? 0 : 1,"$label reports a skipped kick once");
        $assert->ok(!exists $bot->{_pending_ban_writes},"$label releases the pending target");
    }

    # MB1968: complete an unban before the earlier +b callback.
    for my $case (qw(kb ban refused unrelated late_failure)) {
        my $fullop=TestFullopDelegation->new;
        my ($bot,$irc,$dbh,$cb)=_make_test_bot(actor_level=>100,fullop=>$fullop,
            hostmasks=>{badnick=>'badnick!~evil@evil.example.org'});
        my ($plus,$minus)=(Future->new,Future->new);
        my (@wire,@audit,@notices);
        local *Mediabot::ChannelCommands::logBot=sub { push @audit,$_[3] };
        local *Mediabot::ChannelCommands::_channelban_reply=sub { push @notices,$_[1] };
        local *MockIRC::send_message=sub {
            push @wire,$_[1] eq 'MODE' ? $_[4] : $_[1];
            return 1 if $_[1] eq 'KICK';
            return $_[4] eq '+b' ? $plus : $minus;
        };
        my $ctx=_ctx(bot=>$bot,command=>$case eq 'ban' ? 'ban' : 'kb',args=>['badnick','10m','75','fixture']);
        $case eq 'ban' ? channelBan_ctx($ctx) : channelKickBan_ctx($ctx);
        $cb->{dbh}=$dbh;
        if ($case eq 'unrelated') {
            $cb->add_ban(id_channel=>1,mask=>'*!*@other.example.org',ban_level=>75);
        }
        $dbh->{unban_row}=$cb->{added}[-1];
        channelUnban_ctx(_ctx(bot=>$bot,command=>'unban',args=>[$dbh->{unban_row}{id_channel_ban}]));
        $case eq 'refused' ? $minus->fail('write failed') : $minus->done;
        $case eq 'late_failure' ? $plus->fail('write failed') : $plus->done;
        my $active=$case eq 'refused' || $case eq 'unrelated';
        $assert->ok(!exists $bot->{_pending_ban_writes},"$case releases pending writes");
        $assert->is(join(',',@wire),$active ? '+b,-b,KICK' : '+b,-b',"$case late MODE kick decision");
        $assert->is(join(',',@audit),$case eq 'unrelated' ? 'unban,ban,kickban' : $active ? 'ban,kickban' : 'unban',"$case audit order");
        $assert->is(scalar @{$fullop->{calls}},$active ? 1 : 0,"$case delegation");
        $assert->is(scalar @notices,$active ? 2 : 1,"$case notices");
    }

    # MB1702: storage, MODE and KICK have independent completion points.
    {
        my $add = \&TestChannelBan::add_ban;
        my $remove = \&TestChannelBan::mark_removed;
        for my $case (qw(offline insert_die invalid_id mode_false mode_die mode_fail
                         mode_cancel correction_error correction_zero kick_fail success)) {
            my $fullop = TestFullopDelegation->new;
            my $dbh = TestChannelBanDBH->new(actor_level=>100,
                hostmasks=>{badnick=>'badnick!~evil@evil.example.org'});
            my ($bot,$irc,undef,$cb) = _make_test_bot(dbh=>$dbh,fullop=>$fullop);
            my $ctx = _ctx(bot=>$bot,command=>'kb',args=>['badnick','10m','75','fixture']);
            my ($mode,$kick) = (Future->new,Future->new);
            my (@wire,@audit);
            local *MockIRC::is_connected = sub { $case ne 'offline' };
            local *Mediabot::ChannelCommands::logBot = sub { push @audit, $_[3] };
            local *TestChannelBan::add_ban = sub {
                die "private insert diagnostic\n" if $case eq 'insert_die';
                return ('0E0',undef) if $case eq 'invalid_id';
                goto &$add;
            };
            local *TestChannelBan::mark_removed = sub {
                die "private correction diagnostic\n" if $case eq 'correction_error';
                return ('0E0',undef) if $case eq 'correction_zero';
                goto &$remove;
            };
            local *MockIRC::send_message = sub {
                my ($self,$cmd) = @_;
                push @wire,$cmd;
                return $kick if $cmd eq 'KICK';
                die "private transport diagnostic\n" if $case eq 'mode_die';
                return 0 if $case eq 'mode_false';
                return $mode;
            };

            channelKickBan_ctx($ctx);
            my $early = $case =~ /^(offline|insert_die|invalid_id)$/;
            if (!$early && $case !~ /^(mode_false|mode_die)$/) {
                $assert->is(join(',',@wire),'MODE',"$case waits for MODE before KICK");
                $assert->is(scalar(@audit)+scalar(@{$fullop->{calls}})+scalar(@{$irc->{sent_notices}}),
                    0,"$case pending MODE has no success side effects");
                if ($case eq 'success' || $case eq 'kick_fail') {
                    $mode->done;
                    $assert->is(join(',',@audit),'ban',"$case KICK audit waits for completion");
                    if ($case eq 'success') { $kick->done } else { $kick->fail('write failed') }
                } elsif ($case eq 'mode_cancel') {
                    $mode->cancel;
                } else {
                    $mode->fail('write failed');
                }
            }
            my $sent = $case eq 'success' || $case eq 'kick_fail';
            $assert->is(join(',',@wire),$early ? '' : $sent ? 'MODE,KICK' : 'MODE',"$case wire order");
            $assert->is(scalar(@{$cb->{added}}),$early ? 0 : 1,"$case insert count");
            $assert->is(scalar(@{$fullop->{calls}}),$sent ? 1 : 0,"$case delegation");
            $assert->is(join(',',@audit),$case eq 'success' ? 'ban,kickban' : $sent ? 'ban' : '',
                "$case audits completed writes only");
            my $corrected = $case =~ /^mode_/;
            $assert->is(scalar(@{$cb->{removed}}),$corrected ? 1 : 0,"$case correction count");
            my $text = join(' ',_notice_texts($irc));
            my $expected = $case eq 'offline' ? qr/IRC unavailable/
                : $early ? qr/storage unconfirmed/
                : $corrected ? qr/Ban #1 marked inactive/
                : !$sent ? qr/correction unconfirmed/
                : $case eq 'kick_fail' ? qr/KICK write failed.*remains active/
                : qr/Ban #1 added/;
            $assert->ok($text =~ $expected && $text !~ /private/,"$case private status without diagnostics");
        }
    }

};
