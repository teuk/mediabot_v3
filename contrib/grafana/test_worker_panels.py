"""Check generated worker panels with synthetic series on promtool 2 and 3."""
import json
from pathlib import Path
import subprocess
import tempfile

from build_instance_minute import FILE


def series(name, values, extra=""):
    return {"series": name + '{job="bot",instance="dev"' + extra + "}", "values": values}


def fixture():
    data = [series("up", "1+0x6")]
    # Twenty completions and one second per minute, all at or below 100 ms.
    for suffix, step, le in (("_count", 20, ""), ("_sum", 1, ""),
                             ("_bucket", 20, ',le="0.1"'), ("_bucket", 20, ',le="+Inf"')):
        data.append(series("mediabot_async_task_duration_seconds" + suffix,
                           f"0+{step}x6", ',task="responder_lookup"' + le))
    counts = dict(lookups=12, queries=9, cache_hits=3, batches=2, messages=10,
                  rejections=1, expirations=2, invalidations=3, discards=4,
                  sql_errors=5, worker_errors=6)
    for name, step in counts.items():
        data.append(series(f"mediabot_responder_{name}_total", f"0+{step}x6"))
    data.append(series("mediabot_responder_queue_depth", "7+0x6"))
    prefix = "mediabot_hailo_exclusion_"
    for name, step in dict(cache_lookups=100, cache_hits=25, queries=45, batches=10, messages=80,
                           coalesced=6, rejections=1, expirations=2, invalidations=3, discards=4,
                           sql_errors=5, worker_errors=1).items():
        data.append(series(prefix + name + "_total", f"0+{step}x6"))
    data.extend([series(prefix + "queue_depth", "16+0x6"), series(prefix + "queue_capacity", "128+0x6")])
    for suffix, step, le in (("_count", 80, ""), ("_sum", 4, ""),
                             ("_bucket", 80, ',le="0.1"'), ("_bucket", 80, ',le="+Inf"')):
        data.append(series(prefix + "queue_duration_seconds" + suffix, f"0+{step}x6", le))
    for stage, n in zip(("exclusions", "selection", "enabled"), (12, 14, 11)):
        data.append(series("mediabot_rss_delivery_reads_total", f"0+{n}x6", f',stage="{stage}"'))
    outcomes = ("eligible", "disabled", "empty", "deferred", "stale", "worker_error",
                "connection_error", "exclusions_error", "selection_error", "enabled_error")
    for n, outcome in enumerate(outcomes, 1):
        data.append(series("mediabot_rss_delivery_results_total", f"0+{n}x6", f',result="{outcome}"'))
    for suffix, step, le in (("_count", 40, ""), ("_sum", 1, ""),
                             ("_bucket", 40, ',le="0.05"'), ("_bucket", 40, ',le="+Inf"')):
        data.append(series("mediabot_async_task_duration_seconds" + suffix,
                           f"0+{step}x6", ',task="rss_delivery"' + le))
    return data


def main():
    panels = json.loads(FILE.read_text(encoding="utf-8"))["panels"]
    expected = {47: 20, 48: 0.05, 49: 0.095, 51: 7, 52: 5, 53: 0.25, 54: 12,
                55: 9, 56: 2, 57: 1, 58: 2, 59: 3, 60: 4, 61: 5, 62: 6,
                64: 16, 65: 128, 66: 0.25, 67: 100, 68: 45, 69: 10, 70: 8, 71: 6,
                72: 1, 73: 2, 74: 3, 75: 4, 76: 5, 77: 1, 78: 0.05, 79: 0.095,
                81: 55, 82: 12, 83: 14, 84: 11, 95: 0.025, 96: 0.0475}
    expected.update({84+n: n for n in range(1, 11)})
    queries = {p["id"]: p["targets"][0]["expr"].replace("$job", "bot").replace("$instance", "dev")
               for p in panels if p["id"] in expected}
    assert queries.keys() == expected.keys()
    events = fixture()
    cases = {
        "live": events,
        "down": [series("up", "0+0x6")] + events[1:],
        "absent": events[:1],
        "quiet": events[:1] + [
            s if "queue_capacity" in s["series"] else dict(s, values="0+0x6")
            for s in events[1:]
        ],
    }
    tests = []
    for mode, inputs in cases.items():
        checks = []
        for number, expr in queries.items():
            samples = []
            if mode == "live" or (mode == "quiet" and number not in (48, 49, 52, 53, 66, 70, 78, 79, 95, 96)):
                labels = '{task="responder_lookup"}' if number < 50 else "{}"
                samples.append({"labels": labels, "value": expected[number] if mode == "live" or number == 65 else 0})
                if number < 50:
                    samples.append({"labels": '{task="rss_delivery"}',
                                    "value": {47: 40, 48: 0.025, 49: 0.0475}[number] if mode == "live" else 0})
            # Compare at nanosecond precision across Prometheus versions.
            # Older promtool builds reject fuzzy_compare in the test file.
            checks.append({"expr": f"round(1e9 * ({expr})) / 1e9", "eval_time": "5m", "exp_samples": samples})
        tests.append({"interval": "1m", "input_series": inputs, "promql_expr_test": checks})
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "workers.yml"
        path.write_text(json.dumps({"evaluation_interval": "1m", "tests": tests}))
        subprocess.run(["promtool", "test", "rules", str(path)], check=True)


if __name__ == "__main__":
    main()
