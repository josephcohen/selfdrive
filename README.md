# self-drive

An app that improves from its owner's feedback. The owner taps a feedback button in the app,
says or types what they want, and a few hours later a new build with that change is on their
devices. A scheduled coding agent works the queue; a CI workflow tests and ships.

This repository is the shared part: the queue, the agent's playbook, the guards, and the
Swift core. Each app keeps a copy in its `selfdrive/` folder and pulls updates from here.
`docs/HOW-IT-WORKS.md` explains the design.

## What is in here

| Path | What it is | How an app uses it |
| --- | --- | --- |
| `PLAYBOOK.md` | The agent's procedure and rules | Read in place by the scheduled agent |
| `queue.sh`, `lib.sh` | The agent's only interface to the queue (six verbs over `curl`) | Run in place |
| `migration-guard.sh` | Refuses a migration that removes data | Run in place by the Ship workflow |
| `ci/` | App Store Connect helpers: TestFlight notes, crash reports, signing status, Xcode Cloud, build renumbering | Run in place by workflows |
| `supabase/migrations/` | The queue schema: feedback, tasks, owners, runner token, recordings | Copied once into the app's migrations by `install.sh` |
| `supabase/functions/feedback-media/` | Hands the runner a ten-minute link to a recording | Kept in sync by `install.sh` |
| `supabase/tests/` | pgTAP tests of the access rules | Kept in sync by `install.sh` |
| `apple/SelfDriveCore/` | Swift package: feedback models, Changelog sorting, bundled changelog rules. Foundation only | Local package dependency |
| `apple/reference/` | SwiftUI feedback, recorder and Changelog screens from the first app | Copied and adapted by hand; not compiled here |
| `templates/` | Starting points for the files an app owns | Copied once by `install.sh` or by hand |
| `install.sh`, `update.sh` | Install into an app; pull a newer version | Run by the owner |

What an app owns and this repository never overwrites: `selfdrive.env`, `SELFDRIVE.md`,
`.github/workflows/ship.yml`, its feedback and Changelog screens, its changelog file, its
owner and runner-token migrations.

## Adding it to an app

In the app's repository:

```bash
git subtree add --prefix selfdrive https://github.com/josephcohen/selfdrive.git main --squash
selfdrive/install.sh --app myapp
```

Then:

1. **Settings.** Fill in `selfdrive.env` (Supabase URL, publishable key, your tables that hold
   people's data) and `SELFDRIVE.md` (platforms, test commands, changelog file, private data).
2. **Owner.** Copy `selfdrive/templates/owner.sql` into your migrations with your user id.
3. **Token.** On your own machine: `openssl rand -hex 32`, then
   `printf %s "<token>" | shasum -a 256`. Put the hash in a copy of
   `selfdrive/templates/runner_token.sql`. Put the token in the agent's cloud environment as
   `MYAPP_RUNNER_TOKEN`. Never paste it into a conversation or commit it.
4. **Capture.** Add a feedback box that inserts a row into `feedback`. Text alone is enough to
   start. `apple/reference/` has the full SwiftUI version with screen recording.
5. **Changelog screen.** Add `selfdrive/apple/SelfDriveCore` as a local package. Show
   `ChangelogSections` (needs your answer, upcoming, done) with a box to answer questions.
   Bundle a `Changelog.json` and a test that requires an entry for the next build
   (`apple/reference/ChangelogTests.swift`).
6. **Pipeline.** Finish the parts marked `APP` in `.github/workflows/ship.yml`. Set the
   repository variables `SUPABASE_REF` and `SHIP_ENABLED` (leave it unset to start) and the
   secrets the file lists.
7. **Schedule.** Create a recurring agent session on the repository with the prompt
   "Work the feedback queue by selfdrive/PLAYBOOK.md." Use a fresh session per run.
8. **Dry run.** Leave shipping off, send yourself feedback, and read what the agent does. Turn
   `SHIP_ENABLED` on when the tests it writes are ones you would have written.

An app that already has these tables under its own migration names runs
`selfdrive/install.sh --adopt` instead, which records the migrations as installed and copies none.

## Updating an app

```bash
selfdrive/update.sh          # or: selfdrive/update.sh v0.2.0
```

It pulls this repository's newest version into `selfdrive/`, copies any new migration into the
app's migrations, and refreshes the recording function and the tests. Review, run the app's
tests, commit. `CHANGELOG.md` says what changed and whether an app has anything to do.

The owner runs updates. The feedback runner never does: the playbook puts `selfdrive/` off
limits to anything a feedback item asks for.

## Why a subtree and not a submodule

The files are committed in each app's repository, so the scheduled agent and the app's CI work
with no access to this repository, which is private. Only `update.sh` needs to reach it. With a
submodule, every cloud session and every workflow run would need a credential for a second
private repository, and a missing one would stop the queue.

## Changing self-drive

Change it here, not in an app's copy: the next update would overwrite an app-side edit.

- Schema changes are new numbered files in `supabase/migrations/`, additive only. Never edit
  one that an app has installed.
- `tests/run.sh` checks the scripts against a fake queue. CI (`.github/workflows/check.yml`)
  also runs the Swift, Deno and pgTAP tests.
- Raise `VERSION` and add a `CHANGELOG.md` entry.

## Requirements

`bash`, `curl`, `python3` and `git` for the scripts. Supabase for the backend as written; on
another backend, build the same five operations (list, set status, add task, update task, get
recording) behind one bearer token and point `queue.sh` at them. Swift 6 for `SelfDriveCore`.
