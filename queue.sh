#!/bin/bash
# The feedback queue, for working it from the command line (see selfdrive/PLAYBOOK.md).
# Talks to five token-gated database functions and the feedback-media server function, which
# hands out a ten-minute link to an item's screen recording. The token can do nothing else.
#
#   queue.sh list                                   actionable items as JSON (with their tasks)
#   queue.sh count                                  how many there are
#   queue.sh status <feedback-id> <status> [note]   new|planned|in_progress|needs_input|done|wont_do
#   queue.sh task <feedback-id> <title> [status]    add a task (todo|doing|done|skipped); prints its id
#   queue.sh task-status <task-id> <status> [commit] [detail]
#   queue.sh media <feedback-id> <out.mp4>          download the item's screen recording (has_media)
#
# Which app: selfdrive.env at the top of the repository (see selfdrive/lib.sh). The token comes
# from <APP>_RUNNER_TOKEN in the environment, or on the owner's own machine from
# ~/.config/<app>/runner.env.
set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
selfdrive_config

env_file_var="${SELFDRIVE_APP_UPPER}_RUNNER_ENV"
ENV_FILE="${!env_file_var:-$HOME/.config/$SELFDRIVE_APP/runner.env}"
if [ -f "$ENV_FILE" ]; then
  # The owner's own file, outside the repository, mode 600: SUPABASE_URL, SUPABASE_KEY, RUNNER_TOKEN.
  # shellcheck disable=SC1090
  . "$ENV_FILE"
else
  # In the cloud the environment may be shared with other projects, so each app reads only
  # names with its own prefix and never the generic SUPABASE_URL / RUNNER_TOKEN. The URL and
  # the publishable key are public (they ship in the app), so they default to selfdrive.env.
  url_var="${SELFDRIVE_APP_UPPER}_SUPABASE_URL"; key_var="${SELFDRIVE_APP_UPPER}_SUPABASE_KEY"
  token_var="${SELFDRIVE_APP_UPPER}_RUNNER_TOKEN"
  SUPABASE_URL="${!url_var:-$SELFDRIVE_SUPABASE_URL}"
  SUPABASE_KEY="${!key_var:-$SELFDRIVE_SUPABASE_KEY}"
  RUNNER_TOKEN="${!token_var:-}"
  [ -n "$RUNNER_TOKEN" ] || { echo "No $ENV_FILE and no $token_var in the environment (see selfdrive/PLAYBOOK.md, Setup)" >&2; exit 2; }
fi
: "${SUPABASE_URL:?Set SELFDRIVE_SUPABASE_URL in selfdrive.env}" "${SUPABASE_KEY:?Set SELFDRIVE_SUPABASE_KEY in selfdrive.env}" "${RUNNER_TOKEN:?}"

# json <token-field> [key value]...  A JSON object with the runner token under <token-field>.
# The token travels in the environment and the body on standard input, so neither shows up
# in the process list.
json() {
  SELFDRIVE_TOKEN="$RUNNER_TOKEN" python3 -c '
import json, os, sys
body = {sys.argv[1]: os.environ["SELFDRIVE_TOKEN"]}
body.update(zip(sys.argv[2::2], [None if v == "" else v for v in sys.argv[3::2]]))
print(json.dumps(body))' "$@"
}

rpc() { # rpc <function> [key value]...
  local fn=$1 out code
  shift
  out=$(json p_token "$@" | curl -sS -w '\n%{http_code}' -X POST "$SUPABASE_URL/rest/v1/rpc/$fn" \
    -H "apikey: $SUPABASE_KEY" -H 'Content-Type: application/json' --data-binary @-)
  code=${out##*$'\n'}
  out=${out%$'\n'*}
  if [ "$code" -ge 300 ]; then echo "queue: $fn failed ($code): $out" >&2; return 1; fi
  printf '%s\n' "$out"
}

case "${1:-}" in
  list) rpc runner_queue ;;
  count) out=$(rpc runner_queue) && python3 -c 'import json,sys; print(len(json.loads(sys.argv[1])))' "$out" ;;
  status) rpc runner_update_feedback p_id "${2:?id}" p_status "${3:?status}" p_resolution "${4:-}" >/dev/null ;;
  task) rpc runner_add_task p_feedback "${2:?id}" p_title "${3:?title}" p_status "${4:-todo}" | tr -d '"' ;;
  task-status) rpc runner_update_task p_id "${2:?id}" p_status "${3:?status}" p_commit "${4:-}" p_detail "${5:-}" >/dev/null ;;
  media)
    link=$(json token id "${2:?id}" | curl -sS -X POST "$SUPABASE_URL/functions/v1/feedback-media" \
      -H "apikey: $SUPABASE_KEY" -H 'Content-Type: application/json' --data-binary @-)
    url=$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d.get("url") or ""); sys.exit(0 if d.get("url") else print("queue: media: " + d.get("message", sys.argv[1]), file=sys.stderr) or 1)' "$link")
    curl -sS --fail -o "${3:?out file}" "$url" ;;
  *) sed -n '2,11p' "$0" >&2; exit 2 ;;
esac
