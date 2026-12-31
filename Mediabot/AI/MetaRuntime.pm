package Mediabot::AI::MetaRuntime;
use strict;
use warnings;
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::IRC::TextBudget qw(_utf8_text_bytes);
use Mediabot::IRC::CaseMapping qw(fold_irc);
use utf8;
use Scalar::Util qw(weaken);
use Unicode::Normalize qw(NFC NFD);
use Encode qw(encode);
use Digest::SHA qw(sha256_hex);
use File::Basename qw(dirname);
use File::Spec;
use JSON::PP ();
use Mediabot::Helpers ();
use Mediabot::AI qw(provider_configured);
use Mediabot::AI::Client;
use Mediabot::AI::IRCOutput qw(format_ai_reply);
use Mediabot::AI::Transport ();
use Mediabot::AI::MetaPolicy qw(settings clean safe_url intent_route is_acknowledgement);
use Mediabot::AI::MetaMemory;
use Mediabot::AI::MetaWeb;
use Mediabot::AI::MetaChat;
use Mediabot::AI::MetaReply qw(clean_answer format_meta_reply shorten_sources display_urls shorturl_ready source_label source_requires_shortening);
use Mediabot::AI::MetaKnowledge ();
use Mediabot::AI::MetaActivation qw(channel_key channel_policy policy_epoch);
use Mediabot::External::YouTube qw(_is_youtube_url youtube_preview_message);

sub new {
    my ($class,%args)=@_;
    return bless {bot=>$args{bot},clock=>$args{clock}||sub {time},
        jobs=>{},previews=>{},rate=>{},memories=>{},client_factory=>$args{client_factory},
        web_start=>$args{web_start},schedule_cb=>$args{schedule_cb},shorten_start=>$args{shorten_start}},$class;
}
# Keep only bounded decision summaries. No prompt, actor or provider text.
use constant LASTMA_LIMIT => 10;
my %turn_actions=map {$_=>1} qw(LISTEN NARRATE MUSIC REPLY REACT IGNORE FAILED EXPLAIN NEW LAST HISTORY REPORT VERIFY FEEDBACK UNCLEAR);
my %followup_refusals=map {$_=>1} qw(
    followup_expired followup_speaker followup_mention followup_channel
    followup_connection followup_policy followup_memory
);
sub _cancel_detail {
    my ($stage,$cause)=@_;
    return '' unless ($stage//'') =~ /\A(?:turn|answer|sources|delivery)\z/
        && ($cause//'') =~ /\A(?:interrupted|detached|stale|expired)\z/;
    return " | stage=$stage | cause=$cause";
}
sub _remember_route {
    my ($self,$channel,$route,$status,$result,$action,%context)=@_;
    $channel='?' unless defined($channel) && $channel =~ /\A[#&!+][^\s\p{C},:]{1,63}\z/;
    $route='unknown' unless defined($route) && $route =~ /\A(?:chat|task|research|local|youtube|sources|turn|gate)\z/;
    my $refused=$route eq 'gate' && defined($status)
        && ($followup_refusals{$status} || $status eq 'followup_pilot');
    $status='failed' unless $refused || defined($status) && $status =~ /\A(?:
        pending|ok|degraded|selected|ignored|failed|cancelled|channel_busy|global_busy
        |channel_rate|global_rate|daily_limit|memory|not_enough_providers
        |all_providers_failed|web_disabled_for_current_question|web_unavailable
        |web_synthesis_failed|web_missing_citations|unsupported_web_answer
        |web_missing_evidence|web_evidence_mismatch|synthesis_failed
    )\z/x;
    my $web=$result && $result->{web_used} ? 'used'
        : $result && $result->{web_attempted} ? 'attempted' : 'no';
    my @utc=gmtime($self->{clock}->());
    my $prefix=sprintf('MetaAI %02d:%02d:%02d UTC %s | %s | web=%s | ',
        @utc[2,1,0],$channel,$route,$web);
    my $suffix=defined($action) && !ref($action) && $turn_actions{$action} ? " | turn=$action" : '';
    my $memory=$status eq 'followup_memory' ? $context{cause} : $context{memory};
    if (($memory//'') =~ /\A(?:stale|expired|error)\z/) {
        $suffix=" | cause=$memory" if $status eq 'followup_memory';
        $suffix=" | memory=$memory".$suffix if $status eq 'cancelled';
    }
    $suffix=_cancel_detail(@context{qw(stage cause)}).$suffix if $status eq 'cancelled';
    $suffix=' | next=reopened'.$suffix if ($context{next}//'') eq 'reopened';
    my $history=$self->{lastma} ||= [];
    unshift @$history,$prefix.$status.$suffix;
    pop @$history if @$history>LASTMA_LIMIT;
    return unless $status eq 'pending';

    # The scalar follows this decision across unshift. Once evicted, a late
    # completion can only update the detached scalar, never a newer entry.
    my $entry=\$history->[0];
    my $success=$result && $result->{degraded} ? 'degraded' : 'ok';
    return sub {
        my ($reason,$accepted,$next,$aborted)=@_;
        my $outcome=$success;
        if (defined $reason) {
            $outcome=!ref($reason) && $reason =~ /\A(?:
                send_refused|send_error|context_error|stale_context|timer_failed
                |empty|empty_answer|source_format_failed
            )\z/x ? $reason : 'failed';
        }
        # Number of lines accepted locally, not server acknowledgements.
        # Snapshot at delivery. Later messages can consume the window.
        my $window=!defined($reason) && ($next//'') =~ /\A(?:60s|120s|limit|no_invite|capacity|connection|memory|interrupted|identity|error)\z/
            ? " | next=$next" : '';
        # A restored window keeps its original deadline. No delivery retry.
        $window=' | next=reopened' if $outcome eq 'send_refused' && $accepted==0
            && ($next//'') eq 'reopened';
        my $detail=$outcome eq 'stale_context' ? _cancel_detail('delivery',$aborted) : '';
        $$entry=$prefix.$outcome." | accepted=$accepted".$detail.$window.$suffix;
    };
}

sub lastma_ctx {
    my ($ctx)=@_;
    return unless $ctx->require_level('Owner');
    my @args=@{$ctx->args};
    my $count=@args ? $args[0] : 1;
    return $ctx->deny('Usage: lastma [1-10]') if @args>1 || !defined($count)
        || ref($count) || $count !~ /\A(?:[1-9]|10)\z/;
    my $runtime=$ctx->bot->{_meta_ai_runtime};
    my $history=$runtime && $runtime->{lastma};
    return $ctx->reply_private('MetaAI: no recent decisions.') unless $history && @$history;
    $count=@$history if $count>@$history;
    $ctx->reply_private($_) for @$history[0..$count-1];
    return 1;
}

# Read the existing reservation without creating a runtime or querying SQL.
# Both local answers and provider replies own it through final delivery.
sub channel_inflight {
    my ($self,$channel)=@_;
    return exists $self->{jobs}{channel_key($self->{bot},$channel)} ? 1:0;
}

sub _signature {
    my ($self,$cfg)=@_;
    return sha256_hex(JSON::PP->new->canonical->utf8->encode($cfg));
}
sub _enabled {
    my ($self,$cfg,$channel)=@_;
    return channel_policy($self->{bot},$cfg,$channel)->{enabled} ? 1:0;
}
sub _identity {
    my ($bot,$message,$nick)=@_;
    my (undef,$ident,$host)=eval {$bot->getMessageNickIdentHost($message)};
    return undef unless defined($ident) && !ref($ident) && length($ident)
        && defined($host) && !ref($host) && length($host);
    return _actor_id($bot,$nick,$ident,$host);
}

sub _actor_id {
    my ($bot,$nick,$ident,$host)=@_;
    my $mapping=eval { $bot->{wit_runtime_state}->casemapping } // 'ascii';
    return join('!',fold_irc($nick,$mapping),$ident//'',$host//'');
}

my $NICK_TOKEN=qr/[\p{L}\p{N}_\-\[\]\\\x60^{}|~]+/;

sub _nick_mentions {
    my ($text,$live,$mapping)=@_;
    $text=fold_irc($text,$mapping);
    $text =~ s{https?://\S+}{ }g;
    my (%seen,@matches);
    while ($text =~ /([@#]?)($NICK_TOKEN)/g) {
        my ($marker,$token,$offset)=($1,$2,$-[0]);
        next unless exists $live->{$token} && $marker ne '#';
        if ($marker ne '@') {
            next if length($token)<3
                || $token =~ /\A(?:elle|lui|eux|moi|toi|est|les|des|que|qui|sur|oui|non|and|the|you)\z/;
            # A determiner can identify a common noun even if the room has a
            # nick with the same spelling: "un papillon", "the butterfly".
            my $before=substr($text,0,$offset);
            next if $before =~ /(?<![\p{L}\p{N}])(?:(?:un|une|du|des|le|la|les|the|a|an)\s+|l['’])\z/;
        }
        next if $seen{$token}++;
        push @matches,$live->{$token};
        last if @matches>=4;
    }
    return @matches;
}

sub _bare_pronoun_question {
    my ($prompt)=@_;
    return $prompt =~ /\A(?:(?:et|and|what about)\s+)?(?:lui|elle|eux|elles|him|her|them)\s*[?!.]*\z/i;
}

sub _room_context {
    my ($bot,$channel,$prompt,$messages)=@_;
    my @members=eval {$bot->gethChannelsNicksOnChan($channel)};
    my $mapping=eval {$bot->{wit_runtime_state}->casemapping} // 'ascii';
    my $own_nick=fold_irc(scalar(eval {$bot->{irc}->nick}),$mapping);
    my %live=map {fold_irc($_,$mapping)=>$_} grep {
        defined($_) && !ref($_) && length($_)<=40 && /\A$NICK_TOKEN\z/
            && fold_irc($_,$mapping) ne $own_nick
    } @members;

    my $bare=_bare_pronoun_question($prompt);
    my @matches=$bare ? () : _nick_mentions($prompt,\%live,$mapping);
    return (\@matches,0) if @matches;
    return ([],0) unless length($prompt)<=160 && ($bare
        || $prompt =~ /\A(?:(?:et|and)\s+)?(?:lui|elle|eux|elles|il|he|she|they|him|her|them)\b/i);

    # Memory supplies complete user/assistant pairs before the latest prompt.
    # Only bare pronouns can skip turns that carry no new subject.
    for (my $i=$#$messages-2;$i>=0;$i-=2) {
        my $previous=$messages->[$i]{content};
        return ([],0) unless $previous =~ s/\Aspeaker[0-9]+(?: \([^)]*\))?:\s*//;
        if (is_acknowledgement($previous) || _bare_pronoun_question($previous)) {
            return ([],0) unless $bare;
            next;
        }
        @matches=_nick_mentions($previous,\%live,$mapping);
        # Stop at a substantive turn, even if it has changed the subject.
        return ([],0) unless @matches && intent_route(prompt=>$previous,room_nicks=>\@matches) eq 'chat';
        return @matches==1 ? (\@matches,0) : ([],$bare);
    }
    return ([],$bare);
}

sub _memory {
    my ($self,$cfg)=@_;my $bot=$self->{bot};
    my $file=File::Spec->rel2abs($bot->{config_file}//'mediabot.conf');
    my $base=dirname($file);
    my $configured=$cfg->{state_file};
    my $path=length($configured) ? File::Spec->rel2abs($configured,$base)
        : File::Spec->catfile($base,'cache','meta-ai-'.substr(sha256_hex($file),0,16).'.json');
    my $key=join('\0',$path,$cfg->{memory_ttl},$cfg->{memory_turns});
    return $self->{memories}{$key}||=Mediabot::AI::MetaMemory->new(
        path=>$path,ttl=>$cfg->{memory_ttl},turns=>$cfg->{memory_turns},clock=>$self->{clock});
}
sub _scope {
    my ($self,$channel)=@_;
    my $bot=$self->{bot};
    return join("\0",File::Spec->rel2abs($bot->{config_file}//'mediabot.conf'),
        eval {$bot->{conf}->get('connection.CONN_SERVER_NETWORK')} // 'unknown',channel_key($bot,$channel));
}
# Only fixed diagnostic codes cross the logging boundary. Never pass the
# address, prompt, actor, query, URL or a raw exception to the logger.
sub _decision {
    my ($self,$code)=@_;
    my %allowed=map {$_=>1} qw(
        accepted_bare accepted_punctuated held_acknowledgement accepted_followup accepted_unaddressed disabled unavailable legacy_fallback
        held_fragment turn_joined turn_reopened turn_rate_limited
        invalid_prompt missing_identity missing_generation memory daily_limit
        channel_busy global_busy channel_rate global_rate not_enough_providers
        client_failed stale_context source_recall clarification local local_failed
        turn_cancel_interrupted turn_cancel_detached turn_cancel_stale
        answer_cancel_interrupted answer_cancel_detached answer_cancel_stale
        sources_cancel_interrupted sources_cancel_detached sources_cancel_stale
        empty_answer source_format_failed web_attempt chat_quorum chat_continuation uncited_ack fact_scope
    );
    return unless defined($code) && !ref($code)
        && ($allowed{$code} || $followup_refusals{$code} || ($code =~ /\Aturn_([a-z]+)\z/ && $turn_actions{uc $1}));
    eval {$self->{bot}{logger}->log(0,'META_AI decision='.$code)};
    return;
}
sub _notice {
    my ($self,$nick,$lang,$reason)=@_;
    my %text=(
        busy=>['Une réponse est déjà en cours ici. Réessaie après sa réception.','An answer is already in progress here. Please wait for it.'],
        rate=>['La limite des questions IA est atteinte. Réessaie dans une minute.','The AI question limit was reached. Please try again in a minute.'],
        daily_limit=>['Le budget quotidien des questions IA est atteint.','The daily AI question budget was reached.'],
        not_enough_providers=>['Le mode collectif nécessite au moins deux providers configurés.','Collective mode needs at least two configured providers.'],
        memory=>['La mémoire de conversation est indisponible. La question n’a pas été envoyée.','Conversation memory is unavailable. The question was not sent.'],
        forgotten=>['Tes échanges avec le bot ont été effacés de ce canal.','Your exchanges with the bot were removed from this channel.'],
        web=>['Le web me fait faux bond. Tu as un lien à vérifier ?','I could not verify the information needed on the web. Please try again later.'],
        failed=>['Je n’ai pas obtenu de réponse exploitable. Réessaie un peu plus tard.','I could not obtain a usable answer. Please try again later.'],
    );
    $self->_decision($reason) if $reason eq 'memory' || $reason eq 'daily_limit' || $reason eq 'not_enough_providers';
    my $pair=$text{$reason}||$text{failed};
    Mediabot::Helpers::botNotice($self->{bot},$nick,$pair->[$lang eq 'fr'?0:1]);
}
sub _alive {
    my ($self,$channel,$generation,$signature,$memory,$ticket,$expired)=@_;
    my $bot=$self->{bot};my $cfg=settings($bot->{conf});
    return 0 unless $self->_signature($cfg) eq $signature && $self->_enabled($cfg,$channel);
    return 0 unless ($ticket->{metaai_policy_epoch}//0)==policy_epoch($bot,$channel);
    my $current=eval {$bot->{wit_runtime_state}->capture_generation($channel)};
    return 0 unless defined($current) && $current==$generation;
    return eval {$memory->current($ticket,$expired)} ? 1:0;
}
# Build retained callbacks outside the pump's lexical scope. A nested closure
# can retain that outer activation (and its runtime) after $pump is cleared.
sub _emit_arm {
    my ($pump,$pending,$finished,$token)=@_;
    return sub {
        return if $$finished || $$pending!=$token;
        $$pending=0;
        $$pump->() if $$pump;
    };
}
sub _emit_expiry {
    my ($loop,$timer,$next)=@_;
    return sub {
        my $owned=$$timer;
        $$timer=undef;
        eval {$loop->remove($owned)} if $owned;
        $next->();
    };
}
sub _emit {
    my ($self,$channel,$chunks,$cfg,$alive,$complete,$sender,$kind)=@_;
    my ($index,$finished,$sequence,$pending)=(0,0,0,0);
    my (@sent,$pump);
    my $finish=sub {
        return if $finished++;
        $pending=0;
        $pump=undef;
        if (!defined($_[0])) {
            # Count local acceptances only. Never log text, targets or exceptions.
            my $type=defined($kind) && !ref($kind) && $kind =~ /\A(?:local|youtube|preview)\z/
                ? $kind : 'answer';
            my $prefix=$type eq 'local' ? 'META_AI local' : 'META_AI';
            my $reason=$_[1];
            eval {$self->{bot}{logger}->log(0,"[WARN] $prefix delivery_aborted type=$type reason=$reason accepted=$index")};
        }
        $complete->($_[0],$_[1],$index);
    };
    $pump=sub {
        return if $finished;
        unless (eval {$alive->()}) {
            $finish->(undef,ref($@) || length($@) ? 'context_error' : 'stale_context');
            return;
        }
        my $ok=eval {$sender ? $sender->($chunks->[$index])
            : Mediabot::Helpers::botPrivmsg($self->{bot},$channel,$chunks->[$index],{no_defer=>1})};
        unless ($ok) {
            $finish->(undef,ref($@) || length($@) ? 'send_error' : 'send_refused');
            return;
        }
        push @sent,$chunks->[$index++];
        if ($index>=@$chunks) {$finish->(join(' ',@sent));return}

        # Each arm may advance this delivery once. A retained callback from an
        # earlier arm cannot send a later line or complete a successor job.
        my $token=++$sequence;
        $pending=$token;
        my $next=_emit_arm(\$pump,\$pending,\$finished,$token);
        my ($loop,$timer);
        my $scheduled=eval {
            if ($self->{schedule_cb}) {
                $self->{schedule_cb}->($cfg->{pacing_us}/1_000_000,$next);
            }
            else {
                require IO::Async::Timer::Countdown;
                $loop=Mediabot::AI::Transport::usable_loop($self->{bot});
                die "MetaAI pacing loop unavailable\n" unless $loop;
                $timer=IO::Async::Timer::Countdown->new(delay=>$cfg->{pacing_us}/1_000_000,
                    on_expire=>_emit_expiry($loop,\$timer,$next));
                $loop->add($timer);
                $timer->start;
                1;
            }
        };
        unless ($scheduled) {
            if ($timer) {
                eval {$timer->stop};
                eval {$loop->remove($timer)} if $loop;
                $timer=undef;
            }
            # A scheduler may already have run this arm inline before failing.
            # Its successor, if any, owns the pending arm now.
            $finish->(undef,'timer_failed') if !$finished && $pending==$token;
        }
    };
    unless (@$chunks) {$finish->(undef,'empty');return}
    $pump->();
}
sub _render_source_line {
    my ($prefix,$entries,$label_bytes)=@_;
    return $prefix . join(' | ', map {
        my ($original,$link)=@$_;
        my $label=source_label($original,$label_bytes);
        # Reset the grey label before the space leading into the link.
        length($label) ? "\x0314$label\x0f $link" : $link;
    } @$entries);
}

sub _source_line {
    my ($sources,$lang,$urls,$displayed)=@_;
    my $prefix=$lang eq 'fr' ? 'Sources : ' : 'Sources: ';
    my (@entries,$line);
    $urls={} unless ref($urls) eq 'HASH';
    for my $source (@$sources) {
        next unless ref($source) eq 'HASH';my $url=safe_url($source->{url});next unless $url;
        # Use the same light blue and underline for a verified alias or the
        # original destination. Reset before separators and any next label.
        my $display=$urls->{$url}//$url;
        my @candidate=(@entries,[$url,"\x0312\x1f$display\x0f"]);
        my $rendered=_render_source_line($prefix,\@candidate);
        if (_utf8_text_bytes($rendered)>400) {
            my $links_only=_render_source_line($prefix,\@candidate,0);
            my $remaining=400-_utf8_text_bytes($links_only);
            next if $remaining<0;
            # Reserve five bytes per label for its colour, reset and space.
            my $label_bytes=int($remaining/@candidate)-5;
            $rendered=_render_source_line($prefix,\@candidate,$label_bytes);
        }
        $line=$rendered;
        @entries=@candidate;
        last if @entries>=2;
    }
    @$displayed=map {$_->[0]} @entries if $displayed;
    return $line;
}
sub _present_sources {
    my ($self,$sources,$done)=@_;my $finished=0;
    my $complete=sub {return if $finished++;$done->($_[0])};
    if ($self->{shorten_start}) {
        my $ok=eval {$self->{shorten_start}->($sources,$complete);1};
        $complete->({}) unless $ok;return;
    }
    unless (grep {ref($_) eq 'HASH' && source_requires_shortening($_->{url})} @$sources) {
        $complete->({});return;
    }
    unless (shorturl_ready($self->{bot})) {$complete->({});return}
    my $loop=Mediabot::AI::Transport::usable_loop($self->{bot});
    unless ($loop) {$complete->({});return}
    require Mediabot::AsyncWorker;
    my $worker=Mediabot::AsyncWorker->start(loop=>$loop,label=>'meta source presentation',
        timeout=>7,max_output=>16*1024,
        child=>sub {shorten_sources(bot=>$self->{bot},sources=>$sources)},
        on_done=>sub {
            my ($record)=@_;
            my $value=ref($record) eq 'HASH' && $record->{ok} && ref($record->{value}) eq 'HASH'?$record->{value}:{};
            if (ref($record) ne 'HASH' || !$record->{ok}) {
                eval {$self->{bot}{logger}->log(0,'[WARN] META_AI shorturl worker_failed')};
            }
            for my $event (@{ref($value->{events}) eq 'ARRAY'?$value->{events}:[]}) {
                next unless ref($event) eq 'HASH';
                my %kinds=map {$_=>1} qw(failure circuit_open recovery state_error configuration_error);
                my %categories=map {$_=>1} qw(transport rate_limit auth client service contract destination_mismatch invalid_alias invalid_config);
                my $kind=!ref($event->{kind}) && $kinds{$event->{kind}//''}?$event->{kind}:'unknown';
                my $category=!ref($event->{category}) && $categories{$event->{category}//''}?$event->{category}:'unknown';
                my $status=defined($event->{status}) && !ref($event->{status}) && $event->{status}=~/^\d{1,3}$/?$event->{status}:0;
                eval {$self->{bot}{logger}->log(0,'META_AI shorturl event='.$kind.' category='.$category.' status='.$status)};
            }
            $complete->($value);
        });
    $complete->({}) unless $worker;
}

sub _preview_sources {
    my ($self,$displayed,$done)=@_;
    my (%seen,@videos);
    for my $url (@$displayed) {
        my $id=_is_youtube_url($url);
        push @videos,$url if defined($id) && !$seen{$id}++;
    }
    return $done->([]) unless @videos;
    my $bot=$self->{bot};
    my $loop=Mediabot::AI::Transport::usable_loop($bot);
    return $done->([]) unless $loop;

    my $finished=0;
    my $complete=sub {
        my ($record)=@_;
        return if $finished++;
        my $value=ref($record) eq 'HASH' && $record->{ok} ? $record->{value} : undef;
        $done->(ref($value) eq 'ARRAY' ? $value : []);
    };
    my $worker=eval {
        require Mediabot::AsyncWorker;
        require Mediabot::External;
        Mediabot::AsyncWorker->start(loop=>$loop,label=>'meta YouTube previews',
            timeout=>18,max_output=>8192,child=>sub {
                my @previews;
                for my $url (@videos) {
                    my $preview=eval {youtube_preview_message($bot,$url,compact=>1)};
                    push @previews,$preview if defined($preview) && length($preview)
                        && _utf8_text_bytes($preview)<=400;
                }
                return \@previews;
            },on_done=>$complete);
    };
    $complete->() unless $worker;
    return $worker;
}
sub _cancel_preview {
    my ($self,$key)=@_;
    my $pending=delete $self->{previews}{$key} or return;
    my $worker=delete $pending->{worker};
    eval {$worker->cancel('MetaAI preview superseded')} if ref($worker);
}
sub _send_previews {
    my ($self,$channel,$displayed,$cfg,$current)=@_;
    my $key=channel_key($self->{bot},$channel);
    my $owner={};
    $self->{previews}{$key}=$owner;
    my $owns=sub {($self->{previews}{$key}//0)==$owner};
    my $finish=sub {delete $self->{previews}{$key} if $owns->()};
    my $alive=sub {$owns->() && $current->()};
    my $worker=$self->_preview_sources($displayed,sub {
        my ($previews)=@_;
        return unless $owns->();
        delete $owner->{worker};
        return $finish->() unless @$previews;
        $self->_emit($channel,$previews,$cfg,$alive,$finish,undef,'preview');
    });
    # Worker setup may already have called completion inline.
    $owner->{worker}=$worker if $worker && $owns->();
}
sub _log_event {
    my ($self,$event)=@_;
    return unless ref($event) eq 'HASH';
    return $self->_decision($event->{kind}) if ($event->{kind}//'') =~ /\A(?:chat_quorum|chat_continuation|uncited_ack|fact_scope)\z/;
    my $line;
    if (($event->{kind}//'') eq 'draft_fallback') {
        my $reason=$event->{reason};
        return unless defined($reason) && !ref($reason)
            && $reason =~ /\A(?:provider_error|invalid_object|empty_answer)\z/;
        $line='META_AI draft_fallback='.$reason;
    }
    elsif (($event->{kind}//'') eq 'provider' || ($event->{kind}//'') eq 'turn_provider') {
        my $provider=defined($event->{provider}) && !ref($event->{provider})
            && $event->{provider}=~/\A(?:openai|anthropic|gemini)\z/?$event->{provider}:'unknown';
        my $outcome=defined($event->{outcome}) && !ref($event->{outcome})
            && $event->{outcome}=~/\A(?:usable|empty_draft|api_failure)\z/?$event->{outcome}:'unknown';
        my $turn=$event->{kind} eq 'turn_provider';
        if ($turn) {
            my %reason=map {$_=>1} qw(invalid_json invalid_decision direct_ignore unsafe_reaction launch_failed);
            $outcome=$event->{outcome} if !ref($event->{outcome}) && $reason{$event->{outcome}//''};
        }
        my $status=defined($event->{status}) && !ref($event->{status})
            && $event->{status}=~/\A[0-5]?\d{1,2}\z/?0+$event->{status}:0;
        my %errors=map {$_=>1} qw(http_error parse_error not_configured invalid_config invalid_request
            provider_build_failed provider_failed async_unavailable worker_failed worker_launch_failed response_too_large);
        my $error=$outcome eq 'usable' || $outcome eq 'empty_draft'?'none'
            :!ref($event->{error}) && $errors{$event->{error}//''}?$event->{error}:'unknown';
        my %categories=map {$_=>1} qw(quota access model request output_budget service_unavailable
            server_error timeout tls dns connection transport empty_output response_size);
        my $category=$outcome eq 'usable' || $outcome eq 'empty_draft'?'none'
            :!ref($event->{failure_category}) && $categories{$event->{failure_category}//''}
                ?$event->{failure_category}:'unknown';
        my $retries=defined($event->{transient_retries}) && !ref($event->{transient_retries})
            && $event->{transient_retries}=~/\A[01]\z/?$event->{transient_retries}:0;
        my $model=defined($event->{model}) && !ref($event->{model})
            && $event->{model}=~/\A[A-Za-z0-9][A-Za-z0-9._:-]{0,119}\z/?$event->{model}:'unknown';
        my $fallback=defined($event->{model_fallback}) && !ref($event->{model_fallback})
            && $event->{model_fallback} eq '1'?1:0;
        my $first=!ref($event->{first_failure_category})
            && $categories{$event->{first_failure_category}//''}?$event->{first_failure_category}:'none';
        my $prefix=$turn ? 'META_AI turn_provider=' : 'META_AI provider=';
        $line=$prefix.$provider.' outcome='.$outcome.' status='.$status
            .' error='.$error.' category='.$category;
        $line.=$turn ? ' attempt='.($event->{fallback}?2:1)
            : ' retries='.$retries.' model='.$model.' model_fallback='.$fallback.' recovery_from='.$first;
    }
    elsif (($event->{kind}//'') eq 'intent') {
        my $route=defined($event->{route}) && !ref($event->{route})
            && $event->{route}=~/\A(?:chat|task|research)\z/ ? $event->{route} : 'unknown';
        $line='META_AI intent='.$route;
    }
    elsif (($event->{kind}//'') eq 'evidence') {
        my %reasons=map {$_=>1} qw(missing invalid mismatch invalid_ids missing_citations too_many_citations
            unknown_passage source_changed passage_ids insufficient conflicting);
        my $reason=!ref($event->{reason}) && $reasons{$event->{reason}//''}?$event->{reason}:'unknown';
        my $action=defined($event->{action}) && !ref($event->{action})
            && $event->{action}=~/\A(?:retry|rejected|accepted)\z/?$event->{action}:'unknown';
        $line='META_AI evidence='.$reason.' action='.$action;
    }
    eval {$self->{bot}{logger}->log(0,$line)} if defined $line;
}

use constant MAX_FOLLOWUPS => 4;

# A marked story can continue without a question in either classified
# slot. A new delivered reply must qualify again for the next slot.
sub _allows_followup {
    my ($depth,$asked,$local,$expected)=@_;
    return 1 if $depth<2;
    return 0 if $local || $depth>=MAX_FOLLOWUPS;
    return 1 if ($expected//'') eq 'story';
    return 0 unless $asked;
    return 1 if $depth==2;
    return defined($expected) && ($expected eq 'choice' || $expected eq 'offer');
}

sub _prune_followups {
    my ($windows,$now)=@_;
    for my $room (keys %$windows) {
        delete $windows->{$room} if $now-$windows->{$room}{at}>($windows->{$room}{author_only}?120:60);
    }
}

# A delivered turn offers only the next public line a chance to continue.
# No raw masks, clients or delivery callbacks. An incomplete fragment
# is held only until the next line or the original deadline.
sub _offer_followup {
    my ($self,$key,$channel,$ticket,$signature,$depth,$asked,$expected,$music,$sent)=@_;
    unless (_allows_followup($depth,$asked,$ticket->{author_only},$expected)) {
        return $ticket->{author_only} || $depth>=MAX_FOLLOWUPS ? 'limit' : 'no_invite';
    }
    my $now=$self->{clock}->();
    my $windows=$self->{followups}||={};
    _prune_followups($windows,$now);
    return 'capacity' if keys(%$windows)>=128;
    my $binding=capture_delivery_context($self->{bot},$channel);
    return 'connection' unless $binding->{irc} && $binding->{runtime} && defined $binding->{generation};
    weaken($binding->{irc});
    weaken($binding->{runtime});
    # Keep only explicit option labels, never arbitrary numbers or the reply.
    my %labels;
    if ($asked && ($expected//'') eq 'choice') {
        %labels=map {$_=>1} (($sent//'') =~ /(?:\A|\s)([0-9])[.)](?=\s+\S)/g);
    }
    $windows->{$key}={at=>$now,depth=>$depth,asked=>$asked,signature=>$signature,binding=>$binding,
        (keys(%labels)>=2 ? (choice_labels=>\%labels) : ()),
        ($music ? (music_pick=>1) : ()),
        ($expected && ($asked || $expected eq 'story' || $expected eq 'listen') ? (expected_reply=>$expected) : ()),
        map {$_=>$ticket->{$_}} qw(scope epoch incarnation actor metaai_policy_epoch author_only context_pairs)};
    return $ticket->{author_only} ? '120s' : '60s';
}

# Consume before command/exclusion returns. An intervening line can silence
# speculative work, but must never cancel an explicit request.
sub take_followup {
    my ($bot,$nick,$channel,$line)=@_;
    my $self=$bot->{_meta_ai_runtime} or return;
    my $key=channel_key($bot,$channel);
    my $job=$self->{jobs}{$key};
    return unless $job || $self->{followups}{$key};
    my $mapping=eval {$bot->{wit_runtime_state}->casemapping} // 'ascii';
    my $own=eval {$bot->{irc}->nick};
    return if defined($own) && fold_irc($nick,$mapping) eq fold_irc($own,$mapping);
    if ($job) {
        # Detach first. Only the normal, non-excluded public path can
        # restore this job after checking the sender and room roster.
        if ($job->{followup_actor} && defined($line) && length($line)<=120
            && ($job->{joining} || Mediabot::AI::MetaPolicy::elaboration_cue($line))) {
            return {pending=>delete $self->{jobs}{$key}};
        }
        $job->{interrupted}=1;
        delete $self->{jobs}{$key} if $job->{implicit};
    }
    return delete $self->{followups}{$key};
}

sub _continuation {
    my ($line,$asked)=@_;
    return 0 unless defined($line) && length($line)<=120;
    return 1 if $line !~ /[\x00-\x1f]/ && Mediabot::AI::MetaPolicy::brief_edit_cue($line);
    return 0 if $line =~ m{[\x00-\x1f@#:/,;]|\bwww\.}i;
    return 1 if Mediabot::AI::MetaPolicy::elaboration_cue($line)
        || ($asked && Mediabot::AI::MetaPolicy::answer_cue($line));
    return $line =~ /\A(?:
        (?:et\s+)?(?:pourquoi|comment\s+[çc]a\s+(?:marche|fonctionne)|qu['’]est-ce\s+que\s+[çc]a\s+veut\s+dire
            |(?:tu\s+es|t['’]es)\s+s[uû]r(?:\s+de\s+[çc]a)?|qui\s+l['’]a\s+(?:r[eé]alis[eé]|[eé]crit|compos[eé]|chant[eé])e?)\s*\?
        |(?:tu\s+peux|peux[-\s]tu)\s+(?:m['’]en\s+dire\s+plus|me\s+donner\s+un\s+exemple(?:\s+concret)?)\s*\?
        |(?:and\s+)?(?:why|how\s+does\s+that\s+work|can\s+you\s+give\s+an\s+example)\s*\?
        |(?:et\s+)?qui\s+(?:[\p{L}]+ait|a\s+[\p{L}]+)\s+(?:[\p{L}'’_-]+\s+){0,4}
            avec\s+(?:lui|elle|eux|elles)\s*\?
        |et\s+(?:ensuite|apr[eè]s|en\s+quelle\s+ann[eé]e|[aà]\s+quelle\s+date)\s*\?
        |(?:tu\s+peux|peux[-\s]tu)\s+(?:pr[eé]ciser|d[eé]velopper|donner\s+un\s+exemple)\s*\?
        |(?:et\s+)?(?:d['’]autres\s+(?:infos|d[eé]tails)|plus\s+de\s+d[eé]tails|tes\s+sources)\s*\?
        |(?:sur|pour)\s+ce(?:tte)?\s+(?:chanson|titre|point|sujet|exemple|version)\s+(?:pr[eé]cise?|particuli[eè]re?)\s*[.?]?
        |(?:and\s+)?(?:who|what)\s+(?:[a-z'-]+\s+){0,7}with\s+(?:him|her|them)\s*\?
        |(?:what\s+happened\s+next|any\s+more\s+details|your\s+sources)\s*\?
    )\z/ix ? 1:0;
}

# Match complete requests before any configuration, roster or account lookup.
# Elliptical cues cannot start a conversation or bypass the follow-up limit.
sub standalone_request {
    my ($line)=@_;
    return 0 unless defined($line) && length($line)<=200
        && $line =~ /\A(?:qui|quel|comment|tu|c[\x27’]est|who|what|raconte|peux|expl|donne|cherche|how)/i
        && $line !~ m{[\x00-\x1f@#:/,;=]|\w\.\w|[?!].*\S|\b(?:password|token|secret|mot\s+de\s+passe|cl[eé]\s+api)\b}i;
    return 1 if $line =~ /\A(?:qui|quel|comment|tu|c['’]est|who|what)\b.*\?\z/i
        && Mediabot::AI::MetaKnowledge::author_intent($line);
    return 1 if $line =~ /\A(?:raconte(?:[-\s](?:moi|nous))?\s+une\s+blague
        |(?:tu\s+peux|peux[-\s]tu)\s+(?:me|nous)\s+raconter\s+une\s+blague)\s*[?!.]?\z/ix;
    return 0 unless $line =~ /\A(?:
        explique[-\s](?:moi|nous)|(?:tu\s+peux|peux[-\s]tu)\s+(?:m['’]|nous\s+)expliquer
        |donne[-\s](?:moi|nous)\s+(?:le\s+lien\s+youtube|la\s+d[eé]finition)\s+de
        |cherche\s+sur\s+youtube(?:\s+et\s+donne[-\s](?:moi|nous)\s+le\s+lien\s+youtube\s+de)?|comment\s+fonctionne|quelle\s+est\s+la\s+diff[eé]rence\s+entre
        |quelle\s+est\s+la\s+capitale\s+de|qui\s+a\s+(?:compos[eé]|[eé]crit|r[eé]alis[eé])
        |explain|how\s+does
    )\s+(.+)\z/ix;
    my $topic=$1;
    return 0 if $topic =~ /\A(?:[çc]a|ceci|cela|that|it|toi|pourquoi\s+tu|ce\s+que\s+tu)\b/i;
    return $topic =~ /\p{L}{2}/ ? 1:0;
}

sub handle_unaddressed {
    my ($bot,$message,$nick,$channel,$line)=@_;
    return 0 unless standalone_request($line);
    return 0 if substr($line,0,1) eq ($bot->{conf}->get('main.MAIN_PROG_CMD_CHAR') // '');
    my $mapping=$bot->{wit_runtime_state}->casemapping;
    my %members=map {fold_irc($_,$mapping)=>1} $bot->gethChannelsNicksOnChan($channel);
    return 0 unless $members{fold_irc($nick,$mapping)};
    while ($line =~ /($NICK_TOKEN)/g) {
        return 0 if $members{fold_irc($1,$mapping)};
    }
    return 0 unless defined _identity($bot,$message,$nick);
    return 0 unless Mediabot::AI::MetaKnowledge::authenticated_author($bot,$message);
    my $cfg=settings($bot->{conf});
    return 0 unless channel_policy($bot,$cfg,$channel)->{enabled};
    my $self=$bot->{_meta_ai_runtime}||=__PACKAGE__->new(bot=>$bot);
    my $plan=Mediabot::AI::MetaKnowledge::plan($bot,$line,$self->{clock}->());
    return 0 if $plan && $plan->{private};
    $self->_decision('accepted_unaddressed');
    return $self->_local($message,$nick,$channel,$line,$cfg,$plan,0) if $plan;
    return $self->_ask($message,$nick,$channel,$line,$cfg,0);
}

sub _same_speaker {
    return _speaker_rejection(@_) ? 0 : 1;
}

sub _speaker_rejection {
    my ($bot,$message,$nick,$channel,$line,$actor,$require_member)=@_;
    my $id=_identity($bot,$message,$nick);
    return 'followup_speaker' unless defined($id) && Mediabot::AI::MetaMemory->actor($id) eq $actor;
    my $mapping=$bot->{wit_runtime_state}->casemapping;
    my %members=map {fold_irc($_,$mapping)=>1} $bot->gethChannelsNicksOnChan($channel);
    return 'followup_speaker' if $require_member && !$members{fold_irc($nick,$mapping)};
    while ($line =~ /($NICK_TOKEN)/g) {
        return 'followup_mention' if $members{fold_irc($1,$mapping)};
    }
    return;
}

sub _safe_line {
    my ($line)=@_;
    return 0 unless length($line)<=200 && $line =~ /\A\p{L}/;
    return 0 if $line =~ m{[\p{C}@#:/=\\]|\w\.\w|[\w-]{32,}|\d{7}|
        \b(?:password|passwd|secret|token|mot\s+de\s+passe|mdp|api[-_ ]?key|cl[eé]\s+api)\b}ix;
    return 1;
}

# Eligibility only. The model decides whether this answers the bot.
sub _probe_candidate {
    my ($line)=@_;
    # Only the probe may contain a single spaced prose colon. Validate
    # a copy and keep the original out of standalone and public lookup gates.
    return 0 unless defined($line) && length($line)<=200;
    my $check=$line;
    $check =~ s/ : / / if $line =~ /\p{L}\s+\p{L}[^:]* : \p{L}/;
    return 0 unless _safe_line($check);
    return 0 if standalone_request($line) || is_acknowledgement($line)
        || Mediabot::AI::MetaPolicy::disputes_answer($line);
    return 1;
}

# Permit one tiny free-form prefix without inferring intent from its
# spelling. The timer may only erase data, never submit a message.
sub _hold_fragment {
    my ($self,$window,$line,$remaining)=@_;
    my $weak=$window;
    weaken($weak);
    my $expire=sub {delete $weak->{fragment} if $weak};
    $window->{fragment}=$line;
    my $armed=eval {
        if ($self->{schedule_cb}) {
            $self->{schedule_cb}->($remaining,$expire);
        } else {
            my $loop=Mediabot::AI::Transport::usable_loop($self->{bot});
            $loop->watch_time(after=>$remaining,code=>$expire);
        }
    };
    delete $window->{fragment} unless $armed;
}

# Only report fixed admission outcomes for an existing candidate window.
# Keep the false return so normal IRC routing continues unchanged.
sub _reject_followup {
    my ($self,$channel,$code,$cause)=@_;
    $self->_remember_route($channel,'gate',$code,undef,undef,cause=>$cause);
    # Keep pilot eligibility out of the service log.
    $self->_decision($code) if $followup_refusals{$code};
    return 0;
}

sub _followup_memory_failure {
    my ($self,$cfg,$ticket)=@_;
    my $expired;
    my $valid=eval { $self->_memory($cfg)->current($ticket,\$expired) };
    return 'error' if !defined $valid;
    return undef if $valid;
    return $expired ? 'expired' : 'stale';
}

sub handle_followup {
    my ($bot,$window,$message,$nick,$channel,$line)=@_;
    return 0 unless $window && !$window->{consumed};
    # A handoff is single-use. Keep the next line's window independent
    # when holding a fragment, acknowledging, or reopening after failure.
    $window->{consumed}=1;
    my $self=$bot->{_meta_ai_runtime} or return 0;
    my $key=channel_key($bot,$channel);
    # take_followup detached this turn. A window now in its slot belongs
    # to a later delivery, even if that delivery has released its job.
    return 0 if $self->{followups}{$key};
    if (my $pending=$window->{pending}) {
        return 0 if $pending->{finished} || $pending->{interrupted} || $self->{jobs}{$key} || $key ne $pending->{room};
        # A cue can resume the original request, never extend its invitation.
        my $now=$self->{clock}->();
        return 0 if $now<$pending->{started} || $now>$pending->{until};
        # The invitation holds weak references. A lost binding must not
        # fall back to the offline delivery rules or a new IRC session.
        my $binding=$pending->{binding};
        return 0 unless $binding && $binding->{irc} && $binding->{runtime}
            && delivery_context_current($bot,$binding);
        # An off/on cycle revokes the old request even if settings match again.
        return 0 unless defined($pending->{metaai_policy_epoch})
            && $pending->{metaai_policy_epoch}==policy_epoch($bot,$channel);
        my $cfg=settings($bot->{conf});
        return 0 unless $self->_signature($cfg) eq $pending->{signature} && $self->_enabled($cfg,$channel);
        # A detached request can outlive /forget or room expiry.
        if (my $cause=$self->_followup_memory_failure($cfg,$pending->{memory_ticket})) {
            # The late callback may run after unrelated history entries.
            $pending->{memory_failure}=$cause;
            $self->_remember_route($channel,'gate','followup_memory',undef,undef,cause=>$cause);
            return 0;
        }
        if (Mediabot::AI::MetaPolicy::elaboration_cue($line)) {
            my $pilot=$pending->{pilot};
            return 0 unless _same_speaker($bot,$message,$nick,$channel,$line,$pending->{followup_actor},$pilot);
            return 0 if $pilot && !Mediabot::AI::MetaKnowledge::authenticated_author($bot,$message);
        } else {
            my $join=delete $pending->{joining} or return 0;
            return 0 if $now-$pending->{started}>5;
            my $full=$join->{prompt}.' '.$line;
            return 0 unless _probe_candidate($line) && _probe_candidate($full)
                && !_continuation($line,0)
                && !Mediabot::AI::MetaKnowledge::author_intent($line)
                && _same_speaker($bot,$message,$nick,$channel,$full,$pending->{followup_actor},1)
                && Mediabot::AI::MetaKnowledge::authenticated_author($bot,$message)
                && !Mediabot::AI::MetaKnowledge::plan($bot,$line,$now)
                && !Mediabot::AI::MetaKnowledge::plan($bot,$full,$now);
            $pending->{detail}=clean($line,120);
        }
        $self->{jobs}{$key}=$pending;
        return 1;
    }
    $window={%$window,consumed=>0};
    return 0 unless _allows_followup(@$window{qw(depth asked author_only expected_reply)});
    my $invited=$window->{depth}>=2;
    my $intent=Mediabot::AI::MetaKnowledge::author_intent($line);
    if ($window->{author_only} && $line =~ /\A(?:(?:et\s+)?(?:comment\s+(?:tu\s+le\s+sais|le\s+sais-tu|tu\s+sais\s+[çc]a)|d['’]o[uù]\s+tu\s+sais\s+[çc]a)|(?:and\s+)?how\s+do\s+you\s+know(?:\s+that)?)\s*\?\s*\z/i) {
        $intent=$window->{author_only} =~ /^(?:room|nick)$/ ? 'irc_source'
            : $window->{author_only} eq 'author' ? 'credit_source' : 'recognition_source';
    }
    # Even familiar cues must pass the semantic gate on invited turns.
    my $candidate=!$invited && (($intent && $line =~ /\?\s*\z/)
        || (!$window->{author_only} && _continuation($line,$window->{asked})));
    my $probe=!$candidate && !$window->{author_only} && !$intent
        && _probe_candidate($line);
    # Recognized assent only needs a flag. Keep the existing deadline.
    my $ack=!$candidate && !$probe && !$intent && !$window->{author_only}
        && !$window->{acknowledged} && !defined($window->{fragment}) && $line !~ /\p{C}/
        && Mediabot::AI::MetaPolicy::brief_assent($line);
    # Only an explicit offer can promote a brief assent to a semantic probe.
    # The usual identity, privacy, roster and window checks still apply.
    my $expected=$window->{expected_reply}//'';
    # A listed digit still needs authenticated, same-speaker semantic admission.
    if ($window->{choice_labels} && $window->{choice_labels}{$line}
        && $line ne ($bot->{conf}->get('main.MAIN_PROG_CMD_CHAR') // '')) {
        $probe=1;
    }
    my $offer=$ack && $expected eq 'offer' && _safe_line($line);
    if ($offer) {$probe=1;$ack=0}
    # A short aside by this same speaker may intervene after a local
    # identity answer. Never promote it, retain its text or reset the clock.
    return 0 unless $candidate || $probe || $ack || ($window->{author_only} && !$window->{aside}
        && length($line)<=120 && $line =~ /\A\p{L}/ && $line !~ m{[\x00-\x1f@#:/]});
    my $age=$self->{clock}->()-$window->{at};
    return $self->_reject_followup($channel,'followup_expired') if $age<0 || $age>($window->{author_only}?120:60);
    my $binding=$window->{binding};
    return $self->_reject_followup($channel,'followup_connection') unless $binding->{irc} && $binding->{runtime} && delivery_context_current($bot,$binding);
    return $self->_reject_followup($channel,'followup_channel') unless $key eq channel_key($bot,$binding->{channel});
    # A short edit after a track may be a listening preference. Keep
    # ordinary editing unchanged for speakers outside the pilot.
    my $music_edit=$window->{music_pick} && $candidate && !$intent && _safe_line($line)
        && Mediabot::AI::MetaPolicy::brief_edit_cue($line)
        && Mediabot::AI::MetaKnowledge::authenticated_author($bot,$message);
    $probe=1 if $music_edit;
    my $pilot=$window->{reopened} || $probe || $ack || $window->{acknowledged} || defined($window->{fragment});
    my $reason=_speaker_rejection($bot,$message,$nick,$channel,$line,$window->{actor},$pilot);
    return $self->_reject_followup($channel,$reason) if $reason;
    return 0 if $probe && Mediabot::AI::MetaKnowledge::plan($bot,$line,$self->{clock}->());
    if ($pilot && !$music_edit && !Mediabot::AI::MetaKnowledge::authenticated_author($bot,$message)) {
        # An arbitrary line after a closed statement can also pass the broad
        # probe filter. Only report pilot refusal for a prompted or active turn.
        return 0 unless $window->{asked} || $expected || $window->{depth}
            || $window->{reopened} || $window->{acknowledged} || defined($window->{fragment});
        return $self->_reject_followup($channel,'followup_pilot');
    }
    unless ($candidate || $probe || $ack) {
        # A newer job can own this room before it offers its own window.
        return 0 if exists $self->{jobs}{$key};
        $window->{aside}=1;
        $self->{followups}{$key}=$window;
        return 0;
    }
    my $cfg=settings($bot->{conf});
    return $self->_reject_followup($channel,'followup_policy') unless sha256_hex(encode('UTF-8',$self->_scope($channel))) eq $window->{scope}
        && $self->_signature($cfg) eq $window->{signature}
        && policy_epoch($bot,$channel)==$window->{metaai_policy_epoch}
        && $self->_enabled($cfg,$channel);
    unless ($window->{author_only}) {
        my $cause=$self->_followup_memory_failure($cfg,$window);
        return $self->_reject_followup($channel,'followup_memory',$cause) if $cause;
    }
    if ($probe && defined($window->{fragment})) {
        my $joined=$window->{fragment}.' '.$line;
        return 0 unless _probe_candidate($joined)
            && !Mediabot::AI::MetaKnowledge::plan($bot,$joined,$self->{clock}->());
        $line=$joined;
    } elsif ($probe && !$offer && !$window->{music_pick} && $expected ne 'choice' && !$window->{acknowledged} && $age<60 && length($line)<=4
        && index($line,' ')==-1 && index($line,'?')==-1 && index($line,'!')==-1
    ) {
        return 1 if exists $self->{jobs}{$key}; # stay silent without arming a timer
        $self->_hold_fragment($window,$line,60-$age);
        $self->{followups}{$key}=$window;
        $self->_decision('held_fragment');
        return 1;
    }
    if ($ack) {
        return 1 if exists $self->{jobs}{$key};
        $window->{acknowledged}=1;
        $self->{followups}{$key}=$window;
        $self->_decision('held_acknowledgement');
        return 1; # handled silently, including ambient responders
    }
    if ($intent) {
        return $self->_local($message,$nick,$channel,$line,$cfg,
            {kind=>'project_author',intent=>$intent},$window->{depth}+1);
    }
    $self->_decision('accepted_followup');
    my $acknowledged=delete $window->{acknowledged};
    delete $window->{fragment};
    return $self->_ask($message,$nick,$channel,$line,$cfg,$window->{depth}+1,
        $probe,$window->{context_pairs},$acknowledged,$window,$offer,$pilot);
}

# Only turn classification changes priority. Keep the ensemble intact.
sub _turn_health {
    my ($self,$name,$outcome,$status)=@_;
    if ($outcome eq 'usable') {
        delete $self->{limited_at}{$name};
    } elsif ($outcome eq 'api_failure' && ($status//'') eq '429') {
        $self->{limited_at}{$name}=$self->{clock}->();
    }
}

# Transient failures share one recovery opportunity.
# The caller already discarded any held fragment before entering _ask.
sub _reopen_followup {
    my ($self,$key,$window,$now)=@_;
    return unless $window && !$window->{reopened};
    my $age=$now-$window->{at};
    return unless $age>=0 && $age<=60;
    my $windows=$self->{followups}||={};
    # Other rooms can expire while this request is in flight.
    if (keys(%$windows)>=128) {
        _prune_followups($windows,$now);
        return if keys(%$windows)>=128;
    }
    $windows->{$key}={%$window,reopened=>1};
    $self->_decision('turn_reopened');
    return 'reopened';
}

sub _ask {
    my ($self,$message,$nick,$channel,$prompt,$cfg,$depth,$probe,$context_pairs,$acknowledged,$window,$offer,$pilot)=@_;
    # Explicit addresses omit depth. A standalone implicit turn starts at zero.
    my $implicit=defined $depth;
    $depth//=0;
    my $bot=$self->{bot};my $lang=Mediabot::Helpers::channel_lang($bot,$channel);
    my $scope=$self->_scope($channel);my $key=channel_key($bot,$channel);
    delete $self->{followups}{$key};
    my $memory=eval {$self->_memory($cfg)};
    unless ($memory) {$self->_remember_route($channel,'gate','memory');$self->_notice($nick,$lang,'memory') unless $implicit;return 1}
    my $actor=_identity($bot,$message,$nick);
    unless (defined $actor) {$self->_decision('missing_identity');$self->_notice($nick,$lang,'failed') unless $implicit;return 1}
    if ($prompt eq '/forget') {
        my $ok=eval {
            $memory->forget_actor($scope,$actor);
            for my $other (values %{$self->{memories}}) {
                $other->forget_actor($scope,$actor) unless $other==$memory;
            }
            1;
        };
        # Forget invalidates the shared room ticket, including work that used
        # another participant's retained context. Local protected replies do
        # not use that memory and retain their separate delivery contract.
        my $pending=$self->{jobs}{$key};
        delete $self->{jobs}{$key} if $ok && ref($pending) eq 'HASH'
            && ($pending->{kind}//'') eq 'conversation';
        $self->_cancel_preview($key) if $ok;
        $self->_notice($nick,$lang,$ok?'forgotten':'memory') unless $implicit;return 1;
    }
    my $generation=eval {$bot->{wit_runtime_state}->capture_generation($channel)};
    unless (defined $generation) {$self->_decision('missing_generation');return 1}
    # A newer job in this channel takes precedence over the old exchange.
    if (exists($self->{jobs}{$key})) {
        $self->_remember_route($channel,'gate','channel_busy');
        $self->_decision('channel_busy');
        $self->_notice($nick,$lang,'busy') unless $implicit;return 1;
    }
    my $now=$self->{clock}->();
    for my $bucket ($key,'__global__') {
        $self->{rate}{$bucket}=[grep {$_<=$now && $now-$_<60} @{$self->{rate}{$bucket}||[]}];
    }
    my $refusal=keys(%{$self->{jobs}})>=$cfg->{max_jobs} ? 'global_busy'
        : @{$self->{rate}{$key}}>=$cfg->{rate_max} ? 'channel_rate'
        : @{$self->{rate}{__global__}}>=$cfg->{global_rate_max} ? 'global_rate' : undef;
    my $recover_refusal=sub {
        my ($at)=@_;
        # Probes already passed pilot checks. Ordinary cues also need
        # authenticated membership before preserving the window.
        if ($window && !$window->{reopened} && ($probe ||
            (_same_speaker($bot,$message,$nick,$channel,$prompt,$window->{actor},1)
             && Mediabot::AI::MetaKnowledge::authenticated_author($bot,$message)))) {
            return $self->_reopen_followup($key,$window,$at);
        }
        return;
    };
    if ($refusal) {
        my $next=$recover_refusal->($now);
        $self->_remember_route($channel,'gate',$refusal,undef,undef,next=>$next);
        $self->_decision($refusal);
        $self->_notice($nick,$lang,$refusal eq 'global_busy'?'busy':'rate') unless $implicit;
        return 1;
    }
    my $recall=clean($prompt) =~ /\A (?:(?:et|and)\s+)?
        (?:(?:quelles\s+sont\s+)?(?:tes|vos|les)\s+|(?:what\s+are\s+)?your\s+)? sources? \s*[?!.]* \z/ix;
    return 0 if $probe && $recall;
    my @providers=grep {provider_configured($bot->{conf},$_)} @{$cfg->{providers}};
    if (!$recall && @providers<$cfg->{min_providers}) {
        $self->_remember_route($channel,'gate','not_enough_providers');
        $self->_notice($nick,$lang,'not_enough_providers') unless $implicit;return 1}
    my $ticket=eval {$memory->begin_turn($scope,$actor,$prompt,$cfg->{daily_limit},$nick,$recall,$context_pairs)};
    unless ($ticket) {
        $self->_remember_route($channel,'gate','memory');
        $self->_notice($nick,$lang,'memory') unless $implicit;return 1}
    if ($ticket->{error}) {
        $self->_remember_route($channel,'gate',$ticket->{error});
        $self->_notice($nick,$lang,$ticket->{error}) unless $implicit;return 1}
    $ticket->{metaai_policy_epoch}=policy_epoch($bot,$channel);
    # Advance only the transient window. A failed delivery never offers it.
    if (defined $context_pairs) {
        my $pairs=(@{$ticket->{messages}}-1)/2;
        $ticket->{context_pairs}=$pairs>=3 ? 3 : $pairs+1;
    }
    push @{$self->{rate}{$key}},$now;push @{$self->{rate}{__global__}},$now;
    # Snapshot after charging this turn. A quota may free up during
    # generation, so this guides wording only and never blocks admission.
    my $close_turn=$depth>=MAX_FOLLOWUPS || $ticket->{daily_full}
        || @{$self->{rate}{$key}}>=$cfg->{rate_max}
        || @{$self->{rate}{__global__}}>=$cfg->{global_rate_max};
    my $signature=$self->_signature($cfg);
    my $owner={kind=>'conversation',implicit=>$implicit,room=>$key};
    if ($depth && !$recall && $window) {
        $owner->{followup_actor}=$ticket->{actor};
        $owner->{started}=$now;
        $owner->{until}=$window->{at}+($window->{author_only}?120:60);
        # Keep the original admission requirement even after consuming a fragment.
        $owner->{pilot}=1 if $pilot;
        $owner->{binding}=$window->{binding};
        $owner->{signature}=$signature;
        $owner->{metaai_policy_epoch}=$ticket->{metaai_policy_epoch};
        $owner->{memory_ticket}={map {$_=>$ticket->{$_}} qw(scope epoch incarnation)};
    }
    $self->{jobs}{$key}=$owner;
    $self->_cancel_preview($key);
    my $owns=sub {
        my $current=$self->{jobs}{$key};
        return ref($current) eq 'HASH' && $current==$owner;
    };
    my $release=sub {
        # A detached job can finish while its next line is still being routed.
        $owner->{finished}=1;
        delete $self->{jobs}{$key} if $owns->();
    };
    # A new IRC transport may reuse the same channel generation number.
    my $transport=capture_delivery_context($bot);
    my $expired;
    my $current=sub {
        $expired=0;
        delivery_context_current($bot,$transport)
            && $self->_alive($channel,$generation,$signature,$memory,$ticket,\$expired)
    };
    my $alive=sub {$owns->() && $current->()};
    # A detached request may already have a successor. Only an implicit
    # job removed by an intervening line counts as interrupted.
    # Keep the effective decision local to this job across async callbacks.
    my $turn_action;
    my $cancel_cause=sub {
        return $owns->() ? ($expired ? 'expired' : 'stale')
            : $owner->{implicit} && $owner->{interrupted} ? 'interrupted' : 'detached';
    };
    my $cancel=sub {
        my ($stage)=@_;
        my $cause=$cancel_cause->();
        $self->_remember_route($channel,'turn','cancelled',undef,$turn_action,
            stage=>$stage,cause=>$cause,memory=>$owner->{memory_failure});
        my $reason=$cause eq 'expired' ? 'stale' : $cause;
        $self->_decision($stage.'_cancel_'.$reason);
        $release->();
    };
    my $completed=0;
    my $route_override;
    my $done=sub {
        my ($result)=@_;return if $completed++;
        unless ($alive->()) {$cancel->('answer');return}
        unless (ref($result) eq 'HASH' && $result->{ok}) {
            $release->();my $error=ref($result) eq 'HASH'?$result->{error}//'failed':'failed';
            my %known=map {$_=>1} qw(failed all_providers_failed web_disabled_for_current_question
                web_unavailable synthesis_failed web_synthesis_failed web_missing_citations unsupported_web_answer
                web_missing_evidence web_evidence_mismatch);
            $error='failed' unless !ref($error) && $known{$error};
            my $details=ref($result) eq 'HASH' ? $result : {};
            my $contributors=ref($result) eq 'HASH' && ref($result->{contributors}) eq 'ARRAY'
                ? scalar(grep {!ref($_) && /\A(?:openai|anthropic|gemini)\z/} @{$result->{contributors}}):0;
            # Only a classified pilot follow-up with no usable draft can
            # recover here. Evidence and delivery failures stay terminal.
            my $next;
            if ($probe && $error eq 'all_providers_failed') {
                $next=$self->_reopen_followup($key,$window,$self->{clock}->());
            }
            $self->_remember_route($channel,$details->{intent_route}//'turn',$error,$details,$turn_action,next=>$next);
            my $line='[WARN] META_AI failed code='.$error.' contributors='.$contributors
                .' degraded='.(ref($result) eq 'HASH' && $result->{degraded}?1:0)
                .' web_attempted='.(ref($result) eq 'HASH' && $result->{web_attempted}?1:0)
                .' citation_repair='.(ref($result) eq 'HASH' && $result->{citation_repair}?1:0);
            eval {$bot->{logger}->log(0,$line)};
            $self->_notice($nick,$lang,$error =~ /web/ ? 'web':'failed') unless $implicit;return;
        }
        my $sources=ref($result->{sources}) eq 'ARRAY'?$result->{sources}:[];
        my $deliver=sub {
            my ($presentation)=@_;
            unless ($alive->()) {$cancel->('sources');return}
            my $record=$self->_remember_route($channel,$route_override//$result->{intent_route},
                'pending',$result,$turn_action);
            my $base=eval {$bot->{conf}->get('shorturl.PUBLIC_BASE_URL')}//'';
            my $urls=display_urls($sources,$presentation,$base);
            my @displayed;
            my $source_line=@$sources?_source_line($sources,$lang,$urls,\@displayed):undef;
            if (@$sources && !defined($source_line)) {
                $record->('source_format_failed',0);
                $self->_decision('source_format_failed');
                $release->();
                $self->_notice($nick,$lang,'web') unless $implicit;
                return;
            }
            my $chunks=$recall && defined($source_line) ? [$source_line] : format_meta_reply($result->{answer});
            unless (@$chunks) {
                $record->('empty_answer',0);
                $self->_decision('empty_answer');
                $release->();
                $self->_notice($nick,$lang,'failed') unless $implicit;
                return;
            }
            push @$chunks,$source_line if defined($source_line) && !$recall;
            $self->_emit($channel,$chunks,$cfg,$alive,sub {
                my ($sent,$reason,$accepted)=@_;
                my $next;
                # A refusal is unambiguous only before the first accepted
                # line. Recheck ownership after the transport returns.
                if (!defined($sent) && ($reason//'') eq 'send_refused' && $accepted==0
                    && $window && !$recall && !$owner->{interrupted}) {
                    $next=eval { $alive->() ? $recover_refusal->($self->{clock}->()) : undef };
                }
                if (defined($sent) && !$recall) {
                    $next=eval {
                        my $saved=$memory->commit_turn($ticket,$sent,\@displayed,$result->{intent_route});
                        !$saved ? 'memory' : (!$owns->() || $owner->{interrupted}) ? 'interrupted'
                            : $self->_offer_followup($key,$channel,$ticket,$signature,$depth,
                                scalar($sent =~ /\?[^\p{L}\p{N}]*\z/),$result->{expected_reply},$result->{listening_query},$sent);
                    } // 'error';
                }
                my $aborted=($reason//'') eq 'stale_context' ? $cancel_cause->() : undef;
                $record->($reason,$accepted,$next,$aborted);
                $release->();
                # A recommendation must not hold the conversation slot while
                # YouTube is running, or release a later request on completion.
                if (defined($sent) && !$recall && !$owner->{interrupted}
                    && $result->{listening_query} && !@$sources) {
                    my $window=$self->{followups}{$key};
                    my $fresh=sub {
                        !$self->{jobs}{$key} && $current->()
                            && (!$window || ($self->{followups}{$key}//0)==$window)
                    };
                    $self->_youtube_link($channel,$result->{listening_query},$lang,$fresh,undef,$key,$cfg);
                }
                my $shortened=grep {$urls->{$_} ne $_} keys %$urls;
                my $anchors=defined($result->{evidence_anchors}) && !ref($result->{evidence_anchors})
                    && $result->{evidence_anchors}=~/^[0-2]$/?$result->{evidence_anchors}:0;
                eval {$bot->{logger}->log(0,'META_AI completed contributors='.scalar(@{$result->{contributors}||[]}).' web='.($result->{web_used}?1:0).' degraded='.($result->{degraded}?1:0).' citation_repair='.($result->{citation_repair}?1:0).' anchors='.$anchors.' shorturls='.$shortened)} if defined $sent;
                $self->_send_previews($channel,\@displayed,$cfg,$current) if defined($sent) && @displayed;
            });
        };
        if (@$sources) {$self->_present_sources($sources,$deliver)}
        else {$deliver->({})}
    };
    if ($recall) {
        $self->_decision('source_recall');
        $self->_log_event({kind=>'intent',route=>'task'});
        my $answer=$lang eq 'fr'
            ? 'Quel point veux-tu que je vérifie ?'
            : 'Which bit would you like me to check?';
        $route_override='sources';
        $done->({ok=>1,answer=>$answer,sources=>[map {{url=>$_}} @{$ticket->{source_urls}}]});
        return 1;
    }
    my ($room_nicks,$clarify)=$probe ? ([],0) : _room_context($bot,$channel,$prompt,$ticket->{messages});
    if ($clarify && $cfg->{web} ne 'always') {
        $self->_decision('clarification');
        $self->_log_event({kind=>'intent',route=>'chat'});
        my $reply=$close_turn
            ? ($lang eq 'fr' ? 'Je ne sais pas de qui il s’agit.' : 'I cannot tell who you mean.')
            : ($lang eq 'fr' ? 'Tu parles de qui ?' : 'Who do you mean?');
        $route_override='chat';
        $done->({ok=>1,answer=>$reply});
        return 1;
    }
    my %overrides=('openai.API_URL'=>'https://api.openai.com/v1/responses',
        'gemini.FALLBACK_MODEL'=>$cfg->{gemini_fallback},
        'openai.WEB_SEARCH'=>1,'openai.FALLBACK_MODEL'=>'','gemini.THINKING_LEVEL'=>'LOW',
        map {($_.'.MODEL'=>$cfg->{models}{$_})} keys %{$cfg->{models}});
    my @order=($cfg->{synthesizer},grep {$_ ne $cfg->{synthesizer}} @providers);
    my $client=eval {$self->{client_factory} ? $self->{client_factory}->(\%overrides,\@order)
        : Mediabot::AI::Client->new(conf=>$bot->{conf},loop_owner=>$bot,
            config_overrides=>\%overrides,provider_order=>\@order)};
    unless ($client) {$self->_decision('client_failed');$release->();$self->_notice($nick,$lang,'failed') unless $implicit;return 1}
    my $web=Mediabot::AI::MetaWeb->new(api_key=>eval {$bot->{conf}->get('tavily.API_KEY')} // '',
        domains=>$cfg->{domains},clock=>$self->{clock});
    my $web_start=$self->{web_start} || sub {
        my ($query,$done,$plan)=@_;require Mediabot::AsyncWorker;
        my $worker=Mediabot::AsyncWorker->start(loop=>Mediabot::AI::Transport::usable_loop($bot),
            label=>'meta research',timeout=>27,max_output=>64*1024,
            child=>sub {$web->search($query,plan=>$plan)},on_done=>sub {
                my ($result)=@_;$done->(ref($result) eq 'HASH' && $result->{ok} ? $result->{value}:{ok=>0});
            });
        $done->({ok=>0}) unless $worker;
        return $worker?1:0;
    };
    my $engine=Mediabot::AI::MetaChat->new(conf=>$bot->{conf},settings=>$cfg,close_turn=>$close_turn,
        client=>$client,web=>$web,clock=>$self->{clock},
        schedule_grace=>sub {
            my ($delay,$advance)=@_;
            my $loop=Mediabot::AI::Transport::usable_loop($bot) or return;
            # One shot. A third reply before expiry wins immediately and
            # the guarded callback then expires without starting more work.
            $loop->watch_time(after=>$delay,code=>$advance);
        },
        web_start=>sub {$self->_decision('web_attempt');return $web_start->(@_)},
        on_event=>sub {
            my ($event)=@_;
            if (($event->{kind}//'') eq 'provider') {
                my $name=$event->{provider};
                $self->_turn_health($name,$event->{outcome},$event->{status});
                if (($event->{outcome}//'') eq 'usable') {
                    $self->{last_usable}{$name}=[$key,$self->{clock}->()];
                } else {
                    delete $self->{last_usable}{$name};
                }
            }
            $self->_log_event($event);
        },evidence_mode=>'passage_ids');
    # Explicit messages already have permission to receive an answer. Scope
    # their history separately from admission of unaddressed messages.
    my $messages=$ticket->{messages};
    my $direct=!$implicit && (@$messages>1 || @$room_nicks)
        && Mediabot::AI::MetaKnowledge::authenticated_author($bot,$message);
    my $challenge=$direct && $ticket->{challenge} && @$messages>=3;
    my $music_context=$probe && !$offer && $window && $window->{music_pick};
    my ($after_listen,$narrative)=(0,0);
    my $music_change=0;
    my ($explain,$correction)=(0,'');
    my $public=sub {
        my ($text)=@_;
        return 0 unless _safe_line($text) && !Mediabot::AI::MetaPolicy::_personal_context(lc $text);
        my ($matches)=_room_context($bot,$channel,$text,[]);
        return !@$matches;
    };
    my $submit=sub {
        my $ok=eval {$engine->submit(messages=>$ticket->{messages},prompt=>$prompt,room_nicks=>$room_nicks,
            bot_nick=>scalar(eval {$bot->{irc}->nick}),
            casemapping=>scalar(eval {$bot->{wit_runtime_state}->casemapping}),
            recent_chat=>$ticket->{recent_chat},recent_reply=>$ticket->{recent_reply},
            after_listen=>$after_listen,narrative=>$narrative,correction=>$correction,public_query=>$public,music_change=>$music_change,
            language=>$lang,answering_bot=>$probe,accepted_offer=>$offer,explain_turn=>$explain,on_done=>$done,is_current=>$alive);1};
        $done->({ok=>0,error=>'failed'}) unless $ok;
    };
    unless ($probe || $direct) {$submit->();return 1}
    # The admission call uses the same quota and cancellation owner as the
    # eventual reply. A declined line consumes budget but never enters history.
    my $recent=$ticket->{recent_reply} && @$messages>=3;
    unless ($recent || $direct) {$release->();return 1}
    my @context=($recent || $challenge) ? @$messages[-3..-1] : ($messages->[-1]);
    my @exchange=map {+{%$_}} @context;
    for my $item (@exchange) {
        next unless $item->{role} eq 'user';
        unless ($item->{content} =~ s/\Aspeaker\d+(?: \([^)]*\))?:\s*//) {
            if ($direct) {@exchange=({role=>'user',content=>$prompt});last}
            $release->();return 1;
        }
    }
    my %retryable=map {$_=>1} qw(api_failure launch_failed invalid_json invalid_decision);
    my $settled=0;
    my $decide=sub {
        my ($action,$reaction,$reason)=@_;
        return if $settled++;
        unless ($alive->()) {$cancel->('turn');return}
        if ($challenge && $action eq 'VERIFY'
            && (!$public->($exchange[0]{content}) || !$public->($prompt))) {
            $action='UNCLEAR';
        }
        my $story=$action eq 'STORY';
        $action='REACT' if $story;
        # Keep the ticket and write a contextual answer if the classifier
        # only acknowledged the speaker, even on their first turn.
        if ($action eq 'LISTEN' || $action eq 'REACT') {
            $reaction=Mediabot::AI::MetaChat::direct_chat_text($reaction);
            my $previous=$recent ? $messages->[-2]{content} : undef;
            if (Mediabot::AI::MetaChat::reaction_needs_writer($reaction,$prompt,$previous)
                || ($action eq 'LISTEN' && $recent
                && (($window && ($window->{expected_reply}//'') eq 'listen')
                    || Mediabot::AI::MetaChat::listening_invitation($messages->[-2]{content})))) {
                $after_listen=1;
                $action='REPLY';
            }
        }
        $turn_action=$action;
        $self->_decision('turn_'.lc($action));
        if ($action eq 'NARRATE') {
            $narrative=1;
            $action='REPLY';
        }
        if ($music_context && $action eq 'MUSIC') {
            $music_change=1;
            $action='REPLY';
        }
        my $next;
        if ($probe && $action eq 'FAILED' && $retryable{$reason}) {
            $next=$self->_reopen_followup($key,$window,$self->{clock}->());
        }
        if ($challenge) {
            $ticket->{context_pairs}=1;
            # Never restore older history or an unverified draft on a failed check.
            if ($action ne 'VERIFY' && $action ne 'FEEDBACK') {
                my $reply=$close_turn
                    ? ($lang eq 'fr' ? 'Je ne sais pas quel point vérifier.' : 'I cannot tell which point to check.')
                    : ($lang eq 'fr'
                        ? 'Quel point veux-tu que je vérifie ? Tu as une source ?'
                        : 'Which point should I check? Do you have a source?');
                $done->({ok=>1,intent_route=>'chat',answer=>$reply});
                return;
            }
            $correction=$action;
        }
        # Keep the selected context through deterministic continuations too.
        # HISTORY retains normal recall. No extra text is kept in the window.
        if ($action ne 'HISTORY') {
            # Classification always sees one pair. Only a selected continuation
            # can expand the writer's view, never beyond the admitted messages.
            my $pairs=0;
            if ($recent && ($action eq 'LAST' || $action eq 'REPLY' || $action eq 'REACT')) {
                $pairs=$ticket->{topic_pairs}//1;
                $pairs=(@$messages-1)/2 if 2*$pairs+1>@$messages;
                @context=@$messages[-(2*$pairs+1)..-1];
            } elsif ($recent && $action eq 'EXPLAIN') {
                $pairs=1;
            }
            $ticket->{context_pairs}=$pairs>=3 ? 3 : $pairs+1;
        }
        if ($action eq 'LISTEN') {
            $done->({ok=>1,answer=>$reaction,intent_route=>'chat',expected_reply=>'listen'});
        } elsif ($direct && $action eq 'REPORT') {
            my $reply=$lang eq 'fr' ? 'Ah, tu me racontais juste la scène. Compris !' : 'Got it, you were telling me what happened.';
            $done->({ok=>1,answer=>$reply,intent_route=>'chat'});
        } elsif ($direct || $action eq 'REPLY' || $action eq 'EXPLAIN') {
            $explain=$recent && $action eq 'EXPLAIN';
            if ($direct && ($action eq 'NEW' || $action eq 'FAILED')) {
                $ticket->{messages}=[$messages->[-1]];
                delete @$ticket{qw(recent_reply recent_chat)};
                ($room_nicks)=_room_context($bot,$channel,$prompt,[]);
            } elsif ($action ne 'HISTORY') {
                $ticket->{messages}=\@context;
            }
            $submit->();
        } elsif ($action eq 'REACT') {
            $done->({ok=>1,answer=>$reaction,intent_route=>'chat',($story ? (expected_reply=>'story') : ())});
        } else {
            $self->_remember_route($channel,'turn',$action eq 'IGNORE'?'ignored':'failed',undef,$turn_action,next=>$next);
            $release->();
        }
    };
    # Keep configured priority. For a single retry prefer a recent usable
    # contributor in this room. No prompts or credentials enter this cache.
    my (@ready,@limited);
    for my $name (@providers) {
        my $at=$self->{limited_at}{$name};
        if (defined($at) && $now>=$at && $now-$at<60) {
            push @limited,$name;
        } else {
            push @ready,$name;
        }
    }
    $self->_decision('turn_rate_limited') if @limited;
    my $primary=@ready ? shift @ready : shift @limited;
    my ($backup)=grep {
        my $seen=$self->{last_usable}{$_};
        $seen && $seen->[0] eq $key && $now>=$seen->[1] && $now-$seen->[1]<=60
    } @ready;
    $backup//=$ready[0]//$limited[0];
    my $attempt=sub {
        my ($provider,$fallback,$complete)=@_;
        my $called=0;
        my $receive=sub {
            my ($action,$reaction,$outcome,$result)=@_;
            return if $called++ || $settled;
            unless ($alive->()) {$cancel->('turn');return}
            $result={} unless ref($result) eq 'HASH';
            $self->_turn_health($provider,$outcome,$result->{status});
            $self->_log_event({kind=>'turn_provider',provider=>$provider,outcome=>$outcome,
                fallback=>$fallback,map {$_=>$result->{$_}} qw(status error failure_category)});
            $complete->($action,$reaction,$outcome);
        };
        my $started=eval {$engine->classify_turn($provider,\@exchange,$lang,$receive,
            $direct,$acknowledged,$probe && $depth>=3,$challenge,$offer,$music_context,
            $probe && $depth>=3 && ($window->{expected_reply}//'') eq 'story'
                && ($depth==MAX_FOLLOWUPS || !$window->{asked}),
            $probe && $depth>=2 && $depth<MAX_FOLLOWUPS && !$offer && !$music_context)};
        $receive->('FAILED',undef,'launch_failed') unless $started;
    };
    # Only the first in-flight probe may collect a detail. No timer or
    # parallel request. A cancelled job cannot reach this completion.
    $owner->{joining}={prompt=>$prompt}
        if $probe && $window && $now<$window->{at}+60;
    $attempt->($primary,0,sub {
        my ($action,$reaction,$reason)=@_;
        delete $owner->{joining};
        my $detail=delete $owner->{detail};
        my $retry=$action eq 'FAILED' && $retryable{$reason};
        if (length($detail//'') && $action ne 'IGNORE' && ($action ne 'FAILED' || $retry)) {
            if ($self->{clock}->()>$window->{at}+60) {
                $self->_decision('stale_context');
                $release->();
                return;
            }
            # Update both views of this same ticket before reclassification.
            # The classifier must never see the IRC speaker label.
            $prompt=$ticket->{prompt}.' '.$detail;
            $ticket->{prompt}=$prompt;
            $exchange[-1]{content}=$prompt;
            $messages->[-1]{content}.=' '.$detail;
            $self->_decision('turn_joined');
            if (!$retry) {
                $attempt->($primary,1,$decide);
                return;
            }
        }
        if ($backup && $retry) {
            $attempt->($backup,1,$decide);
            return;
        }
        $decide->($action,$reaction,$reason);
    });
    return 1;
}
# Only metadata from the configured search service can supply a video ID.
# Fold Latin diacritics for matching only. Keep other scripts and the
# original YouTube metadata intact for display.
sub _video_key {
    my $text=NFD(lc($_[0]//''));
    $text =~ s/(\p{Latin})\p{M}+/$1/g;
    return join ' ',NFC($text)=~/([\p{L}\p{N}][\p{L}\p{N}\p{M}]*)/g;
}

# Do not return error details, descriptions or unchecked URLs from the child.
sub _video_match {
    my ($query,$data,$music)=@_;
    return {} unless ref($data) eq 'HASH' && $data->{ok} && ref($data->{entries}) eq 'ARRAY';
    my @words=split / /,_video_key($query);
    return {} unless @words;
    my %requested=map {$_=>1} @words;
    my ($artist,$track,$compact);
    if ($music) {
        ($artist,$track)=map {_video_key($music->{$_})} qw(artist track);
        return {} unless length($artist) && length($track);
        $compact=$artist;
        $compact =~ s/ //g;
    }
    my ($best,$best_rank);
    for my $item (@{$data->{entries}}) {
        next unless ref($item) eq 'HASH' && !ref($item->{id})
            && ($item->{id}//'') =~ /\A[A-Za-z0-9_-]{11}\z/;
        my $title=clean($item->{title},160);
        my $by=clean($item->{channel_title},80);
        my $name=_video_key($title);
        my $channel=_video_key($by);
        next unless length($name);
        my %terms=map {$_=>1} split / /,"$name $channel";
        next if grep {$terms{$_} && !$requested{$_}} qw(cover karaoke remix reaction);
        my $rank=0;
        if ($music) {
            my $padded=" $name ";
            my $song_at=index($padded," $track ");
            next if $song_at<0;
            my $artist_at=index($padded," $artist ");
            # The same words cannot identify both the track and its artist.
            # Check both orders, including repeated names and adjacent spans.
            my $separate=$artist_at>=0 && (
                $artist_at+length($artist)<rindex($padded," $track ")
                || $song_at+length($track)<rindex($padded," $artist "));
            next unless $separate || index(" $channel "," $artist ")>=0
                || $channel eq $compact.'vevo';
            # Prefer an artist channel spelling, then the requested version,
            # then a clip. A title claiming "official" cannot establish ownership.
            my $artist_channel=$channel eq $artist || $channel eq $compact.'vevo'
                || $channel eq "$artist topic" || $channel eq "$artist official";
            my %labels=map {$_=>1} split / /,$name;
            my $variant=grep {$labels{$_} && !$requested{$_}}
                qw(live acoustic acoustique instrumental slowed lyrics paroles);
            $rank+=4 if $artist_channel;
            $rank+=2 unless $variant;
            $rank++ if $artist_channel && $name =~ /\b(?:clip|official (?:music )?video|video officielle)\b/;
        } else {
            next if grep {!$terms{$_}} @words;
            next unless grep {index(" $name "," $_ ")>=0} @words;
        }
        next if defined($best_rank) && $rank<=$best_rank;
        ($best,$best_rank)=($item,$rank);
        last unless $music;
    }
    return {} unless $best;
    my $match={id=>$best->{id}};
    my $preview=eval {Mediabot::External::YouTube::_youtube_search_format_entry($best,preview=>1)};
    $match->{preview}=$preview if defined($preview) && length($preview)
        && _utf8_text_bytes($preview)<=400 && $preview !~ m{https?://}i;
    return $match;
}

sub _youtube_link {
    my ($self,$channel,$query,$lang,$alive,$owner,$key,$cfg,$record_delivery)=@_;
    my $music=ref($query) eq 'HASH' ? $query : undef;
    $query=join(' ',@$music{qw(artist track)}) if $music;
    my $bot=$self->{bot};
    my $binding=capture_delivery_context($bot,$channel);
    my $enabled=sub {Mediabot::Helpers::chanset_enabled($bot,$channel,'Youtube',default=>0)};
    my $allowed=eval {$enabled->()};
    return unless $owner || $allowed;
    my $api=eval {$bot->{conf}->get('main.YOUTUBE_APIKEY')};
    my $loop=eval {Mediabot::AI::Transport::usable_loop($bot)};
    # Only a direct lookup owns a history entry. A recommendation has
    # already recorded its main reply before launching this optional link.
    my $release=sub {
        my (undef,$reason,$accepted)=@_;
        $record_delivery->($reason,$accepted) if $record_delivery;
        delete $self->{jobs}{$key} if $owner && ($self->{jobs}{$key}//0)==$owner;
    };
    my $current=sub {
        delivery_context_current($bot,$binding) && $alive->() && (!$allowed || $enabled->())
    };
    my $finished=0;
    my $complete=sub {
        my ($record)=@_;
        return if $finished++;
        if ($owner && ($self->{jobs}{$key}//0)!=$owner) {
            $release->(undef,'stale_context',0);
            return;
        }
        my $started=eval {
            my $value=ref($record) eq 'HASH' && $record->{ok} ? $record->{value} : undef;
            my $id=ref($value) eq 'HASH' ? $value->{id}:undef;
            my ($text,$preview);
            if (!$allowed) {
                $text=$lang eq 'fr'?'YouTube est désactivé sur ce canal.':'YouTube is disabled here.';
            } elsif (defined($id) && !ref($id) && $id =~ /\A[A-Za-z0-9_-]{11}\z/) {
                $text="https://www.youtube.com/watch?v=$id";
                $preview=$value->{preview};
            } else {
                require Mediabot::External::URLCodec;
                my $url='https://www.youtube.com/results?search_query='.Mediabot::External::URLCodec::_uri_escape_bytes($query);
                $text=($lang eq 'fr'?'Recherche YouTube : ':'YouTube search: ').$url;
                $text=$lang eq 'fr'?'Peux-tu raccourcir le titre ?':'Can you shorten the title?' if length($text)>380;
            }
            my @lines=($text);
            push @lines,$preview if defined($preview) && !ref($preview) && length($preview)
                && _utf8_text_bytes($preview)<=400 && $preview !~ /[\x00\x01\r\n]/;
            $self->_emit($channel,\@lines,$cfg,$current,$release,undef,'youtube');
            1;
        };
        $release->(undef,'failed',0) unless $started;
    };
    my $worker=$allowed && $loop && defined($api) && !ref($api) && length($api) && eval {
        require Mediabot::AsyncWorker;
        require Mediabot::External;
        Mediabot::AsyncWorker->start(loop=>$loop,label=>'meta YouTube search',
            timeout=>23,max_output=>2048,child=>sub {
                my $data=eval {Mediabot::External::YouTube::_youtube_search_fetch_sync($api,$query)};
                return _video_match($query,$data,$music);
            },on_done=>$complete);
    };
    $complete->() unless $worker;
    return 1;
}

sub _local {
    my ($self,$message,$nick,$channel,$prompt,$cfg,$plan,$depth)=@_;
    # Explicit addresses omit depth. A standalone implicit turn starts at zero.
    my $implicit=defined $depth;
    $depth//=0;
    my $bot=$self->{bot};my $key=channel_key($bot,$channel);
    delete $self->{followups}{$key};
    my $lang=Mediabot::Helpers::channel_lang($bot,$channel);
    if (exists($self->{jobs}{$key}) || keys(%{$self->{jobs}})>=$cfg->{max_jobs}) {
        my $reason=exists($self->{jobs}{$key})?'channel_busy':'global_busy';
        $self->_remember_route($channel,'gate',$reason);
        $self->_decision($reason);
        $self->_notice($nick,$lang,'busy') unless $implicit;return 1;
    }
    my $generation=eval {$bot->{wit_runtime_state}->capture_generation($channel)};
    unless (defined $generation) {$self->_decision('missing_generation');return 1}
    my $now=$self->{clock}->();
    for my $bucket ($key,'__global__') {
        $self->{rate}{$bucket}=[grep {$_<=$now && $now-$_<60} @{$self->{rate}{$bucket}||[]}];
    }
    if (@{$self->{rate}{$key}}>=$cfg->{rate_max} || @{$self->{rate}{__global__}}>=$cfg->{global_rate_max}) {
        my $reason=@{$self->{rate}{$key}}>=$cfg->{rate_max}?'channel_rate':'global_rate';
        $self->_remember_route($channel,'gate',$reason);
        $self->_decision($reason);
        $self->_notice($nick,$lang,'rate') unless $implicit;return 1;
    }
    push @{$self->{rate}{$key}},$now;push @{$self->{rate}{__global__}},$now;
    $self->_decision('local');
    my $video=$plan->{kind} eq 'youtube_link';
    my $result=$video ? {} : eval {Mediabot::AI::MetaKnowledge::answer(bot=>$bot,plan=>$plan,channel=>$channel,
        message=>$message,nick=>$nick,language=>$lang,settings=>$cfg)};
    my $valid=$video || (ref($result) eq 'HASH' && length($result->{text}//''));
    # Private notices do not provide the public transport's acceptance count.
    my $status=!$valid ? 'failed' : $result->{private} ? 'selected' : 'pending';
    my $record_delivery=$self->_remember_route($channel,$video?'youtube':'local',$status);
    unless ($valid) {$self->_decision('local_failed');$self->_notice($nick,$lang,'failed') unless $implicit;return 1}
    my $signature=$self->_signature($cfg);
    my $epoch=policy_epoch($bot,$channel);
    my $owner={kind=>'local',implicit=>$implicit};
    my $alive=sub {
        return 0 unless ($self->{jobs}{$key}//0)==$owner;
        my $current=settings($bot->{conf});
        return 0 unless $epoch==policy_epoch($bot,$channel);
        return 0 unless $signature eq $self->_signature($current) && $self->_enabled($current,$channel);
        my $gen=eval {$bot->{wit_runtime_state}->capture_generation($channel)};
        return 0 unless defined($gen) && $gen==$generation;
        return 0 if $result->{guard} && !$result->{guard}->();
        return 1;
    };
    my $chunks=$video ? undef : format_ai_reply(clean_answer($result->{text}),max_lines=>2,wrap_bytes=>400,truncation_suffix=>' …');
    $self->{jobs}{$key}=$owner;
    $self->_cancel_preview($key);
    return $self->_youtube_link($channel,$plan->{query},$lang,$alive,$owner,$key,$cfg,$record_delivery) if $video;
    my $sender=$result->{private} ? sub {Mediabot::Helpers::botNotice($bot,$nick,$_[0]);1}:undef;
    $self->_emit($channel,$chunks,$cfg,$alive,sub {
        my ($sent,$reason,$accepted)=@_;
        my $owns=($self->{jobs}{$key}//0)==$owner;
        delete $self->{jobs}{$key} if $owns;
        # Only identity questions can open a local window, without shared memory.
        my $next;
        if (defined($sent) && $plan->{kind} eq 'project_author') {
            $next='interrupted';
            if ($owns && !$owner->{interrupted}) {
                $next=eval {
                    my $id=_identity($bot,$message,$nick);
                    !defined($id) ? 'identity' : $self->_offer_followup($key,$channel,{
                        author_only=>$plan->{intent},actor=>Mediabot::AI::MetaMemory->actor($id),
                        scope=>sha256_hex(encode('UTF-8',$self->_scope($channel))),metaai_policy_epoch=>$epoch,
                    },$signature,$depth);
                } // 'error';
            }
        }
        $record_delivery->($reason,$accepted,$next) if $record_delivery;
        return unless $owns;
        eval {$bot->{logger}->log(0,'META_AI local completed private='.($result->{private}?1:0))} if defined $sent;
    },$sender,'local');
    return 1;
}
sub handle { return _handle_address(0,@_) }

# Only an explicitly disabled channel can hand a punctuated address to
# the normal responder/Hailo path. Never retry a failed or accepted request.
sub handle_punctuated {
    my ($bot,$message,$nick,$channel,@words)=@_;
    my $handled=eval { handle(@_) };
    if ($@) {
        $bot->{logger}->log(1,'META_AI request rejected safely') if $bot->{logger};
        return 1;
    }
    return 0 if ($handled//'') eq 'channel_fallback';
    $bot->chatGPT($message,$nick,$channel,@words) unless $handled;
    return 1;
}

# Bare addresses must leave ordinary channel/Hailo behaviour intact when
# MetaAI is off. Never promote them to the historical chatGPT fallback.
sub handle_bare {
    my ($bot)=@_;
    my $handled=eval { _handle_address(1,@_) };
    if ($@) {
        $bot->{logger}->log(1,'META_AI request rejected safely') if $bot->{logger};
        return 1;
    }
    return $handled;
}

sub _handle_address {
    my ($bare,$bot,$message,$nick,$channel,@words)=@_;
    my $cfg=settings($bot->{conf});
    my $runtime=$bot->{_meta_ai_runtime}||=__PACKAGE__->new(bot=>$bot);
    my $raw=join(' ',@words);my $prompt=clean($raw,4001);
    my $policy=channel_policy($bot,$cfg,$channel);
    if (!$policy->{enabled} && ($bare || $prompt ne '/forget')) {
        my $legacy=!$bare && $policy->{mode} eq 'legacy';
        $runtime->_decision($legacy ? 'legacy_fallback'
            : $policy->{mode} eq 'unavailable' ? 'unavailable' : 'disabled');
        # Bare addresses keep their ordinary fallback. A registered MetaAI
        # policy must never promote a blocked request to legacy chatGPT.
        return 'channel_fallback' if !$bare && $policy->{mode} eq 'chanset';
        return $bare || $legacy ? 0:1;
    }
    unless (length($prompt) && length($prompt)<=4000) {
        $runtime->_decision('invalid_prompt');
        $runtime->_notice($nick,Mediabot::Helpers::channel_lang($bot,$channel),'failed');return 1;
    }
    $runtime->_decision($bare?'accepted_bare':'accepted_punctuated');
    my $plan=$prompt eq '/forget' ? undef : Mediabot::AI::MetaKnowledge::plan($bot,$prompt,$runtime->{clock}->());
    return $runtime->_local($message,$nick,$channel,$prompt,$cfg,$plan) if $plan;
    return $runtime->_ask($message,$nick,$channel,$prompt,$cfg);
}
sub note_rename {
    my ($bot,$old,$new,$ident,$host)=@_;my $runtime=$bot->{_meta_ai_runtime};return unless $runtime;
    my $from=_actor_id($bot,$old,$ident,$host);
    my $to=_actor_id($bot,$new,$ident,$host);
    eval {$_->rename_actor($from,$to) for values %{$runtime->{memories}}};
}
1;
