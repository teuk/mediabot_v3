# t/cases/902_mb693_rss_repository_polling.t
use strict;
use warnings;
use utf8;
BEGIN { use FindBin qw($Bin); unshift @INC, "$Bin/../lib", "$Bin/../.."; }

use Mediabot::RSS qw(parse_feed_document);
use Mediabot::RSS::Exclusions qw(compile_exclusion MAX_RULES);
use Mediabot::RSS::Fetcher;
use Mediabot::RSS::Repository;
use Mediabot::RSS::Poller;
use Mediabot::RSS::Runtime;
use MB881OutputFixture;
use File::Temp qw(tempdir);
use IO::Async::Loop;
use DBI;
use DBD::SQLite::Constants qw(SQLITE_SELECT SQLITE_DENY SQLITE_OK);
use JSON::PP;
use POSIX ();
use Time::Local ();

# Native DBI queries and cursors. Adapt MySQL syntax and functions to SQLite;
# the driver/authorizer and DBI set_err inject errors at the actual boundaries.
{
    package MB1080::DBI;
    our @ISA=('DBI');
    package MB1080::DBI::db;
    our @ISA=('DBI::db');
    sub do {
        my ($db, $sql, @args) = @_;
        return -1 if $db->{private_unknown_delete} && $sql =~ /DELETE FROM RSS_EXCLUSION/;
        return $db->SUPER::do($sql, @args);
    }
    sub begin_work {
        my $db=shift;
        my $hook=delete $db->{private_before_purge};
        $hook->() if $hook;
        return $db->SUPER::begin_work(@_);
    }
    sub commit {
        my $db=shift;
        return $db->set_err(1735,'private commit refusal') if $db->{private_refuse_commit};
        return $db->SUPER::commit(@_);
    }
    sub prepare {
        my ($db,$sql,@rest)=@_;
        if ($sql =~ /\bSELECT id_rss_exclusion, pattern FROM RSS_EXCLUSION\b/) {
            return $db->set_err(1142, 'fixture permission denied', '42000')
                if $db->{private_exclusion_denied};
            return $db->set_err(1054, 'fixture column absent', '42S22')
                if $db->{private_exclusion_bad_schema};
            # Model the production driver's missing-table SQLSTATE. SQLite
            # uses a generic syntax/error state for absent tables.
            return $db->set_err(1146, 'fixture table absent', '42S02')
                unless $db->{private_exclusion_schema};
        }
        $sql =~ s/\s+FOR UPDATE\s*\z//;
        $sql =~ s/\bSECOND\b/'SECOND'/g;
        if ($sql =~ s/\bINSERT IGNORE INTO RSS_ITEM\b/INSERT OR IGNORE INTO RSS_ITEM/) {
            # SQLite does not coerce the bound announcement flag to a number.
            $sql =~ s/\bIF\(\? = 1,/IIF(CAST(? AS INTEGER) = 1,/;
        }
        $sql =~ s/\bWHERE\b/WHERE mb1080_gate() AND/i
            if $sql =~ /^\s*SELECT/ && ($db->{private_fault}//'') eq 'execute';
        my $sth=$db->SUPER::prepare($sql,@rest);
        if ($sth && $db->{private_probe}) {
            $sth->{private_read}=$sql =~ /^\s*SELECT/ ? 1:0;
            push @{$db->{private_statements}},$sth;
        }
        return $sth;
    }
    package MB1080::DBI::st;
    our @ISA=('DBI::st');
    sub execute {
        my ($sth,@bind)=@_;
        $sth->{private_binds}=\@bind;
        return $sth->SUPER::execute(@bind);
    }
    sub _failed_fetch {
        my ($sth)=@_;return 0 unless $sth->{private_read};
        my $fault=$sth->{Database}{private_fault}//'';
        my $n=++$sth->{private_fetches};
        return ($fault eq 'fetch_empty' && $n==1) || ($fault eq 'fetch_partial' && $n==2);
    }
    sub fetchrow_hashref {
        my $sth=shift;
        return $sth->set_err(1,'private cursor diagnostic') if $sth->_failed_fetch;
        return $sth->SUPER::fetchrow_hashref(@_);
    }
    sub fetchrow_array {
        my $sth=shift;
        if ($sth->_failed_fetch) {$sth->set_err(1,'private cursor diagnostic');return}
        return $sth->SUPER::fetchrow_array(@_);
    }
    sub finish {
        my $sth=shift;++$sth->{private_finished};
        my $rv=$sth->SUPER::finish(@_);
        $sth->set_err(undef,undef); # cleanup must not erase the already decided status
        die "private cleanup diagnostic\n"
            if $sth->{private_read} && $sth->{Database}{private_cleanup_throw};
        return $rv;
    }
}

{
    package MB1441::Pacing;
    sub status { return {active => ${$_[0]{active}}} }
}

my $json902=JSON::PP->new->canonical;
sub _fixture1080 {
    my ($raise)=@_;
    my $db=DBI->connect('dbi:SQLite:dbname=:memory:','','',
        {RaiseError=>$raise,PrintError=>0,RootClass=>'MB1080::DBI'});
    my $epoch=sub {
        return undef unless defined $_[0];
        my @d=$_[0]=~/^(\d+)-(\d+)-(\d+) (\d+):(\d+):(\d+)$/;
        return Time::Local::timegm($d[5],$d[4],$d[3],$d[2],$d[1]-1,$d[0]);
    };
    $db->sqlite_create_function('NOW',0,sub {'2026-11-03 12:00:00'});
    $db->sqlite_create_function('GREATEST',2,sub {$_[0]>$_[1]?$_[0]:$_[1]});
    $db->sqlite_create_function('TIMESTAMPADD',3,sub {
        return undef unless defined $_[2];
        return POSIX::strftime('%Y-%m-%d %H:%M:%S',gmtime($epoch->($_[2])+$_[1]));
    });
    $db->sqlite_create_function('TIMESTAMPDIFF',3,sub {
        return undef unless defined($_[1]) && defined($_[2]);
        return $epoch->($_[2])-$epoch->($_[1]);
    });
    $db->sqlite_create_function('mb1080_gate',0,sub {die "private execute diagnostic\n"});
    $db->do('CREATE TABLE CHANNEL (id_channel INTEGER PRIMARY KEY,name TEXT)');
    $db->do(q{CREATE TABLE RSS_FEED (id_rss_feed INTEGER PRIMARY KEY,id_channel INTEGER,
        label TEXT,url TEXT,url_hash TEXT,enabled INTEGER,poll_interval INTEGER,
        announce_limit INTEGER,etag TEXT,last_modified TEXT,last_poll_at TEXT,
        last_success_at TEXT,last_error_at TEXT,last_error TEXT,created_by INTEGER,
        created_by_nick TEXT,created_at TEXT,updated_at TEXT)});
    $db->do(q{CREATE TABLE RSS_ITEM (id_rss_item INTEGER PRIMARY KEY,id_rss_feed INTEGER,
        item_key TEXT,title TEXT,url TEXT,published_raw TEXT,seen_at TEXT,announced_at TEXT)});
    $db->do(q{INSERT INTO CHANNEL VALUES (1,'#one'),(2,'#two')});
    $db->do(q{INSERT INTO RSS_FEED (id_rss_feed,id_channel,label,url,enabled,poll_interval,announce_limit,last_poll_at,last_success_at)
        VALUES (1,1,'Alpha','https://one.example/rss',1,600,3,'2026-11-03 11:00:00','old'),
               (2,1,'Bravo','https://two.example/rss',1,600,3,'2026-11-03 11:59:00','old'),
               (3,2,'Charlie','https://three.example/rss',0,600,3,NULL,'old'),
               (4,2,'Delta','https://four.example/rss',1,600,3,NULL,NULL)});
    $db->do(q{INSERT INTO RSS_ITEM (id_rss_item,id_rss_feed,title,url,announced_at)
        VALUES (1,1,'Old one','https://one.example/1',NULL),
               (2,1,'Old two','https://one.example/2',NULL),
               (3,1,'Latest','https://one.example/3',NULL),
               (4,2,'Other feed','https://two.example/4',NULL),
               (5,1,'Acknowledged','https://one.example/5','old')});
    $db->{private_statements}=[];
    return (Mediabot::RSS::Repository->new(dbh=>$db),$db);
}
my @reads1080=(
    ['channel lookup',sub {$_[0]->channel_id('#one')}],
    ['list',sub {$_[0]->list_feeds('#one')}],
    ['get',sub {$_[0]->get_feed('#one','Alpha')}],
    ['due-feed',sub {$_[0]->list_due_feeds(1)}],
    ['enabled lookup',sub {$_[0]->is_feed_enabled(1)}],
    ['pending',sub {$_[0]->pending_items(1,2)}],
    ['delivery-keys',sub {$_[0]->paced_delivery_keys('#one',[1,2])}],
    ['latest-pending',sub {$_[0]->paced_pending_items(1)}],
);
sub _invoke1080 {
    my ($repo,$db,$call,$fault,$cleanup)=@_;
    $db->{private_fault}=$fault//'';$db->{private_cleanup_throw}=$cleanup//0;
    $db->{private_probe}=1;
    $db->sqlite_set_authorizer(sub {$_[0]==SQLITE_SELECT?SQLITE_DENY:SQLITE_OK})
        if ($fault//'') eq 'prepare';
    my $value=eval {$call->($repo)};my $error=$@;
    $db->sqlite_set_authorizer(undef);
    $db->{private_probe}=0;$db->{private_fault}='';$db->{private_cleanup_throw}=0;
    return ($value,$error);
}
sub _pending1080 {
    my ($db)=@_;
    return join(',',map {$_->[0]} @{$db->selectall_arrayref(
        'SELECT id_rss_item FROM RSS_ITEM WHERE id_rss_feed=1 AND announced_at IS NULL ORDER BY 1')});
}
sub _clean1080 {
    my ($db)=@_;
    my $ok=!grep {!$_->{private_finished} || $_->{Active}} @{$db->{private_statements}};
    $db->{private_statements}=[];$db->disconnect;
    return $ok;
}

{
    package FakeTiny902;
    sub get {
        my ($self, $url, $args) = @_;
        $self->{url} = $url;
        $self->{args} = $args;
        return { success=>1, status=>200, headers=>{}, content=>'<rss><channel><title>x</title></channel></rss>' };
    }
}

sub _slurp902 {
    my ($p)=@_; open my $fh,'<',$p or die $!; local $/; return <$fh>;
}

{
    package MB1111::DB;
    sub ensure_connected { $_[0]{parent_handle} }
    sub connect_isolated_handle { return (undef, 'private connection detail') }

    package MB1111::InlineWorker;
    sub start {
        my ($class,%job)=@_;
        $job{on_done}->({ok=>1,value=>$job{child}->()});
        return bless {}, $class;
    }
}
sub _runtime1111 {
    my ($db)=@_;
    return Mediabot::RSS::Runtime->new(
        bot=>{_start_time=>1, db=>bless({parent_handle=>$db},'MB1111::DB')},
        loop=>bless({},'MB1111::Loop'), pacing=>bless({},'Pacing1080'),
        worker_class=>'MB1111::InlineWorker', max_workers=>1,
    );
}
sub _failure_state1111 {
    my ($db)=@_;
    return $db->selectrow_arrayref(q{
        SELECT last_poll_at,last_error_at,last_error,last_success_at,etag,last_modified
          FROM RSS_FEED WHERE id_rss_feed=1});
}
sub _seed_validators1111 {
    my ($db)=@_;
    $db->do(q{UPDATE RSS_FEED SET etag='saved',last_modified='prior' WHERE id_rss_feed=1});
}

return sub {
    my ($assert) = @_;
    require MB907RSSTimerFixture;
    no warnings qw(once redefine);
    # The inline worker models a fresh connection after the first one failed.
    local *Mediabot::RSS::Runtime::_child_poll_error = sub {
        my ($self,$id,$stamp,$text)=@_;
        my $repo=Mediabot::RSS::Repository->new(dbh=>$self->{bot}{db}{parent_handle});
        die 'write failed' unless $repo->record_discovered_error($id,$stamp,$text);
        return {id=>$id};
    };
    local *Mediabot::RSS::Runtime::_launch_delivery = \&MB907RSSTimerFixture::inline_delivery;
    local *Mediabot::RSS::Runtime::_launch_ack = \&MB907RSSTimerFixture::inline_ack;
    use warnings qw(once redefine);

    my %seen;
    my $rss = '<rss><channel><title>x</title><item><title>A</title><link>https://example.org/a</link><guid>a</guid></item></channel></rss>';
    my $res = Mediabot::RSS::Fetcher::fetch_feed_once(
        'https://feed.example/rss',
        resolver => sub { ['93.184.216.34'] },
        requester => sub {
            my ($url,%opts)=@_; %seen=%opts;
            return { success=>1,status=>200,headers=>{ etag=>'"abc"','last-modified'=>'Sat, 23 Aug 2026 09:00:00 GMT' },content=>$rss };
        },
        etag => '"old"', last_modified => 'Fri, 22 Aug 2026 09:00:00 GMT',
    );
    $assert->is($json902->encode([$res->{ok}?1:0,$seen{request_headers},$res->{etag},$res->{last_modified}]),
        $json902->encode([1,{'If-None-Match'=>'"old"','If-Modified-Since'=>'Fri, 22 Aug 2026 09:00:00 GMT'},
            '"abc"','Sat, 23 Aug 2026 09:00:00 GMT']),
        'mb693-902: parsed conditional 200 forwards both old validators and returns both new validators');

    my $nm = Mediabot::RSS::Fetcher::fetch_feed_once(
        'https://feed.example/rss',
        resolver => sub { ['93.184.216.34'] },
        requester => sub { return { success=>0,status=>304,headers=>{etag=>'"abc"'},content=>'' } },
        etag => '"abc"',
    );
    $assert->ok($nm->{ok} && $nm->{not_modified},
        'mb693-902: HTTP 304 succeeds without trying to parse an empty body');

    for my $mode (qw(unpaced paced)) {
        my ($repo, $db) = _fixture1080(1);
        my $pacing = $mode eq 'paced' ? bless({}, 'Pacing1080') : undef;
        my $body = parse_feed_document(q{
            <rss><channel><title>News</title>
                <item><guid>a</guid><title>Missing link</title></item>
                <item><guid>b</guid><title>Ready</title><link>https://example.org/b</link></item>
                <item><guid>c</guid><title>Overflow</title><link>https://example.org/c</link></item>
            </channel></rss>
        });
        my $poller = Mediabot::RSS::Poller->new(repo => $repo, pacing => $pacing,
            fetcher => sub { {ok => 1, feed => $body} });
        my $feed = $repo->get_feed('#two', 'Delta');
        $feed->{last_success_at} = 'old';
        $feed->{announce_limit} = 1;
        my $result = $poller->poll_feed($feed);
        my $stored = $db->selectall_arrayref(q{
            SELECT title, CASE WHEN announced_at IS NULL THEN 0 ELSE 1 END
              FROM RSS_ITEM WHERE id_rss_feed = 4 ORDER BY id_rss_item
        });
        $assert->is($json902->encode([$result->{ok}, [map { $_->{title} } @{$result->{pending}}], $stored]),
            $json902->encode([1, ['Ready'], [['Missing link',1],['Ready',0],['Overflow',1]]]),
            "$mode poll keeps linkless articles for deduplication without consuming the only announcement");

        $db->do('UPDATE RSS_ITEM SET url = NULL WHERE id_rss_item = 1');
        $db->do(q{UPDATE RSS_ITEM SET url = '' WHERE id_rss_item = 3});
        $poller = Mediabot::RSS::Poller->new(repo => $repo, pacing => $pacing,
            fetcher => sub { {ok => 1, not_modified => 1} });
        $feed = $repo->get_feed('#one', 'Alpha');
        $feed->{announce_limit} = 1;
        my ($alpha) = grep { $_->{label} eq 'Alpha' } @{$repo->list_feeds('#one')};
        $result = $poller->poll_feed($feed);
        $assert->is($json902->encode([0+$feed->{pending_count}, 0+$alpha->{pending_count},
            [map { $_->{title} } @{$result->{pending}}]]),
            $json902->encode([1, 1, ['Old two']]),
            "$mode 304 returns the usable pending article despite legacy NULL and empty URLs");
    }

    {
        my ($repo, $db) = _fixture1080(1);
        my @responses = (
            {success => 0, status => 304, headers => {etag => '"no-body"' }},
            {success => 1, status => 200, headers => {etag => '"first-body"' }, content => $rss},
            {success => 0, status => 304, headers => {}},
        );
        my @requests;
        my $poller = Mediabot::RSS::Poller->new(
            repo => $repo,
            fetcher => sub {
                my ($url, %opts) = @_;
                return Mediabot::RSS::Fetcher::fetch_feed_once($url, %opts,
                    resolver => sub { ['93.184.216.34'] },
                    requester => sub {
                        my ($url, %request) = @_;
                        push @requests, $request{request_headers};
                        return shift @responses;
                    },
                );
            },
        );
        my $first = $poller->poll_feed($repo->get_feed('#two', 'Delta'));
        my $failed = $repo->get_feed('#two', 'Delta');
        $assert->is($json902->encode([
            $first->{ok}, $first->{error}, $first->{error_recorded},
            (exists $first->{pending} ? 1 : 0),
            @$failed{qw(last_poll_at last_success_at last_error etag item_count)},
        ]), $json902->encode([
            0, 'unexpected_not_modified', 1, 0,
            '2026-11-03 12:00:00', undef, 'unexpected_not_modified', undef, 0,
        ]), 'MB1388: an initial 304 records an error without establishing a baseline');

        my $retry = $poller->poll_feed($failed);
        my $ready = $repo->get_feed('#two', 'Delta');
        $assert->is($json902->encode([
            $retry->{ok}, $retry->{baseline}, $retry->{inserted}, $retry->{pending},
            @$ready{qw(last_success_at last_error etag item_count pending_count)},
        ]), $json902->encode([
            1, 1, 1, [], '2026-11-03 12:00:00', undef, '"first-body"', 1, 0,
        ]), 'MB1388: the first complete feed body establishes a silent baseline');

        my $steady = $poller->poll_feed($ready);
        $assert->ok($steady->{ok} && $steady->{not_modified},
            'MB1388: established feed accepts a conditional 304');
        $assert->is($json902->encode(\@requests),
            $json902->encode([{}, {}, {'If-None-Match' => '"first-body"'}]),
            'MB1388: only an accepted body supplies a conditional validator');
        _clean1080($db);
    }

    {
        my ($repo, $db) = _fixture1080(1);
        my $pattern = '\b(?:GTA[\s-]*(?:6|VI)|Grand Theft Auto[\s-]*(?:6|VI))\b';
        $assert->ok(!defined $repo->exclusion_rules(1), 'legacy schema has no exclusion configuration');
        $assert->is($repo->add_exclusion(1, $pattern)->{status}, 'unavailable',
            'adding a rule on the old schema requires migration');
        $assert->ok($db->{AutoCommit}, 'missing optional table leaves the connection reusable');
        $db->{private_exclusion_denied} = 1;
        my $legacy_poll = Mediabot::RSS::Poller->new(repo => $repo,
            fetcher => sub { {ok => 1, not_modified => 1} });
        $assert->ok($legacy_poll->poll_feed($repo->get_feed('#one', 'Alpha'))->{ok},
            'table-level grants on a legacy database still allow RSS polling');
        $assert->is($repo->add_exclusion(1, $pattern)->{status}, 'unavailable',
            'managing rules requires access to the optional table');
        $db->{private_exclusion_denied} = 0;
        $db->do(q{CREATE TABLE RSS_EXCLUSION (
            id_rss_exclusion INTEGER PRIMARY KEY AUTOINCREMENT, id_channel INTEGER NOT NULL, pattern TEXT NOT NULL
        )});
        $db->{private_exclusion_schema} = 1;
        $db->do('DELETE FROM RSS_ITEM');
        $db->do('CREATE UNIQUE INDEX rss_item_fixture_key ON RSS_ITEM(id_rss_feed,item_key)');

        my $rule = $repo->add_exclusion(1, $pattern);
        $assert->is($rule->{status}, 'added', 'rule becomes available after online migration');
        $assert->is($repo->add_exclusion(1, $pattern)->{id}, $rule->{id}, 'duplicate rule keeps its original ID');
        # MB1768: an ignored INSERT leaves SQLite's previous insert ID intact.
        for my $raise (0, 1) {
            local $db->{RaiseError} = $raise;
            for my $op (qw(INSERT DELETE)) {
                $db->do("CREATE TRIGGER refused BEFORE $op ON RSS_EXCLUSION BEGIN SELECT RAISE(IGNORE); END")
                    or die 'RSS exclusion trigger';
                my $ok = eval {
                    $op eq 'INSERT' ? $repo->add_exclusion(1, 'ignored')
                                    : $repo->delete_exclusion(1, $rule->{id});
                    1;
                };
                $assert->ok(!$ok && $db->{AutoCommit}, "ignored $op rejected and handle released ($raise)");
                $db->do('DROP TRIGGER refused') or die 'drop exclusion trigger';
            }
            $db->{private_unknown_delete} = 1;
            my $unknown = eval { $repo->delete_exclusion(1, $rule->{id}); 1 };
            delete $db->{private_unknown_delete};
            $assert->ok(!$unknown, "unknown exclusion delete count rejected ($raise)");
            $db->begin_work or die 'begin exclusion test';
            my $added = eval { $repo->add_exclusion(1, 'nested'); 1 };
            my $removed = eval { $repo->delete_exclusion(1, $rule->{id}); 1 };
            my $rules = $repo->exclusion_rules(1);
            $assert->ok(!$added && !$removed && !$db->{AutoCommit}
                && @$rules == 1 && $rules->[0]{id_rss_exclusion} == $rule->{id},
                "exclusion writes preserve caller transaction and rule ($raise)");
            $db->rollback or die 'rollback exclusion test';
        }
        $assert->is($repo->delete_exclusion(2, $rule->{id}), 0, 'another channel cannot remove the rule by ID');
        $assert->is(scalar @{$repo->exclusion_rules(2)}, 0, 'other channel has independent rules');
        $assert->ok(compile_exclusion('Été') && !compile_exclusion('(')
            && !compile_exclusion('é' x 101) && !compile_exclusion("line\nbreak"),
            'regexp validation checks syntax, UTF-8 size and controls');

        my $items = [
            {item_key => '1' x 64, title => 'Gta-VI: sortie', url => 'https://example.org/one'},
            {item_key => '2' x 64, title => 'Another headline', url => 'https://example.org/gta6/review'},
            {item_key => '3' x 64, title => 'GTA 60 museum', url => 'https://example.org/three'},
        ];
        my $response = {ok => 1, feed => {items => $items}};
        my $paced = 0;
        my $pacing = bless { active => \$paced }, 'MB1441::Pacing';
        my $poller = Mediabot::RSS::Poller->new(repo => $repo, pacing => $pacing,
            fetcher => sub { $response });
        for my $active (0, 1) {
            $paced = $active;
            $db->do('DELETE FROM RSS_ITEM');
            my $feed = $repo->get_feed('#one', 'Alpha');
            $feed->{announce_limit} = 1;
            my $polled = $poller->poll_feed($feed);
            $assert->is($json902->encode([
                $polled->{ok}, [map { $_->{title} } @{$polled->{pending} // []}],
                $db->selectall_arrayref(
                    'SELECT substr(item_key,1,1), announced_at IS NOT NULL FROM RSS_ITEM ORDER BY item_key'),
            ]), $json902->encode([1, ['GTA 60 museum'], [['1',1],['2',1],['3',0]]]),
                "paced=$active: title and original URL matches are stored silently before the announcement limit");
            my $next = $poller->poll_feed($feed);
            $assert->is($next->{inserted}, 0, "paced=$active: excluded articles still deduplicate");

            # The newest pending article was prepared before this channel had rules.
            $db->do('DELETE FROM RSS_ITEM WHERE id_rss_feed = 1');
            for my $item ($active ? reverse(@$items) : @$items) {
                $repo->insert_item(1, $item, announced => 0);
            }
            $response = {ok => 1, status => 304, not_modified => 1};
            my $retry = $poller->poll_feed($feed);
            $assert->is($json902->encode([$retry->{ok},
                [map { $_->{title} } @{$retry->{pending} // []}],
                $db->selectrow_array('SELECT COUNT(*) FROM RSS_ITEM WHERE announced_at IS NOT NULL'),
            ]), $json902->encode([1, ['GTA 60 museum'], 2]),
                "paced=$active: 304 filters stale pending rows before choosing a candidate");
            $response = {ok => 1, feed => {items => $items}};
        }
        my $unfiltered = $repo->get_feed('#two', 'Charlie');
        $paced = 0;
        my $other = $poller->poll_feed($unfiltered);
        $assert->is($other->{pending}[0]{title}, $items->[0]{title},
            'the same article remains eligible on another channel');
        $db->{private_exclusion_bad_schema} = 1;
        my $broken = $poller->poll_feed($unfiltered);
        $assert->is($broken->{error}, 'exclusion_policy', 'a malformed exclusion table does not bypass filtering');
        $db->{private_exclusion_bad_schema} = 0;
        $assert->is($repo->delete_exclusion(1, $rule->{id}), 1, 'delete removes the rule in its channel');
        $assert->is(scalar @{$repo->exclusion_rules(1)}, 0, 'list confirms removal');
        $repo->add_exclusion(1, "rule $_") for 1 .. MAX_RULES;
        $assert->is($repo->add_exclusion(1, 'another')->{status}, 'full', 'per-channel quota holds');
        _clean1080($db);
    }

    my $tiny = bless {}, 'FakeTiny902';
    {
        no warnings qw(redefine once);
        local *HTTP::Tiny::new = sub { return $tiny };
        Mediabot::RSS::Fetcher::_default_requester(
            'https://feed.example/rss',
            validated_addresses => ['93.184.216.34'],
            request_headers => {
                'If-None-Match' => '"wire"',
                'If-Modified-Since' => 'Sat, 23 Aug 2026 09:00:00 GMT',
                'Host' => 'forbidden.example',
            },
        );
    }
    $assert->is($json902->encode([$tiny->{args}{headers}{'If-None-Match'},
            $tiny->{args}{headers}{'If-Modified-Since'},exists($tiny->{args}{headers}{Host})?1:0]),
        $json902->encode(['"wire"','Sat, 23 Aug 2026 09:00:00 GMT',0]),
        'mb693-902: native requester emits both conditional headers and rejects injected Host');

    my $repo = _slurp902('Mediabot/RSS/Repository.pm');
    $assert->ok($repo =~ /sub insert_item .*?INSERT IGNORE INTO RSS_ITEM/s
        && $repo =~ /announced_at\)\s*VALUES \(\?, \?, \?, \?, \?, IF\(\? = 1, NOW\(\), NULL\)\)/s
        && $repo =~ /sub mark_announced .*?SET announced_at = NOW\(\)/s
        && $repo =~ /sub _record_poll_success .*?last_success_at = NOW\(\).*?\$validators/s
        && $repo =~ /sub record_poll_error .*?last_error_at = NOW\(\).*?last_error = \?/s,
        'mb693-902: dedup, baseline suppression, acknowledgement, success validators and isolated errors retain their write contracts');

    {
        my ($r,$db)=_fixture1080(1);$db->{private_probe}=1;
        my $list=$r->list_feeds('#one');my $get=$r->get_feed('#one','Alpha');
        my $due=$r->list_due_feeds(1000);my $pending=$r->pending_items(1,0);
        my @observed=($r->channel_id('#one'),$r->channel_id('#missing'),
            [map {[$_->{label},0+$_->{item_count},0+$_->{pending_count},0+$_->{next_poll_in}]} @$list],
            [$get->{id_rss_feed},$get->{channel},$get->{label}],$r->get_feed('#one','Missing'),
            [map {$_->{id_rss_feed}} @$due],$r->is_feed_enabled(1),$r->is_feed_enabled(3),
            $r->is_feed_enabled(99),[map {$_->{id_rss_item}} @$pending]);
        # Returned hash mutations cannot alter subsequent database reads.
        $get->{label}='mutated';$list->[0]{label}='mutated';
        push @observed,$r->get_feed('#one','Alpha')->{label};
        my $latest=$r->paced_pending_items(1);
        $db->{private_probe}=0;
        push @observed,[map {$_->{id_rss_item}} @$latest],_pending1080($db);
        push @observed,_clean1080($db)?1:0;
        $assert->is($json902->encode(\@observed),$json902->encode(
            [1,undef,[['Alpha',4,3,0],['Bravo',1,1,540]],[1,'#one','Alpha'],undef,
             [4,1],1,0,0,[1],'Alpha',[3],'3',1]),
            'MB1080: native reads preserve channel scope, counts, empty values, due order, limits, detached rows and paced suppression');
    }
    for my $phase (['prepare','execute'],['fetch_empty','fetch_partial']) {
        my @bad;
        for my $raise (0,1) {for my $fault (@$phase) {for my $read (@reads1080) {
            my ($r,$db)=_fixture1080($raise);
            my ($value,$error)=_invoke1080($r,$db,$read->[1],$fault);
            my $stage=$fault=~/^fetch/ ? 'fetch':$fault;
            my $unchanged=_pending1080($db) eq '1,2,3';
            my $clean=_clean1080($db);
            push @bad,[$raise,$fault,$read->[0],$error,defined($value)?1:0,$unchanged?1:0,$clean?1:0]
                unless !defined($value) && $error eq "RSS $read->[0] $stage failed\n" && $unchanged && $clean;
        }}}
        $assert->is($json902->encode(\@bad),'[]',
            'MB1080: every native read rejects '.join('/',@$phase).' in both DBI error modes before publishing rows or discarding paced candidates');
    }
    {
        my @bad;
        for my $raise (0,1) {for my $fault ('','fetch_partial') {for my $read (@reads1080) {
            my ($r,$db)=_fixture1080($raise);
            my ($value,$error)=_invoke1080($r,$db,$read->[1],$fault,1);
            my $expected=$fault eq '' ? defined($value) && $error eq ''
                : !defined($value) && $error eq "RSS $read->[0] fetch failed\n";
            my $clean=_clean1080($db);
            push @bad,[$raise,$fault,$read->[0],$error] unless $expected && $clean;
        }}}
        $assert->is($json902->encode(\@bad),'[]',
            'MB1080: native finish followed by an exception cannot change a successful or failed read decision');
    }
    {
        my @observed;
        for my $paced (0,1) {
            my ($r,$db)=_fixture1080(0);
            my $pacing=$paced ? bless({},'Pacing1080'):undef;
            my $poller=Mediabot::RSS::Poller->new(repo=>$r,pacing=>$pacing,
                fetcher=>sub {{ok=>1,not_modified=>1}});
            my $feed={id_rss_feed=>1,url=>'https://one.example/rss',channel=>'#one',announce_limit=>3,last_success_at=>'old'};
            my $failed;_invoke1080($r,$db,sub {$failed=$poller->poll_feed($feed)},'fetch_partial');
            push @observed,[$failed->{ok}?1:0,$failed->{error},exists($failed->{pending})?1:0,_pending1080($db)];
            my $retry=$poller->poll_feed($feed);
            push @observed,[$retry->{ok}?1:0,[map {$_->{id_rss_item}} @{$retry->{pending}}],_pending1080($db)];
            _clean1080($db);
        }
        $assert->is($json902->encode(\@observed),$json902->encode(
            [[0,'repository_error',0,'1,2,3'],[1,[1,2,3],'1,2,3'],
             [0,'repository_error',0,'1,2,3'],[1,[3],'3']]),
            'MB1080: real poller reports failed reads without pending output or paced data loss, then recovers on the next poll');
    }
    {
        my ($r,$db)=_fixture1080(1);
        _seed_validators1111($db);
        $db->do('UPDATE RSS_FEED SET enabled=0 WHERE id_rss_feed=4');
        my $runtime=_runtime1111($db);
        {
            local $runtime->{bot}{dbh}=$db;
            local $runtime->{bot}{db}{parent_handle}=undef;
            $assert->ok(!defined($runtime->_parent_dbh) && !$runtime->tick && !$runtime->inflight_count,
                'MB1654 no RSS dispatch through a previous parent connection while the owner is down');
        }
        # Supply due rows only for the poll failure scenario. The preceding
        # discovery used the real isolated connection path and failed.
        no warnings 'redefine';
        local *Mediabot::RSS::Runtime::_child_due = sub { $r->list_due_feeds(20) };
        my $started=$runtime->tick;
        my $retry=$runtime->tick;
        my $failed=_failure_state1111($db);
        $db->sqlite_create_function('NOW',0,sub {'2026-11-03 12:10:00'});
        my @due=map {$_->{id_rss_feed}} @{$r->list_due_feeds(20)};
        $assert->is($json902->encode([$started,$retry,$runtime->inflight_count,$runtime->queued_count,$failed,\@due]),
            $json902->encode([1,0,0,0,['2026-11-03 12:00:00','2026-11-03 12:00:00',
                'RSS poll failed (isolated_db)','old','saved','prior'],[2,1]]),
            'MB1111: child DB failure is recorded by the fallback worker, waits the feed interval and preserves the accepted body');
    }
    {
        my @observed;
        for my $fail_write (0,1) {
            my ($r,$db)=_fixture1080(1);
            _seed_validators1111($db);
            $db->do('CREATE TABLE poll_errors (note TEXT)');
            $db->do(q{CREATE TRIGGER count_errors AFTER UPDATE OF last_error ON RSS_FEED
                BEGIN INSERT INTO poll_errors VALUES (NEW.last_error); END});
            if ($fail_write) {
                $db->do(q{CREATE TRIGGER refuse_error BEFORE UPDATE OF last_error ON RSS_FEED
                    BEGIN SELECT RAISE(ABORT,'private writer detail'); END});
            }
            my $feed=$r->get_feed('#one','Alpha');
            my $p=Mediabot::RSS::Poller->new(repo=>$r,
                fetcher=>sub {{ok=>0,error=>'http_status',detail=>'503'}});
            my $result=$p->poll_feed($feed);
            $db->do('DROP TRIGGER refuse_error') if $fail_write;
            my $runtime=_runtime1111($db);
            my $handled=$runtime->_worker_done($feed,{ok=>1,value=>$result});
            push @observed,[$handled,$runtime->queued_count,
                $db->selectcol_arrayref('SELECT note FROM poll_errors'),_failure_state1111($db)];
        }
        my @expected;
        for my $note ('http_status: 503','RSS poll failed (http_status)') {
            push @expected,[0,0,[$note],['2026-11-03 12:00:00','2026-11-03 12:00:00',
                $note,'old','saved','prior']];
        }
        $assert->is($json902->encode(\@observed),$json902->encode(\@expected),
            'MB1111: record a fetch failure once, retry a refused child write and keep driver details out of the fallback');
    }

    for my $raise (0,1) {
        my ($r,$db)=_fixture1080($raise);
        my $label="MB1739 RaiseError=$raise";
        $db->do("UPDATE RSS_ITEM SET item_key=? WHERE id_rss_item=3",undef,'a'x64);
        $db->do("UPDATE RSS_ITEM SET item_key=? WHERE id_rss_item=4",undef,'b'x64);
        $db->{private_probe}=1;
        my $keys=$r->paced_delivery_keys('#one',[1,2,2,3]);
        $db->{private_probe}=0;
        $assert->is($json902->encode($keys),$json902->encode({2=>'b'x64}),"$label incomplete purge withheld");
        $assert->is(scalar @{$db->{private_statements}},1,"$label one statement for multiple feeds");
        $assert->ok($db->{private_statements}[0]{private_read} && !$db->{private_statements}[0]{Active},
            "$label parent uses a closed read cursor");
        $assert->is(_pending1080($db),'1,2,3',"$label parent never purges the backlog");
        $r->paced_pending_items(1);
        $db->do('UPDATE RSS_FEED SET enabled=0 WHERE id_rss_feed=2');
        $keys=$r->paced_delivery_keys('#one',[1,2]);
        $assert->is($json902->encode($keys),$json902->encode({1=>'a'x64}),"$label worker cleanup enables delivery, disabled feed omitted");
        $assert->is(scalar keys %{$r->paced_delivery_keys('#two',[1])},0,"$label other channel isolated");
        $db->{private_statements}=[];
        $db->{private_probe}=1;
        $r->paced_delivery_keys('#one',[1..101]);
        $db->{private_probe}=0;
        $assert->is(scalar @{$db->{private_statements}},2,"$label batches bounded to 100 feeds");
        $assert->ok(_clean1080($db),"$label batch cursors closed");
    }

    for my $raise (0,1) {
        my ($r,$db)=_fixture1080($raise);
        my $label="MB1735 RaiseError=$raise";
        my $poller=Mediabot::RSS::Poller->new(repo=>$r,pacing=>bless({},'Pacing1080'),
            fetcher=>sub {{ok=>1,not_modified=>1}});
        my $feed={id_rss_feed=>1,url=>'https://one.example/rss',channel=>'#one',last_success_at=>'old'};
        $db->do(q{CREATE TRIGGER partial BEFORE UPDATE ON RSS_ITEM
            WHEN OLD.id_rss_item=2 BEGIN SELECT RAISE(IGNORE); END}) or die 'RSS suppression trigger';
        my $result=$poller->poll_feed($feed);
        $assert->ok(!$result->{ok} && $result->{error} eq 'repository_error'
            && !exists($result->{pending}),"$label partial purge blocks delivery");
        $assert->is(_pending1080($db),'1,2,3',"$label partial purge rolled back");
        $db->do('DROP TRIGGER partial');

        $db->{private_refuse_commit}=1;
        my $value=eval { $r->paced_pending_items(1) };
        my $error=$@;
        $assert->ok(!defined($value) && $error eq "RSS paced suppression unconfirmed\n"
            && $db->{AutoCommit} && _pending1080($db) eq '1,2,3',"$label commit refusal keeps pending state");
        delete $db->{private_refuse_commit};
        $db->begin_work;
        $assert->ok(!eval { $r->paced_pending_items(1) } && !$db->{AutoCommit}
            && _pending1080($db) eq '1,2,3',"$label caller transaction untouched");
        $db->rollback;

        $db->{private_before_purge}=sub {
            $db->do(q{INSERT INTO RSS_ITEM (id_rss_item,id_rss_feed,title,url)
                VALUES (6,1,'New arrival','https://one.example/6')}) or die 'arrival fixture';
        };
        $value=eval { $r->paced_pending_items(1) };
        $assert->ok(!defined($value) && _pending1080($db) eq '1,2,3,6',
            "$label stale candidate withheld after newer arrival");
        my $latest=$r->paced_pending_items(1);
        $assert->ok(@$latest==1 && $latest->[0]{id_rss_item}==6 && _pending1080($db) eq '6',
            "$label retry retains only the latest item");
        $assert->is($r->paced_pending_items(1)->[0]{id_rss_item},6,"$label already clean feed");
        $assert->is($r->pending_items(2,1)->[0]{id_rss_item},4,"$label other feed untouched");
        $db->disconnect;
    }

    for my $raise (0,1) {
        my ($r,$db)=_fixture1080($raise);
        my $label="MB1734 RaiseError=$raise";
        my $feed=$r->get_feed('#one','Alpha');
        my $runtime=_runtime1111($db);
        my $response;
        my $poller=Mediabot::RSS::Poller->new(repo=>$r,fetcher=>sub { $response });
        my $ignore=sub {
            $db->do('CREATE TRIGGER refused BEFORE UPDATE ON RSS_FEED BEGIN SELECT RAISE(IGNORE); END')
                or die 'RSS poll trigger';
        };
        $ignore->();
        for my $res ({ok=>1,feed=>{items=>[]}}, {ok=>1,not_modified=>1}) {
            $response=$res;
            my $result=$poller->poll_feed($feed);
            $assert->ok(!$result->{ok} && $result->{error} eq 'repository_error'
                && !exists($result->{pending}),"$label stale success clock blocks delivery");
        }
        $response={ok=>0,error=>'http_status',detail=>'503'};
        my $failure=$poller->poll_feed($feed);
        $assert->is($failure->{error_recorded},0,"$label ignored error allows parent fallback");
        $assert->is($r->record_discovered_error(1,$feed->{last_poll_at},'fallback'),0,"$label ignored fallback write fails");
        $db->do('DROP TRIGGER refused');
        $assert->is($r->record_discovered_error(1,$feed->{last_poll_at},'fallback'),1,"$label fallback recovery");
        $ignore->();
        $assert->ok($r->record_discovered_error(1,$feed->{last_poll_at},'obsolete')
            && $db->selectrow_array('SELECT last_error FROM RSS_FEED WHERE id_rss_feed=1') eq 'fallback',
            "$label lost reply does not overwrite a newer error");
        $assert->is($r->record_poll_error(1,'fallback'),1,"$label same-second error confirmed");
        $assert->ok(!eval { $r->record_poll_error(1,'FALLBACK') },"$label error case must match");
        $assert->ok(!eval { $r->record_not_modified(1) },"$label old failure cannot confirm 304");
        $db->do('DROP TRIGGER refused');
        $r->record_poll_success(1,etag=>'Tag',last_modified=>'yesterday');
        $ignore->();
        $assert->is($r->record_poll_success(1,etag=>'Tag',last_modified=>'yesterday'),1,
            "$label exact same-second success confirmed");
        $assert->is($r->record_not_modified(1,etag=>'Tag'),1,"$label 304 retains omitted date");
        $assert->ok(!eval { $r->record_not_modified(1,etag=>'tag') },"$label ETag case must match");
        $assert->ok(!eval { $r->record_poll_success(1,etag=>'Tag') },"$label full response must clear date");
        $assert->ok(!eval { $r->record_poll_success(999) },"$label missing feed never succeeds");
        $db->do('DROP TRIGGER refused');
        $db->begin_work;
        $assert->ok(!eval { $r->record_poll_error(1,'outer') } && !$db->{AutoCommit},
            "$label caller transaction untouched");
        $db->rollback;
        $db->disconnect;
    }

    for my $raise (0,1) {
        my ($r,$db)=_fixture1080($raise);
        my $label="MB1733 RaiseError=$raise";
        $db->do('DELETE FROM RSS_ITEM');
        $db->do('CREATE UNIQUE INDEX rss_identity ON RSS_ITEM(id_rss_feed,item_key)');
        my $item={item_key=>'A'x64,title=>'Original',url=>'https://one.example/new'};
        $assert->is($r->insert_item(2,$item),1,"$label inserts a new item");
        $assert->is($r->insert_item(2,{%$item,item_key=>'a'x64},announced=>1),0,
            "$label recognizes a normalized duplicate");
        my ($pending)=$db->selectrow_array('SELECT COUNT(*) FROM RSS_ITEM WHERE announced_at IS NULL');
        $assert->is($pending,1,"$label duplicate does not consume pending delivery");

        $db->do("CREATE TRIGGER refused BEFORE INSERT ON RSS_ITEM BEGIN SELECT RAISE(IGNORE); END")
            or die 'RSS insert trigger';
        my $feed=$r->get_feed('#one','Alpha');
        my $poller=Mediabot::RSS::Poller->new(repo=>$r,fetcher=>sub {
            return {ok=>1,status=>200,etag=>'fresh',feed=>{items=>[$item]}};
        });
        my $result=$poller->poll_feed($feed);
        $assert->is($result->{error},'repository_error',"$label another feed cannot confirm ignored insert");
        my $state=$db->selectrow_arrayref('SELECT last_success_at,etag FROM RSS_FEED WHERE id_rss_feed=1');
        $assert->is($json902->encode($state),'["old",null]',"$label no success or validator advance");
        $db->do('DROP TRIGGER refused');
        my $retry=$poller->poll_feed($feed);
        $assert->ok($retry->{ok} && $retry->{inserted}==1 && @{$retry->{pending}}==1,
            "$label same article recoverable on next poll");

        $db->{private_probe}=1;
        $db->{private_fault}='fetch_empty';
        my $ok=eval { $r->insert_item(1,$item); 1 };
        my $error=$@;
        $assert->ok(!$ok && $error eq "RSS item insertion unconfirmed\n",
            "$label duplicate lookup failure stays private");
        delete $db->{private_fault};
        $db->{private_cleanup_throw}=1;
        $ok=eval { $r->insert_item(1,$item); 1 };
        $assert->ok(!$ok,"$label failed read cleanup cannot confirm a duplicate");
        delete $db->{private_cleanup_throw};
        $assert->ok(_clean1080($db),"$label insert and verification statements released");
    }

    for my $raise (0,1) {
        my ($r,$db)=_fixture1080($raise);
        my ($first,$second,$third)=map {$_ x 64} qw(a b c);
        my $id=0;
        for my $key ($first,$second,$third,$first) {
            $db->do('UPDATE RSS_ITEM SET item_key=? WHERE id_rss_item=?',undef,$key,++$id);
        }
        my $label="MB1732 RaiseError=$raise";
        $assert->is($r->mark_announced(1,[$first,uc($first)]),1,"$label deduplicates normalized keys");
        $assert->is($r->mark_announced(1,[$first]),1,"$label confirms an existing mark");
        $assert->is($r->mark_announced(1,[$first,$second]),2,"$label verifies a partial update");
        $db->do('CREATE TRIGGER refused BEFORE UPDATE ON RSS_ITEM BEGIN SELECT RAISE(IGNORE); END');
        my $ignored=eval { $r->mark_announced(1,[$second,$third]) };
        $assert->ok(!$ignored && _pending1080($db) eq '3',"$label refuses an incomplete batch");
        my $missing=eval { $r->mark_announced(2,[$second]) };
        $assert->ok(!$missing,"$label another feed cannot confirm an absent item");
        my ($other)=$db->selectrow_array('SELECT announced_at FROM RSS_ITEM WHERE id_rss_item=4');
        $assert->ok(!defined($other),"$label same key in another feed remains pending");
        $db->do('DROP TRIGGER refused');
        $db->begin_work;
        my $outer=eval { $r->mark_announced(1,[$third]) };
        $assert->ok(!$outer && !$db->{AutoCommit} && _pending1080($db) eq '3',"$label preserves caller transaction");
        $db->rollback;
        $db->disconnect;
    }
    MB881OutputFixture::with_policy(sub {
        my @observed;
        no warnings qw(redefine once);
        local *MB881::IRC::is_connected = sub {$_[0]{connected}};
        my $send=MB881::IRC->can('do_PRIVMSG');
        local *MB881::IRC::do_PRIVMSG = sub {return $_[0]{connected} ? $send->(@_) : undef};
        for my $blocked (qw(flood offline ack)) {
            my ($repo,$db)=_fixture1080(1);
            $db->do('UPDATE RSS_ITEM SET item_key=? WHERE id_rss_item=1',undef,'a'x64);
            my $bot=MB881OutputFixture::new_bot();
            $bot->{dbh}=$db;
            $bot->{db}=bless {parent_handle=>$db},'MB1111::DB';
            # Only RSS uses the fixture database; output has a warm empty
            # badword cache, just as it would after a successful empty read.
            $bot->{_badword_cache}{'#one'}={ts=>time(),words=>[]};
            $bot->{policy}{AntiFlood}=1;
            $bot->{blocked}=($blocked eq 'flood');
            $bot->{irc}{connected}=($blocked ne 'offline');
            my $dir=tempdir(CLEANUP=>1);
            my $runtime=Mediabot::RSS::Runtime->new(bot=>$bot,
                loop=>IO::Async::Loop->new,
                pacing=>Mediabot::RSS::Pacing->new(path=>"$dir/pacing.json"));
            my $attempt=sub {
                my $pending=$repo->pending_items(1,1)->[0];
                return unless $pending && ($pending->{item_key}//'') eq 'a'x64;
                $runtime->_enqueue_announcements(feed_id=>1,channel=>'#one',
                    items=>[{item_key=>$pending->{item_key},line=>$pending->{title}}]);
            };
            if ($blocked eq 'ack') {
                $db->do('CREATE TRIGGER refused BEFORE UPDATE ON RSS_ITEM BEGIN SELECT RAISE(IGNORE); END');
                $attempt->();
                $attempt->();
                $assert->is(_pending1080($db),'1,2,3','MB1732: ignored acknowledgement remains pending');
                $db->do('DROP TRIGGER refused');
                $attempt->();
                $assert->is(_pending1080($db),'2,3','MB1732: retry confirms the original article');
                $assert->is(scalar @{$bot->{irc}{wire}},1,'MB1732: repeated SQL attempts send only one IRC line');
                $db->disconnect;
                next;
            }
            $attempt->();
            push @observed,[$blocked,_pending1080($db),
                scalar(@{$bot->{irc}{wire}}),exists($bot->{_flood_outq})?1:0];
            $bot->{blocked}=0;
            $bot->{irc}{connected}=1;
            $attempt->();
            push @observed,[_pending1080($db),
                [map {[$_->{target},$_->{text}]} @{$bot->{irc}{wire}}],$runtime->queued_count];
            $db->disconnect;
        }
        $assert->is($json902->encode(\@observed),$json902->encode([
            ['flood','1,2,3',0,0],['2,3',[['#one','Old one']],0],
            ['offline','1,2,3',0,0],['2,3',[['#one','Old one']],0],
        ]), 'MB1122: unpaced RSS acknowledges only an immediate connected send; AntiFlood and offline attempts remain pending for the next poll');
    });
};

{ package Pacing1080; sub status {{active=>1}} }
