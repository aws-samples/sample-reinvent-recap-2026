# R080 prompts

Short prompts keep agent time (and cost) down. Paste them into the Ops Agent web app chat, or send them with
`scripts/run_agent.sh chat "..."`.

## 1. Investigate (scripted)

`scripts/run_agent.sh investigate` starts the investigation with this title and description, the same
information an alarm-driven investigation gets:

> **r080-orders-dlq-not-empty: orders are landing in the dead-letter queue**
> CloudWatch alarm r080-orders-dlq-not-empty is in ALARM in us-east-1. Orders sent to the SQS queue
> r080-orders end up in its dead-letter queue r080-orders-dlq. The consumer is the Lambda function
> r080-orders-consumer. Find the root cause and propose a mitigation plan.

In the web app you can start the same investigation from **Investigations > Start investigation**.

## 2. Create the mitigation plan

The agent builds the plan in the background once it finds the root cause (a few minutes). If the
**Mitigation plan** tab stays empty, choose **Generate mitigation plan** on the **Root cause** tab, or ask:

> Create a mitigation plan for this investigation.

## 3. Run the plan, one stage at a time (web app)

On the **Mitigation plan** tab choose **Start mitigation in chat**, then send:

> Start the mitigation plan. Give a short overview of each stage and ask for my approval for the first stage.

Approve each stage card with **Allow**. Stage 1 has a manual step: copy the command from the card and read it.
The agent wrote it and you run it with your own credentials. Run it only if it sets `PAYMENT_MODE=live` on
`r080-orders-consumer` in this Region and nothing else; otherwise do not run it. Then choose **Mark as done**.
After each stage, choose **Run next stage**.

## 3b. The same fix as single directed actions (scripted, no web app)

If you run the manual step yourself (`aws lambda update-function-configuration --region us-east-1 ... PAYMENT_MODE=live`), you
can ask for the redrive in a script chat and approve it from the terminal:

> I already set PAYMENT_MODE=live on r080-orders-consumer myself. Now redrive the messages from the
> dead-letter queue r080-orders-dlq back to r080-orders with sqs:StartMessageMoveTask. Ask for my approval
> before you run it. Keep it short.

Then `scripts/run_agent.sh approve` (or `reject`).

## 4. Confirm the fix

> Confirm the fix in one or two sentences: has the move task finished, are both queues at 0, and did
> r080-orders-consumer process the orders without errors?

## Steering tips

* Name the resources (queue, DLQ, function) and the Region; the agent spends less time discovering them.
* Ask for "short" answers in chat. Chat time is billed per agent-second.
* If the agent proposes a change you do not want, reject the card and say what to do instead, for example
  "Redrive at 1 message per second" or "Don't purge the DLQ; redrive it".
