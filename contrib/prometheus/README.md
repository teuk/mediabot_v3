# Optional Mediabot worker and database queue alerts

## Worker capacity

Requires the MB1801 exporter or later. Each rule is evaluated every minute
per Prometheus job and instance. Refusals and durations are also separated
by workload (`ordinary` or `rss_poll`). These three rules require a successful scrape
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

## Database queues (MB1820)

The same file includes the `mediabot.writers` group. CHANNEL_LOG needs
MB1818 and USER_SEEN needs MB1819. Rules run once a minute for each
healthy job and instance. Use a scrape interval of one minute or less
so the three-minute windows can capture counter changes.

| Warning | Trigger | First check |
| --- | --- | --- |
| MediabotUserSeenPressure | At least 410 of 512 nicknames pending for 2 minutes | Compare worker availability and write retries. |
| MediabotChannelLogPressure | At least 3,277 of 4,096 events pending for 2 minutes | Inspect database locks and backlog age. |
| MediabotChannelLogLag | Nonempty queue with oldest event aged at least 30 seconds for 1 minute | Check batch retries and connectivity. |
| MediabotUserSeenDelays | Nonempty queue with a deferral or retry in each rolling 3-minute window for 3 minutes | Distinguish worker contention from failed writes. |
| MediabotChannelLogRejections | Any observed rejection in 5 minutes | Inspect queue depth even if it has recovered. |
| MediabotUserSeenLoss | Any observed expiry, rejection, exhausted retry or discard in 5 minutes | Use the individual counters to identify the cause. |

The last two warnings fire at the first qualifying evaluation. A missing
acknowledgement leaves the write outcome uncertain. Normal replacements
do not count as losses. USER_SEEN delays are inferred from repeated
deferrals or retries. A silent stall without these signals can go undetected.
Counters need two samples and can miss events before a restart. Monitor
`up` separately. Tune these thresholds after observing normal traffic.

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
reloading Prometheus. Check the Rules page for both
`mediabot.workers` and `mediabot.writers`.
Notifications require an existing Alertmanager route for `severity=warning`.
To withdraw the rules, remove their entry or move the file outside the glob,
validate the configuration and reload again.

## Configuration en français

Les trois règles de capacité des workers nécessitent MB1801 ou une version ultérieure.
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

Le groupe `mediabot.writers` nécessite MB1818 pour CHANNEL_LOG et MB1819
pour USER_SEEN. Prévoyez une collecte au moins chaque minute.

- **Pression** — au moins 410 pseudos ou 3 277 événements en attente
  pendant deux minutes. Vérifiez les workers et les verrous MariaDB.
- **Retard de CHANNEL_LOG** — le plus ancien événement a au moins
  30 secondes pendant une minute et la file reste occupée.
- **Retard de USER_SEEN** — pendant trois minutes, chaque évaluation
  constate une file occupée et un report ou une reprise dans les trois
  dernières minutes. Un blocage silencieux peut échapper à cet indicateur.
- **Pertes** — dès la première évaluation qui détecte un refus CHANNEL_LOG
  ou une expiration, un refus, une reprise épuisée ou un abandon USER_SEEN
  sur cinq minutes. Une écriture sans confirmation peut avoir réussi.
  Les actualisations normales sont exclues. Un redémarrage entre deux
  collectes peut masquer une perte.

Exécutez les deux vérifications `promtool` ci-dessus. Copiez uniquement
`mediabot-workers.rules.yml` et ajoutez son chemin à la liste `rule_files`
si elle ne le couvre pas déjà. Validez la configuration avant de recharger
Prometheus, puis vérifiez les groupes `mediabot.workers` et
`mediabot.writers` dans la page Rules.
L’envoi de notifications dépend de votre routage Alertmanager existant.

## Discovery callbacks (MB1884)

With metrics enabled, 41 series start at zero. The only sources are
`rss` and `randomquote`. No feed, channel, URL or error text is exported.
Each completion that still owns its discovery ticket increments
`mediabot_discovery_results_total{source,result}` once. Duplicate callbacks
and skipped timer ticks contribute nothing.

| Result | Meaning |
| --- | --- |
| `empty` | Valid empty list of due RSS feeds or joined RandomQuote channels |
| `nonempty` | At least one row returned, even if all rows are skipped locally |
| `error` | Launch refusal, worker failure, invalid list or oversized response |
| `stale` | Retired discovery or obsolete IRC session, regardless of worker result |
| `state_error` | RandomQuote calendar read or claim failed at least once in this batch |

`mediabot_discovery_starts_total{source}` counts accepted feed polls or
quote attempts. One completion can launch zero or many attempts, even if
a later calendar operation fails. Starts do not imply successful delivery.

`mediabot_discovery_callback_seconds` measures monotonic elapsed time in
the parent after the ticket check, including stale exits, calendar work,
dispatch and the synchronous RSS drain. It excludes waiting for the
discovery worker. It measures neither CPU time nor SQL duration.

Completions per minute by outcome

```promql
sum by (job, instance, source, result) (rate(mediabot_discovery_results_total[10m])) * 60
```

Downstream starts per minute

```promql
rate(mediabot_discovery_starts_total[10m]) * 60
```

Estimated parent P95 in milliseconds with at least 20 observations

```promql
1000 * histogram_quantile(0.95,
  sum by (job, instance, source, le) (rate(mediabot_discovery_callback_seconds_bucket[30m]))
)
and on (job, instance, source)
(sum by (job, instance, source) (increase(mediabot_discovery_callback_seconds_count[30m])) >= 20)
```

The largest finite bucket is one second. Inspect the count minus the
`le="1"` bucket for slower callbacks. Missing series on an older instance
do not establish inactivity.

## Message account lookups (MB1879)

The exporter initializes 21 series at zero with no synthetic observations.
The only variable label is `result`, with five fixed values. One message
can call the resolver several times. Direct cache reads outside the
resolver, WHOIS and login status are outside this measurement.

| Result | Meaning |
|---|---|
| `positive_cache` | Previously resolved account reused within the existing TTL |
| `event_guest` | Guest result reused within the same synchronous dispatch |
| `matched` | Uncached lookup returned an account, regardless of login status |
| `guest` | Completed lookup without a matching account |
| `error` | Resolution failed or raised an exception |

The histogram covers uncached attempts from connection checking through
the resolver return, including matching, user construction, login checks
and failures. Early exceptions before the cache decision have no timing.
The row counter includes candidates processed before a failed fetch. It
counts accounts, not stored masks or physical rows inspected by MariaDB.
An idle denominator leaves the ratios undefined. Use the call rate to
distinguish idle periods from missing scrapes.

Calls per second by result:

```promql
sum by (job, instance, result) (rate(mediabot_account_lookups_total[5m]))
```

Percentage served from either cache:

```promql
100 * sum by (job, instance) (rate(mediabot_account_lookups_total{result=~"positive_cache|event_guest"}[5m]))
  / sum by (job, instance) (rate(mediabot_account_lookups_total[5m]))
```

Average candidates per timed attempt and estimated P95 in seconds:

```promql
rate(mediabot_account_candidates_total[5m])
  / rate(mediabot_account_lookup_duration_seconds_count[5m])
```

```promql
histogram_quantile(0.95, sum by (job, instance, le) (
  rate(mediabot_account_lookup_duration_seconds_bucket[5m])
))
```

## RSS delivery checks (MB1893)

Two counters expose 13 series at startup, including on idle instances.

- `mediabot_rss_delivery_reads_total{stage}` counts reported repository calls
  for `exclusions`, `selection` (one batch of up to 100 feeds per call)
  and `enabled`. Failed attempts and calls from stale reports count.
  A worker that dies before reporting cannot supply these counts.
- `mediabot_rss_delivery_results_total{result}` counts one decision per
  completed check. `stale` (ownership or policy invalidated) and `deferred`
  (busy or waiting) take precedence over the worker outcome. Otherwise
  the decision is `worker_error`, `connection_error`, `exclusions_error`,
  `selection_error`, `enabled_error`, `empty`, `disabled` or `eligible`.
  Launch refusals count as worker errors. Eligibility precedes quota
  reservation, IRC acceptance and SQL acknowledgement.

Use `mediabot_async_task_duration_seconds{task="rss_delivery"}` for worker
duration. Its histogram starts with a completed child. Launch refusals
have no child lifetime. No feed, channel, URL or error text is a label.
