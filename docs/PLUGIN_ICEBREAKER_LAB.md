# Icebreaker lab in Perl, Python or Tcl

[Lire en français][translation] · [Your first plugin][first]

Want to get a conversation started on your channel? `!briseglace`
offers a question. Use `!briseglace games 2` for the second question
about games. In this lab, you add a cinema topic and check the result
before trying it on IRC.

## 1. Create a plugin and see it reply

Start at the root of a Mediabot checkout that includes MB1514, with
[Mediabot’s Perl dependencies][setup]. For Python, use `python3`.
For Tcl, use `tclsh` and the `json` and `json::write` packages from Tcllib
(`tcl` and `tcllib` on Debian). The workshop runs trusted local code with
a simulated channel and user.

For an immediate Perl trial with an automatically created workspace,
run this from the checkout.

```bash
perl tools/plugin_v3_workshop.pl --start mon-plugin-v3 --command briseglace
```

For the complete lab, use the block below. Choose `perl`, `python` or
`tcl` on the first line and keep the same terminal for the rest of the lab.

```bash
language=python
atelier=$(mktemp -d)
atelier=$(cd "$atelier" && pwd -P)
package=briseglace-lab-v3
workshop=tools/plugin_v3_workshop.pl
perl "$workshop" --start "$package" --language "$language" \
  --command briseglace --directory "$atelier"
```

`--start` creates the package, shows the file to edit, checks the starter
fixture and opens the console. Type these three lines at the prompt.

```text
!briseglace games 2
!briseglace help
:quit
```

Look for the replies below, followed by two successful steps replayed
in a fresh workshop. `workshop.session.json` holds the first dialogue.

```text
PRIVMSG #workshop | Which game world would you spend a weekend in?
NOTICE Pablo | Topics: games, music. Pick question 1 or 2.
```

Open the directory shown by `--start`.

| File | What to change |
| --- | --- |
| `plugin.json` | The name, commands, capabilities and channel settings. |
| The file in `lib/` | The code that chooses the reply. |
| `workshop.test.json` | Test cases and expected replies. |
| `workshop.session.json` | The first dialogue, which you can review and draw on when writing your tests. |

To keep working in the same directory after an edit, reuse the
`--chat` command printed by the workshop. The next step starts with
writing the test for a new question.

## 2. Write a test for your new question

The template knows two topics, `games` and `music`. Add a scenario for
the second question in `cinema`. The new file is your focused test.

```bash
cat > "$atelier/cinema.test.json" <<'JSON'
{
  "steps": [
    {
      "command": "briseglace",
      "data": {"args": ["cinema", "2"]},
      "replies": [["PRIVMSG", "#workshop", "Which film would you watch with the whole channel?"]]
    }
  ]
}
JSON
perl "$workshop" --test "$package" --fixture "$atelier/cinema.test.json" \
  --directory "$atelier" --grant irc.reply --grant irc.notice
```

Expect `Step 1 reply mismatch`. `Expected` shows your `PRIVMSG` entry.
`Captured` shows the help `NOTICE` because the handler has no
`cinema` topic yet.

## 3. Add the topic in your language

Open the file for your language in the plugin directory. The three
versions follow the same steps. The handler reads the arguments, selects
a topic and a number, then requests a public reply or a NOTICE.
Perl uses the plugin context. Python and Tcl write a JSON action to
stdout for Mediabot to read.

Add both cards before the `music` entry. Each topic has two questions.
IRC question numbers start at 1 and list indexes start at 0.

### Perl · `lib/Icebreaker.pm`

Add the `cinema` key and its array to `%questions`.

```perl
    cinema => [
        'Which film line do you still quote?',
        'Which film would you watch with the whole channel?',
    ],
```

### Python · `lib/icebreaker.py`

Add a key to the `QUESTIONS` dictionary, with a list of two strings.

```python
    "cinema": [
        "Which film line do you still quote?",
        "Which film would you watch with the whole channel?",
    ],
```

### Tcl · `lib/icebreaker.tcl`

Add the `cinema` key and its list to `dict create`. Keep the backslashes at
the end of the lines to continue that Tcl command.

```tcl
        cinema [list \
            {Which film line do you still quote?} \
            {Which film would you watch with the whole channel?}] \
```

Run the focused test from step 2 again. It should pass. The help reply
also lists your new topic. In the generated `workshop.test.json`, change
the three occurrences of `Topics: games, music.` to
`Topics: cinema, games, music.` and replay the original scenario.

```bash
perl "$workshop" --test "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice
```

All ten steps should pass. You now have a test for the new question, plus
the original checks for different settings in two channels and silence
in `observe` or `off` mode.

## 4. Let a channel choose its default topic

With no arguments, the handler reads `config.default_topic`.
`plugin.json` defines the default value and the allowed choices.
To let channel operators choose `cinema`, update
`config_schema.default_topic.enum` in your generated manifest.

```json
"enum": ["music", "games", "cinema"]
```

Simulate a channel with `cinema` as its default and invoke the command
with no arguments. The simulated setting applies to this invocation.

```bash
perl "$workshop" --try "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice --request - <<'JSON'
{
  "command": "briseglace",
  "data": {"channel": "#cinema"},
  "config": {"default_topic": "cinema"}
}
JSON
```

Look for `["PRIVMSG", "#cinema", "Which film line do you still quote?"]`.
To keep that as a regression test, add `--record "$atelier/cinema-default.test.json"`
to the `--try` command, then replay the new file with `--test --fixture`.
Review the recorded reply against the result you intended to test.

## 5. Rehearse an IRC dialogue and turn it into a test

The `--chat` console keeps the plugin loaded while you switch channels,
change nicknames and try policy modes. Start it with the package you
modified in the earlier steps.

```bash
perl "$workshop" --chat "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice --record "$atelier/dialogue.test.json"
```

Type these lines in the console. `!` invokes a plugin command. Lines
starting with `:` are simulation controls.

```text
:commands
!briseglace
:channel #cinema
:config {"default_topic":"cinema"}
:nick Nadia
!briseglace
!briseglace help
:mode observe
!briseglace
:channel #workshop
!briseglace music 2
:quit
```

In `#cinema`, look for a `PRIVMSG` with the first cinema card and a
help `NOTICE` to Nadia. In observe mode, `(observe, ran; no reply)`
shows that the handler ran silently. Back in `#workshop`, the second
music card comes through as usual. The console uses temporary plugin
activation and channel settings.

Open `dialogue.test.json`. Each command you typed becomes a step with
its channel, nickname, mode and expected replies, including silence.
Review the recorded dialogue against your intended result, then replay it.

```bash
perl "$workshop" --test "$package" --directory "$atelier" \
  --grant irc.reply --grant irc.notice --fixture "$atelier/dialogue.test.json"
```

Expect five passing steps. Choose a new path for `--record` when you
want to record a variation. A recording accepts up to 32 commands and
a fixture of up to 64 KiB.

## 6. Try your plugin on a development channel

Check the package fixture and the dialogue you just recorded.

```bash
perl "$workshop" --ready "$package" --directory "$atelier" --channel '#test' \
  --grant irc.reply --grant irc.notice --fixture "$atelier/dialogue.test.json"
```

If both pass, `--ready` prints a plan for the selected channel.
Run the printed copy command from the development checkout.
Choose fresh package and command names at creation if those names are
already in use on the instance.

In Partyline, as Owner, follow the plan to load the package for a test
channel the bot has joined. This example adds the cinema setting to the
channel policy and starts in `observe` mode.

```text
.plugins loadv3 briseglace-lab-v3 irc.reply,irc.notice
.plugins policy briseglace-lab-v3 #test observe default_topic=cinema
.plugins enable briseglace-lab-v3
```

Invoke `!briseglace` in `#test` using your instance’s prefix.
The bot stays silent. Then switch to `on` and try `!briseglace`,
`!briseglace cinema 2` and `!briseglace help`.

```text
.plugins policy briseglace-lab-v3 #test on default_topic=cinema
```

The channel receives the questions and the caller receives help privately.
Finish with `.plugins unload briseglace-lab-v3`.

Write your own cards or adapt the idea to a channel event next. The
[example catalog][examples] covers settings, events, jobs and storage.

## 7. Share your plugin and its tests

Your plugin is ready to hand to someone with their own Mediabot
checkout. Create a ZIP with the package scenario and the dialogue
you recorded in step 5.

```bash
archive="$atelier/$package.zip"
perl "$workshop" --pack "$package" --directory "$atelier" --output "$archive" \
  --grant irc.reply --grant irc.notice --fixture "$atelier/dialogue.test.json"
```

The workshop copies the selected files into a clean directory and
replays both scenarios. Once they pass, it creates the ZIP and prints
its SHA-256 digest. The other developer gets the same files that passed
your tests.

| In the ZIP | Purpose |
| --- | --- |
| `plugin.json`, the entrypoint and any README or license | The files for reading and running the plugin. |
| `workshop.test.json` | The package scenario. |
| `workshop.extra.test.json` | The scenario you selected with `--fixture`. |
| `workshop-bundle.json` | The file inventory and checksums. |

If your script reads a helper file, add `--include lib/helper.py` with
the actual path. Repeat that option for each source file or resource you
want to share. Pick a sample dialogue you are comfortable sharing.
The ZIP accepts up to 64 package files and 1 MiB of expanded package data.

Play the recipient on your own machine by importing the ZIP into a new
directory. For a real transfer, get the expected SHA-256 digest from the
author.

```bash
reception=$(mktemp -d)
reception=$(cd "$reception" && pwd -P)
digest=$(sha256sum -- "$archive" | cut -d ' ' -f 1)
perl "$workshop" --unpack "$archive" --directory "$reception" --sha256 "$digest"
```

Import checks the ZIP, inventory and manifest before copying the files.
Review the code in the printed directory, then run the suggested
`--ready` command to replay the ten package steps and the five steps in
the received dialogue. This last trial checks that the plugin works
after handover.


## 8. Check the received ZIP in one command

After reviewing the code, check the ZIP itself. The command verifies
its integrity and executes the plugin scenarios in a temporary
directory. Use it with packages whose code you intend to run. The
check uses the grants declared in the bundle.

```bash
controle=$(mktemp -d)
perl "$workshop" --check-bundle "$archive" --sha256 "$digest" \
  --report "$controle/validation.json"
```

Expect ten steps from the package scenario and five from the recorded
dialogue. The `validation.json` file shows the digest of the checked ZIP,
which fixtures were replayed, the outcome of each step, and the expected
and captured replies.

| In the report | Where to look |
| --- | --- |
| `phase: "archive"` | Check the ZIP, its digest or its contents. |
| `phase: "staging"` | The temporary test workspace could not be prepared. |
| `phase: "replay"` | Look at the entries in `fixtures` for the relevant scenario and attempted steps. |
| `phase: "complete"` | The scenarios passed. |

Use the same command in CI on the archive you intend to distribute.
A failure returns a nonzero exit status and the report records what
happened. Keep the report when the job fails. Use a fresh report path
for each run.


[translation]: PLUGIN_ICEBREAKER_LAB_FR.md
[first]: WRITE_A_MEDIABOT_PLUGIN.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[examples]: ../plugins/examples-v3/README.md
