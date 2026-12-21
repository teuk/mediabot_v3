# t/cases/940_mb702_chanset_negative_cache_refresh.t
# =============================================================================
# MB702-B1 — a missing CHANSET_LIST entry must not be cached forever.
#
# Production incident reproduced here:
#   process starts -> lookup Wit while absent -> migration inserts Wit -> lookup again
# The second lookup must see the new row without requiring a process restart.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;

sub _slurp_940 {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub _extract_sub_940 {
    my ($src, $name) = @_;

    my $start = index($src, "sub $name");
    die "sub $name not found" if $start < 0;

    my $brace = index($src, '{', $start);
    die "opening brace for $name not found" if $brace < 0;

    my $depth = 1;
    my $pos   = $brace + 1;
    my $len   = length($src);

    while ($pos < $len && $depth > 0) {
        my $c = substr($src, $pos, 1);
        $depth++ if $c eq '{';
        $depth-- if $c eq '}';
        $pos++;
    }

    die "unterminated sub $name" if $depth != 0;
    return substr($src, $start, $pos - $start);
}

{
    package MB702::FakeLogger;
    sub new { bless { entries => [] }, shift }
    sub log { my ($self, @entry) = @_; push @{ $self->{entries} }, \@entry; return 1 }
}

{
    package MB702::FakeDBH;
    sub new {
        return bless {
            rows          => {},
            prepare_count => 0,
            execute_count => 0,
            finish_count  => 0,
        }, shift;
    }

    sub prepare {
        my ($self, $sql) = @_;
        $self->{prepare_count}++;
        return bless { dbh => $self, sql => $sql }, 'MB702::FakeSTH';
    }
}

{
    package MB702::FakeSTH;
    sub execute {
        my ($self, $value) = @_;
        $self->{dbh}{execute_count}++;
        $self->{value} = $value;
        return 1;
    }

    sub fetchrow_hashref {
        my ($self) = @_;
        return undef if $self->{fetched}++;
        my $value = $self->{value};
        return undef unless exists $self->{dbh}{rows}{$value};
        return { id_chanset_list => $self->{dbh}{rows}{$value} };
    }

    sub err { 0 }

    sub finish {
        my ($self) = @_;
        $self->{dbh}{finish_count}++;
        return 1;
    }
}

return sub {
    my ($assert) = @_;

    my $src = _slurp_940(File::Spec->catfile('.', 'Mediabot', 'Helpers.pm'));
    my $sub = join "\n", map { _extract_sub_940($src, $_) }
        qw(current_dbh _chanset_dbh _read_chanset_id getIdChansetList);

    my $wrapped = "package MB702::ProductionGetIdChansetList; no warnings 'redefine'; $sub 1;";
    my $ok = eval $wrapped;
    die "cannot compile extracted getIdChansetList: $@" unless $ok;

    my $dbh = MB702::FakeDBH->new();
    my $bot = {
        dbh    => $dbh,
        logger => MB702::FakeLogger->new(),
    };

    my $first = MB702::ProductionGetIdChansetList::getIdChansetList($bot, 'Wit');
    $assert->ok(!defined $first,
        'mb702-940: first lookup sees Wit absent');
    $assert->is($dbh->{prepare_count}, 1,
        'mb702-940: first miss performs one DB lookup');
    $assert->ok(!exists $bot->{_chansetlist_cache}{wit},
        'mb702-940: missing Wit is not stored in chanset-list cache');

    # Simulate the official migration adding Wit while this same process lives.
    $dbh->{rows}{Wit} = 24;

    my $second = MB702::ProductionGetIdChansetList::getIdChansetList($bot, 'Wit');
    $assert->is($second, 24,
        'mb702-940: second lookup sees Wit added after the earlier miss');
    $assert->is($dbh->{prepare_count}, 2,
        'mb702-940: second lookup retries the DB instead of returning cached undef');
    $assert->is($bot->{_chansetlist_cache}{wit}, 24,
        'mb702-940: successful lookup is cached positively');

    delete $dbh->{rows}{Wit};

    my $third = MB702::ProductionGetIdChansetList::getIdChansetList($bot, 'Wit');
    $assert->is($third, 24,
        'mb702-940: positive cache still serves a previously resolved chanset');
    $assert->is($dbh->{prepare_count}, 2,
        'mb702-940: positive cache avoids an unnecessary third SELECT');

    $assert->is($dbh->{execute_count}, 2,
        'mb702-940: only the miss and first successful lookup execute SQL');
    $assert->is($dbh->{finish_count}, 2,
        'mb702-940: every executed statement is finished');

    my $lower = MB702::ProductionGetIdChansetList::getIdChansetList($bot, 'wit');
    $assert->is($lower, 24,
        'mb702-940: positive cache remains case-folded');
    $assert->is($dbh->{prepare_count}, 2,
        'mb702-940: case-folded positive cache avoids another SELECT');

    # MB1870 exercises the live helper with actual SQL and existing caches.
    require DBI;
    require Mediabot::Helpers;
    require File::Temp;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $dsn = 'dbi:SQLite:dbname=' . File::Spec->catfile($dir, 'lang.sqlite');
    my $db = DBI->connect($dsn, '', '', {RaiseError=>1, PrintError=>0});
    $db->sqlite_busy_timeout(10);
    $db->do('CREATE TABLE CHANSET_LIST(id_chanset_list INTEGER, chanset TEXT COLLATE NOCASE)');
    $db->do('CREATE TABLE CHANNEL(id_channel INTEGER, name TEXT)');
    $db->do('CREATE TABLE CHANNEL_SET(id_channel_set INTEGER, id_channel INTEGER, id_chanset_list INTEGER)');
    $db->do("INSERT INTO CHANNEL VALUES (1,'#test'),(2,'#other')");
    $db->do('INSERT INTO CHANNEL_SET VALUES(1,1,1),(2,1,2),(3,2,2)');
    my $reads = 0;
    $db->sqlite_trace(sub { ++$reads if $_[0] =~ /^\s*SELECT/i });
    my $b = {dbh=>$db};
    my $check = sub {
        my ($channel, $expected, $label) = @_;
        $reads = 0;
        my @flags = Mediabot::Helpers::wit_quip_enabled($b, $channel);
        $assert->is(join('/', @flags, $reads), $expected, $label);
    };
    $check->('private','0/0/0','private targets perform no lookup');
    $check->('#test','0/0/1','two absent catalogue entries share a SELECT');
    $check->('#test','0/0/1','a miss remains retryable on every line');
    $db->do("INSERT INTO CHANSET_LIST VALUES(1,'WIT')");
    $check->('#test','1/0/2','new Wit row is visible immediately using SQL collation');
    $check->('#test','1/0/1','only Quip remains unresolved');
    $db->do("INSERT INTO CHANSET_LIST VALUES(2,'Quip')");
    $check->('#test','1/1/2','new Quip row becomes visible independently');
    $check->('#test','1/1/0','warm mixed mode requires no reads');
    $check->('#other','0/1/1','membership is channel specific');
    $b = {dbh=>$db};
    $check->('#test','1/1/2','cold mixed mode uses one catalogue and one membership read');
    delete $b->{_chanset_cache};
    $db->do('DELETE FROM CHANNEL_SET WHERE id_channel_set=2');
    $check->('#test','1/0/1','membership invalidation observes Quip revocation');
    $b = {dbh=>$db};
    $db->do("INSERT INTO CHANSET_LIST VALUES(3,'Wit')");
    $check->('#other','0/1/2','duplicate Wit cannot suppress valid Quip');
    $assert->ok(!exists $b->{_chansetlist_cache}{wit}, 'ambiguous ID is not cached');
    $db->do('DELETE FROM CHANSET_LIST WHERE id_chanset_list=3');
    $b = {dbh=>$db};
    $db->do('ALTER TABLE CHANSET_LIST RENAME TO unavailable');
    $check->('#test','0/0/0','failed prepare closes both switches');
    $db->do('ALTER TABLE unavailable RENAME TO CHANSET_LIST');
    $check->('#test','1/0/2','next observation retries after catalogue failure');

    # MB1875: count driver calls independently of actual SQL. Keep the
    # positive Quip grant to prove a failed Wit read cannot poison its peer.
    require Mediabot::DB;
    $db->do('INSERT INTO CHANNEL_SET VALUES(2,1,2)');
    my $owner = bless {dbh=>$db}, 'Mediabot::DB';
    my $pings = 0;
    $db->{Callbacks} = {ping=>sub { ++$pings; return }};
    $b = {db=>$owner};
    $check->('#test','1/1/2','cold flags share membership read');
    $assert->is($pings,1,'cold admission checks the connection once');
    $check->('#test','1/1/0','warm flags keep both permissions');
    $assert->is($pings,1,'no eager ping on cache hit');
    delete $b->{_chanset_cache};
    $check->('#test','1/1/1','both memberships refreshed');
    $assert->is($pings,2,'a new decision starts with a new ping');

    $pings = 0;
    delete $b->{_chanset_cache};
    $db->begin_work;
    $check->('#test','1/1/2','caller transaction still reads both flags');
    $assert->is($pings,2,'transaction does not share the check');
    $db->rollback;
    $pings = 0;
    delete $b->{_chanset_cache};
    my $fail = 1;
    $db->{Callbacks} = {
        ping=>sub { ++$pings; return },
        prepare=>sub { die "injected membership error" if $fail--; return },
    };
    $check->('#test','0/1/1','first failure closes only Wit');
    $assert->is($pings,2,'after a failed read check the handle again');
    $db->{Callbacks} = {ping=>sub { ++$pings; return }};
    $check->('#test','1/1/1','a failed flag retries on the next observation');
    $pings = 0;
    delete $b->{_chanset_cache};
    for my $flag (qw(Wit Quip)) {
        $assert->ok(Mediabot::Helpers::chanset_enabled($b,'#test',$flag),'direct gate still reads membership');
    }
    $assert->is($pings,2,'independent delivery gates keep independent checks');

    delete $b->{_chanset_cache};
    $db->do('INSERT INTO CHANNEL_SET VALUES(4,1,1)');
    $check->('#test','0/1/1','duplicate Wit grant closes only Wit');
    $db->do('DELETE FROM CHANNEL_SET WHERE id_channel_set=4');
    $check->('#test','1/1/1','ambiguous grant was not cached');
    $db->do("INSERT INTO CHANSET_LIST VALUES(3,'LangFR'),(4,'LangES'),(5,'Spark')");
    $db->do('INSERT INTO CHANNEL_SET VALUES(5,1,4)');
    $pings = 0;
    $assert->is(Mediabot::Helpers::channel_lang($b,'#test'),'es','Spanish after negative French');
    $assert->is($pings,1,'language decision checks the owner once');
    $assert->ok(!Mediabot::Helpers::chanset_enabled($b,'#test','Spark',_reads=>{}),'Spark disabled');
    $assert->is($pings,2,'independent Spark lookup checks owner once');

    # MB1904: a lock timeout only applies to the current language decision.
    {
        my $peer = DBI->connect($dsn, '', '', {RaiseError=>1, PrintError=>0});
        my $attempts = 0;
        local $db->{Callbacks} = {prepare=>sub { ++$attempts; return }};
        my $lang = sub { Mediabot::Helpers::channel_lang($b,'#test') };
        for my $raise (0,1) {
            local $db->{RaiseError} = $raise;
            for my $case (qw(catalogue membership warm_es)) {
                delete @{$b->{_chansetlist_cache}}{qw(langfr langes)} if $case eq 'catalogue';
                delete $b->{_chanset_cache}{"#test\x003"};
                delete $b->{_chanset_cache}{"#test\x004"} unless $case eq 'warm_es';
                $attempts = 0;
                $peer->do('BEGIN EXCLUSIVE');
                my $blocked = $lang->();
                $peer->do('ROLLBACK');
                $assert->is($attempts, 1, "one locked lookup $case RaiseError=$raise");
                $assert->is($blocked, $case eq 'warm_es' ? 'es' : 'en',
                    'use cached Spanish or the global language');
                $assert->is($lang->(), 'es', 'Spanish recovers on the next decision');
            }
        }
        # MB1905: Wit is known but Quip still needs a catalogue lookup.
        for my $raise (0,1) {
            local $db->{RaiseError} = $raise;
            my $bot = {db=>$owner, _chansetlist_cache=>{wit=>1}};
            my $flags = sub { join('', Mediabot::Helpers::wit_quip_enabled($bot,'#test')) };
            $attempts = 0;
            $peer->do('BEGIN EXCLUSIVE');
            my $blocked = $flags->();
            $peer->do('ROLLBACK');
            $assert->is($attempts, 1, "one locked Wit lookup RaiseError=$raise");
            $assert->is($blocked, '00', 'unconfirmed switches remain disabled');
            $assert->is($flags->(), '11', 'both switches recover immediately');
            delete $bot->{_chanset_cache}{"#test\x001"};
            $peer->do('BEGIN EXCLUSIVE');
            my $warm = $flags->();
            $peer->do('ROLLBACK');
            $assert->is($warm, '01', 'warm Quip survives a Wit timeout');
        }
        # MB1906: Spark and Wit/Quip process the same public line.
        for my $mode (qw(catalogue membership warm_quip)) {
            my $bot = {db=>$owner};
            $bot->{_chansetlist_cache} = {wit=>1, quip=>2, spark=>5} unless $mode eq 'catalogue';
            Mediabot::Helpers::getIdChannelSet($bot,'#test',2) if $mode eq 'warm_quip';
            my $line = sub {
                my $reads = {stop_on_chanset_timeout=>1};
                Mediabot::Helpers::chanset_enabled($bot,'#test','Spark',_reads=>$reads);
                return join('', Mediabot::Helpers::wit_quip_enabled($bot,'#test',$reads));
            };
            $attempts = 0;
            $peer->do('BEGIN EXCLUSIVE');
            my $flags = $line->();
            $peer->do('ROLLBACK');
            $assert->is($attempts, 1, "one locked lookup across Spark and Wit/Quip ($mode)");
            $assert->is($flags, $mode eq 'warm_quip' ? '01' : '00', 'only warm grants survive');
            $assert->is($line->(), '11', 'next public line retries both switches');
        }
        # MB1908: one cached grant still admits a language decision.
        for my $mode (qw(catalogue membership warm_es warm_wit)) {
            my $bot = {db=>$owner, _chansetlist_cache=>{wit=>1,quip=>2,langfr=>3,langes=>4}};
            delete @{$bot->{_chansetlist_cache}}{qw(wit langfr langes)} if $mode eq 'catalogue';
            Mediabot::Helpers::getIdChannelSet($bot,'#test',$mode eq 'warm_wit' ? 1 : 2);
            Mediabot::Helpers::getIdChannelSet($bot,'#test',4) if $mode eq 'warm_es';
            my $line = sub {
                my $scope = {stop_on_chanset_timeout=>1};
                my @flags = Mediabot::Helpers::wit_quip_enabled($bot,'#test',$scope);
                return join('',@flags).'/'.Mediabot::Helpers::channel_lang($bot,'#test',$scope);
            };
            $attempts = 0;
            $peer->do('BEGIN EXCLUSIVE');
            my $result = $line->();
            $peer->do('ROLLBACK');
            $assert->is($attempts, 1, "one locked lookup across admission and language ($mode)");
            $assert->is($result, $mode eq 'warm_wit' ? '10/en' : $mode eq 'warm_es' ? '01/es' : '01/en',
                'keep cached admission and language choices');
            $assert->is($line->(), '11/es', 'next line retries admission and language');
        }
        $peer->disconnect;
        $db->do('INSERT INTO CHANNEL_SET VALUES(6,1,3)');
        delete $b->{_chanset_cache}{"#test\x003"};
        $assert->is($lang->(), 'fr', 'French retains precedence over Spanish');
    }

    # Replace the live handle between successful reads, leaving the old
    # handle active. The second database has no Quip grant.
    my $other=DBI->connect('dbi:SQLite:dbname=:memory:','','',{RaiseError=>1,PrintError=>0});
    $other->do('CREATE TABLE CHANNEL(id_channel INTEGER, name TEXT)');
    $other->do('CREATE TABLE CHANNEL_SET(id_channel_set INTEGER, id_channel INTEGER, id_chanset_list INTEGER)');
    my $other_checks=0;
    $other->{Callbacks}={ping=>sub { ++$other_checks; return }};
    delete $b->{_chanset_cache};
    my $scope={};
    $assert->ok(Mediabot::Helpers::getIdChannelSet($b,'#test',1,$scope),'first owner grants Wit');
    $owner->{dbh}=$other;
    $assert->ok(!Mediabot::Helpers::getIdChannelSet($b,'#test',2,$scope),'old active handle cannot authorize Quip');
    $assert->is($other_checks,1,'replacement is independently checked');
};
