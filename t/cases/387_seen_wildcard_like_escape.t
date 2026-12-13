# t/cases/387_seen_wildcard_like_escape.t
use strict;
use warnings;
use FindBin qw($Bin);
use File::Spec;

{
    package MB1442::SeenDB;
    sub prepare {
        my ($db, $sql) = @_;
        return $db->failure if $db->{fault} eq 'prepare';
        my @rows = @{ $db->{rows} };
        splice @rows, 1 if $sql =~ /WHERE nick = \?/ && @rows > 1;
        return $db->{cursor} = bless { db => $db, rows => \@rows, fetched => 0 }, 'MB1442::SeenCursor';
    }
    sub failure {
        my ($db) = @_;
        die "private database diagnostic\n" if $db->{raise};
        return undef;
    }
    sub ensure_connected { die "database unavailable\n" if $_[0]{fault} eq 'connect'; return $_[0] }

    package MB1442::SeenCursor;
    sub execute { return $_[0]{db}->failure if $_[0]{db}{fault} eq 'execute'; return 1 }
    sub fetchrow_hashref {
        my ($cursor) = @_;
        my $fault = $cursor->{db}{fault};
        if ($fault eq 'first_fetch' || ($fault eq 'later_fetch' && $cursor->{fetched})) {
            $cursor->{error} = 1;
            return $cursor->{db}->failure;
        }
        $cursor->{fetched}++;
        return shift @{ $cursor->{rows} };
    }
    sub err { return $_[0]{error} }
    sub finish { $_[0]{finished}++; delete $_[0]{error}; return 1 }

    package MB1442::SeenOutput;
    sub write { push @{ $_[0] }, $_[1]; return 1 }
}

sub _partyline_seen_for_test {
    my ($target, $fault, $raise, @rows) = @_;
    my $db = bless { fault => $fault, raise => $raise, rows => \@rows }, 'MB1442::SeenDB';
    my $old = bless {fault => '', rows => [@rows]}, 'MB1442::SeenDB';
    my $partyline = bless { bot => { db => $db, dbh => $old } }, 'Mediabot::Partyline';
    my $stream = bless [], 'MB1442::SeenOutput';
    my $ok = eval { $partyline->_cmd_seen($stream, 'session', $target); 1 };
    return ($ok, join('', @$stream), ($db->{cursor} // {})->{finished} // 0);
}

sub _seen_glob_to_like_for_test {
    my ($input) = @_;
    my $out = '';

    for my $ch (split //, lc($input // '')) {
        if    ($ch eq '*') { $out .= '%';  }
        elsif ($ch eq '?') { $out .= '_';  }
        elsif ($ch eq '!') { $out .= '!!'; }
        elsif ($ch eq '%') { $out .= '!%'; }
        elsif ($ch eq '_') { $out .= '!_'; }
        else               { $out .= $ch;  }
    }

    return $out;
}

my $case = sub {
    my ($assert) = @_;

    my @cases = (
        ['teu*',          'teu%'],
        ['te?k',          'te_k'],
        ['bob_*',         'bob!_%'],
        ['__user__*',     '!_!_user!_!_%'],
        ['a%b*',          'a!%b%'],
        ['with!bang*',    'with!!bang%'],
        ['MIXED_Case*',   'mixed!_case%'],
        ['literal_%?*',   'literal!_!%_%'],
    );

    for my $c (@cases) {
        my ($in, $want) = @$c;
        my $got = _seen_glob_to_like_for_test($in);
        $assert->($got eq $want, "glob '$in' -> LIKE '$want'");
    }

    my $root = File::Spec->catdir($Bin, '..', '..');

    my $uc_file = File::Spec->catfile($root, 'Mediabot', 'Users', 'Seen.pm');
    open my $ufh, '<', $uc_file
        or do { $assert->(0, "cannot open Users/Seen.pm: $!"); return; };
    my $uc = do { local $/; <$ufh> };
    close $ufh;

    $assert->($uc =~ /mb127-B3: convert IRC glob/, 'mbSeen_ctx contains mb127-B3 escaping comment');
    $assert->($uc =~ /WHERE nick LIKE \? ESCAPE '!' AND channel = \?/, 'mbSeen_ctx channel wildcard query uses ESCAPE');
    $assert->($uc =~ /WHERE nick LIKE \? ESCAPE '!'\s+ORDER BY seen_at DESC LIMIT 5/s, 'mbSeen_ctx global wildcard query uses ESCAPE');

    my $pl_file = File::Spec->catfile($root, 'Mediabot', 'Partyline.pm');
    my $pc_file = File::Spec->catfile($root, 'Mediabot', 'Partyline', 'Commands.pm');
    open my $pfh, '<', $pl_file
        or do { $assert->(0, "cannot open Partyline.pm: $!"); return; };
    my $pl = do { local $/; <$pfh> };
    close $pfh;
    open my $pcfh, '<', $pc_file
        or do { $assert->(0, "cannot open Partyline/Commands.pm: $!"); return; };
    $pl .= "\n" . do { local $/; <$pcfh> };
    close $pcfh;

    $assert->($pl =~ /mb94-B1 \/ mb127-B3: support wildcard/, 'Partyline .seen contains mb127-B3 escaping comment');
    $assert->($pl =~ /FROM USER_SEEN WHERE nick LIKE \? ESCAPE '!'/, 'Partyline .seen wildcard query uses ESCAPE');

    require Mediabot::Partyline;
    {
        my $old = bless {fault => '', rows => []}, 'MB1442::SeenDB';
        my $owner = bless {fault => 'connect'}, 'MB1442::SeenDB';
        my $stream = bless [], 'MB1442::SeenOutput';
        my $party = bless {bot => {db => $owner, dbh => $old}}, 'Mediabot::Partyline';
        my $ok = eval { $party->_cmd_purgereminders($stream, 'session'); 1 };
        $assert->($ok && !$old->{cursor} && join('', @$stream) eq "DB unavailable.\r\n",
            'MB1654 a failed reconnect cannot purge reminders on the prior handle');
    }
    my $first = { nick => 'alice', channel => '#example', event_type => 'message',
        seen_at => '2026-11-28 23:15:00', last_msg => 'hello' };
    my $second = { nick => 'alicia', channel => '#other', event_type => 'join',
        seen_at => '2026-11-28 23:10:00' };
    for my $target ('Alice', 'ali*') {
        my $wildcard = $target =~ /\*/;
        for my $raise (0, 1) {
            my @faults = qw(connect prepare execute first_fetch);
            push @faults, 'later_fetch' if $wildcard;
            for my $fault (@faults) {
                my ($ok, $output, $finished) = _partyline_seen_for_test($target, $fault, $raise, $first, $second);
                $assert->($ok && $output eq "DB error.\r\n"
                    && $finished == ($fault =~ /\A(?:connect|prepare)\z/ ? 0 : 1),
                    "Partyline .seen $target handles $fault with RaiseError=$raise");
            }
        }
        my ($ok, $output, $finished) = _partyline_seen_for_test($target, '', 1);
        my $empty = $wildcard ? "No nicks matching 'ali*'.\r\n" : "Alice: not found in seen log.\r\n";
        $assert->($ok && $output eq $empty && $finished == 1, "Partyline .seen $target reports a confirmed empty read");
        ($ok, $output, $finished) = _partyline_seen_for_test($target, '', 1, $first, $second);
        my $found = $wildcard ? $output =~ /alice.*#example.*alicia.*#other/s
            : $output eq "Alice last seen 2026-11-28 23:15:00 on #example (message) saying: \"hello\"\r\n";
        $assert->($ok && $found && $finished == 1, "Partyline .seen $target returns the complete result");
    }
};

if (caller) {
    return $case;
}

my $tests = 0;
my $fail  = 0;

my $assert = sub {
    my ($ok, $name) = @_;
    $tests++;
    $name = 'unnamed assertion' unless defined $name && $name ne '';

    if ($ok) {
        print "ok $tests - $name\n";
    }
    else {
        print "not ok $tests - $name\n";
        $fail++;
    }
};

$case->($assert);
print "1..$tests\n";
exit($fail ? 1 : 0);
