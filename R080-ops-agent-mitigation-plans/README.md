# R080 AWS Ops Agent directed mitigation plans: approve each fix stage by stage

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

**Status: Verified on real AWS (us-west-2, 2026-12-08).** `./verify.sh` passed: the DLQ held 5 orders after the fault and 0 after the approved plan. Teardown left nothing named `r080-*`.

A bad config change breaks a queue consumer: every potion order fails and lands in a dead-letter queue (DLQ), and an alarm fires. AWS Ops Agent (formerly DevOps Agent) investigates, writes a mitigation plan, and runs it one stage at a time. Each stage waits for your **Allow**. The agent runs its pre-validation checks, applies the change with an elevated role that can only redrive this one DLQ, and then checks the result. The consumer fix is outside that role, so the agent hands it to you as a manual step with the AWS CLI command. At the end the DLQ is back to 0.

The so-what: no change runs without approval, each change uses a role limited to that operation and resource, and the agent ends by confirming the fix.

Runs on real AWS only. AWS Emulator is not used.

<p align="center"><a href="video/r080-ops-agent-mitigation-plans.mp4"><img src="video/r080-ops-agent-mitigation-plans-poster.jpg" alt="Play the R080 video: AWS Ops Agent directed mitigation plans: approve each fix stage by stage (67 s, no sound)" width="480"></a></p>

**Video:** [r080-ops-agent-mitigation-plans.mp4](video/r080-ops-agent-mitigation-plans.mp4), 67 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Ops Agent directed mitigation plans: the agent investigates a filled DLQ, then runs a fix plan one approved stage at a time in the web app.
> * **Needs:** AWS CLI v2, uv, a signed-in AWS session in an Ops Agent Region, a browser for the Ops Agent web app.
> * **Run:** `./setup.sh` (asks first), then `./run.sh`, a guided live AWS run that pauses for each web app step; Region defaults to us-west-2; override with `--region` or `region:` in `config.yaml`. Agent time is billed, about USD 5 per run (see [Cost](#cost)).
> * **PASS looks like:** `PASS R080 verified: the DLQ filled after the fault and is empty after the approved plan.`
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it](#run-it-5-minutes-after-setup), [Prerequisites](#prerequisites), [Directed actions are layered opt-in](#directed-actions-are-layered-opt-in), [Cost](#cost), [Teardown](#teardown)

## Run it (5 minutes after setup)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R080-ops-agent-mitigation-plans
export AWS_PROFILE=YOUR_PROFILE  # or profile: in config.yaml; the Region is --region or region: in config.yaml (default us-west-2), AWS_REGION is overridden
./setup.sh                      # checks prerequisites, writes config.yaml, deploys, creates the agent space (asks first)
./run.sh                        # guided: fault, investigation and plan in the web app, before/after depth, verify
./teardown.sh                   # deletes the agent space and the stack this demo created, then proves nothing is left
```

The steps `run.sh` walks through, each also runnable on its own:

| Step | Command | You see |
|---|---|---|
| 1. Healthy | `scripts/show_queue_depth.sh before` | `[before] orders queue 0 DLQ 0 alarm OK` |
| 2. Break it | `scripts/inject_fault.sh` | `RECIPE_VERSION=v3-untested`, 5 orders, DLQ climbs to 5, alarm goes to `ALARM` |
| 3. Investigate | web app, prompt 1 in [prompts.md](prompts.md) | Root cause: the unknown recipe version |
| 4. Plan, stage by stage | **Mitigation plan** tab > **Start mitigation in chat** | An approval card per stage. A manual-step card for the Lambda fix. The agent-run DLQ redrive |
| 5. Before / after | `scripts/show_queue_depth.sh` | DLQ above 0 after the fault, 0 after the plan |
| Pass/fail | `./verify.sh` | Exit 0 only if the DLQ was above 0 after the fault and is 0 now |
| Reset | `scripts/restore.sh` | Good recipe back, DLQ purged with your credentials |

Presenter guide: [demo-script.md](demo-script.md).

## Prerequisites

* AWS CLI v2 and [uv](https://docs.astral.sh/uv/getting-started/installation/) (`brew install uv` or `pipx install uv`; other methods on that page). The Ops Agent calls use boto3 1.44.20, pinned in `pyproject.toml`, so an AWS CLI without `devops-agent` commands still works. (AWS CLI 2.33.6 has none; the API model is `devops-agent` 2026-01-01 in botocore 1.44.20.)
* A Region where Ops Agent runs: US East (N. Virginia), US West (Oregon), Asia Pacific (Sydney), Asia Pacific (Tokyo), Europe (Frankfurt), Europe (Ireland). The default is `us-west-2`.
* An account whose agent space does **not** get its accounts from AWS Organizations. With Organizations, every AWS change in a plan becomes a manual step.

## Directed actions are layered opt-in

Nothing changes your account unless every layer says yes. `setup.sh` sets the first three; you supply the fourth on stage.

| Layer | How this demo sets it | API |
|---|---|---|
| 1. Agent space preference | `elevatedActionsEnabled=true` (off by default; must be on before the role can be registered) | `CreateAgentSpace` / `UpdateAgentSpace` `preferences` |
| 2. Elevated role per account | `r080-elevated-role`, trust `aidevops.amazonaws.com` for `sts:AssumeRole`, `sts:SetSourceIdentity`, `sts:TagSession` with `aws:SourceAccount` and `aws:SourceArn` conditions | `AssociateService` `configuration.aws.agentElevatedRoleArn`; status must be `valid` |
| 3. Role ceiling | Only the SQS redrive actions on this DLQ plus `sqs:SendMessage` on the orders queue | IAM inline policy |
| 4. Per-stage approval | **Allow** on each stage card in web app chat. Cards expire after 30 minutes | Web app chat |

On top of these, the agent refuses delete-class operations, permissions-boundary changes and anything that needs `iam:PassRole`, whatever the role allows. Each approved action is in CloudTrail with a source identity naming the approving operator.

## What gets created

`infra/workload.yaml` (one CloudFormation stack, `r080-ops-agent-demo`):

| Resource | Name | Notes |
|---|---|---|
| SQS queue | `r080-potion-orders` | SSE-SQS, redrive to the DLQ after 1 receive. A queue policy on both queues denies requests without TLS |
| SQS queue | `r080-potion-orders-dlq` | the DLQ, 14-day retention (longer than the source queue's 4 days) |
| Lambda (python3.13) | `r080-potion-brewer` | fails when `RECIPE_VERSION` is not `v1` or `v2` |
| Log group | `/aws/lambda/r080-potion-brewer` | 1-day retention |
| CloudWatch alarm | `r080-potion-orders-dlq-not-empty` | DLQ `ApproximateNumberOfMessagesVisible` > 0 for 1 minute |
| IAM roles | `r080-consumer-role`, `r080-agentspace-role` (`AIDevOpsAgentAccessPolicy`), `r080-webapp-role` (`AIDevOpsOperatorAppAccessPolicy`), `r080-elevated-role` (scoped inline policy) | trust policies use the confused-deputy conditions from the docs |

`src/r080/space.py` (boto3): agent space `r080-potion-space`, a monitor association for this account with the elevated role, and the web app with IAM sign-in. Nothing is public: no endpoints, no resource policies, no ingress rules.

## Cost

* Ops Agent: $0.0083 per agent-second ([pricing](https://aws.amazon.com/devops-agent/pricing/), fetched 2026-12-08). An 8-minute investigation is about $3.98; with about 2 minutes of plan chat, a run is about $5. Every rerun costs that again.
* Workload: SQS, Lambda, one alarm and logs for an hour cost well under $0.05.
* Left running: the alarm and an idle agent space. Run `./teardown.sh` after use.

## Least-privilege permissions for whoever runs the scripts

* `aidevops:CreateAgentSpace`, `aidevops:TagResource`, `aidevops:GetAgentSpace`, `aidevops:UpdateAgentSpace`, `aidevops:ListAgentSpaces`, `aidevops:DeleteAgentSpace`, `aidevops:AssociateService`, `aidevops:ListAssociations`, `aidevops:EnableOperatorApp`, `aidevops:GetOperatorApp` on `arn:aws:aidevops:<region>:<account>:agentspace/*`
* `iam:PassRole` on the `r080-*` roles with `iam:PassedToService` = `aidevops.amazonaws.com` (for `AssociateService` and `EnableOperatorApp`), and on `r080-consumer-role` for Lambda
* `cloudformation:CreateStack`, `UpdateStack`, `DeleteStack`, `DescribeStacks`, `CreateChangeSet`, `ExecuteChangeSet`, `DescribeChangeSet`, `ListStacks` on `r080-*` stacks
* `iam:CreateRole`, `DeleteRole`, `GetRole`, `TagRole`, `AttachRolePolicy`, `DetachRolePolicy`, `PutRolePolicy`, `DeleteRolePolicy`, `ListRoles` on `role/r080-*`
* `sqs:CreateQueue`, `DeleteQueue`, `GetQueueUrl`, `GetQueueAttributes`, `SetQueueAttributes`, `TagQueue`, `SendMessage`, `PurgeQueue`, `ListQueues` on `r080-*` queues
* `lambda:CreateFunction`, `DeleteFunction`, `GetFunction`, `UpdateFunctionConfiguration`, `GetFunctionConfiguration`, `TagResource`, `CreateEventSourceMapping`, `DeleteEventSourceMapping`, `GetEventSourceMapping`, `ListFunctions`
* `cloudwatch:PutMetricAlarm`, `DeleteAlarms`, `DescribeAlarms`, `TagResource`; `logs:CreateLogGroup`, `PutRetentionPolicy`, `DeleteLogGroup`, `DescribeLogGroups`, `TagResource` (the stack tag `demo=<prefix>` is propagated to the alarm and the log group)
* `sts:GetCallerIdentity`

UNVERIFIED: this list was not tested as the only policy of a live run.

The CDK bootstrap permissions in the plan are not needed: this demo uses plain CloudFormation.

## Teardown

`./teardown.sh` removes what `./setup.sh` created, and only that.

* The stack is deleted only if it carries the tag `demo=<prefix>` that `setup.sh` sets. The agent space is deleted only if it carries `demo=r080`. A stack or agent space with the same name and no tag was not created by this demo: teardown reports it and leaves it alone. `setup.sh` applies the same check, so it never updates a stack it did not create.
* `stack_name`, `agent_space_name` and `prefix` in `config.yaml` must match `^r080[a-z0-9-]{0,40}$`. Any other value stops the script before it calls AWS.
* `./teardown.sh --check` is read-only: it lists what exists and deletes nothing, even if you add `--yes`. `./teardown.sh --all --yes` deletes without a prompt, for scripted cleanup. An option it does not know exits with status 2 before any AWS call.
* After the delete it checks each resource by its exact name (stack, both queues, function, four roles, alarm, log group, agent space), removes the Lambda log group by full name if Lambda recreated it, and removes `.state/`. It reports the Resource Explorer service-linked role, which may predate the demo, and does not delete it. Run without `--all`, it exits non-zero if anything this demo created is still there. A prefix listing of other `r080*` resources is printed for information and never deleted.

## Things to know

* **Whoever can send to the orders queue can influence what the agent reads.** The consumer's logs feed the investigation and the plan. The consumer logs only the message ID on failure, but keep `sqs:SendMessage` on the queue limited, and read every agent-written command before you run it.
* **Demo-only queue settings.** `maxReceiveCount: 1` and a 30-second visibility timeout send a failed order to the DLQ at once. In production use `maxReceiveCount` of 5 or more and a visibility timeout of at least 6 times the function timeout.
* **Fixed IAM role names.** The roles are named `<prefix>-*`, so a second stack in the same account needs a new `prefix` as well as a new `stack_name`.

UNVERIFIED items (not checked against a live run):

* **The ownership-checked teardown.** The tag checks in `teardown.sh`, `setup.sh` and `src/r080/space.py` were tested with stubbed CLI and SDK clients (`tests/test_space.py` and shell scenarios), not against a live account. The live run above used the earlier teardown.
* **What plan the agent writes.** Agent runs vary. The demo expects two stages (fix the consumer, then redrive the DLQ) and nudges with prompt 2 if needed. The order matters: a redrive before the fix sends the orders straight back to the DLQ. The plan's checks should catch that, but this was not observed. Sources: [Running a mitigation plan](https://docs.aws.amazon.com/devopsagent/latest/userguide/mitigation-plans-running-a-mitigation-plan.html), fetched 2026-12-08.
* **The manual step.** The docs say a change the agent is not allowed to make becomes a manual-step card with the AWS CLI command. That `lambda:UpdateFunctionConfiguration` outside the elevated role produces this card, rather than an access-denied stage failure, was not observed. Same source.
* **Whether the agent picks `sqs:StartMessageMoveTask`.** It is in the role's ceiling, but the session policy is built only from the agent's curated list of supported actions. Check **Configuration > Agent Actions > View Supported Actions** in the console. Source: [Working with directed actions](https://docs.aws.amazon.com/devopsagent/latest/userguide/working-with-devops-agent-working-with-directed-actions.html), fetched 2026-12-08.
* **`GetOperatorApp` before the web app is enabled.** The code treats both a `ResourceNotFoundException` and a response with no URL as "not enabled". Which one the service returns was not observed.
* **CloudFormation or CDK for the agent space.** The docs show `AgentElevatedRoleArn` on `AWS::DevOpsAgent::Association`. The demo uses the boto3 API for the agent space instead, because its request shapes were confirmed in the botocore model and the CloudFormation property for `preferences` was not.
* **Alarm timing.** SQS publishes metrics once a minute, so the alarm can take a few minutes after the DLQ fills.

Verified (fetched 2026-12-08):

* API operations and shapes: botocore 1.44.20 `devops-agent` model, `CreateAgentSpace`/`UpdateAgentSpace` `preferences` (`elevatedActionsEnabled`), `AssociateService` `configuration.aws` (`assumableRoleArn`, `accountId`, `accountType=monitor`, `agentElevatedRoleArn`, `agentElevatedRoleArnStatus`), `EnableOperatorApp` (`authFlow=iam`, `operatorAppRoleArn`), `GetOperatorApp`, `ListAgentSpaces`, `ListAssociations`, `DeleteAgentSpace`.
* Roles and managed policies: [CLI onboarding guide](https://docs.aws.amazon.com/devopsagent/latest/userguide/getting-started-with-aws-devops-agent-cli-onboarding-guide.html) (`AIDevOpsAgentAccessPolicy`, `AIDevOpsOperatorAppAccessPolicy`, Regions) and [Working with directed actions](https://docs.aws.amazon.com/devopsagent/latest/userguide/working-with-devops-agent-working-with-directed-actions.html) (elevated role trust policy, layered opt-in, guardrails).
* IAM action names: [Service Authorization Reference, aidevops](https://docs.aws.amazon.com/service-authorization/latest/reference/list_awsdevopsagentservice.html).
* DLQ redrive permissions: [SQS DLQ redrive](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-configure-dead-letter-queue-redrive.html).
* `aws lambda wait function-updated-v2` and `aws cloudformation wait stack-delete-complete` exist in AWS CLI 2.33.6.

## Files

| File | Purpose |
|---|---|
| `setup.sh` | One command to set up (prerequisites, config.yaml, stack, agent space) |
| `run.sh` | The guided demo |
| `verify.sh` | The pass/fail check; exits non-zero on failure |
| `teardown.sh` | One command to tear down: ownership-tag check, `--check` (read-only), `--all --yes`, not-found proof |
| `scripts/inject_fault.sh`, `scripts/show_queue_depth.sh`, `scripts/restore.sh` | Fault, depth readings (logged to `.state/depth.log`), reset |
| `infra/workload.yaml` | Queue, DLQ, consumer, alarm and the four IAM roles |
| `src/r080/space.py` | Agent space with the directed-action layers (boto3) |
| `src/r080/verdict.py` | The Verification rule as code |
| `prompts.md` | What to type in the web app |
| `tests/` | `uv run pytest` with stubbed clients |

Offline checks: `uv run ruff format --check . && uv run ruff check . && uv run mypy src tests && uv run pytest -q`, and `bash -n` on every script.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
