package Mediabot::Achievements::Activity;

use strict;
use warnings;
use Scalar::Util qw(weaken refaddr);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();

use constant CAPACITY => 128;
use constant BATCH => 16;
use constant MAX_AGE => 5;

sub _now { clock_gettime(CLOCK_MONOTONIC) }

sub _warn {
    my ($a, $reason) = @_;
    return if ($a->{_activity_warn_after} // 0) > _now();
    $a->{_activity_warn_after} = _now() + 30;
    eval { $a->_log(1, "Achievements activity: $reason") };
}

# Only timestamp refreshes enter this queue. Identity changes and progress
# stay with their existing owners. Pending keys include the active batch.
sub enqueue {
    my ($a, $key, $pid, $cid, $nick, $host, $stamp) = @_;
    return 0 if $a->{_shutting_down};
    my $q = $a->{_activity_queue} ||= {items=>[], pending=>{}};
    return 0 if $q->{pending}{$key};
    if (@{$q->{items}} >= CAPACITY) {
        _warn($a, 'queue full');
        return 0;
    }
    my $item = {key=>$key, pid=>$pid, cid=>$cid, nick=>$nick, host=>$host // '',
        stamp=>$stamp, expires=>_now()+MAX_AGE, profile=>$a->{_profiles}{$pid}};
    push @{$q->{items}}, $item;
    $q->{pending}{$key} = 1;
    _arm($a, $q) if @{$q->{items}} == 1;
    return 0; # No confirmed write yet.
}

sub _arm {
    my ($a, $q) = @_;
    my $loop = $a->{bot}{loop};
    weaken($a);
    my $ok = eval {
        $loop->watch_time(after=>0.1, code=>sub {
            return unless $a && $a->{_activity_queue} && $a->{_activity_queue} == $q;
            _drain($a, $q);
        });
        1;
    };
    unless ($ok) {
        delete $a->{_activity_queue};
        _warn($a, 'timer unavailable');
    }
}

sub _current {
    my ($a, $item) = @_;
    my $p = $a->{_profiles}{$item->{pid}} or return 0;
    return refaddr($p) == refaddr($item->{profile})
        && ($a->{_identity_exact}{$item->{key}} // 0) == $item->{pid}
        && ($p->{display_nick} // '') eq $item->{nick};
}

# A single InnoDB statement updates both timestamps or neither. Never write
# the nickname, profile owner, progress or unlocks from a delayed snapshot.
sub _write {
    my ($bot, $batch) = @_;
    my $owner = $bot->{db};
    for my $h ($bot->{dbh}, $owner->{dbh}) {
        $h->{InactiveDestroy} = 1 if $h;
    }
    my ($db) = $owner->connect_isolated_handle;
    die "activity database unavailable\n" unless $db;
    $db->do('SET SESSION lock_wait_timeout=1, innodb_lock_wait_timeout=1') or die "activity setup failed\n";
    my $join = q{ACHIEVEMENT_IDENTITY i JOIN ACHIEVEMENT_PROFILE p
        ON p.id_achievement_profile=i.id_achievement_profile AND p.id_channel=i.id_channel};
    my $where = q{WHERE i.id_achievement_profile=? AND i.id_channel=? AND i.nick=? AND i.userhost=?
        AND BINARY p.display_nick=BINARY ?};
    my $sth = $db->prepare("UPDATE $join SET i.last_seen_at=GREATEST(i.last_seen_at,NOW()),
        p.last_seen_at=GREATEST(p.last_seen_at,NOW()) $where") or die "activity prepare failed\n";
    my @ack;
    for my $item (@$batch) {
        if (_now() >= $item->{expires}) { push @ack, 0; next }
        my @bind = @$item{qw(pid cid nick host nick)};
        my $rv = eval { $sth->execute(@bind) };
        unless ($rv && !$sth->err) {
            push @ack, 0;
            last; # Do not risk a second lock wait in this child.
        }
        # Unchanged timestamps in the same second can report zero affected
        # rows. Confirm the pair still exists before granting an hourly slot.
        my $matched = ($rv > 0);
        unless ($matched) {
            ($matched) = $db->selectrow_array("SELECT 1 FROM $join $where", undef, @bind);
        }
        push @ack, $matched ? 1 : 0;
    }
    $sth->finish;
    $db->disconnect;
    return \@ack;
}

sub _drain {
    my ($a, $q) = @_;
    my $items = $q->{items};
    my $n = @$items < BATCH ? scalar @$items : BATCH;
    my @batch = grep { _current($a,$_) && _now() < $_->{expires} } @$items[0..$n-1];
    my $finished;
    my $done = sub {
        my ($result) = @_;
        return if $finished++ || !$a->{_activity_queue} || $a->{_activity_queue} != $q;
        my $ack = $result->{ok} ? $result->{value} : undef;
        my $valid = ref($ack) eq 'ARRAY' && @$ack && @$ack <= @batch
            && !grep { !defined($_) || ref($_) || !/\A[01]\z/ } @$ack;
        $ack = [] unless $valid;
        for my $i (0..$#$ack) {
            my $item = $batch[$i];
            next unless $ack->[$i] && _current($a,$item);
            $a->{_identity_touch_ts}{$item->{key}} = $item->{stamp};
        }
        delete $q->{pending}{$_->{key}} for splice @$items, 0, $n;
        # A partial report includes the failed item. Preserve only the
        # unattempted suffix, with its original expiry and FIFO position.
        if ($valid && @$ack < @batch) {
            my @rest = @batch[scalar(@$ack)..$#batch];
            unshift @$items, @rest;
            $q->{pending}{$_->{key}} = 1 for @rest;
        }
        _warn($a, 'batch incomplete') if @$ack < @batch || grep { !$_ } @$ack;
        return _arm($a, $q) if @$items;
        delete $a->{_activity_queue};
    };
    return $done->({ok=>1,value=>[]}) unless @batch;
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop=>$a->{bot}{loop}, label=>'achievement_activity', timeout=>3,
            child=>sub { _write($a->{bot}, \@batch) }, on_done=>$done,
        );
    };
    $done->({ok=>0}) unless $worker;
}

1;
