package Mediabot::RSS::Exclusions;

use strict;
use warnings;
use utf8;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode);
use Exporter 'import';

our @EXPORT_OK = qw(compile_exclusion exclusion_matcher exclusion_signature MAX_RULES);
use constant MAX_RULES => 16;
use constant MAX_PATTERN_BYTES => 200;

sub compile_exclusion {
    my ($pattern) = @_;
    return undef unless defined($pattern) && !ref($pattern) && $pattern =~ /\S/
        && $pattern !~ /[\p{Cc}]/
        && length($pattern) <= MAX_PATTERN_BYTES
        && length(encode('UTF-8', $pattern)) <= MAX_PATTERN_BYTES;
    my $regex = eval {
        no re 'eval';
        local $SIG{__WARN__} = sub { die "Invalid expression\n" };
        qr/$pattern/iu;
    };
    return $regex;
}

# Compile once per fetch. The caller performs all matching in its RSS worker.
sub exclusion_matcher {
    my ($rules) = @_;
    return undef unless @$rules;
    my @patterns;
    for my $rule (@$rules) {
        my $regex = compile_exclusion($rule->{pattern});
        die "Invalid stored RSS exclusion #$rule->{id_rss_exclusion}\n" unless $regex;
        push @patterns, $regex;
    }
    return sub {
        my ($item) = @_;
        my $title = $item->{title} // '';
        my $url   = $item->{url} // '';
        for my $regex (@patterns) {
            return 1 if $title =~ $regex || $url =~ $regex;
        }
        return 0;
    };
}

# Queue admission checks for rule changes without running any regexp in IRC.
sub exclusion_signature {
    my ($rules) = @_;
    return '' unless @$rules;
    return sha256_hex(encode('UTF-8', join "\0", map { $_->{pattern} } @$rules));
}

1;
