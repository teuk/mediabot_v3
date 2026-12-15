# t/cases/75_moduser_db_safety.t
# =============================================================================
# Native regression checks for mbModUser_ctx DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use DBI;
use Mediabot::Context ();
use Mediabot::User ();
use Mediabot::UserCommands ();

{
    package MB1716::DBI;
    our @ISA=('DBI');
    package MB1716::DBI::db;
    our @ISA=('DBI::db');
    sub prepare {
        my ($db,$sql,@args)=@_;
        if ($sql =~ /UPDATE USER SET id_user_level/ && $db->{private_before_level}) {
            my $hook=delete $db->{private_before_level};
            $hook->($db);
        }
        return $db->SUPER::prepare($sql,@args);
    }
    package MB1716::DBI::st;
    our @ISA=('DBI::st');
    sub fetchrow_hashref {
        my ($sth,@args)=@_;
        my $row=$sth->SUPER::fetchrow_hashref(@args);
        $sth->set_err(1716,'interrupted status read')
            if $sth->{Database}{private_interrupt} && $sth->{Statement} =~ /SELECT CASE|AS actor_rank/;
        return $row;
    }
}
$INC{'MB1716/DBI.pm'}=__FILE__;

return sub {
    my ($assert)=@_;
    for my $raise (0,1) {
        my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',{
            RootClass=>'MB1716::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
        $db->do('PRAGMA recursive_triggers=OFF');
        $db->do('CREATE TABLE USER(id_user INTEGER PRIMARY KEY,nickname TEXT UNIQUE,username TEXT,fortniteid TEXT)');
        $db->do("INSERT INTO USER VALUES (7,'Target',NULL,NULL),(9,'Other',NULL,NULL)");
        my $bot={dbh=>$db};
        my $actor=Mediabot::User->new({id_user=>1,nickname=>'Operator',auth=>1});
        $actor->{level_desc}='Master';
        $actor->{level}=1;
        my (@wire,@audit);
        no warnings qw(redefine once);
        local *Mediabot::UserCommands::botNotice=sub {push @wire,$_[2]};
        local *Mediabot::UserCommands::logBot=sub {push @audit,$_[3]};
        my $invoke=sub {
            my ($cmd,$value,$notice,$event)=@_;
            @wire=(); @audit=();
            my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'Operator',channel=>'#test',
                command=>'moduser',args=>['Target',$cmd,$value]);
            $ctx->{user}=$actor;
            $ctx->{_user_fetched}=1;
            Mediabot::UserCommands::mbModUser_ctx($ctx);
            $assert->is(join('|',@wire),$notice,"$cmd $value notice RaiseError=$raise");
            $assert->is(join('|',@audit),$event // '',"$cmd $value audit RaiseError=$raise");
        };
        for my $pair (['autologin','on'],['fortniteid','Nova']) {
            $db->{private_interrupt}=1;
            $invoke->(@$pair,'Internal error (DB lookup failed).');
            delete $db->{private_interrupt};
            $db->do("CREATE TRIGGER blocked BEFORE UPDATE ON USER BEGIN SELECT RAISE(IGNORE); END");
            $invoke->(@$pair,'Internal error (DB update failed).');
            $db->do('DROP TRIGGER blocked');
            $db->do("CREATE TRIGGER blocked BEFORE UPDATE ON USER BEGIN SELECT RAISE(ABORT,'rejected'); END");
            $invoke->(@$pair,'Internal error (DB update failed).');
            $db->do('DROP TRIGGER blocked');
        }
        $assert->is($db->selectrow_array('SELECT COUNT(*) FROM USER WHERE username IS NOT NULL OR fortniteid IS NOT NULL'),
            0,'failed reads and writes leave both accounts unchanged');
        $invoke->('autologin','on','Set autologin ON for Target','moduser');
        $invoke->('autologin','on','Autologin is already ON for Target');
        $invoke->('autologin','off','Set autologin OFF for Target','moduser');
        $invoke->('autologin','off','Autologin is already OFF for Target');
        $invoke->('fortniteid','Nova','Set fortniteid Nova for Target','fortniteid');
        $invoke->('fortniteid','Nova','fortniteid is already Nova for Target');
        $db->do(q{CREATE TRIGGER concurrent BEFORE UPDATE ON USER WHEN NEW.fortniteid='Next'
            BEGIN UPDATE USER SET fortniteid='Next' WHERE id_user=OLD.id_user;
            SELECT RAISE(IGNORE); END});
        $invoke->('fortniteid','Next','fortniteid is already Next for Target');
        $assert->is($db->selectrow_array('SELECT fortniteid FROM USER WHERE id_user=7'),'Next','confirmed concurrent value');
        $assert->ok(!defined($db->selectrow_array('SELECT fortniteid FROM USER WHERE id_user=9')),'other account unchanged');
        $db->do('DROP TRIGGER concurrent');
        $db->do('ALTER TABLE USER ADD COLUMN id_user_level INTEGER DEFAULT 4');
        $db->do("INSERT INTO USER(id_user,nickname,id_user_level) VALUES (1,'Operator',2)");
        $db->do('CREATE TABLE USER_LEVEL(id_user_level INTEGER PRIMARY KEY,level INTEGER,description TEXT)');
        $db->do("INSERT INTO USER_LEVEL VALUES (1,0,'Owner'),(2,1,'Master'),(3,2,'Administrator'),(4,3,'User')");
        my $lookup_error='Internal error (DB lookup failed).';
        my $write_error='Could not set Target as global administrator.';
        my $target_role=sub {scalar $db->selectrow_array('SELECT id_user_level FROM USER WHERE id_user=7')};
        $db->{private_interrupt}=1;
        $invoke->('level','Administrator',$lookup_error);
        delete $db->{private_interrupt};
        $db->do("INSERT INTO USER_LEVEL VALUES(5,2,'Administrator')");
        $invoke->('level','Administrator',$lookup_error);
        $db->do('DELETE FROM USER_LEVEL WHERE id_user_level=5');
        $invoke->('level','Master',"You can't set Target (User) to master.");
        $assert->is($target_role->(),4,'failed reads and rank checks leave target intact');

        $db->{private_before_level}=sub {$_[0]->do('UPDATE USER SET id_user_level=4 WHERE id_user=1')};
        $invoke->('level','Administrator',$write_error);
        $assert->is($target_role->(),4,'concurrent operator change blocks write');
        $invoke->('level','Administrator',$lookup_error);
        $db->do('UPDATE USER SET id_user_level=2 WHERE id_user=1');
        $db->{private_before_level}=sub {$_[0]->do('UPDATE USER SET id_user_level=1 WHERE id_user=7')};
        $invoke->('level','Administrator',$write_error);
        $assert->is($target_role->(),1,'concurrent target change survives');
        $db->do('UPDATE USER SET id_user_level=4 WHERE id_user=7');
        $db->do("CREATE TRIGGER refused BEFORE UPDATE ON USER BEGIN SELECT RAISE(ABORT,'refused'); END");
        $invoke->('level','Administrator',$write_error);
        $db->do('DROP TRIGGER refused');
        $bot->{_user_cache}={alias=>$actor};
        $invoke->('level','Administrator','User Target is now a global administrator.','moduser');
        $assert->is($target_role->(),3,'role ID comes from the requested role');
        $assert->is(scalar keys %{$bot->{_user_cache}},0,'confirmed role change clears aliases');
        $invoke->('level','Administrator','User Target is already a global administrator.');
        $invoke->('level','User','User Target is now a global user.','moduser');
        $assert->is($target_role->(),4,'demotion restores the user role');
        $db->disconnect;
    }
    my $probe = do './t/lib/MB1272GlobalGrant.pl' or die $@ || $!;
    $probe->($assert);
    my $party = do './t/lib/MB1275PartylineAuthority.pl' or die $@ || $!;
    $party->($assert);
};
