# MariaDB connection review • MB1690

On 2026-12-14 we compared the [MB1682 baseline](https://github.com/teuk/mediabot_v3/blob/81c15cb57ef80a51e7daafb39bd8730a466a1847/docs/MARIADB_CONNECTION_REVIEW.md) with [MB1689](https://github.com/teuk/mediabot_v3/commit/9bebefcd27d05fd5d24bcacf3cd4658f2e8a6588). Both counts use the same 61 files. This source review establishes possible failure paths. It does not establish that a production outage or data loss occurred.

## Next change • MB1691

Prioritize [radioCachePrune_ctx](../Mediabot/AdminCommands.pm#L2293) and [radioCache_ctx](../Mediabot/AdminCommands.pm#L2378). Both take the bot's stored handle and finish the scan without checking the statement error. A driver can stop returning rows after a partial read. The report can then give incomplete totals, and `radiocacheprune confirm` can proceed to DELETE using only the rows seen so far.

The [catalogue insertion guard](../Mediabot/Radio/Request.pm#L1044) already checks whether duplicate detection completed. The administrative scan needs its own guard.

- Resolve the current handle once per command. Use it for the complete scan and any confirmed deletes.
- Capture fetch errors before finish can clear them. If connection, prepare, execute or fetch fails, report the failure privately. Discard partial results and issue no DELETE or success log.
- Cover a failure before the first row and after a missing file, with both false returns and exceptions. Include a successful empty scan, a dry run and a confirmed run. Keep Master access, the confirmation requirement and the database schema unchanged.
- Distinguish a failed delete from a confirmed count. Never replay a delete with an uncertain outcome.

## Follow-up order

| Priority | Source | Decision to preserve |
| --- | --- | --- |
| 1 | [Radio administration](../Mediabot/AdminCommands.pm#L2293) | Complete the read before making a destructive decision. |
| 2 | [Playback cache](../Mediabot/Radio/Request.pm#L187) | A database error and a cache miss both return undef. Only a confirmed miss should reach the [download decision](../Mediabot/Radio/Request.pm#L286). Keep YouTube ID precedence and title fallback. |
| 3 | [MetaKnowledge](../Mediabot/AI/MetaKnowledge.pm#L89) and [DCC user lookup](../Mediabot/Mediabot.pm#L4222) | Check the current connection for each request and distinguish a failed fetch from a missing row. Preserve denial when the required information cannot be verified. |
| 4 | [Observatory](../Mediabot/Diagnostics/Commands.pm#L143) and [Fortnite](../Mediabot/External/Fortnite.pm#L15) | Distinguish unavailable activity counts from zero and a failed account lookup from an absent ID. |
| 5 | Startup and lifecycle | Review registration separately from live lookups in AppleMusicFallback, MixCloud and Reddit. Keep status probes passive and worker connections isolated. |

## Inventory

The count fell from **142 lines in 42 files to 120 lines in 35 files**. Nine files account for the reduction of 22 lines. The IRC output policy still matches because its standalone fallback accepts a handle when there is no connection owner. RandomQuote's two remaining matches protect inherited handles in the child.

Count each line once if it matches `\{dbh\}|->dbh\b` and its first non-whitespace character is not `#`. The table lists current counts for all 60 modules and the entry point. Module paths omit `Mediabot/` and `.pm`. This method misses other spellings and files outside the baseline. A match can be a constructor argument, an accessor or cleanup code. It does not count defects.

| Area | MB1682 | MB1689 | Files and current counts |
| --- | ---: | ---: | --- |
| Catalogue and radio administration | 5 | 3 | `AdminCommands` (2), `Radio/Request` (1) |
| Games and user commands | 18 | 0 | `Games/Duel` (0), `Games/QuoteGame` (0), `Games/Trivia` (0), `Users/Birthdays` (0), `Users/Horoscope` (0), `Users/Levels` (0), `Users/Profiles` (0), `Users/Seen` (0) |
| IRC output and scheduled quotes | 5 | 3 | `IRC/OutputPolicy` (1), `IRC/Sender` (0), `RandomQuote/Runtime` (2) |
| Integrations | 32 | 32 | `AI/MetaActivation` (0), `AI/MetaKnowledge` (3), `Conversation/Profiles` (1), `Diagnostics/Channel` (1), `Diagnostics/Commands` (1), `External/AppleMusicFallback` (4), `External/Claude` (0), `External/Fortnite` (2), `External/ISS` (2), `External/MixCloud` (4), `External/OpenLibrary` (2), `External/OpenMeteo` (2), `External/Reddit` (4), `External/SearchCommand` (4), `External/TikTok` (2) |
| RSS, plugins and social history | 23 | 23 | `Plugin/FactoidServiceV3` (1), `Plugin/FactoidWriteServiceV3` (1), `Plugin/QuoteServiceV3` (1), `Plugin/QuoteWriteServiceV3` (1), `RSS/Commands` (0), `RSS/Repository` (15), `RSS/Runtime` (2), `SocialHistory` (2) |
| Connection ownership, users and process lifecycle | 59 | 59 | `Achievements` (2), `Auth` (2), `Channel` (3), `ChannelBan` (11), `ChannelCommands` (0), `CommandAsync` (4), `CommunityState` (0), `DB` (12), `DBCommands` (0), `Hailo` (0), `Helpers` (3), `Karma` (0), `LoginCommands` (0), `Mediabot` (13), `Partyline/Commands` (1), `Partyline/SessionAuth` (0), `PluginManager` (0), `Quotes` (0), `Stats/Activity` (0), `Stats/Affinity` (0), `Stats/History` (0), `Stats/Radar` (0), `User` (5), `UserCommands` (0), `mediabot.pl` (3) |

## Connection boundaries to preserve

- 24 of the 120 lines set `InactiveDestroy` in 13 files. Keep these separate from SQL. In [RandomQuote](../Mediabot/RandomQuote/Runtime.pm#L106), the child opens its own connection and the scheduler resolves the current handle.
- The four plugin service matches are constructor arguments. The 15 RSS repository matches include the handle accessor. Keep each transaction on one connection through commit or rollback.
- [ChannelBan](../Mediabot/ChannelBan.pm#L68) refreshes its stored handle before operations. Review each caller before changing the 11 matching lines. Preserve the connection between an insert and its generated ID.
- [DB.pm](../Mediabot/DB.pm) updates the bot and auth handles after reconnecting. [Helpers::current_dbh](../Mediabot/Helpers.pm#L1014) respects an unavailable owner and supports callers without one. Avoid reconnecting on fresh cache hits or passive Partyline status requests.
