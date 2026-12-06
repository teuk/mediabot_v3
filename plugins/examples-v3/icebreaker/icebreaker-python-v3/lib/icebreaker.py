import json
import sys


QUESTIONS = {
    "music": [
        "If your week had a soundtrack, which song would open it?",
        "Which album would you like to hear again for the first time?",
    ],
    "games": [
        "Which game would you teach a friend in five minutes?",
        "Which game world would you spend a weekend in?",
    ],
}


def icebreaker(data):
    args = data["args"]
    topic = args[0].lower() if args else data["config"]["default_topic"]
    number = args[1] if len(args) > 1 else "1"

    if len(args) > 2 or topic not in QUESTIONS or number not in ("1", "2"):
        topics = ", ".join(sorted(QUESTIONS))
        return {"type": "notice", "text": f"Topics: {topics}. Pick question 1 or 2."}

    return {"type": "reply", "text": QUESTIONS[topic][int(number) - 1]}


request = json.load(sys.stdin.buffer)
print(json.dumps({
    "protocol": "mediabot-script-v1",
    "ok": True,
    "actions": [icebreaker(request["data"])],
}))
