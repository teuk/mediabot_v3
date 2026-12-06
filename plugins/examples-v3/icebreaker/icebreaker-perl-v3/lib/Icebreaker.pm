package Mediabot::Plugin::V3::WorkshopIcebreaker;

use strict;
use warnings;
use utf8;

my %questions = (
    music => [
        'If your week had a soundtrack, which song would open it?',
        'Which album would you like to hear again for the first time?',
    ],
    games => [
        'Which game would you teach a friend in five minutes?',
        'Which game world would you spend a weekend in?',
    ],
);

sub new {
    my ($class) = @_;
    return bless {}, $class;
}

sub command_icebreaker {
    my ($self, $context, $invocation) = @_;
    my $args = $invocation->args;
    my $topic = lc($args->[0] // $invocation->config_value('default_topic'));
    my $number = $args->[1] // '1';

    if (@$args > 2 || !exists $questions{$topic} || ($number ne '1' && $number ne '2')) {
        my $topics = join ', ', sort keys %questions;
        return $context->notice($invocation, "Topics: $topics. Pick question 1 or 2.");
    }

    return $context->reply($invocation, $questions{$topic}[$number - 1]);
}

1;
