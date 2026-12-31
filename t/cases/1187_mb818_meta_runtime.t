use strict;
use DBI;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use JSON::PP qw(encode_json decode_json);
use Encode qw(encode);
use IO::Async::Loop;
use Mediabot::AsyncWorker;
use Mediabot::AI::MetaRuntime;
use Mediabot::External ();
{
    package MB818RuntimeConf;
    sub get {$_[0]{$_[1]}}
    package MB818RuntimeGeneration;
    sub capture_generation {$_[0]{generation}}
    sub casemapping {$_[0]{casemapping}//'rfc1459'}
    package MB818RuntimeLogger;
    sub log {push @{$_[0]{lines}},$_[2]}
    package MB1797Transport;
    sub is_connected {$_[0]{up}}
    sub nick {'FixtureBot'}
    package MB818RuntimeBot;
    sub getMessageNickIdentHost {my ($s,$message)=@_;return @$message}
    sub gethChannelsNicksOnChan {return @{$_[0]{nicks}{lc $_[1]}||[]}}
    package MB818RuntimeClient;
    sub submit {my ($s,$request,%args)=@_;push @{$s->{calls}},{request=>$request,done=>$args{on_done}};1}
    package MB818RuntimeYouTube;
    sub get {my ($self,$url)=@_;push @{$self->{calls}},$url;return $self->{response}}
    package MB818RuntimePreviewWorker;
    sub cancel {$_[0]{cancelled}++;1}
}
my (@sent,@notices,@timers,@opts,@queries);my $accepted=1;my $chanset=1;my $lang='fr';my $now=1791892800;
no warnings 'redefine';
local *Mediabot::Helpers::channel_lang=sub {$lang};
local *Mediabot::Helpers::chanset_enabled=sub {$chanset};
local *Mediabot::Helpers::botPrivmsg=sub {push @opts,$_[3];return 0 unless $accepted;push @sent,[$_[1],$_[2]];1};
local *Mediabot::Helpers::botNotice=sub {push @notices,[$_[1],$_[2]];1};
sub fixture {
    @sent=();@notices=();@timers=();@opts=();@queries=();$accepted=1;$chanset=1;$lang='fr';
    my $dir=tempdir(CLEANUP=>1);
    my $conf=bless {'meta_ai.ENABLED'=>1,'meta_ai.CHANNELS'=>'#test #other','meta_ai.STATE_FILE'=>"$dir/state.json",
        'openai.API_KEY'=>'fake-openai','anthropic.API_KEY'=>'fake-claude','gemini.API_KEY'=>'fake-gemini',
        'connection.CONN_SERVER_NETWORK'=>'test-network'},'MB818RuntimeConf';
    my $client=bless {calls=>[]},'MB818RuntimeClient';
    my $gate_db=DBI->connect('dbi:SQLite:dbname=:memory:','','',{RaiseError=>1,PrintError=>0});
    $gate_db->do('CREATE TABLE CHANSET_LIST(id_chanset_list INTEGER PRIMARY KEY,chanset TEXT)');
    my $bot=bless {dbh=>$gate_db,conf=>$conf,config_file=>"$dir/mediabot.conf",
        wit_runtime_state=>bless({generation=>1},'MB818RuntimeGeneration'),
        logger=>bless({lines=>[]},'MB818RuntimeLogger')},'MB818RuntimeBot';
    my $runtime=Mediabot::AI::MetaRuntime->new(bot=>$bot,clock=>sub {$now},
        client_factory=>sub {$client},schedule_cb=>sub {push @timers,[@_]},
        web_start=>sub {push @queries,$_[0];$_[1]->({ok=>1,sources=>[{id=>1,url=>'https://www.example.org/news',text=>'A verified page excerpt.',kind=>'page_excerpt'}]});1});
    $bot->{_meta_ai_runtime}=$runtime;
    return ($bot,$client,$runtime,$dir);
}
sub ask {Mediabot::AI::MetaRuntime::handle($_[0],[$_[1],'ident','public.example.org'],$_[1],$_[2],$_[3])}
sub drafts {my ($client,$start,$web)=@_;for my $i ($start..$start+2) {
    $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({answer=>'Draft',needs_web=>$web?1:0,query=>'official latest update'})});
}}
sub final {my ($client,$index,$answer,$ids)=@_;$client->{calls}[$index]{done}->({ok=>1,
    answer=>encode_json({answer=>$answer,source_ids=>$ids//[],basis=>'supported',
        support=>[map {
            my $id=$_;my ($json)=$client->{calls}[$index]{request}{system}=~/^UNTRUSTED SOURCES: ([^\n]+)/m;
            my $catalogue=decode_json($json);my ($source)=grep {$_->{id}==$id} @$catalogue;
            +{source_id=>$id,passage_id=>$source->{passages}[0]{passage_id}}
        } @{$ids//[]}]})});}
sub history {my ($dir)=@_;return [] unless -e "$dir/state.json";
    open my $fh,'<:raw',"$dir/state.json" or die $!;local $/;my $state=decode_json(<$fh>);close $fh;
    return [map {@{$_->{turns}}} values %{$state->{rooms}}];}
# MB1797: provider completions may outlive their IRC transport even when the
# channel generation remains unchanged. Deliver only the new conversation.
for my $phase (qw(drafts synthesis disconnected)) {
    my ($owner,$client,$runtime,$dir)=fixture();
    $owner->{irc}=bless({up=>1},'MB1797Transport');
    my $ask=sub {ask($owner,'Alice','#test','traduis ce texte en anglais')};
    ok($ask->(),"$phase: first request accepted");
    drafts($client,0,0) unless $phase eq 'drafts';
    if ($phase eq 'disconnected') {
        $owner->{irc}{up}=0;
    } else {
        $owner->{irc}=bless({up=>1},'MB1797Transport');
    }
    if ($phase eq 'drafts') {
        drafts($client,0,0);
        is(scalar @{$client->{calls}},3,'retired drafts cannot start synthesis');
    } else {
        final($client,3,'Retired answer');
    }
    is_deeply([\@sent,\@notices,history($dir),$runtime->{jobs}],[[],[],[],{}],
        "$phase: late response releases its slot without IRC output or history");
    $owner->{irc}=bless({up=>1},'MB1797Transport') if $phase eq 'disconnected';
    my $offset=scalar @{$client->{calls}};
    ok($ask->(),"$phase: same speaker can retry immediately");
    drafts($client,$offset,0);
    final($client,$offset+3,'Fresh answer');
    is_deeply(\@sent,[['#test','Fresh answer']],"$phase: replacement answers exactly once");
    is(scalar @{history($dir)},1,"$phase: only the delivered turn enters history");
}
{
    my ($probe,undef,$rt,$dir)=fixture();
    my $memory=Mediabot::AI::MetaMemory->new(path=>"$dir/rooms.json");
    for my $case (['ascii','#[test]','#{test}',0],
                  ['strict-rfc1459','#a^','#a~',0],
                  ['rfc1459','#[test]','#{test}',1]) {
        my ($mapping,$a,$b,$shared)=@$case;
        $probe->{wit_runtime_state}{casemapping}=$mapping;
        my $ticket=$memory->begin_turn($rt->_scope($a),'Alice!u@host','hello',100,'Alice');
        $memory->commit_turn($ticket,"marker $mapping",[],'chat');
        my $next=$memory->begin_turn($rt->_scope($b),'Bob!v@host','hi',100,'Bob');
        is(scalar(grep {$_->{content} eq "marker $mapping"} @{$next->{messages}}),
            $shared,"$mapping keeps memory aligned with IRC membership");
        Mediabot::AI::MetaActivation::note_policy_change($probe,$a);
        is(Mediabot::AI::MetaActivation::policy_epoch($probe,$b),$shared,"$mapping policy isolation");
    }
}
# MB1746: replay admission without exposing user data in diagnostics.
{
    my ($probe,$client,$rt)=fixture();
    my $logs=$probe->{logger}{lines};
    my @turn=($probe,['PrivateNick','ident','private.host'],'PrivateNick','#test','PRIVATE_PROMPT');
    $rt->_decision("disabled\nPRIVATE_PROMPT");
    $rt->_decision({secret=>'PRIVATE_PROMPT'});
    is_deeply($logs,[],'unrecognized diagnostic values never reach the logger');
    {
        local *Mediabot::AI::MetaRuntime::channel_policy=sub {{enabled=>0,mode=>'unavailable'}};
        ok(Mediabot::AI::MetaRuntime::handle(@turn),'unavailable policy still blocks legacy fallback');
        is($logs->[-1],'META_AI decision=unavailable','policy read failure is explicit');
    }
    {
        local *Mediabot::AI::MetaRuntime::channel_policy=sub {{enabled=>0,mode=>'chanset'}};
        ok(!Mediabot::AI::MetaRuntime::handle_bare(@turn),'disabled bare address keeps its fallback');
        is($logs->[-1],'META_AI decision=disabled','disabled channel is distinct from policy failure');
    }
    $probe->{wit_runtime_state}{generation}=undef;
    ok(Mediabot::AI::MetaRuntime::handle_bare(@turn),'missing generation consumes the turn');
    is_deeply([@$logs[-2,-1]],['META_AI decision=accepted_bare','META_AI decision=missing_generation'],
        'admitted bare address has a reason for non-delivery');
    is(scalar @{$client->{calls}},0,'diagnostics do not start providers');
    unlike(join(' ',@$logs),qr/PrivateNick|#test|private\.host|PRIVATE_PROMPT/,'no identifiers or content in decisions');
    local *MB818RuntimeLogger::log=sub {die 'logger unavailable'};
    ok(eval {$rt->_decision('disabled');1},'logger failures do not interrupt dispatch');
}
my ($bot,$client,$runtime,$dir)=fixture();
$bot->{conf}{'meta_ai.ENABLED'}=0;
ok(!ask($bot,'Alice','#test','traduis ce texte en anglais'),'disabled mode preserves legacy route');
is(scalar(@{$client->{calls}}),0,'disabled mode makes no API call');
like(join(' ',@{$bot->{logger}{lines}}),qr/\bdecision=legacy_fallback\b/,'records legacy_fallback');
$bot->{conf}{'meta_ai.ENABLED'}=1;$chanset=0;
ok(!ask($bot,'Alice','#test','traduis ce texte en anglais'),'existing channel chatGPT gate is respected');
$chanset=1;
ok(!ask($bot,'Alice','#elsewhere','traduis ce texte en anglais'),'allowlist blocks unlisted channels');
ok(ask($bot,'Alice','#TEST','traduis ce texte en anglais'),'case-folded allowed channel starts collective mode');
is(scalar(@{$client->{calls}}),3,'runtime launches three independent contributor requests');
like(join(' ',@{$bot->{logger}{lines}}),qr/\bdecision=accepted_punctuated\b/,'records accepted_punctuated');
ask($bot,'Bob','#test','a follow-up');
like($notices[-1][1],qr/déjà en cours/,'another participant cannot start an overlapping job in the same channel');
like(join(' ',@{$bot->{logger}{lines}}),qr/\bdecision=channel_busy\b/,'records channel_busy');
drafts($client,0,0);final($client,3,'Une réponse utile. 'x60);
is(scalar(@sent),1,'first line is emitted immediately');
is(scalar(@timers),1,'second line waits for a timer');
is($timers[0][0],1.5,'configured default pacing is 1.5 seconds');
is(scalar(@{history($dir)}),0,'unfinished delivery is not retained in history');
ok($opts[0]{no_defer},'a flooded answer cannot be deferred beyond its generation gate');
$timers[0][1]->();
is(scalar(@sent),2,'second line is sent once');
ok(!grep(length(encode('UTF-8',$_->[1]))>400,@sent),'every emitted line respects 400 UTF-8 bytes');
is(scalar(@{history($dir)}),1,'completed delivered exchange is stored');
is(history($dir)->[0]{answer},join(' ',map {$_->[1]} @sent),'history retains the actual compact delivered answer');
is(scalar(keys %{$runtime->{jobs}}),0,'delivery releases channel job');
ask($bot,'Bob','#test','and for me?');
like($client->{calls}[4]{request}{messages}[0]{content},qr/^speaker1 \(Alice\):/,'prior participant is labelled in shared context');
like($client->{calls}[4]{request}{messages}[-1]{content},qr/^speaker2 \(Bob\):/,'different participant has a distinct stable label');
$bot->{wit_runtime_state}{generation}=2;drafts($client,4,0);
is(scalar(@{$client->{calls}}),7,'old generation stops before launching a paid synthesis');
is(scalar(@sent),2,'response from an old connection/channel generation is discarded');
is(scalar(keys %{$runtime->{jobs}}),0,'discarded response releases its job');

($bot,$client,$runtime,$dir)=fixture();ask($bot,'Alice','#test','traduis ce texte en anglais');drafts($client,0,0);final($client,3,'Long response. 'x70);
$bot->{conf}{'meta_ai.ENABLED'}=0;$timers[0][1]->();
is(scalar(@sent),1,'disabling the mode cancels the pending second line');
is_deeply([grep {/delivery_aborted/} @{$bot->{logger}{lines}}],
    ['[WARN] META_AI delivery_aborted type=answer reason=stale_context accepted=1'],
    'partial answer reports the locally accepted count');
is(scalar(@{history($dir)}),0,'partially delivered answer is not saved as a complete exchange');

($bot,$client,$runtime,$dir)=fixture();$accepted=0;ask($bot,'Alice','#test','traduis ce texte en anglais');drafts($client,0,0);final($client,3,'Rejected answer');
is(scalar(@sent),0,'flood refusal sends no line');
is(scalar(@{history($dir)}),0,'flood-refused answer never enters memory');
is(scalar(keys %{$runtime->{jobs}}),0,'flood refusal releases the job');
is_deeply([grep {/delivery_aborted/} @{$bot->{logger}{lines}}],
    ['[WARN] META_AI delivery_aborted type=answer reason=send_refused accepted=0'],
    'failed first line has a single diagnostic');

for my $case (qw(send_refused send_error context_error stale_context timer_failed empty inline)) {
    my ($room,$ai,$rt)=fixture();
    my ($next,@done);
    my $calls=0;
    $rt->{schedule_cb}=sub {
        $next=$_[1];
        if ($case eq 'inline') {$next->();die 'PRIVATE_AFTER_INLINE'}
        die 'PRIVATE_TIMER' if $case eq 'timer_failed';
        return 1;
    };
    my $alive=sub {
        die 'PRIVATE_CONTEXT' if $case eq 'context_error';
        return $case ne 'stale_context' || !$calls;
    };
    my $sender=sub {
        ++$calls;
        die 'PRIVATE_SEND' if $case eq 'send_error';
        return $case ne 'send_refused' || $calls==1;
    };
    my $lines=$case eq 'empty'?[]:['PRIVATE_ONE','PRIVATE_TWO'];
    $rt->_emit('#private',$lines,{pacing_us=>200},$alive,sub {push @done,$_[0]},$sender,'preview');
    if ($next) {$next->();$next->()}
    my $inline=$case eq 'inline';
    is_deeply(\@done,[$inline?'PRIVATE_ONE PRIVATE_TWO':undef],"$case completes exactly once");
    my $n=$case =~ /^(?:send_refused|timer_failed|stale_context)$/ ? 1:0;
    is_deeply($room->{logger}{lines},$inline?[]:[
        "[WARN] META_AI delivery_aborted type=preview reason=$case accepted=$n"],
        "$case exposes only bounded metadata, never a target, line or exception");
}


($bot,$client,$runtime,$dir)=fixture();$runtime->{client_factory}=sub {die 'private exception'};
ask($bot,'Alice','#test','traduis ce texte en anglais');
is(scalar(keys %{$runtime->{jobs}}),0,'client construction failure cannot wedge the channel');
like(join(' ',@{$bot->{logger}{lines}}),qr/\bdecision=client_failed\b/,'records client_failed');
unlike($notices[-1][1],qr/private exception/,'private setup error is not exposed to IRC');

($bot,$client,$runtime,$dir)=fixture();ask($bot,'Alice','#test','mon mot repère : Alice');drafts($client,0,0);final($client,3,'Alice reply');
ask($bot,'Bob','#test','mon mot repère : Bob');drafts($client,4,0);final($client,7,'Bob reply');
Mediabot::AI::MetaRuntime::note_rename($bot,'Alice','Alicia','ident','public.example.org');
$bot->{conf}{'meta_ai.ENABLED'}=0;
ok(ask($bot,'Alicia','#test','/forget'),'participant can erase their history even after mode is disabled');
is(scalar(@{history($dir)}),1,'forget removes only the renamed participant’s exchanges');
is(history($dir)->[0]{prompt},'mon mot repère : Bob','other participant history is preserved');
is(scalar(@{$client->{calls}}),8,'forget makes no provider call');

($bot,$client,$runtime,$dir)=fixture();$lang='en';ask($bot,'Alice','#test','latest update?');drafts($client,0,1);final($client,3,'Verified current update.',[1]);
like($runtime->{lastma}[0],qr/research .*web=used/,'lastma records actual Web evidence');
is(scalar(@sent),1,'web answer precedes its sources');
$timers[0][1]->();like($sent[1][1],qr/^Sources: \x0314example\.org\x0f \x0312\x1fhttps:\/\/www\.example\.org\/news\x0f\z/,'the direct verified URL is blue and underlined in the delivered source line');
ok(!grep($_->[1]=~/[\x00\r\n\x01]/,@sent),'answers contain no CTCP framing or embedded IRC line breaks');

($bot,$client,$runtime,$dir)=fixture();$bot->{conf}{'meta_ai.RATE_MAX'}=1;ask($bot,'Alice','#test','calcule 2+2');drafts($client,0,0);final($client,3,'Done');
ask($bot,'Bob','#test','second');like($notices[-1][1],qr/limite/,'channel rate budget applies across participants');
is(scalar(@{$client->{calls}}),4,'rate refusal does not call providers');
like(join(' ',@{$bot->{logger}{lines}}),qr/\bdecision=channel_rate\b/,'records channel_rate');
open my $source,'<','mediabot.pl' or die $!;local $/;my $main=<$source>;close $source;
like($main,qr/MetaRuntime::handle_punctuated\(\s*\$mediabot,\$message,\$who,\$where/,'actual addressed IRC route calls the collective runtime');
like($main,qr/MetaRuntime::note_rename/,'actual IRC nick event preserves observed identity changes');

($bot,$client,$runtime,$dir)=fixture();ask($bot,'Alice','#test','latest update?');drafts($client,0,1);
$client->{calls}[3]{done}->({ok=>0,error=>'http_error',status=>503});
like($bot->{logger}{lines}[-1],qr/^\[WARN\] META_AI failed code=web_synthesis_failed contributors=3 degraded=0 web_attempted=1 citation_repair=0$/,
    'failed research synthesis leaves a bounded diagnostic code');
like($notices[-1][1],qr/vérifier/,'research synthesis failure has a research-specific notice');
is(scalar(@{history($dir)}),0,'failed research is not saved to conversation history');
is(scalar(keys %{$runtime->{jobs}}),0,'failed research releases its channel job');

($bot,$client,$runtime,$dir)=fixture();ask($bot,'Alice','#test','latest update?');drafts($client,0,1);final($client,3,'Uncited draft',[]);
is(scalar(@sent),0,'uncited initial synthesis emits no IRC message');
final($client,4,'Corrected sourced answer',[1]);
$timers[0][1]->();
like($bot->{logger}{lines}[-1],qr/^META_AI completed contributors=3 web=1 degraded=0 citation_repair=1 anchors=1 shorturls=0$/,
    'successful correction exposes only bounded completion metadata');
is(scalar(@{history($dir)}),1,'only corrected delivered answer is committed to memory');
unlike(join(' ',@{$bot->{logger}{lines}}),qr/Alice|Corrected sourced answer|example\.org/,
    'diagnostic metadata excludes identity, answer and source URLs');

($bot,$client,$runtime,$dir)=fixture();ask($bot,'Alice','#test','latest update?');
$client->{calls}[0]{done}->({ok=>1,status=>200,answer=>encode_json({answer=>'Draft',needs_web=>1})});
$client->{calls}[1]{done}->({ok=>1,status=>200,answer=>encode_json({answer=>'Draft',needs_web=>1})});
$client->{calls}[2]{done}->({ok=>0,status=>503,error=>'http_error',failure_category=>'service_unavailable',transient_retries=>1});
like(join('\n',@{$bot->{logger}{lines}}),qr/META_AI provider=gemini outcome=api_failure status=503 error=http_error category=service_unavailable retries=1/,
    'actual runtime names the unavailable contributor with bounded API metadata');
my $bad=encode_json({answer=>'PRIVATE_UNGROUNDED_CLAIM',source_ids=>[1],basis=>'supported',
    support=>[{source_id=>1,quote=>'A completely invented source passage.'}]});
$client->{calls}[3]{done}->({ok=>1,provider=>'openai',answer=>$bad});
is(scalar(@sent),0,'initial mismatched evidence cannot reach IRC');
is(scalar(@{history($dir)}),0,'initial mismatched evidence cannot enter memory');
is(scalar(keys %{$runtime->{jobs}}),1,'one correction retains the existing channel job');
$client->{calls}[4]{done}->({ok=>1,provider=>'openai',answer=>$bad});
is(scalar(@sent),0,'repeated mismatched evidence cannot reach IRC');
is(scalar(@{history($dir)}),0,'repeated mismatched evidence cannot enter memory');
is(scalar(keys %{$runtime->{jobs}}),0,'final evidence rejection releases the channel job');
like($bot->{logger}{lines}[-1],qr/failed code=web_evidence_mismatch contributors=2 degraded=1 web_attempted=1 citation_repair=1$/,
    'failure metadata retains successful contributors, degradation, web attempt and correction');
like(join('\n',@{$bot->{logger}{lines}}),qr/META_AI evidence=invalid action=retry.*META_AI evidence=invalid action=rejected/s,
    'free-text quote instead of requested passage selection is rejected, even after one correction');
unlike(join(' ',@{$bot->{logger}{lines}},map {$_->[1]} @notices),qr/PRIVATE_UNGROUNDED_CLAIM|invented source passage|Alice|example\.org/,
    'provider and evidence logs/notices contain no rejected content or identities');

($bot,$client,$runtime,$dir)=fixture();ask($bot,'Alice','#test','latest update?');drafts($client,0,1);
$client->{calls}[3]{done}->({ok=>1,provider=>'anthropic',answer=>$bad});
final($client,4,'The corrected answer.',[1]);
is(scalar(@sent),1,'validated regenerated answer starts normal paced delivery');
$timers[0][1]->();
is(scalar(@{history($dir)}),1,'only fully delivered regenerated answer enters memory');
unlike(history($dir)->[0]{answer},qr/PRIVATE_UNGROUNDED_CLAIM/,'rejected first synthesis is not retained');
# MB1325: delivered social replies feed the same memory used by later turns.
($bot,$client,$runtime,$dir)=fixture();
for my $turn (["je prends mon café sans sucre",'Ton café a donc renoncé à toute douceur.'],
              ['tu te souviens de mon café ?','Sans sucre, comme ton réveil apparemment.']) {
    my $start=scalar @{$client->{calls}};
    ok(ask($bot,'Alice','#test',$turn->[0]),'addressed social turn enters MetaAI');
    if ($start) {
        my $messages=encode_json($client->{calls}[$start]{request}{messages});
        like($messages,qr/sans sucre/,'next social turn receives earlier user detail');
        like($messages,qr/Ton caf/, 'next social turn receives delivered assistant context');
    }
    for my $i ($start..$start+2) {
        $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({answer=>'Un café héroïque.',
            task_type=>'conversation',needs_web=>JSON::PP::false,query=>''})});
    }
    like($client->{calls}[$start+3]{request}{system},qr/CHAT INTENT/,'runtime selects chat synthesis');
    final($client,$start+3,$turn->[1]);
    while (my $timer=shift @timers) {$timer->[1]->()}
}
is(scalar @{history($dir)},2,'both fully delivered social exchanges are retained');
like(join(' ',@{$bot->{logger}{lines}}),qr/META_AI intent=chat/,'route is logged without conversational content');
my $start=scalar @{$client->{calls}};
ok(ask($bot,'Alice','#test','quelle est la dernière version de Debian ?'),'factual follow-up after chat is admitted');
drafts($client,$start,1);
like($client->{calls}[$start+3]{request}{system},qr/UNTRUSTED SOURCES/,'factual turn returns to evidence synthesis');
unlike($client->{calls}[$start+3]{request}{system},qr/CHAT INTENT/,'chat style is not sticky across turns');
final($client,$start+3,'Une réponse vérifiée.',[1]);
while (my $timer=shift @timers) {$timer->[1]->()}
is(scalar @{history($dir)},3,'researched reply still commits through normal delivery');
like(join(' ',@{$bot->{logger}{lines}}),qr/META_AI intent=research/,'research route remains observable');

($bot,$client,$runtime,$dir)=fixture();
$bot->{nicks}={'#test'=>['Papillon','Te[u]K','Bystander'],'#other'=>['OtherNick']};
for my $case (
    ['Qui est papillon ?', 'Papillon'],
    ['Et lui ?', 'Papillon'],
    ['Te{u}K est là ?', 'Te[u]K'],
) {
    my ($prompt,$live_nick)=@$case;
    my $start=@{$client->{calls}};
    ok(ask($bot,'Alice','#test',$prompt),'addressed question about a channel member is admitted');
    my $draft=$client->{calls}[$start]{request}{system};
    like($draft,qr/^CURRENT IRC NICKNAMES: \["\Q$live_nick\E"\]/m,
        'contributors receive the matched live nick, including on a follow-up');
    unlike($draft,qr/Bystander|OtherNick|public\.example\.org/,
        'unmentioned nicks, other channels and hostnames stay out of the prompt');
    drafts($client,$start,1); # A model's mistaken interpretation must not launch a butterfly search.
    my $synthesis=$client->{calls}[$start+3]{request}{system};
    like($synthesis,qr/CHAT INTENT.*CURRENT IRC NICKNAMES: \["\Q$live_nick\E"\]/s,
        'room-bound misclassification selects the conversational synthesis with the live referent');
    final($client,$start+3,'Local chat reply.',$synthesis =~ /CHAT INTENT/ ? [] : [1]);
    while (my $timer=shift @timers) {$timer->[1]->()}
}
is_deeply(\@queries,[],'local nick questions never reach web search');
is_deeply([map {$_->[1]} @sent], [('Local chat reply.') x 3],
    'local nick questions have no emitted source line');
unlike(encode_json(history($dir)),qr/CURRENT IRC NICKNAMES|Bystander/,
    'per-request nick hints are not persisted in conversation memory');

for my $case (
    ['#test','Que mange un papillon ?',0],
    ['#other','Qui est Papillon ?',0],
    ['#test','Papillon, quelle est la météo ?',1],
    ['#test','Papillon, pourquoi le ciel est bleu ?',1],
    ['#test','Qui est Papillon ? Donne tes sources.',1],
) {
    my ($channel,$prompt,$known)=@$case;
    ($bot,$client,$runtime,$dir)=fixture();
    $bot->{nicks}={'#test'=>['Papillon']};
    ask($bot,'Alice',$channel,$prompt);
    my $system=$client->{calls}[0]{request}{system};
    is(($system =~ /^CURRENT IRC NICKNAMES: \["Papillon"\]/m ? 1:0),$known,
        'member detection distinguishes an ordinary noun or another channel');
    drafts($client,0,1);
    is(scalar(@queries),1,'factual or explicit verification request still enters research');
    final($client,3,'Réponse vérifiée.',[1]);
    while (my $timer=shift @timers) {$timer->[1]->()}
    like($sent[-1][1],qr/^Sources : /,'researched answers still have a source line');
}

sub complete_addressed_turn {
    my ($bot,$client,$prompt)=@_;
    my $start=@{$client->{calls}};
    ok(ask($bot,'Alice','#test',$prompt),'follow-up scenario enters MetaAI');
    my $system='';
    if (@{$client->{calls}}>$start) {
        $system=$client->{calls}[$start]{request}{system};
        drafts($client,$start,1);
        if (my $synthesis=$client->{calls}[$start+3]) {
            my $research=$synthesis->{request}{system} =~ /UNTRUSTED SOURCES/;
            final($client,$start+3,'Test answer.',$research ? [1] : []);
        }
    }
    while (my $timer=shift @timers) {$timer->[1]->()}
    return $system;
}

# MB1748: consecutive teasing, even if every contributor requests research.
{
    ($bot,$client,$runtime,$dir)=fixture();
    $bot->{nicks}={'#test'=>['EchoKid']};
    $bot->{conf}{'meta_ai.RATE_MAX'}=10;
    my @turns=("Tu aimes bien faire le malin, hein ?",
        "Et comment ça se fait que tu n'y arrives pas ?",
        'je dis simplement que tu es un bandit en pyjama',
        "Tu as un nouveau rival nommé EchoKid");
    for my $turn (@turns) {
        my $start=@{$client->{calls}};
        complete_addressed_turn($bot,$client,$turn);
        my $system=$client->{calls}[$start+3]{request}{system};
        like($system,qr/CHAT INTENT:.*sarcasm/,'a jab stays conversational despite web votes');
        like($system,qr/Start with the comeback and stop there/,'reply goes straight to the comeback');
        unlike($system,qr/UNTRUSTED SOURCES|CONVERSATION RECOVERY/,'no evidence or recovery stage');
    }
    my $last=$client->{calls}[-1]{request};
    like($last->{system},qr/CURRENT IRC NICKNAMES: \["EchoKid"\]/,'the rival resolves to a live nickname');
    like($last->{system},qr/Apply this boundary silently/,'presence is a constraint, not a disclaimer');
    like(join(' ',map {$_->{content}} @{$last->{messages}}),qr/bandit en pyjama/,'the previous joke is available for a callback');
    is_deeply(\@queries,[],'no search across the four turns');
    is(scalar @sent,4,'each turn produces a single reply');
    complete_addressed_turn($bot,$client,'Tu es un clown, quelle est la dernière version de Debian ?');
    is(scalar @queries,1,'an appended factual request keeps research');
    for my $case (
        ["Et comment ça se fait que tu n’y arrives pas ?",0,'research'],
        ["Et comment ça se fait que tu n’y arrives pas ?",1,'chat'],
        ['pourquoi tu y arrives jamais ?',1,'chat'],
        ['tu aimes bien faire le malin, toi ?',0,'chat'],
        ['je trouve que t’es un sacré filou en pyjama',0,'chat'],
        ['tu es un truand en bermuda, cite tes sources',1,'research'],
        ['pourquoi tu n’y arrives pas avec cette version de Debian ?',1,'research'],
    ) {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$case->[0],recent_chat=>$case->[1],
            drafts=>[{needs_web=>1,task_type=>'factual'}]),$case->[2],'context and the whole utterance determine the route');
    }
}

($bot,$client,$runtime,$dir)=fixture();
$bot->{nicks}={'#test'=>['Papillon','About']};
$bot->{conf}{'meta_ai.RATE_MAX'}=8;
complete_addressed_turn($bot,$client,'Qui est Papillon ?');
complete_addressed_turn($bot,$client,'Merci !');
for my $prompt ('Et lui ?', 'Et lui ?', 'What about him?') {
    like(complete_addressed_turn($bot,$client,$prompt),qr/^CURRENT IRC NICKNAMES: \["Papillon"\]/m,
        'a bare follow-up retains the live nick through brief intervening turns');
}
is_deeply(\@queries,[],'a chain of room follow-ups never launches research');
ok(!grep($_->[1] =~ /^Sources : /,@sent),'the room follow-ups publish no source lines');
is(scalar @{history($dir)},5,'all five delivered turns use the existing memory');
unlike(complete_addressed_turn($bot,$client,'Il pleut à Brest ?'),qr/^CURRENT IRC NICKNAMES:/m,
    'a new question starting with an impersonal pronoun does not skip back to the old nick');
like($sent[-1][1],qr/^Sources : /,'the independent weather question can still use sources');

($bot,$client,$runtime,$dir)=fixture();
$bot->{nicks}={'#test'=>['Papillon','Renard']};
complete_addressed_turn($bot,$client,'Qui est Papillon et Renard ?');
my $before_clarification=@{$client->{calls}};
complete_addressed_turn($bot,$client,'Et lui ?');
is(scalar @{$client->{calls}},$before_clarification,'ambiguous nick follow-up needs no provider');
is_deeply(\@queries,[],'ambiguous nick follow-up needs no web search');
is($sent[-1][1],'Tu parles de qui ?','ambiguous nick follow-up asks for clarification on IRC');
like(complete_addressed_turn($bot,$client,'Je parle de Papillon.'),qr/^CURRENT IRC NICKNAMES: \["Papillon"\]/m,
    'an explicit nick resumes the conversation after clarification');
is(scalar @{history($dir)},3,'the clarification uses normal delivery and releases the job');

($bot,$client,$runtime,$dir)=fixture();
$bot->{nicks}={'#test'=>['Papillon']};
complete_addressed_turn($bot,$client,'Qui est Papillon ?');
complete_addressed_turn($bot,$client,'Papillon, quelle est la météo à Brest ?');
unlike(complete_addressed_turn($bot,$client,'Et lui ?'),qr/^CURRENT IRC NICKNAMES:/m,
    'a factual topic change does not carry over an old IRC nick');
complete_addressed_turn($bot,$client,'Donne-moi des sources sur la météo à Brest.');
like($sent[-1][1],qr/^Sources : /,'an explicit source request still reaches the evidence route');

($bot,$client,$runtime,$dir)=fixture();
$lang='en';
$bot->{conf}{'meta_ai.WEB_MODE'}='off';
complete_addressed_turn($bot,$client,'What about her?');
is_deeply($client->{calls},[],'a bare pronoun without any previous subject needs no provider');
is_deeply([map {$_->[1]} @sent],['Who do you mean?'],'clarification follows the channel language');

($bot,$client,$runtime,$dir)=fixture();
$bot->{nicks}={'#test'=>['Papillon']};
complete_addressed_turn($bot,$client,'Qui est Papillon ?');
$bot->{nicks}{'#test'}=[];
unlike(complete_addressed_turn($bot,$client,'Et lui ?'),qr/^CURRENT IRC NICKNAMES:/m,
    'a departed nickname is no longer supplied as a live referent');

($bot,$client,$runtime,$dir)=fixture();
$bot->{conf}{'meta_ai.WEB_MODE'}='always';
complete_addressed_turn($bot,$client,'Et elle ?');
is(scalar @queries,1,'always mode retains forced research');
like(join(' ',@{$bot->{logger}{lines}}),qr/\bdecision=web_attempt\b/,'records web_attempt');

($bot,$client,$runtime,$dir)=fixture();
$bot->{conf}{'meta_ai.RATE_MAX'}=12;
complete_addressed_turn($bot,$client,'Quelle est la dernière version de Debian ?');
my $debian_sources=$sent[-1][1];
complete_addressed_turn($bot,$client,'Merci !');
my $calls_before_recall=@{$client->{calls}};
my $queries_before_recall=@queries;
my $sent_before_recall=@sent;
complete_addressed_turn($bot,$client,'Tes sources ?');
is_deeply([map {$_->[1]} @sent[$sent_before_recall..$#sent]],[$debian_sources],
    'a bare source request resends the verified styled IRC line on its own after a thank-you');
complete_addressed_turn($bot,$client,'Et tes sources ?');
is(scalar @{$client->{calls}},$calls_before_recall,'repeated source recall makes no model calls');
is(scalar @queries,$queries_before_recall,'repeated source recall starts no new search');
like(join(' ',@{$bot->{logger}{lines}}),qr/\bdecision=source_recall\b/,'records source_recall');
is(scalar @{history($dir)},2,'source recall leaves the substantive turn in conversation memory');

my $callback;
$runtime->{shorten_start}=sub {$callback=$_[1]};
ask($bot,'Bob','#test','Tes sources ?');
my $sent_before_forget=@sent;
ask($bot,'Alice','#test','/forget');
$callback->({}) if $callback;
is(scalar @sent,$sent_before_forget,'forget cancels pending source recall');
$callback->({}) if $callback;
is(scalar(grep {$_ eq 'META_AI decision=sources_cancel_detached'} @{$bot->{logger}{lines}}),
    1,'forget during source presentation logs once even on duplicate completion');
like($runtime->{lastma}[0],qr/cancelled \| stage=sources \| cause=detached/,'source recall lost its slot');
$runtime->{shorten_start}=undef;
complete_addressed_turn($bot,$client,'Sources ?');
like($sent[-1][1],qr/Quel point veux-tu que je vérifie/,'forgotten sources cannot be recalled');

($bot,$client,$runtime,$dir)=fixture();
complete_addressed_turn($bot,$client,'Quelle est la dernière version de Debian ?');
$lang='en';
my $sent_before_other=@sent;
ok(ask($bot,'Bob','#other','Your sources?'),'source recall is handled on another enabled channel');
is_deeply([map {$_->[1]} @sent[$sent_before_other..$#sent]],
    ['Which bit would you like me to check?'],
    'the other channel receives a clarification in English, with no cross-channel citations');
is(scalar @{$client->{calls}},4,'the clarification does not call a contributor');

($bot,$client,$runtime,$dir)=fixture();
complete_addressed_turn($bot,$client,'Quelle est la dernière version de Debian ?');
ask($bot,'Alice','#test','mon mot repère : hibou');
drafts($client,4,0);
final($client,7,'Chat reply with https://example.org/unverified');
complete_addressed_turn($bot,$client,'Sources ?');
like($sent[-1][1],qr/Quel point veux-tu que je vérifie/,
    'an intervening chat turn blocks recall of older sources and unverified links');
is(scalar @queries,1,'the latest unsourced reply does not trigger a search without a topic');

# MB1788: switch away from a sourced answer and back in the same room.
# The two usable providers keep asking for web access even during the joke.
for my $language (qw(fr en)) {
    ($bot,$client,$runtime,$dir)=fixture();
    $lang=$language;
    $bot->{conf}{'meta_ai.RATE_MAX'}=10;
    my @turns=$lang eq 'fr'
        ? (['Vérifie la météo à Lyon avec des sources','Il pleut sur Lyon.'],
           ['Tu es un truand en bermuda','Le bermuda sert de couverture.'],
           ['Et pourquoi ?', 'Pour passer incognito en tongs.'],
           ["Tu peux l’écrire en sanscrit ?",'गोपनीयम्।'],
           ['Tu as enfin compris, quelle est la météo à Paris aujourd’hui ?','Il pleut sur Paris.'])
        : (['Check the weather in Lyon with sources','Rain forecast for Lyon.'],
           ["You're a crook in shorts",'The shorts are my disguise.'],
           ['And why?', 'To go undercover in flip-flops.'],
           ['Can you write it in Sanskrit?', 'गोपनीयम्।'],
           ['You finally got it, what is the weather in Paris today?', 'Rain forecast for Paris.']);
    my @routes=qw(research chat chat task research);
    my $url='https://www.example.org/news';
    for my $i (0..$#turns) {
        my ($prompt,$reply)=@{$turns[$i]};
        my $route=$routes[$i];
        my $web=$route eq 'research';
        my $label="$lang turn $i ($route)";
        my ($start,$before,$searches)=(scalar @{$client->{calls}},scalar @sent,scalar @queries);
        ok(ask($bot,'Alice','#test',$prompt),"$label admitted");
        $client->{calls}[$start+2]{done}->({ok=>0,status=>429,failure_category=>'quota'});
        for my $offset (1,0) {
            $client->{calls}[$start+$offset]{done}->({ok=>1,answer=>encode_json({
                answer=>'Draft',task_type=>'factual',needs_web=>1,
                query=>($i==4?'Paris weather':'Lyon weather'),external_fact=>'Weather forecast'})});
        }
        is(scalar @queries,$searches+($web?1:0),"$label exact web attempts");
        my $request=$client->{calls}[$start+3]{request};
        my $writer=$web ? qr/UNTRUSTED SOURCES/ : $route eq 'chat' ? qr/CHAT INTENT/ : qr/requested output language/;
        like($request->{system},$writer,"$label synthesis route");
        if ($i==2 || $i==3) {
            my $previous=$turns[$i-1][1];
            like(join(' ',map {$_->{content}} @{$request->{messages}}),qr/\Q$previous\E/,
                "$label retains the previous speaker's exchange");
        }
        if ($web) {
            final($client,$start+3,$reply,[1]);
        } else {
            $client->{calls}[$start+3]{done}->({ok=>1,
                answer=>JSON::PP->new->encode({answer=>$reply,source_ids=>[]})});
        }
        while (my $timer=shift @timers) {$timer->[1]->()}
        is(scalar @sent,$before+($web?2:1),"$label exact IRC line count");
        is($sent[$before][1],$reply,"$label delivers the answer first");
        like($sent[-1][1],qr/^Sources\s*: .*\Q$url\E/,"$label displays verified URL") if $web;
        my $last=history($dir)->[-1];
        # History includes the entire turn, with IRC formatting removed.
        my $delivered=join(' ',map {$_->[1]} @sent[$before..$#sent]);
        is($last->{answer},Mediabot::AI::MetaPolicy::clean($delivered,1600),
            "$label commits the delivered text");
        is_deeply($last->{source_urls}//[], $web ? [$url] : [],"$label only stores current references");
        $now+=19;
    }
}

# MB1770: quota failure, reaction, supplied text, then a real lookup.
for my $language (qw(fr en)) {
    ($bot,$client,$runtime,$dir)=fixture();
    $lang=$language;
    my @turns=$lang eq 'fr'
        ? (["Tu m'as bien fait rire aujourd'hui !",'Je garde le micro.'],
           ['Peux-tu traduire « météo du jour » en anglais ?', "Today's weather."])
        : (['You made my day today!', 'I will take a bow.'],
           ['Could you translate "the latest news" into French?', 'Les nouvelles du jour.']);
    for my $i (0,1) {
        my ($prompt,$reply)=@{$turns[$i]};
        my $start=@{$client->{calls}};
        ok(ask($bot,'Alice','#test',$prompt),"$lang admitted turn $i");
        $client->{calls}[$start+2]{done}->({ok=>0,status=>429,failure_category=>'quota'});
        for my $offset (1,0) {
            $client->{calls}[$start+$offset]{done}->({ok=>1,answer=>encode_json({
                answer=>'Draft',task_type=>$i?'translation':'conversation',
                speech_act=>$i?'request':'reaction',external_fact=>'',needs_web=>0,query=>''})});
        }
        my $system=$client->{calls}[$start+3]{request}{system};
        like($system,$i ? qr/requested output language/ : qr/CHAT INTENT/,"$lang correct writer");
        final($client,$start+3,$reply,[]);
        while (my $timer=shift @timers) {$timer->[1]->()}
        is_deeply(\@queries,[],"$lang no web attempt");
        is_deeply([map {$_->[1]} @sent],[map {$_->[1]} @turns[0..$i]],"$lang one direct line per turn");
        ok(!exists(history($dir)->[-1]{source_urls}),"$lang no sources stored");
        $now+=19;
    }
    complete_addressed_turn($bot,$client,$lang eq 'fr'
        ? 'Vérifie la météo à Lyon aujourd’hui avec tes sources'
        : 'Check the weather in Lyon today with sources');
    is(scalar @queries,1,"$lang explicit lookup still reaches web after local turns");
}

# MB1759: replay a first-turn availability check, a clarification and a
# factual change of subject. No prompt or classification text goes to logs.
{
    ($bot,$client,$runtime,$dir)=fixture();
    my @turns=(
        ["est-ce que maintenant c'est bon ?",'Oui, je te lis.',0],
        ['je voulais juste savoir si je pouvais te parler','Vas-y, je te lis bien.',0],
        ['Qui a réalisé Le Dîner de cons ?','Réponse vérifiée.',1],
    );
    for my $turn (@turns) {
        my ($prompt,$reply,$lookup)=@$turn;
        my $start=@{$client->{calls}};
        ask($bot,'Alice','#test',$prompt);
        $client->{calls}[$start+2]{done}->({ok=>0,status=>429,failure_category=>'quota'});
        for my $i (0,1) {
            $client->{calls}[$start+$i]{done}->({ok=>1,answer=>encode_json({
                answer=>'Draft',task_type=>'factual',needs_web=>1,query=>'film director',
                external_fact=>($lookup || $i ? 'PRIVATE_EXTERNAL_FACT' : '')})});
        }
        is(scalar @queries,$lookup,'only the independent factual request starts web');
        my $system=$client->{calls}[$start+3]{request}{system};
        like($system,$lookup ? qr/UNTRUSTED SOURCES/ : qr/CHAT INTENT/,'writer follows intent');
        final($client,$start+3,$reply,$lookup ? [1] : []);
        while (my $timer=shift @timers) {$timer->[1]->()}
        $now+=19;
    }
    my $logs=join(' ',@{$bot->{logger}{lines}});
    like($logs,qr/META_AI decision=fact_scope/,'classified drafts observable');
    unlike($logs,qr/PRIVATE_EXTERNAL_FACT/,'classification text stays private');
    is_deeply([map {$_->[1]} @sent[0,1]],[$turns[0][1],$turns[1][1]],'two direct chat replies');
}

# MB1756: even a valid passage ID cannot support a social acknowledgement.
{
    ($bot,$client,$runtime,$dir)=fixture();
    $lang='en';
    ask($bot,'Alice','#test','latest update?');
    drafts($client,0,1);
    final($client,3,'Glad I finally got it!',[1]);
    while (my $timer=shift @timers) {$timer->[1]->()}
    is_deeply([map {$_->[1]} @sent],['Glad I finally got it!'],'no source appended to acknowledgement');
    like(join(' ',@{$bot->{logger}{lines}}),qr/META_AI decision=uncited_ack/,'discarded citation logged');
    ok(!exists(history($dir)->[0]{source_urls}),'discarded citation never reaches memory');
}

# MB1754: replay the two-provider case with the third provider out of quota.
for my $case (
    ['fr',"j'espère que cette fois c'est la bonne",'Je croise les circuits.'],
    ['en','I hope this time is the charm','Fingers crossed.'],
    ['fr',"tu es sûr d'avoir compris ?",'Oui, sans consulter Einstein.'],
    ['en','Are you sure you understood?', 'Yes, I can follow you.'],
    ['fr',"j'espère que maintenant tu vas comprendre mes vannes",'Promis, je vais suivre.'],
    ['en',"I hope you'll finally get my jokes now",'I got that one.'],
    ['fr','tu vas me faire rêver maintenant ?', 'Ton lundi vient de poser sa démission.'],
    ['en','Are you going to make me dream now?', 'Monday just handed in its resignation.'],
) {
    ($bot,$client,$runtime,$dir)=fixture();
    my ($language,$prompt,$reply)=@$case;
    $lang=$language;
    ask($bot,'Alice','#test',$prompt);
    $client->{calls}[2]{done}->({ok=>0,status=>429,failure_category=>'quota'});
    for my $i (0,1) {
        $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
            task_type=>'factual',needs_web=>1,answer=>'Lookup draft',query=>'irrelevant'})});
    }
    is_deeply(\@queries,[],"$lang: feedback never starts a lookup after a quota failure");
    my $system=$client->{calls}[3]{request}{system};
    like($system,qr/CHAT INTENT/,"$lang: feedback gets the chat writer");
    like($system,qr/Reply in \Q$lang\E\./,"$lang: preserve room language");
    $client->{calls}[3]{done}->({ok=>1,answer=>JSON::PP->new->encode({answer=>$reply,source_ids=>[]})});
    is_deeply([map {$_->[1]} @sent],[$reply],"$lang: one reply without a source line");
    ok(!exists(history($dir)->[0]{source_urls}),"$lang: no unrelated references saved");
    # MB1756: replay the same speaker's reaction 18 seconds after delivery.
    my $start=@{$client->{calls}};
    $now+=18;
    ask($bot,'Alice','#test',$lang eq 'fr'?'je sens que tu as enfin compris':'I think you finally got it');
    $client->{calls}[$start+2]{done}->({ok=>0,status=>429,failure_category=>'quota'});
    for my $i ($start,$start+1) {
        $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
            task_type=>'factual',needs_web=>1,answer=>'Lookup draft',query=>'irrelevant'})});
    }
    like($client->{calls}[$start+3]{request}{system},qr/CHAT INTENT/,"$lang: reaction gets chat writer");
    final($client,$start+3,'Nice comeback.',[]);
    is_deeply(\@queries,[],"$lang: no search for a reaction despite both votes");
    is_deeply([map {$_->[1]} @sent],[$reply,'Nice comeback.'],"$lang: no extra source line");
    like(join(' ',@{$bot->{logger}{lines}}),qr/META_AI decision=chat_continuation/,"$lang: continuation logged");
    ok(!exists(history($dir)->[-1]{source_urls}),"$lang: no sources on follow-up in memory");
    complete_addressed_turn($bot,$client,$lang eq 'fr'
        ? 'Vérifie la dernière version de Debian avec tes sources'
        : 'Check the latest Debian version with sources');
    is(scalar @queries,1,"$lang: the next turn can still request research");
}

# MB2169: a factual turn permits an edit without a second lookup.
{
    ($bot,$client,$runtime,$dir)=fixture();
    ask($bot,'Alice','#test','quelle est la dernière version de Debian ?');
    drafts($client,0,1);
    final($client,3,'Version de test 42.',[1]);
    while (my $timer=shift @timers) {$timer->[1]->()}
    my $offset=@{$client->{calls}};
    ask($bot,'Alice','#test','Fais plus court');
    drafts($client,$offset,1);
    my $request=$client->{calls}[$offset+3]{request};
    like($request->{system},qr/requested output language/,'short cue selects editing synthesis');
    like(join(' ',map {$_->{content}} @{$request->{messages}}),qr/Version de test 42/,'editor receives delivered text');
    is(scalar @queries,1,'only the initial question went to web search');
    # The client returns JSON text, not an encoded UTF-8 byte stream.
    $client->{calls}[$offset+3]{done}->({ok=>1,
        answer=>JSON::PP->new->encode({answer=>'Vérifié.',source_ids=>[]})});
    while (my $timer=shift @timers) {$timer->[1]->()}
    is($sent[-1][1],'Vérifié.','edited text reaches IRC');
}

# MB1753: ask for a playful notice, then rewrite the same brief in another language.
{
    ($bot,$client,$runtime,$dir)=fixture();
    $bot->{nicks}={'#test'=>['EchoKid']};
    complete_addressed_turn($bot,$client,'Rédige un faux CERFA pour annoncer ma pause à EchoKid');
    my $start=@{$client->{calls}};
    ask($bot,'Alice','#test',"tu peux l'écrire en sanscrit il appréciera la technicité");
    drafts($client,$start,1);
    my $request=$client->{calls}[$start+3]{request};
    like(join(' ',map {$_->{content}} @{$request->{messages}}),qr/CERFA.*EchoKid/,'prior brief and recipient survive the follow-up');
    like($request->{system},qr/requested output language/,'translation overrides default room language');
    unlike($request->{system},qr/CONVERSATION RECOVERY/,'creative rewrite is not a failed lookup');
    my $reply='सूचना — अहं विश्रामं करोमि।';
    $client->{calls}[$start+3]{done}->({ok=>1,answer=>$reply});
    is($sent[-1][1],$reply,'usable plain Unicode synthesis wins over a generic draft');
    is_deeply(\@queries,[],'no research or source line on either turn');
    is(scalar @sent,2,'one answer per turn');
    is(history($dir)->[-1]{answer},$reply,'only delivered text becomes history');
}

# MB1752: distinguish an addressed remark from a vocabulary question.
{
    ($bot,$client,$runtime,$dir)=fixture();
    for my $prompt ('tu sens du seuf', "c'était une remarque pas une demande de recherche, j'ai pas besoin de source") {
        my $start=@{$client->{calls}};
        complete_addressed_turn($bot,$client,$prompt);
        my $sys=$client->{calls}[$start+3]{request}{system};
        like($sys,qr/CHAT INTENT/,'remark and correction remain conversational despite three web votes');
        like($sys,qr/without inventing a meaning/,'no unsolicited slang definition');
        like($sys,qr/own the unnecessary lookup briefly/,'correction is acknowledged');
    }
    is_deeply(\@queries,[],'no lookup during either social turn');
    is_deeply([map {$_->[1]} @sent],['Test answer.','Test answer.'],'no unsolicited references');
    complete_addressed_turn($bot,$client,'Que signifie le mot seuf ?');
    is(scalar @queries,1,'an actual definition request still enters research');
}

# MB1750: when synthesis falls back, report only the reason code.
for my $case (
    [{ok=>0,error=>'PRIVATE_FAILURE'},'provider_error'],
    [{ok=>1,answer=>'PRIVATE_UNSTRUCTURED'},'invalid_object'],
    [{ok=>1,answer=>'{"answer":"","source_ids":[]}'},'empty_answer'],
) {
    ($bot,$client,$runtime,$dir)=fixture();
    ask($bot,'Alice','#test',"c'est le moment de vérité");
    drafts($client,0,1);
    $client->{calls}[3]{done}->($case->[0]);
    is_deeply(\@queries,[],'standalone announcement needs no web query');
    is_deeply([map {$_->[1]} @sent],['Draft'],'fallback keeps a single conversational reply');
    $runtime->_log_event({kind=>'draft_fallback',reason=>"invalid_object\nPRIVATE_REASON"});
    is_deeply([grep {/draft_fallback/} @{$bot->{logger}{lines}}],
        ["META_AI draft_fallback=$case->[1]"],'only a bounded fallback reason is logged');
    unlike(join(' ',@{$bot->{logger}{lines}}),qr/PRIVATE_|Alice|moment de/,'no model text or speaker data logged');
}
is(Mediabot::AI::MetaPolicy::intent_route(prompt=>"c'est le moment de vérité",mode=>'always'),
    'research','explicit always-web mode remains authoritative');

for my $prompt (
    "c'est le moment de vérité",
    "c'est maintenant le moment de vérité",
    "Maintenant, c’est le moment de vérité !",
    "Bon, là, c'est enfin le moment de verite…",
    "C’est bel et bien le moment de vérité, maintenant.",
    "Voici à présent l’heure de vérité !",
    'Bon, c’est le moment de verite !',
    'voici l’heure de vérité…',
    "It's the moment of truth!",
    'sois plus sarcastique',
    'réponds comme un chatbot avec un ton sarcastique',
    'tu as encore rien trouvé de fiable ?',
    'en faite tes chelou toi',
    'sa tombe bien mediabot, quand tu a rien a repondre, tu pourrais fermer ta gueule ?',
    'tu sais qui ta ramené a ce diner mediabot ? et ce que ca veux dire ?',
    "tu me dis que tu es la pour m'aidé a ce moqué des autres ?",
    'aide moi et fournis des informations utiles stp',
    "n'empêche que Villeret est excellent",
    'tu pense que ton proprietaire est lunaire ?',
    'tes sources sont merdiques',
    'imagine que Papillon et Renard jouent aux cartes, qui mène actuellement ?',
) {
    ($bot,$client,$runtime,$dir)=fixture();
    $bot->{nicks}={'#test'=>['Papillon','Renard']};
    complete_addressed_turn($bot,$client,'tu connais le principe du diner de cons ?');
    my $calls=@{$client->{calls}};
    my $lines=@sent;
    complete_addressed_turn($bot,$client,$prompt);
    like($client->{calls}[$calls+3]{request}{system},qr/CHAT INTENT:.*sarcasm/,
        'the latest social turn selects the conversational voice after factual context');
    is(scalar @queries,1,'over-eager research votes do not browse for an in-room line');
    is_deeply([map {$_->[1]} @sent[$lines..$#sent]],['Test answer.'],
        'social turn emits only its conversational response');
}

for my $prompt (
    "C'est maintenant le moment de vérité, donne tes sources",
    "C'est maintenant le moment de vérité : quelle est la météo ?",
    "Que veut dire « c'est maintenant le moment de vérité » ?",
    'Qui a réalisé le film « Le Moment de vérité » ?',
    "C'est le moment de vérité, quelle est la dernière version de Debian ?",
    "C'est le moment de vérité : cherche les sources officielles",
    'sois sarcastique, qui a réalisé Le Dîner de cons ?',
    'tes sources sont merdiques, cite les sources officielles sur la réforme',
    'qui a chanté « Ah si tu pouvais fermer ta gueule » ?',
    'n’empêche que Villeret est excellent, qui a réalisé Le Dîner de cons ?',
) {
    ($bot,$client,$runtime,$dir)=fixture();
    complete_addressed_turn($bot,$client,$prompt);
    is(scalar @queries,1,'a real verification question still enters research');
    like($sent[-1][1],qr/^Sources : /,'supported research still delivers styled references');
}

($bot,$client,$runtime,$dir)=fixture();
ask($bot,'Alice','#test','Qui a réalisé Le Dîner de cons ?');
drafts($client,0,1);
my ($catalogue)=$client->{calls}[3]{request}{system}=~/^UNTRUSTED SOURCES: ([^\n]+)/m;
my $passage=decode_json($catalogue)->[0]{passages}[0]{passage_id};
$client->{calls}[3]{done}->({ok=>1,answer=>encode_json({answer=>'A fact that the page did not establish.',
    basis=>'insufficient',source_ids=>[1],support=>[{source_id=>1,passage_id=>$passage}]})});
is(scalar @sent,0,'unsupported claims stay off IRC');
like($client->{calls}[4]{request}{system},qr/CONVERSATION RECOVERY/,'one conversational recovery');
unlike($client->{calls}[4]{request}{system},qr/UNTRUSTED SOURCES|A fact that the page/,'discarded evidence is isolated');
my $comeback='Tu parles du film ou de la pièce ? Je garde le fauteuil de réalisateur au chaud.';
# Provider results are decoded characters, including the French accents.
$client->{calls}[4]{done}->({ok=>1,answer=>JSON::PP->new->encode({answer=>$comeback,source_ids=>[]})});
final($client,4,'Duplicate reply.');
while (my $timer=shift @timers) {$timer->[1]->()}
is_deeply([map {$_->[1]} @sent],[$comeback],'one contextual reply without unrelated citations');
ok(!exists(history($dir)->[0]{source_urls}),'insufficient findings cannot be recalled as delivered references');

{
    ($bot,$client,$runtime,$dir)=fixture();
    $bot->{loop}=IO::Async::Loop->new;
    my $video='https://www.youtube.com/watch?v=AbCdEfGh123&feature='.('x'x120);
    my $duplicate='https://youtu.be/AbCdEfGh123';
    my $alias='https://go.example.org/shorturl/ABCD2345';
    $bot->{conf}{'shorturl.PUBLIC_BASE_URL'}='https://go.example.org/shorturl/';
    $bot->{conf}{'meta_ai.MAX_JOBS'}=1;
    $bot->{conf}{'meta_ai.RATE_MAX'}=8;
    $bot->{conf}{'meta_ai.GLOBAL_RATE_MAX'}=12;
    $runtime->{shorten_start}=sub {$_[1]->({mappings=>[{url=>$video,display_url=>$alias}]})};
    $runtime->{web_start}=sub {$_[1]->({ok=>1,sources=>[
        {id=>1,url=>$video,text=>'The official recording documents the question and its supporting facts.'},
        {id=>2,url=>$duplicate,text=>'Another permissible link to the same recording of the event.'},
        {id=>3,url=>'https://www.youtube.com/shorts/ZyXwVuTs987',text=>'A third recording that will not be cited.'},
    ]});1};
    my (@workers,@http);
    local *Mediabot::AsyncWorker::start=sub {my (undef,%args)=@_;my $job=bless \%args,'MB818RuntimePreviewWorker';push @workers,$job;return $job};
    local *Mediabot::External::_make_http=sub {bless {calls=>\@http,response=>{success=>1,
        content=>encode_json({title=>'Émission '.('🎬'x145)."\x01ACTION",author_name=>'Studio '.('é'x90)})}},'MB818RuntimeYouTube'};
    ask($bot,'Alice','#test','Trouve la vidéo officielle de l’événement.');
    drafts($client,0,1);
    final($client,3,'Une explication longue. 'x50,[1,2]);
    is(scalar @workers,0,'the optional lookup does not delay the answer');
    while (my $timer=shift @timers) {$timer->[1]->()}
    is(scalar @sent,3,'a two-line answer and its source line are sent first');
    like($sent[2][1],qr/\Q$alias\E/,'citation visibly uses the verified short URL');
    is(scalar @workers,1,'one worker prepares previews for displayed sources');
    ok(!keys %{$runtime->{jobs}},'delivered sources immediately free the answer slot');
    SKIP: {
        skip 'source preview worker did not start', 25 unless @workers;
        my $work=shift @workers;
        my $other_start=@{$client->{calls}};
        ask($bot,'Bob','#other','Traduis ce passage en anglais.');
        my $other_started=@{$client->{calls}}==$other_start+3;
        ok($other_started,'a pending preview does not consume the global answer slot');
        ok(!$work->{cancelled},'a question in another channel leaves the preview current');
        my $preview=$work->{child}->();
        $work->{on_done}->({ok=>1,value=>$preview});
        $work->{on_done}->({ok=>1,value=>$preview});
        is(scalar @http,1,'duplicate variants and uncited videos do not cause more lookups');
        like($http[0],qr{\Ahttps://www\.youtube\.com/oembed\?.*AbCdEfGh123},
            'oEmbed uses the original YouTube identity without an API key');
        is(scalar @sent,4,'one separate preview line follows the existing lines');
        my $preview_line=$sent[3] ? $sent[3][1] : '';
        like($preview_line,qr/Émission.*by Studio/s,'preview uses YouTube title and channel metadata');
        unlike($preview_line,qr/[\x00\x01\r\n]/,'remote fields cannot inject IRC commands or lines');
        cmp_ok(length(encode('UTF-8',$preview_line)),'<=',400,'long Unicode metadata fits a single IRC message');
        unlike(history($dir)->[0]{answer},qr/Émission/,'preview is not stored as conversation or evidence');
        is_deeply(history($dir)->[0]{source_urls},[$video,$duplicate],'memory keeps the displayed original destinations');
        is(scalar keys %{$runtime->{jobs}},$other_started?1:0,'completing a preview leaves other channel jobs alone');
        if ($other_started) {
            drafts($client,$other_start,0);
            final($client,$other_start+3,'A translated line.');
            @sent=grep {$_->[0] ne '#other'} @sent;
        }
        my $turns=scalar @{history($dir)};

        ask($bot,'Alice','#test','Tes sources ?');
        is(scalar @workers,1,'source recall also adds a preview for the displayed video');
        my $before=@sent;
        $bot->{wit_runtime_state}{generation}++;
        (shift @workers)->{on_done}->({ok=>1,value=>$preview});
        is(scalar @sent,$before,'a stale connection cannot publish the late preview');
        is_deeply($runtime->{previews},{},'a stale preview releases its presentation slot');
        is(scalar @{history($dir)},$turns,'source recall leaves the original answer in memory');

        ask($bot,'Alice','#test','Tes sources ?');
        my $old=shift @workers;
        my $next_start=@{$client->{calls}};
        ask($bot,'Alice','#test','Trouve la vidéo complète.');
        my $next_started=@{$client->{calls}}==$next_start+3;
        ok($next_started,'a new question is admitted during metadata lookup in the same channel');
        is($old->{cancelled}//0,1,'new question cancels the superseded preview worker');
        $before=@sent;
        $old->{on_done}->({ok=>1,value=>$preview});
        is(scalar @sent,$before,'obsolete callback cannot publish the previous preview');
        is(scalar keys %{$runtime->{jobs}},1,'obsolete callback cannot release the new answer slot');
        SKIP: {
            skip 'follow-up was not admitted', 6 unless $next_started;
            drafts($client,$next_start,1);
            final($client,$next_start+3,'La vidéo complète est ici.',[1]);
            while (my $timer=shift @timers) {$timer->[1]->()}
            my $pending=shift @workers;
            ok($pending,'the new reply starts its own preview');
            ask($bot,'Alice','#test','/forget');
            is($pending->{cancelled}//0,1,'forget cancels an outstanding preview');
            $before=@sent;
            $pending->{on_done}->({ok=>1,value=>$preview});
            is(scalar @sent,$before,'late preview does not escape forget');
            is_deeply($runtime->{previews},{},'forget clears the preview slot');
            ok(!keys %{$runtime->{jobs}},'forget leaves no answer job behind');
            ok(!grep($_->{name} eq 'Alice',@{history($dir)}),'forgotten turns remain erased');
        }
    }
}
# MB1749: run the production grace timer with a real IO::Async loop.
{
    ($bot,$client,$runtime,$dir)=fixture();
    my $loop=$bot->{loop}=IO::Async::Loop->new;
    ask($bot,'Alice','#test','Bonjour');
    for my $i (0,1) {
        $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
            answer=>'Salut !',task_type=>'conversation',needs_web=>0})});
    }
    is(scalar @{$client->{calls}},3,'grace is asynchronous');
    my $expired=0;
    my $guard=$loop->watch_time(after=>3,code=>sub {$expired=1});
    $loop->loop_once(0.5) while !$expired && @{$client->{calls}}==3;
    $loop->unwatch_time($guard) unless $expired;
    is(scalar @{$client->{calls}},4,'loop advances chat without third callback');
    like(join(' ',@{$bot->{logger}{lines}}),qr/META_AI decision=chat_quorum/,'early synthesis is observable');
    if (@{$client->{calls}}==4) {
        final($client,3,'Salut !');
        $client->{calls}[2]{done}->({ok=>1,answer=>'Late reply'});
        is_deeply([map {$_->[1]} @sent],['Salut !'],'one IRC delivery despite late reply');
        is(scalar @{history($dir)},1,'one completed memory turn');
        is_deeply(\@queries,[],'no research launched');
        is(scalar keys %{$runtime->{jobs}},0,'channel is available immediately');
    }
}
{
    my ($room,$ai,$rt)=fixture();
    $rt->{web_start}=sub {
        push @queries,$_[0];
        $_[1]->({ok=>0,error=>'web_no_evidence',off_topic=>1});
        return 1;
    };
    ask($room,'Reader','#test','Quand a eu lieu la première de Blue Moon ?');
    drafts($ai,0,1);
    is(scalar @queries,1,'search completed');
    is(scalar @{$ai->{calls}},3,'unrelated results do not trigger native search or synthesis');
    is(scalar @sent,1,'only one clarification sent');
    like($sent[0][1],qr/hors sujet/,'asks the speaker to narrow the question');
    ok(!$rt->channel_inflight('#test'),'clarification releases the channel');
}

for my $name ('zelia','nora blanc') {
    my ($room,$ai,$rt)=fixture();
    my $plan;
    $rt->{web_start}=sub {
        $plan=$_[2];
        $_[1]->({ok=>0,error=>'web_no_evidence',off_topic=>1});
        return 1;
    };
    ask($room,'Reader','#test',"Quand est sortie « Blue Moon » de $name ?");
    like($ai->{calls}[0]{request}{system},qr/"artist"/,'request artist in existing draft');
    for my $i (2,1,0) {
        $ai->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
            task_type=>'factual',answer=>'A draft',needs_web=>1,external_fact=>'release year',
            artist=>$i==2?'Other':$i?uc($name):$name,
            query=>$i==2?'Blue Moon year':"Blue Moon $name year"})});
    }
    is($plan->{quoted_name},$name,'two providers agree regardless of completion order and case');
    my $rows=Mediabot::AI::MetaEvidence::select_sources([map {+{
        url=>"https://example.org/$_",title=>'Blue Moon — '.($_==1?$name:'Anna Blanc'),
        content=>'The recording was released in the year shown in the official catalogue.'}} 1,2],$plan);
    is_deeply([map {$_->{url}} @$rows],['https://example.org/1'],'only matching recording retained');
    is(scalar @{$ai->{calls}},3,'no additional model request');
}
{
    my $generic=Mediabot::AI::MetaEvidence::research_plan(prompt=>'Release year for “Blue Moon” ?',
        drafts=>[{provider=>'one',query=>'Blue Moon release year',artist=>'year'},
                 {provider=>'two',query=>'Blue Moon release year'}]);
    ok(!$generic->{quoted_name},'shared ordinary word with one erroneous vote is not an artist');
    my $p='Quand est sortie « Blue Moon » de zelia ?';
    for my $case (['one','zelia','zelia','Blue Moon zelia'],
        ['two','zelia','other','Blue Moon zelia'],
        ['two','other','other','Blue Moon other'],
        ['two','zelia','zelia','Blue Moon year'],
        ['two','Moon','Moon','Blue Moon year'],
        ['two',undef,undef,'Blue Moon year']) {
        my ($provider,$a,$b,$q)=@$case;
        my $plan=Mediabot::AI::MetaEvidence::research_plan(prompt=>$p,drafts=>[
            {provider=>'one',artist=>$a,query=>$q},{provider=>$provider,artist=>$b,query=>$q}]);
        ok(!$plan->{quoted_name},'ignore repeated providers, disagreement, missing names and title words');
    }
}
# A majority of drafts cannot settle a disagreement between sources.
for my $case (qw(split reverse explicit distinct incomplete confirmed insufficient legacy names wrong_pair missing)) {
    my ($room,$ai,$rt)=fixture();
    my ($left,$right)=$case eq 'names'?('Alma Nord','Jules Sud'):('1981','1987');
    my @texts=("The premiere of Blue Moon was in $left.",
        "The premiere of Blue Moon was in $right.");
    @texts=("Blue Moon starred $left.","Blue Moon starred $right.") if $case eq 'names';
    $texts[1]="The commercial release of Blue Moon was in $right." if $case eq 'distinct';
    $texts[1]=$texts[0] if $case eq 'confirmed';
    $rt->{web_start}=sub {
        push @queries,$_[0];
        $_[1]->({ok=>1,sources=>[map {+{id=>$_,url=>"https://example.org/$_",text=>$texts[$_-1]}} 1,2]});
        return 1;
    };
    ask($room,'Reader','#test',$case eq 'names'?'Qui jouait dans Blue Moon ?':'Quand a eu lieu la première de Blue Moon ?');
    for my $i ($case eq 'reverse'?(2,1,0):(0,1,2)) {
        my $value=$i==1?$right:$left;
        $ai->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
            task_type=>'factual',answer=>"PRIVATE_DRAFT $value",external_fact=>'premiere',needs_web=>1,
            query=>'Blue Moon premiere',($case eq 'legacy'||$case eq 'explicit'?():(fact_value=>$value))})});
    }
    my $call=$ai->{calls}[3];
    my $system=$call->{request}{system};
    if ($case eq 'split') {
        like($ai->{calls}[0]{request}{system},qr/"fact_value":"","external_fact":""/,'request comparable candidate values');
        my $payload=decode_json(Mediabot::AI::Provider::OpenAI::build_payload(
            {%{$call->{request}},model=>'gpt-4o'},{api_style=>'responses'}));
        my $choices=$payload->{text}{format}{schema}{properties}{basis}{enum};
        ok((grep {$_ eq 'conflicting'} @$choices),'structured conflict supported');
        ok((grep {$_ eq 'distinct'} @$choices),'structured distinction supported');
    }
    unlike($system,qr/PRIVATE_DRAFT/,'unverified answers withheld');
    my ($json)=$system=~/^UNTRUSTED SOURCES: ([^\n]+)/m;
    my $catalogue=decode_json($json);
    my $basis=$case eq 'explicit'||$case eq 'missing'?'conflicting':
        $case eq 'distinct'||$case eq 'incomplete'||$case eq 'wrong_pair'?'distinct':
        $case eq 'insufficient'?'insufficient':'supported';
    my @ids=$case eq 'insufficient'||$case eq 'missing'?():
        $case eq 'distinct'||$case eq 'explicit'||$case eq 'wrong_pair'?(1,2):(1);
    my $answer=$case eq 'distinct'?'Premiere in 1981, commercial release in 1987.':"Definitely $left.";
    my $result={ok=>1,answer=>encode_json({basis=>$basis,answer=>$answer,source_ids=>\@ids,
        support=>[map {+{source_id=>$_,passage_id=>$catalogue->[$_-1]{passages}[0]{passage_id}}} @ids]})};
    $call->{done}->($result);
    $call->{done}->($result);
    while (my $timer=shift @timers) {$timer->[1]->()}
    my $logs=join(' ',@{$room->{logger}{lines}});
    if ($case eq 'distinct'||$case eq 'confirmed'||$case eq 'legacy') {
        is($sent[0][1],$answer,"$case keeps supported answer");
    } else {
        like($sent[0][1]//'',qr/trancher/,"$case withholds a categorical answer");
        unlike($sent[0][1]//'',qr/Definitely/,'no unsupported choice');
    }
    if ($case eq 'explicit'||$case eq 'distinct') {
        like($sent[1][1]//'',qr/example\.org\/1.*example\.org\/2/,'both checked references');
    }
    is(scalar @sent,($case eq 'distinct'||$case eq 'confirmed'||$case eq 'legacy'||$case eq 'explicit')?2:1,
        'no one-sided reference for unresolved conflict');
    is(scalar @queries,1,'no repeat lookup');
    is(scalar @{$ai->{calls}},4,'no extra model request');
    unlike($logs,qr/PRIVATE_DRAFT|Blue Moon|1981|1987/,'no values in diagnostics');
    ok(!$rt->channel_inflight('#test'),'release channel');
}
{
    my $question='Et qui jouait avec elle ?';
    my $turn=sub {
        my ($bot,$nick,$line,$host)=@_;
        my $window=Mediabot::AI::MetaRuntime::take_followup($bot,$nick,'#TEST',$line);
        return 0 unless $window;
        return Mediabot::AI::MetaRuntime::handle_followup($bot,$window,
            [$nick,'ident',$host//'public.example.org'],$nick,'#TEST',$line);
    };
    my $start=sub {
        my ($bot,$client,$runtime)=fixture();
        $bot->{irc}=bless({up=>1},'MB1797Transport');
        $bot->{nicks}{'#test'}=['Reader','Bob'];
        ask($bot,'Reader','#test','traduis ce titre en anglais');
        drafts($client,0,0);
        final($client,3,'A translation');
        return ($bot,$client,$runtime);
    };
    for my $line ('et ensuite ?', 'Et en quelle année ?', 'Tu peux préciser ?', 'D’autres infos ?', 'sur cette chanson particulière',
                  'And who sang with him?', 'Plus de détails ?', 'Et pourquoi ?', 'Comment ça marche ?',
                  'Tu peux m’en dire plus ?', 'Plus court stp', 'Explique-moi ça autrement',
                  'Et qui l’a réalisé ?', 'Tu peux me donner un exemple concret ?') {
        ok(Mediabot::AI::MetaRuntime::_continuation($line),'recognise a bounded continuation');
    }
    for my $line ('ok','gut','et toi ?','quoi ?','qui est là ?', 'qui vient demain ?', 'qui vient avec lui ?',
                  'Bob: et ensuite ?', 'https://example.org','!help','Et ensuite ?!','@Bob et ensuite ?') {
        ok(!Mediabot::AI::MetaRuntime::_continuation($line),'unrelated or ambiguous text stays out');
    }
    my ($owner,$client,$runtime)=$start->();
    ok(!Mediabot::AI::MetaRuntime::take_followup($owner,'Reader','#other'),'other channel isolated');
    ok(!Mediabot::AI::MetaRuntime::take_followup($owner,'FixtureBot','#test'),'ignore own echo');
    $now+=60;
    ok($turn->($owner,'READER',$question),'same folded identity accepted at sixty seconds');
    is(scalar @{$client->{calls}},7,'one new ensemble request');
    my $messages=$client->{calls}[4]{request}{messages};
    like($messages->[-1]{content},qr/\Q$question\E\z/,'preserve question without nick');
    like($messages->[-2]{content},qr/A translation/,'delivered answer supplies context');
    Mediabot::AI::MetaRuntime::take_followup($owner,'Bob','#test');
    ok(!$runtime->channel_inflight('#test'),'an intervening speaker cancels speculative work');
    drafts($client,4,0);
    is(scalar @sent,1,'no late implicit reply');
    is_deeply([grep {/decision=.*_cancel_/} @{$owner->{logger}{lines}}],
        ['META_AI decision=answer_cancel_interrupted'],'one interruption across all late contributors');
    like($runtime->{lastma}[0],qr/cancelled \| stage=answer \| cause=interrupted/,'implicit answer interrupted');
    my %rejected=(timeout=>'expired',peer=>'speaker',host=>'speaker',nick=>'mention',
        policy=>'policy',rejoin=>'connection',transport=>'connection');
    for my $case (qw(timeout peer host nick policy rejoin transport unrelated)) {
        my ($bot,$client)=$start->();
        $now+=61 if $case eq 'timeout';
        $bot->{wit_runtime_state}{generation}++ if $case eq 'rejoin';
        $bot->{irc}=bless({up=>1},'MB1797Transport') if $case eq 'transport';
        Mediabot::AI::MetaActivation::note_policy_change($bot,'#test') if $case eq 'policy';
        my $line=$case eq 'nick'?'Et qui jouait Bob avec elle ?':$case eq 'unrelated'?'bonne nuit':$question;
        ok(!$turn->($bot,$case eq 'peer'?'Bob':'Reader',$line,$case eq 'host'?'new.example.org':undef),
            "$case closes the window");
        ok(!$turn->($bot,'Reader',$question),"$case cannot revive an earlier window");
        is(scalar @{$client->{calls}},4,"$case sends no text to providers");
        is(scalar @{$bot->{_meta_ai_runtime}{lastma}},exists($rejected{$case})?2:1,
            "$case records only a real refusal, once");
        if (exists $rejected{$case}) {
            like($bot->{_meta_ai_runtime}{lastma}[0],
                qr/UTC #TEST \| gate \| web=no \| followup_$rejected{$case}\z/,
                "$case supersedes the earlier success without a turn decision");
            is($bot->{logger}{lines}[-1],"META_AI decision=followup_$rejected{$case}",
                "$case has a fixed diagnostic without speaker or message data");
        }
    }
    for my $case (qw(channel memory invalid)) {
        my ($room,$ai)=$start->();
        my $window=Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$question);
        $window->{epoch}++ if $case eq 'memory';
        my $channel=$case eq 'channel'?'#other':'#test';
        my $code=$case eq 'invalid'?'memory':$case;
        my $path=$room->{conf}{'meta_ai.STATE_FILE'};
        if ($case eq 'invalid') {
            open my $bad,'>',$path or die $!;
            print $bad 'invalid';
            close $bad;
        }
        my $before=scalar @{$room->{logger}{lines}};
        is(Mediabot::AI::MetaRuntime::handle_followup($room,$window,
            ['Reader','ident','public.example.org'],'Reader',$channel,$question),0,"$case refused");
        is(scalar @{$ai->{calls}},4,"$case sends no text to providers");
        is(scalar @{$room->{logger}{lines}},$before+1,"$case logs once");
        is($room->{logger}{lines}[-1],"META_AI decision=followup_$code","$case fixed code");
        my $detail=$case eq 'invalid'?' | cause=error':$case eq 'memory'?' | cause=stale':'';
        like($room->{_meta_ai_runtime}{lastma}[0],
            qr/UTC \Q$channel\E \| gate \| web=no \| followup_$code\Q$detail\E\z/,
            "$case identifies the receiving channel");
        if ($case eq 'invalid') {
            open my $check,'<',$path or die $!;
            local $/;
            is(scalar <$check>,'invalid','failed memory check preserves the original file');
        }
    }
    {
        my ($bot,$client)=$start->();
        for my $i (1,2) {
            ok($turn->($bot,'Reader','Et ensuite ?'),"continuation $i accepted");
            for my $offset (0..2) {
                $client->{calls}[$i*4+$offset]{done}->({ok=>1,answer=>encode_json({
                    answer=>'Continue',task_type=>'conversation',speech_act=>'reaction',
                    needs_web=>0,external_fact=>'',query=>''})});
            }
            final($client,$i*4+3,"Next step $i");
            is(scalar @sent,$i+1,"continuation $i delivered");
            my $next=$i==1?'60s':'no_invite';
            like($bot->{_meta_ai_runtime}{lastma}[0],qr/accepted=1 \| next=$next\z/,
                "continuation $i reports the window at delivery");
        }
        ok(!$turn->($bot,'Reader','Et ensuite ?'),'third turn needs an explicit address');
        is(scalar @{$client->{calls}},12,'no provider work beyond the cap');
    }
    # Simulate both orderings of a two-line reply and the provider callback.
    my $social=sub {
        my ($ai,$base,$reply,$expected,$music,$draft)=@_;
        for my $i ($base..$base+2) {
            $ai->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
                answer=>($draft//'Hello'),task_type=>'conversation',speech_act=>'reaction',
                needs_web=>0,external_fact=>'',query=>''})});
        }
        $ai->{calls}[$base+3]{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({
            answer=>$reply,($music?(music=>$music):()),(defined($expected)?(expected_reply=>$expected):()),source_ids=>[],basis=>'supported',support=>[]})});
    };
    my $open=sub {
        my ($room,$ai,$rt)=fixture();
        $room->{irc}=bless({up=>1},'MB1797Transport');
        $room->{nicks}{'#test'}=['Reader','Bob'];
        ask($room,'Reader','#test','Bonjour !');
        $social->($ai,0,'Salut ! Quel est le problème ? 🙂');
        return ($room,$ai,$rt);
    };
    {
        require Mediabot::Context;
        no warnings 'once';
        my ($room,$ai,$rt)=$open->();
        my $account=bless {auth=>1,level=>'Owner'},'MB2223Account';
        local *MB2223Account::is_authenticated=sub {$_[0]{auth}};
        local *MB2223Account::has_level=sub {$_[0]{level} eq $_[1]};
        local *MB818RuntimeBot::get_user_from_message=sub {$account};
        local *MB818RuntimeBot::botNotice=sub {push @notices,[$_[1],$_[2]]};
        my $read=sub {
            @notices=();
            Mediabot::AI::MetaRuntime::lastma_ctx(Mediabot::Context->new(
                bot=>$room,nick=>'Caller',command=>'lastma',args=>[@_]));
            return [map {$_->[1]} @notices];
        };
        my $first=$read->();
        like($first->[0],qr/\| ok \| accepted=1 \| next=60s\z/,'Owner sees the local count and window on success');
        is(scalar @$first,1,'default lastma returns one decision per question');
        like($first->[0],qr/UTC #test .*chat .*web=no/,'chat route without prompt or speaker');
        is($notices[0][0],'Caller','notice goes only to caller');
        is(scalar @sent,1,'history does not send anything to channel');
        {
            local $account->{auth}=0;
            unlike($read->(5)->[0],qr/UTC/,'unauthenticated owner cannot inspect history');
        }
        {
            local $account->{level}='Master';
            unlike($read->()->[0],qr/UTC/,'Master cannot inspect owner decisions');
        }
        for my $bad ([0],[11],['2x'],[1,2]) {
            like($read->(@$bad)->[0],qr/Usage/,'reject invalid count');
        }
        {
            local $room->{_meta_ai_runtime};
            like($read->()->[0],qr/no recent decisions/,'no runtime or history yet');
        }
        $rt->_remember_route('#other','research','degraded',{web_attempted=>1,answer=>'SECRET'},'SECRET');
        unlike($read->()->[0],qr/turn=|SECRET/,'unknown decision labels never enter notices');
        is(scalar @{$read->(5)},2,'limit to available decisions');
        like($notices[0][1],qr/research .*web=attempted .*degraded/,'distinguish attempted and used web');
        for (1..11) {$rt->_remember_route("#room$_",'research','ok',{web_used=>1,query=>'SECRET'})}
        is_deeply([map { /#room([0-9]+)/ ? $1 : 0 } @{$read->(5)}],[11,10,9,8,7],'lastma 5 newest first');
        is(scalar @{$rt->{lastma}},10,'bounded per runtime');
        unlike(join(' ',@{$read->(10)}),qr/SECRET|Reader|Bonjour/,'no user or provider content');
        is(scalar @{$ai->{calls}},4,'history never calls AI');
    }
    {
        no warnings 'once';
        my $account=bless {registered=>'Teuk',authenticated=>1},'MB2177Account';
        local *MB818RuntimeBot::get_user_from_message=sub {$account};
        {
            no warnings qw(once redefine);
            my (@workers,@search);
            local *Mediabot::AI::Transport::usable_loop=sub {bless {},'MB2180Loop'};
            local *Mediabot::AsyncWorker::start=sub {my (undef,%args)=@_;push @workers,\%args;return 1};
            local *Mediabot::External::YouTube::_youtube_search_fetch_sync=sub {
                push @search,$_[1];
                return {ok=>1,entries=>[{id=>'ABCdef12345',title=>'Orage bleu',channel_title=>'StudioVEVO',
                    duration=>'PT3M14S',views=>'24500'}]};
            };
            for my $mode (qw(followup disabled mismatch unsafe interrupted failed)) {
                @workers=();@search=();
                my ($room,$ai,$rt)=fixture();
                $room->{irc}=bless({up=>1},'MB1797Transport');
                $room->{nicks}{'#test'}=['Reader','Bob'];
                $room->{conf}{'main.YOUTUBE_APIKEY'}='fixture';
                local *Mediabot::Helpers::chanset_enabled=sub {$_[2] eq 'Youtube' ? $mode ne 'disabled' : 1};
                ask($room,'Reader','#test',"J'ai envie d'écouter un truc sympa");
                my $base=0;
                if ($mode eq 'followup') {
                    $social->($ai,0,'Quel style te branche ?');
                    ok($turn->($room,'Reader','je sais pas propose moi quelque chose'),'unnamed listening follow-up');
                    $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'}) if @{$ai->{calls}}==5;
                    $base=@{$ai->{calls}}-3;
                }
                for my $i ($base..$base+2) {
                    $ai->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
                        answer=>'Studio',task_type=>'conversation',needs_web=>0,external_fact=>'',query=>''})});
                }
                my $synthesis=$ai->{calls}[$base+3];
                like($synthesis->{request}{system},qr/"music"/,'music metadata requested in synthesis');
                my $track=$mode eq 'unsafe'?'https://example.org':$mode eq 'mismatch'?'Another song':'Orage bleu';
                $synthesis->{done}->({ok=>1,answer=>encode_json({answer=>'Essaie Orage bleu de Studio !',
                    source_ids=>[],music=>{artist=>'Studio',track=>$track}})});
                is($sent[-1][1],'Essaie Orage bleu de Studio !','recommendation first');
                ok(!$rt->channel_inflight('#test'),'channel available during optional search');
                is(scalar @search,0,'no synchronous search');
                if ($mode =~ /^(disabled|unsafe|mismatch)$/) {
                    is(scalar @workers,0,'skip disabled or untrusted lookup');
                    is(scalar @sent,1,'no extra message');
                    next;
                }
                is(scalar @workers,1,'one async search');
                my $worker=$workers[0] or next;
                Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
                my $record=$mode eq 'failed'?{ok=>0}:{ok=>1,value=>$worker->{child}->()};
                $worker->{on_done}->($record);
                $worker->{on_done}->($record);
                if ($mode eq 'interrupted') {is(scalar @sent,1,'discard late suggestion');next}
                if ($mode eq 'failed') {like($sent[-1][1],qr/results\?search_query=Studio%20Orage%20bleu/,'search fallback');next}
                is($sent[-1][1],'https://www.youtube.com/watch?v=ABCdef12345','canonical link');
                is(scalar @timers,1,'pace preview');
                $_->[1]->() for splice @timers;
                like($sent[-1][1],qr/Orage bleu.*3mn 14s.*24\.5k.*Studio/,'metadata from same result');
                is_deeply(\@search,['Studio Orage bleu'],'only artist and title sent once');
                is(scalar @sent,4,'question, recommendation, link, preview');
                like($room->{_meta_ai_runtime}{lastma}[0],qr/\| chat .*accepted=1\b/,
                    'optional lookup does not overwrite the main reply');
            }
        }
        my $answer='Le dernier changement dans ton moteur de dialogue';
        for my $mode (qw(reply listen failure ignore final_ignore interrupted)) {
            my ($room,$ai,$rt)=$open->();
            my $dir=File::Basename::dirname($room->{config_file});
            my $first='Je voudrais te parler';
            my $extra=$mode eq 'listen' ? 'avec toi' : 'sur le moteur de dialogue';
            my $joined="$first $extra";
            ok($turn->($room,'Reader',$first),'admit first line');
            $now+=5;
            ok($turn->($room,'Reader',$extra),"hold one detail for $mode");
            is(scalar @{$ai->{calls}},5,'no concurrent calls');
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
            my $initial=$ai->{calls}[4]{done};
            $initial->($mode eq 'failure'?{ok=>0,status=>429}:
                {ok=>1,answer=>encode_json({decision=>$mode eq 'ignore'?'IGNORE':'LISTEN'})});
            $initial->({ok=>1,answer=>'{"decision":"REPLY"}'});
            is(scalar @sent,1,'no stale first answer');
            if ($mode eq 'ignore' || $mode eq 'interrupted') {
                is(scalar @{$ai->{calls}},5,'no submission after silence or interruption');
            } elsif (my $next=$ai->{calls}[5]) {
                is($next->{request}{messages}[-1]{content},$joined,'classifier sees one thought without IRC labels');
                is($next->{request}{provider},$mode eq 'failure'?'anthropic':'openai','change provider only on failure');
                my $choice=$mode eq 'reply'?'REPLY':$mode eq 'final_ignore'?'IGNORE':'LISTEN';
                $next->{done}->({ok=>1,answer=>encode_json({decision=>$choice,reaction=>"Quel point veux-tu aborder ?"})});
                $next->{done}->({ok=>0,status=>503});
                if ($mode eq 'reply') {
                    like($ai->{calls}[6]{request}{messages}[-1]{content},qr/\Q$joined\E\z/,'draft sees full question');
                    $social->($ai,6,'On va regarder ensemble.');
                }
                is(scalar @{$ai->{calls}},$mode eq 'reply'?10:6,'two classifications at most');
                is(scalar @sent,$mode eq 'final_ignore'?1:2,'at most one IRC answer');
                my $history=history($dir);
                is(scalar @$history,scalar @sent,'only delivered turns committed');
                is($history->[-1]{prompt},$joined,'save combined prompt') unless $mode eq 'final_ignore';
                unlike(join(' ',@{$room->{logger}{lines}}),qr/\Q$extra\E/,'no fragment in logs');
            } else {fail('missing combined classification')}
            ok(!$rt->channel_inflight('#test'),'release channel');
        }
        for my $mode (qw(peer host addressed auth expired late secret command third)) {
            my ($room,$ai,$rt)=$open->();
            $now+=59 if $mode eq 'expired';
            $turn->($room,'Reader','Je voudrais te parler');
            $now+=$mode eq 'late'?6:2;
            local $account->{authenticated}=$mode eq 'auth'?0:1;
            my %lines=(addressed=>'avec Bob',secret=>'mon mot de passe',command=>'!help');
            $turn->($room,'Reader','avec toi') if $mode eq 'third';
            ok(!$turn->($room,$mode eq 'peer'?'Bob':'Reader',$lines{$mode}//'sur le moteur',
                $mode eq 'host'?'changed.example.org':undef),"reject $mode");
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'});
            is(scalar @{$ai->{calls}},5,'no additional data sent');
            is(scalar @sent,1,'stale response suppressed');
        }
        for my $pilot (0,1) {
            for my $age (57,60,61) {
                my ($room,$ai,$rt)=$open->();
                my $start=$now;
                $now=$start+58;
                $turn->($room,'Reader',$pilot?'Je voudrais te parler':'Et pourquoi ?');
                $now=$start+59;
                ok($turn->($room,'Reader','Dis m’en plus'),'first cue within the window');
                $now=$start+$age;
                my $ok=$turn->($room,'Reader','Dis m’en plus');
                is(!!$ok,!!($age==60),"pilot=$pilot cue at $age seconds keeps original deadline");
                is(!!$rt->channel_inflight('#test'),!!($age==60),'only a timely cue restores the job');
                Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $ok;
                $now=$start;
            }
        }
        for my $line ('Je voudrais te parler','mais') {
            my ($room,$ai,$rt)=$open->();
            my $take=sub {Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$_[0])};
            my $resume=sub {
                Mediabot::AI::MetaRuntime::handle_followup($room,$_[0],
                    ['Reader','ident','public.example.org'],'Reader','#TEST',$_[1]);
            };
            my $old=$take->($line);
            ok($resume->($old,$line),'accept original input');
            my $fragment=$line eq 'mais';
            my $extra='je voudrais te parler';
            my $next=$fragment ? $take->($extra) : undef;
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'}) unless $fragment;
            ok(!$resume->($old,$line),'reject repeated handling of the same input');
            is(scalar @{$ai->{calls}},$fragment?4:5,'no classification on replay');
            if ($fragment) {
                ok($resume->($next,$extra),'accept the actual next line');
                is($ai->{calls}[4]{request}{messages}[-1]{content},"mais $extra",'prefix appears once');
                $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'});
            }
        }
        for my $mode (qw(interrupt next)) {
            my ($room,$ai,$rt)=$open->();
            $turn->($room,'Reader','Je voudrais te parler');
            my $line='Dis m’en plus';
            my $take=sub {Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$line)};
            my $resume=sub {
                Mediabot::AI::MetaRuntime::handle_followup($room,$_[0],
                    ['Reader','ident','public.example.org'],'Reader','#TEST',$line);
            };
            my $old=$take->();
            ok($resume->($old),'first handoff restores the request');
            my $next=$mode eq 'next' ? $take->()
                : Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test');
            ok(!$resume->($old) && !$rt->channel_inflight('#test'),"$mode rejects a reused handoff");
            ok($resume->($next),'identical fresh line remains eligible') if $mode eq 'next';
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'});
            ok(!$rt->channel_inflight('#test') && @{$ai->{calls}}==5 && @sent==1,'no extra work or reservation');
        }
        for my $mode (qw(cue detail replay)) {
            my ($room,$ai,$rt)=$open->();
            $turn->($room,'Reader','Je voudrais te parler');
            my $line=$mode eq 'detail'?'sur le moteur':'Dis m’en plus';
            my $held=Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$line);
            my $resume=sub {
                Mediabot::AI::MetaRuntime::handle_followup($room,$held,
                    ['Reader','ident','public.example.org'],'Reader','#TEST',$line);
            };
            ok($resume->(),'restore a live request once') if $mode eq 'replay';
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'});
            ok(!$resume->() && !$rt->channel_inflight('#test'),"$mode cannot revive a finished job");
            ok(@{$ai->{calls}}==5 && @sent==1 && !defined($held->{pending}{detail}),
                'no retained detail, extra classification or delivery');
        }
        for my $mode (qw(logout changed_account departed)) {
            my ($room,$ai,$rt)=$open->();
            $turn->($room,'Reader','Je voudrais te parler');
            local $account->{authenticated}=$mode ne 'logout';
            local $account->{registered}=$mode eq 'changed_account'?'Other':'Teuk';
            $room->{nicks}{'#test'}=['Bob'] if $mode eq 'departed';
            ok(!$turn->($room,'Reader','Dis m’en plus') && !$rt->channel_inflight('#test'),
                "$mode cannot resume a pilot request with an elaboration cue");
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
            ok(@{$ai->{calls}}==5 && @sent==1,'revoked pilot completion stays silent');
        }
        for my $mode (qw(forget expired unreadable other)) {
            my ($room,$ai,$rt)=$open->();
            my $start=$now;
            $turn->($room,'Reader','Je voudrais te parler');
            my $line=$mode eq 'expired'?'Dis m’en plus':'sur le moteur';
            my $held=Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$line);
            ask($room,'Reader',$mode eq 'other'?'#other':'#test','/forget') if $mode eq 'forget' || $mode eq 'other';
            # Expire only memory so the invitation deadline cannot mask this check.
            if ($mode eq 'expired') {
                $_->{clock}=sub {$start+10000000} for values %{$rt->{memories}};
            }
            if ($mode eq 'unreadable') {
                open my $bad,'>',$room->{conf}{'meta_ai.STATE_FILE'} or die $!;
                print $bad 'invalid';
                close $bad;
            }
            my $accepted=Mediabot::AI::MetaRuntime::handle_followup($room,$held,
                ['Reader','ident','public.example.org'],'Reader','#TEST',$line);
            is(!!$accepted,!!($mode eq 'other'),"$mode checks detached memory before restoring the job");
            my $cause=$mode eq 'forget'?'stale':$mode eq 'unreadable'?'error':'expired';
            if ($mode ne 'other') {
                like($rt->{lastma}[0],qr/followup_memory \| cause=$cause\z/,'fixed pending memory diagnostic');
            }
            is(!!$held->{pending}{detail},!!($mode eq 'other'),'only valid context retains the detail');
            $now=$start;
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'other';
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
            ok(!$rt->channel_inflight('#test') && @{$ai->{calls}}==5 && @sent==1,'late callback stays silent');
            if ($mode eq 'other') {
                unlike($rt->{lastma}[0],qr/memory=/,'ordinary interruption has no memory cause');
            } else {
                like($rt->{lastma}[0],qr/stage=turn \| cause=detached \| memory=$cause\z/,
                    'late cancellation carries its own memory failure');
            }
        }
        for my $mode (qw(disconnected transport rejoin runtime policy disabled config)) {
            my ($room,$ai,$rt)=$open->();
            $turn->($room,'Reader','Je voudrais te parler');
            my $old=$room->{wit_runtime_state};
            $room->{irc}{up}=0 if $mode eq 'disconnected';
            $room->{irc}=bless({up=>1},'MB1797Transport') if $mode eq 'transport';
            $old->{generation}++ if $mode eq 'rejoin';
            $room->{wit_runtime_state}=bless({generation=>1},'MB818RuntimeGeneration') if $mode eq 'runtime';
            Mediabot::AI::MetaActivation::note_policy_change($room,'#test') if $mode eq 'policy';
            $room->{conf}{'meta_ai.ENABLED'}=0 if $mode eq 'disabled';
            $room->{conf}{'meta_ai.RATE_MAX'}=10 if $mode eq 'config';
            my $line=$mode =~ /^(transport|runtime|policy)$/ ? 'Dis m’en plus' : 'sur le moteur';
            ok(!$turn->($room,'Reader',$line) && !$rt->channel_inflight('#test'),
                "$mode cannot restore a detached follow-up");
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
            ok(@{$ai->{calls}}==5 && @sent==1,'late completion stays silent without forwarding detail');
        }
        for my $mode (qw(deadline disconnected after_join failed_join)) {
            my ($room,$ai,$rt)=$open->();
            $now+=58 if $mode eq 'deadline';
            $turn->($room,'Reader','Je voudrais te parler');
            Mediabot::AI::MetaActivation::note_policy_change($room,'#other');
            ok($turn->($room,'Reader','surtout les silences'),'another channel policy leaves the detail eligible');
            $now+=3 if $mode eq 'deadline';
            $room->{irc}{up}=0 if $mode eq 'disconnected';
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
            if ($mode eq 'after_join' || $mode eq 'failed_join') {
                Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'after_join';
                $ai->{calls}[5]{done}->($mode eq 'after_join'?
                    {ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'}:{ok=>0,status=>503});
                is(scalar @{$ai->{calls}},6,'no third classifier');
            } else {
                is(scalar @{$ai->{calls}},5,'do not forward stale detail');
            }
            is(scalar @sent,1,"$mode stays silent");
            ok(!$rt->channel_inflight('#test'),'no abandoned reservation');
        }
        for my $mode (qw(recover expired interrupted ignore unsafe repeated elapsed changed_account)) {
            my ($room,$ai,$rt)=$open->();
            my $start_time=$now;
            my $failed={ok=>0,status=>429,error=>'http_error',failure_category=>'quota'};
            $turn->($room,'Reader',$answer);
            $ai->{calls}[4]{done}->($failed);
            $now+=61 if $mode eq 'expired';
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
            $ai->{calls}[5]{done}->($mode eq 'ignore' ? {ok=>1,answer=>'{"decision":"IGNORE"}'}
                : $mode eq 'unsafe' ? {ok=>1,answer=>'{"decision":"REACT","reaction":"#room"}'}
                : {ok=>0,status=>503});
            is(scalar @sent,1,"$mode never sends on failed or declined admission");
            is(scalar @{$ai->{calls}},6,"$mode no automatic third request");
            is(($rt->{lastma}[0] =~ /next=reopened/ ? 1:0),
                $mode =~ /^(recover|repeated|elapsed|changed_account)$/ ? 1:0,
                "$mode classifier records recovery before the next line");
            $now+=61 if $mode eq 'elapsed';
            local $account->{authenticated}=$mode eq 'changed_account'?0:1;
            my $again=$turn->($room,'Reader','Je voulais encore te demander quelque chose');
            my $expected=$mode eq 'recover' || $mode eq 'repeated';
            is(!!$again,!!$expected,"$mode next line admission");
            if ($again && $expected) {
                my $logs=join(' ',@{$room->{logger}{lines}});
                like($logs,qr/decision=turn_reopened.*decision=turn_rate_limited/,'recovery diagnostics');
                my $request=$ai->{calls}[6]{request};
                is($request->{provider},'anthropic','skip recently quota-limited classifier');
                unlike(encode_json($request->{messages}),qr/\Q$answer\E/,'failed line not replayed');
                if ($mode eq 'recover') {
                    $ai->{calls}[6]{done}->({ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'});
                    is(scalar @sent,2,'next message gets one answer');
                } else {
                    $ai->{calls}[6]{done}->($failed);
                    $ai->{calls}[7]{done}->($failed);
                    ok(!$turn->($room,'Reader',$answer),'no indefinite reopening');
                }
            }
            $now=$start_time;
        }
        for my $delay (0,59,60) {
            my ($room,$ai,$rt)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            ask($room,'Reader','#test','Bonjour !');
            $ai->{calls}[0]{done}->({ok=>0,status=>429,error=>'http_error'});
            drafts($ai,0,0); # duplicate completion for the failed provider is ignored
            final($ai,3,'Quel est le problème ?');
            $now+=$delay;
            $turn->($room,'Reader',$answer);
            is($ai->{calls}[4]{request}{provider},$delay<60?'anthropic':'openai',
                "ensemble rate limit and expiry at $delay seconds");
            $ai->{calls}[4]{done}->({ok=>0,status=>503});
            is($ai->{calls}[5]{request}{provider},$delay<60?'gemini':'anthropic',
                'backup respects rate limit too');
            $ai->{calls}[5]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'});
            $now-=$delay;
        }
        for my $mode (qw(quota interrupted both_failed launch missing)) {
            my ($room,$ai,$rt)=$open->();
            my $failed={ok=>0,status=>429,error=>'http_error',failure_category=>'quota',
                answer=>'private-text',error_message=>'private-detail'};
            if ($mode eq 'launch') {
                my $submit=\&MB818RuntimeClient::submit;
                local *MB818RuntimeClient::submit=sub {
                    return 0 if $_[1]{provider} eq 'openai';
                    return $submit->(@_);
                };
                ok($turn->($room,'Reader',$answer),'synchronous rejection handled');
            } else {
                ok($turn->($room,'Reader',$answer),'admit before simulated failure');
                Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
                $ai->{calls}[4]{done}->($mode eq 'missing'?{ok=>1,answer=>'{}'}:$failed);
                $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'});
            }
            if ($mode eq 'interrupted') {
                is(scalar @{$ai->{calls}},5,'no retry after another speaker');
                next;
            }
            my $index=$mode eq 'launch'?4:5;
            my $backup=$ai->{calls}[$index];
            is($backup->{request}{provider},'anthropic','use different configured provider');
            is_deeply($backup->{request}{messages},$ai->{calls}[4]{request}{messages},'same limited exchange');
            my $fence=chr(96)x3;
            $backup->{done}->($mode eq 'both_failed' ? $failed :
                {ok=>1,status=>200,answer=>$fence."json\n".'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'."\n".$fence});
            $backup->{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
            is(scalar @sent,$mode eq 'both_failed'?1:2,'at most one reply');
            is(scalar @{$ai->{calls}},$index+1,'no third attempt');
            ok(!$rt->channel_inflight('#test'),'release channel');
            my $logs=join("\n",@{$room->{logger}{lines}});
            like($logs,qr/turn_provider=openai outcome=api_failure status=429 error=http_error category=quota.*attempt=1/,
                'diagnose provider quota') if $mode eq 'quota';
            like($logs,qr/turn_provider=anthropic .*attempt=2/,'diagnose backup');
            unlike($logs,qr/private-text|private-detail|\Q$answer\E/,'no raw content in logs');
        }
        {
            my ($room,$ai,$rt)=$open->();
            # Simulate a recently unavailable second contributor.
            delete $rt->{last_usable}{anthropic};
            $turn->($room,'Reader',$answer);
            $ai->{calls}[4]{done}->({ok=>0,status=>503});
            is($ai->{calls}[5]{request}{provider},'gemini','prefer working contributor');
            $ai->{calls}[5]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'});
            is(scalar @sent,1,'honour backup silence');
            is(scalar @{$ai->{calls}},6,'one backup only');
        }
        for my $mode (qw(REACT REPLY IGNORE invalid unsafe interrupted changed expired)) {
            my ($room,$ai,$rt)=$open->();
            my $dir=File::Basename::dirname($room->{config_file});
            ok($turn->($room,'Reader',$answer),'open question permits a semantic decision');
            is(scalar @{$ai->{calls}},5,'one decision request before any ensemble');
            my $call=$ai->{calls}[4];
            is($call->{request}{purpose},'meta_turn','separate routing purpose');
            is_deeply([map {$_->{content}} @{$call->{request}{messages}}],
                ['Bonjour !','Salut ! Quel est le problème ? 🙂',$answer],'only the conversational pair and current text');
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
            $room->{wit_runtime_state}{generation}++ if $mode eq 'changed';
            $now+=10000000 if $mode eq 'expired';
            my $raw=$mode eq 'invalid'?'probably reply':$mode eq 'unsafe'?'{"decision":"REACT","reaction":"Visit https://example.org"}':
                encode_json({decision=>$mode =~ /^(changed|interrupted|expired)$/?'REPLY':$mode,reaction=>'Un petit tour sous le capot !'});
            $call->{done}->({ok=>1,answer=>$raw});
            $now-=10000000 if $mode eq "expired";
            $call->{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
            if ($mode eq 'invalid') {
                $ai->{calls}[5]{done}->({ok=>1,answer=>'still malformed'});
            }
            if ($mode eq 'REPLY') {
                is(scalar @{$ai->{calls}},8,'ensemble requested once');
                $social->($ai,5,'On regarde ensemble.');
            }
            my @cancel=grep {/decision=.*_cancel_/} @{$room->{logger}{lines}};
            is_deeply(\@cancel,$mode eq 'interrupted'?['META_AI decision=turn_cancel_interrupted']
                :$mode =~ /^(changed|expired)$/?['META_AI decision=turn_cancel_stale']:[],
                "$mode has one fixed cancellation reason only when cancelled");
            if (@cancel) {
                my $cause=$mode eq 'changed'?'stale':$mode;
                like($rt->{lastma}[0],qr/cancelled \| stage=turn \| cause=$cause\z/,'fixed classifier cancellation detail');
            }
            unlike($rt->{lastma}[0],qr/turn=/,'no decision before classifier completion') if @cancel;
            like($rt->{lastma}[0],qr/failed .*turn=FAILED\z/,'invalid classification has a fixed label') if $mode eq 'invalid';
            my $count=$mode =~ /^(REPLY|REACT)$/ ? 2:1;
            is(scalar @sent,$count,"$mode delivery count");
            is(scalar @{history($dir)},$count,'only delivered turns stored');
            is(scalar @{$ai->{calls}},$mode eq 'REPLY'?9:$mode eq 'invalid'?6:5,'no extra calls');
            ok(!$rt->channel_inflight('#test'),'reservation released');
            is_deeply(\@queries,[],'no decision web search');
        }
        {
            my ($room,$ai,$rt)=$open->();
            my $line='Je cherche une explication';
            my $window=Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$line);
            ask($room,'Bob','#test','Bonjour !');
            Mediabot::AI::MetaRuntime::handle_followup($room,$window,
                ['Reader','ident','public.example.org'],'Reader','#test',$line);
            like($room->{logger}{lines}[-1],qr/decision=channel_busy/,'same channel stays busy');
            ok(!$rt->{followups}{'#test'} && $rt->channel_inflight('#test'),'never reopen over a newer job');
        }
        for my $line ('ok','mais','Une seconde') {
            my ($room,$ai,$rt)=$open->();
            my $old=Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$line);
            my $aside=$line eq 'Une seconde';
            $old->{author_only}='author' if $aside;
            ask($room,'Bob','#test','Bonjour !');
            my $job=$rt->{jobs}{'#test'};
            my $timers=scalar @timers;
            is(Mediabot::AI::MetaRuntime::handle_followup($room,$old,
                ['Reader','ident','public.example.org'],'Reader','#TEST',$line),$aside?0:1,
                'keep the original ambient routing decision');
            ok($job && $rt->{jobs}{'#test'}==$job && !$rt->{followups}{'#test'},
                'late input cannot restore a window alongside a newer job');
            is(scalar @timers,$timers,'no late fragment timer');
        }
        for my $line ('ok','mais','Je cherche une explication') {
            my ($room,$ai,$rt)=$open->();
            my $old=Mediabot::AI::MetaRuntime::take_followup($room,'Reader','#test',$line);
            ask($room,'Reader','#test','Bonjour !');
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'}) if @{$ai->{calls}}==5;
            $social->($ai,scalar(@{$ai->{calls}})-3,'Quel autre point veux-tu aborder ?');
            my $count=scalar @{$ai->{calls}};
            my $new=$rt->{followups}{'#test'};
            ok($new && !$rt->channel_inflight('#test'),'newer reply has finished');
            is(Mediabot::AI::MetaRuntime::handle_followup($room,$old,
                ['Reader','ident','public.example.org'],'Reader','#TEST',$line),0,'discard late input');
            is($rt->{followups}{'#test'},$new,'preserve the newer invitation across channel case');
            is(scalar @{$ai->{calls}},$count,'late input starts no classification');
            ok($turn->($room,'Reader','Je voudrais comprendre le problème'),'new invitation remains usable');
            is(scalar @{$ai->{calls}},$count+1,'only the new follow-up is classified');
            $ai->{calls}[$count]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'}) if $ai->{calls}[$count];
        }
        for my $ttl (60,120) {
            my ($room,$ai,$rt)=$open->();
            my $window=delete $rt->{followups}{'#test'};
            my $at=$window->{at};
            my $windows=$rt->{followups};
            $windows->{"#active$_"}={at=>$at} for 1..127;
            $windows->{'#edge'}={at=>$at+10-$ttl,author_only=>$ttl==120?'author':undef};
            ok(!$rt->_reopen_followup('#test',$window,$at+10),"keep the last slot at exactly $ttl seconds");
            is($rt->_reopen_followup('#test',$window,$at+11),'reopened',"reclaim an expired $ttl second slot");
            ok(!exists($windows->{'#edge'}) && keys(%$windows)==128,'only the expired room was replaced');
            is($windows->{'#test'}{at},$at,'recovery preserves the original deadline');
        }
        for my $mode (qw(free cue outsider repeated quota expired peer)) {
            my ($room,$ai,$rt)=fixture();
            $room->{conf}{'meta_ai.MAX_JOBS'}=1;
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            ask($room,'Reader','#test','Bonjour !');
            my $question='Salut ! Quel est le problème ?';
            $social->($ai,0,$question);
            ask($room,'Bob','#other','Une autre discussion');
            local $account->{registered}=$mode eq 'outsider'?'Other':'Teuk';
            $turn->($room,'Reader',$mode eq 'cue' || $mode eq 'outsider'?'Et pourquoi ?':'Je cherche une explication');
            like($room->{logger}{lines}[-1],qr/decision=global_busy/,'keep global capacity refusal visible');
            is(($rt->{lastma}[0] =~ /global_busy \| next=reopened/ ? 1:0),$mode eq 'outsider'?0:1,
                "$mode capacity recovery reflects pilot eligibility");
            $account->{registered}='Teuk';
            $turn->($room,'Reader','Je précise ma demande') if $mode eq 'repeated';
            is(scalar @{$ai->{calls}},7,'leave the other channel alone while busy');
            $social->($ai,4,'Bonjour Bob.');
            is(scalar @{$ai->{calls}},8,'no replay on release');
            if ($mode eq 'quota') {
                push @{$rt->{rate}{'#test'}},($now-59)x3;
                $turn->($room,'Reader','Je précise ma demande');
                like($room->{logger}{lines}[-1],qr/decision=channel_rate/,'second refusal observes the quota');
            }
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'peer';
            $now+=$mode eq 'expired'?61:2;
            my $fresh='Je voudrais comprendre le problème';
            $turn->($room,'Reader',$fresh);
            if ($mode eq 'free' || $mode eq 'cue') {
                is(scalar @{$ai->{calls}},9,"$mode resumes after another channel finishes");
                if (my $call=$ai->{calls}[8]) {
                    is_deeply([map {$_->{content}} @{$call->{request}{messages}}],
                        ['Bonjour !',$question,$fresh],'exclude refused text and unrelated conversation');
                    $call->{done}->({ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'});
                    is(scalar @sent,3,'reply once to the new line');
                }
            } else {
                ok(@{$ai->{calls}}==8 && @sent==2,"$mode stops capacity recovery");
            }
            ok(!$rt->channel_inflight('#test') && !$rt->channel_inflight('#other'),'both channels released');
        }
        for my $mode (qw(recover repeated interrupted elapsed stale logout)) {
            my ($room,$ai,$rt)=$open->();
            my $start=$now;
            my $fail=sub {
                my ($index)=@_;
                $ai->{calls}[$index]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
                $ai->{calls}[$_]{done}->({ok=>0,status=>503}) for $index+1..$index+2;
                Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
                $room->{wit_runtime_state}{generation}++ if $mode eq 'stale';
                $ai->{calls}[$index+3]{done}->({ok=>0,status=>503});
                is(($rt->{lastma}[0] =~ /next=reopened/ ? 1:0),
                    $index==4 && $mode !~ /^(interrupted|stale)$/ ? 1:0,
                    "$mode report draft recovery only once");
            };
            $now+=10;
            $turn->($room,'Reader','Je cherche une explication');
            $fail->(4);
            like($rt->{lastma}[0],qr/(?:cancelled|all_providers_failed) .*turn=REPLY\z/,
                'keep the classification across asynchronous failure or cancellation');
            ok(@{$ai->{calls}}==8 && @sent==1 && !@notices,'total draft failure stays silent without retry');
            $now=$start+($mode eq 'elapsed'?61:12);
            local $account->{authenticated}=$mode ne 'logout';
            my $fresh='Je voudrais comprendre le problème';
            $turn->($room,'Reader',$fresh);
            if ($mode eq 'recover' || $mode eq 'repeated') {
                is(scalar @{$ai->{calls}},9,"$mode classifies a fresh follow-up");
                if (my $call=$ai->{calls}[8]) {
                    is_deeply([map {$_->{content}} @{$call->{request}{messages}}],
                        ['Bonjour !','Salut ! Quel est le problème ? 🙂',$fresh],'no replay of the failed turn');
                    if ($mode eq 'repeated') {
                        $fail->(8);
                        ok(!$turn->($room,'Reader',$fresh),'no second recovery after draft failure');
                    } else {
                        $call->{done}->({ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'});
                        is(scalar @sent,2,'one reply to the fresh line');
                    }
                }
            } else {
                is(scalar @{$ai->{calls}},8,"$mode prevents recovery");
            }
            ok(!$rt->channel_inflight('#test'),'release channel after draft failure');
            $now=$start;
        }
        for my $registered (qw(Teuk Other)) {
            my ($room,$ai,$rt)=$open->();
            local $account->{registered}=$registered;
            $turn->($room,'Reader','Et pourquoi ?');
            $accepted=0;
            $social->($ai,4,'Voici une explication.');
            $accepted=1;
            is(($rt->{lastma}[0] =~ /next=reopened/ ? 1:0),$registered eq 'Teuk'?1:0,
                'ordinary cue reports only authenticated recovery');
            $account->{registered}='Teuk';
            $turn->($room,'Reader','Je voudrais comprendre le problème');
            is(scalar @{$ai->{calls}},$registered eq 'Teuk'?9:8,"$registered ordinary cue checks pilot identity at refusal");
            $ai->{calls}[8]{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'}) if $ai->{calls}[8];
            ok(!$rt->channel_inflight('#test') && @sent==1,'no delivery retry for an ordinary cue');
        }
        for my $mode (qw(success stale timer evicted interrupted detached expired)) {
            my ($room,$ai,$rt)=$open->();
            $turn->($room,'Reader','Je cherche une explication');
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
            $rt->{schedule_cb}=sub {die 'PRIVATE_TIMER'} if $mode eq 'timer';
            $social->($ai,5,'Long response. 'x40);
            if ($mode eq 'timer') {
                like($rt->{lastma}[0],qr/\| timer_failed \| accepted=1 \| turn=REPLY\z/,
                    'timer error contains only the fixed code and accepted count');
                next;
            }
            like($rt->{lastma}[0],qr/\| pending \| turn=REPLY\z/,'paced reply is not complete');
            $rt->_remember_route("#room$_",'gate','channel_rate') for 1..($mode eq 'evicted'?10:1);
            my @before=@{$rt->{lastma}};
            $room->{wit_runtime_state}{generation}++ if $mode eq 'stale';
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
            my $successor={};
            $rt->{jobs}{'#test'}=$successor if $mode eq 'detached';
            my $before_timer=$now;
            $now+=10000000 if $mode eq 'expired';
            $timers[-1][1]->() for 1..2;
            $now=$before_timer;
            is($rt->{jobs}{'#test'},$successor,'late timer preserves successor') if $mode eq 'detached';
            if ($mode eq 'evicted') {
                is_deeply($rt->{lastma},\@before,'late completion cannot restore an evicted entry');
                next;
            }
            is($rt->{lastma}[0],$before[0],'newer decision unchanged');
            my $outcome=$mode eq 'success' ? 'ok | accepted=2 | next=60s'
                : "stale_context | accepted=1 | stage=delivery | cause=$mode";
            like($rt->{lastma}[1],qr/\| \Q$outcome\E \| turn=REPLY\z/,'update the original entry only');
            is(scalar @{$rt->{lastma}},3,'no duplicate history row');
        }
        for my $mode (qw(recover repeated partial exception stale interrupted expired logout)) {
            my ($room,$ai,$rt)=$open->();
            my $dir=File::Basename::dirname($room->{config_file});
            my $start=$now;
            my $reject=sub {
                my ($index)=@_;
                $ai->{calls}[$index]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
                my $attempts=0;
                local *Mediabot::Helpers::botPrivmsg=sub {
                    ++$attempts;
                    die 'transport exception' if $mode eq 'exception';
                    $room->{wit_runtime_state}{generation}++ if $mode eq 'stale';
                    Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
                    return $mode eq 'partial' && $attempts==1;
                };
                $social->($ai,$index+1,$mode eq 'partial'?'Long response. 'x40:'Une piste pour commencer.');
                $timers[-1][1]->() if $mode eq 'partial' && @timers;
                is($attempts,$mode eq 'partial'?2:1,'never retry a refused send');
                my $failure=$mode eq 'exception'?'send_error':'send_refused';
                my $n=$mode eq 'partial'?1:0;
                my $next=$index==4 && $mode =~ /^(recover|repeated|expired|logout)$/ ? ' | next=reopened' : '';
                like($rt->{lastma}[0],qr/\| \Q$failure\E \| accepted=$n\Q$next\E \| turn=REPLY\z/,
                    'one fixed failure reason and local count with original classification');
            };
            $now+=10;
            $turn->($room,'Reader','Je cherche une explication');
            $reject->(4);
            is(scalar @{history($dir)},1,'no failed exchange in memory');
            $now=$start+($mode eq 'expired'?61:12);
            local $account->{authenticated}=$mode ne 'logout';
            my $fresh='Je voudrais comprendre le problème';
            $turn->($room,'Reader',$fresh);
            if ($mode eq 'recover' || $mode eq 'repeated') {
                is(scalar @{$ai->{calls}},10,"$mode classify the new line after initial refusal");
                if (my $call=$ai->{calls}[9]) {
                    is_deeply([map {$_->{content}} @{$call->{request}{messages}}],
                        ['Bonjour !','Salut ! Quel est le problème ? 🙂',$fresh],'only the delivered exchange and fresh line');
                    if ($mode eq 'repeated') {
                        $reject->(9);
                        ok(!$turn->($room,'Reader',$fresh),'no second recovery after refusal');
                    } else {
                        $call->{done}->({ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'});
                        is(scalar @sent,2,'one reply to the fresh line');
                    }
                }
            } else {
                is(scalar @{$ai->{calls}},9,"$mode prevents delivery recovery");
            }
            ok(!$rt->channel_inflight('#test'),'release channel after delivery refusal');
            $now=$start;
        }
        for my $mode (qw(channel global cue repeated expired peer logout outsider failed)) {
            my ($room,$ai,$rt)=$open->();
            my $start=$now;
            my $global=$mode eq 'global';
            my $key=$global?'__global__':'#test';
            # The bucket frees up at +20 s, well inside the original window.
            push @{$rt->{rate}{$key}},($now-40)x($global?7:3);
            $now+=19;
            my $cue=$mode eq 'cue' || $mode eq 'outsider';
            local $account->{registered}=$mode eq 'outsider'?'Other':'Teuk';
            my $blocked=$cue?'Et pourquoi ?':'Je cherche une explication';
            $turn->($room,'Reader',$blocked);
            is(scalar @{$ai->{calls}},4,"$mode does not bypass the quota");
            like($room->{logger}{lines}[-1],$global?qr/decision=global_rate/:qr/decision=channel_rate/,
                'keep the rate diagnostic');
            is(($rt->{lastma}[0] =~ /_rate \| next=reopened/ ? 1:0),$mode eq 'outsider'?0:1,
                "$mode rate recovery reflects pilot eligibility");
            $account->{registered}='Teuk';
            $turn->($room,'Reader','Je précise ma demande') if $mode eq 'repeated';
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'peer';
            $now=$start+($mode eq 'expired'?61:21);
            local $account->{authenticated}=$mode ne 'logout';
            my $fresh='Je voudrais comprendre le problème';
            $turn->($room,'Reader',$fresh);
            if ($mode =~ /^(repeated|expired|peer|logout|outsider)$/) {
                ok(@{$ai->{calls}}==4 && @sent==1,"$mode stops recovery");
            } else {
                is(scalar @{$ai->{calls}},5,"$mode admits a new line once the bucket clears");
                if (my $call=$ai->{calls}[4]) {
                    is_deeply([map {$_->{content}} @{$call->{request}{messages}}],
                        ['Bonjour !','Salut ! Quel est le problème ? 🙂',$fresh],'only the delivered exchange and new line');
                    if ($mode eq 'failed') {
                        $call->{done}->({ok=>0,status=>503});
                        $ai->{calls}[5]{done}->({ok=>0,status=>503});
                        ok(!$turn->($room,'Reader',$fresh),'classifier failure cannot reopen twice');
                    } else {
                        $call->{done}->({ok=>1,answer=>'{"decision":"LISTEN","reaction":"Quel point veux-tu aborder ?"}'});
                        is(scalar @sent,2,'one answer to the new message');
                    }
                }
            }
            ok(!$rt->channel_inflight('#test'),'no pending request');
            $now=$start;
        }
        for my $mode (qw(open RATE_MAX GLOBAL_RATE_MAX DAILY_LIMIT fallback)) {
            my ($room,$ai)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            my $limit=$mode eq 'fallback'?'RATE_MAX':$mode;
            $room->{conf}{"meta_ai.$limit"}=1 unless $mode eq 'open';
            ask($room,'Reader','#test','Donne un exemple de question');
            my $text=$mode eq 'fallback'?"I don't have a reliable answer to that":'Qui a ouvert la porte ?';
            $social->($ai,0,$text,undef,undef,$text);
            is(scalar @{$ai->{calls}},4,"$mode keeps the same request count");
            is(scalar(grep {$_->{request}{system}=~/SELF-CONTAINED TURN/} @{$ai->{calls}}),
                $mode eq 'open'?0:4,"$mode signals the available budget to drafts and writer");
            if ($mode eq 'fallback') {
                like($sent[-1][1],qr/^Il me manque des éléments[^?]+\z/,'local recovery does not ask a question');
            } else {
                is($sent[-1][1],$text,'requested question stays intact');
            }
            if ($mode ne 'open') {
                unlike($ai->{calls}[3]{request}{system},qr/Set expected_reply to "choice"/,'no invitation instructions');
            }
        }
        {
            my ($room,$ai)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            $room->{conf}{'meta_ai.RATE_MAX'}=2;
            ask($room,'Reader','#test','Bonjour');
            $social->($ai,0,'Salut !');
            $now+=30;
            $turn->($room,'Reader','Et pourquoi ?');
            $social->($ai,4,'Voilà un exemple.');
            like($ai->{calls}[7]{request}{system},qr/SELF-CONTAINED TURN/,'second turn fills quota');
            $now+=60;
            ok($turn->($room,'Reader','Et ensuite ?'),'still eligible when both slots reopen');
            $social->($ai,8,'On continue ?');
            unlike($ai->{calls}[11]{request}{system},qr/SELF-CONTAINED TURN/,'quota hint expires with the request');
        }
        {
            my ($room,$ai)=$open->();
            for my $line ('Alice: bonjour','Les notes : un : deux','Mon token : exemple','Le lien : exemple.org') {
                ok(!Mediabot::AI::MetaRuntime::_probe_candidate($line),'reject unsafe or ambiguous punctuation');
            }
            my $line='Notre vieux slogan : tous en scène';
            ok(!Mediabot::AI::MetaRuntime::standalone_request($line),'no standalone trigger');
            ok(!Mediabot::AI::MetaRuntime::_safe_line($line),'no relaxed public lookup');
            $turn->($room,'Reader',$line);
            my $call=$ai->{calls}[4];
            is($call->{request}{messages}[-1]{content},$line,'preserve punctuation in an open conversation');
            $call->{done}->({ok=>1,answer=>'{"decision":"IGNORE"}'}) if $call->{done};
            is(scalar @sent,1,'no response on IGNORE');
        }
        is((Mediabot::AI::MetaChat::_turn_result('{"decision":"NARRATE"}',0,0,0,0,0))[0],
            'FAILED','narration cannot bypass normal admission');
        for my $verify (0,1) {
            my ($room,$ai,$rt)=$open->();
            $now+=20;
            $turn->($room,'Reader','En fait le nom venait de Radio404');
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REACT","reaction":"Quel genre de musique ?"}'});
            $now+=20;
            $turn->($room,'Reader','Des choses non commerciales');
            $ai->{calls}[5]{done}->({ok=>1,answer=>'{"decision":"REACT","reaction":"Une radio hors des gros labels.","expected_reply":"story"}'});
            $now+=20;
            $turn->($room,'Reader',$verify?'Peux-tu vérifier le slogan de Radio404 ?':'Notre slogan : pas de soupe FM');
            my $gate=$ai->{calls}[6];
            like($gate->{request}{system},qr/NARRATE/,'marked story offers contextual narration');
            is(scalar @{$gate->{request}{messages}},3,'only one pair for classification');
            $gate->{done}->({ok=>1,answer=>encode_json({decision=>$verify?'REPLY':'NARRATE'})});
            like($ai->{calls}[7]{request}{messages}[2]{content},qr/Radio404/,'draft sees earlier station name');
            for my $i (7..9) {
                my $web=$i!=9;
                $ai->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
                    answer=>$web?'Unverified guess':'Une devise sans concession.',
                    needs_web=>$web?1:0,task_type=>$web?'factual':'conversation',
                    external_fact=>$web?'radio slogan':'',query=>$web?'radio slogan':''})});
            }
            is(scalar @queries,$verify,'only an information request may start a search');
            next if $verify;
            my $writer=$ai->{calls}[10];
            unlike($writer->{request}{system},qr/Unverified guess/,'exclude unverified suggestions');
            like($writer->{request}{messages}[2]{content},qr/Radio404/,'writer sees the same station');
            final($ai,10,'Radio404 affichait la couleur avec ce slogan.');
            like($rt->{lastma}[0],qr/chat .*web=no/,'record conversation without Web');
            is_deeply([map { /turn=([A-Z]+)\z/ ? $1 : '-' } @{$rt->{lastma}}],
                [qw(NARRATE REACT REACT -)],'different decisions on the same chat route, newest first');
            is_deeply([scalar @sent,scalar @{$ai->{calls}}],[4,11],'one answer with normal writing cost');
        }
        for my $mode (qw(brief written quota finished unmarked logout peer expired ignore)) {
            my ($room,$ai,$rt)=$open->();
            $now+=20 unless $mode eq 'quota';
            $turn->($room,'Reader','En fait le nom venait de Radio404');
            $ai->{calls}[4]{done}->({ok=>1,answer=>'{"decision":"REACT","reaction":"Quel genre de musique ?"}'});
            $now+=20 unless $mode eq 'quota';
            $turn->($room,'Reader','Des choses non commerciales');
            like($ai->{calls}[5]{request}{system},qr/expected_reply="story"/,'second reaction may mark an ongoing narrative');
            my $reply='Une programmation loin des gros labels.';
            my $idx=6;
            if ($mode eq 'brief') {
                $ai->{calls}[5]{done}->({ok=>1,answer=>encode_json({decision=>'REACT',reaction=>$reply,expected_reply=>'story'})});
            } else {
                $ai->{calls}[5]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
                $social->($ai,6,$reply,$mode eq 'unmarked'?'other':'story');
                $idx=10;
            }
            $now+=$mode eq 'expired'?61:5;
            local $account->{authenticated}=$mode ne 'logout';
            $turn->($room,$mode eq 'peer'?'Bob':'Reader','Notre slogan : pas de soupe FM');
            unless ($mode =~ /^(brief|written|quota|finished|ignore)$/) {
                is(scalar @{$ai->{calls}},$idx,"$mode blocks third story turn");
                next;
            }
            is(scalar @{$ai->{calls}},$idx+1,"$mode classifies third story turn");
            my $call=$ai->{calls}[$idx] or next;
            like($call->{request}{system},qr/same story/,'require narrative continuity on third turn');
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$mode eq 'ignore'?'IGNORE':'REACT',
                reaction=>'La devise colle au programme.',expected_reply=>$mode eq 'finished'?'other':'story'})});
            is(scalar @sent,$mode eq 'ignore'?3:4,'one reaction or silence');
            like($rt->{lastma}[0],qr/ignored .*turn=IGNORE\z/,'silent decision stays visible') if $mode eq 'ignore';
            like($rt->{lastma}[1],qr/turn=REPLY\z/,'writer decision belongs to previous turn') if $mode eq 'written';
            $now+=20 unless $mode eq 'quota';
            $turn->($room,'Reader','Tu affichais le titre en cours');
            like($rt->{lastma}[0],qr/channel_rate/,'story still consumes normal quota') if $mode eq 'quota';
            is(scalar @{$ai->{calls}},$idx+($mode =~ /^(ignore|finished|quota)$/?1:2),'only a fresh marker permits a fourth check');
        }
        for my $mode (qw(story brief ignore logout expired peer nick secret url unmarked)) {
            my ($room,$ai,$rt)=$open->();
            $now+=20;
            $turn->($room,'Reader','Je ne sais pas');
            $social->($ai,4,'Quel détail te gêne ?');
            $now+=20;
            $turn->($room,'Reader',$answer);
            $ai->{calls}[8]{done}->({ok=>1,answer=>encode_json({decision=>'REACT',reaction=>'Quel rôle avais-je au début ?'})});
            $now+=20;
            my $detail='Tu affichais les horaires au théâtre';
            $turn->($room,'Reader',$detail);
            my $reply='Je tenais donc le panneau des séances.';
            my $idx=10;
            if ($mode eq 'brief') {
                $ai->{calls}[9]{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({decision=>'REACT',reaction=>$reply,expected_reply=>'story'})});
            } else {
                $ai->{calls}[9]{done}->({ok=>1,answer=>'{"decision":"REPLY"}'});
                $social->($ai,10,$reply,$mode eq 'unmarked'?'other':'story');
                like($ai->{calls}[10]{request}{system},qr/Accept a narrower role/,'draft respects the correction') if $mode eq 'story';
                like($ai->{calls}[13]{request}{system},qr/Skip repeated interjections/,'writer avoids filler') if $mode eq 'story';
                $idx=14;
            }
            $now+=$mode eq 'expired'?61:5;
            local $account->{authenticated}=$mode ne 'logout';
            my %bad=(nick=>'La devise était : Bob décide',secret=>'Le mot de passe était : privé',url=>'Le site était : https://example.org');
            my $line=$bad{$mode}//'La devsie était : place au spectacle';
            $turn->($room,$mode eq 'peer'?'Bob':'Reader',$line);
            unless ($mode =~ /^(story|brief|ignore)$/) {
                is(scalar @{$ai->{calls}},$idx,"$mode blocks story continuation");
                next;
            }
            is(scalar @{$ai->{calls}},$idx+1,"$mode checks the new detail");
            my $call=$ai->{calls}[$idx] or next;
            is_deeply([map {$_->{content}} @{$call->{request}{messages}}],[$detail,$reply,$line],
                'classify the unmodified line in the last exchange');
            like($call->{request}{system},qr/same story/,'require continuity without an earlier question');
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$mode eq 'ignore'?'IGNORE':'REACT',
                reaction=>'Le panneau avait son propre slogan.',expected_reply=>'story'})});
            is(scalar @sent,$mode eq 'ignore'?4:5,'respect the semantic decision');
            like($rt->{lastma}[0],qr/next=limit \| turn=REACT\z/,'story reaches hard limit') unless $mode eq 'ignore';
            ok(!$turn->($room,'Reader',$detail),'no fifth turn');
        }
        for my $mode (qw(offer choice digit ignored interrupted peer logout expired limited ordinary statement)) {
            my ($room,$ai,$rt)=$open->();
            $now+=20 unless $mode eq 'limited';
            $turn->($room,'Reader','Je ne sais pas');
            $social->($ai,4,'Quel détail te gêne ?');
            $now+=20 unless $mode eq 'limited';
            $turn->($room,'Reader',$answer);
            $ai->{calls}[8]{done}->({ok=>1,answer=>encode_json({decision=>'REACT',reaction=>'On creuse ?'})});
            $now+=20 unless $mode eq 'limited';
            $turn->($room,'Reader','Et pourquoi ?');
            $ai->{calls}[9]{done}->({ok=>1,answer=>encode_json({decision=>'REPLY'})});
            my $offer=$mode eq 'offer';
            my $question=$offer?'Tu veux un exemple ?':'Quel format, 1) texte ou 2) PDF ?';
            $question='Voici les formats.' if $mode eq 'statement';
            $social->($ai,10,$question,$mode eq 'ordinary'?'other':$offer?'offer':'choice');
            $now+=$mode eq 'expired'?61:5;
            local $account->{authenticated}=$mode ne 'logout';
            my $line=$offer?'oui':$mode eq 'digit'?'2':'PDF';
            $turn->($room,$mode eq 'peer'?'Bob':'Reader',$line);
            if ($mode =~ /^(peer|logout|expired|limited|ordinary|statement)$/) {
                is(scalar @{$ai->{calls}},14,"$mode blocks the extra classification");
                like($room->{logger}{lines}[-1],qr/decision=channel_rate/,'no quota exemption') if $mode eq 'limited';
                next;
            }
            is(scalar @{$ai->{calls}},15,"$mode enters semantic admission once");
            my $call=$ai->{calls}[14] or next;
            is_deeply([map {$_->{content}} @{$call->{request}{messages}}],['Et pourquoi ?',$question,$line],
                'only the latest pair and selection are classified');
            like($call->{request}{system},$offer?qr/accepts a concrete offer/:qr/directly answers your preceding question/,
                'require a direct answer');
            Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$mode eq 'ignored'?'IGNORE':'REPLY'})});
            if ($mode eq 'ignored' || $mode eq 'interrupted') {
                ok(@sent==4 && @{$ai->{calls}}==15,"$mode stops before generation");
            } else {
                $social->($ai,15,'Tu veux un autre exemple ?','offer');
                is(scalar(grep {$_->{request}{system}=~/SELF-CONTAINED TURN/} @{$ai->{calls}}[14..18]),
                    5,'final classifier, contributors and writer know the depth limit');
                is(scalar @sent,5,'one extra answer');
                $now+=20;
                ok(!$turn->($room,'Reader','oui'),'a repeated invitation cannot open a fifth slot');
            }
            ok(!$rt->channel_inflight('#test'),'no pending work after the extra turn');
        }
        # Only an actual question can invite a third classified answer.
        for my $mode (qw(reply react ignore interrupted timeout unauthenticated other_account peer host
                         absent addressed statement secret local limited)) {
            my ($room,$ai,$rt)=$open->();
            my $dir=File::Basename::dirname($room->{config_file});
            $turn->($room,'Reader','Je ne sais pas');
            $social->($ai,4,'Quel détail te gêne ?');
            ok($turn->($room,'Reader',$answer),'second slot permits a free-form reply');
            is_deeply([map {$_->{content}} @{$ai->{calls}[8]{request}{messages}}],
                ['Je ne sais pas','Quel détail te gêne ?',$answer],'older exchange excluded') if $mode eq 'reply';
            my $question=$mode eq 'statement'?'On creuse.':'On creuse ?';
            $ai->{calls}[8]{done}->({ok=>1,answer=>encode_json({decision=>'REACT',reaction=>$question})});
            is($sent[-1][1],$question,'second response delivered');
            my %lines=(react=>'Je veux bien que tu développes',addressed=>'Parle-moi de Bob',
                secret=>'Mon mot de passe',local=>'Quel est mon nick ?',ignore=>'Parle-moi plutôt des délais');
            my $line=$lines{$mode}//'Et pourquoi ?';
            local $account->{registered}=$mode eq 'other_account'?'Other':'Teuk';
            $room->{nicks}{'#test'}=['Bob'] if $mode eq 'absent';
            local $account->{authenticated}=$mode eq 'unauthenticated'?0:1;
            my $initial_time=$now;
            $now+=61 if $mode eq 'timeout';
            $now+=60 if $mode eq 'react';
            # Use the normal rate limiter even when invited to answer.
            push @{$rt->{rate}{'#test'}},$now if $mode eq 'limited';
            my $ok=$turn->($room,$mode eq 'peer'?'Bob':'Reader',$line,
                $mode eq 'host'?'changed.example.org':undef);
            if ($mode eq 'unauthenticated' || $mode eq 'other_account') {
                like($rt->{lastma}[0],qr/UTC #TEST \| gate \| web=no \| followup_pilot\z/,
                    'pilot refusal has no identity or classification');
                unlike(join(' ',@{$room->{logger}{lines}}),qr/followup_pilot/,'pilot status stays out of logs');
            }
            if ($mode eq 'reply' || $mode eq 'react' || $mode eq 'ignore' || $mode eq 'interrupted') {
                ok($ok,"$mode enters final classification");
                is(scalar @{$ai->{calls}},10,'only classify before deciding to reply');
                my $call=$ai->{calls}[9];
                is_deeply([map {$_->{content}} @{$call->{request}{messages}}],
                    [$answer,$question,$line],'only the latest pair and current answer');
                like($call->{request}{system},qr/directly answers your preceding question/,'require a clear connection');
                Mediabot::AI::MetaRuntime::take_followup($room,'Bob','#test') if $mode eq 'interrupted';
                my $action=$mode eq 'reply'?'REPLY':$mode eq 'ignore'?'IGNORE':'REACT';
                $call->{done}->({ok=>1,answer=>encode_json({decision=>$action,reaction=>'Un exemple ?'})});
                $social->($ai,10,'Un autre exemple ?') if $mode eq 'reply';
                my $count=$mode eq 'react'||$mode eq 'reply'?4:3;
                is(scalar @sent,$count,"$mode delivery");
                is(scalar @{history($dir)},$count,'only delivered turns enter history');
                $now+=1;
                ok(!$turn->($room,'Reader','Et ensuite ?'),'no fourth opportunity for an untagged question');
            } else {
                is(scalar @{$ai->{calls}},9,"$mode sends nothing to providers");
                is(scalar @sent,3,"$mode does not send local answers either");
            }
            $now=$initial_time;
            ok(!$rt->channel_inflight('#test'),'no pending work');
        }
        {
            my ($room,$ai)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            ask($room,'Reader','#test','Sacré farceur');
            $social->($ai,0,'Le farceur ici, ce serait moi !');
            ok($turn->($room,'Reader','oui'),'brief acknowledgement handled silently');
            is(scalar @sent,1,'no response to acknowledgement');
            is(scalar @{$ai->{calls}},4,'no acknowledgement request');
            ok($turn->($room,'Reader','C’est toi le farceur'),'second line reaches classifier');
            my $call=$ai->{calls}[4];
            is_deeply([map {$_->{content}} @{$call->{request}{messages}}],
                ['Sacré farceur','Le farceur ici, ce serait moi !','C’est toi le farceur'],
                'original exchange retained without the intervening text');
            like($call->{request}{system},qr/briefly acknowledged/,'classifier receives the acknowledgement flag');
            $call->{done}->({ok=>1,answer=>encode_json({decision=>'REACT',reaction=>'Mon alibi vient de se connecter.'})});
            is(scalar @sent,2,'one comeback');
            ok($turn->($room,'Reader','Et pourquoi ?'),'second follow-up slot remains available');
        }
        is((Mediabot::AI::MetaChat::_turn_result('{"decision":"MUSIC"}',0,0,0))[0],
            'FAILED','music decision unavailable without a prior recommendation');
        for my $mode (qw(rock pop language same other translate ignore expired logout peer guest_edit)) {
            my ($room,$ai,$rt)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            my @lookups;
            no warnings 'redefine';
            local *Mediabot::AI::MetaRuntime::_youtube_link=sub {push @lookups,$_[2];1};
            ask($room,'Reader','#test','Je voudrais découvrir un artiste');
            $social->($ai,0,'Essaie Orage bleu de Studio !',undef,{artist=>'Studio',track=>'Orage bleu'});
            is(scalar @lookups,1,'first track delivered');
            my $line=$mode =~ /^(language|translate|guest_edit)$/?'en français':$mode eq 'same'?'du même artiste'
                :$mode eq 'other'?'autre chose':$mode eq 'pop'?'pop':'rock';
            local $account->{authenticated}=$mode ne 'logout' && $mode ne 'guest_edit';
            $now+=$mode eq 'expired'?61:5;
            $turn->($room,$mode eq 'peer'?'Bob':'Reader',$line);
            if ($mode eq 'guest_edit') {
                is(scalar @{$ai->{calls}},7,'ordinary guest edit bypasses music classifier');
                $social->($ai,4,'Une traduction.');
                is(scalar @lookups,1,'ordinary edit performs no lookup');
                next;
            }
            if ($mode =~ /^(expired|logout|peer)$/) {
                is(scalar @{$ai->{calls}},4,"$mode blocks music probe");
                next;
            }
            is(scalar @{$ai->{calls}},5,"$mode classified once");
            my $call=$ai->{calls}[4] or next;
            like($call->{request}{system},qr/MUSIC/,'classifier distinguishes preferences');
            my $decision=$mode eq 'translate'?'REPLY':$mode eq 'ignore'?'IGNORE':'MUSIC';
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$decision})});
            if ($mode eq 'ignore') {
                is(scalar @sent,1,'ignore leaves no extra message');
            } elsif ($mode eq 'translate') {
                $social->($ai,5,'Une traduction.');
                unlike($ai->{calls}[8]{request}{system},qr/CHAT INTENT/,'preserve editing route');
            } else {
                is(scalar @{$ai->{calls}},8,'one ensemble for a music preference');
                next unless @{$ai->{calls}}==8;
                like($ai->{calls}[5]{request}{messages}[-2]{content},qr/Orage bleu/,'previous track in context');
                $social->($ai,5,'Essaie Nuit claire de Studio !',undef,{artist=>'Studio',track=>'Nuit claire'});
                like($ai->{calls}[8]{request}{system},qr/Keep compatible preferences/,'retain compatible preferences');
                is_deeply($lookups[1],{artist=>'Studio',track=>'Nuit claire'},'new track sent to existing YouTube path');
            }
            is(scalar @lookups,$mode =~ /^(translate|ignore)$/?1:2,'only recommendations use YouTube');
            ok(!$rt->channel_inflight('#test'),'channel released');
        }
        for my $mode (qw(oui ok yes non merci ignore react changed peer logout expired ordinary statement)) {
            my ($room,$ai,$rt)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            ask($room,'Reader','#test','Je voudrais découvrir un artiste');
            my $reply=$mode eq 'statement'?'Je réfléchis.':'Tu veux une suggestion ?';
            $social->($ai,0,$reply,$mode eq 'ordinary'?'other':'offer');
            $now+=$mode eq 'expired'?61:5;
            local $account->{authenticated}=$mode ne 'logout';
            my $line=$mode =~ /^(ok|yes|non|merci)$/?$mode:'oui';
            $turn->($room,$mode eq 'peer'?'Bob':'Reader',$line);
            if ($mode =~ /^(non|merci|peer|logout|expired|ordinary|statement)$/) {
                is(scalar @{$ai->{calls}},4,"$mode does not trigger classification");
                is(scalar @sent,1,'no extra reply');
                next;
            }
            is(scalar @{$ai->{calls}},5,"$mode classified once");
            my $call=$ai->{calls}[4] or next;
            like($call->{request}{system},qr/accepts a concrete offer/,'classify acceptance in context');
            is_deeply([map {$_->{content}} @{$call->{request}{messages}}[-2,-1]],[$reply,$line],
                'actual offer and assent supplied');
            $room->{wit_runtime_state}{generation}++ if $mode eq 'changed';
            my $action=$mode eq 'ignore'?'IGNORE':$mode eq 'react'?'REACT':'REPLY';
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$action,reaction=>'Generic reply'})});
            if ($mode =~ /^(ignore|react|changed)$/) {
                is(scalar @{$ai->{calls}},5,"$mode stops before generation");
                is(scalar @sent,1,'no generic reaction');
            } else {
                like($ai->{calls}[5]{request}{system},qr/Fulfill it directly/,'contributor fulfills accepted offer');
                $social->($ai,5,'Essaie ce morceau.');
                like($ai->{calls}[8]{request}{system},qr/Fulfill it directly/,'writer fulfills accepted offer');
                is(scalar @sent,2,'one answer to acceptance');
            }
            ok(!$rt->channel_inflight('#test'),'channel released');
        }
        for my $mode (qw(first second zero ignore outside multi expired logout peer ordinary statement incidental single)) {
            my ($room,$ai,$rt)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            ask($room,'Reader','#test','Je voudrais un résumé');
            my $reply=$mode eq 'statement'?'1) texte 2) PDF.'
                :$mode eq 'incidental'?'Tu veux 1 ou 2 pages ?'
                :$mode eq 'single'?'Version 12) texte ou 2) PDF ?'
                :$mode eq 'zero'?'0. texte ou 1. PDF ?':'Tu préfères 1) texte ou 2) PDF ?';
            $social->($ai,0,$reply,$mode eq 'ordinary'?'other':'choice');
            $now+=$mode eq 'expired'?61:5;
            local $account->{authenticated}=$mode ne 'logout';
            my $line=$mode eq 'outside'?'3':$mode eq 'multi'?'12':$mode eq 'first'?'1':$mode eq 'zero'?'0':'2';
            my $handled=$turn->($room,$mode eq 'peer'?'Bob':'Reader',$line);
            unless ($mode =~ /^(first|second|zero|ignore)$/) {
                ok(!$handled && @{$ai->{calls}}==4,"$mode does not send digits to a provider");
                next;
            }
            ok($handled && @{$ai->{calls}}==5,"$mode selection classified once");
            my $call=$ai->{calls}[4] or next;
            is_deeply([map {$_->{content}} @{$call->{request}{messages}}[-2,-1]],[$reply,$line],
                'classify the literal selection against the delivered options');
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$mode eq 'ignore'?'IGNORE':'REPLY'})});
            if ($mode eq 'ignore') {
                ok(@sent==1 && @{$ai->{calls}}==5,'ignored digit stays silent');
            } else {
                $social->($ai,5,'Je retiens ce format.');
                is(scalar @sent,2,'one reply to a numbered selection');
            }
            ok(!$rt->channel_inflight('#test'),'selection releases channel');
        }
        for my $mode (qw(rock jazz pop rap format ignore expired logout peer nick ordinary malformed statement)) {
            my ($room,$ai,$rt)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            ask($room,'Reader','#test',$mode eq 'format'?'Je voudrais un résumé':'Je cherche une idée pour écouter de la musique');
            my $reply=$mode eq 'statement'?'Je réfléchis.':$mode eq 'format'?'Quel format préfères-tu ?':'Tu préfères quel style ?';
            my $signal=$mode eq 'ordinary'?undef:$mode eq 'malformed'?['choice']:'choice';
            $social->($ai,0,$reply,$signal);
            $now+=$mode eq 'expired'?61:5;
            local $account->{authenticated}=$mode ne 'logout';
            my $line=$mode eq 'nick'?'Bob':$mode eq 'format'?'PDF':$mode =~ /^(rock|jazz|pop|rap)$/?$mode:'jazz';
            my $handled=$turn->($room,$mode eq 'peer'?'Bob':'Reader',$line);
            if ($mode =~ /^(expired|logout|peer|nick)$/) {
                ok(!$handled,"$mode blocks even a requested choice");
                is(scalar @{$ai->{calls}},4,'nothing sent outside eligibility');
                next;
            }
            ok($handled,"$mode handled");
            if ($mode =~ /^(ordinary|malformed|statement)$/) {
                is(scalar @{$ai->{calls}},4,'only a tagged question may bypass fragment holding');
                is($timers[-1][0],55,'unchanged fragment deadline');
                next;
            }
            is(scalar @{$ai->{calls}},5,"$mode goes to the existing semantic gate");
            my $call=$ai->{calls}[4] or next;
            is($call->{request}{purpose},'meta_turn','classify before responding');
            is_deeply([map {$_->{content}} @{$call->{request}{messages}}[-2,-1]],[$reply,$line],
                'only the actual question and short selection at the end of the context');
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$mode eq 'ignore'?'IGNORE':'REPLY'})});
            if ($mode eq 'ignore') {
                is(scalar @{$ai->{calls}},5,'ignore stops without generation');
                is(scalar @sent,1,'no response to an unrelated choice');
            } else {
                $social->($ai,5,$mode eq 'format'?'Je retiens ce format.':'Je te propose un morceau.');
                is(scalar @sent,2,'one answer to a short selection');
            }
            ok(!$rt->channel_inflight('#test'),'channel released');
        }
        is(Mediabot::AI::MetaChat::direct_chat_text("Je t'écoute... Je t’écoute ! Quel projet ?"),
            'Quel projet ?','strip consecutive listening preambles');
        is(Mediabot::AI::MetaChat::direct_chat_text('Je t’écoute jouer du piano.'),
            'Je t’écoute jouer du piano.','keep meaningful uses of the verb');
        {
            my ($room,$ai)=fixture();
            ask($room,'Reader','#test','Mon projet prend du retard');
            $social->($ai,0,"Je t'écoute...",undef,undef,"Je t'ecoute.");
            ok(@sent==1 && length($sent[0][1]) && $sent[0][1] !~ /[eé]coute/i,
                'all-stock drafts cannot publish a listening invitation');
        }
        for my $reaction ('Je suis prêt à aider si tu as une question ou un sujet en tête.',
                'Comment puis-je t’aider ?', 'Salut ! Quel est le problème ? 🙂', 'Je t’écoute, Christophe.') {
            my ($room,$ai)=$open->();
            $turn->($room,'Reader','Au début je devais afficher le titre en cours sur la radio');
            $ai->{calls}[4]{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({
                decision=>'REACT',reaction=>$reaction})});
            is_deeply([scalar @sent,scalar @{$ai->{calls}}],[1,8],
                'one ensemble and no empty, stock or repeated reaction');
            next unless $ai->{calls}[5];
            my $reply='Comment récupérais-tu le titre ?';
            $social->($ai,5,$reply);
            is_deeply([scalar @sent,$sent[-1][1],scalar @queries],[2,$reply,0],
                'one contextual reply without search');
        }
        for my $repeat (0,1) {
            my ($room,$ai)=$open->();
            my $reply=$repeat?'Salut ! Quel est le problème ? 🙂':'Tu affichais le titre en temps réel ?';
            $turn->($room,'Reader',$repeat?'Tu peux le redire mot pour mot ?':'Au début je lisais le flux de la radio');
            my $call=$ai->{calls}[4];
            $call->{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({decision=>'REACT',reaction=>$reply})});
            is_deeply([scalar @sent,$sent[-1][1],scalar @{$ai->{calls}}],[2,$reply,5],
                'useful reactions and requested repeats bypass the writer');
        }
        for my $mode (qw(bare help repeat useful name)) {
            my ($room,$ai)=fixture();
            my $prompt=$mode eq 'repeat'?'Répète mot pour mot ma phrase':'Mon projet prend du retard';
            my $specific='Quelle partie du projet prend le plus de temps ?';
            my $reply=$mode eq 'help'?'Merci, Reader ! Je suis prêt à aider si tu as une question ou un sujet en tête.'
                :$mode eq 'name'?'Je t’écoute, Christophe.'
                :$mode eq 'useful'?'Je t’écoute. Quel délai as-tu annoncé ?':'Je t’écoute....';
            ask($room,'Reader','#test',$prompt);
            $social->($ai,0,$reply,undef,undef,$specific);
            is($sent[-1][1],$mode eq 'repeat'?$reply:$mode eq 'useful'?'Quel délai as-tu annoncé ?':$specific,"$mode selects a relevant answer");
            is(scalar @{$ai->{calls}},4,'draft selection costs no additional requests');
        }
        for my $mode (qw(short custom all_stock ignore)) {
            my ($room,$ai,$rt)=$open->();
            $turn->($room,'Reader','Je voudrais te parler');
            my $first=$mode eq 'custom'?'Prends ton temps.':'Je t’écoute.... Quel point veux-tu aborder ?';
            $ai->{calls}[4]{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({decision=>'LISTEN',reaction=>$first})});
            is($sent[-1][1],$mode eq 'custom'?$first:'Quel point veux-tu aborder ?','send only the useful part');
            is(scalar @{$ai->{calls}},5,'no ensemble for the first invitation');
            $turn->($room,'Reader','Mon projet prend du retard');
            $ai->{calls}[5]{done}->({ok=>1,answer=>encode_json({decision=>$mode eq 'ignore'?'IGNORE':'LISTEN'})});
            if ($mode eq 'ignore') {
                ok(@sent==2 && @{$ai->{calls}}==6,'IGNORE stays silent');
                next;
            }
            is(scalar @{$ai->{calls}},9,'repeated invitation goes to the contributors');
            next unless $ai->{calls}[8];
            my $specific='Quelle partie du projet prend le plus de temps ?';
            for my $index (6..8) {
                my $web=$index!=8;
                $ai->{calls}[$index]{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({
                    answer=>$web?'Unrelated draft':$mode eq 'all_stock'?'Je suis là, je t’écoute.':$specific,
                    needs_web=>$web?1:0,task_type=>$web?'factual':'conversation',
                    external_fact=>$web?'public date':'',query=>$web?'public date':''})});
            }
            is_deeply(\@queries,[],'no web search even with two factual votes');
            my $writer=$ai->{calls}[9] or next;
            unlike($writer->{request}{system},qr/Unrelated draft/,'exclude unverified suggestions');
            like($writer->{request}{system},qr/already invited/,'writer handles the actual follow-up');
            $writer->{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({answer=>"Je t'écoute...",source_ids=>[]})});
            is(scalar @sent,3,'one response to the new detail');
            if ($mode eq 'all_stock') {
                unlike($sent[-1][1],qr/écoute|Unrelated/,'no repeated invitation or research draft');
            } else {
                is($sent[-1][1],$specific,'use the concrete conversational draft');
            }
            ok(!$rt->channel_inflight('#test'),'release after the answer');
        }
        for my $prefix ('si','bon','mais') {
            my ($room,$ai)=fixture();
            $room->{irc}=bless({up=>1},'MB1797Transport');
            $room->{nicks}{'#test'}=['Reader','Bob'];
            ask($room,'Reader','#test','tu ne fatigues');
            like($ai->{calls}[0]{request}{system},qr/Preserve genuine negation/,'drafts check ambiguous polarity');
            $social->($ai,0,'Tu veux dire que je te fatigue ?');
            like($ai->{calls}[3]{request}{system},qr/typo could reverse the sentiment/,'synthesis checks polarity too');
            $now+=10;
            ok($turn->($room,'Reader',$prefix),'hold first fragment');
            is(scalar @{$ai->{calls}},4,'no inference for a fragment');
            is(scalar @sent,1,'no reply to fragment');
            is($timers[-1][0],50,'original deadline retained');
            my $line='je voudrais te parler un instant';
            ok($turn->($room,'Reader',$line),'following line admitted');
            my $call=$ai->{calls}[4];
            is($call->{request}{messages}[-1]{content},"$prefix $line",'one complete thought');
            like($call->{request}{system},qr/LISTEN/,'semantic listening decision available');
            $call->{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({
                decision=>$prefix eq 'bon'?'REACT':'LISTEN',
                ($prefix eq 'si'?():(reaction=>'Je t’écoute....'))})});
            is(scalar @sent,1,'no preliminary invitation');
            $social->($ai,5,'Je t’écoute. Qu’est-ce qui se passe ?');
            is($sent[-1][1],'Qu’est-ce qui se passe ?','answer directly on the first turn');
            is(scalar @{$ai->{calls}},9,'one decision and one ensemble');
            is_deeply(\@queries,[],'no external lookup');
            $timers[-1][1]->();
            ok($turn->($room,'Reader','Et pourquoi ?'),'old timer cannot close the next window');
        }
        {
            my ($room,$ai)=$start->();
            $turn->($room,'Reader','Je cherche une oreille attentive');
            $ai->{calls}[4]{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({
                decision=>'LISTEN',reaction=>'Prends ton temps, je suis tout ouïe.'})});
            like($sent[-1][1],qr/Prends ton temps, je suis tout ouïe/,'preserve the chosen invitation');
        }
        for my $case (qw(expired peer logout sensitive nick)) {
            my ($room,$ai)=$start->();
            $turn->($room,'Reader','bon');
            $now+=61 if $case eq 'expired';
            local $account->{authenticated}=$case ne 'logout';
            my $line=$case eq 'sensitive'?'mon mot de passe est perdu':$case eq 'nick'?'je parle à Bob':'il faut discuter';
            ok(!$turn->($room,$case eq 'peer'?'Bob':'Reader',$line),"split turn blocked after $case");
            is(scalar @{$ai->{calls}},4,'no payload sent');
        }
        {
            my ($room,$ai)=$start->();
            $turn->($room,'Reader','mot');
            ok(!$turn->($room,'Reader','de passe confidentiel'),'recheck sensitive data across the join');
            is(scalar @{$ai->{calls}},4,'no split secret sent');
        }
        for my $line ('Bonjour','non','oui ?','oui Bob') {
            my ($room,$ai)=$start->();
            ok(!$turn->($room,'Reader',$line),'greeting, refusal, question or peer stays outside split turns');
            ok(!$turn->($room,'Reader','Et pourquoi ?'),'original window consumed');
            is(scalar @{$ai->{calls}},4,'no split-turn request');
        }
        for my $case (qw(timeout peer repeated host logout nick policy)) {
            my ($room,$ai)=$start->();
            $now+=55;
            ok($turn->($room,'Reader','ok'),'no ambient response to an acknowledgement');
            $now+=6 if $case eq 'timeout';
            $turn->($room,'Reader','oui') if $case eq 'repeated';
            $turn->($room,'Bob','oui') if $case eq 'peer';
            local $account->{authenticated}=$case ne 'logout';
            Mediabot::AI::MetaActivation::note_policy_change($room,'#test') if $case eq 'policy';
            ok(!$turn->($room,'Reader',$case eq 'nick'?'Je parle avec Bob':'Et pourquoi ?',
                $case eq 'host'?'changed.example.org':undef),"$case closes split turn");
            is(scalar @{$ai->{calls}},4,'no provider work after interruption');
        }
        for my $case (qw(logout other peer host expired roster nick url sensitive)) {
            my ($room,$ai)=$open->();
            local $account->{authenticated}=$case ne 'logout';
            local $account->{registered}=$case eq 'other'?'Else':'Teuk';
            $now+=61 if $case eq 'expired';
            $room->{nicks}={} if $case eq 'roster';
            my %line=(nick=>'Je regarde avec Bob',url=>'Voir https://example.org',sensitive=>'Mon mot de passe est perdu');
            ok(!$turn->($room,$case eq 'peer'?'Bob':'Reader',$line{$case}//$answer,
                $case eq 'host'?'changed.example.org':undef),"blocked $case");
            is(scalar @{$ai->{calls}},4,'no classification');
        }
        my $decide=sub {
            my ($ai,$index,$action)=@_;
            my $call=$ai->{calls}[$index];
            is($call->{request}{purpose},'meta_turn','one turn decision');
            $call->{done}->({ok=>1,answer=>encode_json({decision=>$action})});
        };
        {
            my ($room,$ai)=$start->();
            ok($turn->($room,'Reader','Pourquoi cette remarque ?'),'follow-up after a statement');
            $decide->($ai,4,'EXPLAIN');
            like($ai->{calls}[5]{request}{messages}[-2]{content},qr/A translation/,'explain the delivered remark');
            like($ai->{calls}[5]{request}{system},qr/Explain your preceding remark/,'contributors get explanation context');
            drafts($ai,5,1);
            like($ai->{calls}[8]{request}{system},qr/Explain your preceding remark/,'synthesis acknowledges a possible mismatch');
            final($ai,8,'Je me suis égaré.');
            is(scalar @sent,2,'one answer to the speaker');
            is_deeply(\@queries,[],'no search to explain our own wording');
        }
        {
            my ($room,$ai)=$start->();
            ask($room,'Reader','#test','Parlons du jardin.');
            $decide->($ai,4,'NEW');
            $social->($ai,5,'Les rosiers sont en fleurs.');
            ok($turn->($room,'Reader','Et pourquoi ?'),'first continuation after topic switch');
            my $first=$ai->{calls}[9]{request}{messages};
            is(scalar @$first,3,'only new topic and current question');
            unlike(join(' ',map {$_->{content}} @$first),qr/A translation/,'discarded subject stays out');
            $social->($ai,9,'Le printemps est doux.');
            ok($turn->($room,'Reader','Plus court stp'),'second continuation after topic switch');
            my $second=$ai->{calls}[13]{request}{messages};
            is(scalar @$second,5,'both in-topic pairs retained');
            like($second->[0]{content},qr/jardin/,'new topic remains the anchor');
        }
        {
            my $dir=tempdir(CLEANUP=>1);
            my $memory=Mediabot::AI::MetaMemory->new(path=>"$dir/rooms.json");
            my $url='https://www.example.org/previous';
            my $begin=sub {$memory->begin_turn('#test','reader!u@host',$_[0],100,'Reader',$_[1],$_[2])};
            $memory->commit_turn($begin->('Ancien sujet'),'Première réponse',[$url],'research');
            $memory->commit_turn($begin->('Bonjour'),'Salut !',[],'chat');
            my $limited=$begin->('Tes sources ?',1,1);
            is_deeply($limited->{source_urls},[],'topic switch also bounds source recall');
            my $full=$begin->('Tes sources ?',1);
            is_deeply($full->{source_urls},[$url],'unrestricted recall still sees stored references');
            is(scalar @{$full->{messages}},5,'limiting a view preserves the stored turns');
        }
        for my $mode (qw(LAST REPLY NEW EXPLAIN HISTORY expired)) {
            my ($room,$ai)=$start->();
            ask($room,'Reader','#test','Parlons de la chanson Orage bleu.');
            $decide->($ai,4,'NEW');
            $social->($ai,5,'C’est un duo.');
            $now+=200 if $mode eq 'expired';
            ask($room,'Reader','#test','Qui le chante ?');
            $decide->($ai,9,'LAST');
            $social->($ai,10,'Un pianiste.');
            $now+=101 if $mode eq 'expired';
            my $line=$mode eq 'NEW'?'Passons aux jardins.':'Et sa partenaire dans ce duo ?';
            if ($mode eq 'REPLY') {ok($turn->($room,'Reader',$line),'implicit second continuation')}
            else {ask($room,'Reader','#test',$line)}
            my $classifier=$ai->{calls}[14]{request};
            is_deeply([map {$_->{content}} @{$classifier->{messages}}],
                ['Qui le chante ?','Un pianiste.',$line],'classifier keeps one anonymous exchange');
            $decide->($ai,14,$mode eq 'expired'?'LAST':$mode);
            my $view=$ai->{calls}[15]{request}{messages};
            my $size=$mode eq 'NEW'?1:$mode eq 'HISTORY'?7:$mode eq 'expired'||$mode eq 'EXPLAIN'?3:5;
            is(scalar @$view,$size,"$mode scope");
            like($view->[0]{content},qr/Orage bleu/,'work retained across pronouns') if $size==5;
            unlike(join(' ',map {$_->{content}} @$view),qr/A translation/,'previous topic excluded')
                unless $mode eq 'HISTORY';
            $social->($ai,15,'On peut approfondir.');
            is_deeply($ai->{calls}[18]{request}{messages},$view,'same scope for synthesis');
            if ($mode eq 'LAST' || $mode eq 'NEW') {
                $now+=61;
                ask($room,'Reader','#test','Et après ?');
                $decide->($ai,19,'LAST');
                my $next=$ai->{calls}[20]{request}{messages};
                is(scalar @$next,$mode eq 'LAST'?7:3,'advance only the selected topic');
                if ($mode eq 'LAST') {
                    $social->($ai,20,'On continue.');
                    ask($room,'Reader','#test','Dans quel ordre ?');
                    $decide->($ai,24,'LAST');
                    is(scalar @{$ai->{calls}[25]{request}{messages}},7,'at most three preceding pairs');
                } else {
                    unlike(join(' ',map {$_->{content}} @$next),qr/Orage bleu|pianiste/,'no revival after NEW');
                }
            }
        }
        for my $mode (qw(same peer disputed replaced expired forgotten)) {
            my $dir=tempdir(CLEANUP=>1);
            my $path="$dir/state.json";
            my $time=$now;
            my $make=sub {Mediabot::AI::MetaMemory->new(path=>$path,clock=>sub {$time})};
            my $memory=$make->();
            my $begin=sub {$_[0]->begin_turn('#test',$_[1],$_[2],100,'Reader',0,$_[3])};
            my $first=$begin->($memory,$mode eq 'peer'?'peer':'reader','Old reference');
            $memory->commit_turn($first,'Old answer',[],'chat');
            $time+=240 if $mode eq 'expired';
            my $second=$begin->($memory,'reader',$mode eq 'disputed'?'Tu te trompes':'More detail');
            $second->{context_pairs}=2;
            $memory->commit_turn($second,'New answer',[],'chat');
            if ($mode eq 'replaced') {
                my $other=$make->();
                $other->commit_turn($begin->($other,'reader','Another subject'),'Updated',[],'chat');
            }
            $memory->forget_actor('#test','reader') if $mode eq 'forgotten';
            $time+=61 if $mode eq 'expired';
            my $next=$begin->($memory,'reader','Continue',3);
            is(scalar @{$next->{messages}},$mode eq 'same'?5:$mode eq 'forgotten'?1:3,
                "$mode limits automatic context");
            unlike(encode_json($memory->{topics}),qr/Old reference|New answer/,'topic cache contains no dialogue');
            ok(!exists(history($dir)->[-1]{topic_pairs}),'no topic marker stored in history') unless $mode eq 'forgotten';
        }
        for my $mode (qw(supported insufficient native_empty disabled no_query unsafe_query feedback unclear personal expired peer)) {
            my ($room,$ai,$rt)=$start->();
            my $question=$mode eq 'personal'?'Mon prénom est Camille':'Qui chante le duo Orage bleu ?';
            ask($room,'Reader','#test',$question);
            $decide->($ai,4,'NEW');
            $social->($ai,5,'Rejected answer');
            $now+=301 if $mode eq 'expired';
            $room->{conf}{'meta_ai.WEB_MODE'}='off' if $mode eq 'disabled';
            $rt->{web_start}=sub {
                my ($query,$callback,$plan)=@_;
                push @queries,$query;
                is($plan->{alternate_query},$query,'no raw correction as fallback query');
                $callback->($mode eq 'native_empty'?{ok=>0}:{ok=>1,sources=>[{
                    id=>1,url=>'https://www.example.org/news',kind=>'page_excerpt',
                    text=>'The credits for Orage bleu list a different singer as the duet partner.'}]});
                return 1;
            };
            my $line=$mode eq 'feedback'?'Tu te trompes, on plaisantait':'Tu te trompes, c’est Léa.';
            ask($room,$mode eq 'peer'?'Bob':'Reader','#test',$line);
            my $request=$ai->{calls}[9]{request};
            if ($mode eq 'peer' || $mode eq 'expired') {
                is(scalar @{$request->{messages}},1,"$mode never borrows a question");
                unlike($request->{system},qr/VERIFY/,'no special decision outside recent dispute');
                next;
            }
            is(scalar @{$request->{messages}},3,'one disputed pair plus correction');
            is($request->{messages}[0]{content},$question,'retain the original question');
            unlike(encode_json($request->{messages}),qr/Rejected answer|A translation/,'withhold answer and older topic');
            like($request->{system},qr/VERIFY/,'classify public factual disputes');
            $decide->($ai,9,$mode eq 'feedback'?'FEEDBACK':$mode eq 'unclear'?'UNCLEAR':'VERIFY');
            if ($mode eq 'unclear') {
                is(scalar @queries,0,'ambiguity stays local');
                is(scalar @sent,3,'ask for clarification');
                next;
            }
            my $query='Orage bleu duo interprètes';
            for my $i (10..12) {
                my $draft=$ai->{calls}[$i];
                last unless $draft;
                like($draft->{request}{messages}[0]{content},qr/\Q$question\E/,'writer sees original question');
                unlike(encode_json($draft->{request}{messages}),qr/Rejected answer/,'no disputed answer');
                $draft->{done}->({ok=>1,answer=>JSON::PP->new->ascii->encode({
                    answer=>'Tu as raison !',task_type=>'factual',needs_web=>1,
                    external_fact=>'duet credits',query=>$mode eq 'no_query'?'':$mode eq 'unsafe_query'?'avec Bob':$query})});
            }
            if ($mode eq 'feedback') {
                is(scalar @queries,0,'social feedback stays off search despite votes');
                final($ai,13,'Je reprends la blague.');
                next;
            }
            if ($mode eq 'disabled' || $mode eq 'no_query' || $mode eq 'unsafe_query' || $mode eq 'personal') {
                is(scalar @queries,0,"$mode avoids unsafe search");
            } else {
                is_deeply(\@queries,[$query],'search a resolved public subject');
                if ($mode eq 'supported') {
                    final($ai,13,'Le crédit indique une autre artiste.',[1]);
                    while (my $timer=shift @timers) {$timer->[1]->()}
                    like($sent[-1][1],qr/example\.org/,'supported correction carries a source');
                    next;
                }
                my $result=$mode eq 'native_empty'?{ok=>1,answer=>'Tu as raison !',sources=>[]}:
                    {ok=>1,answer=>encode_json({basis=>'insufficient',answer=>'Tu as raison !',source_ids=>[],support=>[]})};
                $ai->{calls}[13]{done}->($result);
                is(scalar @{$ai->{calls}},14,'no ungrounded recovery');
            }
            is(scalar @sent,3,"$mode produces one reply");
            like($sent[-1][1],qr/source/,'ask for evidence instead of endorsing a claim');
            ok(!$rt->channel_inflight('#test'),'channel released');
        }
        for my $selection (qw(LAST HISTORY)) {
            my ($room,$ai)=$start->();
            ask($room,'Reader','#test','Parlons du jardin.');
            $decide->($ai,4,'NEW');
            $social->($ai,5,'Les rosiers sont en fleurs.');
            ask($room,'Reader','#test','Et les lilas ?');
            $decide->($ai,9,$selection);
            $social->($ai,10,'Ils fleurissent aussi.');
            ok($turn->($room,'Reader','Et ensuite ?'),"continuation after $selection");
            my $view=$ai->{calls}[14]{request}{messages};
            is(scalar @$view,$selection eq 'LAST'?5:7,"$selection scope retained");
            like($view->[-4]{content},qr/rosiers/,'selected pair stays available');
        }
        for my $mode (qw(NEW LAST HISTORY IGNORE)) {
            my ($room,$ai)=$start->();
            ask($room,'Reader','#test','Tu commences à me fatiguer');
            $decide->($ai,4,$mode);
            my $request=$ai->{calls}[5]{request};
            my $keep=$mode eq 'LAST' || $mode eq 'HISTORY';
            is(scalar @{$request->{messages}},$keep?3:1,'only selected context reaches drafts');
            unless ($keep) {
                unlike(join(' ',map {$_->{content}} @{$request->{messages}}),qr/A translation/,'old topic dropped even on invalid direct decision');
            }
            $social->($ai,5,'Je vais faire attention.');
            is(scalar @sent,2,'an explicit address always gets a turn');
        }
        {
            my ($room,$ai)=$start->();
            ok(!$turn->($room,'Reader','Je parlais avec Bob'),'do not intercept human conversation');
            ask($room,'Reader','#test','Je saluais Bob');
            $decide->($ai,4,'REPORT');
            is(scalar @{$ai->{calls}},5,'reported greeting needs no ensemble');
            is(scalar @sent,2,'acknowledge the speaker');
            unlike($sent[-1][1],qr/Bob|\?/,'no greeting or follow-up aimed at the other participant');
            ask($room,'Reader','#test','Dis bonjour à Bob');
            $decide->($ai,5,'NEW');
            like($ai->{calls}[6]{request}{messages}[-1]{content},qr/Dis bonjour à Bob/,'explicit greeting still possible');
        }
        {
            my ($room,$ai)=$start->();
            ok($turn->($room,'Reader',$answer),'admit possible continuation after statement');
            $decide->($ai,4,'IGNORE');
            is(scalar @sent,1,'unrelated statement stays silent');
        }
    }
    for my $timing (qw(before after)) {
        my ($room,$ai,$rt)=$open->();
        ok($turn->($room,'Reader','Je voudrais bien le savoir'),'answer to the bot');
        $social->($ai,4,'On peut regarder ensemble.') if $timing eq 'after';
        ok($turn->($room,'Reader','Dis m’en plus'),"elaboration $timing delivery");
        ok($rt->channel_inflight('#test'),'reply still reserved');
        my $offset=$timing eq 'before'?4:8;
        is(scalar @{$ai->{calls}},$offset+3,'no duplicate drafts');
        $social->($ai,$offset,'Voici une piste.');
        is(scalar @sent,$offset/4+1,'exactly one delivery per request');
        is(scalar @queries,0,'social follow-up stays off the web');
    }
    for my $line ('Tu sais pourquoi ?', 'Aucune idée', 'Je ne sais pas', 'À toi de me le dire', 'Tu ne réponds pas') {
        my ($room,$ai)=$open->();
        ok($turn->($room,'Reader',$line),'answer to a delivered question accepted');
        like($ai->{calls}[4]{request}{messages}[-2]{content},qr/Quel est le problème/,'question in context');
    }
    for my $case (qw(peer host addressed unrelated)) {
        my ($room,$ai,$rt)=$open->();
        $turn->($room,'Reader','Tu sais pourquoi ?');
        $room->{nicks}{'#test'}=['Reader','Plus'] if $case eq 'addressed';
        ok(!$turn->($room,$case eq 'peer'?'Bob':'Reader',$case eq 'unrelated'?'bonne nuit':"Dis-m'en plus",
            $case eq 'host'?'changed.example.org':undef),'no resumption by unrelated text or speaker');
        ok(!$rt->channel_inflight('#test'),'pending reply cancelled');
        drafts($ai,4,0);
        is(scalar @sent,1,'late completion stays silent');
    }
    {
        my ($room,$ai)=$start->();
        ok(!$turn->($room,'Reader','Aucune idée'),'simple statement does not invite a response');
        for my $line ('Tu sais pourquoi ?', "Dis m'en plus", 'Je voudrais bien le savoir') {
            ok(!Mediabot::AI::MetaRuntime::standalone_request($line),'no unsolicited start');
            is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$line,recent_chat=>1,
                drafts=>[map {+{task_type=>'factual',needs_web=>1,external_fact=>'test'}} 1..3]),
                'chat','recent exchange beats spurious research votes');
        }
    }
    for my $case (qw(interruption refusal)) {
        my ($bot,$client,$runtime)=fixture();
        $bot->{irc}=bless({up=>1},'MB1797Transport');
        ask($bot,'Reader','#test','traduis ce titre en anglais');
        Mediabot::AI::MetaRuntime::take_followup($bot,'Bob','#test') if $case eq 'interruption';
        ok($runtime->channel_inflight('#test'),'explicit request stays active');
        $accepted=0 if $case eq 'refusal';
        drafts($client,0,0);
        final($client,3,'A translation');
        is(scalar @sent,$accepted,"explicit delivery after $case");
        ok(!$turn->($bot,'Reader',$question),"$case cannot open a new window");
    }
}
{
    package MB2177Account;
    sub nickname {$_[0]{registered}}
    sub is_authenticated {$_[0]{authenticated}}
    sub id {17}
}
{
    my $account=bless {registered=>'Teuk',authenticated=>1},'MB2177Account';
    no warnings 'once';
    local *MB818RuntimeBot::get_user_from_message=sub {return $account};
    my $fixture=sub {
        my ($bot,$client,$runtime,$dir)=fixture();
        $bot->{irc}=bless({up=>1},'MB1797Transport');
        return ($bot,$client,$runtime,$dir);
    };
    my $next=sub {
        my ($bot,$nick,$line)=@_;
        my $window=Mediabot::AI::MetaRuntime::take_followup($bot,$nick,'#test');
        return 0 unless $window;
        return Mediabot::AI::MetaRuntime::handle_followup($bot,$window,
            [$nick,'ident','public.example.org'],$nick,'#test',$line);
    };
    {
        my ($room,$ai,$rt)=$fixture->();
        $room->{nicks}{'#test'}=['Reader','[Guest]'];
        my $lookups=0;
        local *MB818RuntimeBot::get_user_from_message=sub {++$lookups;return $account};
        my $start=sub {Mediabot::AI::MetaRuntime::handle_unaddressed(
            $room,['Reader','ident','public.example.org'],'Reader','#test',$_[0])};
        for my $line ('Salut','Tu viens ce soir ?','Et pourquoi ?', 'Plus court stp',
                      'Explique-moi ça autrement','Explique-moi {guest}', 'Explique-moi https://example.org',
                      'Explique-moi ton mot de passe','!help','Tu peux m’expliquer le tri, Bob ?') {
            ok(!$start->($line),'ambient, directed or sensitive text ignored');
        }
        is($lookups,0,'no account lookup for unrelated lines or folded peer names');
        my $prompt='Tu peux m’expliquer le tri rapide ?';
        {
            local $account->{authenticated}=0;
            ok(!$start->($prompt),'logged out');
        }
        {
            local $account->{registered}='reader';
            ok(!$start->($prompt),'other registered account');
        }
        {
            local $room->{nicks}={};
            ok(!$start->($prompt),'missing roster');
        }
        {
            local *Mediabot::AI::MetaRuntime::channel_policy=sub {+{enabled=>0}};
            ok(!$start->($prompt),'disabled room');
        }
        is(scalar @{$ai->{calls}},0,'no provider work on rejection');
        ok($start->($prompt),'authenticated request without previous address');
        is(scalar @{$ai->{calls}},3,'one ensemble');
        like($ai->{calls}[0]{request}{messages}[-1]{content},qr/\Q$prompt\E\z/,'original wording');
        Mediabot::AI::MetaRuntime::take_followup($room,'[Guest]','#test');
        drafts($ai,0,0);
        is_deeply(\@sent,[],'intervening line cancels initial implicit reply');
        ok(!$rt->channel_inflight('#test'),'room released');
        ok($start->('Quel est mon nick ?'),'standalone local question');
        like($sent[-1][1],qr/Reader/,'current nick');
        ok($next->($room,'Reader','Et qui t’a codé ?'),'first continuation');
        ok($next->($room,'Reader','Et mon prénom ?'),'second continuation');
        ok(!$next->($room,'Reader','Et mon prénom ?'),'window closed');
        is(scalar @{$ai->{calls}},3,'local identity stays local');
    }
    for my $mode (qw(ok send_refused private)) {
        my ($room,$ai,$rt)=$fixture->();
        $accepted=0 if $mode eq 'send_refused';
        ask($room,'Reader','#test',$mode eq 'private'?'Quel est ton mot de passe ?':'Quel est mon nick ?');
        my $expected=$mode eq 'private'?'selected':"$mode | accepted=".scalar(@sent);
        $expected.=' | next=120s' if $mode eq 'ok';
        like($rt->{lastma}[0],qr/\| local \| web=no \| \Q$expected\E\z/,
            "$mode counts only public local replies");
        is(scalar @{$ai->{calls}},0,'no model request for local delivery');
    }
    my ($bot,$client,$runtime,$dir)=$fixture->();
    ok(ask($bot,'OtherNick','#test','Comment je m’appelle ?'),'recognized by account under another wire nick');
    like($sent[-1][1],qr/Christophe.*codé/,'credit tied to authenticated account');
    ok($next->($bot,'OtherNick','Et tu connais mon vrai prénom ?'),'personal follow-up without address');
    like($sent[-1][1],qr/Christophe/,'first name confirmed');
    isnt($sent[-1][1],$sent[0][1],'follow-up avoids repeating the previous answer');
    ok($next->($bot,'OtherNick','Et qui t’a codé ?'),'second author continuation');
    like($sent[-1][1],qr/toi.*Christophe/,'developer recognized');
    like($runtime->{lastma}[0],qr/next=limit\z/,'identity window closes at its own cap');
    ok(!$next->($bot,'OtherNick','Et mon prénom ?'),'same two-turn cap');
    is(scalar @{$client->{calls}},0,'no provider calls for identity');
    is_deeply(history($dir),[],'no shared memory for local identity');
    is_deeply(\@queries,[],'no public search for local identity');

    {
        my ($bot,$client)=$fixture->();
        ask($bot,'OtherNick','#test','traduis ce titre en anglais');
        drafts($client,0,0);
        final($client,3,'A translation');
        ok($next->($bot,'OtherNick','Et tu connais mon vrai prénom ?'),'normal conversation can switch to local identity');
        like($sent[-1][1],qr/Christophe/,'authenticated local answer after ordinary conversation');
        is(scalar @{$client->{calls}},4,'switching topics starts no provider request');
        ok(ask($bot,'OtherNick','#test','Tu sais FixtureBot qui t’a codé ?'),'inline address recognized');
        like($sent[-1][1],qr/toi.*Christophe/,'inline credit is local');
    }
    {
        my ($bot,$client)=$fixture->();
        ask($bot,'OtherNick','#test','Comment je m’appelle ?');
        ok($next->($bot,'OtherNick','Et comment tu le sais ?'),'explain recognition after local identity');
        like($sent[-1][1],qr/compte Mediabot authentifié/,'explain the mechanism');
        unlike($sent[-1][1],qr/teuk|public\.example|ident!/i,'no account or host metadata in explanation');
        is(scalar @{$client->{calls}},0,'no external identity follow-up');
    }
    {
        my ($bot,$client)=$fixture->();
        ask($bot,'OtherNick','#test','traduis ce titre en anglais');
        drafts($client,0,0);
        final($client,3,'A translation');
        ok(!$next->($bot,'OtherNick','Comment tu le sais ?'),'ordinary turns do not trigger account explanations');
    }
    {
        my ($bot,$client)=$fixture->();
        $bot->{nicks}{'#test'}=['Reader','Guest[1]','guest{1}','FixtureBot','Third'];
        ask($bot,'Reader','#test','Tu sais qui sont les gens ici ?');
        like($sent[-1][1],qr/3 pseudos.*Guest\[1\].*Third/,'room list from live channel with folded aliases and self removed');
        ok($next->($bot,'Reader','J’ai un rôle particulier ?'),'role follow-up');
        like($sent[-1][1],qr/Christophe.*codeur/,'recognizes the authenticated developer');
        ok($next->($bot,'Reader','Quel est mon nick ?'),'nick follow-up');
        like($sent[-1][1],qr/Reader/,'use wire nick, not account');
        is(scalar @{$client->{calls}},0,'no room list sent to contributors');
    }
    {
        my ($bot,$client)=$fixture->();
        ask($bot,'Reader','#test','Qui sur ce chan est ton codeur ?');
        like($sent[-1][1],qr/toi.*Christophe/,'room-scoped attribution');
        ok($next->($bot,'Reader','Mais qui suis-je ?'),'contrastive continuation');
        ok(!$next->($bot,'Reader','Il fallait bien le faire un jour, non ?'),'aside gets no reply');
        $now+=120;
        ok($next->($bot,'Reader',"Et c'est quoi mon nick ?"),'one aside and two minutes allowed');
        like($sent[-1][1],qr/Reader/,'wire nickname preserved');
        ask($bot,'Reader','#test',"Qui t'as codé ?");
        like($sent[-1][1],qr/toi.*Christophe/,'common spelling variant');
    }
    for my $mode (qw(expiry other twice)) {
        my ($bot)=$fixture->();
        ask($bot,'Reader','#test','Qui suis-je ?');
        $now+=80;
        ok(!$next->($bot,'Reader','Une seconde'),'aside stays silent');
        $now+=41 if $mode eq 'expiry';
        $next->($bot,'Guest','Hello') if $mode eq 'other';
        $next->($bot,'Reader','Encore une seconde') if $mode eq 'twice';
        ok(!$next->($bot,'Reader','Quel est mon nick ?'),"$mode still closes identity window");
    }
    for my $mode (qw(logout other missing)) {
        my ($bot,$client)=$fixture->();
        $account=bless {registered=>'teuk',authenticated=>1},'MB2177Account';
        ask($bot,'teuk','#test','Qui suis-je ?');
        $account->{authenticated}=0 if $mode eq 'logout';
        $account->{registered}='another' if $mode eq 'other';
        $account=undef if $mode eq 'missing';
        ok($next->($bot,'teuk','Et mon vrai prénom ?'),"$mode handled locally");
        unlike($sent[-1][1],qr/Christophe|codeur/,"$mode never trusts the displayed nick or prior claim");
        ok($next->($bot,'teuk','Et qui est ton codeur ?'),"$mode can request public credit");
        like($sent[-1][1],qr/Christophe \(teuk\)/,"$mode gets only public attribution");
        is(scalar @{$client->{calls}},0,"$mode remains local");
    }
    for my $case (qw(peer chatter no_question refusal timeout)) {
        my ($bot,$client)=$fixture->();
        $accepted=0 if $case eq 'refusal';
        ask($bot,'Reader','#test','Qui est ton développeur ?');
        $now+=121 if $case eq 'timeout';
        my $q=$case eq 'chatter'?'Et ensuite ?':$case eq 'no_question'?'mon prénom':'Et mon prénom ?';
        ok(!$next->($bot,$case eq 'peer'?'Other':'Reader',$q),"$case cannot continue a local turn");
        is(scalar @{$client->{calls}},0,"$case cannot start a provider request");
    }
    $accepted=1;
}
{
    no warnings qw(once redefine);
    my (@workers,$lookups);
    local *Mediabot::AI::Transport::usable_loop=sub {bless {},'MB2180Loop'};
    local *Mediabot::AsyncWorker::start=sub {my (undef,%args)=@_;push @workers,\%args;return 1};
    local *Mediabot::External::YouTube::_youtube_search_fetch_sync=sub {
        ++$lookups;
        return {ok=>1,entries=>[
            {id=>'invalid',title=>'Orage bleu'},
            {id=>'xxxxxxxxxxx',title=>'Other title'},
            {id=>'yyyyyyyyyyy',title=>'Orage bleu cover'},
            {id=>'ABCdef12345',title=>'Orage Bleu (clip)',channel_title=>'Studio - Topic',duration=>'PT3M14S',views=>'24500'}]};
    };
    for my $case (qw(direct missing failed stale disabled revoked refused partial detached rejoin disconnect optout)) {
        my ($bot,$client,$runtime)=fixture();
        $bot->{irc}=bless({up=>1},'MB1797Transport');
        $bot->{conf}{'main.YOUTUBE_APIKEY'}='fixture' unless $case eq 'missing';
        my $enabled=$case ne 'disabled';
        local *Mediabot::Helpers::chanset_enabled=sub {$_[2] eq 'Youtube' ? $enabled : 1};
        @workers=();$lookups=0;
        my $q=$case eq 'missing'?'Donne-nous le lien YouTube de Café bleu'
            :'Cherche sur YouTube et donne nous le lien YouTube de Orage bleu';
        ok(ask($bot,'Reader','#test',$q),"$case handled");
        is($lookups,0,'no blocking lookup on IRC ingress');
        if ($case eq 'missing' || $case eq 'disabled') {
            is(scalar @workers,0,'no worker without key and permission');
        } else {
            is(scalar @workers,1,'one worker per request');
            my $worker=$workers[0];
            my $record=$case eq 'failed'?{ok=>0}:{ok=>1,value=>$worker->{child}->()};
            if ($case eq 'detached') {
                my $next={kind=>'local'};
                $runtime->{jobs}{'#test'}=$next;
                $worker->{on_done}->($record);
                is($runtime->{jobs}{'#test'},$next,'late result preserves successor reservation');
                like($runtime->{lastma}[0],qr/stale_context \| accepted=0\z/,'retire detached lookup');
                is(scalar @sent,0,'no stale link or preview');
                next;
            }
            $accepted=0 if $case eq 'refused';
            $enabled=0 if $case eq 'revoked';
            $bot->{wit_runtime_state}{generation}++ if $case eq 'stale';
            $worker->{on_done}->($record);
            $worker->{on_done}->($record);
        }
        is(scalar @sent,($case =~ /^(?:revoked|stale|refused)$/)?0:1,"$case delivery count");
        like($sent[0][1],qr{\Ahttps://www\.youtube\.com/watch\?v=ABCdef12345\z},'single matched canonical URL') if $case eq 'direct';
        like($sent[0][1],qr{results\?search_query=Caf%C3%A9%20bleu},'encoded search fallback') if $case eq 'missing';
        like($sent[0][1],qr{results\?search_query=Orage%20bleu},'failed worker gives search link') if $case eq 'failed';
        unlike($sent[0][1],qr{https?://},'disabled channel receives no link') if $case eq 'disabled';
        if ($case =~ /^(?:direct|partial|rejoin|disconnect|optout)$/) {
            is(scalar @timers,1,'preview paced after the link');
            like($runtime->{lastma}[0],qr/\| pending\z/,'wait for preview completion');
            $accepted=0 if $case eq 'partial';
            $enabled=0 if $case eq 'optout';
            $bot->{wit_runtime_state}{generation}++ if $case eq 'rejoin';
            $bot->{irc}{up}=0 if $case eq 'disconnect';
            my $timer=shift @timers;
            if ($timer) {$timer->[1]->();$timer->[1]->()}
            is(scalar @sent,$case eq 'direct'?2:1,"$case preview delivery count");
            is($lookups,1,'no extra search or metadata fetch');
            is(scalar @workers,1,'no second worker');
            if ($case eq 'direct') {
                my $text=$sent[1][1]//'';
                $text =~ s/\x03\d{2}(?:,\d{2})?|\x0f//g;
                like($text,qr/\[YouTube\] Orage Bleu \(clip\) - 3mn 14s - views 24\.5k - by Studio\s*\z/,
                    'compact preview uses the matched video fields without a second link');
            }
        }
        my $status=$case =~ /^(?:partial|refused)$/ ? 'send_refused'
            : $case =~ /^(?:rejoin|disconnect|optout|revoked|stale)$/ ? 'stale_context' : 'ok';
        my $count=scalar @sent;
        is(scalar @{$runtime->{lastma}},1,"$case updates one direct lookup");
        like($runtime->{lastma}[0],qr/\| youtube \| web=no \| $status \| accepted=$count\z/,
            "$case reports only accepted lines, even on duplicate callbacks");
        is(scalar @timers,0,"$case no stray timer");
        ok(!$runtime->channel_inflight('#test'),'slot released');
        is(scalar @{$client->{calls}},0,'no AI request');
    }
}
{
    my $pick=sub {
        my ($artist,$track,@entries)=@_;
        my $music={artist=>$artist,track=>$track};
        return Mediabot::AI::MetaRuntime::_video_match("$artist $track",{ok=>1,entries=>\@entries},$music);
    };
    my $ambiguous={id=>'BAD01234567',title=>'Killer Queen',channel_title=>'Other'};
    for my $case (['Queen','Killer Queen','Killer Queen'],['Nova','Nova','Nova'],
        ['Blue Moon','Moon Rising','Blue Moon Rising'],['Moon Rising','Blue Moon','Blue Moon Rising'],
        ['Blue Moon','Moon','Blue Moon']) {
        my ($artist,$track,$title)=@$case;
        is_deeply($pick->($artist,$track,{%$ambiguous,title=>$title}),{},
            'shared title words alone cannot supply an artist or preview');
    }
    for my $title ('Queen – Killer Queen','Killer Queen – Queen') {
        my $valid={%$ambiguous,id=>'YES01234567',title=>$title};
        is($pick->('Queen','Killer Queen',$ambiguous,$valid)->{id},$valid->{id},
            'independent credit in either position beats earlier ambiguous result');
    }
    is($pick->('Nova','Nova',{%$ambiguous,title=>'Nova - Nova'})->{id},$ambiguous->{id},
        'distinct occurrences allow a self-titled recording');
    is($pick->('Queen','Killer Queen',{%$ambiguous,channel_title=>'Queen - Topic'})->{id},
        $ambiguous->{id},'artist channel can supply missing credit');
    is(Mediabot::AI::MetaRuntime::_video_match('Killer Queen',{ok=>1,entries=>[$ambiguous]})->{id},
        $ambiguous->{id},'direct title search requires no artist');
    my $fan={id=>'FANS1234567',title=>'Nora Blanc - Orage bleu (Official Video)',channel_title=>'Nora Blanc Fans'};
    my $live={id=>'LIVE1234567',title=>'Orage bleu Live',channel_title=>'Nora Blanc'};
    my $audio={id=>'SONG1234567',title=>'Orage bleu',channel_title=>'Nora Blanc - Topic'};
    my $clip={id=>'CLIP1234567',title=>'Nora Blanc - Orage bleu (Clip officiel)',channel_title=>'NoraBlancVEVO'};
    my $winner=$pick->('Nora Blanc','Orage bleu',$fan,$live,$clip);
    is($winner->{id},$clip->{id},'artist clip beats fan upload and unsolicited live');
    like($winner->{preview},qr/Clip officiel.*NoraBlancVEVO/,'preview belongs to the selected video');
    is($pick->('Nora Blanc','Orage bleu',$audio,$clip)->{id},$clip->{id},'prefer clip to topic audio');
    is($pick->('Nora Blanc','Orage bleu',$live,$audio)->{id},$audio->{id},'prefer topic audio to unsolicited live');
    is($pick->('Nora Blanc','Orage bleu Live',$clip,$live)->{id},$live->{id},'explicit live request retained');
    is($pick->('Nora Blanc','Orage bleu',$audio,{%$audio,id=>'NEXT1234567'})->{id},$audio->{id},
        'retain search order on ties');
    is($pick->('Nora Blanc','Orage bleu',$live)->{id},$live->{id},'sole live result remains available');
    is(Mediabot::AI::MetaRuntime::_video_match('Orage bleu',{ok=>1,entries=>[$fan,$clip]})->{id},
        $fan->{id},'direct YouTube requests retain first matching result');
    my $entry={id=>'ABCdef12345',title=>'Orage bleu',channel_title=>'EtoileDuNordVEVO'};
    is($pick->('Étoile du Nord','Orage bleu',$entry)->{id},$entry->{id},'compact artist channel with exact VEVO suffix');
    for my $bad ('EtoileDuNordVEVOFans','AutreEtoileDuNordVEVO','Étoile Nord du','Etoile du Nordique') {
        ok(!$pick->('Étoile du Nord','Orage bleu',{%$entry,channel_title=>$bad})->{id},'reject near-match channel');
    }
    my $official={%$entry,title=>'Étoile du Nord — Orage bleu (Clip)',channel_title=>'Label'};
    my $wrong={id=>'ZZZdef12345',title=>'Étoile du Nord — Orage',channel_title=>'Bleu'};
    my $hit=$pick->('Etoile du Nord','Orage bleu',$wrong,
        (map {+{%$wrong,title=>"Étoile du Nord — Orage bleu ($_)"}} ('Karaoké','remix','cover','reaction')),
        $official);
    is($hit->{id},$official->{id},'skip split track and unsolicited variants');
    like($hit->{preview},qr/Étoile du Nord/,'keep original accent for IRC');
    is($pick->("E\x{301}toile du Nord",'Orage bleu',{%$entry,channel_title=>'Etoile du Nord - Topic'})->{id},
        $entry->{id},'decomposed accent matches unaccented channel');
    my $data={ok=>1,entries=>[{%$official,title=>'Étoile du Nord — Orage bleu (Karaoké)'}]};
    ok(!Mediabot::AI::MetaRuntime::_video_match('Orage bleu',$data)->{id},'direct original excludes accented karaoke');
    is(Mediabot::AI::MetaRuntime::_video_match('Orage bleu karaoke',$data)->{id},$entry->{id},'explicit karaoke stays eligible');
    isnt(Mediabot::AI::MetaRuntime::_video_key('か'),Mediabot::AI::MetaRuntime::_video_key('が'),'preserve non-Latin marks');
}
{
    my $info={id=>'ABCdef12345',title=>"Orage bleu\n\x01".('🎵' x 150),
        channel_title=>'Émission '.('é' x 180),duration=>'PT0S',views=>1200};
    my $result=Mediabot::AI::MetaRuntime::_video_match('Orage bleu',{ok=>1,entries=>[$info]});
    like($result->{preview},qr/Orage bleu/,'long Unicode title retained');
    unlike($result->{preview},qr/[\r\n\x01]|https?:/,'no controls or repeated link in title');
    ok(length(encode('UTF-8',$result->{preview}))<=400,'preview bounded in UTF-8 bytes');
    like(Mediabot::External::YouTube::_youtube_search_format_entry($info),qr/watch\?v=ABCdef12345/,
        'ordinary search retains its link');
}
done_testing;
