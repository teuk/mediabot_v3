package Mediabot::Games::Duel;

use strict;
use warnings;
use utf8;
use Exporter 'import';
use Mediabot::Helpers ();
use Mediabot::IRC::Target qw(is_channel);
use Mediabot::IRC::CaseMapping qw(fold_irc);

our @EXPORT_OK = qw(
    mbDuel_ctx
);

# Resolve historical transport hooks at call time: existing callers and test
# integrations may replace them after either module has been loaded.
sub botPrivmsg { goto &Mediabot::UserCommands::botPrivmsg }
sub botNotice  { goto &Mediabot::UserCommands::botNotice }
sub logBot     { goto &Mediabot::UserCommands::logBot }
sub _ach_progress { goto &Mediabot::UserCommands::_ach_progress }

sub _duel_casemapping {
    my ($self) = @_;
    my $mapping = eval { $self->{irc}->isupport('CASEMAPPING') };
    return defined($mapping) && !ref($mapping) ? $mapping : 'ascii';
}

# ---------------------------------------------------------------------------
# mbDuel_ctx --- !duel <nick>
# Mini-jeu : roll de d20 chacun, le gagnant prend +1 karma, le perdant -1.
# Cooldown 24h par paire de nicks (ordre indépendant). Égalité = redite.
# ---------------------------------------------------------------------------
sub mbDuel_ctx {
    my ($ctx) = @_;
    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    unless (is_channel($channel)) {
        botNotice($self, $nick, 'Syntax: !duel <nick>  (must be in a channel)'); return;
    }

    # Match the channel cache's letter-case identity for every duel bucket.
    # Keep the original target for replies, membership, policy and audit hooks.
    my $channel_key = lc($channel);

    # mb118-IMP2: gate par chanset +Games (default=1 backward compat)
    unless (Mediabot::Helpers::chanset_enabled($self, $channel, 'Games', default => 1)) {
        botNotice($self, $nick, "Games are disabled on $channel (chanset -Games)");
        return;
    }

    # !duel stats [nick] — affichage des stats personnelles
    if (@args && lc($args[0]) eq 'stats') {
        shift @args;
        my $target = @args ? lc(shift @args) : lc($nick);
        my $records = $self->{_duel_stats}{$channel_key} // {};
        unless (exists $records->{$target}) {
            my $mapping = _duel_casemapping($self);
            if ($mapping eq 'rfc1459' || $mapping eq 'strict-rfc1459') {
                my $folded = fold_irc($target, $mapping);
                my @matches = grep { fold_irc($_, $mapping) eq $folded } keys %$records;
                # Older spellings may have separate records from a different
                # server mapping. Only a unique alias can select a record.
                $target = $matches[0] if @matches == 1;
            }
        }
        my $stats = $records->{$target} // {};
        my $w = $stats->{wins}   // 0;
        my $l = $stats->{losses} // 0;
        my $tot = $w + $l;
        my $wr = $tot > 0 ? sprintf('%.0f%%', 100*$w/$tot) : 'n/a';
        botPrivmsg($self, $channel,
            "\x{2694}\x{FE0F} $target duel record on $channel: $w win(s) / $l loss(es) (winrate $wr)");
        return 1;
    }

    # !duel top — classement des duellistes
    if (@args && lc($args[0]) eq 'top') {
        my $tbl = $self->{_duel_stats}{$channel_key} // {};
        unless (%$tbl) {
            botPrivmsg($self, $channel, 'No duels recorded on this channel yet.'); return 1;
        }
        my @sorted = sort {
            ($tbl->{$b}{wins} // 0) <=> ($tbl->{$a}{wins} // 0)
            || $a cmp $b
        } keys %$tbl;
        my @top = @sorted > 5 ? @sorted[0..4] : @sorted;
        my @parts;
        for my $n (@top) {
            my $w = $tbl->{$n}{wins}   // 0;
            my $l = $tbl->{$n}{losses} // 0;
            push @parts, "$n: ${w}W/${l}L";
        }
        botPrivmsg($self, $channel, "\x{2694}\x{FE0F} Top duellists: " . join('  |  ', @parts));
        return 1;
    }

    my $target = $args[0];
    unless (defined $target && $target ne '') {
        botNotice($self, $nick, 'Syntax: !duel <nick>  |  !duel stats [nick]  |  !duel top');
        return;
    }
    $target = lc($target);

    my $mapping = _duel_casemapping($self);
    my $target_folded = fold_irc($target, $mapping);
    if (fold_irc($nick, $mapping) eq $target_folded) {
        botPrivmsg($self, $channel, "$nick: you can't duel yourself \x{1F614}");
        return 1;
    }

    # Vérifier que le target est sur le canal
    my @nicks_on = eval { $self->gethChannelsNicksOnChan($channel) };
    my $bot_nick = eval { $self->{irc}->nick_folded } // '';
    my ($member) = grep { defined($_) && fold_irc($_, $mapping) eq $target_folded } @nicks_on;
    unless (defined $member) {
        botPrivmsg($self, $channel, "$nick: $target is not on $channel");
        return 1;
    }
    if ($target_folded eq fold_irc($bot_nick, $mapping)) {
        botPrivmsg($self, $channel,
            "\x{1F916} I don't duel mortals (I would always roll natural 20)");
        return 1;
    }

    # Keep existing lowercase karma/history keys, using the actual live nick
    # rather than creating separate state for an equivalent caller spelling.
    $target = lc($member);

    # Cooldown 24h par paire — ordre indépendant
    my $pair_key = join("\x00", sort (lc($nick), $target));
    my $now = time();
    my $cooldown_until = $self->{_duel_cooldown}{$channel_key}{$pair_key} // 0;
    if ($cooldown_until > $now) {
        my $wait = $cooldown_until - $now;
        my $wait_str = $wait < 60 ? "${wait}s"
                     : $wait < 3600 ? sprintf('%dm', int($wait/60))
                     : sprintf('%dh%dm', int($wait/3600), int(($wait%3600)/60));
        botPrivmsg($self, $channel,
            "\x{1F570}\x{FE0F} $nick vs $target: cooldown active ($wait_str remaining)");
        return 1;
    }

    # Roll de d20
    my $r1 = int(rand(20)) + 1;
    my $r2 = int(rand(20)) + 1;

    # Critique 20 -> +5 bonus, fumble 1 -> -3 malus
    my $b1 = ''; my $b2 = '';
    if ($r1 == 20) { $r1 += 5; $b1 = " \x{1F525}CRIT"; }
    if ($r2 == 20) { $r2 += 5; $b2 = " \x{1F525}CRIT"; }
    if ($r1 == 1)  { $r1 -= 3; $b1 = " \x{1F4A5}FUMBLE"; }
    if ($r2 == 1)  { $r2 -= 3; $b2 = " \x{1F4A5}FUMBLE"; }

    botPrivmsg($self, $channel,
        "\x{2694}\x{FE0F} \x02$nick\x02 (\x{1F3B2}$r1$b1) vs \x02$target\x02 (\x{1F3B2}$r2$b2)");

    # Égalité
    if ($r1 == $r2) {
        botPrivmsg($self, $channel, "\x{1F91D} Draw! No cooldown applied, try again.");
        return 1;
    }

    my $winner = $r1 > $r2 ? lc($nick) : $target;
    my $loser  = $r1 > $r2 ? $target   : lc($nick);

    # Apply karma changes via in-DB update (sans passer par mbKarma_ctx → pour éviter double event)
    # MB985: one statement on the canonical InnoDB table changes both scores
    # or neither. Never publish a winner after an unconfirmed or partial write.
    # Do not commit/roll back a transaction owned by another caller.
    my ($sth_karma, $dbh, $id_channel);
    my $confirmed = eval {
        # Channel resolution can reconnect, so acquire the write handle afterwards.
        $id_channel = Mediabot::Helpers::channel_id_cached($self, $channel)
            or die "duel_channel_unavailable\n";
        $dbh = Mediabot::Helpers::current_dbh($self);
        die "duel_database_unavailable\n" unless $dbh && $dbh->{AutoCommit};
        $sth_karma = $dbh->prepare(q{
            INSERT INTO KARMA (id_channel, nick, score) VALUES (?, ?, 1), (?, ?, -1)
            ON DUPLICATE KEY UPDATE score = score + VALUES(score)
        });
        die "duel_prepare\n" unless $sth_karma;
        my $affected = $sth_karma->execute($id_channel, $winner, $id_channel, $loser);
        die "duel_write_unconfirmed\n" unless defined($affected) && !ref($affected)
            && "$affected" =~ /\A[234]\z/ && !$sth_karma->err;
        1;
    };
    # Capture the result before finish(), which may clear or replace DBI errors.
    eval { $sth_karma->finish } if $sth_karma;
    unless ($confirmed) {
        eval { $self->{logger}->log(1, 'mbDuel_ctx(): karma result unconfirmed') if $self->{logger} };
        botNotice($self, $nick, 'Duel result not confirmed. Check karma before retrying.');
        return;
    }

    # Update in-memory stats
    $self->{_duel_stats}{$channel_key}{$winner}{wins}++;
    $self->{_duel_stats}{$channel_key}{$loser}{losses}++;

    # mb120-B3: tracking streak corrigé.
    #
    # Avant : le test `if (last_result eq 'win')` était évalué APRÈS qu'on vient
    # de mettre 'win' dans cette variable -> toujours vrai (test mort). Et le
    # streak du loser était simplement décrementé sans tenir compte de la
    # transition (un loser qui sortait d'une série de wins gardait son streak+).
    #
    # Convention du streak :
    #   > 0  : nombre de victoires consecutives
    #   < 0  : nombre de defaites consecutives
    #
    # Detection underdog (gagner apres 8 defaites consecutives) :
    #   - on regarde le streak du winner *avant* l'update
    #   - si <= -5, c'est un underdog
    my $prev_winner_result = $self->{_duel_last_result}{$channel_key}{$winner};
    my $prev_loser_result  = $self->{_duel_last_result}{$channel_key}{$loser};
    my $prev_winner_streak = $self->{_duel_streak}{$channel_key}{$winner} // 0;

    # Calcul d'eligibilite underdog AVANT update
    my $underdog_streak = $prev_winner_streak < 0 ? -$prev_winner_streak : 0;

    # Update last_result
    $self->{_duel_last_result}{$channel_key}{$winner} = 'win';
    $self->{_duel_last_result}{$channel_key}{$loser}  = 'loss';

    # Update streak winner
    if (defined $prev_winner_result && $prev_winner_result eq 'win') {
        $self->{_duel_streak}{$channel_key}{$winner}++;
    } else {
        # Premier duel OU transition loss -> win
        $self->{_duel_streak}{$channel_key}{$winner} = 1;
    }

    # Update streak loser
    if (defined $prev_loser_result && $prev_loser_result eq 'loss') {
        $self->{_duel_streak}{$channel_key}{$loser}--;
    } else {
        # Premier duel OU transition win -> loss
        $self->{_duel_streak}{$channel_key}{$loser} = -1;
    }

    # Set cooldown 24h
    $self->{_duel_cooldown}{$channel_key}{$pair_key} = $now + 24*3600;

    # Annonce résultat
    botPrivmsg($self, $channel,
        sprintf("\x{1F3C6} \x02%s\x02 wins! (+1 karma to %s, -1 to %s)  \x{2022}  cooldown 24h",
            $winner, $winner, $loser));

    # Hooks achievements
    if ($self->{achievements}) {
        # mb610-B1: victoires cumulees persistantes (la table memoire
        # servait de compteur et repartait a zero a chaque redemarrage).
        my $wins = _ach_progress($self, 'duel_win', $winner, $channel)
                // ($self->{_duel_stats}{$channel_key}{$winner}{wins} // 0);
        eval { $self->{achievements}->check_duel($winner, $channel, $wins, $underdog_streak) };
        if ($@) { $self->{logger}->log(1, "achievements check_duel error: $@") }
        # Karma achievements potentiellement aussi
        my ($sth_s, $karma_score);
        eval {
            $sth_s = $dbh->prepare("SELECT score FROM KARMA WHERE id_channel=? AND nick=?");
            if ($sth_s && $sth_s->execute($id_channel, $winner) && !$sth_s->err) {
                my $r = $sth_s->fetchrow_hashref;
                $karma_score = $r->{score} if $r && !$sth_s->err;
            }
        };
        eval { $sth_s->finish } if $sth_s;
        if (defined $karma_score) {
            eval { $self->{achievements}->check_karma($winner, $channel, $karma_score, undef, undef) };
        }
    }

    # Metrics
    $self->{metrics}->inc('mediabot_duel_total', { channel => $channel }) if $self->{metrics};

    logBot($self, $ctx->message, $channel, 'duel', "$nick vs $target -> $winner");
    return 1;
}

1;
