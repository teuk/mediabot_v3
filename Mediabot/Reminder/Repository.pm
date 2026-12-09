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
            ORDER BY created_at ASC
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

# List result: ownership, plus a diagnostic on a failed execute. A concurrent
# claim, cancel or snooze is a normal loss of ownership, including DBI's 0E0.
sub claim_pending {
    my ($dbh, $id, $stored_message) = @_;
    my $sth = $dbh->prepare(q{
        UPDATE REMINDERS SET delivered = 1 WHERE id_reminder = ? AND delivered = 0
          AND HEX(message) = HEX(?)
    });
    return (0) unless $sth;
    # Compare the exact bytes read, including scheduling tags, even under a
    # case-insensitive collation.
    unless ($sth->execute($id, $stored_message)) {
        my $error = $sth->errstr // 'reminder claim execute failed';
        $sth->finish;
        return (0, $error);
    }
    my $affected = $sth->rows;
    $sth->finish;
    return (defined($affected) && $affected > 0 ? 1 : 0);
}

1;
