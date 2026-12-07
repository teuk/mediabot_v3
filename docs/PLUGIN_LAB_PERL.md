# Perl workshop · a per-channel counter

[Lire en français][translation] · [Package layout and JSON][structure] · [Your first offline run](PLUGIN_START.md)

You will modify a native Perl plugin that reads and increments a value.
The exercise shows where Mediabot keeps state and how to verify that another
channel has a counter of its own.

## 1. Copy the package and run its tests

From the repository root, with the [Mediabot Perl dependencies][setup],
keep the same terminal for the entire workshop.

```bash
workshop=tools/plugin_v3_workshop.pl
lab=$(mktemp -d)
lab=$(cd "$lab" && pwd -P)
cp -a plugins/examples-v3/counter-v3 "$lab/"
perl "$workshop" --test counter-v3 --directory "$lab" --grant irc.reply --grant storage.kv
```

The nine steps in the [fixture][fixture] cover isolation, silence in
`observe` and `off`, and persistence across a simulated restart. The
workshop uses temporary storage.

## 2. Follow `!v3compteur +1` through the write

```bash
perl "$workshop" --chat counter-v3 --directory "$lab" \
  --grant irc.reply --grant storage.kv <<'IRC'
!v3compteur
!v3compteur +1
:channel #ailleurs
!v3compteur
:channel #workshop
!v3compteur
:quit
IRC
```

The four replies show 0, 1, 0 and 1, in that order. The commands share
one counter session here. A separate `--try` starts its own offline context.

Open `$lab/counter-v3/lib/Counter.pm` or [read the source][source].

| Line or call | What it does |
| --- | --- |
| `package Mediabot::Plugin::V3::TutorialCounter` | Declares the class named in `runtime.class` in the manifest. |
| `sub command_count` | Matches `commands.v3compteur.handler`. Mediabot supplies `$self`, `$context` and `$invocation`. |
| `$invocation->args` | Gives a reference to the argument array. The code accepts no arguments to read and `+1` to write. |
| `channel_storage_snapshot($invocation)` | Reads the current channel value and revision using `storage.kv`. |
| `expected_revision => $snapshot->{revision}` | Makes the write conditional. If another write changed the revision, the command asks the caller to retry. |
| `$context->reply($invocation, ...)` | Requests a channel reply using `irc.reply`. |

The counter value and the IRC replies are separate. The fixture
checks revisions and values in `storage` and the received text in `replies`.

## 3. Change the text and fix the test

In the final call to `reply` in `command_count`, change
`Compteur du canal` to `Total du canal`.

```perl
return $context->reply($invocation, "Total du canal : $count.");
```

```bash
perl "$workshop" --test counter-v3 --directory "$lab" --grant irc.reply --grant storage.kv
```

Step 1 should show `reply mismatch` with the old and new text. In your
copy of `workshop.test.json`, change `Compteur du canal` to `Total du canal`
in the `replies` text. Keep the values, revisions and silent cases.
Rerun the test. All nine steps should pass.

When creating your own native package, use a distinct name with
`--start NAME --language perl --command COMMAND` and follow the
[complete lab][guided] through the IRC trial.

[translation]: PLUGIN_LAB_PERL_FR.md
[setup]: DEVELOPING.md#2-prepare-perl-dependencies
[guided]: PLUGIN_ICEBREAKER_LAB.md
[structure]: PLUGIN_STRUCTURE.md
[source]: ../plugins/examples-v3/counter-v3/lib/Counter.pm
[fixture]: ../plugins/examples-v3/counter-v3/workshop.test.json
