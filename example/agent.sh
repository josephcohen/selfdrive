#!/bin/bash
# One wake of the example's agent (agent.py): it works every actionable item through the real
# queue.sh and "ships" a build. Run it after sending feedback on the example page.
#
#   example/agent.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
STATE="$HERE/.state"
[ -f "$STATE/token" ] || { echo "Start the example first: example/run.sh" >&2; exit 2; }
# The same two things a real runner gets: the app's settings and its token.
export SELFDRIVE_CONFIG="$STATE/selfdrive.env"
export SELFDRIVE_EXAMPLE_RUNNER_ENV=/nonexistent
SELFDRIVE_EXAMPLE_RUNNER_TOKEN=$(cat "$STATE/token")
export SELFDRIVE_EXAMPLE_RUNNER_TOKEN
exec python3 "$HERE/agent.py" "$STATE"
