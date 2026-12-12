#!/bin/bash
# Shared by the self-drive scripts: finds the app's repository and reads its selfdrive.env.
# Sourced, not run. The config file is read as KEY=value lines and never executed, and only
# the keys listed below are taken from it.
#
#   SELFDRIVE_APP                short lowercase name, e.g. myapp. Names the token variable
#                                (MYAPP_RUNNER_TOKEN) and the owner's local env file.
#   SELFDRIVE_SUPABASE_URL       https://<ref>.supabase.co
#   SELFDRIVE_SUPABASE_KEY       the project's publishable key (public; it ships in the app)
#   SELFDRIVE_PROTECTED_TABLES   the app's own tables that hold people's data, space separated
#   SELFDRIVE_MIGRATIONS         migrations folder, default supabase/migrations

selfdrive_root() {
  if [ -n "${SELFDRIVE_ROOT:-}" ]; then printf '%s\n' "$SELFDRIVE_ROOT"; return; fi
  git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel 2>/dev/null \
    || (cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
}

# shellcheck disable=SC2034  # the variables are for the scripts that source this file
selfdrive_config() {
  SELFDRIVE_ROOT=$(selfdrive_root)
  local file="${SELFDRIVE_CONFIG:-$SELFDRIVE_ROOT/selfdrive.env}" line key value
  SELFDRIVE_APP="" SELFDRIVE_SUPABASE_URL="" SELFDRIVE_SUPABASE_KEY="" SELFDRIVE_PROTECTED_TABLES=""
  SELFDRIVE_MIGRATIONS="supabase/migrations"
  [ -f "$file" ] || { echo "selfdrive: no $file (run selfdrive/install.sh, then fill it in)" >&2; return 2; }
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    key=${line%%=*}; value=${line#*=}
    [ "$key" != "$line" ] || continue
    value=${value%$'\r'}
    case "$value" in \"*\") value=${value#\"}; value=${value%\"} ;; \'*\') value=${value#\'}; value=${value%\'} ;; esac
    case "$key" in
      SELFDRIVE_APP) SELFDRIVE_APP=$value ;;
      SELFDRIVE_SUPABASE_URL) SELFDRIVE_SUPABASE_URL=$value ;;
      SELFDRIVE_SUPABASE_KEY) SELFDRIVE_SUPABASE_KEY=$value ;;
      SELFDRIVE_PROTECTED_TABLES) SELFDRIVE_PROTECTED_TABLES=$value ;;
      SELFDRIVE_MIGRATIONS) SELFDRIVE_MIGRATIONS=$value ;;
    esac
  done < "$file"
  case "$SELFDRIVE_APP" in
    ''|*[!a-z0-9_]*) echo "selfdrive: SELFDRIVE_APP in $file must be a short name in a-z, 0-9 and _" >&2; return 2 ;;
  esac
  SELFDRIVE_APP_UPPER=$(printf '%s' "$SELFDRIVE_APP" | tr '[:lower:]' '[:upper:]')
}
