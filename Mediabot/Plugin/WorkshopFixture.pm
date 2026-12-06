package Mediabot::Plugin::WorkshopFixture;

use strict;
use warnings;
use Cwd qw(realpath);
use Errno qw(EEXIST);
use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use JSON::PP ();

use constant MAX_V3_FIXTURE_BYTES => 65536;
use constant MAX_V3_FIXTURE_STEPS => 32;

sub offline_config {
    my $directory = realpath(tempdir('mediabot-workshop-XXXXXX', TMPDIR => 1, CLEANUP => 1))
        or die "Cannot resolve temporary workshop data directory\n";
    return bless { data_dir => $directory }, 'Mediabot::Plugin::WorkshopFixture::Config';
}

sub _read_json {
    my ($path, $label, $max, $from_stdin) = @_;
    my $handle;
    if ($from_stdin) {
        open $handle, '<&', \*STDIN or die "Cannot read $label from standard input: $!\n";
        binmode $handle, ':raw' or die "Cannot set standard input to byte mode: $!\n";
    } else {
        open $handle, '<:raw', $path or die "Cannot read $label '$path': $!\n";
    }
    my $bytes;
    if ($max) {
        my $read = read($handle, $bytes, $max + 1);
        die "Cannot read $label '$path': $!\n" unless defined $read;
        die ucfirst($label) . " exceeds $max bytes\n" if $read > $max;
    } else {
        local $/;
        $bytes = <$handle>;
    }
    close $handle or die "Cannot close $label '$path': $!\n";
    return eval { JSON::PP->new->utf8->decode($bytes) };
}

sub read_request {
    my ($path) = @_;
    my $request = _read_json($path, 'workshop request', MAX_V3_FIXTURE_BYTES, $path eq '-');
    die "Workshop request must be a JSON object\n" unless ref($request) eq 'HASH';
    return $request;
}

sub record_step {
    my ($path, $step) = @_;
    return record_steps($path, [$step]);
}

sub record_steps {
    my ($path, $steps) = @_;
    die "Test fixture must have between 1 and " . MAX_V3_FIXTURE_STEPS . " steps\n"
        unless @$steps && @$steps <= MAX_V3_FIXTURE_STEPS;
    my $bytes = JSON::PP->new->utf8->canonical->pretty->encode({ steps => $steps });
    die "Test fixture exceeds " . MAX_V3_FIXTURE_BYTES . " bytes\n"
        if length($bytes) > MAX_V3_FIXTURE_BYTES;
    return _publish_json($path, $bytes, 'test fixture');
}

sub record_report {
    my ($path, $report) = @_;
    my $bytes = JSON::PP->new->utf8->canonical->pretty->encode($report);
    return _publish_json($path, $bytes, 'workshop report');
}

sub _publish_json {
    my ($path, $bytes, $label) = @_;
    my $temporary = File::Temp->new(
        TEMPLATE => '.workshop-output-XXXXXX', DIR => dirname($path), UNLINK => 1);
    binmode $temporary, ':raw' or die "Cannot set $label output to byte mode: $!\n";
    print {$temporary} $bytes or die "Cannot write $label '$path': $!\n";
    close $temporary or die "Cannot close $label '$path': $!\n";
    # Publish only a complete file and let link refuse existing destinations.
    unless (link($temporary->filename, $path)) {
        die ucfirst($label) . " '$path' already exists\n" if $! == EEXIST;
        die "Cannot create $label '$path': $!\n";
    }
    return;
}

sub read_steps {
    my ($path, %limits) = @_;
    my $fixture = _read_json($path, 'test fixture', $limits{max_bytes}, 0);
    die "Test fixture must be a JSON object with a non-empty steps array\n"
        unless ref($fixture) eq 'HASH' && ref($fixture->{steps}) eq 'ARRAY'
            && @{ $fixture->{steps} };
    if (my $max = $limits{max_steps}) {
        die "Test fixture must contain at most $max steps\n" if @{ $fixture->{steps} } > $max;
    }
    return $fixture->{steps};
}

sub assert_replies {
    my ($step, $expected, $actual) = @_;
    return assert_json($step, 'reply', $expected, $actual);
}

sub assert_json {
    my ($step, $label, $expected, $actual) = @_;
    my $json = JSON::PP->new->canonical->ascii;
    my $want = $json->encode($expected);
    my $got = $json->encode($actual);
    die "Step $step $label mismatch\nExpected: $want\nCaptured: $got\n" unless $got eq $want;
    return;
}

sub Mediabot::Plugin::WorkshopFixture::Config::get {
    return $_[1] eq 'plugins.DATA_DIR' ? $_[0]{data_dir} : undef;
}

1;
