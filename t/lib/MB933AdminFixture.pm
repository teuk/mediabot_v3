package MB933AdminFixture;
use strict;
use warnings;
use utf8;
use DBI;
use JSON::PP;
use File::Temp qw(tempdir);
use Mediabot::Mediabot;
use Mediabot::Context;
use Mediabot::User;

# Native temporary databases, not production connections. Only INSERT IGNORE
# and NOW() are adapted for SQLite. Triggers and deferred constraints
# cause real SQL failures. begin and last_insert_id refusals use DBI fault hooks.
{
    package MB933::DBI;
    our @ISA=('DBI');
    package MB933::DBI::db;
    our @ISA=('DBI::db');
    sub begin_work {
        my $s=shift;$s->{private_mb933_begin}++;
        my $before=delete $s->{private_before_begin};
        $before->() if $before;
        return $s->set_err(1,'mb933 begin rejected') if $s->{private_mb933_begin_fail};
        $s->SUPER::begin_work(@_);
    }
    sub commit {my $s=shift;$s->{private_mb933_commit}++;$s->SUPER::commit(@_)}
    sub rollback {my $s=shift;$s->{private_mb933_rollback}++;$s->SUPER::rollback(@_)}
    sub last_insert_id {
        my $s=shift;$s->{private_mb933_id_reads}++;
        return undef if $s->{private_mb933_id_fail};
        $s->SUPER::last_insert_id(@_);
    }
    sub prepare {
        my ($s,$sql,@rest)=@_;
        $sql =~ s/INSERT IGNORE INTO/INSERT OR IGNORE INTO/;
        my $fault=$s->{private_mb933_prepare_fail}//'';
        $sql='SELECT * FROM mb933_missing_table' if length($fault) && $sql =~ /INSERT (?:OR IGNORE )?INTO \Q$fault\E\b/;
        $s->SUPER::prepare($sql,@rest);
    }
    package MB933::DBI::st;
    our @ISA=('DBI::st');
    sub fetchrow_hashref {
        my ($sth,@rest)=@_;
        return $sth->set_err(1713,'nickname lookup interrupted')
            if $sth->{Database}{private_mb933_lookup_fail}
                && $sth->{Statement} =~ /SELECT id_user FROM USER WHERE nickname = \?/;
        return $sth->SUPER::fetchrow_hashref(@rest);
    }
    sub fetchrow_arrayref {
        my ($sth,@args)=@_;
        return $sth->set_err(1714,'mask lookup interrupted')
            if $sth->{Database}{private_mask_fault} && $sth->{Statement} =~ /SELECT id_user_hostmask FROM USER_HOSTMASK/;
        return $sth->SUPER::fetchrow_arrayref(@args);
    }
    package MB933::Logger;
    sub log {push @{$_[0]{rows}},[$_[1],$_[2]];1}
    package MB933::Channel;
    sub get_id {$_[0]{id}}
    sub get_description {$_[0]{description}//''}
    sub get_name {$_[0]{name}}
    sub get_chanmode {''}
    sub get_key {''}
    package MB933::Timer;
    sub stop {$_[0]{stopped}++;1}
    package MB933::IRC;
    sub nick_folded {'mediabot'}
    sub send_message {push @{$_[0]{sent}},[@_[1..$#_]];1}
    package MB933::Message;
    sub prefix {'Operator!operator@example.test'}
}
my $json=JSON::PP->new->utf8->canonical;
my @links=qw(CHANNEL_BAN CHANNEL_SET CHANNEL_LOG BADWORDS QUOTES USER_CHANNEL);
my @tables=('USER','USER_HOSTMASK','CHANNEL','CHANNEL_PURGED',@links,'GUARD','OUTER_WORK');
sub check {die "$_[1]\n" unless $_[0]}
sub db_state {
    my ($db)=@_;
    return $json->encode({map {$_=>$db->selectall_arrayref("SELECT * FROM $_ ORDER BY 1,2")} @tables});
}
sub peer_state {
    my ($dir)=@_;
    my $db=DBI->connect("dbi:SQLite:dbname=$dir/admin.sqlite",'','',{RaiseError=>1,PrintError=>0,AutoCommit=>1,sqlite_unicode=>1});
    my $out=db_state($db);$db->disconnect;return $out;
}
sub cache_state {
    my ($b)=@_;
    return $json->encode({channels=>[sort keys %{$b->{channels}}],
        timers=>{map {$_=>0+($b->{channel_nicklist_timers}{$_}{stopped}//0)} keys %{$b->{channel_nicklist_timers}}},
        map {$_=>$b->{$_}} qw(hChannelsNicks _badword_cache _af_params _chan_flood _chan_flood_conf _cmd_cooldown _cmd_cooldown_conf _chanset_cache _uchan_level_cache _quote_last_rand _quotegame _karma_log _duel_stats _duel_cooldown _duel_streak _duel_last_result _quote_bynick_last _karma_brigade _karma_cooldown _ignore_cache)});
}
sub setup {
    my ($raise)=@_;my $dir=tempdir(CLEANUP=>1);
    my $db=DBI->connect("dbi:SQLite:dbname=$dir/admin.sqlite",'','',
        {RaiseError=>$raise,PrintError=>0,AutoCommit=>1,sqlite_unicode=>1,RootClass=>'MB933::DBI'});
    $db->sqlite_create_function('NOW',0,sub {'2026-10-23 12:00:00'});
    $db->do('PRAGMA foreign_keys=ON');
    $db->do('CREATE TABLE USER_LEVEL(id_user_level INTEGER PRIMARY KEY,level INTEGER,description TEXT)');
    $db->do("INSERT INTO USER_LEVEL VALUES(1,0,'Owner')");
    $db->do('CREATE TABLE USER (id_user INTEGER PRIMARY KEY AUTOINCREMENT,creation_date TEXT,nickname TEXT UNIQUE,password TEXT,username TEXT,id_user_level INTEGER,auth INTEGER)');
    $db->do('CREATE TABLE USER_HOSTMASK (id_user_hostmask INTEGER PRIMARY KEY AUTOINCREMENT,id_user INTEGER,hostmask TEXT)');
    $db->do('CREATE TABLE CHANNEL (id_channel INTEGER PRIMARY KEY,name TEXT,auto_join INTEGER,chanmode TEXT,description TEXT,`key` TEXT)');
    $db->do('CREATE TABLE CHANNEL_PURGED (id_channel_purged INTEGER PRIMARY KEY AUTOINCREMENT,id_channel INTEGER,name TEXT,description TEXT,`key` TEXT,chanmode TEXT,auto_join INTEGER,purged_by TEXT,purged_at TEXT)');
    $db->do("CREATE TABLE $_ (id_row INTEGER PRIMARY KEY,id_channel INTEGER,value TEXT)") for @links;
    $db->do('CREATE TABLE GUARD (id INTEGER REFERENCES CHANNEL(id_channel) DEFERRABLE INITIALLY DEFERRED,label TEXT)');
    $db->do('CREATE TABLE OUTER_WORK (id INTEGER,label TEXT)');
    $db->do("INSERT INTO USER VALUES (9,'old','Existing',NULL,NULL,4,0)");
    $db->do("INSERT INTO CHANNEL VALUES (7,'#MiXeD',1,'+nt','Target','private-key'),(8,'#other',0,'+n','Other',NULL)");
    $db->do("INSERT INTO $_ VALUES (1,7,'target'),(2,8,'other')") for @links;
    my $logger=bless {rows=>[]},'MB933::Logger';
    my $bot=bless {dbh=>$db,logger=>$logger,irc=>bless({sent=>[]},'MB933::IRC'),
        channels=>{'#mixed'=>bless({id=>7},'MB933::Channel'),'#other'=>bless({id=>8},'MB933::Channel')},
        hChannelsNicks=>{'#MiXeD'=>{One=>1},'#mixed'=>{One=>1},'#other'=>{Other=>1}},
        channel_nicklist_timers=>{'#MiXeD'=>bless({},'MB933::Timer'),'#mixed'=>bless({},'MB933::Timer'),'#other'=>bless({},'MB933::Timer')},
    },'Mediabot';
    for my $cache (qw(_badword_cache _af_params _chan_flood _chan_flood_conf _cmd_cooldown _cmd_cooldown_conf _quote_last_rand _quotegame _karma_log _duel_stats _duel_cooldown _duel_streak _duel_last_result _karma_cooldown)) {
        $bot->{$cache}={'#MiXeD'=>1,'#mixed'=>1,'#other'=>2};
    }
    $bot->{_cmd_cooldown}{'ai:#mixed'}=101;
    $bot->{_cmd_cooldown}{'actualites:#MiXeD'}=102;
    $bot->{_cmd_cooldown}{'custom:#MIXED'}=103;
    $bot->{_cmd_cooldown}{'ai:#other'}=201;
    $bot->{_cmd_cooldown}{'ai:#mixed-other'}=202;
    $bot->{_chanset_cache}={"#MiXeD\0a"=>1,"#mixed\0b"=>1,"#other\0c"=>2};
    $bot->{_uchan_level_cache}={"1\0#mixed"=>1,"2\0#other"=>2};
    $bot->{_quote_bynick_last}={'#MiXeD:One'=>1,'#mixed:one'=>1,'#other:Other'=>2};
    $bot->{_karma_brigade}={'brigade:One:#mixed'=>1,'brigade:Other:#other'=>2};
    $bot->{_ignore_cache}={at=>100,masks=>[]};
    return ($bot,$db,$dir);
}
sub invoke {
    my ($bot,$op,%args)=@_;
    my (@wire,@audit,@console,@warnings,$result,$error);
    my $user=Mediabot::User->new({id_user=>1,nickname=>'Operator',auth=>$args{unauthenticated}?0:1});
    $user->{level_desc}=$args{low_level}?'User':'Owner';
    my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'Operator',channel=>'#test',
        args=>$args{args}//($op eq 'purge'?['#MiXeD']:['New','*!new@example.test']),
        message=>bless({},'MB933::Message'),command=>$op);
    $ctx->{user}=$user;$ctx->{_user_fetched}=1;
    no warnings qw(redefine once);
    my $notice=sub {push @wire,[@_[1..$#_]];1};
    local *Mediabot::botNotice=$notice;
    local *Mediabot::UserCommands::noticeConsoleChan=sub {push @console,$_[1];1};
    local *Mediabot::UserCommands::botNotice=$notice;
    local *Mediabot::LoginCommands::botNotice=$notice;
    local *Mediabot::ChannelCommands::logBot=sub {push @audit,[@_[2..$#_]];1};
    local *Mediabot::UserCommands::logBot=sub {push @audit,[@_[2..$#_]];1};
    local *Mediabot::LoginCommands::logBot=sub {push @audit,[@_[2..$#_]];1};
    local $SIG{__WARN__}=sub {push @warnings,@_};
    eval {
        $result=$op eq 'purge'
            ? ($args{imported}?Mediabot::purgeChannel_ctx($ctx):Mediabot::ChannelCommands::purgeChannel_ctx($ctx))
            : $op eq 'host' ? Mediabot::UserCommands::addUserHost_ctx($ctx)
            : $op eq 'add' ? Mediabot::UserCommands::addUser_ctx($ctx)
            : $op eq 'register' ? Mediabot::LoginCommands::mbRegister_ctx($ctx)
            : Mediabot::Helpers::userAdd($bot,$args{mask},$args{nickname}//'Étoile',$args{password},$args{level}//'User',$args{username});
        1;
    } or $error=$@;
    return {console=>\@console,result=>$result,error=>$error//'',wire=>\@wire,audit=>\@audit,warnings=>\@warnings};
}
sub trigger {
    my ($db,$table,$event,$body)=@_;
    $db->do("CREATE TRIGGER refuse_write BEFORE $event ON $table BEGIN $body; END");
}
sub run_checks {
    my ($suite)=@_;my @out;
    my $group=sub {my ($name,$cb)=@_;my $ok=eval {$cb->();1};push @out,{name=>$name,ok=>$ok?1:0,detail=>$ok?'':"$@"}};
    if ($suite eq 'add') {
        $group->('MB1816: notify only the visible nick matching current activity',sub {
            for my $raise (0,1) {
                for my $case (
                    ['exact', 'New!id@chat.test', 1],
                    ['short', 'ID@CHAT.TEST', 1],
                    ['glob', '*!i?@*.test', 1],
                    ['wrong nick', 'Other!*@chat.test', 0],
                    ['literal dot', '*!id@chatXtest', 0],
                    ['wrong host', '*!id@other.test', 0],
                    ['offline', '*!*@*', 0],
                    ['quit', '*!*@*', 0],
                    ['nick', '*!*@*', 0],
                    ['absent', '*!*@*', 0],
                    ['malformed', '*!*@*', 0],
                    ['read failure', '*!*@*', 0],
                    ['pending match', 'id@new.test', 1],
                    ['pending mismatch', '*!id@chat.test', 0],
                    ['no flag', '*!*@*', 0],
                ) {
                    my ($label,$mask,$notify)=@$case;
                    my ($b,$db)=setup($raise);
                    $b->{hChannelsNicks}={'#test'=>['nEW']} unless $label eq 'offline';
                    unless ($label eq 'read failure') {
                        $db->do('CREATE TABLE USER_SEEN(nick TEXT, channel TEXT, userhost TEXT, event_type TEXT, seen_at TEXT)');
                        $db->do("INSERT INTO USER_SEEN VALUES ('new','#test',?,?,NOW())",
                            undef,$label eq 'malformed' ? '@' : 'id@chat.test',
                            $label =~ /^(quit|nick)$/ ? $label : 'message') unless $label eq 'absent';
                    }
                    if ($label =~ /^pending/) {
                        $b->{_seen_writer}{latest}{new}={userhost=>'id@new.test',
                            expires=>Mediabot::Users::SeenWriter::_now()+30};
                    }
                    my @args=$label eq 'no flag' ? ('New',$mask)
                        : $raise ? ('-n','New',$mask) : ('New','-n',$mask);
                    my $r=invoke($b,'add',args=>\@args);
                    my $tag="$label RaiseError=$raise";
                    check(!$r->{error} && !@{$r->{warnings}},"command failed: $tag");
                    check($db->selectrow_array("SELECT COUNT(*) FROM USER WHERE nickname='New'")==1,
                        "creation changed: $tag");
                    check(@{$r->{audit}}==1 && $r->{audit}[0][1] eq 'adduser',"missing audit: $tag");
                    my @instructions=grep { $_->[1] =~ /Set your password/ } @{$r->{wire}};
                    check(@instructions==$notify && (!$notify || $instructions[0][0] eq 'New'),
                        "wrong recipient or notice count: $tag");
                    my @confirmed=grep { $_->[0] eq 'Operator' && $_->[1] =~ /New notified/ } @{$r->{wire}};
                    check(@confirmed==$notify,"wrong operator confirmation: $tag");
                }
            }
        });
        $group->('account and initial hostmask commit together with original level/password semantics',sub {
            for my $raise (0,1) {
                for my $level ('Owner','Master','Administrator','User','unknown') {
                    my ($b,$db,$dir)=setup($raise);my $r=invoke($b,'helper',mask=>'*!n@example.test',level=>$level,username=>'login-name');
                    check(!$r->{error} && $r->{result}==10,'userAdd success');
                    my $row=$db->selectrow_hashref('SELECT * FROM USER WHERE id_user=10');
                    my %levels=(Owner=>1,Master=>2,Administrator=>3,User=>4,unknown=>4);
                    check($row->{nickname} eq 'Étoile' && $row->{username} eq 'login-name' && $row->{id_user_level}==$levels{$level} && !$row->{auth} && !defined($row->{password}),'user fields changed');
                    check($db->selectrow_array('SELECT id_user FROM USER_HOSTMASK')==10,'mask bound to wrong id');
                    check($db->{private_mb933_id_reads}==1 && peer_state($dir) eq db_state($db),'id capture or durable commit');
                }
            }
            my ($b,$db)=setup(0);my $r=invoke($b,'helper',password=>'fixture-password',mask=>undef);
            my $stored=$db->selectrow_array('SELECT password FROM USER WHERE id_user=?',undef,$r->{result});
            check(Mediabot::Auth::password_matches('fixture-password',$stored),'password format changed');
            check($db->selectrow_array('SELECT COUNT(*) FROM USER_HOSTMASK')==0,'optional mask changed');
        });
        $group->('SQL, missing-id and commit failures leave no orphan user or false success',sub {
            for my $raise (0,1) {
                for my $fault ('USER','USER_HOSTMASK','prepare','id','commit','skip_USER','skip_USER_HOSTMASK') {
                    my ($b,$db,$dir)=setup($raise);my $before=db_state($db);
                    if ($fault eq 'prepare') {$db->{private_mb933_prepare_fail}='USER_HOSTMASK'}
                    elsif ($fault =~ /^skip_(USER|USER_HOSTMASK)$/) {
                        $db->do("CREATE TRIGGER skip_write BEFORE INSERT ON $1 BEGIN SELECT RAISE(IGNORE); END")
                            or die "cannot install ignored insert";
                    }
                    elsif ($fault eq 'id') {$db->{private_mb933_id_fail}=1}
                    elsif ($fault eq 'commit') {trigger($db,'USER_HOSTMASK','INSERT',"INSERT INTO GUARD VALUES(999,'commit rejected')")}
                    else {trigger($db,$fault,'INSERT',"SELECT RAISE(ABORT,'mb933 write rejected')")}
                    my $r=invoke($b,'helper',mask=>'*!n@example.test');
                    check(!$r->{error} && !defined($r->{result}),"false userAdd success/exception: $fault RaiseError=$raise");
                    check(db_state($db) eq $before && peer_state($dir) eq $before,"orphan after $fault");
                    check(!grep({$_->[1]=~/created user/} @{$b->{logger}{rows}}),'created success logged on failure');
                    check($json->encode($b->{logger}{rows}) !~ /fixture-password/,'password leaked to diagnostic');
                    check($db->{private_mb933_rollback}==1,'owned transaction not rolled back');
                }
            }
        });
        $group->('failed begin and caller-owned work are preserved without rollback or commit',sub {
            for my $raise (0,1) {
                for my $outer (0,1) {
                    my ($b,$db,$dir)=setup($raise);
                    if ($outer) {$db->begin_work;$db->do("INSERT INTO OUTER_WORK VALUES(1,'caller pending')")}
                    else {$db->{private_mb933_begin_fail}=1}
                    my $before=db_state($db);my $committed=peer_state($dir);
                    my $r=invoke($b,'helper',mask=>'*!n@example.test');
                    check(!$r->{error} && !defined($r->{result}),'begin refusal escaped or succeeded');
                    check(db_state($db) eq $before && peer_state($dir) eq $committed,'caller state changed');
                    check(!($db->{private_mb933_commit}//0) && !($db->{private_mb933_rollback}//0),'caller work ended');
                    $db->rollback if $outer;
                }
            }
        });
        $group->('addhost requires complete reads and one confirmed insert',sub {
            for my $raise (0,1) {
                my ($b,$db)=setup($raise);
                my $mask='*!uid12345@*';
                my $add=sub {invoke($b,'host',args=>['Existing',$mask])};
                for my $fault (qw(private_mb933_lookup_fail private_mask_fault private_mb933_prepare_fail ignore)) {
                    if ($fault eq 'ignore') {
                        $db->do('CREATE TRIGGER skip_mask BEFORE INSERT ON USER_HOSTMASK BEGIN SELECT RAISE(IGNORE); END')
                            or die 'trigger setup failed';
                    } else {
                        $db->{$fault}=$fault eq 'private_mb933_prepare_fail'?'USER_HOSTMASK':1;
                    }
                    my $r=$add->();
                    check(!$r->{error} && @{$r->{wire}}==1 && !@{$r->{console}} && !@{$r->{audit}},
                        "unexpected host notification $fault RaiseError=$raise");
                    check($r->{wire}[0][1] eq ($fault =~ /lookup|mask_fault/ ? 'Database unavailable.'
                        : 'Unable to confirm hostmask addition for user Existing'),"wrong response $fault");
                    check(!$db->selectrow_array('SELECT COUNT(*) FROM USER_HOSTMASK'),"unexpected write $fault");
                    if ($fault eq 'ignore') {$db->do('DROP TRIGGER skip_mask')}
                    else {delete $db->{$fault}}
                }
                my $r=$add->();
                check(!$r->{error} && $r->{wire}[0][1] eq 'Hostmask added for user Existing'
                    && @{$r->{console}}==1 && @{$r->{audit}}==1,'addhost recovery');
                $r=$add->();
                check(!$r->{error} && $r->{console}[0] =~ /already exists/,'duplicate notification');
                check($db->selectrow_array('SELECT COUNT(*) FROM USER_HOSTMASK WHERE id_user=9 AND hostmask=?',undef,$mask)==1,
                    'mask must remain unchanged and unique for the target');
            }
        });
        $group->('first Owner rechecks eligibility after another connection wins registration',sub {
            my ($b,$db,$dir)=setup(1);
            $db->do('DELETE FROM USER');
            my $peer=DBI->connect("dbi:SQLite:dbname=$dir/admin.sqlite",'','',
                {RaiseError=>1,PrintError=>0,AutoCommit=>1});
            $peer->sqlite_create_function('NOW',0,sub {'2026-10-23 12:00:00'});
            my $second=bless {%$b,dbh=>$peer},'Mediabot';
            my $winner;
            # Both requests see zero users. Let the peer commit just before
            # the first command opens its transaction, without timing sleeps.
            $db->{private_before_begin}=sub {
                $winner=invoke($second,'register',args=>['Winner','fixture-password']);
            };
            my $late=invoke($b,'register',args=>['Late','fixture-password']);
            check($winner && !$winner->{error} && $winner->{wire}[0][1] =~ /^Registered Winner/,'peer did not register');
            check(!$late->{error} && !@{$late->{wire}} && !@{$late->{audit}},'late request reported success');
            check($db->selectrow_array('SELECT COUNT(*) FROM USER')==1
                && $db->selectrow_array('SELECT nickname FROM USER') eq 'Winner','more than one initial user');
            check($peer->selectrow_array('SELECT COUNT(*) FROM USER_HOSTMASK')==1,'unexpected masks');
            check($db->{AutoCommit} && $db->{private_mb933_rollback}==1,'late transaction left open');
            $peer->disconnect;
        });
        $group->('console grant is reported independently of the committed account',sub {
            for my $raise (0,1) {
                for my $mode (qw(success refused stale)) {
                    my ($b,$db,$dir)=setup($raise);
                    $db->do('DELETE FROM USER');
                    $db->do('DROP TABLE USER_CHANNEL');
                    $db->do('CREATE TABLE USER_CHANNEL(id_user INTEGER,id_channel INTEGER,level INTEGER)');
                    $db->do("UPDATE CHANNEL SET description='console' WHERE id_channel=7") unless $mode eq 'stale';
                    $b->{channels}{'#mixed'}{description}='console';
                    $b->{channels}{'#mixed'}{name}='#MiXeD';
                    trigger($db,'USER_CHANNEL','INSERT',"SELECT RAISE(ABORT,'grant refused')") if $mode eq 'refused';
                    my $r=invoke($b,'register',args=>['FirstOwner','fixture-password']);
                    my $label="$mode RaiseError=$raise";
                    check(!$r->{error} && $r->{wire}[0][1] =~ /^Registered FirstOwner as Owner/,"account $label");
                    check($db->selectrow_array('SELECT COUNT(*) FROM USER JOIN USER_HOSTMASK USING(id_user) WHERE id_user_level=1')==1,"lost account $label");
                    my $success=$mode eq 'success'?1:0;
                    check($db->selectrow_array('SELECT COUNT(*) FROM USER_CHANNEL WHERE id_user=10 AND id_channel=7 AND level=500')==$success,"grant $label");
                    check(scalar(grep {$_->[1] =~ /auto-registered/} @{$b->{logger}{rows}})==$success,"grant log $label");
                    check(scalar(grep {$_->[1] eq 'registerChannel'} @{$r->{audit}})==$success,"grant audit $label");
                    check(@{$r->{wire}}==($success?1:2) && ($success || $r->{wire}[1][1] =~ /unconfirmed/),"grant notice $label");
                    check($r->{audit}[-1][2] eq ($success?'Success':'Owner created, console grant unconfirmed'),"outcome $label");
                    my $again=invoke($b,'register',args=>['Again','fixture-password']);
                    check(!$again->{error} && !@{$again->{wire}} && $db->selectrow_array('SELECT COUNT(*) FROM USER')==1,"replay $label");
                }
            }
        });
        $group->('adduser and initial Owner registration report failure then permit a clean retry',sub {
            for my $raise (0,1) {
                my ($b,$db)=setup($raise);
                my $before=db_state($db);
                $db->{private_mb933_lookup_fail}=1;
                my $r=invoke($b,'add',args=>['New','-n','*!n@example.test']);
                check(!$r->{error} && @{$r->{wire}}==1 && $r->{wire}[0][0] eq 'Operator'
                    && $r->{wire}[0][1] eq 'Unable to verify whether user New already exists',
                    "unexpected lookup failure notice RaiseError=$raise");
                check(!@{$r->{audit}} && !($db->{private_mb933_begin}//0) && db_state($db) eq $before,
                    'interrupted lookup started creation');
                delete $db->{private_mb933_lookup_fail};
                $r=invoke($b,'add',args=>['Existing','*!n@example.test']);
                check(!$r->{error} && $r->{wire}[0][1] eq 'User Existing already exists'
                    && !($db->{private_mb933_begin}//0),'duplicate did not stop creation');
                $r=invoke($b,'add');
                check(!$r->{error} && $r->{wire}[0][1] =~ /^User New added/,'retry after lookup failure');
            }
            for my $op ('add','register') {
                my ($b,$db)=setup(0);$db->do('DELETE FROM USER') if $op eq 'register';
                trigger($db,'USER_HOSTMASK','INSERT',"SELECT RAISE(ABORT,'mb933 mask rejected')");
                my @args=$op eq 'register'?('FirstOwner','fixture-password'):('New','-n','*!n@example.test');
                my $r=invoke($b,$op,args=>\@args);
                check(!$r->{error} && @{$r->{wire}}==1 && $r->{wire}[0][1] eq ($op eq 'add'?'Unable to add user New':'Register failed'),'false success notification');
                check($db->selectrow_array('SELECT COUNT(*) FROM USER')==($op eq 'add'?1:0),'failed registration left a user');
                $db->do('DROP TRIGGER refuse_write');
                $r=invoke($b,$op,args=>$op eq 'register'?\@args:['New','*!n@example.test']);
                check(!$r->{error} && grep({$_->[1]=~/^(?:User New added|Registered FirstOwner as Owner)/} @{$r->{wire}}),'clean retry failed');
            }
        });
    }
    elsif ($suite eq 'purge') {
        $group->('committed purge archives original fields and clears only target channel state',sub {
            for my $imported (0,1) {
                my ($b,$db,$dir)=setup(0);my $r=invoke($b,'purge',imported=>$imported);
                check(!$r->{error} && $db->selectrow_array('SELECT COUNT(*) FROM CHANNEL WHERE id_channel=7')==0,'purge failed');
                for my $table (@links) {check($db->selectrow_array("SELECT COUNT(*) FROM $table WHERE id_channel=7")==0 && $db->selectrow_array("SELECT COUNT(*) FROM $table WHERE id_channel=8")==1,'cascade scope')}
                my $archive=$db->selectrow_hashref('SELECT * FROM CHANNEL_PURGED');
                check($archive->{name} eq '#MiXeD' && $archive->{key} eq 'private-key' && $archive->{description} eq 'Target' && $archive->{purged_by} eq 'Operator','archive fields changed');
                check(!exists($b->{channels}{'#mixed'}) && exists($b->{channels}{'#other'}) && !exists($b->{_badword_cache}{'#mixed'}) && $b->{_badword_cache}{'#other'}==2,'cache scope');
                check(!exists($b->{channel_nicklist_timers}{'#mixed'}) && exists($b->{channel_nicklist_timers}{'#other'}),'timer scope');
                check(@{$b->{irc}{sent}}==1 && $b->{irc}{sent}[0][0] eq 'PART' && $r->{wire}[0][1] eq 'Channel #MiXeD purged.','success delivery changed');
                my $expected={channels=>['#other'],timers=>{'#other'=>0},
                    map {$_=>{'#other'=>2}} qw(_badword_cache _af_params _chan_flood _chan_flood_conf _cmd_cooldown _cmd_cooldown_conf _quote_last_rand _quotegame _karma_log _duel_stats _duel_cooldown _duel_streak _duel_last_result _karma_cooldown)};
                $expected->{hChannelsNicks}={'#other'=>{Other=>1}};
                $expected->{_cmd_cooldown}={'#other'=>2,'ai:#other'=>201,'ai:#mixed-other'=>202};
                $expected->{_chanset_cache}={"#other\0c"=>2};
                $expected->{_uchan_level_cache}={"2\0#other"=>2};
                $expected->{_quote_bynick_last}={'#other:Other'=>2};
                $expected->{_karma_brigade}={'brigade:Other:#other'=>2};
                $expected->{_ignore_cache}=undef;
                check(cache_state($b) eq $json->encode($expected),'committed purge retained target cache data or changed another channel');
                check(peer_state($dir) eq db_state($db),'purge not committed');
            }
        });
        $group->('purge releases native cooldowns for re-registration without resetting other channels or private admission',sub {
            for my $channel ('#MiXeD','#mixed','#MIXED','#m.i+x[ed]','#m:ixed') {
                for my $imported (0,1) {
                    my ($b,$db)=setup(0);
                    $db->do('UPDATE CHANNEL SET name=? WHERE id_channel=7',undef,$channel);
                    my $object=delete $b->{channels}{'#mixed'};$b->{channels}{lc $channel}=$object;
                    $b->{_cmd_cooldown_conf}={};
                    $b->{_cmd_cooldown}={'legacy'=>9};
                    $b->{_private_cmd_cooldown}={'ai:operator'=>12345};
                    for my $command (qw(ai news custom)) {
                        check(Mediabot::Helpers::checkCmdCooldown($b,$channel,$command,3600)==0,'first command refused');
                        check(Mediabot::Helpers::checkCmdCooldown($b,$channel,$command,3600)>0,'native command reservation absent');
                    }
                    for my $other ('#other',$channel.'-other','#prefix'.$channel,'#prefix:'.$channel) {
                        check(Mediabot::Helpers::checkCmdCooldown($b,$other,'ai',3600)==0,'control reservation refused');
                    }
                    $b->{_cmd_cooldown}{'old:'.uc($channel)}=111;
                    my %expected=map {$_=>$b->{_cmd_cooldown}{$_}} ('legacy','ai:#other',
                        'ai:'.lc($channel.'-other'),'ai:'.lc('#prefix'.$channel),'ai:'.lc('#prefix:'.$channel));
                    my $r=invoke($b,'purge',args=>[$channel],imported=>$imported);
                    check(!$r->{error} && $r->{wire}[0][1] eq "Channel $channel purged.",'native purge refused');
                    check($json->encode($b->{_cmd_cooldown}) eq $json->encode(\%expected),'cooldown key scope changed');
                    check($json->encode($b->{_private_cmd_cooldown}) eq '{"ai:operator":12345}','private state reset');
                    # Re-register the same channel name, then enter the real admission guard.
                    $db->do('INSERT INTO CHANNEL VALUES(7,?,1,?,?,?)',undef,$channel,'+nt','Re-added','');
                    $b->{channels}{lc $channel}=$object;
                    for my $command (qw(ai news custom)) {
                        check(Mediabot::Helpers::checkCmdCooldown($b,$channel,$command,3600)==0,'re-added channel retained an old cooldown');
                        check(Mediabot::Helpers::checkCmdCooldown($b,$channel,$command,3600)>0,'re-added channel failed to acquire a new cooldown');
                    }
                    check(Mediabot::Helpers::checkCmdCooldown($b,'#other','ai',3600)>0,'other channel lost its cooldown');
                }
            }
        });
        $group->('archive, cascade and deferred commit failures preserve rows, caches and IRC membership',sub {
            for my $raise (0,1) {
                for my $fault ('archive',@links,'CHANNEL','prepare','commit') {
                    my ($b,$db,$dir)=setup($raise);my $before=db_state($db);my $cache=cache_state($b);
                    if ($fault eq 'archive') {trigger($db,'CHANNEL_PURGED','INSERT',"SELECT RAISE(ABORT,'mb933 archive rejected')")}
                    elsif ($fault eq 'prepare') {$db->{private_mb933_prepare_fail}='CHANNEL_PURGED'}
                    elsif ($fault eq 'commit') {$db->do("INSERT INTO GUARD VALUES(7,'retain channel')");$before=db_state($db)}
                    else {trigger($db,$fault,'DELETE',"SELECT RAISE(ABORT,'mb933 delete rejected')")}
                    my $r=invoke($b,'purge');
                    check(!$r->{error} && @{$r->{wire}}==1 && $r->{wire}[0][1] eq 'Database error during purge -- channel not deleted.',"false purge success/exception: $fault RaiseError=$raise");
                    check(db_state($db) eq $before && peer_state($dir) eq $before,'partial purge rows');
                    check(cache_state($b) eq $cache && !@{$b->{irc}{sent}} && !@{$r->{audit}},'purge published failure');
                    check($db->{private_mb933_rollback}==1,'purge did not roll back');
                    my @errors=grep {$_->[1]=~/purgeChannel_ctx: transaction failed/} @{$b->{logger}{rows}};
                    check(@errors==1 && $errors[0][1]=~/failed for #MiXeD: \S/,'original purge diagnostic lost');
                }
            }
        });
        $group->('begin refusals and caller transactions cause no PART, cache cleanup or foreign rollback',sub {
            for my $raise (0,1) {
                for my $outer (0,1) {
                    my ($b,$db,$dir)=setup($raise);
                    if ($outer) {$db->begin_work;$db->do("INSERT INTO OUTER_WORK VALUES(1,'caller pending')")}
                    else {$db->{private_mb933_begin_fail}=1}
                    my $before=db_state($db);my $committed=peer_state($dir);my $cache=cache_state($b);
                    my $r=invoke($b,'purge');
                    check(!$r->{error} && @{$r->{wire}}==1 && $r->{wire}[0][1]=~/Database error/,'begin refusal succeeded');
                    check(db_state($db) eq $before && peer_state($dir) eq $committed,'caller rows changed');
                    check(cache_state($b) eq $cache && !@{$b->{irc}{sent}} && !@{$r->{audit}},'begin failure published');
                    check(!($db->{private_mb933_commit}//0) && !($db->{private_mb933_rollback}//0),'caller work ended');
                    $db->rollback if $outer;
                }
            }
        });
        $group->('zero-row cascades and access/argument guards retain existing behavior',sub {
            my ($b,$db)=setup(0);$db->do("DELETE FROM $_ WHERE id_channel=7") for @links;
            my $r=invoke($b,'purge');check(!$r->{error} && $r->{wire}[0][1] eq 'Channel #MiXeD purged.','zero-row deletes refused');
            for my $args ({args=>[]},{args=>['not-a-channel']},{args=>['#unknown']},{low_level=>1},{unauthenticated=>1}) {
                my ($b,$db)=setup(0);my $before=db_state($db);my $cache=cache_state($b);
                my $r=invoke($b,'purge',%$args);
                check(!$r->{error} && db_state($db) eq $before && cache_state($b) eq $cache && !@{$b->{irc}{sent}} && !($db->{private_mb933_begin}//0),'blocked purge touched state');
            }
        });
    }
    else {die "unknown suite $suite"}
    return \@out;
}
unless (caller) {print $json->encode(run_checks($ARGV[0]//'add')),"\n"}
1;
