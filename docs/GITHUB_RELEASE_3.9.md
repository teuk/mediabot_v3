![Mediabot 3.9](https://raw.githubusercontent.com/teuk/mediabot_v3/3.9/docs/mediabot-3.9-github-social-preview.png)

## Mediabot 3.9

- **RSS and Atom.** Exclude stories by title or source URL using channel-specific
  regular expressions. The `rss exclude add/list/del` commands manage the rules.
- **Everyday IRC commands.** `!prévisions` and `!weather forecast` provide
  two-day forecasts on weather-enabled channels. Look up daylight with
  `!lumiere` or `!daylight`, the station's location with `!iss`, and books with
  `!livre` or `!book`.
- **MetaAI.** Follow-up answers use the conversation and channel context.
  Conversational replies can stay brief, while factual answers can cite
  useful sources and show a preview for a cited YouTube video.
- **Plugin workshop.** Start and test a plugin in Perl, Python or Tcl using the
  bilingual workshops. Replay IRC conversations offline, check a received ZIP
  and share a package with its test fixtures. API v3 remains opt-in.

### Download and upgrade

Download a project-built `.tar.gz` or `.tar.xz` asset below and verify it against
the published SHA-256 or SHA-512 manifest. Both contain the same
`mediabot_v3-3.9/` tree.

For a fresh Debian 13 installation, follow the
[installation guide](https://github.com/teuk/mediabot_v3/blob/3.9/README.md#quick-installation-on-debian-13).

For an upgrade from 3.7, keep a backup of the database, private configuration
and local state. Use the verified archive or the annotated 3.9 tag and follow
the [upgrade guide](https://github.com/teuk/mediabot_v3/blob/3.9/README.md#upgrading-an-existing-instance).
The only new SQL migration since 3.7 is `20261128_rss_exclusions.sql`. It enables
RSS exclusion rules. Existing subscriptions still work before it is applied.
Apply it to bring the schema up to date, then run the strict schema check.

[Plugin quickstart in English](https://github.com/teuk/mediabot_v3/blob/3.9/docs/PLUGIN_START.md)
· [Full release notes](https://github.com/teuk/mediabot_v3/blob/3.9/docs/RELEASE_NOTES_3.9.md)
· [Full changelog](https://github.com/teuk/mediabot_v3/blob/3.9/CHANGELOG.md)

## Mediabot 3.9 en français

- **RSS et Atom** · filtrez les annonces par salon avec des expressions
  régulières sur leur titre ou l’URL source.
- **Commandes IRC** · prévisions sur deux jours, soleil levé et couché,
  position de l’ISS avec le pays ou la zone survolée, et recherche de livres.
- **MetaAI** · les réponses suivent la conversation et peuvent citer les
  sources utiles ou afficher l’aperçu d’une vidéo YouTube citée.
- **Plugins Perl, Python et Tcl** · écrivez un premier plugin, rejouez une
  conversation hors ligne, vérifiez une archive et partagez vos tests.
  L’API v3 s’utilise sur activation explicite.

### Télécharger ou mettre à jour

Téléchargez une archive `.tar.gz` ou `.tar.xz` parmi les fichiers de la release
et vérifiez son empreinte avec le manifeste SHA-256 ou SHA-512.

Depuis la 3.7, sauvegardez la base, la configuration privée et l’état local
avant de basculer. La seule migration SQL supplémentaire est
`20261128_rss_exclusions.sql`. Les abonnements existants restent utilisables
avant son application. Pour disposer des exclusions et aligner le schéma,
appliquez la migration puis vérifiez la base en mode strict.

[Installation](https://github.com/teuk/mediabot_v3/blob/3.9/README.md#quick-installation-on-debian-13)
· [Mise à jour et sauvegarde](https://github.com/teuk/mediabot_v3/blob/3.9/README.md#upgrading-an-existing-instance)
· [Documentation des migrations](https://github.com/teuk/mediabot_v3/blob/3.9/docs/DB_MIGRATIONS.md)
· [Atelier plugins en français](https://github.com/teuk/mediabot_v3/blob/3.9/docs/PLUGIN_START_FR.md)
