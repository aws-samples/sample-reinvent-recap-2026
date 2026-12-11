# R079 AWS Ops Agent constellations: demo script

**Length:** 9 minutes live (40 minutes setup beforehand, mostly waiting)   **Audience:** platform teams, SRE and ops leads   **Format:** live demo

## The point (say this first)

When an incident crosses team boundaries, each team usually has its own Agent Space. With a constellation, one investigation in the lead space opens linked investigations in the owning teams' spaces and brings their findings back to one place, so you do not chase three teams by hand.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| AWS CLI with Ops Agent | `aws --version` | 2.43 or later |
| Ops Agent Region | `grep region config.yaml` | `us-east-1` |
| Agent time budget agreed | `scripts/run_agent.sh usage` | Used time this month, USD at list price |
| Offline checks | `tests/run-tests.sh` | `All checks passed.` |

No Docker needed (there is no Emulator mode).

### Setup (do this 40 minutes before, not on stage)

1. `./setup.sh` (about 4 minutes). Ends with `setup finished`.
2. `scripts/show_connections.sh`. Wait (refresh every minute or two) until all four connection sides show their status as active/`valid`. `./verify.sh` prints `4` for the connection count when ready.
3. `scripts/inject_fault.sh` (4-8 minutes) ends with the alarm in `ALARM`. `./verify.sh --faulted` passes.
4. Decide the spend: **about USD 12 at list price** for the live investigation (estimate; see README Cost). Agree it before the session; the demo's `investigate` step refuses to run without `--yes-spend`.
5. Optional: add the lead's agent instructions from [prompts.md](prompts.md) in the web app.

### Screen layout

Terminal on the left (font 18+), the Ops Agent web app (lead space, Investigations) on the right.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "Three teams, three Agent Spaces: a lead for the incident commander, checkout, and payments." | `scripts/show_connections.sh` | Three space IDs; the lead is the `lead` of checkout and of payments, and each member lists the lead (status active). |
| 1:00 | The incident | "Payments changed a setting, and now checkout is failing." | `./verify.sh --faulted` | Consumer `PAYMENT_MODE` is `offline`, DLQ holds 6, alarm `r079-checkout-errors` is `ALARM`. |
| 2:00 | One investigation | "I start one investigation, in the lead space only." | `scripts/run_agent.sh investigate --yes-spend` | Progress lines every 30 s (lead task status, agent seconds used, USD). Expected, from the docs: the lead engages the owning team's space; finishes in about 8-12 minutes. |
| 2:30 | While it runs | Talk through the permission model (below) and the warning about production. | web app: lead space > Investigations | Expected, from the docs: the lead's investigation links to the investigations it engaged. |
| 8:00 | Linked investigations | "Each team's space ran its own investigation; the findings came back to the lead." | `scripts/run_agent.sh tasks` | Expected, from the docs: a task in `lead`, plus a linked task in `checkout` and/or `payments`. |
| 8:30 | The answer | "Root cause and which team owns the fix, in one place." | `scripts/run_agent.sh summary` | Expected: findings that name `PAYMENT_MODE=offline` on `r079-payments-consumer` and the payments team as owner. |
| 9:00 | Close | Reset. | `scripts/restore.sh` | Consumer live, queues empty, alarm `OK`. |

If the investigation is too slow for the time slot, run it at setup time and present `tasks`, `summary` and the web app from the finished run.

## Talking points

* One investigation, three spaces: the lead opens linked investigations in the teams that own the affected parts, and reads their findings.
* A concrete picture: an online shop where the checkout team owns the checkout API, the payments team owns the payment queue and its workers, and an on-call lead runs the incident. Each team keeps its own space, accounts and knowledge; nothing is merged.
* Roles: **lead and member** for who coordinates incidents; **consumer and dependency** for a service that relies on another team's service. Keep the constellation flat, one lead.
* Plan for: a connection gives the other space access to the **whole** Agent Space (every investigation, journal record and asset), so keep production and non-production spaces in separate constellations. Both sides must create their side before it is Active. Each space bills its own agent time, so one incident across three spaces uses more than one space does.

## Reset between runs

`scripts/restore.sh`, then `scripts/inject_fault.sh` for the next run. Old investigations stay in the spaces; `scripts/run_agent.sh stop` cancels any that are still open.

## Teardown (after the event)

`./teardown.sh --yes`. It deletes the stack (3 spaces with their connections and investigations, roles, queues, Lambdas, alarm) and deregisters the constellation roles. Idle cost is zero if you forget; the workload costs well under USD 0.05.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| A connection side stays pending | The other side is missing or the roles do not complement (lead pairs with member) | `scripts/show_connections.sh`; re-run `scripts/connect_constellation.sh`; wait a few minutes and refresh |
| `associate-service` says a lead already exists, or the connection exists | Only one lead per space; one connection per pair | Remove the old side in the console (Constellations tab > Disconnect), then run again |
| The lead never engages a member | The agent decides routing | Add the lead's agent instructions from prompts.md and rerun; the description already names the owning spaces |
| Alarm stays OK after the fault | Metrics lag | `inject_fault.sh` keeps calling checkout; wait 2-3 minutes |
| `investigate` stops with "over agent_seconds_cap" | The cap protects the budget | Raise `agent_seconds_cap` in `config.yaml` |

## Questions you may get

* *Can a team stop the others reading its data?* Not at a finer level than the whole space; treat a lead and its members as one data-sharing group.
* *Does it work across accounts and Regions?* Yes, the docs allow it (some Region pairs stay Pending); this demo uses one account and Region.
* *Can I create connections with CloudFormation?* No; use the console or the `AssociateService` API (this demo's script). Docs: [Agent Space Constellations](https://docs.aws.amazon.com/devopsagent/latest/userguide/configuring-integrations-and-knowledge-agent-space-constellations-index.html).
