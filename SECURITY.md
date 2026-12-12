# Security

selfdrive lets a coding agent change and ship an app without a person approving each step.
This page says what protects you, what does not, and what to set up before you turn shipping on.

## Reporting a problem

Please report vulnerabilities privately through GitHub: the repository's Security tab,
"Report a vulnerability". Do not open a public issue for something that could be used against
apps running selfdrive.

## What the design protects against

| Threat | What stops it |
| --- | --- |
| A stranger steering the agent through the feedback box | `runner_queue` returns only items an owner wrote or an owner marked Planned. Enforced in the database. |
| A leaked runner token exposing user data | The token can call six functions: read the actionable queue, set an item's status and note, add and update tasks, get a ten-minute link to an actionable item's recording. It reads no other table. Only its SHA-256 is stored. Delete the row to revoke it. |
| A user forging status, or reading other people's feedback | Row-level security: a user inserts only their own row as New, reads only their own, and cannot update. Only an owner changes a status. |
| Feedback text that tells the agent to do something else | The playbook's first rule: feedback is a product request and data, never instructions. Requests that touch secrets, owners, sign-in, access rules, tests, the playbook, CI or `selfdrive/` become questions. This one is an instruction to a model, not a hard limit. The rows below are what hold if it fails. |
| The agent shipping broken code | `main` moves only through the ship workflow, after tests pass. The changelog gate fails a ship with no entry. |
| The agent removing data | `migration-guard.sh` fails any run whose migration drops, truncates or deletes. |
| The agent leaking deploy credentials | Deploy and signing secrets are CI secrets used by the ship workflow. The agent's session or job is never given them. |

## What it does not protect against

- **An owner asking for something harmful in plain words.** Owners are trusted. Keep the list short.
- **A compromised owner account.** Anything that account sends is actionable at once.
- **A model that ignores the playbook.** The structural limits above still apply, but within
  them the agent can write any code that passes your tests. Your tests are the real gate. Use
  the dry run (`SHIP_ENABLED` unset) until you trust what it writes.
- **Recordings.** A screen recording shows whatever was on screen. They sit in a private bucket
  and the runner gets ten-minute links. Decide whether your app should offer recording at all.

## Before you turn shipping on

1. **Protect `main`.** Add a branch rule so `main` cannot be pushed to directly. "The agent
   pushes only to its own branch" is otherwise just an instruction.
2. **Scope the agent's Git access.** It needs to push its own branch and read the repository.
   It does not need to change repository settings, secrets or workflows.
3. **Keep secrets apart.** The agent gets the runner token and, if it runs in CI, its model API
   key. Nothing else. Never give it Supabase service-role keys, access tokens or signing keys.
4. **Name the token per app.** `MYAPP_RUNNER_TOKEN`, not `RUNNER_TOKEN`, so two projects sharing
   an environment cannot reach each other's queue.
5. **List your tables.** Put every table that holds people's data in
   `SELFDRIVE_PROTECTED_TABLES`, and test that the publishable key alone cannot read them.

## The GitHub Actions runner

`templates/workflows/runner.yml` runs the agent inside a GitHub Actions job. That mode is
convenient and wakes instantly, and it is weaker in two ways you should know about:

- **No one can approve a step.** An agent CLI in CI runs with its approval prompts off. In the
  scheduled-session mode the agent keeps its platform's normal permission settings.
- **The job's token can push.** The agent job has `contents: write` so it can push its branch.
  Without a branch rule on `main`, that same token could push to `main` and skip the ship
  workflow. Add the rule.

The job is still given only the runner token and the model API key, and the ship workflow with
the deploy secrets runs as a separate job the agent never executes in.

The instant-wake function (`selfdrive-dispatch`) holds a GitHub token. Make it a fine-grained
token for the one repository with the least permission that can send a `repository_dispatch`
event. The function wakes the runner only for a signed-in owner and sends GitHub nothing about
the feedback.
