# Changelog

What changed in self-drive, newest first, and what an app has to do after `selfdrive/update.sh`.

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
