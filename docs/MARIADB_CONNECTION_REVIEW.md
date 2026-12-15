# MariaDB connection review • MB1723

## Next priorities • 2026-12-15

**Start with `modinfo` on existing channel memberships.** The command changes the same access records as `add` and `del`, but it can still confirm a change after the membership disappears. This affects everyday channel administration. The first-Owner path comes next because it runs only during setup.

Source review of [MB1722](https://github.com/teuk/mediabot_v3/commit/aa489468dd7021dcbe3877690ed5756957d68182). The following items are proposed work. No live database, concurrent IRC activity or production incident was observed. The four previous changes still require development-host acceptance.

### MB1724 • Confirm changes to channel memberships

[The issuer and target reads](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/UserCommands.pm#L934-L1003) consume a row and finish without checking the fetch error. [The update helper](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/UserCommands.pm#L1005-L1025) accepts a true DBI return, including zero affected rows. [The three writes](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/UserCommands.pm#L1087-L1146) match user and channel IDs alone. If a membership is removed between lookup and update, the handler can announce and audit a change that never occurred. If the level changes, a decision based on the earlier level can be stale.

- Follow the [MB1720 transaction pattern](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/ChannelCommands.pm#L1360-L1456). Confirm the issuer, target, channel and membership identities on one handle. Inspect fetch errors before cleanup. Recheck the relevant authority and current target level under lock before writing. Leave caller-owned transactions alone.
- Preserve the administrator exception, the 400 threshold for level and automode, strict rank comparisons and the 500 ceiling. Keep the existing self-greeting rules, the distinction between level zero and no membership, and the SQL NULL used by `greet none`.
- Distinguish unchanged values from missing rows and failed reads. Require a confirmed change and commit before success audit. Invalidate the affected lowercase channel-level cache entry after a level change or an uncertain commit. Never replay a write automatically.
- Extend [case 72](../t/cases/72_usermodinfo_db_safety.t) and its [cache fixture](../t/lib/MB1271ModinfoCache.pl) across level, automode and greet. Include an interrupted read, target removal or replacement, a changed issuer level, identical values, a rejected update and an uncertain commit. Check notices, audits, cache entries and unrelated memberships.

### Remaining work in order

| Priority | Observed behavior at MB1722 | Acceptance criteria |
| --- | --- | --- |
| MB1725 • First Owner and console grant | [Registration](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/LoginCommands.pm#L523-L549) counts users before [userAdd](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/Helpers.pm#L671-L701) starts its transaction. The Owner and mask commit before the optional console grant. The caller ignores [registerChannel](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/ChannelCommands.pm#L284-L299)'s return and can log level 500 even on failure. | Serialize first-Owner creation across connections and recheck eligibility inside the protected operation. Preserve setup without a console. When a console exists, verify the grant before logging it. Distinguish a committed account from an unconfirmed grant and avoid replaying registration. Exercise two concurrent requests and a refused grant in the [admin fixture](../t/lib/MB933AdminFixture.pm). |
| MB1726 • RSS feed creation and removal | [add_feed](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/RSS/Repository.pm#L178-L209) accepts a truthy insert count and [the command](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/RSS/Commands.pm#L294-L316) discards its return. [delete_feed](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/RSS/Repository.pm#L211-L220) checks the count but deletes by ID alone after resolving a channel and label. | Require one inserted row. Keep duplicate-label and duplicate-URL handling. Bind removal to the original feed and destination. Distinguish zero rows from unknown counts and failed cleanup. Extend [case 1173](../t/cases/1173_mb809_rss_console_commands.t) with an ignored insert and a renamed or moved feed. |
| MB1727 • TMDB language | [tmdblangset](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/ChannelCommands.pm#L4379-L4403) bypasses the [channel setter](https://github.com/teuk/mediabot_v3/blob/aa489468dd7021dcbe3877690ed5756957d68182/Mediabot/Channel.pm#L264-L276), accepts a true zero-row return and leaves the cached language untouched. | Reuse the confirmed-setting path from MB1721. Preserve language validation and permissions. Confirm unchanged values on the same connection and update the object only after confirmation. Exercise missing channels, write refusal and reconnect in [case 65](../t/cases/65_channel_object_db_safety.t). |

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
