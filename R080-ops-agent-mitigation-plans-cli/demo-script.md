# R080 AWS Ops Agent directed mitigation plans: demo script

**Length:** 8 minutes live (about 15 minutes setup beforehand, including the investigation)   **Audience:** SRE and ops teams, platform engineers, security reviewers   **Format:** live demo / booth

## The point (say this first)

AWS Ops Agent doesn't just find the root cause, it writes a staged fix and runs it, one stage at a time, only after you approve. Each change runs under a role you scoped, limited to the one operation you approved, and the agent confirms the issue is fixed.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Region with Ops Agent | `./setup.sh --check` | `PASS ... CloudFormation type AWS::DevOpsAgent::AgentSpace is available` |
| AWS CLI with Ops Agent | `aws --version` | 2.43 or later |
| Web app sign-in | console > AWS Ops Agent > Agent Spaces > r080-ops-agent-space > Operator access | The web app opens |

### Setup (do this 15 minutes before, not on stage)

The investigation takes 5-8 minutes, so run it before the session and show its results live.

1. `./setup.sh --yes` (about 3 minutes, ends with `PASS setup finished`).
2. `scripts/inject_fault.sh` (3-4 minutes, ends with `orders-dlq: visible=12 ... alarm: ALARM`).
3. `scripts/run_agent.sh investigate` (5-8 minutes, prints the findings and the three stages).
4. `scripts/run_agent.sh webapp`, open the web app, open the investigation, leave it on the **Root cause** tab.

Agent time costs USD 0.0083 per second at list price (new customers have a 2-month free trial). A full run is 7-9 minutes of agent time, about USD 3.50-4.50 at list price. Keep chats short.

### Screen layout

Left: terminal, font 18+, in the demo folder, running `scripts/show_queue_depth.sh --watch` in a second pane. Right: the Ops Agent web app on the investigation.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | The incident | "Orders are piling up in a dead-letter queue and the alarm fired." | `scripts/show_queue_depth.sh` | `orders-dlq: visible=12`, `alarm: ALARM` |
| 0:45 | Root cause | "The agent read the alarm, metrics, logs and CloudTrail. Someone changed one setting by hand." | Web app: Root cause tab | Finding: PAYMENT_MODE switched to offline, drifting from the stack |
| 2:00 | The plan | "It wrote a plan in stages, each with checks before and after, and a rollback." | Web app: Mitigation plan tab (or `scripts/run_agent.sh plan`) | 3 stages; stage 1 marked manual |
| 3:00 | Guardrails | "Stage 1 is a change the agent won't make itself, so it hands me the exact command." | Start mitigation in chat > send > **Allow** stage 1 | Manual step card with the `aws lambda update-function-configuration` command |
| 4:00 | Manual step | "The agent wrote this command and I run it with my own credentials, so I read it first. It sets PAYMENT_MODE=live on r080-orders-consumer in this Region and nothing else, so I run it and mark it done." | Read the command. Paste it in the terminal only if it sets `PAYMENT_MODE=live` on `r080-orders-consumer` in this Region and nothing else; otherwise do not run it. Then **Mark as done** | Stage 1 verification passes |
| 5:00 | Agent runs stage 2 | "Now the agent does the redrive. Look at the card: one operation, these two queues, through my scoped role." | **Run next stage** > **Allow** | The watch pane shows the DLQ going to 0 |
| 6:30 | Confirm | "And it checks its own work." | Stage 3 runs, or `scripts/run_agent.sh chat "Confirm the fix in one or two sentences."` | Move task COMPLETED, both queues at 0, no errors |
| 7:15 | Audit | "Every call is attributed to the approval and the person who gave it." | `./verify.sh --cloudtrail` | `All checks passed.`, StartMessageMoveTask by `r080-DevOpsAgent-ElevatedAction/op...apr...` |

**Scripted alternative to the web app (stages 1-2):** run the manual command yourself, then `scripts/run_agent.sh chat "I already set PAYMENT_MODE=live on r080-orders-consumer. Redrive r080-orders-dlq back to r080-orders with sqs:StartMessageMoveTask. Ask for my approval first. Keep it short."`, show the printed approval request (operation and both queue ARNs, the elevated role) and run `scripts/run_agent.sh approve`. Plan stage cards themselves can only be approved in the web app chat.

**Agent runs vary.** The wording and the number of checks differ between runs, and stage 3 waits about 5 minutes after the redrive. If the agent proposes something else (a purge, a retry setting), reject the card and say "Redrive the DLQ, don't purge it". Name the queue, DLQ and function in prompts so it spends less time finding them.

## Talking points

* Three layers of opt-in: directed actions on the Agent Space, an elevated role per account, and an approval for every change.
* The elevated role is a ceiling, not a standing grant: each approved call gets a session scoped to that operation and resource.
* Some operations are always yours: deletes, permission boundaries, passing roles, and here a Lambda environment change. The plan turns them into manual steps with the command.
* Use case: an on-call engineer at 2 AM gets the root cause and a reviewed, staged fix, and approves it from chat instead of writing commands under pressure.
* Use case: security reviewers can see every agent change in CloudTrail, tied to the approval and the person who gave it.

## Reset between runs

```bash
scripts/restore.sh          # PAYMENT_MODE live, redrive anything left, wait for both queues to be empty
scripts/inject_fault.sh     # break it again
scripts/run_agent.sh investigate
```

Each investigation is a new billed run (7-9 minutes of agent time).

## Teardown (after the event)

```bash
./teardown.sh --all --yes
```

Deletes the stack (Agent Space with its investigations and chats, roles, queues, Lambda, alarm), the log group, `out/` and the chat helper venv. Left running, the demo costs nothing per hour: the agent bills only while it works.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `AccessDeniedException` on `devops-agent` calls | Wrong Region (your default profile Region is used) | Set `region:` in `config.yaml`; the scripts export it |
| Mitigation plan tab empty | Plan still building | Wait 2 minutes, or **Generate mitigation plan** on the Root cause tab |
| `run_agent.sh approve` exits 3 | It's a plan stage card | Approve it in the web app chat |
| "This action is not available in this agent space" | Directed actions off | `./verify.sh` shows `elevatedActionsEnabled`; re-run `./setup.sh` |
| Approval card expired | Not answered in 30 minutes | Ask the agent to run the stage again |
| Alarm still ALARM after the DLQ is empty | CloudWatch lag | Wait 3-5 minutes |

## Questions you may get

* **Can it delete things?** No, the agent refuses delete-class operations even if the role allows them. [Directed actions](https://docs.aws.amazon.com/devopsagent/latest/userguide/working-with-devops-agent-working-with-directed-actions.html)
* **Can I stop people approving plans?** Yes, deny `aidevops:UpdateApprovalAction` where `aidevops:ApprovalTarget` is `PLAN`. [Safety and auditing](https://docs.aws.amazon.com/devopsagent/latest/userguide/mitigation-plans-safety-and-auditing-for-mitigation-plans.html)
* **What does it cost?** USD 0.0083 per agent-second while it works, with a 2-month free trial for new customers and credits on paid Support plans. [Pricing](https://aws.amazon.com/devops-agent/pricing/)
