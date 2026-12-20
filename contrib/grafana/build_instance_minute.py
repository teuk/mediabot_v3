#!/usr/bin/env python3
"""Build the single-instance Mediabot Grafana dashboard with no dependencies."""
import argparse
import json
from pathlib import Path

FILE = Path(__file__).with_name("grafana_mediabot_instance_minute.json")
DATASOURCE = {"type": "prometheus", "uid": "${DS_PROMETHEUS}"}
SELECT = 'job="$job",instance="$instance"'
WINDOW = "5m"
COLORS = {"read": "#2DD4BF", "sent": "#60A5FA", "commands": "#A78BFA", "links": "#FBBF24"}

COUNTERS = {
    "read": ("Messages lus", "mediabot_channel_lines_in_total", "Lignes publiques comptées par Mediabot dans ses salons."),
    "sent": ("Messages envoyés", "mediabot_privmsg_out_total", "Messages IRC envoyés par le bot, en salon ou en privé. Les notices sont exclues."),
    "commands": ("Commandes publiques", "mediabot_commands_public_total", "Commandes IRC publiques comptabilisées par le bot."),
    "links": ("Analyses de liens", "mediabot_urltitle_requests_total", "Demandes d’analyse de liens détectées. Le compteur ne mesure pas les aperçus réussis."),
}


def selector(metric, matcher=""):
    suffix = f",{matcher}" if matcher else ""
    return f"{metric}{{{SELECT}{suffix}}}"


HEALTH = f"max({selector('up')})"
HEALTHY = f"({HEALTH} == 1)"


def rate(metric, window=WINDOW):
    series = selector(metric)
    # rate() needs two samples. Only synthesize zero for a not-yet-emitted
    # counter on a live, identified Mediabot; preserve missing single-sample rates.
    quiet = f"(0 * {HEALTHY} and on() {selector('mediabot_build_info')} unless on() {series})"
    return f"(60 * sum(rate({series}[{window}])) or on() {quiet}) and on() {HEALTHY}"


def gauge(metric, matcher=""):
    return f"max({selector(metric, matcher)}) and on() {HEALTHY}"


def ranked(metric, label):
    return (f"sort_desc(topk(6, 60 * sum by ({label}) (rate({selector(metric)}[15m])) > 0))"
            f" and on() {HEALTHY}")


def target(expr, name, ref, instant=True):
    return {
        "refId": ref, "datasource": DATASOURCE, "expr": expr, "legendFormat": name,
        "editorMode": "code", "format": "time_series", "instant": instant, "range": not instant,
    }


def field(color=None, unit="none", decimals=None):
    result = {"unit": unit, "noValue": "—"}
    if color:
        result["color"] = {"mode": "fixed", "fixedColor": color}
    if decimals is not None:
        result["decimals"] = decimals
    return result


def panel(id_, kind, title, x, y, w, h, **extra):
    return {
        "id": id_, "type": kind, "title": title,
        "gridPos": {"x": x, "y": y, "w": w, "h": h}, **extra,
    }


def note(id_, y, h, content):
    return panel(id_, "text", "", 0, y, 24, h, transparent=True,
                 options={"mode": "markdown", "content": content})


def stat(id_, x, y, title, expr, description, fields, width=6):
    return panel(id_, "stat", title, x, y, width, 4, description=description,
                 datasource=DATASOURCE, targets=[target(expr, title, "A")],
                 fieldConfig={"defaults": fields, "overrides": []},
                 options={"colorMode": "value", "graphMode": "none", "justifyMode": "center",
                          "textMode": "value", "reduceOptions": {"values": False, "calcs": ["last"]}})


def state_fields(up, down):
    return {
        **field(),
        "color": {"mode": "thresholds"},
        "mappings": [{"type": "value", "options": {
            "0": {"text": down, "color": "red", "index": 0},
            "1": {"text": up, "color": "green", "index": 1},
            "-1": {"text": "Non mesuré", "color": "gray", "index": 2},
        }}],
        "thresholds": {"mode": "absolute", "steps": [
            {"color": "red", "value": None}, {"color": "green", "value": 1},
        ]},
    }


def chart(id_, x, title, keys):
    names = [COUNTERS[k][0] for k in keys]
    series = [target(rate(COUNTERS[k][1]), n, ref, False)
              for k, n, ref in zip(keys, names, ("A", "B"))]
    return panel(id_, "timeseries", title, x, 14, 12, 8,
                 description="Rythme par minute, calculé sur cinq minutes glissantes. Un trou indique que la collecte ne permet pas de calculer le rythme.",
                 datasource=DATASOURCE, targets=series,
                 fieldConfig={
                     "defaults": {
                         **field(unit="suffix: /min", decimals=2),
                         "min": 0,
                         "custom": {"drawStyle": "line", "lineWidth": 2, "fillOpacity": 13,
                                    "showPoints": "never", "spanNulls": False, "axisLabel": "/min",
                                    "lineInterpolation": "linear", "thresholdsStyle": {"mode": "off"}},
                     },
                     "overrides": [
                         {"matcher": {"id": "byName", "options": n},
                          "properties": [{"id": "color", "value": field(COLORS[k])["color"]}]}
                         for k, n in zip(keys, names)
                     ],
                 },
                 options={"legend": {"showLegend": True, "displayMode": "list", "placement": "bottom"},
                          "tooltip": {"mode": "multi", "sort": "desc"}})


def ranking(id_, x, title, description, metric, label, color):
    return panel(id_, "bargauge", title, x, 24, 12, 8, description=description,
                 datasource=DATASOURCE, targets=[target(ranked(metric, label), "{{" + label + "}}", "A")],
                 fieldConfig={"defaults": {**field(color, "suffix: /min", 2), "min": 0},
                              "overrides": []},
                 options={"orientation": "horizontal", "displayMode": "basic", "showUnfilled": True,
                          "namePlacement": "left", "valueMode": "color",
                          "reduceOptions": {"calcs": ["last"], "values": False}})


def build():
    db = f"(max({selector('mediabot_db_up')}) or on() max({selector('mediabot_db_connected')})) and on() {HEALTHY}"
    panels = [
        note(1, 0, 3, "## Mediabot · En direct\nUne instance, son état et son activité récente. **/min** = rythme moyen ; **—** = mesure indisponible."),
        stat(2, 0, 3, "Collecte des statistiques", f"{HEALTH} or on() vector(-1)", "Prometheus arrive à lire les métriques de l’instance.",
             state_fields("Disponible", "Interrompue")),
        stat(3, 6, 3, "Connexion IRC", f"({gauge('mediabot_irc_connected')}) or on() vector(-1)", "Le bot est connecté au réseau IRC.",
             state_fields("Connecté", "Déconnecté")),
        stat(4, 12, 3, "Base du bot", f"({db}) or on() vector(-1)", "Dernier état connu de la connexion à la base de Mediabot.",
             state_fields("Disponible", "Indisponible")),
        stat(5, 18, 3, "Salons rejoints", gauge("mediabot_current_channels"), "Nombre de salons IRC rejoints actuellement.", field("#94A3B8", decimals=0)),
        note(6, 7, 2, "### Activité par minute\nMoyenne sur **5 minutes**, pour que les petits échanges restent lisibles."),
    ]
    for i, key in enumerate(("read", "commands", "links", "sent")):
        name, metric, help_ = COUNTERS[key]
        panels.append(stat(7+i, i*6, 9, name, rate(metric), help_, field(COLORS[key], "suffix: /min", 2)))
    panels.extend([
        chart(11, 0, "Conversations · lu et envoyé", ("read", "sent")),
        chart(12, 12, "Interactions · commandes et liens", ("commands", "links")),
        note(13, 22, 2, "### Ce qui s’anime · 15 dernières minutes"),
        ranking(14, 0, "Salons les plus actifs", "Jusqu’à six salons avec une activité mesurée. Les noms de salons proviennent du bot ; aucun contenu de message.",
                "mediabot_channel_lines_in_total", "channel", COLORS["read"]),
        ranking(15, 12, "Commandes publiques les plus utilisées", "Jusqu’à six commandes publiques avec une activité mesurée. Seul leur nom est affiché.",
                "mediabot_channel_commands_by_name_total", "command", COLORS["commands"]),
        note(16, 32, 2, "**Comment lire le tableau :** 0,20/min correspond à environ une action toutes les cinq minutes. Un classement vide signifie qu’aucune hausse n’a été mesurée, ou que la collecte est interrompue."),
    ])
    # Both admission gauges include shared slots. Never add them together.
    available = "mediabot_async_worker_slots_available"
    refused = selector("mediabot_async_worker_rejections_total")
    buckets = selector("mediabot_async_worker_duration_seconds_bucket")
    panels.extend([
        note(17, 34, 2, "### Traitements asynchrones · capacité et saturation"),
        stat(18, 0, 36, "Créneaux occupés", gauge("mediabot_async_workers_active"),
             "Sur 12 au total, y compris les processus en cours d’arrêt.", field("#60A5FA", decimals=0), 4),
        stat(19, 4, 36, "Libres hors RSS", gauge(available, 'workload="ordinary"'),
             "Nouvelles tâches ordinaires possibles, dans la limite de 10.", field("#2DD4BF", decimals=0), 4),
        stat(20, 8, 36, "Libres pour RSS", gauge(available, 'workload="rss_poll"'),
             "Inclut les créneaux partagés. Ne pas additionner les deux disponibilités.",
             field("#A78BFA", decimals=0), 4),
        stat(21, 12, 36, "Refus par minute",
             f"60 * sum(rate({refused}[5m])) and on() {HEALTHY}",
             "Refus pour saturation du processus, en moyenne sur cinq minutes.",
             field("#FBBF24", "suffix: /min", 2)),
        stat(22, 18, 36, "Durée p95",
             f"histogram_quantile(0.95, sum by (le) (rate({buckets}[5m]))) and on() {HEALTHY}",
             "Durée estimée sous laquelle se terminent 95 % des tâches sur cinq minutes.",
             field("#60A5FA", "s", 2)),
    ])
    # Keep absent series absent on older releases and disconnected targets.
    depth = "mediabot_reminder_queue_depth"
    batch = "mediabot_reminder_batch_duration_seconds"
    reminder_buckets = selector(batch + "_bucket")

    def per_minute(metric):
        return f"60 * sum(rate({selector(metric)}[5m])) and on() {HEALTHY}"

    panels.extend([
        note(23, 40, 2, "### Rappels · files en attente et lectures par lots"),
        stat(24, 0, 42, "File principale", gauge(depth, 'tier="primary"'),
             "Couples salon et pseudo en attente sur 256, hors lecture en cours.", field("#2DD4BF", decimals=0)),
        stat(25, 6, 42, "Réserve", gauge(depth, 'tier="overflow"'),
             "Couples en attente dans la réserve de 256 places.", field("#A78BFA", decimals=0)),
        stat(26, 12, 42, "Sorties de réserve", per_minute("mediabot_reminder_promotions_total"),
             "Retours vers la file principale par minute, même entre deux collectes.", field("#60A5FA", "suffix: /min", 2)),
        stat(27, 18, 42, "Nouvelles tentatives", per_minute("mediabot_reminder_retries_total"),
             "Couples remis en file après un échec de lecture.", field("#FBBF24", "suffix: /min", 2)),
        stat(28, 0, 46, "Refus de mise en file", per_minute("mediabot_reminder_rejections_total"),
             "Demandes refusées lorsque les deux files sont pleines.", field("#F87171", "suffix: /min", 2)),
        stat(29, 6, 46, "Expirations", per_minute("mediabot_reminder_expirations_total"),
             "Demandes écartées au contrôle du délai de 30 secondes.", field("#FBBF24", "suffix: /min", 2)),
        stat(30, 12, 46, "Lots de lecture", per_minute(batch + "_count"),
             "Tentatives terminées par minute, échecs compris. Un lot contient au plus 16 couples.",
             field("#2DD4BF", "suffix: /min", 2)),
        stat(31, 18, 46, "Durée des lots p95",
             f"histogram_quantile(0.95, sum by (le) (rate({reminder_buckets}[5m]))) and on() {HEALTHY}",
             "95 % des tentatives se terminent en moins de cette durée estimée, hors attente en file.",
             field("#60A5FA", "s", 3)),
        note(32, 50, 2, "### Historique IRC · écritures CHANNEL_LOG"),
        stat(33, 0, 52, "Événements en attente", gauge("mediabot_channel_log_queue_depth"),
             "Sur 4 096 places, lot en cours compris.", field("#2DD4BF", decimals=0)),
        stat(34, 6, 52, "Âge du plus ancien", gauge("mediabot_channel_log_oldest_age_seconds"),
             "Depuis l’arrivée du premier événement en attente. Zéro si la file est vide.",
             field("#60A5FA", "s", 0)),
        stat(35, 12, 52, "Reprises de lots", per_minute("mediabot_channel_log_retries_total"),
             "Lots remis en attente par minute, y compris si aucun worker n’est disponible.",
             field("#FBBF24", "suffix: /min", 2)),
        stat(36, 18, 52, "Événements refusés", per_minute("mediabot_channel_log_rejections_total"),
             "Nouveaux événements perdus par minute lorsque la file est pleine.",
             field("#F87171", "suffix: /min", 2)),
        note(37, 56, 2, "### Dernière activité · écritures USER_SEEN"),
        stat(38, 0, 58, "Pseudos en attente", gauge("mediabot_user_seen_queue_depth"),
             "Sur 512 places, écritures en cours comprises.", field("#2DD4BF", decimals=0)),
        stat(39, 6, 58, "Actualisations", per_minute("mediabot_user_seen_replacements_total"),
             "Une activité plus récente remplace celle du même pseudo.", field("#60A5FA", "suffix: /min", 2)),
        stat(40, 12, 58, "Lots reportés", per_minute("mediabot_user_seen_deferrals_total"),
             "Aucun worker disponible. Le budget de reprise reste intact.", field("#A78BFA", "suffix: /min", 2)),
        stat(41, 18, 58, "Reprises", per_minute("mediabot_user_seen_retries_total"),
             "Activités remises en file après un premier échec ou une réponse incertaine.", field("#FBBF24", "suffix: /min", 2)),
        stat(42, 0, 62, "Expirations", per_minute("mediabot_user_seen_expirations_total"),
             "Activités retirées avant écriture après 30 secondes en attente.", field("#FBBF24", "suffix: /min", 2)),
        stat(43, 6, 62, "Refus à saturation", per_minute("mediabot_user_seen_rejections_total"),
             "Arrivées refusées lorsque les 512 places sont occupées.", field("#F87171", "suffix: /min", 2)),
        stat(44, 12, 62, "Reprises épuisées", per_minute("mediabot_user_seen_exhausted_total"),
             "Activités abandonnées après deux tentatives sans confirmation.", field("#F87171", "suffix: /min", 2)),
        stat(45, 18, 62, "File abandonnée", per_minute("mediabot_user_seen_discards_total"),
             "Activités retirées si le minuteur échoue ou si la file détecte un arrêt.", field("#F87171", "suffix: /min", 2)),
    ])
    # MB1830: keep task breakdowns separate from the workload histogram.
    duration = "mediabot_async_task_duration_seconds"

    def by_task(suffix, labels="task"):
        return f"sum by ({labels}) (rate({selector(duration + suffix)}[5m]))"

    count = by_task("_count")
    panels.append(note(46, 66, 2, "### Workers · activité et latence par tâche"))
    for i, (title, expr, unit) in enumerate([
        ("Fins par minute", f"60 * {count}", "suffix: /min"),
        ("Durée moyenne", f'{by_task("_sum")} / ({count} > 0)', "s"),
        ("Durée p95", f'histogram_quantile(0.95, {by_task("_bucket", "task, le")}) and on(task) ({count} > 0)', "s"),
    ]):
        panels.append(panel(47+i, "timeseries", title, 8*i, 68, 8, 9,
            description="Workers natifs terminés sur cinq minutes, y compris les échecs après lancement. Le p95 est une estimation par histogramme.",
            datasource=DATASOURCE, targets=[target(f"({expr}) and on() {HEALTHY}", "{{task}}", "A", False)],
            fieldConfig={"defaults": field(unit=unit, decimals=3), "overrides": []},
            options={"legend": {"displayMode": "list", "placement": "bottom", "showLegend": True},
                     "tooltip": {"mode": "multi", "sort": "desc"}}))

    def responder_rate(key):
        return f"sum(rate({selector('mediabot_responder_' + key + '_total')}[5m]))"

    hits, queries, batches = map(responder_rate, ("cache_hits", "queries", "batches"))
    panels.extend([
        note(50, 77, 2, "### Responders · recherches, cache et file d’attente"),
        stat(51, 0, 79, "File sur 128", gauge("mediabot_responder_queue_depth"),
             "Messages en attente, lot actif compris. Les pics entre collectes peuvent passer inaperçus.", field("#60A5FA", decimals=0)),
        stat(52, 6, 79, "Messages par lot",
             f'{responder_rate("messages")} / ({batches} > 0) and on() {HEALTHY}',
             "Moyenne des lots traités sur cinq minutes, de 1 à 16, hors réponses immédiates du cache.", field("#A78BFA", decimals=2)),
        stat(53, 12, 79, "Lectures évitées",
             f"{hits} / (({hits} + {queries}) > 0) and on() {HEALTHY}",
             "Part du cache négatif et des doublons évités parmi les décisions de lecture connues.", field("#2DD4BF", "percentunit", 1)),
        stat(54, 18, 79, "Recherches admises", per_minute("mediabot_responder_lookups_total"),
             "Messages acceptés, y compris les réponses immédiates du cache.", field("#60A5FA", "suffix: /min", 2)),
    ])
    for i, (key, title, description) in enumerate([
        ("queries", "Lectures SQL", "SELECT initiaux rapportés par les lots réussis, hors relecture avant envoi."),
        ("batches", "Lots traités", "Lots soumis au traitement, y compris ceux servis entièrement par le cache."),
        ("rejections", "File pleine", "Messages refusés quand les 128 places sont occupées."),
        ("expirations", "Expirations", "Messages écartés après trois secondes."),
        ("invalidations", "Contexte périmé", "Messages écartés après une modification de règle ou de contexte IRC."),
        ("discards", "File abandonnée", "Messages perdus si le minuteur de traitement ne démarre pas."),
        ("sql_errors", "Erreurs MariaDB", "Connexion ou opération SQL en échec lors de la recherche, de la livraison ou du comptage."),
        ("worker_errors", "Autres échecs", "Échecs de workers des responders, dont refus de lancement et délais dépassés."),
    ]):
        panels.append(stat(55+i, 6*(i % 4), 83+4*(i // 4), title,
            per_minute("mediabot_responder_" + key + "_total"), description,
            field("#60A5FA" if i < 2 else "#F87171", "suffix: /min", 2)))

    prefix = "mediabot_hailo_exclusion_"

    def exclusion_rate(suffix, group=""):
        return f"sum{group}(rate({selector(prefix + suffix)}[5m]))"

    probes = exclusion_rate("cache_lookups_total")
    hits = exclusion_rate("cache_hits_total")
    batches = exclusion_rate("batches_total")
    messages = exclusion_rate("messages_total")
    elapsed = exclusion_rate("queue_duration_seconds_sum")
    count = exclusion_rate("queue_duration_seconds_count")
    buckets = exclusion_rate("queue_duration_seconds_bucket", " by (le)")
    panels.extend([
        note(63, 91, 2, "### Hailo · vérification des exclusions par pseudo"),
        stat(64, 0, 93, "Messages en file", gauge(prefix + "queue_depth"),
             "Lot actif inclus. Les pics entre collectes peuvent passer inaperçus.", field("#60A5FA", decimals=0)),
        stat(65, 6, 93, "Capacité de la file", gauge(prefix + "queue_capacity"),
             "Nombre maximal de messages en attente par instance.", field("#60A5FA", decimals=0)),
        stat(66, 12, 93, "Succès du cache", f"{hits} / ({probes} > 0) and on() {HEALTHY}",
             "Part des consultations initiales avec décision SQL en cache, hors exclusions locales et contrôles internes.",
             field("#2DD4BF", "percentunit", 1)),
        stat(67, 18, 93, "Consultations du cache", per_minute(prefix + "cache_lookups_total"),
             "Une consultation initiale par message vérifié, hors contrôles internes.", field("#60A5FA", "suffix: /min", 2)),
        stat(70, 12, 97, "Messages par lot", f"{messages} / ({batches} > 0) and on() {HEALTHY}",
             "Taille moyenne des lots, y compris les messages périmés et les résultats en cache.", field("#A78BFA", decimals=2)),
        stat(78, 12, 105, "Temps moyen en file", f"{elapsed} / ({count} > 0) and on() {HEALTHY}",
             "De la mise en file à la décision ou à l’abandon, attente et worker inclus.", field("#A78BFA", "s", 3)),
        stat(79, 18, 105, "Temps en file p95",
             f"histogram_quantile(0.95, {buckets}) and on() ({count} > 0) and on() {HEALTHY}",
             "Estimation sur cinq minutes, peu fiable à faible volume. Inclut les échecs.", field("#A78BFA", "s", 3)),
    ])
    for number, key, title, description in [
        (68, "queries", "Lectures SQL", "Lectures confirmées par les rapports complets, hors lots en échec."),
        (69, "batches", "Lots traités", "Lots retirés de la file, même sans lecture SQL."),
        (71, "coalesced", "Doublons regroupés", "Messages pour lesquels un autre message du lot demande la même lecture."),
        (72, "rejections", "File pleine", "Messages refusés faute de place."),
        (73, "expirations", "Expirations", "Messages écartés après trois secondes en file."),
        (74, "invalidations", "Contexte périmé", "Changement de connexion, de présence sur le salon ou des exclusions."),
        (75, "discards", "File abandonnée", "Messages perdus si le minuteur de traitement échoue."),
        (76, "sql_errors", "Erreurs MariaDB", "Lots en échec de connexion ou de lecture SQL."),
        (77, "worker_errors", "Autres échecs de worker", "Lots refusés, hors délai ou avec un rapport invalide."),
    ]:
        panels.append(stat(number, 6*((number-64) % 4), 93+4*((number-64) // 4), title,
            per_minute(prefix + key + "_total"), description,
            field("#60A5FA" if number < 72 else "#F87171", "suffix: /min", 2)))
    panels.append(note(80, 109, 2, "### RSS · Contrôles avant diffusion"))
    def delivery_rate(metric, matcher="", group=""):
        return f"sum{group}(rate({selector(metric, matcher)}[5m]))"

    results = "mediabot_rss_delivery_results_total"
    reads = "mediabot_rss_delivery_reads_total"
    for number, (title, metric, key, description) in enumerate([
        ("Contrôles terminés", results, "", "Toutes les décisions, y compris les refus de lancement."),
        ("Exclusions", reads, "exclusions", "Lectures des règles rapportées par les workers."),
        ("Sélection des articles", reads, "selection", "Lots de 100 flux au maximum, même si la lecture échoue."),
        ("Vérifications d’activation", reads, "enabled", "Lectures finales de l’état du flux."),
        ("Articles éligibles", results, "eligible", "Avant réservation du quota et tentative d’envoi IRC."),
        ("Flux désactivé ou absent", results, "disabled", "Dernier contrôle négatif."),
        ("Aucun candidat", results, "empty", "Aucun article retenu après filtrage."),
        ("Contrôles différés", results, "deferred", "Canal occupé ou délai actif au retour."),
        ("Résultats périmés", results, "stale", "Contexte, file ou règles modifiés avant le retour."),
        ("Échecs du worker", results, "worker_error", "Refus, délai dépassé ou réponse invalide."),
        ("Connexion MariaDB", results, "connection_error", "Échecs de connexion ou de préparation de session."),
        ("Erreurs d’exclusion", results, "exclusions_error", "Échecs de lecture des règles."),
        ("Erreurs de sélection", results, "selection_error", "Échecs de sélection des articles en attente."),
        ("Erreurs d’activation", results, "enabled_error", "Échecs de lecture de l’état du flux."),
    ], 81):
        label = "stage" if metric == reads else "result"
        expr = delivery_rate(metric, f'{label}="{key}"' if key else "")
        panels.append(stat(number, 6*((number-81) % 4), 111+4*((number-81) // 4), title,
            f"60 * {expr} and on() {HEALTHY}", description + " Taux par minute sur cinq minutes.",
            field("#60A5FA" if number < 89 else "#F87171", "suffix: /min", 2)))
    task = 'task="rss_delivery"'
    count = delivery_rate(duration + "_count", task)
    elapsed = delivery_rate(duration + "_sum", task)
    buckets = delivery_rate(duration + "_bucket", task, " by (le) ")
    for number, title, expr in [
        (95, "Durée moyenne", f"{elapsed} / ({count} > 0)"),
        (96, "Durée p95", f"histogram_quantile(0.95, {buckets}) and on() ({count} > 0)"),
    ]:
        panels.append(stat(number, 6*(number-93), 123, title, f"({expr}) and on() {HEALTHY}",
            "Durée des workers RSS de validation terminés sur cinq minutes, hors livraison IRC. "
            "Le p95 est estimé par histogramme.", field("#A78BFA", "s", 3)))
    panels.sort(key=lambda item: item["id"])
    return {
        "id": None, "uid": "mediabot-instance-minute", "title": "Mediabot · En direct",
        "description": "Une seule instance Mediabot : état du bot, rythme des conversations, commandes publiques et analyses de liens.",
        "tags": ["mediabot", "irc", "instance"], "schemaVersion": 41,
        "version": 8, "editable": True, "timezone": "browser", "style": "dark",
        "time": {"from": "now-6h", "to": "now"}, "refresh": "30s",
        "timepicker": {"refresh_intervals": ["30s", "1m", "5m"],
                       "time_options": ["15m", "1h", "6h", "12h", "24h", "7d"]},
        "annotations": {"list": []}, "links": [], "panels": panels,
        "templating": {"list": [
            {"name": "DS_PROMETHEUS", "label": "Source Prometheus", "type": "datasource", "query": "prometheus",
             "current": {}, "options": [], "refresh": 1, "hide": 0, "multi": False, "includeAll": False},
            {"name": "job", "label": "Collecte", "type": "query", "datasource": DATASOURCE,
             "query": "label_values(mediabot_up, job)", "definition": "label_values(mediabot_up, job)",
             "current": {}, "options": [], "refresh": 1, "hide": 0, "multi": False, "includeAll": False},
            {"name": "instance", "label": "Instance", "type": "query", "datasource": DATASOURCE,
             "query": 'label_values(mediabot_up{job="$job"}, instance)',
             "definition": 'label_values(mediabot_up{job="$job"}, instance)',
             "current": {}, "options": [], "refresh": 1, "hide": 0, "multi": False, "includeAll": False},
        ]},
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="check the committed JSON without writing")
    args = parser.parse_args()
    payload = (json.dumps(build(), ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    if args.check:
        if not FILE.is_file() or FILE.read_bytes() != payload:
            parser.exit(1, f"{FILE.name} differs; run the generator without --check.\n")
    else:
        FILE.write_bytes(payload)
