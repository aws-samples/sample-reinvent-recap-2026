# R074 AWS Billing and Cost Management: AI cost governance

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r074-ai-cost-governance.mp4"><img src="video/r074-ai-cost-governance-poster.jpg" alt="Play the R074 video: AWS Billing and Cost Management: AI cost governance (66 s, no sound)" width="480"></a></p>

**Video:** [r074-ai-cost-governance.mp4](video/r074-ai-cost-governance.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Billing and Cost Management AI cost budgets; the audience sees a daily budget for Bedrock inference, a 20-request Bedrock burst, the budget's spend rising and the 100% alert arriving in an SQS inbox minutes later.
> * **Needs:** AWS CLI v2, python3. Emulator: Docker running. Live AWS: a signed-in AWS session and Bedrock model access for `model_id` in `config.example.yaml`.
> * **Run:** `./run.sh --emulator` rehearses the same budget, topic and queue locally with a SIMULATED alert. Live AWS: `./run.sh --real-aws` (asks first; the alert took about 8 minutes, the watch lasts up to 15). Region defaults to us-east-1 (`region` in `config.yaml`); override with `--region`.
> * **PASS looks like:** Emulator: `PASS Rehearsal done: the budget request, topic, queue, subscription and alert path all work. Run ./run.sh --real-aws for the live version.` Live AWS: `PASS The 100% alert arrived.`
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing. `./teardown.sh --emulator` cleans the Emulator copy (`./run.sh --emulator` already does this unless `--keep`).
> * **More:** [Run it](#run-it), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

AI cost governance adds three things to AWS Billing and Cost Management: an **AI cost dashboard** that shows spend on Amazon Bedrock, AWS Quick and Kiro by account, Region, service, model and IAM principal within minutes of usage; **AI cost budgets** (daily, weekly or monthly) with alerts; and, for Amazon Bedrock, the option to **block new requests** at the budget. User and group budgets are in preview. There is no additional cost.

This demo creates a small daily AI cost budget for Bedrock token-priced inference, sends a burst of Bedrock requests, and watches the budget's spend climb and its alert arrive minutes later, instead of on next month's bill.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| AWS Emulator | `./run.sh --emulator` | Docker (signed in) | The same budget request, SNS topic and SQS inbox created locally, and a SIMULATED alert carried through them. No account, $0 |
| Real AWS | `./run.sh --real-aws` | AWS sign-in, Bedrock access to Claude Haiku 4.5 | A budget set just above today's AI spend, a 20-request Bedrock burst, the budget's spend rising, and the real 100% alert |

## Run it

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R074-ai-cost-governance
./run.sh --emulator           # rehearse, no account
aws sso login                 # or however you sign in
./run.sh --real-aws           # asks before creating anything
./teardown.sh                 # removes the budget, topic and queue
./teardown.sh --check         # read-only: lists what exists (real AWS, Emulator, local files)
./teardown.sh --all --yes     # removes everything in every mode, including the Emulator
```

What a real run looked like on 7 December 2026 (us-east-1):

```
  today so far: USD 0.143, so the budget is now USD 0.19 (alerts at 50% and 100% of that)
Requests succeeded:  20 of 20
Tokens:              560 input, 11,347 output
Estimated spend:     USD 0.0573
==> Watching r074-ai-daily-bedrock for up to 15 minutes (spend refreshes every few minutes)
  22:58:30  spend today: USD 0.143 of 0.19
  23:06:04  BUDGET ALERT threshold $0.19 (about 100% of the budget) crossed; AI cost now $0.19.
PASS The 100% alert arrived.
```

The burst was counted and the 100% alert reached the SQS inbox about 8 minutes after the requests. In an earlier run the budget's spend rose from USD 0.085 to 0.143 over 7 to 12 minutes, which matches the burst's estimate of USD 0.058.

## How it works

| Piece | Created by | Why |
|---|---|---|
| SNS topic `r074-ai-budget-alerts` | `deploy.sh` | AWS Budgets posts each alert to it as it fires. Its policy lets only `budgets.amazonaws.com` publish, for this account |
| SQS queue `r074-ai-budget-alerts-inbox` | `deploy.sh` | Subscribed to the topic, so `watch.sh` can show the alert arriving. Optional email subscription with `alert_email` |
| AI cost budget `r074-ai-daily-bedrock` | `deploy.sh` | A DAILY budget with alerts at 50% and 100%, delivered to the topic |

The budget is created with the AWS Budgets `CreateBudget` API. The request shape AWS accepts for an AI cost budget, verified against AWS while building this demo:

```json
{"BudgetName": "r074-ai-daily-bedrock", "BudgetType": "COST", "TimeUnit": "DAILY",
 "BudgetLimit": {"Amount": "0.05", "Unit": "USD"},
 "Metrics": ["PublicOnDemandCost"],
 "FilterExpression": {"And": [
   {"Dimensions": {"Key": "RECORD_TYPE", "Values": ["Usage"], "MatchOptions": ["CONTAINS"]}},
   {"Dimensions": {"Key": "USAGE_TYPE_GROUP", "Values": ["Bedrock: Inference Model (Token)"], "MatchOptions": ["EQUALS"]}}]}}
```

The metric (`PublicOnDemandCost` or `EstimatedContractedCost`) is what makes it an AI cost budget. AWS requires exactly one `RECORD_TYPE` clause (`CONTAINS Usage`) in the top-level `And`, and a `USAGE_TYPE_GROUP` clause with one or more of `Bedrock: Inference Model (Token)`, `Quick: Agent Hour Consumption` and `Kiro: Credit Pooling Consumption`. To narrow to models, add `ProductAttributes` clauses (keys `provider`, `model`, `feature`, `inferenceType`).

`deploy.sh --above-current` (used by `run.sh --real-aws`) reads today's AI spend from the new budget and raises its amount to that plus `budget_usd`. Any AI spend earlier today counts toward a daily budget, so without this the alerts can fire before the burst does anything. Changing the amount is the one edit AI cost budgets allow after creation.

Deployment is plain AWS CLI in `deploy.sh`, because AI cost budgets are created through the Budgets API; `teardown.sh` deletes everything.

## Cost and permissions

* **Cost:** the Bedrock burst, about USD 0.06 per run with Claude Haiku 4.5 (20 requests of about 600 output tokens; check the [Bedrock pricing page](https://aws.amazon.com/bedrock/pricing/)). The AI cost budget, SNS and SQS usage here cost nothing. Emulator mode is $0. Before the burst, `load.sh` prints the account, Region, model and a cost ceiling and asks first (skip the question with `--yes`). It refuses more than 200 requests unless you add `--force`.
* **Permissions** (taken from the calls the scripts make; not yet tested with a least-privilege role):
  * `budgets:ModifyBudget` (create, update, delete), `budgets:ViewBudget`, `budgets:TagResource` (needed because the budget is created with tags), `budgets:ListTagsForResource` on `arn:aws:budgets::<account>:budget/r074-ai-*`
  * `sns:CreateTopic`, `sns:SetTopicAttributes`, `sns:Subscribe`, `sns:ListTopics`, `sns:ListTagsForResource`, `sns:DeleteTopic`, `sns:TagResource`, and `sns:Publish` (only the Emulator rehearsal publishes; AWS Budgets publishes for you on real AWS)
  * `sqs:CreateQueue`, `sqs:GetQueueAttributes`, `sqs:SetQueueAttributes`, `sqs:GetQueueUrl`, `sqs:ListQueueTags`, `sqs:ReceiveMessage`, `sqs:DeleteMessage`, `sqs:DeleteQueue`, `sqs:TagQueue`
  * `bedrock:InvokeModel` on the `global.` inference profile you use AND on the foundation-model ARNs it routes to (`arn:aws:bedrock:*::foundation-model/<model>`)
  * `sts:GetCallerIdentity`
* **Topic and queue security:** both policies deny any request that does not use TLS (`aws:SecureTransport` is `false`). The queue uses SSE-SQS. The topic is not encrypted, because AWS Budgets cannot publish to a topic encrypted with the AWS managed SNS key. To encrypt it, use a customer managed KMS key whose key policy grants `budgets.amazonaws.com` the statement given in "To enable compatibility between AWS Budgets and encrypted Amazon SNS topics" (see [Creating an Amazon SNS topic for budget notifications](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-sns-policy.html)). The queue has no dead-letter queue; the demo reads and deletes each alert within minutes.

## Things to know

* **Timing:** AWS says AI spend reaches the budget in about 5 minutes. In testing, a burst was fully counted 7 to 12 minutes after it ran, and the alert arrived as soon as the counted spend crossed the threshold. Plan the stage flow with that gap (talk through the dashboard while you wait).
* **Alert wording:** AI cost budget alerts state thresholds in dollars ("greater than $0.05 for the current day"). `parse_alerts.py` turns them into one line each.
* **One alert per threshold per period:** a threshold that already fired today does not fire again today.
* **What counts:** only Bedrock token-priced inference sent to the Bedrock Runtime endpoint (plus Kiro credit pooling and Quick agent hours, if selected). Provisioned Throughput, batch inference and Guardrails are not included.
* **Blocking:** an AI cost budget that covers only Bedrock with all models and no other filters can block new Bedrock requests at 100% using service control policies. That needs an AWS Organizations management account; this demo describes it but does not turn it on.
* **The dashboard** is in the Billing and Cost Management console under AI cost dashboard. There is no public API for its views, so the demo uses the budget's own spend figure (`DescribeBudget`) on screen.
* **Emulator:** the Emulator accepts the same budget request and runs the topic, queue and subscription, but it has no billing data, so it never reports spend; the rehearsal sends a SIMULATED alert instead.

## Files

| File | What it does |
|---|---|
| `run.sh` | `--emulator` rehearsal or `--real-aws` live demo |
| `deploy.sh` | SNS topic, SQS inbox, AI cost budget; `--above-current` |
| `load.sh [N]` | N Bedrock Converse requests (default 20), with token counts and an estimate |
| `watch.sh [MINUTES]` | Budget spend and alerts as they arrive |
| `parse_alerts.py` | One-line summary of each budget alert |
| `teardown.sh` | Deletes the budget, queue and topic, but only those tagged `demo=ai-cost-budget-alerts` (`deploy.sh` sets the tag and refuses to reuse an untagged resource with the same name) |
| `lib.sh` | Shared settings and the budget request |
| `lib/common.sh` | Logging, config reading and teardown message helpers |
| `emulator/` | Starts and stops the AWS Emulator for `--emulator`. The Docker image verifies the package signature before it installs the package |
| `demo-script.md` | Presenter guide |
| `tests/` | Offline checks |

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
