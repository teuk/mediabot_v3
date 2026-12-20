package Mediabot::RandomQuote::State;
use strict;
use warnings;
use Fcntl qw(:DEFAULT :flock);
use Errno qw(EINTR);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempfile);
use IO::Handle;
use JSON::PP;
use Mediabot::State::ReadOnly qw(read_json_snapshot);

# Core-owned instance state in the directory preserved by deploy_update.
# Every mutation rereads state under one lock. Workers never cache it.
sub new {
    my ($class, %args) = @_;
    my $bot = $args{bot} || {};
    my $dir = eval { $bot->{conf}->get('plugins.DATA_DIR') };
    $dir = 'plugin-data' unless defined($dir) && !ref($dir) && length($dir);
    my $path = $args{path} // File::Spec->catfile($dir, '.randomquote.json');
    die 'invalid RandomQuote path' if ref($path) || $path =~ /[\x00-\x1f\x7f]/;
    return bless {path => File::Spec->rel2abs($path), now => $args{now} || sub {time()}}, $class;
}
sub _channel {
    my ($channel) = @_;
    die 'invalid RandomQuote channel' unless defined($channel) && !ref($channel)
        && $channel =~ /\A#[^\x00-\x20\x7f,:]{1,79}\z/;
    return lc $channel;
}
sub _number {
    my ($value, $max) = @_;
    return defined($value) && !ref($value) && "$value" =~ /\A[0-9]{1,10}\z/ && $value <= $max;
}
sub _validate {
    my ($state) = @_;
    die 'invalid RandomQuote document' unless ref($state) eq 'HASH'
        && _number($state->{schema}, 1) && $state->{schema} == 1
        && ref($state->{channels}) eq 'HASH' && keys(%{$state->{channels}}) <= 1000;
    for my $key (keys %{$state->{channels}}) {
        die 'invalid RandomQuote channel key' unless _channel($key) eq $key;
        my $row = $state->{channels}{lc($key)};
        die 'invalid RandomQuote policy' unless ref($row) eq 'HASH'
            && _number($row->{interval}, 604800) && (!$row->{interval} || $row->{interval} >= 900)
            && _number($row->{next_at}, 9999999999)
            && _number($row->{revision}, 9999999999)
            && _number($row->{pending}, 1)
            && defined($row->{last_id}) && !ref($row->{last_id})
            && "$row->{last_id}" =~ /\A[0-9]{1,15}\z/;
    }
    return $state;
}
sub _safe_path {
    my ($path) = @_;
    my $current = File::Spec->rootdir;
    for my $part (File::Spec->splitdir($path)) {
        next unless length($part);
        $current = File::Spec->catfile($current, $part);
        die 'RandomQuote symlink refused' if -l $current;
    }
}
sub _locked {
    my ($self, $write, $cb) = @_;
    my $path = $self->{path};
    _safe_path($path); _safe_path("$path.lock");
    my $dir = dirname($path);
    die 'RandomQuote state missing while its lock exists' if !-e $path && -e "$path.lock";
    # A read of an unconfigured instance creates nothing.
    if (!$write && !-e $path && !-e "$path.lock") {
        my ($result) = $cb->({schema => 1, channels => {}});
        return $result;
    }
    mkdir($dir, 0700) or die 'cannot create RandomQuote directory' unless -d $dir;
    sysopen(my $lock, "$path.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK, 0600)
        or die 'cannot open RandomQuote lock';
    die 'RandomQuote lock is not a regular file' unless -f $lock;
    flock($lock, LOCK_EX | LOCK_NB) or die 'RandomQuote state is busy';
    chmod(0600, $lock) or die 'cannot protect RandomQuote lock';
    my $state = {schema => 1, channels => {}};
    if (-e $path) {
        sysopen(my $fh, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) or die 'cannot read RandomQuote state';
        die 'RandomQuote state is not a regular file' unless -f $fh;
        die 'RandomQuote state too large' if -s $fh > 262144;
        # Bound the read itself, including a file growing after fstat.
        my $raw = '';
        while (1) {
            my $count = sysread($fh, my $chunk, 262145 - length($raw));
            if (!defined $count) {
                next if $! == EINTR;
                die 'cannot read RandomQuote state';
            }
            last unless $count;
            $raw .= $chunk;
            die 'RandomQuote state too large' if length($raw) > 262144;
        }
        close($fh) or die 'cannot close RandomQuote state';
        $state = _validate(JSON::PP->new->utf8->decode($raw));
    }
    my ($result, $dirty) = $cb->($state);
    if ($dirty || ($write && !-e $path)) {
        _validate($state);
        my $bytes = JSON::PP->new->utf8->canonical->encode($state);
        die 'RandomQuote state too large' if length($bytes) > 262144;
        my ($fh, $tmp) = tempfile('.randomquote-XXXXXX', DIR => $dir, UNLINK => 0);
        my $ok = eval {
            chmod(0600, $tmp) or die 'cannot protect RandomQuote state';
            print {$fh} $bytes or die 'cannot write RandomQuote state';
            $fh->flush or die 'cannot flush RandomQuote state';
            $fh->sync or die 'cannot sync RandomQuote state';
            close($fh) or die 'cannot close RandomQuote state';
            rename($tmp, $path) or die 'cannot publish RandomQuote state';
            1;
        };
        my $err = $@; unlink $tmp if -e $tmp; die $err unless $ok;
    }
    close $lock; return $result;
}
sub _validate_default {
    my ($default) = @_;
    die 'invalid RandomQuote default interval' unless _number($default, 604800) && $default >= 900;
    return;
}
sub _status {
    my ($self, $row, $default) = @_;
    _validate_default($default);
    my $interval = $row && $row->{interval} ? $row->{interval} : $default;
    # MB1145: use one clock sample for both the deadline check and subtraction.
    my $now = $row ? $self->{now}->() : undef;
    return {interval => $interval, custom => $row && $row->{interval} ? 1 : 0,
        next_at => $row ? $row->{next_at} : undef,
        wait => $row ? ($row->{next_at} > $now ? $row->{next_at} - $now : 0) : $interval,
        last_id => $row ? $row->{last_id} : 0,
        revision => $row ? $row->{revision} : 0};
}
sub status {
    my ($self, $channel, $default) = @_; my $key = _channel($channel);
    return $self->_locked(0, sub {return $self->_status($_[0]{channels}{lc($key)}, $default)});
}
sub observe {
    my ($self, $channel, $default) = @_; my $key = _channel($channel);
    my $snapshot = read_json_snapshot($self->{path});
    return $snapshot unless $snapshot->{state} eq 'fresh' || $snapshot->{state} eq 'absent';
    my $document = $snapshot->{document} || {schema => 1, channels => {}};
    return {state => 'invalid', reason => 'invalid_schema'} unless eval {_validate($document); 1};
    my $row = $document->{channels}{lc($key)};
    my $status = $self->_status($row, $default);
    # With no row the first eligible tick will schedule an attempt. The default
    # interval is known, but there is no observed deadline or pending ticket.
    return {state => $snapshot->{state}, source => $row ? 'channel' : 'default',
        interval => $status->{interval}, custom => $status->{custom}, scheduled => $row ? 1 : 0,
        ($row ? (next_at => $status->{next_at}, wait => $status->{wait}, pending => $row->{pending}) : ()),
        (exists($snapshot->{file_modified_at}) ? (file_modified_at => $snapshot->{file_modified_at}) : ())};
}
sub configure {
    my ($self, $channel, $interval, $default) = @_; my $key = _channel($channel);
    # Reject bad input before _locked can create a persistent lock or directory.
    _validate_default($default);
    die 'RandomQuote interval must be 0 or 900..604800 seconds'
        unless _number($interval,604800) && (!$interval || $interval >= 900);
    return $self->_locked(1, sub {
        my ($state) = @_; my $row = $state->{channels}{lc($key)};
        return ($self->_status($row,$default),0) if $row && $row->{interval} == $interval;
        $row ||= {last_id=>0,revision=>0};
        $row->{interval}=0+$interval; $row->{next_at}=int($self->{now}->())+($interval || $default);
        $row->{revision}++; $row->{pending}=0; $state->{channels}{lc($key)}=$row;
        return ($self->_status($row,$default),1);
    });
}
# One discovery completion may skip known future deadlines. Only claim
# can initialize a missing channel or reserve a due quote under lock.
sub waiting_filter {
    my ($self) = @_;
    my $channels = $self->_locked(0, sub { return $_[0]{channels} });
    my $now = $self->{now};
    return sub {
        my ($key) = @_;  # validated and folded by tick
        my $row = $channels->{$key};
        return $row && $row->{next_at} > int($now->());
    };
}
sub claim {
    my ($self,$channel,$default)=@_;my $key=_channel($channel);
    _validate_default($default);
    return $self->_locked(1,sub {
        my ($state)=@_;my $row=$state->{channels}{lc($key)};
        my $status=$self->_status($row,$default);my $now=int($self->{now}->());
        if (!$row) {
            $state->{channels}{lc($key)}={interval=>0,next_at=>$now+$status->{interval},revision=>0,pending=>0,last_id=>0};
            return (undef,1); # First joined observation waits a full interval.
        }
        return (undef,0) if $row->{next_at}>$now;
        $row->{next_at}=$now+$status->{interval};$row->{revision}++;$row->{pending}=1;
        return ($self->_status($row,$default),1); # One attempt, never catch up missed intervals.
    });
}
sub consume {
    my ($self,$channel,$revision)=@_;my $key=_channel($channel);
    # MB1144: ticket identities must not use Perl's numeric-prefix coercion.
    return 0 unless _number($revision, 9999999999);
    return $self->_locked(1,sub {
        my ($state)=@_;my $row=$state->{channels}{lc($key)};
        return (0,0) unless $row && $row->{pending} && $row->{revision} == $revision;
        $row->{pending}=0;return (1,1);
    });
}
sub note_sent {
    my ($self,$channel,$revision,$id)=@_;my $key=_channel($channel);
    return 0 unless _number($revision, 9999999999);
    die 'invalid RandomQuote id' unless defined($id) && !ref($id) && "$id" =~ /\A[1-9][0-9]{0,14}\z/;
    return $self->_locked(1,sub {
        my ($state)=@_;my $row=$state->{channels}{lc($key)};
        return (0,0) unless $row && $row->{revision} == $revision;
        $row->{last_id}=0+$id;return (1,1);
    });
}
1;
