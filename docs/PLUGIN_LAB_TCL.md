# Tcl workshop · a private duty-desk NOTICE

[Lire en français][translation] · [Package layout and JSON][structure] · [Your first offline run](PLUGIN_START.md)

You will make `!v3permanence` accept `heures` as another spelling of
`horaires`. The reply goes as a NOTICE to the caller's nickname, while
the hours can come from the channel setting.

## 1. Copy the package and check the fixture

From the repository root, use the [Mediabot Perl dependencies][setup]
and `tclsh` with Tcllib's `json` and `json::write` packages
(`tcl` and `tcllib` on Debian).

```bash
workshop=tools/plugin_v3_workshop.pl
lab=$(mktemp -d)
lab=$(cd "$lab" && pwd -P)
cp -a plugins/examples-v3/duty-notice-v3 "$lab/"
perl "$workshop" --test duty-notice-v3 --directory "$lab" --grant irc.notice
```

The seven [fixture][fixture] steps cover accents, the private recipient,
usage help and silence according to channel policy.

## 2. Write a test for the new spelling

In this scenario, Mina invokes the command in `#atelier`, which uses
its own Thursday hours.

```bash
cat > "$lab/heures.test.json" <<'JSON'
{
  "steps": [
    {
      "command": "v3permanence",
      "data": {"channel": "#atelier", "nick": "Mina", "args": ["heures"]},
      "config": {"hours": "jeudi, 20 h"},
      "replies": [["NOTICE", "Mina", "Horaires : jeudi, 20 h."]]
    }
  ]
}
JSON
perl "$workshop" --test duty-notice-v3 --directory "$lab" \
  --grant irc.notice --fixture "$lab/heures.test.json"
```

Step 1 should fail. It already captures a NOTICE to Mina, but the
message still contains usage help. The assertion checks both the
recipient and the message text.

## 3. Follow the JSON through Tcl and add the branch

Open `$lab/duty-notice-v3/lib/duty.tcl` or [read the source][source].

| Code | Role |
| --- | --- |
| `fconfigure stdin -encoding utf-8` and the corresponding `stdout` setting | Read and write UTF-8 characters. |
| `json::json2dict [read stdin]` | Converts the JSON object to a Tcl dictionary. |
| `dict get $data config`, `llength` and `lindex` | Read the setting, count arguments and extract the first word. |
| `switch --` | Treats the word as a value. A branch with a body of `-` shares the next branch's body. |
| `json::write string` | Encodes the text and escapes characters such as quotes. `puts` writes the JSON object. Use `stderr` for diagnostics. |

Add `heures -` immediately before the `horaires` branch.

```tcl
        contact { set text "Contact : $contact." }
        heures -
        horaires { set text "Horaires : $hours." }
```

The JSON reply carries a `notice` action and the text. Mediabot resolves
the recipient from the invocation and checks the `irc.notice` capability.

Rerun the original fixture and your new test.

```bash
perl "$workshop" --test duty-notice-v3 --directory "$lab" --grant irc.notice
perl "$workshop" --test duty-notice-v3 --directory "$lab" \
  --grant irc.notice --fixture "$lab/heures.test.json"
```

Expect seven passing steps and then one. Keep `heures.test.json`
to share as an extra fixture with `--pack --fixture` in the [complete lab][guided].

[translation]: PLUGIN_LAB_TCL_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[guided]: PLUGIN_ICEBREAKER_LAB.md
[structure]: PLUGIN_STRUCTURE.md
[source]: ../plugins/examples-v3/duty-notice-v3/lib/duty.tcl
[fixture]: ../plugins/examples-v3/duty-notice-v3/workshop.test.json
