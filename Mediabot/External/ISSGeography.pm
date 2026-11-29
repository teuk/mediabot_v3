package Mediabot::External::ISSGeography;

use strict;
use warnings;
use utf8;
use File::Basename qw(dirname);
use File::Spec;
use JSON::MaybeXS qw(decode_json);

my $map_file = File::Spec->catfile(dirname(File::Spec->rel2abs(__FILE__)), 'data', 'iss_geography.json');

sub _load_map {
    open my $fh, '<:raw', $map_file or return;
    local $/;
    my $index = eval { decode_json(scalar <$fh>) };
    close $fh;
    return $index;
}

sub _inside_ring {
    my ($x, $y, $ring) = @_;
    my ($previous_x, $previous_y) = @{$ring->[-1]};
    my $inside = 0;
    for my $point (@$ring) {
        my ($next_x, $next_y) = @$point;
        # Count crossings of a ray that points east. The strict y comparison
        # counts a vertex on the ray once and skips horizontal edges.
        if (($next_y > $y) != ($previous_y > $y)) {
            my $crossing = $next_x + ($y - $next_y) * ($previous_x - $next_x) / ($previous_y - $next_y);
            $inside = !$inside if $x < $crossing;
        }
        ($previous_x, $previous_y) = ($next_x, $next_y);
    }
    return $inside;
}

sub _covers {
    my ($x, $y, $polygons) = @_;
    for my $polygon (@$polygons) {
        my ($bounds, $exterior, @holes) = @$polygon;
        next if $x < $bounds->[0] || $y < $bounds->[1] || $x > $bounds->[2] || $y > $bounds->[3];
        return 1 if _inside_ring($x, $y, $exterior) && !grep { _inside_ring($x, $y, $_) } @holes;
    }
    return 0;
}

# Input is the station's validated longitude and latitude, in degrees.
# Natural Earth's polygons are split at ±180°, so rings never wrap the map.
sub locate {
    my ($lon, $lat) = @_;
    my $index = _load_map();
    return unless ref($index) eq 'HASH';
    $lon = -180 if $lon == 180;
    for my $region (@{$index->{land}}) {
        return [@$region[0, 1]] if _covers($lon, $lat, $region->[2]);
    }
    return unless _covers($lon, $lat, $index->{ocean});
    for my $region (@{$index->{marine}}) {
        return [@$region[0, 1]] if _covers($lon, $lat, $region->[2]);
    }
    return ['au-dessus de la mer', 'over the sea'];
}

1;
