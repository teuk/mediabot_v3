use strict;
use warnings;
use Test::More;
use lib '.', 't/lib';
use Mediabot::CommandAsync;
use Mediabot::Helpers ();
use Scalar::Util qw(refaddr);
use MB840AsyncFixture qw(fixture pump record_output);

no warnings qw(redefine once);
local *Mediabot::Helpers::botPrivmsg=\&record_output;
local *Mediabot::Helpers::botNotice=\&record_output;
local *Mediabot::Helpers::botAction=\&record_output;

# MB2286: connector failures must stay in the worker protocol.
for my $failure (qw(throw return)) {
    my ($bot,$ctx,$loop)=fixture();
    my $parent=$$;
    local *MB840AsyncFixture::DB::connect_isolated_handle=sub {
        die "private driver detail\n" if $failure eq 'throw';
        return (undef, "private driver detail");
    };
    my $started=eval {
        Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
            die "unexpected command execution\n";
        });
    };
    POSIX::_exit(91) if $$ != $parent; # Guard against unwinding into the caller.
    ok($started && pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),
        "MB2286 $failure releases the channel lock");
    is_deeply($bot->{out},[['Caller','Database error.']],
        "MB2286 $failure reports a single database failure");
    my $log=join "\n", @{$bot->{logger}{lines}};
    like($log,qr/failed: isolated DB connection failed/, "MB2286 $failure uses the worker protocol");
    unlike($log,qr/private driver detail|unexpected command execution/,
        "MB2286 $failure keeps driver details local and skips the command");
}

# MB1670: an inherited owner would otherwise take precedence over the
# isolated handle, even after the child has replaced the bot's dbh.
{
    my ($bot,$ctx,$loop)=fixture();
    my ($parent_db,$parent_dbh)=@$bot{qw(db dbh)};
    my $parent_pid=$$;
    $bot->{auth}=bless {dbh=>$parent_dbh}, 'Mediabot::Auth';
    local *MB840AsyncFixture::DB::ensure_connected=sub { return $parent_dbh };
    ok(Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        my $live=Mediabot::Helpers::current_dbh($bot);
        my $isolated=$$ != $parent_pid && $live && !defined($bot->{db})
            && refaddr($live) != refaddr($parent_dbh)
            && refaddr($live) == refaddr($bot->{dbh})
            && refaddr($live) == refaddr($bot->{auth}{dbh});
        Mediabot::Helpers::botNotice($bot,'Caller',$isolated ? 'isolated' : 'wrong handle');
    }), 'MB1670: start a real fork with a live parent connection');
    ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}), 'MB1670: worker completes');
    is_deeply($bot->{out},[['Caller','isolated']], 'MB1670: child uses only the worker handle');
    is(refaddr($bot->{db}),refaddr($parent_db),'MB1670: parent retains its owner');
    is(refaddr($bot->{dbh}),refaddr($parent_dbh),'MB1670: parent retains its handle');
    is(refaddr($bot->{auth}{dbh}),refaddr($parent_dbh),'MB1670: parent auth handle is unchanged');
}

for my $mode (qw(healthy replace disconnected quit left rejoined shutdown state_replaced)) {
    my ($bot,$ctx,$loop)=fixture();
    ok(Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        Mediabot::Helpers::botPrivmsg($bot,'#test','first');
        Mediabot::Helpers::botNotice($bot,'Caller','second');
        Mediabot::Helpers::botAction($bot,'#test','third');
    }),"$mode: real fork worker starts");
    if ($mode eq 'replace') {$bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC')}
    elsif ($mode eq 'disconnected') {$bot->{irc}{connected}=0}
    elsif ($mode eq 'quit') {$bot->{quit}=1}
    elsif ($mode eq 'left') {$bot->{wit_runtime_state}->mark_left('#test')}
    elsif ($mode eq 'rejoined') {$bot->{wit_runtime_state}->mark_left('#test');$bot->{wit_runtime_state}->mark_joined('#test')}
    elsif ($mode eq 'shutdown') {$bot->{wit_runtime_state}->mark_shutdown}
    elsif ($mode eq 'state_replaced') {
        my $s=Mediabot::AI::ConversationRuntimeState->new;
        $s->mark_connected;$s->mark_joined('#test');$bot->{wit_runtime_state}=$s;
    }
    ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),"$mode: worker completes and releases its channel slot");
    is(scalar @{$bot->{out}},$mode eq 'healthy'?3:0,"$mode: only current-context output reaches helpers");
    is(scalar(Mediabot::CommandAsync::async_jobs_snapshot($bot)->@*),0,"$mode: no active job remains");
}

for my $kind (qw(failure truncated)) {
    my ($bot,$ctx,$loop)=fixture();
    local $Mediabot::CommandAsync::MAX_INTENTS=1;
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        die "synthetic command failure\n" if $kind eq 'failure';
        Mediabot::Helpers::botPrivmsg($bot,'#test','one');
        Mediabot::Helpers::botPrivmsg($bot,'#test','two');
    });
    $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC');
    ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),"$kind: stale worker is finalized");
    is(scalar @{$bot->{out}},0,"$kind: auxiliary notices also stay off the replacement connection");
}

{
    my ($bot,$ctx,$loop)=fixture();
    $bot->{after_line}=sub {$bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC')};
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        Mediabot::Helpers::botPrivmsg($bot,'#test','one');
        Mediabot::Helpers::botPrivmsg($bot,'#test','two');
    });
    ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),'replacement during delivery does not block completion');
    is_deeply($bot->{out},[['#test','one']],'context is checked again between individual intents');
}

{
    my ($bot,$ctx,$loop)=fixture(channel=>undef);
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {Mediabot::Helpers::botNotice($bot,'Caller','private')});
    ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),'private worker completes without channel-generation lookup');
    is_deeply($bot->{out},[['Caller','private']],'current private transport preserves normal reply');
}

{
    my ($bot,$ctx,$loop)=fixture();
    local $Mediabot::CommandAsync::NEWS_OUTPUT_STEP=3600;
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'actualites',sub {
        Mediabot::Helpers::botPrivmsg($bot,'#test','opening');
        Mediabot::Helpers::botPrivmsg($bot,'#test','links');
    });
    ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),'news worker completes into paced parent queue');
    is_deeply($bot->{out},[['#test','opening']],'news pacing still sends the first line only');
    $bot->{wit_runtime_state}->mark_left('#test');$bot->{wit_runtime_state}->mark_joined('#test');
    $bot->{_news_output_q}{last_at}-=3601;
    $bot->{_news_output_q}{timer}->invoke_event('on_expire');
    is_deeply($bot->{out},[['#test','opening']],'queued news retains its channel lifecycle binding');
    ok(!$bot->{_news_output_q}{timer},'discarding obsolete news leaves no active pacing timer');
}

{
    my ($bot,$ctx,$loop)=fixture();
    local $Mediabot::CommandAsync::NEWS_OUTPUT_STEP=3600;
    for my $label (qw(old new)) {
        if ($label eq 'new') {
            $bot->{wit_runtime_state}->mark_left('#test');
            $bot->{wit_runtime_state}->mark_joined('#test');
        }
        Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'actualites',sub {
            Mediabot::Helpers::botPrivmsg($bot,'#test',"$label opening");
            Mediabot::Helpers::botPrivmsg($bot,'#test',"$label links");
        });
        ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),"$label news worker completes");
    }
    $bot->{_news_output_q}{last_at}-=3601;
    $bot->{_news_output_q}{timer}->invoke_event('on_expire');
    is_deeply($bot->{out},[['#test','old opening'],['#test','new opening']],
        'dropping stale queued news preserves the next valid batch and its pacing');
    $bot->{_news_output_q}{last_at}-=3601;
    $bot->{_news_output_q}{timer}->invoke_event('on_expire');
    is($bot->{out}[-1][1],'new links','current batch completes after the stale one is discarded');
}

# MB913: exercise real fork/pipe/watch_process with byte-heavy results.
{
    require JSON::PP;
    require IO::Async::Stream;
    require IO::Async::Loop;
    my $new = IO::Async::Stream->can('new');
    my $watch = IO::Async::Loop->can('watch_process');
    my $limit = $Mediabot::CommandAsync::MAX_PAYLOAD;
    my $overhead = length(JSON::PP::encode_json({ok=>1,
        intents=>[['privmsg','#test','']],wlogs=>[]}));
    my @vectors = (
        {name=>'unicode_nominal',lines=>[['privmsg','#test',"caf\x{e9} \x{1f989}"],
            ['notice','Caller','second'],['action','#test','third']],log=>"log caf\x{e9} \x{1f989}",keep=>3},
        {name=>'exact_bytes',lines=>[['privmsg','#test','x' x ($limit-$overhead)]],keep=>1,exact=>1},
        {name=>'huge_first',lines=>[['privmsg','#test','x' x 70000]],keep=>0,truncated=>1},
        {name=>'huge_tail',lines=>[['privmsg','#test','first'],['privmsg','#test','x' x 70000]],keep=>1,truncated=>1},
        {name=>'crowded_prefix',lines=>[map {['privmsg','#test',"$_:".('x' x 10000)]} 1..60],keep=>6,truncated=>1},
        {name=>'logs_overflow',lines=>[['privmsg','#test','first'],['notice','Caller','second'],
            ['action','#test','third']],log=>'x' x 70000,keep=>3,truncated=>1},
        {name=>'oversize_stale',lines=>[['privmsg','#test','first'],['privmsg','#test','x' x 70000]],
            keep=>1,truncated=>1,stale=>1},
        {name=>'command_failure',lines=>[],failure=>1,keep=>0},
    );
    for my $v (@vectors) {
        my ($bot,$ctx,$loop)=fixture();my ($wire,$pid,$status)=('',undef,undef);
        local $Mediabot::CommandAsync::TIMEOUT_S=1;
        local $Mediabot::CommandAsync::KILL_AFTER_S=0.05;
        local *IO::Async::Stream::new=sub {
            my ($class,%args)=@_;my $read=$args{on_read};
            $args{on_read}=sub {
                $wire.=${$_[1]};
                return $read->(@_);
            };
            return $new->($class,%args);
        };
        local *IO::Async::Loop::watch_process=sub {
            my ($l,$child,$cb)=@_;$pid=$child;
            return $watch->($l,$child,sub {$status=$_[1];$cb->(@_)});
        };
        my @warnings;
        my ($started,$done,$error);
        {
            local $SIG{__WARN__}=sub {push @warnings,@_};
            eval {
                $started=Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
                    $bot->{logger}->log(3,$v->{log}) if exists $v->{log};
                    die "MB913 command failed\n" if $v->{failure};
                    for my $line (@{$v->{lines}}) {
                        if ($line->[0] eq 'privmsg') {Mediabot::Helpers::botPrivmsg($bot,@$line[1,2])}
                        elsif ($line->[0] eq 'notice') {Mediabot::Helpers::botNotice($bot,@$line[1,2])}
                        else {Mediabot::Helpers::botAction($bot,@$line[1,2])}
                    }
                });
                $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC') if $v->{stale};
                $done=pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}});
                1;
            } or $error=$@ || 'worker failed';
        }
        my $data=eval {JSON::PP::decode_json($wire)};
        my $stats=Mediabot::CommandAsync::async_stats_snapshot($bot);
        my @expected=map {[$_->[1],$_->[2]]} @{$v->{lines}}[0..$v->{keep}-1];
        push @expected,['Caller','stats: output truncated (too many lines for one run).'] if $v->{truncated};
        @expected=(['Caller','Database error.']) if $v->{failure};
        @expected=() if $v->{stale};
        my $same=$started && $done && !$error && !@warnings && defined($pid) && defined($status) && $status==0
            && !keys(%{$bot->{_cmd_async_jobs}}) && $stats->{timeouts}==0 && $stats->{fallback_sync}==0
            && $stats->{completed}==($v->{failure} || $v->{stale}?0:1)
            && length($wire)<=$limit && ref($data) eq 'HASH'
            && $data->{ok}==($v->{failure}?0:1)
            && !!$data->{truncated}==!!$v->{truncated}
            && JSON::PP->new->canonical->encode($bot->{out}) eq JSON::PP->new->canonical->encode(\@expected);
        if ($data && !$v->{failure}) {
            $same &&= ref($data->{intents}) eq 'ARRAY'
                && @{$data->{intents}}==$v->{keep}
                && !grep {ref($_) ne 'ARRAY' || @$_!=3} @{$data->{intents}};
        }
        $same &&= length($wire)==$limit if $v->{exact};
        $same &&= ($data->{stage}//'') eq 'command' && ($data->{detail}//'') =~ /MB913 command failed/
            if $v->{failure};
        $same &&= @{$data->{wlogs}}==1 && $data->{wlogs}[0][1] eq $v->{log}
            if $v->{name} eq 'unicode_nominal' && $data;
        ok($same,"mb913: $v->{name} preserves bounded JSON, ordered output and native completion")
            or diag(JSON::PP->new->ascii->encode({bytes=>length($wire),stats=>$stats,error=>$error,
                warnings=>\@warnings,output_lines=>scalar(@{$bot->{out}})}));
    }
}
# MB1798: exercise command callbacks with a successful late HTTP result.
# Only the network boundary is held back. Retry the identical target after
# cleanup so that a leaked pending key cannot masquerade as safe delivery.
{
    require Mediabot::External;
    require Mediabot::UserCommands;
    { package MB1798::Conf; sub get { $_[1] eq 'openai.API_KEY' ? 'fixture' : undef } }
    { package MB1798::Context;
      sub bot { $_[0]{bot} } sub channel {'#test'} sub args {['window']}
      sub reply {push @{$_[0]{bot}{out}},['#test',$_[1]]}
    }
    my @pending;
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%opts)=@_;
        push @pending,$opts{on_done};
        return bless {},'MB1798::Worker';
    };
    local *Mediabot::UserCommands::_define_lookup_async=sub {push @pending,$_[3];1};
    local *Mediabot::External::getIdChansetList=sub {1};
    local *Mediabot::External::getIdChannelSet=sub {1};
    local *Mediabot::AI::Client::submit=sub {
        my ($client,$request,%opts)=@_;
        push @pending,$opts{on_done};1;
    };
    for my $case (
        ['spotify',sub {Mediabot::External::_handle_spotify($_[0],undef,'Alice','#test',
            'https://open.spotify.com/track/AbCdEfGhIjKlMnOpQrSt01')},
            {ok=>1,value=>{title=>'Window',artist=>'Studio'}}],
        ['instagram',sub {Mediabot::External::_handle_instagram($_[0],undef,'Alice','#test',
            'https://www.instagram.com/p/AbC123/')},
            {ok=>1,value=>{ok=>1,status=>200,meta=>{'og:title'=>'Window'}}}],
        ['define',sub {Mediabot::UserCommands::mbDefine_ctx(bless {bot=>$_[0]},'MB1798::Context')},
            'A definition'],
        ['tellme',sub {Mediabot::External::Claude::chatGPT($_[0],undef,'Alice','#test','Hello')},
            {ok=>1,provider=>'openai',answer=>'Welcome'}],
    ) {
        my ($name,$start,$result)=@$case;
        for my $change (qw(reconnect rejoin)) {
            my ($bot)=fixture();
            $bot->{conf}=bless {},'MB1798::Conf';
            @pending=();
            $start->($bot);
            is(scalar @pending,1,"$name $change: first request pending");
            if ($change eq 'reconnect') {
                $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC');
            } else {
                $bot->{wit_runtime_state}->mark_left('#test');
                $bot->{wit_runtime_state}->mark_joined('#test');
            }
            $pending[0]->($result) if $pending[0];
            is_deeply($bot->{out},[],"$name $change: stale response suppressed");
            $start->($bot);
            is(scalar @pending,2,"$name $change: retry admitted");
            $pending[1]->($result) if $pending[1];
            is(scalar @{$bot->{out}},1,"$name $change: fresh response delivered once");
        }
    }
}
# Hold each kind of SQL worker across an actual IRC round trip.
require Mediabot::Mediabot;
require Mediabot::BirthdayCheck;
for my $kind (qw(report purge cache birthday reminder)) {
    require Mediabot::Retention;
    local *Mediabot::Helpers::getConsoleChan = sub { (1,'#test') };
    local *Mediabot::Helpers::noticeConsoleChan = sub { record_output($_[0],'#test',$_[1]) };
    require Mediabot::ChannelReport;
    require Mediabot::IRC::Transport;
    require IO::Async::Stream;
    require IO::Select;
    require Socket;
    local *Mediabot::Helpers::chanset_enabled = sub { 1 };
    my ($bot,$ctx,$loop)=fixture();
    $bot->{channels}={'#test'=>1};
    my $parent=$$;
    my $inherited=refaddr($bot->{dbh});
    pipe(my $ready,my $signal) or die $!;
    pipe(my $release,my $resume) or die $!;
    my $select=IO::Select->new($ready);
    local *MB840AsyncFixture::Handle::prepare=sub {
        die if $$ == $parent || refaddr($_[0]) == $inherited;
        syswrite($signal,'x');
        sysread($release,my $byte,1) == 1 or die;
        return $_[0];
    };
    local *MB840AsyncFixture::Handle::execute=sub {1};
    local *MB840AsyncFixture::Handle::fetchrow_hashref=sub {
        return if $_[0]{fetched}++;
        return {id_reminder=>4,from_nick=>'Sender',message=>'hello',created_at=>'stored'}
            if $kind eq 'reminder';
        if ($kind eq 'birthday') {
            my @now=localtime;
            return {nickname=>'Alice',birthday=>sprintf('%02d-%02d',$now[4]+1,$now[3])};
        }
        return {id_channel=>1,name=>'#TeSt',topic=>'fresh',tmdb_lang=>'fr',
            timezone=>'Europe/Paris',key=>undef,description=>'updated'};
    };
    local *MB840AsyncFixture::Handle::err=sub {0};
    local *MB840AsyncFixture::Handle::finish=sub {1};
    my $hold=sub {
        my ($child,$publish)=@_;
        die if $$ == $parent || $child->{db}
            || refaddr(Mediabot::Helpers::current_dbh($child)) == $inherited;
        syswrite($signal,'x');
        sysread($release,my $byte,1) == 1 or die;
        $kind eq 'report' ? $publish->('#test','ranking') : $publish->('deleted');
    };
    my $run=$kind eq 'report'
        ? Mediabot::ChannelReport::callback($bot,'daily',$hold)
        : Mediabot::Retention::callback($bot,'channel_log_purge',$hold);
    if ($kind eq 'cache') {
        $bot->{channels}{'#test'}={id=>1,topic=>'old'};
        $run=sub { Mediabot::refresh_channel_hashes($bot) };
    }
    if ($kind eq 'birthday') {
        $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>1,auto_join=>1});
        $run=sub { Mediabot::BirthdayCheck::run($bot) };
    }
    my $claims=0;
    local *MB840AsyncFixture::DB::ensure_connected=sub { $bot->{dbh} };
    local *Mediabot::Reminder::Repository::claim_pending=sub {
        die if $$ != $parent;
        ++$claims;
        return 1;
    };
    local *Mediabot::UserCommands::botPrivmsg=\&record_output;
    if ($kind eq 'reminder') {
        $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>7});
        $run=sub { Mediabot::UserCommands::deliverReminders($bot,'Friend','#test') };
    }
    my $starts=0;
    my $start=\&Mediabot::AsyncWorker::start;
    my $done;
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        ++$starts;
        my $finish=$args{on_done};
        return $start->($class,%args,on_done=>sub { $done=shift; $finish->($done) });
    };
    $run->();
    $run->();
    ok(pump($loop,sub {my @r=$select->can_read(0); scalar @r},3),"isolated $kind waiting");
    is($starts,1,"$kind does not overlap");
    socketpair(my $client,my $server,Socket::AF_UNIX(),Socket::SOCK_STREAM(),Socket::PF_UNSPEC()) or die $!;
    my @wire;
    my $peer=IO::Async::Stream->new(handle=>$server,on_read=>sub {
        my ($stream,$buffer)=@_;
        push @wire,$1 while $$buffer =~ s/^(.*?)\r\n//;
        return 0;
    });
    my $irc=Mediabot::IRC::Transport->new(handle=>$client,nick=>'qualifier');
    $loop->add($peer);
    $loop->add($irc);
    $peer->write("PING :sql-held\r\n");
    ok(pump($loop,sub {grep {$_ eq 'PONG sql-held'} @wire},3),"PONG before $kind release");
    is_deeply($bot->{out},[],"no early $kind output");
    syswrite($resume,'x');
    ok(pump($loop,sub {$done && $done->{ok}},3),'worker released');
    my $expected=$kind eq 'report' ? 'ranking' : 'deleted';
    if ($kind eq 'reminder') {
        is($claims,1,'JOIN and speech coalesced before a single parent claim');
        is_deeply($bot->{out},[['#test','Friend: reminder from Sender (stored): hello']],
            'one reminder after worker completion');
    } elsif ($kind eq 'birthday') {
        is(scalar @{$bot->{out}},1,'one birthday announcement');
        like($bot->{out}[0][1],qr/^Happy Birthday, Alice!/, 'birthday announced by parent');
    } elsif ($kind eq 'cache') {
        is($bot->{channels}{'#test'}{topic},'fresh','mixed-case snapshot applied in parent');
    } else {
        is_deeply($bot->{out},[['#test',$expected]],"one $kind delivery in parent");
    }
    $irc->close_now;
    $peer->close_now;
}
{
    my ($bot)=fixture();
    $bot->{channels}={'#test'=>1};
    my ($calls,$sync)=(0,0);
    my %job;
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        return if ++$calls == 1;
        %job=%args;
        return 1;
    };
    my $run=Mediabot::ChannelReport::callback($bot,'weekly',sub {++$sync; $_[1]->('#test','disabled')});
    $run->();
    $run->();
    is($calls,2,'refused worker releases the period');
    is($sync,0,'no synchronous SQL fallback');
    my $line={channel=>'#test',text=>'weekly'};
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    $job{on_progress}->($line);
    $job{on_done}->({ok=>1});
    $run->();
    $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC');
    $job{on_progress}->($line);
    $job{on_done}->({ok=>0,error=>'timeout'});
    is_deeply($bot->{out},[],'rejoin and reconnect retire old rankings');
    $run->();
    local *Mediabot::Helpers::chanset_enabled=sub {0};
    $job{child}->($job{on_progress});
    is_deeply($bot->{out},[],'opt-out during collection suppresses publication');
    $job{on_progress}->($line);
    $job{on_done}->({ok=>1});
    is_deeply($bot->{out},[['#test','weekly']],'new run after timeout delivers');
}
{
    my ($bot)=fixture();
    my (@jobs,@started);
    local *Mediabot::Helpers::getConsoleChan=sub { (1,'#test') };
    local *Mediabot::Helpers::noticeConsoleChan=sub { record_output($_[0],'#test',$_[1]) };
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @started,$args{label};
        return if $args{label} eq 'karma_log_purge';
        push @jobs,\%args;
        return 1;
    };
    my $sync=0;
    my @names=qw(channel_log_purge karma_log_purge reminder_purge user_seen_purge);
    my @tasks=map { Mediabot::Retention::callback($bot,$_,sub {++$sync}) } @names;
    $_->() for @tasks,@tasks;
    is_deeply(\@started,[$names[0]],'four timers share one active slot');
    my $late=$jobs[0]{on_done};
    $late->({ok=>0,error=>'timeout'});
    is_deeply(\@started,[@names[0..2]],'timeout and refusal advance queued work once');
    $late->({ok=>1,value=>{notice=>'late'}});
    is(scalar @started,3,'duplicate completion cannot release another job');
    $jobs[1]{on_done}->({ok=>1,value=>{notice=>undef}});
    is_deeply(\@started,\@names,'queued duplicates coalesced');
    $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC');
    $jobs[2]{on_done}->({ok=>1,value=>{notice=>'old'}});
    is_deeply($bot->{out},[],'no stale or unconfirmed notices');
    is($sync,0,'no parent fallback or retry');
    ok(!exists $bot->{_retention},'idle queue released');
    $tasks[0]->();
    local *MB840AsyncFixture::DB::connect_isolated_handle=sub {return};
    my $ok=eval { $jobs[-1]{child}->(); 1 };
    ok(!$ok && !$sync,'connection failure cannot use the inherited handle');
    $jobs[-1]{on_done}->({ok=>0,error=>'worker_exception'});
    ok(!exists $bot->{_retention},'connection failure releases queue');
}
# MB1805: a late read must never undo a confirmed edit or a replacement.
{
    my ($bot)=fixture();
    my $handle=bless {AutoCommit=>1},'MB840AsyncFixture::Handle';
    my $make=sub { Mediabot::Channel->new({id=>$_[0],name=>$_[1],topic=>'old',dbh=>$handle}) };
    my @names=map { '#'.$_ } qw(test edited replaced direct missing changedid);
    my $id=0;
    $bot->{channels}={ map { $_ => $make->(++$id,$_) } @names };
    my $channels=$bot->{channels};
    my $snapshot={map {
        $_ => {name=>uc($_),id_channel=>$channels->{$_}{id},topic=>'fresh',
            tmdb_lang=>'en',timezone=>undef,key=>undef,description=>'new'}
    } @names};
    delete $snapshot->{'#missing'};
    $snapshot->{'#changedid'}{id_channel}=99;
    my @jobs;
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @jobs,\%args;
        return scalar(@jobs)>1 ? 1 : undef;
    };
    local *MB840AsyncFixture::Handle::prepare=sub { $_[0] };
    local *MB840AsyncFixture::Handle::execute=sub {1};
    local *MB840AsyncFixture::Handle::finish=sub {1};
    local *MB840AsyncFixture::Handle::err=sub {0};
    my $run=sub { Mediabot::refresh_channel_hashes($bot) };
    $run->();
    ok(!$bot->{_channel_refresh_pending},'refusal permits a later refresh');
    $run->();
    $jobs[-1]{on_done}->({ok=>0,error=>'timeout',value=>$snapshot});
    is($channels->{'#test'}{topic},'old','timeout keeps last good cache');
    $run->();
    {
        local *MB840AsyncFixture::Handle::err=sub {1};
        local *MB840AsyncFixture::Handle::fetchrow_hashref=sub {
            return if $_[0]{fetched}++;
            return $snapshot->{'#test'};
        };
        my $ok=eval { $jobs[-1]{child}->(); 1 };
        ok(!$ok,'fetch error after a valid row rejects the entire read');
        $jobs[-1]{on_done}->({ok=>0,error=>'worker_exception'});
        is($channels->{'#test'}{topic},'old','partial read leaves cache untouched');
    }
    $run->();
    my $edited=$channels->{'#edited'};
    ok($edited->set_topic('new') && $edited->set_topic('old'),'two confirmed writes');
    $channels->{'#replaced'}=$make->(3,'#replaced');
    $channels->{'#direct'}{key}='local';
    $jobs[-1]{on_done}->({ok=>1,value=>$snapshot});
    is($channels->{'#test'}{topic},'fresh','unmodified channel refreshed');
    is($channels->{'#test'}{timezone},'UTC','default timezone retained');
    is($channels->{'#direct'}{key},'local','direct edit retained');
    for my $name (@names[1..$#names]) {
        is($channels->{lc $name}{topic},'old',"$name keeps its existing cache");
    }
    $run->();
    $bot->{quit}=1;
    $jobs[-1]{on_done}->({ok=>1,value=>$snapshot});
    is($edited->{topic},'old','shutdown discards pending read');
}
{
    package MB1806::Loop;
    sub watch_time { my ($self,%args)=@_; push @{$self->{retry}},$args{code}; 1 }
}
# MB1923: a blocked recipient must yield before the next claim.
for my $mode (qw(normal disconnect failed replay fallback fallback_disconnect fallback_refused)) {
    my $disconnect=$mode =~ /disconnect$/;
    my $fallback=$mode =~ /^fallback/;
    my $late=$mode eq 'failed' || $mode eq 'replay';
    my ($bot)=fixture();
    delete $bot->{db};
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>7});
    my (@claims,@sent,@later);
    my $deferrals=0;
    local *MB1806::Loop::later=sub {
        die "defer failed" unless $fallback;
        die "second defer failed" if ++$deferrals==2 && $mode eq 'fallback_refused';
        push @later,$_[1];
    };
    local *MB1806::Loop::watch_time=sub {
        my ($self,%args)=@_;
        push @{$self->{retry}},$args{code};
        die "timer registration failed" if ($mode eq 'failed' || $fallback) && $args{after}==0.01;
        return 1;
    };
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        my @entries=map { +{id=>7,rows=>[{id_reminder=>$_,from_nick=>'Sam',
            message=>'hello',created_at=>'stored'}]} } 1..3;
        # Another JOIN keeps the same queue alive after this batch.
        Mediabot::UserCommands::deliverReminders($bot,'Dave','#test','join') if $late;
        $args{on_done}->({ok=>1,value=>\@entries});
        return 1;
    };
    local *Mediabot::Reminder::Repository::claim_pending=sub {
        push @claims,$_[1];
        return (0,'claim timeout',1) if $_[1]==1;
        return 1;
    };
    local *Mediabot::UserCommands::botPrivmsg=sub {push @sent,$_[2];1};
    Mediabot::UserCommands::deliverReminders($bot,$_,'#test','join') for qw(Alice Bob Carol);
    (shift @{$loop->{retry}})->();
    is_deeply([@claims,scalar @{$loop->{retry}}],[1,1],'one claim and one continuation') unless $late;
    $bot->{irc}{connected}=0 if $disconnect;
    my $resume=shift @{$loop->{retry}};
    $resume->() if $resume;
    if ($fallback) {
        is_deeply([\@claims,scalar @later],[[1],1],'MB1927 ignore failed timer before idle processing');
        my $deferred=shift @later;
        $deferred->() if $deferred;
        unless ($mode eq 'fallback_refused') {
            is_deeply([\@claims,scalar @later],[[1],1],'MB1927 no second claim in the same round');
            my $next=shift @later;
            $next->() if $next;
        }
    }
    if ($late) {
        $resume->() if $resume && $mode eq 'replay';
        is_deeply([\@claims,scalar @sent,scalar @{$loop->{retry}}],
            [[1,2,3],2,1],"MB1926 stale continuation cannot repeat claims or timers: $mode");
        next;
    }
    is_deeply([\@claims,scalar @sent,scalar @{$loop->{retry}},exists $bot->{_reminder_reads}?1:0],
        [$disconnect?[1]:[1,2,3],$disconnect?0:2,0,0],
        $disconnect?'disconnect invalidates remaining claims':'resume in order without replay');
}
{
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>1,auto_join=>1});
    my (@jobs,@offers);
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @jobs,$args{on_done};
        return 1;
    };
    local *Mediabot::Helpers::botPrivmsg=sub {
        my ($who)=$_[2]=~/Birthday, (.+)!/;
        push @offers,$who;
        die "unknown outcome\n" if $who eq 'Carol';
        return $who ne 'Bob';
    };
    my $result={ok=>1,value=>[qw(Alice Bob Carol Alice)]};
    Mediabot::BirthdayCheck::run($bot);
    $jobs[0]->({ok=>0,error=>'timeout'});
    $jobs[0]->($result);
    is_deeply(\@offers,[],'no late output after timeout');
    (shift @{$loop->{retry}})->();
    $jobs[1]->($result);
    (shift @{$loop->{retry}})->();
    $jobs[2]->($result);
    Mediabot::BirthdayCheck::run($bot);
    is_deeply(\@offers,[qw(Alice Bob Carol Bob)],'only explicit refusal is offered again');
    is_deeply([scalar @jobs,scalar @{$loop->{retry}}],[3,0],'bounded retries and daily deduplication');
    delete $bot->{_birthday_run};
    Mediabot::BirthdayCheck::run($bot);
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    $jobs[-1]->($result);
    is(scalar @offers,4,'stale generation receives no birthday greetings');
    $bot->{quit}=1;
    (shift @{$loop->{retry}})->();
    is(scalar @jobs,4,'shutdown suppresses pending retry');
}
{
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>7});
    my (@jobs,@offers);
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @jobs,$args{on_done};
        return 1;
    };
    my $trigger=sub {
        Mediabot::Reminder::Dispatch::enqueue($bot,$_[0],'#test',sub {push @offers,$_[1]});
    };
    my $tick=sub { (shift @{$loop->{retry}})->() };
    my $entry={id=>7,rows=>[{message=>'hello'}]};
    my $one={ok=>1,value=>[$entry]};
    $trigger->('Alice');
    $trigger->('ALICE');
    $trigger->('Bob');
    is(scalar @{$loop->{retry}},1,'one timer per burst');
    $tick->();
    $trigger->('Carol');
    is(scalar @{$loop->{retry}},0,'no overlap while a lookup runs');
    $jobs[0]->({ok=>1,value=>[$entry,$entry]});
    $jobs[0]->({ok=>1,value=>[$entry,$entry]});
    is_deeply(\@offers,[qw(ALICE Bob)],'one result per folded pair, no duplicate completion');
    $tick->();
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    $jobs[1]->($one);
    is(scalar @offers,2,'stale generation cannot claim a reminder');
    $trigger->('Dave');
    $tick->();
    $jobs[2]->({ok=>0,error=>'timeout'});
    $tick->();
    $jobs[3]->({ok=>0,error=>'worker_busy'});
    is(scalar @jobs,4,'one read-only retry');
    ok(!$bot->{_reminder_reads},'queue drained after refusal');
    is(scalar @offers,2,'failed reads never reach the claim path');
}
# MB1809: no real sleeps. Verify the public entry and the worker boundary.
{
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>7});
    my ($now,@jobs)=(100);
    local *Mediabot::Reminder::Dispatch::_now=sub { $now };
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @jobs,$args{on_done};
        return 1;
    };
    my $say=sub { Mediabot::UserCommands::deliverReminders($bot,$_[0],'#test',$_[1]) };
    my $tick=sub { (shift @{$loop->{retry}})->() };
    my $empty={ok=>1,value=>[{id=>7,rows=>[]}]};
    $say->('Alice'); $tick->();
    $say->('Alice');
    $jobs[-1]->($empty);
    $tick->();
    is(scalar @jobs,1,'queued speech reuses a completed miss');
    $now+=1.9;
    $say->('ALICE');
    is(scalar @{$loop->{retry}},0,'confirmed miss suppresses a case-folded repeat');
    $now=102;
    $say->('Alice'); $tick->();
    is(scalar @jobs,2,'hits do not extend the two-second lifetime');
    $jobs[-1]->($empty);
    $say->('Alice','join'); $tick->();
    is(scalar @jobs,3,'JOIN always asks for a fresh read');
    Mediabot::Reminder::Dispatch::invalidate($bot);
    $jobs[-1]->($empty);
    $say->('Alice'); $tick->();
    is(scalar @jobs,4,'a pre-write result cannot restore an invalidated miss');
    $jobs[-1]->({ok=>1,value=>[{id=>7,rows=>[{message=>'[at:9999999999] future'}]}]});
    $say->('Alice'); $tick->();
    is(scalar @jobs,5,'future reminders are never negative hits');
    $jobs[-1]->($empty);
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    $say->('Alice'); $tick->();
    is(scalar @jobs,6,'rejoining retires old misses');
    $jobs[-1]->($empty);
    $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC');
    $say->('Alice'); $tick->();
    is(scalar @jobs,7,'new transport cannot inherit a miss');
    $now+=3;
    $jobs[-1]->($empty);
    $say->('Alice'); $tick->();
    is(scalar @jobs,8,'a slow read cannot publish an expired miss');
    $jobs[-1]->($empty);
    $say->('Bob'); $tick->();
    $say->('Bob','join'); $say->('Bob');
    $jobs[-1]->($empty); $tick->();
    is(scalar @jobs,10,'queued JOIN stays fresh despite later speech');
    $jobs[-1]->($empty);
    # MB2261: a delayed miss must not undo a JOIN if its timer fails.
    $say->('Carol'); $tick->();
    $say->('CAROL','join');
    {
        local *MB1806::Loop::watch_time=sub { die "timer unavailable" };
        local *MB1806::Loop::later=sub { die "defer unavailable" };
        $jobs[-1]->($empty);
    }
    ok(!$bot->{_reminder_reads},'MB2261: failed scheduling released the queue');
    $say->('Bob');
    is(scalar @{$loop->{retry}},0,'MB2261: unrelated confirmed miss survives');
    $say->('Carol');
    is(scalar @{$loop->{retry}},1,'MB2261: speech can recover the lost JOIN');
    if (@{$loop->{retry}}) {
        $tick->();
        $jobs[-1]->($empty);
    }
    # MB2263: the same channel object can acquire a different database ID.
    $say->('Robin'); $tick->(); $jobs[-1]->($empty);
    $bot->{channels}{'#test'}{id}=8;
    $say->('Robin');
    is(scalar @{$loop->{retry}},1,'MB2263: old channel ID cannot suppress speech');
    if (@{$loop->{retry}}) {
        $tick->();
        $jobs[-1]->({ok=>1,value=>[{id=>8,rows=>[]}]});
    }
    $say->('ROBIN');
    is(scalar @{$loop->{retry}},0,'MB2263: new ID can cache its own confirmed miss');
    $bot->{channels}{'#test'}{id}=7;
    for my $i (1..260) {
        $say->("Guest$i"); $tick->(); $jobs[-1]->($empty);
    }
    is(scalar keys %{$bot->{_reminder_empty}},256,'bounded empty-result cache');
    # MB2262: even a refused JOIN revokes a lookup already in flight.
    Mediabot::Reminder::Dispatch::invalidate($bot);
    $say->('Dana'); $say->('Eve'); $tick->();
    $say->("Full$_",'join') for 1..512;
    $say->('DANA','join');
    my $q=$bot->{_reminder_reads};
    is(scalar keys %{$q->{waiting}},512,'MB2262: JOIN cannot displace a live lookup');
    $jobs[-1]->({ok=>1,value=>[map {+{id=>7,rows=>[]}} 1..2]});
    $tick->();
    $say->('Eve');
    is(scalar keys %{$q->{waiting}},496,'MB2262: other miss in same batch still cached');
    $say->('Dana');
    is(scalar keys %{$q->{waiting}},497,'MB2262: speech retries once a slot opens');
}
# MB1810: the first 256 lookups and their overflow share one serial drain.
{
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>7});
    require Mediabot::Metrics;
    my $metrics=$bot->{metrics}=Mediabot::Metrics->new(enabled=>1);
    my $depth=sub { [map { $metrics->get('mediabot_reminder_queue_depth',{tier=>$_}) }
        qw(primary overflow)] };
    is_deeply($depth->(),[0,0],'MB1811 starts with two empty queues');
    my ($now,$starts,@done,@offers)=(100,0);
    local *Mediabot::Reminder::Dispatch::_now=sub { $now };
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        die 'overlap' if @done;
        push @done,$args{on_done};
        return ++$starts;
    };
    my $add=sub {
        Mediabot::Reminder::Dispatch::enqueue($bot,$_[0],'#test',
            sub {push @offers,lc $_[1]},$_[1]);
    };
    my $tick=sub { (shift @{$loop->{retry}})->() };
    my $finish=sub {
        my ($n)=@_;
        my $cb=shift @done;
        my $r={ok=>1,value=>[map {+{id=>7,rows=>[{message=>'hello'}]}} 1..$n]};
        $cb->($r);
        $cb->($r); # retired completion cannot send or arm a second time
    };
    $add->("Guest$_",'join') for 1..320;
    $add->('GUEST320');
    my $q=$bot->{_reminder_reads};
    is_deeply([map {scalar @$_} @$q{qw(order overflow)}],[256,64],'bounded primary and overflow');
    is_deeply($depth->(),[256,64],'coalescing does not increase either gauge');
    ok($q->{waiting}{"#test\0guest320"}{fresh},'coalesced overflow keeps JOIN priority');
    $tick->();
    is_deeply([map {scalar @$_} @$q{qw(order overflow)}],[256,48],'promotion before completion');
    is_deeply($depth->(),[256,48],'in-flight pairs excluded from gauges');
    $now+=0.125;
    $add->('Late');
    $finish->(16);
    for (2..20) { $tick->(); $finish->(16) }
    is_deeply(\@offers,[map {"guest$_"} 1..320],'all original recipients precede later arrivals');
    $tick->(); $finish->(1);
    is_deeply([$starts,scalar @offers,$offers[-1],scalar @{$loop->{retry}}],[21,321,'late',0],
        'no extra worker, duplicate or retained timer');
    is_deeply($depth->(),[0,0],'drained gauges return to zero');
    is($metrics->get('mediabot_reminder_promotions_total'),65,'64 promotions plus the late arrival');
    $add->("Burst$_") for 1..514;
    $q=$bot->{_reminder_reads};
    is_deeply([scalar(keys %{$q->{waiting}}),scalar @{$bot->{logger}{lines}}],[512,1],
        'hard limit leaves further rows in SQL and warns once');
    $tick->();
    (shift @done)->({ok=>0,error=>'timeout'});
    is(scalar @{$q->{overflow}},256,'failed batch retries through the same bounded overflow');
    is($metrics->get('mediabot_reminder_rejections_total'),2,'count both refusals despite one warning');
    is($metrics->get('mediabot_reminder_retries_total'),16,'count requeued pairs');
    $now+=31;
    $tick->(); $tick->();
    ok(!$bot->{_reminder_reads} && !@done && !@{$loop->{retry}},
        'expired primary and overflow drain without new reads');
    is($metrics->get('mediabot_reminder_expirations_total'),512,'both tiers reach the deadline');
    $add->("Stale$_") for 1..270;
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    $tick->(); $tick->();
    is_deeply([$starts,scalar @offers],[22,321],'rejoin retires both tiers before claim');
    is($metrics->get('mediabot_reminder_expirations_total'),512,'stale IRC context is not expiry');
    my $miss={expires=>$now-1};
    ok(!Mediabot::Reminder::Dispatch::_current($bot,$miss),'expired cache entry rejected');
    is($metrics->get('mediabot_reminder_expirations_total'),512,'cache TTL excluded');
    my $out=$metrics->render_prometheus;
    like($out,qr/^mediabot_reminder_batch_duration_seconds_count 22$/m,
        'one sample per attempt, including failure but ignoring duplicate callbacks');
    like($out,qr/^mediabot_reminder_batch_duration_seconds_sum 0\.125$/m,'monotonic batch time');
    like($out,qr/^mediabot_reminder_queue_depth\{tier="overflow"\} 0$/m,'export drained reserve');
    unlike($out,qr/^mediabot_reminder_.*(?:guest|#test|burst\d)/mi,'no recipient labels');

    # MB1924: arrivals can fill the slots freed by an in-flight batch.
    for my $free (0,2) {
        my $before=$metrics->get('mediabot_reminder_rejections_total');
        my $retries=$metrics->get('mediabot_reminder_retries_total');
        my $warnings=grep {$_ eq 'reminder lookup queue full'} @{$bot->{logger}{lines}};
        $add->("Join$_",'join') for 1..512;
        $tick->();
        $add->('Join1','join'); # newer event supersedes this retry
        $add->("New$_",'join') for 1..(15-$free);
        (shift @done)->({ok=>0,error=>'timeout'});
        is_deeply([
            $metrics->get('mediabot_reminder_rejections_total')-$before,
            $metrics->get('mediabot_reminder_retries_total')-$retries,
            $depth->(),
            (scalar grep {$_ eq 'reminder lookup queue full'} @{$bot->{logger}{lines}})-$warnings,
        ],[15-$free,$free,[256,256],1],"count each eligible refusal with $free free slots, warn once");
        $now+=31;
        $tick->(); $tick->();
    }
}
# MB2256: queued lookups must not crowd out the first JOIN after reconnect.
for my $phase (qw(timer reading)) {
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    my (@done,@offers);
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @done,$args{on_done};
        return 1;
    };
    my $add=sub {
        Mediabot::Reminder::Dispatch::enqueue($bot,$_[0],'#test',
            sub {push @offers,lc $_[1]},$_[1]);
    };
    my $finish=sub {
        my $cb=shift @done or return;
        my $result={ok=>1,value=>[{id=>7,rows=>[{message=>'hello'}]}]};
        $cb->($result) for 1..2;
    };
    if ($phase eq 'reading') {
        $add->('Reading','join');
        (shift @{$loop->{retry}})->();
    }
    $add->("Old$_",'join') for 1..512;
    $bot->{irc}=bless {connected=>1},'MB840AsyncFixture::IRC';
    $add->('New','join');
    $add->('NEW');
    my $q=$bot->{_reminder_reads};
    is_deeply([scalar @{$q->{order}},scalar @{$q->{overflow}},scalar keys %{$q->{waiting}},
        scalar @{$loop->{retry}},scalar @done],
        [1,0,1,$phase eq 'timer' ? (1,0) : (0,1)],"$phase: one fresh lookup, one scheduler");
    $finish->() if $phase eq 'reading';
    my $tick=shift @{$loop->{retry}};
    $tick->() if $tick;
    $finish->();
    is_deeply([\@offers,scalar @done,scalar @{$loop->{retry}}],[['new'],0,0],
        "$phase: only the new recipient is offered once");
}
# MB1925: a failed timer registration gets one deferred attempt, never a spin.
for my $mode (qw(recover persistent refused quit)) {
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    my $metrics=$bot->{metrics}=Mediabot::Metrics->new(enabled=>1);
    my (@later,@jobs,@timers);
    local *MB1806::Loop::later=sub {
        die "private scheduling detail" if $mode eq 'refused';
        push @later,$_[1];
    };
    local *MB1806::Loop::watch_time=sub {
        my ($self,%args)=@_;
        push @timers,$args{code};
        die "private timer detail" if @timers==1 || $mode eq 'persistent';
        return 1;
    };
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @jobs,$args{on_done};
        return 1;
    };
    my $add=sub { Mediabot::Reminder::Dispatch::enqueue($bot,$_[0],'#test',sub {},'join') };
    $add->('Alice');
    $add->('Bob') unless $mode eq 'refused';
    $bot->{quit}=1 if $mode eq 'quit';
    my $retry=shift @later;
    $retry->() if $retry;
    if ($mode eq 'recover') {
        $retry->() if $retry; # duplicate loop callback
        $timers[0]->(); # callback retained by the failing timer
        is_deeply([scalar @jobs,$metrics->get('mediabot_reminder_queue_depth',{tier=>'primary'})],
            [0,2],'failed timer cannot drain retained JOINs');
    }
    $_->() for @timers;
    if ($mode eq 'recover') {
        $add->('Carol');
        $timers[-1]->(); # original drain already started its worker
        is(scalar @jobs,1,'duplicate drain cannot start an overlapping worker');
        $bot->{quit}=1;
    }
    is_deeply([scalar @timers,scalar @later,scalar @jobs],
        [$mode eq 'recover' || $mode eq 'persistent'?2:1,0,$mode eq 'recover'?1:0],
        "bounded timer recovery: $mode");
    $jobs[0]->({ok=>1,value=>[map {+{id=>7,rows=>[]}} 1..2]}) if @jobs;
    my $lines=$bot->{logger}{lines};
    ok(!$bot->{_reminder_reads} && !$metrics->get('mediabot_reminder_queue_depth',{tier=>'primary'})
        && @$lines && !grep(/private|Alice|Bob|#test/,@$lines),
        "idle queue and sanitized warning: $mode");
}
# MB2257
{
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    my $now=100;
    local *Mediabot::Reminder::Dispatch::_now=sub { $now };
    my $add=sub { Mediabot::Reminder::Dispatch::enqueue($bot,$_[0],'#test',sub {},'join') };
    $add->("Old$_") for 1..512;
    my $q=$bot->{_reminder_reads};
    $now=110;
    $add->('Old2');
    $add->('Old500');
    $now=129;
    $add->('Early');
    is(scalar keys %{$q->{waiting}},512,'MB2257: live queue stays bounded');
    $now=130;
    $add->('New');
    is_deeply([map {$q->{waiting}{$_}{nick}} (@{$q->{order}},@{$q->{overflow}})],
        [qw(Old2 Old500 New)],'MB2257: expired lookups yield to JOIN behind renewed recipients');
    is(scalar keys %{$q->{waiting}},3,'MB2257: index matches surviving lookups');
    is(scalar @{$loop->{retry}},1,'MB2257: retain one timer');
}
# MB2258: a channel can be rejoined without replacing the IRC transport.
# MB2259: a channel object can also be replaced without a PART.
# MB2260: the next JOIN may target a different channel.
# MB2265: the same object can acquire a different channel ID at capacity.
for my $mode (qw(rejoin replace other rekey silent)) {
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    my $state=$bot->{wit_runtime_state};
    $state->mark_joined('#other');
    $bot->{channels}{'#test'}=Mediabot::Channel->new({id=>7}) if $mode ne 'rejoin';
    my $add=sub { Mediabot::Reminder::Dispatch::enqueue($bot,$_[0],$_[1],sub {},'join') };
    $add->("N$_", $_==2 || $_==500 ? '#other' : '#test') for 1..512;
    # MB2266: one admission and one check per distinct queued context.
    {
        my $checks=0;
        my $current=\&Mediabot::Reminder::Dispatch::delivery_context_current;
        local *Mediabot::Reminder::Dispatch::delivery_context_current=sub {
            ++$checks;
            goto &$current;
        };
        $add->('TooEarly','#test');
        is($checks,3,'MB2266: saturation checks two queued contexts once each') if $mode eq 'rejoin';
    }
    my $q=$bot->{_reminder_reads};
    is(scalar keys %{$q->{waiting}},512,"$mode: live queue stays full");
    if ($mode eq 'rejoin') {
        # MB2269: a membership change elsewhere requires fresh validation,
        # but the queued admission identities have not changed.
        $state->mark_joined('#unrelated');
        my $identities=0;
        my $identity=\&Mediabot::Reminder::Dispatch::_channel_identity;
        local *Mediabot::Reminder::Dispatch::_channel_identity=sub {
            ++$identities;
            goto &$identity;
        };
        $add->('StillFull','#test');
        is($identities,2,'MB2269: refresh only the two live channel identities');
    }
    if ($mode eq 'rekey' || $mode eq 'silent') {
        $bot->{channels}{'#test'}{id}=8;
    } elsif ($mode ne 'rejoin') {
        $bot->{channels}{'#test'}={id=>7};
    } else {
        $state->mark_left('#test');
        $state->mark_joined('#test');
    }
    my $silent = $mode eq 'other' || $mode eq 'silent';
    $add->('N3','#test') unless $silent;
    $add->('New',($silent || $mode eq 'rekey') ? '#other' : '#test');
    my $expected = $silent ? [qw(N2 N500 New)] : [qw(N2 N3 N500 New)];
    is_deeply([map {$q->{waiting}{$_}{nick}} (@{$q->{order}},@{$q->{overflow}})],
        $expected,"$mode: preserve live lookups in FIFO order");
    is(scalar keys %{$q->{waiting}},scalar @$expected,"$mode: obsolete entries removed from both tiers");
    is(scalar @{$loop->{retry}},1,"$mode: one timer after change");
}
# MB2264: a queued trigger belongs to the channel ID seen at admission.
{
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    my $channel=$bot->{channels}{'#test'}=Mediabot::Channel->new({id=>7});
    my (@jobs,@offers);
    local *Mediabot::AsyncWorker::start=sub {
        my ($class,%args)=@_;
        push @jobs,$args{on_done};
        return 1;
    };
    my $add=sub { Mediabot::Reminder::Dispatch::enqueue($bot,$_[0],'#test',
        sub { push @offers,[$_[1],$_[3]] },'join') };
    my $tick=sub { (shift @{$loop->{retry}})->() };
    $add->('Old');
    $channel->{id}=8;
    $tick->();
    is(scalar @jobs,0,'MB2264: old JOIN starts no read for a different ID');
    my $rows={ok=>1,value=>[{id=>8,rows=>[{message=>'hello'}]}]};
    (shift @jobs)->($rows) if @jobs;
    is_deeply(\@offers,[],'MB2264: old JOIN cannot offer a reminder from ID 8');
    @offers=();
    $channel->{id}=7;
    $add->('New');
    $channel->{id}=8;
    $add->('NEW');
    $tick->();
    (shift @jobs)->($rows) if @jobs;
    is_deeply(\@offers,[['NEW',8]],'MB2264: renewed JOIN uses the current ID once');
    $add->('Retry');
    $tick->();
    $channel->{id}=9;
    (shift @jobs)->({ok=>0}) if @jobs;
    ok(!$bot->{_reminder_reads},'MB2264: failed read cannot retry against a new ID');
}
# MB2267: a saturated queue can have one recipient per channel.
{
    my ($bot)=fixture();
    my $loop=$bot->{loop}=bless {retry=>[]},'MB1806::Loop';
    my $state=$bot->{wit_runtime_state};
    my $add=sub { Mediabot::Reminder::Dispatch::enqueue($bot,'Guest',$_[0],sub {},'join') };
    for my $i (1..512) {
        $state->mark_joined("#room$i");
        $add->("#room$i");
    }
    $add->('#test');
    my $q=$bot->{_reminder_reads};
    is(scalar keys %{$q->{checked_objects}},512,'MB2267: all queued channels distinct');
    $state->mark_left('#room511');
    $state->mark_joined('#room511');
    $add->('#test');
    is_deeply([map { $q->{waiting}{$_}{channel} } (@{$q->{order}},@{$q->{overflow}})],
        [(map { "#room$_" } 1..510,512),'#test'],
        'MB2267: recheck every unique channel and replace only the stale overflow entry');
    ok(!$q->{checked_objects} && @{$loop->{retry}}==1,'MB2267: admission resets the index with one timer');
}
# MB2268: direct generation reads follow the public snapshot throughout IRC changes.
{
    my $state=Mediabot::AI::ConversationRuntimeState->new;
    my (@expected,@actual);
    my $check=sub {
        for my $name ('#Room[1]','#room{1}','#unknown') {
            my $s=$state->snapshot($name);
            push @expected,($s->{runtime_active} && $s->{irc_connected}
                && $s->{channel_joined} && $s->{current_generation}>0)
                ? $s->{current_generation} : undef;
            push @actual,scalar $state->capture_generation($name);
        }
    };
    $check->();
    $state->mark_connected;
    $state->mark_joined('#room[1]'); $check->();
    $state->update_isupport('CASEMAPPING=rfc1459'); $check->();
    $state->mark_left('#room{1}'); $check->();
    $state->mark_joined('#room[1]'); $check->();
    $state->mark_disconnected; $check->();
    $state->mark_connected; $state->mark_joined('#room[1]'); $check->();
    $state->mark_shutdown; $check->();
    is_deeply(\@actual,\@expected,'MB2268: generation agrees with snapshots across lifecycle and case mapping');
    ok(!eval { $state->capture_generation('invalid'); 1 },'MB2268: validate names even after shutdown');
}
done_testing;
