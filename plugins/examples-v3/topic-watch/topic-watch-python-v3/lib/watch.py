import json
import sys


request = json.load(sys.stdin.buffer)
data = request["data"]
if request["event"] != "irc.channel.topic" or data["version"] != 1 or data["handler"] != "check_topic":
    raise ValueError("Unsupported workshop event")

actions = []
required_text = data["config"]["required_text"]
if not data["is_self"] and required_text not in data["topic"]:
    text = "Sujet effacé." if not data["topic"] else "Sujet à compléter."
    actions.append({"type": "reply", "text": f"{text} Texte attendu : {required_text}"})
print(json.dumps({"protocol": "mediabot-script-v1", "ok": True, "actions": actions}))
