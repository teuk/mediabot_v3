package Mediabot::Convert::Bases;

use strict;
use warnings;
use utf8;
use Encode ();
use JSON::PP ();
use Unicode::Normalize qw(NFC);

my %base = (bin => 2, oct => 8, dec => 10, hex => 16);
my %label = reverse %base;
my %prefix = (b => 'bin', o => 'oct', x => 'hex');
my %width = (bin => 8, oct => 3, dec => 3, hex => 2);
my %format = (bin => '%08b', oct => '%03o', dec => '%d', hex => '%02X');
my %allowed = (bin => '0-1', oct => '0-7', dec => '0-9', hex => '0-9, A-F');
my %alias = (
    (map { $_ => 'bin' } qw(bin binary binaire base2)),
    (map { $_ => 'oct' } qw(oct octal octale base8)),
    (map { $_ => 'dec' } qw(dec decimal decimale décimal décimale base10)),
    (map { $_ => 'hex' } qw(hex hexa héxa hexadecimal hexadecimale hexadécimal hexadécimale base16)),
    (map { $_ => 'string' } qw(string str text texte chaîne chaine utf8 utf-8)),
);

sub name {
    my ($word) = @_;
    return undef if !defined($word) || ref($word);
    my $key = lc NFC($word);
    $key =~ s/\Abase +/base/;
    return $alias{$key};
}

sub _notice { return {kind => 'notice', text => $_[0]} }

sub guide {
    my ($fr, $cmd) = @_;
    my $list = 'bin (2) · oct (8) · dec (10) · hex (16) · string (UTF-8)';
    return $fr
        ? "$list · $cmd 255 décimal en hexa · $cmd 0xFF en binaire · $cmd 48 69 hex en texte · $cmd Salut texte en hex"
        : "$list · $cmd 255 dec to hex · $cmd 0xFF to bin · $cmd 48 69 hex to string · $cmd Hi string to hex";
}

sub _too_long {
    my ($fr, $cmd) = @_;
    return _notice($fr ? "Résultat trop long pour IRC. Raccourcis la valeur. Voir $cmd bases fr."
                       : "Result too long for IRC. Shorten the value. See $cmd bases en.");
}

sub _success {
    my ($fr, $cmd, $from, $to, $lhs, $rhs) = @_;
    my $line = "$lhs $from = $rhs $to";
    # Never split an encoded byte, a UTF-8 character or an integer on IRC.
    $line = "$from = $rhs $to" if length(Encode::encode_utf8($line)) > 320;
    return _too_long($fr, $cmd) if length(Encode::encode_utf8($line)) > 320;
    return { kind => 'conversion', text => $line, audit => "$from to $to" };
}

sub _invalid {
    my ($fr, $cmd, $unit, $char) = @_;
    $char = '?' unless defined($char) && $char =~ /\A[[:alnum:].,+-]\z/;
    return _notice($fr
        ? "Chiffre « $char » invalide en base $base{$unit}. Chiffres permis ($allowed{$unit}). Voir $cmd bases fr."
        : "Invalid digit '$char' in base $base{$unit}. Allowed digits ($allowed{$unit}). See $cmd bases en.");
}

sub _strip_prefix {
    my ($value, $unit) = @_;
    $value =~ s/\A0b//i if $unit eq 'bin';
    $value =~ s/\A0o//i if $unit eq 'oct';
    $value =~ s/\A0x//i if $unit eq 'hex';
    return $value;
}

sub _bad_digit {
    my ($digits, $unit) = @_;
    my $valid = substr('0123456789ABCDEF', 0, $base{$unit});
    return $digits =~ /([^$valid])/ ? $1 : undef;
}

# Long division on an exact rational remainder. Parentheses denote a
# repeating sequence. Bound the work even for a long decimal cycle.
sub _fraction {
    my ($digits, $a, $b) = @_;
    return '' if !length($digits);
    my $rest = Math::BigInt->from_base($digits, $a);
    my $divisor = Math::BigInt->new($a)->bpow(length($digits));
    my $out = '';
    my %seen;
    while (!$rest->is_zero) {
        my $key = $rest->bstr;
        if (exists $seen{$key}) {
            substr($out, $seen{$key}, 0, '(');
            return ".$out)";
        }
        return undef if length($out) >= 128;
        $seen{$key} = length($out);
        my ($digit, $next) = $rest->bmul($b)->bdiv($divisor);
        $out .= $digit->to_base($b);
        $rest = $next;
    }
    return ".$out";
}

sub _number {
    my ($fr, $cmd, $value, $from, $to) = @_;
    return _notice(guide($fr, $cmd)) if $value =~ /\s/;
    my $minus = $value =~ s/\A-//;
    $value =~ s/\A\+// unless $minus;
    $value = uc _strip_prefix($value, $from);
    $value =~ tr/,/./;
    my ($int, $part) = split /\./, $value, 2;
    return _notice(guide($fr, $cmd)) if !length($value) || (defined($part) && !length($part));
    $int = '0' unless length $int;
    $part //= '';
    my $bad = _bad_digit($int . $part, $from);
    return _invalid($fr, $cmd, $from, $bad) if defined $bad;
    $part =~ s/0+\z//;
    $int =~ s/\A0+(?=[0-9A-F])//;
    my $sign = $minus && ($int ne '0' || length $part) ? '-' : '';
    require Math::BigInt;
    my ($a, $b) = @base{$from, $to};
    my $whole = Math::BigInt->from_base($int, $a)->to_base($b);
    my $tail = _fraction($part, $a, $b);
    return _notice($fr ? "Plus de 128 chiffres de fraction. Raccourcis la valeur ou change de base."
                       : "More than 128 fractional digits. Shorten the value or change the target base.")
        unless defined $tail;
    my $lhs = $sign . $int . (length($part) ? ".$part" : '');
    return _success($fr, $cmd, $from, $to, $lhs, "$sign$whole$tail");
}

sub _bytes_error {
    my ($fr, $cmd) = @_;
    return _notice($fr
        ? "Octets UTF-8 attendus (0 à 255). Essaie $cmd 48 69 hex en texte ou $cmd 72 105 dec en texte."
        : "Expected UTF-8 bytes (0 to 255). Try $cmd 48 69 hex to string or $cmd 72 105 dec to string.");
}

sub _string {
    my ($fr, $cmd, $value, $from, $to) = @_;
    my $encode = $from eq 'string';
    my $unit = $encode ? $to : $from;
    my ($text, @bytes);
    my $check = Encode::FB_CROAK() | Encode::LEAVE_SRC();
    my $json = JSON::PP->new->allow_nonref;
    if ($encode) {
        $text = $value;
        if ($value =~ /\A"/) {
            $text = eval { $json->decode($value) };
            return _notice(guide($fr, $cmd)) unless defined($text) && length($text) && !ref($text);
        }
        my $raw = eval { Encode::encode('UTF-8', $text, $check) };
        return _bytes_error($fr, $cmd) unless defined $raw;
        @bytes = unpack('C*', $raw);
    } else {
        # A run of fixed-width binary, octal or hex bytes can be pasted
        # without spaces. Decimal bytes always have explicit boundaries.
        my $w = $width{$unit};
        for my $item (split / /, $value) {
            my $chunk = uc _strip_prefix($item, $unit);
            my $bad = _bad_digit($chunk, $unit);
            return _invalid($fr, $cmd, $unit, $bad) if defined $bad;
            return _bytes_error($fr, $cmd) if !length($chunk)
                || ($unit eq 'hex' && length($chunk) % 2)
                || (length($chunk) > $w && ($unit eq 'dec' || length($chunk) % $w));
            while (length $chunk) {
                my $digits = substr($chunk, 0, $w, '');
                my $n = 0;
                $n = $n * $base{$unit} + index('0123456789ABCDEF', $_) for split //, $digits;
                return _bytes_error($fr, $cmd) if $n > 255;
                push @bytes, $n;
            }
        }
        $text = eval { Encode::decode('UTF-8', pack('C*', @bytes), $check) };
        return _notice($fr ? "UTF-8 invalide. Pour é, essaie $cmd C3 A9 hex en texte."
                           : "Invalid UTF-8. For é, try $cmd C3 A9 hex to string.") unless defined $text;
    }

    return _notice($fr ? "Caractère de contrôle interdit sur IRC. Essaie $cmd 41 hex en texte."
                       : "Control character blocked on IRC. Try $cmd 41 hex to string.")
        if $text =~ /[\p{Cc}\p{Bidi_Control}\p{Zl}\p{Zp}]/;
    my $quoted = $json->encode($text);
    my $series = join ' ', map { sprintf($format{$unit}, $_) } @bytes;
    return _success($fr, $cmd, $from, $to, $encode ? ($quoted, $series) : ($series, $quoted));
}

sub convert {
    my ($fr, $cmd, $value, $from, $to) = @_;
    return _notice(guide($fr, $cmd)) unless defined($value) && !ref($value) && length($value)
        && $from && $to && !($from eq 'string' && $to eq 'string');
    return _too_long($fr, $cmd) if length($value) > 320;
    return _string($fr, $cmd, $value, $from, $to) if $from eq 'string' || $to eq 'string';
    return _number($fr, $cmd, $value, $from, $to);
}

# Parse from the edges so literal text can contain words like "in" or "to".
# A non-base command returns undef and keeps the existing unit/currency path.
sub interpret {
    my ($fr, $cmd, $sep, @words) = @_;
    return unless @words;
    if ($words[0] =~ /\Abases?\z/i && (@words == 1 || $words[1] =~ /\A(?:fr|en)\z/i)) {
        return _notice(guide(@words > 1 ? lc($words[1]) eq 'fr' : $fr, $cmd));
    }
    my ($from, $to);
    if (@words == 3 && $label{$words[1]} && $label{$words[2]}) {
        ($from, $to) = @label{@words[1,2]};
        @words = ($words[0]);
    } elsif (@words >= 4 && name($words[0]) && $words[1] =~ $sep && name($words[2])) {
        ($from, $to) = map { name($_) } @words[0,2];
        splice @words, 0, 3;
    } else {
        # Accept both "base16" and "base 16", but never use a bare byte
        # as a base name in a string conversion.
        if (@words >= 2 && $words[-2] =~ /\Abase\z/i && $label{$words[-1]}) {
            splice @words, -2, 2, $label{$words[-1]};
        }
        $to = name($words[-1]);
        unless ($to) {
            return _notice(guide($fr, $cmd)) if grep { name($_) } @words;
            return;
        }
        pop @words;
        pop @words if @words >= 2 && $words[-1] =~ $sep;
        if (@words >= 2 && $words[-2] =~ /\Abase\z/i && $label{$words[-1]}) {
            splice @words, -2, 2, $label{$words[-1]};
        }
        if (@words >= 2 && ($from = name($words[-1]))) {
            pop @words;
            pop @words if @words == 2 && $from ne 'string' && $to ne 'string' && $words[-1] =~ /\A(?:from|de)\z/i;
        } elsif (@words >= 2 && ($from = name($words[0]))) {
            shift @words;
        } elsif (@words && $words[0] =~ /\A[+-]?0([box])/i) {
            $from = $prefix{lc $1};
        } elsif (@words && $words[0] =~ /\A"/) {
            $from = 'string';
        } elsif ($to eq 'string' && @words && !grep { !/\A(?:[01]{8})+\z/ } @words) {
            # No eight-digit token can be a single decimal byte.
            $from = 'bin';
        } elsif ($to eq 'string' && grep(/[A-Fa-f]|[0-9]{4}/, @words)
                && !grep { !/\A(?:[0-9A-Fa-f]{2})+\z/ } @words) {
            $from = 'hex';
        } else {
            $from = 'dec';
        }
    }
    return _notice(guide($fr, $cmd)) if @words == 1 && name($words[0]) && $from eq 'dec';
    return convert($fr, $cmd, join(' ', @words), $from, $to);
}

1;
