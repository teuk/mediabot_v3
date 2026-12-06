# Atelier Brise-glace en Perl, Python ou Tcl

[Read in English][translation] · [Ton premier plugin][first]

Tu veux lancer une discussion sur ton canal ? `!briseglace` propose
une question. Avec `!briseglace games 2`, tu choisis la deuxième question
sur les jeux. Dans cet atelier, tu ajoutes le thème cinéma et tu
vérifies le résultat avant de l’essayer sur IRC.

## 1. Crée un plugin et fais-le parler

Pars de la racine d’un checkout Mediabot qui inclut MB1512. Il te faut
les [dépendances Perl de Mediabot][setup]. Pour Python, ajoute `python3`.
Pour Tcl, ajoute `tclsh` et les modules `json` et `json::write` de Tcllib
(paquets `tcl` et `tcllib` sous Debian). L’atelier exécute du code local
de confiance, avec un canal et un utilisateur simulés.

Choisis `perl`, `python` ou `tcl` à la première ligne et garde le
même terminal pour la suite.

```bash
language=python
atelier=$(mktemp -d)
atelier=$(cd "$atelier" && pwd -P)
package=briseglace-lab-v3
workshop=tools/plugin_v3_workshop.pl
perl "$workshop" --create "$package" --template icebreaker \
  --language "$language" --command briseglace --directory "$atelier" --verify
printf 'Dossier du plugin : %s\n' "$atelier/$package"
```

Tu devrais voir `passed 10 offline API v3 command step(s).` Essaie
maintenant une commande comme si tu étais sur IRC.

```bash
perl "$workshop" --try "$package" --command briseglace --arg games --arg 2 \
  --directory "$atelier" --grant irc.reply --grant irc.notice
```

Dans `step.replies`, le triplet suivant indique le verbe IRC, la cible et
le texte.

```json
["PRIVMSG", "#workshop", "Which game world would you spend a weekend in?"]
```

Essaie la même commande avec seulement `--arg help`. La réponse
devient un `NOTICE` pour `Pablo`, le pseudo simulé. Le plugin choisit
l’action et Mediabot choisit le destinataire.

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

Depuis la racine du checkout de développement, copie ton paquet. Choisis
un autre nom et une autre commande à la création si `briseglace` est déjà
utilisée sur cette instance.

```bash
test ! -e "plugins/$package" && test ! -L "plugins/$package" &&
  cp -a -- "$atelier/$package" plugins/
```

En Partyline, avec le rôle Owner et un canal de test où le bot est présent,
charge le paquet et commence en mode `observe`.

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

[translation]: PLUGIN_ICEBREAKER_LAB.md
[first]: WRITE_A_MEDIABOT_PLUGIN_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[examples]: ../plugins/examples-v3/README.md
