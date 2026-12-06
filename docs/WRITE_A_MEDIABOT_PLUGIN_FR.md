# Écrire son premier plugin Mediabot API v3

[Read in English][translation]

Commence par une commande de salut en Perl, Python ou Tcl. Modifie sa
réponse et vérifie-la dans l’atelier avant de passer aux réglages de canal.

Pars d’un checkout Mediabot **3.8dev** qui inclut MB1510 et les
[dépendances Perl][setup]
habituelles. La version Perl s’exécute dans le processus du bot. La
version Python utilise `python3` et sa bibliothèque standard. La version
Tcl nécessite `tclsh` et les modules `json` et `json::write` de Tcllib.
Sous Debian, les paquets Tcl sont `tcl` et `tcllib`. Les exercices hors
ligne exécutent du code local de confiance sans démarrer Mediabot, IRC ni
MariaDB.

## Créer et tester sa propre commande

Depuis la racine du dépôt, copie ce bloc. Choisis `perl`, `python` ou
`tcl` à la première ligne. Garde le même terminal pour suivre l’exercice.
Chaque exécution du bloc crée un dossier de travail neuf.

```bash
language=perl
atelier=$(mktemp -d)
atelier=$(cd "$atelier" && pwd -P)
printf '%s\n' "$atelier/first-greeting-v3"
perl tools/plugin_v3_workshop.pl --create first-greeting-v3 \
  --language "$language" --command first_greeting --directory "$atelier" --verify
```

Cherche `passed 4 offline API v3 command step(s).` Le scénario vérifie le
salut par défaut, un salut personnalisé dans un autre canal et le silence
dans les modes `observe` et `off`. `--verify` utilise la capacité
`irc.reply` du modèle dans l’atelier hors ligne. Si la vérification
échoue, les fichiers générés restent disponibles dans le dossier affiché.

Ouvre le dossier affiché. `plugin.json` indique à Mediabot quelle
commande enregistrer, quel fichier charger et quel salut utiliser par
défaut. Le gestionnaire construit la réponse. `workshop.test.json`
indique quelle commande lancer et quelle réponse attendre.

### Ajouter un mot à la réponse

Cherche la ligne ci-dessous dans le fichier de ton langage. Ajoute
` (test)` comme dans la dernière colonne, en gardant le reste du code.

| Langage et fichier | À chercher | Après modification |
| --- | --- | --- |
| Perl · `lib/Greeting.pm` | `return $context->reply($invocation,$invocation->config_value('greeting'));` | `return $context->reply($invocation,$invocation->config_value('greeting') . ' (test)');` |
| Python · `lib/greeting.py` | `"text": f"{greeting}, {name}!"` | `"text": f"{greeting}, {name}! (test)"` |
| Tcl · `lib/greeting.tcl` | `[json::write string "$greeting, $name!"]` | `[json::write string "$greeting, $name! (test)"]` |

En Perl, `.` ajoute le texte à la fin du salut, puis le contexte du
plugin transmet la réponse. En Python, la chaîne préfixée par `f`
insère les valeurs entre accolades. En Tcl, les deux variables
préfixées par `$` sont remplacées dans le texte entre guillemets, puis
`json::write string` l’encode. Les scripts Python et Tcl écrivent une
action `reply` sur leur sortie standard, où Mediabot la lit.

Rejoue la commande seule pour voir ce que l’atelier capture.

```bash
perl tools/plugin_v3_workshop.pl --try first-greeting-v3 \
  --command first_greeting --arg Camille --directory "$atelier" --grant irc.reply
```

Dans `step.replies`, cherche `Hello from this channel. (test)` en Perl ou
`Bonjour, Camille! (test)` en Python ou Tcl. Le gestionnaire Perl
utilise le salut configuré. Les deux scripts utilisent aussi le
premier argument comme prénom.

### Ajuster la réponse attendue dans le scénario

Lance une première fois le scénario pour voir l’écart à l’étape 1.

```bash
perl tools/plugin_v3_workshop.pl --test first-greeting-v3 \
  --directory "$atelier" --grant irc.reply
```

Dans `workshop.test.json`, ajoute ` (test)` à la dernière chaîne de
l’entrée `replies` des deux premières étapes. Les autres chaînes de
cette entrée indiquent le verbe IRC et le destinataire. Garde
`config.greeting` à `"Salut"` à l’étape 2 et `"replies": []` aux deux
dernières étapes pour continuer à vérifier le réglage du canal et le
silence dans les modes prévus.

| Langage | Texte à l’étape 1 | Texte à l’étape 2 |
| --- | --- | --- |
| Perl | `Hello from this channel. (test)` | `Salut (test)` |
| Python ou Tcl | `Bonjour, Pablo! (test)` | `Salut, Élodie! (test)` |

Le fichier peut écrire É sous la forme `\u00c9`. Les deux écritures
représentent le même caractère en JSON. Relance la même commande
`--test`. Les quatre étapes doivent réussir. Tu peux ensuite suivre
l’exemple `!lienscanal` ci-dessous pour ajouter des sous-commandes et
des réglages de canal.

## Exemple suivant avec des réglages de canal

Ajoute une commande qui donne les liens de documentation et d’aide de
ton canal. `!lienscanal` et `!lienscanal doc` affichent la documentation.
`!lienscanal support` affiche le lien d’aide. Chaque canal peut définir
ses liens et une option inconnue déclenche un NOTICE privé.

### 1. Lancer l’exemple

Depuis la racine du dépôt, choisis `perl`, `python` ou `tcl` à la
première ligne. Tu peux essayer chaque langage à tour de rôle hors ligne.

```bash
language=python
package="lienscanal-$language-v3"
examples=plugins/examples-v3/lienscanal
perl tools/plugin_v3_workshop.pl --test "$package" \
  --directory "$examples" --fixture "$examples/workshop.test.json" \
  --grant irc.reply --grant irc.notice
```

Le résultat attendu est `passed 11 offline API v3 command step(s).`
L’atelier charge le paquet, exécute ses commandes via le registre habituel
et vérifie les réponses capturées. Les trois versions partagent le même scénario.

### 2. Repérer la commande, les réglages et la réponse

| Fichier | Ce que tu y trouveras |
| --- | --- |
| `plugin.json` | `commands.lienscanal` déclare la commande IRC et son handler. `config_schema` définit les liens `doc_url` et `support_url` par défaut. |
| `lib/` | Perl lit les arguments et les réglages dans l’invocation, puis appelle `reply` ou `notice` sur le contexte. Python et Tcl lisent `data.args` et `data.config` en JSON sur stdin et renvoient une action sur stdout. |
| `workshop.test.json` | Chaque étape indique les arguments, les réglages éventuels et la réponse attendue. Une réponse contient dans l’ordre le verbe IRC, le destinataire et le texte. |

Ouvre le code [Perl][perl], [Python][python] ou [Tcl][tcl] et le
[scénario commun][fixture]. Le premier test attend la réponse suivante
sur `#workshop`.

```text
Documentation : https://github.com/teuk/mediabot_v3/wiki
```

Le libellé et le lien sont distincts. Tu peux modifier le libellé dans le
code et l’opérateur peut régler les deux adresses par canal.

### 3. Modifier la réponse et vérifier ton travail

Prépare une copie de travail pour pouvoir revenir à l’exemple fourni.

```bash
practice=$(mktemp -d)
cp -R -- "$examples/$package" "$practice/"
cp -- "$examples/workshop.test.json" "$practice/"
printf 'Copie de travail : %s\n' "$practice"
```

Dans la copie du code sous `$practice/$package/lib/`, remplace le libellé
`Documentation` par `Guide`. Lance le test sur ta copie.

```bash
perl tools/plugin_v3_workshop.pl --test "$package" \
  --directory "$practice" --fixture "$practice/workshop.test.json" \
  --grant irc.reply --grant irc.notice
```

L’étape 1 signale que la réponse a changé. Dans ta copie de
`workshop.test.json`, remplace chaque `Documentation :` attendu par
`Guide :`, puis relance la commande. Les 11 étapes doivent repasser.

Pour essayer un réglage de canal, repère l’étape qui contient
`"#atelier"`. Change `config.doc_url` et l’adresse dans sa réponse
attendue, puis relance le test. L’étape suivante vérifie que `#workshop`
reçoit toujours son lien par défaut.

### 4. Essayer le plugin sur un canal de développement

Depuis la racine de ton checkout de développement, copie ton paquet dans
`plugins/`. Installe une seule variante à la fois, car elles déclarent
toutes la commande `lienscanal`.

```bash
test ! -e "plugins/$package" && cp -R -- "$practice/$package" plugins/
```

Dans la Partyline de développement, avec le rôle Owner, utilise les
commandes suivantes pour Python. Pour Perl ou Tcl, reprends le nom de
paquet choisi à l’étape 1.

```text
.plugins loadv3 lienscanal-python-v3 irc.reply,irc.notice
.plugins policy lienscanal-python-v3 #atelier observe doc_url=https://example.org/atelier
.plugins enable lienscanal-python-v3
```

Tape `!lienscanal doc` dans `#atelier`. Le plugin traite la commande
et le canal reste silencieux en `observe`. Passe le canal à `on` et
renvoie la commande pour obtenir `Guide : https://example.org/atelier`.

```text
.plugins policy lienscanal-python-v3 #atelier on doc_url=https://example.org/atelier
```

Essaie `!lienscanal wiki` pour voir le message d’aide en NOTICE privé.
Pour terminer l’exercice, décharge le paquet.

```text
.plugins unload lienscanal-python-v3
```

Pour créer ton propre paquet, l’atelier propose `--create NAME
--language perl|python|tcl --command COMMAND`. Pour le prochain besoin,
consulte les [exemples par tâche][catalogue] ou le [contrat API v3][api].

Poursuis avec l’[atelier Brise-glace](PLUGIN_ICEBREAKER_LAB_FR.md) et ajoute un thème
de discussion en écrivant le test avant le code.

[translation]: WRITE_A_MEDIABOT_PLUGIN.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[perl]: ../plugins/examples-v3/lienscanal/lienscanal-perl-v3/lib/ChannelLinks.pm
[python]: ../plugins/examples-v3/lienscanal/lienscanal-python-v3/lib/channel_links.py
[tcl]: ../plugins/examples-v3/lienscanal/lienscanal-tcl-v3/lib/channel_links.tcl
[fixture]: ../plugins/examples-v3/lienscanal/workshop.test.json
[catalogue]: ../plugins/examples-v3/README.md
[api]: PLUGIN_API_V3.md
