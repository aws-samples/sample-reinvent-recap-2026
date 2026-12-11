# R044 AgentCore cost visibility: demo script

**Length:** 8 minutes live (20 minutes setup beforehand, plus 15 minutes for cost to arrive)   **Audience:** application developers, platform and FinOps teams   **Format:** live demo, self-serve

## The point (say this first)

"Your Bedrock bill tells you how many tokens the account used. It does not tell you which agent, which conversation, or which step. AgentCore now puts an estimated dollar figure on every span. I ran one agent through three conversations. Let's find out which one was expensive, and which single call made it expensive."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity --profile YOUR_PROFILE` | Your account |
| Preview Region | `echo $AWS_REGION` | `us-west-2`, `us-east-1` or `us-east-2` |
| Transaction Search on | `aws xray get-trace-segment-destination` | `CloudWatchLogs` and `ACTIVE`. If not, turn it on in the CloudWatch console (Application Signals (APM) > Transaction search). It is an account setting; the demo does not change it. |
| CDK bootstrap | `aws cloudformation describe-stacks --stack-name CDKToolkit` | a stack, no error |
| Tools | `uv --version`, `aws --version`, `node --version` | uv; AWS CLI v2; Node 20+ |
| Docker | not needed | |

### Setup (at least 35 minutes before, not on stage)

1. `cd sample-reinvent-recap-2026/R044-agentcore-cost-visibility`
2. `export AWS_PROFILE=YOUR_PROFILE AWS_REGION=us-west-2`
3. `./setup.sh --yes`. It ends with `PASS Setup complete.` after about 6 minutes, then prints the console step.
4. **Console step:** AgentCore console > **Observability** > **Trends and distribution** > **Manage** > **Agent metrics** > select `r044_cost_harness` > **Enable**.
5. `./run.sh`. It ends with `PASS Sessions done.` and a table of session ids. Copy them into a text file.
6. Wait 15 minutes (Runtime and Code Interpreter cost arrive 15 to 35 minutes after a session ends), then `R044_WAIT_MINUTES=15 ./verify.sh`. It should end with `PASS Verify complete (API part).`

The demo shows sessions that ran before you went on stage. Cost appears with a delay, so you cannot run and read them in the same 8 minutes. Run `./run.sh` once on stage for the "it's just three calls" moment, and read the earlier sessions in the console.

### Screen layout

Left: a terminal, font size 18+. Right: a browser on the AgentCore console > Observability, Date range **Last 3 hours**. A second tab on CloudWatch > Alarms > `r044-estimated-agent-cost`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | The opening above. | | |
| 0:45 | The agent | "One managed harness. A default model, the Code Interpreter tool, no telemetry code. Cost attribution is automatic on the harness." | `uv run python src/harness_admin.py show` | `READY model global.anthropic.claude-sonnet-5-5` |
| 1:15 | Three sessions | "Tiny, chatty, and tool-heavy. Same agent." | `./run.sh` | three sessions stream, then the session id table |
| 2:30 | Fleet total | "Everything priced in this account and Region, as an estimate." | browser: Observability, **Total cost**, **Avg cost / session** | dollar figures with no dash |
| 3:15 | One agent | "Split by what it paid for." | **Cost** tab > **Cost by agent** > `r044_cost_harness`; toggle **By resource type** | **Inference** biggest, a **Code interpreter tool** line |
| 4:00 | One session | "Rank conversations by cost." | **Sessions** view, Agent = `r044_cost_harness`, sort **Total cost** | the three earlier ids with figures; `small` cheapest |
| 5:00 | One trace | "Each turn is a trace. Turn 2 resends turn 1, so it costs more." | choose the `r044-research-...` Session ID; sort traces by **Total cost** | two traces, turn 2 higher |
| 5:45 | The span | "Here is the line item: one model call, its tokens, its cost." | choose a Trace ID > select the costliest span | model, input/output tokens, latency, cost |
| 6:30 | Same numbers by API | "The figures live on the spans, so a query can read them too." | `./run.sh --report` | a cost per session and its costliest span |
| 7:00 | The alarm | "You can't alarm on one session; it never repeats. You alarm on the agent or the total." | CloudWatch tab: `r044-estimated-agent-cost` | `AgentCore/CostGovernance EstimatedCostTotal` with datapoints |
| 7:30 | Land small | "It's an estimate at list price, not your invoice, and a dash means 'not priced', never $0. Now you try: add `baggage=\"aws.tenant.id=guild-a\"` to the invoke and filter by tenant." | | |

## Talking points

* **So what:** a dollar estimate for one session, and the span that caused it, instead of one account-level token bill.
* **Use case:** a support agent gets 30% more expensive this week. Sort sessions by cost, open the top one, find the retrieval call that pulled ten times the context.
* **Plan for:** Public Preview in us-west-2, us-east-1 and us-east-2. Transaction Search must be on. Cost counts only work run after setup. Model cost lands within minutes; compute 15 to 35 minutes after a session ends. Cost metrics are a per-agent console toggle with their own CloudWatch charges. The estimate uses public prices, no discounts.

## Reset between runs

Nothing to reset. Each `./run.sh` makes new session ids and overwrites `.last_run.json`. Older sessions stay in the console with their frozen figures, which is handy for a before-and-after.

## Teardown (after the event)

```bash
./teardown.sh --yes
```

It destroys the CDK stack (alarm and topic), deletes the harness (waits), the role and r044 log groups, then prints a sweep that must show `none` six times. Then turn off cost metrics in the console: Observability > Trends and distribution > Manage > Agent metrics > **Disable**. Cost if left running: the alarm is cents per month; the harness costs nothing idle; the cost metrics cost $0.30 per metric-month while published.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `setup.sh` stops at Transaction Search | it is off in this account and Region | Turn it on in the CloudWatch console; status can stay `PENDING` for 5+ minutes |
| A session shows a dash | not priced yet, or it ran before setup | Wait (compute arrives 15 to 35 minutes late); run a new session |
| `verify.sh`: no datapoints | the console toggle is off, or no spans since it was turned on | Enable cost metrics, then `./run.sh` again; metrics have no backfill |
| `cost_report.py` finds no spans but the console shows cost | Logs Insights field names differ (UNVERIFIED) | Trust the console; open a span in `aws/spans` with Logs Insights and adjust `build_query` |
| `setup.sh`: inference profile not ACTIVE | the model id changed | `aws bedrock list-inference-profiles --region us-west-2`, set `default_model_id` in config.yaml |
| Ergo session skipped | Amazon Ergo is not listed for the account | Optional session; confirm the model is enabled in your account, see R041 |

## Questions you may get

* **Does it match my bill?** No. Public list prices, no discounts or credits, not reconciled to the invoice. [How cost estimates are calculated](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-how-agent-cost-is-calculated.html)
* **Does pricing slow the agent?** No. It is computed in the background and never blocks a call. Same page.
* **My agent is not on AgentCore.** Self-hosted agents get model cost and the AgentCore tools they call by sending ADOT telemetry to X-Ray. [Choose your setup path](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-choose-your-setup-path.html)
* **Can I cap spend?** No. It shows and alarms; it does not block. [Coverage and limits](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-cost-coverage-by-primitive.html)
