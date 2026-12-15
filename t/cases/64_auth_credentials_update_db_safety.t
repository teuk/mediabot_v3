# t/cases/64_auth_credentials_update_db_safety.t
# =============================================================================
# Regression checks for Auth credential/autologin DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;
use Mediabot::Auth ();
use DBI;

{
    package MB1711::Log;
    sub log { push @{$_[0]}, $_[2] }

    package MB1711::DB;
    sub prepare {
        my ($db,$sql) = @_;
        my $read = $sql =~ /^SELECT auth/;
        push @{$db->{ops}}, $read ? 'read' : 'write';
        return undef if $db->{fault} eq 'prepare';
        die "private diagnostic\n" if $db->{fault} eq 'prepare_die';
        return bless {db=>$db, read=>$read}, 'MB1711::Statement';
    }

    package MB1711::Statement;
    sub execute {
        my ($self,@args) = @_;
        my $db = $self->{db};
        die "private diagnostic\n" if $db->{fault} eq 'execute_die';
        return undef if $db->{fault} eq 'execute';
        $db->{binds} = \@args unless $self->{read};
        return $self->{read} || ($db->{rows} // 0) ne '0' ? 1 : '0E0';
    }
    sub rows { $_[0]{db}{rows} }
    sub fetchrow_hashref {
        my $db = $_[0]{db};
        die "private diagnostic\n" if $db->{fault} eq 'read_die';
        return undef unless defined $db->{stored};
        return {auth=>$db->{stored}};
    }
    sub err {
        my ($self) = @_;
        return $self->{db}{fault} eq ($self->{read} ? 'read_err' : 'write_err');
    }
    sub finish {
        my ($self) = @_;
        ++$self->{db}{finished};
        die "private diagnostic\n" if $self->{db}{fault} eq 'finish_die';
        return $self->{db}{fault} ne ($self->{read} ? 'read_finish' : 'finish');
    }
}

sub _slurp_auth_credentials_safety {
    my ($path) = @_;

    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub _extract_sub_auth_credentials_safety {
    my ($src, $name) = @_;

    my $start = index($src, "sub $name");
    die "sub $name not found" if $start < 0;

    my $brace = index($src, "{", $start);
    die "opening brace for $name not found" if $brace < 0;

    my $depth      = 0;
    my $in_single  = 0;
    my $in_double  = 0;
    my $in_comment = 0;
    my $escape     = 0;

    for (my $i = $brace; $i < length($src); $i++) {
        my $c = substr($src, $i, 1);

        if ($in_comment) {
            $in_comment = 0 if $c eq "\n";
            next;
        }

        if ($in_single) {
            if ($c eq "\\" && !$escape) {
                $escape = 1;
                next;
            }

            if ($c eq "'" && !$escape) {
                $in_single = 0;
            }

            $escape = 0;
            next;
        }

        if ($in_double) {
            if ($c eq "\\" && !$escape) {
                $escape = 1;
                next;
            }

            if ($c eq '"' && !$escape) {
                $in_double = 0;
            }

            $escape = 0;
            next;
        }

        if ($c eq "#") {
            $in_comment = 1;
            next;
        }

        if ($c eq "'") {
            $in_single = 1;
            next;
        }

        if ($c eq '"') {
            $in_double = 1;
            next;
        }

        if ($c eq "{") {
            $depth++;
        }
        elsif ($c eq "}") {
            $depth--;

            if ($depth == 0) {
                return substr($src, $start, $i - $start + 1);
            }
        }
    }

    die "end of sub $name not found";
}

return sub {
    my ($assert) = @_;

    my $src    = _slurp_auth_credentials_safety(File::Spec->catfile('.', 'Mediabot', 'Auth.pm'));
    my $verify = _extract_sub_auth_credentials_safety($src, 'verify_credentials');
    my $auto   = _extract_sub_auth_credentials_safety($src, 'maybe_autologin');

    $assert->ok(
        $verify =~ /unless \(\$dbh\)/,
        'verify_credentials handles missing DB handle'
    );

    $assert->ok(
        $verify =~ /unless \(defined\(\$user_id_or_nick\) && \$user_id_or_nick ne ''\)/,
        'verify_credentials rejects empty lookup key'
    );

    $assert->ok(
        $verify =~ /unless \(\$sth\)/,
        'verify_credentials handles prepare failure'
    );

    $assert->ok(
        $verify =~ /verify_credentials: DB prepare error/,
        'verify_credentials logs prepare failure'
    );

    $assert->ok(
        $verify =~ /unless \(\$sth->execute\(\$val\)\)/,
        'verify_credentials handles execute failure'
    );

    $assert->ok(
        $verify =~ /\$sth->finish;\s*return 0;/s,
        'verify_credentials finishes statement on execute failure'
    );

    $assert->ok(
        $verify =~ /\$sth->finish;\s*unless \(\$row\)/s,
        'verify_credentials finishes statement before row handling'
    );

    $assert->ok(
        $verify !~ /eval\s*\{\s*my \$sth = \$dbh->prepare/s,
        'verify_credentials no longer wraps unchecked DB calls in eval'
    );

    $assert->ok(
        $auto =~ /unless \(\$dbh\)/,
        'maybe_autologin handles missing DB handle'
    );

    $assert->ok(
        $auto =~ /my \$sql_update = "UPDATE USER SET auth=1, last_login=NOW\(\) WHERE id_user=\?"/,
        'maybe_autologin keeps auth update query'
    );

    my $log = bless [],'MB1711::Log';
    my $user = {id_user=>7,nickname=>'Example',username=>'#AUTOLOGIN#',
        auth=>0,hostmasks=>'*!ident@one.example'};
    for my $case (
        [1, '', undef, 1, 'write'],
        [0, '', 1, 1, 'write,read'],
        ['0E0', '', 1, 1, 'write,read'],
        [0, '', 0, 0, 'write,read'],
        [0, '', undef, 0, 'write,read'],
        (map { [0, $_, 1, 0, 'write,read'] } qw(read_err read_die read_finish)),
        (map { [$_, '', 1, 0, 'write'] } (undef,-1,2)),
        (map { [1, $_, 1, 0, 'write'] } qw(prepare prepare_die execute execute_die write_err finish finish_die)),
    ) {
        my ($rows,$fault,$stored,$expected,$ops) = @$case;
        my $db = bless {rows=>$rows,fault=>$fault,stored=>$stored,ops=>[],finished=>0}, 'MB1711::DB';
        my $auth = Mediabot::Auth->new(dbh=>$db,logger=>$log);
        my ($ok,$reason) = $auth->maybe_autologin($user,'Live!ident@one.example');
        my $label = join(' ', 'auth update', $rows // 'unknown', $fault, $stored // 'absent');
        $assert->is($ok,$expected,"$label outcome");
        $assert->is($auth->is_logged_in_id(7),$expected,"$label local flag");
        $assert->is(exists($auth->{sessions}{live}) ? 1 : 0,$expected,"$label local session");
        $assert->is(join(',',@{$db->{ops}}),$ops,"$label no repeated write");
        $assert->is($db->{finished},scalar(@{$db->{ops}}) - ($fault =~ /^prepare/ ? 1 : 0),
            "$label cleanup once per statement");
        if ($fault =~ /^(prepare|execute)/) {
            my $stage = $1;
            $assert->is($reason,"db_update_" . $stage . "_failed","$label retains reason");
        }
    }

    for my $stored (0,1,undef) {
        my $db = bless {rows=>0,fault=>'',stored=>$stored,ops=>[],finished=>0}, 'MB1711::DB';
        my $auth = Mediabot::Auth->new(dbh=>$db,logger=>$log);
        $assert->is($auth->_set_db_auth(7,0), defined($stored) && !$stored ? 1 : 0,
            'unchanged logout requires the persisted zero flag');
        $assert->is(join(',',@{$db->{binds}}),'0,7','logout stays scoped to the requested account');
    }
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:','','',{RaiseError=>1,PrintError=>0});
    $db->sqlite_create_function('NOW',0,sub {'2026-12-15 12:00:00'});
    $db->do('CREATE TABLE USER(id_user INTEGER PRIMARY KEY,auth INTEGER,last_login TEXT)');
    my $auth = Mediabot::Auth->new(dbh=>$db,logger=>$log);
    my ($ok,$reason) = $auth->maybe_autologin($user,'Live!ident@one.example');
    $assert->ok(!$ok && $reason eq 'db_update_unconfirmed' && !$auth->is_logged_in_id(7),
        'native DBI missing record cannot establish a session');
    $db->do('INSERT INTO USER VALUES(7,0,NULL)');
    ($ok,$reason) = $auth->maybe_autologin($user,'Live!ident@one.example');
    $assert->ok($ok && $auth->is_logged_in_id(7),'a fresh request succeeds after recovery');
    $db->do('DROP TABLE USER');
    $assert->ok($auth->logout('Live') && !$auth->is_logged_in_id(7),
        'local logout still completes if the database reset throws');
    $db->disconnect;
    $assert->ok(!grep(/private diagnostic/, @$log),'raw database errors stay out of auth logs');
};
