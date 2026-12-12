#!/bin/bash
# Bring an app's selfdrive/ folder up to the shared repository's newest version, then install
# anything new (selfdrive/install.sh). Run from the app's repository with a clean working tree,
# by the owner or in a session the owner started for this: the feedback runner never runs it.
#
#   selfdrive/update.sh [ref]        ref: a branch or tag of the shared repository, default main
#
# The folder is a git subtree: its files are committed in the app's repository, so the app's
# CI and the runner need no access to the shared repository. Only this script does.
# First time, in an app that has no selfdrive/ folder yet:
#
#   git subtree add --prefix selfdrive https://github.com/josephcohen/selfdrive.git main --squash
#   selfdrive/install.sh --app <name>
main() {
  set -euo pipefail
  local ref="${1:-main}" url="${SELFDRIVE_REMOTE:-https://github.com/josephcohen/selfdrive.git}" root
  root=$(git rev-parse --show-toplevel)
  cd "$root"
  [ -d selfdrive ] || { echo "update: no selfdrive/ folder here; see the top of this script" >&2; exit 2; }
  git diff --quiet && git diff --cached --quiet || { echo "update: commit or stash your changes first" >&2; exit 2; }
  local before
  before=$(cat selfdrive/VERSION 2>/dev/null || echo "?")
  git subtree pull --prefix selfdrive "$url" "$ref" --squash -m "Update self-drive from $ref"
  bash selfdrive/install.sh
  echo "self-drive: $before -> $(cat selfdrive/VERSION). Review, run your tests, then commit what install added."
}
main "$@"
exit
