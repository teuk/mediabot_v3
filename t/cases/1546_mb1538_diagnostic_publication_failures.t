use strict;
use warnings;
use File::Temp qw(tempdir);
use Mediabot::Diagnostics::Publisher ();

{
    package MB1538::Log;
    sub log { push @{$_[0]}, $_[2] }
}

return sub {
    my ($assert) = @_;
    my $dir = tempdir(CLEANUP => 1);
    my $log = bless [], 'MB1538::Log';
    my $bot = {logger => $log};
    my $publisher = Mediabot::Diagnostics::Publisher->new(
        bot => $bot, directory => $dir, channels => ['#alpha', '#beta']);
    my %healthy;
    my %id = ('#alpha' => 1, '#beta' => 2);
    no warnings 'redefine';
    local *Mediabot::Diagnostics::Channel::collect = sub {
        my (undef, $channel) = @_;
        return {channel => $channel, channel_id => $id{$channel},
            database => $healthy{$channel} ? 'fresh' : 'error'};
    };

    $healthy{'#beta'} = 1;
    my @results = map { $publisher->tick } 1..4;
    $assert->is(join(',', @results), '0,1,0,1', 'healthy channel keeps publishing');
    $assert->ok(-f "$dir/2.json" && !-e "$dir/1.json", 'only fresh reports published');
    $assert->is(scalar @$log, 1, 'peer success does not repeat the first failure');

    $healthy{'#beta'} = 0;
    $publisher->tick for 1..4;
    $assert->is(scalar @$log, 2, 'one failure notice for each failing channel');

    $healthy{'#alpha'} = 1;
    $publisher->tick for 1..2;
    $healthy{'#alpha'} = 0;
    $publisher->tick for 1..2;
    $assert->is(scalar @$log, 3, 'only a recovered channel starts a new failure streak');
    $assert->is(join('|', @$log), join('|', ('Channel diagnostic publication unavailable') x 3),
        'diagnostic notices contain no channel names or raw errors');
};
