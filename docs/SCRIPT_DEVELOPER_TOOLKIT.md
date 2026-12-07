# Mediabot script developer toolkit

[Lire en français][translation] · [Working examples][examples]

New to Mediabot plugins? [Create a package and write your first fixture](PLUGIN_START.md).

The [Icebreaker lab](PLUGIN_ICEBREAKER_LAB.md) goes from a first reply to an IRC trial.
Use `--start` to create and test the starter, edit the code, then use
`--ready` to run your checks and print the development IRC plan.

To hand off the work, [create and import the workshop ZIP](PLUGIN_ICEBREAKER_LAB.md#7-share-your-plugin-and-its-tests).
The recipient can review the code and replay the same scenarios.

To [verify the received ZIP](PLUGIN_ICEBREAKER_LAB.md#8-check-the-received-zip-in-one-command), run `--check-bundle`.
Add `--report` to see which fixture and step failed.

## Build a plugin in your language

| Language or guide | English | Français |
| --- | --- | --- |
| Perl | [English](PLUGIN_LAB_PERL.md) | [Français](PLUGIN_LAB_PERL_FR.md) |
| Python | [English](PLUGIN_LAB_PYTHON.md) | [Français](PLUGIN_LAB_PYTHON_FR.md) |
| Tcl | [English](PLUGIN_LAB_TCL.md) | [Français](PLUGIN_LAB_TCL_FR.md) |
| Package layout and JSON | [English](PLUGIN_STRUCTURE.md) | [Français](PLUGIN_STRUCTURE_FR.md) |

## Choose an API and a language

| What you want to build | Starting point |
| --- | --- |
| A first command in Perl, Python or Tcl | [API v3 first plugin][first]. Create and verify it, edit its reply and replay the test. |
| Build a command and write its first test | [Icebreaker lab](PLUGIN_ICEBREAKER_LAB.md), in Perl, Python or Tcl. |
| A command that reads a fixed HTTPS endpoint | [Managed HTTPS tutorial][https]. Use the `https` template for Python or Tcl. Native Perl uses [the HTTPS service][perl-http] from its handler. See [ShortContent][native-http]. |
| A handler for JOIN, PART, TOPIC or KICK | [Event exercise][events]. Start with the Python or Tcl template for that event. |
| A job or channel storage | [API v3 examples][examples]. Start from a native Perl plugin with a job or [a counter][counter]. |
| An existing script with an adjacent manifest | [API v2 workflow][legacy]. Use `--create-script` and `--test-script` with Perl, Python or Tcl. |

Install the [development dependencies][setup], then work from the checkout
root. Python examples use the standard library. Tcl examples use Tcllib's
`json` and `json::write`.

## Create a working HTTPS command

Use `--list-templates` to see the languages and grants for each template.
This exercise creates a Tcl plugin in a temporary directory. Replace
`tcl` with `python` to generate the same exercise for Python.

```bash
lab=$(mktemp -d)
lab=$(cd "$lab" && pwd -P)
perl tools/plugin_v3_workshop.pl --create status-check-v3 \
  --template https --language tcl --command status_check --directory "$lab"
perl tools/plugin_v3_workshop.pl --inspect status-check-v3 --directory "$lab"
perl tools/plugin_v3_workshop.pl --test status-check-v3 --directory "$lab" \
  --grant http.fetch --grant irc.reply
```

Look for `Command status_check`, `Managed HTTPS input: data.http` and five
passing steps. The template checks a `Contact:` line in a small public
file. To read your own API, edit `http_get` in `plugin.json`, change the
parser under `lib/` and update `http_response` and `replies` in
`workshop.test.json`. Keep both a successful response and a failure case.

Use `--chat` to rehearse several commands as you would on IRC. The [offline console][chat] keeps state during the session and lets you replay the dialogue as a test.

## Try one command before writing the test

The workshop can run a single command and capture the message it would send.
This example passes an invalid argument so Lune returns its usage notice
before attempting to look up a phase.

```bash
perl tools/plugin_v3_workshop.pl --try lune-tcl-v3 --command moon \
  --arg tomorrow --grant irc.reply --grant irc.notice
```

`outcome: "ran"` means the handler completed. `step.replies` contains
`["NOTICE", "Pablo", "Usage: !moon [full]"]`. Review the captured reply,
then copy the `step` object into the `steps` array of `workshop.test.json`
or save a new fixture with `--record`. Run `--test` to make it a
regression check.

Use `--request file.json` instead of `--command` and `--arg` to simulate
a channel configuration, an authenticated caller or a managed HTTPS
response. See the [complete workshop example][try-workshop] for a channel JOIN rehearsal
and a recorded step you can replay.

## Use the right check at each step

| Tool | What it tells you |
| --- | --- |
| `--inspect PACKAGE` | Shows the manifest's runtime, requested grants, commands and aliases, events, jobs, config types and the default fixture. It reads files without executing plugin code. |
| `--validate PACKAGE --grant …` | Mounts the trusted package disabled in an offline runtime. It checks registration and unloading. |
| `--try PACKAGE … --record FILE` | Runs a command or channel event, captures the IRC output and can write a new fixture. |
| `--list-steps PACKAGE` | Reads the fixture and shows the order of its steps and the number of actions in each batch. |
| `--test PACKAGE --grant …` | Runs the actual handlers against the fixture and checks IRC replies, access and channel policies. An HTTPS fixture supplies a status and body without network access. |
| `--test PACKAGE --report FILE` | Saves the result, the attempted steps and their IRC replies, including on failure. |
| `.plugins doctor PACKAGE` | Shows the runtime state, grants, channel policy and recorded execution on the running bot. |
| `.plugins failures PACKAGE` | Gives the recorded reason when the handler fails on the running bot. |

When an offline test fails, start with the numbered step and compare
`Expected` with `Captured`. Each reply is `[verb, target, text]`. A
`NOTICE` goes to the caller and a public `PRIVMSG` goes to the channel.
For an external script, keep the JSON response on STDOUT and diagnostic
messages on STDERR. For more cases, open the [workshop reference][workshop].

When a scenario builds state across several steps, use `--list-steps`
to find the number and `--test --through N` to replay steps 1 to N
with the same assertions. See the [restart exercise][replay] for a
complete example.

To keep this information after an offline run, add `--report` with a
fresh path. The [reporting guide][reports] shows how to retain the JSON
and the test's exit status in CI.

## Try it on a development channel

Copy the reviewed package into the development checkout's `plugins/`
directory. The example below assumes that name is available and the bot
has joined `#test`.

```bash
test ! -e plugins/status-check-v3 && test ! -L plugins/status-check-v3 &&
  cp -a -- "$lab/status-check-v3" plugins/
```

Use the development Partyline as an Owner.

```text
.plugins loadv3 status-check-v3 http.fetch,irc.reply
.plugins policy status-check-v3 #test on
.plugins enable status-check-v3
```

Invoke `status_check` with the bot's public prefix. For the starter, expect
`HTTPS 200` and `Contact OK`. Use `.plugins doctor status-check-v3` if
the channel stays silent. Finish the trial with
`.plugins policy status-check-v3 #test off` and
`.plugins unload status-check-v3`.

[translation]: SCRIPT_DEVELOPER_TOOLKIT_FR.md
[setup]: DEVELOPING.md
[first]: WRITE_A_MEDIABOT_PLUGIN.md
[https]: SCRIPT_HTTPS_TUTORIAL.md
[perl-http]: PLUGIN_API_V3.md#shared-https-service
[events]: PLUGIN_WORKSHOP.md#tester-les-événements-api-v3-dun-canal
[legacy]: PLUGIN_WORKSHOP.md#écrire-et-tester-un-script-api-v2-en-perl-python-ou-tcl
[workshop]: PLUGIN_WORKSHOP.md
[examples]: ../plugins/examples-v3/README.md
[counter]: ../plugins/examples-v3/counter-v3/
[native-http]: ../plugins/short-content-v3/lib/ShortContent.pm
[try-workshop]: PLUGIN_WORKSHOP.md#rejouer-une-commande-et-créer-un-scénario
[replay]: PLUGIN_WORKSHOP.md#repérer-et-rejouer-les-étapes-dun-scénario
[reports]: PLUGIN_WORKSHOP.md#conserver-le-rapport-dun-test
[chat]: PLUGIN_WORKSHOP.md#répéter-une-conversation-avec-un-plugin
