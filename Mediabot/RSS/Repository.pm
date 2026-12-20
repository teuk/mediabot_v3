package Mediabot::RSS::Repository;

use strict;
use warnings;
use Mediabot::IRC::Target qw(is_channel);
use utf8;

use Digest::SHA qw(sha256_hex);
use Mediabot::RSS qw(canonical_feed_url normalize_feed_label);
use Mediabot::RSS::Exclusions qw(MAX_RULES);

sub new {
    my ($class, %args) = @_;
    die "dbh is required" unless $args{dbh};
    return bless { dbh => $args{dbh} }, $class;
}

sub dbh { $_[0]->{dbh} }

# MB1080: a failed/partial cursor is not an empty or successful RSS result.
# Decide the read status before finish can clear DBI's error, and never expose
# raw driver exceptions through the repository's public error text.
sub _read_rows {
    my ($self, $label, $sql, @bind) = @_;
    my ($sth, @rows);
    my $stage = 'prepare';
    my $ok = eval {
        $sth = $self->dbh->prepare($sql) or die "prepare failed\n";
        $stage = 'execute';
        $sth->execute(@bind) or die "execute failed\n";
        $stage = 'fetch';
        while (my $row = $sth->fetchrow_hashref) { push @rows, { %$row } }
        die "fetch failed\n" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    die "RSS $label $stage failed\n" unless $ok;
    return \@rows;
}

sub channel_id {
    my ($self, $channel) = @_;
    return undef unless is_channel($channel);
    my $rows = $self->_read_rows('channel lookup',
        'SELECT id_channel FROM CHANNEL WHERE name = ? LIMIT 1', $channel);
    return @$rows ? $rows->[0]{id_channel} : undef;
}

# An account with table-level grants can get 1142 before MariaDB checks if
# the optional table exists. Both cases leave the feature unavailable.
sub exclusion_rules {
    my ($self, $id_channel) = @_;
    die "Invalid RSS exclusion channel id\n"
        unless defined($id_channel) && $id_channel =~ /\A[0-9]+\z/;
    my $dbh = $self->dbh;
    local $dbh->{RaiseError} = 1;
    local $dbh->{PrintError} = 0;
    my $rows = eval {
        $dbh->selectall_arrayref(q{
            SELECT id_rss_exclusion, pattern FROM RSS_EXCLUSION
             WHERE id_channel = ? ORDER BY id_rss_exclusion LIMIT ?
        }, { Slice => {} }, $id_channel, MAX_RULES + 1);
    };
    unless ($rows) {
        my $state = $dbh->state // '';
        return undef if $state eq '42S02' || ($state eq '42000' && ($dbh->err // 0) == 1142);
        die "RSS exclusion read failed\n";
    }
    die "RSS exclusion limit exceeded in database\n" if @$rows > MAX_RULES;
    return $rows;
}

sub add_exclusion {
    my ($self, $id_channel, $pattern) = @_;
    my $dbh = $self->dbh;
    local $dbh->{RaiseError} = 1;
    local $dbh->{PrintError} = 0;
    die "RSS exclusion add requires AutoCommit\n" unless $dbh->{AutoCommit};
    $dbh->begin_work or die "RSS exclusion transaction failed\n";
    my $result = eval {
        # Serialize rule additions for this channel, including its first rule.
        my ($locked) = $dbh->selectrow_array(
            'SELECT id_channel FROM CHANNEL WHERE id_channel = ? FOR UPDATE',
            undef, $id_channel);
        die "RSS exclusion channel unavailable\n" unless defined $locked;
        my $rows = $self->exclusion_rules($id_channel);
        my $outcome;
        if (!defined $rows) {
            $outcome = { status => 'unavailable' };
        }
        elsif (my ($existing) = grep { $_->{pattern} eq $pattern } @$rows) {
            $outcome = { status => 'exists', id => $existing->{id_rss_exclusion} };
        }
        elsif (@$rows >= MAX_RULES) {
            $outcome = { status => 'full' };
        }
        else {
            my $count = $dbh->do('INSERT INTO RSS_EXCLUSION (id_channel, pattern) VALUES (?, ?)',
                undef, $id_channel, $pattern);
            # A zero-row success can leave a previous insert ID on the handle.
            die "RSS exclusion insert failed\n" unless defined($count) && "$count" eq '1' && !$dbh->err;
            my $id = $dbh->last_insert_id(undef, undef, 'RSS_EXCLUSION', 'id_rss_exclusion');
            die "RSS exclusion ID unavailable\n" unless defined $id && $id > 0;
            $outcome = { status => 'added', id => $id };
        }
        $dbh->commit or die "RSS exclusion commit failed\n";
        $outcome;
    };
    unless ($result) {
        eval { $dbh->rollback };
        die "RSS exclusion insert failed\n";
    }
    return $result;
}

sub delete_exclusion {
    my ($self, $id_channel, $id) = @_;
    my $dbh = $self->dbh;
    die "RSS exclusion delete requires AutoCommit\n" unless $dbh->{AutoCommit};
    return undef unless defined $self->exclusion_rules($id_channel);
    my $affected = $dbh->do(q{
        DELETE FROM RSS_EXCLUSION WHERE id_channel = ? AND id_rss_exclusion = ?
    }, undef, $id_channel, $id);
    die "RSS exclusion delete failed\n" unless defined($affected) && !$dbh->err;
    return 1 if "$affected" eq '1';
    die "RSS exclusion delete unconfirmed\n" unless "$affected" eq '0E0' || "$affected" eq '0';

    # Confirm absence in the same channel without repeating the DELETE.
    my $remaining = $self->exclusion_rules($id_channel);
    die "RSS exclusion delete unconfirmed\n"
        if !defined($remaining) || grep { $_->{id_rss_exclusion} == $id } @$remaining;
    return 0;
}

sub list_feeds {
    my ($self, $channel) = @_;
    return $self->_read_rows('list', q{
        SELECT rf.id_rss_feed, rf.id_channel, c.name AS channel, rf.label, rf.url,
               rf.enabled, rf.poll_interval, rf.announce_limit, rf.last_poll_at,
               rf.last_success_at, rf.last_error_at, rf.last_error,
               COUNT(ri.id_rss_item) AS item_count,
               SUM(CASE WHEN ri.announced_at IS NULL AND ri.url <> ''
                        THEN 1 ELSE 0 END) AS pending_count,
               MAX(CASE WHEN rf.last_poll_at IS NULL THEN 0
                        ELSE GREATEST(0, TIMESTAMPDIFF(SECOND, NOW(),
                             TIMESTAMPADD(SECOND, rf.poll_interval, rf.last_poll_at)))
                   END) AS next_poll_in
          FROM RSS_FEED rf
          JOIN CHANNEL c ON c.id_channel = rf.id_channel
          LEFT JOIN RSS_ITEM ri ON ri.id_rss_feed = rf.id_rss_feed
         WHERE c.name = ?
         GROUP BY rf.id_rss_feed, rf.id_channel, c.name, rf.label, rf.url,
                  rf.enabled, rf.poll_interval, rf.announce_limit, rf.last_poll_at,
                  rf.last_success_at, rf.last_error_at, rf.last_error
         ORDER BY rf.label
    }, $channel);
}

sub get_feed {
    my ($self, $channel, $label) = @_;
    $label = normalize_feed_label($label);
    return undef unless defined $label;
    my $rows = $self->_read_rows('get', q{
        SELECT rf.id_rss_feed, rf.id_channel, c.name AS channel, rf.label, rf.url,
               rf.url_hash, rf.enabled, rf.poll_interval, rf.announce_limit,
               rf.etag, rf.last_modified, rf.last_poll_at, rf.last_success_at,
               rf.last_error_at, rf.last_error, rf.created_by, rf.created_by_nick,
               rf.created_at, rf.updated_at,
               COUNT(ri.id_rss_item) AS item_count,
               SUM(CASE WHEN ri.announced_at IS NULL AND ri.url <> ''
                        THEN 1 ELSE 0 END) AS pending_count,
               MAX(CASE WHEN rf.last_poll_at IS NULL THEN 0
                        ELSE GREATEST(0, TIMESTAMPDIFF(SECOND, NOW(),
                             TIMESTAMPADD(SECOND, rf.poll_interval, rf.last_poll_at)))
                   END) AS next_poll_in
          FROM RSS_FEED rf
          JOIN CHANNEL c ON c.id_channel = rf.id_channel
          LEFT JOIN RSS_ITEM ri ON ri.id_rss_feed = rf.id_rss_feed
         WHERE c.name = ? AND rf.label = ?
         GROUP BY rf.id_rss_feed, rf.id_channel, c.name, rf.label, rf.url,
                  rf.url_hash, rf.enabled, rf.poll_interval, rf.announce_limit,
                  rf.etag, rf.last_modified, rf.last_poll_at, rf.last_success_at,
                  rf.last_error_at, rf.last_error, rf.created_by, rf.created_by_nick,
                  rf.created_at, rf.updated_at
         LIMIT 1
    }, $channel, $label);
    return $rows->[0];
}

# Capture the DBI error before finish clears it. Never propagate driver text
# (which can include a feed URL) to the command log.
sub _feed_write {
    my ($dbh, $operation, $sql, @bind) = @_;
    my ($sth, $count);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $count = $sth->execute(@bind);
        defined($count) && !$sth->err;
    };
    my $error = $@;
    my $duplicate = !$ok && $operation eq 'add' && $sth &&
        (($sth->err // 0) == 1062 || ($error || $sth->errstr || '') =~ /Duplicate entry|UNIQUE constraint failed/i);
    my $finished = $sth && eval { $sth->finish };
    die "RSS duplicate entry\n" if $duplicate && $finished;
    die "RSS $operation failed\n" unless $ok && $finished;
    return 1 if "$count" eq '1';
    return 0 if "$count" eq '0E0' || "$count" eq '0';
    die "RSS $operation row count unconfirmed\n";
}

sub add_feed {
    my ($self, %args) = @_;
    my $label = normalize_feed_label($args{label});
    my $url   = canonical_feed_url($args{url});
    die "invalid RSS label" unless defined $label;
    die "invalid RSS URL"   unless defined $url;
    die "invalid channel id" unless defined($args{id_channel}) && $args{id_channel} =~ /^\d+$/;

    my $poll = defined($args{poll_interval}) ? int($args{poll_interval}) : 1800;
    my $max  = defined($args{announce_limit}) ? int($args{announce_limit}) : 5;
    die "invalid poll interval" unless $poll >= 300 && $poll <= 86400;
    die "invalid announce limit" unless $max >= 1 && $max <= 10;

    my $uid = defined($args{created_by}) && $args{created_by} =~ /^\d+$/
        ? 0 + $args{created_by} : undef;
    my $nick = defined($args{created_by_nick}) ? substr($args{created_by_nick}, 0, 64) : undef;
    my $hash = sha256_hex($url);

    my $dbh = $self->dbh;
    die "RSS add requires AutoCommit\n" unless $dbh->{AutoCommit};
    my $sql = q{
        INSERT INTO RSS_FEED
            (id_channel, label, url, url_hash, poll_interval, announce_limit,
             created_by, created_by_nick)
        SELECT id_channel, ?, ?, ?, ?, ?, ?, ? FROM CHANNEL WHERE id_channel = ?
    };
    my @bind = ($label, $url, $hash, $poll, $max, $uid, $nick, $args{id_channel});
    # Commands supply the name as well as the cached ID. Retain the ID-only
    # repository interface for callers without an IRC channel name.
    if (defined $args{channel}) {
        $sql .= ' AND name = ?';
        push @bind, $args{channel};
    }
    _feed_write($dbh, 'add', $sql, @bind) or die "RSS add unconfirmed\n";
    return 1;
}

sub delete_feed {
    my ($self, $channel, $label) = @_;
    $label = normalize_feed_label($label);
    return 0 unless defined $label;
    my $dbh = $self->dbh;
    die "RSS delete requires AutoCommit\n" unless $dbh->{AutoCommit};
    my $feed = _scoped_feed($dbh, $channel, $label) or return 0;
    my $count = _feed_write($dbh, 'delete', q{
        DELETE FROM RSS_FEED WHERE id_rss_feed = ? AND id_channel = ? AND label = ?
          AND EXISTS (SELECT 1 FROM CHANNEL WHERE id_channel = ? AND name = ?)
    }, $feed->{id_rss_feed}, $feed->{id_channel}, $label, $feed->{id_channel}, $channel);
    return 1 if $count;
    # A refused delete can leave the original feed present. Check once,
    # never retry against a replacement that reused the same label.
    die "RSS delete unconfirmed\n" if _scoped_feed($dbh, $channel, $label, $feed);
    return 0;
}

# Both reads use the original channel and label. Verification also pins the
# numeric IDs so a replacement feed cannot confirm its predecessor's write.
sub _scoped_feed {
    my ($dbh, $channel, $label, $original) = @_;
    my $sql = q{
        SELECT rf.id_rss_feed, rf.id_channel, rf.poll_interval, rf.announce_limit, rf.enabled
          FROM RSS_FEED rf JOIN CHANNEL c ON c.id_channel = rf.id_channel
         WHERE c.name = ? AND rf.label = ?
    };
    my @bind = ($channel, $label);
    if ($original) {
        $sql .= ' AND rf.id_rss_feed = ? AND rf.id_channel = ?';
        push @bind, @{$original}{qw(id_rss_feed id_channel)};
    }
    my ($sth, $row);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "prepare failed\n";
        $sth->execute(@bind) or die "execute failed\n";
        $row = $sth->fetchrow_hashref;
        die "fetch failed\n" if $sth->err;
        die "ambiguous feed\n" if $row && ($sth->fetchrow_hashref || $sth->err);
        1;
    };
    my $finished = $sth && eval { $sth->finish };
    die "RSS feed lookup failed\n" unless $ok && $finished;
    return $row;
}

# -1 invalid, 0 missing, 1 changed, 2 already stored. Uncertain results throw.
sub update_feed_setting {
    my ($self, $channel, $label, $setting, $value) = @_;
    $label = normalize_feed_label($label);
    return 0 unless defined $label;
    my $dbh = $self->dbh;
    die "RSS setting requires AutoCommit\n" unless $dbh->{AutoCommit};
    my $feed = _scoped_feed($dbh, $channel, $label) or return 0;
    my ($column, $normalized);

    if ($setting eq 'interval') {
        return -1 unless defined($value) && $value =~ /^\d+$/ && $value >= 5 && $value <= 1440;
        ($column, $normalized) = ('poll_interval', int($value) * 60);
    }
    elsif ($setting eq 'max') {
        return -1 unless defined($value) && $value =~ /^\d+$/ && $value >= 1 && $value <= 10;
        ($column, $normalized) = ('announce_limit', int($value));
    }
    elsif ($setting eq 'enabled') {
        return -1 unless defined $value;
        my $v = lc $value;
        return -1 unless $v =~ /^(?:1|0|on|off|yes|no)$/;
        ($column, $normalized) = ('enabled', $v =~ /^(?:1|on|yes)$/ ? 1 : 0);
    }
    else {
        return -1;
    }

    my %allowed = map { $_ => 1 } qw(poll_interval announce_limit enabled);
    die "unsafe RSS setting column" unless $allowed{$column};
    my ($sth, $count);
    my $ok = eval {
        $sth = $dbh->prepare(qq{
            UPDATE RSS_FEED SET $column = ?
             WHERE id_rss_feed = ? AND id_channel = ? AND label = ? AND $column <> ?
               AND EXISTS (SELECT 1 FROM CHANNEL WHERE id_channel = ? AND name = ?)
        }) or die "prepare failed\n";
        $count = $sth->execute($normalized, $feed->{id_rss_feed}, $feed->{id_channel},
                              $label, $normalized, $feed->{id_channel}, $channel);
        defined($count) && !$sth->err;
    };
    my $finished = $sth && eval { $sth->finish };
    die "RSS setting update failed\n" unless $ok && $finished;
    return 1 if "$count" eq '1';
    die "RSS setting row count unavailable\n" unless "$count" eq '0E0' || "$count" eq '0';

    my $stored = _scoped_feed($dbh, $channel, $label, $feed) or return 0;
    return 2 if defined($stored->{$column}) && $stored->{$column} eq $normalized;
    die "RSS setting update unconfirmed\n";
}


sub list_due_feeds {
    my ($self, $limit) = @_;
    $limit = 20 unless defined($limit) && $limit =~ /^\d+$/;
    $limit = 1 if $limit < 1;
    $limit = 100 if $limit > 100;

    return $self->_read_rows('due-feed', q{
        SELECT rf.id_rss_feed, rf.id_channel, c.name AS channel, rf.label, rf.url,
               rf.enabled, rf.poll_interval, rf.announce_limit, rf.etag,
               rf.last_modified, rf.last_poll_at, rf.last_success_at,
               rf.last_error_at, rf.last_error
          FROM RSS_FEED rf
          JOIN CHANNEL c ON c.id_channel = rf.id_channel
         WHERE rf.enabled = 1
           AND (rf.last_poll_at IS NULL
                OR TIMESTAMPADD(SECOND, rf.poll_interval, rf.last_poll_at) <= NOW())
         ORDER BY COALESCE(rf.last_poll_at, '1970-01-01 00:00:00'), rf.id_rss_feed
         LIMIT ?
    }, $limit);
}

sub is_feed_enabled {
    my ($self, $id_feed) = @_;
    die "invalid RSS feed id" unless defined($id_feed) && $id_feed =~ /^\d+$/;
    my $rows = $self->_read_rows('enabled lookup',
        'SELECT enabled FROM RSS_FEED WHERE id_rss_feed = ? LIMIT 1', $id_feed);
    my $enabled = @$rows ? $rows->[0]{enabled} : undef;
    return defined($enabled) && $enabled ? 1 : 0;
}

sub insert_item {
    my ($self, $id_feed, $item, %opts) = @_;
    die "invalid RSS feed id" unless defined($id_feed) && $id_feed =~ /^\d+$/;
    return 0 unless ref($item) eq 'HASH';

    my $key = $item->{item_key};
    my $title = $item->{title};
    return 0 unless defined($key) && $key =~ /^[0-9a-f]{64}$/i;
    return 0 unless defined($title) && !ref($title) && length($title);

    my $url = defined($item->{url}) && !ref($item->{url}) && length($item->{url})
        ? substr($item->{url}, 0, 2048) : undef;
    my $published = defined($item->{published}) && !ref($item->{published})
        ? substr($item->{published}, 0, 160) : undef;
    $title = substr($title, 0, 600);
    my $announced = $opts{announced} ? 1 : 0;

    my $dbh = $self->dbh;
    die "RSS item insert requires AutoCommit\n" unless $dbh->{AutoCommit};
    $key = lc $key;
    my $inserted = _feed_write($dbh, 'item insert', q{
        INSERT IGNORE INTO RSS_ITEM
            (id_rss_feed, item_key, title, url, published_raw, announced_at)
        VALUES (?, ?, ?, ?, ?, IF(? = 1, NOW(), NULL))
    }, $id_feed, $key, $title, $url, $published, $announced);
    return 1 if $inserted;

    # IGNORE can suppress errors other than a duplicate. Only a matching
    # row on this handle may let the poll advance its HTTP validators.
    my $sth;
    my $verified = eval {
        $sth = $dbh->prepare(q{
            SELECT item_key FROM RSS_ITEM
             WHERE id_rss_feed = ? AND item_key = ?
        }) or die "prepare failed\n";
        $sth->execute($id_feed, $key) or die "execute failed\n";
        my $row = $sth->fetchrow_hashref;
        !$sth->err && $row && defined($row->{item_key}) && lc($row->{item_key}) eq $key;
    };
    my $finished = $sth && eval { $sth->finish };
    die "RSS item insertion unconfirmed\n" unless $verified && $finished;
    return 0;
}

sub pending_items {
    my ($self, $id_feed, $limit, $exclude) = @_;
    die "invalid RSS feed id" unless defined($id_feed) && $id_feed =~ /^\d+$/;
    $limit = 5 unless defined($limit) && $limit =~ /^\d+$/;
    $limit = 1 if $limit < 1;
    $limit = 10 if $limit > 10;

    return $self->_eligible_pending($id_feed, $exclude, sub { $self->_read_rows('pending', q{
        SELECT id_rss_item, item_key, title, url, published_raw, seen_at
          FROM RSS_ITEM
         WHERE id_rss_feed = ? AND announced_at IS NULL AND url <> ''
         ORDER BY id_rss_item ASC
         LIMIT ?
    }, $id_feed, $limit) });
}

# Suppress existing excluded rows before selecting a delivery candidate. On
# paced channels this must precede the step that discards older candidates.
sub _eligible_pending {
    my ($self, $id_feed, $exclude, $read) = @_;
    for (1 .. 100) {
        my $rows = $read->();
        return $rows unless $exclude;
        my @muted = map { $_->{item_key} } grep { $exclude->($_) } @$rows;
        return $rows unless @muted;
        $self->mark_announced($id_feed, \@muted);
    }
    die "RSS pending exclusions exceeded the scan budget\n";
}

# The poll worker owns suppression. The IRC loop only checks the already
# prepared candidates, in bounded batches and without taking write locks.
sub paced_delivery_keys {
    my ($self, $channel, $ids) = @_;
    die "invalid RSS channel\n" unless is_channel($channel);
    die "invalid RSS delivery batch\n" unless ref($ids) eq 'ARRAY' && @$ids <= 1000;
    my %seen;
    my @feeds;
    for my $id (@$ids) {
        die "invalid RSS feed id\n" unless defined($id) && $id =~ /\A[1-9][0-9]*\z/;
        push @feeds, $id unless $seen{$id}++;
    }
    my %keys;
    while (@feeds) {
        my @batch = splice @feeds, 0, 100;
        my $marks = join(',', ('?') x @batch);
        # The newest linked item must also be the oldest pending row.
        # This excludes incomplete purges but tolerates newer linkless rows.
        my $rows = $self->_read_rows('delivery-keys', qq{
            SELECT ri.id_rss_feed,
                   MAX(CASE WHEN ri.url <> '' THEN ri.item_key END) AS item_key
              FROM RSS_ITEM ri
              JOIN RSS_FEED rf ON rf.id_rss_feed = ri.id_rss_feed
              JOIN CHANNEL c ON c.id_channel = rf.id_channel
             WHERE c.name = ? AND rf.enabled = 1 AND ri.announced_at IS NULL
               AND ri.id_rss_feed IN ($marks)
             GROUP BY ri.id_rss_feed
            HAVING MIN(ri.id_rss_item) = MAX(CASE WHEN ri.url <> '' THEN ri.id_rss_item END)
        }, $channel, @batch);
        for my $row (@$rows) {
            my $key = $row->{item_key};
            next unless defined($key) && $key =~ /\A[0-9a-f]{64}\z/i;
            $keys{$row->{id_rss_feed}} = lc $key;
        }
    }
    return \%keys;
}

# Paced salons retain only the newest pending candidate for each feed. Older
# candidates are suppressed durably, rather than queued for a later catch-up.
sub paced_pending_items {
    my ($self, $id_feed, $exclude) = @_;
    die "invalid RSS feed id" unless defined($id_feed) && $id_feed =~ /^\d+$/;
    my $dbh = $self->dbh;
    die "RSS paced selection requires AutoCommit\n" unless $dbh->{AutoCommit};
    my $rows = $self->_eligible_pending($id_feed, $exclude, sub { $self->_read_rows('latest-pending', q{
        SELECT id_rss_item, item_key, title, url, published_raw, seen_at
          FROM RSS_ITEM
         WHERE id_rss_feed = ? AND announced_at IS NULL AND url <> ''
         ORDER BY id_rss_item DESC LIMIT 1
    }, $id_feed) });
    my $copy = $rows->[0];
    return [] unless $copy;

    # Exclusions have already been applied. Commit suppression only if the
    # selected article is still pending and no older row escaped the update.
    my ($started, $sth);
    my $ok = eval {
        $dbh->begin_work or die "begin failed\n";
        $started = 1;
        $sth = $dbh->prepare(q{
            UPDATE RSS_ITEM SET announced_at = NOW()
             WHERE id_rss_feed = ? AND announced_at IS NULL AND id_rss_item < ?
        }) or die "prepare failed\n";
        my $count = $sth->execute($id_feed, $copy->{id_rss_item});
        die "invalid count\n" unless defined($count) && !$sth->err
            && "$count" =~ /\A(?:0E0|[0-9]+)\z/;
        $sth->finish or die "cleanup failed\n";
        undef $sth;

        # A newer linkless entry is not a delivery candidate. Older rows
        # must all be suppressed, including those with no usable URL.
        my $remaining = $self->_read_rows('paced verification', q{
            SELECT id_rss_item, item_key FROM RSS_ITEM
             WHERE id_rss_feed = ? AND announced_at IS NULL
               AND (id_rss_item < ? OR url <> '')
             ORDER BY id_rss_item DESC LIMIT 2 FOR UPDATE
        }, $id_feed, $copy->{id_rss_item});
        die "pending set changed\n" unless @$remaining == 1
            && $remaining->[0]{id_rss_item} eq $copy->{id_rss_item}
            && ($remaining->[0]{item_key} // '') eq ($copy->{item_key} // '');
        $dbh->commit or die "commit unconfirmed\n";
        1;
    };
    unless ($ok) {
        eval { $sth->finish } if $sth;
        if ($started) {
            my $rolled_back = eval { $dbh->rollback };
            die "RSS paced rollback unconfirmed\n" unless $rolled_back;
        }
        die "RSS paced suppression unconfirmed\n";
    }
    return [$copy];
}

# Return the number of distinct confirmed keys, including prior acknowledgements.
sub article_absent {
    my ($self, $id, $key) = @_;
    my $rows = $self->_read_rows('receipt lookup',
        'SELECT 1 FROM RSS_ITEM WHERE id_rss_feed=? AND item_key=? LIMIT 1', $id, $key);
    return !@$rows;
}

sub mark_announced {
    my ($self, $id_feed, $keys) = @_;
    die "invalid RSS feed id" unless defined($id_feed) && $id_feed =~ /\A[1-9][0-9]*\z/;
    return 0 unless ref($keys) eq 'ARRAY' && @$keys;
    my %wanted;
    for my $key (@$keys) {
        die "invalid RSS announcement key\n"
            unless defined($key) && !ref($key) && $key =~ /\A[0-9a-f]{64}\z/i;
        $wanted{lc $key} = 1;
    }
    my @keys = sort keys %wanted;
    die "RSS announcement batch too large\n" if @keys > 10;
    my $dbh = $self->dbh;
    die "RSS acknowledgement requires AutoCommit\n" unless $dbh->{AutoCommit};
    my $marks = join(',', ('?') x @keys);
    my $scope = "WHERE id_rss_feed = ? AND item_key IN ($marks)";
    my $sth;
    my $finish = sub {
        my $cursor = $sth;
        undef $sth;
        $cursor->finish or die "cleanup failed\n";
    };
    my $ok = eval {
        $sth = $dbh->prepare("UPDATE RSS_ITEM SET announced_at = NOW() $scope AND announced_at IS NULL")
            or die "prepare failed\n";
        my $count = $sth->execute($id_feed, @keys);
        die "invalid count\n" unless defined($count) && !$sth->err
            && "$count" =~ /\A(?:0E0|[0-9]+)\z/ && $count <= @keys;
        $finish->();
        if ($count < @keys) {
            # A prior attempt may have committed despite a lost response.
            $sth = $dbh->prepare("SELECT item_key FROM RSS_ITEM $scope AND announced_at IS NOT NULL")
                or die "read prepare failed\n";
            $sth->execute($id_feed, @keys) or die "read failed\n";
            while (my $row = $sth->fetchrow_arrayref) {
                delete $wanted{lc $row->[0]} if defined $row->[0];
            }
            die "incomplete acknowledgement\n" if $sth->err || keys %wanted;
            $finish->();
        }
        1;
    };
    unless ($ok) {
        eval { $sth->finish } if $sth;
        die "RSS announcement unconfirmed\n";
    }
    return scalar @keys;
}

# A repeated poll within the same database second can legitimately change
# zero rows. Confirm the requested fields exactly, including NULL and case.
sub _verify_poll_state {
    my ($dbh, $id_feed, $expected) = @_;
    my $sth;
    my $ok = eval {
        $sth = $dbh->prepare(q{
            SELECT last_poll_at, last_success_at, last_error_at, last_error,
                   etag, last_modified
              FROM RSS_FEED
             WHERE id_rss_feed = ? AND last_poll_at = NOW()
        }) or die "prepare failed\n";
        $sth->execute($id_feed) or die "read failed\n";
        my $row = $sth->fetchrow_hashref;
        die "missing poll\n" unless $row && !$sth->err;
        my $stamp = exists($expected->{last_error}) && defined($expected->{last_error})
            ? 'last_error_at' : 'last_success_at';
        die "timestamp mismatch\n" unless defined($row->{$stamp})
            && $row->{$stamp} eq $row->{last_poll_at};
        for my $field (keys %$expected) {
            my ($want, $got) = ($expected->{$field}, $row->{$field});
            die "field mismatch\n" unless defined($want)
                ? defined($got) && $got eq $want : !defined($got);
        }
        1;
    };
    my $finished = $sth && eval { $sth->finish };
    die "RSS poll state unconfirmed\n" unless $ok && $finished;
    return 1;
}

sub record_poll_success {
    my ($self, $id_feed, %meta) = @_;
    return $self->_record_poll_success($id_feed, 0, %meta);
}

sub _record_poll_success {
    my ($self, $id_feed, $preserve_missing, %meta) = @_;
    die "invalid RSS feed id" unless defined($id_feed) && $id_feed =~ /^\d+$/;
    my $etag = defined($meta{etag}) && !ref($meta{etag}) ? substr($meta{etag}, 0, 255) : undef;
    my $modified = defined($meta{last_modified}) && !ref($meta{last_modified})
        ? substr($meta{last_modified}, 0, 255) : undef;
    # MB868: a new body replaces its validators, including their absence.
    # A 304 only refreshes supplied fields of the already accepted body.
    my $validators = $preserve_missing
        ? 'etag = COALESCE(?, etag), last_modified = COALESCE(?, last_modified)'
        : 'etag = ?, last_modified = ?';
    my $dbh = $self->dbh;
    die "RSS poll success requires AutoCommit\n" unless $dbh->{AutoCommit};
    return 1 if _feed_write($dbh, 'poll success', qq{
        UPDATE RSS_FEED
           SET last_poll_at = NOW(), last_success_at = NOW(),
               last_error_at = NULL, last_error = NULL,
               $validators
         WHERE id_rss_feed = ?
    }, $etag, $modified, $id_feed);
    my %expected = (last_error_at => undef, last_error => undef);
    $expected{etag} = $etag unless $preserve_missing && !defined($etag);
    $expected{last_modified} = $modified unless $preserve_missing && !defined($modified);
    return _verify_poll_state($dbh, $id_feed, \%expected);
}

sub record_not_modified {
    my ($self, $id_feed, %meta) = @_;
    return $self->_record_poll_success($id_feed, 1, %meta);
}

# Only the fallback task uses this compare-and-set. A poll may have
# committed before losing its reply. Never advance that clock twice.
sub record_discovered_error {
    my ($self, $id, $stamp, $text) = @_;
    die "invalid RSS feed id" unless defined($id) && $id =~ /\A[1-9][0-9]*\z/;
    my $dbh = $self->dbh;
    die "RSS poll error requires AutoCommit\n" unless $dbh->{AutoCommit};
    return 1 if _feed_write($dbh, 'deferred poll error', q{
        UPDATE RSS_FEED SET last_poll_at = NOW(), last_error_at = NOW(), last_error = ?
         WHERE id_rss_feed = ? AND (last_poll_at = ? OR (last_poll_at IS NULL AND ? IS NULL))
    }, $text, $id, $stamp, $stamp);
    # A missing or superseded row needs no retry. A silently ignored
    # UPDATE of a still-current row does.
    my $rows = $self->_read_rows('poll clock', q{
        SELECT id_rss_feed FROM RSS_FEED
         WHERE id_rss_feed = ? AND (last_poll_at = ? OR (last_poll_at IS NULL AND ? IS NULL))
    }, $id, $stamp, $stamp);
    return @$rows ? 0 : 1;
}

sub record_poll_error {
    my ($self, $id_feed, $error) = @_;
    die "invalid RSS feed id" unless defined($id_feed) && $id_feed =~ /^\d+$/;
    $error = 'unknown RSS poll error' unless defined($error) && !ref($error) && length($error);
    $error =~ s/[\r\n\0]+/ /g;
    $error = substr($error, 0, 255);
    my $dbh = $self->dbh;
    die "RSS poll error requires AutoCommit\n" unless $dbh->{AutoCommit};
    return 1 if _feed_write($dbh, 'poll error', q{
        UPDATE RSS_FEED
           SET last_poll_at = NOW(), last_error_at = NOW(), last_error = ?
         WHERE id_rss_feed = ?
    }, $error, $id_feed);
    return _verify_poll_state($dbh, $id_feed, { last_error => $error });
}

1;
