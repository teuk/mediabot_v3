# Du premier plugin à son retrait

L’atelier génère des paquets API v3 en Perl, Python et Tcl. Les scripts à
manifeste adjacent API v2 en Perl, Python et Tcl gardent leur parcours de test.
Les deux formats de scripts utilisent le protocole `mediabot-script-v1`.

Pour ton premier paquet, le tutoriel explique comment créer une commande
avec `--create --verify`, modifier son code et ajuster son scénario de
test. [Français](WRITE_A_MEDIABOT_PLUGIN_FR.md) · [English](WRITE_A_MEDIABOT_PLUGIN.md)

Dans l’atelier Brise-glace, `--start` crée le paquet, exécute ses tests
et ouvre la console. Modifie le script dans le dossier affiché, puis
utilise `--ready` pour retester le résultat et obtenir le plan IRC.
[Français](PLUGIN_ICEBREAKER_LAB_FR.md) · [English](PLUGIN_ICEBREAKER_LAB.md)

Pour transmettre le paquet et ses tests, termine par
[`--pack` et `--unpack`](PLUGIN_ICEBREAKER_LAB_FR.md#7-partage-ton-plugin-et-ses-tests).
[`--check-bundle`](PLUGIN_ICEBREAKER_LAB_FR.md#8-vérifie-le-zip-reçu-en-une-commande)
rejoue les scénarios du ZIP reçu dans un dossier temporaire et permet de garder
un rapport pour la CI.

Le [catalogue API v3](../plugins/examples-v3/README.md) donne les exemples
pour chaque besoin, du NOTICE jusqu’au stockage et aux tâches périodiques.
Le tutoriel Lune explique comment tester hors ligne une commande Tcl qui
consulte une API, puis la déployer sur un canal. [Français](LUNE_TCL_TUTORIAL_FR.md)
· [English](LUNE_TCL_TUTORIAL.md)

Le tutoriel HTTPS suit la réponse du service de Mediabot jusqu’au script
Tcl ou Python. Il passe par les [sondes de transport](../plugins/examples-v3/http-check/)
puis par un [échantillon JSON lunaire](../plugins/examples-v3/lune-http/).
[Français](SCRIPT_HTTPS_TUTORIAL_FR.md) · [English](SCRIPT_HTTPS_TUTORIAL.md)

Dans une étape de commande, `http_response` fournit le statut et le corps
simulés. L’atelier vérifie que le scénario consomme cette réponse une fois,
sans contacter de serveur.

Sur une instance IRC, une commande Python ou Tcl peut être refusée si son
paquet exécute déjà une commande ou si les quatre places du bot sont occupées.
Le [diagnostic opérateur](PLUGIN_OPERATIONS_V3.md#why-did-a-script-command-stay-silent)
permet de distinguer ces refus des erreurs d’exécution.

## Répéter une conversation avec un plugin

`--chat` garde le paquet chargé dans un seul atelier hors ligne.
On y tape des commandes publiques, comme `!v3compteur +1`. Les
arguments sont séparés par des espaces. Pour tester un événement
ou un argument contenant des espaces, utilise `--try --request`.

Essaie deux incréments dans `#workshop`, puis lis la valeur sur
`#club`. Le compteur demande les capacités `irc.reply` et
`storage.kv`. Son stockage d’atelier commence vide à chaque session.

```bash
dialogue=$(mktemp -d)
perl tools/plugin_v3_workshop.pl --chat counter-v3 \
  --directory plugins/examples-v3 --grant irc.reply --grant storage.kv \
  --record "$dialogue/compteur.json"
```

```text
!v3compteur +1
!v3compteur +1
:channel #club
!v3compteur
:channel #workshop
:mode observe
!v3compteur +1
:mode on
!v3compteur
:quit
```

Les valeurs publiques doivent être 1, 2, 0, puis 2. La commande en
`observe` reste silencieuse et le compteur ne change pas. `:quit`
ou la fin de l’entrée enregistre les commandes dans leur ordre
d’exécution. Tu peux aussi fournir les lignes à la console sur son
entrée standard pour refaire la démonstration.

Relis les réponses capturées avant d’en faire une régression.

```bash
perl tools/plugin_v3_workshop.pl --test counter-v3 \
  --directory plugins/examples-v3 --grant irc.reply --grant storage.kv \
  --fixture "$dialogue/compteur.json"
```

Les cinq étapes doivent réussir depuis un nouvel atelier. Les réglages
`:mode` et `:config` s’appliquent au canal courant. `:config {}`
revient aux valeurs par défaut du manifeste. L’[atelier Brise-glace][chat-lab]
montre la même démarche en Perl, Python ou Tcl, avec un NOTICE privé.

## Préparer puis inspecter un paquet

La [boîte à outils](SCRIPT_DEVELOPER_TOOLKIT_FR.md) regroupe les parcours
Perl, Python et Tcl. `--list-templates` donne les modèles, leurs
langages et les capacités demandées. Le modèle `https` génère un
manifeste avec une URL publique d’exemple, un script et un scénario de
cinq étapes.

Ajoute `--verify` à `--create` pour rejouer immédiatement le scénario
généré avec les capacités du modèle. Après une modification, relance
`--test` avec les capacités explicites comme dans l’exemple ci-dessous.

```bash
perl tools/plugin_v3_workshop.pl --create status-check-v3 \
  --template https --language python --command status_check
perl tools/plugin_v3_workshop.pl --inspect status-check-v3
perl tools/plugin_v3_workshop.pl --test status-check-v3 \
  --grant http.fetch --grant irc.reply
```

`--inspect` lit le manifeste, vérifie le chemin du fichier d’entrée et
résume les ressources déclarées. Utilise `--validate` pour tenter le
montage hors ligne, puis `--test` pour exécuter le scénario. L’option
`--directory` choisit le répertoire parent du paquet pour les quatre
opérations.

## Écrire une commande API v3 en Python ou Tcl

```bash
perl tools/plugin_v3_workshop.pl --create hello-python-v3 \
  --language python --command hello_python
perl tools/plugin_v3_workshop.pl --validate hello-python-v3 --grant irc.reply
perl tools/plugin_v3_workshop.pl --test hello-python-v3 --grant irc.reply
```

Le paquet contient `plugin.json`, `lib/greeting.py`, `workshop.test.json` et un
README avec les commandes de chargement et de retrait. Pour Tcl, utilise `--language tcl` et
modifie `lib/greeting.tcl`. L’exemple Tcl utilise `tclsh` et les modules
`json` et `json::write` de Tcllib. L’exemple Python utilise `python3` et sa
bibliothèque standard. `--validate` vérifie le montage et les collisions hors
ligne. `--test` lance la commande et vérifie ses réponses dans une instance
isolée.

Sur l’instance de développement, charge le paquet depuis la Partyline en tant
qu’Owner et active-le sur le canal voulu.

```text
.plugins loadv3 hello-python-v3 irc.reply
.plugins policy hello-python-v3 #test on
.plugins enable hello-python-v3
```

Dans `#test`, `!hello_python Élodie` affiche `Bonjour, Élodie!`. Pour observer
l’exécution sans publier de message, sélectionne `observe`. Les canaux sans
politique restent à `off`. Le [contrat API v3](PLUGIN_API_V3.md#python-and-tcl-command-packages)
décrit le contexte, la réponse et les limites du processus.

## Tester une commande API v3 hors ligne

`--test NAME` lit `workshop.test.json` dans le répertoire du paquet, ou le
fichier fourni par `--fixture FILE`. Tu peux utiliser un fichier explicite pour
tester un paquet Perl, Python ou Tcl déjà créé. Le test exécute le code local de
confiance avec les permissions du compte qui lance l’atelier.

```json
{
  "steps": [
    {
      "command": "hello_python",
      "data": {"channel": "#atelier", "args": ["Élodie"]},
      "config": {"greeting": "Salut"},
      "replies": [["PRIVMSG", "#atelier", "Salut, Élodie!"]]
    },
    {"command": "hello_python", "mode": "observe", "replies": []},
    {"command": "hello_python", "mode": "off", "replies": []}
  ]
}
```

Les commandes publiques et leurs alias sont acceptés. Les valeurs par défaut
sont `on`, `#workshop`, `Pablo` et aucun argument. Chaque étape
applique sa propre politique et ses propres réglages typés. L’atelier compare
les messages dans l’ordre par triplets `[verbe, cible, texte]`. Un `reply`
donne un `PRIVMSG` vers le canal, un `notice` donne un `NOTICE` vers le nick.
Accorde les capacités correspondantes avec `--grant irc.reply` ou
`--grant irc.notice` si le paquet les déclare. Un échec indique l’étape et
l’erreur d’exécution, ou les réponses attendues et capturées. Quand le plugin
est activé, une étape `observe` exécute la commande sans réponse et une étape
`off` reste inactive.

Pour une commande réservée à un rôle, ajoute `caller` et utilise
`"expect": "denied"` dans les scénarios qui doivent être refusés.

```json
{
  "steps": [
    {
      "command": "master_greet",
      "caller": {"role": "Owner", "authenticated": false},
      "expect": "denied",
      "replies": []
    },
    {
      "command": "master_greet",
      "caller": {"role": "Master", "authenticated": true},
      "replies": [["PRIVMSG", "#workshop", "Bonjour, Pablo!"]]
    }
  ]
}
```

Sans `caller`, l’atelier simule un invité. Les rôles `Owner`, `Master`,
`Administrator` et `User` suivent l’ordre de la base standard. Chaque étape
repart avec sa propre identité simulée. Le registre contrôle la permission et
l’atelier vérifie le refus effectif, y compris en mode `observe`.
Ces scénarios couvrent les rôles globaux avec des utilisateurs simulés.

## Rejouer une commande et créer un scénario

`--try` essaie une commande publique ou un événement de canal. Il
utilise le même runtime que `--test`. Pour une commande, commence par
ses arguments. Répète `--arg`
pour chaque argument, dans l’ordre.

```bash
perl tools/plugin_v3_workshop.pl --try lune-tcl-v3 --command lune \
  --arg demain --grant irc.reply --grant irc.notice
```

Pour renseigner `data.channel`, `data.nick`, `config` ou un `caller`
de test, passe un objet JSON avec `--request fichier.json`. Le tiret
`-` lit cet objet depuis l’entrée standard. Les champs sont ceux d’une
étape de commande avant l’ajout de ses assertions.

Essaie une réponse HTTPS simulée en partant de la sonde Python.

```bash
perl tools/plugin_v3_workshop.pl --try http-probe-python-v3 \
  --directory plugins/examples-v3/http-check \
  --grant http.fetch --grant irc.reply --request - <<'JSON'
{
  "command": "httpcheck_python",
  "data": {"channel": "#atelier", "nick": "Léa"},
  "http_response": {"status": 200, "body": "Contact: https://example.org\n"}
}
JSON
```

| Dans le résultat | Ce que tu peux vérifier |
| --- | --- |
| `outcome` | `ran` indique une exécution réussie, `denied` un refus d’accès et `off` une politique qui empêche l’appel. Une erreur de script est signalée par un code de sortie non nul. |
| `http_requests` | Nombre d’appels au service HTTPS simulé. Le paquet peut exploiter le corps fourni dans `http_response`. |
| `step` | L’objet à relire avant de l’ajouter à `steps` dans un scénario. Il inclut les messages capturés et `expect: "denied"` si l’appel a été refusé. |

L’exemple donne `ran`, un appel HTTPS simulé et un `PRIVMSG` dans
`#atelier` avec `HTTPS 200` et `Contact OK`. Ajoute `"mode": "observe"`
à l’objet pour vérifier que l’appel peut réussir avec `replies: []`.
En mode `off`, la sortie indique `off` et zéro appel HTTPS. L’étape
rendue retire une réponse simulée restée inutilisée.

Après avoir relu `step`, ajoute-le à un scénario existant ou utilise
`--record fichier.test.json` pendant l’essai pour créer un scénario d’une
étape. L’atelier refuse toute destination déjà présente. Rejoue le
fichier avec `--test --fixture fichier.test.json` et les mêmes capacités.

L’atelier simule IRC et le service HTTPS géré. Il exécute du code local
de confiance, donc un script qui lance lui-même une requête réseau a
besoin de sa propre simulation ou d’un cas qui évite l’appel. Pour les
séquences, les tâches et le stockage, utilise les scénarios `--test`.

### Simuler une arrivée et enregistrer le résultat

Avec `--request`, choisis `command` ou `event` à la racine du JSON.
Pour un événement, `version` vaut `1` par défaut. Le paquet doit déclarer
l’événement et recevoir `events.subscribe`. Le handler utilise les
champs de `data`, ici le nom du canal et le pseudo. `config.greeting`
teste le message personnalisé du canal.

```bash
atelier=$(mktemp -d)
essai="$atelier/arrivee.test.json"
perl tools/plugin_v3_workshop.pl --try join-notice-tcl-v3 \
  --directory plugins/examples-v3/join-notice \
  --grant events.subscribe --grant irc.notice --record "$essai" --request - <<'JSON'
{
  "event": "irc.channel.join",
  "mode": "on",
  "data": {"channel": "#atelier", "nick": "Élodie"},
  "config": {"greeting": "Salut"}
}
JSON
cat -- "$essai"
```

Le handler renvoie `["NOTICE", "Élodie", "Salut, Élodie !"]`, placé
dans le tableau `replies` du fichier. Relis le message avant de faire
du scénario un test de référence.

```bash
perl tools/plugin_v3_workshop.pl --test join-notice-tcl-v3 \
  --directory plugins/examples-v3/join-notice \
  --grant events.subscribe --grant irc.notice --fixture "$essai"
```

Attends une étape réussie. Dans un nouveau fichier, essaie `observe`
pour obtenir `ran` et `replies: []`, puis `off` pour voir un événement
bloqué par la politique. `self-event` indique un PART ou un KICK du bot
filtré par le runtime des scripts externes. Dans le catalogue des
exemples, `join-notice-python-v3` accepte la même entrée.

## Repérer et rejouer les étapes d’un scénario

Dans un scénario long, `--list-steps` affiche les numéros utilisés par
les diagnostics, le type d’étape et sa commande, son événement ou sa
tâche. Pour un `event_batch`, il indique le nombre d’actions. Cette
lecture du JSON se fait sans charger le paquet. Utilise `--directory`
et `--fixture` comme avec `--test`.

```bash
directory=plugins/examples-v3
scenario="$directory/channel-observer-v3/restart.test.json"
perl tools/plugin_v3_workshop.pl --list-steps channel-observer-v3 \
  --directory "$directory" --fixture "$scenario"
```

Le scénario contient dix étapes. L’événement JOIN est à l’étape 3,
la tâche `pulse` à l’étape 5 et le redémarrage simulé à l’étape 6.
Pour examiner ce qui se passe jusqu’au redémarrage, utilise
`--through 6`. L’atelier exécute et vérifie les étapes 1 à 6 dans le
même environnement de test, ce qui conserve les écritures et la
configuration qui précèdent le redémarrage.

```bash
grants=(--grant events.subscribe --grant irc.reply --grant irc.channel_message
        --grant scheduler.jobs --grant storage.kv)
perl tools/plugin_v3_workshop.pl --test channel-observer-v3 \
  --directory "$directory" --fixture "$scenario" --through 6 "${grants[@]}"
```

La sortie indique `steps 1-6 of 10`. L’étape 6 vérifie les valeurs
`Café` et `Thé` après redémarrage. Si le test échoue à `Step 7`,
compare `--through 6` et `--through 7`. Le premier résultat qui échoue
montre à quelle étape une assertion diverge. Les actions d’un lot
forment une seule étape pour `--through`. Un diagnostic `Step 2.4`
désigne la quatrième action de l’étape 2. Une fois la correction
vérifiée, relance le scénario entier avec la même commande en retirant
`--through`.

## Conserver le rapport d’un test

`--test --report FICHIER` écrit un compte rendu JSON, y compris si une
assertion échoue. Le fichier du rapport doit être neuf. Le Workshop
conserve le diagnostic et le code de sortie de l’exécution.

```bash
rapport=$(mktemp -d)/lune.json
perl tools/plugin_v3_workshop.pl --test lune-tcl-v3 --through 2 \
  --grant irc.reply --grant irc.notice --report "$rapport"
cat -- "$rapport"
```

Le scénario de Lune contient quatre étapes. Le rapport en sélectionne
deux et capture les notices IRC de `lune` et `moon`.

| Champ | Ce qu’il contient |
| --- | --- |
| `version`, `package`, `status` | La version du format, le nom du paquet et le résultat global `passed` ou `failed`. |
| `total_steps`, `selected_steps` | La taille du scénario lu et le nombre choisi avec `--through`, ou toutes les étapes par défaut. Les compteurs apparaissent une fois ces informations validées. |
| `steps` | Les étapes tentées avec leur numéro, leur type lorsqu’il est identifiable et leur résultat. `expected_replies` et `captured_replies` donnent les triplets IRC attendus et reçus. |
| `error` | Le diagnostic du Workshop en cas d’échec. Si la préparation échoue, `steps` peut être vide. |

En CI, conserve le JSON parmi les fichiers de l’exécution même quand le
test échoue. Par exemple, ce bloc affiche le rapport et transmet le code
du test. Le chemin parent doit être accessible en écriture.

```bash
rapport=$(mktemp -d)/workshop.json
code=0
perl tools/plugin_v3_workshop.pl --test lune-tcl-v3 \
  --grant irc.reply --grant irc.notice --report "$rapport" || code=$?
if test -f "$rapport"; then
  cat -- "$rapport"
fi
exit "$code"
```

`--fixture` désigne le scénario à tester et `--report` écrit le résultat
de son exécution. Relis les réponses capturées avant de partager un rapport.

## Tester les événements API v3 d’un canal

### Créer un plugin à partir d’un modèle d’événement

Depuis la racine du dépôt, liste les modèles et les capacités à accorder
avec `perl tools/plugin_v3_workshop.pl --list-templates`. Les quatre
modèles d’événement utilisent Python par défaut. Ajoute `--language tcl`
pour générer la variante Tcl.

| Modèle | Ce que fait l’exemple | Capacités à accorder |
| --- | --- | --- |
| `join` | Accueille en NOTICE un pseudo qui arrive | `events.subscribe`, `irc.notice` |
| `part` | Signale le départ d’un pseudo surveillé | `events.subscribe`, `irc.reply` |
| `topic` | Signale qu’un texte manque dans le sujet du canal | `events.subscribe`, `irc.reply` |
| `kick` | Signale l’exclusion d’un pseudo surveillé | `events.subscribe`, `irc.reply` |

```bash
perl tools/plugin_v3_workshop.pl --create veille-sujet-v3 --template topic --language tcl
perl tools/plugin_v3_workshop.pl --validate veille-sujet-v3 --grant events.subscribe --grant irc.reply
perl tools/plugin_v3_workshop.pl --test veille-sujet-v3 --grant events.subscribe --grant irc.reply
```

Le paquet démarre désactivé. Son `README.md` donne les commandes
de validation et d’essai sur un canal de développement. Modifie le
gestionnaire dans `lib/` et les réponses attendues dans
`workshop.test.json`, puis relance `--test`. Pour travailler dans un autre
répertoire, ajoute le même `--directory` aux trois commandes.

### Écrire un scénario d’événement

`--test` accepte une étape `event` entre deux étapes `command`. Le nom et
la version de l’événement doivent figurer dans le manifeste du paquet.
Accorde `--grant events.subscribe` pour monter l’abonnement. Le même
paquet reçoit les événements et les commandes, ce qui permet de vérifier
l’état observé après un événement.

```json
{
  "steps": [
    {
      "event": "irc.channel.join",
      "version": 1,
      "data": {"nick": "Élodie", "is_self": false},
      "replies": []
    },
    {
      "command": "last_workshop_join",
      "replies": [["PRIVMSG", "#workshop", "Bonjour, Élodie [on]"]]
    }
  ]
}
```

La version par défaut vaut `1`, le canal `#workshop` et le nick `Pablo`.
Les champs de `data` suivent le [catalogue des événements](../plugins/API_V3_EVENTS.json).
L’atelier vérifie le passage par le bus, attend la fin du traitement, et
compare les messages capturés. En `observe`, le gestionnaire s’exécute,
avec les sorties filtrées par sa politique. En `off`, l’événement ne doit
pas entrer dans la file. Une erreur de gestionnaire échoue même avec
`"replies": []`. Cette recette couvre les événements rattachés à un canal
dans les paquets Perl natifs.

```bash
perl tools/plugin_v3_workshop.pl --test channel-observer-v3 \
  --directory plugins/examples-v3 --grant events.subscribe --grant irc.reply
```

### Accueillir un pseudo en NOTICE avec Python ou Tcl

Depuis la racine du dépôt, génère un paquet de bienvenue avec le modèle
`join`. L’exemple choisit Python. Pour Tcl, passe `--language tcl` à la
création.

```bash
perl tools/plugin_v3_workshop.pl --create accueil-v3 --template join --language python
perl tools/plugin_v3_workshop.pl --validate accueil-v3 --grant events.subscribe --grant irc.notice
perl tools/plugin_v3_workshop.pl --test accueil-v3 --grant events.subscribe --grant irc.notice
```

Le paquet `plugins/accueil-v3` contient le code dans `lib/welcome.py` ou
`lib/welcome.tcl`, son manifeste, son propre `workshop.test.json` et un
README pour l’essai sur un canal de développement. `--validate` doit
afficher `events: 1/1 mounted`. `--test` exécute les dix étapes, dont
deux accueils avec des réglages différents et le silence en `observe`.
Tu peux ajouter `--directory` aux trois commandes pour travailler dans
un répertoire distinct.

Le manifeste déclare `irc.channel.join` version 1. Dans le script, lis
`data.nick` pour savoir à qui répondre et `data.config.greeting` pour le
texte configuré sur le canal. Si `data.is_self` vaut `1`, renvoie
`"actions": []` pour ignorer l’arrivée de Mediabot lui-même. Une action
`notice` contient uniquement son type et son texte. Mediabot détermine
le destinataire à partir du JOIN.

Tu peux aussi exécuter directement les [deux exemples
du dépôt](../plugins/examples-v3/join-notice/).

```bash
for language in python tcl; do
  perl tools/plugin_v3_workshop.pl --test "join-notice-$language-v3" \
    --directory plugins/examples-v3/join-notice \
    --fixture plugins/examples-v3/join-notice/workshop.test.json \
    --grant events.subscribe --grant irc.notice || exit
done
```

Dans le scénario, modifie le réglage `greeting` et le texte du NOTICE
attendu dans l’étape du second canal. Relance le test pour contrôler
ton message et vérifier que le premier canal conserve son accueil.

### Repérer le départ d’un pseudo avec Python ou Tcl

Les [exemples `part-watch`](../plugins/examples-v3/part-watch/) déclarent
`irc.channel.part` version 1. Le script compare le pseudo reçu à
`data.config.watch_nick` et renvoie un `reply` uniquement en cas de
correspondance exacte. Le canal reçoit alors le message. Le motif éventuel
du PART reste dans le bot. Quand Mediabot quitte le canal lui-même, le
gestionnaire ne se lance pas.

```bash
for language in python tcl; do
  perl tools/plugin_v3_workshop.pl --test "part-watch-$language-v3" \
    --directory plugins/examples-v3/part-watch \
    --fixture plugins/examples-v3/part-watch/workshop.test.json \
    --grant events.subscribe --grant irc.reply || exit
done
```

Le scénario surveille `Relay` sur un canal et `Élodie` sur l’autre.
Pour essayer tes propres pseudos hors ligne, modifie le réglage
`watch_nick` et les réponses attendues dans le scénario.

### Vérifier le texte du sujet avec Python ou Tcl

Les [exemples `topic-watch`](../plugins/examples-v3/topic-watch/) écoutent
`irc.channel.topic` version 1. Le script lit `data.topic` et recherche
le texte exact de `data.config.required_text`. Si le texte manque, une
action `reply` publie un rappel dans le canal. Le script ignore les
changements faits par Mediabot. Pour simuler un effacement, passe
`"topic": ""` dans les données de l’étape.

```bash
for language in python tcl; do
  perl tools/plugin_v3_workshop.pl --test "topic-watch-$language-v3" \
    --directory plugins/examples-v3/topic-watch \
    --fixture plugins/examples-v3/topic-watch/workshop.test.json \
    --grant events.subscribe --grant irc.reply || exit
done
```

Le scénario attend `Règles` sur un canal et `État` sur un autre. Modifie
ces valeurs et les réponses attendues pour tester tes propres sujets.

### Rejouer une rafale sur plusieurs canaux

Une étape `event_batch` exécute jusqu’à 64 actions. À la fin du lot,
l’atelier traite la file et attend la fin des scripts.
Une action `policy` fixe le mode d’un canal et peut
modifier son `config`. Le mode par défaut est `on`. Une action `event`
accepte `version` et `data`, et utilise la politique du canal à cet instant.
Les politiques restent en vigueur entre les lots.

Dans le [scénario TOPIC partagé](../plugins/examples-v3/topic-watch/event-batch.test.json),
le nouveau réglage de `#salon` retire son ancien événement de la file.
`#atelier` répond avec son propre réglage. Le lot suivant vérifie que
`#salon` répond avec le nouveau texte attendu. Quand la file présente
l’autre événement, l’interpréteur est encore occupé. L’atelier vérifie le
refus `package_busy`.

| Champ du lot | Ce que l’atelier vérifie |
| --- | --- |
| `completed` | Nombre de gestionnaires de commandes et d’événements terminés avec succès. Obligatoire, y compris si aucun message IRC n’est attendu. |
| `dropped` | Nombre d’événements refusés à l’entrée parce que la file est pleine. Un retrait dû à un changement de politique ne modifie pas ce compteur. Vaut 0 par défaut. |
| `package_busy` | Nombre de demandes refusées parce qu’un interpréteur du paquet tourne déjà. Vaut 0 par défaut. |
| `replies` | Liste exacte et ordonnée des messages IRC capturés. Utilise `[]` si le lot reste silencieux. |

Chaque action `event` peut aussi préciser `expect` pour vérifier son
résultat au moment de la publication.

| Valeur | Résultat attendu |
| --- | --- |
| `queued` | L’événement entre dans la file. |
| `dropped` | La file est pleine et son compteur de rejets augmente. |
| `ignored` | L’événement est filtré, par exemple sur un canal en mode `off`. |

Un événement `queued` peut ensuite être invalidé par une modification
de politique. Le scénario TOPIC vérifie ainsi la mise en file sur
`#salon` et la livraison finale sur `#atelier`. En cas d’écart, l’atelier
indique le numéro précis de l’action.

```bash
for language in python tcl; do
  perl tools/plugin_v3_workshop.pl --test "topic-watch-$language-v3" \
    --directory plugins/examples-v3/topic-watch \
    --fixture plugins/examples-v3/topic-watch/event-batch.test.json \
    --grant events.subscribe --grant irc.reply || exit
done
```

Pour un paquet Python ou Tcl, deux actions simulent un changement de
connexion ou de présence du bot pendant un lot.

| Action | Effet |
| --- | --- |
| `{"part": "#salon"}` | Mediabot quitte ce canal. Le traitement des événements des autres canaux continue. |
| `{"disconnect": true}` | Mediabot perd sa présence sur tous les canaux. |

L’événement suivant simule la connexion et l’entrée du bot sur son canal
si nécessaire. Les événements déjà en file pour une ancienne présence
sont écartés avant de lancer l’interpréteur. Les actions modifient l’état
IRC simulé de Mediabot. Pour rejouer le départ d’un autre pseudo, utilise
une action `event` avec `irc.channel.part`.

Le scénario TOPIC vérifie aussi qu’après un départ suivi d’un retour,
`#salon` répond au nouveau changement de sujet, et qu’après une
déconnexion seul le nouveau changement dans `#atelier` arrive au script.

#### Modifier le contexte pendant l’exécution

Dans un lot Python ou Tcl, place `{"start_event": true}` après un événement
mis en file. Cette action exige un seul événement en attente et un
interpréteur libre. Elle lance le script par la file normale, puis rend
la main au scénario avant la lecture de sa réponse.

Dans le scénario TOPIC, `disconnect` après `start_event` laisse le
gestionnaire terminer avec `"completed": 1`. Sa réponse IRC est bloquée
et `"replies": []`. Une modification de politique sur le canal d’origine
annule le gestionnaire, avec `"completed": 0`. La modification d’un
autre canal laisse la réponse arriver.

#### Appeler une commande dans le même lot

Une action `command` appelle une commande publique déclarée par le paquet.
Elle accepte les mêmes champs `data` et `caller` qu’une étape de commande.
Le lot utilise l’abonnement monté avec `events.subscribe`. Utilise une
action `policy` pour activer le canal ou modifier ses réglages avant
l’appel. L’atelier compare les réponses à la fin du lot.

Avec `channel-observer-v3`, ce lot lit le dernier JOIN avant de traiter
l’arrivée d’Ada. Une étape de commande suivante peut vérifier le nouvel
état du plugin.

```json
{
  "event_batch": [
    {"policy": "#workshop"},
    {"event": "irc.channel.join", "data": {"nick": "Ada"}},
    {"command": "last_workshop_join", "expect": "accepted"}
  ],
  "completed": 2,
  "replies": [["PRIVMSG", "#workshop", "Aucune arrivée observée."]]
}
```

Pour un paquet Python ou Tcl, place une commande après `start_event`
pour tester le créneau partagé. Avec un événement déjà lancé, attends
`"package_busy": 1` et la réponse de l’événement. Tu peux aussi appeler
une commande puis simuler `disconnect` avant la fin du lot pour vérifier le
blocage de sa réponse.

Chaque action `command` du lot peut vérifier son résultat immédiat avec
`expect`.

| Valeur | Résultat attendu |
| --- | --- |
| `accepted` | L’interpréteur Python ou Tcl démarre, ou le gestionnaire Perl se termine dans le même tour. |
| `denied` | Le contrôle des droits refuse l’appelant. |
| `package_busy` | L’appelant est autorisé et un autre script du paquet occupe déjà l’interpréteur. |

Utilise `"expect": "package_busy"` sur la commande concurrente et
`"package_busy": 1` sur le lot pour vérifier le motif à cet appel et le
total. L’atelier indique l’action en cause si le résultat diffère.
`completed` et `replies` vérifient ensuite la fin du traitement.

#### Attendre le traitement avant de continuer

Insère `{"drain": true}` pour traiter la file et attendre l’interpréteur
avant l’action suivante. La file applique ses règles habituelles
d’admission. Les compteurs et les réponses IRC restent cumulés pour
tout le lot.

Par exemple, lance un événement avec `start_event`, puis invoque une
commande avec `"expect": "package_busy"`. Après `drain`, rejoue cette
commande avec `"expect": "accepted"`. Le scénario TOPIC utilise aussi
`drain` pour vérifier deux réponses successives sur deux canaux.

#### Vérifier le résultat en cours de lot

Une action `checkpoint` contrôle les compteurs et les réponses déjà
capturés depuis le début du lot. Choisis au moins un champ parmi
`completed`, `dropped`, `package_busy` et `replies`.

Par exemple, place `{"checkpoint": {"completed": 0, "replies": []}}`
après la mise en file d’un événement. Le point de contrôle garde la
boucle en pause. Après `drain`, ajoute un autre point de contrôle
pour vérifier la réponse obtenue. Les assertions finales restent
cumulées pour tout le lot.

### Repérer l’exclusion d’un pseudo avec Python ou Tcl

Les [exemples `kick-watch`](../plugins/examples-v3/kick-watch/) écoutent
`irc.channel.kick` version 1. Le script compare le pseudo exclu,
`data.kicked`, au réglage `watch_nick`. En cas de correspondance exacte,
il indique dans le canal quel pseudo a donné le KICK, via `data.nick`.
Le motif reste dans Mediabot. Si le bot donne ou reçoit le KICK,
l’événement ne lance pas de script.

```bash
for language in python tcl; do
  perl tools/plugin_v3_workshop.pl --test "kick-watch-$language-v3" \
    --directory plugins/examples-v3/kick-watch \
    --fixture plugins/examples-v3/kick-watch/workshop.test.json \
    --grant events.subscribe --grant irc.reply || exit
done
```

Le scénario surveille `Relay` et `Élodie` sur deux canaux. Tu peux modifier
`watch_nick` et les réponses attendues pour essayer avec tes propres pseudos.

## Tester une tâche planifiée API v3

Une étape `job` déclenche une échéance de la tâche périodique déclarée
dans le manifeste. Accorde `scheduler.jobs` pour enregistrer la tâche et
`irc.channel_message` si elle publie un message. L’atelier pilote l’échéance
hors ligne, sans attendre l’intervalle réel. Les étapes de commande et
d’événement peuvent précéder ou suivre l’échéance dans la même instance.

```json
{
  "steps": [
    {
      "job": "pulse",
      "channels": {
        "#atelier": {"mode": "on", "config": {"greeting": "Salut"}},
        "#observation": {"mode": "observe"},
        "#eteint": {"mode": "off"}
      },
      "replies": [["PRIVMSG", "#atelier", "Salut, passage 1"]]
    }
  ]
}
```

`channels` remplace les politiques de canal pour cette étape. Le mode par
défaut vaut `on`. Un objet vide vérifie une échéance sans canal actif. En
`observe`, la tâche s’exécute sans publier de message. En `off`, le canal
ne reçoit aucune exécution de cette tâche. L’atelier vérifie le passage par
l’ordonnanceur, le nombre d’exécutions et les messages capturés dans l’ordre.

```bash
perl tools/plugin_v3_workshop.pl --test channel-observer-v3 \
  --directory plugins/examples-v3 \
  --fixture plugins/examples-v3/channel-observer-v3/jobs.test.json \
  --grant events.subscribe --grant irc.reply --grant scheduler.jobs --grant irc.channel_message
```

## Vérifier le stockage d’un plugin API v3

Accorde `--grant storage.kv` si le plugin déclare cette capacité. Chaque
lancement de l’atelier part d’un répertoire temporaire vide. Les étapes d’un
même scénario partagent ce répertoire et passent par les dépôts habituels.

Le champ facultatif `storage` vérifie l’état sur disque après une commande,
un événement ou une tâche. `global` désigne les données du plugin,
`channels` les données de chaque canal indiqué. Chaque état contient la
révision entière et toutes les valeurs attendues, sous forme de chaînes.
Un état absent correspond à la révision `0` et à un objet `values` vide.

```json
{
  "steps": [
    {
      "command": "workshop_remember",
      "data": {"args": ["channel", "Café"]},
      "replies": [],
      "storage": {
        "channels": {"#workshop": {"revision": 1, "values": {"note": "Café"}}},
        "global": {"revision": 0, "values": {}}
      }
    }
  ]
}
```

Le scénario fourni vérifie aussi deux canaux indépendants, les noms
équivalents en IRC et l’absence de modification en mode `observe` ou `off`.

```bash
perl tools/plugin_v3_workshop.pl --test channel-observer-v3 \
  --directory plugins/examples-v3 \
  --fixture plugins/examples-v3/channel-observer-v3/storage.test.json \
  --grant storage.kv
```

## Simuler le redémarrage d’un plugin API v3

Ajoute une étape `"restart": true` après avoir produit l’état à tester.
L’atelier sauvegarde sur disque l’activation du plugin, ses capacités
accordées et ses politiques de canal, puis le décharge et le restaure via
le mécanisme normal de démarrage. Il compare l’état restauré à l’état
sauvegardé. Les étapes suivantes s’exécutent dans l’instance rechargée et
gardent le même répertoire temporaire.

```json
{
  "restart": true,
  "replies": [],
  "storage": {"global": {"revision": 1, "values": {"note": "Café"}}}
}
```

`storage` reste facultatif et utilise les mêmes assertions que pour les
autres étapes. L’exemple vérifie que les données globales et par canal
traversent le redémarrage, que la mémoire du plugin repart à vide et que
les commandes, événements et tâches fonctionnent après restauration.

```bash
perl tools/plugin_v3_workshop.pl --test channel-observer-v3 \
  --directory plugins/examples-v3 \
  --fixture plugins/examples-v3/channel-observer-v3/restart.test.json \
  --grant events.subscribe --grant irc.reply --grant scheduler.jobs \
  --grant irc.channel_message --grant storage.kv
```

## Désactiver et réactiver un plugin API v3

Insère une étape `lifecycle` avec l’action `disable` ou `enable` pour
exercer le cycle de vie du paquet chargé dans le scénario.

```json
{"lifecycle": "disable", "replies": []}
```

Le gestionnaire appelle les hooks `stop` et `start` lorsque le paquet les
définit et que son état change. Pendant la désactivation, l’atelier vérifie
que les commandes ne s’exécutent pas, que les événements n’entrent pas en
file et que la tâche testée reste arrêtée, même sur un canal en mode `on`.
Une commande peut déclarer explicitement `"expect": "disabled"`. La réactivation
reprend avec la même instance du plugin. Une étape `restart` propage aussi
l’état désactivé à l’instance rechargée.

L’exemple vérifie la mémoire des arrivées, le stockage par canal, la reprise
des événements et la continuité de la séquence de la tâche périodique.

```bash
perl tools/plugin_v3_workshop.pl --test channel-observer-v3 \
  --directory plugins/examples-v3 \
  --fixture plugins/examples-v3/channel-observer-v3/lifecycle.test.json \
  --grant events.subscribe --grant irc.reply --grant scheduler.jobs \
  --grant irc.channel_message --grant storage.kv
```

## Vérifier une erreur attendue et la reprise du plugin

Ajoute `failure.contains` à une étape de commande, d’événement ou de tâche.
L’atelier exige exactement un nouvel échec inscrit dans le registre du
plugin pour la ressource et le canal de l’étape. Il cherche le fragment
littéral dans le diagnostic de cet échec.

```json
{
  "command": "workshop_remember",
  "data": {"channel": "#atelier", "args": ["unknown", "Café"]},
  "failure": {"contains": "Expected a global or channel value"},
  "replies": []
}
```

Pour une tâche, indique aussi `failure.channel` pour identifier le canal en
échec. Les autres canaux actifs de ce même passage doivent réussir. L’erreur
doit provenir d’une exécution en mode `on` ou `observe`. Une erreur absente,
différente ou supplémentaire fait échouer le scénario. L’atelier vérifie
toujours les réponses et les assertions de stockage de l’étape.

Le scénario fourni enregistre une note, vérifie qu’une commande invalide
la laisse intacte, puis enregistre une nouvelle valeur sur le même canal.

```bash
perl tools/plugin_v3_workshop.pl --test channel-observer-v3 \
  --directory plugins/examples-v3 \
  --fixture plugins/examples-v3/channel-observer-v3/failures.test.json \
  --grant storage.kv
```

## Écrire et tester un script API v2 en Perl, Python ou Tcl

Le [tutoriel du premier script](WRITE_A_MEDIABOT_SCRIPT.md) présente le
code complet dans les trois langages, de la génération à l’essai sur IRC.

Depuis le dépôt, choisis un langage et un nom de commande libre. Ce parcours
utilise `perl` et `JSON::PP`, `python3` et sa bibliothèque standard, ou `tclsh`
avec les modules `json` et `json::write` de Tcllib.

```bash
perl tools/plugin_v3_workshop.pl --create-script welcome-python \
  --language python --command welcome_python
perl tools/plugin_v3_workshop.pl --test-script welcome-python/welcome-python.py
```

Le générateur crée le script, son manifeste `<script>.manifest.json`, son test
`<script>.test.json` et un README dans `plugins/scripts/welcome-python/`. Pour
une version Perl, utilise `--language perl` et l’extension `.pl`. Pour Tcl,
utilise `--language tcl` et `.tcl`. `--directory DIR` choisit un autre répertoire
racine pour la génération et le test.

Modifie la logique du script, puis ajuste les étapes du test. `--fixture FILE`
sélectionne un autre fichier de test. Chaque étape exécute une commande publique
de niveau `0` ou émet un événement déclaré dans le manifeste. L’atelier compare
les messages IRC capturés, dans l’ordre, par triplet `[verbe, cible, texte]`.

```json
{
  "steps": [
    {
      "command": "welcome_python",
      "data": {"args": ["Élodie"]},
      "replies": [["PRIVMSG", "#workshop", "Bonjour, Élodie!"]]
    }
  ]
}
```

Le nick de test est `Pablo` et le canal `#workshop` par défaut. Pour un événement,
remplace `command` par `event` et ajoute les données utiles à `data`. Une étape
qui doit rester silencieuse déclare `"replies": []`. Toutes les étapes d’un test
partagent un stockage temporaire. Tu peux donc faire écrire une valeur par un
événement et vérifier qu’une commande la relit. Chaque lancement repart avec
un stockage vide.

Le test exécute le script sous le compte qui lance l’atelier. Il utilise un
registre, un bus d’événements et un transport IRC de test avec le moteur d’actions
du bot. Réserve ce parcours au code local de confiance.

Après validation, un Owner peut charger le script sur l’instance de développement
avec `.plugins loadscript welcome-python/welcome-python.py` puis essayer
`!welcome_python Élodie` dans un canal de test. Cette commande charge le script
en actif. `.plugins unload welcome-python` le retire. Pour ajouter des événements
ou utiliser l’état persistant, consulte le [guide des scripts](../plugins/scripts/README.md)
et son [cookbook](../plugins/scripts/COOKBOOK.md).

## Écrire un module Perl natif

### Vérifier sans serveur IRC ou base

Depuis le dépôt, comme mediabot :

```bash
(
  set -Eeuo pipefail
  test "$(id -un)" = mediabot
  perl tools/plugin_v3_workshop.pl --check
)
```

Le contrôle génère un paquet dans un répertoire temporaire, le charge désactivé,
l'active sans salon, puis vérifie observe/on/off, l'isolation d'un autre salon,
stop, le démontage du registre et le refus d'un ancien callback après unload.
Les réponses sont capturées ; aucune connexion IRC, DB ou service n'est créée.
Ce résultat qualifie la mécanique locale, pas une activation en production.

### Créer son paquet

Sur le dépôt de développement, choisir un nom et une commande libres :

```bash
(
  set -Eeuo pipefail
  test "$(id -un)" = mediabot
  perl tools/plugin_v3_workshop.pl \
    --create welcome-v3 --command welcome_channel --directory plugins
)
```

Le répertoire doit être existant. Le générateur valide le manifeste avec les mêmes
règles que le chargeur avant de créer le paquet. Le nom de commande ordinaire peut
faire jusqu’à 24 caractères. Utiliser `--command` si le nom dérivé du paquet
dépasse cette limite. Les parents symlinks et les destinations existantes sont
refusés. Le générateur écrit `plugin.json`, `README.md`, `lib/Greeting.pm`
et `workshop.test.json`. La seule capacité est `irc.reply` et la configuration typée
`greeting` limite le texte à 160 caractères. Aucun timer, événement, HTTP,
stockage ou SQL n'est demandé. Remplacer le texte métier dans cette petite
surface, puis ajouter un test de comportement avant d'étendre les capacités.

### Valider le paquet après modification

Depuis le dépôt, avec les dépendances habituelles de Mediabot, indique le nom du
paquet et son répertoire parent.

```bash
perl tools/plugin_v3_workshop.pl --validate welcome-v3 \
  --directory plugins --grant irc.reply
```

Le chargeur API v3 vérifie le manifeste, instancie le paquet, vérifie les méthodes
déclarées et essaie de monter les commandes et alias dans le registre natif. Une
collision avec une commande intégrée ou une méthode manquante rend le contrôle
en échec. Le paquet reste désactivé et le contrôle le décharge à la fin. Le rapport
indique les ressources montées parmi celles déclarées. Pour tester le montage des
abonnements et des tâches, ajoute respectivement `--grant events.subscribe` et
`--grant scheduler.jobs` si le manifeste les demande.

Utilise cette commande avec du code Perl local de confiance. Le chargement
exécute le code du module et son constructeur dans un processus de test, avec un
registre, un bus d’événements et un planificateur en mémoire. Aucun service live
n’est connecté par l’atelier et aucune commande de plugin n’est invoquée. Garde
les tests de comportement du paquet pour vérifier ses réponses et ses traitements.

### Première activation supervisée

Owner dans la partyline de développement :

```text
.plugins loadv3 welcome-v3 irc.reply
.plugins policy welcome-v3 #test observe
.plugins enable welcome-v3
.plugins doctor welcome-v3
.plugins why welcome-v3 #test
```

Dans #test, `!welcome_channel` reste silencieux en observe. Puis choisir
explicitement `.plugins policy welcome-v3 #test on` et réessayer : une seule
salutation doit apparaître. Adapter le préfixe public réel de l'instance.
Un autre salon sans politique reste off. Une commande déjà réservée provoque
un refus du chargement ; le générateur n'écrase aucun handler.

### Retrait et erreurs

```text
.plugins policy welcome-v3 #test off
.plugins disable welcome-v3
.plugins unload welcome-v3
```

Vérifier le silence et l'absence de commande montée. Les erreurs restent
contenues par le runtime : `.plugins failures welcome-v3` et `.plugins doctor`
sont des observations ; elles ne réparent ni ne donnent de nouvelle permission.
Une erreur de chargement ne justifie pas un grant plus large. Ne supprimer le
répertoire que lorsque le paquet est déchargé et que ses modifications utiles
sont enregistrées. Ne pas écraser les paquets acceptés ni leur stockage.

Pour un exemple avec événements et job, lire plugins/hello-v3 ; pour l'adoption
réversible de commandes existantes, lire plugins/playful-v3. La documentation
complète des services et droits reste docs/PLUGIN_API_V3.md.

[chat-lab]: PLUGIN_ICEBREAKER_LAB_FR.md
