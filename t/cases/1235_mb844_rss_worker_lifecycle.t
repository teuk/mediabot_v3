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
# Discovery has its own single-flight ticket, separate from the feed slots.
for my $mode (qw(throw refuse inline inline_throw inline_refuse)) {
    my ($r)=runtime844();
    $MB844RSSWorker::mode=$mode;
    is($r->tick,0,"$mode: unsuccessful discovery starts no polls");
    ok(!$r->{discovery},"$mode: subsequent discovery is possible");
    is(scalar @{$r->{completed}},0,"$mode: no upstream error attributed to a feed");
}
{
    my ($r)=runtime844();
    $MB844RSSWorker::mode='defer';
    $r->{max_workers}=2;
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
done_testing;
