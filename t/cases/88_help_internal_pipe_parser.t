# t/cases/88_help_internal_pipe_parser.t
# =============================================================================
# Regression checks for the internal help table parser.
#
# Some help syntaxes legitimately contain pipes:
#   <mask|nick>
#   [timezone|user]
#   [on|off]
#
# The parser must preserve those pipes in the syntax instead of shifting the
# level/description fields.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use Mediabot::Help::Catalogue ();

return sub {
    my ($assert) = @_;
    my %help = Mediabot::Help::Catalogue::internal_commands();
    $assert->is(
        $help{ban}->{syntax},
        'ban #channel <mask|nick> [duration]',
        'ban syntax preserves <mask|nick>'
    );

    $assert->is(
        $help{ban}->{level},
        'operator+',
        'ban level remains operator+'
    );

    $assert->is(
        $help{date}->{syntax},
        'date [timezone|user]',
        'date syntax preserves [timezone|user]'
    );

    $assert->is(
        $help{hailo_chatter}->{syntax},
        'hailo_chatter [on|off]',
        'hailo_chatter syntax preserves [on|off]'
    );

    $assert->is(
        $help{ignore}->{syntax},
        'ignore <nick|mask>',
        'ignore syntax preserves <nick|mask>'
    );

    $assert->is(
        $help{q}->{syntax},
        'q [nick|search]',
        'q syntax preserves [nick|search]'
    );

    $assert->is(
        $help{msg}->{syntax},
        'msg <nick|#channel> <text>',
        'msg syntax preserves <nick|#channel>'
    );
};
