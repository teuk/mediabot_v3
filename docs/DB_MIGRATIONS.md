# Mediabot database migrations

This document explains how to keep an existing Mediabot database aligned with the schema shipped in `install/mediabot.sql`.

## Fresh install

For a fresh installation, use the normal installer/configuration flow.

The reference schema is:

```text
install/mediabot.sql
```

After the database has been created, validate it with:

```bash
cd /home/mediabot/mediabot_v3 || exit 1
perl tools/check_schema_drift.pl --conf=mediabot.conf --strict --types --indexes
```

A clean result should end with:

```text
Schema is in sync with the live database. No drift detected.
```

## Existing installation / upgrade

For an existing database, never assume that new tables are present just because the code was updated.

Recommended upgrade flow:

```bash
cd /home/mediabot/mediabot_v3 || exit 1
perl tools/check_schema_drift.pl --conf=mediabot.conf --generate-migration --types --indexes
```

Review the generated plan before applying anything. It can propose missing
tables, columns, required indexes and `CHANSET_LIST` rows, but it deliberately
does not generate destructive `DROP` statements. With `--indexes`, required
reference indexes are compared by name, uniqueness and ordered columns; extra
live-only indexes are intentionally ignored. Inspect the ordered migration list
below and apply every required structure and reference-data migration for the
target database.

On the supported Debian 13 path, use the local MariaDB administrator socket and
an explicit charset:

```bash
sudo mariadb --protocol=socket --default-character-set=utf8mb4
```

An installation that deliberately uses password authentication may instead run
`mariadb -u root -p --default-character-set=utf8mb4`. Keep the password in the
interactive prompt, never in the command line.

Then inside the SQL client:

```sql
SET NAMES utf8mb4;
USE mediabot;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260502_channel_ban.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260502_user_seen.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/mediabot_fun_commands_migration_20260512.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260515_claude_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260521_trivia_scores_note.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260603_karma_log.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260604_achievement_announce_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260604_chansets_mb115_mb118.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260706_channel_log_channel_ts.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260707_channel_report_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260707_didyoumean_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260707_factoid.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260707_factoids_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260708_onthisday_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260708_onthisday_digest_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260710_quotes_hits.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260724_lang_chansets.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260816_achievements_db.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260822_rss_feeds.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260823_legacy_schema_reconciliation.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260825_wit_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260827_spark_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260827_vdm_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260827_danstonchat_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260828_spark_action_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260902_hailo_policy_chansets.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260902_gemini_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260903_fullop_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260904_mbweb_sessions.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260905_quotes_512_contract.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260909_quip_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260911_radio_chanset.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260916_channel_timezone.sql;
SOURCE /home/mediabot/mediabot_v3/install/migrations/20260921_quotes_anonymous_author.sql;
-- For an existing MetaAI pilot, use tools/meta_ai_channels.pl --adopt-legacy --apply instead.
SOURCE /home/mediabot/mediabot_v3/install/migrations/20261018_metaai_chanset.sql;
-- Optional for configuring RSS exclusions.
SOURCE /home/mediabot/mediabot_v3/install/migrations/20261128_rss_exclusions.sql;
```

Then run the checker again:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --strict --types --indexes
```

## Migration order

The authoritative, complete and ordered list of migrations is maintained in
`install/migrations/README.md`. For an existing database, apply migrations in
this order unless a later release note says otherwise:

```text
20260502_channel_ban.sql
20260502_user_seen.sql
mediabot_fun_commands_migration_20260512.sql
20260515_claude_chanset.sql
20260521_trivia_scores_note.sql
20260603_karma_log.sql
20260604_achievement_announce_chanset.sql
20260604_chansets_mb115_mb118.sql
20260706_channel_log_channel_ts.sql
20260707_channel_report_chanset.sql
20260707_didyoumean_chanset.sql
20260707_factoid.sql
20260707_factoids_chanset.sql
20260708_onthisday_chanset.sql
20260708_onthisday_digest_chanset.sql
20260710_quotes_hits.sql
20260724_lang_chansets.sql
20260816_achievements_db.sql
20260822_rss_feeds.sql
20260823_legacy_schema_reconciliation.sql
20260825_wit_chanset.sql
20260827_spark_chanset.sql
20260827_vdm_chanset.sql
20260827_danstonchat_chanset.sql
20260828_spark_action_chanset.sql
20260902_hailo_policy_chansets.sql
20260902_gemini_chanset.sql
20260903_fullop_chanset.sql
20260904_mbweb_sessions.sql
20260905_quotes_512_contract.sql
20260909_quip_chanset.sql
20260911_radio_chanset.sql
20260916_channel_timezone.sql
20260921_quotes_anonymous_author.sql
20261018_metaai_chanset.sql
20261128_rss_exclusions.sql
```

A fresh install uses `install/mediabot.sql` directly and must NOT apply this
historical stack. `tools/check_schema_drift.pl` checks tables, columns, optional
normalized types and missing `CHANSET_LIST` rows. With `--indexes`, it also
compares every required reference index. It does not infer arbitrary
non-`CHANSET_LIST` reference data, so those data migrations must still be
reviewed and applied when upgrading.

## mbweb persistent sessions (20260904)

`20260904_mbweb_sessions.sql` creates the durable `MBWEB_SESSION` table used
by the mbweb production session store. The migration is idempotent and creates
only schema objects; it does not create a database account or grant privileges.

For the MB723-C development pilot, apply the migration before starting mbweb,
then grant the dedicated mbweb account only read access to the Mediabot data it
serves and `SELECT`, `INSERT`, `UPDATE`, `DELETE` on `MBWEB_SESSION`. Keep those
account and grant operations outside the migration so each installation can use
its own private identity and credential lifecycle.

## Quote text capacity (20260905)

`Mediabot::Quotes` accepts quote text up to 512 characters. Fresh databases
therefore define `QUOTES.quotetext` as `VARCHAR(512) NOT NULL`, and existing
databases use `20260905_quotes_512_contract.sql` to reach the same definition.

The migration preserves every row, safely widens known 255- and 360-character
legacy columns, and is safe to replay. It refuses an unexpected table or column
shape, `NULL` data, text longer than the application contract, and any existing
capacity above 512 that would otherwise be narrowed.

## Anonymous quote attribution (20260921)

Anonymous quote additions cannot use `id_user=0`: zero is not a valid
`USER.id_user` and is rejected by the canonical foreign key. Fresh databases
store an anonymous author as SQL `NULL`. Existing databases converge through
`20260921_quotes_anonymous_author.sql`, which:

- accepts only an integer `QUOTES.id_user` shape and rejects unexpected foreign
  keys before changing it;
- widens the column to nullable `BIGINT UNSIGNED`;
- converts historical zero or orphan attribution to `NULL` without changing
  quote text;
- rebuilds `fk_quotes_user` with `ON DELETE SET NULL ON UPDATE CASCADE` so
  account removal does not erase quotations.

Apply this migration together with the MB755 code before repeating anonymous
write tests or promoting `quotes-v3` from `observe` to `on`.

## Native RSS persistence (20260822)

`20260822_rss_feeds.sql` adds the persistent storage used by Mediabot's native
per-channel RSS/Atom feature:

```text
RSS_FEED
RSS_ITEM
```

`RSS_FEED` stores channel subscriptions and polling metadata. `RSS_ITEM` stores
durable item keys used for first-fetch baselines and duplicate suppression.
The migration is idempotent and does not enable polling by itself; command
routing and asynchronous fetching are separate runtime steps.

For an existing installation, back up the configured database before applying
the migration, then validate the RSS schema delta with the normal drift checker.
Historical unrelated drift must be reviewed separately rather than silently
rewritten as part of the RSS rollout.

To enable per-channel regexp rules for automatic RSS announcements on an
existing database, apply `20261128_rss_exclusions.sql`. It creates the optional
`RSS_EXCLUSION` table. Existing subscriptions and item history carry over,
and RSS keeps working before this migration. See [RSS operations](RSS_LIMITS.md)
for command examples and grants for table-scoped SQL accounts.

## Long-lived schema reconciliation (20260823)

`20260823_legacy_schema_reconciliation.sql` is a compatibility migration for
databases whose history predates the canonical stable 3.3 schema. A fresh
installation does not need historical migrations, and the normal real
3.3-to-current migration path is already validated to converge with a current
fresh database.

The reconciliation migration is intentionally fail-closed. Before narrowing
numeric types, restoring unique prefix indexes or adding foreign keys, it
checks the existing data for negative/out-of-range values, duplicate key
prefixes, zero dates and orphan references. Unsafe data stops the migration
instead of being silently rewritten.

The migration also normalizes audited historical table defaults/text columns to
`utf8mb4_unicode_ci`, restores canonical required indexes and foreign-key
names/rules, and preserves unrelated extra indexes that may be local performance
tuning.

`USER.hostmasks_legacy` is deliberately **not** dropped. Long-lived databases
may still contain compatibility values not represented by `USER_HOSTMASK`; any
future removal requires a separately proven data migration.

For a long-lived database, rehearse this migration on a clone first and take a
database backup before applying it to the real instance. After application,
validate with:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --strict --types --indexes --allow-extra-column USER.hostmasks_legacy
```

The compatibility allowance is deliberately exact: only
`USER.hostmasks_legacy` is accepted. Any other extra table or column remains
schema drift and still fails strict validation. The broader `--ignore-extra`
option remains available for explicit diagnostics, but is not the MB695
release-validation path.

## Useful commands

Report-only mode:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf
```

Strict mode for automation:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --strict --types --indexes
```

Preview SQL for missing tables, columns, required indexes and
`CHANSET_LIST` rows:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --generate-migration --types --indexes
```

Also compare normalized column definitions:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --types
```

Ignore extra legacy tables/columns:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --ignore-extra
```

## CHANNEL_LOG composite index (20260706)

`20260706_channel_log_channel_ts.sql` adds a composite index
`idx_channel_log_channel_ts (id_channel, ts)` to speed up the hot queries that
filter by channel then bound or sort by time (`m check` / stats, achievements
hourband, period reports). It is idempotent: a guarded stored procedure checks
`information_schema.STATISTICS` and only creates the index if missing, so it can
be replayed safely. It removes no existing index, adds no table or column, and
touches no data.

Note: once the composite `(id_channel, ts)` exists, the standalone
`idx_channel_log_id_channel (id_channel)` becomes a left-prefix duplicate. It is
kept for now (removing an index is a separate, explicitly-approved decision per
the 3.3 direction); it can be dropped later if write cost matters. Measure with
`tools/measure_channel_log.pl --conf=mediabot.conf` before and after applying
the migration to confirm the optimiser picks the composite index.

## QUOTES hall-of-fame index (20260710)

`20260710_quotes_hits.sql` adds `QUOTES.hits` and the composite index
`idx_quotes_channel_hits (id_channel, hits)`. The same index is present in the
fresh reference schema, so fresh installs and upgraded databases have the same
query support.

The drift checker compares these indexes when `--indexes` is supplied.
Verify the two release-critical composite indexes explicitly as an independent
certification check:

```sql
SHOW INDEX FROM CHANNEL_LOG WHERE Key_name = 'idx_channel_log_channel_ts';
SHOW INDEX FROM QUOTES      WHERE Key_name = 'idx_quotes_channel_hits';
```

## Achievements DB persistence (20260816)

`20260816_achievements_db.sql` moves achievement unlocks and progress from the
release-local `var/achievements.json` file into MariaDB.

The model separates a durable per-channel profile from the IRC identities that
have been observed for it:

```text
ACHIEVEMENT_PROFILE
  └─ ACHIEVEMENT_IDENTITY  (nick + user@host + channel aliases)
  ├─ ACHIEVEMENT_UNLOCK
  └─ ACHIEVEMENT_PROGRESS
```

Identity matching is intentionally conservative. Exact triplets win; a known
registered `USER.id_user` is authoritative; an exact `user@host` can follow a
nick change; and the same nick can follow a host variation only when the ident
or host still matches. Ambiguous nick-only collisions are not merged.

After the migration is applied, the first Mediabot startup imports any existing
legacy JSON state idempotently and renames the source file to
`achievements.json.migrated-<timestamp>`.

### MB646 operational upgrade runbook

This procedure is for an **existing** Mediabot instance. A fresh installation
uses `install/mediabot.sql` and must not replay the historical migration stack.

Before changing anything, run the Doctor against the configuration actually used
by the instance:

```bash
perl tools/mediabot_doctor.pl --conf=mediabot.conf
```

Before MB646 is applied, completely absent achievement tables are a supported
legacy **runtime** state: Mediabot keeps using JSON fallback. The Doctor reports
that fallback, but its delegated schema-drift check also sees the four required
MB646 tables as missing. Therefore an otherwise healthy pre-MB646 instance is
expected to finish with an overall `UNSAFE` verdict until the migration is
applied. JSON fallback means the old runtime can still operate; it does **not**
mean that updating/restarting the new code against the unmigrated database is
safe.

A **partial** MB646 schema is different again and must be investigated rather
than treated as a normal upgrade starting point.

For the migration itself:

1. stop the Mediabot instance so achievement state cannot change during the
   transition;
2. back up the configured database;
3. connect to that database with `utf8mb4` enabled;
4. apply `install/migrations/20260816_achievements_db.sql`;
5. while the bot is still stopped, verify schema and migration state;
6. restart the instance;
7. run the Doctor again against the live instance.

The pre-restart checks can be performed with:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --strict --types --indexes
perl tools/mediabot_doctor.pl --conf=mediabot.conf --domain database --domain migrations
```

Then restart the instance using its normal systemd/deployment contract and run:

```bash
perl tools/mediabot_doctor.pl --conf=mediabot.conf
```

On the first DB-backed startup, Mediabot imports legacy achievement state
transactionally. If the DB is still empty it can merge the live JSON file with
compatible archived releases from the **same deployment family**:

```text
<root>.NNN
<root>.old.YYYYMMDD_HHMMSS
```

Sibling deployment families are deliberately ignored. For example, an instance
running from `mediabot3` must not import achievement state from
`mediabot_v3.*`.

Only the live legacy JSON file is renamed after a successful import:

```text
var/achievements.json
→ var/achievements.json.migrated-<timestamp>
```

Historical archive files are left untouched. If the import fails, its database
transaction is rolled back and the live JSON is not archived as migrated.

For an instance whose MB646 tables are already populated, startup does not
repeat the historical archive-family scan. Any live legacy JSON still present
can still be merged idempotently; otherwise MariaDB simply remains the source
of truth.

## Debian 13 stable-upgrade CI gate

The 3.9 gate starts with `install/mediabot.sql` from the annotated `3.7` tag.
It checks the schema and migration files against the candidate commit and
selects only the migrations added since 3.7. The MariaDB trial seeds one
existing RSS subscription, its last poll metadata, an announced item and a
pending item. It requires the same rows after upgrade, an empty new exclusion
table, a successful logical restore and an identical result after reapplication.
The 3.3 path and the historical 3.5-to-3.7 gate keep their separate roles.

With the tagged history available and the candidate archive extracted, you
can verify the SQL lineage locally without starting a database:

```bash
bash tools/qualify_stable_upgrade.sh 3.9 --repo "$PWD" \
  --candidate /path/to/extracted/mediabot_v3-3.9-rehearsal-COMMIT --lineage-only
```

Run from the checkout of the exact archive commit. The SQL trial runs in the
Debian 13 workflow. See [the full 3.9 qualification plan](RELEASE_ACCEPTANCE_3.9.md).

For the 3.7 candidate, MB787 adds a separate upgrade from the annotated
stable `3.5` tag to the unpacked, non-publishable rehearsal archive. It checks
every released 3.5 migration byte for byte, verifies the public migration
order covers every SQL file exactly once, and applies only post-3.5 migrations
to a disposable MariaDB database. Exact logical rollback and deterministic
reapplication are required. The historical 3.3 path below remains in place.

The Debian 13 workflow now validates the database upgrade boundary from the
actual stable `3.3` Git tag to the current development tree.

The gate deliberately does **not** maintain a hand-written "3.3 schema"
fixture. Instead it exports `install/mediabot.sql` and the migration inventory
from Git tag `3.3`, creates a real MariaDB database from that released schema,
and first requires the current strict drift checker to detect that the stable
database is behind:

```text
stable 3.3 schema
    -> current strict drift check must return drift
```

It then compares the migration inventories. A migration already present in the
stable tag must still exist and its SHA-256 must be unchanged. New migration
files are selected from the current tree and ordered by their exact entries in
`install/migrations/README.md`.

Each post-3.3 migration is applied through the real helper:

```bash
install/db_migrate.sh \
  --defaults-extra-file /path/to/private-mysql.cnf \
  mediabot_upgrade \
  install/migrations/<migration>.sql
```

The private option file is mode `0600`; credentials are therefore not placed on
the command line. The historical interactive form remains supported for human
operators:

```bash
install/db_migrate.sh mediabot install/migrations/<migration>.sql root
```

After all post-3.3 migrations, the current checker must pass:

```bash
perl tools/check_schema_drift.pl --strict --types --indexes
```

MB725 adds recovery evidence around that same supported path. Before any
migration, the disposable database is captured in a deterministic private
pre-upgrade logical dump. After the first successful upgrade, CI drops and
recreates the disposable database; the dump is restored and a new dump is
compared byte-for-byte with the original. The strict checker must once again report the
expected stable-3.3 drift. The ordered migrations are then reapplied, strict
drift must return clean, and the two independently migrated final dumps must be
identical. All four temporary dumps and the private option file are removed by
the step cleanup trap.

This is an automated database-upgrade proof. It does not replace the final
manual upgrade rehearsal against a backed-up real instance, nor the separate
systemd/IRC runtime acceptance checks.

## Safety rules

Do not apply generated SQL blindly.

The checker deliberately does not generate `DROP TABLE` or `DROP COLUMN` statements.

Before applying migrations to a production database:

1. stop the bot if the migration touches tables used at runtime;
2. create a database backup;
3. apply migrations with `SET NAMES utf8mb4`;
4. run `tools/check_schema_drift.pl --strict --types --indexes`;
5. only then restart the bot.

Note: `tools/check_schema_drift.pl` checks schema structure. Reference data migrations such as `20260515_claude_chanset.sql` must still be applied when upgrading an existing database.

MB734 registers the default-off `Radio` capability. Apply after Quip with
`SOURCE /home/mediabot/mediabot_v3/install/migrations/20260911_radio_chanset.sql;`
It does not enable a channel. See [radio setup](RADIO.md) for the local API and HTTPS clients.

## Channel civil time (20260916)

`20260916_channel_timezone.sql` adds an IANA timezone to `CHANNEL`. Existing
rows deliberately default to `UTC`. After the code is deployed, set each
channel through IRC, for example:

```text
!chanset #channel timezone Europe/Paris
```

The command validates the name with `DateTime::TimeZone`, updates the live
channel object and clears legacy Night Owl / Early Bird unlocks and progress
for that channel. They are then recomputed from message history in the new
timezone. A direct SQL `UPDATE` skips that reconciliation and should not be
used for this migration.

MariaDB named-timezone conversion must be available. On Debian, populate the
system timezone tables if this probe returns `NULL`:

```sql
SELECT CONVERT_TZ('2026-01-15 12:00:00', '+00:00', 'Europe/Paris');
```

## MetaAI reference data (MB842)

`20261018_metaai_chanset.sql` only registers the `MetaAI` chanset in the existing
`CHANSET_LIST` table; it changes no schema and enables no channel. Before running
a general upgrade on an existing MetaAI pilot, preview and apply
`tools/meta_ai_channels.pl --conf FILE --adopt-legacy [--apply]` as the bot owner.
That transaction registers the flag and adopts only known channels that were
previously allowed by `meta_ai.CHANNELS`, `meta_ai.ENABLED` and `+chatGPT`.
Registering the flag first with SQL intentionally switches to an empty opt-in
policy; subsequent adoption cannot resurrect a channel disabled by an operator.
See `docs/META_AI.md` for the transition and rights.
