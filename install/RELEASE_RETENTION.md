# Numbered release retention (MB1918)

Run from the live checkout as its owner on Linux. Use Python 3.11 or later.
A preview does not rotate releases, update Git, stop the bot or delete files.

```sh
python3 -I install/release_retention.py
```

Check the KEEP, SKIP and WOULD_REMOVE lines. The default retains the active
checkout plus the three highest numbered eligible archives. Older archives
can contain configuration, plugin data and learned brains. Back up anything
needed separately. To protect an extra archive, create a file named
`.mediabot-keep` inside it. Check for external consumers and absolute paths
in configuration, which cannot be inferred from filesystem links.

For a one-time cleanup without a deployment, repeat the preview with
`--apply`. For a custom count, use the same `--keep N` on both commands.
Removal is permanent. A filesystem error can leave a partly removed archive.

Automatic retention is **off by default**. Pass `MEDIABOT_UPDATE_PRUNE=1`
in the environment of the native `install/deploy_update.sh` process to opt
in. The optional `MEDIABOT_UPDATE_KEEP` overrides three (minimum one).
Wrappers must propagate these settings and run the native updater. An older
updater must first be upgraded to include the hook.

The hook runs under the instance lock only after successful activation,
syntax validation and durable success recording. It does not wait for service
health. A failed cleanup warns without rolling back a successful install.
Use the standalone preview before updating a nearly full disk. Post-update
cleanup cannot provide space for staging the first update.

Only positive decimal sibling suffixes without leading zeros are eligible.
The helper checks the release layout, ownership and first local Git origin.
Mounts, links in place of release directories, unrelated checkouts, failed
and temporary clones are excluded. A link from a retained tree to a removal
candidate stops the plan. Do not move trees or change mounts during cleanup.
