use strict;
use warnings;
use Test::More;
use IO::Async::Loop;
use Time::HiRes qw(time);
use Mediabot::RSS::Runtime;

{
    package MB844RSSWorker;
    our (@jobs,$mode);
    sub start {
        my($class,%args)=@_;
        push @jobs,\%args;
        die "synthetic launch exception\n" if $mode eq 'throw';
        return undef if $mode eq 'refuse';
        $args{on_done}->({ok=>1,value=>{ok=>1,announcements=>[]}}) if $mode =~ /^inline/;
        die "exception after completion\n" if $mode eq 'inline_throw';
        return undef if $mode eq 'inline_refuse';
        return bless {},$class;
    }
    package MB844RSSLogger;
    sub log {push @{$_[0]{lines}},$_[2];1}
    package MB844RSSRuntime;
    our @ISA=('Mediabot::RSS::Runtime');
    sub _worker_done {
        my($self,$feed,$result)=@_;
        push @{$self->{completed}},[$feed->{id_rss_feed},$result];
        push @{$self->{busy_at_completion}},$self->inflight_count;
        $self->{completion_hook}->($self,$feed,$result) if $self->{completion_hook};
        return 1;
    }
    sub _drain_ready_channels {$_[0]{drains}++;1}
    sub _child_poll {{ok=>1,announcements=>[]}}
}
sub runtime844 {
    @MB844RSSWorker::jobs=();
    my $loop=IO::Async::Loop->really_new;
    my $r=MB844RSSRuntime->new(bot=>{_start_time=>1,logger=>bless({lines=>[]},'MB844RSSLogger')},
        loop=>$loop,worker_class=>'MB844RSSWorker');
    $r->{completed}=[];$r->{busy_at_completion}=[];
    return($r,$loop);
}
my $feed={id_rss_feed=>7,channel=>'#i/o',label=>'Example'};
for my $mode (qw(throw refuse inline inline_throw inline_refuse)) {
    my($r)=runtime844();$MB844RSSWorker::mode=$mode;
    my $value;my $ok=eval {$value=$r->_start_feed_worker($feed);1};
    ok($ok,"$mode: worker launch failure/completion cannot escape the scheduler");
    is($value//0,$mode eq 'inline'?1:0,"$mode: launch result is bounded");
    is($r->inflight_count,0,"$mode: terminal launch releases worker capacity");
    is(scalar keys %{$r->{inflight_channels}},0,"$mode: terminal launch releases the channel barrier");
    is(scalar keys %{$r->{workers}},0,"$mode: completed handle is not retained");
    is(scalar @{$r->{completed}},1,"$mode: exactly one terminal result reaches RSS processing");
    is($r->{busy_at_completion}[0],0,"$mode: capacity is released before invoking the consumer");
    $MB844RSSWorker::mode='defer';
    is($r->_start_feed_worker($feed),1,"$mode: the same feed can recover on a later attempt");
    is($r->inflight_count,1,"$mode: replacement attempt owns one slot");
}

{
    my($r)=runtime844();$MB844RSSWorker::mode='defer';
    $r->_start_feed_worker($feed);my $old=$MB844RSSWorker::jobs[-1];
    $old->{on_done}->({ok=>1,value=>{ok=>1,announcements=>[]}});
    $r->_start_feed_worker($feed);my $new=$MB844RSSWorker::jobs[-1];my $handle=$r->{workers}{7};
    $old->{on_done}->({ok=>1,value=>{ok=>1,announcements=>[{line=>'obsolete'}]}});
    is($r->inflight_count,1,'duplicate completion cannot release a successor slot');
    is($r->{workers}{7},$handle,'duplicate completion cannot remove the successor handle');
    is(scalar @{$r->{completed}},1,'duplicate completion cannot replace a fresh RSS candidate');
    $new->{on_done}->({ok=>1,value=>{ok=>1,announcements=>[]}});
    is($r->inflight_count,0,'successor releases its own slot');
    is(scalar @{$r->{completed}},2,'successor completion is consumed once');
}

{
    my($r)=runtime844();$MB844RSSWorker::mode='inline';
    my $successor;
    $r->{completion_hook}=sub {
        my($self)=@_;delete $self->{completion_hook};
        $MB844RSSWorker::mode='defer';$self->_start_feed_worker($feed);$successor=$self->{workers}{7};
    };
    $r->_start_feed_worker($feed);
    is($r->inflight_count,1,'inline completion may start a successor without losing its reservation');
    is($r->{workers}{7},$successor,'returning old launch cannot overwrite the successor handle');
    is(scalar @{$r->{completed}},1,'inline reentrancy has one completion');
}

{
    my($r)=runtime844();$MB844RSSWorker::mode='defer';
    $r->{completion_hook}=sub {die "consumer failed\n"};
    $r->_start_feed_worker($feed);my $job=$MB844RSSWorker::jobs[-1];
    ok(eval {$job->{on_done}->({ok=>1,value=>{ok=>1}});1},'a consumer exception is contained');
    is($r->inflight_count,0,'consumer exception does not pin capacity');
    delete $r->{completion_hook};
    is($r->_start_feed_worker($feed),1,'a later poll remains possible after consumer failure');
}

{
    # Real AsyncWorker setup can complete synchronously without a returned
    # handle. Exercise it rather than relying exclusively on injected workers.
    my($r)=runtime844();$r->{worker_class}='Mediabot::AsyncWorker';$r->{loop}=bless({},'MB844NoLoop');
    is($r->_start_feed_worker($feed),0,'native invalid-loop setup refuses the launch');
    is(scalar @{$r->{completed}},1,'native setup error is consumed once');
    is($r->inflight_count,0,'native setup failure releases capacity');
}

{
    my($r,$loop)=runtime844();$r->{worker_class}='Mediabot::AsyncWorker';
    is($r->_start_feed_worker($feed),1,'real offline fork/pipe RSS worker starts');
    my $deadline=time()+3;
    $loop->loop_once(.01) while $r->inflight_count && time()<$deadline;
    is($r->inflight_count,0,'real worker completion releases the slot');
    is(scalar @{$r->{completed}},1,'real worker value reaches RSS exactly once');
    ok($r->{completed}[0][1]{ok} && $r->{completed}[0][1]{value}{ok},'real child packet remains intact');
    is(scalar keys %{$r->{workers}},0,'real completed handle is released');
}
# MB1884: zero series before traffic, no dynamic feed/channel labels.
require Mediabot::Metrics;
{
    my $m=Mediabot::Metrics->new(enabled=>1);
    my @series=grep { /^mediabot_discovery_/ } split /\n/,$m->render_prometheus;
    is(scalar @series,41,'nine outcomes, two start counters and two 15-series histograms');
    ok(!(grep { !/ 0$/ } @series),'all discovery series start at zero');
    ok(!$m->begin_discovery('#private'),'reject unbounded sources');
    ok(!Mediabot::Metrics->new(enabled=>0)->begin_discovery('rss'),'disabled monitoring skips timing');
}
# Discovery has its own single-flight ticket, separate from the feed slots.
for my $mode (qw(throw refuse inline inline_throw inline_refuse)) {
    my ($r)=runtime844();
    $MB844RSSWorker::mode=$mode;
    my $m=$r->{bot}{metrics}=Mediabot::Metrics->new(enabled=>1);
    is($r->tick,0,"$mode: unsuccessful discovery starts no polls");
    is($m->get('mediabot_discovery_results_total',{source=>'rss',result=>'error'}),1,"$mode counts one failure");
    ok(!$r->{discovery},"$mode: subsequent discovery is possible");
    is(scalar @{$r->{completed}},0,"$mode: no upstream error attributed to a feed");
}
{
    my ($r)=runtime844();
    $MB844RSSWorker::mode='defer';
    my $m=$r->{bot}{metrics}=Mediabot::Metrics->new(enabled=>1);
    $r->{max_workers}=2;
    $r->tick;
    my $empty=shift @MB844RSSWorker::jobs;
    is(($m->get('mediabot_discovery_callback_seconds',{source=>'rss'})||{})->{count},0,'worker wait is outside callback');
    {
        no warnings 'redefine';
        my $now=10;
        local *Time::HiRes::clock_gettime=sub { $now };
        local *MB844RSSRuntime::_drain_ready_channels=sub { $now+=0.125 };
        $empty->{on_done}->({ok=>1,value=>[]});
        is($m->get('mediabot_discovery_callback_seconds',{source=>'rss'})->{sum},0.125,
            'parent timing includes ready channel drain');
    }
    $r->_start_feed_worker($feed);
    my $poll=shift @MB844RSSWorker::jobs;
    $r->tick;
    $r->tick;
    is(scalar @MB844RSSWorker::jobs,1,'ticks share a pending discovery');
    my $job=shift @MB844RSSWorker::jobs;
    is($job->{label},'rss_discovery','separate bounded metric label');
    ok(!$job->{workload},'discovery does not take a reserved poll slot');
    $poll->{on_done}->({ok=>1,value=>{ok=>1}});
    my $packet={ok=>1,value=>[$feed,map {+{%$feed,id_rss_feed=>$_}} (8,8,9,10)]};
    $job->{on_done}->($packet);
    $job->{on_done}->($packet);
    is_deeply([map {$_->{label}} @MB844RSSWorker::jobs],['rss poll 8','rss poll 9'],
        'recheck capacity, ignore a finished poll, duplicate rows and duplicate callbacks');
    $r->tick;
    is(scalar @MB844RSSWorker::jobs,2,'no new discovery at capacity');
    $_->{on_done}->({ok=>1,value=>{ok=>1}}) for splice @MB844RSSWorker::jobs;
    $r->tick;
    my $stale=shift @MB844RSSWorker::jobs;
    $r->retire_irc_output;
    $r->tick;
    is(scalar @MB844RSSWorker::jobs,0,'retired discovery keeps its slot until completion');
    $stale->{on_done}->($packet);
    is($r->inflight_count,0,'retired result cannot poll');
    $r->tick;
    my $fresh=shift @MB844RSSWorker::jobs;
    $stale->{on_done}->($packet);
    ok($r->{discovery},'old callback cannot release a newer discovery');
    $r->{bot}{irc_reconnect_in_progress}=1;
    $fresh->{on_done}->($packet);
    is($r->inflight_count,0,'reconnect suppresses an outstanding result');
    $r->{bot}{irc_reconnect_in_progress}=0;
    $r->tick;
    my $busy=shift @MB844RSSWorker::jobs;
    $busy->{on_done}->({ok=>0,error=>'worker_busy'});
    ok(!$r->{discovery},'refusal frees the discovery slot without a fallback');
    $r->tick;
    my $late=shift @MB844RSSWorker::jobs;
    $r->_start_feed_worker($feed);
    $late->{on_done}->($packet);
    is($r->inflight_count,2,'capacity consumed since submission is respected');
    is_deeply([map { $m->get('mediabot_discovery_results_total',{source=>'rss',result=>$_}) }
        qw(empty nonempty error stale)],[1,2,1,2],'RSS counts each owned completion once');
    is($m->get('mediabot_discovery_starts_total',{source=>'rss'}),3,'only polls started by discovery');
    is(($m->get('mediabot_discovery_callback_seconds',{source=>'rss'})||{})->{count},6,'one timing per RSS result');
}
{
    my ($r,$loop)=runtime844();
    $r->{worker_class}='Mediabot::AsyncWorker';
    pipe(my $reader, my $writer) or die $!;
    my $parent=$$;
    no warnings qw(once redefine);
    local *Mediabot::RSS::Runtime::_parent_repo=sub { die 'unexpected parent read' };
    local *Mediabot::RSS::Runtime::_child_due=sub {
        die 'expected child' if $$ == $parent;
        close $writer;
        die 'missing loop signal' unless sysread($reader,my $byte,1);
        return [$feed];
    };
    $r->tick;
    my $deadline=time()+3;
    my $responsive=0;
    $loop->watch_time(after=>0.02,code=>sub {
        $responsive=1 if $r->{discovery};
        syswrite($writer,'1');
    });
    $loop->loop_once(.01) while ($r->{discovery} || $r->inflight_count) && time()<$deadline;
    ok($responsive,'loop timer fires while the discovery child is busy');
    is(scalar @{$r->{completed}},1,'real asynchronous discovery dispatches exactly one poll');
}
# MB1874: the receipt is independent of poll tickets and IRC generations.
{
    package MB1874::Policy;
    sub observe {{}}
    sub status {{active=>$_[0]{paced},wait=>0}}
    sub rotation_order { $_[2] }
    sub reserve { ++$_[0]{used}; return {allowed=>1} }
    package MB1874::Repo;
    sub is_feed_enabled {1}
    sub paced_delivery_keys { return {7=>'a'x64} }
    sub mark_announced {die "acknowledgement in parent"}
    package MB1874::IRC;
    sub is_connected {1}
}
{
    no warnings qw(once redefine);
    require MB907RSSTimerFixture;
    local *Mediabot::RSS::Runtime::_launch_delivery = \&MB907RSSTimerFixture::inline_delivery;
    local *Mediabot::RSS::Runtime::_parent_repo=sub {bless {},'MB1874::Repo'};
    my @sent;
    local *Mediabot::Helpers::botPrivmsg=sub {push @sent,$_[2];1};
    local @MB844RSSWorker::jobs;
    local $MB844RSSWorker::mode='defer';
    my $loop=IO::Async::Loop->really_new;
    my $policy=bless {paced=>0,used=>0},'MB1874::Policy';
    my $r=Mediabot::RSS::Runtime->new(loop=>$loop,pacing=>$policy,
        bot=>{irc=>bless({},'MB1874::IRC'),_start_time=>1},worker_class=>'MB844RSSWorker');
    my $add=sub {
        my ($letter)=@_;
        $r->_enqueue_announcements(channel=>'#i/o',feed_id=>7,
            items=>[{item_key=>$letter x 64,line=>$letter}]);
    };
    my $next=sub {shift @MB844RSSWorker::jobs};
    my $ok=sub {+{ok=>1,value=>{qid=>'7:'.($_[0] x 64)}}};
    $add->('a');
    my $first=$next->();
    is($first->{label},'rss_ack','dedicated receipt task');
    $add->('a'); $add->('b');
    is_deeply(\@sent,[qw(a b)],'send order preserved without duplicating a pending key');
    is(scalar @MB844RSSWorker::jobs,0,'only one active receipt');
    $r->retire_irc_output;
    $first->{on_done}->({ok=>0,error=>'timeout'});
    is(scalar @{$r->{ack_order}},2,'timeout retains receipts across IRC retirement');
    $r->_pump_ack;
    my $second=$next->();
    $first->{on_done}->($ok->('a'));
    is(scalar @{$r->{ack_order}},2,'stale completion cannot release successor');
    $second->{on_done}->($ok->('b'));
    my $retry=$next->();
    $retry->{on_done}->($ok->('b'));
    is($r->diagnostic_status('#i/o')->{unconfirmed_acks},1,'wrong key cannot confirm a receipt');
    for my $mode (qw(refuse throw)) {
        local $MB844RSSWorker::mode=$mode;
        $r->_pump_ack;
        $next->();
        ok(!$r->{ack_active} && @{$r->{ack_order}}==1,"$mode defers without losing the key");
    }
    $r->_start_feed_worker($feed);
    my $old_poll=$next->();
    $r->_pump_ack;
    $next->()->{on_done}->($ok->('a'));
    $old_poll->{on_done}->({ok=>1,value=>{ok=>1,announcements=>[{item_key=>'a'x64,line=>'late'}]}});
    is_deeply(\@sent,[qw(a b)],'late pre-confirmation poll cannot republish the accepted article');
    ok(!$r->{ack_active} && !keys %{$r->{unconfirmed}} && !$r->queued_count,'receipt state drained');

    $policy->{paced}=1;
    my @full=map { '8:'.sprintf('%064x',$_) } 1..1000;
    $r->{ack_order}=[@full];
    $r->{unconfirmed}={map {$_=>'#other'} @full};
    $add->('a');
    is($policy->{used},0,'saturation consumes no quota');
    is($r->queued_count,1,'hold the unsent candidate');
    is_deeply($r->{ack_order},\@full,'no unconfirmed key evicted');
    $r->_pump_ack;
    $next->()->{on_done}->({ok=>1,value=>{qid=>$full[0]}});
    $r->_drain_ready_channels;
    is($policy->{used},1,'one free slot admits a new send');
    is_deeply(\@sent,[qw(a b a)],'one additional acceptance');
    is(scalar @{$r->{ack_order}},1000,'receipt count stays bounded');
    @MB844RSSWorker::jobs=();
}
# MB1893: the parent classifies the final decision before attempting output.
{
    no warnings qw(once redefine);
    local @MB844RSSWorker::jobs;
    local $MB844RSSWorker::mode='defer';
    my $meter=Mediabot::Metrics->new(enabled=>1);
    my $policy=bless {paced=>1,used=>0},'MB1874::Policy';
    my $r=Mediabot::RSS::Runtime->new(loop=>IO::Async::Loop->really_new,
        pacing=>$policy,bot=>{metrics=>$meter,irc=>bless({},'MB1874::IRC')},worker_class=>'MB844RSSWorker');
    for my $check ([empty=>{keep=>[],enabled=>0}], [disabled=>{keep=>[0],enabled=>0}],
            [deferred=>{keep=>[0],enabled=>1}]) {
        $r->_enqueue_announcements(channel=>'#test',feed_id=>7,
            items=>[{item_key=>'a'x64,line=>'test'}]);
        my $job=shift @MB844RSSWorker::jobs;
        local $r->{dispatching}=($check->[0] eq 'deferred');
        $job->{on_done}->({ok=>1,value=>$check->[1]});
        is($meter->get('mediabot_rss_delivery_results_total',{result=>$check->[0]}),1,$check->[0]);
    }
    is($policy->{used},0,'no quota used for negative or deferred decisions');
}
# MB1892: delay just the decision, keeping local quota and send observable.
{
    no warnings qw(once redefine);
    local @MB844RSSWorker::jobs;
    local $MB844RSSWorker::mode='defer';
    my $policy=bless {paced=>1,used=>0},'MB1874::Policy';
    my $meter=Mediabot::Metrics->new(enabled=>1);
    my @series=grep { /^mediabot_rss_delivery_/ } split /\n/,$meter->render_prometheus;
    is(scalar @series,13,'MB1893 fixed RSS series');
    ok(!(grep { !/ 0$/ } @series),'delivery counters start at zero');
    my $bot={metrics=>$meter,irc=>bless({},'MB1874::IRC')};
    my $r=Mediabot::RSS::Runtime->new(loop=>IO::Async::Loop->really_new,
        pacing=>$policy,bot=>$bot,worker_class=>'MB844RSSWorker');
    my @sent;
    local *Mediabot::Helpers::botPrivmsg=sub {push @sent,$_[2];1};
    local *Mediabot::RSS::Runtime::_parent_repo=sub {die 'parent SQL'};
    my $offer=sub {
        $r->_enqueue_announcements(channel=>'#test',feed_id=>7,
            items=>[{item_key=>'a'x64,line=>$_[0]}]);
    };
    my $next=sub {shift @MB844RSSWorker::jobs};
    my $valid={ok=>1,value=>{keep=>[0],enabled=>1,reads=>{selection=>2,enabled=>1,'#private'=>9}}};
    $offer->('old');
    my $first=$next->();
    is($first->{label},'rss_delivery','dedicated delivery read');
    $offer->('replacement');
    $r->_drain_ready_channels;
    is(scalar @MB844RSSWorker::jobs,0,'one read per channel');
    $first->{on_done}->($valid);
    ok(!@sent && !$policy->{used} && $r->queued_count==1,'same key replacement revokes snapshot');
    $r->_drain_ready_channels;
    $r->invalidate_delivery('#TEST');
    $next->()->{on_done}->($valid);
    ok(!@sent && !$policy->{used},'management command revokes decision');
    for my $bad ({ok=>0},{ok=>1,value=>{keep=>[1],enabled=>1}},
            {ok=>1,value=>{keep=>[0,0],enabled=>1}}) {
        $r->_drain_ready_channels;
        $next->()->{on_done}->($bad);
        ok(!@sent && !$policy->{used} && $r->queued_count==1,'failed or malformed read stays retryable');
    }
    $r->_drain_ready_channels;
    $next->()->{on_done}->({ok=>1,value=>{failure=>'connection_error'}});
    $r->_drain_ready_channels;
    my $old=$next->();
    $r->retire_irc_output;
    $offer->('new');
    $old->{on_done}->($valid);
    ok(!@sent && $r->queued_count==1,'retired result cannot own replacement queue');
    my $fresh=$next->();
    $fresh->{on_done}->($valid) for 1..2;
    is_deeply(\@sent,['new'],'only current result accepted once');
    is($policy->{used},1,'one quota slot used');
    is($next->()->{label},'rss_ack','acceptance triggers receipt');
    for my $check ([stale=>3],[worker_error=>3],[connection_error=>1],[eligible=>1]) {
        is($meter->get('mediabot_rss_delivery_results_total',{result=>$check->[0]}),$check->[1],
            "one outcome per owned callback for $check->[0]");
    }
    is($meter->get('mediabot_rss_delivery_reads_total',{stage=>'selection'}),8,
        'batch reads include stale work and exclude duplicate callbacks');
    unlike($meter->render_prometheus,qr/#private/,'no dynamic worker labels');
}
# Exercise the real child boundary with a private SQLite file. Only replace
# MariaDB's SET SESSION statement. All receipt SQL uses the real repository.
{
    package MB1874::DB;
    sub connect_isolated_handle {
        my ($self)=@_;
        die 'parent connection' if $$ == $self->{parent};
        my $db=DBI->connect($self->{dsn},'','',{RaiseError=>1,PrintError=>0});
        $db->{Callbacks}={do=>sub {
            if ($_[1] =~ /^SET SESSION /) { undef $_; return 1 }
            return;
        }};
        $db->sqlite_busy_timeout(200);
        $db->sqlite_create_function('NOW',0,sub {1});
        return $db;
    }
}
{
    require DBI;
    require File::Temp;
    my $dir=File::Temp::tempdir(CLEANUP=>1);
    my $dsn="dbi:SQLite:dbname=$dir/receipt.sqlite";
    my $db=DBI->connect($dsn,'','',{RaiseError=>1,PrintError=>0});
    $db->do('CREATE TABLE RSS_ITEM(id_rss_feed INTEGER,item_key TEXT,announced_at INTEGER)');
    my $key='d'x64;
    my $qid="7:$key";
    $db->do('INSERT INTO RSS_ITEM VALUES (7,?,NULL)',undef,$key);
    my $owner=bless {parent=>$$,dbh=>$db,dsn=>$dsn},'MB1874::DB';
    my $loop=IO::Async::Loop->really_new;
    my $r=Mediabot::RSS::Runtime->new(loop=>$loop,bot=>{db=>$owner,dbh=>$db});
    my $wait=sub {
        my $deadline=time()+5;
        $loop->loop_once(.01) while $r->{ack_active} && time()<$deadline;
        die 'stuck receipt' if $r->{ack_active};
    };
    $r->{unconfirmed}{$qid}='#test';
    push @{$r->{ack_order}},$qid;
    $db->do('BEGIN IMMEDIATE');
    $r->_pump_ack;
    my $responsive;
    $loop->later(sub { $responsive=1 if $r->{ack_active} });
    $wait->();
    ok($responsive && $r->{ack_retry}{$qid},'locked child leaves loop responsive and receipt retryable');
    $db->do('ROLLBACK');
    $r->_pump_ack;
    $wait->();
    ok(!$r->{unconfirmed}{$qid} && $db->selectrow_array('SELECT announced_at FROM RSS_ITEM'),
        'isolated retry updates SQL and leaves parent handle usable');
    {
        no warnings qw(once redefine);
        $db->do('CREATE TABLE RSS_FEED(id_rss_feed INTEGER, enabled INTEGER)');
        $db->do('INSERT INTO RSS_FEED VALUES (7,1)');
        $db->do('UPDATE RSS_ITEM SET announced_at=NULL');
        $r->{bot}{irc}=bless {},'MB1874::IRC';
        $r->{pacing}=bless {paced=>0},'MB1874::Policy';
        my @sent;
        local *Mediabot::Helpers::botPrivmsg=sub {push @sent,$_[2];1};
        $r->_enqueue_announcements(channel=>'#test',feed_id=>7,
            items=>[{item_key=>$key,line=>'isolated'}]);
        ok(!@sent && $r->queued_count==1,'native read returns before output');
        my $end=time()+5;
        $loop->loop_once(.01) while $r->queued_count && time()<$end;
        $wait->();
        is_deeply(\@sent,['isolated'],'native read releases one legacy line');
        ok($db->selectrow_array('SELECT announced_at FROM RSS_ITEM'),'native read followed by isolated receipt');
        $db->do('DROP TABLE RSS_FEED');
    }
    $db->do('DROP TABLE RSS_ITEM');
    $r->{unconfirmed}{$qid}='#test';
    push @{$r->{ack_order}},$qid;
    $r->{ack_retry}{$qid}=1;
    $r->_pump_ack;
    $wait->();
    ok($r->{unconfirmed}{$qid},'failed existence read cannot discard a receipt');
    $db->do('CREATE TABLE RSS_ITEM(id_rss_feed INTEGER,item_key TEXT,announced_at INTEGER)');
    $r->_pump_ack;
    $wait->();
    ok(!keys %{$r->{unconfirmed}},'confirmed deletion retires a receipt');
    $r->{unconfirmed}{$qid}='#test';
    push @{$r->{ack_order}},$qid;
    $r->_pump_ack;
    my $stop=Mediabot::AsyncWorker->shutdown_loop($loop);
    ok($stop->{ok} && !$stop->{remaining} && $r->{unconfirmed}{$qid},
        'shutdown reaps the child without fabricating a confirmation');
}
# MB1888: delayed callbacks never release a successor, even on refusal.
{
    my ($r)=runtime844();
    @MB844RSSWorker::jobs=();
    local $MB844RSSWorker::mode='defer';
    $r->{max_workers}=1;
    $r->_queue_poll_error($feed,'failure');
    my $job=shift @MB844RSSWorker::jobs;
    is($job->{label},'rss_poll_error','dedicated error task');
    is($r->_start_feed_worker($feed),0,'same feed excluded during error write');
    $r->tick;
    is(scalar @MB844RSSWorker::jobs,0,'error task retains bounded capacity');
    $job->{on_done}->({ok=>0});
    $r->tick;
    my $retry=shift @MB844RSSWorker::jobs;
    $job->{on_done}->({ok=>1,value=>{id=>7}});
    ok($r->{poll_errors}{7}{active},'old completion cannot retire retry');
    $retry->{on_done}->({ok=>0});
    is($r->_poll_slots_used,0,'second failure frees slot');
    for my $mode (qw(refuse throw inline_refuse)) {
        local $MB844RSSWorker::mode=$mode;
        $r->_queue_poll_error($feed,'failure');
        is($r->_poll_slots_used,1,"$mode defers retry");
        $r->_pump_poll_error(7);
        is($r->_poll_slots_used,0,"$mode bounded retry");
    }
    @MB844RSSWorker::jobs=();
}
{
    my $dir=File::Temp::tempdir(CLEANUP=>1);
    my $dsn="dbi:SQLite:dbname=$dir/errors.sqlite";
    my $db=DBI->connect($dsn,'','',{RaiseError=>1,PrintError=>0});
    $db->do('CREATE TABLE RSS_FEED(id_rss_feed INTEGER PRIMARY KEY,last_poll_at,last_error_at,last_error)');
    $db->do('INSERT INTO RSS_FEED(id_rss_feed) VALUES(7)');
    my $owner=bless {parent=>$$,dbh=>$db,dsn=>$dsn},'MB1874::DB';
    my $loop=IO::Async::Loop->really_new;
    my $r=Mediabot::RSS::Runtime->new(loop=>$loop,bot=>{db=>$owner,dbh=>$db});
    my $wait=sub {
        my $end=time()+5;
        $loop->loop_once(.01) while $r->{poll_errors}{7} && $r->{poll_errors}{7}{active} && time()<$end;
        die 'stuck poll error' if $r->{poll_errors}{7} && $r->{poll_errors}{7}{active};
    };
    $db->do('BEGIN IMMEDIATE');
    $r->_worker_done($feed,{ok=>0,error=>'timeout',detail=>'private detail'});
    my $responsive;
    $loop->later(sub { $responsive=1 if $r->{poll_errors}{7}{active} });
    $wait->();
    ok($responsive && $r->{poll_errors}{7}{retried},'locked error writer leaves loop responsive');
    $db->do('ROLLBACK');
    $r->_pump_poll_error(7);
    $wait->();
    is($db->selectrow_array('SELECT last_error FROM RSS_FEED'),'RSS worker failed (timeout)',
        'retry advances first poll and omits driver details');
    $db->do('UPDATE RSS_FEED SET last_poll_at=2,last_error=NULL');
    $r->_worker_done({%$feed,last_poll_at=>1},{ok=>0,error=>'timeout'});
    $wait->();
    ok(!$r->_poll_slots_used && $db->selectrow_array('SELECT last_poll_at=2 AND last_error IS NULL FROM RSS_FEED'),
        'newer poll survives late error');
    Mediabot::AsyncWorker->shutdown_loop($loop);
}
done_testing;
