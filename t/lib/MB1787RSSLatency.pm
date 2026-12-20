package MB1787RSSLatency;

use strict;
use warnings;
use File::Copy qw(copy);
use File::Temp qw(tempdir);
use IO::Async::Loop;
use IO::Async::Stream;
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::IRC::Transport;
use Mediabot::RSS::Runtime;
use Mediabot::RSS::Pacing;
use Mediabot::RSS::Repository;

# A socketpair bypasses the TCP login handshake. Tell the RSS runtime
# whether the local stream has a peer, leaving actual PING/PONG I/O intact.
{
    package MB1787RSSLatency::Transport;
    use mro 'c3';
    our @ISA = ('Mediabot::IRC::Transport');
    sub is_connected { defined getpeername($_[0]->read_handle) }
}

sub now { clock_gettime(CLOCK_MONOTONIC) }

sub resources {
    open my $fh, '<', '/proc/self/status' or die $!;
    my ($kb) = map { /^VmRSS:\s+(\d+)/ } <$fh>;
    die "missing VmRSS" unless $kb;
    opendir my $fd, '/proc/self/fd' or die $!;
    return ($kb, scalar grep { /^\d+$/ } readdir $fd);
}

sub summary {
    my @ms = sort {$a <=> $b} @_;
    die "incomplete sample series" unless @ms == 100;
    return join ',', map { sprintf '%.3f', $_ } @ms[49,94,98,99];
}

{
    package MB1787RSSLatency::DB;
    sub connect_isolated_handle {
        my ($self) = @_;
        die "parent receipt" if $$ == $self->{parent};
        return DBI->connect("DBI:MariaDB:database=mediabot_rc311_upgrade;mariadb_socket=$self->{socket}",
            'root','',{RaiseError=>1,PrintError=>0,AutoCommit=>1});
    }
}

sub run {
    my ($dbh,$socket) = @_;
    die "disposable database required" unless $ENV{GITHUB_ACTIONS} && $ENV{CI}
        && $dbh->selectrow_array('SELECT DATABASE()') eq 'mediabot_rc311_upgrade';
    my $channel = '#mb1787';
    $dbh->do('INSERT INTO CHANNEL (id_channel,name) VALUES (17870,?)',undef,$channel);
    $dbh->do(q{
        INSERT INTO RSS_FEED (id_rss_feed,id_channel,label,url,url_hash,enabled)
        SELECT 20000+seq,17870,CONCAT('feed-',seq),CONCAT('https://example.invalid/',seq),
               SHA2(CONCAT('https://example.invalid/',seq),256),1 FROM seq_1_to_1000
    });
    $dbh->do(q{
        INSERT INTO RSS_ITEM (id_rss_feed,item_key,title,url)
        SELECT id_rss_feed,SHA2(label,256),label,url FROM RSS_FEED WHERE id_channel=17870
    });
    my $rows = $dbh->selectall_arrayref(q{
        SELECT id_rss_feed,item_key FROM RSS_ITEM WHERE id_rss_feed BETWEEN 20001 AND 21000
        ORDER BY id_rss_feed
    });
    die "missing feed fixtures" unless @$rows == 1000;

    my $loop = IO::Async::Loop->new;
    socketpair(my $client,my $server,AF_UNIX,SOCK_STREAM,PF_UNSPEC) or die $!;
    my @wire;
    my $peer = IO::Async::Stream->new(handle=>$server,on_read=>sub {
        my ($stream,$buffer) = @_;
        while ($$buffer =~ s/^(.*?)\r\n//) { push @wire, $1 }
        return 0;
    });
    my $irc = MB1787RSSLatency::Transport->new(handle=>$client,nick=>'qualifier');
    $loop->add($peer);
    $loop->add($irc);
    die "missing local IRC peer" unless $irc->is_connected;
    my $dir = tempdir(CLEANUP=>1);
    my $path = "$dir/pacing.json";
    my $pacing = Mediabot::RSS::Pacing->new(path=>$path);
    $pacing->configure($channel,gap=>180,daily=>6);
    copy($path,"$dir/initial") or die $!;
    my $db = bless {dbh=>$dbh, parent=>$$, socket=>$socket}, 'MB1787RSSLatency::DB';
    my $rt = Mediabot::RSS::Runtime->new(bot=>{irc=>$irc,db=>$db},loop=>$loop,pacing=>$pacing);
    my ($batches,@sent);
    my $lookup = Mediabot::RSS::Repository->can('paced_delivery_keys');
    no warnings qw(redefine once);
    # Count actual repository calls in the child and return the count
    # alongside its decision in this fixture only.
    my $plan = $rt->can('_delivery_plan');
    my $launch = $rt->can('_launch_delivery');
    local *Mediabot::RSS::Runtime::_delivery_plan = sub {
        my $value = $plan->(@_);
        $value->{batches} = $batches;
        return $value;
    };
    local *Mediabot::RSS::Runtime::_launch_delivery = sub {
        my $done = pop;
        return $launch->(@_,sub {
            $batches = $_[0]{value}{batches} if $_[0]{ok};
            $done->(@_);
        });
    };
    local *Mediabot::RSS::Repository::paced_delivery_keys = sub { ++$batches; goto &$lookup };
    local *Mediabot::Helpers::botPrivmsg = sub { push @sent,$_[2]; return 1 };

    # Prepare each workload once through admission. Only the selected feed
    # still has the queued key. All others have a newer pending SQL article.
    my @plans = ([idle=>0,0],[first=>20001,1],[last=>21000,10],[none=>0,10],[recovery=>0,0]);
    # IO::Async installs a persistent SIGCHLD watcher on the first fork.
    # Establish that fixed loop cost before sampling every phase.
    my $warm;
    my $deadline = now()+5;
    Mediabot::AsyncWorker->start(loop=>$loop, label=>'fixture', timeout=>3,
        child=>sub { return {ready=>1} }, on_done=>sub { $warm=shift })
        or die "worker warmup refused";
    $loop->loop_once(0.01) while !$warm && now()<$deadline;
    die "worker warmup failed" unless $warm && $warm->{ok} && $warm->{value}{ready};
    my $notifiers = scalar($loop->notifiers);
    my $baseline_fd;
    for my $plan (@plans) {
        my ($phase,$winner,$reads) = @$plan;
        my (@pong,@drain,@memory);
        my ($items,$index);
        if ($reads) {
            local $rt->{dispatching} = 1;
            for my $row (@$rows) {
                my ($id,$key) = @$row;
                $rt->_enqueue_announcements(channel=>$channel,feed_id=>$id,
                    items=>[{item_key=>($id == $winner ? $key : '0' x 64),line=>"Feed $id"}]);
            }
            die "queue admission" unless $rt->queued_count == 1000;
            $items = $rt->{outq}{$channel}{items};
            $index = $rt->{queued};
            $rt->retire_irc_output;
        }
        for my $iteration (1..100) {
            if ($reads) {
                # Reset only the private quota file and volatile queue between trials.
                copy("$dir/initial",$path) or die $!;
                $rt->{outq}{$channel} = {channel=>$channel,paced=>1,items=>[@$items]};
                $rt->{queued} = {%$index};
            }
            $batches = 0;
            @sent = ();
            my $token = "$phase-$iteration";
            my $start = now();
            $peer->write("PING :$token\r\n");
            my $begin_drain = now();
            $rt->_drain_channel($channel) if $reads;
            push @drain, 1000*(now()-$begin_drain);
            while (!@wire) {
                die "PONG timeout $token" if now()-$start > 5;
                $loop->loop_once(0.01);
            }
            push @pong, 1000*(now()-$start);
            die "unexpected PONG $token" unless @wire == 1 && shift(@wire) eq "PONG $token";
            my $queue = $rt->{outq}{$channel};
            $loop->loop_once(0.01) while $queue && $queue->{reading} && now()-$start < 5;
            die "read timeout $token" if $queue && $queue->{reading};
            die "batch count $token: $batches" unless $batches == $reads;
            die "wrong delivery $token" unless $winner
                ? (@sent == 1 && $sent[0] eq "Feed $winner") : !@sent;
            my $left = $phase eq 'first' ? 900 : 0;
            die "queue depth $token" unless $rt->queued_count == $left;
            if ($winner) {
                # Sample the PONG before waiting for the real isolated receipt.
                $loop->loop_once(0.01) while $rt->{ack_active} && now()-$start < 5;
                die "unconfirmed receipt $token" if keys %{$rt->{unconfirmed}};
                my $reset = $dbh->do('UPDATE RSS_ITEM SET announced_at=NULL WHERE id_rss_feed=? AND announced_at IS NOT NULL',undef,$winner);
                die "acknowledgement $token" unless $reset == 1;
            }
            $rt->retire_irc_output;
            die "retained state $token" if $rt->queued_count || keys %{$rt->{outq}}
                || keys %{$rt->{unconfirmed}} || scalar($loop->notifiers) != $notifiers;
            if ($iteration % 25 == 0) {
                my ($kb,$fd) = resources();
                $baseline_fd //= $fd;
                die "descriptor drift $token: $fd vs $baseline_fd" unless $fd == $baseline_fd;
                push @memory,$kb;
            }
        }
        print "MB1787 phase=$phase batches=$reads n=100 pong_ms=",summary(@pong),
            " drain_ms=",summary(@drain)," VmRSS_KiB=",join(',',@memory)," fd=$baseline_fd\n";
    }
    print "MB1787_RSS_LATENCY=OK samples=500\n";
}

1;
