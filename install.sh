#!/bin/bash
# Put selfdrive's pieces where an app's tools look for them. Run from the app's repository
# after adding or updating the selfdrive/ folder. Safe to run again: it never overwrites a file
# the app owns, and it copies each migration only once.
#
#   selfdrive/install.sh [--app <name>] [--adopt] [--actions-runner]
#
#   --app <name>   the short lowercase name to write into a new selfdrive.env
#   --adopt        the app already has these migrations under its own names (it had selfdrive
#                  before this repository existed): record them as installed, copy none
#   --actions-runner  also add the GitHub Actions runner (runner.yml and SCHEDULE_PROMPT.txt)
#
# What it does:
#   selfdrive.env, SELFDRIVE.md           created from templates if missing (yours to edit)
#   supabase/migrations/…_selfdrive_*.sql  new migrations, copied once with a fresh timestamp
#   supabase/functions/<each of selfdrive's>/  kept the same as selfdrive's copy
#   supabase/tests/selfdrive_runner_test.sql  kept the same as selfdrive's copy
#   .github/workflows/ship.yml, crashes.yml   created from templates if missing (yours to edit)
#   selfdrive.lock                        which migrations are installed
main() {
  set -euo pipefail
  local src root app="" adopt=0 runner=0
  src=$(cd "$(dirname "$0")" && pwd)
  root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "install: run this inside the app's git repository" >&2; exit 2; }
  [ "$root" != "$src" ] || { echo "install: this is the selfdrive repository itself; run it from an app that has it in selfdrive/" >&2; exit 2; }
  while [ $# -gt 0 ]; do
    case "$1" in
      --app) app=${2:?name}; shift 2 ;;
      --adopt) adopt=1; shift ;;
      --actions-runner) runner=1; shift ;;
      *) sed -n '2,19p' "$0" >&2; exit 2 ;;
    esac
  done
  cd "$root"

  local made=()
  if [ ! -f selfdrive.env ]; then
    [ -n "$app" ] || app=$(basename "$root" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_\n' '_')
    sed "s/^SELFDRIVE_APP=.*/SELFDRIVE_APP=$app/" "$src/templates/selfdrive.env" > selfdrive.env
    made+=("selfdrive.env (fill in the Supabase URL, key and your tables)")
  fi
  if [ ! -f SELFDRIVE.md ]; then
    cp "$src/templates/SELFDRIVE.md" SELFDRIVE.md
    made+=("SELFDRIVE.md (this app's commands, platforms and private data)")
  fi

  mkdir -p supabase/migrations supabase/functions supabase/tests
  touch selfdrive.lock
  local stamp n=0 f name
  stamp=$(date -u +%Y%m%d%H%M)
  for f in "$src"/supabase/migrations/[0-9]*.sql; do
    name=$(basename "$f" .sql)
    grep -qxF "$name" selfdrive.lock && continue
    if [ "$adopt" = 1 ]; then
      echo "$name" >> selfdrive.lock
      continue
    fi
    cp "$f" "supabase/migrations/${stamp}$(printf '%02d' "$n")_selfdrive_${name#*_}.sql"
    made+=("supabase/migrations/${stamp}$(printf '%02d' "$n")_selfdrive_${name#*_}.sql")
    echo "$name" >> selfdrive.lock
    n=$((n + 1))
  done

  for f in "$src"/supabase/functions/*/; do
    name=$(basename "$f")
    rm -rf "supabase/functions/$name"
    cp -R "$f" "supabase/functions/$name"
  done
  cp "$src/supabase/tests/selfdrive_runner_test.sql" supabase/tests/selfdrive_runner_test.sql

  mkdir -p .github/workflows
  for f in ship.yml crashes.yml; do
    if [ ! -f ".github/workflows/$f" ]; then
      cp "$src/templates/workflows/$f" ".github/workflows/$f"
      made+=(".github/workflows/$f (finish the parts marked APP)")
    fi
  done

  if [ "$runner" = 1 ]; then
    if [ ! -f .github/workflows/runner.yml ]; then
      cp "$src/templates/workflows/runner.yml" .github/workflows/runner.yml
      made+=(".github/workflows/runner.yml (finish the part marked APP)")
    fi
    if [ ! -f SCHEDULE_PROMPT.txt ]; then
      cp "$src/templates/SCHEDULE_PROMPT.txt" SCHEDULE_PROMPT.txt
      made+=("SCHEDULE_PROMPT.txt (the prompt your agent is started with)")
    fi
  fi

  echo "selfdrive $(cat "$src/VERSION") installed in $root"
  if [ ${#made[@]} -gt 0 ]; then
    echo "New files:"
    printf '  %s\n' "${made[@]}"
  fi
  echo "Next: selfdrive/README.md, \"Adding it to your app\"."
}
main "$@"
exit
