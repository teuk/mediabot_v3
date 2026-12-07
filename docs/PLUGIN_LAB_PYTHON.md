# Python workshop · a per-channel time estimate

[Lire en français][translation] · [Package layout and JSON][structure] · [Your first offline run](PLUGIN_START.md)

You will add two minutes of setup to `!v3estime` when a batch has more
than one task. The per-task setting remains specific to each channel.

## 1. Run the example tests

From the repository root, with the [Mediabot Perl dependencies][setup]
and `python3`, copy the example to a working directory. The script uses
the Python standard library.

```bash
workshop=tools/plugin_v3_workshop.pl
lab=$(mktemp -d)
lab=$(cd "$lab" && pwd -P)
cp -a plugins/examples-v3/estimate-v3 "$lab/"
perl "$workshop" --test estimate-v3 --directory "$lab" --grant irc.reply
```

The eight [fixture][fixture] steps cover the channel setting, bounds,
singular wording and silent modes.

## 2. Follow the data from argument to reply

```bash
perl "$workshop" --try estimate-v3 --directory "$lab" --grant irc.reply --request - <<'JSON'
{
  "command": "v3estime",
  "config": {"minutes_per_task": 20},
  "data": {"channel": "#atelier", "args": ["3"]}
}
JSON
```

In `step.replies`, look for a `PRIVMSG` to `#atelier` with
`3 tâches : 60 min (20 min par tâche).` The string `"3"` comes from IRC.
The value `20` is an integer checked by the manifest's `config_schema`.

Open `$lab/estimate-v3/lib/estimate.py` or [read the source][source].

| Code | Role |
| --- | --- |
| `json.load(sys.stdin.buffer)` | Reads the object Mediabot sends. |
| `estimate(request["data"])` | Passes the command data to the calculation. |
| `re.fullmatch(...)`, then `int(args[0])` | Check the argument's shape before converting the string to an integer. The upper bound is checked after conversion. |
| `data["config"]["minutes_per_task"]` | Reads the setting resolved for this channel. |
| `json.dumps(...)` and `print(...)` | Write the JSON response to stdout. Use `sys.stderr` for diagnostics. |

## 3. Add setup time

At the end of `estimate`, replace the `return` that formats the result
with these four lines. Keep validation and the variable `unit`.

```python
    total = tasks * minutes
    if tasks > 1:
        total += 2
    return f"{tasks} {unit} : {total} min ({minutes} min par tâche)."
```

```bash
perl "$workshop" --test estimate-v3 --directory "$lab" --grant irc.reply
```

Step 1 should show `reply mismatch`. Update the three expected totals
in your copy of the fixture and keep the per-task duration.

| Step | Before | After |
| --- | --- | --- |
| 1 · 7 tasks | 35 min | 37 min |
| 2 · 3 tasks | 60 min | 62 min |
| 4 · 100 tasks | 12000 min | 12002 min |

Keep step 3 at five minutes for one task. Rerun all eight steps and
rerun `--try`. The latter should now report 62 minutes in `#atelier`.

To build another plugin, run
`--start NAME --language python --command COMMAND` and follow
[the complete lab][guided] through sharing the ZIP.

[translation]: PLUGIN_LAB_PYTHON_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[guided]: PLUGIN_ICEBREAKER_LAB.md
[structure]: PLUGIN_STRUCTURE.md
[source]: ../plugins/examples-v3/estimate-v3/lib/estimate.py
[fixture]: ../plugins/examples-v3/estimate-v3/workshop.test.json
