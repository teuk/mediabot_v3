use strict;
use warnings;
use utf8;
use File::Temp qw(tempdir);
use IO::Async::Loop;
use Time::HiRes ();
use Scalar::Util ();
use Encode qw(encode);
use Mediabot::RSS qw(format_rss_announcement);
use Mediabot::RSS::Exclusions qw(exclusion_signature);
use Mediabot::RSS::Pacing;
use Mediabot::RSS::Poller;
use Mediabot::RSS::Runtime;
{
    package MB809::Repo;
    sub new {bless {items=>{}, seq=>0, enabled=>1, marked=>[], fail_mark=>0}, shift}
    sub insert_item {
        my ($self,$feed,$item,%opts)=@_;
        return 0 if $self->{items}{$feed}{$item->{item_key}};
        $self->{items}{$feed}{$item->{item_key}}={%$item, announced=>$opts{announced}, id_rss_item=>++$self->{seq}};
        return 1;
    }
    sub record_poll_success {1}
    sub record_not_modified {1}
    sub record_poll_error {1}
    sub pending_items {
        my ($s,$feed,$lim)=@_;
        my @items=sort {$a->{id_rss_item}<=>$b->{id_rss_item}} grep {!$_->{announced}} values %{$s->{items}{$feed}||{}};
        splice @items,$lim if @items>$lim;
        return \@items;
    }
    sub paced_pending_items {
        my ($s,$feed)=@_;
        my @items=reverse @{$s->pending_items($feed,100)};
        $_->{announced}=1 for @items[1..$#items];
        return @items ? [$items[0]] : [];
    }
    sub paced_delivery_keys {
        my ($s,$channel,$ids)=@_;
        my %keys;
        for my $id (@$ids) {
            my $rows=$s->pending_items($id,100);
            $keys{$id}=$rows->[0]{item_key} if $s->{enabled} && @$rows==1;
        }
        return \%keys;
    }
    sub is_feed_enabled {$_[0]{enabled}}
    sub exclusion_rules {$_[0]{rules} // []}
    sub mark_announced {
        my ($s,$feed,$keys)=@_;
        return 0 if $s->{fail_mark};
        for my $key (@$keys) {$s->{items}{$feed}{$key}{announced}=1;push @{$s->{marked}},$key}
        return 1;
    }
}
{
    package MB809::IRC;
    sub is_connected {$_[0]{connected}}
}
sub item809 {my ($n)=@_;return {item_key=>sprintf('%064x',$n),title=>"Article $n",url=>"https://example.org/$n"}}
return sub {
    my ($a)=@_;
    require MB907RSSTimerFixture;
    no warnings qw(once redefine);
    local *Mediabot::RSS::Runtime::_launch_delivery = \&MB907RSSTimerFixture::inline_delivery;
    local *Mediabot::RSS::Runtime::_launch_ack = \&MB907RSSTimerFixture::inline_ack;
    use warnings qw(once redefine);
    my $now=1000000;
    my $dir=tempdir(CLEANUP=>1);
    my $p=Mediabot::RSS::Pacing->new(path=>"$dir/pacing.json",now=>sub{$now});
    $p->configure('#35+ans',gap=>180,daily=>3);
    my $repo=MB809::Repo->new;
    my $response={ok=>1,status=>200,feed=>{items=>[item809(1),item809(2),item809(3)]}};
    my $poller=Mediabot::RSS::Poller->new(repo=>$repo,pacing=>$p,fetcher=>sub{$response});
    my $feed={id_rss_feed=>1,channel=>'#35+ans',url=>'https://example.org/rss',announce_limit=>10};
    my $older = { %{item809(20)}, published => 'Sun, 22 Nov 2026 08:30:00 GMT' };
    my $newer = { %{item809(21)}, published => '2026-11-22T11:00:00+01:00' };
    my $tied = { %{item809(22)}, published => '2026-11-22T10:00:00Z' };
    my $undated = { %{item809(23)}, published => '2026-11-22T23:00:00' };
    my $known = { %{item809(24)}, published => '2026-11-22T12:00:00Z' };
    my $malformed = { %{item809(25)}, published => 'not a date GMT' };
    my $feed_id = 100;
    for my $case (
        ['#35+ans', [$older, $newer], 21, 'paced, older entry first'],
        ['#35+ans', [$older, $known, $newer], 21, 'paced, most recent entry already known'],
        ['#35+ans', [$tied, $newer], 22, 'paced, equal date in another timezone'],
        ['#35+ans', [$undated, $newer], 21, 'paced, unzoned entry first'],
        ['#35+ans', [$undated, $malformed], 23, 'paced, no usable dates'],
        ['#plain', [$older, $newer], 20, 'unpaced, feed order'],
    ) {
        my ($channel, $items, $expected, $label) = @$case;
        my $dated_feed = {%$feed, id_rss_feed => ++$feed_id, channel => $channel,
            last_success_at => 'existing', announce_limit => 1};
        $repo->insert_item($feed_id, $known, announced => 1);
        my $dated_poller = Mediabot::RSS::Poller->new(repo => $repo, pacing => $p,
            fetcher => sub { {ok => 1, feed => {items => $items}} });
        my $result = $dated_poller->poll_feed($dated_feed);
        $a->is(join(', ', map { $_->{title} } @{$result->{pending} // []}),
            "Article $expected", "$label keeps exactly the expected candidate");
    }
    my $res=$poller->poll_feed($feed);
    $a->ok($res->{ok} && $res->{baseline},'mb809: paced first poll is silent baseline');
    $a->is(scalar @{$res->{pending}},0,'mb809: historical articles do not appear at activation');
    $feed->{last_success_at}='existing';
    $response={ok=>1,status=>200,feed=>{items=>[item809(4),item809(5),item809(1)]}};
    $res=$poller->poll_feed($feed);
    $a->is($res->{pending}[0]{title},'Article 4','mb809: choose newest new feed entry');
    $a->is(scalar @{$repo->pending_items(1,100)},1,'mb809: max=10 cannot create a paced backlog');
    my $bot={irc=>bless({connected=>1},'MB809::IRC')};
    my $runtime=Mediabot::RSS::Runtime->new(bot=>$bot,loop=>IO::Async::Loop->new,pacing=>$p);
    my (@sent,@options);
    no warnings 'redefine';
    local *Mediabot::RSS::Runtime::_parent_repo=sub{$repo};
    local *Mediabot::Helpers::botPrivmsg=sub{push @sent,$_[2];push @options,$_[3];return 1};
    my $enqueue=sub {
        my ($r,$id,@items)=@_;
        return $r->_enqueue_announcements(feed_id=>$id,channel=>'#35+ans',items=>[map {{item_key=>$_->{item_key},line=>format_rss_announcement(label=>'LeMonde',title=>$_->{title},url=>$_->{url},max_bytes=>400)}} @items]);
    };
    $enqueue->($runtime,1,@{$res->{pending}});
    $a->is(scalar @sent,1,'mb809: fresh candidate is sent once');
    $a->ok($options[0]{no_defer},'mb809: paced output cannot enter delayed AntiFlood queue');
    $repo->insert_item(2,item809(10),announced=>0);
    $repo->insert_item(2,item809(11),announced=>0);
    $repo->paced_pending_items(2);
    $enqueue->($runtime,2,item809(11),item809(10));
    $a->is(scalar @sent,1,'mb809: another feed cannot bypass channel cooldown');
    $a->is($runtime->queued_count,1,'mb809: only one replaceable candidate is retained per feed');
    $a->ok(!$runtime->{outq}{'#35+ans'}{timer},'mb809: no catch-up timer remains armed');
    $a->is(scalar @{$repo->pending_items(2,100)},1,'mb809: only newest candidate retained durably');
    $response={ok=>1,status=>200,feed=>{items=>[item809(6),item809(7),item809(4)]}};
    $res=$poller->poll_feed($feed);
    $a->is($res->{pending}[0]{title},'Article 6','mb809: next poll replaces old news with newest candidate');
    $response={ok=>1,not_modified=>1};
    $res=$poller->poll_feed($feed);
    $a->is(scalar @{$res->{pending}},1,'mb809: HTTP 304 retains only one candidate');
    my $restart=Mediabot::RSS::Runtime->new(bot=>$bot,loop=>IO::Async::Loop->new,pacing=>$p);
    $enqueue->($restart,1,@{$res->{pending}});
    $a->is(scalar @sent,1,'mb809: restart cannot release pending news before cooldown');
    $now+=10800;
    $enqueue->($restart,1,@{$res->{pending}});
    $a->is(scalar @sent,2,'mb809: later poll may send one fresh news at allowed time');
    $repo->insert_item(1,item809(8),announced=>0);
    $now+=10800;
    {
        local *MB809::Repo::is_feed_enabled=sub { die "feed status unavailable\n" };
        $enqueue->($restart,1,item809(8));
        $a->is($restart->queued_count,1,'failed final feed check retains the paced candidate');
        $a->is(scalar @sent,2,'failed final feed check prevents output');
        $a->is($p->status('#35+ans')->{used},2,'failed final feed check consumes no quota');
    }
    $repo->{enabled}=0;
    $restart->_drain_ready_channels;
    $a->is($restart->queued_count,0,'scheduler rechecks and drops a confirmed disabled feed');
    $enqueue->($restart,1,item809(8));
    $a->is(scalar @sent,2,'mb809: disabled feed revalidated before output');
    $a->is($p->status('#35+ans')->{used},2,'mb809: disabled feed consumes no quota');
    $repo->{enabled}=1;$bot->{irc}{connected}=0;
    $enqueue->($restart,1,item809(8));
    $a->is($p->status('#35+ans')->{used},2,'mb809: disconnected IRC consumes no slot');
    $bot->{irc}{connected}=1;
    {
        local *Mediabot::Helpers::botPrivmsg=sub{return 0};
        $enqueue->($restart,1,item809(8));
    }
    $a->is($p->status('#35+ans')->{used},3,'mb809: rejected send conservatively consumes reserved attempt');
    $enqueue->($restart,1,item809(8));
    $a->is(scalar @sent,2,'mb809: rejected attempt cannot turn into an immediate retry burst');
    $a->is(scalar @{$repo->pending_items(1,100)},1,'mb809: failed send remains a candidate');
    $now+=86400;$repo->{fail_mark}=1;
    $enqueue->($restart,1,item809(8));
    $enqueue->($runtime,1,item809(8));
    $a->is(scalar @sent,3,'mb809: acknowledgement failure cannot duplicate news inside cooldown');
    $a->is($restart->diagnostic_status('#35+ANS')->{unconfirmed_acks},1,
        'MB1736: accepted output with failed SQL confirmation is visible in its channel');
    $a->is($restart->diagnostic_status('#other')->{unconfirmed_acks},0,
        'MB1736: another channel cannot see the outstanding confirmation');
    $now+=86400;
    $repo->{fail_mark}=0;
    $enqueue->($restart,1,item809(8));
    $a->is(scalar @sent,3,'MB1732: after cooldown retry SQL without a second IRC send');
    $a->is(scalar @{$repo->pending_items(1,100)},0,'MB1732: paced retry clears pending SQL work');
    $a->is($p->status('#35+ans')->{used},0,'MB1732: retry consumes no new quota');
    $a->is($restart->diagnostic_status('#35+ans')->{unconfirmed_acks},0,
        'MB1736: successful SQL retry clears the observed count');
    my $line=format_rss_announcement(label=>'LeMonde',title=>('Été 🦆 ' x 100),url=>'https://example.org/article',max_bytes=>400);
    $a->ok(length(encode('UTF-8',$line))<=400,'mb809: accented and emoji title stays inside one IRC line');
    $a->like($line,qr/https:\/\/example.org\/article\001\z/,'mb809: bounded line preserves URL and closing CTCP');
    $a->ok(!defined format_rss_announcement(label=>'LeMonde',title=>'Title',url=>'https://example.org/'.('a'x450),max_bytes=>400),'mb809: oversized unshortened URL is skipped instead of flooding');
    open my $fh,'>',$p->{path} or die $!;print {$fh} 'broken';close $fh;
    $enqueue->($runtime,1,item809(8));
    $a->is(scalar @sent,3,'mb809: corrupted pacing state blocks actual IRC output');
    # MB1890: a signed candidate waits without opening the parent repository.
    for my $case (qw(gap daily rule disabled newer mode)) {
        my $clock=1000000;
        my $pacer=Mediabot::RSS::Pacing->new(path=>"$dir/wait-$case.json",now=>sub {$clock});
        my $daily=$case eq 'daily';
        $pacer->configure('#wait',gap=>$daily?0:5,daily=>$daily?1:0);
        $pacer->reserve('#wait',feed_id=>1);
        my $rt=Mediabot::RSS::Runtime->new(bot=>$bot,loop=>IO::Async::Loop->new,pacing=>$pacer);
        my $store=MB809::Repo->new;
        my $opens=0;
        local *Mediabot::RSS::Runtime::_parent_repo=sub { ++$opens; $store };
        my $before=@sent;
        my $item=item809(70);
        $store->insert_item(2,$item,announced=>0);
        $rt->_enqueue_announcements(channel=>'#wait',feed_id=>2,id_channel=>8,exclusion_signature=>'',
            items=>[{item_key=>$item->{item_key},line=>'waiting'}]);
        $clock+=($daily?86400:300)-1;
        $rt->_drain_ready_channels;
        $a->is($opens,0,"MB1890 $case no SQL connection on admission or before deadline");
        $a->ok($rt->queued_count==1 && @sent==$before && !@{$store->{marked}},
            "MB1890 $case waiting preserves candidate without delivery");
        $store->{rules}=[{pattern=>'waiting'}] if $case eq 'rule';
        $store->{enabled}=0 if $case eq 'disabled';
        if ($case eq 'newer') {
            $store->insert_item(2,item809(71),announced=>0);
            $store->paced_pending_items(2);
        }
        if ($case eq 'mode') {
            $pacer->configure('#wait',gap=>0);
        } else {
            ++$clock;
        }
        $rt->_drain_ready_channels;
        my $accept=$case eq 'gap' || $daily;
        $a->ok(($case eq 'mode' ? !$opens : $opens) && !$rt->queued_count,
            "MB1890 $case recheck when eligible or discard a retired mode");
        $a->is(scalar @sent,$before+($accept?1:0),"MB1890 $case fresh result only");
        $a->is(scalar @{$store->{marked}},$accept?1:0,"MB1890 $case receipt follows acceptance");
        $a->is($pacer->status('#wait')->{used},$case eq 'gap'?2:1,"MB1890 $case quota preserved");
    }
    {
        my $pacer = Mediabot::RSS::Pacing->new(path => "$dir/exclusion-pacing.json", now => sub { $now });
        $pacer->configure('#quiet', gap => 180, daily => 3);
        my $runtime = Mediabot::RSS::Runtime->new(bot => $bot, loop => IO::Async::Loop->new, pacing => $pacer);
        my $item = item809(60);
        $repo->{fail_mark} = 0;
        $repo->insert_item(9, $item, announced => 0);
        my $sent_before = @sent;
        {
            local $runtime->{dispatching} = 1;
            $runtime->_worker_done({id_rss_feed => 9, id_channel => 8, channel => '#quiet'},
                {ok => 1, value => {ok => 1, exclusion_signature => '',
                    announcements => [{item_key => $item->{item_key}, line => 'Article 60'}]}});
        }
        $a->is($runtime->queued_count, 1, 'worker result is prepared before the exclusion is added');
        $repo->{rules} = [{id_rss_exclusion => 7, pattern => 'Article 60'}];
        $runtime->_drain_ready_channels;
        $a->is(scalar @sent, $sent_before, 'a rule edit prevents publication of a prepared result');
        $a->is($pacer->status('#quiet')->{used}, 0, 'the stale preparation takes no pacing quota');
        $a->is($runtime->queued_count, 0, 'the obsolete copy is dropped from the delivery queue');
        $a->is(scalar @{$repo->pending_items(9, 10)}, 1, 'the SQL item is left for re-evaluation');
        my $newer = item809(61);
        $repo->insert_item(9, $newer, announced => 0);
        # Model the worker's suppression step before handing its result to the IRC loop.
        my $prepared = $repo->paced_pending_items(9);
        $a->is($prepared->[0]{item_key}, $newer->{item_key}, 'worker prepares the newest eligible article');
        $a->is(scalar @{$repo->pending_items(9, 10)}, 1, 'worker suppresses the obsolete article before delivery');
        $runtime->_worker_done({id_rss_feed => 9, id_channel => 8, channel => '#quiet'},
            {ok => 1, value => {ok => 1, exclusion_signature => exclusion_signature($repo->{rules}),
                announcements => [{item_key => $prepared->[0]{item_key}, line => 'Article 61'}]}});
        $a->is(scalar @sent, $sent_before + 1, 'a fresh eligible article is delivered');
    }
    {
        my $policy = Mediabot::RSS::Pacing->new(path => "$dir/limits.json", now => sub { $now });
        my $r = Mediabot::RSS::Runtime->new(bot => $bot, loop => IO::Async::Loop->new, pacing => $policy);
        my $db = MB809::Repo->new;
        local *Mediabot::RSS::Runtime::_parent_repo = sub { $db };
        # Hold the timer between ticks while several worker batches arrive.
        local *Mediabot::RSS::Runtime::_arm_next = sub { $_[0]{outq}{$_[1]}{timer} = 1 };
        my @batch = map { +{item_key => sprintf('%064x', $_), line => "News $_"} } 1..1002;
        my $before = scalar @sent;
        my $enqueue = sub {
            my ($channel, $id, @items) = @_;
            $r->_enqueue_announcements(channel => $channel, feed_id => $id, items => \@items);
        };
        $a->is($enqueue->('#plain', 80, @batch), 1000, 'ordinary RSS admission is bounded');
        $a->is($r->queued_count, 999, 'first delivery frees a slot');
        $a->is($enqueue->('#other', 81, @batch[1000,1001]), 1, 'ordinary channels share the remaining slot');
        $a->is($enqueue->('#plain', 80, $batch[1000]), 1, 'next batch can fill the free slot');
        $a->is($r->queued_count, 1000, 'timer holds a full ordinary queue');
        $a->is($enqueue->('#full', 82, $batch[1001]), 0, 'overflow stays pending');
        $a->ok(!exists $r->{outq}{'#full'}, 'overflow creates no empty channel queue');
        $policy->configure('#paced', gap => 180, daily => 3);
        {
            local $r->{dispatching} = 1;
            $a->is($enqueue->('#paced', 83, $batch[1001]), 1, 'paced feeds have independent capacity');
            $r->_worker_done({id_rss_feed => 83, channel => '#paced'}, {ok => 1, value => {ok => 1}});
        }
        delete $r->{outq}{'#plain'}{timer};
        $policy->configure('#plain', gap => 180, daily => 3);
        $r->_drain_channel('#plain');
        $a->is($r->queued_count, 0, 'mode change releases the legacy backlog');
        $a->is(scalar @sent, $before + 2, 'mode change emits no stale output');
        $a->is(scalar @{$db->{marked}}, 2, 'only delivered articles were acknowledged');
        $enqueue->('#empty', 82, {});
        $a->ok(!exists $r->{outq}{'#empty'}, 'rejected batch leaves no idle queue');
    }
    # MB1763: repeat saturation and recovery on the same runtime and loop.
    # SQL and IRC are fixtures. The queue, timer and on-disk policy are native.
    {
        my $clock = 2_000_000;
        my $loop = IO::Async::Loop->really_new;
        my $policy = Mediabot::RSS::Pacing->new(path=>"$dir/cycles.json", now=>sub { $clock });
        my $r = Mediabot::RSS::Runtime->new(bot=>$bot, loop=>$loop, pacing=>$policy, output_delay=>0.1);
        my $initial = scalar $loop->notifiers;
        my $db = MB809::Repo->new;
        local *Mediabot::RSS::Runtime::_parent_repo = sub { $db };
        my @lines;
        local *Mediabot::Helpers::botPrivmsg = sub { push @lines, $_[2]; 1 };
        my $enqueue = sub {
            my ($channel,$id,@items)=@_;
            return $r->_enqueue_announcements(channel=>$channel,feed_id=>$id,items=>\@items);
        };
        # MB1769: use object lifetime for the leak check. Linux resident
        # memory is diagnostic only, since Perl can retain freed arenas.
        my $resident = sub {
            open my $fh, '<', '/proc/self/status' or return undef;
            while (<$fh>) { return 0+$1 if /^VmRSS:\s+(\d+)\s+kB/ }
            return undef;
        };
        my $before = $resident->();
        my (@loaded, @recovered, @drain_ms);
        my $cycles = 12;
        for my $cycle (1..$cycles) {
            my $label = "MB1763 cycle $cycle";
            $clock += 600;
            $policy->configure('#slow',gap=>5,daily=>0);
            $policy->configure('#plain',gap=>0,daily=>0);
            $db = MB809::Repo->new;
            @lines=();
            my @items = map {+{item_key=>sprintf('%064x',$cycle*10000+$_),line=>"c$cycle-$_"}} 1..2003;
            $policy->configure('#retry',gap=>5,daily=>0);
            $db->insert_item(1001,$items[1000],announced=>0);
            $db->insert_item(2001,$items[2002],announced=>0);
            my $fill_paced = sub {
                local $r->{dispatching}=1;
                my $count=0;
                for my $id (1..1000) {
                    $db->insert_item($id,$items[$id-1],announced=>0);
                    $count += $enqueue->('#slow',$id,$items[$id-1]);
                }
                $a->is($count,1000,"$label paced capacity");
                $a->is($enqueue->('#retry',1001,$items[1000]),0,"$label paced overflow");
            };
            my $fill_plain = sub {
                $a->is($enqueue->('#plain',2000,@items[1001..2000]),1000,"$label ordinary capacity");
                $a->is($enqueue->('#plain',2000,$items[2001]),1,"$label refill after first send");
                $a->is($enqueue->('#plain',2001,$items[2002]),0,"$label ordinary overflow");
            };
            if ($cycle % 2) { $fill_paced->(); $fill_plain->() }
            else { $fill_plain->(); $fill_paced->() }
            $a->is($r->queued_count,2000,"$label independent budgets");
            $a->ok($r->{outq}{'#plain'}{timer},"$label ordinary timer armed");
            my @watch = ($r->{outq}{'#plain'}, $r->{outq}{'#slow'},
                $r->{outq}{'#plain'}{timer}, $r->{outq}{'#plain'}{items}[-1],
                $r->{outq}{'#slow'}{items}[-1]);
            $a->is(scalar(grep { defined } @watch),5,"$label tracked queues, timer and tails");
            Scalar::Util::weaken($_) for @watch;
            push @loaded, $resident->();
            $db->{fail_mark}=1;
            my $start = Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC());
            $r->_drain_channel('#slow');
            push @drain_ms, 1000*(Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC())-$start);
            $a->is($r->diagnostic_status('#slow')->{unconfirmed_acks},1,"$label failed receipt retained");
            $a->is(join(',',@lines),"c$cycle-1002,c$cycle-$cycle","$label rotation and independent delivery");

            # Change both policies before the pending ordinary timer expires.
            $policy->configure('#slow',gap=>0,daily=>0);
            $r->_drain_channel('#slow');
            $policy->configure('#plain',gap=>5,daily=>0);
            my $deadline=Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC())+3;
            while (exists $r->{outq}{'#plain'} &&
                   Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC())<$deadline) {
                $loop->loop_once(0.05);
            }
            $a->is($r->queued_count,0,"$label obsolete queues retired");
            $a->is(scalar keys %{$r->{outq}},0,"$label no channel queue retained");
            $a->is(scalar $loop->notifiers,$initial,"$label timer detached");

            # Re-poll the unconfirmed article after cooldown. Retry only its SQL receipt.
            $clock += 600;
            $db->{fail_mark}=0;
            $policy->configure('#slow',gap=>5,daily=>0);
            $enqueue->('#slow',$cycle,$items[$cycle-1]);
            $a->is(scalar @lines,2,"$label no stale or duplicate output");
            $a->is(join(',',@{$db->{marked}}),join(',',map {$_->{item_key}} @items[1001,$cycle-1]),
                "$label exactly the delivered items acknowledged");
            $a->is($r->diagnostic_status('#slow')->{unconfirmed_acks},0,"$label receipt recovered");
            $a->ok(!@{$r->{ack_order}} && !$r->queued_count && !keys %{$r->{outq}},
                "$label clean runtime for next cycle");
            $a->is(scalar(grep { defined } @watch),0,"$label no retired objects retained");

            # Re-poll the exact overflow rows. Use a separate paced channel
            # so its rotation cursor cannot change the next cycle's winner.
            $policy->configure('#plain',gap=>0,daily=>0);
            for my $pair (['#retry',1001], ['#plain',2001]) {
                my ($channel,$feed) = @$pair;
                my $pending = $db->pending_items($feed,1);
                $a->is($enqueue->($channel,$feed,@$pending),1,"$label overflow readmitted $channel");
                $a->is(scalar @{$db->pending_items($feed,1)},0,"$label overflow acknowledged $channel");
            }
            $a->is(join(',',@lines[2..$#lines]),"c$cycle-1001,c$cycle-2003","$label both feeds delivered");
            $a->ok(!$r->queued_count && !keys %{$r->{outq}} && !keys %{$r->{unconfirmed}}
                && !@{$r->{ack_order}} && scalar($loop->notifiers)==$initial,
                "$label initial state restored after overflow replay");
            @items=(); @lines=(); $db=MB809::Repo->new;
            push @recovered, $resident->();
        }
        if (defined($before) && !grep { !defined } (@loaded,@recovered)) {
            my $max = 0;
            for (@drain_ms) { $max = $_ if $_ > $max }
            printf "MB1769 cycles=%d queue=2000 VmRSS_KiB before=%d loaded=%s recovered=%s paced_drain_ms_max=%.3f\n",
                $cycles,$before,join(',',@loaded),join(',',@recovered),$max;
        }
    }
    # MB1764: swap transports with an armed timer, paced work, a live
    # worker and a missing acknowledgement on the same RSS runtime.
    {
        require Mediabot::Mediabot;
        my $loop=IO::Async::Loop->really_new;
        my $initial=scalar $loop->notifiers;
        my $old=bless {connected=>1},'MB809::IRC';
        my $fresh=bless {connected=>1},'MB809::IRC';
        my $owner={irc=>$old,_start_time=>1};
        my $policy=Mediabot::RSS::Pacing->new(path=>"$dir/swap.json",now=>sub {$now});
        $policy->configure('#held',gap=>5);
        my $r=Mediabot::RSS::Runtime->new(bot=>$owner,loop=>$loop,pacing=>$policy,
            worker_class=>'MB1764::Worker',output_delay=>0.1);
        local $owner->{rss_runtime}=$r;
        my $db=MB809::Repo->new;
        my (@wire,$done);
        local *Mediabot::RSS::Runtime::_parent_repo=sub {$db};
        local *Mediabot::Helpers::botPrivmsg=sub {push @wire,$_[2];1};
        no warnings 'once';
        local *MB1764::Worker::start=sub {my ($class,%arg)=@_;$done=$arg{on_done};bless {},$class};
        my $add=sub {
            my ($channel,$feed,@ids)=@_;
            my @items=map {+{item_key=>sprintf('%064x',$_),line=>"article $_"}} @ids;
            $r->_enqueue_announcements(channel=>$channel,feed_id=>$feed,items=>\@items);
        };
        $db->{fail_mark}=1;
        $add->('#plain',7,1,2);
        $db->{fail_mark}=0;
        { local $r->{dispatching}=1; $add->('#held',8,3) }
        my $feed={id_rss_feed=>9,channel=>'#worker',label=>'test'};
        $r->_start_feed_worker($feed);
        Mediabot::setIrc($owner,$old);
        $a->is($r->queued_count,2,'MB1764: same transport preserves scheduled work');
        $a->ok($r->{outq}{'#plain'}{timer},'MB1764: timer armed before replacement');
        Mediabot::setIrc($owner,$fresh);
        $a->is($r->queued_count,0,'MB1764: swap retires both delivery modes');
        $a->is(scalar $loop->notifiers,$initial,'MB1764: retired timer detached');
        $a->is($r->inflight_count,1,'MB1764: running poll still owns its slot');
        $done->({ok=>1,value=>{ok=>1,announcements=>[{item_key=>'a'x64,line=>'stale'}]}});
        $a->is($r->inflight_count,0,'MB1764: late completion releases poll slot');
        $a->is(join(',',@wire),'article 1','MB1764: old worker cannot send after reconnect');
        $a->is(scalar @{$db->{marked}},0,'MB1764: stale output never acknowledged');
        $a->is($r->diagnostic_status('#plain')->{unconfirmed_acks},1,'MB1764: retain pending receipt');
        $add->('#plain',7,1);
        $a->is($r->diagnostic_status('#plain')->{unconfirmed_acks},0,'MB1764: retry receipt only');
        {
            local $owner->{irc_reconnect_in_progress}=1;
            my $lookups=0;
            local *Mediabot::RSS::Runtime::_parent_repo=sub { ++$lookups; $db };
            $r->tick;
            $a->is($lookups,0,'MB1764: no new poll during login');
        }
        $r->_start_feed_worker($feed);
        $done->({ok=>1,value=>{ok=>1,announcements=>[{item_key=>'b'x64,line=>'fresh'}]}});
        $a->is(join(',',@wire),'article 1,fresh','MB1764: new poll delivers exactly once');
        $a->is(join(',',@{$db->{marked}}),sprintf('%064x',1).','.('b'x64),'MB1764: exact receipts');
        {
            local *MB809::Repo::is_feed_enabled=sub {
                Mediabot::setIrc($owner,bless {connected=>1},'MB809::IRC');
                return 1;
            };
            $add->('#plain',7,4);
        }
        $a->is(scalar @wire,2,'MB1764: replacement during final lookup blocks stale send');
        $a->is(scalar @{$db->{marked}},2,'MB1764: no receipt for interrupted lookup');
        $add->('#plain',7,5);
        $a->is($wire[-1],'article 5','MB1764: same channel can resume after another swap');
    }
};
