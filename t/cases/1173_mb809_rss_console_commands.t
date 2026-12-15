use strict;
use warnings;
use File::Temp qw(tempdir);
use Mediabot::Mediabot;
use Mediabot::RSS::Commands;
use Mediabot::RSS::Repository ();
use DBI ();
use Mediabot::RSS::Pacing;
use Mediabot::Context;
use MockBot;
use MockUser;
{
    package MB1722::DBI;
    our @ISA=('DBI');
    package MB1722::DBI::db;
    our @ISA=('DBI::db');
    sub prepare {
        my ($db,$sql,@args)=@_;
        if ($sql =~ /UPDATE RSS_FEED SET/) {
            $db->{private_writes}++;
            my $hook=delete $db->{private_before_update};
            $hook->() if $hook;
        }
        if ($sql =~ /DELETE FROM RSS_FEED/) {
            my $hook=delete $db->{private_before_delete};
            $hook->() if $hook;
        }
        return $db->SUPER::prepare($sql,@args);
    }
    package MB1722::DBI::st;
    our @ISA=('DBI::st');
    sub fetchrow_hashref {
        my $sth=shift;
        my $row=$sth->SUPER::fetchrow_hashref(@_);
        $sth->set_err(1722,'interrupted verification')
            if $sth->{Database}{private_interrupt} && $sth->{Statement} =~ /AND rf.id_rss_feed = /;
        return $row;
    }
    package MB809::Owner;
    sub ensure_connected { return $_[0]{current} }

    package MB809::Channel;
    sub get_id {$_[0]{id}}
}
{
    package MB809::CommandRepo;
    sub add_feed {my ($s,%args)=@_;push @{$s->{add}},\%args;1}
    sub list_feeds {push @{$_[0]{list}},$_[1];[]}
    sub get_feed {push @{$_[0]{get}},[$_[1],$_[2]];return {label=>$_[2],channel=>$_[1],url=>'https://example.org/rss',enabled=>1,poll_interval=>1800,announce_limit=>1}}
    sub update_feed_setting {push @{$_[0]{set}},[@_[1..$#_]];1}
    sub delete_feed {push @{$_[0]{del}},[$_[1],$_[2]];1}
    sub exclusion_rules {
        my ($self, $id) = @_;
        return undef unless $self->{migrated};
        return $self->{rules}{$id} // [];
    }
    sub add_exclusion {
        my ($self, $id, $pattern) = @_;
        return {status => 'unavailable'} unless $self->{migrated};
        push @{$self->{rules}{$id}}, {id_rss_exclusion => 7, pattern => $pattern};
        return {status => 'added', id => 7};
    }
    sub delete_exclusion {
        my ($self, $channel, $id) = @_;
        return 0 unless $id == 7 && delete $self->{rules}{$channel};
        return 1;
    }
}
$INC{'MB1722/DBI.pm'}=__FILE__;
return sub {
    my ($a)=@_;
    my $dir=tempdir(CLEANUP=>1);
    my $p=Mediabot::RSS::Pacing->new(path=>"$dir/pacing.json",now=>sub{1000000});
    my $repo=bless {},'MB809::CommandRepo';
    my $user=MockUser->new(auth=>1,level=>'User');
    my $bot=MockBot->new(mock_user=>$user);
    $bot->{channels}{'#35+ans'}=bless {id=>35},'MB809::Channel';
    $bot->{channels}{'#console'}=bless {id=>1},'MB809::Channel';
    my (@acl,@notices);my $permission=1;
    no warnings 'redefine';
    {
        my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'reader',channel=>'#console',command=>'rss',args=>[]);
        local $bot->{dbh}=bless {},'MB809::Stale';
        local $bot->{db}=bless {},'MB809::Owner';
        my $old=eval { Mediabot::RSS::Commands::_repo($ctx) };
        $a->ok(!$old && $@ =~ /RSS database unavailable/,'RSS commands reject stale handles during outages');
        $bot->{db}{current}=bless {},'MB809::Fresh';
        my $fresh=Mediabot::RSS::Commands::_repo($ctx);
        $a->is(ref($fresh->dbh),'MB809::Fresh','RSS commands use the replacement connection');
    }
    local *Mediabot::RSS::Commands::_repo=sub{$repo};
    local *Mediabot::RSS::Commands::_pacing=sub{$p};
    local *Mediabot::RSS::Commands::checkUserChannelLevel=sub {push @acl,[$_[2],$_[4]];return $permission};
    local *Mediabot::RSS::Commands::logBot=sub{1};
    local *Mediabot::RSS::Commands::botNotice=sub{push @notices,$_[2];1};
    local *Mediabot::CommandAsync::run_ctx_async=sub{$_[3]->()};
    local *Mediabot::RSS::Fetcher::fetch_feed_once=sub{return {ok=>1,status=>200,feed=>{title=>'LeMonde',format=>'RSS',items=>[{title=>'Article',url=>'https://example.org/article'}]}}};
    my %handlers=Mediabot::_builtin_public_command_handlers();
    my $ctx=Mediabot::Context->new(bot=>$bot,nick=>'Teuk',channel=>'#console',command=>'rss',args=>[]);
    my $run=sub{$ctx->{args}=[@_];$handlers{rss}->($ctx)};
    $run->('#35+ans','limit','gap=180','daily=3');
    $a->is($acl[-1][0],'#35+ans','mb809: console limit checks rights on destination channel');
    $a->is($acl[-1][1],400,'mb809: destination level is 400');
    $a->is($p->status('#35+ans')->{gap},180,'mb809: new console form stores channel gap');
    $a->is($p->status('#35+ans')->{daily},3,'mb809: new console form stores rolling quota');
    $a->is($bot->{replies}[-1]{type},'notice','mb809: limit confirmation is private');
    $a->is($bot->{replies}[-1]{to},'Teuk','mb809: no control response advertised on destination');
    $run->('#35+ans','add','Le','Monde','https://example.org/rss','interval=30','max=1');
    $a->is($repo->{add}[-1]{id_channel},35,'mb809: new add targets requested registered channel');
    $a->is($repo->{add}[-1]{label},'Le Monde','mb809: multiword feed label still supported');
    $a->is($repo->{add}[-1]{poll_interval},1800,'mb809: polling remains independent of delivery gap');
    $a->is($repo->{add}[-1]{announce_limit},1,'mb809: feed max is parsed normally');
    $a->is($bot->{replies}[-1]{to},'#console','mb809: add acknowledgement stays in issuing console');
    $run->('add','#35+ans','Legacy','https://example.org/legacy');
    $a->is($repo->{add}[-1]{id_channel},35,'mb809: legacy subcommand-first form preserved');
    $a->is($repo->{add}[-1]{announce_limit},5,'mb809: existing add defaults preserved');
    $run->('#35+ans','list');
    $a->is($repo->{list}[-1],'#35+ans','mb809: console list queries destination');
    $run->('#35+ans','info','Le','Monde');
    $a->is($repo->{get}[-1][0],'#35+ans','mb809: console info targets destination');
    $a->like(join(' ',@notices),qr/gap=180.*daily=3/,'mb809: info includes channel delivery limits');
    $run->('#35+ans','set','Le','Monde','enabled','off');
    $a->is(join('|',@{$repo->{set}[-1]}),'#35+ans|Le Monde|enabled|off','mb809: console set keeps target and full label');
    $run->('#35+ans','del','Le','Monde');
    $a->is(join('|',@{$repo->{del}[-1]}),'#35+ans|Le Monde','mb809: console delete normalized');
    $run->('#35+ans','exclude','list');
    $a->like($bot->{replies}[-1]{text}, qr/require migration/,
        'unmigrated channel gets an explicit migration hint');
    $repo->{migrated} = 1;
    $run->('#35+ans','exclude','add','Grand','Theft','Auto');
    $a->is(join('|', @{$acl[-1]}), '#35+ans|400', 'exclusion rights are checked on the destination');
    $a->is($repo->{rules}{35}[0]{pattern}, 'Grand Theft Auto', 'regexp captures the rest of the command');
    $a->is(join('|', @{$bot->{replies}[-1]}{qw(type to)}), 'notice|Teuk', 'rule confirmation stays private');
    $run->('exclude','#35+ans','list');
    $a->like($bot->{replies}[-1]{text}, qr/#7 Grand Theft Auto/, 'list shows the rule and its stable ID');
    $run->('#35+ans','exclude','add','(');
    $a->like($bot->{replies}[-1]{text}, qr/Invalid RSS regexp/, 'invalid pattern is rejected before storage');
    $a->is(scalar @{$repo->{rules}{35}}, 1, 'invalid regexp leaves previous rules intact');
    $run->('#35+ans','exclude','del','7');
    $a->ok(!exists $repo->{rules}{35}, 'delete uses the requested rule ID and destination');
    $permission=0;
    $run->('#35+ans','exclude','add','denied');
    $a->ok(!exists $repo->{rules}{35}, 'unauthorized caller does not write exclusion rules');
    $run->('#35+ans','limit','gap=60','daily=5');
    $a->is($p->status('#35+ans')->{gap},180,'mb809: console rights cannot bypass destination denial');
    my $adds=@{$repo->{add}};
    $run->('#35+ans','add','Denied','https://example.org/denied');
    $a->is(scalar @{$repo->{add}},$adds,'mb809: unauthorized add never touches DB');
    $permission=1;
    for my $args (['gap=1'],['daily=25'],['gap=180','gap=60'],['whatever=4']) {
        $run->('#35+ans','limit',@$args);
    }
    $a->is($p->status('#35+ans')->{gap},180,'mb809: malformed or duplicate limits preserve current policy');
    $run->('#35+ans','add','#console','Hidden','https://example.org/hidden');
    $a->is(scalar @{$repo->{add}},$adds,'mb809: two destination channels are rejected');
    # Exercise the real repository through the console dispatcher. A second
    # connection can replace the feed after lookup and before execution.
    for my $raise (0,1) {
        my $dsn="dbi:SQLite:dbname=$dir/settings-$raise.sqlite";
        my $db=DBI->connect($dsn,'','',{RootClass=>'MB1722::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1});
        my $peer=DBI->connect($dsn,'','',{RaiseError=>1,PrintError=>0});
        $db->do('CREATE TABLE CHANNEL(id_channel INTEGER PRIMARY KEY,name TEXT UNIQUE)');
        $db->do("INSERT INTO CHANNEL VALUES (35,'#35+ans'),(1,'#console')");
        $db->do('CREATE TABLE RSS_FEED(id_rss_feed INTEGER PRIMARY KEY,id_channel INTEGER,label TEXT,
            poll_interval INTEGER,announce_limit INTEGER,enabled INTEGER,UNIQUE(id_channel,label))');
        $db->do("INSERT INTO RSS_FEED VALUES(7,35,'Le Monde',300,1,1),(8,1,'Le Monde',300,1,1)");
        my $real=Mediabot::RSS::Repository->new(dbh=>$db);
        local *Mediabot::RSS::Commands::_repo=sub {$real};
        my @audit;
        local *Mediabot::RSS::Commands::logBot=sub {push @audit,[@_[2..$#_]]};
        my $set=sub {
            my ($key,$value,$pattern,$changed)=@_;
            @notices=(); @audit=(); $bot->reset_replies;
            $run->('#35+ans','set','Le','Monde',$key,$value);
            my @lines=(@notices,map {$_->{text}} @{$bot->{replies}});
            my $name="$key $value RaiseError=$raise";
            $a->is(scalar @lines,1,"$name one response");
            $a->like($lines[0] // '',$pattern,"$name outcome");
            $a->is(scalar @audit,$changed,"$name change audit");
        };
        $set->('interval',4,qr/between 5 and 1440/,0);
        $set->('interval',15,qr/every 15 min/,1);
        $set->('interval',15,qr/already has/,0);
        $set->('max',3,qr/3 articles/,1);
        $set->('max',3,qr/already has/,0);
        $set->('enabled','off',qr/enabled: off/,1);
        $set->('enabled','no',qr/already has/,0);
        my $state=sub {join('|',$peer->selectrow_array(
            'SELECT poll_interval,announce_limit,enabled FROM RSS_FEED WHERE id_rss_feed=?',undef,$_[0]))};
        $a->is($state->(7),'900|3|0','interval stored in seconds, max and disabled flag confirmed');
        $a->is($state->(8),'300|1|1','same label on console channel untouched');
        $db->{private_interrupt}=1;
        $set->('enabled',0,qr/database error/,0);
        delete $db->{private_interrupt};
        for my $action ('IGNORE',"ABORT,'write refused'") {
            $db->do("CREATE TRIGGER refused BEFORE UPDATE ON RSS_FEED BEGIN SELECT RAISE($action); END")
                or die 'RSS trigger setup failed';
            $set->('max',6,qr/database error/,0);
            $db->do('DROP TRIGGER refused');
        }
        $set->('max',6,qr/6 articles/,1);
        $db->{private_before_update}=sub {
            $peer->do('DELETE FROM RSS_FEED WHERE id_rss_feed=7');
            $peer->do("INSERT INTO RSS_FEED VALUES(9,35,'Le Monde',900,6,1)");
        };
        my $before=$db->{private_writes};
        $set->('enabled','yes',qr/not found/,0);
        $a->is($db->{private_writes}-$before,1,'no retry against replacement feed');
        $a->is($state->(9),'900|6|1','replacement cannot confirm the original write');

        for my $column (qw(url url_hash created_by created_by_nick)) {
            $db->do("ALTER TABLE RSS_FEED ADD COLUMN $column TEXT") or die 'RSS fixture column';
        }
        $db->do('CREATE UNIQUE INDEX rss_url ON RSS_FEED(id_channel,url_hash)') or die 'RSS fixture index';
        my $change=sub {
            my ($pattern,$changed,@args)=@_;
            @notices=(); @audit=(); $bot->reset_replies;
            $run->('#35+ans',@args);
            my @lines=(@notices,map {$_->{text}} @{$bot->{replies}});
            my $name="MB1726 @args RaiseError=$raise";
            $a->is(scalar @lines,1,"$name one response");
            $a->like($lines[0] // '',$pattern,"$name outcome");
            $a->is(scalar @audit,$changed,"$name audit");
        };
        my $url='https://example.org/daily';
        my @add=('add','Daily','News',$url);
        my @del=('del','Daily','News');
        $peer->do("UPDATE CHANNEL SET name='#other' WHERE id_channel=35");
        $change->(qr/database error/,0,@add);
        $peer->do("UPDATE CHANNEL SET name='#35+ans' WHERE id_channel=35");
        $db->do('CREATE TRIGGER skip_add BEFORE INSERT ON RSS_FEED BEGIN SELECT RAISE(IGNORE); END')
            or die 'RSS insert trigger';
        $change->(qr/database error/,0,@add);
        $db->do('DROP TRIGGER skip_add');
        $change->(qr/added on/,1,@add);
        $change->(qr/already exists/,0,'add','Daily','News','https://example.org/other');
        $change->(qr/already exists/,0,'add','Other',$url);
        $db->do('CREATE TRIGGER skip_del BEFORE DELETE ON RSS_FEED BEGIN SELECT RAISE(IGNORE); END')
            or die 'RSS delete trigger';
        $change->(qr/database error/,0,@del);
        $db->do('DROP TRIGGER skip_del');
        $db->{private_before_delete}=sub {
            $peer->do('UPDATE RSS_FEED SET id_channel=1 WHERE url=?',undef,$url);
        };
        $change->(qr/not found/,0,@del);
        $a->is(scalar $peer->selectrow_array('SELECT id_channel FROM RSS_FEED WHERE url=?',undef,$url),
            1,'moved feed survives deletion on original channel');
        $peer->do('UPDATE RSS_FEED SET id_channel=35 WHERE url=?',undef,$url);
        $db->{private_before_delete}=sub {
            $peer->do("UPDATE RSS_FEED SET label='Renamed' WHERE url=?",undef,$url);
        };
        $change->(qr/not found/,0,@del);
        $change->(qr/removed from/,1,'del','Renamed');
        $change->(qr/not found/,0,'del','Renamed');
        $peer->disconnect;
        $db->disconnect;
    }
    $ctx->{channel}='#35+ans';$bot->reset_replies;
    $run->('show','Le','Monde');
    $a->is($bot->{replies}[-1]{type},'notice','mb809: manual show on protected salon is private');
    $run->('probe','https://example.org/rss');
    $a->is($bot->{replies}[-1]{type},'notice','mb809: manual probe cannot flood protected salon');
    $a->ok(!grep({$_->{type} eq 'privmsg'} @{$bot->{replies}}),'mb809: manual protected previews produce no public news');
    $user->{auth}=0;my $gap=$p->status('#35+ans')->{gap};
    $run->('limit','gap=60');
    $a->is($p->status('#35+ans')->{gap},$gap,'mb809: unauthenticated user cannot change limits');
};
