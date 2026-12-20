# Mediabot · En direct — Grafana for one bot

[Lire le guide en français](INSTANCE_MINUTE.fr.md) · [Dashboard JSON](grafana_mediabot_instance_minute.json)

This dashboard shows whether your bot is being monitored, whether it is
connected to IRC, whether its database is available, and how many channels
it has joined. It also shows messages, public commands and link analysis
requests per minute. It selects one bot at a time.

![Dashboard layout with fictional data](instance-minute-preview.png)

The interface is in French. The image illustrates the layout with fictional data.

You need a running Mediabot, Prometheus and a Grafana account that can import
dashboards. Mediabot 3.7 already exposes the core metrics. The dashboard
can be imported from this repository without upgrading a running 3.7 bot.
It uses Grafana's built-in panels and needs no extra plugin.

The examples assume the services run on the same host and in the same
network namespace. If you already collect your bot in Prometheus, start at
[step 3](#3-connect-grafana-and-import-the-dashboard).

## 1. Enable the metrics on your bot

Open the configuration file used by your instance. Update its existing
`[metrics]` section:

```ini
[metrics]
METRICS_ENABLED=1
METRICS_BIND=127.0.0.1
METRICS_PORT=9108
```

Use a free port if another local bot already uses `9108`. Restart the bot
using its normal service manager. With the
[Mediabot systemd template](../../tools/systemd/README.md), replace
`mybot` with your instance name:

```bash
sudo systemctl restart mediabot@mybot.service
```

On the bot's host, check that the exporter responds:

```bash
curl -fsS http://127.0.0.1:9108/metrics | grep '^mediabot_up 1$'
```

You should see `mediabot_up 1`. This confirms that the exporter is up;
the IRC connection has a separate indicator in the dashboard.

## 2. Tell Prometheus where to collect

Add this job **under the existing** `scrape_configs:` in your
`prometheus.yml`. If you already have a job named `mediabot`, add your
target to that job instead of defining it twice. Match the address and
port used in step 1.

```yaml
scrape_configs:
  - job_name: mediabot
    scrape_interval: 30s
    static_configs:
      - targets: ["127.0.0.1:9108"]
```

Run `promtool check config /etc/prometheus/prometheus.yml`, substituting the
path used by your Prometheus. Reload Prometheus using your installation's
normal procedure. For a systemd unit that supports reload, use
`sudo systemctl reload prometheus.service`. Check **Status → Targets** in
Prometheus, or open `/targets` on its web UI. The bot's target should be **UP**.
Use a collection interval of one minute or less for this dashboard.

If Prometheus runs on another host or in another container, loopback points
back to that collector. Use an address reachable from Prometheus over a
private network or tunnel and bind the exporter accordingly. Keep the
metrics endpoint private: it can reveal channel names and operational data.

## 3. Connect Grafana and import the dashboard

1. If Grafana already has the correct Prometheus data source, keep it.
   Otherwise open **Connections → Data sources**, add a **Prometheus**
   source, enter the URL reachable from the Grafana server (for example
   `http://127.0.0.1:9090` on the same host), then click **Save & test**.
2. Download the [dashboard JSON](grafana_mediabot_instance_minute.json).
   On GitHub, use **Download raw file** so you get the JSON, not the file page.
3. Open **Dashboards → New → Import** in Grafana. Upload the JSON, choose a
   folder, and import.
4. At the top of the dashboard, select **Source Prometheus** (your data
   source), **Collecte** (your Prometheus job, e.g. `mediabot`), and
   **Instance** (the label shown on the target, often `127.0.0.1:9108`).
   If needed, save these selections as the dashboard defaults.

## Native worker capacity

[Configure optional Prometheus alerts](../prometheus/README.md)

Reimport the dashboard after updating to MB1801 or later. The preview
shows the original panels. The new row tracks process-wide AsyncWorker
admission across all loops. A worker occupies a slot until both its result
and its child process have been handled. Ordinary and RSS availability
overlap. With ten ordinary tasks running, ordinary capacity is zero and
RSS capacity is two. Individual services may impose additional limits.

The rejection rate counts only native capacity refusals. The five-minute
p95 estimates elapsed time to a terminal result, including errors and
timeouts. Refusals without a child contribute no duration. A missing p95
can mean there are too few samples. Scrapes share a five-second cache,
so short peaks may only appear in the rejection counter.

## Reminder queues (MB1811)

The primary and overflow gauges each count up to 256 waiting channel/nickname
pairs, excluding the current batch. A short burst can drain between scrapes.
Check promotions to see pairs returning from overflow and retries to see
pairs requeued after a failed read. A refusal means both queues were full.
An expiration means a lookup reached its 30-second deadline. Neither deletes
a stored reminder. A later JOIN or message can trigger another lookup.

Rates per minute and p95 use five minutes of data. Each completed attempt
covers up to 16 pairs, including failures. Duration excludes queue time.
The histogram starts with the first result. Older builds lack these series.
No nickname, channel or reminder content appears in these metrics.

## Read the numbers

- **Collecte des statistiques**, **Connexion IRC**, **Base du bot**, and
  **Salons rejoints** show collection, IRC, database, and joined channels.
- The activity cards and charts show a **per-minute average over five
  minutes**. A value of `0.20/min` is about one action every five minutes.
- The rankings show up to six channels and six public commands with measured
  activity over the last fifteen minutes. **Analyses de liens** counts
  requests to analyse links, without measuring successful previews.
- Zero means no increase was measured. A dash or gap means the measurement
  is unavailable. **Non mesuré** means a status cannot be determined.
  No message contents are shown.

| What you see | What to check |
| --- | --- |
| `curl` cannot reach the exporter | Check the config file your bot uses, the bind address, and the port. Restart only that instance after a configuration edit. |
| The target is **DOWN** | Open its error in Prometheus **Targets**. Test the exporter address from the Prometheus host or container. |
| **Instance** is empty | Select the right data source and job. Check that the target is **UP** and serving Mediabot's metrics. |
| The rankings are empty or the rates are zero | Wait for at least two scrapes; try a normal message or public command in a joined channel and allow another scrape. A new counter series needs a baseline. |
| Collection is available but IRC is disconnected | Look at your bot's IRC connection and logs. The exporter can respond while the bot is offline on IRC. |

No changes to the bot or its database are needed to remove the dashboard.
Delete the dashboard in Grafana. If the scrape job was added only for it,
remove that job from Prometheus, validate the file, and reload.

Maintainers can regenerate or check the JSON from the repository root:

```bash
python3 contrib/grafana/build_instance_minute.py
python3 contrib/grafana/build_instance_minute.py --check
```

References: [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/),
[Grafana Prometheus data source](https://grafana.com/docs/grafana/latest/datasources/prometheus/configure/),
[Grafana dashboard import](https://grafana.com/docs/grafana/latest/visualizations/dashboards/build-dashboards/import-dashboards/).

## IRC history (MB1818)

Reimport the JSON to display the four CHANNEL_LOG indicators. Older
versions and unreachable targets show “No data”. Rates require at least
two samples.

Depth includes the active batch. If the oldest event keeps aging, check
MariaDB locks and worker availability. Retries count rescheduled batches,
including worker admission failures. At 4,096 outstanding events, each
new event is refused and lost. Both rates are per-minute averages over
five minutes. The metrics contain no IRC content.

## Latest activity (MB1819)

Reimport the JSON for eight USER_SEEN indicators. Depth counts distinct
nicknames including active writes. A replacement refreshes activity for an
existing nickname even at the 512-entry limit. Deferrals count whole batches
waiting for a worker. Retries count individual updates rescheduled after a
first failure or missing acknowledgement.

When deferrals rise, check for expirations at 30 seconds. Capacity rejections
affect new nicknames. Exhausted retries indicate two unconfirmed attempts.
Discards count updates removed on timer failure or when the queue observes
shutdown. Abrupt exits may escape collection.

Rates are per-minute averages over five minutes. Older versions and unreachable
targets show “No data”. These metrics contain no IRC identifiers.

## Worker tasks and responders (MB1830)

Reimport the instance dashboard for three task charts and twelve responder
indicators. The existing capacity panels still group workers by admission
pool. The new `mediabot_async_task_duration_seconds` histogram groups the
same completions by a fixed task family. Compare `responder_lookup`,
`responder_delivery` and `responder_hits` with `seen_write`, `channel_log_write`,
`reminder_lookup` and `rss_poll`. Unclassified jobs use `other`. The charts
show completions per minute, mean duration and estimated p95 over five minutes.
Duration includes unsuccessful launches that produced a child. A task first
appears on completion and rates need two scrapes. A low-volume p95 is noisy.

The `mediabot_responder_` counters cover the asynchronous path. Admitted turns
include immediate cache hits. Batch size divides dispatched messages by
batches, excluding immediate hits. Cache share divides avoided reads by
avoided reads plus initial SELECTs reported by successful workers. This counts
both the one-second negative cache and duplicates skipped within a batch.
Failed batches can leave unreported reads. Delivery rechecks are separate.
Depth includes active work and can miss short spikes. Expired turns, stale
contexts, full queues and timer failures are distinct. SQL errors include
connection failures. Other worker errors include timeouts and admission
refusals. Neither error counter measures lost messages.

To verify the generated queries with Prometheus 3, run
`python3 -B contrib/grafana/test_worker_panels.py` with `promtool` on PATH.

## Hailo speaker exclusions (MB1862)

Reimport the instance dashboard for 16 Hailo indicators. The Prometheus
prefix is `mediabot_hailo_exclusion_`. Labels contain no nicknames, channel
names or message text. Depth includes the active batch. Capacity is 128
messages and each batch handles up to 16. Scrapes can miss short spikes.

The cache hit ratio covers initial SQL cache probes, including cached
exclusions. Local rules and internal rechecks do not count as probes.
Repeated speakers can share a read within one batch. A previous batch
can also populate the cache while a message waits. Only complete reports
confirm SQL read counts. Batch counts and sizes include stale messages
and batches served without a worker.

Full queues, expirations, invalidations and timer discards count messages.
SQL errors and other worker errors count batches. Queue duration runs from
enqueue to decision or discard, including failures. It excludes immediate
answers and subsequent Hailo processing. Compare it with the duration of
the `hailo_exclusion` worker.

Rates, averages and estimated p95 use five minutes. Older builds, failed
scrapes or too few samples can produce a dash. Ratios with no denominator
and latencies with no observations stay blank. Counters and depth start at zero.

## RSS delivery checks (MB1893)

Panels 81–96 show rates per minute over five minutes, plus mean and
estimated p95 worker duration. Each check has one outcome and may read
multiple batches. Stale decisions still contribute reported reads.
An eligible article can still be held by the quota or IRC transport.
Duration excludes IRC delivery and acknowledgement. Quiet counters show
zero after two scrapes. Missing series, a down target or no completed
workers for a duration panel leave the corresponding value empty.

See the [Prometheus guide](../prometheus/README.md#rss-delivery-checks-mb1893)
for outcome precedence and limits.
