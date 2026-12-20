package Mediabot::RSS::Runtime;

use strict;
use warnings;
use Mediabot::IRC::TextBudget qw(_utf8_text_bytes);
use utf8;
use Scalar::Util qw(refaddr weaken);

use IO::Async::Timer::Countdown;
use Mediabot::AsyncWorker;
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::Helpers ();
use Mediabot::RSS qw(format_rss_announcement);
use Mediabot::RSS::Exclusions qw(exclusion_signature);
use Mediabot::RSS::Poller;
use Mediabot::RSS::Pacing;
use Mediabot::RSS::Repository;
use Mediabot::URLShortener qw(make_bot_shortener format_event);

our $VERSION = '1.0';
use constant MAX_RECEIPTS => 1000;
use constant MAX_QUEUED_PER_MODE => 1000;

sub new {
    my ($class, %args) = @_;
    my $bot = $args{bot} or die "bot is required";
    my $loop = $args{loop} || eval { $bot->getLoop } || $bot->{loop};
    die "loop is required" unless $loop;

    my $max_workers = int($args{max_workers} // 4);
    $max_workers = 1 if $max_workers < 1;
    $max_workers = 8 if $max_workers > 8;

    my $delay = 0 + ($args{output_delay} // 2);
    $delay = 0.1 if $delay < 0.1;
    $delay = 10  if $delay > 10;

    return bless {
        bot           => $bot,
        pacing        => $args{pacing} || Mediabot::RSS::Pacing->new(bot => $bot),
        loop          => $loop,
        max_workers   => $max_workers,
        dispatch_limit => int($args{dispatch_limit} // 20),
        worker_timeout => 0 + ($args{worker_timeout} // 60),
        output_delay  => $delay,
        poll_errors   => {},
        inflight      => {},
        inflight_channels => {},
        outq          => {},
        queued        => {},
        unconfirmed   => {},
        ack_order     => [],
        workers       => {},
        worker_class  => $args{worker_class} || 'Mediabot::AsyncWorker',
    }, $class;
}

sub _log {
    my ($self, $level, $text) = @_;
    return unless $self->{bot}{logger};
    eval { $self->{bot}{logger}->log($level, $text) };
}

sub _parent_dbh {
    my ($self) = @_;
    return Mediabot::Helpers::current_dbh($self->{bot});
}

sub _parent_repo {
    my ($self) = @_;
    my $dbh = $self->_parent_dbh or return;
    return Mediabot::RSS::Repository->new(dbh => $dbh);
}

sub inflight_count { scalar keys %{ $_[0]->{inflight} || {} } }
sub queued_count   { scalar keys %{ $_[0]->{queued} || {} } }

sub diagnostic_status {
    my ($self, $channel) = @_;
    my $policy = $self->{pacing}->observe($channel);
    my $ckey = lc $channel;
    # Scan only on demand. The retry cache is bounded to 1,000 entries.
    my $count = grep { $_ eq $ckey } values %{ $self->{unconfirmed} };
    return { %$policy, unconfirmed_acks => $count };
}

# SQL owns pending articles. Detach volatile output before stopping timers,
# since cleanup can re-enter the loop. Retain receipts for accepted sends.
sub retire_irc_output {
    my ($self) = @_;
    $self->{discovery}{retired} = 1 if $self->{discovery};
    my $old = $self->{outq};
    $self->{outq} = {};
    $self->{queued} = {};
    $_->{retired} = 1 for values %{$self->{inflight}};
    for my $q (values %$old) {
        $q->{retired} = 1;
        $q->{arm}{cancelled} = 1 if $q->{arm};
    }
    for my $q (values %$old) {
        my $timer = delete $q->{timer} or next;
        eval { $timer->stop };
        eval { $self->{loop}->remove($timer) };
    }
}

# The discovery child owns only the due-feed read. It never advances a
# validator, claims an article or records a failure against a remote feed.
sub _child_due {
    my ($self) = @_;
    my $bot = $self->{bot};
    my $db = $bot->{db} or die "RSS database unavailable\n";
    for my $h ($bot->{dbh}, $db->{dbh}) {
        $h->{InactiveDestroy} = 1 if $h;
    }
    my ($dbh) = $db->connect_isolated_handle;
    die "RSS discovery connection failed\n" unless $dbh;
    my $due = eval {
        $dbh->do('SET SESSION lock_wait_timeout=1') or die "session setup failed\n";
        Mediabot::RSS::Repository->new(dbh => $dbh)->list_due_feeds($self->{dispatch_limit});
    };
    eval { $dbh->disconnect };
    die "RSS discovery failed\n" unless ref($due) eq 'ARRAY';
    return $due;
}

# One ordinary worker owns a receipt at a time. Never pass IRC text or the
# pacing reservation to the child. A retry can outlive the IRC generation.
sub _child_ack {
    my ($self, $qid, $retry) = @_;
    my ($id,$key) = split /:/, $qid, 2;
    my $bot = $self->{bot};
    my $db = $bot->{db} or die "RSS database unavailable\n";
    for my $h ($bot->{dbh}, $db->{dbh}) {
        $h->{InactiveDestroy} = 1 if $h;
    }
    my ($dbh) = $db->connect_isolated_handle;
    die "RSS receipt connection failed\n" unless $dbh;
    my $ok = eval {
        $dbh->do('SET SESSION lock_wait_timeout=1, innodb_lock_wait_timeout=1')
            or die "session setup failed\n";
        my $repo = Mediabot::RSS::Repository->new(dbh=>$dbh);
        # A purged article has no remaining work. Only a successful read
        # can distinguish deletion from a lost connection or a failed write.
        my $gone = $retry && $repo->article_absent($id, $key);
        $gone || $repo->mark_announced($id, [$key]) == 1;
    };
    eval { $dbh->disconnect };
    die "RSS receipt unconfirmed\n" unless $ok;
    return {qid=>$qid};
}

sub _launch_ack {
    my ($self, $qid, $retry, $done) = @_;
    return $self->{worker_class}->start(
        loop=>$self->{loop}, label=>'rss_ack', timeout=>4,
        child=>sub { $self->_child_ack($qid, $retry) },
        on_done=>$done,
    );
}

sub _pump_ack {
    my ($self) = @_;
    return if $self->{ack_active} || !@{$self->{ack_order}};
    my $qid = $self->{ack_order}[0];
    my ($id) = split /:/, $qid;
    my $ticket = $self->{ack_active} = {};
    my $finish = sub {
        my ($r) = @_;
        return unless $self->{ack_active} && refaddr($self->{ack_active}) == refaddr($ticket);
        delete $self->{ack_active};
        shift @{$self->{ack_order}};
        unless (ref($r) eq 'HASH' && $r->{ok} && ref($r->{value}) eq 'HASH'
            && ($r->{value}{qid} // '') eq $qid) {
            # Rotate and wait for a tick or a new admission. A synchronous
            # capacity refusal must never recursively relaunch itself.
            push @{$self->{ack_order}}, $qid;
            $self->{ack_retry}{$qid} = 1;
            $self->_log(1, "rss_poll_dispatch: acknowledgement pending feed=$id");
            return;
        }
        # A concurrent poll may already have read the former pending row.
        $self->{inflight}{$id}{confirmed}{$qid} = 1 if $self->{inflight}{$id};
        delete $self->{ack_retry}{$qid};
        delete $self->{unconfirmed}{$qid};
        $self->_pump_ack if @{$self->{ack_order}};
    };
    my $job = eval { $self->_launch_ack($qid, $self->{ack_retry}{$qid}, $finish) };
    $finish->({ok=>0}) unless $job;
}

sub tick {
    my ($self) = @_;
    my $bot = $self->{bot};
    return 0 unless $bot->{_start_time};
    $self->_pump_ack;
    # A deferred write retains its poll slot until confirmed or abandoned.
    $self->_pump_poll_error($_) for keys %{$self->{poll_errors}};
    return 0 if $bot->{irc_reconnect_in_progress} || $self->{discovery};
    if ($self->_poll_slots_used >= $self->{max_workers}) {
        $self->_drain_ready_channels;
        return 0;
    }

    my $binding = capture_delivery_context($bot);
    return 0 unless delivery_context_current($bot, $binding);
    my $ticket = $self->{discovery} = {};
    # A poll may finish after the SELECT takes its snapshot but before the
    # parent receives the list. Never restart that feed from this snapshot.
    my %skip = map { $_ => 1 } (keys %{$self->{inflight}}, keys %{$self->{poll_errors}});
    my $started = 0;
    my $finish = sub {
        my ($result) = @_;
        return unless $self->{discovery} && refaddr($self->{discovery}) == refaddr($ticket);
        delete $self->{discovery};
        my $sample = eval { $bot->{metrics} && $bot->{metrics}->begin_discovery('rss') };
        return if $ticket->{retired} || !$bot->{_start_time} || $bot->{irc_reconnect_in_progress};
        return unless delivery_context_current($bot, $binding);
        $sample->{result} = 'error' if $sample;
        my $due = ref($result) eq 'HASH' && $result->{ok} ? $result->{value} : undef;
        unless (ref($due) eq 'ARRAY' && @$due <= 100) {
            $self->_log(1, 'rss_poll_dispatch: discovery unavailable, retrying next tick');
            return;
        }
        $sample->{result} = @$due ? 'nonempty' : 'empty' if $sample;
        my $capacity = $self->{max_workers} - $self->_poll_slots_used;
        {
            local $self->{dispatching} = 1;
            for my $feed (@$due) {
                last if $started >= $capacity || $self->_poll_slots_used >= $self->{max_workers};
                next unless ref($feed) eq 'HASH';
                my $id = $feed->{id_rss_feed};
                next unless defined($id) && !ref($id) && $id =~ /\A[1-9][0-9]*\z/;
                next if $skip{$id}++ || $self->{inflight}{$id};
                last if $bot->{irc_reconnect_in_progress} || !delivery_context_current($bot, $binding);
                if ($self->_start_feed_worker($feed)) {
                    ++$started;
                    ++$sample->{starts} if $sample;
                }
            }
        }
        $self->_drain_ready_channels;
    };
    my $worker = eval {
        $self->{worker_class}->start(
            loop => $self->{loop}, label => 'rss_discovery', timeout => 6,
            max_output => 1024 * 1024,
            child => sub { $self->_child_due },
            on_done => $finish,
        );
    };
    $finish->({ok => 0}) unless $worker;
    # A deferred discovery has not started any feed polls yet.
    return $started;
}

sub _child_poll {
    my ($self, $feed) = @_;
    my $bot = $self->{bot};

    # The fork inherits parent DBI objects. They must never be disconnected by
    # child destruction; all worker SQL uses a fresh isolated handle.
    eval { $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh} };
    eval { $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db} && $bot->{db}{dbh} };

    my $db = $bot->{db};
    return { ok => 0, error => 'isolated_db', detail => 'database wrapper unavailable' }
        unless $db && eval { $db->can('connect_isolated_handle') };

    my ($dbh, $db_error) = $db->connect_isolated_handle;
    return { ok => 0, error => 'isolated_db', detail => ($db_error || 'connection failed') }
        unless $dbh;

    my $value;
    my $ok = eval {
        my $repo = Mediabot::RSS::Repository->new(dbh => $dbh);
        my $poller = Mediabot::RSS::Poller->new(repo => $repo, pacing => $self->{pacing});
        my $res = $poller->poll_feed($feed);

        $value = {
            %$res,
            id_rss_feed => 0 + $feed->{id_rss_feed},
            channel     => $feed->{channel},
            label       => $feed->{label},
            announcements => [],
            shorturl_events => [],
        };

        if ($res->{ok} && ref($res->{pending}) eq 'ARRAY' && @{ $res->{pending} }) {
            my $shorten = make_bot_shortener(
                bot         => $bot,
                on_event    => sub {
                    my ($event) = @_;
                    return unless ref($event) eq 'HASH';
                    push @{ $value->{shorturl_events} }, $event
                        if @{ $value->{shorturl_events} } < 8;
                },
            );
            my $policy = $self->{pacing}->status($feed->{channel});
            for my $item (@{ $res->{pending} }) {
                next unless ref($item) eq 'HASH';
                next unless defined($item->{item_key}) && $item->{item_key} =~ /^[0-9a-f]{64}$/i;
                my $url = $item->{url} // '';
                my $display_url = length($url) ? $shorten->($url) : '';
                my $line = format_rss_announcement(
                    label => $feed->{label},
                    title => $item->{title},
                    url   => $display_url,
                    max_bytes => $policy->{active} ? 400 : undef,
                );
                next unless defined($line) && length($line);
                push @{ $value->{announcements} }, {
                    item_key => lc($item->{item_key}),
                    line     => $line,
                };
            }
        }
        1;
    };

    unless ($ok) {
        my $err = $@ || 'RSS worker exception';
        $err =~ s/[\r\n\0]+/ /g;
        $value = { ok => 0, error => 'worker_poll', detail => substr($err, 0, 240),
                   id_rss_feed => 0 + $feed->{id_rss_feed}, channel => $feed->{channel},
                   label => $feed->{label}, announcements => [] };
    }

    eval { $dbh->disconnect };
    return $value;
}

sub _start_feed_worker {
    my ($self, $feed) = @_;
    my $id = 0 + $feed->{id_rss_feed};
    return 0 if $self->{inflight}{$id} || $self->{poll_errors}{$id};

    my $ticket = {};
    $self->{inflight}{$id} = $ticket;
    $self->{inflight_channels}{$id} = lc($feed->{channel} // "");
    my $completed = 0;
    my $complete = sub {
        my ($result) = @_;
        return if $completed++;
        my $current = $self->{inflight}{$id};
        return unless ref($current) && refaddr($current) == refaddr($ticket);
        # Release this attempt before invoking code that can start its successor.
        delete $self->{inflight}{$id};
        delete $self->{inflight_channels}{$id};
        delete $self->{workers}{$id};
        # Do not release capacity until the original worker actually finishes.
        return if $ticket->{retired};
        # No network attempt was made. Keep the feed due and any prepared
        # candidate intact, without recording an upstream failure.
        return if ref($result) eq 'HASH' && ($result->{error} // '') eq 'worker_busy';
        my $handled = eval {
            local $self->{dispatching} = 1;
            $self->_worker_done($feed, $result, $ticket);
            1;
        };
        $self->_log(1, "rss_poll_dispatch: completion failed feed=$id") unless $handled;
        my $drained = eval { $self->_drain_ready_channels; 1 };
        $self->_log(1, "rss_poll_dispatch: output drain failed feed=$id") unless $drained;
    };
    my $worker_class = $self->{worker_class};
    unless (defined($worker_class) && !ref($worker_class)
        && eval { $worker_class->can('start') }) {
        $complete->({ok => 0, error => 'worker_launch', detail => 'RSS worker class is unavailable'});
        return 0;
    }

    my $worker;
    my $launched = eval { $worker = $worker_class->start(
        loop       => $self->{loop},
        workload   => 'rss_poll',
        label      => "rss poll $id",
        timeout    => $self->{worker_timeout},
        max_output => 256 * 1024,
        child      => sub { $self->_child_poll($feed) },
        on_done    => $complete,
    ); 1 };

    unless ($launched && $worker) {
        # A native setup failure may already have completed inline. The same
        # terminal callback contains exceptions/refusals without double handling.
        $complete->({ok => 0, error => 'worker_launch',
            detail => $launched ? 'RSS worker launch refused' : 'RSS worker launch failed'});
        return 0;
    }

    unless ($completed) {
        $self->{workers}{$id} = $worker;
        $self->_log(3, "rss_poll_dispatch: worker started feed=$id label=$feed->{label}");
    }
    return 1;
}

sub _poll_slots_used {
    my ($self) = @_;
    return $self->inflight_count + scalar keys %{$self->{poll_errors}};
}

sub _child_poll_error {
    my ($self, $id, $stamp, $text) = @_;
    my $bot = $self->{bot};
    my $db = $bot->{db} or die "RSS database unavailable\n";
    for my $h ($bot->{dbh}, $db->{dbh}) {
        $h->{InactiveDestroy} = 1 if $h;
    }
    my ($dbh) = $db->connect_isolated_handle;
    die "RSS error connection failed\n" unless $dbh;
    my $ok = eval {
        $dbh->do('SET SESSION lock_wait_timeout=1, innodb_lock_wait_timeout=1')
            or die "session setup failed\n";
        Mediabot::RSS::Repository->new(dbh=>$dbh)->record_discovered_error($id,$stamp,$text);
    };
    eval { $dbh->disconnect };
    die "RSS error write unconfirmed\n" unless $ok;
    return {id=>$id};
}

sub _pump_poll_error {
    my ($self, $id) = @_;
    my $entry = $self->{poll_errors}{$id} or return;
    return if $entry->{active};
    my $ticket = $entry->{active} = {};
    my $done = sub {
        my ($r) = @_;
        my $current = $self->{poll_errors}{$id} or return;
        return unless $current->{active} && refaddr($current->{active}) == refaddr($ticket);
        delete $current->{active};
        my $ok = ref($r) eq 'HASH' && $r->{ok} && ref($r->{value}) eq 'HASH'
            && ($r->{value}{id} // '') eq "$id";
        # Retry once on the next timer tick, never recursively on refusal.
        return if !$ok && !$current->{retried}++;
        delete $self->{poll_errors}{$id};
        $self->_log(1, "rss_poll_dispatch: error tracking unconfirmed feed=$id") unless $ok;
    };
    my $job = eval {
        $self->{worker_class}->start(
            loop=>$self->{loop}, label=>'rss_poll_error', timeout=>4,
            child=>sub { $self->_child_poll_error($id,$entry->{stamp},$entry->{text}) },
            on_done=>$done,
        );
    };
    $done->({ok=>0}) unless $job;
}

sub _queue_poll_error {
    my ($self, $feed, $text) = @_;
    my $id = $feed->{id_rss_feed};
    return if $self->{poll_errors}{$id};
    return $self->_log(1, "rss_poll_dispatch: error tracking full feed=$id")
        if $self->_poll_slots_used >= $self->{max_workers};
    $self->{poll_errors}{$id} = {stamp=>$feed->{last_poll_at}, text=>$text};
    $self->_pump_poll_error($id);
}

sub _worker_done {
    my ($self, $feed, $result, $ticket) = @_;
    my $id = 0 + $feed->{id_rss_feed};
    # A failed/empty/new-baseline poll must not leave an old prepared candidate.
    $self->_drop_feed_candidate(lc($feed->{channel} // ""), $id);

    unless (ref($result) eq 'HASH' && $result->{ok} && ref($result->{value}) eq 'HASH') {
        my $detail = ref($result) eq 'HASH'
            ? ($result->{detail} // $result->{error} // 'worker failure')
            : 'invalid worker result';
        my $code = ref($result) eq 'HASH' ? $result->{error} : undef;
        $code = 'worker_failure' unless defined($code) && !ref($code)
            && $code =~ /\A[a-z][a-z0-9_]{0,47}\z/;
        $self->_queue_poll_error($feed, "RSS worker failed ($code)");
        $self->_log(1, "rss_poll_dispatch: worker failed feed=$id: $detail");
        return 0;
    }

    my $value = $result->{value};
    unless ($value->{ok}) {
        # A worker can complete its protocol successfully without recording
        # a poll attempt (for example if its isolated DB connection failed).
        # Advance the due-feed clock in an isolated worker, without copying a
        # raw child diagnostic into the database or recording the error twice.
        unless ($value->{error_recorded}) {
            my $code = $value->{error};
            $code = 'unknown' unless defined($code) && !ref($code)
                && $code =~ /\A[a-z][a-z0-9_]{0,47}\z/;
            $self->_queue_poll_error($feed, "RSS poll failed ($code)");
        }
        my $detail = $value->{detail} // $value->{error} // 'poll failed';
        $self->_log(2, "rss_poll_dispatch: poll failed feed=$id: $detail");
        return 0;
    }

    my $shorturl_events = $value->{shorturl_events};
    $shorturl_events = [] unless ref($shorturl_events) eq 'ARRAY';
    for my $event (@$shorturl_events) {
        next unless ref($event) eq 'HASH';
        my $level = int($event->{level} // 1);
        $level = 0 if $level < 0;
        $level = 4 if $level > 4;
        $self->_log($level, format_event($event));
    }

    if ($value->{baseline}) {
        $self->_log(2, "rss_poll_dispatch: silent baseline feed=$id label=$feed->{label} inserted="
            . int($value->{inserted} || 0));
        return 1;
    }

    my $ann = $value->{announcements};
    $ann = [] unless ref($ann) eq 'ARRAY';
    if (@$ann) {
        $self->_enqueue_announcements(
            feed_id => $id,
            channel => $feed->{channel},
            label   => $feed->{label},
            items   => $ann,
            confirmed => $ticket && $ticket->{confirmed},
            id_channel => $feed->{id_channel},
            exclusion_signature => $value->{exclusion_signature},
        );
    }

    $self->_log(3, "rss_poll_dispatch: poll completed feed=$id pending=" . scalar(@$ann));
    return 1;
}

# Paced channels retain a bounded, replaceable candidate per feed, never a
# backlog of articles. Wait for this channel's current workers before choosing:
# completion speed and SQL dispatch order must not decide who gets the slot.
sub _drop_feed_candidate {
    my ($self, $ckey, $feed_id) = @_;
    my $q = $self->{outq}{$ckey} or return;
    return unless $q->{paced};
    my @keep;
    for my $item (@{$q->{items}}) {
        if ($item->{feed_id} == $feed_id) { delete $self->{queued}{$item->{qid}} }
        else { push @keep, $item }
    }
    $q->{items} = \@keep;
}
sub _channel_busy {
    my ($self, $ckey) = @_;
    return 1 if $self->{dispatching};
    return scalar grep {$_ eq $ckey} values %{$self->{inflight_channels}};
}
sub _drain_ready_channels {
    my ($self) = @_;
    for my $ckey (sort keys %{$self->{outq}}) {
        my $q = $self->{outq}{$ckey};
        next unless $q->{paced} && !$q->{timer} && !$self->_channel_busy($ckey);
        $self->_drain_channel($ckey);
    }
}
sub _enqueue_announcements {
    my ($self, %args) = @_;
    my $feed_id = $args{feed_id};
    my $channel = $args{channel};
    return 0 unless defined($feed_id) && $feed_id =~ /^\d+$/;
    return 0 unless defined($channel) && $channel =~ /^[#&!+]/;
    return 0 unless ref($args{items}) eq 'ARRAY';
    my $policy = eval { $self->{pacing}->status($channel) };
    return 0 unless $policy;
    my $paced = $policy->{active} ? 1 : 0;
    my $ckey = lc $channel;
    my $q = ($self->{outq}{$ckey} ||= {
        channel => $channel, items => [], timer => undef, draining => 0, paced => $paced,
    });
    # Changing mode discards prepared output from the old policy.
    if ($q->{paced} != $paced) {
        delete $self->{queued}{$_->{qid}} for @{$q->{items}};
        my $arm = delete $q->{arm};
        $arm->{cancelled} = 1 if $arm;
        if (my $timer = delete $q->{timer}) {
            eval { $timer->stop };
            eval { $self->{loop}->remove($timer) };
        }
        $q->{items} = []; $q->{paced} = $paced;
    }
    $self->_drop_feed_candidate($ckey, $feed_id) if $paced;
    # Keep separate budgets so a daily quota cannot stall ordinary feeds.
    # Only scan channel queues if this batch could cross the limit.
    my $room = MAX_QUEUED_PER_MODE;
    if ($self->queued_count + scalar @{$args{items}} > $room) {
        for my $other (values %{$self->{outq}}) {
            $room -= scalar @{$other->{items}} if $other->{paced} == $paced;
        }
    }
    my $added = 0;
    my $retried;
    for my $item (@{ $args{items} }) {
        next unless ref($item) eq 'HASH';
        my $key = $item->{item_key};
        my $line = $item->{line};
        next unless defined($key) && $key =~ /^[0-9a-f]{64}$/i;
        next unless defined($line) && !ref($line) && length($line);
        next if $paced && _utf8_text_bytes($line) > 400;
        my $qid = $feed_id . ':' . lc($key);
        next if $self->{queued}{$qid} || $self->{sending}{$qid};
        next if $args{confirmed} && $args{confirmed}{$qid};
        if ($self->{unconfirmed}{$qid}) {
            $self->_pump_ack unless $retried++;
            next;
        }
        last if $added >= $room;
        $self->{queued}{$qid} = 1;
        push @{ $q->{items} }, {
            qid => $qid, feed_id => 0 + $feed_id, item_key => lc($key),
            line => $line, label => ($args{label} // ''),
            id_channel => $args{id_channel}, exclusion_signature => $args{exclusion_signature},
        };
        $added++;
        last if $paced;
    }
    unless ($added || @{$q->{items}} || $q->{draining} || $q->{timer} || $q->{arm}) {
        delete $self->{outq}{$ckey};
        return 0;
    }
    $self->_drain_channel($ckey) if $added && !$q->{draining} && !$q->{timer}
        && (!$paced || !$self->_channel_busy($ckey));
    return $added;
}

sub _arm_next {
    my ($self, $ckey) = @_;
    my $q = $self->{outq}{$ckey} or return 0;
    return 0 unless @{ $q->{items} || [] };
    return 1 if $q->{timer};

    my ($owner, $queue, $loop) = ($self, $q, $self->{loop});
    weaken($owner); weaken($queue); weaken($loop);
    my $arm = $q->{arm} = {};
    my $owned = sub {
        return unless $owner && $queue && $owner->{outq}{$ckey}
            && refaddr($owner->{outq}{$ckey}) == refaddr($queue)
            && $queue->{arm} && refaddr($queue->{arm}) == refaddr($arm);
        return ($owner, $queue);
    };
    my $cleanup = sub {
        my ($timer) = @_; return unless $timer;
        eval { $timer->stop };
        eval { $loop->remove($timer) } if $loop;
    };
    my ($timer, $weak_timer);
    my $started = eval {
        $timer = IO::Async::Timer::Countdown->new(
            delay => $self->{output_delay},
            on_expire => sub {
                return if $arm->{cancelled} || $arm->{done}++;
                my ($current_owner, $current) = $owned->();
                if ($current_owner) {
                    delete $current->{arm};
                    delete $current->{timer};
                }
                $cleanup->($weak_timer);
                return unless $current_owner && $current_owner->{outq}{$ckey}
                    && refaddr($current_owner->{outq}{$ckey}) == refaddr($current)
                    && !$current->{arm} && !$current->{timer};
                $current_owner->_drain_channel($ckey);
            },
        );
        $weak_timer = $timer; weaken($weak_timer);
        if ($owned->()) {
            $q->{timer} = $timer;
            $self->{loop}->add($timer);
            $timer->start if $owned->();
        }
        1;
    };
    return 1 if $started && $owned->();
    if (!$started && $owned->()) {
        # Revoke prepared output before cleanup can reenter. Unsent articles
        # remain pending in SQL and can be prepared again by a later poll.
        $arm->{cancelled} = 1;
        delete $q->{arm}; delete $q->{timer};
        delete $self->{queued}{$_->{qid}} for @{$q->{items}};
        $q->{items} = [];
        delete $self->{outq}{$ckey};
        $cleanup->($timer);
        $self->_log(1, 'rss_poll_dispatch: output timer unavailable; unsent items remain pending');
        return 0;
    }
    # Inline expiry or cleanup may already have installed a successor.
    $cleanup->($timer);
    return 1;
}

# The child sees the fork snapshot. Only indexes, bounded counts and the decision cross
# the pipe. IRC lines, SQL handles and quota ownership stay in the parent.
sub _delivery_plan {
    my ($self,$repo,$q,$order) = @_;
    my $items = $q->{items};
    my @keep = 0 .. $#$items;
    my $report = {reads=>{}};

    if (my ($checked) = grep { defined $_->{exclusion_signature} } @$items) {
        $report->{reads}{exclusions} = 1;
        my $signature = eval {
            exclusion_signature($repo->exclusion_rules($checked->{id_channel}) // []);
        };
        $report->{failure} = 'exclusions_error' unless defined $signature;
        @keep = grep {
            my $old = $items->[$_]{exclusion_signature};
            !defined($old) || (defined($signature) && $old eq $signature)
        } @keep;
    }
    if ($q->{paced} && @keep) {
        my %index = map { $items->[$_]{feed_id} => $_ } @keep;
        my @pending = grep { exists $index{$_} } @$order;
        @keep = ();
        while (@pending && !@keep) {
            my @batch = splice @pending, 0, 100;
            ++$report->{reads}{selection};
            my $keys = eval { $repo->paced_delivery_keys($q->{channel},\@batch) };
            return {%$report,failure=>'selection_error'} unless ref($keys) eq 'HASH';
            for my $id (@batch) {
                my $candidate = $items->[$index{$id}];
                push @keep, $index{$id} if defined($keys->{$id})
                    && $keys->{$id} eq $candidate->{item_key}
                    && _utf8_text_bytes($candidate->{line}) <= 400;
            }
        }
        push @keep, @index{@pending};
    }
    $report->{reads}{enabled} = 1 if @keep;
    my $enabled = @keep ? eval { $repo->is_feed_enabled($items->[$keep[0]]{feed_id}) } : 0;
    $report->{failure} = 'enabled_error' unless defined $enabled;
    return {%$report, keep=>\@keep, enabled=>defined($enabled) ? ($enabled ? 1 : 0) : undef};
}

sub _launch_delivery {
    my ($self,$q,$order,$done) = @_;
    return $self->{worker_class}->start(
        loop=>$self->{loop}, label=>'rss_delivery', timeout=>5, on_done=>$done,
        child=>sub {
            my $bot = $self->{bot};
            my $db = $bot->{db} or die "RSS database unavailable\n";
            for my $h ($bot->{dbh}, $db->{dbh}) {
                $h->{InactiveDestroy} = 1 if $h;
            }
            my ($dbh) = eval { $db->connect_isolated_handle };
            return {failure=>'connection_error'} unless $dbh;
            my $ready = eval { $dbh->do('SET SESSION lock_wait_timeout=1') };
            my $plan = eval {
                $ready ? $self->_delivery_plan(Mediabot::RSS::Repository->new(dbh=>$dbh),$q,$order)
                       : {failure=>'connection_error'};
            };
            eval { $dbh->disconnect };
            die "RSS delivery read failed\n" unless $plan;
            return $plan;
        },
    );
}

# A local management command can complete between the SELECT and the
# callback. Force another check before using any prepared line.
sub invalidate_delivery {
    my ($self,$channel) = @_;
    my $q = $self->{outq}{lc $channel} or return;
    $q->{reading}{stale} = 1 if $q->{reading};
}

sub _valid_plan {
    my ($plan,$size) = @_;
    return 0 unless ref($plan) eq 'HASH' && ref($plan->{keep}) eq 'ARRAY'
        && @{$plan->{keep}} <= $size && exists $plan->{enabled};
    my $flag = $plan->{enabled};
    return 0 if defined($flag) && (ref($flag) || $flag !~ /\A[01]\z/);
    my %seen;
    for (@{$plan->{keep}}) {
        return 0 unless defined && !ref && /\A(?:0|[1-9][0-9]{0,2})\z/ && $_ < $size && !$seen{$_}++;
    }
    return 1;
}

sub _drain_channel {
    my ($self, $ckey) = @_;
    my $q = $self->{outq}{$ckey} or return 0;
    return 0 if $q->{draining} || $self->{bot}{irc_reconnect_in_progress};
    unless (@{$q->{items} || []}) {
        delete $self->{outq}{$ckey};
        return 0;
    }
    my $policy = eval { $self->{pacing}->status($q->{channel}) };
    return 0 if $q->{retired};
    unless ($policy) {
        $self->_log(1, "rss_poll_dispatch: pacing state unavailable; output held");
        unless ($q->{paced}) {
            delete $self->{queued}{$_->{qid}} for @{$q->{items}};
            delete $self->{outq}{$ckey};
        }
        return 0;
    }
    my $paced = $policy->{active};
    # A legacy timer may fire after pacing is enabled. Discard its volatile
    # copies in either direction and let the next poll apply the new policy.
    if ($q->{paced} != ($paced ? 1 : 0)) {
        delete $self->{queued}{$_->{qid}} for @{$q->{items}};
        delete $self->{outq}{$ckey};
        return 0;
    }
    # Keep the bounded candidate until a slot is possible. Recheck all
    # delivery rules then, without pinging the database during the wait.
    return 0 if $paced && $policy->{wait};
    return 0 if $q->{reading} || ($paced && $self->_channel_busy($ckey));
    my $binding = capture_delivery_context($self->{bot},$q->{channel});
    unless (delivery_context_current($self->{bot},$binding)) {
        delete $self->{queued}{$_->{qid}} for @{$q->{items}};
        delete $self->{outq}{$ckey};
        return 0;
    }
    my @snapshot = @{$q->{items}};
    my $order;
    if ($paced) {
        $order = eval { $self->{pacing}->rotation_order($q->{channel},
            [map { $_->{feed_id} } @snapshot]) };
        return 0 unless ref($order) eq 'ARRAY' && @$order == @snapshot;
    }
    my $ticket = $q->{reading} = {};
    my $done = sub {
        my ($result) = @_;
        return unless $q->{reading} && $q->{reading} == $ticket;
        delete $q->{reading};
        my $plan = ref($result) eq 'HASH' && $result->{ok} ? $result->{value} : undef;
        # Account for actual work even if its owner has since retired.
        # The ticket above consumes duplicate callbacks before any metrics.
        my $metrics = $self->{bot}{metrics};
        my $record = sub {
            my ($outcome) = @_;
            eval { $metrics->inc('mediabot_rss_delivery_results_total',{result=>$outcome}) } if $metrics;
        };
        if ($metrics && ref($plan) eq 'HASH' && ref($plan->{reads}) eq 'HASH') {
            for my $stage (qw(exclusions selection enabled)) {
                my $n = $plan->{reads}{$stage};
                next unless defined($n) && !ref($n) && $n =~ /\A(?:[1-9]|10)\z/;
                next if $stage ne 'selection' && $n > 1;
                eval { $metrics->add('mediabot_rss_delivery_reads_total',$n,{stage=>$stage}) };
            }
        }
        return $record->('stale') if $q->{retired} || !$self->{outq}{$ckey} || $self->{outq}{$ckey} != $q;
        my $current = eval { $self->{pacing}->status($q->{channel}) };
        if (!$current || !!$current->{active} != $q->{paced}
            || !delivery_context_current($self->{bot},$binding) || $self->{bot}{irc_reconnect_in_progress}) {
            delete $self->{queued}{$_->{qid}} for @{$q->{items}};
            delete $self->{outq}{$ckey};
            return $record->('stale');
        }
        if ($ticket->{stale} || $q->{paced} != $paced || @snapshot != @{$q->{items}}
            || grep { $snapshot[$_] != $q->{items}[$_] } 0..$#snapshot) {
            $self->_arm_next($ckey) unless $q->{paced};
            return $record->('stale');
        }
        return $record->('deferred') if $paced && ($current->{wait} || $self->_channel_busy($ckey));
        my $failure = ref($plan) eq 'HASH' ? ($plan->{failure} // '') : '';
        unless (_valid_plan($plan,scalar @snapshot)) {
            $self->_log(1,'rss_poll_dispatch: delivery read failed; output held');
            unless ($paced) {
                delete $self->{queued}{$_->{qid}} for @{$q->{items}};
                delete $self->{outq}{$ckey};
            }
            return $record->($failure eq 'connection_error' ? 'connection_error'
                : $failure eq 'selection_error' ? 'selection_error' : 'worker_error');
        }
        $record->($failure eq 'exclusions_error' ? 'exclusions_error'
            : !defined($plan->{enabled}) ? 'enabled_error'
            : !@{$plan->{keep}} ? 'empty' : $plan->{enabled} ? 'eligible' : 'disabled');
        my %keep = map { $_=>1 } @{$plan->{keep}};
        for my $i (0..$#snapshot) {
            delete $self->{queued}{$snapshot[$i]{qid}} unless $keep{$i};
        }
        $q->{items} = [@snapshot[@{$plan->{keep}}]];
        $self->_deliver_checked($ckey,$q,$paced,$plan->{enabled});
    };
    my $worker = eval { $self->_launch_delivery($q,$order,$done) };
    $done->({ok=>0}) unless $worker;
    return $worker ? 1 : 0;
}

sub _deliver_checked {
    my ($self,$ckey,$q,$paced,$enabled) = @_;
    my $item = shift @{ $q->{items} || [] };
    unless ($item) {
        delete $self->{outq}{$ckey};
        return 0;
    }
    $q->{draining} = 1;
    delete $self->{queued}{ $item->{qid} };
    return 0 if $q->{retired};
    if (!defined $enabled) {
        # A failed read is not a disabled feed. The paced scheduler can retry
        # this candidate. Legacy delivery reloads pending items from SQL.
        $self->_log(1, "rss_poll_dispatch: feed status unavailable feed=$item->{feed_id}");
        if ($paced) {
            unshift @{$q->{items}}, $item;
            $self->{queued}{$item->{qid}} = 1;
            $q->{draining} = 0;
            return 0;
        }
    }
    elsif ($enabled && $self->{unconfirmed}{$item->{qid}}) {
        $self->_pump_ack;
    }
    elsif ($enabled) {
        # Reserve space before consuming quota or calling a reentrant sender.
        # Never evict an accepted receipt to make room for an unsent article.
        if (@{$self->{ack_order}} + keys(%{$self->{sending}}) >= MAX_RECEIPTS) {
            unshift @{$q->{items}}, $item;
            $self->{queued}{$item->{qid}} = 1;
            $q->{draining} = 0;
            $self->_arm_next($ckey) unless $paced;
            return 0;
        }
        local $self->{sending}{$item->{qid}} = 1;
        my $allowed = !$paced;
        if ($paced) {
            my $slot = eval { $self->{pacing}->reserve($q->{channel}, feed_id => $item->{feed_id}) };
            $allowed = $slot && $slot->{allowed};
        }
        # SQL is the retry queue. Acceptance into AntiFlood's volatile queue
        # would otherwise mark an article announced before any send.
        my $accepted = eval {
            $allowed && $self->{bot}{irc}->is_connected && !$q->{retired}
                ? Mediabot::Helpers::botPrivmsg($self->{bot}, $q->{channel}, $item->{line},
                    {no_defer => 1})
                : 0
        };
        if ($accepted) {
            $self->{unconfirmed}{$item->{qid}} = $ckey;
            push @{$self->{ack_order}}, $item->{qid};
            $self->_pump_ack;
        }
        else {
            $self->_log(2, "rss_poll_dispatch: output rejected; item remains pending feed=$item->{feed_id} key=$item->{item_key}");
            if ($paced && !$q->{retired}) {
                push @{$q->{items}}, $item;
                $self->{queued}{$item->{qid}} = 1;
            }
        }
    }
    else {
        $self->_log(3, "rss_poll_dispatch: dropped queued item for deleted/disabled feed=$item->{feed_id}");
    }
    return 0 if $q->{retired};
    $q->{draining} = 0;
    if (@{ $q->{items} || [] }) {
        # Only the scheduler may reconsider paced candidates. No per-item timer
        # or deferred AntiFlood output can bypass the shared gap / daily quota.
        $self->_arm_next($ckey) unless $paced;
    }
    else {
        delete $self->{outq}{$ckey};
    }
    return 1;
}

1;
