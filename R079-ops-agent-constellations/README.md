# R079 AWS Ops Agent constellations: one incident, three team Agent Spaces

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r079-ops-agent-constellations.mp4"><img src="video/r079-ops-agent-constellations-poster.jpg" alt="Play the R079 video: AWS Ops Agent constellations: one incident, three team Agent Spaces (64 s, no sound)" width="480"></a></p>

**Video:** [r079-ops-agent-constellations.mp4](video/r079-ops-agent-constellations.mp4), 64 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Ops Agent constellations: one investigation in a lead Agent Space opens linked investigations in two team Agent Spaces (live run not yet tested, see [Status](#status)).
> * **Needs:** AWS CLI v2 2.43 or later (`aws devops-agent`), python3, a signed-in AWS session that can create IAM roles and CloudFormation stacks.
> * **Get it:** `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git`, then `cd sample-reinvent-recap-2026/R079-ops-agent-constellations`. Every command below runs from that folder.
> * **Run:** `./setup.sh` (live AWS only, no Emulator mode; asks before creating anything), then the steps in [Run it](#run-it); Region defaults to us-east-1; override with `--region` or `region:` in `config.yaml`. `scripts/run_agent.sh investigate --yes-spend` is the only step that spends agent time (about USD 12, see [Cost](#cost)).
> * **PASS looks like:** `PASS setup finished` from `./setup.sh`, then `All checks passed.` from `./verify.sh --linked`.
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Modes](#modes), [Run it](#run-it), [Cost](#cost), [Connections grant whole-space access](#connections-grant-whole-space-access), [Things to know](#things-to-know)

AWS Ops Agent **constellations** connect Agent Spaces, so one investigation can span the teams that own different parts of a system. A *lead* space (the incident commander) opens linked investigations in its *member* spaces, and each member's findings come back to the lead.

**What this demo shows:** three Agent Spaces in one account: a lead (`r079-lead-incident-commander`), the checkout team (`r079-checkout-team`, owns the checkout Lambda) and the payments team (`r079-payments-team`, owns the SQS queue and its consumer). A bad config change on the payments consumer fills the payments dead-letter queue, and the checkout API starts refusing orders and the alarm `r079-checkout-errors` fires. You open one investigation in the lead space; it engages the owning team's space, and you see the linked investigations and the two connections with their roles.

## Modes

| Mode | Command | Status |
|---|---|---|
| Real AWS | `./setup.sh`, then the scripts below | Built and tested offline; deploy, connections and the investigation are **not yet run** (see Status) |
| Emulator | none | Emulator mode not offered. Investigation, cross-space engagement and shared findings are Ops Agent service behaviour. |

## Status

* Template validated with `aws cloudformation validate-template`; `tests/run-tests.sh` passes offline.
* **Not yet run live.** Run `./setup.sh` once to deploy the stack. Everything after it is scripted.
* The connection calls (`register-service --service agentspace`, `associate-service` with `agentspace={targetAgentSpaceArn,relationshipType}`) come from the CLI reference and the docs; they have not run against the service yet. The first `./setup.sh` run is their test.
* No investigation has been run. `scripts/run_agent.sh investigate --yes-spend` is the only command that spends agent time.

## Run it

Prerequisites: AWS CLI v2 2.43 or later (it has `aws devops-agent`), python3, a signed-in session that can create IAM roles and CloudFormation stacks, an Ops Agent Region (default `us-east-1`). Constellations are not available in AWS GovCloud (US).

```bash
./setup.sh                              # about 4 minutes: one stack (3 spaces, roles, workload) + the 2 connections
scripts/show_connections.sh             # 3 space IDs and the connection sides with role and status
scripts/inject_fault.sh                 # consumer goes offline, 6 orders, DLQ fills, checkout errors, alarm in ALARM (4-8 min)
./verify.sh --faulted
scripts/run_agent.sh investigate --yes-spend   # SPENDS AGENT TIME: about USD 12 at list price (see Cost)
scripts/run_agent.sh tasks              # investigations per space: the linked ones are in the member spaces
./verify.sh --linked
scripts/restore.sh                      # consumer live, DLQ redriven, alarm back to OK
./teardown.sh --yes                     # or --check (read-only) / --all --yes
```

Prompts and tips to steer the agent are in [prompts.md](prompts.md). The presenter guide is [demo-script.md](demo-script.md).

## What is deployed

`cfn/stack.yaml` (one stack, tagged `demo=reinvent-2026-recap`, all names start with `r079`):

* Three `AWS::DevOpsAgent::AgentSpace` resources plus a monitor association each (read-only access to this account, role `r079-DevOpsAgentRole-AgentSpace`) and the web app role. Each space's **description says what it owns**; a lead learns what its members own, and the docs say the agent decides where to route.
* One **constellation role** per space (`r079-DevOpsAgentRole-Constellation-<lead|checkout|payments>`): trusted only by that one Agent Space (`aws:SourceAccount` and the exact `aws:SourceArn`), with the managed policy `AIDevOpsConstellationAccessPolicy`.
* Workload: `r079-checkout-api` (Lambda) sends each order to the queue `r079-payments` and refuses new orders while `r079-payments-dlq` holds messages; `r079-payments-consumer` (Lambda, `PAYMENT_MODE=live`) processes the queue; alarm `r079-checkout-errors` on the checkout function's `Errors` metric.
* No directed actions and no elevated role: the agents only investigate.

The connections are not in the template, because AWS CloudFormation cannot create them. `scripts/connect_constellation.sh` creates them with the API, from **both sides** (a connection is Active only after both spaces create their side): lead -> checkout team and lead -> payments team (a flat constellation with one lead, as the docs advise).

## Cost

* **Ops Agent:** USD 0.0083 per agent-second, billed in the space where each investigation runs, only while the agent works. **Idle Agent Spaces and connections cost nothing.** Investigations in several spaces run at the same time, so one incident uses more agent time than the same incident in one space. Pricing page: new customers get a 2-month free trial (up to 10 agent spaces, 20 hours of investigations per month); paid AWS Support plans also get monthly credits. Whether this account is on the trial is **unconfirmed**.
* **Estimate for one incident:** the R080 run of one space took 470 s of investigation. Three spaces at about 8 minutes each is 1,440 s = **USD 11.95 at list price** (about USD 4 per space). A lead that engages only one member costs about USD 8. This is an estimate until it has run.
* **Cap:** `run_agent.sh investigate` cancels every open investigation in the three spaces past `agent_seconds_cap` (default 900 s, USD 7.47) of agent time used since it started. Raise it in `config.yaml` to let all three spaces finish. The cap is **soft**: it is checked every 30 s against the account-wide monthly usage counter (other agent use in the account counts too, and how fast that counter updates is unconfirmed), so three spaces can overshoot it between checks. If the usage cannot be read, `investigate` does not start, or cancels and stops. Any early exit after the investigation opens (Ctrl-C, an expired session, an error) cancels the open investigations; `scripts/run_agent.sh stop` does the same by hand.
* **Workload:** SQS, Lambda, alarm, logs: well under USD 0.05. Nothing is billed by the hour.

## Least-privilege permissions

All **UNVERIFIED** as minimal sets (the build used an administrator session).

* **Constellation roles:** managed policy `AIDevOpsConstellationAccessPolicy`: `aidevops:GetAgentSpace`, `CreateBacklogTask`, `UpdateBacklogTask`, `GetBacklogTask`, `ListBacklogTasks`, `SendMessage`, `ListExecutions`, `ListJournalRecords`, `GetAsset`, `GetAssetContent`, `GetAssetFile`, `ListAssets`, `ListAssetFiles`. For each call the service applies a session policy limited to what the relationship allows.
* **Agent Space role:** managed `AIDevOpsAgentAccessPolicy` plus `iam:CreateServiceLinkedRole` for Resource Explorer. **Web app role:** managed `AIDevOpsOperatorAppAccessPolicy`.
* **Person running setup:** `cloudformation:*Stack*`; `iam:CreateRole/DeleteRole/PutRolePolicy/DeleteRolePolicy/AttachRolePolicy/DetachRolePolicy/GetRole/TagRole` on `r079-*` roles; `iam:PassRole` on those roles for `aidevops.amazonaws.com` and `lambda.amazonaws.com`; `aidevops:CreateAgentSpace/UpdateAgentSpace/DeleteAgentSpace/GetAgentSpace/AssociateService/DisassociateService/RegisterService/DeregisterService/ListServices/ListAssociations/GetAssociation/EnableOperatorApp/TagResource`; `sqs:CreateQueue/DeleteQueue/SetQueueAttributes`; `lambda:CreateFunction/DeleteFunction/CreateEventSourceMapping`; `cloudwatch:PutMetricAlarm/DeleteAlarms`; `logs:CreateLogGroup/DeleteLogGroup`.
* **Operator running the demo:** `aidevops:CreateBacklogTask/GetBacklogTask/UpdateBacklogTask/ListBacklogTasks/ListExecutions/ListJournalRecords/GetAccountUsage`, `lambda:InvokeFunction` and `lambda:UpdateFunctionConfiguration` on the two functions, `sqs:StartMessageMoveTask` and `GetQueueAttributes` on the payments queues, `cloudwatch:DescribeAlarms`.
* To stop people creating connections in production, deny the connection actions in IAM for the principals that manage those spaces (the docs have an example policy under "Prevent principals from creating constellation connections").

## Connections grant whole-space access

A connection gives the other space **every operation in the constellation permission set on the whole Agent Space**: every investigation, journal record and asset. You cannot limit it to one investigation or operation, and `lead` and `member` only describe routing; IAM does not enforce them. Treat a lead and all its members as one data-sharing group.

**Do not connect production and non-production Agent Spaces.** If you must, make the non-production space a *dependency* of the production one (consumer -> dependency): then it can only read the production space's name and description. This demo connects only demo spaces with each other.

## Things to know

* **Both sides create the connection.** It is Active only after the lead and the member each create their side with complementary roles (lead pairs with member). A side stays Pending until then, and the status can take several minutes to change. `scripts/connect_constellation.sh` creates all four sides.
* **Roles per side.** Each space needs its own registered constellation role, even a dependency. This demo registers each role once per side as a service named `r079-<side>` (`register-service --service agentspace`, which is account level), then associates it. The docs say an association overwrites an existing one of the same service, so each side has its own registration.
* **Routing is decided by the agent.** The lead engages a member only when the findings point to something it owns, so results vary between runs. Steer it with the space descriptions (set here), the investigation description (set by `run_agent.sh`), and skills or agent instructions. Agent instructions (`AGENTS.md`) are edited in the Ops Agent web app (Agents page) and are not scripted here; add one to the lead such as "Checkout and payments are owned by the checkout and payments team spaces; engage the owning team's space before concluding."
* **All three spaces monitor the same account**, so the lead could find the cause on its own. The member spaces exist so the demo shows engagement; in a real constellation each team's space has its own accounts and integrations (integrations are not shared across a constellation).
* **Keep it flat.** One lead, members under it. Each handoff adds latency and another routing decision; a chain allows at most 4 handoffs.
* **Quotas.** An investigation that another space opens in yours counts against your concurrent-investigation quota.
* **Regions.** The spaces can be in different Regions or accounts; some Region pairs stay Pending. This demo uses one Region.
* **Deleting a space** ends its connections and marks them Broken in the other spaces. `teardown.sh` deletes the stack, then deregisters the 4 registered roles by their exact names. It only touches a stack tagged `demo=reinvent-2026-recap`, deletes only the Agent Spaces listed in that stack's outputs, and reports any other space with a demo name as kept, with the command to delete it. `config.yaml` names must start with `r079`; setup refuses to update an existing stack without the demo tag.
* **Order IDs in logs.** Both Lambdas write only order IDs matching `[A-Za-z0-9-]{1,32}` (anything else becomes `invalid-id`), because the agent reads these logs and could act on instruction-like text planted in them.
* **Metrics lag.** The checkout alarm goes to ALARM a minute or two after errors start, and back to OK a few minutes after checkout works again.
* The service-linked role `AWSServiceRoleForAIDevOps` already exists in this account and is left alone.
* **Web app only:** agent instructions and skills authoring (asset types could not be listed with the current permissions), and reading a member's own investigation page; everything else is scripted. The agent's chat was not needed.
* UNVERIFIED: the minimal IAM sets, the exact shape of `list-services` and `list-associations` output for constellation sides (the scripts read `serviceId`, `name`, `status` and `configuration.agentspace`), whether the connection shows `valid` or another status when Active, whether an investigation in the lead always engages both members, and the agent time of a full run.

## Files

| File | What it is |
|---|---|
| `setup.sh` / `teardown.sh` | One command up (stack + connections), one down (`--check`, `--all --yes`) |
| `cfn/stack.yaml` | Three spaces, roles, workload, alarm |
| `scripts/connect_constellation.sh`, `scripts/show_connections.sh` | Create the connections; list them with roles and status |
| `scripts/inject_fault.sh`, `scripts/restore.sh` | Break the payments consumer and drive the checkout alarm; reset |
| `scripts/run_agent.sh` | `investigate --yes-spend` (the only command that spends), `tasks`, `summary`, `stop`, `usage` |
| `tools/connections.py`, `tools/journal.py` | Parse association and journal JSON (stdlib only) |
| `verify.sh` | Exits non-zero on failure; `--faulted`, `--linked` |
| `prompts.md`, `demo-script.md` | Prompts and the presenter guide |
| `tests/run-tests.sh` | Offline checks, ends with "All checks passed." |

## Sources

[Agent Space Constellations](https://docs.aws.amazon.com/devopsagent/latest/userguide/configuring-integrations-and-knowledge-agent-space-constellations-index.html), [Connecting Agent Spaces](https://docs.aws.amazon.com/devopsagent/latest/userguide/agent-space-constellations-connecting-agent-spaces-in-a-constellation.html), [Managing connections](https://docs.aws.amazon.com/devopsagent/latest/userguide/agent-space-constellations-managing-constellation-connections.html), [Agent instructions](https://docs.aws.amazon.com/devopsagent/latest/userguide/about-aws-devops-agent-agent-instructions.html), [Pricing](https://aws.amazon.com/devops-agent/pricing/), [What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-ops-agent-constellations/).

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
