use strict;
use warnings;
use utf8;
use Test::More;
use JSON::PP qw(encode_json decode_json);
use Mediabot::AI::MetaPolicy qw(settings wants_web safe_url);
use Mediabot::AI::MetaChat;
use Mediabot::AI::MetaWeb;
{
    package MB818ChatConf;
    sub new {bless $_[1]//{},$_[0]}sub get {$_[0]{$_[1]}}
    package MB818ChatClient;
    sub new {bless {calls=>[]},$_[0]}
    sub submit {my ($s,$request,%args)=@_;push @{$s->{calls}},{request=>$request,done=>$args{on_done}};1}
    package MB818ChatHTTP;
    sub request {my ($s,$method,$url,$opts)=@_;push @{$s->{calls}},[$method,$url,$opts];
        return shift @{$s->{responses}}}
}
my $conf=MB818ChatConf->new({'openai.API_KEY'=>'openai-configured','anthropic.API_KEY'=>'claude-configured',
    'gemini.API_KEY'=>'gemini-configured'});
my $cfg=settings($conf);
ok(wants_web('qui est le président actuel ?'),'current office forces research');
ok(wants_web('what is the latest release?'),'latest release forces research');
ok(wants_web('what is the mass of a proton?'),'natural factual wording can request reference evidence without news keywords');
for my $url ('http://127.0.0.1/x','https://localhost/x','https://foo.local/x',
             'https://user:pass@site.org/x',"https://site.org/x\nraw",'file:///etc/passwd') {
    ok(!defined(safe_url($url)),'non-public or non-web URL rejected');
}
my (@results,@web_queries);my $client=MB818ChatClient->new;
my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,clock=>sub {1791892800},
    web_start=>sub {die 'pure calculation must not fetch the web'});
my @messages=({role=>'user',content=>'speaker1: calcule 2+2'});
ok($engine->submit(prompt=>'calcule 2+2',messages=>\@messages,language=>'fr',on_done=>sub {push @results,shift}),'ensemble is submitted');
is(scalar(@{$client->{calls}}),3,'all three providers are launched before any response is completed');
is_deeply([map {$_->{request}{provider}} @{$client->{calls}}],[qw(openai anthropic gemini)],'three independent providers participate');
for my $index (2,0,1) {
    $client->{calls}[$index]{done}->({ok=>1,answer=>encode_json({answer=>'4',needs_web=>JSON::PP::false,query=>''})});
    is(scalar(@results),0,'contributors do not individually emit IRC replies');
}
is(scalar(@{$client->{calls}}),4,'one synthesis starts only after the contributors finish');
like($client->{calls}[3]{request}{system},qr/Agreement between models is not evidence/,'synthesis does not treat model consensus as proof');
is($client->{calls}[3]{request}{provider},'auto','synthesis keeps provider fallback available');
$client->{calls}[3]{done}->({ok=>1,answer=>encode_json({answer=>'Le résultat est 4.',source_ids=>[]})});
is(scalar(@results),1,'exactly one final response is produced');
is(scalar(@{$results[0]{contributors}}),3,'final result retains bounded contributor metadata');
ok(!$results[0]{web_used},'pure calculation is not falsely labelled as browsed');
$client->{calls}[1]{done}->({ok=>1,answer=>'late duplicate'});
is(scalar(@results),1,'duplicate callbacks cannot revive a completed request');

@results=();$client=MB818ChatClient->new;
my $sources=[{id=>1,url=>'https://www.example.org/releases',title=>'Official release',
    text=>'The latest stable release is version 9.4, published today.',date=>'2026-10-13',kind=>'page_excerpt'}];
$engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
    web_start=>sub {my ($query,$done)=@_;push @web_queries,$query;$done->({ok=>1,sources=>$sources});1});
my @history=({role=>'user',content=>'speaker1: Tell me about ExampleSoft'},
    {role=>'assistant',content=>'ExampleSoft is a program.'},{role=>'user',content=>'speaker2: latest version?'});
$engine->submit(prompt=>'latest version?',messages=>\@history,language=>'en',on_done=>sub {push @results,shift});
for my $index (0..2) {$client->{calls}[$index]{done}->({ok=>1,answer=>encode_json({answer=>'unverified draft',
    needs_web=>JSON::PP::true,query=>'ExampleSoft latest stable release official website'})})}
like($client->{calls}[3]{request}{system},qr/Keep technical answers precise and free of jokes/,'technical research keeps a direct voice');
unlike($client->{calls}[3]{request}{system},qr/CHAT INTENT|short social follow-up/,'no banter instructions on sourced answers');
like($web_queries[0],qr/ExampleSoft/,'model-generated standalone query resolves a follow-up subject');
is_deeply($client->{calls}[0]{request}{messages},\@history,'contributors share multi-speaker history');
like($client->{calls}[3]{request}{system},qr/Official release/,'actual extracted source evidence enters synthesis');
$client->{calls}[3]{done}->({ok=>1,answer=>encode_json({answer=>'The latest stable release is 9.4.',source_ids=>[1],basis=>'supported',support=>[{source_id=>1,quote=>'The latest stable release is version 9.4, published today.'}]})});
ok($results[0]{web_used},'answer carries actual research status');
is_deeply($results[0]{sources},$sources,'output links are tied to supplied source IDs');

@results=();$client=MB818ChatClient->new;
$engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
    web_start=>sub {my ($query,$done)=@_;$done->({ok=>0});$done->({ok=>0});1});
$engine->submit(prompt=>'today?',messages=>\@messages,language=>'en',on_done=>sub {push @results,shift});
for my $index (0..2) {$client->{calls}[$index]{done}->({ok=>1,answer=>encode_json({answer=>'Draft',needs_web=>1,query=>'today official news'})})}
is(scalar(@{$client->{calls}}),4,'failed shared search launches native web exactly once');
like($client->{calls}[3]{request}{system},qr/Keep technical answers precise and free of jokes/,'native search uses the same technical tone');
is($client->{calls}[3]{request}{purpose},'meta_web','fallback explicitly requires native browsing');
$client->{calls}[3]{done}->({ok=>1,answer=>'Verified current fact.',sources=>[{url=>'https://www.example.org/news',title=>'Official'}]});
ok($results[0]{ok} && $results[0]{web_used},'native web fallback requires real citation metadata');

@results=();$client=MB818ChatClient->new;
$engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
    web_start=>sub {$_[1]->({ok=>1,sources=>$sources});1});
$engine->submit(prompt=>'today?',messages=>\@messages,language=>'en',on_done=>sub {push @results,shift});
for my $index (0..2) {$client->{calls}[$index]{done}->({ok=>1,answer=>encode_json({answer=>'Draft',needs_web=>1,query=>'official'})})}
$client->{calls}[3]{done}->({ok=>1,answer=>encode_json({answer=>'Claim with a made-up reference.',source_ids=>[99]})});
is($results[0]{error},'unsupported_web_answer','invented source ID fails rather than manufacturing a URL');

@results=();$client=MB818ChatClient->new;
$engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg);
$engine->submit(prompt=>'stable',messages=>\@messages,on_done=>sub {push @results,shift});
for my $index (0..2) {$client->{calls}[$index]{done}->({ok=>0,error=>'http_error'})}
is($results[0]{error},'all_providers_failed','total outage is explicit');
is(scalar(@{$client->{calls}}),3,'total outage causes no retry storm');

my (@http_calls,@tls);my $responses=[
    {success=>1,status=>200,content=>encode_json({results=>[
        {url=>'https://127.0.0.1/private',title=>'unsafe',content=>'x'x80},
        {url=>'https://www.example.org/releases',title=>'ExampleSoft release',content=>'A searchable excerpt with enough concrete information for grounding.',published_date=>'2026-10-13'},
        {url=>'https://other.example.org/releases',title=>'ExampleSoft update',content=>'A second searchable excerpt with independent source information.'} ]})},
    {success=>1,status=>200,content=>encode_json({results=>[
        {url=>'https://www.example.org/releases',raw_content=>'The ExampleSoft release notes describe the new export formats and how to migrate settings from the previous release.'},
        {url=>'https://rogue.example.org/injected',raw_content=>'Unrequested content. 'x50} ]})},
];
my $web=Mediabot::AI::MetaWeb->new(api_key=>'fake-search-credential',domains=>['example.org'],
    http_factory=>sub {my %opts=@_;push @tls,$opts{verify_SSL};
        bless {calls=>\@http_calls,responses=>$responses},'MB818ChatHTTP'});
my $research=$web->search('ExampleSoft latest release');
ok($research->{ok},'shared search returns usable evidence');
is($http_calls[0][1],'https://api.tavily.com/search','search uses fixed HTTPS API endpoint');
is_deeply(decode_json($http_calls[0][2]{content})->{include_domains},['example.org'],'key-site preference reaches search');
is($http_calls[0][2]{headers}{Authorization},'Bearer fake-search-credential','search key uses authorization header');
unlike($http_calls[0][2]{content},qr/fake-search-credential/,'search credential is not in body');
ok(!grep(!$_,@tls),'both search and extraction verify TLS');
is(scalar(@{$research->{sources}}),2,'unsafe source is discarded');
is($research->{sources}[0]{kind},'page_excerpt','successful page extraction is distinct from search snippets');
is($research->{sources}[1]{kind},'search_excerpt','failed extraction retains its honest evidence type');
unlike(join(' ',map {$_->{text}} @{$research->{sources}}),qr/Unrequested/,'extractor cannot substitute an unrequested page');

# MB1770: the same words can be part of a reaction, supplied text or a lookup.
{
    my $social={task_type=>'conversation',speech_act=>'reaction',needs_web=>0,external_fact=>''};
    my $fact={task_type=>'factual',needs_web=>1,external_fact=>'Weather forecast'};
    my $task={task_type=>'translation',needs_web=>0,external_fact=>''};
    my $route=sub {Mediabot::AI::MetaPolicy::intent_route(prompt=>shift,drafts=>shift,@_)};
    for my $s ("Tu m'as bien fait rire aujourd'hui !", 'Aujourd’hui, tu as sauvé ma pause café !',
               'You made my day today!', 'Today, you really outdid yourself.') {
        is($route->($s,[$social,$social,$fact]),'chat','reaction majority with incidental date');
        is($route->($s,[$social,$fact]),'research','split vote keeps temporal guard');
        is($route->($s,[$social,$social],minimum=>3),'research','honour strict minimum');
        is($route->($s,[$social,$social],mode=>'always'),'research','forced research preserved');
    }
    for my $s ('Peux-tu traduire « météo du jour » en anglais ?',
               'Could you please translate "the latest weather" into French?',
               'Tu peux reformuler : quelles sont les dernières nouvelles ?',
               'Can you rewrite: check the latest release?') {
        is($route->($s,[$task,$task]),'task','external words inside supplied material');
    }
    for my $s ('Today?', 'Weather today?', 'You made my day today! Check https://example.org',
               'Tu as sauvé ma journée, vérifie les prix aujourd’hui',
               'Can you translate "note: hi" and check the latest release?',
               'Tu peux traduire https://example.org ?', 'Peux-tu résumer : https://example.org') {
        is($route->($s,[$social,$social]),'research','independent external request remains protected');
    }
}

# MB1759: exercise the same utterance with different contextual classifications.
{
    my $dialogue={task_type=>'conversation',needs_web=>0,external_fact=>''};
    my $lookup={task_type=>'factual',needs_web=>1,external_fact=>'Train service restoration',query=>'train status'};
    my $unsupported={task_type=>'factual',needs_web=>1,external_fact=>'',query=>'irrelevant article'};
    my $route=sub {Mediabot::AI::MetaPolicy::intent_route(prompt=>shift,drafts=>shift,@_)};
    for my $s ("est-ce que maintenant c'est bon ?",'je voulais juste savoir si je pouvais te parler',
        'Can we talk now?', 'I was just checking if you were listening', 'Tout roule de ton côté ?',
        'Is it back yet?', 'What about now?') {
        is($route->($s,[$dialogue,$lookup]),'chat','no lookup on a split decision');
        is($route->($s,[$unsupported,$unsupported]),'chat','a query alone cannot establish a need');
        is($route->($s,[$dialogue,$dialogue],mode=>'always'),'research','forced mode');
    }
    is($route->('Is it back yet?',[$lookup,$lookup,$dialogue]),'research','resolved public transport follow-up');
    is($route->('Is it back yet?',[$lookup,$lookup,$dialogue],minimum=>3),'chat','strict minimum');
    is($route->('Is it back yet?',[$dialogue,$dialogue]),'chat','same words about the IRC exchange');
    for my $s ('Vérifie sur le web avec tes sources','Weather in Dublin?', 'Check https://example.org') {
        is($route->($s,[$dialogue,$dialogue]),'research','explicit or current facts protected');
    }
    my $task={task_type=>'transformation',needs_web=>0,external_fact=>''};
    is($route->('Make it shorter',[$task,$task]),'task','supplied content retains its own writer');
    for my $lang ('fr','en') {
        my $client=MB818ChatClient->new;
        my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
            web_start=>sub {fail('unexpected search');0});
        my @done;
        for my $s ($lang eq 'fr' ? ("est-ce que maintenant c'est bon ?",'je voulais juste savoir si je pouvais te parler')
                                 : ('Is it OK now?','I just wanted to know if I could talk to you')) {
            my $start=@{$client->{calls}};
            my $reply=$lang eq 'fr'?'Je suis là, vas-y.':'Go ahead, I am listening.';
            $engine->submit(prompt=>$s,language=>$lang,messages=>[{role=>'user',content=>$s}],on_done=>sub {push @done,shift});
            my $system=$client->{calls}[$start]{request}{system};
            like($system,qr/external_fact/,'contributors identify the missing fact');
            unlike($system,qr/If uncertain use factual/,'no automatic research on ambiguity');
            $client->{calls}[$start+2]{done}->({ok=>0,status=>429,failure_category=>'quota'});
            for my $i (0,1) {
                my $vote=$i?$dialogue:$lookup;
                $client->{calls}[$start+$i]{done}->({ok=>1,answer=>encode_json({%$vote,answer=>'draft'})});
            }
            like($client->{calls}[$start+3]{request}{system},qr/CHAT INTENT/,'choose the conversational writer');
            $client->{calls}[$start+3]{done}->({ok=>1,answer=>JSON::PP->new->encode({answer=>$reply,source_ids=>[]})});
            is($done[-1]{answer},$reply,'direct answer survives');
            ok(!$done[-1]{web_attempted},'never attempted web');
            is_deeply($done[-1]{sources},[],'no source line');
        }
    }
}

# MB1758: a statement is not a request just because drafts propose a query.
{
    my @web=map {{task_type=>'factual',needs_web=>1,query=>'unrelated article'}} 1..2;
    my @split=($web[0],{task_type=>'conversation',needs_web=>0});
    for my $prompt ("j'espère que cette fois c'est la bonne", 'J’espère que ça va marcher !',
        'I hope this time is the charm', 'I really hope this works',
        'Bon, je croise les doigts', 'On va finir par y arriver', 'Ça commence à prendre forme',
        'Cette fois je le sens bien', 'We are getting somewhere', 'Well, that was close!',
        'My alarm clock has betrayed me again', 'Mon café est enfin prêt') {
        ok(!wants_web($prompt),'a statement alone has no research target');
        for my $drafts ([],\@split,\@web) {
            is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>$drafts),
                'chat','no memory or provider consensus required for a statement');
        }
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,mode=>'always'),'research','forced mode');
    }
    for my $prompt ('Je cherche la capitale du Pérou', 'Je voudrais connaître la distance Terre Lune',
        'Je croise les doigts, vérifie les résultats', 'I hope so, look up the results',
        'We need a source for that', 'I hope you can tell me who won', 'I wonder why ice floats',
        'I hope this works. Check https://example.org', 'Je pense que oui, quelle heure est-il à Tokyo ?',
        'La capitale du Pérou', 'Debian', 'Latest weather in London') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>\@split),
            'research','retain real questions, requests and standalone topics');
    }
    my @social=map {{speech_act=>'reaction',task_type=>'conversation',needs_web=>0}} 1..2;
    is(Mediabot::AI::MetaPolicy::intent_route(prompt=>'Fingers crossed',drafts=>[@social,$web[0]]),
        'chat','independent social classifications can identify a first-turn reaction');
    is(Mediabot::AI::MetaPolicy::intent_route(prompt=>'Fingers crossed',drafts=>[@social,$web[0]],minimum=>3),
        'research','strict voting threshold still applies to ambiguous fragments');
}

# MB1757: checking the bot's understanding needs no previous turn.
{
    my @web=map {{task_type=>'factual',needs_web=>1}} 1..2;
    for my $prompt ("tu es sûr d'avoir compris ?", 'T’es vraiment sûr d’avoir bien compris ?',
        'Es-tu certain que tu as saisi ?', 'Est-ce que tu me suis ?', "T'es sûr d'avoir compris ma blague ?", 'Are you sure you got my joke?', 'Tu piges maintenant ?',
        'T’as capté cette fois ?', 'Tu as compris ce que je veux dire ?',
        'Are you sure you understood?', 'Are you really sure you got it?',
        'Did you get what I meant?', 'Do you follow me?', 'Have you understood me?',
        'You sure you understand now?', 'I think you finally got it') {
        ok(!wants_web($prompt),"no external subject in comprehension check");
        for my $recent (0,1) {
            is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,recent_chat=>$recent,drafts=>\@web),
                'chat',"understanding check resists two web votes (recent=$recent)");
        }
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,mode=>'always'),'research','forced search');
    }
    for my $prompt ('Tu es sûr d’avoir compris ? Vérifie avec tes sources',
        'Tu as compris pourquoi le ciel est bleu ?', 'Tu es sûr que Debian 13 est stable ?',
        'Did you understand the new tax rules?', 'Are you sure you got it? Check https://example.org',
        'Are you sure the latest release is stable?') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,recent_chat=>1,drafts=>\@web),
            'research',"preserve a separate factual subject");
    }
}

# MB1756: a delivered chat turn can be followed by a personal reaction.
{
    my @web=map {{task_type=>'factual',needs_web=>1}} 1..2;
    my @split=(({task_type=>'conversation',speech_act=>'reaction',needs_web=>0}) x 2,$web[0]);
    for my $prompt ('je sens que tu as enfin compris', 'I think you finally got it',
        'Je trouve que tu progresses', 'You nailed that one') {
        for my $drafts ([],\@web) {
            is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,recent_chat=>1,drafts=>$drafts),
                'chat','personal feedback stays with the previous chat');
        }
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,recent_chat=>1,mode=>'always'),
            'research','forced lookup still wins');
    }
    for my $prompt ('Belle répartie', 'Brilliant comeback') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,recent_chat=>1,drafts=>\@split),
            'chat','two independent reaction votes outweigh a stray lookup');
    }
    for my $prompt ('Je cherche la dernière version de Debian', 'I need the current weather in Paris',
        'Vérifie https://example.org', 'Check the latest release with sources') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,recent_chat=>1,drafts=>\@split),
            'research','new external information overrides recent conversation');
    }
    for my $answer ("Content d'avoir enfin saisi ! 😄", 'Glad I finally got it!', 'Merci !') {
        ok(Mediabot::AI::MetaChat::_ack_only_reply($answer),'no citation on a pure acknowledgement');
    }
    ok(!Mediabot::AI::MetaChat::_ack_only_reply('Thanks! Debian 13 is stable.'),'retain factual citations');
}

# MB1755: a challenge can be a question without a research subject.
{
    my @web=map {{task_type=>'factual',needs_web=>1}} 1..2;
    for my $prompt ('tu vas me faire rêver maintenant ?', 'Alors, tu vas enfin nous faire rire ?',
        'Peux-tu me faire voyager ?', 'Fais-moi sourire !', 'Tu vas m’épater cette fois ?',
        'Will you make me dream now?', 'Are you going to impress me?', 'Can you make us laugh?',
        'So, can you surprise me for once?', 'Blow my mind!') {
        ok(!wants_web($prompt),'challenge has no lookup subject');
        for my $votes ([],\@web) {
            is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>$votes),'chat',
                'personal challenge stays in chat even with two lookup votes');
        }
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,mode=>'always'),'research',
            'forced research is still available');
    }
    for my $prompt ('Pourquoi on rêve ?', 'Tu vas me faire rêver ? Vérifie la météo à Rome',
        'Fais-moi rêver avec les dernières photos de Mars', 'Tu peux me faire un résumé de https://example.org ?',
        'What causes dreams?', 'Make me laugh, then check the latest Debian version',
        'Can you make me dream with sources?', 'Can you explain how dreams work?') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>\@web),'research',
            'independent question, fact or citation request retains research');
    }
    my @chat=map {{task_type=>'conversation',needs_web=>0}} 1..2;
    for my $prompt ('tu peux me dire pourquoi on rêve ?', 'Can you tell me why we dream?') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>\@chat),'research',
            'explicit question still requests information despite social votes');
    }
}

# MB2171: protect complete social turns, never an attached request.
{
    my @web=map {+{task_type=>'factual',needs_web=>1,external_fact=>'topic'}} 1..2;
    my %room=(bot_nick=>'[Bot]',casemapping=>'rfc1459');
    for my $pair (
        ['Bravo Sherlock !','tease'],['Merci Captain Obvious, {BOT} !','tease'],
        ['Merci pour cette réponse très utile /s','tease'],
        ['Quelle rapidité, j’ai eu le temps de faire un café','tease'],
        ["T'as mangé un clown ?",'tease'],['Très utile comme réponse…','ambiguous'],
        ['Bravo, t’as encore tout compris de travers','correction'],
        ['Merci, ça m’aide vraiment','thanks'],['Merci pour ton aide !','thanks'],
        ['Very helpful...','ambiguous'],['Thanks, Sherlock!','tease']) {
        my ($prompt,$cue)=@$pair;
        my %turn=(%room,prompt=>$prompt);
        is(Mediabot::AI::MetaPolicy::social_cue(\%turn),$cue,'distinguish tone');
        for my $drafts ([],\@web) {
            is(Mediabot::AI::MetaPolicy::intent_route(%turn,drafts=>$drafts),'chat','complete reaction stays conversational');
        }
        is(Mediabot::AI::MetaPolicy::intent_route(%turn,mode=>'always'),'research','forced research preserved');
    }
    is(Mediabot::AI::MetaPolicy::social_cue({%room,casemapping=>'ascii',prompt=>'Merci Sherlock, {Bot}'}),
        '','ASCII preserves distinct nicks');
    for my $prompt ('Bravo, quelle est la dernière version de Debian ?','C’est quoi le sarcasme ?',
        'Bravo, encore une panne. Comment réparer nginx ?', 'Merci Sherlock, vérifie tes sources',
        'Très utile /s https://example.org','Qui est Sherlock Holmes ?') {
        is(Mediabot::AI::MetaPolicy::intent_route(%room,prompt=>$prompt,drafts=>\@web),'research',
            'facts and troubleshooting survive an ironic introduction');
    }
    for my $case (['Bravo Sherlock, {Bot} !',qr/self-directed comeback/],
                  ['Merci pour ton aide !',qr/thanks at face value/],
                  ['Très utile…',qr/Punctuation alone/],
                  ['Tu as répondu à côté',qr/fix the misunderstanding/]) {
        my ($prompt,$signal)=@$case;
        my $client=MB818ChatClient->new;
        my (@done,$web);
        my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
            web_start=>sub {++$web; die 'unexpected lookup'});
        $engine->submit(%room,prompt=>$prompt,messages=>[{role=>'user',content=>$prompt}],
            language=>'fr',on_done=>sub {push @done,shift});
        for my $i (0..2) {
            like($client->{calls}[$i]{request}{system},$signal,'draft sees the selected tone');
            $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({%{$web[0]},answer=>'Draft',query=>'topic'})});
        }
        ok(!$web,'no lookup');
        my $writer=$client->{calls}[3];
        like($writer->{request}{system},$signal,'writer sees the same tone');
        is($writer->{request}{messages}[-1]{content},$prompt,'retain the original wording');
        $writer->{done}->({ok=>1,answer=>encode_json({answer=>'Test reply.',source_ids=>[]})});
        is($done[0]{intent_route},'chat','conversation reaches completion');
    }
}

# MB1754: classify the speaker's intent before contributor voting.
{
    my @web=map {{task_type=>'factual',needs_web=>1}} 1..2;
    for my $prompt ("j'espère que maintenant tu vas comprendre mes vannes",
        'J’espère que tu comprendras enfin mon humour !','T’as compris ma blague ?',
        'tu as encore raté la chute','Tu piges le second degré maintenant ?',
        'I hope you understand my jokes now',"I hope you'll finally get my jokes now",
        'Did you get my joke?', 'You missed my sarcasm again.', 'You finally caught the pun!',
        'I was just kidding, I did not ask for sources', "That was a joke, I don't need a source",
        "Don't search the web") {
        for my $drafts ([],\@web) {
            is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>$drafts),
                'chat','feedback stays local before and after draft votes');
        }
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,mode=>'always'),'research',
            'explicit operator override remains available');
    }
    for my $prompt ('qui a inventé le jeu de mots ?', 'Explique le second degré, avec tes sources',
        'Tu as compris ma blague ? Cherche son origine', 'Tu comprends mes vannes, quelle est la météo ?',
        'Do you get my jokes? Look up the origin of this pun.', 'I hope you can find the author of this joke',
        'You got my joke, now check the latest release','What does sarcasm mean?',
        'Can you explain my joke with sources?', 'I was joking, but who wrote this book?') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>\@web),
            'research','factual, mixed and reference questions retain research');
    }
}

# MB1753: preserve reference to supplied material, including elided French pronouns.
{
    for my $prompt ("tu peux l'écrire en sanscrit il appréciera la technicité",
        'Tu pourrais me le traduire en italien ?', 'Peux-tu l’écrire en sanskrit ?',
        'réécris-le en latin', 'Can you rewrite it as a limerick?') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,drafts=>[{needs_web=>1}]),
            'task','rewrite request does not need external information');
    }
    for my $prompt ("tu peux l'écrire en latin avec tes sources ?",'tu peux le traduire depuis https://example.org') {
        is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt),'research','external content still requires evidence');
    }
    my $client=MB818ChatClient->new;
    my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg);
    my @done;
    for my $bad (q{Je n'ai pas de réponse sûre à te donner.},'Je n’ai pas de réponse sûre à te donner.',undef) {
        $engine->_conversation_recovery({language=>'fr',messages=>[{role=>'user',content=>'speaker1: Question'}],prompt=>'Question'},sub {push @done,shift},sub {1},1);
        $client->{calls}[-1]{done}->(defined($bad) ? {ok=>1,answer=>JSON::PP->new->encode({answer=>$bad,source_ids=>[]})} : {ok=>0});
        like($done[-1]{answer},qr/vérifier précisément/,'recovery does not assume a missing document');
        is_deeply($done[-1]{sources},[],'no invented sources');
    }
    is(Mediabot::AI::MetaChat::_plain_reply({ok=>1,answer=>'{"answer":"broken JSON'}),'','malformed envelopes never reach IRC');
}

# MB1752: conversation votes have a narrow scope.
{
    my @web=map {{needs_web=>1,task_type=>'factual'}} 1..3;
    my @mixed=({needs_web=>0,task_type=>'conversation'},$web[0],{needs_web=>0,task_type=>'conversation'});
    my $route=sub {Mediabot::AI::MetaPolicy::intent_route(prompt=>shift,drafts=>shift,@_)};
    for my $s ('tu sens du seuf','tu sens la chaussette !',"t’as l’air fatigué",
        'c’était juste une vanne, pas une question', "je n’ai pas besoin de sources",
        "c'était une remarque pas une demande de recherche, j'ai pas besoin de source") {
        is($route->($s,\@web),'chat','direct remark or negative feedback overrides lookup votes');
        is($route->($s,\@web,mode=>'always'),'research','explicit always mode is preserved');
    }
    for my $s ('tu me fatigues avec ton air de ministre','je rigole encore de ta réponse','you crack me up') {
        is($route->($s,\@mixed),'chat','personal statement requires no search');
        is($route->($s,\@mixed,minimum=>3),'chat','no lookup subject even with strict voting');
        is($route->($s,[$web[0],$mixed[0]]),'chat','provider disagreement cannot turn a statement into a query');
    }
    for my $s ('seuf','tu sens du seuf ?','que signifie seuf ?', 'tu sens du seuf, vérifie les sources',
        "c'était une remarque, quelle est la météo ?",'tu connais la définition de seuf',
        'je veux le prix du bitcoin','you should check the latest release','tu sens le gaz, que faire ?',
        'tu me fais rire https://example.org','je me demande comment installer Debian') {
        is($route->($s,\@mixed),'research','topic, question or external request keeps research');
    }
}

# MB1749: control completion order and timer expiry without wall-clock sleeps.
{
    my $trial=sub {
        my ($prompt,%opt)=@_;
        my $state={client=>MB818ChatClient->new,current=>1,arms=>[],done=>[],events=>[]};
        my $engine=Mediabot::AI::MetaChat->new(client=>$state->{client},conf=>$conf,
            settings=>{%$cfg,min_providers=>$opt{minimum}//2,web=>$opt{mode}//'auto'},
            on_event=>sub {push @{$state->{events}},$_[0]{kind}},
            web_start=>sub {$state->{web}++;1},
            schedule_grace=>sub {die 'no timer' if $opt{fail};push @{$state->{arms}},[@_]});
        $engine->submit(prompt=>$prompt,messages=>[{role=>'user',content=>"speaker1: $prompt"}],
            language=>'fr',recent_chat=>$opt{recent},is_current=>sub {$state->{current}},
            on_done=>sub {push @{$state->{done}},shift});
        return $state;
    };
    my $draft=sub {
        my ($s,$i)=@_;
        $s->{client}{calls}[$i]{done}->({ok=>1,answer=>encode_json({
            task_type=>'conversation',needs_web=>0,answer=>"draft-$i"})});
    };
    # MB1751: no previous chat or nick match needed to skip the web.
    {
        my $turn=$trial->("c'est maintenant le moment de vérité");
        for my $i (0,1) {
            $turn->{client}{calls}[$i]{done}->({ok=>1,answer=>encode_json({
                answer=>'draft',task_type=>'factual',needs_web=>1})});
        }
        is(scalar @{$turn->{arms}},1,'announcement qualifies for early chat despite web votes');
        $turn->{arms}[0][1]->() if @{$turn->{arms}};
        $draft->($turn,2);
        is($turn->{web}//0,0,'no search even after the late provider responds');
        like($turn->{client}{calls}[3]{request}{system},qr/CHAT INTENT/,'announcement uses conversation synthesis');
    }
    my $s=$trial->('Et toi ?',recent=>1);
    $draft->($s,1);$draft->($s,1);
    is(scalar @{$s->{arms}},0,'duplicate callback cannot supply quorum');
    $draft->($s,0);
    is_deeply([map {$_->[0]} @{$s->{arms}}],[0.4],'two useful drafts arm one short grace period');
    is(scalar @{$s->{client}{calls}},3,'third provider has a chance to join');
    $s->{arms}[0][1]->();
    is(scalar @{$s->{client}{calls}},4,'grace expiry starts synthesis without the slow provider');
    $draft->($s,2);$s->{arms}[0][1]->();
    is(scalar @{$s->{client}{calls}},4,'late provider and replayed timer cannot restart synthesis');
    $s->{client}{calls}[3]{done}->({ok=>1,answer=>encode_json({answer=>'Moi aussi.',source_ids=>[]})});
    $draft->($s,2);
    is(scalar @{$s->{done}},1,'only one reply is delivered');
    is_deeply($s->{done}[0]{contributors},[qw(openai anthropic)],'contributors frozen in provider order');
    is(scalar(grep {$_ eq 'chat_quorum'} @{$s->{events}}),1,'early decision recorded once');
    $s=$trial->('Bonjour');
    $draft->($s,$_) for 0..2;
    is(scalar @{$s->{client}{calls}},4,'fast third contributor bypasses remaining grace');
    $s->{arms}[0][1]->();
    like($s->{client}{calls}[3]{request}{system},qr/draft-2/,'third draft retained');
    ok(!grep($_ eq 'chat_quorum',@{$s->{events}}),'no early event for full barrier');
    $s=$trial->('Bonjour');
    $draft->($s,0);$draft->($s,1);
    $s->{current}=0;$s->{arms}[0][1]->();$draft->($s,2);
    is_deeply([scalar @{$s->{client}{calls}},scalar @{$s->{done}},$s->{done}[0]{error}],
        [3,1,'cancelled'],'revoked context cannot start synthesis');
    for my $case (['Latest Debian version?'],['un café'],['calcule 2+2'],
                  ['Bonjour',mode=>'always'],['Bonjour',minimum=>3],['Bonjour',fail=>1]) {
        $s=$trial->(@$case);
        $draft->($s,0);$draft->($s,1);
        is_deeply([scalar @{$s->{arms}},scalar @{$s->{client}{calls}},$s->{web}//0],
            [0,3,0],'uncertain, factual, forced, strict or unscheduled requests keep waiting');
        $draft->($s,2);
        ok($s->{web} || @{$s->{client}{calls}}==4,'third reply advances the normal pipeline');
    }
    $s=$trial->('Bonjour');
    $s->{client}{calls}[0]{done}->({ok=>0});
    $draft->($s,1);
    is(scalar @{$s->{arms}},0,'one failure and one draft do not count as two answers');
    $draft->($s,2);
    is(scalar @{$s->{client}{calls}},4,'failure does not block ordinary completion');
}

# MB2172: reuse only fresh, offline conversational drafts from the same turn.
{
    my $old='Je surveille la pause café.';
    my $stock='Je suis là pour t’aider.';
    my $fresh='Même la cafetière a demandé une mutation.';
    my $reply=sub {
        my ($writer,$choices,%opt)=@_;
        my $prompt=$opt{prompt}//'Et toi ?';
        my @messages;
        for my $line (@{$opt{past}//[$old]}) {
            push @messages,{role=>'user',content=>'Alice: Tu bosses ?'},
                {role=>'assistant',content=>$line};
        }
        push @messages,{role=>'user',content=>"Alice: $prompt"};
        my $client=MB818ChatClient->new;
        my @done;
        my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
            web_start=>sub {die 'unexpected search'});
        $engine->submit(prompt=>$prompt,messages=>\@messages,language=>'fr',recent_chat=>1,
            on_done=>sub {push @done,shift});
        for my $i (2,1,0) {
            my $choice=$choices->[$i];
            my %vote=ref($choice) ? %$choice : (answer=>$choice);
            $client->{calls}[$i]{done}->({ok=>1,answer=>JSON::PP->new->encode({
                task_type=>'conversation',needs_web=>0,%vote})});
        }
        my $cb=$client->{calls}[3]{done};
        $cb->(defined($writer) ? {ok=>1,answer=>JSON::PP->new->encode({answer=>$writer,source_ids=>[]})}
            : {ok=>0});
        is(scalar @done,1,'one result');
        is(scalar @{$client->{calls}},4,'no extra provider request');
        ok(!$done[0]{web_attempted},'offline reply');
        return $done[0];
    };
    for my $writer ($old,'Ah, tu sais, JE SURVEILLE la pause café ! 😏',$stock,undef) {
        my $out=$reply->($writer,[$old,$stock,$fresh]);
        is($out->{answer},$fresh,'prefer the unused conversational line');
        ok($out->{degraded},'draft substitution marked');
    }
    my $other='La pause a porté plainte.';
    is($reply->($old,[$fresh,$other,$old])->{answer},$fresh,'stable provider order');
    is($reply->($other,[$fresh,$stock,$old])->{answer},$other,'keep a fresh synthesis');
    is($reply->($old,[$old,$stock,$fresh],past=>[$old,$other,$other])->{answer},$fresh,'third previous turn included');
    is($reply->($old,[$old,$stock,$fresh],past=>[$old,$other,$other,$other])->{answer},$old,'bounded to three turns');
    is($reply->($old,[$fresh,$stock,$other],prompt=>'Répète mot pour mot')->{answer},$old,'explicit repetition');
    is($reply->($old,[$fresh,$stock,$other],prompt=>'Fais plus court')->{answer},$old,'editing task untouched');
    is($reply->('Salut !',[$fresh,$stock,$other],prompt=>'Salut !')->{answer},'Salut !','keep greetings');
    is($reply->($old,[{answer=>$other,needs_web=>1},'Voir https://example.org','Merci !'])->{answer},
        $old,'no eligible draft keeps original');
    is($reply->($stock,[{answer=>$other,external_fact=>'topic'},{answer=>$old,task_type=>'factual'},$fresh])->{answer},
        $fresh,'exclude external claims and factual drafts');
}

# MB1747: a failed chat synthesis should not let a research draft
# displace a usable conversational answer, even if it arrived first.
{
    my $client=MB818ChatClient->new;
    my @done;
    my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
        web_start=>sub {die 'unexpected search during banter'});
    my @context=({role=>'user',content=>'speaker1: Tu bosses ?'},
        {role=>'assistant',content=>'Je surveille la pause.'},
        {role=>'user',content=>'speaker1: Et toi ?'});
    $engine->submit(prompt=>'Et toi ?',messages=>\@context,language=>'fr',recent_chat=>1,
        on_done=>sub {push @done,shift});
    my $reply='Je prends la relève, la pause était épuisée.';
    for my $i (0..2) {
        like($client->{calls}[$i]{request}{system},qr/For conversation only:.*one dry, specific comeback/,
            'drafts distinguish playful teasing from a plain greeting');
        $client->{calls}[$i]{done}->({ok=>1,answer=>JSON::PP->new->encode({
            task_type=>$i?'conversation':'factual',needs_web=>$i?0:1,
            answer=>('Search needed',$reply,'Autre réponse')[$i]})});
    }
    my $system=$client->{calls}[3]{request}{system};
    like($system,qr/short social follow-up.*Avoid repeating the last punchline/,'continue the exchange without recycling the joke');
    like($system,qr/technical help, distress, vulnerability or sensitive disclosures, drop sarcasm/,'sensitive and technical exchanges stay direct');
    $client->{calls}[3]{done}->({ok=>0});
    is(scalar @done,1,'failed synthesis completes once');
    is($done[0]{answer},$reply,'first eligible conversational draft wins in provider order');
    ok($done[0]{degraded} && !$done[0]{web_attempted},'fallback is marked and remains offline');
    is_deeply($done[0]{sources},[],'fallback does not attach sources');
}

# MB1325: semantic social intent uses the existing labelled conversation.
for my $prompt ('comment vas-tu ?', "j'ai mal dormi et c'est de ta faute",
                "j'vais me faire un café parce que j'suis pas réveillé",
                'my alarm clock has betrayed me again', 'tu te souviens de mon café ?', 'Et toi ?') {
    my $followup=$prompt eq 'Et toi ?';
    my $client=MB818ChatClient->new; my (@done,@events); my $web=0;
    my @context=({role=>'user',content=>"Alice: je prends mon café sans sucre\nBob: moi je préfère le thé"},
        {role=>'assistant',content=>'Alice, ton café a au moins le mérite de ne pas discuter.'},
        {role=>'user',content=>"Alice: $prompt"});
    my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
        on_event=>sub {push @events,shift},web_start=>sub {$web++;die 'unexpected social web request'});
    $engine->submit(prompt=>$prompt,messages=>\@context,language=>'fr',recent_chat=>$followup,on_done=>sub {push @done,shift});
    for my $index (2,0,1) {
        like($client->{calls}[$index]{request}{system},qr/INTENT ROUTING/,'contributors receive explicit social versus factual task criteria');
        $client->{calls}[$index]{done}->({ok=>1,answer=>encode_json({answer=>'Ton café attend sa promotion de réveil officiel.',
            task_type=>($followup?'factual':'conversation'),needs_web=>($followup?JSON::PP::true:JSON::PP::false),query=>''})});
    }
    is($web,0,'social intent does not launch public research');
    is(scalar @{$client->{calls}},4,'social route retains three contributors and one synthesis');
    my $request=$client->{calls}[3]{request};
    like($request->{system},qr/CHAT INTENT:.*sarcasm/,'social synthesis gets the sarcastic conversation contract');
    unlike($request->{system},qr/ANSWER QUALITY:|For a CVE/,'research editorial instructions do not compete with chat style');
    is_deeply($request->{messages},\@context,'both contributors and synthesis retain speaker-labelled history');
    $client->{calls}[3]{done}->({ok=>1,answer=>encode_json({answer=>'Alice, même ton café sans sucre mérite un collègue plus réveillé.',source_ids=>[]})});
    is(scalar @done,1,'chat completes exactly once');
    is($done[0]{intent_route},'chat','completed reply exposes the selected route');
    is_deeply($done[0]{sources},[],'chat has no source line');
    ok(!$done[0]{web_used} && !$done[0]{web_attempted},'chat never claims browsing');
    ok(grep({$_->{kind} eq 'intent' && $_->{route} eq 'chat'} @events),'intent decision is observable');
}
{
    my %args=(mode=>'auto',drafts=>[{task_type=>'factual',needs_web=>1}]);
    for my $prompt ('Et toi ?', 'Pourquoi ?', 'T’es sûr ?', 'ah bon ?', 'Vas-y !', 'Really?', 'And you?', 'Go on') {
        is(Mediabot::AI::MetaPolicy::intent_route(%args,prompt=>$prompt,recent_chat=>1),'chat',
            'short reaction continues recent chat even with a web vote');
        is(Mediabot::AI::MetaPolicy::intent_route(%args,prompt=>$prompt),'research',
            'same reaction without chat context retains the factual vote');
    }
    for my $prompt ('Pourquoi le ciel est bleu ?', 'Et toi ? vérifie tes sources', 'Latest version?', 'Really? https://example.org') {
        is(Mediabot::AI::MetaPolicy::intent_route(%args,prompt=>$prompt,recent_chat=>1),'research',
            'new topic or explicit evidence request retains research');
    }
    is(Mediabot::AI::MetaPolicy::intent_route(%args,prompt=>'Pourquoi ?',recent_chat=>1,mode=>'always'),
        'research','forced research still takes precedence');
}
# MB2169
{
    my @web=map {+{task_type=>'factual',needs_web=>1,external_fact=>'topic'}} 1..2;
    my $route=sub { Mediabot::AI::MetaPolicy::intent_route(drafts=>\@web,prompt=>shift,@_) };
    for my $prompt ('tu déconnes ?', 'tu te fous de moi ?', 'C’est une blague ?','Are you kidding me?') {
        is($route->($prompt,recent_chat=>1),'chat',"short social reaction");
        is($route->($prompt,recent_reply=>1),'research','factual challenge retains web votes');
    }
    for my $prompt ('plus court','fais plus court','Et en français ?', 'et en anglais ?', 'Shorter, please') {
        is($route->($prompt,recent_reply=>1),'task',"edit previous reply");
        is($route->($prompt),"research","no editing override without current context");
        is($route->($prompt,recent_chat=>1),'task','editing a joke is a task');
        is($route->($prompt,recent_reply=>1,mode=>'always'),'research','forced web preserved');
    }
    for my $prompt ('Tu déconnes ? Vérifie tes sources', 'plus court avec sources',
                    'Et en français ? https://example.org','C’est une blague ? Quelle version de Debian ?') {
        is($route->($prompt,recent_chat=>1,recent_reply=>1),'research','additional request retains research');
    }
}
# End MB2169
my $social=[map {{task_type=>'conversation',needs_web=>0}} 1..3];
for my $prompt ("t'as décidé d'être intelligent aujourd'hui ?", "Tu as décidé d’être drôle aujourd’hui ?",
                'tu bosses ou tu fais semblant ?', 'alors, heureux ?', 'tu dors ?', 'comment vas-tu aujourd’hui ?',
                'How are you today?', 'Are you awake today?') {
    is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,mode=>'auto',
        drafts=>[{task_type=>'factual',needs_web=>1}]),'chat',
        "direct banter stays conversational despite a web vote");
}
for my $prompt ("tu bosses ou tu fais semblant ? quelle est la météo aujourd'hui ?",
                'alors, heureux ? vérifie tes sources', 'How are you today? Latest Debian version?',
                'what happened today?', 'tu dors ? https://example.org') {
    is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,mode=>'auto',drafts=>$social),
        'research',"mixed or factual request keeps research");
}
is(Mediabot::AI::MetaPolicy::intent_route(prompt=>'How are you today?',mode=>'always'),
    'research','explicit always mode still wins over greetings');
for my $prompt ('salut, quelle est la météo ?', 'je prends un café, avec tes sources explique ses effets sur la santé',
                'vérifie les faits sur le site officiel', 'latest Debian version?', 'CVE-2026-12345',
                'quels médicaments pour dormir ?', 'https://example.org/article') {
    is(Mediabot::AI::MetaPolicy::intent_route(prompt=>$prompt,mode=>'auto',drafts=>$social,minimum=>2),
        'research','external facts and explicit sources cannot be vetoed by social votes');
}
is(Mediabot::AI::MetaPolicy::intent_route(prompt=>'je vais prendre un café',mode=>'auto',
    drafts=>[{task_type=>'conversation',needs_web=>0},{task_type=>'factual',needs_web=>1}],minimum=>2),
    'chat','mixed votes do not turn an anecdote into a query');
is(Mediabot::AI::MetaPolicy::intent_route(prompt=>'je vais prendre un café',mode=>'auto',drafts=>[$social->[0]],minimum=>2),
    'chat','personal anecdote stays local independent of vote count');
is(Mediabot::AI::MetaPolicy::intent_route(prompt=>'calcule 2+2',mode=>'auto',
    drafts=>[{task_type=>'calculation',needs_web=>0}],minimum=>2),'task','calculation does not acquire sarcastic chat persona');
is(Mediabot::AI::MetaPolicy::intent_route(prompt=>'comment vas-tu ?',mode=>'always',drafts=>$social,minimum=>2),
    'research','explicit always-web operator setting remains authoritative');

{
    require Mediabot::AI::MetaKnowledge;
    { package MB2175IRC; sub nick {'TestBot'} }
    my $bot={irc=>bless({},'MB2175IRC')};
    my $plan=sub {Mediabot::AI::MetaKnowledge::plan($bot,shift)};
    for my $q ('expliqe moi MetaAI','Explique-moi MetaAI TestBot','Comment fonctionne ton MetaAI ?') {
        is($plan->($q)->{kind},'identity','local ensemble explained from configuration');
    }
    ok(!$plan->('Explique Meta AI de Facebook'),'external assistant remains distinct');
    my $pr=$plan->('Bah regarde la dernière PR TestBot');
    is($pr->{kind},'pr_reference','unidentified PR is a local clarification');
    like(Mediabot::AI::MetaKnowledge::answer(plan=>$pr,bot=>$bot,language=>'fr')->{text},qr/lien/,'ask for PR reference');
    ok(!$plan->('Regarde la dernière PR #42'),'specific PR is not intercepted');
    my $votes=[map {+{task_type=>'conversation',speech_act=>'reaction',needs_web=>0,external_fact=>''}} 1..3];
    my $route=sub {Mediabot::AI::MetaPolicy::intent_route(prompt=>shift,drafts=>$votes,recent_chat=>1,@_)};
    for my $q ('Tu te trompes, cherche dans le roman','Tu te trompes, elle parle de cet auteur',
        'Tu te trompes, c’était en 1972','Et qui ne venait jamais au bal ?',
        'Qui joue du piano par rapport à ce qu’on a déjà dit ?') {
        is($route->($q),'research','factual follow-up survives unanimous social votes');
    }
    is($route->('Tu te trompes, je plaisante'),'chat','feedback alone remains social');
    is($route->('Et qui venait pas ici ?'),'chat','room question stays local');
    my $client=MB818ChatClient->new;
    my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
        web_start=>sub {fail('unresolved fragment must not reach public search');0});
    my $q='Et qui ne venait jamais au bal ?';
    my @done;
    $engine->submit(prompt=>$q,messages=>[{role=>'user',content=>$q}],language=>'fr',on_done=>sub {push @done,shift});
    for my $i (0..2) {
        $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({%{$votes->[$i]},answer=>'Guess',query=>''})});
    }
    is(scalar @done,1,'one clarification sent');
    like($done[0]{answer},qr/quel titre/,'request the missing referent instead of guessing');
    ok(!$done[0]{web_attempted},'no generic web search');
}
{
    my $first='Maintenant TestBot dans la chanson française qui est un voyageur des dunes ?';
    my $pair='Et qui chantait avec elle ?';
    my $run=sub {
        my ($question,@prior)=@_;
        my $client=MB818ChatClient->new;
        my (@web,@done,@messages,$reply);
        for my $q (@prior) {
            push @messages,{role=>'user',content=>$q},{role=>'assistant',content=>'A different recording'};
        }
        push @messages,{role=>'user',content=>"speaker1 (Reader): $question"};
        my $engine=Mediabot::AI::MetaChat->new(client=>$client,conf=>$conf,settings=>$cfg,
            web_start=>sub {push @web,$_[2];$reply=$_[1];1});
        $engine->submit(prompt=>$question,language=>'fr',messages=>\@messages,bot_nick=>'TestBot',
            recent_reply=>1,on_done=>sub {push @done,shift});
        for my $i (0..2) {
            $client->{calls}[$i]{done}->({ok=>1,answer=>encode_json({
                answer=>'A guess',task_type=>'conversation',speech_act=>'reaction',
                needs_web=>0,external_fact=>'',query=>'Different recording'})});
        }
        return (\@web,\@done,$reply,$client);
    };
    my $start="speaker1 (Reader): $first";
    for my $q ($pair,'Et qui chantait avec elle TestBot ?','Sur cette chanson particulière','Et en quelle année ?') {
        my ($web)=$run->($q,$start,"speaker1 (Reader): $pair");
        is(scalar @$web,1,'one work-specific search despite social votes');
        for my $field (qw(query alternate_query)) {
            like($web->[0]{$field},qr/voyageur des dunes/,'retain the original clue');
            unlike($web->[0]{$field},qr/TestBot|Reader|speaker|different|maintenant/i,'no labels, bot, guess or previous sentence');
        }
        like($web->[0]{query},$q =~ /année/ ? qr/année/ : qr/duo/,'look up the requested detail');
    }
    for my $prior (["speaker2 (Other): $first"],[$start,'speaker1 (Reader): Another topic'],
                   ['speaker1 (Reader): Qui chante mon secret ?'],['speaker1 (Reader): Bonjour']) {
        my ($web,$done)=$run->($pair,@$prior);
        is(scalar @$web,0,'never borrow another topic or speaker');
        like($done->[0]{answer},qr/titre/,'ask for missing song');
    }
    {
        my ($web,$done,$reply,$client)=$run->($pair,$start);
        $reply->({ok=>0});
        my $fallback=$client->{calls}[3];
        like($fallback->{request}{system},qr/voyageur des dunes/,'native fallback keeps the work');
        $fallback->{done}->({ok=>1,answer=>'Wrong answer',sources=>[
            {url=>'https://example.org/another',title=>'Different recording'}]});
        unlike($done->[0]{answer},qr/Wrong answer/,'unrelated native result withheld');
        is_deeply($done->[0]{sources},[],'unrelated native citations withheld');
    }
    {
        my ($web,$done,$reply,$client)=$run->($pair,$start);
        $reply->({ok=>1,sources=>[{id=>1,url=>'https://example.org/duo',title=>'Voyageur des dunes',
            text=>'The credits for this recording list two performers in a duet.',kind=>'page_excerpt'}]});
        my $system=$client->{calls}[3]{request}{system};
        like($system,qr/Voyageur des dunes/,'relevant source survives synthesis');
        unlike($system,qr/Different recording/,'misleading draft query removed from synthesis');
    }
    my ($web)=$run->($pair,'speaker1: Qui chante « La pendule rouge » ?');
    my $selected=Mediabot::AI::MetaEvidence::select_sources([
        {url=>'https://example.org/a',title=>'Un autre duo',text=>'La même artiste a enregistré plusieurs autres duos très populaires.'},
        {url=>'https://example.org/b',title=>'La pendule rouge',text=>'Crédits et interprètes de cette chanson enregistrée en duo.'}
    ],$web->[0]);
    is_deeply([map {$_->{url}} @$selected],['https://example.org/b'],'a different duet cannot supply the evidence');
}
{
    my $clean=\&Mediabot::AI::MetaReply::clean_answer;
    is($clean->(q{Voici \"L’orage\", puis \"Le soleil\".}),q{Voici "L’orage", puis "Le soleil".},'paired prose quotes');
    for my $s (q{C:\new\test},q{echo \"x\" > result},q{my $x = \"quoted\";},q{unpaired \"quote},q{JSON {"a":"\"b\""}}) {
        is($clean->($s),$s,'preserve paths, code and unmatched escapes');
    }
    my $suggestion='Tu viens de faire sauter le compteur de compliments.';
    is(Mediabot::AI::MetaChat::_fresh_chat_draft({prompt=>'Tu es adorable !',messages=>[]},
        'Je rougirais si j’avais un visage !',[{task_type=>'conversation',answer=>$suggestion}]),
        $suggestion,'prefer a specific callback to a stock bot disclaimer');
}
1;
