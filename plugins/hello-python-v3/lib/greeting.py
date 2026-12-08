import json
import sys

request = json.load(sys.stdin.buffer)
data = request["data"]
greeting = data["config"]["greeting"]
name = (data["args"] or [data["nick"]])[0]

print(json.dumps({
    "protocol": "mediabot-script-v1",
    "ok": True,
    "actions": [{"type": "reply", "text": f"{greeting}, {name}!"}],
}))
