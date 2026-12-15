use strict;
use warnings;
use Mediabot::UserCommands ();
use Mediabot::Helpers ();
use Mediabot::Mediabot ();
use Mediabot::Context ();
use DBI ();
use JSON::PP ();

{
    package MB1271::IRC;
    sub nick_folded { 'bot' }
    package MB1271::Channel;
    sub get_id { 77 }
    package MB1271::User;
    sub is_authenticated { $_[0]{auth} }
    sub has_level { $_[0]{admin} }
    sub id { 41 }
    sub handle { 'issuer' }
    sub nickname { 'issuer' }
    sub level_description { 'User' }
    package MB1271::Context;
    sub bot { $_[0]{bot} }
    sub nick { 'Issuer' }
    sub args { $_[0]{args} }
    sub user { $_[0]{user} }
    sub channel { '#TeSt' }
    sub message { undef }
    package MB1724::DBI;
    our @ISA=('DBI');
    package MB1724::DBI::db;
    our @ISA=('DBI::db');
    sub prepare {
        my ($db,$sql,@args)=@_;
        if ($sql =~ /^UPDATE USER_CHANNEL/) {
            my $fault=$db->{private_fault}//'';
            return $db->set_err(1724,'prepare failed') if $fault eq 'prepare';
            $db->do('UPDATE USER_CHANNEL SET id_user_channel=99 WHERE id_user_channel=2')
                if $fault eq 'replace';
        }
        $db->{private_reads}++ if $sql =~ /^SELECT level FROM CHANNEL/;
        return $db->SUPER::prepare($sql,@args);
    }
    sub commit {
        my $db=shift;
        return $db->set_err(1724,'commit failed') if ($db->{private_fault}//'') eq 'commit';
        return $db->SUPER::commit(@_);
    }
    package MB1724::DBI::st;
    our @ISA=('DBI::st');
    sub fetchrow_hashref {
        my $sth=shift;
        my $row=$sth->SUPER::fetchrow_hashref(@_);
        my $fault=$sth->{Database}{private_fault}//'';
        $sth->set_err(1724,'read interrupted') if $sth->{Statement} =~ /AS actor_role/
            && (($fault eq 'fetch' && $row) || ($fault eq 'tail' && !$row));
        return $row;
    }
    sub finish {
        my $sth=shift;
        my $fail=($sth->{Database}{private_fault}//'') eq 'finish' && $sth->{Statement} =~ /^UPDATE USER_CHANNEL/;
        my $rv=$sth->SUPER::finish;
        die "finish failed\n" if $fail;
        return $rv;
    }
}
$INC{'MB1724/DBI.pm'}=__FILE__;

sub _membership_db {
    my ($raise,$issuer,$initial,$admin)=@_;
    my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',
        {RootClass=>'MB1724::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
    $db->do('CREATE TABLE CHANNEL(id_channel INTEGER PRIMARY KEY,name TEXT COLLATE NOCASE)');
    $db->do("INSERT INTO CHANNEL VALUES(77,'#test'),(78,'#other')");
    $db->do('CREATE TABLE USER_LEVEL(id_user_level INTEGER PRIMARY KEY,description TEXT)');
    $db->do("INSERT INTO USER_LEVEL VALUES(3,'Administrator'),(4,'User')");
    $db->do('CREATE TABLE USER(id_user INTEGER PRIMARY KEY,nickname TEXT,id_user_level INTEGER)');
    $db->do("INSERT INTO USER VALUES(41,'issuer',?),(42,'target',4),(43,'other',4)",undef,$admin?3:4);
    $db->do("CREATE TABLE USER_CHANNEL(id_user_channel INTEGER PRIMARY KEY,id_channel INTEGER,
        id_user INTEGER,level INTEGER NOT NULL,automode TEXT DEFAULT 'NONE',greet TEXT,UNIQUE(id_user,id_channel))");
    $db->do('INSERT INTO USER_CHANNEL(id_channel,id_user,level) VALUES(?,?,?)',undef,@$_) for
        [77,41,$issuer],[77,42,$initial],[78,42,450],[77,43,100];
    return $db;
}

return sub {
    my ($a)=@_;
    for my $raise (0,1) {
        for my $case (
            ['demotion',450,0,'level',1,1,''],
            ['promotion',0,450,'level',1,1,''],
            ['unauthenticated',450,0,'level',0,1,''],
            ['denied',450,0,'level',1,0,''],
            ['automode',450,'VOICE','automode',1,1,''],
            ['greet',450,'hello','greet',1,1,''],
            ['unchanged',450,'0450','level',1,1,'same'],
            ['null greet',450,'none','greet',1,1,'same'],
            ['same mode',450,'none','automode',1,1,'same'],
            ['stale admin',450,0,'level',1,1,'demoted'],
            ['greet another member',450,'hi','greet',1,0,''],
            ['missing',450,0,'level',1,1,'missing'],
            (map {[$_,450,0,'level',1,1,$_]} qw(prepare execute fetch tail finish ignored replace commit outer)),
        ) {
            my ($name,$initial,$value,$type,$auth,$admin,$fault)=@$case;
            my $db=_membership_db($raise,100,$initial,$admin && $fault ne 'demoted');
            my $bot={dbh=>$db,irc=>bless({},'MB1271::IRC'),channels=>{'#test'=>bless({},'MB1271::Channel')},
                _uchan_level_cache=>{"42\0#other"=>{ts=>time,val=>450},"43\0#test"=>{ts=>time,val=>450}}};
            my $ctx=bless {bot=>$bot,args=>[$type,'target',$value],
                user=>bless({auth=>$auth,admin=>$admin},'MB1271::User')},'MB1271::Context';
            my $allowed=Mediabot::Helpers::checkUserChannelLevel($bot,undef,'#TEST',42,400);
            $a->is($allowed,$initial>=400?1:0,"$name: native helper primes authority cache");
            my $old=$bot->{_uchan_level_cache}{"42\0#test"};
            $db->{private_fault}=$fault;
            if ($fault eq 'execute' || $fault eq 'ignored') {
                my $action=$fault eq 'ignored'?'IGNORE':"ABORT,'refused'";
                $db->do("CREATE TRIGGER refused BEFORE UPDATE ON USER_CHANNEL BEGIN SELECT RAISE($action); END")
                    or die 'trigger setup failed';
            }
            $db->do('DELETE FROM USER_CHANNEL WHERE id_user_channel=2') if $fault eq 'missing';
            $db->begin_work if $fault eq 'outer';
            my $changed=$auth && $admin && !$fault;
            my ($notice_allowed,@wire,@audit);
            no warnings qw(redefine once);
            local *Mediabot::UserCommands::botNotice=sub {
                push @wire,$_[2];
                if ($_[2] =~ /^Set level /) {
                    $notice_allowed=Mediabot::Helpers::checkUserChannelLevel($bot,undef,'#test',42,400);
                }
            };
            local *Mediabot::UserCommands::noticeConsoleChan=sub {};
            local *Mediabot::UserCommands::logBot=sub {push @audit,$_[3]};
            Mediabot::UserCommands::userModinfo_ctx($ctx);
            my $label="$name RaiseError=$raise";
            $a->is($db->{AutoCommit}?1:0,$fault eq 'outer'?0:1,"$label transaction ownership");
            $db->rollback if $fault eq 'outer';
            $a->is(scalar @wire,1,"$label one response");
            $a->is(($wire[0]//'') =~ /^Set /?1:0,$changed?1:0,"$label acknowledgement");
            $a->is(scalar @audit,$changed?1:0,"$label audit");
            my $stored=$db->selectrow_array("SELECT $type FROM USER_CHANNEL WHERE id_user_channel=2");
            my $prior=$type eq 'level'?$initial:$type eq 'automode'?'NONE':undef;
            my $expected=$changed?$value:$fault eq 'missing'?undef:$prior;
            if (defined $expected) {
                $a->is($stored,$expected,"$label persisted value");
            } else {
                $a->ok(!defined($stored),"$label persisted value is undefined");
                $a->is(scalar $db->selectrow_array('SELECT COUNT(*) FROM USER_CHANNEL WHERE id_user_channel=2'),
                    $fault eq 'missing'?0:1,"$label distinguish absent membership from NULL greet");
            }
            if ($changed && $type eq 'level') {
                $a->is($notice_allowed,$value>=400?1:0,"$label refresh precedes notice");
                $a->is($db->{private_reads},2,"$label one fresh authorization read");
            } elsif ($fault eq 'commit' || $fault eq 'missing') {
                $a->ok(!exists $bot->{_uchan_level_cache}{"42\0#test"},"$label evict uncertain or missing grant");
            } else {
                $a->is($bot->{_uchan_level_cache}{"42\0#test"},$old,"$label no needless cache replacement");
            }
            $a->is(scalar keys %{$bot->{_uchan_level_cache}},($fault eq 'commit' || $fault eq 'missing')?2:3,"$label unrelated entries retained");
            $db->disconnect;
        }
    }

    # MB1351: apply the channel grant ceiling through both registered routes,
    # with real SQL rows. A lower target must not make an excessive grant legal.
    my $json=JSON::PP->new->canonical;
    my @warnings;
    local $SIG{__WARN__}=sub {push @warnings,@_};
    for my $case (
        ['equal grant',400,100,400,0,'ceiling'],
        ['higher grant',450,100,500,0,'ceiling'],
        ['zero-padded equal grant',450,100,'0450',0,'ceiling'],
        ['owner equal grant',500,100,500,0,'ceiling'],
        ['lower grant',450,100,449,0,'ok'],
        ['demotion to zero',400,100,0,0,'ok'],
        ['owner lower grant',500,100,499,0,'ok'],
        ['administrator grant',0,100,500,1,'ok'],
        ['administrator peer edit',450,500,450,1,'ok'],
        ['administrator absolute cap',450,100,501,1,'range'],
        ['existing peer guard',450,450,100,0,'peer'],
        ['existing minimum guard',399,100,300,0,'access'],
    ) {
        my ($name,$issuer,$initial,$grant,$admin,$outcome)=@$case;
        my (@actual,@expected);
        for my $scope (qw(public private)) {
            my $db=_membership_db(1,$issuer,$initial,$admin);
            my $bot=Mediabot->new({});$bot->{dbh}=$db;
            $bot->{channels}={'#test'=>bless({},'MB1271::Channel')};
            $bot->{_uchan_level_cache}={"42\0#test"=>{ts=>time,val=>$initial},
                "42\0#other"=>{ts=>time,val=>450},"43\0#test"=>{ts=>time,val=>100}};
            my $expected_cache=$json->decode($json->encode($bot->{_uchan_level_cache}));
            delete $expected_cache->{"42\0#test"} if $outcome eq 'ok';
            my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'Issuer',command=>'modinfo',
                channel=>$scope eq 'public'?'#TeSt':undef,
                args=>[$scope eq 'private'?('#TeSt'):(), 'level','target',$grant]);
            $ctx->{user}=bless {auth=>1,admin=>$admin},'MB1271::User';$ctx->{_user_fetched}=1;
            my (@wire,@audit);
            no warnings qw(redefine once);
            local *Mediabot::UserCommands::botNotice=sub {push @wire,[@_[1,2]];1};
            local *Mediabot::UserCommands::noticeConsoleChan=sub {1};
            local *Mediabot::UserCommands::logBot=sub {push @audit,[@_[2..$#_]];1};
            my $result=$bot->command_registry->handler_for('modinfo',$scope)->($ctx);
            push @actual,[$result,$db->selectall_arrayref('SELECT id_channel,id_user,level FROM USER_CHANNEL ORDER BY id_channel,id_user'),
                $bot->{_uchan_level_cache},\@wire,\@audit];
            my %notice=(ceiling=>"You can't assign a level equal or higher than yours.",
                range=>'Cannot set user access higher than 500.',
                peer=>'Cannot modify a user with equal or higher access than your own.',
                access=>'Your level does not allow you to use this command.',
                ok=>"Set level $grant on #TeSt for target");
            push @expected,[$outcome eq 'ok'?77:undef,
                [[77,41,$issuer],[77,42,$outcome eq 'ok'?0+$grant:$initial],[77,43,100],[78,42,450]],
                $expected_cache,[['Issuer',$notice{$outcome}]],
                $outcome eq 'ok'?[['#TeSt','modinfo','level','target',$grant]]:[]];
        }
        $a->is($json->encode(\@actual),$json->encode(\@expected),
            "$name: public/private grants preserve SQL scope, cache and audit according to authority");
    }
    $a->is($json->encode(\@warnings),'[]','channel grant boundaries emit no warnings');
};
