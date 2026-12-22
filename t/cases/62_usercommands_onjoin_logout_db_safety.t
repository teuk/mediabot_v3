# t/cases/62_usercommands_onjoin_logout_db_safety.t
# =============================================================================
# Regression checks for dbLogoutUsers/userOnJoin DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

use File::Spec;

sub _slurp_onjoin_logout_safety {
    my ($path) = @_;

    open my $fh, '<:encoding(UTF-8)', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub _extract_sub_onjoin_logout_safety {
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

return sub {
    my ($assert) = @_;

    my $src    = _slurp_onjoin_logout_safety(File::Spec->catfile('.', 'Mediabot', 'UserCommands.pm'));
    my $logout = _extract_sub_onjoin_logout_safety($src, 'dbLogoutUsers');
    my $join   = _extract_sub_onjoin_logout_safety($src, 'userOnJoin');

    $assert->ok(
        $logout =~ /unless \(\$dbh\)/,
        'dbLogoutUsers handles missing DB handle'
    );

    $assert->ok(
        $logout =~ /unless \(\$sth\)/,
        'dbLogoutUsers handles prepare failure'
    );

    $assert->ok(
        $logout =~ /dbLogoutUsers\(\) SQL prepare error/,
        'dbLogoutUsers logs prepare failure'
    );

    $assert->ok(
        $logout =~ /unless \(\$sth->execute\(\)\)/,
        'dbLogoutUsers handles execute failure'
    );

    $assert->ok(
        $logout =~ /\$sth->finish;\s*return 0;/s,
        'dbLogoutUsers finishes statement on execute failure'
    );

    $assert->ok(
        $logout =~ /\$sth->finish;\s*\$self->\{logger\}->log/s,
        'dbLogoutUsers finishes statement on success'
    );

    $assert->ok(
        $join =~ /userOnJoin\(\) channel SQL prepare error/,
        'userOnJoin handles channel-notice prepare failure'
    );

    $assert->ok(
        $join =~ /userOnJoin\(\) channel SQL execute error/,
        'userOnJoin handles channel-notice execute failure'
    );

    $assert->ok(
        $join =~ /\$sth->finish;\s*\}/s,
        'userOnJoin finishes statements in successful paths'
    );

    require DBI;
    require File::Temp;
    require Mediabot::UserCommands;
    {
        package MB1931::Bot;
        sub get_user_from_message { $_[0]{user} }
        sub log {}
        sub send_message { push @{$_[0]{out}},join(' ',@_[3..5]) }
        package MB1931::User;
        sub id { 1 }
    }
    my $dir=File::Temp::tempdir(CLEANUP=>1);
    my $dsn="dbi:SQLite:dbname=$dir/join.sqlite";
    my ($db,$writer)=map {DBI->connect($dsn,'','',{RaiseError=>1,PrintError=>0})} 1..2;
    $db->sqlite_busy_timeout(1);
    $db->do('CREATE TABLE CHANNEL(id_channel INTEGER PRIMARY KEY,name TEXT UNIQUE,notice TEXT)');
    $db->do('CREATE TABLE USER_CHANNEL(id_channel INTEGER,id_user INTEGER,automode TEXT,greet TEXT)');
    $db->do("INSERT INTO CHANNEL VALUES (7,'#room','welcome'),(8,'#else','other')");
    $db->do("INSERT INTO USER_CHANNEL VALUES (7,2,'OP','wrong'),(8,1,'OP','wrong')");
    my $bot=bless {dbh=>$db},'MB1931::Bot';
    $bot->{irc}=bless {},'MB1931::Bot';
    $bot->{logger}=bless {},'MB1931::Bot';
    my $out=$bot->{irc}{out}=[];
    my $reads;
    my $lock_execute;
    $db->{Callbacks}={
        prepare=>sub { ++$reads; return },
        ChildCallbacks=>{execute=>sub {
            if ($lock_execute) {
                $lock_execute=0;
                $writer->do('BEGIN EXCLUSIVE');
            }
            return;
        }},
    };
    no warnings qw(once redefine);
    local *Mediabot::UserCommands::botNotice=sub {push @$out,"notice $_[1] $_[2]"};
    local *Mediabot::UserCommands::botPrivmsg=sub {push @$out,"greet $_[1] $_[2]"};
    my $run=sub {
        @$out=();
        $reads=0;
        my $ok=eval {Mediabot::UserCommands::userOnJoin($bot,{},$_[0],'Nick');1};
        return join('|',$ok?'ok':'exception',$reads,@$out);
    };
    $assert->is($run->('#room'),'ok|1|notice Nick welcome','guest receives only the notice');
    for my $raise (0,1) {
        $db->{RaiseError}=$raise;
        for my $phase (qw(prepare execute)) {
            # SQLite may defer pre-existing locks to execute. Inject prepare
            # failure separately and keep the real writer lock for execute.
            my $fail_prepare = $phase eq 'prepare';
            local $db->{Callbacks} = {
                %{$db->{Callbacks}},
                prepare=>sub {
                    ++$reads;
                    if ($fail_prepare) {
                        $fail_prepare=0;
                        undef $_;
                        $_[0]->set_err(1,'injected prepare failure');
                        return undef;
                    }
                    return;
                },
            };
            $lock_execute = $phase eq 'execute';
            my @errors;
            local *MB1931::Bot::log=sub { push @errors,$_[2] if $_[1]==1 };
            my $locked=$run->('#room');
            $writer->do('ROLLBACK') if $phase eq 'execute' && !$lock_execute;
            $assert->like(join(' ',@errors),qr/channel SQL $phase error/,"guest $phase failure diagnosed");
            $assert->is($locked,'ok|1',"guest notice failure at $phase stays local, RaiseError=$raise");
            $assert->is($run->('#room'),'ok|1|notice Nick welcome',
                "guest notice recovers after $phase, RaiseError=$raise");
        }
    }
    {
        my (@errors,$finished);
        local *MB1931::Bot::log=sub { push @errors,$_[2] if $_[1]==1 };
        local $db->{Callbacks}={
            prepare=>sub { ++$reads; return },
            ChildCallbacks=>{
                fetchrow_hashref=>sub {
                    undef $_;
                    $_[0]->set_err(1,'injected fetch failure');
                    return {notice=>'partial'};
                },
                finish=>sub { ++$finished; return },
            },
        };
        for my $raise (0,1) {
            $db->{RaiseError}=$raise;
            @errors=();
            $finished=0;
            $assert->is($run->('#room'),'ok|1',"guest fetch error drops partial notice, RaiseError=$raise");
            $assert->is($finished,1,'failed guest read closes its cursor once');
            $assert->like(join(' ',@errors),qr/channel SQL fetch error/,'failed fetch is diagnosed');
        }
    }
    $assert->is($run->('#room'),'ok|1|notice Nick welcome','guest notice recovers after fetch failure');
    # MB1953: exercise the real resolver with a SQLite candidate projection.
    {
        require Mediabot::User;
        require Mediabot::User::Lookup;
        {
            package MB1953::Message;
            sub prefix { 'Nick!id@host' }
        }
        local *MB1931::Bot::get_user_from_message=\&Mediabot::Helpers::get_user_from_message;
        local *MB1931::Bot::_dbg_auth_snapshot=sub {};
        local *MB1931::Bot::_ensure_logged_in_state=sub {};
        local *Mediabot::User::maybe_autologin=sub {};
        local *Mediabot::User::load_level=sub {};
        local *Mediabot::User::Lookup::open_candidates=sub {
            my $sth=$_[0]->prepare(q{SELECT 2 AS id_user, 'Known' AS nickname,
                'Nick!id@host' AS hostmasks FROM CHANNEL WHERE id_channel=7});
            return {statement=>$sth,ok=>$sth && $sth->execute};
        };
        my $message=bless {},'MB1953::Message';
        my $join=sub {
            @$out=();
            $reads=0;
            Mediabot::UserCommands::userOnJoin($bot,$message,'#room','Nick');
            return join('|',$reads,@$out);
        };
        local $db->{RaiseError}=0;
        my $outer={message=>bless({},'MB1953::Message'), lookup_timeout=>{mask=>$message->prefix,
            revision=>0,dbh=>$db}};
        local $bot->{_hostmask_event}=$outer;
        $writer->do('BEGIN EXCLUSIVE');
        my $locked=$join->();
        $writer->do('ROLLBACK');
        $assert->is($locked,'1','account lock skips a second notice read on JOIN');
        $assert->is($bot->{_hostmask_event},$outer,'JOIN restores the outer lookup scope');
        for my $code (5,1) {
            my $fetched=0;
            local $db->{Callbacks}={
                prepare=>sub { ++$reads; return },
                ChildCallbacks=>{fetchrow_hashref=>sub {
                    return unless $_[0]{Statement} =~ /AS hostmasks/ && $fetched++;
                    undef $_;
                    $_[0]->set_err($code,'injected cursor error');
                    return undef;
                }},
            };
            $assert->is($join->(),$code==5 ? '1' : '2|notice Nick welcome',
                "partial scan grants no membership and only timeout skips public notice, code=$code");
            $assert->ok(!$bot->{_user_cache}{$message->prefix},'partial account is never cached');
        }
        # MB1954: a throwing resolver must not abort the rest of the JOIN.
        {
            local $db->{RaiseError}=1;
            my @errors;
            local *MB1931::Bot::log=sub { push @errors,$_[2] if $_[1]==1 };
            for my $stage (qw(execute fetch)) {
                @errors=();
                my $fetched=0;
                local $db->{Callbacks}={
                    %{$db->{Callbacks}},
                    ChildCallbacks=>{
                        %{$db->{Callbacks}{ChildCallbacks}},
                        fetchrow_hashref=>sub {
                            return unless $stage eq 'fetch' && $fetched++;
                            undef $_;
                            $_[0]->set_err(5,'private cursor detail');
                            return;
                        },
                    },
                };
                $lock_execute = $stage eq 'execute';
                my $result=eval { $join->() };
                my $threw=$@;
                $writer->do('ROLLBACK') if $stage eq 'execute' && !$lock_execute;
                $assert->is($threw ? 'exception' : $result,'1',
                    "account $stage exception stops welcome only, without another read");
                $assert->is(join('|',@errors),'userOnJoin() account lookup failed',
                    "account $stage exception produces one sanitized diagnostic");
                $assert->ok(!$bot->{_user_cache}{$message->prefix} && !@$out,
                    "account $stage exception leaves no identity or membership output");
                $assert->is($bot->{_hostmask_event},$outer,"$stage failure restores the outer scope");
            }
        }
        $assert->is($join->(),'2|#room +o Nick|greet #room (Known) wrong|notice Nick welcome',
            'next JOIN retries the account and restores membership actions');
    }
    $bot->{user}=bless {nickname=>'Account'},'MB1931::User';
    $assert->is($run->('#room'),'ok|1|notice Nick welcome','no membership preserves notice without borrowing another mode');
    $assert->is($run->('#missing'),'ok|1','missing channel needs no fallback');
    $db->do("INSERT INTO USER_CHANNEL VALUES (7,1,'VOICE','hello')");
    for my $raise (0,1) {
        $db->{RaiseError}=$raise;
        $writer->do('BEGIN EXCLUSIVE');
        my $locked=$run->('#room');
        $writer->do('ROLLBACK');
        $assert->is($locked,'ok|1',"locked JOIN stops after one read, RaiseError=$raise");
        $assert->is($run->('#room'),'ok|1|#room +v Nick|greet #room (Account) hello|notice Nick welcome',
            "unlocked JOIN restores voice, greeting and notice, RaiseError=$raise");
    }
    $db->{RaiseError}=0;
    $lock_execute=1;
    my $blocked=$run->('#room');
    $writer->do('ROLLBACK') unless $lock_execute;
    $assert->is($blocked,'ok|1','timeout during execute skips notice fallback and all IRC output');
    $db->do("UPDATE USER_CHANNEL SET automode='OP',greet=NULL WHERE id_user=1 AND id_channel=7");
    $assert->is($run->('#room'),'ok|1|#room +o Nick|notice Nick welcome','OP with no greeting');
    $db->do('DROP TABLE USER_CHANNEL');
    $assert->is($run->('#room'),'ok|2|notice Nick welcome','ordinary membership error keeps notice fallback');
};
