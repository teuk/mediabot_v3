package Mediabot::Fullop;

use strict;
use warnings;
use List::Util qw(any);
use Scalar::Util qw(blessed weaken);
use Time::HiRes ();
use Mediabot::ChannelBan ();
use Mediabot::IRC::CaseMapping qw(fold_irc);
use Mediabot::IRC::TextBudget qw(_irc_wire_bytes);
use Protocol::IRC::Message ();
use utf8;

# +Fullop keeps a channel deliberately open while allowing every participant
# to be an IRC operator.  Policy is derived from ISUPPORT instead of assuming
# that mode letters have the same shape on every network (notably +q, which is
# an owner prefix on some IRCds and a quiet list on others).

use constant WHO_TIMEOUT_SECONDS => 30;
use constant DEFAULT_BAN_SECONDS => 600;
use constant DEFAULT_REASON      => q{hey ho, c'est pas le genre de la maison};
use constant DELEGATED_BAN_WINDOW_SECONDS => 5;
use constant MAX_PENDING_DELEGATED_BANS    => 32;

sub new {
    my ($class, %args) = @_;

    my $self = bless {
        bot              => $args{bot},
        channel_ban      => $args{channel_ban},
        enabled_cb       => $args{enabled_cb},
        privileged_cb    => $args{privileged_cb},
        send_cb          => $args{send_cb},
        announce_cb      => $args{announce_cb},
        nicklist_cb      => $args{nicklist_cb},
        channel_id_cb    => $args{channel_id_cb},
        isupport         => {},
        prefix_modes     => { o => '@', v => '+' },
        prefix_order     => 'ov',
        chanmode_groups  => [ 'beI', 'k', 'l', 'imnpst' ],
        max_modes        => 4,
        casemapping      => 'rfc1459',
        channel_state    => {},
        retired_who      => {},
        now_cb           => ref($args{now_cb}) eq 'CODE'
                            ? $args{now_cb} : sub { Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) },
        delegated_service_masks => ref($args{delegated_service_masks}) eq 'ARRAY'
                            ? [ @{ $args{delegated_service_masks} } ] : undef,
        pending_delegated_bans => [],
        delegation_sequence => 0,
    }, $class;

    my $configured_network = $args{network};
    if (!defined($configured_network) && $self->{bot}) {
        $configured_network = eval {
            $self->{bot}{conf}->get('connection.CONN_SERVER_NETWORK')
        };
    }
    $self->{network} = defined($configured_network) ? $configured_network : '';
    $self->{configured_network} = $self->{network};

    return $self;
}

# A fresh transport must not inherit observations from the departed server.
# Keep policy callbacks and persistent storage; reset only connection observations.
sub reset_connection {
    my ($self) = @_;
    $self->{isupport} = {};
    $self->{network} = $self->{configured_network};
    $self->{casemapping} = 'rfc1459';
    $self->{prefix_modes} = { o => '@', v => '+' };
    $self->{prefix_order} = 'ov';
    $self->{chanmode_groups} = [ 'beI', 'k', 'l', 'imnpst' ];
    $self->{max_modes} = 4;
    $self->{retired_who} = {};
    $self->{channel_state} = {};
    $self->{pending_delegated_bans} = [];
    return 1;
}

# WHO replies have no request ID. Keep the write and its original deadline
# until 315, failure or expiry, but discard all evidence about members.
sub _drain_op_who {
    my ($req) = @_;
    return unless $req && !$req->{stale};
    $req->{stale} = 1;
    $req->{wanted} = {};
    $req->{identity} = {};
    $req->{order} = [];
    delete $req->{guard};
}

# Observations and one-shot service correlations end with channel membership.
sub reset_channel {
    my ($self, $channel) = @_;
    return 0 unless defined($channel) && $channel ne '';
    my $key = $self->_fold($channel);
    my $old = delete $self->{channel_state}{$key};
    if ($old && (my $req = delete $old->{op_who})) {
        _drain_op_who($req);
        $self->_state_for($channel)->{op_who} = $req;
    }
    $self->{pending_delegated_bans} = [
        grep { $_->{channel} ne $key } @{ $self->{pending_delegated_bans} || [] }
    ];
    return 1;
}

sub _log {
    my ($self, $level, $text) = @_;
    return unless $self->{bot} && $self->{bot}{logger};
    $self->{bot}{logger}->log($level, $text);
}

sub reason { return DEFAULT_REASON }

sub ban_seconds {
    my ($self) = @_;
    my $seconds = DEFAULT_BAN_SECONDS;
    if ($self->{bot} && $self->{bot}{conf}) {
        $seconds = eval {
            $self->{bot}{conf}->get_int(
                'fullop.BAN_SECONDS',
                default => DEFAULT_BAN_SECONDS,
                min     => 60,
                max     => 3600,
            );
        } // DEFAULT_BAN_SECONDS;
    }
    return DEFAULT_BAN_SECONDS unless defined($seconds) && !ref($seconds)
        && $seconds =~ /\A[0-9]{1,4}\z/ && $seconds >= 60 && $seconds <= 3600;
    return int($seconds);
}

sub enabled {
    my ($self, $channel) = @_;
    return 0 unless defined($channel) && $channel =~ /^[#&!+]/;

    if ($self->{enabled_cb}) {
        return $self->{enabled_cb}->($channel) ? 1 : 0;
    }

    return 0 unless $self->{bot};
    my $enabled = eval {
        require Mediabot::Helpers;
        Mediabot::Helpers::chanset_enabled(
            $self->{bot}, $channel, 'Fullop', default => 0
        );
    };
    return $enabled ? 1 : 0;
}

# Observations depend on the current identity and MODE rules.
# Drop entire states so late write callbacks cannot touch fresh operations.
sub _clear_channel_observations {
    my ($self) = @_;
    # ISUPPORT changes do not cancel WHO on the wire. Keep the original
    # spelling because distinct ASCII channels may become RFC1459 aliases.
    for my $state (values %{$self->{channel_state}}) {
        my $req = delete $state->{op_who} or next;
        _drain_op_who($req);
        $self->{retired_who}{$req->{channel}} = $req;
    }
    $self->{channel_state} = {};
    $self->{pending_delegated_bans} = [];
}

sub _set_network {
    my ($self, $network) = @_;
    $self->_clear_channel_observations if lc($network) ne lc($self->network_name);
    $self->{network} = $network;
}

# Withdrawal restores the pre-advertisement policy, not the last advertised one.
# Saved MODE state cannot be reinterpreted with a different identity/mode grammar.
sub _withdraw_isupport {
    my ($self, $key) = @_;
    return unless exists $self->{isupport}{$key};
    delete $self->{isupport}{$key};
    if ($key eq 'NETWORK') {
        $self->_set_network($self->{configured_network});
        # Explicit withdrawal always revokes one-shot approvals.
        $self->{pending_delegated_bans} = [];
    }
    elsif ($key eq 'CASEMAPPING') {
        $self->{casemapping} = 'rfc1459';
    }
    elsif ($key eq 'MODES') {
        $self->{max_modes} = 4;
    }
    elsif ($key eq 'PREFIX') {
        $self->{prefix_modes} = { o => '@', v => '+' };
        $self->{prefix_order} = 'ov';
    }
    elsif ($key eq 'CHANMODES') {
        $self->{chanmode_groups} = [ 'beI', 'k', 'l', 'imnpst' ];
    }
    if ($key eq 'CASEMAPPING' || $key eq 'PREFIX' || $key eq 'CHANMODES') {
        $self->_clear_channel_observations;
    }
    return;
}

# Only the group determines argument handling, not letter order within it.
sub _chanmode_signature {
    return join ',', map { join '', sort split // } @_;
}

sub update_isupport {
    my ($self, @tokens) = @_;

    for my $token (@tokens) {
        next unless defined($token) && length($token);
        $token =~ s/^://;
        next if $token =~ /\s/;

        if ($token =~ /^-(\w+)$/) {
            $self->_withdraw_isupport(uc($1));
            next;
        }
        next unless $token =~ /^(\w+)(?:=(.*))?$/;
        my ($key, $value) = (uc($1), defined($2) ? $2 : '');
        $self->{isupport}{$key} = $value;

        if ($key eq 'NETWORK' && $value ne '') {
            $self->_set_network($value);
        }
        elsif ($key eq 'CASEMAPPING' && $value =~ /^(?:ascii|rfc1459|strict-rfc1459)$/i) {
            my $mapping = lc($value);
            next if $mapping eq $self->{casemapping};
            $self->_clear_channel_observations;
            $self->{casemapping} = $mapping;
        }
        elsif ($key eq 'MODES' && $value =~ /^\d+$/) {
            my $max = int($value);
            $self->{max_modes} = $max if $max >= 1 && $max <= 20;
        }
        elsif ($key eq 'PREFIX' && $value =~ /^\(([A-Za-z]+)\)(.+)$/) {
            my ($modes, $prefixes) = ($1, $2);
            if (length($modes) == length($prefixes)) {
                my %map;
                @map{split //, $modes} = split //, $prefixes;
                # PREFIX order defines rank and the symbols identify NAMES statuses.
                $self->_clear_channel_observations
                    if $modes ne $self->{prefix_order}
                    || any { $map{$_} ne $self->{prefix_modes}{$_} } keys %map;
                $self->{prefix_modes} = \%map;
                $self->{prefix_order} = $modes;
            }
        }
        elsif ($key eq 'CHANMODES') {
            my @groups = split /,/, $value, -1;
            next unless @groups == 4;
            $self->_clear_channel_observations
                if _chanmode_signature(@groups) ne _chanmode_signature(@{$self->{chanmode_groups}});
            $self->{chanmode_groups} = \@groups;
        }
    }

    return 1;
}

sub network_name {
    my ($self) = @_;
    return $self->{network} // '';
}

sub _fold {
    my ($self, $value) = @_;
    return fold_irc($value, $self->{casemapping} // 'rfc1459');
}

sub names_from_blob {
    my ($self, $blob) = @_;
    return () unless defined($blob) && $blob ne '';

    my %prefix = map { $_ => 1 } values %{ $self->{prefix_modes} || {} };
    my @nicks;
    for my $token (split /\s+/, $blob) {
        next unless defined($token) && $token ne '';
        while (length($token) && $prefix{substr($token, 0, 1)}) {
            substr($token, 0, 1, '');
        }
        push @nicks, $token if $token ne '';
    }
    return @nicks;
}

sub _mode_category {
    my ($self, $mode) = @_;
    return 'status' if exists $self->{prefix_modes}{$mode};

    my @names = qw(A B C D);
    for my $idx (0 .. 3) {
        my $letters = $self->{chanmode_groups}[$idx] // '';
        return $names[$idx] if index($letters, $mode) >= 0;
    }
    return 'unknown';
}

sub _mode_takes_arg {
    my ($self, $sign, $category) = @_;
    return 1 if $category eq 'status' || $category eq 'A' || $category eq 'B';
    return $sign eq '+' ? 1 : 0 if $category eq 'C';
    return 0;
}

sub parse_mode_changes {
    my ($self, $mode_string, @args) = @_;
    return () unless defined($mode_string) && $mode_string ne '';

    my $sign = '+';
    my $arg_index = 0;
    my @changes;

    for my $char (split //, $mode_string) {
        if ($char eq '+' || $char eq '-') {
            $sign = $char;
            next;
        }
        next unless $char =~ /[A-Za-z]/;

        my $category = $self->_mode_category($char);
        my $takes_arg = $self->_mode_takes_arg($sign, $category);
        my $arg = $takes_arg ? $args[$arg_index++] : undef;

        push @changes, {
            sign      => $sign,
            mode      => $char,
            category  => $category,
            takes_arg => $takes_arg,
            arg       => $arg,
        };
    }

    return @changes;
}

sub _network_profile_modes {
    my ($self) = @_;
    my $network = lc($self->network_name);

    # Baseline RFC controls: ban/exemption lists and modes able to stop joins
    # or ordinary speech.  q is handled separately because it can be a status.
    my %modes = map { $_ => 1 } split //, 'beIiklm';

    if ($network =~ /(?:libera|solanum)/) {
        $modes{$_} = 1 for split //, 'fjqrRSz';
    }
    elsif ($network =~ /(?:epik|inspircd)/) {
        # InspIRCd networks commonly expose these optional restrictions.  Only
        # letters actually seen in a MODE line are acted upon.
        $modes{$_} = 1 for split //, 'BCGJLMORSTcdfjqrz';
    }
    elsif ($network =~ /undernet/) {
        $modes{$_} = 1 for split //, 'Dru';
    }

    my $configured = '';
    if ($self->{bot} && $self->{bot}{conf}) {
        $configured = eval {
            $self->{bot}{conf}->get('fullop.PROTECTED_MODES')
        } // '';
    }
    $modes{$_} = 1 for grep { /[A-Za-z]/ } split //, $configured;

    return \%modes;
}

sub _is_higher_status_than_op {
    my ($self, $mode) = @_;
    my $order = $self->{prefix_order} // '';
    my $op_index = index($order, 'o');
    my $mode_index = index($order, $mode);
    return 0 if $op_index < 0 || $mode_index < 0;
    return $mode_index < $op_index ? 1 : 0;
}

sub _is_protected_change {
    my ($self, $change) = @_;
    my ($mode, $sign, $category) = @{$change}{qw(mode sign category)};

    if ($category eq 'status') {
        return 1 if $mode eq 'o' && $sign eq '-';
        return 1 if $self->_is_higher_status_than_op($mode);
        return 0;
    }

    # q is a quiet list only when ISUPPORT did not declare it as a PREFIX mode.
    return 1 if $mode eq 'q' && $category eq 'A';

    my $profile = $self->_network_profile_modes;
    return $profile->{$mode} ? 1 : 0;
}

sub _is_epiknet_service_actor {
    my ($self, $prefix) = @_;
    # MB733 R2: BotServ FANTASY executes commands with its own network access
    # checks, independently of Mediabot's login, storage and command timing.
    # The same service also sets ranks and removes bans. Respect that authority
    # as a whole; matching only a recent Mediabot +b creates a moderation loop.
    # No nickname-only match, host glob, network substring or WHOIS per MODE.
    return lc($self->network_name) eq 'epiknet'
        && lc($prefix // '') eq 'cronos!services@olympe.epiknet.org' ? 1 : 0;
}

sub _state_for {
    my ($self, $channel) = @_;
    return ($self->{channel_state}{$self->_fold($channel)} //= {
        simple => {}, scalar => {}, list => {}, status => {},
    });
}

# Status and list corrections are independent per nick or mask. Channel
# parameters share one slot per mode, regardless of the old/new value.
sub _correction_slot {
    my ($self, $change) = @_;
    my $mode = $change->{mode};
    return $mode . ':' . $self->_fold($change->{arg} // '')
        if $change->{category} eq 'status' || $change->{category} eq 'A';
    return $mode;
}

sub _supersede_correction {
    my ($self, $state, $change) = @_;
    if (my $pending = $state->{pending_corrections}) {
        delete $pending->{$self->_correction_slot($change)};
        delete $state->{pending_corrections} unless keys %$pending;
    }
}

sub _remember_change {
    my ($self, $channel, $change, $revoked) = @_;
    # A late observation must not supersede a newer member's correction.
    return if $revoked && $change->{category} eq 'status'
        && $revoked->{$self->_fold($change->{arg})};
    my $state = $self->_state_for($channel);
    # A newer observation supersedes any delayed inverse for this target.
    $self->_supersede_correction($state, $change);
    my ($mode, $sign, $category, $arg) =
        @{$change}{qw(mode sign category arg)};

    if ($category eq 'status') {
        return unless defined($arg) && $arg ne '';
        if ($sign eq '+') {
            $state->{status}{$mode}{$self->_fold($arg)} = $arg;
        } else {
            delete $state->{status}{$mode}{$self->_fold($arg)};
        }
    }
    elsif ($category eq 'A') {
        return unless defined($arg) && $arg ne '';
        if ($sign eq '+') {
            $state->{list}{$mode}{$arg} = 1;
        } else {
            delete $state->{list}{$mode}{$arg};
        }
    }
    elsif ($category eq 'B' || $category eq 'C') {
        if ($sign eq '+') {
            $state->{scalar}{$mode} = $arg if defined($arg) && $arg ne '';
        } else {
            delete $state->{scalar}{$mode};
        }
    }
    else {
        if ($sign eq '+') {
            $state->{simple}{$mode} = 1;
        } else {
            delete $state->{simple}{$mode};
        }
    }
}

# A callback may process a newer event before the outer MODE reaches
# its write loop. Record conflicts only for decisions still on the stack.
sub _supersede_mode_decisions {
    my ($self, $channel, $source, @changes) = @_;
    for my $scope (@{$self->{op_sweeps} || []}) {
        my $decision = $scope->{mode_decision} or next;
        next if $source && $source == $decision;
        next unless $scope->{channel} eq $self->_fold($channel);
        $decision->{snapshot} = 1 unless $source;
        $decision->{slots}{$self->_correction_slot($_)} = 1 for @changes;
    }
}

sub remember_channel_modes {
    my ($self, $channel, $mode_string, @args) = @_;
    return 0 unless defined($channel) && $channel ne '';

    # 324 replaces channel flags/parameters, not separately observed lists
    # or member statuses. Connection resets still discard all observations.
    my $state = $self->_state_for($channel);
    $state->{simple} = {};
    $state->{scalar} = {};
    if (my $pending = $state->{pending_corrections}) {
        delete $pending->{$_} for grep { length($_) == 1 } keys %$pending;
        delete $state->{pending_corrections} unless keys %$pending;
    }
    my @changes = $self->parse_mode_changes($mode_string, @args);
    $self->_supersede_mode_decisions($channel, undef, @changes);
    $self->_remember_change($channel, $_) for @changes;
    return scalar @changes;
}

sub _prior_scalar_arg {
    my ($self, $channel, $mode) = @_;
    my $state = $self->_state_for($channel);
    return $state->{scalar}{$mode};
}

# Multiple toggles in one MODE are already complete when we reply.
# Compare final flags, parameters, list entries and higher ranks with their original state.
sub _redundant_repairs {
    my ($self, $state, @changes) = @_;
    my (%initial, %last, %skip);
    return \%skip if @changes < 2;
    for my $change (@changes) {
        my ($category, $mode, $arg) = @$change{qw(category mode arg)};
        if ($category eq 'B' || $category eq 'C') {
            # A leading -k may supply the old key when 324 did not.
            # Later removals describe intermediate values only.
            if (my $previous = $last{$mode}) {
                $skip{$previous} = 1;
                $change->{initial_arg} = $initial{$mode};
                $skip{$change} = 1 if $change->{sign} eq '-' && !defined $initial{$mode};
            } else {
                my $prior = $state->{scalar}{$mode};
                $prior //= $arg if $category eq 'B' && $change->{sign} eq '-';
                $initial{$mode} = $prior if defined($prior) && $prior ne '' && $prior ne '*';
            }
            $last{$mode} = $change;
            next;
        }
        my $rank = $category eq 'status' && $mode ne 'o';
        next unless $category eq 'D' || (($category eq 'A' || $rank) && defined $arg);
        my $target = $rank ? $self->_fold($arg) : $arg;
        my $key = $category eq 'D' ? $mode : "$mode:$target";
        if (my $previous = $last{$key}) {
            $skip{$previous} = 1;
            $skip{$change} = 1 if $initial{$key} == ($change->{sign} eq '+' ? 1 : 0);
        } else {
            # A leading removal implies prior presence even without a snapshot.
            my $entries = $rank ? $state->{status}{$mode} : $state->{list}{$mode};
            my $known = $category eq 'D' ? $state->{simple}{$mode}
                : $entries && exists $entries->{$target};
            $initial{$key} = ($known || $change->{sign} eq '-') ? 1 : 0;
        }
        $last{$key} = $change;
    }
    return \%skip;
}

sub _correction_commands {
    my ($self, $channel, $change) = @_;
    my ($sign, $mode, $category, $arg) =
        @{$change}{qw(sign mode category arg)};
    my $inverse = $sign eq '+' ? '-' : '+';
    my $state = $self->_state_for($channel);

    if ($category eq 'status' || $category eq 'A') {
        return () unless defined($arg) && $arg ne '';

        # -o is always repaired because +Fullop's invariant is that a present
        # user is an op even when a stale NAMES snapshot did not retain status.
        if ($category eq 'status') {
            return ([ $inverse . $mode, $arg ]);
        }

        my $was_listed = $state->{list}{$mode}{$arg} ? 1 : 0;
        return () if $sign eq '+' && $was_listed;
        return ([ $inverse . $mode, $arg ]);
    }
    if ($category eq 'B') {
        my $previous = exists $change->{initial_arg} ? $change->{initial_arg}
            : $self->_prior_scalar_arg($channel, $mode);
        if ($sign eq '+') {
            return () if defined($previous) && defined($arg) && $previous eq $arg;
            return () unless defined($arg) && $arg ne '';
            my @commands = ([ '-' . $mode, $arg ]);
            push @commands, [ '+' . $mode, $previous ]
                if defined($previous) && $previous ne '';
            return @commands;
        }

        my $restore = defined($previous) && $previous ne '' ? $previous : $arg;
        return () unless defined($restore) && $restore ne '' && $restore ne '*';
        return ([ '+' . $mode, $restore ]);
    }
    if ($category eq 'C') {
        my $previous = exists $change->{initial_arg} ? $change->{initial_arg}
            : $self->_prior_scalar_arg($channel, $mode);
        if ($sign eq '+') {
            return () if defined($previous) && defined($arg) && $previous eq $arg;
            my @commands = ([ '-' . $mode ]);
            push @commands, [ '+' . $mode, $previous ]
                if defined($previous) && $previous ne '';
            return @commands;
        }
        return () unless defined($previous) && $previous ne '';
        return ([ '+' . $mode, $previous ]);
    }

    my $was_set = $state->{simple}{$mode} ? 1 : 0;
    return () if $sign eq '+' && $was_set;
    return ([ $inverse . $mode ]);
}

sub _send {
    my ($self, @args) = @_;
    return $self->{send_cb}->(@args) if $self->{send_cb};
    return 0 unless $self->{bot} && $self->{bot}{irc};
    return $self->{bot}{irc}->send_message(@args);
}

sub _announce {
    my ($self, $channel, $nick) = @_;
    my $text = "$nick: " . DEFAULT_REASON;
    return $self->{announce_cb}->($channel, $text) if $self->{announce_cb};
    return 0 unless $self->{bot};
    require Mediabot::Helpers;
    Mediabot::Helpers::botPrivmsg($self->{bot}, $channel, $text);
    return 1;
}

sub _nicklist {
    my ($self, $channel) = @_;
    return $self->{nicklist_cb}->($channel) if $self->{nicklist_cb};
    return () unless $self->{bot};
    return $self->{bot}->gethChannelsNicksOnChan($channel);
}

sub _channel_id {
    my ($self, $channel) = @_;
    return $self->{channel_id_cb}->($channel) if $self->{channel_id_cb};
    return undef unless $self->{bot};
    my $obj = $self->{bot}{channels}{lc($channel)};
    return eval { $obj->get_id };
}

sub _irc_glob_match {
    my ($pattern, $subject) = @_;
    return 0 unless defined($pattern) && defined($subject) && $pattern ne '';
    my $quoted = quotemeta($pattern);
    $quoted =~ s/\\\*/.*/g;
    $quoted =~ s/\\\?/./g;
    return eval { $subject =~ /^$quoted$/i } ? 1 : 0;
}

sub _trusted_service_patterns {
    my ($self) = @_;
    my $network = lc($self->network_name);
    my @patterns;

    push @patterns, 'X!cservice@undernet.org', 'X!cservice@*.undernet.org'
        if $network =~ /undernet/;
    push @patterns, 'ChanServ!ChanServ@services.libera.chat'
        if $network =~ /(?:libera|solanum)/;

    if ($self->{bot} && $self->{bot}{conf}) {
        my $raw = eval {
            $self->{bot}{conf}->get('fullop.TRUSTED_SERVICE_MASKS')
        } // '';
        push @patterns, grep { $_ ne '' } split /[\s,]+/, $raw;
    }

    return @patterns;
}

sub _delegated_ban_service_masks {
    my ($self) = @_;
    my $network = lc($self->network_name);
    my @masks;

    # Optional custom relays retain the one-shot delegation policy. EpiKnet
    # Cronos has independent service authority and needs no pending token.
    if (defined $self->{delegated_service_masks}) {
        push @masks, @{ $self->{delegated_service_masks} };
    }
    elsif ($self->{bot} && $self->{bot}{conf}) {
        my $raw = eval {
            $self->{bot}{conf}->get('fullop.DELEGATED_BAN_SERVICES')
        } // '';
        for my $entry (grep { $_ ne '' } split /[\s,]+/, $raw) {
            my ($scope, $mask) = split /\|/, $entry, 2;
            next unless defined($scope) && defined($mask);
            next unless lc($scope) eq $network;
            push @masks, $mask;
        }
    }

    my %seen;
    return grep {
        defined($_)
            && $_ =~ /^[^!*?\s|]+![^@*?\s|]+\@[^*?\s|]+$/
            && !$seen{lc($_)}++
    } @masks;
}

# A clock fault invalidates both relay approvals and WHO identities.
# Keep untagged replies isolated until 315 or expiry. After a rollback
# the old deadline may be arbitrarily far ahead of the new clock.
sub _invalidate_timed_evidence {
    my ($self, $now) = @_;
    $self->{pending_delegated_bans} = [];
    # 315 removes op_who before dispatch. A recovered clock must not
    # revive targets that were still waiting for a MODE at the fault.
    for my $state (values %{$self->{channel_state}}) {
        %{$_->{wanted}} = () for @{$state->{finishing_who} || []};
    }
    my $limit = defined($now) ? $now + WHO_TIMEOUT_SECONDS : undef;
    for my $req (values %{$self->{retired_who}},
                 map { $_->{op_who} } values %{$self->{channel_state}}) {
        next unless $req;
        _drain_op_who($req);
        $req->{deadline} = $limit if defined($limit) && $req->{deadline} > $limit;
    }
}

sub _now {
    my ($self) = @_;
    my $now = eval { $self->{now_cb}->() };
    unless (defined($now) && !ref($now) && $now =~ /\A[0-9]+(?:\.[0-9]+)?\z/) {
        $self->_invalidate_timed_evidence(undef);
        return undef;
    }
    if (defined $self->{last_now} && $now < $self->{last_now}) {
        $self->_invalidate_timed_evidence($now);
    }
    $self->{last_now} = 0 + $now;
    return $self->{last_now};
}

sub _delegated_ban_key {
    my ($mask) = @_;
    # Check the actual wire mask, never normalize a wider service change
    # into the exact UID that was authorized by the original ban.
    return undef unless defined($mask) && !ref($mask) && $mask =~ /\A[^\x00-\x20\x7f]{1,255}\z/;
    return undef if Mediabot::ChannelBan->validate_mask($mask);
    return 'ident:' . lc($1) if $mask =~ /\A\*!(~?uid[0-9]+)\@\*\z/i;
    my ($host) = $mask =~ /\@([^@*?]+)\z/;
    return defined($host) ? 'host:' . lc($host) : undef;
}

# Keep the original lookup spelling separate from the IRC-folded match key.
# A cleared weak reference must never match a removed channel or transport.
sub _delegation_current {
    my ($self, $token) = @_;
    my $bot = $self->{bot};
    my $live = $bot && $bot->{channels} && $bot->{channels}{$token->{lookup}};
    my $irc = $bot && $bot->{irc};
    return 0 if exists($token->{original}) && !$token->{original};
    return 0 if exists($token->{irc}) && !$token->{irc};
    return ($token->{original} // 0) == ($live // 0)
        && ($token->{irc} // 0) == ($irc // 0);
}

sub _purge_pending_delegations {
    my ($self, $now) = @_;
    $self->{pending_delegated_bans} = [
        grep { ($_->{expires_at} // -1) >= $now && $self->_delegation_current($_) }
        @{ $self->{pending_delegated_bans} || [] }
    ];
    return scalar @{ $self->{pending_delegated_bans} };
}

sub authorize_delegated_ban {
    my ($self, %args) = @_;
    my $channel = $args{channel};
    my $current = $self->_policy_guard($channel) or return 0;
    return 0 unless $self->enabled($channel);
    return 0 unless $self->_delegated_ban_service_masks;

    my $key = _delegated_ban_key($args{mask});
    return 0 unless defined($key);

    my $now = $self->_now;
    return 0 unless defined($now);
    $self->_purge_pending_delegations($now);

    my $pending = $self->{pending_delegated_bans};
    return 0 unless $current->();
    my $bot = $self->{bot};
    my $original = $bot && $bot->{channels} && $bot->{channels}{lc $channel};
    my $irc = $bot && $bot->{irc};
    my $token = {
        sequence   => ++$self->{delegation_sequence},
        lookup     => lc $channel,
        channel    => $self->_fold($channel),
        target     => $key,
        ban_id     => $args{ban_id},
        expires_at => $now + DELEGATED_BAN_WINDOW_SECONDS,
    };

    weaken($token->{original} = $original) if ref $original;
    weaken($token->{irc} = $irc) if ref $irc;
    shift @$pending while @$pending >= MAX_PENDING_DELEGATED_BANS;
    push @$pending, $token;

    my $id = defined($args{ban_id}) ? " #$args{ban_id}" : '';
    $self->_log(4,
        "Fullop: armed one-shot delegated ban$id on $channel for "
        . DELEGATED_BAN_WINDOW_SECONDS . 's');
    return 1;
}

sub _consume_delegated_ban {
    my ($self, $channel, $prefix, $change, $superseded, $cutoff) = @_;
    $cutoff //= $self->{delegation_sequence};
    return 0 unless defined($change)
        && $change->{sign} eq '+'
        && $change->{mode} eq 'b'
        && $change->{category} eq 'A';

    my %service = map { lc($_) => 1 } $self->_delegated_ban_service_masks;
    return 0 unless defined($prefix) && $service{lc($prefix // '')};

    my $key = _delegated_ban_key($change->{arg});
    return 0 unless defined($key);

    my $now = $self->_now;
    return 0 unless defined($now);
    $self->_purge_pending_delegations($now);

    my $channel_key = $self->_fold($channel);
    my $pending = $self->{pending_delegated_bans};
    for my $idx (0 .. $#$pending) {
        my $token = $pending->[$idx];
        next if $token->{sequence} > $cutoff;
        next unless $token->{channel} eq $channel_key;
        next unless $token->{target} eq $key;
        splice @$pending, $idx, 1;

        $self->_remember_change($channel, $change) unless $superseded && $superseded->($change);
        $self->_log(3,
            "Fullop: accepted one delegated +b on $channel from $prefix");
        if ($self->{bot} && $self->{bot}{metrics}) {
            $self->{bot}{metrics}->inc(
                'mediabot_fullop_delegated_bans_total',
                { channel => $channel },
            );
        }
        return 1;
    }
    return 0;
}

sub _actor_is_privileged {
    my ($self, $message, $channel, $prefix) = @_;

    return 1 if !defined($prefix) || $prefix eq '' || $prefix !~ /!/;
    return $self->{privileged_cb}->($message, $channel, $prefix) ? 1 : 0
        if $self->{privileged_cb};

    my ($nick) = $prefix =~ /^([^!]+)/;
    return 1 if $self->{bot} && eval { $self->{bot}{irc}->is_nick_me($nick) };
    return 1 if grep { _irc_glob_match($_, $prefix) }
                $self->_trusted_service_patterns;

    return 0 unless $self->{bot};
    my $user = eval { $self->{bot}->get_user_from_message($message) };
    return 0 unless $user && eval { $user->is_authenticated };
    return 1 if eval { $user->has_level('Administrator') };

    my $uid = eval { $user->id };
    return 0 unless defined($uid) && $uid ne '';
    my $allowed = eval {
        require Mediabot::Helpers;
        Mediabot::Helpers::checkUserChannelLevel(
            $self->{bot}, $message, $channel, $uid, 75
        );
    };
    return $allowed ? 1 : 0;
}

# Net::Async::IRC may return a pending Future. A completed write confirms
# local delivery only. Keep the Future alive until the callback has run.
sub _checked_write {
    my ($self, $complete, @args) = @_;
    my $write = eval { $self->_send(@args) };
    if (ref($write) && eval { $write->isa('Future') }) {
        $write->on_ready(sub { $complete->($_[0]->is_done) });
        $write->retain unless $write->is_ready;
    } else {
        $complete->($write ? 1 : 0);
    }
    return;
}

sub _channel_write_guard {
    my ($self, $channel, $state, $irc) = @_;
    # Fullop state is reset on rejoin. A channel reload can also replace
    # the configured object without changing the socket or the Fullop state.
    my $original = $self->{bot} && $self->{bot}{channels}{lc $channel};
    my $bound = ref $original;
    weaken($original) if $bound;
    weaken($irc) if ref $irc;
    # A pending WHO stores the guard on the state itself.
    weaken($self);
    weaken($state);
    return sub {
        return 0 unless $self && $state;
        my $live = $self->{channel_state}{$self->_fold($channel)};
        return 0 unless $live && $live == $state;
        if ($bound) {
            my $channel_now = $self->{bot} && $self->{bot}{channels}{lc $channel};
            return 0 unless $original && $channel_now && $channel_now == $original;
        }
        return $self->{send_cb} || ($irc && $self->{bot} && $self->{bot}{irc}
            && $self->{bot}{irc} == $irc && eval { $irc->is_connected });
    };
}

# A sanction can run inside a MODE write. Revoke unsent grants without
# treating the actor as departed, which would cancel the pending KICK.
sub _revoke_sanctioned_ops {
    my ($self, $channel, $state, $nick_key, $mask) = @_;
    my $folded = $self->_fold($channel);
    for my $sweep (@{$self->{op_sweeps} || []}) {
        $sweep->{blocked_ops}{$nick_key} = 1 if $sweep->{channel} eq $folded;
    }
    delete $state->{op_who}{wanted}{$nick_key} if $state->{op_who};
    for my $req (@{$state->{finishing_who} || []}) {
        delete $req->{wanted}{$nick_key};
        next unless defined $mask;  # A fallback KICK applies only to this nick.
        # Another nick can match the same managed ban. Reuse JOIN's UID
        # rules without reloading the ban list for every outgoing batch.
        for my $key (@{$req->{order}}) {
            next unless $req->{wanted}{$key};
            delete $req->{wanted}{$key}
                unless $self->{channel_ban}->permits_auto_op([$mask], @{$req->{identity}{$key}});
        }
    }
}

# Keep the KICK separate from the preceding mask write. Its lifetime
# belongs to this membership, even when two nicks share the same ban.
sub _pending_member_kick {
    my ($state, $key) = @_;
    my $token = $state->{kick_writes} && $state->{kick_writes}{$key};
    return $token && $token->{guard}->() ? $token : undef;
}

sub _write_sanction_kick {
    my ($self, $state, $token, $channel, $nick, $complete) = @_;
    my $key = $self->_fold($nick);
    $state->{kick_writes}{$key} = $token;
    weaken($state);
    $self->_checked_write(sub {
        # A late completion must not release a replacement member's write.
        if ($state && $state->{kick_writes} && ($state->{kick_writes}{$key} // 0) == $token) {
            delete $state->{kick_writes}{$key};
            delete $state->{kick_writes} unless keys %{$state->{kick_writes}};
        }
        $complete->(@_);
    }, 'KICK', undef, $channel, $nick, DEFAULT_REASON);
}

sub _sanction {
    my ($self, $channel, $prefix, $result, $revoked) = @_;
    return 0 unless defined($prefix) && $prefix =~ /\A([^!@\s]+)![^!@\s]+\@[^!@\s]+\z/;
    my $nick = $1;
    # Direct callers start their own membership scope. MODE already tracks
    # departures across policy checks and corrective writes.
    local $self->{op_sweeps} = $self->_op_sweeps($channel) unless $revoked;
    $revoked ||= $self->{op_sweeps}[-1]{revoked};
    my $nick_key = $self->_fold($nick);
    my $irc = $self->{bot} ? $self->{bot}{irc} : undef;
    unless ($self->{send_cb} || ($irc && eval { $irc->is_connected })) {
        $self->_log(1, "Fullop: no connected transport for sanction on $channel");
        return 0;
    }

    my $state = $self->_state_for($channel);
    my $current = $self->_channel_write_guard($channel, $state, $irc);
    my $bans = $self->{channel_ban};
    my $mask = $bans && eval { $bans->mask_from_hostmask($prefix) };
    # A duplicate lookup may fail and trigger a fallback KICK before
    # the original MODE or KICK settles. Match the requested mask because an
    # existing stored ban can cover more than this individual identity.
    my $requested = $mask;
    my $id_channel = $self->_channel_id($channel);
    my ($id, $new, $request_key, $request);
    if ($mask && ($id_channel // '') =~ /\A[1-9][0-9]*\z/) {
        my $targets = $state->{pending_kicks} && $state->{pending_kicks}{$nick_key};
        my $pending = $targets && $targets->{$requested};
        # Only a managed KICK carries the original ban request. A fallback
        # must leave storage available for a later managed sanction.
        my $kick = $state->{kick_writes} && $state->{kick_writes}{$nick_key};
        $pending ||= $kick if $kick && $kick->{ban} && $kick->{requested} eq $requested;
        # Storage and warning callbacks can both re-enter before MODE.
        $request_key = "request:$id_channel:$nick_key!$requested";
        $pending ||= $state->{announcing}{$request_key};
        if ($pending && $pending->{channel_id} eq $id_channel && $pending->{guard}->()) {
            $self->_revoke_sanctioned_ops($channel, $state, $nick_key, $pending->{mask});
            return 0;
        }
        # Until storage confirms a mask, only revoke the actor's grants.
        $request = {
            channel_id => $id_channel,
            guard => sub { !$revoked->{$nick_key} && $current->() },
        };
        local $state->{announcing}{$request_key} = $request;
        my ($inserted, $error) = eval {
            $bans->add_ban(
                id_channel      => $id_channel,
                mask            => $mask,
                ban_level       => 75,
                reason          => DEFAULT_REASON,
                created_by      => undef,
                created_by_nick => 'Mediabot +Fullop',
                expires_seconds => $self->ban_seconds,
                source          => 'fullop',
            );
        };
        if (!$@ && !$error && ($inserted // '') =~ /\A[1-9][0-9]*\z/) {
            $id = $inserted;
            $new = 1;
        } elsif (!$@ && $error && $error =~ /active ban already exists/i) {
            # Apply JOIN's live-window and exact IRCCloud UID rules. Never
            # extend or retire a ban belonging to a previous operation.
            my $row = eval { $bans->active_ban_for_join($id_channel, $prefix) };
            if ($row && ($row->{id_channel_ban} // '') =~ /\A[1-9][0-9]*\z/
                    && ($row->{mask} // '') =~ /\A[^\x00-\x20\x7f]{1,255}\z/) {
                ($id, $mask) = @$row{qw(id_channel_ban mask)};
            }
        }
    }

    # Revoke before announcing, since that callback can finish a WHO.
    return 0 unless $current->();
    if ($id || !$revoked->{$nick_key}) {
        $self->_revoke_sanctioned_ops($channel, $state, $nick_key, $id ? $mask : undef);
    }
    if (my $pending = _pending_member_kick($state, $nick_key)) {
        # A fallback must not suppress a new managed ban.
        return 0 if !$id || ($pending->{ban} // '') eq $id;
    }
    # Warning callbacks can re-enter before MODE owns the stored row.
    # A fallback has no row, so scope it to the folded nick instead.
    my $key = $id ? "ban:$id_channel:$id" : "kick:$nick_key";
    return 0 if $state->{announcing}{$key};
    local $state->{announcing}{$key} = 1;
    if ($id && $self->{pending_ban_writes}{$id_channel}
            && $self->{pending_ban_writes}{$id_channel}{$id}) {
        $self->_log(2, "Fullop: MODE +b already pending for ban #$id on $channel");
        return 0;
    }
    unless ($revoked->{$nick_key}) {
        $request->{mask} = $mask if $id;
        local $state->{announcing}{$request_key} = $request if $id;
        eval { $self->_announce($channel, $nick); 1 }
            or $self->_log(1, "Fullop: warning unavailable on $channel");
    }
    return 0 unless $current->();
    unless ($id) {
        return 0 if $revoked->{$nick_key};
        # Preserve the kick-only fallback when no managed ban can be issued.
        $self->_log(1, "Fullop: refusing unmanaged IRC ban on $channel, attempting KICK only");
        return 0 unless $current->() && !$revoked->{$nick_key};
        return 0 if _pending_member_kick($state, $nick_key);
        $self->_write_sanction_kick($state, { guard => $current }, $channel, $nick, sub {
            $self->_log(1, "Fullop: fallback KICK write failed on $channel") unless $_[0];
        });
        return 0;
    }

    $self->{pending_ban_writes}{$id_channel}{$id} = 1;
    # A ban follows its mask. The subsequent KICK belongs to this membership.
    my $token = {
        channel_id => $id_channel, mask => $mask, guard => $current,
        ban => $id, requested => $requested,
    };
    $state->{pending_kicks}{$nick_key}{$requested} = $token unless $revoked->{$nick_key};
    weaken($state);
    $result ||= {};
    $result->{sanction_pending} = 1;
    $self->_checked_write(sub {
        my ($sent) = @_;
        # Keep the row and membership reserved until rollback returns.
        # A nested sanction must not reuse a rule being deactivated.
        my $live = $current->();
        my $detail = 'existing ban preserved';
        if ($live && !$sent && $new) {
            my ($rows, $error) = eval {
                $bans->mark_removed(
                    id_channel => $id_channel, selector => $id, expected_mask => $mask,
                    removed_by_nick => 'Mediabot +Fullop',
                    remove_reason => 'Fullop MODE +b write failed',
                );
            };
            $detail = !$@ && !$error && ($rows // '') eq '1'
                ? 'new row marked inactive' : 'database correction unconfirmed';
        }
        my $kicks = $state && $state->{pending_kicks};
        my $targets = $kicks && $kicks->{$nick_key};
        my $kick_current = $targets && ($targets->{$requested} // 0) == $token;
        if ($kick_current) {
            delete $targets->{$requested};
            delete $kicks->{$nick_key} unless keys %$targets;
            delete $state->{pending_kicks} unless keys %$kicks;
        }
        delete $self->{pending_ban_writes}{$id_channel}{$id};
        delete $self->{pending_ban_writes}{$id_channel}
            unless keys %{$self->{pending_ban_writes}{$id_channel}};
        unless ($live) {
            delete $result->{sanction_pending};
            $self->_log(1, "Fullop: stale MODE result ignored for ban #$id on $channel");
            return;
        }
        unless ($sent) {
            delete $result->{sanction_pending};
            $self->_log(1, "Fullop: MODE +b write failed on $channel for ban #$id ($detail)");
            return;
        }
        unless ($kick_current) {
            delete $result->{sanction_pending};
            $self->_log(2, "Fullop: membership changed on $channel, skipping KICK for ban #$id");
            return;
        }
        if (_pending_member_kick($state, $nick_key)) {
            delete $result->{sanction_pending};
            return;
        }
        $self->_write_sanction_kick($state, $token, $channel, $nick, sub {
            delete $result->{sanction_pending};
            unless ($current->()) {
                $self->_log(1, "Fullop: stale KICK result ignored for ban #$id on $channel");
                return;
            }
            unless ($_[0]) {
                $self->_log(1, "Fullop: KICK write failed on $channel, preserving ban #$id");
                return;
            }
            $result->{sanctioned} = 1;
            $self->_log(1, "Fullop: MODE +b and KICK sent on $channel for ban #$id");
            if ($self->{bot} && $self->{bot}{metrics}) {
                $self->{bot}{metrics}->inc('mediabot_fullop_sanctions_total', { channel => $channel });
            }
        });
    }, 'MODE', undef, $channel, '+b', $mask);
    return $result->{sanctioned} ? 1 : 0;
}

# Keep a multi-write correction ordered. Only the complete sequence earns
# a correction metric. Each successful step can update the local mode cache.
sub _write_correction {
    my ($self, $job, $index) = @_;
    my ($channel, $state, $slot, $result, $mode) = @$job{qw(channel state slot result mode)};
    my $command = $job->{commands}[$index];
    my $token = {};
    $state->{pending_corrections}{$slot} = $token;
    $self->_checked_write(sub {
        my ($sent) = @_;
        my $pending = $state->{pending_corrections};
        my $current = $pending && $pending->{$slot} && $pending->{$slot} == $token;
        if ($current) {
            delete $pending->{$slot};
            delete $state->{pending_corrections} unless keys %$pending;
        }
        my $valid = $current && $job->{guard}->();
        if ($sent && $valid) {
            $self->_remember_change($channel, $_) for $self->parse_mode_changes(@$command);
            if ($index + 1 < @{$job->{commands}}) {
                $self->_write_correction($job, $index + 1);
                return;
            }
            $result->{corrected} += scalar @{$job->{commands}};
            if ($self->{bot} && $self->{bot}{metrics}) {
                $self->{bot}{metrics}->inc('mediabot_fullop_corrections_total',
                    { channel => $channel, mode => $mode });
            }
        } else {
            my $why = $sent ? 'superseded' : 'write failed';
            # Never include mode arguments (especially channel keys).
            $self->_log(1, "Fullop: correction $why on $channel for mode $mode");
        }
        delete $result->{corrections_pending} unless --$result->{corrections_pending};
    }, 'MODE', undef, $channel, @$command);
}

# Bind the decision before enabled() can call out. Do not allocate a
# channel state just to check policy on a disabled or retired channel.
sub _policy_guard {
    my ($self, $channel) = @_;
    return unless defined($channel) && $channel =~ /^[#&!+]/;
    my $states = $self->{channel_state};
    my $key = $self->_fold($channel);
    my $state = $states->{$key};
    my $bot = $self->{bot};
    my $irc = $bot && $bot->{irc};
    my $original = $bot && $bot->{channels} && $bot->{channels}{lc $channel};
    return sub {
        return 0 unless $states == $self->{channel_state}
            && ($state // 0) == ($states->{$key} // 0)
            && ($bot // 0) == ($self->{bot} // 0);
        return 1 unless $bot;
        my $live = $bot->{channels} && $bot->{channels}{lc $channel};
        return ($irc // 0) == ($bot->{irc} // 0) && ($original // 0) == ($live // 0);
    };
}

sub _op_policy_current {
    my ($self, $channel) = @_;
    my $current = $self->_policy_guard($channel) or return 0;
    return $self->enabled($channel) && $current->();
}

sub handle_mode {
    my ($self, %args) = @_;
    # Policy callbacks can arm a later reply within the same clock tick.
    # All changes in this MODE share the same authorization boundary.
    my $cutoff = $self->{delegation_sequence};
    my $channel     = $args{channel};
    my $message     = $args{message};
    my $prefix      = defined($args{prefix}) ? $args{prefix}
                    : eval { $message->prefix };
    my $mode_string = $args{mode_string};
    my @mode_args   = @{ $args{mode_args} || [] };

    local $self->{op_sweeps} = $self->_op_sweeps($channel);
    my $decision = $self->{op_sweeps}[-1]{mode_decision} = {};
    my $current = $self->_policy_guard($channel);
    return { enabled => 0, corrected => 0, sanctioned => 0, delegated => 0 }
        unless $current && $self->enabled($channel) && $current->();

    my @changes = $self->parse_mode_changes($mode_string, @mode_args);
    return { enabled => 1, corrected => 0, sanctioned => 0, delegated => 0 }
        unless @changes;

    $self->_supersede_mode_decisions($channel, $decision, @changes);
    my $superseded = sub {
        my ($change) = @_;
        return 0 unless %$decision;
        my $slot = $self->_correction_slot($change);
        # A 324 replaces flags and parameters, not member or list modes.
        return ($decision->{snapshot} && length($slot) == 1) || $decision->{slots}{$slot};
    };
    my $network_service = $self->_is_epiknet_service_actor($prefix);
    my $privileged = $network_service || $self->_actor_is_privileged($message, $channel, $prefix);
    return { enabled => 1, corrected => 0, sanctioned => 0, delegated => 0 }
        unless $current->();
    my $revoked = $self->{op_sweeps}[-1]{revoked};
    if ($privileged) {
        $self->_remember_change($channel, $_, $revoked) for grep { !$superseded->($_) } @changes;
        if ($network_service) {
            my $modes = join('', map { $_->{sign} . $_->{mode} } @changes);
            $self->_log(3,
                "Fullop: accepted network service $prefix on $channel modes=$modes");
        }
        return {
            enabled => 1, privileged => 1, corrected => 0,
            sanctioned => 0, delegated => 0,
        };
    }

    # +o is allowed and -o is protected, so inspect both before splitting.
    # A final deop always needs one repair, even without cached status.
    my %last_op;
    for my $change (@changes) {
        next unless $change->{category} eq 'status' && $change->{mode} eq 'o';
        my $key = $self->_fold($change->{arg});
        $last_op{$key}{intermediate_op} = 1 if $last_op{$key};
        $last_op{$key} = $change;
    }
    my (@protected, @delegated);
    for my $change (@changes) {
        if (!$self->_is_protected_change($change)) {
            next if $change->{intermediate_op};
            $self->_remember_change($channel, $change, $revoked) unless $superseded->($change);
        }
        elsif ($self->_consume_delegated_ban($channel, $prefix, $change, $superseded, $cutoff)) {
            push @delegated, $change;
        }
        else {
            push @protected, $change;
        }
    }

    return {
        enabled => 1, corrected => 0, sanctioned => 0,
        delegated => scalar(@delegated),
    }
        unless @protected;

    my $result = {
        enabled    => 1,
        corrected  => 0,
        protected  => scalar(@protected),
        sanctioned => 0,
        delegated  => scalar(@delegated),
    };
    my $irc = $self->{bot} ? $self->{bot}{irc} : undef;
    unless ($self->{send_cb} || ($irc && eval { $irc->is_connected })) {
        $self->_log(1, "Fullop: disconnected, skipping corrections on $channel");
        return $result;
    }
    my $state = $self->_state_for($channel);
    my $guard = $self->_channel_write_guard($channel, $state, $irc);
    # An authorized +b can already undo an earlier -b in the same MODE.
    # Include it in wire order, but dispatch only protected changes.
    my $skip = $self->_redundant_repairs($state, @delegated ? @changes : @protected);
    for my $change (@protected) {
        return $result unless $guard->();
        next if $superseded->($change);
        # Policy checks and earlier repairs can outlive a nick's membership.
        next if $change->{category} eq 'status'
            && $revoked->{$self->_fold($change->{arg})};
        $self->_supersede_correction($state, $change);
        next if $change->{intermediate_op} || $skip->{$change};
        my @commands = $self->_correction_commands($channel, $change);
        unless (@commands) {
            $self->_log(4,
                "Fullop: protected $change->{sign}$change->{mode} on $channel required no reconstructable mode change");
            next;
        }
        ++$result->{corrections_pending};
        $self->_write_correction({
            channel => $channel, state => $state, guard => $guard, result => $result,
            mode => $change->{mode}, slot => $self->_correction_slot($change),
            commands => \@commands,
        }, 0);
    }
    $self->_sanction($channel, $prefix, $result, $revoked) if $guard->();
    return $result;
}

sub _op_batch_fits {
    my ($channel, @nicks) = @_;
    my $message = Protocol::IRC::Message->new(
        'MODE', undef, $channel, '+' . ('o' x @nicks), @nicks,
    );
    return _irc_wire_bytes($message->stream_to_line . "\r\n") <= 512;
}

sub _op_transport_current {
    my ($self, $irc) = @_;
    return 1 if $self->{send_cb};
    return $irc && $self->{bot} && $self->{bot}{irc}
        && $self->{bot}{irc} == $irc && eval { $irc->is_connected };
}

sub _write_op_batch {
    my ($self, $channel, $state, $guard, $available, $deadline, @targets) = @_;
    # Policy lookups and earlier writes can outlive the WHO timeout.
    if (defined $deadline) {
        my $now = $self->_now;
        return 0 unless defined($now) && $now < $deadline;
    }
    # A previous MODE write can synchronously invalidate later targets.
    @targets = grep { $available->($self->_fold($_)) } @targets;
    return 0 unless @targets;
    # The completion owns the guard. Pending targets must not retain
    # their own channel state through the guard closure.
    my $token = { guard => $guard };
    weaken($token->{guard});
    my @keys = map { $self->_fold($_) } @targets;
    $state->{pending_ops}{$_} = $token for @keys;
    my $mapping = $self->{casemapping};
    my $completed = 0;
    $self->_checked_write(sub {
        my ($sent) = @_;
        for my $key (@keys) {
            delete $state->{pending_ops}{$key}
                if $state->{pending_ops}{$key} && $state->{pending_ops}{$key} == $token;
        }
        delete $state->{pending_ops} unless keys %{$state->{pending_ops}};
        return unless $mapping eq $self->{casemapping} && $guard->();
        my $count = scalar @targets;
        if ($sent) {
            $completed = $count;
        } else {
            $self->_log(1, "Fullop: +o write failed on $channel for $count target(s)");
        }
        my $metrics = $self->{bot} && $self->{bot}{metrics};
        if ($metrics && $metrics->can('add')) {
            $metrics->add('mediabot_fullop_op_targets_total', $count,
                {channel => $channel, result => $sent ? 'sent' : 'failed'});
        }
    }, 'MODE', undef, $channel, '+' . ('o' x @targets), @targets);
    # Keep the numeric API: pending writes contribute only to the eventual
    # metric. Actual op status is learned from the server, never inferred.
    return $completed;
}

# Membership writes are independent of Fullop batches and their metrics.
# Only suppress a second grant on the original channel and transport.
sub track_membership_op {
    my ($self, $channel, $nick, $write) = @_;
    return unless blessed($write) && $write->isa('Future') && !$write->is_ready;
    my $irc = $self->{bot} && $self->{bot}{irc} or return;
    my $state = $self->_state_for($channel);
    my $key = $self->_fold($nick);
    my $token = $state->{membership_ops}{$key} = {
        irc => $irc, guard => $self->_channel_write_guard($channel, $state, $irc),
    };
    weaken($token->{irc});
    weaken($state);
    $write->on_ready(sub {
        return unless $state && $state->{membership_ops}
            && ($state->{membership_ops}{$key} // 0) == $token;
        delete $state->{membership_ops}{$key};
        delete $state->{membership_ops} unless keys %{$state->{membership_ops}};
    });
    return;
}

sub _send_op_batches {
    my ($self, $channel, @nicks) = @_;
    my $scope = $self->{op_sweeps}[-1];
    return $self->_send_current_ops($channel, sub {
        !$scope->{revoked}{$_[0]} && !$scope->{blocked_ops}{$_[0]}
    }, undef, @nicks);
}

sub _send_current_ops {
    my ($self, $channel, $eligible, $deadline, @nicks) = @_;
    my $irc = $self->{bot} ? $self->{bot}{irc} : undef;
    return 0 unless $self->_op_transport_current($irc);
    my $state = $self->_state_for($channel);
    my %seen;
    # Keep pending targets out of the initial packing, then check live
    # state again before each write. Earlier batches can start new grants.
    my $available = sub {
        my ($key) = @_;
        my $pending = $state->{pending_ops} && $state->{pending_ops}{$key};
        return 0 if $pending && $pending->{guard} && $pending->{guard}->();
        my $op = $state->{membership_ops} && $state->{membership_ops}{$key};
        return 0 if $op && $op->{irc} && $irc && $op->{irc} == $irc && $op->{guard}->();
        return !$eligible || $eligible->($key);
    };
    @nicks = grep {
        defined($_) && !ref($_) && $_ =~ /\A[^\s,\x00\x7f]+\z/
            && do {
                my $key = $self->_fold($_);
                !$seen{$key}++ && $available->($key);
            }
    } @nicks;
    return 0 unless @nicks;

    my $guard = $self->_channel_write_guard($channel, $state, $irc);
    my $batch = $self->{max_modes} || 4;
    $batch = 4 if $batch < 1 || $batch > 20;
    my $sent = 0;
    my $mapping = $self->{casemapping};

    # MODES limits changes, not serialized bytes. Keep whole nicknames and
    # include the transport's trailing-argument marker and CRLF in the budget.
    my @slice;
    for my $nick (@nicks) {
        unless (_op_batch_fits($channel, $nick)) {
            $self->_log(1, 'Fullop: op target exceeds the IRC line budget; skipped');
            next;
        }
        if (@slice && (@slice >= $batch || !_op_batch_fits($channel, @slice, $nick))) {
            $sent += $self->_write_op_batch($channel, $state, $guard, $available, $deadline, @slice);
            @slice = ();
            return $sent unless $mapping eq $self->{casemapping} && $guard->();
        }
        push @slice, $nick;
    }
    $sent += $self->_write_op_batch($channel, $state, $guard, $available, $deadline, @slice) if @slice;
    return $sent;
}

sub handle_join {
    my ($self, $channel, $nick, %opts) = @_;
    return 0 if $opts{banned};
    # A departure or nick change during policy lookup ends this JOIN.
    # A nested rejoin gets its own scope, even for the same folded nick.
    local $self->{op_sweeps} = $self->_op_sweeps($channel);
    return 0 unless $self->_op_policy_current($channel);
    return $self->_send_op_batches($channel, $nick);
}

# PART/KICK end one membership, QUIT ends all of them. A JOIN alone
# may overlap a NAMES batch for the same membership, so keep its guard.
sub forget_departed_op {
    my ($self, $channel, $nick) = @_;
    return unless defined $nick;
    my $key = $self->_fold($nick);
    my @states = defined($channel) ? ($self->{channel_state}{$self->_fold($channel)})
        : values %{$self->{channel_state}};
    for my $state (@states) {
        next unless $state && $state->{pending_ops};
        delete $state->{pending_ops}{$key};
        delete $state->{pending_ops} unless keys %{$state->{pending_ops}};
    }
}

# A nickname can be reused before the server finishes WHO. Drop that
# candidate and let a new JOIN perform its own live ban check.
sub forget_op_candidate {
    my ($self, $channel, @nicks) = @_;
    $self->_forget_candidates($channel, 0, undef, @nicks);
}

sub handle_nick {
    my ($self, $old, $new) = @_;
    # Even a spelling change invalidates WHO evidence, but an equivalent
    # nickname is still covered by the same outstanding MODE writes.
    my $same = defined($old) && defined($new) && $self->_fold($old) eq $self->_fold($new);
    $self->forget_departed_op(undef, $old) unless $same;
    $self->_forget_candidates(undef, $same, $new, $old);
}

sub _forget_candidates {
    my ($self, $channel, $keep_membership, $rename_to, @nicks) = @_;
    push @nicks, $rename_to if defined $rename_to;
    my @keys = map { $self->_fold($_) } grep { defined } @nicks;
    return unless @keys;
    # Policy and nicklist callbacks can run before a channel state exists.
    for my $sweep (@{$self->{op_sweeps} || []}) {
        next if defined($channel) && $self->_fold($channel) ne $sweep->{channel};
        $sweep->{revoked}{$_} = 1 for @keys;
    }
    my @states = defined($channel) ? ($self->{channel_state}{$self->_fold($channel)})
        : values %{$self->{channel_state}};
    for my $state (@states) {
        next unless $state;
        # Only an explicit NICK carries observed ranks to another spelling.
        # Clear both keys before restoring the original member's ranks.
        if (keys %{$state->{status}}) {
            for my $members (values %{$state->{status}}) {
                my $carry = defined($rename_to) && defined($nicks[0]) && exists $members->{$keys[0]};
                delete @$members{@keys};
                $members->{$keys[-1]} = $rename_to if $carry;
            }
        }
        next unless $state->{op_who} || $state->{finishing_who}
            || $state->{membership_ops} || $state->{pending_kicks} || $state->{kick_writes}
            || $state->{pending_corrections};
        my $request = $state->{op_who};
        for my $key (@keys) {
            # Invalidate status writes only. A list mask may resemble a nick.
            if (my $pending = $state->{pending_corrections}) {
                delete $pending->{$_ . ':' . $key} for keys %{$self->{prefix_modes}};
                delete $state->{pending_corrections} unless keys %$pending;
            }
            if (my $writes = $state->{kick_writes}) {
                delete $writes->{$key};
                delete $state->{kick_writes} unless keys %$writes;
            }
            if (my $kicks = $state->{pending_kicks}) {
                delete $kicks->{$key};
                delete $state->{pending_kicks} unless keys %$kicks;
            }
            if (!$keep_membership && $state->{membership_ops}) {
                delete $state->{membership_ops}{$key};
                delete $state->{membership_ops} unless keys %{$state->{membership_ops}};
            }
            delete $_->{wanted}{$key} for @{$state->{finishing_who} || []};
            next unless $request;
            delete $request->{wanted}{$key};
            delete $request->{identity}{$key};
        }
    }
}

sub _op_masks {
    my ($self, $channel) = @_;
    my $masks = eval { $self->{channel_ban}->live_op_masks($self->_channel_id($channel)) };
    return $masks if ref($masks) eq 'ARRAY';
    $self->_log(1, "Fullop: ban lookup unavailable on $channel, skipping op sweep");
    return;
}

# Separate nested sweeps so a new membership can qualify independently.
sub _op_sweeps {
    my ($self, $channel) = @_;
    return [@{$self->{op_sweeps} || []}, { channel => $self->_fold($channel), revoked => {} }];
}

sub sweep_channel {
    my ($self, $channel, @nicks) = @_;
    local $self->{op_sweeps} = $self->_op_sweeps($channel);
    return 0 unless $self->_op_policy_current($channel);
    my $irc = $self->{bot} ? $self->{bot}{irc} : undef;
    return 0 unless $self->_op_transport_current($irc);
    my $state = $self->_state_for($channel);
    my $guard = $self->_channel_write_guard($channel, $state, $irc);
    return $self->_sweep_enabled_channel($channel, $state, $irc, $guard, @nicks);
}

# Activation and standalone sweeps share one policy decision and channel
# binding. A nicklist provider may reload the channel before returning.
sub _sweep_enabled_channel {
    my ($self, $channel, $state, $irc, $guard, @nicks) = @_;
    my $scope = $self->{op_sweeps}[-1];
    unless (@nicks) {
        @nicks = $self->_nicklist($channel);
        return 0 unless @nicks && $guard->();
    }
    my $masks = $self->_op_masks($channel);
    return 0 unless $guard->();
    unless ($masks && @$masks) {
        _drain_op_who($state->{op_who});
        return 0 unless $masks;
        return $self->_send_op_batches($channel, @nicks);
    }

    my $now = $self->_now;
    return 0 unless defined $now;
    # Either the original or the new mapping can identify a delayed row.
    for my $req (values %{$self->{retired_who}}) {
        if (!$irc || $req->{irc} != $irc || $now >= $req->{deadline}) {
            delete $self->{retired_who}{$req->{channel}};
            next;
        }
        return 0 if $self->_fold($req->{channel}) eq $self->_fold($channel)
            || fold_irc($channel, $req->{mapping}) eq $req->{key};
    }
    my %wanted = map { $_ => 1 } grep { !$scope->{revoked}{$_} && !$scope->{blocked_ops}{$_} }
        map { $self->_fold($_) }
        grep { defined($_) && !ref($_) && /\A[^,\s!@*?\x00\x7f]+\z/ } @nicks;
    my $old = $state->{op_who};
    if ($old && $old->{deadline} > $now && $old->{irc} == $irc
            && $old->{mapping} eq $self->{casemapping}) {
        # Coalesce repeated NAMES. Never import new identities into an
        # older request or resurrect a candidate invalidated by a departure.
        delete $old->{wanted}{$_} for grep { !$wanted{$_} } keys %{$old->{wanted}};
        return 0;
    }
    delete $state->{op_who};
    return 0 unless $irc && keys %wanted;
    my $request = $state->{op_who} = {
        guard => $guard, channel => $channel, key => $self->_fold($channel),
        irc => $irc, mapping => $self->{casemapping}, deadline => $now + WHO_TIMEOUT_SECONDS,
        wanted => \%wanted, identity => {}, order => [],
    };
    $self->_checked_write(sub {
        # A rejoin can move this request to a fresh state while writing.
        my $live = $self->{channel_state}{$self->_fold($channel)};
        my $retired = $self->{retired_who}{$channel};
        if ($retired && $retired == $request) {
            if ($_[0]) { $request->{sent} = 1 }
            else { delete $self->{retired_who}{$channel} }
            return;
        }
        return unless $live && $live->{op_who} && $live->{op_who} == $request;
        if ($_[0]) {
            $request->{sent} = 1;
            return;
        }
        delete $live->{op_who};
        $self->_log(1, "Fullop: WHO write failed on $channel, skipping op sweep");
    }, 'WHO', undef, $channel);
    return 0;
}

sub expire_op_who {
    my ($self) = @_;
    my $now = $self->_now;
    for my $req (values %{$self->{retired_who}}) {
        delete $self->{retired_who}{$req->{channel}}
            if (defined($now) && $now >= $req->{deadline})
            || !$self->_op_transport_current($req->{irc});
    }
    for my $state (values %{$self->{channel_state}}) {
        my $req = $state->{op_who} or next;
        delete $state->{op_who} if (defined($now) && $now >= $req->{deadline})
            || !$self->_op_transport_current($req->{irc});
    }
}

sub op_who_numeric {
    my ($self, $irc, $code, $recipient, $channel, $ident, $host, $server, $nick) = @_;
    return 0 unless defined($channel) && length($recipient // '');
    # Match the terminator under the rules used to issue that request.
    if ($code == 315 && $irc) {
        for my $old (values %{$self->{retired_who}}) {
            next unless $old->{sent} && $old->{irc} == $irc
                && fold_irc($channel, $old->{mapping}) eq $old->{key}
                && $self->_op_transport_current($irc)
                && $self->_fold($recipient) eq $self->_fold($irc->nick);
            delete $self->{retired_who}{$old->{channel}};
            return 0;
        }
    }
    my $state = $self->{channel_state}{$self->_fold($channel)} or return 0;
    my $req = $state->{op_who} or return 0;
    return 0 unless $req->{sent} && $irc && $req->{irc} == $irc && $self->_op_transport_current($irc)
        && $self->_fold($recipient) eq $self->_fold($irc->nick);
    my $now = $self->_now;
    if ((defined($now) && $now >= $req->{deadline}) || $req->{mapping} ne $self->{casemapping}) {
        delete $state->{op_who};
        return 0;
    }
    # WHO has no request ID. Drain stale replies through 315 or timeout
    # so a repeated NAMES cannot attach them to a replacement channel.
    if ($req->{stale} || !$req->{guard}->()) {
        _drain_op_who($req);
        delete $state->{op_who} if $code == 315;
        return 0;
    }
    if ($code == 352) {
        return 0 unless defined $nick;
        my $key = $self->_fold($nick);
        return 0 unless $req->{wanted}{$key};
        # A newer WHO can run between MODE batches of an older completion.
        # Its row supersedes the older identity even if the new check fails.
        delete $_->{wanted}{$key} for @{$state->{finishing_who} || []};
        if (exists $req->{identity}{$key}) {
            delete $req->{wanted}{$key};
            return 0;
        }
        $req->{identity}{$key} = [$nick, $ident, $host];
        push @{$req->{order}}, $key;
        return 0;
    }
    return 0 unless $code == 315;
    delete $state->{op_who};
    # NAMES alone is insufficient. A JOIN, departure or duplicate WHO
    # row can also invalidate an identity already recorded in order.
    return 0 unless any { $req->{wanted}{$_} } @{$req->{order}};
    # Consume 315 once, but let membership events revoke evidence until
    # dispatch ends. Nested completions must also invalidate outer grants.
    local $state->{finishing_who} = [@{$state->{finishing_who} || []}, $req];
    return 0 unless $self->enabled($channel) && $req->{guard}->();
    return 0 unless any { $req->{wanted}{$_} } @{$req->{order}};
    my $masks = $self->_op_masks($channel) or return 0;
    my @safe;
    for my $key (@{$req->{order}}) {
        next unless $req->{wanted}{$key};
        my $identity = $req->{identity}{$key};
        push @safe, $identity->[0] if $self->{channel_ban}->permits_auto_op($masks, @$identity);
    }
    return 0 unless $req->{guard}->();
    return $self->_send_current_ops($channel, sub { $req->{wanted}{$_[0]} }, $req->{deadline}, @safe);
}

sub activate_channel {
    my ($self, $channel, %opts) = @_;
    local $self->{op_sweeps} = $self->_op_sweeps($channel);
    return 0 unless $self->_op_policy_current($channel);

    my $irc = $self->{bot} ? $self->{bot}{irc} : undef;
    return 0 unless $self->_op_transport_current($irc);
    my $state = $self->_state_for($channel);
    my $guard = $self->_channel_write_guard($channel, $state, $irc);
    my $swept = $self->_sweep_enabled_channel($channel, $state, $irc, $guard);
    if (!exists($opts{query_mode}) || $opts{query_mode}) {
        return $swept unless $guard->();
        $self->_send('MODE', undef, $channel);
    }
    $self->_send('NAMES', undef, $channel) if $opts{refresh_names} && $guard->();
    return $swept;
}

1;

__END__

=head1 NAME

Mediabot::Fullop - network-aware open-channel protection for +Fullop

=head1 POLICY

Every joiner is opped.  An unprivileged MODE that can restrict joins or speech,
remove an official exception, remove an op, or alter a higher status is reversed.
The actor is then banned and kicked for ten minutes.  Raw KICK remains outside
this module by design.  Exemptions require an authenticated global Administrator
or a channel access of at least 75.
EpiKnet's exact Cronos service identity is trusted for network-service MODE
actions, including independent BotServ FANTASY bans, unbans and member ranks.

=cut
