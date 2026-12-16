# Releasing Mediabot

This page documents the stable release path. It is intentionally stricter than
creating a private development snapshot.

## Active development cycle

After the 3.9 publication, the maintainer opens the next development line on
`master` with `commit.sh --development 3.10`. The resulting VERSION is
`3.10dev-YYYYMMDD_HHMMSS`. The stable 3.9 tag remains the production reference.

Debian 13 CI builds a non-publishable 3.11 rehearsal from 3.10dev for its
fresh-install and historical database checks. Publishing 3.11 would require
its own release qualification and an explicit stable tag.

See the [3.10dev readiness review](RELEASE_ACCEPTANCE_3.10DEV.md) for the
verified 3.9 upgrade rehearsal, remaining instance checks and publication criteria.

## Development cycle for 3.9

The operator opened 3.8dev on 30 October 2026 after publication of stable 3.7.
The development cycle used the native `3.8dev-YYYYMMDD_HHMMSS` format.
The 3.9 source freezes that cycle. The next development line opens separately
after the stable release has been verified.

See [3.9 release qualification](RELEASE_ACCEPTANCE_3.9.md) for the open gates
across database migration, the updater, IRC, web and plugins.

Debian CI builds a non-publishable 3.9 rehearsal from 3.8dev, or a stable-shaped
archive from an explicit final `VERSION=3.9` commit. Both forms qualify the
3.7 database upgrade on the extracted archive. The fresh-install and historical
3.3 upgrade checks still run. The separate 3.5-to-3.7 qualifier and the 3.7
publisher retain their 3.7 scope.

## Release identity

Mediabot uses odd minor versions for stable releases and even minor versions for
development lines.

The selected stable identity for the final metadata commit is:

```text
stable version: 3.9
Git tag:        3.9
archive root:   mediabot_v3-3.9/
```

Every release command must name both the intended stable version and its exact
Git ref. The artifact builder deliberately has no implicit version or ref. This
prevents an old default from silently packaging a newer release under the wrong
identity.

The examples below use shell variables. Set them once, review them, and keep
them unchanged for the complete release procedure:

```bash
release_version='3.9'
release_ref="$release_version"
release_dest='/home/wws/downloads/mediabot'

printf 'VERSION=%s REF=%s DEST=%s\n' \
  "$release_version" "$release_ref" "$release_dest"
```

Mediabot 3.5 became stable through the explicit MB727 release decision.
The operator explicitly approved the stable 3.7 release on 30 October 2026.
The tag and public artifacts follow green CI on the final metadata commit. For a
later candidate, substituting another version in preparation commands does not declare it stable:
the final release gate must still set the exact stable
`VERSION`, create the matching tag and publish the verified artifacts.

## 0. Rehearse the artifacts from the committed candidate

From a clean committed candidate on the preceding even development line, run:

```bash
cd /home/mediabot/mediabot_v3 || exit 1

tools/rehearse_release_artifacts.sh \
  --version "$release_version" \
  --ref HEAD
```

The rehearsal builds the candidate artifacts twice and compares all six files
byte for byte. Their names contain `rehearsal` and the source commit, their
metadata says `not publishable`, and their embedded `VERSION` remains the
committed development version. The command must finish with
`RELEASE_REHEARSAL=OK`. It neither changes the repository nor produces a stable
release artifact.

## MB725 Debian 13 candidate acceptance

The dedicated `debian13.yml` workflow is the final technical installation and
upgrade gate. On `3.4dev` it builds the exact non-publishable rehearsal archive;
on the final `VERSION=3.5` commit it builds the identically scoped stable
archive. It extracts that archive without Git metadata and uses only the
resulting tree for the fresh configuration, MariaDB, systemd and dependency
paths.

The same disposable job exports the real stable `3.3` schema from Git history,
applies the current candidate's ordered migrations, restores a deterministic
pre-upgrade dump byte for byte, and reapplies the upgrade to the same final
state. Both the normal CI workflow and this Debian 13 workflow must be green on
the accepted commit. This evidence does not change `VERSION`, create a tag or
publish an artifact; those remain explicit release actions below.

## MB787 3.7 candidate qualification

Before the 3.7 publication, the published stable remains **3.5**. On the
`3.6dev` line, the Debian 13 workflow packages the tested development commit as
a non-publishable 3.7
rehearsal. MB1022 also accepts the explicit final `VERSION=3.7` commit and its
matching stable-shaped archive; it requires a dated committed 3.7 release
heading. It installs only the selected unpacked archive. The historical stable 3.3 upgrade and its
rollback/reapplication proof remain in the same workflow.

MB787 adds an independent path from the actual annotated `3.5` tag. The gate
exports its schema and migration files from Git, checks that released migrations
are byte-identical, and requires the candidate's public migration order to
cover every SQL migration exactly once. In a disposable MariaDB instance it
applies only migrations added after 3.5, checks strict drift, restores a logical
dump byte for byte and reapplies the upgrade to the same final dump. Success
reports `MB787_LINEAGE=OK`, `MB787_ROLLBACK=OK` and `MB787_REAPPLY=OK`.

To inspect migration lineage without starting a database, unpack the verified
rehearsal or final archive and run `tools/qualify_37_upgrade.sh --repo <checkout>
--candidate <unpacked archive> --lineage-only`. The database trial runs only
inside disposable GitHub Actions CI. Its output does not declare 3.7 stable or
authorize publication, tagging, database changes on an installed instance, or
an update of production. A later release decision must be explicit.

The 3.7 release was approved on 30 October 2026; artifact publication is
recorded separately after final qualification. The completed
development work and the separate acceptance steps for `#i/o` are in the
[`3.6dev roadmap`](ROADMAP_3.6DEV.md). Qualification evidence can continue to
run in CI without opening a release or changing production.

## MB1022 / MB1023 — Prepare, decide, then publish

The preparation candidate is `1d2e97a4c7fa9e64476fe229429188f4c78a6921`,
VERSION `3.6dev-20261030_084326`. Its two CI workflows and reproducible
archives are verified; the operator confirmed the dev smoke recipe.
The operator confirmed the release decision with other unreported field checks
retained as documented follow-up. This evidence
does not automatically qualify the next metadata commit.

The variables and file names below describe the approved 3.7 publication.
They are a procedure, not evidence that publication happened. Run tag and
public-directory commands only after the final commit's two green workflows.
For development preparation before the final identity transition, use:

```bash
perl t/test_commands.pl --progress
(cd contrib/mbweb && npm test)
perl tools/security_audit.pl --quiet
perl tools/startup_integrity_check.pl --quiet
perl tools/mb_architecture_inventory.pl --check docs/generated/COMMAND_INVENTORY.md
# After the reviewed preparation commit, with a clean tracked worktree:
bash tools/rehearse_release_artifacts.sh --version 3.7 --ref HEAD
```

CI now runs mbweb and inventory checks explicitly. Both normal CI and Debian
13 acceptance must pass on the selected commit; local process-fixture failures
are not an exemption from that gate. The migration qualification remains
read-only with `--lineage-only` and starts MariaDB only in disposable CI.

The [3.7 acceptance sheet](RELEASE_ACCEPTANCE_3.7.md) records remaining real
checks. [Approved 3.7 notes](RELEASE_NOTES_3.7.md) describe the selected release
without claiming that the tag or artifacts are already published. The earlier 3.6dev acceptance sheet remains
historical evidence, not a successful new 3.7 recipe.

The approved final metadata patch prepares one coherent set of changes:

- exact `VERSION=3.7`, committed through native `commit.sh --release 3.7`;
- one dated `[3.7]` changelog section replacing the completed 3.6dev unreleased
  section, retaining historical entries and the dated 3.5 section;
- README status/download sections, SECURITY support table and this guide's
  current identity/examples synchronized to 3.7;
- final 3.7 notes and the regenerated command inventory for source line 3.7.

The existing README header and its historical 3.5 artwork/evidence are retained.
Its body links and installation instructions identify 3.7.
Do not relabel old test counts or old operational evidence as 3.7 results.
Release tests validate these two defined phases; an unrelated version is still
refused. The release decision is recorded above. Apply and commit the approved
metadata with the native helper, then qualify both remote workflows before
tagging it. Creating an archive in a disposable test fixture does not approve
its publication.

## Update an existing Git installation to an approved stable release

Use the version and full commit from the approved release on your configured
`origin`. Run as the bot's service account from its Git checkout. On a rehearsal
instance, use a test origin containing the annotated test tag.

```bash
release=3.9  # Replace with the approved version, or the test tag in rehearsal.
bash install/deploy_update.sh --conf mediabot.conf --release "$release" --check
```

A successful check prints `STABLE_CHECK=OK version=… commit=…`. It stages
and validates the candidate, then removes the staging directory. Compare that
commit with the release you approved. Once the instance and its database have
been backed up for the change window, use the same release and full commit.

```bash
commit=REPLACE_WITH_THE_FULL_APPROVED_COMMIT_SHA
bash install/deploy_update.sh --conf mediabot.conf --release "$release" --commit "$commit"
```

From IRC, an eligible instance accepts `update now X.Y SHA` from Master+.
On a stable installation, bare `update now` asks for the version and SHA.
The usual development-branch update continues on development installations.
The updater rejects a missing, lightweight or moved tag, a mismatched VERSION,
and a same-version or older target before stopping the bot. Systemd restart
checks and protected-instance rules still apply.

After switching, enter the active installation again by its absolute path.
Check `git rev-parse HEAD`, `VERSION`, `update status`, and a real command on
the rehearsal channel. The archived checkout `<project>.<N>`
keeps the previous code and private state. If activation fails during the
second rename, the updater restores the archived tree when the original path
is free. For an operator rollback, stop the rehearsal service, restore the
archived tree, restore the matching database backup as a separate step, and
start and verify the previous instance.

This path requires an installed updater with MB1520. For the first upgrade
from an older stable release, use the verified release archive or checked-out
release tag in the operator-managed upgrade procedure. A source tree installed
from a release archive has no `.git`; continue using the archive procedure for
that installation. See [the database upgrade guide](DB_MIGRATIONS.md) for the
separate schema migration and backup.

## Supported release-path authorities

| Boundary | Authoritative path |
| --- | --- |
| Fresh configuration and installation | `./configure` and `docs/CONFIGURE.md` |
| Existing database upgrade | `install/db_migrate.sh` in the exact order from `install/migrations/README.md` |
| IRC source update and rollback | `install/deploy_update.sh` |
| IRC systemd installation | `install/systemd_install.sh` and `tools/systemd/mediabot@.service.example` |
| mbweb deployment and rollback | `install/mbweb_deploy.sh` and `install/systemd/mbweb.service` |
| Candidate rehearsal | `tools/rehearse_release_artifacts.sh` |
| Stable artifact creation | `tools/build_release_artifacts.sh` |

No remote process-killing helper or file-by-file source copier is part of the
supported release path. Private configuration and runtime state remain outside
Git and outside public archives.

The private `snap_mediabot` ZIP may contain local collaboration tools. Public
release artifacts must be produced from the committed Git tag instead.

## 1. Final validation before the release commit

Run the complete test suite, security audit and integrity checks. Review the
staged file list and keep local configuration, `commit.sh`, MP3 files, backups
and snapshots out of Git.

## 2. Create the stable release commit

The local commit helper owns the VERSION transition:

```bash
cd /home/mediabot/mediabot_v3 || exit 1
./commit.sh --release "$release_version" --skip-preflight
```

Do not use normal auto mode for the stable release commit.

## 3. Create and push the release tag

After confirming that `VERSION` is exactly `$release_version` in the pushed
commit, both required workflows are green on that SHA and the operator has
approved publication:

```bash
cd /home/mediabot/mediabot_v3 || exit 1

git tag -a "$release_ref" -m "Mediabot $release_version"
git push origin "$release_ref"
```

The tag must point at the release commit.

## 4. Build the public artifacts

The builder uses `git archive`, honours `.gitattributes`, requires the tag to
point at HEAD and validates the extracted archive before publication.

On teuk.org, using the requested web-download directory:

```bash
cd /home/mediabot/mediabot_v3 || exit 1

tools/build_release_artifacts.sh \
  --version "$release_version" \
  --ref "$release_ref" \
  --dest "$release_dest"
```

The exact directory spelling above is intentional and follows the current
server path. Change `--dest` only if the web root uses a different path.

For `release_version=3.7`, the generated files are:

```text
mediabot_v3-3.7.tar.gz
mediabot_v3-3.7.tar.xz
mediabot_v3-3.7-FILES.txt
mediabot_v3-3.7-RELEASE.txt
mediabot_v3-3.7-SHA256SUMS
mediabot_v3-3.7-SHA512SUMS
```

Both archives contain the same `mediabot_v3-3.7/` tree. The release includes the
tracked `contrib/` and `plugins/` directories. It excludes local/runtime-only
material such as `commit.sh`, `mediabot.conf`, `mp3/` and `node_modules/`.

## 5. Verify the published directory

```bash
cd "$release_dest" || exit 1

sha256sum -c "mediabot_v3-${release_version}-SHA256SUMS"
sha512sum -c "mediabot_v3-${release_version}-SHA512SUMS"
gzip -t "mediabot_v3-${release_version}.tar.gz"
xz -t "mediabot_v3-${release_version}.tar.xz"

tar -tzf "mediabot_v3-${release_version}.tar.gz" |
  grep -F "mediabot_v3-${release_version}/contrib/" | head
tar -tJf "mediabot_v3-${release_version}.tar.xz" |
  grep -F "mediabot_v3-${release_version}/plugins/" | head
```

## 6. GitHub release and homepage

Pushing the annotated `3.7` tag now triggers `release37.yml` on this repository.
The workflow builds the exact tag with the native artifact builder and uses the
built-in GitHub Actions token; no local GitHub CLI or additional secret is
required. It independently verifies both successful master-push CI workflows
on that exact commit, the two local checksum manifests, and the names, sizes
and SHA-256 digests of all six uploaded assets. The release remains a draft
until the complete upload is verified, then becomes the latest stable release.

A retry resumes an exact managed draft or verifies an already complete managed
publication without rewriting it. A different existing release, unexpected
asset or mismatched digest stops publication without deletion. If a workflow
fails, inspect its reported step and rerun the job; never force-move the tag.

The public GitHub body is `docs/GITHUB_RELEASE_3.7.md`, including the banner
from the same immutable tag. Publishing does not restart or update instances.
The separate homepage download directory, if used, must receive the same native
filenames and byte-identical artifacts; the workflow does not write to teuk.org.

Do not start the next development line until the new release assets and public
release notes have been checked.

### GitHub publication for 3.9

Use the [3.9 acceptance plan](RELEASE_ACCEPTANCE_3.9.md) to qualify the final
commit. The separate `release39.yml` workflow responds to the annotated
`3.9` tag and uses [the bilingual GitHub release body](GITHUB_RELEASE_3.9.md).
The tagged commit must have `VERSION=3.9`, a dated 3.9 changelog heading and
successful master-push runs of both `ci.yml` and `debian13.yml` on that SHA.

Before creating or pushing the final tag, run the publisher's offline tests
and reproduce the artifact build using the exact final commit:

```bash
node --test tools/test_github_release.cjs
release_check=$(mktemp -d)
bash tools/build_release_artifacts.sh --version 3.9 --ref HEAD --dest "$release_check"
(cd "$release_check" &&
  sha256sum --strict -c mediabot_v3-3.9-SHA256SUMS &&
  sha512sum --strict -c mediabot_v3-3.9-SHA512SUMS)
```

The offline check uses `HEAD` as the archive's Git ref. The publication
workflow rebuilds from the annotated `3.9` tag and requires that tag in the
release manifest. The same six files must be present in the GitHub draft,
with matching names, sizes and digests, before the workflow makes it public.
