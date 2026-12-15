# t/cases/72_usermodinfo_db_safety.t
# =============================================================================
# Native DBI regression checks for userModinfo_ctx DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

return sub {
    my ($assert) = @_;
    my $probe = do './t/lib/MB1271ModinfoCache.pl' or die $@ || $!;
    $probe->($assert);
};
