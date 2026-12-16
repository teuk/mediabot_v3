# t/cases/57_whois_user_lookup_db_safety.t
# =============================================================================
# Regression checks for WHOIS lookups and direct channel access.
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
            die 'private DBI details' if $fault eq 'access-throw';
            $self->{err} = 1 if $fault eq 'access-error' || $fault eq 'empty-error';
            return undef if $fault eq 'empty' || $fault eq 'empty-error';
            return { level => 425 } if $fault eq 'incomplete';
            return { level => 0, automode => 'o', greet => 'hello' } if $fault eq 'zero';
            return { level => 425, automode => undef, greet => undef } if $fault eq 'nulls';
            return { level => 425, automode => 'o', greet => 'hello' };
        }
        if ($self->{db}{actor} && !$self->{actor_seen}++ && $fault ne 'deleted') {
            return {id_user=>9,nickname=>($fault eq 'renamed'?'Other':'Chief'),
                auth=>($fault eq 'disabled'?0:1),level_desc=>($fault eq 'demoted'?'User':'Administrator'),
                hostmasks=>'admin@staff.test'};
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

    package T1658::IRC;
    sub send_message { push @{$_[0]{sent}}, "$_[1] $_[3]" }

    package T1782::Message;
    sub prefix { 'Op!admin@staff.test' }
    package T1782::Context;
    sub bot { $_[0]{bot} }
    sub user { $_[0]{user} }
    sub nick { 'Op' }
    sub message { bless {},'T1782::Message' }
    sub args { ['Live'] }
    sub require_level { $_[0]{user}->has_level($_[1]) && $_[0]{user}->is_authenticated }
    package T1655::Bot;
    sub get_user_from_whois { goto &Mediabot::Helpers::get_user_from_whois }
    sub botNotice { push @{$_[0]{out}}, "$_[1] $_[2]" }
    sub logBot {
        $_[0]{audit_channel} = $_[2];
        push @{$_[0]{audit}}, join('|', @_[3..$#_]);
    }
}

sub _lookup_bot_1655 {
    my ($fault) = @_;
    my $live = bless { fault => $fault, queries => [] }, 'T1655::Handle';
    return bless {
        db     => bless({ fault => $fault, live => $live }, 'T1655::Owner'),
        dbh    => bless({ fault => '', queries => [] }, 'T1655::Handle'),
        irc    => bless({ sent => [] }, 'T1658::IRC'),
        logger => bless({ lines => [] }, 'T1655::Log'),
        _user_cache => { 'Live!ident@host.test' => 1, 'Other!ident@host.test' => 1 },
        out => [], audit => [],
    }, 'T1655::Bot';
}

sub _auth_request_1782 {
    my ($bot,$fault)=@_;
    require Mediabot::Auth;
    require Mediabot::User;
    $bot->{db}{live}{actor}=1;
    my $actor={id_user=>9,nickname=>'Chief',auth=>1,hostmask=>'Op!admin@staff.test'};
    $bot->{auth}=Mediabot::Auth->new(bot=>$bot,logger=>$bot->{logger});
    $bot->{auth}->set_session_user('Op',$actor);
    my $user=Mediabot::User->new($actor);
    $user->{level_desc}='Administrator';
    my $ctx=bless {bot=>$bot,user=>$user},'T1782::Context';
    Mediabot::Helpers::userAuthNick_ctx($ctx);
    my $pending=delete $bot->{WHOIS_VARS};
    if ($fault eq 'logout' || $fault eq 'relogin' || $fault eq 'other-account') {
        $bot->{auth}->logout('Op',skip_db=>1);
    }
    $bot->{auth}->set_session_user('Op',$actor) if $fault eq 'relogin' || $fault eq 'refresh';
    $bot->{auth}->set_session_user('Op',{%$actor,id_user=>10}) if $fault eq 'other-account';
    $bot->{auth}->set_session_user('Op',{%$actor,hostmask=>'Op!new@staff.test'}) if $fault eq 'other-mask';
    delete $pending->{actor} if $fault eq 'missing-proof';
    return $pending;
}

sub _run_whois_1655 {
    my ($route, $fault) = @_;
    my $bot = _lookup_bot_1655($fault);
    my $request=$route eq 'userAuthNick' ? _auth_request_1782($bot,$fault)
        : { sub => $route, caller => 'Op', channel => '#lab' };
    Mediabot::Helpers::handle_user_whois($bot,$request,'Live','ident@host.test');
    delete $bot->{auth}; # Release the auth back-reference in this fixture.
    return $bot;
}

sub _access_command_1658 {
    my ($fault, $channel, @args) = @_;
    require Mediabot::Context;
    require Mediabot::ChannelCommands;
    my $bot = _lookup_bot_1655($fault);
    my $ctx = Mediabot::Context->new(bot => $bot, nick => 'Op', channel => $channel, args => \@args);
    no warnings qw(once redefine);
    local *Mediabot::ChannelCommands::botNotice = \&T1655::Bot::botNotice;
    local *Mediabot::ChannelCommands::logBot = \&T1655::Bot::logBot;
    Mediabot::ChannelCommands::userAccessChannel_ctx($ctx);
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
    for my $fault (qw(logout relogin other-account other-mask missing-proof demoted disabled deleted renamed)) {
        my $bot=_run_whois_1655('userAuthNick',$fault);
        $assert->is(join(',',@{$bot->{irc}{sent}}),'WHOIS Live',"$fault: administrator started WHOIS");
        $assert->ok(!exists $bot->{db}{live}{bind}{write},"$fault: no authentication update");
        $assert->is(scalar @{$bot->{audit}},0,"$fault: no success audit");
        $assert->unlike(join(' ',@{$bot->{out}}),qr/Known|authenticated/,"$fault: no account disclosure");
    }
    my $refresh=_run_whois_1655('userAuthNick','refresh');
    $assert->is(scalar @{$refresh->{audit}},1,'a refresh of the same live session preserves the request');
    my $auth = _run_whois_1655('userAuthNick', '');
    $assert->is($auth->{db}{live}{bind}{write}, '7|Known|9|Chief', 'update binds target and caller identities');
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

    for my $fault (qw(down throw access-prepare access-execute access-throw access-error empty-error incomplete)) {
        my $bot = _access_command_1658($fault, '#lab', 'Known');
        my $live = $bot->{db}{live};
        $assert->is(join('|', @{$bot->{out}}), 'Op access: database unavailable.',
            "direct $fault emits one failure and no access details");
        $assert->is($bot->{db}{calls}, 1, "direct $fault checks the owner once");
        $assert->is(scalar @{$bot->{dbh}{queries}}, 0, "direct $fault ignores the stale handle");
        $assert->is(join(',', @{$live->{queries}}), $fault =~ /^(down|throw)$/ ? '' : 'access',
            "direct $fault never retries the read");
        $assert->is(scalar @{$bot->{audit}}, 0, "direct $fault skips the audit");
        $assert->unlike(join(' ', @{$bot->{logger}{lines}}), qr/private/, "direct $fault hides DBI details");
        $assert->is($live->{finished}, 1, "direct $fault releases the statement")
            unless $fault =~ /^(down|throw|access-prepare)$/;
    }
    for my $fault ('empty', 'zero') {
        my $bot = _access_command_1658($fault, '#lab', 'Known');
        $assert->is(join('|', @{$bot->{out}}), 'Op No Match!', "confirmed $fault preserves No Match");
        $assert->is(join(',', @{$bot->{audit}}), 'access|#lab|Known', "confirmed $fault logs the handle");
    }
    for my $request (['#lab', 'Known'], [undef, '#lab', 'Known'], ['#else', '#lab', 'Known']) {
        my $bot = _access_command_1658('', @$request);
        my $live = $bot->{db}{live};
        $assert->is(join(',', @{$live->{queries}}), 'access', 'one read for all access notices');
        $assert->is($live->{bind}{access}, 'Known|#lab', 'binds the handle and resolved channel');
        $assert->is(join('|', @{$bot->{out}}), join('|', @{$access->{out}}), 'same notices as WHOIS');
        $assert->is(join(',', @{$bot->{audit}}), 'access|#lab|Known', 'one audit for the account');
        $assert->is($bot->{audit_channel}, '#lab', 'the resolved channel owns the direct audit');
    }
    my $nulls = _access_command_1658('nulls', '#lab', 'Known');
    $assert->is(join('|', @{$nulls->{out}}),
        'Op USER: Known ACCESS: 425|Op CHANNEL: #lab -- Automode: None|Op GREET MESSAGE: None',
        'SQL NULL values keep their display defaults');
    my $pending = _access_command_1658('', '#lab', '=Live');
    $assert->is(join(',', @{$pending->{irc}{sent}}), 'WHOIS Live', 'nick lookup still sends WHOIS');
    $assert->is($pending->{WHOIS_VARS}{channel}, '#lab', 'queued WHOIS keeps the channel');
    $assert->is($pending->{db}{calls} // 0, 0, 'nick lookup defers SQL until the reply');
    for my $request ([undef, 'Known'], ['#lab'], ['#lab', '=']) {
        my $bot = _access_command_1658('', @$request);
        $assert->like($bot->{out}[0], qr/Syntax: access .*<handle\|=nick>/, 'syntax names both targets');
        $assert->is(scalar @{$bot->{irc}{sent}}, 0, 'missing inputs cannot trigger WHOIS');
        $assert->is($bot->{db}{calls} // 0, 0, 'missing inputs skip the database');
    }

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
