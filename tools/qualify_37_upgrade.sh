#!/usr/bin/env bash
# Keep the historical 3.7 operator command and CI entry point available.
set -Eeuo pipefail
exec bash "$(dirname -- "$0")/qualify_stable_upgrade.sh" 3.7 "$@"
