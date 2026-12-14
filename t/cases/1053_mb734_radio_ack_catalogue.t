use strict;
use warnings;
use JSON::PP qw(decode_json);
use File::Basename qw(dirname);
use Cwd qw(abs_path);
use Mediabot::Liquidsoap;

{
    package MB1691::Context;
    sub bot { $_[0]{bot} }
    sub nick { 'Operator' }
    sub message { undef }
    sub args { $_[0]{args} }
    sub require_level { $_[1] eq 'Master' && $_[0]{master} }

    package MB1691::Owner;
    sub ensure_connected { ++$_[0]{checks}; $_[0]{current} }

    package MB1691::Handle;
    sub prepare {
        my ($db,$sql)=@_;
        my $op = $sql =~ /^DELETE/ ? 'delete' : 'scan';
        ++$db->{$op};
        return undef if $db->{fault} eq "$op.prepare";
        return bless {db=>$db,op=>$op,pos=>0}, 'MB1691::Statement';
    }

    package MB1691::Statement;
    sub execute {
        my ($s,$id)=@_;
        my $db=$s->{db};
        if ($s->{op} eq 'delete') {
            push @{$db->{attempts}},$id;
            return 0 if $id==2 && $db->{fault} eq 'delete.false';
            die 'lost reply' if $id==2 && $db->{fault} eq 'delete.throw';
        }
        die 'execute' if $db->{fault} eq 'scan.throw';
        return $db->{fault} ne 'scan.execute';
    }
    sub fetchrow_hashref {
        my ($s)=@_;
        my $fault=$s->{db}{fault};
        die 'fetch' if $fault eq "throw.$s->{pos}";
        if ($fault eq "fetch.$s->{pos}") { $s->{err}=1; return }
        return if $fault eq 'empty' || $s->{pos}>=3;
        return {id_mp3=>++$s->{pos},folder=>'',filename=>'missing.mp3'};
    }
    sub rows { $_[0]{db}{fault} eq 'unknown' ? -1 : 1 }
    sub err { $_[0]{err} }
    sub finish { delete $_[0]{err}; ++$_[0]{db}{finished}; 1 }
}

sub check_cache_admin_1691 {
    my ($assert)=@_;
    require Mediabot::AdminCommands;
    no warnings qw(once redefine);
    my (@notices,@logs);
    local *Mediabot::AdminCommands::botNotice=sub {push @notices,[$_[1],$_[2]]};
    local *Mediabot::AdminCommands::logBot=sub {push @logs,$_[4]};
    my $run=sub {
        my ($mode,$fault)=@_;
        @notices=(); @logs=();
        my $db=bless {fault=>$fault,attempts=>[]},'MB1691::Handle';
        my $owner=bless {checks=>0,current=>$fault eq 'offline' ? undef : $db},'MB1691::Owner';
        my $stale=bless {fault=>''},'MB1691::Handle';
        my $ctx=bless {bot=>{db=>$owner,dbh=>$stale},master=>$fault ne 'denied',
            args=>$mode eq 'confirm' ? ['confirm'] : []},'MB1691::Context';
        if ($mode eq 'report') { Mediabot::AdminCommands::radioCache_ctx($ctx) }
        else { Mediabot::AdminCommands::radioCachePrune_ctx($ctx) }
        $assert->ok(!$stale->{scan} && $owner->{checks}==($fault eq 'denied'?0:1),
            "mb1691: $mode $fault respects access and connection ownership");
        return $db;
    };
    for my $mode (qw(report confirm)) {
        $run->($mode,'denied');
        for my $fault (qw(offline scan.prepare scan.execute scan.throw fetch.0 fetch.1 throw.0 throw.1)) {
            my $db=$run->($mode,$fault);
            $assert->ok(!$db->{delete} && !@logs && @notices==1 && $notices[0][0] eq 'Operator'
                && $notices[0][1] =~ /database (?:query failed|handle unavailable)/,
                "mb1691: $mode $fault rejects partial results privately");
        }
    }
    my $db=$run->('confirm','empty');
    $assert->ok(!$db->{delete} && $logs[0] eq 'none','mb1691: complete empty scan');
    $db=$run->('dry','ok');
    $assert->ok(!$db->{delete} && $logs[0] eq 'dry-run','mb1691: dry run cannot delete');
    $db=$run->('report','ok');
    $assert->like($notices[0][1],qr/DB rows=3, readable=0, missing=3/,'mb1691: complete report');
    $db=$run->('confirm','ok');
    $assert->ok(join(',',@{$db->{attempts}}) eq '1,2,3' && $logs[0] eq 'deleted'
        && $notices[0][1] =~ /deleted 3 /,'mb1691: confirmed deletions counted once');
    for my $fault (qw(delete.false delete.throw unknown)) {
        $db=$run->('confirm',$fault);
        my ($expected,$count)=$fault eq 'unknown' ? ('1',0) : ('1,2',1);
        $assert->ok(join(',',@{$db->{attempts}}) eq $expected && $logs[0] eq 'incomplete'
            && $notices[0][1] =~ /Confirmed deletions: $count\./,
            "mb1691: $fault stops without replay and reports only confirmed rows");
    }
}

return sub {
    my ($assert) = @_;
    check_cache_admin_1691($assert);
    for my $case (
        ["37\nEND\nBye!\nEND\n", 1, '37', 'request frame separated from quit'],
        ["0\r\nEND\r\n", 1, '0', 'CRLF and zero request id'],
        ["END\n", 1, '', 'empty queue is a complete reply'],
        ["ERROR: unknown queue\nEND\n", 0, 'ERROR: unknown queue', 'server error'],
        ["Unknown command\nEND\n", 0, 'Unknown command', 'legacy error'],
        ["No such command\nEND\n", 0, 'No such command', 'missing command'],
        ["Invalid command\nEND\n", 0, 'Invalid command', 'invalid command'],
        ["37\n", 0, 'incomplete Liquidsoap response', 'truncated acknowledgement'],
        ['', 0, 'incomplete Liquidsoap response', 'empty connection'],
        ["ENDING\n", 0, 'incomplete Liquidsoap response', 'terminator must be a line'],
        ["ERROR: failed\nEND\n37\nEND\n", 0, 'ERROR: failed', 'later success cannot mask failure'],
    ) {
        my ($ok,$body)=Mediabot::Liquidsoap::_decode_response($case->[0]);
        $assert->is($ok,$case->[1],"mb734: $case->[3] status");
        $assert->is($body,$case->[2],"mb734: $case->[3] body");
    }
    {
        no warnings 'redefine';
        my $reply;
        local *Mediabot::Liquidsoap::command = sub { (1,$reply) };
        my $liq=Mediabot::Liquidsoap->new;
        for my $case (['37',1],['0',1],['-1',0],['OK',0],['',0],['37 38',0],['37x',0]) {
            $reply=$case->[0];
            my($ok)=$liq->push('/fixture/track.mp3');
            $assert->is($ok,$case->[1],"mb734: push acknowledges only a request id ($reply)");
        }
    }
    my $probe=<<'PROBE';
BEGIN {
    $INC{'IO/Async/Timer/Countdown.pm'}=__FILE__;
    package IO::Async::Timer::Countdown; sub import {}
    $INC{'DBI.pm'}=__FILE__;
    package DBI; our $errstr=''; sub import {}
    $INC{'Mediabot/Helpers.pm'}=__FILE__;
    package Mediabot::Helpers;
    sub current_dbh { ++$_[0]{checks}; return $_[0]{current} }
    sub import {
        my ($class,@names)=@_; my $caller=caller;
        no strict 'refs';
        for my $name (@names) { *{"${caller}::$name"}=sub {}; }
    }
}
use strict; use warnings;
use File::Temp qw(tempdir);
use JSON::PP qw(encode_json);
use Mediabot::Radio::Request;
{
    package RadioFixture;
    our @ISA=('Mediabot::Radio::Request');
    sub _metadata_from_info_json { ('abcdefghijk','Artist','Track') }
    sub _logger {}
    sub _start_download { push @{$_[0]{events}},'download'; 1 }
    sub _say { push @{$_[0]{messages}},$_[2]; }
    sub _insert_mp3 {
        my($s)=@_;push @{$s->{events}},'catalogue';
        return $s->SUPER::_insert_mp3(@_[1..$#_]) if $s->{outcome} eq 'real';
        die "fixture SQL failure\n" if $s->{outcome} eq 'exception';
        return $s->{outcome} eq 'failure' ? undef : 7;
    }
    sub _liquidsoap_client { my($s)=@_;push @{$s->{events}},'client';bless {parent=>$s},'QueueFixture' }
    package QueueFixture;
    sub push { my($s)=@_;push @{$s->{parent}{events}},'push';return(1,'42'); }
    package ContextFixture;
    sub bot { {} } sub nick { 'guest' } sub message { undef } sub channel { '#test' }
}
my $dir=tempdir(CLEANUP=>1);
my $mp3="$dir/track.mp3";
open my $audio,'>',$mp3 or die $!;print {$audio} 'fixture';close $audio;
{
    package CatalogueDB;
    sub prepare {
        my ($db,$sql)=@_;
        my $kind=$sql =~ /CONCAT/ ? 'title'
            : $sql =~ /SELECT/ ? ($sql =~ /id_youtube/ ? 'youtube' : 'path')
            : $sql =~ /UPDATE/ ? 'update' : 'insert';
        push @{$db->{calls}},$kind;
        my $fault=$kind eq $db->{target} ? $db->{fault} : '';
        return undef if $fault eq 'prepare';
        die "prepare exception\n" if $fault eq 'prepare_die';
        return bless {db=>$db,kind=>$kind,fault=>$fault},'CatalogueStatement';
    }
    sub last_insert_id { 88 }
    package CatalogueStatement;
    sub execute {
        my ($s,@bind)=@_;
        die "execute exception\n" if $s->{fault} eq 'execute_die';
        return 0 if $s->{fault} eq 'execute';
        $s->{db}{updated}=$bind[-1] if $s->{kind} eq 'update';
        return 1;
    }
    sub fetchrow_hashref {
        my ($s)=@_;
        die "fetch exception\n" if $s->{fault} eq 'fetch_die';
        return if $s->{fetched}++;
        return unless $s->{fault} eq 'partial' || $s->{kind} eq $s->{db}{match};
        return {folder=>$s->{db}{dir},filename=>'track.mp3',artist=>'Artist',title=>'Track'};
    }
    sub fetchrow_array {
        my ($s)=@_;
        die "fetch exception\n" if $s->{fault} eq 'fetch_die';
        return (99) if $s->{fault} eq 'partial';
        return (17) if $s->{kind} eq $s->{db}{match};
        return ();
    }
    sub err { $_[0]{fault} =~ /^(?:fetch|partial)$/ }
    sub finish { $_[0]{fault}=''; 1 }
}
my @checks;
for my $key (qw(youtube path)) {
    for my $fault (qw(prepare prepare_die execute execute_die fetch fetch_die partial)) {
        my $db=bless {calls=>[],target=>$key,fault=>$fault,match=>''},'CatalogueDB';
        my $s=bless {bot=>{current=>$db},outcome=>'real',events=>[],messages=>[]},'RadioFixture';
        my ($ok,$reason)=$s->import_local_file(path=>$mp3);
        my $expected=$key eq 'youtube' ? 'youtube' : 'youtube,path';
        die "$key $fault import" unless !$ok && $reason eq 'MP3 database insert/update failed'
            && join(',',@{$db->{calls}}) eq $expected && $s->{bot}{checks}==1;
        $db->{calls}=[];$s->{events}=[];
        my $out="$dir/check.out";
        open my $f,'>',$out or die $!;print {$f} "$mp3\n";close $f;
        $s->_finish_download(ctx=>bless({},'ContextFixture'),query=>'fixture',id_user=>0,
            stdout=>$out,stderr=>"$dir/check.err",exitcode=>0,timedout=>0);
        die "$key $fault download" unless join(',',@{$db->{calls}}) eq $expected
            && join(',',@{$s->{events}}) eq 'catalogue' && $s->{messages}[-1] =~ /not been queued/
            && $s->{bot}{checks}==2 && -f $mp3;
        push @checks,"$key/$fault";
    }
}
for my $case (['youtube','youtube,update',17],['path','youtube,path,update',17],['','youtube,path,insert',88]) {
    my ($match,$calls,$id)=@$case;
    my $db=bless {calls=>[],target=>'',fault=>'',match=>$match},'CatalogueDB';
    my $s=bless {bot=>{current=>$db},outcome=>'real',events=>[]},'RadioFixture';
    my ($ok,$row)=$s->import_local_file(path=>$mp3);
    die "catalogue $calls" unless $ok && $row->{id_mp3}==$id
        && (!$match || $db->{updated}==$id) && join(',',@{$db->{calls}}) eq $calls
        && $s->{bot}{checks}==1;
    push @checks,$calls;
}
# Drive play itself with downloads enabled, replacing only the external effects.
my @play_checks;
my $play=sub {
    my ($target,$fault,$match,$query,$enabled)=@_;
    my $db=bless {calls=>[],target=>$target,fault=>$fault,match=>$match,dir=>$dir},'CatalogueDB';
    my $bot={current=>($fault eq 'offline' ? undef : $db),
        conf=>bless({'radio.RADIO_DOWNLOAD_ENABLED'=>$enabled},'ConfFixture')};
    my $s=bless {bot=>$bot,events=>[],messages=>[]},'RadioFixture';
    $s->play(ctx=>bless({},'ContextFixture'),query=>$query);
    die 'play connection count' unless $bot->{checks}==1;
    return (join(',',@{$db->{calls}}),join(',',@{$s->{events}}),$s->{messages}[0] // '');
};
for my $key (qw(youtube title)) {
    for my $fault (qw(prepare prepare_die execute execute_die fetch fetch_die partial)) {
        my ($calls,$events,$message)=$play->($key,$fault,'','abcdefghijk',1);
        die "play $key $fault" unless $calls eq ($key eq 'youtube' ? 'youtube' : 'youtube,title')
            && $events eq '' && $message =~ /cache unavailable/;
        push @play_checks,"$key/$fault";
    }
}
for my $case (
    ['offline','','abcdefghijk',1,'','',qr/cache unavailable/],
    ['','youtube','abcdefghijk',1,'youtube','client,push',qr/queued from local cache/],
    ['','title','abcdefghijk',1,'youtube,title','client,push',qr/queued from local cache/],
    ['','','abcdefghijk',1,'youtube,title','download',qr/^$/],
    ['','','some title',0,'title','',qr/Downloads are disabled/],
    ['','title','some title',1,'title','client,push',qr/queued from local cache/],
) {
    my ($fault,$match,$query,$enabled,$expected,$effects,$reply)=@$case;
    my ($calls,$events,$message)=$play->('',$fault,$match,$query,$enabled);
    die "play $query $match $fault" unless $calls eq $expected && $events eq $effects && $message =~ $reply;
    push @play_checks,$expected;
}
my @result;
for my $outcome(qw(failure exception success)) {
    my $out="$dir/$outcome.out";my $err="$dir/$outcome.err";
    open my $fh,'>',$out or die $!;print {$fh} "$mp3\n";close $fh;
    open $fh,'>',$err or die $!;close $fh;
    my $s=bless {bot=>{},outcome=>$outcome,events=>[],messages=>[]},'RadioFixture';
    $s->_finish_download(ctx=>bless({},'ContextFixture'),query=>'fixture',id_user=>0,
                         stdout=>$out,stderr=>$err,exitcode=>0,timedout=>0);
    push @result,{events=>$s->{events},messages=>$s->{messages},file_kept=>(-f $mp3?1:0)};
}
{
    package ConfFixture;
    sub get { return $_[0]{$_[1]}; }
}
my $incoming=tempdir(CLEANUP=>1);
my $shared=bless {bot=>{conf=>bless({
    'radio.RADIO_DOWNLOAD_GROUP_READ'=>1,
    'radio.YOUTUBEDL_INCOMING'=>$incoming,
},'ConfFixture')},events=>[],messages=>[],outcome=>'success'},'RadioFixture';
my $file="$incoming/audio.mp3";
open my $f,'>',$file or die $!;print {$f} 'fixture';close $f;chmod 0600,$file;
my @permissions;
push @permissions,0+$shared->_prepare_download_permissions($file);
push @permissions,(stat($file))[2] & 0777;
my $link="$incoming/link.mp3";symlink $file,$link or die $!;
chmod 0600,$file;
push @permissions,0+$shared->_prepare_download_permissions($link);
push @permissions,(stat($file))[2] & 0777;
unlink $link;
my $hard="$incoming/hard.mp3";link $file,$hard or die $!;
push @permissions,0+$shared->_prepare_download_permissions($hard);
unlink $hard;
push @permissions,0+$shared->_prepare_download_permissions($mp3);
mkdir "$incoming/nested" or die $!;
my $nested="$incoming/nested/audio.mp3";
open $f,'>',$nested or die $!;close $f;
push @permissions,0+$shared->_prepare_download_permissions($nested);
my $off=bless {bot=>{}},'RadioFixture';
push @permissions,0+$off->_prepare_download_permissions($file);
push @permissions,(stat($file))[2] & 0777;
# A permissions refusal must stop before either the catalogue or the queue.
my $out="$dir/permissions.out";open $f,'>',$out or die $!;print {$f} "$mp3\n";close $f;
my $err="$dir/permissions.err";open $f,'>',$err or die $!;close $f;
$shared->_finish_download(ctx=>bless({},'ContextFixture'),query=>'fixture',id_user=>0,
                         stdout=>$out,stderr=>$err,exitcode=>0,timedout=>0);
print encode_json({play=>\@play_checks,checks=>\@checks,catalogue=>\@result,permissions=>\@permissions,
    blocked_events=>$shared->{events},blocked_messages=>$shared->{messages}});
PROBE
    open my $fh,'-|',$^X,'-I.','-e',$probe or die $!;
    local $/;my $raw=<$fh>//'';close $fh;
    $assert->is($? >> 8,0,'mb734: isolated catalogue failure scenarios execute');
    my $decoded=eval { decode_json($raw) } || {};
    $assert->is(scalar @{$decoded->{checks} || []},17,'mb1683: both lookup keys reject faults and preserve update/insert priority');
    $assert->is(scalar @{$decoded->{play} || []},20,'mb1692: only confirmed cache misses permit downloads');
    my $result=$decoded->{catalogue} || [];
    $assert->is(scalar(@$result),3,'mb734: failure, exception and success exercised');
    for my $i (0,1) {
        my $r=$result->[$i] || {};
        $assert->is(join(',',@{$r->{events}||[]}), 'catalogue', 'mb734: failed catalogue never contacts Liquidsoap');
        $assert->like(join(' ',@{$r->{messages}||[]}),qr/has not been queued/,'mb734: failed catalogue reported honestly');
        $assert->is($r->{file_kept},1,'mb734: downloaded file retained for recovery');
    }
    my $success=$result->[2] || {};
    $assert->is(join(',',@{$success->{events}||[]}), 'catalogue,client,push','mb734: successful catalogue precedes queue');
    $assert->like(join(' ',@{$success->{messages}||[]}),qr/downloaded, cached and queued/,'mb734: successful request remains available');
    my @expected=(1,0640,0,0600,0,0,0,1,0600);
    my @labels=('regular shared MP3 accepted','new shared MP3 is 0640',
        'symlink refused','symlink target untouched','hardlink refused',
        'outside incoming refused','nested path refused','default-off accepted',
        'default-off leaves permissions unchanged');
    for my $i (0..$#expected) {
        $assert->is(($decoded->{permissions}||[])->[$i],$expected[$i],"mb734: $labels[$i]");
    }
    $assert->is(scalar(@{$decoded->{blocked_events}||[]}),0,
        'mb734: failed sharing check contacts neither catalogue nor Liquidsoap');
    $assert->like(join(' ',@{$decoded->{blocked_messages}||[]}),qr/storage permissions.*not been queued/,
        'mb734: failed sharing check reported honestly');

    # MB916: real UTF-8 sidecar files must reach the existing metadata reader
    # and download completion path without being decoded twice.
    my $metadata_probe=<<'MB916_METADATA_PROBE';
use strict;
use warnings;
use utf8;
use File::Temp qw(tempdir);
use JSON::PP ();
use Mediabot::Radio::Request;
{
    package MB916Metadata;
    our @ISA=('Mediabot::Radio::Request');
    sub _logger {push @{$_[0]{logs}},[$_[1],$_[2]]}
    sub _insert_mp3 {my ($s,%row)=@_;push @{$s->{events}},'catalogue';$s->{row}=\%row;return 7}
    sub _liquidsoap_client {my ($s)=@_;push @{$s->{events}},'client';bless {parent=>$s},'MB916Queue'}
    sub _say {push @{$_[0]{messages}},$_[2]}
    package MB916Queue;
    sub push {push @{$_[0]{parent}{events}},'push';$_[0]{parent}{queued}=$_[1];return (1,'0')}
    package MB916Context;
    sub message {undef} sub channel {'#test'}
}
sub same916 {JSON::PP->new->canonical->encode($_[0]) eq JSON::PP->new->canonical->encode($_[1])}
sub bytes916 {my ($p)=@_;open my $f,'<:raw',$p or die $!;local $/;return <$f>}
sub write916 {my ($p,$v)=@_;open my $f,'>:raw',$p or die $!;print {$f} $v or die $!;close $f or die $!}
my $dir=tempdir(CLEANUP=>1);my $path="$dir/track.mp3";my $info="$dir/track.info.json";
my @rows;
for my $case (
    ['latin1','Björk','Déjà vu'],
    ['bmp','東京','世界の音楽'],
    ['emoji','Artist 🦉','Title 🎵'],
    ['combining',"Cafe\x{301}",'Été 東京 🦉'],
) {
    my ($name,$artist,$title)=@$case;
    my $raw=JSON::PP->new->utf8->canonical->encode({id=>'abcdefghijk',artist=>" $artist ",title=>" $title "});
    write916($info,$raw);my $r=bless {logs=>[]},'MB916Metadata';my (@values,@warnings);
    {local $SIG{__WARN__}=sub {push @warnings,@_};@values=$r->_metadata_from_info_json($path);}
    push @rows,{case=>$name,ok=>same916(\@values,['abcdefghijk',$artist,$title]) && !@warnings && !@{$r->{logs}} && bytes916($info) eq $raw ? 1:0};
}
my $nominal=1;
for my $v (
    [{id=>'abcdefghijk',artist=>' Artist ',title=>' Track '},['abcdefghijk','Artist','Track']],
    [{id=>'abcdefghijk',creator=>' Créateur 🦉 ',title=>' Titre 東京 '},['abcdefghijk','Créateur 🦉','Titre 東京']],
    [{uploader=>'Uploader',channel=>'Channel'},['','Uploader','']],
    [{channel=>'Channel'},['','Channel','']],
    [{artist=>'',creator=>'Creator',title=>''},['','Unknown','']],
    [{id=>0,artist=>'0',title=>'0'},[0,'0','0']],
    [{},['','Unknown','']],
) {
    # ASCII escapes remain a valid historical serialization of Unicode fields.
    write916($info,JSON::PP->new->ascii->canonical->encode($v->[0]));
    my $r=bless {logs=>[]},'MB916Metadata';my (@values,@warnings);
    {local $SIG{__WARN__}=sub {push @warnings,@_};@values=$r->_metadata_from_info_json($path);}
    $nominal &&=same916(\@values,$v->[1]) && !@warnings && !@{$r->{logs}};
}
push @rows,{case=>'nominal',ok=>$nominal?1:0};
my $rejected=1;
for my $raw ('{bad','[]','null','true','0',"{\"title\":\"\xff\"}",undef) {
    defined($raw) ? write916($info,$raw) : unlink($info);
    my $r=bless {logs=>[]},'MB916Metadata';my (@values,@warnings);
    {local $SIG{__WARN__}=sub {push @warnings,@_};@values=$r->_metadata_from_info_json($path);}
    $rejected &&=same916(\@values,['','Unknown','']) && !@warnings
        && @{$r->{logs}}==(defined($raw)?1:0) && (!defined($raw) || bytes916($info) eq $raw);
}
push @rows,{case=>'invalid_documents',ok=>$rejected?1:0};
my $doc={id=>'abcdefghijk',artist=>'Björk 🦉',title=>'東京 — Déjà vu'};
my $raw=JSON::PP->new->utf8->canonical->encode($doc);write916($info,$raw);write916($path,'MP3 fixture');
my $out="$dir/stdout";my $err="$dir/stderr";write916($out,"$path\n");write916($err,'');
my $r=bless {bot=>{},logs=>[],events=>[],messages=>[]},'MB916Metadata';my @warnings;
{
    no warnings 'redefine';
    local *Mediabot::Radio::Request::logBot=sub {push @{$r->{events}},'log'};
    local $SIG{__WARN__}=sub {push @warnings,@_};
    $r->_finish_download(ctx=>bless({},'MB916Context'),query=>'fixture',id_user=>4,
        stdout=>$out,stderr=>$err,exitcode=>0,timedout=>0);
}
my $row=$r->{row} || {};
my $pipeline=!@warnings && !@{$r->{logs}} && same916([@$row{qw(id_youtube artist title)}],[@$doc{qw(id artist title)}])
    && same916($r->{events},[qw(catalogue client push log)]) && $r->{queued} eq $path
    && same916($r->{messages},['Radio: downloaded, cached and queued: '.$doc->{artist}.' - '.$doc->{title}])
    && bytes916($path) eq 'MP3 fixture' && bytes916($info) eq $raw && !-e $out && !-e $err;
push @rows,{case=>'download_pipeline',ok=>$pipeline?1:0};
print JSON::PP->new->canonical->encode({rows=>\@rows});
MB916_METADATA_PROBE
    my $root=dirname(dirname(abs_path($INC{'Mediabot/Liquidsoap.pm'})));
    open my $metadata_run,'-|',$^X,'-I'.$root,'-e',$metadata_probe or die $!;
    my $metadata_raw=do {local $/;<$metadata_run> // ''};
    close $metadata_run;my $metadata_status=$?;
    my $metadata=eval {decode_json($metadata_raw)};
    my %metadata_rows=ref($metadata) eq 'HASH' && ref($metadata->{rows}) eq 'ARRAY'
        ? map {($_->{case}=>$_->{ok})} @{$metadata->{rows}} : ();
    for my $name (qw(latin1 bmp emoji combining nominal invalid_documents download_pipeline)) {
        $assert->ok($metadata_status==0 && $metadata_rows{$name},
            "mb916: $name keeps sidecar metadata and completion outcomes correct");
    }
};
