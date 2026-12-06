# USNO avec le service HTTPS de Mediabot

Les variantes Tcl et Python de `lune_http_demo` lisent le même échantillon
USNO à date fixe. La commande habituelle `lune` reste disponible dans
[son propre paquet](../../lune-tcl-v3/).

## Rejouer les deux variantes hors ligne

Depuis la racine du dépôt, lance la commande suivante avec `python3`,
`tclsh` et les modules Tcllib `json` et `json::write`.

```bash
examples=plugins/examples-v3/lune-http
for language in python tcl; do
  perl tools/plugin_v3_workshop.pl --test "lune-http-$language-v3" \
    --directory "$examples" --fixture "$examples/workshop.test.json" \
    --grant http.fetch --grant irc.reply || break
done
```

Les cinq étapes vérifient une réponse exploitable, une panne HTTP,
un JSON inutilisable et le silence en modes `observe` et `off`.

## Suivre la requête

| Où | Rôle |
| --- | --- |
| Manifestes `plugin.json` | `http_get` fixe l’adresse USNO du 6 décembre 2026. Le paquet demande `http.fetch` pour la requête et `irc.reply` pour la réponse. |
| Scripts `lunar_sample` | `data.http.ok` indique si le corps est disponible. Les scripts lisent le JSON de `data.http.body`, puis vérifient le nom de la phase avant de construire une action IRC. |
| `workshop.test.json` | La clé `http_response` fournit le statut et le corps simulés. Tu peux modifier le statut ou la réponse JSON et adapter le message attendu. |

Pour un essai IRC, copie **une seule variante** dans `plugins/` de
l’instance de développement, car elles affichent la même commande.
Charge-la en Partyline comme Owner. Exemple avec Tcl et un canal
`#atelier` où le bot est présent.

```text
.plugins loadv3 lune-http-tcl-v3 http.fetch,irc.reply
.plugins policy lune-http-tcl-v3 #atelier on
.plugins enable lune-http-tcl-v3
```

Invoque `lune_http_demo` avec le préfixe de ton instance. La date de
l’échantillon figure dans la réponse. Lis le [contrat des commandes
externes](../../../docs/PLUGIN_API_V3.md#supply-a-fixed-https-response-to-python-or-tcl)
pour les erreurs et les limites.
