# R045 Claude Managed Agents for Amazon Bedrock: a long-running agent in your account

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r045-claude-managed-agents.mp4"><img src="video/r045-claude-managed-agents-poster.jpg" alt="Play the R045 video: Claude Managed Agents for Amazon Bedrock: a long-running agent in your account (66 s, no sound)" width="480"></a></p>

**Video:** [r045-claude-managed-agents.mp4](video/r045-claude-managed-agents.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Claude Managed Agents for Amazon Bedrock (preview): an agent reads `sales.csv` from S3, finds the top 3 products with Python in a container on AgentCore Runtime in your account, and writes a chart and `summary.md` back, shown as a step timeline plus the CloudTrail trail.
> * **Needs:** AWS CLI v2 signed in with an IAM role session (IAM users and root get 403), Docker running with buildx, python3, unzip, Bedrock model access.
> * **Get it:** `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git`, then `cd sample-reinvent-recap-2026/R045-claude-managed-agents`. Every command below runs from that folder.
> * **Run:** `./setup.sh` once (10 to 15 minutes the first time), then `./run.sh` (live AWS is the default, about 1 minute). Region defaults to us-east-1; override with `--region` or `region` in `config.yaml`. Offline rehearsal: `./run.sh --dry-run` prints the request bodies with no AWS calls.
> * **PASS looks like:** the timeline ends with `STATUS  idle (end_turn)`, then `./verify.sh` prints `OK summary matches` and `PASS summary.md matches the top 3 products computed from data/sales.csv`.
> * **Teardown:** `./teardown.sh` removes what this demo created (agents are archived, not deleted); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Modes](#modes), [Run it in 5 minutes](#run-it-in-5-minutes), [Cost](#cost), [Things to know](#things-to-know)

Claude Managed Agents for Amazon Bedrock (public preview, announced 1 December 2026) is Anthropic's managed agent service, operated by AWS. You define an agent (model, system prompt, tools, the IAM role its sessions run as), start a session and send it messages. The service runs the agent loop and calls Claude. The agent's tools (`bash`, file tools) run in a container in your own account, on an Amazon Bedrock AgentCore Runtime, with one container per session.

**What this demo shows:** one task, end to end. The agent reads `sales.csv` from S3, works out the top 3 products by revenue with Python, draws a chart and writes `summary.md`, both back to S3. The script prints each step as a timeline, downloads the results and checks the numbers against its own calculation. CloudTrail then shows the work running in the account under your own roles.

## Modes

| Mode | Command | Needs | Status |
|---|---|---|---|
| Real AWS (default) | `./setup.sh` then `./run.sh` | AWS role session, Docker | Verified end to end (below) |
| Dry run | `./run.sh --dry-run` | nothing | Prints the three request bodies, no AWS calls |
| Emulator | `./run.sh --emulator` | - | Not available: AWS Emulator has no model of this service (the agent loop runs in the service), so the flag explains that and exits 0 |

## Run it in 5 minutes

Prerequisites: AWS CLI v2 signed in with an **IAM role session** (IAM Identity Center or an assumed role; the API returns 403 for IAM users and root), Docker running with buildx, python3, unzip. Region `us-east-1` (any of the 14 preview Regions works, set `region` in `config.yaml` or pass `--region`).

```bash
cp config.example.yaml config.yaml   # optional, every key has a default
./setup.sh                           # about 10-15 minutes the first time (image build and push, runtime)
./run.sh                             # about 1 minute
./verify.sh --cloudtrail             # CloudTrail events can lag a few minutes
./teardown.sh --yes
./teardown.sh --check                # read-only: list what exists, delete nothing
./teardown.sh --all --yes            # everything, no prompts, including local Docker images and the download cache
```

`setup.sh` creates: an S3 bucket with `inputs/sales.csv`; AWS's own CloudFormation template from the tool runner bundle (session role `ClaudeManagedAgentsSessionRole`, tool runner role `CmaToolRunnerRuntimeRole`, ECR repository, caller policy, AgentCore Runtime on platform version V2); and the tool runner image, which is AWS's S3-mount image plus `python3` and `matplotlib` so the agent can analyse data and draw a chart. There is no CDK: setup is shell, AWS CLI and one CloudFormation stack. `setup.sh` extracts and deploys the AWS bundle only when its SHA-256 equals the pinned `bundle_sha256` (set in `lib.sh`, override in `config.yaml`; the pin is the bundle downloaded on 2026-12-09), and it fails closed otherwise. To move to a newer bundle, read its `tool-runner/cma-account.yaml` first, then change the pin.

## Real output (verified run, us-east-1, `us.anthropic.claude-haiku-5-5`)

```text
agent    agent_01CauBfTE5JbAA9yrgu2zSfh v1 model=us.anthropic.claude-haiku-5-5
session  sesn_01AjgLEY7Lu7vwUSKat7wQ6SRr9K role=arn:aws:iam::<account>:role/ClaudeManagedAgentsSessionRole
sent task; streaming events (first message starts the container, give it a moment)

[    1s] STATUS  running
[   11s] TOOL    bash: cd /mnt/inputs && ls -la && head -5 sales.csv && wc -l sales.csv && python3 -c "import matplotlib; ...
[   25s] RESULT  total 34 drwxr-xr-x. 2 nobody nogroup 0 Dec 7 23:42 . ...
[   26s] TOOL    bash: cd /mnt/inputs && python3 -c " import csv from collections import defaultdict rev=defaultdict(float); ...
[   27s] RESULT  rows ok 600 bad 0 [] dup ids 0 products 8 'Aurora Laptop' 228,624.00 'Nimbus Phone' 178,976.00 ...
[   28s] PLAN    (reasoning)
[   33s] TOOL    bash: cd /mnt/outputs && python3 -c " import csv, matplotlib matplotlib.use('Agg') ...
[   38s] RESULT  # Top 3 products by total revenue | Rank | Product | Total revenue (USD) | ...
[   40s] AGENT   The top three products by total revenue, in order: 1. **Aurora Laptop**: $228,624 2. **Nimbus Phone**: $178,976 3. **Orbit Watch**: $72,243 ...
[   40s] STATUS  idle (end_turn)

usage    {"active_seconds": 39.0, "input_tokens": 12, "output_tokens": 1951, "cache_read_input_tokens": 9350, ...}
outputs  s3://r045-cma-<account>-us-east-1/outputs/sesn_01AjgLEY7Lu7vwUSKat7wQ6SRr9K/
2026-12-07 23:42:48        376 summary.md
2026-12-07 23:42:48      38522 top3.png
```

`./verify.sh` then prints `OK summary matches` (top 3 and their totals recomputed from `data/sales.csv`). The first message took about 10 seconds to produce the first tool call because the service starts the session's container on first use.

### CloudTrail evidence (Event history, management events, a few minutes after the run)

```text
CreateAnthropicAgent               bedrock.amazonaws.com   <your role session>   (you create the agent)
CreateAnthropicSession             bedrock.amazonaws.com   <your role session>
AssumeRole  (ClaudeManagedAgentsSessionRole)  sts.amazonaws.com  by bedrock.amazonaws.com
AssumeRole  (CmaToolRunnerRuntimeRole)        sts.amazonaws.com  by bedrock-agentcore.amazonaws.com
CreateAnthropicSessionConnection   bedrock.amazonaws.com   assumed-role/CmaToolRunnerRuntimeRole/AgentCore-MicroVM-...
DeleteAnthropicSession             bedrock.amazonaws.com   <your role session>
```

What this proves: the service assumes **your** session role for the session, the container that ran the code runs as **your** tool runner role in **your** AgentCore Runtime, and every API call is attributed. Model calls and session event reads are data events and are not in Event history; the docs say CloudTrail data events for them are not available yet. For per-step detail use the event stream, or turn on CloudWatch traces for the project (not done here, it needs Transaction Search).

## Cost

No extra charge for the service in preview. You pay for Claude tokens (this run: 12 input, 9,350 cache-read, 4,294 cache-write and 1,951 output tokens, a few cents on Haiku), AgentCore Runtime for the 39 active seconds, and S3 and ECR storage (cents). Left deployed, ECR storage and CloudWatch Logs for the runtime keep billing a little, so run `./teardown.sh` when you finish.

## Least-privilege permissions

* **Caller** (runs `run.sh`): an IAM role session with the `ClaudeManagedAgentsCaller` policy from the docs (`bedrock:*Anthropic*` on the project, `bedrock:TagResource` for tags, `iam:PassRole` on the session role with `iam:PassedToService=bedrock.amazonaws.com`), plus `s3:GetObject`/`ListBucket` on the demo bucket to download outputs. `setup.sh` and `teardown.sh` create and remove IAM roles, an ECR repository, a runtime and a bucket, and need the permissions in [`docs/operator-policy.json`](docs/operator-policy.json), which covers the caller permissions above too: replace `REGION` and `ACCOUNT_ID` and attach it to the role you sign in with. If you change `name_prefix`, `bucket_name` or `stack_name` in `config.yaml`, also replace `r045-cma-ACCOUNT_ID-REGION` (the bucket, in the `DemoBucket` and `SessionS3Mounts` statements) and `r045-claude-managed-agents` (the stack, in `DemoStack`) with your values. The policy has not been tested on its own, only alongside broader permissions. It is not account administrator access, but it is administrator access over the two stack roles: whoever holds it can write their inline policies and trust policies (`iam:PutRolePolicy`, `iam:UpdateAssumeRolePolicy`), so give it only to people you would trust with those roles. `iam:AttachRolePolicy` is limited to the stack's own `ClaudeManagedAgentsCaller` policy. `iam:PassRole` is limited to the two stack roles and to the service that receives each. The bucket and the stack are tagged `demo=r045-claude-managed-agents`, and setup and teardown touch only a bucket or stack that carries the tag (on `r045-*` names they also accept `demo=reinvent-2026-recap`, the tag earlier versions wrote).
* **Session role** (`ClaudeManagedAgentsSessionRole`): model invocation and `InvokeAgentRuntime` on `cma_tool_runner-*` only.
* **Tool runner role**: with the template's `S3Bucket` parameter it can list and read `inputs/` (the demo points the template's skills-folder parameter at `inputs`) and read and write only `outputs/<its own session id>/`.

## Things to know

* **Preview.** The API, IAM action names and endpoints can change before general availability. Review the [preview limitations](https://docs.aws.amazon.com/bedrock/latest/userguide/claude-managed-agents-bedrock-limitations.html). Available in 14 Regions; `setup.sh` refuses others.
* **Role credentials only.** The API answers 403 to IAM users and root. A default SSO session works.
* **Agents are archived, not deleted.** `teardown.sh` archives them (they remain listed as archived). Sessions are deleted at the end of every run.
* **Tools are real shell access.** The model runs `bash` in the container as the tool runner role's identity, with a public network. The demo role only reaches its own bucket folders; read [Protect the tool runner](https://docs.aws.amazon.com/bedrock/latest/userguide/claude-managed-agents-bedrock-security.html) before pointing agents at content you do not control. The agent's tools run with `always_allow` (no confirmation step), which is acceptable here only because `sales.csv` is generated, trusted data. For real data, use a private network mode, a narrower toolset or `ask` permissions.
* **Files the model writes are untrusted.** `verify.sh` reads `summary.md` as text and checks only the PNG signature of `top3.png`. Treat both as untrusted input if you open them in another viewer.
* **Bucket hardening.** The bucket blocks public access, uses S3's default encryption and has a bucket policy that denies requests without TLS. Versioning and access logs are left off as out of scope for a demo.
* **One deployment per account.** AWS's template creates the roles, the `ClaudeManagedAgentsCaller` policy and the `cma-tool-runner` repository under fixed names, so a second stack in the same account collides, and deleting the stack removes those account-wide names.
* **Cleanup matches by name.** `teardown.sh` deletes the sessions and archives the agents whose names come from `name_prefix`. Two people who run the demo in the same account and Region with the same prefix clean up each other's agents and sessions, so each should set their own `name_prefix`.
* **Output varies between runs.** The checker tolerates wording differences but looks for the three product names in order and totals within 0.5 percent.
* **Runtime log group.** AgentCore creates `/aws/bedrock-agentcore/runtimes/cma_tool_runner-*` outside the stack. `teardown.sh` deletes only the log groups of this stack's runtime, read from the stack before it is deleted. If the stack is already gone, it lists matching log groups and prints the delete command for you to run.
* **First runtime in an account** creates the service-linked role `AWSServiceRoleForBedrockAgentCoreRuntimeIdentity`. Teardown leaves it (shared, free).
* The image is about 330 MB compressed (python3 and matplotlib from Debian packages); the first push takes a few minutes.

## Files

| File | What it is |
|---|---|
| `setup.sh` / `teardown.sh` | One command up, one command down (idempotent) |
| `run.sh` | Runs the demo; `--dry-run`, `--emulator` (explains), `--model`, `--keep-session` |
| `verify.sh` | Checks the outputs against `data/sales.csv`; `--cloudtrail` shows the audit trail |
| `src/cma.py` | Stdlib client: SigV4 (service `bedrock`), SSE parsing, event formatting |
| `src/run_agent.py` | Create agent, create session, stream events, download outputs |
| `src/cleanup.py`, `src/check_summary.py`, `src/trail_filter.py` | Session/agent cleanup, answer check, CloudTrail filter |
| `image/Dockerfile` | AWS's S3-mount tool runner image plus python3 and matplotlib |
| `data/make_sales.py`, `data/sales.csv` | Deterministic 600-order dataset |
| `config.example.yaml` | Optional settings (profile, region, model, names) |
| `docs/operator-policy.json` | Least-privilege IAM policy for whoever runs `setup.sh`, `run.sh` and `teardown.sh` |
| `tests/run-tests.sh` | Offline checks, ends with "All checks passed." |

## Tests

```bash
tests/run-tests.sh
```
Offline: shell syntax, unit tests (SSE parsing, event formatting, SigV4 headers, request bodies against the documented field rules, the summary checker), dry run, help and error paths.

## Sources

[User guide](https://docs.aws.amazon.com/bedrock/latest/userguide/claude-managed-agents-bedrock.html), [API reference](https://docs.aws.amazon.com/bedrock/latest/userguide/claude-managed-agents-bedrock-api-reference.html), [S3 folders and files](https://docs.aws.amazon.com/bedrock/latest/userguide/claude-managed-agents-bedrock-s3-folders-and-files.html), [Claude platform docs](https://platform.claude.com/docs/en/managed-agents/amazon-bedrock).

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
