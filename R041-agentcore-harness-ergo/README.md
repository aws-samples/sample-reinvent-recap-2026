# R041 AgentCore harness: override the Amazon Ergo model ID for one invocation, mid-session

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r041-agentcore-harness-ergo.mp4"><img src="video/r041-agentcore-harness-ergo-poster.jpg" alt="Play the R041 video: AgentCore harness: override the Amazon Ergo model ID for one invocation, mid-session (66 s, no sound)" width="480"></a></p>

**Video:** [r041-agentcore-harness-ergo.mp4](video/r041-agentcore-harness-ergo.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** an Amazon Bedrock AgentCore harness runs three turns in one session; the harness default is Amazon Ergo on the US profile (`us.amazon.ergo-1.0`); only turn 2 switches to the Global profile (`global.amazon.ergo-1.0`) through a per-call `InvokeHarness` model override, and turn 3 still recalls the secret word.
> * **Needs:** uv, AWS CLI v2, a signed-in AWS session that can create one IAM role and one harness, Bedrock model access to Amazon Ergo (see [Before you start](#before-you-start-your-account-needs-amazon-ergo-access)).
> * **Run:** `./setup.sh` once (about 4 minutes), then `./run.sh` (the three turns, about 20 seconds). Live AWS only; Region defaults to us-west-2; override with an exported `AWS_REGION` or `region` in `config.yaml` (there is no `--region` flag).
> * **PASS looks like:** `turn 3 recalled MANGO: yes`, then `PASS Two profiles, one session, one secret. Toss a coin to your harness.`
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes), [Configure it](#configure-it), [Cost](#cost), [Clean up](#clean-up).

You tell an agent a secret word. On the next turn you swap the model ID under it for one call only. On the turn after that, back on the default, you ask for the word. Does the agent still know it?

Amazon Bedrock AgentCore harness is a managed agent loop. You configure it (model, prompt, tools, memory) instead of writing orchestration code. Since 1 December 2026 the harness supports Amazon Ergo, an open-weight reasoning model for software engineering and agentic work. This demo makes Ergo the harness default and passes a different Ergo model ID on a single `InvokeHarness` call in the middle of a session, while the conversation keeps its context ([What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/agentcore-harness-amazon-ergo/)).

**Start here:** [R040 Amazon Ergo on Bedrock](../R040-ergo-bedrock/) calls Ergo directly through the Converse API. R041 is the next step: the same model, inside a managed harness.

## Before you start: your account needs Amazon Ergo access

The demo needs Amazon Ergo enabled for your AWS account in Amazon Bedrock. Check before you play the demo:

```bash
aws bedrock list-foundation-models --region us-west-2 \
  --query "modelSummaries[?modelId=='amazon.ergo-1.0'].modelId" --output text
```

It should print `amazon.ergo-1.0`. The inference profile list (`aws bedrock list-inference-profiles`) does not show model access, so check the foundation model as above. Call from a supported Region and confirm that the model is enabled in your account ([Use Amazon Ergo-1.0 with coding tools](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0-coding-tools.html)). `setup.sh` and `run.sh` run this check first and print a warning if the model is not listed.

## What you will see

```
--- Turn 1/3   model: us.amazon.ergo-1.0 (harness default)
> Remember the secret word MANGO and name one benefit of open-weight models.
Secret word noted: MANGO. ...
    stop=end_turn  latency ... s (server ... ms)  tokens in/out .../...

--- Turn 2/3   model: global.amazon.ergo-1.0 (override, this call only)
> Write a 10-line Python function.
    (a 10-line Python function)

--- Turn 3/3   model: us.amazon.ergo-1.0 (harness default)
> What was the secret word?
The secret word was MANGO.
    stop=end_turn  latency ... s (server ... ms)  tokens in/out .../...

=== Summary
  turn 3 recalled MANGO: yes
```

The block shows the format, not a recorded result. All three turns share one `runtimeSessionId`. Only turn 2 sends `model=...`, and `run.sh` prints `get-harness` before and after to show that the harness default did not change. `switch_model.py` exits non-zero unless every turn answered and turn 3 contains MANGO.

## Run it in 5 minutes

Prerequisites: [uv](https://docs.astral.sh/uv/getting-started/installation/) (it installs Python 3.12+ and the pinned packages), AWS CLI v2, credentials for an account with Amazon Ergo access (see above) and permission to create one IAM role and one harness.

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R041-agentcore-harness-ergo
export AWS_PROFILE=YOUR_PROFILE
export AWS_REGION=us-west-2
./setup.sh        # role + harness, waits for READY (about 4 minutes)
./run.sh          # the three turns (about 20 seconds)
./verify.sh       # lint, types, tests, then read-only checks of the harness and role
./teardown.sh     # deletes the harness, the role and the harness's log groups, then sweeps (./teardown.sh --check only reports)
```

Optional: `./run.sh --ergo-default` also makes the turn-2 model ID (`global.amazon.ergo-1.0`) the harness default with `UpdateHarness`, shows it, and reverts. Each update takes about 3 minutes and adds a harness version.

## Configuration

| Setting | Value |
|---|---|
| Region | `us-west-2` (US Geo profile; us-east-1 and us-east-2 are also supported) |
| Harness default model | `us.amazon.ergo-1.0` (US profile), `maxTokens` 8192 |
| Turn 2 override | `global.amazon.ergo-1.0` (Global profile), `maxTokens` 8192 |
| Harness create parameters | `memory={"disabled": {}}`, `allowedTools=[]`, no `tools`, `maxIterations=4`, `timeoutSeconds=180`, a short `systemPrompt`, no `environment` (service default network mode) |
| Session | one `runtimeSessionId` of 45 characters (`r041-session-<uuid4 hex>`; minimum 33) |
| Execution role trust | `bedrock-agentcore.amazonaws.com`, conditions `aws:SourceAccount` = your account and `aws:SourceArn` like `arn:aws:bedrock-agentcore:<region>:<ACCOUNT_ID>:*` |
| Python packages | `boto3==1.44.20`, `pydantic==2.14.4`, `pyyaml==6.0.4` (botocore 1.44.20 comes with boto3) |
| AWS CLI | any v2 for IAM and logs. Harness commands (`aws bedrock-agentcore-control create-harness` and so on) need **2.34.35 or later**; the scripts use boto3, so an older CLI still works |
| Time | create about 4 minutes, each update about 3 minutes, delete about 3 minutes |

Session context survived turn 2 with memory disabled: the turns ran in the same session environment. Memory is off so the demo creates no AgentCore Memory resource.

## Configure it

Copy `config.example.yaml` to `config.yaml` (git-ignored). Precedence: environment variables, then `config.yaml`, then the defaults.

| Key | Env var | Default |
|---|---|---|
| `profile` | `AWS_PROFILE` | empty (default credential chain) |
| `region` | `AWS_REGION` | `us-west-2` |
| `harness_name` | `R041_HARNESS_NAME` | `r041_harness_ergo` (letters, digits, underscores) |
| `role_name` | `R041_ROLE_NAME` | `r041-harness-execution-role` |
| `default_model_id` | `R041_DEFAULT_MODEL_ID` | `us.amazon.ergo-1.0` |
| `ergo_model_id` | `R041_ERGO_MODEL_ID` | `global.amazon.ergo-1.0` (turn 2 override) |

## Amazon Ergo model IDs

The harness calls Ergo through the Converse API with a cross-Region inference profile. In-Region inference is not supported, so use a profile ID rather than `amazon.ergo-1.0`.

| Model ID | Scope | Harness Regions |
|---|---|---|
| `us.amazon.ergo-1.0` | US Geo | us-east-1, us-east-2, us-west-2 |
| `global.amazon.ergo-1.0` | Global | any Region that supports the global profile |

Sources: [What's New, 2026-12-01](https://aws.amazon.com/about-aws/whats-new/2026/12/agentcore-harness-amazon-ergo/) and the [Ergo-1.0 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html), both fetched 2026-12-07. Model card prices per million tokens: US Geo $1.10 input and $3.30 output; Global $1.00 and $3.00. For harness Region support in general, see [Supported AWS Regions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/agentcore-regions.html).

## The API, verified

Each item was checked against the botocore 1.44.20 service model (`botocore.session.get_session().get_service_model(...)`) and the docs on 2026-12-07.

| What | Where it is | Source |
|---|---|---|
| Per-invocation model: `InvokeHarness(model={"bedrockModelConfig": {"modelId": ...}})`, documented as "overrides the harness default" | `bedrock-agentcore` `InvokeHarness` | service model; [Models and instructions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-models.html) |
| `runtimeSessionId` required, 33 to 100 characters | `InvokeHarness` | service model; [Get started](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-get-started.html) |
| Stream events `contentBlockDelta.delta.text`, `messageStop.stopReason`, `metadata.metrics.latencyMs`, `metadata.usage`, `runtimeClientError` | `InvokeHarness` output | service model; Get started, "Streaming response format" |
| The stream does **not** name the model that answered | `InvokeHarness` output | service model: no model field in any event. The demo prints the model it requested |
| `CreateHarness(harnessName, executionRoleArn, model, systemPrompt, allowedTools, memory, maxIterations, timeoutSeconds, tags, clientToken)` | `bedrock-agentcore-control` | service model; [CreateHarness](https://docs.aws.amazon.com/bedrock-agentcore-control/latest/APIReference/API_CreateHarness.html) |
| Status values `CREATING`, `READY`, `UPDATING`, `DELETING`, `*_FAILED`; poll `GetHarness` until `READY` | `GetHarness` | service model; Get started |
| Ergo as default: `UpdateHarness(harnessId, model=...)`, which creates a new harness version | `UpdateHarness` | service model; Models and instructions ("To change defaults permanently, use update-harness") |
| `DeleteHarness(harnessId, deleteManagedMemory)` | `DeleteHarness` | service model |
| Memory omitted means managed Memory is created; `{"disabled": {}}` creates none | `CreateHarness.memory` | [Memory](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-memory.html) |
| Execution role trust and permissions | IAM | [Security and access controls](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-security.html); the `aws:SourceAccount` / `aws:SourceArn` trust conditions follow [IAM Permissions for AgentCore Runtime](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-permissions.html) |
| Harness commands in the AWS CLI from 2.34.35 | CLI | [AWS CLI v2 changelog](https://github.com/aws/aws-cli/blob/v2/CHANGELOG.rst) |

AWS CLI equivalents of what the scripts do with boto3 (CLI 2.34.35 or later):

```bash
aws bedrock-agentcore-control create-harness --harness-name r041_harness_ergo \
  --execution-role-arn arn:aws:iam::<ACCOUNT_ID>:role/r041-harness-execution-role \
  --model '{"bedrockModelConfig":{"modelId":"us.amazon.ergo-1.0","maxTokens":8192}}' \
  --memory '{"disabled":{}}' --allowed-tools '[]'
aws bedrock-agentcore-control get-harness --harness-id <HARNESS_ID>
aws bedrock-agentcore-control update-harness --harness-id <HARNESS_ID> \
  --model '{"bedrockModelConfig":{"modelId":"global.amazon.ergo-1.0","maxTokens":8192}}'
aws bedrock-agentcore-control delete-harness --harness-id <HARNESS_ID>
```

With the AgentCore CLI, the same default is `agentcore add harness --name ... --model '{"provider":"bedrock","modelId":"us.amazon.ergo-1.0"}'` followed by `agentcore deploy` (Models and instructions).

### Still UNVERIFIED

* **Ergo reasoning settings in the harness.** Whether Ergo through `converse_stream` needs a reasoning setting in `additionalParams` is not documented for the harness. The model card's Chat Completions sample uses `reasoning_effort` and says `"none"` returns 400; its Converse sample passes no extra parameter. Source: Ergo-1.0 model card, fetched 2026-12-07.
* **CDK.** There is no `cdk/` folder. The harness docs describe the AgentCore CLI generating a CDK stack on `agentcore deploy`, but they name no stand-alone harness construct, so this demo uses scripts. Source: Security and access controls, fetched 2026-12-07.
* **`allowedTools=[]`.** The service accepted it and the agent called no tools, but the docs only define omitted or `["*"]` (the recommended built-in set).

## Cost

There is no additional charge for the harness itself. You pay for what it uses ([Observability and cost controls](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-operations.html)):

* **Model tokens.** One run uses up to a few thousand tokens per turn on Ergo ($1.10 / $3.30 per million on US Geo, $1.00 / $3.00 on Global). That is cents at most.
* **AgentCore Runtime.** The session microVM is billed per second for vCPU and memory. The official pricing page did not render when fetched on 2026-12-07, so its rates are UNVERIFIED here. See [AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/).
* **No Memory charges.** Memory is disabled.
* **Estimate for setup, two runs, verify and teardown:** well under US$0.10. Nothing bills after `./teardown.sh`.

## Least-privilege IAM

**The harness execution role** (`setup.sh` creates it) trusts only `bedrock-agentcore.amazonaws.com` on behalf of your account and Region (`aws:SourceAccount`, `aws:SourceArn`). Its inline policy is the documented sample trimmed to this harness:

* `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream` on the two Ergo inference profiles and the `amazon.ergo-1.0` foundation model only (every Region, plus the Region-less ARN the Global profile needs, as on the [coding tools page](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0-coding-tools.html)). The turn-2 override works only because the role allows the Global profile. Remove it from the role and the override fails.
* ECR Public pull (`ecr-public:GetAuthorizationToken`, `sts:GetServiceBearerToken`), X-Ray, CloudWatch Logs under `/aws/bedrock-agentcore/runtimes/*`, `cloudwatch:PutMetricData` limited to the `bedrock-agentcore` namespace, and the workload identity for `harness_<name>-*`.
* No browser, Code Interpreter or Memory statements, because the harness uses none of them.

* **Trust scope.** `aws:SourceArn` is `arn:aws:bedrock-agentcore:<region>:<account>:*`. That blocks other accounts, but any AgentCore resource in your account and Region (another runtime, gateway or harness) could assume this role and call the two Ergo profiles. Narrowing it to the harness's runtime ARN needs a live test of the source ARN format, so it is not done here.
* **Logs.** The runtime creates its log groups with the default retention, which never expires. `./teardown.sh` deletes them.

**You (the caller)** need `iam:CreateRole`, `iam:PutRolePolicy`, `iam:UpdateAssumeRolePolicy`, `iam:GetRole`, `iam:TagRole`, `iam:ListRoleTags`, `iam:PassRole` on the role, `iam:ListRolePolicies`, `iam:ListAttachedRolePolicies`, `iam:DeleteRolePolicy`, `iam:DetachRolePolicy`, `iam:DeleteRole`. You also need the harness actions from the security doc: `CreateHarness` (plus `CreateAgentRuntime`), `GetHarness`, `ListHarnesses`, `UpdateHarness` (plus `UpdateAgentRuntime`), `DeleteHarness` (plus `DeleteAgentRuntime`), and `InvokeHarness` (plus `InvokeAgentRuntime`). The security doc's caller table also lists `bedrock-agentcore:CreateMemory`, `UpdateMemory` and `DeleteMemory` for those calls. Whether they are needed with `memory={"disabled": {}}` is UNVERIFIED, so add them if a call returns AccessDenied. Add `bedrock:ListFoundationModels` for the access check, and `logs:DescribeLogGroups` and `logs:DeleteLogGroup` for teardown.

Limit `iam:PassRole` to the demo role and to AgentCore. Unscoped PassRole plus a create call lets a caller hand any role to a service:

```json
{"Effect": "Allow", "Action": "iam:PassRole",
 "Resource": "arn:aws:iam::123456789012:role/r041-harness-execution-role",
 "Condition": {"StringEquals": {"iam:PassedToService": "bedrock-agentcore.amazonaws.com"}}}
```

**Network.** The harness uses the service default network mode (no `environment` block), so it creates no VPC, endpoint or resource policy. You call it with SigV4 and IAM; nothing is publicly invokable. Use VPC mode if the agent must reach private resources.

## AWS Emulator fidelity

The harness needs real AWS. Published fidelity (plan re-score): `bedrockagentcorecontrol` 188/214, `bedrockagentcore` 223/298, `InvokeAgentRuntime` 0/1. No published fidelity tests cover the harness operations. A probe on 2026-12-07 against a local Emulator (loopback only, `_shared/emulator/start-emulator.sh 9341`, stopped afterwards) found that `ListHarnesses` and `CreateHarness` are in the shipped model and return success, and that `InvokeHarness` answers `404 ResourceNotFoundException` for an unknown harness. The Emulator runs no models, so the three-turn demo stays real AWS only.

## Files

| File | What it does |
|---|---|
| `setup.sh` | Model access check, execution role, `CreateHarness`, waits for `READY` |
| `run.sh` | Model access check, the three turns, `get-harness` before and after; `--ergo-default` sets and reverts the default |
| `verify.sh` | Lint, format, `mypy --strict`, pytest, `bash -n`, then read-only checks (READY, default unchanged, trust conditions) |
| `teardown.sh` | Deletes the harness (waits), the role and the harness's log groups, then sweeps; idempotent. Touches only what the demo created: the role must carry the `project=r041-agentcore-harness-ergo` tag, the harness must run under the demo's role. `--check` is read-only |
| `src/switch_model.py` | The three `InvokeHarness` turns, stream parsing, the MANGO assertion |
| `src/harness_admin.py` | Create, wait, update, delete and list the harness (boto3) |
| `src/demo_config.py` | Frozen Pydantic config: defaults, `config.yaml`, env vars |
| `tests/` | Stubbed-client tests: stream parsing, the MANGO assertion, config precedence, polling |
| `lib.sh` | Helpers for the scripts |
| `demo-script.md` | Presenter guide |

## Clean up

```bash
./teardown.sh
```

It ends with `Teardown complete`. A role or harness that setup did not create (for example a mistyped `role_name`) is reported and left alone. To check by hand: `aws iam get-role --role-name r041-harness-execution-role` should return `NoSuchEntity`, and `uv run python src/harness_admin.py list` should not list `r041_harness_ergo`.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
