# Boîte à outils du développeur de scripts Mediabot

[Read in English][translation] · [Catalogue d’exemples][examples]

Tu découvres les plugins Mediabot ? [Crée un paquet et écris ton premier scénario](PLUGIN_START_FR.md).

L’[atelier Brise-glace](PLUGIN_ICEBREAKER_LAB_FR.md) suit un plugin de A à Z.
Lance `--start` pour créer et tester le paquet, modifie le code, puis
utilise `--ready` pour vérifier tes tests et obtenir le plan IRC.

Pour transmettre ton travail, [fabrique puis importe le ZIP de l’atelier](PLUGIN_ICEBREAKER_LAB_FR.md#7-partage-ton-plugin-et-ses-tests).
Le destinataire peut relire le code et rejouer les mêmes scénarios.

Pour [vérifier le ZIP reçu](PLUGIN_ICEBREAKER_LAB_FR.md#8-vérifie-le-zip-reçu-en-une-commande), lance `--check-bundle`.
Ajoute `--report` pour retrouver le scénario et l’étape qui échouent.

## Créer un plugin dans ton langage

| Langage ou guide | Français | English |
| --- | --- | --- |
| Perl | [Français](PLUGIN_LAB_PERL_FR.md) | [English](PLUGIN_LAB_PERL.md) |
| Python | [Français](PLUGIN_LAB_PYTHON_FR.md) | [English](PLUGIN_LAB_PYTHON.md) |
| Tcl | [Français](PLUGIN_LAB_TCL_FR.md) | [English](PLUGIN_LAB_TCL.md) |
| Arborescence et JSON | [Français](PLUGIN_STRUCTURE_FR.md) | [English](PLUGIN_STRUCTURE.md) |

## Choisir une API et un langage

| Ce que tu veux faire | Point de départ |
| --- | --- |
| Une première commande en Perl, Python ou Tcl | [Premier plugin API v3][first]. Crée la commande, modifie sa réponse et rejoue le test. |
| Construire une commande et écrire son premier test | [Atelier Brise-glace](PLUGIN_ICEBREAKER_LAB_FR.md), en Perl, Python ou Tcl. |
| Une commande qui lit une adresse HTTPS fixe | [Tutoriel HTTPS][https] et modèle `https` pour Python ou Tcl. Depuis Perl natif, appelle le [service HTTPS][perl-http] dans ton gestionnaire. Voir [ShortContent][native-http]. |
| Une action sur un JOIN, PART, TOPIC ou KICK | [Atelier des événements][events] et modèle Python ou Tcl correspondant. |
| Une tâche périodique ou du stockage par canal | [Exemples API v3][examples]. Pars d’un plugin Perl natif avec une tâche ou du [compteur][counter]. |
| Un script existant avec un manifeste adjacent | [Parcours API v2][legacy] avec `--create-script` et `--test-script` en Perl, Python ou Tcl. |

Installe les [dépendances de développement][setup], puis place-toi à la
racine du dépôt. Les exemples Python utilisent la bibliothèque standard.
Les exemples Tcl utilisent `json` et `json::write` de Tcllib.

## Générer une commande HTTPS prête à tester

`--list-templates` donne les langages et capacités de chaque modèle.
L’exercice crée un plugin Tcl dans un répertoire temporaire. Remplace
`tcl` par `python` pour disposer du même exercice dans cet autre langage.

```bash
atelier=$(mktemp -d)
atelier=$(cd "$atelier" && pwd -P)
perl tools/plugin_v3_workshop.pl --create status-check-v3 \
  --template https --language tcl --command status_check --directory "$atelier"
perl tools/plugin_v3_workshop.pl --inspect status-check-v3 --directory "$atelier"
perl tools/plugin_v3_workshop.pl --test status-check-v3 --directory "$atelier" \
  --grant http.fetch --grant irc.reply
```

L’inspection affiche `Command status_check` et
`Managed HTTPS input: data.http`. Attends ensuite cinq étapes réussies.
Le modèle vérifie la présence d’une ligne `Contact:` dans un petit
fichier public. Pour lire ta propre API, modifie `http_get` dans
`plugin.json`, l’analyse de la réponse sous `lib/` et les valeurs de
`http_response` et `replies` dans `workshop.test.json`. Garde au moins
un scénario où la réponse est utilisable et un scénario d’échec.

Pour jouer plusieurs commandes comme sur IRC, utilise `--chat`. La [console hors ligne][chat] conserve l’état pendant la session et permet de rejouer le dialogue comme un test.

## Essayer une commande avant d’écrire le test

L’atelier peut jouer une commande seule et montrer la réponse capturée.
L’exemple utilise une syntaxe volontairement invalide, de sorte que le
plugin Lune renvoie sa notice d’usage avant toute recherche de phase.

```bash
perl tools/plugin_v3_workshop.pl --try lune-tcl-v3 --command lune \
  --arg demain --grant irc.reply --grant irc.notice
```

Dans le résultat, `outcome: "ran"` confirme l’exécution.
`step.replies` contient `["NOTICE", "Pablo", "Syntaxe : !lune [pleine]"]`.
Une fois la réponse relue, copie l’objet `step` dans le tableau `steps`
de `workshop.test.json` ou utilise `--record` pour écrire un scénario
neuf. Lance ensuite `--test` pour figer ce comportement.

`--request fichier.json` remplace `--command` et `--arg` quand tu veux
simuler un canal, un réglage, un appelant identifié ou une réponse HTTPS.
Le [guide du Workshop][try-workshop] montre aussi comment simuler une
arrivée sur un canal et rejouer le scénario enregistré.

## Choisir le bon contrôle

| Outil | Ce qu’il vérifie |
| --- | --- |
| `--inspect PAQUET` | Affiche l’interpréteur, les capacités demandées, les commandes et alias, les événements, les tâches, les types de réglage et le scénario par défaut. Il lit le manifeste sans exécuter le plugin. |
| `--validate PAQUET --grant …` | Monte le paquet de confiance désactivé dans un runtime hors ligne. Il vérifie l’enregistrement puis le déchargement. |
| `--try PAQUET … --record FICHIER` | Joue une commande ou un événement, capture les messages IRC et peut écrire un scénario neuf. |
| `--list-steps PAQUET` | Affiche l’ordre des étapes et le nombre d’actions par lot à partir du fichier de scénario. |
| `--test PAQUET --grant …` | Joue les vrais gestionnaires et compare les messages IRC, les autorisations et les politiques de canal. Un scénario HTTPS fournit le statut et le corps sans interroger le réseau. |
| `--test PAQUET --report FICHIER` | Enregistre le résultat, les étapes tentées et leurs réponses IRC, y compris sur un échec. |
| `.plugins doctor PAQUET` | Affiche l’état du paquet chargé, les capacités, les politiques et l’exécution observée sur cette instance. |
| `.plugins failures PAQUET` | Affiche le motif enregistré lorsqu’un gestionnaire échoue sur l’instance. |

Quand un test échoue, pars du numéro d’étape et compare `Expected` avec
`Captured`. Une réponse a la forme `[verbe, cible, texte]`. Une action
`NOTICE` vise l’appelant et un `PRIVMSG` public vise le canal. Dans un
script externe, réserve la sortie standard au JSON et envoie les
diagnostics sur la sortie d’erreur. Le [guide de l’atelier][workshop]
décrit les autres scénarios.

Quand un scénario reproduit un état sur plusieurs étapes, utilise
`--list-steps` pour retrouver le numéro, puis `--test --through N`
pour rejouer les étapes 1 à N avec les mêmes assertions. Le [cas du
redémarrage][replay] donne un exemple complet.

Pour conserver ces informations après un essai, ajoute `--report`
avec un nouveau chemin. Le [guide des rapports][reports] montre
comment garder le JSON et le code de sortie du test en CI.

## Faire un essai sur un canal de développement

Copie le paquet vérifié dans `plugins/` de l’instance de dev.
L’exemple suppose que ce nom est libre et que le bot a rejoint `#test`.

```bash
test ! -e plugins/status-check-v3 && test ! -L plugins/status-check-v3 &&
  cp -a -- "$atelier/status-check-v3" plugins/
```

Dans la Partyline du bot de dev, connecte-toi comme Owner.

```text
.plugins loadv3 status-check-v3 http.fetch,irc.reply
.plugins policy status-check-v3 #test on
.plugins enable status-check-v3
```

Tape `status_check` avec le préfixe public du bot. Pour le modèle de
départ, attends `HTTPS 200` et `Contact OK`. Si le canal reste muet,
utilise `.plugins doctor status-check-v3`. Termine l’essai par
`.plugins policy status-check-v3 #test off` puis
`.plugins unload status-check-v3`.

[translation]: SCRIPT_DEVELOPER_TOOLKIT.md
[setup]: DEVELOPING.md
[first]: WRITE_A_MEDIABOT_PLUGIN_FR.md
[https]: SCRIPT_HTTPS_TUTORIAL_FR.md
[perl-http]: PLUGIN_API_V3.md#shared-https-service
[events]: PLUGIN_WORKSHOP.md#tester-les-événements-api-v3-dun-canal
[legacy]: PLUGIN_WORKSHOP.md#écrire-et-tester-un-script-api-v2-en-perl-python-ou-tcl
[workshop]: PLUGIN_WORKSHOP.md
[examples]: ../plugins/examples-v3/README.md
[counter]: ../plugins/examples-v3/counter-v3/
[native-http]: ../plugins/short-content-v3/lib/ShortContent.pm
[try-workshop]: PLUGIN_WORKSHOP.md#rejouer-une-commande-et-créer-un-scénario
[replay]: PLUGIN_WORKSHOP.md#repérer-et-rejouer-les-étapes-dun-scénario
[reports]: PLUGIN_WORKSHOP.md#conserver-le-rapport-dun-test
[chat]: PLUGIN_WORKSHOP.md#répéter-une-conversation-avec-un-plugin
