use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use lib "$Bin/../..", "$Bin/../lib";
use Test::More;
use JSON::PP qw(encode_json);
use Time::Local qw(timegm);
use MB840AsyncFixture qw(fixture pump record_output);
require Mediabot::Mediabot;

{
    package MB1459::HTTP;
    sub get {
        my ($self, $url) = @_;
        die 'unexpected WTIA endpoint'
            unless $url eq 'https://api.wheretheiss.at/v1/satellites/25544?units=kilometers';
        return $self->{response};
    }
}

my $epoch = timegm(10, 58, 22, 29, 10, 2026);
my %fix = (
    id => 25544, units => 'kilometers', timestamp => $epoch,
    latitude => -48.2297326, longitude => 82.6663125, altitude => 438.51046,
    velocity => 27525.91582, visibility => 'daylight',
);

is Mediabot::External::ISS::_render(\%fix, $epoch + 3, 1),
    '🛰 ISS · 22:58:10 UTC · 48.23° S, 82.67° E · 439 km · 27526 km/h · éclairée par le Soleil'
    . ' · WTIA · https://www.openstreetmap.org/?mlat=-48.230&mlon=82.666&zoom=4',
    'French rendering identifies the observation and preserves coordinate signs in the marker';
my $english = Mediabot::External::ISS::_render(
    { %fix, latitude => 20, longitude => -15, visibility => 'eclipsed' }, $epoch, 0);
like $english, qr/20\.00° N, 15\.00° W .* in Earth’s shadow/, 'English rendering uses W and translates the illumination';
unlike Mediabot::External::ISS::_render({ %fix, visibility => 'unexpected' }, $epoch, 1),
    qr/unexpected/, 'Unknown illumination never reaches IRC';
ok defined(Mediabot::External::ISS::_render(\%fix, $epoch + 60, 1)), 'The documented freshness boundary is inclusive';
for my $bad (
    { id => 99999 }, { units => 'miles' }, { timestamp => $epoch - 61 }, { timestamp => $epoch + 6 },
    { timestamp => $epoch + 0.5 }, { longitude => 181 }, { latitude => 'NaN' },
    { altitude => 'Inf' }, { velocity => 0 }, { longitude => [] }, { latitude => undef },
) {
    ok !defined(Mediabot::External::ISS::_render({ %fix, %$bad }, $epoch, 1)),
        'Reject malformed, stale or out-of-range ' . join(', ', keys %$bad);
}

my @samples = (
    [172.354, 36.607, 'Pacifique Nord', 'North Pacific'],
    [-179.2, 32, 'Pacifique Nord', 'North Pacific'],
    [2.35, 48.86, 'France, Europe', 'France, Europe'],
    [-53.1, 4.0, 'Guyane (France), Amérique du Sud', 'French Guiana (France), South America'],
    [5, 40, 'mer Méditerranée', 'Mediterranean Sea'],
    [-25, 42, 'Atlantique Nord', 'North Atlantic'],
    [110, 55, 'Russie, Europe/Asie', 'Russia, Europe/Asia'],
);
for my $sample (@samples) {
    my ($lon, $lat, $fr, $en) = @$sample;
    is_deeply Mediabot::External::ISSGeography::locate($lon, $lat), [$fr, $en],
        "The bundled map names the region at $lat, $lon";
}
my $pacific = { %fix, latitude => 36.607, longitude => 172.354, region => ['Pacifique Nord', 'North Pacific'] };
for my $language ([1, 'Pacifique Nord'], [0, 'North Pacific']) {
    my ($french, $region) = @$language;
    my $line = Mediabot::External::ISS::_render($pacific, $epoch, $french);
    like $line, qr/UTC · \Q$region\E · 36\.61° N, 172\.35° E/,
        'The region precedes the retained coordinates in the selected language';
    like $line, qr/\?mlat=36\.607&mlon=172\.354&zoom=4\z/, 'The marker keeps the original fix';
}

sub bot_fixture {
    my ($fixture_bot, undef, $loop) = fixture();
    my $bot = Mediabot->new({});
    @{$bot}{qw(loop irc wit_runtime_state logger out)}
        = @{$fixture_bot}{qw(loop irc wit_runtime_state logger out)};
    return ($bot, $loop);
}

{
    no warnings qw(redefine once);
    local *Mediabot::Helpers::channel_lang = sub { 'fr' };
    local *Mediabot::botPrivmsg = \&record_output;
    local *Mediabot::botNotice = \&record_output;
    my $response = { success => 1, content => encode_json({ %fix, timestamp => time() }) };
    local *Mediabot::External::_make_http = sub {
        my %options = @_;
        die 'unexpected transport policy' unless $options{verify_SSL} && !$options{max_redirect}
            && $options{max_size} <= 4096 && $options{default_headers}{'Cache-Control'} eq 'no-cache';
        return bless { response => $response }, 'MB1459::HTTP';
    };

    my ($bot, $loop) = bot_fixture();
    ok $bot->commands->has_command('iss', 'public'), 'ISS is registered as a public command';
    ok !$bot->commands->has_command('iss', 'private'), 'ISS is not registered for private messages';
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'iss', 'extra');
    is_deeply $bot->{out}, [['Reader', 'Syntaxe : !iss']], 'Unexpected parameters are answered privately';
    ok !$bot->{_iss_pending}, 'Usage does not start a worker';
    @{$bot->{out}} = ();
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'iss');
    ok $bot->{_iss_pending}, 'Public command starts a worker';
    is scalar @{$bot->{out}}, 0, 'Lookup does not publish a synchronous result';
    ok pump($loop, sub { !$bot->{_iss_pending} }), 'Worker completes through the IRC loop';
    is scalar @{$bot->{out}}, 1, 'Successful lookup publishes a single line';
    is $bot->{out}[0][0], '#test', 'Result returns to the original channel';
    like $bot->{out}[0][1], qr/ISS.*439 km.*openstreetmap\.org/, 'Result has orbital data and a fixed map link';
    like $bot->{out}[0][1], qr/océan Indien|mer|océan/, 'Asynchronous result includes the marine lookup';
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'iss');
    is_deeply $bot->{out}[-1], ['Other', 'ISS : réessaie dans quelques secondes.'],
        'Providers are throttled across callers';

    ($bot, $loop) = bot_fixture();
    $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'iss');
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    ok pump($loop, sub { !$bot->{_iss_pending} }), 'Part/rejoin does not consume the worker slot';
    is_deeply $bot->{out}, [], 'A result cannot escape into a new joined-channel generation';

    {
        local *Mediabot::External::ISSGeography::locate = sub { die 'map unavailable' };
        ($bot, $loop) = bot_fixture();
        $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'iss');
        ok pump($loop, sub { !$bot->{_iss_pending} }, 4), 'The worker completes when geographic enrichment fails';
        like $bot->{out}[0][1], qr/UTC · 48\.23° S, 82\.67° E/,
            'An unavailable lookup still delivers the position';
    }

    for my $failure (
        { success => 0, status => 429 },
        { success => 1, content => '{' },
        { success => 1, content => encode_json({ %fix, timestamp => time() - 75 }) },
    ) {
        $response = $failure;
        ($bot, $loop) = bot_fixture();
        $bot->mbCommandPublic(undef, '#test', 'Reader', 0, 'iss');
        ok pump($loop, sub { !$bot->{_iss_pending} }), 'Provider failures release the worker slot';
        is_deeply $bot->{out}, [['#test', 'Position récente de l’ISS indisponible.']],
            'Rate limiting, corrupt JSON and stale observations give the same usable feedback';
    }
}

done_testing();
