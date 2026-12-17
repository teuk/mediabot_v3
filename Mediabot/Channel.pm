package Mediabot::Channel;

use strict;
use warnings;
use DBI;

sub new {
    my ($class, $args) = @_;
    my $self = {
        id          => $args->{id},
        name        => $args->{name},
        description => $args->{description} || '',
        topic       => $args->{topic},
        tmdb_lang   => $args->{tmdb_lang},
        timezone    => $args->{timezone} || 'UTC',
        chanmode    => $args->{chanmode},
        auto_join   => $args->{auto_join},
        key         => $args->{key},
        db          => $args->{db},      # optional reconnect owner
        dbh         => $args->{dbh},     # needed for SQL updates
        irc         => $args->{irc},     # needed for IRC operations
        logger      => $args->{logger},  # optional logger
    };
    bless $self, $class;
    return $self;
}


sub _log {
    my ($self, $level, $msg) = @_;
    $self->{logger}->log($level, $msg) if $self->{logger};
}

# Cached channels must follow the same connection owner as the bot. Without
# an owner, retain the historical dbh-only API. A failed reconnect clears the
# cached handle instead of falling back to a connection already known dead.
sub _current_dbh {
    my ($self) = @_;
    if (defined $self->{db}) {
        local $@;
        my $dbh = eval { $self->{db}->ensure_connected() };
        $self->{dbh} = $dbh;
        $self->_log(1, "Channel database connection check failed") if $@;
    }
    return $self->{dbh};
}

# Command-facing settings need a confirmed result before publishing a value.
# Keep the boolean setter API and optionally report why no change was made.
sub _execute_update_confirmed {
    my ($self, $field, $value, $status, $expected) = @_;
    $$status = 'unconfirmed' if ref($status) eq 'SCALAR';
    my %columns = (key => '`key`', chanmode => 'chanmode',
                   auto_join => 'auto_join', description => 'description',
                   tmdb_lang => 'tmdb_lang', timezone => 'timezone', topic => 'topic');
    my $column = $columns{$field} or return 0;
    my $dbh = $self->_current_dbh;
    return 0 unless $dbh && $dbh->{AutoCommit} && defined $self->{id};

    my ($sth, $result);
    my $finish = sub {
        my $cursor = $sth;
        undef $sth;
        $cursor->finish or die "cleanup failed\n";
    };
    my $ok = eval {
        my $sql = "UPDATE CHANNEL SET $column=? WHERE id_channel=?";
        my @bind = ($value, $self->{id});
        # FOUND_ROWS can report a matched row even when nothing changed.
        # Compare text bytes so case and trailing spaces survive SQL collations.
        if ($field eq 'auto_join') {
            $sql .= ' AND auto_join <> ?';
            push @bind, $value;
        } elsif ($field =~ /\A(?:key|chanmode|description)\z/) {
            $sql .= " AND ($column IS NULL OR HEX($column) <> HEX(?))";
            push @bind, $value;
        }
        # A timezone change can reset achievements. Guard both the initial
        # change and compensation against another writer, even with FOUND_ROWS.
        if ($field eq 'timezone' && defined $expected) {
            $sql .= ' AND timezone = ? AND timezone <> ?';
            push @bind, $expected, $value;
        }
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        my $count = $sth->execute(@bind);
        die "write failed\n" unless defined($count) && !$sth->err;
        $finish->();
        if ("$count" eq '1') {
            $result = 'changed';
        } elsif ("$count" eq '0E0' || "$count" eq '0') {
            # Same handle, exact comparison (including case), no write replay.
            $sth = $dbh->prepare("SELECT $column FROM CHANNEL WHERE id_channel=?")
                or die "read prepare failed\n";
            $sth->execute($self->{id}) or die "read failed\n";
            my $row = $sth->fetchrow_arrayref;
            die "fetch failed\n" if $sth->err;
            $result = !$row ? 'missing'
                : defined($row->[0]) && $row->[0] eq $value ? 'unchanged' : 'unconfirmed';
            $finish->();
        } else {
            die "unexpected row count\n";
        }
        1;
    };
    unless ($ok) {
        eval { $sth->finish } if $sth;
        $self->_log(1, "set_$field() database update unconfirmed");
        return 0;
    }
    $$status = $result if ref($status) eq 'SCALAR';
    my $confirmed = $result eq 'changed' || $result eq 'unchanged';
    # A pending snapshot may predate even an unchanged, confirmed value.
    ++$self->{_cache_revision} if $confirmed;
    return $confirmed;
}


# ------------------------
# GETTERS
# ------------------------

# Get channel ID
sub get_id         { return shift->{id}; }

# Get channel name (e.g. #channel)
sub get_name       { return shift->{name}; }

# Get channel description
sub get_description { return shift->{description}; }

# Get current topic
sub get_topic      { return shift->{topic}; }

# Get TMDB language (e.g. en-US, fr-FR)
sub get_tmdb_lang  { return shift->{tmdb_lang}; }

# Get the channel civil-time policy (IANA timezone, e.g. Europe/Paris)
sub get_timezone   { return shift->{timezone} || 'UTC'; }

# Get channel key (password)
sub get_key        { return shift->{key}; }

# Get auto_join status
sub get_auto_join        { return shift->{auto_join}; }

# Get chanmode status
sub get_chanmode        { return shift->{chanmode}; }

# Get user level in this channel
# Get user level in this channel
sub get_user_level {
    my ($self, $nickname) = @_;

    my $dbh = $self->_current_dbh or return 0;
    return 0 unless defined($self->{id}) && defined($nickname) && $nickname ne '';

    my $sql = q{
        SELECT level
        FROM USER
        JOIN USER_CHANNEL USING (id_user)
        WHERE id_channel = ?
          AND nickname = ?
    };

    my $sth = $dbh->prepare($sql);

    unless ($sth) {
        $self->_log(1, "get_user_level() SQL prepare error: $DBI::errstr Query: $sql");
        return 0;
    }

    unless ($sth->execute($self->{id}, $nickname)) {
        $self->_log(1, "get_user_level() SQL execute error: $DBI::errstr Query: $sql");
        $sth->finish;
        return 0;
    }

    my $level = 0;
    if (my $ref = $sth->fetchrow_hashref) {
        $level = $ref->{level} // 0;
    }

    $sth->finish;
    return $level;
}


# Get user info (level, automode, greet) in this channel
# Get user info (level, automode, greet) in this channel
sub get_user_info {
    my ($self, $nickname) = @_;

    my $info = {
        level    => 0,
        automode => 'None',
        greet    => 'None',
    };

    my $dbh = $self->_current_dbh or return $info;
    return $info unless defined($self->{id}) && defined($nickname) && $nickname ne '';

    my $sql = q{
        SELECT level, automode, greet
        FROM USER
        JOIN USER_CHANNEL USING (id_user)
        WHERE id_channel = ?
          AND nickname = ?
    };

    my $sth = $dbh->prepare($sql);

    unless ($sth) {
        $self->_log(1, "get_user_info() SQL prepare error: $DBI::errstr Query: $sql");
        return $info;
    }

    unless ($sth->execute($self->{id}, $nickname)) {
        $self->_log(1, "get_user_info() SQL execute error: $DBI::errstr Query: $sql");
        $sth->finish;
        return $info;
    }

    if (my $ref = $sth->fetchrow_hashref) {
        $info->{level}    = $ref->{level}    if defined $ref->{level};
        $info->{automode} = $ref->{automode} if defined $ref->{automode};
        $info->{greet}    = $ref->{greet}    if defined $ref->{greet};
    }

    $sth->finish;
    return $info;
}




# ------------------------
# SETTERS (with database update)
# ------------------------

# An empty topic clears it. Publish only a confirmed value.
sub set_topic {
    my ($self, $new_topic, $status) = @_;
    return 0 unless defined $new_topic;

    my $ok = $self->_execute_update_confirmed('topic', $new_topic, $status);
    $self->{topic} = $new_topic if $ok;
    return $ok ? 1 : 0;
}


# Publish the language only after a confirmed write or exact readback.
sub set_tmdb_lang {
    my ($self, $new_lang, $status) = @_;
    return 0 unless defined $new_lang;

    my $ok = $self->_execute_update_confirmed('tmdb_lang', $new_lang, $status);
    $self->{tmdb_lang} = $new_lang if $ok;
    return $ok ? 1 : 0;
}


# Set the channel IANA timezone and update DB. Validation belongs to the
# command boundary so this storage object stays usable by installers/tests.
sub set_timezone {
    my ($self, $new_timezone, $status, $expected) = @_;
    return 0 unless defined($new_timezone) && $new_timezone ne '';

    my $ok = $self->_execute_update_confirmed('timezone', $new_timezone, $status, $expected);
    $self->{timezone} = $new_timezone if $ok;
    return $ok ? 1 : 0;
}


# Set channel key (password) and update DB
# Set channel key (password) and update DB
sub set_key {
    my ($self, $new_key, $status) = @_;
    return 0 unless defined $new_key;
    # A4: validate key — no spaces, max 64 chars
    if ($new_key ne '' && ($new_key =~ /\s/ || length($new_key) > 64)) {
        $self->_log(1, "set_key(): invalid key rejected (spaces or too long)");
        return 0;
    }

    my $ok = $self->_execute_update_confirmed('key', $new_key, $status);

    $self->{key} = $new_key if $ok;
    return $ok ? 1 : 0;
}


# Set channel description and update DB
# Set channel description and update DB
sub set_description {
    my ($self, $new_description, $status) = @_;
    return 0 unless defined $new_description;

    my $ok = $self->_execute_update_confirmed('description', $new_description, $status);

    $self->{description} = $new_description if $ok;
    return $ok ? 1 : 0;
}


# Set channel mode (chanmode) and update DB
# Set channel mode (chanmode) and update DB
sub set_chanmode {
    my ($self, $new_chanmode, $status) = @_;
    return 0 unless defined $new_chanmode;
    # mb143-B2: validation chanmode IRC. Le regex precedent /^[+-]?[a-zA-Z]+$/
    # n'acceptait qu'UN seul prefix +/- suivi de lettres, rejetant les modes
    # mixtes standards comme "+stn-k" (set s,t,n et unset k) ou "+ms-Lr".
    # Ces formes sont legitimes RFC 2812 / IRCv3. Le nouveau regex accepte
    # une ou plusieurs sequences {+/-}lettres, avec longueur totale plafonnee.
    if ($new_chanmode ne '' && ($new_chanmode !~ /^([+-][a-zA-Z]+)+$/ || length($new_chanmode) > 32)) {
        $self->_log(1, "set_chanmode(): invalid mode rejected");
        return 0;
    }

    my $ok = $self->_execute_update_confirmed('chanmode', $new_chanmode, $status);

    $self->{chanmode} = $new_chanmode if $ok;
    return $ok ? 1 : 0;
}


# Set auto_join flag and update DB
# Set auto_join flag and update DB
sub set_auto_join {
    my ($self, $new_auto_join, $status) = @_;
    return 0 unless defined $new_auto_join;

    my $ok = $self->_execute_update_confirmed('auto_join', $new_auto_join, $status);

    $self->{auto_join} = $new_auto_join if $ok;
    return $ok ? 1 : 0;
}


# ------------------------
# Channel Methods
# ------------------------

sub exists_in_db {
    my ($self) = @_;

    my $dbh = $self->_current_dbh or return undef;
    return undef unless defined($self->{name}) && $self->{name} ne '';

    my $sql = "SELECT id_channel FROM CHANNEL WHERE name = ?";
    my $sth = $dbh->prepare($sql);

    unless ($sth) {
        $self->_log(1, "exists_in_db() SQL prepare error: $DBI::errstr Query: $sql");
        return undef;
    }

    unless ($sth->execute($self->{name})) {
        $self->_log(1, "exists_in_db() SQL execute error: $DBI::errstr Query: $sql");
        $sth->finish;
        return undef;
    }

    my ($id_channel) = $sth->fetchrow_array;
    $sth->finish;

    return $id_channel;
}


sub create_in_db {
    my ($self) = @_;

    my $dbh = $self->_current_dbh or return undef;
    my $name = $self->{name};
    return undef unless defined($name) && length($name) && $dbh->{AutoCommit};

    # Own the transaction. Never publish a previous connection or object ID.
    my ($started, $sth, $id);
    my $finish = sub {
        my $cursor = $sth;
        undef $sth;
        $cursor->finish or die "cleanup failed\n";
    };
    my $ok = eval {
        $dbh->begin_work or die "begin failed\n";
        $started = 1;
        $sth = $dbh->prepare("INSERT INTO CHANNEL (name, description, auto_join) VALUES (?, ?, ?)")
            or die "prepare failed\n";
        my $count = $sth->execute($name, $self->{description} || $name, 1);
        die "insert unconfirmed\n" unless defined($count) && "$count" eq '1' && !$sth->err;
        $finish->();

        $id = $dbh->last_insert_id(undef, undef, undef, undef);
        die "invalid identity\n" unless defined($id) && $id =~ /\A[1-9][0-9]*\z/ && !$dbh->err;
        $sth = $dbh->prepare("SELECT name FROM CHANNEL WHERE id_channel = ?")
            or die "lookup prepare failed\n";
        $sth->execute($id) or die "lookup failed\n";
        my $row = $sth->fetchrow_arrayref;
        die "identity mismatch\n" unless !$sth->err && $row && defined($row->[0]) && $row->[0] eq $name;
        $finish->();
        $dbh->commit or die "commit unconfirmed\n";
        1;
    };
    unless ($ok) {
        eval { $sth->finish } if $sth;
        my $clean = !$started || eval { $dbh->{AutoCommit} || $dbh->rollback };
        $self->_log(1, $clean ? "create_in_db() channel creation unconfirmed"
                              : "create_in_db() rollback unconfirmed");
        return undef;
    }
    $self->{id} = $id;
    return $id;
}


=head1 NAME

Mediabot::Channel - Objet représentant un canal IRC dans Mediabot

=head1 SYNOPSIS

    use Mediabot::Channel;

    my $channel = Mediabot::Channel->new({
        id   => 42,
        name => '#france',
        dbh  => $dbh,
        irc  => $irc,
    });

    my $name = $channel->get_name;
    $channel->set_topic("Nouveau topic");
    my $level = $channel->get_user_level('Teuk');

=head1 DESCRIPTION

Ce module fournit une interface orientée objet pour manipuler les canaux IRC gérés par Mediabot.

Il permet de récupérer ou modifier dynamiquement les propriétés stockées en base de données :
nom, topic, description, mot de passe, mode IRC, langue TMDB, auto-join, etc.

Il offre aussi des méthodes utilitaires pour gérer les utilisateurs associés à un canal.

=head1 CONSTRUCTEUR

=head2 new

    my $channel = Mediabot::Channel->new(\%args);

Crée un nouvel objet Mediabot::Channel.

Clés reconnues dans %args :

=over 4

=item * id

ID numérique du canal (id_channel)

=item * name

Nom IRC du canal (e.g. #monchan)

=item * description

Description libre du canal

=item * topic

Topic IRC courant (non synchrone)

=item * tmdb_lang

Langue TMDB liée (ex: 'fr-FR')

=item * timezone

Fuseau horaire IANA du canal (ex: C<Europe/Paris>). La valeur par défaut est
C<UTC>.

=item * chanmode

Modes IRC (ex: +ntk)

=item * auto_join

Booléen : rejoindre automatiquement au démarrage

=item * key

Mot de passe IRC (clé de canal)

=item * dbh

Handle DBI à la base de données MariaDB/MySQL

=item * irc

Objet IRC (Net::Async::IRC)

=back

=head1 ACCESSEURS (GETTERS)

=head2 get_id

Retourne l’ID du canal (id_channel)

=head2 get_name

Retourne le nom du canal (ex: #gwen)

=head2 get_description

Retourne la description actuelle du canal

=head2 get_topic

Retourne le topic enregistré pour ce canal

=head2 get_tmdb_lang

Retourne la langue TMDB associée (ex: en-US)

=head2 get_timezone

Retourne le fuseau horaire IANA utilisé pour le calendrier civil du canal.

=head2 get_key

Retourne la clé IRC (mot de passe du canal)

=head2 get_auto_join

Retourne le statut auto_join (0 ou 1)

=head2 get_chanmode

Retourne le chanmode actuel (ex: +nt)

=head2 get_user_level

    my $level = $channel->get_user_level($nickname);

Retourne le niveau d’un utilisateur donné dans ce canal (via USER_CHANNEL)

=head2 get_user_info

    my $info = $channel->get_user_info($nickname);

Retourne une hashref contenant :

    {
        level    => <niveau>,
        automode => <mode>,
        greet    => <greet text>
    }

=head1 MUTATEURS (SETTERS)

Toutes les méthodes suivantes modifient à la fois l’objet *et* la base SQL.

=head2 set_topic

    $channel->set_topic("Bienvenue sur #gwen");

Met à jour le topic en base et en cache après confirmation. Une chaîne vide
efface le topic. Le second argument facultatif est une référence scalaire
qui reçoit le résultat de la tentative en base (C<changed>, C<unchanged>,
C<missing> ou C<unconfirmed>).

=head2 set_tmdb_lang

    $channel->set_tmdb_lang("fr-FR");

Met à jour la langue TMDB associée.

=head2 set_timezone

    $channel->set_timezone("Europe/Paris");

Met à jour le fuseau horaire civil du canal.

=head2 set_key

    $channel->set_key("s3cret");

Met à jour la clé (mot de passe) IRC du canal.

=head2 set_description

    $channel->set_description("Canal de Gwen et Teuk");

Met à jour la description libre du canal.

=head2 set_chanmode

    $channel->set_chanmode("+ntk");

Met à jour les modes IRC du canal.

=head2 set_auto_join

    $channel->set_auto_join(1);

Définit si le bot rejoint automatiquement ce canal au lancement.

=head1 MÉTHODES CANAL / DB

=head2 exists_in_db

    my $id = $channel->exists_in_db;

Vérifie si le canal existe dans la base (par nom). Retourne l’ID s’il existe, undef sinon.

=head2 create_in_db

    my $id = $channel->create_in_db;

Crée le canal dans sa propre transaction avec AutoCommit initialement actif.
Retourne le nouvel identifiant après vérification et validation de la transaction.
En cas de résultat incertain, retourne C<undef> et conserve l’identifiant précédent en cache.
Vérifier la base avant toute nouvelle tentative.

=head1 AUTEUR

Christophe L. (Teuk)

=head1 LICENCE

MIT License - Libre réutilisation avec attribution.

=cut

1;
