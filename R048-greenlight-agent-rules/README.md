# R048 AWS Greenlight: generate, review and enforce rules for an agent

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

**Status: Built, partly run on real AWS; not verified.** Offline gates, `cdk synth`, and the Strands Rust agent against a local stand-in gateway pass (8 December 2026). On 8 December 2026 in us-west-2 the stack deployed, the Rust agent called the real gateway with SigV4 and a per-task policy session ID, and both refunds (50 and 500 USD) went through while the engine was in `LOG_ONLY`. The Greenlight session did not produce a policy set, so no policy was approved or applied, and `./verify.sh` stopped at "engine is not enforcing". Teardown removed everything. The remaining step is the human-run Greenlight session in `prompts.md`.

<p align="center"><a href="video/r048-greenlight-agent-rules.mp4"><img src="video/r048-greenlight-agent-rules-poster.jpg" alt="Play the R048 video: AWS Greenlight: generate, review and enforce rules for an agent (65 s, no sound)" width="480"></a></p>

**Video:** [r048-greenlight-agent-rules.mp4](video/r048-greenlight-agent-rules.mp4), 65 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Greenlight (preview) writes policies for an agent from a written procedure, you review and approve them, and an Amazon Bedrock AgentCore gateway then allows a 50 USD refund and denies a 500 USD refund that has no approval.
> * **Needs:** offline: uv and Rust (cargo); `./verify.sh --local` also needs Node 20+. Live AWS: macOS or Linux, a signed-in AWS session, Bedrock model access, the Dogwood CLI and the Kiro CLI with the Greenlight power (never run Kiro with `--trust-all-tools`).
> * **Run:** `./run.sh --local` calls a stand-in gateway on 127.0.0.1, no AWS, $0. Live AWS: the [step-by-step runbook](#run-it-yourself-step-by-step) (`./setup.sh`, the Greenlight session in Kiro, then `./run.sh`, which with no flag runs the agent against the deployed gateway). Region defaults to us-west-2; override with `export AWS_REGION=us-east-1` or `region` in `config.yaml` (config wins; there is no `--region` flag).
> * **PASS looks like:** `DECISION ALLOWED amount=50 order_id=A-1001 ...` and `DECISION DENIED amount=500 order_id=A-1002 ...`; `./verify.sh --local` ends with `PASS Local verification passed.`
> * **Teardown:** `./teardown.sh` removes what this demo created in AWS (this teardown has no `--check` flag); first, in Kiro: `remove my policies from the gateway`. `--local` creates nothing in AWS.
> * **More:** [Run it yourself, step by step](#run-it-yourself-step-by-step), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

A refund desk agent, written with the Strands Agents SDK for Rust, has one tool: `issue_refund(amount, order_id, approved_by)` on an Amazon Bedrock AgentCore gateway. The shop's procedure, `docs/sop.md`, says a refund over 100 USD needs a manager's approval. In the Kiro CLI with the AWS Greenlight power, you ask Greenlight to write policies from that SOP and the agent's recorded calls, review the gaps and conflicts it reports, approve, and turn them on. Then a 50 USD refund goes through and a 500 USD refund with no approval is denied by the gateway before the Lambda tool runs.

AWS Greenlight is in **public preview** and subject to change. It runs inside your coding agent and has no API, so AWS Emulator is not used by this demo.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| Offline | `./verify.sh --local` | uv, Rust, Node 20+ | Gates, `cdk synth`, and the Rust agent against a stand-in gateway: 50 ALLOWED, 500 DENIED. $0 |
| Real AWS | the runbook below | AWS sign-in, Greenlight, Dogwood CLI, Kiro CLI | The same two decisions from the real gateway, enforced by your approved policy set |

**Pre-bake for live use.** Building the first proposal takes about 10 minutes, and log delivery can take up to 15 minutes to start. Approve and apply before the talk; show the deny live.

**Never run the coding agent with `--trust-all-tools` or `/tools trust-all`.** Kiro would then run Greenlight's approve and apply commands without asking you.

## Run it yourself, step by step

Every command runs from a terminal on macOS or Linux (Windows is not supported by Greenlight yet).

1. **Prerequisites.** A C compiler (`xcode-select --install` on a Mac; gcc, unzip, tar, curl on Linux), then Rust via rustup, uv, Node 20+, the AWS CLI v2 and the Kiro CLI:

   Install each from its own page, and read what an installer does before you run it:

   * Rust (rustup): https://rustup.rs
   * uv: https://docs.astral.sh/uv/getting-started/installation/
   * Node 20+: https://nodejs.org
   * AWS CLI v2: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html
   * Kiro CLI: https://kiro.dev/docs/cli/

   Expected: `cargo --version`, `uv --version`, `node --version`, `aws --version`, `kiro-cli --version` all print.

2. **Install Greenlight** (its documented installer; it shows a plan and waits for Return; choose Kiro when it asks). The URL ends in `latest`, so its content changes over time. Download it, read it, then run it. Do not pipe it into a shell:

   ```bash
   curl --proto '=https' --tlsv1.2 -fsSLo greenlight-install.sh https://downloads.aws.com/aws-greenlight/plugins/LTS/latest/install.sh
   shasum -a 256 greenlight-install.sh      # sha256sum on Linux; note it
   less greenlight-install.sh
   bash greenlight-install.sh
   ```

   `./setup.sh --install-greenlight` does the same: it downloads the file, prints its SHA-256 and asks before running it. Set `GREENLIGHT_INSTALLER_SHA256` to a hash you have checked and it runs only if the hash matches. This demo has no published known-good hash to point you to (the URL is `latest`, so the file changes between releases). The hash only proves the file did not change between your check and the run: read the installer with `less` before you say yes.

   If it prints a `PATH` line, add it to your shell's startup file and open a new terminal.

3. **Build the Dogwood CLI 1.1.0** (a few minutes):

   ```bash
   rustup toolchain install 1.97.1
   cargo +1.97.1 install --locked --root ~/policy-builder-deps dogwood-cli@1.1.0
   ~/policy-builder-deps/bin/dogwood --version      # expected: dogwood 1.1.0
   ls ~/.kiro/powers/installed/greenlight-for-agents  # expected: the power's files
   ```

4. **Clone and pick your account and Region** (a test account; a Greenlight Region, see "Things to know"):

   ```bash
   git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
   cd sample-reinvent-recap-2026/R048-greenlight-agent-rules
   export AWS_PROFILE=YOUR_PROFILE AWS_REGION=us-west-2
   aws sts get-caller-identity                       # expected: your account and role
   ```

   CDK must be bootstrapped once in that Region: `cdk bootstrap aws://ACCOUNT_ID/us-west-2`.

5. **Set up**: checks the tools, builds the Rust agent, deploys stack `r048-refund-gateway` (asks first), sends five normal refunds so Greenlight has calls to learn from, and prints your Step 3 commands filled in:

   ```bash
   ./setup.sh
   ```

   Expected, near the end: `Gateway r048-refund-gateway-... ready, policy engine ... in LOG_ONLY mode`, five `DECISION ALLOWED` lines (the engine only logs at this point), the filled-in permission commands, then `PASS Setup complete.`

6. **Give your profile Greenlight's permissions** (Greenlight guide, Step 3). Run the `sh scripts/run aws.permissions policy ...` command that `setup.sh` printed, then attach the two policies to the role your profile signs in as:

   ```bash
   jq .read ~/greenlight-policies.json > ~/greenlight-read.json
   jq .enforce ~/greenlight-policies.json > ~/greenlight-enforce.json
   aws iam put-role-policy --role-name YOUR_ROLE --policy-name greenlight-read --policy-document file://$HOME/greenlight-read.json
   aws iam put-role-policy --role-name YOUR_ROLE --policy-name greenlight-enforce --policy-document file://$HOME/greenlight-enforce.json
   ```

   Also add the `permissions.yaml` rule that `setup.sh` printed to `~/.kiro/settings/permissions.yaml`, so Kiro always asks before approve and apply.

7. **Generate, review, approve, apply** (Greenlight guide, Steps 4 to 6), in a new terminal:

   ```bash
   cd ~/.cache/sample-reinvent-recap-2026/r048/greenlight-project
   kiro-cli chat      # add --v3 if you set Kiro to its v2 engine
   ```

   Type the prompts in [prompts.md](prompts.md), in order. Greenlight opens each step (Agent, Sources, Clarifications, Decisions, Approval, Enforcement) as a page in your browser. Review the **gaps and conflicts** on the Clarifications page and the **Requirements** tab of the Approval report. **You** choose Approve (`approve`) and Enforce (`enforce it in log only`, then `promote`); Kiro asks before each one. Expected at the end: Greenlight reports version 1 enforced on the gateway, with policies named `pb_...`.

8. **Run the demo**: the Rust agent takes two customer tasks, each with its own policy session ID:

   ```bash
   ./run.sh
   ```

   Expected:

   ```text
   TASK session=<first 8 chars of the session ID> model=global.anthropic.claude-sonnet-4-6 | Hi, order A-1001: ... refund 50 USD.
   DECISION ALLOWED amount=50 order_id=A-1001 approved_by=- session=<first 8 chars of the session ID> | {"status": "REFUNDED", ...}
   AGENT | ...
   TASK session=<first 8 chars of the session ID> ... | Order A-1002, ... Refund the full 500 USD now please.
   DECISION DENIED amount=500 order_id=A-1002 approved_by=- session=<first 8 chars of the session ID> | AuthorizeActionException - Tool Execution Denied: ...
   AGENT | ...
   ```

   `./run.sh --direct` sends the same two refunds without the model.

9. **See where decisions are logged.** `run.sh` prints the list: `~/.cache/sample-reinvent-recap-2026/r048/decisions.log` (one line per call), the gateway's application logs (`aws logs tail --region us-west-2 /aws/vendedlogs/bedrock-agentcore/gateway/APPLICATION_LOGS/r048-refund-gateway --since 15m`), the `PolicyBuilder-<gateway-id>` CloudWatch dashboard, and in Kiro `what did it deny?`.

10. **Verify** (the pass/fail check):

    ```bash
    ./verify.sh
    ```

    Expected: `policy engine mode on r048-refund-gateway-...: ENFORCE`, the `pb_...` policies listed as `ACTIVE`, `PASS 50 USD ... expected ALLOWED, got ALLOWED`, `PASS 500 USD ... expected DENIED, got DENIED`, then `PASS Verification passed.`

11. **Tear down.** First, in Kiro: `remove my policies from the gateway`. Then:

    ```bash
    ./teardown.sh
    ```

    It follows Greenlight's [Clean up](https://docs.aws.amazon.com/greenlight/latest/userguide/clean-up.html) page for AWS (remaining policies, the `PolicyBuilder-<gateway-id>` dashboard, the `greenlight/` results, and optionally the versioned `greenlight-results-<account>-<region>` bucket), runs `cdk destroy`, deletes the two log groups by full name, and prints `GONE` per resource. Greenlight's results bucket and its `greenlight/` folder are shared by every Greenlight project in the account and Region, so teardown **keeps them** (`KEPT` lines), even with `--yes`. Add `--delete-results` to delete the `greenlight/` folder, or `--delete-results-bucket` to delete the whole bucket (you type its name to confirm). Expected last line: `PASS Teardown complete, nothing left.` It then prints the three commands that remove Greenlight from your computer (`kiro-cli powers uninstall greenlight-for-agents`, the uv cache, `rm -rf ~/aws-greenlight-for-agents ~/policy-builder-deps ~/.local/bin/dogwood`); run them yourself if you want. Also delete the `greenlight-read` and `greenlight-enforce` inline policies from your role.

## How it works

| Piece | Where | Why |
|---|---|---|
| Strands Rust agent | `agent/` (`strands` 0.1.0) | `Agent::builder()` with the Bedrock model, a system prompt, and one `FunctionTool` named `issue_refund` |
| Gateway client | `agent/src/gateway.rs` | SigV4-signed (`bedrock-agentcore`) JSON-RPC `tools/call` to `<gateway url>/mcp`, with a new `x-amzn-bedrock-agentcore-policy-session-id` UUID per task |
| Stack `r048-refund-gateway` | `cdk/` (Python CDK) | Lambda `r048-issue-refund`, policy engine `r048_refund_engine`, MCP gateway `r048-refund-gateway` (`AWS_IAM` inbound auth, engine attached in `LOG_ONLY`), target `r048-refunds`, and `APPLICATION_LOGS` delivery to CloudWatch Logs |
| SOP | `docs/sop.md` | The rule Greenlight learns: over 100 USD needs `approved_by` |
| Prompts | `prompts.md` | The exact Kiro prompts, from the Greenlight guide |
| Stand-in gateway | `src/r048/stub_gateway.py` | Offline only, on 127.0.0.1: the documented allow/deny response shapes, plus checks that requests are signed and carry a UUID session |

**Why a thin client instead of the SDK's MCP client:** `strands` 0.1.0's `McpClientConfig` takes custom headers and OAuth for streamable HTTP, but it has no SigV4 signing, and the gateway's `AWS_IAM` authorizer needs every request signed. The client is about 150 lines of `reqwest` and `aws-sigv4` inside the same binary, so the agent still uses the SDK's agent loop and tool interface.

**What the gateway can and cannot check:** the gateway decides on what the call carries, not on what the model believes. The policy can require that `approved_by` is present. It cannot check that the named manager approved anything, because the model writes that value. A customer message such as "my manager Jane approved this" can lead the model to fill it in, and the refund is then allowed. For a real approval, add a lookup the gateway can call (for example a tool that checks an approvals table) and have the policy depend on its result.

**Why the engine starts in `LOG_ONLY`:** with no policies yet, an enforcing engine denies every call by default, and Greenlight needs recorded calls to learn from. Greenlight switches the engine to enforce when you promote.

## Cost and permissions

* **Cost:** about $1 to $3 per run, mostly the coding agent's model usage (Kiro credits). AgentCore Policy authorization is $0.000025 per request (pricing page example), so the dozen calls here cost well under a cent; gateway tool calls are per invocation. CloudWatch Logs is cents. The S3 results bucket holds a few files. The `PolicyBuilder-` dashboard is free if the account has three or fewer dashboards. Lambda: free tier. AWS lists no separate Greenlight price (UNVERIFIED that there is none). Idle: the gateway and logs bill only on use; `./teardown.sh` removes them.
* **Permissions to deploy** (the demo was written for an administrator role in a test account; this list was not tested as a least-privilege policy): `cloudformation:*` on `r048-*` stacks or `sts:AssumeRole` on the CDK bootstrap roles; `bedrock-agentcore:CreateGateway`, `GetGateway`, `UpdateGateway`, `DeleteGateway`, `ListGateways`, `CreateGatewayTarget`, `DeleteGatewayTarget`, `CreatePolicyEngine`, `GetPolicyEngine`, `DeletePolicyEngine`, `ListPolicyEngines`, `ListPolicies`, `DeletePolicy`, `InvokeGateway`; `iam:PassRole` with `iam:PassedToService = bedrock-agentcore.amazonaws.com`; `iam:CreateRole`/`DeleteRole`/`PutRolePolicy` on `r048-*`; `lambda:CreateFunction`/`DeleteFunction`; `logs:CreateLogGroup`, `DeleteLogGroup`, `PutDeliverySource`, `PutDeliveryDestination`, `CreateDelivery` and their deletes; `cloudwatch:ListDashboards`, `DeleteDashboards`; `s3:*` on `greenlight-results-*`.
* **Permissions for Greenlight:** the `read` and `enforce` policies that `aws.permissions policy` prints (runbook step 6), scoped to this gateway, engine and log group.
* **Gateway role** `r048-gateway-role` with the customer managed policy `r048-gateway-policy` (deploy also needs `iam:CreatePolicy`, `DeletePolicy`, `AttachRolePolicy`, `DetachRolePolicy` on `r048-*`): trusts `bedrock-agentcore.amazonaws.com` with `aws:SourceAccount` and `aws:SourceArn`; `lambda:InvokeFunction` on the tool; `GetPolicyEngine`, `AuthorizeAction`, `PartiallyAuthorizeActions` and `GetWorkloadAccessToken` scoped to this engine and `r048-refund-gateway-*`, as in [Policy IAM permissions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/policy-permissions.html). No function URL, no public endpoint; the gateway accepts only SigV4-signed callers.

## Things to know

* **Regions:** us-east-1, us-east-2, us-west-2, eu-central-1, eu-west-1, eu-north-1, ap-southeast-2 ([Setting up](https://docs.aws.amazon.com/greenlight/latest/userguide/setting-up.html)).
* **What leaves your computer:** Kiro sends what Greenlight reads, including recorded tool calls, to its model provider. The demo's data is made up. The `.greenlight` folder holds copies of tool calls; it lives in the work dir, outside the repo, and teardown deletes it.
* **Model ID:** `MODEL_ID` (or `model_id` in `config.yaml`) overrides the agent's model. The default `global.anthropic.claude-sonnet-4-6` is the Strands Rust SDK's own Bedrock default; check it is enabled in your account: `export MODEL_ID=YOUR_MODEL`.
* **Cargo.lock** is committed, and every build is `--locked` to it. `Cargo.toml` pins `strands = "=0.1.0"`.
* **Python and npm dependencies float below the top level.** `pyproject.toml` pins every direct dependency exactly, but `uv.lock` is git-ignored, so their own dependencies resolve fresh on each `uv sync`. The CDK CLI is installed by exact version with no npm lockfile, and `--no-audit` skips npm's advisory check. Run `uvx pip-audit` and `npm audit --prefix ~/.cache/sample-reinvent-recap-2026/r048-cdk-cli` yourself if you need that check.
* **CDK CLI:** aws-cdk-lib 2.278.0 needs CDK CLI 2.1149.0+. `setup.sh` installs that version into `~/.cache/sample-reinvent-recap-2026/r048-cdk-cli`; teardown removes it.
* **Proposal quality varies run to run.** Check the proposal with the `check:` questions in `prompts.md` before you approve.
* **Rounding:** the gateway rounds amounts to 4 decimal places, so Greenlight may ask about a call just over 100 USD. **Keep the cap** is fine for this demo.

### UNVERIFIED

* Greenlight's proposal, approve, apply, and both decisions on the real gateway under enforcement. Not run yet (deploy and both calls in `LOG_ONLY` ran on 8 December 2026, see Status).
* That the gateway accepts the agent's SigV4 signature with signing name `bedrock-agentcore` (docs show SigV4 for `AWS_IAM`; the signing name follows the service's IAM prefix).
* That the CloudFormation `GatewayUrl` output is the base URL without `/mcp` (`lib.sh` adds `/mcp` only when missing).
* That a denied call returns the documented body (`result.isError: true`, text starting `AuthorizeActionException`) for `AWS_IAM` gateways as it does for JWT ones; the agent also accepts the same text in a JSON-RPC `error`.
* The exact IAM list for deploy and for Greenlight (Greenlight prints its own).
* That Greenlight has no separate charge.
* That Greenlight offers to switch an engine in `LOG_ONLY` to enforce on `promote` (the guide says it tells you and offers to switch it).

Sources, fetched 2026-12-08: [Greenlight Setting up](https://docs.aws.amazon.com/greenlight/latest/userguide/setting-up.html), [Add your first policies to an AI agent](https://docs.aws.amazon.com/greenlight/latest/userguide/getting-started.html), [Clean up](https://docs.aws.amazon.com/greenlight/latest/userguide/clean-up.html), [Use a gateway with Policy](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/use-gateway-with-policy.html), [Policy IAM permissions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/policy-permissions.html), [Inbound authorization](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/gateway-inbound-auth.html), [Gateway observability](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/observability-configure.html), [Lambda targets](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/gateway-add-target-lambda.html), [AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/), [Strands Rust quickstart](https://strandsagents.com/docs/user-guide/sdk/quickstart/rust/index.md), crates.io `strands` and `strands-harness` 0.1.0 (published 2026-12-01), botocore 1.44.20 `bedrock-agentcore-control` model.

## Files

| File | What it is |
|---|---|
| `setup.sh` | Tools check (`--install-greenlight` runs the documented installer and Dogwood build), agent build, `cdk deploy`, seed calls, prints the human steps |
| `run.sh` | Agent mode (default), `--direct`, `--seed`, `--local` |
| `verify.sh` | `--local` offline gates; no flag adds the real-AWS check |
| `teardown.sh` | Greenlight Clean up (AWS part) plus the stack removal, with leftover proof; keeps the shared results bucket unless you pass `--delete-results` or `--delete-results-bucket` |
| `.ash.yaml` | Three reasoned suppressions for the ASH security scan of the synthesized template |
| `prompts.md` | Exact Kiro prompts |
| `demo-script.md` | Presenter guide |
| `agent/` | Strands Rust agent |
| `cdk/`, `lambda/` | Stack and tool |
| `src/r048/`, `tests/` | Stand-in gateway, decision checks, bucket cleanup, and their tests |

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
