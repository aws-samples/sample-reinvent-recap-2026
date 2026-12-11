# AWS re:Invent re:Cap 2026 Samples

Small, runnable demos for the releases in the AWS re:Invent 2026 re:Cap. Download one, run it on your machine, and see what a release does. This is sample code for learning and events, not for production use. Work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before you deploy any of it.

> **Cost warning.** Demos that run in your AWS account create billable resources. Each demo lists its cost estimate below. Run the demo's own `./teardown.sh` when you are done, and `./teardown.sh --check` (where the demo has it) to confirm nothing is left.

## Run one demo in 5 minutes

Presenting a re:Cap and want to show one release live? Pick a row in the table below, check its prerequisites, and follow the three steps. Every demo folder starts with a **Quick start** box with the same information and what a pass looks like on screen.

### 1. One-time prerequisites

Install only what your demo's **Needs** column lists.

| Tool | Needed by | Check |
|---|---|---|
| AWS CLI v2, 2.43 or later (R035 needs a release from 1 Dec 2026 or later) | every demo that calls AWS or the Emulator | `aws --version` |
| A signed-in AWS session | every live AWS mode | `aws sts get-caller-identity` |
| uv (installs Python 3.12+ for you) | the Python demos | `uv --version` |
| Python 3 | the demos that list python3 | `python3 --version` |
| Docker, running | every Emulator mode and the local container demos | `docker info` |
| Node.js 22 or 24 | the demos that list Node | `node --version` |
| macOS | R040 live runs (the test sandbox uses macOS `sandbox-exec`); R101 also runs on Linux; R043 local mode needs an Apple silicon Mac or Linux ARM64 | `uname -sm` |
| Amazon Bedrock model access | the demos that list Bedrock model access, for the model ID in their `config.example.yaml` | see the demo's README |

### 2. Choose the AWS profile and Region

```bash
export AWS_PROFILE=YOUR_PROFILE
export AWS_REGION=us-west-2
```

Not every demo reads `AWS_REGION`. Many take the Region from `--region` or from `region:` in their `config.yaml`, and some default to another Region because the release is in preview there. The **Default Region** column gives each demo's real default and how to change it. Emulator and local modes need neither variable.

### 3. Run, then tear down

Clone this repository and change into the demo folder:

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R042-agent-registry-fleet-view   # the demo folder
./run.sh --emulator                    # the command from the Run column
./teardown.sh                          # removes what this demo created
./teardown.sh --check                  # lists what is left and deletes nothing
```

`./run.sh` with no flag does not mean the same thing in every demo: some run their default mode, others print their usage and exit. Use the exact command in the Run column. Where the Teardown column says "no `--check`", that teardown has no read-only mode, so do not pass `--check` to it.

| ID | AWS service / feature | What the audience sees | Modes | Needs | Run time | Cost | Default Region | Run | Teardown |
|---|---|---|---|---|---|---|---|---|---|
| [R035](R035-athena-duckdb/) | Amazon Athena with the DuckDB engine (preview) | One aggregation on engine version 3 and on DuckDB, with time, bytes scanned and matching checksums | Live AWS; Emulator rehearsal (not yet run) | AWS CLI from 1 Dec 2026 or later; Docker for the Emulator | about 1 min | billed, under USD 0.05 per run | us-east-1 (`--region`, config) | `./run.sh --real-aws` | `./teardown.sh`, `./teardown.sh --check` |
| [R036](R036-redshift-express/) | Amazon Redshift Serverless express configuration | The first query answers in about 2 s, next to a classic workgroup that needs setup first | Live AWS | uv, Node.js 22 or 24, CDK-bootstrapped account | about 3 min, plus about 4 min of cleanup | billed, about USD 0.40 to 0.80 per run | us-west-2 (config) | `./setup.sh`, then `./run.sh --express-only` | `./teardown.sh` (no `--check`) |
| [R037](R037-redshift-duckdb-extension/) | Amazon Redshift extension for DuckDB | One DuckDB statement joins a Redshift result with a laptop CSV; the check prints `MATCH` | Local; live AWS; Emulator (partial, not yet run) | uv or Python 3; live: default VPC, macOS 11.7+ or Linux with glibc 2.34+ | live about 8 min with setup and teardown | free (local); billed, under USD 0.25 per run | us-east-1 (`--region`, config) | `./run.sh --local` | `./teardown.sh`, `./teardown.sh --check` |
| [R040](R040-amazon-ergo-model/) | Amazon Ergo on Amazon Bedrock, Converse tool use | The model fixes a failing test: tool calls, a one-character diff, pytest exit code 0, tokens and cost | Local; live AWS; Emulator (wiring only) | Python 3.10+ or uv; live: macOS, Bedrock model access | local about 10 s | free (local); billed, under USD 0.10 per run | us-east-1 (`--region`, config) | `./run.sh --local` | `./teardown.sh`, `./teardown.sh --check` |
| [R040](R040-ergo-bedrock/) | Amazon Ergo on Amazon Bedrock (uv and Pydantic variant) | Each tool call, the diff, `PASS  pytest`, turns, tokens and estimated cost | Live AWS; Emulator (wiring only) | uv; live: macOS, Bedrock model access; Emulator: Docker | not measured | free (Emulator); billed, a few US cents per run | us-west-2 (`--region`, `AWS_REGION`, config) | `./run.sh --emulator` | `./teardown.sh` (no `--check`) |
| [R041](R041-agentcore-harness-ergo/) | Amazon Bedrock AgentCore harness, per-invocation model override | Three turns in one session; only turn 2 switches model, and turn 3 still recalls the secret word | Live AWS | uv, Bedrock model access | setup about 4 min, run about 20 s | billed, under USD 0.10 | us-west-2 (`AWS_REGION`, config) | `./setup.sh`, then `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R042](R042-agent-registry-fleet-view/) | AWS Agent Registry | Three agents registered, approved, found by discovery search, and one taken offline | Emulator; live AWS | Docker for the Emulator | Emulator about 25 s; live about 2 min | free (Emulator); live: registry API calls only | us-east-1 (`--region`, config) | `./run.sh --emulator` | automatic at the end; `./teardown.sh --emulator`, `./teardown.sh --check` |
| [R043](R043-strands-box-agentcore/) | Strands Box on Amazon Bedrock AgentCore Runtime | A request refused by default-deny, then allowed after one added permit | Local Docker; `agentcore dev`; live AWS | Docker, Apple silicon Mac or Linux ARM64; dev and live: Node.js 20.12+, uv, Bedrock model access | dev about 3 min; live about 7 min | free (local); live about USD 0.30 per run | us-west-2 (config) | `./run.sh --local` | `./teardown.sh`, `./teardown.sh --check` |
| [R044](R044-agentcore-cost-visibility/) | Amazon Bedrock AgentCore cost visibility (preview) | Estimated cost per agent session, its trace and span, and alarm datapoints | Live AWS (one console step) | uv, Node.js 22+, CDK bootstrap, Transaction Search on, Bedrock model access | setup about 6 min, run about 1 min; costs arrive 15 to 35 min later | billed, under USD 0.50 | us-west-2 (`AWS_REGION`, config) | `./setup.sh`, console step, `./run.sh`, later `./run.sh --report` | `./teardown.sh` (no `--check`) |
| [R045](R045-claude-managed-agents/) | Claude Managed Agents for Amazon Bedrock (preview) | An agent analyses a CSV from Amazon S3 and writes a chart and a summary back, with CloudTrail evidence | Live AWS; offline dry run | Docker with buildx, python3, unzip, Bedrock model access | setup 10 to 15 min the first time, run about 1 min | billed, a few cents per run | us-east-1 (`--region`, config) | `./setup.sh`, then `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R048](R048-greenlight-agent-rules/) | AWS Greenlight (preview) with an AgentCore gateway policy | The generated policy allows a 50 USD refund and denies a 500 USD refund | Local stand-in gateway; live AWS with Kiro CLI | local: uv, Rust (cargo); live: Kiro CLI with the Greenlight power, Bedrock model access | live about 8 min after about 45 min of preparation | free (local); live about USD 1 to 3 per run | us-west-2 (config, `AWS_REGION`) | `./run.sh --local` | `./teardown.sh` (no `--check`) |
| [R049](R049-aws-context-agent/) | AWS Context | Two agents answer the same business question; the one with AWS Context matches the check and cites the metric definition | Live AWS | uv, Bedrock model access | setup 15 to 40 min, run 1 to 2 min | billed, about USD 0.25 to 1 per full cycle | us-west-2 (config, `AWS_REGION`) | `./setup.sh`, then `./run.sh` | `./teardown.sh` (no `--check`) |
| [R061](R061-ec2-x9g-benchmark/) | Amazon EC2 X9g and X8g instances | A Copy, Scale, Add and Triad memory bandwidth table with the difference in percent | Live AWS; offline plan with `--dry-run` | uv | about 15 to 20 min of waiting | billed, about USD 0.13 per run | us-west-2 (config, `AWS_REGION`) | `./setup.sh`, then `./run.sh` | automatic at the end; `./teardown.sh`, `./teardown.sh --check` |
| [R064](R064-aurora-pg-branching/) | Amazon Aurora PostgreSQL database branching (preview) | A branch takes a destructive migration while the parent stays unchanged, then a branch of the branch | Emulator (parent cluster only); live AWS | Docker for the Emulator; live: Python 3.11+ | live: setup about 12 min, run about 6 min | free (Emulator); billed, about USD 0.50 | us-east-2 (`--region`, config) | `./run.sh --emulator` | `./teardown.sh`, `./teardown.sh --check` |
| [R067](R067-aurora-pg-s3-tables/) | Amazon Aurora PostgreSQL zero-ETL to Amazon S3 Tables (preview) | A row inserted in PostgreSQL shows up in Athena, without its `ssn` column | Live AWS | python3, S3 Tables analytics integration turned on | setup about 20 min (the day before), run about 6 min | billed, about USD 0.10 to 0.25; USD 1.5 to 6 per day if left running | us-east-1 (`--region`, config) | `./setup.sh`, then `./run.sh --real-aws` | `./teardown.sh`, `./teardown.sh --check` |
| [R069](R069-amplify-gen3-fullstack/) | The new AWS Amplify: hosting, PostgreSQL and sign-in | Alice and Bob send the same Data API request and each get only their own notes | Local Docker | Docker, Node.js 18+, AWS CLI with `amplifygen3`, curl, jq, rsync | about 5 min (the first run pulls about 1.5 GB of images) | free (local) | none (local) | `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R074](R074-ai-cost-governance/) | AI cost budgets in AWS Billing and Cost Management | A 20-request Bedrock burst, the budget's spend rising, and the 100% alert arriving in Amazon SQS | Emulator (simulated alert); live AWS | Docker for the Emulator; live: Bedrock model access | live: alert in about 8 min, watch up to 15 min | free (Emulator); billed, about USD 0.06 per run | us-east-1 (`--region`, config) | `./run.sh --emulator` | `./teardown.sh --emulator`, `./teardown.sh --check` |
| [R075](R075-omni-agent-experiments/) | Amazon CloudWatch Omni agent experiments | The good prompt gives Passed and exit 0; the worse prompt gives Failed and exit 1 with the regressed cases named | Live AWS | uv, curl, Bedrock model access, Transaction Search on | about 8 min, then about 4 min | billed, about USD 0.10 to 0.60 | us-west-2 (config) | `./setup.sh`, `./run_gate.sh good`, `./run_gate.sh bad` | `./teardown.sh` (no `--check`) |
| [R076](R076-ops-agent-code-risk/) | AWS Ops Agent code change risk analysis | Inline pull request comments on a risky IAM change and a deleted alarm | Local `cdk synth`; live AWS with a private GitHub repo | uv, Node.js 20+; live: `gh`, CDK bootstrap, GitHub connected in the console | review about 5 min | free (local); live reviews USD 0 through 2 Feb 2027, then billed per agent-second | us-west-2 (config) | `./setup.sh --local-only && ./run.sh --local-synth` | `./teardown.sh`, `./teardown.sh --check` |
| [R079](R079-ops-agent-constellations/) | AWS Ops Agent constellations | One investigation opens linked investigations in two team Agent Spaces | Live AWS | AWS CLI 2.43+, python3 | about 9 min after about 40 min of setup | billed, about USD 12 per investigation at list price (capped by default) | us-east-1 (`--region`, config) | `./setup.sh`, then the steps in its [Run it](R079-ops-agent-constellations/README.md#run-it) section | `./teardown.sh`, `./teardown.sh --check` |
| [R080](R080-ops-agent-mitigation-plans/) | AWS Ops Agent directed mitigation plans | The agent investigates a full dead-letter queue and runs the fix one approved stage at a time in the web app | Live AWS | uv, a browser | about 5 min after setup | billed, about USD 5 per run | us-west-2 (`--region`, config) | `./setup.sh`, then `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R080](R080-ops-agent-mitigation-plans-cli/) | AWS Ops Agent directed mitigation plans, scripted variant | A three-stage plan, a terminal approval of the redrive, and CloudTrail naming who approved it | Live AWS | AWS CLI 2.43+, python3 | about 8 min after about 15 min of setup | billed, about USD 3.50 to 4.50 per run | us-east-1 (`--region`, config) | `./setup.sh`, `scripts/inject_fault.sh`, `scripts/run_agent.sh investigate` | `./teardown.sh`, `./teardown.sh --check` |
| [R093](R093-private-ca-service-affiliated/) | AWS Private CA service-affiliated mode | A general-purpose CA and a service-affiliated CA side by side, with an ENFORCED and ACCEPTED summary | Emulator; live AWS (not yet run) | Docker, AWS CLI 2.43+, openssl | about 15 s once the Emulator is up | free (Emulator); live: billed per CA-hour | us-east-1 (config) | `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R094](R094-assurance-compliance/) | AWS Assurance | Sample resources with gaps get ranked findings, and a CDK fix closes one | Local checks; live AWS (not yet run) | uv, Node.js 20+ | live about 8 min after about 20 min of setup and up to 1 h of discovery | free (local); billed, about USD 0.60, plus about USD 0.30 per day while enabled | us-west-2 (config) | `./verify.sh --local` | `./teardown.sh` (no `--check`) |
| [R095](R095-continuum-supply-chain/) | AWS Continuum for software supply chain (preview) | `cscf npm install` blocks a package by policy, an exception lets it through, then fail open and fail closed | Emulator (fail open and closed only); live AWS (preview access) | Node.js 22+; Docker for the Emulator | live about 5 min after about 10 min of setup | free (Emulator); billed, about USD 0.03 per run | us-east-1 (`--region`, config) | `./run.sh --emulator` | `./teardown.sh`, `./teardown.sh --check` |
| [R101](R101-credsd-hardware-backed-credentials/) | AWS Credential Daemon (credsd, preview) | A sign-in sealed in the hardware keystore, short-lived sessions, a narrowed session refused, and a process-tree audit log | Your machine with read-only AWS calls | credsd on macOS Apple silicon or Linux, an IAM Identity Center profile, Python 3 | about 6 min | free (read-only calls) | us-east-1 (config) | `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R104](R104-ebs-multi-az-volumes/) | Amazon EBS multi-AZ volumes | The active and standby Availability Zones swap on the same volume ID | Emulator; live AWS | Python 3; Docker for the Emulator | about 4 min | free (Emulator); billed, under one cent | us-east-1 (`--region` plus AZ IDs in config) | `./run.sh --emulator` | `./teardown.sh --emulator`, `./teardown.sh --check` |
| [R106](R106-ebs-trim-snapshots/) | Amazon EBS TRIM | The next snapshot of the TRIM volume drops from 4232 to 136 blocks | Live AWS | uv, a default VPC | about 15 min of waiting | billed, about USD 0.05 to 0.10 per run | us-west-2 (config) | `./setup.sh`, then `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R166](R166-lambda-web-functions/) | AWS Lambda Web Functions | A plain Node.js server holds 300 streaming requests on one local process or a few Lambda environments | Local; Emulator; live AWS | Node.js 22+, curl; Docker for the Emulator | about 6 min for local and Emulator | free (local, Emulator); billed, a few cents per run | us-east-1 (`--region`, config) | `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R167](R167-aws-emulator-local-sandbox/) | AWS Emulator | An SDK smoke test passes 8/8 against a local AWS, two Emulators keep separate state, and an unimplemented call returns 501 | Emulator; live AWS | Docker, Node.js 22+ | about 5 min (the first image build takes about 1 min) | free (Emulator); billed, under USD 0.01 per run | us-east-1 (`--region`, config) | `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |
| [R168](R168-strands-harness-emulator-agent/) | Strands harness with AWS Emulator | An agent builds an S3 bucket, a DynamoDB table and an SQS queue from a plain-English task in a locked-down container | Emulator (the model runs on Amazon Bedrock) | Docker, Python 3.10+, Bedrock model access | about 6 min | free (Emulator), plus Bedrock tokens for one run | us-west-2 (`--region`, config) | `./run.sh` | `./teardown.sh`, `./teardown.sh --check` |

"config" in the Default Region column means `region:` in the demo's `config.yaml` (copy it from `config.example.yaml`). Where several sources are listed, the first one set wins.

Each demo lives in `R<id>-<name>/` (the id is the release's number in the recap deck) and follows the same rules:

* Download and run it yourself. No hosted services, no sign-ups.
* Where possible it runs on [AWS Emulator](https://github.com/aws/aws-emulator), so you need no AWS account and pay nothing.
* Where it needs real AWS, it picks up your signed-in profile or a small `config.yaml`, asks before creating anything, and ships a teardown. Deployment is a script, CLI commands, CloudFormation, CDK or Terraform, whichever works best for that release.
* Each demo has a `demo-script.md` for presenters: prerequisites, setup, timed steps, reset and teardown. The template is `_shared/demo-script-template.md`.
* Each README states what you will see, the run steps, the cost estimate and the permissions needed.

Demos are for learning and events, not for production.

## Demos

| ID | Demo | Runs on | Status |
|---|---|---|---|
| R035 | [Amazon Athena powered by DuckDB: one query, two engines](R035-athena-duckdb/) | Your AWS account (Emulator mode planned) | Verified in AWS; Emulator mode not yet run |
| R036 | [Amazon Redshift Serverless express configuration: first query in seconds, no setup](R036-redshift-express/) | Your AWS account (express configuration; optional classic workgroup) | Verified in AWS (us-west-2) |
| R037 | [Amazon Redshift extension for DuckDB: join a warehouse table with a CSV on your laptop](R037-redshift-duckdb-extension/) | Your AWS account (Redshift Serverless); Emulator mode planned | Verified in AWS; Emulator mode not yet run |
| R040 | [Amazon Ergo on Amazon Bedrock: fix a failing test with an open-weight model](R040-amazon-ergo-model/) | Your AWS account (Amazon Bedrock); local rehearsal | See its README |
| R040 | [Amazon Ergo on Amazon Bedrock: an open-weight model fixes a failing test (variant)](R040-ergo-bedrock/) | Your AWS account (Amazon Bedrock) | See its README |
| R041 | [AgentCore harness: override the Amazon Ergo model ID for one invocation, mid-session](R041-agentcore-harness-ergo/) | Your AWS account (Amazon Bedrock AgentCore) | See its README |
| R042 | [AWS Agent Registry: fleet view](R042-agent-registry-fleet-view/) | Emulator (no account), or your AWS account | Verified (Emulator and real AWS) |
| R043 | [Amazon Bedrock AgentCore: Strands Box support](R043-strands-box-agentcore/) | Local Docker (no account), `agentcore dev`, or your AWS account | Verified (local, dev and us-west-2) |
| R044 | [AgentCore cost visibility: what did this agent session cost?](R044-agentcore-cost-visibility/) | Your AWS account (preview Regions; one console step) | Verified (us-west-2) |
| R045 | [Claude Managed Agents for Amazon Bedrock: a long-running agent in your account](R045-claude-managed-agents/) | Your AWS account (preview) | Verified (us-east-1) |
| R048 | [AWS Greenlight: generate, review and enforce rules for an agent](R048-greenlight-agent-rules/) | Your AWS account (AgentCore gateway, preview) + Kiro CLI with the Greenlight power; offline stand-in gateway | Gateway and agent run on AWS; not verified: Greenlight policy set not yet approved and applied |
| R049 | [AWS Context: an agent that knows what 'active customer' means](R049-aws-context-agent/) | Your AWS account (AWS Context, Glue, Athena, Bedrock) | Verified in AWS (us-west-2) |
| R061 | [Amazon EC2 X9g vs X8g: memory bandwidth in 5 minutes](R061-ec2-x9g-benchmark/) | Your AWS account (x9g.medium + x8g.medium, no public IP) | Verified (us-west-2) |
| R064 | [Aurora PostgreSQL: database branching (preview)](R064-aurora-pg-branching/) | Your AWS account; partial Emulator mode | Verified in us-east-2; Emulator has no branch APIs yet |
| R067 | [Aurora PostgreSQL to S3 Tables: operational rows queryable in Athena with no pipeline](R067-aurora-pg-s3-tables/) | Your AWS account (Aurora Serverless v2, S3 Tables, Athena; preview) | Integration verified active (us-east-1); Athena step needs the S3 Tables analytics integration turned on |
| R069 | [The new AWS Amplify: hosting, a PostgreSQL database and sign-in, in one service](R069-amplify-gen3-fullstack/) | Local Docker stack (no account) | Local run verified once; rerun pending |
| R075 | [CloudWatch Omni agent experiments: a pass/fail gate for your agent in CI](R075-omni-agent-experiments/) | Your AWS account (Amazon Bedrock + AgentCore Evaluations, local agent) | Verified in AWS (us-west-2) |
| R076 | [AWS Ops Agent code change risk analysis: catch a risky IAM change in a pull request](R076-ops-agent-code-risk/) | Your AWS account + a private GitHub repo; `cdk synth` locally | Built, live run blocked: GitHub connection is console-only |
| R079 | [AWS Ops Agent constellations: one incident, three team Agent Spaces](R079-ops-agent-constellations/) | Your AWS account (Ops Agent) | Built, not yet deployed |
| R080 | [AWS Ops Agent directed mitigation plans: approve each fix stage by stage](R080-ops-agent-mitigation-plans/) | Your AWS account (Ops Agent web app) | Verified (us-west-2) |
| R080 | [AWS Ops Agent directed mitigation plans, scripted variant: CLI approval of the directed action, CloudTrail attribution](R080-ops-agent-mitigation-plans-cli/) | Your AWS account (Ops Agent; plan stages in the web app) | Verified (us-east-1) |
| R093 | [AWS Private CA service-affiliated mode](R093-private-ca-service-affiliated/) | Emulator (no account) | Verified on the Emulator |
| R094 | [AWS Assurance: from sample resources with gaps to ranked findings](R094-assurance-compliance/) | Your AWS account (about USD 0.60 of APUs) | Built, not yet run live |
| R095 | [AWS Continuum for software supply chain: stop a package before it installs](R095-continuum-supply-chain/) | Your AWS account (preview access); Emulator shows fail-open/closed only | Verified (real AWS and Emulator) |
| R104 | [Amazon EBS multi-AZ volumes: fail over with one API call](R104-ebs-multi-az-volumes/) | Your AWS account | Verified in AWS |
| R106 | [Amazon EBS TRIM: deleted data stays out of the next snapshot](R106-ebs-trim-snapshots/) | Your AWS account (one t4g.micro, no public IP) | Verified in us-west-2 |
| R074 | [AI cost governance: a daily AI budget that alerts within minutes](R074-ai-cost-governance/) | Emulator rehearsal, or your AWS account (about USD 0.06 of Bedrock) | Verified (Emulator and us-east-1) |
| R101 | [AWS Credential Daemon: AWS credentials sealed by your machine's hardware keystore](R101-credsd-hardware-backed-credentials/) | Your machine + your AWS sign-in (read-only calls) | Verified (macOS, credsd 0.3.0) |
| R166 | [Lambda Web Functions: a plain Node.js web server, unchanged, on Lambda](R166-lambda-web-functions/) | Local, Emulator (no account), or your AWS account | Verified locally, on the Emulator and in us-east-1 |
| R168 | [Strands harness: an assembled agent that builds AWS resources, on AWS Emulator](R168-strands-harness-emulator-agent/) | Emulator for everything the agent does, from a Docker container shell; Amazon Bedrock for the model | Verified (agent run, independent checks, escape test, container isolation test) |
| R167 | [AWS Emulator: a local AWS you can reset, isolate and run in CI](R167-aws-emulator-local-sandbox/) | Emulator (no account) | Ready to try |

## Tear down

Every demo cleans up after itself with its own `./teardown.sh`, run from the demo folder:

```bash
cd sample-reinvent-recap-2026/R042-agent-registry-fleet-view   # the demo folder
./teardown.sh --check   # read-only: list what exists, delete nothing
./teardown.sh           # remove what this demo created
```

Teardown deletes in whatever account and Region your current sign-in points at, so use the same profile and Region you ran the demo with. Most demos' `teardown.sh` also takes `--all --yes` (no prompts, for scripted cleanup). R036, R040 (`R040-ergo-bedrock`), R044, R048, R049, R075 and R094 have no `--check`: run their `./teardown.sh` and read its output (see the Teardown column above).

## Shared scripts

`_shared/` holds the Emulator start/stop/environment scripts and config helpers reused by the demos. Most demos source `_shared/lib/common.sh`, and the Emulator modes source `_shared/emulator/`, so keep the folder next to the demo folders when you copy a demo out of this repository. See [_shared/README.md](_shared/README.md).

## Security

See [CONTRIBUTING](CONTRIBUTING.md#security-issue-notifications) for more information.

## License

This library is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file. Each demo folder carries its own copy of the license.
