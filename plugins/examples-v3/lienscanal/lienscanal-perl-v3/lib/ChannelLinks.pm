package Mediabot::Plugin::V3::TutorialChannelLinks;

use strict;
use warnings;
use utf8;

sub new {
    my ($class) = @_;
    return bless {}, $class;
}

sub command_links {
    my ($self, $context, $invocation) = @_;
    my $args = $invocation->args;
    my $choice = lc($args->[0] // 'doc');
    if (@$args > 1 || ($choice ne 'doc' && $choice ne 'support')) {
        return $context->notice($invocation, 'Usage : lienscanal [doc|support]');
    }

    my $url = $invocation->config_value("${choice}_url");
    unless ($url =~ m{\Ahttps://[A-Za-z0-9][A-Za-z0-9.-]*(?:[/?#][!-~]*)?\z}) {
        return $context->notice($invocation, "Lien HTTPS invalide pour $choice.");
    }

    my $label = $choice eq 'doc' ? 'Documentation' : 'Support';
    return $context->reply($invocation, "$label : $url");
}

1;
