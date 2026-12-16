# 3.10dev release readiness · MB1741

Review date 2026-12-16. Keep 3.9 as the stable release. The 3.11 rehearsal
can proceed in isolation. Publication remains on hold pending the P0 checks
below. No tag or production change is part of this review.

## Evidence at the review boundary

| Source | Observation | Scope |
| --- | --- | --- |
| [MB1740](https://github.com/teuk/mediabot_v3/commit/b07b63e967d2c2216e6110c01006f882b6224220) · `3.10dev-20261216_033030` | [CI](https://github.com/teuk/mediabot_v3/actions/runs/49710633556) passed 50,300/50,300 assertions in 194 s | Offline suite. The security audit, publisher checks, mbweb and startup checks also passed. |
| Same commit | [Debian 13](https://github.com/teuk/mediabot_v3/actions/runs/49710633605) passed fresh installation, strict schema checks and upgrade from 3.3 | The 3.5 → 3.7 and 3.7 → 3.9 jobs were skipped by design. There is no 3.9 → 3.11 step. |
| Development host · `3c6252a3` · MB1738 | One DBI connection, one IRC login, seven joins, zero alerts and zero automatic restarts in the supplied startup sample | MB1739 and MB1740 still need live observation. Startup alone cannot establish write correctness or long-term stability. |

## P0 · In order

1. **Qualify the upgrade from 3.9.** Extend [the stable upgrade tool](../tools/qualify_stable_upgrade.sh)
   and [Debian workflow](../.github/workflows/debian13.yml) for the unpacked
   3.11 rehearsal. The tool currently accepts only 3.7 and 3.9 targets,
   requires a new migration and expects pre-upgrade drift. Compare every
   released migration and the complete ordered inventory with the candidate.
   If no migration is needed, require zero strict drift before and after the
   upgrade. Fail on missing files, unlisted SQL or unexpected drift. Preserve
   the existing checks for older targets. Use a disposable 3.9 database with
   a channel, RSS feed, exclusion, pending and announced items. Check those
   records, restore the original dump, compare it and repeat the upgrade.
2. **Verify the instance and rollback.** Record the candidate SHA and VERSION
   on an isolated development instance. Check startup, reconnect, JOIN,
   permission denial after revocation and the [MariaDB write checks](MARIADB_CONNECTION_REVIEW.md#development-acceptance-for-mb1719mb1722)
   from a second connection. Exercise the documented update and rollback on
   a disposable copy with separate configuration. Verify restored data and
   IRC service independently.
3. **Verify RSS delivery.** On the same build, change pacing while a timer is
   pending. Check for stale output, missing acknowledgements and duplicate
   sends after a failed acknowledgement. Saturate each mode separately in
   isolation and verify the other still delivers. Record queue depth, process
   memory and IRC response time before load, during load and after recovery.
   Investigate sustained growth across repeated cycles.
4. **Freeze and qualify the publication source.** Prepare upgrade notes,
   changelog, version and publisher support for the selected stable target.
   Repeat the P0 checks on the final SHA, verify reproducible archives and
   checksums, and link the exact CI runs before deciding whether to tag.

### SQL comparison

The [3.9 tag](https://github.com/teuk/mediabot_v3/commit/30e56d38b85df2b0d6dd5885a49b34f4fd5f9928)
and MB1740 share the Git blobs for `install/mediabot.sql`
(`a681e9b002480f4b102ad52df5fc7e410cb07b5c`) and
`install/migrations/README.md` (`f2c2be4b4b3882965b7fe12131e96e677dc2b8a3`).
These two comparisons leave individual migration files and database behavior
unverified. Do not introduce a dummy migration to satisfy the old gate.

## P1 · Feature checks

Check conversational MetaAI replies in French and English, including casual
banter without unsolicited sources and factual questions with uncertain
answers. Verify that an IRCCloud ban matches the exact UID in the ident
and leaves a second UID on the same host unaffected. Record the SHA, date,
environment, expected outcome, observation and redacted log reference for
each check. Keep unavailable checks open.
