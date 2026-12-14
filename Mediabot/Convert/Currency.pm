package Mediabot::Convert::Currency;

use strict;
use warnings;
use utf8;
use POSIX ();

# An explicit vocabulary keeps typos offline. The provider also lists tokens
# and metals. Only offer currencies and XDR, subject to a dated quote.
my @codes = qw(
    AED AFN ALL AMD ANG AOA ARS AUD AWG AZN
    BAM BBD BDT BHD BIF BMD BND BOB BRL BSD BTN BWP BYN BZD
    CAD CDF CHF CLP CNH CNY COP CRC CUP CVE CZK
    DJF DKK DOP DZD EGP ERN ETB EUR FJD FKP
    GBP GEL GGP GHS GIP GMD GNF GTQ GYD HKD HNL HTG HUF
    IDR ILS IMP INR IQD IRR ISK JEP JMD JOD JPY
    KES KGS KHR KMF KPW KRW KWD KYD KZT LAK LBP LKR LRD LSL LYD
    MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR MWK MXN MYR MZN
    NAD NGN NIO NOK NPR NZD OMR PAB PEN PGK PHP PKR PLN PYG QAR
    RON RSD RUB RWF SAR SBD SCR SDG SEK SGD SHP SLE SOS SRD SSP STN SVC SYP SZL
    THB TJS TMT TND TOP TRY TTD TWD TZS UAH UGX USD UYU UZS
    VES VND VUV WST XAF XCD XCG XDR XOF XPF YER ZAR ZMW ZWG
);
my %known = map { $_ => 1 } @codes;
my %alias = (
    EUR => [qw(€ euro euros)],
    USD => [qw($ US$ dollar dollars usdollar usdollars americandollar americandollars
               dollarus dollarsus dollaraméricain dollarsaméricains dollaramericain dollarsamericains)],
    CAD => [qw(C$ CA$ dollarcanadien dollarscanadiens canadiandollar canadiandollars dollarca dollarsca)],
    AUD => [qw(A$ AU$ dollaraustralien dollarsaustraliens australiandollar australiandollars)],
    GBP => [qw(£ sterling poundsterling poundssterling britishpound britishpounds livresterling livressterling)],
    CHF => [qw(francsuisse francssuisses swissfranc swissfrancs)],
    JPY => [qw(¥ yen yens japaneseyen yenjaponais yensjaponais)],
    CNY => [qw(yuan yuans renminbi rmb chineseyuan yuanchinois yuanschinois)],
    INR => [qw(₹ rupee rupees roupie roupies)],
    RUB => [qw(₽ ruble rubles rouble roubles)],
    BRL => [qw(R$ real reais réal réais)],
    MXN => [qw(pesomexicain pesosmexicains mexicanpeso mexicanpesos)],
    CUP => [qw(pesocubain pesoscubains cubanpeso cubanpesos)],
    MAD => [qw(dirhammarocain dirhamsmarocains moroccandirham moroccandirhams)],
    DZD => [qw(dinaralgérien dinarsalgériens dinaralgerien dinarsalgeriens)],
    TND => [qw(dinartunisien dinarstunisiens)],
    PLN => [qw(zloty zlotys złoty)],
    KRW => [qw(won wons)],
);
my %name;
for my $code (keys %alias) {
    $name{lc $_} = $code for @{$alias{$code}};
}

sub codes { return @codes }
sub known { return $known{$_[0]} }

# Keys have already been normalized by the unit parser.
sub code {
    my ($key) = @_;
    my $iso = uc $key;
    return $iso if $known{$iso};
    return $name{$key};
}

sub directory {
    my ($fr, $cmd, @query) = @_;
    my $hint = $fr ? "$cmd devises C (par initiale) · $cmd 10 EUR en CAD"
                   : "$cmd currencies C (by initial) · $cmd 10 EUR to CAD";
    if (!@query) {
        return ($fr ? 'Devises' : 'Currencies') . ' (' . scalar(@codes)
            . ") EUR USD CAD GBP CHF JPY CNY INR AUD NZD MAD XOF … · $hint";
    }
    my $q = uc join('', @query);
    if ($q =~ /\A[A-Z]\z/) {
        my @hits = grep { index($_, $q) == 0 } @codes;
        return "$q · " . join(' ', @hits) if @hits;
    }
    if (my $code = code(lc $q)) {
        my $dest = $code eq 'EUR' ? 'USD' : 'EUR';
        return $fr ? "Exemple · $cmd 10 $code en $dest" : "Example · $cmd 10 $code to $dest";
    }
    return $fr ? "Code inconnu. Essaie $cmd devises C ou $cmd devises USD."
               : "Unknown code. Try $cmd currencies C or $cmd currencies USD.";
}

sub _amount {
    my ($n, $fr, $target) = @_;
    # Keep small nonzero amounts visible. Use two decimals for ordinary
    # indicative results and three for common thousandth-based currencies.
    my $s = sprintf('%.15g', $n);
    if ($target && abs($n) >= 1 && abs($n) < 1e12) {
        $s = sprintf($target =~ /\A(?:BHD|IQD|JOD|KWD|LYD|OMR|TND)\z/ ? '%.3f' : '%.2f', $n);
    } elsif ($target) {
        $s = sprintf('%.6g', $n);
    }
    $s =~ tr/./,/ if $fr;
    return $s;
}

# Input quotes are units of each currency per EUR. EUR is the exact pivot.
# A cross-rate can combine observations from two different publication days.
sub render {
    my ($request, $quotes) = @_;
    my ($from, $to, $value, $fr, $cmd) = @{$request}{qw(from to value fr cmd)};
    my $lhs = _amount($value, $fr) . " $from";
    my $audit = "$value $from $to";
    return { kind => 'conversion', text => "$lhs = $lhs", audit => $audit } if $from eq $to;
    my %rate = (EUR => 1);
    my @dates;
    for my $code ($from, $to) {
        next if $code eq 'EUR';
        my $row = $quotes && $quotes->{$code};
        unless ($row) {
            my $message = $fr ? "Taux récent indisponible pour $code. Réessaie plus tard ou consulte $cmd devises."
                              : "No recent rate for $code. Try later or see $cmd currencies.";
            return { kind => 'notice', text => $message };
        }
        $rate{$code} = $row->[0];
        push @dates, $row->[1];
    }
    my $out = $value * ($rate{$to} / $rate{$from});
    if (!POSIX::isfinite($out) || ($out == 0 && $value != 0)) {
        return { kind => 'notice', text => $fr ? "Résultat hors limites. Essaie $cmd 1 $from en $to."
                                               : "Result out of range. Try $cmd 1 $from to $to." };
    }
    my $date = @dates == 2 && $dates[0] ne $dates[1]
        ? "$from $dates[0] / $to $dates[1]" : $dates[0];
    return { kind => 'conversion', audit => $audit,
        text => "$lhs ≈ " . _amount($out, $fr, $to) . " $to (Frankfurter · $date)" };
}

1;
