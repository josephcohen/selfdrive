#!/bin/bash
# Start the example: a demo app with a feedback box and a Changelog, on a local stand-in for
# the queue. No accounts, no network, nothing installed. Needs python3.
#
#   example/run.sh [port]        then open the address it prints
#   example/agent.sh             in another terminal, each time you want the agent to wake
#
# State lives in example/.state and is reset on every start.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
STATE="$HERE/.state"
PORT="${1:-8787}"
rm -rf "$STATE" && mkdir -p "$STATE"

# The runner token, made the way the playbook says: random, kept out of the repository, and
# only its SHA-256 given to the backend.
TOKEN=$(python3 -c 'import secrets; print(secrets.token_hex(32))')
(umask 077 && printf '%s\n' "$TOKEN" > "$STATE/token")
printf %s "$TOKEN" | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())' > "$STATE/token.sha256"

# What an app keeps at the top of its repository (templates/selfdrive.env).
cat > "$STATE/selfdrive.env" <<EOF
SELFDRIVE_APP=selfdrive_example
SELFDRIVE_SUPABASE_URL=http://127.0.0.1:$PORT
SELFDRIVE_SUPABASE_KEY=sb_publishable_example
EOF

echo '{ "theme": "light", "accent": "#FFCB05", "scale": 1 }' > "$STATE/app.json"
echo '{ "build": 1 }' > "$STATE/build.json"
printf '[\n  { "build": 1, "date": "%s", "changes": ["The first build."] }\n]\n' "$(date +%F)" > "$STATE/changelog.json"

exec python3 "$HERE/server.py" "$STATE" "$PORT"
