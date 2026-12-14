# t/cases/74_fortniteid_db_safety.t
# =============================================================================
# Command and scalar API regression checks for External::getFortniteId DB safety.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

{
    package MB1694::Owner;
    sub ensure_connected { ++$_[0]{checks}; $_[0]{current} }
    package MB1694::DB;
    sub prepare {
        my ($db,$sql)=@_;
        push @{$db->{queries}},$sql;
        return undef if $db->{fault} eq 'prepare';
        die 'prepare failure' if $db->{fault} eq 'prepare_die';
        return $db;
    }
    sub execute {
        my ($db,$nick)=@_;
        $db->{bound}=$nick;
        die 'execute failure' if $db->{fault} eq 'execute_die';
        return $db->{fault} ne 'execute';
    }
    sub fetchrow_hashref {
        my ($db)=@_;
        die 'fetch failure' if $db->{fault} eq 'fetch_die';
        return undef if $db->{fault} eq 'missing';
        return {fortniteid=>($db->{fault} eq 'null' ? undef : 'fixture-account')};
    }
    sub err { $_[0]{fault} eq 'partial' }
    sub finish { ++$_[0]{finished}; $_[0]{fault}=''; 1 }
}

return sub {
    my ($assert)=@_;
    require MB875FortniteFixture;
    for my $mode (qw(offline prepare prepare_die execute execute_die fetch_die partial missing null ok)) {
        my $db=bless {fault=>$mode,queries=>[]},'MB1694::DB';
        my $owner=bless {current=>($mode eq 'offline' ? undef : $db)},'MB1694::Owner';
        my $result=MB875FortniteFixture::run_fortnite(
            MB875FortniteFixture::healthy_fortnite(),owner=>$owner);
        $assert->ok($result->{ok} && !@{$result->{warnings}},"$mode is contained without warnings");
        $assert->is($owner->{checks},1,"$mode checks the current connection once");
        $assert->is(scalar @{$db->{queries}},$mode eq 'offline'?0:1,"$mode uses at most one lookup");
        $assert->is(scalar @{$result->{calls}},$mode eq 'ok'?1:0,"$mode only confirmed accounts reach HTTP");
        if ($mode !~ /^(?:offline|prepare|prepare_die)$/) {
            $assert->is($db->{finished},1,"$mode finishes the statement");
            $assert->is($db->{bound},'Target',"$mode binds the requested nickname");
        }
        next if $mode eq 'ok';
        my $notice=$result->{bot}{notices};
        my $expected=$mode eq 'missing' ? 'Undefined user Target'
            : $mode eq 'null' ? 'Undefined fortniteid for user Target'
            : 'Fortnite: database unavailable. Try again later.';
        $assert->ok(@$notice==1 && $notice->[0][0] eq 'Reader' && $notice->[0][1] eq $expected
            && !@{$result->{bot}{out}},"$mode reports the correct private outcome");
        if ($mode =~ /^(prepare|execute|fetch|partial)/) {
            my $stage=$mode eq 'partial' ? 'fetch' : $1;
            $assert->is($result->{bot}{logger}{lines}[0],"getFortniteId() SQL $stage error","$mode logs the failed stage");
        }
    }
    my $db=bless {fault=>'ok',queries=>[]},'MB1694::DB';
    my $bot={dbh=>$db};
    $assert->ok(!defined Mediabot::External::getFortniteId($bot,'') && !@{$db->{queries}},
        'empty nickname does not touch the database');
    $assert->is(scalar Mediabot::External::getFortniteId($bot,'a_b%'),'fixture-account','legacy scalar lookup still works');
    $assert->is($db->{bound},'a_b%','nickname keeps literal wildcard characters');
    $assert->like($db->{queries}[0],qr/WHERE nickname = \?/,'exact nickname comparison remains parameterized');
};
