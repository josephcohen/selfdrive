# Contributing

Thanks for looking. selfdrive is small on purpose: the contract between an app, the queue and
the agent should stay easy to read in one sitting.

## Before you open a pull request

```bash
tests/run.sh                 # the scripts and the example, against a fake queue
(cd web/core && node --test) # the web module
(cd apple/SelfDriveCore && swift test)
```

CI (`.github/workflows/check.yml`) runs those plus the Deno function tests and the pgTAP
database tests on a local Supabase stack.

## Ground rules

- **Additive schema only.** A schema change is a new numbered file in `supabase/migrations/`.
  Never edit one that has shipped: apps have already installed it.
- **Swift and web stay in step.** `apple/SelfDriveCore` and `web/core/selfdrive.js` implement
  the same rules and share test cases. Change both.
- **Nothing app-specific.** Names, ids, keys and paths belong in an app's `selfdrive.env` and
  `SELFDRIVE.md`.
- **The agent's reach does not grow by accident.** A change that gives the runner token a new
  capability, or loosens a rule in the playbook, needs its reason in the pull request and a
  line in `SECURITY.md`.
- **Tests with every change.**
- Raise `VERSION` and add a `CHANGELOG.md` entry that says what an app has to do after updating.

## Good first contributions

- A queue backend other than Supabase, behind the same five operations.
- Reference screens for another client (Android, Flutter, a plain web component).
- A ship workflow for another CI.

## Security

Do not open a public issue for a vulnerability. See `SECURITY.md`.
