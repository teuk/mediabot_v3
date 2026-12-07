# Atelier Tcl · un NOTICE privé de permanence

[Read in English][translation] · [Arborescence et JSON][structure] · [Ton premier essai hors ligne](PLUGIN_START_FR.md)

Tu vas faire accepter `heures` comme variante de `horaires` dans
`!v3permanence`. La réponse doit arriver en NOTICE au pseudo qui a
invoqué la commande, même quand le réglage vient du canal.

## 1. Copie le paquet et vérifie le scénario

Depuis le dépôt, utilise les [dépendances Perl de Mediabot][setup]
ainsi que `tclsh`, `json` et `json::write` de Tcllib
(`tcl` et `tcllib` sur Debian).

```bash
workshop=tools/plugin_v3_workshop.pl
lab=$(mktemp -d)
lab=$(cd "$lab" && pwd -P)
cp -a plugins/examples-v3/duty-notice-v3 "$lab/"
perl "$workshop" --test duty-notice-v3 --directory "$lab" --grant irc.notice
```

Les sept étapes du [scénario][fixture] vérifient notamment les accents,
la destination privée, l’aide et le silence selon la politique du canal.

## 2. Écris le test de la variante

Dans ce scénario, Mina appelle la commande sur `#atelier` et le
réglage local indique les heures du jeudi.

```bash
cat > "$lab/heures.test.json" <<'JSON'
{
  "steps": [
    {
      "command": "v3permanence",
      "data": {"channel": "#atelier", "nick": "Mina", "args": ["heures"]},
      "config": {"hours": "jeudi, 20 h"},
      "replies": [["NOTICE", "Mina", "Horaires : jeudi, 20 h."]]
    }
  ]
}
JSON
perl "$workshop" --test duty-notice-v3 --directory "$lab" \
  --grant irc.notice --fixture "$lab/heures.test.json"
```

L’étape 1 doit échouer. Le résultat capturé est déjà un NOTICE pour Mina,
mais contient encore l’aide. L’assertion contrôle à la fois la cible
et le texte.

## 3. Suis le JSON dans Tcl et ajoute la branche

Ouvre `$lab/duty-notice-v3/lib/duty.tcl` ou [lis la source][source].

| Code | Rôle |
| --- | --- |
| `fconfigure stdin -encoding utf-8` et l’équivalent sur `stdout` | Lisent et écrivent des caractères UTF-8. |
| `json::json2dict [read stdin]` | Convertit le JSON en dictionnaire Tcl. |
| `dict get $data config`, `llength` et `lindex` | Lisent le réglage, comptent les arguments et accèdent au premier mot. |
| `switch --` | Traite le mot comme une valeur. Une branche dont le corps est `-` réutilise le corps de la branche suivante. |
| `json::write string` | Encode le texte et échappe notamment les guillemets. `puts` écrit l’objet JSON final. Envoie un diagnostic sur `stderr`. |

Ajoute la branche `heures -` juste avant `horaires`.

```tcl
        contact { set text "Contact : $contact." }
        heures -
        horaires { set text "Horaires : $hours." }
```

La réponse JSON contient l’action `notice` et son texte. Mediabot
déduit la cible depuis l’appel et contrôle la capacité `irc.notice`.

Rejoue le scénario d’origine puis ton nouveau test.

```bash
perl "$workshop" --test duty-notice-v3 --directory "$lab" --grant irc.notice
perl "$workshop" --test duty-notice-v3 --directory "$lab" \
  --grant irc.notice --fixture "$lab/heures.test.json"
```

Tu dois retrouver sept étapes puis une étape réussies. Garde
`heures.test.json` pour le transporter comme scénario supplémentaire
avec `--pack --fixture` dans [le parcours complet][guided].

[translation]: PLUGIN_LAB_TCL.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[guided]: PLUGIN_ICEBREAKER_LAB_FR.md
[structure]: PLUGIN_STRUCTURE_FR.md
[source]: ../plugins/examples-v3/duty-notice-v3/lib/duty.tcl
[fixture]: ../plugins/examples-v3/duty-notice-v3/workshop.test.json
