#!/bin/bash
# Mark the items an agent handled as Done once their build has shipped. For the Actions-hosted
# runner (templates/workflows/runner.yml), where the agent's job ends before the ship starts,
# so it cannot watch the `shipped` tag itself.
#
#   finalize.sh <handled-json> <build-number or ""> [commit]
#
# <handled-json> is what the agent wrote to $SELFDRIVE_HANDLED: a JSON array of
#   {"id": "<feedback id>", "summary": "<what changed, one sentence>", "task_ids": ["<task id>"]}
# Anything that is not an id or text is skipped. With no build number (a backend-only ship),
# the note is the summary alone.
set -euo pipefail
HANDLED="${1:?handled json}"
BUILD="${2-}"
COMMIT="${3-}"
Q="$(dirname "$0")/queue.sh"
case "$BUILD" in *[!0-9]*) echo "finalize: not a build number: $BUILD" >&2; exit 2 ;; esac

# One line per call: kind, id, then the rest of the line (a commit, or the note).
PLAN=$(HANDLED="$HANDLED" BUILD="$BUILD" COMMIT="$COMMIT" python3 -c '
import json, os, re, sys
UUID = re.compile(r"^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")
try:
    rows = json.loads(os.environ["HANDLED"] or "[]")
except ValueError:
    sys.exit("finalize: the handled list is not JSON")
if not isinstance(rows, list):
    sys.exit("finalize: the handled list is not a JSON array")
build, commit = os.environ["BUILD"], os.environ["COMMIT"][:40]
for row in rows:
    if not isinstance(row, dict) or not UUID.match(str(row.get("id", ""))):
        continue
    for task in row.get("task_ids") or []:
        if UUID.match(str(task)):
            print("task", task, commit, sep="\t")
    summary = " ".join(str(row.get("summary") or "Shipped").split())[:1900].rstrip(".")
    print("item", row["id"], summary + (f". Build {build}" if build else "."), sep="\t")
')

FAILED=0
while IFS=$'\t' read -r kind id rest; do
  case "$kind" in
    task) "$Q" task-status "$id" "done" "$rest" || true ;;
    item) "$Q" status "$id" "done" "$rest" || FAILED=1 ;;
  esac
done <<< "$PLAN"
exit $FAILED
