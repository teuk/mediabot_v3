# Lune / Moon · plugin Tcl API v3

[Français](#français) · [English](#english)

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
Il évite un nouvel appel pendant 24 heures. Si une actualisation échoue,
une phase encore à venir peut être servie depuis le cache.

Depuis la racine du dépôt, tu peux préparer le cache avec l’utilisateur
qui exécute Mediabot. Cette commande dispose d’un délai plus long que
les demandes issues d’IRC.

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
The cache is fresh for 24 hours. An upcoming cached phase can still be
shown if a refresh fails.

Run `tclsh plugins/lune-tcl-v3/lib/moon.tcl --refresh` as the bot user
to populate the cache before a trial. In the development Partyline as
an Owner, load and enable the package and set the channel policy to
`on` using the commands above. Then try `!moon` or `!moon full` in
that channel. Set its policy to `off` or unload the package to stop.

## Offline tests

`plugin.json` declares two public commands and the grants the operator
can give them. `lib/moon.tcl` reads Mediabot’s request from STDIN and
returns a JSON action on STDOUT. `workshop.test.json` exercises usage
and channel policy. The repository test adds successful replies using
a temporary cache, invalid data, an outage and a year boundary.

```bash
perl tools/plugin_v3_workshop.pl --test lune-tcl-v3 \
  --grant irc.reply --grant irc.notice
perl t/test_commands.pl --filter '1545_mb1499_moon_plugin' --progress
```

Source data and contract are published by the [US Naval Observatory](https://aa.usno.navy.mil/data/api).
