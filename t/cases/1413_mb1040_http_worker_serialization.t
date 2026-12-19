use strict;
use warnings;
use utf8;
use Test::More;
use Encode qw(encode);
use Digest::SHA qw(sha256_hex);
use JSON::PP ();
use Time::HiRes ();
use IO::Async::Loop;
use Mediabot::AsyncWorker;
use Mediabot::Plugin::HTTPServiceV3;

# Exercise the production fork/JSON/pipe path. Only DNS and the remote HTTP
# endpoint are fixtures; no worker factory or output limit is replaced.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };
my $loop = IO::Async::Loop->really_new;
my ($wire, $status, $type) = ('', 200, 'application/json');
my $service = Mediabot::Plugin::HTTPServiceV3->new(
    loop => $loop,
    resolver => sub { ['93.184.216.34'] },
    requester => sub {
        return {status => $status, headers => {'content-type' => $type}, content => $wire};
    },
);
sub fetch_1413 {
    my ($path, %options) = @_;
    my @responses;
    my $admission = $service->fetch('serialization-v3', {
        url => "https://$path.example.net/item", timeout_seconds => 2,
        cache_ttl_seconds => 0, %options,
    }, sub { push @responses, shift });
    my $deadline = Time::HiRes::time() + 5;
    $loop->loop_once(.01) while !@responses && Time::HiRes::time() < $deadline;
    return ($responses[0], $admission, scalar @responses);
}
sub signature_1413 {
    my ($response, $admission, $callbacks) = @_;
    return ['no_response', $callbacks] unless $response;
    my $bytes = encode('UTF-8', $response->body);
    return [$admission->{accepted} ? 1 : 0, $admission->{cached} ? 1 : 0,
        $callbacks, $response->ok, $response->status, $response->error,
        $response->from_cache, length($bytes), sha256_hex($bytes),
        $service->inflight_count('serialization-v3')];
}
sub expected_1413 {
    my ($body, $code, $cached) = @_;
    return [1, $cached, 1, $code == 200 ? 1 : 0, $code,
        $code == 200 ? '' : "http_$code", $cached, length($body), sha256_hex($body), 0];
}
my $json = JSON::PP::encode_json([('') x 10000]); # 30,001 wire bytes, below the default 32 KiB cap.
$wire = $json;
my @first = fetch_1413('json', cache_ttl_seconds => 60);
is_deeply(signature_1413(@first), expected_1413($json, 200, 0),
    'a valid JSON response below the default HTTP cap survives native worker serialization');
my $decoded = eval { JSON::PP::decode_json($first[0] ? $first[0]->body : '') };
is(ref($decoded) eq 'ARRAY' ? scalar(@$decoded) : -1, 10000,
    'the plugin receives the complete parseable JSON document, not a truncated prefix');
is_deeply(signature_1413(fetch_1413('json', cache_ttl_seconds => 60)), expected_1413($json, 200, 1),
    'the complete escaped response can be reused by the existing positive-TTL cache');
$wire = JSON::PP::encode_json([('') x 10001]);
is_deeply(signature_1413(fetch_1413('json')), expected_1413($wire, 200, 0),
    'an uncached request still obtains a fresh escaped body despite a warm positive cache');

$type = 'text/plain';
$wire = "\x00" x 65536;
my @max = fetch_1413('maximum-escaped', max_bytes => 65536);
is_deeply(signature_1413(@max), expected_1413($wire, 200, 0),
    'six-byte JSON escapes fit for an exact 64 KiB HTTP body without changing its bytes');
$wire = encode('UTF-8', "\x01\"\\é🪄" x 3000);
is_deeply(signature_1413(fetch_1413('utf8')), expected_1413($wire, 200, 0),
    'UTF-8 characters, quotes, backslashes and controls retain their exact body bytes');
$status = 503; $type = 'application/json'; $wire = $json;
is_deeply(signature_1413(fetch_1413('unavailable')), expected_1413($wire, 503, 0),
    'a large HTTP error body preserves its real status instead of becoming a worker-output failure');
$status = 200; $type = 'text/plain'; $wire = 'a' x 65536;
is_deeply(signature_1413(fetch_1413('plain', max_bytes => 65536)), expected_1413($wire, 200, 0),
    'ordinary unescaped bodies at the maximum limit keep their successful behavior');

$wire = 'x' x 32769;
my @oversize = fetch_1413('oversize', cache_ttl_seconds => 60);
is_deeply(signature_1413(@oversize), [1,0,1,0,0,'worker_exception',0,0,sha256_hex(''),0],
    'a body above the HTTP cap is still refused before it can be delivered or cached');
$wire = 'recovered';
is_deeply(signature_1413(fetch_1413('oversize', cache_ttl_seconds => 60)), expected_1413($wire, 200, 0),
    'oversize refusal leaves capacity available and does not populate the response cache');
$wire = "\xff";
is_deeply(signature_1413(fetch_1413('invalid-utf8')), [1,0,1,0,0,'worker_exception',0,0,sha256_hex(''),0],
    'invalid UTF-8 remains a transport failure despite the larger serialized allowance');
$wire = 'valid again';
is_deeply(signature_1413(fetch_1413('invalid-utf8')), expected_1413($wire, 200, 0),
    'a later valid response recovers after malformed text and releases its worker slot');
$wire = "\x00" x 256;
is_deeply(signature_1413(fetch_1413('small-exact', max_bytes => 256)), expected_1413($wire, 200, 0),
    'an explicitly small body limit still accepts the exact boundary');
$wire .= "\x00";
is_deeply(signature_1413(fetch_1413('small-over', max_bytes => 256)), [1,0,1,0,0,'worker_exception',0,0,sha256_hex(''),0],
    'one byte over an explicitly small body limit remains refused');
my @active = Mediabot::AsyncWorker->active_workers($loop);
is_deeply([scalar(@active), $service->inflight_count('serialization-v3')], [0,0],
    'all real workers and HTTP capacity slots are released after success and failure');
{
    my (@jobs,@results);
    { package MB1799::Handle; sub cancel {1} }
    my $pool = Mediabot::Plugin::HTTPServiceV3->new(worker_factory => sub {
        my %args = @_;
        push @jobs, $args{on_done};
        return bless {}, 'MB1799::Handle';
    });
    my $request = sub {
        my ($plugin) = @_;
        return $pool->fetch($plugin,{url=>'https://public.example/item',cache_ttl_seconds=>60},
            sub {push @results, $_[0]});
    };
    my $success = {ok=>1,value=>{ok=>1,status=>200,body=>'cached'}};
    $request->('cached');
    shift(@jobs)->($success);
    $request->("plugin-$_") for 1..8;
    is(scalar @jobs,8,'eight independent plugin requests occupy the service');
    ok($request->('cached')->{cached} && $results[-1]->from_cache,
        'cache hit bypasses a full worker pool');
    is($request->('overflow')->{error},'busy','ninth plugin receives backpressure');
    is(scalar @jobs,8,'overload launches no additional worker');
    ok(!exists $pool->{inflight}{overflow},'refusal does not retain an empty plugin slot');
    $pool->cancel_plugin('plugin-1');
    ok($request->('overflow')->{accepted},'cancellation restores one admission');
    $jobs[0]->($success);
    is($request->('more')->{error},'busy','late completion cannot release a second slot');
    $jobs[1]->($success);
    ok($request->('more')->{accepted},'normal completion restores admission');
    $_->($success) for @jobs;
    is_deeply($pool->{inflight},{},'duplicate and retired completions leave no pending keys');
}
# Physical ownership can outlast callback delivery and vice versa.
{
    local %Mediabot::AsyncWorker::ACTIVE;
    local %Mediabot::AsyncWorker::CHILDREN;
    for my $i (1..10) {
        my $task={owner_pid=>$$};
        $Mediabot::AsyncWorker::ACTIVE{$i}=$task unless $i==1;
        $Mediabot::AsyncWorker::CHILDREN{$i}=$task unless $i==2;
    }
    $Mediabot::AsyncWorker::CHILDREN{foreign}={owner_pid=>$$+1};
    is(Mediabot::AsyncWorker::_available_slots(0),0,'unreaped and draining tasks count once each');
    is(Mediabot::AsyncWorker::_available_slots(1),2,'inherited registrations do not consume the reserve');
    delete $Mediabot::AsyncWorker::CHILDREN{1};
    is(Mediabot::AsyncWorker::_available_slots(0),1,'physical reap restores ordinary capacity');
}

# Hold actual HTTP children at a pipe barrier, then exercise the IRC stream
# on the same loop. No DNS, remote HTTP endpoint or public IRC is involved.
{
    require Mediabot::Metrics;
    my $metrics=Mediabot::Metrics->new(enabled=>1);
    Mediabot::AsyncWorker->set_metrics($metrics);
    my $scrape=sub {
        delete $metrics->{_render_cache_at}; # advance past the five-second snapshot
        return $metrics->render_prometheus;
    };
    my $idle=$scrape->();
    like($idle,qr/^mediabot_async_workers_active 0$/m,'initial worker occupancy is zero');
    like($idle,qr/^mediabot_async_worker_rejections_total\{workload="ordinary"\} 0$/m,
        'refusal rate starts with a zero sample');
    require Mediabot::IRC::Transport;
    require IO::Async::Stream;
    require IO::Select;
    require Socket;
    pipe(my $ready_r,my $ready_w) or die $!;
    pipe(my $release_r,my $release_w) or die $!;
    my $pool = Mediabot::Plugin::HTTPServiceV3->new(
        loop=>$loop, resolver=>sub { ['93.184.216.34'] },
        requester=>sub {
            syswrite($ready_w,'r') == 1 or die 'ready pipe';
            sysread($release_r,my $byte,1) == 1 or die 'release pipe';
            return {status=>200,headers=>{'content-type'=>'application/json'},content=>'{}'};
        },
    );
    my (@finished,@busy);
    my $launch = sub {
        my ($plugin,$out)=@_;
        return $pool->fetch($plugin,{url=>'https://public.example/item',
            timeout_seconds=>10,cache_ttl_seconds=>0},sub {push @$out,shift});
    };
    my $pump = sub {
        my ($until,$seconds)=@_;
        my $end=Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC())+$seconds;
        while (!$until->()) {
            return 0 if Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) >= $end;
            $loop->loop_once(.01);
        }
        return 1;
    };
    socketpair(my $client,my $server,Socket::AF_UNIX(),Socket::SOCK_STREAM(),Socket::PF_UNSPEC()) or die $!;
    my @wire;
    my $peer=IO::Async::Stream->new(handle=>$server,on_read=>sub {
        my ($stream,$buffer)=@_;
        push @wire,$1 while $$buffer =~ s/^(.*?)\r\n//;
        return 0;
    });
    my $irc=Mediabot::IRC::Transport->new(handle=>$client,nick=>'qualifier');
    $loop->add($peer); $loop->add($irc);
    $launch->("load-$_",\@finished) for 1..8;
    my $select=IO::Select->new($ready_r);
    my $ready='';
    ok($pump->(sub {
        if ($select->can_read(0)) {
            sysread($ready_r,my $chunk,8) or die 'missing worker';
            $ready.=$chunk;
        }
        return length($ready)==8;
    },4),'eight native HTTP workers reach the barrier');
    $launch->("excess-$_",\@busy) for 1..24;
    is_deeply([map {$_->error} @busy],[('busy') x 24],
        'burst rejected synchronously once per excess request');
    is(scalar Mediabot::AsyncWorker->active_workers($loop),8,'burst creates no extra children');
    # MB1800: fill the remaining ordinary capacity outside HTTPServiceV3.
    # RSS must still launch through its real adapter, even at peak demand.
    require Mediabot::RSS::Runtime;
    my (@normal,@refused,@polls);
    my $hold=sub {
        sysread($release_r,my $byte,1)==1 or die 'missing release';
        return {ok=>1};
    };
    for (1..2) {
        ok(Mediabot::AsyncWorker->start(loop=>$loop,child=>$hold,timeout=>10,
            on_done=>sub {push @normal,shift}),"ordinary worker $_ admitted");
    }
    my $other=IO::Async::Loop->really_new;
    my $denied=Mediabot::AsyncWorker->start(loop=>$other,label=>'rss poll 42',
        child=>sub {die 'must not run'},on_done=>sub {push @refused,shift});
    ok(!$denied && @refused==1 && $refused[0]{error} eq 'worker_busy'
        && $refused[0]{stage} eq 'admission',
        'another loop and an RSS-like label cannot bypass the ordinary cap');
    my $additional=Mediabot::Plugin::HTTPServiceV3->new(loop=>$loop,
        resolver=>sub {die 'unexpected resolution'});
    my @overload;
    for (1..4) {
        my $reply=$additional->fetch('spill',{url=>'https://public.example/test'},
            sub {push @overload,$_[0]->error});
        is($reply->{error},'busy','local admission failure reaches plugin caller');
    }
    is_deeply(\@overload,[('busy') x 4],'local refusals never open an upstream circuit');
    is($additional->inflight_count('spill'),0,'no plugin ticket leaked on refusal');
    # A refused radio submission has no remote side effects. Keep all API
    # credentials and endpoints synthetic, even if admission regresses.
    {
        require Mediabot::Radio::Public;
        { package MB1800::Context;
          sub bot {$_[0]{bot}} sub message {$_[0]} sub prefix {'Alice!a@example.invalid'}
          sub nick {'Alice'} sub channel {'#test'} sub args {$_[0]{args}}
          sub require_level {1} sub capture_generation {1}
        }
        no warnings qw(redefine once);
        local *Mediabot::Radio::Public::enabled=sub {1};
        local *Mediabot::Radio::Public::present=sub {1};
        local *Mediabot::Radio::Public::consultation_allowed=sub {1};
        local *Mediabot::Radio::Public::setting=sub {1};
        local *Mediabot::Radio::Public::endpoint=sub {'fixture'};
        local *Mediabot::Radio::Public::token=sub {'fixture'};
        local *Mediabot::Radio::Public::call_api=sub {die 'unexpected radio API call'};
        my @messages;
        local *Mediabot::Radio::Public::notice=sub {push @messages,$_[2]};
        my $bot={loop=>$loop,irc=>$irc,wit_runtime_state=>bless({},'MB1800::Context')};
        my $ctx=bless {bot=>$bot,args=>[]},'MB1800::Context';
        Mediabot::Radio::Public::inspect_queue($ctx,'queue');
        Mediabot::Radio::Public::next_song($ctx);
        $ctx->{args}=['123'];
        Mediabot::Radio::Public::delete_track($ctx);
        Mediabot::Radio::Public::submit($ctx,'play');
        is(scalar @messages,4,'each refused radio command receives one notice');
        like($messages[-1],qr/request not sent/,'local refusal is not an uncertain submission');
        ok(!$bot->{_radio_queue_pending} && !$bot->{_radio_next_pending}
            && !$bot->{_radio_delete_pending} && !keys %{$bot->{_radio_api_pending}},
            'radio admission releases every pending key');
    }
    my $rss=Mediabot::RSS::Runtime->new(loop=>$loop,bot=>{},worker_timeout=>10);
    {
        no warnings qw(redefine once);
        local *Mediabot::RSS::Runtime::_child_poll=$hold;
        local *Mediabot::RSS::Runtime::_worker_done=sub {push @polls,$_[2]};
        local *Mediabot::RSS::Runtime::_drain_ready_channels=sub {};
        my $feed=sub {+{id_rss_feed=>$_[0],channel=>'#probe',label=>'probe'}};
        ok($rss->_start_feed_worker($feed->(1)),'first reserved poll accepted');
        ok($rss->_start_feed_worker($feed->(2)),'second reserved poll accepted');
        ok(!$rss->_start_feed_worker($feed->(3)),'RSS cannot exceed the hard limit');
        is_deeply([$rss->inflight_count,scalar @polls],[2,0],
            'local saturation releases the ticket without reporting a feed failure');
        is(scalar Mediabot::AsyncWorker->active_workers($loop),12,'mixed workload fills twelve slots');
        my $full=$scrape->();
        like($full,qr/^mediabot_async_workers_active 12$/m,'all occupied slots visible');
        for my $kind (qw(ordinary rss_poll)) {
            like($full,qr/^mediabot_async_worker_slots_available\{workload="$kind"\} 0$/m,
                "$kind has no available slots at saturation");
        }
        like($full,qr/^mediabot_async_worker_rejections_total\{workload="ordinary"\} 9$/m,
            'only native ordinary refusals count, excluding earlier service-level limits');
        like($full,qr/^mediabot_async_worker_rejections_total\{workload="rss_poll"\} 1$/m,
            'one refused RSS worker');
        unlike($full,qr/^mediabot_async_worker_duration_seconds_count/m,
            'refusals and running jobs contribute no durations');
        $peer->write("PING :http-full\r\n");
        ok($pump->(sub {scalar @wire},2),'IRC answers within two seconds with HTTP saturated');
        is_deeply(\@wire,['PONG http-full'],'exact PONG while HTTP workers are blocked');
        is(scalar @finished,0,'no HTTP completion was needed to make IRC progress');
        syswrite($release_w,'x' x 32)==32 or die 'worker release';
        ok($pump->(sub { @finished==8 && !scalar Mediabot::AsyncWorker->active_workers($loop) },3),
            'all twelve native workers finish after release');
        is(scalar(grep {$_->{ok}} @polls),2,'both reserved polls complete successfully');
        is($rss->inflight_count,0,'all RSS tickets released');
    }
    is(scalar(grep {$_->{ok}} @normal),2,'ordinary workers complete successfully');
    my @retry;
    $launch->('spill',\@retry);
    ok($pump->(sub {scalar @retry},3) && $retry[0]->ok,'ordinary HTTP admission recovers after drain');
    is(scalar(grep {$_->ok} @finished),8,'all admitted requests succeed');
    is_deeply($pool->{inflight},{},'native HTTP service recovers all slots');
    my $drained=$scrape->();
    like($drained,qr/^mediabot_async_workers_active 0$/m,'worker occupancy recovers');
    for my $row (['ordinary',10,11],['rss_poll',12,2]) {
        my ($kind,$free,$count)=@$row;
        like($drained,qr/^mediabot_async_worker_slots_available\{workload="$kind"\} $free$/m,
            "$kind capacity recovers");
        like($drained,qr/^mediabot_async_worker_duration_seconds_count\{workload="$kind"\} $count$/m,
            "$kind durations counted once per completion");
        like($drained,qr/^mediabot_async_worker_duration_seconds_bucket\{workload="$kind",le="\+Inf"\} $count$/m,
            "$kind cumulative histogram covers every sample");
    }
    for my $pair (['plugin_http',9],['other',2],['rss_poll',2]) {
        my ($task,$n) = @$pair;
        like($drained,qr/^mediabot_async_task_duration_seconds_count\{task="$task"\} $n$/m,
            "$task records completed children only");
    }
    unlike($drained,qr/^mediabot_async_task.*(?:rss poll 42|public\.example|load-\d)/m,
        'task breakdown excludes dynamic worker labels');
    unlike($drained,qr/^mediabot_async_worker.*(?:rss poll 42|public\.example|load-\d)/m,
        'worker metrics expose no job names or request details');
    Mediabot::AsyncWorker->set_metrics(undef);
    $irc->close_now; $peer->close_now;
}
is_deeply(\@warnings, [], 'HTTP/worker roundtrips produce no parent warnings');
done_testing;
