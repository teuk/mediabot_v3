use strict;
use warnings;
use Test::More;
BEGIN {
    $MB1062::now=1_900_000_000;
    *CORE::GLOBAL::time=sub () {$MB1062::now};
}
use IO::Async::Loop;
use IO::Async::Timer::Countdown;
use Scalar::Util qw(weaken);
use Time::HiRes ();
use Mediabot::DBCommands;
use Mediabot::Hailo::ExclusionQueue ();
use Mediabot::AI::ConversationRuntimeState;

{
    package MB1062::Log;
    sub log {my ($s,$level,$text)=@_;push @{$s->{attempts}},[$level,$text];die "private logger detail\n" if $level==1 && $s->{throws};push @{$s->{lines}},[$level,$text];1}
    package MB1062::IRC;
    sub is_connected {$_[0]{connected}}
    package MB1062::DB;
    sub prepare {bless {},'MB1062::Statement'}
    package MB1062::Statement;
    sub execute {1} sub fetchrow_hashref {undef} sub finish {1}
    package MB1062::Bot;
    our @ISA=('Mediabot::DBCommands');
    sub getQuit {$_[0]{quit}}
    sub checkResponder {0}
    sub doResponder {
        my ($s,@request)=@_;
        $s->{during}->() if $s->{during};
        die "private responder driver detail\n" if $s->{fail};
        push @{$s->{sent}},\@request;
        $s->setLastReponderTs(time());
        return 1;
    }
}

# Execute the actual responder branch from the main public callback. This
# catches wiring regressions as well as the burst in the original inline timer.
open my $fh,'<:encoding(UTF-8)','mediabot.pl' or die $!;
my $main=do {local $/;<$fh>};close $fh;
my $start=index($main,'my $luckyShot = rand(100);');
my $end=index($main,'if ((ord(substr($what,0,1))',$start);
die 'native responder branch missing' unless $start>=0 && $end>$start;
my $branch=eval 'sub {my ($mediabot,$loop,$message,$who,$where,$what,@tArgs)=@_;
    my $hailo_gate;
    my ($mention,$from_hailo_ignored)=(0,0);'.substr($main,$start,$end-$start);
die $@ unless $branch;

sub fixture_1437 {
    $MB1062::now=1_900_000_000;
    my $loop=IO::Async::Loop->really_new;
    my $state=Mediabot::AI::ConversationRuntimeState->new;
    $state->mark_connected;$state->mark_joined('#test');$state->mark_joined('#other');
    return bless {loop=>$loop,irc=>bless({connected=>1},'MB1062::IRC'),wit_runtime_state=>$state,
        logger=>bless({lines=>[]},'MB1062::Log'),dbh=>bless({},'MB1062::DB'),
        last_responder_ts=>0,sent=>[]},'MB1062::Bot';
}
sub invoke_1437 {
    my ($bot,$label,$channel)=@_;
    return eval {$branch->($bot,$bot->{loop},undef,$label// 'Alice',$channel// '#test','ping','argument');1} ? '' : "$@";
}
sub timers_1437 {grep {$_->isa('IO::Async::Timer::Countdown')} $_[0]{loop}->notifiers}
sub cleanup_1437 {my ($b)=@_;for my $t(timers_1437($b)) {$t->stop;$b->{loop}->remove($t)}}

my @warnings;
local $SIG{__WARN__}=sub {push @warnings,@_};
{
    my $b=fixture_1437();invoke_1437($b,'Alice');invoke_1437($b,'Bob');invoke_1437($b,'Carol','#other');
    my @timers=timers_1437($b);
    is(scalar(@timers),1,'a burst across callers/channels reserves one delayed response for the global cooldown');
    $_->invoke_event('on_expire') for @timers;
    is_deeply($b->{sent},[[undef,'Alice','#test','ping','argument']],'only the first accepted request is delivered');
    is_deeply([scalar(timers_1437($b)),exists($b->{_responder_pending})?1:0],[0,0],
        'completion removes the native countdown and releases its slot');
    $_->invoke_event('on_expire') for @timers;
    is(scalar(@{$b->{sent}}),1,'a duplicate expiry cannot repeat the response');
    cleanup_1437($b);
}
{
    my $b=fixture_1437();$b->{last_responder_ts}=$MB1062::now-599;
    invoke_1437($b);is(scalar(timers_1437($b)),0,'the last second of the ten-minute cooldown remains blocked');
    ++$MB1062::now;invoke_1437($b);my ($t)=timers_1437($b);
    ok($t,'the exact ten-minute deadline accepts a response');
    $b->{last_responder_ts}=$MB1062::now;
    $t->invoke_event('on_expire') if $t;
    is_deeply([scalar(@{$b->{sent}}),scalar(timers_1437($b))],[0,0],
        'a newer successful response revokes the old pending attempt at delivery');
    cleanup_1437($b);
}
for my $mode (qw(disconnected replaced quit left rejoined)) {
    my $b=fixture_1437();invoke_1437($b);my ($t)=timers_1437($b);
    if ($mode eq 'disconnected') {$b->{irc}{connected}=0}
    elsif ($mode eq 'replaced') {$b->{irc}=bless({connected=>1},'MB1062::IRC')}
    elsif ($mode eq 'quit') {$b->{quit}=1}
    else {$b->{wit_runtime_state}->mark_left('#test');$b->{wit_runtime_state}->mark_joined('#test') if $mode eq 'rejoined'}
    $t->invoke_event('on_expire') if $t;
    is_deeply([scalar(@{$b->{sent}}),scalar(timers_1437($b))],[0,0],"$mode: stale output is discarded and its timer is removed");
    cleanup_1437($b);
}
{
    my $b=fixture_1437();invoke_1437($b);my ($old)=timers_1437($b);
    $b->onStartTimers();invoke_1437($b,'Bob');my @current=timers_1437($b);
    $old->invoke_event('on_expire') if $old;
    is_deeply([scalar(@current),scalar(@{$b->{sent}})],[1,0],
        'native login timer reload cancels pending work and an old callback cannot consume its replacement');
    $_->invoke_event('on_expire') for @current;
    is_deeply([map {$_->[1]} @{$b->{sent}}],['Bob'],'the replacement request still delivers normally');
    cleanup_1437($b);
}
for my $stage (qw(add start callback)) {
    my $b=fixture_1437();my ($t,$error);$b->{logger}{throws}=1;
    my $add=IO::Async::Loop->can('add');my $start=IO::Async::Timer::Countdown->can('start');
    {
        no warnings qw(redefine once);
        local *IO::Async::Loop::add=sub {my $r=$add->(@_);$t=$_[1];die "private timer add detail\n" if $stage eq 'add';return $r};
        local *IO::Async::Timer::Countdown::start=sub {my $r=$start->(@_);die "private timer start detail\n" if $stage eq 'start';return $r};
        $error=invoke_1437($b);
        if ($stage eq 'callback') {$b->{fail}=1;my ($timer)=timers_1437($b);$error=eval {$timer->invoke_event('on_expire');1}?'':"$@"}
    }
    my @errors=map {$_->[1]} grep {$_->[0]==1} @{$b->{logger}{attempts}};
    is_deeply([$error,scalar(timers_1437($b)),exists($b->{_responder_pending})?1:0,\@errors],
        ['',0,0,[$stage eq 'callback'?'Responder delivery failed':'Responder scheduling failed']],
        "$stage: partial setup/response failure and a broken logger cannot escape or retain the slot");
    $b->{fail}=0;$b->{logger}{throws}=0;invoke_1437($b,'Recovered');my ($next)=timers_1437($b);
    $next->invoke_event('on_expire') if $next;
    is_deeply([map {$_->[1]} @{$b->{sent}}],['Recovered'],"$stage: recovery schedules and delivers once");
    cleanup_1437($b);
}
{
    my $b=fixture_1437();invoke_1437($b);my ($old)=timers_1437($b);my ($error,$reloaded);
    {
        no warnings 'redefine';
        local *MB1062::DB::prepare=sub {die "private reload detail\n"};
        eval {$reloaded=$b->onStartTimers();1} or $error=$@;
    }
    $old->invoke_event('on_expire') if $old;
    is_deeply([$error,$reloaded,scalar(timers_1437($b)),scalar(@{$b->{sent}})],
        [undef,0,0,0],
        'login cancels the old automatic reply while containing a failed independent DB timer reload');
    cleanup_1437($b);
}
{
    my $b=fixture_1437();my $during=[];
    $b->{during}=sub {push @$during,invoke_1437($b,'Reentrant')};
    invoke_1437($b);my ($t)=timers_1437($b);$t->invoke_event('on_expire') if $t;
    is_deeply([$during,scalar(@{$b->{sent}}),scalar(timers_1437($b))],[[''],1,0],
        'response-side reentry cannot reserve another countdown before the cooldown is recorded');
    delete $b->{during};cleanup_1437($b);
}
{
    my $b=fixture_1437();invoke_1437($b);my ($t)=timers_1437($b);my $weak=$b;weaken($weak);
    undef $b;
    ok(!defined($weak),'a pending countdown never retains its bot through its callback');
    if ($t && $t->loop) {$t->stop;$t->loop->remove($t)}
}
{
    my $b=fixture_1437();invoke_1437($b);my ($t)=timers_1437($b);my $ticks=0;
    my $heartbeat=IO::Async::Timer::Countdown->new(delay=>0.001,on_expire=>sub {$ticks++});
    $b->{loop}->add($heartbeat);$heartbeat->start;
    $t->stop;$t->configure(delay=>0.005);$t->start;
    my $end=Time::HiRes::time()+1;
    $b->{loop}->loop_once(0.01) while !@{$b->{sent}} && Time::HiRes::time()<$end;
    is_deeply([$ticks,scalar(@{$b->{sent}}),exists($b->{_responder_pending})?1:0],[1,1,0],
        'the real event loop remains responsive and consumes a real countdown once');
    cleanup_1437($b);
}
{
    package MB1813::Context;
    sub bot { $_[0]{bot} }
    sub user { $_[0] }
    sub is_authenticated { 1 }
    sub has_level { 1 }
    sub args { $_[0]{args} }
    sub message { undef }
    sub nick { 'Alice' }
    sub get_id { 1 }

    package MB1813::Fault;
    sub prepare { $_[0]{calls}++; $_[0]{mode} eq 'prepare' ? undef : $_[0] }
    sub execute { $_[0]{mode} ne 'execute' }
    sub fetchrow_hashref { undef }
    sub err { $_[0]{mode} eq 'fetch' ? 1 : undef }
    sub finish { $_[0]{mode} ne 'finish' }
}
{
    require DBI;
    no warnings 'redefine';
    local *Mediabot::DBCommands::botNotice = sub {};
    local *Mediabot::DBCommands::logBot = sub {};
    my $clock = 5;
    local *Mediabot::DBCommands::_responder_now = sub { $clock };
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:', '', '',
        {RaiseError=>1, PrintError=>0, AutoCommit=>1});
    $db->do('CREATE TABLE CHANNEL (id_channel INTEGER, name TEXT)');
    $db->do("INSERT INTO CHANNEL VALUES (1, '#test')");
    $db->do('CREATE TABLE RESPONDERS (id_channel INTEGER, responder TEXT COLLATE NOCASE,
        chance INTEGER, answer TEXT, hits INTEGER DEFAULT 0)');
    my $reads = 0;
    $db->{Callbacks} = {prepare => sub { ++$reads if $_[1] =~ /SELECT RESPONDERS.answer/; return }};
    my $b = fixture_1437();
    $b->{dbh} = $db;
    my $ctx = bless {bot=>$b}, 'MB1813::Context';
    $b->{channels}{'#test'} = $ctx;
    my $lookup = sub { Mediabot::DBCommands::checkResponder($b,undef,'Bob',@_) };
    my @burst = map { $lookup->('#test','ping') } 1..1000;
    is(scalar(grep { $_ != 100 } @burst),0,'all misses preserve the Hailo fallback threshold');
    is($reads,1,'1000 repeated misses need one SELECT');
    $clock += 0.75;
    $lookup->('#test','ping');
    is($reads,1,'a hit before expiry reuses the result');
    $clock += 0.25;
    $lookup->('#test','ping');
    is($reads,2,'hits do not extend the exact one-second deadline');
    $lookup->('#other','ping');
    $lookup->('#test','PING');
    is($reads,4,'channel and exact text partition lookups');
    my $other = fixture_1437();
    $other->{dbh} = $db;
    Mediabot::DBCommands::checkResponder($other,undef,'Bob','#test','ping');
    is($reads,5,'bot instances never share cached decisions');
    $ctx->{args} = ['#test',75,'PING','|','pong'];
    ok(Mediabot::DBCommands::addResponder_ctx($ctx),'channel responder added');
    is($lookup->('#test','ping'),25,'channel addition invalidates collation aliases');
    $db->do('UPDATE RESPONDERS SET chance=40');
    is($lookup->('#test','ping'),40,'positive matches are always read again');
    is($lookup->('#other','ping'),100,'channel rule does not leak');
    $ctx->{args} = ['#test','PING'];
    ok(Mediabot::DBCommands::delResponder_ctx($ctx),'channel responder removed');
    ok(!exists($b->{_responder_misses}),'deletion clears even other negative entries');
    $lookup->('#test','ping');
    $lookup->('#other','ping');
    $ctx->{args} = [99,'ping','|','pong'];
    ok(Mediabot::DBCommands::addResponder_ctx($ctx),'global responder added');
    is_deeply([map { $lookup->($_,'ping') } ('#test','#other')],[1,1],
        'global addition visible in both channels immediately');
    $reads=0;
    $lookup->('#test',"unique-$_") for 1..1000;
    is($reads,1000,'unique text always reaches SQL');
    my $cache=$b->{_responder_misses};
    is_deeply([scalar(keys %{$cache->{seen}}),scalar(@{$cache->{order}})],[256,256],
        'both FIFO and index stay bounded');
    is(scalar(grep { length($_) != 32 } @{$cache->{order}}),0,'FIFO retains fixed-size digests');
    $lookup->('#test','unique-1000');
    $lookup->('#test','unique-1');
    is($reads,1001,'newest hit retained, oldest evicted');
    $db->begin_work;
    $lookup->('#test','transaction') for 1..2;
    $db->rollback;
    is($reads,1003,'transaction-local misses are not published');
    {
        local $b->{dbh};
        is($lookup->('#test','offline'),100,'unavailable connection preserves the fallback');
    }
    $lookup->('#test','offline');
    is($reads,1004,'an unavailable connection cannot seed an empty result');
    for my $mode (qw(prepare execute fetch finish)) {
        local $b->{dbh}=bless {AutoCommit=>1,mode=>$mode},'MB1813::Fault';
        $lookup->('#test',$mode) for 1..2;
        is($b->{dbh}{calls},2,"$mode failure cannot populate the cache");
    }
}
{
    no warnings qw(redefine once);
    my (@jobs, @sent);
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, \%args;
        return 1;
    };
    my $hailo_active = 0;
    local *Mediabot::Helpers::chanset_enabled = sub { $hailo_active };
    local *MB1062::Bot::hailo_should_chatter = sub { ++$_[0]{fallback}; 0 };
    local *MB1062::Bot::getIdChansetList = sub { undef };
    local *Mediabot::DBCommands::botPrivmsg = sub { push @sent, [@_[1,2]] };
    my $b = fixture_1437();
    $b->{db} = {};
    require Mediabot::Metrics;
    my $metrics = $b->{metrics} = Mediabot::Metrics->new(enabled=>1);
    my $metric = sub { $metrics->get("mediabot_responder_$_[0]") };
    is($metric->('queue_depth'),0,'idle responder queue is visible');
    is($metric->('queries_total'),0,'idle SQL count is zero');
    my $drain = sub { Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue}) };
    my $finish = sub {
        my ($label, $value) = @_;
        my $j = shift @jobs;
        is($j->{label}, $label, "expected worker $label");
        $value = {values=>$value, queries=>scalar @$value} if $label eq 'responder_lookup';
        $j->{on_done}->({ok=>1, value=>$value});
        $j->{on_done}->({ok=>1, value=>$value});
    };
    invoke_1437($b, 'Alice');
    invoke_1437($b, 'Bob');
    $drain->();
    is(scalar @jobs, 1, 'one lookup worker for the burst');
    ok(!$b->{_responder_pending}, 'nothing delivered inline');
    is($metric->('queue_depth'),2,'active batch included');
    $finish->('responder_lookup', [0,0]);
    is_deeply([map {$metric->($_)} qw(queue_depth messages_total batches_total queries_total)],
        [0,2,1,2],'one batch settled once despite duplicate callback');
    my ($timer) = timers_1437($b);
    $timer->invoke_event('on_expire');
    ok($b->{_responder_pending}, 'reservation survives timer until delivery read completes');
    $finish->('responder_delivery', {id_responders=>3, answer=>'hello %n'});
    is_deeply(\@sent, [['#test','hello Alice']], 'fresh answer for first sender only');
    $finish->('responder_hits', 1);
    ok(!$b->{_responder_pending}, 'slot released after delivery');
    invoke_1437($b);
    $drain->();
    $finish->('responder_lookup', [0]);
    ok(!$b->{fallback} && !$b->{_responder_pending}, 'winning draw during cooldown suppresses Hailo');
    invoke_1437($b);
    $drain->();
    $hailo_active = 1; # Enabled while the lookup is pending.
    $finish->('responder_lookup', [undef]);
    invoke_1437($b);
    is($metric->('cache_hits_total'),1,'immediate hit counted once');
    is($b->{fallback}, 2, 'empty and cached empty both pass to Hailo');
    is(scalar @jobs, 0, 'cached miss needs no worker');
    delete $b->{_responder_misses};
    invoke_1437($b);
    $drain->();
    $hailo_active = 0;
    $finish->('responder_lookup', [undef]);
    invoke_1437($b);
    is($b->{fallback}, 2, 'disable during lookup suppresses both deferred and cached fallback');
    $hailo_active = 1;
    delete $b->{_responder_misses};
    invoke_1437($b);
    $drain->();
    ++$b->{_responder_epoch};
    $finish->('responder_lookup', [undef]);
    ok(!$b->{_responder_misses}, 'edit during lookup cannot restore a stale miss');
    invoke_1437($b);
    $drain->();
    $b->{wit_runtime_state}->mark_left('#test');
    $b->{wit_runtime_state}->mark_joined('#test');
    $finish->('responder_lookup', [undef]);
    is($b->{fallback}, 2, 'stale results never enter Hailo after rejoin');
    $b->{last_responder_ts} = 0;
    invoke_1437($b);
    $drain->();
    $finish->('responder_lookup', [0]);
    ($timer) = timers_1437($b);
    $timer->invoke_event('on_expire');
    $b->{irc} = bless {connected=>1}, 'MB1062::IRC';
    $finish->('responder_delivery', {id_responders=>4,answer=>'stale'});
    ok(!$b->{_responder_pending} && @sent == 1 && !@jobs, 'transport swap cancels delivery and counter');
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        $args{on_done}->({ok=>0});
        return undef;
    };
    invoke_1437($b);
    $drain->();
    is($metric->('worker_errors_total'),1,'single admission failure');
    is($metric->('sql_errors_total'),0,'no spurious SQL error');
    is($metric->('invalidations_total'),2,'edit and rejoin are not timeouts');
    is($b->{fallback}, 3, 'worker refusal settles once with Hailo fallback');
    ok(!$b->{_responder_misses}, 'worker failure never caches an absence');
    my $clock = 5;
    local *Mediabot::ResponderQueue::now = sub { $clock };
    invoke_1437($b) for 1..160;
    is(scalar @{$b->{_responder_queue}{rows}}, 128, 'capacity includes in-flight prefix');
    $drain->();
    is($b->{fallback}, 19, 'one batch handles at most sixteen turns');
    $clock += 3;
    $drain->();
    is_deeply([map {$metric->($_)} qw(rejections_total expirations_total queue_depth)],
        [32,112,0],'saturation and expiration use separate counters');
    ok(!$b->{_responder_queue} && $b->{fallback} == 19, 'expired backlog is discarded');
}
{
    no warnings qw(redefine once);
    my $b = fixture_1437();
    $b->{db} = {};
    my ($jobs, $calls) = (0, 0);
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    local *Mediabot::ResponderQueue::run = sub {
        ++$jobs;
        $_[3]->({queries => 1, values => [undef]});
    };
    local *Mediabot::Helpers::chanset_enabled = sub { 1 };
    local *MB1062::Bot::getIdChansetList = sub { undef };
    local *MB1062::Bot::hailo_should_chatter = sub {
        die "private fallback detail\n" if ++$calls <= 2;
        return 0;
    };
    invoke_1437($b);
    Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue});
    {
        local $b->{logger}{throws} = 1;
        is(invoke_1437($b), '', 'cached miss contains both fallback and logger exceptions');
    }
    is(invoke_1437($b), '', 'the next cached turn still runs');
    is_deeply([$jobs, $calls], [1, 3], 'no retry, duplicate fallback or extra worker');
    is_deeply([grep { $_->[0] == 1 } @{$b->{logger}{attempts}}],
        [[1, 'Responder: turn failed'], [1, 'Responder: turn failed']],
        'one sanitized diagnostic per failure and none for a false result');
}
{
    no warnings qw(redefine once);
    my $b = fixture_1437();
    my $metrics = $b->{metrics} = Mediabot::Metrics->new(enabled=>1);
    my $metric = sub { $metrics->get("mediabot_responder_$_[0]") };
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError=>1});
    $db->do('CREATE TABLE CHANNEL (id_channel INTEGER, name TEXT)');
    $db->do('CREATE TABLE RESPONDERS (id_channel INTEGER, responder TEXT, chance INTEGER, answer TEXT)');
    my (@delivered, $workers);
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    local *Mediabot::ResponderQueue::run = sub {
        my ($bot, $label, $work, $done) = @_;
        ++$workers;
        $done->($work->($db));
    };
    my $turn = sub {
        my ($channel, $text) = @_;
        Mediabot::ResponderQueue::enqueue($b, $channel, $text, sub { push @delivered, $text });
    };
    $turn->('#test', 'first');
    $turn->('#other', 'stale');
    $turn->('#test', 'last');
    $b->{wit_runtime_state}->mark_left('#other');
    $b->{wit_runtime_state}->mark_joined('#other');
    Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue});
    is_deeply(\@delivered, [qw(first last)], 'valid turns retain their order across a stale middle turn');
    is_deeply([map { $metric->($_) } qw(queries_total messages_total invalidations_total queue_depth)],
        [2,2,1,0], 'rejoined channel excluded from SQL and batch metrics exactly once');

    # A cached miss at the head must not open a connection for a stale tail.
    $turn->('#other', 'old');
    $turn->('#test', 'first');
    $turn->('#other', 'tail');
    $b->{wit_runtime_state}->mark_left('#other');
    Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue});
    is($workers, 1, 'cached survivor needs no second lookup worker');
    is_deeply([map { $metric->($_) } qw(queries_total cache_hits_total invalidations_total queue_depth)],
        [2,1,3,0], 'no phantom SQL or cache hits for discarded turns');
    is_deeply(\@delivered, [qw(first last first)], 'only the cached survivor runs');
}
{
    no warnings qw(redefine once);
    my (@jobs, @seen);
    my $b = fixture_1437();
    $b->{db} = {};
    my $metrics = $b->{metrics} = Mediabot::Metrics->new(enabled=>1);
    my $metric = sub { $metrics->get("mediabot_hailo_exclusion_$_[0]") };
    is($metric->('queue_capacity'), Mediabot::Hailo::ExclusionQueue::CAPACITY(), 'advertised capacity matches queue');
    is($metric->('queue_depth'), 0, 'idle queue is visible');
    for my $key (qw(cache_lookups cache_hits queries batches messages coalesced rejections
                    expirations invalidations discards sql_errors worker_errors)) {
        is($metric->($key.'_total'), 0, "$key starts at zero");
    }
    my $arm = \&Mediabot::Hailo::ExclusionQueue::_arm;
    local *Mediabot::Hailo::ExclusionQueue::_arm = sub {};
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, \%args;
        return 1;
    };
    my $request = sub {
        my ($nick) = @_;
        my $gate = Mediabot::Hailo::ExclusionQueue::request($b, '#test', $nick);
        Mediabot::Hailo::ExclusionQueue::when_allowed($b, $gate, sub { push @seen, $nick });
        return $gate;
    };
    my $drain = sub { Mediabot::Hailo::ExclusionQueue::_drain($b) };
    my $complete = sub {
        my $job = shift @jobs;
        is($job->{label}, 'hailo_exclusion', 'fixed task label');
        $job->{on_done}->({ok=>1, value=>[@_]});
        $job->{on_done}->({ok=>1, value=>[@_]});
    };
    local *Mediabot::Helpers::current_dbh = sub { die 'unexpected parent SQL' };
    {
        local *Mediabot::Hailo::_hailo_config_ignores_nick = sub { 1 };
        $request->('LocalBot');
        is($metric->('cache_lookups_total'), 0, 'local exclusions do not probe the SQL cache');
    }
    $request->('Warm');
    $drain->();
    $complete->(0);
    $request->($_) for qw(Alice Warm ALICE Ignored);
    is_deeply(\@seen, ['Warm'], 'a hit waits behind an earlier miss');
    $drain->();
    is($metric->('queue_depth'), 4, 'active batch included until settlement');
    $complete->(0, 1);
    is_deeply(\@seen, [qw(Warm Alice Warm ALICE)], 'one read per literal folded key, in order');
    $request->('ignored');
    $request->('alice');
    is(scalar @jobs, 0, 'idle cache hits need no worker');
    is_deeply(\@seen, [qw(Warm Alice Warm ALICE alice)], 'positive and negative hits retain meaning');
    is_deeply([map { $metric->($_) } qw(cache_lookups_total cache_hits_total queries_total
        batches_total messages_total coalesced_total queue_depth)], [7,3,3,2,5,1,0],
        'no extra cache probes from callbacks, repeated nick shares one SQL read');
    like($metrics->render_prometheus, qr/^mediabot_hailo_exclusion_queue_duration_seconds_count 5$/m,
        'one duration per queued turn despite duplicate callbacks');
    @seen = ();
    $request->('Edited');
    $drain->();
    ++$b->{_hailo_excl_epoch};
    $complete->(0);
    ok(!exists $b->{_hailo_excl_cache}{edited}, 'ignore edits invalidate in-flight reads');
    $request->('Rejoined');
    $drain->();
    $b->{wit_runtime_state}->mark_left('#test');
    $b->{wit_runtime_state}->mark_joined('#test');
    $complete->(0);
    my $late = $request->('Late');
    $drain->();
    $late->{start} -= 4;
    $complete->(0);
    $request->('NewBot');
    $drain->();
    {
        local *Mediabot::Hailo::_hailo_config_ignores_nick = sub { 1 };
        $complete->(0);
    }
    $request->('Malformed');
    $drain->();
    $complete->(undef);
    {
        local *Mediabot::AsyncWorker::start = sub {
            my ($class,%args) = @_;
            $args{on_done}->({ok=>0});
            return undef;
        };
        $request->('Refused');
        $drain->();
    }
    ok(!$b->{_hailo_excl_queue} && !exists($b->{_hailo_excl_cache}{refused}),
        'inline refusal settles once without a cache entry');
    is_deeply(\@seen, [], 'stale, unavailable and malformed turns are silent');
    $request->('Refused');
    $drain->();
    $complete->(0);
    is_deeply(\@seen, ['Refused'], 'next message retries');
    @seen = ();
    $request->("Guest$_") for 1..129;
    is(scalar @{$b->{_hailo_excl_queue}}, 128, 'queue has a hard capacity');
    $drain->();
    $request->('During');
    is(scalar @{$b->{_hailo_excl_queue}}, 128, 'active batch counts toward capacity');
    $complete->((0) x 16);
    is_deeply(\@seen, [map { "Guest$_" } 1..16], 'one batch handles sixteen messages');
    $_->{start} -= 4 for @{$b->{_hailo_excl_queue}};
    $drain->() while $b->{_hailo_excl_queue};
    is(scalar @jobs, 0, 'expired backlog opens no connection');
    is_deeply([map { $metric->($_) } qw(rejections_total expirations_total invalidations_total
        worker_errors_total sql_errors_total queue_depth)], [2,113,2,2,0,0],
        'refusal, malformed reply, stale generation and expiry counted once');
    $request->('SqlFault');
    $drain->();
    my $job = shift @jobs;
    $job->{on_done}->({ok=>0,error=>'worker_exception',detail=>"hailo_exclusion_sql_error\n"}) for 1..2;
    is($metric->('sql_errors_total'), 1, 'one SQL error for duplicate notification');
    {
        local $b->{loop} = bless {}, 'MB1862::UnavailableTimer';
        $request->('NoTimer');
        $arm->($b);
        is($metric->('discards_total'), 1, 'timer failure counts discarded messages');
        is($metric->('queue_depth'), 0, 'timer failure releases depth');
    }
    {
        local $b->{metrics} = bless {}, 'MB1862::BrokenMetrics';
        $request->('Survivor');
        $drain->();
        $complete->(0);
        is($seen[-1], 'Survivor', 'missing telemetry methods cannot disrupt admission or dispatch');
    }
    unlike($metrics->render_prometheus, qr/^mediabot_hailo_exclusion_.*(?:Alice|Guest|#test)/m,
        'no nicknames or channel labels in exclusion series');
}
{
    no warnings qw(redefine once);
    my $b = fixture_1437();
    $b->{db} = {};
    my (@jobs, @seen);
    local *Mediabot::Hailo::ExclusionQueue::_arm = sub {};
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, \%args;
        return 1;
    };
    my $activity = sub {
        my ($id) = @_;
        my $gate = Mediabot::Hailo::ExclusionQueue::request($b, '#test', 'Alice');
        Mediabot::Hailo::ExclusionQueue::when_allowed($b, $gate, sub {
            push @seen, $id;
            die "private activity detail\n" if $id == 1 || $id == 3;
        });
    };
    $activity->(1);
    $activity->(2);
    Mediabot::Hailo::ExclusionQueue::_drain($b);
    $jobs[0]{on_done}->({ok=>1, value=>[0]});
    is_deeply(\@seen, [1,2], 'one failing continuation leaves its batch sibling intact');
    ok(eval { $activity->(3); 1 }, 'cached failure returns control to the IRC handler');
    $activity->(4);
    is_deeply(\@seen, [1..4], 'each activity runs once and the next cache hit succeeds');
    is(scalar @jobs, 1, 'one shared exclusion lookup without retries');
    is_deeply([grep { $_->[0] == 1 } @{$b->{logger}{lines}}],
        [[1,'Hailo exclusion: deferred callback failed']], 'both paths share a rate-limited generic warning');
    my $gate = Mediabot::Hailo::ExclusionQueue::request($b, '#test', 'Alice');
    my @pair = Mediabot::Hailo::ExclusionQueue::when_allowed($b, $gate, sub { (0,1) });
    is_deeply(\@pair, [0,1], 'cached callback keeps list context');
    is(scalar Mediabot::Hailo::ExclusionQueue::when_allowed($b, $gate, sub { 0 }), 0,
        'false callback result is preserved');
}
{
    no warnings qw(redefine once);
    my $b = fixture_1437();
    $b->{db} = {};
    my (@jobs, @seen, $arms, $attempts);
    local *Mediabot::Hailo::ExclusionQueue::_arm = sub { ++$arms };
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, \%args;
        return 1;
    };
    my $request = sub {
        my ($nick) = @_;
        my $gate = Mediabot::Hailo::ExclusionQueue::request($b, '#test', $nick);
        Mediabot::Hailo::ExclusionQueue::when_allowed($b, $gate, sub { push @seen, $nick });
    };
    $request->($_) for qw(Alice ALICE Bob);
    Mediabot::Hailo::ExclusionQueue::_drain($b);
    $request->('Carol');
    {
        my $remember = \&Mediabot::Hailo::_remember_exclusion;
        local *Mediabot::Hailo::_remember_exclusion = sub {
            if ($_[1] eq 'alice') {
                ++$attempts;
                die "private cache detail\n";
            }
            return $remember->(@_);
        };
        ok(eval { $jobs[0]{on_done}->({ok=>1, value=>[0,0]}); 1 }, 'cache failure contained');
    }
    is_deeply(\@seen, ['Bob'], 'only the unrelated allowed nick runs');
    is($attempts, 1, 'coalesced turns share the failed publication');
    is_deeply([grep { $_->[0] == 1 } @{$b->{logger}{lines}}],
        [[1,'Hailo exclusion: cache update failed']], 'cache warning omits private details');
    is($arms, 2, 'next timer armed for arrivals during the batch');
    is(scalar @{$b->{_hailo_excl_queue}}, 1, 'only Carol remains queued');
    if ($arms == 2) {
        Mediabot::Hailo::ExclusionQueue::_drain($b);
        $jobs[1]{on_done}->({ok=>1, value=>[0]});
    }
    is_deeply(\@seen, [qw(Bob Carol)], 'next batch runs without replay');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    $b->{db} = {};
    my (@timers, @jobs, @seen);
    local *MB2146::Loop::watch_time = sub {
        my ($loop, %args) = @_;
        push @timers, $args{code};
        die "timer setup failed\n" if @timers == 1;
        return scalar @timers;
    };
    $b->{loop} = bless {}, 'MB2146::Loop';
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, \%args;
        return 1;
    };
    my $request = sub {
        my ($nick) = @_;
        my $gate = Mediabot::Hailo::ExclusionQueue::request($b, '#test', $nick);
        Mediabot::Hailo::ExclusionQueue::when_allowed($b, $gate, sub { push @seen, $nick });
    };
    $request->('Alice');
    ok(!$b->{_hailo_excl_queue}, 'failed registration releases its queue');
    $request->('Bob');
    $timers[0]->();
    is(scalar @jobs, 0, 'late callback from failed registration cannot start a new batch');
    $timers[1]->() for 1..2;
    is(scalar @jobs, 1, 'repeated expiry starts only one worker');
    $request->('Carol');
    $_->{on_done}->({ok=>1,value=>[0]}) for @jobs;
    is_deeply(\@seen, ['Bob'], 'only the current batch delivers');
    is(scalar @{$b->{_hailo_excl_queue} || []}, 1, 'arrival during the lookup survives');
    $timers[2]->() if $timers[2];
    $jobs[-1]{on_done}->({ok=>1,value=>[0]});
    is_deeply(\@seen, [qw(Bob Carol)], 'next batch delivers once in order');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    my (@timers, @jobs, @seen);
    local *MB2147::Loop::watch_time = sub {
        my ($loop, %args) = @_;
        return push @timers, $args{code};
    };
    $b->{loop} = bless {}, 'MB2147::Loop';
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, \%args;
        return 1;
    };
    my $enqueue = sub {
        my ($text) = @_;
        Mediabot::ResponderQueue::enqueue($b, '#test', $text, sub { push @seen, $text });
    };
    my $complete = sub {
        $_[0]{on_done}->({ok=>1, value=>{queries=>1, values=>[50]}});
    };
    $enqueue->('first');
    $timers[0]->() for 1..2;
    is(scalar @jobs, 1, 'repeated responder expiry starts one lookup');
    $enqueue->('second');
    $complete->($_) for @jobs;
    is_deeply(\@seen, ['first'], 'first turn runs once');
    $timers[0]->();
    is(scalar @jobs, 1, 'old expiry cannot start the next batch on the same queue');
    $timers[1]->();
    $complete->($jobs[-1]);
    is_deeply(\@seen, [qw(first second)], 'arrival during the lookup runs once in order');
    ok(!$b->{_responder_queue}, 'responder queue released');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    my (@jobs, @seen, $arms);
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1; ++$arms };
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, \%args;
        return 1;
    };
    my $enqueue = sub {
        my ($text) = @_;
        Mediabot::ResponderQueue::enqueue($b, '#test', $text, sub { push @seen, [$text, $_[1]] });
    };
    $enqueue->($_) for qw(miss match miss);
    Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue});
    $enqueue->('later');
    {
        # Fail the real remember() after its FIFO append.
        require Hash::Util;
        my %seen_keys;
        Hash::Util::lock_ref_keys(\%seen_keys);
        $b->{_responder_misses} = {seen=>\%seen_keys, order=>[]};
        $jobs[0]{on_done}->({ok=>1, value=>{queries=>2, values=>[undef, 37, undef]}});
    }
    is_deeply(\@seen, [['miss',100], ['match',37], ['miss',100]], 'cache failure preserves lookup results and order');
    ok(!$b->{_responder_misses}, 'partially written miss cache is discarded');
    is_deeply([grep { $_->[0] == 1 } @{$b->{logger}{lines}}],
        [[1,'Responder: cache update failed']], 'one generic warning per failed batch');
    is($arms, 2, 'arrival during the failed cache update gets its own timer');
    if ($arms == 2) {
        Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue});
        $jobs[1]{on_done}->({ok=>1, value=>{queries=>1, values=>[undef]}});
        $enqueue->('later');
    }
    is_deeply([@seen[3,4]], [['later',100], ['later',100]], 'next batch and its cache hit both run');
    is(scalar @jobs, 2, 'no replay or extra lookup');
}
{
    no warnings qw(once redefine);
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    for my $mode (qw(prepare execute fetch finish)) {
        my $b = fixture_1437();
        my $db = bless {mode=>$mode}, 'MB1813::Fault';
        my (@errors, @seen);
        local *Mediabot::ResponderQueue::run = sub {
            my ($bot, $label, $work, $done) = @_;
            my $report = eval { $work->($db) };
            push @errors, $@ if $@;
            $done->($report);
        };
        my $lookup = sub {
            Mediabot::ResponderQueue::enqueue($b, '#test', 'ping', sub { push @seen, $_[1] });
            Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue}) if $b->{_responder_queue}{busy};
        };
        $lookup->();
        $db->{mode} = 'ok';
        $lookup->() for 1..2;
        is_deeply(\@errors, ["responder_sql_error\n"], "$mode failure uses the SQL marker");
        is($db->{calls}, 2, "$mode failure is retried on the next message and only a clean miss is cached");
        is_deeply(\@seen, [100,100,100], "$mode preserves one fallback per message");
    }
}
{
    no warnings qw(once redefine);
    require Hash::Util;
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    for my $stage (qw(enqueue drain)) {
        my $b = fixture_1437();
        my (@seen, $runs, $released);
        local *Mediabot::ResponderQueue::run = sub {
            ++$runs;
            $_[3]->({queries=>2, values=>[37, undef]});
        };
        my $enqueue = sub {
            Mediabot::ResponderQueue::enqueue($b, '#test', $_[0], sub { push @seen, $_[1] });
        };
        my $expire = sub {
            my %keys = (old=>3);
            Hash::Util::lock_hashref(\%keys);
            $b->{_responder_misses} = {seen=>\%keys, order=>['old']};
        };
        ok(eval {
            $expire->() if $stage eq 'enqueue';
            $enqueue->($_) for qw(match miss);
            $expire->() if $stage eq 'drain';
            Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue});
            $released = !$b->{_responder_queue};
            $enqueue->('miss');
            1;
        }, "$stage contains a cache expiry failure");
        is_deeply(\@seen, [37,100,100], "$stage preserves order and rebuilds the miss cache");
        ok($runs && $runs == 1 && $released, "$stage releases the queue after one lookup");
        is_deeply([grep { $_->[0] == 1 } @{$b->{logger}{lines}}],
            [[1,'Responder: cache read failed']], "$stage logs one generic warning");
    }
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    my (@timers, @jobs, @seen);
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *MB2151::Loop::watch_time = sub {
        my ($loop, %args) = @_;
        push @timers, $args{code};
    };
    $b->{loop} = bless {}, 'MB2151::Loop';
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, $args{on_done};
        return 1;
    };
    my $enqueue = sub {
        my ($text) = @_;
        Mediabot::ResponderQueue::enqueue($b, '#test', $text, sub { push @seen, $text });
    };
    Mediabot::ResponderQueue::enqueue($b, '#test', 'first', sub {
        push @seen, 'first';
        delete $b->{_responder_queue};
        $enqueue->('fresh');
    });
    $enqueue->('stale');
    $timers[0]->();
    $jobs[0]->({ok=>1, value=>{queries=>2, values=>[32,45]}});
    is_deeply(\@seen, ['first'], 'replacing the queue revokes remaining callbacks');
    ok($b->{_responder_queue}, 'old completion preserves the replacement queue');
    $timers[1]->();
    is(scalar @jobs, 2, 'replacement timer starts its lookup');
    $jobs[1]->({ok=>1, value=>{queries=>1, values=>[61]}}) if $jobs[1];
    is_deeply(\@seen, [qw(first fresh)], 'replacement turn runs once');
    ok(!$b->{_responder_queue}, 'replacement queue released');
}
{
    no warnings qw(once redefine);
    local *MB2152::DB::selectrow_hashref = sub { $_[0]{row} };
    local *MB2152::DB::err = sub { $_[0]{error} };
    local *MB2152::DB::do = sub { $_[0]{updated} };
    local *Mediabot::DBCommands::evalAction = sub { 'hello' };
    my (@sent, @errors, @results);
    local *Mediabot::DBCommands::botPrivmsg = sub { push @sent, $_[2] };
    my $db = bless {}, 'MB2152::DB';
    local *Mediabot::ResponderQueue::run = sub {
        my ($bot, $label, $work, $done) = @_;
        my $result = eval { $work->($db) };
        push @errors, [$label, $@] if $@;
        push @results, $result;
        $done->($result);
    };
    my $deliver = sub {
        my $b = fixture_1437();
        my $job = $b->{_responder_pending} = {};
        my $binding = Mediabot::IRC::DeliveryContext::capture_delivery_context($b, '#test');
        Mediabot::DBCommands::_deliver_async($b, $job, $binding, undef, 'Alice', '#test', 'ping');
        return !$b->{_responder_pending};
    };
    $db->{error} = 42;
    ok($deliver->(), 'failed delivery read releases the reservation');
    is_deeply([splice @errors], [['responder_delivery',"responder_sql_error\n"]], 'read error uses SQL marker');
    delete $db->{error};
    $deliver->();
    is_deeply($results[-1], {}, 'clean miss remains a successful empty result');
    is_deeply(\@sent, [], 'neither read sends a message');
    $db->{row} = {id_responders=>3, answer=>'hello'};
    ok($deliver->(), 'failed counter update releases the reservation');
    is_deeply([splice @errors], [['responder_hits',"responder_sql_error\n"]], 'counter error uses SQL marker');
    $db->{updated} = '0E0';
    $deliver->();
    is_deeply(\@errors, [], 'zero affected rows is a successful update');
    is_deeply(\@sent, [qw(hello hello)], 'counter results never replay a delivery');
}
{
    no warnings qw(once redefine);
    local *MB2153::DB::connect_isolated_handle = sub { $_[0] };
    local *MB2153::DB::do = sub { $_[0]{status} };
    local *MB2153::DB::disconnect = sub { 1 };
    local *MB2153::Metrics::add = sub { $_[0]{$_[1]} += $_[2] };
    my (@errors, @results, @work);
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        my $value = eval { $args{child}->() };
        my $error = $@;
        chomp $error;
        push @errors, $error if length $error;
        my $report = length($error)
            ? {ok=>0, error=>'worker_exception', detail=>$error}
            : {ok=>1, value=>$value};
        $args{on_done}->($report) for 1..2;
        return 1;
    };
    my $b = fixture_1437();
    $b->{db} = bless {}, 'MB2153::DB';
    $b->{metrics} = bless {}, 'MB2153::Metrics';
    for my $status (undef, '0E0') {
        $b->{db}{status} = $status;
        Mediabot::ResponderQueue::run($b, 'responder_lookup',
            sub { push @work, $_[0]{status}; return 37 },
            sub { push @results, $_[0] });
    }
    is_deeply(\@work, ['0E0'], 'only a configured session runs the work');
    is_deeply(\@errors, ['responder_sql_error'], 'session failure uses the SQL marker');
    is_deeply(\@results, [undef,37], 'one fallback then one success despite duplicate completion');
    is($b->{metrics}{mediabot_responder_sql_errors_total}, 1, 'session failure counted once');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    $b->{loop} = bless {}, 'MB2154::Loop';
    $b->{metrics} = bless {}, 'MB2154::Metrics';
    local *MB2154::Metrics::set = sub { $_[0]{$_[1]} = $_[2] };
    local *MB2154::Metrics::add = sub { $_[0]{$_[1]} += $_[2] };
    local *Mediabot::ResponderQueue::now = sub { 5 };
    my (@timers, @seen, @jobs);
    my $enqueue = sub {
        my ($text) = @_;
        Mediabot::ResponderQueue::enqueue($b, '#test', $text, sub { push @seen, $text });
    };
    local *MB2154::Loop::watch_time = sub {
        my ($loop, %args) = @_;
        push @timers, $args{code};
        return 2 if @timers > 1;
        delete $b->{_responder_queue};
        $enqueue->('fresh');
        die "old timer refused\n";
    };
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, $args{on_done};
        return 1;
    };
    $enqueue->('old');
    is($b->{metrics}{mediabot_responder_queue_depth}, 1, 'failed timer preserves replacement depth');
    is($b->{metrics}{mediabot_responder_discards_total}, 1, 'only the old turn is discarded');
    $timers[0]->();
    is(scalar @jobs, 0, 'retained callback from refused timer is inert');
    $timers[1]->();
    is(scalar @jobs, 1, 'replacement timer starts its lookup');
    $jobs[0]->({ok=>1, value=>{queries=>1, values=>[37]}}) if @jobs;
    is_deeply(\@seen, ['fresh'], 'replacement turn survives registration failure');
    is($b->{metrics}{mediabot_responder_queue_depth}, 0, 'replacement drains normally');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    $b->{loop} = bless {}, 'MB2155::Loop';
    my (@seen, $retained);
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *Mediabot::ResponderQueue::run = sub { $_[3]->({queries=>1, values=>[37]}) };
    local *MB2155::Loop::watch_time = sub {
        my ($loop, %args) = @_;
        if (!$retained) { $retained = $args{code} }
        else { $args{code}->() }
        die "registration failed\n";
    };
    my $enqueue = sub {
        my ($text) = @_;
        Mediabot::ResponderQueue::enqueue($b, '#test', $text, sub { push @seen, $text });
    };
    ok(!$enqueue->('refused'), 'enqueue reports a discarded turn as rejected');
    ok(!$b->{_responder_queue}, 'refusal releases the queue');
    $retained->();
    is_deeply(\@seen, [], 'refused timer cannot replay the turn');
    ok($enqueue->('inline'), 'expiry before registration throws is still accepted');
    is_deeply(\@seen, ['inline'], 'inline turn delivered once');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    my $clock = 5;
    my (@jobs, @seen);
    local *Mediabot::ResponderQueue::now = sub { $clock };
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    local *Mediabot::ResponderQueue::run = sub { push @jobs, $_[3] };
    local *MB2156::Metrics::add = sub { $_[0]{$_[1]} += $_[2] };
    local *MB2156::Metrics::set = sub { $_[0]{$_[1]} = $_[2] };
    my $metrics = $b->{metrics} = bless {}, 'MB2156::Metrics';
    my $enqueue = sub {
        my ($id) = @_;
        Mediabot::ResponderQueue::enqueue($b, '#test', "msg$id", sub { push @seen, $id });
    };
    $enqueue->($_) for 1..127;
    $clock = 6;
    $enqueue->(128);
    my $q = $b->{_responder_queue};
    $clock = 7;
    Mediabot::ResponderQueue::_drain($b, $q);
    ok(!$enqueue->('full'), 'live backlog still enforces capacity');
    $clock = 8;
    ok($enqueue->(129), 'expired waiting turn makes room during lookup');
    is(scalar @{$q->{rows}}, 128, 'active batch counts toward capacity');
    is($q->{rows}[0]{text}, 'msg1', 'in-flight prefix stays in place');
    is($metrics->{mediabot_responder_expirations_total}, 1, 'one waiting turn reclaimed');
    $jobs[0]->({queries=>16, values=>[(37)x16]});
    Mediabot::ResponderQueue::_drain($b, $q);
    $jobs[1]->({queries=>2, values=>[37,37]});
    is_deeply(\@seen, [128,129], 'live turns run once in order');
    is($metrics->{mediabot_responder_expirations_total}, 127, 'each expiration counted once');
    is($metrics->{mediabot_responder_rejections_total}, 1, 'only live saturation rejects');
    is($metrics->{mediabot_responder_queue_depth}, 0, 'queue drains completely');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    my (@jobs, @seen);
    local *Mediabot::ResponderQueue::now = sub { 5 };
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    local *Mediabot::ResponderQueue::run = sub { push @jobs, $_[3] };
    local *MB2157::Metrics::add = sub { $_[0]{$_[1]} += $_[2] };
    local *MB2157::Metrics::set = sub { $_[0]{$_[1]} = $_[2] };
    my $metrics = $b->{metrics} = bless {}, 'MB2157::Metrics';
    my $enqueue = sub {
        my ($id) = @_;
        Mediabot::ResponderQueue::enqueue($b, '#test', "msg$id", sub { push @seen, $id });
    };
    $enqueue->($_) for 1..128;
    my $q = $b->{_responder_queue};
    Mediabot::ResponderQueue::_drain($b, $q);
    ++$b->{_responder_epoch};
    ok($enqueue->(129), 'edit frees a waiting slot before the active lookup returns');
    is($q->{rows}[16]{text}, 'msg18', 'oldest waiting turn removed after the active prefix');
    is($metrics->{mediabot_responder_invalidations_total}, 1, 'reclaimed turn counted as invalidated');
    $jobs[0]->({queries=>16, values=>[(37)x16]});
    Mediabot::ResponderQueue::_drain($b, $q);
    $jobs[1]->({queries=>1, values=>[37]}) if $jobs[1];
    is_deeply(\@seen, [129], 'only the post-edit turn runs');
    is($metrics->{mediabot_responder_invalidations_total}, 128, 'each stale turn counted once');
    ok(!$metrics->{mediabot_responder_rejections_total}, 'no spurious rejection after edit');
}
{
    no warnings qw(once redefine);
    my $b = fixture_1437();
    $b->{db} = {};
    my (@jobs, @seen);
    local *Mediabot::Hailo::ExclusionQueue::_arm = sub {};
    local *Mediabot::AsyncWorker::start = sub {
        my ($class, %args) = @_;
        push @jobs, $args{on_done};
        return 1;
    };
    local *MB2158::Metrics::add = sub { $_[0]{$_[1]} += $_[2] };
    local *MB2158::Metrics::set = sub { $_[0]{$_[1]} = $_[2] };
    local *MB2158::Metrics::observe = sub { ++$_[0]{observed} };
    my $metrics = $b->{metrics} = bless {}, 'MB2158::Metrics';
    my $request = sub {
        my ($id) = @_;
        my $turn = Mediabot::Hailo::ExclusionQueue::request($b, '#test', "Nick$id");
        Mediabot::Hailo::ExclusionQueue::when_allowed($b, $turn, sub { push @seen, $id });
        return $turn;
    };
    $request->($_) for 1..128;
    my $q = $b->{_hailo_excl_queue};
    Mediabot::Hailo::ExclusionQueue::_drain($b);
    ok(!$request->(129)->{waiting}, 'live Hailo backlog rejects overflow');
    $_->{start} -= 4 for @$q[0..126];
    my $old = $q->[16];
    ok($request->(130)->{waiting}, 'expired waiting turn makes room during Hailo lookup');
    ok(!exists $old->{waiting}, 'reclaimed turn releases its callbacks');
    is($q->[0]{nick}, 'Nick1', 'active Hailo prefix stays in place');
    is(scalar @$q, 128, 'Hailo capacity remains bounded');
    is($metrics->{mediabot_hailo_exclusion_expirations_total}, 1, 'one expiration at admission');
    $jobs[0]->({ok=>1, value=>[(0)x16]});
    for (1..6) {
        Mediabot::Hailo::ExclusionQueue::_drain($b);
    }
    my $live = grep { $_->{nick} eq 'Nick128' || $_->{nick} eq 'Nick130' } @$q;
    Mediabot::Hailo::ExclusionQueue::_drain($b);
    $jobs[1]->({ok=>1, value=>[(0)x$live]}) if $jobs[1];
    is_deeply(\@seen, [128,130], 'live Hailo callbacks run once in order');
    is($metrics->{mediabot_hailo_exclusion_rejections_total}, 1, 'only live saturation rejects');
    is($metrics->{observed}, 129, 'each accepted turn contributes one duration');

    # A new exclusion epoch invalidates waiting turns before their TTL.
    @seen = ();
    @jobs = ();
    $request->($_) for 201..328;
    $q = $b->{_hailo_excl_queue};
    Mediabot::Hailo::ExclusionQueue::_drain($b);
    ++$b->{_hailo_excl_epoch};
    my $stale = $q->[16];
    ok($request->(329)->{waiting}, 'exclusion edit makes room for a fresh turn');
    ok(!exists $stale->{waiting}, 'invalidated waiting turn releases its callbacks');
    is($metrics->{mediabot_hailo_exclusion_invalidations_total}, 1, 'one invalidation at admission');
    $jobs[0]->({ok=>1, value=>[(0)x16]});
    Mediabot::Hailo::ExclusionQueue::_drain($b) for 1..7;
    $jobs[1]->({ok=>1, value=>[0]}) if $jobs[1];
    is_deeply(\@seen, [329], 'only the post-edit Hailo turn runs');
    is($metrics->{mediabot_hailo_exclusion_invalidations_total}, 128, 'each stale turn counted once');
    is($metrics->{mediabot_hailo_exclusion_rejections_total}, 1, 'edit adds no rejection');
}
{
    no warnings qw(once redefine);
    local *Mediabot::Hailo::ExclusionQueue::_arm = sub {};
    local *Mediabot::ResponderQueue::_arm = sub { $_[1]{busy} = 1 };
    local *MB2161::Metrics::add = sub { $_[0]{$_[1]} += $_[2] };
    local *MB2161::Metrics::set = sub { $_[0]{$_[1]} = $_[2] };
    local *MB2161::Metrics::observe = sub {};
    # One bit per batch chooses the worker that completes first.
    for my $mask (0, 255, 85) {
        my $b = fixture_1437();
        $b->{db} = {};
        my $metrics = $b->{metrics} = bless {}, 'MB2161::Metrics';
        my (%jobs, @wins, @fallback);
        local *Mediabot::AsyncWorker::start = sub {
            my ($class, %args) = @_;
            push @{$jobs{$args{label}}}, $args{on_done};
            return 1;
        };
        # Model the public callback: a winning responder bypasses Hailo.
        my $submit = sub {
            my ($id) = @_;
            my $gate = Mediabot::Hailo::ExclusionQueue::request($b, '#test', "User$id");
            Mediabot::ResponderQueue::enqueue($b, '#test', "text$id", sub {
                return push @wins, $id if $_[1] == 0;
                Mediabot::Hailo::ExclusionQueue::when_allowed($b, $gate, sub { push @fallback, $id });
            });
        };
        $submit->($_) for 1..128;
        for my $batch (0..8) {
            if ($batch == 8) { $submit->(161); $submit->(162) } # both paths after saturation
            Mediabot::Hailo::ExclusionQueue::_drain($b);
            Mediabot::ResponderQueue::_drain($b, $b->{_responder_queue});
            if (!$batch) { $submit->($_) for 129..160 }
            my @ids = $batch == 8 ? (161,162) : (16*$batch+1 .. 16*$batch+16);
            my %reply = (
                hailo_exclusion => [map { $_ % 5 ? 0 : 1 } @ids],
                responder_lookup => {queries=>scalar @ids, values=>[map { $_ % 7 ? undef : 0 } @ids]},
            );
            my @order = qw(hailo_exclusion responder_lookup);
            @order = reverse @order if $mask & (1 << $batch);
            for my $label (@order) {
                my $done = shift @{$jobs{$label}} or die "missing $label batch $batch";
                $done->({ok=>1, value=>$reply{$label}}) for 1..2;
            }
        }
        my @accepted = (1..128, 161,162);
        is_deeply(\@wins, [grep { !($_ % 7) } @accepted], "responder wins once in order ($mask)");
        is_deeply(\@fallback, [grep { $_ % 7 && $_ % 5 } @accepted], "only allowed misses reach Hailo ($mask)");
        for my $name (qw(hailo_exclusion responder)) {
            is_deeply([map { $metrics->{"mediabot_" . $name . "_$_"} } qw(rejections_total messages_total queue_depth)],
                [32,130,0], "$name accounts for overflow and recovery ($mask)");
        }
        ok(!$b->{_hailo_excl_queue} && !$b->{_responder_queue} && !grep({ @$_ } values %jobs),
            "no pending work after duplicate completions ($mask)");
    }
}
# A direct exclusion lookup can finish while an earlier batch is in flight.
{
    no warnings qw(once redefine);
    local *Mediabot::Hailo::ExclusionQueue::_arm = sub {};
    my $done;
    local *Mediabot::AsyncWorker::start = sub {
        my ($class,%args) = @_;
        $done = $args{on_done};
        return 1;
    };
    local *Mediabot::Helpers::current_dbh = sub { return bless {}, 'MB2255::DB' };
    local *Mediabot::Hailo::_hailo_statement = sub { return {row=>{present=>1}} };
    my $b = fixture_1437();
    my @seen;
    my $submit = sub {
        my ($nick) = @_;
        my $turn = Mediabot::Hailo::ExclusionQueue::request($b, '#test', $nick);
        Mediabot::Hailo::ExclusionQueue::when_allowed($b, $turn, sub { push @seen, $nick });
    };
    $submit->($_) for qw(Alice ALICE Bob);
    Mediabot::Hailo::ExclusionQueue::_drain($b);
    is(Mediabot::Hailo::is_hailo_excluded_nick($b,'alice'),1,'direct lookup confirms exclusion');
    my $entry = $b->{_hailo_excl_cache}{alice};
    $done->({ok=>1,value=>[0,0]}) for 1..2;
    $submit->('Alice');
    is_deeply(\@seen,['Bob'],'late allow cannot release either spelling or the next message');
    is($b->{_hailo_excl_cache}{alice},$entry,'confirmed exclusion retains its original lifetime');
    ok(!$b->{_hailo_excl_queue},'other turns finish without leaving queued work');
}
is_deeply(\@warnings,[],'native scheduling, cancellation and expiry remain warning-free');
done_testing;
