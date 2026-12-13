# t/cases/552_mb330_calc_parser_no_eval.t
# =============================================================================
# mb330 — replace internal !calc string eval with a recursive-descent parser.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;
use Config ();
use Mediabot::SafeCalc qw(evaluate_expression format_result);

sub _slurp_552 {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub _error_552 {
    my ($expression) = @_;
    my $ok = eval { evaluate_expression($expression); 1 };
    return '' if $ok;
    my $error = $@ // '';
    $error =~ s/\s+\z//;
    return $error;
}

return sub {
    my ($assert) = @_;

    my %exact = (
        'floor(exp(1)-e)' => 0,
        'ceil(e/exp(1))'  => 1,
        '2+2'             => 4,
        '2+2*3'           => 8,
        '(2+2)*3'         => 12,
        '2**3**2'         => 512,
        '-2**2'           => -4,
        '2**-2'           => 0.25,
        '1e5*2'           => 200000,
        '0x41+1'          => 66,
        'sqrt(16)'        => 4,
        'pow(2,8)'        => 256,
        'fmod(10.5,3)'    => 1.5,
        'round(-3.7)'     => -4,
        'floor(3.9)'      => 3,
        'ceil(3.1)'       => 4,
        '5^3'             => 125,
        '2^-2'            => 0.25,
    );

    for my $expression (sort keys %exact) {
        $assert->is(
            evaluate_expression($expression),
            $exact{$expression},
            "safe parser evaluates $expression"
        );
    }

    for my $expr ('1e-99999', '-.01E-99999', '1/1e-99999') {
        $assert->is(_error_552($expr), 'Number too small.', "underflow reported for $expr");
    }
    $assert->is(evaluate_expression('0.00e-99999'), 0, 'zero with a large exponent remains zero');
    $assert->ok(evaluate_expression('1e-300') > 0, 'representable small literal stays positive');
    $assert->is(_error_552('1/0e-99999'), 'Division by zero.', 'literal zero keeps division error');

    for my $expr ('(-4)^0.5', 'pow(-1,-0.5)') {
        $assert->is(_error_552($expr), 'Invalid function domain.', "non-real power rejected: $expr");
    }
    for my $expr ('(1e-300)**100', 'pow(-1e-300,101)') {
        $assert->is(_error_552($expr), 'Number too small.', "power underflow reported: $expr");
    }
    $assert->is(evaluate_expression('(-2)^-3'), -0.125, 'negative base accepts signed integer powers');
    $assert->is(evaluate_expression('0^3'), 0, 'a zero base can produce an exact zero');
    $assert->is(evaluate_expression('0^0'), 1, 'zero to the zeroth power retains its value');

    for my $expr (join('*', ('1e-300') x 18), '1e-300' . '/1e300' x 17, 'exp(-100000)') {
        $assert->is(_error_552($expr), 'Number too small.', "underflow reported: $expr");
    }
    for my $expr ('0*1e-300', '-1e-300*0', '0/1e300', '1e-300-1e-300') {
        $assert->is(evaluate_expression($expr), 0, "exact zero accepted: $expr");
    }
    $assert->ok(evaluate_expression('1e-150*1e-150') > 0, 'representable small product survives');
    $assert->ok(evaluate_expression('1e-150/1e150') > 0, 'representable small quotient survives');

    my $tiny = Mediabot::SafeCalc::interpret_command('exp(-100000)');
    $assert->is($tiny->{kind}, 'error', 'command routes exponential underflow as an arithmetic error');
    $assert->is($tiny->{text}, 'calc error: Number too small.', 'command explains the lost magnitude');
    $assert->ok(!exists $tiny->{audit}, 'an underflow supplies no successful calculation audit');

    my $functions = Mediabot::SafeCalc::interpret_command('FUNCTIONS');
    $assert->is($functions->{kind}, 'notice', 'function discovery replies privately');
    $assert->ok(!exists $functions->{audit}, 'function discovery is not a successful calculation');
    $assert->like($functions->{text}, qr/\bpow\(1,2\)/, 'two-argument functions show both operands');
    my ($examples) = $functions->{text} =~ /^Function examples: (.+)$/;
    for my $example (split /, /, $examples // '') {
        $assert->is(Mediabot::SafeCalc::interpret_command($example)->{kind}, 'result',
            "advertised example runs: $example");
    }

    for my $fn (qw(floor ceil)) {
        for my $integer ('9007199254740993', '-9007199254740993') {
            # Modulo exposes a lost unit even when display rounding hides it.
            $assert->is(evaluate_expression("$fn($integer) % 10"), evaluate_expression("$integer % 10"),
                "$fn preserves the low digit of $integer");
        }
    }
    $assert->is(evaluate_expression('floor(-3.1)'), -4, 'negative fractional floor rounds down');
    $assert->is(evaluate_expression('ceil(-3.9)'), -3, 'negative fractional ceiling rounds up');

    for my $divisor ('10', '-10') {
        for my $sign ('', '-') {
            my $integer = $sign . '9007199254740993';
            my $expected = evaluate_expression('9007199254740993 % 10');
            $assert->is(evaluate_expression("fmod($integer,$divisor)"), $sign ? -$expected : $expected,
                "fmod retains the exact remainder and dividend sign for $integer and $divisor");
        }
    }
    $assert->is(evaluate_expression('fmod(-10.5,3)'), -1.5, 'fractional fmod keeps the dividend sign');
    $assert->is(_error_552('fmod(1,0)'), 'Division by zero.', 'zero divisor remains an error');

    if ($Config::Config{ivsize} >= 8) {
        for my $case (
            ['3^34',                 '16677181699666569'],
            ['(-3)**35',             '-50031545098999707'],
            ['pow(3,40)',            '12157665459056928801'],
            ['pow(3,40) % 10',       '1'],
        ) {
            my ($expr, $digits) = @$case;
            $assert->is(Mediabot::SafeCalc::interpret_command($expr)->{text}, "$expr = $digits",
                "integer power retains every native digit for $expr");
        }
    }
    $assert->is(evaluate_expression('pow(9,0.5)'), 3, 'fractional exponent still takes the real root');
    $assert->is(evaluate_expression('2^-3'), 0.125, 'negative exponent still returns a reciprocal');

    my $pi_result = evaluate_expression('pi*2');
    $assert->ok(abs($pi_result - 6.28318530717958) < 1e-12,
        'pi constant is evaluated without textual substitution');

    my $trig = evaluate_expression('cos(deg2rad(45))');
    $assert->ok(abs($trig - 0.707106781186548) < 1e-12,
        'nested trigonometric functions work');

    for my $pole ('tan(pi/2)', 'tan(-pi/2)', 'tan(deg2rad(90))', 'tan(tau/4)') {
        $assert->is(_error_552($pole), 'Invalid function domain.', "$pole is undefined");
    }
    $assert->is(evaluate_expression('tau-2*pi'), 0, 'tau equals two pi');
    my $near_pole = evaluate_expression('tan(pi/2 - 0.000001)');
    $assert->ok(abs($near_pole - 1e6) < 0.01, 'tangent near the pole remains finite');

    my $atan = evaluate_expression('atan(1)');
    $assert->ok(abs($atan - 0.785398163397448) < 1e-12,
        'atan is now implemented instead of merely allowlisted');

    for my $bad (
        'kill(9,-1)',
        'sleep(99999999)',
        'fork()',
        'unlink(passwd)',
        '9x999999',
        'system(ls)',
        'chr(65)', 'exec(sh)', 'rmdir(foo)', 'chdir(bar)', 'eval(2)',
        '`id`',
        '2;system(ls)',
        'sqrt(1,2)',
        '1/0',
        'sqrt(-1)',
        'log(0)',
        '2**1001',
        '2 2',
    ) {
        $assert->ok(_error_552($bad) ne '', "unsafe/invalid input rejected: $bad");
    }

    $assert->is(format_result(4), '4', 'integer formatting preserved');
    $assert->is(format_result(0.707106781186548), '0.707107',
        'historical six-significant-digit formatting preserved');
    $assert->is(format_result(-0.0), '0', 'negative zero is normalized');

    my $unsigned_max = ~0;
    my $signed_max = $unsigned_max >> 1;
    for my $integer ($unsigned_max, $signed_max, -$signed_max) {
        my $reply = Mediabot::SafeCalc::interpret_command("$integer");
        $assert->is($reply->{text}, "$integer = $integer", 'command renders every native integer digit');
    }
    $assert->is(format_result(evaluate_expression('1e100')), '1e+100',
        'very large floating-point result retains scientific notation');

    my $safe = _slurp_552(File::Spec->catfile('.', 'Mediabot', 'SafeCalc.pm'));
    my $db   = _slurp_552(File::Spec->catfile('.', 'Mediabot', 'DBCommands.pm'));

    $assert->like($db, qr/use Mediabot::SafeCalc/, 'DBCommands imports SafeCalc');
    $assert->like($safe, qr/sub _parse_power/, 'SafeCalc contains a real precedence parser');
    $assert->like($safe, qr/MAX_EXPONENT_ABS/, 'SafeCalc caps exponents');
    $assert->like($safe, qr/MAX_ABS_RESULT/, 'SafeCalc caps result magnitude');
    $assert->unlike($safe, qr/eval\s+\$\w+\b/, 'SafeCalc never string-evals input');
    $assert->unlike($db, qr/eval\s+\$expr\b/, 'mbCalc_ctx no longer string-evals input');
    my $result = Mediabot::SafeCalc::interpret_command(' 0x10', '+', '1 ');
    $assert->is($result->{text}, '0x10 + 1 = 17', 'history text preserves the original expression');
    $assert->is($result->{audit}, '0x10 + 1', 'audit keeps the expression without the answer');
};
