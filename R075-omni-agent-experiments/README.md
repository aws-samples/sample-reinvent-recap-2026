# R075 CloudWatch Omni agent experiments: a pass/fail gate for your agent in CI

**Status: Verified in AWS (us-west-2), 8 December 2026.** `./verify.sh` passed: `./run_gate.sh good` exited 0 with `Passed`, and `./run_gate.sh bad` exited 1 with 10 regressed cases named. Everything was then deleted with `./teardown.sh`, which printed a GONE line for each resource.

<p align="center"><a href="video/r075-omni-agent-experiments.mp4"><img src="video/r075-omni-agent-experiments-poster.jpg" alt="Play the R075 video: CloudWatch Omni agent experiments: a pass/fail gate for your agent in CI (67 s, no sound)" width="480"></a></p>

**Video:** [r075-omni-agent-experiments.mp4](video/r075-omni-agent-experiments.mp4), 67 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** CloudWatch Omni agent experiments as a CI gate; the audience sees a Strands support agent pass with the good prompt (exit 0), then fail with the worse prompt (exit 1) with every regressed case named.
> * **Needs:** uv, AWS CLI v2, `curl`, a signed-in AWS session, Bedrock model access, and Transaction Search on in the Region. No Docker, no Emulator.
> * **Run:** `./setup.sh` (asks, then creates the role and log group), `./run_gate.sh good` (about 8 minutes the first time), then `./run_gate.sh bad` (about 4 minutes). With no argument `./run_gate.sh` runs `good`. Region is `region` in `config.yaml` (default us-west-2); `AWS_REGION` is not read. Offline only: `./verify.sh --local`.
> * **PASS looks like:** `Verdict: Passed  (exit code 0)` for `good`, and `Verdict: Failed  (exit code 1)` plus `Regressed cases (10): passed on the control run, fail now` for `bad`.
> * **Teardown:** `./teardown.sh` removes what this demo created (this teardown has no `--check` flag); it asks first, `./teardown.sh --yes` skips the question.
> * **More:** [Run it](#run-it-5-minutes-of-commands-about-15-minutes-of-waiting), [The rules](#the-rules), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

A small support agent for The Salty Griffin potion shop answers 10 questions from a dataset. CloudWatch Omni agent experiments scores every answer with the AgentCore `Builtin.Correctness` evaluator and applies a rule file. With the good system prompt the run prints `Passed` and exits 0. Then someone "saves tokens" by moving the shop facts out of the prompt. The answers still sound friendly, but they no longer contain the facts. The rerun, compared with the last passing run, prints `Failed`, exits 1 and lists every case that used to pass. A pipeline step stops on that exit code before the prompt reaches users.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| Real AWS | `./run_gate.sh good`, then `./run_gate.sh bad` | AWS sign-in, Bedrock model access, Transaction Search on | Verdict, exit code, gate checks, regressed cases by name |
| Offline gates | `./verify.sh --local` | uv | ruff, mypy --strict, pytest, bash -n. No account, $0 |

AWS Emulator is not used by this demo.

## Run it (5 minutes of commands, about 15 minutes of waiting)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R075-omni-agent-experiments
export AWS_PROFILE=YOUR_PROFILE        # any sign-in from the standard AWS chain works
./setup.sh             # checks tools and sign-in, writes config.yaml, asks, then creates the role and log group
./run_gate.sh good     # first passing run (no control), then good vs that run: Passed, exit 0 (about 8 minutes)
./run_gate.sh bad      # bad prompt vs the last passing run: Failed, exit 1, regressed cases (about 4 minutes)
./verify.sh            # offline gates, then asks, then both runs again (real cost); PASS only if both exit codes are right
./teardown.sh          # deletes the experiment, its runs, the log groups and the role, and proves it
```

Each run takes about 4 minutes, and most of that time is the SDK waiting for the agent's spans to reach CloudWatch (`evaluation_delay: 180`). The SDK prints a countdown while it waits.

What `./run_gate.sh bad` printed on 8 December 2026 (trimmed):

```text
note: control: run sdk-a0c998d4d34bfb10 (the latest that passed)
[agentcore] collecting the spans and scoring them with AgentCore Evaluate

Verdict: Failed  (exit code 1)
Reason: pass rate 0% (required 90%)
Checks:
  notScoredRate 0.00 (max 0.1) ok
  passRate 0.00 (min 0.9) FAIL
  evaluatorAverage(Builtin.Correctness) 0.00 (vs control 1.0, allowed change -0.1) FAIL
  regressedCases 10 (max 1.0) FAIL
Regressed cases (10): passed on the control run, fail now
  - opening-hours
  - sunday
  ...
Exit code: 1
```

## How it works

| Piece | File | What it does |
|---|---|---|
| Agent | `agent/support_agent.py` | A Strands Agents agent on Amazon Bedrock behind `http://127.0.0.1:8075/invoke`, listening on loopback only. It runs under the AWS Distro for OpenTelemetry, which sends its spans to CloudWatch (`aws/spans`). It writes the SDK's session ID to `session.id` on its spans, and that is how each case's spans are found |
| Agent spec | `agent/agent-spec.json` | Tells the SDK the URL, where the input and `{{sessionId}}` go in the request, and where the answer is in the reply (`result`) |
| Prompts | `versions/good_prompt.txt`, `versions/bad_prompt.txt` | The only thing that changes between runs |
| Dataset | `datasets/cases.jsonl` | 10 single-turn cases, each with an `expected_response` for `Builtin.Correctness` |
| Rules | `rules/first-run.json`, `rules/release-gates.json` | See below |
| Execution role | `iam/*.json`, created by `setup.sh` | `r075-experiments-role`. CloudWatch assumes it to write run records. It is trusted only by `cloudwatch.amazonaws.com`, with `aws:SourceAccount` and `aws:SourceArn` conditions, and can write only to the results log group |
| Results log group | created by `setup.sh` | `/aws/cloudwatch/experiments/r075-support-gate`, Standard class, 1-day retention |
| Experiment | created by the first `experiments run` | `r075-support-gate`, bound to service `r075-support-agent`, environment `demo` |
| Report | `src/r075/report.py` | Reads the SDK's `--output json` record and prints the verdict, each check, and the regressed cases by name: the cases that failed now but did not fail on the control run |

### The rules

`rules/first-run.json` has no control run. A case passes when `Builtin.Correctness` scores at least 0.8. The run passes when at least 90% of cases pass and at most 10% are not scored.

`rules/release-gates.json` is used with `--control latest-passed`. It keeps the same case check and adds:

* a pass-rate floor of 0.9;
* a small allowed drop: the Correctness average may fall at most 0.1 below the control run's (`vsControl`, `minDelta: -0.1`, `ABSOLUTE`);
* at most 1 regressed case (passed on the control run, fails now).

The docs warn that judge models score the same answer differently on each run. That is why the rule uses a floor plus a small allowed drop instead of "no score regressions". With 10 cases, one flip is 10 points of pass rate, so the bar is 90%, not the 95% from the docs example.

`./run_gate.sh good` makes a first run without a control when `out/state.env` has no passing run yet. That step is needed because `--control latest-passed` exits 3 when the experiment has no passing run.

**Warning: a run with no rule has no verdict and exits 0.** A pipeline treats it as passing. Always pass `--rule`. `experiments get` also always exits 0, so it cannot be the gate either.

## Cost and permissions

**Cost of one full demo (first, good and bad runs):** about USD 0.10 to 0.60. This test made 5 scored runs, which is 50 evaluation jobs.
* AgentCore Evaluations (Omni bills evaluations at these rates): built-in evaluators cost 1 orchestration task per evaluator per session ($0.50 per 1,000), plus judge-model tokens. The pricing page gives two different token rates in its examples ($0.20/$1.00 and $1.80/$9.00 per million input/output tokens). At the higher rate, 10 cases with about 4,000 input tokens each come to about $0.10 per run.
* Bedrock (`us.anthropic.claude-haiku-4-5-20251001-v1:0`): 10 short calls per run, well under $0.01.
* Spans: a few hundred KB into `aws/spans` at $0.15 to $0.35 per GB. Omni log and trace queries are free up to 5 times your monthly log and span ingestion.
* Idle: nothing after teardown. The spans stay in the shared `aws/spans` log group until its retention removes them.

**Caller permissions** (the test used an administrator role; this list comes from the SDK's `docs/permissions.md` and was not tested as a least-privilege policy):
* `cloudwatch:CreateExperiment`, `GetExperiment`, `UpdateExperiment`, `DeleteExperiment`, `StartExperimentRun`, `GetExperimentRun`, `ListExperimentRuns`, `PutExperimentRunResults`, `CompleteExperimentRun`, `StopExperimentRun`, `DeleteExperimentRun` on `arn:aws:cloudwatch:REGION:ACCOUNT:experiment/*`, and `cloudwatch:ListExperiments` on `*`
* `iam:PassRole` on `r075-experiments-role`, plus `iam:CreateRole`, `TagRole` (the role is created with a tag), `PutRolePolicy`, `GetRole`, `ListRoleTags`, `DeleteRolePolicy`, `DeleteRole`, `ListRoles` for setup and teardown
* `bedrock-agentcore:GetEvaluator` and `bedrock-agentcore:Evaluate` on `evaluator/Builtin.Correctness`, because a run from your code scores with your credentials
* `logs:StartQuery`, `logs:GetQueryResults` on `aws/spans` (and `aws/spans:*`), to collect the agent's spans
* `logs:CreateLogGroup`, `TagResource` (the group is created with a tag), `DeleteLogGroup`, `DescribeLogGroups`, `ListTagsForResource`, `PutRetentionPolicy` for the results log group
* `bedrock:GetInferenceProfile` and `bedrock:GetFoundationModel` for the setup model check
* For the agent: `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream` on the model, and the AWS managed policy `AWSXrayWriteOnlyAccess` to send spans (the Send AI agent telemetry page names it)
* `xray:GetTraceSegmentDestination` for the setup check

**Execution role** (`iam/permissions-policy.json`): `logs:DescribeLogGroups` on `*`, and `logs:CreateLogGroup`, `CreateLogStream`, `PutLogEvents`, `GetLogEvents` on the results log group only. A run from your code calls AgentCore with your credentials, so the role needs no AgentCore actions. A hosted run (`experiments start`) needs the much longer list in the SDK's permissions doc.

## Things to know

* **Regions:** the Experiments API answered in us-west-2 (`https://cloudwatch-omni.us-west-2.api.aws`, seen in `experiments check`). The 12-Region list comes from a community post, not from an AWS page this demo read (UNVERIFIED).
* **Region default:** the `experiments` CLI uses us-east-1 unless `--region` or `OMNI_EXPERIMENTS_REGION` is set, and it ignores `AWS_REGION`. `lib.sh` sets both.
* **AWS CLI:** AWS CLI 2.33.6 was not checked for a `cloudwatch-omni` command. The demo uses the Experiments SDK (`omni-experiments` 1.0.0 from PyPI), which calls botocore 1.44.20's `cloudwatchomni` model.
* **No CDK or CloudFormation.** No CloudFormation resource type for experiments was found, and the SDK creates the experiment on first use. The role and log group are two plain CLI calls in `setup.sh`, so no stack is needed.
* **Transaction Search** must be on in the Region (`aws xray get-trace-segment-destination` returns `CloudWatchLogs` / `ACTIVE`), or spans never reach `aws/spans` and every case ends `NOT_SCORED / SPANS_MISSING`. `setup.sh` checks this. It does not turn it on, because the setting covers the whole account.
* **`session.id`** is required. Without it every case is `Not scored`. Strands sets it from `trace_attributes`.
* **`AWS_GENAI_CONTENT_EXTRACTION_OPT_OUT=true`** keeps prompts and answers on the spans, where the evaluators read them. Without it, ADOT moves that content to log events.
* **Omni web UI, Runs table and agent cost (preview):** the docs say the Runs table shows each run's verdict, tokens, estimated cost and latency, and that `Compare` shows two runs side by side. This test did not open the web UI or check whether an Omni space is needed to see it. The API calls worked with no space set up (UNVERIFIED). `run_gate.sh` prints the console link and the `experiments list <experimentId>` command instead of a deep link, because the URL format was not found in the docs (UNVERIFIED).
* **Setup and teardown only touch what this demo created.** `setup.sh` tags the role and the results log group `demo=r075`. If a role or log group with the configured name already exists without that tag, `setup.sh` stops and changes nothing. `teardown.sh` deletes the role and the results log group only when they carry the tag, and deletes an experiment only when it targets this demo's service and runs as this demo's role. The AgentCore evaluation log group (`/aws/cloudwatch/evaluations/results/<service_name>`) cannot carry the tag, so it is deleted only in the same run that deletes this demo's experiment. Anything else is printed as `SKIP` and left alone. Every configured name must start with `name_prefix`.
* **The experiment's agent is fixed** after creation. To point it at another agent, use a new `experiment` name.
* **pyyaml is pinned to 6.0.3,** not the newest 6.0.4, because `aws-opentelemetry-distro` 0.24.0 requires exactly 6.0.3.
* **Judge noise:** in this test every good-prompt case passed in all three good runs, and every bad-prompt case failed in both bad runs. Your judge may be noisier. If a good run fails on one case, the allowed drop and the regressed-case limit are the settings to tune.

Sources, fetched 2026-12-08: [Experiments](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-agents-experiments.html), [Evaluate agent quality](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-agents-evaluate.html), [Monitor AI agents](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-monitor-ai-agents.html), [Send AI agent telemetry](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-send-ai-agent-telemetry.html), [Agent sessions](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-agent-sessions.html), [Understand Omni pricing](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-understand-pricing.html), [AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/), [Experiments SDK](https://github.com/aws-observability/cloudwatch-omni-experiments-sdk-python) at commit fde5dcb (`GETTING-STARTED.md`, `docs/permissions.md`, `docs/client-side-runs.md`, `docs/datasets.md`, `docs/rules.md`, `docs/agents.md`), [omni-experiments on PyPI](https://pypi.org/project/omni-experiments/).

## Files

| File | Purpose |
|---|---|
| `setup.sh` | Prerequisite checks, `config.yaml`, `uv sync`, the execution role and the results log group |
| `run_gate.sh` | `good` (default), `bad`, `first`, `check` |
| `verify.sh` | `--local`: offline gates. Default: also both runs, after showing the account, Region and cost and asking (`--yes` skips the question), with their exit codes checked; prints PASS |
| `teardown.sh` | Deletes everything and prints a GONE/LEFT line per resource |
| `agent/` | The support agent and its spec file |
| `datasets/cases.jsonl`, `rules/`, `versions/` | Dataset, rules, prompts |
| `iam/` | Trust and permissions policy templates for the execution role |
| `src/r075/report.py` | Verdict and regressed-case printer |
| `tests/` | Report logic with stubbed run records; the agent's HTTP contract with the model stubbed out; setup and teardown ownership checks run against stub `aws` and `uv` commands |
| `demo-script.md` | Presenter guide |

## Security and licence

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

It runs an agent on your machine's loopback interface only and creates an IAM role, a log group and an Omni experiment in your AWS account. Run it in a sandbox account and delete everything with `./teardown.sh` when you are done. Do not put real customer data in the dataset or prompts: they are stored on spans in the account-wide `aws/spans` log group, and each run record in the results log group holds the agent's input and answer. That group uses CloudWatch Logs default encryption; to use your own KMS key, add `--kms-key-id` to its `create-log-group` call in `setup.sh`.

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
