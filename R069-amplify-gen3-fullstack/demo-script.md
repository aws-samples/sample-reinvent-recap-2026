# R069 The new AWS Amplify (hosting, PostgreSQL database and sign-in): demo script

**Length:** 6 minutes live (10 minutes setup beforehand)   **Audience:** app developers, full-stack teams, people building with AI coding agents   **Format:** live demo, booth, self-serve

## The point (say this first)

The new AWS Amplify gives a web app hosting, a Postgres database with a ready-made API, and sign-in, all from one service and one config file. You'll see two people call the exact same API and each get back only their own notes, enforced by the database itself, running on a laptop with no AWS account.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker running and signed in | `docker info` | A Server section, no error |
| AWS CLI with the new Amplify commands | `aws amplifygen3 local help` | The `local` command list (init, run, migration, ...) |
| Node.js, jq, rsync | `node --version`, `jq --version`, `rsync --version` | Node 18 or later |
| Free ports | `lsof -nP -iTCP:3000,3001,5432,54323,8025 -sTCP:LISTEN` | Nothing listed (the CLI moves to the next free port if taken, but the script output assumes these) |
| AWS sign-in | Not needed for the local demo | Only for the optional cloud deploy, in a demo account |

### Setup (do this 10 minutes before, not on stage)

1. Pull the images once so nothing downloads on stage: `./run.sh` (about 1.5 GB on the first run). It should finish with `PASS Row-level security: the same API call returned different rows per user, none shared.`
2. Reset to a clean state: `./teardown.sh` (ends with `PASS Teardown complete.`).
3. Open two terminals in the demo folder and a browser.

### Screen layout

Terminal on the left (font 18+), browser on the right with two tabs ready: `http://localhost:3000` and `http://localhost:54323`. Have `migrations/20261207000000_create_notes.sql` open in an editor.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "Here's a tiny notes app. The interesting bit is one file: a SQL migration." | Show `amplify.jsonc` and the migration | `enable row level security`, a grant to `authenticated`, four policies on `owner_id = (select auth.uid())` |
| 0:45 | Start | "One command starts the whole backend locally: gateway, Postgres, sign-in, even a mail catcher. No AWS account." | `./run.sh --keep` | `Staging the project...`, `Starting the local stack...`, the migration listed as applied |
| 1:45 | Two users | "The script signs up Alice and Bob and each adds a note. Now watch: the same request for both of them." | (same run continues) | `alice@example.com sees 1 note(s): #1 Alice: buy oat milk` and `bob@example.com sees 1 note(s): #2 Bob: book the re:Invent hotel` |
| 2:30 | Anonymous | "And with no sign-in at all, you get nothing. Not an empty list, a permission error, because we never granted the table to anonymous users." | (same run) | `{"code":"42501", ... no SELECT privilege on public."notes"}` and `PASS Row-level security...` |
| 3:00 | Admin view | "As the database admin you can see both rows, with their owners. The API layer never gets this view." | `aws amplifygen3 local db query "select id, owner_id, body from public.notes order by id"` (run it in the staged folder: `cd "$(cat ~/.cache/sample-reinvent-recap-2026/R069-work/current)"`) | Two rows with different `owner_id` values |
| 3:45 | Browser | "Same thing in a browser. Sign up a third person and they start with an empty list." | Open `http://localhost:3000`, sign up `carol@example.com` with an 8+ character password, add a note | Carol sees only her note |
| 4:45 | Console | "There's a local console too, to look at tables, rows and users." | Open `http://localhost:54323` | The `notes` table with three rows, and the auth users |
| 5:30 | Close | "Next step is `aws amplifygen3 deploy`, and the same migration, the same auth config and the same app go to a live URL with its own database." | `./teardown.sh` | `PASS Teardown complete.` |

## Talking points

* The so-what: hosting, database, API and sign-in come from one service, and access rules live in the database as reviewed SQL in your repo, so every client (web, mobile, a script, an AI agent) gets the same rules.
* For example, a notes or journaling app where each person signs in and sees only their own entries.
* For example, a small team tool where each customer's tickets or invoices stay with that customer, without writing a filter into every API route.
* For example, a prototype an AI coding agent built that you want to put on a real URL with real sign-in, without stitching together separate hosting, database and auth services.
* Things to plan for: the local stack runs in Docker (or Finch). Activating the new Amplify on an AWS account is a one-time step for that account, so try the cloud deploy in a demo account first. Check the pricing page for plan allowances.

## Reset between runs

```bash
./teardown.sh
```

Destroys the local stack and its data (users and notes) and the staged copy. The images stay cached, so the next `./run.sh` starts in under two minutes.

## Teardown (after the event)

```bash
./teardown.sh
./teardown.sh --check      # read-only: list what exists
./teardown.sh --all --yes  # also removes leftover amplify_r069-* Docker objects that run.sh recorded as its own, no prompts
docker image ls | grep -E 'k2e6k2x7/local|mailpit'    # optional: remove the cached images with docker image rm
```

Nothing is created in an AWS account by this demo, so there is no cloud cost. If you ran the optional cloud deploy, also run `aws amplifygen3 app delete --app r069-notes --yes --region <region>`.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Docker is not running` | Docker Desktop not started | Start it, wait for `docker info` to answer, retry |
| `container_runtime_not_found` from `aws amplifygen3 local ...` | `docker` not on the PATH of that shell | Add Docker's bin folder to `PATH` |
| `container_run_failed ... error while creating mount source path` | Docker Desktop cannot mount a folder that was deleted and created again | `./teardown.sh`, then `./run.sh` (it stages into a new run folder). If it persists, restart Docker Desktop |
| Stuck at `Starting the local backend` for minutes | Docker is overloaded or hung | `docker ps` should answer within seconds; if not, restart Docker Desktop, then `./teardown.sh` and retry |
| `Sign-up for ... failed (422)` or similar on a rerun | The users already exist | Fine: the script signs in instead. For a clean slate run `./teardown.sh` |
| Browser sign-in works but notes fail with `not signed in` | The page is open on an origin the backend does not trust (not `localhost:3000`) | Open `http://localhost:3000` exactly |
| Ports moved (3002, 5433, ...) | Another process holds the default | Read the real URLs from `aws amplifygen3 local status` |

## Questions you may get

* **Is this the same as Amplify Gen 2?** No. It is a new command group (`aws amplifygen3`) with Postgres, a Data API and SQL migrations; the CLI help and the `aws-amplify` agent skill (`aws agent-toolkit add-skill --skill-name aws-amplify`) describe both.
* **Can I bypass row-level security from my server?** Server code can call as `service_role`, a SigV4-signed request that bypasses RLS. Keep it to trusted server code and use policies for user access.
* **Does it work without Docker?** The local stack needs Docker or Finch. The cloud deploy does not.
* **Where do the sign-up emails go locally?** To Mailpit at `http://localhost:8025`.
