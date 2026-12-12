#!/bin/bash
# Data retention guard for unattended shipping: refuse to ship a migration that removes
# data. Compares migrations against a base commit and fails if a new or changed one
# drops or empties anything, or drops a policy on a table that holds people's data
# (the feedback tables, storage, and SELFDRIVE_PROTECTED_TABLES from selfdrive.env).
# A human can still ship such a migration from their own machine.
#
#   migration-guard.sh <base-commit>
set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
selfdrive_config
cd "$SELFDRIVE_ROOT"
BASE="${1:?base commit}"

TABLES="feedback feedback_tasks app_owners runner_tokens storage.objects $SELFDRIVE_PROTECTED_TABLES"
ALT=""
for t in $TABLES; do
  case "$t" in *[!a-z0-9_.]*) echo "migration-guard: not a table name in SELFDRIVE_PROTECTED_TABLES: $t" >&2; exit 2 ;; esac
  ALT="$ALT${ALT:+|}${t//./\\.}"
done

BAD=0
while IFS= read -r f; do
  [ -f "$f" ] || { echo "Migration removed: $f" >&2; BAD=1; continue; }
  # Comments don't count.
  if sed -e 's/--.*$//' "$f" | grep -inE "\b(drop[[:space:]]+(table|column|schema|database)|truncate|delete[[:space:]]+from|drop[[:space:]]+policy.*($ALT))\b|alter[[:space:]]+table.*[[:space:]]drop[[:space:]]" >&2; then
    echo "^ $f removes data or a column; not shipping it unattended." >&2; BAD=1
  fi
done < <(git diff --name-only "$BASE" HEAD -- "$SELFDRIVE_MIGRATIONS")
exit $BAD
