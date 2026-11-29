use strict;
use warnings;
use utf8;
use JSON::PP ();
use Mediabot::Achievements ();
use Mediabot::Users::AchievementView ();
return sub {
    my ($assert) = @_;
    my $json = JSON::PP->new->canonical;
    my $same = sub {
        my ($got, $expected, $label) = @_;
        $assert->is($json->encode($got), $json->encode($expected), $label);
    };
    my (@out, @warnings);
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    no warnings qw(redefine once);
    local *Mediabot::Users::AchievementView::botPrivmsg = sub {
        push @out, [$_[1], $_[2]]; return 1;
    };
    local *Mediabot::Users::AchievementView::botNotice = sub {
        die 'Unexpected NOTICE in leaderboard';
    };
    my @ranked = qw(Alpha Beta Gamma Delta Epsilon Zeta Eta Theta Iota Kappa);
    my %counts = (Alpha=>20, Beta=>20, Gamma=>19, Delta=>18, Epsilon=>17,
        Zeta=>16, Eta=>15, Theta=>14, Iota=>13, Kappa=>12, Lambda=>11);
    my $expected = '🏆 Top achievement hunters: '
        . join('  |  ', map { "$_:$counts{$_}" } @ranked);
    for my $channel ('#room', '&room', '!room', '+room', undef, '', 'BotNick') {
        for my $populated (0, 1) {
            @out = ();
            my $ach = bless {counts=>$populated ? {%counts} : {}, reads=>0}, 'MB1289Achievements';
            my $ctx = bless {bot=>{achievements=>$ach}, channel=>$channel}, 'MB1289Context';
            my $label = (defined($channel) ? $channel : 'undef') . "/$populated";
            my $error = '';
            eval { Mediabot::Users::AchievementView::mbAchievements_ctx($ctx); 1 }
                or $error = $@;
            $assert->is($error, '', "$label: command completes");
            my $dest = defined($channel) && $channel =~ /^[#&!+]/ ? $channel : 'Caller';
            $same->(\@out, [[$dest, $populated ? $expected : 'No achievements unlocked yet.']],
                "$label: one complete response reaches caller or original channel");
            $assert->is($ach->{reads}, 1, "$label: reads leaderboard once");
            $same->($ach->{counts}, $populated ? \%counts : {}, "$label: stored counts remain intact");
        }
    }
    # Exercise the real tally with both persisted storage representations.
    for my $storage ('db', 'json') {
        my $ach = bless {
            storage => $storage,
            _profiles => {1 => {display_nick => 'Listener'}, 2 => {display_nick => 'Newcomer'}},
            _unlocks_by_profile => {1 => {}},
            data => {"listener\x00#room" => {}, "newcomer\x00#other" => {}},
        }, 'Mediabot::Achievements';
        for my $mixed (0, 1) {
            if ($mixed) {
                $ach->{_profiles}{3} = {display_nick => 'Alice'};
                $ach->{_profiles}{4} = {display_nick => 'ALICE'};
                $ach->{_profiles}{5} = {display_nick => 'Bob'};
                $ach->{_unlocks_by_profile}{3} = {first_msg => 1, chatterbox => 2};
                $ach->{_unlocks_by_profile}{4} = {first_msg => 3};
                $ach->{_unlocks_by_profile}{5} = {first_msg => 4};
                $ach->{data}{"alice\x00#room"} = {first_msg => 1, chatterbox => 2};
                $ach->{data}{"alice\x00#other"} = {first_msg => 3};
                $ach->{data}{"bob\x00#room"} = {first_msg => 4};
            }
            $same->($ach->count_all_nicks, $mixed ? {alice => 3, bob => 1} : {},
                "$storage/$mixed: tally contains only nicks with unlocks");
            @out = ();
            my $ctx = bless {bot => {achievements => $ach}, channel => '#room'}, 'MB1289Context';
            Mediabot::Users::AchievementView::mbAchievements_ctx($ctx);
            my $text = $mixed ? '🏆 Top achievement hunters: alice:3  |  bob:1'
                : 'No achievements unlocked yet.';
            $same->(\@out, [['#room', $text]],
                "$storage/$mixed: the leaderboard reflects actual unlocks");
        }
    }
    $same->(\@warnings, [], 'private and channel leaderboards are warning-free');
};
package MB1289Achievements;
sub list_definitions { {} }
sub count_all_nicks { $_[0]{reads}++; $_[0]{counts} }
package MB1289Context;
sub bot { $_[0]{bot} }
sub nick { 'Caller' }
sub channel { $_[0]{channel} }
sub args { ['ToP'] }
