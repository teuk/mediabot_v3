package Mediabot::Plugin::WorkshopGuide;

use strict;
use warnings;
use Cwd qw(realpath);
use File::Spec ();
use File::Temp qw(tempdir);
use Mediabot::Plugin::ChannelPolicyV3 ();
use Mediabot::Plugin::ManifestV3 ();
use Mediabot::Plugin::ScaffoldV3 ();
use Mediabot::Plugin::WorkshopV3 ();

sub start {
    my (%args) = @_;
    my ($name, $directory) = @args{qw(name directory)};
    my $temporary = !defined $directory;
    if ($temporary) {
        $directory = realpath(tempdir('mediabot-first-plugin-XXXXXX', TMPDIR => 1))
            or die "Cannot resolve the new workshop directory\n";
    }

    my $starter = eval {
        Mediabot::Plugin::ScaffoldV3::create(name => $name, directory => $directory,
            language => $args{language}, command => $args{command}, template => 'icebreaker');
    };
    if (!$starter) {
        my $error = $@;
        rmdir $directory if $temporary;
        die $error;
    }
    my ($path, $manifest) = Mediabot::Plugin::ManifestV3->load_package($directory, $name);
    my $command = $starter->{command};
    my $source = File::Spec->catfile($path, $manifest->{runtime}{entrypoint});
    my $fixture = File::Spec->catfile($path, 'workshop.session.json');
    my %test = (name => $name, directory => $directory, grants => $starter->{grants});
    local $| = 1;
    print "Created an offline starter at $path\n";
    print "Edit $source\n";
    print "Expected replies live in $path/workshop.test.json\n";
    _check_fixture(%test);

    require Mediabot::Plugin::WorkshopChat;
    print "\nTry !$command and !$command help. Type :quit when done.\n";
    Mediabot::Plugin::WorkshopChat::run(%test, record => $fixture);
    binmode STDOUT, ':raw' or die "Cannot restore workshop output mode: $!\n";
    if (-f $fixture) {
        _check_fixture(%test, fixture => $fixture);
        print "Review the recorded replies in $fixture\n";
    }

    my @grant_options = map { ('--grant', $_) } @{ $starter->{grants} };
    my @location = ('--directory', File::Spec->rel2abs($directory));
    print "\nReopen the console after editing:\n  ",
        _shell_line('perl', 'tools/plugin_v3_workshop.pl', '--chat', $name, @location, @grant_options),
        "\n\nCheck your edits and print the development IRC plan:\n  ",
        ready_command(name => $name, directory => $directory, grants => $starter->{grants}),
        "\n\nFollow docs/PLUGIN_ICEBREAKER_LAB.md or docs/PLUGIN_ICEBREAKER_LAB_FR.md.\n";
    return;
}

sub ready {
    my (%args) = @_;
    my ($name, $directory, $grants, $fixture) = @args{qw(name directory grants fixture)};
    my $channel = $args{channel} // '#test';
    die "Invalid development channel\n"
        unless Mediabot::Plugin::ChannelPolicyV3::_channel_key($channel, 0)
            && $channel !~ /[\s\p{Cc}]/;
    my ($path, $manifest) = Mediabot::Plugin::ManifestV3->load_package($directory, $name);
    my %test = (name => $name, directory => $directory, grants => $grants);
    _check_fixture(%test);
    _check_fixture(%test, fixture => $fixture) if defined $fixture;

    my $destination = File::Spec->catdir('plugins', $name);
    print "\nDevelopment IRC plan (commands to run yourself)\n\n";
    if (!-l $destination && (realpath($destination) // '') eq $path) {
        print "The package is already in this checkout's plugins directory.\n";
    } else {
        print "From the development checkout root, copy the package to a new destination:\n  ",
            _shell_line('test', '!', '-e', $destination), ' && ',
            _shell_line('test', '!', '-L', $destination), ' && ',
            _shell_line('cp', '-a', '--', $path, 'plugins/'), "\n";
    }

    my @required = sort grep {
        my $field = $manifest->{config_schema}{$_};
        $field->{required} && !exists($field->{default});
    } keys %{ $manifest->{config_schema} || {} };
    my @commands = sort grep { $manifest->{commands}{$_}{source} eq 'public' }
        keys %{ $manifest->{commands} };
    print "\nIn Partyline as Owner, with Mediabot joined to $channel:\n";
    print "Supply these required settings as key=value on the policy lines: ",
        join(', ', @required), "\n" if @required;
    print "  .plugins loadv3 $name", (@$grants ? ' ' . join(',', @$grants) : ''), "\n";
    print "  .plugins policy $name $channel observe\n";
    print "  .plugins enable $name\n";
    print "Try ", join(', ', map { "!$_" } @commands),
        " on $channel using the instance's command prefix. Observe mode stays silent.\n" if @commands;
    print "Switch this channel to on and repeat the trial:\n  .plugins policy $name $channel on\n";
    print "Finish the trial:\n  .plugins unload $name\n";
    return;
}

sub ready_command {
    my (%args) = @_;
    return _shell_line('perl', 'tools/plugin_v3_workshop.pl', '--ready', $args{name},
        '--directory', File::Spec->rel2abs($args{directory}),
        (map { ('--grant', $_) } @{ $args{grants} }),
        (defined($args{fixture}) ? ('--fixture', $args{fixture}) : ()));
}

sub _check_fixture {
    my (%args) = @_;
    my $label = $args{fixture} // 'workshop.test.json';
    my $summary = Mediabot::Plugin::WorkshopV3::test_package(%args);
    print "[OK] $label passed $summary->{steps} offline steps.\n";
    return;
}

sub _shell_line {
    return join ' ', map {
        my $word = $_;
        if ($word =~ /\A[-A-Za-z0-9_.,\/:=]+\z/) {
            $word;
        } else {
            $word =~ s/'/'"'"'/g;
            "'$word'";
        }
    } @_;
}

1;
