package Mediabot::RSS::Commands;

use strict;
use warnings;
use utf8;

use Mediabot::CommandAsync;
use Mediabot::Helpers qw(botNotice botPrivmsg checkCmdCooldown checkUserChannelLevel logBot);
use Mediabot::RSS qw(
    normalize_feed_label canonical_feed_url validate_feed_url latest_feed_item
    format_rss_announcement format_rss_feed_list
    format_rss_feed_overview format_rss_feed_info_lines
);
use Mediabot::RSS::Fetcher;
use Mediabot::RSS::Exclusions qw(compile_exclusion MAX_RULES);
use Mediabot::RSS::Repository;
use Mediabot::RSS::Pacing;
use Mediabot::URLShortener qw(make_bot_shortener format_event);

sub _url_shortener {
    my ($bot) = @_;
    return make_bot_shortener(
        bot         => $bot,
        on_event    => sub {
            my ($event) = @_;
            return unless ref($event) eq 'HASH';
            my $logger = $bot->{logger};
            return unless $logger && eval { $logger->can('log') };
            my $level = int($event->{level} // 1);
            $level = 0 if $level < 0;
            $level = 4 if $level > 4;
            eval { $logger->log($level, format_event($event)); 1 };
        },
    );
}

sub _syntax {
    my ($ctx) = @_;
    my $nick = $ctx->nick;
    my $bot  = $ctx->bot;
    botNotice($bot, $nick, 'RSS syntax (also: rss #channel <subcommand> ...):');
    botNotice($bot, $nick, 'rss list [#channel]');
    botNotice($bot, $nick, 'rss info [#channel] <feed name>');
    botNotice($bot, $nick, 'rss add [#channel] <feed name> <https://...> [interval=30] [max=5]');
    botNotice($bot, $nick, 'rss del [#channel] <feed name>');
    botNotice($bot, $nick, 'rss set [#channel] <feed name> <interval|max|enabled> <value>');
    botNotice($bot, $nick, 'rss limit [#channel] [gap=180] [daily=3] (minutes / rolling 24h; 0 = off)');
    botNotice($bot, $nick, 'rss [#channel] exclude add <regexp> | exclude list | exclude del <id>');
    botNotice($bot, $nick, 'rss probe <https://...>');
    botNotice($bot, $nick, 'rss show [#channel] <feed name>');
    botNotice($bot, $nick, 'rss latest [#channel] <feed name> (one recent article; reply where requested)');
    botNotice($bot, $nick, 'Management: add/set/del/limit/exclude require channel level 400+ or Administrator.');
    botNotice($bot, $nick, 'Automatic polling: the first successful poll is silent; only later new items are announced.');
    return;
}

sub _target_channel {
    my ($ctx, $args) = @_;
    my $channel;
    if (@$args && defined($args->[0]) && $args->[0] =~ /^[#&!+]/) {
        $channel = shift @$args;
    }
    else {
        my $cur = $ctx->channel // '';
        $channel = $cur if $cur =~ /^[#&!+]/;
    }
    return $channel;
}

sub _registered_channel_id {
    my ($ctx, $channel) = @_;
    return undef unless defined $channel;
    my $obj = $ctx->bot->{channels}{lc $channel};
    return undef unless $obj;
    return eval { $obj->get_id };
}

sub _can_manage {
    my ($ctx, $channel) = @_;
    my $user = $ctx->require_auth or return 0;
    return 1 if eval { $user->has_level('Administrator') };
    my $uid = eval { $user->id };
    return 0 unless defined $uid;
    return checkUserChannelLevel($ctx->bot, $ctx->message, $channel, $uid, 400) ? 1 : 0;
}

sub _repo {
    my ($ctx) = @_;
    my $dbh = Mediabot::Helpers::current_dbh($ctx->bot)
        or die "RSS database unavailable\n";
    return Mediabot::RSS::Repository->new(dbh => $dbh);
}

sub _db_error {
    my ($ctx, $what, $err) = @_;
    $err = 'unknown database error' unless defined $err && length $err;
    $err =~ s/[\r\n\0]+/ /g;
    eval { $ctx->bot->{logger}->log(1, "rss $what: $err") };
    $ctx->reply_private("RSS database error while $what.");
    return;
}

sub _pacing_error {
    my ($ctx, $err) = @_;
    $err = 'unknown state error' unless defined($err) && length($err);
    $err =~ s/[\r\n\0]+/ /g;
    eval { $ctx->bot->{logger}->log(1, "rss limits: $err") };
    return $ctx->reply_private('RSS limit operation failed; settings were not confirmed.');
}

sub _pacing { Mediabot::RSS::Pacing->new(bot => $_[0]->bot) }

sub _exclude {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    my $action = lc(shift(@args) // 'list');
    my $syntax = 'Syntax: rss [#channel] exclude add <regexp> | exclude list | exclude del <id>';
    return $ctx->reply_private($syntax) unless defined($channel)
        && (($action eq 'list' && !@args) || ($action eq 'add' && @args)
            || ($action eq 'del' && @args == 1 && $args[0] =~ /\A[1-9][0-9]{0,9}\z/
                && $args[0] <= 4294967295));
    return unless _can_manage($ctx, $channel);
    my $id_channel = _registered_channel_id($ctx, $channel);
    return $ctx->reply_private("Channel $channel is not registered to Mediabot.")
        unless defined $id_channel;
    $ctx->bot->{rss_runtime}->invalidate_delivery($channel)
        if $action ne 'list' && $ctx->bot->{rss_runtime};
    my $pattern = join ' ', @args;
    return $ctx->reply_private('Invalid RSS regexp. Enter a Perl expression without delimiters (1–200 UTF-8 bytes).')
        if $action eq 'add' && !compile_exclusion($pattern);
    my $result = eval {
        my $repo = _repo($ctx);
        $action eq 'add' ? $repo->add_exclusion($id_channel, $pattern)
          : $action eq 'del' ? $repo->delete_exclusion($id_channel, $args[0])
          : $repo->exclusion_rules($id_channel);
    };
    return _db_error($ctx, 'managing exclusions', $@) if $@;
    return $ctx->reply_private('RSS exclusions require migration 20261128_rss_exclusions.sql and SQL access to RSS_EXCLUSION.')
        if !defined($result) || ($action eq 'add' && $result->{status} eq 'unavailable');
    if ($action eq 'list') {
        return $ctx->reply_private("No RSS exclusions on $channel.") unless @$result;
        $ctx->reply_private("RSS exclusions on $channel:");
        for my $rule (@$result) {
            $ctx->reply_private("#$rule->{id_rss_exclusion} $rule->{pattern}");
        }
        return 1;
    }
    if ($action eq 'del') {
        return $ctx->reply_private("RSS exclusion #$args[0] not found on $channel.") unless $result;
        logBot($ctx->bot, $ctx->message, $channel, 'rss', 'exclude', 'del', $args[0]);
        return $ctx->reply_private("RSS exclusion #$args[0] removed on $channel.");
    }
    return $ctx->reply_private("RSS exclusion #$result->{id} already exists on $channel.")
        if $result->{status} eq 'exists';
    return $ctx->reply_private("RSS exclusions on $channel are limited to " . MAX_RULES . ' rules.')
        if $result->{status} eq 'full';
    logBot($ctx->bot, $ctx->message, $channel, 'rss', 'exclude', 'add', $result->{id});
    return $ctx->reply_private("RSS exclusion #$result->{id} added on $channel.");
}

sub _limit {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    return botNotice($ctx->bot, $ctx->nick,
        'Syntax: rss #channel limit [gap=180] [daily=3]; gap: 0 or 5..10080 min; daily: 0..24')
        unless defined $channel;
    return unless _can_manage($ctx, $channel);
    return botNotice($ctx->bot, $ctx->nick, "Channel $channel is not registered to Mediabot.")
        unless defined _registered_channel_id($ctx, $channel);
    my %opts;
    for my $arg (@args) {
        return botNotice($ctx->bot, $ctx->nick, 'Invalid RSS limits: use gap=180 daily=3; gap: 0 or 5..10080 min; daily: 0..24.')
            unless defined($arg) && $arg =~ /\A(gap|daily)=([0-9]{1,5})\z/i
                && !exists($opts{lc $1});
        $opts{lc $1} = 0 + $2;
    }
    return botNotice($ctx->bot, $ctx->nick, 'Invalid RSS limits: gap: 0 or 5..10080 min; daily: 0..24.')
        if (exists($opts{gap}) && $opts{gap} && ($opts{gap} < 5 || $opts{gap} > 10080))
            || (exists($opts{daily}) && $opts{daily} > 24);
    my $status = eval { keys(%opts) ? _pacing($ctx)->configure($channel, %opts) : _pacing($ctx)->status($channel) };
    return _pacing_error($ctx, $@) unless $status;
    logBot($ctx->bot, $ctx->message, $channel, 'rss', 'limit', @args) if @args;
    my $gap = $status->{gap} ? "min $status->{gap} min between news" : 'gap off';
    my $daily = $status->{daily} ? "max $status->{daily} / rolling 24h" : 'daily cap off';
    my $wait = int(($status->{wait} + 59) / 60);
    return $ctx->reply_private("RSS limits on $channel: $gap; $daily; used $status->{used}; wait ${wait} min. "
        . ($status->{active} ? 'One recent article at a time; no catch-up burst.' : 'Legacy per-feed limits apply.'));
}

sub _list {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    return botNotice($ctx->bot, $ctx->nick, 'Syntax: rss list [#channel]')
        unless defined $channel && !@args;
    my $rows = eval { _repo($ctx)->list_feeds($channel) };
    return _db_error($ctx, 'listing feeds', $@) unless $rows;
    return $ctx->reply("No RSS feeds configured for $channel.") unless @$rows;
    my $lines = format_rss_feed_overview($channel, @$rows);
    $ctx->reply($_) for @$lines;
    return 1;
}

sub _info {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    my $label = normalize_feed_label(join(' ', @args));
    return botNotice($ctx->bot, $ctx->nick, 'Syntax: rss info [#channel] <feed name>')
        unless defined $channel && defined $label;
    my $feed = eval { _repo($ctx)->get_feed($channel, $label) };
    return _db_error($ctx, 'reading feed info', $@) if $@;
    return botNotice($ctx->bot, $ctx->nick, "RSS feed '$label' not found on $channel.") unless $feed;
    my $status = eval { _pacing($ctx)->status($channel) };
    return _pacing_error($ctx, $@) unless $status;
    botNotice($ctx->bot, $ctx->nick, "Channel RSS limits: gap=$status->{gap} min; daily=$status->{daily}/24h; wait=$status->{wait}s.");
    my $lines = format_rss_feed_info_lines($feed);
    botNotice($ctx->bot, $ctx->nick, $_) for @$lines;
    return 1;
}

sub _parse_add {
    my (@args) = @_;
    my %opt = ( interval => 30, max => 5 );
    my $url_i;
    for my $i (0 .. $#args) {
        if (defined($args[$i]) && $args[$i] =~ m{^https?://}i) { $url_i = $i; last }
    }
    return unless defined $url_i && $url_i > 0;
    my $label = normalize_feed_label(join(' ', @args[0 .. $url_i-1]));
    my $url = $args[$url_i];
    for my $tok (@args[$url_i+1 .. $#args]) {
        next unless defined $tok && length $tok;
        return unless $tok =~ /^(interval|max)=(\d+)$/i;
        $opt{lc $1} = 0 + $2;
    }
    return unless defined $label;
    return unless $opt{interval} >= 5 && $opt{interval} <= 1440;
    return unless $opt{max} >= 1 && $opt{max} <= 10;
    return ($label, $url, \%opt);
}

sub _url_error_message {
    my ($code) = @_;
    return 'invalid URL; use http:// or https:// without credentials'
        if !defined($code) || $code eq 'invalid_url';
    return 'host is not allowed for RSS fetching' if $code eq 'blocked_host';
    return 'private, loopback or reserved IP addresses are not allowed'
        if $code eq 'blocked_ip';
    return 'URL rejected by RSS safety policy';
}

sub _invalid_setting_message {
    my ($setting) = @_;
    return 'RSS interval must be between 5 and 1440 minutes.'
        if $setting eq 'interval';
    return 'RSS max must be between 1 and 10 articles per poll.'
        if $setting eq 'max';
    return 'RSS enabled accepts on/off, yes/no or 1/0.'
        if $setting eq 'enabled';
    return 'Invalid RSS setting value.';
}

sub _setting_confirmation {
    my ($label, $channel, $setting, $value) = @_;
    if ($setting eq 'interval') {
        return "RSS [$label] on $channel — interval: every " . int($value) . ' min.';
    }
    if ($setting eq 'max') {
        my $n = int($value);
        return "RSS [$label] on $channel — max: $n article" . ($n == 1 ? '' : 's') . ' per poll.';
    }
    my $v = lc($value // '');
    my $on = $v =~ /^(?:1|on|yes)$/ ? 'on' : 'off';
    return "RSS [$label] on $channel — enabled: $on.";
}

sub _add {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    return botNotice($ctx->bot, $ctx->nick,
        'Syntax: rss add [#channel] <feed name> <https://...> [interval=30] [max=5]')
        unless defined $channel;
    return unless _can_manage($ctx, $channel);
    my $id_channel = _registered_channel_id($ctx, $channel);
    return botNotice($ctx->bot, $ctx->nick, "Channel $channel is not registered to Mediabot.")
        unless defined $id_channel;
    my ($label, $url, $opt) = _parse_add(@args);
    return botNotice($ctx->bot, $ctx->nick,
        'Syntax: rss add [#channel] <feed name> <https://...> [interval=30] [max=5]')
        unless defined $label;
    my $valid = validate_feed_url($url);
    return botNotice($ctx->bot, $ctx->nick,
        'RSS URL rejected: ' . _url_error_message($valid->{error}) . '.')
        unless $valid->{ok};
    my $canon = canonical_feed_url($url);
    my $user = $ctx->user;
    my $ok = eval {
        _repo($ctx)->add_feed(
            channel         => $channel,
            id_channel      => $id_channel,
            label           => $label,
            url             => $canon,
            poll_interval   => $opt->{interval} * 60,
            announce_limit  => $opt->{max},
            created_by      => eval { $user->id },
            created_by_nick => eval { $user->nickname } // $ctx->nick,
        );
    };
    if (!defined($ok) || "$ok" ne '1') {
        my $e = $@ || 'Unconfirmed feed insertion';
        if ($e =~ /Duplicate entry/i) {
            return botNotice($ctx->bot, $ctx->nick,
                "RSS feed label or URL already exists on $channel.");
        }
        return _db_error($ctx, 'adding feed', $e);
    }
    logBot($ctx->bot, $ctx->message, $channel, 'rss', 'add', $label, $canon);
    return $ctx->reply(
        "RSS [$label] added on $channel — on, every $opt->{interval} min, "
      . "max $opt->{max}; first poll is silent."
    );
}

sub _del {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    my $label = normalize_feed_label(join(' ', @args));
    return botNotice($ctx->bot, $ctx->nick, 'Syntax: rss del [#channel] <feed name>')
        unless defined $channel && defined $label;
    return unless _can_manage($ctx, $channel);
    $ctx->bot->{rss_runtime}->invalidate_delivery($channel)
        if $ctx->bot->{rss_runtime};
    my $ok = eval { _repo($ctx)->delete_feed($channel, $label) };
    return _db_error($ctx, 'deleting feed', $@ || 'Unconfirmed feed deletion')
        if $@ || !defined($ok) || "$ok" !~ /\A[01]\z/;
    return botNotice($ctx->bot, $ctx->nick, "RSS feed '$label' not found on $channel.") unless $ok;
    logBot($ctx->bot, $ctx->message, $channel, 'rss', 'del', $label);
    return $ctx->reply("RSS [$label] removed from $channel.");
}

sub _set {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    return botNotice($ctx->bot, $ctx->nick,
        'Syntax: rss set [#channel] <feed name> <interval|max|enabled> <value>')
        unless defined $channel && @args >= 3;
    return unless _can_manage($ctx, $channel);
    my $value   = pop @args;
    my $setting = lc(pop @args // '');
    my $label   = normalize_feed_label(join(' ', @args));
    return botNotice($ctx->bot, $ctx->nick,
        'Syntax: rss set [#channel] <feed name> <interval|max|enabled> <value>')
        unless defined $label && $setting =~ /^(?:interval|max|enabled)$/;
    $ctx->bot->{rss_runtime}->invalidate_delivery($channel)
        if $setting eq 'enabled' && $ctx->bot->{rss_runtime};
    my $rv = eval { _repo($ctx)->update_feed_setting($channel, $label, $setting, $value) };
    return _db_error($ctx, 'updating feed', $@) if $@;
    return _db_error($ctx, 'updating feed', 'Unconfirmed setting result')
        unless defined($rv) && "$rv" =~ /\A(?:-1|0|1|2)\z/;
    return $ctx->reply_private("RSS [$label] on $channel already has the requested $setting value.")
        if $rv == 2;
    return botNotice($ctx->bot, $ctx->nick, "RSS feed '$label' not found on $channel.") if !$rv;
    return botNotice($ctx->bot, $ctx->nick, _invalid_setting_message($setting)) if $rv < 0;
    logBot($ctx->bot, $ctx->message, $channel, 'rss', 'set', $label, $setting, $value);
    return $ctx->reply(_setting_confirmation($label, $channel, $setting, $value));
}

# NOTICE carrying CTCP ACTION is displayed as a CTCP reply by clients such as
# WeeChat. Keep public /me announcements, but send private previews as text.
sub _reply_preview {
    my ($ctx, $line, $private) = @_;
    $private ||= ($ctx->channel // '') !~ /^[#&!+]/;
    if ($private) {
        $line =~ s/\A\001ACTION (.*)\001\z/$1/s;
        return $ctx->reply_private($line);
    }
    return $ctx->reply($line);
}

sub _probe_worker {
    my ($ctx, $url) = @_;
    my $res = Mediabot::RSS::Fetcher::fetch_feed_once($url, max_items => 3);
    unless ($res->{ok}) {
        return $ctx->reply_private(
            'RSS probe failed: ' . ($res->{error} // 'unknown') . '.');
    }
    my $feed = $res->{feed};
    my $title = $feed->{title} || 'RSS';
    my $count = scalar @{ $feed->{items} || [] };
    my $current_channel = $ctx->channel // '';
    my $status = $current_channel =~ /^[#&!+]/ ? eval { _pacing($ctx)->status($current_channel) } : {active => 1};
    return _pacing_error($ctx, $@) unless $status;
    $ctx->reply_private(
        "RSS probe OK: [$title] $feed->{format} · $count item(s) · HTTP $res->{status}.");
    if ($count) {
        my $it = $feed->{items}[0];
        my $shorten = _url_shortener($ctx->bot);
        my $display_url = $shorten->($it->{url});
        my $line = format_rss_announcement(
            label => $title, title => $it->{title}, url => $display_url
        );
        if (defined $line) {
            _reply_preview($ctx, $line, $status->{active});
        }
    }
    return 1;
}

sub _probe {
    my ($ctx, @args) = @_;
    return botNotice($ctx->bot, $ctx->nick, 'Syntax: rss probe <https://...>') unless @args == 1;
    return unless $ctx->require_level('User');
    my $valid = validate_feed_url($args[0]);
    return botNotice($ctx->bot, $ctx->nick,
        'RSS URL rejected: ' . _url_error_message($valid->{error}) . '.') unless $valid->{ok};
    my $wait = checkCmdCooldown($ctx->bot, $ctx->channel, 'rssprobe', 15);
    return botNotice($ctx->bot, $ctx->nick, "RSS probe cooldown: ${wait}s.") if $wait > 0;
    my $url = $args[0];
    return Mediabot::CommandAsync::run_ctx_async(
        $ctx->bot, $ctx, 'rss probe', sub { _probe_worker($ctx, $url) }
    );
}

sub _show_worker {
    my ($ctx, $channel, $label) = @_;
    my $feed = eval { _repo($ctx)->get_feed($channel, $label) };
    return _db_error($ctx, 'reading feed', $@) if $@;
    return $ctx->reply_private("RSS feed '$label' not found on $channel.") unless $feed;
    my $res = Mediabot::RSS::Fetcher::fetch_feed_once(
        $feed->{url}, max_items => ($feed->{announce_limit} || 5)
    );
    unless ($res->{ok}) {
        return $ctx->reply_private(
            "RSS [$feed->{label}] fetch failed: " . ($res->{error} // 'unknown') . '.');
    }
    my $status = eval { _pacing($ctx)->status($channel) };
    return _pacing_error($ctx, $@) unless $status;
    my @items = @{ $res->{feed}{items} || [] };
    return $ctx->reply_private("RSS [$feed->{label}] has no readable items.") unless @items;
    my $shorten = _url_shortener($ctx->bot);
    for my $it (@items) {
        my $display_url = $shorten->($it->{url});
        my $line = format_rss_announcement(
            label => $feed->{label}, title => $it->{title}, url => $display_url
        );
        if (defined $line) {
            _reply_preview($ctx, $line, $status->{active});
        }
    }
    return 1;
}

sub _show {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    my $label = normalize_feed_label(join(' ', @args));
    return botNotice($ctx->bot, $ctx->nick, 'Syntax: rss show [#channel] <feed name>')
        unless defined $channel && defined $label;
    return unless $ctx->require_level('User');
    my $wait = checkCmdCooldown($ctx->bot, $channel, 'rssshow', 15);
    return botNotice($ctx->bot, $ctx->nick, "RSS show cooldown: ${wait}s.") if $wait > 0;
    return Mediabot::CommandAsync::run_ctx_async(
        $ctx->bot, $ctx, 'rss show', sub { _show_worker($ctx, $channel, $label) }
    );
}

sub _latest_worker {
    my ($ctx, $channel, $label) = @_;
    my $feed = eval { _repo($ctx)->get_feed($channel, $label) };
    return _db_error($ctx, 'reading feed', $@) if $@;
    return $ctx->reply_private("RSS feed '$label' not found on $channel.") unless $feed;
    # A fresh one-shot read: no validators, inserts, polling timestamps, quota
    # reservation or acknowledgement. Disabled subscriptions can be previewed.
    my $res = Mediabot::RSS::Fetcher::fetch_feed_once($feed->{url}, max_items => 100);
    return $ctx->reply_private("RSS [$feed->{label}] fetch failed: " . ($res->{error} // 'unknown') . '.')
        unless $res->{ok};
    my $item = latest_feed_item($res->{feed}{items});
    return $ctx->reply_private("RSS [$feed->{label}] has no readable article with a link.") unless $item;
    my $shorten = _url_shortener($ctx->bot);
    my $line = format_rss_announcement(
        label => $feed->{label}, title => $item->{title}, url => $shorten->($item->{url}), max_bytes => 400,
    );
    return $ctx->reply_private("RSS [$feed->{label}] article link cannot fit in one IRC line.")
        unless defined($line) && length($line);
    # The selected feed's channel is never an output target. On a protected
    # issuing channel keep previews private; an unprotected console is public.
    my $output_channel = $ctx->channel // '';
    my $policy = $output_channel =~ /^[#&!+]/ ? eval { _pacing($ctx)->status($output_channel) } : {active => 1};
    return _pacing_error($ctx, $@) unless $policy;
    return _reply_preview($ctx, $line, $policy->{active});
}

sub _latest {
    my ($ctx, @args) = @_;
    my $channel = _target_channel($ctx, \@args);
    my $label = normalize_feed_label(join(' ', @args));
    return botNotice($ctx->bot, $ctx->nick, 'Syntax: rss latest [#channel] <feed name>')
        unless defined($channel) && defined($label);
    return unless $ctx->require_level('User');
    my $wait = checkCmdCooldown($ctx->bot, $ctx->channel // $ctx->nick, 'rsslatest', 15);
    return botNotice($ctx->bot, $ctx->nick, "RSS latest cooldown: ${wait}s.") if $wait > 0;
    return Mediabot::CommandAsync::run_ctx_async(
        $ctx->bot, $ctx, 'rss latest', sub { _latest_worker($ctx, $channel, $label) }
    );
}

sub mbRss_ctx {
    my ($ctx) = @_;
    my @args = @{ $ctx->args || [] };
    return _syntax($ctx) unless @args;
    my $leading_channel = @args && $args[0] =~ /^[#&!+]/ ? shift @args : undef;
    return _syntax($ctx) unless @args;
    my $sub = lc shift @args;
    # Normalize the new console form into the established target/ACL path.
    if (defined $leading_channel) {
        return _syntax($ctx) if $sub eq 'probe' || (@args && $args[0] =~ /^[#&!+]/);
        unshift @args, $leading_channel;
    }
    return _syntax($ctx) if $sub =~ /^(?:help|syntax)$/;
    return _limit($ctx, @args) if $sub eq 'limit';
    return _exclude($ctx, @args) if $sub eq 'exclude';
    return _list($ctx, @args)  if $sub eq 'list';
    return _info($ctx, @args)  if $sub eq 'info';
    return _add($ctx, @args)   if $sub eq 'add';
    return _del($ctx, @args)   if $sub =~ /^(?:del|delete|remove)$/;
    return _set($ctx, @args)   if $sub eq 'set';
    return _probe($ctx, @args) if $sub eq 'probe';
    return _show($ctx, @args)  if $sub eq 'show';
    return _latest($ctx, @args) if $sub eq 'latest';
    return _syntax($ctx);
}

1;
