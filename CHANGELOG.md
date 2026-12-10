## [Unreleased] — 3.10dev

### MB1552 — Preserve seconds in reminder snooze confirmations

- Show sub-minute delays in seconds and include remaining seconds for mixed
  durations. Whole-minute confirmations keep their existing format.

### MB1551 — Move conditional reminder cancellation into the repository

- Single and bulk cancellation share a sender-scoped update. The command
  keeps argument validation, notices and audit reporting.

### MB1550 — Stabilize the chronological reminder list

- Show all pending outgoing reminders in creation order, breaking ties by ID.
  The detailed list shares the repository reader used by the short summaries.

### MB1549 — Share the bounded reads for incoming and outgoing reminders

- Route remind show and remind list through the repository, preserving channel
  scope, private notices and the ten-row limit.

### MB1548 — Move the sender quota read into the reminder repository

- Creation uses a repository count across all channels. An unavailable count
  stops creation, while a confirmed zero permits the usual validation.

### MB1547 — Share repository insertion for new and recurring reminders

- Route creation and both recurrence schedules through the same repository
  write. A successful result requires exactly one inserted row.

### MB1546 — Move the post-delivery reminder read into the repository

- Daily and weekly delivery use the repository to distinguish confirmed
  delivery, a missing or non-delivered row, and a failed read.

### MB1545 — Move conditional reminder release into the repository

- Keep claim and release SQL together. Delivery still decides when a refused
  output permits retry and reports whether the release was confirmed.

### MB1544 — Fix the age shown on morning reminder deliveries

- Suppress the elapsed-age suffix when the creation date’s local noon is
  still in the future. The stored timestamp remains visible.

### MB1543 — Mark truncated plugin inventories as partial at collection

- Publish partial coverage and show it in Partyline when the collector reaches
  its 64-package limit and additional API v3 packages remain unexamined.

### MB1542 — Stabilize reminder delivery order for identical timestamps

- Use the reminder ID to break creation-time ties before selecting the 20
  pending candidates. Earlier timestamps still take precedence.

### MB1541 — Skip recurrence checks for one-time reminders

- Complete accepted one-time deliveries without querying their state again.
  Daily and weekly reminders still verify ownership before rescheduling.

### MB1540 — Preserve reminder claim outcomes across database errors

- Continue with the next reminder after a claim error and deliver a confirmed
  claim even if closing its statement raises an exception.

### MB1539 — Show partial plugin coverage in channel diagnostics

- Label the plugin observation as partial when the publisher omits packages,
  including when the channel has no visible plugin rows.

### MB1538 — Track diagnostic publication failures per channel

- Report each channel's first publication failure and rearm its notice after
  that channel recovers, including when other channels continue publishing.

### MB1537 — Keep delayed command replies bound through AntiFlood

- Preserve the worker's IRC delivery context when a channel reply enters the
  flood queue. Discard its remaining lines if the connection or channel
  generation changes before the send.

### MB1536 — Isolate pending reminder reads and claims

- Route JOIN and public-message delivery through the same bounded storage
  read and conditional claim. Interrupted reads discard all candidates.

### MB1535 — Verify channel memory observations across Perl and mbweb

- Exercise shared v3 examples for current, older and extended diagnostic
  publications, including private Partyline values and rendered web output.

### MB1534 — Share the built-in command help catalogue

- Read the same parsed help entries in IRC help and the offline command inventory.
  The inventory reports duplicate names before a later row can hide an earlier one.

### MB1533 — Explain the channel settings behind memory searches

- Show persisted OnThisDay and Factoids values in channel diagnostics and
  explain their roles in the private Partyline report. The web reader shows
  unknown when an older publication predates these two observations.

### MB1532 — Make channel reminders discoverable and explain delivery

- Find remind through help search rappel. Its help shows a delayed reminder,
  the channel event that delivers it, and how to list pending reminders.
- Describe the first scheduled time for daily and weekly reminders as a due
  time, with delivery on a subsequent eligible join or message.

### MB1531 — Help channel members discover saved memories

- Point the help welcome screen to memory, make its entry searchable by
  “souvenir”, and show the command syntax when a member asks for help memory.
  Help social still opens the social category.

### MB1530 — Preserve punctuation inside Markdown link destinations

- Keep Markdown emphasis and cleanup from changing URLs in AI replies on IRC.
  Link labels still support formatting, and escaped URL characters decode once.

### MB1529 — Keep balanced parentheses in Markdown link destinations

- Preserve complete link and image URLs containing parentheses when rendering
  AI replies on IRC, including destinations followed by a quoted title.

### MB1528 — Use consistent pi and tau in the IRC calculator

- Report a domain error for `tan(pi/2)` and `tan(deg2rad(90))`, and
  derive tau from the same pi value used for angle conversion.

### MB1527 — Keep reminders pending when the delivery read is interrupted

- Confirm the complete pending-reminder read before claiming any rows. Close
  the cursor and retry on the next delivery event after a database error.

### MB1526 — Keep complete choices together in IRC history

- Group the five most recent native `!choose history` entries by UTF-8 byte
  budget, keeping each choice that fits on one line intact.

### MB1525 — Reuse cached Open Library titles across apostrophe styles

- Give equivalent title spellings one cache key per language so a change of
  apostrophe does not trigger the cooldown for an already cached book or its details.

### MB1523 — Open 3.10dev and keep updater replies in the right channel

- Start the timestamped development line on `master` after stable 3.9.
- Cover 3.10dev in Debian 13 CI with a non-publishable 3.11 rehearsal.
- Keep IRC update progress and completion in the originating channel for all
  four supported channel prefixes. Private commands still receive notices.

## [3.9] — 2026-12-07

### MB1522 — Freeze the Mediabot 3.9 release source

- Add the original 3.9 banner to the README and release page.
- Align release notes, installation instructions and command inventory with 3.9.
- Keep the historical 3.7 publisher test entry point available.

## MB1521 — Prepare GitHub publication for stable 3.9

- Add a publisher scoped to the annotated 3.9 tag and require both green CI
  workflows on its exact commit before opening a release draft.
- Verify the six uploaded files before making the release public. Keep the 3.7
  publisher covered by the same offline tests and prepare English and French
  download and upgrade notes.

## MB1520 — Deploy the reviewed stable tag and commit

- Stage a stable release before shutdown and require its exact approved SHA.
- Serialize installs and restore the previous checkout if activation cannot move the new tree into place.

## MB1519 — Qualify the 3.9 candidate against stable 3.7

- Exercise the stable 3.7 database upgrade from 3.9 rehearsal and final-shaped
  archives, including existing RSS state, restore and reapplication.
- Record the release gates for the updater, IRC, external services, mbweb and plugins.

## MB1518 — Take a first plugin from a starter to your own test

- Add an English and French entry point with a reusable workspace, a first
  command alias, a fixture for public delivery and observe mode, and a route
  to the Perl, Python and Tcl labs.

## MB1517 — Give each plugin language its own workshop

- Add dedicated Perl, Python and Tcl workshops in English and French.
- Document the package layout, manifest, external JSON protocol and test fixtures with a traced command.
- Link the new entry points from the README and developer toolkit.

## MB1516 — Check a received plugin ZIP in one command

- Add `--check-bundle` to validate and replay a trusted archive in a temporary workspace.
- Let `--report` capture the archive digest, fixture results and attempted steps on success or failure.
- Show how to verify the exact handoff file and retain the result in CI in both Icebreaker tutorials.

## MB1515 — Share a plugin and its tested scenarios

- Add `--pack` to test the selected package files in a clean workspace and publish a ZIP with file checksums.
- Add `--unpack` to verify and import the ZIP for review, then show the exact command to replay its tests.
- Walk through handing off the Icebreaker plugin and recorded dialogue in the French and English lab.

## MB1514 — Take a first plugin from a working starter to an IRC trial

- Add `--start` to create a working Perl, Python or Tcl package, run its tests, record its first offline conversation and replay it.
- Add `--ready` to check the package and an optional extra fixture before printing a development IRC plan.
- Make the guided path the entry point of the bilingual Icebreaker lab and link it from the project README.

## MB1513 — Rehearse IRC dialogue and turn it into a test

- Add an offline `--chat` console for running a plugin's public commands with simulated channel settings and callers.
- Record a session as a replayable fixture. The bilingual labs walk through real channel replies, private notices, silent modes and a stateful example.

## MB1512 — Build an IRC icebreaker in the plugin workshop

- Generate and verify a conversation-card plugin in Perl, Python or Tcl with the `icebreaker` template.
- Walk through a failing test, a new topic, channel defaults and a development IRC trial in French and English.

## MB1510 — Create and verify a first plugin in Perl, Python or Tcl

- Run a generated API v3 fixture offline with `--create --verify`.
- Walk through editing the handler, rehearsing one command and updating the expected JSON replies in both languages of the tutorial.

## MB1509 — Save a Workshop report on success or failure

- Record the selected range, attempted steps and expected and captured IRC replies as JSON.
- Keep the original test diagnostic and failing exit status after saving the report.
- Document and verify retaining a report in a CI job.
- Wait for observed timer and job activation in the lifecycle regression fixture.

## MB1508 — Find and replay numbered workshop steps

- List API v3 fixture steps without loading the plugin.
- Replay through a chosen step while retaining previous state and assertions.
- Document the diagnosis of a failure around a simulated restart.

## MB1507 — Rehearse channel events and record playable workshop fixtures

- Rehearse a single channel event with the same dispatch and policy checks as a fixture.
- Use `--record` to create a one-step command or event fixture without replacing an existing file.
- Document and verify the journey from one simulated JOIN to a replayable test.

## MB1506 — Rehearse one plugin command and capture a fixture step

- Run an API v3 public command with `--try` and capture the outcome and IRC replies in JSON.
- Accept a command request file with simulated role, channel settings and managed HTTPS input.
- Walk through reviewing the captured result and turning it into an offline test.

## MB1505 — Generate and inspect HTTPS workshop packages

- Generate default-off Tcl and Python HTTPS examples with a manifest and an offline fixture.
- Inspect an API v3 package's manifest without loading plugin code.
- Document development, testing and IRC diagnosis in English and French.

## MB1504 — Ship reusable Tcl and Python HTTPS exercises

- Add independently activated HTTPS probes, offline fixtures and bilingual tutorials.
- Replay a small published lunar JSON sample and label the local reference on failure.
- Show the Lune cache and bundled calendar coverage with an offline status command.

## MB1503 — Supply managed HTTPS data to external plugin commands

- Allow public Tcl and Python commands to declare a fixed HTTPS GET with
  the `http.fetch` grant and receive a bounded response in `data.http`.
- Add a shared offline fixture for the two fixed-date USNO sample packages.

## MB1502 — Document the first deployment of the Tcl lunar plugin

- Add English and French tutorials covering the command JSON, offline tests,
  outage fallback and activation on one development channel.

## MB1501 — Explain API v3 plugin execution and release mismatches

- Report plugin configuration and observed execution separately in Partyline.
- Show fixed failure reasons and flag differences between the boot and installed releases.

## MB1500 — Keep lunar commands available during USNO outages

- Fall back to the bundled 2026–2027 USNO calendar when a live refresh fails.
- Delay repeated provider attempts after a failure and report the failing refresh step to operators.

## MB1499 — Add a Tcl plugin for the next lunar phase

- Add `!lune [pleine]` and `!moon [full]` using USNO lunar phase data.
- Cache validated phase forecasts locally and cover English, French and outage behavior offline.

## MB1498 — Preserve word boundaries in Open Library excerpts

- Keep paragraphs, line breaks, headings and list items separated in `!book details` and `!livre détails`.
- Remove inline formatting while preserving the original words.

## MB1497 — Exclude future speech from active and streak

- Keep future-dated speech out of active counts and the hourly silent-nick comparison.
- Ignore future speech in streak history and rank while preserving activity at the current database timestamp.

## MB1496 — Assert intermediate workshop batch results

- Add a `checkpoint` action for cumulative handler counts, refusals and captured IRC replies.
- Identify the exact checkpoint when an intermediate result differs.

## MB1495 — Drain pending plugin work within a workshop batch

- Add a `drain` action that processes the current event queue and waits for active interpreters.
- Keep reply and counter assertions cumulative across the batch.

## MB1494 — Assert event queue admission in workshop batches

- Add optional `expect` values `queued`, `dropped` and `ignored` to batch event actions.
- Diagnose the exact event when its queue admission differs from the fixture.

## MB1493 — Assert command admission in workshop batches

- Add optional `expect` values `accepted`, `denied` and `package_busy` to batch command actions.
- Diagnose failures at the numbered action using command authorization and interpreter admission counters.

## MB1492 — Rehearse public commands and events in the same workshop batch

- Allow public commands to run under the current channel policy inside an `event_batch`.
- Check shared interpreter admission, late command output and recovery in the offline workshop.

## MB1491 — Exercise replies from running event scripts in the plugin workshop

- Add `start_event` to dispatch one queued Python or Tcl event before reading the interpreter's result.
- Extend the TOPIC fixture to check response suppression, cancellation on a policy edit and recovery with fresh settings.

## MB1490 — Simulate IRC departures and disconnects in workshop event batches

- Add `part` and `disconnect` actions for Python and Tcl event fixtures.
- Check that stale work skips interpreter admission and fresh events run after a rejoin.

## MB1489 — Replay channel event batches in the plugin workshop

- Add an offline fixture step that publishes events and applies channel policy edits before the deferred queue drains.
- Check completed handlers, queue drops, interpreter refusals and IRC replies in one step. Ship a shared Python and Tcl example.

## MB1488 — Release stale external plugin event slots on policy changes

- Remove pending events for the affected channel after a successful policy change or reset.
- Preserve the order and scheduled delivery of events from other channels.

## MB1487 — Bind external command replies to their IRC session and policy

- Check the originating transport, channel membership and policy revision before each IRC action from a Python or Tcl API v3 command.
- Simulate joined channels for external commands in the offline workshop.

## MB1486 — Bind external events to their channel policy revision

- Check the policy revision captured at enqueue before starting an API v3 event script and before delivering each action.
- Share the channel revision with native dictionary invocations. A successful policy change invalidates pending events for that channel. A rejected write preserves the current revision.

## MB1485 — Generate templates for all four external channel events

- Add `part`, `topic` and `kick` templates for Python and Tcl. Each generated package includes its handler, manifest, offline scenario and setup instructions.
- Add `--list-templates` to show resources, languages and grants for command and event templates.

## MB1484 — Deliver API v3 KICK events to Python and Tcl

- Add `irc.channel.kick` version 1 for joined channels with separate actor and expelled nicks. Keep the reason in the core and skip KICKs involving Mediabot.
- Use the event catalogue for the external event allowlist and field projection. Add Python and Tcl examples with a shared offline scenario.

## MB1483 — Deliver API v3 TOPIC events to Python and Tcl

- Add `irc.channel.topic` version 1 for joined channels with a normalized topic field and an empty string for topic clears.
- Accept TOPIC events from the current IRC transport and include Python and Tcl topic watchers with a shared offline scenario.

## MB1482 — Deliver API v3 PART events to Python and Tcl

- Add `irc.channel.part` version 1 for users leaving a channel where Mediabot remains joined. External handlers receive the scoped nick and channel, with the departure message kept in the core.
- Add Python and Tcl examples that report the departure of a configured nick, with a shared offline scenario.

## MB1481 — Generate JOIN plugins from the API v3 workshop

- Add `--create NAME --template join` for Python and Tcl, with a default-off manifest, editable handler, self-contained offline scenario and development-channel walkthrough.
- Reuse the published JOIN example sources and fixture for generated packages.

## MB1480 — Add API v3 JOIN handlers for Python and Tcl

- Deliver `irc.channel.join` version 1 for joined public channels to external plugins that have been granted `events.subscribe`.
- Share interpreter limits and admission metrics with commands, and bind JOIN replies and notices to the originating channel and nick.
- Add Python and Tcl welcome examples, a shared offline scenario and operator documentation.

## MB1479 — Install Tcllib for offline CI validation

- Install and verify the Tcl dependencies of the published API v3 tutorial before the complete offline suite.

## MB1478 — Report API v3 script admission refusals

- Count Python and Tcl command refusals separately for package saturation, bot-wide saturation and runtime shutdown.
- Preserve the existing process limits and keep refusals out of the command failure ledger.

## MB1477 — Teach a first API v3 plugin in three languages

- Add the same channel-link command in Perl, Python and Tcl, with one offline scenario for all three variants.
- Run the published examples in the workshop test suite and add matching English and French tutorials.

## MB1476 — Measure first appearances from their stored timestamps

- Calculate the age in `when` from the exact database timestamp of the earliest live or archived appearance.
- Preserve the displayed date and message count when age data is missing, invalid or in the future.

## MB1475 — Confirm the daily birthday lookup before publishing

- Treat an interrupted birthday query as a failed read, even after it has returned some results.
- Log failed reads in either DBI error mode and publish greetings only after a complete lookup.

## MB1474 — Resolve IRC-equivalent names in duel stats

- Read the current channel's duel record through the advertised IRC casemapping when the stored spelling is unambiguous.
- Prefer exact stored names and keep historical records separate.

## MB1473 — Read complete RSS and Atom text elements

- Keep the article URL when an RSS item also contains a self-closing Atom link.
- Match exact, paired text tags so similarly named extensions cannot replace feed or article titles.

## MB1472 — Keep complete dice rolls together in IRC history

- Pack native `roll history` replies between complete entries using the IRC byte budget.
- Share the history packing with Playful v3 and preserve newest-first order.

## MB1471 — Confirm complete Trivia score reads

- Report interrupted reads of `trivia leaderboard` and `trivia myscore` as private database errors.
- Use the same DBI read boundary for `triviatop` while keeping the existing queries and replies.

## MB1470 — Confirm reminder inserts before reporting success

- Report a failed `!remind` insert privately in either DBI error mode, including when no row was affected.
- Log unconfirmed daily and weekly recurrence writes while continuing to deliver other reminders.

## MB1469 — Show single temperature bounds in forecasts

- Display a valid daily minimum or maximum when the other temperature is unavailable.
- Label the measurement in French or English and keep rejecting inverted ranges.

## MB1468 — Validate quote view and delete arguments before lookup

- Require one ASCII decimal quote ID in `q view` and `q del`.
- Reject extra arguments before a lookup, recall count update or deletion, and report the correct delete shortcut.

## MB1467 — Round poll percentages consistently

- Use the same rounded percentages in the live tally, status, closing announcement and results.
- Compute shares from ballot counts for ordinary polls and weighted scores for weighted polls.

## MB1466 — Prefer exact titles in Open Library lookups

- Match complete titles before shortening them for IRC, ignoring case, Unicode composition and apostrophe style.
- Use the exact work for details when it appears in the search response. Keep the provider's first valid result as the fallback.

## MB1465 — Apply the wordcount cap across live and archived history

- Keep the 50,000 highest message IDs across both history tables before counting words.
- Preserve streaming for `!wordcount all` and complete totals for the activity rank.

## MB1464 — Report database failures in dynamic command help

- Distinguish unavailable command data from an unknown command in `!help` and `!showcmd`.
- Keep the stored command details visible when only the author lookup fails.

## MB1463 — Resolve accented built-in names in help

- Reuse the dispatch name normalization for `!help prévisions`, `!help météo`, and other accented built-in names.
- Preserve the original lookup key for dynamic commands.

## MB1462 — Show more Open Library book details

- Include median page count and catalogued edition count when available.
- Add `!livre détails <titre>` and `!book details <title>` for a short catalog summary excerpt and subjects.

## MB1461 — Look up books on Open Library

- Add the bilingual public commands `!livre` and `!book`.
- Show one matching work with its catalog link. Cache searches and limit requests to the public API.

## MB1460 — Name the region below the ISS

- Resolve the last reported coordinates to a country or territory and continent, or a marine area.
- Bundle Natural Earth geographic data so the command needs only the existing ISS request.

## MB1459 — Look up the International Space Station

- Add `!iss` with a timestamped position, altitude, speed and OpenStreetMap marker.
- Fetch Where The ISS At data in a bounded worker and reject stale readings.

## MB1458 — Harden Open-Meteo commands and add a French forecast shortcut

- Add `!prévisions` on +Weather channels and keep provider attribution on data lines.
- Preserve valid forecast values during partial outages and reject misaligned daily data.
- Invalidate channel setting cache entries across spelling case after a successful update.

## MB1457 — Bring daylight and forecasts together

- Add an English `daylight` command and natural French sunrise and sunset labels.
- Add two-day Open-Meteo forecasts to `weather forecast` and `meteo previsions` on +Weather channels.
- Share geocoding, worker limits and attribution. Apply the existing Weather setting to cached comparison as well.

## MB1456 — Compare daylight in two cities from IRC

- Add `!lumiere` for local sunrise, sunset, daylight duration and the change tomorrow.
- Accept one city or compare two cities on the same local date using Open-Meteo.

## MB1455 — Report unavailable DansTonChat searches accurately

- Report temporary unavailability when all search attempts fail in `dtc` and `bashfr`.
- Preserve successful fallback results and the existing empty-result reply after a successful search.

## MB1454 — Rank only nicks with achievement unlocks

- Keep profiles with zero unlocks out of `achievements top` in database and JSON storage.
- Show the existing empty-leaderboard message when nobody has unlocked an achievement.

## MB1453 — Report failed random quote reads accurately

- Report count and draw failures privately instead of treating them as an empty quote database.
- Ask for a fresh draw if the selected row disappears. Preserve recall counters and the last successful draw until a quote is read.

## MB1452 — Reject extra arguments when deleting a personal note

- Reject commands such as `notes del 2 1` before loading or deleting notes.
- Preserve deletion by one displayed index and the existing `notes del` shortcut.

## MB1451 — Reuse weather data for spaced country qualifiers

- Normalize `City, CC` and `City CC` to the same lookup and cache key.
- Use the same cache entry in `weather compare` and `meteo compare`.

## MB1450 — Accept uppercase French separators in choose

- Match `ou` regardless of case in the native `choose` command, as Playful already does.
- Keep pipe-delimited labels intact and preserve weighted draws and recall.

## MB1449 — Report channel registry read failures accurately

- Show a database error when `chanlist` cannot read the complete channel registry.
- Preserve the empty-list reply, result counts and pagination after a successful read.

## MB1448 — Prefer titled movies and series in TMDB search

- Skip untitled search results when a later movie or series has a localized or original title.
- Preserve TMDB ranking among titled results and keep the first partial result as the final fallback.

## MB1447 — Keep future-dated messages out of last

- Apply the current database time as an inclusive cutoff before each live and archive query limit.
- Keep the requested number of eligible messages and their existing chronological order.

## MB1446 — Keep one Trivia session across channel case changes

- Share active rounds, pending requests and recent questions when a channel name differs only in letter case.
- Keep the original reply target and allow another spelling to answer, show the score or stop the current game.

## MB1445 — Keep Trivia session scores across nickname case changes

- Count points under the same nickname identity in the session scoreboard and persistent leaderboard.
- Keep the first scoreboard spelling and use the current spelling when announcing a correct answer.

## MB1444 — Update live network totals from complete LUSERS 251 replies

- Use the same user and server counts as the JSON exporter for singular and positional replies.
- Preserve legacy partial replies and the priority of a later global 266 reply.

## MB1443 — Keep Partyline karma lookups scoped to the requested channel

- Accept all four IRC channel prefixes in `.karma <nick> <channel>`.
- Show usage for malformed channel arguments and list global scores when the channel is omitted.

## MB1442 — Report failed Partyline .seen reads accurately

- Show a database error if an exact-nick or wildcard lookup fails.
- Display results only after the full SQL cursor is read, including when DBI raises an exception.

## MB1441 — Exclude RSS stories by channel regexp

- Add `rss exclude add/list/del` to filter automatic RSS and Atom announcements by title or source URL.
- Evaluate exclusions before selecting articles or using pacing slots, including pending articles on HTTP 304.
- Add the optional RSS_EXCLUSION migration. Existing feeds keep working before the migration is applied.

## MB1440 — Enable explicit karma votes and graphs on all IRC channel types

- Use the shared IRC channel check for explicit votes and the seven-day graph.
- Verify channel-scoped scores, stored vote history and graph output for `&`, `!` and `+` channels.

## MB1439 — Identify RSS and Atom feeds from their XML root

- Keep RSS articles readable when comments or article descriptions quote an Atom tag.
- Preserve namespaced Atom and RDF roots and reject feeds nested inside HTML pages.

## MB1438 — Keep Longest Word weekly scores available across DST gaps

- Calculate the 52-week window with local calendar dates so nonexistent clock times cannot block score saves or weekly rankings.
- Verify round completion and both sides of the retention boundary for Paris and New York.

## MB1437 — Start Longest Word games on Unicode IRC channels

- Encode the game identifier as UTF-8 before hashing it.
- Verify opening draws, scores and records on a Unicode channel through the IRC command registry.

## MB1436 — Restore API v3 packages with unconfigured off channels

- Allow an off channel to retain an incomplete configuration across restart.
- Continue validating supplied values in all modes and require complete configuration in on and observe.

## MB1435 — Keep API v3 channel work active when policy saving fails

- Apply persistent channel policy changes and resets after the boot ledger is saved.
- Preserve the active channel policy, dictionary requests and plugin state when the save fails.

## MB1434 — Keep the API v3 word-event policy epoch stable through lookup

- Let the first dictionary completion send its reply on newly configured and restored channels.
- Invalidate queued word events for the channel whose policy changes.

## MB1433 — Add runnable Perl, Python and Tcl API v3 examples

- Provide a native channel counter, a Python estimator with typed configuration and a Tcl help desk notice.
- Demonstrate scoped storage, simulated restart and the on, observe and off modes with offline fixtures.

## MB1432 — Verify expected plugin failures in offline API v3 fixtures

- Match one new command, event or job failure by resource, channel and literal diagnostic fragment.
- Continue matched steps through the usual reply and storage checks so fixtures can demonstrate recovery.

## MB1431 — Exercise API v3 plugin activation and deactivation offline

- Add fixture steps that disable and re-enable a loaded package with the native lifecycle hooks.
- Verify that commands, queued events and periodic ticks are suppressed while disabled, then exercise their recovery in the same instance.

## MB1430 — Exercise simulated plugin restarts in API v3 fixtures

- Save and restore the native runtime state around a plugin unload, then continue with a new instance in the same scenario.
- Verify persisted policy, grants and data across restart and exercise the remounted commands, events and jobs.

## MB1429 — Assert plugin storage in offline API v3 fixtures

- Give every workshop run a fresh temporary data directory and let fixtures request the native storage capability.
- Compare revisions and values after command, event and job steps for global and channel repositories.

## MB1428 — Test periodic API v3 jobs offline

- Run one native scheduler tick per workshop job step, with explicit channel policies and captured output.
- Check inactive channels, observe mode, grants, job errors and isolation from real timers in a mixed fixture.

## MB1427 — Test channel events in offline API v3 fixtures

- Run versioned channel events through the native bus and deferred queue, alongside command steps in the same fixture.
- Check subscriptions, activation and handler failures, and provide a Perl example for joins and public words.

## MB1426 — Assert access decisions in offline API v3 command fixtures

- Test public commands and aliases with synthetic guest, signed-out and identified callers through the registry's regular authorization gate.
- Assert explicit access denials separately from silent execution in observe mode and inactivity in off mode.

## MB1425 — Exercise API v3 plugin commands with offline fixtures

- Generate an editable command fixture with Perl, Python and Tcl API v3 packages.
- Compare captured replies and notices in the native registry and report runtime errors even in silent cases.

## MB1424 — Run Python and Tcl commands in API v3 packages

- Generate default-off API v3 packages in Perl, Python or Tcl with the plugin workshop.
- Run Python and Tcl public commands through the bounded asynchronous script runtime, with typed channel settings and capability-checked IRC replies and notices.
- Cancel pending script commands on channel policy changes, disable, unload and shutdown.

## MB1423 — Create and test Perl, Python and Tcl script plugins

- Generate a script, API v2 sidecar and editable test fixture from the plugin workshop.
- Run fixtures through the native registry, event bus and action runner with captured IRC output and disposable plugin storage.

## MB1422 — Validate author-edited API v3 packages offline

- Add an offline workshop command that loads an edited package disabled through the native runtime and reports mounted resources under explicit test grants.
- Validate scaffold manifests with the runtime validator before creating a package directory.

## MB1421 — Deliver long choices and choice history in Playful v3

- Keep `!choose`, `!choose last` and `!choose history` replies within the plugin's 400-byte UTF-8 budget.
- Preserve the five most recent choices in order and group complete labels when they fit.

## MB1420 — Allow quote rankings on all supported IRC channel types

- Make `!topquote` and `!halloffame` accept `!` and `+` channels in the built-in commands and Quotes v3 plugin.
- Keep the private usage notice for non-channel targets.

## MB1419 — Pick the newest dated article for paced RSS announcements

- When a paced poll discovers multiple new articles, use their publication timestamps with explicit timezones to select its candidate.
- Preserve feed order for equal or unusable dates. Keep the first poll silent and preserve the usual order on unpaced channels.

## MB1418 — Keep linkless RSS entries out of announcement slots

- Store entries without article URLs for deduplication while reserving announcement slots for linked articles.
- Skip older linkless records in standard and paced queues, including on HTTP 304 responses. Count only linked pending entries in feed summaries.

## MB1417 — Exclude future-dated speech from monthstats

- Bound the single-nickname and comparison charts to the database's current time.
- Keep messages and actions logged at the exact cutoff eligible.

## MB1416 — Enforce the 60-second Quotegame deadline

- Measure the round from one fractional start time and reject answers at or after the deadline, even when the countdown callback is still pending.
- Keep timely points and winner announcements. Close the round once and retire its timer on expiry.

## MB1415 — Keep MetaAI responsive while video previews load

- Release the answer slot as soon as the answer and source links are delivered. Optional preview work can finish independently.
- Cancel a pending preview when a newer question is admitted in the same channel or its conversation is forgotten. Keep late callbacks from affecting the new answer.

## MB1414 — Preview YouTube videos cited by MetaAI

- Show a separate YouTube preview after the source line, including after a long IRC answer. Resolve shortened citations by their original video URL and preview duplicates once.
- Use the existing YouTube metadata format and fall back to oEmbed when no API key is configured. Unavailable previews leave the delivered answer and source links usable.

## MB1413 — Preserve useful MetaAI search excerpts

- Keep a search excerpt when page extraction finds no terms from the query or loses terms already present in the excerpt. Relevant extracts can still replace the excerpt with fuller evidence.

## MB1412 — Route IRC banter without unrelated sources

- Send recognizable teasing, feedback and untargeted requests for help to the conversational route. Keep explicit verification and factual questions on the research route.
- Report insufficient evidence briefly without displaying or remembering an unrelated link. Allow synthesis providers to return empty citations for that outcome.

## MB1411 — Recall the sources used in the previous MetaAI answer

- Replay the verified links that were delivered in the last substantive reply in the channel. A brief acknowledgement can follow the reply before the request for sources.
- Ask what to verify when the reply has no saved sources. Keep source requests with a stated topic on the research route.

## MB1410 — Keep MetaAI's conversational follow-ups on topic

- Retain a single live room nickname across acknowledgements and repeated short follow-ups. Stop at the latest substantive turn.
- Ask for clarification locally when a bare pronoun question has no prior subject or several plausible room nicknames. Keep forced research available.

## MB1409 — Ground MetaAI in the IRC conversation

- Resolve mentioned nicks against the addressed channel's current nicklist and carry one live referent into a short follow-up.
- Give questions about those participants the conversational voice and keep independent factual and explicit source requests on the research route.

## MB1408 — Style every MetaAI source link

- Use the same light blue and underline for direct URLs, verified aliases and original URLs after shortening fails.
- Compact site labels when needed to keep complete links within the IRC byte budget.

## MB1407 — Decode Morse in Playful

- Add `!morse -d` for the plugin's Morse alphabet, using spaces between letters and slashes between words.
- Keep text encoding as the default.

## MB1406 — Send complete Morse conversions

- Pass the full native Morse reply to the IRC sender for normal line wrapping.
- Split long Playful Morse replies between symbols, preserving all encoded text and word separators.

## MB1405 — Exclude future activity from radar

- Limit the live diagnostics and calendar history to messages at or before the database clock.
- Ignore future-dated votes in the one-hour karma summary. Keep messages at the exact cutoff eligible.

## MB1404 — Keep dice replies within their output budget

- Normalize padded dice notation before displaying or recording a roll.
- Split the Playful plugin's history replies between complete rolls when a single line exceeds the UTF-8 byte budget.

## MB1403 — Keep all remaining quotes eligible after a deletion

- In the native q random command, exclude the previous pick only when it still exists in the channel and another quote is available.
- Verify that the highest remaining quote ID can be drawn after the previous pick is deleted. Preserve single-quote repeats and empty-channel replies.

## MB1402 — Validate stored dates before birthday observance

- Share Gregorian validation between the upcoming birthday list and daily announcements. Malformed values and impossible full dates no longer trigger a birthday.
- Keep month/day-only dates and celebrate valid February 29 birthdays on February 28 in non-leap years.

## MB1401 — Exclude future-dated activity from yearbook

- Bound the annual history and community counters to one instant captured when the command starts, in addition to the calendar-year range.
- Apply the cutoff to live and archived messages, activity peaks, quotes and factoids. Include entries at the cutoff second.

## MB1400 — Exclude future-dated messages from onthisday

- Bound both the default and explicit-date anniversary queries to rows before the database's current day, across live history and archives.
- Keep past dates from the current year eligible. An explicit month/day earlier this year can no longer admit matching rows from future years.

## MB1399 — Require a complete channel history read for recap

- Return the existing private database error on a failed channel log prepare, execute or fetch in both DBI error modes.
- Finish the cursor and discard partial rows before producing recap statistics or calling the AI backend.

## MB1398 — Order same-second co-presence messages by log ID

- In compat, order equal timestamps by ascending channel log ID before counting adjacent exchanges. The score and pair count now follow message order when several entries share a second.
- Keep the existing 90-day window and inclusive five-minute gap, and cover different row orders in the native compatibility case.

## MB1397 — Preserve quote repeat protection across case changes

- Share the previous random quote across letter-case variants of the channel in q random and of the channel and author filter in quote.
- Keep different channels and author filters independent. Exercise both public commands through the native registry with deterministic draws.

## MB1396 — Validate and report the effective karma time window

- Use one duration parser for karmainfo, karmadiff and karmadiff all. Reject malformed durations privately before reading the vote log.
- Display the effective one-hour or 30-day limit when a request is clamped. Keep existing defaults and include votes at the exact cutoff.

## MB1395 — Report conversion underflow instead of displaying zero

- Reject nonzero input that rounds to zero during parsing and nonzero linear conversions that round to zero after scaling.
- Preserve zero input, representable subnormal values and valid temperature conversions to zero. Report the existing private range error without a success audit.

## MB1394 — Pick the latest same-second event in seen

- Break timestamp ties by channel log ID in both history sources and when merging their results. Scoped activity and global quit lookups now follow the same order.
- Verify same-second live and archive events, cross-source ties, and channel isolation through the existing native seen scenarios.

## MB1393 — Preserve deadline-like text inside reminders

- Read only the leading scheduling metadata in reminder delivery, listing and snooze. An inline `[at:...]` stays in the message and cannot delay delivery.
- Preserve ordinary, urgent, daily and weekly layouts, including snoozed occurrences, and test literal tokens across storage, display and recurrence.

## MB1392 — Keep valid LUSERS replies after an expired sample

- Discard an expired or future-dated sample before handling a valid reply. A standalone 255 or 266 can start a new sample without inheriting old counts.
- Cover the inclusive 20-second boundary, clock rollback and both fallback replies through the existing network statistics scenario.

## MB1391 — Apply the same minimum quote length across languages

- Count characters when selecting a Quotegame prompt. UTF-8 accents, CJK characters and emoji can no longer make a quote shorter than 20 characters eligible.
- Verify the 19- and 20-character boundaries in the existing native game scenario, including the public reply and timer state.

## MB1390 — Respect the poll deadline in pollstop

- Report an overdue poll as expired and keep all ballots available to pollresult. Expiration leaves manual closure metrics and audit entries untouched.
- Preserve manual closure at the exact deadline and verify both ordinary and weighted polls through the public command registry.

## MB1389 — Compare complete weather locations from the cache

- Let weather compare and meteo compare use `|` to separate multiword locations. Keep the two-word syntax and explain the separator in a private notice for ambiguous input.
- Apply the same location normalization to cache lookups and weather fetches, including space-separated country codes. Comparison still uses cached data only.

## MB1388 — Establish the RSS baseline only after reading a feed body

- Fetch new feeds without conditional validators and record an initial HTTP 304 as a poll error. The first accepted body still stores existing articles silently.
- Keep conditional requests and retries of pending articles for established feeds. Cover the initial failure and recovery with the HTTP parser and a native SQLite repository fixture.

## MB1387 — Require a complete read before publishing Trivia rankings

- Handle prepare, execute and fetch failures in triviatop before rendering the leaderboard. Incomplete rows now yield the existing localized database error.
- Release the statement in both DBI error modes and test recovery on the same handle through the native command registry.

## MB1386 — Rank streak activity using speech and the channel timezone

- Use public messages and actions and count their channel-local dates in the optional streak rank.
- Key the rank cache by timezone so a channel timezone change refreshes the comparison even when the user's streak length is unchanged.
- Cover presence-only peers and messages around midnight through the native command registry.

## MB1385 — Give moved history rows one slot in last

- Collapse matching live and archive copies before applying the merged limit in last. A message moved between source reads no longer takes two slots.
- Preserve distinct rows with repeated text and rows with a reused ID but a different timestamp or text. Exercise an actual archive move between the source reads in the native regression.

## MB1384 — Order same-second messages consistently in last

- Break timestamp ties by channel log ID in each source before limiting rows and again when merging live and archive results.
- Cover single-message and multi-message requests with equal timestamps in the real command registry, including the output order and existing channel and speech filters.

## MB1383 — Keep presence events out of monthly message charts

- Count public messages and actions in both monthstats modes, matching the other message-activity commands. Joins, parts, quits and channel changes no longer inflate bars or produce presence-only months.
- Extend the existing native activity scenario to check mixed-case names, action counts and presence-only results alongside channel scope and the rolling date filter.

## MB1382 — Reject unsupported digits in activity filters

- Validate ASCII digits before converting or querying numeric options in top, active and compare, so mixed Unicode digits cannot be truncated or reach an SQL interval.
- Use a private input notice for invalid numeric options and retain existing ASCII limits, relative periods and defaults.
- Extend the native activity scenario with invalid digits, query and warning checks, and valid zero-padded limits and periods.

## MB1381 — Match personal top ranks to the displayed tie order

- Apply the same case-folded nickname tie-break to the personal rank in top as to the displayed rows, so a caller tied at the cutoff still sees their place.
- Preserve the visible ordering, percentages, channel and bot filters, and the optional live/archive confirmation.
- Extend the existing native activity scenario with ties at and below the cutoff and a caller already displayed.

## MB1380 — Show the caller's top rank on every supported channel type

- Use the shared IRC channel classifier for top's personal rank line so callers outside the displayed cutoff also see their rank on &, + and ! channels.
- Preserve the displayed ranking, optional live/archive lookup, bot filtering, percentages and channel bindings.
- Extend the existing native activity scenario with real SQLite counts on all four IRC prefixes, including callers already displayed, callers without messages, actions and unrelated events.

## MB1379 — Recognize every supported channel type in history commands

- Use the shared IRC channel classifier for wordcount and topsay instead of a hash-only check; valid &, + and ! channels were refused, and an explicit topsay channel could be mistaken for the nickname filter.
- Preserve current/explicit channel scope, private topsay notices, administrator authentication, literal nickname LIKE escaping, pagination and wordcount streaming/capped behavior; queries and stored history remain unchanged.
- Extend the existing native wordcount SQL scenario and topsay import-order probes across all four prefixes and refusal paths without adding a test file or interpreter.

## MB1378 — Keep active lists within their IRC byte budgets

- Measure active rankings by UTF-8 wire bytes and truncate both ranked and silent-online nickname lists on complete characters; decoded Unicode previously exceeded the compact-list budget and raw UTF-8 could be cut inside a character.
- Preserve existing ASCII thresholds, ellipses, output layout, counts, ranking, channel/time scope and genuine-silence detection; reuse the shared text helper without changing queries or stored history.
- Extend the existing native user-read scenario with ASCII/accent/CJK/emoji names, decoded and raw UTF-8, exact boundaries and read-only SQLite checks; no new test file or interpreter.

## MB1377 — Reject ambiguous numeric reminder schedules

- Require ASCII digits before converting reminder times and relative durations; Unicode digits could previously become zero or a truncated ASCII prefix, silently scheduling midnight, the wrong minute or a shorter delay.
- Reject malformed numeric schedules privately before INSERT for remind/tell, including urgent, daily, weekly and at forms; preserve valid zero-padded/uppercase delays, local-calendar and DST rules, Unicode message bodies and literal non-leading scheduling text.
- Extend the existing native reminder case through both registry commands and real SQLite storage; no new test file, interpreter, database schema or runtime configuration.

## MB1376 — Reject invalid factoid filters before listing

- Stop treating malformed or overlong factoids filters as an unfiltered request in both the historical handler and factoids-v3; return one private syntax notice before reading factoids.
- Keep absent/blank filters, top rankings, valid glob patterns, normalization, channel scope and list limits unchanged; document the shared pattern contract.
- Extend the existing native SQL scenario and command-package case with rejected filters and valid boundary/search cases without adding a test file or interpreter.

## MB1375 — Keep heatmap colors on the six-hour bar scale

- Normalize heatmap color intensity against six peak-hour buckets, matching the existing bar scale; a single busy hour no longer turns a one-cell bar red.
- Apply the same correction to the legacy command and the channel-activity-v3 package, preserving message counts, bar lengths, peak selection, reply layout and database queries.
- Extend the existing command-package case with both native renderers, empty/sparse/full blocks, exact color thresholds, merged buckets and unavailable reads without adding a test file or interpreter.

## MB1374 — Require a confirmed badword lookup before changing rules

- Stop addbadword/rembadword when their lookup fetch reports an error, even if it returns a row; a failed fetch could otherwise authorize a duplicate INSERT, an unverified DELETE or a misleading normal no-op reply.
- Capture the fetch outcome before cleanup, contain fetch exceptions and return a private database-error notice with a bounded diagnostic; preserve stored rules, output caches and mutation audit on failure.
- Extend the existing native output case with SQLite/DBI failures under both error modes, public/private commands, present/absent words and same-handle recovery; retain authorization, query bindings and ordinary mutation/no-op behavior without a new test file or schema change.

## MB1373 — Preserve reminder text when a snooze exceeds storage capacity

- Check the complete replacement message, including its new deadline, against the existing 512-character storage limit before snooze prepares an UPDATE; a valid full-length reminder could otherwise grow beyond the column capacity.
- Refuse an oversized snooze with a private explanation while preserving the original text, deadline and pending state; retain exact-boundary messages, Unicode, urgency, recurrence tags and conditional snapshot ownership.
- Extend the existing native reminder case across the module and both facades with real SQL, fresh-connection reads, creation at capacity and growing timestamps; no new test file, interpreter or database schema change.

## MB1372 — Rank karma voters across nickname letter case

- Merge voter nickname case variants before choosing karmainfo's top voter and karmadiff's top three; a single voter could otherwise lose first place or consume multiple ranking slots.
- Retain an observed nickname spelling with deterministic selection, preserve single-spelling display, legacy giver fallback, vote signs, channel/private/all scope and period boundaries; keep the stored history unchanged.
- Extend the existing native karma case across command, facade and registry routes with mixed-case voters, ranking ties/cutoffs, reversed histories and cross-channel reports; no new test file, interpreter or database schema change.

## MB1371 — Require confirmed delivery state before recurring reminders

- Require a successful post-delivery state read and delivered=1 before creating the next daily or weekly reminder; failed reads, deleted rows and pending rows could otherwise authorize an unverified recurrence.
- Check fetch diagnostics before cleanup, contain DBI exceptions and log a bounded error while continuing with other pending reminders; retain the accepted occurrence's claim and do not resend it or retry an uncertain recurrence automatically.
- Extend the existing native reminder case with real SQLite reads, two-connection state changes, prepare/execute/fetch failures under both DBI error modes, confirmed recurrence and same-handle recovery; no new test file, interpreter or database schema change.

## MB1370 — Keep Unicode digits out of poll timer and weight arithmetic

- Parse poll timeouts, extensions and option weights as complete ASCII numeric tokens before arithmetic; mixed Unicode digits could otherwise become a shorter duration or an unintended vote multiplier and emit warnings.
- Preserve malformed duration prefixes as question text, malformed weight suffixes as option labels with unit weight, and the existing 60-second extension fallback; retain ASCII leading zeroes, duration bounds, weighted-prefix orders and channel isolation.
- Extend the existing native poll case through command, facade and registry routes, including live weighted tallies and overdue extension anchors; no new test file, interpreter or database schema change.

## MB1369 — Refuse new bans when the existing-ban lookup fails

- Require a successful active-ban lookup before inserting a persistent ban; reported prepare/execute/fetch failures could otherwise be treated as no match and permit a duplicate, including after a partial scan.
- Convert lookup exceptions into an explicit add_ban error before storage or IRC side effects, capture fetch diagnostics before cleanup, and preserve the ordinary row-or-undef reader contract, wildcard/latest-match behavior and genuine new-ban insertion.
- Extend the existing native ban probe with real SQL, first/later fetch failures, RaiseError off/on, command routes and same-handle recovery; no new test file, interpreter or database schema change.

## MB1368 — Cancel nick bans when target-level verification fails

- Stop ban, kickban and kb when the target channel-level query fails during prepare, execute, fetch or cleanup; a database error must not be mistaken for an unprivileged target and allow a higher-level user to be banned.
- Keep successful empty lookups at implicit level 0 without requiring a USER or USER_CHANNEL entry; retain lower-level targets, explicit masks, actor authentication, channel scope and normal replies.
- Extend the existing native ban probe with real SQLite reads/writes, RaiseError on/off, public/private routes and recovery; verify no stored ban, MODE, KICK, Fullop delegation or success audit on lookup failure without adding a test file or interpreter.

## MB1367 — Apply antiflood changes across cached channel spellings

- Invalidate every letter-case variant of the updated channel in antiflood parameter and override caches; clearing only the stored and typed names could leave lowercase or other cached spellings using stale limits until expiry.
- Keep invalidation after the successful write and statement cleanup, preserve unrelated channels and retain active budgets, silence and queued messages; public/private confirmation still uses the caller's spelling.
- Extend the existing command case with native SQLite updates and actual output admission for configured/negative caches, plus failure-path cache preservation, without a new test file or interpreter.

## MB1366 — Keep antiflood fetch failures out of the configuration cache

- Distinguish a reported DBI fetch error from an absent CHANNEL_FLOOD row before statement cleanup can clear its diagnostic; an interrupted read could otherwise disable channel output limits for the entire configuration-cache lifetime.
- Reuse the existing read-error policy: preserve confirmed cache values and age, retain global admission limits and retry on the next message; genuine empty results still use the normal negative cache.
- Extend the existing antiflood case with native SQLite/DBI failures, cold/configured/negative caches, immediate recovery and enforcement of recovered limits, without extra queries, test files or interpreters.

## MB1365 — Preserve whoami hostmasks and accurate page totals

- Pack whoami hostmasks within the 360-byte reply budget before consuming a second entry, so long pairs receive separate pages instead of losing part of a mask.
- Calculate the page total after packing and measure decoded/raw UTF-8 by wire bytes; retain private notices, the 20-mask query cap, short-pair layout and truncation of an individually oversized mask.
- Extend the existing native user-read scenario with exact byte boundaries, Unicode, empty/full lists and authentication guards on public/private routes; verify read-only queries and unchanged account details without adding a test file or interpreter.

## MB1364 — Keep userinfo hostmasks visible across page boundaries

- Pack userinfo hostmasks within the 360-byte reply budget before consuming the next entry; truncating a fixed pair could hide or cut the second mask while claiming it was shown.
- Measure decoded and raw UTF-8 by wire bytes, retaining at most two masks per numbered line, the 20-mask query cap and the existing truncation of an individually oversized mask.
- Extend the existing native userinfo scenario with exact byte boundaries, long pairs and Unicode under public/private routes; retain authorization, private replies, database-error handling and read-only queries. Accept the byte-based guard in the existing pagination lint without reducing its checks or adding a test file.

## MB1363 — Rank wordcount activity using complete message totals

- Compare complete per-nickname message totals in wordcount's optional activity rank, instead of ranking other users against the target's capped 50,000-message text sample.
- Reuse the existing grouped query for the target's live/archive total; preserve the word-analysis cap, channel and speech-event scope, tied ranks, period/all behavior and database-error fallback without another query.
- Extend the existing native wordcount scenario with real SQL above the cap, archived messages, lower/equal/higher competitors and unrelated events; keep the existing test file and interpreter.

## MB1362 — Rank historical speakers after combining archive counts

- Merge all per-nickname counts before choosing the most active speaker in memory and onthisday, including the shared daily digest; per-table top-ten/top-three limits could discard the global winner.
- Preserve channel/day/event scope, indexed day ranges, archive fallback, excerpt limits and reply layout; equal totals use the existing nickname tie-break across the complete result.
- Extend the existing archive case with native SQLite queries covering a winner below both local top tens, unrelated history and absent/unavailable archives, without adding a test file or interpreter.

## MB1361 — Count speech rather than presence in active reports

- Count only public messages and actions in active rankings, excluding joins, parts and other channel-state events from message totals.
- Keep online users silent until they actually speak within the requested channel and hour; preserve other periods, nickname case handling, the top-30 display and database-error handling.
- Extend the existing native SQLite activity scenario with mixed events and join-only history, without adding a test file or interpreter.

## MB1360 — Accept every supported channel type for compatibility reports

- Use the shared IRC channel classifier in compat so &, ! and + channels reach the same compatibility calculation as # channels instead of receiving the private-context syntax error.
- Keep the Games flag, history queries, reply spelling, success accounting and private-context refusal unchanged.
- Extend the existing native compatibility case with all four prefixes, disabled Games and private targets, including scoped co-presence reads; reuse its four existing child processes without adding a test file.

## MB1359 — Include given-only activity in karma reports

- Keep karmainfo's report when the requested user has given votes but received none, instead of incorrectly claiming no karma activity.
- Determine empty activity after filtering both received and given votes to the selected channel and time window; preserve the global view, zero received totals and the absence of an unknown score.
- Extend the existing native karma case with given-only reports, all four channel prefixes, cutoff boundaries, mixed-case senders, legacy giver fields and empty-history checks without adding a test file.

## MB1358 — Select the latest known score in global karma reports

- Use the shared current-score helper in karmainfo instead of the last entry collected in arbitrary channel hash order, keeping channel reports scoped and global reports consistent with karmadiff and karmawatch.
- Preserve deterministic timestamp ties, zero and negative scores, nickname case handling, vote totals, time windows and reply destinations.
- Extend the existing native karma case across command, facade and registry routes; retain the existing channel-prefix scenarios without adding a test file.

## MB1357 — Require a confirmed reminder quota before creation

- Stop remind and tell creation when the pending-reminder count cannot be read, instead of bypassing the ten-reminder limit or leaking a DBI exception.
- Preserve the read outcome before statement cleanup, reject missing counts, contain cleanup/logger exceptions and report a private database error without insertion or success audit.
- Extend the existing native reminder scenario with prepare/execute/fetch failures under both DBI error modes and the zero/nine/ten pending boundaries across channels, retaining exclusions for other senders and delivered/cancelled reminders.

## MB1356 — Keep reminders scoped on every IRC channel type

- Use the shared IRC channel classifier for remind show, remind list and remindlist so &, ! and + channels retain their SQL scope instead of displaying reminders from every channel.
- Use the same classification for reminder creation's live nicklist lookup, allowing a present recipient without a USER or USER_SEEN entry while preserving private listing behavior and unknown-recipient checks.
- Extend the existing native reminder scenario with all four channel prefixes, unknown channels, the tell alias and real SQL creation, preserving read-error, ownership and cancellation coverage without adding a test file.

## MB1355 — Bound channel add grants at level 500

- Reject channel add levels above 500 before integer conversion or database access, matching modinfo's absolute ceiling even for global administrators.
- Preserve level-zero behavior, administrator grants at 500, lower channel-owner grants and the existing prohibition on assigning one's own level without global administrator authority.
- Extend the existing native channel-access case with public/private boundary and oversized-integer scenarios, checking rejected requests preserve stored rows, metadata, authorization caches and success audits.

## MB1354 — Preserve zero-level channel membership semantics

- Distinguish absent USER_CHANNEL rows from existing level-zero memberships in channel add and del.
- Report an existing zero-level entry without attempting a duplicate insert, and allow authorized removal while preserving permission checks, scoped deletion and cache invalidation.
- Extend the existing channel-access cache case with native public/private commands and real SQL uniqueness constraints, covering zero/positive/absent entries, administrator overrides and denied operations without adding a test file.

## MB1353 — Keep ignore commands scoped on every IRC channel type

- Recognize explicit #, &, ! and + channel arguments consistently in ignore, ignores and unignore using the shared IRC target classifier.
- Keep channel names out of stored hostmasks and preserve the selected channel for reads, writes, deletion and audit output; reject unknown channels without falling back to global scope.
- Extend the existing native ignore case with real SQL public/private workflows, duplicate/list checks, cross-channel preservation and authentication/registration guards without adding a test file.

## MB1352 — Restore native ignore-mask matching

- Pass standalone ignore masks to Auth as resolved user-like records, avoiding a spurious account lookup that prevented global and channel ignores from matching.
- Preserve wildcard matching, channel/private scope and the existing cache; ignore checks no longer query USER or USER_HOSTMASK for anonymous masks.
- Extend the existing ignore-cache case with native Auth and real SQL coverage of all four channel prefixes, unregistered senders and immediate add/remove effects through public/private command routes.

## MB1351 — Enforce the channel grant ceiling in modinfo

- Reject non-administrator modinfo level requests that assign access equal to or higher than the issuer's channel level, matching channel add.
- Preserve lower grants, demotions, global administrator authority and the absolute level-500 limit.
- Extend the existing modinfo tests with real SQL public/private scenarios verifying rejected grants leave stored levels, authorization caches and success audits untouched.

## MB1350 — Keep every registered channel visible in paginated lists

- Pack chanlist entries by their IRC wire-byte size before numbering pages, keeping the eight-entry maximum without truncating away later channels.
- Preserve long chanset lists across continuation pages and reserve space for page counters beyond 99.
- Replace the existing pagination source checks with native command tests covering ASCII, Unicode/raw UTF-8, aliases, permissions, empty results and complete ordered delivery.

## MB1349 — Preserve greetings containing the removal keyword

- Remove a greeting only for the complete standalone `none` keyword, regardless of letter case.
- Preserve literal greetings such as `nonetheless`, `NONENTITY` and `none!` instead of silently storing NULL.
- Extend the existing user scenario with real database writes and reads through public/private modinfo routes, preserving channel/user scope and audit output.

## MB1348 — Keep calculator history across nickname letter-case changes

- Store and read calc history using the same lowercase nickname key, so calclast survives a case-only nick change.
- Keep the newest three successful calculations together while preserving original expression text, reply spelling and public/private routing.
- Extend the existing delivery scenario to cover case changes, history limits, distinct users and rejected expressions without adding a test file.

## MB1347 — Separate online silence from the activity display cap

- Keep active-now speakers below the displayed top 30 out of the silent-nick list.
- Stream the complete hourly comparison when online nicks are available, retaining only the top 30 rows and the online membership set in memory.
- Preserve channel/time scope and reply layout; failed or partial reads produce a private database error instead of a false silence report.

## MB1346 — Reject incomplete monthly statistics

- Collect complete monthstats query results before rendering individual or comparison charts.
- Contain prepare/execute/fetch exceptions and distinguish failed or partial reads from genuinely empty history.
- Finish statements after read failures and verify recovery, existing chart output and read-only behavior through the public command route.

## MB1345 — Restore the omitted poll-extension duration

- Use the existing 60-second fallback when pollextend receives no duration, avoiding int(undef) and an unintended 10-second extension.
- Preserve explicit zero/minimum, ordinary durations, the 600-second cap and invalid-input fallback.
- Cover future and overdue deadlines through native, facade and registered handlers without changing ballots or other channels.

## MB1344 — Keep karma information scoped on every IRC channel type

- Use the shared IRC channel classifier for karmainfo, including &, ! and + prefixes.
- Keep received/given votes, score and top voter scoped to the current channel, with replies sent there.
- Preserve explicit all-channel and private queries; an empty channel never borrows unrelated history.

## MB1343 — Preserve Unicode digits in seen excerpts

- Restrict mIRC colour parameters to ASCII digits so cleanup never consumes Unicode numbers from message text.
- Cover persisted, live-log and archived excerpts, including mixed colour/text digits and ordinary ASCII colours.
- Preserve excerpt byte limits, channel routing and existing formatting cleanup.

## MB1342 — Allow choice labels beginning with history or last

- Recognize choose history/last only as standalone read commands in the native handler and Playful plugin.
- Draw normally when these words begin an option list or a multiword label, using either supported separator.
- Preserve standalone case-insensitive reads, weighted draws, history, audit and channel isolation.

## MB1341 — Render snoozed recurring reminders correctly

- Remove scheduling tags before reading recurrence in remindlist, supporting both creation and snooze layouts.
- Preserve daily/weekly labels, urgency, due time and Unicode message text without displaying internal tags.
- Verify listing leaves stored reminders unchanged for ordinary, daily and weekly reminders before and after snooze.

## MB1340 — Preserve concurrent reminder text during snooze

- Compare the exact stored message before a snooze update, even under case-insensitive SQL collations.
- Reject stale case-only snapshots without overwriting another writer or falsely acknowledging success.
- Cover two-connection races, fresh recovery and repeated snoozes for ordinary, daily and weekly reminders with RaiseError on/off.

## MB1339 — Apply karma information windows to given votes

- Apply the requested karmainfo time cutoff to given votes as well as received votes.
- Preserve channel/global scope, legacy giver records and unbounded queries.
- Cover inclusive hour/day boundaries through native, facade and registered command handlers.

## MB1338 — Keep karma differences scoped to every IRC channel

- Recognize #, &, ! and + channel targets in both karmadiff report forms.
- Keep deltas, current scores and replies scoped to the requested channel instead of falling through to the private all-channel view.
- Preserve private/global queries and cover mixed-case, empty and populated channels through native handlers.

## MB1337 — Finalize the bounded test runner

- Make the host-accepted two-suite batch the default; keep --jobs 1 for serial diagnosis and retain the exact 72-case admission list.
- Stop surviving descendants in a completed suite's process group before collecting TAP or launching another suite, including nonzero leader exits.
- Preserve the original exit status and diagnostics; cover successful/failed leader cleanup and default/explicit scheduling behavior.

## MB1336 — Run audited offline TAP cases in a bounded pair

- Add opt-in --jobs 2 for an explicit allowlist of 72 independent standalone suites; all other cases remain serial and --jobs 1 remains the default.
- Preserve fresh interpreters, TAP failures, signal/exit diagnostics, actual assertion counts, progress and per-case profiles.
- Bound hung jobs, isolate output files and terminate owned process groups on timeout/interruption; verify failure propagation through the real runner.
- Remove two obsolete source-text assertions forbidding any future jobs option; retain classification and fast-lane behavior checks.

## MB1335 — Reduce repeated contract-test startup again

- Run 30 additional delivery/lifecycle contracts in two isolated suites: 28 fewer Perl starts, preserving all 2,193 assertions.
- Preserve original scenario bodies and historical filter aliases; validate forward, reverse and shuffled execution orders.
- Keep global timer-hook fixtures and cold-load alias checks in their own processes; leave native timeout and socket coverage intact.

## MB1334 — Consolidate repeated test startup

- Replace 62 standalone contract files with four isolated scenario suites; preserve all 5,866 assertions and scenario bodies.
- Keep historical --filter names routed to their owning suite through a checked scenario catalog.
- Retain cold-import, real timeout and integration isolation; reject missing or failed scenarios.

## MB1333 — Bound radar newcomer lists by UTF-8 bytes

- Apply the shared UTF-8 limiter to newcomer nick lists, including decoded database values.
- Preserve complete characters, the existing ellipsis contract and ASCII output.
- Cover accented and emoji nick lists through the native registry and SQLite report path.

## MB1332 — Recognize supported channels in diagnostic views

- Use the shared IRC target classifier for features and observatory, including their aliases.
- Accept &, ! and + channels while retaining private-target rejection and channel-specific settings, queries and metrics.
- Replay native, facade and registry routes in three clean module load orders.

## MB1331 — Recognize every supported radar channel prefix

- Accept #, &, ! and + channel targets in current and historical radar reports through the shared IRC classifier.
- Keep private targets rejected before database access and preserve channel-scoped queries and replies.
- Cover native module, facade and command-registry entry points with real SQLite reports.

## MB1330 — Bound Unicode help descriptions by wire bytes

- Apply the shared UTF-8 byte budget to category descriptions regardless of character count.
- Preserve short descriptions, exact boundaries and the existing ellipsis contract.
- Exercise the production category renderer instead of duplicating its implementation in tests.

## MB1329 — Keep TMDB mojibake repair lossless

- Reject lossy legacy encoding and invalid UTF-8 during whole-query repair.
- Preserve mixed Unicode text instead of replacing emoji, truncating code points or inserting replacement characters.
- Retain successful CP1252/Latin-1 repairs and unchanged caller input.

## MB1328 — Remove hexadecimal IRC colours from seen excerpts

- Strip complete hexadecimal foreground/background colour sequences before control cleanup.
- Preserve ordinary hexadecimal text and incomplete colour payloads as visible text.
- Cover persisted seen rows, live logs and archives without changing query scope or byte budgets.

## MB1327 — Bound Unicode memory and anniversary quotations

- Apply the shared UTF-8 byte budget to memory and on-this-day quote excerpts unconditionally.
- Preserve short text, complete characters, raw UTF-8 and the existing truncation suffix.
- Exercise both real renderers with accents, emoji and exact byte boundaries.

## MB1326 — Recognize addressed bot nicknames regardless of letter case

- Fold the leading nickname token through the active IRC connection before routing.
- Match colon/comma MetaAI addresses and existing bare/initial command triggers consistently.
- Preserve original message content, exact nickname boundaries and server CASEMAPPING.
- Exercise the production PRIVMSG ingress with a protocol-backed test transport, including the WitchHunter regression.

## MB1325 — Route MetaAI social turns to contextual sarcastic chat

- Distinguish chat, local tasks and researched answers using existing contributor intent decisions.
- Give social synthesis its own concise, playful persona and the same speaker-labelled history.
- Preserve factual research, evidence validation, source lines, operator web modes and delivery ownership.
- Log bounded intent labels and verify social-to-research transitions and delivered memory.

## MB1324 — Bound Unicode last-seen excerpts consistently

- Apply the shared UTF-8 byte budget to decoded last-seen excerpts as well as raw text.
- Preserve whole characters, short messages and the existing truncation suffix.
- Cover USER_SEEN, live logs and archived logs with accented and emoji excerpts.

## MB1323 — Run quote games on every supported IRC channel prefix

- Use the shared channel classifier for quote-game commands and answers.
- Preserve Games admission policy, private-context rejection and channel reply targets.
- Exercise round creation, duplicate prevention, scoring, top, stop and expiry on #, &, ! and + channels.

## MB1322 — Recognize UTF-8 temperature unit aliases

- Normalize valid UTF-8 unit bytes before alias lookup, including °C and °F.
- Preserve decoded text, legacy degree aliases and unknown-unit refusals.
- Cover conversion results and public/private delivery without changing input arguments.

## MB1321 — Keep quote-game scores across nickname case changes

- Combine case-variant player scores in the leaderboard and before awarding a point.
- Preserve previously earned points and isolate each channel's transient scoreboard.
- Keep current nickname spelling in winner announcements.
- Align the shared Unicode answer probe with canonical quote-game score keys; retain Trivia spelling and legacy-score failure checks.

## MB1320 — Admit duels on every supported IRC channel prefix

- Use the shared channel classifier for duel, stats and top command admission.
- Preserve Games policy, channel-scoped karma/cooldown state and reply destinations.
- Continue rejecting private or nickname contexts before any karma write.

## MB1319 — Resolve duel targets using the server's IRC casemapping

- Match live target, self and bot nicknames using advertised CASEMAPPING.
- Use the resolved member spelling for existing lowercase karma and cooldown keys.
- Preserve ASCII distinctions when mapping is absent and strict-rfc1459 caret distinctions.

## MB1318 — Preserve word boundaries in dictionary definitions

- Replace HTML line breaks and block boundaries with spaces before removing tags.
- Keep inline emphasis within words intact and decode literal escaped markup only afterward.
- Verify readable definitions through the native asynchronous command path.

## MB1317 — Preserve zero-valued memory search excerpts

- Treat sanitized non-empty zero text and author labels as valid display content.
- Retain fallback messages for empty, missing, malformed or unusable fields.
- Cover both quote and factoid search replies through the command path.

## MB1316 — Recognize zodiac emoji presentation in horoscope requests

- Recognize all twelve zodiac glyphs with optional text or emoji presentation selectors.
- Accept decoded text and UTF-8 bytes without changing the caller's input.
- Preserve named aliases and reject multiple glyphs or unrelated nickname text.

## MB1315 — Normalize memory search UTF-8 before validation and SQL binding

- Decode byte arguments once before joining mixed byte/character search input.
- Apply the two-character minimum and 160-byte limit to the actual query text.
- Reject malformed UTF-8 without querying, while retaining scope, policy and literal LIKE escaping.

## MB1314 — Present YouTube search as one continuous result list

- Join the top yt results with pipe separators instead of numbered per-result replies.
- Keep the current YouTube badge once, existing metadata, links and Context routing.
- Leave byte-safe IRC wrapping to the existing sender.

## MB1313 — Resolve greet lookups on every supported channel prefix

- Recognize &, ! and + channel arguments and current channels using the shared classifier.
- Query the requested channel's greet instead of treating its name as a nickname.
- Preserve public reply destinations, private notices, default nick and audit behavior.

## MB1312 — Recover URL repeat admission after clock rollback

- Discard future-dated URL suppression entries instead of blocking until the old clock catches up.
- Restart lazy cache cleanup when its last purge lies in the future.
- Preserve the inclusive five-minute repeat window, channel scope and subsequent repeat blocking.

## MB1311 — Preserve complete generic page-title metadata

- Read matching HTML attribute quotes, whitespace around equals and quoted greater-than signs.
- Ignore data-property/data-content lookalikes and attribute-shaped text inside other quoted values.
- Preserve metadata order, title cleanup, fallback and existing IRC reply formatting.

## MB1310 — Recognize all supported channel prefixes in weather

- Allow weather requests in &, ! and + channels using the shared IRC target classifier.
- Keep the exact destination for Weather chanset checks and replies, including cache hits.
- Preserve private-use rejection and disabled-channel blocking before HTTP or cache replies.

## MB1309 — Honor Retry-After dates in URL shorteners

- Accept HTTP dates as well as delay seconds after TinyURL and private ShortURL rate limits.
- Preserve the 60-second floor, 24-hour ceiling and invalid-header fallback.
- Verify persisted blocking and recovery at the advertised deadline with injected clocks.

## MB1308 — Respect server casemapping in seen online lookups

- Compare live nicknames and channel scope using the advertised IRC CASEMAPPING.
- Keep ASCII distinctions when advertised or when mapping is unavailable.
- Preserve display spelling, private replies and existing persisted-history keys.

## MB1307 — Keep Hailo typing delays independent of UTF-8 representation

- Count decoded UTF-8 characters when estimating reply typing time.
- Preserve caller bytes, malformed-input fallback, rounding and the 15-second cap.
- Cover accented, CJK and emoji replies in both character and byte forms.

## MB1306 — Refuse malformed flood protection settings

- Validate the entire partyline floodset request before changing overrides or clearing an active silence.
- Recognize warn-only only as a trailing option, never inside a channel name.
- Retain numeric defaults, minimum clamping and explicit warn-only spellings.

## MB1305 — Keep nickname queries on the requested channel

- Use the shared IRC channel classifier for nicklist and rnick target selection.
- Honor explicit and implicit &, ! and + channels instead of inspecting the current channel.
- Preserve authorization, unknown-channel refusal, pagination and cached nickname lists.

## MB1304 — Preserve badword command channel scope

- Recognize all shared IRC channel prefixes in addbadword and rembadword.
- Prevent explicit &, ! and + targets from becoming words on the current channel.
- Exercise real SQLite writes, Unicode phrases and isolated cache invalidation.

## MB1303 — Qualify representative command contracts

- Share exact wire, caller identity and persisted-state assertions across twelve command scenarios.
- Cover public/private echo, Unicode, public-only spike and addbadword availability.
- Exercise authentication, immediate role revocation, SQL failure and successful retry.
- Accept the bounded host endurance result and remove Perl qw channel-name warnings.

## MB1302 — Fix the bounded endurance acceptance gate

- Define a single 300-cycle, two-channel closing workload for qualification step 4.
- Assess source-bound counts, timing, descriptors, notifiers and a declared RSS envelope.
- Reject short or incomplete measurements instead of treating them as endurance passes.
- Show minute-scale progress and preserve MB1301 fresh CI evidence.

## MB1301 — Qualify repeated native timer recovery

- Drain two local IRC channels through real countdown expiry and rearming.
- Check exact FIFO delivery, PING responsiveness, timer ownership and descriptor stability.
- Retain timed resource samples and allow bounded 1..300-cycle qualification runs.
- Keep accelerated saturation and real-time recovery evidence explicitly separate.

## MB1300 — Measure bounded saturation and queue recovery

- Measure repeated local IRC bursts, admission/rejection, FIFO drain, PING latency and expiry.
- Record source hashes, queue age/depth and resource samples in saturation.json.
- Add a load qualification lane and preserve measurements in full fresh CI.
- Accept the selected MB1299 fault matrix; keep long endurance explicitly pending.

## MB1299 — Qualify HTTP faults and worker recovery over local IRC

- Exercise native version commands with HTTP 503, worker timeout and successful recovery.
- Keep real fork/pipe transport, watchdog and reaping while injecting only the HTTP client boundary.
- Verify local identity, exact IRC replies, callback diagnostics and child collection.
- Record MB1298 fresh qualification acceptance and preserve its source-bound evidence.

## MB1298 — Qualify SQL failure and diagnostic recovery over local IRC

- Exercise a real in-memory SQL read failure through the native public command path.
- Verify confirmed filtering rules and cache age survive SQL and diagnostic-sink exceptions.
- Check one-shot recovery, bounded diagnostics, error accounting and statement cleanup.
- Trigger fresh qualification when its native IRC cases and fixtures change.

## MB1297 — Exercise native command journeys over local IRC sockets

- Record successful MB1296 fresh Debian qualification and retain its source-bound evidence.
- Exercise public/private built-ins through native wire parsing, registry dispatch and Sender.
- Prove a deferred reply and late callback cannot cross into a replacement transport.
- Add an IRC qualification lane reusing the existing native transport case.

## MB1296 — Supply native tools required by fresh qualification

- Install Node.js, Tcl and procps in the disposable Debian qualification container.
- Check node, tclsh and pgrep before fast/full suites and retain unavailable verdicts.
- Record the first completed fresh suite and its missing-tool failures without closing the gate.

## MB1295 — Bootstrap HTTPS before installing Perl dependencies

- Install curl in the fresh Debian qualification container alongside CA roots.
- Check the native downloader before attempting CPAN dependency resolution.
- Use curl explicitly so installing IO::Socket::SSL does not require that module first.
- Preserve unavailable verdicts and stop before the native suite when bootstrap is missing.

## MB1294 — Qualify fresh Debian environments and preserve evidence

- Run uncached dependency provisioning and the full native lane in a new Debian 13 CI container.
- Run qualification as an ordinary user and retain platform, package, module and test evidence.
- Use an explicit HTTPS CPAN mirror after removing ambient installer overrides.
- Record MB1293 host acceptance and keep the fresh-container exit gate pending its actual result.

## MB1293 — Preserve generated Moose packages in dependency inventories

- Recognize Class::MOP's exact in-memory marker instead of opening it as a path.
- Report generated packages separately without fabricated file fingerprints.
- Retain hard failures for real unreadable files and missing required modules.
- Exercise the native inventory in the existing CPAN dependency contract case.
- Set the RSS FIFO test fixture mode explicitly so restrictive umasks remain supported.

## MB1292 — Record and prepare disposable qualification dependencies

- Add opt-in CPAN provisioning in a fresh temporary module tree with no sudo.
- Record dependency input hashes, required module versions and loaded Perl file hashes.
- Remove ambient build overrides and refuse report symlinks without following them.
- Keep fresh-machine native acceptance explicitly pending before local IRC integration.

## MB1291 — Establish isolated qualification and its five-step roadmap

- Record the accepted five-step qualification campaign and explicit completion gates.
- Qualify committed sources in disposable clones without untracked deployment files.
- Distinguish unavailable dependencies from failed tests and preserve visible progress.
- Write exclusive structured reports and bound each validation stage.
- Keep dependency provisioning and native IRC journeys explicitly pending.

## MB1290 — Recognize every supported channel in achievement views

- Use the shared channel classifier for progress eligibility, reply routing and next goals.
- Support &, ! and + channels consistently with # channels without changing storage keys.
- Keep detailed progress in notices and cross-channel views free of channel-specific goals.
- Preserve private progress refusal and hidden achievement filtering.

## MB1289 — Deliver private achievement leaderboards to their caller

- Route both populated and empty achievement leaderboards to the caller in private contexts.
- Keep public replies on their original #, &, ! or + channel using the shared target classifier.
- Preserve ranking, alphabetical ties, the ten-entry cap and read-only count access.

## MB1288 — Respect horoscope channel scope consistently

- Use the shared IRC target classifier for Games permission, reply routing and achievements.
- Apply channel rules to &, ! and + targets as well as # channels.
- Preserve private replies without warnings or channel achievement attribution.
- Cover every supported channel prefix with Games enabled and disabled.

## MB1287 — Reject birthday digits that Perl cannot interpret

- Require ASCII digits in command dates, Gregorian validation and stored date parsing.
- Prevent mixed Unicode numerals from being silently stored as a different day or month.
- Validate countdown components before numeric comparisons, avoiding warnings and false dates.
- Preserve ASCII normalization, explicit clearing and February 29 observance.

## MB1286 — Keep compact MetaAI source URLs readable

- Keep original source URLs through 140 UTF-8 bytes; shorten longer destinations only.
- Skip the shortening worker for all-short batches and create the shortener only when needed.
- Preserve original destinations on errors or when an alias saves no bytes.
- Enforce the same threshold at presentation; retain citation binding and the 400-byte envelope.

## MB1285 — Mask IDENTIFY credentials before trailing arguments

- Mask IDENTIFY/ID credentials at their account/password position instead of the last token.
- Redact the remaining argument tail so extra tokens cannot expose the password in logs.
- Preserve ordinary identification forms and the original private IRC payload.
- Extend existing redaction tests across PRIVMSG, ACTION and NOTICE, including split output.

## MB1284 — Preserve slow Partyline command errors

- Capture the original command exception before best-effort slow-command logging.
- Prevent successful or failing diagnostic logging from replacing the root cause.
- Retain generic client replies, command execution count and slow-log formatting.
- Extend the existing reporting probe with deterministic fast/slow success/failure cases.

## MB1283 — Keep rehash reporting alive when logging fails

- Make the request log best-effort so logging failure does not block an authorized rehash.
- Route rehash failures through the existing defensive Partyline error reporter.
- Preserve bounded client replies, authorization and normal server diagnostics.
- Cover missing, throwing and late-failing loggers with successful and failed operations.

## MB1282 — Preserve timer cleanup failures during setup

- Aggregate failed removal/stop outcomes across nicklist timer replacement.
- Return incomplete cleanup through rehash even when replacement timers start.
- Preserve successor ownership, revoked callbacks and original setup exceptions.
- Extend native timer-owner tests for initial and reentrant cleanup failures.

## MB1281 — Report incomplete nicklist setup during rehash

- Propagate a false timer-setup result through channel rebuild and rehash.
- Log the precise partial state: channels published, nicklist timer setup incomplete.
- Preserve exception propagation and completed setup behavior; do not claim rollback.
- Extend the existing rehash probe with refusal, missing loop, exception and success cases.

## MB1280 — Preserve channels after failed rehash reads

- Build a separate channel snapshot before replacing the active cache.
- Refuse prepare/execute/fetch/finish failures without rebuilding nicklist timers.
- Distinguish a successful empty table from failed or partial reads.
- Preserve canonical channel keys and the default population path.

## MB1279 — Preserve active logs after rejected rehash

- Prepare the raw log handle and object logger before replacing either live owner.
- Preserve both active destinations on open/constructor failure; close the unused candidate.
- Retain Partyline console hooks and close the old raw descriptor only after successful replacement.
- Extend the existing native logger regression case; no schema or service action.

## MB1278 — Final IRC reload and recovery checkpoint

- Complete the five-row assessment with an explicit partial reload/recovery verdict.
- Document configuration publication versus non-transactional runtime rehash and activation limits.
- Add a native disposable-config probe; retain host acceptance as a separate gate.
- No runtime behavior, schema, configuration or service change.

## MB1277 — Recover expired IRC keepalive exchanges

- Wire native keepalive expiry to current-transport retirement and the existing reconnect scheduler.
- Diagnose the complete exchange deadline, including local output wait, without blaming an unflushed PING on the peer.
- Preserve quit, stale-callback, duplicate and replacement ownership boundaries; fail queued receipts on retirement.
- Extend offline socket-pair recovery tests; no schema, timeout configuration or service change.

## MB1276 — Bounded IRC authority checkpoint

- Record the guarantees and limits of hostmask/account authentication and delayed privileged work.
- Add an offline native-code probe for prefix cache separation and existing Auth nickname semantics.
- Give roadmap row 4 a partial verdict and advance to reload/recovery review; no runtime policy change.

## MB1275 — Partyline account authority revocation

- Revalidate live console roles after successful global-role changes and committed account deletion.
- Retire changed, missing or unconfirmable authority before callbacks; preserve unchanged privileged sessions.
- Clear pending eval confirmations, stop watches and close old streams; record login UID for reuse checks.
- Extend native SQLite and Partyline regression coverage. No schema or service change.

### MB1274 — Revoke deleted accounts after transaction commit

- Clear resolved-user caches and the deleted UID's channel grants only after
  deluser commits; retire all its Auth sessions with skip_db before success callbacks.
- Preserve live authorization on confirmation-only or rolled-back deletions,
  including deferred foreign-key commit failures; retain other account sessions.
- Extend the existing deletion case with native Context/Auth and SQLite coverage.

### MB1273 — Retire cached identities with the last account session

- Expire fullmask resolution objects and timestamps when Auth retires an account,
  including aliases absent from its session table and legacy UID-only state.
- Keep unrelated accounts logged in and preserve surviving concurrent sessions;
  reuse the existing optional bot cache invalidation hook.
- Extend the native session-lifecycle case with real cached User objects and
  Helpers cache clearing, including skip_db and partial logout behavior.

### MB1272 — Refresh global grants after role changes

- Expire fullmask user-resolution objects and timestamps after a successful
  global role UPDATE, before SQL cleanup can throw and retain stale authority.
- Preserve authentication sessions and channel grants; failed prepare/execute
  does not invalidate confirmed lookups. Handle a missing prepared statement.
- Extend moduser safety coverage with native lookup/User role decisions across
  multiple aliases, promotions, demotions and SQL failure boundaries.

### MB1271 — Retire stale channel grants after modinfo

- Invalidate the target user's channel-level cache after a successful modinfo
  level update, before notices/log callbacks can observe obsolete privileges.
- Preserve other users/channels and existing authentication, hierarchy and SQL
  failure behavior; promotions also become visible at the next authorization.
- Extend the existing modinfo case with native command/helper replays and record
  the first reproduced authority-over-time defect in the IRC contract roadmap.

### MB1270 — Distinguish queued keepalive from peer silence

- Add an offline socket-pair probe with native timers and write receipts: stalled
  output can exhaust the PONG deadline before its PING reaches the peer.
- Verify intact recovery and a responsive peer against both transport classes;
  retain the existing PONG-priority probe unchanged.
- Record the bounded traffic-pressure verdict and explicit overflow, penalty and
  keepalive-recovery limits. No runtime, configuration or service behavior changes.

### MB1269 — Let PONG pass pending ordinary output

- R2: scope the pacing test's zero-delay timer override to its own fixtures;
  restore native keepalive timers before the transport replay (0.804 and 0.805).

- Add connection-owned admission before the native write queue: automatic PONG
  may overtake pending whole frames while ordinary output retains FIFO order.
- Preserve per-write flushing Futures, callback delivery and graceful closure;
  retire old active/pending output after publishing a replacement transport.
- Exercise the real transport with socket pairs and extend the offline probe
  to compare native and Mediabot behavior. No rate or overflow policy change.


### MB1268 — Expose the control-traffic transport boundary

- Add an offline native-transport probe for automatic PONG and MODE behind a
  preview-sized write backlog, retaining payload and flush-Future checks.
- Record dependency versions, application queue limits and the reproduced FIFO
  boundary in the IRC roadmap; define the next bounded priority correction.
- Leave runtime behavior unchanged until the scheduling contract is validated.


### MB1267 — Retire Fullop observations when channel membership ends

- Reset only the departed channel's observed modes and pending delegated-ban
  correlations on self PART/KICK, before requesting rejoin after a kick.
- Start self JOIN with fresh Fullop observations, retaining other channels,
  connection capabilities, policy and persistent bans.
- Cover current/obsolete/other-user departures and scope the channel-state
  roadmap checkpoint before moving to control-traffic review.


### MB1266 — Preserve independent observations during channel MODE refresh

- Keep Fullop's observed list modes and member statuses when a 324 channel-mode
  snapshot replaces simple flags and scalar parameters.
- Prevent a later duplicate ban from being wrongly inverted after that refresh.
- Cover explicit removals, channel isolation and full connection reset using
  the native Fullop component; record the remaining readiness boundary.


### MB1265 — Preserve live arrivals and renames during NAMES

- Mirror JOINs into an existing pending NAMES buffer for the same channel.
- Apply NICK changes to every matching buffered occurrence, including channels
  without a published nicklist, before 366 publishes and Fullop sweeps the list.
- Preserve ordinary live handling and avoid creating pending transactions for
  unrelated events; extend interleaved handler replay coverage.


### MB1264 — Keep deferred startup with its original connection

- Bind staggered login JOIN and subsequent WHO callbacks to their originating
  installed transport using a weak reference; obsolete callbacks become silent.
- Recheck after JOIN before scheduling WHO, preserving channel keys, sorting,
  1.5-second JOIN spacing and the three-second WHO delay for current work.
- Extend deterministic timer replay coverage and update the IRC contract roadmap.


### MB1263 — Keep login and disconnect events on their connection

- Reject obsolete, absent or detached sources in on_login, ERROR and KILL
  before exporter, authentication, connectivity, startup or shutdown effects.
- Preserve current login initialization and the existing disconnect/quit paths.
- Extend isolated lifecycle replay checks and record remaining deferred startup
  and synchronization-readiness work in the IRC contract roadmap.


### MB1262 — Reject departed membership and moderation events

- Guard JOIN/PART/KICK/NICK/QUIT/MODE by installed transport identity before
  membership, auth, observer, audit or Fullop side effects.
- Preserve current-event behavior; extend isolated replay coverage for all six
  handlers and install the source transport in the existing karma ingress test.
- Record the transport-authority checkpoint and remaining synchronization work.


### MB1261 — Keep server observations on their own connection

- Reject obsolete or detached 005/324 callbacks before they can replace Fullop
  capabilities, channel-mode snapshots or conversational identity generations.
- Preserve current-server negotiation and mode parameters; retain the existing
  conversation update path when Fullop parsing fails.
- Extend isolated numeric replay coverage and document remaining IRC contracts.


### MB1260 — Reject NAMES events from departed transports

- Require source-object identity in 353/366 callbacks before touching membership,
  completion flags, logs, metrics or Fullop sweeps.
- Preserve current-transport NAMES behavior; cover stale and absent sources in
  the existing integration-wiring case with an explicitly isolated handler replay.
- Record remaining event-authority and readiness boundaries in the IRC roadmap.


### MB1259 — Obliviate: retire old connection member lists

- Retire published members, partial NAMES buffers and completion flags when
  setIrc replaces or detaches a transport; same-object assignment retains state.
- Clear observations before cleanup callbacks, preserving reentrant successor
  state, configured channels and existing output retirement behavior.
- Extend native lifecycle coverage and record remaining channel-state audit
  boundaries in the IRC contract roadmap. No schema or service action.


### MB1258 — Reset Fullop observations for each IRC transport

- Clear old server capabilities, channel-mode snapshots and delegated-ban
  correlations before the common builder creates a fresh IRC transport.
- Retain configured policy, callbacks and persistent bans; prevent restoration
  of a channel key learned on the previous connection.
- Cover fresh negotiation, repeated resets, privileges and inactive channels;
  record remaining channel synchronization boundaries in the IRC roadmap.

### MB1257 — Retire withdrawn Fullop capability semantics

- Restore existing Fullop fallbacks when the server withdraws an advertised
  identity, prefix, mode grammar, batching or network capability.
- Retire transient mode snapshots and delegated-ban correlations when their
  interpretation is withdrawn; preserve durable records and configured policy.
- Cover withdrawal, repetition and re-advertisement through native policy tests;
  record Eggdrop 1.10.2's own wire-withdrawal limitation in the comparison roadmap.

### MB1256 — Follow connection identity rules for conversational exclusions

- Start a bounded five-contract comparison with pinned Eggdrop 1.10.2 sources,
  distinguishing reproduced defects from unassessed behavior and optional parity.
- Pass the current connection casemapping to both conversational bot exclusions;
  ASCII no longer merges bracket nicknames, and strict RFC1459 distinguishes ^/~.
- Preserve legacy helper defaults and persistent keys; cover capability changes,
  removal and reconnect without changing authorization or runtime configuration.

### MB1255 — Keep safe AI worker failure diagnostics

- Record an allowlisted worker error/stage once in operational logs instead of
  losing the distinction between timeout, signal, setup and protocol failures.
- Preserve public errors, provider results, fallback policy and exactly-once
  delivery even when logging fails or re-enters completion; omit raw payloads.
- Establish a source-backed operational baseline after the committed architecture
  work, separating existing observation surfaces from unmeasured live behavior.

### MB1254 — Collect generic workers at final process exit

- Retain physical child ownership beyond logical completion and release it on
  confirmed watcher/reap outcomes; keep active-task observation separate.
- Revoke worker delivery and new submissions before bounded batch TERM/KILL
  collection, preserving different loop/process owners and ordinary cancellation.
- Integrate final collection before saves and DB teardown, diagnose incomplete
  cleanup, and exercise native process ownership and the real main exit path.
- Make successful host validation and commit the architecture chapter's closure
  gate; proceed next to operational evidence rather than further extraction.

### MB1253 — Resolve the generic-worker final-exit decision

- Record native process evidence separating active work, cancellation and
  logical finalization from confirmed child collection.
- Require explicit physical ownership and bounded final-exit collection without
  arbitrary callback delivery during teardown; preserve reconnect semantics.
- Keep the final runtime correction and host acceptance visibly pending. This
  checkpoint changes documentation only and does not claim the gap is fixed.

### MB1252 — Bound the architecture chapter and its exit criteria

- Checkpoint the committed user lookup/selection split and retain cohesive
  Helpers orchestration instead of introducing more forwarding layers.
- Freeze the chapter scope around a generic-worker final-exit decision and a
  recorded acceptance checkpoint, with explicit limitations and deferred work.
- Set the next direction: operational evidence, predictable tests and measured
  reliability/performance improvements. No runtime behavior changes.

### MB1251 — Separate streaming user candidate selection

- Move the candidate scan, score ranking and Undernet cloak fallback into
  User::Candidate, preserving first-row ties and winning-row snapshots.
- Inject the existing Auth matcher; keep cursor finish, diagnostics, session
  synchronization, autologin and cache publication in Helpers.
- Extend native tests with real Auth matching and compare complete operation
  traces before/after the extraction without changing authentication policy.

### MB1250 — Give user candidate SQL its own owner

- Extract the exact user/hostmask SELECT preparation and execution into
  User::Lookup, returning the original statement with explicit success status.
- Keep streaming fetch/matching, row snapshots, diagnostics, finish, autologin
  and both cache scopes in their existing owners; retain false/0E0 semantics.
- Adapt credential-projection checks and compare native operation traces before
  and after the move, without changing authentication policy or schema.

### MB1249 — Characterize user-cache publication boundaries

- Extend the existing isolated native probe with logger failures before/after
  cache publication, optional autologin, empty prefixes and slow lookup timing.
- Verify selected-row snapshots, Context positive memoization and session-scoped
  versus global cache invalidation without changing production behavior.
- Record the preserved contracts and select a streaming SQL boundary for the
  next extraction; keep matching and authorization in the existing caller.

### MB1248 — Characterize native user resolution before extraction

- Extend existing case 194 with a fresh-process probe of actual Helpers and
  Context behavior; isolate the deterministic clock from the shared runner.
- Cover TTL boundaries, exact cache keys, absence, matching scores/ties/cloaks,
  lazy Auth dependencies, callback failures and real Auth session invalidation.
- Preserve runtime code unchanged and extend the committed MB1247 checkpoint
  with native characterization before any identity lookup extraction.

### MB1247 — Checkpoint chaninfo and map user-resolution ownership

- Record the committed chaninfo registration/flags/flood readers and the
  command-owned disclosure, formatting and statement cleanup boundaries.
- Select native characterization of Helpers user resolution as the next step:
  distinguish five-second hostmask caching from Context-local negative caching.
- Require matching, autologin, session invalidation and failure-order coverage
  before extracting identity lookup; introduce no runtime or auth policy change.

### MB1246 — Give chaninfo flags their domain reader

- Move the exact flags SELECT and raw row collection into Channel::Flags;
  preserve database order, duplicates, empty results and DBI truth semantics.
- Keep flag filtering, AntiFlood matching, notices, diagnostics and statement
  cleanup in chaninfo. Preserve exceptions and downstream query sequencing.
- Extend the existing command fixture with flag read/callback failures and
  mixed rows; compare full operation traces before and after extraction.

### MB1245 — Give chaninfo registration its own reader

- Move the exact owner/registration SELECT into Channel::Registration, keeping
  the level-500 join, LIMIT 1 and raw fields without defaults or caching.
- Retain Master-only key disclosure, formatting, diagnostics and statement
  cleanup in chaninfo, including its original failure and exception sequencing.
- Extend the existing actual-command fixture with registration faults and raw
  metadata cases; compare complete traces against the unchanged command.

### MB1244 — Give chaninfo's antiflood read its domain owner

- Move chaninfo's exact ID-based five-column SELECT into Channel::FloodRules,
  retaining notification and LIMIT 1 without reusing admission/display defaults.
- Keep notices, Master-only disclosure, diagnostics, finish and audit sequencing
  in ChannelCommands; propagate original DBI/callback exceptions unchanged.
- Extend existing case 398 with actual chaninfo scenarios covering raw/absent
  values, flag matching, SQL faults and unchanged cache/permission behavior.

### MB1243 — Checkpoint version ownership and select chaninfo's read boundary

- Record the committed Local/Command version split and its remaining compatibility
  hooks, without inferring missing host acceptance totals.
- Select chaninfo's ID-based antiflood read as the next bounded domain extraction;
  preserve its notification column, statement order and command-owned disclosure.
- Specify before/after native command tests and failure cases before moving SQL.
  Documentation only: no runtime, database, configuration or lifecycle change.

### MB1242 — Separate version command presentation from Helpers

- Give Version::Command ownership of immediate identity replies, asynchronous
  follow-up wording and their order; Context retains reply routing.
- Keep Helpers::versionCheck as the public adapter with call-time dependencies,
  including overrides installed during audit or before remote completion.
- Preserve cache fallback, diagnostic text, return values and exception identity;
  local file policy and remote HTTP/worker behavior remain in their existing owners.
- Replace command-body source checks in case 539 with actual component/facade
  behavior tests; retain startup/worker and core command integration checks.

### MB1241 — Isolate local version identity from Helpers

- Move local VERSION reading and cache/fallback policy into Version::Local,
  which loads without Helpers, HTTP, DBI or AsyncWorker. Remote's cold local
  fallback now uses this component rather than importing the Helpers facade.
- Keep Helpers entry points, its original source-path anchor and call-time
  normalizer/reader overrides, including changes made during logger callbacks.
- Preserve first-line/raw file semantics, diagnostics, cache behavior and logger
  exceptions. Update-tree version reading and network transport are unchanged.
- Extend cases 606/607 with real temporary-tree/load-order checks; no new case file.

### MB1240 — Map the next Helpers dependency boundary

- Record committed DB-timer publication and tick-ownership increments, without
  reconstructing unseen host test results from Git history.
- Select local VERSION identity as the next bounded phase B extraction; document
  source-path lifetime, fallback/cache, compatibility hooks and cold-load gates.
- Keep update-tree identity, operator presentation, remote transport and broader
  authentication/resolver migrations separate. Documentation only.

### MB1239 — Recheck timer ownership after tick logging

- Revalidate exact published timer identity after the logger returns in both
  startup/reload and addtimer callbacks. A synchronous replacement, empty reload
  or retirement can no longer leak the old command through that callback.
- Preserve current-timer delivery after failed reloads and preserve logger
  exception identity. Wire validation and command authorization are unchanged.
- Extend case 403's existing native child and fixture; no extra test process,
  test case file or sleep. Include equal-name/equal-command replacements.

### MB1238 — Preserve newer DB timer publications

- Prevent an older onStartTimers attempt from retiring or overwriting a timer
  set published by a nested successful reload, including an empty snapshot.
- Track successful publication identity only: nested DB/setup failures still
  allow the outer attempt to finish. Superseded setup cleans its own notifiers.
- Extend native case 403 with real Periodic/SQLite reentrancy probes through
  logging, add/start, old retirement and rollback; retained losing ticks stay inert.
- Keep SQL, responder retirement, wire validation and ordinary failure policy.

### MB1237 — Checkpoint badword boundaries and DB timer ownership

- Record the committed badword read/write pilot and remaining architecture scope.
- Select native DB timer publication/reentrancy investigation, requiring a
  reproduction before any runtime fix and preserving existing staging/rollback.
- Documentation only; no runtime, schema, configuration or service change.

### MB1236 — Isolate badword command database operations

- Move add/remove lookups, INSERT and DELETE into Channel::Badwords with exact
  SQL/binds and explicit statement handoff to the command handlers.
- Keep authorization, normalization, no-op responses, audit/finish order and
  successful-mutation cache invalidation in ChannelCommands.
- Extend existing native fixtures for failures, exceptions and DBI 0E0; no schema,
  transaction, collation, command behavior or new historical test file change.

### MB1235 — Isolate complete outgoing badword reads

- Move SQL, fetch validation and statement cleanup from IRC::Sender into
  Channel::Badwords, without loading transport or bot dependencies.
- Keep shared PRIVMSG/ACTION cache age, confirmed-rule fallback, diagnostics and
  error accounting in Sender; failed partial reads never publish partial rules.
- Preserve DBI failure and finish semantics; extend native output fixtures and
  existing module-isolation checks without another historical test file.

### MB1234 — Checkpoint channel data-access boundaries

- Record the committed antifloodset pilot and distinguish the remaining chaninfo
  and chanset bootstrap queries from its read/write contracts.
- Select the outgoing badword reader next, preserving complete-read validation,
  last-confirmed cache policy and native failure coverage.
- Documentation only; no runtime, schema, configuration or service change.

### MB1233 — Isolate the operator flood-rule display read

- Move antifloodset's name-based JOIN into Channel::FloodRules::read_for_display,
  separate from admission's ID-based reader and its cache/failure policy.
- Preserve raw channel-name binding, absent/null values, notices, DBI exceptions
  and diagnostic/notice-before-finish ordering through explicit statement handoff.
- Extend existing native command coverage; no new case file, schema or config.

### MB1232 — Isolate channel flood-rule updates

- Move antifloodset's bound UPDATE into Channel::FloodRules; keep permissions,
  validation, diagnostics, statement finish and cache invalidation in the command.
- Preserve DBI truth, exceptions and diagnostic/finish order, including zero-row
  success. Leave the display JOIN and admission reader unchanged.
- Replace the copied cache simulation in existing case 398 with native command
  coverage; no new historical test file, schema or configuration change.

### MB1231 — Checkpoint the architecture roadmap after plugin ownership

- Record the committed plugin-job boundary and distinguish remaining phase D
  review questions from confirmed defects.
- Select the bounded channel flood-rule UPDATE extraction next, preserving
  authorization, DBI failure semantics, cache invalidation and wire responses.
- Documentation only; no runtime, schema, configuration or service change.

### MB1230 — Bind plugin jobs to exact Scheduler registrations

- Capture the Scheduler instance and callback registration ID at mount; start,
  stop, removal and rollback cannot act on a same-name successor.
- Retire old callback/output authority when its registration is replaced,
  including replacement during a handler's channel fan-out.
- Track partial registrations before rollback and preserve MB1229 incomplete
  cleanup recovery. Unknown ownership fails closed instead of deleting by name.
- Extend existing native lifecycle tests and align seven Scheduler doubles with
  the real registration API. No new repository test file or configuration.

### MB1229 — Retain plugin jobs after incomplete unload

- Keep unresolved job records after false/throwing Scheduler removals and attempt
  cleanup of the other jobs. An unavailable Scheduler remains an explicit error.
- Retain the disabled plugin until cleanup succeeds; reject activation or
  replacement of a partially unloaded entry and propagate failure before the
  persistent unload writes success. A later unload retries outstanding work.
- Accept native Scheduler confirmation that a previously failed task is already
  absent. Extend existing lifecycle/native fixtures without another test file.

### MB1228 — Preserve Scheduler successors during reentrant removal

- Recheck exact task identity after stop and loop removal before deleting the
  named registration. Cleanup of an old task cannot erase its replacement.
- Extend the existing lifecycle case for periodic/calendar replacement through
  stop logging and loop removal, stale callbacks and later successor cleanup.
- Keep stop/remove failure behavior and public API unchanged. This is the
  Scheduler prerequisite for the pending plugin-job ownership increment.

### MB1227 — Checkpoint resource ownership and select plugin job retirement

- Refresh phase D status through MB1226; distinguish implemented family-specific
  cleanup from open generic-worker and final-exit integration questions.
- Correct the inventory to include detached achievement children and document
  name-only plugin job teardown and discarded failed-removal ownership.
- Set exact registration ownership and recovery as the next bounded runtime
  priority, with existing-test acceptance criteria. Documentation only.

### MB1226 — Bound archive child collection during shutdown and setup failure

- Replace both blocking waitpid paths with one archive-specific bounded routine.
- Check child ownership before TERM/KILL, handle ECHILD and EINTR explicitly,
  retain unconfirmed ownership and diagnose it rather than reporting success.
- Detach confirmed watchers and ignore late callbacks for obsolete process slots.
- Extend existing archive tests with injected wait errors and real TERM-responsive
  and TERM-resistant children; SQL/archive transaction semantics are unchanged.

### MB1225 — Retain achievement children until physical collection

- Track accepted worker children independently of the active result slot; forced
  completion and notifier setup failure no longer hide them from final shutdown.
- Remove exact child records on watcher completion or confirmed shutdown reap.
- Drain all owned children using shared TERM/KILL polling budgets; retain and
  diagnose unconfirmed records for a later watcher callback or shutdown retry.
- Extend native tests for detached children alone and with an active successor.

### MB1224 — Collect the active achievement child at final shutdown

- Revoke native callbacks and detach transport/timers before signalling the child.
- Check waitpid ownership before TERM/KILL and use bounded WNOHANG polling without
  driving the event loop; unregister the watcher after confirmed collection.
- Diagnose unconfirmed collection and return false rather than claiming success.
- Preserve logical retirement, final-save ordering and normal asynchronous work;
  extend native coverage for TERM-responsive and TERM-resistant children.

### MB1223 — Retire achievement process ownership at reap

- Remove the exact worker process record as soon as its watcher observes exit,
  even while result delivery still waits for pipe EOF; shutdown cannot reuse it.
- Avoid publishing a PID already reaped during inline setup. Scope final cleanup
  to its own process record so a late EOF cannot erase successor ownership.
- Extend the existing native process probe with deferred EOF and inline exit.

### MB1222 — Contain achievement timeout escalation failures

- Catch construction, attachment and start failures of escalation countdowns.
- Fall back to immediate KILL for an unfinished child and complete the timeout
  once; the accepted watcher retains reaping ownership and cleanup stays bounded.
- Retire partial timers through existing completion cleanup; retained callbacks
  cannot clear successor work. Extend the existing native probe with six faults.
- No change to normal timeout delays, final shutdown, SQL or services.

### MB1221 — Clean interrupted achievement worker installation

- Catch stream/countdown construction, partial attachment and start failures after
  watcher registration; revoke callbacks, terminate the child and detach notifiers.
- Keep child reaping with its accepted watcher and report one structured setup
  failure. Late callbacks cannot clear successor ownership or deliver twice.
- Preserve normal/inline completion and avoid republishing a completed process.
- Extend the existing real-child probe; no final-shutdown, SQL or service change.


### MB1220 — Reap achievement children after watcher setup failure

- Revoke failed setup callbacks before killing the achievement child; perform a
  bounded waitpid collection when watch_process registration throws.
- Treat ECHILD as already collected, retry EINTR within the same bounded budget,
  and diagnose unconfirmed cleanup without changing the setup-error result.
- Extend the existing worker case with an isolated real fork/kill/reap probe.
  Normal worker completion, timeout and final-shutdown policies are unchanged.


### MB1219 — Revoke achievement result delivery at shutdown

- Retire logical in-flight ownership before signalling the achievement child and
  reject completion callbacks received after shutdown begins.
- Late results cannot unlock achievements, import progress, alter retry/throttle
  state or publish completion metrics; repeated shutdown stays inert.
- Preserve previously accepted achievements, forced final save, TERM signalling
  and existing child cleanup/reaping. This is not synchronous process termination.
- Extend the existing async-worker case and record the bounded phase D increment.


### MB1218 — Retire channel nicklist timers safely

- Give periodic nicklist setup/retirement a dedicated owner; keep Mediabot methods,
  registry values, configured/default intervals and channel-command call sites.
- Detach registrations and revoke callbacks before independent remove/stop attempts;
  report incomplete cleanup and preserve reentrant successor timers.
- Clean failed/late setup without replacing newer registrations; preserve original
  setup exceptions and avoid retaining the bot/loop through stale callbacks.
- Replace the simulated nicklist case with real component tests and extend native
  periodic/facade coverage. No schema, configuration or service changes.


### MB1217 — Architecture checkpoint and nicklist lifecycle priority

- Review phase A–E ownership and test boundaries; record MB1216 on GitHub and
  update the resource inventory without inferring missing host test totals.
- Select periodic nicklist retirement as the next bounded runtime task: separate
  cleanup failures, preserve reentrant successors and replace simulated coverage.
- Document acceptance criteria and deferred scope. Documentation only; no runtime,
  schema, configuration or service changes.

### MB1216 — Move portfolio assembly into plugin diagnostics

- Assemble the read-only API v3 portfolio in the existing DiagnosticsV3 owner,
  with explicit discovery, list, entry and report callbacks.
- Retain PluginManager's public adapter and lifecycle/security authority; preserve
  sorted rows, detached policy counts, full summary and the 64-row output cap.
- Extend existing portfolio tests for collisions, removed packages, redaction,
  truncation and callback failures; record roadmap progress.

### MB1215 — Separate API v3 runtime-state file persistence

- Move bounded JSON file read/write and private rename publication into
  Plugin::RuntimeStateFile, supplied with path and validation callbacks.
- Keep snapshot, directory policy, validation, restore and rollback authority in
  PluginManager; preserve existing entry points, bounds and error tuples.
- Extend the existing state tests and update the publication contract/roadmap;
  no schema, lifecycle, configuration or service changes.

### MB1214 — Retire AntiFlood drains on transport replacement

- Give each deferred target queue explicit countdown/arm ownership; preserve
  successor arms across inline expiry, late setup returns and setup exceptions.
- Revoke old queued responses before independent timer cleanup on replacement;
  retain new work created by reentrant cleanup and report physical failures.
- Preserve admission, FIFO, expiry and ordinary recovery behavior; extend existing
  lifecycle tests and record MB1213 host acceptance in the architecture roadmap.

### MB1213 — Retire paced PRIVMSG resources on transport replacement

- Revoke old target batches, guards and pump ownership before cancelling owned
  countdowns; include dormant queues preserved after scheduling failure.
- Preserve successor timers across inline expiry and reentrant cleanup; retire
  timers returned late after transport replacement and report cleanup faults.
- Extend existing isolated/native cases and record MB1212 host acceptance in
  the architecture roadmap. Same-transport pacing and recovery remain unchanged.

### MB1212 — Retire NOTICE callbacks and timers on transport replacement

- Add explicit countdown cancellation that revokes captured output before
  attempting stop/remove independently, reporting incomplete physical cleanup.
- Detach old NOTICE registries and publish the replacement IRC object before
  retirement; preserve reentrant successor queues and handle late timer setup.
- Keep same-connection pacing, fallback and wire behavior. Extend existing timer,
  paced-output and native lifecycle tests; record phase D progress.

### MB1211 — Map runtime resource ownership

- Document the core timer/worker owners and distinguish IRC reconnect, rehash
  and final process exit. Record observed cleanup boundaries and audit limits.
- Select paced NOTICE retirement as the first lifecycle migration, with explicit
  callback revocation, reentrancy and cleanup-failure acceptance criteria.
- Record MB1210 R2 host acceptance. Documentation only; runtime is unchanged.

### MB1210 — Separate channel flood rule reads from admission

- Introduce a read-only CHANNEL_FLOOD boundary with explicit database handle
  and channel ID, distinguishing configured, missing and failed reads.
- Keep cache freshness, invalidation, defaults and global/channel admission
  decisions in their existing owners; preserve SQL call order and exceptions.
- Extend the existing cache case with real reader and failed-refresh contracts;
  record MB1209 host acceptance and the phase C pilot in the roadmap.

### MB1209 — Isolate output admission policy

- Give IRC output admission a dedicated owner with explicit clock, configuration
  and notification dependencies. Preserve Helpers::checkAntiFlood, global and
  channel budgets, cache keys, SQL failure behavior and notification ordering.
- Exercise the actual policy in existing admission, queue and negative-cache
  tests; remove source-body recompilation and the copied cache algorithm.
- Record MB1208 host acceptance and the bounded phase B architecture increment.

### MB1208 — Isolate Partyline plugin administration

- Move `.plugins` interpretation, permission gates and presentation into a
  component with explicit manager/writer/state dependencies. Preserve the
  historical Partyline entry points and rendering helper aliases.
- Exercise the real component in existing tests instead of inspecting its
  source body. Keep native integration coverage and record the incremental
  architecture roadmap for subsequent deliveries.

### MB1207 — Close dictionary statements before rollback

- Finish prepared dictionary statements on execute/fetch failures and invalid
  rows before rolling back the read snapshot. Attempt cleanup only once, even
  when finish fails or throws; retain bounded public errors and normal results.
- Extend the existing solver regression with failure-order and cleanup checks.

### MB1206 — Finish history statements after execution failure

- Finish an already prepared history statement when execute returns failure or
  raises. Capture the original diagnostic before cleanup can clear it.
- Preserve live fail-fast and optional archive-failure behavior, including when
  cleanup itself raises. Extend the existing DBI history regression matrix.

### MB1205 — Finish history statements when row consumers fail

- Release the active live/archive statement before propagating a row-consumer
  exception. Cleanup failure cannot replace the original consumer exception.
- Retain fail-fast behavior: consumer errors remain exceptions, never optional
  archive failures or successful partial results.
- Extend the existing native DBI history regression across both sources and
  successful/failing cleanup. No schema or service changes.

### MB1204 — Reject malformed activity periods before gathering history

- Reject reference-valued comparison periods instead of silently treating them
  as an all-time query. Validation occurs before the activity gatherer runs.
- Retain missing/empty/all defaults, case-insensitive units and period limits.
- Extend the existing activity service case with rejected reference inputs,
  no-query checks and valid boundary/default compatibility checks.

### MB1203 — Preserve exact quote and factoid record integers

- Reject all zero spellings for positive record IDs, including leading zeros.
- Reject integer conversions that round or overflow instead of exposing an
  altered ID, author ID or hit count through detached plugin records.
- Preserve valid leading-zero inputs, zero counters and native unsigned maxima.
  Extend the existing quote and factoid tests; no schema or service change.

### MB1202 — Share plugin failure streaks across IRC channel aliases

- Key failure-ledger channels with the same RFC1459 casemapping as quarantine.
  A success under a different spelling now clears the matching failure streak;
  aliases no longer consume separate resource slots or split diagnostics.
- Retain the first channel spelling in reports, failure history and totals.
  Runtime kind, resource and unrelated channel identities remain separate.
- Extend the existing ledger case with case and IRC punctuation aliases,
  scoped recovery and resource-count checks. No new test file or schema change.

### MB1201 — Contain overloaded HTTP callback exceptions

- Avoid boolean and string conversion of exception objects while reporting HTTP
  callback failures. Even hostile overloads cannot escape the delivery guard.
- Preserve scalar diagnostics and contain logger failures on cache, busy,
  circuit-open and asynchronous completion paths.
- Extend the existing lifecycle regression matrix; retain response flags,
  admission results and worker-slot ownership checks. No additional test file.

### MB1200 — Make patch delivery reproducible from GitHub

- Document source revision ownership, regression checks and the maintainer's
  commit.sh/VERSION/push workflow in AGENTS.md and a focused patch guide.
- Add a check-only-by-default patch helper requiring a full base commit and
  SHA-256. Reject local work, interrupted Git operations and conflicting patches;
  explicit application leaves the index untouched for commit.sh.
- Cover the helper with offline Git integration tests, including preservation
  of ignored destinations and rejection without partial application.


### MB1199 — Keep Spark timing validation consistent with numeric conversion

- Require ASCII decimal digits for bounded state options, miss cooldown ladders
  and delivered cooldown overrides. Mixed Unicode digits can no longer pass
  validation and then be silently truncated by Perl's numeric conversion.
- Retain existing defaults for malformed bounded options and reject malformed
  explicit cooldowns before changing event ownership or active state.
- Extend the existing state suite with four Unicode digit families, valid retry,
  duration boundaries and leading-zero compatibility. No new test file.


### MB1198 — Validate RandomQuote defaults before acquiring persistent state

- Reject invalid default intervals before configure/claim can create a directory
  or lock file. A rejected first invocation no longer leaves an orphan lock
  that blocks later valid configuration with a missing-state error.
- Reuse the existing 900..604800-second validation and preserve valid scheduling,
  ticket ownership, read-only observations and missing-state protection.
- Extend the existing state regression suite with rejection/recovery cases and
  both inclusive interval boundaries; no additional test file or database change.


### MB1197 — Isolate HTTP consumers on every completion path

- Use one guarded delivery helper for worker completion, cache hits, busy
  refusals and open circuits. Consumer callback exceptions no longer escape
  merely because a request completes synchronously.
- Retain callback diagnostics while containing logger failures as well.
  Preserve admission results, cache flags, circuit policy and worker ownership.
- Extend the existing HTTP lifecycle suite across all four delivery paths,
  with both working and failing loggers; retain real worker coverage.


### MB1196 — Complete interrupted and partial PID writes

- Retry EINTR while publishing the owning PID and advance the buffer offset
  after partial writes, preserving exact PID bytes without duplicate prefixes.
- Refuse acquisition on real write errors or zero progress; retain ownership
  only after the entire payload has been written and path identity checked.
- Extend the existing PID suite with isolated short-write, EINTR, EIO and
  zero-progress probes. Preserve legacy-owner checks and normal cleanup.


### MB1195 — Dedicated asynchronous TikTok previews

- Route public TikTok links through a dedicated UrlTitle handler: direct videos,
  photo albums, profiles, live pages, short links and legacy/player variants.
- Read matching public-page metadata, with oEmbed fallback. Display a compact
  IRC badge, author, caption and available duration/counters; never substitute
  the generic Make Your Day landing title for useful content.
- Bound request size, redirects, workers, launch rate, recipient fanout and
  caches; recheck channel policy and delivery context before emitting output.
- Add deterministic parser/transport/routing regressions and a real asynchronous
  worker round trip. Document supported links and honest unavailable fallbacks.
- Preserve other provider routes, YouTube previews, radio and database schema.


### MB1194 — Refuse PID acquisition after an unreadable legacy owner

- Retry interrupted PID reads on EINTR. Treat any remaining read/seek failure
  as an acquisition failure instead of an empty PID file.
- Preserve the live-owner check, advisory lock ownership, stable symbolic
  aliases and fork cleanup behavior; never truncate after a failed owner read.
- Extend the PID ownership suite with isolated EINTR/EIO injection against
  a live parent PID, checking refusal, diagnostics and unchanged file bytes.


### MB1193 — Validate calendar resolver dates before arming

- Require the complete next-run epoch to contain ASCII decimal digits only.
  A trailing newline or mixed Unicode digits can no longer reach numeric
  conversion and timer construction as a misleading future date.
- Preserve calendar ownership, future-date checks and existing failure cleanup.
- Extend the runtime-safety test with isolated executable resolver validation,
  no-timer assertions and warning-free rejection.


### MB1192 — Validate scheduler registration parameters exactly

- Require plain scalar task names and ASCII decimal interval parameters,
  anchored to the complete input. Reject trailing newlines, Unicode digits
  and references before registry mutation or timer construction.
- Preserve valid names, leading-zero numeric normalization, positive intervals
  and non-negative first intervals including zero.
- Extend the existing runtime safety test with executable registration checks,
  controlled diagnostics, warning-free rejection and valid scheduling inputs.


### MB1191 — Resume interrupted read-only state observations

- Retry sysread only on EINTR, retaining bytes already read and the existing
  size bound. RandomQuote/RSS observations no longer report a valid state as
  unavailable merely because a signal interrupted the read.
- Preserve immediate failure on EIO/EAGAIN and nonblocking writer-lock checks.
- Extend the existing observation suite with isolated error injection before
  and after a partial read, read counts, unchanged bytes and lock recovery.


### MB1190 — Remove the terminal Topic channel marker from previews

- Strip one exact ` - Topic` suffix from the preview author in the Data API
  and decoded oEmbed paths, only when a nonblank name precedes it.
- Keep video titles, search and radio metadata unchanged. Preserve the existing
  uppercase normalization decision, IRC formatting, requests and cache policy.
- Extend the existing response contract suite with full preview comparisons,
  accented names, near matches, uppercase thresholds and cache replay.


### MB1189 — Bound plugin repository revisions before numeric conversion

- Match the channel collection's fifteen-digit revision contract for stored
  and expected revisions, rejecting oversized values before numeric coercion.
- Reject revision exhaustion before invoking the writer, preserving the
  current document and ordinary stale-revision conflict behavior.
- Extend the existing CAS suite with malformed large revisions, the last
  supported increment, stale conflicts and write-free exhaustion.


### MB1188 — Validate collection cleanup locks before deletion

- Apply commit's opened-lock requirements to cleanup: regular file, current
  owner and no group/other permissions, before taking the nonblocking lock.
- Open cleanup locks with O_NONBLOCK and preserve the existing lock inodes.
- Exercise late-channel permission and busy failures in the existing repository
  suite, verifying all collections remain intact and cleanup can be retried.


### MB1187 — Bound channel collection reads without FIFO blocking

- Open collection state with O_NONBLOCK before checking the opened object,
  preventing a substituted FIFO from waiting indefinitely for a writer.
- Read at most MAX_BYTES + 1 bytes, including files growing after stat, retry
  interrupted reads and reject read/close failures before decoding state.
- Extend the existing repository suite with FIFO snapshot/commit rejection,
  exact byte limits and score recovery. No storage schema changes.


### MB1186 — Reject incomplete dictionary queries

- Check DBI begin, prepare, execute, fetch, finish and rollback outcomes even
  when the connection reports failures without throwing exceptions.
- Publish no dictionary result after an incomplete read or failed rollback.
- Roll back only a transaction successfully started by this solve invocation.
- Extend the existing solver suite with failure injection and DBI true-zero
  execute compatibility. No schema or dictionary data changes.


### MB1185 — Recognize canonical numeric VDM article URLs

- Extract IDs from official /article/ID URLs, matching the route already
  generated by vdm_article_url, in both URL and GUID feed fields.
- Prefer the canonical path ID over numeric query parameters and fragments.
- Retain explicit-ID/GUID precedence and legacy .html identification behavior.
- Cover canonical forms and malformed paths in the existing contract suite,
  plus RSS and Atom integration in the existing parser suite.


### MB1184 — Validate IRC reply limits before numeric conversion

- Require non-reference ASCII decimal values for wrap_bytes and max_lines.
- Malformed Unicode or mixed-script values now use the established defaults
  rather than becoming zero or a numeric prefix and prematurely truncating text.
- Preserve byte limits 120..400, line limits 1..2 and ASCII leading zeros.
- Extend the existing presentation suite through both shared and AI facades.


### MB1183 — Prevent collisions with IRC literal placeholders

- Reserve sanitized NUL/SOH boundaries for renderer-generated literal slots.
- Discard these forbidden controls during entity decoding as well, preventing
  HTML entities from manufacturing internal markers after input sanitization.
- Preserve private-use Unicode text, including marker-like numeric strings,
  without duplicating code spans or interpreting input as array indices.
- Extend the existing inline-code suite with raw, entity and tag collision cases.


### MB1182 — Align DTC presentation limits with source identity rules

- Accept only positive, canonical quote IDs of at most twelve ASCII digits,
  matching dtc_quote_url. Invalid IDs use the existing unknown-ID presentation
  and cannot consume the quote budget or advertise an invalid destination.
- Validate max_lines with ASCII digits before numeric comparisons, preventing
  Unicode-digit numeric-prefix coercion and conversion warnings.
- Extend the existing wire-format suite with identifier and line-limit bounds.


### MB1181 — Keep mixed DTC cards associated with their nearest IDs

- Search permalinks and data-id attributes together in document order rather
  than preferring every permalink over every data-id attribute.
- Keep the nearest preceding identifier, or the first following one when no
  preceding identifier exists, within the existing bounded lookup windows.
- Cover mixed random-page cards and following-identifier fallback in the
  existing parser test. No new project test file.


### MB1180 — Keep Hailo typing parameters finite

- Validate typing coefficient and offset before numeric conversion; malformed
  scalars, references and non-finite values use their independent defaults.
- Prevent NaN from reaching typing timers and reject numeric-prefix coercion
  without warnings. Preserve finite settings, rounding and the 0..15s clamp.
- Extend the existing queue suite; no new project test file.


### MB1179 — Preserve Unicode numbers beside Hailo colour controls

- Restrict IRC decimal colour parameters to ASCII digits in Hailo's
  normalizer, post-editor and context/final-output cleanup.
- Preserve literal Arabic-Indic, fullwidth, Devanagari and mathematical
  digits after colour controls, including mixed and background parameters.
- Keep ordinary ASCII foreground/background stripping and two-digit limits.
  Extend the existing Unicode normalization suite; no new test file.


### MB1178 — Accept UTF-8 byte-order marks in remote VERSION files

- Recognize the raw UTF-8 BOM returned by HTTP::Tiny as well as the decoded
  BOM already supported by compatibility hooks. Strip only one at the start.
- Preserve strict version validation, HTTP diagnostics and mirror fallback;
  partial, repeated or embedded BOMs and HTML remain invalid.
- Extend the existing transport diagnostics test with actual HTTP byte
  fixtures, response preservation and source-attempt counts; no new test file.


### MB1177 — Keep RandomQuote state reads bounded and nonblocking

- Open state and lock files with O_NONBLOCK before checking their descriptor
  type, so a named pipe cannot stall the IRC event loop.
- Protect the opened lock descriptor rather than resolving its path again.
- Bound actual reads to 256 KiB plus one detection byte, retry interrupted
  reads and reject read/close errors before changing the schedule.
- Extend the existing state validation suite with FIFO refusal, recovery,
  exact size boundaries, preserved bytes and private lock permissions.


### MB1176 — Compare version components without numeric rounding

- Keep major/minor components as canonical decimal strings, matching the
  existing exact comparison of development identifiers. Values beyond native
  integer/float precision no longer collapse to equality or infinity.
- Preserve leading-zero normalization, stable/development precedence, Helpers
  compatibility hooks and ordinary version formatting.
- Extend the existing version suite with large adjacent components, reverse
  comparisons, exact details and warning-free parsing; no new test file.


### MB1175 — Refill channel output credit progressively

- Interpret CHANNEL_FLOOD nbmsg_max as burst capacity and duration as full
  refill time. Charge physical IRC lines against a monotonic token bucket.
- Settle elapsed time at the previous rate before adopting changed settings;
  raising capacity grants no extra burst and lowering it clamps credit.
- Keep fresh-send silences, non-punitive queued retries, response expiry and
  the global safety gate. A late global refusal spends no channel credit.
- Preserve legacy debt conservatively and retain slow-refilling idle buckets
  during cleanup. Keep historical full reset when a channel silence expires.
- Update channel/Partyline displays and sample configuration; extend existing
  behavioral tests without adding another test file. No database migration.


### MB1174 — Expire stale deferred responses as a group

- Bound queued response lifetime to 120 seconds on a monotonic clock, shared
  by every physical line. Preserve the original deadline across retries.
- Discard all remaining expired chunks before admission or queue-capacity
  checks; already sent prefixes are never replayed. Legacy entries receive
  one bounded grace period on first observation.
- Count expired responses once and log remaining line counts without message
  content or additional IRC output. Keep existing queue and rate limits.
- Cover expiry boundaries, retries, partial delivery, capacity reclamation
  and metadata preservation in the existing line-cost suite.


### MB1173 — Wait for output capacity without punishing queued retries

- Identify retries by the live channel queue being drained, rather than by
  caller-supplied options. Other channels and retired queues get no exemption.
- At a full channel/global budget, keep deferred lines pending without
  charging rejected attempts or starting a new silence. Charge on admission.
- Preserve existing active silences, fresh-send penalties, physical-line
  accounting and FIFO. Retry pacing and configured thresholds are unchanged.
- Extend the existing line-cost tests with controlled-clock PRIVMSG/ACTION
  coverage for exact window expiry, active silences and queue identity.


### MB1172 — Sleep deferred output through known AntiFlood silences

- Derive queue retry delay from the later active channel/global silence,
  keeping a two-second pacing floor and ten-second policy checkpoints.
- Read deadlines without mutating budgets, querying SQL or refreshing caches;
  continue to re-enter the normal sender for admission and current policy.
- Preserve threshold-triggered silences, FIFO, queue retirement and timer
  error recovery. Full windows without a silence retain ordinary retries.
- Extend the existing line-cost suite with deterministic deadline and actual
  timer-arming checks; no new test file or service/schema changes.


### MB1171 — Account for physical IRC lines in AntiFlood admission

- Charge channel and global budgets for the actual PRIVMSG/ACTION chunk count.
  Admit a complete response only when both budgets fit; otherwise queue its
  individual lines without treating an oversized batch as a flood incident.
- Preserve FIFO across new replies and reblocked lines, retain whole-response
  badword context, and cap deferred output at thirty physical lines.
- Keep no_defer admission atomic and write receipts attached to actual writes.
  Existing parameters, single-line silence policy and drain timers remain.


### MB1170 — Charge global AntiFlood only on admission

- Probe the existing global limit without charging before channel policy;
  commit one global hit only when checkAntiFlood admits the message.
- Locally blocked attempts and queue retries no longer spend other channels'
  global allowance. Recheck on commit to account for nested callback sends.
- Keep existing channel settings, queue behavior and global silence policy;
  add deterministic cross-channel admission and expiry regression checks.


### MB1169 — Preserve active nick-flood windows during cleanup

- Keep nick command history while its newest hit remains inside the configured
  surveillance window, even when NICKFLOOD_STATE_TTL is shorter.
- Preserve the existing cleanup cadence, longer TTL behavior and mute cleanup.
- Extend the existing expired-mute regression with deterministic checks for
  premature eviction, returning nick admission and exact expiry boundaries.


### MB1168 — Keep RSS quota state reads nonblocking

- Open pacing state and locks in nonblocking mode so a FIFO state file cannot
  hang status, reservation or configuration operations before type validation.
- Bound reads to the existing 256 KiB limit even if the file grows after stat;
  apply lock permissions through the checked file descriptor.
- Extend the existing pacing test with real FIFO refusals, preserved object
  modes and the exact size boundary; existing quotas and history remain intact.


### MB1167 — Keep URL shortening responsive with invalid state files

- Refuse non-regular cache and lock files in both shortening clients using
  nonblocking, no-follow opens and checks on the opened file descriptors.
- Bound cache reads even if the file grows after the initial size check;
  preserve the exact original URL and skip HTTP when state is unusable.
- Extend the existing lock regression with real FIFOs, directories, dangling
  symlinks, preserved object modes, and exact state-size boundary checks.


### MB1166 — Trim French Trivia validation overhead

- Normalize each valid answer choice once during catalogue validation while
  retaining the same uniqueness, text and IRC byte-budget checks.
- Keep full-corpus and attribution validation; use a minimal valid document
  for malformed-question tests instead of copying unrelated source metadata.
- Cover normalized answer collisions and answers that normalize to empty.


### MB1165 — Extend bounded cold-probe batching

- Batch twelve additional independent import-order groups across eleven
  existing tests with at most two fresh Perl interpreters per group.
- Retain every original probe program, assertion and import permutation;
  preserve global -w diagnostics for historical -we probes.
- Extend the existing batch regression with six warning-mode assertions.
  The full catalogue remains serial; no application behavior is changed.

### MB1164 — Batch independent cold-import regression probes

- Run the three audited import-order probes two at a time in seven module
  boundary tests; retain their exact scripts, assertions and fresh interpreters.
- Keep the full test catalogue serial. Capture each child's stdout/stderr
  separately, preserve wait statuses and enforce a bounded execution deadline.
- Cover overlap, the two-process ceiling, cold module state, errors, signals,
  large output and timeout cleanup in twenty focused harness assertions.

### MB1163 — Consolidate regression tests and avoid duplicate validation

- Consolidate eleven SafeCalc, UTF-8, Spark and Hailo test files into five,
  retaining unique regression scenarios and removing six historical files.
- Remove eight duplicated SafeCalc assertions, 195 redundant UTF-8 decode
  checks and 120 equivalent collector timing cross-product assertions.
- Keep all UTF-8 byte cut points, timestamp classes, timeout values and
  before/at/after deadline checks. Retained tests detect seven injected or
  historical regressions.
- Pre-commit packages now run targeted tests followed by the complete suite
  once; the fast development lane remains available independently.

### MB1162 — Preserve Unicode digits in Spark generation

- Restrict IRC color parameters to ASCII digits when cleaning context,
  contributions and generated content.
- Preserve visible Unicode numbers after color controls in single-line
  responses and every fork field while still stripping valid IRC colors.

### MB1161 — Validate Spark dry-run generation identities

- Require ASCII generation IDs in inflight identity checks and log metadata,
  preventing Unicode suffixes from coercing to a current generation.
- Omit malformed log IDs without numeric warnings; valid inflight work
  still completes and releases its channel normally.

### MB1160 — Validate Spark dry-run log channels

- Apply the public channel contract before formatting AI dry-run logs,
  rejecting control characters, separators and invalid channel lengths.
- Prevent malformed channel values from forging extra log lines while
  preserving the exact log format for valid channels.

### MB1159 — Reject malformed generations at Spark delivery

- Require ASCII request and current generation IDs at the Sender boundary,
  preventing Unicode suffixes from coercing to a matching event identity.
- Block malformed identities before transport and cooldown updates, leaving
  the next valid delivery available without numeric conversion warnings.

### MB1158 — Reject malformed Hailo generations before queueing

- Require ASCII request generation IDs before creating a post-edit job,
  preventing Unicode suffixes from coercing to a valid live generation.
- Reject invalid submissions without editor, authorization or send callbacks;
  a subsequent valid request continues normally.

### MB1157 — Reject malformed Spark event generation identities

- Require ASCII generation IDs in State, Portal and Mosaic, preventing
  Unicode suffixes from coercing to a current event identity.
- Reject malformed collector begin, collect and closing operations before
  altering active contributions or phase; valid generations remain usable.

### MB1156 — Reject malformed Wit emission generation identities

- Require ASCII digits throughout request and current generation IDs at the
  final emission gate, preventing Unicode suffixes from coercing to a match.
- Retain stale-generation rejection, valid 15-digit IDs and authorization
  ordering without numeric warnings for malformed values.

### MB1155 — Validate Meta-AI integer settings before conversion

- Require complete ASCII digit strings for integer settings, rejecting
  Unicode digit lookalikes and trailing newlines before numeric conversion.
- Preserve per-setting defaults, inclusive bounds and ASCII leading zeros,
  avoiding warnings and accidental zero values for malformed configuration.

### MB1154 — Preserve explicit numeric signs in Hailo edits

- Include attached plus, ASCII minus and Unicode minus signs in numeric
  anchors so provider edits cannot silently add, remove or reverse them.
- Retain punctuation repairs that preserve signed numbers, including
  decimal quantities and Unicode digits.

### MB1153 — Preserve English contracted negation in Hailo edits

- Recognize fourteen additional English negative contractions in post-editor
  meaning checks, preventing their silent addition or removal by a provider.
- Cover straight and curly apostrophes while retaining punctuation repairs
  that preserve the original contracted negation.

### MB1152 — Recognize only ASCII Hailo nickname bucket markers

- Restrict nickname bucket keys and output markers to their generated ASCII
  format, preserving Unicode lookalikes as literal text.
- Avoid numeric conversion warnings and accidental nickname substitution;
  all 32 valid buckets and speaker fallback retain their existing behavior.

### MB1151 — Preserve Unicode digits in Spark input collectors

- Restrict IRC colour parameters to ASCII digits in Observer, Portal and
  Mosaic, preserving visible Unicode digits in context and contributions.
- Keep non-ASCII background suffixes literal, so Mosaic validates the actual
  visible word instead of accepting text after silently removing characters.

### MB1150 — Honor collector closing deadlines starting at zero

- Treat zero as a valid closing timestamp in Portal and Mosaic snapshots,
  so events closed at clock origin expire at the configured deadline.
- Preserve inactive/collecting behavior, missing-timestamp handling and
  positive or fractional closing timestamps.

### MB1149 — Reject non-finite state clocks before mutation

- Reject infinite and overflowing injected clock values in Spark state and
  the conversation flood guard before they can poison channel timestamps.
- Preserve channel state on rejection and allow recovery with a valid clock;
  finite non-negative timestamps retain their existing behavior.

### MB1148 — Round policy retry delays up to the deadline

- Round fractional remaining waits up in Wit, Spark cooldown/silence and
  SparkAction cooldown decisions, preventing advertised retries before the
  current gate opens.
- Preserve exact integer waits, minimum-one-second retries and eligibility
  at the deadline; configured intervals and deadlines are unchanged.

### MB1147 — Decode numeric entities without coercion or overflow

- Require ASCII decimal digits and bound significant numeric digits before
  converting HTML entities in IRC reply presentation.
- Preserve malformed entities literally without conversion warnings, while
  retaining valid Unicode boundaries, leading zeros and inline-code literals.

### MB1146 — Respect countdown completion during loop attachment

- Skip start when loop attachment has already triggered inline expiration
  and cleanup, avoiding an undefined-timer exception after successful work.
- Preserve callback arguments, original exceptions, one-shot cleanup and
  independently scheduled successor timers.

### MB1145 — Keep RandomQuote countdowns consistent at the deadline

- Sample the clock once per scheduled status calculation, using the same
  instant for the deadline comparison and remaining-wait subtraction.
- Prevent negative waits when a deadline passes between clock reads; retain
  zero for overdue schedules and unchanged defaults for unscheduled channels.

### MB1144 — Reject malformed RandomQuote revision tickets

- Validate callback revisions against the persisted integer contract before
  consuming attempts or recording sent quotes. Numeric prefixes, floats and
  other malformed values can no longer match a live revision by coercion.
- Reject invalid revisions without conversion warnings, file writes or lock
  creation; preserve valid ticket ownership and replay protection.

### MB1143 — Keep inline code literal in IRC replies

- Protect matching single-line backtick spans before Markdown, HTML, entity
  and escape processing so code markers and tags remain visible text.
- Preserve surrounding emphasis, escaped backticks, IRC control filtering,
  byte budgets and truncation; retain ordinary fenced-block handling.

### MB1142 — Preserve Unicode digits when removing IRC colours

- Match only ASCII digits in IRC colour codes in Wit/Quip inputs, conversation
  decisions and AI reply presentation. Arabic, Persian and fullwidth digits
  next to colour controls remain message content instead of disappearing.
- Retain foreground/background colour stripping, input immutability and
  numeric-only conversation messages.

### MB1141 — Deliver conversation completions at most once

- Guard each asynchronous conversation submission before invoking consumer
  code. Duplicate or late callbacks cannot replace the first result.
- A client exception after completion, including a synchronous consumer
  exception, no longer invokes the consumer again with a provider failure.
- Preserve launch return values and independent subsequent submissions.

### MB1140 — Reject ambiguous Unicode digits in AI integer limits

- Require ASCII decimal digits for token limits and request timeouts before
  numeric comparison or conversion. Mixed-script values can no longer be
  silently truncated to their ASCII prefix or emit conversion warnings.
- Preserve valid ranges, leading zeros and caller data; reject invalid limits
  consistently in builders, summaries and cache identities.

### MB1139 — Normalize AI request purposes consistently

- Use the trimmed purpose for passage-catalogue validation so surrounding
  whitespace cannot bypass required identifiers or reject valid catalogues.
- Build requests and summaries with that same normalized purpose while
  preserving caller data, purpose case and the generic default.

### MB1138 — Preserve Hailo queue identity during filtered selection

- Remove the exact accepted reply when a selection predicate prunes or consumes
  the queue, instead of taking another reply at a stale array index.
- Skip removed candidates, defer newly enqueued entries to the next selection,
  and preserve FIFO, expiry accounting and predicate exception isolation.

### MB1137 — Keep EventBus priority ordering finite and warning-free

- Fall back to priority zero for malformed numeric strings, NaN, infinity and
  overflowing numeric priorities before sorting plugin listeners.
- Preserve finite numeric conversion, equal-priority registration order,
  one-shot cleanup and listener exception isolation.

### MB1136 — Reject non-ASCII digits in version identities

- Reject Unicode digits in major, minor and development fields before numeric
  conversion or version ordering, avoiding warnings and misleading comparisons.
- Preserve ASCII stable/development formats, leading-zero normalization,
  timestamp separators and long development identifiers.

### MB1135 — Evaluate long calculator sign chains without recursion warnings

- Consume consecutive unary plus/minus signs iteratively, avoiding deep
  recursion warnings for valid expressions within the 128-character limit.
- Preserve sign parity, exponent precedence, signed exponents and existing
  length, numeric, domain and division-by-zero guards.

### MB1134 — Preserve replacement characters at UTF-8 truncation boundaries

- Stop decoding before incomplete trailing UTF-8 sequences instead of deleting
  genuine U+FFFD characters from the retained message prefix.
- Preserve replacement markers for malformed complete bytes, encoded output,
  caller buffers and the existing suffix-outside-budget contract.

### MB1133 — Preserve raw UTF-8 when appending a truncation suffix

- Encode character suffixes before appending them to truncated UTF-8 bytes,
  preventing mojibake and inflated IRC wire lengths.
- Preserve already encoded suffixes, character input, caller buffers and
  the legacy contract that the suffix sits outside the content budget.

### MB1132 — Preserve Unicode in mixed search arguments

- Decode each Wikipedia and DuckDuckGo argument before joining the query,
  preserving accents when UTF-8 bytes and decoded text are mixed.
- Reject malformed UTF-8 even beside decoded arguments; preserve caller
  values and the existing query size, argument count and control limits.

### MB1131 — Reject malformed metric labels without losing existing series

- Reject invalid label containers, names and reference values before changing
  counters, gauges or histograms; never collapse them into unlabelled series.
- Reserve the histogram `le` label for generated bucket boundaries. Preserve
  Unicode, escaping, empty labels and valid subsequent observations.

### MB1130 — See one Mediabot instance live in Grafana

- Add an importable dashboard for one bot with IRC and database status,
  per-minute activity and recent channel and command rankings.
- Document setup from the metrics endpoint to Grafana in English and
  French, with a sample scrape configuration and troubleshooting.


### MB1130 — Contain radio status provider and JSON failures

- Keep `/api/radio/status` responses valid when providers throw exception
  objects or return data that cannot be encoded as JSON.
- Keep diagnostic details in the local log; expose stable error messages
  through the HTTP endpoint. Preserve successful UTF-8 responses.


### MB1129 — Keep update completion pending until the IRC write

- Consume the post-update marker after the IRC socket write completes.
  AntiFlood refusals, disconnects and write failures leave it on disk.
- Keep one write in flight and retry on the next matching login or self-JOIN.


### MB1128 — Keep Wiktionary definitions readable on IRC

- Decode `!define` arguments before joining them and encode the query
  only when building the Wiktionary URL, preserving accents in the reply.
- Skip definitions that are empty after removing HTML and decoding entities.
  Keep the configured language first and the existing fallback order.


### MB1127 — Unify reminder cancellation

- Share one cancellation path between `remind` and `tell`. Single and
  bulk requests only mark the caller's pending reminders as cancelled.
- Reject trailing arguments before any write. Report database failures
  privately and use the confirmed number of affected rows.


### MB1126 — Restore channel karma shorthand

- Accept `nick++` and `nick--` in ordinary channel messages when the literal
  nick is present. Keep explicit votes, cooldowns and anti-abuse checks.
- Remove departed nicks from current and buffered NAMES lists across
  channel and nick letter case. Clear stale lists when the bot rejoins.


### MB1125 — Finish worker termination without leaving children behind

- Send KILL before the finalization backstop releases a worker whose child
  is still running. Preserve the first timeout or cancellation and reject
  cancellation from a process that inherited the worker handle.


### MB1124 — Keep forked workers inside their process boundary

- Report false or overloaded child exceptions as failures. Exit the child
  if its entry point unexpectedly throws or returns, without resuming the caller.


### MB1123 — Recover scheduler tasks after object exceptions

- Keep exception formatting from interrupting timer cleanup. A failed
  calendar re-arm or partial periodic start leaves a task that can be restarted.


### MB1122 — Keep unsent RSS articles pending

- Only acknowledge automatic RSS announcements after the connected IRC
  output path accepts an immediate send. Retry articles refused by AntiFlood
  or during disconnection through the existing polling schedule.


### MB1121 — Share Quotegame rounds across channel letter case

- Use one round, countdown and scoreboard for `#Test` and `#test`.
  Keep the original channel spelling in database queries and IRC replies.


### MB1120 — Distinguish Quotegame database failures from empty reads

- Give the requester a private database error on failed prepare, execute
  or fetch. Keep the current score and round state.
- Report no eligible quotes only after a confirmed read. Close the
  statement without letting cleanup mask the query outcome.


### MB1119 — Release Quotegame timers safely

- Use the shared countdown cleanup for Quotegame and detach cancelled
  timers from their owning loop. An old expiry cannot close a rearmed round.
- Release the timer before announcing the answer. If setup fails, keep
  the existing deadline check on the next channel message.


### MB1118 — Keep paced PRIVMSG replies on their original IRC connection

- Drop unfinished paced replies and queued successors when IRC is replaced.
  A retired pump cannot send to or rearm the replacement connection.
- Preserve same-connection order and timer recovery. Exercise both late
  timers and connection changes inside the guard or the send itself.


### MB1117 — Drop paced private notices when the IRC connection changes

- Start a fresh NOTICE queue for a replacement connection. Old timers
  release their slots without sending to the same nick on the new connection
  or adding to its pacing delay.
- Suppress fallback sends if the connection changes during timer setup.
  Keep same-connection FIFO, pacing and fallback unchanged.


### MB1116 — Keep deferred AntiFlood output on its original connection

- Retire deferred PRIVMSG and ACTION queues when the IRC object changes.
  A countdown from a retired queue cannot send or rearm another queue.
- Keep reflood reinsertion scoped to the exact queue being drained.
  Reusing the current IRC object preserves pending sends and FIFO order.


### MB1115 — Retire removed timers even if cursor cleanup fails

- After a confirmed autocommitted timer deletion, an exception while
  closing the SQL cursor no longer prevents stopping the runtime timer.
  Apply the same cleanup when the stored row was already absent.
- Keep the timer running if the database deletion fails. Verify both
  outcomes with real SQLite deletes and native timer handles.


### MB1114 — Let only the current database timer write to IRC

- Before writing, a reloaded timer verifies that it is still the exact
  handle registered for its name. Callbacks from staged, rolled-back or
  replaced timers stay silent, even when a replacement uses the same name.
- Keep the active timers running if a reload fails. Exercise actual
  IO::Async timer events with a private SQLite database and an injected
  native start failure.


### MB1113 — Publish top sayings only after a complete read

- Give a private database error if !topsay cannot prepare, execute or
  read its query. A failed cursor cannot publish a partial ranking, a
  false empty response or a success audit.
- Keep successful empty results, literal nickname matching and existing
  pagination. Test the command with successful, empty and failed reads.


### MB1112 — Require a complete co-presence read for compatibility

- Abort !compat with the existing private database error if the co-presence
  query cannot prepare, execute or finish reading its rows.
- Keep zero points for a successful empty result. A failed or partial read
  cannot publish a score, count as a successful command or award progress.
- Exercise the real scoring path with complete, empty and interrupted
  cursors, including both reported errors and exceptions.


### MB1111 — Keep RSS retry intervals after worker-side failures

- Record an unsuccessful worker result in the parent when the worker
  could not persist its poll attempt, including isolated DB failures.
  Use the feed's normal interval to avoid retrying on every scheduler tick.
- Do not repeat a fetch error already recorded by the worker. The fallback
  stores a bounded error code and preserves successful poll timestamps,
  HTTP validators and pending articles.
- Exercise retry timing and the parent fallback against a real SQL
  repository with an isolated connection failure and a refused child write.


### MB1110 — Measure public command cooldowns by elapsed time

- Use the monotonic clock for public command admission, as in private.
  A wall-clock correction no longer releases a blocked command early or
  extends its cooldown. Round remaining time up to whole seconds.
- Keep public channel keys, command aliases, operator overrides and purge
  behavior. A missing reservation admits immediately, including when the
  monotonic clock starts at zero.
- Exercise forward and backward wall-clock jumps, fractional waits and
  exact expiry through the native operator and command-admission fixture.


### MB1109 — Keep one karma history per channel

- Key the bounded in-memory karma history by the same lowercase channel
  identity as the channel cache. Varying the letter case no longer splits
  the vote history or hides recent changes from IRC, Partyline or the stats commands.
- Keep the requested channel spelling in replies and keep SQL writes and
  all-channel reads unchanged. The existing purge can now find the live ring.
- Exercise mixed-case writes and reads in the native SQLite fixture, including
  fallback history and another channel with the same target.


### MB1108 — Keep Liquidsoap reads within their own deadline

- Wait for the response with a monotonic deadline rather than a process-wide
  alarm. Keep the caller's timer in place and honor subsecond read timeouts.
- Do not renew the budget when fragments arrive. Retry interrupted waits
  and reads with the remaining time; retain the response cap and first frame.
- Exercise the deadline and caller alarm on loopback alongside the existing
  normal responses, line-injection checks and connection reset scenarios.


### MB1107 — Resolve IPv6 hosts for whereis

- Look up numeric IPv6 and IPv6-only WHOIS hostnames through the existing
  asynchronous country lookup. Canonicalize literals without DNS and keep
  IPv4 preference when a hostname has both families.
- Keep Undernet hidden hosts out of DNS and HTTP. Send only a numeric address
  to country.is and retain the existing timeout, TLS and private reply path.
- Replace source-only lookup assertions with a native fixture that exercises
  numeric addresses, resolver results and failure paths without live traffic.


### MB1106 — Preserve newer passwords during lazy bcrypt migration

- Let login and ident upgrade a legacy credential only if the stored bytes
  still match the value that was verified. A password reset committed before
  the upgrade wins, even when the two values compare equal under the column
  collation.
- Treat a successful SQL statement with zero affected rows as a skipped
  upgrade. Keep driver details out of migration logs and preserve the
  authentication outcome of the already verified request.
- Exercise both paths with two real SQLite connections and bcrypt. Replace
  duplicate source pins with tests for normal migration, a concurrent update,
  rejected credentials and a failed write.


### MB1105 — Bound the lifetime of metrics HTTP connections

- Close metrics HTTP connections ten seconds after acceptance if the client
  never finishes its request or the response cannot drain. Receiving more
  bytes does not renew the deadline.
- Tie each deadline to its stream and each stream to the listener. Stopping
  the server closes accepted clients as well as the listening socket.
- Exercise timeout, shutdown, restart and HTTP 431 over real loopback sockets.
  Keep representative UTF-8 and header-limit coverage while dropping
  duplicate assertions and source-text checks.


### MB1104 — Retire command cooldowns with purged channels

- Clear public command cooldown timestamps by their actual command:channel
  identity after a channel purge commits. A re-added channel can start with
  fresh admission instead of inheriting reservations from its deleted state.
- Match the whole case-normalized channel after the first separator, retaining
  other channels, similar names, private cooldowns and existing rollback rules.
- Extend the existing native SQLite purge fixture with complete cache-state
  checks and ten purge/re-registration cycles through real cooldown admission.
  Remove ten source pins and 23 copied cleanup assertions now covered natively;
  one new grouped check replaces them: 32 fewer assertions, no new test process.


### MB1103 — Never turn an invalid timed ban into a permanent ban

- Bound temporary bans to 2,147,483,647 whole seconds. Compare normalized
  decimal digits before numeric coercion/multiplication, so oversized minute,
  hour, day or week inputs cannot become scientific notation or infinity.
- Reject invalid, fractional, negative or oversized expires_seconds before
  lookup/INSERT instead of silently substituting SQL NULL. Preserve explicit
  zero/undefined permanence, ordinary durations, leading zeros and SQL-owned
  expiration timestamps. Public ban/kickban/kb refuse before MODE or KICK.
- Extend the existing native SQLite ban probe and command fixture with three
  grouped checks. Remove six copied normalization assertions that endorsed
  invalid-seconds-to-permanent behavior and 32 extracted parser assertions
  superseded by native unit/storage coverage. Keep SQL-clock and Spotify tests.
  Thirty-five fewer assertions, with no new test process, dependency or schema.


### MB1102 — Confirm radar reads before announcing activity

- Require each standard radar query to prepare, execute and finish fetching
  successfully before publishing the report. A failed or partial read now
  produces one private database-error notice instead of a fabricated calm
  channel, incomplete newcomer/talker list or 9,999-hour ghost activity.
- Check DBI EOF errors before cleanup; retain complete results even if finish
  throws, and reject absent aggregate rows without confusing valid SQL NULLs
  with failures. Keep normal formatting, binds, thresholds and calendar mode.
- Extend the existing SQLite radar fixture with three grouped native checks
  for valid reports, 44 failure/recovery cycles and 20 cleanup scenarios.
  Reuse entry-point coverage across those real reports instead of three
  duplicated calendar-forwarding assertions: no additional assertion, test
  file, child process, sleep, dependency or schema change.


### MB1101 — Keep invalid weather responses out of IRC and cache

- Validate successful wttr replies before publishing: one nonempty plain-text
  line, at most 2,048 wire bytes, without control codes or HTML markup.
  Limit the HTTP body to 16 KiB; preserve Unicode, existing UTF-8 bytes,
  weather symbols, normal CRLF framing and textual comparisons such as <5.
- On malformed success, retain confirmed cached text and its original timestamp.
  Recheck the fifteen-minute fallback limit after the request and allow the
  next normal refresh; never publish or log the rejected provider body.
- Extend the existing native registered-command fixture with two grouped checks
  for valid output, failed bodies, cache expiry and recovery. Remove two older
  source/mirrored weather cases now covered by native URL and HTTP fixtures:
  fifteen fewer assertions and two fewer test processes.


### MB1100 — Keep explicitly refused reminders pending

- Inspect the normal outgoing acceptance result after claiming a reminder.
  A badword rejection or full AntiFlood queue now conditionally restores the
  same stored row to pending and skips the next recurrence until acceptance.
- Keep accepted immediate/queued output and transport exceptions claimed to
  retain at-most-once attempts. Guard release by ID, channel, sender, recipient,
  exact stored message and state; never overwrite a concurrent row change.
- Match claim/release message snapshots by HEX bytes under case-insensitive
  SQL collations. Bound release-failure diagnostics and preserve stored tags,
  formatting, three-due-message budget and local calendar scheduling.
- Add four grouped native SQL/output checks to the existing fixture, update
  the prior false-output contract, remove seventeen mirrored assertions and
  three superseded JOIN delivery source pins:
  sixteen fewer assertions with no new test file, child process or sleep.


### MB1099 — Add a public IRC response timer with !ping

- Register the native public `ping` command with the fixed one-line response
  `POng ! [1.334s]`, using a local monotonic clock and three decimal places.
  The value covers IRC ingress through reply preparation, including observer,
  SQL and AntiFlood queue time; it is not a client network round-trip estimate.
- Keep the receipt stamp local to each incoming message and restore it after
  nesting or exceptions. Deferred/reflooded pings retain only that scalar;
  ordinary queue shapes, FIFO, caps and all command/output guards remain intact.
- Render before final badword filtering/history/wire, without an API, probe,
  sleep, login, chanset or schema change. Add help and regenerate inventory.
- Add four grouped native checks to the existing output case and remove three
  superseded wrapper source checks: one extra assertion, no new test process.


### MB1098 — Share outgoing badword rules across channel spellings

- Key PRIVMSG/ACTION badword caches by the channel registry's lowercase
  identity. Changing a target's display casing can no longer miss confirmed
  rules during a SQL failure or reuse a stale empty list after a rule change.
- Invalidate that shared identity after successful add/remove commands, keeping
  the historical display/typed-key cleanup and preserving no-op/failed writes.
  Retain the original SQL bind, wire/history targets, TTL and failure policy.
- Replace nine mirrored-filter assertions with four grouped native checks in
  the existing output case: 32 mixed-case read/fault scenarios, four real
  command cycles and eight failed-write controls. Keep unrelated antiflood
  coverage; five fewer assertions, with no new test file or child process.


### MB1097 — Keep stats elapsed ages independent of the host timezone

- Ask SQL for UNIX_TIMESTAMP values alongside first-seen, last-message and
  last-seen labels. Preserve each timestamp with the selected live/archive
  extremum instead of reinterpreting database wall time in Perl's timezone.
- Render elapsed ages from one current-clock sample, retaining existing units,
  counts, date labels, rank, karma, achievements and self-seen suppression.
  Future or unavailable epochs keep their labels without a fabricated age;
  epoch zero remains a valid timestamp.
- Replace ten source/mirrored achievement checks with ten native handler/SQLite
  checks in the same test file. One isolated probe covers 60 host/session
  timezone and DST-date combinations plus empty, future and metadata controls,
  without changing the database schema or increasing the assertion count.
  Give the existing activity-counter SQLite fixture its SQL epoch function.


### MB1096 — Score compatibility vocabulary as Unicode words

- Decode UTF-8 rows once and normalize canonical accents before lowercasing
  compatibility vocabulary. Raw DBI bytes and decoded text now agree for
  accented and non-Latin words, with the shared legacy-byte fallback retained.
- Count letters, attached marks, numbers and underscores as words; punctuation
  and emoji separate them. Apply the four-character minimum after normalization,
  without stripping accents or awarding vocabulary points for emoji bytes.
- Preserve frequency ordering, the stable lexical cutoff, top-100 vocabulary,
  SQL sampling and the hours, karma and co-presence components and output.
- Extend the existing seeded handler probe through real SQLite TEXT/BLOB reads.
  Run all cases in four children instead of fourteen; replace two obsolete
  compat source pins and the archive tokenizer pin with two grouped native
  assertions: one fewer assertion overall.


### MB1095 — Preserve working SQL timers after an incomplete reload

- Confirm prepare, execute and the complete DBI fetch before replacing the
  live timer set at IRC login/reconnect. Both returned errors and RaiseError
  exceptions retain the previously running timers and return a failed reload.
- Check the statement error before cursor cleanup; a false or throwing finish
  cannot turn a partial read into an empty snapshot or invalidate a confirmed
  complete read. Failure diagnostics expose a fixed phase, without raw errors.
- Keep fresh timers detached until the full read succeeds, preserve the
  existing add/start rollback and cancel old pending responder replies as before.
- Consolidate redundant source-text checks into the existing native timer
  probe: 30 read-failure cases and six confirmed-read controls, using the real
  event loop, Periodic timers and private SQLite. No extra process or delay;
  18 fewer assertions overall and one fewer test file.


### MB1094 — Keep paced IRC output moving after object exceptions

- Treat exception objects as a fixed scalar diagnostic before logging a paced
  PRIVMSG failure. Never invoke their boolean/string overloads in the pump;
  an exception formatter can no longer escape and strand every queued batch
  behind an active queue with no timer.
- Bound scalar diagnostic payloads to 512 characters while retaining existing
  whitespace normalization and best-effort logging. A missing or failing logger
  cannot stop delivery of the remaining chunks or successor batches.
- Keep FIFO spacing, accepted-chunk counts, per-target isolation and the rule
  that an attempted send is never replayed. Immediate no-loop output still
  propagates its original exception unchanged.
- Add four grouped checks to the existing native timer case, covering real
  IO::Async occurrences, three send positions, scalar/object exceptions,
  logger failure/absence and payload/notifier cleanup. No new test file or
  process, dependency, schema, configuration or VERSION change.

### MB1093 — Share karma guard identity and make operator resets precise

- Key the 30-second vote cooldown and distinct-voter brigade window by the
  same lowercase channel identity as the channel cache. Automatic and explicit
  votes can no longer split either guard by changing channel letter case.
- Make partyline .flushcooldown nick #channel remove that voter's actual
  voter:recipient reservations in that channel. Channel-only resets use the
  same key; preserve other voters/channels and accept the native IRC prefixes.
- Require an empty argument list for a global reset. Malformed scope now shows
  usage instead of silently clearing every channel's cooldown. Refresh help.
- Replace 13 mirrored assertions in the existing brigade case with eight
  grouped native scenarios using real SQLite writes and the partyline
  dispatcher. No additional test file, process, sleep, dependency, schema,
  configuration or VERSION change.

### MB1092 — Restore and confirm database session initialization

- Pass one static mariadb_init_command as a DBI attribute on all three
  connection paths (never in the DSN, whose parser splits UTC colons) so
  transparent driver reconnects restore UTC on the same handles retained by
  historical callers. Explicit setup confirms the configured charset/collation;
  native transparent reconnects retain the driver’s existing UTF-8 policy. Keep canonical
  auto-reconnect compatibility and worker auto-reconnect disabled.
- Share checked explicit session setup across startup, reconnect and isolated
  workers. Confirm prepare/execute/statement error before cleanup; stop at
  the first failed setting and disconnect the unpublished candidate handle.
- A failed reconnect stays unavailable and records failure; isolated setup
  never replaces the parent handle. Keep latin1/off/fallback modes, timeouts,
  socket-driver behavior and successful zero-row SET acknowledgements.
- Add five grouped native checks in the existing DB lag case, with no server,
  credential, network, new process or new test file. No schema, configuration,
  dependency or VERSION change.

### MB1091 — Keep Hailo lifetimes on coherent elapsed clocks

- Measure default Hailo cooldowns, flood windows, queue TTL and post-edit
  context/reply age with CLOCK_MONOTONIC rather than the civil clock.
- Let a post-edit runtime follow its supplied queue clock unless its own clock
  is explicit; give an implicit queue that same injected clock. Expose the
  queue clock through now() without requiring it from external queue adapters.
- Retain the runtime-owned submission timestamp through provider handoff.
  A queue timestamp with a different origin can no longer make a late reply
  appear fresh or make a fresh reply expire immediately.
- Add four grouped behavioral checks to the existing policy/queue/runtime
  cases, covering exact fractional TTL, cooldown/flood boundaries, implicit
  and external queues, timely delivery and context expiry. No sleep, network,
  new test file, dependency, configuration, schema or VERSION edit.

### MB1090 — Share poll tallying and observe expiry in read views

- Compute voter counts, weighted scores and tied winners through one shared
  tally used by vote, status, result and manual closure. Read ballots once
  instead of repeatedly scanning every voter for every option.
- Make pollstatus and pollresult observe the same strict deadline boundary
  as vote/unvote. An overdue status announces expiry once; results directly
  show Closed while preserving every ballot and other channels.
- Keep the exact-deadline inclusive rule, explicit extension of an unobserved
  late poll, option-order ties, default weights, formatting and metrics.
- Replace 14 historical source/mirrored-algorithm checks in the existing poll
  winner case with eight grouped native behavioral checks. Cover all four
  views, weighted ties, empty polls, deadline transitions and bounded ballot
  reads without a timing benchmark. No new test file, schema or VERSION edit.

### MB1089 — Three DDG previews with correctly owned snippets and targets

- Read modern rendered result cards as well as legacy HTML. Exclude DDG/Bing
  advertising redirects and sponsored cards before selecting or shortening
  the first three distinct organic targets. Never borrow a neighbouring card's
  snippet when wrappers change or an individual excerpt is missing.
- Use the existing bounded Chromium helper when HTML supplies no complete list.
  Keep regional channel language, native worker isolation and destination-only
  private shortening. Actual verification pages remain failures.
- Send exactly three ranked preview lines when three results exist: bold title,
  that result's excerpt, light-blue underlined target. No extra topic-summary
  line or Aperçu label. Retain an unlabelled abstract only as a degraded reply
  when both web paths fail; never manufacture ranked hits or keyword links.
- Bound rendered DOM at 2 MiB, worker JSON at 32 KiB and lookup at 40 seconds;
  cancellation lets the native browser finish cleanup before the worker exits.
  Reuse the eight grouped DDG checks, including one native browser fixture.
  No provider, dependency, configuration, schema or VERSION edit.

### MB1088 — Compact ranked DDG destinations and remove keyword-search links

- Show a brief preview followed by the first three unique organic titles and
  actual destinations, packing ranked cards into one IRC line when they fit.
  The preview reuses the first result's excerpt and source attribution, so a
  successful HTML search needs no additional lookup or duplicate source URL.
- Keep light-blue underlined private short URLs and whole original URLs when
  shortening fails. Wrap complete cards at 400 UTF-8 bytes, never discard the
  third target to save a line. Allow up to four DDG lines only for long-URL
  wrapping; Wikipedia's existing two-line delivery limit is unchanged.
- Remove the generated keyword-search URL and its shortening request. Reject
  DDG query/category/navigation URLs as result destinations or preview sources.
  A blocked web lookup retains one explicitly labelled preview-only reply if
  available, rather than claiming to have retrieved three ranked results.
- Retain DuckDuckGo-only operation. Its Instant Answers endpoint cannot supply
  the top three web results; a web challenge therefore remains a real limit,
  not silently replaced with related topics or a different search provider.
- Update the same eight grouped native checks: two-line packing, exact targets,
  long-URL wrapping, control/UTF-8 budgets, no keyword-link shortening and one
  real fork/pipe. No new test file, dependency, key, schema or VERSION edit.


### MB1087 — Show real DuckDuckGo topic previews when web results are unavailable

- Ask DuckDuckGo's Instant Answers endpoint for a plain localized abstract
  when the HTML search cannot be read. Require a title, nonempty summary and
  valid HTTP(S) source URL, including valid JSON returned with HTTP 202.
- Display an explicitly labelled preview and its source link, followed by the
  full browser-search link. Keep up to three ranked organic results when the
  HTML search succeeds; instant answers are never relabelled as ranked hits.
- Send the channel language/region and mark Wikipedia source language when
  it differs. Keep private child-side shortening, bold titles, light-blue
  underlined links and the 400-byte UTF-8 budget. Retain the search-link
  fallback when neither interface supplies a usable answer.
- Bound the additional JSON body to 128 KiB and request to eight seconds;
  allow 24 seconds for the worker including HTML and private shortening.
  Ignore automatic redirects, HTML answers and unrelated topic categories.
- Extend two groups in the existing eight-assertion DDG case, with no new
  test file, process, provider, key, dependency, schema or VERSION edit.


### MB1086 — Deliver three DuckDuckGo results through the full search pipeline

- Raise DDG extraction and rendering to three unique organic results, and
  allow the shared parent delivery to send all three. Preserve the existing
  two-line guard for Wikipedia and the single browser-search fallback.
- Keep ranked titles, snippets, channel language/region, destination-checked
  private short URLs and 400-byte styled replies. Bound worker output at
  32 KiB for three structured hits; keep the existing 16-second deadline.
- Remain DuckDuckGo-only. A challenge or unavailable response still produces
  one honest search link, never three invented or relabelled fallback hits.
- Extend the existing native DDG case to exercise three results and exclude
  a fourth, including three child-side shortening calls and three parent-side
  IRC replies. Eight assertions retained; no new case, dependency, schema,
  configuration or manual VERSION change.


### MB1085 — Label usable DDG search links instead of failed result previews

- Represent the browser-search fallback as search_link, distinct from parsed
  result hits. A valid search URL now displays the localized search label and
  original keywords, without a fake rank or unavailable-result excerpt.
- Keep genuine result cards, empty-result messages, worker failure messages,
  shortener destination validation and the light-blue underlined link style.
  Include the same channel-region parameter in the browser search link.
- Extend the existing DDG case with the reported fallback and French/English/
  Spanish rendering regressions, keeping eight grouped assertions. No new test
  file, process, dependency, schema, configuration or manual VERSION change.


### MB1084 — Gate Wikipedia by channel and add themed DuckDuckGo search

- Add independent, default-off Wikipedia and ddg chansets. Authorized native
  chanset +Wikipedia/+ddg registers only its missing catalogue row and enables
  the requested channel, without a schema migration or automatic activation.
- Share bounded query/language handling and asynchronous search lifecycle.
  Fresh checked policy reads and channel policy epochs suppress disabled or
  superseded replies, including disable/re-enable during a pending lookup.
  Preserve Wikipedia language selection, summaries, limits and existing tests.
- Add native public ddg <keywords>: one localized DuckDuckGo HTML search,
  up to two organic results with plain snippets, private shared URL shortening
  in the worker, navy/white duck badge, bold titles and light-blue underlined
  links. Keep each message within 400 UTF-8 bytes and never cut a URL.
- Distinguish explicit empty results from service errors, challenges and
  unknown markup. When results are unavailable, offer a clearly labelled
  search link; preserve original destinations when shortening is unavailable.
- Add eight grouped native behavior checks, including real SQL chanset
  authorization and one real fork/pipe with the native shortener contract.
  Keep the ten Wikipedia checks, update catalogue/help counts and regenerate
  the inventory. No new dependency, API key or manual VERSION change.


### MB1083 — Search Wikipedia in the channel language

- Add the native public `wikipedia <keyword>` command. Reuse the channel
  language policy: LangFR, LangES, then main.LANG, with English when absent
  or invalid. Normalize regional language tags to their base edition.
- Search the selected Wikipedia edition and return the first article's title,
  plain introductory extract and article link in one sanitized, UTF-8-safe
  IRC reply of at most 400 bytes. Empty searches and service failures remain
  distinct; a missing localized article does not silently switch to English.
- Run the single verified HTTPS request in the existing AsyncWorker, with
  two pending searches per bot, bounded input/body/output and a 12-second
  worker deadline. Release each reservation once, contain launch/delivery
  failures and suppress stale replies after transport/channel replacement
  or shutdown. Never run a blocking lookup as a fallback in the IRC loop.
- Add ten grouped behavioral checks, including a real local fork/pipe and
  event-loop responsiveness; update four existing catalogue/help count cases
  and regenerate the command inventory. No live network in the test suite.
- No schema, API key, dependency, new configuration or manual VERSION change;
  previously qualified fixes remain intact.


### MB1082 — Prepare command entries before changing their live namespace

- Materialize the complete registry entry, including plugin-owned metadata,
  before validating or changing live command/alias maps. A tied metadata copy
  that throws can no longer strip the existing command of its old aliases.
- Run namespace conflict checks after metadata materialization. A command or
  alias registered reentrantly while metadata is read remains visible and
  cannot be stolen by the outer registration/replacement.
- Preserve exception identity, normalization, handler/metadata fields, the
  historical shallow metadata copy, source isolation and successful alias
  replacement/removal. Independent changes performed by plugin callbacks are
  retained; this does not roll back arbitrary plugin side effects.
- Extend the existing native failed-replacement case with enumeration/fetch
  failures and reentrant namespace collisions. Group old behavior checks and
  retire two redundant source pins: seven instead of 15 assertions, no new
  test file, process or wait.
- No schema, dependency, configuration or manual VERSION change; previously
  qualified fixes remain intact.


### MB1081 — Release retired IRC countdowns before they expire

- Keep only a weak notifier reference in the shared IRC countdown callback.
  Early stop/remove followed by release of the notifier's owners no longer
  leaves the helper's timer/callback cycle retaining its payload and loop.
- Hold a separate strong notifier owner during setup and return. Preserve
  loop ownership, normal expiry, callback arguments, single-use completion,
  lazy IO::Async loading and constructor/add/start exception propagation.
- Skip already completed cleanup when inline expiry precedes a setup error,
  preserving the original exception object instead of calling an erased
  cleanup callback. Caller-owned cycles and explicit cancellation policy remain
  the responsibility of their owners; stop alone does not revoke callbacks.
- Extend the existing native IO::Async case with repeated early removal and
  inline completion/error regressions. Reduce the redundant mixed-output loop
  from 50 to six rounds and group related checks: 15 instead of 128 assertions,
  no new test file, process or wait.
- No schema, dependency, configuration or manual VERSION change; previously
  qualified fixes remain intact.


### MB1080 — Confirm RSS reads before publishing rows or suppressing articles

- Share one checked cursor reader across the seven RSS repository SELECT
  paths. Prepare/execute/fetch failures now remain failures instead of becoming
  missing feeds, empty lists or partially accepted announcements.
- Check DBI err before cleanup, finish every acquired read statement and
  expose only a fixed operation/stage error. Cleanup exceptions cannot erase
  the read decision. Preserve successful empty results and detached rows.
- In paced delivery, require the complete latest-candidate read before marking
  older articles as suppressed. A failed read can no longer discard them or
  make the poller report success; a later healthy poll can recover normally.
- Preserve SELECT SQL, binds, ordering, limits, validators, pacing and write
  operations. Replace read source pins and duplicate assertions in existing
  case 902 with native DBI/poller regressions: nine instead of 18 assertions,
  no new test file, process or wait.
- No schema, dependency, configuration, persistent-data migration or manual
  VERSION change; previously qualified fixes remain intact.


### MB1079 — Bound HTTP circuit metadata across failed origins

- Cap the shared API v3 HTTP service's failure tracker at 128 origins,
  independently of successful response caching. Distinct failed destinations
  can no longer grow the service's retained failure metadata without a bound.
- Reclaim closed/expired origins before open circuits, then the least recently
  failed entry. Use a serial independent of civil-clock corrections. A full
  tracker of open circuits still admits a new origin by evicting its oldest
  failure entry; an evicted origin starts a fresh failure streak.
- Preserve the three-failure/60-second circuit, shared-origin policy, success
  reset, cache/inflight limits and revoked/duplicate completion guards. Expose
  the bound in the existing machine-readable and written API contracts.
- Extend the existing native HTTP service case with five grouped regressions.
  Remove its repeated happy-path callback-count assertion from the fetch
  helper; dedicated callback/lifecycle coverage remains. 58 instead of 79
  assertions, no new test file, process or wait.
- No schema, dependency, configuration or manual VERSION change; previously
  qualified fixes remain intact.


### MB1078 — Retry achievement identity touches after failed persistence

- Publish an alias's hourly touch stamp and cached display only after both
  identity/profile timestamp writes succeed. A failed prepare/execute can no
  longer consume the hour and suppress the next observation's retry.
- Keep both idempotent writes best-effort, contain DBI exceptions, inspect err
  before cleanup and finish acquired statements. Partial SQL success remains
  possible; the next observation retries both without inventing cache success.
- Re-arm a touch after a civil-clock rewind instead of retaining a future
  cache stamp. Preserve the normal 3 600-second boundary and per-alias scope.
- Extend the existing isolated native achievement probe with prepare/execute
  failures, recovery, cleanup and clock/scope regressions. Group redundant
  identity/schema contract boundaries while retaining every condition: six
  fewer assertions, no new test file, wait or probe process.
- No schema, dependency, configuration, merit data or manual VERSION change;
  identity recognition and previously qualified fixes remain intact.


### MB1077 — Replace user authority only after a confirmed role read

- Clear a User object's previously loaded role before refreshing USER_LEVEL.
  A missing role, missing database/role ID or failed SQL read can no longer
  retain old Owner/Master/Administrator authority on that object.
- Publish the replacement only after a successful fetch with no DBI error.
  Contain prepare/execute/fetch exceptions, finish acquired statements and
  decide read status before cleanup can clear err. Report only a fixed stage.
- Preserve account identity, authentication, the four rank mappings, the bound
  lookup and stored/explicit DBH API. A later confirmed read can recover with
  the current downgraded role; no session or schema changes are introduced.
- Replace four role-reader source pins with five native SQLite/DBI scenarios,
  and group ten existing create-error checks into two without dropping labels.
  The existing case has 13 assertions instead of 20, with no new test file.
- No dependency, configuration, persistent data or manual VERSION change;
  previously qualified fixes remain intact.


### MB1076 — Stop console hooks from feeding their own logger

- Keep a dynamically scoped console-dispatch guard per logger. When a console
  transport, hook or its exception handler logs again, retain the nested record
  in stdout and the logfile without recursively redistributing it to hooks.
- Restore console dispatch for the next ordinary record, including after a
  throwing hook. Preserve other hook delivery, thresholds, removal, rotation,
  Unicode handling and independent logger instances; add no buffering or wait.
- Replace five redundant assertion boundaries with grouped checks retaining
  their conditions, and add three native regressions in the existing logger
  case. Two fewer assertions, no new test file or delay.
- No schema, dependency, configuration or manual VERSION change; previously
  qualified fixes remain intact.


### MB1075 — Give each script timer its own revocable occurrence

- Bind native countdown callbacks to one active record and the original action
  runner reservation. A retained cancelled/expired callback cannot run again,
  erase a same-name successor or release a replacement runner's pending slot.
- Publish ownership before native add/start and revoke it before cleanup and
  script execution. Constructor/add/start failures and inline expiry cannot
  leave phantom active records or roll back a reentrant successor reservation.
- Keep callback ownership weak so cancelled native timers cannot retain their
  script payload, plugin or loop. Preserve timer policy, payloads, deferred
  script gates, metrics, shell list projection and legacy record cancellation.
- Replace redundant source/documentation pins in the existing timer case with
  native lifecycle regressions. Keep the executable-script round trip and
  policy checks: nine fewer assertions, no new test case or wait.
- No schema, dependency, configuration or manual VERSION change; previous
  qualified fixes remain intact. Normal dev restart renews existing callbacks.


### MB1074 — Keep chance-game history under one channel case identity

- Key native and playful-v3 roll/choose history, last choice and flip counters
  by the existing lowercased channel identity. Messages addressed to #test and
  #TEST no longer split one channel's transient history or statistics.
- Keep the original target spelling in replies and native audit records.
  Preserve random draws, dice/modifier limits, weights, zero/Unicode labels,
  five-result histories and separation between different channels.
- Extend the existing native/plugin case with sequential mixed-case commands,
  recall and statistics. Group its three Unicode dice-position checks without
  removing conditions: ten assertions remain, no new case or count increase.
- No schema, persistent data, dependency, configuration, command metadata or
  manual VERSION change. In-memory state is rebuilt by the normal dev restart;
  previously split mixed-case buckets are not merged during an in-process reload.


### MB1073 — Keep confirmed badword rules when refresh reads fail

- Share one badword-cache reader between outgoing PRIVMSG and ACTION paths.
  Publish a replacement only after prepare, execute and every fetch succeed;
  a failure or partial result cannot erase the last confirmed rules for 5 min.
- Preserve the previous cache and its age on failure, retry on the next send,
  contain DBI exceptions and finish statements without losing the read status.
  A successful empty result still replaces old rules. With no previous cache,
  keep the historical diagnostic-and-send policy without caching the failure.
- Preserve target bindings, literal matching, case handling, TTL, cache
  invalidation, NoColors, AntiFlood, private output, history and wire envelopes.
- Strengthen the existing native output-policy case with SQLite/DBI failures,
  recovery and empty-result checks. Group related old assertions: 128 instead
  of 137, no new test case. No schema, dependency, configuration or manual
  VERSION change; earlier qualified fixes remain intact.


### MB1072 — Measure task cost independently of civil clock changes

- Use the monotonic clock for scheduler callback durations and worker elapsed
  time. Clock corrections can no longer create negative durations or false
  hour-long task costs in profiles, ps and terminal worker metadata.
- Keep scheduler epochs, calendar resolution, intervals, worker timeouts,
  cancellation/escalation and public result fields unchanged. Live and final
  worker observations share one duration helper. Existing pre-reload workers
  retain their historical estimate, clamped at zero, until completion.
- Replace seventeen timing/wiring checks with ten native scheduler assertions,
  including real histogram output and both timer callback paths. Strengthen
  existing shell/worker checks without adding assertions or cases: seven fewer
  assertions overall. No schema, dependency, configuration or manual VERSION
  change; previously qualified changes remain intact.


### MB1071 — Share predictable hostmask compilation with authentication

- Remove the independent backtracking glob compiler from Auth. Stored hostmasks
  can no longer stall hostmask selection/autologin while trying many star splits.
- Give Auth and ChannelBan one small IRC glob compiler, retaining caller-owned
  anchors and case policy. Auth keeps its strict string end; ChannelBan keeps
  its existing end behavior. No new mask rejection cap or authentication policy.
- Keep hostmask candidates, specificity/tie selection, password verification,
  autologin flags, SQL and sessions unchanged. Native SQLite checks cover
  allowed and refused autologin after the problematic non-match is skipped.
- Group three construction/API smoke checks into one and add two native
  scenarios in the existing Auth case: fourteen assertions remain, no new case.
  The existing module-structure test adds one check for the shared compiler.
  No database schema, configuration, dependency or manual VERSION change.


### MB1070 — Keep wildcard bans from stalling IRC joins

- Match ban globs without retrying every distribution of earlier stars when
  a later piece fails. Collapse consecutive stars and use atomic interior
  matches; the previous eval guard could not bound regex backtracking time.
- Preserve literal escaping, single-character question marks, case-insensitive
  matching and the existing anchors. Ban selection, SQL, raw JOIN hostmasks and
  normalized MODE masks remain unchanged; no valid mask is refused by a new cap.
- Keep seven assertions in the existing case: exercise the native matcher and
  SQLite lookup, including adversarial failure and positive matching. Consolidate
  the four JOIN source pins into one guard. No new test file or assertion growth.
- No database schema, configuration, dependency or manual VERSION change.


### MB1069 — Enforce private command cooldowns before dispatch

- Pass the private actor to the parent-side admission guard. Repeated expensive
  private commands no longer bypass cooldown because their channel is undef.
  Keep each IRC nickname separate from other users and from public channels.
- Use monotonic expiry and IRC nickname folding, round remaining time up, and
  keep blocked requests from extending a reservation. Bound private state to
  1024 entries, reclaim expired entries and preserve active ones at capacity.
- Share the ai/claude cooldown identity in public/private admission and the
  native partyline setter. Their common handler cannot bypass the existing
  ten-second default by changing aliases.
- Keep authentication/account administration outside channel/nick flood gates.
  Replace thirteen source pins with thirteen native dispatcher/guard assertions;
  no new test file, database schema, dependency or manual VERSION change.


### MB1068 — Reject lossy integers before plugin configuration is installed

- Require decimal integer conversion to round-trip exactly before accepting
  channel values, schema defaults or minimum/maximum bounds. Oversized input
  cannot silently become a rounded floating-point value or infinity in JSON.
- Preserve exact native signed/unsigned integers and normalize -0 to zero,
  without imposing an unrelated fixed-width or JavaScript numeric limit.
- Exercise the shared validator through schemas, manifest validation and
  channel policies. A rejected update leaves the previous policy intact.
  Keep ten assertions in the existing typed-config case by grouping the
  existing default checks; no new test file or assertion growth.
- No database schema, dependency, configuration file or manual VERSION change.


### MB1067 — Count Unicode words consistently across DBI encodings

- Decode valid UTF-8 once through the shared IRC text boundary, normalize
  canonical accents and lowercase characters before counting word keys.
  Raw DBI bytes and decoded rows now agree on accented and non-Latin words.
- Treat Unicode punctuation and emoji as separators. Retain letters, attached
  marks, numbers and underscores; standalone marks or variation selectors do
  not become words. Preserve the shared decoder's legacy-byte fallback.
- Keep existing SQL scope, limits, streaming all mode, activity rank and
  achievement delivery. Stored messages and the other history commands are
  unchanged. No schema, configuration, dependency or VERSION change.
- Replace nine mirrored/source checks with nine native registry/SQLite checks.
  Remove the obsolete wordcount tokenizer pin from the archive case, retaining
  its other checks and the unchanged compat guard. One fewer assertion overall.


### MB1066 — Keep plugin event queues draining after object exceptions

- Preserve dispatch and defer exception objects without invoking their boolean
  or string overloads. An exception formatter cannot strand the active drain
  flag, bypass error reporting or retain a failed scheduling reservation.
- Keep bounded batches, FIFO, backpressure, clear/restart generations and
  observer isolation. Failed defer still propagates the original exception;
  accepted work remains recoverable and old callbacks cannot consume it.
- Retry an unarmed full queue after scheduling recovers, while still rejecting
  the incoming event. Repeated defer failures can no longer strand a full backlog.
- Exercise the real PluginManager bridge and failure ledger as well as native
  queue recovery. Replace the existing sixteen checks with sixteen assertions,
  retaining capacity, scalar-failure, cancellation and counter coverage.
  No new case, schema, configuration, dependency or VERSION change.


### MB1065 — Confirm partyline identity reads before authenticating

- Admit only the existing Owner/Master values 0 and 1. Negative, empty or
  malformed role values cannot gain access through numeric coercion.
- Guard identity prepare/execute/fetch, inspect fetch errors before cleanup,
  and preserve a completed read even if finish throws. Identity backend faults
  neither authenticate nor increment session/IP brute-force counters.
- Contain exceptions from the shared credential verifier and emit one fixed
  diagnostic without raw backend details. Keep genuine unknown-user, password
  rejection and insufficient-role accounting, auth timeout and success hooks.
- Replace eight source checks in the existing login case with eight native
  SQLite/partyline assertions. No additional case, assertion, schema,
  dependency, credential format, configuration or VERSION change.


### MB1064 — Show the latest matching karma history

- Keep persistent history newest-first, with the existing primary key breaking
  same-second ties. Bind the optional nick filter before the twenty-row SQL
  limit, so other players' activity cannot hide the requested player's history.
- Sort memory fallbacks by timestamp before taking five entries, including
  private history merged across channels. Preserve reverse insertion order for
  equal timestamps within a ring and address unmatched private replies to the caller.
- Accept persistent rows only after a completed fetch; discard partial reads
  and retain the labeled memory fallback. Cleanup errors do not overwrite the
  read result. No schema, vote policy, cooldown, configuration or VERSION change.
- Replace fourteen source-text checks in the existing history case with fourteen
  native SQLite/registry assertions; keep suite file and assertion counts stable.


### MB1063 — Keep PID file ownership inside its creating process

- Bind each process-lock object to its real creating PID, independently of
  the PID value written to disk. A forked child closes its inherited copy
  without unlinking or explicitly unlocking the parent's live PID file.
- Refuse inherited acquisition, including objects not yet acquired before
  fork. Route repeated native bot acquisition through that same ownership
  check; keep normal owner idempotence and fresh child-owned objects.
- Add twelve native fork assertions to the existing ownership case, without
  another test file. Preserve legacy live-PID checks, replacement-path
  protection, stable PID aliases, VERSION and the private commit helper.


### MB1062 — Own delayed responder delivery and enforce its cooldown

- Reserve one automatic responder per instance before arming its native delay,
  retaining ownership through delivery so bursts and callback reentry cannot
  queue several replies inside the existing ten-minute cooldown.
- Recheck the cooldown and shared IRC delivery context at expiry. Drop work
  after transport replacement, disconnection, shutdown or channel departure/
  rejoin; cancel pending work before login reloads the independent DB timers.
- Retire owned countdowns on completion and partial setup failure. Weak owner
  references, one-shot callbacks and bounded best-effort diagnostics preserve
  recovery without retaining the bot or letting stale work consume a new slot.
- Keep response probability, 2–9 second delay, templates and SQL schema intact.
  Add one focused native regression case (25 assertions).


### MB1061 — Retire historical text pins and share behavioral setup

- Delete sixty-five historical source/prose cases and 167 assertions requiring
  literal MBxxx-Bn comments. Keep native permission, SQL failure, process,
  byte-budget and release checks; do not replace behavior with source scans.
- Run twenty-five AI/provider regression fragments in two isolated suites,
  retaining all 1,480 ordinary assertions and their scoped fixtures. Cold-load
  probes still launch fresh children. Reverse-order and injected-failure
  checks qualify the shared setup and preserve nonzero failure propagation.
- Keep the full default runner, monotonic ETA, Chromium signal fix, application,
  VERSION, dependencies, configuration and database schema unchanged.


### MB1060 — Stabilize Chromium probes and display a progress ETA

- Reset inherited TERM handling in the signal fixture and write its diagnostic
  before the real self-signal. Restore the browser test's two-second margin
  around its integer-clock deadline, keeping native kill/reap assertions.
- Show a monotonic, run-local approximate ETA in --progress, with unknown
  timing before the first completed file and zero remaining at completion.
  Tighten the existing progress integration assertions without adding cases.
- Preserve the pending MB1059 pruning and moved sources in the operator
  continuation/commit scope. No application or production-timeout change.


### MB1059 — Keep behavior coverage and amortize regression startup

- Remove twenty-five historical source/prose cases and per-module style pins;
  preserve duplicate definitions, exports, private/public dispatch keys and
  native security/startup checks.
- Run twenty-three regression sources in three isolated domain suites, with
  every ordinary assertion still counted. Remove proven warm-state/import
  repetitions while retaining distinct driver faults and registry integration.
- Stop bridge test waits on actual native timer completion; use supported
  one-second real subprocess timeouts instead of two-second fixture budgets.
  No application, runner, VERSION, configuration, dependency or schema change.


### MB1058 — Run implementation scenarios once and trim obsolete test contracts

- Delete thirty historical source/prose cases; replace repeated extraction and
  facade matrices with a fixed native alias identity inventory. Keep distinct
  owner faults, permissions, calendar boundaries and registry integration.
- Commit SQLite fixture seeds once before native operations, reuse one validated
  French corpus, and remove idle policy/metrics waits with scoped virtual time.
  Keep real async workers, sockets, subprocess timeout/termination and rollback.
- Leave the default full runner and every mandatory fast sentinel unchanged;
  remove three obsolete nonmandatory slow-metadata entries. No application,
  VERSION, configuration, dependency or schema change.


### MB1057 — Validate DCC numeric fields before conversion or connection

- Read IPv4 integers and active ports as exact bounded ASCII unsigned
  decimals. Reject Unicode digits, trailing line endings, references and
  overflow before numeric conversion; preserve ordinary leading-zero inputs.
- Select passive DCC only for literal ASCII zero fields in both the parser
  and native handler. Keep structural parsing, raw fields and opaque tokens
  intact while the existing target validator rejects malformed active offers.
- Bound refusal-port diagnostics in the handler and native connection sink.
  Add thirty native parser/handler/sink assertions; twelve fail before the
  correction. No historical test, privilege policy, address-class rule,
  schema, configuration or dependency change.

### MB1056 — Share channel flood protection across letter casing

- Use one lowercase AF4 channel key for the sliding window, active silence,
  notification cooldown and partyline overrides. Changing the case of a
  channel name no longer starts another counter or misses its configured limit.
- Make .floodset replace/reset that same channel key while keeping the
  operator's spelling in its confirmation. Preserve warn-only behavior,
  thresholds, clamping, exact expiry and unrelated channel state.
- Add thirty-three native dispatcher/admission assertions; twenty-two fail
  before correction. No historical test, authorization, output AntiFlood,
  nickname mute, schema, configuration or dependency change.

### MB1055 — Keep Fullop operator batches inside the IRC wire budget

- Pack op sweeps by both the advertised MODES count and the serialized
  512-byte IRC line limit, including the channel, spaces and CRLF. Reuse the
  native Protocol::IRC serializer instead of estimating argument framing.
- Preserve complete nicknames, order, case-mapping deduplication and ordinary
  short-name batches. An impossible single target is skipped with a bounded
  diagnostic; following targets remain eligible and no nickname is truncated.
- Add thirty-three native transport assertions; eleven fail before correction.
  Keep Fullop admission, service authority and moderation rules unchanged.
  No historical test, schema, configuration or dependency change.

### MB1054 — Extract pasted links without their surrounding markup or IRC style

- Stop URL tokens at raw angle brackets and double quotes, so autolinks and
  copied href text do not send surrounding markup to preview providers.
- Peel terminal IRC style/color, punctuation and quote layers while preserving
  balanced parentheses/brackets and percent-encoded bytes. Internal controls
  are not rewritten into a different destination; downstream policy is intact.
- Add thirty native extraction/routing assertions; nineteen fail before the
  correction. Keep generic, MixCloud and YouTube opt-ins and private-host guards.
  Replace one historical regex-spelling check with its native first-URL behavior
  assertion. No test is removed; no schema, configuration or dependency change.

### MB1053 — Keep historical radar charts faithful to their calendar window

- Define radar Nd as exactly N SQL-session calendar dates including today.
  Use a bounded timestamp range instead of a rolling cutoff spanning N+1 dates,
  and exclude later dates. Retain zero-activity dates in the sparkline, average
  and worst-day selection. Break best/worst ties by earliest date.
- Read the SQL calendar anchor with the grouped rows and use existing DateTime
  date arithmetic, independent of the host timezone. Confirm the complete read
  before rendering; failed/partial reads now report a database error.
- Add twenty-five native SQL/handler assertions; twenty-four fail before the
  correction. Update the historical load-order fixture for calendar bindings,
  complete-read status and distinct empty/error outcomes, retaining its checks.
  Keep the realtime radar path,
  live-log scope, output format, schema, configuration and dependencies intact.

### MB1052 — Avoid unbounded shared-state lock waits during URL presentation

- Acquire the private ShortURL and legacy TinyURL state locks without waiting.
  Another worker can hold the lock throughout HTTP; contention now preserves
  the exact original URL instead of waiting outside the network timeout.
- Keep all HTTP/cache/circuit work behind the exclusive lock. Ordinary lock
  contention emits a bounded debug event, leaves the owner's state intact and
  never opens a provider-failure circuit. Later requests recover normally.
- Add thirty-five native assertions with real fork/pipe/flock contention for
  both clients; eight fail before correction. No historical test is changed.
  No state-format, schema, configuration, dependency or endpoint change.

### MB1051 — Preserve seen lookup scope for every supported IRC channel prefix

- Resolve the requested/current channel once for both exact and wildcard seen
  lookups using the shared IRC target classifier. Channels beginning with &,
  ! or + no longer silently widen to global online, persisted or archived data.
- Use that same classifier for the best-effort activity hint. Preserve explicit
  channel precedence, reply destinations, wildcard escaping, #channel behavior
  and historical private lookups with no channel.
- Add thirty-seven native assertions covering all four channel prefixes with
  real local SQL and archive data; twenty-five fail before correction. No
  historical test is edited. No schema, configuration or dependency change.

### MB1050 — Retry expired channel bans after IRC absence

- Keep expired persistent bans active while IRC is disconnected or the bot is
  absent from their channel. A later scheduler tick after rejoining retries the
  original MODE -b instead of silently abandoning the server-side ban.
- Retain per-channel progress, SQL audit fields and the existing dispatch-then-
  update order. Count successful expiration only after an active SQL row changes;
  a truthy DBI zero-row result no longer increments the success counter.
- Add thirty native expiry assertions with a real local SQLite repository and
  local IRC/metrics sinks; twenty fail before correction. Extend the historical
  reconnect fixture with explicit connected IRC state, retaining all assertions.
  No schema, configuration, dependency or command change.

### MB1049 — Share coherent request, HTTP and worker limits across AI callers

- Add one internal limit owner for aggregate request text, HTTP response bytes,
  encoded result bytes and the existing worker ceiling. Count system text with
  messages under the 250,000-character request contract. Provider adapters keep
  using that same validator.
- Give every AI HTTP factory the existing production 512 KiB cap, enforce it
  for custom clients too and identify HTTP::Tiny's native size abort. Count
  upgraded Unicode as UTF-8 bytes and discard oversized response bodies.
- Bound the complete encoded success result to 240 KiB, reserving space inside
  the unchanged 256 KiB worker pipe. Oversized results become response_too_large
  / response_size failures in both sync and async paths, without trimming JSON
  or starting pointless model/transient retries. Explicit providers stay strict;
  auto retains its authorized provider fallback.
- Explain the failure consistently on OpenAI, Claude and Gemini IRC surfaces;
  retain its bounded category in MetaAI logs and degradation decisions.
- Add thirty-six native assertions, including six real worker children and a
  MetaAI collective using the real client with local HTTP. Twenty-four fail on
  the original runtime. No old assertion, model, token budget, schema or
  configuration change; no change to the separate non-AI HTTP consumers.

### MB1048 — Stop obsolete MetaAI stages before launching further work

- Pass the runtime's current-conversation predicate through the collective AI
  pipeline. Check it before contributor work, shared/native web research,
  synthesis and evidence repair, and before accepting their delayed results.
  Forgotten conversations, revoked channel policy, changed configuration or
  replaced runtime generations no longer trigger further paid stages.
- Give shared-conversation jobs a distinct owner. Forget releases that room
  immediately; old provider, source-presentation and pacing callbacks cannot
  publish into or unlock its replacement. Other channels and protected local
  answers retain their existing scope.
- Keep evidence validation, model selection, budgets, exact delivered-memory
  commits, short URLs and output pacing. Running requests retain the shared
  client's bounded cleanup; cancellation does not retract already-sent lines
  or guarantee cancellation of provider charges.
- Add twenty-eight native pipeline assertions; eighteen fail before correction.
  Update the old-generation fixture to assert that no synthesis is launched,
  retaining all existing assertions. No schema, configuration or dependency change.

### MB1047 — Retire pending AI work when its conversation is cleared

- Give each asynchronous Claude conversation a distinct request owner. Reset
  and forget retire that owner immediately, allowing a fresh prompt without
  waiting for the obsolete provider request to finish.
- Reject obsolete success/error callbacks before history, cache, error delivery
  or metrics can change. A late result cannot release a replacement request's
  lock, even when both were started in the same second.
- Accept each current callback at most once, preserving normal cache hits,
  failure rollback, IRC pacing and plain-text operator output. Keep reset's
  persona/pin preservation and forget's existing per-conversation clearing.
- Add twenty-four native caller assertions; seventeen fail before correction.
  The shared client retains worker cleanup/timeouts. Retiring an answer does
  not abort an HTTP request already sent or promise provider billing cancellation.
  No schema, configuration, dependency, model or provider routing change.

### MB1046 — Bind AI answer caching to the complete conversation request

- Add an internal provider-neutral, canonical UTF-8 request fingerprint scoped
  to its caller-owned conversation. Preserve exact text case, message order,
  effective system instructions, model and generation parameters; expose only
  a versioned SHA-256 key without changing the request or its public summary.
- Build and validate Claude requests before cache lookup in both sync and async
  paths. A repeated final prompt such as "continue" no longer replays an answer
  from another history, user, channel, model or output budget.
- Retain cache hits for identical valid requests, the sixty-second lifetime,
  existing permission/rate gates, in-flight serialization and history completion.
  Invalid requests cannot be rescued by an old cache entry.
- Add twenty-two native caller/request assertions; fifteen fail before correction.
  No provider routing, model defaults, configuration, schema or dependency change.

### MB1045 — Recognize Hailo nicknames under their existing IRC identity

- Match the same punctuation equivalences already used by Hailo nickname
  deduplication and persistent bucket identities. Alternate spellings such as
  Te[u]K and Te{u}K no longer leave raw nicknames in normalized training text.
- Share the safe nickname fragment across mention substitution, copied-line
  prefixes, leading bot addresses and visible-name restoration. Keep other
  regex metacharacters quoted, word boundaries and Unicode case handling.
- Add twenty native normalizer assertions; fourteen fail before correction.
  Preserve existing bucket hashes, nick-switch placeholders, command rejection,
  length limits, channel identity policy and Hailo activation rules. No brain
  migration, schema, configuration or dependency change.

### MB1044 — Preserve every nickname in paginated channel listings

- Pack complete nicknames within a 360-byte IRC payload budget before numbering
  pages, retaining the ten-nickname maximum. Long nicknames no longer disappear
  behind a truncated page, and Unicode output is measured in UTF-8 wire bytes.
- Keep ordinary page formatting, cache order, channel fallback, authentication
  and Administrator requirements unchanged. Log the original result count
  rather than an already-consumed temporary list.
- Add sixteen native-handler assertions for long ASCII, Unicode and raw UTF-8
  names, more than 99 pages, ordinary output, empty/unknown channels, access
  refusal, cache preservation and warning-free execution. No schema,
  configuration or dependency change.
- Adjust the historical truncation-site count for the two remaining channel
  listings; retain every lint assertion and the repository-wide raw-substr ban.

### MB1043 — Keep scheduled callback exceptions inside the runtime boundary

- Decide callback success from eval completion rather than exception truthiness.
  False-valued exception objects now count as failures for their owning task
  lifecycle, while an ordinary callback returning zero remains successful.
- Never invoke boolean or string overloads on exception objects while counting
  or logging task errors. Emit a fixed scalar diagnostic for reference values;
  preserve whitespace normalization for scalar errors and bound their payload
  to 512 characters. A broken exception formatter can no longer escape the
  callback guard and interrupt periodic work or calendar rearming.
- Add eighteen native periodic/calendar assertions; fifteen fail before
  correction. Cover healthy work, timing metrics, same-name replacement,
  optional logging/metrics and bounded diagnostics. No schema, configuration,
  dependency, timer policy or date-resolver change.
  Adapt the existing single-eval source guard to recognize explicit completion;
  keep its assertion and all existing runtime checks active.

### MB1042 — Keep AntiFlood drain ownership scoped to its target

- Treat a reblocked item as head reinsertion only for the target currently being
  drained. Output enqueued for another target by a reentrant callback now follows
  its normal FIFO, thirty-item cap and timer-arm path.
- Prevent a newly populated second queue from remaining unarmed, newer messages
  overtaking its older work, or the cross-target enqueue bypassing its capacity.
  Preserve same-target retry behavior, exact target keys and two-second pacing.
- Add fifteen sender/logger/queue assertions; ten fail before correction. Cover
  new, pending and full second queues, mixed PRIVMSG/ACTION output, same-target
  reblocking and actual IO::Async countdown completion. No schema, configuration,
  dependency, output-policy or timer-helper change.

### MB1041 — Reject external-script actions after signal termination

- Distinguish a process killed by a signal from a normal exit code zero.
  A valid JSON response written before SIGTERM, SIGINT or SIGKILL no longer
  makes a failed external script successful or authorizes its actions.
- Keep the actual signal number, report no normal exit code for that case,
  and provide a bounded numeric diagnostic. Preserve captured stdout/stderr
  and parsed response for inspection; the existing action boundary stays closed.
- Add eighteen native subprocess and real action-runner assertions; nine fail
  before correction. Cover reply/log/storage suppression, clean and nonzero
  exits, malformed JSON and timeout compatibility. No new dependency,
  configuration, protocol, schema or signal-sending behavior in the runner.

### MB1040 — Preserve bounded HTTP responses across worker serialization

- Size the plugin HTTP worker's pipe allowance for JSON escaping of the body
  and bounded metadata. A valid 30,001-byte JSON document below the default
  32 KiB HTTP limit no longer fails as worker_output_limit during transfer.
- Preserve the caller's original raw HTTP byte cap and strict UTF-8 validation.
  Keep native worker output bounded (400 KiB at the maximum 64 KiB HTTP body),
  with existing cache, cancellation, concurrency and circuit policies unchanged.
- Add sixteen native fork/pipe assertions; seven fail before correction. Cover
  escaped/Unicode bodies, caching, real HTTP error statuses, exact and oversized
  boundaries, invalid UTF-8, recovery and worker-slot cleanup. No dependency,
  configuration or schema change.

### MB1039 — Contain history fetch exceptions without accepting partial results

- Handle DBI fetch exceptions through the shared live/archive reader's existing
  failure policy. A live failure still stops immediately; an archive failure
  before any row preserves the live result, while a partial archive marks it
  tainted and unusable.
- Attempt statement cleanup before returning that decision. Keep row-callback
  exceptions as exceptions; do not silently reinterpret consumer failures as
  optional archive loss. Preserve SQL templates, bindings and streaming.
- Add sixteen native DBI/SQLite reader and real wordcount assertions; seven
  fail on unchanged code. No schema, configuration or dependency change.

### MB1038 — Refresh metrics snapshots after a clock rewind

- Reject a future-dated Prometheus render cache instead of serving stale
  instrumentation until wall time catches up. A clock rewind now refreshes
  the next metrics response and starts its ordinary five-second cache lifetime.
- Preserve normal cache reuse, exact TTL expiry, forward-clock behavior, sample
  values, histogram handling, UTF-8 HTTP encoding and the disabled response.
- Add twelve native HTTP-router/renderer assertions with a controlled clock;
  four fail on unchanged code. No new clock source, listener, dependency,
  configuration or schema change.

### MB1037 — Confirm timer removal before stopping its runtime

- Refuse `remtimer` inside a caller-owned database transaction, matching the
  existing `addtimer` ownership guard. A later rollback can no longer restore
  a stored timer after its runtime has been stopped and removal reported.
- Contain DBI prepare/execute exceptions and missing database handles. Failed
  deletion reports the existing database error without stopping/detaching the
  timer or recording a successful removal.
- Add nineteen command-registry assertions with real DBI/SQLite failures,
  Periodic timers and event loops. Preserve Owner access, successful deletion,
  already-absent row cleanup and unrelated timers. No schema/config change.

### MB1036 — Apply operator cooldown settings to the admitted command group

- Share the existing news-alias identity between `.cmdcooldown` and the parent
  command guard. Changing or disabling `news`, `actu`, `actualite` or `actualites`
  now updates and resets the group that actually admits those requests.
- Use the same case-insensitive channel key when writing and reading overrides,
  while preserving the operator's confirmation text. Keep defaults, explicit
  caller overrides, range bounds and unrelated command/channel state unchanged.
- Restore the already implemented no-argument `.cmdcooldown` listing through
  the partyline dispatcher. Add sixteen native dispatcher/guard assertions;
  ten fail on the unchanged source. No network, SQL or configuration migration.

### MB1035 — Reconcile karma graphs with their observed votes

- Keep `karmgraph` activity visible when positive and negative votes cancel.
  A zero net now produces the seven-day graph instead of a false empty-history
  message.
- Exclude future timestamps before converting seconds to rolling-day buckets,
  and derive the displayed net from those same buckets. Skip cached records
  missing a timestamp or delta without producing warnings or phantom votes.
- Add thirteen native command-registry assertions covering cancellation,
  clock skew, seven-day/day boundaries, source-history preservation and scope.
  No change to voting, persisted scores, SQL, configuration or dependencies.

### MB1034 — Keep one poll across channel letter case

- Normalize the in-memory channel key consistently for poll creation, vote,
  withdrawal, status, results, voter details, extension and closing. A poll
  created on #TeSt no longer disappears when a command targets #test or #TEST;
  creating through another spelling cannot leave a duplicate channel slot.
- Preserve the original reply/audit target, Master checks, weighted scoring,
  deadlines and independent channels. Keep the project's lc-based channel-cache
  policy without guessing an unnegotiated punctuation mapping.
- Add thirteen native command-registry assertions; eight reproduce the bug on
  the unchanged source. No schema, configuration, provider or dependency change.

### MB1033 — Follow live shell observations and reuse filtered pages

- Add bounded watch refreshes for cached read commands, owned by the native
  Scheduler and one authenticated shell connection. Any input, including a
  throttled line, revokes refresh output; disconnect cleans up its registration.
- Bound refreshes to 5–60 second intervals, five minutes, one job per session
  and 16 KiB frames. Reject mutations and recurring SQL/provider diagnostics.
  Revalidate session, stream, rights and context before asynchronous delivery.
- Add exact callback-registration identity lookup to Scheduler so reentered
  setup/cleanup cannot control a same-name replacement. Release captured render
  data and suppress stale callbacks even if native cleanup reports a failure.
- Add next/prev/refresh for the last live listing, preserving literal filters,
  pagination, directory and channel identity. Do not silently reuse a listing
  after its context changes. Add native timer/UTF-8 stream and lifecycle tests.
  No schema, configuration, provider, dependency or version-policy changes.

### MB1032 — Keep the shell quiet and give it a channel context

- Suppress partyline chat/presence/command broadcasts to command-mode sessions.
  Suspend existing console-hook delivery while preserving its requested level;
  exit restores delivery without replaying suppressed background events.
- Add `.command #channel`, use/context and a channel-aware prompt. Select a
  registered cached channel identity, revalidate it for channel observations
  and refuse silent history replay across contexts or recreated identities.
- Add bounded channel discovery, cached channel/topic/nick observations, loaded
  API v3 projections, persisted diagnostic flags, native read-only diagnosis and
  global runtime status. Whitelist fields; never expose channel keys or config.
- Extend read pipelines with tail/sort, task filters with running/stopped/failed,
  and navigation with cd -, clear, history clear and focused help. Keep global
  task action scope explicit. Add native multi-session/console/context coverage.
  No schema, configuration, provider, dependency or version-policy change.

### MB1031 — Add an interactive internal task shell to the partyline

- Enter with `.command`, navigate virtual worker/scheduler directories with
  pwd/cd/ls, inspect ps/show, and return to chat with exit. Add private bounded
  history/replay, textual completion and literal grep/head read pipelines.
- Observe active shared AsyncWorker jobs through detached, loop/process-scoped
  snapshots and weak registrations. Cancel owned logical IDs through the
  existing TERM/KILL lifecycle; preserve IDs across module reloads.
- Give scheduler registrations non-reused logical IDs and callback-duration
  statistics. Reuse native stop/start/restart; stopping a plan leaves separately
  running workers explicit. Same-name replacements do not inherit old IDs.
- Keep command mode private to one authenticated Master/Owner session, retain
  partyline throttling and prevent filters from executing mutation commands.
  Add native dispatcher, scheduler, child-process and cancellation coverage.
  No operating-system shell, configuration, schema or dependency changes.

### MB1030 — Give external lookups one shared worker lifecycle

- Replace the independent country and definition fork/pipe/timer implementations
  with the existing AsyncWorker owner for framing, deadlines, TERM/KILL and
  process collection. Keep source-specific normalization and failure messages.
- Move definition async adaptation into External::Wiktionary. UserCommands
  retains command validation and Context routing through the historical alias;
  late source overrides and explicit no-loop compatibility remain supported.
- Guard one completion per request, release caller callbacks after delivery,
  and never retry a failed worker launch as blocking work in the IRC parent.
  Preserve text limits with bounded UTF-8 JSON transport budgets.
- Retain the historical assertion counts, directing lifecycle checks to their
  shared owner. Update early-EOF probes to close the actual dedicated pipe.
  Add eleven focused adapter/ownership/native-process assertions and document
  the architecture. No dependency, command, schema or configuration changes.

### MB1029 — Keep activity charts and ranks consistent with their counts

- Normalize SQL-returned nickname keys in monthly comparisons, matching the
  requested identities. Mixed-case display names no longer produce zero bars;
  merge grouped case variants instead of replacing an already counted row.
- Exclude `!stats` and `m stats` commands from ranking counts, as already done
  for the displayed message count and channel total. Asking for your own stats
  no longer makes the current command count as a better-ranked participant.
- Add nine focused assertions through native command dispatch and a read-only
  local SQL fixture. Four fail before correction. Preserve single-user charts,
  date/channel scope, ties, actions, NULL text and non-command prefix words.
  No schema, configuration, dependency, archive policy or existing test changes.

### MB1028 — Render short emphasis and preserve escaped Markdown literals

- Accept a single non-space character in bold, italic and underline spans.
  Short ASCII, accented and emoji spans no longer retain their markers or
  turn bold into italic text with visible asterisks. Keep adjacent spans separate.
- Restore escaped markers after unescaped-scaffolding cleanup, preserving
  literal doubled asterisks/underscores, backticks and strike markers instead
  of deleting text the caller explicitly escaped.
- Add nine focused assertions through the shared renderer and its AI facade;
  six fail before correction. Preserve long/nested emphasis, filtering, the
  two-line cap, byte budgets and truncation suffix. No provider, configuration,
  dependency, command, schema or delivery changes; all existing tests retained.

### MB1027 — Isolate network-statistics reply bursts before parsing counts

- Treat each LUSERS 251 as a new sample boundary even when its visibility
  breakdown is restricted, malformed or uses an unrecognized server format.
  A later 255/266 reply no longer inherits the previous burst's counts or age.
- Retain fresh optional counters and explicit zeros, allow a valid total-only
  fallback, and discard an unfinished new burst without replacing the last
  confirmed private snapshot. Preserve settling, expiry and disconnect rules.
- Add seven focused offline assertions, including actual core numeric dispatch
  and JSON file publication; four fail before the fix. No existing tests,
  schema, configuration, polling cadence or dashboard protocol changes.

### MB1026 — Keep development-version checks portable to public CI

- Check the timestamped 3.8dev identity and its ordering after stable 3.7 with
  the versioned runtime module in every checkout.
- Run the three native commit-plan assertions only when the intentionally
  local-only `commit.sh` is present. Public CI no longer tries to launch an
  absent maintainer tool; a present broken tool still fails its assertions.
- Preserve the native VERSION/commit behavior, all three maintainer assertions
  and the complete test suite. No runtime or workflow changes.

### MB1025 — Open 3.8dev with reproducible compatibility scores

- Break equal-frequency vocabulary ties lexically in `!compat` before the
  existing top-100 cutoff. Identical channel histories no longer yield different
  vocabulary overlap and final scores merely because Perl was restarted with
  another hash seed or received the same words in another insertion order.
- Preserve frequency priority, tokenization, sampling limits, SQL, all four
  score components, channel output, achievements and accounting.
- Open the explicitly requested 3.8dev line through native `commit.sh
  --development 3.8`, using one timestamp for both the full test suite and the
  commit. Keep stable 3.7 and its banner, tag and published artifacts intact.
- Align current source metadata and release-identity guards. Extend Debian CI
  to a non-publishable 3.9 rehearsal; retain historical release gates.
- Add six native-handler/hash-seed assertions and focused development-line
  checks. No schema, configuration, dependency or feature activation changes.

## [3.7] — 2026-10-30

### MB1024 — Give 3.7 its release page and a new README banner

- Replace the historical README hero with an original 3.7 release banner and
  synchronize its link/badge; preserve the title, introduction, other badges,
  historical 3.5 artwork and explicitly dated qualification evidence.
- Publish the six native release artifacts through a tag-scoped GitHub Actions
  job using its built-in token. Verify the annotated tag, both exact-commit
  push CI workflows, local manifests and remote SHA-256 digests before making
  the managed draft public. Preserve unmanaged releases and support safe retries.
- Add six focused offline publication tests to normal CI. Update one existing
  hero identity assertion without removing assertions or historical SVG checks.
  No runtime, SQL, feature activation, dependency or development-line change.

### MB1023 — Approve the final Mediabot 3.7 identity

- Record the operator's explicit stable-release approval on 30 October 2026.
  Tagging and public artifacts follow the final commit's two green CI workflows.
- Align the exact VERSION, README body, security support table, release guide
  and generated command inventory for the selected stable source.
- Complete the release notes and record the accepted MB1022 candidate, its two
  green CI workflows and the operator-confirmed development smoke test.
- Keep unreported fresh-install, installed-instance update/rollback, real web
  account and observation checks open as documented operator follow-up.
  Source approval does not claim a deployment or open a new development line.
- Preserve the README header, historical 3.5 evidence, application code,
  configuration, plugins, all tests and every SQL migration byte for byte.

## MB1022 — Prepare the final 3.7 qualification path (2026-10-30)

- Let Debian CI select the explicit final VERSION=3.7 archive as well as its
  non-publishable 3.6dev rehearsal. Preserve the 3.3/3.5 upgrade history,
  immutable migrations, exact commit/root checks and CI-only SQL trial.
- Require a dated committed 3.7 changelog heading in the final upgrade gate.
  Make release-identity tests check the matching development or final public
  identity while retaining historical 3.5 evidence and all existing assertions.
- Run the offline mbweb lane and generated command inventory explicitly in CI.
  Add eight isolated native gate assertions and a draft release/acceptance guide.
- No application runtime, schema, configuration, published VERSION, tag,
  production deployment or plugin activation changes. Release decision pending.

## MB1021 — Preview public MixCloud creator profiles (2026-10-29)

- Extend the existing MixCloud preview to /creator/ profile links with a
  compact biography, location, mix count and follower count when available.
- Preserve the show card byte for byte, its URL parser, the existing badge,
  chanset, request limits, worker ownership and late delivery guards. Profile
  and show cache identities stay separate; no additional API request is needed.
- Add eight focused assertions, including actual worker/router delivery of a
  profile and a show together. Keep all fourteen MB1020 assertions unchanged.
  No schema, configuration, dependency or automatic activation changes.

## MB1020 — Add opt-in MixCloud show previews (2026-10-29)

- Add a dedicated asynchronous Mixcloud API preview with a turntable-style
  badge, show title, creator and duration. Shared-link tracking parameters do
  not enter requests or split cache identities.
- Add the independent, default-off MixCloud chanset. An authorized +MixCloud
  registers the catalogue row by name as needed; no schema migration or
  automatic channel activation. Disabling revokes pending replies.
- Bound HTTP, worker concurrency, start rate, caches and IRC output; validate
  the requested show identity and recheck transport/channel policy on delivery.
- Expose MixCloud in channel diagnostics and mbweb, retaining older publication
  compatibility. Add fourteen focused offline assertions with native workers.

## MB1019 — Reserve the first plugin store attempt before calling its sink (2026-10-29)

- Consume the script invocation's single storage attempt before entering the
  sink, including a false or throwing receipt. A later store can no longer
  replace the first document after failure or an uncertain acknowledgement.
- Keep the original failure and existing duplicate diagnostic, fresh budgets
  for new invocations, all gates and continued unrelated authorized actions.
- Add eight focused planner/native-file assertions; five fail before the fix.
  No existing tests, schema, configuration, storage format or dependencies change.

## MB1018 — Honor explicit HTTP redirect budgets (2026-10-29)

- Forward the caller's max_redirect option through the shared HTTP factory,
  preserving explicit zero. News/horoscope requests that disable redirects no
  longer silently use the library's default, and positive hop limits apply.
- Preserve existing redirect behavior when the option is omitted, along with
  timeout, TLS, response-byte limits, headers and provider fallback behavior.
- Add eight focused real-loopback HTTP assertions, including the native news
  caller and a cross-origin POST 303; four fail before the fix. No existing
  tests, schema, configuration or dependencies change.

## MB1017 — Share channel letter-case identity for membership and duels (2026-10-29)

- Resolve membership and random-nick lookups when the received channel target
  differs in letter case from JOIN/NAMES, preserving exact snapshot priority.
- Share all duel state across those spellings so opponents remain visible,
  the pair cooldown cannot split into multiple buckets, and stats, streaks and
  the general duel leaderboard stay consistent. Keep original reply targets.
- Add eight focused native-helper/registry/SQLite assertions; seven fail before
  the fix. No existing tests, schema, configuration or dependencies change.

## MB1016 — Reclaim expired automatic nick mutes (2026-10-29)

- Remove expired nick-mute entries during the existing periodic command-flood
  cleanup, including sanctions for nicks that never return. They no longer
  accumulate indefinitely while old command histories are already being pruned.
- Preserve active mutes independently of the shorter history TTL, the five-minute
  sanction, strike thresholds, fast path, notification cadence and metrics.
- Add seven focused native-guard assertions; three fail before the fix.
  No existing tests are changed or removed. No schema, configuration or timer changes.

## MB1015 — Preserve Unicode in native plugin storage (2026-10-29)

- Escape characters outside Latin-1 before raw JSON publication, avoiding
  wide-print warnings and corrupted keys/values at the next read. Keep exact
  historical ASCII/Latin-1 bytes without changing or guessing the reader format.
- Apply the same serialized-byte representation to the shared 16 KiB validator,
  so planning and writing reject oversized state before replacing existing data.
- Cover direct storage, repeated round-trips, the API v3 repository, native
  action application, byte bounds and legacy compatibility with eight assertions;
  six fail before the fix. No existing tests are changed or removed.

## MB1014 — Read namespaced RSS/Atom articles instead of silently skipping them (2026-10-29)

- Accept namespace prefixes on Atom entries and RDF/RSS items/channels, just as
  feed roots and article fields already do. Match each structural end tag to
  its opening qualified name and keep Atom source titles outside entry content.
- Preserve article keys, baseline suppression, repeat-poll deduplication, item
  limits, HTTP validators and announcement formatting. No storage schema,
  network policy, pacing or delivery lifecycle changes.
- Add seven focused parser/fetch/poller assertions; six fail before the fix.
  No existing tests are changed or removed.

## MB1013 — Preserve complete Spotify metadata in quoted HTML attributes (2026-10-29)

- Parse complete quoted meta attributes rather than ending their content at
  either quote character or at a quoted `>`. Titles and artists containing
  apostrophes/double quotes no longer truncate or lose the description's year.
- Accept ordinary attribute whitespace, ordering and case; ignore content-like
  text inside unrelated attributes. Preserve existing metadata priority, shell
  rejection, entity cleanup, formatting and asynchronous worker behavior.
- Add seven focused parser/fetch/native-worker assertions; six fail before the
  fix. No existing tests are changed or removed.

## MB1012 — Isolate dynamic-command hit-counter failures from valid replies (2026-10-29)

- Contain exceptions and false results from the best-effort hit increment.
  A successfully read and rendered dynamic command still sends its message or
  action when statistics prepare/execute fails, including a lost acknowledgement.
- Keep cleanup and failure logging best effort, use a fixed diagnostic without
  driver details and never retry an uncertain increment. Preserve the atomic SQL,
  template behavior, valid zero-row results and held/invalid-command guards.
- Add seven focused native-dispatch/SQLite assertions; five fail before the fix.
  No existing tests are modified or removed.

## MB1011 — Keep encoded UTF-8 characters whole in IRC chunks (2026-10-29)

- Recognize valid UTF-8 in a bounded window of raw byte input before choosing
  a split or prefix boundary. Accents and emoji can no longer be divided
  between individually invalid IRC messages, notices or ACTION payloads.
- Return raw input as encoded bytes, retain character input behavior and the
  existing byte budgets, sanitation, word wrapping and non-UTF-8 fallback.
  Tiny prefix budgets return no fragment when a complete character cannot fit.
- Add eight focused boundary and real-output assertions; seven fail before
  correction. No existing tests are changed or removed.

## MB1010 — Validate complete poll vote numbers before updating ballots (2026-10-29)

- Require a complete ASCII option number before comparing or storing a vote.
  Mixed Unicode digits such as `2١` no longer become a partial numeric prefix
  that casts or replaces a ballot, changes a weighted winner or emits warnings.
- Preserve valid ASCII votes, leading zeroes, ballot changes, weights, audit,
  metrics, channel isolation, withdrawal and the existing lazy-expiry rule.
- Add eight focused native-registry assertions; five fail before correction.

## MB1009 — Honor scheduling prefixes on urgent reminders (2026-10-29)

- Parse one-off reminder delays without the internally added urgency marker,
  then restore that marker before the final storage-length check. Urgent
  `in`, `dans`, `at` and `tomorrow` reminders now retain their deadline instead
  of being treated as immediately deliverable plain messages.
- Preserve urgency, reminder/tell routing, Unicode text, the 512-character
  metadata budget, audit scope and the existing delivery/claim logic. Ordinary
  reminders and daily/weekly scheduling retain their current behavior.
- Add ten native registry/SQLite assertions; seven fail before correction.

## MB1008 — Confirm Trivia score persistence separately from round credit (2026-10-29)

- Count a saved Trivia point only after a confirmed one-row upsert outcome
  (affected count 1 or 2, no statement error). Missing channel/database,
  prepare/execute failures, zero/unknown counts and lost acknowledgements no
  longer produce a false successful-save metric. Never retry an uncertain write.
- Preserve the valid round point, normal EN/FR win response and achievements;
  send one localized private notice when the leaderboard save is unconfirmed.
  Cleanup and failure logging cannot override the write result. Refuse point
  writes in another caller's transaction; never commit or roll it back.
- Add nine focused SQLite/fault assertions; seven fail before correction.

## MB1007 — Give Trivia its full duration and reject expired answers (2026-10-29)

- Derive each question's start and deadline from one high-resolution timestamp.
  Use one high-resolution arrival sample for expiry and the half-time hint,
  and expire at the deadline itself. Fractional starts no longer round the
  deadline down; answers at or after expiry cannot win a point.
- Preserve EN/FR feedback, score persistence, timeout counters, achievements,
  channel isolation and the existing expiry-on-next-message lifecycle.
- Add six focused clock/registry/SQLite assertions; three fail before the fix.
  Align the existing answer-boundary fixture's clocks and update the static
  Sniper clock contract to verify the shared precise start and deadline.
  No assertions or coverage are removed.

## MB1006 — Match chance-game numeric tokens to Perl's integer parsing (2026-10-29)

- Restrict dice counts/sides, signed modifiers, flip counts and choice weights
  to ASCII digits in native games and playful-v3. Unicode decimal digits no
  longer reach arithmetic as zero or a partly converted numeric prefix.
- Preserve existing unrecognized-token defaults, ASCII bounds, random draws,
  histories, flip counters, native audit and Unicode option labels. Invalid
  weight suffixes remain literal labels. Bump playful-v3 to 1.0.4.
- Add ten focused deterministic assertions; six fail before correction.

## MB1005 — Distinguish failed profile reads from missing users and hostmasks (2026-10-29)

- Contain `userinfo` prepare/execute/fetch errors and confirm reads before
  cleanup. Account failures now produce a private database error rather than
  false absence, silent failure or an escaped exception.
- Keep confirmed account fields when only the hostmask read fails, but label
  masks unavailable and never publish a partial list. Preserve Administrator
  authorization, password-presence projection, SQL, ordering and pagination.
- Add eleven focused registry/SQLite assertions; six fail before correction.

## MB1004 — Confirm account totals and level statistics before output (2026-10-29)

- Contain `users` prepare/execute/fetch errors and require a confirmed total
  plus a complete level breakdown before publishing. Failed reads no longer
  become fabricated zero totals or partial statistics.
- Preserve Master authorization, existing private error notices, SQL and
  successful output. Cleanup and failure logging cannot override read results.
- Add ten focused registry/SQLite assertions; six fail before correction.

## MB1003 — Recheck weather cache age after HTTP and clock changes (2026-10-28)

- Reject future or undated cache entries as fresh weather. Recompute age at
  fallback use so an entry that expires during HTTP, or becomes future-dated
  after a clock adjustment, cannot be displayed as valid cached data.
- Preserve the inclusive 180/900-second limits and existing output. Date a
  successful response when stored rather than when its request started.
- Add nine focused registry/HTTP/clock assertions; five fail before correction.

## MB1002 — Confirm greet reads and preserve zero-valued greeting text (2026-10-28)

- Contain `greet` prepare/execute/fetch exceptions and check the read before
  cleanup, output and auditing. A failed fetch no longer becomes `No greet`;
  cleanup and failure logging cannot override the confirmed outcome.
- Treat the text `0` as a valid greeting. Preserve the existing error response,
  public/private routing, query scope and genuine missing/NULL/empty results.
- Add nine focused registry/SQLite assertions; five fail before correction.

## MB1001 — Honor weather comparison through the meteo alias (2026-10-28)

- Dispatch `meteo compare` to the existing cache-only comparison handler,
  matching `weather compare`. Missing cities now use its private syntax notice
  instead of a provider lookup for a fictitious city.
- Preserve ordinary meteo requests, their gates, URL encoding, cache and audit;
  retain the shared comparison's freshness checks and reply routing.
- Add nine focused registry/HTTP-fixture assertions; four fail before correction.

## MB1000 — Contain birthday UPDATE errors and preserve confirmed writes (2026-10-28)

- Catch prepare/execute exceptions when setting or clearing birthdays.
  Report an unconfirmed UPDATE privately without a success acknowledgement,
  raw SQL error details or an automatic retry.
- Keep cleanup and failure logging from overriding the UPDATE outcome.
  Preserve true-zero success and remove the undefined-date audit warning
  when clearing through `birthday add user <name>`.
- Add 15 focused registry/SQLite assertions; 8 fail before correction.

## MB999 — Distinguish failed reminder reads from empty or partial listings (2026-10-28)

- Confirm complete, error-free fetches before publishing `remind show`,
  `remind list` or `remindlist` results. Contain DBI prepare/execute/fetch
  exceptions and send a private database error instead of false absence,
  partial results or silent failure.
- Preserve incoming/outgoing and channel/private query scopes, list formats,
  pending filters and stored reminders. Cleanup and logging are best-effort.
- Add 14 focused registry/SQLite assertions; 8 fail before the correction.

## MB998 — Bound cached weather comparisons by age (2026-10-28)

- Weather comparison now requires a timestamp no later than the current
  time and at most 900 seconds old, matching the normal weather command's
  maximum stale-fallback age. Old or undated entries use the existing
  no-cached-data response instead of being displayed indefinitely.
- Check each city separately and preserve cached text, key casing behavior,
  output routing, syntax feedback and cache-only operation. Normal weather
  fetching and cache retention are unchanged.
- Add 11 focused assertions through the real weather registry, with an
  offline HTTP fixture and controlled clock; four fail before correction.

## MB997 — Mask service credentials after leading whitespace (2026-10-28)

- Recognize supported private service commands even when preceded by spaces
  or tabs. Trim only the recognized log copy before tokenization so its
  credential positions remain correct. Scope Unicode whitespace semantics
  to the redaction helper, including nonbreaking-space separators.
- Keep caller scalars, actual PRIVMSG/ACTION/NOTICE payloads, chunk limits,
  ordinary-message whitespace and existing unprefixed masking unchanged.
- Add 17 focused assertions through the shared helper and real output paths;
  12 fail before correction. No transport, SQL or dependency changes.

## MB996 — Require distinct outcomes for weighted choices (2026-10-28)

- Native choose and playful-v3 now require at least two case-insensitively
  distinct result labels after interpreting weights. Repeated weighted slots
  no longer turn a single outcome into an accepted choice.
- Refuse invalid input privately before drawing, changing last/history or
  logging a successful native choice. Keep valid pools, weights, labels,
  rendering and channel scope unchanged. Advance playful-v3 to 1.0.3.
- Add 12 focused assertions through real native and v3 handlers; five fail
  independently on each old path. No SQL, configuration or dependency change.

## MB995 — Recall zero as a valid native choice (2026-10-28)

- Native `choose last` now checks whether a stored result is defined rather
  than testing its truth value. A genuine zero, including a weighted zero
  label, no longer produces a false "no previous choice" reply.
- Preserve draws, weighted pools, stored history, channel scope, audit and
  all other commands. playful-v3 already handles zero correctly and is
  unchanged. Add nine focused real-registry assertions; two fail before fix.

## MB994 — Confirm birthday reads before reporting results (2026-10-28)

- Distinguish failed birthday lookups from confirmed unknown users or unset
  birthdays. Contain prepare, execute and fetch failures in both DBI error
  modes and reply with the existing private database-error notice.
- Confirm EOF before publishing upcoming birthdays, so an interrupted fetch
  cannot produce a partial list or false absence. Keep fixed diagnostics and
  best-effort cursor cleanup/logging without exposing raw driver errors.
- Preserve healthy replies, calendar/DST/Feb 29 rules, sorting, limits and
  birthday writes/authorization. Add 17 real-SQLite regression assertions;
  15 fail on the original implementation. No schema or dependency change.

## MB993 — Apply roll options when the dice token is omitted (2026-10-28)

- Preserve the first modifier or advantage/disadvantage option when roll uses
  its default 1d6. Previously `roll +2` silently ignored the bonus and
  `roll adv` rolled only once. Fix native and playful-v3 parsing together.
- Consume an argument only when it specifies the dice. Keep explicit NdN
  and numeric-side syntax, modifier bounds, rendering, draws, audit behavior
  and five-entry channel histories. Advance playful-v3 to 1.0.2.
- Add 17 deterministic assertions through the native registered handler and
  real v3 invocation. Eight fail on each old implementation independently.

## MB992 — Honor timeout-first weighted poll syntax (2026-10-28)

- Recognize the documented `poll 60 weighted Question | A:3 | B:1` order.
  Previously the keyword became part of the question and the poll silently
  counted unweighted votes, potentially selecting a different winner.
- Keep weighted-first syntax, timeout defaults and clamps, literal question
  text after an already consumed keyword, Master authorization and MB991
  empty-field validation. Only the creation parser changes at runtime.
- Add 17 focused real-registry assertions; six fail before correction,
  including public live tally, final result and closing winner checks.

## MB991 — Reject empty poll fields before replacing ballots (2026-10-28)

- Keep trailing fields while parsing poll input and require a nonempty
  question and every option after whitespace trimming. Malformed polls now
  return the existing private syntax notice before altering active polls,
  ballots, metrics or successful-command audit logs.
- Preserve valid zero labels, weighted/Unicode options, timeouts and the
  Master gate. Add 19 focused real-registry assertions; 12 fail before the fix.
  No SQL, configuration, dependency or Trivia changes.

## MB990 — Integrate French Trivia alongside Open Trivia DB (2026-10-28)

- Integrate the previously prepared French source into the current maintenance
  tree: 6,044 attributed OpenQuizzDB questions across 14 categories and three
  difficulties, with the data's CC BY-SA 4.0 license and reproducible builder.
  The catalog is explicitly an archival 2022-02-12 selection.
- Select French with trivia fr and English with trivia en. Preserve the
  historical English default and all Open Trivia DB categories, HTTP parsing
  and retries. French runs locally inside the existing asynchronous worker.
- Localize French game messages and allow omitted accents in answers while
  preserving word boundaries. Keep per-channel scores, SQL schema, stop gates
  and cancellation semantics. Avoid the last 64 French question ids while
  fresh filtered choices remain; never replace a French failure with English.
- Add 84 focused feature assertions, including actual command handlers, real
  SQLite score persistence and one real asynchronous French worker round trip.

## MB989 — Preserve same-unit temperature conversions (2026-10-28)

- Return a temperature's input value when both canonical units are equal,
  instead of subtracting and re-adding offsets through the Celsius pivot.
  Small Kelvin/Fahrenheit values no longer become zero or lose precision
  when converting to the same unit, including aliases.
- Preserve cross-unit formulas, finite-number validation, formatting and
  public/private command delivery. No schema or dependency changes.
- Add 11 focused regression assertions; five fail against the old runtime.

## MB988 — Remove forced alternation from playful random draws (2026-10-28)

- Replace playful-v3's private linear-generator modulo with the native Perl
  random index calculation already used by the built-in games. Coin flips
  no longer alternate mechanically; dice and choices use the same corrected
  helper without changing their limits, weighting, rendering or history.
- Advance playful-v3 to 1.0.1 without changing activation, permissions, jobs
  or configuration. Remove the obsolete private-generator test seed.
- Add 18 deterministic assertions for repeatable coin/dice outcomes, bounds,
  counters, channel isolation, advantage and weighted choices.

## MB987 — Preserve round() values at numeric boundaries (2026-10-28)

- Compare the fractional part before rounding instead of adding a half first.
  Values immediately below a half no longer round away from zero, and large
  exactly represented integers no longer gain or lose one unit.
- Preserve the existing half-away-from-zero rule, numeric limits, parser,
  result formatting, command routing and calculation history.
- Add 22 focused regression assertions, including the actual public/private
  calc handler. No schema, configuration or dependency changes.

## MB985 — Apply duel karma as one confirmed score pair (2026-10-27)

- Replace the two independent duel karma writes with one parameterized
  multi-row UPSERT on the canonical InnoDB KARMA table. A losing-row SQL
  failure no longer leaves the winner's point committed by itself.
- Require the existing autocommit context and a confirmed two-row result
  before updating wins, losses, streaks, cooldown, achievements and success
  accounting. Contain write errors, clean up independently and never retry an
  uncertain acknowledgement automatically or expose raw driver details.
- Keep a confirmed duel successful when cleanup or the optional karma
  achievement read fails. Preserve draw/critical/fumble rules, channel scope,
  opponent checks, the Games gate and existing achievements. No schema change.

## MB983 — Finish stopping pending and between-round Trivia games (2026-10-27)

- Stop an ongoing Trivia series during an asynchronous question request or
  between questions, as well as while a question is active. Clear abandoned
  round counters, session scores and hint state after the existing Master gate.
- Keep late callbacks inert through the existing per-channel request token;
  a later plain `trivia` command no longer resumes the cancelled series.
  Preserve persisted scores, other channels and completed-game scoreboards.
- Exercise all three native facades and actual registry handlers, delayed and
  duplicate completions, authorization and real SQLite score persistence.
  No SQL schema, network-fetch or plugin activation changes are required.

## MB982 — Keep hyphenated karma targets intact (2026-10-27)

- Recognize a complete hyphenated nickname in automatic `nick++` / `nick--`
  and explicit `karma +|-|++|-- <nick>` votes. The old parser could ignore
  `Alice-Bob` or credit/debit the unrelated `Bob` account instead.
- Preserve internal/trailing hyphens while separating the vote operator, and
  require a complete token at the start of a word. An absent or overlong name
  no longer falls back to a present nickname suffix.
- Keep presence/self-vote checks, cooldown, brigade protection, the three-vote
  cap, watchers, achievements and persisted history bound to the same full
  target. Exercise real handlers and SQLite persistence; no SQL schema change.

## MB981 — Confirm native quote views before recall accounting (2026-10-27)

- Contain SQL prepare/execute/fetch errors in native `q view` / `q v` and
  distinguish a failed read from a confirmed missing quote. Inspect the row
  status before cleanup, public display, recall updates and command logging.
- Use the existing fixed private error notice on an unconfirmed read, omit
  raw driver details and attempt cursor cleanup independently. Preserve
  confirmed views/absence when only cleanup fails; recall counters remain
  best-effort and unrelated random-quote memory stays unchanged.
- Exercise both native facades and the actual `q` registry aliases with real
  SQLite writes, foreign keys, an independent observer, both DBI error modes,
  anonymous/registered authors, Unicode excerpts and cross-channel isolation.
  No SQL schema or runtime configuration changes are required.

## MB980 — Publish only confirmed native quote searches (2026-10-27)

- Contain SQL prepare/execute/fetch errors in native `q search` / `q s`.
  Inspect every fetched row and the end-of-results status before cleanup;
  discard an unconfirmed result instead of publishing a partial ranking,
  a false absence or a misleading request to refine the search.
- Attempt cursor cleanup independently, retain confirmed results if cleanup
  alone fails, and use the existing fixed database error notice without raw
  driver details or a successful command log on failure. Do not retry silently.
- Preserve literal LIKE escaping, AND matching, relevance/newest-id ordering,
  channel scope, bounded output and read-only behavior. Exercise both native
  facades and the real `q` registry aliases on SQLite in both DBI error modes.
  No SQL schema or configuration changes are required.

## MB979 — Contain native quote insertion failures (2026-10-27)

- Contain INSERT preparation/execution failures in native `q add` and
  `quote add`, inspect statement errors before cleanup, and finish every
  allocated insertion cursor independently. Unconfirmed writes receive the
  existing fixed error notice without a success log or contribution hook.
- Never retry a lost acknowledgement automatically: the row may already be
  committed. Keep confirmed additions successful when only cleanup or optional
  inserted-id retrieval fails, retaining the existing id fallback and capturing
  the quote id before contribution hooks can perform another INSERT.
- Exercise both native facades and the real command registry with SQLite,
  foreign keys, an independent observer, both DBI error modes, Unicode,
  anonymous/authenticated authors and explicit recovery. No SQL schema change.

## MB978 — Use the canonical author key in native quote statistics (2026-10-27)

- Join the native `q stats` top contributor on `USER.id_user`, matching the
  canonical schema and quote author foreign key. The previous `USER.id` join
  omitted the contributor or raised a SQL error on a canonical installation.
- Keep totals, anonymous leaders, channel scope, age text and existing logging
  unchanged. No schema migration is required.
- Exercise both native facades and the real command registry with read-only
  SQLite, both DBI error modes, authenticated/anonymous callers, conflicting
  legacy ids and parity with the existing API v3 statistics service.

## MB977 — Confirm native quote rankings (2026-10-27)

- Reject partial or failed ranking and fallback reads; contain database errors and finish cursors independently.
- Preserve confirmed empty results, ranking output and the legacy recent-quotes fallback.

## MB976 — Confirm native quote counts before publishing them (2026-10-27)

- Contain SQL prepare/execute/fetch failures in native `quotecount` and
  `quote count`, for both channel totals and author-prefix counts. Failed
  reads now use the existing database error notice instead of silence, an
  uncaught exception or a fabricated zero count.
- Inspect statement errors and require an aggregate count before cleanup.
  Attempt cursor cleanup independently and retain confirmed counts when only
  cleanup fails. Preserve channel scope, anonymous totals and literal LIKE
  escaping for author prefixes; do not retry a failed count automatically.
- Exercise both native facades and real registry handlers on read-only SQLite,
  including both DBI error modes, real empty counts and recovery on a later command.

## MB975 — Restore native quote-add alias dispatch (2026-10-27)

- Route native `quote add` through the same context-aware handler as `q add`.
  The old registry adapter supplied shifted positional arguments to
  `mbQuoteAdd`, losing the caller, channel and quote text before any insertion.
- Retain the original context arguments and the existing author attribution,
  duplicate detection, syntax/length checks and database failure responses.
- Exercise real registry entries and SQLite persistence, including the official
  `quotes-v3` disabled/off/observe/on states and exact native-handler restoration
  after unload. No SQL schema or plugin activation changes are required.

## MB974 — Confirm the native quote duplicate lookup before adding (2026-10-26)

- Reject failed duplicate lookups in native `q add` / `q a`, including DBI
  fetch errors that return no exception. A failed read no longer becomes
  permission to insert a new quote or acknowledge a duplicate.
- Contain lookup prepare/execute/fetch exceptions, inspect statement errors
  before cleanup, and attempt cursor cleanup independently. Keep the existing
  fixed database error notice and omit raw driver details from lookup logs.
- Exercise both native facades and the actual context dispatcher with real
  SQLite writes, an independent observer, both DBI error modes, duplicate and
  absent text, cleanup faults, channel scope and author attribution.

## MB973 — Keep native factoid recall accounting on the observed row (2026-10-26)

- Read the factoid id with its value and increment hits by that id and channel,
  rather than by keyword. A replacement created after the read no longer
  inherits a recall for the deleted factoid's text.
- Skip optional accounting if the observed id is unavailable, without falling
  back to the keyword. Keep confirmed text display and its metric independent
  of best-effort counter failures, and attempt cursor cleanup after execution errors.
- Exercise all three native facades, both quiet modes and DBI error modes with
  independent SQLite connections, replacement/removal/move races and counter faults.

## MB972 — Contain native factoid store failures (2026-10-26)

- Contain prepare/execute exceptions in native `learn` and finish every
  allocated store cursor, including when execution fails without throwing.
  Keep the existing fixed failure notice and withhold success bookkeeping
  until the write acknowledgement is confirmed.
- Do not retry an uncertain write automatically. Preserve normal confirmations
  for successful UPSERTs, including unchanged rows and cleanup errors after
  a confirmed execution, with contribution accounting exactly once.
- Exercise all three native facades with actual SQLite writes, both DBI error
  modes, lost acknowledgements after commit, cursor cleanup and explicit retry.

## MB971 — Confirm native factoid reads (2026-10-26)

- Contain prepare, execute and fetch failures in native `whatis`, `factoid`
  and `factoids` reads. Inspect the DBI statement error before cursor cleanup
  and discard partial listings or rankings instead of reporting success.
- Keep confirmed absence distinct from failed reads. Explicit commands retain
  their existing lookup/listing error notices; the `?keyword` shortcut remains
  silent on absence and error, and only confirmed recalls update counters.
- Exercise all three native facades with real SQLite queries, both DBI error
  modes, partial results, cursor cleanup, healthy/empty reads and channel scope.

## MB970 — Authenticate native factoid authorship (2026-10-26)

- Native `learn` records an account author only when the resolved user is
  authenticated and has a positive numeric id. Recognized but logged-out users
  use the existing anonymous SQL NULL identity, retaining their IRC display nick.
- Pass the same verified identity to community contribution accounting, so an
  unauthenticated caller cannot inherit a matched account's stored contributions.
- Exercise all three native facades with actual users, SQLite foreign keys,
  persisted achievement counts, subsequent `forget`, author-preserving updates
  and parity with the existing API v3 factoid write service.

## MB969 — Reject incomplete quote reads (2026-10-26)

- Check DBI statement errors after fetching quote results, before cleanup can
  clear the error. Non-throwing fetch failures no longer appear as empty or
  partial successful searches, counts, rankings or individual quote reads.
- Fail the whole operation when either stage of a random selection or quote
  statistics read fails, without publishing partial results or proceeding to
  recall accounting. Genuine absence keeps its existing successful result.
- Exercise all eight read operations with real SQLite queries, both DBI error
  modes, failures before/after a row, later-query failures, cursor cleanup and
  official plugin commands through the real runtime bridge.

## MB968 — Confirm factoid write lookups and deletions (2026-10-26)

- Reject failed channel/author lookups in the API v3 factoid write service,
  including non-throwing DBI fetch failures. A database error no longer becomes
  a missing-channel or missing-factoid answer.
- Require a known, error-free affected-row count before acknowledging deletion.
  A concurrently removed factoid yields the existing idempotent `not_found`
  outcome; a replacement under the same keyword is preserved.
- Exercise real SQLite reads, two-connection deletion/replacement races, both
  DBI error modes, cursor cleanup and the official plugin command bridge.

## MB966 — Preserve factoid deletion identity and authorization (2026-10-26)

- Native `forget` authorizes recorded account authors by authenticated user id
  instead of mutable IRC nickname text. Keep nickname ownership only for facts
  with a NULL account author, and require authentication for channel-op rights.
- Delete the exact factoid id that was read and authorized, within its channel.
  A replacement under the same keyword is preserved; zero-row deletes no longer
  produce success notices or deletion metrics.
- Contain lookup/deletion failures, distinguishing SQL errors from confirmed
  absence and reporting unconfirmed deletions without raw exception text.
- Exercise all three native facades with actual users, SQLite authorization
  lookups, two-connection replacement races and both DBI error modes.

## MB965 — Confirm personal note storage before changing the cache (2026-10-26)

- Distinguish failed or partial NOTE reads from a confirmed empty result.
  Add, list, export, search and delete stop on an unconfirmed initial load,
  preserving the ten-note cap and withholding incomplete cached contents.
- Acknowledge saves only after confirming the inserted row and its real id;
  remove the ordinal-id fallback that created unsaved notes in memory.
- Update the deletion cache only after a confirmed SQL deletion. After an
  uncertain write, missing insert id or zero-row delete, require a fresh read
  before the next operation so a committed but unacknowledged write is visible.
- Exercise native commands through all three facades with SQLite, both DBI
  error modes, lost acknowledgements, partial reads and successful recovery.

## MB964 — Preserve dictionary callback runtime scope (2026-10-26)

- Classify dictionary reads from bare-word events as events, retaining their
  declared resource name for both quarantine checks and failure reports.
  Reject new reads and discard late completions for a quarantined event.
- Record successful dictionary callbacks at the same boundary as failures,
  clearing the matching active streak while retaining recent failure history.
- Exercise native command, word-event and scheduled-job invocations with held
  dictionary completions, channel-scoped quarantine, recovery and policy edits.

## MB963 — Keep reminder wall times through daylight-saving changes (2026-10-26)

- Resolve daily, weekly and `at HH:MM` deadlines on the server's local calendar
  instead of adding fixed 24-hour offsets. Apply the same calculation when
  reinserting recurring reminders so their requested hour survives DST changes.
- Keep the existing sixty-second guard, weekly repeat rule and elapsed relative
  delays. Normalize skipped times forward and select the first repeated time;
  avoid duplicate daily delivery in the repeated hour.
- Exercise real native creation/delivery through all three facades with SQLite
  and independent DateTime expectations, including half-hour DST, leap dates,
  year rollover, recurring insertions and invalid stored recurrence tags.

## MB962 — Keep seen lookups scoped and reliable (2026-10-26)

- Resolve uncached channel identities before reading legacy history. An
  unresolved requested channel no longer falls back to another channel's quit.
- Distinguish failed USER_SEEN reads from empty results for exact and wildcard
  lookups. Contain prepare/execute/fetch exceptions and withhold partial matches.
- Apply the existing message cleanup and display bound to live/archive legacy
  text and global quit reasons; remove remaining tab/DEL control characters.
- Keep the confirmed seen reply when the optional activity counter fails at
  prepare, execute or fetch. Exercise real SQLite queries and all native facades.

## MB961 — Preserve reminder snoozes and validate scheduled messages (2026-10-26)

- Claim delivery only while the stored message still matches the selected
  snapshot. A snooze completed after the delivery read now remains pending
  until its new deadline, including daily and weekly reminders.
- Apply snoozes conditionally against their original message, retaining a
  concurrent confirmed edit and reporting a conflict instead of overwriting it.
- Reject empty urgent/recurring reminders and zero or unrepresentable delays.
  Validate the 512-character budget after adding scheduling metadata so huge
  delays cannot become immediately due and oversized messages never reach SQL.
- Reproduce races with two real SQLite connections through all three native
  function facades. Preserve recurrence tags, Unicode text and normal delivery.

## MB960 — Keep the configured Git origin across updates (2026-10-26)

- Read the first configured `remote.origin.url` before cloning. Let Git apply
  `url.*.insteadOf` for transport so a temporary mirror never replaces the
  installed release's permanent origin.
- Exercise real local Git repositories and release rotations, including HTTPS
  without `.git`, SSH syntax, multiple fetch URLs, paths with spaces, and a
  second update after deleting the mirror. Reject missing/empty origins early.
- Keep the current shutdown, private-state preservation and activation flow.

## MB959 — Le mot le plus long (2026-10-25)

- R7: the first accepted dictionary-maximum word wins and closes the round
  immediately. Announce length plus the configured top bonus (default +3),
  save all round scores once, then start the next draw without a timer wait.
  Keep timeout behavior and existing totals; pause on uncertain persistence,
  preserve the actual win week and reject old-round queued guesses.

- R6: announce accepted words publicly in their current channel, including the
  player's nickname, normalized word, length and next minimum. Use one bounded
  message for either bare words or command proposals; keep refusals private.
  Show the dictionary's maximum word length in every opening draw, while keeping
  solutions hidden until the round ends and the player record initially at zero.
  Preserve strict round records, deadlines, dictionary results and saved scores.

- R5: require each accepted proposal to beat the current round record strictly.
  Start that record at zero for every draw; refuse shorter/equal words before
  creating a player or changing their accepted word. Explain the next minimum
  privately and in rack status. Keep earlier accepted points and saved totals.
- Leave the dictionary solver and maximum reveal unchanged. Cover strict record
  advancement, equal-word rejection, normalization and new-round initialization
  through the Engine and both native proposal routes.

- R4: fix a native partyline crash when a Unicode reply (including the unknown
  plugin diagnostic) reaches a byte-only socket. Encode output before queueing
  while preserving existing UTF-8 bytes, Telnet IAC negotiation and raw input.
  Cover deferred partial writes, CODE/Future writes, real Telnet and DCC sessions,
  unknown-package replies, continued commands and successful plugin disable.

- R3: accept bare words during open rounds through a scoped native event;
  preserve command forms, authentication, deadlines and exclusion policies.
- Add all-time and ISO weekly cumulative rankings, personal totals, pagination
  and tied ranks. Save completed rounds atomically with retry receipts; retain
  old best-match records separately, without inventing historical totals.
- Add private per-channel collections under storage.kv with strict validation,
  locked atomic CAS writes and explicit capacity failure. No SQL schema change.

- R2: fix the standalone dictionary preflight to use the native Mediabot::Conf
  loader, resolve existing core dependencies before install, and report the
  shipped guide path. Add real-configuration CLI regression coverage.

- Add the default-off Perl API v3 package `longest-word-v3`: `!motlong` / `!longest`,
  finite per-channel matches, weighted draws, common deadlines, personal bests,
  equal optimal-word bonuses, bounded participants and saved best-match records.
- Add the narrow `data.dictionary.read` facade for `DICT.DICT`, with indexed
  batched reads on a child-owned read-only MariaDB connection, timeouts, cache,
  cancellation and registration/policy-bound completions.
- Keep game rules in the plugin, application SQL schema unchanged, and credentials
  in private configuration. Ship a local rules demo, dictionary preflight and
  native solver/worker/runtime tests. No SQL dump is committed.

# Changelog — Mediabot v3

## MB958 — Give channel read views dedicated source owners (2026-10-25)

- Extract radar into `Stats/Radar.pm` and features/observatory with their three
  state/uptime/energy helpers into `Diagnostics/Commands.pm`.
- Preserve all six function bodies, historical command/helper aliases, public
  bot methods, SQL/binds, chanset defaults, channel scopes, reply routes and metrics.
- Reduce `UserCommands.pm` from 2,686 to 2,288 lines and extend contributor
  navigation; keep the diagnostic publisher and mbweb readers unchanged.
- Follow the moved read views in existing SQL, encoding and storage-neutrality
  checks; exercise three fresh load orders and real command paths. No schema changes.


## MB957 — Give horoscope and achievement views dedicated owners (2026-10-25)

- Extract the horoscope command and four zodiac helpers into `Users/Horoscope.pm`,
  and achievement presentation plus three formatters into `Users/AchievementView.pm`.
- Preserve all nine function bodies, the shared zodiac table, historical helper
  aliases and command exports. Keep Games policy, daily local random draws,
  UTF-8 output, channel/private routing, secret visibility and progress hooks.
- Reduce `UserCommands.pm` from 3,332 to 2,686 lines; extend the contributor map
  and follow extracted implementations in existing regression checks.
- Exercise three fresh load orders and real command paths, with transport,
  calendar and achievement hooks replaced after loading. No schema changes.


## MB956 — Channel sayings and affinity modules (2026-10-25)

- Move `userTopSay_ctx` into `Stats::History` and `mbCompat_ctx` into
  `Stats::Affinity`, retaining both function bodies, legacy exports and bot
  methods. `UserCommands.pm` shrinks from 3,730 to 3,332 lines.
- Preserve Administrator/authentication gates, literal nick matching, private
  detail pagination, Games policy, channel scope, live/archive gathering,
  scoring, achievement progress, metrics and existing async dispatch.
- Point ten existing source-regression cases at the actual owners; add three
  cold-load integration checks for API identity, denied access, output routing
  and late-bound progress hooks. Update the contributor navigation guide.


## MB955 — Give level lookups and profile views dedicated owners (2026-10-25)

- Extract four exact account/channel level readers into `Users/Levels.pm`,
  and userstats, userinfo and greet into `Users/Profiles.pm`.
- Preserve all seven function bodies, exports and public bot methods; retain
  Context authorization, SQL/binds, failure return values, private views,
  password-presence projection, hostmask limits and UTF-8 pagination.
- Reduce `UserCommands.pm` from 4,104 to 3,730 lines and extend the contributor
  source map and offline test examples.
- Follow implementations in existing SQL/password/pagination checks, and
  exercise three native load orders, empty-input and role-guard paths.


## MB954 — Give birthdays and last-seen lookups dedicated source owners (2026-10-25)

- Extract the birthday command and six helpers into `Users/Birthdays.pm`,
  and seen into `Users/Seen.pm`; preserve all eight function bodies.
- Keep historical aliases, public bot methods, transports and identity lookup;
  preserve authentication, calendar/DST rules, SQL, wildcard escaping, channel
  scope and live/archive failure semantics.
- Reduce `UserCommands.pm` from 4,841 to 4,104 lines and extend the developer
  source map and offline test examples.
- Follow the implementations in existing calendar, history and SQL checks;
  exercise real calendar helpers, authorization guards and three import orders.


## MB953 — Give small games and duels dedicated source owners (2026-10-25)

- Extract built-in 8ball, slap, roll, flip and choose into `Games/Chance.pm`,
  and duel into `Games/Duel.pm`, preserving all six function bodies.
- Keep the facade exports, public bot methods, late transport hooks and duel
  achievement-progress hook; preserve random draws, histories, karma SQL,
  cooldowns and output.
- Reduce `UserCommands.pm` from 5,408 to 4,841 lines and extend the contributor
  source map and offline test examples.
- Follow the implementations in existing source checks and exercise native
  game paths, channel isolation and three fresh-interpreter load orders.


## MB952 — Channel statistics in dedicated contributor modules (2026-10-24)

- Extract ten existing commands from `UserCommands.pm` into
  `Stats/Activity.pm` (stats, top, active, when, compare, heatmap, monthstats)
  and `Stats/History.pm` (wordcount, streak, last).
- Preserve the ten function bodies, SQL, archive scopes, output, achievements
  and cache rules. Keep historical exports and call-time transport hooks.
- Reduce `UserCommands.pm` from 6,594 to 5,408 lines and extend the developer
  source map with the new owners and targeted test commands.
- Move existing source checks with their implementations, preserve cross-domain
  filter/migration checks, and exercise three import orders and public aliases.


## MB951 — Give game code and new contributors a clear home (2026-10-24)

- Extract Trivia and Quotegame into dedicated Games modules, preserving legacy
  command/helper imports, runtime hooks, scores, SQL and async/timer behaviour.
- Move existing source-location checks to the implementation owners and verify
  game/facade load-order compatibility without changing the command catalogue.
- Add a developer path from clone to offline tests and a source ownership map;
  align CONTRIBUTING with the native runner and ignore local Perl dependencies.
- Give README a direct contribution entry and neutral LLM attribution.
  No schema, private settings, activation, dependency or service changes.


## MB950 — Close the delivered 3.6dev roadmap (2026-10-24)

- Record all five delivered directions and confirmed MB949 installation,
  31,105 passing server assertions and pushed commit b010abe.
- Close the MB938–MB949 development cycle and retain the three unperformed
  field checks in a separate deployment/release acceptance checklist.
- Update the README links. Documentation only; no runtime, schema, settings,
  dependency or service changes, and no new stable release.


## MB949 — Replay the configured conversation cadence (2026-10-24)

- Fix Spark offline replay ignoring the nine configured pacing options;
  share the existing live configuration mapping without changing runtime defaults.
- Model accepted local bot output using a metadata-only output event, so the
  replay exercises the current pressure pause without relying on a self echo.
- Keep refused outputs pressure-free, reject content-bearing output metadata
  and preserve the bounded decision-only report.
- Validate against the native live factory and configured/default scenarios.
  No schema, automatic activation, provider work or service changes.


## MB948 — Consolidate conversation, contribution and adoption (2026-10-24)

- Add Master/Owner conversation profiles to the existing chanset command:
  quiet, balanced, animated, show and guarded one-step restore.
- Change only three existing spontaneous-output gates and optional Hailo ratio
  in one transaction; retain all other channel settings and delivery guards.
- Add a minimal API v3 package generator and native offline lifecycle workshop,
  with one requested capability, default-off behavior and safe namespace refusal.
- Link the first-channel walkthrough, conversation scenarios and plugin workshop
  from README and consolidate the roadmap delivery/operational acceptance status.
- No schema, automatic activation, production deployment or service changes.


## MB947 — Linked saved-reference search (2026-10-24)

- Add `memory find <text>`: privately find saved quotes and factoid keys/values
  in the current channel, with dated, attributed excerpts and recall commands.
- Match up to six literal words using parameterized, channel-bound reads;
  return at most three references per collection with an overflow hint.
- Reuse OnThisDay and Factoids gates and the existing async memory delivery.
  Distinguish disabled, unavailable and empty collections; preserve recall hits.
- Keep random/date memory journeys and specialized recall commands unchanged.
  No schema, private configuration or service changes.


All notable changes to Mediabot v3 are documented here.

Versioning follows the project rule: odd minor versions are stable releases
and even minor versions are development lines. **3.5** is the current stable
release. The current development line is `3.6dev`.

---



### MB946 — Revisit a channel day and follow its history (2026-10-24)

- Accept an optional strict calendar date in memory while preserving bounded
  random journeys. Use the current channel and archive content policy, retain
  the thirty-day exclusion and bypass random selection for a requested date.
- Add a compact private navigation line to repeat the day, inspect its calendar
  anniversary or open its supported yearbook, using the instance command prefix.
- Distinguish failed history reads from a genuinely empty selection. Keep the
  OnThisDay gate and NOTICE delivery, and record MB945 server acceptance.


### MB945 — Reauthorize queued Hailo work at provider handoff (2026-10-24)

- Recheck current channel gates and IRC generation when a queued reply obtains
  its provider slot. Drop revoked work before submission and continue with the
  next valid channel; keep final delivery and typing-delay checks authoritative.
- Request immediate-only Hailo transport so antiflood cannot turn a stale queued
  reply into a claimed delivery or retained context. Preserve ordinary output
  queue behavior, local fallback, learned brains and existing pacing settings.
- Add native queue/transport scenarios, make the historical late-rejoin fixture
  revoke after handoff, and record MB944 server acceptance in the roadmap.


### MB944 — Recheck Spark cadence at the delivery boundary (2026-10-24)

- Reuse current adaptive revival and momentum pauses when an asynchronous
  candidate returns and in the final sender state check. Missing observations
  cannot authorize fresh spontaneous output; record a bounded refusal reason.
- Request immediate-only Spark transport so antiflood cannot acknowledge a
  queued contextual reply as delivered. Preserve each permitted story batch
  and the single promised Portal/Mosaic continuation under its existing gates.
- Add native late-output scenarios and confirm MB943 server acceptance in the
  roadmap. Keep explicit commands, Hailo delivery, schema and opt-ins unchanged.


### MB943 — Let Spark notice the bot has just spoken (2026-10-24)

- Record automation pressure after accepted public PRIVMSG/ACTION output, so
  Spark's existing breathing pauses also see Hailo, AI and ordinary bot replies
  without server echo. Retain only channel-local timing metadata.
- Preserve human context/counts, independent Wit/Quip observation and transport
  acknowledgement. Rejected, private and only deferred output adds no pressure;
  unobserved channels cannot allocate or evict Spark context.
- Add native output/orchestrator scenarios and update roadmap acceptance for
  MB942. Keep schema, opt-ins, pacing defaults, providers and services unchanged.


### MB942 — Keep Hailo corrections tied to the recent conversation (2026-10-24)

- Expire each volatile post-edit context line after five minutes. New traffic
  cannot revive an older subject, and future-dated turns are discarded.
- Recheck the original context snapshot before a queued provider request starts,
  without importing later human turns. Preserve local fallback, queue bounds,
  command/bot exclusions and late delivery checks.
- Record the diagnostic pilot's confirmed and pending evidence in the roadmap;
  retire the blocked account/Ansible recipes and resume conversation work.
  Keep schema, private settings, learned brains and running services unchanged.


### MB941 — Update the HTTP parser after the deployment audit refused it (2026-10-24)

- Lock body-parser 2.4.0 and its required qs 6.16.1 to address
  CVE-2026-111181 / GHSA-27r3-jxmh-p828. Preserve all other dependency entries,
  direct dependency ranges and the deployment audit threshold.
- Qualify a clean production install, dependency loading, native HTTP parser
  compatibility and the existing Node/Perl suites before resuming the web pilot.
  Keep private configuration, database schema and running services unchanged.


### MB940 — Channel-scoped failure observations and web diagnosis (2026-10-24)

- Extend `.diagnose` with retained RSS error counts, callback exceptions and
  bounded loaded API v3 policy/failure/quarantine observations. Read existing
  ledgers without creating them and observe policy without cloning config.
- Attribute scheduler exceptions only to the completing registration and
  generation. Retain no message and never invoke work while observing it.
- Prepare HTML/JSON diagnosis in canonical mbweb source. Refresh identity and
  check channel access before reading; omit global inventories, escape output
  and hide expired, invalid or mismatched publications.
- Add optional atomic local publication for at most eight explicit channels,
  disabled by default. No private config, schema, deployment or provider probe
  changes. Keep 1,158 Perl cases; extend existing native and Node test files.

### MB939 — Observe RSS, RandomQuote and scheduler without changing state (2026-10-23)

- Extend private `.diagnose #channel` with the loaded runtimes' RSS pacing and
  RandomQuote attempt state, plus the two expected instance scheduler tasks.
  Distinguish absent, busy, invalid and unavailable observations; show file
  timestamps, configured/default intervals and persisted attempt deadlines.
- Share a bounded JSON reader using existing nonblocking shared locks and
  read-only file handles. Create or repair no files, alter no lock modes, and
  reuse each component's validation and status rules without claiming work.
- Label RSS reservations, RandomQuote pending tickets and scheduler callback
  starts accurately. A wakeup or an enabled flag is not evidence of delivery.
  Keep independent observations, privacy, authorization and feature gates.
- Add six native regression groups to the existing Partyline case, retaining
  1,158 case files; six existing structure checks cover the two new modules.
  Record MB938 server acceptance and the first enrichment in the roadmap.

### MB938 — Start the new roadmap with private channel diagnostics (2026-10-23)

- Add a reusable, read-only channel observation report and the Master/Owner
  Partyline command `.diagnose #channel`. Separate fresh persisted flags from
  observed transport/runtime/JOIN state, missing catalogue entries and unknowns.
- Explain AppleMusicFallback's AppleMusic prerequisite and independent URL
  gates. Keep requests and bounded UTF-8 replies private; expose no credentials,
  raw errors or conversation content. Existing feature policies stay unchanged.
- Update the development roadmap around administration, channel personality,
  community memory, contributor plugins and adoption. This first lot adds no
  web endpoint, schema, configuration change or live provider probe.
- Extend the existing Partyline case with seven native DBI/IO::Async groups;
  keep 1,158 case files with eight explicit assertions and six existing module
  structure checks automatically covering the two new modules.

### MB937 — Acknowledge quote deletions only after a confirmed DELETE (2026-10-23)

- Check affected rows in historical and v3 quote deletion paths. A concurrent
  deletion now returns the existing not-found outcome without a success audit.
  Bind the historical DELETE to the channel checked during authorization.
- Contain historical prepare/execute/fetch exceptions and distinguish lookup
  failures from absence. The shared v3 single-row reader also prevents failed
  duplicate checks from falling through to a fresh insert.
- Preserve author/Administrator/channel-level policy, thresholds, formatting and
  Unicode. Replace a duplicated policy test with grouped native DBI scenarios;
  keep 1,158 case files and reduce the assertion count by seven.

### MB936 — Bind delayed VDM replies to their original IRC context (2026-10-23)

- Reuse IRC::DeliveryContext for manual and Spark VDM fetches. Reject late
  stories and errors after transport/runtime replacement, reconnect, a new JOIN
  generation, CASEMAPPING changes or shutdown, even when current policy allows.
- Release only the completing request's reservation before revalidation; stale
  results do not consume repeat history or affect coalesced current waiters.
- Preserve gates, requested IDs, formatting, Unicode and ordinary/offline caller
  behavior. Replace the existing late-validation case with native fork/pipe and
  lifecycle scenarios; keep 1,158 case files with four additional assertions.

### MB935 — Keep database timer additions atomic with native setup (2026-10-23)

- Commit a new TIMERS row only after its Periodic timer has been constructed,
  attached and started; publish runtime ownership and allow callbacks only after
  commit. Contain lookup/setup errors, clean partial notifiers and roll back only
  the operation's transaction. Refuse caller-owned transactions without changes.
- Guard delayed callbacks by timer identity and use weak references so removed
  or failed attempts cannot emit commands or retain their bot through callbacks.
- Preserve validation, Owner access, intervals, Unicode confirmations and IRC
  guards. Replace the existing structural add/remove case with grouped native
  DBI/IO::Async scenarios; keep 1,158 case files and reduce assertions by four.

### MB934 — Validate reminder snoozes and acknowledge only confirmed updates (2026-10-23)

- Parse the complete remindsnooze delay, preserving documented integer units,
  optional leading plus and existing unit order. Reject negative, fractional,
  partial, duplicate, zero or unrepresentable delays before database access.
- Check reminder lookup/update errors and affected rows. Re-read successful
  zero-row updates to distinguish an identical snooze from a reminder delivered,
  cancelled, deleted or reassigned since lookup; never revive a claimed reminder.
- Preserve Unicode text, recurrence markers, historical facades and success
  wording. Extend the existing case with grouped native DBI regressions;
  retain the schema and the 1,158-case catalogue.

### MB933 — Make user creation and channel purges atomic (2026-10-23)

- Commit a new USER and its initial USER_HOSTMASK together. Check SQL results,
  capture the user id once and report success only after commit; failed initial
  Owner registration leaves no orphan account blocking a clean retry.
- Check channel purge begin/commit and deletion results before PART, timer/cache
  cleanup or success output. Keep the original diagnostic and roll back only
  transactions owned by the operation. Preserve successful zero-row deletions.
- Retain existing privilege gates, password hashing, bound values, optional
  helper hostmasks, purge scope and schema. Add grouped native DBI regressions
  to two existing cases without increasing the case catalogue.

### MB932 — Preserve achievement merit and aliases across SQL failures (2026-10-23)

- Transfer exact IRC aliases to the retained profile before deleting a merged
  profile; preserve oldest unlocks, maximum progress and observation timestamps.
- Give profile merges, legacy JSON imports and timezone hour-band resets one
  checked transaction boundary. Refuse caller-owned transactions, check SQL and
  commit results, restore the DBI error mode and roll back only owned work.
- Keep live legacy JSON on failed imports and publish reset cache/queue changes
  only after commit. Retain the JSON fallback and existing schema.
- Extend the existing achievement identity case with grouped native DBI failure
  regressions; no new case file in the catalogue.

### MB931 — Richer Reddit preview details (2026-10-23)

- Use [reddit] with the same black-on-orange IRC colours and immediate reset.
  Preserve the bold title, theme-neutral metadata and 400-byte UTF-8 line.
- Enrich valid basic previews from the official public embed iframe. Display
  available score, comments/replies, UTC publication date, content type and
  labels, bound to the exact post/comment rather than surrounding content.
- Use a comment's own prose when available, retaining explicit parent-title
  context for code/art or quoted-only bodies. Removed content invalidates stale
  prose; detail failures preserve the usable base preview. Respect detail-source
  429 backoff, use no redirect retries and bound optional collection time.
- Add nine grouped scenarios to the existing isolated Reddit case and exercise
  the enriched path in the native worker test. No new case file, schema change,
  private configuration, activation or other provider change.

### MB930 — Opt-in Reddit previews (2026-10-23)

- Add a dedicated Reddit provider and +Reddit channel policy, off by default.
  Authorized activation registers the missing catalogue data in existing
  tables; no schema, migration, private configuration or API key change.
- Render one compact line with a black-on-orange reddit badge, bold title,
  theme-neutral attribution and a 400-byte UTF-8 budget. Recognize posts,
  comments, aliases, short/share links, communities, profiles and media URLs.
  Clearly label parent-title context when a comment embed omits its body;
  unavailable public metadata never becomes an invented title.
- Use public oEmbed/HTML and HEAD-only media lookups in bounded AsyncWorker
  children. Check source identity, validate redirect hosts, respect 429 backoff,
  coalesce/cache lookups and revalidate policy epoch and IRC delivery context.
- Add a read-only offline/live checker and one isolated case with 32 grouped
  scenarios, including native async completion and timeout/reaping. Retain
  every existing case and the mandatory complete installer validation.

### MB929 — Opt-in Apple Music links on Spotify and YouTube (2026-10-23)

- Add +AppleMusicFallback, off by default even without a catalogue entry.
  Only an authorized explicit chanset command registers the existing-table
  catalogue data and enables the requested channel. No schema change.
- Preserve the AppleMusic announcement; add up to two direct counterpart links
  with the exact existing Spotify/YouTube badges and theme-neutral body text.
  Match exact-track lookup metadata, artist/title/version and duration; omit
  unconfirmed results rather than publish a generic search link.
- Run bounded, independently cached Tavily searches and provider verification
  in AsyncWorker children. Reuse existing Tavily/YouTube configuration and the
  Spotify collector. Revalidate channel policy, activation epoch and IRC
  delivery context; disabling/re-enabling cannot revive old output.
- Add a read-only offline/live acceptance tool and operator documentation.
  Add one isolated case with 27 grouped scenarios, including the native
  three-worker pipeline; retain all 1,156 earlier case files. Adapt two badge
  location checks to assert the exact shared badge bytes.


### MB928 — Check every step of user deletion (2026-10-23)

- Check begin_work, all four existing DELETE operations and commit in deluser.
  DBI failures with RaiseError disabled now stop the command and attempt
  rollback instead of committing partial deletion and reporting success.
- Roll back only a transaction started by this command; a failed begin must
  neither commit nor discard another caller's pending work. Preserve the
  original failure before rollback for the internal diagnostic.
- Keep SQL and binds, permissions, two-step confirmation, the inclusive
  30-second boundary and DBI 0E0 success unchanged. No schema change.
- Extend existing case 163 by four grouped native assertions: 24 actual DBI
  failures, 48 unchanged nominal traces and eight detected mutations.
  Retain its eight criteria and all 1,156 catalogue files.


### MB927 — Preserve ballots after poll expiry (2026-10-23)

- Apply the existing lazy-expiry rule to unvote before it removes a ballot.
  An expired but still-active poll can no longer change its final tally through
  withdrawal. Close it with the existing expiry message and preserve all votes.
- Share the original vote-expiry check in one private helper, retaining the
  strict time>deadline boundary, exact-deadline operations, explicit extension,
  scores, metrics and output-exception behavior. No public API or timer added.
- Add four grouped native assertions to existing case 218, retaining its six
  checks and all 1,156 files. Exercise 16 expired withdrawals and real closed
  results, compare 40 unchanged nominal traces and detect eight mutations.
  No SQL or schema change.


### MB926 — Claim pending reminders before delivery (2026-10-23)

- Guard the pre-send UPDATE with delivered=0 and require positive affected rows.
  DBI's true 0E0 result no longer authorizes sending a stale reminder. Finish
  the statement before skipping a lost claim; retain mark-before-send behavior.
- Preserve cancellations/deletions or delivery by another reader between SELECT
  and UPDATE. Skip the stale send and its daily/weekly recurrence. Keep existing
  selection limits, due filtering, output text, aliases and recurrence timing.
- Add four grouped native assertions to existing case 397, retaining all
  seventeen prior checks and 1,156 files. Exercise two real SQLite connections:
  18 stale snapshots, four cancelled recurrences, two competing-reader scenarios
  and 20 nominal controls. Detect eight mutations. No schema change.


### MB925 — Restore safe DB timer callbacks and clean partial startup (2026-10-23)

- Export the existing secure timer writer into Mediabot so both reloaded timers
  and authenticated addtimer callbacks resolve their method. Keep connection
  and CR/LF/NUL guards, stored commands, intervals and authorization unchanged.
- Track each fresh timer before loop add/start. On a partial setup exception,
  stop/detach the current attempt as well as earlier attempts, preserving the
  old live registry until every fresh timer has successfully started.
- Add five grouped native assertions to existing case 403, retaining its eleven
  checks and all 1,156 cases. Exercise 24 fault placements, four cleanup faults,
  two subsequent recoveries, 14 unchanged nominal traces and four actual
  Mediabot callback paths. Detect eight mutations. No schema or SQL change.



### MB924 — Exclude the previous author quote from the retry draw (2026-10-23)

- Replace four full-range random retries in quote-by-author with one draw over
  the other count-1 positions. Skip the original offset so repeated random values
  cannot exhaust retries and repeat the previous quote when an alternative exists.
- Preserve SQL text/bind order, prefix/contains matching and LIKE escaping,
  cache keys, UTF-8 output, one-quote repeats and the original-row fallback when
  the second read fails or the alternative disappears. Other quote paths stay.
- Add four grouped native DBI/SQLite assertions to existing case 255, retaining
  its six prior checks and all 1,156 cases. Exercise 56 alternative-rank cases,
  compare 20 unchanged nominal calls and six fallback scenarios, cover random
  extremes and detect eight mutations. No new module, fixture or schema change.



### MB923 — Count failed logins once per normalized identity (2026-10-23)

- Deduplicate the live IRC nickname and requested account after their existing
  lowercase normalization. Reuse that list for throttle checks and both failure
  branches so equal names no longer turn three failed attempts into a count of six.
- Preserve the five-failure/60-second limit, both distinct identity counters,
  account and nick rotation protection, successful-login resets and cleanup.
  Credentials still go through the real Auth verifier; SQL and session APIs stay.
- Add five grouped native DBI/SQLite assertions to existing case 165, retaining
  its six previous checks and all 1,156 case files. Compare 30 unaffected native
  observations, exercise exact window boundaries and real successful login,
  and detect eight mutations. No new module, shared fixture or schema change.



### MB922 — Follow the current connection owner for persistent bans (2026-10-23)

- Resolve ChannelBan's database handle through the bot's existing connection
  owner before each of its five SQL operations. Cached helpers now follow
  a replacement handle after reconnect instead of retaining the startup handle.
- Clear stale handles when the owner is unavailable, including an independently
  live fallback, and allow the same helper to recover on a later operation.
  Preserve the standalone dbh-only API, SQL/binds and existing error contracts.
- Extend existing case 69 with five grouped native assertions while retaining
  its 32 prior checks and all 1,156 case files. Compare ten unchanged native
  calls, exercise both reconnect paths and the real expiry pipeline after outage,
  and detect eight mutations. No new module, shared fixture or schema change.



### MB921 — Validate note deletion ordinals before numeric conversion (2026-10-23)

- Reject partial, fractional, scientific, Unicode-digit and reference indexes
  before selecting a personal note. Inputs such as `!notes del 2.5` and `2oops`
  can no longer delete the second note through Perl's numeric coercion.
- Preserve valid ASCII integers, leading zeros, plus signs, surrounding spaces
  and tabs, the historical missing-index default, displayed search ordinals
  and persistent note ids. Bound significant digits before arithmetic.
- Add four grouped native DBI/SQLite assertions to existing case 673, retaining
  its ten previous checks and all 1,156 case files. Compare 44 unchanged valid
  calls and a search/delete workflow; verify 60 refusals and detect seven
  deliberate mutations. No new module, shared fixture or database schema change.



### MB920 — Keep decoded Unicode words whole in games (2026-10-23)

- Extend the existing trivia and quotegame boundaries with Unicode letter,
  number and combining-mark properties. Reject answers embedded in decoded
  words and avoid masking an author's name inside such a word in quotegame.
  Keep the historical ASCII/high-byte ranges and IRC nickname characters.
- Preserve the byte-input path, punctuation rules, case handling, messages,
  timers, scores, SQL/binds and achievement hooks outside the corrected matches.
  Do not add decoding or canonical normalization to the game handlers.
- Add five grouped native criteria to existing case 658 (14/14), retaining the
  32 historical criteria across cases 559/658/660 with three wiring scans
  adapted to the extended classes. Exercise 162 native game/mask runs, compare
  90 unaffected runs and detect six deliberate mutations. No new module,
  shared fixture, numbered case or database schema change.



### MB919 — Honour karma write outcomes and brigade blocks (2026-10-23)

- Send karmawatch notifications after a successful KARMA write and statement
  release. Silence notifications on prepare/execute refusal and finish an
  existing statement on execute failure. Keep the pre-write cooldown and
  historical attempt metric placement; a later score-read failure does not
  suppress the notification of an already stored vote.
- Label the outer vote loop and target it from the anti-brigade branch. A sixth
  distinct voter is now actually blocked; a different target in the same
  message can still succeed. Preserve the five-voter/30-second threshold,
  warning suppression and expiry rules.
- Extend existing case 670 with nine grouped native assertions, retaining its
  seven prior checks and all 1,156 case files. Compare 96 nominal native votes
  and four unchanged guard scenarios; detect six deliberate mutations.
  No new module, shared fixture, SQL query/bind or database schema change.


### MB918 — Keep cached channel objects on the live database connection (2026-10-23)

- Retain an optional connection owner in Channel and pass it from the three
  existing object factories. Refresh the cached handle through ensure_connected
  before updates, user reads, identity lookup and channel creation. Clear it
  after a failed reconnect instead of retaining a known stale connection.
- Preserve dbh-only callers, SQL/binds, setter validation, row-count returns and
  failure defaults. Reuse the existing reconnect policy; add no timer or query
  retry. Keep the bot keepalive and DB implementation unchanged.
- Add nine native DBI/SQLite assertions to existing case 65, retaining its 36
  earlier checks. Exercise all three factory paths and compare 81 nominal or
  rejected-write vectors. Add no fixture or numbered case. No database schema,
  migration, private configuration, plugin, Partyline, radio or runner change.


### MB917 — Bind delayed Gemini replies to their delivery context (2026-10-22)

- Reuse CommandAsync's exact transport/channel-generation checks in the shared
  IRC::DeliveryContext module, retaining both existing CommandAsync entry points.
- Capture the context when Gemini starts and check it again when a result arrives,
  including failure/empty-answer messages. Revalidate the strict Gemini chanset.
- Add an optional per-batch predicate to PacedOutput, checked before each line
  in paced and immediate paths. Cancel only a rejected batch's remaining chunks,
  preserving successor batches and boundary delays. Unguarded callers keep their
  behavior; already accepted output and provider work are not recalled.
- Extend existing Gemini case 1029 with nine assertions covering 52 native
  lifecycle scenarios; retain its earlier 19. Let compact-runner case 891 accept
  a growing passing probe count. Compare 72 nominal pacing traces and 40 existing
  binding decisions. Add no fixture or numbered case. No database schema,
  private configuration, service, plugin, Partyline, radio or runner change.


### MB916 — Preserve UTF-8 track metadata from yt-dlp sidecars (2026-10-22)

- Read .info.json sidecars as bytes for the existing JSON::PP UTF-8 decoder.
  Avoid rejecting valid accents, Japanese text and emoji after a second decode.
  Preserve YouTube ID, artist and title through download completion while
  retaining the parser, artist fallback order, trimming and error returns.
- Add seven assertions to existing case 1053 using real files and the download
  completion path; preserve its 50 earlier assertions. Compare 81 previously
  working files, including ASCII-escaped Unicode, with identical values and
  UTF-8 flags. Add no fixture file or numbered case. Keep SQL schema/queries,
  MP3 files, sidecars, private configuration and services unchanged.


### MB915 — Survive a broken Liquidsoap connection (2026-10-22)

- Locally ignore SIGPIPE while sending a Liquidsoap command so a closed peer
  reaches the existing write-failure return, socket cleanup and diagnostic.
  Restore the caller's signal handler on return; add no retry or global policy.
- Add six assertions to existing case 582 using real loopback TCP sockets and
  DEFAULT, IGNORE and callback handlers. Preserve its 17 previous assertions.
  Compare 120 normal exchanges and exercise the cached-radio error path.
  Add no fixture or numbered case. Keep command framing, acknowledgements,
  read limits/timeouts, SQL schema, private configuration and services unchanged.


### MB914 — Keep malformed Icecast metadata out of public views (2026-10-22)

- Normalize optional display fields before interpreting them as titles, server
  metadata, dates or mount identities. Ignore JSON references while preserving
  valid scalars and raw snapshots, avoiding HASH/ARRAY text and phantom mounts.
- Reject references and non-finite conversions in numeric normalization; retain
  finite values and the existing decimal/comma/zero behavior without a new cap.
- Add eight assertions to existing case 1256. Compare 72 nominal snapshots
  through all six public views and use a real loopback HTTP recovery probe.
  Add no fixture or numbered case. Keep request count, source/mount selection,
  failures and sorting. No SQL/schema, plugin, private config, VERSION, service,
  Liquidsoap, Partyline, runner or audit change.


### MB913 — Bound heavy-command results before the worker pipe (2026-10-22)

- Check the serialized UTF-8 bytes of CommandAsync's oversized-result fallback.
  Keep at most ten real intents and shrink their ordered prefix until the JSON
  fits the unchanged 64 KiB limit. Avoid clipped JSON and false Database errors.
- Stop padding short fallback arrays with null entries, which could throw
  during parent replay when large worker logs triggered the fallback. Keep
  the existing truncation notice, log-dropping fallback and in-budget behavior.
- Reuse the MB840 fixture and add eight native fork/pipe/reap assertions to
  existing case 1226. Compare 43 nominal worker scenarios and a large Unicode
  probe. Add no fixture or numbered case. No SQL/schema, plugin, private config,
  VERSION, service, Partyline, runner or audit change.


### MB912 — Preserve Unicode in restart-persistent plugin settings (2026-10-22)

- Serialize the API v3 boot ledger as ASCII JSON with Unicode escapes, avoiding
  raw-file wide-character warnings, altered text/channel keys after restart and
  Latin-1 output that is not valid UTF-8 JSON. Keep the historical reader and
  schema 1, while applying the unchanged 1 MiB bound to actual serialized bytes.
- Keep ASCII-only files byte-identical and historical Latin-1 state readable.
  Retain grants, policies, activation, private atomic publication and rollback;
  do not migrate existing files or repair already altered values automatically.
- Extend existing boot case 1135 with eight assertions. Compare 72 native
  persistent load/cold restore cycles across all six bundled packages. Add no
  fixture or numbered case. No database schema, KV repository, plugin package,
  private configuration, VERSION, service, Partyline, runner or audit change.


### MB911 — Preserve successor commands during plugin teardown (2026-10-22)

- Retain the exact registry entry for each v3 command mount. Share one guarded
  cleanup helper between partial command rollback and plugin unload, including
  cleanup after a later resource-mount failure.
- Preserve newer canonical entries and alias owners, even under the same plugin
  label. Keep nominal removal, restoration into a vacant slot, exact historical
  fallback handlers and legacy descriptor behavior.
- Reuse the MB908 native fixture and add ten assertions to existing case 1072.
  Compare 24 nominal cycles across all six bundled v3 packages, with empty/full
  grants and enabled/disabled lifecycle. Add no fixture or numbered case.
  No schema, production SQL, plugin package, private configuration, VERSION,
  service, Partyline, runner or audit change.


### MB910 — Clean up partially started API v3 plugins (2026-10-22)

- Mark the start attempt before invoking the hook, so activation rollback tries
  stop even when start creates resources and then throws. Keep the existing
  job cleanup order and pass the same PluginContext to stop.
- Preserve the original activation error if cleanup throws, normal activation,
  false returns without exceptions and rollback behavior when no start hook
  was attempted. Keep the v1/v2 paths unchanged.
- Add nine behavior assertions to existing case 1068 with real native timers,
  listeners, registry and Scheduler, including retry, load+enable failure and
  cleanup exceptions. Retain every numbered case. No schema, production SQL,
  plugin package, private configuration, VERSION, service, Partyline, runner
  or audit change.


### MB909 — Bind API v3 service bridges to their registration (2026-10-22)

- Factor the eight RuntimeV3 service sinks through one registration-scoped
  factory, reusing MB908's exact-entry identity check. An unloaded context or
  one retained after failed mounting cannot borrow a same-name successor's
  HTTP, KV, quote, factoid or activity services, even with fewer grants.
- Keep the registration link weak and reject expired/unbound scopes with a
  constant diagnostic before delegation. Preserve current-instance disabled,
  observe/on/off behavior, service arguments, return values and data authority.
- Add 13 behavior assertions to existing case 1068 with real package loading,
  PluginContext and core-created invocations, plus controlled service backends.
  Compare 12 nominal vectors / 96 facade calls; retain all numbered cases.
  No schema, production SQL, plugin package, private configuration, VERSION,
  service, Partyline, manager, data-domain, runner or audit change.


### MB908 — Bind API v3 dispatch and output to the loaded instance (2026-10-22)

- Share one exact-entry ownership check across v3 command handlers, event
  listeners/dispatch, job callbacks and command/job output guards. Unload/reload
  under the same name cannot revive old callbacks or old output capabilities,
  including when the replacement has fewer grants.
- Recheck lifecycle ownership between job channels so a handler that disables
  or unloads its package cannot continue the old fan-out. Preserve current
  instance policies, quarantine, observe mode and legacy command fallbacks.
- Add 14 behavior assertions to existing case 1072 with a temporary witness
  package, real PluginManager, registry, EventBus, IO::Async loop and Scheduler.
  Compare 18 nominal vectors; keep all numbered cases. No manifest/API schema,
  database schema, production SQL, private configuration, VERSION, service,
  Partyline, plugin package, HTTP/data facade, runner or audit change.


### MB907 — Recover RSS output after timer failures and stale callbacks (2026-10-22)

- Give each unpaced RSS countdown an owned arm, revoke it before cancellation
  or cleanup, and make retained/cancelled/duplicate expiry callbacks harmless.
  Preserve successors installed during cleanup and release runtime references.
- Contain constructor/add/start failures, stop/remove partial timers and clear
  only the affected prepared queue/index before cleanup can reenter. Unsent
  articles remain unacknowledged for a later poll, without an immediate burst.
- Add 13 behavior assertions to existing case 904, including native spacing,
  injected failures, retained callbacks, mode changes and cleanup reentrancy.
  Compare 24 nominal output/ack/queue vectors. Preserve SQL/acknowledgement,
  quotas/rotation, paced delivery, formatter, fetchers and workers. No Partyline,
  schema, private configuration, VERSION, service, runner or audit change.


### MB906 — Share JSON decoding and restore AppleMusic Unicode details (2026-10-22)

- Add pure `Mediabot::JSON::decode_json_payload`, retaining UTF-8 bytes and encoding
  character input once. Move the existing Spotify MB905 conversion behind this
  helper without changing its parser or display behavior.
- Use the shared decoder for AppleMusic JSON-LD and iTunes lookup, recovering
  details lost when HTTP/browser text contains literal non-ASCII characters.
  Preserve invalid-JSON handling, formats/colors, cache, HTTP/browser limits,
  timeouts and worker lifecycle.
- Add 13 behavior assertions to existing case 855, including two native workers
  and cache reuse. Compare 39 shared-decoder and 27 nominal AppleMusic vectors;
  retain all 18 MB905 Spotify scenarios and all numbered cases. No Partyline,
  schema, production SQL, private configuration, VERSION, service, runner or
  audit change. Based on the MB905 validated payload state.


### MB905 — Preserve Unicode and scalar contracts in Spotify metadata (2026-10-22)

- Encode already-decoded character strings once before the three Spotify JSON
  readers, preserving raw UTF-8 bytes. Recover valid literal accents/emoji in
  oEmbed, NEXT_DATA and JSON-LD without changing invalid-JSON fallback handling.
- Reject reference-valued display fields, let a valid entity name replace an
  unusable title, and stop the legacy album regex borrowing a sibling name after
  structured album processing. Preserve the unparsed nested-album fallback.
- Add 18 behavior assertions to existing case 854 with controlled HTTP replies
  and five native AsyncWorker completions. Compare 51 nominal metadata/request
  vectors against the reference. Preserve formatter, badge, pending identity,
  HTTP order/limits and worker lifecycle. No Partyline, schema, production SQL,
  private configuration, VERSION, service, runner or audit change.


### MB904 — Add connection-scoped Partyline presence (2026-10-22)

- Add `.away [reason]` and `.back` in Partyline::Presence, imported by the stable
  facade. Keep reasons in the current authenticated connection only; disconnect
  cleanup removes them with the session. Announce changes once and retain chat
  access while away. Validate UTF-8, reject control characters and cap reasons
  at 160 encoded bytes before changing or announcing state.
- Extend `.whom` with all/away/here/telnet/dcc filters and show away reasons on
  matching rows. Preserve the default output when no session is away and keep
  unauthenticated connections out of every view.
- Add 27 behavior assertions to the existing Partyline unit case using the native
  fixture, including fragmented UTF-8 over real Telnet/DCC reads, wire output,
  connection isolation, cleanup, authentication and throttling. Keep the 1,156
  numbered cases, schema, production SQL, private configuration, VERSION, service,
  runtime-status payload, test runner and all 37 security invariants unchanged.


### MB903 — Add focused Partyline help and private history tools (2026-10-22)

- Add `.help <command>` and `.help search <text>` using the existing help text,
  with literal matching, a twelve-line search bound and the existing DCC alias.
  Remove duplicate help entries and correct the top/remind syntax and KV storage
  description without changing those command implementations.
- Extend `.history` with a recent-count selector, literal UTF-8-aware search and
  current-session clearing. Keep the existing ten-entry capacity and default
  output. History requests stay out of stored history and peer announcements;
  searches never replay commands. Reuse IRC::Text for safe comparison decoding.
- Add 26 behavior assertions to the existing unit case, reusing the native
  Partyline fixture for authentication, privacy, rate limits and Telnet/DCC
  routing. Keep every numbered case and all 37 security invariants. No schema,
  production SQL, private configuration, VERSION, service or runner change.


### MB902 — Decode Partyline Telnet framing once per wire byte (2026-10-22)

- Add a small stateful Partyline::Telnet input filter. Keep decoded partial lines
  separate from wire input, preserve escaped IAC data across reads and discard
  Telnet subnegotiation content and basic two-byte control sequences before line
  dispatch. Retain bounded state without storing subnegotiation payloads.
- Preserve the historical one-shot helper, method dispatch, DCC raw input, line
  budgets, ECHO policy, login/command routing and MB901 session lifecycle guards.
- Reuse the native Partyline fixture and add 24 assertions to the existing unit
  case, including fragmented input, native reads, byte limits and real login
  paths. Keep every numbered case and all 37 security invariants. No schema,
  SQL, private configuration, VERSION, service or test-runner change.


### MB901 — Keep closed Partyline sessions closed (2026-10-22)

- Stop Telnet/DCC buffered lines immediately after a command removes its session.
  Reject stale read, EOF and close callbacks unless the registered stream still
  belongs to that callback, protecting sessions that reuse a connection number.
- Remove authentication state immediately when per-session or per-address limits
  require disconnection, while retaining the queued refusal message. Preserve
  credentials, access levels, thresholds, command routing, input bounds and SQL.
- Add 32 native behavior assertions to the existing input/lifecycle case, including
  real stream reads, late callbacks, metrics, stream release and nominal login
  forms. Keep all numbered cases, 37 security invariants and startup checks.
  No schema, private configuration, VERSION, service or test-runner change.


### MB900 — Keep pipe EOF separate from asynchronous child collection (2026-10-22)

- Disable automatic EOF closure on the six IO::Async streams backed by Perl
  process pipes: country and definition lookups, YouTube search, DNS resolve,
  Partyline reverse DNS and Owner eval. Their existing asynchronous reapers
  retain ownership of child status; finalizers close the pipes after collection.
- Fix valid country/definition results being discarded, failed DNS children
  being mistaken for successful lookups, and event-loop stalls or lost YouTube
  completion when a child closes its output before exiting. Preserve existing
  deadlines, output bounds, TERM/KILL policy, caller interfaces and access gates.
- Add fourteen native assertions to six existing cases, using the real owners
  with controlled offline producers, heartbeat timers and collected-child checks.
  Keep the numbered case catalogue unchanged. No schema, SQL, private setting,
  VERSION, service, test runner or audit-tool change.


### MB899 — Give country lookups a dedicated external module (2026-10-22)

- Move whereis and its existing asynchronous process adapter into
  External::Country. Keep both Helpers entry points, default exports and all
  98 unrelated function bodies unchanged. WHOIS routing remains in place.
- Preserve IPv4/DNS resolution, hidden-host handling, verified HTTPS, fallback
  values, deadlines, pipe bounds, TERM/KILL cleanup and existing encoding rules.
  Retain late Helpers lookup, Socket and JSON hooks; make both APIs optional
  imports without loading bot/database state or making requests at module load.
- Follow the owner in five existing cases and the country.is TLS audit. Replace
  the copied async test implementation with real API calls and add six focused
  assertions for load orders, hooks and native timeout recovery. Keep all 37
  security invariants and the numbered case catalogue. No schema, SQL, private
  configuration, VERSION, service or test runner change.


### MB898 — Give remote version checks their own module (2026-10-22)

- Move remote VERSION source selection, HTTP fetching and the AsyncWorker
  adapter into Version::Remote. Keep seven Helpers entry points, its default
  exports and 93 other function bodies unchanged. Local identity/path ownership,
  command replies and update decisions retain their existing owners.
- Preserve the mutable historical URL list, late Helpers hooks, source overrides,
  HTTP/TLS policy, deadlines, version parsing, failure reasons, quiet child logger
  and callback-once behavior. Share the existing Version::Format and AsyncWorker
  implementations; loading the new module performs no network or database I/O.
- Follow implementation ownership in ten existing cases and add six behavior
  assertions to case 834, including three fresh-interpreter load orders. Keep the
  numbered case catalogue unchanged. No schema, private config or service change.


### MB897 — Give command throttling an IRC module (2026-10-21)

- Move the existing antiflood integer reader, command cooldown, channel command
  limit and nickname command limit into IRC::CommandThrottle. Keep all four
  Helpers entry points and the same parent-side bot state; resolve config and
  notification hooks at call time. Calculations can run without Helpers;
  actual notifications retain their existing runtime dependency.
- Preserve thresholds, news aliases, configuration precedence, historical
  channel/nickname keys, window boundaries, silence/mute expiry, metrics and
  notices. Keep all 96 other Helpers function bodies and default exports
  unchanged, including output AntiFlood and its CHANNEL_FLOOD query.
- Follow the owner in seven existing cases and add six runtime assertions to
  the existing nickname-throttle case, including fresh-interpreter clocks,
  shared state and hooks. Add no numbered case, schema, SQL, configuration,
  VERSION, runner, audit-tool or service change.

### MB896 — Give version grammar and ordering a dedicated owner (2026-10-21)

- Move five pure version functions from Helpers into Version::Format. Preserve
  all five historical entry points and resolve the legacy normalizer, parser
  and digit comparator at call time. The module can run without loading
  Helpers, HTTP or DBI; it has no file/network/database operations.
- Keep Mediabot's existing stable/development grammar, ordering, tuples,
  scalar/list returns and UTF-8 behavior. Leave local VERSION path resolution,
  caching, remote checks, worker policy and IRC replies in place. All 95 other
  Helpers function bodies and its default exports are unchanged.
- Extend the existing startup/version case by six assertions for cold loading
  and hooks, and move its ownership check to the new owner. Add no numbered
  case, schema, SQL, configuration, VERSION, runner, audit-tool or service change.

### MB895 — Separate channel-log reads from general helpers (2026-10-21)

- Move archive-name validation, scope-based source selection and streaming
  collection into ChannelLog::Reader. Keep the three Helpers entry points and
  their call-time overrides; existing history/activity consumers use the new
  owner through these compatibility wrappers.
- Allow the reader to load and run on caller-owned handles without loading
  Helpers, creating a connection or changing tables. Preserve live-first query
  order, binds, callbacks, empty-read success and archive failure/taint policy.
  Keep all 97 other Helpers function bodies and default exports unchanged.
- Extend the existing archive-completeness case by five assertions for cold
  loading and legacy hooks; keep the case count unchanged. This cumulative
  snapshot patch also includes the pending MB894 counter fix below. No schema,
  migration, configuration, VERSION, runner, audit-tool or service change.

### MB894 — Validate X engagement counters independently (2026-10-21)

- Apply the existing positive-integer check separately to likes and retweets
  before numeric comparison and formatting. A valid sibling no longer admits
  malformed scalar counters such as "999oops", which could produce numeric
  warnings or misleading "0 likes"/"0 RTs" in the delivered and cached message.
- Keep valid-counter formatting, the legacy formatter hook, JSON parsing,
  fetching/fallback policy, cache, presentation and all other helper bodies
  unchanged. Reuse the existing eligibility expression; add no numeric range
  restriction or new scalar format policy.
- Extend the existing fast-path case by six assertions covering three mixed
  valid/malformed responses and their cache replays. Add no numbered case,
  module, SQL schema, migration, configuration or service change.

### MB893 — Separate X/Twitter metadata from URL routing (2026-10-21)

- Move the six X/Twitter functions into External::XTwitter. Retain all six URL
  aliases and the four historical facade entries; keep the 17 URL optional
  exports and the 33 facade default exports unchanged.
- Preserve normalization, FxTwitter-first fetching, browser/URL fallback,
  parsing, counters, character limits, badge/reset and cache policy. Resolve
  legacy helper and decoder symbols at call time. Load Time::HiRes explicitly
  without importing time, retaining the whole-second cache clock.
- Keep all eight remaining URL function bodies identical; remove an obsolete
  Spotify ownership comment. URL drops from 827 to 489 lines. Retarget three
  existing ownership checks and extend the existing X cache case by five
  cold-load/runtime-hook assertions. Add no numbered case, SQL schema,
  migration, configuration or service change.

### MB892 — Separate Facebook metadata from URL routing (2026-10-21)

- Move the four Facebook functions into External::Facebook. Import their owner
  in External and retain the four historical URL aliases, the 17 URL optional
  exports and the 33 facade default exports.
- Preserve URL normalization, title/description parsing, character limits,
  badge/reset, cache policy, HTTP options and the distinct Reel/browser fallback
  paths. Resolve historical helper symbols at call time so runtime overrides
  remain effective. Keep all 14 remaining URL function bodies unchanged;
  URL drops from 1,099 to 827 lines.
- Retarget five existing ownership checks and extend the existing Facebook
  fallback case by five cold-load and runtime-hook assertions. Add no numbered
  case, SQL schema, migration, configuration or service change.

### MB891 — Give Instagram metadata its own module (2026-10-21)

- Move the seven Instagram helpers and handler from URL into External::Instagram.
  Import the canonical handler in External and retain all seven historical URL
  aliases, the 17 URL optional exports and the 33 facade default exports.
- Preserve parsing, rendering, byte budgets, badges, metadata cache, pending
  coalescing and AsyncWorker policies. Resolve legacy helper symbols at call
  time so existing overrides remain effective. Keep all 18 remaining URL
  function bodies unchanged; URL drops from 1,457 to 1,099 lines.
- Retarget four existing ownership checks and extend the existing Instagram
  case by seven cold-load and runtime-hook assertions. Add no numbered case,
  SQL schema, migration, configuration or service change.

### MB890 — Enforce Chromium retained-output byte bounds (2026-10-21)

- Share bounded raw-chunk retention between Chromium stdout and stderr. A
  read crossing max_stdout/max_stderr now appends only the remaining bytes;
  surplus data is still drained so the subprocess can complete normally.
- Preserve defaults, option normalization, process/timeout handling, diagnostics,
  prefix-return policy and the existing raw-buffer fallback when a retained
  prefix ends inside UTF-8. Keep zero/negative-cap behaviour unchanged.
- Extend the existing native Chromium case by four assertions and force its
  fixture conditions into scalar context so an empty grep result cannot hide
  a failure. Add no numbered case, SQL schema, migration or configuration change.

### MB889 — Isolate the Chromium subprocess wrapper (2026-10-21)

- Move DOM fetching, bounded child reaping and wait-status decoding from URL
  into External::Chromium. Import the owner in the External facade and retain
  all historical URL aliases, exports and provider call sites.
- Preserve the process algorithms, argv, defaults, profiles, pipe handling,
  timeouts, diagnostics and decoding. Resolve the two fixed paths through
  private functions so native tests use isolated executables and profiles.
  Keep all 25 remaining URL function bodies unchanged.
- Retarget existing ownership checks and extend the existing Chromium case
  with cold loads and native subprocess success/failure coverage. Exercise the
  canonical reaping helpers instead of a test-local copy. Add no numbered case,
  configuration, SQL schema, migration or service change.

### MB888 — Separate external data sources from UserCommands (2026-10-21)

- Move Wiktionary entry selection and synchronous lookup into
  External::Wiktionary, and Open Trivia DB parsing and synchronous fetch/retry
  into External::OpenTriviaDB. Import the same four historical helper names in
  UserCommands; retain its default command exports.
- Preserve the four function bodies exactly. Keep asynchronous adapters,
  runtime hook lookup, game state, IRC replies, SQL, deadlines and distinct
  provider policies unchanged. UserCommands drops from 8,462 to 7,876 lines.
- Retarget six existing ownership checks and extend two existing cases by eight
  import/legacy-hook assertions. Add no numbered case. No SQL schema, migration,
  configuration or service change.

### MB887 — Validate Apple Music metadata before display (2026-10-21)

- Reject reference-valued or blank lookup titles so the existing page fallback
  can recover. Omit malformed optional lookup, JSON-LD and worker leaves while
  keeping usable titles, valid mixed artist entries and track-array counts.
- Reject non-finite or non-numeric duration components before formatting. Huge
  or malformed optional durations no longer produce Inf/NaN text or warnings.
- Validate worker results independently without changing the received data;
  release pending state and leave the AppleMusic cache empty when no usable title exists.
  Preserve badge colors/encoding, valid formatting, cache keys/TTL and workers.
- Extend the existing Apple Music case by 14 focused assertions; add no numbered
  case file. No SQL schema, migration, configuration or service change.

### MB886 — Give Apple Music its own module and full badge (2026-10-21)

- Display `[AppleMusic]` in place of `[⌘Music]`, preserving white on grey,
  black-backed brackets, IRC reset bytes and the prior character representation.
- Move the seven Apple Music functions from URL.pm to External::AppleMusic.
  Import the handler directly in External; retain historical URL entry points
  and dynamic shared HTML/browser hooks without circular imports.
- Keep lookup, HTML/Chromium fallback, asynchronous workers, cache keys/TTL,
  pending requests, rich details and truncation unchanged. Extend the existing
  Apple Music case by nine checks and retarget badge ownership checks; no new
  case file, SQL schema, migration or configuration change.

### MB885 — Bound shared IRC wrapping work (2026-10-21)

- Share the next-chunk decision between full wrapping and prefix-only callers.
  Inspect a budget-sized window instead of splitting and encoding the whole
  remaining message for every chunk; stop prefix-only work after the first cut.
- Preserve word boundaries, whitespace cleanup, byte/character representation,
  normalization order, defaults, scalar returns and legacy truncation policies.
  Keep senders, pacing, filters and caller hooks unchanged.
- Extend the existing text-budget case with nine focused representation,
  boundary and deterministic work checks. Add no numbered test file. No SQL
  schema, migration, configuration or service change.

### MB884 — Prune low-value tests and remove fixture idle waits (2026-10-21)

- Retire 38 reviewed prose/layout, copied-algorithm and superseded source-shape
  cases. Consolidate six actual log/history sanitation assertions into the
  existing sender test; add no new case file. Keep all remaining cases in the
  default full run and preserve critical behavioral/security regressions.
- Speed up real HTTP fixture shutdown and complete the radio loopback protocol
  instead of waiting for unrelated observation timeouts. Keep real TCP/HTTP,
  SQLite, request deadlines and all Python test methods.
- Update fast-lane/preflight references to retired cases, retain required
  sentinels and deletion confirmation, and document coverage decisions and
  future test-growth policy. No application module or SQL schema change.

### MB883 — Preserve order across short and unpaced IRC replies (2026-10-21)

- Keep later single-chunk and zero-delay PRIVMSG batches behind older queued
  output for the same target. Previously those immediate branches could
  overtake an active reply. Preserve independent targets and idle immediacy.
- Let short or zero-delay requests also resume pending work after a failed
  arm, retaining the older chunks and waiting batches ahead of new output.
  Reuse the active timer owner instead of arming a competing countdown.
- Add deterministic ordering/recovery and real IO::Async delivery regressions.
  Preserve queue keys, batch delays, send policies, encoding, return counts,
  worker hooks and existing tests. No SQL schema, migration or configuration change.

### MB882 — Harden the shared IRC timer lifecycle (2026-10-21)

- Add IRC::Timer::countdown for single-use notifier ownership: release expired
  or partially installed timers, break callback reference cycles, prevent stale
  expiry replay, and preserve original setup and callback exceptions.
- Adopt it in paced PRIVMSG, queued NOTICE and AntiFlood output. Recover arm
  flags after setup failure, retain unsent paced chunks for a later batch,
  release failed NOTICE slots, and rearm remaining AntiFlood work after a send
  exception without replaying an uncertain attempted send.
- Preserve normal delays, queue keys, caps, message order, filters, wire bytes,
  return conventions and dynamic Helpers/worker hooks. Add deterministic
  failure/recovery and actual IO::Async lifecycle regressions; keep all existing
  test cases. No SQL schema, migration, configuration or service change.

### MB881 — Complete the shared IRC output boundary (2026-10-21)

- Add IRC::Output as the reusable PRIVMSG/ACTION/NOTICE facade. Keep public
  calls routed through Helpers so existing worker capture and overrides
  remain effective. PacedOutput adopts the same facade.
- Move the three existing send bodies into internal IRC::Sender and the
  bounded AntiFlood queue into IRC::DeferredOutput. Preserve sender-specific
  return values, filters, metrics, logs, history, wire bytes, queue state and
  dynamic legacy callbacks rather than merging their policies.
- Follow the new sanitizer owner chain in the security audit. Retarget
  historical source tests and add actual-output, deferred-drain, worker
  capture and audit-mutation regressions. No SQL schema, migration,
  configuration or service change.

### MB880 — Reusable IRC modules with compatible boundaries (2026-10-21)

- Extract Target, CaseMapping, Text, Presentation and PacedOutput under
  Mediabot::IRC. Share existing target classification, selected network
  folding, UTF-8 decoding, diagnostic masking, compact Markdown rendering
  and the two established output pacing policies.
- Keep Helpers and AI/Claude entry points, exports, renderer symbols and
  queue state compatible. Every paced send still passes through Helpers,
  including worker output collection; preserve per-caller input guards,
  ASCII before ISUPPORT, timers, budgets, styles and fallback behavior.
- Retarget historical source checks and add isolated-load, boundary,
  deterministic pacing and worker-facade regressions. Preserve actual send,
  AntiFlood, NoColors, badword and log/history policies. No SQL schema,
  migration, configuration or service change.

### MB879 — Share compatible IRC text budget primitives (2026-10-21)

- Make IRC::TextBudget independent of Helpers. Move the existing outbound
  sanitizer, word splitter and legacy UTF-8 truncator there, retaining the
  Helpers entry points and all caller-specific budget and suffix conventions.
- Share explicit UTF-8 character accounting across compatible output paths;
  retain separate wire-buffer accounting for already encoded text. Route AI
  wrapping to the shared owner without changing rendering or line limits.
- Preserve horoscope graphemes, news truncation, plugin/RSS/VDM rejection
  rules, and the existing DTC/Radio/encode_utf8 paths. Add cold-load, boundary
  and consumer regressions. No SQL schema, migration or configuration change.

### MB878 — Extract TMDB and share IRC text budgets (2026-10-21)

- Move TMDB query repair, catalogue search and rendering out of Claude.pm
  into a dedicated module. Share the existing wire-byte and prefix helpers
  through IRC::TextBudget, preserving all original function bodies.
- Import TMDB directly in the External facade and retain the existing facade
  exports, Claude optional imports and fully qualified legacy calls through
  aliases to the same implementations. Preserve the MB877 response contracts.
- Retarget source checks and the authenticated TLS audit to their owners;
  require coverage of both Claude and TMDB. Add isolated-load, compatibility
  and audit-mutation regressions. No SQL schema, migration, private
  configuration or service change.

### MB877 — TMDB optional metadata and UTF-8 reply limits (2026-10-21)

- Guard optional synopsis/date leaves and require a finite numeric scalar
  before rating formatting. Preserve usable metadata and existing fallback
  text; malformed values no longer display references or fabricated ratings.
- Measure the complete TMDB reply in UTF-8 wire bytes, reserve its truncation
  suffix and reuse the existing byte-safe prefix helper with bounded input.
  Keep configuration limits, word cleanup and healthy ASCII formatting.
- Add offline regressions through the real command and update the historical
  truncation check to measure bytes. Preserve result order, title fallback,
  HTTP/TLS settings and routing. No SQL schema, migration, private configuration
  or service change.

### MB876 — Separate YouTube, weather and Fortnite modules (2026-10-21)

- Move weather and Fortnite implementations out of YouTube.pm into dedicated
  modules. Extract their byte-safe URL encoder to URLCodec for shared use
  with video search. Preserve the original function bodies and behavior.
- Import each feature from its owner in the External facade. Keep existing
  facade exports, YouTube optional imports and fully qualified legacy calls
  through aliases to the same implementations. Remove unrelated headings
  and unused dependencies from YouTube.pm.
- Retarget historical source checks to the implementation owners and add
  cold-load, import-order and runtime entry-point compatibility coverage.
  Preserve cache state, access checks, HTTP/TLS settings, parsing and output.
  No SQL schema, migration, private configuration or service change.

### MB875 — Fortnite response status and scalar display fields (2026-10-21)

- Validate a declared API status before numeric comparison. Reject malformed
  values without warnings or numeric-prefix success; preserve integer/string
  success, supported absent status and ordinary API failures. Use the existing
  generic API error for reference-valued error fields.
- Require scalar account/statistic display leaves. Use the existing nickname
  or zero defaults for containers and JSON booleans while keeping other stats,
  valid scalar values, missing/null behavior and existing float rounding.
- Exercise the real built-in command and account lookups with offline HTTP
  and an isolated SQLite fixture. Preserve access checks, mode preference,
  reply destination, request count, HTTP timeout and TLS. No SQL schema,
  migration, private configuration or service change.

### MB874 — Horoscope sign validation and efficient Unicode fitting (2026-10-21)

- Reject a declared horoscope sign that is an object, array or JSON boolean,
  instead of skipping the identity check and publishing that forecast. Keep
  existing optional/null sign compatibility, sign aliases, mirror recovery
  and deterministic local fallback; avoid stringifying malformed containers.
- Fit overlong forecasts by accumulating a prefix of whole Unicode graphemes
  within the existing UTF-8 budget. Avoid repeatedly joining and encoding a
  shrinking whole forecast; preserve word/punctuation trimming and ellipsis.
- Add offline response/formatting regressions and native worker delivery for
  horoscope/horo, including mirror and local fallback. Keep HTTP/TLS settings,
  translation policy, two-line output and byte limits. No SQL schema,
  migration, private configuration or service change.

### MB873 — Exact DansTonChat search links in result order (2026-10-21)

- Extract DTC search IDs from actual anchor targets, admitting complete
  supported quote URLs and one decoded target of supported DuckDuckGo links.
  Ignore foreign/nested URL matches, malformed or ambiguous targets, non-link
  text and IDs outside the existing canonical fetch contract.
- Preserve document order across direct and wrapped results, deduplicate
  before applying the existing result bounds, and continue the existing
  search fallback plan when a page has no usable quote target.
- Add offline parser, source fallback and native worker delivery regressions
  through both public aliases. Keep detail identity checks, HTML size limits,
  HTTP budgets, formatting and runtime ownership. No SQL schema, migration,
  private configuration or service change.

### MB872 — Weather location spelling and bounded cache growth (2026-10-21)

- Preserve spaces inside weather location names instead of replacing them
  with commas. Send compound names through the existing byte-safe URL encoder;
  retain the City CC shortcut, explicit comma qualifiers and coordinates.
- Enforce the existing 200-entry weather cache bound even when all entries
  are recent. Purge expired data first, then evict the oldest excess entries
  with deterministic ties while retaining the newly fetched response.
- Keep three-minute freshness, fifteen-minute outage fallback, original
  timestamps after failed refreshes, verified TLS, HTTP timeouts and chanset
  checks. Add offline runtime location/cache regressions. No SQL schema,
  migration, private configuration or service change.

### MB871 — Case-preserving Facebook and X metadata caches (2026-10-21)

- Preserve resource path, query and fragment case in the dedicated Facebook
  and X/Twitter metadata caches, using the existing URL identity shared by
  admission and Instagram. Case-distinct links no longer replay another
  resource's title after passing the channel admission gate.
- Keep scheme/host case folding, Facebook URL normalization, ten-minute
  metadata expiry, five-minute channel repeat suppression, current caller and
  destination, and the existing HTTP/API/Chromium fallback paths.
- Add offline runtime regressions through the real URL dispatcher and handlers,
  including expiry, fallback messages and disabled-feature admission. No SQL
  schema, migration, private configuration or service change.

### MB870 — Usable AI replies and complete fallback deadlines (2026-10-21)

- Reject reference-valued Anthropic text and OpenAI chat content, malformed
  OpenAI diagnostic fields and reference-valued citation titles. Preserve
  usable text blocks, valid source URLs and normal diagnostic formatting.
- Require a nonblank scalar answer at the common client boundary. Treat an
  invalid successful body as a parse error; retain strict explicit-provider
  routing and permit the existing authorized auto-provider fallback.
- Size the async worker watchdog for all planned sequential HTTP attempt
  budgets plus the existing three-second margin. Count Gemini's internal
  retry once because it already shares an attempt deadline. Keep individual
  HTTP timeouts, TLS, routing, quota handling and callback ownership unchanged.
- Add offline response-shape and async fallback-budget regressions. No SQL
  schema, migration, private configuration or service change.

### MB869 — Faster full-suite setup and test fixture teardown (2026-10-21)

- Classify source capabilities only when class/fast/catalogue options need
  them, and apply the filename filter before classification. Keep the complete
  default catalogue, lexical execution order and per-case isolation inspection.
- Keep mandatory fast-lane sentinel validation against the entire discovered
  catalogue, even when a filter selects a single file. Do not persist results
  or classification metadata between invocations.
- Replace spinner delays in the two already mocked CPAN installer fixtures
  with a local no-op sleep command; preserve the real helper PID wait and exit
  checks. Reduce the test-only HTTP server idle shutdown poll while keeping
  actual HTTP/TLS exchanges and request deadlines unchanged.
- Add executable launcher regressions for coverage, filtered metadata reads,
  capability selection, sentinels, changed sources and failure verdicts.
  No application runtime, SQL/schema or production timeout changes.

### MB868 — Relative HTTP redirects and current RSS validators (2026-10-21)

- Resolve plugin HTTPS redirects with URI path/query semantics, including
  `./`, `../` and query-only URLs without an explicit root path. Preserve
  resource case, encoded path segments, per-hop DNS checks, peer pinning,
  HTTPS-only admission and the existing redirect budget.
- Replace RSS ETag and Last-Modified fields after a new accepted body, clearing
  validators absent from that response. Preserve missing fields on a 304
  revalidation and keep the previous validators after a failed poll.
- Add offline redirect/cache and real in-memory SQL/wire-cycle regressions.
  Update the legacy polling source assertion to reflect the split lifecycle.
  No database schema, migration, private configuration or service change.

### MB867 — YouTube response validation and IPv6 transport recovery (2026-10-21)

- Require an object at the public YouTube metadata JSON root, extending the
  existing MB866 radio-reader guard to public link previews.
- Reject malformed search entries and video IDs before metadata lookup; keep
  distinct videos in search order and enforce the configured 1–5 result bound
  on the actual response and its cached batch. Contain malformed metadata
  containers and prevent reference-valued titles from leaking into replies.
- Restore IPv6-only requests and IPv4-to-IPv6 transport fallback in RSS and
  plugin HTTP. Parenthesize independent address filters so the IPv4 filter
  cannot consume the IPv6 list. Preserve validated peer pinning, TLS checks,
  IPv4 preference, transport-only retry and the RSS four-attempt budget.
- Add offline runtime regressions. No SQL/schema, private configuration,
  persistent state format or service deployment change.

### MB866 — YouTube metadata JSON root guard (2026-10-20)

- Require a JSON object before accessing getYoutubeDetails metadata fields.
  Arrays and boolean roots now return unavailable metadata instead of raising
  a hash-reference exception. Preserve valid duration/title formatting.
- Add offline regressions for non-object roots, malformed JSON and a normal
  metadata response. No SQL/schema or private configuration change.


### MB865 — Independent Spotify pending resources (2026-10-20)

- Preserve resource ID case in Spotify pending ownership. Two case-distinct
  links no longer coalesce into one worker and silently lose the second reply,
  including after the shared MB864 URL admission gate accepts both links.
- Fold only the supported URL's scheme/host for pending identity. Keep existing
  tracking-query removal, path/locale spelling, normal duplicate coalescing,
  independent completion/failure cleanup and current caller/channel delivery.
- Cover all six supported resource types, out-of-order completion, retry/setup
  failure and actual URL routing, lightweight metadata parsing and worker pipes.
  No SQL/schema, private configuration, persistent format or service deployment
  change; retain MB849–MB864 safeguards.

### MB864 — Case-sensitive URL admission and Instagram caching (2026-10-20)

- Preserve resource case in URL anti-repeat identity: two YouTube IDs, paths
  or query values that differ by case no longer suppress each other's first
  display. Scheme/host-only case variations still share the same channel gate.
- Apply the same identity to Instagram metadata and pending requests. Distinct
  post IDs no longer replay another post's cached title or coalesce into its
  worker. Keep current caller/channel decoration, expiry and duplicate coalescing.
- Retain original HTTP URLs, escaping, userinfo and IPv6 scope spelling, existing
  channel case folding, TTLs, permission order and private-host admission guards.
  Cover actual title/metadata readers and native Instagram fork/pipe completion.
  No SQL/schema, private configuration, persistent format or service deployment
  change; retain MB849–MB863 safeguards.

### MB863 — Exact YouTube video selection (2026-10-20)

- Select the complete video ID from the outer supported URL. A fragment or
  nested query URL can no longer replace the watch query's actual selector;
  overlong IDs and paths merely beginning with watch are no longer truncated
  or treated as another video's metadata request.
- Share the selector across URL routing, public video details and radio
  metadata. Refuse duplicate watch selectors and unsupported identities before
  reading the video cache or requesting metadata. Keep supported watch, Shorts,
  live, embed and short-link forms, query/fragment suffixes and ID case.
- Exercise actual public/radio metadata, cache separation and reuse, oEmbed
  fallback, channel admission, anti-repeat and native worker completion.
  No SQL/schema, private configuration, provider policy or service deployment
  change; retain MB849–MB862 safeguards.
### MB862 — Full DTC links after byte truncation (2026-10-20)

- Add the canonical full-quote link when an individual DTC dialogue exceeds
  the IRC byte budget, even when the quote contains ten or fewer source lines.
  Manual `dtc`/`bashfr` and automatic Spark announcements share the correction.
- Keep the ten-message quote cap, 430-byte formatted line limit, colors and
  complete short quotes. If a full batch needs a link, retain eight dialogues,
  the omission marker and the link. Unknown quote IDs never invent a URL.
- Clip UTF-8 in one encoded prefix, preserving whole characters without
  repeatedly encoding a shrinking long reply. Cover real command worker
  delivery, transport refusal, cooldown and channel revocation.
  No SQL/schema, private configuration, persistent format or service deployment
  change; retain MB849–MB861 safeguards.

### MB861 — Caller-specific plugin HTTP cache policy (2026-10-20)

- Include normalized cache TTL in plugin HTTP cache identity. A zero-TTL request
  no longer reads a response retained for a different invocation or channel;
  shorter/longer TTL policies keep independently dated entries.
- Treat zero TTL as no cache read or write, preserving other live cache policies.
  Equivalent explicit/default TTLs still share an entry. Keep URL/Accept/body-limit
  and plugin isolation, the cache capacity bound, circuit and concurrency controls.
- Exercise policy changes on the real short-content runtime, actual worker
  completion, expiry, eviction, metrics, observe/off and disable behavior.
  No SQL/schema, private configuration, persistent format or service deployment
  change; retain MB849–MB860 safeguards.

### MB860 — Calendar timer failure and lifecycle recovery (2026-10-20)

- Contain countdown constructor failures during calendar rearm. A completed
  occurrence no longer leaves an uncaught timer callback exception and a task
  marked started with no next timer; the registration can be explicitly retried.
- Keep provisional timers weakly referenced by their callbacks from construction
  through add/start failure. Clean only the exact failed occurrence, preserving
  same-object restarts and distinct same-name replacements at native boundaries.
- Revoke expired timer ownership before native removal and recheck the task
  lifecycle before invoking its callback or changing tick statistics. Cleanup
  cannot erase a restarted task's timer or run its superseded occurrence.
- Exercise native failures, actual expiry/retry, replacements and retained
  callback lifetime. Preserve schedule resolution, periodic tasks and existing
  callback error isolation. No SQL/schema, private configuration, persistent
  format or service deployment change; retain MB849–MB859 safeguards.

### MB859 — Calculator literal conversion consistency (2026-10-20)

- Restrict decimal/scientific literal digits to the ASCII alphabet accepted by
  Perl numeric conversion. Unicode decimal digits no longer become zero or a
  numeric prefix while producing an apparently successful arithmetic result.
- Refuse the whole unsupported expression through the existing private syntax
  error route, preserving prior calculation history and avoiding success audit
  entries. Ordinary ASCII literals, hexadecimal input, precedence, supported
  functions, whitespace and historical formatting retain their behavior.
- Exercise five Unicode digit families in integer, fraction and exponent
  positions, plus actual public/private Context delivery and history handling.
  No SQL/schema, private configuration, persistent format, permission or service
  deployment change; retain MB849–MB858 safeguards.

### MB858 — News delivery timer ownership and recovery (2026-10-20)

- Consume each paced news timer once. Retained old callbacks cannot replace a
  successor timer, orphan countdowns or hold completed/aborted queue state alive.
- Revoke and detach a cleared queue before timer cleanup. A new queue created
  during cleanup survives, including outer connection-change enqueue; add/start failures stop and remove partial timers,
  discard abandoned output and leave later news requests usable.
- Serialize reentrant enqueue during a delivery so the new batch keeps FIFO
  order and the shared interval rather than bypassing pacing. Preserve normal
  delivery helpers, bounds, expiry and final connection/channel checks.
- Exercise stale callbacks with fake and real IO::Async timers, failed setup,
  cleanup replacement and nested enqueue. No SQL/schema, private configuration,
  persistent format or service deployment change; retain MB849–MB857 safeguards.

### MB857 — Event listener revocation during dispatch (2026-10-20)

- Honor exact listener removal and event/global clearing before each pending
  callback, including callbacks retained by an outer or nested dispatch snapshot.
  A replaced ScriptDryRun observer no longer receives the in-progress command
  after PluginManager has unregistered it.
- Preserve snapshot timing for new subscriptions, same-name replacements,
  one-shot claiming, priorities, clear scope and callback failure isolation.
  Execution counts and reports exclude callbacks revoked before invocation.
- Exercise both dispatch methods, nested events and real PluginManager/plugin
  replacement. No SQL/schema, private configuration, persistent format or
  service deployment change; retain MB849–MB856 safeguards.

### MB856 — Inch arguments and finite unit conversions (2026-10-20)

- Preserve `in` as the inch unit in either unit position. Remove an optional
  `to`/`in` separator only between source and destination, keeping ordinary
  inch requests and existing context-based public/private delivery usable.
- Refuse overflowing inputs/results instead of reporting a successful `Inf`
  conversion. Form unit ratios before scaling and multiply temperature factors
  as ratios so representable large/small results avoid unnecessary intermediate
  overflow/underflow. Retain aliases, unit families and established formatting.
- Exercise module arithmetic, malformed input, all families and the actual
  command handler/Context routes. Failed conversions remain caller-only notices
  without successful-conversion logs. No SQL/schema, private configuration,
  stored format or service deployment change; retain MB849–MB855 safeguards.

### MB855 — Coherent Icecast status snapshots (2026-10-20)

- Fetch Icecast once per primary-mount status or summary. Derive server,
  listener, selected-mount and detailed-mount views from the same response
  instead of mixing three or four observations during a station transition.
- Keep each later call fresh without introducing a cache. Preserve existing
  result shapes/raw fields, Unicode metadata, sorting, mount fallback and
  explicit HTTP/JSON/no-mount failures with recovery on the next valid response.
- Exercise changing responses and an actual local HTTP endpoint, including
  aggregate consistency, all standalone views and error/recovery. Retain HTTP
  policy, timeouts, commands, playback and MB849–MB854 safeguards. No SQL/schema,
  private configuration, persistent format or service deployment change.

### MB854 — Log rotation failure continuity (2026-10-19)

- Check every archive/base rename and stop the rotation on its first failure.
  A blocked older archive can no longer be overwritten by promoting the base
  file after its own move failed.
- Contain automatic rotation/reopen failures in log(): still attempt the current
  record through the active descriptor and dispatch console hooks. Emit one
  fixed diagnostic per failed streak, without paths or message content; reset
  suppression after a successful rotation. Explicit reopen errors remain explicit.
- Exercise real filesystem collisions, Unicode records, archive preservation,
  retry/recovery, console delivery, debug filtering and failure diagnostics under
  Perl 5.38/5.40. Preserve normal rotation order and size-check throttle.
  No SQL/schema, private configuration, persistent format or service deployment
  change is required.

### MB853 — Periodic scheduler registration and restart recovery (2026-10-19)

- Roll back a failed periodic timer constructor/add as one registration: remove
  only its original task, stop/remove its provisional notifier and retain the
  original error. A same-name replacement registered during loop reentry stays
  intact and runnable.
- Stop a partially armed periodic timer after start throws, while retaining its
  stopped registration for an explicit retry. Keep successful task execution,
  metadata, first interval, calendar ownership and lifecycle guards unchanged.
- Exercise real IO::Async periodic timers, transient failures, same-name reentry
  and actual first ticks after recovery under Perl 5.38/5.40. Quiet the intentional
  one-use symbol warning in the MB852 test fixture. No SQL/schema, private
  configuration, persistent format, new schedule or web deployment change.

### MB852 — Shared worker timer failure recovery (2026-10-19)

- Roll back partially registered AsyncWorker timers when add/start throws.
  Revoke the failed callback before stopping/removing its timer so retained
  notifiers cannot call consumers or keep their request context alive.
- If the KILL grace timer cannot arm, escalate the owned child immediately.
  If the finalization backstop cannot arm, escalate before cleanup and finish
  without another timer. Preserve timeout/cancellation result precedence and
  leave reaping with the existing process watcher; never signal a reaped child.
- Exercise native IO::Async timers plus real fork/pipe/watch completion under
  injected registration/start failures, subsequent worker recovery and withheld
  pipe EOF. Normal deadlines, grace periods, protocol/output limits and accepted
  source/runtime safeguards remain. No SQL/schema, private setting, persistent
  format, command or service deployment change is required.

### MB851 — Unicode Hailo brain and nick identities (2026-10-19)

- Accept wide Unicode network/channel names when selecting a per-channel Hailo
  brain. Preserve every previously hashable identity and its exact existing
  filename, including Latin-1 and already encoded byte strings.
- Hash wide nick/channel identities into the existing bounded neutral nickname
  buckets without aborting normalization or rehydration. Keep all previously
  learned byte-sized mappings and existing fold rules.
- Exercise legacy path continuity through save/eviction/reopening, private file
  permissions, neutral learning text, exact nick restoration and command guards.
  Adapt the source security check to the explicit byte preparation and verify
  that missing network/channel/digest/privacy boundaries still fail the audit.
  No brain rewrite/reset, SQL/schema, migration, private setting or service
  deployment change is required. Retain MB849 display and MB850 safeguards.

### MB850 — Unicode RSS identity and plugin failure diagnostics (2026-10-19)

- Hash RSS IDs, GUIDs, URLs and fallback title/date identities without wide-
  character exceptions. Preserve every previously hashable byte-sized key,
  including Latin-1 and already encoded strings, so announced history is not
  reset and existing articles are not treated as new after the update.
- Make bounded API v3 exception fingerprints accept Unicode without losing
  failure counts/history. Keep existing byte-sized fingerprints, per-instance
  salt, detached reports, bounded rings and raw-exception redaction.
- Exercise actual RSS/Atom entity parsing and poller dedup/baseline behavior,
  plus command, event, job and HTTP-callback failure reporting through the real
  plugin manager. Preserve accepted DTC display and runtime safeguards.
  No SQL/schema, migration, private configuration or stored-format change.

### MB849 — Readable automatic and manual DTC quotes (2026-10-19)

- Remove Spark's separate three-line DTC restriction, which reserved two lines
  for an ellipsis and link and left only one dialogue line. Reuse the manual
  formatter's ten-line budget: quotes up to ten lines appear in full; longer
  quotes show eight dialogue lines, `...`, then their canonical source URL.
- Keep the visible automatic command, random/numbered/search manual requests,
  `!bashfr` alias, IRC formatting/byte limits, ordinary AntiFlood transport,
  source permissions, shared pacing, forty-minute cooldown and anti-repeat.
- Exercise automatic boundaries and actual manual dispatch/fork/pipe/replay
  for both aliases and all three request forms. No configuration, SQL/schema,
  provider, persistent format or service deployment change is required.

### MB848 — VDM request completion and launch recovery (2026-10-19)

- Detach completed VDM worker handles and waiters before notifying consumers.
  Retained callbacks no longer retain former request contexts or form a cycle
  through completed workers. Only the exact still-active source job may adopt
  the handle returned by a launcher, including inline completion/reentry.
- Contain VDM fetch-launch exceptions in both manual and Spark paths. Release
  failed channel reservations, invalidate late callbacks and permit the next
  request. An inline terminal result followed by launch refusal/exception cannot
  add a contradictory manual failure notice or affect a successor request.
- Preserve same-source coalescing, separate numbered articles/feed, four-worker
  and waiter bounds, cancellation, anti-repeat and final VDM/Spark/connection/
  membership/activity checks. Exercise actual fork/pipe transport and coalesced
  Spark delivery with per-channel revocation. No SQL/schema, private setting,
  persistent format, external API call or web deployment is involved.

### MB847 — Finite metrics and faithful radio UTF-8 (2026-10-19)

- Preserve the UTF-8 bytes already produced by the radio JSON encoder when
  building HTTP responses. International titles, artist names and nested
  metadata arrive unchanged; text/Prometheus bodies still encode characters
  once and Content-Length remains the exact transmitted byte length.
- Reject nonnumeric, reference and non-finite metric samples, including
  scientific values that overflow during numeric conversion. Refuse scalar
  set/add/inc on histograms, and reject overflowing sums before changing
  counters or histogram buckets/counts. Retain the previous valid measurement.
- Keep finite scientific durations, negative gauges/generic observations,
  legacy undefined scalar-to-zero behavior, positive sorted histogram bounds,
  default latency buckets and the explicit terminal +Inf bucket.
- Exercise actual loopback HTTP requests, both JSON encoder backends and Perl
  5.38/5.40. Preserve endpoints, the five-second metrics cache, instrumentation
  names, header limits, configuration and accepted MB844–MB846 behavior.
  No SQL/schema, private setting or web/publisher deployment is required.

### MB846 — MetaAI paced delivery recovery (2026-10-19)

- Give each paced MetaAI line one consumable scheduling arm and finish each
  delivery once. Duplicate or retained callbacks cannot send sources early,
  repeat memory commits or clear a following question's channel reservation.
- Construct retained arm/expiry callbacks outside the delivery pump's lexical
  activation. Release completed/aborted runtimes on Perl 5.38 and 5.40 while
  retaining ownership of pending deliveries; preserve all R1 weak-reference checks.
- Abort incomplete delivery when a scheduler refuses, throws or native timer
  setup fails. Release channel capacity without bursting remaining lines or
  saving a partial response as a complete exchange; clean up partial timers.
- Preserve a successor arm when an old scheduling frame completed inline before
  reporting failure. Recheck delivery rights and contain failed late guards.
- Exercise actual IO::Async countdowns, native +MetaAI policy, researched
  synthesis with deterministic local providers, real private memory and private
  local replies. Keep evidence validation, source labels, aliases, byte budgets,
  pacing, no-defer transport and MB843–MB845 safeguards unchanged.
  No SQL/schema, private configuration or web deployment is required.

### MB845 — RandomQuote attempts and plugin event generations (2026-10-19)

- Give each automatic quote attempt one completion owner. Release capacity
  before processing a result; synchronous, duplicate and late callbacks cannot
  restore a completed handle or clear a replacement attempt. Contain launch
  exceptions/refusals and consumer failures without exposing constructor details.
- Preserve RandomQuote's two-worker ceiling, complete-interval schedule,
  isolated SQL selection, final chanset/JOIN/revision checks, anonymous authors,
  successful-send bookkeeping and no-catch-up delivery policy.
- End an active API v3 event batch when its queue is cleared. Newly accepted
  events wait for a fresh deferred batch, including disable/re-enable from an
  event handler or failure callback. A failed old scheduling attempt cannot
  clear its successor's scheduled flag or dispatch through a retained callback.
- Exercise the actual plugin manager lifecycle, real IO::Async delivery and
  local fork/pipe quote selection. Retain event bounds, overflow accounting,
  failure isolation, permissions and MB844 channel/worker safeguards.
  No SQL/schema, migration, private configuration or service change is required.

### MB844 — RSS launch recovery and negotiated channel identities (2026-10-19)

- Give each RSS poll attempt one completion owner. Release capacity and channel
  barriers after launch exceptions, refusals and synchronous completion; contain
  consumer failures so a later poll can recover. An old callback cannot consume
  another result, clear a successor slot or overwrite its returned handle.
- Feed server-advertised CASEMAPPING into conversation lifecycle state. Respect
  ASCII, RFC1459 and strict RFC1459 identities so equivalent PART/KICK spellings
  revoke delayed output without merging distinct ASCII channels.
- Invalidate old reply tickets when identity rules change, preserve actual joined
  membership and reset negotiated rules on disconnect. Exercise the real 005
  hook and offline fork/pipe replies alongside existing RSS pacing, quota,
  rotation, acknowledgement and late-delivery regressions.
- No SQL/schema, migration, private setting, provider/source policy, dashboard
  or service change is required. Source installation leaves running bots alone.

### MB843 — Sources when the task needs evidence (2026-10-18)

- Keep self-contained arithmetic word problems, ordinary translations, supplied
  text transformations and multilingual greetings out of automatic web research.
  A hypothetical weight calculation is not medical advice; a German greeting
  should receive a conversational answer rather than a researched definition.
- Classify ambiguous tasks in the existing contributor responses. Suppress
  optional research only when at least two usable contributors, and the configured
  minimum, agree on the same self-contained task with no verification request.
  Missing, conflicting or factual classifications retain open-domain research.
- Preserve research for explicit sources/web requests, current facts, technical
  verification and high-stakes advice. Keep supplied transformation text and
  private keyword/name recall from becoming public search instructions.
- Give local synthesis a source-free contract and clarify complete cycles,
  intermediate values, exact targets and threshold crossings. Preserve collective
  synthesis, evidence validation, native fallback, budgets and IRC pacing.
  No extra routing call, configuration change or SQL/schema change is required.

### MB842 — Per-channel MetaAI activation (2026-10-18)

- Introduce the opt-in `+MetaAI` chanset for addressed questions, independent
  of the legacy `+chatGPT` flag and configuration channel allowlist. Retain
  optional `ENABLED=0` as a global emergency stop; the normal default permits
  only channels explicitly opting in through the existing chanset permissions.
- Use fresh database policy reads at admission and delivery. A successful
  MetaAI toggle invalidates pending replies, including disable/re-enable before
  completion. Disabled native channels do not silently fall back to legacy GPT.
- Provide a read-only channel preview and explicit data-only registration /
  atomic adoption of eligible legacy pilot channels. Repeat initialization
  never re-enables a removed flag. No table, column, index or schema changes.
- Preserve legacy pilot behavior until the database registers MetaAI. Retain
  keys, models, budgets, source validation, private memory and paced shorturls.
- Report failed chanset INSERT/DELETE operations without a false success reply,
  successful action log or cache invalidation. Existing Administrator+ and
  authenticated channel-level 450 authorization remains authoritative.

### MB841 — Source and plugin worker launch ownership (2026-10-18)

- Reserve the DansTonChat asynchronous source slot before worker launch and
  bind completion to that request. Inline or duplicate callbacks cannot
  resurrect an old handle, repeat delivery or clear a successor's slot.
- Contain source-worker launch exceptions/refusals with one bounded failure
  callback; free capacity before calling the consumer so later requests can
  recover, including a request started by that consumer.
- Contain plugin HTTP launcher failures and release their pending slots. If
  a plugin is disabled during launch, cancel the returned handle and retain
  revocation rather than inserting it into the replacement generation.
- Exercise launch failures, reentrant completion, duplicate callbacks, plugin
  replacement and real offline fork/pipe delivery. Preserve HTTP destination
  validation, cache/circuit behavior, concurrency limits and existing Spark
  delivery gates. No SQL/schema, private configuration or service changes.

### MB840 — Async command delivery and worker cleanup (2026-10-18)

- Bind asynchronous command replies and auxiliary notices to their original
  IRC transport and, when provided, joined-channel runtime generation. Reject
  obsolete output after reconnect, part/rejoin, shutdown or state replacement,
  including between individual reply intents and in paced news queues.
- Finish a timed-out command after the existing TERM/KILL grace even when EOF
  is missing. Do not signal a PID already reaped by the owned process watcher;
  retained deadline callbacks cannot re-arm or finalize the job twice.
- Close and release completed worker streams/timers to break callback ownership
  cycles. Preserve the ordinary process-plus-EOF barrier and existing helpers,
  news pacing, isolated SQL connector and synchronous fallback contracts.
- Add real fork/pipe and IO::Async lifecycle regressions without live IRC,
  provider or production database access. No SQL/schema or private settings
  change; MB838 and MB839 behavior remain protected by regression validation.

### MB839 — Calendar lifecycle and Hailo completion maintenance (2026-10-18)

- Revalidate calendar task identity and generation after its next-date callback.
  A resolver that stops, restarts or replaces a task cannot publish an obsolete
  timer; a failed older start/re-arm cannot stop or delete its successor.
- Claim one terminal Hailo post-edit decision before invoking caller code.
  Refused submissions complete through the existing fallback; late duplicates
  and exceptions after an inline completion cannot reopen that decision.
- Preserve a completed Hailo edit and its single typing timer if the injected
  editor subsequently throws. Retain final emission/state/TTL checks and queue
  accounting rather than overwriting the result with a second fallback.
- Add real IO::Async countdown ownership tests and post-editor/runtime callback
  regressions. No SQL/schema, private configuration, web or live state changes.

### MB838 — Confirmed Undernet X authentication and periodic recovery (2026-10-18)

- Expose Master-only `xauth [status]` and compatible `xlogin [status]` in both
  public and private registries. Use configured credentials only; report
  pending checks honestly and keep account/password values out of diagnostics.
- Share startup, manual and five-minute verification in one connection-bound
  controller. Require a complete server self-WHOIS with the configured account
  before declaring authentication; a completed negative reply triggers LOGIN
  to the server-qualified service. Timeouts remain unknown, not logged out.
- Request +x only when positively configured, then confirm it through numeric
  221. Defer configured Undernet autojoins, including console, until account
  and requested cloak are confirmed; retain the normal paced channel joins.
- Bound checks, in-flight requests and LOGIN retries. Reset on disconnect,
  reconnect and nick changes, respect other network types, and avoid repeated
  joins on healthy periodic checks. Localized/spoofed X notices grant no state.
- Add an offline private-configuration checker and real protocol-dispatch,
  privilege and lifecycle regressions. Preserve Libera's existing flow and the
  database schema; no private configuration or service is changed on install.

### MB837 — Command ownership and log reopen continuity (2026-10-18)

- Reject a canonical command name already owned by another command's alias
  in the same source. Even `replace` cannot create an unreachable entry or
  take that alias; failed registration preserves handlers, aliases and help.
- Open and configure a replacement log file before switching away from the
  active descriptor. An unsuccessful reopen still reports its error while
  subsequent logging can continue to the old file until recovery.
- Exercise collisions, source isolation, legitimate replacement/removal,
  failed/recovered log reopening, automatic rotation and console delivery.
  No database schema, migration, SQL query, private setting, service operation
  or dashboard deployment is changed by this maintenance package.

### MB836 — Runtime ownership and stale-result maintenance (2026-10-18)

- Bind private AI tickets to a fresh room incarnation as well as its epoch.
  A result delayed past memory expiry cannot reattach when that scope is
  recreated. Upgrade existing version-1 rooms lazily without resetting their
  history, identities or daily usage; malformed/legacy tickets fail closed.
- Remove the periodic scheduler's callback ownership cycles. Ignore retained
  ticks for stopped, removed or replaced tasks; keep timer cadence, timing
  metrics, calendar scheduling and explicit restart behavior unchanged.
- Bind PID cleanup to the acquired directory entry and opened file. An old
  owner cannot remove a replacement PID file or retargeted symbolic alias;
  observed path replacement during acquire is rejected and chmod uses the
  owned descriptor. Keep stable symbolic aliases and legacy live-PID refusal.
- Reproduce expiry/recreation, real timer reclamation and file replacement in
  regressions. No private configuration, memory reset, service operation,
  provider change or web deployment is performed by source installation.

### MB835 — Readable site labels beside researched source links (2026-10-18)

- Prefix each researched source link with its original site's name in dark
  grey (IRC colour 14), independently reset from light-blue underlined
  private-service shorturls and unstyled separators.
- Resolve familiar names from complete original-host domain boundaries;
  retain a bounded hostname for other sites. Ignore article titles and
  model-supplied labels; add no HTTP or AI calls.
- Keep both English/French sources prefixes, the two-source and 400-byte
  envelope, validated alias binding, original-URL fallback and paced delivery.
  Exercise labels, spoofed hosts, formatting boundaries and runtime delivery.

### MB834 — Atomic configuration saves and stale-writer protection (2026-10-18)

- Prepare configuration changes in a private same-directory temporary file,
  check serialization and file sync, then publish the complete replacement.
  Preserve owner, group and mode; a failed write or interrupted process no
  longer truncates the active configuration.
- Serialize cooperating saves with a private nonblocking sidecar lock and
  reject stale file revisions, observed operator edits and retargeted paths.
  Keep stable symbolic configurations; refuse ambiguous multiple hardlinks.
- Propagate bounded save failures instead of ignoring a false dependency
  result. Retain pending in-memory values for explicit retry or reload.
- Use scoped strict quoting to preserve literal commas, quotes, backslashes,
  whitespace and list items on re-read; reject structural control characters
  rather than publishing malformed INI content.
- Catch save failures in Owner-only OpenAI/debug administration, report a
  private failure instead of success and keep dependency exception text out
  of notices/logs. Update the live debug logger only after persistence succeeds.
- Exercise real I/O failures, SIGKILL, competing processes, metadata, aliases
  and conflict recovery. Keep configuration syntax, command rights, providers,
  dashboards, databases and running services unchanged by source installation.

### MB833 — Historical views and meaningful network-period comparison (2026-10-17)

- Browse retained network history, return to live data and share fixed-endpoint
  period links. Validate historical endpoints and query options on the server;
  pruning remains bound to its actual clock and the existing 90-day policy.
- Compare with the previous equal-length period using disjoint observations,
  subdued dashed curves, coverage, sample means and changes. Missing baselines,
  zero denominators and fewer than two counter samples remain unavailable.
- Highlight observed extrema, retain both periods’ real timestamps and gaps,
  and expose previous-period observations in the accessible table. Keep the
  existing UTC CSV schema for the selected period only.
- Extend both English and French without changing language persistence,
  stream credentials, history schema, IRC collection or publisher services.

### MB832 — English-first network observatory with French selection (2026-10-17)

- Make every network dashboard English by default with an accessible
  English/Français selector. Remember only the explicit language preference
  across stream pages; unavailable browser storage does not block the UI.
- Translate chart legends, tooltips, summaries, notices, accessibility labels
  and methodology; format dates and numbers in the selected locale while
  retaining browser time zone and stable UTC CSV fields.
- Change language without another data request or resetting zoom, period,
  hidden series or the zero-axis setting. Keep publication failures visible
  during a language change and retain all streams, credentials and history.
- Extend the scoped hub upgrader to accept reviewed MB831 assets alongside
  the previous installation; retain the MB831 hostname activation correction.
- Keep the historical Partyline throttle regression on the Dispatcher’s native
  clock despite imported clocks in the shared test runner. Exercise both clock
  contexts in isolated interpreters without changing the production throttle.

### MB831 — Network Observatory and Libera (2026-10-17)

- Align exporter activation host checks with `hostname -f`, as used by the
  publisher installer; a differing reverse-DNS alias must not reject the right
  host. Retain exact process/unit/configuration binding and wrong-host refusal.
- Subdued responsive dashboard, eleven plots, sparklines, synchronized cursors,
  drag zoom, optional zero-origin axes and accessible tables/UTC CSV export.
- All twelve raw counters with sample-based deltas, dated extrema, mean,
  median, P95, deviation and measured coverage/gaps. Net rates use adjacent
  raw observations even when long-period curves are downsampled. Use one
  indexed scan instead of the expensive bucket/history join.
- Scoped installed-hub upgrade preserves streams, credentials and databases;
  additive remote stream provisioning prepares https://teuk.org/libera from
  mediabot.teuk.org with a host-bound private publisher configuration.
- Verify the actual process/cgroup/systemd identity before native Conf writer
  activation; no guessed unit names or live configuration edits.
- Retain MB830 local Undernet wiring and mbdev/EpikNet histories. Add regression
  checks for calculations, charts, provisioning, rollback and activation.
  Hosting, source publication and live acceptance remain explicit steps.


### MB830 — add the local Undernet network-statistics stream

- Extend an existing managed statistics hub with one explicit local stream,
  without rebuilding its current streams, credentials, histories or outboxes.
- Bind the Undernet publisher to the absolute snapshot from `mediabot3` and
  document native activation through `mbundernet.conf` and its actual unit.
- Validate managed routes, units and existing public endpoints before applying;
  check all streams after reload and restore scoped files if validation fails.
  Keep private credentials out of output and prevent accidental rebinding.
- Exercise actual HTTP/SQLite publication alongside simulated service changes,
  including failure recovery, repeated application and instance separation.

### MB829 — maintenance of identities, events and authorization freshness

- Preserve the AI speaker identity and display name across case-only and
  RFC1459-equivalent nick changes, including restart, in-flight replies and
  personal erasure.
- Claim one-shot EventBus listeners before callback execution so nested emits
  cannot replay them; retain ordinary listeners, registration during dispatch
  and isolated error reports.
- Read dashboard channel membership afresh on each request; revoked membership
  or a failed read can no longer reuse a process-wide 30-second channel list.
- Make the dashboard privacy test independent of timestamp digits while
  explicitly checking hidden database identity, global counts and role gates.
- Set network-statistics managed-directory permissions explicitly under a
  private umask, retain private credentials/outboxes and refuse symbolic paths.
  Report failed setup command names and exit codes without exposing arguments.
- Add regression coverage and a dated cross-cutting maintenance review. Keep
  installed services, private configuration and live deployments separate.

### MB828 — reproducible offline TLS fixtures in CI

- Generate the network-statistics test certificate from an explicit local
  OpenSSL configuration, scoped to that subprocess, with bounded execution and
  useful failure diagnostics instead of relying on the runner's default config.
- Exercise real HTTPS rejection, durable queued retry and successful verified
  delivery with normal, missing and malformed ambient OpenSSL configuration.
  Keep certificate verification enabled in the publisher and all existing tests.
- Scope the intentional YouTube test stub's `once` warning suppression to its
  existing block; preserve the assertion that no YouTube request is made.

### MB827 — persistent IRC network statistics and public dashboards

- Export a settled aggregate LUSERS observation independently of Prometheus:
  visible/invisible users, channels, IRC operators, network servers, local
  clients/server links, unknown connections and advertised local/global peaks.
  Keep unsupported fields unknown and isolate consecutive reply bursts.
- Add a standalone Python standard-library history hub and responsive dark
  dashboards with selectable periods, real observations, min/max/mean, tooltips,
  per-series toggles, stale states, gap handling and an accessible data table.
- Publish locally or from a remote bot over verified HTTPS using per-instance
  credentials and a durable, acknowledged outbox. Retain history outside the
  bot repository for 90 days; keep outbound network I/O off the IRC event loop.
- Provide a scoped Apache/systemd setup for teuk.org /mbdev and /epiknet fed by
  nbot, plus generic single-instance configuration and a simulated visual preview.
  Source installation does not enable collection, deploy services or edit private
  config. Real host/TLS/current-count acceptance remains a separate step.
- Preserve existing LUSERS polling, metrics, partyline, AI providers and commands;
  add numeric-burst, real HTTP/SQLite/outbox and installation boundary tests.

### MB826 — open-domain requests and useful compact answers

- Research addressed informational requests by default, including statements,
  fragments and informal French/English wording, beyond topic/keyword lists.
  Keep personal recall, acknowledgements, creative/text tasks and simple
  calculations on their contextual route unless contributors need verification.
- Use one shared editorial contract for researched and native fallback replies:
  cover requested parts/constraints, lead with the answer and use remaining
  space for a supported practical detail, condition or limitation, not filler.
- Keep older official reference pages eligible for current facts; apply recent
  publication windows to explicitly recent news/reports/examples, not opening
  hours, timetables or other current-reference questions.
- Resolve short follow-ups through intervening acknowledgements while keeping
  independent new topics separate from prior user/assistant claims.
- Preserve provider parallelism and Gemini recovery, MB824 source validation,
  MB820 rights, private memory, shorturls and the existing two-line answer budget.
  Add no routing model call or editorial retry. Live prose quality remains an
  acceptance step, not something asserted by fixture-backed integration tests.

### MB825 — General factual questions and explicit Gemini model recovery

- Route natural French/English factual questions to general web research without
  requiring news vocabulary, CVE identifiers or an explicit search command.
- Use soft domain preferences for every research kind, keep independent questions
  free of the previous topic, and broaden weak results within the two-search cap.
- Retain conversation keyword recall, creative requests, MB820 authorization,
  MB824 passage validation, private memory and paced shorturl presentation.
- Allow an explicitly configured Gemini spare to use the existing second
  transient attempt under the original deadline; report the actual model and
  recovery category without exposing response content. Isolated `--model` probes
  disable fallback. No model is selected or activated by deploying source.
- Request JSON for Gemini meta output and omit deprecated sampling parameters
  on Gemini 3.6+; keep legacy purposes and older sampling behavior.
- Add varied non-news question and real client/model-recovery regression coverage.

### MB824 — select retrieved proof passages instead of regenerating quotes

- Build a bounded source/content-bound catalogue of short retrieved passages.
  The IRC research synthesis selects catalogue IDs; local code supplies the
  exact text and checks it with the unchanged literal evidence validator.
  Unknown, cross-source and changed-source references cannot be accepted.
- Scope OpenAI structured-output choices to actual current catalogue IDs;
  Claude/Gemini select from the same prompt and face identical local checks.
  Keep one format correction, existing provider budgets and the parallel
  contributor flow. Valid source selection needs no quote-recopy retry.
- Preserve the legacy direct MetaChat quote contract, native web citation
  behavior, shorturls, IRC pacing, private memory and local command rights.
  A selected passage proves source existence, not semantic correctness;
  unsupported claims still require a partial/insufficient evidence status.

### MB823 — bounded evidence regeneration and provider diagnostics

- Withhold malformed or unmatched support passages and allow one complete
  regeneration from the same synthesis provider and the same evidence. Check
  the replacement with the unchanged validator; reject a second failure and
  keep invented top-level source IDs as immediate failures. Normal valid
  replies add no call; contributor/search requests are not repeated.
- Log each contributor's usable/empty/API outcome with bounded provider,
  HTTP status, error/category and Gemini retry count, without private content.
  Separate malformed support from an unmatched quote in evidence events.
- Retain contributor/degradation and web/correction attempt metadata on final
  failures. Preserve private memory, paced delivery, local command rights,
  source matching, shorturls and the existing Gemini models/retry budget.

### MB822 — general web lookups and bounded Gemini recovery

- Research named CVEs, software choices, licence claims and technical
  documentation even when model drafts say the question needs no current news.
  Keep stable basic facts and creative requests on their existing route.
- Preserve requested CVE identifiers across contributor queries and short
  follow-ups; reject source rows about a different identifier. General technical
  and software searches use broad web results with soft domain preferences,
  without a publication window unless the question requests one.
- Retain the existing source-passage validation, two-link presentation, paced
  IRC delivery, private memory and MB820 read-only command/authorization surface.
- Retry Gemini meta/probe transient service or recognized connection/timeout
  failures at most once within the existing request/worker budget. Preserve
  HTTP status and distinguish DNS/TLS/transport, access, quota, model, request
  and output-budget failures; unknown 599 failures are not blindly retried.
- Add explicit provider/model probes and a bounded advertised-model listing.
  Support known Gemini 2.5 thinking budgets without changing configured models
  or re-enabling a provider in any private instance configuration.

### MB821 — concrete researched answers with checked source passages

- Choose contextual research queries in configured provider order rather than
  callback arrival order; keep a second contributor's query for one bounded
  broader search. Prefer configured subject-specific official sites.
- Filter publication dates for recent/today/week requests and explicit
  publication years; rank relevance/date/domain, preserve unknown dates, and
  select useful page passages beyond navigation-heavy prefixes.
- Keep unverified factual drafts out of researched synthesis. Require one or
  two displayed evidence IDs, an explicit evidence status and exact supporting
  passages checked against the selected extracts. Missing fields get at most
  one correction; invented IDs/passages fail. Insufficient evidence yields an
  honest limitation rather than a confident draft with a cosmetic disclaimer.
- Request dated named examples, mechanisms and consequences; distinguish
  frequency from impact and publication dates from incident dates.
- Rebalance very short trailing IRC lines without dropping words or changing
  pacing, compact source links or the validated local command/access surface.

### MB820 — local command knowledge and permission-bound channel questions

- Answer natural FR/EN command syntax questions from the running built-in
  registry, without model guesses, command execution or database mutations.
- Inspect one chanset only after current observed-identity authentication and
  fresh database authorization: Administrator+ or level 450 on the target
  channel. Send protected results privately, recheck access before paced
  delivery, and keep them out of providers and shared conversation memory.
- Explain collective providers and exact configured model labels from safe
  runtime facts; do not invent a training cutoff or claim Claude is never used.
- Correct retrospective questions about future periods, reject future-dated
  research evidence and prioritize official French cybersecurity sources.
  Keep existing citation validation, compact links, byte limits and pacing.

### MB819 — clearer collective replies and compact source links

- Give researched replies up to two answer lines and one compact sources line,
  with the existing 400-byte payload limit and 1.5-second pacing on every line.
- Present verified citations through the configured private ShortURL service;
  reuse its shared cache, destination checks and circuit in an isolated worker.
  Format accepted aliases in light blue (IRC colour 12) and underline, resetting
  after each link. Unavailable shortening preserves original-source fallback.
- Normalize accidental serialized line-break/bullet artifacts in provider prose;
  keep incoming questions, evidence, meaningful quoted escapes and legacy paths.
- Request concrete details, distinguish confirmed declarations from speculation,
  and avoid vague filler. Keep strict citation validation and its one correction.
- Revalidate generation/configuration/forget before delayed presentation and each
  delivery; retain only complete replies. Report private-service readiness and
  bounded shortening/completion diagnostics without keys or conversation text.

### MB818 — collective addressed AI and researched conversations

- Repair live researched replies that omitted their evidence IDs: require a
  scoped OpenAI Responses JSON schema, make at most one citation correction
  on the successful synthesis provider, and keep invalid references rejected.
- Log bounded completion/failure metadata at the normal log level without
  prompts, answers, source extracts, identities or credentials.

- Add an opt-in `mediabot: <question>` collective runtime: configured OpenAI,
  Claude and Gemini contributors start concurrently, followed by one synthesis.
- Add private restart-persistent channel context with distinct speaker labels,
  observed nick changes, inactivity expiry and personal `/forget`.
- Ground current questions in bounded shared Tavily search/page extracts, or
  native OpenAI Responses web search with actual citation metadata.
- Keep replies within two paced IRC lines; revalidate generation/configuration
  before delivery and retain only completed accepted exchanges.
- Support modern Responses and Claude payloads while preserving legacy routes;
  add an offline checker with an explicit paid live-probe option.
- Default the pilot off; require a channel allowlist and existing `+chatGPT`.

### MB817 — compact bilingual daily horoscopes

- Reduce `horoscope`/`horo` to two UTF-8 bounded lines: the localized sign and
  daily forecast, then lucky number, colour, luck and companion sign.
  Remove repeated element slogans and the separate mood/advice/vibe sections.
- Use one stateless synchronous translation request inside the existing command
  worker. Keep conversation history, personas and pins out of the request;
  malformed, wrong-language or unavailable translation selects a local fallback.
- Provide twelve distinct FR/EN fallback card sets, stable by sign and day.
  Retain birthday formats, sign aliases/precedence, Games gates, async dispatch,
  private reply routing, daily lucky draws, consultation counters and metrics.
- Bound external HTTP attempts and both IRC payloads; preserve valid UTF-8 and
  reject external CTCP/control injection. Document development acceptance.

### MB816 — rotate ready RSS feeds fairly on paced channels

- Select automatic news in a stable per-channel circular rotation, rather than
  giving every scarce publication slot to the fastest polling worker.
- Retain one replaceable, bounded candidate per feed; await the channel's current
  polls and recheck enabled state and the latest pending item before sending.
  Skip empty, failed, disabled, deleted and superseded candidates.
- Persist the reserved feed cursor atomically with the existing shared gap and
  rolling quota. Preserve old pacing histories without a database migration;
  keep conservative rejected-send accounting and immediate-only AntiFlood output.
- Reconsider ready candidates on scheduler ticks even between polls, without a
  catch-up timer or a change to ordinary unpaced RSS delivery.
- Cover three-hour / six-per-day rotation, reversed worker completion, staggered
  polls, rolling-quota restart continuity, failures and existing-state compatibility.

### MB815 — turn interactive news into a completed, sourced bulletin

- Remove the public search announcement from `news`, `actualites` and their
  aliases; fetch precise dated press headlines before optional Tavily discovery.
- Fix the nested asynchronous Claude call: execute the provider-neutral client
  synchronously inside the existing isolated command worker, with no chat
  history, persona or deferred output callback. Use one configured provider.
- Summarize the same articles that supply the source links. Optional Tavily
  enrichment requires a matching headline and publisher, and links to the
  evidence actually used; unrelated discovery pages cannot enter the prompt.
- Open with a coherent, compact news paragraph, then pack dated publisher links
  to the same stories onto as few IRC lines as possible, with no list numbering
  or repeated full titles. Target a 320-byte opening; preserve its complete text.
- Include UTF-8 title hints of up to 64 bytes before the packed source URLs, preserving
  complete URLs and word boundaries rather than repeating full headlines.
- Pace news delivery in the parent process at 1.5-second intervals shared across
  news requests. Keep normal output helpers, avoid catchup bursts and discard
  expired or disconnected-connection output without changing other commands.
- Accept a combined multi-source section within the total paragraph budget.
  Log fixed rejection reasons and allow one bounded stateless correction of an
  unusable model answer, reserving time for source links and output.
- Validate ordered section source ids and complete coverage of selected stories,
  section-bound numeric evidence and UTF-8 output limits; reject malformed/model URL/control
  output. Preserve complete ordinary headline facts in an explicitly extractive
  fallback paragraph followed by the same packed links, without duplicating titles.
- Preserve exact publication times and zones, reject stale/undated/generic
  material, deduplicate repeated stories and retain the parent alias cooldown.
- Keep same-day calendar-only dates usable before noon and reject tomorrow;
  make RSS regression timestamps independent of the host's locale.
- Bound verified network operations and preserve time for synthesis and links;
  add isolated regression coverage and a development acceptance procedure.

### MB814 — enforce current mbweb authorization and quote visibility

- Reject missing, malformed and unknown roles instead of coercing them to Owner;
  use current database profile evidence rather than cached session role fields.
- Revoke removed accounts and refuse protected pages while authorization cannot
  be refreshed. Keep transient database failures distinct from account removal.
- Refresh the authenticated home page before building its dashboard; retain the
  public landing page and restrict database identity/global counts to Owner.
- Scope quote rows, totals and channel selectors to accessible channels for
  Administrator/User accounts, retaining Owner/Master global browsing and
  anonymous quotes. Search literal wildcard characters with explicit escaping.
- Align the read-only Users and Partyline permission catalogue with the existing
  Master-level routes, without adding any new business-data write control.
- Add twenty deterministic regression tests using the real middleware,
  repository and route handlers with bounded adapters; retain the existing lane.

### MB813 — restore automatic quotes with per-channel frequency

- Move RandomQuote from the broken file-scope attempt to a periodic scheduler,
  gated on a live connection, the bot's JOIN and the current +RandomQuote flag.
- Add public/private `randomquote [#channel] [status|every 60m|default]` with
  private replies, authenticated Administrator or target channel level 450.
  Accept minutes, hours or days from 15 minutes to seven days; keep chanset as
  the activation switch.
- Persist channel schedules and last accepted ids in private instance state,
  retained across restarts/updates; attempt at most one quote per interval,
  without catching up missed slots or retrying failed output immediately.
- Select channel quotes, including anonymous authors, in bounded isolated
  workers; revalidate JOIN generation, chanset and configuration before a
  single sanitized UTF-8 PRIVMSG, preserving quote rows and recall counters.
- Document configuration and exercise SQL selection, the real worker boundary,
  state persistence, authorization, anti-burst and stale-callback cases.

### MB812 — return ranked quote search results

- Fix the historical `q search` / `q s` ranking map to return one hash reference
  per quote. Bare braces flattened matched rows and raised a strict-reference
  exception before any public reply could be sent.
- Preserve literal SQL matching, channel scope, frequency/newest-id ranking,
  best-match excerpts and the existing result limits without changing quote data.
- Exercise both the built-in registry handler and quotes-v3 read facade against
  an isolated SQL database, covering aliases, anonymous authors, empty/large
  results, Unicode, literal wildcard characters and unchanged recall counters.

### MB811 — display private RSS previews as normal notices

- Remove the CTCP ACTION envelope from private `latest`, `show` and `probe`
  article replies so WeeChat displays normal notices instead of CTCP replies.
- Preserve article titles, short links, IRC styling and public ACTION news;
  private previews still respect RSS channel limits without consuming quotas.
- Cover protected channels, private commands, public previews and asynchronous
  replay with a regression test.

### MB810 — preview the latest RSS article where requested

- Add `!rss latest Feed`, `!rss #channel latest Feed` and the legacy target
  order for an authenticated, asynchronous one-article preview.
- Prefer the newest usable publication date within the bounded feed horizon;
  preserve feed order for ties and feeds without usable zoned dates.
- Reply in the issuing console, privately on protected issuing channels, without
  publishing to the selected feed's destination or changing polling/quota state.
- Keep safe RSS HTTP handling, shared URL shortening, a 15-second command
  cooldown and a single IRC line; preview disabled feeds without enabling them.
- Document the preview and cover real command dispatch, dates, output targets,
  failures, authentication and read-only state in isolated tests.

### MB809 — quiet channel-wide RSS news and console targeting

- Accept `!rss #channel <subcommand> ...` alongside the existing command order,
  preserving destination channel authorization and multiword feed labels.
- Add `!rss #channel limit gap=180 daily=3` for a channel-wide minimum gap and
  a rolling 24-hour cap shared by all feeds, with private policy/status replies.
- Persist locked, atomic instance history in the data directory already kept by
  the updater. Reconfiguration and restarts do not reset limits; no SQL migration.
- Keep one recent candidate per feed on protected channels, discard superseded
  news, recheck settings at delivery and prevent catch-up or AntiFlood bursts.
- Bound paced news to one IRC line, retain silent baselines and accepted-output
  acknowledgements, and make protected manual previews private.
- Document dev validation and later production promotion without activating or
  changing existing production subscriptions.

### MB808 — retrieve the requested VDM and DTC number

- Make `!vdm <id>` fetch the official article directly instead of silently
  ignoring the argument and selecting a recent feed item. Keep bare `!vdm`
  on the recent feed and preserve the existing channel authorization.
- Share asynchronous VDM work only for identical source requests, with bounded
  workers and waiters. Revalidate the requested ID and channel before delivery.
- Verify DTC page identity and extract the complete matching content block for
  both `!dtc <id>` and `!bashfr <id>`, including nested markup. Missing or
  mismatched IDs receive an error without substituting an unrelated quote.
- Keep DTC random/text search, Spark content announcements, and existing IRC
  output limits. Explicit VDM IDs may be reread within the random repeat window.
- Document the command forms and cover source selection, registry dispatch,
  aliases, concurrency, revocation, redirects and missing content.

### MB807 — teach the dynamic spellbook Unicode and safe choices

- Accept Unicode command names (including `café`), normalise NFC across
  administration and runtime, and reject names shadowed by built-ins/plugins.
- Compile dynamic templates in one pass: preserve legacy variables and numeric
  ranges, support inclusive `%rand{min,max}`, literal `%choose{a|b}`, `%yesno%`,
  positional arguments and `%%`. Inserted values are never interpreted again.
- Apply the same validation to add/mod/rename; honour the 255-character action
  column, reject line/CTCP injection and invalid bounded random directives.
- Add `cmdvars` and private `testcmd` previews without hit updates, support
  `holdcmd on|off|toggle`, find literal keywords in both command names and
  templates, and allow Master ownership transfer of system-owned commands.
- Keep category syntax compatible, correct help/inventory metadata, and count
  valid invocations atomically without suppressing replies on a stats failure.

### MB806 — let Spark announce its VDM and DTC stories

- Offer `vdm` and `dtc` in the long-silence Spark repertoire when each
  channel capability is enabled. Announce the configured public command prefix
  before the source result; DTC fetches off the IRC loop and caps its automatic
  quote at three lines. Both still use the guarded sender and late revocation.
- Give source-backed stories a 40-minute delivery cooldown (previously one
  hour) and a slightly larger share of eligible selections. Audience, silence,
  flood and shared channel limits remain in force; immediate DTC ID repeats are
  skipped. Manual commands are unchanged.

### MB805 — rehearse Hailo recovery and read Spark's real prefix

- Add a synthetic, isolated Hailo 0.75 exercise for exact-phrase and whole-word
  corpus selection, rebuild, reopen, channel isolation and backup restoration.
  It never reads a live brain or claims selective removal from an old one.
- Use the instance's configured public command prefix in offline Spark replay;
  `#rss` must not become a human conversation event when the prefix is `#`.
  Keep the five accepted plugin packages under their existing source gate. 🧠⚡

### MB804 — distinguish RSS DNS outages from blocked destinations

- Report resolver failures and empty DNS answers as `dns_unavailable`, while
  private, reserved and invalid destinations remain `blocked_destination`.
  Neither failure can send an HTTP request; redirects validate their target
  independently. 🦉🔎
- Keep diagnostics bounded and free of destination names. This source change
  does not establish the cause of an earlier live RSS or TinyURL failure.

### MB803 — show Hailo's own brain report in the current channel

- Accept both `<prefix>hailo braininfo` and `<prefix>hailo braininfo #channel`
  when invoked publicly: the first uses the current channel and both publish
  the bounded, styled report there when the target matches the current channel.
- Preserve authenticated Master access, private replies for cross-channel or
  private invocations, and an explicit channel requirement in private. Other
  Hailo subcommands retain their original argument and reply contracts. 🪄🧠

### MB798b — keep the Spark sample available after checkout

- Track the synthetic replay configuration as plain text because the commit
  script correctly protects `.conf` files. Document copying it to a private
  temporary `.conf` before running the read-only replay. No live configuration
  or sending policy changes. 🪄📜

### MB798 — replay Spark without waking the room

- Add a bounded offline Spark replay using the production conversation
  exclusion, observer, state and orchestrator. Anonymized JSON Lines input
  produces decision metadata only: no provider request or IRC sender exists.
- Verify empty, solo and small audiences, nonexcluded bot pressure, excluded
  automation and the one-momentum-candidate-per-human-window rule. Keep
  target-instance evidence separate from the included synthetic fixture. 🪄✨

### MB797 — check the Quietus ward against the actual configuration

- Add a read-only exclusion audit that accepts an operator-supplied inventory
  of external commands and senders, loads Mediabot's real configuration
  reader and tests it through the public-line exclusion classifier. Report
  uncovered names and whether an ordinary line remains visible; never print
  message text or the configuration's other values.
- Mark the eight recorded `#i/o` pyDuckHunt commands as a historical example,
  awaiting comparison with the live bot (including any renamed commands).
  No nbot config or traffic changes are made. 🪄🛡️

### MB796 — rehearse Hailo's policy without speaking

- Add authenticated, private `hailo check #channel ambient|mention|chatter
  <text>`. It applies the configured conversation exclusions, Hailo input
  normalization and a copy of the channel policy to the operator's text. Show
  learning/reply eligibility and reasons without repeating the text, opening
  a brain, learning, calling a provider or posting to the channel.
- Preserve live cooldowns and the random stream during inspection; make the
  mention probability and unsimulated traffic/delivery gates explicit. Give
  3.6dev a shorter decision-based roadmap before any `#i/o` pilot. 🪄🧭

### MB795 — keep Hailo's negative meaning and sequence

- Reject AI post-edits that exchange one negative marker for another (such as
  `pas` for `jamais`) or reorder numbers, even when the resulting line retains
  most words. Let French `aucun`/`aucune` agreement remain a valid correction.
- Ask the provider to preserve those meanings explicitly. Rejected edits still
  use the original Hailo candidate and the existing late delivery gates. 🪄🧠

### MB794 — read the Hailo post-editor's flight log

- Add authenticated, private `<prefix>hailo edits #channel` with bounded
  per-channel counts: submitted, corrected, unchanged, locally fallen back,
  dropped, in flight and waiting. An absent brain stays unopened. Counters
  live only in memory, reset on restart and never retain prompts, drafts,
  replies or nicknames. 🦉📊
- Preserve existing post-edit queuing and late delivery checks. The operator
  report helps locate provider fallbacks, but the quality and meaning of live
  replies still need a conversation on development before any nbot trial.

### MB793 — give Hailo a small, reliable outgoing polish

- Carry three bounded French output corrections from MegaHAL's outgoing
  moulinette into the per-channel Hailo reply path: `sa va` → `ça va`,
  `je susi` → `je suis` and stray `,.` punctuation. Only complete words are
  changed; the first-person condition protects a standalone `Susi` nickname.
- Apply these fixes before the AI post-editor so they also survive provider
  failure or the emergency provider switch. Preserve the IRC byte budget,
  existing Hailo draft, late channel permission checks and aggregate-only
  diagnostics. Broader grammar and coherence remain the provider's job. 🪄📜

### MB792 — give Hailo's answers a clearer thought

- Pass direct-reply versus spontaneous intent to the existing asynchronous AI
  post-editor. Ask it to fix spelling and grammar, arrange Hailo's fragments
  into a reply that fits the immediate conversation, and preserve the draft's
  subject and voice instead of writing a generic assistant answer.
- Extend the local acceptance gate to reject edits that reverse explicit
  negation or change numbers, even when most words still overlap. Provider
  failures and rejected edits continue to use the original Hailo draft;
  channel authorization and delivery checks remain in place. 🧠🪄

### MB791 — illuminate the Hailo operator view

- Style the private `hailo braininfo #channel` notices with Mediabot's
  foreground palette: orange bold heading, underlined labels, cyan figures,
  green active states, red disabled states and amber missing data. Keep every
  line inside the IRC byte budget and preserve the plain meaning for clients
  without formatting support. The compact `hailo_status` line is unchanged. 🪄🎨

### MB790 — let the Hailo brain speak plainly

- Give `<prefix>hailo braininfo #channel` a short private operator report:
  channel brain state and disk size, readable Hailo counters, and the actual
  learning, mention-reply and adaptive chatter settings. Keep `hailo_status`
  compatible and make no claim that Hailo tokens are words or that expressions
  are retained training phrases. The report never opens an absent brain. 🧠✨

### MB789 — inspect and save channel Hailo brains

- Add authenticated, private `<prefix>hailo braininfo #channel` with bounded
  counters, channel policy, file size and an explicit absent state. Add
  `<prefix>hailo help` and Owner-only `<prefix>hailo savebrain #channel` for
  existing brains. Keep the configured command prefix and avoid opening an
  absent brain through these operations. 🧠🔎
- Make `hailo_status` channel-explicit when called privately and use the same
  bounded readout. Document the selective-forgetting requirement: old Hailo
  brains cannot be reliably purged phrase by phrase without a training corpus.

### MB788 — chart the next development work without scheduling 3.7

- Record the `3.6dev` working roadmap: verify `#i/o` automation exclusions,
  exercise Hailo and Spark behind independent gates, investigate URL failures
  with their destination guard intact, and preserve the five-package portfolio.
  Each production trial requires its own observable acceptance and rollback.
  🗺️🦉
- Keep 3.5 as stable and MB787 as technical qualification. No 3.7 release date,
  stable `VERSION`, tag, publication or production upgrade is authorized here.

### MB787 — qualify the 3.7 rehearsal from stable 3.5

- Add a distinct Debian 13 database gate for the unpacked, non-publishable
  3.7 rehearsal: export the annotated stable 3.5 schema and verify that every
  released migration is still present and byte-identical. Require the public
  migration order to describe exactly the candidate SQL inventory. 🧭📜
- Apply only post-3.5 migrations to a disposable MariaDB database. Prove
  strict drift before and after, byte-exact logical rollback, then deterministic
  reapplication; retain the historical 3.3-to-current gate unchanged.
- Keep `VERSION` on `3.6dev`, stable 3.5 published, and all production and
  plugin authority untouched. This is candidate qualification, not a 3.7
  release decision. 🦉🔒

### MB786 — bind the moving staircase to an executable rehearsal

- Consolidate MB785's authenticated production update from `62820dc`
  (`3.6dev-20260924_144509`) to `7db72ea`
  (`3.6dev-20260924_204823`). The durable updater status finished
  `success/completed`, the exact prior release remained at
  `/home/mediabot/mediabot_v3.229`, and the post-update IRC marker was
  delivered on nbot `#i/o`. 🪜📜
- Record that all five API v3 packages returned enabled/on with complete
  permissions and zero failures. The complete plugin-data tree, boot ledger
  and retained Short Content KV revision survived byte-for-byte and
  metadata-exact; quote and factoid data were unchanged.
- Add an isolated end-to-end updater rehearsal. It stops a disposable local
  bot, captures its final shutdown write, rotates to a locally staged Git
  release, and proves ordering, durable status, archive retention and exact
  plugin-state metadata without contacting production or changing runtime
  authority. 🦉🛡️

### MB784 — seal the five production wards into the source ledger

- Consolidate the complete MB783 production posture: `quotes-v3`,
  `channel-activity-v3`, `factoids-v3`, `playful-v3` and
  `short-content-v3` are persistent enabled/on packages on nbot `#i/o`, with
  complete permissions and zero failures after restart. 📜🛡️
- Record the MB782 silent, write-free observe gate and the MB783 authoritative
  HTTPS proof, including the single retained bounded short-content repository
  revision. The four established packages, quote rows and factoid rows remain
  unchanged.
- Make MB784 source-only: the executable contract, runbooks and regression
  tests advance while production is not contacted, no runtime authority is
  added and the development ledger stays byte-for-byte unchanged. 🦉🔐

### MB781 — let the short messenger keep one trusted window

- Promote `short-content-v3` on development `#test` after reusing MB756's
  supervised HTTP and repository evidence. Observe remains silent and
  write-free; `on` returns one bounded repository name through the mediated
  HTTPS facade and advances exactly one namespaced state revision. 🪟📜
- Persist only the three manifest grants, one typed channel policy and the
  enabled lifecycle. A clean restart restores the command with zero failures
  while every existing ledger package remains byte-for-byte unchanged.
- Keep source default-off and rollback explicit through `policy off`, disable
  and unload. Production remains untouched; MB780's four-package enabled/on
  portfolio on nbot is recorded as accepted evidence, not widened authority.
  🦉🔐

### mb778 — keep the playful spellbook open without waking the portraits

- Promote `playful-v3` on development `#test` after an observe-first review of
  the six reversible commands inherited from MB745. The package keeps exactly
  its four manifest capabilities and remains default-off in source. 🎲🪄
- Persist the enabled/`on` posture through the core boot ledger while keeping
  `quiet_magic` explicitly disabled. A clean restart restores all six commands,
  the dormant job and zero failures without changing any existing promotion.
- Preserve immediate rollback through `policy off`, disable and unload. No
  production channel, database row or autonomous public line is introduced by
  this development-only step. 🦉🔐

### mb772 — keep the plugin ledger aboard the update train

- Close the persistence gap exposed by the first `channel-activity-v3`
  production precondition: the IRC updater now resolves `plugins.DATA_DIR`
  through the selected instance configuration and preserves the complete
  plugin-state directory across release rotation. 📜🚂
- Copy internal plugin state only after the bot stops and before activation,
  preserving the API v3 boot ledger and bounded plugin KV documents as one
  stable instance snapshot. Absolute external state remains in place.
- Refuse traversal, symlinked internal paths and candidate/state merges. The
  failed MB772 pilot changed nothing; production plugin posture must be
  restored explicitly after the repaired updater is installed. 🔐🦉

### mb771 — keep the channel observatory open after dawn

- Promote `channel-activity-v3` on development `#test` only, reusing MB770's
  singular `compare`/`heatmap` parity and repaired asynchronous completion
  evidence before committing any persistent posture. 🔭🌅
- Persist exactly `data.channel_activity.read`, `irc.reply` and `irc.notice`,
  the enabled lifecycle and one `on` policy. A clean restart restores both
  commands with zero failures while the existing `quotes-v3` promotion remains
  ready and unchanged.
- Keep source default-off and rollback explicit through `policy off`, disable
  and unload. No production channel, schema or channel-activity row changes;
  the next step remains a separate production `observe` pilot. 🗝️🦉

### mb770 — chart channel activity through a reversible telescope

- Add the inert `channel-activity-v3` package with only the reviewed
  `data.channel_activity.read`, `irc.reply` and `irc.notice` capabilities. It
  adopts exactly `compare` and `heatmap` and receives detached aggregates,
  never SQL, rows, handles or a write surface. 🔭🗺️
- Preserve historical rendering through the saved-handler bridge. `observe`
  keeps the built-in solely visible, `on` emits one v3 result, and `off`,
  disable or unload restores the exact handlers without duplicate output.
- Prove both paths on development `#test` with zero-data disposable targets,
  zero failures and complete rollback. No package, policy, identity or channel
  activity data remains after the pilot. 🪄↩️
- Close the intermittent `CommandAsync` completion race exposed by the live
  pilot: the parent now waits for both worker reap and result-pipe EOF before
  decoding JSON. Fast workers can no longer become false `no result` database
  errors when process completion wins the event-loop race. 🧵✅

### mb769 — open a read-only observatory for channel activity

- Start the second plugin extraction wave with the distinct
  `data.channel_activity.read` capability. The core exposes only bounded
  `compare` and 24-bucket `heatmap` aggregates, scoped by the invocation
  channel and the existing live/archive content-retention policy. 🔭📊
- Return opaque detached values instead of rows, handles or SQL. Nicknames and
  periods are validated, results are merged case-insensitively, and database
  failure returns no partial aggregate.
- Keep this milestone authority-only: no package requests the capability, no
  command moves, observe performs reads only, and no channel policy or data is
  changed. The next milestone can adopt `compare` and `heatmap` reversibly. 🗝️🦉

### mb768 — prove quotes-v3 in the production antechamber

- Run a bounded read-only production pilot on nbot `#i/o`: `quotes-v3`
  shadows the historical handler in `observe`, briefly owns one `q stats`
  request in `on`, then returns to `observe`. Exactly one reply is emitted on
  each path and the two existing quote rows remain unchanged. 🏰📚
- Persist the enabled/`observe` posture through a clean production restart.
  Doctor reports all five commands mounted, complete permissions and zero
  failures; the temporary Partyline identity is removed.
- Make no source, schema or historical-handler change. Production remains one
  reversible step away from authority through `policy off`, disable or unload.
  🛡️🪄

### mb767 — entrust the quote archive to the persistent v3 corridor

- Promote `quotes-v3` on the single development channel `#test` only after an
  observe-first parity pass. The package keeps exactly its four reviewed
  capabilities and all five quote commands become authoritative together. 📚🗝️
- Prove one disposable add, exact view, single recall increment and authorized
  delete, leaving neither quote data nor temporary identity behind. The final
  doctor posture is ready with zero failures.
- Restart the development service and restore the exact enabled/`on` posture
  from the MB766 core ledger. Source remains default-off, rollback stays
  `policy off` → disable → unload, and production remains untouched. 🦉🔐

### mb766 — bind v3 operator intent into a sealed boot ledger

- Persist the reviewed API v3 package set, exact granted capabilities, typed
  channel policies and enabled state in one core-owned, mode-`0600` document.
  Partyline lifecycle changes now survive a clean service restart without
  joining the historical `plugins.AUTOLOAD` path. 📜🔐
- Restore only locally installed packages after strict whole-document
  validation. Corrupt, oversized, symlinked or structurally unknown state is
  rejected before any package loads; one package failure is logged and cannot
  prevent Mediabot or another valid package from starting. 🛡️🦉
- Keep source manifests default-off and rollback explicit. `policy off` and
  disable persist their safer posture, while unload removes the package from
  the next boot as well as restoring its exact saved command handlers. 🗝️↩️

### mb765 — place a Quietus ward before the shared conversation hall

- Add one reloadable, per-channel exclusion barrier before every public
  interaction hook. Declared bot senders and direct leading addresses to them
  can no longer feed achievements, games, Wit/Quip, Spark/SparkAction, Hailo,
  responders, commands or URL previews. 🪄🤫
- Add exact external-bot command namespaces so pyDuckHunt traffic such as
  `!bang`, `!shop` and `!duckstats` can be consumed on `#i/o` without hiding
  unrelated Mediabot commands or ordinary discussion containing “coin”.
- Keep ordinary IRC logging and aggregate observability, with a fixed three-
  reason metric and payload-free diagnostics. The sample documents the dev
  `#radiocapsule` trio and the production `Coin` boundary without enabling
  either instance automatically. 🦆🛡️

### mb764 — convene the first v3 plugin council

- Add Owner-readable `.plugins overviewv3`, a bounded detached portfolio that
  reconciles all validated local API v3 packages with their loaded lifecycle,
  deterministic readiness and aggregate policy counts. It exposes neither
  channel configuration values nor package paths and changes no state. 🏰📜
- Consolidate the completed Quotes and Factoids migration evidence into one
  development-promotion runbook. The first promotion is limited to
  `factoids-v3` on `#test`, uses disposable data, and requires exact one-reply,
  one-recall accounting plus cleanup before the policy stays `on`. 🧪🪄
- Keep the gate deliberately reversible: `policy off`, disable and unload are
  immediate rollback, a service restart returns v3 to unloaded, and no boot
  autoload or production-channel activation is introduced. The first plugin
  extraction wave is operationally complete. 🗝️🦉

### mb763 — let the factoid portraits answer through the v3 corridor

- Mount `whatis` in the inert `factoids-v3` package and let the existing
  parser-level `?keyword` shortcut enter that same registry handler. Explicit
  misses retain their teaching notice; quiet shortcut misses remain silent.
  🖼️🪄
- Preserve one-answer, one-counter semantics. `observe` suppresses v3 output
  and recall mutation before the historical fallback answers and increments
  once; `on` performs one exact read, one core-owned increment and one bounded
  channel reply.
- Add `irc.reply` only because successful recalls are public. `off`, disable
  and unload restore the exact saved `whatis` handler, while installation
  still loads, enables and configures nothing. The first factoid migration set
  is now complete and ready for MB764 consolidation. 🔑📚

### mb762 — count factoid recalls with a Ministry tally charm

- Extend the existing core-owned `data.factoids.write` service with one exact
  `recall` operation. The policy supplies the channel, the service normalizes
  the bounded keyword and one prepared update increments only that matching
  factoid's `hits` counter. 🧮🪄
- Keep recall mutation strictly `on`-only. `observe` and `off` stop the write
  before the service, forged invocation lookalikes remain rejected, and the
  plugin still receives neither SQL nor a database handle.
- Move no command in this milestone. `whatis` and `?keyword` remain historical
  until their rendering, quiet-miss behavior and one-increment parity are
  adopted reversibly in MB763. The package stays unloaded, disabled and off by
  default. 🖼️🔒

### mb761 — issue reversible quills to the factoid desk

- Extend the inert `factoids-v3` package to request the already bounded
  `data.factoids.write` capability and adopt only `learn` and `forget` through
  the saved-handler migration bridge. Installing the source still loads,
  enables and configures nothing. ✒️🗝️
- Preserve one-mutation shadow semantics: `observe` suppresses the v3 write
  before the service and then invokes the historical handler exactly once;
  `on` uses one core-authorized upsert or delete, while `off`, disable and
  unload restore the exact historical registry entries.
- Keep `whatis` and `?keyword` behind the old portrait because their visible
  recall increments still lack a distinct authority. Factoid writes remain
  channel-scoped, bounded and attributable by core-derived numeric identity;
  nickname text alone cannot authorize deletion. 🖼️🛡️

### mb760 — seal factoid writes behind a Ministry authorization desk

- Add the distinct `data.factoids.write` capability and a core-owned service
  for bounded upsert and delete operations. The invocation policy supplies the
  channel, while an opaque runtime origin and detached principal prevent a
  plugin from forging write scope or identity. 📜🔏
- Preserve historical learn storage semantics: keywords are normalized,
  values and nickname attribution are bounded, authenticated authors use their
  numeric identity, anonymous authors use SQL `NULL`, and updates retain the
  original creator while refreshing only value and timestamp.
- Require authenticated numeric authorship, global Administrator authority or
  channel level 400 for deletion; nickname text alone is never authorization.
  Writes are `on`-only, `observe` is suppressed before database access, recall
  counters remain unavailable, and no package or command adopts the capability
  in this milestone. 🛡️🕯️

### mb759 — appoint a quiet librarian for the factoid shelves

- Add the inert `factoids-v3` package with only `data.factoids.read` and
  `irc.notice`, adopting the pure `factoid` and `factoids` commands through the
  exact saved-handler bridge. No package is loaded, enabled or opted in by
  installing the code. 📚🕯️
- Preserve historical rendering for detail, filtered lists and top-recall
  views while keeping every v3 read side-effect-free. `observe` stays silent
  and leaves the old handler as the only visible answer; `on` is authoritative
  only on the selected channel.
- Keep `whatis`, `learn`, `forget`, `?keyword` and recall-counter writes behind
  the old portrait. `off`, disable and unload restore the two original registry
  entries without touching factoid data. 🖼️🗝️

### mb758 — open the Restricted Section to factoid readers

- Add the distinct `data.factoids.read` capability and a core-owned service
  for exact lookup, bounded keyword lists and top-recall views. The invocation
  policy chooses the channel; plugins receive no SQL, database handle or
  cross-channel selector. 📚
- Return exact results as immutable detached `FactoidRecordV3` objects, cap
  lists at 60 and rankings at 10, and translate validated glob patterns only
  after escaping literal SQL wildcards.
- Keep every read side-effect-free, including in `observe`: recall counters do
  not move. No package requests the capability, no command is migrated, and
  `learn`/`forget` remain behind the old portrait until separate write
  authority is reviewed. 🖼️🪄

### mb757 — give each v3 grimoire its own vanishing cabinet

- Add Owner-only `.plugins clearv3data <package>` for exact API v3 repository
  cleanup. The Ministry validates the package slug and derives the same short
  or hashed private key used by `storage.kv`; Partyline receives no path or
  internal namespace detail. 🗝️
- Keep the spell idempotent and usable after disable or unload, while leaving
  historical `.plugins cleardata` and legacy same-slug storage untouched.
  Traversal, malformed slugs and symlink targets remain outside the cabinet.
- Record the MB756 supervised `short-content-v3` flight: silent/write-free
  `observe`, bounded success/cache and neutral error paths in `on`, then exact
  repository restoration and temporary-account cleanup. No package or channel
  is activated automatically. 🦉

### mb755 — give anonymous memories a lawful place in the vault

- Repair the live pilot failure where an unauthenticated `q add` tried to store
  the impossible foreign-key sentinel `id_user=0`. Both the historical quote
  handler and the API v3 write service now bind SQL `NULL` for an anonymous
  author while authenticated attribution remains unchanged.
- Make fresh `QUOTES.id_user` nullable and preserve quotes when an account is
  removed by changing `fk_quotes_user` to `ON DELETE SET NULL`. The replayable
  migration converts legacy zero/orphan attribution to `NULL`, rejects
  unexpected foreign-key shapes and verifies the final contract.
- Teach Doctor to model that migration through a bounded read-only observable:
  nullable unsigned identity, preserving foreign-key rules and no remaining
  zero/orphan attribution. Other unrecognised data updates stay indeterminate.
- Keep the MB754 rollout paused at `observe` until the migration, code and live
  anonymous-write evidence pass. No channel is promoted to `on` automatically.

### mb754 — let the quote vault change keepers without changing its locks

- Extend the first-party `quotes-v3` package to own `q` and `quote` through the
  same reversible registry bridge as the three earlier quote readers. `off`,
  disable and unload preserve the saved built-ins; `observe` runs the v3 path
  silently while the historical handler remains the only visible path.
- Add bounded parity reads for anti-repeating random selection, literal
  prefix/contains author lookup, the historical 50-result search ceiling and
  detached quote statistics. Plugins still receive no SQL or database handle.
- Extend `data.quotes.write` with one exact `recall` operation so visible v3
  views preserve the `hits` ranking. Add, delete and recall remain impossible
  outside explicit channel policy `on`; `observe` suppresses all three before
  the mutation service.
- Keep adoption inert. The package is never loaded, granted, enabled or opted
  into a channel automatically, and MB754 changes no schema, private
  configuration or live quote row.
- Require an authenticated global Administrator at the `moduser` command
  boundary. A stored privileged hostmask can no longer reach account mutations
  while its IRC session is unauthenticated.

### mb753 — give quote writes a sealed authorization desk

- Add a detached immutable `PrincipalV3` snapshot to command invocations. The
  core derives authenticated account identity, normalized global level and
  current channel level; plugins receive no password, hostmask, raw message or
  mutable user object. An opaque runtime origin rejects plugin-created
  invocation lookalikes at the write sink.
- Add the separate `data.quotes.write` capability and a core-owned quote write
  service. It exposes only bounded `add` and `delete` operations, derives the
  channel from the current policy, uses prepared statements and never exposes
  SQL, a database handle or schema administration.
- Preserve historical authorization deliberately: authenticated authors may
  delete their own quote, Administrators and above may delete, and the existing
  configured channel-level threshold remains authoritative. Anonymous adds
  retain anonymous attribution (stored as SQL `NULL` from MB755); duplicate
  adds are idempotent.
- Make mutations `on`-only. `observe` can execute plugin code but every write is
  suppressed by the core. No package requests the capability yet, `q` and
  `quote` remain core-owned, and MB753 activates no plugin or channel, changes
  no schema or private configuration, and performs no live-data mutation.

### mb752 — seal one misbehaving spell without closing the whole book

- Add an in-memory manual quarantine registry to each loaded API v3 package.
  An Owner can isolate one declared command, event, shared job or HTTP callback
  on one RFC1459-folded channel; the registry is hard-capped at 64 exact
  entries and both set and release operations are idempotent.
- Enforce quarantine before command, event, job and HTTP work reaches plugin
  code, then re-check it at deferred dispatch, IRC output and HTTP completion.
  Already queued work and in-flight callbacks therefore cannot escape a late
  operator decision, while unrelated resources and channels keep running.
- Add Owner-only `.plugins quarantine` / `.plugins unquarantine`, the detached
  read-only `.plugins quarantines <name>` view and a compact aggregate in
  `.plugins doctor`. An otherwise ready package with isolated resources is
  reported as `limited (quarantined_resources)`.
- Keep failure evidence and quarantine state deliberately separate. Releasing
  an entry never clears MB751 history, no failure threshold triggers an action,
  disable/enable preserves the current instance registry, and unload/reload
  discards it. MB752 adds no global disable, restart, durable state, automatic
  remediation, plugin/channel activation, private configuration or database
  change.

### mb751 — remember API v3 stumbles without opening the Chamber of Secrets

- Add one in-memory, instance-scoped failure ledger per loaded API v3 package.
  Command, event, shared-job and HTTP-callback failures enter a 16-record ring
  with a hard 128-resource state bound; successful calls reset only their
  matching consecutive-failure streak.
- Store runtime kind, bounded resource, policy channel, timestamp, streak and a
  short SHA-256 fingerprint. Raw exceptions, typed configuration, paths and
  secrets never enter detached operator reports.
- Add the read-only Partyline view `.plugins failures <name>` and a compact
  failure summary to `.plugins doctor <name>`. Partyline renders at most five
  newest records and never changes the existing `inactive`, `limited` or
  `ready` readiness decision.
- Destroy history on unload/reload and keep disable/enable history within the
  same instance. MB751 adds no reset control, automatic quarantine, package or
  channel activation, private configuration, database data or schema change.

### mb750 — light the operator's lantern inside API v3

- Add detached, read-only API v3 diagnostics for lifecycle, requested/granted/
  effective capabilities, missing grants, declared versus mounted resources,
  channel-policy counts and captured migration rollback handlers.
- Add Partyline views `.plugins doctor <name>`, `.plugins permissions <name>`
  and `.plugins why <name> <#channel>`. The last view states whether plugin
  code is blocked, shadowed or active, whether output is permitted, and whether
  a saved built-in fallback remains visible.
- Keep diagnostics available to authenticated Partyline readers without
  widening the mutation gate. No channel configuration value, plugin object,
  service handle or secret crosses the view, and no diagnosis changes lifecycle
  or policy state.
- Publish the diagnostic contract and direct tests for detached reports,
  RFC1459 channel matching, partial grants, default-off decisions and Partyline
  rendering. MB750 performs no automatic quarantine or remediation and changes
  no plugin activation, private configuration, database data or schema.

### mb749 — close the duplicate dispatch passage behind one registry

- Store executable CODE handlers for all 238 public and 94 private built-ins
  directly in `CommandRegistry`. Public and private command execution now
  resolves one source-scoped entry and calls its handler without a second
  `%command_map` or `%command_table` lookup.
- Retire both compatibility dispatch tables and their frozen allow-lists. The
  deterministic architecture inventory now verifies exact parity between the
  declarative catalogue and the registry-native public/private handler sets.
- Preserve reversible `playful-v3` and `quotes-v3` migrations without teaching
  the main dispatcher about plugins. `PluginManager` captures the eligible
  built-in handler at mount time, uses it for disabled/`off`/`observe`, and
  restores the exact previous registry entry on unload or failed mounting.
- Keep the manifest protocol string `legacy-public-fallback` stable for
  compatibility while replacing its implementation with an explicit
  `migration_fallback` registry flag. The four original direct handlers remain
  intentionally ineligible, matching pre-MB749 behavior.
- Preserve command counts, help, permissions, output, API v1/v2 behavior and
  database-backed dynamic commands. No plugin or channel is activated, and no
  private configuration, database data or schema is changed. Historical
  source-level routing sentinels now inspect the registry-native handler
  factories instead of the retired duplicate dispatch hashes.

### mb748 — move the first quote readers through a reversible Pensieve door

- Add the inactive first-party `quotes-v3` package and move only the pure-read
  `quotecount`, `topquote` and `halloffame` adapters behind the established
  `legacy-public-fallback` bridge. `off` and `observe` keep the historical
  output visible, `on` makes v3 authoritative for that channel, and unload
  restores the exact previous registry entries.
- Extend the approved count operation with a strictly validated `exact` or
  escaped literal `prefix` author match. This preserves the historical
  `quotecount <nick>` behavior without exposing SQL, a database handle or a
  caller-selected channel.
- Preserve the historical count, empty-channel and recall-ranking messages
  inside the API v3 400-byte output boundary, including UTF-8-safe excerpts
  and the existing one-to-ten result limit.
- Keep the mixed `q` and `quote` commands in the core. Their add, delete and
  recall-counter paths require a separate write capability and authorization
  milestone; MB748 adds no write operation, migration or schema change.
- Add an observe-first single-channel pilot guide plus direct rendering,
  lifecycle rollback, manifest boundary and prefix-parity tests. No package or
  channel is loaded, enabled or opted in automatically.

### mb747 — let plugins consult the quote archive through a guarded index

- Implement the first approved API v3 domain capability,
  `data.quotes.read`. Plugins may request six explicit read operations while
  the core derives the channel from the current invocation; no SQL, database
  handle, bot object or caller-selected channel crosses the boundary.
- Return immutable `QuoteRecordV3` values and bounded result sets. Identifiers,
  authors, search terms, limits and wildcard escaping are validated before a
  prepared query runs, and database failures become a neutral unavailable
  result at the plugin boundary.
- Permit reads in `observe` for parity work while keeping `off` inert. MB747
  performs no quote insert, update, delete or recall-counter increment and
  migrates no visible command yet.
- Add bounded per-operation metrics, author documentation and offline tests for
  record detachment, literal wildcard search, channel confinement, capability
  grants and policy gating. No plugin or channel is activated automatically.

### mb746 — give plugins a guarded window and a tiny notebook

- Add one core-owned asynchronous HTTPS GET service for API v3 packages.
  Requests are TLS-verified, DNS-pinned and revalidated after redirects; local
  and reserved destinations, ambient proxies, non-443 ports and non-HTTPS
  schemes are rejected. Time, body, redirect, concurrency and output bounds
  are enforced before a response reaches plugin code.
- Add per-plugin caching, bounded circuit breaking, metrics and lifecycle
  cancellation. Disable or unload cancels owned workers and invalidates late
  completions; a current channel policy is checked again before callbacks and
  IRC output.
- Introduce a namespaced repository facade backed by the existing atomic
  bot-owned JSON boundary. Detached snapshots and compare-and-swap commits
  provide short transactions without exposing a path, filehandle, database or
  arbitrary SQL to a plugin. Observe mode permits reads but suppresses writes.
- Ship `short-content-v3`, an inactive proof package whose `short` command
  reads one configured scalar from a trusted HTTPS JSON endpoint, emits one
  bounded line and records only a last value and served count. Document the
  single-channel `observe` → `on` pilot and immediate disable/unload rollback.

### mb745 — open the first reversible joke shop

- Add the first visible API v3 product package, `playful-v3`, covering `roll`,
  `flip`, `choose`, `8ball`, `morse` and `abbrev` plus one autonomous
  `quiet_magic` ritual that never requires a user reply.
- Introduce a narrowly validated `legacy-public-fallback` migration bridge.
  Disabled and `off` channels retain historical behavior; `observe` runs a
  silent v3 shadow before the visible legacy answer; `on` delegates to v3; an
  unload or failed mount restores the exact previous registry entries.
- Add capability-scoped `irc.channel_message` for job output. The core owns the
  target channel, re-checks late policy and lifecycle state, enforces the 400
  byte facade bound, and sends through the existing IRC safety path.
- Expose explicit API v3 discovery, loading and per-channel policy controls on
  the authenticated Partyline. No package is loaded at startup, no channel is
  opted in automatically, and the ritual remains disabled in typed config.
- Document a single-development-channel `observe` → `on` pilot and immediate
  rollback. Add command parity, migration restoration and autonomous-output
  policy tests without changing private configuration or the database.

### mb744 — give every plugin channel a guarded room key

- Turn API v3 `config_schema` metadata into a strict core-owned contract for
  bounded string, integer and boolean values. Defaults, required fields,
  bounds, enums, unknown properties and a 4096-byte effective configuration
  limit are validated before plugin code runs.
- Add RFC1459-casemapped per-channel `off`, `observe` and `on` policy, with
  `off` as the unconditional default. Global package enable no longer implies
  channel activation; policies may be loaded transactionally or updated and
  reset through the manager.
- Scope commands, versioned events and shared jobs to detached typed channel
  snapshots. Observe mode executes bounded handlers while suppressing IRC
  output, and late policy checks revoke queued events or delayed output after
  an operator switches the channel away from `on`.
- Extend the inert witness, machine contract, metrics, author guide and
  lifecycle coverage without activating a plugin, changing private
  configuration or touching the database. API v1/v2 behavior remains intact.

### mb743 — give plugins a clock and a safe event post

- Publish eight versioned API v3 event schemas and translate existing core
  observations into copied, field-whitelisted `EventEnvelopeV3` objects. An
  unsupported event or schema version now fails before plugin registration.
- Deliver events outside the core EventBus stack through one owned queue per
  plugin, bounded to 32 pending envelopes and batches of eight. Overflow drops
  the newest event, records the loss and cannot grow memory without bound.
- Add declarative shared jobs backed by the central scheduler. Namespaces,
  intervals, initial delays, quotas and handlers are validated fail-closed;
  load only reserves jobs, enable starts them, and disable/unload cancels them.
- Extend the inert `hello-v3` witness, machine contracts, author guide and
  lifecycle tests without enabling a plugin, changing private configuration or
  touching the database. Historical API v1/v2 dispatch remains unchanged.

### mb742 — open a capability-checked plugin doorway

- Add a strict, bounded `plugin.json` contract for API v3 packages. Discovery
  validates manifests without loading code; package paths, entrypoints, unknown
  fields, sizes, commands, aliases, events and requested capabilities all fail
  closed.
- Introduce `Mediabot::PluginContext` and a copied command invocation. API v3
  code receives neither the bot, raw command context, IRC socket nor database;
  replies and notices cross capability-checked core sinks only.
- Add explicit construct/start/stop lifecycle integration and transactional
  command mounting through the authoritative MB741 registry. Packages load
  disabled, are never part of historical AUTOLOAD and keep commands silent
  until an operator grants capabilities and enables them.
- Ship an inert `hello-v3` witness, a machine-readable v3 contract and a
  read-only v2 adapter. Existing v1/v2 runtime behavior remains unchanged.

### mb741 — give every command one front door

- Register all 238 public and 94 private built-in commands in the central
  `CommandRegistry`, including help-derived syntax, access level and description
  metadata. Built-ins and plugins now share one authoritative lookup path.
- Keep the historical public and private handler hashes as frozen
  implementation adapters only. Unknown names can no longer bypass the
  catalogue, and any adapter addition or removal fails the deterministic
  architecture inventory and contract tests.
- Preserve the four native registry handlers and all historical command
  behavior while making future commands registry-native by construction.
- Repair the two ambiguous help descriptions recorded by MB740, regenerate the
  245-command inventory and document the migration and rollback rules.

### mb740 — draw the plugin boundary before opening the next corridor

- Record the accepted core/plugin boundary and incremental API v3 direction:
  capability-scoped `PluginContext`, per-channel opt-in, versioned events and
  mediated scheduler, HTTP, storage, data and secret services. Keep IRC,
  identity, authorization, wire safety, migrations and lifecycle in the core.
- Freeze sidecar API v2 as a compatibility contract. Existing plugins remain
  supported and fail-closed, while new privileged capabilities and first-party
  product plugins move to API v3 after its executable contract lands.
- Add a deterministic source inventory covering all 245 current built-in help
  entries and their registry/public/private dispatch surfaces. Expose the two
  pre-existing unescaped-pipe help anomalies without changing IRC behavior.
- Add a tracked machine-readable v2 baseline and a contract test that compares
  events, actions and storage limits with the runtime, preventing documentation
  drift.

### mb739 — give quiet channels an autonomous comic pulse

- Replace new Fork and Mosaic selection with two response-free long-silence
  families: `aside` drops a dry, self-contained observation and `micro_scene`
  stages a compact one-line visual gag. Both work for a genuine solo audience,
  require no vote or special reply syntax, and preserve the adaptive audience,
  flood, game, shared-budget and late-generation gates.
- Expand `SparkAction` with `afterglow`, an ordinary-message epilogue that can
  turn recent conversation into a mock incident report, suspicious consequence
  or deadpan final status. It alternates with CTCP `stage_cue`, uses the same
  separate channel/process authorization and consumes the same cooldown.
- Mark Fork and Mosaic as retired, non-selectable compatibility families so a
  stale in-memory event can still be decoded safely but no new round can start.
- Add `main.WIT_IGNORE_NICKS`, defaulting to `Coin` in the sample configuration.
  Matching follows the IRC casemap; ignored automation cannot trigger Wit or
  Quip and never enters their bounded context.
- Extend metadata-only diagnostics, guarded sending, documentation and offline
  coverage for the new repertoire without logging prompts or generated text.

### mb738 — align achievements with channel civil time and durable evidence

- Add an explicit IANA timezone to every channel, editable by authenticated
  channel administrators through `!chanset`. Pin application MariaDB sessions
  to UTC, convert historical message timestamps into the channel timezone and
  keep daylight-saving transitions correct.
- Evaluate Night Owl and Early Bird only from a message in the matching local
  band. Reconcile their unlocks and progress when a channel timezone changes,
  while preserving every unrelated achievement.
- Make activity streaks use the same local calendar, keep Gift Giver durable
  across restarts, measure Trivia Sniper with a high-resolution inclusive
  two-second boundary and reject malformed achievement observations.
- Document the complete evidence model, migration, MariaDB timezone-table
  prerequisite and operator checks.

### mb737 — render compact AI answers natively for IRC

- Route successful `tellme`/`chatgpt`, `ai`/`claude` and `gemini` answers
  through one provider-neutral presentation boundary. Compact Markdown
  paragraphs, headings, lists, quotes, tables, links and fenced code before
  converting emphasis to IRC bold, italic and underline only.
- Enforce at most two `PRIVMSG` lines and the existing 400-byte UTF-8 payload
  budget even when an upgraded instance still carries the former four-line or
  450-byte settings. Rebalance styles independently on each line and add a
  bounded plain ellipsis when content must be truncated.
- Add `chatgpt` as a public alias for `tellme` and `claude` as a public/private
  alias for `ai`, without changing the existing `+chatGPT`, `+Claude` or
  `+Gemini` channel gates. Keep Partyline callbacks on their established plain
  text path and render cached Claude answers exactly like fresh ones.
- Append a compact IRC delivery instruction to every provider system prompt,
  reduce new-install defaults and OpenAI profiles to two lines, and stop
  recording raw model answers in the OpenAI debug log.

### mb736 — serve private URL creation behind teuk.org HTTPS

- Add a loopback-only Python/Waitress service in `contrib/shorturl`, with
  immutable public redirects, idempotent SQLite mappings and random
  non-sequential identifiers. Apache exposes only `/shorturl/` on the existing
  HTTPS virtual host.
- Restrict link creation to independent, revocable 256-bit bearer tokens for
  Mediabot instances. Store only token hashes server-side, rate-limit each
  instance and keep destination URLs and credentials out of application logs.
- Route RSS polling, manual RSS display and interactive news through one
  generic client with a shared cache and failure circuit. Any configuration,
  transport or response error preserves the exact original URL; unconfigured
  existing installations retain the mb735 TinyURL compatibility fallback.
- Bound service readiness and Apache request framing, and provide a secret-safe
  HTTPS verifier for anonymous rejection, authenticated creation and exact
  redirect destination binding before an instance is promoted.
- Treat `HTTP::Tiny`'s synthetic status 599 as a local transport failure with a
  five-minute circuit, rather than reporting it as an HTTP backend outage.

### mb735 — keep TinyURL exhaustion from flooding news workers

- Share successful TinyURL mappings between isolated RSS, `rss show`,
  `rss probe` and interactive news workers through a private atomic cache next
  to the instance configuration.
- Distinguish the account link-creation limit (`HTTP 422`) from request rate
  limiting (`HTTP 429`), then open a shared bounded circuit instead of retrying
  once per article and worker. Cached aliases remain usable while new links
  fall back to their exact original URL.
- Emit secret-free operator diagnostics on the first failure, bounded reminders
  and recovery. A missing key keeps the existing no-request fallback.

### mb734 — prepare reliable radio requests and shared audio storage

- Fetch CI dependencies through an explicit HTTPS CPAN mirror; retry Debian 13
  dependency installation at most three times with fresh download/build state,
  retaining installed modules and exposing the failed build log.

- Compact radio confirmations to `[+N]` and queue previews to `[LIVE]` / `[N]`
  in both languages, retaining the existing public/NOTICE limits and `song`.
- Reuse optional YouTube view counts from existing search/download responses
  and validated cache sidecars, without extra lookups or audio downloads.
  Preserve these observations per job; omit unavailable counters on older tracks.
- Remove a repeated artist prefix from display-only combined credits while
  preserving collaborators, song versions, catalogue rows and audio metadata.

- Refine radio confirmations and queue views with red/orange accents and
  native client text, preserving the existing `song` display. Keep one bounded
  IRC line and the same public/NOTICE output budget.
- Include the selected YouTube replay link, measured MP3 duration when known,
  and central MP3 ID in acknowledged additions. Persist optional details in
  the private job ledger, without extra network/audio probes or media edits.

- Rank bounded text-play candidates by musical relevance; prefer official
  labels and reject unsolicited covers, lessons and speed edits. Explicit
  versions remain supported; selection does not certify the audio itself.
- Add authenticated Master+ `deltrack <central id_mp3>`: archive and withdraw
  the exact central row, durably block video/path reuse, keep active audio
  intact, and handle SQL failures and repeated requests without broad deletion.
- Verify selected-source nextsong against direct request-queue skip, empty
  queue and playlist fallback behavior; retain Administrator+ and live protection.

- Show acknowledged additions with their observed position, using compact
  radio formatting. Persist rank receipts privately; missing or changing queue
  readback never retries an acknowledged push or invents playback.
- Show Icecast's current title and three pending tracks in one bounded line.
  Share one public queue view per channel/minute across aliases and callers,
  and a 15-second public gap with addition confirmations; fall back to NOTICE.
  Keep preparations/errors private and bound repeat consultations.

- Remove repeated artist prefixes consistently from radio confirmations,
  pending queue labels and Liquidsoap metadata, including cached tracks.
  Keep recording/version suffixes and existing catalogue/audio files.
- Add `queue` as a shared-queue alias on `+Radio`; remote clients must
  update to the published shared-queue commands instead of using local telnet.

- Add artist/title input to public `play` through the central radio API:
  bounded YouTube search, durable video selection before downloading, and
  the existing catalogue, metadata, shared budget and duplicate checks.
  Keep `rplay` as random selection among matching catalogue entries; no
  client configuration change for instances already using the HTTP API.

- Stop a downloaded request before queue submission when its MP3 catalogue
  write fails, including database exceptions; retain the file for recovery.
- Parse the first complete Liquidsoap END frame, reject server errors and
  require a numeric request ID for push acknowledgements. A TCP exchange
  alone is no longer reported as a successful queue operation.
- Bound response reads and cover incomplete/error replies, legacy errors,
  request IDs, database failures and successful ordering with regression tests.
- Add opt-in 0640 group readability for new MP3s inside the configured incoming
  directory, rejecting symlinks, shared inodes and paths outside that directory.
- Add default-off `+Radio`: all channel participants can request a YouTube
  track with `play`, or a random artist/title match with `rplay`.
- Centralize downloads, catalogue ownership, rate limits and durable request
  IDs in a local authenticated HTTP service; remote clients use HTTPS and
  separate revocable tokens. No SSH transport or public Liquidsoap control.
- Register MP3 metadata before queue submission, preserve uncertain pushes
  across restarts, bound downloads, and keep preparation/errors in NOTICE.
- Keep administrative controls restricted. Activation and an actual audio
  acceptance test remain operator steps; neither stream is reconfigured.
- Allow a corrected catalogue search five seconds after an empty result;
  report the actual remaining cooldown separately from a full queue. Distinguish
  absent catalogue rows from rejected audio files, with private diagnostic codes.
- Document HTTPS stream/admin access under a proxy prefix, including HTML links
  and playlists, without exposing the Liquidsoap control socket.
- Classify downloader failures without exposing stderr or session material;
  pause only new downloads after YouTube authentication/rate-limit failures,
  retaining the pause in the private ledger while cached requests keep working.
- Deduplicate resolved tracks across `play`, `rplay` and instances, including
  lost queue acknowledgements and restarts. Preserve the existing request IDs
  and history; no MariaDB schema or grant change is involved.
- Bound catalogue scanning and metadata reads, restrict audio probing to local
  MP3 files, fingerprint new cached downloads, and terminate subprocess groups
  even when the original downloader process has already exited.

- Bind catalogue artist/title to each Liquidsoap request, including existing
  MP3s without embedded tags. Quote metadata as literal text, preserve audio
  fingerprints, and keep now-playing tied to Icecast playback.
- Connect `radioqueue` and `nextsong` on `+Radio` to the central API for all
  participants and instances, with bounded public/private responses. Observe the actual
  waiting queue separately from preparing jobs and Icecast's current title;
  bound and cache reads without exposing paths, identities or private history.

- Adapt successful radio request cooldowns to the shared waiting/preparation
  load (5–90 seconds), retaining conservative failures and duplicate protection.
- Restrict `nextsong` to authenticated Administrator+, advance only the selected
  Liquidsoap source and announce the confirmed queue/global-playlist title.
  Durable skip receipts, track-generation checks and live-input refusal prevent
  duplicate skips and preserve the selected radio's priority policy.

### mb733 — respect EpiKnet service authority while keeping Fullop

- Recognize the exact `Cronos!services@olympe.epiknet.org` identity on EpiKnet
  as network-service authority. BotServ FANTASY moderation, unbans and rank
  grants now succeed without a corrective mode, public warning or service ban.
- Replace the initial rank-only repair with a service boundary that also
  covers `!kb`: BotServ checks its own network access and does not depend on
  Mediabot having stored a matching ban in the previous five seconds.
- Preserve Fullop auto-op, authentication checks and sanctions against
  unprivileged human restrictions. Spoofed service prefixes and other networks
  gain no exemption; explicitly configured relays keep their one-shot tokens.
- Add debug decisions and regression cases for independent/repeated BotServ
  bans, unbans, reconnects, rank grants, impersonation and ordinary-op abuse.
  No chanset, private configuration or stored-ban change is required.

### mb732 — let Quip read the room without adding another voice

- Add default-off `+Quip`, with incisive contextual humor through the existing
  provider-neutral `auto` AI client. There is no canned reply fallback.
- Share one per-channel request interval, inflight slot, flood guard and sender
  between Wit and Quip. Enabling both requests one appropriate tone in one call.
- Require a recent exchange before Quip: eight bounded lines within five
  minutes, at least three lines from two people, and room for human conversation.
  Commands, known bots and recent bot output suppress interruptions.
- Discard Quip/mixed replies when the room changes, the request ages beyond
  30 seconds, the selected chansets are removed, a game/Spark event takes over,
  or the IRC generation changes. Wit/Quip output blocked by antiflood is dropped
  rather than queued for a later, context-free delivery.
- Reuse `WIT_SEND_ARMED` as the shared master switch. The migration only
  registers Quip; enabling a channel remains an explicit operator action.
- Keep recent context in bounded memory with per-request speaker labels;
  new diagnostics contain decisions and provider metadata, not conversation text.

### mb731 — open 3.6 development without rewriting the 3.5 release

- Separated the moving source identity from the published release identity:
  `VERSION` now follows `3.6dev-YYYYMMDD_HHMMSS`, while the public stable
  release, tag, release notes and frozen acceptance evidence remain 3.5.
- Extended the Debian 13 gate so a 3.6 development checkout is packaged as a
  non-publishable 3.7 rehearsal. The existing 3.4-to-3.5 rehearsal and exact
  stable-3.5 paths remain available and distinct.
- Updated the release and presentation contracts to verify the active 3.6
  development line without weakening their assertions about stable 3.5.

## mb646 — achievements survive restarts and updates in MariaDB

- Achievements no longer depend on the release-local JSON file once the new DB
  migration is installed. Unlocks and progress are written through to MariaDB.
- Added durable per-channel achievement profiles plus IRC identity aliases. The
  resolver uses the live `(nick, user@host, channel)` tuple conservatively:
  exact triplets first, registered USER id as authoritative proof, exact
  user@host across nick changes, then same-nick aliases only when ident or host
  still matches.
- Existing `var/achievements.json` state is imported once and preserved as a
  `.migrated-<timestamp>` backup. Older deployments that have not applied the
  schema migration retain the JSON fallback instead of losing achievements.
- Message-derived thresholds (`msg_count`, night/early hour bands and
  `polyphony`) aggregate the durable profile's known aliases, so a nick change
  does not reset long-running merit back to zero.
- The updater preserves the legacy JSON during the transition, and startup can
  recover history from the current deployment family's archives: both numeric
  `<root>.NNN` and timestamped `<root>.old.YYYYMMDD_HHMMSS` layouts are
  supported without scanning a sibling bot family under the same Unix home.
- Dashboard and leaderboard code now consume achievement storage through public
  methods instead of reaching into the module's internal hash representation.

## [3.5] — 2026-09-06

### mb730 — bind every news link to its article again

- Removed all use of TinyURL's retired anonymous `api-create.php` endpoint.
  On 8 September it began returning the same syntactically valid alias for
  unrelated destinations, which defeated the previous shape-only response
  validation and made distinct RSS headlines point to one unrelated page.
- RSS polling, `rss probe`, `rss show` and the interactive news command now use
  TinyURL's authenticated `POST /create` API only when `tinyurl.API_KEY` is
  configured. Without a token, on timeout, on malformed JSON or when TinyURL's
  returned destination differs from the submitted article, presentation falls
  back to that exact original article URL.
- The token stays in the authorization header, ambient proxy variables are
  neutralized before the HTTP client is constructed, and regression coverage
  exercises two different articles plus the observed wrong-destination class.

### mb728 — present the real 3.5 architecture on GitHub

- Reworked the repository front page around the released 3.5 runtime, with a
  faithful architecture diagram and a 1280×640 social preview instead of a
  fictional application screen.
- Kept CI badges bound to the real GitHub workflows and distinguished frozen
  3.5 release evidence from rolling coverage claims.
- Documented the actual boundaries between the IRC event loop, per-channel
  policy, MariaDB memory, Hailo, opt-in Gemini, mbweb and Prometheus without
  changing runtime behaviour or moving the stable `3.5` tag.

### mb727 — seal the 3.5 release

- Recorded the operator's explicit stable-release decision after the exact
  candidate passed the complete CI suite and the Debian 13 archive-based fresh
  installation, 3.3 upgrade, rollback and deterministic reapplication gate.
- Bound the release transaction to one final visible full suite, the security
  invariant audit, startup integrity, a stable `VERSION=3.5` commit, successful
  CI, an annotated `3.5` tag and deterministic SHA-256/SHA-512 artifacts.
- Kept production deployment separate from source publication. MB727 neither
  changes a live IRC service or database nor claims that operator-managed
  MB719, FULL01 or MB722 rollout work has been performed.

### mb725 — exercise the exact candidate and prove the Debian 13 upgrade rollback

- Changed the Debian 13 gate from checkout-oriented installation to the exact
  non-publishable 3.5 rehearsal archive built from the tested commit. The job
  verifies both checksum manifests and compressed formats, extracts a tree
  without Git metadata, and uses that tree for dependencies, fresh
  configuration, database installation, systemd installation and contracts.
- Extended the representative stable-3.3 database upgrade with a private,
  deterministic logical dump. CI applies the ordered migrations, restores the
  pre-upgrade database byte for byte, confirms that the expected old drift has
  returned, then reapplies the same migrations and compares the two final dumps.
- Kept the gate disposable and non-publishing. It changes no live service,
  production database, grant, stable version or release tag.

### mb726 — require an explicit release identity

- Removed the stale implicit `3.3` version and ref from the public artifact
  builder. Release packaging now requires both `--version` and `--ref`, while
  retaining the exact committed-ref, clean-tree and archive-content guards.
- Reworked the release procedure around reviewed shell variables for the
  intended 3.5 identity without declaring 3.5 stable before the final gate.
- Added a non-publishable candidate rehearsal that builds all six artifacts
  twice, compares them byte for byte and verifies both checksum manifests. Its
  archive identity includes `rehearsal` and the exact source commit.
- Removed the obsolete remote updater that bypassed the supported atomic
  deployment, systemd lifecycle and private-credential boundaries. Release
  archives now reject that path if it is accidentally reintroduced.
- Aligned release, installation, database, update and systemd documentation on
  one explicit authority per boundary, including Debian 13 MariaDB socket
  administration without credentials in process arguments.
- Refreshed the canonical mbweb lock beyond the current `mysql2` and `qs`
  advisory ranges, and raised the deployment audit floor from high to moderate
  so the three Dependabot findings cannot silently re-enter a candidate.

### mb719 source prerequisite — align the quote storage contract

- Aligned the fresh schema and upgrade path with the 512-character quote limit
  already enforced by `Mediabot::Quotes`; the former `VARCHAR(255)` definition
  could reject input that the application had accepted.
- Added a replay-safe migration that widens known legacy quote columns without
  changing rows and fails closed rather than narrowing an unexpected column.
- Extended the read-only Doctor migration inventory to recognize bounded
  `MODIFY COLUMN` effects while strict schema drift remains the type authority.
- Kept MB719 production reconciliation open: this source correction performs
  no live database or service mutation.

### Debian 13 CI — preserve fractional timestamp expressions in schema drift checks

- Fixed the Debian 13 fresh-install gate for `MBWEB_SESSION.updated_at` by
  preserving MariaDB `CURRENT_TIMESTAMP(3)` metadata as an SQL expression
  instead of normalizing it into the string literal `'current_timestamp(3)'`.
- Added focused coverage for fractional timestamp defaults and update clauses,
  while proving that genuinely quoted timestamp-looking values remain distinct.

### mb724 — exercise the cross-cutting 3.5 security contract

- Expanded `tools/security_audit.pl` from the 14 checks of the 7 historical B3
  axes to 37 fail-closed invariants over 16 axes. The added surface covers
  bounded workers and scripts, provider-neutral AI transport, Hailo brain
  isolation and fallback, aggregate-only observability, privileged interfaces,
  systemd identities, restore/archive boundaries, mbweb and read-only database
  diagnosis.
- Corrected the obsolete TLS documentation: verified TLS is the shared default;
  the single explicit Icecast compatibility exception remains bounded and
  audited.
- Kept the audit source-only and credential-free, then exercised its operational
  boundaries read-only over the supported deployment and the exact MB723-D
  restore evidence. No service, database, grant, Git, VERSION or remote mutation
  and no full suite or publication decision are implied.

### mb723 — return mbweb to the 3.5 supported-candidate path

- Completed MB723-D and accepted mbweb into the supported 3.5 surface. The
  canonical installer now stages only cleaned `contrib/mbweb` content, runs
  `npm ci --omit=dev` from the committed lock, records a high-severity
  dependency audit and activates only after a private recoverable backup.
  Candidate permissions are normalized explicitly, and every declared
  production dependency is loaded as the `mediabot` service identity before
  the live service is stopped and again from the installed runtime.
  Canonical-runtime drift uses content checksums while excluding the deliberate
  owner, group and mode transformation; rollback baselines remain metadata-exact.
- Added a hardened systemd unit with restart-rate limits, a read-only
  application tree and no persistent writable filesystem path. The reverse
  proxy contract keeps the listener on loopback and fixes both forwarded HTTPS
  and base-path headers.
- Rehearsed update, health verification and rollback on the isolated mbweb
  deployment while preserving its private environment, database grants and all
  IRC service states. MB724 is now the next cross-cutting release gate.
- Completed the MB723-C read-only development pilot gate. Channel detail and
  JSON views now expose the exact opt-in state of accepted Hailo, Gemini,
  Spark and Fullop capabilities without adding a web control plane.
- Exercised the real HTTPS reverse-proxy base path with an authenticated Owner
  session: login rotation, dashboard, profile, network, channels and channel
  detail, users, commands, quotes, radio, metrics, diagnostics, Partyline and
  protected POST logout all produced bounded route evidence.
- Applied the session migration through the local administrator path and ran
  mbweb with a dedicated local database identity. Its grants are SELECT-only
  on the explicit console read surface plus SELECT/INSERT/UPDATE/DELETE on
  `MBWEB_SESSION`; it has no schema, grant or server-administration authority.
- Kept the IRC services, private Mediabot configuration and channel policy
  unchanged while updating only the isolated mbweb pilot. MB723-D packaging,
  update and rollback promotion remains open.
- Completed the MB723-B request-security source gate. Production now refuses
  the default in-memory session store and non-loopback binding, while the
  dedicated MariaDB store uses explicit expiry, indexed cleanup, one bounded
  reconnect retry and no memory fallback.
- Centralized session-bound CSRF enforcement across every unsafe HTTP method,
  converted logout and Owner cache clearing to auditable POST actions, rotated
  the session and CSRF token after login, and removed cache mutation from GET
  navigation.
- Bounded login throttling to 2048 source entries with pruning and non-blocking
  housekeeping. Runtime failures now log fixed descriptors without raw errors,
  URLs, query contents, cookies, credentials or private upstream payloads.
- Capped form and JSON bodies, server-side session expiry and cleanup batches,
  made Owner maintenance refresh authorization fail closed, and close runtime
  resources when readiness or listener startup fails.
- Added the optional `MBWEB_SESSION` migration and documented a dedicated
  least-privileged database identity: read-only application tables plus
  session-table SELECT/INSERT/UPDATE/DELETE, with no schema administration.
- Completed the MB723-A deterministic application baseline with a first-class
  `npm test` lane that requires no credentials, network access, installed Node
  dependencies or live database. It covers configuration, authentication,
  session normalization, authorization, request and SQL bounds, repository
  outcomes, HTTP error boundaries, upstream size/time limits and lifecycle.
- Split pure policy from runtime adapters so focused tests exercise the same
  production decisions without starting Express or opening a listener. Normal
  `node app.js` startup remains unchanged, while listener failures now reject
  deterministically and SIGINT/SIGTERM close HTTP and database resources once.
- Replaced the former binary supported-versus-experimental decision with four
  explicit promotion gates: deterministic tests, session and request security,
  a read-only development pilot, and production-grade packaging with rollback.
- Kept mbweb outside the supported boundary until every gate has evidence. A
  failed gate must produce an explicit experimental exclusion; it cannot be
  hidden inside the later convergence window.
- Moved supported-instance convergence after mbweb qualification and the
  cross-cutting security gate. The seven-day observation window can therefore
  cover the complete accepted 3.5 surface instead of an incomplete baseline.
- Reserved fresh Debian 13 installation and representative 3.3-to-3.5 upgrade
  rehearsal as the final technical gate before the explicit release decision.

### FULL01 — guarded open-op channels with `+Fullop`

- Added the opt-in `+Fullop` chanset. Every joiner is opped, and enabling the
  policy immediately sweeps the current channel nicklist.
- Unauthorized join or speech restrictions are reversed before their actor is
  banned and kicked for ten minutes with the fixed message
  `hey ho, c'est pas le genre de la maison`. Ordinary kicks remain allowed.
- Exceptions require an authenticated global Administrator or channel access
  75+. Server-origin changes, Mediabot corrections and narrow configured
  service masks are trusted; nickname text alone grants nothing.
- MODE parsing now follows live IRC `ISUPPORT` and channel-mode snapshots, so
  status `+q` is not confused with quiet `+q`, parameter modes can be restored,
  and op sweeps respect each server's advertised batching limit.
- Added an idempotent migration that registers `Fullop` without enabling it on
  any channel, plus bounded aggregate correction and sanction metrics.
- Made the ten-minute expiry fail closed: Mediabot never emits an IRC ban
  unless its durable expiry row exists; a storage failure still reverses the
  restriction and kicks the actor without leaving an unmanaged ban behind.
- When a durable ban already covers the actor, Fullop now reuses its exact
  stored mask so the expiry worker cannot remove one mask while leaving a
  second, untracked IRC ban behind.
- Added a target-bound service delegation for network bots that mirror an
  authorized public ban command. The built-in EpiK Cronos identity may emit
  one matching `+b` within five seconds, but receives no general Fullop
  privilege; unrelated restrictions still follow the normal reversal and
  sanction path.

### mb721 — welcome Google Gemini behind an opt-in channel gate

- Added Google Gemini as a native third provider behind `Mediabot::AI::Client`.
  Explicit `gemini` requests never cross to Anthropic or OpenAI; `auto` keeps
  its compatibility order and considers Gemini only after both existing
  providers.
- Added the opt-in public `!gemini <prompt>` command with a strict `+Gemini`
  channel gate, asynchronous provider work, bounded prompt/output, per-user
  rate limiting, per-conversation serialization and aggregate metrics.
- Gemini credentials remain in the private `gemini.API_KEY` configuration
  namespace. Authentication uses the `x-goog-api-key` header, never a URL,
  request object, log entry or committed file.
- Gemini 3.8 thinking is explicitly bounded to `LOW` by default for responsive
  IRC use. Its default generation ceiling is 1024 tokens so internal thinking
  does not routinely consume all room for visible text.
- Successful HTTP envelopes without visible text now retain only structural
  diagnostics (`finishReason`, token counts and part counts); prompt, thought
  text, response text, headers and credentials never enter that evidence.
- Added an idempotent data-only migration that registers `Gemini` without
  enabling it on any channel.
- Qualified the provider with a bounded live development smoke and an opt-in
  IRC channel pilot while leaving production and all other channels unchanged.


### mb720 — isolate Hailo training and define its constrained post-editor

- Replaced the single writable Hailo store with a bounded registry of private
  per-channel brains keyed by network and RFC1459 channel identity. Existing
  training remains available as a first-use seed, while channels learn and
  diverge independently.
- Split generation from learning so a reply always comes from the channel's
  prior training and the triggering line is learned only afterwards. Added an
  explicit save boundary, bounded-memory eviction and updater preservation for
  the channel-brain tree.
- Added the provider-neutral, language-aware post-editor foundation. Its
  request treats the Hailo draft as the creative anchor, uses a small sanitized
  context, and falls back to the original candidate on provider failure,
  malformed output or excessive rewriting.
- Recorded the remaining delivery boundary: message normalization, nickname
  placeholders, independent learn/reply/chatter policy, bounded cooldown and
  queue controls, asynchronous provider wiring, aggregate metrics and a
  development pilot are required before the 3.5 gate can close.
- Added `HAILO_IGNORE_NICKS` as a reloadable, comma-separated IRC-casemapped
  exclusion list. One shared ingress decision now keeps configured ignored
  nicks, known bots and Mediabot's own echoed output out of Hailo context,
  activity accounting, replies and learning, including RSS announcements.
- Preserved the historical canonical-channel contract by keeping Hailo's
  private policy cache under an explicit `channel_states` namespace. Extended
  Doctor's read-only migration model to verify both guarded `+Hailo` policy
  inheritances instead of treating their idempotent `CHANNEL_SET` propagation
  as an unknown durable mutation.


### mb718 — turn the Debian 13 evidence into an explicit 3.5 release path

- Added a living 3.5 roadmap that separates completed Debian 13 and database
  rehearsal evidence from the remaining production release gates.
- Made database administration a host prerequisite: the application account
  remains least-privileged and must never receive schema-administration rights
  to compensate for a broken local administrator login.
- Recorded the required boundary between the successful disposable-clone
  rehearsal and any future production schema reconciliation. Production work
  remains separately reviewed, backed up, confirmed and reversible.
- Kept the project on `3.4dev` until an explicit release decision and retained
  the single-full policy: targeted and fast lanes during development, one full
  suite only when the corresponding commit is actually imminent.


### mb714 — measure the ScriptRunner deadline at its execution boundary

- Removed a load-sensitive full-suite failure from the large-stdin timeout
  regression test. The deliberately expensive JSON plan is now prepared before
  timing, and the assertion no longer treats its mandatory validation cost as
  subprocess deadline overrun.
- Kept the production timeout and non-blocking write path unchanged. The test
  still uses the full 2.1 MB payload and proves timeout classification, a
  ten-second total guard, bounded termination and a healthy subsequent call.


### mb712 — freeze one coherent observation for mood

- Captured a database-native `CHANNEL_LOG` boundary before `!mood` emits any
  IRC response, then reused its insertion ceiling, timestamp and day across the
  sentiment, top-talker and peak-hour queries.
- Prevented the command's own output from inflating `driven by` and `peak
  today`, including when incoming and outgoing rows share the same one-second
  database timestamp.
- Collected every optional pulse value before the first response while keeping
  its best-effort failure boundary and the existing cooldown behavior.


### mb711 — let mood accept both MariaDB text representations

- Fixed `!mood` when DBD::MariaDB returns `CHANNEL_LOG.publictext` as an
  already-decoded Perl character string. The emoji scan now preserves that
  representation instead of passing it through `Encode::decode` a second time
  and raising a `Wide character` exception.
- Kept compatibility with deployments that still return UTF-8 octets: only
  unflagged input is decoded, using the existing tolerant boundary.
- Added a focused runtime regression test covering both representations and
  requiring the normal mood and top-emoji output in each case.


### mb710 — teach Reanimator to measure a conversation before joining it

- Added a metadata-only audience model shared by the Spark revival and
  momentum lanes. It reports a recency-weighted effective audience, speaker
  dominance, human line rate and bot pressure without exposing message text or
  nicknames at the policy boundary.
- Split the tiny provider-context window from a larger bounded activity window,
  so audience measurement is no longer capped by the eight-to-twelve lines
  useful to generation.
- Reused the generic `main.BOT_NICKS` configuration for conversational identity.
  Known automation and command traffic no longer inflate human participation;
  they create pressure that postpones unsolicited Spark work instead.
- Aligned Spark with the enabled one-letter command trigger and passed the same
  bot classification into Wit. The provider context now retains the newest
  eight clean lines rather than silently dropping the freshest four.
- Added one centralized audience policy with `empty`, `solo`, `small`, `social`
  and `crowded` regimes. Operator pacing values remain reviewed baselines;
  effective audience, participation balance and human cadence scale them in a
  deterministic, testable way.
- A solo participant may now receive only a rare contextual Reaction or
  Callback after twice the normal silence. Small rooms remain patient, while a
  balanced crowded room recognizes shorter pauses and makes collaborative
  events more available without lowering its activity evidence threshold.
- Spark revival and SparkAction now consume one channel pacing budget. A
  delivered momentum action blocks the revival lane too, closing the former
  asymmetric path to two unsolicited interventions from separate lanes.
- Added Flash Mosaic, a short collective event whose visible target scales from
  two to four voices with the measured audience. It accepts exactly one
  explicit `+word` from each distinct nick; ordinary conversation is never
  collected, scored or mistaken for participation.
- Mosaic opening is local and deterministic, while its single closing payoff
  uses the existing provider-neutral generation boundary. Words are ephemeral,
  contributor identities never enter the prompt, and diagnostics remain
  metadata-only.
- Calibrated the momentum gate against two anonymized channel histories. Raw
  nick count can no longer override an effective `solo` classification, so a
  dominant speaker plus an occasional second voice cannot summon an ambient
  action; the rare long-silence contextual revival remains available.


### mb709 — give Spark a separate momentum lane for real channel actions

- Added default-off `+SparkAction` as a second channel opt-in. It never replaces
  `+Spark`: future active micro-events require both capabilities, while existing
  ambient Spark behavior remains under `+Spark` alone.
- Added a pure momentum policy for recent multi-human activity followed by a
  short breathing pause. It is structurally separate from the existing
  long-silence revival lane and remains metadata-only in this foundation round.
- Added bounded observer activity summaries containing only counts and timing:
  no message text or nickname is exposed by the momentum decision boundary.
- Corrected Spark participation semantics. Fork and Portal keep explicit reply
  contracts; Callback, Reaction and source-backed stories now close as
  `delivered` immediately after transport and can no longer treat an unrelated
  later channel line as participation or reset the interactive miss streak.
- Added dry-run-only runtime wiring and metadata diagnostics for the momentum
  lane. No active-action selector, generated action, IRC action delivery, live
  database migration, channel opt-in or service restart occurs in this round.
- Added the first active momentum family, `stage_cue`: a short contextual IRC
  action performed only by Mediabot, never aimed at a participant. Its prompt
  rejects questions, commands, games, scoring, rewards and weak hooks.
- Added a dedicated default-off `SPARK_ACTION_SEND_ARMED` process gate and
  action cooldown. Public speech revokes in-flight generation, while channel
  opt-ins, both process arms, live IRC truth, flood, game, Wit and generation
  state are re-authorized immediately before delivery.
- Hardened action framing at the sender boundary. Provider output remains a
  plain body; control characters, `/me`, CTCP and protocol-shaped text fail
  closed before the sender constructs one bounded CTCP ACTION frame. Logs keep
  metadata only and successful ambient cues close as `delivered`.


### mb708 — make Spark behave more like an IRC regular than a poll bot

- Added a contextual `reaction` Spark family that can make one precise, bounded
  observation about recent channel conversation and explicitly declines weak
  hooks with `NO_SPARK`; no reply syntax is required.
- Reworked deterministic event selection into a context-aware weighted schedule:
  Reaction and Callback lead when useful recent context and AI are available,
  Fork remains a regular but non-dominant option, Portal stays occasional, and
  VDM remains a rare +VDM-only source-backed variation.
- Tightened generation prompts: Callback must revive a concrete recent hook,
  while Fork may no longer frame named participants as opponents or fall back to
  the lazy “who is right?” pattern.
- Completed Portal as a real collaborative event: it accepts one bounded input
  from each of three distinct humans, closes immediately at three, or uses two
  at the 75-second deadline. Commands, bot traffic and duplicate contributors
  are ignored; contribution text is ephemeral and contributor nicks never cross
  the provider boundary.
- Added one same-channel, same-generation Portal continuation for its closing
  payoff. It is single-use and time-bounded, while the normal 120-second pacing,
  kill switch, flood, live IRC, game/Wit and generation gates remain
  authoritative. No database, schema, chanset or configuration change is
  required.


### mb707 — bring DansTonChat / BashFR back as a native async command

- Added native `!dtc` and `!bashfr` aliases behind the opt-in `+DansTonChat`
  chanset, covering random quotes, numeric IDs and text search.
- Reimplemented the useful behavior of the historical Tcl script in Perl: bounded
  HTML parsing, DuckDuckGo narrow/lite search with DansTonChat fallback, ten-line
  IRC output limits and the established `[ID]` quote color charter.
- Runs network work through Mediabot's command worker path so HTTP never blocks
  the IRC event loop; no Eggdrop/Tcl runtime dependency is introduced.



### mb706 — make Spark Fork choices real and fix IRC glyph rendering

- Replaced Spark's source-literal lightning, em-dash and middle-dot separators
  with explicit Unicode code points so IRC output no longer degrades into
  mojibake on production instances.
- Made active `fork` events recognize only `A` or `B` (case-insensitive) while
  their event window is still live; ordinary channel conversation is no longer
  falsely counted as a Fork choice.
- Added a compact visible acknowledgement (`⚡ nick → A|B`) after a valid choice
  and metadata-only diagnostics for the selected branch and acknowledgement
  result. Portal, Callback, VDM, AI providers, schema and configuration remain
  unchanged.


### mb705 — shorten the Apple Music badge with a portable Command symbol

- Changed the canonical IRC Apple Music badge from `[AppleMusic]` to
  `[⌘Music]`, using standard Unicode U+2318 rather than Apple's private-use
  U+F8FF glyph. The Perl runtime source uses `\x{2318}` explicitly.
- Kept the `AppleMusic` chanset name, lookup/fallback behavior, asynchronous
  execution, URL cache, badge colors and mandatory IRC reset unchanged.
- Updated the existing badge, rich-output and asynchronous Apple Music
  regression contracts; no parallel or instance-specific rendering path was
  introduced.


### mb704 — establish the opt-in +VDM contract before any network/runtime wiring

- Registered default-off `VDM` as canonical chanset id 26 in the fresh schema
  and added idempotent data-only migration `20260827_vdm_chanset.sql`. The
  migration creates no `CHANNEL_SET` row, so existing channels remain opted out.
- Added pure `Mediabot::VDM` policy/formatting foundations with no HTTP, database,
  scheduler or IRC transport side effects. Manual VDM requires `+VDM`; future
  Spark-assisted VDM requires both `+Spark` and `+VDM`.
- Pointed the source contract at the current official VDM article feed
  `https://www.viedemerde.fr/feeds/articles`, while keeping source retrieval for
  the next asynchronous round.
- Preserved the historical IRC presentation contract: bold numeric story id
  (foreground 1/background 15), story foreground 0/background 14, one line,
  final reset, 350 visible-character ceiling, and a 120-second immediate-repeat
  window reserved for the runtime state layer.
- The formatter rejects malformed ids, control-bearing/multiline payloads,
  over-budget output and stories without their source `VDM` closing marker
  rather than silently rewriting source content.
- Added regression contracts 967–969 for schema/migration parity, exact
  manual-vs-Spark authorization semantics, official-source constants, item-id
  extraction and IRC formatting boundaries. No live database migration,
  command registration, HTTP fetch or IRC emission is performed in MB704-A.

- MB704-B adds a dedicated VDM source/parser boundary on top of the existing
  hardened RSS transport. `Mediabot::RSS::Fetcher` now accepts an optional
  injected parser while preserving the default RSS/Atom parser for every
  existing caller; transport still owns URL validation, DNS pinning, redirects,
  byte limits and character decoding.
- Added `Mediabot::VDM::Source` to extract numeric VDM ids and clean published
  story text from RSS/Atom entries, reject malformed/control-bearing/over-budget
  entries, and expose a bounded normalized item list without IRC side effects.
- Added `Mediabot::VDM::AsyncFetcher`, a shared-`AsyncWorker` single-flight
  boundary that coalesces bounded simultaneous callers and keeps network work
  outside the parent event loop. No command, scheduler, Spark selector or IRC
  delivery path is wired in MB704-B.
- Added regression contracts 970–973 for VDM feed parsing, the compatible RSS
  parser hook, asynchronous coalescing/cancellation and the still-unwired
  runtime boundary.

- MB704-C wires the manual public `vdm` command through a dedicated
  `Mediabot::VDM::Runtime` facade. Authorization remains default-off behind
  `+VDM`; private targets, disconnected IRC state and channels the bot has left
  all fail closed before a fetch can start.
- Manual requests use the shared asynchronous VDM fetcher, allow only one
  pending request per channel, and re-read `+VDM`, connection and live channel
  membership after asynchronous completion before any IRC delivery. Clearing a
  channel runtime state invalidates an outstanding completion token.
- Added bounded per-channel immediate-repeat state using the canonical 120-second
  contract. A recently emitted story id is skipped in favor of the next valid
  feed item; if every returned item is recent, no duplicate is sent.
- Tightened the one-line presentation guarantee with a 400-byte encoded IRC wire
  ceiling in addition to the historical 350-visible-character ceiling, avoiding
  downstream chunk splitting for multibyte UTF-8 stories.
- Added regression contracts 974–978 for default-off manual authorization,
  asynchronous delivery, repeat suppression, late revocation, command/help
  dispatch boundaries and UTF-8 wire budgeting. The live VDM migration remains
  unapplied and no service restart occurs in MB704-C.

- MB704-E2B hardens the VDM source parser against the current official RSS
  shape observed during the first live DEV smoke. The feed keeps the published
  story in `description` but appends a short editorial suffix after the story's
  terminal `VDM` marker; the parser now isolates the canonical
  `Aujourd'hui/Aujourd’hui ... VDM` portion instead of requiring the entire RSS
  field to end at that marker. Unexpectedly large post-marker payloads still
  fail closed.
- Added regression contract 985 for the observed RSS item shape, current HTTP
  article/guid ids, suffix stripping and fail-closed non-story/oversized cases.

- MB704-D appends `vdm` as a non-AI Spark event family (`ai_use=never`) and
  makes it selector-eligible only when the channel also has `+VDM`; the
  historical Fork/Portal/Callback ordering remains unchanged.
- Automatic VDM reuses the same `Mediabot::VDM::Runtime` instance as manual
  requests, so pending state and 120-second per-channel story-id suppression are
  shared across both modes. The VDM runtime performs asynchronous source work
  but delegates final automatic delivery back to Spark.
- Extended the guarded `Mediabot::Spark::Sender` to render canonical VDM content
  while preserving its master arm switch, per-channel send limiter, mutable IRC
  state checks, game/Wit gates and Spark generation-token validation. Automatic
  VDM also captures the candidate's last-human timestamp and revokes the fetch if
  conversation resumes before completion. VDM source code never consumes
  `SPARK_SEND_ARMED` and the Spark timer still owns no IRC transport primitive.
- Added regression contracts 979–984 for `+VDM` selector eligibility, non-AI
  routing, shared anti-repeat state, late `+Spark`/`+VDM` revocation, canonical
  VDM rendering through the guarded sender and delivery-authority boundaries.
  No live migration, `+VDM` activation or service restart occurs in MB704-D.

- MB704-F preserves the historical canonical channel/security contracts exposed
  by the final full-suite gate: VDM's private per-channel runtime cache now uses
  an explicit `channel_states` namespace instead of colliding textually with the
  bot's canonical `{channels}` map, and its non-secret asynchronous sequence is
  named/logged as `request_id` rather than `token`. This keeps the MB407
  case-insensitive channel-key invariant and MB471 secret-log audit intact
  without weakening either historical guard.

### mb703 — lay the fail-closed foundation for opt-in +Spark channel events

- Registered the default-off `Spark` chanset in the canonical fresh schema and
  added idempotent data-only migration `20260827_spark_chanset.sql`. Existing
  channels remain opted out because the migration creates no `CHANNEL_SET` row.
- Added pure `Mediabot::Spark::Policy`, which decides only whether a channel may
  be considered for a future Spark event. It has no IRC, HTTP, database, AI,
  randomness or scheduling side effects and fails closed for inactive runtime,
  disconnect/part state, flood suppression, active events/games, pending Wit
  work, insufficient recent humans, active conversation and cooldowns.
- Reserved `SPARK_SEND_ARMED=0` as a separate default-off process-wide delivery
  kill switch. This round deliberately does not read the key at runtime and
  cannot emit, schedule or generate a Spark event.
- Added pure `Mediabot::Spark::State` for bounded per-channel human-activity
  metadata, short event lifecycles and generation tokens that make future
  asynchronous AI completions revocable after completion or invalidation.
  No conversation text or prompt content is retained by the state layer.
- Added adaptive pacing after unanswered events: 45 minutes after the first
  miss, 90 minutes after the second, four hours after the third and eight hours
  after subsequent consecutive misses. Participation resets the miss streak;
  organic conversation superseding an event is not counted as a failure.
- Added a pure three-event catalog (`Fork`, `Portal`, `Callback`) plus a
  deterministic selector. Event eligibility depends only on bounded metadata:
  audience size, available recent context, provider availability, a rotation
  cursor and the last selected kind. Callback is never selected without both
  useful context and an available provider.
- Added `Mediabot::Spark::Generator` as an explicit provider-neutral content
  boundary. It reuses `Mediabot::AI::Client`, strips IRC controls from untrusted
  context, bounds the request material, follows the channel language and uses
  strict parse contracts that reject extra prose, multiline injection-shaped
  output and malformed responses.
- Defined Spark's generated voice as dry, clever, sharp and occasionally
  caustic, while explicitly rejecting slurs, threats, sexual humiliation,
  sensitive-trait attacks, invented private facts, profiling and personal
  shaming. The model may decline a weak Callback rather than manufacture one.
- Kept AI generation separate from state and delivery. Runtime generation tokens
  remain the authority for revoking late asynchronous completions, and none of
  the new event/selector/generator modules contains an IRC emission primitive.
- Wired the first deliberately disarmed runtime layer: `Spark::Observer` keeps a
  bounded, expiring in-memory context window for opted-in channels, while
  `Spark::Orchestrator` feeds only metadata into Policy/Selector from the
  existing five-second tick. Commands, direct bot triggers, IRC presentation
  controls and flood-triggering lines are excluded from provider context.
- Added independent Spark flood suppression, active trivia/quotegame and pending
  Wit gates, IRC membership truth, provider-availability metadata and stale
  context cleanup on disconnect/part truth. Eligible quiet channels produce
  only grep-friendly `[SPARK_DRYRUN]` metadata; this round starts no event,
  submits no Spark AI request and contains no IRC delivery path.
- Added `Mediabot::Spark::DryRun` as the production AI exercise boundary. One
  provider request may be in flight per channel, every request owns a monotonic
  generation token, and new human activity or loss of channel/runtime truth
  invalidates that token before an asynchronous completion can be accepted.
- Eligible dry-run candidates can now exercise the real provider-neutral
  `Mediabot::AI::Client` path for Fork, Portal and Callback. Provider/model and
  fallback diagnostics are retained in bounded summaries, while channel context
  and generated text are deliberately absent from `[SPARK_AI_DRYRUN]` logs.
- AI generation remains structurally separated from delivery: MB703-E starts no
  visible Spark event, reads no `SPARK_SEND_ARMED` value and has no Spark IRC
  emission primitive. The first runtime deployment therefore remains safe for
  observing provider behavior before any channel can see generated content.
- Added configurable Spark inactivity pacing with conservative defaults of 20
  minutes of silence and a five-minute candidate probe interval. Runtime values
  are passed through the existing bounded Orchestrator constructor, so malformed
  or extreme configuration falls back to the safe defaults. Pilot deployments
  may temporarily use the bounded minimums (60s silence / 30s probe) without
  weakening any delivery or safety gate.
- Added dedicated `Mediabot::Spark::Sender` as the final IRC delivery boundary.
  It starts disarmed, re-reads `SPARK_SEND_ARMED` for every candidate, requires
  the separate per-channel `+Spark` opt-in, revalidates IRC membership, active
  games, pending Wit work and the live event generation immediately before
  transport, and applies an independent per-channel delivery limiter.
- Provider completions now cross one private in-memory candidate callback while
  `[SPARK_AI_DRYRUN]` remains content-free. Only an armed and fully reauthorized
  candidate begins visible event state; failed delivery invalidates that state.
  A real human reply finishes the event as engaged, while the existing timer
  expires unanswered events into the adaptive miss/cooldown ladder.
- Preserved long-standing channel-key and Wit regression boundaries while
  extending the runtime: Spark observer lookups explicitly follow the canonical
  lowercase channel-key convention, while historical Wit source tests scope
  callback and sender-arm assertions to the Wit boundary so the independent
  Spark sender cannot create false positives.
- Added regression contracts 941–966 for fresh/upgrade chanset parity, default-
  off behavior, deterministic policy/state/selection, adaptive cooldowns,
  bounded ephemeral context, strict generation contracts, provider-neutral AI
  delegation, dry-run generation revocation, guarded sender authorization,
  metadata-only diagnostics, event lifecycle, flood/runtime cleanup and bounded
  pilot pacing.

### mb702 — suppress proactive AI during channel flood pressure

- Added `Mediabot::AI::ConversationFloodGuard`, a provider- and IRC-independent
  per-channel circuit breaker. By default it trips at 20 public lines inside
  10 seconds, suppresses proactive AI for 180 seconds, does not extend the
  suppression window when more flood traffic arrives, uses a monotonic clock,
  case-folds channel state and bounds memory to 256 channels.
- Wired flood pressure ahead of per-channel inflight handling, conversation
  policy and provider submission. Once suppression is active, new public lines
  produce metadata-only `no_reply/flood_suppression` decisions with bounded
  retry timing and submit zero additional Anthropic/OpenAI requests. Guard
  failures fail closed as `no_reply/flood_guard_error`.
- Added a second flood-state check at the provider completion boundary. If a
  request started before the channel tripped suppression, a returned AI reply
  is revoked before the private `on_candidate` boundary, so generated text
  cannot reach `ConversationEmission`, `ConversationSender` or IRC while the
  circuit remains open. The late check is side-effect free and never records a
  synthetic line or extends the suppression period.
- Kept the MB701 safety layers independent: provider inflight/cooldown,
  late emission authorization, the master `WIT_SEND_ARMED` kill switch and the
  sender's separate delivery limiter still apply normally below the flood
  threshold. Flood state is isolated per channel and eligibility returns
  automatically after suppression expires.
- Fixed `getIdChansetList()` so only successful `CHANSET_LIST` lookups are
  cached. Missing chansets remain retryable, which fixes the production case
  where `Wit` was added by an idempotent migration after process start but a
  previously cached `undef` made `chanset ... +Wit` report
  `Undefined chanset Wit` until restart. Positive cache hits remain unchanged.
- Added deterministic regression contracts 937–940 for threshold/expiry,
  bounded per-channel state, zero provider submissions during suppression,
  in-flight reply revocation, fail-closed behavior, metadata safety and the
  exact negative-cache production sequence. Historical DB-safety contract 77
  was evolved to forbid permanent negative chanset-list caching.

### mb701 — gate proactive IRC emission with late authorization and real membership generations

- Added an explicit process-wide `main.WIT_SEND_ARMED` master kill switch for
  the runtime sender. It defaults to `0`, is independent from the per-channel
  `+Wit` gate, is re-read before every delivery attempt, and any missing,
  malformed or failed config read leaves the sender disarmed.
- Documented `WIT_SEND_ARMED=0` in the sample configuration. Normal config
  rehash/reload is sufficient to change the runtime switch; no persistent
  sender state is introduced.
- Added regression contract 936 for the default-off config, bounded integer
  parsing, explicit arm/disarm synchronization and fail-closed runtime wiring.

- Wired the dedicated `ConversationSender` into the proactive runtime behind its
  independent kill switch. The runtime now owns one isolated transport adapter
  that delegates only to the normal `Mediabot::Helpers::botPrivmsg` path, while
  the sender itself remains disarmed and `mediabot.pl` contains no `arm()` path.
- Only candidates that already passed the late `ConversationEmission` gate are
  handed to the sender. With D-B's default-disarmed runtime they deterministically
  stop as `[WIT_SEND] ... action=no_send reason=kill_switch`; the sender does not
  even consult mutable state and the IRC transport cannot be invoked.
- Added regression contract 935 and evolved contract 934 to permit runtime wiring
  while permanently asserting that production code contains no sender arm path.
  Real IRC emission remains disabled until a later explicitly armed live gate.

- Added pure `Mediabot::AI::ConversationSender` as a dedicated delivery boundary.
  It starts disarmed, requires an explicit local arm action, re-runs the final
  `ConversationEmission` authorization from a synchronous mutable-state callback
  immediately before transport, and checks the kill switch again after that gate.
- Added a distinct fixed 120-second per-channel delivery limiter, separate from
  the provider-request cooldown. Only a transport callback that returns success
  consumes the delivery budget; state/authorization/transport failures all fail
  closed and expose no generated text or private exception details.
- The transport itself is injectable and MB701-D-A deliberately leaves the new
  sender unwired from `mediabot.pl`, so this round still cannot emit IRC output.
  Added regression contract 934.

- Added deterministic late-revocation regression coverage for already-submitted
  Wit requests. The test holds the provider callback pending, then proves that a
  late `-Wit` opt-out forces `no_emit/disabled`, and that PART followed by a
  re-JOIN forces `no_emit/stale_generation` even though the bot is joined again.
  Generated candidate text remains absent from summaries/logs, and opt-out wins
  if multiple revocations happen before the callback.
- Added regression contract 933. No runtime sender or IRC emission is introduced.

- Wired the MB700 async dry-run result into MB701's final emission gate without
  adding any IRC sender. A normalized reply candidate crosses one private
  in-memory callback only; the existing AI result callback and all logs remain
  metadata-only and never receive generated reply text.
- The channel generation is captured synchronously after policy eligibility and
  immediately before the provider submit. When the callback returns, Mediabot
  re-reads the `+Wit` chanset and snapshots live runtime membership/generation,
  so opt-out, PART/KICK, disconnect, restart or shutdown always wins over stale
  submit-time authorization.
- Added `[WIT_EMIT_DRYRUN]` metadata logging for the final gate. Authorized
  candidates are reported as `emit/authorized` but are still not delivered to
  IRC; rejected candidates expose only the fail-closed reason and bounded size/
  generation metadata. Added regression contract 932.

- Added pure `Mediabot::AI::ConversationRuntimeState`, owned once per Mediabot
  process, to distinguish configured channels from channels the current IRC
  connection has actually joined.
- Self JOIN grants a fresh positive per-channel generation; self PART/KICK,
  transport loss, explicit IRC restart and final shutdown revoke membership and
  invalidate outstanding generations. Duplicate lifecycle events are idempotent,
  and unrelated channel changes do not invalidate each other's generation.
- Transport loss is observed both from ERROR/KILL callbacks and the canonical
  timer `is_connected` check, covering silent disconnects before reconnect. A
  successful login restores only connection state; the channel remains ineligible
  until the real self-JOIN callback arrives.
- Added regression contract 931. No provider call, final emission authorization
  or IRC delivery is wired in this round.

- Added pure `Mediabot::AI::ConversationEmission` as the final authorization
  contract that a future Wit IRC sender must pass immediately before delivery.
  MB701-A still owns no IRC object, database access, chanset lookup or runtime
  wiring and therefore cannot send anything.
- Late authorization explicitly fails closed when `+Wit` is no longer enabled,
  the runtime is inactive, IRC is disconnected, the bot is no longer joined to
  the channel, or the asynchronous result belongs to an obsolete per-channel
  generation. This establishes the contract needed to discard replies that
  return after PART/KICK/reconnect/opt-out events.
- Added a second output-safety boundary: CR/LF/NUL and remaining control/CTCP
  payloads are rejected, presentation codes are removed defensively, replies
  are never truncated, and proactive output must fit both the existing 280-char
  ceiling and a conservative 350-byte single-IRC-message budget.
- Added regression contract 930. Runtime join-generation tracking, dry-run
  integration and actual IRC emission remain separate later MB701 rounds.

### mb700 — define a fail-closed conversation policy before enabling +Wit

- Added a pure `Mediabot::AI::ConversationPolicy` boundary for future proactive
  channel AI. It decides only whether a line may be considered; it never sends
  IRC output, touches the database, starts workers, performs HTTP or chooses to
  force a reply.
- The initial mechanical gates fail closed for disabled/private/self/bot/command,
  empty, oversized, cooldown and invalid-provider inputs. Eligible human channel
  text returns `consider`, deliberately distinct from a future model-level
  `reply` / `NO_REPLY` decision.
- Policy decisions carry only bounded operational metadata (reason, language,
  provider and optional retry delay). Conversation text, nick identity and
  credentials are not retained in the decision summary.
- Defaults are intentionally conservative and deterministic: 90-second minimum
  interval and an 800-character consideration ceiling. Random sampling, social
  scoring, persistence and the `+Wit` chanset are deferred to later MB700
  rounds so this foundation can be tested independently before runtime wiring.
- Added regression contract 923. No live behavior changes in this round.
- Registered the future `Wit` chanset in the canonical fresh schema and added
  idempotent data-only migration `20260825_wit_chanset.sql` for existing
  databases. The migration deliberately creates no `CHANNEL_SET` rows, so
  every channel remains opted out until an administrator explicitly enables
  `+Wit`.
- Updated the authoritative migration inventory and database migration guide.
  Runtime observation, AI calls and IRC emission remain absent in this round.
- Added regression contract 924 for fresh/upgrade parity and default-off
  semantics.
- Wired public PRIVMSG observation to a new pure
  `Mediabot::AI::ConversationObserver`, but only when the channel explicitly
  has `+Wit`. The runtime gate uses the canonical `chanset_enabled(...,
  default => 0)` helper and follows `LangFR` / `LangES` / global language via
  `channel_lang`.
- MB700-C is intentionally dry-run only: decisions are logged at debug level 3
  as bounded `[WIT_DRYRUN]` metadata (`channel`, `action`, `reason`, language,
  provider and optional retry delay). Nicknames and message payloads are never
  copied into the policy log, and the hook contains no provider call or IRC
  emission.
- Command-shaped lines (`!command`, bare `?factoid`, direct bot addressing and
  the configured initial trigger such as `m ...`) are classified as `no_reply`
  before any future AI decision layer. Reliable peer/bot identity classification
  remains deferred to the Identity work because this round cannot call AI or
  speak.
- Added regression contract 925 for default-off runtime wiring, sanitised
  dry-run logs and the no-provider/no-emission boundary.
- Added pure `Mediabot::AI::ConversationDecision` as the strict future model
  output boundary. A model may return only exact `NO_REPLY` or
  `REPLY: <single-line reply>`; malformed, wrapped, multiline or oversized
  output fails closed and cannot become IRC output implicitly.
- Future reply text is capped at 280 characters by default, strips IRC control
  formatting and is never silently truncated. MB700-D deliberately does not
  call `AI::Client`, select a provider, alter runtime hooks or emit IRC.
- Added regression contract 926 for decision grammar, fail-closed parsing,
  output sanitisation and the no-provider/no-runtime-wiring boundary.
- Added pure `Mediabot::AI::ConversationRequest` to build the minimal
  provider-neutral request that a future `+Wit` executor may submit. Its public
  builder accepts only provider, language and one channel message; nick, channel,
  model, caller-supplied prompts, memory blobs and credentials are rejected.
- The fixed system prompt embeds the strict `NO_REPLY | REPLY` wire contract,
  treats channel content as untrusted data, encourages abstention, follows
  English/French/Spanish channel language, prohibits sensitive profiling and
  secret handling, and forbids privileged moderation/system actions.
- Wit provider input is stripped of IRC presentation controls and limited to
  the existing 800-character policy ceiling. Generation budgets are fixed and
  conservative (120 output tokens, temperature 0.7, 20-second timeout), while
  request summaries expose only bounded metadata and aggregate sizes.
- Added regression contract 927. MB700-E still does not construct `AI::Client`,
  call Anthropic/OpenAI, change the runtime hook or emit IRC.
- Added `Mediabot::AI::ConversationExecutor` as the first provider-neutral
  dry-run execution boundary: safe Wit request -> `AI::Client` -> strict
  `ConversationDecision`. It supports synchronous execution and asynchronous
  submission while keeping provider wire formats behind the shared client.
- Provider failures and client exceptions fail closed to `no_reply` with only
  bounded error metadata. Successful raw model output is immediately parsed and
  discarded; safe dry-run summaries expose reply length rather than generated
  text and never carry request content, provider bodies or attempt histories.
- Added regression contract 928 with injected fake-client coverage for explicit
  abstention, valid reply, malformed output, provider failure and async
  normalization. MB700-F is still not wired into `mediabot.pl` and cannot emit
  IRC.
- Added `Mediabot::AI::ConversationDryRun` and wired the public `+Wit` hook to
  the provider-neutral executor asynchronously. The runtime remains dry-run
  only: generated reply text is discarded before the callback and only bounded
  `[WIT_AI_DRYRUN]` metadata is logged; no IRC emission path exists.
- The dry-run orchestrator enforces one in-flight request per channel and reuses
  the 90-second ConversationPolicy cooldown after a provider submission, so an
  active channel cannot turn `+Wit` into an API request flood. Mechanical
  `WIT_DRYRUN` decisions remain visible before provider execution.
- Added regression contract 929 for async orchestration, per-channel inflight
  and cooldown guards, sanitized AI logs and the no-DB/no-IRC/provider-neutral
  boundary. Runtime live proof remains a separate gate with `+Wit` default-off.

### mb699 — establish provider-neutral AI foundations for the 3.5 social layer

- Introduced a provider-neutral `Mediabot::AI` foundation with strict provider
  selection and an explicit `auto` mode, preparing future consumers such as
  `+Wit` without coupling them to Claude or OpenAI.
- Added a validated `Mediabot::AI::Request` contract that separates prompts,
  messages and generation limits from credentials, HTTP headers, endpoints and
  IRC delivery state.
- Extracted Anthropic and OpenAI wire-format responsibilities into dedicated
  provider adapters. Payload construction, authentication headers and response
  parsing are no longer embedded directly in the legacy external integration.
- Preserved the existing Claude history, persona, cache, rate-limit and IRC
  behaviour while keeping Anthropic HTTP off the event loop through the shared
  `AsyncWorker`.
- Moved public `tellme` OpenAI HTTP transport into `AsyncWorker` when a real
  IO::Async loop is available. The historical no-loop synchronous path remains
  for lightweight compatibility contexts, and primary/fallback model semantics,
  diagnostics, verified TLS and nonblocking IRC pacing are preserved.
- Converged Anthropic and OpenAI on `Mediabot::AI::Transport` for event-loop
  capability detection, verified JSON POST transport and worker-safe response
  encoding/decoding. Provider-specific headers, parsing and fallback semantics
  remain isolated in their adapters/callers.
- Added `Mediabot::AI::Client`, the provider-neutral dispatcher used by future
  AI consumers. It resolves `anthropic`, `openai` or `auto`, applies provider
  configuration/defaults, preserves strict explicit-provider routing, supports
  OpenAI model fallback, and can submit work through `AsyncWorker` without any
  IRC/channel/nick dependency.
- Routed the public `tellme` caller through `Mediabot::AI::Client` while
  preserving strict OpenAI routing, the historical model/endpoint compatibility
  policy, actionable diagnostics and parent-owned IRC pacing. Normalized client
  failures expose only sanitized provider diagnostics, never raw response bodies
  or credentials.
- Routed Claude/`!ai` through the same provider-neutral client while keeping the
  existing `+Claude` gate, per-conversation serialization, rate limit, personas,
  pinned context, prompt cache, history rollback and IRC delivery entirely in the
  parent process. Explicit Anthropic routing remains strict.
- Removed the superseded OpenAI and Anthropic transport compatibility helpers
  from `External::Claude` after both historical callers were proven live through
  `Mediabot::AI::Client`. Provider credentials/endpoints no longer ride in the
  parent Claude request state; provider adapters, shared transport and worker
  lifecycle are now the single authoritative path.
- Added regression contracts 913–922 and migrated historical OpenAI/Claude
  sentinels to protect the new architectural boundaries rather than obsolete
  source locations.
- This is infrastructure for the future provider-neutral `+Wit` feature; Wit is
  not enabled or exposed by MB699 at this stage. mbweb and the manual fresh
  Debian 13 acceptance gate remain deliberately at the end of the pre-3.5 TODO.

### mb698 — qualify plugin-v2 boot persistence before the 3.5 gate

- Added an explicit `plugins.SCRIPTS` boot list for trusted plugin-v2 sidecars,
  separate from the existing `plugins.ENABLED` list for in-process Perl
  modules. Both remain governed by the existing `plugins.AUTOLOAD` gate.
- Boot-loaded sidecars reuse the normal manifest-v2, path-containment and
  extension validation rather than introducing a second loading path.
- Fixed the production command-registry bridge used when mounting manifest
  commands. PluginManager now resolves the real Mediabot
  `command_registry()` / `commands()` API while retaining the historical
  `registry()` accessor only as a compatibility fallback.
- Strengthened the boot-autoload regression contract so its fixture mirrors
  the production command-registry API and no longer masks that integration
  failure.
- Documented the route-v1 / sidecar-v2 capability boundary, including boot
  persistence, storage, timer and privileged-action behavior.
- Proved the contract on the live DEV instance: a temporary
  `examples-v2/coin.py` boot entry produced `Plugin autoload: loaded 2
  plugin(s)`, then the original configuration was restored bit-for-bit and
  the next restart returned to `Plugin autoload: loaded 1 plugin(s)`.
- The release boundary is unchanged: the manual fresh Debian 13 installation
  gate still remains mandatory before final 3.5 qualification.

### mb697 — mbweb dependency and runtime hardening

- Refreshed the canonical mbweb dependency lock to remove the audited
  `body-parser` and `qs` vulnerabilities while keeping the direct
  application dependency contract unchanged.
- Added `t/cases/911_mb697_mbweb_dependency_security.t` to prevent the
  vulnerable dependency ranges and stale `express-rate-limit` residue
  from returning.
- Rehearsed the dependency update with a clean `npm ci` installation and
  confirmed `npm audit --omit=dev` reports zero known vulnerabilities.
- Deployed the canonical lockfile to the live `/opt/mbweb/app` runtime,
  preserving the application manifest contract.
- Privately archived and removed 70 historical runtime backup/example
  files, including legacy `.env.bak*` material, without exposing their
  contents.
- Verified the live mbweb source tree now matches `contrib/mbweb`
  exactly outside intentional runtime state such as `.env` and
  `node_modules`.
- Confirmed `mbweb.service` restarts cleanly with zero systemd restart
  failures and the Node application remains reachable on its local
  listener.

### mb696 — make outbound HTTPS secure by default
- Revalidated the real TLS stack on the deployment host before changing policy:
  GitHub, YouTube, country.is, Tavily, OpenAI and Anthropic all complete verified
  TLS successfully; the apparent Google News `599` was only the deliberately
  small 64 KiB probe cap, while the production-sized 512 KiB request succeeds.
- `_make_http` now verifies certificates by default. Authenticated Tavily news
  requests pin `verify_SSL => 1` explicitly, and the direct country.is lookup
  does the same instead of inheriting HTTP::Tiny's insecure default.
- The legacy Icecast compatibility bypass remains one explicit, reviewed
  exception for the configurable radio endpoint. `tools/security_audit.pl` now
  fails closed if another production `verify_SSL => 0` call appears.
- Added regression contract `909_mb696_tls_secure_default.t` and updated the
  historical version-check tests so they guard the current secure-by-default
  policy rather than the retired OVH/Kimsufi workaround.

- Removed the accidentally vendored root `node_modules/` tree from version
  control while preserving the local working copy. The canonical mbweb
  `package.json` and `package-lock.json` now live under `contrib/mbweb/` and
  match the deployed `/opt/mbweb/app` dependency contract exactly.

### mb695 — reconcile long-lived database schema drift before 3.5
- Audited database compatibility from the real stable `3.3` Git schema through
  every post-stable migration: current fresh installs, upgraded 3.3 databases
  and a second migration replay converge to the same deep schema fingerprint.
- Added an idempotent, fail-closed compatibility migration for long-lived
  pre-3.3-era databases. It normalizes historical charset/collation and column
  metadata, restores required prefix indexes and canonical foreign-key rules,
  preserves existing rows and unrelated performance indexes, and refuses
  narrowing/FK changes when live data is unsafe.
- `USER.hostmasks_legacy` is deliberately preserved: the live compatibility
  audit found legacy values that are not yet fully represented by
  `USER_HOSTMASK`, so structural cleanup must not discard that data.
- Added regression contract `907_mb695_legacy_schema_reconciliation.t` and
  documented the compatibility migration in both authoritative migration
  guides. The controlled DEV application then completed on the real
  long-lived database after clone rehearsal and a verified cold logical backup.
  All 43 table row counts and the `hostmasks_legacy` fingerprint were preserved,
  and Mediabot returned to IRC without fatal startup signatures.
- Schema validation no longer needs Doctor's blanket `--ignore-extra` bypass.
  The checker now supports repeatable exact
  `--allow-extra-column TABLE.COLUMN` exceptions; Doctor permits only
  `USER.hostmasks_legacy`, so unrelated extra objects remain strict drift.

### mb694 — polish RSS operations before feature freeze
- `m rss list` now reports each feed's enabled/health state, polling interval,
  announcement cap, stored-item count and pending count in bounded IRC lines
  instead of exposing labels only. The original TCL-inspired pure list formatter
  remains unchanged for compatibility.
- `m rss info` now gives one operational view: ON/OFF + health state, next poll,
  stored/pending counts, last poll, last success and timestamped last error. No
  schema change is required; repository reads derive pending and next-poll data
  from the existing RSS tables.
- RSS help and mutation replies are clearer: adds explicitly promise a silent
  first poll, set confirmations normalize interval/max/enabled values, invalid
  values show their accepted ranges, and URL policy failures are translated
  from internal safety codes into user-facing explanations. Automatic article
  announcements keep the MB693 ACTION/colors/TinyURL charter unchanged.
- Added UX contracts `905_mb694_rss_ux_format.t` and
  `906_mb694_rss_command_polish.t`. This is presentation/operational polish only
  and intentionally adds no new RSS architecture before feature freeze.

### mb693 — prepare automated RSS announcements with compact links
- Native RSS article announcements now shorten presentation links through the
  TinyURL public API while preserving the existing
  `ACTION - news : [Source] Title - URL` IRC color/format charter byte-for-byte. Shortening is
  presentation-only: a timeout, invalid response or TinyURL outage falls back
  to the original article URL instead of suppressing the announcement.
- `probe` and `show` reuse one shortener client per async worker. The helper is
  isolated under `Mediabot::RSS::TinyURL` so MB693 polling can reuse the same
  display path without coupling RSS to the existing `External::News` command.
- Added regression contract `900_mb693_rss_tinyurl_display.t`; periodic polling
  itself is still not enabled in this first MB693 presentation round.
- The native scheduler now owns a lightweight `rss_poll_dispatch` task. Due
  feeds run in isolated `AsyncWorker` children with one worker per feed and a
  four-worker global cap, so DNS/HTTP/XML/DB polling never blocks the IRC loop.
  The first successful poll remains a silent baseline; later pending items are
  returned to the parent as bounded announcement candidates.
- Automatic RSS output uses a per-channel two-second queue and the same TinyURL
  presentation charter as manual `probe`/`show`. `RSS_ITEM.announced_at` is set
  only after the normal parent `botPrivmsg` path accepts the line for delivery;
  rejected output stays pending for retry. Deleted or disabled feeds are checked
  again before queued output is emitted.
- Added runtime contracts `903_mb693_rss_runtime_scheduler.t` and
  `904_mb693_rss_delivery_ack.t`.
- Added the non-scheduled polling core (`Mediabot::RSS::Poller`) and durable
  repository helpers for due-feed discovery, first-success silent baselining,
  `RSS_ITEM` dedup/pending state, bounded announcement candidates, poll error
  state, and post-send `announced_at` acknowledgement. Conditional HTTP now
  carries ETag / Last-Modified validators and handles HTTP 304 without parsing
  a body. Scheduler registration remains deliberately deferred to the next
  MB693 round.
- Added regression contracts `901_mb693_rss_poller_core.t` and
  `902_mb693_rss_repository_polling.t`.

### mb692 — lay the native RSS foundations without touching the live loop
- Added persistent `RSS_FEED` / `RSS_ITEM` schema and an ordered migration for
  per-channel subscriptions, first-fetch baselines and durable item dedup.
- Added pure `Mediabot::RSS` helpers for conservative HTTP(S) feed URL safety,
  bounded RSS/RDF/Atom parsing with DTD/entity rejection, stable SHA-256 item
  keys and IRC rendering matching the historical `rss-synd.tcl` charter.
- Kept existing `news` / `actualites` behavior untouched. No `m rss` command,
  Scheduler task, network fetch or service restart is introduced in this round.
- Added regression contract `893_mb692_rss_foundation.t`.
- Added `Mediabot::RSS::Repository`, one-shot SSRF-aware feed fetching, and
  the `m rss` command family (`list`, `info`, `add`, `del`, `set`, `probe`,
  `show`). Mutations reuse Mediabot authentication plus channel level 400 /
  Administrator ACLs; network probes/shows run through `CommandAsync`.
- Automatic polling remains disabled until MB693.
- Live DEV validation caught and fixed two hardening gaps before commit: async
  Context replies are now captured/replayed by `CommandAsync`, and RSS HTTP
  connects are pinned to the already-validated DNS address to close the DNS
  rebinding window.
- Live DNS validation also caught a Perl list-operator precedence bug in the
  IPv6 classifier: public global IPv6 addresses could be mistaken for loopback
  or IPv4-mapped addresses. The scalar `grep` tests are now explicit and a
  dedicated public/special IPv6 regression contract guards the boundary.
  Pinned HTTP requests prefer validated IPv4 peers and try the next validated
  peer only after a transport `599`, preserving SSRF pinning while tolerating
  a dead IPv6 route; attempts are capped to stay inside the async timeout.
- Added regression contracts `894_mb692_rss_commands_repository.t`,
  `895_mb692_rss_live_async_peer_pin.t`, `896_mb692_rss_public_ipv6.t` and
  `897_mb692_rss_feed_encoding.t`.
- Live IRC rendering now decodes feed response bytes before XML parsing using
  BOM / HTTP charset / XML declaration metadata with UTF-8 as the XML default;
  malformed or unknown encodings fail closed instead of leaking mojibake.
- Debian 13 fresh-database CI exposed two false positives in the strict schema
  checker after the RSS commit: backtick-quoted reserved identifiers such as
  `CHANNEL.key` were discarded from the parsed reference, and normalization
  lowercased case-sensitive quoted defaults such as `en-US` / `NONE`. The
  checker now distinguishes quoted identifiers from SQL keywords and preserves
  literal case while still canonicalizing SQL syntax; regression 898 locks the
  four exact fresh-database symptoms.
- The Debian 13 stable-3.3 upgrade CI now registers only the exact
  `GITHUB_WORKSPACE` as a Git `safe.directory` inside the job container before
  reading the stable tag. This fixes Git's bind-mount ownership guard without
  using the unsafe wildcard `safe.directory '*'`; contract 888 locks both the
  exact-path trust and the wildcard prohibition.
- The real stable-3.3 upgrade gate then exposed a DBI driver-specific socket
  mismatch: `check_schema_drift.pl` always emitted `mysql_socket`, while the
  supported CPAN `DBD::MariaDB` driver requires `mariadb_socket`. Socket DSNs
  are now selected by the resolved driver, with regression 899 exercising the
  exact `DBI->connect()` DSN for both MariaDB and optional mysql drivers.

### mb690 — keep the unreleased development history self-checking
- Restored the missing public 3.4dev history for mb682 through mb688 so the
  changelog once again matches the development contracts already present in
  the repository. The intervening mb689 was an operator-side deployment and
  lifecycle validation with no repository change, so it intentionally has no
  product changelog entry.
- Added a regression guard that discovers numbered mb test contracts from the
  test filenames and requires every mb682+ repository change to have exactly
  one heading in the current `[Unreleased]` section. This makes future
  changelog drift fail visibly instead of being discovered several rounds
  later.
- Documentation/test-only round: no runtime, database, migration, configuration
  or systemd behavior changed.

### mb688 — let every instance find its own update path
- Generalized `install/deploy_update.sh` around the actual installation: the
  safe project basename drives archive/temp/failed tree names, `--conf` selects
  the private instance configuration, and the current Git `origin` is the
  candidate clone source instead of a hard-coded repository URL.
- Preserves the selected config, all root-level `*.brn` state, transitional
  `var/achievements.json` when present, and local `mp3/`; `mp3/` is now ignored
  by Git. Process targeting reads the real NUL-separated `/proc/<pid>/cmdline`
  argv and requires the exact configuration, avoiding flattened `pgrep -f`-
  style false positives. A stop timeout now fails closed instead of escalating
  to `SIGKILL`.
- `Mediabot::Update` accepts safe alternate installation basenames while
  retaining the protected development path/host guard, and forwards the bot's
  actual `config_file` to the detached updater using argv-safe `exec`.
- Made normal/progress test failures compact and bounded while preserving full
  diagnostics under `--verbose`; added contracts `890` and `891` and aligned
  older meta-tests that intentionally inspect verbose runner output.
- Validation passed `288/288` targeted assertions, `6001/6001` in the fast
  lane, and `15645/15645` in the complete suite. No database change was made.

### mb687 — exercise the published systemd installation path on Debian 13
- Added `install/systemd_install.sh`, a fail-closed and idempotent installer for
  the published `mediabot@.service` template and per-instance environment.
  Divergent existing files are preserved unless explicit replacement flags are
  supplied; unsafe instance names and symlink targets are refused.
- Extended the Debian 13 workflow to install the real template into an isolated
  filesystem root, prove idempotence/replacement behavior and validate the
  installed unit with `systemd-analyze verify`, without pretending a container
  has exercised live PID1/IRC behavior.
- Added contract `889_mb687_debian13_systemd_install_gate.t`.

### mb686 — prove the stable 3.3 database upgrade path on Debian 13
- Extended the Debian 13 gate to materialize the real stable `3.3` database
  schema from the Git tag, prove that it is behind the current development
  schema, and apply only migrations released after `3.3` in the authoritative
  documented order.
- Released migrations shared with `3.3` are checksum-compared and must remain
  immutable. The real `install/db_migrate.sh` path is used, followed by strict
  schema/type/index drift validation.
- Added contract `888_mb686_debian13_stable_upgrade_gate.t`; the manual live
  Debian 13 VM acceptance boundary remains explicit for final 3.5 readiness.

### mb685 — exercise the real fresh MariaDB installer on Debian 13
- Extended the Debian 13 CI gate to start the distribution MariaDB server, run
  the supported `install/db_install.sh -c ...` fresh-database path, persist the
  generated application credentials privately, and reconnect with those
  credentials for strict schema/type/index validation.
- The config-backed installer path does not print the generated database
  password and preserves the private config's ownership/mode contract.
- Added contract `887_mb685_debian13_fresh_database_gate.t`.

### mb684 — add a real Debian 13 fresh-install/configuration gate
- Added the dedicated public `debian13.yml` workflow using the official
  `debian:13-slim` image and Debian system Perl 5.40 baseline. It installs the
  documented native/bootstrap dependencies, builds the runtime Perl dependency
  set against that system Perl and verifies it through the supported CPAN
  tooling.
- Exercises the real non-root `./configure --sync-only --skip-db --skip-cpan
  --yes` path, checks private config permissions and safe Partyline defaults,
  and finishes with the strict sample-driven configuration audit.
- Added contract `886_mb684_debian13_fresh_install_gate.t` and public README /
  configuration documentation for the gate and its live-runtime boundary.

### mb683 — keep the public security policy aligned with release status
- Synchronized `.github/SECURITY.md` with the README release contract: stable
  `3.3` and development `3.4dev` are the supported public lines, while obsolete
  `3.1` / `3.2-dev` rows are removed.
- Kept GitHub private vulnerability reporting as the security path, retained
  the rule against publishing real secrets/personal data, and locked the public
  encrypted support contact.
- Added contract `885_mb683_security_policy_version_sync.t`.

### mb682 — synchronize public docs with the current 3.4dev architecture
- Brought README and CHANGELOG coverage up to date with the post-mb671 work,
  including async media/update changes, extracted command domains, Partyline
  decomposition, fast/progress validation and durable updater status.
- Added `docs/PARTYLINE_ARCHITECTURE.md` as the public ownership/boundary map for
  the split Partyline modules and linked the final MB678 boundary contract.
- Added contract `884_mb682_public_docs_architecture_sync.t`.

### mb681 — Doctor reads durable updater history without a network fetch
- Advanced Mediabot Doctor to tool version `1.2` while keeping Doctor schema
  version `1`.
- Added the stable `updater.last_update` fact backed by the public MB680
  `Mediabot::Update::update_status_record` reader.
- Treats missing history as informational; matching success as OK; and failed,
  rolled-back, stale-running, dead/reused updater PID, or version-inconsistent
  records as warnings for operator review.
- Sanitizes durable updater detail before exposing it through Doctor facts or
  JSON and records `network_used => 0` for the local-history diagnostic.
- Real `--domain updater` validation confirmed cached Git divergence only and
  no network fetch.
- Focused Doctor/update regression passed `290/290`; fast passed `5982/5982`;
  the complete suite passed `15432/15432`.

### mb680 — keep the last updater result as durable local state
- Added an atomic private updater-status record beside the rotating release
  tree so update history survives application-directory rotations.
- Records `running`, `success`, `failed` and `rolled_back` states together with
  phase/timestamps/PID and the `old -> target -> installed` version trail.
- Made `update status` a strict local-only reader: no GitHub request,
  eligibility check or updater launch is performed.
- Preserved the existing `update`/`update check` remote diagnostic and
  `update now` deployment path.
- Removed an obsolete help entry that still claimed the IRC update command was
  disabled.
- Added `882_mb680_durable_update_status.t`; focused updater regression passed
  `218/218`, fast passed `5982/5982`, and full passed `15400/15400`.
- No database or schema change was introduced.

### mb679 — add a quiet opt-in progress display to the test runner
- Added `--progress` directly to `t/test_commands.pl` for both full and fast
  validation.
- Shows one dynamic progress line based on selected files plus the actual
  completed assertion count, while suppressing successful per-file chatter.
- Preserves failure reporting and normal runner behaviour when progress mode is
  absent; `--progress --verbose` is rejected explicitly.
- Added `871_mb679_test_runner_progress.t`.

### mb678 — split Partyline into explicit architectural responsibilities
- Decomposed the historical Partyline monolith into
  `Partyline::Transport`, `Partyline::SessionAuth`, `Partyline::Dispatcher`,
  `Partyline::Commands` and `Partyline::Privileged` while preserving the
  historical `Mediabot::Partyline` method surface.
- Moved transport/DCC, session/authentication, dispatch, ordinary operator
  commands and privileged `.eval`/`.die` controls to their owning modules in
  incremental, independently validated rounds.
- Closed the boundary with `881_mb678_partyline_boundary_closure.t`: the parent
  contains only construction, port access and runtime-status publication and
  no physical `_cmd_*` implementation.
- Reduced `Mediabot/Partyline.pm` from 6,976 lines before MB678 to 295 lines at
  closure without changing command routing or the Partyline protocol.
- Final MB678 validation passed `964/964` boundary assertions, `5982/5982` in
  the fast lane, all 11 security invariants, real Partyline runtime smoke, and
  `15371/15371` in the complete suite.

### mb677 — extract durable community state from UserCommands
- Added `Mediabot::CommunityState` and moved the coherent reminders, polls,
  notes and related durable community-state implementation out of
  `Mediabot::UserCommands`.
- Preserved historical `UserCommands` method availability so existing dispatch
  and callers continue to resolve through the old surface.
- Added `861_mb677_community_state_extraction.t`.

### mb676 — extract Karma from UserCommands
- Added `Mediabot::Karma` as the owner of Karma processing, history, watch/info
  behaviour and score helpers previously implemented in `UserCommands.pm`.
- Preserved the historical `Mediabot::UserCommands` Karma method surface for
  compatibility.
- Added `860_mb676_karma_extraction.t`.

### mb675 — move Claude HTTP transport out of the IRC event loop
- Migrated the Anthropic HTTP transport used by public, private, summary and
  Partyline Claude paths to the shared `Mediabot::AsyncWorker`.
- Keeps history, cache, metrics and output callbacks in the parent process while
  only bounded HTTP work runs in the child.
- Preserved the historical synchronous adapter as a compatibility fallback for
  lightweight/no-loop contexts.
- Added `859_mb675_claude_async_transport.t`.

### mb673 — report `update now` success from the new process
- The detached updater now writes a structured completion marker only after the
  newly activated tree passes live-path validation.
- The restarted bot consumes that marker only when the original reply
  destination is usable: private completion after login, or channel completion
  after the matching self-JOIN.
- Completion is one-shot, rejects unsafe destinations and reports the version
  actually installed by the new process.
- Added `858_mb673_update_completion_notice.t`.

### mb672 — make rich media URL handling faster and safer for the IRC loop
- Moved Spotify rich metadata handling to `AsyncWorker`, using lightweight
  oEmbed/embed metadata without Chromium on the normal path while preserving
  the existing badge/output contract.
- Added structured asynchronous Apple Music track lookup with canonical URL
  caching so equivalent locale/tracking variants reuse the same result.
- Fixed the URL anti-repeat gate so a disabled channel feature does not burn a
  URL before that feature is enabled.
- Added a fast deterministic Facebook Reel fallback that skips the known-dead
  Chromium shell path while retaining the existing fallback for non-Reel
  content.
- Added contracts `854` through `857`.

### mb671 — make Instagram previews rich without blocking IRC
- Reworked Instagram URL handling around a bounded `Mediabot::AsyncWorker`
  request so slow or unavailable Instagram pages no longer block PRIVMSG
  processing or stall the IRC event loop.
- Removed Chromium from the Instagram path. Runtime diagnostics showed that a
  problematic post spent roughly five additional seconds rendering a 1.6 MB
  DOM without exposing any metadata beyond the generic `Instagram` title.
- Preserved the existing `[Instagram]` badge exactly. A hard IRC reset is kept
  immediately after the badge so the rich details use the client's normal
  foreground and remain readable on both dark and light themes.
- Added type-aware previews for posts, reels, legacy video/TV links, profiles,
  stories, and highlights. When Instagram exposes metadata, previews can show
  the owner, likes, comments, date, caption/title, and useful profile details;
  unavailable content falls back to a compact type-aware
  `public details unavailable` line.
- Hardened Story handling against Instagram's generic Story viewer shell. A
  dead Story returning `Watch this story by ... before it disappears` plus
  profile counters is no longer misreported as real Story content.
- Real IRC validation covered multiple public NatGeo/NASA reels and posts,
  profile URLs, the original unavailable post, deliberately invalid posts and
  reels, an unavailable Story, and an unavailable Highlight. No
  `SLOW PRIVMSG` or `event loop stalled` events were observed during the
  validation window.
- Focused Instagram regression passed `323/323`; the fast validation lane
  passed `5242/5242` in 171 seconds; the final complete suite passed
  `14001/14001` in 769 seconds with `RC=0`.
- No database schema, migration, configuration, service, or systemd change was
  introduced.


### mb670 — extract social and channel history from UserCommands
- Added `Mediabot::SocialHistory` and moved the coherent social/history command
  family out of the oversized `Mediabot::UserCommands` implementation:
  `profil`, `dashboard`, `mood`, `leaderboard`, `chronos`, `recap`,
  `onthisday`, `memory`, `milestone`, `awards`, and `yearbook`.
- Preserved the historical `Mediabot::UserCommands::*` symbols and existing
  dispatch contract so callers, plugins, help routing, and public command names
  continue to resolve without a compatibility break.
- Reduced `Mediabot/UserCommands.pm` from 13,746 to 11,065 lines while the new
  `Mediabot/SocialHistory.pm` owns 2,831 lines of the extracted implementation.
- Updated source-structure tests to follow implementation ownership instead of
  assuming every social/history handler physically lives in `UserCommands.pm`.
  The initial complete-suite checkpoint exposed 35 such stale assertions across
  seven test files; those tests were corrected without changing application
  code.
- Runtime smoke validation succeeded for `profile`/`profil`, `memory`,
  `awards 7d`, `yearbook 2026`, and `recap` after the extraction.
- Focused regression passed `1566/1566`; the fast lane passed `5194/5194` in
  171 seconds; the final complete suite passed `13953/13953` in 769 seconds
  with `RC=0`.
- No database schema, migration, configuration, service, or systemd change was
  introduced.


### mb669 — make durable IRC identity a public read-only API
- Added `resolve_registered_user(channel, nick)` as the public conservative
  resolver for mapping a visible IRC nickname to a registered Mediabot user.
  Exact registered USER nicknames remain authoritative; durable alias evidence
  is accepted only when it resolves unambiguously.
- Added `known_aliases(channel, nick [, limit])` to expose bounded durable alias
  evidence for the resolved registered user without leaking persistence-table
  details to consumers.
- Kept both APIs strictly read-only: they perform no identity observation,
  profile creation, merge, touch, migration or repair operation.
- Migrated the MB665 Community Footprint consumer to the new API. Runtime
  modules outside `Mediabot::Achievements` no longer reference
  `ACHIEVEMENT_PROFILE` or `ACHIEVEMENT_IDENTITY` directly.
- Preserved conservative failure semantics: missing and ambiguous identities
  are reported instead of choosing a plausible user.
- Real development validation confirmed that `teuk` resolves through the
  authoritative registered nickname path while `Te[u]K` resolves through the
  durable alias path, both to `id_user=1`; `known_aliases` returned the stored
  `Te[u]K!teuk@teuk.org` evidence. The probe was SELECT-only.
- Focused identity/profile regression passed `182/182`; the fast validation
  lane passed `5191/5191` in 180 seconds with `RC=0`.
- No database schema, migration, configuration key or identity-data rewrite was
  added.


### mb668 — reward the people who build the channel's shared memory
- Added five contribution-driven achievements backed by existing community
  content: `Archivist` (10 quotes), `Master Archivist` (50 quotes),
  `Lorekeeper` (10 factoids), `Encyclopedist` (50 factoids), and `Curator`
  (10 quotes plus 10 factoids).
- Kept QUOTES and FACTOID as the source of truth. After a successful quote or
  factoid write, Mediabot rereads the registered user's current contribution
  totals and persists Achievement progress from that state instead of blindly
  incrementing a second counter.
- Made retries and factoid UPSERTs naturally idempotent for Achievement
  progression: repeated writes cannot inflate community merit beyond the
  actual content currently attributed to the user.
- Reused the durable Achievement identity/profile layer so contributions are
  credited to the registered user rather than to a transient IRC nick.
- Hardened quote insertion after runtime validation exposed an ordering bug:
  the QUOTES `last_insert_id` is now captured before Achievement progress or
  unlock writes can change the connection's most recent INSERT id.
- Runtime validation on `#radiocapsule` unlocked `Archivist` for `Te[u]K`.
  The initial test exposed the insert-id bug (`735723` was reported for the
  real quote id `55`); after the fix, a second quote correctly returned id
  `56` and that exact id was successfully deleted.
- A post-commit complete-suite checkpoint exposed one stale MB659 test
  assumption: `841_mb659_enriched_profile.t` still hard-coded the old visible
  Achievement denominator (`32`) and used real-looking `Balibalo` /
  `#radiocapsule` fixtures. The test now derives the visible total from the
  Achievement registry and uses synthetic fixture names.
- Focused regression passed `213/213`; the fast validation lane passed
  `5191/5191` in 179 seconds with `RC=0`; after the MB659 test hardening, the
  complete suite passed `13837/13837` in 955 seconds with `RC=0`.
- No database schema, migration, configuration key or new persistence layer
  was added.


### mb667 — turn channel history into a yearly story
- Added the public `yearbook` command: `yearbook` selects the last completed
  calendar year, while `yearbook YYYY` requests a specific year.
- Built the retrospective from existing channel history instead of introducing
  another persistence layer: total messages and voices, busiest month, peak
  day/hour, top voices, and quote/factoid contributions are combined into a
  compact five-line IRC summary.
- Made historical coverage explicit. The current year is labelled
  `year to date`, incomplete historical years report their actual recorded
  range, and years with no usable channel history fail cleanly instead of
  fabricating an empty retrospective.
- Reused the existing archive-aware history layer and `OnThisDay` content
  policy. The command performs two bounded historical gathers plus one
  quote/factoid query through `CommandAsync`, with a 60-second parent-side
  cooldown.
- Validated the archive design against the real Undernet production history:
  `#quebec` exposes public/action history back to 2018, with the 2024 boundary
  split cleanly between archive and live storage. The complete 2025 year
  contains 19,177 messages from 997 distinct voices.
- Runtime validation on the development bot succeeded for `#radiocapsule`
  2026, including `year to date`, peak activity, top voices and contribution
  counts. The no-argument path correctly selected 2025 and handled the absence
  of data on that development channel.
- Full-suite validation exposed and fixed two older contract issues encountered
  by the new coverage: MB666 `awards` no longer uses real `UNION ALL` SQL, and
  the MB577 gather-scope regression is now whitespace-insensitive.
- Focused regression passed `225/225`; the complete suite passed
  `13784/13784` in 956 seconds with `RC=0`.
- No database schema, migration, configuration key or new persistence layer
  was added.


### mb666 — celebrate the people shaping a channel
- Added the public `awards` command with a default 7-day window and an optional
  reviewed 30-day window: `awards` / `awards 7d` / `awards 30d`.
- Added six compact social awards from existing data: Top Voice, Night Owl,
  Karma Magnet, Generous Soul, Archivist and Lorekeeper.
- Kept the aggregation bounded and asynchronous: one archive-aware
  `CHANNEL_LOG` gather plus one karma query and one quote/factoid query, all
  constrained to the selected 7- or 30-day window and executed through the
  existing `CommandAsync` worker path.
- Added a 20-second parent-side cooldown for the cross-feature aggregation and
  integrated `awards` into public dispatch, help metadata and the social command
  category.
- Preserved the database contract: no schema change, migration, configuration
  key or new persistence layer, and no `ORDER BY RAND()` history scan.
- Hardened the test infrastructure encountered during validation: MB333 no
  longer assumes a hard-coded standalone TAP total, and MB666 output uses
  `\x{2014}` for em dashes so wide-character strings remain compatible with
  the existing MB620 encoding guard.
- Runtime validation succeeded on `#radiocapsule` for both 7-day and 30-day
  windows. Focused regression passed `107/107`; the normal fast validation lane
  passed `5189/5189` in 178 seconds.


### mb665 — connect profiles to their wider community footprint
- Enriched the existing `profil` / `profile` view with a compact community
  contribution line built from already-persisted quote and factoid ownership.
- Kept the existing profile history budget unchanged: MB665 adds no new
  `CHANNEL_LOG` gather and leaves the three existing historical gathers intact.
- Added an isolated, read-only community-footprint helper instead of growing the
  main profile query path into another historical aggregation layer.
- Reused the durable MB646 Achievement identity graph when an IRC nick such as
  `Te[u]K` differs from its registered `USER.nickname`. Alias resolution is
  conservative: an ambiguous mapping is never guessed.
- Runtime validation on the dev instance resolved `Te[u]K` to the registered
  contributor and correctly displayed `28 quotes` on `#radiocapsule`, matching
  the database probe.
- Added MB665 regression coverage for registered-identity bridging, quote and
  factoid attribution, ambiguity-bounded resolution, and preservation of the
  existing profile scan contract.
- Focused regression passed `36/36`; the normal fast validation lane passed
  `5187/5187` in 179 seconds.
- No database schema, migration, configuration, new command, new worker,
  service or systemd change.


### mb664 — take a bounded trip through channel history
- Added the public `memory` command: a deliberately different companion to
  `onthisday` that takes the user to a bounded historical day instead of
  looking up the same calendar date in previous years.
- Reused the existing channel-history content policy and `+OnThisDay` opt-out,
  including live/archive gathering, without adding a new chanset, migration or
  database schema.
- Historical selection avoids `ORDER BY RAND()` and unbounded history scans:
  it uses indexed time seeks, then limits aggregation, top-talker and quote
  selection to one selected day.
- Runs through the established `CommandAsync` isolated-worker contract so
  historical database work cannot block the IRC event loop. Worker output is
  emitted as direct NOTICE intents for safe replay by the parent process.
- Added focused MB664 regression coverage for bounded SQL/archive behaviour,
  public dispatch, async execution, help/category integration and output
  replay.
- Runtime validation on the dev instance successfully returned a real
  `#radiocapsule` memory. Focused async regression passed `91/91`; the normal
  fast validation lane passed `5187/5187` in 178 seconds.
- No database schema, migration, configuration, service or systemd change.


### mb663 — close the operational documentation loop
- Made `tools/mediabot_doctor.pl` visible from the main README with practical
  examples for normal, strict, JSON and domain-scoped diagnostics, plus the
  operational meaning of `READY`, `DEGRADED` and `UNSAFE`.
- Added the missing MB646 upgrade runbook for existing instances: pre-migration
  Doctor inspection, database backup, migration, schema/migration verification,
  restart through the normal service contract and post-restart Doctor check.
- Documented the important distinction between the supported legacy JSON
  runtime fallback and update safety: a pre-MB646 instance may still run on
  JSON, while the Doctor correctly reports the missing required DB schema as
  `UNSAFE` until the migration is installed.
- Documented same-deployment-family archive recovery, idempotent live JSON
  import, successful `.migrated-<timestamp>` archival, rollback behaviour and
  the already-populated MB646 path.
- Documentation/metadata only: no runtime code, database schema, migration,
  configuration, service or systemd behaviour changes.


### mb662 — opt-in conservative fast-lane parallel pilot
- Added `t/fast_parallel.pl` as a deliberately separate MB661 acceleration
  experiment. It reuses `--fast --list-selected` as the source of truth instead
  of reimplementing test classification or fast-lane membership.
- Only selected non-sentinel tests whose primary class is `PURE` may overlap.
  The 11 cross-cutting MB661 sentinels always run afterwards in a separate
  serial stage; unexpected non-PURE non-sentinels fail closed.
- The pilot supports two to four jobs, deterministic plan-only inspection and
  an optional aggregate assertion-count check against a known serial `--fast`
  reference. Every selected fast-lane file must appear exactly once in either a
  parallel shard or the serial sentinel stage.
- Default `t/test_commands.pl`, serial `--fast` and the full suite remain
  unchanged. MB662 is opt-in evidence gathering before any parallel execution
  can be promoted into the normal validation workflow.

### mb661 — deterministic fast validation lane
- Added an explicit `--fast` development-validation lane to
  `t/test_commands.pl`. It selects every test whose mb660 primary class is
  `PURE`, then adds a small reviewed set of cross-cutting sentinels for runner
  isolation, dispatch, startup integrity, profiling/classification and module
  structure.
- The sentinel manifest is fail-closed: if a required sentinel is renamed or
  removed, `--fast` refuses to run instead of silently weakening its coverage.
  `--fast --class-summary` and `--fast --list-selected` expose the exact lane
  without executing it.
- Existing `--filter`, `--class` and `--exclude-class` selectors may further
  narrow the fast lane for diagnosis; they never expand it. Default execution
  with no `--fast` option remains the complete suite.
- The first real-host fast-lane profile showed that `PURE` is not synonymous
  with quick: a small set of timing-heavy PURE tests dominated runtime. MB661
  therefore keeps an explicit profiler-backed slow manifest; those tests stay
  in targeted regressions and the default full suite, while mandatory sentinels
  always override the optimisation manifest.
- The runner labels fast execution explicitly as development validation and
  states that it is **not equivalent to the full suite**. No parallelism,
  reordering or hidden skip mechanism is introduced in mb661.
- Normal development can now combine targeted regression tests with `--fast`,
  while the full suite remains the global checkpoint for cross-cutting changes
  and release validation.

### mb660 — conservative test classification
- Added a reusable test classifier with the roadmap's `PURE`, `FILESYSTEM`,
  `PROCESS`, `DB` and `NETWORK` capability families. Classification is
  deliberately conservative: source touchpoints and isolated-TAP execution are
  recorded even when an external dependency is mocked.
- `t/test_commands.pl` can now select tests with repeatable/comma-separated
  `--class` and `--exclude-class` filters, print a no-execution
  `--class-summary`, or list the exact selected files and their tags with
  `--list-selected`.
- Capability tags may overlap; each file also receives one primary reporting
  class using conservative precedence. These labels are explicitly **not**
  parallel-safety certification, and mb660 adds no jobs/parallel executor,
  reordering or implicit test skipping.
- Default runner behaviour remains the same when no classification options are
  supplied. New regression coverage validates synthetic/real classifications,
  isolated-process tagging, filtering, invalid-class rejection and the
  inspection-only CLI paths.
- This completes the classification foundation requested after the mb650
  profiler so later fast/parallel lanes can be designed from explicit metadata
  instead of blindly parallelising the full suite.

### mb659 — richer `!profil` progression card
- Enriched `!profil` / `!profile` with Achievement progress already persisted by
  the normal feature paths: best activity streak, Night Owl and Early Bird
  message counters, and the longest observed comeback now sit beside the
  existing activity, karma, trivia and 24-hour profile signals.
- Added a single spoiler-safe `Next:` goal using the existing
  `Achievements::next_goals()` ordering. Locked mb658 secret achievements remain
  invisible even when their hidden threshold is closer than every public goal.
- The visible achievement X/Y counter keeps the mb658 secret-denominator rule.
  No new `CHANNEL_LOG` gather or direct profile SQL query is introduced: the
  new values come from `progress_for_nick()` and the already-loaded Achievement
  registry.
- Added regression coverage for the rendered profile, hidden-secret safety and
  the invariant that `!profil` still owns exactly three historical gathers and
  its two pre-existing direct karma/trivia query sites. No schema, migration or
  configuration change is required.

### mb658 — secret achievements
- Added three deliberately hidden legendary achievements that extend counters
  Mediabot already persists: **The Witching Hour** (5,000 night messages),
  **Eternal Flame** (365 consecutive active days) and **Phoenix Rising**
  (returning after at least 365 days away).
- Locked secrets are excluded from `!achievements list`, `!achievements
  progress`, closest-goal suggestions and visible achievement denominators.
  Their name, condition, threshold and progress therefore remain undisclosed
  until the normal unlock announcement reveals them.
- Once unlocked, a secret behaves like any other achievement: it appears in the
  user's achievement view and joins the visible total. `!profil` follows the
  same rule so its X/Y counter cannot leak undiscovered secrets.
- The three secrets reuse `night_messages`, `activity_streak_days` and
  `comeback_days`. The night secret participates in the existing MB657
  hour-band query; streak/comeback reuse their existing checks. No new
  historical scan, table, migration or configuration key is required.

### mb657 — measurable Night Owl ladder
- Turned the existing **Night Owl** (50 messages between 00h-05h) into the
  first measurable rung of a three-level ladder: **Midnight Regular** (250)
  and **Creature of the Night** (1,000) reuse the same `night_messages`
  progress counter. Existing **Early Bird** also becomes measurable through
  `morning_messages`.
- Reused the already-existing hour-band check rather than adding another
  `CHANNEL_LOG` query. One result now feeds both progress counters and all
  hour-based unlock decisions.
- Replaced the historical `GROUP BY HOUR(ts)` path with two conditional
  aggregate sums in one query, avoiding the temporary/filesort grouping while
  preserving the 00h-05h and 06h-08h semantics.
- The mb450 short-circuit now derives its floor from the lowest still-locked
  configurable hour-band threshold instead of hard-coding 50, so lower
  `[achievements]` overrides cannot be accidentally made unreachable.
- The existing one-scan-per-hour throttle remains in place. No table,
  migration or new configuration key is required.

### mb656 — comeback achievements
- Added three user-facing comeback milestones based on the existing `USER_SEEN`
  history: **Welcome Back** (7 days), **Long Time No See** (30 days) and **The
  Return** (90 days). They share the monotonic `comeback_days` progress counter.
- JOIN handling samples the previous `USER_SEEN.seen_at` **before** the normal
  JOIN upsert refreshes it, but stores only a bounded in-memory candidate.
  Merely joining a channel therefore cannot create or touch an Achievement
  profile.
- The candidate is consumed on the user's first public message only after
  mb646 `observe_identity()` has resolved the live nick/user@host/channel
  identity. Clearly incompatible old/current hostmasks are rejected so a
  recycled nick cannot inherit somebody else's absence.
- Pending comeback candidates are capped at 200 and expire after 24 hours.
  Multiple channel JOINs preserve the first long-absence sample instead of
  replacing it with the freshly updated `USER_SEEN` timestamp.
- No new table, migration or configuration key is required.

### mb655 — activity streak achievements
- Added three user-facing streak milestones that reuse the existing `!streak`
  career calculation: **On a Roll** (7 consecutive active days), **Habit
  Formed** (30 days) and **Streak Master** (100 days).
- The milestones share the persistent `activity_streak_days` progress counter,
  so `!achievements progress` and next-goal rendering can show streak progress
  without a new table or schema change.
- `!streak` records the already-computed **best-ever** run rather than adding a
  second `CHANNEL_LOG` scan to the message hot path. Progress is monotonic: a
  later broken streak cannot erase past merit.
- Only checking one's **own** streak may update Achievement persistence. Looking
  up another nick remains read-only and cannot create/touch that person's
  durable Achievement profile as a side effect.
- Existing configurable achievement thresholds continue to apply through the
  generic `[achievements]` override mechanism; no new configuration key is
  required.

### mb654 — read-only achievement identity diagnostics
- Added `Mediabot::Achievements::identity_profile_diagnostic()` to explain the
  current durable per-channel profile, registered USER anchor, alias set, unlock
  count and progress-counter count without observing, touching, creating or
  merging an identity.
- The diagnostic queries MariaDB with `SELECT` statements only and deliberately
  avoids `_channel_id()`, `_profile_id_for()` and `observe_identity()` so an
  operator inspection cannot refresh caches or mutate persistence state.
- Nick-only ambiguity is reported rather than guessed: if multiple durable
  profiles match the requested nick on one channel, every candidate is shown
  and no profile is selected.
- Legacy JSON installations report the historical nick+channel key and merit
  counts but explicitly state that no durable alias graph exists.
- Added Partyline `.achievementprofile <nick> <#channel>` as a bounded, read-only
  rendering of those facts. Alias display is capped at 20 records.
- Historical merge reasons are not invented: mb646 never stored an audit trail,
  so the command distinguishes current durable evidence from unknowable past
  resolution decisions. No database schema change is required.

### mb653 — Trivia migrated to shared AsyncWorker
- `_trivia_fetch_async()` now delegates pipe/fork ownership, `watch_process`,
  bounded child transport, timeout escalation and callback-once finalisation to
  `Mediabot::AsyncWorker`; Trivia keeps only fetch policy, stage diagnostics and
  its established IRC-facing result vocabulary.
- The shared AsyncWorker protocol now supports bounded newline-delimited
  progress records before the one terminal result record. Existing consumers
  that do not need progress remain compatible and may ignore the emitter.
- Trivia preserves its existing operational limits: 24s default/30s capped
  outer timeout, 0.5s TERM grace, 1.5s liveness backstop, the synchronous
  no-event-loop compatibility path, and the historical 20 KiB per-result
  safety check inside the Trivia child.
- MB396 stage diagnostics survive the migration: `_trivia_fetch_sync()` streams
  safe progress metadata through `on_progress`, so timeout/failure reports still
  retain the last observed stage without logging remote question payloads.
- Shared worker terminal states are adapted back to the established Trivia
  error classes (`worker_timeout`, `worker_failed`, `worker_payload`,
  `worker_decode`, etc.) together with exit/signal/output/elapsed metadata.
- Tests 541/613/614 now verify delegation rather than requiring another private
  subprocess implementation in `UserCommands.pm`; test 833 extends the shared
  contract with ordered progress transport and test 835 covers the Trivia
  adapter, progress diagnostics, timeout translation and launcher failure.
- This remains an incremental migration: Achievements, CommandAsync and YouTube
  are deliberately untouched.

### mb652 — version checker migrated to shared AsyncWorker
- `getVersion_async()` is the first production consumer migrated to
  `Mediabot::AsyncWorker`; the version checker no longer owns its own
  pipe/fork, `watch_process`, stream, timers or TERM/KILL lifecycle.
- The shared worker now owns subprocess transport, bounded JSON envelopes,
  process completion and timeout escalation while `Mediabot::Helpers` keeps
  only version-specific policy: cached-local fallback, remote-version
  validation and operator-facing failure wording.
- The historical no-event-loop synchronous compatibility path is preserved for
  startup/tests and callers that cannot use IO::Async.
- Version-worker limits are preserved (`max_output=1024`, TERM grace 0.2s,
  liveness grace 2s), as are the established reasons for timeout, signal,
  non-zero exit, empty/invalid payload and worker setup failure.
- A `getVersion()` exception is still converted inside the child into a clean,
  bounded `version check crashed: ...` reason rather than becoming a silent
  `Undefined` remote version.
- Historical lifecycle tests 539/818/820–823 now verify delegation instead of
  requiring a private duplicate implementation in `Helpers.pm`; test 833 keeps
  the remaining consumers protected from an accidental big-bang migration.
- New test 834 exercises the version adapter contract, AsyncWorker argument
  wiring, child success/crash policy and terminal error translation. Trivia,
  Achievements, CommandAsync and YouTube remain untouched in this round.

### mb651 — shared AsyncWorker contract
- Added `Mediabot::AsyncWorker`, a consumer-neutral asynchronous subprocess
  contract built on an explicit pipe/fork pair with `IO::Async::watch_process`
  as the normal owner of child completion.
- The shared lifecycle centralises timeout handling, TERM→KILL escalation,
  a forced liveness backstop, bounded child output, JSON child→parent
  envelopes, exit/signal metadata and callback-once finalisation.
- Child exceptions and transport/setup failures become structured results
  instead of leaking dies into the event loop. Explicit cancellation uses the
  same bounded termination path.
- Child processes exit through `POSIX::_exit` and write only to their dedicated
  IPC descriptor. Consumer-specific inherited DB/socket safety remains the
  consumer's responsibility inside the child callback.
- The abstraction deliberately provides no implicit synchronous fallback:
  callers remain responsible for choosing whether a failed async setup may
  fall back, fail closed or retry.
- New test 833 exercises real fork/pipe transport against a deterministic
  event-loop harness: success, structured JSON, child exception, output bound,
  timeout with TERM/KILL, cancellation, setup failure and callback-once races.
- No existing worker consumer is migrated in this round; version, Trivia,
  Achievements, command workers and YouTube keep their current implementation
  until the shared contract is proven independently.

### mb650 — test-suite profiler
- `t/test_commands.pl` gains an opt-in `--profile` mode that measures each test
  file with `Time::HiRes` while preserving the existing execution order,
  assertion accounting and final exit status.
- `--profile-top N` limits the ranked report (default 20) and also enables
  profiling when used on its own. Invalid non-positive limits fail fast.
- The report is sorted slowest-first and records elapsed seconds, runner mode
  (`runner`, `isolated`, `load-error` or `skip`) and assertions contributed by
  each file, plus cumulative per-case time. A leading `!` marks files that
  contributed a failed assertion.
- Profiling includes case loading and execution; standalone TAP subprocess
  cases are timed around their complete isolated lifecycle, so the report
  reflects the cost paid by the real suite rather than only closure runtime.
- Profiling is deliberately observational: this round does not parallelise,
  reorder or skip tests. The measured data is intended to drive the later
  PURE/FILESYSTEM/PROCESS/DB/NETWORK classification before any concurrency is
  considered.
- New test 832 exercises opt-in behaviour, top-N ranking, sorting, preserved
  normal verdicts and invalid-limit handling.
- Profiler clock calls are fully qualified (`Time::HiRes::time`) instead of
  importing `time` into the shared runner namespace. This preserves the normal
  integer `CORE::time()` semantics of loaded test cases, including reminder
  `[at:TS]` parsing.

### mb649 — Mediabot Doctor, round 3 : database + migrations read-only
- Deuxieme passe de normalisation `information_schema` : MariaDB peut exposer
  `COLUMN_DEFAULT` sous forme de token SQL `NULL` ou de litteral deja quote
  (`'irc'`, `''`). Le checker ne transforme plus ces valeurs en faux
  `DEFAULT NULL` / `'''irc'''`; les differences de valeur reelles restent
  visibles.
- Revue terrain du schema drift : le checker ne confond plus les largeurs
  d affichage MariaDB (`BIGINT(20)`, `INT(11)`, etc.) avec des changements de
  type reels. Les charset/collations explicites restent verifies, `DEFAULT NULL`
  nullable et les commentaires de colonne sont canonicalises sans masquer un
  vrai ecart.
- Doctor ne classe plus automatiquement tout `RC=1` du drift checker en
  `UNSAFE` : une table/colonne/donnee de reference requise manquante reste FAIL,
  tandis qu un drift de type/index sans objet requis manquant est WARN/DEGRADED.
  Le checker reste la source de verite ; seule la severite operationnelle est
  contextualisee par Doctor.
- Les migrations avec effets manquants nomment maintenant les effets precis
  (table/colonne/index/contrainte/chanset) et rappellent explicitement que leur
  absence ne prouve pas que le fichier de migration n a jamais ete execute.
  L audit read-only DEV a notamment distingue des tables existantes de leurs
  foreign keys encore absentes au lieu de resumer cela a « migration manquante ».
- Nouveau test 831 pour la normalisation du schema MariaDB et extension du test
  830 pour la severite drift et les details d effets de migration.
- La sonde database reutilise le chemin non fatal
  `Mediabot::DB::connect_isolated_handle()` sans jamais appeler le constructeur
  `Mediabot::DB->new()` qui peut terminer le processus sur erreur. Les secrets
  restent confines a l objet de configuration lexical de la sonde et n entrent
  jamais dans le contexte partage ni dans le JSON de diagnostic.
- Avant toute requete Doctor, la connexion dediee impose
  `SET SESSION TRANSACTION READ ONLY`. Les seules lectures propres au Doctor
  sont des `SELECT`/`information_schema`; aucun DDL/DML de migration n est
  execute.
- Doctor rapporte la base active, le driver/version serveur, le charset/collation
  de session et l etat des quatre tables MB646. Quatre tables presentes =
  stockage MariaDB disponible, aucune = fallback JSON supporte mais WARN, et un
  schema MB646 partiel = FAIL.
- Le schema drift n est PAS reimplemente : Doctor invoque
  `tools/check_schema_drift.pl --strict --types --indexes --ignore-extra --quiet`
  avec un timeout borne. Le checker reste la source de verite pour le schema
  requis et les donnees de reference ; les objets live supplementaires ne sont
  pas assimiles a une rupture de compatibilite.
- La sonde migrations lit uniquement `install/migrations/*.sql` et en extrait
  des effets durables observables (tables, colonnes, index, contraintes et
  lignes `CHANSET_LIST`). Elle compare ces effets a la base en lecture seule et
  utilise exclusivement les etats `observable_effect_present`,
  `observable_effect_missing` ou `indeterminate`. L historique d execution n est
  jamais invente : aucun ledger de migrations n existe.
- Les formes SQL actuellement presentes dans les 18 migrations officielles sont
  couvertes, y compris les ALTER dynamiques de `QUOTES.hits`, l index compose de
  `CHANNEL_LOG`, les foreign keys conditionnelles et les migrations data-only de
  chansets. Une future mutation non modelisee devient `indeterminate` au lieu de
  produire un faux OK.
- Le message filesystem sur `achievements.json` devient neutre : l absence du
  JSON n est plus presentee comme preuve de stockage MariaDB ; c est la sonde
  database qui tranche desormais le mode de persistance.
- Nouveau test 830 pour la connexion non fatale/read-only, la delegation du
  schema drift, les trois etats MB646, les 18 signatures de migrations courantes
  et l interdiction de pretendre qu une migration a historiquement ete appliquee.

### mb648 — Mediabot Doctor, round 2 : systemd + updater/deploiement
- Doctor distingue maintenant trois verites systemd qui ne doivent jamais etre
  confondues : le gestionnaire reel observe dans `/proc/<pid>/cgroup`, le
  marqueur `MEDIABOT_SYSTEMD_UPDATE_SAFE=1` du processus, et le contrat de
  l'unite lu par `systemctl show`. Un marqueur qui pretend « safe » face a une
  unite non conforme devient un FAIL au lieu de masquer le probleme.
- Le contrat MB645 est verifie en lecture seule : `Restart=always`,
  `ExitType=cgroup`, ainsi que la politique d'exit 75
  (`SuccessExitStatus` + `RestartPreventExitStatus`). Aucun restart, daemon-reload
  ou changement systemd n'est effectue.
- La sonde updater reutilise `Mediabot::Update::protected_paths()` et
  `update_eligibility()` au lieu de recopier les regles chemin+hote. Une
  installation volontairement protegee ou un arbre non-`mediabot_v3` est INFO ;
  un updater reellement casse reste WARN.
- Etat Git strictement local : checkout/non-checkout, branche/HEAD, worktree sale
  et divergence par rapport a l'upstream deja en cache. Doctor ne fait aucun
  `fetch`, `ls-remote` ou acces reseau. Un deploiement non-Git est supporte.
- Les archives de deploiement sont groupees par basename EXACT du root courant
  (`<root>.NNN` et `<root>.old.YYYYMMDD_HHMMSS`) ; les familles soeurs sont
  comptees comme ignorees et ne peuvent pas entrer dans le resultat de la
  famille courante.
- Correction terrain du round 1 : `0660`/`0640` sur un groupe de service
  reellement prive n'est plus signale comme trop permissif. Doctor enumere les
  comptes ayant ce GID primaire et les membres supplementaires avant de conclure ;
  un groupe partage reste WARN.
- Les filtres `--domain` conservent maintenant les dependances de collecte :
  `systemd` et `filesystem` executent silencieusement la sonde runtime pour
  obtenir le PID et l'identite de service, sans afficher le domaine runtime si
  l'operateur ne l'a pas demande. Un diagnostic filtre ne peut donc plus changer
  la verite observee.
- Nouveau test 829 pour les contrats systemd/updater, l'isolation des familles
  de deploiement, l'absence de reseau Git et la semantique du groupe prive.
- Validation terrain Undernet : `mediabot.pl` est lance explicitement par
  `/usr/bin/perl`, donc l'absence de bit `+x` sur le script deploye n'empeche
  pas le runtime. Doctor distingue maintenant execution directe (sans `+x` =
  FAIL) et lancement via Perl (sans `+x` = WARN de packaging, runtime viable),
  au lieu de produire un faux FAIL filesystem.
- Correction de severite inter-domaines : le contrat MB645 n'est plus juge
  `UNSAFE` hors contexte. `systemd` collecte silencieusement l'applicabilite de
  l'updater ; un ancien contrat `Restart=on-failure`/`ExitType=main` sans
  marqueur reste INFO lorsqu'une installation utilise volontairement un autre
  mecanisme de deploiement (cas `mediabot3`), mais reste FAIL si l'updater
  integre est applicable. Un marqueur `MEDIABOT_SYSTEMD_UPDATE_SAFE=1` mensonger
  face a une unite non conforme reste toujours FAIL. `--domain updater` collecte
  aussi silencieusement runtime afin de juger les droits avec l'identite du bot.

### mb647 — Mediabot Doctor, round 1 : noyau, modele de faits, sondes locales
- Nouvel outil tools/mediabot_doctor.pl, STRICTEMENT en lecture : il n'ecrit
  rien, ne touche aucune base, n'envoie aucun signal au bot, et ne collecte
  jamais la valeur d'un secret. Perimetre de ce round : noyau + filesystem +
  config + runtime.
- ORCHESTRATEUR, PAS REIMPLEMENTEUR. Le depot contient deja
  check_schema_drift.pl (1077 lignes), startup_integrity_check.pl et
  security_audit.pl : Doctor les invoquera plutot que de refaire leur travail.
  Une seconde analyse de schema divergerait au premier ALTER TABLE.
- L'interface des SEPT sondes est figee des ce round : systemd, updater,
  database et migrations sont DECLARES (avec leur contrainte) mais pas
  implementes. Un domaine silencieux serait indiscernable d'un domaine sain ;
  ils rendent donc un fait « not_implemented » explicite.
- Modele de faits ferme (domain, id, level, summary, detail, SOURCE, data) :
  domaine/niveau/provenance invalides sont refuses au lieu d'etre normalises
  silencieusement. schema_version=1, rendus texte et --json depuis le meme
  modele, avec verdict global READY / DEGRADED / UNSAFE.
- Cinq niveaux dont UNKNOWN, qui n'est PAS une gravite mais l'aveu qu'un fait
  n'a pas pu etre etabli — jamais un OK par defaut, jamais un FAIL alarmiste.
  Regle ecrite apres mb640, ou un eval nu rendait panne reseau et bug de code
  indiscernables.
- SECRETS : leur valeur n'entre pas dans le modele, meme masquee. Masquer au
  rendu serait insuffisant puisque le JSON se recopie dans un ticket ou un
  canal ; on ne conserve que present=true/false.
- config : les clefs manquantes sont classees required / defaulted / optional
  — une clef absente n'est pas automatiquement un probleme. Les seules clefs
  DB fatales du constructeur actuel sont les vraies mysql.MAIN_PROG_DDBNAME
  et mysql.MAIN_PROG_DBUSER ; aucune clef de connexion fictive n'est inventee.
  Un arbre sans source analysable rend UNKNOWN au lieu de paraitre sain.
- runtime : un PID vivant n'est pas « le bot tourne » — Doctor confirme
  separement le mediabot.pl de CET arbre et le --conf de CETTE instance depuis
  /proc/<pid>/cmdline. Un PID recycle ou une conf differente sont donc visibles.
  L'identite attendue pour les droits filesystem est DERIVEE du processus.
- filesystem : verifie aussi les chemins structurants, le bit executable de
  mediabot.pl, les liens symboliques, les permissions de conf et, quand un
  processus est observe, les droits calcules pour SON uid/groupes plutot que
  ceux de l'utilisateur qui lance Doctor. achievements.json absent reste INFO
  en mode MariaDB ; le round database tranchera le fallback legacy.
- Une sonde qui plante devient un fait UNKNOWN et n'emporte pas
  l'orchestrateur : verifie par test, et constate en execution reelle des la
  premiere passe.
- NOTE POUR LE ROUND DATABASE : ne pas appeler Mediabot::DB->new(), ce
  constructeur peut exit(1) sur une conf invalide et tuerait l'outil.
- Test 828 couvre les REGLES et regressions CLI/runtime/filesystem, non la forme du code des sondes.

### mb645 — l'auto-update et systemd partagent enfin le meme cycle de vie
- TERRAIN (nbot) : la mise a jour clonait, validait, preservait la conf/le
  cerveau et activait correctement la nouvelle release, puis le bot restait
  arrete. Cause : `deploy_update.sh` envoie SIGTERM, Mediabot termine proprement
  (`exit 0`) et le template publie utilisait `Restart=on-failure`.
- DIAGNOSTIC SYSTEMD : l'echec initial de l'unite sur nbot n'etait PAS lie au
  template `bash -lc`/`stdbuf` : un ancien processus Mediabot possedait encore
  le verrou PID. Le template multi-instance eprouve sur teuk.org est donc
  conserve (`EnvironmentFile=/etc/default/mediabot-%i`, `BOT_DIR/BOT_BIN/BOT_CONF`).
- CONTRAT : le template passe a `Restart=always` + `ExitType=cgroup`.
  L'updater, fork/setsid depuis le bot, reste membre du cgroup de l'unite :
  systemd attend ainsi la fin de la restauration/rotation avant de redemarrer
  la nouvelle release. Aucune course ne depend plus des 10 secondes de
  `RestartSec`.
- COMPATIBILITE : `Restart=always` permet aussi a une release plus ancienne,
  dont le handler SIGTERM sort avec status 0, de revenir apres sa premiere
  auto-update vers le code courant.
- ARRET VOLONTAIRE : le nouveau template exporte
  `MEDIABOT_SYSTEMD_UPDATE_SAFE=1`. Avec ce marqueur, `die` et Partyline `.die`
  memorisent l'exit 75, declare a la fois dans `SuccessExitStatus=75` (arret
  volontaire = succes) et `RestartPreventExitStatus=75` (aucun restart). Sans le
  marqueur (ancien template `Restart=on-failure` ou lancement manuel), ils
  gardent l'exit historique 0 : une mise a jour du code seule ne transforme
  donc jamais `die` en restart involontaire.
- FAIL-CLOSED : `deploy_update.sh` identifie l'unite depuis le cgroup du PID
  cible et verifie `Restart=always` + `ExitType=cgroup` AVANT SIGTERM. Une
  ancienne/mauvaise unite fait echouer l'update sans couper le bot.
- DOCUMENTATION : `ExitType=cgroup` requiert systemd >= 250 pour le contrat
  d'auto-update. Le template public et la documentation systemd restent
  multi-instance et ne codent aucun chemin dev en dur.
- Nouveau test 825 : verrouille le template eprouve, le contrat systemd,
  l'ordre garde->SIGTERM, l'exit 75 de `die`/`.die` et la compatibilite
  SIGTERM des anciennes releases.

### mb644 — la frontiere IRC decode enfin le texte une seule fois
- DIAGNOSTIC TERRAIN : un probe sur `#teuk` a mesure le texte livre par
  Net::Async::IRC : `utf8_flag=0`, avec les vrais octets UTF-8 (`C3 A9` pour
  `é`, `C5 93` pour `œ`). Un second probe DB a montre l'autre cote de la
  frontiere : DBD::MariaDB 1.24 rend les colonnes texte comme chaines Perl
  Unicode (`utf8_flag=1`). Injecter directement les octets IRC dans DBI
  reproduit exactement le double encodage `é -> Ã©` (`C3 A9 -> C3 83 C2 A9`).
- FIX : `Mediabot::Helpers::decode_irc_text()` devient la frontiere unique
  fil IRC -> application. Un PRIVMSG UTF-8 valide est decode UNE fois juste
  apres extraction des hints ; une chaine deja Unicode reste inchangee et une
  entree legacy/invalide reste en octets, sans hypothese destructive.
- SECURITE DE REPRESENTATION : `Encode::LEAVE_SRC` empeche le decode strict de
  consommer/modifier sa source — le bug du probe temporaire qui avait vide
  `[LIVE]` ne peut donc pas se reproduire dans le helper. Les commandes privees
  portant des credentials (`login`, `pass`, `register`, `identify`, etc.)
  conservent volontairement leurs octets historiques afin de ne jamais changer
  la semantique d'un mot de passe existant.
- HAILO : les trois anciens `decode("UTF-8", $what, ...)` du handler principal
  disparaissent ; l'entree directe `mbHandleNickTriggered` reutilise le helper
  idempotent au lieu de tenter un second decode.
- DB : aucun attribut DBD::MariaDB exotique, aucun changement de schema, aucun
  changement de connexion. Le correctif agit avant les binds texte, la ou les
  representations divergent reellement.
- Nouveau test 824 : octets UTF-8 reels, chaine deja decodee, ASCII, octets
  invalides, non-mutation de la source, ordre de la frontiere dans PRIVMSG,
  disparition du probe et absence de double decode Hailo.

### mb643 — le worker de version adopte le pipe/fork eprouve en production
- TERRAIN (nbot/Epiknet) : mb642 supprimait le faux
  `version check worker could not be reaped`, mais `m update` pouvait ensuite
  rester suspendu sans reponse finale. Le test reel sur l'instance Epiknet a
  reproduit le hang.
- CAUSE : le worker utilisait encore le `open(..., '-|')` special de Perl tout
  en confiant le meme PID a `IO::Async::watch_process()`. Ce piped-open garde
  sa propre gestion de processus et ne constitue pas une base saine pour le
  watcher IO::Async.
- FIX : `getVersion_async` suit maintenant le pattern deja eprouve par le
  worker Achievements : `pipe()` explicite, `fork()` explicite, fermeture des
  extremites inutiles, ecriture du JSON sur le descripteur enfant et
  `watch_process()` comme proprietaire unique de la fin du processus.
- LIVENESS : apres le timeout, TERM puis KILL restent inchanges ; une garde de
  finalisation forcee a +2 s garantit qu'une notification de processus perdue
  ne peut plus laisser la commande IRC pendue indefiniment.
- VALIDATION TERRAIN : sur nbot/Epiknet, `m update` repond en ~1 s avec la
  version locale et la version GitHub identiques puis `Already up to date`.
- Nouveau test 823 : verrouille le pipe/fork explicite, l'absence de piped-open,
  le descripteur d'ecriture dedie, `watch_process()` et la garde de liveness.

### mb642 — le worker de version laisse IO::Async recolter son propre enfant
- TERRAIN (#teuk) : `m update` terminait en ~1 seconde avec
  `version check worker could not be reaped` alors que le fetch distant avait
  le temps de reussir. Ce n'etait pas un echec GitHub : le parent et IO::Async
  se disputaient le meme PID.
- CAUSE : `getVersion_async` pollait `waitpid(..., WNOHANG)` alors que la boucle
  IO::Async possede deja SIGCHLD et la collecte des processus. Le projet avait
  deja corrige exactement cette course dans le worker YouTube (MB321) avec
  `watch_process()`, mais le worker de version avait reintroduit l'ancien
  schema.
- FIX : le PID est desormais enregistre avec `watch_process()` ; le statut brut
  fourni par IO::Async alimente les diagnostics signal/exit. Tout `waitpid`
  manuel disparait de `getVersion_async`. Le timeout conserve TERM puis KILL,
  et la fin attend toujours a la fois le statut enfant et EOF (sauf timeout).
- Si la boucle ne sait pas surveiller les processus, ou si l'enregistrement du
  watcher echoue, le callback recoit une raison explicite sans bloquer l'IRC.
- Le diagnostic `version sources` ne pretend plus qu'un override est actif
  quand les URL GitHub integrees sont utilisees : il indique comment definir
  `update.VERSION_URL` pour les remplacer.
- Tests 539/821 adaptes ; nouveau test 822 verrouille la propriete SIGCHLD par
  IO::Async, l'absence de `waitpid` manuel et le libelle source non trompeur.

### mb641 — derniere garde : aucun chemin terminal du worker ne reste muet
- AUDIT pre-commit de mb640 : la promesse « ne jamais echouer en silence »
  restait fausse sur quatre chemins rares mais reels. Un echec de `open(...,
  '-|')` appelait encore le callback sans raison ; un `waitpid` impossible, un
  enfant termine par signal/exit non-zero et un payload JSON tronque mais non
  vide pouvaient eux aussi rendre `github: Undefined` sans explication.
- Chaque terminaison a maintenant sa raison propre, monoligne et bornee :
  worker impossible a lancer, impossible a reap, signal, code de sortie,
  resultat vide ou resultat invalide. Le timeout garde son message specifique.
- Le fallback local est normalise comme les autres chemins (`Undefined` plutot
  qu'un undef Perl brut). Aucun comportement nominal ni politique HTTP/TLS ne
  change.
- Nouveau test 821 : verrouille toutes les sorties terminales et interdit le
  vieux callback a deux arguments sur l'echec de creation du worker.

### mb640 — le check de version cesse d'echouer en silence (deux bugs a moi)
- TERRAIN (#teuk, deux fois) : « local: 3.4dev-... | github: Undefined » puis
  « Cannot check: version could not be determined », sans la moindre raison,
  alors que mb638/mb639 etaient censes en fournir une. Deux defauts, tous
  deux introduits par moi.
- (A) mb637 forgeait un client HTTP a part avec « verify_SSL => 1 ». Or tout
  le bot passe par Mediabot::External::_make_http, dont le commentaire dit
  exactement pourquoi : « verify_SSL defaults to 0 for OVH/Kimsufi
  compatibility ». Le serveur cible EST un Kimsufi/OVH : la verification
  echouait instantanement — d'ou une reponse en UNE seconde la ou un blocage
  reseau aurait consomme tout le delai. Le fetch reutilise desormais le
  client commun : une seule politique TLS pour tout le bot.
- (B) Plus grave : une EXCEPTION de getVersion etait avalee par un eval nu.
  Le fils n'ecrivait alors rien, le parent retombait sur le local EN CACHE, et
  aucune raison n'existait — bon local, « Undefined », zero explication : la
  capture, mot pour mot. Une panne reseau et un plantage du code produisaient
  le meme ecran. L'exception devient une raison (« version check crashed:
  ... »), sur le chemin fork COMME sur le chemin sans event loop, nettoyee du
  « at ... line N » et bornee a 200 caracteres.
- Un fils muet (payload vide ou illisible) produit lui aussi sa raison, sans
  jamais ecraser une raison deja connue.
- BUGS DE TEST PREEXISTANTS corriges au passage : la suite livree arrivait
  ROUGE (12796/12798). Deux assertions de la passe mb639 etaient fausses —
  « scalar(liste) » rend le DERNIER ELEMENT et non le compte, et le cas
  « URL invalide => deux sources essayees » reutilisait une reponse en SUCCES,
  qui arrete legitimement la boucle a la premiere URL. Le code etait juste,
  les attentes ne l'etaient pas.
- Pins 138 et 207 suivent le client commun. Test 820 (21 assertions) : usage
  du client partage, absence de tout client forge a part, exception -> raison
  sur les deux chemins, message propre et borne, fils muet, et chemin nominal
  qui n'invente aucune alarme.

### mb639 — garde pre-commit : le diagnostic distant tient ses propres promesses
- AUDIT de mb638 : `update.VERSION_URL` etait documente comme un override qui
  force UNE URL, mais le code la placait seulement devant les deux URL GitHub.
  Une URL explicite remplace desormais la liste par defaut ; une valeur invalide
  est ignoree et conserve les deux URL integrees.
- `VERSION_TIMEOUT` est maintenant un delai PAR URL et le timeout du worker
  asynchrone est calcule pour laisser a toutes les URL selectionnees le temps
  d'etre essayees. Le `timeout => 8` fixe de `update_ctx` annulait sinon le fils
  au moment ou la premiere URL lente expirait, avant le miroir.
- Le support SSL n'est exige que si la liste choisie contient HTTPS : un
  `VERSION_URL=http://...` explicite reste utilisable sur un reseau de confiance.
- Un HTTP 200 n'est accepte que si le corps est une vraie version Mediabot
  comprise par `_version_parts`. Une courte page HTML sur une seule ligne ou
  un texte de proxy ne peut donc plus passer pour une version.
- `getVersion` efface son ancienne raison d'echec avant chaque tentative :
  une erreur reseau precedente ne peut pas etre recyclee si, au check suivant,
  c'est la version locale qui devient illisible.
- Test 818 renomme mb638 et etendu de 23 a 33 assertions ; nouveau test 819
  (12 assertions) pour le budget worker, l'override URL reel et l'absence de
  raison stale.

### mb638 — « update » dit POURQUOI la version distante manque
- TERRAIN (#teuk) : « local: 3.4dev-... | github: Undefined » puis « Cannot
  check: version could not be determined » — aucune prise pour l'operateur.
- CAUSE, et c'est un defaut de conception de mb631 : la commande s'appuie sur
  getVersion_async, dont le FILS tourne avec un logger volontairement muet
  (_SilentLogger, pour ne pas doubler les traces de demarrage). getVersion
  journalisait bien « Failed to fetch version from GitHub: HTTP 599 », mais
  dans le fils cette ligne partait au neant. Une panne reseau et une absence
  de version devenaient donc indiscernables — et le diagnostic impossible a
  distance.
- Le fetch distant devient une fonction unique, Helpers::fetch_remote_version,
  qui rend (version, RAISON). getVersion la consomme — plus de seconde
  implementation de la requete. La raison traverse le tuyau enfant -> parent
  (3e valeur du payload JSON) et arrive au callback en 3e argument ; les
  appelants historiques qui n'en veulent pas l'ignorent.
- Chaque mode de panne a desormais sa phrase : HTTPS indisponible (« install
  IO::Socket::SSL and Net::SSLeay » — HTTP::Tiny ne fait pas d'https sans
  eux), HTTP <statut> avec le detail reseau que HTTP::Tiny place dans le corps
  d'un 599, fichier vide, contenu qui n'est pas un fichier VERSION (une page
  de proxy ou de portail captif n'est JAMAIS prise pour une version), et
  depassement de delai.
- Deux URL sont essayees — raw.githubusercontent.com puis le miroir
  github.com/<repo>/raw/<branche> — parce qu'un pare-feu, un proxy ou une
  route IPv6 morte peut n'en bloquer qu'une. La conf peut en imposer une
  (update.VERSION_URL) et regler le delai (update.VERSION_TIMEOUT).
- La commande affiche la raison ET le point de lecture, avec le moyen de le
  changer. Quand aucune raison n'est connue, le message generique subsiste.
- Pins 138 et 207 evolues : ils verrouillaient la requete DANS getVersion ;
  ils verrouillent desormais les memes garanties (aucune sortie shell, appel
  reseau sous eval, exception conservee) la ou elles s'appliquent.
- Test 818 (23 assertions) : chaque mode de panne avec sa raison, les deux URL
  essayees, l'URL de conf prioritaire et une URL invalide ignoree, le BOM, la
  traversee du tuyau, l'affichage par la commande, et le chemin nominal intact.

### mb637 — l'identite du canal source est canonique, pas celle tapee
- AUDIT pre-commit de mb636 : la cible explicite etait verifiee via la cle
  `lc(...)` du cache des canaux, mais la graphie fournie par l'operateur
  continuait ensuite dans SQL, les chansets et surtout la cle memoire
  `summary_last:<canal>`. `#35+ANS` puis `#35+ans summary last` pouvaient donc
  creer deux timelines pour le meme canal IRC.
- Apres reconnaissance, la branche recupere desormais le nom canonique via
  l'objet `Channel->get_name` et n'utilise plus que cette identite stable pour
  les lectures, la langue, les annonces et l'horodatage `last`.
- Le test 817 utilise maintenant de vrais petits objets Channel et couvre une
  cible saisie avec une casse differente : bind SQL et annonce retombent tous
  deux sur `#35+ans`. 34 assertions au total dans le test cible.

### mb636 — « ai [#canal] summary » : resumer un autre canal depuis une console
- Nouvelle forme : « ai #35+ans summary » lit l'historique du canal NOMME au
  lieu du canal courant. Le jeton se place avant le mot summary et n'est
  reconnu QUE la — sans quoi « ai #linux c'est quoi ? » perdrait son premier
  mot au lieu de partir en question au modele.
- DEUX canaux desormais distincts, et tenus separes dans tout le corps de la
  sous-commande : $src_channel (celui qu'on LIT : requetes, comptage,
  horodatage du dernier resume, langue, libelle de l'annonce) et $channel
  (celui ou l'on PARLE : destination de « public »). Sans cible, les deux
  valent le canal courant — comportement historique strictement inchange.
- NIVEAUX. Administrator+ pour resumer, comme avant. Master+ EN PLUS pour
  publier le resume d'un AUTRE canal sur le canal courant : lire ailleurs
  pour soi et le recracher devant une audience qui n'etait pas dans la
  conversation sont deux gestes de nature differente — les gens du canal
  resume n'ont pas choisi ce public. La porte ne se leve que pour ce cas, et
  un refus n'execute AUCUNE requete.
- Un canal que le bot ne connait pas est annonce comme tel au lieu de rendre
  « aucun message trouve », qui laissait croire a un salon vide.
- La langue suit le canal RESUME (c'est sa conversation) ; un jeton force
  gagne toujours.
- Syntaxe canonique reecrite : le canal, la destination et les deux niveaux y
  figurent, avec les exemples demandes. Pins 630/791/806/813 alignes.
- Test 817 (31 assertions) : les quatre formes historiques inchangees, la
  cible explicite en notice, le croisement public refuse a un Administrateur
  SANS toucher la base puis accorde a un Master, le canal inconnu, la
  non-capture d'un prompt, et la separation source/destination verifiee sur
  chaque site de lecture.

### mb635 — l'updater prepare le nouveau chateau avant d'eteindre l'ancien
- AUDIT pre-commit : `deploy_update.sh` arretait le bot AVANT `git clone` et
  les validations du candidat. Un echec reseau ou un clone invalide creait
  donc une coupure inutile ; sous systemd, le restart pouvait aussi partir
  pendant que l'ancien arbre etait encore le chemin actif.
- L'ordre devient : clone -> syntaxe/integrity du STAGE -> SIGTERM -> copie de
  la conf et du dernier cerveau Hailo -> deux `mv` locaux -> validation finale.
  La partie lente et faillible se fait bot vivant ; la section critique apres
  SIGTERM est reduite au strict minimum.
- La conf et le cerveau restent copies APRES l'arret : le `.brn` sauvegarde est
  donc bien l'etat final du bot, pas une image prise pendant qu'il ecrit encore.
- Test 816 : verrouille l'ordre des etapes, la validation avant SIGTERM et la
  restauration de l'etat prive entre SIGTERM et activation.

### mb634 — la garde teuk.org exige le nom d'hote ENTIER
- CORRECTION demandee avant commit : `teuk.org` dans le NOM d'un autre hote
  ne suffit jamais a refuser une mise a jour. La protection integree ne
  s'applique que si le chemin normalise est `/home/mediabot/mediabot_v3` ET si
  le hostname courant est exactement `teuk.org` (casse ignoree, point DNS
  final optionnel).
- `mediabot.teuk.org`, `foo-teuk.org`, `teuk.org.example`, un autre serveur et
  un hostname introuvable sont donc autorises par CETTE protection integree.
  Les protections de conf `<path>@<host>` suivent la meme egalite exacte ;
  un `<path>` nu reste volontairement protege sur tous les hotes.
- `install/deploy_update.sh` applique la meme paire exacte chemin+hote et ne
  depend plus du compte Unix qui l'a lancee : root ne contourne pas la garde
  sur l'hote exact, et un sous-domaine n'est pas pris pour `teuk.org`.
- NUMEROTATION : la nouvelle commande update, appelee mb631 dans le CR Claude,
  devient mb632 car mb631 est deja le round `ai summary` commite. La passe
  chemin+hote devient mb633. Le test 814 est renomme en consequence et etendu
  pour verrouiller les faux positifs de sous-chaine et la garde shell.

### mb633 — la protection de l'update est un couple chemin+hote, pas un chemin
- CORRECTION d'une vraie erreur de mb632, relevee par teuk : proteger
  /home/mediabot/mediabot_v3 « quel que soit l'hote » etait faux. C'est le
  chemin d'installation NORMAL d'un mediabot — les autres serveurs
  (nbot.soyou.rocks entre autres) l'utilisent aussi. La commande aurait donc
  refuse la mise a jour precisement la ou elle est attendue, et n'aurait
  jamais pu etre essayee ailleurs qu'en la modifiant.
- La protection integree devient un COUPLE : /home/mediabot/mediabot_v3 SUR
  teuk.org, comme le fait deja install/deploy_update.sh. Le meme chemin sur
  un autre serveur redevient une installation ordinaire, donc updatable.
- L'hote courant est cherche a plusieurs sources (Sys::Hostname, POSIX::uname,
  /etc/hostname) parce qu'une seule peut rendre le nom court ; la
  correspondance est une sous-chaine insensible a la casse, comme le
  grep -qi "teuk\.org" du script — « teuk.org » attrape donc aussi
  « mediabot.teuk.org ».
- Hote INTROUVABLE sur un chemin protege : refus. Ne pas savoir ou l'on est
  n'est pas une raison de se croire ailleurs, et le cout d'un faux refus est
  un « fais-le a la main » la ou un faux accord ecraserait une production.
- Conf : update.PROTECTED_PATHS accepte desormais <chemin>@<hote> pour viser
  une instance, ou un <chemin> nu pour proteger partout (choix explicite de
  l'operateur). Elle ne peut toujours qu'AJOUTER.
- Test 814 etendu : matrice chemin×hote (prod refusee sous FQDN complet ou
  exact, MEME CHEMIN sur un autre serveur autorise, dev sur teuk.org
  autorise, slash final), refus prudent quand l'hote est inconnu, et les deux
  formes de conf.

### mb632 — `update` : mettre a jour Mediabot depuis GitHub, depuis IRC
- « m update » (reponse sur le canal) et « /msg mediabot update » (reponse en
  prive) interrogent GitHub, comparent avec la version locale et, avec
  « update now », installent la nouvelle version. Master+ requis.
- Nouveau module Mediabot/Update.pm. Il est ecrit a l'envers des autres : tout
  ce qui REFUSE d'abord, ce qui agit ensuite. Les regles de refus sont des
  fonctions PURES (update_eligibility, update_decision, restart_mode) parce
  que c'est la seule partie qu'une suite de tests peut prouver — l'echange
  reel (clone, bascule, SIGTERM) ne se rejoue pas.
- INSTANCE PROTEGEE : /home/mediabot/mediabot_v3 est refuse quels que soient
  l'utilisateur et la machine. La regle porte sur le CHEMIN, pas sur un
  triplet utilisateur+hote+chemin : « je suis root » n'ouvre pas la porte.
  La conf (update.PROTECTED_PATHS) ne peut qu'AJOUTER des chemins proteges,
  jamais en retirer — une protection desactivable n'est pas une protection.
- Prerequis verifies avant tout appel reseau : nom du repertoire, presence de
  mediabot.pl et de install/deploy_update.sh, bit executable, repertoire
  parent inscriptible (sans quoi la rotation des releases echouerait a
  mi-chemin).
- VERSIONS : le comparateur existant (_compare_mediabot_versions) et le
  fetch non bloquant existant (getVersion_async) sont reutilises — aucune
  seconde implementation. Cinq etats distincts : disponible, deja a jour,
  LOCAL EN AVANCE (refus de downgrade), illisible, incomparable. Seul
  « disponible » autorise l'action.
- Le travail lourd reste dans install/deploy_update.sh (clone, restauration
  de mediabot.conf et du cerveau Hailo, perl -c et integrity check sur
  l'arbre STAGE, rotation mediabot_v3 -> mediabot_v3.N, rollback si la
  validation post-bascule echoue).
- LE POINT QUE PERSONNE N'AVAIT NOMME : deploy_update.sh envoie SIGTERM au bot
  et NE LE REDEMARRE PAS. Sous systemd l'unite le relance ; lance a la main,
  le bot reste ETEINT. La commande detecte le mode et l'ANNONCE avant d'agir
  (« the bot will STAY DOWN until you start it again ») au lieu de laisser
  l'operateur le decouvrir.
- « update » seul ne fait QUE diagnostiquer ; seul « now » agit. Une commande
  qui remplace le code du bot ne se declenche pas sur un mot isole.
- Le script est lance DETACHE (setsid + double fork, sortie journalisee dans
  var/update.log) : il va tuer le bot, il ne peut donc pas rester son fils.
- install/deploy_update.sh : son message de refus renvoyait vers « la commande
  IRC » — laquelle refuse desormais exactement le meme chemin. Les deux portes
  disent la meme chose au lieu de se renvoyer l'une a l'autre.
- Test 814 (74 assertions) : chemin protege sous ses variantes, conf qui ne
  desarme rien, chaque prerequis manquant avec sa raison, les cinq etats de
  version, Master pose AVANT toute autre chose (un refus n'interroge pas
  GitHub et ne lance rien), diagnostic sans action, detection et annonce du
  mode de redemarrage, detachement, et coherence des deux portes.

### mb631 — 'ai summary' passe Administrator, et une garde de test cesse de mentir
- NUMEROTATION : cette passe etait nommee mb630 dans le CR Claude, mais mb630
  est deja le garde de verite du dispatch commite la veille. Elle devient donc
  mb631 ; le numero de test 813, lui, etait libre et reste 813.
- ACCES : la sous-commande summary exige desormais Administrator, sous
  TOUTES ses formes — en canal et en prive (les deux passent par claude_ctx)
  et en partyline. Le resume lit l'historique complet d'un salon et le fait
  ressortir reformule : c'est une capacite de moderation.
- La porte est le PREMIER traitement specifique de la branche, avant tout
  parsing/consommation des arguments et avant « help » : la sous-commande ne
  se documente pas a qui n'y a pas droit, et un refus n'atteint jamais la
  lecture CHANNEL_LOG du summary (la resolution d'identite reste normale).
- La partyline utilise son echelle INVERSEE (Owner=0, Master=1,
  Administrator=2, donc « level <= 2 »), documentee sur place pour qu'on ne
  la lise pas a l'envers plus tard. Les trois aides annoncent le niveau.
- Les autres sous-commandes de !ai (forget, models, stats, reset, history,
  pin) restent libres : le test le verifie explicitement.
- BUG DE TEST CORRIGE, trouve en verifiant la baseline : la suite arrivait
  ROUGE. La garde anti-mojibake du test 804 refusait « â » SEUL — or c'est
  une lettre francaise parfaitement legitime, et « âmes », « bâtis »,
  « tâche » vivent dans les pools de l'horoscope. Le tirage dependant de la
  DATE, la suite virait au rouge certains jours et au vert d'autres, pour
  une sortie strictement correcte. La garde vise desormais la vraie
  signature du double encodage — « Ã » suivi d'un caractere de continuation,
  « â€ », « Â » colle a une ponctuation — et deux assertions neuves prouvent
  qu'elle mord toujours sur un double encodage reel tout en laissant passer
  les circonflexes.
- Test 813 renforce : la porte partyline est aussi exercee au runtime et les
  autres sous-commandes doivent etre trouvees explicitement avant de verifier
  qu'elles restent libres (aucun `next` silencieux si le source evolue). Pins
  630 et 791 mis a jour (ligne d'aide), et le contexte simule du test 809 gagne
  require_level.

### mb630 — derniere garde : le test de dispatch cesse de mentir
- Le vieux test standalone 383 avait un piege Perl subtil : un `m//` rate
  passe en premier argument de `ok()` etait evalue en contexte de liste. La
  liste vide faisait glisser le libelle en premier argument, donc un contrat
  de dispatch casse s'affichait `ok - unnamed test` au lieu d'echouer.
- Toutes ses assertions regexp forcent desormais le contexte scalaire. Les
  routes `top`, `leaderboard/lb` et `chronos` acceptent leur enveloppe async
  moderne tout en exigeant toujours le bon handler final.
- `_irc_bytes` declare directement sa dependance `Encode` au lieu de compter
  sur le chargement transitif par Helpers ; le commentaire de mise en forme
  est corrige de mb628 vers mb629. Aucun comportement IRC n'est change.

### mb629 — le palmares passe Administrateur, et cesse d'etre un mur
- ACCES : leaderboard et son alias lb exigent desormais le niveau
  Administrator. La porte est posee AVANT le fork — un refus ne doit pas
  couter un worker — et le refus part du parent, comme pour toute commande
  de niveau. Les deux entrees d'aide l'annoncent.
- MISE EN PAGE : le defaut devient COMPACT. Les categories sont groupees par
  ligne (deux lignes au lieu de cinq d'affilee) ; « full » rend l'ancienne
  forme, une ligne par categorie, et « compact » revient au defaut. Le
  remplissage compte les OCTETS et non les caracteres : un emoji pese 4
  octets pour une seule case a l'ecran, et une ligne coupee par le serveur
  casserait une sequence de couleur en deux.
- COULEUR : une teinte par categorie (msgs, karma, trivia, duels, achievs),
  choisies lisibles sur fond clair COMME sur fond sombre — ni blanc ni noir —
  toutes distinctes, chaque sequence refermee juste apres son libelle. Le
  premier de chaque podium garde sa medaille et le gras ; les suivants
  restent sobres, sinon la ligne devient illisible a force de decorations.
- dashboard : couleurs ajoutees, contenu STRICTEMENT inchange — memes mots,
  meme ordre, memes valeurs (demande explicite : « pas de regression, c'est
  pas mal tel que c'est »). Le test verrouille chacune de ses six lignes.
- Bug attrape par le test : _irc_bytes se fiait au drapeau utf8, or un
  caractere < 256 (le point median, un « e accent ») peut etre stocke sans
  drapeau et pese pourtant 2 octets sur le fil — la mesure se declenche
  desormais des qu'il y a du non-ASCII.
- Bug attrape par le rendu reel : le separateur ecrit ' \x{B7} ' entre
  APOSTROPHES s'imprimait tel quel sur le canal ; c'est le caractere litteral
  qui est utilise, ce fichier declarant « use utf8 ».
- Pin 769 evolue : il exigeait que run_ctx_async soit le PREMIER mot du bloc
  de dispatch. Le contrat reel est « cette commande s'execute dans un
  worker » — il tolere maintenant une porte de niveau devant, et exige
  toujours le worker.
- Test 812 (35 assertions) : porte sur les deux alias et avant le fork,
  compact par defaut avec full/compact, mesure en octets (ASCII 1, emoji 4,
  point median 2, undef sans mort), simulation du compactage sur cinq
  categories (moins de cinq lignes, jamais une seule interminable, aucune
  couleur laissee ouverte en fin de ligne), unicite et lisibilite des
  teintes, separateur litteral, et les six lignes du dashboard conservees.

### mb628 — derniere garde : les tests disent la meme chose que le runtime
- Le test historique 709 attendait encore l'ancienne forme fonctionnelle dans
  le top-talker `onthisday`, alors que mb627 vient de la remplacer par une
  plage indexable. Il est aligne sur le nouveau contrat et verrouille les binds.
- `ai summary last` conserve sa borne historique stricte `ts > dernier_resume`.
- Si le comptage exact de mb626 echoue, la commande echoue fermee avec
  `DB error` au lieu de retomber sur une lecture tronquee.
- Le test 809 couvre les deux chemins runtime ; le test 811 verrouille la
  coherence runtime/tests et l'unicite des numeros recents.

### mb627 — les predicats de date redeviennent utilisables par l'index
- CLASSE DE DEFAUT : une fonction appliquee a la COLONNE dans un WHERE
  (DATE(ts), YEAR(ts), MONTH(ts)) interdit a MariaDB d'utiliser l'index
  (id_channel, ts) — la requete balaie. Sur une table a plus de 10 millions
  de lignes, c'est un balayage complet a chaque appel de la commande. mb577
  avait converti six sites et mb625 deux autres ; TROIS subsistaient, dont un
  oubli evident : la branche « mois courant » se trouve juste sous
  today/yesterday, deja convertis.
- Fenetre 365 jours : DATE(cl.ts) >= D devient cl.ts >= D. Equivalence exacte
  — DATE() tronque vers le bas, donc les deux formes selectionnent la meme
  journee de depart ; seule la fonction autour de la colonne disparait.
- Mois courant : YEAR+MONTH deviennent la plage [1er du mois, 1er du mois
  suivant), alignant la branche sur ses deux voisines.
- onthisday : dans les DEUX requetes par annee, YEAR(ts)=? AND MONTH(ts)=?
  AND DAY(ts)=? designe UNE journee precise, donc la plage
  [jour, lendemain). Un 29 fevrier inexistant rend NULL des deux cotes :
  aucune ligne, exactement comme avant.
- La requete qui cherche le meme jour SUR TOUTES les annees ne peut
  mathematiquement pas devenir une plage (et son GROUP BY YEAR(ts) l'impose
  de toute facon) : elle garde sa forme et porte desormais l'explication sur
  place, pour qu'un futur passage ne la « corrige » pas a tort.
- Test 810 (22 assertions) : recensement de la classe entiere (zero predicat
  non indexable hors du cas impossible, dont les definitions ne servent plus
  qu'a lui), forme de chaque conversion, conservation des branches voisines,
  perimetre inchange (longueur des citations, type d'evenement, podium), et
  surtout ARITE DES BINDS — l'expression de journee apparait DEUX fois dans
  la plage, donc les valeurs sont fournies deux fois, dans les deux modes
  (date explicite ou date du jour). C'est exactement la ou ce genre de
  conversion casse en silence.

### mb626 — une periode est lue sur toute sa largeur, et le total est le vrai
- Le defaut signale par teuk en mb623 subsistait A UNE AUTRE ECHELLE : la
  lecture d'une periode restait « ORDER BY id DESC LIMIT 1500 ». Sur une
  journee a 4000 messages, « ai summary today » lisait donc les 1500
  DERNIERS, puis echantillonnait « de maniere repartie »... sur cette fin
  seulement. Le bot annoncait « 1500+ » : il avouait un plafond, mais
  revendiquait une couverture qu'il n'avait pas. Corriger 200 en 1500 n'avait
  fait que deplacer le seuil du mensonge.
- Les bornes de periode deviennent explicites (_summary_period_bounds) et,
  au-dela du plafond, la fenetre est decoupee en 8 TRANCHES EGALES DANS LE
  TEMPS dont chacune fournit sa part : la couverture est reelle, du premier
  message de la journee au dernier. Les bornes intermediaires sont calculees
  par MariaDB (TIMESTAMPADD/TIMESTAMPDIFF), donc aucune date ne remonte dans
  Perl et chaque tranche reste une plage indexee sur (id_channel, ts).
- Sous le plafond, RIEN ne change : une seule requete, comme avant.
- Un comptage prealable (indexe, et portant le meme filtre pseudo que la
  lecture) donne le total EXACT : l'annonce dit desormais « 4213 messages sur
  la periode - resume sur un echantillon reparti de 400 » la ou elle disait
  « 1500+ ». Le « + » signalait un plafond sans dire sur quoi il portait.
- Test 809 (20 assertions) : bornes de chaque periode, arithmetique des
  tranches (extremites exactes, bornes intermediaires deleguees a la base),
  et surtout EXECUTION REELLE de la sous-commande contre une base simulee —
  une seule lecture sous le plafond, un comptage plus une lecture PAR TRANCHE
  au-dessus, chaque requete bornee dans le temps, total exact annonce, et
  filtre pseudo present jusque dans le comptage.

### mb625 — pre-commit truthfulness for the summary parsers
- The new AI-summary/recap rounds are renumbered to **mb623/mb624** (tests
  **806/807**) because mb618/mb619 and tests 801/802 already belong to the
  committed news arc. The changelog and test filters therefore remain unique.
- `ai summary <N>h` now has a localized period label in EN/FR/ES service
  messages; the new hours window was parsed and queried correctly but its
  human-facing label had been forgotten.
- The documented bounds are now actually strict: `<N>d` must be 1-30, `<N>h`
  1-72, bare message counts 5-50 and `<N>l` 1-10. Invalid values are reported
  instead of being silently clamped. A bare message count combined with a
  period is rejected instead of being accepted and ignored; duplicate count,
  line, language and nick selectors are also refused.
- The sampling notice renders the safety-cap marker as `1500+ messages` rather
  than the misleading `messages on the period+` form.
- `today` / `yesterday` use timestamp ranges instead of `DATE(cl.ts)`, keeping
  the `(id_channel, ts)` index usable when a period summary reads a busy log.
- `recap lang=de` now fails closed even without `ai`; strict syntax no longer
  accepts an invalid language only because the statistical path would ignore it.
- Test 808 locks numbering uniqueness, strict ranges, hour labels, capped
  wording, index-friendly date predicates and recap invalid-language handling.

### mb624 — recap herite des exigences de 'ai summary', et un seul detecteur
- La maladie corrigee dans 'ai summary' (mb623) vivait aussi dans sa commande
  soeur : recap IGNORAIT EN SILENCE tout jeton non reconnu. « recap 2h ia »
  — une faute de frappe sur 'ai' — rendait les statistiques au lieu du resume
  demande, sans un mot ; « recap 30min » retombait sur la fenetre par defaut
  sans le dire. Le bot repondait quelque chose de PLAUSIBLE, donc l'erreur
  etait invisible : c'est le pire cas.
- recap lit desormais ses arguments dans n'importe quel ordre, annonce les
  fautes de frappe avec la bonne forme (« ia » -> « ai », « 30min » -> « 30m »,
  « 2hours » -> « 2h ») et refuse les jetons inconnus comme les doublons
  (deux fenetres) au lieu de les avaler.
- Une faute de frappe n'active JAMAIS l'option devinee : signaler et s'arreter
  vaut mieux que decider a la place de l'utilisateur.
- La distance d'edition passe dans Helpers (edit_distance_1 / suggest_keyword) :
  UNE implementation pour tout le bot. La copie de Claude.pm disparait — deux
  copies auraient diverge au premier ajustement — et Claude declare desormais
  sa dependance au lieu de la supposer chargee.
- La langue de recap reste extraite par l'API PARTAGEE de mb609 : recopier sa
  regle dans le nouveau parseur aurait recree exactement la divergence que
  mb609 avait supprimee (rappele par le test 792, a juste titre).
- Syntaxe de recap ecrite UNE fois (@RECAP_USAGE_LINES), lue par l'aide comme
  par les messages d'erreur.
- Verification faite au passage : plus AUCUN module depourvu de « use utf8 »
  n'emet de litteral non-ASCII — la classe de bugs d'encodage des deux
  derniers rounds est entierement fermee.
- Test 807 (52 assertions), pin 792 aligne sur la source unique de syntaxe.

### mb623 — 'ai summary' : syntaxe claire, fautes annoncees, periode couverte
- TROIS DEFAUTS DE TERRAIN, corriges. (1) Une faute de frappe ne disait
  RIEN : « ai summary todya » survivait au filtre d'options et devenait le
  filtre PSEUDO — d'ou un « aucun message trouve » qui ressemblait a un canal
  vide. (2) « ai summary today » n'etait pas la journee mais
  « ORDER BY id DESC LIMIT 200 » : les 200 DERNIERS messages, en silence — sur
  un canal actif, on croyait resumer la journee en resumant la derniere demi-
  heure. (3) L'ordre des mots etait fige, la periode devait etre en premiere
  position.
- Le parseur devient une FONCTION PURE (_summary_parse) : ordre libre, chaque
  jeton classe, et ce qui n'entre dans aucune case est une ERREUR annoncee.
  Le test l'interroge directement au lieu d'extraire du source par regex.
- Fautes de frappe : « todya », « yesteday », « wek », « lat », « publi » sont
  detectes par distance d'edition 1 sur les mots-cles et SUGGERES, avec le
  rappel de nick=<pseudo> pour le cas ou ce serait vraiment un pseudo. Aucun
  vrai pseudo n'est requalifie en erreur (verifie sur teuk, SaYa, Te[u]K...).
  Jetons illisibles et doublons (deux periodes, deux pseudos) : refus explicite.
- Une periode lit desormais jusqu'a 1500 messages, et si c'est trop pour un
  prompt, l'echantillon est REPARTI (debut, milieu, fin, la fin plus dense)
  au lieu de garder la seule fin. Le compte reel est annonce : « 1842 messages
  sur la periode - resume sur un echantillon reparti de 400. » Un resume qui
  ne couvre pas tout le dit.
- Nouvelle fenetre <N>h (1-72 heures) : « ce qui s'est dit depuis mon
  dejeuner » etait impossible a demander — today trop large, un compte de
  messages trop aveugle.
- La syntaxe est ecrite UNE fois (@_summary_usage_lines) et lue par l'aide
  comme par les messages d'erreur : elles ne peuvent plus diverger.
- Pins 630 et 791 evolues : ils verrouillaient la FORME de l'ancienne passe
  grep et l'ancienne ligne d'aide ; ils verrouillent desormais le
  COMPORTEMENT du parseur et la liste de syntaxe. Test 806 (47 assertions).

### mb622 — l'alias horo suit le meme chemin asynchrone que horoscope
- Depuis mb620, `horoscope` peut appeler un fournisseur HTTP puis Claude pour
  localiser la prevision. La commande longue passait donc par CommandAsync,
  mais l'alias historique `horo` appelait encore `mbHoroscope_ctx` directement :
  un `m horo lion` pouvait bloquer la boucle IRC pendant les appels reseau.
- `horoscope` et `horo` utilisent maintenant le meme label canonique
  `horoscope` dans `run_ctx_async` : meme worker, meme verrou de canal, meme
  timeout et meme facade de sortie. L'aide de `horo` annonce aussi correctement
  qu'un signe peut etre fourni, comme pour la commande longue.
- Nettoyage de documentation : le commentaire de repliement des signes ne
  pretend plus que `Horoscope.pm` est sans `use utf8` depuis mb621.
- Nouveau test 805 : les deux dispatchs passent par CommandAsync avec le meme
  label, aucun alias synchrone ne subsiste, aide longue/courte coherente.

### mb621 — encodage de sortie : la vraie cause, et la classe entiere fermee
- Mon correctif mb620 avait AGGRAVE le probleme : une seule expression etait
  cassee avant, toute la ligne l'etait apres. Diagnostic complet cette fois :
  mediabot.pl DECODE les messages entrants (~ligne 2089), donc $nick, $target
  et les arguments sont des chaines de CARACTERES ; l'envoi n'encode QUE si
  la chaine est marquee utf8 ; or un fichier sans « use utf8 » a des
  litteraux en OCTETS. Interpoler une variable marquee dans un tel litteral
  fait basculer TOUTE la chaine : les octets sont relus en latin-1 puis
  re-encodes a l'envoi — double encodage. Rien a voir avec mediabot.conf.
- Correction de la CLASSE, pas du symptome : « use utf8 » pose sur les 15
  modules dont les litteraux non-ASCII peuvent partir sur IRC (106 litteraux
  concernes au total ; la commande actualites portait la meme bombe). Les
  litteraux deviennent des caracteres, l'envoi encode une fois, la sortie est
  juste quel que soit ce qu'on interpole.
- Bugs revele par la correction, corriges dans la foulee :
  * un signe accentue TAPE SUR IRC n'etait pas reconnu (« horoscope bélier »
    arrive DECODE, mon repliement ne connaissait que les octets) — le
    repliement accepte desormais les deux mondes ;
  * une substitution avec un echappement de trop (\/\/ au lieu de //)
    SUPPRIMAIT silencieusement le caractere au lieu de le replier ;
  * deux cles de passerelle ecrites en octets cassaient l'aller-retour de
    Bélier et Gémeaux.
- Test 804 (29 assertions) : garde structurelle « tout module qui emet du
  non-ASCII declare use utf8 », et surtout SIMULATION DU FIL — la regle
  d'envoi reelle est rejouee sur la sortie de l'horoscope avec un pseudo
  DECODE (le cas de production), puis les octets sont re-decodes en strict
  pour prouver qu'ils sont de l'UTF-8 valide, sans aucune sequence de double
  encodage. Cette classe de bug ne peut plus revenir sans faire rougir la
  suite. Tests 700 et 803 alignes sur le monde correct.

### mb620 — horoscope : accents corriges, signe reconnu, prevision reelle
- MOJIBAKE (« humeur Ã©lectrique », capture #test) : UserCommands.pm n'a
  PAS « use utf8 », donc ses accents sont des OCTETS, tandis que "\x{26A1}"
  cree un CARACTERE large. Toute chaine melant les deux est double-encodee a
  l'affichage. Sept litteraux etaient dans ce cas (pool d'humeurs) et le
  tableau des signes portait le meme defaut latent — il aurait casse des
  qu'un signe francais s'affichait. Tous les \x{...} de ces deux zones sont
  convertis en caracteres litteraux : plus aucune chaine du fichier ne mele
  les deux mondes, et le test le verifie sur l'ENSEMBLE du fichier.
- Nouveau module Mediabot/External/Horoscope.pm : reconnaissance d'un signe
  ecrit par un humain (francais, anglais, espagnol, accentue ou non, glyphe,
  abreviation) et prevision quotidienne reelle depuis une API publique SANS
  CLE. La commande passe en worker (appel reseau).
- Les trois cas demandes sont couverts : « horoscope lion » (signe donne, il
  gagne sur la date de naissance stockee), « horoscope SaYa » (pseudo, signe
  deduit de USER.birthday), « horoscope » seul (soi-meme). Le signe est teste
  AVANT le pseudo, mais un pseudo ordinaire n'est jamais pris pour un signe.
  Sans signe connu, une invite discrete remplace l'ancien silence.
- GARDE-FOU CENTRAL : la reponse de l'API doit concerner le signe DEMANDE.
  Un fournisseur qui ignorerait son parametre servirait le meme signe a tout
  le monde — exactement le genre de detail qui fait rire un canal aux depens
  du bot. Reponse non conforme : ignoree, journalisee, horoscope local seul.
  Deux fournisseurs sont essayes dans l'ordre, la conf peut les remplacer.
- Best-effort de bout en bout : API muette, JSON casse, champ absent,
  traduction indisponible -> aucune ligne supplementaire et AUCUN message
  d'echec a l'utilisateur. Sur canal fr/es la prevision est traduite par
  claudeAI ; si la traduction echoue, on prefere ne rien afficher plutot
  qu'une phrase anglaise au milieu d'un horoscope francais.
- Un signe demande explicitement entre dans la graine du tirage local, sinon
  « horoscope lion » et « horoscope vierge » rendaient la meme saveur au meme
  utilisateur (contrat mb444/test 659 inchange sans signe force).
- Conf : section [horoscope] (API_URL, TIMEOUT), aucune cle requise.
- Test 803 (25 assertions) : absence totale de litteral mixte, reconnaissance
  des trois langues sans faux positif sur les pseudos, aller-retour des 12
  signes avec le tableau canonique, les trois cas en RENDU REEL, garde-fou du
  mauvais signe, et les quatre modes de panne.

### mb619 — les news affichées sont vraiment celles du moment
- Le RSS mb618 rendait enfin de vrais titres, mais la requête sans sujet cherchait
  littéralement « actualités importantes du jour en France ». Google News pouvait
  alors classer par pertinence des pages de juillet ou d'avril devant les dépêches
  du 8 août. La commande sans sujet utilise désormais le flux localisé **Top Stories**
  (`FR/ES/EN`) au lieu d'une recherche textuelle.
- Une source visible doit maintenant avoir une `pubDate` exploitable et réellement
  fraîche : 36 h maximum pour `m actualites` sans sujet. Les recherches thématiques
  utilisent `when:1d`, puis `when:3d`, puis `when:7d` uniquement si nécessaire.
  Les articles futurs incohérents et les dates inconnues sont exclus de la vitrine.
- Les faux « articles » de type fil d'actualité, info en continu, journal des
  informations, live updates/top stories sont filtrés de la liste cliquable.
- Le prompt Claude est désormais **ancré sur les trois titres cliquables** : Tavily
  ne peut plus faire partir la synthèse sur un sujet sans lien avec les références
  affichées ; il sert de matière de corroboration/contexte pour ces mêmes sujets.
- Nouveau test 802 : Top Stories pour le défaut, `when:` pour un sujet, exclusion
  des vieux/génériques/sans date, élargissement 1→3→7 jours et alignement du prompt.

### mb618 — les liens news pointent vers de vrais articles, pas des rubriques
- Le rendu mb617 etait enfin lisible, mais les titres exposes venaient encore
  de Tavily. Sur une recherche generale, Tavily remonte parfois une page de
  rubrique ou une homepage (`Journaux d’information`, `Actualites Ile-de-France`,
  etc.) : le lien etait cliquable mais n'annoncait pas precisement l'article.
- Architecture alignee sur `news_teuk.tcl` : Tavily reste la matiere factuelle
  de la synthese Claude, tandis qu'un Google News RSS localise (FR/ES/EN)
  fournit jusqu'a trois vrais titres de presse avec editeur et date pour la
  liste cliquable. En cas d'echec RSS, repli automatique sur les resultats
  Tavily existants — la commande ne depend donc pas de Google News pour vivre.
- Les titres RSS sont aussi injectes comme contexte secondaire dans le prompt
  afin d'aider la synthese a nommer les developpements precis plutot que les
  rubriques generiques. Le suffixe ` - Editeur` ajoute par Google News est
  retire puisque l'editeur est deja affiche dans la charte.
- La diversite se fait maintenant par editeur RSS et non par `news.google.com`,
  puis les URLs Google News sont raccourcies comme les liens Tavily. Aucune
  nouvelle cle API ni aucun schema de base.
- Nouveau test 801 : URL RSS localisee, parsing XML/entites/date, suppression
  du suffixe editeur, diversite des sources, titres precis dans la charte et
  preuve du repli Tavily.

### mb617 — actualites retrouve la charte visuelle et des liens utiles
- Le portage mb613 etait fonctionnel mais trop austere sur IRC : une synthese
  courte suivie d'une simple ligne « Sources: domaine (date) ». Cela disait
  d'ou venait l'info, mais pas OÙ cliquer, et on perdait l'ergonomie du
  script Windrop d'origine.
- La sortie reprend maintenant la charte qui a fait ses preuves : badge
  `Actu/News/Noticias` sur la synthese, puis une ou plusieurs lignes
  d'articles au format visuel `dd/mm domaine titre URL`, avec date et
  source en gris, separateur orange et lien bleu souligne.
- Les liens de source sont raccourcis via TinyURL (repli sur l'URL d'origine
  en cas d'echec) pour rester lisibles sur IRC sans exploser la longueur des
  lignes. Le raccourcisseur a son propre timeout court afin de ne pas manger le
  budget de 45 s du worker asynchrone.
- Comme dans `news_teuk.tcl`, seul le premier paragraphe de synthese porte le
  badge colore ; la seconde ligne reste legere, puis les references arrivent
  avec date/source en gris et URL bleue soulignee. Quand Tavily le permet, les
  trois references privilegient trois domaines distincts.
- La synthese reste bornee a deux lignes ; jusqu'a trois articles sources
  sont ensuite exposes. Si la construction des lignes article est impossible,
  le repli deterministe `Sources: domaine (date)` est conserve.
- Nouveau test 800 (16 assertions) : segments article avec charte IRC,
  emballage sur une ou plusieurs lignes, presence des tinyurl, et preuve que
  la sortie runtime privilegie les liens sources sur la ligne `Sources:` brute.

### mb616 — les garde-fous de news tiennent aussi entre alias et fenêtres
- Le cooldown parent de 45 s était déclaré sur les quatre alias mais son état
  restait indexé par le nom tapé : `actualites -> news -> actu -> actualite`
  permettait donc quatre appels payants successifs. Les alias partagent
  désormais réellement le bucket canonique `actualites`, y compris pour les
  overrides `.cmdcooldown`.
- `MIN_FRESH=2` était documenté mais la boucle Tavily s'arrêtait au premier
  résultat non vide. Elle élargit maintenant réellement la fenêtre tant que
  deux résultats datés de moins de 7 jours ne sont pas disponibles ; un
  résultat sans date reste utilisable en dernier recours mais ne prétend plus
  être « frais ».
- Hygiène tests : le nouveau test news mb613 est renuméroté 799 afin de ne plus
  doubler le numéro 796 déjà occupé par la vérité async des achievements ; les
  tests 798/799 verrouillent le bucket partagé et la fraîcheur réelle.

### mb615 — la sortie d'un worker est capturee quel que soit le chemin d'appel
- INCIDENT (prod #test) : « m actualités » demarrait bien son worker
  (« CommandAsync: 'actualites' worker started ») et ne repondait JAMAIS,
  sans la moindre erreur. Cause : les facades du worker n'etaient posees que
  sur les alias IMPORTES par Mediabot::UserCommands. External::News appelle
  la forme QUALIFIEE Mediabot::Helpers::botPrivmsg — ces appels partaient
  donc vers la vraie socket depuis l'ENFANT, qui ne doit jamais y toucher, et
  le POSIX::_exit final jetait le tampon. Toutes les commandes asynchrones
  existantes vivant dans UserCommands, le trou n'avait jamais mordu.
- La facade couvre desormais le glob SOURCE (Helpers) *et* l'alias importe
  (UserCommands) : un alias importe est un glob DISTINCT, poser l'un ne
  couvre pas l'autre. Tout module appele depuis un worker est protege, y
  compris ceux a venir.
- Corollaire du meme piege, corrige dans la foulee : le cooldown et le cache
  que mb613 posait DANS le module etaient un trompe-l'oeil — un compteur
  ecrit dans $self meurt avec le processus fils. Le garde-fou de frequence
  vit maintenant cote parent (checkCmdCooldown, 45 s) et couvre les QUATRE
  alias : sans cela on le contourne en tapant 'news' juste apres
  'actualites'. Le cache de reponses, qui n'aurait jamais servi, est retire
  plutot que laisse en decoration.
- Test 798 (16 assertions) : capture des deux chemins d'appel et des trois
  genres, absence de fuite vers les vrais helpers pendant la collecte,
  RESTAURATION des globs a la sortie (le rejeu parent doit repasser par les
  vrais helpers, sinon le bot se parle a lui-meme), bornes et exceptions
  inchangees, couverture du cooldown sur les 4 alias, et absence de tout
  compteur pose dans le worker.

### mb614 — une commande accentuee atteint enfin sa table
- INCIDENT (prod #test) : « m actualités » ne declenchait RIEN, le log
  montrant la commande en mojibake (« actualitÃ©s »). Cause : Mediabot.pm a
  « use utf8 », donc la cle litterale 'actualités' posee en mb613 etait une
  chaine de CARACTERES (é = U+00E9) alors qu'IRC livre des OCTETS utf-8
  ("actualit\xC3\xA9s"). Aucune correspondance possible : la commande
  tombait silencieusement dans le chemin des commandes inconnues.
- Correction A LA RACINE plutot qu'au cas par cas : _fold_command_name()
  replie tout nom de commande sur sa forme ASCII minuscule — octets utf-8,
  chaine deja decodee, latin-1, majuscules — et le repliement est applique
  AVANT toute recherche, en public comme en prive. Un nom deja ASCII ressort
  inchange, donc le chemin normal ne paie rien. La prochaine commande
  accentuee marchera sans qu'on y pense.
- La table ne contient plus AUCUNE cle non-ASCII : elles ne pouvaient de
  toute facon jamais matcher.
- Les cinq formes demandees repondent : actualités, actualité, actualites,
  actualite, news (plus la forme courte actu). Singulier et pluriel sont le
  meme geste ; chaque alias a son entree d'aide.
- Test 797 (21 assertions) : repliement depuis chaque encodage, les 5 formes
  verifiees comme atteignant une cle REELLEMENT presente au dispatch, ordre
  repliement-puis-recherche, absence de cle accentuee, robustesse (undef,
  vide, reference, octets indecodables : une valeur rendue, aucune mort, et
  aucune commande atteinte). Pin 796 evolue en consequence.

### mb613 — !actualites : recherche Tavily + synthese dans la langue du canal
- Portage du news_teuk.tcl (Windrop) dans le moule mediabot. Nouveau module
  Mediabot/External/News.pm, commande publique actualites (alias actualités,
  actu, news), routee via CommandAsync : deux appels reseau a la suite ne
  doivent pas figer la boucle d'evenements.
- La langue vient de l'API PARTAGEE mb609 (jeton force en|fr|es ou lang=xx,
  sinon langue du canal, sinon main.LANG) : aucune regle de langue n'est
  recopiee. Les textes de service existent dans les trois langues avec repli
  anglais, et la synthese est demandee dans la langue resolue.
- SANS SUJET, la commande cherche vraiment les actualites du jour (requete
  par defaut propre a la langue) au lieu de repondre qu'elle n'a pas de quoi
  resumer, et la fenetre temporelle S'ELARGIT par paliers reellement
  distincts (day -> week -> month cote Tavily, 1 -> 3 -> 7 jours cote
  vertical news) tant qu'il n'y a pas de matiere.
- Pas de vieux articles : les resultats sont tries du plus recent au plus
  ancien et ceux de plus de 7 jours sont ecartes DES QU'il reste assez de
  matiere fraiche — mais jamais au prix du silence, et chaque source est
  affichee avec sa date pour que le lecteur juge.
- La ligne « Sources: domaine (date) » est construite DETERMINISTEMENT depuis
  les resultats Tavily, dedupliquee et bornee : le modele ne peut pas
  halluciner une source. Si la synthese echoue, les titres eux-memes servent
  de repli plutot qu'un message d'echec.
- Le francais et l'espagnol interrogent le topic 'general' avec country
  (la presse locale remonte mal dans le vertical news, paywalls) ; l'anglais
  utilise le vertical news. Domaines bruyants exclus, cooldown 45 s et cache
  5 min par salon, comme le script d'origine.
- Conf : section [tavily], cle API_KEY (commentee dans le sample — AUCUNE
  cle n'entre dans le depot). Sans cle, la commande le dit et s'arrete.
- Test 796 (47 assertions) : routage des 4 alias, textes des 3 langues,
  requetes par defaut, paliers reellement croissants, tri et ecartement des
  vieilleries sans jamais rendre le silence, resultats sans date acceptes,
  ligne Sources deterministe/dedupliquee/sans date inventee, refus explicite
  sans cle, et absence de cle dans le code comme dans le sample.

### mb613 — la progression async revient vraiment au parent
- Correction d'un ecart entre les tests directs et le runtime : les checks
  lourds d'achievements tournent dans un worker forké ; les set_progress()
  faits dans ce child modifiaient seulement sa memoire copy-on-write puis
  disparaissaient. msg_count et channels_active reviennent desormais dans le
  resultat borne du worker et sont appliques par le parent.
- Le worker honorait aussi les seuils par defaut uniquement, car son objet bot
  est volontairement reduit au handle DB isole. Les seuils EFFECTIFS (y
  compris les surcharges [achievements]) sont maintenant snapshots avant fork.
- Le compteur de canaux deja calcule par le check polyphony nourrit enfin
  channels_active au lieu d'etre jete apres le test d'unlock.
- Les descriptions du catalogue ont ete alignees sur les nouveaux seuils
  par defaut mb611 (150k messages, 300 trivia, 250 karma, etc.).
- Hygiene : suppression effective de l'ancien
  t/cases/790_mb608_ai_summary_language.t, remplace par 791 depuis mb609.
- Test 796 : passage parent/worker des progressions, seuil configure dans le
  worker, polyphony enregistre, descriptions alignees.

### mb612 — la progression devient visible, et la grille est complete
- Le catalogue declare desormais QUEL compteur mesure chaque achievement
  (progress_kind). 20 des 24 sont mesurables ; les 4 autres (sniper,
  underdog, night_owl, early_bird) se declarent NON mesurables au lieu
  qu'on leur fabrique une progression qu'on ne sait pas calculer.
- Les valeurs deja connues des verifications sont enregistrees dans le
  registre mb610 par set_progress — nombre de messages, karma, karma
  donne, mots distincts, canaux frequentes. AUCUNE requete supplementaire :
  ces nombres etaient deja calcules, ils etaient simplement jetes. La
  valeur d'etat est monotone : une lecture plus basse (fenetre glissante,
  purge) n'efface pas un merite deja constate.
- Nouvelles lectures : progress_snapshot (debloque, valeur, seuil,
  pourcentage borne, mesurable ou non) et next_goals (les N objectifs
  verrouilles les plus PROCHES). Un palier deja atteint mais pas encore
  enregistre n'est jamais propose comme objectif — « 137/10 (100%) »
  n'est pas une chose a faire.
- !achievements gagne une ligne « Next: » avec les 3 objectifs les plus
  proches et leur pourcentage ; la vue « aucun achievement debloque »
  montre enfin ce qui est a portee, ce qui est precisement le moment ou
  la commande doit servir. Vue cross-canal exclue : la progression se
  compte par canal, l'afficher a cote d'un total cross-canal tromperait.
- Nouvelle vue !achievements progress [nick] : la grille complete, du plus
  proche au plus lointain, barre de 12 cases, nombres lisibles (4.2k,
  150k), bornee a 12 lignes en notice avec un compte des restants.
- .status partyline : « Achv: N profile(s), M progress counter(s) » et
  « (unsaved changes) » le cas echeant — le registre est le seul etat du
  systeme qui ne se recalcule pas, l'operateur doit le voir.
- Test 795 (32 assertions) dont le RENDU REEL des trois vues capture
  ligne a ligne. Piege consigne : UserCommands importe botPrivmsg/botNotice,
  c'est SON alias qu'un test doit remplacer, pas celui de Helpers.

### mb611 — le merite exige croit avec la rarete, et se regle sans coder
- Les seuils vivent desormais DANS le catalogue %ACH (champ threshold) :
  la definition d'un achievement et sa verification ne peuvent plus
  diverger, et plus aucun nombre n'est ecrit en dur dans les checks.
- Chaque seuil est reglable par conf, section [achievements], cle =
  identifiant en MAJUSCULES (TRIVIA_CHAMPION=200). Valeur absente, non
  numerique, nulle ou negative : le defaut du catalogue s'applique.
- Reequilibrage des paliers rares et au-dela : trivia_champion 100->300,
  quote_master 50->150, duel_master 50->150, quote_detective 10->20,
  matchmaker 10->25, karma_legend 100->250, gift_giver 100->250,
  polyglot 5000->7500, polyphony 5->8, underdog 5->8 defaites d'affilee,
  trivia_sniper <=3s -> <=2s, legend 100k->150k messages. Les paliers
  d'entree (first_msg, trivia_rookie, chatterbox, karma_star, night_owl,
  early_bird, duel_warrior, star_gazer, mood_reader, wordsmith) ne bougent
  pas : c'est la rarete qui se paie.
- Relever un seuil ne revoque RIEN : un achievement deja gagne est un fait
  enregistre, pas un calcul refait.
- Pin 665 evolue (il verrouillait un 50 litteral ; il verrouille desormais
  la SOURCE du seuil et sa valeur par defaut). Test 794 (17 assertions) :
  catalogue complet, absence de seuil en dur, surcharge conf et garde-fous,
  monotonie des paliers dans chaque famille, hausse effective des rares+,
  seuil inverse du sniper, non-revocation apres durcissement.

### mb610 — la progression vers les achievements survit au redemarrage
- Diagnostic : les unlocks etaient bien persistes (var/achievements.json),
  mais les COMPTEURS qui y menent ne l'etaient pas. horoscope, compat, mood
  et duels vivaient dans des tables memoire du bot ; pire, trivia et
  quotegame recevaient le score de la PARTIE en cours — « 100 bonnes
  reponses » exigeait donc 100 reponses dans une seule session, et
  « 50 quotegame » repartait a zero a chaque partie. Ces paliers n'etaient
  pas difficiles : ils etaient inatteignables.
- Nouveau registre de progression PERSISTANT dans le meme fichier JSON
  (aucune modification de schema) : { kind => { "lc(nick)\0lc(canal)" => n } },
  API progress / bump_progress / progress_for_nick. Cle canonique en
  minuscules pour le nick ET le canal, et merite compte PAR CANAL puisqu'un
  achievement se debloque par canal.
- Format de fichier v2 { version, profiles, progress }, avec lecture
  transparente des fichiers HERITES a plat : aucun unlock existant n'est
  perdu, le fichier repart en v2 au premier save.
- Plafond $MAX_PROGRESS_ENTRIES (5000 par type) : au-dela, ce sont les
  compteurs les PLUS FAIBLES qui tombent — et jamais celui qu'on vient
  d'incrementer (sans cette garde, une entree neuve pouvait etre elaguee
  dans la foulee de sa creation et ne jamais decoller).
- Les six familles de compteurs passent par le registre, avec repli
  silencieux si le systeme d'achievements est absent. L'affichage des jeux
  (score de la partie) est inchange : seul le hook recoit le cumul.
- Test 793 (26 assertions), dont la persistance REELLE verifiee par une
  seconde instance relisant le fichier — c'est-a-dire un redemarrage.

### mb609 — 'recap ai' rejoint la regle de langue, par la MEME implementation
- La regle de langue de mb608 est extraite de claude_ctx en API publique du
  module Claude : extract_ai_lang_token (jeton nu en|fr|es ou lang=xx),
  resolve_ai_lang (force > langue du canal mb563 > 'en'), ai_lang_name et
  ai_lang_text (vocabulaire de service partage). 'ai summary' consomme
  desormais ces fonctions au lieu de sa regle en ligne : les deux commandes
  ne peuvent plus diverger, et une future langue s'ajoute en un seul point.
- 'recap ai' suit la langue du canal et accepte le meme forcage :
  recap 2h ai fr, recap ai lang=en. Un code hors trio previent l'appelant.
- Le prompt de recap demande EXPLICITEMENT la langue. L'ancienne formule
  « in the same language as the conversation » laissait le modele deviner —
  sur un canal bilingue, le resume tombait au hasard.
- Les trois messages de service du chemin IA (resume indisponible, IA non
  configuree, resume tronque) sont localises, avec repli sur la formulation
  anglaise historique.
- Le module Claude etant charge PARESSEUSEMENT, recap passe par can() comme
  le fait deja son chemin IA : sans le module, aucun jeton n'est extrait et
  la langue reste celle du canal — comportement historique intact.
- Hygiene : le test de mb608 est renumerote 791 (deux fichiers portaient le
  prefixe 790 apres la passe mb607 ; c'est le mien qui bouge).
- Usage et ligne de commande publique mis a jour. Test 792 (29 assertions) :
  API unitaire (extraction, resolution, casse, hors-trio, repli, cle
  absente), consommation par recap via can(), absence de regle recopiee,
  prompt explicite, 3 messages localises avec repli, syntaxe annoncee.

### mb608 — 'ai summary' parle la langue du canal (et sait etre force)
- La reponse suit desormais la langue du canal : les chansets LangFR /
  LangES (mb563, Helpers::channel_lang) decident, et a defaut main.LANG
  s'applique — dont le defaut est 'en'. AUCUN canal existant ne change de
  comportement : l'anglais reste le defaut historique.
- Forcage explicite par jeton positionnel, dans la meme passe que
  public / <N>l / help : 'ai summary today fr', ou la forme non ambigue
  'lang=fr'. Le jeton est extrait AVANT le parsing du filtre nick. Pour
  pouvoir malgre tout cibler un pseudo homonyme d'une option (fr/en/es,
  public, help...), 'nick=<pseudo>' fournit un echappement explicite.
  Un code hors trio (en|fr|es) previent l'appelant et retombe sur la
  langue du canal.
- Les messages de service sont traduits eux aussi ('Resume de 12
  message(s) (aujourd'hui) sur #chan...', 'Aucun message trouve...'),
  libelles de periode compris, y compris les formes a parametre
  (depuis 2h05m, 7 derniers jours).
- Le PROMPT garde ses metadonnees en anglais et ne gagne qu'une
  instruction de langue : le comportement de resume est inchange a la
  lettre, seule la langue de sortie bouge.
- .ai summary help documente la langue ; la ligne de commande publique
  annonce [en|fr|es] (pin 630 evolue).
- Test 790 (33 assertions) dont une SONDE EXECUTABLE : la passe grep est
  extraite du source et reellement executee sur des arguments realistes
  ('today fr', 'today teuk', '7d 3l public lang=es SlaY', 'lang=de'), ce
  qui prouve qu'un pseudo ordinaire n'est jamais pris pour une langue et
  que le jeton coexiste avec toutes les autres options.

### mb607 — garde pre-commit de l'outil plugin offline
- Le dry-run est rendu explicite : seules les ACTIONS Mediabot ne sont pas
  appliquees. `run` execute bien le script comme un vrai subprocessus et
  n'est PAS un sandbox ; un script de confiance conserve les droits OS du
  compte qui lance l'outil.
- Le sidecar n'est plus pre-lu par l'outil pour deviner son nom. Le premier
  lecteur est desormais le vrai PluginManager (chemin, borne, JSON, identite),
  puis les overrides `--config` sont appliques par un vrai replace load.
- Les fixtures d'events reproduisent les `event_type` du coeur : `join`,
  `part`, `topic`, `kick`, `nick`, `quit`, `cron`; `public_command_observed`
  transporte command/args sans event_type. Si la whitelist routable grandit
  sans fixture correspondante, l'outil refuse de mentir.
- `--storage` passe par le vrai `validate_storage_object` avant d'alimenter
  `data.storage`. Les commandes a niveau (ex. Master) restent testables mais
  l'outil annonce clairement que USER_LEVEL n'est pas emule hors ligne.
- Nouveau test 790 + cookbook pour verrouiller ces garanties de fidelite.

### mb606 — tools/mb_plugin_dev.pl : valider un plugin v2 sans lancer le bot
- Le chainon manquant du confort d'auteur : depuis l'arc v2, ecrire un
  plugin exigeait un bot en marche (et donc une base, un reseau, un
  canal) pour savoir si le sidecar passait. L'outil valide et EXECUTE un
  script hors ligne, sans base, sans IRC, sans rien ecrire.

      tools/mb_plugin_dev.pl validate examples-v2/karma.py
      tools/mb_plugin_dev.pl run examples-v2/karma.py --command thanks \
            --nick aur --arg SlaY --storage /tmp/state.json
      tools/mb_plugin_dev.pl run examples-v2/daily.tcl \
            --event plugin_cron_observed --config CHANNEL='#dev' \
            --config TEXT='Morning!' --data hour=9 --data minute=0

- REGLE DE CONCEPTION, et tout l'interet : l'outil ne reimplemente AUCUNE
  regle. Il monte le vrai PluginManager, le vrai ScriptRunner et le vrai
  ScriptActionRunner derriere un bot hors ligne minimal — bornes, refus,
  fusion de config, routabilite des events, tout vient du code que le bot
  execute. Meme la taille limite affichee pour un store est LUE dans
  $Mediabot::ScriptActionRunner::MAX_STORE_BYTES, jamais recopiee : le
  test 789 verifie qu'aucune borne du contrat n'est en dur dans l'outil.
- Les actions sont PLANIFIEES (apply => 0) : l'outil montre ce que le bot
  ferait — un store affiche son document et sa taille — et n'applique
  rien. Codes de sortie 0/1 exploitables en pre-commit ou en CI.
- Le contexte est construit comme dans le bot, depuis les DONNEES de
  l'evenement : un event reseau (cron, quit, nick) n'a pas de canal, donc
  un target explicite passe. Premiere version de l'outil refusait a tort
  l'annonce de daily.tcl — le piege est desormais verrouille par un test.
- Cookbook regle 9. Test 789 (23 assertions) : compilation, usage, les
  trois exemples reels du depot valides, message d'erreur EXACT du
  PluginManager sur sidecar invalide, absence de borne recopiee,
  execution reelle avec et sans --storage, event reseau avec target
  explicite, event non declare refuse, et aucun repertoire de donnees
  cree par l'outil.

### mb605 — garde pre-commit mb603-mb604 : date, plafonds et verite des gauges
- `plugin_cron_observed` transporte maintenant `year` et son stamp interne
  contient la date complete. `daily.tcl` memorise `year-month-day` : le 4 aout
  2027 n'est plus confondu avec le 4 aout 2026.
- `karma.py` respecte reellement `MAX_TRACKED=200` : si le nick tout juste
  remercie serait elimine par le tri, il remplace l'entree la plus faible au
  lieu de devenir une 201e cle.
- `mediabot_plugin_storage_bytes` est reconcilie a la lecture apres restart,
  remis a zero sur clear ou document invalide, et les symlinks/oversizes
  increments aussi `storage_read_invalid_total`.
- Le collecteur des refus de store ignore sans die les diagnostics mal formes ;
  l'observabilite reste best-effort et ne peut pas transformer un succes en
  echec de dispatch. Le chmod 0600 du fichier temporaire est desormais verifie.
- Pins 782/786/787 et nouveau test 788 (10 assertions) verrouillent les
  regressions ci-dessus.

### mb604 — l'observabilite de la persistance
- Quatre series decrivent desormais le storage mb601 :
  mediabot_plugin_storage_bytes{plugin} (GAUGE : la taille du document
  courant, elle REMPLACE et ne s'additionne pas — comme le document),
  mediabot_plugin_store_total{plugin} (ecritures appliquees),
  mediabot_plugin_store_rejected_total{plugin,reason} et
  mediabot_plugin_storage_read_invalid_total{plugin}.
- Les raisons de refus sont ramenees a un VOCABULAIRE BORNE
  (too_large, too_deep, too_many_keys, key_too_long, not_an_object,
  duplicate, no_sink, invalid_name, write_failed, other) : un label tire
  du texte d'erreur brut ferait exploser la cardinalite Prometheus. Les
  refus sont comptes aux DEUX endroits ou ils naissent — au PLAN (bornes
  du contrat, avant toute application) et a l'APPLICATION (gate fermee,
  second store du meme run, panne du sink).
- Un fichier local abime n'est plus seulement une ligne de journal : il
  devient une serie (read_invalid) tout en restant ignore.
- Discipline mb598 conservee : _pm_gauge/_pm_metric sont best-effort
  (eval + can) — sans sous-systeme metrics, le dispatch est inchange et
  rien ne meurt.
- Test 787 (19 assertions) : declaration des 4 sur un VRAI Metrics,
  ecriture reelle (compteur +1, gauge = taille reelle du fichier, la
  gauge remplace au 2e store), refus au plan par raison (too_large,
  too_deep) sans incrementer les ecritures, refus a l'application
  (duplicate) avec le PREMIER store bien ecrit, fichier hors contrat
  compte read_invalid, best-effort sans metrics, et la table de
  classification verifiee message par message.

### mb603 — la galerie prend vie : karma.py (storage) et daily.tcl (cron)
- Deux mecanismes majeurs livres sans vitrine trouvent enfin leur exemple.
  examples-v2/karma.py : l'exemple A ETAT que le cookbook declarait
  « hors protocole, volontairement sans etat » depuis mb524 — thanks
  <nick> / karma [nick], read-modify-write explicite sur data.storage,
  anti-abus (se remercier soi-meme ne stocke RIEN), et un plafond propre
  MAX_TRACKED=200 qui laisse tomber les plus discrets AVANT que le bot
  refuse le document : le motif « mon plafond sous celui du bot ».
- examples-v2/daily.tcl : trois mecanismes en huit lignes utiles —
  plugin_cron_observed (mb599), config operateur CHANNEL/HOUR/MINUTE/TEXT
  (mb600) et le dernier jour annonce en storage (mb601) pour qu'un
  redemarrage n'annonce jamais deux fois. LECON NEUVE documentee : un
  event cron n'appartient a AUCUN canal, donc la reply porte un target
  EXPLICITE tire de la config (la garde de portee mb524 ne contraint que
  les replies qui ONT un contexte de canal).
- Cookbook : galerie a jour, lecon du target cron ajoutee a la regle 6,
  et la phrase « le protocole est volontairement sans etat » corrigee —
  elle est fausse depuis mb601 ; un timer rebatit toujours depuis ses
  args, le storage est pour ce qui SURVIT au run.
- Test 786 (24 assertions) : chargement reel des 2 sidecars du depot,
  karma en EXECUTION REELLE via le pipeline complet (thanks persiste, 2e
  thanks relit frais et incremente, lecture n'ecrit rien, podium trie),
  anti-abus sans ecriture, 200 nicks passent les bornes du bot, daily
  reel sur les 4 chemins (annonce avec target explicite + memorisation,
  2e tick du jour = silence, autre minute = silence, non configure =
  silence), cookbook verrouille.

### mb602 — garde pre-commit mb598-mb601 : frontieres storage/info/diagnostics
- La persistance accepte maintenant les booleens JSON et reutilise UN SEUL
  validateur complet aux trois frontieres (plan, ecriture, lecture) : profondeur,
  nombre/longueur de cles et taille ne peuvent plus diverger. Les fichiers
  locaux trop profonds, invalides ou symboliques sont ignores et journalises.
- Le nom de storage est revalide comme slug avant resolution ou purge :
  `.plugins cleardata` ne peut plus traverser DATA_DIR. Les lectures et
  `.plugins info` ne creent plus le repertoire ; seul un vrai `store` le cree.
- `.plugins info` borne chaque texte sur une ligne et masque les cles de config
  susceptibles de contenir un secret (password/token/key/auth/credentials),
  sans masquer les champs ordinaires.
- Les erreurs ScriptRunner imbriquees dans `response.errors` restent visibles ;
  les echecs d application d actions comptent aussi dans
  `mediabot_plugin_script_failure_total` pour command ET event.
- Le greeter remplace `%s` comme placeholder LITTERAL : une formule operateur
  telle que `100% welcome, %s` ne peut plus etre interpretee comme programme
  `format` Tcl. Test 785 : booleens, bornes disque, traversal/symlink, lecture
  pure, redaction/injection, diagnostics/metriques et execution Tcl reelle.

### mb601 — chantier D : persistance KV par plugin (le bot ecrit, le script demande)
- Nouvelle action de protocole `{"type":"store","data":{...}}` : le script
  ne touche JAMAIS le disque ; le BOT applique via un store_sink injecte
  par le PluginManager (modele schedule_timer), gate allow_store fermee
  par defaut — les routes v1 sans sink echouent explicitement. Bornes
  validees au plan : objet JSON profondeur <=3, <=256 cles, cle <=64
  chars, serialisation canonique <=16384 octets ; UN SEUL store applique
  par run (le premier gagne, les suivants sont des erreurs).
- Fichier <DATA_DIR>/<name>.json (conf plugins.DATA_DIR, defaut
  plugin-data/ relatif au CWD, cree 0700), ecrit ATOMIQUEMENT
  (temp.$$ + rename), borne re-verifiee a l'ecriture. Lecture a CHAQUE
  dispatch : data.storage arrive FRAIS (l'inverse assume de data.config
  snapshotee — un compteur perime ne sert a personne) ; un fichier
  invalide est journalise et ignore, jamais un die sur le chemin d'un
  dispatch. Ecritures concurrentes : dernier ecrit gagne, documente.
- Partyline : .plugins cleardata <name> (Owner) purge l'etat ; .plugins
  info affiche « storage: N bytes (chemin) ». Cookbook regle 8.
- Sample conf : la section [plugins] devient ACTIVE (en-tete seul, cles
  commentees — aucune entree Config::Simple) pour que le garde-fou 615
  couvre plugins.DATA_DIR ; les pins 431/517 evoluent en verrouillant
  toujours l'esprit « rien d'actif » (unlike DATA_DIR= ajoute).
- Test 784 (19 assertions) : bornes du store, gates (sans sink=erreur
  explicite, un seul store, premier gagnant), atomicite structurelle,
  ROUNDTRIP REEL python (run 1 ecrit n=1, run 2 relit et ecrit n=2, le
  chemin event pousse n=3), cleardata (gate Owner, purge, inconnu), info
  storage, cookbook. Pins evolues : 413/416 (listes de types + store),
  774 (parseur + gate Owner), 781, 412/772/775 (.help), 431/517 (sample).

### mb600 — chantier B : config par plugin dans le sidecar
- Le sidecar gagne un bloc "config" : les DEFAULTS de l'auteur (<=32 cles
  MAJUSCULES [A-Z][A-Z0-9_]{0,31}, valeurs scalaires <=512 octets — memes
  bornes que _normalize_config_map du runner, mais FAIL-CLOSED a la
  validation : l'auteur apprend tout de suite). L'operateur surcharge
  n'importe quelle cle depuis la conf du bot en plugins.<name>.<KEY>,
  sans editer le script ; une surcharge invalide est ignoree avec trace
  et le defaut conserve — la conf de l'operateur n'empeche jamais un
  plugin de charger.
- La config effective est SNAPSHOTEE au load (meme philosophie que la
  config des routes v1 vs data.network frais, mb552) et .plugins reload
  relit sidecar ET surcharges. Elle voyage dans data.config aux DEUX
  dispatchs (commande et event) — le runner la normalisait deja, le
  protocole n'a pas bouge d'un octet.
- greeter.tcl devient la demo vivante : son sidecar declare GREETING ;
  posee dans la conf (plugins.greeter.GREETING = "..."), la formule
  configuree remplace le pool, %s recoit le nick — zero edition du
  script. .plugins info affiche la config effective (valeurs tronquees a
  60 chars). Cookbook regle 7.
- Test 783 (14 assertions) : 4 refus fail-closed, fusion
  defaults+surcharge, surcharge >512 ignoree defaut conserve,
  transmission aux deux dispatchs, plugin sans bloc = rien de transmis,
  reload relit les surcharges, greeter en EXECUTION REELLE tclsh avec la
  formule configuree, info + cookbook verrouilles.


### mb599 — chantier C : la surface d'evenements s'elargit (nick, quit, cron)
- observe_channel_event accepte nick et quit. Ce sont des evenements
  RESEAU — pas de champ channel, la meme realite que les id_channel NULL
  de mb582. nick : le ctx porte nick (ancien) + new_nick (nouveau) +
  is_self (le renommage du bot lui-meme est observable). quit : nick,
  ident/host, message (raison), is_self — et JAMAIS sur netsplit : NS1
  existe precisement pour eviter le travail cher en rafale, lancer des
  scripts hors process par dizaines pendant un split serait pire que les
  ecritures DB deja supprimees.
- Nouveau observe_cron_event : le bind time d'Eggdrop reincarne. Appele
  par le tick 5 s existant (eval-garde comme tout observateur), il emet
  plugin_cron_observed UNE fois par minute (garde _last_cron_stamp,
  jitter <= 5 s, no-op sans listener) avec minute/hour/dow/mday/month —
  le script decide si cette minute le concerne, exactement bind time.
- Le pont scripts suit : liste blanche routable + channel_nick_observed,
  channel_quit_observed, plugin_cron_observed ; _script_event_data laisse
  passer new_nick et les champs cron. Cookbook regle 6 mis a jour (liste
  + le motif « annonce quotidienne = deux tests sur hour et minute »).
- Pins 728 (mb529/535) evolues : quit n'est plus l'exemple de type refuse
  (mode le remplace, la garde demeure), six points d'emission au lieu de
  quatre. Test 782 (26 assertions) : nick/new_nick/pas-de-channel, quit
  avec raison, inconnu refuse, cron champs numeriques + une emission par
  minute, sidecar nick+cron accepte, new_nick et hour/dow traversent le
  pont en conditions reelles, cablages structurels (cron dans le tick,
  NICK old+new, QUIT jamais netsplit), cookbook verrouille.


### mb598 — observabilite du sous-systeme plugins v2 (chantier A)
- Quatre nouvelles metriques Prometheus declarees dans Metrics :
  mediabot_plugin_command_total{plugin,command} (dispatchs passes par le
  pont d'auth — un dispatch autorise dont le script echoue COMPTE),
  mediabot_plugin_command_denied_total{plugin,command} (refus du pont),
  mediabot_plugin_event_total{plugin,event} (events routes vers les
  scripts), mediabot_plugin_script_failure_total{plugin,kind} (echecs par
  kind command/event). Increments via _pm_metric best-effort : sans objet
  metrics, aucun die, dispatch inchange.
- .plugins info <name> en partyline : la fiche complete d'un plugin —
  identite (etat/kind/api/version), source (module ou chemin de script),
  description, commandes du manifest avec niveau + compteur d'appels +
  help, events avec compteur de routage. Mode LECTURE (comme
  loaded/config) : le parseur de verbes gated reste strictement intact.
  Usage et .help gagnent info ; pins 412/772/775 evolues avec le contrat.
- Test 781 (18 assertions) : declaration des 4 metriques (inc reellement
  incrementable sur le VRAI Mediabot::Metrics), compteurs en conditions
  reelles (autorise ×2, refus sans dispatch, event route, echec command
  ET event), best-effort sans metrics, fiche info rendue (compteurs
  vivants dedans, calls=3 car le dispatch autorise echoue compte), inconnu
  explique, garde parseur intact.


### mb597 — garde pre-commit mb592-mb596
- Le routage d'events sidecar accepte maintenant le vrai
  Mediabot::Context de public_command_observed : channel, target, nick,
  command et args scalaires traversent la frontiere JSON au lieu d'un
  contexte vide. Les contextes de canal restent limites a une liste blanche.
- Un manifest d'events refuse les doublons et echoue proprement si aucun
  EventBus complet (on/off) n'est disponible : plus de plugin event charge
  mais silencieusement inerte. Les erreurs ScriptRunner/apply_actions sont
  journalisees avec leurs diagnostics bornes.
- Le quatrieme repli synchrone CommandAsync (echec watch_process) alimente
  maintenant fallback_sync, comme les replis loop/pipe/fork.
- Le flood boot partyline ferme reellement le transport avec
  close_when_empty avant le nettoyage idempotent de session ; sans cela le
  stream IO::Async pouvait rester vivant avec une session deja supprimee.
- Documentation corrigee : six regles v2, actions reply/notice/log, contexte
  public_command_observed, et 35 assertions pour le test des exemples.
- Test 780 verrouille les contextes benis, doublons, EventBus absent,
  diagnostics et gardes structurelles ; les tests 778/779 couvrent le
  quatrieme fallback et la fermeture effective du stream.


### mb596 — durcissement du throttle partyline (anti-amplification + flood)
- Le rate limiter existant (10 lignes / 5 s par session authentifiee,
  exemption pre-auth conservee) repondait « Rate limit exceeded » a CHAQUE
  ligne au-dela de la limite : un collage accidentel de 1000 lignes
  recevait 990 refus — le throttle etait lui-meme un amplificateur.
- Nouvelles regles, limite INCHANGEE : le refus s'annonce UNE fois par
  fenetre, les lignes suivantes sont ignorees en silence (comptees) ; et
  au-dela de 3x la limite dans la meme fenetre (30 lignes), flood
  caracterise : la session est deconnectee proprement (message court +
  _close_session idempotent mb366, log niveau 1 avec login et volume).
- Compteurs cumules _rate_stats{hits, silent_drops, flood_boots} exposes
  au .status sur une ligne Throttle (memoire seule, contrat mb573).
- Test 779 (18 assertions) : rafale reelle a travers _handle_line — 10
  passent, la 11e recoit LE refus, 12..29 silencieuses (drops comptes,
  session vivante), la 30e deconnecte (stream ferme, session nettoyee,
  compteur, log niveau 1), nouvelle fenetre = reprise avec rate_warned reset et refus
  reposable, exemption pre-auth et ligne .status gardees
  structurellement.


### mb595 — .status voit les jobs CommandAsync
- La ligne Async du .status partyline : nombre de jobs en cours + detail
  par job ([label] canal pid duree ecoulee, tries du plus ancien au plus
  recent) + compteurs cumules depuis le demarrage (spawned, completed,
  timeouts, sync fallbacks, lock refusals). L'operateur voit d'un coup
  d'oeil le gros classement qui tourne en fond et l'historique de sante
  du sous-systeme.
- Compteurs poses aux cinq points du cycle CommandAsync : spawn du worker,
  succes (avant le rejeu des intents), timeout (chemin timed_out), les
  QUATRE replis synchrones (pas de loop / pipe / fork / watch_process),
  et le refus de verrou un-job-par-canal. Le record de job gagne le canal
  d'origine.
- Nouvelles fonctions de LECTURE Mediabot::CommandAsync::
  async_jobs_snapshot / async_stats_snapshot — memoire seule, contrat
  mb573 respecte a la lettre : .status ne lance rien, ne tue rien,
  n'attend rien (garde structurelle au test : ni kill ni waitpid ni DB
  dans la section).
- Test 778 (22 assertions) : snapshots unitaires (tri par anciennete,
  elapsed, compteurs absents = 0, liste vide), gardes structurelles des
  cinq points d'incrementation, rendu reel de la section sur un stream
  capture, et refus de verrou en conditions reelles via run_ctx_async
  (compteur incremente, code non execute, notice envoyee).


### mb594 — plugins v2 : greeter.tcl, l'exemple event-driven
- Nouvel exemple plugins/scripts/examples-v2/greeter.tcl : la vitrine du
  routage d'events mb593 — AUCUNE commande, un seul event declare
  (channel_join_observed) dans son sidecar ; chaque join lance le script,
  qui souhaite la bienvenue (pool de formules) et se tait sur le join du
  bot lui-meme (garde is_self, motif cookbook 6 « stay silent when
  misrouted »). Tcl core sans dependance, meme technique d'enveloppe que
  lart.tcl ; l'extraction is_self tolere "1"/1/true.
- COOKBOOK.md : le greeter rejoint la liste des exemples references.
- Test 777 (13 assertions) : sidecar strict pur-event, chargement reel
  depuis le depot (zero commande montee, un listener pose), EXECUTION
  REELLE tclsh des deux chemins (join utilisateur -> reply contenant le
  nick ; join du bot -> ok + zero action), unload retire le listener
  (zero fantome), reference cookbook.


### mb593 — plugins v2 : les events du manifest deviennent des routages reels
- Pour un script sidecar, chaque nom de "events" est desormais un
  ABONNEMENT : le PluginManager s'abonne sur l'EventBus au load et lance le
  script avec le nom d'event et un contexte borne (channel, nick, message,
  topic, kicked, is_self ; command/args pour public_command). Liste blanche
  %ROUTABLE_SCRIPT_EVENTS = ce que le bot emet aujourd'hui :
  public_command_observed + channel_{join,part,topic,kick}_observed ; un
  event hors liste est refuse au load avec la liste dans le message. Les
  plugins in-process ne changent PAS (ils s'abonnent eux-memes dans
  register(), leur liste reste informationnelle).
- Memes gates que les commandes (apply + allow_irc, topic/kick/ban fermes)
  mais PAS de notice en cas d'echec — un evenement n'a pas d'appelant a
  prevenir : l'echec va au journal, c'est tout. is_enabled verifie a
  CHAQUE evenement (disable = silence sans dechargement).
- Cycle de vie complet, dans le moule transactionnel mb591 : les
  abonnements suivent exactement les commandes montees — desabonnement a
  l'unregister (off() par reference exacte, discipline mb242 : zero
  listener fantome), replace sans doublon, rollback d'un sidecar devenu
  invalide RESTAURE les abonnements precedents (l'instance restauree route
  toujours, prouve au test).
- COOKBOOK chapitre 10 : regle 6 (events = vraies souscriptions, liste
  blanche, squelette greeter). Test 776 (27 assertions) : refus hors liste
  avec liste dans le message + zero demi-etat, meme manifest libre pour un
  module in-process, abonnement + routage reel via emit (event/contexte
  transmis, gates), echec au journal sans notice, disable/enable, replace
  sans doublon + nouvel event, rollback restaure et route, unload zero
  fantome, regle 6 verrouillee.


### mb592 — plugins v2 : les exemples et le cookbook
- Nouveau repertoire plugins/scripts/examples-v2/ : trois scripts complets
  avec leur sidecar, un par langage. fortune.pl (Perl : pools d'aphorismes
  par categorie ET une commande 'fortunes' declaree level "Master" — la
  demonstration vivante du pont d'autorisation : le refus tombe AVANT
  d'executer le script) ; coin.py (Python : pile ou face, plafond anti-abus
  1..10, motif cookbook 3) ; lart.tcl (Tcl core sans dependance, technique
  d'enveloppe minimale d'eightball.tcl — le clin d'oeil Eggdrop assume).
  Chaque script parle mediabot-script-v1 a l'identique des examples/.
- COOKBOOK.md : chapitre 10 « Plugin v2: declare your commands in a
  sidecar manifest » ajoute en fin de fichier (zero renumerotation des
  chapitres existants) — le contrat en six regles : sidecar obligatoire
  et valide, level 0 ou description USER_LEVEL (plus petit = plus fort),
  actions reply/notice/log (topic/kick/ban refuses a l'application),
  echecs sobres, cycle de vie = celui des plugins.
- Test 775 (35 assertions) : les trois sidecars charges par load_script_v2
  avec un VRAI ScriptRunner pointe sur plugins/scripts du depot (montage,
  niveaux portes par le registry — fortune Master) ; EXECUTION REELLE des
  trois langages via run_script (perl, python3, tclsh) avec verification
  ok + action reply non vide ; JSON strict et coherence name=basename ;
  regles cles du chapitre 10 verrouillees.


### mb591-B3 — alignement de la suite CI plugins v2
- Les pins historiques 470 et 772 acceptent le contrat courant :
  `Scalar::Util` importe maintenant `refaddr` avec `blessed`, et l'aide
  `.plugins` expose `loadscript`.
- La fixture 774 retourne le plan structure attendu par ScriptActionRunner.
- Le wrapper des commandes script ne dereference plus un resultat scalaire et
  accepte des diagnostics `apply_errors` sous forme de hashes ou de chaines ;
  les formes imbriquees recoivent un message generique sans faire tomber le
  dispatch. Le test 775 verrouille ces chemins.

### mb591 — plugins v2 : derniere garde pre-commit
- Le replace/reload devient transactionnel jusque dans le montage des
  commandes : l'ancienne entry et ses commandes sont restaurees si le nouveau
  montage echoue. L'etat enabled/disabled est conserve lors d'un reload reussi
  comme lors d'un rollback.
- Un manifest de module qui declare des commandes exige maintenant un vrai
  objet enregistre et un CommandRegistry disponible ; aucun plugin v2 ne peut
  rester charge avec une surface de commandes silencieusement absente.
- Les scripts v2 doivent exister comme fichiers reguliers au chargement. Le
  sidecar est valide contre les echappements par symlink et lu avec une borne
  REELLE de 8 Ko avant decode JSON (plus de slurp potentiellement illimite).
- Le resultat de ScriptActionRunner est verifie : `applied_ok=0` n'est plus
  transforme en faux succes ; l'erreur est journalisee et une notice sobre est
  envoyee au demandeur.
- L'aide partyline mentionne desormais `loadscript`. Test 775 : 22 assertions
  sur rollback, etat preserve, sidecar, objet/registry fail-closed et erreurs
  d'application.

### mb590 — arc plugins v2, increment 5 : les scripts externes rejoignent le contrat
- Un script Perl/Python/Tcl devient un plugin v2 via un manifest SIDECAR
  JSON obligatoire (<script>.manifest.json a cote du script), meme forme
  que le manifest in-process. load_script_v2 : chemin valide par
  validate_script_path du runner (memes gardes anti-traversal que toute
  execution), langage par extension, sidecar borne (8 Ko) et decode
  strictement, validation par _validate_manifest (method-check saute et
  documente — le mensonge d'un script se detecte a l'execution).
- L'entry porte kind=script + script_path ; montage, autorisation (pont
  mb589 partage — une commande 'Master' de script refuse un User avant
  meme de lancer le script), demontage et replace sont EXACTEMENT le cycle
  de vie des plugins in-process.
- Dispatch : run_script(path,'public_command', champs du ctx) — timeout,
  bornes stdout/actions du runner inchanges — puis apply_actions en vif
  avec apply+allow_irc SEULEMENT : les gates intrusives (topic/kick/ban)
  restent fermees par defaut (modele mb545/554/564). Echec du run = notice
  sobre au nick, aucune action appliquee, raison au journal.
- Partyline : .plugins loadscript <path> [name] (Owner) ; reload conscient
  du kind — un script se recharge en relisant son sidecar, meme rollback
  (sidecar devenu invalide = instance precedente toujours active).
- Test 774 (31 assertions) : chargement (kind/api/commandes), refus
  traversal/extension/sidecar absent/JSON invalide/trop gros, dispatch
  (chemin/event/nick/args transmis, apply=1 allow_irc=1 gates fermees),
  echec sans apply, pont d'auth (User refuse/Owner passe), replace relit
  le sidecar, unload demonte, pins partyline. Pin usage 412 etendu.
- L'ARC PLUGINS V2 EST COMPLET : manifest (mb586), montage (mb587), cycle
  de vie partyline (mb588), autorisation (mb589), scripts externes (mb590).

### mb589 — arc plugins v2, increment 4 : le pont d'autorisation
- Le contrat level devient auto-documente : 0 = commande publique, sinon
  une DESCRIPTION de la table USER_LEVEL de l'instance ('Owner', 'Master',
  'Administrator', 'User'...). Les entiers >0 du contrat mb586 n'ont
  JAMAIS ete montables (refus mb587) : ils recoivent un message de
  migration precis — aucun plugin existant ne casse.
- Les commandes a niveau se MONTENT desormais. Le wrapper verifie
  l'autorisation a CHAQUE dispatch (jamais figee au montage) :
  identification par get_user_from_message (le meme chemin que logBot),
  authentification exigee, niveau compare par checkUserLevel (semantique
  maison : plus petit = plus fort — un Owner passe une commande Master).
  Refus fail-closed de bout en bout : pas de message dans le ctx, user
  inconnu, non authentifie, niveau insuffisant ; notice « Access denied »
  au nick (silencieux si aucun contexte), trace niveau 3. L'entry registry
  porte le level declare.
- Pins d'epoque evolues : 770 (level hors bornes -> message de migration +
  nouveau cas description mal formee), 771 (le refus « auth bridge » a
  saute, remplace par la migration).
- Test 773 (21 assertions) : contrat (0/description/entier>0/mal formee),
  montage de la commande Master, dispatch complet — non authentifie refuse
  avec notice et methode non appelee, Owner passe Master, User refuse,
  sans message = refus silencieux, level 0 sans check, gardes
  structurelles (verification par dispatch, pont appele avec le level du
  manifest).

### mb588 — arc plugins v2, increment 3 : cycle de vie a chaud en partyline
- .plugins pilote desormais le cycle de vie : load <Module> [name],
  unload <name>, reload <name> (Owner), enable/disable <name> (Master+,
  comme .schedule). Refus expliques ; toute erreur de chargement est
  montree en clair — le die du PluginManager porte deja la raison precise
  (manifest rejete, collision, methode manquante).
- reload = VRAI rechargement : delete %INC puis load replace ; si le
  nouveau code echoue (require, manifest, register), le die tombe avant
  register_plugin — l'instance precedente reste enregistree et ACTIVE, ses
  commandes continuent de servir (rollback naturel, annonce « previous
  instance still active »).
- Validation : un replace de soi-meme n'est plus une fausse collision — la
  commande deja au registry est tolerée si son entry porte plugin=>meme
  cle (le montage mb587 l'etiquette) ; toute autre appartenance reste un
  refus.
- Liste enrichie (api=N, commands=...), usage et .help a jour. Contrat 412
  (mb173) evolue : les mutations existent mais UNIQUEMENT dans le bloc
  gate par niveau ; la section de lecture reste pure (garde structurelle).
- Test 772 (20 assertions) : gates par niveau (y compris niveau indefini),
  load reel avec annonce api/commandes, erreur affichee, disable/enable
  pilotent le silence, reload de bout en bout sur module DISQUE (le
  nouveau code sert), echec de reload = instance precedente vivante,
  unload demonte, usage/.help.

### mb587 — arc plugins v2, increment 2 : montage automatique des commandes
- Les commands du manifest se montent au load dans le CommandRegistry
  (source public) : handler wrapper qui verifie l'etat enabled du plugin a
  CHAQUE dispatch (disable = la commande se tait sans dechargement, trace
  niveau 4) puis appelle $object->command_<nom>($ctx) ; plugin/description/
  level portes par l'entry registry ; le chemin de dispatch existant
  (handler_for avant la table legacy, mb166) rend la commande vivante sans
  autre cablage. Montage atomique : un echec demonte ce qui vient d'etre
  monte, retire le plugin fraichement enregistre, et remonte l'erreur.
- Validation durcie : une commande declaree sans methode command_<nom> =
  manifest menteur, refuse AVANT register() ; level>0 refuse au MONTAGE
  avec message explicite — le pont d'autorisation USER_LEVEL (plus petit =
  plus fort) est l'increment suivant, d'ici la jamais une commande
  privilegiee sans controle. Ordre des refus : collisions d'abord, methode
  ensuite (diagnostic precis).
- Demontage sur tout le cycle de vie : CommandRegistry::unregister_command
  (retire l'entree + ses aliases, idempotent) ; unregister_plugin demonte
  AVANT le teardown objet ; replace avec objet different demonte l'ancien
  (les deux chemins, direct et load/defer) ; same-object refresh conserve
  les commandes et herite mounted_commands (discipline mb248). Une commande
  fantome serait le jumeau exact des listeners fantomes mb233.
- Test 771 (23 assertions) : montage+dispatch reels sur un vrai registry,
  disable/enable, unregister sans fantome, refus menteur (aucun demi-etat),
  refus level>0, same-object refresh, unregister_command unitaire (aliases,
  idempotence), garde demontage-avant-teardown. 770 adapte au durcissement.

### mb586 — arc plugins v2, increment 1 : le manifest
- Ouverture de l'arc v2 (cap 3.5). Un plugin v2 expose une sub manifest
  declarative : api=2, name (slug, anti-usurpation : doit correspondre au
  nom d'enregistrement), version, description, commands (slug + help +
  level 0..1200, collision refusee contre le CommandRegistry du bot ET
  contre les manifests des autres plugins), events (noms valides).
- Validation FAIL-CLOSED placee AVANT $module->register() : un manifest
  invalide ne produit aucun effet de bord (meme discipline que le refus de
  doublon mb233). Un module sans manifest reste un plugin v1 legacy,
  accepte tel quel (metadata api=1) — zero regression.
- L'entry porte manifest + metadata.api ; version/description de l'entry
  viennent du manifest quand il existe. Demo migre en v2 (0.002) : premier
  plugin dont la surface se lit sans ouvrir le code.
- Test 770 (25 assertions) : cas valide, 14 refus cibles, collision
  inter-plugins, compat v1, integration load_perl_module, garde
  structurelle validation-avant-register.
- Prochains increments annonces : montage automatique des commandes du
  manifest dans le CommandRegistry ; cycle de vie partyline
  (list/load/reload/unload) ; manifest sidecar pour les scripts externes
  (Perl/Python/Tcl) via ScriptRunner.

### mb585 — les logs du worker ne se perdent plus (relais par le pipe)
- Incident #quebec post-mb583 : « lb » termine en 40.30s (pile la borne
  max_statement_time=40) avec 2 lignes au lieu de 4, et AUCUN log du worker
  dans le journal — POSIX::_exit(0) sort sans vider les buffers du logger
  herite, donc le message decisif du gather (« ARCHIVE query failed ...
  live result kept ») etait perdu. Diagnostic a l'aveugle.
- L'enfant recoit desormais un logger-collecteur (borne MAX_WLOGS=40,
  surplus compte et annonce) ; les logs voyagent dans le resultat JSON
  (les deux chemins, succes et echec) et le parent les rejoue au reap via
  son vrai logger, prefixes « [worker <label>] », avant les messages.
  logBot reste non facade (ecritures DB via le dbh isole, correctes).
- Gardes 769 (+8) : collecteur unitaire (contenu, borne, surplus),
  branchement enfant, rejeu prefixe, embarquement dans les deux chemins.

### mb584 — normalize couvre aussi la table d'archive
- Verification terrain mb583 : le gel est mort (« lb » sur #teuk servi en
  0.48s ; pendant les 30 s du worker de #quebec, ticks reguliers, Hailo,
  cache — le bot vit). Le « Database error » a 30.01 s = READ_TIMEOUT du
  handle isole (defaut 30 s) : la requete de #quebec depasse car les index
  canon n'ont jamais ete crees. L'archivage massif seul ne suffirait pas :
  les gathers mb576 scannent vif ET archive, et l'archive (creee LIKE)
  herite des memes index bancals.
- tools/normalize_channel_log_indexes.pl : pipeline factorise en
  run_table($table) et applique aux DEUX tables — CHANNEL_LOG puis
  <ARCHIVE_DBNAME>.CHANNEL_LOG_ARCHIVE si configuree (nom valide par regex,
  presence verifiee via information_schema ; absente = message, pas
  d'erreur). Memes 4 index canon, memes ADD/DROP INPLACE LOCK=NONE, DROP
  toujours calcules sur l'etat projete par table. Code retour agrege.
- Gardes 759 (+9) : plus aucun ALTER en dur, archive par le meme pipeline,
  validation regex, information_schema, code retour. 761 evolue
  ($total_failed).

### mb583 — les commandes carriere quittent la boucle d'evenements
- Terrain Undernet : « m lb » sur la table vive de 5M lignes a tenu la
  boucle 60 s (SLOW PRIVMSG 60.60s, event loop stalled ~59.52s) avant que
  MariaDB ne tue la requete — le bot etait fige pour tous les canaux.
  C'etait le point 5 de la revue pre-commit, reporte deux fois.
- Nouveau `Mediabot::CommandAsync` (moule mb559/571) : la commande forke,
  l'enfant execute la sub INCHANGEE avec une connexion DB isolee
  (InactiveDestroy sur les handles herites, `SET SESSION
  max_statement_time=40` en borne dure) ; des facades locales collectent
  ses botPrivmsg/botNotice/botAction en INTENTS (bornes, tronques avec
  drapeau au-dela) — l'enfant ne touche jamais la socket IRC ; le parent
  rejoue les intents au reap via les vrais helpers, donc AntiFlood,
  NoColors et la file differee mb568 s'appliquent. logBot n'est pas
  facade : il ecrit via le dbh isole. Timeout 45 s TERM puis KILL, verrou
  « un gros job par canal », reap watch_process, fallback SYNCHRONE
  documente (commande de lecture : degrader vers l'historique vaut mieux
  qu'une commande morte).
- 16 entrees du dispatch wrappees : stats, top, streak, wordcount, when,
  profil/profile, dashboard, compat, compare, heatmap, milestone(s),
  leaderboard/lb, chronos/chrono/timeline. last et seen restent synchrones
  (LIMIT indexes). Tests 701/712 evolues (la cible du dispatch est
  inchangee, via le wrapper).
- Test 769 (41 assertions) : facade unitaire sans fork (ordre des intents,
  borne+truncated, exception capturee avec intents partiels, facades
  retirees apres), gardes structurelles du worker, cablage des 16 entrees,
  last/seen non wrappes.

### mb582 — verify NULL-safe : les quits reseau archivent enfin (VRAIE cause)
- La contradiction Undernet (« seul id_channel diverge : 3816 » vs
  « align: 0 ») etait le symptome d'un angle mort SQL partage : NULL = NULL
  n'est pas vrai, NULL <> NULL non plus. Les quits sont des evenements
  RESEAU — id_channel NULL par design (schema : DEFAULT NULL). Le VERIFY du
  bot (arch.id_channel = live.id_channel) ne pouvait donc JAMAIS valider un
  lot contenant des quits : sa tache nocturne butait silencieusement a
  chaque run et le stock ne descendait pas. Les lignes etaient IDENTIQUES
  (NULL des deux cotes), pas divergentes.
- Fix : toutes les comparaisons nullables passent en <=> (NULL-safe) — dans
  le VERIFY du bot ET de l'outil (toujours identiques ligne a ligne, garde
  768), dans l'align (NOT(<=>) couvre aussi un vrai NULL-vs-valeur), et
  dans le diagnose (field-level NULL-safe + compteur both-NULL explicite +
  grille de lecture « network-wide events »).
- Gardes test : <=> exige dans les DEUX verify, egalite stricte bannie,
  aucune divergence <> NULL-blind restante dans l'outil, both_null_chan
  affiche.

### mb581 — diagnose v2 + --align-archive-channel-ids (incident Undernet resolu)
- Le diagnose Undernet a parle : charsets identiques, 5000/5000 presents,
  ts/event/nick/host/texte identiques a l'octet — SEUL id_channel diverge
  (1184/5000 ok). Memes evenements, referentiel de canaux d'une autre
  epoque dans l'archive. Diagnose v2 : distribution du mapping
  (live.id_channel -> arch.id_channel) avec noms resolus dans CHANNEL et
  bornes ts par paire ; les requetes muettes affichent desormais errstr ;
  collation de table extraite correctement (l'ancienne regex attrapait
  celle d'une colonne).
- `--align-archive-channel-ids` : realigne l'ARCHIVE sur le vif (autorite :
  il joint la table CHANNEL courante) pour les lignes par ailleurs
  IDENTIQUES a l'octet — UPDATE de l'archive uniquement, le vif n'est
  jamais ecrit (garde testee) ; dry-run par defaut, --execute par lots de
  5000 avec budget max-per-run ; refuse --diagnose et --loop. Une ligne qui
  differe par autre chose qu'id_channel n'est jamais touchee.
- Gardes test : section align sans aucune ecriture de CHANNEL_LOG, identite
  a 5 champs exigee, extraction du VERIFY re-ancree (l'outil contient
  desormais d'autres COUNT sur la table d'archive).

### mb580 — mode --diagnose : expliquer un « verify failed » sans rien toucher
- Premier run reel sur Undernet : `verify failed: 1184/5000` — le VERIFY a
  fait son travail (aucune suppression du vif). `--diagnose` (LECTURE SEULE,
  refuse --execute) explique pourquoi : definitions des deux tables
  comparees (alerte explicite si les CHARSETS different — BINARY convertit
  avant de comparer, les lignes non-ASCII ne verifieraient jamais),
  repartition du premier lot en absent/identique/DIVERGENT avec le champ
  fautif (SUM par champ), echantillon de 5 lignes divergentes en HEX
  (ts live vs arch annote « DIFFERENT EPOCH? id reuse suspected » quand les
  dates n'ont rien a voir), et grille de lecture des trois scenarios.
- Gardes test : section diagnose sans aucun `$dbh->do(` (les selects
  seulement), garde --diagnose/--execute, SHOW CREATE, HEX, alertes.

### mb579 — tools/archive_channel_log_once.pl : archivage ponctuel fidele au bot
- Nouvel outil one-shot qui rejoue EXACTEMENT la tache quotidienne
  `archive_channel_log` (mb569/570/571) avec la conf d'une instance : memes
  cles [mysql], memes bornes (presence 1..3650 j, contenu 0..36500 j, budget
  5000..2000000), meme flux par lots de 5000 (INSERT IGNORE -> VERIFY
  d'identite BINARY champ a champ -> DELETE, plafond strict), CREATE LIKE
  idempotent. Dry-run par defaut (compte les lignes eligibles par politique
  et estime le nombre de runs) ; `--execute` = un run identique au bot ;
  `--execute --loop` = rattrapage complet (runs enchaines avec pause
  `--sleep`, defaut 2 s, jusqu'a epuisement). `--max-per-run` optionnel,
  borne comme le bot. Aucun backtick, mot de passe jamais imprime, repli
  DBD::MariaDB -> DBD::mysql comme les outils freres.
- Test 768 : le bloc VERIFY de l'outil est verifie IDENTIQUE LIGNE A LIGNE
  a celui du bot, bornes et flux presents dans les DEUX fichiers, dry-run
  sans aucune ecriture, --loop refuse sans --execute, VERIFY avant DELETE.

### mb579 — derniere garde pre-commit : resultat archive non contamine
- `channel_log_gather` echoue maintenant proprement si une erreur de fetch
  survient APRES que des lignes d'archive ont deja ete livrees au callback :
  ces lignes partielles ne peuvent pas etre retirees generiquement, donc le
  resultat est marque `tainted`, `live_ok` repasse a 0 et la commande refuse
  d'afficher un historique incomplet. Une panne archive avant toute ligne
  reste best-effort et conserve le resultat du vif.
- `stats` affiche desormais `first seen` meme pour un nick apparu mais encore
  silencieux (`0 message`) et ne le qualifie plus a tort de « not in
  database ».
- Test 768 : fetch archive avant/apres une ligne, contrat fail-closed et
  garde d'affichage de la premiere apparition silencieuse.

### mb578 — semantique « premiere apparition » et contrat LIVE partout
- `when` retrouve son sens (revue pre-commit) : mb577 avait sur-applique le
  filtre public/action et transforme « premiere apparition » en « premier
  message » — un nick ayant rejoint sans parler etait declare absent et
  l'archive de presence ignoree. Deux gathers desormais : premiere
  apparition (tout event_type, scope `all` — un JOIN archive de 2018
  anterieur au premier message fait foi) + compteur de messages
  (public/action, scope `content`) ; un nick apparu sans parler affiche
  « 0 msg(s) ».
- `stats` : msg_count/last_msg restent des messages ; `first seen` redevient
  la premiere TRACE du nick (gather separe, scope `all`, sans filtre).
- Contrat « LIVE KO = echec franc » applique aux 31 gathers : chaque appel
  est capture et verifie (`profil`, `dashboard`, `chronos`, `compat`,
  `seen`, `leaderboard`, et les secondaires de `stats`/`top`) — plus de
  « No history found » ou « no activity » sur une base en panne, plus de
  rang #1 calcule sur une fusion vide. Deux exemptions DOCUMENTEES qui
  degradent proprement : la ligne bonus « your rank » de `top` et le
  suffixe « activity rank » de `wordcount` sont omis sur panne au lieu
  d'inventer un rang.
- Helper : panne du VIF = arret IMMEDIAT de la boucle (l'archive,
  potentiellement une requete historique couteuse, n'est jamais tentee) ;
  les erreurs de fetch (`$sth->err` apres la boucle) sont detectees et
  traitees comme des pannes ; zero ligne reste un succes valide.
- Test 767 (68 assertions) : arret immediat prouve sur fixture (l'archive
  n'apparait pas dans le journal du dbh), erreur de fetch, fusion when
  2018-archive vs 2024-vif, structures when/stats, comptage exhaustif
  gathers vs checks live_ok par sub avec les deux exemptions.
- Test 766 : mbWhen_ctx retiree de l'obligation globale public/action qui
  verrouillait la mauvaise semantique.

### mb577 — securisation du gather archive (revue pre-commit)
- Scope de sources : `channel_log_sources($self, $scope)` ne joint l'archive
  que si elle peut CONTENIR les donnees — `content` exige
  `CHANNEL_LOG_ARCHIVE_CONTENT_DAYS > 0`, `presence` exige
  `PRESENCE_DAYS > 0`, `all` l'une des deux. Conf Undernet (CONTENT=0) :
  les commandes de contenu ne touchent plus l'archive de presence.
- Vide != panne : `channel_log_gather` retourne
  `{ live_ok, sources, executed, ok_sources, rows }` ; zero ligne est un
  succes valide (`m last NickInconnu` repond fonctionnellement, plus jamais
  « Database error ») ; un echec du VIF est un echec franc ; un echec de
  l'archive est logue et le resultat du vif conserve.
- Casse : toutes les cles de fusion par nick sont normalisees `lc`
  (SlaY archive + slay vif = une identite, 300+800=1100) ; casse
  d'affichage memorisee a la premiere rencontre.
- Semantique : les metriques affichees en « msg » (stats, top, streak,
  compare, heatmap, when) filtrent explicitement
  `event_type IN ('public','action')` — la presence ne gonfle plus les
  compteurs de messages.
- Predicats indexables : `DATE(cl.ts) = ...` remplace par des plages
  `ts >= ... AND ts < ...` (top/wordcount/recap periods today/yesterday).
- `wordcount all` streame les textes dans les compteurs (plus d'accumulation
  du corpus entier en memoire) ; le mode plafonne reste borne a
  2 x ROW_LIMIT avant troncature aux plus recents.
- Test comportemental 766 : matrice de scope (dont conf Undernet), vide,
  panne vif, panne archive, fusion de casse, filtres event_type, absence de
  DATE()=, streaming, tous les gather scopes.

### mb576 — compteurs carriere : per-table + fusion Perl (remplace UNION ALL)
- L'analyse (ChatGPT) etait juste : dans une derivee `(vif UNION ALL archive)`,
  MariaDB pousse les WHERE dans les branches mais PAS les ORDER BY/LIMIT — un
  `m last` d'un gros parleur materialisait toutes ses lignes pour en garder
  une, et meme les COUNT materialisaient avant d'agreger. Le modele correct
  etait celui de mb570 (onthisday) : une petite requete PAR TABLE, chaque
  branche sert ses index, la fusion se fait en Perl.
- Nouveaux helpers `Helpers::channel_log_sources` et
  `Helpers::channel_log_gather` (token litteral `__CLSRC__`, best-effort par
  source) ; `channel_log_from` (UNION ALL) supprime.
- Toute la surface carriere refactoree : stats (x4 apres la separation
  first_seen de mb578), top (x3 : total, groupes, compteur cible du caller ;
  le rang reutilise la fusion sans quatrieme requete), streak, leaderboard,
  wordcount (x2),
  last, compat (x2), seen (x2), when, compare, heatmap, profil (x3),
  dashboard (x2), chronos (x4), milestone.
- Fusions plus JUSTES en prime : un nick a cheval vif/archive compte sa somme
  dans les rangs et podiums (l'ancien HAVING/LIMIT par branche le sous-
  estimait) ; les nicks distincts du dashboard passent par un set Perl.
- Fenetres recentes (mood, recap, sparkline dashboard, taux milestone)
  inchangees : vif seul.
- Tests 763/764/765 refondus sur le nouveau contrat (fixture DBH a deux
  sources, garde « aucun UNION ALL hors commentaires »).

### Fixed — complete live+archive lifetime view (mb576, coverage pass)

- Coverage extension (kept, mechanism replaced by the per-table refactor
  above): `top` uses one lifetime source for totals, rows and caller rank;
  `wordcount` ranks against the same population; `compat` reaches
  archived-only users; `seen` fallback, `when`, `compare`, `heatmap`,
  `profil`, and the lifetime sections of `dashboard`, `chronos`, `milestone`
  all see the archive. Explicit recent windows (24h/7d/30d/90d, mood, recap,
  archive ETA) remain live-only by design.
- Reclassified the earlier truthful archive-worker dashboard fix as mb573-B2,
  avoiding two unrelated mb574 labels in the same development batch.

### Added — text readers join the live+archive view (mb575) — mechanism superseded by mb576/mb577

- Sequel to mb574 (counters): three text readers now go through
  Helpers::channel_log_from — wordcount (career sample, ORDER BY primary
  key stays globally coherent since PKs are preserved on move), last (the
  true last message of a long-gone nick lives in the archive) and compat
  (the 5000-message vocabulary sample extends to the archive for
  low-activity nicks). mood intentionally stays live-only (recent
  windows), and the mb574 interpolation guard still holds file-wide.

### Added — career counters see the archive (mb574) — mechanism superseded by mb576/mb577

- Direct sequel to mb570 (which only taught onthisday): the six CAREER
  counter sites now read live + archive through a single
  Helpers::channel_log_from fragment — stats (message count, channel total,
  rank), top (total), streak (distinct days) and the leaderboard msgs
  section. Without a configured archive the fragment is byte-identical to
  the historical 'CHANNEL_LOG' (zero regression); with one, live and annex
  are joined by UNION ALL and MariaDB pushes the predicates into both
  tables so their indexes keep serving. Recent-window features (mood,
  recap) intentionally stay on the live table. Interpolation safety: the
  q{} queries containing REGEXP '$)' sequences are spliced by
  concatenation, never converted to qq{} — a dedicated guard forbids the
  dangerous combination file-wide.

### Fixed — truthful archive dashboard state (mb573-B2)

- Partyline `.status` now shows a currently running archive worker before the
  previous run result; after the first completed run, later workers are no
  longer hidden behind stale history.
- The archive worker now distinguishes a successful zero-row pass from a hard
  SQL/configuration failure. Invalid event policies, missing handles, failed
  table creation, SELECT preparation/execution, INSERT, verification or DELETE
  produce a non-zero worker exit instead of a misleading `exit=0`.

### Added — .status operator dashboard lines (mb573)

- Partyline .status now reports the three queues/background jobs an
  operator actually wonders about, from in-memory state only (same
  non-blocking discipline as the DB/Loop lines — .status never queries
  anything): FloodQ (deferred messages per +AntiFlood channel, with an
  UNARMED flag if a drain timer is missing), AchvQ (pending deferred
  achievement checks), and Archive (disabled / enabled-no-run / worker
  running with pid / last run with exit code, duration and signal). The
  mb571 reap callback now memorizes its last run for this display.

### Added — bilingual horoscope via channel language (mb572)

- The horoscope now speaks the channel's language (Helpers::channel_lang,
  mb563): +LangFR channels keep the historical French reading; every other
  channel (and PMs following a non-fr main.LANG) get a full English version
  — moods, element openers, social/work climates, events, advice, warnings,
  colours, sign names (Aries..Pisces) and elements, translated at display
  time only. Every English pool has exactly the same size as its French
  twin, so one LCG draw lands on the same "card" in both languages, and
  the mb444 deterministic-draw contract is untouched (zodiac boundaries
  remain covered by their own canonical test). Second consumer of
  channel_lang after 8ball.

### Fixed — archive pre-commit safety hardening (mb571)

<!-- mb571-B1: pre-commit archive hardening -->

- The daily CHANNEL_LOG archive now runs in a forked worker with a fresh,
  bounded database handle and IO::Async process reaping, so a multi-million-row
  catch-up cannot freeze IRC. Shutdown terminates and reaps that worker.
- SQL archive batches now enforce MAX_PER_RUN exactly and compare the full row
  identity in live and archive tables before deleting. The legacy monolithic
  purge fails closed whenever the twin archive is configured.
- archive_channel_log.pl freezes executions at a primary-key high-water mark,
  uses indexable month ranges with real-date validation, writes private unique
  gzip files, and preserves the distinction between SQL NULL and a literal \N.
- normalize_channel_log_indexes.pl now skips every projected DROP if any ADD
  failed and exits non-zero, preventing removal of the only usable index.
- Documentation now states the exact scope: onthisday reads live + archive;
  other lifetime commands and achievements still use the live retention window.
- The LUSERS throttle regression test now uses a fixed expired timestamp,
  avoiding full-suite wall-clock and shared-package import flakiness.

### Added — two-tier archive retention + archive-aware onthisday (mb570)

- archive_channel_log gains a second, opt-in retention tier: CONTENT rows
  (public/action/notice/topic/invite by default) older than
  CHANNEL_LOG_ARCHIVE_CONTENT_DAYS also move to the twin archive database.
  Default 0 keeps content in the live table forever; the presence tier
  (7 days) runs unchanged, and MAX_PER_RUN is shared across both tiers.
- onthisday now reads LIVE + ARCHIVE and merges per year (messages summed,
  people maxed, source remembered); the per-year top nick and the era quote
  are fetched from whichever table(s) the year lives in. Best-effort: no
  archive configured, table missing or grants absent => exact historical
  behaviour. Archiving old public no longer amputates channel memory —
  which unlocks the remaining mass action on the Undernet instance.

### Added — daily archive to a queryable twin database + index canon (mb569)

- New daily scheduler task channel_log_archive: rows of the configured
  event types (default: presence — join,quit,mode,part,nick,kick) older
  than PRESENCE_DAYS (default 7) are MOVED into
  <ARCHIVE_DBNAME>.CHANNEL_LOG_ARCHIVE on the same MariaDB server — a real
  queryable table (created automatically, same schema), not a dead dump.
  The predicate is age-based ("older than N days"), so a bot that was
  offline catches up by itself, bounded by MAX_PER_RUN per pass. Replay
  safety: batches of 5000, INSERT IGNORE, then a COUNT verification of the
  whole batch in the archive BEFORE any DELETE — a crash between the two
  steps replays without loss or duplication. Disabled unless
  CHANNEL_LOG_ARCHIVE_DBNAME is set; the bot user needs SELECT,INSERT,
  CREATE on the archive database.
- New tools/normalize_channel_log_indexes.pl (4th of the family): compares
  CHANNEL_LOG's real indexes to the canonical set covering every hot query,
  ADDs what's missing and DROPs prefix-redundant ones (computed on the
  PROJECTED state, so `nick` falls once (nick,event_type) is planned) in
  online DDL — dry-run by default, out-of-canon indexes are flagged for
  review, never dropped automatically. Run it with each instance's conf to
  keep every database identical.
- Fixed analyze_channel_log.pl redundancy detector crash ("Can't use
  string as ARRAY ref"): `for my $a/$b` loop variables shadowed the sort()
  globals. Guard added: no $a/$b loop variables in either index tool.

### Fixed — AntiFlood defers instead of dropping the bot's own output (mb568)

- Root cause of "leaderboard doesn't show everything": on +AntiFlood
  channels, botPrivmsg/botAction silently DROPPED the bot's own messages
  once the flood window filled — any multi-line command (leaderboard,
  horoscope, stats, chronos) lost its tail. Regulated messages are now
  deferred: bounded per-channel queue (30), drained one message every 2s
  by a countdown timer, each deferred send going through the full path
  (NoColors, badword, logging) at real emission time; re-blocked messages
  return to the HEAD of the queue so display order is preserved. A full
  queue drops the newest message with a level-3 log — never silently.
- analyze_channel_log.pl gains a redundant-index detector: any secondary
  index whose columns are a strict prefix of another (exact duplicates
  deduplicated) is reported with a ready online-DDL DROP — never executed.

### Fixed — archive tool: encode UTF-8 before gzip (mb567)

- First real-world run of archive_channel_log.pl on the April selection hit
  "Wide character in IO::Compress::Gzip::write": DBI returns character
  strings and the export pushed them raw into the gzip layer. Every value
  is now encoded to UTF-8 bytes before writing (same wire discipline as
  mb359 for IRC output), proven by a decode/roundtrip test. The
  export-before-delete design did its job during the incident: the run
  stopped in the export phase and nothing was deleted.

### Added — tools/archive_channel_log.pl (mb566)

- Third tool of the CHANNEL_LOG family (measure = query plans, analyze =
  inventory, archive = relief). Investigation mode (--analyze-month) breaks
  a month down by day/event_type/channel/nick in aggregates only. Selection
  filters (--before/--month/--events/--channel, AND-combined) drive a
  DRY-RUN BY DEFAULT; --execute first exports the selected rows to a
  gzip TSV (columns discovered dynamically), verifies exported == selected
  (mismatch aborts with nothing deleted and the archive kept), then deletes
  in bounded batches (--batch 1000..500000, pause between batches) — never
  one monolithic DELETE. --execute without any filter is refused; skipping
  the archive requires an explicit --no-archive. Password never printed,
  message content never displayed. Guard test 757 pins every discipline.

### Added — tools/analyze_channel_log.pl (mb565)

- New read-only ops tool: connects with the bot's own conf ([mysql]
  MAIN_PROG_*, same DSN discipline and driver fallback as
  measure_channel_log.pl) and reports CHANNEL_LOG rows per year (share of
  total, year-over-year delta), last-N-months detail, recent vs lifetime
  daily rate, event_type/channel/nick breakdowns (aggregates only, no
  message content, no password ever printed), physical health (engine,
  sizes, fragmentation, auto_increment headroom with capacity warning),
  present indexes plus verdicts on the three recommended ones (mb558 x2 +
  A4) with ready-to-copy online DDL — never executed by the tool — and a
  whole-database overview (server version, total size, top tables,
  fragmentation flags, collation mix warning). Options: --conf --top
  --months --json --quiet. Guard test 756 pins the read-only and privacy
  disciplines.

### Added — per-channel language chansets (mb563)

- New data-only migration seeds LangFR/LangES chansets. Helpers::channel_lang
  resolves a channel's language: +LangFR forces French, +LangES Spanish (FR
  wins if both), no flag or PM falls back to the global main.LANG (default
  en) — an unmigrated database behaves exactly as before. First consumer:
  the 8ball command; the helper is ready for any other localized command.

### Added — ban/unban script actions + gatekeeper v2 (mb564)

- Scripts may emit ban/unban actions: MODE +b/-b on their ORIGINATING
  channel only, mandatory full nick!user@host mask (wildcards per segment,
  90 bytes max, strict charset), no target field, STATUSMSG-canonicalized
  channel. No other mode change is available to scripts. Applying requires
  ACTION_MODE=apply + ALLOW_IRC=yes + ALLOW_BAN=yes (default no,
  hot-reloadable, fingerprinted). For `ban`, fail-closed self-protection
  is consistent with kick: a literal nick segment equal to the bot's nick is
  refused, an unverifiable identity is refused; a wildcard segment passes
  (undecidable by nick — ALLOW_BAN is the explicit operator gate). `unban`
  remains available as a repair path.
- gatekeeper.pl v2: opt-in ban=yes route config closes the door BEFORE the
  kick (ban nick!*@* then kick); default stays kick-only — zero regression.
  Action-type contracts, plugin known-keys, partyline help, sample.conf,
  README and cookbook updated.

### Fixed — 8ball FR/ES answers were double-encoded (mb562)

- The French and Spanish 8ball answer pools were stored with double-encoded
  UTF-8 (every accent shipped broken on IRC as soon as main.LANG=fr|es).
  Re-encoded once; a new file-wide regression guard (753) now forbids any
  mojibake sequence in every shipped module, so this class of corruption
  cannot silently return.

### Changed — horoscope rework (mb561)

- The horoscope grows up. If the target matches a registered user whose
  USER.birthday is set through the birthday command (canonical DB formats
  MM-DD or YYYY-MM-DD, with legacy dd/mm support), the reading opens with
  their zodiac sign (glyph, name, element)
  and adds an element-tinted opening line plus a "signe complice" of the
  day; without a birthday the same full horoscope is served, simply without
  any sign — never refused, never guessed. New unit-tested
  _horoscope_zodiac_sign covers all 25 boundary dates including 29/02.
- All pools rewritten fully generic: no people, no channels, no project
  files, no internal tooling references. New sections (social climate,
  project climate) join the existing advice/warning/number/colour/luck.
  The mb444 deterministic local-LCG contract is untouched (same seed:
  nick + date), so one nick still gets one stable reading per day.

### Fixed — regression guards caught up with mb559 (mb560)

- Two static guards were stricter than the contracts they encode and failed
  on the legitimate mb559 async worker. The DSN guard now checks "every
  DBI->connect site is timeout-bounded" instead of hard-coding two sites
  (the worker's isolated connection is bounded too, and now counted); the
  duplicate-sub guard now scopes detection by package, accepting the
  Mediabot::Achievements::Worker post-fork overrides while still failing on
  a real duplicate inside one package. Test-only round: no runtime change.

### Fixed — truthful achievement worker outcomes (mb560)

- Successful asynchronous achievement workers now retain the bounded
  `result="ok"` label. The original mb559 whitelist accidentally rewrote that
  valid value to `failed`, which made Grafana's 24-hour worker-failure panel
  count healthy completions. Regression coverage now locks both successful
  and timeout outcome labels.

### Fixed — isolated asynchronous achievement workers (mb559)

- Achievement CHANNEL_LOG aggregations now run in a forked child with a fresh,
  child-only MariaDB connection. The parent event loop only starts one worker,
  reads a bounded JSON result through IO::Async, and applies unlocks after a
  validated success. A 75-second hard timeout, TERM/KILL escalation, bounded
  retries and shutdown cleanup prevent stuck or orphaned work. The inherited
  parent DBI socket is marked InactiveDestroy in the child and is never reused.
- Queue entries remain pending until success; failures rotate with backoff and
  are dropped only after three attempts. Prometheus exposes pending/in-flight
  gauges, worker results, timeouts and bounded-drop reasons. The scheduler runs
  the non-blocking launcher every second, so it can drain promptly without ever
  executing achievement SQL itself.

### Fixed — achievements checks off the PRIVMSG path (mb558)

- Root cause of the 48s "calc" incident (Undernet, 2026-07-23, caught by
  the mb548/550 tracers): the three CHANNEL_LOG aggregations behind the
  message-count, hour-band and polyphony achievements ran synchronously
  inside the PRIVMSG path — the first unthrottled passage on a large
  history table cost tens of seconds. The hot path now only enqueues
  (queue_check: case-insensitive dedup, original casing preserved, bounded
  at 200). MB559 completes this queue foundation with an isolated async
  worker; the Scheduler only launches work and never executes the historical
  scans in the event-loop process. Unlock semantics, thresholds and existing
  throttles remain unchanged, while delivery delay is now observable through
  queue and worker metrics rather than promised to be only a few seconds.
- Each aggregation is now individually timed: slow ones log
  "SLOW ACHIEVEMENT: <check> for <nick>/<chan> took X.XXs" (level 3) and
  every duration feeds mediabot_achievement_check_seconds{check} (fixed
  cardinality); p95-by-check panel added to the overview dashboard.

### Fixed — scheduler metrics startup wiring (mb557)

- The scheduler is now attached to Metrics only after the Scheduler object is
  constructed. The earlier pre-construction call was a silent no-op, so slow
  scheduler logs worked but the new histogram remained empty at runtime.
  The regression contract now verifies ordering, rejects the dead early call,
  and exercises Scheduler::set_metrics directly.

### Added — scheduler tick timing (mb556)

- The named scheduler tasks get the same timing discipline as PRIVMSG, the
  event loop and the partyline — the tracing quadriptych is complete. Both
  execution modes (periodic and calendar) run their callback through one
  shared timed helper: every duration feeds the new
  mediabot_scheduler_tick_seconds{task} histogram (bounded cardinality:
  internal task registry only), any task above one second logs
  "SLOW SCHEDULER: task 'name' took X.XXs" at level 3, and error semantics
  are preserved (a dying callback still logs at level 1, its duration still
  observed). Best-effort metrics via Scheduler::set_metrics (mb550
  pattern); a p95-by-task panel joins the overview dashboard.

### Fixed — kick action scope and wire safety (mb555)

- Kick actions now canonicalize STATUSMSG-decorated channel contexts, reject
  malformed channel targets, enforce the IRC first-character nickname rule,
  bound reasons to 120 UTF-8 bytes, and encode Unicode reasons before the IRC
  write path. Self-kick protection is fail-closed when bot identity cannot be
  checked, and gatekeeper logs a truthful kick request rather than claiming
  that a rejected or failed kick already happened.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Kick action** (mb554). Scripts may emit
  {"type": "kick", "nick": "...", "reason": "..."} to eject a nick from
  their ORIGINATING channel. Same fail-closed shape as the topic action:
  no target field accepted, channel context required, nick validated
  against the IRC charset (max 30), reason bounded to 120 with an explicit
  default, and three gates to apply — ACTION_MODE=apply, ALLOW_IRC=yes and
  the dedicated ALLOW_KICK=yes (default no, hot-reloadable, distinct
  refusal errors). The bridge refuses to kick the bot itself and fails
  closed if its current IRC identity cannot be verified at apply time.
- **gatekeeper.pl**, the canonical join-time use: case-insensitive
  substring matching on the joining nick (no user-supplied regex by
  design), total silence on normal joins, an unarmed configuration that
  never kicks. Fifteen examples now ship; cookbook count and citations
  updated under the mb538 guards.

### Fixed — observability truth and non-blocking status (mb553)

- Histogram observations and bucket bounds now accept finite scientific
  notation produced legitimately by Time::HiRes, so very fast runs are no
  longer dropped silently. `.status` reads the DB handle state maintained by
  the canonical five-second health tick instead of performing a synchronous
  ping/reconnect from the partyline. `data.network` is enforced as a reserved
  read-only field, absent without current LUSERS data, and failed LUSERS sends
  no longer advance the refresh throttle or prolong stale snapshots.

### Added — network envelope, status health, partyline tracer (mb552)

- **data.network in the script envelope**: a read-only snapshot (users,
  users_max, channels, servers, operators, age_seconds) built FRESH at
  every payload construction — including deferred timer runs, which see the
  network as it is NOW while their data.config stays the arming-time
  snapshot. Whitelisted fields only, per-field garbage rejection, absent
  entirely until LUSERS data exists; fractional epochs accepted.
- **.status infrastructure lines**: cached DB up/DOWN from the canonical
  five-second health tick (no synchronous partyline probe) and the last
  event-loop stall (or "no stall detected").
- **SLOW PARTYLINE tracer**: the partyline line dispatcher gets the same
  end-to-end timing discipline as the PRIVMSG wrapper — any command above
  one second logs its name and duration at level 3.

### Added — latency histograms (mb551)

- **Histogram metric type** in Mediabot::Metrics: declare(..., 'histogram',
  help, buckets => [...]) with sorted/deduplicated/validated bounds
  (latency defaults when omitted), observe(name, value, labels), and full
  Prometheus exposition (cumulative _bucket lines with le="+Inf", _sum,
  _count, per label set). Backward compatible with the legacy positional
  label-list argument.
- **Two latencies become distributions**: mediabot_privmsg_processing_seconds
  (fed by the PRIVMSG wrapper on every message — the SLOW threshold log is
  unchanged) and mediabot_scriptbridge_run_seconds{origin} (fed from the
  run duration now measured with sub-second precision by ScriptRunner and
  exposed as result->{duration_s}).
- **Dashboards**: p50/p95 PRIVMSG panel on the overview, p95-by-origin panel
  on the scriptbridge dashboard; the dashboard truth contracts learned to
  resolve histogram _bucket/_sum/_count suffixes (trying the full name
  first, since real series can legitimately end in _count).

### Added — DB health metrics and event-loop stall detector (mb550)

- **DB health as Prometheus series**: mediabot_db_up (gauge),
  mediabot_db_reconnects_total{result}, mediabot_db_slow_pings_total —
  emitted from the already-timed ensure_connected path (best-effort
  injection via DB::set_metrics; behavior unchanged without Metrics, and
  a failed reconnect reports db_up=0, consistent with the mb549
  stale-handle fix).
- **Event-loop stall detector**: the 5s periodic tick measures its own
  lateness; any drift beyond 2s logs "event loop stalled ~X.Xs" at level 1,
  increments mediabot_loop_stalls_total and keeps the last stall for
  operator views. Catches synchronous freezes (SQL, DNS, disk) that never
  touch the PRIVMSG path.
- **Overview dashboard**: new Infrastructure row (DB up, reconnects, slow
  pings, loop stalls — compact stats plus two rate panels).

### Fixed/Added — first-command lag diagnosis and hardening (mb548, corrected by mb549)

- **Bounded DB network waits**: both DSN construction sites now set
  mariadb_connect_timeout/read_timeout/write_timeout (mysql.CONNECT_TIMEOUT/
  READ_TIMEOUT/WRITE_TIMEOUT, defaults 5/30/30, bounded). A silently dropped
  idle connection can no longer stall the first command indefinitely.
- **Timed reconnect path**: ensure_connected logs slow pings (level 3, with
  duration) and every reconnect's duration and accurate outcome (level 1),
  clears a dead stale handle before retrying, and never reports success or
  returns the old handle when reconnect fails.
- **Single periodic DB health check**: the existing A4 check on the five-second
  tick remains the canonical keepalive and legacy-dbh synchronization point;
  the diagnostic round does not add a redundant second ping.
- **SLOW PRIVMSG tracer**: end-to-end timing wrapper around the PRIVMSG
  handler; any processing above one second logs its duration and origin at
  level 3 while preserving the caller's scalar/list/void context.

### Fixed — topic action wire safety (mb547)

- Topic actions now canonicalize a STATUSMSG-decorated context to the
  underlying channel, reject malformed context targets before sending, and
  encode Unicode topic text to UTF-8 bytes just like reply/notice actions.
  This prevents invalid TOPIC destinations and wide-character failures in the
  IO::Async write path.

### Changed — plugin bridge examples (mb546)

- **topicreminder.pl learns mode=restore**. With
  `CONFIG_topic=remind_after=900;mode=restore`, the deferred run RE-SETS the
  original topic through the mb545 topic action instead of re-posting it as
  a reply — the canonical demonstration that per-route config can select
  between action types, and that the topic action's triple gate applies to
  deferred runs exactly as to immediate ones (a closed gate leaves the
  dedicated apply error visible in `.scriptdryrun last`, and nothing is
  sent). Default behavior (mode absent or invalid) is unchanged: remind.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Topic action** (mb545). Scripts may emit
  `{"type": "topic", "text": "..."}` to change the topic of their
  ORIGINATING channel. Deliberately fail-closed: no `target` field is
  accepted (the channel always comes from the run context, so no
  cross-channel variant exists by construction), a channel context is
  required, the text is capped at 300 characters, and applying it needs
  three gates — `ACTION_MODE=apply`, `ALLOW_IRC=yes` and the dedicated
  `ALLOW_TOPIC=yes` (default no, hot-reloadable, each refusal carrying its
  own distinct error). Dry-run plans the action like any other; the gate is
  visible in `.scriptdryrun status`/`last` and documented in the partyline
  config reference, sample conf, README and cookbook.

### Added — LUSERS visibility (mb544)

- The LUSERS details are now first-class debug material: every numeric that
  yields values logs one level-3 line with its key=value pairs (and the
  periodic/manual refresh requests log at level 3 too), the parsed values
  feed a core cache available even without the Metrics system, and a new
  partyline command `.lusers` shows the network snapshot (users/max/
  channels/servers/operators + age); `.lusers refresh` requests fresh
  numerics immediately and resynchronizes the periodic throttle.

### Added — network stats and overview dashboard (mb543)

- **LUSERS network gauges**: the 251/252/254/265/266 numerics now feed five
  gauges (mediabot_network_users, _users_max, _channels, _servers,
  _operators), parsed defensively in the core (unit-tested) with thin
  eval-guarded handlers. A throttled periodic LUSERS refresh keeps them
  current after the connection burst (main.LUSERS_REFRESH, default 300s,
  bounded 60-3600, 0 disables).
- **Network overview dashboard**
  (contrib/grafana/grafana_mediabot_overview_v1.json), matching the 3.3
  social-preview look: a compact 3-unit-high top stats row (bots up, IRC
  connected, network users/channels, joined channels, 24h messages), network
  graphs, per-channel activity, a top-commands donut, per-target drilldown
  via bot/channel template variables, and clickable Grafana/Prometheus
  logos linking to their sites. Guarded by truth tests (every referenced
  series exists, stats-row compactness asserted).

### Fixed — plugin bridge observability and examples (mb543)

- Prometheus event outcomes now account for incomplete contexts and missing
  runners under `other`; the pending-timer gauge is initialized at zero and
  updated as soon as an expired timer releases its slot, even when the deferred
  run is skipped or fails. The timer metric help now lists only emitted
  outcomes. The Grafana lifecycle panel no longer mixes per-second counter
  rates with an absolute gauge on one axis.
- `topicreminder.pl` now adds a stable digest suffix to its readable timer
  names, preventing sanitized or truncated channel names from sharing a timer
  slot while keeping the 64-character protocol bound.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Combined event+timer+config reference** (mb542).
  `examples/topicreminder.pl` re-posts the channel topic after a configurable
  delay (`CONFIG_topic=remind_after=…`, bounded 1-3600, default 300):
  a channel event arms a configured timer whose deferred run rebuilds the
  topic and author from the original envelope — the three arc features in a
  single reference file. It stays silent on the immediate run, arms nothing
  on a cleared topic, and honestly exposes the one-pending-timer-per-name
  semantic (a topic change while a reminder is pending keeps the original
  reminder). Fourteen examples now ship; the cookbook count and citation
  guards were updated accordingly.

### Added — contrib (mb541)

- **Grafana dashboard for the script bridge**
  (`contrib/grafana/grafana_mediabot_scriptbridge_v1.json`): runs by origin
  and result, 24h error ratio, channel-event outcomes with bursts absorbed by
  the anti-storm cooldown, timer lifecycle and the armed-timers gauge.
  Follows the folder conventions (schemaVersion 39, DS_PROMETHEUS variable,
  no hard-coded datasource) and is guarded by truth tests: every PromQL
  series must be declared by the plugin, every declared series must appear
  in a panel, and both READMEs must reference the file.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Prometheus metrics for the script bridge** (mb540). Four series under
  mediabot_scriptbridge_*: runs_total{origin,result} (command/event/timer x
  ok/error), events_total{event,outcome} (accepted/cooldown/self/unrouted/
  other, unknown event names aggregated under "invalid" to bound
  cardinality), timers_total{outcome} (armed/delivered/cancelled) and the
  pending_timers gauge. Strictly best-effort: declared and emitted only when
  the bot's Metrics system is present, no new configuration key, and the
  bridge never depends on observability to function (proven by a
  no-metrics regression test).

### Documentation — plugin bridge (mb538)

- **Script cookbook** (`plugins/scripts/COOKBOOK.md`): task-oriented recipes
  distilled from the shipped examples — minimal contract per language, strict
  input parsing, timer lifecycle, event fields by type, misroute silence,
  per-route configuration with mandatory defaults, and the survival rules.
  Guarded by doc-truth tests: every cited example must exist, every shipped
  example must be cited, the written-out count must match reality, and the
  cited technical invariants (event fields, timer-name charset, tighten-only
  configuration) are cross-checked against the actual sources.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Hot reload of the plugin configuration** (mb537, hardened by mb539).
  `.scriptdryrun reload` re-reads every plugin key (COMMANDS/ROUTES/SCRIPT,
  ACTION_MODE/ALLOW_IRC/APPLY_REQUIRE_SCOPE, EVENTS/EVENT_COOLDOWN,
  CONFIG_<route>) from the in-memory configuration — use it after
  `.reloadconf`/`.rehash`, which reload the file but never touch plugins —
  and lists what changed. Event listeners are resubscribed when the event
  routes change; counters, cooldown windows and armed timers are deliberately
  kept, and an armed timer always fires with the config snapshot it was armed
  with. The key reads are factored into a single shared helper, so any future
  key is hot-reloadable by construction. The fallback SCRIPT path keeps the
  same single-scalar normalization on register and hot reload, including when
  Config::Simple returns an ARRAY value.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Partyline visibility for event cooldown windows** (mb536).
  `.scriptdryrun events` shows the event routes, counters and the
  per-(event, channel) cooldown windows (cooling with remaining time, or
  ready), active windows first, capped at 20 lines with a summary.
  `.scriptdryrun clearevents` resets the cooldown windows only — routes,
  counters and timers are untouched and nothing is ever executed — so an
  operator can unblock a channel after a test or a netsplit instead of
  waiting the window out.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Kick event routing** (mb535). The channel-event whitelist gains `kick`:
  the envelope carries the operator (`nick`), the victim (`kicked`) and the
  reason (`message`); events are suppressed whenever the bot is the kicker or
  the victim, and everything else (opt-in EVENTS route, per-channel cooldown,
  channel-scope guard, dry-run/apply gates) is inherited from mb529.
  `examples/kickwatch.pl` ships as the reference moderation-trace script.
  `nick` remains deliberately unsupported (no single channel, out of the
  scope model — see the mb534 handoff).

### Documentation — plugin bridge handoff (mb534)

- Documented that CONFIG_<route> only applies to ROUTES/EVENTS entries: a
  command served by the SCRIPT fallback has no route name, so its CONFIG_ key
  is ignored (README + sample configuration).
- The Timer actions section now points to both reference implementations
  (remind.pl in Perl, countdown.py in Python).

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Multi-language feature examples** (mb533). The arc's reference examples
  were all Perl; the language x feature matrix is now covered:
  `examples/countdown.py` (Python, routed `pcountdown`) demonstrates timer
  actions plus per-route configuration (`CONFIG_pcountdown=max_seconds=…`,
  tighten-only), and `examples/partwatch.tcl` (Tcl, `EVENTS=part=…`)
  demonstrates channel-event routes and the event-specific `message` field
  (part reason), staying silent on IRC when misrouted. Twelve example scripts ship,
  and the documented sample routes remain covered by the doc-truth guard.

### Fixed — plugin bridge consolidation (mb532)

- The `.scriptdryrun config` partyline reference now documents every key the
  plugin reads: the EVENTS / EVENT_COOLDOWN (mb529) and CONFIG_<route>
  (mb531) blocks were missing since their introduction. A generic test
  contract now cross-checks the reference against the keys actually read by
  the plugin, so a future key cannot be forgotten again.
- `examples/remind.pl` now honors the documented `CONFIG_premind=max_delay=…`
  route configuration (the protocol bounds always win as hard limits; the
  usage reply announces the effective bound).
- `.scriptdryrun status|last` now shows the origin of the last run
  (`command`, `event:<type>` or `timer:<name>`), since mb525/mb529 introduced
  three kinds of runs that were previously indistinguishable.

### Added — plugin bridge (Perl/Python/Tcl scripts)

- **Per-route configuration in the script envelope** (mb531). Every route —
  command or event — can carry its own configuration through one
  CONFIG_<route> key ("key=value; key2=value2", ';' separated so values may
  contain commas). Keys are [A-Za-z0-9_.-] (max 64), values are capped at
  512 chars (oversized pairs are rejected with a log line, never silently
  truncated) and at most 20 keys per route are kept. The validated map is
  injected into the JSON envelope as data.config only when non-empty, and it
  travels with deferred timer runs. data.config is the only structured
  envelope field (one level deep, scalar values); the flat-envelope contract
  of every other field is unchanged. The shipped greet.pl example reads
  config.welcome, and `.scriptdryrun status` lists configured routes.

- **Shipped event reference examples** (mb530). `examples/greet.pl` (join)
  and `examples/topicwatch.pl` (topic) — the two scripts the mb529 sample
  configuration was already referencing — now actually ship. Both stay
  silent on IRC when routed to an unexpected event, and a new test guard
  verifies that every example route documented in the sample configuration
  exists on disk.

- **Channel-event routing** (mb529). The bridge can now route `join`, `part`
  and `topic` channel events to scripts via the new opt-in `EVENTS` key
  (`EVENTS=join=examples/greet.pl, ...`), one script per event and no
  `SCRIPT` fallback. The core emits `channel_<event>_observed` on the
  EventBus from the JOIN/PART/TOPIC handlers (fail-safe, no-op without
  listeners). Event output passes through the same ACTION_MODE / ALLOW_IRC /
  channel-scope guards as command output, and event scripts may arm timers.
  Guardrails: the bot's own events never trigger scripts, and a per-event,
  per-channel cooldown (`EVENT_COOLDOWN`, default 10s, bounded 1-3600)
  counts and ignores join/part bursts (netsplits) instead of forking on each.
  `.scriptdryrun status` exposes the event map, cooldown and counters.

- **Shipped timer reference example** (mb528). `examples/remind.pl`, routed as
  `premind` in the sample configuration, demonstrates the full timer
  lifecycle: validation and confirmation on the command, one pending reminder
  per nick (protocol-safe timer names derived from the nick), delivery on the
  deferred `timer` event with the message rebuilt from the original args, and
  no timer chaining. Documented in the plugin README and sample config.

- **Partyline visibility for script timers** (mb527). `.scriptdryrun timers`
  lists armed timers (name, remaining/total delay, origin
  channel/nick/command, script) plus the runner's pending-slot cap;
  `.scriptdryrun canceltimers` cancels every armed timer and frees its
  pending slot. Cancellation never creates or executes anything.

- **Timer actions are now applied** (mb525). In `ACTION_MODE=apply`, a script
  returning `{ "type": "timer", "name": "...", "delay": N }` re-runs the same
  script after N seconds (1–3600) with the event `timer`; deferred
  reply/notice output passes through the same `ALLOW_IRC` and channel-scope
  guards as direct output. Guardrails: a timer-invoked run can never schedule
  further timers, duplicate pending names are rejected, at most 4 timers may
  be pending at once (runner cap, bounded at 20), and pending timers are
  cancelled when the plugin is unloaded or replaced.

### Fixed

- Script actions can no longer target a different channel than the one the
  command came from (mb524, cross-channel spam/harassment vector).
- Test-suite landmine: three release-contract tests installed dependency
  fallback stubs through named `sub` declarations, which are compiled
  unconditionally and silently overwrote the real
  `IO::Async::Timer::Countdown` methods for every later test in the shared
  harness process (mb525). Fallbacks are now runtime glob assignments.
- Script channel scoping now also recognizes IRC `STATUSMSG` targets such as
  `@#channel` and `%#channel`; these prefixes can no longer bypass the
  cross-channel guard (mb526).
- The mb525 timer test now creates its script fixture in a temporary directory
  instead of relying on `t/tmp_mb*_scripts`, which is intentionally protected
  as generated local state by the commit workflow (mb526).

---

## [3.3] — 2026-07-12

> Released after validation on the development instance and a complete fresh
> Debian 13 installation. Nothing below changes the database schema unless a
> migration is explicitly listed under "Migrations".

### Added — everyday user features

- **`!tell <nick> <message>`** — leave a message that is delivered when the
  recipient next joins or speaks on the channel.
- **Command suggestions** — unknown public commands can offer a guarded
  “Did you mean?” suggestion, with a per-channel `DidYouMean` opt-out.
- **Shared factoids** — `!learn`, `!whatis`, `!forget`, `!factoids`,
  `!factoid`, and the quiet `?keyword` shortcut provide persistent
  channel-scoped knowledge with authorship, hit counts and top/detail views.
- **`!convert`** — offline unit conversion for length, mass, temperature,
  volume, speed and decimal/binary data units.
- **`!stats` achievements** — user statistics can include the number of
  unlocked channel achievements when available.

### Added — channel engagement

- **`!onthisday` / `!otd`** — resurface what happened on the channel on this
  calendar day in past years (per-year stats, most active nick, a
  representative message). Gated by the `OnThisDay` chanset.
- **`!onthisday [MM-DD]`** — target a specific calendar date instead of today
  (e.g. `!onthisday 12-25`). Fully parameterised SQL.
- **Daily "on this day" digest** — opt-in automatic recap posted once a day to
  channels with the `+OnThisDayDigest` chanset, at the hour configured by
  `ONTHISDAY_DIGEST_HOUR` (default 12, set `-1` to disable).
- **`!topquote` / `!halloffame`** — channel hall of fame: the most-recalled
  quotes, ranked by a new `hits` counter that increments whenever a quote is
  shown by id or at random.
- **`!milestone` / `!milestones`** — channel milestones: total messages logged,
  the last round milestone passed, the next one with progress and an ETA based
  on the recent daily rate, plus the channel's logging age.

### Improved

- **`!seen`** — the stored last message is now sanitised for display (IRC
  colour/formatting/control codes stripped, length bounded) and enriched with a
  recent-activity hint (`[N msg in last 24h]`).
- **`!mood`** — beyond sentiment and energy, it now shows a "pulse" line: the
  top talkers of the last 60 minutes and today's busiest hour.
- **Help system** — dispatch/help consistency guard, cleaned-up categories, a
  compact non-truncated welcome screen, working `help <category>`, and detailed
  listings for small categories.
- **URL handling** — richer link previews with details for Apple Music
  (JSON-LD), X/Twitter (tweet text, likes, retweets), Facebook and Instagram;
  sub-second fast paths that avoid launching a browser where possible.
- **`!recap ai`** — the AI summary is now capped in the number of emitted lines
  to prevent flooding, with a truncation notice beyond the cap.

### Fixed
- Release packaging preserves the historical `mediabot_v3-X.Y` archive naming and the canonical `/home/wws/downloads/mediabot` publication path.

- URL compact counter rendered `1000k` instead of `1M` at the 999,999 boundary.
- Facebook/URL previews: hex HTML entities (`&#x…;`) were not decoded, leaking
  raw encoded text; now handled for every URL handler.
- Chromium fallback crashed with SIGTRAP on some hosts; fixed with a unique
  throwaway profile directory and crash-reporter flags.
- Facebook apostrophes truncated link titles (single-quote capture); fixed with
  paired-quote extraction.
- `!milestone` lacked a per-nick cooldown despite scanning the channel log;
  aligned with `!mood` / `!onthisday`.
- `!topquote` / `!halloffame` were mis-categorised in the help index; now grouped
  with the other quote commands.
- `!mood` had no `$dbh` guard and no cooldown; both added.
- Fresh database installation could fail while creating the application user:
  a malformed `sed` expression broke SQL literal escaping even for the generated
  alphanumeric password. SQL quoting is now dependency-free, checked explicitly,
  and verification rollback uses `DROP USER IF EXISTS` with validated literals.

### Migrations

The authoritative complete order for existing databases is maintained in
`install/migrations/README.md`. Do not infer an upgrade plan from this summary
alone; generate and review it against the real instance configuration.

Recent July release migrations, all idempotent and non-destructive:

- `20260706_channel_log_channel_ts.sql` — composite channel/time log index.
- `20260707_channel_report_chanset.sql` — per-channel report gate.
- `20260707_didyoumean_chanset.sql` — command-suggestion gate.
- `20260707_factoid.sql` — persistent shared factoids.
- `20260707_factoids_chanset.sql` — per-channel factoid gate.
- `20260708_onthisday_chanset.sql` — `OnThisDay` chanset.
- `20260708_onthisday_digest_chanset.sql` — `OnThisDayDigest` chanset (opt-in).
- `20260710_quotes_hits.sql` — `QUOTES.hits` recall counter + composite index.

### Hardening / internal

- Boot-time integrity check turns mid-traffic method-resolution failures into a
  clean startup exit.
- bcrypt lazy migration on successful login (no schema change).
- Fresh-install schema and upgrade migrations now carry the same release
  indexes, including `idx_quotes_channel_hits`.
- `check_schema_drift.pl --indexes` compares required reference indexes and
  can generate non-destructive `ADD INDEX` statements for missing indexes.
- `configure` now runs drift checks fail-closed with column types and required
  indexes on the initial check, generated review plan and post-migration check.
- Extensive test suite growth; the offline suite runs green end to end.
- Tag-based public release builder creates deterministic `tar.gz` and `tar.xz`
  archives, includes the tracked `contrib/` and `plugins/` trees, excludes
  local/runtime-only material, and publishes SHA-256 and SHA-512 checksum files.

---

## [3.1] — stable (previous line)

Baseline stable release preceding the 3.2dev development line. See the git
history for the detailed 3.1 series changes.

- R2: give the six-child native AI size fixture a 30-second request budget
  instead of five (worker budget 33 instead of eight); preserve all size and
  Unicode assertions and report raw worker failures. Production budgets unchanged.
