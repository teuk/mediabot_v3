# t/cases/58_getiduser_db_safety.t
# =============================================================================
# Native regression checks for Helpers::getIdUser DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use DBI;
use Mediabot::Helpers ();

{
    package MB1713::DBI;
    our @ISA = ('DBI');
    package MB1713::DBI::db;
    our @ISA = ('DBI::db');
    sub prepare {
        my ($db,@args)=@_;
        return $db->set_err(1713,'prepare rejected') if $db->{private_fault} eq 'prepare';
        return $db->SUPER::prepare(@args);
    }
    package MB1713::DBI::st;
    our @ISA = ('DBI::st');
    sub execute {
        my ($sth,@args)=@_;
        return $sth->set_err(1713,'execute rejected') if $sth->{Database}{private_fault} eq 'execute';
        return $sth->SUPER::execute(@args);
    }
    sub fetchrow_hashref {
        my ($sth,@args)=@_;
        my $row=$sth->SUPER::fetchrow_hashref(@args);
        $sth->set_err(1713,'fetch interrupted') if $sth->{Database}{private_fault} eq 'fetch';
        return $row;
    }
    sub finish {
        my ($sth)=@_;
        my $db=$sth->{Database};
        $db->{private_finished}++;
        $sth->set_err(undef,undef);
        my $rv=$sth->SUPER::finish;
        return $sth->set_err(1713,'finish rejected') if $db->{private_fault} eq 'finish';
        return $rv;
    }
}
$INC{'MB1713/DBI.pm'}=__FILE__;

return sub {
    my ($assert)=@_;
    for my $raise (0,1) {
        my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',{
            RootClass=>'MB1713::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
        $db->{private_fault}='';
        $db->do('CREATE TABLE USER(id_user INTEGER,nickname TEXT UNIQUE)');
        $db->do("INSERT INTO USER VALUES (7,'Nova'),(0,'Invalid')");
        my $bot={dbh=>$db};
        my $complete=1;
        for my $name ('','Invalid') {
            my $id=Mediabot::Helpers::getIdUser($bot,$name,\$complete);
            $assert->ok(!defined($id) && !$complete,"invalid lookup $name RaiseError=$raise");
        }
        for my $fault (qw(prepare execute fetch finish)) {
            for my $name ('Nova','Missing') {
                $db->{private_fault}=$fault;
                $db->{private_finished}=0;
                $complete=1;
                my $id=Mediabot::Helpers::getIdUser($bot,$name,\$complete);
                $assert->ok(!defined($id) && !$complete,"discard $fault $name RaiseError=$raise");
                $assert->is($db->{private_finished},$fault eq 'prepare'?0:1,"cleanup $fault $name RaiseError=$raise");
            }
        }
        $db->{private_fault}='';
        my $miss=Mediabot::Helpers::getIdUser($bot,'Nov%',\$complete);
        $assert->ok(!defined($miss) && $complete,'exact lookup confirms a miss');
        $complete=0;
        my $id=Mediabot::Helpers::getIdUser($bot,'Nova',\$complete);
        $assert->ok($complete && $id==7,'lookup recovers after failure');
        $assert->is(Mediabot::Helpers::getIdUser($bot,'Nova'),7,'two-argument lookup still returns the ID');
        $db->disconnect;
    }
};
