# t/cases/904_mb693_rss_delivery_ack.t
use strict;
use warnings;
use utf8;
BEGIN { use FindBin qw($Bin); unshift @INC, "$Bin/../lib", "$Bin/../.."; }

use MB881OutputFixture ();

return sub {
    my ($assert) = @_;

    MB881OutputFixture::with_policy(sub {
        my $bot = MB881OutputFixture::new_bot();
        $bot->{policy}{AntiFlood} = 1;
        $assert->ok(Mediabot::Helpers::botPrivmsg($bot, '#rss', 'now'), 'immediate RSS output accepted');
        $bot->{blocked} = 1;
        $assert->ok(Mediabot::Helpers::botPrivmsg($bot, '#rss', 'later'), 'deferred RSS output accepted');
        $assert->ok(!Mediabot::Helpers::botPrivmsg($bot, '#rss', 'refused', {no_defer => 1}),
            'refused RSS output cannot acknowledge an announcement');
        $assert->is(join('|', map { $_->{text} } @{$bot->{irc}{wire}}), 'now', 'only immediate output was written');
        $bot->{blocked} = 0;
        Mediabot::Helpers::_drain_flood_queue($bot, '#rss');
        $assert->is(join('|', map { $_->{text} } @{$bot->{irc}{wire}}), 'now|later', 'only accepted output is delivered');
    });

    my $repo = do { open my $fh,'<','Mediabot/RSS/Repository.pm' or die $!; local $/; <$fh> };
    $assert->like($repo, qr/sub is_feed_enabled .*?SELECT enabled FROM RSS_FEED/s,
        'mb693-904: queued output can re-check feed state before delivery');
    $assert->like($repo, qr/sub mark_announced .*?announced_at = NOW\(\)/s,
        'mb693-904: durable acknowledgement remains explicit');

    my $runtime = do { open my $fh,'<','Mediabot/RSS/Runtime.pm' or die $!; local $/; <$fh> };
    $assert->like(
        $runtime,
        qr/my \$accepted = eval \{.*?botPrivmsg.*?\};\s*if \(\$accepted\) \{\s*\$self->\{unconfirmed\}.*?\$self->_pump_ack/s,
        'mb693-904: DB acknowledgement happens only after parent output acceptance',
    );
    $assert->like($runtime, qr/output rejected; item remains pending/,
        'mb693-904: rejected output remains durable pending work');
    $assert->like($runtime, qr/dropped queued item for deleted\/disabled feed/,
        'mb693-904: deleted/disabled feed cannot leak stale queued output');
    # MB907: native RSS spacing and retained/failing timer callbacks.
    require JSON::PP;
    open my $timers, '-|', $^X, '-I.', '-It/lib', '-MMB907RSSTimerFixture',
        '-MJSON::PP', '-e',
        'print JSON::PP->new->encode(MB907RSSTimerFixture::run_contracts())'
        or die "MB907 RSS timer fixture: $!";
    my $json = do { local $/; <$timers> };
    close $timers or die "MB907 RSS timer fixture failed: $?";
    my $results = JSON::PP::decode_json($json);
    die 'MB907 incomplete RSS timer matrix' unless @$results == 13;
    for my $result (@$results) {
        $assert->ok($result->{ok}, "MB907 RSS timers: $result->{case}"
            . ($result->{ok} ? '' : ' ' . JSON::PP::encode_json($result)));
    }

};
