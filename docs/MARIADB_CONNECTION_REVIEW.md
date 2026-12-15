# MariaDB connection review • MB1717

## Current priorities • 2026-12-15

The [MB1709 baseline](https://github.com/teuk/mediabot_v3/commit/7d41a061fa3d5d8a6447b1e926062f0f4813b659) includes the Partyline removal, complete ban list and expiry reads, and manual IRC removal changes listed below. Target-host acceptance of the latest changes is still pending.

MB1710 addresses the read side of priority 4. [Auth](../Mediabot/Auth.pm) resolves the user and ordered hostmasks on one handle. A failed read or cleanup discards the result. A confirmed missing user and a user with no masks remain distinct. [Case 54](../t/cases/54_auth_resolve_user_db_safety.t) covers DBI failures and recovery, including a failure after the first mask. Already materialized candidates still bypass SQL.

MB1711 checks Auth autologin and logout writes before reporting database success. One affected row completes the write. A zero count triggers a single read on the same connection to confirm the flag and, for autologin, the presence of a login timestamp. Missing rows, uncertain counts and failed statement cleanup cannot start a local session. Local logout still removes the session even when the database reset is unconfirmed. [Case 64](../t/cases/64_auth_credentials_update_db_safety.t) covers these outcomes.

MB1712 covers both creation paths. IRC adduser calls Helpers::userAdd, which requires AutoCommit and owns its transaction. Both paths require exactly one row per insert. User::create also accepts a caller transaction and uses a private savepoint around the account and all masks. It reloads the account and role before returning. Only the caller can commit an outer transaction. The unique nickname key arbitrates concurrent inserts. Neither path retries writes after an uncertain commit.

[Case 70](../t/cases/70_user_object_db_safety.t) and the [admin fixture](../t/lib/MB933AdminFixture.pm) exercise SQLite failures. MariaDB concurrency and savepoint behavior still need target-host validation.

MB1713 closes the gap before IRC adduser starts a transaction. Helpers::getIdUser exposes an optional completion flag. Only a confirmed miss allows creation. An interrupted lookup or failed cleanup stops the command before any write, notification to the proposed user or success audit. [Case 58](../t/cases/58_getiduser_db_safety.t) covers the helper and the admin fixture covers command recovery.

MB1714 applies the completion flag to IRC addhost. The command requires AutoCommit and a complete duplicate lookup. The insert checks the account ID and nickname together. Only one affected row and successful cleanup allow a success notice. An uncertain write is never replayed. The duplicate check alone cannot guarantee uniqueness across concurrent writers.

MB1715 binds the 30-second IRC deluser confirmation to both account IDs. A failed or empty target lookup clears the pending request. If either account changes, a new warning is required. The final delete matches the target ID and nickname and must affect one row. Otherwise the command rolls back related deletions and leaves live account state intact. [Case 163](../t/cases/163_usercommands_add_del_ctx_args_defensive.t) includes the [account lifecycle scenarios](../t/lib/MB1274DeletedAccount.pl).

MB1716 scopes moduser autologin and fortniteid reads and writes to the resolved account ID and nickname. Both require AutoCommit and complete status reads. A zero count triggers one reread on the same connection. A confirmed concurrent change returns the existing-value notice without a success audit. [Case 75](../t/cases/75_moduser_db_safety.t) covers these outcomes. Global level changes are covered below.

MB1717 reads the operator, target and requested role together for moduser level. Missing, ambiguous or inconsistent roles stop the command. The update checks both account IDs, handles and prior role IDs. Only one affected row with successful cleanup allows a success notice and audit. The existing strict hierarchy and Partyline refresh remain in place. Case 75 simulates concurrent changes to either account. Target-host MariaDB acceptance remains pending.

The inventory below is historical and has not been recounted.

## Historical review • MB1698

Reviewed on 2026-12-14 at [MB1697](https://github.com/teuk/mediabot_v3/commit/2d19bd4ad61cc5d7b7e33ad539a7f84806753ce9). This source review follows the [MB1690 assessment](https://github.com/teuk/mediabot_v3/blob/2d6b4215b2d7a09a8c6fad2282c8fafd340b78ae/docs/MARIADB_CONNECTION_REVIEW.md). The findings describe code paths. No live database, IRC operation or simulated outage was used in this review.

## First priority • MB1699

Repair the Partyline `.unban` command for IDs and masks. The [dispatcher](../Mediabot/Partyline/Dispatcher.pm#L300) forwards both forms to [the same handler](../Mediabot/Partyline/Commands.pm#L3602). The bot installs [ChannelBan](../mediabot.pl#L2186), whose [mark_removed](../Mediabot/ChannelBan.pm#L550) requires both `id_channel` and `selector`.

| Input | Current call | Result with a working connection |
| --- | --- | --- |
| Numeric ID | Supplies `id_channel_ban` without `id_channel` or `selector` | Rejected for missing channel ID |
| Mask | Supplies `id_channel` and `mask` without `selector` | Rejected for missing selector |

Changing the argument names alone would leave the numeric path without a resolved mask for IRC. The handler also ignores exceptions from its send operation. Use the existing [IRC command](../Mediabot/ChannelCommands.pm#L2602) and [expiry handling](../Mediabot/Mediabot.pm#L4165) as references for a consistent result.

### Acceptance criteria

- Preserve authorization and channel scope. Resolve the active record in the specified channel, verify the caller's authority and use the stored mask for both input forms. Reject an incomplete lookup before changing anything.
- On a failed IRC send, leave the record active. If the send succeeds locally but the database update is uncertain, report the discrepancy without replaying the operation. A local send does not prove server acceptance.
- Use the resolved record ID as the selector and require one confirmed changed row for success. Report zero rows and unknown counts separately from success. Preserve unrelated records.
- Exercise both forms with the real ChannelBan method and a recording transport. Include a record in another channel, insufficient rights, missing data, interrupted fetch, send failure and an unconfirmed update. Keep [expiry retry coverage](../t/cases/1423_mb1050_ban_expiry_retry.t).

## Follow-up priorities

| Order | Area | Finding and next action |
| --- | --- | --- |
| 2 | [Active list](../Mediabot/ChannelBan.pm#L496) and [expiry](../Mediabot/ChannelBan.pm#L613) | Both loops can return partial results when the driver reports an error at the end of a fetch. Follow the [existing strict read](../Mediabot/ChannelBan.pm#L382) and capture the error before cleanup. Prepare or execute failures can look like empty lists. Distinguish an unavailable list from an empty one in [IRC](../Mediabot/ChannelCommands.pm#L2531) and [Partyline](../Mediabot/Partyline/Commands.pm#L3484). Discard incomplete expiry batches before processing. Preserve the 11-row display probe. |
| 3 | [Manual IRC removal](../Mediabot/ChannelCommands.pm#L2658) | Check the lookup result before statement cleanup. The success path checks the error message but ignores the affected count. Align it with the confirmed-row rule and reuse the Partyline work where possible. |
| 4 | [Auth reads](../Mediabot/Auth.pm#L629) and [updates](../Mediabot/Auth.pm#L203) | Separate interrupted reads from confirmed missing records. Check the final fetch status before returning a list. Confirm the persisted outcome before reporting success. An unchanged value can produce zero affected rows, so establish the driver's semantics before choosing a rule. |
| 5 | [User creation](../Mediabot/User.pm#L282) | A failed duplicate fetch can look like a free nickname. Later failure can leave an incomplete user if the caller uses autocommit. No direct production call was identified in the reviewed files. Establish caller and transaction ownership before changing this API. Check the generated ID and final read, and preserve caller-owned transactions. |

## Inventory

The same 60 modules and `mediabot.pl` now contain **102 matching lines in 30 files**, down from 120 in 35 files at MB1689 and 142 in 42 at MB1682. All 61 paths were read again at MB1697. Count each non-comment line that matches `\{dbh\}|->dbh\b` once, skipping lines whose first non-whitespace character is `#`. Module names omit `Mediabot/` and `.pm`.

The inventory measures references. Calls through local variables, alternate spellings and files outside the original list are outside this count. In particular, the Partyline finding came from tracing callers. Ranking files by reference count would have missed it.

| Area | MB1682 | MB1689 | MB1697 | Files and current counts |
| --- | ---: | ---: | ---: | --- |
| Catalogue and radio administration | 5 | 3 | 0 | `AdminCommands` (0), `Radio/Request` (0) |
| Games and user commands | 18 | 0 | 0 | `Games/Duel` (0), `Games/QuoteGame` (0), `Games/Trivia` (0), `Users/Birthdays` (0), `Users/Horoscope` (0), `Users/Levels` (0), `Users/Profiles` (0), `Users/Seen` (0) |
| IRC output and scheduled quotes | 5 | 3 | 3 | `IRC/OutputPolicy` (1), `IRC/Sender` (0), `RandomQuote/Runtime` (2) |
| Integrations | 32 | 32 | 20 | `AI/MetaActivation` (0), `AI/MetaKnowledge` (0), `Conversation/Profiles` (1), `Diagnostics/Channel` (1), `Diagnostics/Commands` (0), `External/AppleMusicFallback` (2), `External/Claude` (0), `External/Fortnite` (0), `External/ISS` (2), `External/MixCloud` (2), `External/OpenLibrary` (2), `External/OpenMeteo` (2), `External/Reddit` (2), `External/SearchCommand` (4), `External/TikTok` (2) |
| RSS, plugins and social history | 23 | 23 | 23 | `Plugin/FactoidServiceV3` (1), `Plugin/FactoidWriteServiceV3` (1), `Plugin/QuoteServiceV3` (1), `Plugin/QuoteWriteServiceV3` (1), `RSS/Commands` (0), `RSS/Repository` (15), `RSS/Runtime` (2), `SocialHistory` (2) |
| Connection ownership, users and process lifecycle | 59 | 59 | 56 | `Achievements` (2), `Auth` (2), `Channel` (3), `ChannelBan` (11), `ChannelCommands` (0), `CommandAsync` (4), `CommunityState` (0), `DB` (12), `DBCommands` (0), `Hailo` (0), `Helpers` (3), `Karma` (0), `LoginCommands` (0), `Mediabot` (10), `Partyline/Commands` (1), `Partyline/SessionAuth` (0), `PluginManager` (0), `Quotes` (0), `Stats/Activity` (0), `Stats/Affinity` (0), `Stats/History` (0), `Stats/Radar` (0), `User` (5), `UserCommands` (0), `mediabot.pl` (3) |

## Boundaries to preserve

- 24 lines in 13 files protect inherited handles with `InactiveDestroy`. Keep child cleanup separate from SQL and retain isolated worker connections.
- The four plugin service matches are constructor arguments. The 15 RSS repository matches include its accessor. Keep each transaction on one connection through commit or rollback.
- [ChannelBan](../Mediabot/ChannelBan.pm#L69) already refreshes its handle before operations. Keep each insert and generated ID on the same connection. [Auth](../Mediabot/Auth.pm#L52) already delegates to the current connection owner when present.
- Preserve the fresh command lookup in [ChannelCommands](../Mediabot/ChannelCommands.pm) and the separate [read caches](../Mediabot/Helpers.pm). Keep Partyline status passive.
