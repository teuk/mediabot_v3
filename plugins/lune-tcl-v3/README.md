# Lune / Moon · plugin Tcl API v3

[Français](#français) · [English](#english)

Tutoriel de déploiement · [Français](../../docs/LUNE_TCL_TUTORIAL_FR.md)
· [English](../../docs/LUNE_TCL_TUTORIAL.md)

## Français

`!lune` affiche la prochaine des quatre phases principales.
`!lune pleine` cherche la prochaine pleine lune. Les deux commandes
anglaises sont `!moon` et `!moon full`. Les horaires sont en UTC.

> 🌕 Pleine lune · 2026-12-24 à 01:28 UTC · USNO

Il faut `tclsh`, Tcllib (`json` et `json::write`), `curl` et les
certificats CA du système. La requête HTTPS vers l’Observatoire naval américain
récupère huit phases. Le code Tcl contrôle le calendrier et retient la
première phase à venir. Le cache JSON se trouve sous
`${XDG_CACHE_HOME:-$HOME/.cache}/mediabot/lune-tcl-v3/phases.json`.
Une réponse validée reste fraîche pendant 24 heures. Après un échec,
les commandes IRC attendent cinq minutes avant de réessayer et peuvent
répondre avec une phase encore à venir dans le cache ou dans le
calendrier USNO 2026–2027 livré avec le plugin.

Depuis la racine du dépôt, vérifie d’abord ce qui est disponible hors
ligne. `--status` affiche le cache et le calendrier embarqué, sa dernière
phase et la prochaine phase qu’il peut fournir. Il sort avec le code
`1` si aucune de ces sources ne contient de phase à venir.

```bash
tclsh plugins/lune-tcl-v3/lib/moon.tcl --status
tclsh plugins/lune-tcl-v3/lib/moon.tcl --status full
```

Avec `--status full`, le code de sortie concerne la prochaine pleine lune.

Depuis la racine du dépôt, tu peux préparer le cache avec l’utilisateur
qui exécute Mediabot. Cette commande dispose d’un délai plus long que
les demandes issues d’IRC et indique si l’échec vient de la requête
HTTPS, du calendrier reçu ou de l’écriture du cache.

```bash
tclsh plugins/lune-tcl-v3/lib/moon.tcl --refresh
```

Dans la Partyline de développement, avec le rôle Owner, charge le plugin
et active-le sur le canal de test.

```text
.plugins loadv3 lune-tcl-v3 irc.reply,irc.notice
.plugins enable lune-tcl-v3
.plugins policy lune-tcl-v3 #atelier on
```

Tape ensuite `!lune` ou `!moon full` dans `#atelier`. Le mode `off`
désactive la commande sur ce canal et `.plugins unload lune-tcl-v3`
décharge le paquet. Les [tests ci-dessous](#offline-tests) fonctionnent
avec des données de test.

## English

`!moon` shows the next primary lunar phase and `!moon full` selects
the next full moon. Use `!lune` and `!lune pleine` for French output.
Times are shown in UTC.

Install Tcl, Tcllib (`json` and `json::write`), curl and the system
CA certificates. The Tcl process fetches eight phases from the US Naval
Observatory, validates the calendar and selects the next matching
event. It stores a JSON cache at
`${XDG_CACHE_HOME:-$HOME/.cache}/mediabot/lune-tcl-v3/phases.json`.
The cache is fresh for 24 hours. After a failed refresh, IRC commands
wait five minutes before retrying and can use an upcoming phase from
the cache or the bundled 2026–2027 USNO calendar.

Run `tclsh plugins/lune-tcl-v3/lib/moon.tcl --status` as the bot user
to check the cache and bundled coverage offline. Exit code `1` means
that both local sources lack an upcoming phase. Use `--status full` to check
whether either source can answer `!moon full` offline.

Run `tclsh plugins/lune-tcl-v3/lib/moon.tcl --refresh` as the bot user
to populate the cache or see where a live refresh fails. In the development Partyline as
an Owner, load and enable the package and set the channel policy to
`on` using the commands above. Then try `!moon` or `!moon full` in
that channel. Set its policy to `off` or unload the package to stop.

## Offline tests

`plugin.json` declares two public commands and the grants the operator
can give them. `lib/moon.tcl` reads Mediabot’s request from STDIN and
returns a JSON action on STDOUT. `workshop.test.json` exercises usage
and channel policy. The repository test adds successful replies using
a temporary cache, invalid data, an outage, fallback expiry and a year boundary.

```bash
perl tools/plugin_v3_workshop.pl --test lune-tcl-v3 \
  --grant irc.reply --grant irc.notice
perl t/test_commands.pl --filter '1545_mb1499_moon_plugin' --progress
```

The bundled calendar combines the annual USNO API tables for [2026][usno-2026]
and [2027][usno-2027]. The [API reference][usno-api] describes the fields and UTC dates.

[usno-api]: https://aa.usno.navy.mil/data/api
[usno-2026]: https://aa.usno.navy.mil/api/moon/phases/year?year=2026
[usno-2027]: https://aa.usno.navy.mil/api/moon/phases/year?year=2027
