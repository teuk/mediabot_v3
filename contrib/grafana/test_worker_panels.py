"""Check the generated worker panels with promtool 3 and synthetic series."""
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
    return data


def main():
    panels = json.loads(FILE.read_text(encoding="utf-8"))["panels"]
    expected = {47: 20, 48: 0.05, 49: 0.095, 51: 7, 52: 5, 53: 0.25, 54: 12,
                55: 9, 56: 2, 57: 1, 58: 2, 59: 3, 60: 4, 61: 5, 62: 6}
    queries = {p["id"]: p["targets"][0]["expr"].replace("$job", "bot").replace("$instance", "dev")
               for p in panels if p["id"] in expected}
    assert queries.keys() == expected.keys()
    events = fixture()
    cases = {
        "live": events,
        "down": [series("up", "0+0x6")] + events[1:],
        "absent": events[:1],
        "quiet": events[:1] + [dict(s, values="0+0x6") for s in events[1:]],
    }
    tests = []
    for mode, inputs in cases.items():
        checks = []
        for number, expr in queries.items():
            samples = []
            if mode == "live" or (mode == "quiet" and number not in (48, 49, 52, 53)):
                labels = '{task="responder_lookup"}' if number < 50 else "{}"
                samples.append({"labels": labels, "value": expected[number] if mode == "live" else 0})
            checks.append({"expr": expr, "eval_time": "5m", "exp_samples": samples})
        tests.append({"interval": "1m", "input_series": inputs, "promql_expr_test": checks})
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "workers.yml"
        path.write_text(json.dumps({"evaluation_interval": "1m", "tests": tests, "fuzzy_compare": True}))
        subprocess.run(["promtool", "test", "rules", str(path)], check=True)


if __name__ == "__main__":
    main()
