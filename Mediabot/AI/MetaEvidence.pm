package Mediabot::AI::MetaEvidence;
use strict;
use warnings;
use utf8;
use Exporter 'import';
use POSIX qw(strftime);
use Time::Local qw(timegm);
use Unicode::Normalize qw(NFC NFD);
use Date::Parse qw(str2time);
use Mediabot::AI::MetaPolicy qw(clean safe_url research_kind is_followup is_acknowledgement);
our @EXPORT_OK=qw(research_plan select_sources select_passages validate_support split_values);

sub _date {
    my ($value)=@_;
    if (defined($value) && !ref($value) && length($value)<=80
        && $value =~ /\A[A-Za-z]{3}, \d{1,2} [A-Za-z]{3} \d{4} \d{2}:\d{2}:\d{2} (?:GMT|UTC|[+-]\d{4})\z/) {
        my $epoch=eval {str2time($value,'UTC')};
        return defined($epoch)?_date(strftime('%Y-%m-%d',gmtime($epoch))):undef;
    }
    return undef unless defined($value) && !ref($value)
        && $value =~ /\A(\d{4})-(\d{2})-(\d{2})(?:[T\s].*)?\z/;
    my ($y,$m,$d)=($1,$2,$3);
    return undef unless $y>=1970 && $y<=2099 && $m>=1 && $m<=12 && $d>=1 && $d<=31;
    my $epoch=eval {timegm(0,0,12,$d,$m-1,$y)};
    return undef if $@ || !defined($epoch);
    my $day=strftime('%Y-%m-%d',gmtime($epoch));
    return $day eq sprintf('%04d-%02d-%02d',$y,$m,$d)?$day:undef;
}
sub _terms {
    my ($text)=@_;my %stop=map {$_=>1} qw(the and for with from that this what when how about latest current official recent recently today version search quelle quelles quel quels comment quand pour avec dans cette cela ceci sujet des les une est sont sur que qui moi donne plus aujourd hui dernier derniers derniere dernieres actuel actuelles recemment récent récentes);
    my %seen;my @words=grep {length($_)>=3 && !$stop{$_} && !$seen{$_}++}
        lc(clean($text,1000)) =~ /[\p{L}\p{N}]+/g;
    splice @words,24 if @words>24;
    return \@words;
}
sub _hits {
    my ($text,$terms)=@_;my $hay=lc($text//'' );my $count=0;
    $count++ for grep {$hay =~ /(?<![\p{L}\p{N}])\Q$_\E(?![\p{L}\p{N}])/} @$terms;
    return $count;
}
# Keep the speaker's work across a short attribution/date chain. Never
# derive a title from an assistant answer or send the previous line verbatim.
sub _song_question {
    my ($line,$nick)=@_;
    my $s=clean($line);
    $s =~ s/(?<!\S)\@?\Q$nick\E[,:]?(?=\s|[?!.]|\z)/ /ig if defined($nick) && length($nick);
    $s=lc clean($s);
    $s =~ s/\s*[?!.]*\z//;
    return $s;
}

sub _song_detail {
    my ($s)=@_;
    return 'duet' if $s =~ /\A(?:
        (?:et\s+)?qui\s+(?:chantait|a\s+chant[eé]|a\s+enregistr[eé]\s+ce\s+titre)\s+(?:en\s+duo\s+)?avec\s+(?:lui|elle)
        |(?:and\s+)?who\s+sang\s+with\s+(?:him|her)
    )\z/x;
    return 'date' if $s =~ /\Aet\s+(?:en\s+quelle\s+ann[eé]e|[aà]\s+quelle\s+date)\z/;
    return 'work' if $s =~ /\A(?:sur|pour)\s+(?:cette\s+chanson|ce\s+titre)\s+(?:pr[eé]cise?|particuli[eè]re?)\z/;
    return '';
}

sub song_followup {
    my ($args)=@_;
    return if ref($args->{room_nicks}) eq 'ARRAY' && @{$args->{room_nicks}};
    my $nick=$args->{bot_nick};
    my $detail=_song_detail(_song_question($args->{prompt},$nick)) or return;
    my $messages=$args->{messages};
    my $missing=$detail eq 'date' ? undef : {clarify=>1};
    return $missing unless $args->{recent_reply} && ref($messages) eq 'ARRAY' && @$messages>=3;
    my ($speaker)=($messages->[-1]{content}//'') =~ /\A(speaker\d+)(?: \([^)]*\))?: /;
    return $missing unless $speaker;
    for (my $i=$#$messages-2;$i>=0 && $i>=$#$messages-6;$i-=2) {
        my $turn=$messages->[$i];
        last unless ($turn->{role}//'') eq 'user';
        my $line=$turn->{content}//'';
        last unless $line =~ s/\A\Q$speaker\E(?: \([^)]*\))?: //;
        my $s=_song_question($line,$nick);
        my $prior=_song_detail($s);
        if ($prior) {
            $detail=$prior if $detail eq 'work';
            next;
        }
        next if is_acknowledgement($s);
        # Explicit music titles or a short identification clue only.
        # Stop on any intervening topic, even for the same participant.
        last unless $s =~ /\A(?:
            (?:maintenant\s+)?dans\s+la\s+chanson(?:\s+fran[çc]aise)?\s*,?\s*qui\s+est\s+(?:un[e]?\s+)?
            |(?:qui\s+(?:chante|chantait|a\s+chant[eé]|interpr[eè]te)|who\s+sings)\s+(?:(?:la\s+chanson|le\s+titre|the\s+song)\s+)?
            |(?:je\s+(?:te\s+)?parle\s+de\s+la\s+chanson|parle-moi\s+de\s+la\s+chanson)\s+
        )["«“]?\s*([\p{L}\p{M}’' -]{3,80}?)\s*["»”]?\z/x;
        my $title=clean($1);
        last if $title =~ /\b(?:mon|ma|mes|ici|pseudo|salon|secret|password|token|chez|priv[eé]|my|your)\b/;
        my $terms=_terms($title);
        last unless @$terms && @$terms<=8;
        my $target=$detail eq 'date' ? 'année de sortie' : 'interprètes duo';
        return {terms=>$terms,query=>qq{"$title" chanson $target},alternate=>"$title chanson $target"};
    }
    return $missing;
}

sub song_source_matches {
    my ($source,$terms)=@_;
    return 1 unless $terms;
    my $text=join ' ',map {clean($source->{$_},2400)} qw(title text url);
    return _hits($text,$terms)==@$terms;
}

# Match whole words in order, independently of accents and typography.
sub _phrase_key {
    my $s=NFD(lc($_[0]//''));
    $s =~ s/\p{M}+//g;
    return join ' ', $s =~ /[\p{L}\p{N}]+/g;
}
sub _contains_phrase {
    my ($text,$key)=@_;
    return index(' '._phrase_key($text).' '," $key ")>=0;
}
sub _quoted_target {
    my ($prompt,@queries)=@_;
    # Neither a provider invention nor one side of a comparison should
    # become a mandatory constraint on every result.
    $prompt =~ tr/«»“”/""""/;
    my @quotes=$prompt =~ /"([^"]+)"/g;
    return unless @quotes==1 && length($quotes[0])<=120;
    my $key=_phrase_key($quotes[0]);
    return unless @{_terms($key)}>=2;
    return $key if grep {_contains_phrase($_,$key)} @queries;
    return;
}

# Only constrain a quoted work when one unambiguous multiword name
# outside the quote also occurs alongside that work in a resolved query.
sub _quoted_name {
    my ($prompt,$phrase,@queries)=@_;
    $prompt =~ tr/«»“”/""""/;
    my @names;
    for my $side (split /"[^"]+"/,$prompt) {
        my @run;
        for my $word (split(/\s+/,NFC($side)), '') {
            if ($word =~ /\A\p{Lu}[\p{L}\p{M}’'-]+[,.!?]?\z/) {
                push @run,$word;
                next;
            }
            push @names,_phrase_key(join ' ',@run) if @run>=2;
            @run=();
        }
    }
    return unless @names==1 && length($names[0])<=100;
    return if _contains_phrase($phrase,$names[0]);
    return $names[0] if grep {
        _contains_phrase($_,$phrase) && _contains_phrase($_,$names[0])
    } @queries;
    return;
}

# Recover mononyms and lowercase names from independent factual drafts.
# A model vote alone cannot add an entity to the user's search.
sub _agreed_artist {
    my ($prompt,$phrase,$drafts,@queries)=@_;
    $prompt =~ tr/«»“”/""""/;
    my @outside=split /"[^"]+"/,$prompt;
    my %votes;
    for my $draft (@$drafts) {
        next unless ref($draft) eq 'HASH';
        my $provider=clean($draft->{provider},80);
        my $name=_phrase_key(clean($draft->{artist},101));
        next unless length($provider) && length($name)>=2 && length($name)<=100;
        next if _contains_phrase($phrase,$name);
        next unless grep {_contains_phrase($_,$name)} @outside;
        next unless grep {_contains_phrase($_,$phrase) && _contains_phrase($_,$name)} @queries;
        $votes{$name}{lc $provider}=1;
    }
    my @names=grep {keys(%{$votes{$_}})>=2} keys %votes;
    return @names==1 ? $names[0] : undef;
}

sub research_plan {
    my (%args)=@_;my $prompt=clean($args{prompt},500);
    my $date=_date($args{date})//strftime('%Y-%m-%d',gmtime(time));
    if (my $song=$args{song}) {
        return {query=>$song->{query},alternate_query=>$song->{alternate},song_terms=>$song->{terms},
            as_of=>$date,end_date=>$date,kind=>'general',identifiers=>[],domains=>[],domain_mode=>'prefer'};
    }
    my (%seen,@queries);
    for my $draft (@{ref($args{drafts}) eq 'ARRAY'?$args{drafts}:[]}) {
        next unless ref($draft) eq 'HASH';my $query=clean($draft->{query},500);
        push @queries,$query if length($query) && !$seen{lc $query}++;
    }
    my $context='';
    if (ref($args{messages}) eq 'ARRAY' && @{$args{messages}}>1) {
        for my $message (reverse @{$args{messages}}[0..$#{$args{messages}}-1]) {
            next unless ref($message) eq 'HASH' && ($message->{role}//'') eq 'user';
            $context=clean($message->{content},500);
            $context =~ s/\Aspeaker\d+(?: \([^)]*\))?:\s*//;
            $context =~ s{https?://\S+}{}g;
            if (is_acknowledgement($context)) {$context='';next}
            last;
        }
    }
    my $followup=is_followup($prompt);
    my $fallback=clean(($followup && length($context)?"$context — ":'').$prompt,500);
    my $kind=research_kind($prompt);
    # Resolve short follow-ups from the previous user question only. Assistant
    # claims and model-proposed identifiers cannot replace the user's target.
    my $target=$prompt;
    if ($followup && length($prompt)<160 && length($context)) {
        $target="$context $prompt";$kind=research_kind($target);
    }
    my %ids;my @ids;
    while ($target =~ /\bCVE[- ](20\d{2})[- ](\d{4,10})\b/gi) {
        my $id="CVE-$1-$2";push @ids,$id unless $ids{$id}++;last if @ids>=3;
    }
    my $query=$queries[0]//$fallback;
    my $alternate=$queries[1]//$fallback;
    $alternate=$query unless length($alternate);
    if (@ids) {
        my $prefix=join(' ',@ids);
        for ($query,$alternate) {
            # Retain the exact requested CVE even when contributors return a
            # generic query or substitute a different vulnerability number.
            s/\bCVE[- ]20\d{2}[- ]\d{4,10}\b//gi;
            $_=clean("$prefix $_",500);
        }
    }
    my $period=lc $prompt;my $start;
    # Recency of the answer is not recency of the page's publication. Opening
    # hours, rules, prices and reference facts can use older official pages.
    my $publication_request=$period =~ /(?:actualité|actualite|\bnews\b|articles?|rapports?|reports?|études?|etudes?|studies|incidents?|\bcas\b|\bcases?\b|exemples?|examples?|publications?|publié|publie|published|paru|released|quoi de neuf|what.s new)/;

    my $days=$period =~ /(?:aujourd.hui|\btoday\b)/?0
        :$period =~ /(?:cette semaine|\bthis week\b)/?7
        :$period =~ /(?:ce mois|\bthis month\b|récent|recent|récemment|recemment)/?30:undef;
    if (defined($days) && $publication_request) {
        my ($y,$m,$d)=split /-/,$date;
        $start=strftime('%Y-%m-%d',gmtime(timegm(0,0,12,$d,$m-1,$y)-86400*$days));
    }
    my $end=$date;
    if ($period =~ /(?:publié(?:e|s|es)?|publie(?:e|s|es)?|paru(?:e|s|es)?|published|released)\s+(?:en|in)\s+(20\d\d)/
        && $1<=substr($date,0,4)) {
        my $year=$1;$start="$year-01-01";$end="$year-12-31";
        $end=$date if $end gt $date;
    }
    my @domains=grep {!ref($_) && /^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}$/i}
        @{ref($args{domains}) eq 'ARRAY'?$args{domains}:[]};
    @domains=map {lc $_} @domains;splice @domains,32 if @domains>32;
    my $topic=lc "$prompt $query";my @specific;
    @specific=qw(cyber.gouv.fr cybermalveillance.gouv.fr) if $topic =~ /(?:anssi|phishing|hameçonnage|cyber)/;
    @specific=qw(developers.openai.com platform.openai.com) if $topic =~ /\bopenai\b/;
    @specific=qw(insee.fr) if $topic =~ /\binsee\b/;
    @specific=qw(cern.ch) if $topic =~ /\bcern\b/;
    @specific=qw(nasa.gov) if $topic =~ /\bnasa\b/;
    my %configured=map {$_=>1} @domains;
    @specific=grep {$configured{$_}} @specific;
    @specific=grep {$configured{$_}} qw(cve.org nvd.nist.gov cisa.gov cert.ssi.gouv.fr) if $kind eq 'cve';
    my @resolved=@queries;
    splice @resolved,2 if @resolved>2;
    my $phrase=!@ids && @resolved ? _quoted_target($prompt,@resolved) : undef;
    my $name=$phrase ? _quoted_name($prompt,$phrase,@resolved) : undef;
    $name=_agreed_artist($prompt,$phrase,$args{drafts},@resolved) if $phrase && !$name;
    return {query=>$query,alternate_query=>$alternate,as_of=>$date,end_date=>$end,
        kind=>$kind,identifiers=>\@ids,domain_mode=>'prefer',
        ($name ? (quoted_name=>$name) : ()),
        ($phrase ? (quoted_target=>$phrase) : ()),
        # Only resolved queries are comparable to search excerpts. A raw
        # fallback may be a short IRC fragment or in another language.
        (@queries ? (resolved_queries=>@queries>1?2:1) : ()),
        (defined($start)?(start_date=>$start):()),domains=>@specific?\@specific:\@domains};
}
sub select_sources {
    my ($rows,$plan,$off_topic)=@_;return [] unless ref($rows) eq 'ARRAY' && ref($plan) eq 'HASH';
    my $terms=_terms($plan->{query});my @candidates;my %best;my $index=0;
    my @lookups=([$plan->{query},$terms]);
    if (($plan->{resolved_queries}//0)>1 && length($plan->{alternate_query}//'')) {
        push @lookups,[$plan->{alternate_query},_terms($plan->{alternate_query})];
    }
    for my $row (@$rows) {
        last if $index++>=20;
        next unless ref($row) eq 'HASH';my $url=safe_url($row->{url});
        next unless $url;
        my $text=clean($row->{content}//$row->{text},2000);
        next unless length($text)>=40;
        my $rawdate=$row->{published_date}//$row->{date};
        my $date=_date($rawdate);
        next if defined($date) && ($date gt ($plan->{end_date}//$plan->{as_of}) || $date gt $plan->{as_of}
            || (defined($plan->{start_date}) && $date lt $plan->{start_date}));
        my $title=clean($row->{title},140);my ($host)=$url =~ m{^https?://([^/]+)}i;
        next unless song_source_matches({title=>$title,text=>$text,url=>$url},$plan->{song_terms});
        if (@{$plan->{identifiers}||[]}) {
            my $identity="$title $text $url";
            next unless grep {$identity =~ /(?<![A-Za-z0-9])\Q$_\E(?![A-Za-z0-9])/i} @{$plan->{identifiers}};
        }
        my $phrase=$plan->{quoted_target};
        my $name=$plan->{quoted_name};
        if (($phrase && !_contains_phrase($title,$phrase) && !_contains_phrase($text,$phrase))
            || ($name && !_contains_phrase($title,$name) && !_contains_phrase($text,$name))) {
            $$off_topic=1 if $off_topic;
            next;
        }
        $host=lc($host//'');$host =~ s/^www\.//;
        my $primary=grep {$host eq $_ || $host =~ /\.\Q$_\E\z/} @{$plan->{domains}||[]};
        my ($hits,$matched)=(0,$plan->{query});
        for my $lookup (@lookups) {
            my ($query,$words)=@$lookup;
            my $count=_hits("$title $text",$words);
            # Count a normalized phrase match even if both words lost accents.
            $count=2 if $phrase && $count<2 && _contains_phrase($query,$phrase);
            next unless $count>$hits;
            # A URL can corroborate a project or organisation but never
            # establish relevance by itself. Score each query independently.
            next if $plan->{resolved_queries} && @$words>=3 && $count<2
                && _hits("$title $text $url",$words)<2;
            ($hits,$matched)=($count,$query);
        }
        if (!$hits && $plan->{resolved_queries} && !@{$plan->{identifiers}||[]}
            && grep {@{$_->[1]}} @lookups) {
            $$off_topic=1 if $off_topic;
            next;
        }
        my $score=8*$hits+($primary?5:0)+(defined($date)?3:0);
        my $candidate={url=>$url,title=>$title,text=>$text,date=>$date//'',
            kind=>'search_excerpt',date_status=>defined($date)?'dated':'unknown',retrieved=>$plan->{as_of},
            _score=>$score,_host=>$host,_index=>$index,_hits=>$hits,_matched_query=>$matched};
        $best{$url}=$candidate if !exists($best{$url}) || $score>$best{$url}{_score}
            || ($score==$best{$url}{_score} && ($date//'') gt $best{$url}{date});
    }
    @candidates=values %best;
    @candidates=sort {$b->{_score}<=>$a->{_score} || $b->{date} cmp $a->{date}
        || $a->{_index}<=>$b->{_index}} @candidates;
    my (%hosts,@selected,@deferred);
    for my $row (@candidates) {
        if (($hosts{$row->{_host}}//0)>=2) {push @deferred,$row;next}
        $hosts{$row->{_host}}++;push @selected,$row;
        last if @selected>=3;
    }
    push @selected,shift @deferred while @selected<3 && @deferred;
    for my $i (0..$#selected) {$selected[$i]{id}=$i+1}
    return \@selected;
}
sub select_passages {
    my ($raw,$query,$search_excerpt,$phrase,$name)=@_;return '' unless defined($raw) && !ref($raw);
    # Preserve complete relevant sentence/paragraph fragments instead of
    # feeding only a site's navigation and first 5000 characters.
    $raw=substr($raw,0,40_000);my $terms=_terms($query);my @parts;my $index=0;
    for my $part (split /(?:\n+|(?<=[.!?])\s+)/,$raw) {
        next unless length $part;
        while (length($part)>900) {my $piece=substr($part,0,900,'');push @parts,{text=>clean($piece,900),index=>$index++}}
        $part=clean($part,900);next unless length $part;
        push @parts,{text=>$part,index=>$index++};
    }
    if ($phrase) {
        @parts=grep {_contains_phrase($_->{text},$phrase)
            && (!$name || _contains_phrase($_->{text},$name))} @parts;
        return '' unless @parts;
    }
    $_->{hits}=_hits($_->{text},$terms)+($phrase?1:0) for @parts;
    unless (grep {$_->{hits}} @parts) {
        return '' if defined($search_excerpt) && @$terms;
        return clean($raw,5000);
    }
    @parts=sort {$b->{hits}<=>$a->{hits} || $a->{index}<=>$b->{index}} @parts;
    my (@chosen,$length);
    for my $part (@parts) {
        last unless $part->{hits};
        next if ($length//0)+length($part->{text})+3>5000;
        push @chosen,$part;$length+=length($part->{text})+3;
        last if @chosen>=6;
    }
    @chosen=sort {$a->{index}<=>$b->{index}} @chosen;
    my $excerpt=join(' … ',map {$_->{text}} @chosen);
    # Compare the actual output, not the page before the passage limit. A page
    # can mention a query term in its navigation while losing another useful
    # term present in the search excerpt.
    return '' if defined($search_excerpt)
        && grep {_hits($search_excerpt,[$_]) && !_hits($excerpt,[$_])} @$terms;
    return $excerpt;
}
sub _literal {
    my $text=NFC(clean($_[0],6000));
    $text =~ tr/‘’/''/;$text =~ tr/“”/""/;
    return $text;
}
# Candidate values are hints, never evidence. Require different rows to
# mention different alternatives in isolation. Never match inside a word.
sub split_values {
    my ($values,$texts,$answer)=@_;
    return 0 unless $values && @$values>1 && @$texts>1;
    my %found;
    my $reply=defined($answer) ? lc _literal($answer) : undef;
    for my $text (@$texts) {
        my $line=lc _literal($text);
        my @hits=grep { $line =~ /(?<![\p{L}\p{N}])\Q$_\E(?![\p{L}\p{N}])/ } @$values;
        next unless @hits==1;
        my $value=$hits[0];
        next if defined($reply) && $reply !~ /(?<![\p{L}\p{N}])\Q$value\E(?![\p{L}\p{N}])/;
        $found{$value}=1;
    }
    return keys(%found)>1;
}
sub validate_support {
    my ($parsed,$cited)=@_;
    return 'missing' unless ref($parsed) eq 'HASH'
        && exists($parsed->{support}) && exists($parsed->{basis});
    return 'invalid' unless !ref($parsed->{basis}) && defined($parsed->{basis})
        && $parsed->{basis} =~ /\A(?:supported|partial|insufficient|conflicting|distinct)\z/
        && ref($parsed->{support}) eq 'ARRAY' && @{$parsed->{support}}<=2;
    return 'missing' unless @{$parsed->{support}};
    my %source=map {$_->{id}=>$_} @$cited;my %seen;
    for my $anchor (@{$parsed->{support}}) {
        return 'invalid' unless ref($anchor) eq 'HASH'
            && defined($anchor->{source_id}) && !ref($anchor->{source_id})
            && $anchor->{source_id} =~ /^[1-3]$/ && exists($source{$anchor->{source_id}})
            && !$seen{$anchor->{source_id}}++ && defined($anchor->{quote}) && !ref($anchor->{quote})
            && length($anchor->{quote})>=12 && length($anchor->{quote})<=240;
        my $needle=_literal($anchor->{quote});my $hay=_literal($source{$anchor->{source_id}}{text});
        return 'mismatch' unless length($needle)>=12 && index($hay,$needle)>=0;
    }
    return 'missing' if grep {!$seen{$_->{id}}} @$cited;
    return undef;
}
1;
