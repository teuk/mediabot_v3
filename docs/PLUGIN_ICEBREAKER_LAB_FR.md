# Atelier Brise-glace en Perl, Python ou Tcl

[Read in English][translation] · [Ton premier plugin][first]

Tu veux lancer une discussion sur ton canal ? `!briseglace` propose
une question. Avec `!briseglace games 2`, tu choisis la deuxième question
sur les jeux. Dans cet atelier, tu ajoutes le thème cinéma et tu
vérifies le résultat avant de l’essayer sur IRC.

## 1. Crée un plugin et fais-le parler

Pars de la racine d’un checkout Mediabot qui inclut MB1514. Il te faut
les [dépendances Perl de Mediabot][setup]. Pour Python, ajoute `python3`.
Pour Tcl, ajoute `tclsh` et les modules `json` et `json::write` de Tcllib
(paquets `tcl` et `tcllib` sous Debian). L’atelier exécute du code local
de confiance, avec un canal et un utilisateur simulés.

Pour essayer tout de suite la version Perl avec un espace de travail
créé automatiquement, lance cette commande depuis le dépôt.

```bash
perl tools/plugin_v3_workshop.pl --start mon-plugin-v3 --command briseglace
```

Pour suivre tout le tutoriel, utilise le bloc ci-dessous. Choisis
`perl`, `python` ou `tcl` à la première ligne et garde le même terminal.

```bash
language=python
atelier=$(mktemp -d)
atelier=$(cd "$atelier" && pwd -P)
package=briseglace-lab-v3
workshop=tools/plugin_v3_workshop.pl
perl "$workshop" --start "$package" --language "$language" \
  --command briseglace --directory "$atelier"
```

`--start` crée le paquet, affiche le fichier à modifier, vérifie le
scénario de départ et ouvre la console. À l’invite, tape ces trois lignes.

```text
!briseglace games 2
!briseglace help
:quit
```

Tu devrais voir les sorties ci-dessous, puis deux étapes rejouées avec
succès dans un atelier neuf. Le fichier `workshop.session.json` contient
ce premier dialogue.

```text
PRIVMSG #workshop | Which game world would you spend a weekend in?
NOTICE Pablo | Topics: games, music. Pick question 1 or 2.
```

Ouvre le dossier affiché par la commande `--start`.

| Fichier | Ce que tu y changes |
| --- | --- |
| `plugin.json` | Le nom, les commandes, les capacités et les réglages de canal. |
| Le fichier sous `lib/` | Le code qui choisit la réponse. |
| `workshop.test.json` | Les cas d’essai et les réponses attendues. |
| `workshop.session.json` | Le premier dialogue, à relire si tu veux en reprendre des étapes dans tes tests. |

Pour continuer dans le même dossier après une modification, reprends
la commande `--chat` affichée par l’atelier. L’étape suivante te fait
d’abord écrire le test d’une nouvelle question.

## 2. Écris le test de ta nouvelle question

Le modèle connaît deux thèmes, `games` et `music`. Ajoute un scénario
qui demande la deuxième question de `cinema`. Le nouveau fichier
constitue ton test ciblé.

```bash
cat > "$atelier/cinema.test.json" <<'JSON'
{
  "steps": [
    {
      "command": "briseglace",
      "data": {"args": ["cinema", "2"]},
      "replies": [["PRIVMSG", "#workshop", "Which film would you watch with the whole channel?"]]
    }
  ]
}
JSON
perl "$workshop" --test "$package" --fixture "$atelier/cinema.test.json" \
  --directory "$atelier" --grant irc.reply --grant irc.notice
```

L’échec `Step 1 reply mismatch` est attendu. `Expected` contient
ton triplet `PRIVMSG`. `Captured` montre le `NOTICE` d’aide, car
le gestionnaire ne connaît pas encore `cinema`.

## 3. Ajoute le thème dans ton langage

Ouvre le fichier de ton langage dans le dossier du plugin. Les trois
versions suivent le même chemin. Le gestionnaire lit les arguments,
choisit un thème et un numéro, puis demande une réponse publique ou
un NOTICE. En Perl, il passe par le contexte du plugin. En Python et
Tcl, il écrit une action JSON que Mediabot lit sur la sortie standard.

Ajoute les deux cartes avant l’entrée `music`. Chaque thème garde
deux questions. Le numéro en IRC commence à 1 et l’index de la liste à 0.

### Perl · `lib/Icebreaker.pm`

Le tableau associé à la clé `cinema` rejoint `%questions`.

```perl
    cinema => [
        'Which film line do you still quote?',
        'Which film would you watch with the whole channel?',
    ],
```

### Python · `lib/icebreaker.py`

Le dictionnaire `QUESTIONS` reçoit une clé de plus. Sa valeur est une liste
de deux chaînes.

```python
    "cinema": [
        "Which film line do you still quote?",
        "Which film would you watch with the whole channel?",
    ],
```

### Tcl · `lib/icebreaker.tcl`

La paire `cinema` suivie de sa liste rejoint `dict create`. Conserve
les antislashs en fin de ligne pour continuer cette instruction Tcl.

```tcl
        cinema [list \
            {Which film line do you still quote?} \
            {Which film would you watch with the whole channel?}] \
```

Relance le test ciblé de l’étape 2. Il doit passer. La liste des thèmes
dans l’aide a aussi changé. Dans le `workshop.test.json` généré, remplace
les trois occurrences de `Topics: games, music.` par
`Topics: cinema, games, music.` puis rejoue le scénario d’origine.

```bash
perl "$workshop" --test "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice
```

Les dix étapes doivent réussir. Tu as maintenant un test pour la nouvelle
question et les vérifications d’origine, dont les deux canaux qui
choisissent un thème différent et le silence en `observe` ou `off`.

## 4. Donne un thème par défaut à un canal

Sans argument, le gestionnaire lit `config.default_topic`. C’est
`plugin.json` qui définit la valeur par défaut et les choix permis.
Pour proposer `cinema` aux administrateurs de canal, mets à jour
`config_schema.default_topic.enum` dans le manifeste généré.

```json
"enum": ["music", "games", "cinema"]
```

Simule maintenant un canal qui choisit `cinema`, puis invoque la commande
sans argument. Le réglage simulé ne concerne que cette invocation.

```bash
perl "$workshop" --try "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice --request - <<'JSON'
{
  "command": "briseglace",
  "data": {"channel": "#cinema"},
  "config": {"default_topic": "cinema"}
}
JSON
```

Tu dois voir `["PRIVMSG", "#cinema", "Which film line do you still quote?"]`.
Pour en faire une régression, ajoute `--record "$atelier/cinema-default.test.json"`
à la commande `--try` et rejoue ce nouveau fichier avec `--test --fixture`.
Avant de le conserver, compare la réponse enregistrée à celle que tu voulais.

## 5. Joue une scène IRC, puis rejoue-la en test

La console `--chat` garde le plugin chargé pendant que tu changes de
canal, de pseudo ou de mode. Démarre-la avec le paquet modifié aux étapes
précédentes.

```bash
perl "$workshop" --chat "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice --record "$atelier/dialogue.test.json"
```

Tape ces lignes dans la console. `!` lance une commande du plugin. Les
lignes qui commencent par `:` règlent la simulation.

```text
:commands
!briseglace
:channel #cinema
:config {"default_topic":"cinema"}
:nick Nadia
!briseglace
!briseglace help
:mode observe
!briseglace
:channel #workshop
!briseglace music 2
:quit
```

Sur `#cinema`, tu dois voir un `PRIVMSG` avec la première carte de
cinéma et un `NOTICE` d’aide pour Nadia. En mode `observe`, la sortie
`(observe, ran; no reply)` indique que le gestionnaire s’est exécuté
en silence. De retour sur `#workshop`, la deuxième carte de musique
arrive normalement. Les montages et les réglages de la console sont
temporaires.

Ouvre `dialogue.test.json`. Chaque commande saisie donne une étape
avec son canal, son pseudo, son mode et ses réponses attendues, y
compris les silences. Vérifie que le dialogue observé correspond bien
au résultat voulu, puis rejoue-le.

```bash
perl "$workshop" --test "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice --fixture "$atelier/dialogue.test.json"
```

Tu dois obtenir cinq étapes validées. Pour préparer une autre version du
dialogue, utilise un nouveau chemin avec `--record`. Une session enregistrée
peut contenir jusqu’à 32 commandes et produire un fichier de 64 Kio au plus.

## 6. Essaie ton plugin sur un canal de développement

Vérifie le scénario du paquet et le dialogue que tu viens d’enregistrer.

```bash
perl "$workshop" --ready "$package" --directory "$atelier" --channel '#test' \
  --grant irc.reply --grant irc.notice --fixture "$atelier/dialogue.test.json"
```

Si les deux passent, `--ready` affiche le plan pour le canal choisi.
Dans le checkout de développement, exécute la commande de copie
indiquée. Le paquet doit avoir un nom disponible et `briseglace` doit
être libre sur l’instance. Prépare un nouveau nom au démarrage si tu
dois éviter une collision.

En Partyline, avec le rôle Owner et le bot présent sur ce canal,
utilise le plan pour charger le paquet. L’exemple ci-dessous ajoute le
thème cinéma au réglage du canal et commence en mode `observe`.

```text
.plugins loadv3 briseglace-lab-v3 irc.reply,irc.notice
.plugins policy briseglace-lab-v3 #test observe default_topic=cinema
.plugins enable briseglace-lab-v3
```

Invoque `!briseglace` sur `#test` avec le préfixe de ton instance.
Le bot reste silencieux. Passe ensuite à `on` et essaie `!briseglace`,
`!briseglace cinema 2` et `!briseglace help`.

```text
.plugins policy briseglace-lab-v3 #test on default_topic=cinema
```

Le canal reçoit les questions et l’appelant reçoit l’aide en privé.
Pour terminer l’essai, utilise `.plugins unload briseglace-lab-v3`.

Tu peux ensuite écrire tes propres cartes ou transposer l’idée en aide
pour un événement du canal. Le [catalogue d’exemples][examples] donne des
points de départ pour les réglages, les événements, les tâches et le stockage.

## 7. Partage ton plugin et ses tests

Le plugin est prêt à être transmis à quelqu’un qui a son propre
checkout Mediabot. Crée un ZIP avec le scénario du paquet et le
dialogue enregistré à l’étape 5.

```bash
archive="$atelier/$package.zip"
perl "$workshop" --pack "$package" --directory "$atelier" --output "$archive" \
  --grant irc.reply --grant irc.notice --fixture "$atelier/dialogue.test.json"
```

L’atelier copie les fichiers sélectionnés dans un dossier propre et
rejoue les deux scénarios. Si tout passe, il crée le ZIP et affiche son
SHA-256. Tu peux donc remettre à l’autre développeur les mêmes fichiers
que ceux qui ont passé les tests.

| Dans le ZIP | Rôle |
| --- | --- |
| `plugin.json`, le fichier d’entrée et le README ou la licence s’ils existent | Ce qui permet de lire et de lancer le plugin. |
| `workshop.test.json` | Le scénario principal. |
| `workshop.extra.test.json` | Le scénario que tu as choisi avec `--fixture`. |
| `workshop-bundle.json` | L’inventaire des fichiers et leurs empreintes. |

Si ton script utilise un fichier auxiliaire, ajoute
`--include lib/helper.py` en remplaçant le chemin par celui de ton
fichier. Répète l’option pour chaque source ou ressource à embarquer.
Choisis un dialogue de démonstration que tu peux partager. Le ZIP
accepte jusqu’à 64 fichiers de paquet, pour 1 Mio décompressé au total.

Pour jouer le rôle du destinataire sur ta machine, importe le ZIP dans
un dossier neuf. Lors d’un vrai transfert, récupère le SHA-256 attendu
auprès de l’auteur.

```bash
reception=$(mktemp -d)
reception=$(cd "$reception" && pwd -P)
digest=$(sha256sum -- "$archive" | cut -d ' ' -f 1)
perl "$workshop" --unpack "$archive" --directory "$reception" --sha256 "$digest"
```

L’import vérifie le ZIP, son inventaire et le manifeste avant de
copier les fichiers. Relis le code dans le dossier affiché, puis
exécute la commande `--ready` proposée pour rejouer les dix étapes du
paquet et les cinq étapes du dialogue reçu. Ce dernier essai montre
que ton plugin fonctionne une fois transmis.


## 8. Vérifie le ZIP reçu en une commande

Après relecture du code, lance un contrôle du ZIP lui-même. Cette
commande vérifie son intégrité et exécute les scénarios du plugin dans
un dossier temporaire. Réserve-la aux paquets dont tu veux exécuter le
code. Le contrôle utilise les capacités indiquées dans le paquet.

```bash
controle=$(mktemp -d)
perl "$workshop" --check-bundle "$archive" --sha256 "$digest" \
  --report "$controle/validation.json"
```

Tu devrais voir les dix étapes du scénario principal puis les cinq
étapes du dialogue. Le fichier `validation.json` indique l’empreinte
du ZIP contrôlé, les scénarios rejoués, le résultat de chaque étape
et les réponses attendues et capturées.

| Dans le rapport | Où regarder |
| --- | --- |
| `phase: "archive"` | L’erreur concerne la lecture du ZIP, son empreinte ou son contenu. |
| `phase: "staging"` | La préparation du dossier de test a échoué. |
| `phase: "replay"` | Ouvre les entrées de `fixtures` pour voir le scénario concerné et les étapes tentées. |
| `phase: "complete"` | Les scénarios ont réussi. |

Utilise la même commande en CI sur l’archive à distribuer. Un échec
renvoie un code de sortie non nul et le rapport d’échec indique ce qui
s’est passé. Conserve le rapport même si le job échoue. Pour relancer
le contrôle, choisis un nouveau chemin de rapport.


[translation]: PLUGIN_ICEBREAKER_LAB.md
[first]: WRITE_A_MEDIABOT_PLUGIN_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[examples]: ../plugins/examples-v3/README.md
