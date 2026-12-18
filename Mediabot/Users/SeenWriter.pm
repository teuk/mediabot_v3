package Mediabot::Users::SeenWriter;

use strict;
use warnings;
use Scalar::Util qw(weaken);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();

sub _now { clock_gettime(CLOCK_MONOTONIC) }

sub _warn {
    my ($bot, $reason) = @_;
    eval { $bot->{logger}->log(1, "USER_SEEN writer: $reason") };
}

sub _count {
    my ($bot, $event, $n) = @_;
    my $metrics = $bot->{metrics} or return;
    eval { $metrics->add("mediabot_user_seen_${event}_total", $n // 1) };
}

sub _depth {
    my ($bot, $items) = @_;
    my $metrics = $bot->{metrics} or return;
    eval { $metrics->set('mediabot_user_seen_queue_depth', scalar keys %$items) };
}

sub _discard {
    my ($bot, $q) = @_;
    my $n = keys %{$q->{latest}};
    _count($bot, 'discards', $n) if $n;
    delete $bot->{_seen_writer};
    _depth($bot, {});
}

# Keep the latest version in the index through acknowledgement. Updating a
# nick replaces the reference, never the snapshot owned by an active child.
sub enqueue {
    my ($bot, $row) = @_;
    return if $bot->{Quit};
    my $q = $bot->{_seen_writer} ||= { latest => {}, serial => 0 };
    my $items = $q->{latest};
    my $key = $row->{nick};
    if (!exists $items->{$key} && keys(%$items) >= 512) {
        _count($bot, 'rejections');
        _warn($bot, 'queue full') unless $q->{warned}++;
        return;
    }
    my $old = $items->{$key};
    $row->{sequence} = ++$q->{serial};
    $row->{ticket} = $old && !$old->{active} ? $old->{ticket} : $row->{sequence};
    $row->{expires} = _now() + 30;
    $items->{$key} = $row;
    if ($old) {
        _count($bot, 'replacements');
    } else {
        _depth($bot, $items);
    }
    _arm($bot, $q) unless $q->{busy};
    return 1;
}

sub pending {
    my ($bot, $nick) = @_;
    my $q = $bot->{_seen_writer} or return;
    my $row = $q->{latest}{lc $nick} or return;
    return $row if $row->{expires} > _now();
    return;
}

# A deletion must not be followed by an older queued UPSERT. Include active
# snapshots and use MariaDB's column collation for alternative spellings.
sub deletion_busy {
    my ($bot, $db, $nick) = @_;
    my $q = $bot->{_seen_writer} or return 0;
    my @keys = keys %{$q->{latest}};
    return 0 unless @keys;
    return 1 if exists $q->{latest}{lc $nick};
    my $list = join ',', ('?') x @keys;
    my ($busy) = eval {
        $db->selectrow_array("SELECT CONVERT(? USING utf8mb4) COLLATE utf8mb4_unicode_ci IN ($list)",
            undef, lc($nick), @keys);
    };
    return !defined($busy) || $busy;
}

sub _arm {
    my ($bot, $q) = @_;
    if ($bot->{Quit} || !keys %{$q->{latest}}) {
        _discard($bot, $q);
        return;
    }
    $q->{busy} = 1;
    my $loop = $bot->{loop};
    weaken($bot);
    my $ok = eval {
        $loop->watch_time(after => 0.2, code => sub {
            return unless $bot && $bot->{_seen_writer} && $bot->{_seen_writer} == $q;
            _drain($bot, $q);
        });
        1;
    };
    unless ($ok) {
        _discard($bot, $q);
        _warn($bot, 'timer unavailable');
    }
}

sub _write {
    my ($bot, $batch) = @_;
    my $owner = $bot->{db};
    $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh};
    $owner->{dbh}{InactiveDestroy} = 1 if $owner->{dbh};
    my ($db) = $owner->connect_isolated_handle;
    die "seen connection unavailable\n" unless $db;
    my $written = 0;
    my $ok = eval {
        $db->do('SET SESSION innodb_lock_wait_timeout=1, lock_wait_timeout=1') or die;
        my $sth = $db->prepare(q{
            INSERT INTO USER_SEEN (nick,channel,userhost,event_type,last_msg,new_nick,seen_at)
            VALUES (?,?,?,?,?,?,FROM_UNIXTIME(?))
            ON DUPLICATE KEY UPDATE channel=VALUES(channel), userhost=VALUES(userhost),
                event_type=VALUES(event_type), last_msg=VALUES(last_msg),
                new_nick=VALUES(new_nick), seen_at=VALUES(seen_at)
        }) or die;
        # Autocommit each nick. Stop at the first failure to bound lock waits.
        # Only the failed nick spends a retry. The suffix was never attempted.
        for my $item (@$batch) {
            last unless eval {
                $sth->execute(@$item{qw(nick channel userhost event_type last_msg new_nick seen_uts)});
            };
            ++$written;
        }
        $sth->finish;
        1;
    };
    eval { $db->disconnect };
    die "seen write failed\n" unless $ok;
    return {written => $written};
}

sub _drain {
    my ($bot, $q) = @_;
    return _arm($bot,$q) if $bot->{Quit};
    my $items = $q->{latest};
    my $now = _now();
    my @expired = grep { $items->{$_}{expires} <= $now } keys %$items;
    delete @$items{@expired};
    if (@expired) {
        _count($bot, 'expirations', scalar @expired);
        _depth($bot, $items);
        _warn($bot, 'expired activity');
    }
    my @batch = sort { $a->{ticket} <=> $b->{ticket} } values %$items;
    return _arm($bot,$q) unless @batch;
    splice @batch, 16 if @batch > 16;
    # Admission is FIFO. Let unattempted rows precede retries. Within each
    # group apply the selected rows in event order.
    @batch = sort { ($a->{retried} // 0) <=> ($b->{retried} // 0)
        || $a->{sequence} <=> $b->{sequence} } @batch;
    $_->{active} = 1 for @batch;
    my $finished;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        # Capacity refusal runs inline. No SQL was attempted, so leave the
        # retry budget intact. The original expiry still bounds the wait.
        if (($result->{error} // '') eq 'worker_busy') {
            _count($bot, 'deferrals');
            delete $_->{active} for @batch;
            return _arm($bot, $q);
        }
        my $written = $result->{ok} && ref($result->{value}) eq 'HASH'
            ? $result->{value}{written} : undef;
        my $known = defined($written) && $written =~ /\A[0-9]+\z/ && $written <= @batch;
        my ($dropped, $retries) = (0, 0);
        for my $index (0..$#batch) {
            my $item = $batch[$index];
            my $key = $item->{nick};
            next unless $items->{$key} && $items->{$key} == $item;
            delete $item->{active};
            next if $known && $index > $written;
            my $ok = $known && $index < $written;
            if (!$ok && !$item->{retried}++) {
                ++$retries;
                $item->{ticket} = ++$q->{serial};
                next;
            }
            ++$dropped unless $ok;
            delete $items->{$key};
        }
        _count($bot, 'retries', $retries) if $retries;
        _count($bot, 'exhausted', $dropped) if $dropped;
        _depth($bot, $items);
        _warn($bot, $dropped ? 'retry exhausted' : 'batch incomplete')
            unless $known && $written == @batch;
        delete $q->{warned} if keys(%$items) < 512;
        _arm($bot, $q);
    };
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->{loop}, label => 'seen_write', timeout => 10,
            child => sub { _write($bot, \@batch) }, on_done => $done,
        );
    };
    $done->({ok=>0}) unless $worker;
}

1;
