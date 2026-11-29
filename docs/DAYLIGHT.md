# Lumière du jour et prévisions sur IRC

`!lumiere` et `!daylight` affichent la date locale, les heures de lever et de
coucher du soleil, la durée du jour et les minutes gagnées ou perdues demain.
Le nom de la commande choisit la langue. `!lumière` fonctionne aussi.

```irc
!lumiere Brest,FR | Montréal,CA
!daylight London,GB | Boston,US
```

Mediabot affiche le nom de la commune trouvée par Open-Meteo. Le code pays à
deux lettres aide à distinguer les villes homonymes. Avec deux villes, Mediabot
affiche l’écart entre les durées arrondies à la minute quand les dates locales
coïncident. Il signale les levers et couchers absents pendant les journées et
nuits polaires.

## Sur les canaux +Weather

```irc
!météo prévisions Brest,FR
!weather forecast London,GB | Boston,US
!help weather
```

Les prévisions donnent les températures minimale et maximale, la probabilité
maximale de précipitations et les rafales pour aujourd’hui et demain, selon le
fuseau de chaque ville. `!meteo` affiche les prévisions en français et
`!weather` en anglais. Les mesures disponibles restent affichées si certaines
manquent. La météo instantanée et la comparaison des observations en cache
restent accessibles via `!weather <ville>` et `!weather compare <ville1> | <ville2>`.

Mediabot envoie la ville et le code pays au géocodeur Open-Meteo et utilise
les coordonnées obtenues pour lire les données. Lumière du jour et prévisions
partagent une demande toutes les 40 secondes par instance. Ces deux fonctions
utilisent l’offre non commerciale d’Open-Meteo et le schéma actuel de Mediabot.

[Licence des données Open-Meteo et GeoNames](https://open-meteo.com/en/licence) ·
[Conditions de l’API](https://open-meteo.com/en/terms) ·
[Open-Meteo forecast documentation](https://open-meteo.com/en/docs)

## English quick start

Use `!daylight London,GB | Boston,US` to compare local sunrise, sunset and
daylight. On a channel with `+Weather`, use `!weather forecast London,GB`
for today's and tomorrow's temperature range, maximum precipitation
probability and wind gusts. Add `| Boston,US` to see the same forecast
for a second city. Use `!weather London` for current conditions.
