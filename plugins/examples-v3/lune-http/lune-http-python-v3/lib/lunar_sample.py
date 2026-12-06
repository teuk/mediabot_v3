import json
import sys


def sample_text(http):
    if not http["ok"]:
        return "USNO is unavailable for this sample."
    try:
        calendar = json.loads(http["body"])
        phase = calendar["phasedata"][0]["phase"]
    except (ValueError, KeyError, IndexError, TypeError):
        return "USNO returned an invalid lunar sample."
    if phase not in ("New Moon", "First Quarter", "Full Moon", "Last Quarter"):
        return "USNO returned an invalid lunar sample."
    return f"USNO sample from 2026-12-06: {phase}."


request = json.load(sys.stdin.buffer)
reply = {"type": "reply", "text": sample_text(request["data"]["http"])}
json.dump({"protocol": "mediabot-script-v1", "ok": True, "actions": [reply]}, sys.stdout)
