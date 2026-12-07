# Développer son premier plugin Mediabot

[Read in English][translation]

Crée une commande qui lance une discussion sur ton canal. Dans cette
première séance, tu lui donnes un deuxième nom et tu écris un scénario
qui vérifie sa réponse publique et son silence en mode `observe`. Tes
fichiers restent dans un dossier de ton compte après la fermeture du terminal.

## 1. Choisis ton langage et lance l’atelier

Place-toi à la racine d’un checkout de développement Mediabot **3.8dev**
avec les [dépendances Perl][setup]. Pour Python, ajoute `python3`. Pour
Tcl, il te faut `tclsh` et les modules `json` et `json::write` de Tcllib
(paquets `tcl` et `tcllib` sous Debian). L’atelier exécute du code local
de confiance. Tu peux suivre tout l’exercice hors ligne, sans connexion
IRC ni instance MariaDB.

| Si tu veux écrire en… | Tape ceci dans le terminal | Ton fichier d’entrée | Ton prochain atelier |
| --- | --- | --- | --- |
| Perl | `language=perl` | `lib/Icebreaker.pm` | [Garder un compteur par canal][perl] |
| Python | `language=python` | `lib/icebreaker.py` | [Utiliser un réglage typé dans un calcul][python] |
| Tcl | `language=tcl` | `lib/icebreaker.tcl` | [Envoyer un NOTICE privé][tcl] |

Tape l’affectation du langage choisi, puis colle ce bloc dans le même Bash.
Chaque exécution crée un dossier neuf. Garde le chemin affiché par
`printf` pour pouvoir reprendre cette copie plus tard.

```bash
(
  set -eu
  : "${language:?Choisis perl, python ou tcl avant de lancer ce bloc}"
  work=$(mktemp -d "$HOME/mediabot-plugin-lab.XXXXXX")
  printf 'Dossier de travail : %s\n' "$work"
  perl tools/plugin_v3_workshop.pl --start atelier-cartes-v3 \
    --language "$language" \
    --command carte_atelier --directory "$work"
)
```

Quand la console hors ligne s’ouvre, tape ces trois lignes. Ici, `!` est
le préfixe de la console de l’atelier. Sur ton instance IRC, utilise
son préfixe configuré.

```text
!carte_atelier games 2
!carte_atelier help
:quit
```

```text
PRIVMSG #workshop | Which game world would you spend a weekend in?
NOTICE Pablo | Topics: games, music. Pick question 1 or 2.
```

L’atelier exécute dix vérifications avant l’ouverture de la console.
À la sortie, il rejoue les deux commandes enregistrées dans une session
neuve et les conserve dans `atelier-cartes-v3/workshop.session.json`.

## 2. Approprie-toi la commande

De retour dans le terminal, donne à `work` le chemin affiché plus haut.
Garde cette affectation. Elle te permet aussi de reprendre depuis un
nouveau terminal ouvert à la racine du dépôt.

```bash
work="$HOME/mediabot-plugin-lab.REPLACE_ME"
package="$work/atelier-cartes-v3"
```

Ouvre `"$package/plugin.json"` dans ton éditeur. Dans
`commands.carte_atelier`, ajoute cette propriété juste après
l’accolade ouvrante. La virgule la sépare du champ suivant.

```json
"aliases": ["carte"],
```

`carte_atelier` et `carte` invoquent désormais le même gestionnaire avec
les mêmes règles d’accès et capacités. Le nom `atelier-cartes-v3` reste
celui du paquet sur disque et en Partyline. Le [guide de l’arborescence
et du JSON][structure] situe aussi le gestionnaire et les scénarios.

## 3. Vérifie ce que reçoit le canal

Colle ce bloc. Il crée un nouveau scénario à côté du paquet. Si tu as
déjà créé ou modifié ce fichier, le bloc refuse de l’écraser.

```bash
(
  set -eu
  set -C
  cat > "$work/carte.test.json" <<'JSON'
{
  "steps": [
    {
      "command": "carte",
      "data": {"channel": "#atelier", "args": ["games", "2"]},
      "replies": [["PRIVMSG", "#atelier", "Which game world would you spend a weekend in?"]]
    },
    {
      "command": "carte",
      "mode": "observe",
      "data": {"channel": "#atelier", "args": ["games", "2"]},
      "replies": []
    }
  ]
}
JSON
)
```

`command` contient l’alias sans `!`. `args` contient deux chaînes,
comme celles qu’IRC transmet au bot. La première étape attend
`[verbe, cible, texte]`. La seconde lance la même opération en
`observe` et attend zéro message. Garde tes prochaines modifications
dans ce fichier et relance uniquement la vérification ci-dessous.

```bash
perl tools/plugin_v3_workshop.pl --ready atelier-cartes-v3 --directory "$work" \
  --grant irc.reply --grant irc.notice --fixture "$work/carte.test.json" --channel '#atelier'
```

Cherche dix étapes réussies pour `workshop.test.json` et deux pour
`carte.test.json`. Le plan d’essai sur IRC s’affiche une fois les deux
scénarios validés. L’[atelier Brise-glace][icebreaker] t’accompagne ensuite
pour modifier le code, tester le plugin sur un canal et transmettre le ZIP
à un autre développeur.

## 4. Écris ta propre carte

Dans le fichier d’entrée de ton langage (voir le tableau de l’étape 1),
remplace le texte `Which game world would you spend a weekend in?` par
`Quel jeu te rappelle tes débuts sur IRC ?`. Garde les délimiteurs de la
chaîne. En Perl, ce sont des apostrophes, en Python des guillemets, en
Tcl des accolades dans la liste des cartes.

Relance la commande `--ready`. Le premier scénario signale `reply mismatch`
et affiche l’ancienne question dans `Expected` et ta carte dans `Captured`.
Dans `$package/workshop.test.json` et `$work/carte.test.json`, remplace
l’ancienne question par la nouvelle dans les réponses attendues. Relance
`--ready` et vérifie que les deux scénarios passent. Tu peux conserver
`workshop.session.json` comme trace de la première conversation.

## Débloque un premier essai

| Ce que tu vois | Où regarder |
| --- | --- |
| Perl affiche `Can't locate … in @INC` | Suis la [préparation des dépendances][setup]. Si tu utilises le répertoire `local/` du dépôt, rétablis `PERL5LIB` dans le nouveau terminal. |
| Tcl affiche `can't find package json` ou `json::write` | Installe Tcllib pour le `tclsh` de ton `PATH`. |
| Le nouveau scénario signale une commande absente | Vérifie que `carte` figure dans `commands.carte_atelier.aliases` dans le manifeste de cette copie. Le test utilise `carte` sans `!`. |
| Une étape affiche `reply mismatch` | Compare le verbe, la cible et le texte dans `Expected` et `Captured`. Vérifie le canal dans `data.channel` et le mode de l’étape. |
| Le bot reste silencieux sur IRC après les tests | Vérifie le préfixe de l’instance puis la politique du canal avec `.plugins doctor atelier-cartes-v3`. La [boîte à outils][toolkit] détaille la suite en Partyline. |

Pour vérifier Tcllib, lance ce bloc. Il doit afficher deux numéros de version.

```bash
tclsh <<'TCL'
puts [package require json]
puts [package require json::write]
TCL
```

## Choisis ta prochaine modification

| Idée | Première modification à essayer | Ce que ton test peut prouver |
| --- | --- | --- |
| Tenir un compteur partagé en Perl | Reprends le [compteur par canal][perl] et ajoute un incrément de deux. | Le total augmente de deux sur le canal actif et celui d’un autre canal reste intact. |
| Estimer un temps de lecture en Python | Pars de [l’atelier de calcul][python] et utilise un réglage `minutes_per_page`. | Le même nombre de pages donne des durées différentes sur deux canaux. |
| Donner les coordonnées de ton association en Tcl | Pars de [l’atelier permanence][tcl] et personnalise les horaires. | L’appelant reçoit en `NOTICE` privé les horaires de son canal. |
| Accueillir un pseudo qui arrive sur un canal | Adapte les [exemples JOIN][join]. | Le JOIN du pseudo choisi envoie un NOTICE. Un autre pseudo n’en reçoit aucun. |
| Récupérer une information via une API | Suis le [tutoriel HTTPS][https] en Python ou Tcl, ou le [service HTTPS natif][perl-http] en Perl. | Un test vérifie une réponse exploitable, un autre simule une panne. |

[translation]: PLUGIN_START.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[perl]: PLUGIN_LAB_PERL_FR.md
[python]: PLUGIN_LAB_PYTHON_FR.md
[tcl]: PLUGIN_LAB_TCL_FR.md
[structure]: PLUGIN_STRUCTURE_FR.md
[icebreaker]: PLUGIN_ICEBREAKER_LAB_FR.md
[toolkit]: SCRIPT_DEVELOPER_TOOLKIT_FR.md
[join]: ../plugins/examples-v3/join-notice/
[https]: SCRIPT_HTTPS_TUTORIAL_FR.md
[perl-http]: PLUGIN_API_V3.md#shared-https-service
