# Optional Mediabot worker alerts

Requires the MB1801 exporter or later. Each rule is evaluated every minute
per Prometheus job and instance. Refusals and durations are also separated
by workload (`ordinary` or `rss_poll`). All rules require a successful scrape
and five continuous minutes above the threshold.

| Warning | Starting threshold | First check |
| --- | --- | --- |
| MediabotWorkerSaturation | No ordinary slot available | Check occupancy and RSS activity. The two availability gauges overlap. |
| MediabotWorkerRejections | At least one refusal per minute averaged over five minutes | Compare native refusals with plugin limits. Earlier plugin refusals are excluded. |
| MediabotWorkerSlowCompletions | More than 10% over 30 seconds with at least 20 estimated completions in ten minutes | Check upstream latency, cancellations and timeouts. |

These thresholds are starting points. Adjust them for the normal traffic of
each fleet. The duration rule uses the 30-second histogram bucket, so only
completed work contributes. A stuck worker with no terminal result can
occupy a slot without contributing a duration. Missing metrics and a failed
scrape suppress these alerts. Monitor target availability separately.

## Installation

Run the following checks from this directory. The test file contains
synthetic series and must stay outside the server's rule file glob.

```sh
promtool check rules mediabot-workers.rules.yml
promtool test rules mediabot-workers.test.yml
```

Copy only `mediabot-workers.rules.yml` to a directory readable by Prometheus.
Add its path to the existing top-level `rule_files` list, preserving any
existing entries. Skip this step if a glob already covers the file.

```yaml
rule_files:
  - /etc/prometheus/rules/mediabot-workers.rules.yml
```

Validate with `promtool check config /etc/prometheus/prometheus.yml` before
reloading Prometheus. Check the Rules page for the `mediabot.workers` group.
Notifications require an existing Alertmanager route for `severity=warning`.
To withdraw the rules, remove their entry or move the file outside the glob,
validate the configuration and reload again.

## Configuration en français

Ces règles facultatives nécessitent MB1801 ou une version ultérieure.
Elles sont évaluées chaque minute. La condition doit durer cinq minutes.

- **Saturation** — aucun créneau ordinaire libre, même si les deux places
  réservées aux sondages RSS restent disponibles.
- **Refus** — au moins un refus par minute en moyenne sur cinq minutes,
  par catégorie. Les refus internes aux plugins sont exclus.
- **Lenteur** — plus de 10 % des traitements terminés dépassent 30 secondes,
  avec au moins 20 traitements estimés sur dix minutes par catégorie.

Adaptez ces seuils après observation. Une cible hors collecte ou dépourvue
des métriques MB1801 ne déclenche aucune de ces alertes. Surveillez aussi
la disponibilité des cibles. La durée ne couvre que les tâches terminées.

Exécutez les deux vérifications `promtool` ci-dessus. Copiez uniquement
`mediabot-workers.rules.yml` et ajoutez son chemin à la liste `rule_files`
si elle ne le couvre pas déjà. Validez la configuration avant de recharger
Prometheus, puis vérifiez le groupe `mediabot.workers` dans la page Rules.
L’envoi de notifications dépend de votre routage Alertmanager existant.
