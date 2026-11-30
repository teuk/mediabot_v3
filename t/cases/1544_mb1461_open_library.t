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
        die 'unexpected search request' unless $u eq $self->{url};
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
my $fields = '&fields=key,title,author_name,first_publish_year&limit=5';
my $french_url = $prefix . 'L%E2%80%99%C3%89tranger&lang=fr' . $fields;
my $english_url = $prefix . 'The%20Hobbit&lang=en' . $fields;
my $agent = 'Mediabot-OpenLibrary/1.0 (+https://github.com/teuk/mediabot_v3)';
my $book = { key => '/works/OL1021268W', title => "L’Étranger\x02", author_name => ["Albert\nCamus"], first_publish_year => 1942 };
my $hobbit = { key => 'OL27482W', title => 'The Hobbit', author_name => ['J.R.R. Tolkien'], first_publish_year => 1937 };
my $book_reply = '📚 L’Étranger · Albert Camus · 1942 · https://openlibrary.org/works/OL1021268W';

{
    no warnings qw(redefine once);
    local *Mediabot::botPrivmsg = \&record_output;
    local *Mediabot::botNotice = \&record_output;
    my ($url, $response, $expected_agent) = (
        $french_url, payload({ numFound => 2, docs => [{ %$book, key => '//else.invalid/fake' }, $book] }), $agent,
    );
    local *Mediabot::External::_make_http = sub {
        my %opts = @_;
        die 'unexpected transport policy' unless $opts{verify_SSL} && !$opts{max_redirect}
            && $opts{max_size} <= 16_384 && $opts{agent} eq $expected_agent;
        return bless { url => $url, response => $response }, 'MB1461::HTTP';
    };

    my ($bot, $loop) = book_bot();
    ok $bot->commands->has_command('livre', 'public') && $bot->commands->has_command('book', 'public'),
        'Both entry points are in the public registry';
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'livre');
    is_deeply $bot->{out}, [['Reader', 'Syntaxe : !livre <titre>']], 'Missing title gets channel-safe usage';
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
}

{
    my %cache = map { $_ => { stored => $_, expires => 900 + $_ } } 1 .. 64;
    Mediabot::External::OpenLibrary::_remember(\%cache, 'new', $hobbit, 65);
    is scalar(keys %cache), 64, 'The per-instance cache is bounded';
    ok !exists($cache{1}), 'The oldest entry is evicted';
    is $cache{new}{expires}, 965, 'A hit is cached for fifteen minutes';
}

done_testing();
