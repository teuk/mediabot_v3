# Mediabot architecture roadmap

Current continuation: [qualification roadmap](QUALIFICATION_ROADMAP.md), accepted
on 2026-11-13. The [IRC contract assessment](IRC_CONTRACT_ROADMAP.md) retains its
bounded verdicts. The bounded architecture chapter below remains the historical
record; do not reopen broad extraction work by default.

MB2251 (2026-12-31) adds a bounded MariaDB readiness probe in the
existing worker pool before primary IRC runtime reconnects. Case 745
covers admission, overlapping requests, late results and parent recovery.
See the [MariaDB review](MARIADB_CONNECTION_REVIEW.md) for remaining
synchronous operations. Live outage behavior remains unverified.

MB1937 (2026-12-22) extends the public IGNORES timeout policy to a
single missing scope under AutoCommit. A confirmed lock timeout drops
that message and leaves the warm scope intact. The next message can
reload the missing rules. Case 390 covers both cache directions under
SQLite contention with RaiseError on and off, plus private lookups.

MB1936 (2026-12-22) records a hostmask cursor lock timeout before
finish can clear the error. A second lookup in the same PRIVMSG uses
the existing timeout guard. Partial results establish neither identity
nor guest status. Case 591 covers the next message, ordinary errors,
driver-specific codes and caller-owned transactions.

MB1935 (2026-12-22) reports account lookup failures from the database
handle for prepare and the statement handle for execute. Legacy adapters
without `errstr` retain the global DBI diagnostic. If details are missing,
the log names the failed operation. Case 591 checks the diagnostics and
the absence of Perl warnings. Authentication and retry rules are unchanged.

MB1934 (2026-12-22) sampled local recovery on 502f17cd with Debian 13,
Perl 5.40.1 and IO::Async 0.805. Two separate probes covered different
failure paths.

* Run `perl tools/qualification/saturation.pl NEW.json --timed-cycles 30`
  with a new output path. The local socket fixture delivered all 120 timed
  messages once, in order per channel. Peak PONG latency was 1.26 ms
  during blocked output. Connected descriptor and notifier counts
  returned to baseline each cycle. RSS rose by 48 KiB from the
  first to the last timed sample.
* A separate, ad hoc Linux probe ran 600 sequential AsyncWorker jobs in
  each of two fresh processes. Every ten jobs included eight returns,
  one exception and one five-second sleep with a 50 ms timeout. All
  1,200 callbacks matched the expected outcome. After each completion
  and a nonblocking loop turn, the registry was empty, the child's
  /proc entry was absent and the parent had six descriptors and one
  notifier. Peak parent RSS after job 100 was 20 and 0 KiB above the
  respective job-100 samples.

This short check does not repeat the [300-cycle qualification](QUALIFICATION_ROADMAP.md)
or measure concurrent workers under live traffic. Observe loop delays,
RSS, child turnover and queue pressure together on DEV before drawing
long-term conclusions.

MB1933 (2026-12-22) extends the disposable Debian MariaDB probe to
exercise the primary reconnect routine after a rejected session setup.
It checks connection ownership, keepalive deferral, foreground recovery,
UTC, utf8mb4 and health metrics. See the [connection review](MARIADB_CONNECTION_REVIEW.md).

MB1932 (2026-12-22) prepares the literal host once per uncached message
account scan and builds IRC prefix variants lazily at most once across
candidate rows. The cursor, specificity ranking, cloak fallback and
authentication steps are unchanged. Case 591 covers tied masks, distinct
prefixes on one host and scans requiring no variants.

MB1931 (2026-12-22) reads the channel notice and optional membership
together for a known JOIN account. A lock timeout ends this lookup.
Guests and ordinary membership errors retain the notice-only read.
Case 62 checks scope, modes, greeting, notice and recovery after contention.

MB1930 (2026-12-22) reads global and channel ignore masks together on
a public AutoCommit lookup when both caches are cold. A reported lock
timeout drops that message without caching either result. Other errors
fall back to separate reads. Private and mixed-cache paths retain their
scope. Cases 390 and 391 cover matching, invalidation and recovery.

MB1929 (2026-12-22) maps [synchronous SQL on the IRC loop](MARIADB_CONNECTION_REVIEW.md#mb1929--synchronous-sql-on-the-irc-loop).
Offline contention puts public ignore checks and JOIN notice fallback
first. MariaDB latency and live traffic distribution remain unmeasured.

MB1928 (2026-12-22) stops further claims for a recipient when an
explicit output refusal is followed by a release lock timeout. With an
event loop, retry only the conditional release once on the same AutoCommit
handle. No IRC output is replayed. A persistent lock can leave the row
marked delivered. Case 397 covers recovery, changed rows and shutdown.

MB1927 (2026-12-22) uses nested IO::Async deferrals when registration
of the post-lock timer throws. This allows another I/O round before the
next claim. If deferral also fails, delivery continues inline. Case 1226
covers stale timers, disconnection and refusal of either deferral.

MB1926 (2026-12-22) makes reminder drains, timer retries and post-lock
continuations single-use. A failed registration leaves no runnable action.
Case 1226 checks that late callbacks cannot repeat claims or start a
second worker while new JOINs keep the same queue alive.

MB1925 (2026-12-22) retains both reminder lookup tiers across a timer
registration exception and tries once more on the next loop turn.
A failed retry releases the queue and logs the lookup count without
recipient details. SQL rows remain pending. Case 1226 covers recovery,
stale callbacks, shutdown and scheduler failures.

MB1924 (2026-12-22) counts each eligible reminder retry refused when
both queue tiers fill during a failed lookup. A newer queued trigger
still supersedes its retry. Case 1226 covers full and partial admission
and checks that saturation logs only one warning per queue.

MB1923 (2026-12-22) yields the IRC loop after a reminder claim lock
timeout before continuing with the next recipient in the same batch.
The queue stays busy and rechecks expiry and connection context on
resume. Case 1226 covers ordered continuation and disconnection.

MB1922 (2026-12-21) stops the current recipient's reminder batch on a
claim lock timeout. Unclaimed reminders remain eligible on the next JOIN
or PRIVMSG. Lost races and other claim errors still allow later candidates.
Case 397 checks both DBI error modes and delivery after the lock clears.

MB1921 (2026-12-21) skips further debug-only USER.auth queries after
a lock timeout within one account resolution. All four diagnostic stages
remain visible. Autologin and session confirmation stay independent.
Case 591 covers both DBI error modes and recovery on the next lookup.

MB1920 (2026-12-21) avoids a second account candidate query after a
reported prepare or execute lock timeout in one PRIVMSG. Matching requires
the same message, prefix, revision and AutoCommit connection. Case 591
checks that the result remains uncertain, recovery and timing counters.
Fetch errors and other failures retain their existing retry behavior.

MB1919 (2026-12-21) indexes surviving account IDs once during hourly
Auth expiry. A sweep with no newly affected IDs skips the extra pass.
Case 591 counts survivor reads and checks shared accounts, duplicate
expired nicknames and numeric IDs. The 100-account SQL batch is unchanged.

MB1918 (2026-12-21) adds [release retention](../install/RELEASE_RETENTION.md).
Preview is read-only. Opt-in cleanup keeps three numbered backups in
addition to the live tree. Case 1336 exercises the native update lock,
successful rotation, rollback, protected paths and the standalone planner.

MB1917 (2026-12-21) uses a focused default offline suite locally and in
CI. The profile on 09c78f41 counted 53,302 assertions in 1,058 files.
The 132 extended files account for 26,658 assertions. Use `--full`
for the complete suite. Case 843 verifies discovery and selection.

MB1916 (2026-12-21) applies the current IRC CASEMAPPING to Wit/Quip
flood detection and late candidate checks. For ambiguous names the guard
keeps separate bounded histories per mapping across ISUPPORT changes.
Case 1048 checks split bursts, distinct rooms and expiry at 180 seconds.

MB1915 (2026-12-21) scopes Quip and mixed-mode room history and
speaker labels to the connection's IRC CASEMAPPING. Changes discard
ambiguous context, previous replies and bot pressure. Case 1048 checks
the actual context passed to a simulated executor across distinct rooms.

MB1914 (2026-12-21) applies the current IRC CASEMAPPING to pending
Wit/Quip requests and their 90-second provider interval. Case 1048
checks aliases, late ISUPPORT changes and failed provider attempts.
Conversation content and the independent delivery interval are unchanged.

MB1913 (2026-12-21) uses the connection's IRC CASEMAPPING for
Wit/Quip delivery cooldowns and nested sends. The sender records
each mapping's key so later ISUPPORT changes retain delivery history.
Cases 934 and 1049 cover aliases and preserve the original wire target.

MB1912 (2026-12-21) rejects reentrant Wit/Quip sends on the same
channel until the outer attempt returns. Case 934 covers clock, state
and transport callbacks, independent channels, failure recovery and
the existing 120-second cooldown after successful delivery.

MB1911 (2026-12-21) rechecks the Wit/Quip sender kill switch after
each pre-delivery clock callback. Case 934 simulates disarming during
either read and verifies that a blocked attempt consumes no send quota.

MB1910 (2026-12-21) rejects inactive or stale IRC generations before
Wit/Quip switch lookups. Quip and mixed replies also skip lookups
when the channel is busy. The post-lookup snapshot remains mandatory.
Case 1049 covers departure before and during authorization.

MB1909 (2026-12-21) checks only the switches required by the selected
conversation style at candidate evaluation and again before sending.
Mixed replies still require both grants. Case 1049 verifies lookup
counts, errors and revocation between those checks.

MB1908 (2026-12-21) carries lock timeouts from Wit/Quip admission into
language selection for the same public line. Cached grants and language
choices remain usable. Cases 940 and 1049 cover routing and recovery.
The Debian fixture locks the catalogue and membership tables separately.

MB1907 (2026-12-21) snapshots synchronous Hailo context lock timeouts
before Spark and Wit/Quip process the same line. Delayed exclusion
callbacks cannot change the snapshot. Cases 1027 and 1049 cover cached
grants and callback timing. Debian checks both MariaDB locks.

MB1906 (2026-12-21) propagates Spark catalogue and membership lock
timeouts to Wit/Quip for one public line. Cached grants remain usable.
Case 940 and the Debian MariaDB probe check recovery on the next line.

MB1905 (2026-12-21) skips cold Quip lookups after a Wit membership
lock timeout in the same decision. Cached Quip grants remain usable.
Case 940 and the Debian MariaDB probe cover a missing Quip catalogue
ID and immediate recovery on the next message.

MB1904 (2026-12-21) avoids a second wait on a locked table during
channel language selection. French keeps priority. A cached Spanish
grant remains usable, otherwise the global language covers unavailable
options. Case 940 and the Debian MariaDB probe verify immediate retry.

MB1903 (2026-12-21) limits a Hailo policy decision to one catalogue
lock timeout. Known IDs can still use CHANNEL_SET. Forced checks stay
independent. Case 1027 and the Debian MariaDB probe cover partial
caches, disabled fallbacks and recovery on the next decision.

MB1902 (2026-12-21) extends the Hailo lock check to a single
expired Learn or Respond membership. A timed-out lookup skips cold
Chatter reads for that decision. Cached options and independent
forced checks retain their behavior. The MariaDB probe covers
a warm Learn membership and immediate recovery.

MB1901 (2026-12-21) stops cold HailoChatter reads after a paired
membership lock timeout within one policy decision. Warm cache hits
remain available. The next decision retries immediately. Case 1027
and the Debian MariaDB probe cover contention and recovery.

MB1900 (2026-12-20) pairs cold HailoLearn and HailoRespond membership reads after the master check. Confirmed legacy misses inherit the master, catalogue failures stay disabled. Forced decisions keep independent reads. Exclusion checks and delayed validation remain in place.

MB1899 (2026-12-20) looks up cold achievement aliases in one statement. The account check still runs first. Two distinct channel-local host matches suffice to detect ambiguity. Compatible nicknames are considered only after a complete fetch without a unique host.

MB1898 (2026-12-20) reads cold Wit and Quip channel memberships together under AutoCommit. A lock timeout disables both for that decision without caching an error. Mixed caches retain the single-switch path. Spark and channel language reads reuse a checked handle within each decision.

MB1897 (2026-12-20) tracks unconfirmed hourly expirations in memory.
One synchronous batch of up to 100 accounts retries per sweep. Fresh
local logins cancel pending work and IRC retirement takes over on
disconnect. This queue does not survive process loss.

MB1893 (2026-12-20) counts reported RSS delivery reads and parent
decisions with fixed labels. The instance dashboard reuses task latency.
The Debian lock probe verifies stage errors and recovery counts.

MB1892 (2026-12-20) moves RSS exclusion, paced key and final feed
reads to an isolated worker. The parent checks channel ownership and
queue identity again before reserving quota and sending. The Debian
probe requires PONG while each read is still locked.

MB1891 (2026-12-20) measures PONG latency during individual RSS
delivery read timeouts and recovery in the disposable Debian fixture.
It checks queue retention, quota and eventual SQL acknowledgement
without changing delivery behavior.

MB1890 (2026-12-20) skips parent repository access while an RSS channel
is waiting for its gap or rolling quota. Case 1172 covers the exact
deadline and edits during the wait. The Debian fixture disables a feed
before its slot opens. Live validation is separate.

MB1888 (2026-12-20) moves fallback RSS poll error writes to isolated
workers. Cases 902, 1182 and 1235 cover clock ownership, rotation and
bounded recovery. The Debian fixture compares PONG during a locked RSS
row with the synchronous baseline. Live acceptance remains separate.

MB1884 (2026-12-20) measures RSS and RandomQuote discovery outcomes,
downstream starts and parent callback duration. Cases 1235 and 1237
cover ownership and timing. The Debian fixture checks MariaDB lock
failures and recovery. See [discovery metrics](../contrib/prometheus/README.md#discovery-callbacks-mb1884).

MB1883 (2026-12-20) reads the RandomQuote calendar once per multi-channel
discovery to skip future deadlines. Initialization and due claims still
read current state under lock. Case 1237 covers clock changes, concurrent
configuration and contention. The Debian probe checks a two-channel scan.

MB1879 (2026-12-20) exposes message account lookup outcomes, candidate
rows and uncached latency. Case 591 covers cache reuse and failures. The
Debian probe checks candidate counts after MariaDB recovery. See
[Prometheus queries](../contrib/prometheus/README.md#message-account-lookups-mb1879).

MB1878 (2026-12-20) delays IRC prefix variants until a stored mask
survives the host check and parses the Undernet cloak once per cursor.
Case 08 checks the chosen account, ranking, cloak fallback and build counts.

MB1877 (2026-12-20) defers live achievement binding on uncertain account
and profile reads. Cases 591 and 826 cover dispatch isolation and retry.
The Debian fixture exercises a failed mask query and recovery on MariaDB.

MB1875 (2026-12-20) shares a checked database handle across consecutive
channel option reads in one Hailo or Wit/Quip decision. Cases 940 and
1027 check driver calls, transaction boundaries and failures. The Debian
fixture checks reconnection between reads. Live acceptance is pending.

MB1874 (2026-12-20) moves post-acceptance RSS receipts to a single
ordinary worker per runtime. Case 1235 covers stale polls, launch failures,
saturation and SQL recovery. Debian exercises the lock and rotation paths.
Live acceptance is pending.

MB1870 (2026-12-20) pairs cold Wit and Quip catalogue lookups on public
lines. Case 940 counts SQL calls and checks live catalogue additions.
Case 1049 exercises routing and late revocation. The Debian fixture checks
catalogue lock recovery. Live acceptance is pending.

MB1869 (2026-12-20) limits Hailo context admission to the master switch.
Case 1027 counts SQL statements for commands, cold and warm context, and
the subsequent independent policy decision. Live acceptance is pending.

MB1868 (2026-12-20) batches timestamp refreshes for known achievement
aliases whose display nickname is unchanged. Case 826 covers admission
and stale confirmations. The Debian fixture checks recovery under a table
lock, a concurrent rename and unchanged progress. Live acceptance is pending.

MB1867 (2026-12-20) moves scheduled RandomQuote channel discovery to an
isolated worker. Case 1237 checks membership changes, stale replies and
both native worker stages. The Debian fixture checks PONG and recovery
during a CHANNEL_SET lock. Live acceptance is pending.

MB1866 (2026-12-20) moves scheduled RSS discovery to one isolated
worker. Case 1235 covers overlapping polls and stale results. The Debian
fixture probes PONG during an RSS_FEED lock and checks recovery without
contacting external feeds. Live acceptance is pending.

MB1865 (2026-12-20) restricts Hailo policy inheritance to confirmed
catalogue misses. Case 1027 covers independent switches and forced refresh
failures. The Debian fixture checks immediate recovery after a MariaDB
lock timeout. Live acceptance is pending.

MB1862 (2026-12-19) exposes Hailo queue pressure, cache probes, grouped
reads, failures and settlement time in the [instance dashboard](../contrib/grafana/INSTANCE_MINUTE.md).
Case 1437 checks accounting and the Debian fixture checks the SQL error
and recovery counters. Live acceptance is pending.

MB1861 (2026-12-19) moves automatic public [Hailo exclusion reads](HAILO_3.5.md)
to a bounded worker queue. Cases 1358 and 1437 cover IRC dispatch and
worker ordering. The Debian fixture checks PONG during a MariaDB lock
and recovery. Live acceptance is pending.

MB1860 (2026-12-19) bounds the [Hailo speaker exclusion cache](HAILO_3.5.md).
Case 1027 covers 10,000 speakers, incremental expiry, replacement and
SQL failure at capacity. Live acceptance is pending.

MB1859 (2026-12-19) skips Hailo for a message when the [speaker exclusion
lookup](HAILO_3.5.md) is unavailable. Cases 1027, 1156 and 1358 cover
read failures, policy decisions and public dispatch after recovery.
Live acceptance is pending.

MB1857 (2026-12-19) skips [secondary Hailo reads](MARIADB_CONNECTION_REVIEW.md)
on disabled channels. Cases 1027 and 1437 cover legacy inheritance and
channel changes during responder lookup. Live acceptance is pending.

MB1856 (2026-12-19) skips [Hailo policy and ratio reads](MARIADB_CONNECTION_REVIEW.md)
for excluded speakers while preserving responder precedence.
[Case 1027](../t/cases/1027_mb720e_hailo_ignore_nicks_self_output.t) exercises
context isolation and the public decision callback. Live acceptance is pending.

MB1853 (2026-12-19) exports four [output rule counters](MARIADB_CONNECTION_REVIEW.md)
from startup. [Case 1306](../t/cases/1306_mb881_irc_output_policy.t) checks
per-channel admission. The Debian fixture checks lock failures and recovery.
Live acceptance remains pending.

MB1850 (2026-12-19) rejects incompatible literal ASCII hosts before
compiling authentication masks. [Case 08](../t/cases/08_auth_module.t)
checks fallback matching, first ties and scoring across prefix variants.
The full account scan remains synchronous. Live acceptance is pending.

MB1848 (2026-12-19) skips the second mask query when a fresh account read
rules out autologin. [Case 54](../t/cases/54_auth_resolve_user_db_safety.t)
covers stale user objects, cloak login and mask read failures. Live
acceptance remains pending.

MB1846 (2026-12-19) skips diagnostic authentication reads below log level 3.
[Case 591](../t/cases/591_mb372_auth_session_lifecycle.t) checks live level
changes, console output and authoritative session reads. Live acceptance
remains pending.

MB1844 (2026-12-19) loads [channel output rules](MARIADB_CONNECTION_REVIEW.md)
on isolated workers. [Case 1306](../t/cases/1306_mb881_irc_output_policy.t)
checks cold admission, filtering and stale delivery. The Debian fixture
exercises four SQL lock waits. Live acceptance remains pending.

MB1839-R2 (2026-12-19) isolates daily OnThisDayDigest subscription and
history reads in one worker. The parent rejects stale channel results.
[Case 706](../t/cases/706_mb496_onthisday_digest.t) covers delivery and
the Debian fixture probes both SQL locks. Live acceptance remains pending.

MB1838 (2026-12-19) routes live V2 script commands and events through the
shared asynchronous script process manager. [Case 1414](../t/cases/1414_mb1041_script_signal_failure.t)
checks local PING/PONG, ordered storage and cancellation. Live acceptance
remains pending.

MB1837 (2026-12-19) backs off periodic checks of the primary MariaDB session
after a slow check or failed reconnect. Foreground checks remain immediate.
The Debian fixture exercises recovery during a pause. Live timings remain
unmeasured.

MB1836 (2026-12-19) runs timed ban reads and conditional updates in separate
workers. IRC membership checks and MODE delivery stay in the parent. The
disposable MariaDB fixture checks PONG during both locks and SQL-only retry.
Live acceptance remains pending.

MB1834 (2026-12-19) filters stale responder turns throughout each incoming
batch before SQL dispatch. Delivery checks remain in place. The regression
fixture covers mixed channel generations. Live savings remain unmeasured.

MB1830 (2026-12-19) adds bounded worker task histograms and responder queue,
batch, cache and error telemetry to the [instance dashboard](../contrib/grafana/INSTANCE_MINUTE.md).
The Debian fixture checks lock recovery and repeated misses. Live attribution
of worker costs remains pending deployment.

MB1827 (2026-12-19) processes timed bans in pages of 25, ordered by expiry
and ID with a fixed SQL time horizon. A continuation yields two seconds
between pages. Absent channels and failed writes wait for a later sweep.
Each page updates only matching, still-due rows after local MODE completion.
The regular minute tick retries unconfirmed SQL without repeating MODE and
retires writes still pending after 30 seconds. Recovery state lives in memory.
A local write does not confirm server acceptance. SQL remains synchronous.
The Debian fixture checks 100 expirations. Live IRC pacing remains unverified.

MB1826 (2026-12-18) shares a confirmed guest lookup only within the current
PRIVMSG dispatch. The Debian probe counts six calls across two events.
The first lookup remains synchronous. Live performance is unverified.

MB1825 (2026-12-18) batches ordinary responder lookups outside the IRC loop.
The [MariaDB probe](MARIADB_CONNECTION_REVIEW.md) checks PONG during lock
contention and ordered recovery. Live traffic and worker cost remain unverified.

MB1820 (2026-12-18) adds optional [Prometheus warnings](../contrib/prometheus/README.md)
for pressure, delays and loss signals in both database queues. Synthetic
series cover threshold timing and recovery. Live thresholds and notification
routing remain unverified.

MB1819 (2026-12-18) adds USER_SEEN queue depth and activity counters to
Prometheus and the [instance dashboard](../contrib/grafana/INSTANCE_MINUTE.md).
Batch deferrals, per-update retries and normal replacements are separate
from expirations, refusals, exhausted retries and queue discards.
Live observation remains pending deployment.

MB1818 (2026-12-18) exposes CHANNEL_LOG queue depth, oldest event age,
batch retries and capacity rejections in Prometheus and the
[single-instance dashboard](../contrib/grafana/INSTANCE_MINUTE.md).
Fleet observation remains pending deployment.

MB1817 (2026-12-18) moves ordered CHANNEL_LOG batches off the IRC loop.
The [MariaDB probe](MARIADB_CONNECTION_REVIEW.md) checks repeated events,
lock recovery and a lost commit reply in isolation. Live fleet latency
and queue capacity still need observation after deployment.

MB1815 (2026-12-18) batches USER_SEEN updates outside the IRC loop.
The [MariaDB review](MARIADB_CONNECTION_REVIEW.md) describes the
in-memory limits, retry policy and local PING comparison.

MB1814 (2026-12-18) checks recovery of synchronous USER_SEEN and
CHANNEL_LOG writes after lock timeouts and a lost writer session in
the disposable Debian upgrade database. The [MariaDB review](MARIADB_CONNECTION_REVIEW.md)
records the remaining delivery gap and loop delay.

MB1813 (2026-12-18) reuses confirmed empty responder lookups for one
second. The [MariaDB review](MARIADB_CONNECTION_REVIEW.md) records the
MB1812 baseline, Hailo routing constraint and remaining live checks.

MB1811 (2026-12-17) adds reminder queue depths, promotions, refusals,
expirations, retries and batch timing to Prometheus and the
[single-instance dashboard](../contrib/grafana/INSTANCE_MINUTE.md).
The Debian load probe checks the export during burst recovery.

MB1810 (2026-12-17) drains reminder bursts automatically through the
existing serial reader. See the [MariaDB review](MARIADB_CONNECTION_REVIEW.md)
for ordering, capacity and expiry limits.

MB1809 (2026-12-17) reuses brief empty reminder reads for speech while
preserving fresh JOIN checks. The [MariaDB review](MARIADB_CONNECTION_REVIEW.md)
records the invalidation rules and the MB1808 comparison baseline.

MB1807 (2026-12-17) batches JOIN and speech reminder lookups on an
isolated connection. Parent-side claims remain conditional. The
[MariaDB review](MARIADB_CONNECTION_REVIEW.md) documents queue limits,
retry policy and outstanding load measurements.

MB1806 (2026-12-17) moves daily birthday reads off the IRC loop and
refreshes reminder handles after IRC output. The [MariaDB review](MARIADB_CONNECTION_REVIEW.md)
records the retry limits and remaining live acceptance work.

MB1805 (2026-12-17) isolates the periodic channel cache read and protects
newer local edits. See the [MariaDB review](MARIADB_CONNECTION_REVIEW.md)
for the publication rules and limits of offline validation.

MB1804 (2026-12-17) serializes four scheduled retention tasks outside
the IRC loop. The [MariaDB review](MARIADB_CONNECTION_REVIEW.md) records
the failure policy and the scope of offline verification.

MB1803 (2026-12-17) moves scheduled channel rankings into bounded workers.
See the [MariaDB review](MARIADB_CONNECTION_REVIEW.md) for the offline
PING scenario and remaining synchronous paths. Live acceptance is pending.

MB1780 (2026-12-16) shares the owned countdown lifecycle between login
and post-authentication JOIN/WHO sequences. Case 1032 exercises cancellation,
transport replacement and single delivery offline. Live reconnect and
privilege revocation remain open in the 3.10dev acceptance plan.

Accepted by the maintainer on 2026-11-11, after review of MB1207
(`d2efb58ddea9c370505b92639e2973233d2d02e0`).

This is the durable continuation plan. Read it before proposing the next
structural change and update its progress in the same patch as that change.
Use small reversible deliveries; do not bundle every phase into one migration.
Existing plugin architecture and API v2/v3 compatibility remain authoritative.

Test-harness follow-up: MB1336 is accepted through `9d6f9e4a`, with 44,354
assertions passing in 301 seconds on teuk (351 seconds before bounded execution).
MB1337 makes that reviewed mode the default and cleans up descendants after
completed suite leaders; its host acceptance is pending. Runtime architecture
and phase completion are unchanged. See DEVELOPING.md for the admission review.

## Progress and sequence

| Phase | Objective and bounded first increment | Status |
| --- | --- | --- |
| A | Isolate Partyline `.plugins` administration behind explicit dependencies; keep historical entry points. | MB1208 accepted on host: 39,323 assertions; committed/pushed as `5fd3d59`. |
| B | Reduce Helpers' responsibilities and bidirectional dependencies. Map one output-policy path, give it a single owner, retain compatibility delegates. | MB1209 bounded increment accepted: 39,347 assertions; committed/pushed as `492a23b`. MB1241 local VERSION policy is committed (`55eedd9e`). MB1242 command presentation is committed (`2db3d45b`); detailed host acceptance totals not supplied. MB1243 checkpoints this bounded split. MB1248–1251 user contracts, SQL and selection are committed through `32ed060`; MB1252 freezes the bounded phase B scope. |
| C | Separate domain data access from commands and IRC transport. Pilot channel output rules, retaining cache freshness, last-known-good data and failure policy. | MB1210 R2 reader accepted (`97ced23`); operator UPDATE committed in MB1232 (`cdbdbee6`). MB1233 display read committed (`7b478567`). Antifloodset and badword read/write pilots (MB1235–1236) are committed. MB1244 antiflood read is committed (`dd2a8605`). MB1245 registration is committed (`15680ec`). MB1246 flags reader is committed (`7326eb8`). MB1247 checkpoints the bounded chaninfo split; detailed host totals were not supplied. MB1250–1251 add user lookup/selection. MB1252 closes the bounded pilot scope; wider query extraction is deferred. |
| D | Make timer/worker/resource ownership and shutdown order explicit. Inventory existing resources first; migrate one family with idempotent cleanup. Distinguish shutdown, IRC reconnect and rehash. | Connection output and nicklist retirement delivered (MB1212–1214, MB1218); achievement ownership/collection (MB1219–1225) and archive collection (MB1226, `473a0b1b`) committed. Plugin-job recovery/identity delivered (MB1228–1230). MB1254 implements generic-worker final collection; the last gate is successful host acceptance; MB1238 publication fix committed (`35bdd3b4`); MB1239 tick revalidation committed (`8437a890`); detailed host acceptance transcripts not supplied. |
| E | Reduce PluginManager responsibilities. Extract runtime-state persistence and diagnostics separately while keeping lifecycle/security authority explicit. | MB1215 persistence (`8467555`) and MB1216 portfolio diagnostics (`a9d10caa`) committed/pushed; bounded phase E pilot delivered. |
| Throughout | Replace source-body reconstruction with actual component tests and injected clock/transport/storage dependencies; retain native integration tests. | MB1208 (412, 1110), MB1209 (337, 627, 1538), MB1232–1233 native antifloodset case 398. |

Current continuation point: MB1254 is committed/pushed as `0cddd3e` and matches
the 2026-11-12 16:07:55 snapshot. The bounded architecture implementation is complete;
no numerical host acceptance transcript was supplied here. Retain the successful
validation/commit transcript as its acceptance evidence rather than inventing it.
Work now follows [the operational baseline](OPERATIONS_BASELINE.md): MB1255 fixes
a specific lost worker diagnosis, not another structural extraction.
Earlier “Next” paragraphs are historical decisions, superseded by this point.

MB1441 adds optional per-channel RSS exclusions. The RSS repository owns rule
persistence, the polling worker evaluates expressions before selecting news,
and the IRC runtime rechecks the rule revision before sending a queued item.
Legacy databases can keep polling and delivering RSS until the additive
migration is applied. See [RSS operations](RSS_LIMITS.md).

MB1457 shares the Open-Meteo provider and worker admission across daylight
and two-day forecasts. Current conditions retain their existing provider
and cache. Weather commands check the existing per-channel setting;
forecast delivery rechecks it after the asynchronous lookup. See [the IRC
weather commands](DAYLIGHT.md).

## Phase A / MB1208

`Mediabot::Partyline::PluginAdmin` owns parsing, operator permission checks and
presentation for `.plugins`. It loads only core Perl dependencies and receives:

- the plugin manager, through its existing method interface;
- a writer exposing `write`;
- lazy providers for session level, optional autoload state and metrics.

`Partyline::Commands::_cmd_plugins` supplies those dependencies. Existing
Partyline methods and rendering helper aliases remain compatible. The manager
still owns plugin lifecycle, capabilities, storage namespaces and persistence.
This component is trusted operator code, not a sandbox or plugin capability API.

The command cases now invoke the real component without loading the entire bot.
Native Partyline lifecycle, config, storage and alias tests remain in the host
acceptance lane. The remaining large command body can later be separated into
parsing and rendering if concrete tests justify another increment.

Acceptance: exact wire responses, level gates, delegated operations, redaction,
compatibility aliases and command routing preserved; no additional repository
test file; full suite once before commit. Do not mark host acceptance complete
merely because the patch has been prepared or uploaded. Record the successful
host result/commit in the next delivery.

## Phase B / MB1209 — output admission

Before: Helpers owned the admission algorithm, SQL parameter cache, global
window and channel state; Sender and DeferredOutput reached it through the
historical helper. After: `IRC::OutputPolicy` owns that policy, with explicit
wall-clock, config and notification callbacks. Helpers remains the adapter;
Sender and DeferredOutput retain their established entry points and overrides.
The policy does not load Helpers or any transport. `IRC::OutputBudget` retains
monotonic refill ownership. Shared bot state and invalidation keys are unchanged.

Existing cases 337 and 1538 now call the real component rather than recompiling
its source; 627 tests its actual negative-cache behavior rather than a copied
algorithm. Native wiring remains in the host integration lane. The SQL cache
and its failure policy deliberately remain together until phase C; this bounded
increment does not complete all of phase B. No speedup is claimed.

Host acceptance of MB1209: 918 targeted and 39,347 full-suite assertions passed;
committed and pushed as `492a23b`. Boundary review: Helpers already delegates
command throttling, output transport and admission; cache invalidation still
shares `_af_params` with ChannelCommands. Keep that shared state intact while
piloting the adjacent read-only data-access boundary before broader extraction.

## Phase C / MB1210 — channel flood rules reader

`Channel::FloodRules::read` receives only a DBI-compatible handle and channel ID.
It owns the parameter SELECT and returns distinct found/missing/error results;
DBI exceptions propagate unchanged. It has no bot, transport, clock or cache.
`IRC::OutputPolicy` retains defaults, positive/negative cache freshness, channel
lookup, diagnostics and admission fallback. ChannelCommands keeps writes and
existing cache invalidation. No second cache is introduced.

This pilot preserves the existing anti-flood failure policy: false prepare or
execute logs and falls back to global admission without refreshing the cache.
Previously confirmed entries and their age remain stored, but stale entries are
not enforced on that failed read. Missing rows create the existing negative
cache. This differs from the badword filter's last-known-good enforcement;
those policies must not be merged. Statement cleanup and thrown errors are
unchanged, including no explicit finish on false execute. Further cleanup work
must be a separately tested behavior change.

MB1210 R2 host acceptance: 956 targeted and 39,386 full-suite assertions passed;
committed/pushed as `97ced23`. The DBI fault fixture now isolates its scalar slot
without writing to DBI's special variable; native diagnostic restoration passed.

## Phase D / MB1211 — inventory before migration

See [Runtime resource ownership](RUNTIME_RESOURCE_OWNERSHIP.md) for the bounded
source inventory, reconnect/rehash/final-exit distinctions and observed gaps.
The first runtime migration selected is explicit retirement of paced NOTICE
callbacks and notifiers on transport replacement. Existing registry identity
already prevents stale sends; physical removal and payload revocation need an
explicit contract, including inline expiry, reentrancy and cleanup failures.

MB1211 documentation checkpoint was accepted and pushed as `a29a67f` after
reference/patch checks; no runtime suite was required for that docs-only change.

### MB1212 — explicit NOTICE retirement

`IRC::Timer::cancel_countdown` revokes the callback and its captured payload before
attempting stop/remove independently. Weak-key registrations do not own notifier
lifetimes. A cleanup exception returns 0; repeated calls are inert and do not
retry failed physical removal. The existing countdown return value is preserved.
`PacedOutput::retire_notice_timers` empties only the detached registry and reports
incomplete cleanup. `setIrc` publishes the new transport before retirement, so
nested replacement/sends cannot be overwritten or cancelled by the old cleanup.
Late timers returned after a transport change during add/start are retired too.

Same-transport assignments and rehash retain their behavior. PRIVMSG and flood
queues keep existing identity invalidation; no global shutdown coordinator or
child-process migration is introduced. Existing tests cover cancellation faults,
retained callbacks, native notifier removal, inline expiry and reentrant wiring.
MB1212 host acceptance: 798 targeted and 39,423 full-suite assertions passed;
committed/pushed as `62f83c0`.

### MB1213 — explicit paced PRIVMSG retirement

`PacedOutput::retire_privmsg_queues` revokes all detached target states before
notifier cleanup: current and waiting batches, send guards, pump/schedule closures
and notifier slots. `setIrc` publishes the new transport before calling it.
Dormant queues retained after a failed arm are also released on replacement.
Same-transport assignments and ordinary setup-failure recovery remain intact.

Each arm has an identity token so an inline expiry cannot overwrite a successor
notifier with its late return value. Late timers from a retired connection are
cancelled. Stop/remove faults retain callback revocation and emit a diagnostic;
cleanup reentry cannot retire new work. Existing isolated and native paced tests
cover these contracts. MB1213 host acceptance: 837 targeted and 39,462 full-suite
assertions passed; committed/pushed as `52e250e`.

### MB1214 — explicit AntiFlood drain ownership and retirement

`DeferredOutput` now owns a countdown handle and an arm identity per target queue.
Expiry releases these slots before the legacy drain hook. Inline expiry and late
setup failure cannot overwrite or clear a successor arm. An explicit drain also
retires any still-pending arm before processing its item.

`retire_flood_queues` clears every detached queue's payload and arm slots before
cancelling countdowns. `setIrc` publishes the replacement transport first;
cleanup reentry preserves new queues. Dormant failed-arm/no-loop queues are
cleared too. Cleanup failure is reported without restoring permission to send.
Existing line costs, FIFO/retry order, response expiry, queue cap, target spelling
and dynamic Helpers hooks remain unchanged. No global shutdown migration.

MB1214 is present on GitHub as `b321e17` and matches the supplied snapshot.
Its detailed host test report was not supplied; no assertion total is inferred.
The three-family output pilot is delivered. Remaining worker/final-shutdown
questions in phase D stay explicitly deferred.

## Phase E / MB1215 — runtime-state file persistence

`Plugin::RuntimeStateFile` owns JSON encoding/decoding, bounded file reads,
private exclusive temporary-file creation, cleanup and rename publication.
It loads core dependencies only and receives the size bound, a lazy path resolver
and a read validator. It does not receive a bot or manager and has no lifecycle,
capability, scheduler or plugin-loading authority.

PluginManager retains snapshot construction, schema/grant/policy validation,
trusted directory selection, restore order and rollback after persistence errors.
Its existing methods/globals remain compatible adapters. Encoding and size
checks still precede directory creation; return tuples, messages, file mode,
symlink handling and historical JSON decoding are preserved. This extraction
does not claim to add fsync durability or change file-system race policies.

Existing 1135 exercises the real component and existing manager round trips;
1136 retains restore/failure isolation; 1137 follows the new file owner for its
publication contract. MB1215 is present on GitHub as `8467555` and matches the
supplied snapshot. Its detailed host test report was not supplied; no assertion
total is inferred.

### MB1216 — portfolio diagnostics assembly

Individual diagnostics already belong to `Plugin::DiagnosticsV3`. The portfolio
aggregation now joins them there: sorted installed/live union, collision and
unloaded rows, detached policy counts, full summary and 64-row output cap.
The component receives four read callbacks (discover, list, entry, report),
preserving observation order and exception propagation. It loads no manager,
bot, filesystem discovery or lifecycle machinery itself.

PluginManager retains discovery and live-entry/report access; its public
`v3_portfolio_report` remains the adapter. No quarantine, permission enforcement,
plugin mutation or rollback responsibility moves. Existing 1129 tests exercise
both actual manager wiring and standalone assembly; no new repository case.
MB1216 local targeted lane: 246 assertions passed. Commit `a9d10caa` is now on
GitHub and matches the snapshot. Detailed host test results were not supplied;
no full-suite assertion count is inferred.

## MB1217 — integration checkpoint and next bounded priority

Reviewed at `a9d10caaccaaceaa4a4ab788fa524c303707bae3` against the supplied
2026-11-11 snapshot. This is a documentation-only checkpoint, not a new runtime
migration or a claim that every completion criterion is satisfied.

| Boundary | Current ownership and integration evidence | Remaining scope |
| --- | --- | --- |
| A: operator administration | [Commands](../Mediabot/Partyline/Commands.pm) `_cmd_plugins` delegates to [PluginAdmin](../Mediabot/Partyline/PluginAdmin.pm); existing [412](../t/cases/412_mb173_partyline_plugins_status.t) exercises the component. | Other Partyline command families remain separate candidates; retain session/level authority. |
| B/C: output admission and storage | [OutputPolicy](../Mediabot/IRC/OutputPolicy.pm) owns cache/budget decisions; [FloodRules](../Mediabot/Channel/FloodRules.pm) owns the SELECT. [627](../t/cases/627_mb409_antiflood_negative_cache.t) covers failure/cache boundaries. | ChannelCommands still writes rules and invalidates shared cache. Do not merge domain-specific fallback policies. |
| D: connection output | [setIrc](../Mediabot/Mediabot.pm) detaches registries and publishes the transport before [paced](../Mediabot/IRC/PacedOutput.pm) and [deferred](../Mediabot/IRC/DeferredOutput.pm) retirement. [1311](../t/cases/1311_mb882_irc_native_timer_lifecycle.t) retains native coverage. | MB1218 adds separate periodic nicklist retirement; worker/final-exit coordination remains open. |
| E: state file | [RuntimeStateFile](../Mediabot/Plugin/RuntimeStateFile.pm) owns file IO; [PluginManager](../Mediabot/PluginManager.pm) retains validation, path policy and rollback. [1135](../t/cases/1135_mb766_v3_boot_state.t) exercises real manager restoration and standalone IO. | No fsync durability or new filesystem race policy was introduced. |
| E: diagnostics | [DiagnosticsV3](../Mediabot/Plugin/DiagnosticsV3.pm) owns detached reports/portfolio assembly; [1129](../t/cases/1129_mb764_v3_portfolio_report.t) covers actual manager wiring and bounded standalone assembly. | Discovery, quarantine and capability/lifecycle decisions remain with the manager. |

### Next runtime increment: nicklist timer retirement

Inspection of `stop_all_channel_nicklist_timers` and
`stop_channel_nicklist_timer` in Mediabot.pm shows two concrete failure paths:

- Loop removal and timer stop share an eval. If removal throws, stop is skipped.
  The all-channel path nevertheless clears the registry and logs success.
- Registry deletion happens after external cleanup. A replacement registered by
  reentrant cleanup can therefore be erased, either for one channel or globally.

`setup_channel_nicklist_timers` also installs periodic callbacks without an
explicit registration identity gate. Treat callback revocation as a distinct
requirement from physical stop/remove. These are source-level findings; this
checkpoint does not claim a production incident or a passing fault reproduction.

The nicklist portion of [388](../t/cases/388_mb129_nicklist_timer_and_metrics_utf8.t)
currently models setup/stop with local closures rather than invoking these
methods. Preserve its unrelated UTF-8 metrics assertions, but replace the
lifecycle simulation with real-owner tests in the runtime increment.

Acceptance requirements for that increment:

1. Detach only the old owned registration before cleanup; reentrant successor
   timers for the same or another channel survive.
2. Attempt stop and removal independently; report incomplete cleanup honestly.
3. Retained callbacks from retired registrations cannot refresh the nicklist.
4. Preserve the configured interval, default 300 seconds, target spelling and
   add/part/join/purge/reconnect/rehash behavior. Audit the calls in
   [ChannelCommands](../Mediabot/ChannelCommands.pm) before changing the boundary.
5. Cover normal completion, stop/remove faults, repeated cleanup, reentrant
   replacement and setup failure against real owner methods; retain a native
   periodic-timer integration check and run the full suite once before commit.

Do not route periodic timers through the countdown-only cancellation API.
[DBCommands](../Mediabot/DBCommands.pm) `_stop_all_runtime_db_timers` already
separates its cleanup attempts, and [ShellWatch](../Mediabot/Partyline/ShellWatch.pm)
`_dispose` demonstrates identity-aware retirement; neither is a drop-in nicklist
implementation. Choose the smallest owner boundary that the new tests justify.

Worker shutdown, Scheduler policy, database writes, radio and YouTube remain
outside this next increment. A universal resource container or stop-all service
is not a prerequisite. No startup/runtime performance gain is claimed.

Checkpoint validation: verify documentation paths/source symbols, exact base,
patch/reverse and guarded commit flow. No runtime code changes, so the full
runtime suite is not rerun for MB1217 alone.

## MB1218 — periodic nicklist retirement

Base: `a0fcaf84ca506e14344b464b363a4587a0e3f91c` (MB1217 committed).
[Channel::NicklistTimers](../Mediabot/Channel/NicklistTimers.pm) now owns periodic
setup, registration identity and retirement. Mediabot keeps the three historical
methods as delegates and still owns NAMES delivery, configuration, channels and
loop. Public registry values remain timers; private weak-key metadata stores
revocable callback state and the original loop. Loading the owner needs only
core Perl; the default periodic factory loads IO::Async lazily.

Both old failure modes were reproduced locally from the base stop methods:
remove exceptions skipped stop, and single/all cleanup erased reentrant
successors. Retirement now detaches old registrations and revokes every old
callback before cleanup. Remove and stop are attempted independently; incomplete
cleanup returns 0 and is logged instead of claiming success. Existing callers
ignore that result. Repeated retirement does not retry failed physical cleanup.
A setup generation and per-timer identity protect nested setup and late add/start
returns. Setup failures clean only the old registration and rethrow the original
exception. Retained callbacks hold weak bot/loop references and become inert.

Configured/default intervals (300 seconds), channel spelling and the existing
add/part/join/purge/reconnect/rehash call sites are unchanged. Periodic timers do
not use the countdown cancellation API. Existing case 388 now tests the actual
component with an injected factory; UTF-8 assertions remain. Case 1311 adds actual
Mediabot facade/native periodic integration; 1304 checks independent loading.
MB1218 is committed on GitHub as `7f1529b3` and matches the supplied snapshot.
Detailed host test results were not supplied; no full-suite count is inferred.

Next: review worker/final-exit ownership and select one bounded consumer before
changing shutdown behavior. Async cancellation, child reaping and synchronous
final exit must remain distinct; no universal stop-all coordinator is assumed.

## MB1219 — achievement worker result retirement

Base: `7f1529b34ec271852c6de4bd87206e517fa082ea`, matched to the supplied
2026-11-11 11:17:32 snapshot. Review of `clean_and_exit`, archive termination,
`Achievements::shutdown_worker`, its process watcher and parent completion path
selects one bounded ownership defect before broader process migration.

Shutdown already refused new checks and sent TERM, but left the parent's active
token valid. Actual-component tests reproduced late success unlocking achievements
and importing progress; late failure changed retry state and outcome metrics.
`shutdown_worker` now revokes logical ownership before signalling and publishes
an idle gauge once. `_finish_async_check` refuses results after shutdown begins.
Queued checks remain unacknowledged and existing achievements/final save survive.
No cancelled completion is counted as a success, timeout or failure.

This gate concerns callbacks arriving after shutdown; it does not interrupt a
completion already executing. Child TERM, stream/timer cleanup, watch_process and
reaping stay unchanged. The gauge means logical parent work, not OS child count.
No waits, blocking join, AsyncWorker conversion or reconnect policy are added.
Existing case 751 covers late success/failure, duplicate delivery, repeated/idle
shutdown, refusal of new work and final save. Eight local cases / 162 assertions
passed. Wider integration needs host dependencies; targeted and full host suite
remain mandatory before commit. No new repository test file.

Next bounded review: achievement child physical termination and reaping at final
exit, including watcher/setup failures and the difference between TERM request
and confirmed exit. Preserve archive termination ordering and avoid copying its
blocking wait into ordinary async cancellation or reconnect.

## MB1220 — watcher rejection owns its child cleanup

MB1219 is committed as `c787a6b0` and matches the supplied 11:39:03 snapshot;
its detailed target-host test report was not supplied. Physical-lifecycle review
identified a smaller prerequisite than final-exit migration: when achievement
watch_process registration throws, the parent killed its child but never waited
for it. An isolated real fork probe reproduced an uncollected child on the base.

That exceptional setup path now marks callback state finalized, breaks its finish
closure, sends the existing KILL, closes its pipe and polls only that PID with
WNOHANG (20 attempts, 5 ms between attempts). A matching PID or ECHILD confirms
collection; EINTR consumes the same bounded budget. Other failures or exhaustion
log an unconfirmed reap. No unbounded wait or successful-cleanup guarantee is
introduced; a pathological uncollectable child remains an explicit limitation.
The original worker_setup/watch_process result and one completion are retained.
Normal watcher-owned completion, timeout escalation and TERM-only final shutdown
are unchanged. AsyncWorker already uses a similar bounded setup-failure reap;
this increment does not create a universal process cancellation service.

Existing case 751 invokes a fresh-interpreter real-child probe so SIGCHLD and
IO::Async doubles cannot contaminate the shared harness. The fixture cleans its
child even against the failing baseline. Local eight-case lane: 167 assertions
passed, including 48 in 751. Full host acceptance remains required before commit.

Next: review successful watcher installation followed by stream/timer setup
failure, then the final-exit TERM/reap contract. Preserve result revocation from
MB1219 and distinguish logical completion from confirmed child exit.

## MB1221 — partial worker installation cleanup

MB1220 is committed as `f98fcf24` and matches the 12:05:51 supplied snapshot;
no detailed host test total is inferred. Native fault injection reproduced leaks
when stream/countdown construction, partial loop add or timer start throws after
watch_process succeeds. The outer launcher caught the exception but did not own
notifier cleanup; the registered child watcher alone was insufficient.

The installation boundary now catches those failures, finalizes state and revokes
the finish callback before KILL (unless child completion was already observed),
stops/removes its timers, closes/removes its stream and closes its pipe. Cleanup
attempts are best effort; exceptions in one do not suppress the other attempts.
No synchronous wait is added: the accepted watcher still owns reaping. Exactly
one worker_setup/notifier_setup result is delivered unless inline completion has
already delivered the result. Retained read/expiry callbacks are inert, and late
child completion cannot erase newer work. A completed process is not republished.

Existing 751 and its fresh-interpreter probe now cover five native setup faults,
normal completion and completion during add with/without a subsequent exception.
The worker case has 87 assertions; the final eight-case local lane passed 206
assertions. Full host integration remains mandatory before commit. No new case.

Next: final-exit physical termination/reaping remains separate from this launch
repair. Timeout escalation setup and cleanup failures deserve their own contract;
do not merge watcher-owned completion with synchronous shutdown waits.

## MB1222 — timeout escalation installation boundary

MB1221 is committed as `04e84565`; changed inputs match the supplied 12:21:38
snapshot. Six native fault injections reproduce exceptions escaping the timeout
callback when escalation countdown construction, attachment or start fails.

The timeout callback now owns this installation boundary. On failure it sends
KILL unless child completion has already been observed and invokes the existing
forced completion path. That path retires partial timers and transport resources,
delivers one worker_timeout result and revokes subsequent completion. The accepted
process watcher still owns reaping. No synchronous wait or new cancellation
service is introduced; normal TERM/KILL delays remain unchanged.

The existing 751 probe covers all six failures, immediate single completion,
watcher reaping, notifier cleanup and successor preservation after stale callbacks.
Local eight-case lane: 230 assertions passed (111 in 751). Full host validation
remains required; no host total is inferred from the snapshot.

Next: audit final-exit physical termination and reaping separately. Best-effort
notifier removal still cannot guarantee success if the loop refuses cleanup.

## Rules for subsequent phases

1. Record the base revision and compare supplied source snapshots explicitly.
2. Describe ownership and dependencies before and after each change; fewer lines
   in a file alone are not evidence of architectural improvement.
3. Preserve commands, permissions, wire output and default behavior. Any intended
   behavior change needs its own explanation and tests.
4. Keep SQL failure policies domain-specific: authorization, optional archives,
   output rules and writes must not share an indiscriminate fallback policy.
5. Keep security checks at an identified authority; avoid a second inconsistent
   copy in a generic service container.
6. Use explicit dependencies at the extracted boundary, preserving lazy access
   when timing matters. Retain compatibility facades until callers are migrated.
7. No database schema, production configuration or service changes in this plan
   unless separately requested. Radio and YouTube behavior remain sensitive.
8. Validate focused contracts and native wiring, then the full suite once with
   visible progress on the host. Commit/push with the existing commit.sh flow.
9. Record measured test/startup effects when available; do not promise a speedup
   from extraction alone. Never delete coverage only to reduce the test count.

## Completion criteria

- Components can be loaded/tested without unrelated runtime dependencies.
- Each cache, worker and timer has an identifiable owner and lifecycle policy.
- Domain SQL operations live behind named interfaces with explicit error rules.
- The runtime coordinates services; transport and commands do not accumulate
  unrelated business rules.
- Integration tests cover compatibility facades and native runtime wiring.

### MB1222 R2 host acceptance repair

R1 passed 316 targeted assertions on the host; full validation failed at AI
assertions 662 and 666. Native diagnostics confirmed two eight-second worker
timeouts with zero output, not a size-policy failure. The six-child size fixture
now uses a 30-second request budget (33-second worker budget), a 40-second overall
wait and raw worker diagnostics. All payloads and assertions remain unchanged.
Production timeouts and timeout-specific tests are untouched. Full host
acceptance must be rerun before committing MB1222.

## MB1223 — separate process ownership from result delivery

MB1222 R2 is committed as `0d8d00d9`; changed inputs match the supplied 13:21:30
snapshot. The final-exit audit reproduced a stale PID ownership interval: the
native watcher had reaped the child, but the pipe had not delivered EOF. The old
process record remained available to shutdown_worker, which could signal a PID
no longer owned by the bot. This is a reproduced state defect, not evidence that
an unrelated process has actually been signalled in production.

The accepted watcher now retires the exact process record on observed exit.
Result delivery still waits for EOF as before. Final cleanup only removes its
own record, and inline child exit cannot be followed by republishing a dead PID.
The existing probe covers both ordinary and inline child exit before EOF, native
reaping, single eventual completion, timer cleanup and successor preservation.
Local eight-case lane: 238 assertions passed, including 119 in case 751. Full
host acceptance is still required; no host test total is inferred from a commit.

Next: determine the final-exit policy for children still alive when the loop is
stopped. This increment does not make TERM a confirmed termination or add waits.

## MB1224 — bounded physical shutdown of the active achievement child

MB1223 is committed as `3e45ff6f`; changed inputs match the supplied 13:35:31
snapshot. Native tests reproduced an unreaped child and attached worker notifiers
after shutdown without event-loop iterations, including a child ignoring TERM.

shutdown_worker now revokes the active process callbacks and detaches its timers,
stream and pipe before attempting termination. WNOHANG verifies child ownership
before either TERM or KILL. Each signal phase allows twenty five-millisecond
polls; there is no blocking waitpid or loop iteration. ECHILD counts as already
collected, EINTR uses the same bounded polling budget, and other errors stop the
attempt. The watcher is unregistered after confirmed collection. Otherwise a
bounded diagnostic records unconfirmed collection and the method returns false.
Actual scheduling can extend elapsed wall time beyond the nominal polling budget.

Normal worker execution retains watcher-owned asynchronous reaping. Final shutdown
of the currently registered process is the explicit ownership transfer to the
synchronous exit path. Logical revocation and final-save ordering are unchanged.
Repeated shutdown is inert; stale read, watcher and timer callbacks cannot deliver.
Existing case 751 includes native responsive/resistant children with a readiness
handshake and no loop iterations. Local eight-case lane: 246 assertions passed,
including 127 in 751. Full host acceptance remains required before commit.

Scope limit: this covers the active process record, not a universal worker drain.
A process whose forced completion already removed that record still belongs to
its watcher; a process-wide shutdown registry remains a separate design question.
Next: review that detached-but-not-yet-reaped case and archive worker shutdown,
then checkpoint phase D against the remaining roadmap rather than declaring
all runtime resources drained.

## MB1225 — physical child ownership outlives forced result completion

MB1224 is committed as `edf78e08`; changed inputs match the supplied 13:55:05
snapshot. Native readiness-controlled tests reproduce an ignored-TERM child
surviving final shutdown after forced result completion, both alone and alongside
an active successor. The old active-only shutdown collects only the successor.

Accepted watchers now register child records separately from _worker_process.
The active result slot retains its existing behavior; physical records survive
forced delivery or notifier setup failure until the watcher confirms exit.
Watcher removal is scoped to the exact record and removes the empty registry.
Final shutdown includes all retained children plus an older active-only record
for compatibility. It cleans active callbacks, checks ownership before signalling,
and polls the entire batch with one shared twenty-by-5ms budget per TERM/KILL
phase. There is no event-loop iteration or blocking waitpid. Polling work scales
with child count; scheduling can extend wall time beyond the nominal sleep budget.

Confirmed records are removed and unwatched. Unconfirmed records remain available
for watcher completion or a subsequent shutdown attempt; false return and the
existing diagnostic remain explicit. Registry entries do not claim children have
exited merely because their results completed. Native stale callbacks cannot
repeat delivery. Setup/normal completion coverage also checks registry removal.

Local eight-case lane passed 254 assertions; final worker-case verification passed
135 assertions. Full host validation remains mandatory; no host total is inferred
from the supplied commit. This is achievement-scoped ownership, not a universal
process supervisor. Rejected watcher registration retains its existing bounded
local collection path and diagnostic if collection is not confirmed.

Next: audit archive-worker final shutdown, which still contains a blocking wait,
and checkpoint phase D against the other resource owners before broader changes.

## MB1226 — bounded archive worker collection

MB1225 is committed as `b657c1e4`; changed inputs match the supplied 14:09:05
snapshot. A deterministic baseline probe reaches blocking waitpid after TERM/KILL.
Both final exit and rejected watcher registration previously used an unbounded
wait; final exit also treated every waitpid error as successful collection.

One archive-specific routine now owns both paths. Final exit uses TERM then KILL;
watcher registration failure keeps immediate KILL. Each phase permits ten 50ms
polls, followed by a nonblocking final check. ECHILD means already collected;
EINTR consumes the same budget, and other wait errors stop without signalling.
Only a WNOHANG result of zero authorizes a signal. Confirmed collection clears the
matching PID/start timestamp and attempts watcher removal. Unconfirmed ownership
is retained with a diagnostic and false return. Old watcher callbacks cannot
clear a different PID or fabricate a fresh completion status.

Existing case 761 now executes the extracted production routines with injected
process operations and real children, covering responsive/ignored TERM, error
classification, finite polling, watcher refusal and stale callbacks. Its 57
assertions pass locally. The metrics/archive-source cases also pass (145 combined
assertions across those three cases). Wider cases 762/763 require unavailable
local dependencies, including URI::Escape; they and the full suite must run on
the host. No full-suite success is claimed. No SQL, transaction, schema or service
change. Scheduling and syscall overhead may exceed nominal sleep budgets.

Next: checkpoint phase D across all documented owners. Achievement and archive
shutdown are now bounded at the reviewed paths, but this does not establish a
universal shutdown protocol for AsyncWorker consumers, scheduler and plugins.

## MB1227 — phase D checkpoint and plugin job ownership

Reviewed at `473a0b1b462f93ba631ddc906f34c44d4ce93d5f` (MB1226), matching
`snap_mediabot_v3_teuk_20261111_142227.zip`. Commit presence and inspected source
confirm implementation; no missing host test totals are inferred. This increment
changes documentation only. It does not declare phase D complete.

| Boundary | Delivered behavior | Remaining scope |
| --- | --- | --- |
| Connection output | NOTICE, paced PRIVMSG and deferred AntiFlood callbacks are retired when transport identity changes (MB1212–1214). | Final exit is a distinct boundary; physical loop removal can fail. |
| Nicklist timers | Exact registration retirement precedes independent stop/remove attempts (MB1218). | No universal retry or final-exit service was introduced. |
| Achievement children | Logical result ownership is separate from physical child ownership; accepted detached children remain tracked until collection; final shutdown polls within shared TERM/KILL budgets (MB1219–1225). | Unconfirmed collection stays explicit; this does not govern generic AsyncWorker children. |
| Archive child | Final exit and watcher refusal use bounded ownership checks and collection; late callbacks cannot clear another PID (MB1226). | Unconfirmed PID stays recorded; no claim of guaranteed collection under OS errors. |
| Scheduler/plugin jobs | Scheduler already exposes exact registration identity; plugin jobs retain name/clock records and lifecycle authorization gates. | Next: preserve exact ownership and failed cleanup records at the plugin/Scheduler boundary. |
| Generic AsyncWorker | Per-loop observational registry and asynchronous cancellation exist. | Review final-exit ownership separately; the active registry excludes finalized workers and is not a physical-child inventory. |

### Next runtime increment: plugin job registration ownership

Source inspection of [PluginManager](../Mediabot/PluginManager.pm)
`_mount_v3_jobs`, `_stop_v3_jobs` and `_remove_v3_jobs` finds that mounted records
contain a task name and clock, but no Scheduler registration identity. Stop and
remove operate by name. `_remove_v3_jobs` clears the entire mounted list even
when a remove returns false. Mount rollback also removes by name. These are
concrete source findings to reproduce, not a claim of a production incident.

[Scheduler](../Mediabot/Scheduler.pm) already provides `registration_id` and
`task_info`; [ShellWatch](../Mediabot/Partyline/ShellWatch.pm) `_remove_owned`
shows an existing exact-owner adapter. Reuse the established identity contract
where appropriate. Audit reentrancy inside Scheduler removal as well as the
caller: a pre-call identity check alone is not sufficient if cleanup replaces
the registration. Keep authorization, quarantine and lifecycle policy with the
manager; no general scheduler rewrite or new framework is required.

Acceptance for the next bounded patch:

1. Reproduce a same-name successor and a false/throwing removal against the real
   manager and Scheduler boundary before changing behavior.
2. Capture ownership at registration; old stop, unload and mount rollback must
   not stop or delete a successor. Preserve API v2 behavior and existing public
   task names, intervals and disabled-on-load behavior.
3. Retain enough ownership to diagnose and retry incomplete removal. Do not
   silently discard a still-owned task or report complete teardown on failure.
4. Keep existing entry/capability/enable/quarantine gates and test retained old
   callbacks after disable/unload; registration ownership complements these gates.
5. Extend [1072](../t/cases/1072_mb743_v3_events_jobs_lifecycle.t) and relevant
   [1091 diagnostics](../t/cases/1091_mb750_plugin_diagnostics.t) coverage instead
   of adding another historical test file. Cover normal lifecycle, rollback,
   repeated cleanup, reentrant replacement and failure recovery. Preserve native
   Scheduler integration and run the full suite once before the runtime commit.

After this boundary, checkpoint again before expanding scope. Generic worker
final-exit policy and DB timer cleanup remain candidates, not an instruction to
migrate every family. Phases B/C still have command-side writes and shared-cache
invalidation to review; phase E retains discovery/security/lifecycle authority.
Radio, YouTube, schema changes and a universal shutdown container remain outside
this increment. No runtime performance gain is claimed.

Validation for MB1227: documentation links and source symbols, snapshot/base
comparison, patch/reverse guards and the real commit script against a temporary
local remote. No runtime changes: do not rerun the full runtime suite solely for
this checkpoint. Host application/commit of MB1227 remains pending delivery.

## MB1228 — preserve Scheduler successors during cleanup

Base: `f92fb0903bf694030e243aaff161eb3e8c5e1793` (MB1227 on GitHub).
No newer snapshot was supplied; runtime source comes from that exact commit.
The existing host commit script remains separately hash-guarded.

The MB1227 audit's reentrancy prerequisite is now reproduced: both periodic and
calendar removal can lose a replacement registered by stop logging or loop
removal. The native Scheduler was invoked with deterministic loop/logger hooks;
the old implementation failed 20 assertions across the four scenarios, leaving
the replacement timer attached without its task record.

`Scheduler::remove` now rechecks the captured task reference after stop and after
loop removal. If nested cleanup already retired it, the outer call completes
without deleting the successor. Existing false returns for absent tasks and
stop/remove failures remain unchanged. The public signature is unchanged.

Existing case 575 now has 62 assertions, including retained callback inertness,
successor delivery and subsequent explicit cleanup. The local scheduler lane
passed 516 assertions across eight cases, including native IO::Async cases;
case 749 could not load JSON::MaybeXS locally. Plugin lifecycle/diagnostics
cases 1072 and 1091 passed 78 assertions. Full host acceptance remains pending.

This small prerequisite does not complete plugin-job ownership: the manager
still stores task names, clears failed removal records and rolls back by name.
Next apply the MB1227 acceptance contract there, including failed removal
recovery and exact registration capture. Do not mark those findings fixed by
this Scheduler change. No service, configuration, database or provider changes.

## MB1229 — incomplete plugin unload recovery

Base `d65f85b5c305276d8d1a9363563ad5f5b5a1bc96` (MB1228 on GitHub), matched
against `snap_mediabot_v3_teuk_20261111_182923.zip` for changed inputs.

The next bounded part of MB1227's acceptance contract is failure recovery.
Previously a false removal cleared mounted_jobs and unregister deleted the
plugin; an exception could abandon cleanup of later jobs. The persistent unload
could therefore record success while a task remained registered.

Now unresolved records stay on the disabled entry, other jobs are attempted,
and incomplete removal throws before persistent-state writing. Re-enabling or
replacing the partially unloaded entry is refused until unload is retried.
Native task_info confirmation of an absent task allows recovery after separate
operator cleanup. Command/event surfaces and late job callbacks remain retired.
No new retry timer, configuration, schema or API v2 lifecycle is introduced.

Existing case 1072 covers false/throwing/unavailable cleanup, partial progress,
retry, persistent-write suppression and activation/replacement refusal. Its
existing MB908 native fixture now injects IO::Async removal failure and verifies
actual notifier ownership, callback inertness and retry (including a task already
removed by the operator). Local targeted lane: 11 files, 404 assertions passed.
Full host acceptance remains pending; do not infer a host result from local tests.

Remaining: mounted task names still need exact registration identity at mount,
start/stop/remove and mount rollback. This patch does not claim same-name
successor protection in PluginManager; MB1228 only protects reentrant removal
inside Scheduler. Retaining failed records is the prerequisite for safely
changing that boundary. Generic workers and final-exit policy remain separate.

## MB1230 — exact plugin job ownership

Base `d8a690b9534da14d356bc22b7ffa5cbd6693a692` (MB1229 on GitHub), matched
against `snap_mediabot_v3_teuk_20261111_184619.zip` for changed inputs.

Native reproduction showed an old plugin stopping/removing a same-name successor,
activation starting that successor, and a retained old callback still executing.
The mounted record now contains the scheduler identity and exact callback
registration ID. All lifecycle operations check that identity; activation checks
again after start. Missing/superseded registrations are released without mutation,
while unknown identity or a different scheduler fails closed and retains cleanup
ownership. Existing API v2 behavior, task names, intervals and policy gates stay.

Mount publishes its owned records incrementally. A throwing add is inspected for
its exact callback registration, and rollback uses the same ownership-aware
removal path as unload. MB1229 failure retention/retry remains active. A
replacement during the handler revokes old output and subsequent-channel dispatch.
The native Scheduler registration_id/task_info contract is now required for v3
jobs; seven deterministic test doubles expose that existing native contract.
Pre-change in-memory records without identity are not guessed from their names;
use ordinary fresh process/plugin initialization when adopting this code.

Existing case 1072 and MB908 fixture cover lifecycle replacements, retained
callbacks, add/start replacement, failed mount/start rollback, post-add exceptions,
incomplete rollback recovery and replacement during output. No new historical
case file was introduced. Local targeted acceptance: 24 files, 981 assertions
passed, including Scheduler native cases. Full host suite/commit remains pending.

This completes the bounded plugin-job ownership/recovery implementation selected
in MB1227, subject to host acceptance. It does not complete all phase D. Next:
checkpoint remaining generic-worker/final-exit questions and phases B/C data
access responsibilities before selecting another family. Do not append another
shutdown migration automatically or introduce a universal resource framework.

## MB1231 — checkpoint and channel rule write boundary

Reviewed base `9508ecbf31e5993bba0430e32ac99b061263e987` and supplied snapshot
`snap_mediabot_v3_teuk_20261111_190100.zip`. MB1230 is now committed on
origin/master. Its full host test totals are not supplied here and are not
inferred from that commit. Earlier pending-acceptance notes describe delivery time.

| Area | State after review | Next decision |
| --- | --- | --- |
| A / Partyline | Plugin administration extraction delivered. | No further split without a concrete boundary and tests. |
| B / Helpers | Output admission delegated; broader responsibilities remain. | Preserve compatibility delegates; do not split by file size alone. |
| C / channel rules | Reader extracted; command still owns UPDATE and cache invalidation. | Selected next: isolate the UPDATE behind the existing domain module. |
| D / ownership | Connection output, nicklist, achievement/archive and plugin-job increments delivered. | Generic worker final-exit coordination and DB timer cleanup remain review candidates, not established leaks. |
| E / PluginManager | Persistence/diagnostics extracted; lifecycle authority retained. | Keep exact registration ownership and incomplete-unload recovery together. |

### Selected next increment: flood-rule UPDATE only

Source: [ChannelCommands](../Mediabot/ChannelCommands.pm),
`setChannelAntiFloodParams_ctx`, and [FloodRules](../Mediabot/Channel/FloodRules.pm),
`read`. Extract only the UPDATE into this existing data-access component. It
receives a DBI-compatible handle, channel ID and raw validated values; no bot,
transport, logger, clock or cache. Characterize behavior before choosing its
result shape; distinguish prepare failure from execute failure for diagnostics.
This is a structural change, not a newly demonstrated production bug.

Keep Master authorization, channel resolution, argument validation, AntiFlood
chanset gates and exact replies in the command. Keep invalidation of `_af_params`
and `_chan_flood_conf` for canonical and requested spellings there, after the
same successful execute/finish boundary. No new cache, normalization, transaction,
row creation, schema change or automatic retry is part of this increment.

Preserve DBI truth semantics including `0E0`, bind order, finish call order,
exception identity and failure diagnostics. Failed prepare/execute must not
invalidate caches or emit success; a thrown finish must not silently become
success. Do not fix input edge cases or zero-row semantics incidentally.
The no-argument display JOIN by channel name is a separate read contract; leave
it intact. Admission reader failure policy remains unchanged.

Extend existing [case 398](../t/cases/398_mb162_badword_and_afparams_cache_invalidation.t)
with actual component/command behavior, not just source-string checks. Cover
success, false prepare/execute, thrown DBI operations, `0E0`, cache-key isolation,
permission/validation refusals and unchanged display behavior. Keep reader and
admission cases 627/337 and native command routing in targeted acceptance, then
run the full suite once before the runtime commit. Avoid another historical
case file merely for this extraction.

MB1231 itself changes documentation only. Validate relative links, reviewed
symbols and the guarded patch/commit workflow; no runtime suite is needed for
this checkpoint. The write extraction is planned, not implemented by MB1231.

## MB1232 — channel flood-rule UPDATE boundary

Base `2325530f6eaddf8c75d6b89330aacc0bf20c6d3f` (MB1231), matched against
`snap_mediabot_v3_teuk_20261111_190746.zip` for changed inputs.

`Channel::FloodRules::write` receives the DB handle, channel ID and validated raw
values; owns SQL and binding; returns prepare_error, execute_error or updated.
It deliberately hands the statement back to the command after execute. The
command retains diagnostics and finish: execute failure historically logs before
finish, success finishes before invalidating both cache spellings and replying.
This keeps the domain module free of logger/transport callbacks without moving
observable cleanup order. Exceptions propagate unchanged and 0E0 stays successful.
The historical no-argument JOIN, input validation and authorization are unchanged.
This bounded extraction does not complete all phase C or create a generic DB API.

Existing case 398 now invokes the real command with DB/IRC dependencies replaced
at their boundaries, instead of simulating cache refresh and manually deleting
keys. Ninety behavioral assertions passed against the unchanged command first;
the same checks cover the extracted implementation. Additional component checks
verify SQL/binds and explicit statement handoff. No new case file is introduced.
Local six-file lane: 516 assertions passed. Native case 1306 also passed its
first 131 assertions but could not complete: Config::Simple is absent locally
when loading the full bot. This is not a passing integration case. The package
includes it in host targeted acceptance; full acceptance/commit remain pending.

Next: assess the display query as a separate contract, retaining lookup by name,
missing-row response and diagnostic/finish ordering. Do not replace it with the
admission reader just because both query CHANNEL_FLOOD. Remaining phase D review
questions stay in the MB1231 checkpoint; no automatic shutdown migration.

## MB1233 — operator flood-rule display read

Base `cdbdbee69a0bbf666f304e9e91c4f4fab8525419`, matched against supplied
`snap_mediabot_v3_teuk_20261111_192531.zip` for changed inputs. MB1232 is
committed on origin/master; no host assertion totals are inferred from that fact.

`Channel::FloodRules::read_for_display` owns the existing SELECT/JOIN, exact
channel-name binding and fetch. It returns found/missing/error plus its statement.
The command retains Master authorization, channel resolution, diagnostic and
notice rendering, then finish. In particular, notices precede finish, while
false execute is diagnosed before finish. Thrown prepare/execute/fetch or notice
does not gain an implicit cleanup call. DBI 0E0 remains truthy; null values still
render as zero. No new cache, transaction, retry or normalization is introduced.

This separate method is deliberate: admission's read uses channel ID, owns its
finish timing and has a different failure policy. Do not substitute one for the
other. The UPDATE extraction and existing cache invalidation remain unchanged.

Case 398's expanded native command checks passed against the unmodified command
before extraction (191 assertions), including literal percent/underscore in the
name, missing/null rows, singular/plural output, false results, exception identity,
notice failure and complete operation ordering. Case 44 now checks the SQL's
actual owner. No additional historical test file was introduced.

Local targeted lane: six files, 599 assertions passed. Full target-host
acceptance and commit remain pending; native integration case 1306 still needs
the full bot dependencies absent from this local environment.
After acceptance, checkpoint the bounded channel data-access pilot: antifloodset
read/write now have an explicit owner, but other channel info/chanset queries and
broader Helpers boundaries remain. Select further work from inspected call sites;
do not claim all phase C complete or automatically move every SQL statement.

## MB1234 — channel data-access checkpoint

Reviewed base `7b4785676667d3111fdca084b2a8137531f69eb8` (MB1233 on
origin/master), matched against `snap_mediabot_v3_teuk_20261111_194142.zip`.
MB1232 and MB1233 are committed; missing detailed host test reports are not
reconstructed from those commits. This delivery changes documentation only.

### Boundaries now present and still open

| Caller / source | Current boundary | Decision |
| --- | --- | --- |
| [OutputPolicy](../Mediabot/IRC/OutputPolicy.pm), `checkAntiFlood` | FloodRules ID reader; policy owns defaults/cache/admission fallback. | Retain existing MB1210 contract. |
| [ChannelCommands](../Mediabot/ChannelCommands.pm), `setChannelAntiFloodParams_ctx` | FloodRules UPDATE and display JOIN; command owns permissions, diagnostics, replies and statement finish. | Bounded pilot implemented in MB1232–1233. |
| ChannelCommands, `userChannelInfo_ctx` | Separate ID query including notification and LIMIT 1. | Defer; neither admission nor display reader is an interchangeable replacement. |
| [Helpers](../Mediabot/Helpers.pm), `setChannelAntiFlood` | Chanset bootstrap SELECT/INSERT/re-read plus notices and insert ID. | Defer as a separate mutation contract; do not turn the UPDATE into an upsert. |
| [Sender](../Mediabot/IRC/Sender.pm), `_badwords_for_channel` | SQL/fetch/validation mixed with cache, diagnostics and fallback in IRC transport. | Selected next: extract only its complete database read. |

The next boundary is selected for its transport/data-access separation and
existing native fault coverage, not because this review establishes a new bug.
Do not chase every CHANNEL_FLOOD statement merely to make the table appear in
one file. Phases B/C remain incremental; phase D's generic worker final-exit and
DB timer questions remain open review candidates, not confirmed resource leaks.
The bounded A/E pilots and plugin-job ownership work remain delivered.

### Next implementation: outgoing badword read

Introduce a small channel-domain reader receiving a DBI-compatible handle and
the original target name. Move the existing SELECT/JOIN, fetch loop, row/value
validation and statement cleanup there. Return a complete list or explicit
failure; never expose a partial list as successful data. It must not depend on
Helpers, the bot, IRC transport, logger, metrics, clock or a new cache.

Retain `_badwords_for_channel` as the policy owner: lower-case cache identity,
original SQL bind/wire target, current 300-second freshness boundary, and shared
PRIVMSG/ACTION behavior. On failure keep the old list AND its original age,
retry on the next expired lookup, and keep initial diagnostic-and-send behavior
when there is no confirmed cache. A successful empty list is valid cache data.
Do not borrow AntiFlood's global-only fallback or its negative-cache policy.

Preserve these observed database semantics before considering improvements:

- False prepare/execute, thrown operations, invalid rows/reference values and
  a fetch error after partial rows fail the whole read.
- Undefined word values are skipped; ordinary scalar words retain current `lc`
  normalization, ordering and duplicates. No new regex or Unicode folding rule.
- Capture complete-read success before finish, which can clear driver errors.
  Attempt finish for an acquired statement; a finish exception is currently
  contained and does not turn a completed read into failure.
- Keep the existing diagnostic and query-error metric at the policy boundary;
  logger/metric failures remain contained. Do not leak database details to IRC.

Extend [native output case 1306](../t/cases/1306_mb881_irc_output_policy.t)
and its existing fixtures. Preserve RaiseError 0/1, partial-fetch failure,
empty-list recovery, exact TTL boundary, mixed-case cache identity, unrelated
channel isolation, add/remove invalidation and unchanged wire/history targets.
Add direct reader checks only where native coverage cannot observe the contract.
Run the targeted output/command lane, then the full suite once before commit.
The new reader should load without pulling in the bot or transport graph.

MB1234 validation is documentation links/source symbols and guarded patch flow;
no bot test suite is needed for these documentation-only edits. The reader
extraction is the next implementation, not a runtime change in this checkpoint.

## MB1235 — complete outgoing badword reads

Base `289e8487ae9d2e30fc87910cea6422d6203f99d4` (MB1234 on origin/master).
No newer snapshot was supplied; tracked inputs come exclusively from this Git
revision. The existing commit.sh hash guard is retained from the last supplied
snapshot, not reconstructed from GitHub.

`Channel::Badwords::read` owns the unchanged query, literal target bind, fetch
validation, lower-case scalar list and finish attempt. It returns only a complete
successful list (including an empty list) or explicit failure without partial
words. It has no bot, cache, clock, logger or transport dependency.

Sender retains the current 300-second freshness rule, lower-case cache identity,
original query/wire target, last-confirmed words and age after failure, initial
empty fallback, retry and existing diagnostic/metric behavior. Successful read
status is still captured before finish; finish exceptions remain contained and do
not invalidate a completed read. No command write or invalidation code changes.

The existing MB881 fixture now has 146 fault/policy assertions that passed against
Sender before extraction and after it. Existing case 1306 invokes these checks;
o new historical case file is introduced. Existing case 1304 verifies cold module
loading without Helpers or provider dependencies. The full native case 1306 needs
full bot dependencies absent locally and remains required on the target host.
Full host acceptance and commit/push are pending at package preparation.

Next: review add/remove command data access and its no-op/invalidation semantics
before moving writes; do not change storage collation, matching, TTL or fail-open
versus confirmed-rule behavior as a side effect. Phase C remains incremental.

## MB1236 — badword command data access

Base `043310dd85bc12f11b552015d8e0f8706dabdd88` (MB1235 on origin/master),
matched against `snap_mediabot_v3_teuk_20261111_200023.zip` for changed inputs.
MB1235 is committed; no detailed host assertion total is inferred from its commit.

Channel::Badwords now owns the exact add/remove lookup queries, INSERT and DELETE.
The command-specific functions return DBI result, statement and original SQL for
existing diagnostics. Their private executor is local to this domain, not a new
generic database abstraction. Exceptions and DBI 0E0 truth remain unchanged.

Commands still own fetch/finish sequencing, authorization, raw-word normalization,
no-op replies and audit messages. Existing add no-op replies/audits before finish;
remove no-op finishes before replying. Mutation success invalidates lower-case,
canonical and typed cache keys before reply/audit/finish, as before. A finish or
notice exception after mutation does not undo the already-completed invalidation.
No new transaction, upsert, retry, row-count interpretation or collation change.
The outgoing reader and last-confirmed cache policy are unchanged.

Existing MB881 fixture gains 134 command assertions, passing on the old handlers
before extraction and the new ones afterwards. Together with MB1235's 146 read
checks, the offline/native shared fixture has 280 assertions. Case 1306 runs both;
no new historical test file is added. Full native integration still requires bot
dependencies absent locally and remains mandatory on the host before commit.

Next: checkpoint the channel badword pilot after acceptance. The read/write SQL
boundary is implemented; do not merge command ownership or cache policies simply
because they share the table. Reassess the remaining B/C and D priorities before
starting another family. Full host acceptance and commit remain pending here.

## MB1237 — badword pilot and DB timer review

Reviewed `8907a26c0dadee96622a23c24c678236e5763070` (MB1236 on
origin/master) against `snap_mediabot_v3_teuk_20261111_201401.zip`.
MB1235/MB1236 are committed; missing host assertion totals are not inferred.
This checkpoint changes documentation only, not timer or database behavior.

### Delivered boundaries and remaining scope

| Area | Bounded work delivered | Remaining decision |
| --- | --- | --- |
| A | Partyline plugin administration extracted. | Further parsing/rendering separation only with a concrete need. |
| B | Helpers output admission delegated. | Wider dependency reduction remains open; avoid cosmetic file splitting. |
| C | Flood-rule admission reader and antifloodset read/write; badword outgoing reader and command SQL. | Pilots complete as implementations. Chanset bootstrap and chaninfo retain separate contracts; no automatic bulk extraction. |
| D | Output/nicklist retirement, achievement/archive ownership and plugin-job recovery/identity. | Next: DB timer reload publication under reentrant callbacks. Generic-worker final-exit coordination remains separate. |
| E | Plugin persistence and diagnostics separated. | Keep lifecycle/capability authority in PluginManager. |

The badword domain owns SQL, not command authorization or cache authority.
Sender still owns confirmed-rule fallback; commands still own no-op responses,
mutation invalidation and their different finish order. Do not merge these
policies or add a generic repository abstraction to declare all phase C finished.

### Next review: DB timer reload publication

Source: [DBCommands](../Mediabot/DBCommands.pm), `onStartTimers` and
`_stop_all_runtime_db_timers`. Existing [case 403](../t/cases/403_mb164_onstarttimers_stage_fresh_before_publish.t)
already exercises native Periodic timers, SQLite, setup rollback and public wiring.
Reuse it rather than creating another historical case file.

Observed protections: a complete DB snapshot precedes staging; add/start failure
rolls back fresh attempts and keeps the old set; tick callbacks compare exact
published timer identity. Retirement detaches hTimers before stop/remove.
These protections must remain. The final publication currently copies the staged
set into hTimers after calling retirement; no reload-generation check is visible
at that publication site. This is a review hypothesis, not a reproduced defect.

The next increment should first inject a nested reload or replacement through
logging, timer add/start and old stop/remove seams, and retain callbacks. Determine
whether an older attempt can retire or overwrite a later published set. Include
nested failure as well as success; record which invocation retains authority.
If a failure is reproduced, make the smallest ownership fix with these criteria:

- A superseded attempt cannot publish over or stop a later authorized timer set.
- Losing attempts clean only their own staged notifiers, including partial setup;
  cleanup callbacks cannot revive obsolete publication authority.
- Failed DB reads/setup retain the working set and current return/diagnostic
  contracts unless an explicitly documented correction is necessary.
- Queued obsolete ticks stay inert; normal startup, empty snapshots and sequential
  reconnect still publish once and execute each scheduled command once.
- Keep SQL/schema, command dispatch, responder retirement, final-exit policy and
  unrelated Scheduler jobs outside this change. Do not add a universal stop-all.

Characterize behavior before choosing registry identity versus a generation
mechanism; neither is mandated by this checkpoint. If the suspected sequence is
already safe, record that evidence and choose another concrete remaining gap
instead of manufacturing a runtime fix. Target native case 403 and adjacent
DB-timer safety/IRC-write cases, then the full suite once for a runtime change.

MB1237 checks documentation links and reviewed source symbols plus guarded patch
application/commit flow. No bot suite is required for this documentation-only
checkpoint. The next timer investigation and any fix are not implemented here.


## MB1238 — Reentrant DB timer publication

Prepared against MB1237 commit `10a311c924985506792a5e5d95bcfe499c77b7d0`.
The MB1237 hypothesis is reproduced with the real DBCommands module, native
IO::Async Periodic timers and a private SQLite database: an older invocation
can retire/overwrite a nested successful publication. Retirement-time nesting
can also leave the overwritten timers attached but unregistered.

The fix records successful publication identity. Each attempt checks that
identity before setup, after add/start and after retirement. A superseded
attempt returns zero and cleans only its own attempted timers. An empty nested
publication also wins. Nested DB/setup failures do not change publication
identity, so a still-authorized outer attempt can complete. Cleanup reentrancy
cannot restore an obsolete attempt's authority. This covers nested reloads;
it does not redefine arbitrary direct hTimers writes or operator mutations.

Existing [case 403](../t/cases/403_mb164_onstarttimers_stage_fresh_before_publish.t)
uses [the native fixture](../t/lib/MB1238TimerReload.pm): 294 assertions, with
58 failures against the unchanged base and all passing with the fix. Four
adjacent cases pass 58 assertions locally. Full case 403 and XAUTH case 1223
need missing full-bot dependencies locally; their host acceptance and the full
suite are pending. The delivery requires both before commit/push. No new
historical case file, schema change or service action is introduced.

Next review: timer tick callbacks check ownership before logging, then write.
Investigate replacement during that log callback using retained native ticks;
do not assume a defect or expand final-exit handling without reproduction.
Broader phases B/C/D and generic-worker exit coordination remain open.


## MB1239 — Timer authority after logging

Base: MB1238 R2 commit `35bdd3b4579b42ac3654525998a21ad29f66f3d8`, verified on
GitHub and matching tracked files in the supplied 21:23:32 snapshot. R2 confines
native timer scenarios to case 403's existing child and preserves unrelated
loop handles. This confirms the committed revision, not an unseen full-suite
acceptance transcript.

The selected tick-time hypothesis is reproduced in both onStartTimers and
mbAddTimer_ctx callbacks: logging can synchronously replace or retire a timer,
yet its already-running callback still sends the old command. Eight of 102 new
native assertions fail on the base. The fix rechecks exact hTimers identity
after logging, before entering the existing guarded IRC writer. It does not
retry a command or execute the replacement timer early. A failed reload leaves
the same timer authorized; logger exceptions retain their original identity.

The existing native fixture now covers both entry points, normal delivery,
replacement (including identical name and command), empty reload, explicit
retirement, failed DB read, throwing logger and retained stale ticks. All 390
reload/tick assertions pass locally, as do 65 assertions in five adjacent cases.
Case 403 remains in its native child; no extra process, sleep or historical
case file. Full case 403/XAUTH integration requires the host's full-bot
dependencies and the complete host suite remains mandatory before commit.

This closes the two selected DB-timer reentrancy gaps, not a universal resource
lifecycle audit. Next checkpoint: review remaining phase B Helpers dependencies
and select one bounded boundary with existing behavioral tests. Keep arbitrary
operator mutation during setup and generic-worker final-exit coordination as
separate open questions; do not broaden this tick fix into a timer framework.


## MB1240 — Helpers local version boundary

Reviewed at MB1239 commit `8437a8901e42da62238c55cd68718e0b1f43507a`,
matching tracked files in the supplied 2026-11-11 21:50:52 snapshot.
MB1238 R2 (`35bdd3b4`) and MB1239 (`8437a890`) are committed on GitHub.
Their full host acceptance transcripts were not supplied; do not invent totals.
This checkpoint implements no runtime extraction or new timer behavior.

### Boundary review

| Candidate | Observed coupling | Decision |
| --- | --- | --- |
| Local version identity in [Helpers](../Mediabot/Helpers.pm), `_cached_local_version`, `_read_local_version`, `getLocalVersion` | [Remote](../Mediabot/Version/Remote.pm) explicitly requires Helpers when local hooks are absent, although local identity needs only file access, normalization, logging and existing bot cache. | Selected. Small domain adjacent to existing Format and Remote modules; preserve the facade. |
| Authentication/user lookup in Helpers, `get_user_from_message`, `get_user_from_whois` | Shared user caches, hostmask resolution, authentication and DB policy. | Defer; not a mechanical utility extraction. It needs a separate security and invalidation contract. |
| Resolver/whereis in Helpers, `resolve_ctx`, `whereis_async` | Operator responses, asynchronous workers and transport failure behavior. | Defer; larger lifecycle/command boundary than local identity. |
| Existing output/archive delegates | Helpers already forwards to owning modules. | Retain compatibility; moving forwarding wrappers alone would not reduce ownership ambiguity. |

### Selected implementation scope

Introduce a small local-version component (proposed `Mediabot::Version::Local`)
that owns local reading/cache fallback, leaving public Helpers entry points and
imports compatible. The success criterion is that the component can serve local
identity without loading Helpers, HTTP, DBI or AsyncWorker. Remote's local fallback
should use it when no legacy override is installed, instead of requiring Helpers.
Existing overrides remain optional call-time hooks; do not turn them into mandatory
reverse imports or recursion between two forwarding wrappers.

[Format](../Mediabot/Version/Format.pm) already owns normalization and comparison.
Keep that ownership. `versionCheck` remains command routing/presentation; remote
URLs, worker budgets and error categories stay in Remote. No version grammar,
network retry policy, VERSION contents or release process change belongs here.

### Contracts to characterize before moving code

- **Path lifetime:** Helpers currently resolves its absolute source path at module
  load and derives VERSION from that tree. Preserve foreign-cwd behavior and the
  moment the path becomes fixed, including Helpers-first versus Local-first load
  order. Do not accidentally derive the root one directory too shallow after
  moving into Version/. Explicitly test symlink/source-tree resolution before
  choosing how the facade anchors the path; do not silently change it.
- **File semantics:** read the first line with the current I/O layer and normalize
  through the existing hook. Characterize absent/empty files, whitespace, the
  Undefined sentinel and malformed values; do not mix encoding/BOM fixes into
  this structural change. Reading at startup stays local-only.
- **Cache semantics:** usable disk identity refreshes main_prog_version. An
  unusable read falls back to the last usable cached value; the sentinel must
  not poison that value. The cache accessor does not perform disk/network I/O.
- **Hooks and diagnostics:** preserve Helpers normalizer/read/local/cache hook
  overrides where they are used, arguments, return values and logger order.
  Characterize logger exceptions and existing undef/non-object call behavior;
  do not introduce unrelated validation changes or silently suppress failures.
- **Update identity remains distinct:** [Update::_read_local_version](../Mediabot/Update.pm)
  resolves the selected update project directory, opens with UTF-8, and returns
  undef rather than the same sentinel policy. Do not merge it just because it
  has a similar function name. Update completion/deployment ownership is separate.

### Validation and delivery gates

Extend existing [case 606](../t/cases/606_mb388_release_version_identity.t) and
[case 607](../t/cases/607_mb389_local_startup_semantic_version_compare.t).
Case 606 currently asserts lexical declarations in Helpers: replace those
location checks with actual source-root/cwd behavior while retaining its existing
async fallback checks. Case 607 already tests foreign cwd, no HTTP startup,
Format/Helpers load orders and call-time parser overrides. Extend its existing
bounded cold probes rather than adding a historical case per module.

Use temporary source trees/files and actual components; never rewrite the live
repository VERSION to simulate failure. Compare behavior before/after the move.
Include [539](../t/cases/539_mb317_version_check_async_nonblocking.t),
[818](../t/cases/818_mb638_remote_version_diagnosis.t),
[821](../t/cases/821_mb641_version_worker_terminal_truth.t) and
[834](../t/cases/834_mb652_version_asyncworker_migration.t) in targeted acceptance:
834 explicitly overrides the Helpers cache accessor. Test all relevant load
orders so passing without Helpers does not break historical integration with it.
Run the full suite once on the host before committing the eventual runtime patch.

MB1240 itself changes documentation only. Check links/source symbols and guarded
patch/commit workflow; do not spend another full bot suite on this checkpoint.
Phase B remains open until the extraction is implemented and accepted. Phases C/D
still include broader domain boundaries and generic-worker final-exit questions;
this selection does not declare the architecture roadmap complete.


## MB1241 — Local version component

Base: MB1240 commit `c1cc262b9ee59e6cc69101e3c24a22e10586736e` from GitHub.
No newer snapshot was supplied; commit.sh is guarded against the last supplied
21:50:52 snapshot. [Local](../Mediabot/Version/Local.pm) owns first-line reading,
normalization through an explicit callback, cache access and fallback policy.
It has only core file/path dependencies plus Format; no reverse Helpers import.

Helpers remains the compatibility adapter. It deliberately retains its original
load-time absolute source anchor, including symlink resolution, and passes that
path to Local. Moving this anchor into a lazily loaded helper would change
behavior after cwd/source-tree changes. Normalizer and reader adapters resolve
legacy symbols when invoked, even if a logger replaces a hook during the call.
The standalone Local entry point anchors its own tree when the component loads.

Remote prefers existing Helpers hooks when present; otherwise local/cache
fallback uses Local without importing Helpers. Network requests, TLS, worker
limits, versionCheck rendering, comparison grammar and Update's different
project-tree reader remain unchanged. This is one bounded phase B extraction,
not elimination of every bidirectional compatibility hook.

[Case 607](../t/cases/607_mb389_local_startup_semantic_version_compare.t) uses
[the shared native fixture](../t/lib/MB1241LocalVersion.pm) with independent
temporary trees and the existing bounded cold-probe helper. It covers first
line/whitespace, non-semantic usable labels, empty/missing/Undefined input,
foreign cwd, a symlinked Helpers source, cache immutability, exact diagnostics,
logger exception identity, hook overrides and six load/entry configurations.
[Case 606](../t/cases/606_mb388_release_version_identity.t) replaces three
source-location checks with this behavioral coverage; its runtime checks remain.

The 64 legacy assertions pass on the unchanged base. All 189 extended assertions
pass after extraction. Four executable targeted cases pass 264 assertions locally.
Cases 818 and 834 fail on both base and candidate because HTML::Entities is absent
from this environment; this is not a passing integration lane. The delivery runs
all six targeted cases and one full host suite before commit/push. No host result
is claimed until supplied. No schema, runtime configuration or service action.

Next review: remaining Helpers versionCheck presentation/routing is still a
command concern, while Remote owns transport. Inspect its callers and existing
539/607 tests before deciding whether another extraction is useful. Do not move
small wrappers merely to shrink the file, and do not combine this with Update's
separate deployment identity or generic-worker shutdown work.


## MB1242 — Version command presentation

Base `55eedd9e7fdc4de524f9ca0dbe36ac419822b29b` (MB1241 on origin/master)
exactly matches the tracked files in `snap_mediabot_v3_teuk_20261112_111856.zip`.
MB1241 is committed; its full host assertion total was not supplied and is not
inferred from that commit.

The caller review found the core `version` dispatch in
[Mediabot](../Mediabot/Mediabot.pm) and historical Helpers imports. The command
has a distinct contract: emit cached/local identity first, audit, then request
an optional remote follow-up. This belongs neither to file policy nor HTTP.
[Version::Command](../Mediabot/Version/Command.pm) now owns that orchestration
and wording. It imports no Helpers, file reader, HTTP, DBI or worker. Context
still owns target routing. Six explicit callbacks supply normalization, cached
identity, local read, comparison, audit and remote submission.

Helpers::versionCheck remains the exported adapter. Callback closures resolve
historical functions at invocation time, including an audit replacing the remote
hook and a comparator replaced before deferred completion. No production caller
is redirected away from this compatibility surface. Local, Format, Remote,
Update, remote completion/lifecycle and command permission checks are unchanged.
The no-loop synchronous compatibility path still belongs to Remote; the command
extraction does not promise to make that path asynchronous.

The same 135 behavioral assertions pass through actual Helpers before and after
extraction. The standalone component passes 134 assertions. These check immediate
versus deferred/inline completion, missing and invalid identity, remote ordering,
exact messages/audit arguments, fallback cache and exception identity at reply,
audit, submission and comparison. Submission returning false still leaves the
historical command return of 1; no retry or duplicate-completion policy is added.
Existing [case 539](../t/cases/539_mb317_version_check_async_nonblocking.t) runs
[the fixture](../t/lib/MB1242VersionCommand.pm) without a new historical case file
or sleep. Its worker/startup checks remain; core case 609 follows the new owner.

Five executable targeted cases pass 555 assertions locally. The wider seven-case
lane has 31 failures in cases 818/834 because loading External requires the absent
IO::Socket::SSL dependency here; it is not a passing lane. The package requires
all seven cases and one full suite on the target host before commit/push.
No full host acceptance, schema/configuration/service change or speedup is claimed.

Next: checkpoint the version domain (Format, Local, Remote, Command) and inspect
remaining phase B/C candidates against concrete coupling. Do not extract the
remaining small facade delegates for line-count reduction. Authentication lookup
and its cache invalidation need an explicit security contract before moving;
generic-worker final-exit coordination remains a separate phase D investigation.


## MB1243 — Version checkpoint and chaninfo read

Reviewed at `2db3d45be89332d731874aca71f298325975ef9f` (MB1242 on
origin/master), matching all tracked files in the supplied
`snap_mediabot_v3_teuk_20261112_115451.zip`. MB1241 (`55eedd9e`) and
MB1242 (`2db3d45b`) are committed. Their complete host acceptance transcripts
were not supplied; no assertion counts are inferred. This is a documentation
checkpoint, not a runtime extraction or a claim that phase B is complete.

### Version domain after the bounded split

| Owner | Responsibility retained | Compatibility boundary |
| --- | --- | --- |
| [Format](../Mediabot/Version/Format.pm) | Normalization, grammar and comparison. | Existing optional Helpers parser/comparator hooks remain call-time. |
| [Local](../Mediabot/Version/Local.pm) | First-line file identity and cached fallback. | Helpers supplies its historical path anchor and hooks; Update keeps its distinct project reader. |
| [Remote](../Mediabot/Version/Remote.pm) | Remote VERSION requests, diagnostics and AsyncWorker adaptation. | Optional Helpers hooks remain; no-loop synchronous fallback is unchanged. |
| [Command](../Mediabot/Version/Command.pm) | Immediate reply, audit and remote follow-up presentation. | Helpers supplies callbacks; Context owns reply routing; core dispatch still uses versionCheck. |

[539](../t/cases/539_mb317_version_check_async_nonblocking.t),
[606](../t/cases/606_mb388_release_version_identity.t),
[607](../t/cases/607_mb389_local_startup_semantic_version_compare.t) and
[609](../t/cases/609_mb391_core_command_release_contract.t) retain native facade,
path, presentation and wiring coverage. The current modules clarify ownership;
further moving small Helpers forwarding wrappers would not add a useful boundary.

### Candidate review and next bounded implementation

- **Selected: chaninfo's antiflood parameter read.**
  [ChannelCommands::userChannelInfo_ctx](../Mediabot/ChannelCommands.pm) still
  prepares an ID-based CHANNEL_FLOOD SELECT after reading its flags. The domain
  already has [FloodRules](../Mediabot/Channel/FloodRules.pm), but neither its
  admission read nor its operator name-based display read has this exact contract.
- **Defer whole chaninfo extraction.** Owner metadata, flags, Master-only key
  disclosure and response/audit sequencing are command responsibilities. Moving
  all three queries at once would unnecessarily enlarge this increment.
- **Defer authentication/cache extraction.** Helpers::get_user_from_message
  combines a five-second hostmask cache, lazy Auth/User construction and identity
  lookup; getIdChannelSet has separate 120-second positive/negative caching.
  They require their own invalidation/security contract, not mechanical copying.
- **Keep generic-worker final-exit coordination separate.** Existing phase D
  inventory remains authoritative; no universal shutdown coordinator is added.

Add a narrowly named FloodRules reader for chaninfo, receiving only the DB handle
and channel ID. Preserve the exact five-column SELECT (nbmsg_max, nbmsg, duration,
timetowait, notification), bound ID and LIMIT 1. Do not substitute the existing
three-column read or the name-based JOIN. Do not normalize DB values, interpret
0E0 as failure, introduce caching or change admission defaults.

Before implementation, characterize the actual userChannelInfo_ctx handler and
compare the same scenarios after extraction. Existing
[case 398](../t/cases/398_mb162_badword_and_afparams_cache_invalidation.t)
already has native FloodRules/ChannelCommands fixtures and is the first candidate
for extending coverage without another historical case file. Its current
antifloodset tests do not by themselves prove chaninfo's distinct contract.

Required behavior and failure matrix:

- Preserve explicit-channel versus Context-channel selection, original target
  spelling, cache object/id validation, notice target and final audit arguments.
- Main owner lookup remains first. Missing owner or failed main query must not
  launch flags/flood reads. Preserve public notices and authenticated Master-only
  modes/key/autojoin disclosure, including denied/throwing level checks.
- No nonempty flag means no flag notice; only the existing case-insensitive
  /AntiFlood/ match triggers flood reading. Do not tighten matching in this refactor.
- The flags statement finishes before its notice; flood success fetches, replies
  (including the exact missing-row text), then finishes, then audits. Notification
  uses existing Perl truth for ON/OFF. Preserve undefined/raw-value behavior.
- False flood prepare/execute logs the same query diagnostic and reaches final
  audit without a flood notice or new finish call. Exceptions from prepare,
  execute, fetch, notice, finish or logger retain identity and historical order.
- Keep DBI diagnostic tests isolated from real DBI magic and preserve pre-existing
  state. Retain every existing admission/display/write test in case 398/627.

The reader may return its original statement and SQL for command-owned cleanup
and diagnostics, following the existing domain pattern; do not hide exceptions
or add a generic database abstraction. Any cleanup improvement discovered during
characterization needs a separately justified behavior change, not a silent fix.
Target native chaninfo plus existing FloodRules tests, then run the complete suite
once before the eventual runtime commit. MB1243 itself needs documentation
link/symbol and guarded patch/commit checks only; no full bot suite is required.


## MB1244 — Chaninfo antiflood reader

Base `a9343f0485423ec5f364304ad45a355aca73afe6` is MB1243 on origin/master.
No newer snapshot was supplied; the existing commit.sh remains guarded against
the supplied 2026-11-12 11:54:51 snapshot. MB1243 is committed; no unprovided
host test results are inferred.

[Channel::FloodRules::read_for_channel_info](../Mediabot/Channel/FloodRules.pm)
owns chaninfo's exact five-column ID-based SELECT, execute and fetch. It returns
found/missing/error, the original row/statement and the original SQL text. No
normalization, defaults, cache, logger, bot or transport is introduced. Existing
admission and name-based display readers are deliberately unchanged.

[ChannelCommands::userChannelInfo_ctx](../Mediabot/ChannelCommands.pm) still owns
channel selection and existence/id checks, owner and flag reads, Master-only
key/mode/autojoin disclosure, notices, SQL diagnostics, finish and final audit.
In particular, false prepare/execute still logs without a new finish attempt;
success (including a missing row) notices before finish. DBI 0E0 stays true.
Thrown DBI/notice/logger/finish failures propagate unchanged. Undefined numeric
values retain their existing interpolation warnings; this extraction does not
silently turn them into zeros or repair legacy cleanup behavior.

[Case 398](../t/cases/398_mb162_badword_and_afparams_cache_invalidation.t) invokes
[the actual-command fixture](../t/lib/MB1244Chaninfo.pm). Its 32 scenarios cover
explicit/context targets, owner/cache/id failures, authenticated/denied/throwing
Master checks, flags and substring matching, missing/raw/undefined flood values,
notification truth and DBI/callback faults. All 358 assertions pass on the old
command and after extraction. The complete operation/notice/diagnostic traces
also match the baseline. DBI diagnostics use a localized scalar slot, not a write
to real DBI magic. Existing case 398 behavior checks remain intact.

The targeted lane (398, 337, 627, 1304, 1538; six files because 398 has two cases)
passes 966 assertions locally. The package checks the shared fixture offline and
requires this targeted lane plus one complete host suite before commit/push.
Full host acceptance remains pending. No new historical case file, schema,
configuration, service action or performance claim is introduced.

Next: review the remaining chaninfo owner/flag read contracts before deciding
whether another domain reader is worthwhile. This increment does not authorize
bulk relocation of permission/presentation code. Keep key disclosure in the
command and retain admission versus display failure-policy differences. Phase B
and broader C/D remain open, including authentication cache contracts and
separate generic-worker final-exit coordination.


## MB1245 — Chaninfo registration reader

Base `dd2a8605a8227a4d479af8953b1374535e5ce8ba` is committed MB1244.
Every tracked source file matches the supplied 2026-11-12 12:20:32 snapshot;
commit.sh is guarded against that snapshot. No missing host totals are inferred.

[Channel::Registration::read_for_info](../Mediabot/Channel/Registration.pm)
owns the exact registration SELECT, prepare, execute and fetch. The USER_CHANNEL,
USER and CHANNEL join, level 500, LIMIT 1, bound channel ID and all raw fields
(including key) remain unchanged. Its found/missing/error result carries the
original row, statement and SQL. It loads independently without bot, transport,
DBI or cache dependencies and introduces no defaults or schema changes.

[Chaninfo](../Mediabot/ChannelCommands.pm) retains channel selection, permissions,
Master-only key/mode/autojoin disclosure, defaults, notices, diagnostics, finish
and audit. Success finishes before presentation; false execute logs and notices
before finish. Thrown prepare/execute/fetch/finish/logger/notice failures retain
identity and ordering. No cleanup improvement is smuggled into the extraction.
Flags and antiflood follow only after successful registration as before.

[The existing fixture](../t/lib/MB1244Chaninfo.pm), still invoked by case 398,
now covers 41 scenarios and 416 assertions. All pass against both the original
command and the extraction; complete traces match. Added cases exercise every
registration statement failure, false finish, throwing diagnostics/notices,
raw metadata and defined empty strings. Ordinary callers cannot receive keys.
The six-file targeted lane passes 1,024 assertions locally. The package checks
cold loading and baseline traces, then requires the targeted lane and one full
host suite before commit/push. Complete host acceptance remains pending.

Next: characterize the remaining chaninfo flags query before deciding whether
its own domain reader is worthwhile. Keep permission and presentation authority
in the command. Broader phases B/C/D remain open, including authentication cache
contracts and separate generic-worker final-exit coordination.


## MB1246 — Chaninfo flags reader

Base `15680ec6700d209572ec3c00c4621c13886c2abc` is committed MB1245. Every tracked
file matches the supplied 2026-11-12 12:34:51 snapshot. commit.sh is guarded
against that snapshot; missing host test reports are not inferred from commits.

[Channel::Flags::read_for_info](../Mediabot/Channel/Flags.pm) owns chaninfo's
exact CHANNEL_SET/CHANSET_LIST SELECT, bound ID, prepare, execute and raw row
collection. It returns rows in database order with the original statement and
SQL; false prepare/execute remains error, while 0E0 and empty rows are successful.
No sorting, deduplication, normalization, caching or permission policy is added.

[Chaninfo](../Mediabot/ChannelCommands.pm) retains nonempty-value filtering,
+flag presentation, case-insensitive AntiFlood substring matching, diagnostics,
finish, notices and final audit. A successful read finishes before the flags
notice; a failed prepare/execute logs without a new finish attempt. Exceptions
retain their identity. Failed registration still prevents flags reads; failed
flags processing prevents downstream flood reads as before. Raw rows are gathered
before formatting; ordinary DBI hash rows preserve the observable command trace.

[The existing fixture](../t/lib/MB1244Chaninfo.pm) now has 50 scenarios and 479
assertions, passing on the old and new command. Complete operation traces match.
Added cases cover prepare/execute/fetch/finish exceptions, false finish, throwing
notice/logger callbacks, empty 0E0 results, undefined/empty flags, duplicates,
zero strings and historical substring matching. The six-file targeted lane
passes 1,087 assertions locally; the full host suite remains required before
commit/push. No new historical case file or runtime configuration is introduced.

Next: checkpoint the completed bounded chaninfo split and inspect its remaining
module dependencies before selecting another phase B/C boundary. Avoid further
fragmentation of presentation code merely to move lines. Keep authentication
cache contracts and generic-worker final-exit coordination as separate open
work; broader phases B/C/D are not declared complete.


## MB1247 — User-resolution contract checkpoint

Base `7326eb8151caf0cdfa2f6a06be2c689f569be8e9` is committed MB1246. All tracked
files match the supplied 2026-11-12 13:04:22 snapshot. This delivery changes only
CHANGELOG and architecture documentation; it does not change authentication.
No absent host test transcript or acceptance total is reconstructed from Git.

### Chaninfo boundary now established

[ChannelCommands::userChannelInfo_ctx](../Mediabot/ChannelCommands.pm) orchestrates
[Registration](../Mediabot/Channel/Registration.pm),
[Flags](../Mediabot/Channel/Flags.pm) and
[FloodRules](../Mediabot/Channel/FloodRules.pm). Those readers do not import
Helpers or command presentation. The command still imports Helpers, DynamicTemplate
and TextBudget for its wider responsibilities; the split does not make the entire
ChannelCommands module independently loadable or remove all bidirectional edges.

Keep context/target selection, Master-only key/mode/autojoin disclosure, defaults,
flag filtering, AntiFlood substring matching, notices, diagnostics, finish and
audit in the command. Preserve different error/cleanup orders between the three
queries. No further decomposition of its short presentation blocks is selected.
The existing [actual-command fixture](../t/lib/MB1244Chaninfo.pm) remains the
regression owner for this bounded split.

### Next bounded step: characterize user resolution before extraction

[Helpers::get_user_from_message](../Mediabot/Helpers.pm) combines hostmask parsing,
a five-second cache, lazy Auth creation, a grouped user/hostmask SELECT, matching,
User construction, level loading, autologin and session synchronization.
[Context::user](../Mediabot/Context.pm) separately memoizes both success and absence
for one Context object. [Auth](../Mediabot/Auth.pm) owns credential verification,
hostmask matching and session invalidation. These are distinct authorities.

The first increment must execute the actual Helpers function with controlled
clock, DB, Auth/User and bot callbacks, not reconstruct its body into a fake
package. Extend [case 194](../t/cases/194_get_user_from_message_no_password_select.t)
or its shared fixture. Retain
[session lifecycle](../t/cases/591_mb372_auth_session_lifecycle.t) and
[nick rekey](../t/scenarios/mb1335_lifecycle/596_mb377_auth_nick_session_rekey.pl) integration coverage.

Required characterization matrix:

- Missing message, missing prefix, exact fullmask cache keys and case variants;
  the existing cache uses the full prefix, not a nick-only or canonicalized key.
- Positive cache hit below five seconds; expiry at exactly five seconds; no
  Helpers negative cache for an unmatched user. Context absence memoization must
  not be confused with global absence caching.
- Preserve current wall-clock subtraction and timestamp captured before lookup;
  test rollback explicitly before proposing a separate clock-policy change.
- Keep lazy Auth initialization with bot/metrics and reuse of an existing Auth.
  No password/hash column enters the lookup or resulting identity data.
- Exact GROUP_CONCAT ordering, user-id ordering, LEFT JOIN and projection;
  hostmask matching first, Undernet cloak fallback only after a mask miss,
  strictly greater score replacement and first-row tie behavior.
- Snapshot the selected row; preserve prepare/execute/fetch/finish failure order,
  false DBI results and 0E0 truth. Preserve diagnostic and exception identity;
  do not silently add cleanup or turn read failures into cached absence.
- User construction, load_level, pre-auto snapshot, optional maybe_autologin,
  post-auto snapshot, _ensure_logged_in_state, post-ensure snapshot, cache
  publication, matched diagnostic and return snapshot remain ordered. Check
  each callback failure and whether cache publication has already happened.
- clear_user_cache(fullmask) removes both object and timestamp for that key;
  clear_user_cache() clears both maps. Auth logout invalidation and nick rekey
  must still clear the appropriate old aliases without affecting other sessions.

Only after these traces exist should the next implementation select a bounded
SQL boundary. Prefer leaving per-row matching interleaved with fetch unless
characterization justifies changing that order. Retain Helpers entry points and
bot method compatibility; do not move authorization into a generic cache class,
merge Context/Helpers caches, or relocate the full function merely to shrink a file.

MB1247 requires documentation references/symbol checks and guarded patch/commit
checks only. The next runtime increment requires native targeted cases and one
full host suite before commit. Broader phases B/C/D remain open; generic-worker
final-exit coordination remains separate from identity resolution.


## MB1248 — Native user-resolution characterization

Base `ad256b888251b0449d3f30c566e46a5654be261f` is committed MB1247. R1 was stopped
by its base guard before application because it expected MB1246. R2 is rebased
onto MB1247 and preserves the committed checkpoint. Source code and test changes
are identical to R1; no runtime module is modified. The guarded commit.sh still
matches the supplied 2026-11-12 13:33:37 snapshot. No newer snapshot was supplied.

[Case 194](../t/cases/194_get_user_from_message_no_password_select.t) retains its
credential-projection checks and runs [a native probe](../t/lib/MB1248UserResolution.pl)
through [ColdProbeBatch](../t/lib/ColdProbeBatch.pm) with one child and a 30-second
bound. The child loads actual Helpers, Context and Auth; it does not reconstruct
function bodies. Clock, DB and User callbacks are controlled only in the child,
so shared-runner DBI state, symbol tables and time remain untouched.

The 86 assertions cover successful call order, Auth bot/metrics initialization,
no-password SQL projection and ordering, 0E0, five-second expiry, current rollback
behavior, exact fullmask keys, scoped/global clearing, unmatched lookup versus
Context absence caching, score/tie selection, Undernet cloak boundaries, statement
and callback exceptions, false DB results/finish and actual Auth invalidation.
Existing cases 591/596 retain native session lifecycle and nick-rekey coverage.
Three local mutations (TTL boundary, tie selection and timestamp clearing) are
rejected by the probe. The targeted three-file runner passes 80 assertions,
including probe status checks; the child separately passes 86 assertions. These
are different counts, not a claim of 166 runner assertions.

This is a first characterization slice, not completion of the entire MB1247
matrix. Next add callback log/publication failure checks, missing/undefined prefix
cases with rows, optional autologin absence, slow lookup start-time behavior and
selected-row snapshot checks before choosing an extraction. Retain Context positive
memoization and session alias boundaries in that next review. Keep runtime code
unchanged until the remaining characterization justifies a bounded SQL boundary.

The package runs targeted tests and one full host suite before commit/push to
verify the new child probe integrates with the shared runner. Full host acceptance
is pending; schema, configuration, services and production authentication remain
unchanged. Broader phases B/C/D remain open.


## MB1249 — User-cache publication contracts

Base `fb0b53f97a79c40149b26e733a39fb09cd8db06d` is committed MB1248. All tracked files
match the supplied 2026-11-12 13:54:16 snapshot; commit.sh is guarded against it.
No unprovided host acceptance totals are inferred. Production modules are unchanged.

[The existing child probe](../t/lib/MB1248UserResolution.pl) now passes 132
assertions. Added checks cover initial/cache/SQL/absence/matched logger exceptions,
object and timestamp publication, optional autologin absence, undefined/empty
prefixes with candidate rows, clock advancement during lookup, a reused cursor
row, Context positive memoization and real Auth invalidation scopes.

Observed contracts that the extraction must retain:

- Initial/cache-hit logging can throw before lookup or return. A matched diagnostic
  runs after object and timestamp publication: its failure does not undo the cache.
- A slow lookup stores the timestamp captured before SQL and callbacks. It can be
  expired on its next access. No clock-policy improvement is bundled here.
- Copying the winning row prevents a later fetch from replacing its fields.
- An already-resolved Context retains its user after global cache clearing; new
  Contexts can resolve afresh. This is not a process-wide negative/positive cache.
- Known-session invalidation clears that fullmask while preserving another user.
  Missing hostmask clears Helpers maps but still removes only the requested aliases.

The existing targeted lane (194/591/596) passes 80 runner assertions; the isolated
probe separately passes 132 assertions. Mutations removing the winning-row copy
or replacing lookup-start time with completion time are detected. The test still
runs in a bounded fresh interpreter, leaving runner time and DBI state untouched.
The package requires one full host suite before commit to check integration.

Next implementation: isolate only the user/hostmask SELECT preparation and execute
behind a domain-owned cursor-opening function. Keep the exact projection, grouping,
ordering, no-argument execute and original statement identity. Preserve false/error
and 0E0 behavior and leave fetch/matching interleaved in Helpers. Do not eagerly
materialize all users or move cache/session/authorization into the data reader.
Keep Helpers entry points and their call order; update case 194's SQL projection
check to inspect the new owner while retaining native behavior coverage. Compare
full observable traces before/after and run the native plus session/rekey lane,
then one complete host suite. Broader phases B/C/D remain open.


## MB1250 — User candidate cursor owner

Base `41abc50b9a45b5edef62c23663d5c59aa93fab20` is committed MB1249 and matches all
tracked files of the supplied 2026-11-12 14:04:09 snapshot. commit.sh is guarded
against that snapshot. Missing host acceptance totals are not inferred.

[User::Lookup::open_candidates](../Mediabot/User/Lookup.pm) now owns only the exact
user/hostmask SELECT, prepare and no-argument execute. It returns explicit success
and the original statement, including the false-execute statement. It neither
fetches nor finishes, imports no bot/DBI/Auth dependencies, and preserves 0E0 and
exception propagation. Helpers loads it lazily after existing Auth initialization.

[Helpers::get_user_from_message](../Mediabot/Helpers.pm) keeps the interleaved
fetch/matching loop, winning-row snapshot, failure diagnostics, finish and all
User/autologin/session/cache callbacks. SQL bytes, projection, grouping and
ordering are unchanged; no password enters the candidate projection. Context
memoization and Auth invalidation are unaffected.

[Case 194](../t/cases/194_get_user_from_message_no_password_select.t) checks the
SQL projection at its new owner and retains credential separation and actual
resolution coverage. [The child probe](../t/lib/MB1248UserResolution.pl) has an
optional trace output argument for release comparisons; normal test execution
writes no file. All 132 assertions pass before and after, and complete collected
operation/log traces are byte-identical. The targeted 194/591/596 lane passes 82
runner assertions. Cold loading confirms no Helpers/Auth/User/DBI dependency.
The delivery requires one full host suite before commit/push; acceptance is pending.

Next: review the remaining Helpers identity-resolution responsibilities against
these preserved contracts, then choose a single explicit boundary (matching or
cache policy) only if it reduces coupling without hiding authorization. Do not
merge Context/Helpers caching or generalize SQL readers mechanically. Changes to
clock rollback, failure cleanup or diagnostic exceptions require separate behavior
changes and regression cases. Broader phases B/C/D remain open.


## MB1251 — Streaming user candidate selection

Base `6092b04022ca215eba0de304a613e7b5c6fe0b3b` is committed MB1250 and matches all
tracked files in the supplied 2026-11-12 14:15:00 snapshot. commit.sh is guarded
against that snapshot. No missing host acceptance totals are inferred.

[User::Candidate::select_best](../Mediabot/User/Candidate.pm) owns the streaming
candidate scan, strict score ranking, first-row tie rule, selected-row copy and
existing Undernet cloak fallback. It accepts the original cursor, fullmask, parsed
host and a matcher callback. It neither opens nor finishes the statement and
imports no Helpers/Auth/User/DBI module. No sorting or eager row collection occurs.

[Helpers](../Mediabot/Helpers.pm) provides a callback that resolves the current
Auth object for every row, preserving the previous dynamic lookup. Auth still
owns mask comparison. Helpers retains prefix parsing, SQL failure diagnostics,
finish, User creation, level loading, autologin, session synchronization, logs
and cache publication. Candidate selection does not authenticate a session.
The original SQL owner [Lookup](../Mediabot/User/Lookup.pm) is unchanged.

[The native probe](../t/lib/MB1248UserResolution.pl) additionally exercises actual
Auth matching for exact-versus-wildcard priority, equal masks, valid cloak and
spoofed cloak suffix. Its Auth constructor fixture now retains supplied dependencies
so the real matcher sees a DB handle. Each case verifies fetch/match interleaving.
All 144 assertions pass before and after; complete collected operation/log traces
are byte-identical. The targeted lane passes 82 assertions; cold loading confirms
component independence. Full host acceptance remains required before commit/push.

Next: checkpoint the identity-resolution split and review whether remaining
Helpers orchestration has a cohesive owner before making another extraction.
Do not split cache reads/writes into tiny wrappers or merge Context and Helpers
caches. Authentication policy changes, clock rollback and cleanup improvements
remain separate work. Broader phases B/C/D remain open.


## MB1252 — Close the chapter with explicit exit criteria

Base `32ed060b720549dbd1d6aaeab262af5e4ca62cae` is committed MB1251 and matches all tracked files of the
supplied 2026-11-12 14:40:18 snapshot. MB1248 R2 through MB1251 are committed;
missing host acceptance transcripts are not inferred from that fact. This
checkpoint changes documentation only, not authentication or shutdown behavior.

### Freeze the structural scope

| Area | Delivered boundary | Chapter decision |
| --- | --- | --- |
| A / Partyline | Plugin administration has its own component and compatibility entry points. | Bounded goal delivered; no further command splitting required here. |
| B / Helpers | Output policy, VERSION responsibilities and user lookup/selection have explicit owners. | Stop extracting. Helpers retains cohesive resolution orchestration and compatibility adapters. |
| C / domain storage | Channel rules, badwords, chaninfo readers and user candidate SQL have bounded owners. | Pilots delivered; do not convert every query mechanically. |
| D / resources | Connection output retirement, nicklist timers, achievement/archive collection, plugin jobs and DB timer ownership have focused contracts. | Resolve generic-worker final-exit coordination, then close the bounded inventory with explicit exclusions. |
| E / PluginManager | Persistence and diagnostics are separate; lifecycle and security stay with the manager. | Bounded goal delivered; no universal manager rewrite. |

[Lookup](../Mediabot/User/Lookup.pm) opens the candidate cursor;
[Candidate](../Mediabot/User/Candidate.pm) selects through an injected matcher;
[Auth](../Mediabot/Auth.pm) owns mask comparison and session policy.
[Helpers](../Mediabot/Helpers.pm) retains finish, User creation, callbacks and cache
publication. Moving that whole sequence again would mainly relocate its coupling.
Keep the native probe and exact operation order. Context absence memoization and
Helpers positive TTL remain distinct. Cache eviction, rollback handling and
failure cleanup are possible behavior changes, not prerequisites for this split.

### Two remaining milestones, not an open-ended extraction queue

1. **Generic-worker exit decision.** Review [AsyncWorker](../Mediabot/AsyncWorker.pm)
   and [clean_and_exit](../Mediabot/Mediabot.pm) together. Reproduce final exit in
   a disposable process with a running child, a stopping child, and a logically
   finalized child whose physical exit is not yet confirmed. Record which owner
   reaps each child and whether it can outlive the parent. Inspect callers before
   choosing callback suppression or delivery. Never treat active_workers as a
   complete physical-child registry: it excludes finalized workers. cancel is
   asynchronous and alone cannot prove bounded collection at final exit.
   Produce a decision with evidence: either existing behavior satisfies the
   documented exit contract, or implement the smallest required ownership and
   bounded-collection fix. If a broader redesign is needed, record the risk and
   an explicit scoped follow-up; do not silently declare it solved. Reconnect
   and rehash must retain their separate semantics.
2. **Chapter acceptance checkpoint.** Record the tested base, implemented boundaries,
   final-exit decision, outstanding limitations and any host failures. For each
   runtime fix run targeted/native coverage and one full host suite before its
   commit. Reuse that successful result for the closing docs; do not run a second
   full suite solely to edit a status table. If the last successful host result
   is unavailable, obtain a recorded full baseline before claiming acceptance.
   Mark the bounded chapter closed only after the decision and acceptance record
   are explicit; “every module is clean” is not an exit criterion.

Planning target: one focused decision/work item, then one closing checkpoint.
A reproduced defect may require a separately reviewed correction; this is not a
promise of exactly two commits. A correction must serve the exit criteria above,
not add another module family. No percentage-complete estimate is meaningful.

### Next chapter — operational reliability, then measured performance

| Priority | Deliverable | Evidence required before changing behavior |
| --- | --- | --- |
| 1 | A small health baseline for workers, output queues and failure categories using existing diagnostics/metrics where possible. | Identify what is already observable; distinguish timeout, oversized response, cancellation and transport failure; keep payloads and credentials out of diagnostics. |
| 2 | Predictable tests and actionable failures. | Reproduce a flaky or load-sensitive case, preserve its contract, use controlled clocks for pure timing logic and retain native process/loop coverage. Never hide failures with retries or globally larger timeouts. |
| 3 | One measured runtime bottleneck or user-visible reliability defect at a time. | Before/after timings or resource counts under comparable conditions, bounded regression cases, and no weakened authorization or output policy. |

Start with one baseline report and choose the first concrete defect from its
results. These priorities define direction, not three new universal frameworks.
Keep later feature work separately scoped and evaluate its user benefit before
resuming broad architecture work. Radio and YouTube remain regression-sensitive.

Deferred backlog: further Helpers/command decomposition, general SQL abstraction,
universal resource registry, cache-policy redesign, and the resource families
explicitly excluded from [the inventory](RUNTIME_RESOURCE_OWNERSHIP.md).
They do not block closure unless the final review demonstrates a concrete defect
within the agreed exit contract. No service, schema or configuration change is
part of this checkpoint.


## MB1253 — Generic-worker final-exit decision

Base `8117164d85d808675f0bcdec467515a00549d000` is committed MB1252 and matches all tracked files of the
2026-11-12 15:37:11 snapshot. This delivery records a reproduced lifecycle gap
and the bounded correction required to close phase D. It changes no runtime code.

The release probe uses the real [AsyncWorker](../Mediabot/AsyncWorker.pm), native
IO::Async timers, fork/pipe and a Linux subreaper observer. A disposable parent
starts a child which acknowledges readiness and ignores TERM. No HTTP, IRC,
configuration or bot service is accessed. The observer kills and collects its
own process group even if an assertion fails.

| Scenario | Observed result |
| --- | --- |
| Active worker; parent exits without generic-worker orchestration | Child remains running and is adopted by the test observer. |
| cancel accepted; parent exits before another loop iteration | TERM-resistant child remains running; the armed escalation timers cannot run in the departed parent. |
| Process-watcher notification deliberately withheld; native cancellation backstop completes | on_done runs once and active_workers is empty while child_done is false. The observer subsequently collects the SIGKILL-terminated child. |

The third case injects delayed watcher notification through an IO::Async::Loop::Poll
subclass. It does not show a live child resisting SIGKILL or claim a naturally
occurring watcher fault. The first two cases demonstrate process-exit semantics,
not calls to clean_and_exit. Source review separately confirms that
[clean_and_exit](../Mediabot/Mediabot.pm) explicitly handles archive/achievement
workers but does not coordinate generic AsyncWorker children. Service-manager
cgroup cleanup can provide an additional deployment boundary; it does not supply
an application-level collection contract or make cancel synchronous.

Caller review matters: [AI::Client](../Mediabot/AI/Client.pm) propagates completion
to caller code, while [TikTok](../Mediabot/External/TikTok.pm) completion changes
pending/cache state and invokes recipients. Driving the loop or invoking arbitrary
completion callbacks during final teardown could publish output or start more work.
This sample is sufficient to reject a blanket cancel-and-run-the-loop approach;
it is not an exhaustive audit of every worker consumer.

### Decision and next correction

Implement an explicit final-exit operation in AsyncWorker and wire it into
clean_and_exit before database/logger teardown. Its contract must include:

- Track physical child ownership separately from the weak active-task registry;
  retain finalized-but-unconfirmed children until their accepted watcher observes
  exit or bounded final collection confirms it. Never signal a reused/non-owned PID.
- Revoke generic result/progress delivery and new submissions for the terminating
  owner/loop before cleanup. Normal completion and operator cancellation keep
  their existing contracts; reconnect and rehash do not invoke final shutdown.
- Detach owned streams/timers, check child ownership before TERM/KILL, and share a
  bounded collection budget across children. Do not run arbitrary event-loop
  callbacks or use unbounded waitpid. Keep uncertain records and report failure.
- Handle watcher/setup failures, already reaped children, delayed watcher callbacks,
  repeated shutdown and attempts to submit work from cleanup callbacks. Preserve
  different loops/process owners and exact registration identity.
- Validate native clean_and_exit integration and successful ordinary async calls,
  then one full host suite. The release probe here is evidence for the decision,
  not regression acceptance for that future implementation.

This is the final runtime work item in the frozen chapter. If its tests expose
another defect necessary for this contract, report it explicitly. Do not expand
into a universal resource framework. After its successful host acceptance, publish
the chapter closing record and move to the operational baseline selected in MB1252.


## MB1254 — Final worker collection and chapter closure

Base `50e7632b02c38124a1426b2bff16e068ab3c2638` is committed MB1253 and matches all tracked files in the
supplied 2026-11-12 15:45:48 snapshot. No private configuration is packaged.

[AsyncWorker](../Mediabot/AsyncWorker.pm) now retains physical child ownership
separately from weak active-task observation. An accepted watcher removes that
ownership even after forced logical completion. Confirmed rejected-watch cleanup
also releases it. Normal callbacks and operator cancellation retain their contract.

shutdown_loop permanently refuses new work for that exact loop in its owning
process, revokes the entire owned batch before notifier cleanup, and suppresses
result/progress callbacks. It covers both logically pending work whose child was
already reaped and finalized work whose child remains unconfirmed. Collection uses
WNOHANG before signalling, TERM then KILL, and two shared polling windows with at
most twenty 5ms sleeps each, rather than a delay per child. These are polling sleep
budgets, not a hard wall-time guarantee for arbitrary overridden notifier methods.
Wait errors retain ownership and never authorize a signal; ECHILD confirms absence.
Notifier exceptions are reported separately from unconfirmed child counts.

[clean_and_exit](../Mediabot/Mediabot.pm) calls the operation before final saves,
QUIT and database teardown. It logs incomplete cleanup and continues established
final-save/PID/log cleanup. It never drives the event loop to finish unrelated
callbacks. Reconnect/rehash do not call this API; other loops and parent-owned
workers inherited by a fork remain outside the caller's authority.

[The native child probe](../t/lib/MB1254WorkerShutdown.pl), invoked from existing
[case 1251](../t/cases/1251_mb852_worker_termination_timers.t), exercises 58 assertions:
active/cancelled/forced children, withheld EOF, late callbacks, reentrant shutdown,
new-submission refusal, wait errors/retry, removal failure, setup faults, shutdown
during timer installation, independent loop/process ownership and normal results.
It loads the full native Mediabot module with unrelated subsystem dependencies
stubbed, then executes clean_and_exit in disposable children. It checks real
collection before DB teardown, failure diagnostics, saves and the exit status;
it is not a live-service integration test.

Local qualification: all 58 native assertions pass; the available eight-case
runner lane passes 552 assertions. Broader local checks encountered missing
DateTime (case 1311) and IO::Socket::SSL (case 834); these are not passing checks.
The delivery keeps both cases mandatory on the host and requires one full suite
with --progress before the existing commit.sh owns VERSION and push. No full local
suite success is claimed. The host must also compile the actual main module with
its installed dependencies.

### Closure record and remaining limitations

| Gate | Disposition |
| --- | --- |
| A/B/C/E bounded decomposition goals | Delivered in the preceding committed increments; no further extraction required. |
| D final-exit decision | MB1253 evidence resolved the decision; MB1254 implements the selected correction. |
| Native regression and main exit-path checks | Pass locally with the dependency boundary described above. |
| Full installed-host acceptance and commit/push | Required by validate_commit.sh; pending at package preparation. Its successful transcript closes this chapter. |
| Next planned work after acceptance | Operational baseline, predictable tests, then one measured reliability/performance issue at a time. |

There is no promise that every module or resource has been audited. The explicit
resource exclusions remain in [the inventory](RUNTIME_RESOURCE_OWNERSHIP.md).
Physical removal errors leave revoked callbacks inert; this is not a universal
notifier-removal retry service. Unconfirmed children remain recorded and diagnosed.
The operation is final-exit-only and cannot reopen a retired loop. Physical records
start with workers launched by this implementation; it cannot reconstruct children
already lost by code loaded before it. No production service is restarted here.
No schema, configuration, radio or YouTube behavior is changed.

If host validation fails, correct that demonstrated failure before closure; do
not silently waive it or expand the roadmap. If it succeeds, retain the transcript
as acceptance evidence and move to the next chapter without an extra docs-only
release. The next chapter begins by inventorying existing diagnostics/metrics and
choosing one observed issue, not by building a new generic framework.


## MB1255 — Operational baseline and bounded worker failure diagnosis

Committed MB1254 is the source baseline; there is no additional architecture
migration in this delivery. The new operational inventory distinguishes existing
source capabilities from live measurements not yet supplied. It selects one
concrete gap: AI::Client discards the worker failure category at completion.

Log an allowlisted error/stage once at the claimed terminal boundary, preserving
the public worker_failed contract. No raw request, child detail or credential is
logged. Duplicate/reentrant callbacks, unavailable loggers and provider-level
failures have explicit regression coverage. The existing four-case client lane
passes 294 assertions locally; installed-host AI behavior/full acceptance remains
mandatory. See [the operational baseline](OPERATIONS_BASELINE.md) for limits and
measurement-based next steps. No additional extraction is planned for this chapter.

## MB1422 — Validate author-edited API v3 packages offline

The workshop can now load a selected local package through the same API v3
runtime as Mediabot. It supplies an isolated native command registry, event
bus and scheduler. The manifest defines the requested capabilities and the
author supplies any grants for the check. The plugin manager owns mounting and
unloading. The validator does not enable the package or exercise its handlers.

The scaffold now delegates manifest validation to `Plugin::ManifestV3` before
creating the package directory. This eliminates the discrepancy between the
generator's command-length bound and the runtime's. See the
[workshop](PLUGIN_WORKSHOP.md) for the create, edit, validate and activation path.
The existing witness check remains a separate way to exercise activation and
output behavior. Host acceptance is pending.

## MB1423 — Exercise external plugin scripts through the workshop

The authoring tool generates runnable Perl, Python and Tcl sidecars with an
editable manifest and test fixture. Fixture steps enter the actual command
registry or event bus. The existing script runner launches the interpreter and
the existing action runner delivers to a captured IRC transport and a temporary
plugin data directory. This exercises Unicode replies, manifest identity,
command collisions and state shared across steps in a test process.

The workshop uses the established sidecar API v2 contract for its external
language path. Native Perl packages retain their API v3 authoring commands.
Accepted on teuk.org with 214 targeted and 45,626 full-suite assertions.
Commit `37e44ffa207603e82dec6ced66f36f3ff5eb641f` was pushed to `origin/master`.

## MB1424 — Run Python and Tcl public commands through API v3

The API v3 workshop creates and validates packages in Perl, Python and Tcl.
Python and Tcl packages mount public commands in the native registry and use
the same per-channel activation modes, command levels and typed configuration
as Perl packages. A bounded subprocess exchanges one request and response over
the existing JSON protocol. The core validates the full action list before
delivering replies and notices under the explicitly granted capabilities.

The subprocess runtime is asynchronous. Policy changes cancel pending work
for the affected channel, and disable, unload and shutdown retire delivery.
Events, scheduled jobs and core service calls for external API v3 packages
remain future increments. Commit `98cf0734d77745d14086938db1864d44bbb2dcdf`
was pushed to `origin/master`. The Python package was generated and its
disabled command mounted and unloaded on teuk.org.

## MB1425 — Test an API v3 package's real command behavior offline

The workshop generates editable JSON command fixtures in all three languages.
Each step enters the native public command registry with a temporary channel
policy and typed settings. The harness waits for external scripts, verifies
whether the command ran, and compares the captured reply or notice destination
and text. Interpreter and capability errors fail even steps expecting silence.
Packs created before MB1425 can use the same runner with an explicit fixture.
Commit `99d76197517c5a9dba77555cecf769829fac2b61` was pushed to
`origin/master`. The four example command scenarios passed on teuk.org.

## MB1426 — Verify access decisions in offline API v3 command fixtures

The workshop can exercise stock role thresholds and identification through the
same registry and authorization helper used by public plugin commands.
Each scenario can supply a synthetic caller and require an explicit denial.
The in-memory denial metric and invocation ledger distinguish denied access
from both silent observe execution and an inactive channel policy. Fixtures
cover alias dispatch and reset the synthetic caller between steps.
Commit `659b2d82a07235e9f22e856a1c98c1e07f4d9a9e` was pushed to
`origin/master`. The seven access scenarios passed on teuk.org.

## MB1427 — Verify channel events in offline API v3 fixtures

One fixture can alternate public commands and versioned channel events in
the same plugin instance. An event uses the normal bus subscription, scoped
configuration and deferred queue. The workshop checks completion and failures
even when the event should emit nothing. A native Perl example records joins
per channel, then checks the recorded state and exercises scoped word replies
under on, observe and off. This increment covers channel-scoped events
declared by native packages. Commit `734992815f9a788af10388fefb02ce9c49895dce`
was pushed to `origin/master`; the full suite and all 13 example steps
passed on teuk.org.

## MB1428 — Verify periodic API v3 jobs in offline fixtures

Job steps dispatch the real scheduler tick of a declared periodic job.
An isolated timer loop prevents automatic ticks during other fixture steps.
Each step replaces the package's in-memory channel policies and checks dispatch
counts, hook failures and ordered output. A mixed fixture extends the native
channel observer example with typed per-channel job settings and the on,
observe and off modes. Commit `435335ac10a09d8890e9bef90792ba27a97bfc91`
was pushed to `origin/master` and matches the subsequent teuk.org snapshot.

## MB1429 — Verify plugin storage in offline API v3 fixtures

Workshop scenes get fresh file-backed storage per run through the ordinary
plugin repositories. Steps may request exact read-only assertions of revision
and values in the package-wide document and any selected channel document.
The example exercises Unicode, channel isolation, RFC1459 channel equivalence
and suppression of writes in observe and off. Commit
`20669b334bdfc852fdc033f30d2fce209bd6f521` was pushed to `origin/master`
and matches the subsequent teuk.org snapshot.

## MB1430 — Verify simulated API v3 plugin restarts in offline fixtures

A restart step uses the native runtime state file to save the enabled flag,
capability grants and channel policies before unload. The normal restore
path remounts the package. The workshop compares the restored state with the
saved state, then can assert persistent plugin data and exercise the new
command, event and job registrations. The example also checks that its
transient observer state and job sequence restart. Commit
`56b52e94aa4f208885f38fee6cc88596a584a6df` was pushed to `origin/master` and
matches the subsequent teuk.org snapshot.

## MB1431 — Exercise API v3 plugin enable and disable steps offline

The workshop uses PluginManager to disable and enable a loaded package
inside one fixture. Subsequent steps assert that a disabled package cannot
dispatch commands, queue channel events or tick periodic jobs. The Perl
observer example verifies in-memory state, storage and job sequence after
reactivation. A Python command fixture also checks that a simulated restart
restores a disabled package and that its command runs again after reactivation.
Commit `31bd67984f324eb406862cc5f60123eed7c68266` was pushed to
`origin/master` and matches the subsequent teuk.org snapshot.

## MB1432 — Verify expected API v3 failures in offline fixtures

An explicit assertion can match one new failure from the runtime ledger for
a command, event or periodic job. It checks the resource, channel and a literal
fragment of the diagnostic. The fixture still checks successful job deliveries
on other channels and compares replies and storage. The observer example
keeps a stored note through an invalid command, then verifies a successful
write to that same channel. Commit `41de77bb522da254f9a2493bc164d70eed9df3c8`
was pushed to `origin/master`.

## MB1433 — Ship runnable API v3 examples in all three languages

Three example packages show the areas covered by the existing contracts.
The native Perl counter uses channel-scoped storage and revision checks.
The Python estimator uses a typed per-channel integer. The Tcl help desk
command returns a caller-targeted notice through its explicit capability.
Their workshop fixtures verify stored state across restart, typed inputs
and output behavior in on, observe and off. Commit
`29db8108e9033f787204ab6f71e78d5e33b22e9a` was pushed to `origin/master`
and matches the subsequent teuk.org snapshot.

## MB1434 — Preserve the policy generation of the first API v3 word lookup

Word-event invocations capture the channel policy generation when queued.
The dictionary callback uses that same generation on the first lookup,
including when the channel policy was restored at startup. Policy edits
advance the generation for that channel, while reset removes its entry.
The native callback fixture verifies first replies and isolates the affected
channel when a policy changes while words are queued. Commit
`76c417482d50f52518ec1060090a911806b1e012` matches the subsequent teuk.org
snapshot.

## MB1435 — Save API v3 channel policy before notifying the package

Persistent policy changes and resets serialize the candidate configuration
before changing the live policy. A failed write preserves the previous
policy generation and leaves in-flight dictionary work active. A successful
write goes through the usual hook and cancellation path. The native callback
fixture exercises both outcomes for setting and resetting a policy.
Target-host acceptance is pending.

## MB1477 — First API v3 tutorial and shared example contract

The channel link exercise uses one command and one workshop fixture across
native Perl, Python and Tcl. The fixture checks typed channel settings,
public replies, private notices, and observe and off behavior through the
ordinary registry. The existing workshop test case runs all three published
variants in the offline suite.

The English and French tutorials and example catalogue cover the path from an
offline edit to a supervised development-channel trial. The Wiki mirrors the
tutorials and retains both versions of the API v2 scripting path.
Teuk acceptance passed 225 targeted and 46,344 full-suite assertions. Repository
commit `2d829d075f00a66282cd3a3e37b02896806f92cc` and Wiki commit
`bcdfc5ad67ad69a9bfef57a0175588bbe7947743` were published and verified.

## MB1478 — Observe external script admission

The script process owner reports whether it admitted a Python or Tcl command,
or refused it because the package, the bot-wide pool or shutdown blocked it.
The manager counts refusals separately from handler completions and failures.
The process limits and channel policies stay the same.

The lifecycle test drives Python and Tcl through the command registry. It fills
the four bot slots, verifies the fifth package's rejection and retries after a
slot becomes available. The [operator guide](PLUGIN_OPERATIONS_V3.md#why-did-a-script-command-stay-silent)
shows how to inspect these outcomes. Target-host acceptance is pending.

## MB1479 — Restore CI coverage of the Tcl tutorial

The GitHub Actions offline job failed on the published Tcl package after
MB1477 and again after MB1478. The same workshop test fails locally when
`tclsh` is available but Tcllib is absent. The job installs Tcl and Tcllib
and checks both JSON modules before the complete suite.

GitHub Actions CI #892 and Debian 13 #791 both passed on
`5a478c206c270fd60660e4f6e5527743169eaed6`.

## MB1480 — Pilot external JOIN handlers

Python and Tcl API v3 packages can subscribe to `irc.channel.join` version 1
for joined public channels (`#channel`). The existing EventBus and deferred
queue feed the same process pool that runs external commands. The plugin
receives the joining nick and typed channel settings, and the core fixes the
destinations of replies and notices. A membership change or reconnection
invalidates delayed output.

The shared [welcome example](../plugins/examples-v3/join-notice/) exercises
channel settings, observe mode and lifecycle for both interpreters. The
lifecycle regression covers shared admission, stale membership and
cancellation on disable. Commit `e13488cdce6e2d2687400852afda37ef60336d90`
is published on `master`. GitHub Actions CI #893 and Debian 13 #792 passed
on that commit.

## MB1481 — Generate a Python or Tcl JOIN plugin

The API v3 workshop can create a default-off welcome package with the
`join` template. The generator takes the handler and scenario from the
published JOIN examples so the same fixture checks generated and published
packages. The generated package carries its own copy and can be edited
independently. The workshop validates the requested event mount and runs
the generated scenario without a separately supplied fixture. Commit
`7cd893711940c465b7a555e51ebe8cb3ab250ea5` is published on `master`.
GitHub Actions CI #894 and Debian 13 #793 passed on that commit.

## MB1482 — Add user PART to external channel events

Python and Tcl can subscribe to `irc.channel.part` version 1 through the
same bounded queue and interpreter pool as JOIN. A PART is scoped to the
observed channel membership and the departing nick. The external payload
keeps the fixed membership fields. The bot's own PART ends that membership,
and replies from earlier invocations lose their delivery context.

The [departure watcher example](../plugins/examples-v3/part-watch/) tests
per-channel settings, observe and off policies, and a self-PART with both
interpreters. The runtime case also checks shared admission and stale
output after a rejoin. Commit `02868210ad817deb16654e6180098426d8caae6d`
is published on `master`. GitHub Actions CI #895 and Debian 13 #794 passed
on that commit.

## MB1483 — Add TOPIC to external channel events

Python and Tcl can subscribe to `irc.channel.topic` version 1. This is the
first external API v3 channel event with a dedicated text field. The script
gets the catalogue's bounded topic and the existing scoped context. An
empty string represents a clear. IRC ingress checks the transport before
publishing, and the reply remains bound to its channel membership.

The [topic watcher](../plugins/examples-v3/topic-watch/) checks configured
text on two channels in both interpreters. Tests cover a clear, a missing
field, sanitization, length bounds and events from a retired connection.
Commit `abac55b202d6fb3b2312d4f6861711620a58a77f` is published on
`master`. GitHub Actions CI #896 and Debian 13 #795 both passed.

## MB1484 — Add KICK to external channel events

The event catalogue now owns the allowlist and the extra fields delivered
to Python and Tcl. `irc.channel.kick` version 1 adds `kicked` alongside
the actor's `nick`. The plugin receives a bounded event tied to the
originating channel membership. The reason remains in the core, and
KICKs involving Mediabot are skipped.

The [KICK watcher](../plugins/examples-v3/kick-watch/) tests distinct actor
and target roles, channels, modes and the bot's own involvement in both
interpreters. The runtime test checks malformed targets, fixed NOTICE
routing and the refusal of moderation output. Commit
`a4a276606c3d95bea73789929509b7ed111dadf4` is published on `master`.
GitHub Actions CI #897 and Debian 13 #796 both passed.

## MB1485 — Generate packages for all four external channel events

The workshop now creates Python and Tcl packages for JOIN, PART, TOPIC and
KICK. Each template uses the published example's handler, manifest and
scenario. The generator reads the manifest's capabilities to write the
workshop and Partyline commands. `--list-templates` exposes the resource,
languages and grants for each option alongside the command template.

The workshop test creates and executes the Python and Tcl variants with
their own fixtures. It also checks the generated grants and the catalogue.
Commit `82f401e330bf2dbd705446c5a29f17a4a7111e8e` is published on
`master`. GitHub Actions CI #898 and Debian 13 #797 both passed.

## MB1486 — Bind queued external events to the policy revision

The manager captures the plugin's channel policy revision when an external
event enters the queue. It checks that revision before interpreter
admission and before each IRC action. The existing per-channel revision
also serves native dictionary invocations. Changing one channel policy
leaves events from other channels eligible.

Tests cover an observe-to-on transition, settings edits, reset and
recreation, a failed persistence attempt and an edit during a multi-action
response. Commit `5298147ebe26c04161d05d5db04d331d9db16811` is published on
`master`. GitHub Actions CI #899 and Debian 13 #798 both passed.

## MB1487 — Bind external command replies to their origin

The command dispatcher captures the same transport, channel membership
and policy revision used by external channel events. Each action checks
those values before delivery. The workshop simulates joined channels for
script commands as well as events. The membership tracker accepts public
channel names of up to 128 characters, matching the policy limit.

The runtime regression covers a replaced IRC transport, a part and rejoin
on the same transport, and an edit while processing a multi-action
response. It also checks a fresh invocation under the new state.
Commit `cacb4f851228105bfd61d1a99f14cbda6bfd30c6` is published on
`master`. GitHub Actions CI #900 and Debian 13 #799 both passed.

## MB1488 — Free queue slots when a channel policy changes

A successful policy edit or reset immediately removes older external
events for that plugin and channel. Events from other channels keep their
position and can enter the queue before the next drain. Policy-driven
removal leaves the backpressure counter unchanged. The revision is still
checked before interpreter admission and before each IRC action.

Tests cover a saturated queue and a policy change during a drain.
Commit `1ebdc019131fe4efa5f487a0fc01d389bb59a1ff` is published on
`master`. GitHub Actions CI #901 and Debian 13 #800 both passed.

## MB1489 — Replay event batches in the plugin workshop

The workshop applies channel policies and publishes events in fixture
order before driving the normal event loop. Each batch checks successful
handlers, queue drops, interpreter admission refusals for busy packages
and captured IRC replies. This lets authors exercise timing between
channels using the production event bus and queue in an offline process.

The [shared TOPIC scenario](../plugins/examples-v3/topic-watch/event-batch.test.json)
checks that a policy edit discards old work on one channel and preserves
a second channel's pending event. The next batch uses the new settings
and checks the one-interpreter limit. A test fills all 32 queue slots.
Commit `5439e0877a28927f11929d103fd05c44133cdf53` is published on
`master`. GitHub Actions CI #902 and Debian 13 #801 both passed.

## MB1490 — Rehearse channel departures and disconnects offline

The workshop's external event batches can mark a channel as left or
simulate a disconnect across all joined channels. They update the same
membership tracker used by IRC delivery checks. A subsequent channel
event simulates a fresh join when needed. The event loop remains idle
until the batch is ready to drain.

The [TOPIC example](../plugins/examples-v3/topic-watch/event-batch.test.json)
checks that a departure preserves work on another channel, a rejoin
admits fresh work on the original channel and a disconnect invalidates
work across channels. The same fixture runs in Python and Tcl.
Commit `16b60b1a50e5b600147a0bdff7db653a2d843446` is published on
`master`. GitHub Actions CI #903 and Debian 13 #802 both passed.

## MB1491 — Exercise delivery after an external event has started

The workshop's `start_event` action requires one queued event and an idle
interpreter slot. It drives the normal event queue until dispatch and
verifies that the interpreter is active. The next fixture action runs
before the workshop reads the interpreter's output.

The [TOPIC example](../plugins/examples-v3/topic-watch/event-batch.test.json)
checks that a disconnect suppresses the delayed reply, a policy change
on a second channel leaves the active reply eligible, and an edit on
the originating channel cancels the handler. A fresh event uses the
updated settings.
Commit `c96e418c43136cb3149f9352c528d64e477d4913` is published on
`master`. GitHub Actions CI #904 and Debian 13 #803 both passed.

## MB1492 — Rehearse public commands inside event batches

A `command` action uses the ordinary registry and caller context under
the current channel policy. It leaves the loop under the batch's control.
Public commands and events share the completion and interpreter admission
checks in the fixture. The existing standalone command step still sets
its own policy.

The Python lifecycle fixture starts an event, refuses a competing command
on the same channel, checks suppression after a command's disconnect and
verifies fresh delivery after reconnect. The native Perl fixture reads
plugin state before a queued event and again after the batch drains.
Commit `de0cdb45536d9e3ee12a82b36e6b29f9b49bbc85` is published on
`master`. GitHub Actions CI #905 and Debian 13 #804 both passed.

## MB1493 — Assert admission on individual batch commands

A batch command can assert `accepted`, `denied` or `package_busy` before
the loop advances. The workshop uses the registered command's permission
counter, the package admission counter and the immediate execution state.
The batch still checks terminal completions and IRC replies.

The lifecycle case tries an alias with two roles while an event holds
the interpreter. It checks an access denial for one caller and a busy
refusal for the authorized caller. Replacing the busy expectation with
an access denial fails at that action. The native Perl fixture checks
`accepted` for an inline handler.
Commit `9e29396c547f3cdec739e5e86525d63643bf8003` is published on
`master`. GitHub Actions CI #906 and Debian 13 #805 both passed.

## MB1494 — Assert queue admission on individual batch events

An event action can assert `queued`, `dropped` or `ignored` at publication.
The workshop checks the queue and drop counters before the next action.
The batch still checks completion, interpreter refusals and captured
IRC replies after it drains.

The saturation fixture checks the 33rd event's drop, an ignored event
on an inactive channel and a new admission after policy invalidation.
Changing only the 33rd event's expectation fails at that action. The
TOPIC fixture checks queued and ignored events in Python and Tcl, and the
native fixture checks admission before a Perl handler runs.
Commit `3b6fe138eef10bd05484522ee6e9703b7832d445` is published on
`master`. GitHub Actions CI #907 and Debian 13 #806 both passed.

## MB1495 — Drain pending work before the next batch action

The workshop accepts a `drain` action that uses the same event queue
and interpreter waits as batch completion. Replies and counters remain
cumulative. The next action uses the same channel policies and state.

The Python lifecycle fixture observes a busy refusal, drains the event
and retries a command in the same batch. The shared TOPIC fixture checks
ordered replies on two channels in Python and Tcl. The native Perl
fixture reads plugin state before and after the inline drain.
Commit `e2efc7ee729abea54a3c723de3a64b659b31078a` is published on
`master`. GitHub Actions CI #908 and Debian 13 #807 both passed.

## MB1496 — Assert intermediate workshop batch results

A `checkpoint` checks selected cumulative counts and IRC replies at its
position. It keeps the event loop idle. Final assertions use the same
counts after the batch drains.

The TOPIC example checks silence before `drain` and the first ordered
reply immediately afterward, with the same fixture in Python and Tcl.
The saturation fixture verifies that an incorrect intermediate drop
count fails even with the correct final total. The native Perl fixture
checks the state after a drain inside its batch.
Target-host acceptance is pending.

## MB1501 — Show observed plugin execution in Partyline

The Tcl lunar plugin reproduced the same error when the manager from
before MB1480 called the current adapter. A restart of the development
instance restored replies. Partyline now reports the execution state
separately from configured readiness, shows an allowlisted failure reason
and compares the boot release with the installed release. The adapter
identifies that older call signature before starting an interpreter.

Offline checks exercise the Luna package's configuration, failure and
recovery reports and real script-process failure categories.
Target-host acceptance of the diagnostics is pending.

## MB1502 — Walk through the first deployment of the lunar plugin

The [English](LUNE_TCL_TUTORIAL.md) and [French](LUNE_TCL_TUTORIAL_FR.md)
walkthroughs follow the Tcl package from JSON input to a supervised IRC
trial. They replay a usage notice, exercise the offline workshop and use a
fixed date to verify the USNO fallback. The README, workshop, example
catalogue and Wiki tutorials link to this exercise.

## MB1503 — Pilot managed HTTPS input for external commands

Public Tcl and Python commands can declare one fixed HTTPS URL with the
`http.fetch` capability. The existing HTTP service fetches before the
interpreter starts. The core checks the original policy, transport and
channel membership again at completion and supplies a bounded result in
`data.http`. Packages using the original input contract still receive
the same envelope.

The [fixed-date USNO sample](../plugins/examples-v3/lune-http/) shares
one offline scenario between the two languages. Tests exercise grants,
the body cap, observe/off, and revocation when disabling, editing policy
or rejoining. The HTTPS probe on the development host confirmed a live
HTTP 200 and a cache hit for both interpreters on the GitHub text endpoint.

## MB1504 — Make managed HTTPS a reusable workshop exercise

The [Tcl and Python probes](../plugins/examples-v3/http-check/) expose
distinct commands and run both success and failure cases in the workshop.
The bilingual [English](SCRIPT_HTTPS_TUTORIAL.md) and
[French](SCRIPT_HTTPS_TUTORIAL_FR.md) walkthroughs follow the manifest,
the command input and the resulting IRC action.

The lunar demo now reads a small sample published with the repository
and includes the HTTP status when using a local reference. The operational
Lune plugin keeps the live calendar workflow and gains an offline
`--status` for the cache and bundled coverage. The workshop checks the
JSON path offline. The live sample URL needs the published repository
file before it can return the sample to an IRC instance.

The operator verified both `lune` and `lune_http_demo` from the
development IRC channel, including HTTP 200 on the published sample.

## MB1505 — Generate and inspect HTTPS workshop packages

The `https` template generates a default-off Tcl or Python package with a
manifest, handler, offline fixture and README. It reuses the working
transport examples and gives the generated command its own name.
`--inspect` shares manifest and entrypoint checks with package loading.
It reports the declared resources without starting the bot or executing
the handler. The [English](SCRIPT_DEVELOPER_TOOLKIT.md) and
[French](SCRIPT_DEVELOPER_TOOLKIT_FR.md) developer guides explain when to
inspect, mount, test and activate a package.

## MB1506 — Rehearse a command before asserting its reply

The workshop's `--try` runs one public API v3 command with the same offline
registry, authorization and replies as the existing fixture runner. A
short argument form is enough for the first invocation. A JSON command
request can add channel configuration, an authenticated caller or a
managed HTTPS response. The output distinguishes execution, access denial
and disabled channel policy and includes a step ready to review and reuse
in a test. The developer toolkit and Workshop show the path in both
languages.

## MB1507 — Record a workshop rehearsal and replay it as a test

The workshop accepts one channel event in a JSON `--request`. It reuses
event schema validation, policy and queue dispatch from the fixture runner.
The `--record` option writes the captured command or event as a one-step
fixture, publishing it only after the JSON is complete and leaving any
existing destination intact. The developer toolkit and the bilingual
Workshop walk through a simulated JOIN, a reviewed IRC notice and a
`--test` run on the saved file.

## MB1508 — Locate and replay a step in a stateful workshop fixture

`--list-steps` shows the original step numbers, their declared resources
and the size of event batches without mounting a package. `--test --through`
replays from step 1 with the same assertions up to a nominated step.
The restart exercise verifies storage carried across a simulated restart
and reproduces a later reply mismatch at the original step number. The
English and French Workshop guides use the same fixture.

## MB1509 — Keep an offline workshop report for later diagnosis

`--test --report FILE` writes a versioned JSON result with the selected
range and attempted steps. It keeps both sides of the IRC reply assertions
and records the diagnostic on failure. A failed test remains a failing
process after its report has been saved. The bilingual Workshop guide
shows how to keep the report in CI.

## MB1510 — Start from a verified plugin template

The Workshop can run the generated fixture immediately after creation.
It supplies the scaffold's declared grants to the ordinary offline
runtime. Authors can change the handler, inspect its reply with `--try`
and replay the fixture with `--test`. The English and French tutorials
walk through this exercise in each of Perl, Python and Tcl.

## MB1512 — Add a complete exercise for script authors

The `icebreaker` template starts with a working public command, private
help and a default topic per channel. All three languages share the same
offline scenario. The bilingual lab uses a failing test to add a topic,
then verifies channel settings and records a second regression before
an optional development IRC trial.

## MB1513 — Turn a conversation into a regression test

`--chat` keeps one API v3 package mounted in the offline Workshop while
authors change the current channel, caller and policy. Command dispatch
and reply capture use the same path as `--try`. A recording replays the
invocations in order, including stateful steps and intentional silence.

## MB1514 — Guide the whole first-plugin workflow

`--start` creates a working package outside the bot's plugins directory
by default, checks the starter's fixture and opens a recorded rehearsal.
It leaves the author with editable files and the next commands.
`--ready` checks the current package and an optional additional fixture
before printing the copy and Partyline steps for a development channel.
The French and English Icebreaker labs follow this workflow.

## MB1515 — Hand off a verified plugin bundle

`--pack` stages the files selected for delivery, replays the main
scenario and any chosen extra scenario, then archives the tested bytes.
`--unpack` validates the archive inventory, checksums and manifest
before importing into a new workspace for review. The handoff preserves
the chosen tests and grants for a fresh `--ready` run by the recipient.

## MB1516 — Qualify the received archive directly

`--check-bundle` verifies the archive and replays its fixtures in a
disposable workspace. Packing and checking share the same staging and
replay logic. An optional JSON report binds the result to the archive
SHA-256 and identifies failed fixture steps with expected and captured
replies, for developers and CI jobs.

## MB1517 — Teach each runtime through its own workshop

The Perl workshop follows a per-channel state change and simulated
restart. Python traces typed settings through a calculation. Tcl
adds a command argument and checks private NOTICE delivery. The
shared guide follows the package layout, manifest, invocation, JSON
actions and fixture assertions. The README and Wiki link all four guides
in English and French.

## MB1518 — Complete the plugin author onboarding pass

The common starting guide shows how to keep a local workspace, add a command
alias and write a fixture for public delivery and observe mode. It links the
language labs, package contract and next projects from both language editions.
The offline path uses the existing Workshop commands from scaffolding through
fixture replay and development plan generation.

## MB1519 — Start qualification for stable 3.9

The [acceptance plan](RELEASE_ACCEPTANCE_3.9.md) covers the release gates for
Mediabot as a whole. The Debian job now pairs both shapes of a 3.9 candidate
with the released 3.7 schema and exercises forward migration, RSS state
preservation, logical restore and reapplication. The upgrade workflow on an
installed instance, IRC and web operations, and 3.9 publication remain distinct
checks.

## MB1520 — Pin stable source updates to the approved tag and commit

The updater can stage an annotated version tag from the configured origin,
report its commit, and require the same commit before switching. A stable Git
installation requires this explicit target. The updater serializes installs
and restores the previous tree if activation cannot move the staged tree into
place. Real local Git tests cover defaults, refuses, preserved files and rollback.
The installed-instance restart and database restore remain separate release checks.

## MB1521 — Prepare stable 3.9 publication

The GitHub workflow for the annotated 3.9 tag reuses the publisher validated
for 3.7. It checks both exact-commit CI runs before creating a draft and
verifies all six assets before making the release public. The English and
French release body directs readers to the installation and upgrade guides.
The [3.9 acceptance plan](RELEASE_ACCEPTANCE_3.9.md) records the remaining gate
on the final release commit.

## MB1534 — Share the built-in help catalogue

The 3.10dev architecture sequence starts with a single owner for built-in help
rows and their parser. IRC keeps its compatibility entry point and the inventory
still checks the public and private handler registries. Verify inventory parity
and command help on the target host before closing this milestone.
Next milestones cover Perl/web channel diagnostics, reminder claims, and a
conditional review of delayed IRC delivery.

## MB1535 — Verify the channel diagnostic publication contract

MB1534 reached master at 49dcdfd5. Step two shares memory flag examples between
the Perl producer tests and the web reader tests. The examples cover channel
scope, missing catalogue rows, older publications and additional fields.
The two implementations can deploy independently and the web reader retains its
explicit allowlist. With one producer and one reader, these examples suffice
without a runtime manifest. Target-host qualification precedes the reminder
storage and claim milestone.

## MB1536 — Isolate reminder candidate reads and claims

MB1535 reached master at 1dd23d04. The reminder repository owns the bounded
read and the pending-to-claimed update. CommunityState selects up to three due
rows from the oldest twenty and decides which channel receives the reply.
A failed read discards the batch. A concurrent snooze changes the message
snapshot, and a cancellation changes delivered to 2. Either prevents the old
snapshot from claiming the row.

An explicit output refusal conditionally releases the matching claim. An
exception after submission leaves it claimed because the transport outcome is
uncertain. Accepted recurring reminders retain the existing follow-up state
check before scheduling the next occurrence. The SQL schema is unchanged.
Target-host acceptance covers interrupted reads, competing connections, snooze,
JOIN wiring, public messages, refused output and recurrence.

## MB1537 — Follow a deferred news reply to its final channel write

MB1536 reached master at 2e86377e. Step four traced actualites from the public
handler through CommandAsync, the paced news queue, the sender and AntiFlood.
The worker and news queues already checked the submitting channel generation,
but a flood-blocked reply could outlive that check and reach a rejoined channel.

CommandAsync now passes its original binding to the sender for replayed PRIVMSG
and ACTION intents. AntiFlood retains it with the response deadline across
chunks and retries, and checks it before replay. Ordinary output keeps its
existing queue policy. A current bulletin and a newer message retain their
order. A PART/JOIN or same-object disconnect/reconnect discards the obsolete
bulletin while the newer message reaches the channel.

The focused probe reproduced both stale deliveries before the change. The
target-host gate includes worker completion, paced news and sender integration,
followed by fast and full validation. This is the last planned architecture
milestone for this sequence.

## MB1538 — Observe channel publication failures independently

The four previous milestones are integrated at 464ce7c3. The development
instance announced MB1537, connected to IRC and logged seven self-JOIN events.
A reminder addressed to its sender was refused as designed. Delivery between
two users remains eligible for observation during ordinary use.

An offline two-channel publisher run exposed a shared failure flag: a healthy
peer reset it on every rotation, and consecutive failures on different
channels could suppress a new incident. The publisher now tracks a failure
streak per configured channel (at most eight). A successful write rearms only
that channel. Notices retain the existing generic wording. The regression case
uses temporary publication files and needs no IRC session.

## MB1539 — Surface known gaps in plugin coverage

The bounded publisher can omit packages from a fresh observation. The web
report now uses the coverage flag from the channel projection to label that
observation as partial, including when its table is empty. The regression
test exercises the public HTML renderer with and without visible rows.

## MB1540 — Contain reminder claim errors at the repository boundary

The repository returns ownership after a confirmed update and a generic
diagnostic for an unknown result. Cleanup cannot erase a confirmed claim.
The two-connection delivery case covers a rejected middle row with DBI
RaiseError enabled and exceptions during cleanup after successful updates.

## MB1541 — Limit post-send reads to recurring reminders

One-time reminders finish when output accepts them. Only an identified daily
or weekly occurrence needs a database read before rescheduling. The mixed
batch test counts that lookup across both deliveries, including when the
recurrence query fails.

## MB1542 — Make the pending reminder window deterministic

The repository orders candidates by creation time and then ID before applying
the 20-row limit. The delivery case exercises a timestamp tie larger than the
window and an older reminder with a higher ID, through both entry points.

## MB1543 — Report plugin inventory coverage at the source

The collector includes unexamined packages when determining the inventory
state. Partyline and new v3 publications share this result. A fully collected
inventory stays observed when Partyline displays only the first five rows.

## MB1544 — Correct the age shown in reminder delivery

Delivery computes its approximate age from local noon on the creation date.
Before that reference time it now displays the timestamp alone. The delivery
case checks the complete IRC reply for a reminder created and sent the same morning.

## MB1545 — Complete the reminder claim and release boundary

The repository now owns the conditional update that restores a refused reminder
to pending. Delivery retains responsibility for interpreting the transport result.
An exception with an uncertain send outcome keeps the claim. The existing
two-connection case exercises cancellation and edits during release.

## MB1546 — Isolate the recurrence state read

The repository reads the original occurrence after output accepts a recurring
reminder. Delivery uses the result to decide whether to schedule another
occurrence or log an unavailable state. The mixed-batch test covers both
schedules, query failures, cancellation, deletion and the following reminder.

## MB1547 — Move reminder insertion into the repository

Creation and the daily and weekly recurrence paths now call the same repository
operation to store a pending reminder. The command still owns the schedule,
stored tags and IRC response. The two-connection integration case covers all
three callers when an insert fails or the database reports zero rows.

## MB1548 — Isolate the sender quota read

The repository returns the confirmed pending count across channels or undef on
a read failure. The command owns the ten-reminder limit and caller notices.
The existing remind/tell integration scenario checks the limit and DBI failures.

## MB1549 — Share the two short reminder lists

The repository selects the first ten pending rows by ID for the caller as
recipient or sender. Commands select channel or private scope and render the
notices. The separate remindlist command retains its chronological listing.

## MB1550 — Route the detailed reminder list through the repository

The full sender list uses creation time and then ID. It shares scope, fetch
and cleanup handling with the short lists while retaining its full row count
and IRC formatting for deadlines, recurrence and urgency.

## MB1551 — Isolate reminder cancellation

The repository updates pending rows owned by the sender and returns the
confirmed count or undef. The command validates unsigned IDs, selects bulk
cancellation explicitly, and audits only confirmed changes. The native
remind/tell cases cover repeated cancellation and DBI failures.

## MB1552 — Match the snooze confirmation to the saved delay

The IRC command preserves second precision in its success notice. The native
snooze fixture checks both the exact notice and the stored deadline across
the module and its two facades.

## MB1557 — Channel-aware help for migrated public commands

Direct command help consults the same API v3 policy and eligibility checks as
dispatch. An authoritative plugin supplies its manifest description. Off,
observe and disabled packages retain native help. The Morse integration case
follows help and actual command output across two channels and after rollback.
Target-host acceptance is pending.

## MB1560 — Resume partial command cleanup by registration

After an alias conflict, plugin command cleanup still attempts independent
registrations. Only failed removals or restorations remain in the plugin's
mounted command list. A retry can recover a newly available alias without
reclaiming a native command retired between attempts. The Playful lifecycle
case exercises two simultaneous conflicts and successive unloads. CI
acceptance is pending.

## MB1561 — Make incomplete plugin unloads visible in Partyline

An incomplete API v3 unload appears as `limited (cleanup_pending)` in doctor
and as a limited package in overviewv3. Doctor lists commands and jobs still
held by the manager and gives the unload command for retry. These lists
describe remaining work. Jobs can still be waiting for command cleanup before
their own removal starts. CI acceptance is pending.

## MB1562 — Keep reload intent across interrupted removal

PluginManager owns API v3 reload, including grants, typed channel policies
and activation. When teardown pauses, doctor offers the original operation.
Retrying reload in the same process restores the intended enabled state, and
an explicit persistent disable while waiting takes precedence. A successful
replacement is persisted with its final activation. CI acceptance is pending.

## MB1563 — Preserve the boot record during plugin replacement

Reload detaches the old instance in memory. The successful path publishes
the replacement once it has loaded with its intended activation. If the
process exits between detach and attach, the previous boot configuration
remains available to startup. A reported load failure that leaves the slot
empty persists that removal. The boot-state case exercises both outcomes.
CI acceptance is pending.

## MB1564 — Isolate a pending reload from unrelated saves

The shared boot ledger records the accepted activation of a package awaiting
reload, even while the live instance is disabled for cleanup. An explicit
persistent disable updates that intent only if the save succeeds. The boot
case loads another package and restores both before the operator retries.
CI acceptance is pending.

## MB1565 — Expose the outcome of the last API v3 restore

PluginManager keeps one in-memory summary of the last completed restore.
Partyline reads the summary independently of package discovery and current
plugin state. The snapshot contains only status and validated package names.
CI acceptance is pending.

## MB1566 — Retain package intent after partial startup

Persistent writes merge live packages with validated records from failed
restores. A successful write replaces a recovered package's saved record.
An explicit persistent unload can forget an unavailable package. CI acceptance
is pending.

## MB1567 — Recover one failed startup package from Partyline

Owner-only retryv3 reuses the startup loader with the selected package's
retained settings. Success consumes its pending record. Other packages and
the historical boot report keep their current state. CI acceptance is pending.

## MB1569 — Preserve a rejected plugin boot ledger

After a document-level read or validation failure the manager refuses to
publish a snapshot over the rejected ledger. A subsequent valid restore
or confirmed missing ledger clears the write block. Package-level failures
continue through the existing partial-restore path. CI acceptance is pending.

## MB1570 — Reject persistent lifecycle changes before invoking plugin code

A manager that has already rejected the boot ledger now checks that state
before persistent load, activation, deactivation, reload or removal. This
avoids running lifecycle hooks or replacing a live instance for a request
whose save is already known to fail. The final write gate still handles
direct saves. CI acceptance is pending.

## MB1571 — Recover a repaired boot ledger from Partyline

Owner-only recoverv3 reuses the boot restoration path after ledger rejection.
The repaired document must validate and its package names must be free before
the manager lifts the write block. Unrelated running instances remain available.
CI acceptance is pending.

## MB1572 — Retain matching live packages during ledger recovery

Recovery compares existing API v3 instances with validated boot records before
loading any missing package. Matching instances retain their identity and are
reported separately. Conflicts and pending cleanup still prevent recovery.
CI acceptance is pending.

## MB1573 — Follow deferred bulletins across IRC connection replacement

Case 1306 now replays a second news result while AntiFlood is still blocking
the channel and the bot has switched IRC objects. After repeated drains the
old transport must have received nothing and the new transport exactly one
copy of its own bulletin. This exercises parent replay and final delivery
together. CI acceptance is pending.

## MB1574 — Reclaim obsolete news lines before rejecting a fresh bulletin

When a complete incoming bulletin would overflow the parent pacing queue,
admission discards expired lines and lines whose channel generation has
retired before checking capacity again. Live lines keep their order and
existing timer. Case 1181 covers a channel rejoin with another channel
waiting, and expiry before an overdue timer fires. CI acceptance is pending.

## MB1575 — Honor immediate-only ACTION delivery

A channel ACTION with no_defer now returns zero when AntiFlood blocks it or
earlier output is waiting. Case 1538 checks both refusal paths, subsequent
drains and the wire frame when immediate delivery succeeds.

## MB1576 — Collect transport write receipts for ACTION frames

The ACTION sender now uses the shared IRC write helper. A caller requesting
write_futures collects one transport result per emitted CTCP frame, in order.
Case 1538 covers a split ACTION and an immediate-only refusal.

## MB1577 — Report ACTION acceptance independently of observer callbacks

The immediate ACTION path returns success after writing the frames, including
for private targets and when an optional pressure observer fails. Missing
targets and empty filtered payloads return false. Case 1538 checks the
sender result against the writes recorded by the transport fixture.

## MB1578 — Reject empty NoColors output before AntiFlood admission

Channel PRIVMSG and ACTION senders discard a payload emptied by NoColors
before charging output budgets, queuing a reply or recording channel history.
Case 1538 checks both senders with one available credit and with that credit
already spent. A visible zero survives formatting removal.

## MB1579 — Verify ACTION framing at the transport boundary

Case 549 invokes the actual sender and records each PRIVMSG write. It checks
the destination, CTCP framing, byte ceiling, per-frame UTF-8 validity and the
reassembled payload for accented, emoji and short messages. This replaces
the source-pattern assertion invalidated by the MB1576 write helper.

## MB1580 — Share NoColors formatting removal across channel senders

Channel messages, ACTION frames and deferred source checks share the same
formatting removal. Case 1538 covers italic, underline, reverse, monospace,
strikethrough and hexadecimal colours, including a policy change while
a split reply waits in the AntiFlood queue.

## MB1581 — Keep IRC colour parameters on one physical line

The shared line splitter moves a decimal or hexadecimal colour sequence
to the next line if the byte boundary falls inside its parameters.
Case 1538 checks every interior cut in a foreground/background pair and
changes NoColors while a long PRIVMSG or ACTION waits in AntiFlood.

## MB1582 — Check live AntiFlood backlog for immediate-only replies

DeferredOutput owns the backlog check used by PRIVMSG and ACTION. Before
refusing an immediate-only write it prunes the queue using the same expiry
and delivery-context rules as a drain. Live queued lines keep priority and
the usual channel and connection budgets still apply. Case 1538 exercises
the exact deadline, a later drain and an active connection silence.

## MB1583 — Resume an unarmed AntiFlood backlog on overflow

When a timer setup fails during a drain, a later response too large for the
remaining capacity now gives the existing queue another chance to schedule
delivery. The incoming response is still refused. Case 1538 checks repeated
refusals, timer ownership and the order of the thirty previously admitted lines.

## MB1584 — Refuse an enqueue interrupted by queue retirement

After expiry diagnostics, DeferredOutput rechecks that the destination still
owns the queue before appending a response. Case 1538 retires the registry
inside the expiry callback, with and without a successor, and checks the
sender result, pending output, timer requests and successor delivery.

## MB1585 — Refuse an immediate send when expiry retires its queue

If expiry callbacks retire the queue during immediate-only admission, the
interrupted PRIVMSG or ACTION is refused before a transport write. Case 1538
replaces the IRC connection during expiry, checks both transports and the
receipt list, then sends a fresh request on the replacement connection.

## MB1586 — Bind a physical IRC write batch to one transport

PRIVMSG, ACTION and NOTICE retain the transport at the start of their write
loop. If it changes before another frame, the write helper raises a transport
error so a partial batch cannot report successful completion. Case 1538
replaces IRC after the first frame and checks both transports, receipts
and the next independent send.

## MB1587 — Capture the transport before preparing immediate writes

PRIVMSG, ACTION and NOTICE capture the IRC object at sender entry. The common
write guard now also detects replacement by a preparation callback before the
first frame. Case 1538 exercises both sides of that first write and verifies
the receipts and subsequent independent delivery.

## MB1588 — Bind deferred admission to the sender's transport

A blocked PRIVMSG or ACTION rechecks the transport captured at sender entry
before handing the line to AntiFlood. Case 1538 replaces IRC inside admission
and checks refusal, absence of successor queue state and independent delivery
of a subsequent deferred reply.

## MB1589 — Count outgoing IRC lines after transport submission

PRIVMSG and NOTICE increment their outgoing counters after the transport
call returns. Case 1538 checks the counts when replacement interrupts a
batch before its first frame and after its first successful submission.
These counters measure local submission, not remote delivery.

## MB1590 — Preserve the sender of a submitted channel NOTICE

Channel NOTICE history takes its nick from the sending transport before
each write and records the row after submission. Case 1538 clears the old
identity and disconnects or replaces the transport during the final write,
then checks the receipt and the history row.

## MB1591 — Reject directory destinations for lunar cache files

The lunar plugin checks its destination before the final Tcl rename so a
directory cannot silently collect temporary calendars. The shared writer
reports failure to explicit refresh, while live lookup can still use the
validated response in memory. Case 1545 covers the destination and recovery.

## MB1592 — Honor lunar retry markers only when they are files

A directory at the retry-marker path no longer imposes a cooldown. Lookup
and explicit refresh share file-only marker cleanup. Case 1545 checks that
the directory survives a successful fetch and that an expired regular
marker is cleared when the provider recovers.

## MB1593 — Show the remaining lunar retry delay offline

The lunar plugin status command reports the remaining seconds of an active
automatic provider cooldown. Lookup and status use the same marker and clock
calculation. Cached and bundled phase availability still determines the
status exit code.

## MB1594 — Qualify full-moon availability offline

The lunar plugin accepts --status full to check whether the cache or bundled
calendar contains an upcoming full moon. Its exit code follows the requested
phase, including when only a last quarter remains. The ordinary status command
retains its any-phase check.

## MB1695 — Preview catalogue and channel membership

AppleMusicFallback, MixCloud and Reddit use the current database connection
for both operations. An authorized explicit activation can register a missing
catalogue entry. If registration fails, the command stops before changing
channel membership. Preview admission and delivery only read membership,
without caching it. An unavailable or incomplete result keeps the preview off.
Child process cleanup and policy epochs remain unchanged.
