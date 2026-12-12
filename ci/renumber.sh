#!/bin/sh
# For apps built with xcodegen (CURRENT_PROJECT_VERSION in project.yml) on Xcode Cloud.
# Give the build about to ship the number N. The newest Changelog entry is written for the build
# after CURRENT_PROJECT_VERSION in apple/project.yml (ChangelogTests). Xcode Cloud numbers its
# own builds and stamps that number on the archive, and a failed run still uses one up, so the
# number can be higher: the entry is renumbered to N and project.yml set to N - 1, which keeps
# "project.yml plus one" true for the tests. Does nothing when N is already the next number.
#
#   selfdrive/ci/renumber.sh <N> [apple folder, default: apple at the top of the repository]
#   CHANGELOG_JSON=<path> overrides <apple folder>/App/Resources/Changelog.json
set -eu
N=$1
APPLE=${2:-$(cd "$(dirname "$0")/../../apple" && pwd)}
LOG=${CHANGELOG_JSON:-$APPLE/App/Resources/Changelog.json}
case "$N" in ''|*[!0-9]*) echo "renumber: not a build number: $N" >&2; exit 1;; esac
P=$(perl -ne 'print $1 if /CURRENT_PROJECT_VERSION: "([0-9]+)"/' "$APPLE/project.yml" | head -c 12)
NEXT=$((P + 1))
[ "$N" -eq "$NEXT" ] && { echo "renumber: build $N is already next"; exit 0; }
[ "$N" -gt "$NEXT" ] || { echo "renumber: build $N is not after $NEXT; set Xcode Cloud's next build number" >&2; exit 1; }
# The first "build": NEXT only (the newest entry), keeping the file's own formatting.
perl -0pi -e "s/\"build\": $NEXT,/\"build\": $N,/" "$LOG"
grep -q "\"build\": $N," "$LOG" \
  || { echo "renumber: Changelog.json has no entry for build $NEXT to renumber" >&2; exit 1; }
perl -pi -e "s/CURRENT_PROJECT_VERSION: \"$P\"/CURRENT_PROJECT_VERSION: \"$((N - 1))\"/" "$APPLE/project.yml"
echo "renumber: build $NEXT is build $N"
