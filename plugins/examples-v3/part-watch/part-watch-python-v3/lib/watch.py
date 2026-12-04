import json
import sys


request = json.load(sys.stdin.buffer)
data = request["data"]
if request["event"] != "irc.channel.part" or data["version"] != 1 or data["handler"] != "report_departure":
    raise ValueError("Unsupported workshop event")

actions = []
nick = data["nick"]
if nick == data["config"]["watch_nick"]:
    actions.append({"type": "reply", "text": f"{nick} a quitté le canal."})
print(json.dumps({"protocol": "mediabot-script-v1", "ok": True, "actions": actions}))
