# R044 console walkthrough: fleet total to the one span

Every figure in this view is an **estimate** at public AWS price-list rates. It applies no discounts, it is not an invoice, and it is not reconciled to your bill ([How cost estimates are calculated](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-how-agent-cost-is-calculated.html)). A missing figure shows as a dash, never as `$0`.

Before you start, have the session ids that `./run.sh` printed at the end (`r044-small-...`, `r044-research-...`, `r044-tool-...`).

Timing: model cost shows within minutes. Runtime compute and Code Interpreter cost arrive 15 to 35 minutes after a session ends, because they are written when the machine stops. The harness uses a 60-second idle timeout so that happens soon after the last turn.

## 1. Fleet total

1. Open the [AgentCore console](https://console.aws.amazon.com/bedrock-agentcore) in the demo's Region (us-west-2 by default) and choose **Observability** in the left navigation.
2. Set **Date range** to **Last 3 hours** (the default is **Last 7 days**).
3. Read **Total cost**, **Total token cost** and **Avg cost / session** at the top.

Say: "This is everything priced in this account and Region. Not the bill. An estimate, span by span."

## 2. One agent

1. Choose the **Cost** tab. The **Estimated cost ($)** panel opens.
2. In **Cost by agent**, find the harness (`r044_cost_harness`, shown with its runtime suffix). The list is ordered highest first.
3. Set the **Cost view** toggle to **By resource type**. Expand **Inference**, **Runtime** and **Code interpreter tool**.

Say: "Inference is the big line. The Code Interpreter is its own line, because only one session used it."

## 3. One session

1. Use the **Agent** selector to scope the page to `r044_cost_harness`.
2. Choose the **Sessions** view and sort by **Total cost**.
3. Find the three session ids. Expected order, highest first: `r044-research-...` (two long turns) or `r044-tool-...` (a tool loop plus Code Interpreter time), then `r044-small-...` last.
4. If you ran with Amazon Ergo access, compare `r044-research-ergo-...` with turn 1 of `r044-research-...`: same prompt, different model price.

There is no separate session page. The session's figure is its **Total cost** in this list.

## 4. One trace

1. Choose the `r044-research-...` **Session ID**. The view switches to **Traces**, with a `Session = <id>` filter token.
2. Sort the traces by **Total cost**. Each trace is one turn. Turn 2 should cost more than turn 1 because the whole conversation is sent again.

## 5. One span

1. Choose a **Trace ID**. The trace details panel lists the spans.
2. Select the costliest span. Read its model, input and output tokens, latency and cost.
3. Repeat on `r044-tool-...`: the trace has several model-call spans (the tool loop) and a Code Interpreter span.

Say: "That's the line item. One model call, this many input tokens, this many cents. Not one account-level token bill."

## 6. Cost metrics and the alarm

1. Back on **Overview**, in **Trends and distribution**, choose **Manage**. In **Agent metrics**, check that `r044_cost_harness` shows as enabled. (`setup.sh` asks you to enable it; there is no API.)
2. Open the [CloudWatch console](https://console.aws.amazon.com/cloudwatch) > **Alarms** > `r044-estimated-agent-cost`. Its metric is `AgentCore/CostGovernance` `EstimatedCostTotal` (`Currency=USD`). After the sessions, the graph shows datapoints and the state may go to **In alarm** at the low $0.01 threshold.

You cannot alarm on one session: a session happens once, so there is nothing to keep watching ([Publish cost as CloudWatch metrics](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-turn-on-cost-metrics.html)).

Source for every console label on this page: [See your first agent cost](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-see-your-first-agent-cost.html) and [Investigate an agent session's cost](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-see-what-one-session-cost.html), fetched 2026-12-08. The labels were not checked against the live console for this demo (UNVERIFIED).
