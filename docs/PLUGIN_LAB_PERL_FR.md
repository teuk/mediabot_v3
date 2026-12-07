# Atelier Perl · un compteur par canal

[Read in English][translation] · [Arborescence et JSON][structure] · [Ton premier essai hors ligne](PLUGIN_START_FR.md)

Tu vas modifier un plugin Perl natif qui lit une valeur et l’incrémente. L’exercice montre
où Mediabot conserve l’état et comment vérifier qu’un autre canal garde son propre compteur.

## 1. Copie le paquet et exécute ses tests

Depuis la racine du dépôt, avec les [dépendances Perl de Mediabot][setup],
garde le même terminal pour tout l’atelier.

```bash
workshop=tools/plugin_v3_workshop.pl
lab=$(mktemp -d)
lab=$(cd "$lab" && pwd -P)
cp -a plugins/examples-v3/counter-v3 "$lab/"
perl "$workshop" --test counter-v3 --directory "$lab" --grant irc.reply --grant storage.kv
```

Les neuf étapes du [scénario][fixture] vérifient notamment l’isolation,
le silence en modes `observe` et `off` et la persistance après
un redémarrage simulé. Le stockage de l’atelier est temporaire.

## 2. Suis `!v3compteur +1` jusqu’à l’écriture

```bash
perl "$workshop" --chat counter-v3 --directory "$lab" \
  --grant irc.reply --grant storage.kv <<'IRC'
!v3compteur
!v3compteur +1
:channel #ailleurs
!v3compteur
:channel #workshop
!v3compteur
:quit
IRC
```

Les quatre réponses indiquent successivement 0, 1, 0 et 1. Cette fois,
les commandes partagent la même session du compteur. Un appel
`--try` séparé démarre son propre contexte hors ligne.

Ouvre `$lab/counter-v3/lib/Counter.pm` ou [lis la source][source].

| Ligne ou appel | Ce qu’il fait |
| --- | --- |
| `package Mediabot::Plugin::V3::TutorialCounter` | Déclare la classe indiquée par `runtime.class` dans le manifeste. |
| `sub command_count` | Correspond à `commands.v3compteur.handler`. Mediabot fournit `$self`, `$context` et `$invocation`. |
| `$invocation->args` | Donne un tableau référencé. Le code lit le compteur sans argument et l’écrit avec `+1`. |
| `channel_storage_snapshot($invocation)` | Lit la valeur et la révision du canal courant grâce à la capacité `storage.kv`. |
| `expected_revision => $snapshot->{revision}` | Demande une écriture conditionnelle. Si une autre écriture a changé la révision, le code répond de réessayer. |
| `$context->reply($invocation, ...)` | Demande une réponse sur le canal de la commande, avec `irc.reply`. |

Le compteur reste séparé des réponses IRC. Dans le scénario, `storage`
vérifie la révision et les valeurs, et `replies` vérifie le texte reçu.

## 3. Change le texte et répare le test

Dans la dernière ligne de `command_count` qui appelle `reply`,
remplace `Compteur du canal` par `Total du canal`.

```perl
return $context->reply($invocation, "Total du canal : $count.");
```

```bash
perl "$workshop" --test counter-v3 --directory "$lab" --grant irc.reply --grant storage.kv
```

L’étape 1 doit afficher `reply mismatch` avec l’ancien et le nouveau texte.
Dans le `workshop.test.json` de la copie, remplace le préfixe
`Compteur du canal` par `Total du canal` dans les textes de `replies`.
Garde les valeurs, les révisions et les cas silencieux. Relance le test.
Les neuf étapes doivent réussir.

Pour créer ton propre paquet natif avec un nom distinct, pars de
`--start NOM --language perl --command COMMANDE` et suis le
[parcours complet][guided] jusqu’à l’essai sur IRC.

[translation]: PLUGIN_LAB_PERL.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[guided]: PLUGIN_ICEBREAKER_LAB_FR.md
[structure]: PLUGIN_STRUCTURE_FR.md
[source]: ../plugins/examples-v3/counter-v3/lib/Counter.pm
[fixture]: ../plugins/examples-v3/counter-v3/workshop.test.json
