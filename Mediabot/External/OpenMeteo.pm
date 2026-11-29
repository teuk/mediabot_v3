package Mediabot::External::OpenMeteo;

use strict;
use warnings;
use utf8;
use Exporter 'import';
use JSON::PP qw(decode_json);
use POSIX qw(strftime);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::External::SearchCommand qw(_query);
use Mediabot::External::URLCodec qw(_uri_escape_bytes);
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::IRC::TextBudget qw(_irc_wire_bytes truncate_utf8);

our @EXPORT_OK = qw(places number_in_range);

my $source_link = 'https://open-meteo.com/en/licence';

sub places {
    my ($args) = @_;
    my $query = _query($args);
    return unless defined $query;
    my @parts = split / *\| */, $query, -1;
    return if @parts > 2;
    my @places;
    for my $part (@parts) {
        return unless $part =~ /\A([^,]+?)(?: *, *([A-Za-z]{2}))?\z/;
        my ($name, $country) = ($1, $2);
        return unless $name =~ /\p{L}/ && length($name) >= 2 && length($name) <= 70
            && $name !~ /[\p{Cc}\p{Cf}]/;
        push @places, { name => $name, country => uc($country // '') };
    }
    return @places;
}

sub _json {
    my ($http, $url) = @_;
    my $response = $http->get($url);
    return unless $response->{success};
    my $data = eval { decode_json($response->{content}) };
    return ref($data) eq 'HASH' && !$data->{error} ? $data : undef;
}

sub number_in_range {
    my ($value, $min, $max) = @_;
    return defined($value) && !ref($value)
        && $value =~ /\A-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z/
        && $value >= $min && $value <= $max;
}

sub _geocode {
    my ($http, $place, $lang) = @_;
    my $geo_url = "https://geocoding-api.open-meteo.com/v1/search?count=5&language=$lang&name="
        . _uri_escape_bytes($place->{name});
    $geo_url .= '&countryCode=' . $place->{country} if length $place->{country};
    my $geo = _json($http, $geo_url) or return;
    my $results = $geo->{results};
    unless (exists $geo->{results}) {
        return { missing => 1 } if number_in_range($geo->{generationtime_ms}, 0, 60_000);
        return;
    }
    return unless ref($results) eq 'ARRAY';
    return { missing => 1 } unless @$results;
    my ($city) = grep {
        ref($_) eq 'HASH'
            && defined($_->{name}) && !ref($_->{name}) && $_->{name} =~ /\p{L}/
            && $_->{name} !~ /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/
            && defined($_->{country_code}) && !ref($_->{country_code})
            && $_->{country_code} =~ /\A[A-Z]{2}\z/
            && (!$place->{country} || $_->{country_code} eq $place->{country})
            && number_in_range($_->{latitude}, -90, 90)
            && number_in_range($_->{longitude}, -180, 180)
    } @$results;
    return $city;
}

sub _forecast {
    my ($http, $city, $fields) = @_;
    my $url = 'https://api.open-meteo.com/v1/forecast?latitude=' . _uri_escape_bytes($city->{latitude})
        . '&longitude=' . _uri_escape_bytes($city->{longitude})
        . '&daily=' . $fields . '&timezone=auto&timeformat=unixtime&forecast_days=2';
    my $forecast = _json($http, $url) or return;
    my $daily = $forecast->{daily};
    my $offset = $forecast->{utc_offset_seconds};
    return unless ref($daily) eq 'HASH' && ref($daily->{time}) eq 'ARRAY'
        && @{$daily->{time}} == 2 && number_in_range($offset, -50_400, 50_400);
    my ($first, $second) = @{$daily->{time}};
    return unless number_in_range($first, 1, 32_503_680_000)
        && number_in_range($second, 1, 32_503_680_000) && $second == $first + 86_400
        && $offset == int($offset) && $first == int($first)
        && ($first + $offset) % 86_400 == 0;
    # Daily date stamps use the fixed response offset. Event instants, when
    # requested, are converted separately using the IANA timezone.
    return {
        daily => $daily,
        dates => [map { strftime('%Y-%m-%d', gmtime($_ + $offset)) } ($first, $second)],
        timezone => $forecast->{timezone},
        label => truncate_utf8($city->{name}, 72) . ', ' . $city->{country_code},
    };
}

sub lookup {
    my ($options) = @_;
    my $lang = $options->{lang};
    require Mediabot::External;
    my $http = Mediabot::External::_make_http(
        agent => 'Mediabot-OpenMeteo/1.0', timeout => 6, verify_SSL => 1,
        max_size => 32_768, max_redirect => 0,
    );
    my (@lines, @resolved);
    for my $place (@{$options->{places}}) {
        my $city = eval { _geocode($http, $place, $lang) };
        my $result = eval {
            my $forecast = $city && !$city->{missing} && _forecast($http, $city, $options->{fields});
            $forecast ? $options->{render}->($forecast, $lang) : undef;
        };
        if ($result) {
            push @resolved, $result;
            push @lines, "$result->{line} · $source_link";
            next;
        }

        my $label = truncate_utf8($place->{name}, 72);
        $label .= ', ' . $place->{country} if $place->{country};
        my $missing = $city && $city->{missing};
        my $reason = $lang eq 'fr'
            ? ($missing ? 'ville introuvable' : 'données temporairement indisponibles')
            : ($missing ? 'city not found' : 'data temporarily unavailable');
        push @lines, "$label · $reason.";
    }
    if (@resolved == 2 && $options->{compare}) {
        push @lines, $options->{compare}->($lang, @resolved);
    }
    return \@lines;
}

sub dispatch {
    my ($ctx, $options) = @_;
    my $bot = $ctx->bot;
    my $channel = $ctx->channel;
    my $lang = $options->{lang};
    my $unavailable = $lang eq 'fr' ? 'Open-Meteo est temporairement indisponible.'
        : 'Open-Meteo is temporarily unavailable.';
    my $loop = eval { $bot->getLoop } || $bot->{loop};
    return $ctx->reply_private($unavailable) unless $loop;
    my $now = clock_gettime(CLOCK_MONOTONIC);
    my $previous = $bot->{_open_meteo_last_start};
    # Up to four API calls per request. A 40-second window bounds this command
    # to 8,640 daily calls per instance even when all requests compare two cities.
    if ($bot->{_open_meteo_pending} || (defined($previous) && $now - $previous < 40)) {
        return $ctx->reply_private($lang eq 'fr'
            ? 'Open-Meteo est limité à une demande toutes les 40 secondes.'
            : 'Open-Meteo is limited to one request every 40 seconds.');
    }

    my $binding = capture_delivery_context($bot, $channel);
    $bot->{_open_meteo_pending} = 1;
    $bot->{_open_meteo_last_start} = $now;
    my $finished = 0;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        delete $bot->{_open_meteo_pending};
        my $lines = $result->{ok} ? $result->{value} : undef;
        # A complete reply fits the shared IRC text budget, so its source link
        # cannot be separated from the data by normal IRC line wrapping.
        $lines = [$unavailable] unless ref($lines) eq 'ARRAY' && @$lines && @$lines <= 3
            && !grep { !defined($_) || ref($_) || !length($_) || /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/
                    || _irc_wire_bytes($_) > 400 } @$lines;
        return unless delivery_context_current($bot, $binding);
        return if $options->{enabled} && !eval { $options->{enabled}->() };
        for my $line (@$lines) {
            last unless delivery_context_current($bot, $binding);
            $ctx->reply($line);
        }
    };
    my $worker = eval { Mediabot::AsyncWorker->start(
        loop => $loop, label => 'open-meteo', timeout => 25, term_grace => 0.2, max_output => 4096,
        child => sub {
            eval { $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh} };
            eval { $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db} && $bot->{db}{dbh} };
            return lookup($options);
        },
        on_done => $done,
    ) };
    $done->({ ok => 0 }) unless $worker;
    return 1;
}

1;
