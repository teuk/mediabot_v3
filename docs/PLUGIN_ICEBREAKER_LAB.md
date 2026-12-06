# Icebreaker lab in Perl, Python or Tcl

[Lire en français][translation] · [Your first plugin][first]

Want to get a conversation started on your channel? `!briseglace`
offers a question. Use `!briseglace games 2` for the second question
about games. In this lab, you add a cinema topic and check the result
before trying it on IRC.

## 1. Create a plugin and see it reply

Start at the root of a Mediabot checkout that includes MB1512, with
[Mediabot’s Perl dependencies][setup]. For Python, use `python3`.
For Tcl, use `tclsh` and the `json` and `json::write` packages from Tcllib
(`tcl` and `tcllib` on Debian). The workshop runs trusted local code with
a simulated channel and user.

Choose `perl`, `python` or `tcl` on the first line and keep the
same terminal for the rest of the lab.

```bash
language=python
atelier=$(mktemp -d)
atelier=$(cd "$atelier" && pwd -P)
package=briseglace-lab-v3
workshop=tools/plugin_v3_workshop.pl
perl "$workshop" --create "$package" --template icebreaker \
  --language "$language" --command briseglace --directory "$atelier" --verify
printf 'Plugin directory: %s\n' "$atelier/$package"
```

Look for `passed 10 offline API v3 command step(s).` Now rehearse
a command as if you had typed it in IRC.

```bash
perl "$workshop" --try "$package" --command briseglace --arg games --arg 2 \
  --directory "$atelier" --grant irc.reply --grant irc.notice
```

In `step.replies`, this entry gives the IRC verb, recipient and text.

```json
["PRIVMSG", "#workshop", "Which game world would you spend a weekend in?"]
```

Try the same command with just `--arg help`. The reply is now a
`NOTICE` to `Pablo`, the simulated user. The plugin chooses the action
and Mediabot chooses the recipient.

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

From the root of your development checkout, copy the package. If the
instance already uses `briseglace`, create a package and command with
new names.

```bash
test ! -e "plugins/$package" && test ! -L "plugins/$package" &&
  cp -a -- "$atelier/$package" plugins/
```

In Partyline, as Owner, load it for a test channel the bot has joined.
Start in `observe` mode.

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

[translation]: PLUGIN_ICEBREAKER_LAB_FR.md
[first]: WRITE_A_MEDIABOT_PLUGIN.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[examples]: ../plugins/examples-v3/README.md
