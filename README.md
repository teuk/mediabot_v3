# Mediabot v3

> An IRC companion for community memory, channel administration and opt-in conversation. Written in Perl, with per-channel controls and an offline test suite.

<p align="center">
  <a href="https://github.com/teuk/mediabot_v3/releases/tag/3.7">
    <img src="docs/mediabot-3.7-github-social-preview.png" width="1280" alt="Mediabot 3.7 stable release: a luminous community chat core, Perl plugins and memory rise from an open technological grimoire.">
  </a>
</p>

<p align="center">
  <a href="https://github.com/teuk/mediabot_v3/releases/tag/3.7"><img alt="Stable release 3.7" src="https://img.shields.io/badge/stable-3.7-2ea44f"></a>
  <a href="https://github.com/teuk/mediabot_v3/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/teuk/mediabot_v3/actions/workflows/ci.yml/badge.svg?branch=master&event=push"></a>
  <a href="https://github.com/teuk/mediabot_v3/actions/workflows/debian13.yml"><img alt="Debian 13 fresh-install gate" src="https://github.com/teuk/mediabot_v3/actions/workflows/debian13.yml/badge.svg?branch=master&event=push"></a>
  <a href="https://github.com/teuk/mediabot_v3/actions/workflows/debian13.yml"><img alt="Tested with Perl 5.40" src="https://img.shields.io/badge/Perl-5.40-39457E?logo=perl&logoColor=white"></a>
  <a href="LICENSE.md"><img alt="GPL-3.0-or-later" src="https://img.shields.io/badge/license-GPL--3.0--or--later-4c1"></a>
  <a href="https://github.com/teuk/mediabot_v3/discussions"><img alt="GitHub Discussions" src="https://img.shields.io/badge/community-Discussions-8250df?logo=github"></a>
</p>

Mediabot helps IRC communities **run, remember and understand their channels**. It combines an event-driven IRC core, channel administration, persistent MariaDB-backed memory, community analytics, media integrations and production-oriented tooling.

<p align="center">
  <a href="https://github.com/teuk/mediabot_v3/releases/tag/3.7"><strong>Download stable 3.7</strong></a>
  ·
  <a href="https://github.com/teuk/mediabot_v3/wiki/Installation"><strong>Installation guide</strong></a>
  ·
  <a href="https://github.com/teuk/mediabot_v3/wiki/Command-reference"><strong>Command reference</strong></a>
  ·
  <a href="https://github.com/teuk/mediabot_v3/discussions"><strong>Ask a question</strong></a>
</p>

Network history and public dashboards: [NETWORK_STATS.md](docs/NETWORK_STATS.md).

Undernet X authentication and recovery: [XAUTH_UNDERNET.md](docs/XAUTH_UNDERNET.md).

## Build plugins in Perl, Python or Tcl

**Start here** · [Tutorials in English](https://github.com/teuk/mediabot_v3/wiki/Tutorials)
· [Tutoriels en français](https://github.com/teuk/mediabot_v3/wiki/Tutorials-FR)

### Choose your plugin workshop

| Language or guide | English | Français |
| --- | --- | --- |
| Perl | [English](https://github.com/teuk/mediabot_v3/wiki/Perl-plugin-lab) | [Français](https://github.com/teuk/mediabot_v3/wiki/Perl-plugin-lab-FR) |
| Python | [English](https://github.com/teuk/mediabot_v3/wiki/Python-plugin-lab) | [Français](https://github.com/teuk/mediabot_v3/wiki/Python-plugin-lab-FR) |
| Tcl | [English](https://github.com/teuk/mediabot_v3/wiki/Tcl-plugin-lab) | [Français](https://github.com/teuk/mediabot_v3/wiki/Tcl-plugin-lab-FR) |
| Package layout and JSON | [English](https://github.com/teuk/mediabot_v3/wiki/Plugin-structure-and-JSON) | [Français](https://github.com/teuk/mediabot_v3/wiki/Plugin-structure-and-JSON-FR) |

From a development checkout, create a working plugin in a temporary
workspace and try it in the offline console.

```bash
perl tools/plugin_v3_workshop.pl --start my-first-plugin-v3 --language python --command hello
```

Type `!hello`, try `!hello help`, then type `:quit`. The Icebreaker lab
below shows how to change the code, add a test, prepare an IRC trial and
share a ZIP that another developer can verify and replay.

| What you want to do | English | Français |
| --- | --- | --- |
| Create, edit and test your first API v3 plugin | [First plugin](https://github.com/teuk/mediabot_v3/wiki/Writing-a-Mediabot-plugin-v3) | [Premier plugin](https://github.com/teuk/mediabot_v3/wiki/Writing-a-Mediabot-plugin-v3-FR) |
| Go from a working script to a tested plugin on a development channel | [Icebreaker lab](https://github.com/teuk/mediabot_v3/wiki/Icebreaker-plugin-lab) | [Atelier Brise-glace](https://github.com/teuk/mediabot_v3/wiki/Icebreaker-plugin-lab-FR) |
| Share a tested plugin as a ZIP | [Share a plugin](https://github.com/teuk/mediabot_v3/wiki/Icebreaker-plugin-lab#7-share-your-plugin-and-its-tests) | [Partager un plugin](https://github.com/teuk/mediabot_v3/wiki/Icebreaker-plugin-lab-FR#7-partage-ton-plugin-et-ses-tests) |
| Replay the tests of a received ZIP and keep a report | [Check a plugin ZIP](https://github.com/teuk/mediabot_v3/wiki/Icebreaker-plugin-lab#8-check-the-received-zip-in-one-command) | [Contrôler un ZIP](https://github.com/teuk/mediabot_v3/wiki/Icebreaker-plugin-lab-FR#8-vérifie-le-zip-reçu-en-une-commande) |
| Follow the code line by line in Perl, Python or Tcl | [Code and JSON](https://github.com/teuk/mediabot_v3/wiki/Plugin-code-and-JSON) | [Code et JSON](https://github.com/teuk/mediabot_v3/wiki/Plugin-code-and-JSON-FR) |
| Rehearse an IRC dialogue, replay tests and save a report | [Plugin workshop](https://github.com/teuk/mediabot_v3/wiki/Plugin-workshop) | [Atelier des plugins](https://github.com/teuk/mediabot_v3/wiki/Plugin-workshop-FR) |
| Choose a template or find the right tool | [Developer toolkit](https://github.com/teuk/mediabot_v3/wiki/Mediabot-script-developer-toolkit) | [Boîte à outils](https://github.com/teuk/mediabot_v3/wiki/Mediabot-script-developer-toolkit-FR) |
| Read an HTTPS response in Tcl or Python | [HTTPS tutorial](https://github.com/teuk/mediabot_v3/wiki/Read-HTTPS-in-a-Mediabot-script) | [Tutoriel HTTPS](https://github.com/teuk/mediabot_v3/wiki/Read-HTTPS-in-a-Mediabot-script-FR) |
| Deploy Lune, a Tcl plugin that uses an API | [Deploy Lune](https://github.com/teuk/mediabot_v3/wiki/Deploy-the-Lune-Tcl-plugin) | [Déployer Lune](https://github.com/teuk/mediabot_v3/wiki/Deploy-the-Lune-Tcl-plugin-FR) |
| Write a script with API v2 | [First API v2 script](https://github.com/teuk/mediabot_v3/wiki/Writing-a-Mediabot-script-EN) | [Premier script API v2](https://github.com/teuk/mediabot_v3/wiki/Writing-a-Mediabot-script) |
| Find an API v2 example to adapt | [Five script recipes](https://github.com/teuk/mediabot_v3/wiki/Mediabot-script-recipes-EN) | [Cinq recettes de scripts](https://github.com/teuk/mediabot_v3/wiki/Mediabot-script-recipes) |
| Diagnose an API v2 script offline | [Debug a script](https://github.com/teuk/mediabot_v3/wiki/Debug-a-script-offline) | [Déboguer un script](https://github.com/teuk/mediabot_v3/wiki/Debug-a-script-offline-FR) |

**In the repository** · [Runnable API v3 examples by task](plugins/examples-v3/README.md)
· The same channel-link command in
[Perl](plugins/examples-v3/lienscanal/lienscanal-perl-v3/lib/ChannelLinks.pm),
[Python](plugins/examples-v3/lienscanal/lienscanal-python-v3/lib/channel_links.py)
and [Tcl](plugins/examples-v3/lienscanal/lienscanal-tcl-v3/lib/channel_links.tcl).

| Guides in a checkout | English | Français |
| --- | --- | --- |
| First plugin | [English](docs/WRITE_A_MEDIABOT_PLUGIN.md) | [Français](docs/WRITE_A_MEDIABOT_PLUGIN_FR.md) |
| Icebreaker lab | [English](docs/PLUGIN_ICEBREAKER_LAB.md) | [Français](docs/PLUGIN_ICEBREAKER_LAB_FR.md) |
| Developer toolkit | [English](docs/SCRIPT_DEVELOPER_TOOLKIT.md) | [Français](docs/SCRIPT_DEVELOPER_TOOLKIT_FR.md) |
| HTTPS tutorial | [English](docs/SCRIPT_HTTPS_TUTORIAL.md) | [Français](docs/SCRIPT_HTTPS_TUTORIAL_FR.md) |
| Lune walkthrough | [English](docs/LUNE_TCL_TUTORIAL.md) | [Français](docs/LUNE_TCL_TUTORIAL_FR.md) |

## Clone and contribute

Explore the development branch in your own checkout:

```bash
git clone https://github.com/teuk/mediabot_v3.git
cd mediabot_v3
```

The [developer guide](docs/DEVELOPING.md) walks through local Perl dependencies,
one offline test slice and the source owners to follow. You can work on games,
parsers and plugins without starting IRC or creating a Mediabot database.
Start with [Trivia](Mediabot/Games/Trivia.pm),
[quote guessing](Mediabot/Games/QuoteGame.pm), or the
[plugin workshop](docs/PLUGIN_WORKSHOP.md), then follow
[CONTRIBUTING.md](CONTRIBUTING.md) to prepare a focused change.

`master` now follows the **3.8dev** development line. Use the verified, tagged
**3.7** release artifacts for production. The completed 3.6dev line remains
the history of the 3.7 release; new work is recorded separately under Unreleased.

## Development walkthroughs

- [First channel in 3.6dev](docs/FIRST_CHANNEL_3.6DEV.md): installation gates,
  first identity, discovery, diagnostics and a quiet memory demonstration.
- [Conversation profiles](docs/CONVERSATION_PROFILES.md): explicit per-channel
  quiet/balanced/animated settings and guarded restoration.
- [Plugin workshop](docs/PLUGIN_WORKSHOP.md): generate a minimal default-off
  package, test its native lifecycle offline, then supervise one dev channel.
- [Closed 3.6dev roadmap](docs/ROADMAP_3.6DEV.md): the five delivered directions
  and confirmed MB938–MB949 results.
- [Deployment and release acceptance](docs/RELEASE_ACCEPTANCE_3.6DEV.md): the
  remaining field checks, tracked separately from the closed development cycle.

## What Mediabot provides

| Area | Capabilities |
| --- | --- |
| IRC runtime | `Net::Async::IRC`, reconnect handling, moderation, antiflood, URL/media enrichment and multi-network operation |
| Community memory | Seen history, quotes, factoids, karma, notes, reminders, achievements, milestones and channel analytics |
| Conversation | Per-channel Hailo brains and independently gated OpenAI, Claude and Gemini integrations |
| Administration | Global roles, numeric per-channel access, feature chansets and TCP/DCC Partyline |
| Operations | MariaDB schema validation, ordered migrations, systemd deployment, Doctor diagnostics, Prometheus metrics and structured logs |
| Optional services | mbweb console, read-only by default, and shared Icecast/Liquidsoap radio requests |

Features are enabled deliberately per channel. External work is bounded so it cannot silently become an unbounded IRC event-loop dependency.

```mermaid
flowchart TB
    IRC["IRC networks"] --> Core["Mediabot core"]
    Core --> Policy["Roles and channel policy"]
    Policy --> Features["Commands, memory and conversation"]
    Core <--> DB["MariaDB"]
    DB --> Web["mbweb"]
    Core --> Metrics["Prometheus and logs"]
```

## Release lines

| Line | Status | Recommended use |
| --- | --- | --- |
| **3.7** | Current stable release | Production installations from verified release artifacts |
| **3.8dev** | Current development line | Development and supervised testing |
| **3.6dev** | Development line completed for 3.7 | Evaluation of the preceding development snapshots |

Stable and development installations should use separate directories, configurations, systemd instances, runtime files and IRC identities.

```text
3.7      current stable release
3.8dev   current development line
```

### Mediabot 3.7 release notes

See [the 3.7 notes](docs/RELEASE_NOTES_3.7.md) for the plugin platform,
longest-word game, French Trivia, link previews and operational fixes.
The [acceptance sheet](docs/RELEASE_ACCEPTANCE_3.7.md) distinguishes the
verified candidate/CI from operator-managed field checks. The banner celebrates the 3.7 release; the 3.5 qualification results below
remain historical evidence for their original tagged source.

### Stable 3.5 release evidence

| Gate | Accepted result |
| --- | --- |
| Complete local suite | 927 files · 18,760 assertions passed |
| Cross-cutting audit | 37/37 fail-closed security invariants across 16 axes |
| Published source | Tagged commit `a55d030` with reproducible archives and SHA-256/SHA-512 manifests |

These are release-gate results for the tagged 3.5 source, not rolling coverage claims. See the [Mediabot 3.5 release notes](docs/RELEASE_NOTES_3.5.md) for the exact boundary.

## Quick installation on Debian 13

The complete procedure, including upgrades and optional services, is in the [Installation wiki page](https://github.com/teuk/mediabot_v3/wiki/Installation).

### 1. Install the base system

As `root`:

```bash
apt update
apt install -y \
  sudo \
  git \
  curl \
  wget \
  jq \
  unzip \
  zip \
  ca-certificates \
  perl \
  build-essential \
  make \
  gcc \
  pkg-config \
  mariadb-server \
  mariadb-client \
  libmariadb-dev

systemctl enable --now mariadb.service
adduser mediabot
```

`libmariadb-dev` provides the headers required to build `DBD::MariaDB`. `./configure` installs and verifies `DBI`, `DBD::MariaDB` and the remaining Perl modules through CPAN.

Do not install every optional integration by default. Chromium, Apache, Node.js, Prometheus, Icecast and Liquidsoap are needed only for the features that use them.

### 2. Create the dedicated account

Mediabot must not run as root. Continue the remaining installation as `mediabot`:

```bash
su - mediabot
```

### 3A. Install stable 3.7

Use this path for production. Download one published archive and both checksum manifests from the [3.7 release](https://github.com/teuk/mediabot_v3/releases/tag/3.7), then place them in `/home/mediabot`.

As `mediabot`, for the `.tar.gz` archive:

```bash
cd /home/mediabot || exit 1

grep 'mediabot_v3-3.7.tar.gz$' mediabot_v3-3.7-SHA256SUMS |
  sha256sum -c -
grep 'mediabot_v3-3.7.tar.gz$' mediabot_v3-3.7-SHA512SUMS |
  sha512sum -c -

tar -xzf mediabot_v3-3.7.tar.gz
mv mediabot_v3-3.7 mediabot_v3
cd /home/mediabot/mediabot_v3 || exit 1

test "$(tr -d '\n' < VERSION)" = '3.7'
```

For the `.tar.xz` archive, select its checksum lines and extract it with `tar -xJf`. Do not use GitHub's automatically generated source ZIP instead of the verified project release artifacts.

### 3B. Inspect the selected source with Git

Use a separate directory and identity for source evaluation:

```bash
cd /home/mediabot || exit 1
git clone https://github.com/teuk/mediabot_v3.git
cd /home/mediabot/mediabot_v3 || exit 1

git status --short
git branch --show-current
cat VERSION
```

Check `VERSION` and the exact commit before choosing a deployment. The default
branch can move after a release; it is not a substitute for the verified tag.
Do not overwrite an existing installation with these fresh-install commands.

### 4. Run `./configure`

For a fresh installation, use the supported wizard instead of manually copying the sample configuration:

```bash
cd /home/mediabot/mediabot_v3 || exit 1
./configure
```

The wizard generates `mediabot.conf`, installs and verifies Perl dependencies, creates the fresh database and application account, collects IRC/network settings and performs a final drift audit.

`mediabot.sample.conf` is a reference file. Do not copy it blindly over a generated or existing configuration.

Confirm that the resulting configuration is private:

```bash
chmod 600 mediabot.conf
vi mediabot.conf
stat -c '%U:%G %a %n' mediabot.conf
```

Expected:

```text
mediabot:mediabot 600 mediabot.conf
```

Never commit the real `mediabot.conf`. Passwords, IRC credentials, API keys, tokens, logs and runtime state also remain private.

### 5. Validate before the first start

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --strict --types --indexes

perl -I. -c mediabot.pl
perl t/test_commands.pl --fast --progress
```

A non-zero strict schema result is an installation failure. Do not apply historical migrations to a fresh database.

### 6. Start in the foreground

```bash
perl mediabot.pl --conf=mediabot.conf
```

Check the application log first, normally `mediabot.log`. Once the bot is connected:

```text
!version
!uptime
!help
!features
```

Register the first Owner only in a private message:

```text
/msg BotNick register OwnerName StrongPassword
```

Then verify the recognized identity and channel access:

```text
!whoami
!access #channel
```

The documentation uses `!` consistently as its example IRC prefix. `MAIN_PROG_CMD_CHAR` can deliberately configure another prefix. Partyline commands retain their leading dot.

Do not switch to systemd until foreground startup is clean.

### 7. Install the systemd instance

Stop the foreground process cleanly, then install the published template and instance definition:

```bash
cd /home/mediabot/mediabot_v3 || exit 1

sudo ./install/systemd_install.sh \
  --instance prod \
  --bot-dir /home/mediabot/mediabot_v3

sudo systemd-analyze verify /etc/systemd/system/mediabot@.service
sudo systemctl enable mediabot@prod.service
sudo systemctl start mediabot@prod.service
sudo systemctl status mediabot@prod.service --no-pager -l
```

The installer never starts or enables the service implicitly. See [Running with systemd](https://github.com/teuk/mediabot_v3/wiki/Running-with-systemd) and [`tools/systemd/README.md`](tools/systemd/README.md) for multi-instance and replacement rules.

## Commands, access and chansets

Mediabot combines two authorization models:

- global account roles: Owner, Master, Administrator and User;
- numeric per-channel levels for channel-scoped administration.

Feature switches are stored per channel as **chansets**. A capability registered in `CHANSET_LIST` is not automatically enabled everywhere.

`+AppleMusicFallback` optionally adds verified Spotify and YouTube track links
to Apple Music announcements. See [setup and matching limits](docs/APPLE_MUSIC_FALLBACK.md).

`+Reddit` enables compact Reddit previews with a black-on-orange badge,
UTF-8-safe titles and public attribution. It is off by default and independent
of `+UrlTitle`. See [supported links, activation and availability](docs/REDDIT_PREVIEWS.md).

Useful discovery commands include:

```text
!help
!help commands
!help chansets
!showcommands #channel
!access #channel
!chanset #channel +Games
```

Documentation:

- [Complete command reference](https://github.com/teuk/mediabot_v3/wiki/Command-reference) — all 249 built-in command help entries;
- [Plugin architecture](docs/PLUGIN_ARCHITECTURE.md) — core boundaries, API v2 freeze and API v3 roadmap;
- [Playful v3 pilot](docs/PLAYFUL_V3_PILOT.md) — first reversible command migration, supervised rollout and rollback;
- [Quote Reads v3 pilot](docs/QUOTE_READ_V3_PILOT.md) — observe-first migration and exact rollback for the first database-backed commands;
- [Interactive news](docs/INTERACTIVE_NEWS.md) — sourced bulletins, optional enrichment and development checks;
- [Horoscope](docs/HOROSCOPE.md) — compact FR/EN forecasts, signs and daily lucky details;
- [Automatic quotes](docs/RANDOM_QUOTES.md) — per-channel RandomQuote activation, frequency and troubleshooting;
- [Plugin API v3](docs/PLUGIN_API_V3.md) — strict packages, typed channel policy, versioned events, owned jobs, shared services, approved quote reads and an inert authorized-write gate;
- [Short Content v3 pilot](docs/SHORT_CONTENT_V3_PILOT.md) — observe-first proof and rollback for the first external-content package;
- [Command catalogue](docs/COMMAND_CATALOGUE.md) — MB749 registry-native built-in dispatch and migration rollback rules;
- [Plugin operations v3](docs/PLUGIN_OPERATIONS_V3.md) — diagnostics, bounded failure evidence and explicit per-resource/channel quarantine;
- [Public commands](https://github.com/teuk/mediabot_v3/wiki/Public-commands);
- [Private and administrative commands](https://github.com/teuk/mediabot_v3/wiki/Private-and-admin-commands);
- [Access levels](https://github.com/teuk/mediabot_v3/wiki/Access-levels);
- [Chansets](https://github.com/teuk/mediabot_v3/wiki/Chansets).

Database-backed dynamic commands are instance data and therefore cannot be exhaustively listed in static project documentation.

## Optional services

Install optional components only after the IRC bot is healthy:

| Component | Documentation |
| --- | --- |
| mbweb web console | [mbweb console](https://github.com/teuk/mediabot_v3/wiki/Mbweb-console) and [`contrib/mbweb/README.md`](contrib/mbweb/README.md) |
| Shared radio requests | [Radio](https://github.com/teuk/mediabot_v3/wiki/Radio) and [`docs/RADIO.md`](docs/RADIO.md) |
| Prometheus and Grafana | [Monitoring guide](https://github.com/teuk/mediabot_v3/wiki/Monitoring-with-Prometheus-and-Grafana) · [Grafana dashboard for one instance](contrib/grafana/INSTANCE_MINUTE.md) |
| TCP/DCC Partyline | [Partyline guide](https://github.com/teuk/mediabot_v3/wiki/Partyline) |
| Plugins and external scripts | [Developing plugins](https://github.com/teuk/mediabot_v3/wiki/Developing-plugins) |
| First script in Perl, Python or Tcl | [Step-by-step tutorial (French)](docs/WRITE_A_MEDIABOT_SCRIPT.md) |

The shared radio service was delivered during the completed 3.6dev cycle. Stable operators should follow the documentation shipped with their selected release.

## Upgrading an existing instance

Fresh installation and upgrade are different operations. Never import `install/mediabot.sql` over an existing database.

Before an upgrade:

1. read the [release and upgrade notes](https://github.com/teuk/mediabot_v3/wiki/Release-and-upgrade-notes);
2. back up the database, private configuration and runtime state;
3. synchronize configuration with `./configure --config mediabot.conf --sync-only`;
4. review and apply only the required migrations in the authoritative order from `install/migrations/README.md`;
5. require strict schema, type and index validation before restart.

See [Database migrations](https://github.com/teuk/mediabot_v3/wiki/Database-migrations) for the complete fail-closed workflow.

Generate a reviewable, type- and index-aware migration plan before changing an existing database:

```bash
perl tools/check_schema_drift.pl --conf=mediabot.conf --generate-migration --types --indexes
```

The Debian 13 workflow builds and installs from the exact non-publishable rehearsal archive (or exact stable archive), verifies its manifests, runs in the official `debian:13-slim` container with system Perl 5.40, and confirms dependencies with `install/cpan_install.sh --verify-only`. It starts the Debian 13 MariaDB server, exercises `install/db_install.sh -c mediabot.conf`, then requires `check_schema_drift.pl --strict --types --indexes`.

The same disposable gate loads the real stable `3.3` database schema from the Git tag. Released migration files remain immutable; the gate applies only ordered newer migrations, proves exact rollback, and checks deterministic reapplication. The exact archive, rollback and reapplication evidence means the archive-derived disposable gate is the MB725 final technical install/upgrade proof.

The systemd installation helper is also exercised in an isolated root and its installed unit is parsed by `systemd-analyze verify`. Live systemd deployment and IRC connectivity remain MB722 operational checks, not container-CI claims.

## Development and tests

During development, run syntax checks, the smallest targeted regression and the fast lane:

```bash
perl -I. -c mediabot.pl
perl t/test_commands.pl --progress --filter '<relevant test or number>'
perl t/test_commands.pl --fast --progress
git diff --check
```

Run the complete suite once for the final pre-commit or release candidate:

```bash
perl t/test_commands.pl --progress
./t/full_test.sh -d /tmp/mediabot_tests
```

Further references:

- [Testing](https://github.com/teuk/mediabot_v3/wiki/Testing);
- [Contribution guidelines](CONTRIBUTING.md);
- [Complete changelog](CHANGELOG.md);
- [Achievement accuracy and channel timezones](docs/ACHIEVEMENTS.md);
- [3.5 release notes](docs/RELEASE_NOTES_3.5.md);
- [3.6dev development line](https://github.com/teuk/mediabot_v3/wiki/Development-line-3.6dev);
- [Closed 3.6dev roadmap](docs/ROADMAP_3.6DEV.md);
- [Collective AI conversations and web research](docs/META_AI.md): concurrent OpenAI/Claude/Gemini, shared scoped memory and verified source links (dev pilot, disabled by default).
- [Hailo brain operations](docs/HAILO_BRAIN_MAINTENANCE.md);
- [Partyline architecture](docs/PARTYLINE_ARCHITECTURE.md).

## Operations and troubleshooting

Start with the application log:

```bash
tail -n 200 /home/mediabot/mediabot_v3/mediabot.log
```

Use `systemctl status` and the journal primarily for service lifecycle and restart evidence. The read-only Doctor can inspect a configured instance, including the durable result of the last built-in updater run, without repairing or restarting it:

```bash
perl tools/mediabot_doctor.pl --conf=mediabot.conf
perl tools/mediabot_doctor.pl --conf=mediabot.conf --domain updater
```

`!update status` is local-only and reads `/home/mediabot/.mediabot_v3.update-status.json`; it does not contact GitHub or start an update.

See [Troubleshooting](https://github.com/teuk/mediabot_v3/wiki/Troubleshooting) for the evidence checklist and subsystem-specific routes.

## Security

- Never run Mediabot as `root`.
- Keep configuration and provider credentials outside Git.
- Bind local metrics and optional HTTP services to loopback unless a trusted authenticated proxy is used.
- Give mbweb a dedicated least-privileged database identity.
- Do not expose Liquidsoap control sockets to remote IRC clients.
- Report vulnerabilities privately according to the [security policy](.github/SECURITY.md).

## Community and support

- [Report a bug](https://github.com/teuk/mediabot_v3/issues/new?template=bug_report.md)
- [Request a feature](https://github.com/teuk/mediabot_v3/issues/new?template=feature_request.md)
- [GitHub Discussions](https://github.com/teuk/mediabot_v3/discussions)
- [Support guidelines](SUPPORT.md)
- [Code of Conduct](CODE_OF_CONDUCT.md)

Live IRC support is available on EpiKnet (`irc.epiknet.org`, TLS port `6697`) in `#i/o`.

## License

Mediabot v3 is free software licensed under the **GNU General Public License version 3 or later** (`GPL-3.0-or-later`). See [LICENSE.md](LICENSE.md).

See [Open-Meteo and GeoNames attribution](docs/DAYLIGHT.md#data-attribution) for the data used by daylight and forecasts.

## Development approach

Mediabot uses LLM-assisted development. Contributions are expected to include
reviewable changes and the checks described in [CONTRIBUTING.md](CONTRIBUTING.md).

### Try the longest-word plugin

Play a finite multiplayer letter game with an asynchronous MariaDB dictionary,
per-channel matches and persistent best-match records. Try its rules locally
with Perl core modules only:

```sh
perl tools/word_game_demo.pl --check
```

The [Perl API v3 package](plugins/longest-word-v3/README.md) starts off by default.
See the [operator guide](docs/LONGEST_WORD_PLUGIN.md) to connect `DICT.DICT`
and enable `!motlong` on a chosen channel. During a round, type your word directly.
`!motlong score`, `!motlong top total` and `!motlong top semaine` show persistent
personal, cumulative and weekly standings; `!motlong records` keeps best matches.
