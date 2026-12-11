# R080 prompts for the Ops Agent web app

Paste these in order. Names assume the default `prefix: r080`.

## 1. Investigate (web app, start an investigation)

```
CloudWatch alarm r080-potion-orders-dlq-not-empty is in ALARM in us-west-2.
Potion orders are landing in the dead-letter queue r080-potion-orders-dlq instead of
being brewed by the Lambda function r080-potion-brewer. Find the root cause.
```

Expected root cause: the function's `RECIPE_VERSION` environment variable was changed to
`v3-untested`, and the function raises `Unknown recipe version` for every order.

## 2. Create the mitigation plan

The plan appears on the **Mitigation plan** tab a few minutes after the root cause. If it does not,
choose **Generate mitigation plan** on the **Root cause** tab. Then choose **Start mitigation in chat**
and send the prefilled message. If the plan does not include both changes, ask in chat:

```
Create a mitigation plan with two stages: first set RECIPE_VERSION back to v2 on
r080-potion-brewer, then redrive the messages in r080-potion-orders-dlq back to
r080-potion-orders. Include checks before and after each stage.
```

## 3. Approve each stage

* Read each approval card: its checks, its actions, and which actions can't be rolled back. Choose **Allow**.
* The consumer fix (`lambda update-function-configuration`) is outside the elevated role, so the agent
  shows a **manual step** card with the AWS CLI command. Run it yourself in a second terminal, then
  choose **Mark as done**.
* The redrive (`sqs start-message-move-task`) runs under the elevated role. After it, choose
  **Run next stage** or wait for the summary.

## 4. Confirm the fix

```
Confirm the fix: is r080-potion-orders-dlq empty, are new orders being brewed,
and is the alarm back to OK?
```

Then run `./verify.sh` in the terminal.
