use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use lib "$Bin/../..", "$Bin/../lib";
use Test::More;
use Encode qw(encode_utf8);
use JSON::MaybeXS qw(encode_json);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use MB840AsyncFixture qw(fixture pump record_output);
require Mediabot::Mediabot;

{
    package MB1461::HTTP;
    sub get {
        my ($self, $u) = @_;
        return $self->{work} if defined($self->{work}) && $u eq $self->{work_url};
        die 'unexpected search request' unless defined($self->{url}) && $u eq $self->{url};
        return $self->{response};
    }

    package MB1461::Conf;
    sub get { $_[0]{$_[1]} }
}

sub book_bot {
    my ($fixture_bot, undef, $loop) = fixture();
    my $bot = Mediabot->new({});
    @{$bot}{qw(loop irc wit_runtime_state logger out)}
        = @{$fixture_bot}{qw(loop irc wit_runtime_state logger out)};
    return ($bot, $loop);
}

sub payload { return { success => 1, content => encode_json($_[0]) } }

my $prefix = 'https://openlibrary.org/search.json?title=';
my $fields = '&fields=key,title,author_name,first_publish_year,edition_count,number_of_pages_median&limit=5';
my $french_url = $prefix . 'L%E2%80%99%C3%89tranger&lang=fr' . $fields;
my $english_url = $prefix . 'The%20Hobbit&lang=en' . $fields;
my $agent = 'Mediabot-OpenLibrary/1.0 (+https://github.com/teuk/mediabot_v3)';
my $book = { key => '/works/OL1021268W', title => "L’Étranger\x02", author_name => ["Albert\nCamus"], first_publish_year => 1942, edition_count => 18, number_of_pages_median => 192 };
my $hobbit = { key => 'OL27482W', title => 'The Hobbit', author_name => ['J.R.R. Tolkien'], first_publish_year => 1937 };
my $book_reply = '📚 L’Étranger · Albert Camus · 1942 · 192 p. (médiane) · 18 éditions · https://openlibrary.org/works/OL1021268W';

{
    no warnings qw(redefine once);
    local *Mediabot::botPrivmsg = \&record_output;
    local *Mediabot::botNotice = \&record_output;
    my ($url, $response, $expected_agent) = (
        $french_url, payload({ numFound => 2, docs => [{ %$book, key => '//else.invalid/fake' }, $book] }), $agent,
    );
    my ($work, $work_url);
    local *Mediabot::External::_make_http = sub {
        my %opts = @_;
        die 'unexpected transport policy' unless $opts{verify_SSL} && !$opts{max_redirect}
            && $opts{max_size} == (defined($work) ? 65_536 : 16_384) && $opts{agent} eq $expected_agent;
        return bless { url => $url, response => $response, work => $work, work_url => $work_url }, 'MB1461::HTTP';
    };

    my ($bot, $loop) = book_bot();
    ok $bot->commands->has_command('livre', 'public') && $bot->commands->has_command('book', 'public'),
        'Both entry points are in the public registry';
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'livre');
    is_deeply $bot->{out}, [['Reader', 'Syntaxe : !livre [détails] <titre>']], 'Missing title gets channel-safe usage';
    ok !exists($bot->{_open_library}), 'Usage does not allocate worker state';

    @{$bot->{out}} = ();
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'livre', encode_utf8('L’Étranger'));
    ok $bot->{_open_library}{pending}, 'The HTTP lookup starts outside the IRC loop';
    is_deeply $bot->{out}, [], 'No synchronous API response is sent';
    ok pump($loop, sub { !$bot->{_open_library}{pending} }), 'The worker returns its result';
    is_deeply $bot->{out}, [['#test', $book_reply]], 'Accented title, safe URL, author and publication year reach the channel';

    $response = { success => 0, status => 503 };
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'livre', encode_utf8('l’étranger'));
    is_deeply $bot->{out}[-1], ['#test', $book_reply], 'Case-insensitive repeated title is served immediately from the cache';
    ok !$bot->{_open_library}{pending}, 'A cached result starts no worker';
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'livre', encode_utf8("l'étranger"));
    is_deeply $bot->{out}[-1], ['#test', $book_reply],
        'An equivalent apostrophe uses the same cached title during the request cooldown';
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'book', encode_utf8("l'étranger"));
    is_deeply $bot->{out}[-1], ['Other', 'Open Library: try again in a moment.'],
        'The equivalent title still has a separate cache entry for English';
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'livre', 'Dune');
    like $bot->{out}[-1][1], qr/réessaie/, 'Uncached requests share a rate limit';

    ($bot, $loop) = book_bot();
    $url = $english_url;
    $response = payload({ num_found => 1, docs => [$hobbit] });
    $bot->{conf} = bless { 'openlibrary.CONTACT_EMAIL' => 'maintainer@example.test' }, 'MB1461::Conf';
    $expected_agent = "$agent (maintainer\@example.test)";
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'book', 'The', 'Hobbit');
    ok pump($loop, sub { !$bot->{_open_library}{pending} }), 'English command uses the configured API identity';
    is_deeply $bot->{out}, [['#test', '📚 The Hobbit · J.R.R. Tolkien · 1937 · https://openlibrary.org/works/OL27482W']],
        'English command yields a work link with the logged edition-independent year';

    $expected_agent = $agent;
    for my $case (
        [payload({ num_found => 0, docs => [] }), 'No book found in Open Library.', 1],
        [{ success => 0, status => 503 }, 'Open Library is temporarily unavailable.', 0],
        [payload({ numFound => 1, docs => [{ key => '//else.invalid/leak', title => 'Book' }] }),
            'Open Library is temporarily unavailable.', 0],
    ) {
        my ($data, $message, $cache_count) = @$case;
        $response = $data;
        ($bot, $loop) = book_bot();
        $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'book', 'The Hobbit');
        ok pump($loop, sub { !$bot->{_open_library}{pending} }), 'Empty and failed results release the worker';
        is_deeply $bot->{out}, [['#test', $message]], 'No-result feedback is distinct from provider failure';
        is scalar(keys %{$bot->{_open_library}{cache}}), $cache_count, 'Only a confirmed empty result is cached';
    }

    ($bot, $loop) = book_bot();
    $response = payload({ num_found => 1, docs => [$hobbit] });
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'book', 'The Hobbit');
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    ok pump($loop, sub { !$bot->{_open_library}{pending} }), 'The worker releases its slot after part and rejoin';
    is_deeply $bot->{out}, [], 'The reply cannot cross into a new channel generation';

    $work_url = 'https://openlibrary.org/works/OL1021268W.json';
    $work = payload({
        key => '/works/OL1021268W',
        description => { value => '<p>Un *résumé* court.</p> [Quelques mots](https://example.org/page) https://example.org/ignored' },
        subjects => ['Accessible book', 'Roman', 'roman', 'Philosophie', 'Classiques', 'Fourth subject'],
    });
    $url = $french_url;
    $response = payload({ num_found => 1, docs => [$book] });
    ($bot, $loop) = book_bot();
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'livre', encode_utf8('DÉTAILS'), encode_utf8('L’Étranger'));
    ok pump($loop, sub { !$bot->{_open_library}{pending} }, 4), 'A cold detail lookup finishes after a search and work request';
    is_deeply $bot->{out}, [
        ['#test', $book_reply],
        ['#test', 'Extrait du résumé : Un résumé court. Quelques mots · Sujets : Roman, Philosophie, Classiques'],
    ], 'Metadata, a clean excerpt and deduplicated topics are displayed in French';
    @{$bot->{out}} = ();
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'livre', 'details', encode_utf8("l'étranger"));
    is_deeply $bot->{out}, [
        ['#test', $book_reply],
        ['#test', 'Extrait du résumé : Un résumé court. Quelques mots · Sujets : Roman, Philosophie, Classiques'],
    ], 'Details reuse the cached result with an equivalent apostrophe';
    ok !$bot->{_open_library}{pending}, 'The detailed cache hit starts no worker';

    $work_url = 'https://openlibrary.org/works/OL27482W.json';
    $work = payload({ key => '/works/OL27482W',
        description => join(' ', map { "word$_" } 1 .. 27), subjects => ['Fantasy'] });
    $url = $english_url;
    $response = payload({ numFound => 2, docs => [
        { key => 'OL123W', title => 'A Guide to The Hobbit' },
        { %$hobbit, edition_count => 1, number_of_pages_median => 310 },
    ] });
    ($bot, $loop) = book_bot();
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'book', 'details', 'The Hobbit');
    ok pump($loop, sub { !$bot->{_open_library}{pending} }, 4), 'English detail lookup completes';
    like $bot->{out}[0][1], qr/\bworks\/OL27482W\z/, 'Details select the exact title after an approximate result';
    like $bot->{out}[0][1], qr/310 pp[.] [(]median[)] · 1 edition · https:/, 'English metadata uses an explicit median and singular edition';
    like $bot->{out}[1][1], qr/word24… · Subjects: Fantasy$/, 'English excerpt and topics are bounded';
    unlike $bot->{out}[1][1], qr/word25/, 'No more than 24 source words are shown';

    $work = { success => 0, status => 503 };
    ($bot, $loop) = book_bot();
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'book', 'details', 'The Hobbit');
    ok pump($loop, sub { !$bot->{_open_library}{pending} }, 4), 'A failed detail request completes';
    like $bot->{out}[0][1], qr/^📚 The Hobbit/, 'Search metadata survive a failed details endpoint';
    like $bot->{out}[1][1], qr/details are temporarily unavailable/, 'A details outage is distinct from missing catalog fields';
    ok !exists($bot->{_open_library}{cache}{"en\0the hobbit"}{book}{details}), 'Temporary detail failure is not cached as missing';

    $work = payload({ key => '/works/OL27482W', subjects => [] });
    $url = undef;
    $bot->{_open_library}{last_request} = clock_gettime(CLOCK_MONOTONIC) - 61;
    @{$bot->{out}} = ();
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'book', 'details', 'The Hobbit');
    ok pump($loop, sub { !$bot->{_open_library}{pending} }, 4), 'Retry reads only the work because search metadata are cached';
    is $bot->{out}[1][1], 'The catalog has no summary or subjects.', 'A confirmed empty work differs from an outage';
    ok exists($bot->{_open_library}{cache}{"en\0the hobbit"}{book}{details}), 'A valid empty work can be cached';

}

{
    my $similar = { key => 'OL100W', title => 'Guide de L’Étranger' };
    my $exact = { key => 'OL200W', title => "L'E\x{301}TRANGER" };
    my $http = bless { url => $french_url,
        response => payload({ numFound => 2, docs => [$similar, $exact] }) }, 'MB1461::HTTP';
    is Mediabot::External::OpenLibrary::_search($http, 'L’Étranger', 'fr')->{id}, 'OL200W',
        'Exact title matching tolerates case, decomposed accents and apostrophe style';

    $http->{response} = payload({ numFound => 2, docs => [
        $similar, { key => 'OL201W', title => 'Lire L’Étranger' },
    ] });
    is Mediabot::External::OpenLibrary::_search($http, 'L’Étranger', 'fr')->{id}, 'OL100W',
        'If there is no exact title, the first valid result retains provider order';

    my $long_prefix = 'café ' x 23;
    my $long_title = $long_prefix . 'volume deux';
    $http->{url} = $prefix . Mediabot::External::URLCodec::_uri_escape_bytes($long_title)
        . '&lang=fr' . $fields;
    $http->{response} = payload({ numFound => 2, docs => [
        { key => 'OL300W', title => $long_prefix . 'volume un' },
        { key => 'OL301W', title => $long_title },
    ] });
    is Mediabot::External::OpenLibrary::_search($http, $long_title, 'fr')->{id}, 'OL301W',
        'Titles with identical IRC previews are compared in full';
}

{
    my %cache = map { $_ => { stored => $_, expires => 900 + $_ } } 1 .. 64;
    Mediabot::External::OpenLibrary::_remember(\%cache, 'new', $hobbit, 65);
    is scalar(keys %cache), 64, 'The per-instance cache is bounded';
    ok !exists($cache{1}), 'The oldest entry is evicted';
    is $cache{new}{expires}, 965, 'A hit is cached for fifteen minutes';
}

{
    my $work_key = '/works/OL1021268W';
    my $http = bless { work_url => "https://openlibrary.org$work_key.json" }, 'MB1461::HTTP';
    for my $example (
        ['<p>Premier paragraphe.</p><P class="suite">Deuxième paragraphe.</P>',
            'Premier paragraphe. Deuxième paragraphe.', 'adjacent paragraphs stay separate'],
        ['Ligne une<br/>Ligne deux<BR />Ligne trois',
            'Ligne une Ligne deux Ligne trois', 'line breaks keep their word boundaries'],
        ['<h3>Titre</h3><ul><li>Premier</li><li>Second</li></ul>',
            'Titre Premier Second', 'headings and list items stay separate'],
        ['<div>re<em>lecture</em> et mot<a href="https://example.test/">s</a>.</div>',
            'relecture et mots.', 'inline styling preserves the spelling inside a word'],
    ) {
        my ($html, $expected, $name) = @$example;
        $http->{work} = payload({ key => $work_key, description => { value => $html } });
        is_deeply Mediabot::External::OpenLibrary::_details($http, 'OL1021268W'),
            { summary => $expected, subjects => [] }, $name;
    }
}

done_testing();
