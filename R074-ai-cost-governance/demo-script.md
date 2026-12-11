# R074 AI cost governance: demo script

**Length:** 8 minutes live (spend takes 5 to 10 minutes to show, so start the burst early) plus 5 minutes setup   **Audience:** platform, FinOps and engineering leads; anyone rolling out Bedrock, Kiro or Quick   **Format:** live demo, booth (Emulator rehearsal only)

## The point (say this first)

"AI spend used to show up on the next bill. Now you can see it by model and by person within minutes, set a daily AI budget, get alerted, and for Bedrock, stop new spend at the limit."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS sign-in for the live part | `aws sts get-caller-identity` | Your account. Expired: `aws sso login` |
| Bedrock access to the model | `aws bedrock list-inference-profiles --region us-east-1 --query "inferenceProfileSummaries[?contains(inferenceProfileId,'haiku-4-5')].inferenceProfileId"` | Lists `global.anthropic.claude-haiku-4-5-...` (or set `model_id` in `config.yaml`) |
| Docker Desktop running and signed in (rehearsal only) | `docker ps` | A table, not a sign-in error |
| A clean terminal | `env \| grep AWS_` | Nothing pointing at `~/.aws/emulator` (scripts clear it too) |
| Billing console access | open Billing and Cost Management > AI cost dashboard | The dashboard loads |

### Setup (5 minutes before)

1. `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git && cd sample-reinvent-recap-2026/R074-ai-cost-governance`
2. `tests/run-tests.sh` ends with `All checks passed.`
3. Rehearse with no account: `./run.sh --emulator`. It ends with `Rehearsal done`.
4. Open the Billing and Cost Management console in a browser tab: **AI cost dashboard**, and a second tab on **Budgets > AI cost budgets**.

### Screen layout

Terminal on the right, console on the left (AI cost dashboard tab).

## The demo

| Time | Step | Say | Run / show | You should see |
|---|---|---|---|---|
| 0:00 | The point | The opening above. | | |
| 0:30 | Create the budget | "A daily AI budget for Bedrock, set a few cents above what this account has spent today, with alerts to a topic." | `./run.sh --real-aws` (answer `y`) | `created r074-ai-daily-bedrock`, then `today so far: USD x, so the budget is now USD y` |
| 1:30 | The burst | "Twenty requests to Claude Haiku 4.5. About six cents." | (runs automatically) | `Requests succeeded: 20 of 20`, tokens, estimate around USD 0.06 |
| 2:00 | Dashboard while it lands | "Spend lands here within minutes: by model, by IAM principal, by Region." | Console: AI cost dashboard, group by model, then IAM principal | Today's Bedrock spend by model; your role as a principal |
| 4:00 | The budget | "And the budget sees the same spend." | Console: Budgets > AI cost budgets > r074-ai-daily-bedrock | Amount used rising |
| 5:00 to 9:00 | The alert | "When spend crosses the line, the alert goes to the topic straight away. Here it lands in a queue the script is watching." | Terminal | `spend today: USD ...` lines, then `BUDGET ALERT threshold $y (about 100% of the budget) crossed` and `PASS The 100% alert arrived.` |
| then | Blocking | "With Organizations, the same budget can block new Bedrock requests at 100%, using service control policies." | Console: the budget's Alerts and blocking step (show, don't enable) | |
| then | Use cases | See talking points. | | |

If the alert is slow, keep talking: AWS says about 5 minutes; in testing it took 7 to 12. Run `./watch.sh 5` again if the watcher stops first.

## Talking points

* **The so what:** AI spend becomes visible and controllable the same day, by model and by person, rather than a surprise at month end.
* **Use cases, for example:** a daily Bedrock budget per team account with an alert to the team's chat; a monthly cap on Kiro credit pooling; finding which IAM role is driving a spike; blocking Bedrock in a sandbox account when its monthly budget is spent.
* **Things to know:** budgets cover token-priced Bedrock inference via the Runtime endpoint, Kiro credit pooling and Quick agent hours. User and group budgets are in preview and alert only. Blocking is for Bedrock, at the account level, and needs AWS Organizations. There is no additional cost.

## Reset between runs

`./teardown.sh --yes`, then `./run.sh --real-aws` again. A new budget recalculates today's spend, and `--above-current` sets it just above that, so each run starts clean. (A threshold that already fired today does not fire twice for the same budget, which is another reason to recreate it.)

## Teardown (after the event)

```bash
./teardown.sh        # deletes the budget, the SQS queue and the SNS topic
./teardown.sh --check        # read-only: lists what exists
./teardown.sh --all --yes    # removes everything in every mode (real AWS, Emulator, local files)
```

Cost of a run: about USD 0.06 of Bedrock usage. The budget, topic and queue cost nothing here.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `AI cost budget FilterExpression must include ...` | The request shape was edited | Restore `budget_json` in `lib.sh`; it is the shape AWS accepts |
| `AccessDeniedException` on Converse | No Bedrock access to the model | Use a model you have (`model_id` in `config.yaml`) |
| Spend stays at the starting value | Not counted yet | Wait; AWS says about 5 minutes, testing saw up to 12 |
| Alert arrives before the burst | Today's earlier AI spend already crossed the budget | Use `./run.sh --real-aws` (it uses `--above-current`), or `./teardown.sh` and redeploy |
| No alert after 15 minutes | The threshold fired earlier today for this budget | `./teardown.sh --yes` and run again |
| `Sign in to continue using Docker Desktop` (rehearsal) | Docker Desktop not signed in | Sign in and retry |

## Questions you may get

* **Can I create AI cost budgets with code?** Yes, with the Budgets `CreateBudget` API; the README shows the exact request.
* **Per person?** Yes, budgets for IAM Identity Center users, groups or IAM principals are in preview; they alert and don't block.
* **Does blocking cut off running requests?** It stops new Bedrock requests in the affected accounts by applying a service control policy; see "Blocking Amazon Bedrock usage with an AI budget" in the Billing docs.
