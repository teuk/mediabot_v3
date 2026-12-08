# welcome-v3

Default-off API v3 example; capability: irc.reply only.
No database, HTTP, events, jobs or automatic messages.

From the Mediabot checkout, verify your changes before installing the plugin:

```bash
perl tools/plugin_v3_workshop.pl --validate welcome-v3 --grant irc.reply --directory plugins
```

Use the parent directory you passed to --create if it differs from plugins.

Try first on development #test, as an Owner in Partyline:

```text
.plugins loadv3 welcome-v3 irc.reply
.plugins policy welcome-v3 #test observe
.plugins enable welcome-v3
```

In #test, invoke !welcome_channel: observe remains silent. Then explicitly choose
.plugins policy welcome-v3 #test on and invoke !welcome_channel again.
Use the actual public prefix of your instance. Other channels stay off.

Rollback: .plugins policy welcome-v3 #test off, .plugins disable welcome-v3,
then .plugins unload welcome-v3. Existing core permissions still apply.
For a complete checked walkthrough see docs/PLUGIN_WORKSHOP.md.
