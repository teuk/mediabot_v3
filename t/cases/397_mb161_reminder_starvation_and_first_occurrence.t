# t/cases/397_mb161_reminder_starvation_and_first_occurrence.t
# =============================================================================
# Tests des corrections mb161 :
#
#   - B1 : deliverReminders prenait les 3 plus anciens reminders pending
#          (ORDER BY created_at ASC LIMIT 3) PUIS filtrait les [at:TS] non
#          dus en Perl. Si les 3 plus anciens etaient tous programmes dans
#          le futur (daily/weekly re-crees, 'remind in 7d'), ils
#          monopolisaient les slots a chaque appel -> famine : les
#          reminders normaux plus recents n'etaient jamais delivres.
#          Fix : scan jusqu'a 20 rows, filtrer les non-dus, livrer max 3 DUS.
#
#   - B2 : a la creation, un remind daily/weekly n'inserait AUCUN [at:TS]
#          pour la premiere occurrence -> delivre immediatement au prochain
#          message du destinataire au lieu d'attendre l'heure programmee.
#          Fix : calculer la premiere occurrence a la creation (meme logique
#          que la reinsertion dans deliverReminders).
# =============================================================================

use strict;
use warnings;

return sub {
    my ($assert) = @_;

    # MB1100: retain the real two-connection delivery coverage below.
    # Removed 17 copied selection/calendar assertions: selection is covered
    # here, and real creation/rescheduling/DST behavior is covered in 1339.

    # MB926: execute the actual delivery functions on two SQLite connections.
    # The second connection changes pending state after the first read.
    require JSON::PP;
    my $probe=<<'MB926_NATIVE';
use strict;
use warnings;
use utf8;
BEGIN {*CORE::GLOBAL::time=sub () {1800000000}}
use POSIX ();
BEGIN {$ENV{TZ}='UTC'; POSIX::tzset()}
use DBI;
use File::Temp qw(tempdir);
use JSON::PP;
use Mediabot::CommunityState;
use Mediabot::UserCommands;
use Mediabot::Channel;
{
    package MB1928::Bot;
    sub getQuit { $_[0]{quit} }
    sub getLoop { $_[0]{loop} }
    sub watch_time { my ($self,%args)=@_; push @{$self->{timers}},$args{code}; 1 }
    package MB926::Log;
    sub log {my ($s,@v)=@_;push @{$s->{lines}},\@v;1}
    package MB926::DBI;our @ISA=('DBI');
    package MB926::DBI::db;our @ISA=('DBI::db');
    sub prepare {
        my ($s,$sql,@rest)=@_;my $p=$s->{private_mb926};
        push @{$p->{sql}},$sql if $p;
        my $actual=$sql;
        $actual =~ s/UPDATE REMINDERS/UPDATE MB926_MISSING/
            if $p && $p->{fail_prepare} && $sql=~/UPDATE REMINDERS SET delivered = 1/;
        my $sth=$s->SUPER::prepare($actual,@rest);
        $sth->{private_mb926}={trace=>$p,sql=>$sql} if $sth && $p;
        return $sth;
    }
    package MB926::DBI::st;our @ISA=('DBI::st');
    sub execute {
        my ($s,@bind)=@_;my $p=$s->{private_mb926};
        if ($p) {
            push @{$p->{trace}{binds}},[$p->{sql},@bind];
            $p->{trace}{before_claim}->($bind[0])
                if $p->{trace}{before_claim} && $p->{sql}=~/UPDATE REMINDERS SET delivered = 1 WHERE id_reminder/;
        }
        my $ret=$s->SUPER::execute(@bind);
        push @{$p->{trace}{executed}},[$p->{sql},defined($ret)?"$ret":undef,0+$s->SUPER::rows] if $p;
        return $ret;
    }
    sub fetchrow_hashref {
        my ($s)=@_;
        my $p=$s->{private_mb926};
        if ($p && $p->{trace}{read_fault}
            && $p->{sql}=~/SELECT id_reminder, from_nick, message, created_at/
            && $p->{rows_seen}++) {
            die "pending read exception\n" if $p->{trace}{read_fault} eq 'exception';
            return $s->set_err(1, 'pending read interrupted');
        }
        return $s->SUPER::fetchrow_hashref;
    }
    sub finish {
        my ($s)=@_;my $p=$s->{private_mb926};
        push @{$p->{trace}{finished}},$p->{sql} if $p;
        my $result=$s->SUPER::finish;
        die "claim cleanup exception" if $p && $p->{trace}{claim_cleanup}
            && $p->{sql}=~/UPDATE REMINDERS SET delivered = 1/;
        return $result;
    }
}
$INC{'MB926/DBI.pm'}=__FILE__;
sub run {
    my (%a)=@_;
    my $dir=tempdir(CLEANUP=>1);
    my $dsn="dbi:SQLite:dbname=$dir/reminders.sqlite";
    my $connect=sub {DBI->connect($dsn,'','',{RootClass=>'MB926::DBI',RaiseError=>($a{raised_execute} || $a{raise_lock}?1:0),PrintError=>0,AutoCommit=>1,sqlite_unicode=>1})};
    my $db=$connect->();my $peer_db=$connect->();
    $db->do(q{CREATE TABLE REMINDERS(id_reminder INTEGER PRIMARY KEY,id_channel INTEGER,from_nick TEXT,to_nick TEXT,message TEXT,created_at TEXT DEFAULT 'stored-999',delivered INTEGER DEFAULT 0)});
    my @ids=(10,21,35,77);
    my @rows;
    for my $i (0..($a{count}//4)-1) {
        my $id=$ids[$i];
        my $prefix=$a{daily} ? '[daily:09:00] [at:100] '
            : $a{weekly} ? '[weekly:1:09:00] [at:100] '
            : $a{future} && $i<3 ? '[at:1800000600] ' : '';
        push @rows,[$id,1,'Sender','alice',$prefix."été message $id",sprintf('stored-%03d',$id),0];
    }
    if ($a{tied}) {
        # Exercise an access path that visits timestamp ties in reverse ID order.
        $db->do('CREATE INDEX tie_plan ON REMINDERS(id_channel,to_nick,delivered,created_at,id_reminder DESC)');
        @rows=map {[$_,1,'Sender','alice',"message $_",$_==25?'stored-001':'stored-002',0]} 1..25;
    }
    if ($a{scan_limit}) {
        @rows=map {[$_,1,'Sender','alice','[at:1800000600] future',sprintf('stored-%03d',$_),0]} 1..20;
        push @rows,[21,1,'Sender','alice','outside scan','stored-021',0];
    }
    push @rows,([200,2,'Sender','alice','other channel','stored-200',0],
        [201,1,'Sender','bob','other recipient','stored-201',0],
        [202,1,'Sender','alice','already delivered','stored-202',1],
        [203,1,'Sender','alice','cancelled','stored-203',2]);
    $db->do('INSERT INTO REMINDERS VALUES(?,?,?,?,?,?,?)',undef,@$_) for @rows;
    $db->do(q{CREATE TRIGGER reject_claim BEFORE UPDATE ON REMINDERS WHEN OLD.id_reminder=21 BEGIN SELECT RAISE(ABORT,'private claim refusal'); END})
        if $a{execute_error} || $a{raised_execute};
    my (@sent,@warnings,@logs);
    my $make_bot=sub {
        my ($h,$label)=@_;
        return {dbh=>$h,label=>$label,channels=>{'#test'=>Mediabot::Channel->new({id=>1,name=>'#test',dbh=>$h})},
            logger=>bless({lines=>[]},'MB926::Log')};
    };
    my $bot=$make_bot->($db,'owner');my $peer=$make_bot->($peer_db,'peer');
    my $method=$a{entry} eq 'module' ? \&Mediabot::CommunityState::deliverReminders : \&Mediabot::UserCommands::deliverReminders;
    my $injected=0;
    my $trace={sql=>[],binds=>[],executed=>[],finished=>[],
        claim_cleanup=>$a{claim_cleanup},fail_prepare=>$a{prepare_error}?1:0,read_fault=>$a{read_fault}};
    my $peer_trace={sql=>[],binds=>[],executed=>[],finished=>[]};
    $trace->{before_claim}=sub {
        my ($id)=@_;
        return if $injected || !defined($a{race});
        return if $a{race} ne 'competing' && $id!=($a{at}//21);
        $injected=1;
        if ($a{race} eq 'competing') {
            $peer_db->{private_mb926}=$peer_trace;
            $method->($peer,'ALICE','#test');
            $peer_db->{private_mb926}=undef;
        } elsif ($a{race} eq 'delete') {
            $peer_db->do('DELETE FROM REMINDERS WHERE id_reminder=?',undef,$id);
        } else {
            my $state=$a{race} eq 'cancel' ? 2 : 1;
            $peer_db->do('UPDATE REMINDERS SET delivered=? WHERE id_reminder=?',undef,$state,$id);
        }
    };
    $db->{private_mb926}=$trace;
    no warnings qw(redefine once);
    local *Mediabot::UserCommands::botPrivmsg=sub {
        my ($b,$channel,$text)=@_;
        my $saved=$peer_db->{private_mb926};$peer_db->{private_mb926}=undef;
        my $states=$peer_db->selectall_arrayref('SELECT id_reminder,delivered FROM REMINDERS ORDER BY id_reminder');
        $peer_db->{private_mb926}=$saved;
        push @sent,[$b->{label},$channel,$text,$states];
        die "private output refusal\n" if $a{output_throw};
        if ($a{release}) {
            $peer_db->do('BEGIN IMMEDIATE') or die "writer lock";
            return 0;
        }
        return $a{output_false}?0:1;
    };
    local $SIG{__WARN__}=sub {push @warnings,@_};
    if ($a{locked}) {
        $db->sqlite_busy_timeout(1);
        $peer_db->do('BEGIN IMMEDIATE') or die "writer lock";
    }
    if ($a{release}) {
        $db->sqlite_busy_timeout(1);
        bless $bot,'MB1928::Bot';
        $bot->{loop}=bless {timers=>[]},'MB1928::Bot';
        $method=sub {
            my $rows=Mediabot::Reminder::Repository::pending_candidates($db,1,'alice');
            $trace->{status}=Mediabot::CommunityState::_deliver_candidates(@_,1,$rows,{});
        };
    }
    my $ok=eval {$method->($bot,'ALICE','#test');1};
    my $error=$ok?'':"$@";
    if ($a{release}) {
        my $timers=$bot->{loop}{timers};
        $trace->{timers}=scalar @$timers;
        $peer_db->do('ROLLBACK') unless $a{release} eq 'busy';
        $peer_db->do("UPDATE REMINDERS SET message='changed' WHERE id_reminder=10")
            if $a{release} eq 'changed';
        $bot->{dbh}=$peer_db if $a{release} eq 'swap';
        $bot->{quit}=1 if $a{release} eq 'quit';
        $bot->{_reminder_empty}={};
        my $retry=shift @$timers;
        if ($retry) { $retry->(); $retry->() }
        $trace->{remaining}=scalar @$timers;
        $trace->{cached}=exists $bot->{_reminder_empty}?1:0;
        $peer_db->do('ROLLBACK') if $a{release} eq 'busy';
    }
    $db->{private_mb926}=undef;
    if ($a{locked}) {
        $trace->{sent_under_lock}=scalar @sent;
        $peer_db->do('ROLLBACK') or die "writer unlock";
        $method->($bot,'ALICE','#test') for 1..2;
    }
    delete $trace->{before_claim};
    my $out={sent=>\@sent,warnings=>\@warnings,error=>$error,injected=>$injected,
        rows=>$db->selectall_arrayref('SELECT * FROM REMINDERS ORDER BY id_reminder'),
        logs=>$bot->{logger}{lines},peer_logs=>$peer->{logger}{lines},
        trace=>$trace,peer_trace=>$peer_trace};
    $db->disconnect;$peer_db->disconnect;
    return $out;
}
my %out;
for my $mode (qw(recover busy changed swap quit)) {
    for my $raise (0,1) {
        $out{release}{$mode}{$raise}=run(entry=>'module',release=>$mode,raise_lock=>$raise);
    }
}
for my $entry (qw(module facade)) {
    for my $race (qw(cancel delivered delete)) {
        for my $at (10,21,35) {
            $out{race}{$entry}{$race}{$at}=run(entry=>$entry,race=>$race,at=>$at);
        }
    }
    for my $kind (qw(daily weekly)) {
        $out{recurring_cancel}{$entry}{$kind}=run(entry=>$entry,count=>1,$kind=>1,race=>'cancel',at=>10);
    }
    for my $raise (0,1) {
        $out{locked}{$entry}{$raise}=run(entry=>$entry,count=>3,locked=>1,raise_lock=>$raise);
    }
    $out{tied}{$entry}=run(entry=>$entry,tied=>1);
    $out{competing}{$entry}=run(entry=>$entry,race=>'competing');
    for my $fault (qw(error exception)) {
        $out{read_fault}{$entry}{$fault}=run(entry=>$entry,read_fault=>$fault);
    }
    for my $kind (qw(normal one future scan_limit daily weekly prepare_error execute_error raised_execute claim_cleanup output_false output_throw)) {
        my %args=(entry=>$entry);
        $args{count}=1 if $kind=~/^(one|daily|weekly)$/;
        $args{$kind}=1 unless $kind eq 'normal' || $kind eq 'one';
        $out{nominal}{$entry}{$kind}=run(%args);
    }
}
print JSON::PP->new->canonical->utf8->encode(\%out);
MB926_NATIVE
    open my $child,'-|',$^X,'-I.','-It/lib','-e',$probe
        or do {$assert->(0,"MB926 native child could not start: $!");return};
    my $raw=do {local $/;<$child>};close $child;
    my $rc=$?;my $data=eval {JSON::PP::decode_json($raw)};
    $assert->($rc==0 && ref($data) eq 'HASH',
        'MB926 native two-connection reminder probe returns JSON');
    return unless $rc==0 && ref($data) eq 'HASH';
    my $same=sub {JSON::PP->new->canonical->encode($_[0]) eq JSON::PP->new->canonical->encode($_[1])};
    my $states=sub {+{map {$_->[0]=>$_->[-1]} @{$_[0]{rows}}}};
    my $sent_ids=sub {[map {my ($id)=$_->[2]=~/message (\d+)\z/;defined($id)?0+$id:-1} @{$_[0]{sent}}]};
    my $claim=sub {$_[0]=~/UPDATE REMINDERS SET delivered = 1 WHERE id_reminder/};
    my $claims=sub {[grep {$claim->($_->[0])} @{$_[0]{trace}{executed}}]};
    my $finished=sub {scalar grep {$claim->($_)} @{$_[0]{trace}{finished}}};
    my $unrelated=sub {
        my ($x)=@_;my $s=$states->($x);
        return $same->([@$s{200,201,202,203}],[0,0,1,2])
            && !$x->{error} && !@{$x->{warnings}};
    };
    my @bad;my $count=0;
    for my $mode (qw(recover busy changed swap quit)) {
        for my $raise (0,1) {
            my $x=$data->{release}{$mode}{$raise};
            my $t=$x->{trace};
            my $s=$states->($x);
            my $skip=$mode eq 'swap' || $mode eq 'quit';
            my @writes=grep {/UPDATE REMINDERS SET delivered = 0/} @{$t->{finished}};
            push @bad,"$mode/$raise" unless $unrelated->($x)
                && ($t->{status}//'') eq 'claim_lock_timeout' && $finished->($x)==1
                && $t->{timers}==1 && !$t->{remaining} && $t->{cached}==($skip?1:0) && @writes==($skip?1:2)
                && $same->($sent_ids->($x),[10])
                && $same->([@$s{10,21,35,77}],[$mode eq 'recover'?0:1,0,0,0]);
        }
    }
    $assert->(!@bad,'MB1928 retry only the refused snapshot once without output or further claims'
        . (@bad?': '.join(',',@bad):''));
    @bad=();
    for my $entry (qw(module facade)) {
        for my $raise (0,1) {
            my $x=$data->{locked}{$entry}{$raise};
            push @bad,"$entry/$raise" unless $unrelated->($x)
                && $finished->($x)==1 && !$x->{trace}{sent_under_lock}
                && $same->($sent_ids->($x),[10,21,35]);
        }
    }
    $assert->(!@bad, 'MB1922 one claim under lock, then all three reminders delivered once'
        . (@bad?': '.join(',',@bad):''));
    @bad=();
    for my $entry (qw(module facade)) {
        for my $race (qw(cancel delivered delete)) {
            for my $at (10,21,35) {
                my $x=$data->{race}{$entry}{$race}{$at};my $s=$states->($x);
                my @wanted=grep {$_!=$at} (10,21,35);
                my $correct=$race eq 'delete' ? !exists($s->{$at})
                    : $s->{$at}==($race eq 'cancel'?2:1);
                my $zero=scalar grep {defined($_->[1]) && $_->[1] eq '0E0' && $_->[2]==0} @{$claims->($x)};
                push @bad,"$entry/$race/$at" unless $x->{injected}==1 && $unrelated->($x)
                    && $correct && $same->($sent_ids->($x),\@wanted) && $s->{77}==0
                    && @{$claims->($x)}==3 && $zero==1 && $finished->($x)==3;
                $count++;
            }
        }
    }
    $assert->($count==18 && !@bad,
        'MB926 stale snapshots cannot send or overwrite cancelled/delivered/deleted reminders; zero-row claims finish'
        . (@bad?': '.join(',',@bad):''));
    @bad=();
    for my $entry (qw(module facade)) {
        my $x=$data->{competing}{$entry};
        push @bad,"$entry/two-readers" unless $unrelated->($x) && $x->{injected}==1
            && $same->($sent_ids->($x),[10,21,35])
            && $same->([map {$_->[0]} @{$x->{sent}}],[qw(peer peer peer)])
            && @{$claims->($x)}==3 && $finished->($x)==3
            && !grep {$_->[2]!=0} @{$claims->($x)};
        for my $kind (qw(daily weekly)) {
            my $r=$data->{recurring_cancel}{$entry}{$kind};
            my $s=$states->($r);
            push @bad,"$entry/$kind" unless $unrelated->($r) && $r->{injected}==1
                && !@{$r->{sent}} && $s->{10}==2 && @{$r->{rows}}==5
                && @{$claims->($r)}==1 && $finished->($r)==1;
        }
    }
    $assert->(!@bad,
        'MB926 two actual readers deliver each selected reminder once and cancelled recurrences do not reappear'
        . (@bad?': '.join(',',@bad):''));
    @bad=();
    for my $entry (qw(module facade)) {
        my $tied=$data->{tied}{$entry};
        $assert->($same->($sent_ids->($tied),[25,1,2]) && !$tied->{error},
            "$entry: scan window and delivery order use the smallest ID first within timestamp ties");
        for my $kind (qw(normal one future scan_limit daily weekly prepare_error execute_error raised_execute claim_cleanup output_false output_throw)) {
            my $x=$data->{nominal}{$entry}{$kind};my $s=$states->($x);
            my $ids=$kind eq 'scan_limit' || $kind eq 'prepare_error' ? []
                : $kind eq 'future' ? [77] : $kind =~ /^(execute_error|raised_execute)$/ ? [10,35]
                : $kind=~/^(one|daily|weekly|output_throw)$/ ? [10] : [10,21,35];
            my $ok=$same->($sent_ids->($x),$ids) && !$x->{injected} && !@{$x->{warnings}}
                && $same->([@$s{200,201,202,203}],[0,0,1,2])
                && $x->{error} eq ($kind eq 'output_throw'?"private output refusal\n":'');
            for my $sent (@{$x->{sent}}) {
                my ($id)=$sent->[2]=~/message (\d+)\z/;
                my %at_send=map {$_->[0]=>$_->[1]} @{$sent->[3]};
                $ok &&= $sent->[0] eq 'owner' && $sent->[1] eq '#test'
                    && defined($id) && $at_send{$id}==1;
                my $tag=$kind eq 'daily'?' [daily 09:00]'
                    :$kind eq 'weekly'?' [weekly Mon 09:00]':'';
                my $want=sprintf('ALICE: reminder from Sender (stored-%03d)%s: ', $id//0,$tag)
                    ."\x{e9}t\x{e9} message ".($id//0);
                $ok &&= $sent->[2] eq $want;
            }
            my %sent=map {$_=>1} @$ids;
            for my $id (10,21,35,77) {
                next unless exists $s->{$id};
                $ok &&= $s->{$id}==($sent{$id} && $kind ne 'output_false'?1:0);
            }
            if ($kind eq 'daily' || $kind eq 'weekly') {
                my @new=grep {$_->[0]>203} @{$x->{rows}};
                $ok &&= @new==1 && $new[0][1]==1 && $new[0][2] eq 'Sender'
                    && $new[0][3] eq 'alice' && $new[0][-1]==0;
                my ($at)=$new[0][4]=~/\[at:(\d+)\]/;
                $ok &&= defined($at) && $at>1800000000;
            }
            my $n=$kind eq 'scan_limit'?0 : $kind eq 'prepare_error'?0
                : $kind=~/^(one|daily|weekly|future|output_throw)$/?1:3;
            $ok &&= $finished->($x)==$n;
            push @bad,"$entry/$kind" unless $ok;
        }
    }
    $assert->(!@bad,
        'MB926 real nominal delivery keeps Unicode, due filtering, limits, recurrence, SQL refusal and pre-send marking'
        . (@bad?': '.join(',',@bad):''));
    @bad=();
    for my $entry (qw(module facade)) {
        for my $fault (qw(error exception)) {
            my $x=$data->{read_fault}{$entry}{$fault};
            my $s=$states->($x);
            my @closed=grep {/SELECT id_reminder, from_nick, message, created_at/}
                @{$x->{trace}{finished}};
            push @bad,"$entry/$fault" unless $unrelated->($x)
                && !@{$x->{sent}} && !@{$claims->($x)} && @closed==1
                && $same->([@$s{10,21,35,77}],[0,0,0,0]);
        }
    }
    $assert->(!@bad,
        'MB1527 an interrupted pending read closes its cursor and leaves all reminders pending'
        . (@bad?': '.join(',',@bad):''));
};
