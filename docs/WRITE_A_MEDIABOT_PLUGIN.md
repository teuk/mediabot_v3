# Write your first Mediabot API v3 plugin

[Lire en français][translation]

Start with a greeting command in Perl, Python or Tcl. Edit its reply and
check it in the offline workshop before moving on to channel settings.

Use a Mediabot **3.8dev** checkout with MB1510 or later and the usual
[Perl dependencies][setup].
The Perl example runs in the bot's process. The Python example uses
`python3` and its standard library. The Tcl example needs `tclsh` and
the `json` and `json::write` modules from Tcllib. On Debian the Tcl
packages are `tcl` and `tcllib`. The offline exercises run trusted local code without starting Mediabot,
IRC or MariaDB.

## Create and test your own command

From the repository root, copy this block. Choose `perl`, `python` or
`tcl` on the first line. Keep the same terminal for the rest of this
exercise. Each run of the block creates a fresh working directory.

```bash
language=perl
atelier=$(mktemp -d)
atelier=$(cd "$atelier" && pwd -P)
printf '%s\n' "$atelier/first-greeting-v3"
perl tools/plugin_v3_workshop.pl --create first-greeting-v3 \
  --language "$language" --command first_greeting --directory "$atelier" --verify
```

Look for `passed 4 offline API v3 command step(s).` The generated fixture
checks the default greeting, a custom greeting in another channel, and
silence in `observe` and `off` modes. `--verify` uses the template's
`irc.reply` grant in the offline workshop. If verification fails,
the generated files are still available at the printed path.

Open the printed directory. `plugin.json` tells Mediabot which command
to register, which file to load and which greeting to use by default.
The handler produces the reply. `workshop.test.json` describes which
command to run and what reply to expect.

### Add a word to the reply

Find the following line in the file for your chosen language. Add
` (test)` exactly as shown in the last column, keeping the rest of
the source file.

| Language and file | Find | Replace with |
| --- | --- | --- |
| Perl · `lib/Greeting.pm` | `return $context->reply($invocation,$invocation->config_value('greeting'));` | `return $context->reply($invocation,$invocation->config_value('greeting') . ' (test)');` |
| Python · `lib/greeting.py` | `"text": f"{greeting}, {name}!"` | `"text": f"{greeting}, {name}! (test)"` |
| Tcl · `lib/greeting.tcl` | `[json::write string "$greeting, $name!"]` | `[json::write string "$greeting, $name! (test)"]` |

Perl uses `.` to append the text, then sends it through the plugin
context. Python fills in the braces in the f-string and includes it in
a `reply` action. Tcl expands the two `$` variables inside the quoted
text, then `json::write string` encodes it for the same action. In both
script languages Mediabot reads the action from the program's stdout.

Rehearse just the command to see what the workshop captures.

```bash
perl tools/plugin_v3_workshop.pl --try first-greeting-v3 \
  --command first_greeting --arg Camille --directory "$atelier" --grant irc.reply
```

In `step.replies`, look for `Hello from this channel. (test)` with Perl or
`Bonjour, Camille! (test)` with Python or Tcl. Perl uses only the
configured greeting. The two scripts also use the first argument as
the name to greet.

### Make the scenario expect your new reply

Run the scenario once to see the mismatch in step 1.

```bash
perl tools/plugin_v3_workshop.pl --test first-greeting-v3 \
  --directory "$atelier" --grant irc.reply
```

In `workshop.test.json`, append ` (test)` to the last string of the
`replies` entry in each of the first two steps. The other strings in
that entry are the IRC verb and recipient. Keep `config.greeting` as
`"Salut"` in step 2 and `"replies": []` in the last two steps so that
the fixture still checks channel settings and silence.

| Language | Step 1 text | Step 2 text |
| --- | --- | --- |
| Perl | `Hello from this channel. (test)` | `Salut (test)` |
| Python or Tcl | `Bonjour, Pablo! (test)` | `Salut, Élodie! (test)` |

The file may spell É as `\u00c9`. Both spellings represent the same
character in JSON. Run the same `--test` command again. The four steps
should pass. You can now follow the `!lienscanal` example below to add
subcommands and channel settings to a handler.

## Next example with channel settings

Give your channel a command for its documentation and support links.
`!lienscanal` and `!lienscanal doc` show the documentation link.
`!lienscanal support` shows the support link. A channel can override
either setting, and a typo gets a private IRC NOTICE.

### 1. Run the example

From the checkout root, choose `perl`, `python` or `tcl` in the first
line. You can try each language offline in turn.

```bash
language=python
package="lienscanal-$language-v3"
examples=plugins/examples-v3/lienscanal
perl tools/plugin_v3_workshop.pl --test "$package" \
  --directory "$examples" --fixture "$examples/workshop.test.json" \
  --grant irc.reply --grant irc.notice
```

Look for `passed 11 offline API v3 command step(s).` The workshop
loads the package, invokes its commands through the regular registry and
checks the captured replies. All three implementations share one fixture.

### 2. Find the command, settings and expected reply

| File | What to look for |
| --- | --- |
| `plugin.json` | `commands.lienscanal` declares the IRC command and handler. `config_schema` provides the default `doc_url` and `support_url`. |
| `lib/` | Perl reads arguments and settings from the invocation, then calls `reply` or `notice` on the context. Python and Tcl read `data.args` and `data.config` from JSON on stdin and return one action on stdout. |
| `workshop.test.json` | Each step has its arguments, optional channel settings and expected IRC output. An output entry has the IRC verb, recipient and text in that order. |

Open the [Perl][perl], [Python][python] or [Tcl][tcl] implementation and
the [shared fixture][fixture]. The first step expects the following
message on `#workshop`.

```text
Documentation : https://github.com/teuk/mediabot_v3/wiki
```

The example keeps the link separate from the label. The label is yours
to edit, and the two URLs can be set independently by the channel operator.

### 3. Change the answer and check your work

Make a working copy so you can keep the shipped sample for reference.

```bash
practice=$(mktemp -d)
cp -R -- "$examples/$package" "$practice/"
cp -- "$examples/workshop.test.json" "$practice/"
printf 'Working copy: %s\n' "$practice"
```

In the copied source under `$practice/$package/lib/`, change the
`Documentation` label to `Guide`. Run the test with your copy.

```bash
perl tools/plugin_v3_workshop.pl --test "$package" \
  --directory "$practice" --fixture "$practice/workshop.test.json" \
  --grant irc.reply --grant irc.notice
```

Step 1 now shows that the reply changed. In your copy of
`workshop.test.json`, change every expected `Documentation :` to
`Guide :` and rerun the test. All 11 steps should pass again.

To try a channel setting, find the step with `"#atelier"`. Change its
`config.doc_url` and the URL in its expected reply, then rerun the same
command. The next step checks that `#workshop` still gets its own default.

### 4. Try the plugin on a development channel

From the root of your development checkout, copy your package into
`plugins/`. Deploy one language at a time because they all register
`lienscanal`.

```bash
test ! -e "plugins/$package" && cp -R -- "$practice/$package" plugins/
```

In the development Partyline as an Owner, use the commands below for
Python. For Perl or Tcl, use the name you selected in step 1.

```text
.plugins loadv3 lienscanal-python-v3 irc.reply,irc.notice
.plugins policy lienscanal-python-v3 #atelier observe doc_url=https://example.org/atelier
.plugins enable lienscanal-python-v3
```

Try `!lienscanal doc` in `#atelier`. The plugin processes the command and
the channel stays quiet in `observe`. Switch the channel to `on` and
repeat the command to see `Guide : https://example.org/atelier`.

```text
.plugins policy lienscanal-python-v3 #atelier on doc_url=https://example.org/atelier
```

Try `!lienscanal wiki` to see the usage message as a private NOTICE.
Finish the exercise by unloading the package.

```text
.plugins unload lienscanal-python-v3
```

When you start an original package, use `--create NAME --language perl|python|tcl
--command COMMAND` with the same workshop tool. Browse the [examples by
task][catalogue] or read the [API v3 contract][api] for the next feature.

Continue with the [Icebreaker lab](PLUGIN_ICEBREAKER_LAB.md) and add
a conversation topic by writing its test first.

[translation]: WRITE_A_MEDIABOT_PLUGIN_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[perl]: ../plugins/examples-v3/lienscanal/lienscanal-perl-v3/lib/ChannelLinks.pm
[python]: ../plugins/examples-v3/lienscanal/lienscanal-python-v3/lib/channel_links.py
[tcl]: ../plugins/examples-v3/lienscanal/lienscanal-tcl-v3/lib/channel_links.tcl
[fixture]: ../plugins/examples-v3/lienscanal/workshop.test.json
[catalogue]: ../plugins/examples-v3/README.md
[api]: PLUGIN_API_V3.md
