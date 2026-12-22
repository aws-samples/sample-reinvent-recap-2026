# R043 Amazon Bedrock AgentCore: Strands Box support

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r043-strands-box-agentcore.mp4"><img src="video/r043-strands-box-agentcore-poster.jpg" alt="Play the R043 video: Amazon Bedrock AgentCore: Strands Box support (66 s, no sound)" width="480"></a></p>

**Video:** [r043-strands-box-agentcore.mp4](video/r043-strands-box-agentcore.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Strands Box on Amazon Bedrock AgentCore: the same request is refused by default-deny, then allowed after one added policy line, with each decision read from Box's own records.
> * **Needs:** an Apple silicon Mac or Linux ARM64 machine, Docker running, python3. `--dev` and `--real-aws` also need a signed-in AWS session, Node 22 or 24 (20.12 minimum), uv and Bedrock model access.
> * **Run:** `./run.sh --local` (also what `./run.sh` with no flag does): Box Core in a local Docker container, no AWS, $0. Live AWS: `./run.sh --real-aws` (asks first, about 7 minutes; Region defaults to us-west-2, change `region` in `config.yaml`, there is no `--region` flag).
> * **PASS looks like:** round 1 shows `deny    net:connect   example.com:443              <default-deny>`, then `PASS Same program, same request: example.com was refused by default-deny, then allowed by one added permit.`
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it (5 minutes)](#run-it-5-minutes), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

Strands Box is an open source sandbox (Rust, Apache 2.0) that checks every network request, shell command and MCP call an agent makes against a Dogwood policy before it happens, and denies anything the policy doesn't allow. AgentCore Runtime can now run your agent inside Box: the AgentCore CLI's `agent-python-strands-box-container` template writes the Box profile, and on deploy it creates the Runtime and a Box gateway that carries the agent's calls to Amazon Bedrock and to the hosts you allow. Every decision lands in the Runtime's CloudWatch log group.

This demo shows the same request being blocked by default-deny, then allowed after a one-line policy change, and reads each decision back from the box's own records.

| Mode | Command | Needs | What you see | Cost |
|---|---|---|---|---|
| Local (default) | `./run.sh --local` | Docker | Box Core runs a small fetch script in a Linux container. Round 1: `api.github.com` allowed, `example.com` refused with `403 Forbidden` by `<default-deny>`. Round 2: one added permit, both allowed | $0 (no AWS, no model) |
| AgentCore dev | `./run.sh --dev` | Docker, AWS sign-in, Node 20.12+, uv | `agentcore dev` runs the Strands agent in Box. Its `fetch_site` tool is refused GitHub, you add `[egress.github]` to the profile, the same prompt works | A few cents of Bedrock tokens |
| Real AWS | `./run.sh --real-aws` | AWS sign-in | Deploy to AgentCore Runtime, ask for one allowed and one denied host, read the `deny` record with `agentcore logs runtime` | About USD 0.30 per run, remove with `./teardown.sh` |

There is no AWS Emulator mode: Box enforces its policy inside the agent's sandbox, not through an AWS API, and the published Emulator fidelity data marks `InvokeAgentRuntime` as failing. `--local` is the $0 rehearsal instead.

## Run it (5 minutes)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R043-strands-box-agentcore
./run.sh --local              # $0, needs only Docker
./verify.sh --local           # checks the decision records, not the script's words
aws sso login                 # or however you sign in, for --dev and --real-aws
./run.sh --dev                # the AgentCore CLI flow on your machine
./run.sh --real-aws           # asks before deploying; ~7 minutes
./teardown.sh                 # removes the stack and the log groups it leaves
./teardown.sh --check         # read-only: lists what exists (AWS, containers, run files, cache)
./teardown.sh --all --yes     # removes every mode, including the work-dir cache, with no prompts
```

`./setup.sh` runs automatically. It installs the AgentCore CLI (1.6.0) with `npm ci` from the committed lockfile `agentcore-cli/package-lock.json` (install scripts off), Box Core for Linux (v0.4.0) after checking it against the SHA-256 pinned in `local/fetch_release.py`, and the Box CLI with its official installer if `box` is missing (the installer is fetched at the `v0.4.0` tag and run only if it matches the SHA-256 pinned in `setup.sh`; your shell files stay untouched). It creates the AgentCore project in `~/.cache/sample-reinvent-recap-2026/r043`, so nothing large lands in the repo. Another `box_version` needs its SHA-256 added to those two files first.

### Real output, `./run.sh --local` (8 December 2026)

```
==> Round 1: the policy permits api.github.com and nothing else
  github   ALLOWED  HTTP 200: Approachable is better than simple.
  example  BLOCKED  URLError: <urlopen error Tunnel connection failed: 403 Forbidden>
  The box's network decisions (verdict, action, resource, rule):
    permit  net:connect   api.github.com:443           github_connect
    permit  http:request  api.github.com:443/zen       github_request
    deny    net:connect   example.com:443              <default-deny>

==> Round 2: the same program, with one more permit appended (local/allow-example.dw)
  github   ALLOWED  HTTP 200: Accessible for all.
  example  ALLOWED  HTTP 200: <!doctype html><html lang=en><head><meta charset=utf-8>...
  The box's network decisions (verdict, action, resource, rule):
    permit  net:connect   api.github.com:443           github_connect
    permit  http:request  api.github.com:443/zen       github_request
    permit  net:connect   example.com:443              example_connect
    permit  http:request  example.com:443/             example_request

PASS Same program, same request: example.com was refused by default-deny, then allowed by one added permit.
```

### Real output, `./run.sh --dev` (8 December 2026, Claude Sonnet 5.5 on Bedrock)

```
==> Step 1: the Box profile allows no extra host. Asking the agent to fetch github
PASS Application startup complete (port 9491)
  tool calls: fetch_site
  FETCH FAILED: URLError: <urlopen error Tunnel connection failed: 403 Forbidden>
  The fetch failed. The tunnel connection was refused with a 403 Forbidden error, so no content came back from GitHub.
  tokens: 646 in, 106 out
==> Step 2: add one entry to .box/agent/local/profile.toml:
    [egress.github]
    destinations = ["api.github.com"]
PASS Application startup complete (port 9491)
  tool calls: fetch_site
  `fetch_site` returned this for the site "github":
  > Accessible for all.
  tokens: 615 in, 27 out
PASS Denied with 'Tunnel connection failed: 403 Forbidden', then allowed after one profile entry.
```

### Real output, `./run.sh --real-aws` (7 December 2026, us-west-2)

```
==> agentcore build (each allowed host becomes a target on the Box gateway)
  adding gateway target 'egress-github' to 'agent-box-egress' for api.github.com   (first build only)
  built project 'R043Box'
==> agentcore status
  runtime agent deployed
  memory agentMemory deployed
  gateway agent-box-egress deployed
    gateway-target egress-github deployed
    gateway-target bedrock deployed
==> Invoking the deployed agent: one allowed host (github), one that is not (example)
  tool calls: fetch_site, fetch_site
  1. **github**: The call succeeded, but it returned only one sentence: "Anything added dilutes everything else."
  2. **example**: The call failed with `FETCH FAILED: URLError: <urlopen error Tunnel connection failed: 403 Forbidden>`.
  tokens: 790 in, 180 out
==> Box decisions in the Runtime logs (agentcore logs runtime --since 15m --query '"deny"')
  deny    net:connect   example.com:443              <default-deny>  no_match
```

The first deploy took 6 minutes 41 seconds (23:32:35 to 23:39:16 UTC). A wider log query over the same session showed every network decision the box made, including its own calls to AgentCore and Bedrock:

```
   1 deny    net:connect   example.com:443                               <default-deny>           no_match
   1 permit  net:connect   api.github.com:443                            route_github_connect     permitted
  12 permit  net:connect   bedrock-agentcore.us-west-2.amazonaws.com:443 route_agentcore_connect  permitted
   2 permit  net:connect   bedrock-runtime.us-west-2.amazonaws.com:443   route_bedrock-api-key_connect permitted
```

`./teardown.sh` then removed the stack and the three log groups it leaves, and its checks found no Runtime, gateway, memory, ECR repository or Runtime log group left.

## How it works

| Piece | Where | What it does |
|---|---|---|
| `local/box.toml`, `local/policy.dw` | `--local` | A Box Core config that runs `local/fetch_sites.py` with Python, and a policy with two permits for `api.github.com` (`net:connect`, `http:request`). Everything else is denied |
| `local/allow-example.dw` | `--local` round 2 | Two more permits, for `example.com` |
| `patches/fetch_site_tool.py` | `--dev`, `--real-aws` | The `fetch_site` tool from the AgentCore Box guide, added to the template's `app/agent/main.py` |
| `patches/profile_allow_github.toml` | `--dev`, `--real-aws` | The one profile entry that allows `api.github.com`. `agentcore build` turns it into the gateway target `egress-github` |
| AgentCore project `R043Box` | `~/.cache/.../r043/project` | Made by `agentcore create --template agent-python-strands-box-container`. Resources tagged `demo=reinvent-2026-recap`, gateway application logs off |

In the Box profile you list hosts by name (`[egress.github]`), and Box generates the matching permits (`route_github_connect`), which is why the deployed rule names differ from the hand-written local ones.

Deployment is the AgentCore CLI itself (`agentcore build` and `agentcore deploy`, which synthesize one CloudFormation stack, `AgentCore-R043Box-default`). There's no custom infrastructure code.

## Cost and permissions

* **Cost:** `--local` is $0. `--dev` is two short Bedrock calls (about 1,300 input and 130 output tokens). `--real-aws` is a CodeBuild image build, a few seconds of Runtime microVM time, one Bedrock invocation, and CloudWatch Logs: about USD 0.30 per run. Check [AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/). Nothing costs money after `./teardown.sh`, except the ECR repository's KMS key, which stays in *Pending deletion* for 30 days before AWS KMS deletes it.
* **Permissions:** start from `docs/operator-policy.json`, a policy scoped to this demo's names (replace `ACCOUNT_ID` and `REGION`). It is UNVERIFIED: no run has used only that policy, and its names assume `project_name: R043Box`, so change the `R043Box` / `r043box` patterns if you change the project name. It is not least-privilege on its own. It lets you assume the CDK bootstrap roles, so it is bounded by what those roles can do, and in a default bootstrap the CloudFormation execution role has `AdministratorAccess`. To narrow that, bootstrap with `cdk bootstrap --cloudformation-execution-policies <your policy ARN>` or put a permissions boundary on the bootstrap roles. The policy allows `cloudformation:DeleteStack` on the demo stack only; the shared `CDKToolkit` stack gets read actions only. The full documented policy for the AgentCore CLI is in [Use the AgentCore CLI](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-permissions.html#runtime-permissions-cli) if you need more. It covers CloudFormation, the CDK bootstrap roles, CodeBuild, ECR, IAM role creation for the Runtime, gateway, memory and image build, `bedrock-agentcore` control and data plane, CloudWatch Logs, KMS, Lambda and S3 (CDK assets). It also needs `bedrock:InvokeModel` on `global.anthropic.claude-sonnet-5-5` for `--dev`. `teardown.sh` also uses `cloudformation:ListStackResources`, `logs:DeleteLogGroup`, `logs:DescribeLogGroups`, `bedrock-agentcore:ListAgentRuntimes`, `ListGateways`, `ListMemories` and `ecr:DescribeRepositories`.

## Things to know

* **Preview:** the AgentCore guide labels Strands Box as preview, so features and commands can change before general availability. The Box CLI README also lists `box` as preview. Plan on it for experiments, not production workloads.
* **Machines:** Box projects need an Apple silicon Mac or a Linux ARM64 machine for the AgentCore CLI flow. `--local` runs Box Core for Linux ARM64 in Docker.
* **Region:** Box projects run on Runtime platform version V2. The default here is us-west-2, which supports V2 (ARM64). Check [Supported Regions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/agentcore-regions.html) before changing it. The first deploy in a Region bootstraps CDK if needed and turns on CloudWatch Transaction Search. us-west-2 in the test account already had both. To skip Transaction Search, run `agentcore config transactionSearch false`.
* **Logs that outlive the stack:** the Runtime log group (`/aws/bedrock-agentcore/runtimes/<runtime-id>-DEFAULT`), the CodeBuild log group and the Lambda log group CloudFormation marks `DELETE_SKIPPED` stay after the stack is gone. `teardown.sh` records the IDs first, then deletes those log groups by full name, never by prefix, as the guide says.
* **Teardown only removes what this demo made:** the stack whose ID `./run.sh --real-aws` recorded (a stack with the same name that it did not create is reported and left alone, and `--real-aws` refuses to deploy over one), containers carrying the `demo=reinvent-2026-recap-r043` label, and files inside a work dir that has the default layout or the `.r043-demo-work-dir` marker `setup.sh` writes. A `work_dir` that already holds other files is refused by `setup.sh`.
* **Gateway application logs** are kept for 90 days and can hold request and response bodies. The demo sets `"enableApplicationLogs": false` on the Box gateway.
* **Telemetry:** the Box installer and the AgentCore CLI both send usage telemetry by default. `setup.sh` runs `box telemetry off` and `agentcore config telemetry.enabled false` (set `telemetry_off: false` to skip).
* **Docker Desktop on macOS:** Box refuses a state directory on a bind mount, and Docker Desktop's file sharing can keep a stale view of a folder that was deleted and recreated. So `--local` uses no bind mounts: it copies Box Core and the demo files into the container with `docker cp`, keeps `/state` inside it, copies `records.jsonl` out, and removes the container.
* **Box on the Mac host:** the demo doesn't run Box directly on macOS, because macOS refuses to nest a sandbox (`sandbox_apply: Operation not permitted`) when the calling process is already sandboxed, as it is in some agent tools. In an ordinary terminal, the Box CLI runs natively on Apple silicon.
* **The model's wording varies:** the agent paraphrases the 403. The tool output (`FETCH FAILED: ... 403 Forbidden`) and the decision records are the reliable signal, which is what `verify.sh` and `run.sh --dev` check.
* **Containment:** the demo uses the default `contained`. `--containment private-vpc` adds a VPC with no internet path (about USD 88 per month while deployed, per the CLI's estimate), and the VPC stays after the stack is deleted.
* **The Runtime execution role is demo-grade.** It is the role `agentcore create` generates. Box signs gateway calls with it, so an agent that escapes Box can use every permission it has. For real work, follow the [Strands Box best practices](https://aws.amazon.com/blogs/machine-learning/deploy-ai-agents-with-layered-policy-governed-isolation-using-strands-box-on-amazon-bedrock-agentcore-runtime/): add `additionalPolicies` with explicit denies or bring your own `executionRoleArn`, and use `private-vpc`.
* **`--local` container privileges:** Box needs Linux namespaces, so the container runs with `--cap-add SYS_ADMIN` and unconfined seccomp, AppArmor and system paths. It has no bind mounts and runs only this repo's fixed script. Do not reuse that `docker run` line for other code. The image `local_image` is pinned by tag, not by digest.
* **Node.js:** the AgentCore CLI accepts Node 20.12 or later, but Node 20 reached end of life on 2026-04-30. Use Node 22 or 24; `setup.sh` warns below 22.
* **npm audit:** `npm audit` on `agentcore-cli/package-lock.json` reports 0 vulnerabilities thanks to two `overrides` in `agentcore-cli/package.json`. `@aws/agentcore` 1.6.0 pins `@opentelemetry/otlp-transformer` 0.214.0, which pins `@opentelemetry/core` 2.6.1 (GHSA-8988-4f7v-96qf), so the override lifts that subtree to core 2.12.1, the same 2.x major. `@ag-ui/core` 0.0.52 (via `@aws/agent-inspector`) asks for zod 3, which carries GHSA-mrhx-c7xc-m3w5, so `agentcore-cli/package.json` overrides it to the patched zod 4.6.7 that the rest of the tree already uses. Drop the override once `@aws/agent-inspector` moves to an `@ag-ui/core` that accepts zod 4. The CLI only processes your own input.
* **Printed delete commands:** when teardown cannot delete something, it prints a command instead. Some of them match by name prefix (KMS keys, ECR repositories), so check the ID in the command before you paste it.

## Files

| File | What it does |
|---|---|
| `run.sh` | `--local` (default), `--dev`, `--real-aws`, `--logs` |
| `setup.sh` | Checks the machine, Docker, Node and uv; installs the pinned tools into the work dir; creates and patches the AgentCore project |
| `verify.sh` | `--local`: checks the decision records of the latest local run. `--real-aws`: checks the stack, the gateway targets and the Runtime's deny and permit records |
| `teardown.sh` | Removes the local run files and the whole AWS deployment, then checks nothing is left. `--local` for local only, `--purge` also deletes the downloads, `--check` only reports, `--all --yes` removes everything without prompts |
| `agentcore-cli/` | `package.json` and `package-lock.json` that pin the AgentCore CLI and its dependency tree |
| `docs/operator-policy.json` | Demo-scoped IAM policy for the person who runs the scripts (UNVERIFIED, bounded by the CDK bootstrap roles) |
| `lib.sh` | Shared settings from `config.yaml` |
| `config.example.yaml` | Every setting, with defaults |
| `local/` | The `--local` box (`box.toml`, `policy.dw`, `allow-example.dw`, `fetch_sites.py`) and helpers: `decisions.py` (one line per Box decision, local or CloudWatch), `sse_text.py` (the agent's streamed reply as text), `fetch_release.py` (checksum-verified Box download) |
| `patches/` | The `fetch_site` tool, the `[egress.github]` profile entry, and `apply.py`, which applies and reverts them |
| `demo-script.md` | Presenter guide |
| `tests/` | Offline checks |

## Tests

```bash
tests/run-tests.sh
```

Offline (no Docker, AWS or model): `bash -n` on every script, unit tests for the decision and stream parsers, the project patcher and the checksum lookup, and checks on the shape of the box config, policy and patches. It ends with `All checks passed.`

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
