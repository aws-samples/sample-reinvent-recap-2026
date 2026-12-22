# R044 AgentCore cost visibility: what did this agent session cost?

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r044-agentcore-cost-visibility.mp4"><img src="video/r044-agentcore-cost-visibility-poster.jpg" alt="Play the R044 video: AgentCore cost visibility: what did this agent session cost? (65 s, no sound)" width="480"></a></p>

**Video:** [r044-agentcore-cost-visibility.mp4](video/r044-agentcore-cost-visibility.mp4), 65 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Amazon Bedrock AgentCore agent cost visibility (preview): three managed-harness sessions of different sizes, then an estimated cost per session, trace and span in AgentCore Observability, plus a CloudWatch alarm on that cost.
> * **Needs:** uv, AWS CLI v2, Node.js 22 or later, a signed-in AWS session in a CDK-bootstrapped account, CloudWatch Transaction Search turned on, Bedrock model access. Real AWS only, no Emulator mode.
> * **Run:** `./setup.sh` (about 6 minutes), the one console step, then `./run.sh` (three sessions, about 1 minute); 5 to 15 minutes later `./run.sh --report` prints cost per session. Region defaults to us-west-2; override with `export AWS_REGION=us-east-1` or `region` in `config.yaml` (there is no `--region` flag).
> * **PASS looks like:** `PASS Sessions done. Model cost shows within minutes; Runtime and Code Interpreter cost 15 to 35 minutes after each session ends.`, later `PASS Verify complete (API part). Console part: docs/console_walkthrough.md.` from `./verify.sh`.
> * **Teardown:** `./teardown.sh` removes what this demo created (this teardown has no `--check` flag). Then turn the console cost-metrics toggle off.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes), [The one console step](#the-one-console-step-there-is-no-api-for-it), [Cost](#cost), [Clean up](#clean-up)

Your Bedrock bill says "tokens: $X". It doesn't say which agent spent them, in which conversation, or on which step. This demo runs one AgentCore managed-harness agent through three sessions of different sizes, then follows the money from the fleet total down to the single span that cost the most.

Amazon Bedrock AgentCore agent cost visibility (Public Preview, 1 December 2026) puts an **estimated cost** on every span, trace, session and agent in AgentCore Observability, split by model inference, Runtime compute, Gateway, Memory, Browser, Code Interpreter and online evaluations. It can also publish cost as CloudWatch metrics so you can alarm on it ([What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/agentcore-agent-fleet-cost-visibility/), [overview](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-about-agent-cost-visibility.html)). On the managed harness, cost attribution needs no setup ([Managed harness](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-managed-harness.html)).

**Status: Verified on real AWS (us-west-2, 2026-12-08).** After the console cost-metrics toggle, the console showed a Total cost for all three sessions (research USD 0.0157 and 0.0140, tool USD 0.0055), the alarm `r044-estimated-agent-cost` existed with state OK, and `AgentCore/CostGovernance EstimatedCostTotal` had datapoints. Teardown left nothing named r044. Cost metrics count only sessions that run after the toggle is on.

Real AWS only. The AWS Emulator is not used: it computes no costs, and no Emulator API model covers this view.

**Pairs with:** [R041 AgentCore harness + Amazon Ergo](../R041-agentcore-harness-ergo/), which this demo's harness setup is based on.

## What you will see

```
=== Session small   r044-small-3f9c...
> In one sentence: silver or steel against a wraith, and why?
Silver: wraiths are spectres, and ...
    stop=end_turn  2.1 s  tokens in/out 95/38

=== Session research   r044-research-a1d0...   (two turns)
=== Session tool       r044-tool-77be...       tools code_interpreter

=== Sessions to look up in the AgentCore Observability console
  label          session id                                            tokens in/out  tools
  small          r044-small-3f9c...                                       95/38       -
  research       r044-research-a1d0...                                  1630/1210     -
  tool           r044-tool-77be...                                      4200/520      code_interpreter
```

Then, 5 to 15 minutes later, `./run.sh --report` (or `./verify.sh`) reads the same figures the console shows, by API:

```
  label           estimated cost  spans  costliest span
  small                $0.000xxx      1  chat ...
  research             $0.0xxxxx      2  chat ...
  tool                 $0.0xxxxx      4  chat ...
```

(Shapes, not measured values. The measured figures from the 2026-12-08 live run are in the status line at the top.) In the console you drill from **Total cost** to the agent, the session, the trace (one turn) and the span (one model or tool call). Step by step: [docs/console_walkthrough.md](docs/console_walkthrough.md).

## Run it in 5 minutes

Prerequisites:

* [uv](https://docs.astral.sh/uv/getting-started/installation/) (installs Python 3.12+ and the pinned packages), AWS CLI v2, Node.js 22 or later (for `npx aws-cdk@2.1149.0`).
* An account in **us-west-2, us-east-1 or us-east-2** (the preview Regions), CDK-bootstrapped (`cdk bootstrap aws://ACCOUNT_ID/us-west-2`).
* **CloudWatch Transaction Search turned on** in that account and Region. It is off by default and is an account-level setting, so this demo only checks it and never changes it. Check: `aws xray get-trace-segment-destination` must say `CloudWatchLogs` and `ACTIVE`. To turn it on: CloudWatch console > **Application Signals (APM)** > **Transaction search** > **Enable Transaction Search** ([doc](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-see-your-first-agent-cost.html#acv-turn-on-transaction-search)).
* Cost is recorded only for work that runs after setup. Earlier work shows a dash.

**Dependencies.** `pyproject.toml` pins the direct packages exactly, but `uv.lock` is not committed (see `.gitignore`), so transitive packages such as `botocore`, `jsii` and `pydantic-core` resolve at install time and two installs can differ. Run `uv lock` and keep the lock file in your copy if you need repeatable installs.

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R044-agentcore-cost-visibility
export AWS_PROFILE=YOUR_PROFILE
export AWS_REGION=us-west-2
./setup.sh          # role, harness (about 4 minutes), CDK stack with the alarm and SNS topic
#   then the one console step below
./run.sh            # three sessions, about 1 minute; prints the session ids
R044_WAIT_MINUTES=15 ./verify.sh   # gates, then cost per session, alarm, alarm datapoints
./teardown.sh       # stack, harness, role, the harness's log groups (tagged resources only), then a sweep
```

### The one console step (there is no API for it)

Cost metrics are off by default because they carry CloudWatch charges. The setting is per agent and per Region and lives only in the console ([Publish cost as CloudWatch metrics](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-turn-on-cost-metrics.html)):

**AgentCore console > Observability > Trends and distribution > Manage > Agent metrics > select `r044_cost_harness` > Enable.**

Turning it on creates metric filters on the span log groups; turning it off deletes them. Only spans ingested after you enable it are counted. Do it after `./setup.sh` and before `./run.sh`. `run.sh` and `verify.sh` detect it with `aws logs describe-metric-filters --log-group-name aws/spans`. Turn it off again after teardown (same panel, **Disable**).

## How the demo maps to the Verification

| Verification | How it is checked | Who |
|---|---|---|
| The console shows non-blank cost for the three sessions | `cost_report.py` sums `aws.cost.total` on the sessions' priced spans in the `aws/spans` log group, the same per-span figures the console adds up. The console itself: **AgentCore console > Observability > Agent = r044_cost_harness > Sessions > Total cost** for each id `run.sh` printed | API cross-check by `verify.sh`; **the console view needs a person** |
| The alarm exists | `aws cloudwatch describe-alarms --alarm-names r044-estimated-agent-cost` | `verify.sh` |
| Its metric has datapoints | `aws cloudwatch get-metric-statistics --namespace AgentCore/CostGovernance --metric-name EstimatedCostTotal --dimensions Name=Currency,Value=USD` over the last 3 hours | `verify.sh` (needs the console step above first) |
| Teardown removes everything | sweep: stack, alarms, SNS topics, harnesses, roles, log groups by the `r044` prefix | `teardown.sh` |

There is no cost API in boto3 1.44.20: no operation in `bedrock-agentcore`, `bedrock-agentcore-control`, `observabilityadmin` or `xray` mentions cost (checked against the service models on 2026-12-08). The figures exist only on spans, in the console and, with the toggle on, as CloudWatch metrics.

## The three sessions

| Session | Turns | What it does | What to look for in the console |
|---|---|---|---|
| `small` | 1 | a one-sentence answer | the cheapest row; one trace, one model span |
| `research` | 2 | a 300-word investigation plan, then a checklist | turn 2 costs more than turn 1: the whole conversation is sent again |
| `tool` | 1 | simulates 100,000 dice games in the AgentCore Code Interpreter | several model spans (the tool loop) plus a **Code interpreter tool** line |
| `research-ergo` | 1 | session 2's first prompt on Amazon Ergo, **only if the account has Ergo access** | same prompt, different model price |

The Ergo session reuses R041's Ergo turn. The inference profile list does not show model access, so `run.sh` checks `aws bedrock list-foundation-models` for `amazon.ergo-1.0` and adds the session only when the model is listed.

Runtime compute is measured per session, written after the session's microVM stops, so it arrives 15 to 35 minutes after the session ends ([coverage and limits](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-cost-coverage-by-primitive.html)). The harness sets `idleRuntimeSessionTimeout` to 60 seconds, the minimum in the service model, so the microVM stops soon after the last turn.

## Configure it

Copy `config.example.yaml` to `config.yaml` (git-ignored). Precedence: environment variables, then `config.yaml`, then the defaults.

| Key | Env var | Default |
|---|---|---|
| `profile` | `AWS_PROFILE` | empty (default credential chain) |
| `region` | `AWS_REGION` | `us-west-2` (also `us-east-1`, `us-east-2`) |
| `harness_name` | `R044_HARNESS_NAME` | `r044_cost_harness` |
| `role_name` | `R044_ROLE_NAME` | `r044-harness-execution-role` |
| `stack_name` | `R044_STACK_NAME` | `r044-cost-alarm` |
| `alarm_name` | `R044_ALARM_NAME` | `r044-estimated-agent-cost` |
| `default_model_id` | `R044_DEFAULT_MODEL_ID` | `global.anthropic.claude-sonnet-5-5` (`setup.sh` checks it is an ACTIVE inference profile with `aws bedrock get-inference-profile` and stops if not) |
| `ergo_model_id` | `R044_ERGO_MODEL_ID` | `us.amazon.ergo-1.0` |
| `alarm_threshold_usd` | `R044_ALARM_THRESHOLD_USD` | `0.01` per 5 minutes |
| `session_count` | `R044_SESSION_COUNT` | `3` (1 to 3) |

## The API and metrics, verified

Checked against the botocore 1.44.20 service models and the docs, fetched 2026-12-08.

| What | Where | Source |
|---|---|---|
| Managed harness: cost attribution and tracing are automatic, no telemetry code | AgentCore | [Choose your setup path](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-choose-your-setup-path.html), [Managed harness](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-managed-harness.html) |
| Transaction Search must be on; check `GetTraceSegmentDestination` = `CloudWatchLogs` / `ACTIVE` | X-Ray | [See your first agent cost](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-see-your-first-agent-cost.html) |
| `CreateHarness(tools=[{"type": "agentcore_code_interpreter", "name": ...}], allowedTools=["@code_interpreter"], memory={"disabled": {}}, environment.agentCoreRuntimeEnvironment.lifecycleConfiguration.idleRuntimeSessionTimeout)` (60 to 1,209,600) | `bedrock-agentcore-control` | service model; [Tools](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-tools.html) |
| `GetHarness` returns `environment.agentCoreRuntimeEnvironment.agentRuntimeArn` | `bedrock-agentcore-control` | service model |
| `InvokeHarness(harnessArn, runtimeSessionId (33+ chars), messages)`; stream events `contentBlockStart.start.toolUse`, `contentBlockDelta.delta.text`, `metadata.usage`, `messageStop` | `bedrock-agentcore` | service model; [Managed harness](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-managed-harness.html) |
| Span cost attributes `aws.cost.total`, `aws.cost.currency`, `aws.cost.inference.token.input` / `.output`, `aws.resource.type` | spans | [Required attributes](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-pass-required-attributes.html) |
| Metrics `EstimatedCostTotal` (`Currency`) and `EstimatedCostByAgent` (`AgentId`, `Currency`) in `AgentCore/CostGovernance`, 1-minute granularity, from metric filters | CloudWatch | [Publish cost as CloudWatch metrics](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-turn-on-cost-metrics.html) |
| Execution role statements, including `AgentCoreCodeInterpreterDefault` on `arn:aws:bedrock-agentcore:<region>:aws:code-interpreter/*` | IAM | [Security and access controls](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-security.html) |
| Harness commands in the AWS CLI from 2.34.35; the scripts use boto3, so CLI 2.33.6 works | CLI | R041 README (AWS CLI changelog) |

The alarm watches `EstimatedCostTotal` (the whole account and Region) because its only dimension is documented exactly. `EstimatedCostByAgent` needs an `AgentId` that the doc shows only for an agent runtime endpoint. `uv run python src/harness_admin.py agent-id` prints the matching form for this harness (`<agentRuntimeArn>/runtime-endpoint/DEFAULT:DEFAULT`). Compare it with `aws cloudwatch list-metrics --namespace AgentCore/CostGovernance` after a run.

The alarm treats missing data as missing. Until the console cost toggle is on and a session has run, it shows **INSUFFICIENT_DATA**, not OK, so a silent alarm never looks like a monitored one. With data it shows OK below the threshold and ALARM above it.

### Still UNVERIFIED

The 2026-12-08 live run in us-west-2 (status line at the top) covered setup, the three sessions, the alarm, its datapoints and teardown, including `CreateHarness` with the Code Interpreter tool and the default model id. These items were not checked by that run:

* **Logs Insights field names** in `src/cost_report.py`: `attributes.session.id`, `attributes.aws.cost.total`, `attributes.aws.resource.type` in the `aws/spans` log group. The attribute names are documented; how they flatten in Logs Insights, and whether the Runtime compute span carries `session.id`, is not.
* **Which primitives appear for harness sessions** (brief risk). The docs say every in-path primitive is covered on the managed harness.
* **`AgentId` for a harness** (see above).
* **Console labels** in [docs/console_walkthrough.md](docs/console_walkthrough.md). They are copied from the docs, not from the live console.

## Cost

* **Model tokens:** the three sessions use roughly 6,000 input and 2,000 output tokens on the default model. At Claude Sonnet-class list prices that is a few cents. Check the live rate on [Amazon Bedrock pricing](https://aws.amazon.com/bedrock/pricing/).
* **AgentCore Runtime and Code Interpreter:** billed per second of CPU and memory. Code Interpreter is $0.0895 per vCPU-hour and $0.00945 per GB-hour ([AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/), fetched 2026-12-08). A few one-minute sessions cost well under a cent.
* **No harness charge.** You pay for what it uses (R041 README).
* **Cost visibility itself:** no separate price found on the pricing page (fetched 2026-12-08); the fleet cost view in AWS Agent Registry is "per Amazon CloudWatch rates". Span ingestion into `aws/spans` is billed as CloudWatch Logs. Treat the feature price as UNVERIFIED during the preview.
* **CloudWatch:** each published cost metric is $0.30 per metric-month and the alarm is $0.10 per alarm-metric-month, both prorated by the hour ([CloudWatch pricing](https://aws.amazon.com/cloudwatch/pricing/), US East figures, fetched 2026-12-08). Logs Insights queries in `cost_report.py` scan a few MB.
* **Estimate for setup, one run, verify and teardown:** under US$0.50. Idle: the harness costs nothing by itself; the alarm costs cents per month until teardown; turn the console toggle off to stop the metric charge.

## Least-privilege IAM

**The harness execution role** (`setup.sh` creates it) trusts only `bedrock-agentcore.amazonaws.com` for your account and Region (`aws:SourceAccount`, `aws:SourceArn`). Its inline policy is the documented sample trimmed to this harness: Bedrock invoke on the two inference profiles and their foundation models only; the AWS-managed Code Interpreter actions on `arn:aws:bedrock-agentcore:<region>:aws:code-interpreter/*`; ECR Public pull; X-Ray; CloudWatch Logs under `/aws/bedrock-agentcore/runtimes/*`; `cloudwatch:PutMetricData` limited to the `bedrock-agentcore` namespace; the workload identity for `harness_<name>-*`. No Browser and no Memory statements. `allowedTools` lists only `@code_interpreter`, so the agent gets no shell or file tools.

**You (the caller)** need:

* IAM, on `arn:aws:iam::<ACCOUNT_ID>:role/r044*`: `iam:CreateRole`, `iam:TagRole` (setup creates the role with `--tags`), `iam:PutRolePolicy`, `iam:UpdateAssumeRolePolicy`, `iam:GetRole`, `iam:ListRolePolicies`, `iam:ListAttachedRolePolicies`, `iam:DeleteRolePolicy`, `iam:DetachRolePolicy`, `iam:DeleteRole`. Plus `iam:ListRoles` (account-wide, for the sweep).
* `iam:PassRole` on the execution role only, with `"Condition":{"StringEquals":{"iam:PassedToService":"bedrock-agentcore.amazonaws.com"}}`.
* Harness: `bedrock-agentcore:CreateHarness` (plus `CreateAgentRuntime`), `GetHarness`, `ListHarnesses`, `DeleteHarness` (plus `DeleteAgentRuntime`), `InvokeHarness` (plus `InvokeAgentRuntime`), per the harness security doc. Tags: `bedrock-agentcore:TagResource` (create with `tags`) and `bedrock-agentcore:ListTagsForResource` (the ownership check). The two tag action names come from the code path and were not checked against the Service Authorization Reference.
* Checks: `bedrock:GetInferenceProfile`, `bedrock:ListFoundationModels`, `xray:GetTraceSegmentDestination`.
* Cost read-back: `logs:StartQuery`, `logs:GetQueryResults` and `logs:DescribeMetricFilters` on the `aws/spans` log group; `cloudwatch:DescribeAlarms`, `cloudwatch:GetMetricStatistics`.
* CDK: the bootstrap roles (`cdk-*`) for deploy and destroy. The stack creates `AWS::SNS::Topic`, `AWS::SNS::TopicPolicy` and `AWS::CloudWatch::Alarm`.
* Teardown sweep: `logs:DescribeLogGroups`, `logs:DeleteLogGroup`, `sns:ListTopics`, `cloudformation:DescribeStacks`.
* Console: viewing AgentCore Observability and turning on cost metrics. The docs do not list the actions behind the console toggle (UNVERIFIED).

**Encryption.** The SNS topic has no SSE on purpose: CloudWatch alarms cannot publish to a topic encrypted with `alias/aws/sns` ([re:Post](https://repost.aws/knowledge-center/cloudwatch-configure-alarm-sns)). For production, use a customer managed key whose key policy allows `cloudwatch.amazonaws.com` to call `kms:Decrypt` and `kms:GenerateDataKey*`.

**Nothing is publicly reachable.** The harness uses the service default network mode and is invoked with SigV4 and IAM. The SNS topic policy replaces SNS's default policy (whose principal is `*`): only `cloudwatch.amazonaws.com` may publish, only for alarms named `r044-estimated-agent-cost*` in this account and Region. The topic has no subscription; add one in the SNS console if you want an email.

## Not in this demo

* **Fleet cost in AWS Agent Registry.** It needs an organization-scoped registry and CloudWatch settings at the AWS Organizations level. This demo uses one account and changes no Organization setting. See [Viewing fleet cost and usage](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/registry-cost-observability-fleet.html) and [R042](../R042-agent-registry-fleet-view/).
* **Evaluator price cut.** The same launch lowered AgentCore Evaluations prices: built-in evaluators by 10x and custom evaluators by 3x. That is a pricing change, not demoed here ([What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/agentcore-agent-fleet-cost-visibility/)).
* **Per-tenant cost.** Pass `baggage="aws.tenant.id=<tenant>"` on `InvokeHarness` to get it ([Managed harness](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-managed-harness.html)). Now you try: add it to `run_session` in `src/generate_sessions.py` and filter by tenant in the console.

## Files

| File | What it does |
|---|---|
| `setup.sh` | Checks Transaction Search, the model and CDK bootstrap; creates the role, the harness (waits for READY) and the CDK stack; prints the console step |
| `run.sh` | Runs the sessions (adds the Ergo session if the account has access); `--report` prints cost per session by API |
| `verify.sh` | Lint, format, `mypy --strict`, pytest, `bash -n`, then: cost per session, alarm exists, alarm metric has datapoints |
| `teardown.sh` | Destroys the stack, deletes the harness (waits), the role and the harness's own log groups, then sweeps; reports cost metric filters still on. It deletes only resources tagged `project=r044-agentcore-cost-visibility` and refuses, before deleting anything, when a stack, role or harness with a demo name lacks the tag |
| `src/generate_sessions.py` | The three sessions, stream parsing, `.last_run.json` (the typed contract `cost_report.py` reads) |
| `src/cost_report.py` | Logs Insights on `aws/spans`: cost, span count, costliest span and split by resource type per session |
| `src/harness_admin.py` | Create, show, list and delete the harness; `agent-id` |
| `src/demo_config.py` | Frozen Pydantic config: defaults, `config.yaml`, env vars |
| `cdk/` | Python CDK app: SNS topic (CloudWatch-only policy) and the alarm |
| `tests/` | Stubbed-client tests and a CDK template assertion |
| `docs/console_walkthrough.md` | Click-by-click: fleet, agent, session, trace, span, metrics |
| `demo-script.md` | Presenter guide |

## Clean up

```bash
./teardown.sh
```

Log groups are deleted only when they sit under the Runtime id of the tagged harness. Any other log group that mentions `r044` is listed, not deleted, with the step to remove it by hand. `setup.sh` likewise refuses to update a role or stack with a demo name that lacks the ownership tag. The sweep fails only when one of this demo's own names (stack, alarm, `<alarm>-topic`, harness, role, the harness's log groups) is still there. Other `r044*` resources, from another copy or config, are listed as a NOTE and left alone. It ends with `Teardown complete.` Then turn off cost metrics in the console if you turned them on (**Observability > Trends and distribution > Manage > Agent metrics > Disable**). Spans stay in the shared `aws/spans` log group under its own retention; the demo does not delete that account-level group.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
