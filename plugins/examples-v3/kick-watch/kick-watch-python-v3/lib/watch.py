import json
import sys


request = json.load(sys.stdin.buffer)
data = request["data"]
if request["event"] != "irc.channel.kick" or data["version"] != 1 or data["handler"] != "report_kick":
    raise ValueError("Unsupported workshop event")

actions = []
if data["kicked"] == data["config"]["watch_nick"]:
    actions.append({"type": "reply", "text": f"Le pseudo surveillé a été exclu par {data['nick']}."})
print(json.dumps({"protocol": "mediabot-script-v1", "ok": True, "actions": actions}))
