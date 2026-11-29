package Mediabot::External::Weather;

use strict;
use warnings;
use utf8;
use Exporter 'import';
use Unicode::Normalize qw(NFC);
use Mediabot::External::SearchCommand qw(_query);
use Mediabot::External::WeatherForecast ();
use Mediabot::External::URLCodec qw(_uri_escape_bytes);
use Mediabot::IRC::Target qw(is_channel);
use Mediabot::IRC::TextBudget qw(_irc_wire_bytes);

our @EXPORT_OK = qw(displayWeather_ctx _weather_location);

sub _weather_location {
    my ($location) = @_;
    $location =~ s/^\s+|\s+$//g;
    # Normalize both country qualifier spellings to "Paris,FR".
    # Leave other comma forms, including coordinates, as written.
    if ($location =~ /,/) {
        $location =~ s/\A([^,]+?)\s*,\s*([A-Za-z]{2})\z/$1,$2/;
    } else {
        $location =~ s/\s+([A-Za-z]{2})\z/,$1/;
    }
    return $location;
}

sub _weather_line {
    my ($res) = @_;
    my $line = $res->{content};
    return unless defined($line) && !ref($line);
    # The requested custom format is one short plain-text line. A successful
    # HTTP status can also carry a proxy error, challenge or full HTML page.
    if (ref($res->{headers}) eq 'HASH' && defined(my $type = $res->{headers}{'content-type'})) {
        return if ref($type) || $type !~ m{\Atext/plain\s*(?:;|\z)}i;
    }
    $line =~ s/\A[ \r\n]+|[ \r\n]+\z//g;
    return if $line eq '' || _irc_wire_bytes($line) > 2048;
    return if $line =~ /[\x00-\x1f\x7f]/;
    return if $line =~ m{</?[a-z][a-z0-9:-]*(?:\s[^<>]*)?/?>|<!doctype\b|<!--}i;
    return if $line =~ /^Unknown location/i || $line =~ /try again later|Service unavailable/i;
    return $line;
}

sub _weather_enabled {
    my ($bot, $channel) = @_;
    my $setting = Mediabot::External::getIdChansetList($bot, 'Weather');
    return defined($setting) && defined(Mediabot::External::getIdChannelSet($bot, $channel, $setting));
}

sub dispatch_ctx {
    my ($ctx) = @_;
    my $input = $ctx->args;
    my ($mode, @args) = ref($input) eq 'ARRAY' ? @$input : ();
    my $direct = ($ctx->command // '') eq 'previsions';
    $mode = lc(NFC(_query([$mode]) // ''));
    my $forecast = $direct || $mode eq 'forecast' || $mode eq 'previsions' || $mode eq 'prévisions';
    return displayWeather_ctx($ctx) unless $forecast || $mode eq 'compare';

    my $channel = $ctx->channel;
    return unless is_channel($channel);
    my $enabled = sub { eval { _weather_enabled($ctx->bot, $channel) } };
    return unless $enabled->();
    return Mediabot::UserCommands::mbWeatherCompare_ctx($ctx, \@args) unless $forecast;

    # Joined-channel generation tracking for new asynchronous forecasts uses #.
    return unless $channel =~ /^#/;
    return Mediabot::External::WeatherForecast::dispatch_ctx($ctx, $direct ? $input : \@args, $enabled);
}

sub displayWeather_ctx {
    my ($ctx) = @_;

    my $self    = $ctx->bot;
    my $nick    = $ctx->nick;
    my $channel = $ctx->channel; # may be undef in private
    my @args    = (ref($ctx->args) eq 'ARRAY') ? @{ $ctx->args } : ();

    # Require to be used in channel (your original behavior)
    unless (is_channel($channel)) {
        Mediabot::Helpers::botNotice($self, $nick, "Syntax (in channel): weather <City|City,CC|lat,lon>");
        return;
    }

    return unless _weather_enabled($self, $channel);

    my $location = _weather_location(join(' ', grep { defined && $_ ne '' } @args));

    if ($location eq '') {
        Mediabot::Helpers::botNotice($self, $nick, "Syntax (no accents): weather <City|City,CC|lat,lon>");
        return;
    }

    # Cache (keyed by location)
    my $cache_key = lc($location);
    $self->{_weather_cache} ||= {};
    my $cache = $self->{_weather_cache}{$cache_key};

    my $now = time();
    my $ttl_ok = 180;  # 3 minutes
    my $ttl_stale = 900; # 15 minutes (fallback if provider unhappy)

    my $cache_age = $cache && defined($cache->{ts}) ? $now - $cache->{ts} : undef;
    if (defined($cache_age) && $cache_age >= 0 && $cache_age <= $ttl_ok && ($cache->{text}||'') ne '') {
        Mediabot::Helpers::botPrivmsg($self, $channel, $cache->{text});
        return 1;
    }

    # Build wttr request
    # A bit richer than before, still short:
    # %l location, %c icon, %t temp, %f feelslike, %h humidity, %w wind, %p precip
    my $format = '%l: %c %t (feels %f) | 💧%h | 🌬%w | ☔%p';

    my $encoded = _uri_escape_bytes($location);
    my $url = "https://wttr.in/$encoded?format=" . _uri_escape_bytes($format) . "&m";

    my $project_url = eval { $self->{conf}->get('main.MAIN_PROG_URL') }
        || 'https://github.com/teuk/mediabot_v3';

    my $weather_agent = "mediabot_v3 weather/1.0 (+$project_url)";

    my $http = Mediabot::External::_make_http(
        timeout    => 4,
        agent      => $weather_agent,
        verify_SSL => 1,   # explicit verified TLS for the weather endpoint
        max_size   => 16 * 1024,
    );

    my $res = eval { $http->get($url, {
        headers => {
            'Accept'          => 'text/plain',
            'Accept-Language' => 'fr-FR,fr;q=0.9,en;q=0.5',
        }
    }) } // { success => 0, status => 0, reason => $@ };

    # Helper to use cached text when provider is flaky
    my $use_cache_or_msg = sub {
        my ($msg) = @_;
        # HTTP may consume the remaining lifetime or span a clock adjustment.
        my $age = $cache && defined($cache->{ts}) ? time() - $cache->{ts} : undef;
        if (defined($age) && $age >= 0 && $age <= $ttl_stale && ($cache->{text}||'') ne '') {
            Mediabot::Helpers::botPrivmsg($self, $channel, $cache->{text} . "  (cached)");
        } else {
            Mediabot::Helpers::botPrivmsg($self, $channel, $msg);
        }
    };

    unless ($res && $res->{success}) {
        my $code = $res ? ($res->{status} // '??') : '??';
        $self->{logger}->log(2, "displayWeather_ctx(): wttr HTTP failure code=$code url=$url");
        $use_cache_or_msg->("Weather service unavailable (HTTP $code), try again later.");
        return;
    }

    my $line = _weather_line($res);
    unless (defined $line) {
        $self->{logger}->log(2, 'displayWeather_ctx(): wttr response rejected');
        $use_cache_or_msg->("No answer from wttr.in for '$location'. Try again later.");
        return;
    }

    # Save cache + reply
    $now = time(); # Date the completed response, not the start of its request.
    $self->{_weather_cache}{$cache_key} = { ts => $now, text => $line };

    # Remove expired data first, then the oldest excess entries, so a burst of
    # recent locations cannot grow the cache beyond max_entries.
    # This runs lazily at write time rather than on a timer.
    my $max_age = 900;  # 15 minutes (ttl_stale)
    my $max_entries = 200;
    my $cache_ref = $self->{_weather_cache};
    if (scalar(keys %$cache_ref) > $max_entries) {
        for my $k (keys %$cache_ref) {
            delete $cache_ref->{$k}
                if ($now - ($cache_ref->{$k}{ts} // 0)) > $max_age;
        }
        for my $k (sort {
            ($cache_ref->{$a}{ts} // 0) <=> ($cache_ref->{$b}{ts} // 0)
                || $a cmp $b
        } grep { $_ ne $cache_key } keys %$cache_ref) {
            last if scalar(keys %$cache_ref) <= $max_entries;
            delete $cache_ref->{$k};
        }
    }
    Mediabot::Helpers::botPrivmsg($self, $channel, $line);
    Mediabot::Helpers::logBot($self, $ctx->message, $channel, "weather", $location);

    return 1;
}

1;
