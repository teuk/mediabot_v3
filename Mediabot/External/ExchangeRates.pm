package Mediabot::External::ExchangeRates;

use strict;
use warnings;
use utf8;
use JSON::PP ();
use POSIX qw(strftime isfinite);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Mediabot::AsyncWorker ();
use Mediabot::Convert::Currency ();
use Mediabot::IRC::DeliveryContext qw(capture_delivery_context delivery_context_current);

# Fetch a fixed public table. No amount, nick, channel or IRC text leaves the bot.
my $endpoint = 'https://api.frankfurter.dev/v2/rates?base=EUR';
my $ttl = 3600;
my $backoff = 30;
my $limit = 16;

sub _fetch {
    require Mediabot::External;
    my $http = Mediabot::External::_make_http(
        agent => 'Mediabot-Convert/1.0', timeout => 6, max_size => 65536,
        max_redirect => 0, verify_SSL => 1,
    );
    my $response = $http->get($endpoint);
    return undef unless $response->{success} && $response->{status} == 200;
    my $rows = eval { JSON::PP->new->utf8->max_depth(6)->decode($response->{content}) };
    return ref($rows) eq 'ARRAY' && @$rows <= 512 ? $rows : undef;
}

sub _day { return strftime('%Y-%m-%d', gmtime($_[0])) }

# Validate the worker result at the parent boundary. Ignore unrelated assets.
# Ambiguous duplicate quotes are unusable even if one looks plausible.
sub _quotes {
    my ($rows, $now) = @_;
    return unless ref($rows) eq 'ARRAY' && @$rows <= 512;
    my %days = map { _day($now - 86400 * $_) => 1 } 0 .. 7;
    my (%table, %seen);
    for my $row (@$rows) {
        next unless ref($row) eq 'HASH';
        my ($base, $code, $rate, $day) = @$row{qw(base quote rate date)};
        next if grep { !defined || ref } ($base, $code, $rate, $day);
        next unless $base eq 'EUR' && $code ne 'EUR' && Mediabot::Convert::Currency::known($code);
        if ($seen{$code}++) { delete $table{$code}; next }
        next unless $days{$day} && length($rate) <= 32
            && $rate =~ /\A[0-9]+(?:\.[0-9]+)?(?:e[+-]?[0-9]{1,3})?\z/i
            && isfinite($rate) && $rate >= 1e-12 && $rate <= 1e12;
        $table{$code} = [0 + $rate, $day];
    }
    return keys(%table) ? \%table : undef;
}

sub _now { return clock_gettime(CLOCK_MONOTONIC) }

sub _unavailable {
    my ($fr) = @_;
    return { kind => 'notice', text => $fr
        ? 'Taux de change indisponibles. Réessaie dans une minute.'
        : 'Exchange rates unavailable. Try again in a minute.' };
}

# Share one bounded refresh among callers. A reconnected bot must not send
# stale replies to a different IRC session, even when the quotes are valid.
sub dispatch {
    my ($ctx, $request, $deliver) = @_;
    my $bot = $ctx->bot;
    my $state = $bot->{_convert_rates} ||= {};
    my $now = _now();
    if ($state->{quotes} && $now < $state->{expires} && $state->{day} eq _day(time())) {
        return $deliver->(Mediabot::Convert::Currency::render($request, $state->{quotes}));
    }
    my $wait = $state->{pending};
    return $deliver->(_unavailable($request->{fr}))
        if ($wait && @$wait >= $limit) || (!$wait && $now < ($state->{retry} // 0));
    my $loop = eval { $bot->getLoop } || $bot->{loop};
    return $deliver->(_unavailable($request->{fr})) unless $loop;
    my $binding = capture_delivery_context($bot, $ctx->channel);
    my $reply = sub {
        my ($quotes) = @_;
        return unless delivery_context_current($bot, $binding);
        $deliver->($quotes ? Mediabot::Convert::Currency::render($request, $quotes)
                           : _unavailable($request->{fr}));
    };
    if ($wait) { push @$wait, $reply; return 1 }
    $state->{pending} = [$reply];
    my $finished = 0;
    my $done = sub {
        my ($result) = @_;
        return if $finished++;
        my $callbacks = delete $state->{pending};
        my $epoch = time();
        my $quotes = ref($result) eq 'HASH' && $result->{ok}
            ? _quotes($result->{value}, $epoch) : undef;
        if ($quotes) {
            $state->{quotes} = $quotes;
            $state->{day} = _day($epoch);
            $state->{expires} = _now() + $ttl;
        } else {
            delete $state->{quotes};
            $state->{retry} = _now() + $backoff;
        }
        for my $callback (@$callbacks) {
            eval { $callback->($quotes); 1 }
                or eval { $bot->{logger}->log(1, 'Currency conversion delivery failed') };
        }
    };
    my $worker = eval { Mediabot::AsyncWorker->start(
        loop => $loop, label => 'convert-rates', timeout => 8, term_grace => 0.2,
        max_output => 98304,
        child => sub {
            eval { $bot->{dbh}{InactiveDestroy} = 1 if $bot->{dbh} };
            eval { $bot->{db}{dbh}{InactiveDestroy} = 1 if $bot->{db} && $bot->{db}{dbh} };
            return _fetch();
        },
        on_done => $done,
    ) };
    $done->({ok => 0}) unless $worker;
    return 1;
}

1;
