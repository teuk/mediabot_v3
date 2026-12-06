package Mediabot::Plugin::WorkshopChat;

use strict;
use warnings;
use Encode qw(decode FB_CROAK);
use JSON::PP ();
use Mediabot::IRC::CaseMapping qw(fold_irc);
use Mediabot::Plugin::WorkshopFixture ();
use Mediabot::Plugin::WorkshopV3 ();

my $help = <<'HELP';
  !command [args]           Run a public plugin command
  :commands                 List available commands and aliases
  :channel #name            Switch the simulated channel
  :nick NAME                Switch the simulated caller
  :mode on|observe|off      Set the current channel's mode
  :config {"key":"value"}   Replace the current channel's settings
  :quit                     Finish the session
HELP

sub run {
    my (%args) = @_;
    my $record = delete $args{record};
    binmode STDIN, ':raw' or die "Cannot set chat input to byte mode: $!\n";
    binmode STDOUT, ':encoding(UTF-8)' or die "Cannot set chat output to UTF-8: $!\n";
    local $| = 1;
    my $steps = Mediabot::Plugin::WorkshopV3::command_session(%args, run => sub {
        return _read_chat($args{name}, defined($record), @_);
    });
    if (defined($record) && @$steps) {
        Mediabot::Plugin::WorkshopFixture::record_steps($record, $steps);
        printf "Recorded %d step(s). Review the fixture before replaying it.\n", scalar @$steps;
    } elsif (defined $record) {
        print "No commands captured.\n";
    }
    return;
}

sub _read_chat {
    my ($name, $recording, $capture, $commands, $schema) = @_;
    my %known = map { $_ => 1 } @$commands;
    my %session = (channel => '#workshop', nick => 'Pablo', policies => {});
    my $json = JSON::PP->new;
    my $limit = Mediabot::Plugin::WorkshopFixture::MAX_V3_FIXTURE_STEPS;
    my @steps;
    my $interactive = -t STDIN;
    print "Offline chat for $name. Type :help or :commands.\n";

    while (1) {
        print "$session{channel} <$session{nick}> " if $interactive;
        my $raw = <STDIN>;
        if (!defined $raw) {
            die "Cannot read chat input: $!\n" if STDIN->error;
            last;
        }
        my $line = eval { decode('UTF-8', $raw, FB_CROAK) };
        if (!defined $line) {
            print "Expected a UTF-8 line.\n";
            next;
        }
        $line =~ s/\A\s+|\s+\z//g;
        next unless length $line;
        last if $line eq ':quit';
        my $policy = $session{policies}{fold_irc($session{channel})} //= { mode => 'on' };
        if ($line =~ /\A:/) {
            _control($line, \%session, $policy, $commands, $schema, $json);
            next;
        }
        if ($line !~ s/\A!(?=\S)//) {
            print "Type !command, or :help for workshop controls.\n";
            next;
        }
        my ($command, @arguments) = split ' ', $line;
        $command = lc $command;
        if (!$known{$command}) {
            print "Unknown plugin command. Type :commands.\n";
            next;
        }
        if ($recording && @steps >= $limit) {
            print "Recording has $limit steps. Type :quit to save it.\n";
            next;
        }
        my $result = $capture->({
            command => $command, %$policy,
            data => { channel => $session{channel}, nick => $session{nick}, args => \@arguments },
        });
        push @steps, $result->{step} if $recording;
        my $replies = $result->{step}{replies};
        for my $reply (@$replies) {
            # Keep IRC formatting bytes in the fixture, but escape controls on the terminal.
            my @parts = map { s/(\p{Cc})/sprintf '\\x%02X', ord($1)/ger } @$reply;
            printf "%s %s | %s\n", @parts;
        }
        print "($policy->{mode}, $result->{outcome}; no reply)\n" unless @$replies;
    }
    return \@steps;
}

sub _control {
    my ($line, $session, $policy, $commands, $schema, $json) = @_;
    my ($verb, $argument) = split /\s+/, $line, 2;
    $argument //= '';
    if ($verb eq ':help' && $argument eq '') {
        print $help;
    } elsif ($verb eq ':commands' && $argument eq '') {
        print join(' ', map { "!$_" } @$commands), "\n";
    } elsif ($verb eq ':channel' && $argument =~ /\A#[^\s\p{Cc},:]+\z/) {
        $session->{channel} = $argument;
    } elsif ($verb eq ':nick' && $argument =~ /\A[^\s\p{Cc},:!@]+\z/) {
        $session->{nick} = $argument;
    } elsif ($verb eq ':mode' && $argument =~ /\A(?:on|observe|off)\z/) {
        $policy->{mode} = $argument;
    } elsif ($verb eq ':config') {
        my $values = eval { $json->decode($argument) };
        if (ref($values) ne 'HASH') {
            print "Channel config must be a JSON object.\n";
            return;
        }
        my $ok = eval { $schema->normalize($values, allow_missing_required => 1); 1 };
        if (!$ok) {
            my $message = $@;
            $message =~ s/\p{Cc}/ /g;
            $message =~ s/\s+\z//;
            print "Config unchanged: $message\n";
            return;
        }
        $policy->{config} = $values;
    } else {
        print "Invalid workshop control. Type :help.\n";
    }
    return;
}

1;
