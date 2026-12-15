# MariaDB connection review • MB1718

## Priorities for 2026-12-15

**Start with `addchan`.** The bot can join a newly created channel before its initial level-500 grant exists. If registration fails, the operator sees a warning while the console still reports a successful link. This is the only finding below that combines a partial two-table write, an IRC join and contradictory notices.

This source review is pinned to [MB1717](https://github.com/teuk/mediabot_v3/commit/c177e9db7cf03a51134f619bbc15361d1e37922c). The findings describe reachable code paths. No live incident, database outage or target-host validation is inferred. The proposed changes below are pending.

### 1. Create the channel and its initial grant together

[addChannel_ctx](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/ChannelCommands.pm#L411-L472) treats a failed user lookup as a missing user. [exists_in_db](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/Channel.pm#L333-L357) also returns undef on both errors and misses. The command can then try to insert a channel. It publishes the object and calls JOIN before [registerChannel](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/ChannelCommands.pm#L284-L299) obtains a connection for the grant. That helper accepts a true DBI return even when zero rows were inserted.

- Use the existing user lookup completion flag and distinguish a confirmed missing channel from an interrupted lookup. Stop before writing on either error.
- Own one transaction on one handle. Confirm the target account, insert one channel, capture its positive generated ID and insert one level-500 grant. Keep helper lookups, reconnects and audit writes out of the transaction unless they explicitly use that handle. Preserve caller-owned work.
- Publish the object, attempt JOIN, refresh timers and report the link only after a confirmed commit. Report IRC failure separately. If commit is uncertain, reconcile the stored channel and grant before retrying. Never repeat the writes automatically.
- Extend [case 65](../t/cases/65_channel_object_db_safety.t). Its existing connection fixture replaces registration and JOIN with successful stubs. Exercise real grant SQL with a recording transport. Cover duplicate channels, interrupted reads, missing IDs, ignored or rejected grants and commit failure with both DBI error modes. Verify rollback from a second connection and check the order of post-commit effects.

The [installation schema](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/install/mediabot.sql) uses InnoDB and unique keys for the channel name and the user/channel pair. Check those assumptions on the target before acceptance. No schema change is proposed.

### Remaining work in order

| Order | Observed behavior at MB1717 | Acceptance criteria |
| --- | --- | --- |
| 2. Channel access | [Add](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/ChannelCommands.pm#L1360-L1455) and [remove](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/ChannelCommands.pm#L1515-L1605) consume level reads without checking the final fetch error. Both accept a true zero-row result. Removal matches IDs alone even if the target level changed. | Check both reads before cleanup. Preserve the administrator exception and existing hierarchy. Recheck the relevant levels at mutation time. Require one affected row for a change notice and audit. Exercise concurrent changes and retain [case-insensitive cache invalidation](../t/cases/550_mb328_uchan_level_cache_case.t). |
| 3. Channel settings | [chanset](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/ChannelCommands.pm#L635-L677) ignores the return from the key, chanmode, auto_join and description setters. [The shared update helper](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/Channel.pm#L48-L74) returns the raw row count. The handler can report and log success after a failed write. | On zero rows, verify the stored value by channel ID on the same connection. Separate unchanged, missing and unavailable results. Keep the object and notices consistent, avoid exposing key values in diagnostics and preserve timezone compensation and feature-toggle handling. |
| 4. RSS settings | [update_feed_setting](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/RSS/Repository.pm#L222-L253) returns 1 after a truthy execute even when a feed disappeared. [rss set](https://github.com/teuk/mediabot_v3/blob/c177e9db7cf03a51134f619bbc15361d1e37922c/Mediabot/RSS/Commands.pm#L348-L353) then logs and confirms the change. | Verify zero rows against the same feed ID and normalized value, including interval units. Preserve invalid-setting and missing-feed replies. Pair the command fixture in [case 1173](../t/cases/1173_mb809_rss_console_commands.t) with real repository writes and a concurrent delete. |

For each change, exercise false DBI returns and exceptions, cleanup errors, successful recovery and absence of false success notices. Keep database transactions separate from IRC operations. Validate MariaDB-specific behavior on development before promotion.

## Inventory at MB1717

Recounted all 61 original paths at the pinned revision. **99 matching lines in 30 files**, down from 102 in 30 at MB1697. Only ChannelBan (11 to 9) and User (5 to 4) changed counts. Of the 99 lines, 24 in 13 files concern `InactiveDestroy`. They protect worker cleanup and should not be removed to reduce this count.

Count each line matching `\{dbh\}|->dbh\b` once, skipping lines whose first non-whitespace character is `#`. This measures direct references. It misses local variables and delegated operations. ChannelCommands has zero matches and contains the first three priorities. Module names omit `Mediabot/` and `.pm`.

| Area | MB1682 | MB1689 | MB1697 | MB1717 | Files and current counts |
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
