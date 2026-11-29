package Mediabot::External::Daylight;

use strict;
use warnings;
use utf8;
use DateTime;
use DateTime::TimeZone;
use JSON::PP qw(decode_json);
use POSIX qw(strftime);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::External::SearchCommand qw(_query);
use Mediabot::External::URLCodec qw(_uri_escape_bytes);
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);
use Mediabot::IRC::TextBudget qw(truncate_utf8);

my $usage = 'Syntaxe : !lumiere <ville[,pays]> [| <ville[,pays]>]. Exemple : !lumiere Brest,FR | Montréal,CA';
my $unavailable = 'Lumière : Open-Meteo est temporairement indisponible.';
my $credit = 'Données : Open-Meteo et GeoNames (CC BY 4.0) https://open-meteo.com/en/licence';

sub _places {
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

sub _number_in_range {
    my ($value, $min, $max) = @_;
    return defined($value) && !ref($value)
        && $value =~ /\A-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z/
        && $value >= $min && $value <= $max;
}

sub _clock {
    my ($epoch, $zone) = @_;
    return '—' unless defined $epoch; # The sun may not cross the horizon that day.
    die 'Invalid solar event' unless _number_in_range($epoch, 1, 32_503_680_000);
    return DateTime->from_epoch(epoch => $epoch, time_zone => $zone)->strftime('%H:%M');
}

sub _city {
    my ($http, $place) = @_;
    my $geo_url = 'https://geocoding-api.open-meteo.com/v1/search?count=5&language=fr&name='
        . _uri_escape_bytes($place->{name});
    $geo_url .= '&countryCode=' . $place->{country} if length $place->{country};
    my $geo = _json($http, $geo_url) or return;
    my $results = $geo->{results};
    return { missing => 1 } unless exists $geo->{results};
    return unless ref($results) eq 'ARRAY';
    return { missing => 1 } unless @$results;
    my ($city) = grep {
        ref($_) eq 'HASH'
            && defined($_->{name}) && !ref($_->{name}) && $_->{name} =~ /\p{L}/
            && $_->{name} !~ /[\p{Cc}\p{Cf}]/
            && defined($_->{country_code}) && !ref($_->{country_code})
            && $_->{country_code} =~ /\A[A-Z]{2}\z/
            && (!$place->{country} || $_->{country_code} eq $place->{country})
            && _number_in_range($_->{latitude}, -90, 90)
            && _number_in_range($_->{longitude}, -180, 180)
    } @$results;
    return unless $city;

    my $forecast_url = 'https://api.open-meteo.com/v1/forecast?latitude=' . _uri_escape_bytes($city->{latitude})
        . '&longitude=' . _uri_escape_bytes($city->{longitude})
        . '&daily=sunrise,sunset,daylight_duration&timezone=auto&timeformat=unixtime&forecast_days=2';
    my $forecast = _json($http, $forecast_url) or return;
    my $daily = $forecast->{daily};
    my $offset = $forecast->{utc_offset_seconds};
    my $zone = $forecast->{timezone};
    return unless ref($daily) eq 'HASH' && _number_in_range($offset, -50_400, 50_400)
        && defined($zone) && !ref($zone) && $zone =~ /\A[A-Za-z0-9_+\/-]{1,80}\z/;
    for my $field (qw(time sunrise sunset daylight_duration)) {
        return unless ref($daily->{$field}) eq 'ARRAY' && @{$daily->{$field}} == 2;
    }
    my ($today, $tomorrow) = @{$daily->{daylight_duration}};
    my ($midnight, $next_midnight) = @{$daily->{time}};
    return unless _number_in_range($today, 0, 86_400) && _number_in_range($tomorrow, 0, 86_400)
        && _number_in_range($midnight, 1, 32_503_680_000)
        && _number_in_range($next_midnight, 1, 32_503_680_000)
        && $next_midnight == $midnight + 86_400;

    # Daily dates are encoded using utc_offset_seconds. Solar events are actual
    # Unix instants, so apply the IANA timezone (including DST) to those only.
    my $date = strftime('%Y-%m-%d', gmtime($midnight + $offset));
    my ($sunrise, $sunset);
    return unless eval {
        my $timezone = DateTime::TimeZone->new(name => $zone);
        # Open-Meteo can return midnight for both events at polar latitudes.
        my $polar = $today == 0 || $today == 86_400;
        $sunrise = _clock($polar ? undef : $daily->{sunrise}[0], $timezone);
        $sunset = _clock($polar ? undef : $daily->{sunset}[0], $timezone);
        1;
    };
    my $label = truncate_utf8($city->{name}, 72) . ', ' . $city->{country_code};
    return { label => $label, date => $date, sunrise => $sunrise, sunset => $sunset,
        duration => $today, change => $tomorrow - $today };
}

sub _minutes {
    my ($seconds) = @_;
    my $minutes = int((abs($seconds) + 30) / 60);
    return $seconds < 0 ? -$minutes : $minutes;
}

sub _lookup {
    my (@places) = @_;
    require Mediabot::External;
    my $http = Mediabot::External::_make_http(
        agent => 'Mediabot-Lumiere/1.0', timeout => 6, max_size => 32_768, max_redirect => 0,
    );
    my (@lines, @resolved);
    for my $place (@places) {
        my $city = eval { _city($http, $place) };
        unless ($city && !$city->{missing}) {
            my $label = truncate_utf8($place->{name}, 72);
            $label .= ', ' . $place->{country} if $place->{country};
            my $reason = $city ? 'ville introuvable' : 'données temporairement indisponibles';
            push @lines, "☀ $label · $reason.";
            next;
        }
        push @resolved, $city;
        my $minutes = _minutes($city->{duration});
        my $duration = sprintf('%dh%02d', int($minutes / 60), $minutes % 60);
        my $delta = _minutes($city->{change});
        my $change = $delta ? sprintf('%+d min', $delta) : 'stable à la minute près';
        push @lines, "☀ $city->{label} · $city->{date} · lever $city->{sunrise} · coucher $city->{sunset}"
            . " · jour $duration · demain $change";
    }
    if (@resolved == 2) {
        my ($first, $second) = @resolved;
        if ($first->{date} ne $second->{date}) {
            push @lines, 'Dates locales différentes. Compare les durées sur la même date.';
        } else {
            my $gap = _minutes($first->{duration}) - _minutes($second->{duration});
            my $lead = $gap > 0 ? $first->{label} : $second->{label};
            push @lines, $gap ? "$lead a " . abs($gap) . ' min de jour en plus.'
                : 'Même durée de jour à la minute près.';
        }
    }
    push @lines, $credit if @resolved;
    return \@lines;
}

sub dispatch_ctx {
    my ($ctx) = @_;
    my $bot = $ctx->bot;
    my $channel = $ctx->channel;
    return unless defined($channel) && $channel =~ /\A#[^\x00-\x20\x7f,:]{1,254}\z/;
    my @places = _places($ctx->args);
    return $ctx->reply_private($usage) unless @places;

    my $loop = eval { $bot->getLoop } || $bot->{loop};
    return $ctx->reply_private($unavailable) unless $loop;
    my $now = clock_gettime(CLOCK_MONOTONIC);
    my $previous = $bot->{_daylight_last_start};
    # Up to four API calls per request. A 40-second window bounds this command
    # to 8,640 daily calls per instance even when all requests compare two cities.
    if ($bot->{_daylight_pending} || (defined($previous) && $now - $previous < 40)) {
        return $ctx->reply_private('Lumière : attends 40 secondes entre deux demandes au bot.');
    }

    my $binding = capture_delivery_context($bot, $channel);
    $bot->{_daylight_pending} = 1;
    $bot->{_daylight_last_start} = $now;
    my $finished = 0;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        delete $bot->{_daylight_pending};
        my $lines = $result->{ok} ? $result->{value} : [$unavailable];
        for my $line (@$lines) {
            last unless delivery_context_current($bot, $binding);
            $ctx->reply($line);
        }
    };
    my $worker = eval { Mediabot::AsyncWorker->start(
        loop => $loop, label => 'daylight', timeout => 25, term_grace => 0.2, max_output => 4096,
        child => sub {
            eval { $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh} };
            eval { $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db} && $bot->{db}{dbh} };
            return _lookup(@places);
        },
        on_done => $done,
    ) };
    $done->({ ok => 0 }) unless $worker;
    return 1;
}

1;
