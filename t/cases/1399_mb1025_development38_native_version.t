use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Cwd qw(abs_path getcwd);
use lib '.';
use Mediabot::Version::Format ();
my $commit=File::Spec->rel2abs('commit.sh');
my $dir=tempdir('mb1025-version-XXXXXX',TMPDIR=>1,CLEANUP=>1);
my $cwd=getcwd();
sub read_1399 {open my $f,'<',$_[0] or die $!;local $/;return <$f>}
sub write_1399 {open my $f,'>',$_[0] or die $!;print {$f} $_[1];close $f or die $!}
sub plan_1399 {
 my (@args)=@_;my $out="$dir/output";my $pid=fork();die $! unless defined $pid;
 if (!$pid) {
  chdir $dir or die $!;open STDOUT,'>',$out or die $!;open STDERR,'>&',STDOUT or die $!;
  $ENV{COMMIT_VERSION_DATE_TAG}='20261030_130708';exec 'bash',$commit,@args,'--version-plan';die $!;
 }
 waitpid($pid,0);return [$? >> 8,read_1399($out)];
}
is_deeply(
 [Mediabot::Version::Format::getDetailedVersion(undef,'3.8dev-20261030_130708')],
 [3,8,'devel','20261030130708'],
 'the versioned runtime recognizes the native timestamped 3.8dev identity');
cmp_ok(Mediabot::Version::Format::_compare_mediabot_versions('3.8dev-20261030_130708','3.7'),'>',0,
 'the versioned runtime orders the new development line after stable 3.7');
is_deeply(
 [Mediabot::Version::Format::getDetailedVersion(undef,'3.10dev-20261208_092325')],
 [3,10,'devel','20261208092325'],
 'the versioned runtime preserves the two-digit minor in 3.10dev');
cmp_ok(Mediabot::Version::Format::_compare_mediabot_versions('3.10dev-20261208_092325','3.9'),'>',0,
 '3.10dev sorts after stable 3.9');

# commit.sh is intentionally ignored and absent from public clones. Its
# maintainer checks still run when it is installed; a broken present script
# must fail rather than being treated as an unavailable optional tool.
SKIP: {
skip('commit.sh is a local maintainer tool, absent from public checkouts',4)
 unless -e $commit || -l $commit;
die 'local commit.sh is not a readable regular file' unless -f $commit && -r $commit;
$commit=abs_path($commit) // die 'cannot resolve local commit.sh';
system('git','init','-q',$dir)==0 or die 'local version-plan repository initialization failed';
write_1399("$dir/VERSION","3.7\n");
my $open=plan_1399('--development','3.8');
ok($open->[0]==0 && $open->[1]=~/VERSION plan: 3\.8dev-20261030_130708/
 && read_1399("$dir/VERSION") eq "3.7\n",
 'native explicit development mode plans 3.8 from stable 3.7 without writing or contacting a remote');
my $stable=plan_1399();
ok($stable->[0]!=0 && $stable->[1]=~/stable release '3\.7'/ && read_1399("$dir/VERSION") eq "3.7\n",
 'ordinary commits still refuse to leave new work labelled as the stable 3.7 release');
write_1399("$dir/VERSION","3.8dev-20260101_010203\n");
my $next=plan_1399();
ok($next->[0]==0 && $next->[1]=~/VERSION plan: 3\.8dev-20261030_130708/
 && read_1399("$dir/VERSION") eq "3.8dev-20260101_010203\n",
 'later ordinary commits continue the native 3.8dev timestamp format without a manual version edit');
write_1399("$dir/VERSION","3.9\n");
my $open_310=plan_1399('--development','3.10');
ok($open_310->[0]==0 && $open_310->[1]=~/VERSION plan: 3\.10dev-20261030_130708/
 && read_1399("$dir/VERSION") eq "3.9\n",
 'explicit development mode plans the two-digit minor from stable 3.9');
}
is(getcwd(),$cwd,'the version-plan trials do not change the test runner working directory');
done_testing;
