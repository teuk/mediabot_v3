# Start developing Mediabot plugins

[Lire en français][translation]

Build a command that offers a conversation starter to your channel. In this
first session, you will give it a second name and write a test that checks
both its public reply and its silence in observe mode. Your files stay in
an editable directory under your home directory after you close the shell.

## 1. Choose a language and start

Work from the root of a Mediabot **3.8dev** development checkout with the
[Perl dependencies][setup]. Python also needs `python3`. Tcl needs `tclsh`,
`json` and `json::write` from Tcllib (`tcl` and `tcllib` on Debian). The
workshop runs trusted local code. You can follow the whole exercise offline
with no IRC connection or MariaDB instance.

| If you want to write in… | Set this in your shell | Your entry point | Your next lab |
| --- | --- | --- | --- |
| Perl | `language=perl` | `lib/Icebreaker.pm` | [Keep a counter per channel][perl] |
| Python | `language=python` | `lib/icebreaker.py` | [Use typed settings in a calculation][python] |
| Tcl | `language=tcl` | `lib/icebreaker.tcl` | [Send a private NOTICE][tcl] |

Choose one assignment from the table, run it, then paste this block in the
same Bash shell. Each run creates a new directory. Keep the path printed
by `printf` so you can come back to this copy later.

```bash
(
  set -eu
  : "${language:?Choose perl, python or tcl first}"
  work=$(mktemp -d "$HOME/mediabot-plugin-lab.XXXXXX")
  printf 'Workshop directory: %s\n' "$work"
  perl tools/plugin_v3_workshop.pl --start atelier-cartes-v3 \
    --language "$language" \
    --command carte_atelier --directory "$work"
)
```

When the offline console opens, enter these lines. The `!` here belongs
to the workshop console. On an IRC instance, use its configured prefix.

```text
!carte_atelier games 2
!carte_atelier help
:quit
```

```text
PRIVMSG #workshop | Which game world would you spend a weekend in?
NOTICE Pablo | Topics: games, music. Pick question 1 or 2.
```

The starter runs ten checks before the console opens. When you exit,
the workshop replays the two recorded commands in a fresh session and
saves them in `atelier-cartes-v3/workshop.session.json`.

## 2. Make the command your own

Back in your shell, set `work` to the directory printed above. Keep this
assignment handy. It is also how you resume from a new shell at the
checkout root.

```bash
work="$HOME/mediabot-plugin-lab.REPLACE_ME"
package="$work/atelier-cartes-v3"
```

Open `"$package/plugin.json"` in your editor. Inside
`commands.carte_atelier`, add this property immediately
after the opening brace. The comma separates it from the next field.

```json
"aliases": ["carte"],
```

`carte_atelier` and `carte` now call the same handler with the same access
rules and capabilities. The package name `atelier-cartes-v3` still
identifies the package on disk and in Partyline. The [package and JSON
guide][structure] shows where the handler and the fixtures fit.

## 3. Check what the channel receives

Paste this block to create a new fixture beside the package. If you have
already created or edited the file, the block keeps your existing copy.

```bash
(
  set -eu
  set -C
  cat > "$work/carte.test.json" <<'JSON'
{
  "steps": [
    {
      "command": "carte",
      "data": {"channel": "#atelier", "args": ["games", "2"]},
      "replies": [["PRIVMSG", "#atelier", "Which game world would you spend a weekend in?"]]
    },
    {
      "command": "carte",
      "mode": "observe",
      "data": {"channel": "#atelier", "args": ["games", "2"]},
      "replies": []
    }
  ]
}
JSON
)
```

`command` contains the alias without `!`. `args` holds two strings, as IRC
supplies them. The first step expects `[verb, target, text]`. The second
runs the same operation in `observe` and expects zero messages. Save any
later changes in this file and repeat only the check below.

```bash
perl tools/plugin_v3_workshop.pl --ready atelier-cartes-v3 --directory "$work" \
  --grant irc.reply --grant irc.notice --fixture "$work/carte.test.json" --channel '#atelier'
```

Look for ten passing steps from `workshop.test.json` and two from
`carte.test.json`. The development plan is printed only once both pass.
The [Icebreaker lab][icebreaker] takes you through a code change, a channel
trial and sharing the ZIP with a second developer.

## 4. Write your own card

In the entry point for your language (see the table in step 1), replace
`Which game world would you spend a weekend in?` with
`Which game reminds you of your first days on IRC?`. Keep the enclosing
single quotes in Perl, double quotes in Python, or braces in the Tcl list.

Run `--ready` again. The first fixture reports `reply mismatch` and shows
the old question under `Expected` and your card under `Captured`. In
`$package/workshop.test.json` and `$work/carte.test.json`, replace the old
question with your new card in the expected replies. Run `--ready` and
check that both fixtures pass. You can keep `workshop.session.json` as
an account of the first conversation.

## Fix a stuck first run

| What you see | Where to look |
| --- | --- |
| Perl reports `Can't locate … in @INC` | Follow the [dependency setup][setup]. If you use the checkout's `local/` directory, restore `PERL5LIB` in your new shell. |
| Tcl reports `can't find package json` or `json::write` | Install Tcllib for the `tclsh` on your `PATH`. |
| The new scenario reports a missing command registration | Check that `carte` is inside `commands.carte_atelier.aliases` in the manifest of this exact copy. The test uses `carte` without `!`. |
| A step reports `reply mismatch` | Compare the verb, target and text under `Expected` and `Captured`. Check the channel in `data.channel` and the mode in that step. |
| The IRC trial stays silent after both fixtures pass | Check the instance's prefix and the channel policy with `.plugins doctor atelier-cartes-v3`. Consult the [workshop guide][toolkit] for the Partyline follow-up. |

To check Tcllib, run this block. It should print two version numbers.

```bash
tclsh <<'TCL'
puts [package require json]
puts [package require json::write]
TCL
```

## Pick your next change

| Idea | First change to try | What your test can prove |
| --- | --- | --- |
| Run a shared tally in Perl | Start from the [channel counter][perl] and add an increment of two. | The total increases by two in the active channel and stays the same in another. |
| Estimate reading time in Python | Start from the [calculation lab][python] and use a `minutes_per_page` setting. | The same page count gives different results in two channels. |
| Publish your club's contact details in Tcl | Start from the [duty contact lab][tcl] and customize the hours. | The caller receives a private `NOTICE` with the hours for their channel. |
| Greet a user when they join | Adapt the [JOIN examples][join]. | The matching JOIN sends one notice. A different nick sends none. |
| Look up a fact from an API | Follow the [HTTPS tutorial][https] in Python or Tcl, or the [native HTTPS service][perl-http] in Perl. | Test a usable response and a simulated service failure. |

[translation]: PLUGIN_START_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[perl]: PLUGIN_LAB_PERL.md
[python]: PLUGIN_LAB_PYTHON.md
[tcl]: PLUGIN_LAB_TCL.md
[structure]: PLUGIN_STRUCTURE.md
[icebreaker]: PLUGIN_ICEBREAKER_LAB.md
[toolkit]: SCRIPT_DEVELOPER_TOOLKIT.md
[join]: ../plugins/examples-v3/join-notice/
[https]: SCRIPT_HTTPS_TUTORIAL.md
[perl-http]: PLUGIN_API_V3.md#shared-https-service
