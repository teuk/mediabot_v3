# MariaDB connection review • MB1767

## MB2251 • Check availability outside the IRC loop

Before entering the main loop, the bot enables a single outstanding
recovery probe per primary DB owner. A missing handle or failed ping
starts an isolated session through AsyncWorker. The first caller and
other callers during the probe receive unavailable. Commands are never
queued for replay. The child closes its session and returns only a
readiness signal. Its deadline is CONNECT_TIMEOUT plus one second.

A failed probe, timeout or worker refusal delays demand retries by five
seconds and advances the periodic backoff. Only a current positive result
can start a primary reconnect. The DB gauges stay down until the parent
has initialized its own session. Reconnect counters track parent attempts.
The initial ping and the final parent connection can still block. A second
outage during that connection is subject to MB2250. Startup and standalone
DB owners retain synchronous recovery.

## MB2250 • Slow reconnect failures across events

When a primary reconnect fails after at least one second, the same DB
owner returns unavailable for five seconds after completion while it has
no handle. Requests during this interval do not extend it or increment
reconnect counters. A new handle is always checked. Independent workers
and the adaptive timer keep their existing schedules.

A simulated five-second failure followed by two immediate messages now
costs one wait instead of three. The first call can still block. Recovery
may be detected up to five seconds later under continuous demand.

## MB2163 • Failed reconnects during PRIVMSG dispatch

A failed foreground reconnect leaves the owner without a handle. Further
synchronous hooks in that PRIVMSG return unavailable without repeating the
same connection attempt. Only real attempts increment the reconnect counter.
A nested message has its own scope. If it restores a handle, the outer
message validates that handle normally. The scope ends on return or exception.

After a fast failure the next foreground call can reconnect immediately. Periodic
probe delays, isolated workers and healthy pings are unchanged. This limits
repeated waits within one message. MB2250 covers slow failures
across messages.

## MB1933 • Recovery after failed session initialization

The [Debian probe](../t/lib/MB1814WriteRecovery.pl) runs on the disposable
upgrade database. It routes DBI connections through the fixture socket,
keeping the primary Mediabot::DB reconnect routine and connection attributes.
A peer terminates the test session. On the first replacement the probe
substitutes an invalid time zone for the final SET and requires MariaDB
error 1298. The rejected connection must be closed and never published.

The next periodic check must defer, while a foreground lookup must reconnect
immediately. The probe checks the new session ID, UTC, utf8mb4 client,
collation, bot and Auth handle references, and reuse on the next ping.
Both availability gauges must go down and recover. The reconnect counters
must record exactly one failure and one success. The success marker is
`MB1933_RECONNECT=OK`. This socket test does not measure TCP connection
latency, network timeouts or the behavior of deployed instances.

## MB1929 • Synchronous SQL on the IRC loop

Review date 2026-12-22, source `c25f88aa8e67307799f1c00b9b639bd0bc477acc`.
This review follows public PRIVMSG admission, JOIN handling and recurring
tasks. Individual command handlers, plugins and network latency are outside
the measurements. No live instance was sampled.

### Where the parent can still wait

| Path | Parent work | Priority |
| --- | --- | --- |
| Public PRIVMSG | [isIgnored](../Mediabot/Helpers.pm) runs before the incoming counter and conversation exclusions in [mediabot.pl](../mediabot.pl). Global and channel rules have separate 30 s caches. A failed global read returns an empty list and the channel read can still block. | First |
| JOIN | [userOnJoin](../Mediabot/UserCommands.pm) resolves the account, reads membership plus notice for a known user, then falls back to the notice query even on SQL failure. [ChannelBan](../Mediabot/ChannelBan.pm) also checks active bans synchronously before Fullop. | Second |
| Account resolution | [open_candidates](../Mediabot/User/Lookup.pm) groups users and masks. [select_best](../Mediabot/User/Candidate.pm) visits the ordered cursor. A positive hit has a 5 s cache. A confirmed guest result is reusable within the scoped message. | Size against live candidate counts |
| Reminders | [Dispatch](../Mediabot/Reminder/Dispatch.pm) reads in a worker. Conditional claims, releases and recurrence writes still run in the parent. A deferred release can itself wait on SQL. | Monitor refusals and lock failures |
| Hourly Auth expiry | [cleanup_stale_sessions](../Mediabot/Auth.pm) selects up to 100 pending IDs. The update and confirmation run synchronously. An unconfirmed batch remains pending. | Lower frequency |
| Connection health | [current_dbh](../Mediabot/Helpers.pm) can enter [ensure_connected](../Mediabot/DB.pm). A ping or reconnect can block independently of query time. | Measure separately |

Trace callback ownership before counting SQL in the scheduler. The normal
loop paths through [Retention](../Mediabot/Retention.pm) and
[ChannelReport](../Mediabot/ChannelReport.pm) execute purge and report SQL
in workers. [Channel refresh and ban expiry](../Mediabot/Mediabot.pm) also
use workers with the normal loop and database owner. The health report
reads the last handle state. Worker completion and IRC delivery still
require parent time.

### Offline observations

Two SQLite handles shared a disposable file. The reader used AutoCommit,
RaiseError and PrintError off, and a 100 ms busy timeout. A second handle
held BEGIN EXCLUSIVE across the locked samples. The logger was a no-op.
The helpers received an existing handle without a network connection owner.
Each row measures one isolated call. Do not add these medians together.

| Scenario | Samples | Median | Observation |
| --- | ---: | ---: | --- |
| Public ignore check, both caches cold, unlocked | 5 | 0.09 ms | Two prepares |
| Same check under lock | 5 | 202.10 ms | Two prepares per call, failed reads left caches cold |
| Both caches warm under lock | 3 | <0.01 ms | Zero prepares |
| Known JOIN under lock | 5 | 202.03 ms | Two prepares |
| Guest JOIN under lock | 3 | 101.05 ms | One prepare |
| Expired Auth session under lock | 3 | 101.12 ms | Pending revocation cleared after unlock in a separate sweep |

JOIN used a fixed account result to isolate membership and notice reads.
It excludes account resolution, ban enforcement and the rest of the event.
A synthetic channel ignore mask matched immediately after unlock but was
not applied during the failed read. A timeout does not establish an empty
rule set.

For a separate IO::Async check, arm a 10 ms timer from a callback, then
call isIgnored five times back to back in that callback. The timer fired
after 1,011 ms with cold caches and 10 prepares under lock, versus 13 ms
with warm caches and no prepares. This is a burst simulation, not five
observed IRC messages or a production PONG measurement.

For account scaling, substitute an ordered SQLite cursor with one
pre-aggregated mask per account for the MariaDB GROUP_CONCAT statement.
Use a nonmatching guest, a fresh message scope per sample, one warm-up and
seven timed runs. Median resolver time with literal hosts was 0.44 ms
for 100 rows, 4.59 ms for 1,000 and 21.78 ms for 5,000. With every tenth
mask using a wildcard host, 5,000 rows took 24.76 ms. These figures
include cursor iteration and matching, excluding MariaDB aggregation,
network time and successful login work.

### Next decisions

1. Prioritize the ignore filter. Compare a single scoped read for two cold
   caches with the existing mixed-cache paths. Preserve global precedence,
   private-message scope and explicit invalidation. Test a valid channel
   rule during a failed global read. Simply skipping channel checks can
   change moderation behavior. Define the failure policy before changing it.
2. Distinguish a confirmed missing membership from a failed JOIN read.
   Keep the guest notice and the legitimate fallback. Verify automodes,
   greetings and ban decisions separately.
3. Before changing account matching, compare rates of
   `mediabot_account_candidates_total` and
   `mediabot_account_lookup_duration_seconds_count` over the same interval.
   Review the latency histogram, lookup outcomes, PRIVMSG processing time
   and slow pings together. Ignore checks precede `mediabot_privmsg_in_total`.
4. Repeat contention and recovery in disposable MariaDB with an independent
   event-loop timer. Ordinary row locks need not block consistent reads.
   Separate metadata waits, writes and reconnects. SQLite timings establish
   control flow only. No production lock injection is needed.

## MB1892 • Deferred RSS delivery reads

One ordinary `rss_delivery` worker per eligible channel uses an isolated
handle, a one-second metadata lock timeout and a five-second worker limit.
It checks exclusion signatures, rotates through batches of up to 100 keys
in parent-supplied order for paced delivery, then checks the winning feed.
Only indexes and the enablement decision return over the pipe. There is
no synchronous fallback on launch refusal or SQL failure.

The parent rechecks IRC ownership, queue entries, pacing and concurrent
polls before reserving quota. Local exclusion edits, feed removal and
enablement changes invalidate pending decisions. Direct external SQL
changes after the last SELECT can still race with delivery. SQL acceptance
and IRC output are separate operations. Each successful local send still
uses the existing isolated receipt path. A stale copy can be prepared
again from a pending article. The worker adds a fork and connection
per eligible check, including legacy sends.

## MB1890 • Waiting RSS channels

After checking the current pacing mode, the delivery loop retains the
bounded candidate while the gap or daily quota prevents a send. This
avoids opening the parent repository, checking its connection and reading
exclusions during that wait. A mode change still drops old prepared output.

When the channel becomes eligible, delivery checks the current exclusion
signature, pending article and feed status before reserving quota. These
reads were synchronous until MB1892. Legacy delivery, discovery frequency, receipt
retries and the one-candidate-per-feed limit are unchanged.

## MB1888 • Deferred RSS poll errors

On a poll timeout or unrecorded failure, an ordinary rss_poll_error worker
uses a fresh connection with one-second row and metadata lock limits.
The parent keeps the feed ID, discovery clock and a bounded error code.
Driver details are excluded from the deferred write. A capacity refusal
reported as worker_busy by the poll still leaves its deadline untouched.

Each pending write retains one logical poll slot (four by default).
The next scheduler tick retries an unconfirmed write once, including a
refused launch. A second failure releases capacity and logs the loss of
confirmation. Pending work is in memory only. If all slots are held,
discovery waits while receipt and paced output handling remain available.
The 15-second scheduler interval is unchanged.

The conditional update requires the original last_poll_at, including NULL.
A committed attempt with a lost reply advances that clock, so a retry
cannot overwrite it. A zero-row result requires checking for a missing
or superseded row. An ignored update of a current row stays retryable.
The existing final pre-delivery SQL checks are outside this change.

## MB1883 • RandomQuote discovery completion

The discovery worker still runs the same MariaDB query every 30 seconds.
The parent used to decode and validate the entire JSON calendar once for
each eligible channel, even when every deadline was in the future.

For multi-channel results the parent now reads one snapshot after the
first membership check succeeds. It samples the clock for each channel
and skips only known future deadlines. A busy or invalid snapshot stops
that scan. The next completion reads a fresh calendar. A deadline moved
earlier externally after the snapshot may therefore wait until that scan.

A missing or due entry still takes the existing locked claim path, which
checks current state before writing. Cold initialization can cost one
additional read per batch. A single result uses claim directly. No lock
spans a worker launch. The two-attempt limit and delivery checks remain.

## MB1878 • Hostmask selection during a cold account lookup

The ordered account query and its complete cursor scan remain unchanged.
A later account can win on specificity. The first equal score still wins.
Auth builds IRC prefix variants once per account only if a mask survives
the existing ASCII host check. Candidate selection derives the Undernet
cloak once per scan and uses it only after that row fails mask matching.
No account evidence or prefix variants persist between lookups.

In a local SQLite comparison against MB1877, 5,000 synthetic accounts with
one literal host apiece took 46.60 to 36.75 ms for a guest and 46.88 to
36.52 ms for a first-row match (before to after, median of three series of
11 lookups). These are instrumented lookup times. They do not predict
MariaDB or whole-message latency, especially for wildcard-heavy lists.

## MB1877 • Uncertain achievement identity

A new live alias can follow guest matching only after a complete account
scan proves absence, including a confirmed miss reused in the same event.
An unavailable connection, failed statement or incomplete fetch must not
create a guest by accident. Profile, userhost and nickname reads also
require a successful finish before weaker evidence can be considered.

During the affected synchronous PRIVMSG, the bot suppresses nickname
fallback and message checks for that speaker and channel. Other speakers
and nested dispatches remain independent. The next observation can retry.
The skipped event is not replayed. Existing positive identity evidence,
legacy imports, authentication policy and cache lifetimes are unchanged.
This change does not make profile writes atomic or remove the synchronous
candidate scan.

The Debian probe shadows USER_HOSTMASK only on a disposable connection,
checks server error 1054 and requires exactly one profile after recovery.

## MB1875 • Connection checks within public channel policy

The first uncached lookup in an ordinary Hailo policy, Hailo context
observation or Wit/Quip admission calls the existing connection checker.
Only a successful read can supply the next lookup with a handle. Reuse
requires the same active AutoCommit handle still held by the database
owner. A failed query consumes the handle without renewing it. The next
uncached lookup checks the connection again. A connection lost mid-query
can still deny that switch for the current decision.

The scope is local to one synchronous decision. The ratio, forced Hailo
checks, independent commands and late Wit/Quip checks retain their own
connection handling. No timer, SQL cache lifetime or authorization cache
changes. Cache hits perform no extra pings.

The MB1872 scenario combines full Hailo policy, ratio and Wit/Quip.
With all six options present it issues 12 SELECTs and three DBI pings
when cold, zero of each when warm, and seven SELECTs and three pings
after membership and ratio refresh with catalogue IDs retained. Previously
the cold and refresh scenarios required 12 and seven pings respectively.
These are driver call counts for this sequence. A whole IRC message can
visit other handlers or skip decisions entirely.

## MB1874 • RSS receipts after IRC acceptance

The parent retains exclusion checks, candidate selection, feed status,
pacing reservations and immediate IRC output. An accepted announcement
claims a receipt keyed by feed ID and normalized article key. Up to 1,000
receipts including active work survive IRC retirement within this runtime.
When full, the parent holds the unsent candidate before spending quota.
An article observed again while pending can trigger a retry without a send.
A poll already running when confirmation arrives also ignores that key.

One ordinary `rss_ack` worker at a time opens a fresh AutoCommit connection
with one-second metadata and InnoDB lock waits and a four-second worker
timeout. Each worker handles one article. A matching reply releases the
receipt and starts the next. On refusal, failure or ambiguous completion,
the parent rotates the receipt to the tail and waits for another tick or
admission. SQL completion order can therefore differ from IRC send order.
Retries check for purged articles and use the repository's existing
idempotent confirmation when the original UPDATE may already have committed.
The per-channel unconfirmed count includes queued and running receipts.

Pending receipts are volatile. A crash or restart between IRC acceptance
and SQL commit can still cause a duplicate. This change does not guarantee
end-to-end delivery. Pre-send reads and poll error tracking can still
block the parent. There is no synchronous receipt fallback or schema change.

## MB1870 • Wit and Quip catalogue reads

When both IDs are unknown, public admission issues one statement with two
independent catalogue counts. A unique positive ID enters the existing
cache. An absent, duplicate or invalid ID stays retryable. If the statement
fails, both switches close for that observation. Once either ID is known,
the usual helpers handle each flag. Late delivery checks stay independent.

Case 940 traces one SELECT per observation with both names absent, three
on a cold channel with both names present, and zero on a warm channel.
These counts exclude language settings and other public handlers. This
saves one round trip when both IDs are unknown. SQL remains synchronous.
Global exclusions still return before admission. Wit-specific ignored
speakers still contribute to flood accounting on enabled channels.

## MB1869 • Hailo public context

Context admission rejects ignored speakers, commands and empty or invalid
payloads before looking up channel switches. Eligible lines check only
`Hailo`. An unavailable master still closes admission. The existing cache
and invalidation rules are unchanged.

With all four options in the catalogue and Hailo enabled, case 1027 traces
two SELECTs for cold context and zero additional SELECTs for warm context.
A subsequent full decision still needs six more cold reads for learning,
direct responses and chatter. These checks occur when that decision runs.
The saving depends on how often the full decision is skipped. Cache misses
can still block the IRC loop. These counts cover only the context observer
and its policy helper, excluding speaker verification and other handlers.

## MB1868 • Activity of established achievement aliases

For an exact alias with an unchanged display nickname, the live IRC path
returns the cached profile ID immediately. One ordinary `achievement_activity`
worker refreshes the alias and profile timestamps together on an isolated
MariaDB connection. The joined update checks the channel, alias, profile
ID and exact display spelling. It never writes a nickname, user ID, progress
or unlock. The parent checks the profile object and mapping again before
starting the one-hour throttle. A failed or unconfirmed observation remains
eligible on the next message.

Up to 128 distinct aliases share a volatile queue including the running
batch. A 100 ms timer groups up to 16 aliases per worker. Entries expire
after five seconds before execution. Lock waits are limited to one second
and the worker deadline is three seconds. Saturation, timeout or shutdown
can lose a timestamp refresh. A known unattempted suffix keeps its original
deadline. The queue never falls back to synchronous SQL on refusal.

New aliases, display changes, registration, merges, explicit transactions
and offline callers keep their previous synchronous behavior. Progress and
achievement checks continue through their own paths.

## MB1867 • RandomQuote channel discovery

The 30-second scheduler can start one ordinary `randomquote_discovery`
worker while connected and below the two-selection limit. This adds up to
two short-lived workers and isolated connections per minute, even without
a due quote. Discovery has a six-second deadline and a one-second MariaDB
metadata lock wait. More than 1,000 channels rejects the complete result.

The child captures joined generations from its fork-time view. The parent
checks the transport and current membership before claiming a schedule.
A failed, busy or stale discovery spends no ticket. The first observation
still waits a full interval and the last accepted quote ID still guides
rotation. Only the parent updates the schedule. The final channel option
check and explicit status commands still use the parent connection.

## MB1866 • Scheduled RSS discovery

Every eligible 15-second tick with a free poll slot can start one ordinary
`rss_discovery` worker, including when no feed is due. This costs up to four
extra forks and isolated MariaDB connections per minute. The worker has
a six-second deadline and a one-second metadata lock wait. It returns up to
20 due rows by default. Busy, failed and retired attempts never fall back to
a parent query or mark a feed failed. A later tick can try again.

The parent rechecks the IRC transport and available capacity before starting
up to four polls. A snapshot excludes feeds already polling at submission,
even if those polls finish before discovery returns. The new duration series
uses the fixed task label `rss_discovery`. Only actual feed polls consume
the reserved RSS slots. Output eligibility, pacing, error recording and SQL
acknowledgements can still use the parent connection.

## MB1865 • Optional Hailo catalogue lookups

A catalogue failure used to look like an older installation without
HailoLearn or HailoRespond. With Hailo active, this could allow learning
or reply generation even after a channel opted out. The existing ID lookup
now reports confirmed absence separately to Hailo. Only that result can
populate a legacy fallback. A failed refresh evicts the fallback for that
option. Positive IDs and the 120-second channel membership cache retain
their existing lifetimes. These reads still run synchronously on cache misses.

## MB1857 • Disabled Hailo channels

Channel policy returns four disabled flags when the master switch is off
or its lookup fails. Only an enabled channel needs the learning, reply
and chatter settings. Older catalogues still inherit the master setting
for missing HailoLearn and HailoRespond options.

After a responder miss, the public callback checks Hailo again through
the existing channel cache before reading the chatter ratio or opening
a brain. A settings command can invalidate the cache while the responder
worker is running. External edits still follow the existing 120-second
membership TTL. A failed master lookup creates no negative cache entry.

With cold caches, a non-excluded speaker, a disabled channel and a cached
responder miss, the local SQLite fixture recorded three pings and three
reads instead of ten of each. The remaining reads cover nick exclusion,
the master catalogue ID and channel membership. This fixture measures
the Hailo path only. Live MariaDB latency remains unmeasured.

## MB1856 • Hailo exclusions before channel reads

Public ingress still resolves the speaker once. An exclusion now stops
context observation before channel policy lookup. A winning responder
still runs. On a miss, the decision callback returns before mention,
chatter ratio or ambient learning checks. The outer IRC handler continues
with regular message processing. Eligible speakers retain the existing
policy checks and command filters.

In an isolated SQLite fixture with cold Hailo caches, Hailo disabled on
the channel and a cached responder miss, a database-excluded nick went
from ten pings and ten reads to one ping and one read. The remaining
query checks HAILO_EXCLUSION_NICK. The fixture covers identity, context
observation and responder fallback only. Other IRC work can still use SQL.
These counts do not measure live MariaDB latency.

## MB1853 • Channel output rule counters

Prometheus exports four unlabelled counters starting at zero for each
enabled exporter. On older builds the error, discard and immediate miss
series may be absent until their first event. Treat missing data separately
from a measured zero.

| Counter | Increment |
| --- | --- |
| `mediabot_output_rule_successes_total` | One complete policy accepted for a current channel, including background refresh and a confirmed empty word list |
| `mediabot_output_rule_errors_total` | One failed load for a current channel, even when a previous policy remains usable |
| `mediabot_output_rule_discards_total` | Number of messages refused or retired by the output rule gate |
| `mediabot_output_rule_immediate_misses_total` | Immediate-only send refused while loading rules |

One worker can load multiple channels. Cache hits, duplicate completions
and stale results do not count as successful loads. A successful load can
outlive a queued message and does not confirm delivery. For a load success
ratio, divide the increase in successes by the combined increase in successes
and errors over the same period. Leave idle periods undefined.

## MB1850 • Mask selection during candidate scans

The ordered account query and every row still participate in selection.
When both the IRC prefix and the stored mask end with a literal ASCII
`@host` (letters, digits, dot, underscore or hyphen), different hosts
rule out a match before glob compilation. Equal hosts still require the
full match. Wildcard hosts, IPv6 and non-ASCII suffixes use the existing
matcher. Each matching mask is scored once, even when several forms of the
prefix match. Higher scores win and the first equal score stays selected.

This reduces CPU work on literal host mismatches. It adds no cache and
does not reduce SQL time or change the Undernet cloak fallback.

## MB1848 • Autologin mask reads

After candidate matching, autologin reads the current account again. An
authenticated account needs no second mask query. The same applies when
the account lacks the autologin flag and its nickname does not match an
Undernet cloak. In those cases a mask table outage no longer changes the
denial reason to a lookup error. The initial candidate scan still needs
the mask table.

Possible logins still require a complete ordered mask read on the same
connection, including cloak logins. A failed read prevents the write.
General account resolution, preloaded hash inputs, session confirmation
and cache lifetimes retain their existing behavior.

## MB1846 • Authentication diagnostics

Each of the four authentication snapshots for a matched account used to
check the connection and read USER.auth even when the logger suppressed
the line. The native logger now exposes its level check before these reads.
Rehash takes effect on the next snapshot. At level 3 and above, or with a
log-only adapter, the original diagnostics remain. Candidate matching,
role reads, autologin and session confirmation still run synchronously.

## MB1844 • Channel output rules

Live PRIVMSG and ACTION share one policy per registered channel. The parent
preloads on self-JOIN and refreshes near expiry on the channel timer. A
miss schedules an isolated worker on the next loop turn. Each batch covers
at most 16 channels, with a four-second timeout and 256 KiB output budget.
The worker checks channel identity, NoColors, AntiFlood, BADWORDS and, if
needed, CHANNEL_FLOOD. Only a complete policy replaces the previous one.
The parent owns filtering, rate budgets, logging and delivery.

Ordinary cold sends may queue up to 30 messages per channel, each at most
16,384 characters, with a five-second delivery deadline. No confirmed policy
means no delivery on failure. A failed refresh retains the last confirmed
policy for that channel and retries on demand after two seconds. Local policy
changes retire outstanding decisions. Direct SQL edits become visible on
refresh, which may take longer during an outage.

Immediate-only callers, including RSS and write-future users, receive
failure on a cold miss. No copy of their payload is queued. The caller
owns any retry. The ordinary return value can mean queue admission, as
with deferred AntiFlood output. Private targets and NOTICE are unchanged.

Monitor worker task `output_rules`, `mediabot_output_rule_errors_total`,
`mediabot_output_rule_discards_total` and
`mediabot_output_rule_immediate_misses_total`. A discard is not an IRC
delivery receipt. Unregistered channel targets are refused.

## MB1839-R2 • Daily history digest

The calendar callback starts at most one `onthisday_digest` worker (60 s,
256 KiB combined output). It checks opt-in before and after aggregation on
an isolated connection. Failed live reads suppress that channel even if the
optional archive responds. The manual command keeps its existing behavior.
A refused or interrupted run has no automatic replay. Previously emitted
channels may already have received their summaries.

The parent retains normal IRC output checks, including possible SQL on
cold sender caches. Local chanset changes invalidate pending delivery.
An external SQL edit after the worker's final check cannot revoke a message
already handed to the parent. The lock probes measure collection only.

## MB1837 • Adaptive primary connection checks

The five-second IRC timer calls `keepalive_tick`. A failed reconnect or
a check taking more than 250 ms defers periodic checks for 10, 20, then
30 seconds after completion. The first tick on or after the monotonic
deadline checks again. Tick alignment and loop delays can extend the gap.
A fast successful check restores the normal cadence. The six-hour report
logs the last DB owner state without initiating another ping.

Commands calling `ensure_connected` always check an existing handle
immediately. Their results also update the timer policy. A ping or reconnect
that runs can still block the IRC loop for the configured driver timeouts.
During a pause, detecting loss or recovery on an idle bot can take longer.
Do not infer the health of this session from a separate worker connection.

Prometheus counts skipped timer checks in `mediabot_db_keepalive_skips_total`.
Both `mediabot_db_up` and `mediabot_db_connected` retain the last observed
state until an actual check. A skip does not count as a ping or reconnect.
[Case 745](../t/cases/745_mb550_db_health_loop_stall.t) exercises the boundaries
with a controlled clock. The [Debian probe](../t/lib/MB1814WriteRecovery.pl)
kills a disposable connection, checks the pause after a failed reconnect and
verifies both gauges after foreground recovery.

## MB1836 • Timed ban expiry

The live timer uses one ordinary worker at a time. Each page opens an
isolated connection for the read, even when empty. Only confirmed MODE
sends require a second connection for the conditional update. Track
`ban_expiry_read` and `ban_expiry_write` in the task duration histogram.
Each operation has a five-second worker deadline and one-second session
lock timeouts. Standalone callers without a loop or DB owner stay synchronous.

A local ban edit invalidates the pending read. Before dispatch the parent
checks the transport, channel object, available join generation and current
membership. External database edits can still race IRC delivery. The SQL
guard protects changed rows but cannot retract a MODE already sent.

On refusal or timeout the next tick retries the pending operation. After a
confirmed send, the in-memory batch retries only SQL. A lost commit reply
can undercount expirations when the retry affects zero rows. A process
restart loses pending state. There is no durable exactly-once IRC guarantee.

[Case 1423](../t/cases/1423_mb1050_ban_expiry_retry.t) covers stale callbacks,
rejoins, lost replies and admission failures. The [Debian probe](../t/lib/MB1814WriteRecovery.pl)
holds read and write locks in a disposable database and checks a single
MODE across update recovery.

## MB1834 • Mixed-channel responder batches

A departure and rejoin can invalidate a turn behind a valid head. Check
membership, rule generation and age before selecting each of the 16 slots.
Only surviving turns enter the cache check and SQL lookup. Keep them queued
until completion and check again before delivery. A cached survivor can now
avoid the entire worker and its connection. [Case 1437](../t/cases/1437_mb1062_responder_pending.t)
covers both a stale middle turn and a cached turn between two stale ones.

Channel refresh still uses one isolated read per minute when channels exist.
Startup loads all configured channels. Filtering by those same IDs offers
no general reduction and skipping reads could hide external edits.

## MB1825 • Responder decisions

The [queue](../Mediabot/ResponderQueue.pm) admits 128 turns per bot including
active work. One lookup worker reads up to 16 turns after a 50 ms collection
window. Sparse traffic can still require one fork and connection per message.
The original random draw travels with the turn. Winning draws still suppress
Hailo during cooldown. A failed batch uses the existing no-match fallback
without caching errors. Only confirmed misses are reusable for one second.

Overflow drops the newest optional responder and Hailo turn. Results aged
three seconds or more, invalidated by a rule edit, or belonging to a former
connection or channel generation are discarded. The existing timer holds its
reservation through a separate fresh read. Successful sends start the cooldown
before an independent atomic hit increment. Failed counters are logged and
never replayed. Each worker has a two-second timeout. Callers without a loop
or database owner retain the synchronous compatibility path.

The [Debian probe](../t/lib/MB1814WriteRecovery.pl) requires a socket PONG
before the locked lookup settles, then checks case-insensitive matching,
ordering and recovery. It does not measure live IRC latency.

## MB1817 • Ordered channel history

With an event loop and isolated connections, the [writer](../Mediabot/ChannelLog/Writer.pm)
queues each event separately, including identical messages. Callers without
those facilities retain synchronous writes. One worker per bot takes up to
64 events after 100 ms and drains the backlog at 10 ms intervals. It resolves
channel names under a shared lock, skips missing or replaced cached channels
and preserves NULL for network events. Cache misses use the name at write
time. Readers see committed history and can lag. Order is arrival order per
instance by generated ID, with original event timestamps to the second.

A failed attempt keeps its entire prefix and retries after 200 ms, doubling
up to five seconds. The worker sends the first generated ID through a dedicated
pipe before committing the InnoDB transaction. If the reply is lost, a locking
read on the next connection waits for the outcome before replay. This assumes
the original row is retained and its ID is not reused during recovery.

The in-memory limit is 4,096 events including the active batch. A persistent
failure blocks subsequent batches. Overflow rejects new arrivals with a warning.
Orderly shutdown attempts a final drain after worker cleanup with a three-second
budget between batches. A running database operation can outlast that budget.
Crashes and unsuccessful drains can lose pending events.

The [Debian probe](../t/lib/MB1814WriteRecovery.pl) compares local IRC PONG
latency under a table read lock, verifies 1,000 events plus an active arrival,
and discards a successful worker reply before checking identical messages
from a separate connection. These measurements cover the disposable fixture.

## MB1816 • Account creation notices

After account creation, either position of `-n` requests a notice for
the visible nickname. Match the entire nick!ident@host or ident@host
case-insensitively with the shared IRC glob parser. Only `*` and `?`
are wildcards. Prefer pending activity over the stored USER_SEEN row.
A missing or malformed identity, QUIT, NICK, failed read or mismatch
suppresses the notice. The account and creation audit remain intact.
[Case 163](../t/cases/163_usercommands_add_del_ctx_args_defensive.t)
exercises both DBI error modes and checks the recipient.

## MB1815 • Latest activity per nickname

With an event loop and an isolated connection factory, the
[writer](../Mediabot/Users/SeenWriter.pm) retains the latest event for
each lowercased, width-limited nickname across all channels. One child
at a time takes up to 16 snapshots after a 200 ms delay. It prepares
one statement on its own connection and commits each nickname separately.
The original event time is preserved to the second, including on retry.
Callers without these facilities keep the synchronous path.

The index holds at most 512 nicknames including active ones. At capacity
a new nickname is refused and an existing entry can still change. Worker
capacity refusal defers dispatch without charging a retry. Each queued
version expires after 30 seconds. A worker has a ten-second timeout and
one-second session lock limits. A failed row gets one retry, behind
waiting work. Unattempted rows retain their budget. An unknown outcome
can repeat the same UPSERT once. An older completion never retires a
replacement. Rejection, expiry and exhaustion are logged without message
content. This queue is volatile. Shutdown, sustained contention or
overload can lose activity.

Exact IRC seen requests consult matching pending activity after checking
live presence. Pending identities also inform comeback detection,
reminder admission and the online notification guard. Account deletion
defers while the same database nickname has an outstanding write.
Wildcard searches, partyline history and statistics read committed data
and may lag.

The [Debian probe](../t/lib/MB1814WriteRecovery.pl) compares local IRC
PING/PONG with the same USER_SEEN row locked. It checks a 1,000-event
burst, a retry after the lock timeout, event timestamps, another nickname
and replacement during an active write. Timings are observations for
this path only. They do not measure end-to-end public message latency.

## MB1814 • Activity writes under contention

The [Debian probe](../t/lib/MB1814WriteRecovery.pl) runs after the
upgrade dump comparisons. A second connection holds a row lock on
USER_SEEN or a table read lock on CHANNEL_LOG. Only the test writer
uses one-second lock limits. The probe requires MariaDB error 1205,
checks the committed state independently and records both the synchronous
write duration and the delay of the next queued IO::Async callback.
These timings are diagnostic and do not measure network PING latency.

For each helper the peer then terminates the fixture writer session.
The test connection factory declines one reconnect attempt and allows
the next one. Mediabot::DB handles the ping, reconnect decision, legacy
handle refresh and health metrics. The next event must persist on a new
session. The locked and offline events are not replayed. USER_SEEN
keeps only the latest successful activity. CHANNEL_LOG retains a gap.

This baseline covers the current synchronous implementation. A future
queue must revisit the expectations for delayed writes, ordering and
duplicates. The probe does not change application timeouts or connect
to a deployed bot.

## MB1813 • Repeated responder misses

On MB1812's baseline (`37dbd6633b885ffe66bb22a159bc4cbaa0890502`),
each ordinary line reaching the responder branch queried RESPONDERS.
A winning match suppresses the Hailo branch even when an existing timer
or the ten-minute cooldown prevents scheduling. Keep the draw and all
positive reads, including the delivery-time lookup.

Each bot now remembers up to 256 SHA-256 digests of exact channel and
text pairs, evicting the oldest first. Only a completed empty AutoCommit
read with successful cursor cleanup qualifies. Hits return the usual
miss threshold of 100 without refreshing the one-second monotonic window
measured from lookup start. Local add and delete attempts flush all
scopes before writing. Changes made by other processes may take up to
one second to appear.

[Case 1437](../t/cases/1437_mb1062_responder_pending.t) counts SQLite
reads with a controlled clock. A thousand identical misses use one
SELECT and a thousand different inputs use a thousand. This does not
measure live IRC latency. See MB1815 and MB1817 for write latency under lock contention.

## MB1810 • Reminder burst recovery

At `ee252d3c744878c4bb460c9225e66aebc481fb37` the last 64 recipients
of the 320-event probe needed another JOIN or message. Up to 256 additional
channel/nickname pairs now wait behind the 256 primary slots. A single
index combines repeated signals in either tier. Each drain promotes the
oldest waiting pairs before another arrival can take their place.

Both tiers share the same 200 ms timer and one active worker reading up
to 16 pairs. Promotion preserves the original 30-second expiry, JOIN
freshness and IRC context. The single read retry uses the same limits.
If all 512 waiting places are occupied, a new pair still needs subsequent
activity. Expiry or a stale session also leaves the SQL row pending.

The [Debian probe](../t/lib/MB1808ReminderLoad.pl) checks 320 distinct
offers and committed rows before sending any further recipient events.
It intercepts offers and cannot prove receipt by an IRC client.

## MB1809 • Empty reminder lookups

The [MB1808 load probe](../t/lib/MB1808ReminderLoad.pl) at
`d2f3c54556351c4608cb69fe1cd72d8823d40f7b` observed 19 workers for
1,000 repeated events and 13 for 13 spaced events. Run the same probe
without changing its workload or delivery checks.

For public speech, reuse a confirmed empty lookup for at most two
monotonic seconds from reader start. Hits do not renew it. Each bot
keeps at most 256 entries keyed by folded channel and nickname, with
weak references to the original channel and delivery context. JOIN
always requests a fresh read. Failures, missing channel IDs and nonempty
results (including future deadlines) cannot create a hit.

IRC and partyline creation, snooze, recurrence and claim release discard
the map before writing. This also isolates in-flight reads if the outcome
is uncertain. An external writer cannot invalidate this process directly.
In that case speech inside the window may miss a new row until a later
event. No pending row is consumed by a cache hit.

## MB1807 • Reminder candidate reads

At `389be90b3034c2073be448b5741f1b8a53266ea2`, every public message
and JOIN could synchronously scan REMINDERS. With the IRC loop attached,
both now share a 200 ms collection window and one reader at a time.
Each batch handles up to 16 distinct channel/nickname pairs on one isolated
connection. Each pair retains the ordered 20-row scan and three-offer limit.
A later event during a read can queue a new check. Direct callers without
a loop keep the synchronous path.

Only the parent claims rows. It rechecks the channel object and delivery
context, then matches the pending ID, exact message bytes, channel ID,
recipient and sender. Conditional release and recurrence remain synchronous.
No claim is attempted for empty, future-only, failed or stale reads.
A failed batch can retry once before any claim. The worker has a ten-second
timeout and 1 MiB output limit. The queue holds 256 waiting pairs, with a
30-second lifetime per trigger. Overflow, expiry or exhausted read retries
leave rows pending for a subsequent message or JOIN.

Cases 1226 and 1337 exercise a held read across PING, coalescing, stale
results and concurrent changes. Live fork and connection costs under
sustained traffic have not been measured. This is not a wire receipt.

## MB1806 • Birthdays and reminder handoff

At `9adf1d3ea6dd86ccdd9c54f7660764d8637d6850` the daily birthday task
read USER on the IRC loop and called a nonexistent auto-join accessor.
The scheduler now uses one isolated reader with a 30-second deadline.
The parent checks the local date, channel identity, get_auto_join flag
and IRC delivery context. Failed reads, stale contexts and explicit
refusals can trigger up to two fresh lookups at one-minute intervals.
Accepted or ambiguous sends are suppressed by channel and nickname for
that local date in the running process. This does not survive restart or
prove wire delivery. The original 24-hour schedule is unchanged.

Reminder delivery runs on JOIN or speech. It remains synchronous. An
output policy lookup can replace the database connection after a claim.
The next claim, conditional release after refusal and recurrence check now
resolve the current owner again. Unknown writes are never replayed. A
database outage that persists after a claim can still prevent release
or recurrence. Cases 1226, 1337 and 1369 cover the offline boundaries.

## MB1805 • Periodic channel cache

At `ebad48592e4cb683af4158cb9e3295693009702b` the 60-second callback
read CHANNEL synchronously. It now admits one ordinary AsyncWorker at a
time with an isolated connection, a 30-second timeout and a 2 MiB output
limit. Refusal, incomplete reads, oversized results and worker failures
leave the cache intact. The next scheduled tick can try again.

The parent updates existing objects in place only when their identity,
database ID, confirmed write revision and original field values still match.
Missing, replaced and locally edited channels keep their current state.
This refresh does not create or remove channels. External writes after the
SELECT may become visible on the next tick. Startup loading is unchanged.

Case 1226 holds the read across a local IRC PING and exercises concurrent
edits, partial fetch failure, shutdown and worker refusal. Live database
latency remains unmeasured.

## MB1804 • Scheduled retention

At `502d5beeac90356f9be0e80830e7f1955d29df39`, four daily timers ran
their deletes on the IRC loop. They now share one FIFO per bot, with at
most one entry per task including the active job. Each job uses an ordinary
AsyncWorker and a fresh isolated database handle. A refusal skips that run.
A timeout after 60 seconds does not prove rollback. Check the database
before any manual intervention. The queue never retries an uncertain write.

The archive exclusion and configurable CHANNEL_LOG and USER_SEEN retention
remain in their existing methods. KARMA_LOG keeps 90 days and REMINDERS
still requires delivered > 0 and creation more than seven days ago.
Only the parent relays console notices after successful worker completion.
Case 1226 exercises an IRC round trip during a held purge, queue ordering,
duplicate suppression, refusal, timeout and connection failure. It does
not measure real lock contention. Each delete remains a single statement.

## MB1803 • Scheduled rankings

At `9ccbf0cb1a6e9807952e6d56783c85fa802ff114`, the public stats, top,
wordcount and heatmap handlers already use CommandAsync. The daily and
weekly calendar callbacks still aggregated CHANNEL_LOG and KARMA_LOG
inline for every channel. Each period now admits one ordinary AsyncWorker
with its own database handle and a 60-second deadline. Refusal skips that
run. Completed lines can arrive before a later timeout. The parent checks
the original transport and channel generation before normal IRC delivery.

Case 1226 holds a collector behind a pipe while the same loop answers an
IRC PING. This isolates scheduling from database speed. It does not measure
MariaDB latency or cover synchronous sender policy lookups, channel cache
refresh or retention deletes. MB1804 covers the scheduled deletes.

## Qualification evidence

The 2026-12-16 reports cover [MB1759](https://github.com/teuk/mediabot_v3/commit/e9bede2dac145035eb1f188cd188c2787f34363d)
with MariaDB 11.8.9 and DBD::MariaDB 1.24.

- **MB1760, development host.** The initial strict check reported the extra
  column `USER.hostmasks_legacy`. With MB695 compatibility and the native
  MariaDB driver, all 45 tables passed strict type and index checks. This
  result depends on that compatibility setting
  (`--allow-extra-column USER.hostmasks_legacy`). Two independent sessions
  passed ping, read-only transactions and rollback.
- **MB1761, disposable database.** All 22 checks passed, including visibility
  of registration and owner grant from a second session, mixed-case duplicate
  rejection, rollback on denied grants, preservation of caller transactions,
  an InnoDB lock timeout, stale privilege refusal and connection reuse.

These checks cover part of MB1719–MB1720. Live IRC ordering, audit output,
scalar settings and RSS writes remain open. See the [readiness review](RELEASE_ACCEPTANCE_3.10DEV.md)
for later automated evidence and the remaining acceptance checks.

## Implementation status • 2026-12-16

MB1724–MB1727 address the four priorities from the [MB1723 source review](https://github.com/teuk/mediabot_v3/blob/401a5ade05213e1dfcb15ab60fe19df8ff63776b/docs/MARIADB_CONNECTION_REVIEW.md).

### MB1724 • Channel membership changes

[modinfo](../Mediabot/UserCommands.pm) now checks the authenticated account, global role, channel and memberships together under a MariaDB locking read. The update matches the membership ID and previous level as well as both user and channel IDs. The command leaves caller-owned transactions alone. It distinguishes a missing membership from level zero, preserves the existing role thresholds and compares account IDs for self-greetings.

A matching value, including a cleared greeting, needs no write or change audit. Only a single affected row and confirmed commit permit success. Level changes invalidate the lowercase channel cache entry before notification. Uncertain commits trigger eviction and a verification notice without replay.

[Case 72](../t/cases/72_usermodinfo_db_safety.t) and its [DBI fixture](../t/lib/MB1271ModinfoCache.pl) cover both error modes, stale administrator rights, changed membership identity, interrupted reads, failed writes, rollback and cache behavior. [Greeting scenarios](../t/scenarios/users/1377_mb1002_greet_read_errors.pl) retain standalone none and literal greeting coverage. Verify locking with competing MariaDB connections on development.

### MB1725 • First Owner and console grant

[Registration](../Mediabot/LoginCommands.pm) keeps the initial user count as a fast rejection. [Account creation](../Mediabot/Helpers.pm) then locks the installed Owner role (ID 1, rank 0) on MariaDB and checks for existing users again with a locking read on that connection. The lock lasts through the account and mask transaction. A competing registration that finds a user stops. An uncertain commit requires checking the account before retrying.

The console remains optional. After a confirmed Owner commit, [registerChannel](../Mediabot/ChannelCommands.pm) verifies the console ID, name and description and the new account ID, handle and Owner role in the insert. Only one inserted row and successful statement cleanup allow a level-500 success audit. An unconfirmed grant leaves the account intact and produces a separate warning. Check the existing membership before any manual correction.

[Case 163](../t/cases/163_usercommands_add_del_ctx_args_defensive.t) uses the [admin fixture](../t/lib/MB933AdminFixture.pm) to interleave two registration requests on separate SQLite connections and exercise absent, stale, refused and confirmed console grants. Verify actual InnoDB lock contention on an isolated development database with the seeded Owner role.

### MB1726 • RSS feed creation and removal

RSS add and del acknowledge and log a change only after one affected row and successful statement cleanup in AutoCommit mode. Creation checks the destination name against the cached channel ID and preserves duplicate label and URL notices. Removal checks the original feed ID, label and channel in the DELETE. A zero count triggers one lookup on the same connection to distinguish a missing target from a refused deletion. Neither operation retries a write.

[Case 1173](../t/cases/1173_mb809_rss_console_commands.t) covers stale channel IDs, ignored writes, duplicates and concurrent moves and renames with both DBI RaiseError settings. MariaDB acceptance on dev remains pending.

### MB1727 • TMDB language selection

[tmdblangset](../Mediabot/ChannelCommands.pm) now calls the [channel setter](../Mediabot/Channel.pm) after the existing format and permission checks. When the update affects zero rows, the setter reads the language on the same connection. An exact match refreshes the cache without a change audit. A missing row, refused write or failed verification leaves the cache untouched.

[Case 65](../t/cases/65_channel_object_db_safety.t) covers these outcomes and reconnection. On dev, compare the notice, audit and cached language with a second MariaDB connection after a change and a repeat request. Check the driver's affected-row behavior before interpreting a repeat as a change.

### MB1728 • Channel timezone changes

The timezone command now checks the cached previous timezone in the UPDATE. When the requested value is already stored, an exact readback refreshes the cache without resetting time-based achievements. A different concurrent value blocks the change. If reconciliation fails, rollback only targets the timezone just written. A failed rollback requires checking the live row and refreshing the cache before retrying.

[Case 65](../t/cases/65_channel_object_db_safety.t) covers refusal, missing rows, stale cache, successful changes and competing writes during rollback. On dev, use a disposable channel to verify MariaDB conversion and the reset counts. The timezone write and achievement reset remain separate operations.

### MB1729 • Channel topic persistence

All seven [channel setters](../Mediabot/Channel.pm) now use the same confirmed update path. A zero-row topic write refreshes the cache only when the stored value matches exactly. [Case 65](../t/cases/65_channel_object_db_safety.t) checks refused writes, case differences, unchanged values, clearing a topic, missing rows and prepare failures with both DBI error modes. The IRC topic command still sends TOPIC directly. It does not call this persistence method.

### MB1730 • Channel object creation

[create_in_db](../Mediabot/Channel.pm) requires AutoCommit on entry and uses one transaction on the current handle. It requires one inserted row and verifies the generated ID against the exact channel name before commit. An unconfirmed result returns undef without replacing the cached ID. Check the stored row before retrying an uncertain commit. The separate addchan registration path is unchanged.

[Case 65](../t/cases/65_channel_object_db_safety.t) checks visibility on a second connection, stale and missing IDs, ignored inserts, duplicate names, statement and commit failures, and caller-owned transactions. Dev acceptance should verify identity and rollback on MariaDB with a disposable channel.

### MB1731 • Hour-band achievement reset

[reset_channel_hourbands](../Mediabot/Achievements.pm) locks the channel by ID and name inside the existing reset transaction. Both deletes must return known counts and finish successfully. Before committing, the reset checks for surviving rows using the same scope. An empty scope is valid. Cache and pending work are cleared only after commit.

[Case 826](../t/cases/826_mb646_achievements_db_identity.t) uses SQLite to exercise ignored deletes, a renamed channel, unknown counts and cleanup failure. MariaDB locking and concurrent writes still require dev acceptance. The timezone update and this reset remain separate transactions.

### MB1732 • RSS delivery acknowledgements

[mark_announced](../Mediabot/RSS/Repository.pm) now returns the number of distinct confirmed keys. A short update requires a complete readback on the same connection and feed. Missing keys, rejected writes and unknown counts cannot confirm delivery.

After immediate IRC output acceptance, [the runtime](../Mediabot/RSS/Runtime.pm) remembers up to 1,000 unconfirmed feed/key pairs. If a pair resurfaces, only the SQL acknowledgement is retried. No additional IRC quota is reserved. The oldest entry is evicted at capacity. Restart, eviction or another bot process can still allow duplicate output. IRC acceptance does not guarantee receipt.

[Case 902](../t/cases/902_mb693_rss_repository_polling.t) covers DBI confirmation and unpaced recovery. [Case 1172](../t/cases/1172_mb809_rss_paced_delivery.t) covers recovery after cooldown. MariaDB and live delivery acceptance remain pending.

### MB1733 • RSS item insertion

[insert_item](../Mediabot/RSS/Repository.pm) requires AutoCommit and one inserted row for a new item. A zero-row INSERT IGNORE triggers an indexed lookup of the normalized item key in the same feed on the same connection. An absent row, uncertain count or failed verification stops the poll before it records success and HTTP validators. Previously committed items remain available for deduplication on the next poll.

[Case 902](../t/cases/902_mb693_rss_repository_polling.t) covers duplicate keys, cross-feed isolation, ignored writes, retry and cursor failures in both DBI error modes. Verify MariaDB behavior with a disposable feed on dev.

### MB1734 • RSS poll tracking

The [repository](../Mediabot/RSS/Repository.pm) requires AutoCommit, successful statement cleanup and one updated feed. A zero count triggers one read on the same connection. The poll and outcome timestamps must match the current database second, and the requested values must match exactly. A new response clears absent validators. A 304 preserves omitted fields. If the second changes before verification, the result stays unconfirmed.

The [poller](../Mediabot/RSS/Poller.pm) withholds pending output on unconfirmed success. A failed error write permits the existing parent fallback. The parent logs an unconfirmed fallback without retrying again. [Case 902](../t/cases/902_mb693_rss_repository_polling.t) covers ignored updates and same-second repeats in both DBI error modes. MariaDB acceptance remains pending.

### MB1735 • Paced RSS suppression

After exclusion filtering, [paced_pending_items](../Mediabot/RSS/Repository.pm) marks older entries in its own transaction. A locking read must find the same pending candidate, no older pending row and no newer linked item. A clean feed can legitimately update zero rows. An unconfirmed result withholds the candidate. A later poll can select it again. IRC delivery remains outside the transaction.

[Case 902](../t/cases/902_mb693_rss_repository_polling.t) covers partial suppression, commit refusal, an intervening arrival, retry and feed isolation in both DBI error modes. SQLite omits FOR UPDATE. Concurrent MariaDB locking still needs development-host acceptance.

### MB1739 • Paced RSS delivery in the IRC loop

The poll worker retains the suppression transaction. The IRC process checks pending keys in a read-only query per batch of up to 100 distinct feeds in the channel. The newest linked article must also be the oldest pending row, so an incomplete purge blocks delivery. A failed batch read leaves the queue intact for retry. The selected feed still gets a final enabled check before delivery.

Cases 902 and 1182 cover batch boundaries, eligibility and retry. Database reads in the IRC process remain synchronous. Live latency has not been measured.

### MB1740 • RSS queue limits

Each runtime admits at most 1,000 queued articles per delivery mode across channels. Ordinary feeds and paced feeds have separate budgets so a daily quota cannot exhaust ordinary capacity. Overflow remains pending in SQL for a later poll. A timer that sees a change of mode releases the old queue without sending or acknowledging its contents. Case 1172 covers admission, independent capacity and policy changes. Long-running memory use on the development host remains to be measured.

### Development acceptance for MB1719–MB1722

Use an isolated development channel and disposable records. Observe the persisted state from a second MariaDB connection alongside the bot's notices and audit entries.

- **MB1719** — Verify both channel and initial grant are visible before JOIN. Refusing the grant must leave neither row.
- **MB1720** — Verify a change to the issuer or target level cannot be overwritten by a decision based on stale rights. Check the same channel under mixed casing.
- **MB1721** — Repeat each scalar setting with the same value and check the actual driver's affected-row behavior. Verify the channel key stays out of replies and action arguments.
- **MB1722** — Verify interval conversion, disabled feeds and the same label on two channels. Replacing a feed must not acknowledge a change against its old ID.

## Previous work • MB1719–MB1722

### 1. Channel registration implemented in MB1719

[addChannel_ctx](../Mediabot/ChannelCommands.pm) now checks the target lookup result and acquires one connection for the transaction. It refuses to take over caller-owned work. On MariaDB the command locks the target account by ID and handle, checks the channel name, inserts the channel and captures its generated ID before inserting the level-500 grant. Each insert must affect one row.

Only confirmed commit allows publication, a JOIN attempt, timer refresh and success reporting. Local JOIN failure leaves the registration intact. Local acceptance does not confirm server membership. The separate first-user registration path is unchanged.

If commit or rollback is unconfirmed, check the channel by name and its level-500 USER_CHANNEL row against the intended user ID on a fresh connection before retrying. Do not retry a committed registration to fix an IRC failure.

[Case 65](../t/cases/65_channel_object_db_safety.t) covers successful and failed registrations with a second SQLite connection and a recording JOIN callback. Target-host acceptance is pending, including MariaDB row locks, concurrent creation and connection loss during commit.

The [installation schema](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/install/mediabot.sql) uses InnoDB and unique keys for the channel name and the user/channel pair. Check those assumptions on the target before acceptance. No schema change is proposed.

### 2. Channel access implemented in MB1720

[ChannelCommands](../Mediabot/ChannelCommands.pm) now handles add and del through one transaction. A locking read on MariaDB checks the channel, both accounts, the operator's global role and both memberships. A missing membership remains distinct from level zero. Global administrator privileges must be present in both the session and database. Channel operators still require level 400 or above and must outrank the level being granted or removed.

Removal also matches the observed target level. Both commands require one affected row and a confirmed commit before acknowledging or auditing the change. An uncertain commit or rollback evicts the target's channel cache entry and requests verification without replaying the write. Caller-owned transactions stay untouched.

[Case 550](../t/cases/550_mb328_uchan_level_cache_case.t) covers public and private dispatch, interrupted reads, stale administrator rights, ignored and rejected writes, commit refusal and caller-owned work. SQLite exercises command behavior. Concurrent changes and locking behavior still need MariaDB validation on development.

### 3. Channel settings implemented in MB1721

[Channel](../Mediabot/Channel.pm) requires AutoCommit for key, chanmode, auto_join and description. One affected row confirms the update. A zero count triggers one exact value check by channel ID on the same connection. A confirmed match refreshes the cached value without logging a change. Missing channels, mismatches, failed cleanup and interrupted reads leave the object alone. The handler never retries an uncertain write.

[ChannelCommands](../Mediabot/ChannelCommands.pm) omits the key value from its reply and redacts it in the action arguments. Timezone compensation and feature switches keep their existing paths. [Case 65](../t/cases/65_channel_object_db_safety.t) covers all four settings with both DBI error modes. MariaDB affected-row behavior still needs development-host acceptance.

### 4. RSS settings implemented in MB1722

[RSS set](../Mediabot/RSS/Commands.pm) records a change only when [the repository](../Mediabot/RSS/Repository.pm) confirms one affected row and successful cleanup. The setting lookup reads the feed identity and settings without aggregating articles. The write requires AutoCommit and matches the original feed ID, channel ID, label and channel name. It excludes rows already at the requested value.

A zero count triggers one read on the same connection. A confirmed match returns a private unchanged notice without a change audit. A missing original feed retains the not-found reply even if its label has been reused. Failed reads, unexpected counts and mismatches return a database error without repeating the write.

[Case 1173](../t/cases/1173_mb809_rss_console_commands.t) exercises the console handler and repository with SQLite, including minutes converted to seconds, maximum article counts, enabled aliases, interrupted verification and replacement through a second connection. Confirm affected-row behavior and channel scoping on the development MariaDB instance before promotion.

## Inventory at MB1722

Recounted the original 60 modules and `mediabot.pl` at MB1722. **99 matching lines in 30 files**. All 61 per-file counts are unchanged from MB1717. The earlier baseline was 102 in 30 files at MB1697. Of the 99 lines, 24 in 13 files concern `InactiveDestroy`. They protect worker cleanup and should not be removed to reduce this count.

Count each line matching `\{dbh\}|->dbh\b` once, skipping lines whose first non-whitespace character is `#`. This measures direct references. It misses local variables and delegated operations. ChannelCommands has zero matches despite the console grant and TMDB findings above. Module names omit `Mediabot/` and `.pm`.

| Area | MB1682 | MB1689 | MB1697 | MB1717 and MB1722 | Files and current counts |
| --- | ---: | ---: | ---: | ---: | --- |
| Catalogue and radio administration | 5 | 3 | 0 | 0 | `AdminCommands` (0), `Radio/Request` (0) |
| Games and user commands | 18 | 0 | 0 | 0 | `Games/Duel` (0), `Games/QuoteGame` (0), `Games/Trivia` (0), `Users/Birthdays` (0), `Users/Horoscope` (0), `Users/Levels` (0), `Users/Profiles` (0), `Users/Seen` (0) |
| IRC output and scheduled quotes | 5 | 3 | 3 | 3 | `IRC/OutputPolicy` (1), `IRC/Sender` (0), `RandomQuote/Runtime` (2) |
| Integrations | 32 | 32 | 20 | 20 | `AI/MetaActivation` (0), `AI/MetaKnowledge` (0), `Conversation/Profiles` (1), `Diagnostics/Channel` (1), `Diagnostics/Commands` (0), `External/AppleMusicFallback` (2), `External/Claude` (0), `External/Fortnite` (0), `External/ISS` (2), `External/MixCloud` (2), `External/OpenLibrary` (2), `External/OpenMeteo` (2), `External/Reddit` (2), `External/SearchCommand` (4), `External/TikTok` (2) |
| RSS, plugins and social history | 23 | 23 | 23 | 23 | `Plugin/FactoidServiceV3` (1), `Plugin/FactoidWriteServiceV3` (1), `Plugin/QuoteServiceV3` (1), `Plugin/QuoteWriteServiceV3` (1), `RSS/Commands` (0), `RSS/Repository` (15), `RSS/Runtime` (2), `SocialHistory` (2) |
| Connection ownership, users and process lifecycle | 59 | 59 | 56 | 53 | `Achievements` (2), `Auth` (2), `Channel` (3), `ChannelBan` (9), `ChannelCommands` (0), `CommandAsync` (4), `CommunityState` (0), `DB` (12), `DBCommands` (0), `Hailo` (0), `Helpers` (3), `Karma` (0), `LoginCommands` (0), `Mediabot` (10), `Partyline/Commands` (1), `Partyline/SessionAuth` (0), `PluginManager` (0), `Quotes` (0), `Stats/Activity` (0), `Stats/Affinity` (0), `Stats/History` (0), `Stats/Radar` (0), `User` (4), `UserCommands` (0), `mediabot.pl` (3) |

## Boundaries to preserve

- Keep child cleanup separate from SQL and retain isolated worker connections.
- The four plugin service matches are constructor arguments. The 15 RSS repository matches include its accessor. Keep each transaction on one connection through commit or rollback.
- [ChannelBan](../Mediabot/ChannelBan.pm#L69) already refreshes its handle before operations. Keep each insert and generated ID on the same connection. [Auth](../Mediabot/Auth.pm#L52) already delegates to the current connection owner when present.
- Preserve the fresh command lookup in [ChannelCommands](../Mediabot/ChannelCommands.pm) and the separate [read caches](../Mediabot/Helpers.pm). Keep Partyline status passive.


## Completed source changes through MB1717

The [MB1709 baseline](https://github.com/teuk/mediabot_v3/commit/7d41a061fa3d5d8a6447b1e926062f0f4813b659) includes the Partyline removal, complete ban list and expiry reads, and manual IRC removal changes from the previous review. Target-host acceptance of the latest changes is still pending.

MB1710 addresses the read side of priority 4. [Auth](../Mediabot/Auth.pm) resolves the user and ordered hostmasks on one handle. A failed read or cleanup discards the result. A confirmed missing user and a user with no masks remain distinct. [Case 54](../t/cases/54_auth_resolve_user_db_safety.t) covers DBI failures and recovery, including a failure after the first mask. Already materialized candidates still bypass SQL.

MB1711 checks Auth autologin and logout writes before reporting database success. One affected row completes the write. A zero count triggers a single read on the same connection to confirm the flag and, for autologin, the presence of a login timestamp. Missing rows, uncertain counts and failed statement cleanup cannot start a local session. Local logout still removes the session even when the database reset is unconfirmed. [Case 64](../t/cases/64_auth_credentials_update_db_safety.t) covers these outcomes.

MB1712 covers both creation paths. IRC adduser calls Helpers::userAdd, which requires AutoCommit and owns its transaction. Both paths require exactly one row per insert. User::create also accepts a caller transaction and uses a private savepoint around the account and all masks. It reloads the account and role before returning. Only the caller can commit an outer transaction. The unique nickname key arbitrates concurrent inserts. Neither path retries writes after an uncertain commit.

[Case 70](../t/cases/70_user_object_db_safety.t) and the [admin fixture](../t/lib/MB933AdminFixture.pm) exercise SQLite failures. MariaDB concurrency and savepoint behavior still need target-host validation.

MB1713 closes the gap before IRC adduser starts a transaction. Helpers::getIdUser exposes an optional completion flag. Only a confirmed miss allows creation. An interrupted lookup or failed cleanup stops the command before any write, notification to the proposed user or success audit. [Case 58](../t/cases/58_getiduser_db_safety.t) covers the helper and the admin fixture covers command recovery.

MB1714 applies the completion flag to IRC addhost. The command requires AutoCommit and a complete duplicate lookup. The insert checks the account ID and nickname together. Only one affected row and successful cleanup allow a success notice. An uncertain write is never replayed. The duplicate check alone cannot guarantee uniqueness across concurrent writers.

MB1715 binds the 30-second IRC deluser confirmation to both account IDs. A failed or empty target lookup clears the pending request. If either account changes, a new warning is required. The final delete matches the target ID and nickname and must affect one row. Otherwise the command rolls back related deletions and leaves live account state intact. [Case 163](../t/cases/163_usercommands_add_del_ctx_args_defensive.t) includes the [account lifecycle scenarios](../t/lib/MB1274DeletedAccount.pl).

MB1716 scopes moduser autologin and fortniteid reads and writes to the resolved account ID and nickname. Both require AutoCommit and complete status reads. A zero count triggers one reread on the same connection. A confirmed concurrent change returns the existing-value notice without a success audit. [Case 75](../t/cases/75_moduser_db_safety.t) covers these outcomes. Global level changes are covered below.

MB1717 reads the operator, target and requested role together for moduser level. Missing, ambiguous or inconsistent roles stop the command. The update checks both account IDs, handles and prior role IDs. Only one affected row with successful cleanup allows a success notice and audit. The existing strict hierarchy and Partyline refresh remain in place. Case 75 simulates concurrent changes to either account. Target-host MariaDB acceptance remains pending.

[Previous review, priorities and acceptance criteria](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/docs/MARIADB_CONNECTION_REVIEW.md)
