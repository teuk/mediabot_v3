# MB720-E — reloadable Hailo nick exclusions and self-output isolation.

use strict;
use warnings;
use utf8;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;
use Mediabot::Hailo ();

{
    package MB720E::Conf;
    sub new { bless { values => $_[1] || {} }, $_[0] }
    sub get { $_[0]{values}{$_[1]} }
    sub set { $_[0]{values}{$_[1]} = $_[2] }
}

{
    package MB720E::IRC;
    sub new { bless { nick => $_[1] }, $_[0] }
    sub nick_folded { $_[0]{nick} }
}

{
    package MB720E::DBH;
    sub new { bless { rows => $_[1] || {}, prepare_calls => 0 }, $_[0] }
    sub prepare {
        my ($self) = @_;
        $self->{prepare_calls}++;
        return bless { dbh => $self, nick => undef }, 'MB720E::STH';
    }
}

{
    package MB720E::STH;
    sub execute { $_[0]{nick} = $_[1]; 1 }
    sub fetchrow_hashref {
        my ($self) = @_;
        my $key = lc($self->{nick} // '');
        return $self->{dbh}{rows}{$key} ? { excluded => 1 } : undef;
    }
    sub finish { 1 }
}

{
    package MB720E::FaultDB;
    sub prepare {
        my ($self, $sql) = @_;
        push @{$self->{sql}}, $sql;
        die "driver failure\n" if $self->{fault} eq 'prepare';
        return $self;
    }
    sub execute {
        my ($self, @bind) = @_;
        die "driver failure\n" if $self->{fault} eq 'execute';
        $self->{bind} = \@bind;
        return 1;
    }
    sub fetchrow_hashref {
        die "driver failure\n" if $_[0]{fault} eq 'fetch';
        return {ratio => 42};
    }
    sub err { $_[0]{fault} eq 'partial' }
    sub finish { die "cleanup failure\n" if $_[0]{fault} eq 'finish'; 1 }
    package MB720E::Channel;
    sub get_id { 17 }
}

sub _slurp_1027 {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

return sub {
    my ($assert) = @_;

    # Filtered runs share this interpreter with RSS and database cases.
    # A fake import registered here would outlive the assertion closure.
    my @shadowed = grep { ($INC{$_} // '') eq __FILE__ } qw(
        URI/Escape.pm JSON/MaybeXS.pm Try/Tiny.pm
        IO/Async/Timer/Countdown.pm IO/Async/Stream.pm Hailo.pm
    );
    $assert->is(join(',', @shadowed), '', 'case 1027 leaves shared dependencies to the normal loader');

    my $conf = MB720E::Conf->new({
        'connection.CONN_NICK'       => 'ConfiguredBot',
        'main.BOT_NICKS'             => 'RelayBot, Guard[Bot]',
        'hailo.HAILO_IGNORE_NICKS'   => ' Coin, nick2, Nick[3] ',
    });
    my $dbh = MB720E::DBH->new({ dbnick => 1 });
    my $bot = bless {
        conf => $conf,
        irc  => MB720E::IRC->new('Media[bot]'),
        dbh  => $dbh,
    }, 'MB720E::Bot';

    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($bot, 'cOiN'),
        'HAILO_IGNORE_NICKS matching is case-insensitive');
    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($bot, 'nick{3}'),
        'HAILO_IGNORE_NICKS uses the RFC1459 bracket casemap');
    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($bot, 'guard{bot}'),
        'shared BOT_NICKS entries are also excluded from Hailo');
    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($bot, 'media{bot}'),
        'the live bot nick is always excluded from Hailo');
    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($bot, 'configuredbot'),
        'configured connection nick is excluded before IRC is fully available');
    $assert->is($dbh->{prepare_calls}, 0,
        'configuration and self exclusions never require a database query');

    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($bot, 'DbNick'),
        'historical SQL exclusion remains supported');
    $assert->is($dbh->{prepare_calls}, 1,
        'SQL exclusion is queried only after configuration checks');

    $conf->set('hailo.HAILO_IGNORE_NICKS', '');
    $assert->ok(!Mediabot::Hailo::is_hailo_excluded_nick($bot, 'Coin'),
        'removing a configured nick applies immediately without stale positive cache');
    my $queries_after_removal = $dbh->{prepare_calls};
    $conf->set('hailo.HAILO_IGNORE_NICKS', 'Coin');
    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($bot, 'COIN'),
        'adding a configured nick overrides a cached SQL miss immediately');
    $assert->is($dbh->{prepare_calls}, $queries_after_removal,
        'config reload path is independent from the SQL cache TTL');

    {
        my $db = MB720E::DBH->new({ user10000 => 1 });
        my $b = { dbh => $db };
        my $lookup = sub { Mediabot::Hailo::is_hailo_excluded_nick($b, $_[0]) };
        $lookup->("User$_") for 1 .. 10_000;
        my $cache = $b->{_hailo_excl_cache};
        $assert->is(scalar keys %$cache, 4096, 'ten thousand speakers stay within the cache limit');
        $assert->is(scalar @{$b->{_hailo_excl_fifo} || []}, 4096, 'eviction metadata stays bounded');
        $assert->ok(!exists($cache->{user5904}) && exists($cache->{user5905}),
            'oldest admissions leave first');
        $assert->is($lookup->('USER10000'), 1, 'positive hit survives pressure');
        $assert->is($lookup->('USER9999'), 0, 'negative hit survives pressure');
        $assert->is($db->{prepare_calls}, 10_000, 'hits need no SQL');
        {
            local $b->{dbh} = undef;
            $assert->ok(!defined($lookup->('Offline')), 'missing connection remains unknown at capacity');
            $assert->ok(exists($cache->{user5905}) && !exists($cache->{offline}),
                'failed admission preserves the oldest live decision');
        }
        $db->{rows}{user1} = 1;
        $assert->is($lookup->('User1'), 1, 'evicted miss is rechecked against SQL');

        $_->{ts} -= 31 for values %$cache;
        $db->{rows}{user10000} = 0;
        $assert->is($lookup->('User10000'), 0, 'expired tail entry never survives the cleanup budget');
        $assert->is(scalar keys %$cache, 4096 - 8, 'one lookup removes only eight expired head entries');
        $lookup->('User10000') for 1 .. 512;
        $assert->is(scalar keys %$cache, 1, 'hits progressively clear expired entries');
        $assert->is(scalar @{$b->{_hailo_excl_fifo} || []}, 1, 'obsolete slots also retire');
        $assert->is($db->{prepare_calls}, 10_002, 'old slot cannot evict a refreshed decision');
    }
    {
        my $db = MB720E::DBH->new({});
        my $b = { dbh => $db };
        my $lookup = sub { Mediabot::Hailo::is_hailo_excluded_nick($b, 'Target') };
        Mediabot::Hailo::is_hailo_excluded_nick($b, 'First');
        $assert->is($lookup->(), 0, 'negative decision primed');
        # Reproduce the immediate invalidation used by both exclusion commands.
        for my $value (1, 0, 1) {
            $db->{rows}{target} = $value;
            delete $b->{_hailo_excl_cache}{target};
            $assert->is($lookup->(), $value, 'same-second replacement sees the new decision');
        }
        $b->{_hailo_excl_cache}{first}{ts} -= 31;
        $assert->is($lookup->(), 1, 'discarding obsolete records keeps the newest decision');
        $assert->is($db->{prepare_calls}, 5, 'retiring invalidated slots does not trigger a retry');
    }

    my $without_db = bless {
        conf => MB720E::Conf->new({
            'hailo.HAILO_IGNORE_NICKS' => 'OfflineBot',
        }),
    }, 'MB720E::Bot';
    $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick(
        $without_db, 'offlinebot'
    ), 'configured exclusions remain authoritative while DB is unavailable');

    $assert->ok(!defined(Mediabot::Hailo::is_hailo_excluded_nick($without_db, 'Guest')),
        'an unavailable connection cannot confirm a guest');
    $without_db->{dbh} = MB720E::DBH->new({});
    $assert->is(Mediabot::Hailo::is_hailo_excluded_nick($without_db, 'Guest'), 0,
        'confirmed empty result permits the next message after reconnect');
    {
        my $db = bless { fault => 'finish', sql => [] }, 'MB720E::FaultDB';
        my $b = { dbh => $db };
        $assert->is(Mediabot::Hailo::is_hailo_excluded_nick($b, 'Known'), 1, 'positive cache primed');
        $b->{_hailo_excl_cache}{known}{ts} -= 31;
        $db->{fault} = 'prepare';
        $assert->ok(!defined(Mediabot::Hailo::is_hailo_excluded_nick($b, 'Known')),
            'expired exclusion and failed refresh leave the decision unknown');
        $db->{fault} = 'finish';
        $assert->is(Mediabot::Hailo::is_hailo_excluded_nick($b, 'Known'), 1,
            'retry immediately restores an expired exclusion');
    }

    for my $fault (qw(prepare execute fetch partial)) {
        my $db = bless { fault => $fault, sql => [] }, 'MB720E::FaultDB';
        my $b = { dbh => $db, channels => { '#one' => bless({}, 'MB720E::Channel') } };
        $assert->is(Mediabot::Hailo::get_hailo_channel_ratio($b, '#One'), -1,
            "$fault: no ratio returned for a failed read");
        $assert->ok(!exists $b->{_hailo_ratio_cache}{'#one'},
            "$fault: failed read stays retryable");
        my $rv = Mediabot::Hailo::set_hailo_channel_ratio($b, '#One', 21);
        $assert->ok(!defined($rv) && !grep(/INSERT|UPDATE/, @{$db->{sql}}),
            "$fault: failed lookup cannot trigger a ratio write");
        $assert->ok(!defined(Mediabot::Hailo::is_hailo_excluded_nick($b, 'ProbeNick'))
            && !exists($b->{_hailo_excl_cache}{probenick}),
            "$fault: no exclusion cached on failed read");
        $db->{fault} = 'finish';
        $assert->ok(Mediabot::Hailo::is_hailo_excluded_nick($b, 'ProbeNick'),
            "$fault: retry finds the exclusion");
        $assert->is(Mediabot::Hailo::get_hailo_channel_ratio($b, '#One'), 42,
            "$fault: next read recovers despite a cleanup exception");
        $assert->is(Mediabot::Hailo::set_hailo_channel_ratio($b, '#One', 21), 0,
            "$fault: confirmed update survives cleanup failure");
        $assert->ok(!exists($b->{_hailo_ratio_cache}{'#one'}) && join(',', @{$db->{bind}}) eq '21,17',
            "$fault: update targets the selected channel and invalidates its cache");
    }

    my $main = _slurp_1027(File::Spec->catfile('.', 'mediabot.pl'));
    my $sample = _slurp_1027(File::Spec->catfile('.', 'mediabot.sample.conf'));
    my $docs = _slurp_1027(File::Spec->catfile('.', 'docs', 'HAILO_3.5.md'));

    $assert->is(scalar(() = $main =~ /my \$from_hailo_ignored\s*=/g), 1,
        'public ingress computes one shared Hailo identity decision');
    $assert->like($main,
        qr/hailo_observe_public_line\(.*?from_bot\s*=>\s*\$from_hailo_ignored/s,
        'ignored and self nick lines never enter provider context');
    $assert->like($main,
        qr/hailo_record_activity\(\$where\)\s*\n\s*unless \$from_hailo_ignored/,
        'ignored and self nick lines do not influence chatter activity');
    {
        package MB1856::Probe;
        sub submit { die 'unexpected post-edit request' }
        sub log {}
        sub getLastReponderTs { 0 }
        sub scheduleResponder { push @{$_[0]{trace}}, 'responder' }
        sub hailo_should_chatter { push @{$_[0]{trace}}, 'ratio'; return $_[0]{chatter} }
        sub getIdChansetList { push @{$_[0]{trace}}, $_[1]; return undef }
    }
    {
        require DBI;
        require File::Temp;
        my $dir = File::Temp::tempdir(CLEANUP => 1);
        my $dsn = 'dbi:SQLite:dbname=' . File::Spec->catfile($dir, 'policy.sqlite');
        my $db = DBI->connect($dsn, '', '', {RaiseError=>1, PrintError=>0});
        $db->sqlite_busy_timeout(10);
        $db->do('CREATE TABLE CHANNEL(id_channel INTEGER, name TEXT)');
        $db->do('CREATE TABLE CHANSET_LIST(id_chanset_list INTEGER, chanset TEXT)');
        $db->do('CREATE TABLE CHANNEL_SET(id_channel_set INTEGER, id_channel INTEGER, id_chanset_list INTEGER)');
        $db->do("INSERT INTO CHANNEL VALUES (1,'#test'),(2,'#off')");
        $db->do("INSERT INTO CHANSET_LIST VALUES (1,'Hailo'),(2,'HailoLearn'),(3,'HailoRespond'),(4,'HailoChatter')");
        $db->do('INSERT INTO CHANNEL_SET VALUES (1,1,1),(2,1,3)');
        my $reads = 0;
        $db->sqlite_trace(sub { ++$reads if $_[0] =~ /^\s*SELECT/i });
        my $runtime = Mediabot::Hailo::PostEditRuntime->new(
            post_editor => bless({}, 'MB1856::Probe'));
        require Mediabot::DB;
        my $pings=0;
        $db->{Callbacks}={ping=>sub {++$pings; return}};
        my $b = {db => bless({dbh=>$db},'Mediabot::DB'), hailo_post_edit_runtime => $runtime,
            conf => MB720E::Conf->new({'main.MAIN_PROG_CMD_CHAR' => '?'})};
        my $observe = sub {
            Mediabot::Hailo::hailo_observe_public_line($b, channel => '#test', @_);
        };
        $assert->is($observe->(text => 'ignored line', from_bot => 1), 0, 'ignored line skipped');
        $assert->is($reads, 0, 'ignored line skips policy reads');
        for my $text ('!help', '?help', '', undef, []) {
            $assert->is($observe->(text => $text), 0, 'commands and invalid lines skipped');
        }
        $assert->is($reads, 0, 'no SQL before eligible context');
        $observe->(text => 'keep this line');
        $assert->is($reads, 2, 'cold context reads only Hailo catalogue and membership');
        $observe->(text => 'second line');
        $assert->is($reads, 2, 'warm context reuses master');
        $assert->is(join(',', @{$runtime->recent_context(channel => '#test')}), 'keep this line,second line',
            'only eligible context retained');
        my $policy = Mediabot::Hailo::hailo_channel_policy($b, '#test');
        $assert->is(join('', @{$policy}{qw(master learn respond chatter)}), '1010',
            'subsequent policy still checks each independent switch');
        $assert->is($reads, 7, 'full policy pairs cold optional memberships');
        $assert->is($pings,2,'context and later full policy each check the connection once');
        my $warm = Mediabot::Hailo::hailo_channel_policy($b, '#test');
        $assert->is(join('', @{$warm}{qw(master learn respond chatter)}), '1010',
            'positive and negative optional memberships survive a warm read');
        $assert->is($reads, 7, 'warm policy adds no query');
        delete $b->{_chanset_cache}{"#test\x002"};
        $db->do('INSERT INTO CHANNEL_SET VALUES (3,1,2)');
        my $mixed = Mediabot::Hailo::hailo_channel_policy($b, '#test');
        $assert->is(join('', @{$mixed}{qw(master learn respond chatter)}), '1110',
            'a single expired option refreshes independently');
        $assert->is($reads, 8, 'only one missing membership queried');
        $assert->is($pings, 3, 'mixed policy checks its connection once');
        my $forced={db=>$b->{db}};
        Mediabot::Hailo::hailo_channel_policy($forced,'#test',fresh=>1);
        $assert->is($pings,11,'forced policy retains eight independent checks on cold SQL');
        $assert->is($observe->(channel => '#off', text => 'disabled'), 0, 'disabled channel stays closed');
        # MB1901: the master stays warm while optional memberships expire.
        my $peer = DBI->connect($dsn, '', '', {RaiseError=>1, PrintError=>0});
        $db->do('INSERT INTO CHANNEL_SET VALUES (4,1,4)');
        my $attempts = 0;
        $db->{Callbacks} = {prepare => sub { ++$attempts; return }};
        for my $raise (0,1) {
            local $db->{RaiseError} = $raise;
            # MB1902 also exercises each mixed cache direction.
            for my $case (
                [[2,3,4], '1000'], [[3,4], '1100'], [[2,4], '1010'],
                [[2], '1011'],
            ) {
                my ($expired, $expected) = @$case;
                delete $b->{_chanset_cache}{"#test\x00$_"} for @$expired;
                delete $b->{_chansetlist_cache}{hailochatter} if $raise && @$expired > 1;
                $attempts = 0;
                $peer->do('BEGIN EXCLUSIVE');
                my $blocked = Mediabot::Hailo::hailo_channel_policy($b, '#test');
                $peer->do('ROLLBACK');
                $assert->is($attempts, 1, "one locked read for @$expired with RaiseError=$raise");
                $assert->is(join('', @{$blocked}{qw(master learn respond chatter)}), $expected,
                    'keep warm options and disable only unconfirmed ones');
                my $retry = Mediabot::Hailo::hailo_channel_policy($b, '#test');
                $assert->is(join('', @{$retry}{qw(master learn respond chatter)}), '1111',
                    'the next policy immediately recovers all options');
            }
            # MB1903: cached master, cold optional catalogue entries.
            for my $case (
                [[qw(hailolearn hailorespond hailochatter)], '1000', 1, 0],
                [[qw(hailolearn hailochatter)], '1010', 1, 0],
                [[qw(hailorespond hailochatter)], '1100', 1, 0],
                [[qw(hailolearn hailorespond hailochatter)], '1000', 3, 1],
            ) {
                my ($cold, $expected, $count, $fresh) = @$case;
                delete $b->{_hailo_optional_chanset_ids};
                delete @{$b->{_chansetlist_cache}}{@$cold};
                $attempts = 0;
                $peer->do('BEGIN EXCLUSIVE');
                my $policy = Mediabot::Hailo::hailo_channel_policy($b, '#test', fresh => $fresh);
                $peer->do('ROLLBACK');
                $assert->is($attempts, $count, "catalogue @$cold fresh=$fresh RaiseError=$raise");
                $assert->is(join('', @{$policy}{qw(master learn respond chatter)}), $expected,
                    'a blocked catalogue cannot establish a legacy fallback');
                my $retry = Mediabot::Hailo::hailo_channel_policy($b, '#test');
                $assert->is(join('', @{$retry}{qw(master learn respond chatter)}), '1111',
                    'catalogue entries recover on the next policy');
            }
        }
        # MB1907: a synchronous context check precedes Spark and Wit/Quip.
        $db->do("INSERT INTO CHANSET_LIST VALUES (5,'Spark'),(6,'Wit'),(7,'Quip')");
        $db->do('INSERT INTO CHANNEL_SET VALUES (5,1,7)');
        for my $mode (qw(catalogue membership warm_quip)) {
            my $bot = {db=>$b->{db}, conf=>$b->{conf}, hailo_post_edit_runtime=>Mediabot::Hailo::PostEditRuntime->new(post_editor=>bless({}, "MB1856::Probe"))};
            $bot->{_chansetlist_cache} = {hailo=>1,spark=>5,wit=>6,quip=>7}
                unless $mode eq 'catalogue';
            Mediabot::Helpers::getIdChannelSet($bot,'#test',7) if $mode eq 'warm_quip';
            my $line = sub {
                my $timeouts = {};
                Mediabot::Hailo::hailo_observe_public_line($bot, channel=>'#test',
                    text=>'hello', _timeouts=>$timeouts);
                my $reads = {stop_on_chanset_timeout=>1, %$timeouts};
                Mediabot::Helpers::chanset_enabled($bot,'#test','Spark',_reads=>$reads);
                return join('',Mediabot::Helpers::wit_quip_enabled($bot,'#test',$reads));
            };
            $attempts = 0;
            $peer->do('BEGIN EXCLUSIVE');
            my $blocked = $line->();
            $peer->do('ROLLBACK');
            $assert->is($attempts, 1, "one locked lookup across observers ($mode)");
            $assert->is($blocked, $mode eq 'warm_quip' ? '01' : '00', 'only cached grants survive');
            $assert->is($line->(), '01', 'next line retries Quip');
        }
        $peer->disconnect;
        $db->{Callbacks} = {};
        delete $b->{_chanset_cache};
        $db->do('ALTER TABLE CHANNEL_SET RENAME TO unavailable');
        $assert->is($observe->(text => 'failed'), 0, 'failed master read closes context');
        $db->do('ALTER TABLE unavailable RENAME TO CHANNEL_SET');
        $observe->(text => 'recovered');
        $assert->is(join(',', @{$runtime->recent_context(channel => '#test')}), 'keep this line,second line,recovered',
            'failed read does not poison recovery');
    }

    {
        no warnings 'redefine';
        my (@reads, $master);
        local *Mediabot::Helpers::chanset_enabled = sub {
            push @reads, $_[2];
            die 'unavailable' unless defined $master;
            return $master;
        };
        local *Mediabot::Hailo::getIdChansetList = sub { push @reads, $_[1]; ${$_[2]} = 1 if $_[2]; return undef };
        my $channel_bot = {};
        for my $state (0, undef, 1) {
            $master = $state;
            @reads = ();
            my $policy = Mediabot::Hailo::hailo_channel_policy($channel_bot, '#test');
            $assert->is(join('', @{$policy}{qw(master learn respond chatter)}),
                $master ? '1111' : '0000', 'disabled or failed master closes all gates and can recover');
            $assert->is(join(',', @reads), $master ? 'Hailo,HailoLearn,HailoRespond,HailoChatter' : 'Hailo',
                'only enabled channels check optional flags with legacy inheritance');
        }
    }

    # MB1865: exercise the real catalogue reader. Prime one independent option
    # so the other is the only SQL request exposed to the injected failure.
    {
        package MB1865::Catalogue;
        sub prepare {
            my ($self) = @_;
            ++$self->{calls};
            die "catalogue unavailable\n" if $self->{fault} eq 'prepare';
            $self->{rows} = 0;
            return $self;
        }
        sub execute { $_[0]{fault} ne 'execute' }
        sub fetchrow_hashref {
            my ($self) = @_;
            return if $self->{fault} eq 'empty' || $self->{fault} eq 'fetch';
            return if $self->{rows}++ && $self->{fault} ne 'duplicate';
            return {id_chanset_list => $self->{fault} eq 'invalid' ? 0 : 29};
        }
        sub err { $_[0]{fault} eq 'fetch' }
        sub finish { 1 }
    }
    {
        no warnings 'redefine';
        local *Mediabot::Helpers::chanset_enabled = sub { $_[2] eq 'Hailo' };
        local *Mediabot::Hailo::getIdChannelSet = sub { $_[2] == 30 };
        for my $fault (qw(prepare execute fetch duplicate invalid)) {
            my $db = bless {fault => $fault}, 'MB1865::Catalogue';
            my $b = {dbh => $db, _chansetlist_cache => {hailorespond => 30}};
            my $p = Mediabot::Hailo::hailo_channel_policy($b, '#test');
            $assert->is("$p->{learn}/$p->{respond}", '0/1', "$fault closes only the unresolved flag");
            $assert->ok(!exists $b->{_hailo_optional_chanset_ids}{HailoLearn},
                "$fault never caches a legacy fallback");
            $db->{fault} = '';
            $p = Mediabot::Hailo::hailo_channel_policy($b, '#test');
            $assert->is("$p->{learn}/$db->{calls}", '0/2', "$fault retries on the next decision");
        }
        my $db = bless {fault => 'empty'}, 'MB1865::Catalogue';
        my $b = {dbh => $db, _chansetlist_cache => {hailolearn => 30}};
        my $respond = sub {
            return Mediabot::Hailo::hailo_channel_policy($b, '#test', @_)->{respond};
        };
        $assert->is($respond->(), 1, 'confirmed legacy absence inherits the master');
        $assert->is($respond->(), 1, 'legacy absence can be reused');
        $assert->is($db->{calls}, 1, 'confirmed absence avoids a repeat catalogue read');
        $db->{fault} = 'execute';
        $assert->is($respond->(fresh => 1), 0, 'failed pre-send refresh blocks a reply');
        $db->{fault} = '';
        $assert->is($respond->(), 0, 'no stale inheritance after a failed forced refresh');
        $assert->is($db->{calls}, 3, 'ordinary decision retries immediately after refresh failure');
    }

    # Exercise the actual callback after responder lookup with deterministic odds.
    my ($source) = $main =~ /(my \$decide = sub \{\s+my \(\$mediabot, \$chance\).*?^            \};)/ms;
    die 'missing public responder callback' unless defined $source;
    my ($luckyShot, $message, $who, $where, @tArgs) = (1, undef, 'guest', '#test');
    my $mention;
    my ($original, $sCurrentNick, $from_hailo_ignored) = ('hello everyone', 'fixture', 1);
    my $decision = eval $source . ' $decide;';
    die $@ unless $decision;
    my $probe = bless {logger => bless({}, 'MB1856::Probe')}, 'MB1856::Probe';
    no warnings 'redefine';
    my $enabled = 0;
    local *Mediabot::Helpers::chanset_enabled = sub {
        push @{$_[0]{trace}}, "master:$_[2]";
        return $enabled;
    };
    for my $case (
        ['hello fixture', 0, 'Hailo'],
        ['hello everyone', 1, 'ratio,HailoChatter'],
        ['hello everyone', 0, 'ratio,Hailo'],
    ) {
        my ($text, $chatter, $expected) = @$case;
        $original = $text;
        $mention = Mediabot::IRC::CaseMapping::mentions_nick($text, $sCurrentNick, 'ascii');
        $probe->{chatter} = $chatter;
        $probe->{trace} = [];
        $from_hailo_ignored = 1;
        $decision->($probe, 100);
        $assert->is(scalar @{$probe->{trace}}, 0, "excluded speaker skips $expected");
        $probe->{trace} = [];
        $from_hailo_ignored = 0;
        $decision->($probe, 100);
        $assert->is(join(',', @{$probe->{trace}}), 'master:Hailo', "disabled channel skips $expected");
        $probe->{trace} = [];
        $enabled = 1;
        $decision->($probe, 100);
        $enabled = 0;
        $assert->is(join(',', @{$probe->{trace}}), "master:Hailo,$expected", "eligible speaker reaches $expected");
    }
    $probe->{trace} = [];
    $from_hailo_ignored = 1;
    $decision->($probe, 0);
    $assert->is(join(',', @{$probe->{trace}}), 'responder', 'Hailo exclusion preserves responder wins');
    $assert->like($sample, qr/^HAILO_IGNORE_NICKS=$/m,
        'sample configuration exposes an empty safe default');
    $assert->like($sample,
        qr/HAILO_IGNORE_NICKS=Coin,nick2,nick3/,
        'sample documents the requested comma-separated syntax');
    $assert->like($docs,
        qr/echo-message.*outgoing RSS announcements/s,
        'architecture explicitly excludes echoed RSS output from training');
};
