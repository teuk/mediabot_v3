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

## MB1949 — Deployment audit, 2026-12-22

Source revision `aaf78d0445e8a4702e55de6783a15f557e7acd1f`.
This audit compared [the native updater](deploy_update.sh) with an
external R4 supervisor. Its dedicated `--dev` worker rotates the checkout
itself. Its default development and stable paths call the native updater.
The external package is separate from this repository.

### Observed outcomes

All 14 trials were repeated with outcome assertions. Each trial started
with three eligible numbered archives. The pruning
trials explicitly supplied `MEDIABOT_UPDATE_PRUNE=1` to the process.
A controller environment variable may not reach a transient service.

| Trial | R4 dedicated development | Supervised native updater |
| --- | --- | --- |
| Successful rotation with pruning enabled | Four archives. The standalone preview selected the oldest for removal. | Three archives on both default development and stable paths. Without the flag both kept four. |
| First service start refused after activation | Old tree and service restored, recorded as `rolled_back`. | Both paths returned a supervisor error and left the new tree inactive. The durable record still said `success/completed`. Pruning had already run. |
| Staged tree rename refused after archiving | Previous tree restored and restarted, recorded as `failed/switch`. | Both paths restored and restarted the previous tree, recorded as `rolled_back/activating`. |
| Private brain copy refused for lack of space | Diagnostic passed beforehand. The service had to stop and start again. Old version active, `failed/switch`. | Default development also stopped and restarted the old version, `failed/preserve_state`. |

A separate R4 trial failed the final atomic status replacement after a
successful development restart. The supervisor returned an error. The new
tree was active, but the file still contained `running/stop`. The repair
command refused to overwrite it. A running record alone cannot distinguish
a live updater from an interrupted final write.

The native success record confirms on-disk activation and syntax validation.
The supervisor checks service startup later. The [IRC reader](../Mediabot/Update.pm)
checks the installed version on success. A matching version cannot establish
service health. The output above was rendered offline, including for inactive
services. No failed service was observed answering IRC.

### Method and limits

Use disposable Git repositories, a minimal configuration reader, stub Perl
entry point and integrity check, and local origins. Use an annotated synthetic
tag for the stable transition. Replace host, privilege and service operations
with fixtures, bypass real sleeps and process discovery, and count stop and
start calls. Inject a single rejected start, a failed move from the staged
directory, a failed copy of a root brain or an exception at final status
replacement in separate runs. Check supervisor exit, active tree, simulated
service state, archive names and the durable file via the real IRC formatter.
These tests exercised the supervisor directly without Ansible, real disk
exhaustion, live systemd, IRC or production data.

### Follow-up acceptance criteria

1. Distinguish activation from service confirmation. On refused startup,
   preserve recovery material and record the actual outcome. Reconcile
   interrupted status writes only under lock with independent evidence
   of the installed revision and service state.
2. Before stopping a service, check available bytes and inodes for the
   candidate and private state, including plugin data, brains and media.
   Exercise insufficient space before stop and a late copy failure separately.
3. For supervised updates, run explicitly enabled retention once after
   confirmed startup and durable finalization. Keep the three newest eligible
   archives plus protected trees. Skip pruning on failure, rollback,
   diagnostics and unchanged revisions.

## MB1950 — Supervised activation

Only a supervisor that can finalize the durable record should pass
`MEDIABOT_UPDATE_SUPERVISED=1` to the native apply process. After live
validation, exit zero then means activation with `running/restart` in the
status file. The updater leaves the finish time unset, skips the completion
notice and transfers responsibility for any requested retention to the
supervisor. Earlier errors and rollbacks retain their native diagnostics.

The supervisor must identify the operation under the instance lock, verify
the installed revision, start the unit and confirm a stable active PID
before recording success. A rejected or unstable restart is a failure.
Keep rollback material on failure. Standalone and IRC updates should leave
the variable unset. A stable PID alone does not confirm IRC connectivity.

## MB1951 — Capacity before shutdown

After staging, the native updater and stable `--check` query the destination
filesystem as the instance owner. The staged tree already consumes space.
The remaining estimate covers the configuration, internal plugin data,
root brain files, Hailo directory, legacy achievements and media. External
plugin data stays in place. Directory scans do not follow media symlinks.

The `CAPACITY` line reports available and required bytes and inodes. The
estimate uses apparent lengths plus one filesystem block per entry, with
64 MiB and 256 inodes reserved for metadata and growth. Filesystems that
report zero total inodes have no usable inode counter. The byte check
still applies. Invalid counters or a failed scan abort the check.

A failed apply records phase `capacity` before process discovery. An outer
supervisor that stops the service itself must also check before stopping.
The estimate can overcount sparse files and hard links. It cannot reserve
space against concurrent writes, quotas or a later change of candidate.
