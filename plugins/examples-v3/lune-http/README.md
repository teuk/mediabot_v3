# Échantillon USNO en HTTPS / USNO sample over HTTPS

[Tutoriel en français](../../../docs/SCRIPT_HTTPS_TUTORIAL_FR.md) ·
[English tutorial](../../../docs/SCRIPT_HTTPS_TUTORIAL.md)

`lune_http_demo` lit [un petit échantillon JSON](sample.json) dérivé du
[calendrier USNO embarqué](../../lune-tcl-v3/data/usno-phases-2026-2027.json).
Mediabot récupère le fichier publié sur GitHub. Un suffixe `| HTTPS 200`
signale la lecture du JSON distant. En cas d’échec, le script affiche une
référence locale avec le statut et le motif. Pour une phase à venir
calculée à partir d’aujourd’hui, utilise [Lune](../../lune-tcl-v3/).

`lune_http_demo` reads a small JSON sample from the bundled USNO calendar.
Mediabot fetches the published file from GitHub. The reply ends with
`| HTTPS 200` after the script parses the remote JSON. On failure it labels
the local reference and reports the status and reason. Use
[Lune](../../lune-tcl-v3/) for the next phase from today's date.

## Atelier hors ligne / Offline workshop

```bash
examples=plugins/examples-v3/lune-http
for language in tcl python; do
  perl tools/plugin_v3_workshop.pl --test "lune-http-$language-v3" \
    --directory "$examples" --fixture "$examples/workshop.test.json" \
    --grant http.fetch --grant irc.reply || break
done
```

## Essai IRC / IRC trial

Copie une seule variante dans `plugins/` puisque les deux exposent la
même commande. Pour remplacer un ancien exemplaire, garde une copie
de son répertoire et recharge le paquet après la mise à jour des fichiers.
L’adresse du manifeste doit servir le fichier de ce dépôt pour que
l’exemple réel affiche `HTTPS 200`.

Copy one variant into `plugins/` because both expose the same command.
Back up any existing local copy and reload the plugin after updating
its files. The manifest URL must serve this repository's sample to get
the live `HTTPS 200` result.

```text
.plugins loadv3 lune-http-tcl-v3 http.fetch,irc.reply
.plugins policy lune-http-tcl-v3 #workshop on
.plugins enable lune-http-tcl-v3
```

```text
USNO sample 2026-12-06 | New Moon 2026-12-09 00:52 UTC | HTTPS 200
```
