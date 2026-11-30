use strict;
use warnings;

{
    package HelpPublicCommandsTestDB;

    sub prepare {
        my ($db, $sql) = @_;
        my $query = $sql =~ /SELECT 1 FROM PUBLIC_COMMANDS/ ? 'existence'
            : $sql =~ /FROM PUBLIC_COMMANDS PC/ ? 'details'
            : $sql =~ /SELECT nickname FROM USER/ ? 'author'
            : die "Unexpected query for command help";
        my $fault = $db->{faults}{$query} // '';
        die 'prepare failed' if $fault eq 'prepare throws';
        return undef if $fault eq 'prepare fails';

        my $row = $db->{rows}{$query};
        if ($query eq 'existence' && $sql =~ /\bactive\b/i) {
            $row = undef if !$db->{rows}{details}{active};
        }
        my $sth = bless { fault => $fault, row => $row }, 'HelpPublicCommandsTestSTH';
        $db->{statements}{$query} = $sth;
        return $sth;
    }

    package HelpPublicCommandsTestSTH;

    sub execute {
        my ($sth, $bind) = @_;
        $sth->{bind} = $bind;
        die 'execute failed' if $sth->{fault} eq 'execute throws';
        return undef if $sth->{fault} eq 'execute fails';
        return $sth->{row} ? 1 : '0E0';
    }

    sub fetchrow_hashref {
        my ($sth) = @_;
        $sth->{fetched}++;
        die 'fetch failed' if $sth->{fault} eq 'fetch throws';
        return undef if $sth->{fault} eq 'fetch fails';
        return $sth->{row};
    }

    sub fetchrow_array {
        my ($sth) = @_;
        my $row = $sth->fetchrow_hashref();
        return $row ? values %$row : ();
    }

    sub err { return $_[0]{fault} eq 'fetch fails' ? 2013 : undef }

    sub finish {
        $_[0]{finished}++;
        return 1;
    }
}

return sub {
    my ($assert) = @_;
    require Mediabot::Mediabot;

    my @notices;
    no warnings qw(redefine once);
    local *Mediabot::botNotice = sub { push @notices, $_[2]; return 1 };
    local *Mediabot::DBCommands::botNotice = sub { push @notices, $_[2]; return 1 };
    local *Mediabot::DBCommands::logBot = sub {};

    my $new_db = sub {
        my (%faults) = @_;
        return bless {
            faults => \%faults,
            statements => {},
            rows => {
                existence => { '1' => 1 },
                details => { active => 0, id_user => 7, action => 'PRIVMSG %c Bonjour' },
                author => { nickname => 'Alice' },
            },
        }, 'HelpPublicCommandsTestDB';
    };
    my $ask = sub {
        my ($db, $command, $arg) = @_;
        @notices = ();
        my $bot = Mediabot->new({ dbh => $db });
        $bot->mbCommandPublic(undef, '#test', 'Reader', 0, $command, $arg);
        return join "\n", @notices;
    };
    my $error = 'Database error while reading command.';

    $assert->is($ask->(undef, 'help', 'fixturecmd'), $error,
        'dynamic help without a database reports that the read failed');
    $assert->like($ask->(undef, 'help', 'stats'), qr/^Internal command: stats\b/,
        'built-in help remains available while the database is down');

    for my $query (qw(existence details)) {
        for my $fault ('prepare fails', 'prepare throws', 'execute fails', 'execute throws',
                       'fetch fails', 'fetch throws') {
            my $db = $new_db->($query => $fault);
            $assert->is($ask->($db, 'help', 'fixturecmd'), $error,
                "help reports a single database notice when $query $fault");
            my $sth = $db->{statements}{$query};
            next if $fault =~ /^prepare /;
            $assert->is($sth->{finished} // 0, 1,
                "help finishes the $query statement when $fault");
            if ($fault =~ /^execute /) {
                $assert->is($sth->{fetched} // 0, 0,
                    "help skips fetching $query when $fault");
            }
        }
    }

    my $missing = $new_db->();
    delete $missing->{rows}{existence};
    $assert->like($ask->($missing, 'help', 'fixturecmd'),
        qr/^No internal help or PUBLIC_COMMANDS entry found for 'fixturecmd'\./,
        'a successful lookup without a row retains the unknown help message');
    $assert->ok(!$missing->{statements}{details}, 'unknown commands skip the details query');

    my $show_failed = $new_db->(details => 'fetch fails');
    $assert->is($ask->($show_failed, 'showcmd', 'fixturecmd'), $error,
        'showcmd also reports a failed details read');
    my $show_missing = $new_db->();
    delete $show_missing->{rows}{details};
    $assert->is($ask->($show_missing, 'showcmd', 'fixturecmd'),
        'fixturecmd command does not exist', 'showcmd retains its normal missing command message');

    my $held = $new_db->();
    my $help = $ask->($held, 'help', 'fixturecmd');
    $assert->like($help, qr/Command : fixturecmd Author : Alice/, 'help displays the stored command');
    $assert->like($help, qr/Status : on hold/, 'held commands retain help');
    $assert->is($held->{statements}{existence}{bind}, 'fixturecmd',
        'help binds the command name to the existence query');

    my $author_down = $new_db->(author => 'fetch throws');
    $help = $ask->($author_down, 'help', 'fixturecmd');
    $assert->like($help, qr/Command : fixturecmd Author : Unknown/,
        'command details remain available when the author lookup fails');
    $assert->like($help, qr/Status : on hold/, 'author lookup failure retains the stored status');
    $assert->is($author_down->{statements}{author}{finished} // 0, 1,
        'author lookup finishes the statement after a read exception');
};
