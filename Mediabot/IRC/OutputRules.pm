package Mediabot::IRC::OutputRules;
use strict;
use warnings;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Scalar::Util qw(weaken);
use Mediabot::AsyncWorker ();
use Mediabot::Channel::Badwords ();
use Mediabot::Channel::FloodRules ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

sub _now { clock_gettime(CLOCK_MONOTONIC) }

# Only a complete, unambiguous read may replace a confirmed policy.
sub _read {
    my ($db, $id, $name) = @_;
    my $st = $db->prepare(q{
        SELECT l.chanset, s.id_channel_set
        FROM CHANNEL c CROSS JOIN CHANSET_LIST l
        LEFT JOIN CHANNEL_SET s ON s.id_channel=c.id_channel
                              AND s.id_chanset_list=l.id_chanset_list
        WHERE c.id_channel=? AND c.name=? AND l.chanset IN ('NoColors','AntiFlood')
    }) or die "catalogue";
    $st->execute($id, $name) or die "options";
    my %enabled;
    while (my $row = $st->fetchrow_hashref) {
        my $flag = lc $row->{chanset};
        die "duplicate option" if exists $enabled{$flag};
        $enabled{$flag} = defined($row->{id_channel_set}) ? 1 : 0;
    }
    die "incomplete options" if $st->err || !exists $enabled{nocolors} || !exists $enabled{antiflood};
    $st->finish;
    my $words = Mediabot::Channel::Badwords::read($db, $name);
    die "word list" unless $words->{status} eq 'ok';
    my $params = {unconfigured => 1};
    if ($enabled{antiflood}) {
        my $result = Mediabot::Channel::FloodRules::read($db, $id);
        die "rate limits" if $result->{status} eq 'error';
        $params = $result->{row} if $result->{row};
    }
    return { %enabled, words => $words->{words}, params => $params };
}

sub _drop {
    my ($bot, $count) = @_;
    return unless $count;
    eval { $bot->{metrics}->add('mediabot_output_rule_discards_total', $count) if $bot->{metrics} };
    eval { $bot->{logger}->log(1, "Output rules: discarded $count pending message(s)") };
    return;
}

sub invalidate {
    my ($bot, $channel) = @_;
    my $state = delete $bot->{_output_rules}{lc $channel} or return;
    my @retired = splice @{$state->{queue}};
    _drop($bot, scalar @retired);
}

sub _current {
    my ($bot, $s) = @_;
    return 0 unless ($bot->{_output_rules}{$s->{key}} // 0) == $s;
    my $obj = $bot->{channels}{lc $s->{key}};
    return $obj && $obj == $s->{object} && $obj->get_id == $s->{id}
        && delivery_context_current($bot, $s->{ctx});
}

sub _state {
    my ($bot, $name) = @_;
    my $key = lc $name;
    if (my $old = $bot->{_output_rules}{$key}) {
        return $old if _current($bot, $old);
        invalidate($bot, $name);
    }
    my $obj = $bot->{channels}{lc $name} or return;
    my $id = $obj->get_id or return;
    my $ctx = capture_delivery_context($bot, $name);
    return unless $bot->{irc} && delivery_context_current($bot, $ctx);
    return $bot->{_output_rules}{$key} = {
        key=>$key, name=>$obj->get_name, id=>$id, object=>$obj, ctx=>$ctx, queue=>[],
    };
}

sub _finish {
    my ($bot, $s, $rules) = @_;
    delete $s->{pending};
    return unless ($bot->{_output_rules}{$s->{key}} // 0) == $s;
    return invalidate($bot, $s->{name}) unless _current($bot, $s);
    if (ref($rules) eq 'HASH' && ref($rules->{words}) eq 'ARRAY'
            && ref($rules->{params}) eq 'HASH' && defined $rules->{antiflood}
            && defined $rules->{nocolors}) {
        $s->{rules} = $rules;
        eval { $bot->{metrics}->inc('mediabot_output_rule_successes_total') if $bot->{metrics} };
        my $ttl = Mediabot::Helpers::_af_conf_int($bot, 'OUTPUT_PARAMS_CACHE_TTL', 60, 5, 86400);
        $s->{expires} = _now() + ($rules->{antiflood} && $ttl < 120 ? $ttl : 120);
    } else {
        $s->{expires} = _now() + 2;
        eval { $bot->{logger}->log(1, 'Output rule refresh failed') };
        eval { $bot->{metrics}->inc('mediabot_output_rule_errors_total') if $bot->{metrics} };
    }
    # Drain in submission order, including any reentrant output.
    local $s->{draining} = 1;
    while (my $item = shift @{$s->{queue}}) {
        my ($deadline,$send,$target,$text,$opts) = @$item;
        unless ($s->{rules} && _now() < $deadline && _current($bot,$s)
                && delivery_context_current($bot,$opts->{delivery_context})) {
            _drop($bot, 1);
            next;
        }
        eval { $send->($bot,$target,$text,$opts,$s->{rules}); 1 } or _drop($bot, 1);
    }
}

# Coalesce one loop turn. Each bounded batch uses a single isolated connection.
sub _start {
    my ($bot, $batch) = @_;
    my $finished;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        my $rows = $result->{ok} && ref($result->{value}) eq 'HASH' ? $result->{value} : {};
        _finish($bot, $_, $rows->{$_->{key}}) for @$batch;
    };
    my $worker = eval {
        Mediabot::AsyncWorker->start(
            loop=>$bot->{loop}, label=>'output_rules', timeout=>4, max_output=>262144,
            child=>sub {
                my $owner = $bot->{db};
                for my $h ($bot->{dbh}, $owner->{dbh}) {
                    $h->{InactiveDestroy} = 1 if $h;
                }
                my ($db) = $owner->connect_isolated_handle;
                die "output rules connection unavailable\n" unless $db;
                $db->do('SET SESSION lock_wait_timeout=1, innodb_lock_wait_timeout=1')
                    or die "output rule timeout setup failed\n";
                my %out;
                for my $s (@$batch) {
                    $out{$s->{key}} = eval { _read($db, $s->{id}, $s->{name}) };
                }
                $db->disconnect;
                return \%out;
            },
            on_done=>$done,
        );
    };
    $done->({ok=>0}) unless $worker;
}

sub _request {
    my ($bot, $s) = @_;
    return if $s->{pending};
    $s->{pending} = 1;
    my $batch = $bot->{_output_rules_batch} //= [];
    push @$batch, $s;
    return if @$batch > 1;
    weaken($bot);
    eval {
        $bot->{loop}->watch_time(after=>0, code=>sub {
            return unless $bot && ($bot->{_output_rules_batch} // 0) == $batch;
            delete $bot->{_output_rules_batch};
            my @jobs;
            for my $state (@$batch) {
                if (_current($bot,$state)) {
                    push @jobs, $state;
                } elsif (($bot->{_output_rules}{$state->{key}} // 0) == $state) {
                    invalidate($bot,$state->{name});
                }
            }
            while (@jobs) {
                _start($bot, [splice @jobs, 0, 16]);
            }
        });
        1;
    } or do {
        delete $bot->{_output_rules_batch};
        _finish($bot,$s,undef);
    };
}

sub warm {
    my ($bot, @names) = @_;
    return unless ($bot->{_output_rules_pid} // 0) == $$;
    for my $name (@names) {
        my $s = _state($bot,$name) or next;
        _request($bot,$s) if ($s->{expires} // 0) <= _now()+60;
    }
}

sub dispatch {
    my ($bot,$kind,$send,$target,$text,$opts) = @_;
    my $s = _state($bot,$target) or return _drop($bot,1);
    # Use one AntiFlood queue and one budget for mixed-case channel aliases.
    $target = $s->{name};
    $opts = ref($opts) eq 'HASH' ? { %$opts } : {};
    $opts->{delivery_context} ||= $s->{ctx};
    return unless delivery_context_current($bot,$opts->{delivery_context});
    my $now = _now();
    if (($s->{expires} // 0) > $now && !$s->{draining}) {
        return _drop($bot,1) unless $s->{rules};
        return $send->($bot,$target,$text,$opts,$s->{rules});
    }
    _request($bot,$s) unless $s->{draining};
    # A caller requiring a write receipt must retain ownership on a miss.
    if ($opts->{no_defer} || $opts->{write_futures}) {
        eval { $bot->{metrics}->inc('mediabot_output_rule_immediate_misses_total') if $bot->{metrics} };
        return 0;
    }
    # Leave an AntiFlood retry at its original position with its old deadline.
    if ($bot->{_flood_draining} && ($bot->{_flood_outq}{$target} // 0) == $bot->{_flood_draining}) {
        return Mediabot::Helpers::_defer_flooded_send($bot,$kind,$target,$text,$opts);
    }
    return _drop($bot,1) if !$s->{pending} && !$s->{draining};
    return _drop($bot,1) if @{$s->{queue}} >= 30 || length($text)>16384;
    push @{$s->{queue}}, [$now+5,$send,$target,$text,$opts];
    return 1;
}
1;
