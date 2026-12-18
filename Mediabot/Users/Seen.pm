package Mediabot::Users::Seen;

use strict;
use warnings;
use utf8;
use Exporter 'import';
use Mediabot::Helpers ();
use Mediabot::IRC::CaseMapping qw(fold_irc);

our @EXPORT_OK = qw(mbSeen_ctx read_seen_rows);

# Preserve the historical facade's call-time transport hooks.
sub botPrivmsg { goto &Mediabot::UserCommands::botPrivmsg }
sub botNotice  { goto &Mediabot::UserCommands::botNotice }
sub logBot     { goto &Mediabot::UserCommands::logBot }

# A successful empty result and a failed read must never share the same path.
# Finish even when RaiseError throws, and withhold partially fetched matches.
sub read_seen_rows {
    my ($dbh, $sql, @bind) = @_;
    my ($sth, @rows);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "seen_prepare\n";
        $sth->execute(@bind) or die "seen_execute\n";
        while (my $row = $sth->fetchrow_hashref) { push @rows, $row }
        die "seen_fetch\n" if $sth->err;
        1;
    };
    my $error = $@;
    eval { $sth->finish } if $sth;
    die $error unless $ok;
    return \@rows;
}

# Online, persisted and archived last-seen lookups, scoped by the requested channel.
sub mbSeen_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();
    @args = grep { defined && $_ ne '' } @args;

    unless (@args) {
        botNotice($self, $nick, "Syntax: seen <nick> [#channel]  (wildcard: seen teu*)");
        return;
    }

    my $target_input = shift @args;
    $target_input =~ s/^\s+|\s+\z//g;

    my $targetNick = lc($target_input);  # normalize for USER_SEEN PK lookup

    # Resolve scope once for exact and wildcard lookups. Use the same channel
    # classifier as Context/output, so &, ! and + never become global queries.
    my $chan_for_part;
    if (@args && Mediabot::Helpers::isIrcChannelTarget($args[0])) {
        $chan_for_part = shift @args;
    } else {
        my $cc = $ctx->channel // '';
        $chan_for_part = $cc if Mediabot::Helpers::isIrcChannelTarget($cc);
    }

    # mb86-IMP1: wildcard support — seen teu* → liste jusqu'à 5 nicks correspondants
    if ($target_input =~ /[*?]/) {
        my $is_private = !defined($ctx->channel) || $ctx->channel eq '';
        my $dest       = $is_private ? $nick : ($ctx->channel);
        # mb127-B3: convert IRC glob (*, ?) to SQL LIKE while escaping literal
        # LIKE metacharacters from the user input. Without ESCAPE, nicks such
        # as "bob_foo*" made "_" behave as a wildcard.
        my $like_pat = '';
        for my $ch (split //, lc($target_input)) {
            if    ($ch eq '*') { $like_pat .= '%';  }
            elsif ($ch eq '?') { $like_pat .= '_';  }
            elsif ($ch eq '!') { $like_pat .= '!!'; }
            elsif ($ch eq '%') { $like_pat .= '!%'; }
            elsif ($ch eq '_') { $like_pat .= '!_'; }
            else               { $like_pat .= $ch;  }
        }
        my $chan_for_wc = $chan_for_part;
        my ($sql_wc, @bind_wc);
        if ($chan_for_wc) {
            $sql_wc = q{
                SELECT nick, channel, seen_at, event_type
                FROM USER_SEEN
                WHERE nick LIKE ? ESCAPE '!' AND channel = ?
                ORDER BY seen_at DESC LIMIT 5
            };
            @bind_wc = ($like_pat, $chan_for_wc);
        } else {
            $sql_wc = q{
                SELECT nick, channel, seen_at, event_type
                FROM USER_SEEN
                WHERE nick LIKE ? ESCAPE '!'
                ORDER BY seen_at DESC LIMIT 5
            };
            @bind_wc = ($like_pat);
        }
        my $rows = eval {
            my $dbh = Mediabot::Helpers::current_dbh($self) or die "seen_database_unavailable\n";
            read_seen_rows($dbh, $sql_wc, @bind_wc);
        };
        unless ($rows) {
            botNotice($self, $nick, 'Database error.'); return;
        }
        my @wc_rows = @$rows;
        unless (@wc_rows) {
            my $scope = $chan_for_wc ? " on $chan_for_wc" : '';
            botNotice($self, $nick, "No nicks matching '$target_input'$scope.");
            return 1;
        }
        my $count = scalar @wc_rows;
        botNotice($self, $nick, "$count nick(s) matching '$target_input':");
        for my $r (@wc_rows) {
            botNotice($self, $nick, sprintf('  %s — last seen %s on %s (%s)',
                $r->{nick}, $r->{seen_at}, $r->{channel}, $r->{event_type}));
        }
        logBot($self, $ctx->message, ($is_private ? undef : $dest), 'seen', $target_input);
        return 1;
    }

    my $is_private = !defined($ctx->channel) || $ctx->channel eq '';
    my $dest_chan  = $ctx->channel;

    # Check if the nick is currently online before hitting the DB.
    # If seen <nick> #channel was requested, keep this online check scoped
    # to that channel instead of reporting an unrelated channel.
    {
        my %hChannelsNicks = %{ $self->gethChannelNicks() // {} };

        # Fold only the live lookup, using this connection's advertised rules.
        # Unknown/unavailable ISUPPORT keeps the conservative lc-only behavior.
        # Persisted SQL keys and displayed nick/channel spelling stay unchanged.
        my $mapping = eval { $self->{irc}->isupport('CASEMAPPING') };
        $mapping = defined($mapping) && !ref($mapping) ? lc($mapping) : 'ascii';
        my $wanted_nick = fold_irc($targetNick, $mapping);
        my $wanted_channel = defined($chan_for_part)
            ? fold_irc($chan_for_part, $mapping) : undef;
        for my $chan (sort keys %hChannelsNicks) {
            next if defined($wanted_channel) && fold_irc($chan, $mapping) ne $wanted_channel;

            my @nicks = $self->gethChannelsNicksOnChan($chan);
            my ($online_nick) = grep { defined($_) && fold_irc($_, $mapping) eq $wanted_nick } @nicks;

            if (defined($online_nick) && $online_nick ne '') {
                my $msg = "$online_nick is currently online on $chan.";

                if ($is_private) {
                    botNotice($self, $ctx->nick, $msg);
                } else {
                    botPrivmsg($self, $dest_chan, $msg);
                }

                logBot($self, $ctx->message, ($is_private ? undef : $dest_chan), "seen", $targetNick);
                return 1;
            }
        }
    }

    my $fmt_host = sub {
        my ($h) = @_; $h //= ''; $h =~ s/^.*!//; return $h;
    };

    # mb497: sanitize a stored last_msg for display — strip IRC formatting
    # codes and control chars, collapse whitespace, bound length so a single
    # seen line stays readable on IRC.
    my $fmt_last = sub {
        my ($txt) = @_;
        return '' unless defined $txt && $txt ne '';
        $txt =~ s/[\x02\x0f\x16\x1d\x1f]//g;         # bold/reset/reverse/italic/underline
        $txt =~ s/\x03[0-9]{0,2}(?:,[0-9]{1,2})?//g; # ASCII mIRC colour parameters
        $txt =~ s/\x04[0-9a-f]{6}(?:,[0-9a-f]{6})?//ig; # hexadecimal colours
        $txt =~ s/[\x00-\x1f\x7f]/ /g;               # remaining control chars -> space
        $txt =~ s/\s{2,}/ /g;
        $txt =~ s/^\s+|\s+$//g;
        # The shared helper measures wire bytes; Perl length counts characters
        # for decoded database text and must not bypass that budget.
        $txt = Mediabot::Helpers::truncate_utf8($txt, 200, '...');
        return $txt;
    };

    my $fmt_ago = sub {
        my ($uts) = @_;
        my $secs = time() - ($uts // 0);
        return 'just now' if $secs < 5;
        # V7: show seconds for small intervals (avoids '0m ago')
        return "${secs}s ago" if $secs < 60;
        my $d = int($secs / 86400);
        my $h = int(($secs % 86400) / 3600);
        my $m = int(($secs % 3600) / 60);
        my @p;
        push @p, "${d}d" if $d;
        push @p, "${h}h" if $h;
        push @p, "${m}m" if $m || (!$d && !$h);
        return join(' ', @p) . ' ago';
    };

    my $dbh = eval { Mediabot::Helpers::current_dbh($self) };
    unless ($dbh) {
        botNotice($self, $nick, 'Database error.');
        return;
    }

    # --- 1. Check USER_SEEN first (persisted, covers messages + joins) ---
    # If seen <nick> #channel was requested, keep the persisted lookup scoped
    # to that channel too. Otherwise, keep the historical global lookup.
    my $seen_row;
    my $pending = Mediabot::Users::SeenWriter::pending($self, $targetNick);
    if ($pending && (!defined($chan_for_part) || lc($pending->{channel}) eq lc($chan_for_part))) {
        $seen_row = $pending;
    } else {
        my ($sql, @bind);

        if (defined($chan_for_part) && $chan_for_part ne '') {
            $sql = q{
                SELECT nick, channel, userhost, event_type, last_msg, new_nick,
                       seen_at, UNIX_TIMESTAMP(seen_at) AS seen_uts
                FROM USER_SEEN
                WHERE nick = ? AND channel = ?
                ORDER BY seen_at DESC
                LIMIT 1
            };
            @bind = ($targetNick, $chan_for_part);
        }
        else {
            # mb86-B3: ORDER BY seen_at DESC — sans ORDER BY, MariaDB retourne
            # une ligne arbitraire quand le nick est présent sur plusieurs canaux
            $sql = q{
                SELECT nick, channel, userhost, event_type, last_msg, new_nick,
                       seen_at, UNIX_TIMESTAMP(seen_at) AS seen_uts
                FROM USER_SEEN
                WHERE nick = ?
                ORDER BY seen_at DESC
                LIMIT 1
            };
            @bind = ($targetNick);
        }

        my $rows = eval { read_seen_rows($dbh, $sql, @bind) };
        unless ($rows) {
            botNotice($self, $nick, 'Database error.');
            return;
        }
        $seen_row = $rows->[0];
    }

    # --- 2. Fallback: CHANNEL_LOG events (older data pre-USER_SEEN) ---
    my ($quit, $part, $chanlog);

    unless ($seen_row) {
        # mb576-B1: pre-USER_SEEN history may already live in the archive.
        my $id_channel = 0;

        if (defined $chan_for_part) {
            # MB962: a cache miss must not turn a scoped request into a global
            # history query. Resolve the existing DB identity or stop here.
            $id_channel = Mediabot::Helpers::channel_id_cached($self, $chan_for_part);
            unless ($id_channel) {
                botNotice($self, $nick, 'Channel unavailable.');
                return;
            }
        }

        # Archive rows retain their live IDs. Use the same timestamp/ID
        # order when picking the best row from the two source queries.
        my $best;
        my $keep_newest = sub {
            my ($row) = @_;
            my $order = $best
                ? (($row->{uts} // 0) <=> ($best->{uts} // 0)
                    || $row->{id_channel_log} <=> $best->{id_channel_log})
                : 1;
            $best = $row if $order > 0;
        };

        if (defined($chan_for_part) && $id_channel) {
            # mb576-B1: LIMIT 1 par table, la fusion garde la plus recente
            # (le dernier passage d'un ancien vit dans l'archive).
            my $seen_chan_g = Mediabot::Helpers::channel_log_gather($self, $dbh,
                "SELECT ts, UNIX_TIMESTAMP(ts) AS uts, userhost, publictext, event_type, id_channel_log
                 FROM __CLSRC__ cl
                 WHERE id_channel = ?
                   AND nick = ?
                   AND event_type IN ('message', 'public', 'action', 'join', 'part', 'quit')
                 ORDER BY ts DESC, id_channel_log DESC LIMIT 1",
                [ $id_channel, $targetNick ], $keep_newest, 'all');
            # mb578-B1: panne LIVE = echec franc — sans quoi seen pourrait
            # repondre depuis une archive ancienne seule.
            unless ($seen_chan_g->{live_ok}) {
                botNotice($self, $nick, 'Database error.');
                return;
            }
            if (my $r = $best) {
                $chanlog = {
                    ts    => $r->{ts},
                    uts   => $r->{uts} // 0,
                    host  => $r->{userhost} // '',
                    text  => $r->{publictext} // '',
                    event => (($r->{event_type} // 'message') =~ /\A(?:public|action)\z/
                        ? 'message' : ($r->{event_type} // 'message')),
                };
            }
        }
        else {
            # mb576-B1: LIMIT 1 par table, fusion = le quit le plus recent.
            my $seen_quit_g = Mediabot::Helpers::channel_log_gather($self, $dbh,
                "SELECT ts, UNIX_TIMESTAMP(ts) AS uts, userhost, publictext, id_channel_log
                 FROM __CLSRC__ cl
                 WHERE nick = ? AND event_type = 'quit'
                 ORDER BY ts DESC, id_channel_log DESC LIMIT 1",
                [ $targetNick ], $keep_newest, 'presence');
            unless ($seen_quit_g->{live_ok}) {
                botNotice($self, $nick, 'Database error.');
                return;
            }
            if (my $r = $best) {
                $quit = {
                    ts   => $r->{ts},
                    uts  => $r->{uts} // 0,
                    host => $r->{userhost} // '',
                    text => $r->{publictext} // '',
                };
            }
        }
    }

    # --- Build message ---
    my $msg;

    if ($seen_row) {
        my $host = $fmt_host->($seen_row->{userhost});
        my $ago  = $fmt_ago->($seen_row->{seen_uts});
        my $ev   = $seen_row->{event_type} // 'message';
        my $chan  = $seen_row->{channel} // '';

        if ($ev eq 'message') {
            my $last = $fmt_last->($seen_row->{last_msg});
            $msg = "$targetNick ($host) was last seen $ago"
                 . ($chan ? " on $chan" : '')
                 . ($last ne '' ? " saying: $last" : '');
        } elsif ($ev eq 'join') {
            $msg = "$targetNick ($host) was last seen joining $chan $ago";
        } elsif ($ev eq 'part') {
            my $last = $fmt_last->($seen_row->{last_msg});
            $msg = "$targetNick ($host) was last seen parting $chan $ago"
                 . ($last ne '' ? " ($last)" : '');
        } elsif ($ev eq 'quit') {
            my $last = $fmt_last->($seen_row->{last_msg});
            $msg = "$targetNick ($host) was last seen quitting $ago"
                 . ($last ne '' ? " ($last)" : '');
        } elsif ($ev eq 'nick') {
            my $nn = $seen_row->{new_nick} // '?';
            $msg = "$targetNick ($host) was last seen $ago changing nick to $nn";
        } else {
            $msg = "$targetNick ($host) was last seen $ago ($ev)";
        }
    } elsif ($chanlog) {
        my $host = $fmt_host->($chanlog->{host});
        my $txt  = $fmt_last->($chanlog->{text});
        my $ev   = $chanlog->{event} // 'message';
        my $ago  = $fmt_ago->($chanlog->{uts});

        if ($ev eq 'message') {
            $msg = "$targetNick ($host) was last seen $ago on $chan_for_part"
                 . ($txt ne '' ? " saying: $txt" : '');
        }
        elsif ($ev eq 'join') {
            $msg = "$targetNick ($host) was last seen joining $chan_for_part $ago";
        }
        elsif ($ev eq 'part') {
            $msg = "$targetNick ($host) was last seen parting $chan_for_part $ago"
                 . ($txt ne '' ? " ($txt)" : '');
        }
        elsif ($ev eq 'quit') {
            $msg = "$targetNick ($host) was last seen quitting $ago"
                 . ($txt ne '' ? " ($txt)" : '');
        }
        else {
            $msg = "$targetNick ($host) was last seen $ago on $chan_for_part ($ev)";
        }
    } elsif ($quit || $part) {
        # Fallback CHANNEL_LOG path for global seen lookup.
        my $quit_uts = $quit ? ($quit->{uts} // 0) : 0;
        my $part_uts = $part ? ($part->{uts} // 0) : 0;
        if ($part_uts && $part_uts >= $quit_uts && $chan_for_part) {
            my $host = $fmt_host->($part->{host});
            my $txt  = $fmt_last->($part->{text});
            $msg = "$targetNick ($host) was last seen parting $chan_for_part : $part->{ts}"
                 . ($txt ne '' ? " ($txt)" : '');
        } else {
            my $host = $fmt_host->($quit->{host});
            my $txt  = $fmt_last->($quit->{text});
            $msg = "$targetNick ($host) was last seen quitting : $quit->{ts}"
                 . ($txt ne '' ? " ($txt)" : '');
        }
    } else {
        $msg = "I don't remember seeing nick $targetNick.";
    }

    # mb497: activity hint — append how many messages this nick posted in the
    # last 24h on the relevant channel, so "seen 3h ago" also tells you whether
    # they are an active regular or a ghost. Best-effort, never blocks the
    # answer; only when we can resolve a channel and the nick was actually seen.
    if ($msg !~ /^I don't remember/) {
        my $act_chan = $chan_for_part
            || ($seen_row ? $seen_row->{channel} : undef);
        if (Mediabot::Helpers::isIrcChannelTarget($act_chan)) {
            my $chan_obj = $self->{channels}{lc $act_chan};
            my $id_channel = $chan_obj ? eval { $chan_obj->get_id } : undef;
            if (defined $id_channel) {
                my ($sth_act, $c);
                my $activity_ok = eval {
                    $sth_act = $dbh->prepare(q{
                    SELECT COUNT(*) AS c
                    FROM CHANNEL_LOG
                    WHERE id_channel = ?
                      AND nick = ?
                      AND event_type IN ('public','action')
                      AND ts >= NOW() - INTERVAL 24 HOUR
                    }) or die "seen_activity_prepare\n";
                    $sth_act->execute($id_channel, $targetNick) or die "seen_activity_execute\n";
                    my $row = $sth_act->fetchrow_hashref;
                    die "seen_activity_fetch\n" if $sth_act->err;
                    $c = $row ? ($row->{c} // 0) : 0;
                    1;
                };
                eval { $sth_act->finish } if $sth_act;
                if ($activity_ok) {
                    $msg .= " [$c msg in last 24h]" if $c > 0;
                }
            }
        }
    }

    if ($is_private) {
        botNotice($self, $nick, $msg);
        logBot($self, $ctx->message, undef, "seen", $targetNick);
    } else {
        botPrivmsg($self, $dest_chan, $msg);
        logBot($self, $ctx->message, $dest_chan, "seen", $targetNick);
    }

    return 1;
}

1;
