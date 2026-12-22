package Mediabot::Reminder::Repository;

use strict;
use warnings;

# A defined channel restricts the summary even if it has no database row.
sub incoming_summary {
    my ($dbh, $nick, $channel) = @_;
    return _pending_list($dbh, $nick, $channel, 'to_nick', 'from_nick', 'r.id_reminder ASC LIMIT 10');
}

sub outgoing_summary {
    my ($dbh, $nick, $channel) = @_;
    return _pending_list($dbh, $nick, $channel, 'from_nick', 'to_nick', 'r.id_reminder ASC LIMIT 10');
}

sub outgoing_chronological {
    my ($dbh, $nick, $channel) = @_;
    return _pending_list($dbh, $nick, $channel, 'from_nick', 'to_nick', 'r.created_at ASC, r.id_reminder ASC');
}

sub _pending_list {
    my ($dbh, $nick, $channel, $owner, $peer, $order) = @_;
    my ($sth, @rows);
    my $ok = eval {
        # Callers supply fixed column names and ordering. IRC values are bound.
        my $sql = "SELECT r.id_reminder, r.$peer, r.message, r.created_at FROM REMINDERS r ";
        my @bind;
        if (defined $channel) {
            $sql .= 'JOIN CHANNEL c ON c.id_channel = r.id_channel WHERE c.name = ? AND ';
            push @bind, $channel;
        } else {
            $sql .= 'WHERE ';
        }
        $sql .= "r.$owner = ? AND r.delivered = 0 ORDER BY $order";
        $sth = $dbh->prepare($sql) or die "summary prepare failed";
        $sth->execute(@bind, lc($nick)) or die "summary execute failed";
        while (my $row = $sth->fetchrow_hashref) { push @rows, $row }
        die "summary fetch failed" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok ? \@rows : undef;
}

# Sender quota spans channels. Undef means the count could not be established.
sub pending_count_for_sender {
    my ($dbh, $sender) = @_;
    my ($sth, $count);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            SELECT COUNT(*) AS cnt FROM REMINDERS
            WHERE from_nick = ? AND delivered = 0
        }) or die "quota prepare failed\n";
        $sth->execute(lc($sender)) or die "quota execute failed\n";
        my $row = $sth->fetchrow_hashref;
        die "quota fetch failed\n" if $sth->err;
        $count = $row ? $row->{cnt} : undef;
        die "quota count unavailable\n" unless defined($count) && $count =~ /\A[0-9]+\z/;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok ? $count : undef;
}

# Return the confirmed count (including zero), or undef on write failure.
# Only the explicit 'all' target widens the update to the sender's pending rows.
sub cancel_pending {
    my ($dbh, $sender, $target) = @_;
    return undef unless defined $target;
    my $sql = 'UPDATE REMINDERS SET delivered = 2 WHERE from_nick = ? AND delivered = 0';
    my @bind = (lc($sender));
    if ($target ne 'all') {
        $sql .= ' AND id_reminder = ?';
        push @bind, $target;
    }
    my ($sth, $rows);
    my $ok = eval {
        $sth = $dbh->prepare($sql) or die "cancel prepare failed";
        $sth->execute(@bind) or die "cancel execute failed";
        $rows = $sth->rows;
        die "unknown affected rows" unless defined($rows) && $rows >= 0;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok ? $rows : undef;
}

sub insert_pending {
    my ($dbh, $id_channel, $from, $to, $message) = @_;
    my $sth;
    my $stored = eval {
        $sth = $dbh->prepare(q{
            INSERT INTO REMINDERS (id_channel, from_nick, to_nick, message)
            VALUES (?, ?, ?, ?)
        }) or die 'reminder insert prepare failed';
        $sth->execute($id_channel, $from, $to, $message)
            or die 'reminder insert execute failed';
        my $rows = $sth->rows;
        defined($rows) && $rows == 1;
    };
    eval { $sth->finish } if $sth;
    return $stored ? 1 : 0;
}

# Return the oldest pending snapshots for this recipient, or undef on read
# failure. The caller filters deadlines and limits the number of IRC replies.
sub pending_candidates {
    my ($dbh, $channel_id, $nick) = @_;
    my ($sth, @rows);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            SELECT id_reminder, from_nick, message, created_at
            FROM REMINDERS
            WHERE id_channel = ? AND to_nick = ? AND delivered = 0
            ORDER BY created_at ASC, id_reminder ASC
            LIMIT 20
        }) or die "pending reminder prepare failed\n";
        $sth->execute($channel_id, lc($nick)) or die "pending reminder execute failed\n";
        while (my $row = $sth->fetchrow_hashref) {
            push @rows, $row;
        }
        # finish can clear a cursor error. Discard the whole partial read.
        die "pending reminder fetch failed\n" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return $ok ? \@rows : undef;
}

# A confirmed zero-row update is an ordinary lost race. Keep the claim
# outcome separate from cleanup, which can fail after an autocommitted write.
sub claim_pending {
    my ($dbh, $id, $stored_message, $channel, $recipient, $sender) = @_;
    my ($sth, $affected);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            UPDATE REMINDERS SET delivered = 1 WHERE id_reminder = ? AND delivered = 0
              AND HEX(message) = HEX(?)
              AND id_channel = ? AND to_nick = ? AND from_nick = ?
        }) or die "prepare failed";
        $sth->execute($id, $stored_message, $channel, lc($recipient), $sender) or die "execute failed";
        $affected = $sth->rows;
        die "unknown affected row count" unless defined($affected) && $affected >= 0;
        1;
    };
    # Read DBI errors before finish can clear them or report its own error.
    my $lock_timeout;
    unless ($ok) {
        require Mediabot::Helpers;
        $lock_timeout = Mediabot::Helpers::_sql_lock_timed_out($dbh, $sth);
    }
    eval { $sth->finish } if $sth;
    return (0, 'reminder claim not confirmed', $lock_timeout) unless $ok;
    return ($affected > 0 ? 1 : 0);
}

# An explicit output refusal permits retry of this exact claimed snapshot.
# HEX preserves byte equality for scheduling tags under a case-insensitive collation.
sub release_claim {
    my ($dbh, $id, $channel_id, $recipient, $sender, $stored_message) = @_;
    my ($sth, $affected);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            UPDATE REMINDERS SET delivered = 0
            WHERE id_reminder = ? AND id_channel = ? AND to_nick = ?
              AND from_nick = ? AND delivered = 1 AND HEX(message) = HEX(?)
        }) or die "reminder release prepare failed\n";
        $sth->execute($id, $channel_id, lc($recipient), $sender, $stored_message)
            or die "reminder release execute failed\n";
        $affected = $sth->rows;
        1;
    };
    my $timeout;
    if (!$ok && wantarray) {
        require Mediabot::Helpers;
        $timeout = Mediabot::Helpers::_sql_lock_timed_out($dbh, $sth);
    }
    eval { $sth->finish } if $sth;
    my $released = $ok && defined($affected) && $affected > 0;
    return wantarray ? ($released, $timeout) : $released;
}

# True for a delivered occurrence, false for a missing or non-delivered row,
# undef when the read failed. Cleanup cannot erase a fetch error.
sub was_delivered {
    my ($dbh, $id) = @_;
    my ($sth, $row);
    my $ok = eval {
        $sth = $dbh->prepare('SELECT delivered FROM REMINDERS WHERE id_reminder = ?')
            or die "reminder recurrence prepare failed\n";
        $sth->execute($id) or die "reminder recurrence execute failed\n";
        $row = $sth->fetchrow_hashref;
        die "reminder recurrence fetch failed\n" if $sth->err;
        1;
    };
    eval { $sth->finish } if $sth;
    return undef unless $ok;
    return ($row && defined($row->{delivered}) && $row->{delivered} == 1) ? 1 : 0;
}

1;
