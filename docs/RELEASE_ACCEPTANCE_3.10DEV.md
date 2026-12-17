# 3.10dev release readiness · MB1784

Reviewed 2026-12-17. Development stays on **3.10dev**. Stable **3.9**
remains the production reference. The Debian workflow uses 3.11 only as
a private rehearsal label. Publication remains on hold.

## Verified baseline

[MB1783](https://github.com/teuk/mediabot_v3/commit/6d62fef62e16cde47e55109e1792dc89325a8a25)
(`3.10dev-20261216_185650`) is the last runtime change reviewed here.
The results below belong to that commit. Earlier host observations are
listed separately.

| Check | Result | Evidence |
| --- | --- | --- |
| Offline validation | 51,795/51,795 assertions passed across 1,058 files in 241 s | [Perl 5.40 CI](https://github.com/teuk/mediabot_v3/actions/runs/49878276987/job/153706652059) |
| Debian 13 | Fresh install, strict schema validation, 3.3 upgrade and 494/494 installation assertions passed | [Debian 13 job](https://github.com/teuk/mediabot_v3/actions/runs/49878276901/job/153706652343) |
| Upgrade from 3.9 | Unchanged schema and migration inventory, zero new migrations, RSS data preserved, dump restored and upgrade repeated | Same job, markers `MB1742_LINEAGE=OK`, `MB1742_RSS_STATE=OK`, `MB1742_ROLLBACK=OK` and `MB1742_REAPPLY=OK` |

The [upgrade tool](../tools/qualify_stable_upgrade.sh) compares the schema,
migration bytes and order against the [3.9 release](https://github.com/teuk/mediabot_v3/commit/30e56d38b85df2b0d6dd5885a49b34f4fd5f9928).
The [Debian workflow](../.github/workflows/debian13.yml) exercises the
unpacked candidate on a disposable database. A future SQL change requires
revisiting the unchanged-schema checks before release.

## Progress since MB1767

The [previous review](https://github.com/teuk/mediabot_v3/blob/634c389e013027feb83d41974629e00042aecb66/docs/RELEASE_ACCEPTANCE_3.10DEV.md)
recorded 51,235 offline assertions at MB1766. The current suite adds 560
net assertions. The [five-step qualification campaign](QUALIFICATION_ROADMAP.md)
remains closed within its original scope. Its simulated IRC journeys did
not exercise the full login path.

| Changes | Evidence at MB1783 |
| --- | --- |
| MB1768 · MariaDB | The Debian job reported `MB1768_NATIVE_WRITES=OK` for channel settings and RSS exclusions across sessions, including unchanged settings. |
| MB1769 · RSS | The offline job completed the [12-cycle recovery workload](#rss-endurance--mb1769). |
| MB1770, MB1773 · MetaAI | Offline cases cover French and English reactions containing dates and requests to translate quoted text. Delivery checks reuse the history digest. |
| MB1771–MB1772 · Test execution | CI reports the 20 slowest test files. Isolated workshop and moon trials share dependency loading. Elapsed times across different workloads do not establish a speedup. |
| MB1774–MB1779 · Command workers | Offline tests cover setup failures after fork, failed timeout escalation, unreadable or malformed results, size limits and incomplete writes. Output requires a clean worker exit. |
| MB1780–MB1781 · IRC recovery | Offline cases cover stale JOIN and WHO timers and session cleanup. Debian reported `MB1781_SESSION_REVOCATION=OK`. |
| MB1782–MB1783 · Deferred privileges | Debian reported `MB1782_DEFERRED_AUTH=OK` and `MB1783_PARTYLINE_BAN=OK` for authority checks after WHOIS. The duplicate check at insertion does not establish uniqueness across simultaneous writers. |

## Application restart rehearsal · MB1786

After the dump comparisons, the Debian job starts three fresh foreground
processes in sequence. It pairs the unpacked candidate with the migrated
dump, the 3.9 tag with the restored dump, then the candidate with the
reapplied dump. Each process runs as the unprivileged CI account with a
private configuration and a database copy. Only the fixture copy enables
the console channel and disables RSS polling for this check.

The [loopback peer](../t/lib/MB1786Restart.pl) requires registration, a JOIN
for the restored channel, a matching PONG and a clean SIGTERM exit. The
job compares the RSS rows before and after each run. Look for three
`MB1786_IRC=OK` lines and the final `MB1786_SERVICE_ROLLBACK=OK` marker.
The exercise leaves systemd unit switching and recovery on the target
host open.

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

At MB1783, CI reported 175,396 KiB before load and 177,976 to
178,028 KiB across the 12 recovered samples. Maximum paced drain time
was 4.799 ms. This measures the test process and leaves PONG latency open.

## RSS rotation and PONG latency · MB1787

The [Debian probe](../t/lib/MB1787RSSLatency.pm) runs on the disposable
MariaDB database after the upgrade checks. It submits a PING before each
synchronous drain and waits for the matching PONG on a local socket pair.
The IRC transport, pacing, SQL reads and acknowledgements run normally.
An in-memory collector accepts the announcement instead of publishing it.

Each phase has 100 samples. Idle and recovery bracket three workloads of
1,000 enabled feeds. Only the first, last or no queued key matches SQL.
The probe checks one, ten and ten batch reads respectively, verifies the
winner and remaining queue depth, then retires the queue between samples.
The first workload leaves 900 candidates for future turns.

Read `pong_ms` and `drain_ms` as p50, p95, p99 and maximum in each
`MB1787 phase=` line. The four resident memory readings follow every 25
samples. Descriptor and notifier counts must return to baseline. Compare
timings within a run. Runner load and allocator retention affect these
measurements. This bounded probe does not establish hours-long stability
or remote network latency.

## P0 · Remaining release checks

Work in the following order. Keep publication on hold until the selected
build has evidence for each check.

1. **IRC recovery and authority.** On a disposable instance of the selected build,
   record SHA and VERSION. Check startup, reconnect, JOIN and denial after
   privilege revocation. Interrupt pending WHOIS and scheduled JOIN/WHO work,
   revoke rights from a peer session and reconnect. Require no stale output,
   no unauthorized write and one expected rejoin per channel. Repeat with
   a temporary revocation failure and check recovery before granting access.
   Complete the [MariaDB checks](MARIADB_CONNECTION_REVIEW.md#development-acceptance-for-mb1719mb1722)
   against notices and audit entries.
2. **Application rollback.** Exercise application update and rollback
   with separate configuration. Verify restored data and IRC service independently.
3. **RSS under sustained load.** [Case 1172](../t/cases/1172_mb809_rss_paced_delivery.t)
   covers independent queue saturation, policy changes, stale timers and
   worker output after reconnect, and acknowledgement retry. Repeat these
   scenarios on the same isolated build. Verify delivery in the other mode
   during saturation and check for duplicate sends after failed acknowledgements.
   Record queue depth, process memory and IRC latency before, during and
   after repeated cycles. Compare PONG p95 and p99 with the first eligible
   feed in the first batch, in the last batch and with no eligible feed.
   Investigate sustained growth.
4. **Publication decision.** Once a stable target is selected, prepare upgrade
   notes, changelog, version and publisher support. Recheck all gates on the
   frozen SHA, including the 3.9 upgrade. Verify reproducible archives and
   checksums and link the exact CI runs before deciding whether to tag.

## P1 · Feature checks

| Area | Automated coverage | Remaining observation on isolated IRC |
| --- | --- | --- |
| MetaAI | MB1759 and MB1770 cover ambiguous turns, dates and quoted instructions | In French and English, check banter and creative follow-ups without web attempts, then explicit research and uncertain factual answers. |
| IRCCloud | [Case 655](../t/cases/655_mb440_ban_enforce_raw_hostmask.t) checks exact UID matching, legacy globs, expiry, JOIN and auto-op | Observe the exact MODE mask and verify that a second UID on the same gateway remains unaffected. |
| Ban storage | [Case 69](../t/cases/69_channelban_db_safety.t) checks interrupted duplicate lookups and unknown removal counts | On disposable records, compare notices with peer reads after a lost acknowledgement and count active bans after concurrent inserts. |

For each observation, record the SHA, date, environment, expected and actual
outcome and a redacted log reference. Keep unavailable checks open.
