package Mediabot::Plugin::WorkshopBundle;

use strict;
use warnings;
use Cwd qw(realpath);
use Digest::SHA qw(sha256_hex);
use Errno qw(EEXIST);
use Fcntl qw(O_RDONLY O_NOFOLLOW O_NONBLOCK);
use File::Basename qw(dirname);
use File::Spec ();
use File::Temp qw(tempdir);
use IO::Compress::Zip ();
use IO::Uncompress::Unzip ();
use JSON::PP ();
use Mediabot::Plugin::ManifestV3 ();
use Mediabot::Plugin::ScaffoldFiles ();

use constant {
    INDEX_FILE => 'workshop-bundle.json',
    FORMAT     => 'mediabot-workshop-zip-v1',
    EXTRA      => 'workshop.extra.test.json',
    MAX_FILES  => 64,
    MAX_BYTES  => 1024 * 1024,
    MAX_ZIP    => 2 * 1024 * 1024,
    MAX_INDEX  => 32768,
};

sub pack {
    my (%args) = @_;
    my ($name, $directory, $grants, $output) = @args{qw(name directory grants output)};
    $output //= "$name.zip";
    die "Bundle output must be a file path\n" unless length($output) && $output ne '-';
    die "Bundle '$output' already exists\n" if -e $output || -l $output;
    die "Bundle output directory does not exist\n" unless -d dirname($output);
    my ($path, $manifest) = Mediabot::Plugin::ManifestV3->load_package($directory, $name);
    Mediabot::Plugin::ManifestV3->resolve_entrypoint($path, $manifest);
    my @paths = ('plugin.json', 'workshop.test.json', $manifest->{runtime}{entrypoint});
    for my $optional (qw(README.md LICENSE LICENSE.md LICENSE.txt)) {
        my $local = File::Spec->catfile($path, $optional);
        push @paths, $optional if -e $local || -l $local;
    }

    my %files;
    my $remaining = MAX_BYTES;
    for my $relative (@paths, @{ $args{include} }) {
        next if exists $files{$relative};
        die "Too many bundle files\n" if keys(%files) >= MAX_FILES;
        my $source = _package_file($path, $relative);
        $files{$relative} = _read_regular($source, $remaining);
        $remaining -= length($files{$relative});
    }
    if (defined $args{fixture}) {
        die "Extra fixture name " . EXTRA . " is already selected\n" if exists $files{+EXTRA};
        die "Too many bundle files\n" if keys(%files) >= MAX_FILES;
        $files{+EXTRA} = _read_regular($args{fixture}, $remaining);
    }
    my $index = {
        format => FORMAT, package => $name, grants => $grants,
        files => { map { $_ => sha256_hex($files{$_}) } keys %files },
    };
    _validate_index($index, \%files);

    my ($baseline, $extra) = _test_files($index, \%files);
    my $bytes = _encode_zip($index, \%files);
    _publish($output, $bytes);
    return { path => $output, sha256 => sha256_hex($bytes), steps => $baseline->{steps},
        extra_steps => $extra ? $extra->{steps} : 0 };
}

sub unpack {
    my (%args) = @_;
    my ($index, $files) = _read_bundle(@args{qw(archive sha256)});
    my $name = $index->{package};
    my $directory = $args{directory};
    my $temporary = !defined $directory;
    if ($temporary) {
        $directory = realpath(tempdir('mediabot-received-XXXXXX', TMPDIR => 1))
            or die "Cannot resolve bundle import directory\n";
    }
    my $path = eval { _write_package($directory, $name, $files) };
    if (!$path) {
        my $error = $@;
        rmdir $directory if $temporary;
        die $error;
    }
    return { name => $name, directory => $directory, path => $path,
        grants => $index->{grants}, extra => exists($files->{+EXTRA}) ? File::Spec->catfile($path, EXTRA) : undef };
}

sub check {
    my (%args) = @_;
    my $report = $args{report};
    $report->{phase} = 'archive';
    my ($index, $files) = _read_bundle(@args{qw(archive sha256)}, $report);
    $report->{package} = $index->{package};
    $report->{grants} = $index->{grants};
    _test_files($index, $files, $report);
    $report->{phase} = 'complete';
    return $report;
}

sub _read_bundle {
    my ($archive, $expected, $report) = @_;
    die "--sha256 expects 64 hexadecimal digits\n"
        if defined($expected) && $expected !~ /\A[0-9a-fA-F]{64}\z/;
    my $bytes = _read_regular($archive, MAX_ZIP);
    my $sha256 = sha256_hex($bytes);
    $report->{sha256} = $sha256 if $report;
    die "Bundle SHA-256 mismatch\n" if defined($expected) && $sha256 ne lc($expected);
    return _decode_zip($bytes);
}

sub _test_files {
    my ($index, $files, $report) = @_;
    my @fixtures = map { { name => $_, status => 'not_run', steps => [] } }
        ('workshop.test.json', (exists($files->{+EXTRA}) ? EXTRA : ()));
    if ($report) {
        $report->{phase} = 'staging';
        $report->{fixtures} = \@fixtures;
    }

    # Test the selected bytes in a clean directory.
    my $stage = File::Temp->newdir('mediabot-bundle-check-XXXXXX', TMPDIR => 1);
    my $root = realpath($stage->dirname) or die "Cannot resolve bundle staging directory\n";
    my $package = _write_package($root, $index->{package}, $files);
    require Mediabot::Plugin::WorkshopV3;
    $report->{phase} = 'replay' if $report;

    my @summaries;
    for my $fixture (@fixtures) {
        $fixture->{status} = 'failed';
        my $summary = eval {
            Mediabot::Plugin::WorkshopV3::test_package(name => $index->{package},
                directory => $root, grants => $index->{grants},
                fixture => File::Spec->catfile($package, $fixture->{name}),
                report => $report ? $fixture : undef);
        };
        die "$fixture->{name}: $@" unless $summary;
        $fixture->{status} = 'passed';
        push @summaries, $summary;
    }
    return @summaries;
}

sub _relative_file {
    my ($path) = @_;
    return defined($path) && !ref($path) && length($path) <= 240
        && $path =~ /\A[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*(?:\/[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*)*\z/;
}

sub _slug {
    my ($name) = @_;
    return defined($name) && !ref($name) && $name =~ /\A[a-z0-9][a-z0-9-]{0,47}\z/;
}

sub _package_file {
    my ($path, $relative) = @_;
    die "Invalid relative bundle file name\n" unless _relative_file($relative);
    for my $part (split '/', $relative) {
        $path = File::Spec->catfile($path, $part);
        die "Bundle files must not use symlinks\n" if -l $path;
    }
    return $path;
}

sub _read_regular {
    my ($path, $max) = @_;
    die "Not a regular non-symlink file: '$path'\n" unless -f $path && !-l $path;
    sysopen my $file, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK or die "Cannot open '$path': $!\n";
    binmode $file, ':raw' or die "Cannot set byte mode for '$path': $!\n";
    die "Not a regular file: '$path'\n" unless -f $file;
    my $read = read($file, my $bytes, $max + 1);
    die "Cannot read '$path': $!\n" unless defined $read;
    die "Bundle size limit exceeded at '$path'\n" if $read > $max;
    close $file or die "Cannot close '$path': $!\n";
    return $bytes;
}

sub _write_package {
    my ($root, $name, $files) = @_;
    my %parents;
    for my $file (keys %$files) {
        for (my $parent = dirname($file); $parent ne '.'; $parent = dirname($parent)) {
            die "Bundle file conflicts with a directory\n" if exists $files->{$parent};
            $parents{$parent} = 1;
        }
    }
    return Mediabot::Plugin::ScaffoldFiles::write_package($root, $name, $files, sort keys %parents);
}

sub _validate_index {
    my ($index, $files) = @_;
    die "Invalid Workshop bundle index\n"
        unless ref($index) eq 'HASH' && ($index->{format} // '') eq FORMAT
            && _slug($index->{package}) && ref($index->{grants}) eq 'ARRAY'
            && ref($index->{files}) eq 'HASH' && keys(%{ $index->{files} }) == keys(%$files);
    for my $path (keys %$files) {
        die "Bundle member checksum mismatch\n"
            unless ($index->{files}{$path} // '') eq sha256_hex($files->{$path});
    }
    die "Bundle needs plugin.json and workshop.test.json\n"
        unless exists($files->{'plugin.json'}) && exists($files->{'workshop.test.json'});
    die "Bundle plugin.json exceeds the manifest size limit\n"
        if length($files->{'plugin.json'}) > $Mediabot::Plugin::ManifestV3::MAX_MANIFEST_BYTES;
    my $manifest = eval { JSON::PP->new->utf8->decode($files->{'plugin.json'}) };
    Mediabot::Plugin::ManifestV3->validate($manifest, expected_name => $index->{package});
    die "Bundle is missing the plugin entrypoint\n" unless exists $files->{ $manifest->{runtime}{entrypoint} };
    my %allowed = map { $_ => 1 } @{ $manifest->{capabilities} };
    my %seen;
    for my $grant (@{ $index->{grants} }) {
        die "Invalid Workshop bundle grant\n"
            unless defined($grant) && !ref($grant) && $allowed{$grant} && !$seen{$grant}++;
    }
    return;
}

sub _encode_zip {
    my ($index, $files) = @_;
    my $bytes = '';
    my $zip = IO::Compress::Zip->new(\$bytes, Name => INDEX_FILE)
        or die "Cannot create Workshop ZIP: $IO::Compress::Zip::ZipError\n";
    my $metadata = JSON::PP->new->utf8->canonical->pretty->encode($index);
    $zip->print($metadata) or die "Cannot write Workshop ZIP index\n";
    for my $path (sort keys %$files) {
        $zip->newStream(Name => "$index->{package}/$path") or die "Cannot add Workshop ZIP member\n";
        $zip->print($files->{$path}) or die "Cannot write Workshop ZIP member\n";
    }
    $zip->close or die "Cannot finish Workshop ZIP\n";
    return $bytes;
}

sub _decode_zip {
    my ($bytes) = @_;
    my $zip = IO::Uncompress::Unzip->new(\$bytes, Strict => 1, Transparent => 0)
        or die "Cannot read Workshop ZIP: $IO::Uncompress::Unzip::UnzipError\n";
    my %members;
    my $remaining = MAX_BYTES + MAX_INDEX;
    while (1) {
        my $name = $zip->getHeaderInfo->{Name};
        my ($root, $file) = split '/', ($name // ''), 2;
        die "Invalid Workshop ZIP member\n"
            unless defined($name) && ($name eq INDEX_FILE || (_slug($root) && _relative_file($file)));
        die "Duplicate Workshop ZIP member\n" if exists $members{$name};
        die "Too many Workshop ZIP members\n" if keys(%members) >= MAX_FILES + 1;
        my $member = '';
        while (1) {
            my $read = $zip->read(my $chunk, 8192);
            die "Cannot decompress Workshop ZIP member\n" if !defined($read) || $read < 0;
            last if !$read;
            $remaining -= $read;
            die "Expanded Workshop ZIP exceeds the size limit\n" if $remaining < 0;
            $member .= $chunk;
        }
        $members{$name} = $member;
        my $next = $zip->nextStream;
        die "Cannot read next Workshop ZIP member\n" if !defined($next) || $next < 0;
        last if !$next;
    }
    $zip->close or die "Cannot close Workshop ZIP\n";
    my $metadata = delete $members{+INDEX_FILE};
    die "Workshop ZIP index missing or too large\n"
        unless defined($metadata) && length($metadata) <= MAX_INDEX;
    my $index = eval { JSON::PP->new->utf8->decode($metadata) };
    die "Invalid Workshop bundle package\n" unless ref($index) eq 'HASH' && _slug($index->{package});
    my %files;
    for my $member (keys %members) {
        my ($relative) = $member =~ m{\A\Q$index->{package}\E/(.+)\z};
        die "Workshop ZIP member is outside its package\n" unless defined $relative;
        $files{$relative} = $members{$member};
    }
    die "Expanded Workshop ZIP exceeds the package size limit\n"
        if $remaining + length($metadata) < MAX_INDEX;
    _validate_index($index, \%files);
    return ($index, \%files);
}

sub _publish {
    my ($path, $bytes) = @_;
    my $file = File::Temp->new(TEMPLATE => '.workshop-zip-XXXXXX', DIR => dirname($path), UNLINK => 1);
    binmode $file, ':raw' or die "Cannot set Workshop ZIP byte mode: $!\n";
    print {$file} $bytes or die "Cannot write Workshop ZIP: $!\n";
    close $file or die "Cannot close Workshop ZIP: $!\n";
    unless (link($file->filename, $path)) {
        die "Bundle '$path' already exists\n" if $! == EEXIST;
        die "Cannot publish Workshop ZIP '$path': $!\n";
    }
    return;
}

1;
