use strict;
use warnings;
use Test::More;
use lib '.', 't/lib';
use IO::Async::Loop;
use Time::HiRes qw(time);
use Mediabot::RandomQuote::Runtime;
use MB813RandomQuoteFixture;

{
    package MB845QuoteWorker;
    our (@jobs,$mode);
    sub start {
        my ($class,%args)=@_;push @jobs,\%args;
        die "private constructor detail\n" if $mode eq 'throw';
        return undef if $mode eq 'refuse';
        $args{on_done}->({ok=>1,value=>{ok=>1,record=>undef}}) if $mode =~ /^inline/;
        die "private constructor detail after callback\n" if $mode eq 'inline_throw';
        return undef if $mode eq 'inline_refuse';
        return bless {},$class;
    }
    package MB845QuoteLogger;
    sub log {push @{$_[0]{lines}},$_[2];1}
    package MB845QuoteRuntime;
    our @ISA=('Mediabot::RandomQuote::Runtime');
    sub _done {
        my ($self,@args)=@_;push @{$self->{completed}},\@args;
        push @{$self->{busy_at_done}},scalar keys %{$self->{inflight}};
        $self->{hook}->($self) if $self->{hook};return 1;
    }
}
sub quote_runtime845 {
    @MB845QuoteWorker::jobs=();
    my $r=MB845QuoteRuntime->new(bot=>{logger=>bless({lines=>[]},'MB845QuoteLogger')},
        loop=>IO::Async::Loop->really_new,worker_class=>'MB845QuoteWorker');
    $r->{completed}=[];$r->{busy_at_done}=[];return $r;
}
for my $mode (qw(throw refuse inline inline_throw inline_refuse)) {
    my $r=quote_runtime845();$MB845QuoteWorker::mode=$mode;
    my $started;ok(eval {$started=$r->_start('#test',1,{revision=>1});1},"$mode: launch is contained");
    is($started,$mode eq 'inline'?1:0,"$mode: launch result retains its contract");
    is(scalar keys %{$r->{inflight}},0,"$mode: terminal attempt releases capacity");
    is(scalar keys %{$r->{workers}},0,"$mode: completed handle is not retained");
    is(scalar @{$r->{completed}},1,"$mode: terminal result is processed once");
    is($r->{busy_at_done}[0],0,"$mode: capacity is free before invoking consumer");
    unlike(join(' ',@{$r->{bot}{logger}{lines}}),qr/private constructor detail/,"$mode: raw constructor details stay private");
    $MB845QuoteWorker::mode='defer';
    is($r->_start('#test',2,{revision=>2}),1,"$mode: a replacement can start");
}
{
    my $r=quote_runtime845();$MB845QuoteWorker::mode='defer';
    $r->_start('#test',1,{revision=>1});my $old=$MB845QuoteWorker::jobs[-1];
    $old->{on_done}->({ok=>1});$r->_start('#test',2,{revision=>2});
    my $new=$MB845QuoteWorker::jobs[-1];my $handle=$r->{workers}{'#test'};
    $old->{on_done}->({ok=>1});
    is(scalar keys %{$r->{inflight}},1,'old completion cannot release a replacement reservation');
    is($r->{workers}{'#test'},$handle,'old completion cannot remove the replacement handle');
    is(scalar @{$r->{completed}},1,'duplicate terminal result is not consumed again');
    is($r->_start('#TEST',3,{revision=>3}),0,'direct overlapping launch is refused case-insensitively');
    is($r->{workers}{'#test'},$handle,'overlap refusal leaves the current handle intact');
    $new->{on_done}->({ok=>1});
    is(scalar keys %{$r->{inflight}},0,'replacement releases its own reservation');
}
for my $mode (qw(inline inline_throw inline_refuse)) {
    my $r=quote_runtime845();$MB845QuoteWorker::mode=$mode;my $replacement;
    $r->{hook}=sub {
        my ($self)=@_;delete $self->{hook};$MB845QuoteWorker::mode='defer';
        $self->_start('#test',2,{revision=>2});$replacement=$self->{workers}{'#test'};
    };
    $r->_start('#test',1,{revision=>1});
    is(scalar keys %{$r->{inflight}},1,"$mode: reentrant successor keeps capacity ownership");
    is($r->{workers}{'#test'},$replacement,"$mode: old launch cannot overwrite successor handle");
    is(scalar @{$r->{completed}},1,"$mode: no second failure after inline completion");
}
{
    my $r=quote_runtime845();$MB845QuoteWorker::mode='defer';
    $r->{hook}=sub {die "consumer error\n"};$r->_start('#test',1,{revision=>1});
    ok(eval {$MB845QuoteWorker::jobs[-1]{on_done}->({ok=>1});1},'consumer exception is contained');
    is(scalar keys %{$r->{inflight}},0,'consumer exception cannot retain capacity');
    delete $r->{hook};is($r->_start('#test',2,{revision=>2}),1,'later work can recover after consumer exception');
    my $invalid=quote_runtime845();$invalid->{worker_class}='Mediabot::AsyncWorker';$invalid->{loop}=bless({},'MB845NoLoop');
    is($invalid->_start('#test',1,{revision=>1}),0,'native setup refusal remains false');
    is(scalar @{$invalid->{completed}},1,'native inline setup failure is consumed once');
    is(scalar keys %{$invalid->{workers}},0,'native setup failure leaves no handle');
}
{
    # Keep the real schedule, SQL selection, final gates and actual fork/pipe.
    my $f=MB813RandomQuoteFixture->new;my $r=$f->{runtime};my $loop=IO::Async::Loop->really_new;
    $r->{loop}=$loop;$r->{worker_class}='Mediabot::AsyncWorker';
    $f->{bot}{conf}->set('main.RANDOM_QUOTE',900);
    my @sent;no warnings 'redefine';
    local *Mediabot::Helpers::botPrivmsg=sub {push @sent,[$_[1],$_[2],$_[3]];1};
    my $settle=sub {
        my $deadline=time()+4;
        $loop->loop_once(.01) while ($r->{discovery} || keys %{$r->{inflight}}) && time()<$deadline;
        ok(!$r->{discovery},'native discovery releases its ticket');
    };
    $r->tick;
    $settle->();
    is(scalar @sent,0,'native schedule still waits one complete first interval');
    is($f->{bot}{db}{checks},0,'discovery uses an isolated handle');
    $f->{now}+=900;
    $r->tick;
    $settle->();
    is(scalar keys %{$r->{inflight}},0,'real child completion releases reservation');
    is(scalar keys %{$r->{workers}},0,'real child completion releases handle');
    is(scalar @sent,1,'real quote is delivered once');
    is($sent[0][0],'#test','native output stays on the selected channel');
    ok($sent[0][2]{no_defer},'native output retains no-catch-up transport policy');
    ok($f->{state}->status('#test',900)->{last_id},'only the accepted native quote id is recorded');
    $r->tick;
    $settle->();
    is(scalar @sent,1,'completion does not retry before the next interval');
    is($f->{dbh}->selectrow_array('SELECT SUM(hits) FROM QUOTES'),0,'automatic selection preserves quote recall counters');
    is($f->{dbh}->selectrow_array('SELECT COUNT(*) FROM QUOTES'),3,'parent connection and quote rows remain intact');
}
for my $mode (qw(throw refuse inline inline_throw inline_refuse)) {
    my $f=MB813RandomQuoteFixture->new;
    my $r=$f->{runtime};
    $r->{worker_class}='MB845QuoteWorker';
    $MB845QuoteWorker::mode=$mode;
    is($r->tick,0,"$mode discovery does not dispatch a quote");
    ok(!$r->{discovery} && !-e "$f->{dir}/state.json","$mode leaves no reservation or schedule");
}
{
    my $f=MB813RandomQuoteFixture->new;
    my ($r,$bot)=@$f{qw(runtime bot)};
    $f->{state}->configure('#test',900,10800);
    $f->{now}+=900;
    require Mediabot::Metrics;
    my $m=$bot->{metrics}=Mediabot::Metrics->new(enabled=>1);
    my $generation=sub { $bot->{wit_runtime_state}->capture_generation('#test') };
    my $next=sub {
        $r->tick;
        my $job=shift @MB813::Worker::jobs;
        is($job->{label},'randomquote_discovery','separate discovery worker');
        return $job;
    };
    $next->()->{on_done}->({ok=>1,value=>[]});
    my $old=$next->();
    $r->tick;
    is(scalar @MB813::Worker::jobs,0,'no overlapping discovery');
    my $stale={ok=>1,value=>[['#test',$generation->()]]};
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    $old->{on_done}->($stale);
    is(scalar @MB813::Worker::jobs,0,'rejoin discards the old generation before claim');
    my $job=$next->();
    $old->{on_done}->($stale);
    ok($r->{discovery},'duplicate completion cannot release successor');
    my $packet={ok=>1,value=>[['#test',$generation->()]]};
    $bot->{irc}=bless({connected=>1},'MB813::IRC');
    $job->{on_done}->($packet);
    is(scalar @MB813::Worker::jobs,0,'replaced transport cannot spend a ticket');
    $job=$next->();
    $job->{on_done}->({ok=>0,error=>'timeout'});
    $job=$next->();
    $job->{on_done}->({ok=>1,value=>[(['#test',$generation->()]) x 1001]});
    is(scalar @MB813::Worker::jobs,0,'oversized list is rejected as a whole');
    $job=$next->();
    $job->{on_done}->($packet);
    $job->{on_done}->($packet);
    is(scalar @MB813::Worker::jobs,1,'unchanged due schedule starts exactly once after recovery');
    is($bot->{db}{checks},0,'no parent ping during discovery');
    is_deeply([map { $m->get('mediabot_discovery_results_total',{source=>'randomquote',result=>$_}) }
        qw(empty nonempty error stale state_error)],[1,2,2,1,0],'quote rows, empty, malformed, failure and stale transport');
    is($m->get('mediabot_discovery_starts_total',{source=>'randomquote'}),1,'one actual quote start');
    is(($m->get('mediabot_discovery_callback_seconds',{source=>'randomquote'})||{})->{count},6,'duplicates do not inflate timing');
}
# MB1883: exercise the parent callback with real schedule reads and claims.
{
    my $f=MB813RandomQuoteFixture->new;
    my ($runtime,$state,$joins)=($f->{runtime},$f->{state},$f->{bot}{wit_runtime_state});
    my $m=$f->{bot}{metrics}=Mediabot::Metrics->new(enabled=>1);
    my @channels=map { "#room$_" } 1..12;
    my @rows=map { [$_,$joins->mark_joined($_)] } @channels;
    $state->configure($_,900,10800) for @channels;
    my $complete=sub {
        my (@batch)=@_;
        $runtime->tick;
        my $job=shift @MB813::Worker::jobs;
        die 'expected discovery' unless $job->{label} eq 'randomquote_discovery';
        $job->{on_done}->({ok=>1,value=>\@batch});
    };
    no warnings 'redefine';
    my $lock=Mediabot::RandomQuote::State->can('_locked');
    our $inside;
    my ($calls,@started)=(0);
    local *Mediabot::RandomQuote::State::_locked=sub {
        ++$calls;
        local $inside=1;
        return $lock->(@_);
    };
    local *Mediabot::RandomQuote::Runtime::_start=sub {
        die 'worker launched under lock' if $inside;
        push @started,$_[1];
        return 1;
    };
    $complete->(@rows);
    is($calls,1,'twelve waiting channels read the calendar once');
    $calls=0;
    $complete->(@rows);
    is($calls,1,'a fresh snapshot on the next completion');
    $calls=0;
    $complete->($rows[0]);
    is($calls,1,'single channel needs no extra read');
    $calls=0;
    $complete->(['#gone',1],['#gone2',1]);
    is($calls,0,'stale-only batch does not touch the state');
    is(scalar @started,0,'no early quotes');

    my $new=['#new',$joins->mark_joined('#new')];
    $complete->(@rows,$new);
    is($state->status('#new',10800)->{wait},$runtime->default_interval,'first observation waits a full interval');
    $f->{now}+=900;
    {
        use Fcntl qw(:flock);
        open my $busy,'+<',"$state->{path}.lock" or die $!;
        flock($busy,LOCK_EX|LOCK_NB) or die $!;
        $calls=0;
        $complete->(@rows);
        is($calls,1,'busy calendar stops the batch after one read attempt');
        is($m->get('mediabot_discovery_results_total',{source=>'randomquote',result=>'state_error'}),1,
            'calendar contention distinguished from worker failure');
        is(scalar @started,0,'no quote while busy');
    }
    --$f->{now};
    {
        my $joined=$runtime->can('_joined');
        local *Mediabot::RandomQuote::Runtime::_joined=sub {
            ++$f->{now} if $_[1] eq '#room2';
            $state->configure('#room3',1800,10800) if $_[1] eq '#room3';
            return $joined->(@_);
        };
        $complete->(@rows);
    }
    is_deeply(\@started,['#room2','#room4'],'fresh clock, changed schedule rechecked, two starts at most');
    is($state->status('#room3',10800)->{wait},1800,'concurrent configuration retained');
    @started=();
    $complete->(@rows);
    is_deeply(\@started,['#room1','#room5'],'next batch sees new deadlines without duplicate attempts');
}
done_testing;
