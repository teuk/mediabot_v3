# Hailo 3.5 architecture

Hailo modernization is a release gate for Mediabot 3.5. It is delivered as a
bounded pipeline, not as a replacement conversational model.

## Required behavior

1. Each IRC channel owns an independent durable Hailo brain.
2. A reply is generated from prior training before the triggering line is
   learned.
3. Learning and speaking are separately gated per channel.
4. Commands, pasted log prefixes, presentation controls, configured ignored
   nicks and messages emitted by Mediabot itself are not learned.
5. Nicknames are represented by reversible channel-local placeholders while
   Hailo processes text.
6. Reply and learning operations have short deadlines, per-user cooldowns and
   bounded queues.
7. Every accepted Hailo candidate is submitted to the common provider-neutral
   AI client for a constrained post-edit.
8. The post-editor considers the configured channel language, the triggering
   phrase language and the Hailo draft language.
9. Provider failure, timeout, malformed output or excessive rewriting falls
   back to the validated local Hailo candidate, after the bounded French
   outgoing typo cleanup where applicable.
10. Metrics are aggregate and never contain nicknames, channel text or drafts.

## MegaHAL interface compatibility

Mediabot keeps the useful behavioural contract of `MegaHAL_Interface.tcl`
without loading Tcl or sharing one global brain:

- `Hailo` is the per-channel master switch;
- `HailoLearn` controls learning independently;
- `HailoRespond` controls replies to the bot nick or another explicit trigger;
- `HailoChatter` controls spontaneous replies independently;
- replies are generated before the triggering line is learned;
- copied-log prefixes, IRC presentation controls and commands are rejected
  from ordinary learning;
- `HAILO_IGNORE_NICKS` adds a reloadable comma-separated exclusion list using
  the IRC casemap; the live bot nick and the shared `BOT_NICKS` list are always
  excluded from context, activity, replies and learning;
- visible nicknames become reversible neutral placeholders inside Hailo;
- learning and replies have per-user cooldowns and a per-channel flood window;
- the provider-bound handoff has a bounded, expiring queue with one in-flight
  request per channel and a bounded process-wide concurrency ceiling.

Existing channels with `+Hailo` receive `+HailoLearn` and `+HailoRespond` from
the data-only migration, so the split introduces no silent opt-out. The four
historic force prefixes (`&`, `%`, `~`, `$`) exist in the local policy engine
but are not accepted from the public runtime until an authenticated privilege
bridge is delivered; treating them as public controls would be unsafe.

On older installations, a successful catalogue lookup with no matching
row lets that option inherit the channel's Hailo switch for 30 seconds.
If the lookup fails or returns ambiguous data, the affected option stays
off for that decision. The next check retries immediately. A failed
pre-send refresh also clears any earlier fallback for that option.

## Pipeline

```text
public line
  -> channel policy and learning guards
  -> input normalization and nick placeholders
  -> channel brain reply
  -> channel brain learn
  -> nickname rehydration and local candidate validation
  -> bounded French outgoing typo cleanup
  -> language decision and bounded recent context
  -> provider-neutral constrained post-edit
  -> lexical-anchor and IRC-output validation
  -> late channel/generation authorization
  -> non-blocking typing delay and IRC delivery
```

The Hailo draft is the creative anchor. The provider may repair spelling,
grammar and immediate coherence, but it may not invent a new generic answer.
A deterministic lexical-overlap and length-ratio gate enforces that boundary.
MB792 supplies the reply mode: a direct reply should address the triggering
message, whereas spontaneous chatter should contribute to the recent topic.
The provider may reorder fragments and add short connective words to make
the draft coherent. It must retain the draft's subject and explicit meaning;
the local validator also refuses changed or reordered numbers and changes to
explicit negative markers (for example `pas` → `jamais`). French grammatical
agreement between `aucun` and `aucune` remains allowed. This is a bounded
heuristic, not a guarantee that every accepted answer preserves meaning.
MB793 retains the old MegaHAL output moulinette's `sa va` → `ça va`,
first-person `je susi` → `je suis`, and `,.` → `.` corrections for French
replies only. These are small local fixes, not a dictionary or a substitute
for the provider's spelling and coherence work. A correction that would
exceed the IRC byte budget is skipped.

## Channel brain storage

Brains live in a private configured directory. A filename is derived from a
SHA-256 digest of the network and RFC1459-casemapped channel; raw channel names
are not used as paths. The directory is mode `0700`, brain files are mode
`0600`, symbolic-link targets are refused, and least-recently-used brains are
saved before bounded-memory eviction.

An existing root-level brain remains an immutable rollback source. On the first
use of a channel brain, it is copied as a seed so historical training is not
discarded. Channels diverge independently after that point. The generic
updater preserves both legacy root brains and the private channel-brain tree.

## Language policy

Supported channel policy languages are English, French and Spanish. A
confident triggering-phrase language may code-switch away from the configured
channel language. Otherwise the channel language is authoritative. The draft
language is recorded for validation and may confirm, but not silently override,
the channel policy.

Language detection is local, bounded and deterministic. Provider output is
never trusted to choose its own language without the explicit policy context.

## Provider boundary

MB945 rechecks current channel authorization and IRC generation when a queued
job actually obtains a post-editor slot. Revoked or stale work is completed as
dropped before provider submission, allowing the next valid queued channel to
proceed. The existing final authorization still runs at emission, including
after the nonblocking typing delay. This does not cancel a request that has
already been submitted to the provider.

The Hailo transport requests immediate delivery with the existing `no_defer`
option. An antiflood refusal is reported as `send_failed`; it cannot be
acknowledged as delivered, inserted into Hailo context, or left in a generic
output queue to reappear after a later disable/rejoin. Ordinary noncontextual
callers retain their existing deferred-output behavior. Local Hailo fallback,
learning, queue bounds, frequencies and provider selection keep their contracts.

The post-editor uses `Mediabot::AI::Client`; it owns no HTTP implementation,
credential lookup or provider-specific payload. Requests have a dedicated
purpose, short deadline, low temperature and small output budget. Recent
context is sanitized, kept to a few lines and passed as untrusted quotation.
The current trigger is not duplicated in that context, commands and known bots
are excluded, and the context exists only in bounded process memory.

The ignore decision is shared by the context observer and every local Hailo
turn. It is evaluated before the historical SQL exclusion cache, so a
`SIGHUP` or `.reloadconf` applies `HAILO_IGNORE_NICKS` immediately. IRC
`echo-message` cannot turn outgoing RSS announcements or any other Mediabot
output into training: the live bot identity is excluded even when it is absent
from both configuration lists and the SQL table.

MB1861 moves speaker exclusion lookups for automatic public messages off
the IRC loop when the native loop and database owner are present. Local
exclusions and idle cache hits need no worker. Other decisions enter a
per-bot FIFO with room for 128 messages including the active batch. After
20 ms the bot takes up to 16 messages, groups uncached nicknames by their
existing SQL cache key and uses one isolated connection. Worker duration
is reported under the fixed task label `hailo_exclusion`.

Context observations stay in arrival order, even when a later speaker
is cached. Responder selection and history logging proceed independently.
Only Hailo waits for clearance. A winning responder can run immediately.
A direct mention reuses the same decision. The bot checks current local
exclusions and connection and channel generations before deferred work.
Successful ignore or unignore edits invalidate the affected key and
cancel pending Hailo decisions across the bot to prevent stale publication.

The worker timeout is two seconds and turns expire after three seconds.
A full queue, expired turn or failed lookup suppresses the affected Hailo
work. No synchronous SQL retry runs on that path. The next message can
retry. Explicit policy previews, administrative commands, callers without
a native loop or database owner, and channel policy reads retain their
existing synchronous paths.

MB1860 limits each bot to 4,096 SQL exclusion cache entries, including
confirmed misses. Decisions are reusable for up to 30 seconds from lookup.
A hit does not extend that lifetime. Each cache lookup can retire up to
eight expired or superseded records from the front of the queue. The
requested record must still pass its own expiry check. Cleanup runs on
demand and stops when the bot is idle.

At capacity, a successful admission replaces the oldest queued record.
A speaker evicted early needs a new SQL check on their next message.
The ignore and unignore commands invalidate the affected key immediately.
An old queue record cannot remove a newer result for that same speaker.
The queue itself is limited to 4,096 records, including invalidated ones.

MB1859 distinguishes a confirmed empty lookup from an unavailable decision.
If Hailo cannot check a speaker after a cache miss or expiry, the message
does not enter Hailo context, activity, learning or replies. A direct mention
cannot bypass that decision during command dispatch. Responders and channel
logging keep their own rules. A preview reports `exclusion_unavailable`.

Confirmed results retain their 30-second lifetime. A failed lookup adds
no cache entry, so the next message can retry immediately. A legacy database
without `HAILO_EXCLUSION_NICK` will suppress Hailo for unverified speakers
until the table is available. The installation schema includes this table.
No messages are replayed after recovery.

MB765 adds an earlier, per-channel boundary for shared automation. A sender in
`conversation.CHANNEL_BOTS`, a direct leading address to that sender, or an
exact command in `conversation.CHANNEL_COMMANDS` returns before Hailo context,
activity, reply, chatter, learning or provider post-edit can run. Use this
central boundary when the same traffic must also be invisible to Wit/Quip,
Spark/SparkAction and the rest of the public interaction pipeline.

The output contract is exactly one printable IRC-safe line. The following
conditions force the locally prepared candidate fallback:

- provider error or timeout;
- line break, control byte or oversized output;
- implausible expansion or contraction;
- loss of the candidate's learned lexical anchor;
- changed number order or values, or a changed explicit negative marker.

Every normal Hailo reply enters this boundary. `HAILO_POST_EDIT_ENABLED=0` is
an explicit emergency provider kill switch: it retains the locally prepared
candidate and the same queue, expiry and late-authorization gates. An explicit
provider is strict; `auto` is the only mode allowed to cross to another
configured provider after failure.

Provider completion never grants permission to send. Immediately before IRC
delivery the runtime re-reads the channel's Hailo policy, connection and JOIN
state, and compares the captured channel generation. Disabling Hailo, removing
respond/chatter permission, leaving the channel, reconnecting, queue expiry or
shutdown revokes the pending reply. Diagnostics and Prometheus series contain
only bounded outcomes, never trigger text, drafts, edited replies or nicks.
The authenticated `<prefix>hailo edits #channel` view reads bounded,
memory-only post-editor counters for one explicit channel. It never opens a
brain; counts reset on restart and older channel counters may be evicted.
Accepted editing is not evidence that a reply makes sense in context.

MB796 adds Master/Owner `<prefix>hailo check #channel ambient|mention|chatter
<texte>` as a private policy rehearsal for the authenticated caller. It
classifies configured conversation exclusions and applies normal Hailo input
normalization to a copy of current channel policy state. No brain is opened,
no sentence is learned or echoed, no provider is called and no channel reply
is sent. The notice reports eligibility, not an actual random mention draw,
adaptive chatter trigger or successful late delivery.

## Delivery stages

- **MB720-A:** per-channel brain registry, legacy seed, explicit save boundary,
  reply-before-learn ordering and updater preservation.
- **MB720-B:** provider-neutral language-aware post-editor request and strict
  fallback validator.
- **MB720-C:** message normalization, nickname placeholders, independent
  learn/respond/chatter policy, cooldowns and the bounded queue are delivered
  in local Hailo turns.
- **MB720-D:** asynchronous runtime wiring, aggregate metrics, development
  pilot, late revocation, fallback delivery and documentation qualification.
- **MB720-E:** reloadable nickname exclusions and one ingress identity gate
  prevent configured bots and Mediabot's own RSS/news output from entering
  context, activity accounting, replies or channel-brain learning.
- **MB720-E-R1:** qualification keeps real provider editing as live integration
  evidence, while late revocation and fallback are exercised by the exact
  focused runtime contract instead of a timing-sensitive operator race.

The MB720 development gate is complete. A live edited reply established the
integration path without raw text in diagnostics. The exact focused runtime
contract then completed a provider after channel disable, required the late
`disabled` outcome, proved that no candidate was emitted, injected provider
failure and proved delivery of the original learned draft. This avoids both a
sabotaged live provider and an operator timing race.

Focused and fast validation covered the delivery stages, followed by the
single full suite attached to the accepted commit. Cross-instance rollout and
observation are tracked by MB722 in the 3.5 roadmap; they do not reopen the
completed MB720 engineering work unless a new defect is observed.


## Recent post-edit context (MB942)

The post-editor keeps at most its configured number of context lines and uses
only lines younger than five minutes. A new line does not renew older lines.
The age is checked again when a queued request reaches the editor; messages
arriving after that request was queued do not enter its original snapshot.
A clock rollback discards future-dated context instead of extending its life.

This bounds the volatile text supplied for local Hailo reply correction. It
does not erase or rebuild the learned Hailo brain, change learning exclusions,
alter spontaneous reply frequency, or enable a remote provider.
