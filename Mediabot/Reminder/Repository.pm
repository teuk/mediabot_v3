package Mediabot::Reminder::Repository;

use strict;
use warnings;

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
    my ($dbh, $id, $stored_message) = @_;
    my ($sth, $affected);
    my $ok = eval {
        $sth = $dbh->prepare(q{
            UPDATE REMINDERS SET delivered = 1 WHERE id_reminder = ? AND delivered = 0
              AND HEX(message) = HEX(?)
        }) or die "prepare failed";
        $sth->execute($id, $stored_message) or die "execute failed";
        $affected = $sth->rows;
        die "unknown affected row count" unless defined($affected) && $affected >= 0;
        1;
    };
    eval { $sth->finish } if $sth;
    return (0, 'reminder claim not confirmed') unless $ok;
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
    eval { $sth->finish } if $sth;
    return $ok && defined($affected) && $affected > 0;
}

1;
