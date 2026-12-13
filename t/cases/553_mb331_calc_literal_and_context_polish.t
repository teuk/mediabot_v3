# t/cases/553_mb331_calc_literal_and_context_polish.t
# =============================================================================
# mb331 — warning-free numeric literals, Context-safe calc replies, and a
# functional calclast [1-3] argument.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;
use Mediabot::SafeCalc qw(evaluate_expression format_result);

sub _slurp_553 {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

use Mediabot::Help::Catalogue ();
use Mediabot::CalcHistory ();

return sub {
    my ($assert) = @_;

    my @warnings;
    my $long_hex = '0x' . ('F' x 80);
    my $hex_value;
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $hex_value = evaluate_expression($long_hex);
    }

    $assert->is(scalar(@warnings), 0,
        'long hexadecimal literal emits no Perl portability/overflow warning');
    $assert->ok(defined($hex_value) && $hex_value > 0,
        'long hexadecimal literal remains a bounded numeric value');
    $assert->is(evaluate_expression('0x41+1'), 66,
        'ordinary hexadecimal arithmetic remains compatible');

    my @decimal_warnings;
    my $decimal_error = '';
    {
        local $SIG{__WARN__} = sub { push @decimal_warnings, @_ };
        my $ok = eval { evaluate_expression('1e999999'); 1 };
        $decimal_error = $@ unless $ok;
    }
    $assert->is(scalar(@decimal_warnings), 0,
        'oversized scientific literal emits no unhandled Perl warning');
    $assert->like($decimal_error, qr/Number too large/,
        'oversized scientific literal is rejected cleanly');

    my $safe = _slurp_553(File::Spec->catfile('.', 'Mediabot', 'SafeCalc.pm'));
    my $user = _slurp_553(File::Spec->catfile('.', 'Mediabot', 'UserCommands.pm'));
    my $main = _slurp_553(File::Spec->catfile('.', 'Mediabot', 'Mediabot.pm'));

    $assert->like($safe, qr/sub _parse_hex_literal/,
        'SafeCalc has an explicit warning-free hexadecimal parser');
    $assert->like($safe, qr/sub _parse_decimal_literal/,
        'SafeCalc validates decimal/scientific conversion');
    $assert->unlike($safe, qr/number\s*=>\s*hex\(/,
        'tokenizer no longer calls Perl hex() directly on IRC input');

    for my $case (
        ['0', 'result', '0 = 0'],
        ['1/0', 'error', 'calc error: Division by zero.'],
        ['unknown_name', 'notice', 'Expression not allowed.'],
    ) {
        my ($expr, $kind, $text) = @$case;
        my $command = Mediabot::SafeCalc::interpret_command($expr);
        $assert->is($command->{kind}, $kind, "delivery decision for $expr");
        $assert->is($command->{text}, $text, "reply text for $expr");
    }

    $assert->like($user, qr/Syntax: calclast \[1-3 or clear\]/,
        'calclast validates its documented optional count');
    my $bot = { _calc_history => { alice => ['old'] } };
    $assert->is(join(',', Mediabot::CalcHistory::recent($bot, 'ALICE', 2)), 'old',
        'existing history can be read with fewer entries than requested');
    Mediabot::CalcHistory::record($bot, 'Alice', $_) for qw(first second third);
    my @snapshot = Mediabot::CalcHistory::recent($bot, 'alice', 2);
    Mediabot::CalcHistory::record($bot, 'ALICE', 'fourth');
    $assert->is(join(',', @snapshot), 'third,second', 'pending rows retain their original order');
    $assert->is(join(',', Mediabot::CalcHistory::recent($bot, 'Alice')), 'fourth,third,second',
        'the default history retains three entries across nickname case changes');
    my @other = Mediabot::CalcHistory::recent($bot, 'Alice_');
    $assert->is(scalar @other, 0, 'a different nickname has its own history');
    $assert->like($user, qr/\$ctx->reply\('Last ' \. \$shown/,
        'calclast uses Context for public/private routing');
    $assert->like(Mediabot::Help::Catalogue::catalogue_text(), qr/calclast\|calclast \[1-3 or clear\]\|public\|/,
        'help advertises the functional calclast count');
};
