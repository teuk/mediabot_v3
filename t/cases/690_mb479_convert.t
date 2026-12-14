# t/cases/690_mb479_convert.t
# =============================================================================
# mb479 — Conversion d'unités hors-ligne (!convert).
#
# Teste Mediabot::Convert (logique pure) et le câblage handler/dispatch/help.
# =============================================================================

use strict;
use warnings;
BEGIN { use FindBin qw($Bin); unshift @INC, "$Bin/../lib", "$Bin/../.."; }
use File::Spec;
use Mediabot::Convert;

sub _slurp_690 { my ($p)=@_; open my $fh,'<:encoding(UTF-8)',$p or die "$p: $!"; local $/; <$fh> }

# tolérance flottante : on vérifie la valeur numérique extraite du résultat
sub _num_of {
    my ($str) = @_;
    return undef unless defined $str && $str =~ /=\s*([-+]?\d*\.?\d+(?:[eE][-+]?\d+)?)/;
    return $1 + 0;
}
sub _approx {
    my ($assert, $got, $exp, $tol, $label) = @_;
    $tol //= 0.01;
    my $ok = (defined $got && abs($got - $exp) <= $tol) ? 1 : 0;
    $assert->ok($ok, "$label (got=" . (defined $got ? $got : 'undef') . " exp~$exp)");
}

use Mediabot::Help::Catalogue ();

return sub {
    my ($assert) = @_;

    # -------------------------------------------------------------------------
    # 1. Conversions correctes (familles variées).
    # -------------------------------------------------------------------------
    {
        my ($ok,$r) = Mediabot::Convert::convert(100,'km','mi');
        $assert->is($ok, 1, '100 km->mi ok');
        _approx($assert, _num_of($r), 62.1371, 0.01, '100 km = ~62.14 mi');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(100,'c','f');
        _approx($assert, _num_of($r), 212, 0.001, '100 C = 212 F');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(32,'f','c');
        _approx($assert, _num_of($r), 0, 0.001, '32 F = 0 C');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(0,'c','k');
        _approx($assert, _num_of($r), 273.15, 0.001, '0 C = 273.15 K');
    }
    for my $case ([-459.67, 0], [-459.66999982, 1e-7], [-459.67000018, -1e-7], [32, 273.15]) {
        my ($fahrenheit, $kelvin) = @$case;
        my ($ok, $r) = Mediabot::Convert::convert($fahrenheit, 'f', 'k');
        $assert->is($ok, 1, "$fahrenheit F to K accepted");
        _approx($assert, _num_of($r), $kelvin, 0, "$fahrenheit F yields $kelvin K");
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(1,'kg','lb');
        _approx($assert, _num_of($r), 2.20462, 0.001, '1 kg = ~2.205 lb');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(1,'gb','mib');
        _approx($assert, _num_of($r), 953.674, 0.01, '1 GB = ~953.67 MiB');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(1,'l','ml');
        _approx($assert, _num_of($r), 1000, 0.001, '1 L = 1000 ml');
    }

    for my $case (
        [90, 'minutes', 'heures', '90 min = 1.5 h'],
        [2, 'semaines', 'jours', '2 wk = 14 d'],
        [0.5, 'day', 'seconds', '0.5 d = 43200 s'],
        [1, 'seconde', 's', '1 s = 1 s'],
        [1, 'm', 'cm', '1 m = 100 cm'],
        [1, 'ms', 'km/h', '1 m/s = 3.6 km/h'],
    ) {
        my ($value, $from, $to, $expected) = @$case;
        my ($ok, $result) = Mediabot::Convert::convert($value, $from, $to);
        $assert->ok($ok && $result eq $expected, "$value $from to $to gives $expected");
    }
    {
        my ($ok, $error) = Mediabot::Convert::convert(1, 'min', 'm');
        $assert->ok(!$ok && $error =~ /different families/, 'minutes and metres stay distinct');
    }

    for my $case (
        ['1.49', 'mg', 'kg', '1.49 mg = 1.49e-06 kg'],
        ['-1.51', 'mg', 'kg', '-1.51 mg = -1.51e-06 kg'],
        ['0.00000149', 'kg', 'mg', '1.49e-06 kg = 1.49 mg'],
        ['1', 'mg', 'kg', '1 mg = 0.000001 kg'],
        ['0.5', 'mg', 'kg', '0.5 mg = 5e-07 kg'],
    ) {
        my ($value, $from, $to, $expected) = @$case;
        my ($ok, $result) = Mediabot::Convert::convert($value, $from, $to);
        $assert->ok($ok && $result eq $expected, "small measurement: $expected");
    }

    for my $case (
        ["m\x{e8}tres", "centim\x{e8}tres", '2 m = 200 cm'],
        ["KILOM\x{c8}TRE", "millime\x{300}tres", '2 km = 2000000 mm'],
        ["m\xc3\xa8tre", 'cm', '2 m = 200 cm'],
    ) {
        my ($from, $to, $expected) = @$case;
        my $result = Mediabot::Convert::interpret_command(2, $from, 'en', $to);
        $assert->ok($result->{kind} eq 'conversion' && $result->{text} eq $expected,
            "French metric length aliases: $expected");
    }
    {
        my $result = Mediabot::Convert::interpret_command('units', "kilome\x{300}tres");
        $assert->ok($result->{kind} eq 'notice' && $result->{text} =~ /^length: /,
            'unit discovery resolves decomposed French accents');
    }

    # aliases / casse / symboles
    {
        my ($ok,$r) = Mediabot::Convert::convert(1,'Mile','Kilometers');
        $assert->is($ok, 1, 'alias longs + casse acceptés');
        _approx($assert, _num_of($r), 1.60934, 0.001, '1 mile = ~1.609 km');
    }

    # -------------------------------------------------------------------------
    # 2. Erreurs propres.
    # -------------------------------------------------------------------------
    {
        my ($ok,$r) = Mediabot::Convert::convert(5,'km','kg');
        $assert->is($ok, 0, 'familles différentes -> erreur');
        $assert->like($r, qr/different families/, 'message familles');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(1,'foo','m');
        $assert->is($ok, 0, 'unité inconnue -> erreur');
        $assert->like($r, qr/unknown unit/, 'message unité inconnue');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert('abc','km','mi');
        $assert->is($ok, 0, 'valeur non numérique -> erreur');
    }
    {
        my ($ok,$r) = Mediabot::Convert::convert(20,'c','m');
        $assert->is($ok, 0, 'temp vers non-temp -> erreur');
    }

    # valeur négative et décimale
    {
        my ($ok,$r) = Mediabot::Convert::convert(-40,'c','f');
        _approx($assert, _num_of($r), -40, 0.001, '-40 C = -40 F');
    }

    # -------------------------------------------------------------------------
    # 3. Handler mbConvert_ctx via MockBot (capture via Context->reply).
    # -------------------------------------------------------------------------
    {
        require MockBot;
        require Mediabot::Context;
        require Mediabot::DBCommands;

        my @replies;
        no warnings qw(redefine once);
        local *Mediabot::Context::reply         = sub { push @replies, { pub=>1, text=>$_[1] } };
        local *Mediabot::Context::reply_private = sub { push @replies, { pub=>0, text=>$_[1] } };
        use warnings qw(redefine once);

        my $bot = MockBot->new;
        # cas OK : "100 km to mi" (séparateur 'to' toléré)
        my $ctx = Mediabot::Context->new(bot=>$bot, nick=>'alice', channel=>'#test',
            message=>'convert 100 km to mi', args=>['100','km','to','mi']);
        Mediabot::DBCommands::mbConvert_ctx($ctx);
        my ($pub) = grep { $_->{pub} } @replies;
        $assert->ok($pub && $pub->{text} =~ /100 km = 62/, 'handler: 100 km to mi -> réponse publique');

        for my $case (
            ['90 minutes en heures',      '90 min = 1.5 h'],
            ['2 semaines VERS jours',     '2 wk = 14 d'],
            ['1 fl oz en ml',             '1 fl oz = 29.57353 ml'],
            ['1 ft vers in',              '1 ft = 12 in'],
            ['1 fl oz to ml',             '1 fl oz = 29.57353 ml'],
            ['1 cup fluid ounces',        '1 cup = 8 fl oz'],
            ['1 nautical mile in meters', '1 nmi = 1852 m'],
            ['1 in to cm',                '1 in = 2.54 cm'],
            ['1 ft in in',                '1 ft = 12 in'],
        ) {
            my ($args, $expected) = @$case;
            @replies = ();
            my $multi = Mediabot::Context->new(bot=>$bot, nick=>'alice', channel=>'#test',
                message=>"convert $args", args=>[split / /, $args]);
            Mediabot::DBCommands::mbConvert_ctx($multi);
            $assert->ok(@replies == 1 && $replies[0]{pub} && $replies[0]{text} eq $expected,
                "handler consumes all units in $args");
        }
        @replies = ();
        my $extra = Mediabot::Context->new(bot=>$bot, nick=>'alice', channel=>'#test',
            message=>'convert 1 km m junk', args=>[qw(1 km m junk)]);
        Mediabot::DBCommands::mbConvert_ctx($extra);
        $assert->ok(@replies == 1 && !$replies[0]{pub} && $replies[0]{text} =~ /Syntax: convert/,
            'handler rejects trailing words');

        for my $case (
            ['units', qr/^Unit families: .*duration.*temperature/],
            ['UNITS DURATION', qr/^duration: d, h, min, s, wk$/],
            ['units temperature', qr/^temperature: \x{b0}C, \x{b0}F, K$/],
            ['units km', qr/^length: .*\bmi\b/],
            ['units fl oz', qr/^volume: .*fl oz/],
            ['units CELSIUS', qr/^temperature: \x{b0}C, \x{b0}F, K$/],
            ['units minutes', qr/^duration: /],
            ['units m/s', qr/^speed: /],
            ['units typo', qr/^Unknown unit family/],
            ['units speed extra', qr/^Usage: convert units/],
        ) {
            my ($args, $pattern) = @$case;
            @replies = ();
            my $query = Mediabot::Context->new(bot=>$bot, nick=>'alice', channel=>'#test',
                message=>"convert $args", args=>[split / /, $args]);
            Mediabot::DBCommands::mbConvert_ctx($query);
            $assert->ok(@replies == 1 && !$replies[0]{pub} && $replies[0]{text} =~ $pattern,
                "private unit discovery: $args");
        }

        # cas syntaxe insuffisante -> privé
        @replies = ();
        my $ctx2 = Mediabot::Context->new(bot=>$bot, nick=>'alice', channel=>'#test',
            message=>'convert 100', args=>['100']);
        Mediabot::DBCommands::mbConvert_ctx($ctx2);
        my ($priv) = grep { !$_->{pub} } @replies;
        $assert->ok($priv && $priv->{text} =~ /Syntax: convert/, 'handler: args manquants -> syntaxe en privé');

        # cas erreur (familles) -> privé
        @replies = ();
        my $ctx3 = Mediabot::Context->new(bot=>$bot, nick=>'alice', channel=>'#test',
            message=>'convert 5 km kg', args=>['5','km','kg']);
        Mediabot::DBCommands::mbConvert_ctx($ctx3);
        my ($e) = grep { !$_->{pub} } @replies;
        $assert->ok($e && $e->{text} =~ /different families/, 'handler: erreur -> privé');
    }

    # MB1657: radix conversion must precede decimal and unit parsing.
    {
        my %forty_two = (bin=>'101010', oct=>'52', dec=>'42', hex=>'2A');
        for my $from (sort keys %forty_two) {
            for my $to (sort keys %forty_two) {
                my ($ok, $r) = Mediabot::Convert::convert($forty_two{$from}, $from, $to);
                $assert->ok($ok && $r eq "$forty_two{$from} $from = $forty_two{$to} $to",
                    "exact radix $from to $to");
            }
        }
        for my $case (
            ['255 to hex', '255 dec = FF hex'],
            ['0xFF en binaire', 'FF hex = 11111111 bin'],
            ['-0b101010 to decimal', '-101010 bin = -42 dec'],
            ["0o755 en d\x{e9}cimal", '755 oct = 493 dec'],
            ['FF base 16 to base 10', 'FF hex = 255 dec'],
            ['255 10 16', '255 dec = FF hex'],
            ['1E3 hex to dec', '1E3 hex = 483 dec'],
            ['DEC hex dec', 'DEC hex = 3564 dec'],
            ['18446744073709551617 dec hex', '18446744073709551617 dec = 10000000000000001 hex'],
            ['-0.00 dec to oct', '0 dec = 0 oct'],
            ['12,625 decimal en binaire', '12.625 dec = 1100.101 bin'],
            ['0.1 dec bin', '0.1 dec = 0.0(0011) bin'],
            ['4869 hex to string', '48 69 hex = "Hi" string'],
            ['0x4869 to string', '48 69 hex = "Hi" string'],
            ['0100100001101001 to string', '01001000 01101001 bin = "Hi" string'],
            ['110 151 oct en texte', '110 151 oct = "Hi" string'],
            ['72 105 dec to string', '72 105 dec = "Hi" string'],
            ['string to hex A B', '"A B" string = 41 20 42 hex'],
            ['"Hi" to binary', '"Hi" string = 01001000 01101001 bin'],
            ["caf\x{e9} texte en hexa", "\"caf\x{e9}\" string = 63 61 66 C3 A9 hex"],
            ["e\x{301} string to hex", "\"e\x{301}\" string = 65 CC 81 hex"],
            ['F09F90B6 hex to string', "F0 9F 90 B6 hex = \"\x{1f436}\" string"],
        ) {
            my $r = Mediabot::Convert::interpret_command(split / /, $case->[0]);
            $assert->is($r->{text}, $case->[1], 'base conversion and UTF-8 byte order');
        }
        my $bot = MockBot->new(cmd_char => '?');
        my (@logged, $workers);
        no warnings qw(once redefine);
        local *Mediabot::DBCommands::logBot = sub { push @logged, $_[4] };
        local *Mediabot::AsyncWorker::start = sub { ++$workers; return undef };
        my $run = sub {
            my ($line) = @_;
            $bot->reset_replies;
            my $ctx = Mediabot::Context->new(bot=>$bot, nick=>'alice', channel=>'#test',
                command=>'convert', message=>$line, args=>[split / /, $line]);
            Mediabot::DBCommands::mbConvert_ctx($ctx);
            return [$bot->replies];
        };
        my $success = $run->('C3 A9 hex to string');
        $assert->is($success->[0]{type}, 'privmsg', 'text uses normal channel delivery');
        $assert->is($success->[0]{text}, "C3 A9 hex = \"\x{e9}\" string", 'strict UTF-8 on the wire');
        for my $case (
            ['bases fr', qr/\?convert 48 69 hex en texte/],
            ['help bases', qr/\?convert 48 69 hex to string/],
            ['102 bin en dec', qr/2.*invalide en base 2.*\?convert bases fr/],
            ['89 oct to dec', qr/Invalid digit '8'.*0-7/],
            ['AG hex dec', qr/Invalid digit 'G'/],
            ['FFF hex to string', qr/UTF-8 bytes/],
            ['256 dec to string', qr/0 to 255/],
            ['C0 AF hex to string', qr/Invalid UTF-8/],
            ['41 0D 0A 42 hex to string', qr/Control character/],
            ['01 hex to string', qr/Control character/],
            ['E280AE hex to string', qr/Control character/],
            [('A' x 70) . ' string to bin', qr/too long/],
        ) {
            my $out = $run->($case->[0]);
            $assert->ok(@$out == 1 && $out->[0]{type} eq 'notice' && $out->[0]{to} eq 'alice'
                && $out->[0]{text} =~ $case->[1], 'one guided private reply for ' . $case->[0]);
        }
        $assert->is(scalar @logged, 1, 'only a successful result is audited');
        $assert->is($workers // 0, 0, 'base and text conversions never start a rate worker');
    }

    # MB1656: CLI language, multi-word names, number syntax and symbol collisions.
    for my $case (
        ['3 pieds en cm', '3 ft = 91.44 cm'],
        ['2,5kg vers livres', '2.5 kg = 5.511557 lb'],
        ['3 ft in in', '3 ft = 36 in'],
        ['1 cup to fl oz', '1 cup = 8 fl oz'],
        ['1 To en Go', '1 TB = 1000 GB'],
        ['8 bits to B', '8 bit = 1 B'],
        ['1 hectare en m2', "1 ha = 10000 m\x{b2}"],
        ['1 from kWh into kJ', '1 kWh = 3600 kJ'],
        ['1 de bar en Pa', '1 bar = 100000 Pa'],
        ['2 kW -> W', '2 kW = 2000 W'],
        ['180 deg to rad', "180 \x{b0} = 3.141593 rad"],
        ['2 MHz in Hz', '2 MHz = 2000000 Hz'],
        ['12 eur to EUR', '12 EUR = 12 EUR'],
        ['1 CUP to CUP', '1 CUP = 1 CUP'],
    ) {
        my $r = Mediabot::Convert::interpret_command(split / /, $case->[0]);
        $assert->is($r->{text}, $case->[1], "local conversion $case->[0]");
    }
    for my $case (
        ['12,5 euros en dollars canadiens', 'EUR', 'CAD'],
        ['12.5 British pounds to US dollars', 'GBP', 'USD'],
        ["12.5\x{20ac} to CHF", 'EUR', 'CHF'],
        ['CA$12.5 into dollars', 'CAD', 'USD'],
        ['12.5 USD CUP', 'USD', 'CUP'],
        ['12,5 livres en euros', 'GBP', 'EUR'],
    ) {
        my $r = Mediabot::Convert::interpret_command(split / /, $case->[0]);
        $assert->is(join('/', @$r{qw(kind value from to)}), "currency/12.5/$case->[1]/$case->[2]",
            "resolved $case->[0] without network access");
    }
    for my $case (
        ['help', qr/!convert 12\.5 USD to EUR/], ['aide', qr/!convert 12,5 EUR en CAD/],
        ['devises C', qr/\bCAD\b.*\bCHF\b/], ['currencies USD', qr/10 USD to EUR/],
        ['fr 4 kg m', qr/Familles incompatibles.*!convert unit\x{e9}s kg/],
        ['12 EUR en USDA', qr/Devise inconnue.*!convert devises/],
        ['10 kg to EUR', qr/currency needs another currency/],
        ['1 EUR', qr/!convert 10 EUR to USD/], ['1 km to', qr/Missing target.*!convert units km/],
        ['en xyz km mi', qr/Start with a number/], ['1,3.2 EUR USD', qr/Nombre attendu/],
    ) {
        my $r = Mediabot::Convert::interpret_command(split / /, $case->[0]);
        $assert->ok($r->{kind} eq 'notice' && $r->{text} =~ $case->[1], "guided notice for $case->[0]");
    }

    # Exercise the actual dispatch, delaying the worker completion manually.
    # No external HTTP or real IRC connection in the suite.
    {
        require Mediabot::External::ExchangeRates;
        my $bot = MockBot->new;
        delete $bot->{irc};
        $bot->{loop} = {};
        my (@work, @logs);
        my $clock = 5;
        my $day = Mediabot::External::ExchangeRates::_day(time());
        my $rows = [
            {base=>'EUR', quote=>'USD', rate=>1.25, date=>$day},
            {base=>'EUR', quote=>'CAD', rate=>1.50, date=>$day},
        ];
        no warnings qw(once redefine);
        local *Mediabot::DBCommands::logBot = sub { push @logs, $_[4] };
        local *Mediabot::External::ExchangeRates::_now = sub { $clock };
        local *Mediabot::AsyncWorker::start = sub {
            my ($class, %args) = @_;
            push @work, $args{on_done};
            return 1;
        };
        my $send = sub {
            my ($who, $text) = @_;
            my $ctx = Mediabot::Context->new(bot=>$bot, nick=>$who, channel=>'#test',
                command=>'convert', message=>$text, args=>[split / /, $text]);
            Mediabot::DBCommands::mbConvert_ctx($ctx);
        };
        $send->('alice', '10 USD to CAD');
        $send->('bob', '10 euros en dollars canadiens');
        $assert->is(scalar @work, 1, 'one table refresh for two pending requests');
        $assert->is(scalar @logs, 0, 'pending requests have no success audit');
        $work[0]->({ok=>1, value=>$rows});
        $work[0]->({ok=>0});
        $send->('eve', '10 CAD to EUR');
        my @out = $bot->replies;
        $assert->is(scalar @work, 1, 'fresh cache serves the inverse pair');
        $assert->is(scalar @out, 3, 'each result delivered once');
        $assert->is($out[0]{text}, "10 USD \x{2248} 12.00 CAD (Frankfurter \x{b7} $day)", 'dated cross rate');
        $assert->like($out[1]{text}, qr/15,00 CAD/, 'French quote');
        $assert->like($out[2]{text}, qr/6\.67 EUR/, 'inverse quote');
        $assert->is(join(',', @logs), '10 USD CAD,10 EUR CAD,10 CAD EUR', 'one audit for each success');
        $clock += 3601;
        $send->('bob', '10 EUR en USD');
        $work[1]->({ok=>0});
        $send->('carol', '10 CAD to EUR');
        @out = $bot->replies;
        $assert->is(scalar @work, 2, 'backoff suppresses a retry after failure');
        $assert->is("$out[3]{type}/$out[3]{to}", 'notice/bob', 'no expired result leaked on failure');
        $assert->is("$out[4]{type}/$out[4]{to}", 'notice/carol', 'caller-specific private backoff');
        $assert->is(scalar @logs, 3, 'no successful audit on failure');
        $clock += 31;
        $send->('alice', '10 EUR to USD');
        $bot->{irc} = bless {}, 'Reconnected1656';
        $work[2]->({ok=>1, value=>$rows});
        $assert->is(scalar @logs, 3, 'no delivery after transport changed');
        for my $bad ({date=>'1999-02-01'}, {date=>'2099-12-01'}, {base=>'CAD'},
                     {rate=>0}, {rate=>'-1'}, {rate=>'Inf'}, {rate=>[]}, {rate=>'1e300'}) {
            my $table = Mediabot::External::ExchangeRates::_quotes([{ %{$rows->[0]}, %$bad }], time());
            $assert->ok(!$table, 'unsafe or stale rate ignored');
        }
        $assert->ok(!Mediabot::External::ExchangeRates::_quotes([$rows->[0],$rows->[0]],time()),
            'duplicate quote is ambiguous');
    }

    # -------------------------------------------------------------------------
    # 4. Intégration : export, dispatch, help.
    # -------------------------------------------------------------------------
    {
        my $db = _slurp_690(File::Spec->catfile('.', 'Mediabot', 'DBCommands.pm'));
        $assert->like($db, qr/^\s*mbConvert_ctx\s*$/m, 'mbConvert_ctx exporté');
        my $med = _slurp_690(File::Spec->catfile('.', 'Mediabot', 'Mediabot.pm'));
        $assert->like($med,
            qr/convert\s*=>\s*sub\s*\{\s*my \(\$ctx\) = \@_;\s*mbConvert_ctx/,
            'convert dans le handler registry-native');
        $assert->like(Mediabot::Help::Catalogue::catalogue_text(), qr/^convert\|convert <value> <from> \[to\/in\/en\/vers\] <to>.*currencies/m, 'convert documenté');
        $assert->ok(-f File::Spec->catfile('.', 'Mediabot', 'Convert.pm'), 'module Convert.pm présent');
    }
};
