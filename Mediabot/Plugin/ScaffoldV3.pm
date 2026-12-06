package Mediabot::Plugin::ScaffoldV3;
use strict;
use warnings;
use utf8;
use Encode qw(encode_utf8);
use File::Basename qw(dirname);
use File::Spec ();
use JSON::PP ();
use Mediabot::Plugin::ManifestV3;
use Mediabot::Plugin::ScaffoldFiles ();

my $examples = File::Spec->rel2abs(File::Spec->catdir(
    dirname(__FILE__), '..', '..', 'plugins', 'examples-v3'));
my %event_templates = (join => 'join-notice', part => 'part-watch',
    topic => 'topic-watch', kick => 'kick-watch');
my @script_languages = qw(python tcl);
my @command_languages = ('perl', @script_languages);

sub template_catalog {
    my @catalog = ({ name => 'command', resource => 'public command',
        languages => [@command_languages], grants => ['irc.reply'] });
    my (undef, $https) = _https_example('python');
    push @catalog, { name => 'https', resource => 'HTTPS command',
        languages => [@script_languages], grants => $https->{capabilities} };
    my (undef, undef, $icebreaker) = _icebreaker_example('perl');
    push @catalog, { name => 'icebreaker', resource => 'conversation cards',
        languages => [@command_languages], grants => $icebreaker->{capabilities} };
    for my $template (sort keys %event_templates) {
        my (undef, undef, $manifest) = _event_example($template, 'python');
        push @catalog, { name => $template, resource => $manifest->{events}[0]{name},
            languages => [@script_languages], grants => $manifest->{capabilities} };
    }
    return @catalog;
}

sub create {
    my (%args)=@_;
    my ($parent,$name,$command)=@args{qw(directory name command)};
    die "Invalid package name\n" unless defined($name) && !ref($name)
        && $name =~ /\A[a-z][a-z0-9]*(?:-[a-z0-9]+)*\z/ && length($name)<=48;
    my $template = $args{template} // 'command';
    die "Unknown package template. Use --list-templates to see available templates\n"
        unless !ref($template) && ($template eq 'command' || $template eq 'https' || $template eq 'icebreaker'
            || exists $event_templates{$template});
    if (exists $event_templates{$template}) {
        die "--command belongs to the command template, the https template or the icebreaker template\n"
            if defined $command;
        return _create_event($parent, $name, $template, $args{language} // 'python');
    }

    $command //= $name =~ s/-/_/gr;
    die "Invalid command name\n" unless !ref($command) && $command =~ /\A[a-z][a-z0-9_]*\z/;
    return _create_https($parent, $name, $command, $args{language} // 'python')
        if $template eq 'https';
    return _create_icebreaker($parent, $name, $command, $args{language} // 'perl')
        if $template eq 'icebreaker';

    my $language = $args{language} // 'perl';
    my %entrypoint = (perl => 'lib/Greeting.pm', python => 'lib/greeting.py',
        tcl => 'lib/greeting.tcl');
    die "Package language must be perl, python or tcl\n"
        unless !ref($language) && exists $entrypoint{$language};
    my $class='Mediabot::Plugin::V3::'.join('',map {ucfirst($_)} split /-/,$name);
    my $native = $language eq 'perl';
    my $manifest={api=>3,name=>$name,version=>'0.1.0',description=>'A small explicit channel greeting.',
        runtime=>{kind=>$language,entrypoint=>$entrypoint{$language},
            ($native ? (class => $class) : ())},activation=>{default=>'off'},
        capabilities=>['irc.reply'],events=>[],jobs=>{},commands=>{$command=>{source=>'public',level=>0,
            help=>'Show the configured channel greeting.',handler=>'command_greet',aliases=>[]}},
        config_schema=>{greeting=>{type=>'string',default=>($native ? 'Hello from this channel.' : 'Bonjour'),
            min_length=>1,max_length=>160}}};
    Mediabot::Plugin::ManifestV3->validate($manifest, expected_name => $name);
    my $code;
    if ($native) {
        $code = _perl_source($class);
    } else {
        require Mediabot::Plugin::ScriptWorkshop;
        $code = Mediabot::Plugin::ScriptWorkshop::greeting_source($language, 'greeting');
    }
    my $readme="# $name\n\nDefault-off API v3 example; capability: irc.reply only.\n"
        ."No database, HTTP, events, jobs or automatic messages.\n\n"
        ."From the Mediabot checkout, verify your changes before installing the plugin:\n\n```bash\n"
        ."perl tools/plugin_v3_workshop.pl --validate $name --grant irc.reply --directory plugins\n"
        ."perl tools/plugin_v3_workshop.pl --test $name --grant irc.reply --directory plugins\n"
        ."```\n\nUse the parent directory you passed to --create if it differs from plugins.\n\n"
        ."Edit workshop.test.json alongside the plugin when its behavior changes.\n\n"
        ."Try first on development #test, as an Owner in Partyline:\n\n```text\n"
        .".plugins loadv3 $name irc.reply\n.plugins policy $name #test observe\n.plugins enable $name\n"
        ."```\n\nIn #test, invoke !$command: observe remains silent. Then explicitly choose\n"
        .".plugins policy $name #test on and invoke !$command again.\n"
        ."Use the actual public prefix of your instance. Other channels stay off.\n\n"
        ."Rollback: .plugins policy $name #test off, .plugins disable $name,\n"
        ."then .plugins unload $name. Existing core permissions still apply.\n"
        ."For a complete checked walkthrough see docs/PLUGIN_WORKSHOP.md.\n";
    my %files = (
        'plugin.json' => JSON::PP->new->canonical->pretty->encode($manifest),
        'workshop.test.json' => _greeting_fixture($command, $native),
        $entrypoint{$language} => $code,
        'README.md' => $readme,
    );
    my $dest = Mediabot::Plugin::ScaffoldFiles::write_package($parent, $name, \%files, 'lib');
    return {directory => $dest, name => $name, command => $command,
        grants => $manifest->{capabilities}};
}

sub _https_example {
    my ($language) = @_;
    my $example = "http-probe-$language-v3";
    my $source = File::Spec->catdir($examples, 'http-check', $example);
    my $manifest = Mediabot::Plugin::ManifestV3->load_file(
        File::Spec->catfile($source, 'plugin.json'), expected_name => $example);
    my @commands = keys %{ $manifest->{commands} };
    die "Invalid HTTPS example for $language\n"
        unless $manifest->{runtime}{kind} eq $language && @commands == 1
            && exists $manifest->{commands}{$commands[0]}{http_get};
    return ($source, $manifest, $commands[0]);
}

sub _create_https {
    my ($parent, $name, $command, $language) = @_;
    die "The https template supports Python or Tcl\n"
        unless !ref($language) && grep { $_ eq $language } @script_languages;
    my ($source, $manifest, $example_command) = _https_example($language);
    my $entrypoint = $manifest->{runtime}{entrypoint};
    $manifest->{name} = $name;
    $manifest->{commands}{$command} = delete $manifest->{commands}{$example_command};
    Mediabot::Plugin::ManifestV3->validate($manifest, expected_name => $name);

    my $json = JSON::PP->new->utf8->canonical->pretty;
    my $fixture = _renamed_command_fixture(
        File::Spec->catfile($source, 'workshop.test.json'), $example_command, $command, $json);

    my $readme = <<"README";
# $name

This default-off API v3 package starts with a public HTTPS probe.
From the Mediabot checkout, check the manifest and run the offline fixture.
Add --directory with the same parent if you created it outside plugins.

    perl tools/plugin_v3_workshop.pl --inspect $name
    perl tools/plugin_v3_workshop.pl --test $name --grant http.fetch --grant irc.reply

To adapt it, edit http_get in plugin.json, the response parser in
$entrypoint and the expected replies in workshop.test.json.
The fixture supplies an HTTP status and body without contacting the endpoint.

From the development bot's Partyline as an Owner, use a joined test channel.

    .plugins loadv3 $name http.fetch,irc.reply
    .plugins policy $name #test on
    .plugins enable $name

On #test, invoke !$command with your instance's actual prefix.
See docs/SCRIPT_HTTPS_TUTORIAL.md for the Tcl and Python walkthrough.
README

    my %files = (
        'plugin.json' => $json->encode($manifest),
        'workshop.test.json' => $json->encode($fixture),
        $entrypoint => _read_template(File::Spec->catfile($source, $entrypoint)),
        'README.md' => encode_utf8($readme),
    );
    my $dest = Mediabot::Plugin::ScaffoldFiles::write_package($parent, $name, \%files, 'lib');
    return {directory => $dest, name => $name, command => $command,
        grants => $manifest->{capabilities}};
}

sub _renamed_command_fixture {
    my ($path, $original, $command, $json) = @_;
    my $fixture = $json->decode(_read_template($path));
    for my $step (@{ $fixture->{steps} }) {
        die "Unexpected command in template fixture '$path'\n"
            unless ($step->{command} // '') eq $original;
        $step->{command} = $command;
    }
    return $fixture;
}

sub _icebreaker_example {
    my ($language) = @_;
    my $directory = File::Spec->catdir($examples, 'icebreaker');
    my $example = "icebreaker-$language-v3";
    my $source = File::Spec->catdir($directory, $example);
    my $manifest = Mediabot::Plugin::ManifestV3->load_file(
        File::Spec->catfile($source, 'plugin.json'), expected_name => $example);
    die "Invalid icebreaker example for $language\n"
        unless $manifest->{runtime}{kind} eq $language
            && keys(%{ $manifest->{commands} }) == 1 && exists $manifest->{commands}{icebreaker};
    return ($directory, $source, $manifest);
}

sub _create_icebreaker {
    my ($parent, $name, $command, $language) = @_;
    die "The icebreaker template supports Perl, Python or Tcl\n"
        unless !ref($language) && grep { $_ eq $language } @command_languages;
    my ($directory, $source, $manifest) = _icebreaker_example($language);
    my $entrypoint = $manifest->{runtime}{entrypoint};
    my $code = _read_template(File::Spec->catfile($source, $entrypoint));
    if ($language eq 'perl') {
        my $original = $manifest->{runtime}{class};
        my $class = 'Mediabot::Plugin::V3::WorkshopIcebreaker::' . ($name =~ tr/-/_/r);
        $code =~ s/^package \Q$original\E;/package $class;/m
            or die "Missing icebreaker package declaration\n";
        $manifest->{runtime}{class} = $class;
    }
    $manifest->{name} = $name;
    $manifest->{commands}{$command} = delete $manifest->{commands}{icebreaker};
    Mediabot::Plugin::ManifestV3->validate($manifest, expected_name => $name);

    my $json = JSON::PP->new->utf8->canonical->pretty;
    my $fixture = _renamed_command_fixture(
        File::Spec->catfile($directory, 'workshop.test.json'), 'icebreaker', $command, $json);
    my $readme = <<"README";
# $name

This default-off API v3 package offers conversation questions.
Try !$command or !$command games 2 on a development channel after
granting irc.reply and irc.notice and enabling that channel.

Work offline from the Mediabot checkout. Match the directory used for creation.

    perl tools/plugin_v3_workshop.pl --test $name --grant irc.reply --grant irc.notice

Open $entrypoint to edit the cards and workshop.test.json to update the
expected replies. See docs/PLUGIN_ICEBREAKER_LAB.md and its French
translation for the complete exercise.
README

    my %files = (
        'plugin.json' => $json->encode($manifest),
        'workshop.test.json' => $json->encode($fixture),
        $entrypoint => $code,
        'README.md' => $readme,
    );
    my $dest = Mediabot::Plugin::ScaffoldFiles::write_package($parent, $name, \%files, 'lib');
    return {directory => $dest, name => $name, command => $command,
        grants => $manifest->{capabilities}};
}

sub _event_example {
    my ($template, $language) = @_;
    my $slug = $event_templates{$template};
    my $directory = File::Spec->catdir($examples, $slug);
    my $example = "$slug-$language-v3";
    my $source = File::Spec->catdir($directory, $example);
    my $manifest = Mediabot::Plugin::ManifestV3->load_file(
        File::Spec->catfile($source, 'plugin.json'), expected_name => $example);
    die "Invalid example for the $template template in $language\n"
        unless $manifest->{runtime}{kind} eq $language && @{ $manifest->{events} } == 1
            && $manifest->{events}[0]{name} eq "irc.channel.$template";
    return ($directory, $source, $manifest);
}

sub _create_event {
    my ($parent, $name, $template, $language) = @_;
    die "The $template template supports Python or Tcl\n"
        unless !ref($language) && grep { $_ eq $language } @script_languages;
    my ($directory, $source, $manifest) = _event_example($template, $language);
    my $entrypoint = $manifest->{runtime}{entrypoint};
    my $event = $manifest->{events}[0]{name};
    my $workshop_grants = join ' ', map { "--grant $_" } @{ $manifest->{capabilities} };
    my $partyline_grants = join ',', @{ $manifest->{capabilities} };
    $manifest->{name} = $name;
    Mediabot::Plugin::ManifestV3->validate($manifest, expected_name => $name);

    my $readme = <<"README";
# $name

$manifest->{description}

This API v3 package starts disabled and subscribes to $event.
Edit $entrypoint for the handler and plugin.json for the channel settings.

Run these commands from the Mediabot checkout. Add the same --directory
option to both commands if you created the package in a custom directory.

    perl tools/plugin_v3_workshop.pl --validate $name $workshop_grants
    perl tools/plugin_v3_workshop.pl --test $name $workshop_grants

Edit workshop.test.json alongside the handler when its behavior changes.
The supplied scenario checks two channels and the observe and off modes.

To try it on a development channel, load the package from the instance's
plugins directory and use Partyline as an Owner.

    .plugins loadv3 $name $partyline_grants
    .plugins policy $name #test observe
    .plugins enable $name

The handler runs silently in observe. Switch to on and trigger the
event on the development channel. Unload the package after the trial.

    .plugins policy $name #test on
    .plugins unload $name
README

    my %files = (
        'plugin.json' => JSON::PP->new->canonical->pretty->utf8->encode($manifest),
        'workshop.test.json' => _read_template(File::Spec->catfile($directory, 'workshop.test.json')),
        $entrypoint => _read_template(File::Spec->catfile($source, $entrypoint)),
        'README.md' => encode_utf8($readme),
    );
    my $dest = Mediabot::Plugin::ScaffoldFiles::write_package($parent, $name, \%files, 'lib');
    return {directory => $dest, name => $name, event => $event,
        grants => $manifest->{capabilities}};
}

sub _read_template {
    my ($path) = @_;
    open my $file, '<:raw', $path or die "Cannot open template '$path': $!\n";
    local $/;
    my $content = <$file>;
    close $file or die "Cannot close template '$path': $!\n";
    die "Empty template '$path'\n" unless defined $content && length $content;
    return $content;
}

sub _greeting_fixture {
    my ($command, $native) = @_;
    my $default = $native ? 'Hello from this channel.' : 'Bonjour, Pablo!';
    my $configured = $native ? 'Salut' : 'Salut, Élodie!';
    return JSON::PP->new->canonical->pretty->ascii->encode({steps => [
        { command => $command, replies => [['PRIVMSG', '#workshop', $default]] },
        { command => $command, config => { greeting => 'Salut' },
            data => { channel => '#atelier', args => ['Élodie'] },
            replies => [['PRIVMSG', '#atelier', $configured]] },
        { command => $command, mode => 'observe', replies => [] },
        { command => $command, mode => 'off', replies => [] },
    ]});
}

sub _perl_source {
    my ($class) = @_;
    my $code = <<'CODE';
package __CLASS__;
use strict;
use warnings;
use utf8;
sub new {
    my ($class,%args)=@_;
    die "PluginContext required\n" unless ref($args{context})
        && eval {$args{context}->isa('Mediabot::PluginContext')};
    return bless {started=>0},$class;
}
sub start {$_[0]{started}=1;return 1}
sub stop {$_[0]{started}=0;return 1}
sub command_greet {
    my ($self,$context,$invocation)=@_;
    return unless $self->{started};
    return $context->reply($invocation,$invocation->config_value('greeting'));
}
1;
CODE
    $code =~ s/__CLASS__/$class/g;
    return $code;
}

1;
