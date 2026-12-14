package Mediabot::Quotes;

# =============================================================================
# Mediabot::Quotes — Quote management commands
#
# Provides all quote-related commands and helpers:
#   mbQuotes_ctx, mbQuoteAdd, mbQuoteDel, mbQuoteView,
#   mbQuoteSearch, mbQuoteRand, mbQuoteStats, _printQuoteSyntax
#
# External dependencies (botNotice, botPrivmsg, logBot, getUserhandle)
# remain in Mediabot.pm and are called as package functions.
# =============================================================================

use strict;
use warnings;

use utf8;   # mb621-B1: les litteraux de ce fichier sont des CARACTERES.
            # Sans cela ils sont des OCTETS, et interpoler une variable
            # venue d'IRC (mediabot.pl decode les messages entrants) fait
            # basculer toute la chaine : les octets sont relus en latin-1
            # puis re-encodes a l'envoi -> mojibake (« humeur Ã©lectrique »).

use Exporter 'import';
use List::Util qw(min);
use Mediabot::Helpers;
use Encode ();

# Check once per command. Keep INSERT and last_insert_id on the same session.
sub _quote_dbh {
    my ($self, $nick) = @_;
    my $dbh = Mediabot::Helpers::current_dbh($self);
    botNotice($self, $nick, 'quote: database unavailable.') unless $dbh;
    return $dbh;
}

# mb501: bump a quote's recall counter (hits). Best-effort and tolerant — if
# the `hits` column isn't there yet (migration not applied), the eval swallows
# the error and quote display is unaffected.
sub _quote_bump_hits {
    my ($self, $id_quotes) = @_;
    return unless defined $id_quotes && $id_quotes =~ /^\d+$/;
    my $dbh = $_[2] // Mediabot::Helpers::current_dbh($self) or return;
    eval {
        my $sth = $dbh->prepare('UPDATE QUOTES SET hits = hits + 1 WHERE id_quotes = ?');
        $sth->execute($id_quotes) if $sth;
        $sth->finish if $sth;
    };
}

# mb428-B1 / mb429-R1: extrait tronqué UTF-8-safe. Le helper accepte aussi
# bien une chaine Perl Unicode (DBD::MariaDB actuel) que des octets UTF-8 issus
# d'un chemin legacy, et respecte dans les deux cas le budget en octets IRC.
# Délègue désormais au
# helper partagé Mediabot::Helpers::truncate_utf8 (source unique de vérité).
sub _quote_excerpt {
    my ($s, $max) = @_;
    return Mediabot::Helpers::truncate_utf8($s, $max, '...');
}

our @EXPORT = qw(
    mbQuotes_ctx
    mbQuoteAdd
    mbQuoteDel
    mbQuoteView
    mbQuoteSearch
    mbQuoteRand
    mbQuoteStats
    mbQuoteByNick
    mbQuoteCount_ctx
    mbTopQuote_ctx
    _printQuoteSyntax
);

sub mbQuotes_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;       # IRC nick of caller
    my $channel = $ctx->channel;    # may be undef in private
    my $message = $ctx->message;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # ---------------------------------------------------------
    # Syntax: if no subcommand given, show help and return
    # ---------------------------------------------------------
    unless (@args && defined $args[0] && $args[0] ne "") {
        $self->_printQuoteSyntax($nick);
        return;
    }

    # Subcommand (normalized)
    my $subcmd = lc shift @args;

    # ---------------------------------------------------------
    # Resolve user object (prefer Context, fallback to legacy)
    # ---------------------------------------------------------
    my $user = $ctx->user;

    my ($uid, $handle, $level, $level_desc) = (undef, undef, undef, undef);
    if ($user) {
        $uid        = eval { $user->id };
        $handle     = eval { $user->nickname } // $nick;
        $level      = eval { $user->level };
        $level_desc = eval { $user->level_description };
    }

    # ---------------------------------------------------------
    # Authenticated users with level >= "User"
    #   -> full access to all subcommands
    # ---------------------------------------------------------
    if ( $user && $user->is_authenticated && eval { $user->has_level('User') } ) {

        return mbQuoteAdd($self, $message, $uid, $handle, $nick, $channel, @args)
            if $subcmd =~ /^(add|a)$/;

        return mbQuoteDel($self, $message, $uid, $user, $handle, $nick, $channel, @args)
            if $subcmd =~ /^(del|d)$/;

        return mbQuoteView($self, $message, $nick, $channel, @args)
            if $subcmd =~ /^(view|v)$/;

        return mbQuoteSearch($self, $message, $nick, $channel, @args)
            if $subcmd =~ /^(search|s)$/;

        return mbQuoteRand($self, $message, $nick, $channel, @args)
            if $subcmd =~ /^(random|r)$/;

        return mbQuoteStats($self, $message, $nick, $channel, @args)
            if $subcmd eq "stats";

        # Unknown subcommand for authenticated user
        $self->_printQuoteSyntax($nick);
        return;
    }

    # ---------------------------------------------------------
    # Unauthenticated or low-level users
    #   -> only view/search/random/stats
    #   -> BUT "add" is still allowed (legacy behavior),
    #      using undef uid/handle, with sNick + channel
    # ---------------------------------------------------------

    # Read-only subcommands
    return mbQuoteView($self, $message, $nick, $channel, @args)
        if $subcmd =~ /^(view|v)$/;

    return mbQuoteSearch($self, $message, $nick, $channel, @args)
        if $subcmd =~ /^(search|s)$/;

    return mbQuoteRand($self, $message, $nick, $channel, @args)
        if $subcmd =~ /^(random|r)$/;

    return mbQuoteStats($self, $message, $nick, $channel, @args)
        if $subcmd eq "stats";

    # Anonymous/legacy add (no user id/handle)
    return mbQuoteAdd($self, $message, undef, undef, $nick, $channel, @args)
        if $subcmd =~ /^(add|a)$/;

    # ---------------------------------------------------------
    # At this point, the user is either unauthenticated or
    # does not have the required level for the requested
    # subcommand (e.g. "del" without proper rights).
    # ---------------------------------------------------------
    my $who   = defined $handle ? $handle : $nick;
    my $pfx   = ($message && $message->can('prefix')) ? $message->prefix : $nick;
    my $descr = $level_desc // $level // 'unknown';

    my $logmsg = "$pfx q command attempt (user $who is not logged in or insufficient level [$descr])";
    noticeConsoleChan($self, $logmsg);

    botNotice(
        $self,
        $nick,
        "You must be logged to use this command - /msg "
          . $self->{irc}->nick_folded
          . " login username password"
    );

    return;
}

# Display the syntax for the quote command
sub _printQuoteSyntax {
	my ($self, $sNick) = @_;
	botNotice($self, $sNick, "Quotes syntax:");
	botNotice($self, $sNick, "q [add or a] text1 | text2 | ... | textn");
	botNotice($self, $sNick, "q [del or d] id");
	botNotice($self, $sNick, "q [view or v] id");
	botNotice($self, $sNick, "q [search or s] text");
	botNotice($self, $sNick, "q [random or r]");
	botNotice($self, $sNick, "q stats");
}

# Add a new quote to the database for the specified channel
# Add a new quote to the database for the specified channel
sub mbQuoteAdd {
    my ($self, $message, $iMatchingUserId, $sMatchingUserHandle, $sNick, $sChannel, @tArgs) = @_;

    unless (defined($tArgs[0]) && $tArgs[0] ne "") {
        botNotice($self, $sNick, "q [add or a] text1 | text2 | ... | textn");
        return;
    }

    my $sQuoteText = join(" ", @tArgs);

    # B2/A2: limit quote text length
    if (length($sQuoteText) > 512) {
        botNotice($self, $sNick, "Quote text too long (max 512 chars).");
        return;
    }

    my $sQuery = "SELECT QUOTES.id_quotes FROM QUOTES JOIN CHANNEL ON CHANNEL.id_channel = QUOTES.id_channel WHERE CHANNEL.name = ? AND QUOTES.quotetext = ?";
    my $dbh = _quote_dbh($self, $sNick) or return;
    my $sth = eval { $dbh->prepare($sQuery) };

    unless ($sth) {
        $self->{logger}->log(1, "mbQuoteAdd() SQL prepare error while checking quote")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while checking quote.");
        return;
    }

    unless (eval { $sth->execute($sChannel, $sQuoteText) }) {
        $self->{logger}->log(1, "mbQuoteAdd() SQL execute error while checking quote")
            if $self->{logger};
        eval { $sth->finish };
        botNotice($self, $sNick, "Database error while checking quote.");
        return;
    }

    # MB974: a failed fetch is not proof that the quote is absent. Check the
    # statement status before cleanup, and never proceed to INSERT on error.
    my $ref;
    my $read_ok = eval {
        $ref = $sth->fetchrow_hashref();
        die "quote fetch failed\n" if $sth->can('err') && $sth->err;
        1;
    };
    eval { $sth->finish };
    unless ($read_ok) {
        $self->{logger}->log(1, "mbQuoteAdd() SQL fetch error while checking quote")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while checking quote.");
        return;
    }

    if ($ref) {
        my $id_quotes = $ref->{'id_quotes'};

        botPrivmsg($self, $sChannel, "Quote (id: $id_quotes) already exists");
        logBot($self, $message, $sChannel, "q", @tArgs);
        return;
    }

    my $channel_obj = $self->{channels}{lc $sChannel} || $self->{channels}{lc($sChannel)};

    unless (defined($channel_obj)) {
        botNotice($self, $sNick, "Channel $sChannel is not registered to me");
        return;
    }

    my $id_channel = $channel_obj->get_id;

    $sQuery = "INSERT INTO QUOTES (id_channel, id_user, quotetext) VALUES (?, ?, ?)";
    $sth = eval { $dbh->prepare($sQuery) };

    unless ($sth) {
        $self->{logger}->log(1, "mbQuoteAdd() SQL insert prepare error")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while adding quote.");
        return;
    }

    # MB755: anonymous quotes use SQL NULL.  The canonical QUOTES foreign key
    # points at USER.id_user, so the historical numeric sentinel 0 can never
    # satisfy referential integrity on a fresh database.
    my $id_user = ($iMatchingUserId && $iMatchingUserId =~ /^\d+$/)
        ? $iMatchingUserId : undef;

    # MB979: contain write failures and inspect their status before cleanup.
    # A lost acknowledgement may follow a committed INSERT: never retry here.
    my $insert_ok = eval {
        my $result = $sth->execute($id_channel, $id_user, $sQuoteText);
        $result && !($sth->can('err') && $sth->err);
    };
    eval { $sth->finish };
    unless ($insert_ok) {
        $self->{logger}->log(1, "mbQuoteAdd() SQL insert execute error")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while adding quote.");
        return;
    }

    # Capture the quote id before the Achievement hook performs any other DB
    # writes. DBI last_insert_id/mysql_insertid describe the connection's most
    # recent INSERT, so reading them after unlock/progress writes can return an
    # Achievement row id instead of the QUOTES id.
    my $id_inserted = eval { $dbh->last_insert_id(undef, undef, undef, undef) };
    $id_inserted //= eval { $dbh->{mysql_insertid} };
    $id_inserted //= '?';

    # mb668 / MB755: achievements are derived from the real QUOTES/FACTOID
    # state after the insert succeeds. Anonymous quotes have id_user=NULL and
    # are deliberately not attributed to a registered-user quote total.
    if ($self->{achievements}) {
        my $ok = eval {
            $self->{achievements}->check_community_contributions(
                $sNick, $sChannel, $id_user
            );
            1;
        };
        if (!$ok && $self->{logger}) {
            my $err = $@ || 'unknown error';
            $err =~ s/[\r\n\0]+/ /g;
            $self->{logger}->log(
                1, "achievements community check after quote add failed: $err"
            );
        }
    }

    my $id_bold = String::IRC->new($id_inserted)->bold;
    my $prefix = defined($sMatchingUserHandle) ? "($sMatchingUserHandle) " : "";

    botPrivmsg($self, $sChannel, "$prefix" . "done. (id: $id_bold)");
    logBot($self, $message, $sChannel, "q add", @tArgs);
    return $id_inserted;
}



sub _quote_id_argument {
    my ($id) = @_;
    return unless @_ == 1 && defined($id) && !ref($id) && $id =~ /\A[0-9]+\z/;
    return $id;
}

sub mbQuoteDel {
    my ($self, $message, $caller_uid, $caller_user, $sMatchingUserHandle, $sNick, $sChannel, @tArgs) = @_;

    my $id_quotes = _quote_id_argument(@tArgs);

    unless (defined $id_quotes) {
        botNotice($self, $sNick, "q [del or d] id");
        return;
    }

    # mb342-B1: récupérer aussi l'auteur (id_user) pour le contrôle de permission.
    my $sQuery = "SELECT QUOTES.id_quotes, QUOTES.id_user, QUOTES.id_channel FROM QUOTES JOIN CHANNEL ON CHANNEL.id_channel = QUOTES.id_channel WHERE CHANNEL.name = ? AND QUOTES.id_quotes = ?";
    my $dbh = _quote_dbh($self, $sNick) or return;
    my $sth_sel = eval { $dbh->prepare($sQuery) };

    unless ($sth_sel) {
        $self->{logger}->log(1, "mbQuoteDel() SQL prepare error: $DBI::errstr Query: $sQuery")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while checking quote.");
        return;
    }

    unless (eval { $sth_sel->execute($sChannel, $id_quotes) }) {
        $self->{logger}->log(1, "mbQuoteDel() SQL execute error: $DBI::errstr Query: $sQuery")
            if $self->{logger};
        eval { $sth_sel->finish };
        botNotice($self, $sNick, "Database error while checking quote.");
        return;
    }

    my $exists;
    my $read_ok = eval {
        $exists = $sth_sel->fetchrow_hashref();
        die "quote fetch failed\n" if $sth_sel->err;
        1;
    };
    eval { $sth_sel->finish };
    unless ($read_ok) {
        $self->{logger}->log(1, "mbQuoteDel() SQL fetch error while checking quote")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while checking quote.");
        return;
    }

    unless ($exists) {
        botPrivmsg($self, $sChannel, "Quote (id : $id_quotes) does not exist for channel $sChannel");
        return;
    }

    # mb342-B1: durcissement de la permission de suppression.
    #
    # Avant ce fix, tout compte authentifié de niveau "User" (le plus bas)
    # pouvait supprimer N'IMPORTE QUELLE quote du canal — incohérent avec le
    # reste du bot, où les opérations destructives exigent un niveau élevé
    # (channelDelUser >= 400, ban >= 75, purge Owner). La suppression de quote
    # est destructive et irréversible.
    #
    # mb354-B1: le seuil canal est configurable (défaut 100, borné 0..500).
    # On autorise désormais la suppression si l'appelant est :
    #   - l'AUTEUR de la quote (id_user), OU
    #   - Administrator+ au niveau global, OU
    #   - de niveau-canal >= seuil configuré (défaut 100) sur ce canal.
    # Sinon : refus. Les quotes anonymes (id_user = NULL) ne matchent aucun auteur
    # et requièrent donc un Admin+ ou le niveau-canal configuré.
    my $author_id = $exists->{id_user};
    my $quote_delete_level = eval {
        $self->{conf}->get_int(
            'main.QUOTE_DELETE_CHANNEL_LEVEL',
            default => 100, min => 0, max => 500,
        )
    } // 100;
    my $is_admin  = (eval { $caller_user && $caller_user->has_level('Administrator') }) ? 1 : 0;
    my $is_author = (defined($caller_uid) && $caller_uid ne ''
                     && defined($author_id)
                     && "$caller_uid" eq "$author_id") ? 1 : 0;
    my $has_chan_priv = 0;
    if (!$is_admin && !$is_author && defined($caller_uid) && $caller_uid ne '') {
        $has_chan_priv =
            checkUserChannelLevel($self, $message, $sChannel, $caller_uid, $quote_delete_level) ? 1 : 0;
    }

    unless ($is_admin || $is_author || $has_chan_priv) {
        my $who = defined($sMatchingUserHandle) ? $sMatchingUserHandle : $sNick;
        noticeConsoleChan($self, "$who quote del refused (id=$id_quotes on $sChannel): not author, channel-level < $quote_delete_level, not Administrator");
        botNotice($self, $sNick,
            "You can only delete your own quotes here (or need channel level >= $quote_delete_level, or Administrator).");
        return;
    }

    # MB937: bind the channel observed during authorization and check the
    # actual DELETE result. A successful execute may be DBI's true zero (0E0).
    $sQuery = "DELETE FROM QUOTES WHERE id_quotes=? AND id_channel=?";
    my $sth_del = eval { $dbh->prepare($sQuery) };

    unless ($sth_del) {
        $self->{logger}->log(1, "mbQuoteDel() SQL delete prepare error: $DBI::errstr Query: $sQuery")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while deleting quote.");
        return;
    }

    unless (eval { $sth_del->execute($id_quotes, $exists->{id_channel}) }) {
        $self->{logger}->log(1, "mbQuoteDel() SQL delete execute error: $DBI::errstr Query: $sQuery")
            if $self->{logger};
        eval { $sth_del->finish };
        botNotice($self, $sNick, "Database error while deleting quote.");
        return;
    }

    my $removed = eval { $sth_del->rows };
    eval { $sth_del->finish };
    unless (defined($removed) && $removed >= 0) {
        $self->{logger}->log(1, "mbQuoteDel() SQL delete affected-row count unavailable")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while deleting quote.");
        return;
    }
    unless ($removed > 0) {
        botPrivmsg($self, $sChannel, "Quote (id : $id_quotes) does not exist for channel $sChannel");
        return;
    }

    my $id_removed = String::IRC->new($id_quotes)->bold;
    botPrivmsg($self, $sChannel, "($sMatchingUserHandle) deleted. (id: $id_removed)");
    logBot($self, $message, $sChannel, "q del", @tArgs);

    return 1;
}


sub mbQuoteView {
    my ($self, $message, $sNick, $sChannel, @tArgs) = @_;

    my $id_quotes = _quote_id_argument(@tArgs);

    unless (defined $id_quotes) {
        botNotice($self, $sNick, "q [view or v] id");
        return;
    }

    my $sQuery =
        "SELECT QUOTES.id_quotes, QUOTES.quotetext, QUOTES.id_user, USER.nickname AS user_nickname ".
        "FROM QUOTES ".
        "JOIN CHANNEL ON CHANNEL.id_channel = QUOTES.id_channel ".
        "LEFT JOIN USER ON USER.id_user = QUOTES.id_user ".
        "WHERE CHANNEL.name = ? AND QUOTES.id_quotes = ?";

    my $dbh = _quote_dbh($self, $sNick) or return;
    my $sth = eval { $dbh->prepare($sQuery) };

    unless ($sth) {
        $self->{logger}->log(1, "mbQuoteView() SQL prepare error")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while reading quote.");
        return;
    }

    unless (eval { $sth->execute($sChannel, $id_quotes) }) {
        $self->{logger}->log(1, "mbQuoteView() SQL execute error")
            if $self->{logger};
        eval { $sth->finish; };
        botNotice($self, $sNick, "Database error while reading quote.");
        return;
    }

    # MB981: confirm the row/absence before display, recall accounting or
    # cleanup, which can clear the statement error. A failed read is not EOF.
    my $ref;
    my $read_ok = eval {
        $ref = $sth->fetchrow_hashref();
        die "quote view fetch failed\n" if $sth->can('err') && $sth->err;
        1;
    };
    eval { $sth->finish; };
    unless ($read_ok) {
        $self->{logger}->log(1, "mbQuoteView() SQL fetch error") if $self->{logger};
        botNotice($self, $sNick, "Database error while reading quote.");
        return;
    }

    if ($ref) {
        my $id_quotes  = $ref->{'id_quotes'};
        my $sQuoteText = $ref->{'quotetext'} // '';
        my $id_user    = $ref->{'id_user'};

        my $sUserhandle = $ref->{'user_nickname'};

        if (!defined($sUserhandle) || $sUserhandle eq "") {
            $sUserhandle = getUserhandle($self, $id_user);
        }

        $sUserhandle = (defined($sUserhandle) && ($sUserhandle ne "") ? $sUserhandle : "Unknown");

        # mb94-B3: extrait tronqué cohérent avec mbQuoteRand et mbQuoteSearch
        my $excerpt = $sQuoteText;
        $excerpt = _quote_excerpt($excerpt, 300);  # mb428-B1

        my $id_q = String::IRC->new($id_quotes)->bold;
        botPrivmsg($self, $sChannel, "($sUserhandle) [id: $id_q] $excerpt");
        _quote_bump_hits($self, $id_quotes, $dbh);   # mb501
        logBot($self, $message, $sChannel, "q view", @tArgs);
    }
    else {
        botPrivmsg($self, $sChannel, "Quote (id : $id_quotes) does not exist for channel $sChannel");
    }

    return 1;
}

                
sub mbQuoteSearch {
    my ($self, $message, $sNick, $sChannel, @tArgs) = @_;

    unless (defined($tArgs[0]) && $tArgs[0] ne '') {
        botNotice($self, $sNick, "q [search or s] <text> [word2 ...]");
        return;
    }

    my $MAXQUOTES = 50;

    my @words = grep { defined($_) && $_ ne '' } @tArgs;

    unless (@words) {
        botNotice($self, $sNick, "q [search or s] <text> [word2 ...]");
        return;
    }

    my @like_words = map {
        my $w = $_;
        $w =~ s/!/!!/g;
        $w =~ s/%/!%/g;
        $w =~ s/_/!_/g;
        $w;
    } @words;

    my $where_words = join(' AND ', map { q{q.quotetext LIKE ? ESCAPE '!'} } @like_words);
    my @binds_words = map { "%$_%" } @like_words;

    my $sQuery = "SELECT q.id_quotes, q.quotetext, q.id_user, q.ts
                  FROM QUOTES q
                  JOIN CHANNEL c ON c.id_channel = q.id_channel
                  WHERE c.name = ?
                    AND $where_words
                  ORDER BY q.id_quotes DESC
                  LIMIT ?";

    my $dbh = _quote_dbh($self, $sNick) or return;
    my $sth = eval { $dbh->prepare($sQuery) };

    unless ($sth) {
        $self->{logger}->log(1, "mbQuoteSearch SQL prepare error")
            if $self->{logger};
        botNotice($self, $sNick, "Database error during search.");
        return;
    }

    unless (eval { $sth->execute($sChannel, @binds_words, $MAXQUOTES + 1) }) {
        $self->{logger}->log(1, "mbQuoteSearch SQL execute error")
            if $self->{logger};
        eval { $sth->finish; };
        botNotice($self, $sNick, "Database error during search.");
        return;
    }

    my @rows;
    # MB980: publish only a complete, confirmed search. A fetch error after
    # some rows must not become a partial ranking or a false empty result.
    my $read_ok = eval {
        while (1) {
            my $ref = $sth->fetchrow_hashref;
            die "quote search fetch failed\n" if $sth->can('err') && $sth->err;
            last unless $ref;
            push @rows, $ref;
        }
        1;
    };
    eval { $sth->finish; };
    unless ($read_ok) {
        $self->{logger}->log(1, "mbQuoteSearch SQL fetch error") if $self->{logger};
        botNotice($self, $sNick, "Database error during search.");
        return;
    }

    my $display_text = join(' ', @words);

    if (!@rows) {
        botPrivmsg($self, $sChannel, "No quote found matching \"$display_text\" on $sChannel");
    }
    elsif (@rows > $MAXQUOTES) {
        botPrivmsg($self, $sChannel,
            "More than $MAXQUOTES quotes matching \"$display_text\" on $sChannel — please be more specific :)");
    }
    else {
        # mb93-IMP3: trier par pertinence (nb de mots matchés + fréquence)
        my @scored = map {
            my $qt = lc($_->{quotetext} // '');
            my $score = 0;
            $score += () = $qt =~ /\Q$_\E/gi for map { lc } @words;
            # Force a hash reference: a bare block here flattens the row.
            +{ %$_, _score => $score };
        } @rows;
        @scored = sort { $b->{_score} <=> $a->{_score} || $b->{id_quotes} <=> $a->{id_quotes} } @scored;

        my $count  = scalar @rows;
        my $id_list = join('|', map { $_->{id_quotes} } @scored[0..($count > 10 ? 9 : $count-1)]);
        $id_list .= ' ...' if $count > 10;
        botPrivmsg($self, $sChannel,
            "$count quote(s) matching \"$display_text\" on $sChannel : $id_list");

        # Afficher la plus pertinente
        my $best   = $scored[0];
        my $id_q   = String::IRC->new($best->{id_quotes})->bold;
        my $handle = getUserhandle($self, $best->{id_user}) || 'Unknown';

        # mb93-IMP3: extrait — afficher jusqu'à 200 chars avec "..." si tronqué
        my $excerpt = $best->{quotetext} // '';
        $excerpt = _quote_excerpt($excerpt, 200);  # mb428-B1

        botPrivmsg($self, $sChannel,
            "Best match on $best->{ts} by $handle (id : $id_q) $excerpt");
    }

    logBot($self, $message, $sChannel, "q search", @tArgs);
    return scalar(@rows);
}


sub mbQuoteRand {
    my ($self, $message, $sNick, $sChannel, @tArgs) = @_;

    return botNotice($self, $sNick, 'q [random or r]') if @tArgs;

    my $channel_key = lc($sChannel // '');
    my $last_id = $self->{_quote_last_rand}{$channel_key};
    my $sql_count = "SELECT COUNT(*), COUNT(CASE WHEN q.id_quotes = ? THEN 1 END)
         FROM QUOTES q
         JOIN CHANNEL c ON c.id_channel = q.id_channel
         WHERE c.name = ?";

    my $dbh = _quote_dbh($self, $sNick) or return;
    my ($sth_count, $count, $last_count);
    my $count_ok = eval {
        $sth_count = $dbh->prepare($sql_count) or die "quote random count prepare failed\n";
        $sth_count->execute($last_id, $sChannel) or die "quote random count execute failed\n";
        ($count, $last_count) = $sth_count->fetchrow_array;
        die "quote random count fetch failed\n" if $sth_count->can('err') && $sth_count->err;
        die "quote random count unavailable\n"
            if grep { !defined($_) || $_ !~ /\A[0-9]+\z/ } ($count, $last_count);
        1;
    };
    eval { $sth_count->finish } if $sth_count;
    unless ($count_ok) {
        $self->{logger}->log(1, "mbQuoteRand() SQL error while counting quotes")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while reading quotes.");
        return;
    }

    if ($count == 0) {
        botPrivmsg($self, $sChannel, "Quote database is empty for $sChannel");
        logBot($self, $message, $sChannel, "q random", @tArgs);
        return;
    }

    # The remembered quote may have been deleted. Shrink the draw only when
    # the query will actually exclude a row and another quote is available.
    my $exclude_last = $count > 1 && $last_count;
    my $offset = int(rand($count - ($exclude_last ? 1 : 0)));

    my $sql = $exclude_last
        ? "SELECT q.id_quotes, q.quotetext, q.id_user
             FROM QUOTES q
             JOIN CHANNEL c ON c.id_channel = q.id_channel
             WHERE c.name = ? AND q.id_quotes != ?
             ORDER BY q.id_quotes
             LIMIT 1 OFFSET ?"
        : "SELECT q.id_quotes, q.quotetext, q.id_user
             FROM QUOTES q
             JOIN CHANNEL c ON c.id_channel = q.id_channel
             WHERE c.name = ?
             ORDER BY q.id_quotes
             LIMIT 1 OFFSET ?";

    my @bind = $exclude_last
        ? ($sChannel, $last_id, $offset)
        : ($sChannel, $offset);

    my ($sth, $ref);
    my $read_ok = eval {
        $sth = $dbh->prepare($sql) or die "quote random draw prepare failed\n";
        $sth->execute(@bind) or die "quote random draw execute failed\n";
        $ref = $sth->fetchrow_hashref;
        die "quote random draw fetch failed\n" if $sth->can('err') && $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($read_ok) {
        $self->{logger}->log(1, "mbQuoteRand() SQL error while reading the selected quote")
            if $self->{logger};
        botNotice($self, $sNick, "Database error while reading quote.");
        return;
    }

    # A concurrent deletion can move the selected offset between the queries.
    unless ($ref) {
        botNotice($self, $sNick, 'No quote was available for this draw. Try !q random again.');
        return;
    }

    $self->{_quote_last_rand}{$channel_key} = $ref->{id_quotes};
    my $id_q   = String::IRC->new($ref->{id_quotes})->bold;
    my $handle = getUserhandle($self, $ref->{id_user}) || 'Unknown';
    my $text   = $ref->{quotetext} // '';
    $text = _quote_excerpt($text, 300);
    botPrivmsg($self, $sChannel, "($handle) [id: $id_q] $text");
    _quote_bump_hits($self, $ref->{id_quotes}, $dbh);
    logBot($self, $message, $sChannel, "q random", @tArgs);
    return 1;
}


sub mbQuoteStats {
    my ($self, $message, $sNick, $sChannel, @tArgs) = @_;

    return botNotice($self, $sNick, 'q stats') if @tArgs;

    my $sQuery = "SELECT COUNT(*) AS nbQuotes,
                UNIX_TIMESTAMP(MIN(ts)) AS minDate,
                UNIX_TIMESTAMP(MAX(ts)) AS maxDate
                FROM QUOTES
                JOIN CHANNEL ON CHANNEL.id_channel = QUOTES.id_channel
                WHERE CHANNEL.name = ?";

    my $dbh = _quote_dbh($self, $sNick) or return;
    my $sth = $dbh->prepare($sQuery);

    unless ($sth) {
        $self->{logger}->log(1, "mbQuoteStats() SQL prepare error: " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        botNotice($self, $sNick, "Database error while reading quote stats.");
        return;
    }

    unless ($sth && $sth->execute($sChannel)) {
        $self->{logger}->log(1, "mbQuoteStats() SQL execute error: " . $DBI::errstr . " Query : " . $sQuery)
            if $self->{logger};
        $sth->finish if $sth;
        botNotice($self, $sNick, "Database error while reading quote stats.");
        return;
    }

    my $ref = $sth->fetchrow_hashref();
    $sth->finish;

    unless ($ref) {
        $self->{logger}->log(1, "mbQuoteStats() fetchrow failed")
            if $self->{logger};
        return;
    }

    my $nbQuotes = $ref->{'nbQuotes'} // 0;
    if ($nbQuotes == 0) {
        botPrivmsg($self, $sChannel, "Quote database is empty for $sChannel");
        return;
    }

    my $minDate = $ref->{'minDate'};
    my $maxDate = $ref->{'maxDate'};

    my @int = (
        [ 'second', 1                ],
        [ 'minute', 60               ],
        [ 'hour',   60*60            ],
        [ 'day',    60*60*24         ],
        [ 'month',  60*60*24*30      ],
        [ 'year',   60*60*24*365     ],
    );

    my $now = time();
    my $oldest = defined($minDate) ? $now - $minDate : 0;
    my $newest = defined($maxDate) ? $now - $maxDate : 0;

    my $fmt_age = sub {
        my ($age) = @_;
        my $best = "0 second";

        for my $i (reverse @int) {
            my ($label, $secs) = @$i;
            if ($age >= $secs) {
                my $n = int($age / $secs);
                $best = "$n $label" . ($n > 1 ? "s" : "");
                last;
            }
        }

        return $best;
    };

    my $oldest_txt = $fmt_age->($oldest);
    my $newest_txt = $fmt_age->($newest);

    # mb93-IMP1: top contributeur
    my $top_contrib_str = '';
    {
        my $sth_top = $dbh->prepare(q{
            SELECT u.nickname, COUNT(*) AS cnt
            FROM QUOTES q
            JOIN CHANNEL c ON c.id_channel = q.id_channel
            LEFT JOIN USER u ON u.id_user = q.id_user
            WHERE c.name = ?
            GROUP BY q.id_user ORDER BY cnt DESC LIMIT 1
        });
        if ($sth_top && $sth_top->execute($sChannel)) {
            my $r = $sth_top->fetchrow_hashref; $sth_top->finish;
            if ($r && $r->{cnt} > 0) {
                my $who = $r->{nickname} // 'Anonymous';
                $top_contrib_str = " \x{2014} top: $who ($r->{cnt})";
            }
        }
    }

    botPrivmsg($self, $sChannel,
        "Quotes on $sChannel: $nbQuotes total \x{2014} oldest $oldest_txt ago, latest $newest_txt ago$top_contrib_str");
    logBot($self, $message, $sChannel, "q stats", @tArgs);
    return $nbQuotes;
}


# Modify a user's global level, autologin status, or fortniteid (Context version)


# ---------------------------------------------------------------------------
# mbQuoteByNick — !quote <nick>
# Return a random quote added by a specific nick.
# ---------------------------------------------------------------------------
sub mbQuoteByNick {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $sNick   = $ctx->nick;
    my $sChannel = $ctx->channel;
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    my $targetNick = $args[0];

    unless (@args == 1 && defined $targetNick && $targetNick ne '') {
        Mediabot::Helpers::botNotice($self, $sNick, "Syntax: quote <nick>");
        return;
    }

    # mb124-B2: escape SQL LIKE wildcards (_ et %) avant de construire la
    # pattern. Sans ce fix, un nick comme "bob_" matche "boba", "bobx", etc.
    # parce que `_` est interprete comme un wildcard SQL (un caractere
    # quelconque). Or `_` est un caractere valide dans les nicks IRC.
    # On utilise ESCAPE '!' (cf. mbDbSearchCommand_ctx dans DBCommands.pm).
    my $target_lc = lc($targetNick);
    my $target_esc = $target_lc;
    $target_esc =~ s/!/!!/g;
    $target_esc =~ s/%/!%/g;
    $target_esc =~ s/_/!_/g;
    my $like = $target_esc . '%';

    # Count matching quotes
    my $dbh = _quote_dbh($self, $sNick) or return;
    my $sth_count = $dbh->prepare(q{
        SELECT COUNT(*) AS cnt
        FROM QUOTES q
        JOIN CHANNEL c ON c.id_channel = q.id_channel
        JOIN USER    u ON u.id_user    = q.id_user
        WHERE c.name = ? AND LOWER(u.nickname) LIKE ? ESCAPE '!'
    });
    unless ($sth_count && $sth_count->execute($sChannel, $like)) {
        $self->{logger}->log(1, "mbQuoteByNick() count SQL error: $DBI::errstr");
        $sth_count->finish if $sth_count;
        return undef;
    }
    my $cnt_row = $sth_count->fetchrow_hashref;
    $sth_count->finish;
    my $count = $cnt_row->{cnt} // 0;

    # A4: fallback to fuzzy match if exact prefix not found
    if ($count == 0) {
        # mb124-B2: meme escape pour la pattern fuzzy
        my $fuzzy_like = '%' . $target_esc . '%';
        my $sth_fuz = $dbh->prepare(q{
            SELECT COUNT(*) AS cnt
            FROM QUOTES q
            JOIN CHANNEL c ON c.id_channel = q.id_channel
            JOIN USER    u ON u.id_user    = q.id_user
            WHERE c.name = ? AND LOWER(u.nickname) LIKE ? ESCAPE '!'
        });
        if ($sth_fuz && $sth_fuz->execute($sChannel, $fuzzy_like)) {
            my $r = $sth_fuz->fetchrow_hashref;
            $sth_fuz->finish;
            $count = $r->{cnt} // 0;
            $like  = $fuzzy_like if $count > 0;
        }
    }
    unless ($count > 0) {
        botNotice($self, $sNick, "No quotes from $targetNick on $sChannel.");
        return undef;
    }

    my $offset = int(rand($count));

    my $sth = $dbh->prepare(q{
        SELECT q.id_quotes, q.quotetext, u.nickname AS author
        FROM QUOTES q
        JOIN CHANNEL c ON c.id_channel = q.id_channel
        JOIN USER    u ON u.id_user    = q.id_user
        WHERE c.name = ? AND LOWER(u.nickname) LIKE ? ESCAPE '!'
        ORDER BY q.id_quotes
        LIMIT 1 OFFSET ?
    });
    unless ($sth) {
        $self->{logger}->log(1, "mbQuoteByNick() SQL prepare error: $DBI::errstr");
        return undef;
    }
    unless ($sth && $sth->execute($sChannel, $like, $offset)) {
        $self->{logger}->log(1, "mbQuoteByNick() SQL execute error: $DBI::errstr");
        $sth->finish if $sth;
        return undef;
    }
    my $row = $sth->fetchrow_hashref;
    $sth->finish;

    return undef unless $row;

    # Keep the last draw for the same case-insensitive channel and author filter.
    my $cache_key = lc($sChannel // '') . ":$target_lc";
    my $last_id   = $self->{_quote_bynick_last}{$cache_key};
    if (defined $last_id && $last_id == $row->{id_quotes} && $count > 1) {
        # MB924: draw uniformly from the other count-1 positions. Repeated
        # draws from the full range could exhaust every retry on the same quote.
        my $offset2 = int(rand($count - 1));
        $offset2++ if $offset2 >= $offset;
        my $sth2 = $dbh->prepare(q{
                SELECT q.id_quotes, q.quotetext, u.nickname AS author
                FROM QUOTES q
                JOIN CHANNEL c ON c.id_channel = q.id_channel
                JOIN USER    u ON u.id_user    = q.id_user
                WHERE c.name = ? AND LOWER(u.nickname) LIKE ? ESCAPE '!'
                ORDER BY q.id_quotes
                LIMIT 1 OFFSET ?
            });
        if ($sth2 && $sth2->execute($sChannel, $like, $offset2)) {
            my $r2 = $sth2->fetchrow_hashref; $sth2->finish;
            $row = $r2 if $r2;
        }
    }
    $self->{_quote_bynick_last}{$cache_key} = $row->{id_quotes};

    # mb101-IMP1: extrait tronqué 300 chars (cohérence avec mbQuoteRand)
    my $excerpt = $row->{quotetext} // '';
    $excerpt = _quote_excerpt($excerpt, 300);  # mb428-B1

    botPrivmsg($self, $sChannel,
        sprintf("[%d] <%s> %s", $row->{id_quotes}, $row->{author}, $excerpt));
    return 1;
}


# ---------------------------------------------------------------------------
# mbQuoteCount_ctx --- !quotecount [nick]
# Count quotes by author on the channel.
# ---------------------------------------------------------------------------
sub mbQuoteCount_ctx {
    my ($self, $sNick, $sChannel, $targetNick, @extra) = @_;

    return botNotice($self, $sNick, 'Syntax: quote count [nick] or quotecount [nick]')
        if @extra;

    my $total = !defined($targetNick) || $targetNick eq '';
    my ($sql, @bind);
    if ($total) {
        $sql = q{
            SELECT COUNT(*) AS cnt FROM QUOTES q
            JOIN CHANNEL c ON c.id_channel = q.id_channel
            WHERE c.name = ?
        };
        @bind = ($sChannel);
    } else {
        # mb124-B2: escape SQL LIKE wildcards (idem mbQuoteByNick)
        my $target_lc = lc($targetNick);
        my $target_esc = $target_lc;
        $target_esc =~ s/!/!!/g;
        $target_esc =~ s/%/!%/g;
        $target_esc =~ s/_/!_/g;
        my $like = $target_esc . '%';
        $sql = q{
            SELECT COUNT(*) AS cnt FROM QUOTES q
            JOIN CHANNEL c ON c.id_channel = q.id_channel
            JOIN USER u ON u.id_user = q.id_user
            WHERE c.name = ? AND LOWER(u.nickname) LIKE ? ESCAPE '!'
        };
        @bind = ($sChannel, $like);
    }

    # MB976: COUNT must produce a confirmed aggregate row. A failed fetch,
    # including DBI's non-throwing error mode, is not a genuine zero count.
    my $dbh = _quote_dbh($self, $sNick) or return;
    my ($sth, $row);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "quote count prepare failed\n";
        $sth->execute(@bind) or die "quote count execute failed\n";
        $row = $sth->fetchrow_hashref;
        die "quote count fetch failed\n" if $sth->can('err') && $sth->err;
        die "quote count result unavailable\n"
            unless ref($row) eq 'HASH' && defined($row->{cnt})
                && !ref($row->{cnt}) && "$row->{cnt}" =~ /\A[0-9]+\z/;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        $self->{logger}->log(1, "mbQuoteCount_ctx() SQL error while counting quotes")
            if $self->{logger};
        botNotice($self, $sNick, 'Database error.');
        return;
    }

    botPrivmsg($self, $sChannel, $total
        ? "$sChannel: $row->{cnt} quote(s) total"
        : "$targetNick: $row->{cnt} quote(s) on $sChannel");
    return 1;
}

# ---------------------------------------------------------------------------
# mbTopQuote_ctx --- !topquote [n]
# mb501: channel hall of fame — the most-recalled quotes, ranked by hits
# (bumped each time a quote is shown by id or at random). Read-only.
# ---------------------------------------------------------------------------
sub mbTopQuote_ctx {
    my ($self, $sNick, $sChannel, $arg, @extra) = @_;

    unless (isIrcChannelTarget($sChannel)) {
        botNotice($self, $sNick, 'Syntax: !topquote [n]  (use it in a channel)');
        return 1;
    }
    return botNotice($self, $sNick, 'Syntax: topquote [n] or halloffame [n]')
        if @extra;

    my $limit = 5;
    if (defined $arg && $arg =~ /^(\d{1,2})$/) {
        $limit = $1;
        $limit = 1  if $limit < 1;
        $limit = 10 if $limit > 10;
    }

    my $dbh = Mediabot::Helpers::current_dbh($self);
    unless ($dbh) { botNotice($self, $sNick, 'topquote: database unavailable.'); return 1; }

    # Tolerant of a pre-migration schema: if `hits` is missing, fall back to a
    # recent-quotes listing rather than erroring out.
    # MB977: reject partial/failed reads before publishing either listing.
    # Cleanup may clear the statement error and must not hide a good result.
    my $read = sub {
        my ($sql) = @_;
        my ($sth, $result);
        my $ok = eval {
            $sth = $dbh->prepare($sql) or die "topquote prepare failed\n";
            $sth->execute($sChannel, $limit) or die "topquote execute failed\n";
            $result = $sth->fetchall_arrayref({});
            die "topquote fetch failed\n" if $sth->can('err') && $sth->err;
            die "topquote result unavailable\n" unless ref($result) eq 'ARRAY';
            1;
        };
        eval { $sth->finish } if $sth;
        return $ok ? $result : undef;
    };
    my $ranked_by_hits = 1;
    my $rows = $read->(q{
            SELECT q.id_quotes AS id, q.quotetext AS txt, q.hits AS hits,
                   COALESCE(u.nickname, '?') AS author
            FROM QUOTES q
            JOIN CHANNEL c ON c.id_channel = q.id_channel
            LEFT JOIN USER u ON u.id_user = q.id_user
            WHERE c.name = ?
            ORDER BY q.hits DESC, q.id_quotes DESC
            LIMIT ?
        });
    if (!defined $rows) {
        $ranked_by_hits = 0;
        $rows = $read->(q{
            SELECT q.id_quotes AS id, q.quotetext AS txt,
                   COALESCE(u.nickname, '?') AS author
            FROM QUOTES q
            JOIN CHANNEL c ON c.id_channel = q.id_channel
            LEFT JOIN USER u ON u.id_user = q.id_user
            WHERE c.name = ?
            ORDER BY q.id_quotes DESC
            LIMIT ?
        });
    }

    unless (defined $rows) {
        botNotice($self, $sNick, 'topquote: database unavailable.');
        return;
    }
    unless (@$rows) {
        botPrivmsg($self, $sChannel, "No quotes yet on $sChannel — add some with !q add <text>.");
        return 1;
    }

    my $title = $ranked_by_hits
        ? "\x02Hall of fame\x02 $sChannel — most recalled quotes:"
        : "\x02Quotes\x02 $sChannel — latest:";
    botPrivmsg($self, $sChannel, $title);

    my $rank = 0;
    for my $r (@$rows) {
        $rank++;
        my $txt = _quote_excerpt($r->{txt} // '', 200);
        my $hits = defined $r->{hits} ? $r->{hits} : 0;
        my $suffix = $ranked_by_hits ? sprintf(" (%d recall%s)", $hits, $hits == 1 ? '' : 's') : '';
        botPrivmsg($self, $sChannel,
            sprintf("  %d. [id:%d] <%s> %s%s", $rank, $r->{id}, $r->{author}, $txt, $suffix));
    }
    return 1;
}

1;
