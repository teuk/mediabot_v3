# MB754 — mixed quote commands use only detached read/write facades.

use strict;
use warnings;
use utf8;
use Encode qw(encode_utf8);

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib", "$Bin/../..", "$Bin/../../plugins/quotes-v3/lib";
}

return sub {
    my ($assert) = @_;
    require Mediabot::PluginContext;
    require Mediabot::Plugin::InvocationV3;
    require Mediabot::Plugin::PrincipalV3;
    require Mediabot::Plugin::QuoteRecordV3;
    require Quotes;

    my (@reads, @writes, @replies, @notices, @matches);
    my $recall_result = { ok => 1, status => 'recalled', id => 41 };
    my $authority = Mediabot::PluginContext->new(
        plugin => 'quotes-v3',
        requested => [qw(data.quotes.read data.quotes.write irc.reply irc.notice)],
        granted => [qw(data.quotes.read data.quotes.write irc.reply irc.notice)],
        quotes_read_sink => sub {
            my ($invocation, $operation, $args) = @_;
            push @reads, [$operation, { %$args }];
            return { ok => 1, record =>
                Mediabot::Plugin::QuoteRecordV3->new(
                    id => 41, text => 'Alohomora', author => 'Luna',
                    author_id => 7, created_at => '2026-09-20 20:00:00', hits => 3) }
                if $operation eq 'by_id' || $operation eq 'random';
            return { ok => 1, count => 4 } if $operation eq 'count';
            return { ok => 1, records => \@matches } if $operation eq 'search';
            die "unexpected read $operation";
        },
        quotes_write_sink => sub {
            my ($invocation, $operation, $args) = @_;
            push @writes, [$operation, { %$args }];
            return { ok => 1, status => 'created', id => 91 }
                if $operation eq 'add';
            return { ok => 1, status => 'deleted', id => $args->{id} }
                if $operation eq 'delete';
            return $recall_result if $operation eq 'recall';
            die "unexpected write $operation";
        },
    );
    my $principal = Mediabot::Plugin::PrincipalV3->new(
        authenticated => 1, user_id => 7, account => 'Luna',
        global_level => 'user', channel_level => 0);
    my $invoke = sub {
        my ($command, $args, $channel) = @_;
        return Mediabot::Plugin::InvocationV3->new(
            nick => 'Luna_', channel => ($channel // '#development'), command => $command,
            args => $args, source => 'public', is_private => 0,
            authority => $authority, activation => 'on', config => {},
            principal => $principal,
            reply_sink => sub { push @replies, $_[0]; 1 },
            notice_sink => sub { push @notices, $_[0]; 1 },
        );
    };
    my $plugin = Mediabot::Plugin::Quotes->new(context => $authority);

    $plugin->command_q($authority,
        $invoke->('q', ['add', 'Alohomora']));
    $assert->is($writes[-1][0], 'add',
        'q add crosses only the approved add operation');
    $assert->is($writes[-1][1]{text}, 'Alohomora',
        'q add passes only bounded quote text');
    $assert->is($replies[-1], "(Luna) done. (id: \x0291\x02)",
        'created rendering preserves account attribution and bold id');

    for my $route (['q', 'add'], ['q', 'A'], ['quote', 'ADD']) {
        my ($command, $verb) = @$route;
        my $handler = "command_$command";
        my $label = "$command $verb";
        my $text = '🦉' x 512;
        my $before = scalar @writes;
        $plugin->$handler($authority, $invoke->($command, [$verb, encode_utf8($text)]));
        $assert->is(scalar @writes, $before + 1, "$label writes the complete quote once");
        $assert->is($writes[-1][1]{text}, $text,
            "$label accepts 512 characters without charging the subcommand");

        my $visible = scalar @replies;
        my $private = scalar @notices;
        $plugin->$handler($authority, $invoke->($command, [$verb, $text . 'x']));
        $assert->is(scalar @writes, $before + 1, "$label rejects 513 characters before writing");
        $assert->is(scalar @replies, $visible, "$label never confirms a partial quote");
        $assert->is(scalar @notices, $private + 1, "$label sends one length notice");
        $assert->is($notices[-1], 'Quote text too long (max 512 chars).',
            "$label preserves the historical length message");
    }

    $plugin->command_q($authority, $invoke->('q', ['add', 'add', '|', 'Café', encode_utf8('☕')]));
    $assert->is($writes[-1][1]{text}, 'add | Café ☕',
        'only the first add token is removed and literal separators survive');

    for my $verb (qw(del d view v)) {
        my $syntax = $verb =~ /^d/ ? 'q [del or d] id' : 'q [view or v] id';
        my ($read_count, $write_count, $reply_count) =
            (scalar @reads, scalar @writes, scalar @replies);
        for my $case (
            ['extra id', '41', '42'], ['extra word', '41', 'please'],
            ['missing'], ['zero', '0'], ['noncanonical', '0041'],
            ['mixed digits', "4\x{0661}"], ['trailing newline', "41\n"],
            ['overflow', '18446744073709551616'], ['long token', '9' x 300],
        ) {
            my ($label, @args) = @$case;
            my $before = scalar @notices;
            $plugin->command_q($authority, $invoke->('q', [$verb, @args]));
            $assert->ok(@notices == $before + 1 && $notices[-1] eq $syntax,
                "q $verb $label gives exactly one private syntax notice");
        }
        $assert->is(scalar @reads, $read_count, "invalid q $verb performs no lookup");
        $assert->is(scalar @writes, $write_count, "invalid q $verb never deletes or increments hits");
        $assert->is(scalar @replies, $reply_count, "invalid q $verb stays off the channel");
    }

    my $max_id = '18446744073709551615';
    $plugin->command_q($authority, $invoke->('q', ['D', $max_id]));
    $assert->is($writes[-1][1]{id}, $max_id,
        'the delete alias passes the largest unsigned quote id unchanged');

    $plugin->command_q($authority,
        $invoke->('q', ['view', '41']));
    $assert->is($reads[-1][0], 'by_id',
        'q view crosses the detached read facade');
    $assert->is($writes[-1][0], 'recall',
        'a visible q view records one authorized recall');
    $assert->is($writes[-1][1]{id}, 41,
        'recall is bound to the returned quote id');
    $assert->is($replies[-1], "(Luna) [id: \x0241\x02] Alohomora",
        'q view preserves the historical public rendering');

    for my $outcome ({ ok => 1, status => 'not_found', id => 41 },
                     { ok => 0, error => 'unavailable' }) {
        $recall_result = $outcome;
        for my $args (['v', '41'], ['random']) {
            my $label = 'q ' . $args->[0] . ' ' . ($outcome->{status} // $outcome->{error});
            my ($write_count, $reply_count, $notice_count) =
                (scalar @writes, scalar @replies, scalar @notices);
            $plugin->command_q($authority, $invoke->('q', $args));
            $assert->ok(@writes == $write_count + 1 && $writes[-1][0] eq 'recall'
                && $writes[-1][1]{id} == 41, "$label attempts the recorded id once");
            $assert->ok(@replies == $reply_count + 1
                && $replies[-1] eq "(Luna) [id: \x0241\x02] Alohomora",
                "$label keeps exactly one visible quote");
            $assert->is(scalar @notices, $notice_count, "$label adds no accounting notice");
        }
    }

    $plugin->command_q($authority,
        $invoke->('q', ['del', '41']));
    $assert->is($writes[-1][0], 'delete',
        'q del crosses only the approved delete operation');
    $assert->is($replies[-1], "(Luna) deleted. (id: \x0241\x02)",
        'delete success preserves the historical public rendering');

    $plugin->command_quote($authority,
        $invoke->('quote', ['count']));
    $assert->is($reads[-1][0], 'count',
        'quote count remains a bounded read');
    $assert->is($replies[-1], '#development: 4 quote(s) total',
        'quote count without an author does not count the literal word count');

    # MB1652: use the real 400-byte output guard and detached records.
    my $query = '🦉' x 64;
    my $author = 'é' x 128;
    my $date = '2026-12-13 22:00:00';
    require Config;
    my $wide_ids = $Config::Config{uvsize} >= 8;
    my $stem = $wide_ids ? '1844674407370955160' : '200000000';
    my @ids = map { $stem . $_ } reverse 0 .. 9;
    my $search = sub {
        my ($verb, $channel, $lines) = @_;
        my ($read_count, $write_count, $reply_count, $notice_count) =
            (scalar @reads, scalar @writes, scalar @replies, scalar @notices);
        $plugin->command_q($authority, $invoke->('q', [$verb, $query], $channel));
        $assert->ok(@reads == $read_count + 1 && $reads[-1][1]{query} eq $query,
            "q $verb searches once with the complete UTF-8 query");
        $assert->ok(@writes == $write_count && @notices == $notice_count
            && @replies == $reply_count + $lines,
            "q $verb emits only the expected public replies");
        for my $line (@replies[$reply_count .. $#replies]) {
            $assert->ok(length(encode_utf8($line)) <= 400, "q $verb respects the byte limit");
        }
    };
    my $empty = qq{No quote found matching "$query"};
    my $exact = '#' . ('x' x (400 - length(encode_utf8("$empty on #"))));
    $search->('search', $exact, 1);
    $assert->is($replies[-1], "$empty on $exact", 'an exact 400-byte reply stays intact');
    $search->('s', $exact . 'x', 1);
    $assert->is($replies[-1], $empty, 'one extra byte drops only the redundant channel');

    @matches = map {
        Mediabot::Plugin::QuoteRecordV3->new(
            id => $_, text => $query, author => $author, created_at => $date)
    } (1, reverse @ids);
    $search->('search', '#test', 2);
    my $list = join '|', @ids;
    my $echo = $wide_ids ? qr/🦉+\.\.\./ : qr/\Q$query\E/;
    $assert->like($replies[-2], qr/\A11 quote\(s\) matching "$echo" : \Q$list\E \.\.\.\z/,
        'long summary keeps the count, all ten ranked ids and the continuation marker');
    my $lead = "Best match on $date by $author (id : \x02$ids[0]\x02) ";
    $assert->like($replies[-1], qr/\A\Q$lead\E🦉+\.\.\.\z/,
        'long attribution and bold id survive a character-safe excerpt cut');
    push @matches, ($matches[0]) x 40;
    $search->('s', '#' . ('é' x 127), 1);
    $assert->is($replies[-1], qq{More than 50 quotes matching "$query" — please be more specific :)},
        'the refinement prompt survives a long multibyte channel name');

    $assert->ok(!grep { /(?:DBI|prepare|execute)/ } @replies, @notices,
        'the command surface leaks no database primitive');
};
