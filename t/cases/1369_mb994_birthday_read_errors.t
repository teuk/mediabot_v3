use strict;
use warnings;
use utf8;
use Test::More;
use DBI;
use Storable qw(dclone);
BEGIN {
    $ENV{TZ} = 'UTC'; require POSIX; POSIX::tzset(); require Time::Local;
    $MB994::now = Time::Local::timegm(0,0,12,28,9,2026);
    *CORE::GLOBAL::time = sub () { $MB994::now };
    *CORE::GLOBAL::localtime = sub (;$) { CORE::localtime(@_ ? $_[0] : $MB994::now) };
}
use Mediabot::Mediabot;
use Mediabot::Context;
binmode Test::More->builder->output, ':encoding(UTF-8)';
binmode Test::More->builder->failure_output, ':encoding(UTF-8)';
{
    package MB994::DBI; our @ISA = ('DBI');
    package MB994::DBI::db; our @ISA = ('DBI::db');
    sub prepare {
        my ($db, $sql, @rest) = @_;
        my $read = $sql =~ /SELECT\s+(?:birthday|nickname,\s*birthday)\s+FROM\s+USER/i;
        return $db->set_err(1,'private birthday prepare detail')
            if $read && ($db->{private_fault}//'') eq 'prepare';
        my $sth = $db->SUPER::prepare($sql, @rest);
        $sth->{private_read} = $read ? 1 : 0 if $sth;
        return $sth;
    }
    package MB994::DBI::st; our @ISA = ('DBI::st');
    sub execute {
        my ($sth, @bind) = @_;
        $sth->{private_fetched} = 0;
        return $sth->set_err(1,'private birthday execute detail')
            if $sth->{private_read} && ($sth->{Database}{private_fault}//'') eq 'execute';
        return $sth->SUPER::execute(@bind);
    }
    sub fetchrow_hashref {
        my ($sth, @rest) = @_;
        my $fault = $sth->{Database}{private_fault}//'';
        return $sth->set_err(1,'private birthday fetch detail')
            if $sth->{private_read} && ($fault eq 'fetch_first'
                || ($fault eq 'fetch_after_one' && $sth->{private_fetched}));
        my $row = $sth->SUPER::fetchrow_hashref(@rest);
        $sth->{private_fetched}++ if $row;
        return $row;
    }
    sub finish {
        my ($sth) = @_;
        if ($sth->{private_read}) {
            $sth->{Database}{private_finished}++;
            die "private cleanup detail\n" if $sth->{Database}{private_cleanup_failure};
        }
        return $sth->SUPER::finish;
    }
    package MB994::Owner;
    sub ensure_connected { return $_[0]{current} }
    package MB994::Log;
    sub log {
        push @{$_[0]{entries}}, [@_[1,2]];
        die "private logger detail\n" if $_[0]{fail};
        return 1;
    }
    package MB994::Channel;
    sub auto_join { $_[0]{auto_join} }
}
$INC{'MB994/DBI.pm'} = __FILE__;
my (@wire, @audit, @warnings);
local $SIG{__WARN__} = sub { push @warnings, @_ };
no warnings qw(redefine once);
local *Mediabot::UserCommands::botNotice = sub { push @wire, ['notice',$_[1],$_[2]]; 1 };
local *Mediabot::UserCommands::botPrivmsg = sub { push @wire, ['public',$_[1],$_[2]]; 1 };
local *Mediabot::UserCommands::logBot = sub { push @audit, [@_[2..$#_]]; 1 };
sub setup_1369 {
    my ($raise) = @_;
    my $db = DBI->connect('dbi:SQLite:dbname=:memory:','','',
        {RootClass=>'MB994::DBI',RaiseError=>$raise,PrintError=>0,AutoCommit=>1,sqlite_unicode=>1});
    $db->do('CREATE TABLE USER(id_user INTEGER PRIMARY KEY,nickname TEXT,birthday TEXT)');
    $db->do('INSERT INTO USER VALUES(?,?,?)', undef, @$_) for
        [1,'Alice','1990-10-28'], [2,'Bob',undef], [3,'Zoé','11-02'],
        [4,'Far','12-05'], [5,'Broken','invalid'];
    my $bot = Mediabot->new({}); $bot->{dbh} = $db;
    $bot->{logger} = bless {entries=>[]}, 'MB994::Log';
    return ($bot,$db);
}
sub rows_1369 { $_[0]->selectall_arrayref('SELECT * FROM USER ORDER BY id_user') }
sub invoke_1369 {
    my ($bot, $args, $channel) = @_;
    @wire = (); @audit = ();
    my $ctx = Mediabot::Context->new(bot=>$bot,nick=>'Caller',channel=>$channel,
        command=>'birthday',args=>$args);
    my $ok = eval { $bot->command_registry->handler_for('birthday','public')->($ctx); 1 };
    return $ok ? '' : "$@";
}
for my $arg ('Alice','next') {
    my ($bot,$db)=setup_1369(1);
    $bot->{db}=bless {},'MB994::Owner';
    my $error=invoke_1369($bot,[$arg],'#test');
    is_deeply([$error,\@wire],['',[['notice','Caller','Database error.']]],
        "$arg: unavailable owner blocks reads from the old handle");
    $bot->{db}{current}=delete $bot->{dbh};
    $error=invoke_1369($bot,[$arg],'#test');
    is($error,'',"$arg: replacement handle is usable");
    like($wire[0][2],qr/Alice's birthday|Upcoming birthdays/,"$arg: normal output resumes");
}
for my $raise (0,1) {
    for my $case (['Alice','prepare'], ['Alice','execute'], ['Alice','fetch_first'],
                  ['next','prepare'], ['next','execute'], ['next','fetch_first'],
                  ['next','fetch_after_one']) {
        my ($arg, $fault) = @$case;
        my ($bot,$db) = setup_1369($raise); my $before = rows_1369($db);
        $db->{private_fault} = $fault;
        my $error = invoke_1369($bot, [$arg], '#test');
        $db->{private_fault} = '';
        my $operation = $arg eq 'next' ? '_birthday_next_ctx' : 'userBirthday_ctx';
        is_deeply([$error, \@wire, \@audit, $bot->{logger}{entries},
                   $db->{private_finished}//0, rows_1369($db)],
            ['', [['notice','Caller','Database error.']], [],
             [[1,"$operation() database read failed."]], $fault eq 'prepare' ? 0 : 1, $before],
            "RaiseError=$raise $arg/$fault: no exception, false absence, partial list or data change");
    }
}
{
    my ($bot,$db) = setup_1369(1); my $before = rows_1369($db); my @actual;
    for my $case (['Alice','#test'], ['Alice',undef], ['Bob','#test'], ['Missing','#test'], ['next','#test']) {
        my ($arg,$channel) = @$case;
        my $error = invoke_1369($bot, [$arg], $channel);
        push @actual, [$error, dclone(\@wire), dclone(\@audit)];
    }
    my $after_reads = rows_1369($db);
    $db->do('UPDATE USER SET birthday=NULL');
    my $error = invoke_1369($bot, ['next'], '#test');
    push @actual, [$error, dclone(\@wire), dclone(\@audit)];
    is_deeply([\@actual,$after_reads], [[
        ['', [['public','#test',"Alice's birthday is 1990-10-28"]], []],
        ['', [['notice','Caller',"Alice's birthday is 1990-10-28"]], []],
        ['', [['public','#test','User Bob has no defined birthday.']], []],
        ['', [['public','#test','Unknown user Missing']], []],
        ['', [['notice','Caller','Upcoming birthdays in the next 30 days:'],
              ['notice','Caller','  Alice : 1990-10-28 (today)'],
              ['notice','Caller','  Zoé : 11-02 (in 5d)']], []],
        ['', [['notice','Caller','No upcoming birthdays in the next 30 days.']], []],
    ],$before], 'confirmed reads preserve data, public/private lookup, null birthday, absence and the calendar window');
}
{
    my ($bot,$db) = setup_1369(1); my $before = rows_1369($db);
    $db->{private_fault} = 'fetch_after_one'; $db->{private_cleanup_failure} = 1;
    $bot->{logger}{fail} = 1;
    my $error = invoke_1369($bot, ['next'], '#test'); $db->{private_fault} = '';
    is_deeply([$error, \@wire, \@audit, rows_1369($db)],
        ['', [['notice','Caller','Database error.']], [], $before],
        'cleanup and logger failures cannot hide a failed read or publish its partial result');
}
{
    local $MB994::now = Time::Local::timegm(0,0,12,28,1,2026);
    my ($bot,$db) = setup_1369(1);
    $db->do('DELETE FROM USER');
    my @birthdays = (
        ['Ada','2000-02-29'], ['Ann','02-29'], ['Bert','02-28'],
        ['Century','1900-02-29'], ['Malformed','about-02-28'], ['March','03-01'],
    );
    $db->do('INSERT INTO USER(nickname,birthday) VALUES(?,?)', undef, @$_) for @birthdays;
    my $before = rows_1369($db);
    my $error = invoke_1369($bot, ['next'], '#test');
    is_deeply([$error, \@wire], ['', [
        ['notice','Caller','Upcoming birthdays in the next 30 days:'],
        ['notice','Caller','  Ada : 2000-02-29 (today)'],
        ['notice','Caller','  Ann : 02-29 (today)'],
        ['notice','Caller','  Bert : 02-28 (today)'],
        ['notice','Caller','  March : 03-01 (in 1d)'],
    ]], 'birthday next ignores an impossible stored birth year and keeps valid leap-day observances');

    my @announcements;
    local *Mediabot::Helpers::botPrivmsg = sub { push @announcements, [@_[1,2]]; 1 };
    $bot->{channels} = {
        '#test' => bless({auto_join=>1}, 'MB994::Channel'),
        '#other' => bless({auto_join=>0}, 'MB994::Channel'),
    };
    $bot->check_birthdays_today();
    is_deeply(
        [sort map { my ($who) = $_->[1] =~ /\AHappy Birthday, ([^!]+)!/; "$_->[0]:" . ($who // '') } @announcements],
        ['#test:Ada','#test:Ann','#test:Bert'],
        'daily announcements reject malformed date suffixes and impossible birth years');
    is_deeply(rows_1369($db), $before, 'birthday reads preserve stored values for later correction');
}
{
    my @announcements;
    local *Mediabot::Helpers::botPrivmsg = sub { push @announcements, [@_[1,2]]; 1 };
    for my $raise (0, 1) {
        my ($bot, $db) = setup_1369($raise);
        $db->do('INSERT INTO USER VALUES(?,?,?)', undef, 6, 'Diana', '10-28');
        $bot->{channels} = { '#test' => bless({auto_join=>1}, 'MB994::Channel') };
        my $before = rows_1369($db);
        for my $fault (qw(prepare execute fetch_first fetch_after_one)) {
            @announcements = ();
            $bot->{logger}{entries} = [];
            $db->{private_finished} = 0;
            $db->{private_fault} = $fault;
            my $ok = eval { $bot->check_birthdays_today(); 1 };
            my $error = $@;
            $db->{private_fault} = '';
            is_deeply([$ok, $error, \@announcements, $bot->{logger}{entries},
                       $db->{private_finished}, rows_1369($db)],
                [1, '', [], [[1, 'check_birthdays_today() database read failed.']],
                 $fault eq 'prepare' ? 0 : 1, $before],
                "RaiseError=$raise daily/$fault contains the error before publishing");
        }
        @announcements = ();
        $bot->check_birthdays_today();
        is_deeply([sort map { my ($who) = $_->[1] =~ /\AHappy Birthday, ([^!]+)!/; "$_->[0]:" . ($who // '') } @announcements],
            ['#test:Alice', '#test:Diana'],
            "RaiseError=$raise complete daily lookup can publish after a failed lookup");
    }
}
is_deeply(\@warnings, [], 'birthday reads emit no warnings');
my $digits_probe=do './t/lib/MB1287BirthdayDigits.pl' or die $@||$!;
$digits_probe->();
done_testing;
