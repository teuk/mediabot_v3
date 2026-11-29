use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use lib "$Bin/../..", "$Bin/../lib";
use Test::More;
use Encode qw(encode_utf8);
use JSON::PP qw(encode_json);
use Time::Local qw(timegm);
use MB840AsyncFixture qw(fixture pump record_output);
require Mediabot::Mediabot;

{
    package MB1456::HTTP;
    sub get {
        my ($self, $url) = @_;
        push @{$self->{queries}}, $url;
        my $result = shift @{$self->{payloads}};
        die "Unexpected request $url" unless defined $result;
        return $result;
    }
}

sub json_response { return { success => 1, content => encode_json($_[0]) } }

sub geo {
    my ($name, $country, $latitude, $longitude) = @_;
    return json_response({ results => [
        { name => $name, country_code => $country, latitude => $latitude, longitude => $longitude },
    ] });
}

sub forecast {
    my ($zone, $offset, $midnight, $sunrise, $sunset, @durations) = @_;
    return json_response({
        timezone => $zone,
        utc_offset_seconds => $offset,
        daily => {
            time => [$midnight, $midnight + 86_400],
            sunrise => [$sunrise, undef],
            sunset => [$sunset, undef],
            daylight_duration => \@durations,
        },
    });
}

my $utc_midnight = timegm(0, 0, 0, 29, 2, 2026);
# The spring DST transition occurs after the reported midnight in Paris.
my $brest = geo('Brest', 'FR', 48.39, -4.49);
my $brest_forecast = forecast('Europe/Paris', 3600, $utc_midnight - 3600,
    $utc_midnight + 5 * 3600, $utc_midnight + 17 * 3600, 43_200, 43_383);
my $montreal = geo('Montréal', 'CA', 45.5, -73.58);
my $montreal_forecast = forecast('America/Toronto', -14_400, $utc_midnight + 14_400,
    $utc_midnight + 10 * 3600, $utc_midnight + 22 * 3600, 43_740, 43_619);
my $missing = json_response({ generationtime_ms => 0.02 });
my $failed = { success => 0, content => 'not JSON' };

sub offline_lookup {
    my ($args, @payloads) = @_;
    my $http = bless { queries => [], payloads => \@payloads }, 'MB1456::HTTP';
    no warnings 'redefine';
    local *Mediabot::External::_make_http = sub { $http };
    my @places = Mediabot::External::Daylight::_places($args);
    my $lines = Mediabot::External::Daylight::_lookup(@places);
    return ($lines, $http->{queries});
}

my ($lines, $urls) = offline_lookup(
    ['Brest,fr', '|', encode_utf8('Montréal, CA')],
    $brest, $brest_forecast, $montreal, $montreal_forecast,
);
is_deeply $urls, [
    'https://geocoding-api.open-meteo.com/v1/search?count=5&language=fr&name=Brest&countryCode=FR',
    'https://api.open-meteo.com/v1/forecast?latitude=48.39&longitude=-4.49&daily=sunrise,sunset,daylight_duration&timezone=auto&timeformat=unixtime&forecast_days=2',
    'https://geocoding-api.open-meteo.com/v1/search?count=5&language=fr&name=Montr%C3%A9al&countryCode=CA',
    'https://api.open-meteo.com/v1/forecast?latitude=45.5&longitude=-73.58&daily=sunrise,sunset,daylight_duration&timezone=auto&timeformat=unixtime&forecast_days=2',
], 'Country is scoped to geocoding and each location receives a bounded two-day forecast';
is_deeply [@$lines[0..2]], [
    '☀ Brest, FR · 2026-03-29 · lever 07:00 · coucher 19:00 · jour 12h00 · demain +3 min',
    '☀ Montréal, CA · 2026-03-29 · lever 06:00 · coucher 18:00 · jour 12h09 · demain -2 min',
    'Montréal, CA a 9 min de jour en plus.',
], 'Local clocks include DST, the date survives the UTC boundary, and comparison uses duration';
like $lines->[3], qr{Open-Meteo.*GeoNames.*CC BY.*https://open-meteo\.com/en/licence\z}, 'Credited once per successful command';

my $different_day = forecast('America/Toronto', -14_400, $utc_midnight + 14_400 - 86_400,
    $utc_midnight + 10 * 3600 - 86_400, $utc_midnight + 22 * 3600 - 86_400, 43_740, 43_619);
($lines) = offline_lookup(['Brest | Montréal'], $brest, $brest_forecast, $montreal, $different_day);
like $lines->[2], qr/^Dates locales différentes/, 'Different civil dates are never compared';
($lines) = offline_lookup(['Brest | Montréal'], $brest, $brest_forecast,
    $montreal, forecast('America/Toronto', -14_400, $utc_midnight + 14_400,
        $utc_midnight + 10 * 3600, $utc_midnight + 22 * 3600, 43_210, 43_220));
is $lines->[2], 'Même durée de jour à la minute près.', 'Equal displayed durations give a tie';

($lines) = offline_lookup(['Brest | Montréal'], $brest, $brest_forecast,
    $montreal, forecast('America/Toronto', -14_400, $utc_midnight + 14_400,
        $utc_midnight + 10 * 3600, $utc_midnight + 22 * 3600, 43_231, 43_220));
is $lines->[2], 'Montréal, CA a 1 min de jour en plus.', 'Comparison equals the gap between displayed durations';

($lines, $urls) = offline_lookup(['Brest | Villeperdue,CA'], $brest, $brest_forecast, $missing);
is scalar @$urls, 3, 'No forecast is requested for an unknown location';
is scalar @$lines, 3, 'A valid city remains displayable when its peer is missing';
like $lines->[1], qr/Villeperdue, CA · ville introuvable/, 'A genuine missing location is identified';
($lines) = offline_lookup(['Brest,FR | Montréal,CA'], $failed, $montreal, json_response({ daily => {} }));
is scalar @$lines, 2, 'Two failed lookups do not emit attribution or an invented comparison';
like $_, qr/données temporairement indisponibles/, 'Transport and schema failures report unavailable' for @$lines;
($lines, $urls) = offline_lookup(['Brest,CA'], $brest);
is scalar @$urls, 1, 'A response that ignores the requested country cannot supply coordinates';
like $lines->[0], qr/temporairement indisponibles/, 'Out-of-country results are never presented';
($lines) = offline_lookup(['Tromsø,NO'], geo('Tromsø', 'NO', 69.65, 18.95),
    forecast('Europe/Oslo', 3600, $utc_midnight - 3600, undef, undef, 86_400, 86_400));
like $lines->[0], qr/lever — · coucher — · jour 24h00 · demain stable/, 'Polar daylight works without solar events';
($lines) = offline_lookup(['Longyearbyen,SJ'], geo('Longyearbyen', 'SJ', 78.22, 15.65),
    forecast('Arctic/Longyearbyen', 3600, $utc_midnight - 3600, $utc_midnight - 3600,
        $utc_midnight - 3600, 0, 0));
like $lines->[0], qr/lever — · coucher — · jour 0h00 · demain stable/,
    'Polar night does not render the provider midnight markers as real events';
for my $bad ([], ['Paris|'], ['| Paris'], ['Paris|Brest|Nice'], ['Paris,FRA'], ['É'],
        ["bad\x01name"], [qq(name\x{202e})], ["\xff"], ['Paris' x 40]) {
    my @places = Mediabot::External::Daylight::_places($bad);
    is scalar @places, 0, 'Reject an invalid argument before fetching';
}

sub bot_fixture {
    my ($fixture_bot, undef, $loop) = fixture();
    my $bot = Mediabot->new({});
    @{$bot}{qw(loop irc wit_runtime_state logger out)}
        = @{$fixture_bot}{qw(loop irc wit_runtime_state logger out)};
    return ($bot, $loop);
}

{
    no warnings 'redefine';
    local *Mediabot::botPrivmsg = \&record_output;
    local *Mediabot::botNotice = \&record_output;
    local *Mediabot::External::_make_http = sub {
        return bless { queries => [], payloads => [$brest, $brest_forecast] }, 'MB1456::HTTP';
    };
    my ($bot, $loop) = bot_fixture();
    ok $bot->commands->has_command('lumiere', 'public'), 'Registered in the public catalogue';
    ok !$bot->commands->has_command('lumiere', 'private'), 'No private command is registered';
    $bot->mbCommandPublic(undef, '#test', 'Caller', 0, encode_utf8('lumière'), 'Brest,FR');
    ok $bot->{_daylight_pending}, 'The accented IRC command launches an asynchronous worker';
    is scalar @{$bot->{out}}, 0, 'Dispatch returns before sending forecast output';
    ok pump($loop, sub { !$bot->{_daylight_pending} }), 'Worker finishes on the IRC loop';
    is_deeply [map { $_->[0] } @{$bot->{out}}], ['#test', '#test'],
        'The result and attribution are sent once to the original channel';
    like $bot->{out}[0][1], qr/Brest, FR .* lever 07:00/, 'Registry invocation reaches the provider';
    $bot->mbCommandPublic(undef, '#test', 'Other', 0, 'lumiere', 'Brest,FR');
    is $bot->{out}[-1][0], 'Other', 'A second request receives a private cooldown notice';
    like $bot->{out}[-1][1], qr/40 secondes/, 'Cooldown protects the bot across requesters';

    ($bot, $loop) = bot_fixture();
    $bot->mbCommandPublic(undef, '#test', 'Caller', 0, 'lumiere');
    like $bot->{out}[0][1], qr/Syntaxe.*Montréal/, 'Usage is discoverable without a request';
    ok !$bot->{_daylight_pending}, 'No worker for a usage notice';
    @{$bot->{out}} = ();
    $bot->mbCommandPublic(undef, '#test', 'Caller', 0, 'lumiere', 'Brest,FR');
    $bot->{wit_runtime_state}->mark_left('#test');
    $bot->{wit_runtime_state}->mark_joined('#test');
    ok pump($loop, sub { !$bot->{_daylight_pending} }), 'Part/rejoin does not retain admission state';
    is scalar @{$bot->{out}}, 0, 'A delayed result cannot reach a new channel generation';
}

done_testing();
