use strict;
use warnings;
use utf8;
use Mediabot::AI::ConversationRuntimeState;
use Mediabot::AI::MetaRuntime ();
use Mediabot::AI::ConversationDryRun;
use Mediabot::AI::ConversationObserver;
use Mediabot::AI::ConversationEmission;
use Mediabot::AI::ConversationSender;
use Mediabot::Spark::Identity ();

{
    package MB732Runtime::Executor;
    sub new { bless { calls=>[], pending=>[] },shift }
    sub submit_dryrun {
        my($self,%args)=@_;push @{$self->{calls}},\%args;push @{$self->{pending}},$args{on_done};return 1;
    }
    sub complete {
        my($self)=@_;my $cb=shift @{$self->{pending}};
        $cb->({ok=>1,action=>'reply',reason=>'model_reply',text=>'A plan with a very optimistic relationship to reality.',provider=>'openai'}) if $cb;
    }
    package MB732Runtime::Conf;
    sub new { bless { 'main.WIT_SEND_ARMED'=>1,'main.MAIN_PROG_CMD_CHAR'=>'!' },shift }
    sub get { $_[0]{$_[1]} }
    sub get_int { $_[0]{$_[1]} // 0 }
    package MB732Runtime::Logger;
    sub new { bless { lines=>[] },shift }
    sub log { push @{$_[0]{lines}},$_[2] }
    package MB732Runtime::IRC;
    sub new { bless {},shift }
    sub nick { 'Bot' }
    package MB732Runtime::SparkState;
    sub snapshot { return { event_active=>1 } }
}

return sub {
    my($a)=@_;
    my $main=do { open my $fh,'<:encoding(UTF-8)','mediabot.pl' or die $!;local $/;<$fh> };
    my $helpers='';
    for my $name (qw(_spark_game_active _spark_delivery_state _spark_action_arm_enabled _conversation_busy _wit_send_transport _wit_sync_sender_arm)) {
        my($source)=$main =~ /(sub \Q$name\E \{.*?\n\})/s;
        die "Missing runtime helper $name" unless defined $source;
        $helpers.=$source."\n";
    }
    my $ok=eval 'package MB732Runtime; use strict; use warnings; '.$helpers.' 1;';
    die $@ unless $ok;
    my($block)=$main =~ /(my \$spark_reads = .*?\# mb700-G: \+Wit.*?)(?=\n\s*my \(\$sCommand,\@tArgs\))/s;
    die 'Missing shared runtime block' unless defined $block;
    my $seen;
    my $hailo_timeouts = {catalogue_timeout=>1};
    local *MB732Runtime::_spark_observe_public_line = sub {
        $seen = $_[6];
        die 'missing synchronous timeout' unless $seen->{catalogue_timeout};
        $hailo_timeouts->{membership_timeout} = 1;
        die 'late callback changed Spark' if $seen->{membership_timeout};
        delete $hailo_timeouts->{membership_timeout};
        return 0;
    };
    my $hook=eval 'package MB732Runtime; sub { my($mediabot,$self,$where,$who,$line,$from_conversation_bot,$followup_window,$message)=@_;'.$block.' }';
    die $@ unless $hook;

    no warnings 'redefine';
    local *Mediabot::Helpers::chanset_enabled=sub {
        my ($bot,$channel,$flag) = @_;
        push @{$bot->{checks}}, $flag;
        $bot->{wit_runtime_state}->mark_left($channel) if delete $bot->{leave_during_check};
        return 0 if ($bot->{late_revoke} // '') eq $flag && ++$bot->{visits} == 2;
        die "lookup failed" if ($bot->{fail_flag} // '') eq $flag;
        return $bot->{flags}{$flag} || 0;
    };
    local *Mediabot::Helpers::wit_quip_enabled=sub {
        my ($bot,$channel,$scope)=@_;
        die 'missing Spark scope' unless $seen && $scope && $scope == $seen && $scope->{stop_on_chanset_timeout};
        undef $seen;
        return map { Mediabot::Helpers::chanset_enabled($bot,$channel,$_) } qw(Wit Quip);
    };
    local *Mediabot::Helpers::channel_lang=sub {
        die 'missing language timeout context' unless $_[2] && $_[2]{catalogue_timeout};
        return 'en';
    };
    local *Mediabot::Helpers::botPrivmsg=sub {
        my($bot,$channel,$text,$options)=@_;
        push @{$bot->{wire}},[$channel,$text,$options];return 1;
    };
    my $unicode_bot={wire=>[]};
    $a->is(MB732Runtime::_wit_send_transport($unicode_bot,'#test','é' x 200),1,'mb732: 400-byte Unicode reply fits one wire message');
    $a->is(MB732Runtime::_wit_send_transport($unicode_bot,'#test','é' x 201),0,'mb732: longer Unicode reply cannot split into a second message');
    $a->is(MB732Runtime::_wit_send_transport($unicode_bot,'#test','🦉' x 101),0,'mb732: emoji-heavy reply obeys byte limit too');
    $a->is(scalar @{$unicode_bot->{wire}},1,'mb732: oversized replies never reach the shared helper');
    for my $mode (qw(wit quip mixed)) {
        for my $scenario (qw(deliver addressed implicit revoke disarm rejoin leave disconnect shutdown expired leave_during_check failure revoke_wit late_revoke)) {
            next if $scenario eq 'revoke_wit' && $mode ne 'mixed';
            my $clock=1000;
            my $executor=MB732Runtime::Executor->new;
            my $bot={ flags=>{Wit=>$mode ne 'quip',Quip=>$mode ne 'wit'},
                conf=>MB732Runtime::Conf->new,logger=>MB732Runtime::Logger->new,wire=>[],
                wit_runtime_state=>Mediabot::AI::ConversationRuntimeState->new,
                wit_dryrun=>Mediabot::AI::ConversationDryRun->new(executor=>$executor,clock=>sub{$clock}) };
            $bot->{wit_runtime_state}->mark_connected;
            $bot->{wit_runtime_state}->mark_joined('#test');
            my $irc=MB732Runtime::IRC->new;
            $hook->($bot,$irc,'#test','Alice','My plan cannot fail.',0);$clock++;
            $hook->($bot,$irc,'#test','Bob','Like the last three?',0);$clock++;
            $hook->($bot,$irc,'#test','Alice','This one has a spreadsheet.',0);
            $a->is(scalar @{$executor->{calls}},1,"mb732: actual $mode hook submits once ($scenario)");
            $bot->{flags}{$mode eq 'wit'?'Wit':'Quip'}=0 if $scenario eq 'revoke';
            $bot->{conf}{'main.WIT_SEND_ARMED'}=0 if $scenario eq 'disarm';
            if($scenario eq 'rejoin') {
                $bot->{wit_runtime_state}->mark_left('#test');$bot->{wit_runtime_state}->mark_joined('#test');
            }
            $bot->{wit_runtime_state}->mark_left('#test') if $scenario eq 'leave';
            $bot->{wit_runtime_state}->mark_disconnected if $scenario eq 'disconnect';
            $bot->{wit_runtime_state}->mark_shutdown if $scenario eq 'shutdown';
            if ($scenario eq 'addressed') {
                $hook->($bot,$irc,'#TEST','Bob','What do you think, Bot?',0);
                $a->is(scalar @{$executor->{calls}},1,'a direct mention never starts a second request');
            }
            if ($scenario eq 'implicit') {
                local *Mediabot::AI::MetaRuntime::handle_followup=sub {1};
                $hook->($bot,$irc,'#TEST','Alice','And who sang with her?',0,{depth=>0},undef);
                $a->is(scalar @{$executor->{calls}},1,'implicit follow-up blocks a second ambient request');
            }
            $clock += 31 if $scenario eq 'expired';
            $bot->{leave_during_check} = 1 if $scenario eq 'leave_during_check';
            $bot->{checks} = [];
            $bot->{late_revoke} = $mode eq 'wit' ? 'Wit' : 'Quip' if $scenario eq 'late_revoke';
            $bot->{flags}{Wit} = 0 if $scenario eq 'revoke_wit';
            $bot->{fail_flag} = $mode eq 'quip' ? 'Quip' : 'Wit' if $scenario eq 'failure';
            $executor->complete;
            my $checks = join(',', @{$bot->{checks}});
            my $required = $mode eq 'quip' ? 'Quip'
                : $mode eq 'mixed' && $scenario !~ /^(failure|revoke_wit)$/ ? 'Wit,Quip' : 'Wit';
            my $expected = $scenario =~ /^(deliver|late_revoke)$/ ? "$required,$required" : $required;
            $expected = '' if $scenario =~ /^(rejoin|leave|disconnect|shutdown|expired|addressed|implicit)$/;
            $a->is($checks, $expected, "only required late checks for $mode ($scenario)");
            $a->is(scalar @{$bot->{wire}},$scenario eq 'deliver'?1:0,"mb732: actual $mode hook respects $scenario");
            if($scenario eq 'deliver') {
                $a->ok($bot->{wire}[0][2]{no_defer},'mb732: shared transport requests immediate-only delivery');
            }
        }
    }

    # MB2173: a brief laugh may keep the opening alive; serious turns close it.
    for my $mode (qw(wit quip mixed)) {
        for my $case (['mdr !',1,5],['😂',1],['LOL',0,6],['haha',0,4,'mdr'],
                      ['mdr mais stop les vannes',0],['Stop les vannes.',0],
                      ['Je viens de perdre mon père.',0],['I need urgent help.',0]) {
            my ($text,$expected,$age,$second)=@$case;
            my $clock=2000;
            my $ex=MB732Runtime::Executor->new;
            my $state=Mediabot::AI::ConversationRuntimeState->new;
            $state->mark_connected;
            $state->mark_joined('#test');
            my $bot={flags=>{Wit=>$mode ne 'quip',Quip=>$mode ne 'wit'},
                conf=>MB732Runtime::Conf->new,logger=>MB732Runtime::Logger->new,wire=>[],
                wit_runtime_state=>$state,wit_dryrun=>Mediabot::AI::ConversationDryRun->new(
                    executor=>$ex,runtime_state=>$state,clock=>sub{$clock})};
            my $irc=MB732Runtime::IRC->new;
            for my $pair (['Alice','A confident claim.'],['Bob','A skeptical reply.'],['Alice','Some cheerful banter.']) {
                $hook->($bot,$irc,'#test',@$pair,0);$clock++;
            }
            $hook->($bot,$irc,'#TEST','Bob',$text,0);
            $hook->($bot,$irc,'#test','Alice',$second,0) if defined $second;
            $clock=($mode eq 'wit' ? 2000 : 2002)+$age if defined $age;
            $ex->complete;
            $a->is(scalar @{$ex->{calls}},1,"$mode keeps one request");
            $a->is(scalar @{$bot->{wire}},$expected,"$mode expected $expected after reaction");
        }
    }

    {
        my $clock=1000;
        my $ex=MB732Runtime::Executor->new;
        my $state=Mediabot::AI::ConversationRuntimeState->new;
        $state->mark_connected;
        $state->update_isupport('CASEMAPPING=rfc1459');
        my $rt=Mediabot::AI::ConversationDryRun->new(
            executor=>$ex,runtime_state=>$state,clock=>sub{$clock});
        my @seen;
        my $line=sub {
            my ($room,$text,%extra)=@_;
            $rt->handle_public_line(channel=>$room,message=>$text,nick=>'Alice',bot_nick=>'Bot',
                enabled=>1,command_char=>'!',room_generation=>1,%extra,
                on_observation=>sub { push @seen,$_[0]{reason} }, on_result=>sub {});
        };
        $line->('#[a]',"Je suis en \x02deuil\x02.");
        $line->('#{a}','Sensitive follow-up.');
        $clock+=29;
        $line->('#{a}','Still private.');
        $a->is(scalar @{$ex->{calls}},0,'serious turn and pause never start a request');
        $a->is(scalar @{$rt->{room}->snapshot('#[a]')->{context}},0,'do not retain paused text');
        $line->('#other','A different conversation.');
        $a->is(scalar @{$ex->{calls}},1,'another room remains available');
        $clock++;
        $line->('#{a}','Back to the party.');
        $a->is(scalar @{$ex->{calls}},2,'Wit resumes at 30 seconds through channel alias');
        $line->('#laugh','mdr') for 1..20;
        $a->is(scalar @{$ex->{calls}},2,'laughter alone cannot start a request');
        $a->is($seen[-1],'flood_suppression','laughs still count towards flood control');
        $line->('#reset','No more jokes.');
        $line->('#reset','Another conversation.',room_generation=>2);
        $a->is(scalar @{$ex->{calls}},3,'new membership forgets the old pause');
        $line->('#command','!echo stop les vannes');
        $line->('#command','Ordinary conversation.');
        $a->is(scalar @{$ex->{calls}},4,'command payload cannot silence the room');
        $line->('#direct','Bot, arrête les vannes',addressed=>1,from_bot=>1);
        $line->('#direct','Another remark.');
        $a->is(scalar @{$ex->{calls}},4,'a human can ask the bot directly for quiet');
        $line->('#relay','Stop les vannes',from_bot=>1);
        $line->('#relay','A new remark.');
        $a->is(scalar @{$ex->{calls}},5,'automated messages cannot start a pause');
        $ex->complete for 1..5;
    }

    # MB2170: exercise both sides of provider submission through public ingress.
    for my $mode (qw(wit quip mixed)) {
        for my $case (qw(pending late other released)) {
            my $clock=2000;
            my $ex=MB732Runtime::Executor->new;
            my $state=Mediabot::AI::ConversationRuntimeState->new;
            $state->mark_connected;
            $state->update_isupport('CASEMAPPING=rfc1459');
            $state->mark_joined('#[bot]');
            my $bot={flags=>{Wit=>$mode ne 'quip',Quip=>$mode ne 'wit'},
                conf=>MB732Runtime::Conf->new,logger=>MB732Runtime::Logger->new,wire=>[],
                wit_runtime_state=>$state,wit_dryrun=>Mediabot::AI::ConversationDryRun->new(
                    executor=>$ex,runtime_state=>$state,clock=>sub{$clock})};
            my $meta=$bot->{_meta_ai_runtime}=Mediabot::AI::MetaRuntime->new(bot=>$bot);
            my $key=$case eq 'other' ? '#other' : "rfc1459\0#{bot}";
            $meta->{jobs}{$key}={kind=>'conversation'} unless $case eq 'late';
            my $irc=MB732Runtime::IRC->new;
            for my $pair (['Alice','A confident claim.'],['Bob','A skeptical reply.'],['Alice','Some cheerful banter.']) {
                $hook->($bot,$irc,'#[Bot]',@$pair,0);$clock++;
            }
            $a->is(scalar @{$ex->{calls}},$case =~ /^(pending|released)$/ ? 0:1,"$mode submission $case");
            $meta->{jobs}{$key}=1 if $case eq 'late';
            if ($case eq 'released') {
                delete $meta->{jobs}{$key};
                $hook->($bot,$irc,'#[Bot]','Bob','That went surprisingly well.',0);
            }
            $bot->{checks}=[];
            $ex->complete;
            $a->is(scalar @{$bot->{wire}},$case =~ /^(pending|late)$/ ? 0:1,"$mode delivery $case");
            $a->is(scalar @{$bot->{checks}},0,"$mode skips late SQL") if $case eq 'late';
            delete $bot->{_meta_ai_runtime};
        }
    }

    {
        require Mediabot::Hailo;
        my $state=Mediabot::AI::ConversationRuntimeState->new;
        $state->mark_connected;
        $state->mark_joined('#room');
        my $bot={flags=>{Spark=>1},conf=>MB732Runtime::Conf->new,
            wit_runtime_state=>$state,spark_orchestrator=>bless({},'MB732Runtime::Pressure')};
        local *MB732Runtime::Pressure::delivery_pressure=sub { +{} };
        local *MB732Runtime::Pressure::flood_suppressed=sub { 0 };
        my $meta=$bot->{_meta_ai_runtime}=Mediabot::AI::MetaRuntime->new(bot=>$bot);
        my @pending;
        local *Mediabot::Hailo::hailo_post_edit_runtime=sub { bless {},'MB732Runtime::PostEdit' };
        local *Mediabot::Hailo::_hailo_conf_bool=sub { 1 };
        local *Mediabot::Hailo::_hailo_command_prefixes=sub { ['!'] };
        local *Mediabot::Helpers::channel_lang=sub { 'en' };
        local *Mediabot::Hailo::hailo_channel_policy=sub { +{master=>1,chatter=>1,respond=>1} };
        local *MB732Runtime::PostEdit::submit=sub {
            my ($self,%args)=@_;
            push @pending,$args{state_cb};
            return {accepted=>1};
        };
        my $submit=sub { Mediabot::Hailo::hailo_submit_candidate($bot,channel=>'#Room',
            trigger=>'A cheerful line',candidate=>'A cheerful answer',mode=>shift) };
        $a->ok($submit->('chatter'),'idle room accepts Hailo chatter');
        $meta->{jobs}{'#room'}=1;
        $a->ok(!$pending[0]->()->{enabled},'late Hailo chatter yields');
        $a->ok(!$submit->('chatter'),'busy room declines spontaneous Hailo work');
        $a->ok($submit->('mention') && $pending[1]->()->{enabled},'explicit Hailo reply remains eligible');
        for my $ch ('#Room','#other') {
            my $gate=MB732Runtime::_spark_delivery_state($bot,$ch);
            $a->is($gate->{$_},$ch eq '#Room'?1:0,"$ch Spark $_") for qw(bot_pressure action_bot_pressure);
        }
        delete $bot->{_meta_ai_runtime};
    }

    # MB2168: a direct turn takes priority only in the same logical room.
    for my $case (['ascii','#{bot}','Hello Bot!',1],
                  ['rfc1459','#{bot}','Hello Bot!',0],
                  ['ascii','#[bot]','Indeed, it has two tabs.',1]) {
        my ($map,$channel,$text,$sent)=@$case;
        my $clock=1000;
        my $state=Mediabot::AI::ConversationRuntimeState->new;
        $state->mark_connected;
        $state->update_isupport("CASEMAPPING=$map");
        $state->mark_joined('#[bot]');
        my $executor=MB732Runtime::Executor->new;
        my $runtime=Mediabot::AI::ConversationDryRun->new(
            executor=>$executor,clock=>sub{$clock},runtime_state=>$state);
        my $bot={flags=>{Wit=>1},conf=>MB732Runtime::Conf->new,
            logger=>MB732Runtime::Logger->new,wire=>[],
            wit_runtime_state=>$state,wit_dryrun=>$runtime};
        my $irc=MB732Runtime::IRC->new;
        $hook->($bot,$irc,'#[bot]','Alice','My plan cannot fail.',0);
        $clock++;
        $hook->($bot,$irc,$channel,'Bob',$text,0);
        $a->is($runtime->channel_inflight('#[bot]'),1,'keep the slot until completion');
        $clock+=29;
        $executor->complete;
        $a->is(scalar @{$bot->{wire}},$sent,"$map at 30 seconds with $text");
        $a->is($runtime->channel_inflight('#[bot]'),0,'release the provider slot');
    }

    # MB1913: run both spellings through the real public-line hook.
    for my $mapping (qw(ascii strict-rfc1459 rfc1459)) {
        my $clock = 1000;
        my $irc = MB732Runtime::IRC->new;
        my $bot = { flags=>{Wit=>1}, conf=>MB732Runtime::Conf->new,
            logger=>MB732Runtime::Logger->new, wire=>[],
            wit_runtime_state=>Mediabot::AI::ConversationRuntimeState->new };
        $bot->{wit_runtime_state}->mark_connected;
        $bot->{wit_runtime_state}->update_isupport("CASEMAPPING=$mapping");
        for my $channel ('#[Bot]', '#{bot}') {
            my $executor = MB732Runtime::Executor->new;
            $bot->{wit_dryrun} = Mediabot::AI::ConversationDryRun->new(
                executor=>$executor, clock=>sub { $clock });
            $bot->{wit_runtime_state}->mark_joined($channel);
            $hook->($bot,$irc,$channel,'Alice','My plan cannot fail.',0); $clock++;
            $hook->($bot,$irc,$channel,'Bob','Like the last three?',0); $clock++;
            $hook->($bot,$irc,$channel,'Alice','This one has a spreadsheet.',0);
            $a->is(scalar @{$executor->{calls}},1,"$mapping candidate for $channel");
            $executor->complete;
        }
        $a->is(scalar @{$bot->{wire}}, $mapping eq 'ascii' ? 2 : 1,
            "$mapping uses the advertised channel equivalence at delivery");
        $a->is($bot->{wire}[0][0], '#[Bot]', 'wire keeps original spelling');
    }

    for my $busy (qw(game spark flood_queue)) {
        my $clock=2000;my $ex=MB732Runtime::Executor->new;
        my $bot={ flags=>{Quip=>1,Wit=>1},conf=>MB732Runtime::Conf->new,
            logger=>MB732Runtime::Logger->new,wire=>[],
            wit_runtime_state=>Mediabot::AI::ConversationRuntimeState->new,
            wit_dryrun=>Mediabot::AI::ConversationDryRun->new(executor=>$ex,clock=>sub{$clock}) };
        $bot->{wit_runtime_state}->mark_connected;$bot->{wit_runtime_state}->mark_joined('#test');
        my $irc=MB732Runtime::IRC->new;
        for my $pair (['Alice','A confident claim.'],['Bob','A skeptical reply.'],['Alice','Some cheerful banter.']) {
            $hook->($bot,$irc,'#test',@$pair,0);$clock++;
        }
        $bot->{_trivia}{'#test'}{active}=1 if $busy eq 'game';
        $bot->{spark_state}=bless {},'MB732Runtime::SparkState' if $busy eq 'spark';
        $bot->{_flood_outq}{'#test'}{items}=[['privmsg','queued']] if $busy eq 'flood_queue';
        $bot->{checks} = [];
        $ex->complete;
        $a->is(scalar @{$bot->{checks}},0,"no switch lookups during $busy");
        $a->is(scalar @{$bot->{wire}},0,"mb732: late $busy state blocks combined reply");
    }
    my $off={ flags=>{},logger=>MB732Runtime::Logger->new };
    $hook->($off,MB732Runtime::IRC->new,'#test','Alice','No opt-in.',0);
    $a->ok(!exists $off->{wit_dryrun},'mb732: no flags means no provider runtime creation');

    # Use the real sender module rather than copying one subroutine without
    # its private dependencies. Only policy and queue boundaries are mocked.
    require Mediabot::IRC::Sender;
    require Mediabot::IRC::TextBudget;
    local *Mediabot::IRC::Sender::_is_irc_channel_target=sub { $_[0] =~ /^#/ };
    local *Mediabot::IRC::Sender::_sanitize_irc_text=\&Mediabot::IRC::TextBudget::_sanitize_irc_text;
    local *Mediabot::IRC::Sender::_split_text_for_irc=\&Mediabot::IRC::TextBudget::_split_text_for_irc;
    local *Mediabot::IRC::Sender::getIdChansetList=sub { $_[1] eq 'AntiFlood'?1:undef };
    local *Mediabot::IRC::Sender::getIdChannelSet=sub { 1 };
    local *Mediabot::IRC::Sender::checkAntiFlood=sub { 1 };
    local *Mediabot::IRC::Sender::_defer_flooded_send=sub { $_[0]{queued}++;1 };
    my $transport_bot={logger=>MB732Runtime::Logger->new,queued=>0};
    $a->is(Mediabot::IRC::Sender::botPrivmsg($transport_bot,'#test','A stale quip.',{no_defer=>1}),0,'mb732: real helper drops a contextual reply under antiflood');
    $a->is($transport_bot->{queued},0,'mb732: dropped conversational reply cannot reappear in the deferred queue');
    $a->is(Mediabot::IRC::Sender::botPrivmsg($transport_bot,'#test','An ordinary message.'),1,'mb732: ordinary callers retain queue acknowledgement');
    $a->is($transport_bot->{queued},1,'mb732: ordinary output still uses the existing queue');
};
