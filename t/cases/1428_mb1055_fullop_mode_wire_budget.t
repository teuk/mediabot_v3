use strict;
use warnings;
use utf8;
use Test::More;
use Protocol::IRC ();
use Protocol::IRC::Message ();
use Mediabot::Fullop;
use Future ();
use DBI;
use Mediabot::ChannelBan ();

{
    package MB1055::NoBans;
    sub live_op_masks { return [] }
    package MB1055::IRC;
    our @ISA = ('Protocol::IRC');
    sub encoder { undef }
    sub is_connected { !$_[0]{offline} }
    sub write { push @{$_[0]{wire}}, $_[1]; 1 }
    package MB1055::Logger;
    sub log { push @{$_[0]{rows}}, [@_[1,2]]; 1 }
}
sub guard_1428 {
    my (%opts)=@_;
    my $irc=bless {wire=>[]}, 'MB1055::IRC';
    my $logger=bless {rows=>[]}, 'MB1055::Logger';
    my $guard=Mediabot::Fullop->new(
        bot=>{irc=>$irc,logger=>$logger},
        channel_ban=>bless({},'MB1055::NoBans'), channel_id_cb=>sub {10},
        enabled_cb=>sub { exists($opts{enabled}) ? $opts{enabled} : 1 },
        nicklist_cb=>sub { @{$opts{nicks}//[]} },
    );
    $guard->update_isupport('MODES='.($opts{modes}//20));
    return ($guard,$irc->{wire},$logger->{rows});
}
sub decoded_1428 {
    my ($wire)=@_;
    return [map {
        my $line=$_;
        $line=~s/\r\n\z//;
        my $m=Protocol::IRC::Message->new_from_line($line);
        [$m->command, $m->args]
    } @$wire];
}
my @warnings;
local $SIG{__WARN__}=sub {push @warnings,@_};
for my $case (
    ['long ASCII','#'.('c'x63),[map {sprintf('n%02d',$_).('a'x61)} 1..19]],
    ['ordinary nick limit','#room',[map {sprintf('n%02d',$_).('a'x27)} 1..20]],
    ['raw UTF-8','#'.("\xe7\x95\x8c"x20),[map {sprintf('n%02d',$_).("\xe7\x95\x8c"x15)} 1..23]],
) {
    my ($label,$channel,$nicks)=@$case;
    my ($g,$wire)=guard_1428(nicks=>$nicks);
    is($g->sweep_channel($channel),scalar(@$nicks),"$label: the native sweep accounts for every nickname");
    my $rows=decoded_1428($wire);
    is_deeply([map {@{$_}[3..$#$_]} @$rows],$nicks,"$label: the native transport preserves every whole nickname in order");
    ok(@$wire>1 && !grep({length($_)>512} @$wire),"$label: every serialized IRC line fits 512 octets including CRLF");
    ok(!grep({$_->[0] ne 'MODE' || $_->[1] ne $channel || $_->[2] ne '+'.('o'x(@$_-3)) || @$_-3>20} @$rows),
        "$label: one matching +o per target and the advertised mode limit are preserved");
}
{
    # Exactly 512 bytes: 9 framing + 47 channel + two (1 mode + 1 space + 226 nickname).
    my $channel='#'.('c'x46);
    my @nicks=('a'x226,'b'x226,'c'x226);
    my ($g,$wire)=guard_1428;
    is($g->sweep_channel($channel,@nicks),3,'an exact-boundary batch keeps all three targets');
    is_deeply([map {length($_)} @$wire],[512,284],'a 512-byte line is allowed and its successor starts a new batch');
    is_deeply([map {@{$_}[3..$#$_]} @{decoded_1428($wire)}],\@nicks,'boundary packing never duplicates or truncates targets');
    my ($h,$next)=guard_1428;
    $h->sweep_channel($channel.'x',@nicks);
    is_deeply([map {length($_)} @$next],[285,285,285],'one extra channel byte moves both targets out of the full batch');
    my ($j,$trailing)=guard_1428;
    $j->sweep_channel($channel,$nicks[0],':'.substr($nicks[1],1));
    is_deeply([map {length($_)} @$trailing],[284,285],
        'defensive packing also counts the native trailing-argument marker');
}
{
    my ($g,$wire)=guard_1428(modes=>3,nicks=>[qw(Alice Bob Carol Dave)]);
    is($g->sweep_channel('#open'),4,'ordinary op sweeps keep their target count');
    is_deeply($wire,["MODE #open +ooo Alice Bob Carol\r\n","MODE #open +o Dave\r\n"],
        'short-name batching stays byte-for-byte identical and still follows MODES=3');
    is($g->handle_join('#open','Eve'),1,'a normal join still emits one op');
    is($wire->[-1],"MODE #open +o Eve\r\n",'the native join command remains unchanged');
}
{
    my ($g,$wire)=guard_1428;
    $g->update_isupport('CASEMAPPING=rfc1459');
    is($g->sweep_channel('#open','[Alice','{Alice','Bob',undef,'','bad nick','bad,nick'),2,
        'RFC1459 deduplication and the existing target filter still apply before packing');
    is_deeply($wire,["MODE #open +oo [Alice Bob\r\n"],'deduplication retains the first server spelling');
    $g->update_isupport('CASEMAPPING=ascii');
    $g->sweep_channel('#open','[Alice','{Alice');
    is($wire->[-1],"MODE #open +oo [Alice {Alice\r\n",'ASCII case mapping still keeps distinct spellings');
}
{
    my ($g,$wire,$logs)=guard_1428;
    my $too_long='z'x600;
    is($g->sweep_channel('#open','Alice',$too_long,'Bob'),2,
        'an impossible singleton is excluded from the emitted-target count');
    is_deeply($wire,["MODE #open +oo Alice Bob\r\n"],
        'one oversized target does not block, rename or split its ordinary neighbors');
    ok(@$logs==1 && $logs->[0][0]==1 && index($logs->[0][1],$too_long)<0,
        'an impossible singleton has one bounded diagnostic without copying its payload');
    is($g->handle_join('#open',$too_long),0,'an impossible joined nickname produces no malformed MODE');
    is(scalar(@$wire),1,'the rejected join emits no IRC command');
}
{
    my ($g,$wire)=guard_1428(enabled=>0);
    is_deeply([$g->sweep_channel('#closed','Alice'),$g->handle_join('#closed','Bob'),$wire],[0,0,[]],
        'disabled Fullop remains silent');
    my ($h,$next)=guard_1428;
    is_deeply([$h->handle_join('#open','Alice',banned=>1),$next],[0,[]],
        'the existing banned-join guard still prevents an op');
    is($h->sweep_channel('#open'),0,'an empty native nicklist emits nothing');
}
{
    package MB1708::Metrics;
    sub add {
        my ($self,$name,$count,$labels)=@_;
        push @$self, [$name,$count,{%$labels}];
    }
    package MB1708::IRC;
    sub nick { 'Bot' }
    sub is_connected { !$_[0]{offline} }
    sub send_message {
        my ($self,@args)=@_;
        push @{$self->{sent}}, \@args;
        my $next = shift @{$self->{writes}};
        die "write failed\n" if defined($next) && !ref($next) && $next eq 'throw';
        return $next;
    }
}
sub writes_1708 {
    my ($g)=guard_1428(modes=>2);
    my $metrics = $g->{bot}{metrics} = bless [],'MB1708::Metrics';
    my $irc = $g->{bot}{irc} = bless {sent=>[],writes=>[@_]},'MB1708::IRC';
    return ($g,$irc,$metrics);
}
# MB1995: observed PREFIX modes follow a membership, not a reusable nick.
for my $case (qw(part quit rename spelling)) {
    my ($g,$irc)=writes_1708(1);
    local $g->{privileged_cb}=sub { 1 };
    for my $channel ('#open','#other') {
        $g->handle_mode(channel=>$channel,prefix=>'Admin!u@host',mode_string=>'+ovob',
            mode_args=>['[Alice','[Alice','Bob','[Alice']);
    }
    if ($case eq 'rename' || $case eq 'spelling') {
        $g->handle_nick('{alice',$case eq 'rename' ? 'Carol' : '{ALICE');
    } else {
        $g->forget_op_candidate($case eq 'quit' ? undef : '#OPEN','{alice');
    }
    for my $channel ('#open','#other') {
        my $state = $g->_state_for($channel);
        my $nick = $case eq 'rename' ? 'Carol' : $case eq 'spelling' ? '{ALICE'
            : $case eq 'part' && $channel eq '#other' ? '[Alice' : undef;
        my %member = defined($nick) ? ($g->_fold($nick) => $nick) : ();
        is_deeply($state->{status}{o},{bob=>'Bob',%member},"$case scopes ops on $channel");
        is_deeply($state->{status}{v} || {},\%member,"$case scopes voice on $channel");
        ok($state->{list}{b}{'[Alice'},"$case retains a matching ban on $channel");
    }
    is_deeply($irc->{sent},[],"$case updates observations without writes");
}
for my $privileged (0,1) {
    my ($g)=writes_1708(1);
    my $state = $g->_state_for('#open');
    local $g->{privileged_cb}=sub {
        $g->forget_op_candidate('#open','Alice');
        return $privileged;
    };
    $g->handle_mode(channel=>'#open',prefix=>'Actor!u@host',mode_string=>'+vv',
        mode_args=>['Alice','Bob']);
    is_deeply($state->{status}{v},{bob=>'Bob'},"privileged=$privileged skips the departed target");
}
# MB1991: JOIN policy can yield to membership events before the first MODE.
for my $case (qw(part quit rename reuse rejoin other neighbor)) {
    my ($g,$irc,$metrics)=writes_1708(1,1,1);
    $g->_state_for('#open');
    local $g->{enabled_cb}=sub {
        my $channel = $case eq 'quit' ? undef : $case eq 'other' ? '#other' : '#OPEN';
        my $nick = $case eq 'neighbor' ? 'Bob' : '{alice';
        if ($case eq 'rename') {
            $g->handle_nick($nick,'NewNick');
        } elsif ($case eq 'reuse') {
            $g->handle_nick('Bob',$nick);
        } else {
            $g->forget_op_candidate($channel,$nick);
            $g->forget_departed_op($channel,$nick);
        }
        if ($case eq 'rejoin') {
            local $g->{enabled_cb}=sub { 1 };
            is($g->handle_join('#open','{alice'),1,'fresh nested JOIN makes its own decision');
        }
        return 1;
    };
    my $valid = $case eq 'other' || $case eq 'neighbor';
    is($g->handle_join('#open','[Alice'),$valid ? 1 : 0,"$case checks the original JOIN");
    my $target = $valid ? '[Alice' : $case eq 'rejoin' ? '{alice' : undef;
    is_deeply($irc->{sent},$target ? [['MODE',undef,'#open','+o',$target]] : [],
        "$case only grants the current membership");
    is(scalar @$metrics,$target ? 1 : 0,"$case excludes stale JOIN metrics");
    local $g->{enabled_cb}=sub { 1 };
    is($g->handle_join('#open','[Alice'),1,"$case leaves later JOINs independent");
}
# MB1990: a first write can start another grant for a later batch.
for my $case (qw(fullop membership empty other)) {
    my $pending = Future->new;
    my ($g,$irc,$metrics)=writes_1708(1,($case eq 'fullop' ? $pending : 1),(1) x 5);
    my $send = MB1708::IRC->can('send_message');
    no warnings 'redefine';
    local *MB1708::IRC::send_message = sub {
        my $result = $send->(@_);
        if ($_[5] eq 'Alice') {
            if ($case eq 'fullop') {
                $g->handle_join('#OPEN','{carol');
            } else {
                $g->track_membership_op($case eq 'other' ? '#other' : '#OPEN','{carol',$pending);
            }
        }
        return $result;
    };
    my @names = ('Alice','Bob','[Carol');
    push @names,'Dave' unless $case eq 'empty';
    my $count = $g->sweep_channel('#open',@names);
    my @wire = (['MODE',undef,'#open','+oo','Alice','Bob']);
    push @wire,['MODE',undef,'#OPEN','+o','{carol'] if $case eq 'fullop';
    push @wire,$case eq 'other' ? ['MODE',undef,'#open','+oo','[Carol','Dave']
        : ['MODE',undef,'#open','+o','Dave'] unless $case eq 'empty';
    is_deeply($irc->{sent},\@wire,"$case preserves independent targets without duplicate MODE");
    my $expected = $case eq 'other' ? 4 : $case eq 'empty' ? 2 : 3;
    my $total = 0;
    $total += $_->[1] for @$metrics;
    is_deeply([$count,$total],[$expected,$expected],"$case counts only completed targets");
    is($g->handle_join('#open','[Carol'),0,"$case keeps the original pending write")
        unless $case eq 'other';
    $pending->done;
    is($g->handle_join('#open','[Carol'),1,"$case releases the target after completion");
}
# MB1989: no active bans means NAMES can grant directly, without WHO.
for my $case (qw(policy nicklist lookup batch quit rename other empty)) {
    my ($g,$irc,$metrics)=writes_1708((1) x 5);
    my @names = ('Alice','Bob','[Carol','Dave');
    my $forget = sub { $g->forget_op_candidate('#OPEN','{carol') };
    local $g->{enabled_cb}=sub { $forget->() if $case eq 'policy'; 1 };
    local $g->{nicklist_cb}=sub { $forget->(); @names };
    my $send = MB1708::IRC->can('send_message');
    no warnings 'redefine';
    local *MB1055::NoBans::live_op_masks=sub {
        $forget->() if $case eq 'lookup';
        $g->forget_op_candidate('#else','[Carol') if $case eq 'other';
        return [];
    };
    local *MB1708::IRC::send_message=sub {
        if ($_[5] eq 'Alice') {
            $forget->() if $case eq 'batch' || $case eq 'empty';
            $g->forget_op_candidate('#open','Dave') if $case eq 'empty';
            $g->forget_op_candidate(undef,'[Carol') if $case eq 'quit';
            $g->handle_nick('[Carol','NewNick') if $case eq 'rename';
        }
        goto &$send;
    };
    my $count = $case eq 'nicklist' ? $g->activate_channel('#open',query_mode=>0)
        : $g->sweep_channel('#open',@names);
    my @expected = (['MODE',undef,'#open','+oo','Alice','Bob']);
    push @expected, $case eq 'other' ? ['MODE',undef,'#open','+oo','[Carol','Dave']
        : ['MODE',undef,'#open','+o','Dave'] unless $case eq 'empty';
    is_deeply($irc->{sent},\@expected,"$case grants only current direct candidates");
    my $total = 0;
    $total += $_->[1] for @$metrics;
    my $valid = $case eq 'empty' ? 2 : $case eq 'other' ? 4 : 3;
    is_deeply([$count,$total],[$valid,$valid],"$case accounts only for sent targets");
    $g->{enabled_cb} = sub { 1 };
    is($g->handle_join('#open','[Carol'),1,"$case allows a fresh membership");
}
{
    my ($g,$irc)=writes_1708(1,1,1);
    my $send = MB1708::IRC->can('send_message');
    no warnings 'redefine';
    local *MB1708::IRC::send_message=sub {
        if ($_[5] eq 'Alice') {
            $g->forget_op_candidate('#open','Carol');
            is($g->sweep_channel('#open','Carol'),1,'fresh nested NAMES can grant');
        }
        goto &$send;
    };
    is($g->sweep_channel('#open',qw(Alice Bob Carol)),2,'outer sweep retains its exclusion');
    is(scalar @{$irc->{sent}},2,'no duplicate grant after nested sweep');
    ok(!exists $g->{op_sweeps},'candidate exclusions end with the sweep');
}
# MB1985: a relay reply can arrive after a reload, still inside the window.
for my $case (qw(replace remove transport policy)) {
    my ($g,$irc)=writes_1708(1);
    my $channels = $g->{bot}{channels} = {'#[room]'=>{}, '#other'=>{}};
    $g->{bot}{metrics} = undef;
    $g->{delegated_service_masks} = ['Relay!service@relay.example'];
    my $arm = sub { $g->authorize_delegated_ban(channel=>$_[0],mask=>'*!uid123@*') };
    my $consume = sub {
        $g->_consume_delegated_ban($_[0],'Relay!service@relay.example',
            {sign=>'+',mode=>'b',category=>'A',arg=>'*!uid123@*'});
    };
    ok($arm->('#other'), "$case arms independent delegation");
    if ($case eq 'policy') {
        local $g->{enabled_cb} = sub { $channels->{'#[room]'} = {}; 1 };
        ok(!$arm->('#[Room]'), 'reload during policy lookup prevents authorization');
    } else {
        ok($arm->('#[Room]'), "$case arms original channel");
    }
    $channels->{'#[room]'} = {} if $case eq 'replace';
    delete $channels->{'#[room]'} if $case eq 'remove';
    $g->{bot}{irc} = bless {},'MB1708::IRC' if $case eq 'transport';
    ok(!$consume->('#{room}'), "$case rejects stale relay reply");
    is_deeply($g->{channel_state},{}, "$case leaves mode cache untouched");
    is($consume->('#other'), $case eq 'transport' ? 0 : 1, "$case scopes invalidation");
    $channels->{'#[room]'} ||= {};
    ok($arm->('#[room]') && $consume->('#{room}'), "$case accepts fresh RFC1459 alias");
    ok(!$consume->('#[room]'), "$case cannot replay authorization");
}
# MB1984: a MODE decision belongs to the channel that received the event.
for my $case (qw(policy channel privileged transport reset network correction other)) {
    my ($g,$irc)=writes_1708(1,1,1);
    my $next = bless {sent=>[],writes=>[1,1,1]},'MB1708::IRC';
    my $channels = $g->{bot}{channels} = {'#open'=>{}, '#other'=>{}};
    my ($checks,$warnings) = (0,0);
    $g->{bot}{metrics} = undef;
    $g->{announce_cb} = sub { ++$warnings };
    $g->_state_for('#open') if $case eq 'reset';
    $g->{enabled_cb} = sub {
        $channels->{'#open'} = {} if $case eq 'policy';
        return 1;
    };
    local $g->{privileged_cb} = sub {
        ++$checks;
        $channels->{'#open'} = {} if $case eq 'channel' || $case eq 'privileged';
        $channels->{'#other'} = {} if $case eq 'other';
        $g->{bot}{irc} = $next if $case eq 'transport';
        $g->reset_channel('#open') if $case eq 'reset';
        $g->update_isupport('NETWORK=NewNet') if $case eq 'network';
        return $case eq 'privileged';
    };
    my $send = \&MB1708::IRC::send_message;
    no warnings 'redefine';
    local *MB1708::IRC::send_message = sub {
        my $sent = $send->(@_);
        $channels->{'#open'} = {} if $case eq 'correction';
        return $sent;
    };
    my $result = $g->handle_mode(channel=>'#open',prefix=>'User!id@host',
        mode_string=>'-oo',mode_args=>['Alice','Bob']);
    my $valid = $case eq 'other';
    my $expected = $valid ? [qw(MODE MODE KICK)] : $case eq 'correction' ? ['MODE'] : [];
    is_deeply([map { $_->[0] } (@{$irc->{sent}},@{$next->{sent}})],$expected,
        "$case dispatches only on the original MODE context");
    is_deeply([$checks,$warnings,$result->{corrected},$result->{privileged} // 0],
        [$case eq 'policy' ? 0 : 1,$valid ? 1 : 0,$valid ? 2 : 0,0],
        "$case ignores stale privilege decisions and sanctions");
    ok(!exists $g->{channel_state}{'#open'},"$case leaves no stale mode cache")
        unless $valid || $case eq 'correction';
}
# MB1983: the policy callback itself can reload a channel or replace IRC.
for my $case (qw(activate sweep join reset network other disabled banned)) {
    my ($g,$irc,$metrics) = writes_1708(1,1,1);
    my $next = bless {sent=>[],writes=>[1]},'MB1708::IRC';
    my $channels = $g->{bot}{channels} = {'#open'=>{}, '#other'=>{}};
    my ($checks,$lists) = (0,0);
    $g->_state_for('#open') if $case eq 'reset';
    local $g->{enabled_cb} = sub {
        ++$checks;
        $channels->{'#open'} = {} if $case eq 'activate' || $case eq 'join';
        $channels->{'#other'} = {} if $case eq 'other';
        $g->{bot}{irc} = $next if $case eq 'sweep';
        $g->reset_channel('#open') if $case eq 'reset';
        $g->update_isupport('NETWORK=NewNet') if $case eq 'network';
        return $case ne 'disabled';
    };
    $g->{nicklist_cb} = sub { ++$lists; return 'Alice' };
    my $count = $case eq 'sweep' ? $g->sweep_channel('#open','Alice')
        : $case eq 'join' || $case eq 'banned' ? $g->handle_join('#open','Alice',banned=>($case eq 'banned'))
        : $g->activate_channel('#open',refresh_names=>1);
    my $valid = $case eq 'other';
    is_deeply([map { $_->[0] } (@{$irc->{sent}},@{$next->{sent}})],
        $valid ? [qw(MODE MODE NAMES)] : [],"$case policy applies only to the original context");
    is_deeply([$count,scalar @$metrics,$lists,$checks],
        [$valid ? (1,1,1) : (0,0,0),$case eq 'banned' ? 0 : 1],"$case avoids stale work and duplicate checks");
    ok(!exists $g->{channel_state}{'#open'},"$case leaves no new state") unless $valid;
}
# MB1982: one activation must stay on the original channel and transport.
for my $case (qw(nicklist grant query reconnect reset other names_only)) {
    my ($g,$irc,$metrics) = writes_1708(1,1,1);
    my $next = bless {sent=>[],writes=>[1]},'MB1708::IRC';
    my $channels = $g->{bot}{channels} = {'#open'=>{}, '#other'=>{}};
    my $checks = 0;
    $g->{enabled_cb} = sub { ++$checks; 1 };
    $g->{nicklist_cb} = sub {
        $channels->{'#open'} = {} if $case eq 'nicklist';
        return 'Alice';
    };
    my $send = \&MB1708::IRC::send_message;
    no warnings 'redefine';
    local *MB1708::IRC::send_message = sub {
        my $sent = $send->(@_);
        if ($_[1] eq 'MODE' && defined $_[4]) {
            $channels->{'#open'} = {} if $case eq 'grant';
        } elsif ($_[1] eq 'MODE') {
            $channels->{'#open'} = {} if $case eq 'query';
            $channels->{'#other'} = {} if $case eq 'other';
            $g->{bot}{irc} = $next if $case eq 'reconnect';
            $g->reset_channel('#open') if $case eq 'reset';
        }
        return $sent;
    };
    my $count = $g->activate_channel('#open',refresh_names=>1,query_mode=>($case ne 'names_only'));
    my @wire;
    push @wire,['MODE',undef,'#open','+o','Alice'] unless $case eq 'nicklist';
    push @wire,['MODE',undef,'#open'] unless $case =~ /^(nicklist|grant|names_only)$/;
    push @wire,['NAMES',undef,'#open'] if $case eq 'other' || $case eq 'names_only';
    is_deeply([@{$irc->{sent}},@{$next->{sent}}],\@wire,"$case limits activation to the original channel");
    is($count,$case eq 'nicklist' || $case eq 'grant' ? 0 : 1,"$case preserves completed grants");
    is($checks,1,"$case checks Fullop policy once per activation");
}
# MB1979: a reload can replace a channel without resetting its Fullop state.
for my $case (qw(replaced removed other)) {
    my ($old,$new) = (Future->new,Future->new);
    my ($g,$irc,$metrics) = writes_1708($old,$new,1);
    my $channels = $g->{bot}{channels} = {'#open'=>{}, '#other'=>{}};
    $g->handle_join('#open','Alice');
    if ($case eq 'removed') { delete $channels->{'#open'} }
    else { $channels->{$case eq 'other' ? '#other' : '#open'} = {} }
    my $valid = $case eq 'other';
    $g->handle_join('#open','ALICE') if $case eq 'replaced';
    is(scalar @{$irc->{sent}},$case eq 'replaced' ? 2 : 1,"$case old op does not block a new channel");
    $old->done;
    is(scalar @$metrics,$valid ? 1 : 0,"$case counts only a current op");
    if ($case eq 'replaced') {
        $g->handle_join('#open','Alice');
        is(scalar @{$irc->{sent}},2,'old completion preserves the replacement write');
        $new->done;
        is(scalar @$metrics,1,'only the replacement op is counted');
    }
    ok(!$g->_state_for('#open')->{pending_ops},"$case pending ops drained");
}
{
    my ($g,$irc,$metrics) = writes_1708(1,1);
    $g->{bot}{channels}{'#open'} = {};
    my $send = \&MB1708::IRC::send_message;
    no warnings 'redefine';
    local *MB1708::IRC::send_message = sub {
        my $sent = $send->(@_);
        $g->{bot}{channels}{'#open'} = {};
        return $sent;
    };
    is($g->sweep_channel('#open',qw(Alice Bob Carol)),0,'replacement invalidates synchronous op count');
    is(scalar @{$irc->{sent}},1,'replacement stops subsequent op batches');
    is(scalar @$metrics,0,'replacement skips stale batch metrics');
}
# MB1978: a reload can replace a channel between either pair of callbacks
# without changing the IRC transport or resetting the Fullop state.
{
    no warnings qw(once redefine);
    local *Mediabot::Fullop::_sanction = sub {};
    local *MB1708::Metrics::inc = sub { push @{$_[0]}, $_[1] };
    for my $case (qw(replaced removed final other)) {
        my ($first,$last) = (Future->new,Future->new);
        my ($g,$irc,$metrics) = writes_1708($first,$last);
        $g->{privileged_cb} = sub {0};
        my $channels = $g->{bot}{channels} = {'#open'=>{}, '#other'=>{}};
        my $original = $channels->{'#open'}; # Keep the old object alive across replacement.
        $g->remember_channel_modes('#open','+k','previous');
        my $result = $g->handle_mode(channel=>'#open',prefix=>'User!id@host',
            mode_string=>'+k',mode_args=>['replacement']);
        $first->done if $case eq 'final';
        if ($case eq 'removed') { delete $channels->{'#open'} }
        else { $channels->{$case eq 'other' ? '#other' : '#open'} = {} }
        $first->done unless $first->is_ready;
        $last->done;
        my $valid = $case eq 'other';
        is(scalar @{$irc->{sent}}, $valid || $case eq 'final' ? 2 : 1,
            "$case stops before sending a stale second MODE");
        is($g->_prior_scalar_arg('#open','k'), $case eq 'final' ? undef : 'previous',
            "$case ignores stale cache updates");
        is_deeply([$result->{corrected},scalar @$metrics],$valid ? [2,1] : [0,0],
            "$case counts only a complete current correction");
        ok(!$result->{corrections_pending} && !$g->_state_for('#open')->{pending_corrections},
            "$case releases pending correction state");
    }
}
# MB1945/MB1947: a pending correction belongs to one network and MODE grammar.
{
    no warnings 'redefine';
    local *Mediabot::Fullop::_sanction = sub {};
    for my $case (
        ['CHANMODES=beI,,l,kimnpst',0],
        ['NETWORK=OtherNet',0],
        ['NETWORK=OtherNet NETWORK=FirstNet',0],
        ['-NETWORK',0],
        ['-NETWORK',1,'FirstNet'],
        ['NETWORK=FIRSTNET',1],
        ['NETWORK=',1],
        ['PREFIX=(ohv)@%+',0],
        ['PREFIX=(ov)!+',0],
        ['PREFIX=(vo)+@',0],
        ['PREFIX=(ov)@+',1],
        ['CHANMODES=Ieb,k,l,tsnpmi',1],
        ['PREFIX=(ov)@',1],
        ['CHANMODES=beI,k,l',1],
    ) {
        my ($token,$keep,$configured)=@$case;
        my $first=Future->new;
        my ($g,$irc)=writes_1708($first,1);
        $g->{privileged_cb}=sub {0};
        $g->{bot}{metrics}=undef;
        $g->{configured_network}=$configured if defined $configured;
        $g->update_isupport('NETWORK=FirstNet');
        $g->remember_channel_modes('#open','+k','previous');
        my $result=$g->handle_mode(channel=>'#open',prefix=>'User!id@host',
            mode_string=>'+k',mode_args=>['replacement']);
        is_deeply($irc->{sent},[['MODE',undef,'#open','-k','replacement']],"first step pending before $token");
        $g->update_isupport(split / /, $token);
        $first->done;
        is_deeply([scalar @{$irc->{sent}},$result->{corrected},$g->_prior_scalar_arg('#open','k')],
            $keep ? [2,2,'previous'] : [1,0,undef],"$token only continues compatible corrections");
    }
}
{
    my ($first,$last)=(Future->new,Future->new);
    my ($g,$irc,$metrics)=writes_1708($first,0,$last,1);
    is($g->sweep_channel('#open',qw(Alice Bob Carol Dave Eve)),0,
        'pending and rejected batches do not count as completed writes');
    is($g->handle_join('#OPEN','alice'),0,'overlapping JOIN does not duplicate pending target');
    is(scalar @{$irc->{sent}},3,'only three original batches issued');
    is($g->handle_join('#open','Carol'),1,'a rejected batch releases its target for a later event');
    $last->done;
    $first->fail('write failed');
    is_deeply([@$metrics], [map {
        ['mediabot_fullop_op_targets_total',$_->[0],{channel=>'#open',result=>$_->[1]}]
    } ([2,'failed'],[1,'sent'],[1,'sent'],[2,'failed'])],
        'out-of-order completion counts each target once without nickname labels');
    ok(!exists $g->{channel_state}{'#open'}{pending_ops},'pending target set drained');
    is_deeply($g->{channel_state}{'#open'}{status},{},'a successful local write never invents server status');
}
{
    my $write = Future->new;
    my ($g,$irc,$metrics)=writes_1708($write,'throw',1,1);
    is($g->handle_join('#open','Alice'),0,'JOIN write is still pending');
    is($g->sweep_channel('#open',qw(ALICE Bob Carol Dave)),1,'one failed batch does not suppress later batches');
    is_deeply($irc->{sent},[
        ['MODE',undef,'#open','+o','Alice'], ['MODE',undef,'#open','+oo','Bob','Carol'],
        ['MODE',undef,'#open','+o','Dave'],
    ],'NAMES excludes the pending JOIN and preserves other targets');
    $write->cancel;
    is($g->handle_join('#open','Alice'),1,'cancelled JOIN can be retried on a fresh event');
    is_deeply([map {$_->[2]{result}} @$metrics],[qw(failed sent failed sent)],'exceptions and cancellations are failures');
}
for my $case (qw(rejoin reconnect replacement disconnect)) {
    my $old = Future->new;
    my ($g,$irc,$metrics)=writes_1708($old);
    $g->handle_join('#open','Alice');
    $g->reset_channel('#open') if $case eq 'rejoin';
    $g->reset_connection if $case eq 'reconnect';
    $g->{bot}{irc} = bless {sent=>[],writes=>[]},'MB1708::IRC' if $case eq 'replacement';
    $irc->{offline}=1 if $case eq 'disconnect';
    $old->done;
    is(scalar @$metrics,0,"$case ignores stale success");
    is(scalar @{$irc->{sent}},1,"$case no automatic replay");
    if ($case eq 'disconnect') {
        is($g->handle_join('#open','Bob'),0,'offline transport rejected');
        is(scalar @{$irc->{sent}},1,'no write attempted while offline');
    }
}
{
    my ($old,$new)=(Future->new,Future->new);
    my ($g,$irc,$metrics)=writes_1708($old,$new);
    $g->handle_join('#open','[Alice');
    $g->update_isupport('CASEMAPPING=ascii');
    $g->handle_join('#open','{Alice');
    is(scalar @{$irc->{sent}},2,'old RFC1459 target cannot suppress a distinct ASCII nick');
    $old->done;
    $g->handle_join('#open','{Alice');
    is(scalar @{$irc->{sent}},2,'late completion leaves the current target pending');
    $new->done;
    is(scalar @$metrics,1,'only current mapping writes contribute metrics');
}
{
    my ($g)=writes_1708(1);
    $g->{delegated_service_masks}=['Relay!service@relay.example'];
    $g->remember_channel_modes('#[room]','+k','test-key');
    ok($g->authorize_delegated_ban(channel=>'#[room]',mask=>'*!uid123@*'),'arm delegation before change');
    $g->update_isupport('CASEMAPPING=RFC1459','CASEMAPPING=unknown');
    is($g->_prior_scalar_arg('#{room}','k'),'test-key','unchanged and unsupported mappings keep modes');
    is(scalar @{$g->{pending_delegated_bans}},1,'same mapping keeps delegation');
    $g->update_isupport('CASEMAPPING=ascii');
    is($g->_prior_scalar_arg('#{room}','k'),undef,'distinct ASCII channel cannot inherit a key');
    is_deeply($g->{pending_delegated_bans},[],'delegation cannot cross mapping changes');
}
# MB1943: distinguish nickname reuse from a spelling-only NICK.
{
    for my $case (['ascii','Alice','ALICE',0],['rfc1459','[Alice','{alice',0],
                  ['ascii','[Alice','{alice',1],['rfc1459','Alice','Bob',1]) {
        my ($mapping,$old,$new,$changed)=@$case;
        my ($batch,$member)=map { Future->new } 1..2;
        my ($g,$irc)=writes_1708($batch,1,1);
        $g->update_isupport("CASEMAPPING=$mapping");
        $g->handle_join('#one',$old);
        $g->track_membership_op('#two',$old,$member);
        $g->handle_nick($old,$new);
        is(scalar @{$irc->{sent}},1,'NICK itself never issues a grant');
        is($g->handle_join('#one',$old),$changed,"$mapping $old -> $new Fullop reuse");
        is($g->sweep_channel('#two',$old),$changed,"$mapping $old -> $new membership reuse");
        $batch->done;
        $member->done;
    }
}
# MB1942: a departure ends suppression for that membership, not its batch.
{
    my ($old,$new,$other)=map { Future->new } 1..3;
    my ($g,$irc)=writes_1708($old,$other,$new,1);
    $g->sweep_channel('#open','[Alice','Bob');
    $g->handle_join('#other','[Alice');
    $g->forget_departed_op('#OPEN','{alice');
    $g->forget_op_candidate('#open','[Alice');
    $g->handle_join('#open','[Alice');
    $g->sweep_channel('#open','Bob','[Alice');
    $g->sweep_channel('#other','[Alice');
    is_deeply($irc->{sent},[
        ['MODE',undef,'#open','+oo','[Alice','Bob'],
        ['MODE',undef,'#other','+o','[Alice'],
        ['MODE',undef,'#open','+o','[Alice'],
    ],'rejoined nick gets a fresh grant without repeating other targets');
    $old->done;
    $g->sweep_channel('#open','[Alice','Bob');
    is_deeply($irc->{sent}[-1],['MODE',undef,'#open','+o','Bob'],
        'old completion releases Bob but cannot clear the new write');
    $new->cancel;
    $other->done;
    ok(!exists $g->{channel_state}{'#open'}{pending_ops},'rejoined batch drains');
}
{
    my ($a,$b)=map { Future->new } 1..2;
    my ($g,$irc)=writes_1708($a,$b,1,1);
    $g->handle_join($_,'Alice') for ('#one','#two');
    $g->forget_op_candidate('#one','Alice');
    $g->handle_join('#one','Alice');
    is(scalar @{$irc->{sent}},2,'JOIN without departure preserves pending suppression');
    $g->forget_departed_op(undef,'ALICE');
    is(scalar @{$irc->{sent}},2,'QUIT never sends a grant');
    is($g->handle_join('#one','Alice') + $g->handle_join('#two','Alice'),2,
        'fresh joins after QUIT can grant in both channels');
    $a->fail('late error');
    $b->done;
    is(scalar @{$irc->{sent}},4,'late callbacks never replay a grant');
}
# MB1981: membership +o writes can outlive a channel reload on the same socket.
for my $case (qw(replaced released other)) {
    my ($g,$irc,$metrics)=writes_1708(1);
    my ($old,$new)=(Future->new,Future->new);
    my $channels = $g->{bot}{channels} = {'#open'=>{}, '#other'=>{}};
    my $original = $channels->{'#open'};
    $g->track_membership_op('#open','[Alice',$old);
    $channels->{$case eq 'other' ? '#other' : '#open'} = {};
    undef $original if $case eq 'released';
    my $expected = $case eq 'other' ? 0 : 1;
    is($g->sweep_channel('#OPEN','{alice'),$expected,"$case suppresses only the original membership");
    is(scalar @{$irc->{sent}},$expected,"$case sends only the eligible grant");
    $g->track_membership_op('#open','[Alice',$new);
    $old->done;
    is($g->handle_join('#open','{alice'),0,"$case old completion preserves the newer write");
    $new->cancel;
    ok(!$g->_state_for('#open')->{membership_ops},"$case releases membership tracking");
    is(scalar @$metrics,$expected,"$case counts only Fullop grants");
}
# MB1941: the overlap belongs to one membership on one connection.
{
    my ($g,$irc,$metrics)=writes_1708((1) x 8);
    my ($old,$current)=(Future->new,Future->new);
    $g->track_membership_op('#open','[Alice',$old);
    is($g->sweep_channel('#OPEN','{alice'),0,'RFC1459 alias shares pending membership op');
    is($g->sweep_channel('#other','{alice'),1,'another channel remains independent');
    $g->forget_op_candidate('#open','{alice');
    is($g->handle_join('#open','[Alice'),1,'nick reuse drops the old membership guard');
    $g->track_membership_op('#open','[Alice',$current);
    $old->done;
    is($g->sweep_channel('#open','[Alice'),0,'old callback cannot release a newer write');
    $current->cancel;
    ok(!exists $g->{channel_state}{'#open'}{membership_ops},'cancellation drains membership tracking');
    is($g->sweep_channel('#open','[Alice'),1,'next sweep can retry a cancelled op');
    my $failed=Future->new;
    $g->track_membership_op('#open','Bob',$failed);
    $failed->fail('write failed');
    is(scalar @{$irc->{sent}},3,'late failure never replays automatically');
    is($g->sweep_channel('#open','Bob'),1,'failed write releases its nickname');
    my $pending=Future->new;
    $g->track_membership_op('#open','Carol',$pending);
    $g->{bot}{irc}=bless {sent=>[],writes=>[1]},'MB1708::IRC';
    is($g->sweep_channel('#open','Carol'),1,'replacement transport ignores old pending write');
    $g->reset_channel('#open');
    $pending->done;
    ok(!exists $g->{channel_state}{'#open'},'completion cannot recreate a retired channel');
    is(scalar @$metrics,5,'only Fullop writes count toward Fullop metrics');
}
# MB1709: a NAMES list alone cannot identify the account behind a shared gateway.
{
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:', '', '',
        {RaiseError=>1, PrintError=>0, AutoCommit=>1});
    $db->sqlite_create_function('NOW',0,sub {'2026-12-15 12:00:00'});
    $db->do('CREATE TABLE CHANNEL_BAN(id_channel INTEGER,mask TEXT,active INTEGER,expires_at TEXT)');
    my $add = sub { $db->do('INSERT INTO CHANNEL_BAN VALUES(?,?,?,?)',undef,@_) };
    $add->(20,'*!uid123@*',1,undef);
    $add->(10,'*!uid123@*',0,undef);
    $add->(10,'*!uid123@*',1,'2026-12-15 12:00:00');
    my ($g,$irc) = writes_1708((1) x 8);
    my $now=100;
    $g->{now_cb}=sub {$now};
    $g->{channel_ban}=Mediabot::ChannelBan->new(dbh=>$db);
    is($g->sweep_channel('#open','Alice'),1,'no live ban on channel keeps immediate sweep');
    $irc->{sent}=[];
    $add->(10,'*!uid123@*',1,undef);
    $add->(10,'*!*@pool.irccloud.com',1,undef);
    my @names=qw(Alice Bob Gone Missing Visitor Renamed Spelling Ambiguous);
    is($g->sweep_channel('#open',@names),0,'active bans defer NAMES grants');
    $g->sweep_channel('#open',@names);
    is_deeply($irc->{sent},[['WHO',undef,'#open']],'one WHO per pending channel');
    my $reply=sub {
        my ($nick,$ident,$host)=@_;
        $g->op_who_numeric($irc,352,'Bot','#OPEN',$ident,$host,'server',$nick);
    };
    my $end=sub { $g->op_who_numeric($irc,315,'Bot','#open') };
    $reply->('Alice','uid123','pool.irccloud.com');
    $reply->('Bob','uid1234','pool.irccloud.com');
    $reply->('Gone','ident','gone.example');
    $reply->('Visitor','ident','visitor.example');
    $reply->('Renamed','ident','other.example');
    $reply->('Spelling','ident','other.example');
    $g->handle_nick('Spelling','SPELLING');
    $reply->('Ambiguous','ident','other.example');
    $reply->('Ambiguous','uid123','elsewhere.example');
    $reply->('Outside','ident','other.example');
    $g->forget_op_candidate('#open','gone');
    $g->handle_nick('Renamed','NewNick');
    $add->(10,'*!*@visitor.example',1,undef);
    is($end->(),1,'only the verified neighboring UID remains eligible');
    is_deeply($irc->{sent}[1],['MODE',undef,'#open','+o','Bob'],'no op for banned, missing, departed or ambiguous users');
    is($end->(),0,'terminal numeric consumed once');
    # MB1940: WHO can finish with no remaining identity to evaluate.
    {
        my ($checks,$reads)=(0,0);
        local $g->{enabled_cb}=sub { ++$checks; 1 };
        my $live=Mediabot::ChannelBan->can('live_op_masks');
        no warnings 'redefine';
        local *Mediabot::ChannelBan::live_op_masks=sub { ++$reads; goto &$live };
        for my $case (qw(missing rejoined ambiguous remaining)) {
            $irc->{sent}=[];
            local $irc->{writes}=[1,1];
            $g->sweep_channel('#open',qw(Alice Bob));
            $reply->('Alice','ident','other.example') unless $case eq 'missing';
            $reply->('Alice','other','elsewhere.example') if $case eq 'ambiguous';
            $g->forget_op_candidate('#OPEN','alice') if $case eq 'rejoined' || $case eq 'remaining';
            $reply->('Bob','uid1234','pool.irccloud.com') if $case eq 'remaining';
            ($checks,$reads)=(0,0);
            my $expected = $case eq 'remaining' ? 1 : 0;
            is_deeply([ $end->(), $checks, $reads, $end->() ],
                [$expected,$expected,$expected,0],"$case checks policy and bans only for remaining candidates");
            my @wire=(['WHO',undef,'#open']);
            push @wire,['MODE',undef,'#open','+o','Bob'] if $expected;
            is_deeply($irc->{sent},\@wire,"$case grants only verified targets");
            ok(!$g->{channel_state}{'#open'}{op_who},"$case consumes WHO state");
        }
    }
    {
        local $irc->{writes}=[1,1];
        local $irc->{sent}=[];
        my $pending=Future->new;
        $g->track_membership_op('#open','Bob',$pending);
        $g->sweep_channel('#open','Bob','Carol');
        $reply->('Bob','ident','other.example');
        $reply->('Carol','ident','other.example');
        is($end->(),1,'WHO completion skips the pending membership target');
        is_deeply($irc->{sent},[['WHO',undef,'#open'],['MODE',undef,'#open','+o','Carol']],
            'remaining WHO target receives its grant');
        $pending->done;
    }
    # MB1989: an early departure must also stay out of a subsequent WHO.
    {
        local $irc->{writes}=[1,1];
        local $irc->{sent}=[];
        {
            local $g->{enabled_cb}=sub { $g->forget_op_candidate('#open','Bob'); 1 };
            $g->sweep_channel('#open','Bob','Carol');
        }
        $reply->($_,'ident','other.example') for qw(Bob Carol);
        is($end->(),1,'only the remaining WHO candidate qualifies');
        is_deeply($irc->{sent},[['WHO',undef,'#open'],['MODE',undef,'#open','+o','Carol']],
            'WHO cannot revive a departure during policy lookup');
    }
    # MB1988: 315 consumes the request before policy, SQL and MODE callbacks.
    for my $case (qw(policy lookup nick quit batch other)) {
        local $irc->{writes}=[(1) x 6];
        local $irc->{sent}=[];
        my @names = qw(Alice Bob Carol Dave);
        $g->sweep_channel('#open',@names);
        $reply->($_,'ident','other.example') for @names;
        my $live = Mediabot::ChannelBan->can('live_op_masks');
        my $send = MB1708::IRC->can('send_message');
        no warnings 'redefine';
        local $g->{enabled_cb}=sub {
            $g->forget_op_candidate('#OPEN','carol') if $case eq 'policy';
            $g->forget_op_candidate('#other','Carol') if $case eq 'other';
            return 1;
        };
        local *Mediabot::ChannelBan::live_op_masks=sub {
            $g->forget_op_candidate('#open','Carol') if $case eq 'lookup';
            $g->handle_nick('Carol','CAROL') if $case eq 'nick';
            $g->forget_op_candidate(undef,'Carol') if $case eq 'quit';
            goto &$live;
        };
        local *MB1708::IRC::send_message=sub {
            $g->forget_op_candidate('#open','Carol') if $case eq 'batch' && $_[4] eq '+oo';
            goto &$send;
        };
        my $keep = $case eq 'other';
        is($end->(),$keep ? 4 : 3,"$case counts only current WHO candidates");
        is_deeply($irc->{sent},[['WHO',undef,'#open'],['MODE',undef,'#open','+oo','Alice','Bob'],
            $keep ? ['MODE',undef,'#open','+oo','Carol','Dave'] : ['MODE',undef,'#open','+o','Dave']],
            "$case preserves valid siblings across batches");
        is($end->(),0,"$case consumes 315 once");
    }
    {
        local $irc->{writes}=[(1) x 6];
        local $irc->{sent}=[];
        $g->sweep_channel('#open',qw(Alice Bob Carol));
        $reply->($_,'ident','other.example') for qw(Alice Bob Carol);
        my $send = MB1708::IRC->can('send_message');
        no warnings 'redefine';
        local *MB1708::IRC::send_message=sub {
            if ($_[1] eq 'MODE' && $_[4] eq '+oo') {
                $g->sweep_channel('#open','Carol');
                $reply->('Carol','ident','other.example');
                local $g->{enabled_cb}=sub { $g->forget_op_candidate('#open','Carol'); 1 };
                is($end->(),0,'nested completion loses its departed member');
            }
            goto &$send;
        };
        is($end->(),2,'departure also invalidates the outer WHO');
        is_deeply($irc->{sent},[['WHO',undef,'#open'],['WHO',undef,'#open'],
            ['MODE',undef,'#open','+oo','Alice','Bob']],'no empty or stale trailing batch');
        ok(!exists $g->_state_for('#open')->{finishing_who},'completion releases candidate lists');
    }
    # MB2004: a newer WHO row supersedes an identity still awaiting MODE.
    for my $case (qw(banned ambiguous pending allowed unrelated)) {
        local $irc->{writes}=[(1) x 8];
        local $irc->{sent}=[];
        $g->sweep_channel('#open',qw(Alice Bob Carol Dave));
        $reply->($_,'ident','other.example') for qw(Alice Bob Carol Dave);
        my $send = MB1708::IRC->can('send_message');
        my $nested = 0;
        no warnings 'redefine';
        local *MB1708::IRC::send_message=sub {
            if ($_[1] eq 'MODE' && $_[4] eq '+oo' && !$nested++) {
                my $nick = $case eq 'unrelated' ? 'Other' : 'cAROL';
                $g->sweep_channel('#open',$nick);
                $reply->($nick,$case eq 'allowed' ? 'uid1234' : 'uid123','pool.irccloud.com');
                $reply->($nick,'ident','other.example') if $case eq 'ambiguous';
                is($end->(),$case eq 'allowed' ? 1 : 0,"$case uses the newer WHO policy")
                    unless $case eq 'pending';
            }
            goto &$send;
        };
        my $keep = $case eq 'unrelated';
        is($end->(),$keep ? 4 : 3,"$case counts only unsuperseded outer targets");
        is($end->(),0,"$case leaves no additional grant");
        is_deeply($irc->{sent},[['WHO',undef,'#open'],['WHO',undef,'#open'],
            ($case eq 'allowed' ? (['MODE',undef,'#open','+o','cAROL']) : ()),
            ['MODE',undef,'#open','+oo','Alice','Bob'],
            $keep ? ['MODE',undef,'#open','+oo','Carol','Dave'] : ['MODE',undef,'#open','+o','Dave']],
            "$case preserves siblings without using the superseded identity");
    }
    # MB2006: a local sanction can land between two outgoing +o batches.
    for my $case (qw(actor shared other direct)) {
        local $irc->{writes}=[(1) x 8];
        local $irc->{sent}=[];
        local $g->{announce_cb}=sub { 1 };
        local $g->{bot}{metrics};
        local $g->{channel_id_cb}=sub {
            return 30 if $case eq 'direct';
            return lc($_[0]) eq '#other' ? 20 : 10;
        };
        my $send = MB1708::IRC->can('send_message');
        my $live = Mediabot::ChannelBan->can('live_op_masks');
        my $reads = 0;
        no warnings 'redefine';
        local *Mediabot::ChannelBan::live_op_masks=sub {
            ++$reads;
            goto &$live;
        };
        local *Mediabot::ChannelBan::add_ban=sub {
            my ($self,%args)=@_;
            $add->($args{id_channel},$args{mask},1,undef);
            return (42,undef);
        };
        my $target = $case eq 'shared' ? 'Other' : 'cAROL';
        my $channel = $case eq 'other' ? '#other' : '#open';
        local *MB1708::IRC::send_message=sub {
            if ($_[1] eq 'MODE' && $_[4] eq '+oo' && $_[5] eq 'Alice') {
                $g->_sanction($channel,$target.'!uid789@pool.irccloud.com');
            }
            goto &$send;
        };
        my $count = $g->sweep_channel('#open',qw(Alice Bob Carol Dave));
        unless ($case eq 'direct') {
            $reply->($_,'ident','other.example') for qw(Alice Bob);
            $reply->('Carol','uid789','pool.irccloud.com');
            $reply->('Dave','uid7890','pool.irccloud.com');
            $count = $end->();
        }
        my $keep = $case eq 'other';
        is($count,$keep ? 4 : 3,"$case counts only eligible targets after sanction");
        my @ops = grep { $_->[0] eq 'MODE' && $_->[3] =~ /^\+o/ } @{$irc->{sent}};
        is_deeply(\@ops,[['MODE',undef,'#open','+oo','Alice','Bob'],
            $keep ? ['MODE',undef,'#open','+oo','Carol','Dave'] : ['MODE',undef,'#open','+o','Dave']],
            "$case preserves the neighboring UID");
        is(scalar(grep { $_->[0] eq 'KICK' && $_->[3] eq $target } @{$irc->{sent}}),1,
            "$case still kicks the sanctioned member once");
        is($reads,$case eq 'direct' ? 1 : 2,"$case avoids per-batch SQL");
        $db->do('DELETE FROM CHANNEL_BAN WHERE mask = ?',undef,'*!uid789@*');
    }
    # MB2007: a failed ban insert leaves only the actor subject to KICK.
    for my $case (qw(lookup pending batch direct other)) {
        local $irc->{writes}=[(1) x 8];
        local $irc->{sent}=[];
        local $g->{announce_cb}=sub { 1 };
        local $g->{channel_id_cb}=sub { $case eq 'direct' ? 30 : 10 };
        my $send = MB1708::IRC->can('send_message');
        my $channel = $case eq 'other' ? '#other' : '#OPEN';
        my $kick = sub { $g->_sanction($channel,'cAROL!uid789@pool.irccloud.com') };
        no warnings 'redefine';
        local *Mediabot::ChannelBan::add_ban=sub { return (undef,'database busy') };
        local *MB1708::IRC::send_message=sub {
            $kick->() if $case ne 'lookup' && $case ne 'pending'
                && $_[1] eq 'MODE' && $_[4] eq '+oo' && $_[5] eq 'Alice';
            goto &$send;
        };
        my $count;
        {
            local $g->{enabled_cb}=sub { $kick->() if $case eq 'lookup'; 1 };
            $count = $g->sweep_channel('#open',qw(Alice Bob Carol Dave));
        }
        unless ($case eq 'direct') {
            $reply->($_,'ident','other.example') for qw(Alice Bob);
            $reply->($_,'uid789','pool.irccloud.com') for qw(Carol Dave);
            $kick->() if $case eq 'pending';
            $count = $end->();
        }
        my $keep = $case eq 'other';
        is($count,$keep ? 4 : 3,"$case excludes the fallback KICK target");
        my @modes = grep { $_->[0] eq 'MODE' } @{$irc->{sent}};
        is_deeply(\@modes,[['MODE',undef,'#open','+oo','Alice','Bob'],
            $keep ? ['MODE',undef,'#open','+oo','Carol','Dave'] : ['MODE',undef,'#open','+o','Dave']],
            "$case preserves the other nick without applying an unconfirmed mask");
        is(scalar(grep { $_->[0] eq 'KICK' && $_->[2] eq $channel && $_->[3] eq 'cAROL' }
            @{$irc->{sent}}),1,"$case keeps one fallback KICK");
        $g->forget_op_candidate('#open','Carol');
        is($g->handle_join('#open','Carol'),1,"$case allows a fresh unbanned JOIN");
    }
    # MB2005: 315 can arrive just before expiry or a transient clock fault.
    for my $case (qw(policy deadline before invalid rollback recovered)) {
        local $irc->{writes}=[(1) x 8];
        local $irc->{sent}=[];
        my $start = $now += 100;
        $g->sweep_channel('#open',qw(Alice Bob Carol));
        $reply->($_,'ident','other.example') for qw(Alice Bob Carol);
        $now += 8;
        my $send = MB1708::IRC->can('send_message');
        no warnings 'redefine';
        local $g->{enabled_cb}=sub {
            $now = $start + 30 if $case eq 'policy' && $now == $start + 8;
            return 1;
        };
        local *MB1708::IRC::send_message=sub {
            if ($_[1] eq 'MODE' && $_[4] eq '+oo') {
                $now = $start + 30 if $case eq 'deadline';
                $now = $start + 29.99 if $case eq 'before';
                $now = $start + 2 if $case eq 'rollback';
                $now = undef if $case eq 'invalid' || $case eq 'recovered';
                if ($case eq 'recovered') {
                    $g->expire_op_who;
                    $now = $start + 9;
                }
            }
            goto &$send;
        };
        my $expected = $case eq 'policy' ? 0 : $case eq 'before' ? 3 : 2;
        is($end->(),$expected,"$case counts only timely WHO grants");
        my @wire = (['WHO',undef,'#open']);
        push @wire,['MODE',undef,'#open','+oo','Alice','Bob'] if $expected;
        push @wire,['MODE',undef,'#open','+o','Carol'] if $expected == 3;
        is_deeply($irc->{sent},\@wire,"$case checks the deadline before each batch");
        $now = $start + 31;
        $g->sweep_channel('#open','Carol');
        $reply->('Carol','ident','other.example');
        is($end->(),1,"$case allows a fresh WHO");
    }
    # MB2003: a clock fault breaks the lifetime guarantee of an open WHO.
    for my $case (qw(rollback invalid_tick invalid_row invalid_sweep retired_tick)) {
        local $irc->{writes}=[(1) x 8];
        local $irc->{sent}=[];
        my $start = $now += 100;
        $g->sweep_channel('#open','Bob');
        $now += 8;
        $reply->('Bob','uid1234','pool.irccloud.com');
        $g->_clear_channel_observations if $case eq 'retired_tick';
        $now = $case eq 'rollback' ? $start + 2 : undef;
        if ($case eq 'invalid_row') { $reply->('Other','id','host.example') }
        elsif ($case eq 'invalid_sweep') { $g->sweep_channel('#open','Bob') }
        else { $g->expire_op_who }
        $now = $start + 9;
        $g->sweep_channel('#open','Bob');
        is(scalar @{$irc->{sent}},1,"$case prevents overlapping WHO");
        $reply->('Bob','uid1234','pool.irccloud.com') unless $case =~ /rollback|invalid_sweep/;
        is($end->(),0,"$case rejects pre-fault evidence and late rows");
        is_deeply($irc->{sent},[['WHO',undef,'#open']],"$case emits no stale MODE");
        $g->sweep_channel('#open','Bob');
        $reply->('Bob','uid1234','pool.irccloud.com');
        is($end->(),1,"$case permits fresh evidence after 315");
    }
    for my $case (qw(active retired)) {
        local $irc->{writes}=[(1) x 8];
        local $irc->{sent}=[];
        $now += 100;
        $g->sweep_channel('#open','Bob');
        $g->_clear_channel_observations if $case eq 'retired';
        $now -= 90;
        $g->expire_op_who;
        $now += 29;
        $g->sweep_channel('#open','Bob');
        is(scalar @{$irc->{sent}},1,"$case WHO drains after a large rollback");
        ++$now;
        $g->expire_op_who;
        $g->sweep_channel('#open','Bob');
        is(scalar @{$irc->{sent}},2,"$case WHO drain bounded by one timeout");
        $end->();
    }
    # MB1986: a second NAMES must not adopt a previous membership's WHO.
    for my $case (qw(rejoin pending failed timeout lookup)) {
        my $write = $case =~ /^(pending|failed)$/ ? Future->new : undef;
        local $irc->{writes}=[$write // 1,(1) x 6];
        local $irc->{sent}=[];
        $g->sweep_channel('#open','Bob');
        if ($case eq 'lookup') {
            no warnings 'redefine';
            local *Mediabot::ChannelBan::live_op_masks = sub { undef };
            $g->sweep_channel('#open','Bob');
        } else {
            $g->reset_channel('#OPEN');
        }
        $g->sweep_channel('#open','Bob');
        is_deeply($irc->{sent},[['WHO',undef,'#open']],"$case avoids overlapping WHO");
        if ($case eq 'failed') {
            $write->fail('write refused');
        } elsif ($case eq 'timeout') {
            $now += 30;
            $g->expire_op_who;
        } else {
            $write->done if $write;
            $reply->('Bob','uid1234','pool.irccloud.com');
            is($end->(),0,"$case cannot grant from a delayed identity");
            is(scalar @{$irc->{sent}},1,"$case emits no stale MODE");
        }
        $g->sweep_channel('#open','Bob');
        $reply->('Bob','uid1234','pool.irccloud.com');
        is($end->(),1,"$case permits fresh evidence after drain, failure or expiry");
        is_deeply($irc->{sent},[['WHO',undef,'#open'],['WHO',undef,'#open'],
            ['MODE',undef,'#open','+o','Bob']],"$case grants exactly once");
    }
    # MB1980: WHO replies carry the channel name, not its local identity.
    for my $case (qw(before_row before_end removed policy other)) {
        local $irc->{writes}=[(1) x 5];
        local $irc->{sent}=[];
        local $g->{bot}{channels}={'#open'=>{}, '#other'=>{}};
        my $channels = $g->{bot}{channels};
        $g->sweep_channel('#open','Bob');
        $channels->{'#open'} = {} if $case eq 'before_row';
        $reply->('Bob','uid1234','pool.irccloud.com');
        $channels->{'#open'} = {} if $case eq 'before_end';
        delete $channels->{'#open'} if $case eq 'removed';
        $channels->{'#other'} = {} if $case eq 'other';
        if ($case eq 'before_row') {
            $g->sweep_channel('#open','Bob');
            is(scalar @{$irc->{sent}},1,'no overlapping WHO before the old 315');
        }
        my $checks = 0;
        local $g->{enabled_cb} = sub {
            ++$checks;
            $channels->{'#open'} = {} if $case eq 'policy';
            return 1;
        };
        my $valid = $case eq 'other';
        is($end->(),$valid ? 1 : 0,"$case grants only on the original channel");
        is($checks,($valid || $case eq 'policy') ? 1 : 0,"$case skips stale policy lookups");
        is(scalar @{$irc->{sent}},$valid ? 2 : 1,"$case avoids stale MODE");
        ok(!$g->_state_for('#open')->{op_who},"$case drains the original WHO");
        if ($case eq 'before_row') {
            $g->sweep_channel('#open','Bob');
            $reply->('Bob','uid1234','pool.irccloud.com');
            is($end->(),1,'a fresh WHO on the replacement can grant op');
        }
    }
    {
        local $irc->{writes}=[1];
        local $irc->{sent}=[];
        $g->sweep_channel('#open','Bob');
        my $state = $g->{channel_state}{'#open'};
        Scalar::Util::weaken($state);
        $g->reset_channel('#open');
        ok(!defined $state,'a pending WHO guard does not retain retired Fullop state');
        is($end->(),0,'drain the retired WHO before the next scenario');
    }
    # MB1987: ISUPPORT invalidation must not let NAMES reuse a delayed WHO.
    for my $case (qw(mapping prefix groups network pending failure expiry lazy_expiry)) {
        local $g->{isupport} = {};
        local $g->{casemapping} = 'rfc1459';
        local $g->{network} = 'Original';
        local $g->{prefix_modes} = {o=>'@',v=>'+'};
        local $g->{prefix_order} = 'ov';
        local $g->{chanmode_groups} = ['beI','k','l','imnpst'];
        my $write = $case =~ /^(pending|failure)$/ ? Future->new : undef;
        local $irc->{writes}=[$write // 1,(1) x 8];
        local $irc->{sent}=[];
        $g->sweep_channel('#open','Bob');
        my %change = (prefix=>'PREFIX=(ohv)@%+', groups=>'CHANMODES=beIq,k,l,imnpst',
            network=>'NETWORK=Next');
        $g->update_isupport($change{$case} // 'CASEMAPPING=ascii');
        $g->sweep_channel('#open','Bob');
        is(scalar @{$irc->{sent}},1,"$case blocks overlapping WHO");
        if ($case eq 'failure') {
            $write->fail('write refused');
        } elsif ($case =~ /expiry$/) {
            $now += 30;
            $g->expire_op_who if $case eq 'expiry';
        } else {
            $write->done if $write;
            $reply->('Bob','uid1234','pool.irccloud.com');
            is($end->(),0,"$case discards the pre-change identity");
            is(scalar @{$irc->{sent}},1,"$case sends no stale +o");
        }
        $g->sweep_channel('#open','Bob');
        $reply->('Bob','uid1234','pool.irccloud.com');
        is($end->(),1,"$case allows a fresh WHO");
    }
    {
        local $irc->{writes}=[(1) x 8];
        local $irc->{sent}=[];
        $g->update_isupport('CASEMAPPING=ascii');
        $g->sweep_channel($_,'Bob') for ('#[room]', '#{room}');
        $g->update_isupport('-CASEMAPPING');
        $g->op_who_numeric($irc,315,'Other','#[room]');
        $g->op_who_numeric($irc,315,'Bot','#{room}');
        $g->sweep_channel('#[room]','Bob');
        is(scalar @{$irc->{sent}},2,'one 315 cannot release two former ASCII channels');
        $g->sweep_channel('#other','Bob');
        is($irc->{sent}[2][2],'#other','unrelated channel remains independent');
        $g->op_who_numeric($irc,315,'Bot','#other');
        $g->op_who_numeric($irc,315,'Bot','#[room]');
        $g->sweep_channel('#[room]','Bob');
        is(scalar @{$irc->{sent}},4,'both old requests drained before alias reuse');
        $g->op_who_numeric($irc,315,'Bot','#[room]');
    }
    # MB1944: returning to the same spelling rules must not revive an old WHO.
    {
        local $irc->{writes}=[(1) x 5];
        local $irc->{sent}=[];
        $g->sweep_channel('#open','Bob');
        $reply->('Bob','uid1234','pool.irccloud.com');
        $g->update_isupport('CASEMAPPING=ascii','CASEMAPPING=rfc1459');
        is($end->(),0,'old WHO cannot grant after a mapping round trip');
        is_deeply($irc->{sent},[['WHO',undef,'#open']],'no stale MODE on the wire');
        $g->sweep_channel('#open','Bob');
        $reply->('Bob','uid1234','pool.irccloud.com');
        $g->update_isupport('CASEMAPPING=RFC1459');
        is($end->(),1,'equivalent advertisement preserves the fresh WHO');
    }
    for my $case (qw(timeout reset recipient transport sql)) {
        $irc->{sent}=[];
        $g->sweep_channel('#open','Bob');
        $reply->('Bob','uid1234','pool.irccloud.com');
        if ($case eq 'timeout') { $now+=30; $g->expire_op_who }
        $g->reset_channel('#open') if $case eq 'reset';
        my $source=$case eq 'transport' ? bless({},'MB1708::IRC') : $irc;
        $db->do('DROP TABLE CHANNEL_BAN') if $case eq 'sql';
        is($g->op_who_numeric($source,315,$case eq 'recipient'?'Other':'Bot','#open'),0,"$case cannot grant +o");
        is_deeply($irc->{sent},[['WHO',undef,'#open']],"$case has no MODE write");
        $g->reset_channel('#open');
        is($end->(),0,"$case drains any unmatched WHO before the next scenario");
    }
    $db->disconnect;
}
is_deeply(\@warnings,[],'all packing and preserved policy paths remain warning-free');
done_testing;
