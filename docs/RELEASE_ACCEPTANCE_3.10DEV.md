# 3.10dev release readiness · MB1767

Reviewed 2026-12-16. Development stays on **3.10dev**. Stable **3.9**
remains the production reference. The Debian workflow uses 3.11 only as
a private rehearsal label. Publication remains on hold.

## Verified baseline

[MB1766](https://github.com/teuk/mediabot_v3/commit/0f2ec08f0c87c0345b257479feab26e73ed790d7)
(`3.10dev-20261216_101006`) is the last runtime change reviewed here.
The results below belong to that commit. Earlier host observations are
listed separately.

| Check | Result | Evidence |
| --- | --- | --- |
| Offline validation | 51,235/51,235 assertions passed in 198 s | [Perl 5.40 CI](https://github.com/teuk/mediabot_v3/actions/runs/49771935993) |
| Debian 13 | Fresh install, strict schema validation, 3.3 upgrade and 494/494 installation assertions passed | [Debian 13 job](https://github.com/teuk/mediabot_v3/actions/runs/49771935427/job/153332642939) |
| Upgrade from 3.9 | Unchanged schema and migration inventory, zero new migrations, RSS data preserved, dump restored and upgrade repeated | Same job, markers `MB1742_LINEAGE=OK`, `MB1742_RSS_STATE=OK`, `MB1742_ROLLBACK=OK` and `MB1742_REAPPLY=OK` |

The [upgrade tool](../tools/qualify_stable_upgrade.sh) compares the schema,
migration bytes and order against the [3.9 release](https://github.com/teuk/mediabot_v3/commit/30e56d38b85df2b0d6dd5885a49b34f4fd5f9928).
The [Debian workflow](../.github/workflows/debian13.yml) exercises the
unpacked candidate on a disposable database. A future SQL change requires
revisiting the unchanged-schema checks before release.

## Earlier measurements

The maintainer's 2026-12-16 reports used [MB1759](https://github.com/teuk/mediabot_v3/commit/e9bede2dac145035eb1f188cd188c2787f34363d)
(`3.10dev-20261216_065041`, Perl 5.40.1, MariaDB 11.8.9).

- **MB1760–MB1761.** The [database review](MARIADB_CONNECTION_REVIEW.md#qualification-evidence)
  records the compatibility setting, two independent connections and 22/22
  isolated transaction checks. The startup sample showed one DBI connection,
  one IRC login and zero automatic restarts.
- **MB1762.** In the isolated A/B comparison at 1,000 feeds, PONG p95 fell
  from 96.184 ms to 15.086 ms. Selection read one batch instead of ten
  with an eligible feed in the first batch. Each arm recorded 100 samples
  per phase, 700 overall. [Case 1182](../t/cases/1182_mb816_rss_feed_rotation.t)
  also covers a disabled first batch and failure during a later read.
  This measurement does not bound latency when many batches are ineligible.

## RSS endurance · MB1769

Run `perl t/test_commands.pl --filter '1172_'` without progress capture
to see the Linux memory series. The same runtime and event loop complete
12 cycles with 1,000 queued items per mode. Each cycle checks timer and
queue release through weak references, retries a failed acknowledgement
without sending again, then replays both rejected items from the simulated
repository. The test requires empty queues and receipt indexes and the
original notifier count after recovery.

The `MB1769` line reports process VmRSS in KiB before the cycles, at
saturation and after each recovery, plus the slowest paced drain in ms.
The process includes test fixtures and Perl may keep freed memory for reuse.
Compare recovered samples after warm-up. Measure live IRC latency separately.

## P0 · Remaining release checks

1. **Instance and recovery.** On a disposable instance of the selected build,
   record SHA and VERSION. Check startup, reconnect, JOIN and denial after
   privilege revocation. Complete the [MariaDB checks](MARIADB_CONNECTION_REVIEW.md#development-acceptance-for-mb1719mb1722)
   against notices and audit entries. Exercise application update and rollback
   with separate configuration. Verify restored data and IRC service independently.
2. **RSS under sustained load.** [Case 1172](../t/cases/1172_mb809_rss_paced_delivery.t)
   covers independent queue saturation, policy changes, stale timers and
   worker output after reconnect, and acknowledgement retry. Repeat these
   scenarios on the same isolated build. Verify delivery in the other mode
   during saturation and check for duplicate sends after failed acknowledgements.
   Record queue depth, process memory and IRC latency before, during and
   after repeated cycles. Investigate sustained growth.
3. **Publication decision.** Once a stable target is selected, prepare upgrade
   notes, changelog, version and publisher support. Recheck all gates on the
   frozen SHA, including the 3.9 upgrade. Verify reproducible archives and
   checksums and link the exact CI runs before deciding whether to tag.

## P1 · Feature checks

| Area | Automated coverage | Remaining observation on isolated IRC |
| --- | --- | --- |
| MetaAI | MB1759 requires a missing external fact before browsing ambiguous turns | In French and English, check banter and creative follow-ups without web attempts, then explicit research and uncertain factual answers. |
| IRCCloud | [Case 655](../t/cases/655_mb440_ban_enforce_raw_hostmask.t) checks exact UID matching, legacy globs, expiry, JOIN and auto-op | Observe the exact MODE mask and verify that a second UID on the same gateway remains unaffected. |
| Ban storage | [Case 69](../t/cases/69_channelban_db_safety.t) checks interrupted duplicate lookups and unknown removal counts | On disposable records, compare operator notices with a second session after an unconfirmed update. |

For each observation, record the SHA, date, environment, expected and actual
outcome and a redacted log reference. Keep unavailable checks open.
