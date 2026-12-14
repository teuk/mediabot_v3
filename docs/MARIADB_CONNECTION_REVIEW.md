# MariaDB connection review • MB1682

Reviewed on 2026-12-14 at [81c15cb5](https://github.com/teuk/mediabot_v3/commit/81c15cb57ef80a51e7daafb39bd8730a466a1847). This is a source review. No database outage was injected and no production incident is inferred.

## First decision

Start with the MP3 catalogue. In [Radio/Request.pm](../Mediabot/Radio/Request.pm#L884), a failed duplicate lookup and a successful lookup with no match can both return `undef`. The caller in [`_insert_mp3`](../Mediabot/Radio/Request.pm#L1066) can then attempt an INSERT. A failure on the YouTube ID lookup can also fall through to a path match. The existing request guard handles a failed write, but a successful write after an inconclusive lookup bypasses that guard.

### MB1683 acceptance criteria

- Resolve the current handle once for lookup and write. Keep the existing YouTube ID priority and path fallback on a confirmed miss.
- Distinguish a match, a confirmed miss and a read error. Cover false returns, thrown exceptions and a fetch error before statement cleanup.
- On a failed lookup, perform no write and queue no playback. Return the existing catalogue failure to both the request and directory import callers.
- Exercise the real duplicate lookup in addition to the mocked write outcomes in [case 1053](../t/cases/1053_mb734_radio_ack_catalogue.t). Preserve playback, preview formatting and the database schema.

## Remaining work in priority order

| Priority | Area | Expected outcome |
| --- | --- | --- |
| 1 | Radio catalogue | Make the lookup decision reliable before any write. |
| 2 | Trivia and Duel | Check the current connection before score updates, resets and karma writes. Preserve the distinction between a round point and a confirmed save. Never replay an uncertain increment. See [scenario 1383](../t/scenarios/mb1334_native/1383_mb1008_trivia_score_persistence.pl). |
| 3 | Birthdays, Seen and Horoscope | Start with birthday writes. Preserve the difference between unavailable data and an empty result. Reuse one handle across related history reads. See [case 1369](../t/cases/1369_mb994_birthday_read_errors.t). |
| 4 | IRC output and RandomQuote | Refresh rules only when their caches require a read. Retain the last confirmed rules on failure. Review the scheduler separately from its isolated child. |
| 5 | Remaining owners and integrations | Trace callers before changing stored handles. Separate startup registration, diagnostics, command reads and worker cleanup. |

## Inventory and limits

The initial path list came from the December 12 snapshot. All 60 candidate modules and `mediabot.pl` were reread at the commit above. The count includes one line per match of `\{dbh\}|->dbh\b` outside comment-only lines. Newly added files and alternative spellings may be absent. Paths below omit the `Mediabot/` prefix and `.pm` suffix for modules.

**142 matching lines in 42 files.** The other 19 candidates have no matching lines. The counts measure references, including 24 lines handling `InactiveDestroy` in 13 files. They do not measure outstanding defects.

| Area | Lines | Files and counts |
| --- | ---: | --- |
| Catalogue and radio administration | 5 | `AdminCommands` (2), `Radio/Request` (3) |
| Games and user commands | 18 | `Games/Duel` (1), `Games/QuoteGame` (1), `Games/Trivia` (6), `Users/Birthdays` (4), `Users/Horoscope` (1), `Users/Levels` (0), `Users/Profiles` (0), `Users/Seen` (5) |
| IRC output and scheduled quotes | 5 | `IRC/OutputPolicy` (1), `IRC/Sender` (1), `RandomQuote/Runtime` (3) |
| Integrations | 32 | `AI/MetaActivation` (0), `AI/MetaKnowledge` (3), `Conversation/Profiles` (1), `Diagnostics/Channel` (1), `Diagnostics/Commands` (1), `External/AppleMusicFallback` (4), `External/Claude` (0), `External/Fortnite` (2), `External/ISS` (2), `External/MixCloud` (4), `External/OpenLibrary` (2), `External/OpenMeteo` (2), `External/Reddit` (4), `External/SearchCommand` (4), `External/TikTok` (2) |
| RSS, plugins and social history | 23 | `Plugin/FactoidServiceV3` (1), `Plugin/FactoidWriteServiceV3` (1), `Plugin/QuoteServiceV3` (1), `Plugin/QuoteWriteServiceV3` (1), `RSS/Commands` (0), `RSS/Repository` (15), `RSS/Runtime` (2), `SocialHistory` (2) |
| Connection ownership, users and process lifecycle | 59 | `Achievements` (2), `Auth` (2), `Channel` (3), `ChannelBan` (11), `ChannelCommands` (0), `CommandAsync` (4), `CommunityState` (0), `DB` (12), `DBCommands` (0), `Hailo` (0), `Helpers` (3), `Karma` (0), `LoginCommands` (0), `Mediabot` (13), `Partyline/Commands` (1), `Partyline/SessionAuth` (0), `PluginManager` (0), `Quotes` (0), `Stats/Activity` (0), `Stats/Affinity` (0), `Stats/History` (0), `Stats/Radar` (0), `User` (5), `UserCommands` (0), `mediabot.pl` (3) |

## Connection boundaries to preserve

- [DB.pm](../Mediabot/DB.pm#L283) refreshes the bot and auth handles after a successful reconnect. A failed reconnect can leave older references in consumers. [Helpers::current_dbh](../Mediabot/Helpers.pm#L1014) respects the connection owner's failed result and supports isolated callers without an owner.
- Keep a transaction on its original handle through commit or rollback. The 15 RSS repository references include constructor injection and calls through the repository accessor. Reconnecting inside each statement would break this ownership model.
- Keep inherited-handle cleanup separate from child SQL. A child must use its isolated connection.
- Keep Partyline status passive. Avoid synchronous reconnects on every IRC message or on a cache hit.
