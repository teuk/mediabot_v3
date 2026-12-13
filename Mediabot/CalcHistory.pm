package Mediabot::CalcHistory;

use strict;
use warnings;
use List::Util qw(min);

use constant MAX_ENTRIES => 3;

sub record {
    my ($bot, $nick, $text) = @_;
    my $entries = $bot->{_calc_history}{lc $nick} //= [];
    unshift @$entries, $text;
    splice @$entries, MAX_ENTRIES;
    return;
}

sub clear {
    my ($bot, $nick) = @_;
    delete $bot->{_calc_history}{lc $nick} if $bot->{_calc_history};
    return;
}

# Return a copy so a later calculation cannot shift rows during IRC delivery.
sub recent {
    my ($bot, $nick, $limit) = @_;
    my $entries = $bot->{_calc_history}{lc $nick} // [];
    my $count = min($limit // MAX_ENTRIES, MAX_ENTRIES, scalar @$entries);
    return @$entries[0 .. $count - 1];
}

1;
