# 3.10dev release readiness · MB1791

Reviewed 2026-12-17. Development stays on **3.10dev**. Stable **3.9**
remains the production reference. The Debian workflow uses 3.11 only as
a private rehearsal label. Publication remains on hold.

## Verified baseline

[MB1790](https://github.com/teuk/mediabot_v3/commit/0acf5cbc50a0f70712586e8af6f6011cfa7c9b68)
(`3.10dev-20261217_072817`) is the last runtime change reviewed here.
The results below belong to that commit. Earlier host observations are
listed separately.

| Check | Result | Evidence |
| --- | --- | --- |
| Offline validation | 51,896/51,896 assertions passed across 1,058 files in 187 s | [Perl 5.40 CI](https://github.com/teuk/mediabot_v3/actions/runs/50001114398/job/154127410780) |
| Debian 13 | Fresh install, strict schema validation, 3.3 upgrade and 494/494 installation assertions passed | [Debian 13 job](https://github.com/teuk/mediabot_v3/actions/runs/50001114377/job/154127410687) |
| Upgrade from 3.9 | Unchanged schema and migration inventory, zero new migrations, RSS data preserved, dump restored and upgrade repeated | Same job, markers `MB1742_LINEAGE=OK`, `MB1742_RSS_STATE=OK`, `MB1742_ROLLBACK=OK` and `MB1742_REAPPLY=OK` |

The [upgrade tool](../tools/qualify_stable_upgrade.sh) compares the schema,
migration bytes and order against the [3.9 release](https://github.com/teuk/mediabot_v3/commit/30e56d38b85df2b0d6dd5885a49b34f4fd5f9928).
The [Debian workflow](../.github/workflows/debian13.yml) exercises the
unpacked candidate on a disposable database. A future SQL change requires
revisiting the unchanged-schema checks before release.

## Progress since MB1784

The [MB1784 review](https://github.com/teuk/mediabot_v3/blob/10e86975abe7de3b0ae5bc8c82e0a018aeca53c8/docs/RELEASE_ACCEPTANCE_3.10DEV.md)
recorded 51,795 offline assertions. MB1790 adds 101 net assertions.
The following results come from the two jobs linked above.

| Change | Verified behavior | Scope |
| --- | --- | --- |
| MB1785 · IRC reconnect | [Case 1223](../t/cases/1223_mb838_xauth_protocol_hooks.t) retires the operator, blocks reconnect until revocation succeeds and rejects late WHOIS replies for the same nick. | Native protocol dispatch with simulated connections and storage. |
| MB1786 · Rollback | All three processes joined the restored channel, answered PING and exited cleanly. RSS rows matched after each run. | Foreground processes, loopback IRC and MariaDB copies. |
| MB1787 · RSS | All 500 PONG samples arrived. Selection took one batch for the first eligible feed and ten for the last or none. | Local sockets and MariaDB with intercepted announcements. |
| MB1788 · MetaAI | [Case 1187](../t/cases/1187_mb818_meta_runtime.t) checks research, banter, a short follow-up, a rewrite and renewed research in French and English. Only the two research turns in each language searched and saved URLs. | Two simulated providers requesting web access and a third returning HTTP 429. |
| MB1789 · IRCCloud | [Case 655](../t/cases/655_mb440_ban_enforce_raw_hostmask.t) observed `MODE #room +b *!uid123@*` followed by KICK for the renamed target. The neighboring and tilde idents reached Fullop. Expiry restored eligibility. | Native JOIN and outbound IRC frames with SQLite and a Fullop observer. |
| MB1790 · Ban concurrency | `MB1790_BAN_CONCURRENCY=OK` confirmed one active ban with the expected owner under competing IRC, Fullop and Partyline writes. The peer could write after an interrupted insert. | Two MariaDB sessions using the [shared insertion path](../Mediabot/ChannelBan.pm). Direct SQL writers bypass this lock. |

## Progress since MB1767

The [previous review](https://github.com/teuk/mediabot_v3/blob/634c389e013027feb83d41974629e00042aecb66/docs/RELEASE_ACCEPTANCE_3.10DEV.md)
recorded 51,235 offline assertions at MB1766. The MB1783 suite added 560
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
| MB1782–MB1783 · Deferred privileges | Debian reported `MB1782_DEFERRED_AUTH=OK` and `MB1783_PARTYLINE_BAN=OK` for authority checks after WHOIS. MB1790 subsequently added channel locking for competing writers. |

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

### Reconnect resource sampling · MB1847

The reconnect fixture records the immediate descriptor count after the
command checks and the probe worker finish. Other workers can still own
pipes at this point. The peer requests a fresh sample for that round.
The bot samples its own descriptor table between loop callbacks, excluding
only the directory handle it opened to count descriptors. Three equal
counts at 50 ms intervals are required. Active workers and children still
awaiting reap reset the window. The peer fails after 300 polls of 10 ms
without a result.

Compare `initial_fd`, `busy_polls` and `fd` in each `MB1847_IDLE` line.
The stable second round remains the baseline. Any later increase fails
the gate. A stable count alone cannot identify which files are open.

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

At MB1790, CI reported 175,264 KiB before load and 177,764 to
177,800 KiB across the 12 recovered samples. Maximum paced drain time
was 3.305 ms. The PONG probe below runs in a separate process.

## RSS rotation and PONG latency · MB1787

The [Debian probe](../t/lib/MB1787RSSLatency.pm) runs on the disposable
MariaDB database after the upgrade checks. It submits a PING before each
drain and waits for the matching PONG on a local socket pair.
Since MB1892, drain time covers dispatch. The probe waits separately
for the isolated read after PONG and counts batches inside that child.
The IRC transport, pacing, SQL reads and acknowledgements run normally.
An in-memory collector accepts the announcement instead of publishing it.

From MB1874 onward, the probe warms the process watcher before recording
the baseline. PONG latency is sampled before waiting for the isolated
receipt worker. Each winning sample must confirm the SQL row before reset.
The separate MB1814 fixture holds an RSS_ITEM write lock, verifies PONG
while the UPDATE waits and checks recovery and replay with one acceptance.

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

### RSS delivery read locks · MB1891 and MB1892

The [recovery fixture](../t/lib/MB1814WriteRecovery.pl) records three
`MB1892_RSS_READ=OK` samples per row, each with a fresh pending article.

| Read | Locked table | Mode | Recovery |
| --- | --- | --- | --- |
| Exclusion rules | RSS_EXCLUSION | Paced | Fresh offer |
| Pending key selection | RSS_ITEM | Paced | Retry queued copy |
| Final feed check | RSS_FEED | Paced | Retry queued copy |
| Final feed check | RSS_FEED | Legacy | Fresh offer |

The child opens a second session at method entry, allowing the paced
join to finish before the final feed check is tested. The probe observes
a blocked query in the process list before sending PING. PONG must arrive
while the read is outstanding and before MariaDB error 1205. The fixture
requires one timeout, no output, no receipt and no quota use. After
unlock, the collector must accept exactly once and the receipt worker
must confirm the SQL row.

MB1891 included synchronous lock acquisition and the one-second timeout
in `locked_pong_ms`. MB1892 measures responsiveness during an established
lock wait. `recovery_pong_ms` includes dispatch of a fresh read. Neither
measurement represents end-to-end article latency.

### MB1790 measurements

| Phase | PONG p95 (ms) | PONG p99 (ms) | Maximum (ms) |
| --- | ---: | ---: | ---: |
| Idle | 0.322 | 0.336 | 2.230 |
| First eligible | 6.082 | 7.078 | 8.925 |
| Last eligible | 21.727 | 22.066 | 22.121 |
| None eligible | 20.640 | 23.893 | 24.485 |
| Recovery | 0.292 | 0.309 | 0.375 |

The process held nine descriptors at every sample. Resident memory rose
from 40,300 KiB at the first idle sample to 41,940 KiB at recovery.
All four recovery samples were identical. These figures describe this run
only and do not set a latency budget.

## Reminder load and IRC latency · MB1808

The [Debian probe](../t/lib/MB1808ReminderLoad.pl) runs in its own
process on the disposable upgrade database. A local IRC socket pair
feeds PRIVMSG events into the reminder entry point. The probe intercepts
the final offers and verifies the actual SQL claims. It omits unrelated
message processing and uses local Unix socket connections.

Each phase sends 100 PINGs at least 40 ms apart. Idle and recovery
bracket the same ten speakers repeated 100 times through the synchronous
API and through the live dispatcher, 13 spaced events, a burst of 320
distinct recipients and a new event for each of the 64 beyond the primary
queue. Since MB1810, all 320 must already be claimed and offered exactly
once by the end of the burst phase, in 20 serial batches. The 64 later
events test duplicate suppression. The gate rejects
missing PONGs, duplicate offers, incorrect recipients, failed claims,
orphan workers, session reuse and descriptor growth after warmup.

Each `MB1808 phase=` line reports PONG p50/p95/p99/max in milliseconds,
worker starts and rate, distinct reader sessions, maximum primary and overflow depths,
last observed busy time, cumulative claims, sampled parent RSS and child
RSS at connection time. RSS includes shared pages and must not be summed.
CPU milliseconds are process accounting deltas for the parent and reaped
children. The maximum wait measures a loop iteration between PINGs.
Latency and CPU depend on runner load. Compare paired phases within a run.

## P0 · Remaining release checks

Work in the following order. Keep publication on hold until the selected
build has evidence for each check.

1. **IRC recovery and authority (proposed MB1792).** Extend the MB1786
   loopback peer to drop the first connection and accept the next login
   from the same foreground process. Record SHA, VERSION and PID. Verify
   a fresh PONG and exactly one JOIN per channel on the second connection.
   Then combine the transport test with the MB1785 authority scenario.
   Interrupt pending WHOIS and scheduled JOIN/WHO work,
   revoke rights from a peer session and reconnect. Require no stale output,
   no unauthorized write and no old session restored. Repeat with
   a temporary revocation failure and check recovery before granting access.
   Complete the [MariaDB checks](MARIADB_CONNECTION_REVIEW.md#development-acceptance-for-mb1719mb1722)
   against notices and audit entries.
2. **Service rollback.** Repeat the MB1786 sequence under systemd on a
   disposable host with separate configuration. Check the running version,
   invocation ID, restart count, IRC registration and restored data at each
   step. Verify the previous unit and configuration can be restored.
3. **RSS under sustained load.** [Case 1172](../t/cases/1172_mb809_rss_paced_delivery.t)
   covers independent queue saturation, policy changes, stale timers and
   worker output after reconnect, and acknowledgement retry. Repeat these
   scenarios over several hours on one isolated build. Verify delivery in
   the other mode during saturation and check for duplicate sends after failed acknowledgements.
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
| MetaAI | MB1788 verifies web attempts, context, IRC output and saved URLs with simulated providers | With live providers in French and English, check banter and creative follow-ups without web attempts, then explicit research and uncertain factual answers. |
| IRCCloud | [Case 655](../t/cases/655_mb440_ban_enforce_raw_hostmask.t) checks exact UID matching, legacy globs, expiry, JOIN and auto-op | Confirm that a test IRC server applies and removes the exact mask, and permits a second UID on the same gateway to rejoin. |
| Ban storage | [Case 69](../t/cases/69_channelban_db_safety.t) checks interrupted duplicate lookups and unknown removal counts | Compare notices with peer reads after a lost commit acknowledgement. Hold one channel lock and verify a different channel can still accept a ban. |

For each observation, record the SHA, date, environment, expected and actual
outcome and a redacted log reference. Keep unavailable checks open.
