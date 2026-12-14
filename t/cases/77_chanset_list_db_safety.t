# t/cases/77_chanset_list_db_safety.t
# =============================================================================
# Exercise both lookup caches through the production helpers.
# =============================================================================

use strict;
use warnings;

BEGIN {
    use FindBin qw($Bin);
    unshift @INC, "$Bin/../lib";
    unshift @INC, "$Bin/../..";
}

{
    package MB1697::Log;
    sub log { push @{$_[0]{errors}}, $_[2] if $_[1] == 1 }
    package MB1697::Owner;
    sub ensure_connected { ++$_[0]{checks}; $_[0]{current} }
    package MB1697::DB;
    sub prepare {
        my ($db,$sql)=@_;
        push @{$db->{queries}},$sql;
        return undef if $db->{fault} eq 'prepare';
        die 'private diagnostic' if $db->{fault} eq 'prepare_die';
        return bless {db=>$db,fault=>$db->{fault}},'MB1697::Statement';
    }
    package MB1697::Statement;
    sub execute {
        my ($s,@bind)=@_;
        $s->{db}{bind}=\@bind;
        die 'private diagnostic' if $s->{fault} eq 'execute_die';
        return $s->{fault} ne 'execute';
    }
    sub fetchrow_hashref {
        my ($s)=@_;
        my $f=$s->{fault};
        die 'private diagnostic' if $f eq 'fetch_die';
        my $second=$s->{fetched}++;
        $s->{error}=1 if $f eq 'partial' || $f eq 'fetch' || ($second && $f eq 'late');
        return undef if $f eq 'miss' || $f eq 'fetch' || ($second && $f ne 'duplicate');
        return {$s->{db}{column}=>($f eq 'invalid' ? '7x' : 17)};
    }
    sub err { $_[0]{error} }
    sub finish { $_[0]{error}=0; ++$_[0]{db}{finished}; 1 }
}

return sub {
    my ($assert)=@_;
    require Mediabot::Helpers;
    for my $case (
        ['id_chanset_list','_chansetlist_cache','weather',['Weather'],
            sub { Mediabot::Helpers::getIdChansetList($_[0],'Weather') }],
        ['id_channel_set','_chanset_cache',"#room\x0017",['#room',17],
            sub { Mediabot::Helpers::getIdChannelSet($_[0],'#room',17) }],
    ) {
        my ($column,$cache,$key,$bind,$read)=@$case;
        for my $fault (qw(prepare prepare_die execute execute_die fetch fetch_die partial late invalid duplicate)) {
            my $db=bless {fault=>$fault,column=>$column,queries=>[],finished=>0},'MB1697::DB';
            my $owner=bless {current=>$db},'MB1697::Owner';
            my $bot={db=>$owner,logger=>bless({errors=>[]},'MB1697::Log')};
            my $label="$column $fault";
            $assert->ok(!defined($read->($bot)) && !exists($bot->{$cache}{$key}),
                "$label cannot publish a hit or miss");
            $assert->is($db->{finished},$fault =~ /^prepare/ ? 0 : 1,"$label cleans up exactly once");
            my $stage=$fault =~ /^prepare/ ? 'prepare' : $fault =~ /^execute/ ? 'execute' : 'fetch';
            $assert->is($bot->{logger}{errors}[0],"Chanset lookup $column SQL $stage error",
                "$label logs the stage without driver details");
            $db->{fault}='ok';
            $assert->is($read->($bot),17,"$label retries immediately");
            $assert->is(join(',',@{$db->{bind}}),join(',',@$bind),"$label preserves bound arguments");
            $assert->like($db->{queries}[-1],$column eq 'id_chanset_list'
                ? qr/WHERE chanset=\?/ : qr/WHERE name = \? AND id_chanset_list = \?/,
                "$label uses exact matching");
            $owner->{current}=undef;
            $assert->ok($read->($bot)==17 && $owner->{checks}==2,"$label fresh hit skips connection checks");
        }
        my $db=bless {fault=>'miss',column=>$column,queries=>[]},'MB1697::DB';
        my $bot={dbh=>$db};
        $assert->ok(!defined($read->($bot)) && !defined($read->($bot)),"$column confirmed miss");
        $assert->is(scalar @{$db->{queries}},$column eq 'id_channel_set' ? 1 : 2,
            "$column only membership misses are cached");
        next unless $column eq 'id_channel_set';
        my $entry=$bot->{$cache}{$key};
        $entry->{ts}=1;
        $db->{fault}='partial';
        $assert->ok(!defined($read->($bot)) && $bot->{$cache}{$key}{ts}==1,
            'failed refresh never extends an expired negative entry');
        $db->{fault}='ok';
        $assert->is($read->($bot),17,'next read replaces the expired entry after recovery');
    }
};
