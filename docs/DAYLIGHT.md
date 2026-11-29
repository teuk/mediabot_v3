# Lumière du jour sur IRC

Dans un canal, `!lumiere` affiche la date locale, les heures de lever et de
coucher du soleil, la durée du jour et les minutes gagnées ou perdues demain.
La commande accepte aussi l’orthographe `!lumière`.

```irc
!lumiere Brest,FR
!lumiere Brest,FR | Montréal,CA
!help lumiere
```

Le code pays à deux lettres aide à choisir entre les villes homonymes.
Mediabot affiche le nom de la commune retenue par le service. Avec deux villes,
il affiche l’écart entre les deux durées arrondies à la minute quand leurs
dates locales coïncident. Un tiret remplace un lever ou un coucher absent, par exemple en
période de jour ou de nuit polaire.

Mediabot envoie le nom de la ville et, s’il est fourni, son code pays au
géocodeur Open-Meteo. Il utilise les coordonnées reçues pour obtenir les deux
jours de données astronomiques. La commande effectue les requêtes en
arrière-plan et accepte une demande toutes les 40 secondes par instance.
Elle utilise l’offre publique d’Open-Meteo pour usage non commercial, sous
réserve de ses quotas. Aucune clé ni migration de base de données n’est
requise.

[Données Open-Meteo et GeoNames, licence CC BY 4.0](https://open-meteo.com/en/licence) ·
[Conditions de l’API](https://open-meteo.com/en/terms)
