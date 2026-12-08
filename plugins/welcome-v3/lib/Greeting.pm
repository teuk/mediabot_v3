package Mediabot::Plugin::V3::WelcomeV3;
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
