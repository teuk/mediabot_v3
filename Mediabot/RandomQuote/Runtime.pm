package Mediabot::RandomQuote::Runtime;
use strict;
use warnings;
use Mediabot::IRC::TextBudget qw(_utf8_text_bytes);
use utf8;
use Scalar::Util qw(refaddr);
use Mediabot::AsyncWorker;
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::Helpers ();
use Mediabot::Plugin::QuoteServiceV3;
use Mediabot::RandomQuote::State;

sub new {
    my ($class,%args)=@_;
    my $bot=$args{bot} or die 'RandomQuote bot required';
    return bless {bot=>$bot,loop=>$args{loop} || $bot->{loop},
        state=>$args{state} || Mediabot::RandomQuote::State->new(bot=>$bot),
        worker_class=>$args{worker_class} || 'Mediabot::AsyncWorker',
        inflight=>{},workers=>{}},$class;
}
sub default_interval {
    my ($self)=@_;my $value=eval {$self->{bot}{conf}->get('main.RANDOM_QUOTE')};
    return defined($value) && !ref($value) && "$value" =~ /\A[0-9]{1,6}\z/
        && $value>=900 && $value<=604800 ? 0+$value : 10800;
}
sub diagnostic_status { return $_[0]->{state}->observe($_[1], $_[0]->default_interval) }
sub _log {
    my ($self,$text)=@_;$text =~ s/[\r\n\0]+/ /g;
    eval {$self->{bot}{logger}->log(1,'RandomQuote: '.substr($text,0,240))};
}
sub _dbh {
    my ($self)=@_;
    my $dbh=Mediabot::Helpers::current_dbh($self->{bot}) or die 'database unavailable';
    return $dbh;
}
sub _rows {
    my ($self,$sql,@bind)=@_;
    return _read_rows($self->_dbh,$sql,@bind);
}
sub _read_rows {
    my ($dbh,$sql,@bind)=@_;my $sth=$dbh->prepare($sql) or die 'database prepare failed';
    my @rows;my $ok=eval {
        $sth->execute(@bind) or die 'database execute failed';
        while (my $row=$sth->fetchrow_hashref) {
            push @rows,{%$row};die 'channel result bound exceeded' if @rows>1000;
        }
        die 'database fetch failed' if $sth->err;
        1;
    };
    my $err=$@;eval {$sth->finish};die $err unless $ok;return \@rows;
}
sub channel_status {
    my ($self,$channel)=@_;
    Mediabot::RandomQuote::State::_channel($channel);
    my $rows=$self->_rows(q{SELECT c.name,
        CASE WHEN EXISTS (SELECT 1 FROM CHANNEL_SET cs JOIN CHANSET_LIST cl
            ON cl.id_chanset_list=cs.id_chanset_list
            WHERE cs.id_channel=c.id_channel AND cl.chanset='RandomQuote') THEN 1 ELSE 0 END AS enabled,
        (SELECT COUNT(*) FROM QUOTES q WHERE q.id_channel=c.id_channel) AS quotes
        FROM CHANNEL c WHERE c.name=?},$channel);
    return $rows->[0];
}
sub _joined {
    my ($self,$channel)=@_;my $bot=$self->{bot};
    return undef unless $bot->{_start_time} && eval {$bot->{irc}->is_connected};
    my $snapshot=eval {$bot->{wit_runtime_state}->snapshot($channel)};
    return undef unless $snapshot && $snapshot->{runtime_active}
        && $snapshot->{irc_connected} && $snapshot->{channel_joined};
    return $snapshot->{current_generation};
}
sub _enabled {
    my ($self,$channel)=@_;
    my $rows=$self->_rows(q{SELECT c.name FROM CHANNEL c
        JOIN CHANNEL_SET cs ON cs.id_channel=c.id_channel
        JOIN CHANSET_LIST cl ON cl.id_chanset_list=cs.id_chanset_list
        WHERE c.name=? AND cl.chanset='RandomQuote'},$channel);
    return @$rows ? 1 : 0;
}
# The fork sees the membership generation at submission. A PART/rejoin
# during the SELECT must not move the successor's schedule forward.
sub _discover {
    my ($self) = @_;
    my $dbh = $self->_child_dbh or die "discovery connection failed\n";
    my $rows = eval {
        if ($dbh->{Driver}{Name} eq 'MariaDB') {
            $dbh->do('SET SESSION lock_wait_timeout=1') or die "session setup failed\n";
        }
        _read_rows($dbh, q{SELECT DISTINCT c.name FROM CHANNEL c
            JOIN CHANNEL_SET cs ON cs.id_channel=c.id_channel
            JOIN CHANSET_LIST cl ON cl.id_chanset_list=cs.id_chanset_list
            WHERE cl.chanset='RandomQuote' ORDER BY c.name LIMIT 1001});
    };
    eval { $dbh->disconnect };
    die "channel discovery failed\n" unless $rows;
    my @joined;
    for my $row (@$rows) {
        my $channel = $row->{name};
        next unless eval { Mediabot::RandomQuote::State::_channel($channel) };
        my $generation = eval { $self->{bot}{wit_runtime_state}->capture_generation($channel) };
        push @joined, [$channel, $generation] if defined $generation;
    }
    return \@joined;
}

sub tick {
    my ($self) = @_;
    my $bot = $self->{bot};
    return 0 if $self->{discovery} || keys(%{$self->{inflight}}) >= 2;
    return 0 unless $bot->{_start_time} && $bot->{irc} && !$bot->{irc_reconnect_in_progress};
    my $binding = capture_delivery_context($bot);
    my $state = $bot->{wit_runtime_state};
    return 0 unless $state && delivery_context_current($bot, $binding);

    my $attempt = $self->{discovery} = {};
    my %skip = map { $_ => 1 } keys %{$self->{inflight}};
    my $started = 0;
    my $finish = sub {
        my ($result) = @_;
        return unless $self->{discovery} && refaddr($self->{discovery}) == refaddr($attempt);
        delete $self->{discovery};
        my $sample = eval { $bot->{metrics} && $bot->{metrics}->begin_discovery('randomquote') };
        return if !$bot->{_start_time} || $bot->{irc_reconnect_in_progress};
        return unless delivery_context_current($bot, $binding) && $bot->{wit_runtime_state}
            && refaddr($state) == refaddr($bot->{wit_runtime_state});
        $sample->{result} = 'error' if $sample;
        my $rows = ref($result) eq 'HASH' && $result->{ok} ? $result->{value} : undef;
        unless (ref($rows) eq 'ARRAY' && @$rows <= 1000) {
            $self->_log('channel discovery unavailable, retrying next tick');
            return;
        }
        $sample->{result} = @$rows ? 'nonempty' : 'empty' if $sample;
        my $waiting;
        for my $row (@$rows) {
            last if $started >= 2 || keys(%{$self->{inflight}}) >= 2;
            next unless ref($row) eq 'ARRAY' && @$row == 2;
            my ($channel, $generation) = @$row;
            my $key = eval { Mediabot::RandomQuote::State::_channel($channel) };
            next unless $key && defined($generation) && !ref($generation) && $generation =~ /\A[1-9][0-9]*\z/;
            next if $skip{$key}++ || $self->{inflight}{$key};
            my $current = $self->_joined($channel);
            next unless defined($current) && $current == $generation;
            if (@$rows > 1) {
                my $skip_waiting = eval {
                    $waiting //= $self->{state}->waiting_filter;
                    $waiting->($key);
                };
                if ($@) {
                    $sample->{result} = 'state_error' if $sample;
                    $self->_log($@);
                    last;
                }
                next if $skip_waiting;
            }
            my $ticket = eval { $self->{state}->claim($channel, $self->default_interval) };
            if ($@) {
                $sample->{result} = 'state_error' if $sample;
                $self->_log($@);
                next;
            }
            next unless $ticket;
            if ($self->_start($channel, $generation, $ticket)) {
                ++$started;
                ++$sample->{starts} if $sample;
            }
        }
    };
    my $worker = eval {
        $self->{worker_class}->start(
            loop => $self->{loop}, label => 'randomquote_discovery', timeout => 6,
            max_output => 512 * 1024, child => sub { $self->_discover }, on_done => $finish,
        );
    };
    $finish->({ok=>0}) unless $worker;
    return $started;
}
sub _select_quote {
    my ($self,$dbh,$channel,$ticket)=@_;
    my $service=Mediabot::Plugin::QuoteServiceV3->new(dbh=>$dbh);
    my %args=(channel=>$channel);
    $args{exclude_id}=$ticket->{last_id} if $ticket->{last_id};
    my $result=$service->random(%args);
    # A channel with only one quote may repeat it; multiple quotes avoid the
    # last successfully sent id. Deleted old ids do not bias the count.
    $result=$service->random(channel=>$channel) if !$result->{record} && $args{exclude_id};
    return {ok=>1,record=>$result->{record} ? $result->{record}->as_hash : undef};
}
sub _child_dbh {
    my ($self)=@_;my $bot=$self->{bot};
    # After fork, inherited handles are for destructor protection only.
    # Never reconnect the scheduler's session from this process.
    eval {$bot->{dbh}{InactiveDestroy}=1 if $bot->{dbh}};
    eval {$bot->{db}{dbh}{InactiveDestroy}=1 if $bot->{db} && $bot->{db}{dbh}};
    my ($dbh)=eval { $bot->{db}->connect_isolated_handle };
    return $dbh;
}
sub _child {
    my ($self,$channel,$ticket)=@_;
    my $dbh=$self->_child_dbh;
    return {ok=>0,error=>'isolated database unavailable'} unless $dbh;
    my $result=eval {$self->_select_quote($dbh,$channel,$ticket)};
    eval {$dbh->disconnect};
    return $result || {ok=>0,error=>'quote selection failed'};
}
sub _start {
    my ($self,$channel,$generation,$ticket)=@_;my $key=lc $channel;
    return 0 if $self->{inflight}{$key};
    my $attempt={};$self->{inflight}{$key}=$attempt;
    my $completed=0;
    my $complete=sub {
        my ($result)=@_;return if $completed++;
        my $current=$self->{inflight}{$key};
        return unless ref($current) && refaddr($current)==refaddr($attempt);
        # A consumer may start its successor; release only this attempt first.
        delete $self->{inflight}{$key};delete $self->{workers}{$key};
        my $ok=eval {$self->_done($channel,$generation,$ticket,$result);1};
        $self->_log("quote result processing failed on $channel") unless $ok;
    };
    my $worker=eval {$self->{worker_class}->start(
        loop=>$self->{loop},label=>"RandomQuote $channel",timeout=>30,max_output=>16384,
        child=>sub{$self->_child($channel,$ticket)},on_done=>$complete)};
    unless ($worker) {
        # Native setup errors may have completed inline already.
        $complete->({ok=>0,error=>'worker_setup'});return 0;
    }
    $self->{workers}{$key}=$worker unless $completed;
    return 1;
}
sub _done {
    my ($self,$channel,$generation,$ticket,$result)=@_;
    unless (ref($result) eq 'HASH' && $result->{ok}
        && ref($result->{value}) eq 'HASH' && $result->{value}{ok}) {
        $self->_log("quote worker failed on $channel");return 0;
    }
    my $record=$result->{value}{record};return 0 unless ref($record) eq 'HASH';
    my $id=$record->{id};return 0 unless defined($id) && !ref($id) && "$id" =~ /\A[1-9][0-9]{0,14}\z/;
    my $current=$self->_joined($channel);
    return 0 unless defined($current) && $current==$generation && $self->_enabled($channel);
    my $text=$record->{text};return 0 unless defined($text) && !ref($text);
    $text =~ s/[\x00-\x1f\x7f]+/ /g;
    return 0 unless $text =~ /\S/;
    my $prefix="[id: \x02$id\x02] ";
    # truncate_utf8 appends its suffix outside the requested byte budget.
    my $budget=400-_utf8_text_bytes($prefix);
    $text=Mediabot::Helpers::truncate_utf8($text,$budget-3,'...')
        if _utf8_text_bytes($text)>$budget;
    my $line=$prefix.$text;
    return 0 unless _utf8_text_bytes($line)<=400;
    # Consume once before wire delivery. Config changes invalidate the ticket;
    # duplicate/late callbacks and restarts cannot produce a catch-up burst.
    return 0 unless $self->{state}->consume($channel,$ticket->{revision});
    my $sent=Mediabot::Helpers::botPrivmsg($self->{bot},$channel,$line,{no_defer=>1});
    $self->{state}->note_sent($channel,$ticket->{revision},$id) if $sent;
    return $sent ? 1 : 0;
}
1;
