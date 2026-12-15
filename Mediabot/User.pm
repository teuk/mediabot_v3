package Mediabot::User;

use strict;
use warnings;
use Carp;

=head1 NAME

Mediabot::User - Represents a user in the Mediabot system.

=head1 SYNOPSIS

  use Mediabot::User;

  my $user = Mediabot::User->new($user_row);
  $user->set_dbh($dbh);
  $user->load_level();
  $user->maybe_autologin($bot, $hostmask);

=head1 DESCRIPTION

This module encapsulates a user known to the bot. It provides accessors,
privilege-level management, and optional auto-login logic.

=cut


sub _log {
    my ($logger, $level, $msg) = @_;
    $logger->log($level, $msg) if $logger;
}


# Constructor
sub new {
    my ($class, $args) = @_;

    croak "Mediabot::User->new expects a hashref" unless ref($args) eq 'HASH';

    my $self = {
        id           => $args->{id_user},
        nickname     => $args->{nickname},
        password     => $args->{password},
        username     => $args->{username},
        hostmasks    => $args->{hostmasks},
        info1        => $args->{info1},
        info2        => $args->{info2},
        level_id     => $args->{id_user_level},
        auth         => $args->{auth},
        level        => undef,
        level_desc   => undef,
        dbh          => $args->{dbh},  # optional
    };

    bless $self, $class;
    return $self;
}

=head2 Accessors

Read-only attribute accessors for the User object.

=over 4

=item B<id>

Returns the numeric user ID (C<id_user> in DB).

=item B<nickname>

Returns the user's registered nickname (primary identifier).

=item B<username>

Returns the login username (may differ from nickname).

=item B<password>

Returns the hashed password (MD5 or bcrypt depending on config).

=item B<info1>, B<info2>

Returns optional free-text info fields stored in the USER table.

=item B<level>

Returns the privilege level string (e.g. C<"Master">, C<"Administrator">,
C<"Owner">, C<"Voice">, C<"User">).

=item B<level_description>

Returns the human-readable description of the privilege level.

=item B<is_authenticated>

Returns C<1> if the user is currently logged in, C<0> otherwise.

=item B<hostmasks>

Returns an arrayref of known hostmasks for this user (from USER_HOSTMASK).

=back

=cut

sub id                { $_[0]->{id} }
sub nickname          { $_[0]->{nickname} }
sub username          { $_[0]->{username} }
sub password          { $_[0]->{password} }
sub info1             { $_[0]->{info1} }
sub info2             { $_[0]->{info2} }
sub level             { $_[0]->{level} }
sub level_description { $_[0]->{level_desc} }
sub is_authenticated  { $_[0]->{auth} ? 1 : 0 }
sub hostmasks         { $_[0]->{hostmasks} }

=head2 set_dbh($dbh)

Set or override the database handle for this user object.

=cut

sub set_dbh {
    my ($self, $dbh) = @_;
    $self->{dbh} = $dbh;
}

=head2 load_level([$dbh])

Loads the user's privilege level and description from the USER_LEVEL table.
Will use stored DBH if available. Previous role authority is cleared before
the read; a confirmed row publishes the replacement and returns 1. Missing
roles, missing prerequisites and SQL failures return 0 without retaining the
previous role. Authentication and account identity are not changed.

=cut

sub load_level {
    my ($self, $dbh) = @_;
    $dbh //= $self->{dbh};

    # A failed/empty refresh must not keep previously loaded authority. Keep
    # authentication and account identity separate from the role read below.
    @{$self}{qw(level level_desc)} = (undef, undef);
    return 0 unless $dbh && defined $self->{level_id};

    my $sql = "SELECT level, description FROM USER_LEVEL WHERE id_user_level = ?";
    my ($sth, $row);
    my $stage = 'prepare';
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "role prepare failed\n";
        $stage = 'execute';
        $sth->execute($self->{level_id}) or die "role execute failed\n";
        $stage = 'fetch';
        $row = $sth->fetchrow_hashref;
        die "role fetch failed\n" if $sth->err;
        die "invalid role row\n" if defined($row) && ref($row) ne 'HASH';
        1;
    };
    # Decide before finish can clear a DBI error. Cleanup must also run after
    # RaiseError exceptions, without turning them into stale cached privileges.
    eval { $sth->finish } if $sth;
    unless ($ok) {
        carp "load_level() SQL $stage error";
        return 0;
    }
    return 0 unless $row;

    @{$self}{qw(level level_desc)} = @{$row}{qw(level description)};
    return 1;
}


=head2 maybe_autologin($bot, $matched_hostmask)

Try to log in the user automatically using config-based or DB-based flags.

=cut

# Auto-login helper: authenticate user if autologin flag is set OR if host cloak matches "<nickname>.users.undernet.org"
sub maybe_autologin {
    my ($first, @rest) = @_;

    # Supported call styles:
    #   $user->maybe_autologin($bot, $irc_nick, $prefix)
    #   Mediabot::User::maybe_autologin($bot, $user, $irc_nick, $prefix)
    my ($bot, $user, $irc_nick, $prefix);
    if (ref($first) && ref($first) =~ /Mediabot::User/) {
        $user = $first;
        ($bot, $irc_nick, $prefix) = @rest;
    } else {
        ($bot, $user, $irc_nick, $prefix) = ($first, @rest);
    }

    return 0 unless $bot && $user;

    my $logger = $bot->{logger};

    require Mediabot::Auth;
    $bot->{auth} ||= Mediabot::Auth->new(
        dbh    => $bot->{dbh},
        logger => $bot->{logger},
        bot     => $bot,          # needed for noticeConsoleChan
        conf    => $bot->{conf},  # A3: consistency with LoginCommands::init_auth
        metrics => $bot->{metrics}, # mb362-B1: keep lazy Auth metrics-aware
    );

    my ($did, $why) = $bot->{auth}->maybe_autologin($user, ($prefix // ''));

    if ($did) {
        $user->{auth} = 1;

        my $session_nick = defined($irc_nick) && $irc_nick ne ''
            ? $irc_nick
            : (eval { $user->nickname } // $user->{nickname} // '');

        eval {
            $bot->_ensure_logged_in_state($user, $session_nick, ($prefix // ''));
            1;
        };
    }

    my $uid  = eval { $user->id }       // $user->{id};
    my $nick = eval { $user->nickname } // $user->{nickname} // '';

    $logger->log(
        3,
        sprintf(
            "[AUTOLOGIN] uid=%s nick=%s result=%s reason=%s",
            (defined $uid  ? $uid  : 'undef'),
            (defined $nick ? $nick : ''),
            ($did ? 1 : 0),
            (defined $why ? $why : '')
        )
    ) if $logger;

    return $did ? 1 : 0;
}


# Handle method for compatibility with other parts of the bot
sub handle {
    my ($self) = @_;
    return $self->{nickname};  # or put a field like 'handle' if needed
}


=head1 AUTHOR

Christophe <teuk@teuk.org>

=head2 handle

    my $handle = $user->handle;

Alias for C<nickname>. Returns the user's nickname.

=head2 has_level($required_level)

    $user->has_level('Master');   # 1 if Master or above
    $user->has_level('Administrator');

Returns C<1> if the user's privilege level is sufficient for C<$required_level>.
Level hierarchy (ascending privilege): C<User> < C<Administrator> < C<Master> < C<Owner>.

=cut

=head2 create($dbh, \%params, [$logger])

Create a new user in the USER table.
Params hash must contain:
  nickname  => string (required)
  hostmasks => string (required)
  level     => string or numeric level (optional, default 'User')
  password  => string (optional)
  info1/2   => string (optional)

Returns: Mediabot::User object on success, undef on failure.

With AutoCommit disabled, success is provisional until the caller commits.
Creation uses a private savepoint inside the caller's transaction.

=cut

my $create_sequence = 0;

sub create {
    my ($class, $dbh, $params, $logger) = @_;
    croak "create() requires DB handle" unless $dbh;
    croak "create() requires a hashref of params" unless ref($params) eq 'HASH';

    my $nickname = $params->{nickname} // '';
    my $level = $params->{level} // 'User';
    my @masks = split /,/, ($params->{hostmasks} // '');
    s/^\s+|\s+$//g for @masks;
    @masks = grep { length } @masks;
    unless ($nickname && @masks) {
        carp "Nickname and hostmask are required";
        return undef;
    }

    my ($sth, $user, $owned, $savepoint);
    my $stage = 'begin';
    my $finish = sub {
        my $cursor = $sth;
        undef $sth;
        $cursor->finish or die "finish failed\n";
    };
    my $read_one = sub {
        my ($sql, @bind) = @_;
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $sth->execute(@bind) or die "execute failed\n";
        my $row = $sth->fetchrow_hashref;
        die "fetch failed\n" if $sth->err;
        $finish->();
        return $row;
    };
    my $insert = sub {
        my $count = $sth->execute(@_);
        die "insert unconfirmed\n" unless defined($count) && "$count" eq '1' && !$sth->err;
    };

    my $ok = eval {
        if ($dbh->{AutoCommit}) {
            $dbh->begin_work or die "begin failed\n";
            $owned = 1;
        }
        $stage = 'level lookup';
        my $level_id = $level;
        unless ($level =~ /\A[0-9]+\z/) {
            my $row = $read_one->('SELECT id_user_level FROM USER_LEVEL WHERE description = ?', $level);
            $level_id = $row && $row->{id_user_level};
        }
        die "invalid level\n" unless defined($level_id) && $level_id =~ /\A[1-9][0-9]*\z/;

        # The unique nickname key also handles a competing insert after this read.
        $stage = 'duplicate check';
        die "duplicate\n" if $read_one->('SELECT id_user FROM USER WHERE nickname = ?', $nickname);
        unless ($owned) {
            $stage = 'savepoint';
            my $name = 'mb_user_create_' . $$ . '_' . ++$create_sequence;
            $dbh->do("SAVEPOINT $name") or die "savepoint failed\n";
            $savepoint = $name;
        }

        $stage = 'account insert';
        $sth = $dbh->prepare(q{
            INSERT INTO USER (nickname, password, username, id_user_level, info1, info2, auth)
            VALUES (?, ?, NULL, ?, ?, ?, 0)
        }) or die "prepare failed\n";
        $insert->($nickname, $params->{password}, $level_id, $params->{info1}, $params->{info2});
        my $id = $dbh->last_insert_id(undef, undef, undef, undef);
        $id //= $dbh->{mysql_insertid};
        die "invalid id\n" unless defined($id) && $id =~ /\A[1-9][0-9]*\z/;
        $finish->();

        $stage = 'hostmask insert';
        $sth = $dbh->prepare('INSERT INTO USER_HOSTMASK (id_user, hostmask) VALUES (?, ?)')
            or die "prepare failed\n";
        $insert->($id, $_) for @masks;
        $finish->();

        $stage = 'account reload';
        my $row = $read_one->(q{
            SELECT id_user, nickname, password, username, id_user_level, auth, info1, info2
            FROM USER WHERE id_user = ? AND nickname = ?
        }, $id, $nickname);
        die "account mismatch\n" unless $row && $row->{id_user} eq $id
            && $row->{id_user_level} eq $level_id;
        $user = $class->new({ %$row, dbh => $dbh, hostmasks => \@masks });
        $stage = 'role reload';
        $user->load_level($dbh) or die "role missing\n";

        if ($owned) {
            $stage = 'commit';
            $dbh->commit or die "commit failed\n";
        } else {
            $stage = 'release';
            $dbh->do("RELEASE SAVEPOINT $savepoint") or die "release failed\n";
        }
        1;
    };
    unless ($ok) {
        eval { $sth->finish } if $sth;
        my $clean = eval {
            if ($owned) {
                $dbh->rollback or die "rollback failed\n";
            } elsif ($savepoint) {
                $dbh->do("ROLLBACK TO SAVEPOINT $savepoint") or die "rollback failed\n";
                $dbh->do("RELEASE SAVEPOINT $savepoint") or die "release failed\n";
            }
            1;
        };
        my $message = "create() failed at $stage";
        $message .= ' (rollback unconfirmed)' unless $clean;
        _log($logger, 1, $message);
        carp $message unless $clean;
        return undef;
    }
    return $user;
}


# Return true if user's level is >= required level
# Hierarchy (lower is stronger):
# Owner(0) > Master(1) > Administrator(2) > User(3)
sub has_level {
    my ($self, $required) = @_;

    return 0 unless defined $required && $required ne '';

    # Current user level (string)
    my $current = eval { $self->level_description }
               || eval { $self->level }
               || '';

    return 0 unless $current ne '';

    my %level_rank = (
        owner          => 0,
        master         => 1,
        administrator  => 2,
        user           => 3,
    );

    my $cur_lc = lc($current);
    my $req_lc = lc($required);

    # Safe deny if unknown level
    return 0
        unless exists $level_rank{$cur_lc}
            && exists $level_rank{$req_lc};

    # Lower or equal rank == sufficient privilege
    return ($level_rank{$cur_lc} <= $level_rank{$req_lc}) ? 1 : 0;
}

1;