# Mediabot · En direct — Grafana pour votre bot

[English guide](INSTANCE_MINUTE.md) · [JSON à importer](grafana_mediabot_instance_minute.json)

Ce tableau permet de suivre **une seule instance** : collecte, connexion IRC,
base du bot, salons rejoints, messages, commandes publiques et analyses de liens
par minute. [Voir la maquette](instance-minute-preview.png) avec des données
fictives.

Il vous faut un Mediabot en fonctionnement, Prometheus et un compte Grafana
autorisé à importer un tableau de bord. Mediabot 3.7 expose déjà les métriques
de base. Vous pouvez importer le JSON de ce dépôt sans mettre votre bot à
jour. Grafana utilise ses panneaux intégrés, sans extension.

Les exemples supposent que les trois services tournent sur la même machine
et partagent le même espace réseau. Si Prometheus collecte déjà votre bot,
passez à [l’étape 3](#3-connecter-grafana-et-importer-le-tableau).

## 1. Activer les métriques de votre bot

Ouvrez le fichier de configuration utilisé par votre instance et modifiez
sa section `[metrics]` existante :

```ini
[metrics]
METRICS_ENABLED=1
METRICS_BIND=127.0.0.1
METRICS_PORT=9108
```

Si un autre bot utilise déjà `9108` sur cette machine, choisissez un port
libre. Redémarrez votre bot avec son gestionnaire de service habituel.
Avec le [modèle systemd Mediabot](../../tools/systemd/README.md), remplacez
`mybot` par le nom de **votre** instance :

```bash
sudo systemctl restart mediabot@mybot.service
```

Depuis la machine du bot, vérifiez que l’exporteur répond :

```bash
curl -fsS http://127.0.0.1:9108/metrics | grep '^mediabot_up 1$'
```

Vous devez obtenir `mediabot_up 1`. Cela confirme que l’exporteur répond ;
la connexion à IRC est indiquée séparément dans Grafana.

## 2. Configurer la collecte dans Prometheus

Ajoutez ce job **dans la liste** `scrape_configs:` existante de votre
`prometheus.yml`. Si le job `mediabot` existe déjà, ajoutez-y votre cible
sans définir le job une deuxième fois. Reprenez l’adresse et le port de
l’étape précédente.

```yaml
scrape_configs:
  - job_name: mediabot
    scrape_interval: 30s
    static_configs:
      - targets: ["127.0.0.1:9108"]
```

Validez le fichier avec `promtool check config /etc/prometheus/prometheus.yml`
en adaptant le chemin, puis rechargez Prometheus selon votre installation.
Si l’unité systemd prend en charge le rechargement, utilisez
`sudo systemctl reload prometheus.service`. Ouvrez ensuite **Status → Targets**
(ou `/targets` dans l’interface Prometheus) : votre cible doit être **UP**.
Le tableau est prévu pour une collecte au moins une fois par minute.

Sur une autre machine ou dans un autre conteneur, `127.0.0.1` désigne le
collecteur lui-même. Utilisez une adresse joignable depuis Prometheus sur
un réseau privé ou via un tunnel, et adaptez l’adresse d’écoute du bot.
Ne publiez pas l’exporteur sur Internet : ses métriques peuvent inclure
des noms de salons et des informations sur le fonctionnement du bot.

## 3. Connecter Grafana et importer le tableau

1. Si Grafana connaît déjà le bon Prometheus, gardez cette source. Sinon,
   ouvrez **Connections → Data sources**, ajoutez **Prometheus** et saisissez
   son URL depuis le serveur Grafana, par exemple `http://127.0.0.1:9090`
   si les deux services sont sur la même machine. Cliquez sur **Save & test**.
2. Téléchargez le [JSON du tableau](grafana_mediabot_instance_minute.json).
   Sur GitHub, utilisez **Download raw file** pour obtenir le JSON lui-même.
3. Ouvrez **Dashboards → New → Import** dans Grafana, téléversez le fichier,
   choisissez un dossier et importez.
4. En haut du tableau, choisissez **Source Prometheus**, **Collecte** (le
   job, par exemple `mediabot`), puis **Instance** (le label affiché par
   Prometheus, souvent `127.0.0.1:9108`). Enregistrez ces sélections comme
   valeurs par défaut si vous le souhaitez.

## Capacité des traitements asynchrones

[Configurer les alertes Prometheus facultatives](../prometheus/README.md#configuration-en-français)

Réimportez le tableau après la mise à jour vers MB1801 ou une version
ultérieure. L’aperçu montre les panneaux d’origine. La nouvelle ligne
couvre toutes les boucles du processus qui utilisent AsyncWorker.
Un créneau reste occupé jusqu’au traitement du résultat et à la récupération
du processus enfant. Les deux disponibilités se recouvrent. Avec dix tâches
ordinaires en cours, il reste zéro place ordinaire et deux places pour RSS.
Chaque service peut appliquer sa propre limite.

Le taux de refus compte uniquement les refus de capacité d’AsyncWorker.
Le p95 estime la durée des traitements terminés sur cinq minutes, erreurs
et délais dépassés compris. Les refus sans lancement sont exclus. Un p95
vide peut indiquer un manque de mesures. Le cache de cinq secondes peut
masquer un pic bref sur les jauges. Le compteur de refus permet de le repérer.

## Files des rappels (MB1811)

La file principale et la réserve comptent chacune jusqu’à 256 couples salon
et pseudo en attente, hors lot en cours. Une rafale peut passer entre deux
collectes. Les sorties de réserve indiquent les retours en file principale.
Les nouvelles tentatives comptent les couples remis en file après un échec.
Un refus indique que les deux files étaient pleines. Une expiration indique
que le délai de 30 secondes était atteint. Le rappel reste en base dans
les deux cas. Un prochain JOIN ou message peut relancer la lecture.

Les débits par minute et le p95 portent sur cinq minutes. Chaque tentative
terminée concerne au plus 16 couples, échecs compris. La durée exclut
l’attente en file. L’histogramme apparaît au premier résultat. Les versions
antérieures ne publient pas ces séries. Les métriques ne contiennent ni
pseudo, ni nom de salon, ni texte du rappel.

## Lire le tableau

Les cartes et les courbes affichent une **moyenne par minute sur cinq
minutes glissantes** : `0,20/min` représente environ une action toutes
les cinq minutes. Les deux classements montrent jusqu’à six salons ou
commandes publiques avec une activité mesurée sur les quinze dernières
minutes. **Analyses de liens** compte les demandes d’analyse, sans mesurer
la réussite des aperçus. Aucun contenu de message n’est affiché.

Un zéro indique qu’aucune hausse n’a été mesurée. Un tiret ou un trou sur
une courbe indique une mesure indisponible. **Non mesuré** indique un
état que le tableau ne peut pas déterminer.

| Si vous voyez… | Vérifiez… |
| --- | --- |
| `curl` ne répond pas | Le bon fichier de configuration, l’adresse d’écoute et le port. Après une modification, redémarrez uniquement cette instance. |
| La cible est **DOWN** | L’erreur dans **Targets** et l’accès à l’exporteur depuis la machine ou le conteneur Prometheus. |
| La liste **Instance** est vide | La source et le job sélectionnés, puis le statut **UP** de la cible et la présence des métriques du bot. |
| Les courbes restent à zéro ou les classements sont vides | Attendez deux collectes. Envoyez ensuite un message ordinaire ou une commande publique dans un salon rejoint et attendez la collecte suivante. Un nouveau compteur a besoin d’un point de départ. |
| La collecte est disponible, mais IRC est déconnecté | Vérifiez la connexion IRC et les logs du bot. Son exporteur peut répondre même si le bot n’est plus sur IRC. |

Pour retirer le tableau, supprimez-le dans Grafana. Si vous aviez ajouté
un job Prometheus uniquement pour ce tableau, retirez-le, validez le fichier
et rechargez Prometheus. Aucune modification du bot ou de sa base n’est
nécessaire pour supprimer le tableau.

Références : [configuration Prometheus](https://prometheus.io/docs/prometheus/latest/configuration/configuration/),
[source Prometheus dans Grafana](https://grafana.com/docs/grafana/latest/datasources/prometheus/configure/),
[import dans Grafana](https://grafana.com/docs/grafana/latest/visualizations/dashboards/build-dashboards/import-dashboards/).

## Historique IRC (MB1818)

Réimportez le JSON pour afficher les quatre indicateurs CHANNEL_LOG.
Les versions antérieures à MB1818 et les cibles injoignables affichent
« No data ». Les compteurs nécessitent au moins deux collectes.

La profondeur inclut le lot actif. Si l’âge du plus ancien événement
augmente, vérifiez les verrous MariaDB et la disponibilité des workers.
Les reprises comptent les lots remis en attente, même si aucun worker
n’était disponible. À 4 096 événements, la file refuse chaque nouvelle
arrivée et l’événement est perdu. Les deux débits sont des moyennes
par minute sur cinq minutes. Aucun contenu IRC n’est exporté.

## Dernière activité (MB1819)

Réimportez le JSON pour afficher les huit indicateurs USER_SEEN. La file
compte les pseudos distincts, y compris pendant une écriture. Une actualisation
remplace l’activité précédente du même pseudo, même à la limite de 512 places.
Un report concerne un lot entier en attente de worker. Une reprise concerne
une activité après un premier échec ou une absence de confirmation.

Si les reports augmentent, surveillez les expirations au bout de 30 secondes.
Les refus touchent les nouveaux pseudos quand la file est pleine. Les reprises
épuisées indiquent deux tentatives sans confirmation. Le dernier panneau
compte les activités retirées après un échec du minuteur ou un arrêt détecté
par la file. Un arrêt brutal peut échapper à la collecte.

Les débits sont des moyennes par minute sur cinq minutes. Les versions
antérieures à MB1819 et les cibles injoignables affichent « No data ».
Les métriques ne contiennent aucun identifiant IRC.

## Workers par tâche et responders (MB1830)

Réimportez le tableau d’instance pour afficher trois courbes par tâche et
douze indicateurs des responders. Les panneaux de capacité conservent leurs
groupes habituels. Le nouvel histogramme `mediabot_async_task_duration_seconds`
répartit les mêmes fins de traitement par famille prédéfinie. Comparez
`responder_lookup`, `responder_delivery` et `responder_hits` à `seen_write`,
`channel_log_write`, `reminder_lookup` et `rss_poll`. Les autres tâches non
classées apparaissent sous `other`. Les courbes indiquent les fins par minute,
la durée moyenne et le p95 estimé sur cinq minutes. Les processus lancés puis
terminés en erreur sont inclus. Une tâche apparaît à sa première fin et le
calcul du débit exige deux collectes. Le p95 est peu fiable à faible volume.

Les compteurs `mediabot_responder_` couvrent le traitement asynchrone.
Les admissions incluent les réponses immédiates du cache. La taille moyenne
des lots exclut ces réponses. Le taux de lectures évitées rapporte les accès
économisés à la somme des accès économisés et des SELECT initiaux signalés
par les lots réussis. Il inclut le cache négatif d’une seconde et les doublons
évités dans un lot. Les lectures des lots en échec peuvent manquer. La relecture
avant envoi est distincte. La profondeur inclut le lot actif et peut manquer
les pics entre collectes. Les expirations, changements de contexte, refus et
pannes du minuteur sont séparés. Les erreurs SQL incluent les échecs de
connexion. Les autres échecs incluent les délais dépassés et les refus de
lancement. Ces deux compteurs ne mesurent pas les pertes de messages.

Pour vérifier les requêtes avec Prometheus 3, lancez
`python3 -B contrib/grafana/test_worker_panels.py` avec `promtool` dans le PATH.

## Exclusions Hailo (MB1862)

Réimportez le tableau d’instance pour afficher les 16 indicateurs Hailo.
Le préfixe Prometheus est `mediabot_hailo_exclusion_`. Aucune série ne
contient de pseudo, de salon ou de texte. La profondeur inclut le lot
actif. La capacité est de 128 messages et les lots en traitent jusqu’à 16.
Les pics entre deux collectes peuvent passer inaperçus.

Le taux de succès divise les décisions déjà en cache par les consultations
initiales de ce cache, y compris les décisions d’exclusion. Les règles
locales et les vérifications internes sont exclues du calcul. Plusieurs
messages peuvent partager une lecture dans un lot. Un lot précédent peut
aussi remplir le cache pendant l’attente. Seuls les rapports complets
confirment le nombre de lectures SQL. Les lots et leur taille incluent
les messages périmés et les lots servis sans worker.

Les refus, expirations, invalidations et abandons du minuteur comptent
des messages. Les erreurs SQL et les autres erreurs de worker comptent
des lots. La durée va de la mise en file à la décision ou à l’abandon,
échecs compris. Elle exclut les réponses immédiates et le traitement
Hailo ultérieur. Comparez-la à la durée du worker `hailo_exclusion`.

Les débits, moyennes et p95 estimés utilisent cinq minutes. Un tiret peut
indiquer une ancienne version, une cible indisponible ou un historique
insuffisant. Les ratios sans dénominateur et les durées sans observation
restent vides. Les compteurs et la profondeur démarrent à zéro.

## Contrôles avant diffusion RSS (MB1893)

Les panneaux 81 à 96 montrent les taux par minute sur cinq minutes,
la durée moyenne et le P95 estimé du worker. Un contrôle donne une
seule décision et peut lire plusieurs lots. Les lectures signalées
restent comptées si la décision devient périmée. Le quota ou le
transport IRC peut encore empêcher l’envoi d’un article éligible.
La durée exclut l’envoi IRC et son acquittement. Deux collectes
suffisent pour afficher zéro au repos. Une série absente, une cible
indisponible ou une durée sans tâche terminée laissent la valeur vide.

Le [guide Prometheus](../prometheus/README.md#rss-delivery-checks-mb1893)
précise la priorité des résultats et les limites des compteurs.
