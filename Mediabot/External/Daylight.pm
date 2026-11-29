package Mediabot::External::Daylight;

use strict;
use warnings;
use utf8;
use DateTime;
use DateTime::TimeZone;
use Mediabot::External::OpenMeteo qw(places number_in_range);

sub _clock {
    my ($epoch, $zone) = @_;
    return unless defined $epoch;
    die 'Invalid solar event' unless number_in_range($epoch, 1, 32_503_680_000);
    return DateTime->from_epoch(epoch => $epoch, time_zone => $zone)->strftime('%H:%M');
}

sub _minutes {
    my ($seconds) = @_;
    my $minutes = int((abs($seconds) + 30) / 60);
    return $seconds < 0 ? -$minutes : $minutes;
}

sub _render {
    my ($forecast, $lang) = @_;
    my $daily = $forecast->{daily};
    for my $field (qw(sunrise sunset daylight_duration)) {
        return unless ref($daily->{$field}) eq 'ARRAY' && @{$daily->{$field}} == 2;
    }
    my ($today, $tomorrow) = @{$daily->{daylight_duration}};
    my $zone = $forecast->{timezone};
    return unless number_in_range($today, 0, 86_400) && number_in_range($tomorrow, 0, 86_400)
        && defined($zone) && !ref($zone) && $zone =~ /\A[A-Za-z0-9_+\/-]{1,80}\z/;

    my $timezone = DateTime::TimeZone->new(name => $zone);
    # The provider can return midnight for both events at polar latitudes.
    my $polar = $today == 0 || $today == 86_400;
    my $sunrise = _clock($polar ? undef : $daily->{sunrise}[0], $timezone);
    my $sunset = _clock($polar ? undef : $daily->{sunset}[0], $timezone);
    my $minutes = _minutes($today);
    my ($hours, $remainder) = (int($minutes / 60), $minutes % 60);
    my $delta = _minutes($tomorrow - $today);
    my $change = $delta ? sprintf('%+d min', $delta) : undef;
    my ($label, $date) = ($forecast->{label}, $forecast->{dates}[0]);
    my @parts = ("☀ $label", $date);
    if ($lang eq 'fr') {
        push @parts, defined($sunrise) ? "soleil levé à $sunrise" : 'sans lever';
        push @parts, defined($sunset) ? "couché à $sunset" : 'sans coucher';
        push @parts, sprintf('jour %dh%02d', $hours, $remainder);
        push @parts, 'demain ' . ($change // 'stable à la minute près');
    } else {
        push @parts, defined($sunrise) ? "sunrise $sunrise" : 'no sunrise';
        push @parts, defined($sunset) ? "sunset $sunset" : 'no sunset';
        push @parts, sprintf('daylight %dh %02dm', $hours, $remainder);
        push @parts, 'tomorrow ' . ($change // 'unchanged to the minute');
    }
    return { label => $label, date => $date, minutes => $minutes, line => join(' · ', @parts) };
}

sub _compare {
    my ($lang, $first, $second) = @_;
    if ($first->{date} ne $second->{date}) {
        return $lang eq 'fr' ? 'Dates locales différentes.'
            : 'Local dates differ.';
    }
    my $gap = $first->{minutes} - $second->{minutes};
    if (!$gap) {
        return $lang eq 'fr' ? 'Même durée de jour à la minute près.'
            : 'Same daylight to the minute.';
    }
    my $lead = $gap > 0 ? $first->{label} : $second->{label};
    return $lang eq 'fr' ? "$lead a " . abs($gap) . ' min de jour en plus.'
        : "$lead has " . abs($gap) . ' min more daylight.';
}

sub _options {
    my ($lang, @places) = @_;
    return { lang => $lang, places => \@places, fields => 'sunrise,sunset,daylight_duration',
        render => \&_render, compare => \&_compare };
}

sub dispatch_ctx {
    my ($ctx) = @_;
    my $channel = $ctx->channel;
    return unless defined($channel) && $channel =~ /\A#[^\x00-\x20\x7f,:]{1,254}\z/;
    my $lang = ($ctx->command // '') eq 'daylight' ? 'en' : 'fr';
    my @places = places($ctx->args);
    unless (@places) {
        return $ctx->reply_private($lang eq 'fr'
            ? 'Syntaxe : !lumiere <ville[,pays]> [| <ville[,pays]>]. Exemple : !lumiere Brest,FR | Montréal,CA'
            : 'Usage: !daylight <city[,CC]> [| <city[,CC]>]. Example: !daylight London,GB | Boston,US');
    }
    return Mediabot::External::OpenMeteo::dispatch($ctx, _options($lang, @places));
}

1;
