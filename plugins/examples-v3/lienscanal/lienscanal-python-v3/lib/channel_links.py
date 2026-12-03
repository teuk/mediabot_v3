import json
import re
import sys


def channel_link(data):
    args = data["args"]
    choice = args[0].lower() if args else "doc"
    if len(args) > 1 or choice not in ("doc", "support"):
        return {"type": "notice", "text": "Usage : lienscanal [doc|support]"}

    url = data["config"][f"{choice}_url"]
    if not re.fullmatch(r"https://[A-Za-z0-9][A-Za-z0-9.-]*(?:[/?#][!-~]*)?", url):
        return {"type": "notice", "text": f"Lien HTTPS invalide pour {choice}."}

    label = "Documentation" if choice == "doc" else "Support"
    return {"type": "reply", "text": f"{label} : {url}"}


request = json.load(sys.stdin.buffer)
print(json.dumps({
    "protocol": "mediabot-script-v1",
    "ok": True,
    "actions": [channel_link(request["data"])],
}))
