use strict;
use warnings;
use Test::More;
use IO::Select ();
use Scalar::Util qw(weaken refaddr);
use lib '.', 't/lib';
our @SIGNALS;
our %OWNED;
use Errno qw(EINTR EPIPE);
our $worker_write;
BEGIN {
    *CORE::GLOBAL::syswrite=sub (*$;$$) {
        return $worker_write->(@_) if $worker_write && caller eq 'Mediabot::CommandAsync';
        return CORE::syswrite($_[0],$_[1],$_[2],$_[3]) if @_ == 4;
        return CORE::syswrite($_[0],$_[1],$_[2]) if @_ == 3;
        return CORE::syswrite($_[0],$_[1]);
    };
    *CORE::GLOBAL::kill=sub {
        if ($_[0] eq 'TERM' || $_[0] eq 'KILL') {
            push @main::SIGNALS, [@_];
            return CORE::kill($_[0],@_[1..$#_]) if $main::OWNED{$_[1]};
            return 1; # Never deliver a signal to an already-reaped test PID.
        }
        return CORE::kill($_[0],@_[1..$#_]);
    };
}
use Mediabot::CommandAsync;
use MB840AsyncFixture qw(fixture pump record_output);
no warnings qw(redefine once);
local *Mediabot::Helpers::botPrivmsg=\&record_output;
local *Mediabot::Helpers::botNotice=\&record_output;
local *Mediabot::Helpers::botAction=\&record_output;

{
    my ($bot,$ctx,$loop)=fixture();
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {Mediabot::Helpers::botPrivmsg($bot,'#test','done')});
    my @resources=grep {$_->isa('IO::Async::Stream') || $_->isa('IO::Async::Timer::Countdown')} $loop->notifiers;
    weaken($_) for @resources;
    ok(pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}}),'ordinary real worker completes');
    $loop->loop_once(0);
    is_deeply($bot->{out},[['#test','done']],'ordinary process/EOF barrier still delivers output');
    is(scalar(grep {defined} @resources),0,'completed worker releases its stream and timeout timer objects');
    my $weak_bot=$bot;weaken($weak_bot);undef $bot;
    ok(!defined($weak_bot),'completed callback graph does not retain the bot');
}

for my $mode (qw(current replaced)) {
    my ($bot,$ctx,$loop)=fixture();
    my $reaped=0;
    my $watch=IO::Async::Loop->can('watch_process');
    local *IO::Async::Loop::watch_process=sub {
        my ($l,$pid,$cb)=@_;
        return $watch->($l,$pid,sub {$reaped=1;$cb->(@_)});
    };
    local $Mediabot::CommandAsync::TIMEOUT_S=3600;
    local $Mediabot::CommandAsync::KILL_AFTER_S=3600;
    @SIGNALS=();
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {Mediabot::Helpers::botPrivmsg($bot,'#test','withheld EOF')});
    my ($pid)=map {$_->{pid}} values %{$bot->{_cmd_async_jobs}};
    my ($stream)=grep {$_->isa('IO::Async::Stream')} $loop->notifiers;
    my ($deadline)=grep {$_->isa('IO::Async::Timer::Countdown')} $loop->notifiers;
    # Withhold pipe delivery while retaining actual fork/watch_process events.
    # This models a missing EOF without leaving a background descendant.
    $loop->remove($stream);
    ok(pump($loop,sub {$reaped}),'actual child is reaped while pipe completion is withheld');
    $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC') if $mode eq 'replaced';
    is(scalar(keys %{$bot->{_cmd_async_jobs}}),1,'barrier waits for pipe completion before its deadline');
    $deadline->invoke_event('on_expire');
    my ($backstop)=grep {$_->isa('IO::Async::Timer::Countdown') && refaddr($_)!=refaddr($deadline)} $loop->notifiers;
    ok($backstop,'timeout arms its bounded escalation/backstop');
    $deadline->invoke_event('on_expire');
    is(scalar(grep {$_->isa('IO::Async::Timer::Countdown')} $loop->notifiers),2,'duplicate deadline cannot arm another backstop');
    $backstop->invoke_event('on_expire') if $backstop;
    is(scalar(keys %{$bot->{_cmd_async_jobs}}),0,'timeout finalizes even without an EOF callback');
    is(Mediabot::CommandAsync::async_stats_snapshot($bot)->{timeouts},1,'timeout is counted exactly once');
    is(scalar @{$bot->{out}},$mode eq 'current'?1:0,"$mode: timeout notice respects its captured connection");
    is(scalar(grep {$_->[1]==$pid} @SIGNALS),0,'an already reaped PID receives neither TERM nor KILL');
    my $before=scalar @{$bot->{out}};
    $deadline->invoke_event('on_expire');$backstop->invoke_event('on_expire') if $backstop;
    is(scalar @{$bot->{out}},$before,'retained deadline/backstop callbacks cannot report twice');
    is(scalar(grep {$_->[1]==$pid} @SIGNALS),0,'retained callbacks cannot signal the old PID');
    # Baseline cleanup for the intentionally withheld notifier, even on FAIL.
    if (keys %{$bot->{_cmd_async_jobs}}) {
        $loop->add($stream) unless $stream->loop;
        pump($loop,sub {!keys %{$bot->{_cmd_async_jobs}}});
    }
    eval {$stream->close_now};
    eval {$loop->remove($stream)};
    for my $timer (grep {$_->isa('IO::Async::Timer::Countdown')} $loop->notifiers) {
        $timer->stop;$loop->remove($timer);
    }
}

for my $mode (qw(normal constructor start)) {
    my ($bot,$ctx,$loop)=fixture();
    my $reaped=0;
    my $watch=IO::Async::Loop->can('watch_process');
    local *IO::Async::Loop::watch_process=sub {
        my ($l,$pid,$cb)=@_;
        return $watch->($l,$pid,sub {$reaped=1;delete $OWNED{$pid};$cb->(@_)});
    };
    local $Mediabot::CommandAsync::TIMEOUT_S=3600;
    local $Mediabot::CommandAsync::KILL_AFTER_S=3600;
    pipe(my $gate_read,my $gate_write) or die $!;
    @SIGNALS=();
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        my $byte;sysread($gate_read,$byte,1);
    });
    my ($pid)=map {$_->{pid}} values %{$bot->{_cmd_async_jobs}};
    $OWNED{$pid}=1;
    close $gate_read;
    my ($deadline)=grep {$_->isa('IO::Async::Timer::Countdown')} $loop->notifiers;
    my $backstop;
    if ($mode eq 'normal') {
        $deadline->invoke_event('on_expire');
        ($backstop)=grep {$_->isa('IO::Async::Timer::Countdown') && refaddr($_)!=refaddr($deadline)} $loop->notifiers;
        $backstop->invoke_event('on_expire');
    }
    else {
        my $method=$mode eq 'constructor' ? 'new' : 'start';
        my $failed=0;
        {
            no strict 'refs';
            local *{"IO::Async::Timer::Countdown::$method"}=sub {
                ++$failed;
                $backstop=$_[0] if $mode eq 'start';
                die "cannot arm timeout escalation\n";
            };
            ok(eval { $deadline->invoke_event('on_expire'); 1 },"$mode: timer error contained");
        }
        is($failed,1,"$mode: injected timer failure reached");
        is(scalar(grep {$_->isa('IO::Async::Timer::Countdown')} $loop->notifiers),0,
            "$mode: no timer left attached");
    }
    is(scalar keys %{$bot->{_cmd_async_jobs}},0,'live-child deadline also releases its job slot');
    is(Mediabot::CommandAsync::async_stats_snapshot($bot)->{timeouts},1,'live-child timeout counted once');
    ok(pump($loop,sub {$reaped}),'real watch_process still reaps the terminated owned child');
    close $gate_write;
    is_deeply([map {$_->[0]} grep {$_->[1]==$pid} @SIGNALS],['TERM','KILL'],
        'live owned child receives the normal TERM/KILL escalation');
    my $before=scalar @SIGNALS;
    $deadline->invoke_event('on_expire');
    $backstop->invoke_event('on_expire') if $backstop;
    is(scalar @SIGNALS,$before,'retained callbacks are inert after live-child finalization');
    is(scalar @{$bot->{out}},1,'late reap cannot duplicate its timeout notice');
}
# A child may have run the command before watch_process throws.
for my $mode (qw(current replaced)) {
    my ($bot,$ctx,$loop)=fixture();
    my ($pid,$late,$ran);
    my $parent=$$;
    my $replays=0;
    pipe(my $reader,my $writer) or die $!;
    local *IO::Async::Loop::watch_process=sub {
        (undef,$pid,$late)=@_;
        $OWNED{$pid}=1;
        $ran=IO::Select->new($reader)->can_read(2) && sysread($reader,my $byte,1);
        $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC') if $mode eq 'replaced';
        die "watch registration failed\n";
    };
    ok(Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        if ($$==$parent) { ++$replays; return }
        syswrite($writer,'x');
        select undef,undef,undef,0.5;
    }),"$mode: failed registration is handled");
    close $reader; close $writer;
    ok($ran,"$mode: child already entered command");
    is($replays,0,"$mode: parent never repeats command");
    is(Mediabot::CommandAsync::async_stats_snapshot($bot)->{fallback_sync},0,
        "$mode: no synchronous fallback after fork");
    is(scalar keys %{$bot->{_cmd_async_jobs}},0,"$mode: channel slot released");
    ok(pump($loop,sub { $pid && !CORE::kill(0,$pid) }),"$mode: failed worker reaped");
    delete $OWNED{$pid};
    $late->() if $late;
    is(scalar @{$bot->{out}},$mode eq 'current'?1:0,"$mode: at most one notice on original connection");
}
{
    my ($bot,$ctx,$loop)=fixture();
    my ($reaped,$replays)=(0,0);
    my $watch=IO::Async::Loop->can('watch_process');
    local *IO::Async::Loop::watch_process=sub {
        my ($l,$pid,$cb)=@_;
        $OWNED{$pid}=1;
        return $watch->($l,$pid,sub {delete $OWNED{$pid}; $reaped=1; $cb->(@_)});
    };
    {
        local *IO::Async::Stream::new=sub { die "stream setup failed\n" };
        ok(Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub { ++$replays }),
            'stream setup failure after registration is handled');
    }
    ok(pump($loop,sub {$reaped}),'registered watcher retains responsibility for child exit');
    is($replays,0,'stream failure cannot replay the command in the parent');
    is(scalar @{$bot->{out}},1,'late watcher does not repeat the error notice');
    is(scalar keys %{$bot->{_cmd_async_jobs}},0,'stream failure releases the slot');
}
# A read error is terminal even when the bytes already look like valid JSON.
for my $mode (qw(live reaped replaced)) {
    my ($bot,$ctx,$loop)=fixture();
    my $reaped=0;
    my $watch=IO::Async::Loop->can('watch_process');
    local *IO::Async::Loop::watch_process=sub {
        my ($l,$pid,$cb)=@_;
        return $watch->($l,$pid,sub {$reaped=1;delete $OWNED{$pid};$cb->(@_)});
    };
    @SIGNALS=();
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        select undef,undef,undef,1 if $mode eq 'live';
    });
    my ($pid)=map {$_->{pid}} values %{$bot->{_cmd_async_jobs}};
    $OWNED{$pid}=1;
    my ($stream)=grep {$_->isa('IO::Async::Stream')} $loop->notifiers;
    my ($deadline)=grep {$_->isa('IO::Async::Timer::Countdown')} $loop->notifiers;
    if ($mode ne 'live') {
        $loop->remove($stream);
        ok(pump($loop,sub {$reaped}),"$mode: withhold result until after reap");
    }
    $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC') if $mode eq 'replaced';
    my $data='{"ok":1,"intents":[["privmsg","#test","discard me"]]}';
    $stream->invoke_event('on_read',\$data,0);
    $stream->invoke_event('on_read_error',5);
    is(scalar keys %{$bot->{_cmd_async_jobs}},0,"$mode: read error frees slot immediately");
    $stream->invoke_event('on_read_error',5);
    $stream->invoke_event('on_read_eof');
    $deadline->invoke_event('on_expire');
    ok(pump($loop,sub {$reaped}),"$mode: process watcher owns reap");
    is_deeply([map {$_->[0]} grep {$_->[1]==$pid} @SIGNALS],
        $mode eq 'live'?['KILL']:[],"$mode: signal only a live worker once");
    is_deeply($bot->{out},$mode eq 'replaced'?[]:[['Caller','stats: could not read worker result.']],
        "$mode: one private failure notice only on original connection");
    my $stats=Mediabot::CommandAsync::async_stats_snapshot($bot);
    is($stats->{completed},0,"$mode: corrupt result never delivered");
    is($stats->{timeouts},0,"$mode: read failure is not a timeout");
}

# Feed the parent directly after reap so malformed frames bypass the child encoder.
{
    my $valid='{"ok":1,"intents":[["privmsg","#test","accepted"]]}';
    my $exact=$valid . (' ' x ($Mediabot::CommandAsync::MAX_PAYLOAD-length($valid)));
    for my $case (
        ['exact limit',$exact],
        ['one byte over',$exact,' '],
        ['valid prefix followed by garbage',$exact,' ' x 1024,'x'],
        ['broken JSON','{"ok":1'],
        ['non-object','[]'],
        ['missing intents','{"ok":1}'],
        ['wrong flag','{"ok":"yes","intents":[]}'],
        ['bad truncation flag','{"ok":1,"intents":[],"truncated":"yes"}'],
        ['wrong container','{"ok":1,"intents":{}}'],
        ['bad second entry','{"ok":1,"intents":[["privmsg","#test","partial"],42]}'],
        ['nested value','{"ok":1,"intents":[["notice","Caller",{}]]}'],
        ['unknown kind','{"ok":1,"intents":[["other","Caller","bad"]]}'],
        ['bad log','{"ok":1,"intents":[],"wlogs":[[3,"partial log"],{}]}'],
        ['too many replies',JSON::PP::encode_json({ok=>1,intents=>[
            map {['privmsg','#test','line']} 1..($Mediabot::CommandAsync::MAX_INTENTS+1)]})],
    ) {
        my ($name,@chunks)=@$case;
        my ($bot,$ctx,$loop)=fixture();
        my $reaped=0;
        my $watch=IO::Async::Loop->can('watch_process');
        local *IO::Async::Loop::watch_process=sub {
            my ($l,$pid,$cb)=@_;
            return $watch->($l,$pid,sub {$reaped=1;$cb->(@_)});
        };
        Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {});
        my ($stream)=grep {$_->isa('IO::Async::Stream')} $loop->notifiers;
        $loop->remove($stream);
        ok(pump($loop,sub {$reaped}),"$name: child reaped");
        ok(eval {
            $stream->invoke_event('on_read',\$_,0) for @chunks;
            $stream->invoke_event('on_read_eof');
            $stream->invoke_event('on_read_eof');
            1;
        },"$name: no exception escapes the callback");
        my $valid_frame=$name eq 'exact limit';
        is_deeply($bot->{out},$valid_frame ? [['#test','accepted']] :
            [['Caller','stats: invalid worker result.']],"$name: atomic delivery");
        is(Mediabot::CommandAsync::async_stats_snapshot($bot)->{completed},
            $valid_frame?1:0,"$name: only valid results count");
        is(scalar keys %{$bot->{_cmd_async_jobs}},0,"$name: slot released");
        ok(!grep(/partial log/,@{$bot->{logger}{lines}}),"$name: no partial logs");
    }
}

# Hold both notifications until the real child has written a valid result
# and exited. Exercise both orders without relying on scheduler timing.
{
    require POSIX;
    require IO::Async::Stream;
    my $parent=$$;
    my $exit=\&POSIX::_exit;
    my $new=IO::Async::Stream->can('new');
    my $watch=IO::Async::Loop->can('watch_process');
    for my $mode (qw(clean nonzero signal replaced)) {
        for my $order (qw(eof_first reap_first)) {
            my ($bot,$ctx,$loop)=fixture();
            my ($eof,$reap,$status);
            my $case="$mode $order";
            {
                local *POSIX::_exit=sub {
                    return $exit->(@_) if $$ == $parent;
                    CORE::kill('KILL',$$) if $mode eq 'signal';
                    $exit->($mode eq 'clean' ? 0 : 7);
                };
                local *IO::Async::Stream::new=sub {
                    my ($class,%args)=@_;
                    my $cb=$args{on_read_eof};
                    $args{on_read_eof}=sub { $eof=$cb };
                    return $new->($class,%args);
                };
                local *IO::Async::Loop::watch_process=sub {
                    my ($l,$pid,$cb)=@_;
                    return $watch->($l,$pid,sub {
                        $status=$_[1];
                        $reap=sub { $cb->($pid,$status) };
                    });
                };
                Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
                    $bot->{logger}->log(3,'worker marker');
                    Mediabot::Helpers::botPrivmsg($bot,'#test','result');
                });
            }
            ok(pump($loop,sub {$eof && $reap}),"$case: both notifications received") or next;
            is($status,$mode eq 'clean'?0:$mode eq 'signal'?9:7<<8,"$case: raw wait status");
            my ($first,$last)=$order eq 'eof_first'?($eof,$reap):($reap,$eof);
            $first->();
            is(scalar @{$bot->{out}},0,"$case: first event cannot publish");
            $bot->{irc}=bless({connected=>1},'MB840AsyncFixture::IRC') if $mode eq 'replaced';
            $last->();
            $first->(); $last->();
            my $clean=$mode eq 'clean';
            is_deeply($bot->{out},$clean ? [['#test','result']] : $mode eq 'replaced' ? [] :
                [['Caller','stats: worker exited abnormally.']],"$case: exactly one outcome on original connection");
            is(scalar(grep {/worker marker/} @{$bot->{logger}{lines}}),$clean?1:0,"$case: logs require clean exit");
            is(Mediabot::CommandAsync::async_stats_snapshot($bot)->{completed},$clean?1:0,"$case: completion accounting");
            is(scalar keys %{$bot->{_cmd_async_jobs}},0,"$case: channel released");
        }
    }
}

# Exercise the real child write loop, including a failure after a short write.
for my $mode (qw(interrupted short zero broken partial closed)) {
    my ($bot,$ctx,$loop)=fixture();
    my $watch=IO::Async::Loop->can('watch_process');
    my $status;
    local *IO::Async::Loop::watch_process=sub {
        my ($l,$pid,$cb)=@_;
        return $watch->($l,$pid,sub { $status=$_[1]; $cb->(@_) });
    };
    my $calls=0;
    local $worker_write=sub {
        my ($fh,$payload,$length,$offset)=@_;
        ++$calls;
        if ($mode eq 'interrupted' && $calls==1) { $!=EINTR; return undef }
        return 0 if $mode eq 'zero' && $calls==1;
        if (($mode eq 'broken' && $calls==1) || ($mode eq 'partial' && $calls==2)) {
            $!=EPIPE;
            return undef;
        }
        $length=7 if ($mode eq 'short' || $mode eq 'partial') && $length>7;
        my $written=CORE::syswrite($fh,$payload,$length,$offset);
        close $fh if $mode eq 'closed';
        return $written;
    };
    Mediabot::CommandAsync::run_ctx_async($bot,$ctx,'stats',sub {
        Mediabot::Helpers::botPrivmsg($bot,'#test','complete message');
    });
    ok(pump($loop,sub {defined($status) && !keys %{$bot->{_cmd_async_jobs}}}),
        "$mode: child reaped and slot released");
    my $sent=$mode eq 'interrupted' || $mode eq 'short';
    is($status,$sent?0:1<<8,"$mode: child reports transmission outcome");
    is_deeply($bot->{out},$sent ? [['#test','complete message']] :
        [['Caller','stats: worker exited abnormally.']],"$mode: one outcome with no partial output");
    my $stats=Mediabot::CommandAsync::async_stats_snapshot($bot);
    is($stats->{completed},$sent?1:0,"$mode: only complete writes count");
    is($stats->{timeouts},0,"$mode: no timeout");
}
done_testing;
