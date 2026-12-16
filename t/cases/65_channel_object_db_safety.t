# t/cases/65_channel_object_db_safety.t
# =============================================================================
# Static regression checks for Mediabot::Channel DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;

sub _slurp_channel_object_safety {
    my ($path) = @_;

    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub _extract_sub_channel_object_safety {
    my ($src, $name) = @_;

    my $start = index($src, "sub $name {");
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

    my $src = _slurp_channel_object_safety(File::Spec->catfile('.', 'Mediabot', 'Channel.pm'));

    for my $setter (qw(set_topic set_tmdb_lang set_timezone set_key set_description set_chanmode set_auto_join)) {
        my $func = _extract_sub_channel_object_safety($src, $setter);

        my $method = '_execute_update_confirmed';
        $assert->ok(
            $func =~ /->\Q$method\E\(/,
            "$setter uses $method"
        );

        $assert->ok(
            $func =~ /return \$ok \? 1 : 0;/,
            "$setter returns explicit success boolean"
        );
    }

    for my $getter (qw(get_user_level get_user_info exists_in_db)) {
        my $func = _extract_sub_channel_object_safety($src, $getter);

        $assert->ok(
            $func =~ /unless \(\$sth\)/,
            "$getter handles prepare failure"
        );

        $assert->ok(
            $func =~ /SQL prepare error/,
            "$getter logs prepare failure"
        );

        $assert->ok(
            $func =~ /unless \(\$sth->execute/,
            "$getter handles execute failure"
        );

        $assert->ok(
            $func =~ /\$sth->finish;\s*return/s,
            "$getter finishes statement before returning on execute failure"
        );
    }

    # MB918: real cached channels, factory paths and native DBI/SQLite handles.
    # A private file DB substitutes the server; only reconnect establishment,
    # registration/IRC/log sinks and Context authorization are controlled.
    require JSON::PP;
    my $probe = <<'MB918_NATIVE';
use strict;
use warnings;
use utf8;
use DBI;
use File::Temp qw(tempdir);
use JSON::PP;
use Mediabot::DB;
use Mediabot::Channel;
use Mediabot::Mediabot;
use Mediabot::ChannelCommands;
{
 package MB1719::DBI;
 our @ISA=('DBI');
 package MB1719::DBI::db;
 our @ISA=('DBI::db');
 sub last_insert_id {
  my $db=shift;
  return undef if ($db->{private_fault}//'') eq 'id';
  return 1 if ($db->{private_fault}//'') eq 'stale_id';
  return 0 if ($db->{private_fault}//'') eq 'zero_id';
  return $db->SUPER::last_insert_id(@_);
 }
 sub commit {
  my $db=shift;
  return $db->set_err(1719,'commit refused') if ($db->{private_fault}//'') eq 'commit';
  return $db->SUPER::commit(@_);
 }
 package MB1719::DBI::st;
 our @ISA=('DBI::st');
 sub fetchrow_arrayref {
  my $sth=shift;
  return $sth->set_err(1719,'lookup interrupted')
      if ($sth->{Database}{private_fault}//'') eq 'read' && $sth->{Statement} =~ /FROM CHANNEL WHERE name/;
  my $row=$sth->SUPER::fetchrow_arrayref(@_);
  $sth->set_err(1721,'read interrupted') if ($sth->{Database}{private_fault}//'') eq 'verify';
  return $row;
 }
 package MB1728::Achievements;
 sub reset_channel_hourbands {
  my ($self)=@_;
  $self->{calls}++;
  $self->{hook}->() if $self->{hook};
  return {unlocks=>0,progress=>0};
 }
 package MB1721::Actor;
 sub id {1}
 sub is_authenticated {1}
 sub has_level {1}
 package MB1721::Ctx;
 our @ISA=('MB918::Ctx');
 sub args {$_[0]{args}}
 sub user {bless {},'MB1721::Actor'}
 sub channel {'#TeSt'}
 package MB918::Log;
 sub log { push @{$_[0]{events}}, [$_[1],$_[2]]; 1 }
 package MB918::DB;
 our @ISA=('Mediabot::DB');
 sub _connect {
  my($s)=@_;$s->{connects}++;
  return undef if $s->{unavailable};
  return $s->{dbh}=DBI->connect('dbi:SQLite:dbname='.$s->{path},'','',{RaiseError=>0,PrintError=>0,AutoCommit=>1});
 }
 package MB918::Bot;
 our @ISA=('Mediabot');
 sub setup_channel_nicklist_timers { $_[0]{timers}++; 1 }
 package MB918::Message;
 sub prefix { 'Alice!user@fixture' }
 package MB918::Ctx;
 sub bot {$_[0]{bot}} sub nick {'Alice'} sub message {bless {},'MB918::Message'}
 sub args {[$_[0]{name} // '#new','Alice']} sub require_level {$_[0]{checks}++;1}
}
$INC{'MB1719/DBI.pm'}=__FILE__;
sub fixture {
 my $dir=tempdir(CLEANUP=>1);
 my $log=bless {events=>[]},'MB918::Log';
 my $db=bless {path=>"$dir/test.sqlite",logger=>$log},'MB918::DB';
 my $dbh=$db->_connect;
 $dbh->do(q{CREATE TABLE CHANNEL(id_channel INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT UNIQUE,description TEXT,topic TEXT,tmdb_lang TEXT,timezone TEXT,"key" TEXT,auto_join INTEGER,chanmode TEXT)});
 $dbh->do(q{CREATE TABLE USER(id_user INTEGER PRIMARY KEY,nickname TEXT)});
 $dbh->do(q{CREATE TABLE USER_CHANNEL(id_user INTEGER,id_channel INTEGER,level INTEGER,automode TEXT,greet TEXT)});
 $dbh->do(q{INSERT INTO CHANNEL VALUES(1,'#test','old description','old topic','en','UTC','oldkey',1,'+nt')});
 $dbh->do(q{INSERT INTO USER VALUES(1,'Alice')});
 $dbh->do(q{INSERT INTO USER_CHANNEL VALUES(1,1,450,'op','hello')});
 my $b=bless {db=>$db,dbh=>$dbh,channels=>{},logger=>$log},'MB918::Bot';
 return ($b,$dir);
}
no warnings qw(redefine once);
local *Mediabot::ChannelCommands::joinChannel=sub {1};
local *Mediabot::ChannelCommands::botNotice=sub {push @{$_[0]{notices}},$_[2];1};
local *Mediabot::ChannelCommands::logBot=sub {1};
local *Mediabot::ChannelCommands::noticeConsoleChan=sub {1};
sub channel {
 my($b,$factory)=@_;
 if($factory eq 'populate'){$b->populateChannels;return $b->{channels}{'#test'}}
 if($factory eq 'lookup'){return Mediabot::ChannelCommands::get_channel_by_name($b,'#test')}
 my $ctx=bless {bot=>$b},'MB918::Ctx';
 Mediabot::ChannelCommands::addChannel_ctx($ctx);
 $b->{dbh}->do(q{UPDATE USER_CHANNEL SET level=450,automode='op',greet='hello' WHERE id_user=1 AND id_channel=2});
 return $b->{channels}{'#new'};
}
sub reconnect {
 my($b)=@_;
 $b->{dbh}->disconnect;
 $b->{dbh}=$b->{db}->ensure_connected;
 die 'fixture reconnect failed' unless $b->{dbh};
}
my %out;
# Confirm creation on a second connection, even with a prior object ID.
for my $raise (0,1) {
 for my $mode (qw(success duplicate ignored id stale_id zero_id verify commit outer prepare)) {
  my ($b,$dir)=fixture();
  my $peer=$b->{dbh};
  my $db=DBI->connect('dbi:SQLite:dbname='.$b->{db}{path},'','',
      {RootClass=>'MB1719::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
  my $label="create_in_db $mode RaiseError=$raise";
  $db->{private_fault}=$mode;
  if ($mode eq 'ignored') {
   $db->do("INSERT INTO CHANNEL(name) VALUES('#prior')") or die $label;
   $db->do('CREATE TRIGGER ignored BEFORE INSERT ON CHANNEL BEGIN SELECT RAISE(IGNORE); END')
       or die $label;
  }
  $db->do('ALTER TABLE CHANNEL RENAME TO saved_channel') if $mode eq 'prepare';
  if ($mode eq 'outer') {
   $db->begin_work or die $label;
   $db->do("INSERT INTO CHANNEL(name) VALUES('#caller')") or die $label;
  }
  my $name=$mode eq 'duplicate' ? '#test' : '#created';
  my $c=Mediabot::Channel->new({id=>77,name=>$name,dbh=>$db,logger=>$b->{logger}});
  my $id=$c->create_in_db;
  if ($mode eq 'outer') {
   die "caller transaction $label" if $db->{AutoCommit};
   my ($own)=$db->selectrow_array("SELECT COUNT(*) FROM CHANNEL WHERE name='#caller'");
   die "caller write $label" unless $own==1;
   $db->rollback or die $label;
  }
  die "transaction left open $label" unless $db->{AutoCommit};
  $db->do('ALTER TABLE saved_channel RENAME TO CHANNEL') if $mode eq 'prepare';
  my ($stored)=$peer->selectrow_array("SELECT id_channel FROM CHANNEL WHERE name='#created'");
  if ($mode eq 'success') {
   die $label unless defined($stored) && defined($id) && $id==2 && $stored==$id && $c->get_id==$id;
  } else {
   die $label if defined($id) || defined($stored) || $c->get_id!=77;
  }
  $out{creation_checks}++;
  $db->disconnect;
  $peer->disconnect;
 }
}
{
 local *Mediabot::ChannelCommands::checkUserChannelLevel=sub {0};
 local *Mediabot::ChannelCommands::logBot=sub {push @{$_[0]{audit}},[@_[3..$#_]]};
 for my $raise (0,1) {
  for my $case (['key','fixture-key','fixture-key'],['chanmode','+stn-k','+stn-k'],
                ['description','new topic','new topic'],['auto_join','off',0],
                ['tmdb_lang','fr-FR','fr-FR']) {
   my ($field,$input,$value)=@$case;
   my ($b,$dir)=fixture();
   $b->{dbh}->disconnect;
   my $db=$b->{dbh}=$b->{db}{dbh}=DBI->connect('dbi:SQLite:dbname='.$b->{db}{path},'','',
       {RootClass=>'MB1719::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
   my $c=$b->{channels}{'#test'}=Mediabot::Channel->new({
       id=>1,name=>'#test',db=>$b->{db},logger=>$b->{logger},$field=>'prior'});
   my $tmdb=$field eq 'tmdb_lang';
   my $ctx=bless {bot=>$b,args=>$tmdb ? [$input] : [$field,split / /,$input]},'MB1721::Ctx';
   my $invoke=sub {
    my ($pattern,$audit,$cached)=@_;
    $b->{notices}=[]; $b->{audit}=[];
    if ($tmdb) { Mediabot::ChannelCommands::setTMDBLangChannel_ctx($ctx) }
    else { Mediabot::ChannelCommands::channelSet_ctx($ctx) }
    my $label="$field RaiseError=$raise";
    die "notice $label" unless @{$b->{notices}}==1 && $b->{notices}[0] =~ $pattern;
    die "audit $label" unless @{$b->{audit}}==$audit;
    die "cache $label" unless defined($c->{$field}) && $c->{$field} eq $cached;
    die "key disclosed" if JSON::PP->new->encode([$b->{notices},$b->{audit},$b->{logger}{events}]) =~ /fixture-key/;
    $out{settings}++;
   };
   $db->do("CREATE TRIGGER refused BEFORE UPDATE ON CHANNEL BEGIN SELECT RAISE(ABORT,'refused'); END")
       or die 'trigger setup';
   $invoke->(qr/^Could not confirm/,0,'prior');
   $db->do('DROP TRIGGER refused');
   $db->do('CREATE TRIGGER ignored BEFORE UPDATE ON CHANNEL BEGIN SELECT RAISE(IGNORE); END')
       or die 'trigger setup';
   $invoke->(qr/^Could not confirm/,0,'prior');
   $db->do('DROP TRIGGER ignored');
   $invoke->($tmdb ? qr/^tmdb_lang set to 'fr-FR' for #TeSt$/ : qr/^Set #TeSt /,1,$value);
   # Exercise a real repeat without relying on an ignore trigger.
   $invoke->(qr/^No change needed/,0,$value) unless $tmdb;
   $db->do('CREATE TRIGGER ignored BEFORE UPDATE ON CHANNEL BEGIN SELECT RAISE(IGNORE); END')
       or die 'trigger setup';
   $c->{$field}='stale';
   $db->{private_fault}='verify';
   $invoke->(qr/^Could not confirm/,0,'stale');
   delete $db->{private_fault};
   $invoke->(qr/^No change needed/,0,$value);
   $db->do('DELETE FROM CHANNEL WHERE id_channel=1');
   $invoke->(qr/no longer exists/,0,$value);
   $db->disconnect;
  }
 }
}
# Confirm topic persistence independently of the IRC TOPIC command.
for my $raise (0,1) {
 my ($b,$dir)=fixture();
 my $db=$b->{dbh};
 $db->{RaiseError}=$raise;
 my $c=Mediabot::Channel->new({id=>1,db=>$b->{db},topic=>'old topic'});
 my $attempt=sub {
  my ($value,$expected,$cache)=@_;
  my $status;
  my $ok=$c->set_topic($value,\$status);
  my $label="topic $expected RaiseError=$raise";
  die "status $label" unless defined($status) && $status eq $expected;
  die "result $label" unless $ok == ($expected eq 'changed' || $expected eq 'unchanged' ? 1 : 0);
  die "cache $label" unless defined($c->get_topic) && $c->get_topic eq $cache;
  $out{topics}++;
 };
 $db->do("CREATE TRIGGER refused BEFORE UPDATE ON CHANNEL BEGIN SELECT RAISE(ABORT,'refused'); END")
     or die 'topic trigger';
 $attempt->('blocked','unconfirmed','old topic');
 $db->do('DROP TRIGGER refused');
 $db->do('CREATE TRIGGER ignored BEFORE UPDATE ON CHANNEL BEGIN SELECT RAISE(IGNORE); END')
     or die 'topic trigger';
 $attempt->('OLD TOPIC','unconfirmed','old topic');
 $c->{topic}='stale';
 $attempt->('old topic','unchanged','old topic');
 $db->do('DROP TRIGGER ignored');
 $attempt->('','changed','');
 my ($stored)=$db->selectrow_array('SELECT topic FROM CHANNEL WHERE id_channel=1');
 die 'empty topic not persisted' unless defined($stored) && $stored eq '';
 $db->do('DELETE FROM CHANNEL');
 $attempt->('gone','missing','');
 $db->do('DROP TABLE CHANNEL');
 $attempt->('unavailable','unconfirmed','');
 $db->disconnect;
}
# Model MariaDB's conversion probe, retaining real DBI reads and writes.
for my $raise (0,1) {
 my ($b,$dir)=fixture();
 my $db=$b->{dbh};
 $db->{RaiseError}=$raise;
 $db->sqlite_create_function('CONVERT_TZ',3,sub {return $_[0]});
 my $c=$b->{channels}{'#test'}=Mediabot::Channel->new({
     id=>1,name=>'#test',db=>$b->{db},timezone=>'UTC',logger=>$b->{logger}});
 my $ach=$b->{achievements}=bless {calls=>0},'MB1728::Achievements';
 my $ctx=bless {bot=>$b,args=>['timezone','Europe/Paris']},'MB1721::Ctx';
 local *Mediabot::ChannelCommands::logBot=sub {push @{$_[0]{audit}},[@_[3..$#_]]};
 my $invoke=sub {
  my ($notice,$cache,$stored,$calls,$audit)=@_;
  $b->{notices}=[]; $b->{audit}=[];
  Mediabot::ChannelCommands::channelSet_ctx($ctx);
  my $where="timezone $notice RaiseError=$raise";
  die "notice $where" unless @{$b->{notices}}==1 && $b->{notices}[0] =~ $notice;
  die "cache $where" unless $c->get_timezone eq $cache;
  my ($actual)=$db->selectrow_array('SELECT timezone FROM CHANNEL WHERE id_channel=1');
  die "storage $where" unless ($actual//'missing') eq $stored;
  die "reset $where" unless $ach->{calls}==$calls;
  die "audit $where" unless @{$b->{audit}}==$audit;
  $out{timezone}++;
 };
 $db->do("CREATE TRIGGER refused BEFORE UPDATE ON CHANNEL BEGIN SELECT RAISE(ABORT,'refused'); END");
 $invoke->(qr/^Could not confirm/,'UTC','UTC',0,0);
 $db->do('DROP TRIGGER refused');
 $db->do("UPDATE CHANNEL SET timezone='Europe/London'");
 $invoke->(qr/^Could not confirm/,'UTC','Europe/London',0,0);
 $db->do("UPDATE CHANNEL SET timezone='Europe/Paris'");
 $invoke->(qr/^No change needed/,'Europe/Paris','Europe/Paris',0,0);
 $ctx->{args}=['timezone','UTC'];
 $ach->{hook}=sub {die 'reset failed'};
 $invoke->(qr/rolled back/,'Europe/Paris','Europe/Paris',1,0);
 delete $ach->{hook};
 $invoke->(qr/^Set #TeSt timezone UTC/,'UTC','UTC',2,1);
 $ctx->{args}=['timezone','Europe/Paris'];
 $ach->{hook}=sub {
  $db->do("UPDATE CHANNEL SET timezone='Europe/London'");
  die 'concurrent change';
 };
 $invoke->(qr/Could not confirm timezone rollback/,'Europe/Paris','Europe/London',3,0);
 $db->do('DELETE FROM CHANNEL');
 $invoke->(qr/no longer exists/,'Europe/Paris','missing',3,0);
 $db->disconnect;
}
# An explicit destination uses its own connection owner after a disconnect.
{
 my ($b,$dir)=fixture();
 my $c=channel($b,'populate');
 my $ctx=bless {bot=>$b,args=>['#TEST','de-DE']},'MB1721::Ctx';
 my @audit;
 local *Mediabot::ChannelCommands::logBot=sub {push @audit,[@_[2..$#_]]};
 $b->{dbh}->disconnect;
 Mediabot::ChannelCommands::setTMDBLangChannel_ctx($ctx);
 my $db=$b->{db}{dbh};
 $out{tmdb}=[ $b->{db}{connects},$c->get_tmdb_lang,
     scalar $db->selectrow_array('SELECT tmdb_lang FROM CHANNEL WHERE id_channel=1'),@audit ];
 $db->disconnect;
}
# Exercise live publication, independently of the constructor's spelling.
{
 my ($b,$dir)=fixture();
 my $ctx=bless {bot=>$b,name=>'#NeW'},'MB918::Ctx';
 my $id=Mediabot::ChannelCommands::addChannel_ctx($ctx);
 my $channel=$b->{channels}{'#new'};
 $out{canonical}=[ [sort keys %{$b->{channels}}], $channel && $channel->get_name,
                  ($channel && defined($id) && $channel->get_id == $id) ? 1 : 0 ];
 $b->{dbh}->disconnect;
}
for my $raise (0,1) {
 for my $mode (qw(success duplicate missing read id ignored rejected commit outer join_error)) {
  my ($b,$dir)=fixture();
  $b->{dbh}->disconnect;
  my $dsn='dbi:SQLite:dbname='.$b->{db}{path};
  my $db=$b->{dbh}=$b->{db}{dbh}=DBI->connect($dsn,'','',
      {RootClass=>'MB1719::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
  my $peer=DBI->connect($dsn,'','',{RaiseError=>1,PrintError=>0});
  $db->{private_fault}=$mode;
  $db->do("INSERT INTO CHANNEL(name) VALUES('#new')") if $mode eq 'duplicate';
  $db->do('DELETE FROM USER') if $mode eq 'missing';
  if ($mode eq 'ignored' || $mode eq 'rejected') {
   my $action=$mode eq 'ignored'?'IGNORE':"ABORT,'grant refused'";
   $db->do("CREATE TRIGGER refuse BEFORE INSERT ON USER_CHANNEL BEGIN SELECT RAISE($action); END")
       or die 'grant trigger setup failed';
  }
  if ($mode eq 'outer') {
   $db->begin_work;
   $db->do("UPDATE CHANNEL SET topic='pending' WHERE id_channel=1");
  }
  my $linked=sub {scalar $peer->selectrow_array(q{
    SELECT COUNT(*) FROM CHANNEL c JOIN USER_CHANNEL u ON u.id_channel=c.id_channel
    WHERE c.name='#new' AND u.id_user=1 AND u.level=500})};
  my ($joins,$visible,$console,@audit)=(0,0,0);
  local *Mediabot::ChannelCommands::joinChannel=sub {
   $joins++;
   $visible=$db->{AutoCommit} && $b->{channels}{'#new'} && $linked->();
   die "JOIN refused\n" if $mode eq 'join_error';
   return 1;
  };
  local *Mediabot::ChannelCommands::noticeConsoleChan=sub {$console++};
  local *Mediabot::ChannelCommands::logBot=sub {push @audit,$_[3]};
  my $ctx=bless {bot=>$b},'MB918::Ctx';
  my $id=Mediabot::ChannelCommands::addChannel_ctx($ctx);
  my $saved=$mode eq 'success' || $mode eq 'join_error';
  my $label="$mode RaiseError=$raise";
  die "transaction ownership $label" unless !!$db->{AutoCommit} == ($mode ne 'outer');
  if ($mode eq 'outer') {
   die 'lost outer work' unless $db->selectrow_array('SELECT topic FROM CHANNEL WHERE id_channel=1') eq 'pending';
   $db->rollback;
  }
  die "channel count $label" unless $peer->selectrow_array("SELECT COUNT(*) FROM CHANNEL WHERE name='#new'")==($saved || $mode eq 'duplicate'?1:0);
  die "grant count $label" unless $linked->()==($saved?1:0);
  if ($saved) {
   die "publication order $label" unless $id==2 && $joins==1 && $visible && $console==1
       && $b->{timers}==1 && join(',',@audit) eq 'registerChannel,addchan';
   die "JOIN warning $label" unless !!grep(/JOIN/,@{$b->{notices}}) == ($mode eq 'join_error');
  } else {
   die "premature publication $label" if defined($id) || $joins || $console || @audit
       || $b->{timers} || $b->{channels}{'#new'} || grep(/added and linked/,@{$b->{notices}});
   die "missing failure notice $label" unless @{$b->{notices}};
  }
  $out{atomic}++;
  $peer->disconnect;
  $db->disconnect;
 }
}
my @setters=(['set_topic','new topic','topic'],['set_tmdb_lang','fr-FR','tmdb_lang'],['set_timezone','Europe/Paris','timezone'],['set_key','newkey','key'],['set_description','new description','description'],['set_chanmode','+stn-k','chanmode'],['set_auto_join',0,'auto_join']);
for my $factory(qw(populate lookup add)){
 my($b,$dir)=fixture();my$c=channel($b,$factory);die 'missing channel' unless$c;
 reconnect($b);
 my @ok=map {my($m,$v)=@$_;$c->$m($v)?1:0}@setters;
 my $row=$b->{dbh}->selectrow_hashref(q{SELECT topic,tmdb_lang,timezone,"key",description,chanmode,auto_join FROM CHANNEL WHERE id_channel=?},undef,$c->get_id);
 $out{writes}{$factory}={ok=>\@ok,row=>$row};
 $b->{dbh}->disconnect;
}
for my $factory(qw(populate lookup add)){
 for my $kind(qw(level info id)){
  my($b,$dir)=fixture();my$c=channel($b,$factory);reconnect($b);
  $out{reads}{$factory}{$kind}=$kind eq 'level' ? $c->get_user_level('Alice')
   : $kind eq 'info' ? $c->get_user_info('Alice') : $c->exists_in_db;
  $b->{dbh}->disconnect;
 }
 my($b,$dir)=fixture();my$c=channel($b,$factory);reconnect($b);
 my $before=$b->{dbh}->selectrow_array('SELECT COUNT(*) FROM CHANNEL');
 $c->{name}='#insert';delete$c->{id};
 my $id=$c->create_in_db;
 $out{creates}{$factory}={id=>$id,count=>$b->{dbh}->selectrow_array('SELECT COUNT(*) FROM CHANNEL')-$before};
 $b->{dbh}->disconnect;
}
# Reconnect initiated by the channel itself rather than by the bot first.
{
 my($b,$dir)=fixture();my$c=channel($b,'populate');$b->{dbh}->disconnect;
 $out{self_reconnect}={ok=>$c->set_topic('recovered')?1:0,connects=>$b->{db}{connects},topic=>scalar($b->{db}{dbh}->selectrow_array('SELECT topic FROM CHANNEL WHERE id_channel=1'))};
 $b->{db}{dbh}->disconnect;
}
# The owner being unavailable must clear an old object's handle and fail closed.
for my $factory(qw(populate lookup add)){
 my($b,$dir)=fixture();my$c=channel($b,$factory);$b->{dbh}->disconnect;$b->{db}{unavailable}=1;
 my @warnings;local$SIG{__WARN__}=sub {push @warnings,@_};
 my $ok=$c->set_topic('should not appear');
 my $level=$c->get_user_level('Alice');my$info=$c->get_user_info('Alice');
 my$id=$c->exists_in_db;$c->{name}='#unavailable';delete$c->{id};my$created=$c->create_in_db;
 $out{unavailable}{$factory}={ok=>$ok?1:0,level=>$level,info=>$info,id=>$id,created=>$created,cleared=>!defined($c->{dbh})?1:0,warnings=>\@warnings};
}
# Historical dbh-only objects keep working without any owner or reconnect policy.
{
 my($b,$dir)=fixture();my$c=Mediabot::Channel->new({id=>1,name=>'#test',dbh=>$b->{dbh},logger=>$b->{logger}});
 my@ok=map{my($m,$v)=@$_;$c->$m($v)?1:0}@setters;
 $out{legacy}={ok=>\@ok,level=>$c->get_user_level('Alice'),info=>$c->get_user_info('Alice'),id=>$c->exists_in_db};
 $b->{dbh}->disconnect;
}
print JSON::PP->new->canonical->utf8->encode(\%out);
MB918_NATIVE
    open my $native, '-|', $^X, '-I.', '-It/lib', '-e', $probe
        or die "start channel reconnect probe: $!";
    my $output = do { local $/; <$native> };
    close $native;
    $assert->is($? >> 8, 0, 'native channel reconnect probe completes');
    my $result = JSON::PP::decode_json($output);
    $assert->is($result->{creation_checks},20,'MB1730: publish only a verified channel ID after commit in both DBI error modes');
    $assert->is($result->{topics},12,'MB1729: topic changes require a confirmed value in both DBI error modes');
    $assert->is($result->{timezone},14,'MB1728: only confirmed timezone changes reset achievements and rollback preserves concurrent edits');
    $assert->is($result->{settings},68,'MB1721/MB1727: notices, cache, audit and key redaction follow confirmed settings');
    $assert->is($result->{atomic},20,'MB1719: account and channel grant commit before publication in both DBI error modes');
    my $json = JSON::PP->new->canonical;
    $assert->is($json->encode($result->{tmdb}),
        $json->encode([2,'de-DE','de-DE',['#TEST','tmdblangset','#TEST','de-DE']]),
        'MB1727: reconnect updates stored and cached language with one targeted audit');
    $assert->is($json->encode($result->{canonical}), $json->encode([['#new'],'#NeW',1]),
        'addchan publishes exactly one lowercase key and preserves channel name and ID');
    for my $factory (qw(populate lookup add)) {
        $assert->is($json->encode($result->{writes}{$factory}), $json->encode({
            ok => [(1) x 7], row => {
                topic => 'new topic', tmdb_lang => 'fr-FR', timezone => 'Europe/Paris',
                key => 'newkey', description => 'new description', chanmode => '+stn-k', auto_join => 0,
            },
        }), "$factory: seven channel setters follow the reconnected DBI handle");
    }
    $assert->is($json->encode($result->{reads}), $json->encode({
        map { $_ => {level => 450, info => {level => 450, automode => 'op', greet => 'hello'},
            id => $_ eq 'add' ? 2 : 1} } qw(populate lookup add)
    }), 'fresh cached objects recover user rights, user information and channel identity independently');
    $assert->is($json->encode($result->{creates}), $json->encode({
        map { $_ => {id => $_ eq 'add' ? 3 : 2, count => 1} } qw(populate lookup add)
    }), 'channel creation and insert identity use the reconnected handle');
    $assert->is($json->encode($result->{self_reconnect}),
        $json->encode({ok => 1, connects => 2, topic => 'recovered'}),
        'the channel can initiate the existing connection-owner recovery itself');
    $assert->is($json->encode($result->{unavailable}), $json->encode({
        map { $_ => {ok => 0, level => 0, info => {level => 0, automode => 'None', greet => 'None'},
            id => undef, created => undef, cleared => 1, warnings => []} } qw(populate lookup add)
    }), 'failed reconnect clears the stale handle and retains conservative returns');
    $assert->is($json->encode($result->{legacy}), $json->encode({
        ok => [(1) x 7], level => 450, info => {level => 450, automode => 'op', greet => 'hello'}, id => 1,
    }), 'historical dbh-only callers retain their native query and setter behavior');

};
