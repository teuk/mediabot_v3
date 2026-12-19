package Mediabot::Hailo::ExclusionQueue;

use strict;
use warnings;
use Scalar::Util qw(weaken);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::Hailo ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

use constant CAPACITY => 128;
use constant BATCH => 16;
use constant MAX_AGE => 3;

sub _warn {
    my ($bot, $reason) = @_;
    my $now = clock_gettime(CLOCK_MONOTONIC);
    return if ($bot->{_hailo_excl_warn_after} // 0) > $now;
    $bot->{_hailo_excl_warn_after} = $now + 30;
    eval { $bot->{logger}->log(1, "Hailo exclusion: $reason") };
}

sub _current {
    my ($bot, $turn) = @_;
    return clock_gettime(CLOCK_MONOTONIC) - $turn->{start} < MAX_AGE
        && $turn->{epoch} == ($bot->{_hailo_excl_epoch} // 0)
        && delivery_context_current($bot, $turn->{binding});
}

# The responder and exclusion workers can finish in either order. Only
# Hailo continuations wait here. Never retry a failed turn in the parent.
sub when_allowed {
    my ($bot, $turn, $callback) = @_;
    return $callback->($bot) unless $turn; # synchronous caller
    return push @{$turn->{waiting}}, $callback if $turn->{waiting};
    return unless $turn->{allowed} && _current($bot, $turn);
    return if Mediabot::Hailo::is_hailo_excluded_nick($bot, $turn->{nick}, cache_only => 1) // 1;
    return $callback->($bot);
}

sub request {
    my ($bot, $channel, $nick) = @_;
    my $cached = Mediabot::Hailo::is_hailo_excluded_nick($bot, $nick, cache_only => 1);
    return {} if $cached || !defined Mediabot::Hailo::_hailo_irc_nick_key($nick);
    my $turn = {
        nick => $nick, start => clock_gettime(CLOCK_MONOTONIC),
        epoch => $bot->{_hailo_excl_epoch} // 0,
        binding => capture_delivery_context($bot, $channel),
    };
    return {} unless _current($bot, $turn);
    my $queue = $bot->{_hailo_excl_queue};
    if (!$queue && defined $cached) {
        $turn->{allowed} = 1;
        return $turn;
    }
    # Queue hits behind earlier misses to preserve public context order.
    if ($queue && @$queue >= CAPACITY) {
        _warn($bot, 'queue full');
        return {};
    }
    $turn->{waiting} = [];
    if ($queue) {
        push @$queue, $turn;
    } else {
        $bot->{_hailo_excl_queue} = [$turn];
        _arm($bot);
    }
    return $turn;
}

sub _arm {
    my ($bot) = @_;
    my $loop = $bot->{loop};
    weaken($bot);
    eval {
        $loop->watch_time(after => 0.02, code => sub { _drain($bot) if $bot });
        1;
    } or do {
        _warn($bot, 'timer unavailable');
        my $queue = delete $bot->{_hailo_excl_queue};
        delete $_->{waiting} for @$queue;
    };
}

sub _read {
    my ($db, $nicks) = @_;
    my $sth = $db->prepare('SELECT 1 FROM HAILO_EXCLUSION_NICK WHERE nick = ?')
        or die "exclusion prepare failed\n";
    my @values;
    for my $nick (@$nicks) {
        $sth->execute($nick) or die "exclusion execute failed\n";
        my $row = $sth->fetchrow_hashref;
        die "exclusion fetch failed\n" if $sth->err;
        $sth->finish or die "exclusion finish failed\n";
        push @values, $row ? 1 : 0;
    }
    return \@values;
}

sub _drain {
    my ($bot) = @_;
    my $queue = $bot->{_hailo_excl_queue} or return;
    my @batch = @$queue[0 .. (@$queue < BATCH ? scalar @$queue : BATCH) - 1];
    my (@nicks, %index);
    for my $turn (@batch) {
        next unless _current($bot, $turn);
        my $nick = $turn->{nick};
        next if defined Mediabot::Hailo::is_hailo_excluded_nick($bot, $nick, cache_only => 1);
        my $key = Mediabot::Hailo::_hailo_sql_cache_key($nick);
        $index{$key} //= push(@nicks, $nick) - 1;
        $turn->{index} = $index{$key};
    }
    my $start = time;
    my $finished;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        my $values = $result->{ok} ? $result->{value} : undef;
        unless (ref($values) eq 'ARRAY' && @$values == @nicks) {
            _warn($bot, 'batch unavailable');
            $values = [];
        }
        my %published;
        for my $turn (@batch) {
            my $waiting = delete $turn->{waiting};
            next unless _current($bot, $turn);
            my $i = $turn->{index};
            if (defined $i) {
                my $value = $values->[$i];
                next unless defined($value) && !ref($value) && $value =~ /\A[01]\z/;
                unless ($published{$i}++) {
                    Mediabot::Hailo::_remember_exclusion($bot,
                        Mediabot::Hailo::_hailo_sql_cache_key($turn->{nick}), $value, $start);
                }
                next if $value;
            }
            $turn->{allowed} = 1;
            for my $cb (@$waiting) {
                eval { when_allowed($bot, $turn, $cb); 1 }
                    or _warn($bot, 'deferred callback failed');
            }
        }
        splice @$queue, 0, scalar @batch;
        return _arm($bot) if @$queue;
        delete $bot->{_hailo_excl_queue};
    };
    return $done->({ok => 1, value => []}) unless @nicks;
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop => $bot->{loop}, label => 'hailo_exclusion', timeout => 2,
            child => sub {
                my $owner = $bot->{db};
                for my $h ($bot->{dbh}, $owner->{dbh}) {
                    $h->{InactiveDestroy} = 1 if $h;
                }
                my ($db) = $owner->connect_isolated_handle;
                die "exclusion connection failed\n" unless $db;
                $db->{HandleError} = sub { die "exclusion SQL failed\n" };
                $db->do('SET SESSION lock_wait_timeout=1, innodb_lock_wait_timeout=1')
                    or die "exclusion timeout setup failed\n";
                my $values = _read($db, \@nicks);
                $db->disconnect;
                return $values;
            },
            on_done => $done,
        );
    };
    $done->({ok => 0}) unless $worker;
}

1;
