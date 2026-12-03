import json
import sys


request = json.load(sys.stdin.buffer)
data = request["data"]
if request["event"] != "irc.channel.join" or data["version"] != 1 or data["handler"] != "welcome":
    raise ValueError("Unsupported workshop event")

actions = []
if not data["is_self"]:
    greeting = data["config"]["greeting"]
    actions.append({"type": "notice", "text": f"{greeting}, {data['nick']} !"})

print(json.dumps({"protocol": "mediabot-script-v1", "ok": True, "actions": actions}))
