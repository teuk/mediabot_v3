# Deploy Lune, a Tcl API v3 plugin

[Lire en français][translation] · [API v3 plugin workshop][workshop]

Make Mediabot answer `moon full` using the [Lune package][package]
shipped with the repository. You will read the JSON request sent to Tcl,
check the reply offline, then enable the package on a development channel.

Use a **Mediabot 3.8dev** checkout containing MB1501 or a later commit.
Run the Bash commands from the repository root with Mediabot’s
[Perl dependencies][setup], `tclsh` and Tcllib (`json` and
`json::write`). For live forecasts, also install `curl` and CA
certificates and make the USNO HTTPS API reachable from the instance.

## 1. Follow a command through the manifest

| File | What to look for |
| --- | --- |
| [`plugin.json`][manifest] | `runtime.kind` selects Tcl, `runtime.entrypoint` points to `lib/moon.tcl`, and `commands` maps `lune` to `moon_fr` and `moon` to `moon_en`. A level of `0` makes both public commands available without a role. |
| [`lib/moon.tcl`][script] | The script reads a JSON request from standard input and writes a JSON response to standard output. |
| [`workshop.test.json`][fixture] | Four steps check French and English usage notices and the `observe` and `off` channel policies. |

The package starts disabled. `irc.reply` allows channel replies and
`irc.notice` allows a notice to the caller. Mediabot chooses the
destination of each action.

## 2. Read the JSON input and replay a usage error

The bot strips its prefix before looking up the command in the manifest.
On an instance configured with `#`, `#moon tomorrow` gives
`command: moon` and `args: ["tomorrow"]`. Replay the invocation with
Tcl directly.

```bash
tclsh plugins/lune-tcl-v3/lib/moon.tcl <<'JSON'
{
  "protocol": "mediabot-script-v1",
  "event": "public_command",
  "data": {
    "command": "moon",
    "handler": "moon_en",
    "args": ["tomorrow"],
    "nick": "Nadia",
    "channel": "#workshop",
    "activation": "on",
    "config": {}
  }
}
JSON
```

Expect the following response, with possible differences in indentation.
`tomorrow` produces a usage notice before any request to USNO.

```json
{
  "protocol": "mediabot-script-v1",
  "ok": true,
  "actions": [{"type": "notice", "text": "Usage: !moon [full]"}]
}
```

| Line of Tcl | What it does |
| --- | --- |
| `set request [json::json2dict [read stdin]]` | Reads the complete request and turns the JSON into a Tcl dictionary. |
| `set french [expr {[dict get $data handler] eq "moon_fr"}]` | Chooses the language using the handler assigned in the manifest. |
| `set arguments [dict get $data args]` | Reads the list of arguments. An empty list asks for the next phase. A single `full` in English or `pleine` in French asks for the next full moon. |
| `lassign [command [dict get $request data] [clock seconds] [cache_path]] type text` | Calls the handler with the request context, current time and cache path, then assigns the returned action type and text. |
| `json::write object` and `json::write array` | Encode the action and response envelope for Mediabot. `ok: true` means the handler produced a usable response. |

## 3. Check the contract in the workshop

```bash
perl tools/plugin_v3_workshop.pl --test lune-tcl-v3 \
  --grant irc.reply --grant irc.notice
```

Expect `passed 4 offline API v3 command step(s).` The workshop goes
through the command registry and checks the messages it captures.
`["NOTICE", "Pablo", "Syntaxe : !lune [pleine]"]` describes the IRC verb,
destination and text. `[]` expects silence. In this fixture, `observe`
runs command validation and suppresses the notice, while `off` skips the
invocation.

For practice, copy the fixture to a working file and pass it with
`--fixture`. In the first step, change `Pablo` to `Sam` only in
`replies`. The workshop reports a mismatch. Add `"nick": "Sam"` to
`data` and run it again. The notice goes to the nick that makes the call.

## 4. Simulate an outage at a fixed time

The plugin checks the incoming sequence of lunar phases and keeps
its cache fresh for 24 hours. If the request fails, it can use an
upcoming cached phase, followed by the bundled 2026–2027 USNO calendar.
When the cache directory is writable, a retry marker defers further
attempts for five minutes.

Test the fallback with an empty cache path and a request function that
always fails. `source` loads the functions, and the fixed time lets
you repeat the exercise on any date.

```bash
tclsh /dev/stdin <<'TCL'
source plugins/lune-tcl-v3/lib/moon.tcl
proc usno_unavailable {now} { error "USNO unavailable" }
set now [clock scan "2026-12-06 00:00" -format {%Y-%m-%d %H:%M} -gmt 1]
lassign [::moon::command {handler moon_en args {full}} $now "" usno_unavailable] type text
puts $type
puts $text
TCL
```

Expect `reply` followed by `🌕 Full Moon · 2026-12-24 at 01:28 UTC · USNO`.
The [repository test][test] also covers French output, cache reuse and
calendar expiry.

To check today's local data as the bot user with the command below.

```bash
tclsh plugins/lune-tcl-v3/lib/moon.tcl --status
```

This reports the next phase from the cache or bundled calendar and the
last phase in the bundled calendar. It performs no HTTPS request.
For a Tcl or Python script that receives a response from Mediabot's
HTTPS service, try the [managed HTTPS tutorial][managed-http].

## 5. Enable the package on a development channel

If you just deployed new Perl code, restart the development instance so
it loads one consistent version. Connect to its Partyline as an Owner.
On a first install, replace `#workshop` with a development channel the
bot has joined.

```text
.plugins loadv3 lune-tcl-v3 irc.reply,irc.notice
.plugins policy lune-tcl-v3 #workshop on
.plugins enable lune-tcl-v3
.plugins doctor lune-tcl-v3
```

Check for `commands=2/2` and a policy set to `on`. Enter `#moon full`
on an instance using `#` or `!moon full` on one using `!`. For French,
use `#lune pleine` or `!lune pleine`. Dates and times are in UTC. The
`!` in the usage notice is written into the script. The trigger that
actually runs the command comes from the instance.

| What you see | What to check |
| --- | --- |
| The channel stays silent. | Check the instance’s prefix, confirm the bot is on the channel, and check its `on` policy with `.plugins info lune-tcl-v3` on that instance. |
| `configuration=ready` with `execution=failing` | `.plugins failures lune-tcl-v3` gives the recorded reason. If `core` shows `restart_required`, restart the affected instance. |
| The plugin reports that lunar phases are unavailable. | Run `tclsh plugins/lune-tcl-v3/lib/moon.tcl --refresh` as the bot user. It identifies an HTTPS, USNO response or cache-write failure. |

Use `.plugins policy lune-tcl-v3 #workshop off` to withdraw the command
on that channel. Use `.plugins unload lune-tcl-v3` to remove it from the
instance. See the [operator guide][operations] for diagnostics and
policy restoration.

[translation]: LUNE_TCL_TUTORIAL_FR.md
[workshop]: PLUGIN_WORKSHOP.md
[setup]: DEVELOPING.md
[package]: ../plugins/lune-tcl-v3/README.md
[manifest]: ../plugins/lune-tcl-v3/plugin.json
[script]: ../plugins/lune-tcl-v3/lib/moon.tcl
[fixture]: ../plugins/lune-tcl-v3/workshop.test.json
[test]: ../t/cases/1545_mb1499_moon_plugin.t
[operations]: PLUGIN_OPERATIONS_V3.md
[managed-http]: SCRIPT_HTTPS_TUTORIAL.md
