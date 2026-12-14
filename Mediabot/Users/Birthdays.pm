package Mediabot::Users::Birthdays;

use strict;
use warnings;
use utf8;
use Exporter 'import';
use Time::Local qw(timegm timelocal);
use Time::Piece;
use Mediabot::Helpers ();

our @EXPORT_OK = qw(
    userBirthday_ctx
    _birthday_add_ctx
    _birthday_del_ctx
    _birthday_valid_date
    _birthday_mmdd_from_value
    _birthday_days_ahead
    _birthday_next_ctx
);

# Historical command transports remain replaceable at call time.
sub botPrivmsg { goto &Mediabot::UserCommands::botPrivmsg }
sub botNotice  { goto &Mediabot::UserCommands::botNotice }
sub logBot     { goto &Mediabot::UserCommands::logBot }

# Public birthday lookup and authenticated add/delete dispatch.
sub userBirthday_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel;
    my $message = $ctx->message;

    # Normalize args
    my @args = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    unless (@args) {
        botNotice($self, $nick, "Syntax: birthday <username>");
        return;
    }

    # Helper: where to reply
    my $is_private = (!defined($channel) || $channel eq '');
    my $reply_chan = $channel;

    #
    # birthday <username>
    #
    if (@args == 1 && $args[0] !~ /^(add|del|next)$/i) {
        my $target = $args[0];

        my ($sth, $row);
        my $read_ok = eval {
            my $dbh = Mediabot::Helpers::current_dbh($self) or die "database unavailable\n";
            $sth = $dbh->prepare("SELECT birthday FROM USER WHERE nickname = ?");
            die "prepare failed\n" unless $sth;
            die "execute failed\n" unless $sth->execute($target);
            $row = $sth->fetchrow_hashref;
            die "fetch failed\n" if $sth->err;
            1;
        };
        # Check the read before cleanup, which can clear the DBI error state.
        eval { $sth->finish } if $sth;
        unless ($read_ok) {
            eval { $self->{logger}->log(1, "userBirthday_ctx() database read failed.") }
                if $self->{logger};
            botNotice($self, $nick, "Database error.");
            return;
        }

        if ($row) {
            if (defined $row->{birthday} && $row->{birthday} ne '') {
                my $msg = "${target}'s birthday is $row->{birthday}";
                $is_private ? botNotice($self, $nick, $msg) : botPrivmsg($self, $reply_chan, $msg);
            } else {
                my $msg = "User $target has no defined birthday.";
                $is_private ? botNotice($self, $nick, $msg) : botPrivmsg($self, $reply_chan, $msg);
            }
        } else {
            my $msg = "Unknown user $target";
            $is_private ? botNotice($self, $nick, $msg) : botPrivmsg($self, $reply_chan, $msg);
        }

        return 1;
    }

    #
    # birthday next
    #
    if ($args[0] =~ /^next$/i) {
        return _birthday_next_ctx($ctx);
    }

    #
    # birthday add|del user ...
    # Requires: authenticated + Administrator
    #
    my $user = $ctx->user || $self->get_user_from_message($message);
    unless ($user && $user->is_authenticated) {
        botNotice($self, $nick,
            "You must be logged in to use this command - /msg "
          . $self->{irc}->nick_folded
          . " login username password");
        return;
    }

    unless (eval { $user->has_level("Administrator") }) {
        botNotice($self, $nick, "Your level does not allow you to use this command.");
        return;
    }

    my ($mode, $kwd, $target, $date) = @args;

    unless (defined $mode && $mode =~ /^(add|del)$/i && defined $kwd && $kwd =~ /^user$/i && defined $target && $target ne '') {
        botNotice($self, $nick, "Syntax: birthday add user <username> [dd/mm | dd/mm/YYYY]");
        botNotice($self, $nick, "Syntax: birthday del user <username>");
        return;
    }

    if ($mode =~ /^add$/i) {
        return _birthday_add_ctx($ctx, $target, $date);
    }

    if ($mode =~ /^del$/i) {
        return _birthday_del_ctx($ctx, $target);
    }

    botNotice($self, $nick, "Syntax: birthday add user <username> [dd/mm | dd/mm/YYYY]");
    return;
}


# An empty cursor means an unknown user only after a successful fetch.
sub _birthday_target {
    my ($dbh, $target) = @_;
    my ($sth, $row);
    my $ok = eval {
        $sth = $dbh->prepare('SELECT id_user, birthday FROM USER WHERE nickname = ?')
            or die "prepare failed\n";
        $sth->execute($target) or die "execute failed\n";
        $row = $sth->fetchrow_hashref;
        die "fetch failed\n" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    die "birthday lookup failed\n" unless $ok;
    return $row;
}

sub _store_birthday {
    my ($self, $nick, $target, $value, $mode) = @_;
    my ($sth, $user);
    my $ok = eval {
        my $dbh = Mediabot::Helpers::current_dbh($self);
        die "database unavailable\n" unless $dbh && $dbh->{AutoCommit};
        $user = _birthday_target($dbh, $target);
        if ($user) {
            my $id = $user->{id_user} or die "invalid user\n";
            $sth = $dbh->prepare('UPDATE USER SET birthday = ? WHERE id_user = ?')
                or die "prepare failed\n";
            my $affected = $sth->execute($value, $id);
            die "write unconfirmed\n" unless defined($affected) && !$sth->err
                && ($affected eq '1' || $affected eq '0E0');
            # MariaDB may report zero changes when the value already matches.
            # Confirm the target still exists without replaying the UPDATE.
            if ($affected eq '0E0') {
                my $saved = _birthday_target($dbh, $target);
                die "birthday unconfirmed\n" unless $saved && $saved->{id_user} == $id
                    && (defined($value) ? defined($saved->{birthday}) && $saved->{birthday} eq $value
                                        : !defined($saved->{birthday}));
            }
        }
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($ok) {
        eval { $self->{logger}->log(1, "_birthday_${mode}_ctx() database write failed.") }
            if $self->{logger};
        botNotice($self, $nick, "Database error.");
        return;
    }
    unless ($user) {
        botNotice($self, $nick, "Unknown user: $target");
        return;
    }
    return 1;
}

# Validate and set a stored birthday, or clear it when no date is supplied.
sub _birthday_add_ctx {
    my ($ctx, $target, $date) = @_;
    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    unless (defined $target && $target ne '') {
        botNotice($self, $nick, "Syntax: birthday add user <username> [dd/mm | dd/mm/YYYY]");
        return;
    }

    # Validate and normalize date
    my $normalized;
    if (!defined $date || $date eq '') {
        # No date — clear birthday
        $normalized = undef;
    } elsif ($date =~ m{^([0-9]{1,2})/([0-9]{1,2})(?:/([0-9]{4}))?$}) {
        my ($d, $m, $y) = ($1, $2, $3);

        my $check_year = defined($y) ? $y : 2000; # leap year, allows 29/02 without storing a year

        unless (_birthday_valid_date($check_year, $m, $d)) {
            botNotice($self, $nick, "Invalid birthday date.");
            return;
        }

        $normalized = defined $y
            ? sprintf("%04d-%02d-%02d", $y, $m, $d)
            : sprintf("%02d-%02d", $m, $d);
    } else {
        botNotice($self, $nick, "Date format must be dd/mm or dd/mm/YYYY.");
        return;
    }

    # A1: guard against oversized values before UPDATE
    if (defined($normalized) && length($normalized) > 10) {
        botNotice($self, $nick, "Internal error: date value too long.");
        return;
    }

    return unless _store_birthday($self, $nick, $target, $normalized, 'add');

    my $msg = defined $normalized
        ? "Birthday set to $normalized for $target."
        : "Birthday cleared for $target.";
    botNotice($self, $nick, $msg);
    logBot($self, $ctx->message, undef, "birthday add", "$target " . ($normalized // ''));
    return 1;
}


# Clear a registered user's birthday.
sub _birthday_del_ctx {
    my ($ctx, $target) = @_;
    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    unless (defined $target && $target ne '') {
        botNotice($self, $nick, "Syntax: birthday del user <username>");
        return;
    }

    return unless _store_birthday($self, $nick, $target, undef, 'del');

    botNotice($self, $nick, "Birthday cleared for $target.");
    logBot($self, $ctx->message, undef, "birthday del", $target);
    return 1;
}


# Validate an actual Gregorian date, including leap years.
sub _birthday_valid_date {
    my ($year, $month, $day) = @_;

    return 0 unless defined($year)  && $year  =~ /^[0-9]{4}\z/;
    return 0 unless defined($month) && $month =~ /^[0-9]{1,2}\z/;
    return 0 unless defined($day)   && $day   =~ /^[0-9]{1,2}\z/;

    return 0 if $month < 1 || $month > 12;
    return 0 if $day   < 1 || $day   > 31;

    # B3/A3: validate days-per-month (use provided year or 2000 as leap-year reference)
    my $check_year = (defined($year) && $year =~ /^[0-9]{4}\z/) ? $year : 2000;
    my @days_in_month = (0, 31,
        ($check_year % 4 == 0 && ($check_year % 100 != 0 || $check_year % 400 == 0))
            ? 29 : 28,
        31, 30, 31, 30, 31, 31, 30, 31, 30, 31);
    return 0 if $day > $days_in_month[$month];

    my $epoch = eval { timegm(0, 0, 12, $day, $month - 1, $year) };
    return 0 if $@ || !defined($epoch);

    my @check = gmtime($epoch);

    return (
        $check[5] + 1900 == $year
        && $check[4] + 1 == $month
        && $check[3] == $day
    ) ? 1 : 0;
}


# Read the canonical MM-DD or YYYY-MM-DD storage format.
sub _birthday_mmdd_from_value {
    my ($birthday) = @_;

    return undef unless defined($birthday) && !ref($birthday)
        && $birthday =~ /\A(?:([0-9]{4})-)?([0-9]{2})-([0-9]{2})\z/;
    my ($year, $month, $day) = ($1, $2, $3);
    return undef unless _birthday_valid_date($year // 2000, $month, $day);
    return ($month, $day);
}


# Count days on the local calendar, including DST and Feb 29 observance.
sub _birthday_days_ahead {
    my ($month, $day, $now) = @_;

    # Reject malformed components before comparisons or leap-day arithmetic.
    return undef unless _birthday_valid_date(2000, $month, $day);

    $now //= time();

    # mb399-B1: calendrier LOCAL, cohérent avec l'annonce automatique
    # (check_birthdays_today utilise localtime). Avant, ce helper comptait en
    # gmtime : sur un serveur en Europe/Paris, entre minuit et 01:00/02:00
    # locales, "!birthday next" affichait "in 1d" un anniversaire qui était
    # déjà "today" (et déjà annoncé sur le canal).
    my @today = localtime($now);
    my $year  = $today[5] + 1900;

    my $today_epoch = timelocal(0, 0, 12, $today[3], $today[4], $year);

    for my $offset (0 .. 4) {
        my $candidate_year = $year + $offset;

        # mb434-R1: aligner "!birthday next" sur l'annonce automatique (mb433).
        # Un anniversaire du 29 février est OBSERVÉ le 28 février les années non
        # bissextiles (c'est ce jour-là que check_birthdays_today le fête).
        # Avant, ce helper sautait les années non bissextiles pour un 29/02 et
        # renvoyait le prochain 29 février réel (jusqu'à ~4 ans plus tard),
        # désaccordé avec l'annonce.
        my ($obs_month, $obs_day) = ($month, $day);
        if ($month == 2 && $day == 29) {
            my $leap = ($candidate_year % 4 == 0
                && ($candidate_year % 100 != 0 || $candidate_year % 400 == 0)) ? 1 : 0;
            ($obs_month, $obs_day) = (2, 28) unless $leap;
        }

        next unless _birthday_valid_date($candidate_year, $obs_month, $obs_day);

        my $candidate_epoch = eval {
            timelocal(0, 0, 12, $obs_day, $obs_month - 1, $candidate_year)
        };
        next unless defined $candidate_epoch;
        next if $candidate_epoch < $today_epoch;

        # mb399-B1: ARRONDI au plus proche, pas troncature : un midi->midi
        # local vaut 23 h le jour du passage à l'heure d'été (82800 s), que
        # int() tronquerait à 0 jour.
        return int(($candidate_epoch - $today_epoch) / 86400 + 0.5);
    }

    return undef;
}


# List at most ten birthdays within the next thirty days.
sub _birthday_next_ctx {
    my ($ctx) = @_;

    my $self = $ctx->bot;
    my $nick = $ctx->nick;

    my $window_days = 30;

    my ($sth, @upcoming);
    my $now = time();
    my $read_ok = eval {
        my $dbh = Mediabot::Helpers::current_dbh($self) or die "database unavailable\n";
        $sth = $dbh->prepare(q{
            SELECT nickname, birthday
            FROM USER
            WHERE birthday IS NOT NULL AND birthday != ''
        });
        die "prepare failed\n" unless $sth;
        die "execute failed\n" unless $sth->execute;
        while (my $row = $sth->fetchrow_hashref) {
            my ($month, $day) = _birthday_mmdd_from_value($row->{birthday});
            next unless defined($month) && defined($day);

            my $days_ahead = _birthday_days_ahead($month, $day, $now);
            next unless defined($days_ahead);
            next if $days_ahead > $window_days;

            push @upcoming, {
                nick       => $row->{nickname},
                bday       => $row->{birthday},
                mmdd       => sprintf("%02d-%02d", $month, $day),
                days_ahead => $days_ahead,
            };
        }
        # EOF is valid only when DBI confirms that fetching did not fail.
        die "fetch failed\n" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    unless ($read_ok) {
        eval { $self->{logger}->log(1, "_birthday_next_ctx() database read failed.") }
            if $self->{logger};
        botNotice($self, $nick, "Database error.");
        return;
    }

    @upcoming = sort {
        $a->{days_ahead} <=> $b->{days_ahead}
            || lc($a->{nick}) cmp lc($b->{nick})
    } @upcoming;

    @upcoming = @upcoming[0 .. 9] if @upcoming > 10;  # cap at 10

    unless (@upcoming) {
        botNotice($self, $nick, "No upcoming birthdays in the next $window_days days.");
        return 1;
    }

    botNotice($self, $nick, "Upcoming birthdays in the next $window_days days:");

    for my $u (@upcoming) {
        my $when = $u->{days_ahead} == 0
            ? 'today'
            : "in $u->{days_ahead}d";

        botNotice($self, $nick, "  $u->{nick} : $u->{bday} ($when)");
    }

    return 1;
}

1;
