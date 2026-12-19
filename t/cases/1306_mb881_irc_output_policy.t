# Compare delivery payload independently of private queue lifetime metadata.
# Preserve the optional sender options (including ping stamps) in assertions.
sub payload_1306_1174 {
    my ($items) = @_;
    return [map {
        my @payload = @{$_}[0,1];
        push @payload, $_->[2] if defined $_->[2];
        \@payload;
    } @$items];
}

use strict;
use warnings;
use utf8;
use Test::More;
use Encode qw(encode);
use Scalar::Util qw(refaddr);
use IPC::Open3;
use Symbol qw(gensym);
use DBI;
use Mediabot::IRC::Output qw(privmsg action notice);
use Mediabot::CommandAsync ();
use Mediabot::ChannelCommands ();
use Mediabot::Context ();
use Mediabot::Channel ();
use MB881OutputFixture;
MB881OutputFixture::check_badword_read_contracts();
MB881OutputFixture::check_badword_write_contracts();
MB881OutputFixture::check_badword_channel_scope();

my @warnings_1073;
local $SIG{__WARN__}=sub {push @warnings_1073,@_};

for my $module (qw(Output Sender DeferredOutput)) {
    my $err = gensym;
    my $pid = open3(undef, my $out, $err, $^X, '-I.', '-It/lib', '-we',
        "require Mediabot::IRC::$module;" . q{
        die 'runtime dependency' if $INC{'Mediabot/Helpers.pm'} || $INC{'Mediabot/External/Claude.pm'};
        print 'loaded';});
    my $stdout = do {local $/; <$out>} // '';
    my $stderr = do {local $/; <$err>} // '';
    waitpid($pid, 0);
    is($?, 0, "$module loads without circular runtime imports");
    is($stdout, 'loaded', "$module does not eagerly load Helpers or Claude");
    is($stderr, '', "$module loads without redefinition diagnostics");
}

MB881OutputFixture::with_policy(sub {
    for my $row ([\&privmsg, 'privmsg'], [\&action, 'action'], [\&notice, 'notice']) {
        my ($send, $kind) = @$row;
        for my $target ('#test', '&local', '!safe', '+modeless', 'Nick') {
            my $bot = MB881OutputFixture::new_bot();
            $send->($bot, $target, '0');
            is(scalar @{$bot->{irc}{wire}}, 1, "$kind retains zero text and every historical target type");
            is($bot->{irc}{wire}[0]{target}, $target, "$kind preserves the target");
            is($bot->{irc}{wire}[0]{text}, $kind eq 'action' ? "\1ACTION 0\1" : '0', "$kind preserves its wire envelope");
        }
        for my $text ('é🙂' x 100, encode('UTF-8', 'é🙂' x 100)) {
            my $bot = MB881OutputFixture::new_bot();
            $send->($bot, 'Nick', $text);
            my @wire = @{$bot->{irc}{wire}};
            cmp_ok(scalar @wire, '>', 1, "$kind still splits long output");
            ok(!grep({length($_->{text}) > 400 || utf8::is_utf8($_->{text})} @wire), "$kind sends bounded encoded buffers");
            my $joined = join('', map {my $p = $_->{text}; $p =~ s/\A\x01ACTION |\x01\z//g if $kind eq 'action'; $p} @wire);
            is($joined, utf8::is_utf8($text) ? encode('UTF-8', $text) : $text, "$kind preserves complete UTF-8 content");
            my $expected = $kind eq 'privmsg' ? 'mediabot_privmsg_out_total' : $kind eq 'notice' ? 'mediabot_notice_out_total' : undef;
            is($expected ? $bot->{metrics}{counts}{$expected} : scalar keys %{$bot->{metrics}{counts}},
                $expected ? scalar @wire : 0, "$kind preserves its own metric convention");
        }
        my $bot = MB881OutputFixture::new_bot();
        $send->($bot, 'NickServ', 'identify account fixture-secret');
        like($bot->{irc}{wire}[0]{text}, qr/fixture-secret/, "$kind retains the actual service payload");
        unlike(join('\n', map {$_->[1]} @{$bot->{logger}{rows}}), qr/fixture-secret/, "$kind masks credentials at every log level");
        is(scalar @{$bot->{events}}, 0, "$kind private output does not create channel history");
        $bot = MB881OutputFixture::new_bot();
        $send->($bot, '#test', "one\r\ntwo\0tail");
        unlike(join('', map {$_->{text}} @{$bot->{irc}{wire}}), qr/[\r\n\0]/, "$kind keeps single-line wire sanitation");
        unlike(join('', map {$_->[1]} @{$bot->{logger}{rows}}), qr/[\r\n\0]/,
            "$kind sanitizes every log before emitting diagnostics");
        unlike(join('', map {join('', map {defined($_) && !ref($_) ? $_ : ''} @$_)} @{$bot->{events}}), qr/[\r\n\0]/,
            "$kind sanitizes history and console event text before recording it");
        $bot = MB881OutputFixture::new_bot();
        $send->($bot, undef, 'text'); $send->($bot, '#test', undef); $send->($bot, '#test', '');
        is(scalar @{$bot->{irc}{wire}}, 0, "$kind retains missing-target and empty-text guards");
    }

    for my $send (\&privmsg, \&action) {
        my $bot = MB881OutputFixture::new_bot();
        $bot->{policy}{NoColors} = 1;
        $send->($bot, '#test', "\x0304red\x0f \x02bold\x02");
        unlike($bot->{irc}{wire}[0]{text}, qr/[\x02\x03\x0f]/, 'NoColors still applies to public messages and actions');
        $bot = MB881OutputFixture::new_bot(); $bot->{dbh}{words} = ['BLOCKED'];
        $send->($bot, '#test', 'a blocked word');
        is_deeply([scalar @{$bot->{irc}{wire}},
            scalar(grep {$_->[0] eq 'history'} @{$bot->{events}}),
            scalar(grep {$_->[1] =~ /\[LIVE\]/} @{$bot->{logger}{rows}}),
            scalar(grep {$_->[0] eq 'console'} @{$bot->{events}}),
            $bot->{dbh}{finishes},$bot->{dbh}{queries}[0]{bind}],
            [0,0,0,1,1,['#test']],
            'fresh badword rejection keeps its diagnostic and bound-query cleanup without wire/history/LIVE');
        $bot = MB881OutputFixture::new_bot();
        $send->($bot, '#test', 'first'); $send->($bot, '#test', 'second');
        is(scalar @{$bot->{dbh}{queries}}, 1, 'badword cache is still reused');
        for my $failure (qw(prepare execute)) {
            $bot = MB881OutputFixture::new_bot(); $bot->{dbh}{failure} = $failure;
            $send->($bot, '#test', 'legacy fallback');
            is_deeply([scalar @{$bot->{irc}{wire}},
                $bot->{metrics}{counts}{mediabot_db_query_errors_total},$bot->{dbh}{finishes},
                exists($bot->{_badword_cache}{'#test'})?1:0],
                [1,1,$failure eq 'execute'?1:0,0],
                'initial DB failure retains diagnostic-and-send behavior and cleanup without caching a failed read');
        }
    }
    my $bot = MB881OutputFixture::new_bot(); $bot->{policy}{NoColors} = 1;
    notice($bot, '#test', "\x0304red\x0f");
    is($bot->{irc}{wire}[0]{text}, "\x0304red\x0f", 'NOTICE retains its distinct historical color behavior');
    $bot = MB881OutputFixture::new_bot(); $bot->{policy}{AntiFlood} = 1; $bot->{blocked} = 1;
    is(privmsg($bot, '#test', 'ephemeral', {no_defer => 1}), 0, 'no_defer keeps explicit rejection while flooded');
    ok(!exists $bot->{_flood_outq}, 'no_defer cannot create queued work');
    is(privmsg($bot, '#test', 'durable'), 1, 'ordinary flood deferral retains its acceptance result');
    is_deeply(payload_1306_1174($bot->{_flood_outq}{'#test'}{items}), [['privmsg', 'durable']], 'ordinary output reaches the same deferred state');
});

# A news worker can finish while its final channel write is still flood-paced.
# Drain twice to cover a retry and keep ordinary successor output in order.
{
    use Mediabot::AI::ConversationRuntimeState ();
    { package MB1537::Loop; sub add {1} sub remove {1} }
    no warnings qw(redefine once);
    local *MB881::IRC::is_connected = sub {1};
    local *Mediabot::Helpers::_arm_flood_drain = sub {1};
    MB881OutputFixture::with_policy(sub {
        for my $mode (qw(current rejoined reconnected replaced)) {
            my $bot = MB881OutputFixture::new_bot();
            $bot->{loop} = bless {}, 'MB1537::Loop';
            my $state = $bot->{wit_runtime_state} = Mediabot::AI::ConversationRuntimeState->new;
            $state->mark_connected;
            $state->mark_joined('#test');
            $bot->{policy}{AntiFlood} = 1;
            $bot->{blocked} = 1;
            my $binding = Mediabot::CommandAsync::_delivery_binding($bot, '#test');
            Mediabot::CommandAsync::_replay_intents($bot, [['privmsg', '#test', 'bulletin']],
                'actualites', $bot->{irc}, $binding);
            Mediabot::Helpers::_drain_flood_queue($bot, '#test');
            is(scalar @{$bot->{_flood_outq}{'#test'}{items}}, 1, "$mode: blocked news survives one retry");
            is_deeply($bot->{irc}{wire}, [], "$mode: nothing sent while blocked");
            if ($mode eq 'replaced') {
                my $previous = $bot->{irc};
                $state->mark_disconnected;
                $bot->{irc} = bless {wire => []}, 'MB881::IRC';
                $state->mark_connected;
                $state->mark_joined('#test');

                my $current = Mediabot::CommandAsync::_delivery_binding($bot, '#test');
                Mediabot::CommandAsync::_replay_intents($bot, [['privmsg', '#test', 'fresh bulletin']],
                    'actualites', $bot->{irc}, $current);
                is_deeply($bot->{irc}{wire}, [], 'new bulletin waits for AntiFlood on the replacement connection');
                $bot->{blocked} = 0;
                Mediabot::Helpers::_drain_flood_queue($bot, '#test') for 1..3;
                is_deeply($previous->{wire}, [], 'retired connection receives neither bulletin');
                is_deeply([map { [$_->{target}, $_->{text}] } @{$bot->{irc}{wire}}],
                    [['#test', 'fresh bulletin']], 'replacement connection receives only its bulletin, once');
                next;
            }
            if ($mode eq 'rejoined') {
                $state->mark_left('#test');
                $state->mark_joined('#test');
            } elsif ($mode eq 'reconnected') {
                $state->mark_disconnected;
                $state->mark_connected;
                $state->mark_joined('#test');
            }
            # Exercise invalidation on a timer tick with no new enqueue, too.
            if ($mode eq 'reconnected') {
                $bot->{blocked} = 0;
                Mediabot::Helpers::_drain_flood_queue($bot, '#test');
                is_deeply($bot->{irc}{wire}, [], 'reconnect alone suppresses the deferred bulletin');
            }
            Mediabot::Helpers::botPrivmsg($bot, '#test', 'new message');
            $bot->{blocked} = 0;
            Mediabot::Helpers::_drain_flood_queue($bot, '#test') for 1..2;
            my @expected = $mode eq 'current' ? ('bulletin', 'new message') : ('new message');
            is_deeply([map { [$_->{target}, $_->{text}] } @{$bot->{irc}{wire}}],
                [map { ['#test', $_] } @expected], "$mode: only current replies reach the channel");
        }
    });
}

my @leaked;
{
    no warnings 'redefine';
    local *Mediabot::Helpers::botPrivmsg = sub {push @leaked, [@_]; 1};
    local *Mediabot::Helpers::botAction = sub {push @leaked, [@_]; 1};
    local *Mediabot::Helpers::botNotice = sub {push @leaked, [@_]; 1};
    my $options = {no_defer => 1};
    is(privmsg({}, '#test', 'options', $options), 1, 'public API resolves the legacy facade at call time');
    is(refaddr($leaked[-1][3]), refaddr($options), 'public API forwards the original option object');
    @leaked = ();
    my ($intents, $truncated, $ok, $error) = Mediabot::CommandAsync::_collect_intents_run(sub {
        privmsg({}, '#test', 'imported'); action({}, '#test', 'imported action'); notice({}, 'nick', 'imported notice');
        Mediabot::IRC::Output::privmsg({}, '#test', 'qualified');
        Mediabot::IRC::Output::action({}, '#test', 'qualified action');
        Mediabot::IRC::Output::notice({}, 'nick', 'qualified notice');
        1;
    });
    ok($ok && !defined($error), 'actual worker collector accepts imported and qualified API calls');
    is_deeply([map {$_->[0]} @$intents], [qw(privmsg action notice privmsg action notice)], 'worker collector preserves kinds and order');
    is(scalar @leaked, 0, 'public API cannot bypass worker output capture');
}
# Fault injection delegates SQL, rows and DBI error/exception behavior to SQLite.
# finish deliberately clears err, so the reader must decide before cleanup.
{
    package MB1073::DBI;our @ISA=('DBI');
    package MB1073::DBI::db;our @ISA=('DBI::db');
    sub prepare {
        my ($db,$sql,@args)=@_;
        my $read=$sql=~/SELECT\s+badword\s+FROM\s+CHANNEL\b/i;
        $db->{private_reads}++ if $read;
        return $db->set_err(1901,'private badword prepare detail')
            if $read && ($db->{private_fault}//'') eq 'prepare';
        my $sth=$db->SUPER::prepare($sql,@args);
        $sth->{private_read}=$read?1:0 if $sth;
        $sth->{private_lookup}=$sql=~/^SELECT id_badwords(?:, badword)? FROM BADWORDS WHERE id_channel\s*=/ ? 1:0 if $sth;
        $db->{private_lookup_writes}++ if $db->{private_lookup_trace} && $sql =~ /^(?:INSERT INTO|DELETE FROM) BADWORDS/;
        return $sth;
    }
    package MB1073::DBI::st;our @ISA=('DBI::st');
    sub execute {
        my ($sth,@bind)=@_;
        $sth->{private_rows}=0;
        if ($sth->{private_read}) {
            $sth->{Database}{private_bind}=\@bind;
            return $sth->set_err(1902,'private badword execute detail')
                if ($sth->{Database}{private_fault}//'') eq 'execute';
        }
        return $sth->SUPER::execute(@bind);
    }
    sub fetchrow_hashref {
        my ($sth,@args)=@_;
        my $lookup_fault=$sth->{private_lookup} ? $sth->{Database}{private_lookup_fault}//'' : '';
        return $sth->set_err(1915,'private command fetch detail') if $lookup_fault eq 'empty';
        my $fault=$sth->{Database}{private_fault}//'';
        return $sth->set_err(1903,'private badword fetch detail')
            if $sth->{private_read} && ($fault eq 'fetch_first'
                || ($fault eq 'fetch_after_one' && $sth->{private_rows}));
        my $row=$sth->SUPER::fetchrow_hashref(@args);
        $sth->{private_rows}++ if $row;
        $sth->set_err(1916,'private command row diagnostic') if $lookup_fault eq 'row';
        return $row;
    }
    sub finish {
        my ($sth)=@_;
        if ($sth->{private_lookup}) {
            $sth->{Database}{private_lookup_finishes}++;
            $sth->set_err(undef,undef);
        }
        if ($sth->{private_read}) {
            $sth->{Database}{private_finishes}++;
            $sth->set_err(undef,undef);
        }
        return $sth->SUPER::finish;
    }
}
$INC{'MB1073/DBI.pm'}=__FILE__;
sub native_1073 {
    my ($raise)=@_;
    my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',{
        RootClass=>'MB1073::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1,sqlite_unicode=>1});
    $db->do('CREATE TABLE CHANNEL(id_channel INTEGER,name TEXT COLLATE NOCASE)');
    $db->do(q{INSERT INTO CHANNEL VALUES(1,'#test'),(2,'#else')});
    $db->do('CREATE TABLE BADWORDS(id_badwords INTEGER PRIMARY KEY,id_channel INTEGER,badword TEXT)');
    $db->do(q{INSERT INTO BADWORDS(id_channel,badword) VALUES(1,'BLOCKED'),(1,'oldextra'),(2,'foreign')});
    my $bot=MB881OutputFixture::new_bot();$bot->{dbh}=$db;
    return ($bot,$db);
}
MB881OutputFixture::with_policy(sub {
    for my $entry ([\&privmsg,'PRIVMSG'],[\&action,'ACTION']) {
        my ($send,$kind)=@$entry;
        for my $raise (0,1) {
            my (@actual,@expected);
            for my $fault (qw(prepare execute fetch_first fetch_after_one)) {
                my ($bot,$db)=native_1073($raise);
                $send->($bot,'#test','warmup');
                my $old=$bot->{_badword_cache}{'#test'};
                $old->{ts}-=301;my $expired=$old->{ts};
                $db->do(q{DELETE FROM BADWORDS WHERE id_channel=1});
                $db->do(q{INSERT INTO BADWORDS(id_channel,badword) VALUES(1,'partial'),(1,'newonly')});
                $bot->{irc}{wire}=[];$bot->{events}=[];$bot->{logger}{rows}=[];
                my $finished=$db->{private_finishes}//0;
                $db->{private_fault}=$fault;
                my $ok=eval {$send->($bot,'#test','blocked');1};
                my $current=$bot->{_badword_cache}{'#test'};
                my $failed=[
                    $ok?1:0,scalar @{$bot->{irc}{wire}},
                    scalar(grep {$_->[0] eq 'history'} @{$bot->{events}}),
                    scalar(grep {$_->[1]=~/\[LIVE\]/} @{$bot->{logger}{rows}}),
                    refaddr($current)==refaddr($old)?1:0,$current->{ts}==$expired?1:0,
                    [sort @{$current->{words}}],$bot->{metrics}{counts}{mediabot_db_query_errors_total}//0,
                    ($db->{private_finishes}//0)-$finished,
                    scalar(grep {$_->[1]=~/private badword/} @{$bot->{logger}{rows}})];
                $db->{private_fault}='';
                $ok=eval {$send->($bot,'#test','newonly');$send->($bot,'#test','blocked');1};
                my $recovered=$bot->{_badword_cache}{'#test'};
                push @actual,[$fault,$failed,$ok?1:0,scalar @{$bot->{irc}{wire}},
                    [sort @{$recovered->{words}}],$recovered->{ts}>$expired?1:0,$db->{private_bind}];
                push @expected,[$fault,[1,0,0,0,1,1,['blocked','oldextra'],1,$fault eq 'prepare'?0:1,0],
                    1,1,['newonly','partial'],1,['#test']];
                $db->disconnect;
            }
            is_deeply(\@actual,\@expected,
                "$kind RaiseError=$raise: failed/partial refresh retains confirmed rules and age, cleans up and retries successfully");
        }
        my ($bot,$db)=native_1073(1);
        $send->($bot,'#test','warmup');$bot->{_badword_cache}{'#test'}{ts}-=301;
        $db->do(q{DELETE FROM BADWORDS WHERE id_channel=1});
        $send->($bot,'#test','blocked');$send->($bot,'#test','foreign');
        is_deeply([scalar @{$bot->{irc}{wire}},$bot->{_badword_cache}{'#test'}{words},
            $db->{private_reads},$db->{private_finishes},$db->{private_bind}],
            [3,[],2,2,['#test']],
            "$kind: a confirmed empty result replaces old rules and is reused without importing another channel's rules");
        $db->disconnect;
    }
    for my $raise (0,1) {
        my (@actual,@expected);
        for my $send (\&privmsg,\&action) {
            my ($bot,$db)=native_1073($raise);$db->{private_fault}='fetch_first';
            my $ok=eval {$send->($bot,'#test','legacy fallback');1};
            my $initial=[$ok?1:0,scalar @{$bot->{irc}{wire}},
                exists($bot->{_badword_cache}{'#test'})?1:0,
                $bot->{metrics}{counts}{mediabot_db_query_errors_total}//0,$db->{private_finishes}//0];
            $db->{private_fault}='';$send->($bot,'#test','blocked');
            push @actual,[$initial,scalar @{$bot->{irc}{wire}},
                [sort @{$bot->{_badword_cache}{'#test'}{words}}],$db->{private_finishes}];
            push @expected,[[1,1,0,1,1],1,['blocked','oldextra'],2];
            $db->disconnect;
        }
        is_deeply(\@actual,\@expected,
            "RaiseError=$raise: initial fetch failure retains legacy send behavior but cannot suppress the next real read");
    }
});
# MB1098: channel spelling is a wire property, not a second cache identity.
# Reuse the native SQL/error fixture and output seams above; no extra child.
{
    package MB1098::Master;
    sub is_authenticated {1}
    sub has_level {$_[1] eq 'Master'}
}
sub command_1098 {
    my ($bot,$operation,$channel,$word)=@_;
    my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'operator',channel=>'#test',
        command=>$operation,args=>[$channel,$word]);
    $ctx->{user}=bless {},'MB1098::Master';$ctx->{_user_fetched}=1;
    return $operation eq 'addbadword'
        ? Mediabot::ChannelCommands::channelAddBadword_ctx($ctx)
        : Mediabot::ChannelCommands::channelRemBadword_ctx($ctx);
}
MB881OutputFixture::with_policy(sub {
    no warnings 'redefine';
    local *Mediabot::ChannelCommands::botNotice=sub {1};
    local *Mediabot::ChannelCommands::logBot=sub {1};
    for my $raise (0,1) {
        my (@actual,@expected);
        for my $send (\&privmsg,\&action) {
            for my $expired (0,1) {
                for my $fault (qw(prepare execute fetch_first fetch_after_one)) {
                    my ($bot,$db)=native_1073($raise);
                    $send->($bot,'#tEsT','warmup');
                    my $old=$bot->{_badword_cache}{'#test'} // $bot->{_badword_cache}{'#tEsT'};
                    $old->{ts}-=301 if $expired;my $ts=$old->{ts};
                    $bot->{irc}{wire}=[];$bot->{events}=[];$bot->{logger}{rows}=[];
                    $db->{private_fault}=$fault;
                    my $ok=eval {$send->($bot,'#TEST','blocked');1};
                    push @actual,[$ok?1:0,scalar @{$bot->{irc}{wire}},
                        scalar(grep {$_->[0] eq 'history'} @{$bot->{events}}),
                        scalar(grep {$_->[1]=~/\[LIVE\]/} @{$bot->{logger}{rows}}),
                        [sort keys %{$bot->{_badword_cache}}],
                        refaddr($bot->{_badword_cache}{'#test'} // {})==refaddr($old)?1:0,
                        $old->{ts}==$ts?1:0,$db->{private_reads},
                        $bot->{metrics}{counts}{mediabot_db_query_errors_total}//0,
                        $db->{private_bind}];
                    push @expected,[1,0,0,0,['#test'],1,1,1+$expired,$expired,
                        [$expired && $fault ne 'prepare'?'#TEST':'#tEsT']];
                    $db->disconnect;
                }
            }
        }
        is_deeply(\@actual,\@expected,
            "RaiseError=$raise: mixed-case PRIVMSG/ACTION share fresh and expired rules, including every read failure");

        @actual=();@expected=();
        for my $send (\&privmsg,\&action) {
            my ($bot,$db)=native_1073($raise);
            $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>1,name=>'#TeSt'});
            $db->do('DELETE FROM BADWORDS WHERE id_channel=1');
            $send->($bot,'#tEsT','blocked');
            $send->($bot,'#ElSe','foreign'); # Another channel keeps its own rules.
            my $other=$bot->{_badword_cache}{'#else'};
            my $added=command_1098($bot,'addbadword','#TEST','blocked');
            my $invalidated=!exists $bot->{_badword_cache}{'#test'};
            $send->($bot,'#tEsT','blocked');
            my $confirmed=$bot->{_badword_cache}{'#test'};
            my $before=$db->{private_reads};
            command_1098($bot,'addbadword','#TeST','blocked'); # Existing: no write/invalidation.
            my $same=defined($confirmed) && refaddr($confirmed)==refaddr($bot->{_badword_cache}{'#test'} // {});
            $send->($bot,'#TEST','blocked');
            my $blocked=scalar @{$bot->{irc}{wire}};
            my $removed=command_1098($bot,'rembadword','#TEst','blocked');
            my $cleared=!exists $bot->{_badword_cache}{'#test'};
            $send->($bot,'#tEsT','blocked');
            my $empty=$bot->{_badword_cache}{'#test'};
            command_1098($bot,'rembadword','#TEST','blocked'); # Missing: no write/invalidation.
            my $missing_same=defined($empty) && refaddr($empty)==refaddr($bot->{_badword_cache}{'#test'} // {});
            $send->($bot,'#TEST','allowed');
            my $accepted_targets=[map {$_->{target}} @{$bot->{irc}{wire}}];
            my $history_targets=[map {$_->[4]} grep {$_->[0] eq 'history'} @{$bot->{events}}];
            my $reads=$db->{private_reads};my $last_bind=$db->{private_bind};
            my @failed_writes;
            for my $operation ('addbadword','rembadword') {
                $db->do(q{INSERT INTO BADWORDS(id_channel,badword) VALUES(1,'blocked')})
                    if $operation eq 'rembadword';
                $bot->{_badword_cache}{'#test'}{ts}-=301;
                $send->($bot,'#TEST','warmup');
                my $cache=$bot->{_badword_cache}{'#test'};
                my $verb=$operation eq 'addbadword'?'INSERT':'DELETE';
                $db->do("CREATE TRIGGER refuse_write BEFORE $verb ON BADWORDS BEGIN SELECT RAISE(ABORT,'fixture write refused'); END");
                my $ok=eval {command_1098($bot,$operation,'#TeST','blocked');1};
                push @failed_writes,[$ok?1:0,
                    refaddr($cache)==refaddr($bot->{_badword_cache}{'#test'} // {})?1:0,
                    $db->selectrow_array('SELECT COUNT(*) FROM BADWORDS WHERE id_channel=1')];
                $db->do('DROP TRIGGER refuse_write');
            }
            # The failed-write probes emit their own warmup lines; retain the
            # successful mutation observations separately from those controls.
            push @actual,[$added?1:0,$invalidated?1:0,$same?1:0,$blocked,
                $removed?1:0,$cleared?1:0,$missing_same?1:0,
                $accepted_targets,$history_targets,
                [sort keys %{$bot->{_badword_cache}}],
                defined($other) && refaddr($other)==refaddr($bot->{_badword_cache}{'#else'} // {})?1:0,
                $reads,$before,$last_bind,\@failed_writes];
            push @expected,[1,1,1,1,1,1,1,['#tEsT','#tEsT','#TEST'],
                ['#tEsT','#tEsT','#TEST'],['#else','#test'],1,4,3,['#tEsT'],
                [[$raise?0:1,1,0],[$raise?0:1,1,1]]];
            $db->disconnect;
        }
        is_deeply(\@actual,\@expected,
            "RaiseError=$raise: native add/remove invalidates all channel spellings immediately; no-ops, isolation and wire/history targets remain intact");
    }
});
# MB1374: a failed command fetch must not authorize INSERT/DELETE, report a
# normal no-op, or invalidate working output rules. Reuse native SQLite/DBI.
MB881OutputFixture::with_policy(sub {
    no warnings 'redefine';
    my (@notices,@audit);
    local *Mediabot::ChannelCommands::botNotice=sub {push @notices,[@_[1,2]];1};
    local *Mediabot::ChannelCommands::logBot=sub {push @audit,[@_[2..4]];1};
    for my $op (qw(addbadword rembadword)) {
        for my $raise (0,1) {
            for my $fault (qw(empty row)) {
                my (@failed,@expected_failed,@recovered,@expected_recovered);
                for my $private (0,1) {
                    for my $present (0,1) {
                        my ($bot,$db)=native_1073($raise);
                        $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>1,name=>'#TeSt'});
                        $db->do(q{INSERT INTO BADWORDS(id_channel,badword) VALUES(1,'café noir')}) if $present;
                        privmsg($bot,'#test','warmup');privmsg($bot,'#else','warmup');
                        my %cache=%{$bot->{_badword_cache}};
                        my $before=$db->selectall_arrayref('SELECT * FROM BADWORDS ORDER BY id_badwords');
                        $bot->{irc}{wire}=[];$bot->{events}=[];$bot->{logger}{rows}=[];
                        @notices=();@audit=();
                        $db->{private_lookup_trace}=1;$db->{private_lookup_fault}=$fault;
                        my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'operator',
                            channel=>$private?'operator':'#TeST', command=>$op,
                            args=>[$private?('#TeST'):(),'café','noir']);
                        $ctx->{user}=bless {},'MB1098::Master';$ctx->{_user_fetched}=1;
                        my $call=$op eq 'addbadword' ? \&Mediabot::ChannelCommands::channelAddBadword_ctx
                            : \&Mediabot::ChannelCommands::channelRemBadword_ctx;
                        my $ok=eval {$call->($ctx);1};
                        push @failed,[$ok?1:0,$db->selectall_arrayref('SELECT * FROM BADWORDS ORDER BY id_badwords'),
                            $db->{private_lookup_writes}//0,$db->{private_lookup_finishes}//0,
                            [map {refaddr($cache{$_})==refaddr($bot->{_badword_cache}{$_}//{})?1:0} ('#test','#else')],
                            [@notices],[@audit],[@{$bot->{irc}{wire}}],[@{$bot->{events}}],[@{$bot->{logger}{rows}}]];
                        my $method=$op eq 'addbadword'?'channelAddBadword_ctx':'channelRemBadword_ctx';
                        push @expected_failed,[1,$before,0,1,[1,1],[['operator','Database error.']],[],[],[],
                            [[1,"$method() badword lookup failed."]]];
                        $db->{private_lookup_fault}='';@notices=();@audit=();$bot->{logger}{rows}=[];
                        my $ret=$call->($ctx);
                        my $mutates=$op eq 'addbadword' ? !$present : $present;
                        my $wanted=$op eq 'addbadword' ? 1 : 0;
                        my $reply=$op eq 'addbadword'
                            ? ($present ? "Badword [4] 'café noir' is already defined on #TeST" : "Added badword 'café noir' to #TeST")
                            : ($present ? "Removed badword 'café noir' from #TeST" : "Badword 'café noir' is not set on #TeST");
                        push @recovered,[$ret?1:0,$db->selectrow_array(q{SELECT COUNT(*) FROM BADWORDS WHERE id_channel=1 AND badword='café noir'}),
                            $db->{private_lookup_writes}//0,$db->{private_lookup_finishes},
                            exists($bot->{_badword_cache}{'#test'})?1:0,
                            refaddr($cache{'#else'})==refaddr($bot->{_badword_cache}{'#else'})?1:0,
                            [@notices],scalar @audit,[@{$bot->{logger}{rows}}]];
                        push @expected_recovered,[$mutates?1:0,$wanted,$mutates?1:0,2,$mutates?0:1,1,
                            [['operator',$reply]],$op eq 'addbadword'||$present?1:0,[]];
                        $db->disconnect;
                    }
                }
                is_deeply(\@failed,\@expected_failed,"$op RaiseError=$raise $fault: failed fetch preserves rows and rules without writes, false no-op or audit");
                is_deeply(\@recovered,\@expected_recovered,"$op RaiseError=$raise $fault: same-handle recovery retains real mutation/no-op behavior and private/public targets");
            }
        }
    }
});
# MB1099: fixed ping text, with deterministic monotonic time and no sleep.
require Mediabot::Mediabot;
sub ping_bot_1099 {
    my $bot=Mediabot->new({});my $output=MB881OutputFixture::new_bot();
    $bot->{$_}=$output->{$_} for qw(policy blocked events logger irc metrics dbh);
    return $bot;
}
{
    # Compile the actual ingress wrapper, replacing only its application body.
    # Its local variable, timing, return context and exception unwinding are real.
    my $source=do {open my $f,'<:encoding(UTF-8)','mediabot.pl' or die $!;local $/;<$f>};
    my ($wrapper)=$source=~/(sub on_message_PRIVMSG \{.*?^\})/ms;
    die 'missing PRIVMSG ingress wrapper' unless $wrapper;
    eval 'package MB1099::Boundary; our ($mediabot,$body);'
        .'sub _on_message_PRIVMSG_body {return $body->(@_)} '.$wrapper;
    die $@ if $@;
}
MB881OutputFixture::with_policy(sub {
    no warnings qw(redefine once);
    my $now=100;
    local *Time::HiRes::clock_gettime=sub {$now};
    my ($channel_block,$nick_block,$cooldown)=(0,0,0);
    local *Mediabot::checkChanFlood=sub {$channel_block};
    local *Mediabot::checkNickFlood=sub {$nick_block};
    local *Mediabot::checkCmdCooldown=sub {$cooldown};
    my (@actual,@expected);
    for my $context (qw(void scalar list)) {
        my $bot=ping_bot_1099();$bot->{_privmsg_received_at}=7;
        local $MB1099::Boundary::mediabot=$bot;
        my @inside;
        local $MB1099::Boundary::body=sub {
            push @inside,[!defined(wantarray)?'void':wantarray?'list':'scalar',
                $bot->{_privmsg_received_at}];
            return wantarray?(11,22):11;
        };
        my @result;
        if ($context eq 'void') {MB1099::Boundary::on_message_PRIVMSG(undef,undef,{});}
        elsif ($context eq 'scalar') {@result=scalar MB1099::Boundary::on_message_PRIVMSG(undef,undef,{});}
        else {@result=MB1099::Boundary::on_message_PRIVMSG(undef,undef,{});}
        push @actual,[\@inside,\@result,$bot->{_privmsg_received_at}];
        push @expected,[[[$context,100]],$context eq 'void'?[]:$context eq 'scalar'?[11]:[11,22],7];
    }
    {
        my $bot=ping_bot_1099();$bot->{_privmsg_received_at}=7;
        local $MB1099::Boundary::mediabot=$bot;
        my @inside;my $depth=0;
        local $MB1099::Boundary::body=sub {
            push @inside,$bot->{_privmsg_received_at};
            if (!$depth++) {
                $now=101;eval {MB1099::Boundary::on_message_PRIVMSG(undef,undef,{})};
                push @inside,$bot->{_privmsg_received_at};
                die "outer fixture failure\n";
            }
            die "inner fixture failure\n";
        };
        my $ok=eval {MB1099::Boundary::on_message_PRIVMSG(undef,undef,{});1};
        push @actual,[\@inside,$ok?1:0,$@ eq "outer fixture failure\n"?1:0,$bot->{_privmsg_received_at}];
        push @expected,[[100,101,100],0,1,7];$now=100;
    }
    is_deeply(\@actual,\@expected,
        'ping ingress preserves scalar/list/void dispatch and restores receipt stamps after nested messages and exceptions');

    @actual=();@expected=();
    for my $target ('#MiXeD','&local','!safe','+modeless') {
        my $bot=ping_bot_1099();$bot->{_privmsg_received_at}=7;
        my $entry=$bot->commands->command_for('ping','public');
        # Simulate incoming processing + plugin observation + native SQL time.
        $bot->events->on('public_command_observed',sub {$now+=0.234});
        my $prepare=MB881::DBH->can('prepare');
        local *MB881::DBH::prepare=sub {$now+=0.100;return $prepare->(@_)};
        local $MB1099::Boundary::mediabot=$bot;
        local $MB1099::Boundary::body=sub {
            $now+=1;
            $bot->mbCommandPublic(undef,$target,'Alice',0,'PING');
        };
        MB1099::Boundary::on_message_PRIVMSG(undef,undef,{});
        my ($history)=grep {$_->[0] eq 'history'} @{$bot->{events}};
        push @actual,[$bot->{irc}{wire}[0]{target},$bot->{irc}{wire}[0]{text},
            $history->[5],$bot->{_privmsg_received_at},
            $entry->{metadata}{syntax},$entry->{metadata}{migration_fallback}//0,
            $bot->{metrics}{counts}{mediabot_privmsg_out_total}];
        push @expected,[$target,'POng ! [1.334s]','POng ! [1.334s]',7,'ping',0,1];
        $now=100;
    }
    # A non-IRC direct dispatch gets a fresh start, rather than a previous ping's stamp.
    {
        my $bot=ping_bot_1099();$now=20;
        $bot->events->on('public_command_observed',sub {$now+=0.250});
        $bot->mbCommandPublic(undef,'#test','Alice',0,'ping');
        $now=50;$bot->mbCommandPublic(undef,'#test','Alice',0,'ping');
        push @actual,[[map {$_->{text}} @{$bot->{irc}{wire}}],defined($bot->{_privmsg_received_at})?1:0];
        push @expected,[['POng ! [0.250s]','POng ! [0.250s]'],0];
    }
    is_deeply(\@actual,\@expected,
        'registry ping measures ingress, hooks and SQL preparation for all channel prefixes, with exact wire/history text and fresh direct-dispatch clocks');

    {
        my $bot=ping_bot_1099();$bot->{policy}{AntiFlood}=1;$bot->{blocked}=1;
        $now=100;$bot->{_privmsg_received_at}=100;
        $bot->mbCommandPublic(undef,'#test','Alice',0,'ping');
        my $queued=payload_1306_1174($bot->{_flood_outq}{'#test'}{items});
        privmsg($bot,'#test','after');
        $now=102;Mediabot::Helpers::_drain_flood_queue($bot,'#test'); # Still flooded: retain stamp and head.
        my $reflood=payload_1306_1174($bot->{_flood_outq}{'#test'}{items});
        $now=103.334;$bot->{blocked}=0;
        Mediabot::Helpers::_drain_flood_queue($bot,'#test');
        Mediabot::Helpers::_drain_flood_queue($bot,'#test');
        is_deeply([$queued,$reflood,[map {$_->{text}} @{$bot->{irc}{wire}}],
            $bot->{_flood_outq}{'#test'}{items}],
            [[['privmsg','POng ! [0.000s]',{ping_started_at=>100}]],
             [['privmsg','POng ! [0.000s]',{ping_started_at=>100}],['privmsg','after']],
             ['POng ! [3.334s]','after'],[]],
            'AntiFlood retains only the scalar ping stamp across reflooding, includes queue wait and preserves FIFO/delivery payload independently of expiry metadata');
    }
    @actual=();@expected=();
    for my $guard (qw(channel nick cooldown badword)) {
        my $bot=ping_bot_1099();$bot->{_privmsg_received_at}=100;$now=101.334;
        $channel_block=$guard eq 'channel';$nick_block=$guard eq 'nick';$cooldown=$guard eq 'cooldown'?1:0;
        # Check filtering of the final measured text, not its zero placeholder.
        $bot->{dbh}{words}=['1.334'] if $guard eq 'badword';
        $bot->mbCommandPublic(undef,'#test','Alice',0,'ping');
        push @actual,[scalar(grep {$_->{kind} eq 'privmsg'} @{$bot->{irc}{wire}}),
            scalar(grep {$_->[0] eq 'history'} @{$bot->{events}})];
        push @expected,[0,0];
    }
    ($channel_block,$nick_block,$cooldown)=(0,0,0);
    for my $started (undef,{},'NaN','1e1000','-1','9'x1000) {
        my $bot=ping_bot_1099();
        privmsg($bot,'#test','POng ! [0.000s]',{ping_started_at=>$started});
        push @actual,$bot->{irc}{wire}[0]{text};push @expected,'POng ! [0.000s]';
    }
    {
        my $bot=ping_bot_1099();$now=100;
        privmsg($bot,'#test','ordinary',{ping_started_at=>99});
        privmsg($bot,'#test','POng ! [0.000s]',{ping_started_at=>101});
        push @actual,[map {$_->{text}} @{$bot->{irc}{wire}}];push @expected,['ordinary','POng ! [0.000s]'];
    }
    is_deeply(\@actual,\@expected,
        'ping obeys channel/nick/cooldown/badword guards; malformed stamps and clock regressions cannot alter ordinary output or emit negative durations');
});
# MB1844: only the connection-owning process may admit live channel output.
{
    require Mediabot::IRC::OutputRules;
    require Mediabot::Metrics;
    no warnings qw(once redefine);
    local *MB881::IRC::is_connected = sub { 1 };
    local *MB1844::Loop::watch_time = sub {
        my ($loop,%args) = @_;
        push @$loop, $args{code};
        return 1;
    };
    my @jobs;
    local *Mediabot::AsyncWorker::start = sub { shift; push @jobs, {@_}; 1 };
    local *Mediabot::Helpers::logBotAction = sub { 1 };
    local *Mediabot::Helpers::noticeConsoleChan = sub { 1 };
    my $reads = 0;
    local *Mediabot::Helpers::current_dbh = sub { ++$reads; die "parent SQL" };
    my $bot = MB881OutputFixture::new_bot();
    $bot->{loop} = bless [], 'MB1844::Loop';
    $bot->{metrics} = Mediabot::Metrics->new(enabled=>1);
    $bot->{channels}{'#test'} = Mediabot::Channel->new({id=>12,name=>'#Test'});
    $bot->{_output_rules_pid} = $$;
    my @names = map { "mediabot_output_rule_${_}_total" }
        qw(successes errors discards immediate_misses);
    my $counters = sub { [map { scalar $bot->{metrics}->get($_) } @names] };
    my $initial = $bot->{metrics}->render_prometheus;
    for my $name (@names) {
        like($initial,qr/^# TYPE \Q$name\E counter$/m,"$name is a counter");
        is_deeply([grep { /^\Q$name\E(?: |\{)/ } split /\n/, $initial],
            ["$name 0"], "$name starts at zero without labels");
    }
    my $invalidate = sub { Mediabot::IRC::OutputRules::invalidate($bot,'#TEST') };
    my $flush = sub { shift(@{$bot->{loop}})->() };
    my $wire = $bot->{irc}{wire};
    my $rules = {nocolors=>1, antiflood=>1, words=>['blocked'],
        params=>{nbmsg_max=>10,duration=>30,timetowait=>60}};
    my $reply = {ok=>1,value=>{'#test'=>$rules}};
    ok(!privmsg($bot,'#test','rss',{no_defer=>1}), 'cold RSS has no acknowledgement');
    ok(privmsg($bot,'#Test',"\x02first\x02"), 'ordinary cold message queued');
    action($bot,'#Test','second');
    privmsg($bot,'#test','blocked');
    is(scalar @{$bot->{loop}},1,'one load shared across casing and message types');
    $flush->();
    is(scalar @jobs,1,'one worker');
    is_deeply($wire,[],'no delivery before confirmation');
    my $done = shift(@jobs)->{on_done};
    $done->($reply) for 1..2;
    is_deeply([map {$_->{text}} @$wire],['first',"\1ACTION second\1"],
        'ordered delivery with NoColors, badword filtering and no duplicate completion');
    ok(privmsg($bot,'#test','rss',{no_defer=>1}), 'warm RSS writes immediately');
    is($wire->[-1]{text},'rss','exactly the caller retry reached transport');
    is_deeply($counters->(),[1,0,0,1],'shared load counts once despite duplicate reply and warm sends');
    $bot->{_output_rules}{'#test'}{expires}=0;
    privmsg($bot,'#test','blocked');
    privmsg($bot,'#test','fallback');
    $flush->();
    shift(@jobs)->{on_done}->({ok=>0});
    is_deeply([map {$_->{text}} @$wire],['first',"\1ACTION second\1",'rss','fallback'],
        'failed refresh keeps previously confirmed filters and budgets');
    is_deeply($counters->(),[1,1,0,1],'using fallback rules does not count as a successful refresh');
    @$wire=();
    for my $mode (qw(failure invalidate expired reconnect)) {
        $invalidate->();
        privmsg($bot,'#test','blocked');
        $flush->();
        my $finish = shift(@jobs)->{on_done};
        $invalidate->() if $mode eq 'invalidate';
        $bot->{_output_rules}{'#test'}{queue}[0][0]=0 if $mode eq 'expired';
        $bot->{irc}=bless({wire=>$wire},'MB881::IRC') if $mode eq 'reconnect';
        $finish->($mode eq 'failure' ? {ok=>0} : {ok=>1,value=>{'#test'=>{%$rules,words=>[]}}});
        is(scalar @$wire,0,"no output after $mode");
    }
    $invalidate->();
    privmsg($bot,'#test','bounded') for 1..30;
    ok(!privmsg($bot,'#test','overflow'),'per-channel queue is bounded');
    {
        local *Mediabot::AsyncWorker::start = sub { undef };
        $flush->();
    }
    is(scalar @$wire,0,'refusal cannot fall back to SQL or unfiltered delivery');
    is($bot->{metrics}->get('mediabot_output_rule_errors_total'),3,'failed refreshes counted');
    is($bot->{metrics}->get('mediabot_output_rule_discards_total'),35,'retirements and overflow counted');
    is_deeply($counters->(),[2,3,35,1],
        'expired payload still allows a valid load, invalidation and reconnect do not');
    $invalidate->();
    $bot->{channels}{'#other'} = Mediabot::Channel->new({id=>13,name=>'#Other'});
    Mediabot::IRC::OutputRules::warm($bot,'#Test','#Other');
    $flush->();
    is(scalar @jobs,1,'one worker warms two channels');
    shift(@jobs)->{on_done}->({ok=>1,value=>{'#test'=>$rules,'#other'=>{%$rules,words=>[]}}});
    is_deeply($counters->(),[4,3,35,1],'two accepted policies including an empty list count separately');
    is($reads,0,'no parent database lookup');
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:','','',{RaiseError=>1,PrintError=>0});
    $db->do($_) for split /;/,q{
        CREATE TABLE CHANNEL(id_channel INTEGER,name TEXT);
        INSERT INTO CHANNEL VALUES (12,'#Test');
        CREATE TABLE CHANSET_LIST(id_chanset_list INTEGER,chanset TEXT);
        INSERT INTO CHANSET_LIST VALUES (5,'NoColors'),(6,'AntiFlood');
        CREATE TABLE CHANNEL_SET(id_channel INTEGER,id_chanset_list INTEGER,id_channel_set INTEGER);
        INSERT INTO CHANNEL_SET VALUES(12,5,1),(12,6,2);
        CREATE TABLE CHANNEL_FLOOD(id_channel INTEGER,nbmsg_max,duration,timetowait);
        INSERT INTO CHANNEL_FLOOD VALUES(12,10,30,60);
        CREATE TABLE BADWORDS(id_channel INTEGER,badword TEXT);
        INSERT INTO BADWORDS VALUES(12,'BLOCKED')};
    my $read = sub { Mediabot::IRC::OutputRules::_read($db,12,'#Test') };
    is_deeply($read->(),$rules,'complete policy collected for matching channel');
    $db->do('DELETE FROM BADWORDS');
    is_deeply($read->()->{words},[],'confirmed empty word list');
    $db->do('DROP TABLE BADWORDS');
    ok(!eval { $read->(); 1 },'missing word table cannot masquerade as an empty list');
}
is_deeply(\@warnings_1073,[],'native badword reads and output paths are warning-free');
done_testing;
