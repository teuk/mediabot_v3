package Mediabot::Convert;
# ===========================================================================
# Mediabot::Convert — offline unit conversion (mb479).
#
# Pure unit conversion and command parsing. Currency requests carry
#   validated parameters to the asynchronous rate service.
#
# Public API:
#   my ($ok, $result_or_error) = Mediabot::Convert::convert($value, $from, $to);
#     - $ok == 1  : $result_or_error is a formatted string "X unit = Y unit"
#     - $ok == 0  : $result_or_error is a short error message
#
# Design:
#   - Linear units convert through a base unit
#     via a factor table; from/to must be in the SAME family.
#   - Temperature is special-cased (affine, not linear) with explicit formulas.
#   - Unit names are case-insensitive and accept common aliases/symbols.
#   - No eval, no external calls, no I/O. Safe to call on user input.
# ===========================================================================

use strict;
use warnings;
use POSIX ();
use Mediabot::Convert::Currency ();
use Mediabot::Convert::Bases ();
use Encode ();
use Unicode::Normalize qw(NFC);

use utf8;   # mb621-B1: les litteraux de ce fichier sont des CARACTERES.
            # Sans cela ils sont des OCTETS, et interpoler une variable
            # venue d'IRC (mediabot.pl decode les messages entrants) fait
            # basculer toute la chaine : les octets sont relus en latin-1
            # puis re-encodes a l'envoi -> mojibake (« humeur Ã©lectrique »).

# --- alias table: normalise many spellings/symbols to a canonical unit key ---
my %ALIAS = (
    # length
    'mm' => 'mm', 'millimeter' => 'mm', 'millimetre' => 'mm', 'millimeters' => 'mm', 'millimetres' => 'mm',
    'millimètre' => 'mm', 'millimètres' => 'mm',
    'cm' => 'cm', 'centimeter' => 'cm', 'centimetre' => 'cm', 'centimeters' => 'cm', 'centimetres' => 'cm',
    'centimètre' => 'cm', 'centimètres' => 'cm',
    'm'  => 'm',  'meter' => 'm', 'metre' => 'm', 'meters' => 'm', 'metres' => 'm',
    'mètre' => 'm', 'mètres' => 'm',
    'km' => 'km', 'kilometer' => 'km', 'kilometre' => 'km', 'kilometers' => 'km', 'kilometres' => 'km',
    'kilomètre' => 'km', 'kilomètres' => 'km',
    'in' => 'in', 'inch' => 'in', 'inches' => 'in', '"' => 'in',
    'ft' => 'ft', 'foot' => 'ft', 'feet' => 'ft', "'" => 'ft',
    'yd' => 'yd', 'yard' => 'yd', 'yards' => 'yd',
    'mi' => 'mi', 'mile' => 'mi', 'miles' => 'mi',
    'nmi'=> 'nmi','nauticalmile' => 'nmi', 'nauticalmiles' => 'nmi',
    # mass
    'mg' => 'mg', 'milligram' => 'mg', 'milligrams' => 'mg',
    'g'  => 'g',  'gram' => 'g', 'grams' => 'g', 'gramme' => 'g', 'grammes' => 'g',
    'kg' => 'kg', 'kilogram' => 'kg', 'kilograms' => 'kg', 'kilo' => 'kg', 'kilos' => 'kg',
    't'  => 't',  'tonne' => 't', 'tonnes' => 't', 'metricton' => 't',
    'oz' => 'oz', 'ounce' => 'oz', 'ounces' => 'oz',
    'lb' => 'lb', 'lbs' => 'lb', 'pound' => 'lb', 'pounds' => 'lb',
    'st' => 'st', 'stone' => 'st', 'stones' => 'st',
    # temperature
    'c' => 'c', 'celsius' => 'c', 'centigrade' => 'c', '°c' => 'c',
    'f' => 'f', 'fahrenheit' => 'f', '°f' => 'f',
    'k' => 'k', 'kelvin' => 'k',
    # volume
    'ml' => 'ml', 'milliliter' => 'ml', 'millilitre' => 'ml', 'milliliters' => 'ml', 'millilitres' => 'ml',
    'l'  => 'l',  'liter' => 'l', 'litre' => 'l', 'liters' => 'l', 'litres' => 'l',
    'gal'=> 'gal','gallon' => 'gal', 'gallons' => 'gal',
    'qt' => 'qt', 'quart' => 'qt', 'quarts' => 'qt',
    'pt' => 'pt', 'pint' => 'pt', 'pints' => 'pt',
    'cup'=> 'cup','cups' => 'cup',
    'floz'=> 'floz', 'fluidounce' => 'floz', 'fluidounces' => 'floz',
    # speed
    'kmh' => 'kmh', 'km/h' => 'kmh', 'kph' => 'kmh',
    'mph' => 'mph', 'mi/h' => 'mph',
    'ms'  => 'ms', 'm/s' => 'ms',
    'kn'  => 'kn', 'knot' => 'kn', 'knots' => 'kn',
    # Fixed durations. "m" and "ms" already name length and speed units.
    's' => 's', 'second' => 's', 'seconds' => 's', 'seconde' => 's', 'secondes' => 's',
    'min' => 'min', 'minute' => 'min', 'minutes' => 'min',
    'h' => 'h', 'hour' => 'h', 'hours' => 'h', 'heure' => 'h', 'heures' => 'h',
    'd' => 'd', 'day' => 'd', 'days' => 'd', 'jour' => 'd', 'jours' => 'd',
    'wk' => 'wk', 'week' => 'wk', 'weeks' => 'wk', 'semaine' => 'wk', 'semaines' => 'wk',
    # data (decimal + binary)
    'b' => 'b', 'byte' => 'b', 'bytes' => 'b',
    'kb'=> 'kb','kilobyte' => 'kb', 'kilobytes' => 'kb',
    'mb'=> 'mb','megabyte' => 'mb', 'megabytes' => 'mb',
    'gb'=> 'gb','gigabyte' => 'gb', 'gigabytes' => 'gb',
    'tb'=> 'tb','terabyte' => 'tb', 'terabytes' => 'tb',
    'kib'=> 'kib', 'mib' => 'mib', 'gib' => 'gib', 'tib' => 'tib',
);

# --- family + base-unit factor tables (value_in_base = value * factor) ---
my %FAMILY = (
    length => {
        base => 'm',
        f => { mm=>0.001, cm=>0.01, m=>1, km=>1000,
               in=>0.0254, ft=>0.3048, yd=>0.9144, mi=>1609.344, nmi=>1852 },
    },
    mass => {
        base => 'kg',
        f => { mg=>1e-6, g=>0.001, kg=>1, t=>1000,
               oz=>0.028349523125, lb=>0.45359237, st=>6.35029318 },
    },
    volume => {
        base => 'l',
        f => { ml=>0.001, l=>1, gal=>3.785411784, qt=>0.946352946,
               pt=>0.473176473, cup=>0.2365882365, floz=>0.0295735295625 },
    },
    speed => {
        base => 'ms',
        f => { ms=>1, kmh=>0.277777777778, mph=>0.44704, kn=>0.514444444444 },
    },
    duration => {
        base => 's',
        f => { s=>1, min=>60, h=>3600, d=>86400, wk=>604800 },
    },
    data => {
        base => 'b',
        f => { b=>1, kb=>1e3, mb=>1e6, gb=>1e9, tb=>1e12,
               kib=>1024, mib=>1048576, gib=>1073741824, tib=>1099511627776 },
    },
);

# reverse index: canonical unit -> family
my %UNIT_FAMILY;
for my $fam (keys %FAMILY) {
    $UNIT_FAMILY{$_} = $fam for keys %{ $FAMILY{$fam}{f} };
}
my %TEMP = map { $_ => 1 } qw(c f k);

# pretty display label for a canonical unit
my %LABEL = (
    mm=>'mm', cm=>'cm', m=>'m', km=>'km', in=>'in', ft=>'ft', yd=>'yd', mi=>'mi', nmi=>'nmi',
    mg=>'mg', g=>'g', kg=>'kg', t=>'t', oz=>'oz', lb=>'lb', st=>'st',
    c=>'°C', f=>'°F', k=>'K',
    ml=>'ml', l=>'L', gal=>'gal', qt=>'qt', pt=>'pt', cup=>'cup', floz=>'fl oz',
    kmh=>'km/h', mph=>'mph', ms=>'m/s', kn=>'kn',
    s=>'s', min=>'min', h=>'h', d=>'d', wk=>'wk',
    b=>'B', kb=>'kB', mb=>'MB', gb=>'GB', tb=>'TB', kib=>'KiB', mib=>'MiB', gib=>'GiB', tib=>'TiB',
);

# Spelling variants share the same canonical factors and display labels.
# Whitespace in multi-word names is folded when building lookup keys.
my %extra_alias = (
    in => [qw(pouce pouces)], ft => [qw(pied pieds)], yd => [qw(verge verges)],
    mi => [qw(mille milles)], nmi => [qw(millemarin millesmarins millenautique millesnautiques)],
    mg => [qw(milligramme milligrammes)], kg => [qw(kilogramme kilogrammes)],
    t => [qw(metrictons)], oz => [qw(once onces)], lb => [qw(livre livres)],
    c => [qw(degreecelsius degreescelsius degrécelsius degréscelsius degrecelsius degrescelsius)],
    f => [qw(degreefahrenheit degreesfahrenheit degréfahrenheit degrésfahrenheit degrefahrenheit degresfahrenheit)],
    k => [qw(kelvins)],
    cup => [qw(tasse tasses)], gal => [qw(usgal usgallon usgallons gallonus gallonsus)],
    floz => [qw(onceliquide oncesliquides)],
    pt => [qw(pinte pintes)], kn => [qw(nœud nœuds noeud noeuds)],
    kmh => [qw(kilometersperhour kilometresperhour kilomètresparheure kilometresparheure)],
    mph => [qw(milesperhour millesparheure)], ms => [qw(meterspersecond metrespersecond mètresparseconde metresparseconde)],
    b => [qw(o octet octets)], kb => [qw(ko kilooctet kilooctets)],
    mb => [qw(mo mégaoctet mégaoctets megaoctet megaoctets)], gb => [qw(go gigaoctet gigaoctets)],
    tb => [qw(to téraoctet téraoctets teraoctet teraoctets)],
    kib => [qw(kio kibibyte kibibytes kibioctet kibioctets)], mib => [qw(mio mebibyte mebibytes mébioctet mébioctets)],
    gib => [qw(gio gibibyte gibibytes gibioctet gibioctets)], tib => [qw(tio tebibyte tebibytes tébioctet tébioctets)],
);
for my $unit (keys %extra_alias) {
    $ALIAS{$_} = $unit for @{$extra_alias{$unit}};
}

# Each row defines one conversion scale, its label and accepted aliases.
# The same rows feed unit discovery and conversion.
for my $row (
    [length => 'µm', 1e-6, qw(um μm micron microns micrometre micrometres micrometer micrometers micromètre micromètres)],
    [length => 'nm', 1e-9, qw(nanometer nanometers nanometre nanometres nanomètre nanomètres)],
    [length => 'dm', 0.1, qw(decimeter decimeters decimetre decimetres décimètre décimètres)],
    [volume => 'cL', 0.01, qw(centiliter centiliters centilitre centilitres)],
    [volume => 'dL', 0.1, qw(deciliter deciliters decilitre decilitres décilitre décilitres)],
    [volume => 'm³', 1000, qw(m3 m^3 cubicmeter cubicmeters cubicmetre cubicmetres mètrecube mètrescubes metrecube metrescubes)],
    [volume => 'cm³', 0.001, qw(cm3 cm^3 cc cubiccentimeter cubiccentimeters centimètrecube centimètrescubes)],
    [volume => 'galUK', 4.54609, qw(ukgal ukgallon ukgallons imperialgallon imperialgallons gallonimpérial gallonsimpériaux)],
    [data => 'bit', 0.125, qw(bits)],
    [data => 'kbit', 125, qw(kilobit kilobits)], [data => 'Mbit', 125000, qw(megabit megabits mégabit mégabits)],
    [data => 'Gbit', 125000000, qw(gigabit gigabits)],
    [area => 'mm²', 1e-6, qw(mm2 mm^2 squaremillimeters millimètrescarrés)],
    [area => 'cm²', 0.0001, qw(cm2 cm^2 squarecentimeter squarecentimeters centimètrecarré centimètrescarrés)],
    [area => 'm²', 1, qw(m2 m^2 sqm squaremeter squaremeters squaremetre squaremetres mètrecarré mètrescarrés metrecarre metrescarres)],
    [area => 'km²', 1e6, qw(km2 km^2 squarekilometer squarekilometers squarekilometre squarekilometres kilomètrecarré kilomètrescarrés)],
    [area => 'ft²', 0.09290304, qw(ft2 ft^2 sqft squarefoot squarefeet piedcarré piedscarrés piedcarre piedscarres)],
    [area => 'in²', 0.00064516, qw(in2 in^2 squareinch squareinches poucecarré poucescarrés)],
    [area => 'mi²', 2589988.110336, qw(mi2 mi^2 squaremile squaremiles millecarré millescarrés)],
    [area => 'ha', 10000, qw(hectare hectares)], [area => 'acre', 4046.8564224, qw(acres)],
    [energy => 'J', 1, qw(joule joules)], [energy => 'kJ', 1000, qw(kilojoule kilojoules)],
    [energy => 'Wh', 3600, qw(watthour watthours wattheure wattheures)],
    [energy => 'kWh', 3600000, qw(kilowatthour kilowatthours kilowattheure kilowattheures)],
    [energy => 'cal', 4.184, qw(calorie calories)], [energy => 'kcal', 4184, qw(kilocalorie kilocalories)],
    [power => 'W', 1, qw(watt watts)], [power => 'kW', 1000, qw(kilowatt kilowatts)],
    [power => 'MW', 1e6, qw(megawatt megawatts mégawatt mégawatts)],
    [power => 'hp', 745.6998715822702, qw(horsepower)], [power => 'ch', 735.49875, qw(chevalvapeur chevauxvapeur)],
    [pressure => 'Pa', 1, qw(pascal pascals)], [pressure => 'hPa', 100, qw(mbar hectopascal hectopascals millibar millibars)],
    [pressure => 'kPa', 1000, qw(kilopascal kilopascals)], [pressure => 'bar', 100000, qw(bars)],
    [pressure => 'atm', 101325, qw(atmosphere atmospheres atmosphère atmosphères)], [pressure => 'psi', 6894.757293168],
    [angle => '°', 1, qw(deg degree degrees degré degrés degre degres)],
    [angle => 'rad', 180 / atan2(0,-1), qw(radian radians)], [angle => 'turn', 360, qw(turns tour tours)],
    [frequency => 'Hz', 1, qw(hertz)], [frequency => 'kHz', 1e3, qw(kilohertz)],
    [frequency => 'MHz', 1e6, qw(megahertz mégahertz)], [frequency => 'GHz', 1e9, qw(gigahertz)],
) {
    my ($family, $label, $scale, @names) = @$row;
    my $unit = lc $label;
    $FAMILY{$family}{f}{$unit} = $scale;
    $UNIT_FAMILY{$unit} = $family;
    $LABEL{$unit} = $label;
    $ALIAS{$_} = $unit for ($unit, @names);
}

my %fr_family = (
    length => 'longueur', mass => 'masse', temperature => 'température', volume => 'volume',
    speed => 'vitesse', duration => 'durée', data => 'données', area => 'surface',
    energy => 'énergie', power => 'puissance', pressure => 'pression', angle => 'angle',
    frequency => 'fréquence',
);
my %family_name = (reverse(%fr_family), duree => 'duration', donnees => 'data',
    energie => 'energy', frequence => 'frequency', poids => 'mass', aire => 'area',
    distance => 'length', time => 'duration', temps => 'duration', weight => 'mass');

sub _text {
    my ($u) = @_;
    return '' if !defined($u) || ref($u);
    if (!utf8::is_utf8($u) && $u =~ /[\x80-\xFF]/) {
        my $decoded = eval { Encode::decode('UTF-8', $u,
            Encode::FB_CROAK() | Encode::LEAVE_SRC()) };
        $u = $decoded if defined $decoded;
    }
    # NFC belongs to names only. Preserve the bytes of literal string input.
    return $u;
}

sub _key {
    use feature 'unicode_strings';
    my $u = lc NFC(_text($_[0]));
    $u =~ s/\s+//g;
    return $u;
}

sub _canon { return $ALIAS{_key($_[0])} }

sub _family {
    my ($unit) = @_;
    return undef unless defined $unit;
    return $TEMP{$unit} ? 'temperature' : $UNIT_FAMILY{$unit};
}

sub describe_units {
    my $opts = ref($_[0]) eq 'HASH' ? shift : {};
    my ($fr, $cmd) = ($opts->{fr}, $opts->{cmd} // '!convert');
    my $families = join(', ', sort map { $fr ? $fr_family{$_} : $_ } keys %fr_family);
    my $guide = $fr ? "$cmd unités km · $cmd devises · $cmd bases fr" : "$cmd units km · $cmd currencies · $cmd bases en";
    return ($fr ? "Familles : " : "Unit families: ") . "$families. $guide" unless @_;
    my $q = _key(join(' ', @_));
    return Mediabot::Convert::Bases::guide($fr, $cmd)
        if $q =~ /\Abases?\z/ || Mediabot::Convert::Bases::name($q);
    return Mediabot::Convert::Currency::directory($fr, $cmd)
        if $q =~ /\A(?:currenc(?:y|ies)|devises?|monnaies?|fx)\z/;
    my $family = $family_name{$q} // (exists($fr_family{$q}) ? $q : _family(_canon($q)));
    unless ($family) {
        return Mediabot::Convert::Currency::directory($fr, $cmd, $q)
            if Mediabot::Convert::Currency::code($q);
        return "Unité ou famille inconnue. $guide" if $fr;
        return @_ > 1 ? "Usage: convert units [family or unit]. $guide"
                      : "Unknown unit family or unit. $guide";
    }
    my $units = $family eq 'temperature' ? \%TEMP : $FAMILY{$family}{f};
    my $name = $fr ? $fr_family{$family} : $family;
    return "$name: " . join(', ', map { $LABEL{$_} } sort keys %$units);
}

# Resolve both halves before classifying a request. "cup" remains a measure
# with volume units, and CUP is a currency with another currency. "pounds"
# and "livres" similarly default to mass unless paired with a currency.
sub _pair {
    return ('currency', 'CUP', 'CUP') if $_[0] eq 'CUP' && $_[1] eq 'CUP';
    my ($lhs, $rhs) = map { _key($_) } @_;
    my ($left, $right) = @ALIAS{$lhs, $rhs};
    return ('unit', $left, $right) if $left && $right;
    my ($from, $to) = map { Mediabot::Convert::Currency::code($_) } ($lhs, $rhs);
    $from = 'GBP' if $to && $lhs =~ /\A(?:pounds?|livres?)\z/;
    $to = 'GBP' if $from && $rhs =~ /\A(?:pounds?|livres?)\z/;
    return ('currency', $from, $to) if $from && $to;
    return ('mixed', $left // $from, $right // $to) if ($left || $from) && ($right || $to);
    return ('unknown', $left // $from, $right // $to);
}

# Keep "in" (inches) and "To" (French terabytes) available as units.
my $separator = qr/\A(?:to|into|in|en|vers|à|a|->|→)\z/i;
sub split_units {
    my (@words) = @_;
    if (@words == 2) {
        # A final 'to' is a French storage unit only alongside another data unit.
        return () if $words[1] =~ /\Ato\z/i && (_family(_canon($words[0])) // '') ne 'data';
        return () if $words[1] =~ /\A(?:into|en|vers|à|a|->|→)\z/i;
        return @words;
    }
    my @fallback;
    for my $i (1 .. $#words) {
        my $lhs = join(' ', @words[0 .. $i-1]);
        my $sep = $i < $#words && $words[$i] =~ $separator;
        my $rhs = join(' ', @words[$i + ($sep ? 1 : 0) .. $#words]);
        my ($kind) = _pair($lhs, $rhs);
        return ($lhs, $rhs) if $kind eq 'unit' || $kind eq 'currency';
        @fallback = ($lhs, $rhs) if $sep || $kind eq 'mixed';
    }
    return @fallback;
}

sub _fmt {
    my ($n) = @_;
    my $magnitude = abs($n);
    return sprintf('%.4g', $n) if $magnitude >= 1e12 || ($magnitude > 0 && $magnitude < 1e-6);

    my $s = sprintf('%.6f', $n);
    if ($magnitude > 0 && $magnitude < 1) {
        # Six decimal places can discard most of a small measurement. Keep
        # the familiar fixed spelling when it conveys the same precision.
        my $precise = sprintf('%.6g', $n);
        return $precise if $precise != $s;
    }
    $s =~ s/0+$// if $s =~ /\./;
    $s =~ s/\.$//;
    return $s;
}

# temperature conversion via Celsius as pivot
sub _temp_to_c { my ($v,$u)=@_; return $u eq 'c' ? $v : $u eq 'f' ? (($v-32)*(5/9)) : ($v-273.15); }
sub _temp_from_c { my ($v,$u)=@_; return $u eq 'c' ? $v : $u eq 'f' ? ($v*(9/5)+32) : ($v+273.15); }

sub _number {
    my ($value) = @_;
    return (0, "value must be a number") unless defined($value) && !ref($value)
        && $value =~ /\A[-+]?([0-9]*\.?[0-9]+)(?:[eE][-+]?[0-9]+)?\z/;
    my $mantissa = $1;
    $value = 0 + $value;
    return (0, "value is outside the supported numeric range")
        if !POSIX::isfinite($value) || ($value == 0 && $mantissa =~ /[1-9]/);
    return (1, $value);
}

# convert($value, $from, $to) -> ($ok, $string_or_error)
sub convert {
    my ($value, $from_raw, $to_raw) = @_;

    my ($src, $dst) = map { Mediabot::Convert::Bases::name(_text($_)) } ($from_raw, $to_raw);
    if ($src && $dst) {
        my $r = Mediabot::Convert::Bases::convert(0, '!convert', _text($value), $src, $dst);
        return ($r->{kind} eq 'conversion' ? 1 : 0, $r->{text});
    }
    my ($valid, $parsed) = _number($value);
    return (0, $parsed) unless $valid;
    $value = $parsed;
    my $from = _canon($from_raw);
    my $to   = _canon($to_raw);
    return (0, "unknown unit '" . (defined $from_raw ? $from_raw : '') . "'") unless defined $from;
    return (0, "unknown unit '" . (defined $to_raw   ? $to_raw   : '') . "'") unless defined $to;

    # temperature family
    if ($TEMP{$from} || $TEMP{$to}) {
        unless ($TEMP{$from} && $TEMP{$to}) {
            return (0, "cannot convert between temperature and non-temperature units");
        }
        # A same-unit conversion must not lose a small value by subtracting
        # and re-adding a temperature offset through the Celsius pivot.
        my $out = $value;
        if ($from eq 'f' && $to eq 'k') {
            # Anchor the conversion at absolute zero before scaling.
            $out = ($value + 459.67) * (5/9);
        } elsif ($from ne $to) {
            my $c = _temp_to_c($value, $from);
            $out = _temp_from_c($c, $to);
        }
        return (0, "conversion result is outside the supported numeric range")
            unless POSIX::isfinite($out);
        return (1, _fmt($value) . " $LABEL{$from} = " . _fmt($out) . " $LABEL{$to}");
    }

    my $ff = $UNIT_FAMILY{$from};
    my $tf = $UNIT_FAMILY{$to};
    return (0, "unsupported unit") unless defined $ff && defined $tf;
    return (0, "cannot convert $LABEL{$from} to $LABEL{$to} (different families)") unless $ff eq $tf;

    # Form the bounded unit ratio first. A large/small but representable
    # result must not overflow/underflow through an unnecessary base value.
    my $out = $value * ($FAMILY{$ff}{f}{$from} / $FAMILY{$tf}{f}{$to});
    # A positive scale factor can yield exact zero only for zero input.
    return (0, "conversion result is outside the supported numeric range")
        if !POSIX::isfinite($out) || ($out == 0 && $value != 0);
    return (1, _fmt($value) . " $LABEL{$from} = " . _fmt($out) . " $LABEL{$to}");
}

# Command grammar is independent of the transport. Keep all diagnostics
# private, including bad inputs that resemble currency codes.
sub _guide {
    my ($fr, $cmd) = @_;
    my $guide = 'https://github.com/teuk/mediabot_v3/wiki/Convert';
    return $fr
        ? "Syntaxe : $cmd [fr] <valeur> [de] <départ> [en|vers|à|->|→] <arrivée> · $cmd 12,5 EUR en CAD · $cmd 3 pieds en cm · $cmd unités · $cmd devises · $cmd bases fr · $cmd help · $guide"
        : "Syntax: convert [en] <value> [from] <source> [to|in|into|->|→] <target> · $cmd 12.5 USD to EUR · $cmd 3 ft in cm · $cmd units · $cmd currencies · $cmd bases en · $cmd aide · $guide";
}

sub _notice { return { kind => 'notice', text => $_[0] } }

sub _diagnose {
    my ($fr, $cmd, $kind, $from, $to, $a, $b) = @_;
    my $currency = grep { defined && /\A[A-Z]{3}\z/ } ($a, $b);
    if ($kind eq 'mixed') {
        return $fr ? "Une devise exige une autre devise. Essaie $cmd 10 EUR en CAD ou $cmd unités."
                   : "A currency needs another currency. Try $cmd 10 USD to EUR or $cmd units.";
    }
    if ($kind eq 'unknown') {
        my $bad = defined $a ? $to : $from;
        $bad = _key($bad);
        $bad = '?' unless $bad =~ /\A[\p{Letter}0-9°²³\/.]{1,24}\z/;
        if ($currency) {
            return $fr ? "Devise inconnue « $bad ». Essaie $cmd 10 EUR en CAD ou $cmd devises."
                       : "Unknown currency '$bad'. Try $cmd 10 USD to EUR or $cmd currencies.";
        }
        my $known = $a // $b;
        my $unit = defined($known) ? " $LABEL{$known}" : '';
        return $fr ? "Unité ou devise inconnue « $bad ». Essaie $cmd unités$unit ou $cmd devises."
                   : "Unknown unit or currency '$bad'. Try $cmd units$unit or $cmd currencies.";
    }
    my ($left, $right) = map { _family($_) } ($a, $b);
    return $fr ? "Familles incompatibles ($fr_family{$left} / $fr_family{$right}). Choisis une cible avec $cmd unités $LABEL{$a}."
               : "Cannot convert between different families ($left / $right). Pick a target with $cmd units $LABEL{$a}.";
}

sub interpret_command {
    my $opts = ref($_[0]) eq 'HASH' ? shift : {};
    my @args = grep { defined && !ref && length } @_;
    my $cmd = ($opts->{prefix} // '!') . 'convert';
    my $fr = $opts->{fr} // 0;
    my $length = length(join(' ', @args));
    return _notice($fr ? "Entrée trop longue. Voir $cmd aide."
                       : "Input too long. Try $cmd help.") if $length > 320;
    @args = map { _text($_) } @args;
    my $lang = @args && $args[0] =~ /\A(?:fr|en)\z/i ? lc shift(@args) : '';
    my $mode = lc NFC($args[0] // '');
    if ($lang) { $fr = $lang eq 'fr' }
    elsif (grep { /\A(?:de|vers|en|à)\z/i } @args) { $fr = 1 }
    elsif (grep { /\A(?:from|into|to)\z/i } @args) { $fr = 0 }
    elsif (@args && $args[0] =~ /,/) { $fr = 1 }

    my $help = $mode =~ /\A(?:help|aide|syntax|syntaxe)\z/;
    my $units = $mode =~ /\A(?:units?|unités?|unites?|currenc(?:y|ies)|devises?|fx)\z/;
    # Literal text and non-decimal digits must be parsed before amount suffixes.
    # Byte lists can exceed the normal 64-character unit command limit.
    unless ($help || $units) {
        my $r = Mediabot::Convert::Bases::interpret($fr, $cmd, $separator, @args);
        return $r if $r;
    }
    return { kind => 'usage', text => $fr ? "64 caractères maximum. Essaie $cmd aide."
                                         : "Input too long (64 characters max). Try $cmd help." }
        if $length > 64;
    if ($help) {
        shift @args;
        $lang = lc shift(@args) if @args && $args[0] =~ /\A(?:fr|en)\z/i;
        $fr = $lang ? $lang eq 'fr' : $mode =~ /\A(?:aide|syntaxe)\z/;
        return _notice(Mediabot::Convert::Bases::guide($fr, $cmd))
            if @args && ($args[0] =~ /\Abases?\z/i || Mediabot::Convert::Bases::name($args[0]));
        return _notice(_guide($fr, $cmd));
    }
    if ($units) {
        shift @args;
        $fr = $lang ? $lang eq 'fr' : $mode =~ /\A(?:unit[ée]|devise)/;
        return _notice(describe_units({fr=>$fr, cmd=>$cmd}, @args)) if $mode =~ /^unit/;
        return _notice(Mediabot::Convert::Currency::directory($fr, $cmd, @args));
    }
    my $usage = sub { return { kind => 'usage', text => _guide($fr, $cmd) } };
    return $usage->() unless @args;
    my $value = shift @args;
    my $amount = qr/[-+]?(?:[0-9]*[.,])?[0-9]+(?:[eE][-+]?[0-9]+)?/;
    # A signed exponent belongs to the number. Only split off a suffix if
    # the complete token is not itself a number.
    if ($value =~ /\A([€£¥₹₽\$]|(?:US|CA?|AU?|R)\$)($amount)\z/i) {
        ($value, my $code) = ($2, $1);
        unshift @args, $code;
    } elsif ($value !~ /\A$amount\z/ && $value =~ /\A($amount)([^\d.,+-].*)\z/) {
        ($value, my $suffix) = ($1, $2);
        unshift @args, $suffix;
    }
    $value =~ tr/,/./;
    my ($numeric, $number) = _number($value);
    unless ($numeric) {
        return _notice($fr ? "Valeur hors limites. Essaie $cmd 1 km en m."
                           : "convert: $number. Try $cmd 1 km to m.") if $number =~ /range/;
        return _notice($fr ? "Nombre attendu en premier, sans séparateur de milliers. Essaie $cmd 12,5 EUR en CAD."
                           : "Start with a number without thousands separators. Try $cmd 12.5 USD to EUR.");
    }
    shift @args if @args && $args[0] =~ /\A(?:from|de)\z/i;
    return $usage->() if @args && $args[0] =~ /\A(?:into|en|vers|à|a|->|→)\z/i;
    my ($from, $to) = split_units(@args);
    unless (defined $to) {
        pop @args if @args == 2 && $args[-1] =~ $separator;
        if (@args == 1 && (my $unit = _canon($args[0]))) {
            return _notice($fr ? "Cible manquante. Voir $cmd unités $LABEL{$unit}."
                               : "Missing target. See $cmd units $LABEL{$unit}.");
        }
        if (@args == 1 && (my $code = Mediabot::Convert::Currency::code(_key($args[0])))) {
            return _notice(Mediabot::Convert::Currency::directory($fr, $cmd, $code));
        }
        return $usage->();
    }
    my ($kind, $a, $b) = _pair($from, $to);
    if ($kind eq 'currency') {
        my $request = { kind=>'currency', value=>$number, from=>$a, to=>$b, fr=>$fr, cmd=>$cmd };
        return $a eq $b ? Mediabot::Convert::Currency::render($request, {}) : $request;
    }
    return _notice(_diagnose($fr, $cmd, $kind, $from, $to, $a, $b))
        if $kind ne 'unit' || _family($a) ne _family($b);
    my ($ok, $text) = convert($value, $from, $to);
    return _notice($fr ? "Résultat hors limites. Essaie $cmd 1 $LABEL{$a} en $LABEL{$b}."
                       : "convert: $text. Try $cmd 1 $LABEL{$a} to $LABEL{$b}.") unless $ok;
    return { kind => 'conversion', text => $text, audit => "$value $from $to" };
}

1;
