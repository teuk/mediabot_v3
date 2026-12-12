use strict;
use warnings;
use Encode qw(encode decode FB_CROAK LEAVE_SRC);
use Mediabot::IRC::Sender ();
use Mediabot::IRC::Target ();
use Mediabot::IRC::Text ();
use Mediabot::IRC::TextBudget ();

{
    package MB327::Transport;
    sub do_PRIVMSG {
        my ($self, %args) = @_;
        push @$self, [$args{target}, $args{text}];
    }

    package MB327::Logger;
    sub log { }
}

return sub {
    my ($assert) = @_;
    no warnings qw(once redefine);
    local *Mediabot::Helpers::_is_irc_channel_target = \&Mediabot::IRC::Target::is_channel;
    local *Mediabot::Helpers::_sanitize_irc_text = \&Mediabot::IRC::Text::sanitize_line;
    local *Mediabot::Helpers::_split_text_for_irc = \&Mediabot::IRC::TextBudget::_split_text_for_irc;
    local *Mediabot::Helpers::_redact_irc_service_secret_for_log = \&Mediabot::IRC::Text::redact_service_secret;

    for my $example (['accent', "\x{e9}" x 400, 3], ['emoji', "\x{1f600}" x 200, 3],
                     ['short', 'petit /me', 1]) {
        my ($label, $message, $expected_frames) = @$example;
        utf8::upgrade($message);
        my $wire = bless [], 'MB327::Transport';
        my $bot = {irc => $wire, logger => bless({}, 'MB327::Logger')};
        Mediabot::IRC::Sender::botAction($bot, 'reader', $message);
        $assert->is(scalar @$wire, $expected_frames, "$label: expected number of ACTION frames");
        my $joined = '';
        for my $write (@$wire) {
            my ($target, $frame) = @$write;
            $assert->is($target, 'reader', "$label: destination preserved");
            $assert->ok(!utf8::is_utf8($frame) && length($frame) <= 400, "$label: frame fits the byte budget");
            my ($payload) = $frame =~ /\A\x01ACTION (.+)\x01\z/s;
            $assert->ok(defined $payload, "$label: complete CTCP envelope");
            next unless defined $payload;
            my $valid = eval { decode('UTF-8', $payload, FB_CROAK | LEAVE_SRC); 1 };
            $assert->ok($valid, "$label: each payload decodes independently");
            $joined .= $payload;
        }
        $assert->is($joined, encode('UTF-8', $message), "$label: all bytes delivered once and in order");
    }
};
