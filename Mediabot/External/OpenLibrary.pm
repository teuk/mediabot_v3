package Mediabot::External::OpenLibrary;

use strict;
use warnings;
use utf8;
use feature 'fc';
use JSON::MaybeXS qw(decode_json);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Unicode::Normalize qw(NFC);
use Mediabot::AsyncWorker ();
use Mediabot::External::SearchCommand qw(_query);
use Mediabot::External::URLCodec qw(_uri_escape_bytes);
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::IRC::TextBudget qw(truncate_utf8);

my $endpoint = 'https://openlibrary.org/search.json';
my $cache_limit = 64;

sub _text {
    my ($value, $limit) = @_;
    return unless defined($value) && !ref($value);
    $value =~ s/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/ /g;
    $value =~ s/\s+/ /g;
    $value =~ s/\A | \z//g;
    return length($value) ? truncate_utf8($value, $limit) : undef;
}

sub _book {
    my ($record) = @_;
    return unless ref($record) eq 'HASH' && defined($record->{key}) && !ref($record->{key})
        && $record->{key} =~ m{\A(?:/works/)?(OL[1-9][0-9]{0,14}W)\z};
    my $id = $1;
    my $title = _text($record->{title}, 110);
    return unless defined $title;
    my @authors;
    if (ref($record->{author_name}) eq 'ARRAY') {
        for my $value (@{$record->{author_name}}) {
            my $name = _text($value, 50);
            next unless defined $name;
            push @authors, $name;
            last if @authors == 2;
        }
    }
    my $year = $record->{first_publish_year};
    $year = undef unless defined($year) && !ref($year) && $year =~ /\A[1-9][0-9]{0,3}\z/
        && $year <= (gmtime())[5] + 1901;
    return { title => $title, authors => \@authors, year => $year, id => $id };
}

sub _lookup {
    my ($title, $lang, $agent) = @_;
    require Mediabot::External;
    my $http = Mediabot::External::_make_http(
        agent => $agent, timeout => 6, max_size => 16_384, max_redirect => 0, verify_SSL => 1,
    );
    my $response = $http->get($endpoint . '?title=' . _uri_escape_bytes($title)
        . "&lang=$lang&fields=key,title,author_name,first_publish_year&limit=5");
    return unless $response->{success};
    my $data = eval { decode_json($response->{content}) };
    return unless ref($data) eq 'HASH' && ref($data->{docs}) eq 'ARRAY';
    for my $record (@{$data->{docs}}) {
        my $book = _book($record);
        return $book if $book;
    }
    my $count = $data->{numFound} // $data->{num_found} // '';
    return { empty => 1 } if !@{$data->{docs}} && !ref($count) && "$count" eq '0';
    return;
}

sub _reply {
    my ($ctx, $lang, $book) = @_;
    return $ctx->reply($lang eq 'fr' ? 'Open Library est temporairement indisponible.'
                                  : 'Open Library is temporarily unavailable.') unless $book;
    return $ctx->reply($lang eq 'fr' ? 'Aucun livre trouvé dans Open Library.'
                                  : 'No book found in Open Library.') if $book->{empty};

    my @parts = ("📚 $book->{title}");
    push @parts, join(', ', @{$book->{authors}}) if @{$book->{authors}};
    push @parts, $book->{year} if defined($book->{year});
    push @parts, "https://openlibrary.org/works/$book->{id}";
    return $ctx->reply(join ' · ', @parts);
}

sub _remember {
    my ($cache, $key, $book, $now) = @_;
    if (keys(%$cache) >= $cache_limit) {
        my ($oldest) = sort { $cache->{$a}{stored} <=> $cache->{$b}{stored} || $a cmp $b } keys %$cache;
        delete $cache->{$oldest};
    }
    $cache->{$key} = { stored => $now, expires => $now + ($book->{empty} ? 120 : 900), book => $book };
}

sub dispatch_ctx {
    my ($ctx) = @_;
    my $channel = $ctx->channel;
    return unless defined($channel) && $channel =~ /\A#[^\s,:\x00-\x1f\x7f]{1,79}\z/;
    my $lang = ($ctx->command // '') eq 'book' ? 'en' : 'fr';
    my $title = _query($ctx->args);
    return $ctx->reply_private($lang eq 'fr' ? 'Syntaxe : !livre <titre>' : 'Usage: !book <title>')
        unless defined($title) && $title !~ /[\p{Cc}\p{Cf}]/;
    $title = NFC($title);

    my $bot = $ctx->bot;
    my $state = $bot->{_open_library} //= { cache => {} };
    my $cache = $state->{cache};
    my $key = "$lang\0" . fc($title);
    my $now = clock_gettime(CLOCK_MONOTONIC);
    if (my $cached = $cache->{$key}) {
        return _reply($ctx, $lang, $cached->{book}) if $now < $cached->{expires};
        delete $cache->{$key};
    }

    my $contact = eval { $bot->{conf}->get('openlibrary.CONTACT_EMAIL') } // '';
    my $identified = !ref($contact) && length($contact) <= 120
        && $contact =~ /\A[A-Za-z0-9_.+%-]+\@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\z/;
    my $interval = $identified ? 10 : 60;
    if ($state->{pending} || (defined($state->{last_request}) && $now - $state->{last_request} < $interval)) {
        return $ctx->reply_private($lang eq 'fr' ? 'Open Library : réessaie un peu plus tard.'
                                               : 'Open Library: try again in a moment.');
    }
    my $loop = eval { $bot->getLoop } || $bot->{loop};
    return _reply($ctx, $lang, undef) unless $loop;
    my $agent = 'Mediabot-OpenLibrary/1.0 (+https://github.com/teuk/mediabot_v3)';
    $agent .= " ($contact)" if $identified;

    my $binding = capture_delivery_context($bot, $channel);
    $state->{pending} = 1;
    $state->{last_request} = $now;
    my $finished = 0;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        delete $state->{pending};
        my $book = $result->{ok} ? $result->{value} : undef;
        _remember($cache, $key, $book, clock_gettime(CLOCK_MONOTONIC)) if $book;
        return unless delivery_context_current($bot, $binding);
        _reply($ctx, $lang, $book);
    };
    my $worker = eval { Mediabot::AsyncWorker->start(
        loop => $loop, label => 'open-library', timeout => 8, term_grace => 0.2, max_output => 4096,
        child => sub {
            eval { $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh} };
            eval { $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db} && $bot->{db}{dbh} };
            return _lookup($title, $lang, $agent);
        },
        on_done => $done,
    ) };
    $done->({ ok => 0 }) unless $worker;
    return 1;
}

1;
