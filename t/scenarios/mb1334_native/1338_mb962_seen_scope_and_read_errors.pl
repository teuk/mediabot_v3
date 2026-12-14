package MB1334::Case1338;
use strict;
use warnings;
use utf8;
use Test::More;
use DBI;
use Encode qw(encode);
use Mediabot::Mediabot;
use Mediabot::Context;
binmode Test::More->builder->output, ':encoding(UTF-8)';
binmode Test::More->builder->failure_output, ':encoding(UTF-8)';

{
    package MB962::DBI; our @ISA = ('DBI');
    package MB962::DBI::db; our @ISA = ('DBI::db');
    sub prepare {
        my ($db, $sql, @rest) = @_;
        push @{ $db->{private_mb962_sql} }, $sql;
        my $kind = $sql =~ /FROM USER_SEEN/ ? 'seen'
            : $sql =~ /SELECT COUNT\(\*\) AS c/ ? 'activity' : '';
        my $actual = $sql;
        # Translate just the MySQL interval expression for SQLite. All query
        # bindings, sources, record selection and native handlers stay real.
        $actual =~ s/NOW\(\) - INTERVAL 24 HOUR/0/g;
        $actual = 'SELECT * FROM mb962_missing_table'
            if ($db->{private_mb962_fault} // '') eq "$kind.prepare" && length($kind);
        my $sth = $db->SUPER::prepare($actual, @rest);
        if ($sth) { $sth->{private_mb962_kind} = $kind; $sth->{private_mb962_fetched} = 0 }
        return $sth;
    }
    package MB962::DBI::st; our @ISA = ('DBI::st');
    sub execute {
        my ($sth, @bind) = @_;
        my $kind = $sth->{private_mb962_kind} // '';
        return $sth->set_err(1, 'private mb962 execute failure')
            if length($kind) && ($sth->{Database}{private_mb962_fault} // '') eq "$kind.execute";
        return $sth->SUPER::execute(@bind);
    }
    sub fetchrow_hashref {
        my ($sth) = @_;
        my $kind = $sth->{private_mb962_kind} // '';
        my $fault = $sth->{Database}{private_mb962_fault} // '';
        my $n = $sth->{private_mb962_fetched}++;
        return $sth->set_err(1, 'private mb962 fetch failure')
            if length($kind) && ($fault eq "$kind.fetch" || ($fault eq "$kind.partial" && $n > 0));
        return $sth->SUPER::fetchrow_hashref;
    }
    package MB962::Owner;
    sub ensure_connected { ++$_[0]{checks}; return $_[0]{current} }

    package MB962::Conf; sub get { $_[0]{$_[1]} }
    package MB962::Log; sub log { 1 }
    package MB962::Channel; sub get_id { $_[0]{id} }
    package MB962::Bot; our @ISA = ('Mediabot');
    sub gethChannelNicks { $_[0]{online} // {} }
    sub gethChannelsNicksOnChan { @{ $_[0]{online}{$_[1]} // [] } }
}
$INC{'MB962/DBI.pm'} = __FILE__;
my (@wire, @warnings, @logs);
no warnings qw(redefine once);
local *Mediabot::UserCommands::botNotice = sub { push @wire, ['notice', @_[1, 2]]; 1 };
local *Mediabot::UserCommands::botPrivmsg = sub { push @wire, ['public', @_[1, 2]]; 1 };
local *Mediabot::UserCommands::logBot = sub { push @logs, [@_[2..$#_]]; 1 };
local $SIG{__WARN__} = sub { push @warnings, @_ };

sub setup_1338 {
    my (%args) = @_;
    @wire = (); @warnings = (); @logs = ();
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {
        RootClass => 'MB962::DBI', RaiseError => $args{raise} // 1,
        PrintError => 0, sqlite_unicode => 1, AutoCommit => 1 });
    $db->sqlite_create_function('UNIX_TIMESTAMP', 1, sub { 0 + ($_[0] // 0) });
    $db->do('CREATE TABLE CHANNEL(id_channel INTEGER PRIMARY KEY, name TEXT COLLATE NOCASE)');
    $db->do(q{INSERT INTO CHANNEL VALUES(7,'#test'),(9,'#archive'),(11,'#other')});
    $db->do(q{CREATE TABLE USER_SEEN(nick TEXT COLLATE NOCASE, channel TEXT COLLATE NOCASE,
        userhost TEXT, event_type TEXT, last_msg TEXT, new_nick TEXT, seen_at INTEGER)});
    $db->do(q{CREATE TABLE CHANNEL_LOG(id_channel INTEGER,nick TEXT,ts INTEGER,
        userhost TEXT,publictext TEXT,event_type TEXT,id_channel_log INTEGER PRIMARY KEY)});
    $db->do(q{ATTACH DATABASE ':memory:' AS history});
    $db->do(q{CREATE TABLE history.CHANNEL_LOG_ARCHIVE AS SELECT * FROM CHANNEL_LOG});
    $db->do(q{INSERT INTO CHANNEL_LOG VALUES(11,'alice',3000,'alice!elsewhere@host','OTHER_CHANNEL_ONLY','quit',1)});
    my $conf = bless { 'mysql.CHANNEL_LOG_ARCHIVE_DBNAME' => 'history',
        'mysql.CHANNEL_LOG_ARCHIVE_PRESENCE_DAYS' => 7,
        'mysql.CHANNEL_LOG_ARCHIVE_CONTENT_DAYS' => 7 }, 'MB962::Conf';
    my $bot = bless { dbh => $db, conf => $conf, logger => bless({}, 'MB962::Log'),
        channels => $args{cached} ? { '#test' => bless({ id => 7 }, 'MB962::Channel') } : {},
        online => {} }, 'MB962::Bot';
    return ($bot, $db);
}
sub invoke_1338 {
    my ($entry, $bot, $channel, @args) = @_;
    my $ctx = Mediabot::Context->new(bot => $bot, nick => 'Operator', channel => $channel, args => \@args);
    no strict 'refs';
    my $ok = eval { &{ $entry . '::mbSeen_ctx' }($ctx); 1 };
    return $ok ? '' : $@;
}
sub stored_1338 {
    my ($db, $nick, $text) = @_;
    $db->do(q{INSERT INTO USER_SEEN VALUES(?,'#test','person!id@host','message',?,NULL,2000)}, undef, $nick, $text);
}

# MB1058: aliases are proved in 1431; run each scenario once on its owner.
for my $entry ('Mediabot::Users::Seen') {
    {
        my ($bot, $db) = setup_1338(cached => 1);
        stored_1338($db, 'alice', 'CONFIRMED_NORMAL_MESSAGE');
        $bot->{db} = bless { checks => 0 }, 'MB962::Owner';
        $bot->{online} = { '#test' => ['Alice'] };
        invoke_1338($entry, $bot, '#test', 'Alice');
        like($wire[-1][2], qr/currently online/, 'online response survives database outage');
        is($bot->{db}{checks}, 0, 'online reply needs no history connection');
        $bot->{online} = {};
        for my $target ('Alice', 'Ali*') {
            @wire = ();
            invoke_1338($entry, $bot, '#test', $target);
            is_deeply(\@wire, [['notice', 'Operator', 'Database error.']],
                "$target never uses a stale handle during an outage");
        }
        $bot->{db}{current} = delete $bot->{dbh};
        @wire = ();
        invoke_1338($entry, $bot, '#test', 'Alice');
        like($wire[-1][2], qr/CONFIRMED_NORMAL_MESSAGE/, 'history resumes with current connection');
    }
    {
        my ($bot, $db) = setup_1338();
        $db->do(q{INSERT INTO history.CHANNEL_LOG_ARCHIVE VALUES(9,'alice',1000,'alice!id@host','ARCHIVE_TARGET','public',2)});
        is(invoke_1338($entry, $bot, '#test', 'Alice', '#archive'), '', "$entry: uncached channel lookup completes");
        like($wire[-1][2], qr/on #archive.*ARCHIVE_TARGET/, "$entry: resolves requested channel through its database identity");
        unlike(join(' ', map { $_->[2] } @wire), qr/OTHER_CHANNEL_ONLY/, "$entry: never falls back to an unrelated quit");
        is_deeply([@{ $wire[-1] }[0, 1]], ['public', '#test'], "$entry: explicit lookup replies in the caller's channel");
    }
    {
        my ($bot, $db) = setup_1338();
        is(invoke_1338($entry, $bot, undef, 'Alice', '#unknown'), '', "$entry: unknown scoped channel is handled");
        is_deeply(\@wire, [['notice', 'Operator', 'Channel unavailable.']], "$entry: unresolved channel is reported privately");
        unlike(join(' ', map { $_->[2] } @wire), qr/OTHER_CHANNEL_ONLY/, "$entry: unknown channel does not widen scope");
        ok(!grep(/FROM (?:CHANNEL_LOG|history\.CHANNEL_LOG_ARCHIVE)/, @{ $db->{private_mb962_sql} }),
            "$entry: unresolved scope never queries global history");
    }
    {
        my ($bot, $db) = setup_1338(cached => 1);
        stored_1338($db, 'alice', 'CONFIRMED_NORMAL_MESSAGE');
        is(invoke_1338($entry, $bot, '#test', 'Alice'), '', "$entry: healthy persisted lookup completes");
        like($wire[-1][2], qr/CONFIRMED_NORMAL_MESSAGE/, "$entry: healthy persisted message stays visible");
        is(scalar @logs, 1, "$entry: successful persisted lookup is logged once");
    }
    {
        my ($bot, $db) = setup_1338();
        stored_1338($db, 'a_lice', 'literal underscore');
        stored_1338($db, 'ablice', 'must not match');
        is(invoke_1338($entry, $bot, '#test', 'a_*'), '', "$entry: healthy wildcard lookup completes");
        like(join(' ', map { $_->[2] } @wire), qr/a_lice/, "$entry: wildcard retains literal underscore escaping");
        unlike(join(' ', map { $_->[2] } @wire), qr/ablice/, "$entry: literal underscore cannot match another character");
        is(scalar @logs, 1, "$entry: successful wildcard lookup is logged once");
    }
    {
        my ($bot, $db) = setup_1338();
        is(invoke_1338($entry, $bot, '#test', 'Nobody*'), '', "$entry: genuine empty wildcard read completes");
        like($wire[-1][2], qr/No nicks matching/, "$entry: empty success remains distinct from database failure");
    }
    {
        my ($bot, $db) = setup_1338();
        $bot->{online} = { '#other' => ['Alice'] };
        is(invoke_1338($entry, $bot, '#test', 'Alice'), '', "$entry: online elsewhere does not widen the current scope");
        unlike(join(' ', map { $_->[2] } @wire), qr/currently online|OTHER_CHANNEL_ONLY/, "$entry: current channel stays authoritative");
        @wire = ();
        is(invoke_1338($entry, $bot, undef, 'Alice', '#other'), '', "$entry: explicit online channel still takes the fast path");
        like($wire[-1][2], qr/Alice is currently online on #other/, "$entry: online nick casing and channel are preserved");
    }
    {
        my ($bot, $db) = setup_1338();
        $db->do(q{INSERT INTO CHANNEL_LOG VALUES(11,'old',1000,'old!id@host',?,'quit',2)},
            undef, "\x02Global\x0f\t\x7f" . ('y' x 550));
        is(invoke_1338($entry, $bot, undef, 'Old'), '', "$entry: global legacy quit lookup completes");
        my $text = $wire[-1][2] // '';
        unlike($text, qr/[\x00-\x1f\x7f]/, "$entry: global legacy quit is cleaned too");
        unlike($text, qr/y{250}/, "$entry: global legacy quit is bounded too");
    }
    {
        my ($bot, $db) = setup_1338();
        is(invoke_1338($entry, $bot, undef, 'Alice'), '', "$entry: legitimate private global lookup still works");
        like($wire[-1][2], qr/OTHER_CHANNEL_ONLY/, "$entry: unscoped private command retains its global fallback");
    }
    for my $case (
        ['live tie', 'CHANNEL_LOG', 'CHANNEL_LOG', '#test'],
        ['archive tie', 'history.CHANNEL_LOG_ARCHIVE', 'history.CHANNEL_LOG_ARCHIVE', '#test'],
        ['archive row wins cross-source tie', 'CHANNEL_LOG', 'history.CHANNEL_LOG_ARCHIVE', '#test'],
        ['live row wins global quit tie', 'history.CHANNEL_LOG_ARCHIVE', 'CHANNEL_LOG', undef],
        ['archive row wins global quit tie', 'CHANNEL_LOG', 'history.CHANNEL_LOG_ARCHIVE', undef],
    ) {
        my ($label, $first, $last, $channel) = @$case;
        my ($bot, $db) = setup_1338();
        my $event = defined($channel) ? 'public' : 'quit';
        $db->do("INSERT INTO $first VALUES(7,'reader',2000,'reader!id\@host','FIRST',?,10)", undef, $event);
        $db->do("INSERT INTO $last VALUES(7,'reader',2000,'reader!id\@host','LAST',?,11)", undef, $event);
        $db->do("INSERT INTO $last VALUES(7,'reader',1999,'reader!id\@host','OLDER',?,12)", undef, $event);
        if (defined $channel) {
            $db->do("INSERT INTO $last VALUES(11,'reader',2000,'reader!id\@host','OTHER',?,13)", undef, $event);
        }
        is(invoke_1338($entry, $bot, $channel, 'Reader'), '', "$label: history lookup completes");
        my $text = $wire[-1][2] // '';
        is_deeply([$text =~ /\bLAST\b/ ? 1 : 0, $text =~ /\b(?:FIRST|OLDER|OTHER)\b/ ? 1 : 0],
            [1,0], "$label: last event in the selected scope wins, with timestamps before row IDs");
    }
    for my $source ('CHANNEL_LOG', 'history.CHANNEL_LOG_ARCHIVE') {
        my ($bot, $db) = setup_1338(cached => 1);
        my $body = "\x02Café\x0f \x0304rouge\x03\x00\r\n" . ('x' x 550);
        $db->do("INSERT INTO $source VALUES(7,'alice',1000,'alice!id\@host',?,'public',2)", undef, $body);
        is(invoke_1338($entry, $bot, '#test', 'Alice'), '', "$entry $source: legacy text lookup completes");
        my $text = $wire[-1][2] // '';
        unlike($text, qr/[\x00-\x1f\x7f]/, "$entry $source: legacy body cannot inject formatting or controls");
        unlike($text, qr/x{250}/, "$entry $source: legacy body uses the same display bound as USER_SEEN");
        like($text, qr/Café rouge/, "$entry $source: readable Unicode content survives cleanup");
    }
    for my $raise (0, 1) {
        for my $wild (0, 1) {
            for my $stage (qw(prepare execute fetch partial)) {
                next if $stage eq 'partial' && !$wild;
                my ($bot, $db) = setup_1338(raise => $raise);
                stored_1338($db, 'alice', 'PERSISTED_PARTIAL');
                stored_1338($db, 'alina', 'SECOND_PARTIAL');
                $db->{private_mb962_fault} = "seen.$stage";
                is(invoke_1338($entry, $bot, '#test', $wild ? 'Al*' : 'Alice'), '',
                    "$entry RaiseError=$raise wildcard=$wild $stage: SQL error is contained");
                is_deeply(\@wire, [['notice', 'Operator', 'Database error.']],
                    "$entry RaiseError=$raise wildcard=$wild $stage: SQL failure is neither absence nor a partial result");
                ok(!@logs, "$entry RaiseError=$raise wildcard=$wild $stage: failed lookup is not logged as success");
            }
        }
        for my $stage (qw(prepare execute fetch)) {
            my ($bot, $db) = setup_1338(raise => $raise, cached => 1);
            stored_1338($db, 'alice', 'CONFIRMED_LAST_MESSAGE');
            $db->{private_mb962_fault} = "activity.$stage";
            is(invoke_1338($entry, $bot, '#test', 'Alice'), '', "$entry RaiseError=$raise activity $stage: optional read cannot abort command");
            my $text = @wire ? $wire[-1][2] : '';
            like($text, qr/CONFIRMED_LAST_MESSAGE/, "$entry RaiseError=$raise activity $stage: confirmed seen result survives");
            unlike($text, qr/msg in last 24h/, "$entry RaiseError=$raise activity $stage: no unverified activity count");
        }
    }
}

# MB1308: online identity follows the connected server's advertised mapping.
{
    package MB1308::IRC;
    sub isupport { $_[1] eq 'CASEMAPPING' ? $_[0]{mapping} : undef }
}
for my $row (
    ['rfc1459','Te[u]K','te{u}k',1],
    ['strict-rfc1459','Te[u]K','te{u}k',1],
    ['ascii','Te[u]K','te{u}k',0],
    ['rfc1459','Te^K','te~k',1],
    ['strict-rfc1459','Te^K','te~k',0],
    ['ascii','Te^K','te~k',0],
    [undef,'Te[u]K','te{u}k',0],
) {
    my ($mapping,$online,$query,$match)=@$row;
    my ($bot,$db)=setup_1338();
    $bot->{irc}=bless {mapping=>$mapping},'MB1308::IRC';
    $bot->{online}={'#test'=>[$online],'#elsewhere'=>[$query]};
    is(invoke_1338('Mediabot::Users::Seen',$bot,'#test',$query),'','mapped online lookup completes');
    my $text=join(' ',map {$_->[2]} @wire);
    is($text =~ /currently online/ ? 1:0,$match,'online nickname equivalence respects server mapping without widening channel scope');
    is(scalar(grep {/FROM USER_SEEN/} @{$db->{private_mb962_sql}}),$match?0:1,'only a confirmed online identity bypasses stored history');
}
for my $mapping ('rfc1459','strict-rfc1459','ascii',undef) {
    my ($bot,$db)=setup_1338();
    $bot->{irc}=bless {mapping=>$mapping},'MB1308::IRC';
    $bot->{online}={'#[Room]'=>['Alice'],'#unrelated'=>['Alice']};
    is(invoke_1338('Mediabot::Users::Seen',$bot,undef,'ALICE','#{room}'),'','explicit channel lookup completes');
    my $match=defined($mapping) && $mapping ne 'ascii';
    is_deeply(\@wire,$match ? [['notice','Operator','Alice is currently online on #[Room].']]
        : [['notice','Operator','Channel unavailable.']],
        'channel equivalence uses the same mapping, preserves displayed spelling and keeps private replies private');
}
# MB1324: short character strings can still exceed the byte budget.
for my $source ('USER_SEEN','CHANNEL_LOG','history.CHANNEL_LOG_ARCHIVE') {
    # MB1343: IRC colour parameters are ASCII digits, never Unicode numbers.
    for my $case (["\x03١٢ euros", '١٢ euros'],
                  ["\x03１２ euros", '１２ euros'],
                  ["\x0304,١٢ euros", ',١٢ euros'],
                  ["\x031٢ euros", '٢ euros'],
                  ["\x0304,00rouge\x03", 'rouge'],
                  ["\x04FF0000rouge\x04", 'rouge'],
                  ["\x04aAbBcC,102030Café\x0f", 'Café'],
                  ["bon\x04A1B2C3jour", 'bonjour'],
                  ['code A1B2C3,102030', 'code A1B2C3,102030'],
                  ["avant\x04ABC après", 'avant ABC après'],
                  ['é' x 120, 'é' x 100 . '...'],
                  ['🌟' x 80, '🌟' x 50 . '...'],
                  ['é' x 100, 'é' x 100], ['0','0'],
                  ['a' x 201, 'a' x 200 . '...']) {
        my ($body,$expected)=@$case;
        my ($bot,$db)=setup_1338(cached=>1);
        if ($source eq 'USER_SEEN') { stored_1338($db,'alice',$body) }
        else { $db->do("INSERT INTO $source VALUES(7,'alice',1000,'alice!id\@host',?,'public',2)",undef,$body) }
        is(invoke_1338('Mediabot::Users::Seen',$bot,'#test','Alice'),'','Unicode excerpt lookup completes');
        my ($excerpt)=($wire[-1][2] // '') =~ /saying: (.*?)(?: \[\d+ msg in last 24h\])?\z/;
        is($excerpt,$expected,"$source preserves whole characters within the excerpt budget");
        ok(defined($excerpt) && length(encode('UTF-8',$excerpt)) <= 203,
            'excerpt respects 200-byte content budget plus optional three-byte suffix');
        is_deeply([@{$wire[-1]}[0,1]],['public','#test'],'excerpt stays on the requested channel');
    }
}
1;
