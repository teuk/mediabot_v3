use strict;
use warnings;
use utf8;
use Test::More;
use Encode qw(encode);
use Mediabot::IRC::Sender ();
use Mediabot::IRC::DeferredOutput ();
use Mediabot::IRC::TextBudget ();
use FindBin qw($Bin);
use Mediabot::IRC::OutputBudget ();
no warnings qw(redefine once);
local *Mediabot::IRC::OutputBudget::now = sub {$MB1171::Guard::now};
use Mediabot::IRC::OutputPolicy ();
{
 package MB1171::Guard;
 our $now = 1800000000;
 sub _af_conf_int {my($s,$k,$d)=@_;return $k eq 'OUTPUT_GLOBAL_MAX_MSG'?5:$d}
 sub botPrivmsg {1}
 sub noticeConsoleChan {1}
 sub checkAntiFlood {
  my ($bot, $channel, $cost) = @_;
  return Mediabot::IRC::OutputPolicy::checkAntiFlood($bot, $channel, $cost, {
   clock => sub { $now },
   config_int => sub { _af_conf_int(@_) },
   reply => sub {botPrivmsg(@_)}, console => sub {noticeConsoleChan(@_)},
  });
 }
}
{
 package MB1171::Log;sub log {1}
 package MB1171::IRC;sub nick_folded {'bot'} sub do_PRIVMSG {my($s,%a)=@_;push @{$s->{wire}},$a{text};return 'written'}
 package Mediabot::Helpers;
 sub _sanitize_irc_text {goto &Mediabot::IRC::TextBudget::_sanitize_irc_text}
 sub _split_text_for_irc {goto &Mediabot::IRC::TextBudget::_split_text_for_irc}
 sub _is_irc_channel_target {$_[0] =~ /^#/}
 sub getIdChansetList {$_[1]}
 sub getIdChannelSet {$_[2] eq 'AntiFlood'?1:undef}
 sub checkAntiFlood {goto &MB1171::Guard::checkAntiFlood}
 sub noticeConsoleChan {1} sub logBotAction {1}
 sub _arm_flood_drain {1}
 sub _defer_flooded_send {goto &Mediabot::IRC::DeferredOutput::_defer_flooded_send}
 sub botPrivmsg {goto &Mediabot::IRC::Sender::botPrivmsg}
 sub botAction {goto &Mediabot::IRC::Sender::botAction}
}
sub bot_1171 {
 my($limit)=@_;
 return {logger=>bless({},'MB1171::Log'),irc=>bless({wire=>[]},'MB1171::IRC'),
 _af_params=>{'#test'=>{ts=>$MB1171::Guard::now,nbmsg_max=>$limit,duration=>30,timetowait=>300}},
 _badword_cache=>{'#test'=>{ts=>time(),words=>[]}}};
}
sub drain_1171 {Mediabot::IRC::DeferredOutput::_drain_flood_queue($_[0],'#test')}
for my $kind ('privmsg','action') {
 my $send=$kind eq 'action'?\&Mediabot::IRC::Sender::botAction:\&Mediabot::IRC::Sender::botPrivmsg;
 for my $bytes (0,1) {
  my $text='漢'x300; $text=encode('UTF-8',$text) if $bytes;
  my @chunks=Mediabot::IRC::TextBudget::_split_text_for_irc($text,$kind eq 'action'?391:400);
  my $bot=bot_1171(5);
  $send->($bot,'#test',$text);
  is(scalar @{$bot->{irc}{wire}},3,"$kind/$bytes: three physical lines emitted");
  is(scalar @{$bot->{_global_af}{hits}},3,"$kind/$bytes: global cost equals physical lines");
  is($bot->{_af}{'#test'}{nbmsg},3,"$kind/$bytes: channel cost equals physical lines");
  $bot=bot_1171(2);
  $send->($bot,'#test',$text);
  is(scalar @{$bot->{irc}{wire}},0,"$kind/$bytes: oversized batch has no partial immediate send");
  is(scalar @{$bot->{_flood_outq}{'#test'}{items}},3,"$kind/$bytes: batch queued as three lines");
  is($bot->{_global_af}{silenced_until},0,"$kind/$bytes: batch mismatch does not silence other channels");
  $send->($bot,'#test','tail');
  is(scalar @{$bot->{irc}{wire}},0,"$kind/$bytes: a new reply cannot overtake queued lines");
  drain_1171($bot);drain_1171($bot);drain_1171($bot);
  is(scalar @{$bot->{irc}{wire}},2,"$kind/$bytes: a reblocked line is not emitted");
  is(scalar @{$bot->{_flood_outq}{'#test'}{items}},2,"$kind/$bytes: reblocked line stays ahead of tail");
  $MB1171::Guard::now+=300;
  # Keep policy hot while testing real admission, not SQL fixtures.
  $bot->{_af_params}{'#test'}{ts}=$MB1171::Guard::now;
  drain_1171($bot);drain_1171($bot);
  my @expected=map {my $b=utf8::is_utf8($_)?encode('UTF-8',$_):$_;$kind eq 'action'?"\1ACTION $b\1":$b} (@chunks,'tail');
  is_deeply($bot->{irc}{wire},\@expected,"$kind/$bytes: resume preserves bytes, ordering and ACTION frames without replay");
 }
}
{
 my $bot=bot_1171(2);my @futures;
 is(Mediabot::IRC::Sender::botPrivmsg($bot,'#test','x'x900,{no_defer=>1,write_futures=>\@futures}),0,'no_defer refuses a batch that cannot fit');
 is_deeply([$bot->{irc}{wire},\@futures,$bot->{_flood_outq}], [[],[],undef],'no_defer refusal writes nothing and queues nothing');
 $bot=bot_1171(5);
 ok(Mediabot::IRC::Sender::botPrivmsg($bot,'#test','x'x900,{no_defer=>1,write_futures=>\@futures}),'no_defer admits a batch that fits');
 is(scalar @futures,3,'one write receipt is collected per emitted line');
}
{
 my $bot = bot_1171(2);
 my $send = \&Mediabot::IRC::Sender::botAction;
 is($send->($bot, '#test', 'x' x 900, {no_defer => 1}), 0,
    'immediate-only ACTION refuses a batch over budget');
 ok(!exists $bot->{_flood_outq}, 'refused ACTION creates no deferred work');

 $bot = bot_1171(2);
 $send->($bot, '#test', 'older' x 180);
 is($send->($bot, '#test', 'transient', {no_defer => 1}), 0,
    'immediate-only ACTION also refuses to wait behind older lines');
 for (1..4) {
    $MB1171::Guard::now += 300;
    $bot->{_af_params}{'#test'}{ts} = $MB1171::Guard::now;
    drain_1171($bot);
 }
 is_deeply([grep { /transient/ } @{$bot->{irc}{wire}}], [],
    'later drains never emit the refused ACTION');
 $bot = bot_1171(2);
 $send->($bot, '#test', 'current', {no_defer => 1});
 is_deeply($bot->{irc}{wire}, ["\1ACTION current\1"], 'admitted immediate-only ACTION keeps its wire framing');
}
{
 my (@writes, @receipts);
 local *MB1171::IRC::do_PRIVMSG = sub {
    my ($irc, %args) = @_;
    push @writes, $args{text};
    return defined(wantarray) ? scalar(@writes) : undef;
 };
 my $bot = bot_1171(5);
 my $send = \&Mediabot::IRC::Sender::botAction;
 $send->($bot, '#test', 'x' x 400, {no_defer => 1, write_futures => \@receipts});
 is_deeply(\@writes, [map { "\1ACTION $_\1" } ('x' x 391, 'x' x 9)],
    'each physical ACTION write has its own complete frame');
 is_deeply(\@receipts, [1, 2], 'ACTION returns transport receipts in physical write order');
 $bot = bot_1171(1);
 $send->($bot, '#test', 'x' x 400, {no_defer => 1, write_futures => \@receipts});
 is_deeply([scalar @writes, @receipts], [2, 1, 2], 'refused ACTION adds neither writes nor receipts');
}
{
 my $bot = bot_1171(5);
 my $send = \&Mediabot::IRC::Sender::botAction;
 is($send->($bot, '#test', 'hello'), 1, 'accepted public ACTION reports success');
 require Mediabot::IRC::Text;
 local *Mediabot::Helpers::_redact_irc_service_secret_for_log = \&Mediabot::IRC::Text::redact_service_secret;
 is($send->($bot, 'reader', 'hello'), 1, 'accepted private ACTION reports success');
 { package MB1577::Observer; sub note_bot_pressure { die "observer unavailable\n" } }
 $bot->{wit_dryrun} = bless {}, 'MB1577::Observer';
 is($send->($bot, '#test', 'sent'), 1, 'observer failure after writing cannot reverse acceptance');
 ok(!$send->($bot, undef, 'missing destination'), 'missing target cannot inherit logger success');
 local *Mediabot::Helpers::getIdChannelSet = sub { $_[2] eq 'NoColors' ? 1 : undef };
 ok(!$send->($bot, '#test', "\x02"), 'formatting-only ACTION stripped by NoColors reports refusal');
 is_deeply($bot->{irc}{wire}, [map { "\1ACTION $_\1" } qw(hello hello sent)],
    'acceptance results correspond to the three writes');
}
for my $kind (qw(privmsg action)) {
 my $send = $kind eq 'privmsg' ? \&Mediabot::IRC::Sender::botPrivmsg : \&Mediabot::IRC::Sender::botAction;
 my $bot = bot_1171(1);
 my (@history, @live);
 local *Mediabot::Helpers::getIdChannelSet = sub { 1 }; # NoColors and AntiFlood
 local *Mediabot::Helpers::logBotAction = sub { push @history, $_[-1] };
 local *MB1171::Log::log = sub { push @live, $_[2] if index($_[2], '[LIVE]') == 0 };
 my $formatting = "\x02\x03" . '04,02' . "\x0f";
 ok(!$send->($bot, '#test', $formatting), "$kind: stripped payload is refused");
 is_deeply([\@history, \@live], [[], []], "$kind: stripped payload leaves no history or LIVE event");
 my $visible = $kind eq 'action' ? "\1ACTION 0\1" : '0';
 $send->($bot, '#test', "\x02" . '0', {no_defer => 1});
 is_deeply($bot->{irc}{wire}, [$visible], "$kind: next visible line retains the sole channel credit");
 ok(!$send->($bot, '#test', $formatting), "$kind: stripped payload is refused even on a full budget");
 ok(!exists $bot->{_flood_outq}, "$kind: a full budget cannot queue the stripped payload");
}
for my $kind (qw(privmsg action)) {
 my $send = $kind eq 'privmsg' ? \&Mediabot::IRC::Sender::botPrivmsg : \&Mediabot::IRC::Sender::botAction;
 my $enabled = 1;
 local *Mediabot::Helpers::getIdChannelSet = sub { $_[2] eq 'AntiFlood' || $enabled ? 1 : undef };
 my $bot = bot_1171(5);
 my $styled = "\x1dA\x1fB\x16C\x11D\x1eE\x04aAbBcC,123456!";
 $send->($bot, '#test', $styled);
 my $plain = 'ABCDE!';
 is_deeply($bot->{irc}{wire}, [$kind eq 'action' ? "\1ACTION $plain\1" : $plain],
    "$kind: NoColors removes IRC styles and both hexadecimal colours");
 $enabled = 0;
 $send->($bot, '#test', $styled);
 is($bot->{irc}{wire}[-1], $kind eq 'action' ? "\1ACTION $styled\1" : $styled,
    "$kind: channel with NoColors disabled retains the original styles");

 $bot = bot_1171(1);
 my $limit = $kind eq 'action' ? 391 : 400;
 $send->($bot, '#test', ('x' x ($limit - 2)) . "BA\x1dDWORD");
 $enabled = 1;
 $bot->{_badword_cache}{'#test'}{words} = ['badword'];
 drain_1171($bot) for 1..2;
 is_deeply($bot->{irc}{wire}, [], "$kind: newly enabled NoColors applies to the whole deferred source");
}
for my $kind (qw(privmsg action notice)) {
 for my $phase (qw(before after)) {
  my $bot = bot_1171(5);
  $bot->{metrics} = bless {}, 'MB1174::Metrics';
  my $old = $bot->{irc};
  my $new = bless {wire => []}, 'MB1171::IRC';
  local *MB1171::Log::log = sub { $bot->{irc} = $new if $phase eq 'before' };
  my $write = sub {
     my ($irc, %args) = @_;
     push @{$irc->{wire}}, $args{text};
     $bot->{irc} = $new if $phase eq 'after';
     return 'written';
  };
  local *MB1171::IRC::do_PRIVMSG = $write;
  local *MB1171::IRC::do_NOTICE = $write;
  my %send = (privmsg => \&Mediabot::IRC::Sender::botPrivmsg, action => \&Mediabot::IRC::Sender::botAction,
              notice => \&Mediabot::IRC::Sender::botNotice);
  my @receipts;
  eval { $send{$kind}->($bot, '#test', 'x' x 810, {write_futures => \@receipts}) };
  like($@, qr/IRC transport changed/, "$kind/$phase: interrupted batch reports a write failure");
  my $expected = $phase eq 'before' ? [0, [], []] : [1, [], ['written']];
  is_deeply([scalar @{$old->{wire}}, $new->{wire}, \@receipts], $expected,
     "$kind/$phase: only submitted frames receive receipts");
  if ($kind ne 'action') {
     is($bot->{metrics}{"mediabot_${kind}_out_total"} // 0, scalar @{$old->{wire}},
        "$kind/$phase: outgoing metric counts only submitted frames");
  }
  $send{$kind}->($bot, '#test', 'fresh');
  is_deeply($new->{wire}, [$kind eq 'action' ? "\1ACTION fresh\1" : 'fresh'],
     "$kind/$phase: a fresh call writes on the replacement transport");
 }
}
for my $kind (qw(privmsg action)) {
 my $bot = bot_1171(5);
 my $old = $bot->{irc};
 my $new = bless {wire => []}, 'MB1171::IRC';
 my $blocked = 1;
 local *Mediabot::Helpers::checkAntiFlood = sub {
    $bot->{irc} = $new;
    return $blocked;
 };
 my $send = $kind eq 'privmsg' ? \&Mediabot::IRC::Sender::botPrivmsg : \&Mediabot::IRC::Sender::botAction;
 ok(!$send->($bot, '#test', 'interrupted'), "$kind: transport change during admission refuses deferral");
 ok(!exists $bot->{_flood_outq}, "$kind: interrupted admission creates no successor queue");
 ok($send->($bot, '#test', 'fresh'), "$kind: a fresh call can queue on the successor");
 $blocked = 0;
 drain_1171($bot) for 1..2;
 is_deeply([$old->{wire}, $new->{wire}], [[], [$kind eq 'action' ? "\1ACTION fresh\1" : 'fresh']],
    "$kind: successor delivers only the fresh reply");
}
for my $state (qw(disconnected replaced)) {
 my $bot = bot_1171(5);
 $bot->{irc}{nick} = 'original';
 my (@history, @receipts);
 local *MB1171::IRC::nick_folded = sub { $_[0]{nick} };
 local *MB1171::IRC::do_NOTICE = sub {
    delete $_[0]{nick};
    $bot->{irc} = $state eq 'replaced' ? bless({nick => 'successor'}, 'MB1171::IRC') : undef;
    return 'submitted';
 };
 local *Mediabot::Helpers::logBotAction = sub { push @history, [@_[2..5]] };
 my $done = eval {
    Mediabot::IRC::Sender::botNotice($bot, '#test', 'hello', {write_futures => \@receipts});
    1;
 };
 ok($done, "$state: channel history completes after the final NOTICE write");
 is_deeply(\@receipts, ['submitted'], "$state: completed NOTICE retains its receipt");
 is_deeply(\@history, [['notice', 'original', '#test', 'hello']],
    "$state: NOTICE history records the nick used for submission");
}
for my $colour ("\x0304,12", "\x04aAbBcC,123456") {
 for my $offset (1 .. length($colour) - 1) {
    my $head = 'x' x (16 - $offset);
    my @chunks = Mediabot::IRC::TextBudget::_split_text_for_irc($head . $colour . 'Z', 16);
    is_deeply(\@chunks, [$head, $colour . 'Z'], "colour token stays intact at offset $offset");
 }
}
for my $kind (qw(privmsg action)) {
 my $enabled = 0;
 local *Mediabot::Helpers::getIdChannelSet = sub { $_[2] eq 'AntiFlood' || $enabled ? 1 : undef };
 my $bot = bot_1171(1);
 my $send = $kind eq 'privmsg' ? \&Mediabot::IRC::Sender::botPrivmsg : \&Mediabot::IRC::Sender::botAction;
 my $prefix = 'p' x (($kind eq 'action' ? 391 : 400) - 4);
 $send->($bot, '#test', $prefix . "\x04aAbBcC,123456" . 'tail');
 $enabled = 1;
 for (1..2) {
    $MB1171::Guard::now += 300;
    $bot->{_af_params}{'#test'}{ts} = $MB1171::Guard::now;
    drain_1171($bot);
 }
 is_deeply($bot->{irc}{wire}, [map { $kind eq 'action' ? "\1ACTION $_\1" : $_ } ($prefix, 'tail')],
    "$kind: changing NoColors during deferral leaves no colour digits in the delivered text");
}
{
 my $bot=bot_1171(1);
 Mediabot::IRC::Sender::botPrivmsg($bot,'#test',('x'x398).'BADWORD'.('y'x400));
 $bot->{_badword_cache}{'#test'}{words}=['badword'];
 drain_1171($bot) for 1..3;
 is_deeply($bot->{irc}{wire},[],'new badword spanning chunk boundary rejects all queued pieces');
 $bot=bot_1171(1);
 Mediabot::IRC::DeferredOutput::_defer_flooded_send($bot,'privmsg','#test','x'x12000);
 is(scalar @{$bot->{_flood_outq}{'#test'}{items}},30,'queue accepts exactly thirty physical lines');
 ok(!Mediabot::IRC::DeferredOutput::_defer_flooded_send($bot,'privmsg','#test','tail'),'full queue rejects another reply');
 is(scalar @{$bot->{_flood_outq}{'#test'}{items}},30,'overflow preserves existing queued lines');
}
{
 my $bot=bot_1171(20);
 Mediabot::IRC::Sender::botPrivmsg($bot,'#test','x'x2400);
 is_deeply([scalar @{$bot->{irc}{wire}},scalar @{$bot->{_flood_outq}{'#test'}{items}},scalar @{$bot->{_global_af}{hits}},$bot->{_global_af}{silenced_until}],
     [0,6,0,0],'batch exceeding global capacity queues without a cross-channel silence or charge');
 $bot=bot_1171(2);
 $bot->{_flood_outq}{'#test'}={items=>[['privmsg','x'x900],['privmsg','tail']],armed=>0};
 drain_1171($bot);
 is_deeply([map {length($_->[1])} @{$bot->{_flood_outq}{'#test'}{items}}],[400,400,100,4],
     'legacy unsplit queue entry expands at the head without reversing lines');
}

# MB1172: computed retries are read-only and preserve admission policy.
{
 my $now=1800000000;
 my $delay=\&Mediabot::IRC::DeferredOutput::_flood_retry_delay;
 my $bot={};
 is($delay->($bot,'#test',$now),2,'unknown policy retains two-second retry');
 is_deeply($bot,{},'reading deadlines does not autovivify state');
 $bot={_global_af=>{silenced_until=>$now+6,hits=>[$now]},
       _af=>{'#test'=>{silenced_until=>$now+8,nbmsg=>4,first=>$now}}};
 is($delay->($bot,'#test',$now),8,'wait for the later of channel and global silence');
 is($delay->($bot,'#other',$now),6,'another channel only waits for global silence');
 is($delay->($bot,'#test',$now+7),2,'retain minimum pacing near deadline');
 is($delay->($bot,'#test',$now+8),2,'exact expiry resumes normal retries');
 is($delay->($bot,'#test',$now+20),2,'expired deadlines never yield negative delay');
 is_deeply($bot,{_global_af=>{silenced_until=>$now+6,hits=>[$now]},
       _af=>{'#test'=>{silenced_until=>$now+8,nbmsg=>4,first=>$now}}},
       'planning does not charge, prune, reset or extend either budget');
 $bot->{_af}{'#test'}{silenced_until}=$now+300;
 is($delay->($bot,'#test',$now),10,'long channel silence uses ten-second checkpoints');
 $bot->{_global_af}{silenced_until}=$now+120;
 is($delay->($bot,'#other',$now),10,'long global silence uses ten-second checkpoints');
 is($delay->($bot,'#test',$now-3600),10,'backward wall-clock jump cannot create an unbounded timer');
 $bot->{_global_af}{silenced_until}=0;
 $bot->{_af}{'#test'}{silenced_until}=0;
 is($delay->($bot,'#test',$now),2,'removing silences restores ordinary pacing');
 $bot->{_af}{'#test'}{nbmsg}=999;
 is($delay->($bot,'#test',$now),2,'a full window still enters the existing admission and silence policy');
}
{
 no warnings qw(redefine once);
 my @timers; my @drains;
 local *Mediabot::IRC::Timer::countdown=sub {push @timers,{@_};1};
 local *Mediabot::Helpers::_drain_flood_queue=sub {push @drains,$_[1];1};
 my $q={items=>[['privmsg','queued']],armed=>0};
 my $bot={loop=>bless({},'MB1172::Loop'),_flood_outq=>{'#test'=>$q},
          _af=>{'#test'=>{silenced_until=>time()+300}}};
 Mediabot::IRC::DeferredOutput::_arm_flood_drain($bot,'#test');
 is($timers[0]{delay},10,'real arming uses computed checkpoint');
 Mediabot::IRC::DeferredOutput::_arm_flood_drain($bot,'#test');
 is(scalar @timers,1,'already armed queue never gets a duplicate timer');
 $bot->{_af}{'#test'}{silenced_until}=0;
 $timers[0]{on_expire}->();
 is_deeply(\@drains,['#test'],'checkpoint re-enters normal drain after policy changes');
 $q->{armed}=0;
 Mediabot::IRC::DeferredOutput::_arm_flood_drain($bot,'#test');
 is($timers[1]{delay},2,'rearming reads the changed state');
 $bot->{_flood_outq}{'#test'}={items=>[],armed=>0};
 $timers[1]{on_expire}->();
 is(scalar @drains,1,'retired queue callback cannot drain a replacement queue');
 local *Mediabot::IRC::Timer::countdown=sub {die "MB1172 setup failure\n"};
 eval {Mediabot::IRC::DeferredOutput::_arm_flood_drain($bot,'#test')};
 like($@,qr/MB1172 setup failure/,'timer setup errors still propagate');
 is($bot->{_flood_outq}{'#test'}{armed},0,'failed setup leaves queue rearmable');
}

{
 my $bot = bot_1171(5);
 $bot->{loop} = bless {}, 'MB1172::Loop';
 my (@ticks, $blocked, $fail_timer);
 local *Mediabot::Helpers::checkAntiFlood = sub { $blocked };
 local *Mediabot::Helpers::_arm_flood_drain = \&Mediabot::IRC::DeferredOutput::_arm_flood_drain;
 local *Mediabot::Helpers::_drain_flood_queue = \&Mediabot::IRC::DeferredOutput::_drain_flood_queue;
 local *Mediabot::IRC::Timer::countdown = sub {
    my %args = @_;
    die "timer unavailable\n" if $fail_timer;
    push @ticks, $args{on_expire};
    return {};
 };
 my $send = \&Mediabot::IRC::Sender::botPrivmsg;
 my @expected = map { "queued $_" } 1..30;
 $blocked = 1;
 $send->($bot, '#test', $_) for @expected;
 $blocked = 0;
 $fail_timer = 1;
 eval { shift(@ticks)->() };
 like($@, qr/timer unavailable/, 'timer failure interrupts rearming after the first queued send');
 my $oversized = 'z' x 401;
 my $refused = eval { $send->($bot, '#test', $oversized) };
 ok(!$refused && !$@, 'overflow remains a refusal while the timer is unavailable');
 $fail_timer = 0;
 ok(!$send->($bot, '#test', $oversized), 'overflow is still refused after scheduler recovery');
 is(scalar @ticks, 1, 'refusal rearms the dormant backlog once');
 $send->($bot, '#test', $oversized);
 is(scalar @ticks, 1, 'repeated overflow cannot install a second timer');
 for (1..30) {
    last unless @ticks;
    shift(@ticks)->();
 }
 is_deeply($bot->{irc}{wire}, \@expected, 'all admitted lines emerge once and in order after recovery');
 is(scalar @ticks, 0, 'empty recovered queue has no outstanding callback');
}

# MB1173: use the real sender/drain/guard chain with the controlled guard clock.
for my $kind ('privmsg','action') {
 my $send=$kind eq 'action'?\&Mediabot::IRC::Sender::botAction:\&Mediabot::IRC::Sender::botPrivmsg;
 my $bot=bot_1171(1);
 $send->($bot,'#test','x'x500);
 drain_1171($bot);
 my $first=$MB1171::Guard::now;
 drain_1171($bot) for 1..3;
 is_deeply([scalar @{$bot->{irc}{wire}},$bot->{_af}{'#test'}{nbmsg},
   $bot->{_af}{'#test'}{silenced_until},scalar @{$bot->{_global_af}{hits}},
   scalar @{$bot->{_flood_outq}{'#test'}{items}}],[1,1,0,1,1],
   "$kind: blocked retries preserve counters, silence and pending line");
 $MB1171::Guard::now=$first+29;drain_1171($bot);
 is(scalar @{$bot->{irc}{wire}},1,"$kind: no early admission before channel window expires");
 $MB1171::Guard::now=$first+30;drain_1171($bot);
 is_deeply([scalar @{$bot->{irc}{wire}},$bot->{_af}{'#test'}{nbmsg},
   scalar @{$bot->{_global_af}{hits}},scalar @{$bot->{_flood_outq}{'#test'}{items}}],
   [2,1,1,0],"$kind: exact window expiry resumes and charges the last line once");
 $bot=bot_1171(20);
 $send->($bot,'#test','x'x2200);drain_1171($bot) for 1..8;
 is_deeply([scalar @{$bot->{irc}{wire}},scalar @{$bot->{_global_af}{hits}},
   $bot->{_global_af}{silenced_until},scalar @{$bot->{_flood_outq}{'#test'}{items}}],
   [5,5,0,1],"$kind: full global budget queues without a new global silence");
 $MB1171::Guard::now+=10;drain_1171($bot);
 is_deeply([scalar @{$bot->{irc}{wire}},scalar @{$bot->{_global_af}{hits}}],
   [6,1],"$kind: exact global window expiry admits and charges the remaining line");
 $bot=bot_1171(1);
 $send->($bot,'#test','one');$send->($bot,'#test','two');
 my $until=$MB1171::Guard::now+300;
 is($bot->{_af}{'#test'}{silenced_until},$until,"$kind: a new single-line excess still starts channel silence");
 drain_1171($bot);
 is_deeply([scalar @{$bot->{irc}{wire}},$bot->{_af}{'#test'}{silenced_until}],
   [1,$until],"$kind: retry respects the existing channel silence");
 $bot=bot_1171(20);
 $send->($bot,'#test',"line $_") for 1..6;
 $until=$MB1171::Guard::now+15;
 is($bot->{_global_af}{silenced_until},$until,"$kind: fresh excess still starts global silence");
 drain_1171($bot);
 is_deeply([scalar @{$bot->{irc}{wire}},$bot->{_global_af}{silenced_until}],
   [5,$until],"$kind: retry respects the existing global silence");
}
for my $foreign (0,1) {
 my $bot=bot_1171(1);
 Mediabot::IRC::Sender::botPrivmsg($bot,'#test','first');
 my $old={items=>[],armed=>0};
 $bot->{_flood_outq}{$foreign?'#other':'#test'}=$old;
 $bot->{_flood_outq}{'#test'}={items=>[],armed=>0} unless $foreign;
 local $bot->{_flood_draining}=$old;
 Mediabot::IRC::Sender::botPrivmsg($bot,'#test','excess');
 is($bot->{_af}{'#test'}{silenced_until},$MB1171::Guard::now+300,
    $foreign?'another channel drain cannot waive a new penalty':'a retired queue cannot waive a new penalty');
}

# MB1174: expiration uses elapsed time, independently of wall-clock admission.
{
 no warnings qw(redefine once);
 my $now=100;
 local *Mediabot::IRC::DeferredOutput::_flood_queue_now=sub {$now};
 {package MB1174::Metrics;sub inc {$_[0]{$_[1]}++}
  package MB1174::Log;sub log {push @{$_[0]{lines}},$_[2]}}
 my $make=sub {my $b=bot_1171(20);$b->{metrics}=bless {},'MB1174::Metrics';
   $b->{logger}=bless {lines=>[]},'MB1174::Log';return $b};
 my $enqueue=sub {Mediabot::IRC::DeferredOutput::_defer_flooded_send($_[0],$_[1],'#test',$_[2],$_[3])};
 for my $kind (qw(privmsg action)) {
  my $send = $kind eq 'privmsg' ? \&Mediabot::IRC::Sender::botPrivmsg : \&Mediabot::IRC::Sender::botAction;
  $now = 100;
  my $bot = $make->();
  my $old_irc = $bot->{irc};
  $enqueue->($bot, 'privmsg', 'expired');
  local *MB1174::Log::log = sub {
    return unless $_[2] =~ /AntiFlood expired one queued response/;
    $bot->{irc} = bless {wire => []}, 'MB1171::IRC';
    Mediabot::IRC::DeferredOutput::retire_flood_queues($bot, delete $bot->{_flood_outq});
  };
  $now = 220;
  my @writes;
  is($send->($bot, '#test', 'interrupted', {no_defer => 1, write_futures => \@writes}), 0,
     "$kind: reconnect during immediate admission refuses the interrupted write");
  is_deeply([$old_irc->{wire}, $bot->{irc}{wire}, \@writes], [[], [], []],
     "$kind: neither connection records a write or receipt");
  $send->($bot, '#test', 'fresh', {no_defer => 1});
  is_deeply($bot->{irc}{wire}, [$kind eq 'action' ? "\1ACTION fresh\1" : 'fresh'],
     "$kind: next request uses the replacement connection normally");
 }
 for my $replacement (0, 1) {
  $now = 100;
  my $bot = $make->();
  $enqueue->($bot, 'privmsg', 'expired');
  my $old = $bot->{_flood_outq}{'#test'};
  my $arms = 0;
  local *Mediabot::Helpers::_arm_flood_drain = sub { ++$arms };
  local *MB1174::Log::log = sub {
    return unless $_[2] =~ /AntiFlood expired one queued response/;
    Mediabot::IRC::DeferredOutput::retire_flood_queues($bot, delete $bot->{_flood_outq});
    $enqueue->($bot, 'privmsg', 'successor') if $replacement;
  };
  $now = 220;
  ok(!Mediabot::IRC::Sender::botPrivmsg($bot, '#test', 'interrupted'),
     "replacement=$replacement: interrupted enqueue reports refusal");
  is_deeply($old->{items}, [], "replacement=$replacement: detached queue stays empty");
  is($arms, $replacement, "replacement=$replacement: only successor work requests a timer");
  if ($replacement) {
    drain_1171($bot);
    is_deeply($bot->{irc}{wire}, ['successor'], 'successor drains exactly its own line');
  } else {
    ok(!exists $bot->{_flood_outq}, 'retirement without successor leaves the registry absent');
  }
 }
 for my $kind (qw(privmsg action)) {
  my $send = $kind eq 'privmsg' ? \&Mediabot::IRC::Sender::botPrivmsg : \&Mediabot::IRC::Sender::botAction;
  $now = 100;
  my $bot = $make->();
  $enqueue->($bot, 'privmsg', 'old');
  $now = 219;
  ok(!$send->($bot, '#test', 'early', {no_defer => 1}), "$kind: live queued output retains precedence");
  $now = 220;
  ok($send->($bot, '#test', 'current', {no_defer => 1}), "$kind: expired backlog releases immediate admission");
  drain_1171($bot);
  is_deeply($bot->{irc}{wire}, [$kind eq 'action' ? "\1ACTION current\1" : 'current'],
     "$kind: a later tick never sends the expired head");
  is($bot->{metrics}{mediabot_antiflood_expired_responses_total}, 1, "$kind: expired response counted once");

  $bot = $make->();
  $enqueue->($bot, 'privmsg', 'old');
  $now += 120;
  $bot->{_global_af} = {hits => [], silenced_until => $MB1171::Guard::now + 5};
  ok(!$send->($bot, '#test', 'blocked', {no_defer => 1}), "$kind: expiry preserves an active global silence");
  is_deeply($bot->{irc}{wire}, [], "$kind: no write during silence");
 }
 for my $kind ('privmsg','action') {
  $now=100;my $b=$make->();$enqueue->($b,$kind,'x'x900,{ping_started_at=>42});
  my $q=$b->{_flood_outq}{'#test'};my $group=$q->{items}[0][3];
  is_deeply([map {$_->[3]{expires_at}} @{$q->{items}}],[220,220,220],"$kind: chunks share the initial deadline");
  ok(!grep({$_->[3] != $group} @{$q->{items}}),"$kind: all chunks share response identity");
  is($q->{items}[0][2]{ping_started_at},42,"$kind: receipt metadata survives enqueue");
  $now=150;$enqueue->($b,'privmsg','fresh');
  $b->{_global_af}={hits=>[],silenced_until=>$MB1171::Guard::now+500};
  $now=219;drain_1171($b);
  is($q->{items}[0][3],$group,"$kind: reblocked head retains response identity");
  is($q->{items}[0][3]{expires_at},220,"$kind: retry never refreshes deadline");
  is(scalar @{$q->{items}},4,"$kind: response remains queued just before expiry");
  $now=220;drain_1171($b);
  is_deeply([map {$_->[1]} @{$q->{items}}],['fresh'],"$kind: exact expiry removes all old chunks, retaining fresh work");
  is($b->{metrics}{mediabot_antiflood_expired_responses_total},1,"$kind: count response once, not once per chunk");
  is_deeply($b->{irc}{wire},[],"$kind: expiration emits no channel message");
  drain_1171($b);
  is($b->{metrics}{mediabot_antiflood_expired_responses_total},1,"$kind: later drains cannot double count expiration");
  my @logs=grep {/expired one queued response/} @{$b->{logger}{lines}};
  is(scalar @logs,1,"$kind: one explicit expiration log");
  unlike($logs[0],qr/xxxx/,"$kind: expiration log does not expose message content");
 }
 $now=100;my $b=$make->();$enqueue->($b,'privmsg','x'x900);
 drain_1171($b);is(scalar @{$b->{irc}{wire}},1,'first chunk may be delivered while fresh');
 $now=220;drain_1171($b);
 is_deeply([scalar @{$b->{irc}{wire}},scalar @{$b->{_flood_outq}{'#test'}{items}},
   $b->{metrics}{mediabot_antiflood_expired_responses_total}],[1,0,1],
   'expiry drops remaining chunks without replaying the already delivered prefix');
 $now=100;$b=$make->();$enqueue->($b,'privmsg','x'x12000);
 $now=220;ok($enqueue->($b,'privmsg','new'),'expired full queue accepts a fresh response');
 is_deeply([map {$_->[1]} @{$b->{_flood_outq}{'#test'}{items}}],['new'],'enqueue reclaims all expired slots');
 is($b->{metrics}{mediabot_antiflood_expired_responses_total},1,'capacity cleanup counts a multi-line response once');
 $now=100;$b=$make->();$b->{_flood_outq}{'#test'}={items=>[['privmsg','legacy']],armed=>0};
 $b->{_global_af}={hits=>[],silenced_until=>$MB1171::Guard::now+500};
 drain_1171($b);$now=219;drain_1171($b);
 is($b->{_flood_outq}{'#test'}{items}[0][3]{expires_at},220,'legacy entry gets a single bounded grace period');
 $now=220;drain_1171($b);
 is_deeply($b->{_flood_outq}{'#test'}{items},[],'legacy retry also expires at its original deadline');
 is($b->{_flood_outq}{'#test'}{armed},0,'expired empty queue is left unarmed');
}

# MB1175: progressive channel credit, independently controlled elapsed time.
{
 no warnings qw(redefine once);
 my $elapsed=100;
 local *Mediabot::IRC::OutputBudget::now=sub {$elapsed};
 local *MB1171::Guard::_af_conf_int=sub {my($b,$k,$d)=@_;$d};
 for my $kind ('privmsg','action') {
  $elapsed=100;
  my $b=bot_1171(5);
  my $send=$kind eq 'action'?\&Mediabot::IRC::Sender::botAction:\&Mediabot::IRC::Sender::botPrivmsg;
  $send->($b,'#test','x'x2200);drain_1171($b) for 1..6;
  is(scalar @{$b->{irc}{wire}},5,"$kind: initial reserve permits a five-line burst");
  $elapsed=105.99;drain_1171($b);
  is(scalar @{$b->{irc}{wire}},5,"$kind: fractional credit cannot admit a whole line early");
  $elapsed=106;drain_1171($b);
  is(scalar @{$b->{irc}{wire}},6,"$kind: one queued line resumes after six seconds, not thirty");
  is(scalar @{$b->{_global_af}{hits}},6,"$kind: progressive admissions still charge the global limit");
  is($b->{_af}{'#test'}{silenced_until},0,"$kind: waiting does not start a penalty");
 }
 $elapsed=100;my $b=bot_1171(5);my $check=\&MB1171::Guard::checkAntiFlood;
 is($check->($b,'#test',3),0,'multi-line response spends three credits atomically');
 $elapsed=106;
 is($check->($b,'#test',3),0,'partial refill can admit another atomic three-line response');
 is($b->{_af}{'#test'}{bucket}{tokens},0,'admitted batch leaves the expected zero balance');
 is($check->($b,'#test',2),1,'an unaffordable batch is refused');
 is(scalar @{$b->{_global_af}{hits}},6,'refused batch does not spend global credit');
 is($b->{_af}{'#test'}{bucket}{tokens},0,'refused batch does not spend channel credit');
 $elapsed=1000;Mediabot::IRC::OutputBudget::refresh($b->{_af}{'#test'},5,30);
 is($b->{_af}{'#test'}{bucket}{tokens},5,'long idle time cannot accumulate more than one reserve');
 $elapsed=100;$b=bot_1171(5);$check->($b,'#test',5);
 my $wall=$MB1171::Guard::now;
 $MB1171::Guard::now+=3600;$b->{_af_params}{'#test'}{ts}=$MB1171::Guard::now;
 is($check->($b,'#test',2),1,'forward wall-clock jump grants no channel credit');
 $MB1171::Guard::now=$wall-3600;$b->{_af_params}{'#test'}{ts}=$MB1171::Guard::now;
 $elapsed=112;
 is($check->($b,'#test',2),0,'backward wall-clock jump does not stop monotonic refill');
 $MB1171::Guard::now=$wall;
 $elapsed=100;$b=bot_1171(5);$check->($b,'#test',5);
 my $st=$b->{_af}{'#test'};
 $elapsed=106;Mediabot::IRC::OutputBudget::refresh($st,10,60);
 is($st->{bucket}{tokens},1,'raising capacity preserves earned credit without a fresh burst');
 $elapsed=112;Mediabot::IRC::OutputBudget::refresh($st,2,12);
 is($st->{bucket}{tokens},2,'lowering capacity clamps after refilling at the previous rate');
 $st->{bucket}{tokens}=0;
 $elapsed=118;Mediabot::IRC::OutputBudget::refresh($st,2,120);
 is($st->{bucket}{tokens},1,'period change applies only after settling the old rate');
 $elapsed=148;Mediabot::IRC::OutputBudget::refresh($st,2,120);
 is($st->{bucket}{tokens},1.5,'new slower rate governs subsequent elapsed time');
 $elapsed=140;Mediabot::IRC::OutputBudget::refresh($st,2,120);
 is_deeply([$st->{bucket}{tokens},$st->{bucket}{at}],[1.5,148],'backward elapsed-clock sample grants nothing and preserves high-water time');
 $elapsed=148;Mediabot::IRC::OutputBudget::refresh($st,2,120);
 is($st->{bucket}{tokens},1.5,'returning to the previous sample cannot double refill');
 $st={nbmsg=>3};Mediabot::IRC::OutputBudget::refresh($st,5,30);
 is($st->{bucket}{tokens},2,'legacy counter migration preserves spent credit conservatively');
 $st={};Mediabot::IRC::OutputBudget::refresh($st,0,0);
 is_deeply([$st->{bucket}{tokens},$st->{bucket}{period}],[0,1],'zero-capacity setting blocks output and zero period cannot divide by zero');
 $st={};Mediabot::IRC::OutputBudget::refresh($st,'NaN','Inf');
 is_deeply([$st->{bucket}{capacity},$st->{bucket}{period}],[5,30],'invalid database numbers use finite defaults');
 # Cleanup must not forget outstanding debt on a deliberately slow channel.
 $elapsed=100;$b=bot_1171(1);$b->{_af_params}{'#test'}{duration}=1000;$check->($b,'#test');
 $elapsed=500;$MB1171::Guard::now+=400;
 $b->{_af_params}{'#quiet'}={ts=>$MB1171::Guard::now,nbmsg_max=>5,duration=>30,timetowait=>300};
 $check->($b,'#quiet');
 ok(exists $b->{_af}{'#test'},'cleanup retains a dormant bucket whose refill period exceeds the state TTL');
 # Expiring a real silence keeps the historical full reset and charges the notice.
 $elapsed=100;$b=bot_1171(1);$check->($b,'#test');$check->($b,'#test');
 $MB1171::Guard::now+=300;$elapsed+=300;
 $b->{_af_params}{'#test'}{ts}=$MB1171::Guard::now;
 is($check->($b,'#test'),0,'existing silence expiry restores a full channel reserve');
 is($b->{_af}{'#test'}{bucket}{tokens},0,'first post-silence admission spends its restored credit');
 $b=bot_1171(5);
 $b->{_af}{'#test'}={nbmsg=>5,first=>$MB1171::Guard::now-300,silenced_until=>$MB1171::Guard::now};
 $b->{_global_af}={hits=>[($MB1171::Guard::now)x19],silenced_until=>0};
 $b->{_af_params}{'#notice'}={ts=>$MB1171::Guard::now,unconfigured=>1};
 local *MB1171::Guard::botPrivmsg=sub {$check->($_[0],'#notice')};
 is($check->($b,'#test'),1,'nested silence-lift notification can consume the last global place');
 is($b->{_af}{'#test'}{bucket}{tokens},5,'late global refusal does not consume channel credit');

}
done_testing;
