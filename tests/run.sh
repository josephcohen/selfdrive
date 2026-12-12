#!/bin/bash
# Tests for the scripts: queue.sh against a fake queue, the migration guard, install.sh and
# renumber.sh in throwaway repositories. Needs bash, curl, python3, git and perl. No network.
#
#   tests/run.sh
set -uo pipefail
SRC=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
SERVER=""
EXAMPLE=""
trap '[ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null; [ -n "$EXAMPLE" ] && pkill -P "$EXAMPLE" 2>/dev/null; [ -n "$EXAMPLE" ] && kill "$EXAMPLE" 2>/dev/null; rm -rf "$TMP"' EXIT
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [ -z "${2:-}" ] || echo "     $2"; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got: $2 | wanted: $3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "no \"$3\" in: $2" ;; esac; }

# A throwaway app repository with selfdrive/ copied in.
new_app() { # new_app <dir>
  mkdir -p "$1/selfdrive" && cd "$1" && git init -q -b main . \
    && git config user.email t@example.test && git config user.name test \
    && (cd "$SRC" && git ls-files -co --exclude-standard | tar cf - -T -) | tar xf - -C selfdrive
}

# ---------- lib.sh / queue.sh ----------
python3 "$SRC/tests/fake_queue.py" "$TMP/port" "$TMP/log" &
SERVER=$!
for _ in $(seq 50); do [ -s "$TMP/port" ] && break; sleep 0.1; done
PORT=$(cat "$TMP/port")
TOKEN=$(printf 'ab%.0s' $(seq 32))

new_app "$TMP/app"
cat > selfdrive.env <<EOF
# a comment
SELFDRIVE_APP=demo_app
SELFDRIVE_SUPABASE_URL="http://127.0.0.1:$PORT"
SELFDRIVE_SUPABASE_KEY=sb_publishable_test
SELFDRIVE_PROTECTED_TABLES=workouts photos
NOT_OURS=\$(touch $TMP/executed)
EOF
export HOME="$TMP/home"; mkdir -p "$HOME"
Q=selfdrive/queue.sh

out=$(bash $Q count 2>&1); is "queue: no token is refused" "$?" 2
has "queue: and says which variable is missing" "$out" "DEMO_APP_RUNNER_TOKEN"
[ ! -e "$TMP/executed" ] && ok "config: selfdrive.env is read, not executed" || no "config: selfdrive.env was executed"
out=$(RUNNER_TOKEN=$TOKEN SUPABASE_URL=http://127.0.0.1:1 bash $Q count 2>&1); is "queue: generic RUNNER_TOKEN is ignored" "$?" 2

export DEMO_APP_RUNNER_TOKEN=$TOKEN
is "queue: count" "$(bash $Q count)" 2
has "queue: list returns the items" "$(bash $Q list)" "Show pace per mile"
bash $Q status 11111111-1111-4111-8111-111111111111 needs_input 'Per mile or "per km"?'; is "queue: status" "$?" 0
is "queue: status sends the note intact" "$(tail -1 "$TMP/log" | python3 -c 'import json,sys; print(json.load(sys.stdin)["body"]["p_resolution"])')" 'Per mile or "per km"?'
bash $Q status 11111111-1111-4111-8111-111111111111 in_progress
is "queue: no note is sent as null" "$(tail -1 "$TMP/log" | python3 -c 'import json,sys; print(json.load(sys.stdin)["body"]["p_resolution"])')" None
out=$(bash $Q status 11111111-1111-4111-8111-111111111111 finished 2>&1); is "queue: a refused status fails" "$?" 1
has "queue: and shows the server's reason" "$out" "unknown feedback status"
is "queue: task prints the new id" "$(bash $Q task 11111111-1111-4111-8111-111111111111 'Add a pace column' doing)" 33333333-3333-4333-8333-333333333333
bash $Q task-status 33333333-3333-4333-8333-333333333333 "done" abc1234; is "queue: task-status" "$?" 0
is "queue: task-status sends the commit" "$(tail -1 "$TMP/log" | python3 -c 'import json,sys; print(json.load(sys.stdin)["body"]["p_commit"])')" abc1234
bash $Q media 11111111-1111-4111-8111-111111111111 "$TMP/out.mp4"; is "queue: media downloads" "$?" 0
is "queue: media wrote the file" "$(cat "$TMP/out.mp4" 2>/dev/null)" "not really a video"
out=$(bash $Q media 22222222-2222-4222-8222-222222222222 "$TMP/none.mp4" 2>&1); is "queue: media without a recording fails" "$?" 1
has "queue: and says why" "$out" "no recording"
out=$(DEMO_APP_RUNNER_TOKEN=$(printf 'cd%.0s' $(seq 32)) bash $Q count 2>&1); is "queue: a wrong token fails" "$?" 1
out=$(bash $Q 2>&1); is "queue: no verb prints usage" "$?" 2
has "queue: usage lists the verbs" "$out" "queue.sh media"

mkdir -p "$HOME/.config/demo_app"
printf 'SUPABASE_URL=http://127.0.0.1:%s\nSUPABASE_KEY=sb_publishable_test\nRUNNER_TOKEN=%s\n' "$PORT" "$TOKEN" > "$HOME/.config/demo_app/runner.env"
is "queue: the owner's runner.env works without the environment" "$(env -u DEMO_APP_RUNNER_TOKEN bash $Q count)" 2
rm -rf "$HOME/.config"

sed -i.bak 's/^SELFDRIVE_APP=.*/SELFDRIVE_APP=Bad Name/' selfdrive.env
out=$(bash $Q count 2>&1); is "config: a bad app name is refused" "$?" 2
mv selfdrive.env.bak selfdrive.env
out=$(SELFDRIVE_CONFIG=$TMP/nowhere.env bash $Q count 2>&1); is "config: a missing file is refused" "$?" 2

# ---------- finalize.sh ----------
: > "$TMP/log"
HANDLED='[{"id":"11111111-1111-4111-8111-111111111111","summary":"Pace shows per mile.","task_ids":["33333333-3333-4333-8333-333333333333","not-an-id"]},{"id":"x; rm -rf /","summary":"bad"},"junk"]'
bash selfdrive/finalize.sh "$HANDLED" 42 abc1234; is "finalize: runs" "$?" 0
is "finalize: one task and one item, the rest skipped" "$(wc -l < "$TMP/log" | tr -d ' ')" 2
is "finalize: the note ends with the build" "$(tail -1 "$TMP/log" | python3 -c 'import json,sys; b=json.load(sys.stdin)["body"]; print(b["p_status"], b["p_resolution"])')" "done Pace shows per mile. Build 42"
is "finalize: the task gets the commit" "$(head -1 "$TMP/log" | python3 -c 'import json,sys; b=json.load(sys.stdin)["body"]; print(b["p_status"], b["p_commit"])')" "done abc1234"
bash selfdrive/finalize.sh '[{"id":"11111111-1111-4111-8111-111111111111","summary":"Backend only"}]' ""
is "finalize: no build number, no Build in the note" "$(tail -1 "$TMP/log" | python3 -c 'import json,sys; print(json.load(sys.stdin)["body"]["p_resolution"])')" "Backend only."
bash selfdrive/finalize.sh 'not json' 42 >/dev/null 2>&1; is "finalize: a list that is not JSON fails" "$?" 1
bash selfdrive/finalize.sh '[]' '42; ls' >/dev/null 2>&1; is "finalize: a build that is not a number is refused" "$?" 2

# ---------- migration-guard.sh ----------
mkdir -p supabase/migrations
echo "create table public.workouts (id uuid primary key);" > supabase/migrations/1_first.sql
git add -A && git commit -qm base
BASE=$(git rev-parse HEAD)
G="bash selfdrive/migration-guard.sh $BASE"
guard() { # guard <name> <expected exit> <sql>
  printf '%s\n' "$3" > supabase/migrations/2_next.sql
  git add -A && git commit -qm "$1"
  $G >/dev/null 2>&1; is "guard: $1" "$?" "$2"
  git reset -q --hard "$BASE"
}
guard "an additive migration passes" 0 "alter table public.workouts add column pace numeric;"
guard "drop table is refused" 1 "drop table public.workouts;"
guard "DROP COLUMN in capitals is refused" 1 "ALTER TABLE public.workouts DROP COLUMN pace;"
guard "truncate is refused" 1 "truncate public.workouts;"
guard "delete from is refused" 1 "delete from public.workouts where true;"
guard "dropping a policy on a protected table is refused" 1 "drop policy workouts_select on public.photos;"
guard "dropping a policy on the feedback table is refused" 1 "drop policy feedback_select on public.feedback;"
guard "dropping a policy on storage is refused" 1 "drop policy feedback_media_select on storage.objects;"
guard "dropping a policy on an unlisted table passes" 0 "drop policy x on public.scratch;"
guard "a comment that mentions drop table passes" 0 "-- we never drop table here
alter table public.workouts add column note text;"
git rm -q supabase/migrations/1_first.sql && git commit -qm removed
$G >/dev/null 2>&1; is "guard: removing a migration is refused" "$?" 1
git reset -q --hard "$BASE"
sed -i.bak 's/^SELFDRIVE_PROTECTED_TABLES=.*/SELFDRIVE_PROTECTED_TABLES=workouts;rm/' selfdrive.env
$G >/dev/null 2>&1; is "guard: a table name that is not a name is refused" "$?" 2
mv selfdrive.env.bak selfdrive.env

# ---------- install.sh ----------
new_app "$TMP/fresh"
out=$(bash selfdrive/install.sh --app fresh 2>&1); is "install: runs in a new app" "$?" 0
has "install: reports the version" "$out" "selfdrive $(cat "$SRC/VERSION")"
is "install: writes the app name" "$(grep '^SELFDRIVE_APP=' selfdrive.env)" "SELFDRIVE_APP=fresh"
is "install: copies each migration once" "$(find supabase/migrations -name '*_selfdrive_*' | wc -l | tr -d ' ')" "$(ls "$SRC"/supabase/migrations/[0-9]*.sql | wc -l | tr -d ' ')"
is "install: migrations keep their order" "$(ls supabase/migrations | sed 's/^[0-9]*_selfdrive_//' | tr '\n' ' ')" "$(ls "$SRC"/supabase/migrations | sed 's/^[0-9]*_//' | tr '\n' ' ')"
[ -f supabase/functions/feedback-media/handler.ts ] && [ -f supabase/tests/selfdrive_runner_test.sql ] \
  && [ -f .github/workflows/ship.yml ] && [ -f SELFDRIVE.md ] && ok "install: function, tests, workflow and SELFDRIVE.md are there" || no "install: files missing"
echo "# mine" >> SELFDRIVE.md; echo "# mine" >> .github/workflows/ship.yml; echo "SELFDRIVE_PROTECTED_TABLES=mine" >> selfdrive.env
echo "// stale" >> supabase/functions/feedback-media/handler.ts
bash selfdrive/install.sh >/dev/null 2>&1; is "install: runs again" "$?" 0
is "install: a second run copies no migration" "$(ls supabase/migrations | wc -l | tr -d ' ')" "$(ls "$SRC"/supabase/migrations/[0-9]*.sql | wc -l | tr -d ' ')"
is "install: and keeps the app's own files" "$(tail -1 SELFDRIVE.md)$(tail -1 .github/workflows/ship.yml)$(tail -1 selfdrive.env)" "# mine# mineSELFDRIVE_PROTECTED_TABLES=mine"
cmp -s supabase/functions/feedback-media/handler.ts selfdrive/supabase/functions/feedback-media/handler.ts \
  && ok "install: and brings the function back in line" || no "install: the function still differs"

[ -f supabase/functions/selfdrive-dispatch/handler.ts ] && ok "install: every function is copied" || no "install: selfdrive-dispatch is missing"
[ ! -f .github/workflows/runner.yml ] && ok "install: the Actions runner is not added unasked" || no "install: runner.yml was added unasked"
bash selfdrive/install.sh --actions-runner >/dev/null 2>&1
[ -f .github/workflows/runner.yml ] && [ -f SCHEDULE_PROMPT.txt ] && ok "install --actions-runner: adds runner.yml and the prompt" || no "install --actions-runner: files missing"

new_app "$TMP/old"
bash selfdrive/install.sh --adopt >/dev/null 2>&1
is "install --adopt: copies no migration" "$(ls supabase/migrations | wc -l | tr -d ' ')" 0
is "install --adopt: records them" "$(wc -l < selfdrive.lock | tr -d ' ')" "$(ls "$SRC"/supabase/migrations/[0-9]*.sql | wc -l | tr -d ' ')"
(cd "$SRC" && bash install.sh >/dev/null 2>&1); is "install: refuses to run on selfdrive itself" "$?" 2

# ---------- update.sh ----------
SUBTREE=$(git subtree 2>&1 || true)
if case "$SUBTREE" in *'git subtree add'*) true ;; *) false ;; esac; then
  mkdir "$TMP/shared" && (cd "$SRC" && git ls-files -co --exclude-standard | tar cf - -T -) | tar xf - -C "$TMP/shared"
  (cd "$TMP/shared" && git init -q -b main . && git config user.email t@example.test && git config user.name test && git add -A && git commit -qm v1)
  mkdir "$TMP/sub" && cd "$TMP/sub" && git init -q -b main . && git config user.email t@example.test && git config user.name test
  git commit -q --allow-empty -m start
  git subtree add -q --prefix selfdrive "$TMP/shared" main --squash >/dev/null 2>&1; is "update: subtree add" "$?" 0
  bash selfdrive/install.sh --app sub >/dev/null 2>&1 && git add -A && git commit -qm "install selfdrive"
  (cd "$TMP/shared" && echo 9.9.9 > VERSION && printf -- '-- later\nalter table public.feedback add column later text;\n' > supabase/migrations/0003_later.sql && git add -A && git commit -qm v2)
  out=$(SELFDRIVE_REMOTE="$TMP/shared" bash selfdrive/update.sh 2>&1); is "update: pulls the new version" "$?" 0
  has "update: reports the versions" "$out" "-> 9.9.9"
  is "update: installs the new migration" "$(find supabase/migrations -name '*_selfdrive_later.sql' | wc -l | tr -d ' ')" 1
  echo dirty >> SELFDRIVE.md
  out=$(SELFDRIVE_REMOTE="$TMP/shared" bash selfdrive/update.sh 2>&1); is "update: refuses a dirty tree" "$?" 2
else
  echo "skip update.sh (git subtree is not installed)"
fi

# ---------- example/ ----------
cd "$TMP/app" || exit 1
EX="$TMP/app/selfdrive/example"
EPORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
bash "$EX/run.sh" "$EPORT" >/dev/null 2>&1 &
EXAMPLE=$!
for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$EPORT/" && break; sleep 0.1; done
send() { # send <session> <json>; prints the HTTP status
  curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$EPORT/rest/v1/feedback" -H 'apikey: sb_publishable_example' \
    -H 'Content-Type: application/json' -H "Authorization: Bearer $1" --data "$2"
}
seen() { # seen <session> <python expression over rows>
  curl -s "http://127.0.0.1:$EPORT/rest/v1/feedback" -H 'apikey: sb_publishable_example' -H "Authorization: Bearer $1" \
    | python3 -c "import json,sys; rows=json.load(sys.stdin); print($2)"
}
is "example: the owner sends feedback" "$(send owner-session '{"text":"Make it dark"}')" 201
is "example: someone else sends feedback" "$(send guest-session '{"text":"Bigger text please"}')" 201
is "example: nobody sends feedback already planned" "$(send guest-session '{"text":"x","status":"planned"}')" 403
is "example: no session, no feedback" "$(send nobody '{"text":"x"}')" 401
is "example: someone else sees only their own" "$(seen guest-session 'len(rows)')" 1
out=$(EXAMPLE_PAUSE=0 bash "$EX/agent.sh" 2>&1); is "example: the agent wakes" "$?" 0
has "example: and ships the owner's item" "$out" "build 2"
is "example: the app changed" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["theme"])' "$EX/.state/app.json")" dark
is "example: done carries the build" "$(seen owner-session '[r["resolution"] for r in rows if r["status"]=="done"]')" "['The app now uses a dark theme. Build 2']"
is "example: the other item waited for an owner" "$(seen guest-session 'rows[0]["status"]')" new
is "example: an empty queue ends the wake" "$(EXAMPLE_PAUSE=0 bash "$EX/agent.sh")" "Queue empty."
kill "$EXAMPLE" 2>/dev/null

# ---------- ci/renumber.sh ----------
mkdir -p "$TMP/ren/apple/App/Resources"
cd "$TMP/ren" || exit 1
printf 'settings:\n  CURRENT_PROJECT_VERSION: "41"\n' > apple/project.yml
printf '[\n  { "build": 42, "date": "2026-12-12", "changes": ["x"] },\n  { "build": 41, "date": "2026-12-11", "changes": ["y"] }\n]\n' > apple/App/Resources/Changelog.json
out=$(sh "$SRC/ci/renumber.sh" 42 "$TMP/ren/apple"); has "renumber: the next number changes nothing" "$out" "already next"
sh "$SRC/ci/renumber.sh" 45 "$TMP/ren/apple" >/dev/null; is "renumber: a later number" "$?" 0
has "renumber: moves the newest entry" "$(cat apple/App/Resources/Changelog.json)" '"build": 45,'
has "renumber: and sets project.yml to one before" "$(cat apple/project.yml)" '"44"'
sh "$SRC/ci/renumber.sh" 40 "$TMP/ren/apple" >/dev/null 2>&1; is "renumber: an earlier number is refused" "$?" 1

# ---------- Python and shell syntax ----------
for f in "$SRC"/ci/*.py "$SRC"/tests/*.py; do python3 -m py_compile "$f" 2>/dev/null && ok "syntax: ${f#"$SRC"/}" || no "syntax: ${f#"$SRC"/}"; done
for f in "$SRC"/*.sh "$SRC"/tests/run.sh; do bash -n "$f" && ok "syntax: ${f#"$SRC"/}" || no "syntax: ${f#"$SRC"/}"; done
find "$SRC" -name __pycache__ -prune -exec rm -rf {} + 2>/dev/null

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
