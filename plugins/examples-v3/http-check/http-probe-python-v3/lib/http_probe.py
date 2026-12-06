import json
import re
import sys


def probe_text(response):
    status = response["status"]
    if not response["ok"] or status != 200:
        reason = response.get("error") or f"http_{status}"
        return f"Python HTTPS {status} | ECHEC ({reason})"

    body = response["body"]
    if not re.search(r"^Contact:[ \t]+[^ \t\r\n]", body, re.MULTILINE):
        return "Python HTTPS 200 | ECHEC (Contact absent)"

    size = len(body.encode("utf-8"))
    return f"Python HTTPS 200 | {size} octets | Contact OK"


request = json.load(sys.stdin.buffer)
text = probe_text(request["data"]["http"])
json.dump({
    "protocol": "mediabot-script-v1",
    "ok": True,
    "actions": [{"type": "reply", "text": text}],
}, sys.stdout)
