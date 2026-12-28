# t/cases/592_mb373_nick_regex_quotemeta.t
# =============================================================================
# mb373 — La détection de mention du pseudo ne doit plus traiter le pseudo
# comme une regex.
#
# Dans mediabot.pl (branche Hailo « on me mentionne »), le pseudo courant servait
# de motif regex NON échappé :
#     elsif ($what =~ /$sCurrentNick/i) { ... $what =~ s/$sCurrentNick//g; ... }
# Or un pseudo IRC peut contenir des métacaractères ( [ ] \ ` ^ { } | ) :
#   - "bot|x"   => /bot|x/  matche "x" N'IMPORTE OÙ (faux positifs) ;
#   - "Med[bot" => /Med[bot/ est une regex INVALIDE => die dans le handler.
# mb373 échappe le pseudo (\Q..\E) pour un match LITTÉRAL. Depuis MB720-C,
# son retrait n'est plus dupliqué dans mediabot.pl : la normalisation commune
# le fait avant toute décision Hailo, avec le même contrat littéral.
#
# Validation : (a) sémantique du match littéral, (b) scan de source.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;
use Protocol::IRC;
{
    package MB1326::IRC;
    our @ISA=('Protocol::IRC');
    sub nick { $_[0]{test_nick} }
    sub isupport { $_[0]{test_mapping} }
}

use Mediabot::Hailo::Normalizer qw(normalize_hailo_input);

# match littéral (nouveau comportement).
sub _match_literal { my ($nick, $msg) = @_; return ($msg =~ /\Q$nick\E/i) ? 1 : 0; }

sub _slurp_592 {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

return sub {
    my ($assert) = @_;

    # --- 1. Pseudo normal : comportement inchangé ------------------------
    $assert->is(_match_literal('Mediabot', 'salut Mediabot ça va ?'), 1, 'pseudo normal détecté');
    $assert->is(_match_literal('Mediabot', 'un message sans mention'), 0, 'pas de mention -> non détecté');
    $assert->is(_match_literal('Mediabot', 'MEDIABOT en majuscules'),  1, 'insensible à la casse');

    # --- 2. Pseudo avec métacaractères : plus de faux positif ------------
    # "bot|x" ne doit PAS matcher un message contenant juste "x".
    $assert->is(_match_literal('bot|x', 'hello x there'),  0, 'alternation neutralisée (pas de match sur "x")');
    $assert->is(_match_literal('bot|x', 'coucou bot|x !'), 1, 'match littéral du pseudo "bot|x"');

    # --- 3. Pseudo à regex invalide : plus de crash ----------------------
    my $ok = eval { _match_literal('Med[bot', 'un message'); 1 };
    $assert->ok($ok, 'pseudo "Med[bot" ne fait plus planter la regex');
    $assert->is(_match_literal('Med[bot', 'yo Med[bot'), 1, 'match littéral du pseudo "Med[bot"');

    # --- 4. Retrait littéral centralisé du pseudo ------------------------
    my $normalized = normalize_hailo_input(
        channel          => '#test',
        speaker          => 'alice',
        bot_nick         => 'bot|x',
        nicks            => [ 'alice', 'bot|x' ],
        text             => 'bot|x: salut tout le monde',
        command_prefixes => ['!'],
    );
    $assert->ok($normalized->{ok}, 'normalisation du pseudo avec alternation réussie');
    $assert->is($normalized->{text}, 'salut tout le monde',
        'retrait littéral de "bot|x" par la normalisation commune');

    my $invalid_re = normalize_hailo_input(
        channel          => '#test',
        speaker          => 'alice',
        bot_nick         => 'Med[bot',
        nicks            => [ 'alice', 'Med[bot' ],
        text             => 'Med[bot, bonjour tout le monde',
        command_prefixes => ['!'],
    );
    $assert->ok($invalid_re->{ok}, 'normalisation du pseudo regex invalide sans crash');
    $assert->is($invalid_re->{text}, 'bonjour tout le monde',
        'retrait littéral de "Med[bot" par la normalisation commune');

    # --- 5. Scan de source : détection sûre et retrait centralisé --------
    my $main = _slurp_592(File::Spec->catfile('.', 'mediabot.pl'));
    $assert->like($main, qr/Mediabot::IRC::CaseMapping::mentions_nick\(/,
                  'whole nick decision at ingress');
    require Mediabot::IRC::CaseMapping;
    for my $pair (['hello bot|x!',1],['hello x',0],['bot|xtra',0],['#bot|x',0],
                  ['https://example.org/bot|x',0],['hi @BOT|X',1],['bot|x@example.org',0]) {
        $assert->is(Mediabot::IRC::CaseMapping::mentions_nick($pair->[0],'bot|x','ascii'),
                    $pair->[1],$pair->[0]);
    }
    $assert->like($main, qr/->hailo_process_turn\(/,
                  'retrait confié au tour Hailo normalisé partagé');
    # plus aucun usage NON échappé du pseudo comme motif.
    $assert->unlike($main, qr/=~ \/\$sCurrentNick\/i/,   'plus de détection non échappée');
    $assert->unlike($main, qr/s\/\$sCurrentNick\/\/g/,   'plus de retrait non échappé');
    # Use the real IRC library's folding, including the connection mapping.
    for my $mapping ('ascii','rfc1459','strict-rfc1459') {
        my $irc=bless {test_nick=>'WitchHunter`',test_mapping=>$mapping},'MB1326::IRC';
        for my $nick ('witchhunter`','WitchHunter`','WITCHHUNTER`') {
            for my $suffix (':',',') {
                my $token=$nick.$suffix;
                $assert->is($irc->casefold_name($token),$irc->nick_folded.$suffix,
                    "$mapping: mixed-case addressed nickname reaches the same comparison");
                $assert->is($token,$nick.$suffix,'folding never changes original user token');
            }
        }
        for my $other ('Other:', 'WitchHunter:', 'WitchHunter`extra:', 'WitchHunter`:extra') {
            $assert->ok($irc->casefold_name($other) ne $irc->nick_folded.':',
                'another nickname or malformed delimiter does not become an address');
        }
        $irc->{test_nick}='[Bot]';
        $assert->is($irc->casefold_name('{BOT}:' ) eq $irc->nick_folded.':' ? 1:0,
            $mapping eq 'ascii' ? 0:1,'special nickname equivalence follows the connection mapping');
    }
    $assert->like($main,qr/my \$sFoldedCommand = \$self->casefold_name\(\$sCommand \/\/ ''\);/,
        'actual public dispatcher folds only the first token through the IRC connection');
    $assert->like($main,qr/\$sFoldedCommand eq \$self->nick_folded \. ":"/,
        'MetaAI colon admission uses folded token');
};
