# Mediabot 3.9

Mediabot 3.9 completes the 3.8dev cycle for IRC communities. The release
retains the existing channel policies, data and opt-in integrations.

| Area | What changed |
| --- | --- |
| Feeds | Filter RSS and Atom announcements with per-channel title or source URL expressions. Rules apply before selection and pacing. |
| IRC commands | Two-day forecasts in French and English, daylight and city comparisons, ISS location and Open Library book details. |
| Conversation | MetaAI uses recent turns and channel nicknames. Informational answers can cite relevant sources and preview a cited YouTube video. |
| Plugins | Bilingual Perl, Python and Tcl workshops cover scaffolding, manifests, offline chat and fixtures, managed HTTPS and portable test bundles. |
| Operations | The Git updater can stage an annotated stable tag and require the approved commit SHA before switching. The IRC, Partyline and web changes are listed in the [changelog](../CHANGELOG.md). |

## Upgrade from 3.7

1. Save a logical database dump, the private configuration and the instance's
   runtime state. Record the installed source, configuration path and service
   unit so you can restore the same installation.
2. Stage the verified 3.9 archive or the annotated 3.9 tag in a separate
   directory. Use the operator-managed upgrade path for an installation that
   still uses the 3.7 updater. Use the stable tag preflight only when the
   installed updater already supports `--release`.
3. Synchronize a copy of the existing configuration and review
   `install/migrations/20261128_rss_exclusions.sql`, the sole new migration
   after a fully migrated 3.7. Existing feeds continue to work before the
   migration. Run it to enable exclusion rules and pass strict schema
   validation. Use the [database guide](DB_MIGRATIONS.md) for the application
   and verification commands.
4. Switch the selected instance, start it and verify `!version`, access and
   any enabled functions that matter to that instance. To roll back, stop the
   new instance, restore the 3.7 tree, configuration and saved state, restore
   the matching database backup, then start the original unit.

For a new instance, follow the [installation guide](../README.md#quick-installation-on-debian-13).
The [release acceptance plan](RELEASE_ACCEPTANCE_3.9.md) records the qualification
gates for the exact release commit.

## Ressources en français

- [Notes de téléchargement et de mise à jour](GITHUB_RELEASE_3.9.md#mediabot-39-en-français)
- [Premier plugin et ateliers Perl, Python et Tcl](PLUGIN_START_FR.md)
- [Vérifier et appliquer les migrations](DB_MIGRATIONS.md)
