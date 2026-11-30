package Mediabot::External::WeatherForecast;

use strict;
use warnings;
use utf8;
use Mediabot::External::OpenMeteo qw(places number_in_range);

my @fields = qw(temperature_2m_min temperature_2m_max precipitation_probability_max wind_gusts_10m_max);

sub _render {
    my ($forecast, $lang) = @_;
    my $daily = $forecast->{daily};
    my @days;
    my $available = 0;
    for my $index (0, 1) {
        my ($min, $max, $rain, $gusts) = map {
            ref($daily->{$_}) eq 'ARRAY' && @{$daily->{$_}} == 2 ? $daily->{$_}[$index] : undef
        } @fields;
        my @metrics;
        my $min_ok = number_in_range($min, -100, 70);
        my $max_ok = number_in_range($max, -100, 70);
        if ($min_ok && $max_ok && $min <= $max) {
            my $range = $lang eq 'fr' ? '%.0f à %.0f °C' : '%.0f to %.0f °C';
            push @metrics, sprintf($range, $min, $max);
        } elsif ($min_ok && !$max_ok) {
            push @metrics, sprintf($lang eq 'fr' ? 'min. %.0f °C' : 'low %.0f °C', $min);
        } elsif ($max_ok && !$min_ok) {
            push @metrics, sprintf($lang eq 'fr' ? 'max. %.0f °C' : 'high %.0f °C', $max);
        }
        if (number_in_range($rain, 0, 100)) {
            push @metrics, sprintf($lang eq 'fr' ? 'précip. %.0f %%' : 'precip. %.0f%%', $rain);
        }
        if (number_in_range($gusts, 0, 500)) {
            push @metrics, sprintf($lang eq 'fr' ? 'rafales %.0f km/h' : 'gusts %.0f km/h', $gusts);
        }
        $available += @metrics;
        push @metrics, $lang eq 'fr' ? 'données indisponibles' : 'data unavailable' unless @metrics;
        push @days, $forecast->{dates}[$index] . ' ' . join(', ', @metrics);
    }
    return unless $available;
    return { line => join(' · ', "🌦 $forecast->{label}", @days) };
}

sub dispatch_ctx {
    my ($ctx, $args, $enabled) = @_;
    my $command = $ctx->command // '';
    my $lang = $command eq 'weather' ? 'en' : 'fr';
    my @places = places($args);
    unless (@places) {
        return $ctx->reply_private('Syntaxe : !prévisions <ville[,pays]> [| <ville[,pays]>]')
            if $command eq 'previsions';
        return $ctx->reply_private($lang eq 'fr'
            ? 'Syntaxe : !météo prévisions <ville[,pays]> [| <ville[,pays]>]'
            : 'Usage: !weather forecast <city[,CC]> [| <city[,CC]>]');
    }

    return Mediabot::External::OpenMeteo::dispatch($ctx, {
        lang => $lang, places => \@places, fields => join(',', @fields),
        render => \&_render, enabled => $enabled,
    });
}

1;
