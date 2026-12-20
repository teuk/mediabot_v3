#!/usr/bin/env bash
# Qualify an unpacked release candidate against its preceding stable schema.
set -Eeuo pipefail
umask 077

usage() {
  cat <<'USAGE'
Usage: tools/qualify_stable_upgrade.sh {3.7|3.9|3.11} --repo ROOT --candidate ROOT [--lineage-only]

Use an unpacked rehearsal from the preceding development line or a final
archive with the selected VERSION. The tool does not publish or tag a release.
--lineage-only checks released migration bytes and the documented SQL inventory
without starting MariaDB. The database trial runs only in disposable CI.
USAGE
}

TARGET_VERSION="${1:-}"
case "$TARGET_VERSION" in
  3.7) STABLE_VERSION=3.5; DEV_LINE=3.6dev; PROOF=MB787; UPGRADE_DB=mediabot_rc37_upgrade ;;
  3.9) STABLE_VERSION=3.7; DEV_LINE=3.8dev; PROOF=MB1519; UPGRADE_DB=mediabot_rc39_upgrade ;;
  3.11) STABLE_VERSION=3.9; DEV_LINE=3.10dev; PROOF=MB1742; UPGRADE_DB=mediabot_rc311_upgrade ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
shift

REPO=''
CANDIDATE=''
LINEAGE_ONLY=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo|--candidate)
      [ "$#" -ge 2 ] || { usage >&2; exit 2; }
      if [ "$1" = --repo ]; then REPO="$2"; else CANDIDATE="$2"; fi
      shift 2 ;;
    --lineage-only) LINEAGE_ONLY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

[ -n "$REPO" ] && [ -n "$CANDIDATE" ] || { usage >&2; exit 2; }
REPO="$(cd "$REPO" && pwd -P)"
CANDIDATE="$(cd "$CANDIDATE" && pwd -P)"
[ "$REPO" != "$CANDIDATE" ] || { echo 'ERROR: candidate must be an extracted archive' >&2; exit 1; }
[ ! -e "$CANDIDATE/.git" ] || { echo 'ERROR: candidate contains Git metadata' >&2; exit 1; }
[ -f "$CANDIDATE/install/mediabot.sql" ] || { echo 'ERROR: candidate schema missing' >&2; exit 1; }
[ -d "$CANDIDATE/install/migrations" ] || { echo 'ERROR: candidate migrations missing' >&2; exit 1; }
[ "$(git -C "$REPO" rev-parse --show-toplevel)" = "$REPO" ] || {
  echo 'ERROR: repository root required' >&2; exit 1;
}
[ "$(git -C "$REPO" cat-file -t "refs/tags/$STABLE_VERSION")" = tag ] || {
  echo "ERROR: stable $STABLE_VERSION must be an annotated Git tag" >&2; exit 1;
}
[ "$(git -C "$REPO" show "refs/tags/$STABLE_VERSION:VERSION" | tr -d '\r\n')" = "$STABLE_VERSION" ] || {
  echo "ERROR: stable tag does not contain VERSION=$STABLE_VERSION" >&2; exit 1;
}
SOURCE_VERSION="$(tr -d '\r\n' <"$CANDIDATE/VERSION")"
case "$SOURCE_VERSION" in
  "$DEV_LINE"|"$DEV_LINE"-*) CANDIDATE_KIND=rehearsal ;;
  "$TARGET_VERSION") CANDIDATE_KIND=stable ;;
  *) echo "ERROR: expected an unpacked $DEV_LINE or final $TARGET_VERSION candidate, got $SOURCE_VERSION" >&2; exit 1 ;;
esac
[ "$SOURCE_VERSION" = "$(git -C "$REPO" show HEAD:VERSION | tr -d '\r\n')" ] || {
  echo 'ERROR: candidate VERSION differs from checked-out commit' >&2; exit 1;
}
if [ "$CANDIDATE_KIND" = stable ]; then
  RELEASE_CHANGELOG="$(git -C "$REPO" show HEAD:CHANGELOG.md)"
  grep -Eq "^##[[:space:]]*\[${TARGET_VERSION//./\\.}\][[:space:]]+—[[:space:]]+[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]*$" \
    <<<"$RELEASE_CHANGELOG" || {
    echo "ERROR: final $TARGET_VERSION candidate requires a dated committed release heading" >&2; exit 1;
  }
fi
WORK="$(mktemp -d /tmp/mediabot-stable-upgrade.XXXXXX)"
RESTART_ROOT=''
DB_PID=''
DB_LOG=''
cleanup() {
  if [ -n "$DB_PID" ] && kill -0 "$DB_PID" 2>/dev/null; then
    kill "$DB_PID" 2>/dev/null || true
    wait "$DB_PID" 2>/dev/null || true
  fi
  [ -z "$RESTART_ROOT" ] || rm -rf "$RESTART_ROOT"
  rm -rf "$WORK"
  [ -z "$DB_LOG" ] || rm -f "$DB_LOG"
}
trap cleanup EXIT

STABLE_ROOT="$WORK/stable"
mkdir -p "$STABLE_ROOT"
git -C "$REPO" archive --format=tar "refs/tags/$STABLE_VERSION" -- install/mediabot.sql install/migrations \
  | tar -xf - -C "$STABLE_ROOT"
test -s "$STABLE_ROOT/install/mediabot.sql"

find "$STABLE_ROOT/install/migrations" -maxdepth 1 -type f -name '*.sql' -printf '%f\n' \
  | LC_ALL=C sort >"$WORK/stable-files"
find "$CANDIDATE/install/migrations" -maxdepth 1 -type f -name '*.sql' -printf '%f\n' \
  | LC_ALL=C sort >"$WORK/candidate-files"
test -s "$WORK/stable-files"
LC_ALL=C comm -23 "$WORK/stable-files" "$WORK/candidate-files" >"$WORK/missing"
if [ -s "$WORK/missing" ]; then
  echo "ERROR: a released $STABLE_VERSION migration is missing" >&2
  cat "$WORK/missing" >&2
  exit 1
fi
while IFS= read -r name; do
  cmp --silent "$STABLE_ROOT/install/migrations/$name" \
    "$CANDIDATE/install/migrations/$name" || {
    echo "ERROR: released $STABLE_VERSION migration changed: $name" >&2
    exit 1
  }
done <"$WORK/stable-files"

# The fenced public order is an exact permutation of the candidate SQL files.
# The diff rejects missing entries, duplicates, phantom names and extra SQL.
migration_order() {
  awk '
    /^## Current migration order$/ { section=1; next }
    section && /^```text$/ { fenced=1; next }
    fenced && /^```$/ { closed=1; exit }
    fenced && /^[A-Za-z0-9_]+\.sql$/ { print; next }
    fenced && NF { exit 1 }
    END { if (!closed) exit 1 }
  ' "$1"
}
migration_order "$CANDIDATE/install/migrations/README.md" >"$WORK/ordered-all"
test -s "$WORK/ordered-all" || { echo 'ERROR: no public migration order' >&2; exit 1; }
LC_ALL=C sort "$WORK/ordered-all" >"$WORK/ordered-sorted"
cmp --silent "$WORK/ordered-sorted" "$WORK/candidate-files" || {
  echo 'ERROR: published migration order is not the exact SQL inventory' >&2
  exit 1
}
LC_ALL=C comm -13 "$WORK/stable-files" "$WORK/candidate-files" >"$WORK/new-files"
while IFS= read -r name; do
  if grep -Fxq "$name" "$WORK/new-files"; then printf '%s\n' "$name"; fi
done <"$WORK/ordered-all" >"$WORK/ordered-new"
if [ "$TARGET_VERSION" = 3.11 ]; then
  # This rehearsal explicitly qualifies a release with unchanged SQL.
  migration_order "$STABLE_ROOT/install/migrations/README.md" >"$WORK/stable-order"
  cmp "$WORK/stable-order" "$WORK/ordered-all" || {
    echo 'ERROR: 3.11 requires the unchanged 3.9 migration order' >&2; exit 1;
  }
  cmp "$STABLE_ROOT/install/mediabot.sql" "$CANDIDATE/install/mediabot.sql" || {
    echo 'ERROR: 3.11 requires the unchanged 3.9 schema' >&2; exit 1;
  }
  test ! -s "$WORK/ordered-new"
  find "$CANDIDATE/install/migrations" -iname '*.sql' -printf '%P\n' \
    | LC_ALL=C sort >"$WORK/all-sql"
  cmp "$WORK/stable-files" "$WORK/all-sql"
elif [ ! -s "$WORK/ordered-new" ]; then
  echo "ERROR: no migration after stable $STABLE_VERSION; upgrade proof would be empty" >&2
  exit 1
fi
if [ "$TARGET_VERSION" != 3.7 ]; then
  mkdir "$WORK/committed"
  git -C "$REPO" archive --format=tar HEAD -- install/mediabot.sql install/migrations \
    | tar -xf - -C "$WORK/committed"
  if ! cmp --silent "$WORK/committed/install/mediabot.sql" "$CANDIDATE/install/mediabot.sql" \
    || ! diff -qr "$WORK/committed/install/migrations" "$CANDIDATE/install/migrations"; then
    echo 'ERROR: candidate database files differ from committed HEAD' >&2
    exit 1
  fi
fi
printf '%s_LINEAGE=OK stable=%s candidate=%s migrations=%s\n' \
  "$PROOF" "$STABLE_VERSION" "$SOURCE_VERSION" "$(wc -l <"$WORK/ordered-new" | tr -d ' ')"
cat "$WORK/ordered-new"
[ "$LINEAGE_ONLY" -eq 0 ] || exit 0

[ "${GITHUB_ACTIONS:-}" = true ] && [ "${CI:-}" = true ] || {
  echo 'ERROR: database trial is restricted to disposable GitHub Actions CI' >&2
  exit 1
}
[ -n "${GITHUB_SHA:-}" ] && [ -n "${GITHUB_WORKSPACE:-}" ] || {
  echo 'ERROR: exact GitHub candidate identity is required' >&2; exit 1
}
[ "$(git -C "$REPO" rev-parse HEAD)" = "$GITHUB_SHA" ] || {
  echo 'ERROR: checkout differs from selected CI candidate' >&2; exit 1
}
[ "$REPO" = "$(cd "$GITHUB_WORKSPACE" && pwd -P)" ] || {
  echo 'ERROR: repository differs from the CI checkout' >&2; exit 1
}
if [ "$CANDIDATE_KIND" = rehearsal ]; then
  EXPECTED_ROOT="/opt/mediabot-candidate/mediabot_v3-${TARGET_VERSION}-rehearsal-${GITHUB_SHA:0:12}"
else
  EXPECTED_ROOT="/opt/mediabot-candidate/mediabot_v3-${TARGET_VERSION}"
fi
[ "$CANDIDATE" = "$EXPECTED_ROOT" ] || {
  echo 'ERROR: database trial requires the exact unpacked CI candidate' >&2; exit 1
}
. /etc/os-release
[ "$ID" = debian ] && [ "$VERSION_ID" = 13 ] || {
  echo 'ERROR: database trial requires disposable Debian 13' >&2; exit 1
}
command -v mariadbd >/dev/null
command -v mariadb-dump >/dev/null
command -v mysqladmin >/dev/null
test "$(id -u)" -eq 0

SOCKET=/run/mysqld/mysqld.sock
install -d -m 0755 -o mysql -g mysql /run/mysqld
DB_LOG="$(mktemp /tmp/mediabot-stable-mariadb.XXXXXX.log)"
chown mysql:mysql "$DB_LOG"
mariadbd --user=mysql --datadir=/var/lib/mysql \
  --socket="$SOCKET" --pid-file=/run/mysqld/mysqld.pid \
  --bind-address=127.0.0.1 --log-error="$DB_LOG" &
DB_PID=$!
ready=0
for _ in $(seq 1 60); do
  if mysqladmin --protocol=socket --socket="$SOCKET" -uroot ping --silent; then
    ready=1; break
  fi
  if ! kill -0 "$DB_PID" 2>/dev/null; then cat "$DB_LOG" >&2; exit 1; fi
  sleep 1
done
[ "$ready" -eq 1 ] || { cat "$DB_LOG" >&2; exit 1; }

cat >"$WORK/root.cnf" <<EOF_CNF
[client]
user=root
socket=$SOCKET
default-character-set=utf8mb4
EOF_CNF
chmod 0600 "$WORK/root.cnf"
db() { mysql --defaults-extra-file="$WORK/root.cnf" "$@"; }
dump_db() {
  mariadb-dump --defaults-extra-file="$WORK/root.cnf" \
    --single-transaction --skip-comments --order-by-primary \
    --skip-extended-insert "$UPGRADE_DB" >"$1"
}
drift() {
  MEDIABOT_DB="$UPGRADE_DB" MEDIABOT_DB_USER=root MEDIABOT_DB_PASS='' \
    MEDIABOT_DB_SOCKET="$SOCKET" \
    perl "$CANDIDATE/tools/check_schema_drift.pl" --strict --types --indexes "$@"
}
recreate_db() {
  db --execute="DROP DATABASE IF EXISTS ${UPGRADE_DB}; CREATE DATABASE ${UPGRADE_DB} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
}
apply_new() {
  while IFS= read -r name; do
    echo "Applying post-$STABLE_VERSION migration: $name"
    bash "$CANDIDATE/install/db_migrate.sh" \
      --defaults-extra-file "$WORK/root.cnf" "$UPGRADE_DB" \
      "$CANDIDATE/install/migrations/$name"
  done <"$WORK/ordered-new"
}
assert_expected_drift() {
  if [ "$TARGET_VERSION" = 3.11 ]; then
    drift
    return
  fi
  local rc
  if drift --quiet; then rc=0; else rc=$?; fi
  [ "$rc" -eq 1 ] || {
    echo "ERROR: pre-upgrade drift must be 1, got $rc" >&2; exit 1;
  }
}

rss_state() {
  db --batch --skip-column-names "${1:-$UPGRADE_DB}" <<'SQL'
SELECT f.id_rss_feed, c.name, f.label, f.enabled, f.etag, f.last_poll_at,
       i.item_key, i.title, i.announced_at
FROM RSS_FEED f JOIN CHANNEL c USING (id_channel) JOIN RSS_ITEM i USING (id_rss_feed)
ORDER BY f.id_rss_feed, i.id_rss_item;
SQL
}

recreate_db
db "$UPGRADE_DB" <"$STABLE_ROOT/install/mediabot.sql"
assert_expected_drift
if [ "$TARGET_VERSION" != 3.7 ]; then
  db "$UPGRADE_DB" <<'SQL'
INSERT INTO CHANNEL (id_channel, name) VALUES (9101, '#release-rss');
INSERT INTO RSS_FEED (id_rss_feed, id_channel, label, url, url_hash, etag, last_poll_at)
VALUES (9201, 9101, 'release fixture', 'https://example.invalid/rss',
        SHA2('https://example.invalid/rss', 256), 'etag-before', '2026-01-01 10:00:00');
INSERT INTO RSS_ITEM (id_rss_feed, item_key, title, announced_at) VALUES
(9201, SHA2('announced', 256), 'Announced before upgrade', '2026-01-01 09:00:00'),
(9201, SHA2('pending', 256), 'Pending before upgrade', NULL);
SQL
  if [ "$TARGET_VERSION" = 3.11 ]; then
    db "$UPGRADE_DB" --execute="INSERT INTO RSS_EXCLUSION (id_channel, pattern) VALUES (9101, '^Excluded');"
    test "$(db --batch --skip-column-names "$UPGRADE_DB" \
      --execute="SELECT COUNT(*) FROM RSS_EXCLUSION WHERE id_channel=9101 AND pattern='^Excluded'")" = 1
  fi
  rss_state >"$WORK/rss-before"
  test "$(wc -l <"$WORK/rss-before")" -eq 2
fi
dump_db "$WORK/pre.sql"
apply_new
drift
if [ "$TARGET_VERSION" = 3.9 ]; then
  rss_state >"$WORK/rss-after"
  cmp "$WORK/rss-before" "$WORK/rss-after"
  test "$(db --batch --skip-column-names "$UPGRADE_DB" --execute='SELECT COUNT(*) FROM RSS_EXCLUSION')" = 0
  echo 'MB1519_RSS_STATE=OK'
fi
dump_db "$WORK/migrated.sql"
if [ "$TARGET_VERSION" = 3.11 ]; then
  cmp "$WORK/pre.sql" "$WORK/migrated.sql"
  echo 'MB1742_RSS_STATE=OK'
fi

recreate_db
db "$UPGRADE_DB" <"$WORK/pre.sql"
dump_db "$WORK/rollback.sql"
cmp --silent "$WORK/pre.sql" "$WORK/rollback.sql" || {
  echo "ERROR: logical rollback differs from stable $STABLE_VERSION" >&2; exit 1;
}
assert_expected_drift
echo "${PROOF}_ROLLBACK=OK"

apply_new
drift
dump_db "$WORK/reapplied.sql"
cmp --silent "$WORK/migrated.sql" "$WORK/reapplied.sql" || {
  echo "ERROR: post-$STABLE_VERSION reapplication is not deterministic" >&2; exit 1;
}
echo "${PROOF}_REAPPLY=OK"

# Start each release in a separate process with its own restored database.
# Never give the application the gate's root credentials or checkout modules.
if [ "$TARGET_VERSION" = 3.11 ]; then
  RESTART_ROOT="$(mktemp -d /tmp/mb1786.XXXXXXXX)"
  chmod 0711 "$RESTART_ROOT"
  git -C "$REPO" archive --format=tar refs/tags/3.9 | tar -xf - -C "$STABLE_ROOT"
  restart_pass="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  db <<SQL
CREATE USER 'mb1786'@'localhost' IDENTIFIED BY '$restart_pass';
GRANT ALL ON mb1786.* TO 'mb1786'@'localhost';
SQL
  for phase in candidate rollback reapply; do
    case "$phase" in
      candidate) tree="$CANDIDATE"; snapshot=migrated; expected="$SOURCE_VERSION" ;;
      rollback) tree="$STABLE_ROOT"; snapshot=rollback; expected=3.9 ;;
      reapply) tree="$CANDIDATE"; snapshot=reapplied; expected="$SOURCE_VERSION" ;;
    esac
    db --execute='CREATE DATABASE mb1786 CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci'
    db mb1786 <"$WORK/$snapshot.sql"
    # Use a known channel from the restored dump and prevent external polling.
    db mb1786 <<'SQL'
UPDATE CHANNEL SET description='console', auto_join=1 WHERE id_channel=9101;
UPDATE RSS_FEED SET enabled=0;
SQL
    rss_state mb1786 >"$WORK/$phase-before"
    mkdir "$RESTART_ROOT/app"
    cp -a "$tree/." "$RESTART_ROOT/app/"
    chown -R mediabot:mediabot "$RESTART_ROOT/app"
    (
      cd "$RESTART_ROOT/app"
      sudo -u mediabot env -i HOME="$PWD" PATH=/usr/bin:/bin \
        PERL5LIB="$REPO/local/lib/perl5" \
        perl "$REPO/t/lib/MB1786Restart.pl" "$phase" "$expected" <<<"$restart_pass"
    )
    rss_state mb1786 >"$WORK/$phase-after"
    cmp "$WORK/$phase-before" "$WORK/$phase-after"
    db --execute='DROP DATABASE mb1786'
    rm -rf "$RESTART_ROOT/app"
  done
  db --execute="DROP USER 'mb1786'@'localhost'"
  echo 'MB1786_SERVICE_ROLLBACK=OK'
fi

# Only after dump comparisons, on the disposable CI database. Check actual
# repository writes from an independent connection using the unpacked code.
if [ "$TARGET_VERSION" = 3.11 ]; then
  perl -I"$CANDIDATE" - "$UPGRADE_DB" "$SOCKET" "$REPO/t/lib/MB1787RSSLatency.pm" <<'MB1768_PERL'
use strict;
use warnings;
use DBI;
use Mediabot::Channel;
use Mediabot::Auth;
use Mediabot::RSS::Repository;

my ($db, $socket) = @ARGV;
die "unexpected fixture database\n" unless $db eq 'mediabot_rc311_upgrade';
my ($writer, $peer) = map {
    DBI->connect("DBI:MariaDB:database=$db;mariadb_socket=$socket", 'root', '',
        {RaiseError => 1, PrintError => 0, AutoCommit => 1})
} 1..2;
my $read = sub { scalar $peer->selectrow_array(shift, undef, @_) };
die "shared session\n" if $writer->selectrow_array('SELECT CONNECTION_ID()')
    == $read->('SELECT CONNECTION_ID()');

my $channel = Mediabot::Channel->new({id => 9101, dbh => $writer});
for my $pair ([key => 'fixture'], [chanmode => '+nt'], [auto_join => 1],
              [description => 'release check']) {
    my ($field, $value) = @$pair;
    my $set = "set_$field";
    for my $expected (qw(changed unchanged)) {
        my $status;
        die "channel $field $expected failed\n"
            unless $channel->$set($value, \$status) && $status eq $expected
                && $read->("SELECT `$field` FROM CHANNEL WHERE id_channel=9101") eq $value;
    }
}
my $status;
die "case-only channel update failed\n"
    unless $channel->set_description('Release check', \$status) && $status eq 'changed'
        && $read->('SELECT description FROM CHANNEL WHERE id_channel=9101') eq 'Release check';
my $repo = Mediabot::RSS::Repository->new(dbh => $writer);
my @feed = ('#release-rss', 'release fixture');
die "RSS disable failed\n" unless $repo->update_feed_setting(@feed, 'enabled', 'off') == 1;
die "RSS interval failed\n" unless $repo->update_feed_setting(@feed, 'interval', 17) == 1
    && $repo->update_feed_setting(@feed, 'interval', 17) == 2
    && $read->('SELECT poll_interval FROM RSS_FEED WHERE id_rss_feed=9201 AND enabled=0') == 1020;

my $rule = $repo->add_exclusion(9101, '^MB1768');
die "RSS exclusion insert failed\n" unless $rule->{status} eq 'added';
my $id = $rule->{id};
my $exists = sub {
    $read->('SELECT COUNT(*) FROM RSS_EXCLUSION WHERE id_channel=9101 AND id_rss_exclusion=? AND pattern=?',
        $id, '^MB1768');
};
die "RSS exclusion visibility failed\n" unless $exists->() == 1;
$writer->begin_work;
my $nested = eval { $repo->delete_exclusion(9101, $id); 1 };
die "caller transaction violated\n" if $nested || $writer->{AutoCommit};
$writer->rollback;
die "RSS exclusion delete failed\n" unless $repo->delete_exclusion(9101, $id) == 1
    && $exists->() == 0 && $repo->delete_exclusion(9101, $id) eq '0';
# Verify reconnect revocation from an independent MariaDB session.
my $auth = Mediabot::Auth->new(dbh => $writer);
$writer->do(q{INSERT INTO USER (id_user,nickname,id_user_level,auth)
    VALUES (97811,'mb1781_session',1,1),(97812,'mb1781_other',1,1)});
$auth->set_session_user('First',{id_user=>97811});
$auth->set_session_user('Second',{id_user=>97811});
$auth->retire_irc_sessions;
$writer->begin_work;
die "revocation used caller transaction\n" if $auth->flush_retired_irc_sessions || $writer->{AutoCommit};
$writer->rollback;
die "revocation unconfirmed\n" unless $auth->flush_retired_irc_sessions
    && $read->('SELECT COUNT(*) FROM USER WHERE id_user=97811 AND auth=0') == 1
    && $read->('SELECT COUNT(*) FROM USER WHERE id_user=97812 AND auth=1') == 1;
print "MB1781_SESSION_REVOCATION=OK\n";
# Change the operator on a separate connection after the lookup, before UPDATE.
require Mediabot::Helpers;
require Mediabot::User;
my $target = Mediabot::User->new({id_user=>97811,nickname=>'mb1781_session',dbh=>$writer});
my $actor = {uid=>97812,handle=>'mb1781_other'};
for my $case (['User',1,0],['Administrator',0,0],['Administrator',1,1],
              ['Master',1,1],['Owner',1,1]) {
    my ($role,$active,$expected)=@$case;
    $peer->do(q{UPDATE USER SET id_user_level=(SELECT id_user_level FROM USER_LEVEL WHERE description=?),
        auth=? WHERE id_user=97812},undef,$role,$active);
    my $ok=Mediabot::Helpers::_whois_authenticate($target,$actor);
    die "deferred auth mismatch for $role/$active\n"
        unless !!$ok == $expected && $read->('SELECT auth FROM USER WHERE id_user=97811') == $expected;
    $peer->do('UPDATE USER SET auth=0 WHERE id_user=97811');
}
print "MB1782_DEFERRED_AUTH=OK\n";
# Change state from the peer after the duplicate scan, before the real INSERT.
require Mediabot::ChannelBan;
{
    package MB1783::Bans;
    our @ISA = ('Mediabot::ChannelBan');
    sub active_ban_for_mask {
        my $self = shift;
        my $found = $self->SUPER::active_ban_for_mask(@_);
        my $change = delete $self->{after_scan};
        $change->() if $change;
        return $found;
    }
}
my $bans = MB1783::Bans->new(dbh=>$writer);
my %ban = (id_channel=>9101, channel_name=>'#release-rss', mask=>'*!uid97812@*',
    created_by=>97812, created_by_nick=>'mb1781_other', actor_level=>1,
    expires_seconds=>600, reason=>'MB1783', source=>'partyline');
my $count_bans = sub {
    $read->('SELECT COUNT(*) FROM CHANNEL_BAN WHERE id_channel=9101 AND mask=? AND active=1',$ban{mask});
};
my $set_role = sub {
    $peer->do(q{UPDATE USER SET id_user_level=(SELECT id_user_level FROM USER_LEVEL WHERE description=?)
        WHERE id_user=97812},undef,shift);
};
$set_role->('Master');
$bans->{after_scan}=sub { $set_role->('Administrator') };
my ($denied,$denial)=$bans->add_ban(%ban);
die "demoted operator inserted ban\n" unless !$denied && $denial && $count_bans->()==0;
$set_role->('Master');
$writer->begin_work;
my ($nested_id,$nested_error)=$bans->add_ban(%ban);
die "partyline joined caller transaction\n" if $nested_id || !$nested_error || $writer->{AutoCommit};
$writer->rollback;
$bans->{after_scan}=sub {
    my ($other_id,$error)=Mediabot::ChannelBan->new(dbh=>$peer)->add_ban(%ban);
    die "independent insert failed\n" unless $other_id && !$error;
};
my ($duplicate,$dup_error)=$bans->add_ban(%ban);
die "duplicate after stale scan\n" unless !$duplicate && $dup_error && !$bans->{after_scan} && $count_bans->()==1;
my $fresh=DBI->connect("DBI:MariaDB:database=$db;mariadb_socket=$socket",'root','',
    {RaiseError=>1,PrintError=>0,AutoCommit=>1});
my ($retry,$retry_error)=Mediabot::ChannelBan->new(dbh=>$fresh)->add_ban(%ban);
die "duplicate after reconnect\n" unless !$retry && $retry_error && $count_bans->()==1;
$fresh->disconnect;
print "MB1783_PARTYLINE_BAN=OK\n";
# Reproduce the old IRC check/insert race, then overlap real writers on two
# native sessions. The hook runs after the locked scan, before the INSERT.
{
    package MB1790::Bans;
    our @ISA = ('Mediabot::ChannelBan');
    sub _insert_under_channel_lock {
        my ($self,$channel,$mask,$insert)=@_;
        return $self->SUPER::_insert_under_channel_lock($channel,$mask,sub {
            my $race=delete $self->{during_insert};
            $race->() if $race;
            return $insert->();
        });
    }
}
my $racer=MB1790::Bans->new(dbh=>$writer);
my $competitor=Mediabot::ChannelBan->new(dbh=>$peer);
my %irc_ban=(%ban, source=>'irc', created_by=>97811, created_by_nick=>'mb1781_session');
my $check_one=sub {
    my ($mask,$owner)=@_;
    my ($count,$actual)=$peer->selectrow_array(
        'SELECT COUNT(*),MIN(created_by) FROM CHANNEL_BAN WHERE id_channel=9101 AND mask=? AND active=1',
        undef,$mask);
    die "duplicate or wrong ban owner\n" unless $count==1 && $actual==$owner;
};
my $stale_mask='*!uid17901@*';
$bans->{after_scan}=sub {
    my ($id,$err)=$competitor->add_ban(%ban,mask=>$stale_mask);
    die "peer insert failed\n" unless $id && !$err;
};
my ($stale_id,$stale_err)=$bans->add_ban(%irc_ban,mask=>$stale_mask);
die "stale IRC scan accepted\n" unless !$stale_id && $stale_err =~ /active ban already exists/;
$check_one->($stale_mask,97812);

$peer->do('SET SESSION innodb_lock_wait_timeout=2');
for my $source (qw(irc fullop partyline)) {
    my $mask='*!uid17902@*';
    $racer->{during_insert}=sub {
        my ($id,$err)=$competitor->add_ban(%ban,source=>$source,mask=>$mask);
        die "contending writer succeeded\n" unless !$id && $err && $peer->{AutoCommit};
    };
    my ($id,$err)=$racer->add_ban(%irc_ban,mask=>$mask);
    die "owner failed under contention\n" unless $id && !$err && !$racer->{during_insert}
        && $writer->{AutoCommit};
    $check_one->($mask,97811);
    $peer->do('UPDATE CHANNEL_BAN SET active=0 WHERE id_channel_ban=?',undef,$id);
}
$writer->begin_work;
my ($borrowed,$borrow_error)=$racer->add_ban(%irc_ban,mask=>'*!uid17903@*');
die "caller transaction disturbed\n" unless !$borrowed && $borrow_error && !$writer->{AutoCommit};
$writer->rollback;
$racer->{during_insert}=sub { die "injected insert interruption\n" };
my ($aborted,$abort_error)=$racer->add_ban(%irc_ban,mask=>'*!uid17903@*');
die "interrupted insert survived\n" unless !$aborted && $abort_error && $writer->{AutoCommit};
my ($recovered,$recover_error)=$competitor->add_ban(%ban,mask=>'*!uid17903@*');
die "peer cannot acquire released lock\n" unless $recovered && !$recover_error;
$check_one->('*!uid17903@*',97812);
print "MB1790_BAN_CONCURRENCY=OK\n";
require $ARGV[2];
MB1787RSSLatency::run($writer, $socket);
$_->disconnect for $peer, $writer;
print "MB1768_NATIVE_WRITES=OK\n";
MB1768_PERL
  perl -I"$CANDIDATE" -I"$REPO/t/lib" "$REPO/t/lib/MB1808ReminderLoad.pl" "$UPGRADE_DB" "$SOCKET"
  perl -I"$CANDIDATE" -I"$REPO/t/lib" "$REPO/t/lib/MB1814WriteRecovery.pl" "$UPGRADE_DB" "$SOCKET"
fi
