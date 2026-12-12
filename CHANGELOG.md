# Changelog

What changed in selfdrive, newest first, and what an app has to do after `selfdrive/update.sh`.

## 0.2.0 (2026-12-12)

Web support, a second way to run the agent, and a runnable example. Open source under MIT.

- `web/core/selfdrive.js`: the Changelog rules and a small feedback client for web apps, with
  the same test cases as the Swift package. `web/reference/` has React screens.
- `templates/workflows/runner.yml`: the agent on GitHub Actions, with `finalize.sh` to mark
  shipped items Done. Opt in with `install.sh --actions-runner`.
- `supabase/functions/selfdrive-dispatch`: wakes that runner the moment an owner sends feedback.
- `templates/SCHEDULE_PROMPT.txt`: the prompt an agent is started with.
- `example/`: the whole loop on your machine, no accounts.
- `SECURITY.md`, `CONTRIBUTING.md`, `LICENSE`, a product README and a landing page in `docs/`.

After updating an app: `install.sh` copies the new function. Add its deploy line to your
`ship.yml` if you want the instant wake (see the template). Nothing else changes.

## 0.1.0 (2026-12-12)

First version, lifted out of the first app that ran it.

- Queue schema (`0001_feedback`, `0002_feedback_media`), the recording function, pgTAP tests.
- `queue.sh`, `migration-guard.sh`, the playbook, App Store Connect helpers.
- `SelfDriveCore` Swift package.
- `install.sh` and `update.sh`.

Changes from the first app's copy:

- Settings come from `selfdrive.env` at the top of the app's repository instead of being
  written into the scripts. The token variable is `<APP>_RUNNER_TOKEN`.
- `queue.sh` sends the token in the request body from standard input, so it no longer appears
  in the process list.
- `feedback.platform` also accepts `watchos`, `visionos`, `android` and `web`.
- `Changelog` moved into the Swift package. Its seen-build key is now a parameter, default
  `selfdrive.changelogSeenBuild`.
- App-specific rules (platforms, commands, private data) moved from the playbook to the app's
  `SELFDRIVE.md`.
