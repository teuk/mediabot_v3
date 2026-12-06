import json
import sys
from datetime import datetime


PHASES = ("New Moon", "First Quarter", "Full Moon", "Last Quarter")
REFERENCE = "USNO sample 2026-12-06 | New Moon 2026-12-09 00:52 UTC"


def sample_text(http):
    status = http["status"]
    if not http["ok"] or status != 200:
        reason = http.get("error") or f"http_{status}"
        return f"{REFERENCE} | local reference (HTTPS {status}, {reason})"

    try:
        sample = json.loads(http["body"])
        phase = sample["phase"]
        at = sample["at_utc"]
        stamp = datetime.strptime(at, "%Y-%m-%d %H:%M")
        if (sample["source"] != "USNO" or sample["sample_date"] != "2026-12-06"
                or phase not in PHASES or stamp.strftime("%Y-%m-%d %H:%M") != at
                or at[:10] < sample["sample_date"]):
            raise ValueError("invalid lunar phase")
    except (ValueError, KeyError, TypeError):
        return f"{REFERENCE} | local reference (HTTPS 200, invalid sample)"

    return f"USNO sample {sample['sample_date']} | {phase} {at} UTC | HTTPS 200"


request = json.load(sys.stdin.buffer)
reply = {"type": "reply", "text": sample_text(request["data"]["http"])}
json.dump({"protocol": "mediabot-script-v1", "ok": True, "actions": [reply]}, sys.stdout)
