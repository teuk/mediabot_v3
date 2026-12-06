# Read an HTTPS response in a Mediabot script

[Lire en français][translation] · [API v3 workshop][workshop]

Start with the same command in Tcl and Python. It reads a public text file over
HTTPS, checks for a `Contact:` line, and reports what it received on IRC.
Then run a lunar example that parses a JSON response and explains a fallback.
Use a development checkout with managed HTTPS support (MB1503 or later) and
the examples shipped with this guide.

## 1. Run the transport example offline

Use the [development dependencies][setup], Python 3, or Tcl with
Tcllib's `json` and `json::write` packages. Run from the checkout root.

```bash
examples=plugins/examples-v3/http-check
for language in tcl python; do
  perl tools/plugin_v3_workshop.pl --test "http-probe-$language-v3" \
    --directory "$examples" --grant http.fetch --grant irc.reply || break
done
```

Each example passes five steps. The workshop injects `http_response` as a
status and a body, runs the interpreter and compares the captured IRC
messages. The fixture covers a good response, HTTP 503, HTTP 200 without the
marker, `observe` and `off`. It runs without a network or an IRC connection.

To try a different response body before deciding what the test should expect,
use `--try` with a JSON request containing `http_response`. The
[workshop example][trial] shows how to write a new fixture with `--record`
and replay it with `--test`.

## 2. Follow the data through the code

| Where | What to look for |
| --- | --- |
| [Tcl manifest][tcl-manifest] or [Python manifest][python-manifest] | `commands.<name>.http_get` names a fixed URL. `http.fetch` is the permission to read it. `irc.reply` is the separate permission to return a message in the channel. The arguments typed on IRC cannot change the URL. |
| [Tcl code][tcl-code] | `json::json2dict` decodes STDIN. `dict get $request data http` extracts the HTTP result. `regexp -line` checks the beginning of each line for the marker. `json::write` encodes one reply action. |
| [Python code][python-code] | `json.load(sys.stdin.buffer)` reads the envelope. `request["data"]["http"]` extracts the result. `re.MULTILINE` checks each line. `json.dump` writes one reply action to STDOUT. |
| [Workshop fixture][fixture] | `http_response` stands in for the upstream status and body. A `replies` entry contains the IRC verb, target and expected text. An empty array expects silence. |

Check `data.http.ok` and `status` before using `body`. A successful
transport does not guarantee that the server returned the content you
expected. A failure carries a category in `error` such as `request_failed`
or `not_granted`. Status `0` means that no upstream status is available.
The output envelope's `ok: true` means the script produced valid actions,
including an action that reports an upstream error.

Mediabot handles the HTTPS request before it starts the interpreter. It
provides a UTF-8 body of up to 2048 bytes. Put your JSON response on STDOUT
and diagnostics on STDERR. Perl packages can call the [native HTTPS service][perl-http]
from a handler.

**Try a change.** Follow the [developer toolkit][toolkit] to create a
package with `--template https` and your own command name. Choose a small
public HTTPS response, then replace the text marker or parse its JSON.
Update a success step and a failure step before running `--test` again.

## 3. Check both interpreters on a development channel

Copy the examples into the development checkout's `plugins/` directory.
The two commands have distinct names. If a target already exists, compare
it with the example before replacing it.

```bash
for language in tcl python; do
  package="http-probe-$language-v3"
  test ! -e "plugins/$package" && test ! -L "plugins/$package" || break
  cp -a -- "plugins/examples-v3/http-check/$package" plugins/ || break
done
```

Connect to the development bot's Partyline as an Owner. Substitute a
channel that the bot has joined for `#workshop`.

```text
.plugins loadv3 http-probe-tcl-v3 http.fetch,irc.reply
.plugins policy http-probe-tcl-v3 #workshop on
.plugins enable http-probe-tcl-v3
.plugins loadv3 http-probe-python-v3 http.fetch,irc.reply
.plugins policy http-probe-python-v3 #workshop on
.plugins enable http-probe-python-v3
```

Type `!httpcheck_tcl` and `!httpcheck_python`, using your bot's prefix.
Each reply should contain `HTTPS 200` and `Contact OK`. The byte count
depends on the file served by GitHub. Both markers together verify the
IRC invocation, real HTTPS input, interpretation and IRC reply.

If the command stays silent, use `.plugins doctor http-probe-tcl-v3` or
`.plugins doctor http-probe-python-v3`. If it replies with `ECHEC`, use the
reported status and reason. Unload the examples with `.plugins unload <name>`
when the trial is finished.

## 4. Parse JSON with the lunar example

The [lunar example][lunar-sample] adds schema and date checks. It fetches
a small USNO sample published as a fixed file in this repository. Run both
languages in the workshop. Pick one variant for IRC because each exposes
`lune_http_demo`.

```bash
examples=plugins/examples-v3/lune-http
for language in tcl python; do
  perl tools/plugin_v3_workshop.pl --test "lune-http-$language-v3" \
    --directory "$examples" --fixture "$examples/workshop.test.json" \
    --grant http.fetch --grant irc.reply || break
done
```

An IRC reply ending in `| HTTPS 200` confirms that the script parsed the
remote JSON. `local reference (...)` labels a local example used after an
HTTP or parsing failure. The [Lune plugin][lune] is the separate command
for the next phase today, with its own API, cache and bundled calendar.

[translation]: SCRIPT_HTTPS_TUTORIAL_FR.md
[workshop]: PLUGIN_WORKSHOP.md
[setup]: DEVELOPING.md
[tcl-manifest]: ../plugins/examples-v3/http-check/http-probe-tcl-v3/plugin.json
[python-manifest]: ../plugins/examples-v3/http-check/http-probe-python-v3/plugin.json
[tcl-code]: ../plugins/examples-v3/http-check/http-probe-tcl-v3/lib/http_probe.tcl
[python-code]: ../plugins/examples-v3/http-check/http-probe-python-v3/lib/http_probe.py
[fixture]: ../plugins/examples-v3/http-check/http-probe-tcl-v3/workshop.test.json
[perl-http]: PLUGIN_API_V3.md#shared-https-service
[lunar-sample]: ../plugins/examples-v3/lune-http/README.md
[lune]: LUNE_TCL_TUTORIAL.md
[toolkit]: SCRIPT_DEVELOPER_TOOLKIT.md
[trial]: PLUGIN_WORKSHOP.md#rejouer-une-commande-et-créer-un-scénario
