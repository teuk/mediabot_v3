# Mediabot plugin layout and the role of JSON files

[Lire en français][translation] · [Your first offline run](PLUGIN_START.md)

An API v3 plugin brings a declaration, code and tests together. This
guide follows `duty-notice-v3` from start to finish. The same layout
works across the three languages.

| I want to write a plugin in… | Workshop |
| --- | --- |
| Perl | [Per-channel counter][perl] |
| Python | [Per-channel time estimate][python] |
| Tcl | [Private duty-desk NOTICE][tcl] |

## 1. Recognize the package root

When you use `--directory plugins/examples-v3`, the workshop looks for
`plugins/examples-v3/duty-notice-v3/plugin.json`. Pass the **parent**
of the package to `--directory`. Here `duty-notice-v3` is both the
directory name and the value of `name`.

| Path relative to that directory | Role |
| --- | --- |
| [`plugin.json`][manifest] | Declaration read at load time, including `api`, `name`, `version` and exposed resources. |
| [`lib/duty.tcl`][code_tcl] | Entrypoint selected by `runtime.entrypoint`. Other examples use `lib/Counter.pm` or `lib/estimate.py`. |
| [`workshop.test.json`][fixture] | Sequence of offline tests and expected results. |
| `README.md` | Plugin overview, dependencies and commands, if you add this file. |
| `data/` | A convention for plugin resources. Select files to share with `--pack --include`. |

The code can use a relative path other than `lib/`. The manifest and
the real file must agree. Share the package with its assets and
fixtures. The workshop can also capture a `workshop.session.json`
and build a ZIP with `workshop-bundle.json` for the inventory and hashes.

## 2. Read the manifest as the plugin contract

This is an excerpt. The manifest also contains the package identifiers
and the command declaration.

```json
{
  "runtime": {"kind": "tcl", "entrypoint": "lib/duty.tcl"},
  "activation": {"default": "off"},
  "capabilities": ["irc.notice"],
  "config_schema": {
    "hours": {"type": "string", "default": "lun-ven, 9 h à 18 h", "min_length": 1, "max_length": 100}
  }
}
```

| Field | Effect |
| --- | --- |
| `api: 3` | Version of the **package** format. |
| `runtime.kind` and `runtime.entrypoint` | Select native Perl, Python or Tcl and the file to load. For native Perl, `runtime.class` also identifies the class. |
| `commands.v3permanence` | Declares a level 0 public command, its `handler` identifier and help text. For native Perl, the handler is the method name. Scripts can read it in `data.handler`. |
| `activation.default: "off"` | Starts the package disabled by default. Trials can then set a channel mode. |
| `capabilities` | Declares the requested actions. The workshop grants those passed with `--grant`. On an instance, the Partyline load command supplies the grants. |
| `config_schema` | Describes per-channel settings, their types, defaults and bounds. Here a channel-specific `hours` value overrides the default. |
| `events` and `jobs` | Declare subscriptions and scheduled jobs when the plugin uses them. |

`plugin.json` uses strict JSON. Put double quotes around keys and
strings, keep numbers and booleans typed, and separate items with
commas without a trailing comma. See [the API v3 contract][api] for
the allowed values.

## 3. Follow a call from the manifest to IRC

```mermaid
flowchart TD
    A["plugin.json"] --> B["Perl invocation"]
    A --> C["JSON request on stdin"]
    B --> D["Context reply or notice"]
    C --> E["JSON actions on stdout"]
    D --> F["IRC delivery"]
    E --> F
    F --> G["Workshop replies"]
```

For a public command, Mediabot resolves `channel`, `nick`, arguments
and channel settings. Native Perl receives `$invocation` and
`$context` objects. Python and Tcl receive JSON on standard input.
Here is a request the Tcl example can receive.

```json
{
  "protocol": "mediabot-script-v1",
  "event": "public_command",
  "data": {
    "command": "v3permanence",
    "handler": "command_duty",
    "channel": "#atelier",
    "nick": "Mina",
    "args": ["horaires"],
    "activation": "on",
    "config": {"contact": "Équipe du canal", "hours": "jeudi, 20 h"}
  }
}
```

`args` is an array of strings, such as `["3"]`. A setting such as
`minutes_per_task` can arrive as an integer in `config`. The `event`
field identifies the call type, and `protocol` identifies the exchange
with the external process. The `mediabot-script-v1` protocol version
coexists with `api: 3` in the manifest.

The script writes one JSON response to stdout and can send
diagnostics to stderr.

```json
{
  "protocol": "mediabot-script-v1",
  "ok": true,
  "actions": [{"type": "notice", "text": "Horaires : jeudi, 20 h."}]
}
```

`ok` is a JSON boolean and `actions` is an array. The script chooses
the action and text. Mediabot checks the capability and resolves
the destination. A `notice` here goes to Mina. A `reply` would go to
the channel where she invoked the command. Test `observe` and `off`
to check for silence. In `observe`, an authorized handler can run
silently. `off` blocks the call.

## 4. Write a fixture that checks the result

In a workshop fixture, `data` sets the simulated context and
`config` overrides settings at the step level. `replies` contains
the expected triplets **IRC verb, recipient, text**. Here is a
complete one-step fixture.

```json
{
  "steps": [
    {
      "command": "v3permanence",
      "data": {"channel": "#atelier", "nick": "Mina", "args": ["horaires"]},
      "config": {"hours": "jeudi, 20 h"},
      "replies": [["NOTICE", "Mina", "Horaires : jeudi, 20 h."]]
    }
  ]
}
```

A `--try --request` uses this step without `replies` or the
`steps` wrapper. With the [Mediabot dependencies][setup] and Tcllib,
try this from the checkout.

```bash
perl tools/plugin_v3_workshop.pl --try duty-notice-v3 \
  --directory plugins/examples-v3 --grant irc.notice --request - <<'JSON'
{
  "command": "v3permanence",
  "data": {"channel": "#atelier", "nick": "Mina", "args": ["horaires"]},
  "config": {"hours": "jeudi, 20 h"}
}
JSON
```

The result's `step.replies` contains the NOTICE for Mina. Use
`--try --record PATH.json` to capture a reply, then review and update
the fixture before replaying it with `--test --fixture PATH.json`.

Use `"replies": []` to assert silence. For a stateful plugin, check
the stored values as in the [Perl workshop][perl]. If a reply differs,
compare the verb, recipient and text in that order. A
`reply mismatch` names the step and shows both replies.

## 5. Pick the right tool while developing

| I want to… | Workshop command |
| --- | --- |
| Read the package declaration | `--inspect NAME` |
| Check loading with the grants for my trial | `--validate NAME --grant CAPABILITY` |
| Simulate a call or dialogue | `--try NAME --request FILE` or `--chat NAME` |
| Replay assertions | `--test NAME`, with `--fixture` to choose a scenario |
| Prepare a development IRC trial | `--ready NAME` with the plugin grants |
| Share a package and verify the received ZIP | `--pack`, `--unpack` and `--check-bundle` |

Next, [read the same command in the three languages][code] or follow
[the complete lab][guided] from scaffolding through ZIP handoff.

[translation]: PLUGIN_STRUCTURE_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[api]: PLUGIN_API_V3.md
[code]: https://github.com/teuk/mediabot_v3/wiki/Plugin-code-and-JSON
[guided]: PLUGIN_ICEBREAKER_LAB.md
[perl]: PLUGIN_LAB_PERL.md
[python]: PLUGIN_LAB_PYTHON.md
[tcl]: PLUGIN_LAB_TCL.md
[manifest]: ../plugins/examples-v3/duty-notice-v3/plugin.json
[code_tcl]: ../plugins/examples-v3/duty-notice-v3/lib/duty.tcl
[fixture]: ../plugins/examples-v3/duty-notice-v3/workshop.test.json
