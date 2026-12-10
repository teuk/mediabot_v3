use strict;
use warnings;
use Mediabot::Help::Catalogue ();
use Mediabot::Reminder::Repository ();

{
    package MB1550::ListDB;
    sub prepare { $_[0]{sql} = $_[1]; return $_[0] }
    sub execute { $_[0]{bind} = [@_[1..$#_]]; return 1 }
    sub fetchrow_hashref { return }
    sub err { return 0 }
    sub finish { ++$_[0]{closed} }
}

return sub {
    my ($assert) = @_;
    my $db = bless {}, 'MB1550::ListDB';
    my $rows = Mediabot::Reminder::Repository::outgoing_chronological($db, 'Caller', '#test');
    $assert->like($db->{sql}, qr/FROM REMINDERS.*r\.from_nick = \? AND r\.delivered = 0/s,
        'detailed list reads pending reminders from the sender');
    $assert->like($db->{sql}, qr/ORDER BY r\.created_at ASC, r\.id_reminder ASC\s*\z/,
        'complete list uses ID to break chronological ties');
    $assert->is(join(',', @{$db->{bind}}), '#test,caller', 'channel and caller are bound');
    $assert->is($db->{closed}, 1, 'list statement is closed');
    $assert->ok(ref($rows) eq 'ARRAY' && !@$rows, 'empty result is a confirmed list');
    $assert->like(Mediabot::Help::Catalogue::catalogue_text(), qr/remindlist\|/,
        'Catalogue has help entry for !remindlist');
};
