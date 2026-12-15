# t/cases/256_channelcommands_db_balance.t
# Verify DB prepare/finish balance in key ChannelCommands.pm subs (B26cc).
use strict; use warnings;
BEGIN { use FindBin qw($Bin); unshift @INC, "$Bin/../lib", "$Bin/../.."; }
use File::Spec;
sub _slurp { open my $fh,'<:raw',$_[0] or die $!; local $/; <$fh> }
sub _sub { my($s,$n)=@_; my $re=qr/^[ \t]*sub[ \t]+\Q$n\E\b[^{]*\{/m;
    return undef unless $s=~/$re/g; my($st,$p,$d)=($-[0],pos($s),1);
    while($p<length($s)){my $c=substr($s,$p,1);$d++ if $c eq '{';$d-- if $c eq '}';
    return substr($s,$st,$p+1-$st) if $d==0; $p++} undef }
return sub {
    my ($assert) = @_;
    my $src = _slurp(File::Spec->catfile('.','Mediabot','ChannelCommands.pm'));

    my $gcbn = _sub($src, 'get_channel_by_name');
    $assert->ok(defined $gcbn, 'get_channel_by_name sub found');
    $assert->like($gcbn // '', qr/unless \(\$sth\).*?return undef;/s,
        'get_channel_by_name handles prepare failure');
    $assert->like($gcbn // '', qr/unless \(\$sth && \$sth->execute\(\$name\)\).*?\$sth->finish if \$sth;.*?return undef;/s,
        'get_channel_by_name finishes statement on execute failure');
    $assert->like($gcbn // '', qr/fetchrow_hashref;.*?\$sth->finish;/s,
        'get_channel_by_name finishes statement on success');

    my $rc = _sub($src, 'registerChannel');
    $assert->ok(defined $rc, 'registerChannel sub found');
    $assert->like($rc // '', qr/\$sth->execute\(.*?\$finished\s*=\s*\$sth\s*&&\s*eval\s*\{\s*\$sth->finish\s*\}/s,
        'registerChannel attempts cleanup after both execution outcomes');
    $assert->like($rc // '', qr/return 0 unless \$ok && \$finished;.*?logBot\(.*?return 1;/s,
        'registerChannel checks write and cleanup before success audit');

    my $cu = _sub($src, 'channelUnban_ctx');
    $assert->ok(defined $cu, 'channelUnban_ctx sub found');
    # MB1701 moved statement ownership to ChannelBan. Follow the actual
    # lookup path so a missing cleanup still fails this regression check.
    $assert->like($cu // '', qr/->active_unban_candidates\(\$id_channel,\s*\$selector\)/,
        'channelUnban_ctx delegates the scoped lookup to ChannelBan');
    my $bans = _slurp(File::Spec->catfile('.','Mediabot','ChannelBan.pm'));
    my $lookup = _sub($bans, 'active_unban_candidates');
    $assert->like($lookup // '', qr/->_read_ban_rows\(\s*1\s*,/,
        'unban lookup requires a complete result from the shared reader');
    my $reader = _sub($bans, '_read_ban_rows');
    $assert->like($reader // '', qr/\$sth->err;.*?\$finished\s*=\s*!\$sth\s*\|\|\s*eval\s*\{\s*\$sth->finish\s*\}/s,
        'shared reader checks fetch errors before finishing a prepared statement');
    $assert->like($reader // '', qr/unless\s*\(\$ok\s*&&\s*\$finished\).*?die\b.*?if \$require_complete;/s,
        'strict lookup rejects failed reads and unconfirmed cleanup');
};
