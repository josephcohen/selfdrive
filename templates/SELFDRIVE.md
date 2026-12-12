# Self-drive in this app

`selfdrive/PLAYBOOK.md` is the procedure and the rules, shared with other apps. This file is
what is particular to this one. Fill in every section; the agent reads it on each wake.

## Platforms

Which platforms a change to behaviour or appearance must land on together.

- (for example: iPhone and Mac)

## Commands

What to run before pushing, and what each needs.

- Backend: `supabase test db` (needs Docker)
- Core: (for example `swift test` in `apple/Packages/<Core>`)
- App: (how the app's tests run, or "CI only")

## Changelog and build number

- Changelog file: (path, for example `apple/App/Resources/Changelog.json`), newest first, one
  entry per build: `{ "build": N, "date": "YYYY-MM-DD", "changes": ["One short line."] }`
- Build number: (where it is committed, for example `CURRENT_PROJECT_VERSION` in
  `apple/project.yml`). The next build to ship is that number plus one.
- The test that fails without an entry: (name)

## Private data

What must never be copied into feedback notes, task details, commits or logs.

- (for example: health figures and photos)

## Shipping

- Where builds go: (for example TestFlight, iPhone and Mac)
- Repository secrets and variables the Ship workflow needs: (names only)
- Anything that ships only from the owner's own machine: (for example a migration the guard refuses)

## Schedule

- (for example: every two hours, 08:00 to 22:00 New York time)
