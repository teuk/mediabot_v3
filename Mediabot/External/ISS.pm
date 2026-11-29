package Mediabot::External::ISS;

use strict;
use warnings;
use utf8;
use JSON::PP qw(decode_json);
use POSIX qw(strftime);
use Scalar::Util qw(looks_like_number);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::External::ISSGeography ();
use Mediabot::Helpers ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

my $endpoint = 'https://api.wheretheiss.at/v1/satellites/25544?units=kilometers';
my $interval = 10;

sub _fetch {
    require Mediabot::External;
    my $http = Mediabot::External::_make_http(
        agent => 'Mediabot-ISS/1.0', timeout => 6, max_size => 4096, max_redirect => 0, verify_SSL => 1,
        default_headers => { 'Cache-Control' => 'no-cache' },
    );
    my $response = $http->get($endpoint);
    return unless $response->{success};
    my $data = eval { decode_json($response->{content}) };
    return unless ref($data) eq 'HASH' && !$data->{error};
    my @fields = qw(id units timestamp latitude longitude altitude velocity visibility);
    my $fix = { map { $_ => $data->{$_} } @fields };
    my ($lat, $lon) = @{$fix}{qw(latitude longitude)};
    if (_in_range($lat, -90, 90) && _in_range($lon, -180, 180)) {
        $fix->{region} = eval { Mediabot::External::ISSGeography::locate($lon, $lat) };
    }
    return $fix;
}

sub _in_range {
    my ($value, $min, $max) = @_;
    return defined($value) && !ref($value) && looks_like_number($value)
        && $value >= $min && $value <= $max;
}

sub _render {
    my ($fix, $now, $french) = @_;
    return unless ref($fix) eq 'HASH' && defined($fix->{id}) && !ref($fix->{id})
        && $fix->{id} eq '25544' && defined($fix->{units}) && !ref($fix->{units})
        && $fix->{units} eq 'kilometers';
    my ($timestamp, $lat, $lon, $altitude, $speed) = @{$fix}{qw(timestamp latitude longitude altitude velocity)};
    return unless _in_range($timestamp, $now - 60, $now + 5) && $timestamp == int($timestamp)
        && _in_range($lat, -90, 90) && _in_range($lon, -180, 180)
        && _in_range($altitude, 0, 2_000) && _in_range($speed, 1, 100_000);

    # The marker is for this observation, not the position at click time.
    my $lat_marker = sprintf('%.3f', $lat);
    my $lon_marker = sprintf('%.3f', $lon);
    my $map = "https://www.openstreetmap.org/?mlat=$lat_marker&mlon=$lon_marker&zoom=4";
    my $position = sprintf('%.2f° %s, %.2f° %s',
        abs($lat), $lat < 0 ? 'S' : 'N',
        abs($lon), $lon < 0 ? ($french ? 'O' : 'W') : 'E');
    my $measurements = sprintf('%.0f km · %.0f km/h', $altitude, $speed);
    my $time = strftime('%H:%M:%S UTC', gmtime($timestamp));
    my @parts = ("🛰 ISS · $time");
    push @parts, $fix->{region}[$french ? 0 : 1] if $fix->{region};
    push @parts, $position, $measurements;
    my $visibility = $fix->{visibility};
    if (defined($visibility) && !ref($visibility)) {
        push @parts, $french ? 'éclairée par le Soleil' : 'sunlit' if $visibility eq 'daylight';
        push @parts, $french ? 'dans l’ombre de la Terre' : 'in Earth’s shadow' if $visibility eq 'eclipsed';
    }
    push @parts, "WTIA · $map";
    return join ' · ', @parts;
}

sub dispatch_ctx {
    my ($ctx) = @_;
    my $channel = $ctx->channel;
    return unless defined $channel && $channel =~ /\A#[^\s,:\x00-\x1f\x7f]{1,79}\z/;
    my $bot = $ctx->bot;
    my $french = (eval { Mediabot::Helpers::channel_lang($bot, $channel) } // '') =~ /^fr(?:\z|[-_])/i;
    return $ctx->reply_private($french ? 'Syntaxe : !iss' : 'Usage: !iss') if @{$ctx->args};
    my $unavailable = $french ? 'Position récente de l’ISS indisponible.' : 'Recent ISS position unavailable.';

    my $loop = eval { $bot->getLoop } || $bot->{loop};
    return $ctx->reply_private($unavailable) unless $loop;
    my $now = clock_gettime(CLOCK_MONOTONIC);
    my $last = $bot->{_iss_last_request};
    if ($bot->{_iss_pending} || (defined($last) && $now - $last < $interval)) {
        return $ctx->reply_private($french ? 'ISS : réessaie dans quelques secondes.'
            : 'ISS: try again in a few seconds.');
    }

    my $binding = capture_delivery_context($bot, $channel);
    $bot->{_iss_pending} = 1;
    $bot->{_iss_last_request} = $now;
    my $finished = 0;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        delete $bot->{_iss_pending};
        return unless delivery_context_current($bot, $binding);
        my $line = $result->{ok} ? _render($result->{value}, time(), $french) : undef;
        $ctx->reply($line // $unavailable);
    };
    my $worker = eval { Mediabot::AsyncWorker->start(
        loop => $loop, label => 'iss', timeout => 8, term_grace => 0.2, max_output => 4096,
        child => sub {
            eval { $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh} };
            eval { $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db} && $bot->{db}{dbh} };
            return _fetch();
        },
        on_done => $done,
    ) };
    $done->({ ok => 0 }) unless $worker;
    return 1;
}

1;
