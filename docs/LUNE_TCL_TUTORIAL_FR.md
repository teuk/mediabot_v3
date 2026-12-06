# Déployer Lune, un plugin Tcl API v3

[Read in English][translation] · [Atelier plugins API v3][workshop]

Fais répondre Mediabot à `lune pleine` en partant du [paquet Lune][package]
livré avec le dépôt. Tu vas lire la requête JSON envoyée au script,
tester la réponse sans accès réseau, puis activer le paquet sur un canal
de développement.

Pars d’un checkout **Mediabot 3.8dev** contenant MB1501 ou un commit
ultérieur. Exécute les commandes Bash depuis sa racine avec les
[dépendances Perl][setup] du dépôt, `tclsh` et Tcllib (`json` et
`json::write`). Pour interroger l’USNO en direct, installe aussi `curl` et
les certificats CA et rends son API HTTPS accessible depuis l’instance.

## 1. Suivre une commande dans le manifeste

| Fichier | Ce que tu peux y vérifier |
| --- | --- |
| [`plugin.json`][manifest] | `runtime.kind` lance Tcl, `runtime.entrypoint` désigne `lib/moon.tcl` et `commands` associe `lune` à `moon_fr` et `moon` à `moon_en`. Le niveau `0` rend les deux commandes publiques accessibles sans rôle. |
| [`lib/moon.tcl`][script] | Le script lit une requête JSON sur son entrée standard et écrit une réponse JSON sur sa sortie standard. |
| [`workshop.test.json`][fixture] | Les quatre étapes vérifient les messages d’usage français et anglais et les politiques `observe` et `off`. |

Le paquet démarre désactivé. `irc.reply` autorise les réponses sur le
canal et `irc.notice` autorise les notices à la personne qui a appelé la
commande. Mediabot détermine lui-même la destination de chaque action.

## 2. Lire l’entrée JSON et rejouer une erreur d’usage

Le bot retire son préfixe avant de chercher la commande dans le
manifeste. Ainsi, `#lune demain` sur une instance réglée avec `#` donne
`command: lune` et `args: ["demain"]`. Rejoue l’appel avec Tcl seul.

```bash
tclsh plugins/lune-tcl-v3/lib/moon.tcl <<'JSON'
{
  "protocol": "mediabot-script-v1",
  "event": "public_command",
  "data": {
    "command": "lune",
    "handler": "moon_fr",
    "args": ["demain"],
    "nick": "Pablo",
    "channel": "#atelier",
    "activation": "on",
    "config": {}
  }
}
JSON
```

Attends cette réponse, à l’indentation près. `demain` déclenche le
message d’usage avant toute requête vers l’USNO.

```json
{
  "protocol": "mediabot-script-v1",
  "ok": true,
  "actions": [{"type": "notice", "text": "Syntaxe : !lune [pleine]"}]
}
```

| Ligne du Tcl | Rôle |
| --- | --- |
| `set request [json::json2dict [read stdin]]` | Lit la requête complète et transforme le JSON en dictionnaire Tcl. |
| `set french [expr {[dict get $data handler] eq "moon_fr"}]` | Détermine la langue à partir du gestionnaire désigné dans le manifeste. |
| `set arguments [dict get $data args]` | Récupère la liste des arguments. Une liste vide demande la prochaine phase. Une liste contenant seulement `pleine` pour le français ou `full` pour l’anglais demande la prochaine pleine lune. |
| `lassign [command [dict get $request data] [clock seconds] [cache_path]] type text` | Appelle le gestionnaire avec le contexte, l’heure courante et le chemin du cache, puis sépare le type d’action et le texte retournés. |
| `json::write object` et `json::write array` | Encodent l’action et l’enveloppe renvoyées à Mediabot. `ok: true` indique que le gestionnaire a produit une réponse exploitable. |

## 3. Vérifier le contrat avec l’atelier

```bash
perl tools/plugin_v3_workshop.pl --test lune-tcl-v3 \
  --grant irc.reply --grant irc.notice
```

Attends `passed 4 offline API v3 command step(s).` L’atelier passe par le
registre et compare les messages capturés. Un triplet tel que
`["NOTICE", "Pablo", "Syntaxe : !lune [pleine]"]` décrit le verbe IRC,
la cible et le texte. `[]` attend le silence. Dans ce scénario,
`observe` exécute la validation de la commande et retient la notice,
tandis que `off` empêche l’appel.

Pour t’exercer, copie le scénario dans un fichier de travail et passe-le
avec `--fixture`. Sur la première étape, change `Pablo` en `Sam`
uniquement dans `replies`. L’atelier signale un écart. Ajoute ensuite
`"nick": "Sam"` à `data` et relance. La notice suit le pseudo qui appelle
la commande.

## 4. Simuler une panne à une date fixe

Le plugin valide la séquence des phases reçues et conserve le cache
24 heures. Si la requête échoue, il peut utiliser une phase encore à venir
dans le cache, puis le calendrier USNO embarqué pour 2026–2027. Quand le
cache est accessible en écriture, un marqueur espace les nouvelles
tentatives de cinq minutes.

Teste le repli avec un chemin de cache vide et une fonction de requête
qui échoue à coup sûr. `source` charge les fonctions et la date fixe rend
l’essai indépendant du jour où tu le lances.

```bash
tclsh /dev/stdin <<'TCL'
source plugins/lune-tcl-v3/lib/moon.tcl
proc usno_indisponible {now} { error "USNO indisponible" }
set now [clock scan "2026-12-06 00:00" -format {%Y-%m-%d %H:%M} -gmt 1]
lassign [::moon::command {handler moon_fr args {pleine}} $now "" usno_indisponible] type text
puts $type
puts $text
TCL
```

Le résultat est `reply` puis `🌕 Pleine lune · 2026-12-24 à 01:28 UTC · USNO`.
Le [test du dépôt][test] couvre aussi la réponse en anglais, la réutilisation
du cache et l’expiration du calendrier.

Pour vérifier les données disponibles aujourd’hui, exécute cette
commande avec le compte qui lance le bot.

```bash
tclsh plugins/lune-tcl-v3/lib/moon.tcl --status
```

Elle affiche la prochaine phase disponible dans le cache ou le
calendrier embarqué et la fin de couverture du calendrier. Il s’agit
d’un contrôle hors ligne. Pour écrire un script auquel Mediabot transmet
lui-même la réponse HTTPS, suis le [tutoriel HTTPS géré][managed-http].

## 5. Activer le paquet sur un canal de développement

Si tu viens de déployer le code Perl, redémarre l’instance de
développement pour charger une version cohérente. Dans sa Partyline,
connecte-toi en tant qu’Owner. Pour une première installation, remplace
`#atelier` par un canal de développement où le bot est présent.

```text
.plugins loadv3 lune-tcl-v3 irc.reply,irc.notice
.plugins policy lune-tcl-v3 #atelier on
.plugins enable lune-tcl-v3
.plugins doctor lune-tcl-v3
```

Vérifie `commands=2/2` et une politique `on`. Tape `#lune pleine` sur
une instance réglée avec `#`, ou `!lune pleine` sur une instance réglée
avec `!`. Pour la version anglaise, utilise `#moon full` ou `!moon full`.
Les dates et heures sont affichées en UTC. Le `!` du texte d’usage est
écrit en dur dans le script. Le préfixe qui déclenche la commande vient
de l’instance.

| Ce que tu observes | Que vérifier |
| --- | --- |
| Le canal reste muet. | Préfixe de l’instance, présence du bot, politique `on` et `.plugins info lune-tcl-v3` dans la Partyline de cette instance. |
| `configuration=ready` et `execution=failing` | `.plugins failures lune-tcl-v3` donne le motif enregistré. Si `core` affiche `restart_required`, redémarre l’instance concernée. |
| Le plugin signale que les phases sont indisponibles. | Comme utilisateur du bot, lance `tclsh plugins/lune-tcl-v3/lib/moon.tcl --refresh`. Il indique si la requête HTTPS, la réponse USNO ou l’écriture du cache a échoué. |

Pour retirer la commande de ce canal, utilise
`.plugins policy lune-tcl-v3 #atelier off`. Pour la retirer de toute
l’instance, utilise `.plugins unload lune-tcl-v3`. Le [guide opérateur][operations]
détaille les diagnostics et la restauration des politiques.

[translation]: LUNE_TCL_TUTORIAL.md
[workshop]: PLUGIN_WORKSHOP.md
[setup]: DEVELOPING.md
[package]: ../plugins/lune-tcl-v3/README.md
[manifest]: ../plugins/lune-tcl-v3/plugin.json
[script]: ../plugins/lune-tcl-v3/lib/moon.tcl
[fixture]: ../plugins/lune-tcl-v3/workshop.test.json
[test]: ../t/cases/1545_mb1499_moon_plugin.t
[operations]: PLUGIN_OPERATIONS_V3.md
[managed-http]: SCRIPT_HTTPS_TUTORIAL_FR.md
