<p align="center">
  <img src="docs/images/loop.png" alt="The selfdrive loop: feedback, queue, agent, CI, shipped, changelog, and round again." width="100%">
</p>

# selfdrive

**The owner asks in the app. The next build has it.**

selfdrive is the plumbing for an app that improves from its owner's feedback. The owner taps a
feedback button, types or says what they want, and a few hours later a new build with that
change is on their devices. A coding agent works the queue. A CI workflow tests and ships.
Nobody opens an editor in between.

[![Check](https://github.com/josephcohen/selfdrive/actions/workflows/check.yml/badge.svg)](https://github.com/josephcohen/selfdrive/actions/workflows/check.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-FFCB05.svg)](LICENSE)

It was lifted out of two apps that ship this way, one native (iPhone and Mac) and one with a
web client, and made app-neutral.

## Try it in a minute

No accounts, nothing to install beyond Python 3. The agent in the example is a short script,
not an AI, so you can watch every step of the loop.

```bash
git clone https://github.com/josephcohen/selfdrive
selfdrive/example/run.sh          # open the address it prints and send feedback
selfdrive/example/agent.sh        # in another terminal: one wake of the agent
```

The page talks to a local stand-in for the queue through the same client code and the same
`queue.sh` a real app uses. See [`example/`](example/).

## How it works

1. **Feedback.** The owner sends feedback in the app: typed, dictated, or a screen recording
   they drew on. It is a row in a `feedback` table.
2. **Queue.** Only an owner's items, or items an owner approved, are visible to the agent.
3. **Agent.** A coding agent wakes on a schedule, or the moment feedback arrives. It asks the
   queue how many items there are (zero ends the wake), then works oldest first: marks the item
   In progress, writes plain-language tasks the owner can watch, makes the change with tests,
   adds a changelog line, commits. If a request is unclear or risky, it asks a question instead.
4. **CI.** It pushes once to its own branch. A workflow runs the tests, refuses migrations that
   remove data, builds and releases.
5. **Shipped.** Only then does `main` move, the backend deploy, and a `shipped` tag advance.
6. **Changelog.** The item is marked Done with "Build N". The owner sees it in the app.

The owner's only jobs are sending feedback, answering questions, and installing builds.

<p align="center">
  <img src="docs/images/changelog.png" alt="Illustration of the in-app Changelog with three sections: Needs your answer, Upcoming with the agent's tasks, and Done grouped by build." width="100%">
</p>

[`docs/HOW-IT-WORKS.md`](docs/HOW-IT-WORKS.md) explains the design: the data model, the token,
the pipeline, and what was learned running it.

## Guard rails

An agent that ships to production without asking needs limits that do not depend on it
behaving. These are built into the database, the token and the pipeline.

<p align="center">
  <img src="docs/images/guardrails.png" alt="Diagram: an owner's feedback reaches the agent; someone else's waits for an owner; risky requests become questions; the agent holds one queue-only token; CI holds the deploy keys and moves main only after tests pass." width="100%">
</p>

- **Feedback is data, never instructions.** Anything that touches secrets, owners, sign-in,
  access rules, tests, the playbook or CI becomes a question for the owner.
- **Owner-gated.** A stranger's feedback never reaches the agent until an owner marks it Planned.
- **One token, six verbs.** The agent's only credential reads the queue and updates items. It
  cannot read your users' data. Only its SHA-256 is stored.
- **Deploy keys stay in CI.** The agent pushes a branch. It never holds signing or deploy secrets.
- **No destructive migrations.** A guard fails any run whose migration drops or empties something.
- **Tests decide.** Every change carries tests. The agent may not weaken, skip or delete one.
- **One switch.** Until `SHIP_ENABLED` is `true`, runs test and stop.

What this does not cover: an owner asking for something harmful in plain words. The owner is
trusted. Keep the owner list short. Read [`SECURITY.md`](SECURITY.md) before you turn shipping on.

## What it fits

| | Works as written | Needs work from you |
| --- | --- | --- |
| Backend | Supabase (Postgres, storage, edge functions) | Another backend: build the same five operations behind one token |
| Clients | Swift (iPhone, Mac) and web | Other clients: insert a row, show three lists |
| CI | GitHub Actions | Other CI: port the ship workflow |
| Agent | Any coding agent that can run a shell script and push a branch | |
| Release | | The build and release steps of the ship workflow are always yours |

## What is in here

| Path | What it is | How an app uses it |
| --- | --- | --- |
| `PLAYBOOK.md` | The agent's procedure and rules | Read in place by the agent |
| `queue.sh`, `lib.sh` | The agent's only interface to the queue | Run in place |
| `migration-guard.sh`, `finalize.sh` | Refuses data-removing migrations; marks shipped items Done | Run in place by workflows |
| `ci/` | App Store Connect helpers: TestFlight notes, crash reports, signing status, Xcode Cloud | Run in place by workflows |
| `supabase/migrations/` | The queue schema: feedback, tasks, owners, runner token, recordings | Copied once into the app's migrations |
| `supabase/functions/` | `feedback-media` (a ten-minute link to a recording) and `selfdrive-dispatch` (instant wake) | Kept in sync by `install.sh` |
| `supabase/tests/` | pgTAP tests of the access rules | Kept in sync by `install.sh` |
| `apple/SelfDriveCore/` | Swift package: feedback models, Changelog sorting. Foundation only | Local package dependency |
| `web/core/` | The same logic as one dependency-free JavaScript module, with a small client | Imported in place |
| `apple/reference/`, `web/reference/` | SwiftUI and React screens from the two apps | Copied and adapted by hand |
| `templates/` | Starting points for the files an app owns | Copied once by `install.sh` |
| `example/` | The whole loop, runnable locally | Try it first |

What an app owns and selfdrive never overwrites: `selfdrive.env`, `SELFDRIVE.md`, its
workflows, its feedback and Changelog screens, its changelog file, its owner and runner-token
migrations.

## Add it to your app

In your app's repository:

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
   `selfdrive/templates/runner_token.sql`. The token itself goes only where the agent runs
   (step 7). Never paste it into a conversation or commit it.
4. **Capture.** Add a feedback box that inserts a row into `feedback`. Text alone is enough to
   start. `apple/reference/` and `web/reference/` have full versions with screen recording.
5. **Changelog screen.** Use `SelfDriveCore` (Swift) or `web/core/selfdrive.js` (web) to sort
   items into Needs your answer, Upcoming and Done, with a box to answer questions. Bundle a
   changelog file and a test that requires an entry for the next build.
6. **Pipeline.** Finish the parts marked `APP` in `.github/workflows/ship.yml`. Set the
   repository variable `SUPABASE_REF` and the secrets the file lists. Leave `SHIP_ENABLED` unset.
7. **Agent.** Pick one of the two ways below.
8. **Dry run.** With shipping off, send yourself feedback and read what the agent does. Turn
   `SHIP_ENABLED` on when the tests it writes are ones you would have written.

An app that already has these tables under its own migration names runs
`selfdrive/install.sh --adopt`, which records the migrations as installed and copies none.

### Two ways to run the agent

| | Scheduled agent session | GitHub Actions runner |
| --- | --- | --- |
| Where the agent runs | Your agent's own cloud, on a schedule | A GitHub Actions job |
| Wakes | On the schedule (every two hours works well) | Every 30 minutes, and the moment an owner sends feedback |
| Set up | A recurring session on the repository with the prompt in `templates/SCHEDULE_PROMPT.txt`, and the token as `MYAPP_RUNNER_TOKEN` in its environment | `selfdrive/install.sh --actions-runner`, finish the `APP` step in `runner.yml`, add the `SELFDRIVE_RUNNER_TOKEN` secret |
| Who marks items Done | The agent, after it sees the `shipped` tag move | The workflow's last job, after the ship succeeds |
| Approvals | The agent runs under its platform's normal permission settings | Nothing can approve a step in CI, so the agent runs unattended. Read `SECURITY.md` |

For the instant wake, the app calls the `selfdrive-dispatch` function after inserting feedback.
It needs two function secrets: `GITHUB_REPO` and `GITHUB_DISPATCH_TOKEN`, a fine-grained token
for that one repository.

## Updating an app

```bash
selfdrive/update.sh          # or: selfdrive/update.sh v0.2.0
```

It pulls the newest version into `selfdrive/`, copies any new migration into the app's
migrations, and refreshes the functions and tests. Review, run the app's tests, commit.
`CHANGELOG.md` says what changed and whether an app has anything to do.

The owner runs updates. The feedback runner never does: the playbook puts `selfdrive/` off
limits to anything a feedback item asks for.

**Why a subtree and not a submodule or a package.** The files are committed in your repository,
so the agent and your CI need no access to anything else, and nothing changes under you until
you run the update.

## Requirements

`bash`, `curl`, `python3` and `git` for the scripts. Swift 6 for `SelfDriveCore`. Any modern
browser or Node 20+ for `web/core`.

## Contributing and license

Issues and pull requests are welcome; see [`CONTRIBUTING.md`](CONTRIBUTING.md). Report security
problems privately as [`SECURITY.md`](SECURITY.md) describes. MIT licensed; see [`LICENSE`](LICENSE).
