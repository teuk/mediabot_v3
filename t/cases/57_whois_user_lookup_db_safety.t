# t/cases/57_whois_user_lookup_db_safety.t
# =============================================================================
# Regression checks for WHOIS user lookup DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;

sub _slurp_whois_user_lookup_safety {
    my ($path) = @_;

    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub _extract_sub_whois_user_lookup_safety {
    my ($src, $name) = @_;

    my $start = index($src, "sub $name");
    die "sub $name not found" if $start < 0;

    my $brace = index($src, "{", $start);
    die "opening brace for $name not found" if $brace < 0;

    my $depth      = 0;
    my $in_single  = 0;
    my $in_double  = 0;
    my $in_comment = 0;
    my $escape     = 0;

    for (my $i = $brace; $i < length($src); $i++) {
        my $c = substr($src, $i, 1);

        if ($in_comment) {
            $in_comment = 0 if $c eq "\n";
            next;
        }

        if ($in_single) {
            if ($c eq "\\" && !$escape) {
                $escape = 1;
                next;
            }

            if ($c eq "'" && !$escape) {
                $in_single = 0;
            }

            $escape = 0;
            next;
        }

        if ($in_double) {
            if ($c eq "\\" && !$escape) {
                $escape = 1;
                next;
            }

            if ($c eq '"' && !$escape) {
                $in_double = 0;
            }

            $escape = 0;
            next;
        }

        if ($c eq "#") {
            $in_comment = 1;
            next;
        }

        if ($c eq "'") {
            $in_single = 1;
            next;
        }

        if ($c eq '"') {
            $in_double = 1;
            next;
        }

        if ($c eq "{") {
            $depth++;
        }
        elsif ($c eq "}") {
            $depth--;

            if ($depth == 0) {
                return substr($src, $start, $i - $start + 1);
            }
        }
    }

    die "end of sub $name not found";
}

# Use the actual hostmask selector and user object. Only the DBI boundary,
# IRC output and audit sink are doubles. finish deliberately clears err.
{
    package T1655::Owner;
    sub ensure_connected {
        my ($self) = @_;
        ++$self->{calls};
        die "private DBI details" if $self->{fault} eq 'throw';
        return undef if $self->{fault} eq 'down';
        return $self->{live};
    }

    package T1655::Handle;
    sub prepare {
        my ($self, $sql) = @_;
        my $op = $sql =~ /GROUP_CONCAT/ ? 'scan' : $sql =~ /UPDATE USER/ ? 'write' : 'access';
        push @{$self->{queries}}, $op;
        my $fault = $self->{fault};
        return undef if $fault eq "$op-prepare";
        return bless { db => $self, op => $op, fault => $fault }, 'T1655::Statement';
    }

    package T1655::Statement;
    sub execute {
        my ($self, @bind) = @_;
        $self->{db}{bind}{$self->{op}} = join('|', @bind);
        return undef if $self->{fault} eq "$self->{op}-execute";
        return 1 unless $self->{op} eq 'write';
        die 'private DBI details' if $self->{fault} eq 'write-lost';
        return $self->{fault} eq 'write-zero' ? '0E0' : 1;
    }
    sub fetchrow_hashref {
        my ($self) = @_;
        my $fault = $self->{fault};
        if ($self->{op} eq 'access') {
            return undef if $fault eq 'empty';
            $self->{err} = 1 if $fault eq 'access-error';
            return { level => 425, automode => 'o', greet => 'hello' };
        }
        if ($self->{fetched}++) {
            $self->{err} = 1 if $fault eq 'partial';
            return undef;
        }
        return undef if $fault eq 'unknown';
        return { id_user => 7, nickname => 'Known', id_user_level => 1,
                 hostmasks => 'ident@host.test', auth => 0, level => 1, level_desc => 'User' };
    }
    sub err { $_[0]{err} }
    sub rows { $_[0]{fault} eq 'write-zero' ? 0 : $_[0]{fault} eq 'write-unknown' ? -1 : 1 }
    sub finish { delete $_[0]{err}; ++$_[0]{db}{finished}; 1 }

    package T1655::Log;
    sub log { push @{$_[0]{lines}}, $_[2] }

    package T1655::Bot;
    sub get_user_from_whois { goto &Mediabot::Helpers::get_user_from_whois }
    sub botNotice { push @{$_[0]{out}}, "$_[1] $_[2]" }
    sub logBot { push @{$_[0]{audit}}, join('|', @_[3..$#_]) }
}

sub _run_whois_1655 {
    my ($route, $fault) = @_;
    my $live = bless { fault => $fault, queries => [] }, 'T1655::Handle';
    my $bot = bless {
        db     => bless({ fault => $fault, live => $live }, 'T1655::Owner'),
        dbh    => bless({ fault => '', queries => [] }, 'T1655::Handle'),
        logger => bless({ lines => [] }, 'T1655::Log'),
        _user_cache => { 'Live!ident@host.test' => 1, 'Other!ident@host.test' => 1 },
        out => [], audit => [],
    }, 'T1655::Bot';
    Mediabot::Helpers::handle_user_whois($bot,
        { sub => $route, caller => 'Op', channel => '#lab' }, 'Live', 'ident@host.test');
    delete $bot->{auth}; # Release the auth back-reference in this fixture.
    return $bot;
}

return sub {
    my ($assert) = @_;

    my $src = _slurp_whois_user_lookup_safety(File::Spec->catfile('.', 'Mediabot', 'Helpers.pm'));

    my $nick  = _extract_sub_whois_user_lookup_safety($src, 'getNickInfoWhois');

    require Mediabot::Helpers;
    for my $fault (qw(down throw scan-prepare scan-execute partial)) {
        my $bot = _run_whois_1655('userAuthNick', $fault);
        $assert->is(join('|', @{$bot->{out}}), 'Op auth: database unavailable.', "$fault fails closed");
        $assert->is(scalar @{$bot->{dbh}{queries}}, 0, "$fault never touches the legacy handle");
        $assert->is($bot->{db}{calls}, 1, "$fault asks the owner once");
        $assert->is(scalar @{$bot->{audit}}, 0, "$fault skips the audit write");
        $assert->unlike(join(' ', @{$bot->{logger}{lines}}), qr/private/, "$fault keeps DBI details local");
        my $live = $bot->{db}{live};
        $assert->is(join(',', @{$live->{queries}}), $fault =~ /^(down|throw)$/ ? '' : 'scan',
            "$fault cannot authenticate a partial match");
        $assert->is($live->{finished}, 1, "$fault releases the statement")
            if $fault eq 'scan-execute' || $fault eq 'partial';
    }
    for my $fault (qw(write-prepare write-execute write-zero write-unknown write-lost)) {
        my $bot = _run_whois_1655('userAuthNick', $fault);
        $assert->is(join('|', @{$bot->{out}}), 'Op Authentication not confirmed. Use verify Live.',
            "$fault cannot confirm login");
        $assert->is(join(',', @{$bot->{db}{live}{queries}}), 'scan,write', "$fault no replay");
        $assert->is(scalar @{$bot->{audit}}, 0, "$fault no successful audit");
        $assert->is(join(',', keys %{$bot->{_user_cache}}), 'Other!ident@host.test',
            "$fault discards only the uncertain target from cache");
    }
    my $auth = _run_whois_1655('userAuthNick', '');
    $assert->is($auth->{db}{live}{bind}{write}, '7|Known', 'update binds id and handle');
    $assert->is(join('|', @{$auth->{out}}), 'Op Live has been authenticated. User Known (User)',
        'confirmed login keeps the account and role');
    my $verify = _run_whois_1655('userVerifyNick', 'unknown');
    $assert->like($verify->{out}[0], qr/not a known user/, 'complete scan can report an unknown mask');
    $verify = _run_whois_1655('userVerifyNick', 'partial');
    $assert->is($verify->{out}[0], 'Op verify: database unavailable.', 'verify rejects partial matches');

    for my $fault (qw(down access-prepare access-execute access-error)) {
        my $bot = _run_whois_1655('userAccessChannel', $fault);
        $assert->is(join('|', @{$bot->{out}}), 'Op access: database unavailable.',
            "$fault emits no partial access notice or false miss");
    }
    my $access = _run_whois_1655('userAccessChannel', 'empty');
    $assert->is(join('|', @{$access->{out}}), 'Op No Match!', 'confirmed absent channel access');
    $access = _run_whois_1655('userAccessChannel', '');
    $assert->is($access->{db}{live}{bind}{access}, '7|Known|#lab', 'access binds account and channel');
    $assert->is(join('|', @{$access->{out}}),
        'Op USER: Known ACCESS: 425|Op CHANNEL: #lab -- Automode: o|Op GREET MESSAGE: hello',
        'complete access reply in the original order');
    $assert->is(join(',', @{$access->{audit}}), 'access|#lab|=Live', 'audit keeps the IRC nick form');

    $assert->ok(
        $nick =~ /unless \(\$sth\)/,
        'getNickInfoWhois handles main prepare failure'
    );

    $assert->ok(
        $nick =~ /getNickInfoWhois\(\) SQL prepare error/,
        'getNickInfoWhois logs main prepare failure'
    );

    $assert->ok(
        $nick =~ /unless \(\$sth->execute\)/,
        'getNickInfoWhois handles main execute failure'
    );

    $assert->ok(
        $nick =~ /\$sth->finish;\s*return \(undef, undef, undef, undef, undef, undef, undef, undef\);/s,
        'getNickInfoWhois finishes main statement on execute failure'
    );

    $assert->ok(
        $nick =~ /getNickInfoWhois\(\) level SQL prepare error/,
        'getNickInfoWhois handles level prepare failure'
    );

    $assert->ok(
        $nick =~ /getNickInfoWhois\(\) level SQL execute error/,
        'getNickInfoWhois handles level execute failure'
    );
};
