# R080 AWS Ops Agent directed mitigation plans: approve each fix stage by stage

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r080-ops-agent-mitigation-plans-cli.mp4"><img src="video/r080-ops-agent-mitigation-plans-cli-poster.jpg" alt="Play the R080 video: AWS Ops Agent directed mitigation plans: approve each fix stage by stage (65 s, no sound)" width="480"></a></p>

**Video:** [r080-ops-agent-mitigation-plans-cli.mp4](video/r080-ops-agent-mitigation-plans-cli.mp4), 65 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Ops Agent directed mitigation plans from the terminal: the agent finds a bad Lambda config change, writes a staged plan, and runs the DLQ redrive only after you approve it.
> * **Needs:** AWS CLI v2 2.43 or later (`aws devops-agent`), python3, a signed-in AWS session that can create IAM roles and CloudFormation stacks.
> * **Get it:** `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git`, then `cd sample-reinvent-recap-2026/R080-ops-agent-mitigation-plans-cli`. Every command below runs from that folder.
> * **Run:** `./setup.sh` (live AWS only, no Emulator mode; asks first), then `scripts/inject_fault.sh` and `scripts/run_agent.sh investigate` as in [Run it](#run-it); Region defaults to us-east-1; override with `--region` or `region:` in `config.yaml`. Agent time is billed, about USD 3.50-4.50 per full run (see [Cost](#cost)).
> * **PASS looks like:** `PASS setup finished` from `./setup.sh`, then `All checks passed.` from `./verify.sh --cloudtrail`.
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Modes](#modes), [Run it](#run-it), [Real output](#real-output-us-east-1-8-december-2026), [What runs where](#what-runs-where), [Cost](#cost)

AWS Ops Agent (formerly AWS DevOps Agent) investigates an incident, finds the root cause and writes a **mitigation plan**: stages with read-only pre-checks, the changes, verification checks and a rollback. With **directed actions** turned on, the agent runs the plan one stage at a time, and only after a person approves each stage. Its changes run under an **elevated role** you register, and every call is scoped down to the one operation and resource that was approved.

**What this demo shows:** an SQS queue whose Lambda consumer starts failing after a bad config change (`PAYMENT_MODE` goes from `live` to `offline`). Orders land in the dead-letter queue and an alarm fires. The agent finds the change in CloudTrail, writes a three-stage plan (fix the config, redrive the DLQ, confirm recovery) and marks the config fix as a **manual step**, with the exact AWS CLI command, because it is an operation the agent does not perform. You approve the redrive; the agent runs `sqs:StartMessageMoveTask` under the elevated role, the queue drains and the agent confirms the fix. CloudTrail shows the call made by the elevated role with a source identity that names the approval.

## Modes

| Mode | Command | Status |
|---|---|---|
| Real AWS | `./setup.sh`, then the scripts below | Verified in us-east-1 on 8 December 2026 (output below) |
| Emulator | none | Not offered. Emulator fit is None: planning, the safety checks and the approvals run in the Ops Agent service. The SQS/Lambda fault alone would run on the Emulator but would not show the release. |

## Run it

Prerequisites: AWS CLI v2 2.43 or later (it has `aws devops-agent`), python3, a signed-in session that can create IAM roles and CloudFormation stacks, an Ops Agent Region (default `us-east-1`).

```bash
cp config.example.yaml config.yaml          # optional; setup.sh writes it if missing
./setup.sh                                  # about 3 minutes: one CloudFormation stack + a boto3 venv for chat
scripts/inject_fault.sh                     # breaks the consumer, sends 12 orders, waits for the DLQ and the alarm (3-4 min)
./verify.sh --faulted                       # DLQ holds the orders, consumer is broken
scripts/run_agent.sh investigate            # starts the investigation, waits for the root cause and plan (5-8 min), prints the stages
scripts/run_agent.sh webapp                 # the web app URL; run the plan stage by stage there (Allow, Mark as done)
#   or, scripted: do the manual step yourself, then ask for the redrive and approve it from the terminal
aws lambda update-function-configuration --region us-east-1 --function-name r080-orders-consumer --environment 'Variables={PAYMENT_MODE=live}'   # your region: from config.yaml
scripts/run_agent.sh chat "I already set PAYMENT_MODE=live on r080-orders-consumer. Redrive r080-orders-dlq back to r080-orders with sqs:StartMessageMoveTask. Ask for my approval first. Keep it short."
scripts/run_agent.sh approve                # approves exactly the operation and queue ARNs the agent asked for, single use
scripts/run_agent.sh chat "Confirm the fix in one or two sentences."
./verify.sh --cloudtrail                    # PAYMENT_MODE live, both queues 0, move task COMPLETED, role attribution
scripts/restore.sh                          # reset between runs without the agent
./teardown.sh --yes                         # or --check (read-only) / --all --yes
```

`scripts/show_queue_depth.sh [--watch]` prints both queue depths and the alarm state at any time. Prompts for each step, and tips to steer the agent, are in [prompts.md](prompts.md).

`setup.sh` deploys `cfn/stack.yaml`: the queue `r080-orders` with DLQ `r080-orders-dlq` (`maxReceiveCount` 2), the consumer `r080-orders-consumer` (Python 3.13), the alarm `r080-orders-dlq-not-empty`, three IAM roles and an `AWS::DevOpsAgent::AgentSpace` with `Preferences.ElevatedActionsEnabled: true` plus an `AWS::DevOpsAgent::Association` (monitor account) that registers the elevated role as `AgentElevatedRoleArn`. Everything is tagged `demo=reinvent-2026-recap`. Both opt-in layers (directed actions on the space, the elevated role on the account) are in CloudFormation; the third layer is the per-action approval at run time.

## Real output (us-east-1, 8 December 2026)

Before and after the fault (`scripts/inject_fault.sh`):

```text
11:59:46  orders: visible=0 in_flight=0   orders-dlq: visible=0 in_flight=0    alarm: OK
12:03:24  orders: visible=0 in_flight=0   orders-dlq: visible=12 in_flight=0   alarm: ALARM
```

Investigation `7a67fd4a-8696-4fd7-b314-8829a6cdd46d` (execution `exe-ops1-707d71a0-...`), root cause in about 5 minutes, plan about 2 minutes later:

```text
FINDING  PAYMENT_MODE switched to offline on the orders consumer
FINDING  Manual config change set PAYMENT_MODE=offline, drifting from the stack

Stage 1: Set PAYMENT_MODE back to live on r080-orders-consumer
  pre-check   Confirm r080-orders-consumer still has PAYMENT_MODE=offline and is ready for an update
  change MANUAL Set PAYMENT_MODE=live on r080-orders-consumer (operator runs)
      why manual: lambda:update_function_configuration is denied for the agent's use_aws tool (This call changes
                  configuration of function r080-orders-consumer other than MemorySize, Timeout and EphemeralStorage.Size.)
      you run:    aws lambda update-function-configuration --function-name r080-orders-consumer --environment 'Variables={PAYMENT_MODE=live}' ...
  verify      Confirm r080-orders-consumer now has PAYMENT_MODE=live and the update finished
Stage 2: Move the 12 dead-lettered orders back to r080-orders at 1 message per second
  pre-check   Confirm no redrive task is already running on r080-orders-dlq   (+5 more)
  change agent  Redrive r080-orders-dlq to r080-orders at 1 message per second
  verify      Confirm the redrive task completed                              (+4 more)
Stage 3: Confirm recovery. Start at least 5 minutes after the redrive completes.
  verify      Confirm r080-orders-dlq-not-empty has been OK for the last 5 minutes   (+7 more)
```

The approval request the agent sent for the redrive (from `out/pending-approval.json`):

```text
tool use_aws  role arn:aws:iam::<account>:role/r080-DevOpsAgent-ElevatedAction
pins  operation=sqs:start_message_move_task  region=us-east-1
      SourceArn=arn:aws:sqs:us-east-1:<account>:r080-orders-dlq  DestinationArn=arn:aws:sqs:us-east-1:<account>:r080-orders
```

After `scripts/run_agent.sh approve`:

```text
recorded APPROVED for approval 01a25595-d325-702c-82b5-8d387cd8d0b3 (use_aws)
The redrive is running. SQS accepted the move task from r080-orders-dlq to r080-orders and returned a task handle.
12:17:30  orders: visible=0 in_flight=0   orders-dlq: visible=0 in_flight=0   alarm: ALARM   (alarm goes OK a few minutes later)
AGENT  The move task is COMPLETED (12 of 12 messages moved), and both r080-orders and r080-orders-dlq show 0 visible,
       in-flight and delayed messages. In the 12:17 minute, r080-orders-consumer ran 4 invocations with 0 errors,
       and it is running with PAYMENT_MODE=live.
```

`./verify.sh --cloudtrail`:

```text
PASS consumer PAYMENT_MODE (live)
PASS DLQ messages (0)
PASS work queue messages (0)
PASS last DLQ move task (COMPLETED)   messages moved: 12
PASS Agent Space directed actions (elevatedActionsEnabled) (True)
PASS elevated role registration (valid)
  2026-12-08T12:17:20Z  StartMessageMoveTask  by assumed-role/r080-DevOpsAgent-ElevatedAction/op.<operator>.apr.01a25595-d325
                        sourceIdentity=op.<operator>.apr.01a25595-d325-70
All checks passed.
```

The consumer's log has 12 `processed` lines for the replayed orders.

## What runs where

| Step | Scripted | Web app only |
|---|---|---|
| Deploy, directed actions on, elevated role registered | `setup.sh` (CloudFormation) | |
| Start the investigation | `run_agent.sh investigate` (`create-backlog-task --task-type INVESTIGATION`) | |
| Read root cause and plan | `run_agent.sh plan` (from `list-journal-records`) | Mitigation plan tab shows the same |
| Approve a **plan stage** card | No. `UpdateApprovalAction` answers `ConflictException: approvalTarget TOOL_CALL doesn't match this approval (PLAN)` | Mitigation plan tab > Start mitigation in chat > Allow; Mark as done for the manual step |
| Approve a single **directed action** the agent proposes in chat | `run_agent.sh approve` (`UpdateApprovalAction` + `SendMessage` resume) | Also possible |
| Confirm the fix | `run_agent.sh chat "..."`, `verify.sh` | |

The docs say it directly: "You can approve a stage only in chat", meaning the web app chat. Open it with **AWS console > AWS Ops Agent > Agent Spaces > r080-ops-agent-space > Operator access**, or the URL `scripts/run_agent.sh webapp` prints.

## Cost

* **Ops Agent:** USD 0.0083 per agent-second, billed only while the agent works (investigations, chats). An idle Agent Space costs nothing. The pricing page: "new AWS Ops Agent customers receive a 2-month free trial starting with their first operational task after general availability. Each trial month includes up to 10 agent spaces, 20 hours of investigations (incident response), 15 hours of evaluations (incident prevention), and 20 hours of on-demand SRE tasks (chat)." Customers on paid AWS Support plans also get monthly Ops Agent credits.
* **This run:** `get-account-usage` reports 470 agent-seconds of investigation and 57 of chat, **527 s = USD 4.37 at list price**, before the free trial or credits. Plan on 7-9 minutes of agent time per full run (USD 3.50-4.50 at list price). `run_agent.sh investigate` cancels the investigation past `agent_seconds_cap` (default 600 s). Cost Explorer showed USD 0 for the service in this account before the run.
* **Workload:** SQS, Lambda, CloudWatch alarm and logs: well under USD 0.05. Nothing is billed by the hour.

## Least-privilege permissions

* **Elevated role** `r080-DevOpsAgent-ElevatedAction` (the ceiling of what the agent can change): no Lambda actions, so the consumer config fix is always your manual step (`UpdateFunctionConfiguration` would also allow layer, handler and VPC changes); `sqs:StartMessageMoveTask`, `ListMessageMoveTasks`, `ReceiveMessage`, `DeleteMessage`, `GetQueueAttributes` on the DLQ; `sqs:SendMessage`, `GetQueueAttributes` on the work queue. Trust: `aidevops.amazonaws.com` with `sts:AssumeRole`, `sts:SetSourceIdentity`, `sts:TagSession`, `aws:SourceAccount` and `aws:SourceArn` (this Region's agent spaces). Not the broad `AIDevOpsAgentActionsPolicy`.
* **Agent Space role** (read-only investigation): AWS managed `AIDevOpsAgentAccessPolicy` plus `iam:CreateServiceLinkedRole` for Resource Explorer, as in the CLI onboarding guide.
* **Operator app role**: AWS managed `AIDevOpsOperatorAppAccessPolicy`.
* **Person running setup** (UNVERIFIED as a minimal set; the run used an administrator session): `cloudformation:*Stack*`, `cloudformation:CreateChangeSet/ExecuteChangeSet/DescribeChangeSet/GetTemplateSummary` (used by `cloudformation deploy`), `cloudformation:ListTypes`, `sqs:SetQueueAttributes` for the queue policy, `iam:CreateRole/DeleteRole/PutRolePolicy/DeleteRolePolicy/AttachRolePolicy/DetachRolePolicy/GetRole/TagRole` on `r080-*` roles, `iam:PassRole` on those roles with `iam:PassedToService=aidevops.amazonaws.com` (and `lambda.amazonaws.com` for the consumer role), `aidevops:CreateAgentSpace/UpdateAgentSpace/DeleteAgentSpace/GetAgentSpace/AssociateService/DisassociateService/GetAssociation/EnableOperatorApp/TagResource`, `sqs:CreateQueue/DeleteQueue/SetQueueAttributes`, `lambda:CreateFunction/DeleteFunction/CreateEventSourceMapping`, `cloudwatch:PutMetricAlarm/DeleteAlarms`, `logs:CreateLogGroup/DeleteLogGroup`.
* **Operator running the demo** (UNVERIFIED as a minimal set): `aidevops:CreateBacklogTask`, `GetBacklogTask`, `UpdateBacklogTask`, `ListExecutions`, `ListJournalRecords`, `CreateChat`, `SendMessage`, `UpdateApprovalAction`, `GetAccountUsage`, `GetOperatorApp`, `GetAgentSpace`, `GetAssociation`, `ListAgentSpaces` and `DeleteAgentSpace` (teardown), plus `cloudformation:DescribeStacks`/`DeleteStack`, `cloudwatch:DescribeAlarms`, `sqs:SendMessage`/`GetQueueAttributes`/`ListMessageMoveTasks`/`StartMessageMoveTask` (`scripts/restore.sh`), `lambda:GetFunctionConfiguration` (`verify.sh`), `lambda:UpdateFunctionConfiguration` for the fault and the manual step, `iam:GetRole`, `logs:DescribeLogGroups`/`DeleteLogGroup` (teardown), `cloudtrail:LookupEvents` for `--cloudtrail`. To stop someone approving plan stages, deny `aidevops:UpdateApprovalAction` with `aidevops:ApprovalTarget = PLAN` (see the safety page).

## Things to know

* **Three opt-in layers.** Directed actions are off by default on an Agent Space; you also register an elevated role per account; and every change needs a person's approval at run time. Approvals expire after 30 minutes.
* **Some operations are always manual.** The agent does not delete resources, change permissions boundaries, or pass IAM roles. In the recorded run it also treated a Lambda environment change as an operation its tool does not perform (only MemorySize, Timeout and EphemeralStorage changes) and put it in the plan as a manual step with the CLI command. That is the "manual step" scene of the demo. The elevated role now has no Lambda actions, so the scene does not depend on the agent declining.
* **Read the manual command before you run it.** The agent wrote that command after reading logs, and you run it with your own credentials. Run it only if it sets `PAYMENT_MODE=live` on `r080-orders-consumer` in this Region and nothing else. Anyone who can send to the orders queue can influence what the agent reads, which is why the consumer logs the SQS message ID and not text from the message body.
* **Teardown and setup check ownership.** `setup.sh` refuses to update a stack named `stack_name` that is not tagged `demo=reinvent-2026-recap`. `teardown.sh` deletes the stack and Agent Spaces only when they carry that tag, and reports anything else with the same name as KEPT. Config names must match `^r080[A-Za-z0-9-]{0,40}$`.
* **Queue settings are demo values.** The visibility timeout (30 s) and `maxReceiveCount` (2) make a bad order reach the DLQ quickly. AWS guidance for SQS to Lambda is at least 6 times the function timeout and `maxReceiveCount` of at least 5. Both queues deny requests that do not use TLS. Plan creation does not check the elevated role; a missing one fails at the stage.
* **Plan stage cards are approved in the web app chat.** Single directed actions proposed in a chat can be approved through the API, which is what the script does.
* **Agent runs vary.** Wording, the number of checks and the exact stages change between runs, and the agent might propose a purge instead of a redrive. Keep the elevated role narrow so the plan stays predictable, name the resources in your prompts, and reject a card you do not want with a short instruction ("Redrive, don't purge"). See [prompts.md](prompts.md).
* **Plans take a few minutes.** The plan is built in the background after the root cause; if the tab stays empty, choose **Generate mitigation plan** on the Root cause tab.
* **CloudWatch SQS metrics lag.** The alarm goes to ALARM 2-3 minutes after the DLQ fills and back to OK a few minutes after it drains.
* **First Agent Space** creates the service-linked role `AWSServiceRoleForAIDevOps`; teardown leaves it (shared, free).
* **API version.** The CLI and boto3 (1.44.20) model is `devops-agent 2026-01-01`. `SendMessage` (chat) is not in the AWS CLI, so `tools/chat.py` uses boto3 in a venv under `~/.cache/sample-reinvent-recap-2026/R080`.
* UNVERIFIED: the minimal IAM sets above, and whether a full stage-by-stage run in the web app adds agent time beyond the 7-9 minutes measured here.

## Files

| File | What it is |
|---|---|
| `setup.sh` / `teardown.sh` | One command up (checks prerequisites, writes `config.yaml`), one down (`--check`, `--all --yes`) |
| `cfn/stack.yaml` | Workload, alarm, roles, Agent Space and association |
| `scripts/inject_fault.sh`, `scripts/restore.sh` | Break the consumer and fill the DLQ; manual reset |
| `scripts/show_queue_depth.sh` | Queue depths and alarm state (`--watch`) |
| `scripts/run_agent.sh` | `investigate`, `plan`, `chat`, `approve`, `reject`, `webapp`, `usage` |
| `tools/chat.py`, `tools/journal.py` | Chat stream and approvals (boto3); journal and plan parser (stdlib) |
| `verify.sh` | Exits non-zero on failure; `--faulted`, `--cloudtrail` |
| `prompts.md`, `demo-script.md` | Prompts and the presenter guide |
| `tests/run-tests.sh` | Offline checks, ends with "All checks passed." |

## Sources

[Working with directed actions](https://docs.aws.amazon.com/devopsagent/latest/userguide/working-with-devops-agent-working-with-directed-actions.html), [Running a mitigation plan](https://docs.aws.amazon.com/devopsagent/latest/userguide/mitigation-plans-running-a-mitigation-plan.html), [Safety and auditing](https://docs.aws.amazon.com/devopsagent/latest/userguide/mitigation-plans-safety-and-auditing-for-mitigation-plans.html), [CLI onboarding guide](https://docs.aws.amazon.com/devopsagent/latest/userguide/getting-started-with-aws-devops-agent-cli-onboarding-guide.html), [Supported Regions](https://docs.aws.amazon.com/devopsagent/latest/userguide/about-aws-devops-agent-supported-regions.html), [Pricing](https://aws.amazon.com/devops-agent/pricing/), [What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-ops-agent-directed-mitigation-plans/).

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
