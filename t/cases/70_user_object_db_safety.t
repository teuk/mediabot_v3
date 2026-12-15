# t/cases/70_user_object_db_safety.t
# =============================================================================
# Native role-read regressions and atomic account creation.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use DBI;
use JSON::PP ();
use Mediabot::User;
{
    package MB1077::DBI;our @ISA=('DBI');
    package MB1077::DBI::db;our @ISA=('DBI::db');
    sub prepare {
        my ($db,$sql,@rest)=@_;
        return $db->set_err(1701,'private role detail: prepare')
            if ($db->{private_fault}//'') eq 'prepare';
        return $db->SUPER::prepare($sql,@rest);
    }
    package MB1077::DBI::st;our @ISA=('DBI::st');
    sub execute {
        my ($sth,@bind)=@_;
        $sth->{Database}{private_bind}=\@bind;
        return $sth->set_err(1702,'private role detail: execute')
            if ($sth->{Database}{private_fault}//'') eq 'execute';
        return $sth->SUPER::execute(@bind);
    }
    sub fetchrow_hashref {
        my ($sth,@rest)=@_;my $fault=$sth->{Database}{private_fault}//'';
        return $sth->set_err(1703,'private role detail: fetch') if $fault eq 'fetch_first';
        my $row=$sth->SUPER::fetchrow_hashref(@rest);
        $sth->set_err(1704,'private role detail: returned row') if $fault eq 'fetch_with_row';
        return $row;
    }
    sub finish {
        my ($sth)=@_;my $db=$sth->{Database};
        $db->{private_finished}++;
        $db->{private_on_finish}->() if $db->{private_on_finish};
        local $sth->{RaiseError}=0;$sth->set_err(undef,undef);
        my $rv=$sth->SUPER::finish;
        die "private role cleanup detail\n" if $db->{private_finish_die};
        return $rv;
    }
}
$INC{'MB1077/DBI.pm'}=__FILE__;

return sub {
    my ($assert) = @_;

    # MB1077: exercise the real User role reader over SQLite, including DBI
    # false-return and RaiseError paths. No duplicate role-reading algorithm.
    my $json = JSON::PP->new->canonical;
    my $deep = sub {my ($got,$want,$name)=@_;$assert->is($json->encode($got),$json->encode($want),$name)};
    my $setup = sub {
        my ($raise)=@_;
        my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',
            {RootClass=>'MB1077::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
        $db->do('CREATE TABLE USER_LEVEL(id_user_level INTEGER PRIMARY KEY,level INTEGER,description TEXT)');
        $db->do('INSERT INTO USER_LEVEL VALUES(?,?,?)',undef,@$_) for
            [1,0,'Owner'],[2,1,'Master'],[3,2,'Administrator'],[4,3,'User'];
        my $u=Mediabot::User->new({id_user=>17,nickname=>'Teuk',id_user_level=>1,auth=>1,dbh=>$db});
        return ($u,$db);
    };
    my $authority=sub {
        my ($u)=@_;
        return [$u->level,$u->level_description,map {$u->has_level($_)?1:0} qw(Owner Master Administrator User)];
    };
    {
        my ($u,$db)=$setup->(1);my @got;
        for my $id (1..4) {
            $u->{level_id}=$id;
            push @got,[$u->load_level?1:0,$authority->($u),$db->{private_bind}];
        }
        my (undef,$other)=$setup->(1);
        $other->do("UPDATE USER_LEVEL SET level=0,description='Owner' WHERE id_user_level=4");
        push @got,[$u->load_level($other)?1:0,$authority->($u),$other->{private_bind}];
        $deep->(\@got,[[1,[0,'Owner',1,1,1,1],[1]], [1,[1,'Master',0,1,1,1],[2]],
            [1,[2,'Administrator',0,0,1,1],[3]], [1,[3,'User',0,0,0,1],[4]],
            [1,[0,'Owner',1,1,1,1],[4]]],
            'native role reads keep all four ranks, zero level, bound IDs, stored DBH and explicit DBH override');
        $db->disconnect;$other->disconnect;
    }
    {
        my (@got,@want);
        for my $raise (0,1) {
            for my $fault (qw(prepare execute fetch_first fetch_with_row)) {
                my ($u,$db)=$setup->($raise);$u->load_level;
                $db->{private_fault}=$fault;$db->{private_finished}=0;
                my (@warnings,$rv);local $SIG{__WARN__}=sub {push @warnings,@_};
                my $ok=eval {$rv=$u->load_level;1};
                my $diag=join('',@warnings);
                push @got,[$raise,$fault,$ok?1:0,$rv,$authority->($u),$u->is_authenticated,
                    $db->{private_finished},scalar(@warnings),
                    $diag=~/load_level\(\) SQL (?:prepare|execute|fetch) error/?1:0,
                    $diag=~/private role detail/?1:0];
                push @want,[$raise,$fault,1,0,[undef,undef,0,0,0,0],1,
                    $fault eq 'prepare'?0:1,1,1,0];
                $db->disconnect;
            }
        }
        $deep->(\@got,\@want,
            'native prepare/execute/fetch faults revoke old authority, contain RaiseError, clean up and emit only bounded stage diagnostics');
    }
    {
        my (@got,@want);
        for my $case (qw(absent no_db no_level_id)) {
            my ($u,$db)=$setup->(1);$u->load_level;$db->{private_finished}=0;
            $db->do('DELETE FROM USER_LEVEL WHERE id_user_level=1') if $case eq 'absent';
            $u->set_dbh(undef) if $case eq 'no_db';
            $u->{level_id}=undef if $case eq 'no_level_id';
            my @warnings;local $SIG{__WARN__}=sub {push @warnings,@_};
            my $rv=$u->load_level;
            push @got,[$case,$rv,$authority->($u),$u->id,$u->nickname,$u->is_authenticated,
                scalar @warnings,$db->{private_finished}];
            push @want,[$case,0,[undef,undef,0,0,0,0],17,'Teuk',1,0,$case eq 'absent'?1:0];
            $db->disconnect;
        }
        $deep->(\@got,\@want,
            'deleted roles and missing prerequisites remove cached authority without changing identity/authentication or reporting absence as SQL failure');
    }
    {
        my ($u,$db)=$setup->(1);$u->load_level;
        $db->{private_fault}='fetch_first';my @warnings;local $SIG{__WARN__}=sub {push @warnings,@_};
        my $failed;my $failed_ok=eval {$failed=$u->load_level;1};my $empty=$authority->($u);
        $db->{private_fault}='';$db->do("UPDATE USER_LEVEL SET level=3,description='User' WHERE id_user_level=1");
        my $recovered=$u->load_level;
        $deep->([$failed_ok?1:0,$failed,$empty,$recovered,$authority->($u),$u->is_authenticated],
            [1,0,[undef,undef,0,0,0,0],1,[3,'User',0,0,0,1],1],
            'the same authenticated object recovers from a failed refresh using its current downgraded role');
        $db->disconnect;
    }
    {
        my (@got,@want);
        for my $fault ('','fetch_first') {
            my ($u,$db)=$setup->(1);$u->load_level;
            $db->{private_fault}=$fault;$db->{private_finished}=0;$db->{private_finish_die}=1;
            my @during;$db->{private_on_finish}=sub {push @during,$authority->($u)};
            my (@warnings,$rv);local $SIG{__WARN__}=sub {push @warnings,@_};
            my $ok=eval {$rv=$u->load_level;1};
            delete $db->{private_on_finish};delete $db->{private_finish_die};
            push @got,[$fault,$ok?1:0,$rv,\@during,$authority->($u),$db->{private_finished},scalar @warnings];
            push @want,[$fault,1,$fault?0:1,[[undef,undef,0,0,0,0]],
                $fault?[undef,undef,0,0,0,0]:[0,'Owner',1,1,1,1],1,$fault?1:0];
            $db->disconnect;
        }
        $deep->(\@got,\@want,
            'cleanup runs before publishing authority; cleanup exceptions cannot revive a failed read or discard a confirmed one');
    }

    for my $raise (0,1) {
        my (undef,$db)=$setup->($raise);
        $db->do('CREATE TABLE USER(id_user INTEGER PRIMARY KEY,nickname TEXT UNIQUE,password TEXT,
            username TEXT,id_user_level INTEGER,auth INTEGER,info1 TEXT,info2 TEXT)');
        $db->do('CREATE TABLE USER_HOSTMASK(id_user INTEGER,hostmask TEXT)');
        $db->do('CREATE TABLE outer_work(marker INTEGER)');
        my $create=sub {
            return Mediabot::User->create($db,{nickname=>'Nova',hostmasks=>' a , , b ',@_});
        };
        my $state=sub {
            return [map {0+$db->selectrow_array("SELECT COUNT(*) FROM $_")} qw(USER USER_HOSTMASK outer_work)];
        };
        my $label="RaiseError=$raise";
        for my $fault (qw(prepare execute fetch_first fetch_with_row)) {
            $db->{private_fault}=$fault;
            my $result=$create->(level=>4);
            delete $db->{private_fault};
            $assert->ok(!defined($result) && $db->{AutoCommit},"duplicate read fails closed $fault $label");
            $deep->($state->(),[0,0,0],"no insert after $fault $label");
        }
        for my $action ("SELECT RAISE(ABORT,'reject')",'SELECT RAISE(IGNORE)','DELETE FROM USER') {
            $db->do("CREATE TRIGGER reject_mask BEFORE INSERT ON USER_HOSTMASK
                WHEN NEW.hostmask='b' BEGIN $action; END") or die "trigger setup failed";
            $assert->ok(!defined($create->()) && $db->{AutoCommit},"owned rollback $action $label");
            $deep->($state->(),[0,0,0],"no partial account $action $label");
            $db->begin_work;
            $db->do('INSERT INTO outer_work VALUES(1)');
            $assert->ok(!defined($create->()) && !$db->{AutoCommit},"nested failure $action $label");
            $deep->($state->(),[0,0,1],"prior work survives $action $label");
            $db->rollback;
            $db->do('DROP TRIGGER reject_mask');
        }
        $assert->ok(!defined($create->(level=>99)),"missing role rejects creation $label");
        $deep->($state->(),[0,0,0],"missing role rolls back both masks $label");
        $db->begin_work;
        $db->do('INSERT INTO outer_work VALUES(1)');
        my $pending=$create->(level=>4);
        $assert->ok($pending && !$db->{AutoCommit},"caller owns successful create $label");
        $deep->($state->(),[1,2,1],"all pending rows visible $label");
        $db->rollback;
        $deep->($state->(),[0,0,0],"caller can roll back all writes $label");
        my $new=$create->();
        $assert->ok($new && $new->level_description eq 'User' && $db->{AutoCommit},"creation recovers $label");
        $deep->($new->hostmasks,[qw(a b)],"normalized masks $label");
        $deep->($db->selectcol_arrayref('SELECT hostmask FROM USER_HOSTMASK WHERE id_user=? ORDER BY hostmask',
            undef,$new->id),[qw(a b)],"both masks attached to returned user $label");
        $assert->ok(!defined($create->()),"duplicate rejected $label");
        $deep->($state->(),[1,2,0],"duplicate leaves account intact $label");
        $db->disconnect;
    }
};
