# Mediabot v3 configuration wizard

Runtime configuration saves use the checked atomic-publication contract in
[`MAINTENANCE_20261018.md`](MAINTENANCE_20261018.md): private temporary content,
preserved POSIX owner/group/mode, nonblocking writer locks and stale-revision
refusal. A conflict requires reload followed by explicit reapplication; pending
`set` values remain in memory after a failed save. Continue stopping the instance
before operator-side edits. The wizard has its own documented merge/backup flow.

`./configure` is the supported configuration and installation entry point for
both fresh and existing Mediabot v3 installations.

The wizard uses `mediabot.sample.conf` as its source of truth. It does not keep a
second hand-written list of settings.

## Quick start

Run `./configure` from the project directory as the dedicated Mediabot user.
The wizard checks the tools it needs automatically. For a preview first, run
`./configure --check`. This optional check takes no input and does not create
a configuration, change the log, run sudo or connect to a database. It checks
the selected tools and configuration path, not credentials, sudo permissions
or server availability. It cannot be combined with legacy `-s` or `-l`.

Omit `-c` to use the default configuration during a preview. When you
supply `-c`, `--config` or legacy `-s`, give a nonempty path without control characters.
Quote paths containing spaces. For a filename starting with a dash, use
`-c ./-name.conf` so it cannot be confused with an option. The same rule applies to
legacy server lists, for example `./configure -s ./-name.conf -l`.

Choose one configuration file per invocation. Repeating the exact same
path with `-c` or its alias `--config` is allowed. The same applies to
repeated `-s` options. Keep legacy `-s` separate from `-c` and `--config`,
even when they refer to the same file.

Legacy server mode runs `install/conf_servers.pl` through Perl. The script
must be readable and nonempty. It does not need execute permission.
The helper connects to the database even when listing servers
with `-l`. A failed connection exits with status `9` before any query.
Check MariaDB availability and the credentials in the selected file.

Both legacy modes append to `conf_servers.log` in the working directory.
Use a separate regular file owned by the current user, with no symbolic or
hard links. The helper checks the opened log against the configuration
before writing or connecting to MariaDB, including for `-l`. New logs use
mode `0600` subject to the umask. Existing permissions are unchanged.
If the log is unsafe, inspect it before moving or removing anything.

The helper flushes each entry before continuing. A log failure exits with
status `1` (a close failure preserves an earlier nonzero status). Check
free space and permissions. If changes may already be saved, inspect the
configuration and the network and server rows before retrying. A logging
failure does not roll back earlier changes.

The `Current network` marker requires an exact, case-sensitive match with
`CONN_SERVER_NETWORK`. Brackets and other punctuation are literal. A blank
or unmatched setting leaves every row unmarked.

If preparing, executing or fetching a network or server list fails, the
helper reports an incomplete list and exits with status `10`. The network
list diagnostic includes the table and any numeric DBI error code, omitting
the SQL and raw driver message. Check MariaDB and rerun the listing before
acting on any rows already displayed.

Press Enter to confirm each answer. The server wizard accepts LF and CRLF.
At the prompt to keep the current network, enter `y` or `yes` to keep it
(the default on Enter), or `n` or `no` to select another network. Case
does not matter. Other answers repeat the question. The last-server
removal confirmation still requires a single `y` or `Y`.

When choosing another network or setting up the first one, the wizard
lists each ID, name and registered server count. `[current]` marks the
exact name in the configuration file. `[incomplete]` means no server is
registered. Both labels can appear together. Counts reflect the database
when the list was read and do not test IRC connectivity.

Type `/id 42` to select the displayed
network with ID 42. A plain `42` remains a network name and can create
a new network. An unknown or malformed ID repeats the prompt without
creating a row. If the list cannot be read or the selected name has
changed, the wizard exits with status `10`. Run it again for a fresh list.
Use `//id 42` for the literal name `/id 42`.

At the network name prompt, `/cancel` returns to the question about
keeping the current network. If no network is configured, it exits with
status `2`. Cancellation skips the name lookup and leaves the database and
file unchanged. The command accepts either case and surrounding spaces or tabs.
To enter the literal name `/cancel`, type `//cancel`. Add one extra slash
for names made of more slashes followed by `cancel`. Other names such as
`/cancel.net` are unchanged. Keeping an existing name requires no escaping.

Closing input before completing the network selection exits with status `2`
and leaves the configuration and database unchanged. After selection,
closing input exits the server menu. An unfinished hostname or server ID
is discarded.

When switching from a network with registered servers to a different
network, the wizard waits until you leave the server menu to update the
file. If the destination has no servers at that point, both `q` and EOF
leave the file unchanged and report `Network not switched`. Database
edits, including a newly created network, remain in MariaDB. Select that
network again with `./configure -s path/to/mediabot.conf` and choose `a`
to add a server. Keeping the same network or starting without registered
servers still saves the selection before the menu.

On exit, the wizard reads the server list again and checks the network
identity. Status `0` means the menu closed normally, including a skipped
switch. Look for `Configuration written` to confirm the save. The count
does not test IRC connectivity. A failed final read exits with status
`10` without a count and prevents any pending switch.

Interactive `-s` takes the same exclusive writer lock as `Mediabot::Conf`
before connecting to MariaDB. It holds the lock through the final server
listing, including while waiting for input. A competing edit exits with
status `11` without waiting. Finish the active session before retrying.
Read-only `-s FILE -l` remains available.

The adjacent `FILE.lock` stays on disk. The operating system releases the
lock when the process exits. Do not remove the file to unlock it. This
coordinates writers using the same configuration, and does not serialize
different configurations that share a database.

Interactive helpers sharing the same MariaDB instance, database and network
use one named lock for additions and removals. This protects the duplicate
check and insert as well as the server count and deletion.
The helper waits up to five seconds for the lock and releases it before
asking for more input. If acquisition fails, the helper exits with status
`10` without attempting the server change. If release cannot be confirmed,
check the server list with `-s FILE -l` before retrying. This coordination
does not remove existing duplicates or cover writers that bypass the lock.

The installed schema uses `fk_servers_network` with `ON DELETE CASCADE`.
Deleting a network removes its servers. Server additions and removals
require both the selected ID and the exact stored name in the SQL write.
The helper checks the pair again before the final summary. If the network
disappears or is renamed (even a case-only change), the helper exits with
status `10`. It does not rewrite the saved name or undo earlier edits.
Run `./configure -s FILE` again and select the intended network.

Interactive `-s` saves the network through a private temporary file in the
configuration directory. Use a writable regular file you own, without
symbolic or hard links, in a writable directory. Listing with `-l` does
not require write access. The helper preserves the group and permission
bits, checks the write and close, then renames the completed file over
the original. If the save fails (status `11`), inspect the file and database
before retrying. A network already inserted in MariaDB is not rolled back.

For interactive selection, use a network name of 1–255 UTF-8 characters.
Internal spaces and accents are allowed. Leading or trailing whitespace,
control characters and line breaks are rejected. An invalid selection exits
with status `2` before the network lookup. Choose `n` to replace an invalid
configured name. An invalid name returned by MariaDB stops the edit with
status `10` before the configuration is written.

Interactive network selection treats `_` and `%` as literal characters.
MariaDB compares names using the column's collation. For example, entering
`Net_1` no longer selects `NetX1`.

If another writer creates a network between lookup and insertion, a duplicate
key error triggers one more lookup by full name. The helper uses the stored
name and ID without retrying the insert. A match on the 191-character index
prefix alone is insufficient. Without a confirmed row the edit stops with
status `10` and leaves the configuration unchanged.

In interactive mode, a failed network lookup also exits with status `10`
before adding a network or updating the configuration. This applies both
when keeping the configured network and when entering another name.

Enter a hostname or IPv4 address, optionally followed by a decimal port
from 1 to 65535 (for example `irc.example.org:6667`). Omitting the port
uses 6667. The host may contain up to 253 characters and the complete
entry up to 255. URLs and literal IPv6 addresses are unsupported by the
current host and port parser. Input validation does not test connectivity.

After inserting a network or server, the wizard requires one affected
row and a valid positive ID. If either is unconfirmed, it exits with
status `10`. MariaDB may already have saved the row. Check the network
and server list with `./configure -s /path/to/mediabot.conf -l` before
retrying. The wizard never retries the insert automatically. An unconfirmed
network ID stops the configuration save. A server insertion can precede a
pending switch, so check both the file and the database after an error.

When adding a server, the wizard checks for duplicates on the selected
network only. An omitted port, `:6667` and `:06667` are equivalent. Leading
zeros are ignored for other valid decimal ports too. Different ports remain
distinct. MariaDB uses the column collation for hostname comparisons, so
`_` and `%` are literal. A trailing DNS dot is preserved. No DNS lookup is
performed. The wizard keeps the original spelling on insert and leaves
existing rows unchanged. If several rows match, it reports the lowest
server ID. A failed lookup stops the addition with status `10`.

In the server menu, `a` adds a server, `r` starts removal and `q` exits.
These commands accept either case and surrounding spaces or tabs. Enter
alone selects add. A line containing only spaces or tabs repeats the menu.

At the hostname prompt, enter `/cancel` to return to the menu without
adding a server. This also works after an invalid entry or a duplicate.
The command accepts either case and surrounding spaces or tabs. Here
`q` is a literal hostname. To leave the wizard, enter `/cancel`, then
`q` at the menu. Earlier changes remain saved in MariaDB.

To remove a server, enter its numeric ID from the selected network.
The wizard checks both IDs in the deletion query. If the server is absent
or belongs to another network, it leaves the row untouched and prompts
again. At the ID prompt, `q` or `Q` (also with surrounding spaces or tabs)
cancels removal and returns to the menu. Enter the ID as digits without
padding. Only one affected row confirms deletion.

Removing the last server prevents normal startup unless you specify a
server override. The helper releases the database lock and prompts for
confirmation. Only `y` or `Y` followed by Enter confirms. An empty answer,
a negative answer or closed input cancels removal. After confirmation the
helper reacquires the lock, checks the server ID and hostname again and
requires the same network name. A changed target stops the edit (status
`10`).

The wizard rejects `-s` with `--skip-db`, `--sync-only` or
`--drift-only` before connecting. Use `-c` to select the configuration for
those options.

If tools are missing, the wizard lists them together and prints one Debian 13
command for an administrator to run. It never runs the package manager.
Use the [Debian preparation instructions](../README.md#quick-installation-on-debian-13)
for the base system and MariaDB service. Return to the dedicated user after
installing any missing packages.

When the check passes, paste the complete suggested command into Bash
from any directory. It preserves your options and configuration path,
runs the wizard in the project directory and leaves your shell where it was.
If the script is readable but lacks execute permission, start the preview
with `bash ./configure --check`. To preview just a configuration merge or
creation, add `--sync-only`.

## Quick installation with local MariaDB

For a new instance, run the following command as the dedicated Mediabot user
from the project directory after preparing Debian and starting MariaDB.

```bash
./configure --quick
```

All four prompts accept Unix (LF) and Windows (CRLF) line endings.
The final confirmation must end with a newline.

1. Choose an IRC network at the hostname prompt. Enter `/1` for Undernet
   (`irc.undernet.org`), `/2` for Libera (`irc.libera.chat`), or type
   a custom hostname directly. Enter alone keeps the displayed hostname,
   initially `irc.undernet.org`. The review shows the full address.
   A bare `1` or `2` is still a hostname. Surrounding whitespace is ignored.
   Hostnames may end in a dot. URLs and host:port pairs prompt you to
   try again. This field cannot select a port or TLS mode.
   The wizard checks the spelling rules for each label before asking for a
   nickname. It does not check DNS or connect to IRC.
2. Choose a nickname (default `mediabot`). Start with a letter and use up to
   30 ASCII letters, digits, underscores or hyphens.
3. Choose the console channel. A nickname of `MyBot` suggests `#MyBot`.
   Enter `room` or `#room` to select `#room`. The name after `#` accepts 1–63
   ASCII letters, digits, underscores or hyphens.
4. Review the configuration path, IRC settings and local database details.
   In a terminal, each setting appears on its own line. The review also
   explains which permissions are needed and that the bot will stay stopped.
   Redirecting input, output or errors keeps the compact review and prompt.
   Enter `y` or `yes` to install. Enter alone cancels.
   Even `--yes` leaves this confirmation in place. Enter `n` or `no` to cancel.
   In a terminal, an unrecognized answer repeats only the confirmation.
   With redirected input, an unrecognized answer cancels immediately.
   Enter `e` to edit before installation. Press Enter at each field to keep
   its displayed value. Changing the nickname during editing keeps the
   previous channel unless you enter a new one. Review the updated settings
   and confirm again before any installation steps run.

The command prefix is `!`. Undernet and Libera hostnames select their
network profiles. Other hosts use the generic profile. Quick setup assumes
no IRC password or channel key. Use the standard wizard for authentication,
a remote database, other names or an existing installation.

Quick setup needs permission to run `sudo mysql` and the CPAN installer,
plus MariaDB root access via the local socket.
It creates a database and local account named `mediabot`, generates a
password in the private configuration and installs Perl modules via CPAN.
It refuses an existing configuration, database or account. It does not
start the bot. After successful quick setup or recovery, review the private
configuration and run the first printed Bash command to check Perl syntax
and the database schema. The separate foreground start command connects to
IRC. Both commands use the project directory and selected configuration,
even when launched from another directory.

When both output streams go to the terminal, quick setup reports
`IN PROGRESS` and `OK` for six steps after preflight. Step 3 covers both
CPAN installation and verification as the bot user. The last step includes
checkpoint cleanup. A failure during a step shows `FAILED` with the exit
code. Read the preceding diagnostic before retrying. The wizard repeats
the recovery command only if it can still verify the active checkpoint,
configuration and required files. Redirected output keeps the compact logs.

Use `./configure --quick --check` to preview prerequisites
without connecting. Both commands check `mediabot.pl`, the SQL schema, IRC setup script,
schema checker and CPAN scripts before prompting or invoking sudo. If a
file is missing, empty or unreadable, restore it from the same release.
Before prompting, quick setup looks for the packaged single-line
`CREATE TABLE` headers for `NETWORK`, `SERVERS` and `CHANNEL` used by the
IRC wizard. It checks the column names used by quick setup and recovery
within each table, using the release format of one column per line.
The wizard expects a single-column primary key with `AUTO_INCREMENT`
on `NETWORK.id_network`,
`SERVERS.id_server` and `CHANNEL.id_channel`. It uses the generated network
ID when inserting the server row into `SERVERS`.

The packaged schema declares `ENGINE=InnoDB` immediately after each IRC
table’s closing parenthesis. Quick setup and resume also verify all three
engines in MariaDB before writing IRC settings so the transaction can roll
back. If a table fails this check, inspect the database before retrying
with `--resume`. The wizard does not convert tables.

For `CHAR` and `VARCHAR`, the network and server names must each hold
253 characters, the channel name 64 including `#`, the description 7
(`console`) and the modes 4 (`+stn`). The check also accepts the `TEXT`
family for these fields. Quick setup omits `CHANNEL.key` when creating the
console channel. The column must accept `NULL` and default to it implicitly
or explicitly because recovery checks for `IS NULL`. An empty string would
prevent recovery from recognizing the saved channel.

The wizard checks for the final `COMMIT;` and `-- END OF SCHEMA` marker.
These checks run again when staging the private copy before database
creation. They do not validate SQL syntax, secondary indexes or other constraints.
Resume skips the SQL file.

Quick setup and recovery follow single-line `use Mediabot::…` declarations
from `mediabot.pl` through local modules. The scan also starts at
`Mediabot/IRC/OutputRules.pm` because startup loads it unconditionally
with `require` after creating the event loop. Each file is checked once, even
when imports form a cycle. Restore any missing, empty or unreadable files
from the same release and retry. A file containing only blank lines, comments
or Perl documentation before `__DATA__` or `__END__` also fails this check.
A complete standard Git conflict block in the scanned code stops setup.
The diagnostic names the file and opening line. Resolve the conflict and
retry. A repaired module may reveal more imports.
This text scan does not load modules, validate Perl syntax or discover
dynamic dependencies.

Both CPAN shell scripts also need execute permission. The preview cannot
predict account or database conflicts.

For a custom path, choose a filename such as `bot.conf`. New configurations
reserve `mediabot.pid` and `mediabot.log` for the bot. Keep the configuration
separate from the wizard and installer logs. The wizard checks existing
file aliases and the destination directory before opening its log.

The wizard checks `configure.log` without writing to it. Quick setup and
recovery also check `install/configure.log` before prompting or moving a
checkpoint. Existing logs must be writable regular files owned by the
installing user, with no symbolic links or extra hard links. For a missing
log, the parent directory must allow file creation. The wizard verifies the
opened file before clearing it and checks its device and inode on each
append. The IRC helper independently checks its open log before writing.
If a log changes during setup, inspect the files and retry after resolving
the conflict. Avoid rotating the wizard log while setup is running.

Quick setup can create missing parent directories under a writable,
searchable directory.
It reserves `run` and `config-backups` beside the configuration and sets
their permissions to 0750. If either already exists, it must be a directory
owned by the installing user. Symbolic links at those two paths are refused.
The preview creates no directories.

Cancellation before confirmation leaves files untouched. After confirmation,
a later failure can leave a configuration or partially completed installation.
Inspect `configure.log` and the database state before retrying.
Keep any existing credentials. The quick path never resets an existing account.

## Resume an interrupted quick installation

In a terminal, resume reports five steps. It checks the saved configuration
and checkpoint, checks Perl dependencies, validates the database, restores
IRC settings and runs final checks including cleanup. It skips database
creation and import.

When the database import finishes, the wizard prints a recovery command.
Paste the complete command into Bash as the same user from any directory.
It runs in the project directory with the original configuration path and
leaves your shell in its current directory. Keep the original configuration
and the private checkpoint in the `run/` directory beside the configuration file.

From the project directory with the default configuration, you can also run

```bash
./configure --resume
```

For a custom path use `./configure --resume -c /path/to/mediabot.conf`.
If you rerun the wizard, `--quick`, `--check` or `--sync-only` with a pending
checkpoint, the command checks the saved configuration and recovery data
before suggesting a resume command. If the configuration changed, a private
copy is damaged or several copies match, inspect the reported files first.
These checks do not move files, contact MariaDB or run the CPAN installer.
The existing configuration and log are preserved. Only `--resume` continues
the interrupted installation. The separate `--drift-only` workflow remains available.

The checkpoint holds the approved IRC server, console channel and a
fingerprint of these choices and the configuration. It contains no password.
A nonblocking lock prevents simultaneous resumes. A missing checkpoint,
changed configuration or conflicting IRC records stops recovery.

Before suggesting a resume command or moving a private checkpoint, the
wizard checks `mediabot.pl`, the configuration template and helper, IRC setup
script, schema checker and CPAN verifier. The preview checks the files
without running the verifier. A missing or empty file stops
recovery and leaves the checkpoint in place. Restore the named file from
the same release and retry. The imported SQL file is no longer needed.

Resume verifies the Perl modules and invokes the installer only if needed.
If the verifier cannot run or returns an unexpected status, resume stops
before calling sudo. Restore the reported installer file and its permissions
from the same release, then repeat the original resume command. The CPAN
installation helper is required only when the verifier reports missing modules.

When modules are missing, resume checks the build tools and sudo before
starting CPAN. If tools are missing, it prints a single Debian package
command. Run that command as root, then retry the same resume command as
the Mediabot user. If the modules already load, these checks are skipped.

Resume checks the schema with the saved credentials before writing IRC records.
It accepts an already committed matching setup without repeating the inserts.
Quick setup and resume check for changes to the checkpoint before writing
IRC settings and again before removing it after the final strict checks.
If the file changed or disappeared, the wizard stops. Keep any replacement
file and inspect the database before retrying. IRC settings may already
have been committed.

Quick setup and resume require a successful transaction start before
any IRC writes. If the wizard reports `Cannot start IRC transaction`,
keep the checkpoint, correct the database error and retry with `--resume`.

During quick setup and resume, `Pending IRC commit` marks provisional
writes in the terminal and IRC setup log. The server entry shows the
hostname you confirmed. Only `IRC settings saved` confirms
a new commit. If rollback fails, inspect the database before retrying.

If a database operation fails during the IRC transaction before commit,
the wizard attempts one rollback and reports the result in the terminal
and setup log. Keep the checkpoint, correct the error and use `--resume`.
If MariaDB does not confirm the commit, the wizard reports
`IRC commit outcome unknown` and keeps the checkpoint. The server may
have saved the rows before losing the connection. Inspect the database
and retry with `--resume`. Matching rows are reused and an empty IRC
configuration is populated from the saved plan.

If the wizard cannot determine whether IRC settings exist, it stops before
writing any IRC rows. If the final verification returns an invalid result,
the wizard attempts a rollback. In either case, check the database and
keep the checkpoint for `--resume`.

The wizard requires a positive integer network ID before adding the IRC
server. If the ID is missing or invalid, it stops before adding the server
or channel and attempts a rollback. Check the database and keep the
checkpoint for `--resume`.

Before committing, the wizard reads back the network, linked server and
console channel. If they differ from the confirmed settings, it rolls back
the new IRC rows and keeps the checkpoint. Inspect the database before
retrying with `--resume`. Previously committed matching rows are reused.

If the IRC log fails during a quick setup transaction, the helper attempts
a rollback. If the transaction already committed, the error says so.
Repair `install/configure.log` and retry with `--resume` using the original
configuration. Resume checks existing IRC records before adding anything.
If rollback failed, inspect the database first.

Before deleting the checkpoint, the wizard writes the final check result
to the log. If this fails, repair the log and retry the original resume
command once the wizard confirms restoration. If only the completion
message fails after deletion, the wizard reports that the checkpoint is
gone. Inspect the installation and avoid repeating database setup.

Cleanup moves the entry into a private directory under `run/` and checks
its identity and contents before deletion. If removal fails or the cleanup
process receives HUP, INT or TERM, it tries to restore the entry while it
still exists. It never overwrites a newer entry. If the name is taken,
inspect both reported paths. After a forced kill during cleanup, retry
`./configure --resume` with the original configuration. If the normal
checkpoint is absent, the wizard looks for one private copy matching
the configuration filename and recorded digest. It validates the saved
choices and configuration before restoring the file. Multiple matches
require manual review. Older cleanup directories lack this metadata.
If the file was already deleted or storage was damaged, inspect
`run/.cleanup.*/checkpoint` and the database before retrying.

Quick setup prepares a private temporary file before creating the database.
If preparation fails, the configuration already exists but database setup
has not started. The wizard renames the file to the checkpoint only after
a successful import. If another file or symbolic link appears at the
checkpoint path during import, the wizard preserves it and stops before
CPAN and IRC setup. If the rename fails or is skipped, keep the configuration
and inspect both the checkpoint path and the imported database. Do not rerun provisioning or rename a
temporary file manually.

If database creation or schema import itself failed, no checkpoint exists.
Inspect the database and log before any retry. Resume never recreates a
database, changes a password or replays schema SQL. Classic installations
do not create checkpoints.

## Safety model

The configuration flow:

- never evaluates configuration values;
- never enables Partyline eval;
- writes `mediabot.conf` with mode `0600`;
- hides passwords from logs and process arguments;
- creates timestamped backups before changing an existing config;
- replaces files through an atomic rename;
- preserves existing values and custom keys;
- normalizes duplicate active keys and sections;
- never applies generated drift SQL automatically.

For a fresh installation, choose an unused filename. The wizard rejects
directories, paths ending in `/`, dangling symbolic links and other existing
non-regular files before clearing `configure.log` or creating directories.
An existing regular file still selects the merge workflow.

New configurations disable Partyline eval by default.

```ini
PARTYLINE_EVAL_ENABLED=0
```

After writing the configuration, the wizard reads `main.PARTYLINE_EVAL_ENABLED`.
If the key is missing or the lookup fails, the wizard stops before the audit
and returns the lookup exit code. The configuration and any backup already
written remain in place.

For existing configurations, the wizard and strict audit recognize `0`,
`no`, `false`, `off` and an empty value as disabled, ignoring case and
surrounding whitespace. The wizard preserves these values even with `--yes`.

For enabled or unrecognized values, the wizard warns and offers to set
the option to `0`. Press Enter to accept the default or use `--yes` for unattended setup.
After confirmation, the wizard reads the saved setting again and requires
the requested value `0`. A mismatch stops the wizard with status `1`. A
failed read preserves the helper’s exit code. This check also applies to
`--sync-only`.

If input closes before the response is complete, the wizard exits with
status `2` and leaves the eval setting unchanged. The earlier configuration
merge and backup still take place. A strict final audit refuses to call a
configuration safe while eval remains enabled.

## Fresh installation

Run as the dedicated Mediabot user:

```bash
cd /home/mediabot/mediabot_v3 || exit 1
./configure
```

Have your database administrator access, IRC server, nickname and console
channel ready. Press Enter to accept a displayed default. The database and
IRC helpers still ask their own questions with `--yes`. The wizard numbers
the active stages and adjusts the total for skipped phases. It does not
start the bot. After the final audit, review the private configuration and
run `perl -I. -c mediabot.pl` before starting.

The fresh path:

1. generates a complete config from `mediabot.sample.conf`;
2. applies dynamic paths for PID, log and Partyline status files;
3. creates the database and application DB user through `db_install.sh`;
4. installs Perl dependencies;
5. configures the IRC network, server and console channel;
6. runs the database schema/reference-data drift checker;
7. performs a strict final config audit.

The generated config contains every active key from the sample, including safe
defaults for retention, reports, Hailo activity, metrics, antiflood, Chromium,
OpenAI, Anthropic and radio integrations.

Deployment-specific options such as DCC public IP/range and plugin loading stay
commented until explicitly configured.

## Debian 13 fresh-install CI gate

The public Debian 13 badge is backed by
`.github/workflows/debian13.yml`, which runs inside the official
`debian:13-slim` container. The gate verifies the distribution identity, the
Debian system Perl 5.40 baseline, the documented bootstrap/MariaDB development
tooling, and the complete runtime Perl module set built for that system Perl.

It then copies a clean checkout under `/home/mediabot/mediabot_v3`, switches to
a dedicated non-root `mediabot` account and exercises the real configuration
entry point in non-destructive fresh mode:

```bash
./configure \
  --config /home/mediabot/mediabot_v3/mediabot.conf \
  --sync-only \
  --skip-db \
  --skip-cpan \
  --yes
```

The generated file must be mode `0600`, keep `PARTYLINE_EVAL_ENABLED=0`, and
pass the strict sample-driven configuration audit. The workflow uses `cpanm`
only as a CI-local dependency builder before calling the supported
`install/cpan_install.sh --verify-only` verifier; this does not change the
operator-facing CPAN installation policy.

The quick setup test uses a separate copy of the candidate and a temporary
MariaDB data directory with TCP disabled. It runs the wizard as `mbquick`,
checks the private configuration and queries the saved IRC network, server
and console channel. It restores an in-flight checkpoint to exercise resume
after the IRC commit and checks that the configuration stays identical.
It also checks that a second installation cannot reuse
the database, then reconnects with the generated credentials for a strict
drift check. The test scans captured output for the generated password.

This test uses the local socket administrator and verifies the Perl modules
built earlier in CI. It does not exercise production sudo permissions,
repeat the CPAN download or connect to IRC.

The same job then starts MariaDB from the Debian 13 package and exercises the
real fresh-database installer:

```bash
install/db_install.sh -c /home/mediabot/mediabot_v3/mediabot.conf
```

CI accepts the installer's safe defaults, confirms that the atomic root-side
configuration update preserves `mediabot:mediabot` ownership and mode `0600`,
and finally reconnects with the generated application credentials to run:

```bash
perl tools/check_schema_drift.pl \
  --conf=mediabot.conf \
  --strict \
  --types \
  --indexes
```

This proves that `install/mediabot.sql`, application-user creation, config
persistence and the strict schema/type/index contract agree on Debian 13 /
MariaDB. The generated database password is not printed when `db_install.sh`
is called with `-c`; it is stored only in the private configuration file.

The gate also runs two interactive server helpers with separate temporary
configurations against that disposable MariaDB instance. A third connection
holds the network lock. The test checks the five-second timeout without an
insert, waits for both helpers to queue, then disconnects the lock holder.
It requires one saved server, one duplicate report and a free lock.

The container gate deliberately does **not** claim to replace live systemd or
IRC end-to-end validation. Those deployment/runtime boundaries remain separate
readiness checks.

## Existing installation

Running `./configure` against an existing `mediabot.conf` is non-destructive by
default.

The wizard:

1. creates a backup under `config-backups/`;
2. merges missing sample defaults;
3. keeps current values and secrets;
4. preserves custom keys and custom sections;
5. normalizes duplicate active keys;
6. offers a database drift check;
7. offers, but does not force, dependency and IRC/network review.

Example:

```bash
./configure --config /home/mediabot/mediabot_v3/mediabot.conf
```


### CPAN execution directory

The Perl dependency installer remains **100% CPAN-based**. It resolves its own
`install/` directory before invoking `install_perl_module.sh`, so it works
whether called from the repository root, from `install/`, or through `sudo`.
Summary and detailed logs are always written to:

```text
install/cpan_install.log
install/cpan_install_details.log
```

The wizard checks prerequisites before writing configuration files.
With `--skip-cpan` or `--drift-only`, it skips checks for `cpan`, `make`,
`gcc` and a downloader. With `--skip-db`, it skips the MySQL client and
`find` checks. Both installation phases require `sudo` when enabled.
Skipping installation assumes any required Perl modules are already installed.

For configuration work alone, use
`./configure --sync-only` as the dedicated non-root user. This mode runs the
Perl configuration helper and audit without requiring CPAN, build tools,
a downloader, the MySQL client or sudo. If combined with `--drift-only`,
the drift workflow takes precedence.

The runtime uses the `DBD::MariaDB` CPAN driver. If that module is not already
installed, the wizard also requires `mariadb_config` or `mysql_config` so CPAN
can compile it. On Debian, `libmariadb-dev` provides the required native client
headers and build metadata. It is not a Perl module package; Perl dependencies
remain installed by CPAN.

Do not use Debian packages such as `libdbi-perl`, `libdbd-mariadb-perl` or
`libdbd-mysql-perl` as substitutes for the supported CPAN dependency phase.

CPAN is executed with `umask 022` so modules installed under `/usr/local` remain
readable and traversable by the dedicated Mediabot account. Installer logs stay private in mode `0600` and are returned to the user who invoked the installer through `sudo`.

After the root-side CPAN phase, the complete module set is checked again as the
non-root Mediabot runtime user:

```bash
install/cpan_install.sh --verify-only
```

This second pass catches permission problems that a root-only verification
cannot see, before the IRC/database configuration assistant continues.

## Database drift workflow

For an existing database, the wizard runs:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --strict --types --indexes
```

If drift is found, it writes a review report under `run/` using the same
type/index-aware checks and lists the official files in `install/migrations/`.
The wizard publishes a `.txt` report only after the generator succeeds with
nonempty output. If generation fails, the wizard stops before migration
selection and returns the generator’s exit code. Empty output after a
successful exit returns status `2`. Diagnostics stay on standard error.

If the report destination already exists or the rename fails, the wizard
removes its temporary report and stops before migration selection. Existing
reports and directories are preserved.

Generated SQL is **never** applied automatically.

If listing or sorting the official migrations fails, the wizard keeps the
review report, returns the failing command’s status and hides the partial
list. An empty directory leaves the drift unresolved without offering a choice.

The wizard reads each filename as a single record. If a name contains a
control character such as a newline or tab, it exits with status 2 before
displaying any choices. The review report remains available.

Before prompting for a row, the guided selector reads `mysql.MAIN_PROG_DDBNAME`.
A failed lookup preserves the helper’s exit status. An empty name or a name
containing anything outside `[A-Za-z0-9_]` stops selection with status 2
before sudo, following the same naming rule as `install/db_migrate.sh`.

The guided selector reads row numbers in decimal. For example, `010` selects
row 10. Zero and numbers beyond the last displayed row are rejected before
confirmation. After a successful import, the selector skips that row for
the rest of the session, even if entered with different leading zeros.
Declining a row leaves it available. A new session starts with no rows
marked as applied, so review the latest drift report before selecting.

The optional guided selector can only run an official migration after an
explicit selection and confirmation. The wizard uses `sha256sum` to compare
the selected SQL file immediately before the prompt and after confirmation.
Both checks require a readable, nonempty regular file and reject symbolic
links. If either check fails or the contents differ, the wizard exits with
status `2` before sudo. Refresh the list and review the file again.
The import helper (`install/db_migrate.sh`) also rejects a symbolic link
as the SQL file before calling MySQL, including when invoked directly with
a relative or absolute path. It rejects control characters anywhere in the
SQL path without printing that path. Neither check locks the file during
import. If the MySQL client exits with a nonzero status, the helper returns
that status without announcing success.

For each confirmed import, `configure.log` records the filename and whether
the helper completed or failed. On failure, the wizard records the exit code,
returns it immediately and skips all remaining choices. Earlier changes may
still be present. Save the log before retrying and check the database state.
The wizard clears the log after configuration selection. Closing the file
prompt leaves the previous log intact. If `--drift-only` cannot find the
selected file, it exits with status 1 before clearing the log or creating
directories. A completed helper call
alone does not establish that the database is in sync.

Pressing Enter at the migration menu or reaching end of input closes the
selector. The confirmation prompt requires a complete line. If input closes
before the newline, the pending migration remains unapplied. The drift checker then runs again with
`--strict --types --indexes`. The final entry in `configure.log` for this
check distinguishes a synchronized database (exit 0), unresolved drift
(exit 1) and a checker failure (other nonzero status). The wizard preserves
the checker’s exit code and exits non-zero if the check fails or drift remains.
Use `--sync-only` or
`--skip-db` when the intent is configuration maintenance without DB validation.

Combining `--drift-only` with `--skip-db` requests a database check while
disabling it. The wizard reports the conflict on standard error and exits
with status `2` before writing the log or creating directories.

To check the database alone, run the following command.

```bash
./configure --config mediabot.conf --drift-only
```

## Synchronize config only

To add missing defaults, normalize duplicate keys and create a backup without
touching the database or IRC records:

```bash
./configure --config mediabot.conf --sync-only
```

## Useful options

```text
-c, --config FILE   choose the config path
--resume            resume a quick install after successful SQL import
--quick             guided fresh install with local MariaDB
--check             preview tools and configuration path without writes
--sync-only         merge/audit config and stop
--skip-db           skip database creation and drift checks
--skip-cpan         skip Perl dependency installation
--drift-only        run only the existing-database drift workflow
-y, --yes           accept safe default answers where supported
-s FILE             legacy server configuration mode
-l                  list servers with legacy -s mode
```

## Atomic configuration engine

The core engine can be used directly for diagnostics:

```bash
perl install/configure_config.pl \
  --sample mediabot.sample.conf \
  --config mediabot.conf \
  --mode audit \
  --strict
```

Read one setting without sourcing or evaluating the file:

```bash
perl install/configure_config.pl \
  --config mediabot.conf \
  --get mysql.MAIN_PROG_DDBNAME
```

Do not `source` or `eval` `mediabot.conf`. It is an INI file, not a shell script.
