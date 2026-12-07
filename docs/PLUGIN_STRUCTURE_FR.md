# Arborescence d’un plugin Mediabot et rôle des fichiers JSON

[Read in English][translation] · [Ton premier essai hors ligne](PLUGIN_START_FR.md)

Un plugin API v3 réunit une déclaration, du code et des tests. Ce guide
suit le paquet `duty-notice-v3` de bout en bout. Le même rangement
s’applique aux trois langages.

| Je veux écrire un plugin en… | Atelier |
| --- | --- |
| Perl | [Compteur par canal][perl] |
| Python | [Estimation par canal][python] |
| Tcl | [NOTICE privé de permanence][tcl] |

## 1. Reconnais la racine du paquet

Quand tu utilises `--directory plugins/examples-v3`, l’atelier cherche
`plugins/examples-v3/duty-notice-v3/plugin.json`. Le dossier passé à
`--directory` est le **parent** du paquet. Dans cet exemple,
`duty-notice-v3` est à la fois le nom du dossier et la valeur de `name`.

| Chemin relatif à ce dossier | Rôle |
| --- | --- |
| [`plugin.json`][manifest] | Déclaration lue au chargement, dont `api`, `name`, `version` et les ressources exposées. |
| [`lib/duty.tcl`][code_tcl] | Point d’entrée choisi par `runtime.entrypoint`. Les autres exemples utilisent par exemple `lib/Counter.pm` ou `lib/estimate.py`. |
| [`workshop.test.json`][fixture] | Séquence de tests hors ligne et résultats attendus. |
| `README.md` | Présentation du plugin, des dépendances et des commandes, si tu ajoutes ce fichier. |
| `data/` | Convention pour les ressources propres au plugin. Indique les fichiers à partager avec `--pack --include`. |

Le code peut avoir un autre chemin relatif que `lib/`. Le manifeste
et le fichier réel doivent s’accorder. Lors d’un partage, transmets
le paquet avec ses ressources et ses scénarios. L’atelier peut aussi
produire une capture `workshop.session.json`, puis un ZIP avec
`workshop-bundle.json` pour l’inventaire et les empreintes.

## 2. Lis le manifeste comme le contrat du plugin

Voici un extrait du manifeste. L’exemple complet contient aussi les
identifiants du paquet et la déclaration de la commande.

```json
{
  "runtime": {"kind": "tcl", "entrypoint": "lib/duty.tcl"},
  "activation": {"default": "off"},
  "capabilities": ["irc.notice"],
  "config_schema": {
    "hours": {"type": "string", "default": "lun-ven, 9 h à 18 h", "min_length": 1, "max_length": 100}
  }
}
```

| Champ | Effet |
| --- | --- |
| `api: 3` | Version du format du **paquet**. |
| `runtime.kind` et `runtime.entrypoint` | Choisissent Perl natif, Python ou Tcl et le fichier que Mediabot doit charger. Pour Perl natif, `runtime.class` identifie aussi la classe. |
| `commands.v3permanence` | Déclare une commande publique de niveau 0, son identifiant `handler` et son aide. Pour Perl natif, le handler est le nom de la méthode. Pour les scripts, il est accessible dans `data.handler`. |
| `activation.default: "off"` | Démarre le paquet désactivé par défaut. Les essais règlent ensuite le mode du canal. |
| `capabilities` | Déclare les actions demandées. L’atelier accorde celles indiquées par `--grant`. Sur une instance, le chargement en Partyline fournit les autorisations. |
| `config_schema` | Décrit les réglages par canal avec leurs types, valeurs par défaut et limites. Ici, une valeur différente pour `hours` surcharge le défaut. |
| `events` et `jobs` | Déclarent des abonnements et tâches quand un plugin en utilise. |

`plugin.json` utilise du JSON strict. Entoure les clés et chaînes de
guillemets doubles, écris les nombres et booléens avec leur type, et
sépare les éléments par des virgules sans virgule finale. Pour le
détail des valeurs admises, consulte [le contrat API v3][api].

## 3. Suis un appel du manifeste jusqu’à IRC

```mermaid
flowchart TD
    A["plugin.json"] --> B["Appel Perl"]
    A --> C["Requête JSON sur stdin"]
    B --> D["Réponse via le contexte"]
    C --> E["Actions JSON sur stdout"]
    D --> F["Envoi sur IRC"]
    E --> F
    F --> G["Réponses capturées par l’atelier"]
```

Pour une commande publique, Mediabot résout `channel`, `nick`, les
arguments et les réglages du canal. Perl natif reçoit des objets
`$invocation` et `$context`. Python et Tcl reçoivent un objet JSON sur
l’entrée standard. Voici une requête possible pour Tcl.

```json
{
  "protocol": "mediabot-script-v1",
  "event": "public_command",
  "data": {
    "command": "v3permanence",
    "handler": "command_duty",
    "channel": "#atelier",
    "nick": "Mina",
    "args": ["horaires"],
    "activation": "on",
    "config": {"contact": "Équipe du canal", "hours": "jeudi, 20 h"}
  }
}
```

`args` est un tableau de chaînes, par exemple `["3"]`. Un
réglage comme `minutes_per_task` peut arriver comme entier dans
`config`. `event` précise le type d’appel et `protocol` identifie
l’échange avec le processus externe. La version de protocole
`mediabot-script-v1` coexiste avec `api: 3` dans le manifeste.

Le script écrit un objet de réponse sur la sortie standard.
Il peut consigner ses diagnostics sur la sortie d’erreur.

```json
{
  "protocol": "mediabot-script-v1",
  "ok": true,
  "actions": [{"type": "notice", "text": "Horaires : jeudi, 20 h."}]
}
```

`ok` est un booléen JSON, et `actions` un tableau. Ici le script
choisit le verbe et le texte. Mediabot vérifie la capacité et
détermine la destination. Pour `notice`, c’est Mina. Pour `reply`,
ce serait le canal de la commande. Pendant les tests, les modes
`observe` et `off` permettent de vérifier qu’aucun message ne sort.
Dans `observe`, un handler autorisé peut s’exécuter en silence,
alors que `off` bloque l’appel.

## 4. Écris un scénario qui contrôle le résultat

Dans un scénario d’atelier, `data` contient le contexte simulé.
La surcharge `config` se place au niveau de l’étape. `replies`
contient les triplets attendus **verbe IRC, destinataire, texte**.
Voici un scénario complet à une étape.

```json
{
  "steps": [
    {
      "command": "v3permanence",
      "data": {"channel": "#atelier", "nick": "Mina", "args": ["horaires"]},
      "config": {"hours": "jeudi, 20 h"},
      "replies": [["NOTICE", "Mina", "Horaires : jeudi, 20 h."]]
    }
  ]
}
```

Une requête `--try --request` reprend cette étape sans
`replies` et sans l’enveloppe `steps`. Avec les
[dépendances de Mediabot][setup] et Tcllib, lance cet essai depuis le dépôt.

```bash
perl tools/plugin_v3_workshop.pl --try duty-notice-v3 \
  --directory plugins/examples-v3 --grant irc.notice --request - <<'JSON'
{
  "command": "v3permanence",
  "data": {"channel": "#atelier", "nick": "Mina", "args": ["horaires"]},
  "config": {"hours": "jeudi, 20 h"}
}
JSON
```

Dans le résultat, `step.replies` contient le NOTICE pour Mina.
Avec `--try --record chemin.json`, tu peux partir d’une réponse
observée, puis relire et corriger le scénario avant de le rejouer
avec `--test --fixture chemin.json`.

Pour tester le silence, écris `"replies": []`. Pour un plugin avec
état, vérifie aussi les valeurs enregistrées, comme dans
[l’atelier Perl][perl]. Si une réponse diffère, compare d’abord le
verbe, puis le destinataire, puis le texte. Un résultat
`reply mismatch` indique l’étape et les deux réponses.

## 5. Choisis l’outil adapté pendant le développement

| Je veux… | Commande de l’atelier |
| --- | --- |
| Lire la déclaration du paquet | `--inspect NOM` |
| Vérifier le chargement avec les droits de mon essai | `--validate NOM --grant CAPACITÉ` |
| Simuler un appel ou un dialogue | `--try NOM --request FICHIER` ou `--chat NOM` |
| Rejouer les assertions | `--test NOM`, avec `--fixture` pour choisir un scénario |
| Préparer un essai sur une instance de développement | `--ready NOM` avec les capacités du plugin |
| Transmettre un paquet et vérifier le ZIP reçu | `--pack`, `--unpack` et `--check-bundle` |

Poursuis avec [la lecture du même code dans les trois langages][code]
ou [le parcours complet][guided], de la génération du paquet au partage.

[translation]: PLUGIN_STRUCTURE.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[api]: PLUGIN_API_V3.md
[code]: https://github.com/teuk/mediabot_v3/wiki/Plugin-code-and-JSON-FR
[guided]: PLUGIN_ICEBREAKER_LAB_FR.md
[perl]: PLUGIN_LAB_PERL_FR.md
[python]: PLUGIN_LAB_PYTHON_FR.md
[tcl]: PLUGIN_LAB_TCL_FR.md
[manifest]: ../plugins/examples-v3/duty-notice-v3/plugin.json
[code_tcl]: ../plugins/examples-v3/duty-notice-v3/lib/duty.tcl
[fixture]: ../plugins/examples-v3/duty-notice-v3/workshop.test.json
