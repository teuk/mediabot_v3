# Atelier Python · une estimation réglable par canal

[Read in English][translation] · [Arborescence et JSON][structure] · [Ton premier essai hors ligne](PLUGIN_START_FR.md)

Tu vas ajouter deux minutes de préparation à `!v3estime` quand le lot contient
plus d’une tâche. Le réglage de durée par tâche reste propre à chaque canal.

## 1. Lance les tests de l’exemple

Depuis le dépôt, avec [les dépendances Perl de Mediabot][setup] et
`python3`, copie l’exemple dans un dossier de travail. Le script utilise
la bibliothèque standard.

```bash
workshop=tools/plugin_v3_workshop.pl
lab=$(mktemp -d)
lab=$(cd "$lab" && pwd -P)
cp -a plugins/examples-v3/estimate-v3 "$lab/"
perl "$workshop" --test estimate-v3 --directory "$lab" --grant irc.reply
```

Les huit étapes du [scénario][fixture] vérifient notamment le réglage
du canal, les bornes, le singulier et les modes silencieux.

## 2. Suis les données de l’argument à la réponse

```bash
perl "$workshop" --try estimate-v3 --directory "$lab" --grant irc.reply --request - <<'JSON'
{
  "command": "v3estime",
  "config": {"minutes_per_task": 20},
  "data": {"channel": "#atelier", "args": ["3"]}
}
JSON
```

Dans `step.replies`, tu dois lire un `PRIVMSG` pour `#atelier` avec
`3 tâches : 60 min (20 min par tâche).` Le texte `"3"` vient d’IRC.
La valeur `20` est un entier contrôlé par le `config_schema` du manifeste.

Ouvre `$lab/estimate-v3/lib/estimate.py` ou [lis la source][source].

| Code | Rôle |
| --- | --- |
| `json.load(sys.stdin.buffer)` | Lit l’objet envoyé par Mediabot. |
| `estimate(request["data"])` | Transmet les seules données métier au calcul. |
| `re.fullmatch(...)`, puis `int(args[0])` | Valident d’abord la forme de l’argument, puis convertissent le texte en entier. La borne reste vérifiée après conversion. |
| `data["config"]["minutes_per_task"]` | Lit la durée déjà résolue pour ce canal. |
| `json.dumps(...)` et `print(...)` | Écrivent la réponse JSON sur la sortie standard. Envoie un éventuel diagnostic sur `sys.stderr`. |

## 3. Ajoute le temps de préparation

À la fin de `estimate`, remplace le `return` qui formate le résultat
par ces quatre lignes. Garde la validation et la variable `unit`.

```python
    total = tasks * minutes
    if tasks > 1:
        total += 2
    return f"{tasks} {unit} : {total} min ({minutes} min par tâche)."
```

```bash
perl "$workshop" --test estimate-v3 --directory "$lab" --grant irc.reply
```

L’étape 1 doit signaler un `reply mismatch`. Dans le scénario de ta copie,
mets à jour les trois totaux ci-dessous, en gardant la durée par tâche.

| Étape | Avant | Après |
| --- | --- | --- |
| 1 · 7 tâches | 35 min | 37 min |
| 2 · 3 tâches | 60 min | 62 min |
| 4 · 100 tâches | 12000 min | 12002 min |

Garde l’étape 3 à 5 minutes pour une seule tâche. Relance les huit
étapes, puis l’essai `--try`. Il doit maintenant afficher 62 minutes
sur `#atelier`.

Pour construire un autre plugin, lance
`--start NOM --language python --command COMMANDE` et suis
[le parcours complet][guided] jusqu’au partage du ZIP.

[translation]: PLUGIN_LAB_PYTHON.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[guided]: PLUGIN_ICEBREAKER_LAB_FR.md
[structure]: PLUGIN_STRUCTURE_FR.md
[source]: ../plugins/examples-v3/estimate-v3/lib/estimate.py
[fixture]: ../plugins/examples-v3/estimate-v3/workshop.test.json
