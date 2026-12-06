# Lire une réponse HTTPS dans un script Mediabot

[Read in English][translation] · [Atelier plugins API v3][workshop]

Commence par la même commande en Tcl et en Python. Elle lit un fichier
texte public en HTTPS, cherche une ligne `Contact:` et affiche ce
qu’elle a reçu sur IRC. L’exemple lunaire ajoute la lecture d’un objet
JSON et indique quand il utilise une référence locale. Pars d’un
checkout de développement avec le transport HTTPS géré (MB1503 ou
ultérieur) et les exemples livrés avec ce guide.

## 1. Rejouer le transport hors ligne

Prépare les [dépendances de développement][setup], Python 3, ou Tcl et
les modules Tcllib `json` et `json::write`. Depuis la racine du dépôt,
lance les deux scénarios établis.

```bash
examples=plugins/examples-v3/http-check
for language in tcl python; do
  perl tools/plugin_v3_workshop.pl --test "http-probe-$language-v3" \
    --directory "$examples" --grant http.fetch --grant irc.reply || break
done
```

Chaque version passe cinq étapes. L’atelier injecte `http_response`
avec un statut et un corps, lance l’interpréteur et compare les messages
IRC capturés. Le scénario vérifie le succès, HTTP 503, HTTP 200 avec un
contenu sans marqueur, puis les politiques `observe` et `off`. Tout
l’essai se fait hors ligne.

Pour essayer un autre corps avant de définir le résultat attendu, utilise
`--try` avec une requête JSON qui contient `http_response`. Le
[Workshop][trial] montre comment l’enregistrer dans un scénario neuf
avec `--record` et le rejouer avec `--test`.

## 2. Suivre la réponse dans le code

| Où | Ce que fait le code |
| --- | --- |
| [Manifeste Tcl][tcl-manifest] ou [Python][python-manifest] | `commands.<nom>.http_get` déclare une URL fixe. `http.fetch` autorise sa lecture et `irc.reply` permet d’envoyer le résultat au canal. Les arguments IRC ne déterminent pas l’URL. |
| [Code Tcl][tcl-code] | `json::json2dict` décode l’entrée standard. `dict get $request data http` extrait le résultat. `regexp -line` vérifie le début de chaque ligne. `json::write` encode l’action IRC. |
| [Code Python][python-code] | `json.load(sys.stdin.buffer)` lit l’enveloppe. `request["data"]["http"]` extrait la réponse. `re.MULTILINE` permet de chercher le marqueur sur chaque ligne. `json.dump` écrit l’action sur la sortie standard. |
| [Scénario de l’atelier][fixture] | `http_response` simule le statut et le corps du serveur. Une entrée de `replies` contient le verbe IRC, la cible et le texte attendu. Une liste vide attend le silence. |

Vérifie `data.http.ok` et `status` avant de lire `body`. Une réponse
HTTP réussie peut contenir des données inattendues. En cas d’échec,
`error` porte une catégorie comme `request_failed` ou `not_granted`.
Le statut `0` indique l’absence de statut du serveur distant. Dans
l’enveloppe de sortie, `ok: true` indique que le script a produit des
actions valides, y compris si l’action signale une erreur HTTP.

Mediabot lance la requête HTTPS avant de démarrer l’interpréteur. Le
corps, encodé en UTF-8, est limité à 2 048 octets. Écris le JSON de
réponse sur la sortie standard et les diagnostics sur la sortie d’erreur.
Un paquet Perl peut appeler le [service HTTPS natif][perl-http] depuis
son gestionnaire.

**Adapte l’exemple.** Suis la [boîte à outils][toolkit] pour créer ton
paquet avec `--template https` et le nom de commande de ton choix.
Choisis une URL HTTPS publique qui renvoie un petit corps. Modifie le
marqueur ou lis le JSON dont tu as besoin, mets à jour un test de succès
et un test d’échec, puis relance `--test`.

## 3. Vérifier les deux interpréteurs sur un canal de développement

Copie les paquets dans le répertoire `plugins/` de l’instance de dev.
Leurs deux commandes ont des noms distincts. Si un paquet existe déjà
à cet emplacement, compare les fichiers avant de le remplacer.

```bash
for language in tcl python; do
  package="http-probe-$language-v3"
  test ! -e "plugins/$package" && test ! -L "plugins/$package" || break
  cp -a -- "plugins/examples-v3/http-check/$package" plugins/ || break
done
```

Dans la Partyline du bot de dev, connecte-toi comme Owner et remplace
`#workshop` par un canal où le bot est présent.

```text
.plugins loadv3 http-probe-tcl-v3 http.fetch,irc.reply
.plugins policy http-probe-tcl-v3 #workshop on
.plugins enable http-probe-tcl-v3
.plugins loadv3 http-probe-python-v3 http.fetch,irc.reply
.plugins policy http-probe-python-v3 #workshop on
.plugins enable http-probe-python-v3
```

Tape `!httpcheck_tcl` et `!httpcheck_python` avec le préfixe de ton bot.
Chaque réponse doit contenir `HTTPS 200` et `Contact OK`. Le nombre
d’octets dépend du fichier servi par GitHub. Les deux marqueurs valident
l’appel IRC, la réception HTTPS, l’exécution du script et son retour sur
le canal.

Si le bot reste muet, utilise `.plugins doctor http-probe-tcl-v3` ou
`.plugins doctor http-probe-python-v3`. S’il affiche `ECHEC`, relève le
statut et le motif. Après l’essai, `.plugins unload <nom>` décharge le paquet.

## 4. Lire du JSON avec l’exemple lunaire

L’[exemple lunaire][lunar-sample] vérifie la structure et la date d’un
petit échantillon USNO publié dans ce dépôt. Rejoue les deux variantes
dans l’atelier. Sur IRC, choisis-en une parmi les deux, car elles exposent
chacune la commande `lune_http_demo`.

```bash
examples=plugins/examples-v3/lune-http
for language in tcl python; do
  perl tools/plugin_v3_workshop.pl --test "lune-http-$language-v3" \
    --directory "$examples" --fixture "$examples/workshop.test.json" \
    --grant http.fetch --grant irc.reply || break
done
```

Le suffixe `| HTTPS 200` indique que le script a lu le JSON distant.
`local reference (...)` indique que le script a utilisé son exemple
local après un échec HTTPS ou un JSON invalide. Le [plugin Lune][lune]
donne la prochaine phase à partir d’aujourd’hui, avec son API, son cache
et son calendrier embarqué.

[translation]: SCRIPT_HTTPS_TUTORIAL.md
[workshop]: PLUGIN_WORKSHOP.md
[setup]: DEVELOPING.md
[tcl-manifest]: ../plugins/examples-v3/http-check/http-probe-tcl-v3/plugin.json
[python-manifest]: ../plugins/examples-v3/http-check/http-probe-python-v3/plugin.json
[tcl-code]: ../plugins/examples-v3/http-check/http-probe-tcl-v3/lib/http_probe.tcl
[python-code]: ../plugins/examples-v3/http-check/http-probe-python-v3/lib/http_probe.py
[fixture]: ../plugins/examples-v3/http-check/http-probe-tcl-v3/workshop.test.json
[perl-http]: PLUGIN_API_V3.md#shared-https-service
[lunar-sample]: ../plugins/examples-v3/lune-http/README.md
[lune]: LUNE_TCL_TUTORIAL_FR.md
[toolkit]: SCRIPT_DEVELOPER_TOOLKIT_FR.md
[trial]: PLUGIN_WORKSHOP.md#rejouer-une-commande-et-créer-un-scénario
