package Mediabot::AI::MetaPolicy;
use strict;
use warnings;
use Mediabot::IRC::CaseMapping qw(fold_irc);
use utf8;
use Exporter 'import';
use Mediabot::AI qw(normalize_provider);
our @EXPORT_OK = qw(contextual_who disputes_answer social_cue settings fold clean safe_url wants_web research_kind research_needed intent_route is_followup is_acknowledgement parse_object);
use JSON::PP ();

sub fold { return fold_irc($_[0]); }
sub clean {
    my ($s, $max) = @_;
    return '' unless defined($s) && !ref($s);
    $s =~ s/\x03\d{0,2}(?:,\d{1,2})?//g;
    $s =~ s/[\x00-\x1f\x7f]+/ /g;
    $s =~ s/\s+/ /g; $s =~ s/^\s+|\s+$//g;
    return substr($s, 0, $max // 4000);
}
sub safe_url {
    my ($url) = @_;
    return undef unless defined($url) && !ref($url) && length($url) <= 2048;
    return undef unless $url =~ m{\Ahttps?://([a-z0-9.-]+)(/[^\s\x00-\x1f]*)?\z}i;
    my $host = lc $1;
    return undef unless $host =~ /^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}$/;
    return undef if $host =~ /(?:^|\.)(?:localhost|local|internal|invalid|onion)$/;
    return "$url";
}
sub parse_object {
    my ($text,$depth) = @_;
    return undef unless defined($text) && !ref($text) && length($text) <= 30_000;
    $text =~ s/^\s*\x60{3}(?:json)?\s*\n?//; $text =~ s/\n?\x60{3}\s*$//;
    my $obj = eval {
        my $json=JSON::PP->new;
        $json->max_depth($depth) if defined $depth;
        $json->decode($text);
    };
    return ref($obj) eq 'HASH' ? $obj : undef;
}
sub is_followup {
    my $s=lc clean($_[0],500);
    return $s =~ /(?:\A(?:et\b|and\b|what about\b|qu.en est|pour (?:celui|celle|eux)|under\b)|\b(?:celui|celle|ceux|celles|leurs|those|these|its|them|ça|cela)\b)/ ? 1:0;
}
# Share the affirmative subset without treating greetings or refusals
# as agreement with the previous turn.
my $assent=qr/(?:ok(?:ay)?|oui|yes|parfait|super|très bien|tres bien|bien reçu|bien recu|d.accord|got it|great|nice|c.est (?:parfait|clair|bien)|ça (?:marche|roule))/;
sub brief_assent {
    my ($line)=@_;
    return length($line)<=24 && $line =~ /\A$assent\s*[!.,)]*\z/i ? 1:0;
}
sub is_acknowledgement {
    my $s=lc clean($_[0],2000);
    $s =~ s/\A[¿¡]+//;
    my $social=qr/(?:salut|bonjour|bonsoir|hello|hi|hey|coucou|merci(?: beaucoup| pour (?:ta|votre|la) réponse)?|thanks(?: a lot| for (?:your|the) answer)?|thank you|ça va|comment vas.tu|tu vas bien|how are you|how.s it going|tu es là|are you there|$assent|non|no|je te remercie|j.ai compris|hallo|guten (?:tag|morgen|abend)|wie geht(?:[’']?s| es (?:dir|euch|ihnen))|gut(?: und (?:du|dir))?|danke|hola|buenos días|buenas noches|qu[eé] tal|c[oó]mo est[aá]s|ciao|buongiorno|come stai)/;
    return $s =~ /\A$social(?:[\s!?.,:;]+$social)*\s*[!?.,:;)]*\z/ ? 1:0;
}
# A polite lead-in changes neither the task nor which words are its payload.
my $transform_request = qr/\A(?:
    traduis|traduire|translate|corrige|correct|reformule|rewrite|résume|resume|summari[sz]e
    |(?:peux[- ]tu|pourrais[- ]tu|tu\s+peux|tu\s+pourrais|(?:can|could|would)\s+you)\s+(?:please\s+)?
        (?:(?:me|m[’'])\s*)?(?:traduire|corriger|reformuler|résumer|resumer|translate|rewrite|summari[sz]e)
)\b/x;
sub _instruction {
    my $s=lc clean($_[0],2000);
    # A supplied transformation payload is data. Words such as "today" or
    # "sources" inside the text to translate must not become a web request.
    if ($s =~ $transform_request) {
        $s =~ s/["«“][^"»”]+["»”]//g;
        $s =~ s/(?:\A|\s)'[^']+'(?=\s|[?!.,;:]|\z)/ /g;
        if ($s =~ /\A(.+?):\s+(.+)\z/s && $2 !~ m{\Ahttps?://\S+\z}) {return $1}
    }
    return $s;
}
my $SOURCE_FEEDBACK=qr/\A(?:franchement\s+)?(?:(?:tes|vos)\s+sources\s+sont|your\s+sources\s+are)\s+
    (?:merdiques|pourries|nulles|mauvaises|hors[\s-]sujet|excellentes|bad|terrible|off[\s-]topic|great)\s*[.!?]*\z/ix;

sub _external_request {
    my $s=_instruction($_[0]);
    return 0 if $s =~ $SOURCE_FEEDBACK;
    return $s =~ m{https?://|(?:sur (?:le )?(?:web|net|internet)|\b(?:web search|recherche web|google|look up|lookup)\b)|\b(?:cite|citer|citations?)\b|\b(?:avec|with|tes|vos|your|des|les|the)\s+(?:sources|références|references)\b|\b(?:provide|include|donne|fournis|ajoute)\b.*\b(?:sources|références|references)\b|\b(?:vérifie|verifie|verify|check)\b.*\b(?:officiel|official|site|faits?|facts?)\b} ? 1:0;
}
sub _external_facts {
    my $s=_instruction($_[0]);
    return 1 if _external_request($_[0]);
    return $s =~ /(?:\bcve[- ]20\d{2}[- ]\d{4,10}\b|\b(?:actuel\w*|current|latest|recent\w*|récent\w*|aujourd.hui|today|news|actualité\w*|actualite\w*|derni[eè]r\w*|horaires?|timetable|tarifs?|prices?|prix|co[uû]te|costs?|versions?|release|candidats?|candidates?|président\w*|president\w*|élection\w*|election\w*|météo|meteo|weather|bourse|bitcoin\w*|cryptomonnaie\w*|exchange rate|taux de change|posologie|dosages?|médicaments?|medicaments?|medication|médical\w*|medical|sympt[oô]mes?|symptoms?|traitements?|treatments?|dangereu\w*|dangerous|santé|sante|health|juridique|legal|imp[oô]ts?|taxes?|invest\w*)\b)/ ? 1:0;
}
# The bot's understanding can only be assessed in the conversation.
# Require a comprehension verb and no object beyond the exchange itself.
# A bare "are you sure?" can still refer to a fact requiring verification.
sub _understanding_check {
    my ($s)=@_;
    $s =~ tr/’/'/;
    my $sure=qr/(?:tu\s+es|t'es|es-tu)\s+(?:vraiment\s+)?(?:s[uû]re?|certaine?)/;
    my $fr=qr/(?:vraiment|bien|enfin|tout|maintenant|cette\s+fois(?:-ci)?|mieux)/;
    my $en=qr/(?:really|actually|finally|now|yet|this\s+time|fully)/;
    return $s =~ /\A
        (?:(?:bon|alors|donc|well|so|ok|okay)[,\s]+)?
        (?:
            (?:(?:est-ce\s+que|je\s+(?:sens|pense|crois|vois)\s+que)\s+)?
            (?:
                (?:$sure\s+d'avoir|(?:$sure\s+que\s+)?(?:tu\s+as|t'as|as-tu))\s+(?:$fr\s+){0,3}(?:compris|pig[eé]|capt[eé]|saisi)
                |(?:$sure\s+que\s+)?tu\s+(?:me\s+suis|(?:me\s+)?(?:comprends|piges|captes|saisis))
            )
            (?:\s+(?:ce\s+que\s+je\s+(?:dis|veux\s+dire)|le\s+message|la\s+consigne|ma\s+(?:blague|vanne)))?
            (?:,?\s+(?:$fr|hein|ou\s+pas)){0,2}
          |
            (?:(?:i\s+(?:think|feel|guess|see)|(?:are\s+)?you(?:'re)?\s+(?:really\s+)?(?:sure|certain))
                \s+(?:that\s+)?)?
            (?:(?:do|did|have|can)\s+)?you(?:'ve)?\s+(?:(?:have|$en)\s+){0,3}
            (?:understand|understood|follow|get|got|catch|caught)
            (?:\s+(?:me|it|that|my\s+joke|the\s+(?:point|message)|what\s+i\s+(?:mean|meant|said)))?
            (?:,?\s+(?:$en|right)){0,2}
        )\s*[.!?…]*\z/x ? 1:0;
}

sub _personal_context {
    my ($s)=@_;
    return 1 if _understanding_check($s);
    # Personal recall is conversation context, not a public search target.
    # 'mon code Python' and 'my name server' are ordinary factual requests.
    return 1 if $s =~ /(?:\b(?:mot (?:repère|repere)|repère|repere|code (?:secret|repère|repere)|keyword|codeword)\b)/
        && $s =~ /(?:\b(?:mon|ma|mes|my|our|ton|ta|your)\b|confirme|confirm|retiens|remember)/;
    return 1 if $s =~ /(?:\b(?:je (?:m.appelle|suis né)|mon (?:nom|prénom|prenom|surnom) est|my (?:name|nickname) is)\b|\b(?:t.ai dit|je viens de dire|did i (?:say|tell)|i just (?:said|told)|remember my)\b)/;
    return 1 if $s =~ /\A(?:my word (?:is|was)|what is my word|mon mot (?:est|était|etait))\b/;
    return 1 if $s =~ /\A(?:quel est mon (?:nom|prénom|prenom|surnom)|what is my (?:name|nickname)|tu (?:te souviens|me connais)|do you remember)\b/;
    return 0;
}
# Object pronouns point back to supplied material. Preserve the requested
# language and register; do not turn the language name into a search topic.
sub _rewrite_followup {
    my ($s)=@_;
    return 0 if _external_facts($s) || $s =~ /\b(?:cherche|v[eé]rifie|cite|sources?|search|verify|look\s+up)\b/;
    return $s =~ /\A(?:
        (?:tu\s+(?:peux|pourrais|veux)|(?:peux|pourrais|veux)[ -]tu)\s+
        (?:me\s+)?(?:l['’](?:[eé]crire|exprimer|adapter)|(?:le|la|les|[çc]a)\s+
            (?:r[eé][eé]crire|r[eé]diger|traduire|reformuler|dire|faire|mettre|transcrire|raconter))
        |(?:[eé]cris|r[eé][eé]cris|traduis|reformule|r[eé]dige|dis|fais|mets)[ -](?:le|la|les|[çc]a)
        |(?:(?:can|could|would)\s+you\s+)?(?:write|rewrite|translate|rephrase|say)\s+(?:it|that|this)
    )\b/ix ? 1:0;
}
sub _conversation_only {
    my ($s)=@_;
    return 1 if _rewrite_followup($s);
    return 1 if !length($s) || is_acknowledgement($s) || _personal_context($s);
    return 1 if $s =~ $transform_request;
    return 1 if $s =~ /\A(?:écris|ecris|rédige|redige|invente|raconte|write|compose|invent)\b/;
    return 1 if $s =~ /\A(?:peux.tu|tu peux|tu pourrais|can you|could you|would you)\s+(?:(?:me|m[’'])\s*)?(?:écrire|ecrire|rédiger|rediger|inventer|raconter|write|compose|invent)\b/;
    return 1 if $s =~ /\A[\d\s.,+*\/()^%=-]+[?]?\z/;
    return 1 if $s =~ /\A(?:calcule|calculer|calculate|compute|combien font)\s+[\d\s.,+*\/()^%=-]+[?]?\z/;
    # A numeric word problem can describe weights or money without asking for
    # health/market advice. It must contain supplied operands, a calculation
    # question and arithmetic operations; external advice keeps its own route.
    my @numbers=$s =~ /(?<![\p{L}\p{N}])[+-]?\d+(?:[.,]\d+)?/g;
    return 1 if @numbers>=2 && !_external_facts($s)
        && $s =~ /(?:\b(?:combien|calcule|calculer|calculate|compute|how many|how much|cycles?|total)\b)/
        && $s =~ /(?:\b(?:perds?|perd(?:s|re|u)?|gagne\w*|repren\w*|reprends?|ajout\w*|retir\w*|moins|plus|lose|loses|lost|gain|regain|add|subtract)\b|[+*\/=])/;
    my $unit=qr/(?:km|m|cm|mm|mètres?|m[eè]tres?|kilom[eè]tres?|miles?|kg|g|grammes?|kilogrammes?|lb|lbs|pounds?|litres?|liters?|ml|cl|celsius|fahrenheit)/;
    return 1 if $s =~ /\A(?:convertis|convert|convertir)\s+[+-]?[\d.,]+\s*$unit\s+(?:en|in|to)\s+$unit\s*[?.]?\z/;
    return 0;
}
sub research_kind {
    my $s=lc clean($_[0],2000);
    return 'general' if _personal_context($s) || (_conversation_only($s) && !_external_facts($s));
    return 'cve' if $s =~ /\bcve[- ]20\d{2}[- ]\d{4,10}\b/;
    return 'software' if $s =~ /(?:logiciel|\bsoft\b|software|\bapp(?:lication)?s?\b|\boutil|\btools?\b|programme|alternative)/
        && $s =~ /(?:gratuit|free|open.?source|libre|recommand|recommend|conseill|conseil|meilleur|\bbest\b|alternativ|quel|which|what|choisir|choos)/;
    return 'documentation' if $s =~ /(?:document(?:ation)?|\bapi\b|\bconfigur\w*|\binstall\w*)/
        && $s =~ /(?:comment|how|syntaxe|syntax|param[eè]tre|parameter|option|officiel|official|vérif|verif|check|cherch|search|\bfind\b)/;
    return 'lookup' if $s =~ /(?:sur (?:le )?(?:web|net|internet)|\b(?:google|recherche web|web search)\b|\b(?:cherche|recherche|vérifie|verifie|search|look up|lookup)\b)/;
    # A factual question may be timeless and still need a search. Do not make
    # users add 'recent', a CVE number or an explicit search command.
    return 'lookup' if $s =~ /\A(?:à quoi|a quoi|qui|que|quoi|quel(?:le)?s?|où|ou se|comment|pourquoi|combien|quand|qu.est.ce|est.ce que|what|who|where|which|how|why|when|can you (?:tell|find|explain|recommend)|peux.tu (?:me )?(?:dire|trouver|expliquer|conseiller))\b/;
    return 'lookup' if $s =~ /\A(?:donne.moi|explique|décris|decris|détaille|detaille|tell me|explain|describe|find me|recommend)\b/;
    return 'lookup' if $s =~ m{https?://}i;
    return 'general';
}
# A request for an effect on the speaker ("tu vas me faire ... ?",
# "can you make me ...?") has no external subject when it ends with
# the action. Keep complements, mixed requests and facts on the normal
# path. Do not rely on a list of punchlines or on a provider quorum.
sub _personal_challenge {
    my ($s)=@_;
    return 0 if !defined($s) || length($s)>160;
    $s=lc $s;
    $s =~ tr/’/'/;
    return 0 if _external_facts($s);
    $s =~ s/\A(?:alors|allez|bon|well|so|come\s+on)[,\s]+//;
    $s =~ s/\s*[?!.…]+\z//;
    return 0 if $s =~ /[?!.,:;0-9]/;
    my $when=qr/(?:maintenant|enfin|encore|un\s+peu|cette\s+fois(?:-ci)?|vraiment|now|finally|again|this\s+time|for\s+once|really|please)/;
    $s =~ s/(?:\s+$when){1,2}\z//;
    return 1 if $s =~ /\A(?:
        (?:(?:tu\s+(?:vas|peux|pourrais|veux)|(?:vas|peux|pourrais|veux)-tu)
          \s+(?:$when\s+)?(?:me|nous)\s+faire
          |fais-(?:moi|nous))
        \s+(?:$when\s+)?[\p{L}-]+(?:er|ir|re)
    )\z/x;
    return 1 if $s =~ /\A(?:tu\s+(?:vas|peux|pourrais|veux)|(?:vas|peux|pourrais|veux)-tu)
        \s+(?:$when\s+)?(?:me\s+|m'|nous\s+)
        (?:surprendre|impressionner|[eé]pater|bluffer|amuser|divertir|[eé]blouir|faire\s+rire)\z/x;
    return $s =~ /\A(?:(?:can|could|will|would|are)\s+you\s+(?:going\s+to\s+|gonna\s+)?|you(?:'ll|'re\s+going\s+to)\s+)?
        (?:$when\s+)?(?:make\s+(?:me|us)\s+(?:$when\s+)?(?:laugh|smile|dream|blush|giggle|grin|chuckle|swoon|cry|gasp|happy|proud|daydream)
        |(?:impress|surprise|amaze|entertain|amuse|wow|dazzle|astonish)\s+(?:me|us)
        |blow\s+(?:my|our)\s+mind[s]?)\z/x ? 1:0;
}

sub wants_web {
    my $s=lc clean($_[0],2000);
    return 0 if _personal_challenge($s) || _personal_context($s) || (_conversation_only($s) && !_external_facts($s));
    return 0 if _statement_without_request($s);
    # Addressed informational requests are researched by default, including
    # fragments and informal wording. Topic profiles tune research, not access
    # to it. Contributors may additionally request verification for local tasks.
    return $s =~ /[\p{L}\p{N}]/ ? 1:0;
}

# A standalone announcement may carry discourse markers before, inside
# or after it. Never discard arbitrary words or the rest of the line.
my $announcement_marker=qr/(?:maintenant|enfin|[aà]\s+pr[eé]sent|l[aà]|vraiment|bel\s+et\s+bien|donc|bien|justement|pour\s+de\s+bon)/;
# Correcting a previous search is a conversational turn. Match complete
# clauses so a new question after the correction still gets its own route.
sub _search_feedback {
    my ($s)=@_;
    my $comment=qr/(?:(?:it|that|this)\s+was|it's|that's)\s+(?:just\s+|only\s+)?a\s+(?:remark|comment|joke)/;
    my $no_lookup=qr/(?:
        (?:i\s+(?:didn't|did\s+not)\s+ask\s+for|i\s+(?:don't|do\s+not)\s+need|no\s+need\s+for)
        \s+(?:a\s+|any\s+)?(?:sources?|citations?|links?|(?:web\s+)?search|research)
        |not\s+a\s+(?:(?:web\s+)?search|question|request\s+for\s+sources)
        |(?:please\s+)?(?:don't|do\s+not)\s+(?:google\s+(?:it|that)|search\s+the\s+web)
    )/x;
    return 1 if $s =~ /\A(?:$comment|i\s+was\s+(?:only\s+|just\s+)?(?:joking|kidding)|$no_lookup)
        (?:[\s,;.!]+$no_lookup){0,3}\s*[.!…]*\z/x;
    my $remark=qr/(?:c'(?:est|[eé]tait)|je\s+faisais)\s+(?:juste\s+|simplement\s+)?une\s+(?:remarque|blague|vanne|boutade|r[eé]flexion)/;
    my $negative=qr/(?:
        pas\s+une\s+(?:demande\s+de\s+)?(?:recherche|question)
        |(?:(?:je\s+n'ai|j'ai)\s+)?pas\s+besoin\s+de\s+(?:sources?|recherches?|liens?)
        |(?:je\s+n'ai|j'ai)\s+pas\s+demand[eé]\s+(?:de\s+|une\s+)(?:sources?|recherche)
        |(?:ne\s+)?cherche\s+pas\s+sur\s+(?:le\s+web|internet)
    )/x;
    return $s =~ /\A(?:non[,\s]+)?(?:$remark|$negative)(?:[\s,;.!]+$negative){0,3}\s*[.!…]*\z/ ? 1:0;
}

# A short statement about the bot can contain invented words. The noun
# itself is never evidence that the speaker asked for a dictionary lookup.
sub _direct_remark {
    my ($s)=@_;
    return 0 if $s =~ /\b(?:et|puis|cherche|v[eé]rifie|explique|donne|d[eé]finition|signifie|sources?|traduis|pourquoi|comment|quel\w*|combien|quand|est-ce|dis-moi)\b/;
    return $s =~ /\A(?:toi,?\s+)?(?:tu\s+(?:sens|pues|ressembles\s+[aà]|as\s+l'air|fais\s+penser\s+[aà])|t'as\s+l'air)
        \s+(?:[\p{L}'-]+\s+){0,5}[\p{L}'-]+\s*[.!…]*\z/x ? 1:0;
}

# Distinguish feedback about our own exchange from a request about a
# public topic. Require both the addressee and an interaction cue. A joke
# mentioned in a title, a quote or a second request is not enough.
sub _conversation_feedback {
    my ($s)=@_;
    my $fr_time=qr/(?:maintenant|enfin|cette\s+fois(?:-ci)?|[aà]\s+pr[eé]sent|toujours|un\s+jour|mieux|bien|vraiment|encore)/;
    my $fr_subject=qr/(?:(?:mes|tes|nos|ta|ma|cette|la|le|mon|ton|notre)\s+|l')
        (?:vannes?|blagues?|plaisanteries?|boutades?|humour|sarcasme|ironie|second\s+degr[eé]|jeux?\s+de\s+mots?|r[eé]partie|chute|clin\s+d'oeil)/x;
    my $en_time=qr/(?:now|finally|this\s+time|at\s+last|by\s+now|still|really|actually|better|even|yet|again)/;
    my $en_subject=qr/(?:my|your|our|the|that|this)\s+
        (?:jokes?|humou?r|sarcasm|irony|banter|puns?|punchlines?|sense\s+of\s+humou?r|wisecracks?)/x;
    # Bound both ends. An additional request or a title changes the meaning.
    return $s =~ /\A
        (?:(?:bon|alors|well|ok|okay)[,\s]+)?
        (?:
            (?:(?:j'esp[eè]re|je\s+(?:pense|crois|vois))\s+que\s+|est-ce\s+que\s+)?
            (?:$fr_time,?\s+){0,2}
            (?:tu\s+(?:(?:ne\s+)?(?:vas|sais|peux|as|n'as)\s+)?|t'as\s+)
            (?:$fr_time\s+){0,2}
            (?:comprend\w*|compren\w*|compris|pige\w*|capt\w*|saisi\w*|rates?|rat[eé]|reconna\w*|appr[eé]ci\w*|aim\w*)
            \s+(?:(?:pas|plus|jamais|$fr_time)\s+){0,2}$fr_subject
            (?:,?\s+(?:$fr_time|hein|toi)){0,2}
          |
            (?:(?:i\s+(?:hope|think|guess|see)(?:\s+that)?|hopefully|do|did|can|will|have)\s+)?
            (?:$en_time,?\s+){0,2}you(?:'ll|'ve)?\s+
            (?:(?:can|will|have|don't|didn't|can't|never|$en_time)\s+){0,3}
            (?:get|got|understand|understood|catch|caught|miss(?:ed)?|recogni[sz]e|appreciate|enjoy|like)
            \s+$en_subject(?:,?\s+(?:$en_time|right|huh)){0,2}
        )\s*[.!?…]*\z/x ? 1:0;
}

# Only complete conversational turns can override contributor research votes.
# A trailing vocative may be the live IRC nick. Keep the original text for
# the writer and never strip an arbitrary person's name or a quoted payload.
sub social_cue {
    my ($args)=@_;
    my $s=lc clean($args->{prompt});
    return '' if length($s)>180;
    my $nick=$args->{bot_nick};
    if (defined($nick) && !ref($nick) && length($nick) && $s =~ /(?:,\s*|\s+\@)([^\s,!?\.]+)\s*[.!?…]*\z/) {
        my ($name,$offset)=($1,$-[0]);
        my $map=$args->{casemapping}//'ascii';
        $s=substr($s,0,$offset) if fold_irc($name,$map) eq fold_irc($nick,$map);
    }
    $s =~ tr/’/'/;
    $s =~ s/[\s.!?…]+\z//;
    my $ironic=$s =~ s/\s+\/s\z//;
    $s =~ s/[\s.!?…]+\z// if $ironic;
    return 'correction' if $s =~ /\A(?:(?:bravo|super|g[eé]nial),?\s+)?
        (?:t'as|tu\s+as)\s+(?:encore\s+)?(?:tout\s+compris\s+de\s+travers|r[eé]pondu\s+[aà]\s+c[oô]t[eé])\z/x;
    return 'tease' if $s =~ /\A(?:
        (?:bravo|merci|bien\s+jou[eé]|thanks|well\s+done),?\s+(?:sherlock|captain\s+obvious|capitaine\s+[eé]vidence)
        |(?:t'as|tu\s+as)\s+mang[eé]\s+un\s+clown(?:\s+ce\s+matin)?
        |(?:quelle\s+rapidit[eé]|merci\s+pour\s+ta\s+rapidit[eé])[,!… ]+j'ai\s+eu\s+le\s+temps\s+de\s+(?:me\s+)?(?:faire|prendre|boire)\s+un\s+caf[eé]
    )\z/x;
    return $ironic ? 'tease' : 'thanks' if $s =~ /\A(?:
        merci(?:\s+beaucoup)?(?:\s+pour\s+(?:ton\s+aide|tes\s+explications|le\s+coup\s+de\s+main)|,?\s+[çc]a\s+m'aide(?:\s+vraiment)?)?
        |thanks\s+for\s+your\s+help
    )\z/x;
    return $ironic ? 'tease' : 'ambiguous' if $s =~ /\A(?:
        (?:tr[eè]s|super|vraiment)\s+utile(?:\s+comme\s+r[eé]ponse)?
        |merci\s+pour\s+(?:ta|cette)\s+r[eé]ponse\s+(?:tr[eè]s|super|vraiment)\s+utile
        |quelle\s+rapidit[eé]|(?:t'es|tu\s+es)\s+un\s+g[eé]nie|very\s+helpful
    )\z/x;
    return '';
}

sub _addressed_chat {
    my ($prompt)=@_;
    my $s=_instruction($prompt);
    $s =~ tr/’/'/;
    return 1 if _personal_challenge($s) || _search_feedback($s) || _conversation_feedback($s);
    # A time word can qualify a greeting or a tease. Match the entire
    # utterance so a second question still goes through the factual guards.
    return 1 if $s =~ /\A(?:
        (?:comment\s+(?:vas-tu|tu\s+vas|[çc]a\s+va)|tu\s+vas\s+bien|[çc]a\s+va
          |tu\s+(?:dors|bosses|travailles)(?:\s+ou\s+tu\s+fais\s+semblant)?
          |alors,?\s+heureu(?:x|se)
          |(?:t'as|tu\s+as)\s+d[eé]cid[eé]\s+d'[eê]tre\s+(?:intelligent[e]?|dr[oô]le|sarcastique))
          (?:\s+aujourd'hui)?
        |(?:how\s+are\s+you(?:\s+doing)?|are\s+you\s+(?:awake|asleep|there|working))
          (?:\s+today)?
    )\s*[.!?]*\z/x;
    return 0 if _external_facts($prompt) || research_kind($prompt) =~ /\A(?:cve|software|documentation)\z/;
    return 1 if _direct_remark($s);
    # Standalone announcements before a test are conversational. Keep the
    # whole-line boundary: a title, an explanation or a query can follow.
    return 1 if $s =~ /\A(?:(?:bon|allez|alors|voil[aà]|$announcement_marker)[\s,!:]+){0,3}
        (?:(?:c'est|voici|voil[aà])\s+(?:$announcement_marker,?\s+){0,3}
            (?:le\s+moment|l'heure)\s+de\s+v[eé]rit[eé]
            (?:,?\s+$announcement_marker){0,2}
          |c'est\s+(?:parti|le\s+grand\s+jour)|on\s+va\s+voir\s+(?:[çc]a|ce\s+que\s+tu\s+vaux)
          |(?:it'?s|this\s+is)\s+the\s+moment\s+of\s+truth|here\s+we\s+go)
        \s*[.!?…]*\z/x;
    # Teasing the bot is a social act even when phrased as a question.
    # Require the whole construction so an attached request keeps its route.
    return 1 if $s =~ /\A(?:dis[,]?\s+)?(?:t'aimes?|tu\s+aimes?)\s+(?:bien\s+)?
        (?:faire\s+(?:le|la)\s+(?:malin[e]?|mariol[e]?|clown|pitre|fut[eé][e]?)|frimer|te\s+la\s+jouer)
        (?:\s*,?\s+(?:hein|toi|non|pas\s+vrai))?\s*[.!?]*\z/x;
    return 1 if $s =~ /\A(?:(?:je\s+(?:dis|pense|trouve)|j'dis)\s+(?:(?:juste|simplement)\s+)?que\s+)?
        (?:tu\s+es|t'es)\s+(?:(?:vraiment|encore)\s+)?(?:un[e]?|le|la)\s+
        (?:(?:sacr[eé]e?|vrai[e]?|petit[e]?|dr[oô]le\s+de)\s+)?
        (?:truand[e]?|filou|escroc|clown|mariol[e]?|farceur|rigolo|bandit|charlatan|guignol|blagueur)
        (?:\s+(?:en|[aà]\s+la|avec\s+un[e]?)\s+[\p{L}-]+(?:\s+[\p{L}-]+)?)?
        (?:,?\s+(?:toi|hein))?\s*[.!?]*\z/x;
    return 1 if $s =~ $SOURCE_FEEDBACK;
    # A request to change the bot's tone is itself a conversational turn.
    return 1 if $s =~ /\A(?:allez[ ,]+)?(?:sois|reste|r[eé]ponds?|parle)(?:[ -]moi)?\s+
        (?:(?:un\s+peu\s+)?plus\s+|(?:avec|sur)\s+un\s+ton\s+|comme\s+un\s+chatbot(?:\s+avec\s+un\s+ton\s+)?)?
        (?:sarcastique|ironique|mordant|naturel|dr[oô]le|comme\s+un\s+chatbot)(?:\s+stp)?\s*[.!?]*\z/x;
    return 1 if $s =~ /\A(?:encore\s+)?(?:tu\s+n'as|t'as|tu\s+as)\s+(?:encore\s+)?rien\s+trouv[eé]\s+de\s+fiable(?:\s+toi)?\s*[.!?]*\z/;
    # Match the conversational construction, including casual IRC spelling.
    # A title mention, quotation or independent question must still route normally.
    return 1 if $s =~ /\A(?:en faite?\s+)?(?:t'?es|tu es)\s+(?:chelou|louche|bizarre|dr[oô]le)(?:\s+toi)?\s*[.!?]*\z/;
    return 1 if $s =~ /\A(?:(?:[çc]a|sa)\s+tombe\s+bien(?:\s+[\w-]+)?\s*,\s*)?(?:quand\s+tu\s+[^?!]{1,80},\s*)?
        (?:(?:tu\s+(?:peux|pourrais)|(?:peux|pourrais)-tu)\s+fermer|ferme)\s+ta\s+(?:gueule|bouche)\s*[.!?]*\z/x;
    return 1 if $s =~ /\Atu\s+sais\s+qui\s+t'?a\s+(?:amen[eé]|ramen[eé]|invit[eé])\s+(?:ici|[aà]\s+ce\s+d[iî]ner)(?:\s+[\w-]+)?\s*[.!?]*
        (?:\s*et\s+ce\s+que\s+(?:[çc]a|sa)\s+veu[tx]\s+dire\s*[.!?]*)?\z/x;
    return 1 if $s =~ /\Atu me dis que tu es l[aà] pour [^?!.]{1,100}[.!?]*\z/;
    return 1 if $s =~ /\Atu penses? que ton (?:propri[eé]taire|cr[eé]ateur|admin) est [^?!.]{1,70}[.!?]*\z/;
    return 1 if $s =~ /\A(?:n'emp[eê]che que|je trouve que)\s+[^?!.,:]{1,75}\s+(?:est|[eé]tait)\s+(?:excellent[e]?|g[eé]nial[e]?|dr[oô]le|superbe)\s*[.!?]*\z/;
    return $s =~ /\Aaide[ -]moi(?: et fournis des informations utiles)?(?:\s+(?:stp|s'il te pla[iî]t))?\s*[.!?]*\z/ ? 1 : 0;
}

sub _room_chat {
    my ($prompt,$nicks)=@_;
    return 0 unless ref($nicks) eq 'ARRAY' && @$nicks;
    return 0 if _external_request($prompt);
    my $topic=_instruction($prompt);
    return 0 if _conversation_only($topic)
        || research_kind($topic) =~ /\A(?:cve|software|documentation)\z/;
    for my $nick (@$nicks) {
        # A leading nickname followed by a comma or colon may just address
        # someone. It does not make an independent question about the room.
        if ($topic =~ /\A\@?\Q$nick\E\s*[:,]\s*(.+)\z/i) {
            return 0 if research_kind($1) ne 'general';
        }
    }
    # Time words alone can describe this conversation. Factual signals such
    # as weather, versions, prices or medical questions still use research.
    $topic =~ s/\b(?:aujourd.hui|today)\b/ /g;
    $topic =~ s/\b(?:actuellement|currently)\b/ /g if $topic =~ /\Aimagine que\b/;
    return !_external_facts($topic);
}

# Elliptical edits apply only to the same speaker's last delivered reply.
# Match the entire cue so added facts or source requests take the usual path.
sub _brief_edit {
    my ($args)=@_;
    return 0 unless $args->{recent_reply} || $args->{recent_chat};
    return brief_edit_cue($args->{prompt});
}
sub brief_edit_cue {
    my $s=lc clean(shift);
    return $s =~ /\A(?:
        (?:explique[-\s]moi\s+[çc]a\s+autrement|reformule(?:\s+(?:[çc]a|ta\s+r[eé]ponse))?)
        |(?:fais\s+)?(?:encore\s+)?plus\s+(?:court|concis|simple)
        |(?:et\s+)?en\s+(?:fran[çc]ais|anglais|espagnol|allemand|italien|portugais)
        |(?:make\s+it\s+)?(?:shorter|simpler)
        |(?:and\s+)?in\s+(?:french|english|spanish|german|italian|portuguese)
    )(?:[,\s]+(?:stp|s['’]il\s+te\s+pla[iî]t|please))?\s*[.!?]*\z/x ? 1:0;
}

# Whole utterances only. Keep an attached topic or source request on
# the normal intent path. These cues never start an unsolicited exchange.
sub elaboration_cue {
    my ($s)=@_;
    return $s =~ /\A(?:et\s+)?(?:
        dis[-\s]m['’]en\s+(?:un\s+peu\s+)?plus
        |(?:tu\s+(?:sais|peux\s+me\s+dire)|sais[-\s]tu)\s+pourquoi
        |(?:je\s+(?:voudrais|veux)|j['’]aimerais)\s+(?:bien\s+)?le\s+savoir
        |tell\s+me\s+more|do\s+you\s+know\s+why
    )(?:\s+(?:stp|please))?\s*[.!?…]*\z/ix ? 1:0;
}

sub answer_cue {
    my ($s)=@_;
    return $s =~ /\A(?:je\s+(?:ne\s+)?sais\s+pas|j['’]en\s+sais\s+rien
        |aucune\s+id[eé]e|[aà]\s+toi\s+de\s+me\s+(?:le\s+)?dire
        |c['’]est\s+(?:bien\s+)?[çc]a|pas\s+vraiment|oui\s+vas[-\s]y
        |(?:tu\s+(?:ne\s+)?(?:r[eé]ponds|fonctionnes)|[çc]a\s+(?:ne\s+)?(?:marche|fonctionne))\s+(?:pas|plus)
        |i\s+don['’]t\s+know|you\s+tell\s+me)\s*[.!?…]*\z/ix ? 1:0;
}

sub _chat_followup {
    my ($args)=@_;
    return 0 unless $args->{recent_chat};
    my $s=lc clean($args->{prompt});
    $s =~ tr/’/'/;
    return 1 if elaboration_cue($s) || answer_cue($s);
    # A complete reaction only. Extra words, URLs or a second question
    # must keep the normal factual and explicit-source checks.
    return $s =~ /\A(?:
        (?:et\s+)?(?:toi(?:\s+alors)?|alors|apr[eè]s|pourquoi|ensuite)
        |(?:et\s+)?(?:comment\s+(?:[çc]a\s+se\s+fait|se\s+fait-il)\s+que\s+tu|pourquoi\s+tu)
            \s+(?:n'y\s+arrives?|y\s+arrives?|ne\s+r[eé]ussis|r[eé]ussis)\s+(?:toujours\s+)?(?:pas|jamais)
        |tu\s+(?:d[eé]connes|plaisantes|rigoles|te\s+(?:fous|moques)\s+de\s+moi)
        |c'est\s+une\s+(?:blague|vanne)|are\s+you\s+kidding(?:\s+me)?|is\s+this\s+a\s+joke
        |ah\s+bon|vraiment|s[eé]rieux|(?:tu\s+es|t'es)\s+s[uû]r[e]?|vas[ -]y|continue
        |(?:and\s+)?(?:you|why|then)|what\s+about\s+you|really|are\s+you\s+sure|go\s+on
    )\s*[.!?]*\z/x ? 1:0;
}

# Decide from the user's speech before consulting draft queries. A statement
# about the participants needs an information request to justify a lookup.
# Bare subjects (including "my name server") retain ordinary topic routing.
sub _statement_without_request {
    my $s=lc clean($_[0],2000);
    $s =~ tr/’/'/;
    return 0 if $s =~ /[?;:]|[.!]\s+\p{L}/;
    $s =~ s/\A(?:(?:bon|alors|allez|ok|well|so|now|cette\s+fois(?:-ci)?|this\s+time)[,\s]+){0,3}//;
    return 0 unless $s =~ /\A(?:
        (?:je|tu|nous|vous|on|i|you|we)\s+|(?:[jt]|you|we|i)'|
        (?:[çc]a|cela|ceci)\s+|c'(?:est|[eé]tait)\s+|
        (?:this|that|it)(?:'s|\s+(?:is|was|feels|seems|looks|sounds))\s+|
        (?:my|our|your|mon|ma|mes|ton|ta|tes|notre|nos)\s+
            (?:[\p{L}'-]+\s+){1,4}(?:has|have|is|was|are|were|est|sont|a|ont|[eé]tait)\s+
    )/x;
    return 0 if _external_facts($s) || research_kind($s) ne 'general';
    return _possible_reaction($s);
}

sub _possible_reaction {
    my ($s)=@_;
    return 0 if _conversation_only($s) || $s =~ /\b(?:
        peux|pourrais|sais|connais|veux|cherche\w*|dis|signifie|sources?|traduis
        |d[eé]finition|v[eé]rifie\w*|comment|pourquoi|quand|combien|quel\w*|lequel|o[uù]|qui|qu['’]est
        |demande\w*|demandais|aimerais|souhaite|renseigne\w*|montre\w*|donne\w*|expliqu\w*|confirm\w*
        |citation\w*|r[eé]f[eé]rence\w*|conseil\w*|recommand\w*|origine|know|tell|find|need|want|can
        |could|should|what|how|why|check|wonder\w*|curious|looking\s+for|would|please|show|give
        |explain|lookup|look\s+up|search|cite|verify|who|where|when|which|whether|recommend\w*
        |advice|advis\w*|mean\w*|define|translate|references?|provide|compare\w*
        |trouve[ -]moi|trouver|conna[iî]tre|savoir|recherche\w*|besoins?|voudr\w*|fournis\w*
        |help|information\w*|infos?|details?|suggest\w*|list|summari[sz]e|describe
    )\b/x;
    return 1;
}

# A pair of independently classified reactions also covers short replies
# without personal pronouns. Missing fields are not a social vote.
sub _reaction_votes {
    my ($args)=@_;
    my $drafts=$args->{drafts};
    return 0 unless ref($drafts) eq 'ARRAY' && @$drafts>=2;
    my $s=lc clean($args->{prompt});
    # A time adjunct can date a personal reaction. Require a complete
    # statement without it and still require independent reaction votes.
    # A bare date, another question or any remaining fact stays protected.
    my $statement = $s;
    if ($statement =~ s/\b(?:today|aujourd['’]hui)\b/ /g) {
        $statement =~ s/\A[\s,]+//;
        $s = clean($statement) if !_external_request($s) && _statement_without_request($statement);
    }
    return 0 if $s =~ /[?;:]|\d/ || length($s)>120 || _external_facts($s)
        || research_kind($s) ne 'general' || !_possible_reaction($s);
    my $votes=grep {($_->{speech_act}//'') eq 'reaction' && !$_->{needs_web}
        && ($_->{task_type}//'') eq 'conversation'} @$drafts;
    return $votes>=($args->{minimum}//2) && $votes*2>@$drafts;
}

# Let contributors identify the information missing from the conversation.
# A generated query is only a way to find it, never evidence of a need.
# Return undef for legacy drafts, local tasks and mandatory research paths.
sub _semantic_route {
    my ($args)=@_;
    my $drafts=$args->{drafts};
    return unless ref($drafts) eq 'ARRAY' && grep {exists $_->{external_fact}} @$drafts;
    my $s=$args->{prompt};
    return if _external_facts($s) || research_kind($s) =~ /\A(?:cve|software|documentation)\z/;
    return if _conversation_only(lc clean($s)) || _statement_without_request($s);
    my $minimum=$args->{minimum}//2;
    $minimum=2 if $minimum<2;
    my %votes;
    for my $draft (@$drafts) {
        my $task=$draft->{task_type}//'';
        if ($task eq 'factual' && $draft->{needs_web} && length clean($draft->{external_fact})) {
            ++$votes{research};
        } elsif (!$draft->{needs_web} && $task =~ /\A(?:translation|transformation|calculation)\z/) {
            ++$votes{$task};
        }
    }
    for my $route (qw(research calculation translation transformation)) {
        my $n=$votes{$route}//0;
        return $route eq 'research' ? 'research' : 'task' if $n>=$minimum && $n*2>@$drafts;
    }
    return 'chat';
}

# Only an explicit rejection, never a quote, conditional or tentative question.
sub disputes_answer {
    my $s=lc clean(shift);
    return 0 if $s =~ /\?\s*\z/;
    return $s =~ /\A(?:(?:non|no|mais)[,!\s]+)?
        (?:tu\s+(?:te\s+trompes|t['’]es\s+tromp[eé]e?)|c['’]est\s+faux
          |you(?:['’]re|\s+are)\s+wrong|you\s+got\s+that\s+wrong)\b
        (?!\s+(?:pas|peut-[eê]tre|si|if|about\s+me)\b)/x ? 1:0;
}

sub contextual_who {
    my $s=lc clean(shift);
    return $s =~ /\A(?:et\s+)?qui\s+(?:
        (?:ne\s+)?[a-zéèêàç]+ait\s+(?:pas|jamais)\b
        |.{1,100}\bpar\s+rapport\s+[aà]\s+ce\s+qu['’]on\s+a\s+d[eé]j[aà]\s+dit\b
    )/x ? 1:0;
}

sub _fact_followup {
    my ($args)=@_;
    my $s=lc clean($args->{prompt});
    return 0 unless contextual_who($s) || disputes_answer($s);
    return 0 if _personal_context($s) || _room_chat($s,$args->{room_nicks})
        || $s =~ /\b(?:ici|nous|salon|canal|chat|mon|ma|mes|ta|tes|my|our|here)\b/;
    return 1 if contextual_who($s);
    # A disagreement alone is feedback. A concrete attribution, date or
    # instruction to check a work still needs verification after banter.
    return 1 if $s =~ /\b(?:
        cherche\s+(?:dans|sur)|v[eé]rifie|check\s+(?:in|on)|look\s+up
        |(?:il|elle)\s+parle\s+de|c['’][eé]tait\s+(?:en|[aà])|(?:19|20)\d\d
    )\b/x;
    return 0;
}

sub research_needed {
    my (%args)=@_;my $prompt=$args{prompt};
    return 1 if ($args{mode}//'auto') eq 'always';
    return 1 if $args{song};
    return 1 if _fact_followup(\%args);
    return 0 if social_cue(\%args) || _brief_edit(\%args) || _chat_followup(\%args) || _addressed_chat($prompt);
    # An explicit request for an explanation survives even unanimous social votes.
    return 1 if !_personal_context(lc clean($prompt)) && clean($prompt) =~ /\A(?:
        (?:tu\s+(?:peux|pourrais|vas)|(?:peux|pourrais|vas)-tu)\s+(?:me\s+dire|m['’]expliquer|nous\s+(?:dire|expliquer))
        |(?:can|could|will|would)\s+you\s+(?:tell\s+(?:me|us)|explain)
    )\s+(?:pourquoi|comment|quand|qui|combien|o[uù]|what|where|why|how|when|who)\b/ix;
    return 0 if _room_chat($prompt,$args{room_nicks});
    my $semantic=_semantic_route(\%args);
    return $semantic eq 'research' ? 1:0 if defined $semantic;
    return 0 if !wants_web($prompt) || _reaction_votes(\%args);
    my $kind=research_kind($prompt);
    my $drafts=ref($args{drafts}) eq 'ARRAY'?$args{drafts}:[];
    # A previous technical topic is context, not the type of this new task.
    # Reuse independent contributors for unfamiliar wording/languages. Their
    # agreement is a routing hint, never proof of a factual answer. Default
    # factual research cannot be vetoed by needs_web=false alone or one model.
    my $minimum=$args{minimum}//2;$minimum=2 if $minimum<2;
    if (!_external_facts($prompt) && $kind !~ /\A(?:cve|software|documentation)\z/
        && @$drafts>=$minimum) {
        my $task=$drafts->[0]{task_type}//'';
        if ($task =~ /\A(?:conversation|calculation|translation|transformation)\z/
            && !grep {($_->{task_type}//'') ne $task || $_->{needs_web}} @$drafts) {
            return 0;
        }
    }
    return 1;
}
# One routing decision per turn. Provider agreement selects a social style,
# never establishes factual truth or bypasses the existing research guards.
sub intent_route {
    my (%args)=@_;
    return 'research' if research_needed(%args);
    my $prompt=lc clean($args{prompt},2000);
    return 'task' if _brief_edit(\%args) || _rewrite_followup($prompt);
    return 'chat' if social_cue(\%args) || _chat_followup(\%args) || _addressed_chat($prompt) || _room_chat($args{prompt},$args{room_nicks});
    my $semantic=_semantic_route(\%args);
    return $semantic if defined $semantic;
    return 'chat' if _statement_without_request($prompt) || _reaction_votes(\%args) || is_acknowledgement($prompt) || _personal_context($prompt);
    my $drafts=ref($args{drafts}) eq 'ARRAY' ? $args{drafts} : [];
    my $minimum=$args{minimum}//2; $minimum=2 if $minimum<2;
    return 'chat' if @$drafts >= $minimum
        && !grep {($_->{task_type}//'') ne 'conversation' || $_->{needs_web}} @$drafts;
    return 'task';
}

sub settings {
    my ($conf) = @_;
    my $get = sub { my $v = eval { $conf->get('meta_ai.'.$_[0]) }; return $_[1] unless defined $v;
        return join(' ', @$v) if ref($v) eq 'ARRAY'; return ref($v) ? $_[1] : "$v" };
    my $int = sub { my ($k,$d,$lo,$hi)=@_; my $v=$get->($k,$d);
        return $d unless $v =~ /\A[0-9]+\z/ && $v >= $lo && $v <= $hi; return int $v };
    my @channel_names = grep { /^#[^\s,:\x00-\x1f]{1,79}$/ }
        split /[\s,]+/, $get->('CHANNELS','');
    my (%seen, @providers);
    for my $raw (split /[\s,]+/, $get->('PROVIDERS','openai anthropic gemini')) {
        my $name=normalize_provider($raw);
        push @providers, $name if defined($name) && $name ne 'auto' && !$seen{$name}++;
    }
    my @domains = grep { /^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}$/i }
        split /[\s,]+/, $get->('PREFERRED_DOMAINS',
        'nist.gov cve.org nvd.nist.gov cisa.gov cert.ssi.gouv.fr cern.ch nasa.gov esa.int insee.fr service-public.gouv.fr legifrance.gouv.fr cyber.gouv.fr cybermalveillance.gouv.fr who.int reuters.com bbc.com franceinfo.fr developers.openai.com platform.claude.com ai.google.dev');
    splice @domains, 32 if @domains > 32;
    return {
        enabled => $int->('ENABLED',1,0,1), legacy_enabled => $int->('ENABLED',0,0,1), channels => {map {fold($_)=>1} @channel_names}, channel_names => \@channel_names,
        providers => \@providers, min_providers => $int->('MIN_PROVIDERS',2,1,3),
        gemini_fallback => $get->('GEMINI_FALLBACK_MODEL',''),
        models => { openai=>$get->('OPENAI_MODEL','gpt-6.1-sol'),
            anthropic=>$get->('CLAUDE_MODEL','claude-sonnet-5-5'),
            gemini=>$get->('GEMINI_MODEL','gemini-3.8-flash') },
        synthesizer => normalize_provider($get->('SYNTHESIZER','openai')) // 'openai',
        timeout => $int->('TIMEOUT',25,5,45), max_jobs => $int->('MAX_JOBS',2,1,4),
        rate_max => $int->('RATE_MAX',4,1,12), rate_window=>60,
        global_rate_max => $int->('GLOBAL_RATE_MAX',8,1,30),
        daily_limit => $int->('DAILY_LIMIT',100,1,1000),
        memory_turns => $int->('MEMORY_TURNS',12,2,24),
        memory_ttl => $int->('MEMORY_TTL',86400,300,604800),
        state_file => $get->('STATE_FILE',''),
        web => $get->('WEB_MODE','auto') =~ /\A(auto|always|off)\z/ ? $1 : 'auto',
        domains => \@domains, tokens => $int->('MAX_TOKENS',2048,512,8192),
        pacing_us => $int->('SLEEP_US',1500000,1000000,5000000),
    };
}
1;
