# R080 AWS Ops Agent directed mitigation plans: demo script

**Length:** 8 minutes live (30 minutes setup beforehand)   **Audience:** SRE and ops teams, platform engineers, security reviewers   **Format:** live demo / booth / workshop

Status: built, but the live run has not been verified yet (see README, Things to know). Rehearse the full flow once before presenting.

## The point (say this first)

"Ops Agent doesn't only tell you what broke. It writes a plan to fix it, then waits for your OK on every stage. Each change runs under a role limited to that one operation, and anything the role doesn't allow comes back to you as a CLI command."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity --profile YOUR_PROFILE` | Your account ID |
| Ops Agent Region | `grep region config.yaml` | One of us-east-1, us-west-2, ap-southeast-2, ap-northeast-1, eu-central-1, eu-west-1 |
| Agent space ready | `uv run python -m r080.space status --name r080-potion-space --region us-west-2` (with `PYTHONPATH=src`) | `elevatedActionsEnabled True`, `elevated role status valid`, a web app URL |
| Tools | `aws --version`, `uv --version` | AWS CLI v2, uv installed |
| Docker | not needed | |

### Setup (do this 30 minutes before, not on stage)

1. `export AWS_PROFILE=YOUR_PROFILE` then `./setup.sh`. It ends with `PASS Setup done.` and prints `[before] orders queue 0 DLQ 0 alarm OK`.
2. Open the web app URL from the setup output (or the Ops Agent console > `r080-potion-space` > Operator access) and sign in.
3. In the console, **Configuration > Agent Actions > View Supported Actions**: check that SQS message move tasks are listed.
4. Optional dry run: `scripts/inject_fault.sh`, then `scripts/restore.sh --yes`. A full rehearsal costs about $5 of agent time.

### Screen layout

Left: terminal at large font in the demo folder. Right: the Ops Agent web app. Second terminal tab for the manual step.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Ever been paged for a DLQ at 3am, and the fix is two commands you have to look up?" | `scripts/show_queue_depth.sh before` | `orders queue 0 DLQ 0 alarm OK` |
| 0:30 | Break it | "Someone deployed recipe v3. Nobody tested v3." | `scripts/inject_fault.sh` | 5 potion orders, DLQ climbs to 5, `[after-fault] ... DLQ 5`, alarm `ALARM` |
| 2:00 | Investigate | "I give it the alarm and nothing else." | prompt 1 from prompts.md | Root cause: `RECIPE_VERSION=v3-untested` |
| 3:30 | The plan | "Stages, checks before and after, and which steps can't be undone." | **Mitigation plan** tab > **Start mitigation in chat** | Overview of stages |
| 4:30 | Manual step | "Its role can't touch Lambda. So it hands me the exact command." | run the card's `aws lambda update-function-configuration ...` in tab 2, then **Mark as done** | Stage continues; step shows **Done by operator** |
| 5:30 | Approve redrive | "This one it may do. Only on this queue, only after I say so." | **Allow** on the redrive stage | Pre-checks, `StartMessageMoveTask`, verification checks |
| 7:00 | Confirm | "Trust, then verify." | prompt 4, then `./verify.sh` | Agent summary; `PASS DLQ depth after the fault: 5`, `PASS DLQ depth now: 0` |
| 7:45 | Land small | "The agent reminded me to fix my IaC too. It's more organised than I am." | | |

## Talking points

* Four layers must all say yes: the agent space preference, a registered elevated role, that role's policy, and your Allow on each stage.
* The elevated role is a ceiling, not a standing grant. Each approved action gets credentials scoped to that operation and resource for a short window.
* The agent refuses deletes, permissions-boundary changes and anything needing `iam:PassRole`, whatever the role allows.
* CloudTrail records the approving operator as the source identity of every directed action.
* Plan to know: approval cards expire after 30 minutes; agent spaces fed by AWS Organizations get manual steps only; six Regions today.

## Reset between runs

```bash
scripts/restore.sh --yes        # RECIPE_VERSION=v2, DLQ purged, depth log cleared
```

Start a new investigation for the next run. Each run costs about $5 of agent time.

## Teardown (after the event)

```bash
./teardown.sh --yes
```

It prints `gone` for every resource and `PASS Teardown complete.` Left running: an idle agent space and one alarm; cost is mainly agent time per run.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| Chat says "This action is not available in this agent space" | Directed actions off | `uv run python -m r080.space up ...` again (`./setup.sh` is idempotent) |
| Stage fails: couldn't use the elevated role | Role not `valid` | `./verify.sh` prints the status; rerun `./setup.sh` |
| Access denied on a step | The change is outside the role on purpose | Run it yourself, **Mark as done** |
| DLQ refills after the redrive | Redrive ran before the consumer fix | Fix `RECIPE_VERSION`, ask the agent to run the redrive stage again |
| No **Mitigation plan** tab | Plan still building | Wait a few minutes or choose **Generate mitigation plan** on the **Root cause** tab |
| Alarm stays OK | SQS metrics lag | Start the investigation anyway; the DLQ has the messages |

## Questions you may get

* *Can it delete things?* No. Delete-class operations are refused even if the role allows them. [Working with directed actions](https://docs.aws.amazon.com/devopsagent/latest/userguide/working-with-devops-agent-working-with-directed-actions.html)
* *Can I approve from Slack or my own tool?* The API flow is `SendMessage`, `UpdateApprovalAction`, then `SendMessage` again; mitigation plan stages are approved in web app chat.
* *What does it cost?* $0.0083 per agent-second. [Pricing](https://aws.amazon.com/devops-agent/pricing/)
