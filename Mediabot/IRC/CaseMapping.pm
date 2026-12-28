package Mediabot::IRC::CaseMapping;

use strict;
use warnings;
use utf8;
use Exporter 'import';

our @EXPORT_OK = qw(fold_irc);

# Preserve the project's lc-based behavior. Unknown mappings retain the
# historical ASCII-mode path; this is folding, not nickname validation.
sub fold_irc {
    my ($value, $mapping) = @_;
    $value = lc($value // '');
    $mapping = 'rfc1459' unless defined $mapping;
    if ($mapping eq 'rfc1459') {
        $value =~ tr/[]\\^/{}|~/;
    }
    elsif ($mapping eq 'strict-rfc1459') {
        $value =~ tr/[]\\/{}|/;
    }
    return $value;
}

# Compare whole IRC nick tokens. Skip links, email addresses and channel
# names before scanning so a repository or a host cannot summon the bot.
sub mentions_nick {
    my ($line,$nick,$mapping)=@_;
    return 0 unless length($nick//'') && length($line//'') && index($line,"\x01")<0;
    $line =~ s{(?:https?://|www\.)\S+|\S+\@\S+}{ }gi;
    my $wanted=fold_irc($nick,$mapping);
    while ($line =~ /([#@]?)([\p{L}\p{M}\p{N}_\-\[\]\\\x60^{}|~]+)/g) {
        return 1 if $1 ne '#' && fold_irc($2,$mapping) eq $wanted;
    }
    return 0;
}

1;
