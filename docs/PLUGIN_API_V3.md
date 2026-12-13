# Plugin API v3 author guide

Plugin API v3 remains experimental in MB771. Packages are discoverable and
explicitly loadable, but never activate at startup. MB754 uses the detached
caller principal and core-owned quote-write gate to adopt `q` and `quote`
reversibly. MB764 adds a bounded installed/live operator portfolio and the
first single-channel development promotion. It adds no automatic remediation
and exposes no exception text, configuration value, mutable user object,
database handle or arbitrary SQL.

For a generated minimal package and a checked end-to-end lifecycle, start with
[PLUGIN_WORKSHOP.md](PLUGIN_WORKSHOP.md).

## Package layout

```text
plugins/my-plugin/
  plugin.json
  README.md
  lib/MyPlugin.pm
```

The directory name and manifest `name` must be the same lowercase slug. The
manifest and entrypoint must be regular files inside that directory; symlinks,
path traversal, unknown manifest fields and manifests over 16 KiB are rejected.

See [`../plugins/hello-v3`](../plugins/hello-v3) for the inert reference
package, [`../plugins/playful-v3`](../plugins/playful-v3) for the first pilot,
[`../plugins/short-content-v3`](../plugins/short-content-v3) for the HTTP/data
proof,
[`../plugins/quotes-v3`](../plugins/quotes-v3) for the first database-backed
command migration,
[`../plugins/factoids-v3`](../plugins/factoids-v3) for reversible factoid read
and authorized-write command migration,
[`../plugins/API_V3_CONTRACT.json`](../plugins/API_V3_CONTRACT.json)
for the machine-readable boundary and
[`../plugins/API_V3_EVENTS.json`](../plugins/API_V3_EVENTS.json) for the event
schema catalogue.

## Minimal manifest

```json
{
  "api": 3,
  "name": "my-plugin",
  "version": "0.1.0",
  "description": "A small example.",
  "runtime": {
    "kind": "perl",
    "entrypoint": "lib/MyPlugin.pm",
    "class": "MyPlugin"
  },
  "activation": { "default": "off" },
  "capabilities": [
    "events.subscribe",
    "irc.reply",
    "scheduler.jobs"
  ],
  "commands": {
    "hello": {
      "source": "public",
      "help": "Say hello.",
      "level": 0,
      "handler": "command_hello",
      "aliases": []
    }
  },
  "events": [
    {
      "name": "scheduler.minute",
      "version": 1,
      "handler": "event_minute"
    }
  ],
  "jobs": {
    "heartbeat": {
      "handler": "job_heartbeat",
      "interval_seconds": 300,
      "first_delay_seconds": 30
    }
  },
  "config_schema": {
    "greeting": {
      "type": "string",
      "default": "Hello.",
      "min_length": 1,
      "max_length": 160
    },
    "mention_nick": {
      "type": "boolean",
      "default": false
    }
  }
}
```

Every field is validated fail-closed before plugin code is loaded.
Event name/version pairs must exist in the core catalogue
and job handlers, intervals and namespace lengths are checked before any
registration. Configuration schemas are executable core contracts rather than
plugin-owned parsing hints.

## Python and Tcl command packages

Set `runtime.kind` to `python` or `tcl` and point `runtime.entrypoint` to a
relative `.py` or `.tcl` file inside the package. Omit `runtime.class`.
Declare public commands with unique names and their normal levels and aliases.
Use `irc.reply` and `irc.notice` for output and `events.subscribe` for JOIN,
PART, TOPIC and KICK handlers. A command with `http_get` can receive data
from the shared HTTPS service with `http.fetch`. Omit `jobs` or use an
empty object. Built-in command migration and scheduled jobs are reserved
for native modules.

Each command sends one UTF-8 JSON object through stdin and reads one JSON
response from stdout. A package with several commands can dispatch using
`data.handler`, the manifest's handler identifier.

```json
{
  "protocol": "mediabot-script-v1",
  "event": "public_command",
  "data": {
    "channel": "#test",
    "nick": "Pablo",
    "command": "hello_python",
    "handler": "command_greet",
    "args": ["Élodie"],
    "activation": "on",
    "config": {"greeting": "Bonjour"}
  }
}
```

```json
{
  "protocol": "mediabot-script-v1",
  "ok": true,
  "actions": [{"type": "reply", "text": "Bonjour, Élodie!"}]
}
```

The core delivers `reply` to the invoking channel and `notice` to the caller.
Each action contains only `type` and `text`. All actions must pass validation
and the corresponding grants before the first one can be delivered. In
`observe`, the command runs and output is suppressed. A policy change for
that channel, disable, unload or shutdown cancels pending work.
Mediabot also checks the command's original IRC transport, policy revision
and joined-channel generation before each action. Invoke the command
again after reconnecting or rejoining the channel.

The process has a 3-second deadline and separate 16 KiB limits on stdin, stdout
and stderr. A response can contain up to eight actions, each with at most 400
UTF-8 bytes of message text. The bot admits one invocation per loaded
package and up to four across all packages. Commands and event handlers share
these slots. Busy requests are dropped before launch and counted separately
from script failures. See the [operator
diagnostic](PLUGIN_OPERATIONS_V3.md#why-did-a-script-command-stay-silent).
The interpreter runs trusted local code under the bot's OS account.
Capability checks govern the API actions returned to Mediabot.

### Supply a fixed HTTPS response to Python or Tcl

Declare `http.fetch` and set `http_get` to an HTTPS URL in a public
command's manifest entry. Grant `http.fetch` when loading the package.
Mediabot performs one GET before launching the interpreter. The URL comes
entirely from the manifest. Command arguments, channel settings and script
output cannot choose it. The shared service applies its ordinary validation,
cache and time limits. This form limits the remote body to 2048 bytes.

The command input includes `data.http` with integer `ok` and `status`.
A successful response includes `body` as a UTF-8 string. A failure includes
a fixed `error` category such as `request_failed` or `not_granted`.
Status `0` means that no upstream status is available. If embedding the
body would exceed the interpreter's input limit, the script receives an
`input_limit` failure instead. A command without `http_get` keeps its
original input shape.

The command starts only if its channel, policy and transport are still
current when the request finishes. Observe can fetch and run while IRC output
is suppressed. Off prevents the request. HTTP and interpreter capacity
remain separate. If the script pool is busy at completion, the interpreter
admission is refused through the existing counters.

The [HTTPS tutorial](SCRIPT_HTTPS_TUTORIAL.md) starts with
[Tcl and Python transport probes](../plugins/examples-v3/http-check/).
The [lunar sample](../plugins/examples-v3/lune-http/) shows how to check the
JSON fields and surface an explicit local reference on failure. The workshop
uses the simulated `http_response` of a command step.

## Handle a channel JOIN in Python or Tcl

Declare `events.subscribe` in the manifest and grant it when loading the
package. The supported events are `irc.channel.join`, `irc.channel.part`,
`irc.channel.topic` and `irc.channel.kick`, all version 1 for public
channels (`#channel`) where Mediabot has joined. Add the event to `events`.

```json
[{"name": "irc.channel.join", "version": 1, "handler": "welcome"}]
```

The interpreter receives the following JSON on stdin. The field `is_self`
is the integer `1` for Mediabot's own JOIN and `0` for other users. The
script receives the nick without the user's ident or host.

```json
{
  "protocol": "mediabot-script-v1",
  "event": "irc.channel.join",
  "data": {
    "version": 1,
    "channel": "#test",
    "nick": "Élodie",
    "is_self": 0,
    "handler": "welcome",
    "activation": "on",
    "config": {"greeting": "Bonjour"}
  }
}
```

Return the same `actions` response as for a command. A `notice` goes to the
joining nick and a `reply` goes to the channel that received the JOIN.
Both require the corresponding grant. In `observe`, the interpreter runs
in silence. Each queued event belongs to the channel policy revision
active at enqueue. A successful mode change, settings edit or policy reset
immediately releases the queue slots held by older events on that channel.
Events from other channels keep their position. A listener checks the
same revision before each IRC action. Disable and unload cancel
pending interpreter work. A delayed result cannot send IRC output after
Mediabot leaves the channel or changes connection. The [welcome example
and shared fixture](../plugins/examples-v3/join-notice/) work offline with
both languages.

## Handle a channel PART in Python or Tcl

Declare `irc.channel.part` version 1, for example with handler
`report_departure`. The interpreter receives the same data fields as for a
JOIN, with `event` set to `irc.channel.part` and `is_self` set to `0`.
The departure message stays in the core along with the user's ident and host.
Mediabot's own PART is skipped. A `reply` goes to the originating channel
and a `notice` goes to the departing nick, under the corresponding grants.
The [departure watcher](../plugins/examples-v3/part-watch/) shows how to
choose which nick to watch using a channel setting.

## Handle a channel TOPIC in Python or Tcl

Declare `irc.channel.topic` version 1. The interpreter receives the common
channel event fields and `data.topic`. This string contains up to 400
characters after replacing consecutive CR, LF and NUL characters with a
space. The empty string is a topic clear. Set `"topic": ""` explicitly
to test a clear in the workshop. The editor's nick is `data.nick` and
`data.is_self` identifies an edit by Mediabot.

A `reply` goes to the originating channel and a `notice` goes to the
editor's nick under the corresponding grants. The [topic watcher
examples](../plugins/examples-v3/topic-watch/) check for a literal string
configured by channel.

## Handle a channel KICK in Python or Tcl

Declare `irc.channel.kick` version 1. The interpreter receives the common
channel event fields and `data.kicked`, which is the expelled nick.
`data.nick` is the actor that issued the KICK. The reason stays in the
core. Mediabot skips external delivery when it is the actor or the target,
so a delivered KICK has `data.is_self` equal to `0`.

A `reply` goes to the originating channel and a `notice` goes to the
actor's nick under the corresponding grants. The script can request only
these two output actions. The [KICK watcher
examples](../plugins/examples-v3/kick-watch/) filter by the expelled nick.

## Typed channel configuration

`config_schema` accepts at most 32 named fields. Names are lowercase identifiers
and each field declares exactly one of `string`, `integer` or `boolean`.
Strings may use length bounds and an enum; integers may use minimum/maximum;
all types may declare a typed default or be required. Unknown schema properties,
unknown configured values and implicit string-to-number/boolean coercion fail
before plugin code runs. One effective channel configuration is capped at 4096
encoded bytes.

Integer values, defaults and bounds must survive native numeric conversion
without rounding or overflow. Exact signed/unsigned integers remain supported,
and `-0` normalizes to zero. This avoids non-finite or rounded JSON values.

Defaults and operator overrides are normalized by the core. Every invocation
receives a detached snapshot through `config()` and `config_value($name)`; a
plugin cannot mutate the stored policy by changing that snapshot.
`off` policies can be saved and restored before required values are filled in.
Supplied values are validated in every mode. Switching to `on` or `observe`
requires all mandatory values.

## Runtime boundary

Construction receives named arguments only:

```perl
sub new {
    my ($class, %args) = @_;
    return bless { context => $args{context} }, $class;
}
```

The object may implement `start(context => $context)` and
`stop(context => $context)`. Constructors must be side-effect free. `start`
runs only after an explicit enable; `stop` runs before disable or unload.

If an attempted `start` throws, activation rollback also tries
`stop(context => $context)` with the same context, even when `start` did not
return. A plugin's `stop` should tolerate partial initialization. Cleanup is
best-effort: a cleanup exception does not replace the original activation error.
A false hook return without an exception keeps its existing semantics. When no
`start` hook was attempted, this rollback does not add a call to `stop`.

A command handler receives exactly:

```perl
sub command_hello {
    my ($self, $context, $invocation) = @_;
    return $context->reply($invocation, 'Hello.');
}
```

`Mediabot::PluginContext` exposes the plugin identity, capability inspection
and capability-checked services. `Mediabot::Plugin::InvocationV3` exposes only
bounded copies of nick, channel, command, arguments, source and private/public
state. It contains private output sinks that the plugin cannot inspect.
Its `principal()` accessor returns an immutable `PrincipalV3`: authenticated
state, numeric user id, bounded account name, normalized global level and the
current channel level. The core derives those values from the command context;
the plugin cannot recover the mutable user object. Quote writes additionally
require an opaque runtime origin carried only by core-created invocations, so
constructing a lookalike invocation cannot forge a channel or principal.

For public channel commands, `public_argument_text()` joins scalar arguments
with spaces and returns a sanitized copy of up to 512 characters. Private
messages and events return `undef`. The existing `args()` token array retains
its limits of 32 items and 256 characters per item. Text commands such as
`learn` can use the joined copy before applying their own byte limit.

`public_argument_tail()` skips the first scalar argument and joins the
remaining arguments with spaces. It returns an empty string for a missing
payload and `undef` for private messages, events or text exceeding 512
characters. The quote commands `q add`, `q a` and `quote add` use this
accessor so the entire limit is available for the quote. An oversized
quote receives a notice before any write.

The invocation also exposes `activation_mode`, `config`, `config_value` and
`output_allowed`. In `observe` mode the handler executes, but reply/notice sinks
return without writing to IRC. The sink checks current policy again at emission
time, so a late switch to `off` or `observe` revokes output.

Command and job output scopes belong to the exact loaded package instance.
Unloading and reloading the same name does not renew an older invocation's
reply, notice or channel-message permission. Retained command, event and job
callbacks from the removed instance stay inert. A job already executing may
finish its current handler, but a disable or unload during channel fan-out
stops dispatch to the remaining channels. Normal disable/enable of the same
loaded instance retains its existing semantics.

RuntimeV3 also binds each PluginContext service bridge to that exact
registration: HTTP, KV snapshot/commit, quote and factoid reads/writes, and
channel-activity reads. A retained context from an unloaded or failed package
cannot use a later package's services under the same name, even if it still
reports its historical grants. Such calls fail before service delegation with
`service scope is no longer registered`. The scope keeps only a weak reference
to the registration. Current-instance policies, disabled results and normal
service arguments/return values keep their existing behavior.

V3 command teardown tracks the exact CommandRegistry registration created by
its mount. Unload and mounting rollback preserve a later registration at the
same name/source, including a same-label replacement or an alias belonging to
another command. The old saved built-in is restored when the slot is still
owned or vacant; it does not overwrite a successor. Nominal removal and the
historical descriptor forms keep their existing behavior.

Event and job handlers receive equally narrow values:

```perl
sub event_minute {
    my ($self, $context, $event) = @_;
    my $minute = $event->get('minute');
}

sub job_heartbeat {
    my ($self, $context, $job) = @_;
    my $sequence = $job->sequence;
}
```

A job that requests and is granted `irc.channel_message` may emit only to its
own policy channel:

```perl
$context->channel_message($job, 'One bounded autonomous line.');
```

The core re-checks enablement and current `on` policy at emission time, then
uses Mediabot's normal sanitisation, pacing and flood path. `observe` suppresses
the line. The plugin receives no arbitrary target or IRC socket.

`EventEnvelopeV3` exposes `name`, `version`, `occurred_at`, `get` and a
detached `data` copy plus `policy_channel`, `activation_mode` and the typed
configuration snapshot. `JobInvocationV3` exposes `name`, `sequence`,
`scheduled_at`, `fired_at`, `lateness_seconds`, `channel`, `activation_mode`
and the same configuration accessors. Neither exposes a bot, socket, database,
raw IRC message or scheduler object.

The plugin never receives the Mediabot object, `Mediabot::Context`, the raw IRC
message, socket, database handle or configuration object.

API v3 Perl packages are trusted in-process code, not an operating-system
sandbox. The facade prevents accidental coupling and gives the core one policy
boundary; it does not protect the host from deliberately hostile Perl code.
Command failures are contained, logged and emit no IRC output.

## Operator diagnostics

An authenticated Partyline session can inspect API v3 runtime truth without
changing it:

```text
.plugins doctor <name>
.plugins failures <name>
.plugins quarantines <name>
.plugins permissions <name>
.plugins why <name> <#channel>
```

`doctor` compares declared and mounted commands, events and jobs; reports the
lifecycle, policy counts, missing capabilities and number of captured rollback
handlers; then returns one stable state: `inactive`, `limited` or `ready`.
`permissions` shows the requested, instance-granted, effective and missing
capability sets. `why` resolves the current lifecycle and channel policy to
`blocked`, `shadow` or `active`, and states separately whether plugin code runs
and whether IRC output is allowed.

`failures` reports only the newest five records from an in-memory 16-record
ring. Command, event, job and HTTP-callback failures carry a bounded resource
name, policy channel, timestamp, consecutive-failure streak and short
instance-salted SHA-256 fingerprint. Exception text is never present. At most
128 resource states are
tracked per loaded package; excess cardinality is folded into per-kind `other`
buckets. A successful call clears the matching active streak but preserves
recent history.

`quarantines` returns at most the newest ten entries from a separate in-memory
64-entry registry. Each entry contains only its runtime kind, declared resource,
policy channel and integer timestamp. It contains no exception, reason or
configuration value.

These commands return detached scalar reports. They do not print typed channel
configuration values, plugin objects, secrets or service handles. They do not
enable, disable, reload or reconfigure a plugin. Failure history survives
disable/enable within one instance and is discarded on unload/reload. It does
not alter readiness. Quarantine state is summarized by `doctor`; an otherwise
ready package becomes `limited (quarantined_resources)`.

An Owner may isolate or release one exact manifest-declared resource on one
channel:

```text
.plugins quarantine <name> <command|event|http_callback|job> <resource> <#channel>
.plugins unquarantine <name> <command|event|http_callback|job> <resource> <#channel>
```

Both operations are idempotent. The core blocks new work and re-checks the
entry at deferred event/job dispatch, command/job output and HTTP completion,
so a late decision also contains already queued work. Other resources and
channels remain active. Disable/enable preserves the instance registry;
unload/reload discards it. Release never clears failure history. No failure
count or streak invokes quarantine automatically, and there is no bulk reset.
All other mutating Partyline commands retain their existing Owner/Master gates.
See [`PLUGIN_OPERATIONS_V3.md`](PLUGIN_OPERATIONS_V3.md) for the operator view.

## Shared HTTPS service

A package requesting and receiving `http.fetch` may submit a scoped GET through
`PluginContext::http_fetch($invocation, \%request, $callback)`. This is an
asynchronous service: the command handler returns while a core-owned worker
performs DNS resolution and network I/O away from the IRC event loop. The
callback receives an immutable `HTTPResponseV3`, never an HTTP client or
socket.

The service accepts HTTPS on port 443 only. It rejects credentials, fragments,
control characters, loopback, private, link-local, documentation and multicast
addresses. Every DNS result must be public, connections are pinned to the
validated address while preserving TLS hostname verification, ambient proxy
variables are cleared, and every redirect is revalidated. Bounds are two
redirects, ten seconds, 64 KiB and two concurrent requests per plugin.

Successful responses may enter a 128-entry process cache. Its plugin-scoped key
includes the normalized URL, Accept value, body limit and normalized caller TTL,
which is capped at one hour. A zero TTL reads and writes no cache entry; other
live cache policies remain intact. Different TTL policies have independent
entries and expiry, while equivalent explicit/default values share an entry.
These entries still share the same total 128-entry capacity bound. Three
transport, rate-limit or server failures open a 60-second circuit. Failure
metadata is bounded to 128 origins per service instance, shared across plugins.
When a new origin needs room, a closed or expired entry is evicted before an
open one; within each group, the least recently failed origin is reclaimed.
If all entries are open, the oldest failure entry is evicted to admit the new
origin. Successful requests remove their failure metadata. Evicted origins
start a new failure streak on their next request. Disable or unload cancels
owned workers and changes a generation token; even an uncooperative late
completion is discarded.
The current channel mode is checked again before the plugin callback. Observe
therefore exercises fetch and parsing while the invocation sink still suppresses
output.

Only a bounded `Accept` value is plugin-controlled. Arbitrary methods, headers,
cookies, credentials, proxy selection and request bodies are not part of MB746.

## Namespaced repository

A package requesting and receiving `storage.kv` may call
`storage_snapshot($invocation)` and `storage_commit($invocation, ...)`.
Snapshots contain a monotonic revision and at most 64 scalar values. A value is
limited to 2048 encoded bytes. Commits supply `expected_revision` plus bounded
changes/deletes; a stale revision returns `conflict` without writing.

The core writes the entire document through the existing 0600 atomic
temporary-file-and-rename boundary. The plugin sees no pathname or filehandle.
Reads are allowed in `observe` so behavior can be compared, while commits are
suppressed unless current policy is `on`. Repository errors are contained and
counted. This generic state is intentionally small; later `data.<domain>`
facades expose approved domain methods rather than SQL.

An Owner may remove exactly that namespaced document with
`.plugins clearv3data <package>`. The core validates the API v3 package slug
and derives the same bounded internal key used by the repository, including
the hashed form for long names. The action is idempotent, works whether the
package is loaded or unloaded, never prints the path, and cannot remove legacy
v1/v2 storage with the same package slug. Historical `.plugins cleardata`
keeps its legacy namespace and semantics.

## Approved channel-activity reads

MB769 begins the second extraction wave with the distinct
`data.channel_activity.read` capability. It exposes only
`activity_compare($invocation, $left, $right, period => $period)` and
`activity_heatmap($invocation, $nick)`. The current invocation policy supplies
the channel; plugin code cannot choose a second channel, provide SQL or obtain
a database handle.

Comparison accepts two different validated nicknames and either `all` or one
bounded `Nd`, `Nw`, `Nm` or `Ny` period. Heatmap always returns exactly 24
hour buckets. Both operations count only public messages and actions through
the core's existing content-retention scope, merge live/archive aggregates
case-insensitively and fail without returning partial data when the live source
is unavailable.

Results are opaque detached `ActivityComparisonV3` and `ActivityHeatmapV3`
values. Their scalar accessors and copied hashes/arrays reveal only normalized
nicknames, validated period metadata and unsigned counters. Reads are allowed
in `observe`, fail closed in `off`, and expose no write operation.

MB770 adds the inert `channel-activity-v3` package. Its `compare` and `heatmap`
commands use `legacy-public-fallback`: `observe` executes a silent v3 read and
leaves the saved built-in solely visible, while `on` emits the historical
format from detached values and suppresses that fallback. `off`, disable and
unload restore the exact saved handlers. Installation activates nothing.

MB771 retains `channel-activity-v3` on development `#test`. The promotion
grants only `data.channel_activity.read`, `irc.reply` and `irc.notice`, begins
in `observe`, then records one authoritative `on` policy in the core boot
ledger. Restart must restore both commands, the exact grants and zero failures
without changing the already-promoted `quotes-v3` posture. Source activation
remains default-off and production remains untouched.

## Approved factoid reads

MB758 opens the second core-owned domain facade with the distinct
`data.factoids.read` capability. It exposes only three operations:
`factoid_by_keyword`, `factoid_list` and `top_factoids`. The current invocation
policy supplies the channel; a plugin cannot select another channel, submit
SQL or receive a database handle.

Exact lookup returns one immutable `FactoidRecordV3` containing only `id`,
`keyword`, `value`, copied author identity, timestamps and `hits`. Lists expose
at most 60 validated keywords. Top results expose at most 10 detached
`keyword`/`hits` pairs. Keywords and optional glob patterns are limited to 64
characters; `_` remains literal, while `*` and `?` are translated by the core
after SQL wildcard escaping.

Reads are allowed in `observe` and fail closed in `off`. They never increment
the recall counter. Service errors become a neutral `unavailable` result after
bounded logging and metrics.

MB759 adds the inert `factoids-v3` package and first adopts `factoid` and
`factoids` through the saved-handler migration bridge. Disabled and `off` use
the exact historical handlers. `observe` runs the new readers silently before
the historical handler supplies the only visible answer. `on` makes the package
authoritative only for that selected channel, while unload restores the saved
registry entries. MB761 adds `learn` and `forget`. MB762 authorizes one exact
recall-counter mutation. MB763 mounts `whatis`; the unchanged parser-level
`?keyword` shortcut reaches that same handler. Observe keeps the historical
path solely visible and mutating, while on produces one reply and one count.

The supervised activation and rollback sequence is documented in
[`FACTOID_COMMAND_V3_PILOT.md`](FACTOID_COMMAND_V3_PILOT.md).
The accepted one-channel promotion and consolidated evidence are documented in
[`PLUGIN_V3_PROMOTION.md`](PLUGIN_V3_PROMOTION.md).

## Authorized factoid writes

MB760 implements `data.factoids.write` as a capability and core-owned service
distinct from `data.factoids.read`. It exposes only
`factoid_upsert($invocation, $keyword, $value)`,
`factoid_delete($invocation, $keyword)` and, since MB762,
`factoid_recall($invocation, $keyword)`. The current policy supplies the
channel. The runtime-issued invocation supplies the detached principal and a
bounded current IRC nickname for display attribution. Plugins cannot provide
a channel, user id, authorization level, attribution nickname, SQL statement
or database handle, and an invocation without the runtime's private origin is
rejected.

Keywords are normalized lowercase ASCII names of 1–64 characters using the
historical `[a-z0-9_.-]` alphabet. Values are one non-empty line capped at 400
characters and 400 UTF-8 bytes. Upsert resolves the channel inside the core,
binds an authenticated principal's numeric user id or SQL `NULL` for an
anonymous caller, and binds the invocation nickname separately. On duplicate
channel/keyword, only value and `updated_at` change; the original author and
creation time remain intact. The existing community-achievement check runs
from persisted state after a successful store.

Delete first resolves the factoid inside the invocation channel. It requires
an authenticated principal who is the stored numeric author, has global
Administrator level or higher, or has channel level 400. A matching nickname
is deliberately not authorization. The final prepared delete binds both the
resolved factoid id and channel id. Missing factoids return an idempotent
`not_found` result.

MB968 distinguishes failed channel/author reads from confirmed absence. Fetch
exceptions and statement errors fail the service before a mutation can begin.
Deletion returns `deleted` only after an error-free, known affected-row count;
zero affected rows return the existing `not_found` outcome for the resolved id.
If that id disappears or is replaced while deletion is pending, the service
does not delete the replacement by keyword or retry an uncertain operation.
An unavailable row count is a service failure, including when the database
may already have committed the deletion. Driver exception text is not exposed.

All factoid writes require current policy `on`. `observe` returns a suppressed
result before the mutation service, and `off` remains inert. MB762's recall
operation normalizes one bounded keyword and performs one prepared
channel-and-keyword-scoped `COALESCE(hits, 0) + 1` update. It accepts no
counter value, factoid id or caller-selected channel.

For `whatis` and `?keyword`, the core remembers the id from the invocation's
latest exact lookup. A recall of that keyword also checks the id in the
same update. If the row disappeared or was replaced, the result is
`not_found` and the replacement keeps its own count. An unknown row count
is a service error. In either case the command sends the text it already
read once, without retrying the update. Standalone keyword recalls remain
available to plugins with write authority.

MB761 grants `data.factoids.write` to `factoids-v3` and mounts `learn` and
`forget` through the saved-handler bridge. In `observe`, plugin parsing runs
silently, the v3 mutation is suppressed before database access, and the exact
historical handler remains the sole visible and mutating path. In `on`, one
core-authorized upsert or delete becomes authoritative for the selected
channel. Disable, `off` and unload restore the saved handlers. MB762 adds the
distinct recall-counter authority. MB763 mounts `whatis`, while the existing
`?keyword` parser route enters that same registry handler with its quiet
sentinel. Successful on-policy recalls perform one exact read, one core-owned
increment and one bounded channel reply.

## Approved quote reads

A package requesting and receiving `data.quotes.read` may use eight explicit
`PluginContext` methods: `quote_by_id`, `quote_random`, `quote_search`,
`quotes_by_author`, `quote_random_by_author`, `quote_stats`, `quote_count` and
`top_quotes`. Every method also receives the current invocation. The core
derives the database scope exclusively from that invocation's current channel
policy; the plugin cannot name another channel, submit SQL or receive a
database handle.
The service resolves the core's current handle for each operation, so a normal
database reconnect does not leave plugins attached to an obsolete connection.

Search text and authors are capped at 256 encoded bytes, searches accept at
most eight literal words, SQL wildcard characters are escaped, and list limits
range from 1 to 20. Results are immutable `QuoteRecordV3` objects containing
only `id`, `text`, `author`, `author_id`, `created_at` and `hits`. Lists and
hashes returned to plugin code are detached copies.

`quote_count` accepts an optional core-validated `author_match` value of
`exact` or `prefix`. Prefix mode lowercases the supplied author and treats SQL
wildcards as literal characters before adding its own trailing wildcard. It
exists solely to preserve the historical `quotecount <nick>` contract; it is
not a general query interface.

Reads are allowed in `observe` so a migrated command can be compared with its
historical implementation. `off` remains inert. The read service exposes no
add, delete, update or recall-counter operation; merely reading a record does not
change its `hits` value. Database failures are logged and counted by the core,
then returned as `{ ok => 0, error => "unavailable" }` without leaking a query
or driver diagnostic.

## Authorized quote writes

MB753 implements `data.quotes.write` as a capability and service distinct from
`data.quotes.read`. MB754 keeps that boundary and adds the exact
`quote_recall($invocation, $id)` operation needed to preserve historical
ranking. A package that requests and receives the capability may call only
`quote_add`, `quote_delete` or `quote_recall`. The core
supplies both the policy channel and the invocation principal. Plugin-provided
channels, user identifiers, levels, SQL and database handles are not accepted.
The sink also rejects any invocation that lacks the runtime's private origin.

Quote text is a single non-empty line capped at 512 characters and 2048 UTF-8
bytes. Add checks for an existing identical quote on the same channel before a
prepared insert. An authenticated add uses the principal's numeric user id.
An anonymous add binds SQL `NULL`: `0` cannot represent a user while the
column is protected by the `USER` foreign key. Existing installations must
apply `install/migrations/20260921_quotes_anonymous_author.sql` with the MB755
code; fresh installs use the same nullable contract and preserve a quote if
its registered author account is later removed.

Delete first resolves the numeric quote id inside the invocation channel. It
then requires an authenticated principal who is the recorded author, has a
global level of Administrator or above, or meets the existing configured
channel-level threshold. The final prepared delete is constrained by both
quote id and resolved channel id.

For `quote_recall`, one affected row yields `recalled`. Zero rows yield
`not_found` with the requested id, for example when a quote disappears
between display and accounting. Both outcomes carry `ok => 1`. An unknown
or inconsistent row count or a driver error produces `unavailable` at the
plugin boundary. The core records the outcome as `recalled`, `not_found`
or `error` in `mediabot_plugin_v3_data_total`. The `q view` and `q random`
handlers display the quote once and never retry the increment.

Writes require current policy `on`. `observe` returns a suppressed result and
never reaches the mutation service; `off` remains inert. MB753 deliberately
created the boundary without adoption. MB754 grants no capability at startup,
but the `quotes-v3` manifest now requests `data.quotes.write` and declares
`q`/`quote`; actual load, grant, enablement and channel policy remain explicit
operator actions. MB755 changes only the attribution representation required
by that write boundary; it activates no package or channel.

## Reversible quote-read migration

MB748 ships `quotes-v3`, disabled and channel-off by default, initially with
`quotecount`, `topquote` and `halloffame`. MB754 adds `q` and `quote`; all five
use `legacy-public-fallback`. In `observe`, the plugin performs bounded shadow
reads, every v3 mutation is suppressed, and the saved built-in handler remains
the only visible path. In `on`, the plugin owns all five commands for the
selected channel. Switching the channel to `off`, disabling the package or
unloading it restores the old path; unload reinstates the exact saved registry
handlers. See [`QUOTE_COMMAND_V3_PILOT.md`](QUOTE_COMMAND_V3_PILOT.md) for the
observe-first single-channel sequence.

## Versioned events and backpressure

MB743 publishes version 1 schemas for:

- `command.public.observed`;
- `irc.channel.join`, `irc.channel.part`, `irc.channel.topic` and
  `irc.channel.kick`;
- `irc.nick.change` and `irc.user.quit`;
- `scheduler.minute`.

The core maps existing observations into field-whitelisted copies. References,
unknown fields and out-of-range integers are discarded. A plugin must request
and receive `events.subscribe`; otherwise its declared subscriptions remain
inert.

Delivery never runs a plugin handler inside the original EventBus callback.
Each plugin owns one deferred queue capped at 32 envelopes. Drains process at
most eight envelopes per turn. When full, the newest event is dropped and the
loss is logged and counted. Disable or unload clears pending work and
invalidates already deferred callbacks.

Channel-bearing events are delivered only to the matching non-`off` policy.
Global observations such as `scheduler.minute` are fanned out once for each
configured `observe` or `on` channel. Policy and configuration are re-read when
the deferred item drains; switching a channel to `off` revokes queued work.

## Shared jobs

Jobs are declarative, periodic and owned by the core scheduler. A plugin may
declare at most eight jobs. Intervals range from 5 to 86,400 seconds and the
optional first delay ranges from 0 to 86,400 seconds. Core task names use the
`plugin.v3.<plugin>.<job>` namespace and must fit the scheduler's 64-character
limit.

Loading reserves granted jobs without starting them. Enabling starts all owned
jobs transactionally; a failure rolls back already started jobs and the plugin
`start` hook. Disable stops them, and unload removes them. Job exceptions are
contained and recorded without stopping the scheduler. A declared job requires
the requested and granted `scheduler.jobs` capability.

Each scheduler firing fans out one bounded invocation per non-`off` channel.
All channel invocations for a firing share the same monotonic sequence number.
An enabled package with no opted-in channel therefore owns its timer but runs
no plugin job handler.

## Capabilities and activation

Effective permissions are the intersection of what the manifest requests and
what the operator grants. A grant not requested by the manifest is rejected.
MB770 implements `irc.reply`, `irc.notice`, `irc.channel_message`,
`events.subscribe`, `scheduler.jobs`, `http.fetch`, `storage.kv` and
`data.quotes.read`, `data.quotes.write`, `data.factoids.read`,
`data.factoids.write` and `data.channel_activity.read`. Other capability names
remain reserved for later mediated services.

Discovery reads manifests only. Loading is explicit, leaves the package
disabled and mounts silent commands. Enabling is a second explicit operation,
but it still opts in no channel. Channel policy is a separate core-owned gate:

- `off` (default): no command, event or job handler runs;
- `observe`: bounded handlers run and IRC output is suppressed;
- `on`: bounded handlers and granted output may run.

Channel keys use RFC1459 casemapping. Policies are limited to 128 channels per
plugin and may be supplied transactionally at load or changed through
`set_v3_channel_policy`. `reset_v3_channel_policy` removes the override and
returns that channel to `off`.
API v3 remains independent from the historical `plugins.AUTOLOAD` path and
performs no automatic migration. Owner Partyline mutations are instead saved
in a core-owned boot ledger containing only package names, exact grants, typed
policies and enabled state. The ledger is bounded to 64 packages and 1 MiB,
written atomically with mode `0600`, and restored from local packages only.
Programmatic manager calls remain instance-local unless they use the explicit
`*_persistent` operations. A persistent channel policy change or reset
updates the live policy and calls the package hook after the ledger is saved.
If saving fails, the current policy and its in-flight dictionary work stay active.

The programmatic development flow is:

```perl
my @available = $bot->plugin_manager->discover_v3_packages;
my $entry = $bot->plugin_manager->load_package_v3(
    'my-plugin',
    grants => ['events.subscribe', 'irc.reply', 'scheduler.jobs'],
    channel_policies => {
        '#development' => {
            mode => 'observe',
            config => { greeting => 'Hello.' },
        },
    },
);
$bot->plugin_manager->enable('my-plugin');
$bot->plugin_manager->set_v3_channel_policy(
    'my-plugin', '#development', mode => 'on');
```

The Owner-operated flow is also available on Partyline through `discoverv3`,
`loadv3`, `policy` and `resetpolicy`. Successful Owner lifecycle mutations are
persistent: a clean restart restores the validated packages and their exact
last committed posture. A missing ledger loads nothing. An invalid whole
ledger loads nothing and is logged; a failure in one valid package is isolated
while the remaining entries are attempted.

MB772 extends that ownership boundary across an IRC-driven software update.
When `plugins.DATA_DIR` lives inside the rotating release tree, the updater
copies the complete directory only after the bot has stopped and before the
new release is activated. This preserves `.api-v3-runtime-state.json` and the
bounded plugin KV documents together. An absolute external data directory is
left in place; an internal traversal, symlink or collision with candidate
source fails closed. An update therefore no longer turns a valid restart
posture into a missing ledger.

MB778 applies that durable boundary to `playful-v3` on development `#test`.
The exact four grants, enabled lifecycle and `on` policy survive a clean
restart. Six commands and one scheduler job are restored, while typed
configuration leaves `quiet_magic` disabled. Existing ledger packages remain
byte-for-byte equivalent and production remains untouched.

MB781 applies the same persistent boundary to `short-content-v3` on
development `#test`. The package receives only `http.fetch`, `irc.reply` and
`storage.kv`; observe remains silent and write-free, while `on` emits one
bounded scalar and commits one revision through the namespaced repository.
Exact grants, policy and lifecycle survive a clean restart with zero failures.
Source remains default-off and production remains untouched.

MB784 consolidates the accepted five-package production portfolio after the
separate MB782 observe and MB783 promotion gates. Quotes, channel activity,
factoids, playful and short content are persistent enabled/on postures on nbot
`#i/o` with complete permissions and zero failures after restart. This is a
source-only evidence milestone: it grants no new runtime authority, contacts
no production service and leaves the development ledger unchanged. The
authoritative record is
[`PLUGIN_V3_PRODUCTION_PORTFOLIO.md`](PLUGIN_V3_PRODUCTION_PORTFOLIO.md).

MB785 then exercised that boundary through the real authenticated IRC updater.
Nbot moved from `62820dc` to `7db72ea` only after staged syntax and startup
integrity checks. The bot stopped before the internal `plugins.DATA_DIR`
snapshot, systemd restored the new process, and durable status finished
`success/completed`. All five enabled/on postures, the complete plugin-data
tree, the boot ledger and the retained Short Content KV revision survived
exactly with zero failures. MB786 records that acceptance and adds an isolated
end-to-end rotation rehearsal; it does not contact production or grant new
authority. See
[`PLUGIN_V3_UPDATE_ACCEPTANCE.md`](PLUGIN_V3_UPDATE_ACCEPTANCE.md).

`.plugins overviewv3` is a separate read-only view: it reconciles validated
local packages with loaded v3 instances and prints only lifecycle, readiness
and aggregate policy counts. Its output is capped at 64 package rows and never
contains policy configuration values or package paths.

## Reversible built-in migration

An official command may declare `"migration": "legacy-public-fallback"` only
for a public level-0 command that currently resolves to an eligible built-in
registry entry. The protocol name is retained for manifest compatibility; the
main dispatcher no longer owns a legacy table. The runtime rejects every other
replacement.

- disabled or `off`: the saved built-in registry handler answers;
- `observe`: the v3 handler runs with output suppressed, then the historical
  built-in handler answers;
- `on`: the v3 handler owns the command in that channel;
- unload or failed multi-command mount: the exact registry entry is restored.

This bridge exists for measured migrations; new command names must register
normally and cannot use it.

## Compatibility

API v1/v2 execution is unchanged. `v2_adapter_for()` provides a normalized,
read-only descriptor for migration tooling; it does not run v2 code through the
v3 facade and does not expand v2 permissions.


### MB959: bounded external dictionary service

`data.dictionary.read` grants `dictionary_solve($invocation, $letters, $callback)`
and `dictionary_cancel($invocation)`. The core owns the connection to `DICT.DICT`,
indexed parameterized reads, worker cancellation, output bounds and current-policy
checks. The callback receives a detached complete rack result, never a handle,
credential or SQL interface. Policy set/reset also invokes an optional
`policy_changed(context => ..., channel => ..., mode => ...)` package hook.
Dictionary work retains its originating command, word event or scheduled job
for quarantine checks before launch and before callback delivery. Callback
failures use that same resource in the failure ledger; a successful callback
clears its matching active streak without deleting recent failure history.
See [the operator and API details](LONGEST_WORD_PLUGIN.md) and the
[longest-word package](../plugins/longest-word-v3/README.md).

### Bare-word observations and channel collections (MB959 R3)

`irc.channel.word` v1 publishes only single alphabetic public tokens after the
core conversation exclusion barrier. Its handler receives `(context, event,
invocation)`; the extra scoped invocation exposes the authenticated principal,
`observed_at` monotonic receipt time, notices and revocable output authority.
The invocation captures the channel policy generation before it enters the
queue. A first dictionary lookup on that channel uses the same generation,
including after runtime-state restore. Changing the channel policy revokes
older word-event replies and stops older queued words from reaching an
`on` handler in that channel.
Other event handler signatures remain compatible. The event envelope never
contains credentials, a database handle, raw message or hostmask.

`channel_storage_snapshot(invocation)` / `channel_storage_commit(invocation,
expected_revision => N, changes => {...}, delete => [...])` require `storage.kv`.
The current policy selects the channel; the package selects no path. Collections
are separate from legacy small KV: 1,024 entries, 2,048 bytes/value, 2 MiB/document,
locked atomic compare-and-swap, detached snapshots, fail-closed corrupt reads.
Observe can read but cannot write. Owner `clearv3data` clears both namespaces.
The longest-word package demonstrates round receipts, all-time totals and weekly
rankings with this surface. See [its guide](LONGEST_WORD_PLUGIN.md).
