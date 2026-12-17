#!/usr/bin/env perl
# Debian gate only. No external IRC endpoint or application configuration.
use strict;
use warnings;
use DBI;
use File::Temp qw(tempdir);
use IO::Async::Loop;
use IO::Async::Stream;
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC);
use MB1787RSSLatency ();
use Mediabot::AsyncWorker ();
use Mediabot::Channel ();
use Mediabot::Metrics ();
use Mediabot::CommunityState ();

sub now { MB1787RSSLatency::now() }
sub resources { MB1787RSSLatency::resources() }

{
    package MB1808::Bot;
    sub getLoop { $_[0]{loop} }
    sub getQuit { 0 }
    package MB1808::Log;
    sub log {
        my ($self,$level,$text) = @_;
        return if $level > 1;
        if ($text eq 'reminder lookup queue full') { ++$self->{full} }
        else { ++$self->{errors} }
    }
    package MB1808::Owner;
    sub ensure_connected { $_[0]{dbh} }
    sub connect_isolated_handle {
        my ($self) = @_;
        die "parent attempted reader connection" if $$ == $self->{parent};
        my $db = DBI->connect($self->{dsn},'root','',
            {RaiseError=>1, PrintError=>0, AutoCommit=>1});
        my ($id) = $db->selectrow_array('SELECT CONNECTION_ID()');
        my ($kb) = main::resources();
        open my $log, '>>', $self->{trace} or die $!;
        print {$log} "$$ $id $kb\n" or die $!;
        close $log or die $!;
        return ($db,undef);
    }
}

my ($name,$socket) = @ARGV;
die "disposable Debian fixture required\n" unless $ENV{GITHUB_ACTIONS} && $ENV{CI}
    && $name eq 'mediabot_rc311_upgrade' && $socket eq '/run/mysqld/mysqld.sock';
my $dsn = "DBI:MariaDB:database=$name;mariadb_socket=$socket";
my $db = DBI->connect($dsn,'root','',{RaiseError=>1,PrintError=>0,AutoCommit=>1});
my ($database,$parent_id) = $db->selectrow_array('SELECT DATABASE(), CONNECTION_ID()');
die "unexpected database" unless $database eq $name;
my $channel = '#mb1808';
$db->do('INSERT INTO CHANNEL (id_channel,name) VALUES (18080,?)',undef,$channel);
$db->do(q{
    INSERT INTO REMINDERS (id_channel,from_nick,to_nick,message)
    SELECT 18080,'fixture',CONCAT('guest',seq),CONCAT('item',seq) FROM seq_1_to_320
});

my $dir = tempdir(CLEANUP=>1);
my $loop = IO::Async::Loop->new;
my $owner = bless {dsn=>$dsn,dbh=>$db,parent=>$$}, 'MB1808::Owner';
my $bot = bless {loop=>$loop,db=>$owner,dbh=>$db,logger=>bless({},'MB1808::Log'),
    channels=>{$channel=>Mediabot::Channel->new({id=>18080,name=>$channel})}},'MB1808::Bot';
socketpair(my $client,my $server,AF_UNIX,SOCK_STREAM,PF_UNSPEC) or die $!;
my ($phase_name,@wire,%sent,$received,$bad,$workers,$depth,$overflow,$baseline_fd);
my $peer = IO::Async::Stream->new(handle=>$server,on_read=>sub {
    my ($stream,$buffer)=@_;
    push @wire,$1 while $$buffer =~ s/^(.*?)\r\n//;
    return 0;
});
my $irc = MB1787RSSLatency::Transport->new(handle=>$client,nick=>'qualifier',
    on_message_PRIVMSG=>sub {
        my (undef,undef,$hints)=@_;
        ++$received;
        Mediabot::CommunityState::deliverReminders($bot,$hints->{prefix_nick},$hints->{targets});
        if (my $q=$bot->{_reminder_reads}) {
            my $size=scalar @{$q->{order}};
            $depth=$size if $size>$depth;
            my $extra=scalar @{$q->{overflow}};
            $overflow=$extra if $extra>$overflow;
            if ($phase_name eq 'overflow' && $received == 320) {
                die "incorrect reminder gauges" unless
                    $bot->{metrics}->get('mediabot_reminder_queue_depth',{tier=>'primary'}) == 256
                    && $bot->{metrics}->get('mediabot_reminder_queue_depth',{tier=>'overflow'}) == 64;
            }
        }
    });
$bot->{irc}=$irc;
$loop->add($peer);
$loop->add($irc);

# Count real forks independently of the connection trace. Intercept only
# final reminder offers, never the PING responder or the SQL claim.
no warnings qw(redefine once);
my $start = Mediabot::AsyncWorker->can('start');
local *Mediabot::AsyncWorker::start = sub {
    die "overlapping reminder workers" if Mediabot::AsyncWorker->active_workers($loop);
    my $worker=$start->(@_);
    ++$workers if $worker && $worker->{pid};
    return $worker;
};
local *Mediabot::CommunityState::botPrivmsg = sub {
    my (undef,$target,$text)=@_;
    if ($$ != $owner->{parent} || $target ne $channel
        || $text !~ /^guest(\d+): reminder from fixture .*: item(\d+)\z/
        || $1 ne $2 || ++$sent{$1} != 1) { ++$bad }
    return 1;
};

my %sessions = ($parent_id=>1);
for my $phase (qw(idle sync repeated spaced overflow redelivery recovery)) {
    $phase_name=$phase;
    my $metrics=$bot->{metrics}=Mediabot::Metrics->new(enabled=>1);
    # Compare against the retained direct API with the same stream and SQL.
    local $bot->{loop} = $phase eq 'sync' ? undef : $loop;
    $owner->{trace}="$dir/$phase";
    ($received,$bad,$workers,$depth,$overflow)=(0,0,0,0,0);
    $bot->{logger}{full}=$bot->{logger}{errors}=0;
    my ($inputs,$peak,$last_busy)=(0,0,0);
    my @pong;
    my @cpu=times;
    my $begin=now();
    my $max_gap=0;
    for my $tick (1..100) {
        my @nicks;
        @nicks=map {"repeat$_"} 1..10 if $phase eq 'sync' || $phase eq 'repeated';
        @nicks=('solo') if $phase eq 'spaced' && $tick % 8 == 1;
        @nicks=map {"guest$_"} 1..320 if $phase eq 'overflow' && $tick == 1;
        @nicks=map {"guest$_"} 257..320 if $phase eq 'redelivery' && $tick == 1;
        my $token="$phase-$tick";
        my $lines=join '',map {":$_!test\@local PRIVMSG $channel :hi\r\n"} @nicks;
        $inputs+=@nicks;
        my $t=now();
        $peer->write($lines."PING :$token\r\n");
        until (@wire) {
            die "PONG timeout $token" if now()-$t>5;
            $loop->loop_once(0.005);
        }
        push @pong,1000*(now()-$t);
        die "unexpected reply $token" unless @wire==1 && shift(@wire) eq "PONG $token";
        die "missing traffic $token" unless $received==$inputs;
        while (now()-$t<0.040) {
            my $before=now();
            $loop->loop_once(0.002);
            my $gap=1000*(now()-$before);
            $max_gap=$gap if $gap>$max_gap;
        }
        my ($kb)=resources();
        $peak=$kb if $kb>$peak;
        $last_busy=now()-$begin if $bot->{_reminder_reads};
    }
    while ($bot->{_reminder_reads}) {
        die "queue drain timeout $phase" if now()-$begin>20;
        $loop->loop_once(0.005);
        $last_busy=now()-$begin;
    }
    my $seconds=now()-$begin;
    my @end=times;
    my @ms=map {1000*($end[$_]-$cpu[$_])} 0..3;
    my ($kb,$fd)=resources();
    my ($connections,$child_kb)=(0,0);
    if ($workers) {
        open my $trace,'<',$owner->{trace} or die $!;
        while (<$trace>) {
            my ($pid,$id,$rss)=split;
            die "invalid reader $phase" if !$rss || $pid==$$ || $sessions{$id}++;
            ++$connections;
            $child_kb=$rss if $rss>$child_kb;
        }
    }
    my ($claimed)=$db->selectrow_array(
        'SELECT COUNT(*) FROM REMINDERS WHERE id_channel=18080 AND delivered=1');
    printf "MB1808 phase=%s events=%d seconds=%.3f workers=%d workers_s=%.2f connections=%d depth=%d overflow=%d busy_until_s=%.3f claimed_total=%d pong_ms=%s parent_KiB=%d peak_KiB=%d child_max_KiB=%d fd=%d parent_cpu_ms=%.0f child_cpu_ms=%.0f max_wait_ms=%.3f\n",
        $phase,$received,$seconds,$workers,$workers/$seconds,$connections,$depth,$overflow,
        $last_busy,$claimed,MB1787RSSLatency::summary(@pong),$kb,$peak,$child_kb,$fd,$ms[0]+$ms[1],$ms[2]+$ms[3],$max_gap;
    die "lost or duplicate delivery $phase" if $bad || $claimed!=keys(%sent)
        || $claimed!=($phase =~ /^(overflow|redelivery|recovery)$/ ? 320 : 0);
    die "unexpected pressure $phase" if $bot->{logger}{errors}
        || $bot->{logger}{full} || $depth>256 || $overflow>256;
    die "overflow path not exercised" if $phase eq 'overflow'
        && ($depth != 256 || $overflow != 64 || $inputs != 320);
    die "worker accounting $phase" unless $connections==$workers
        && !Mediabot::AsyncWorker->active_workers($loop);
    die "unexpected worker $phase" if $phase =~ /^(idle|sync|recovery)$/ && $workers;
    die "no coalescing" if $phase eq 'repeated' && (!$workers || $workers >= $inputs);
    die "wrong batch count" if ($phase eq 'overflow' && $workers!=20)
        || ($phase eq 'redelivery' && $workers!=4);
    if ($phase eq 'overflow') {
        my $export=$metrics->render_prometheus;
        for my $tier (qw(primary overflow)) {
            die "nonzero final depth" unless $export =~ /^mediabot_reminder_queue_depth\{tier="$tier"\} 0$/m;
        }
        die "missing promotions" unless $export =~ /^mediabot_reminder_promotions_total 64$/m;
        die "incorrect batch count" unless $export =~ /^mediabot_reminder_batch_duration_seconds_count 20$/m;
        for my $event (qw(rejections expirations retries)) {
            die "unexpected $event" unless $export =~ /^mediabot_reminder_${event}_total 0$/m;
        }
        print "MB1811_REMINDER_METRICS=OK promotions=64 batches=20\n";
    }
    $baseline_fd=$fd if $phase eq 'repeated';
    die "descriptor drift $phase" if defined $baseline_fd && $fd!=$baseline_fd;
}
$db->disconnect;
print "MB1808_REMINDER_LOAD=OK samples=700 deliveries=320\n";
