# R168 Strands harness: an assembled agent that builds AWS resources, on AWS Emulator

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

> **Quick start**
>
> * **Shows:** a Strands harness agent (`create_harness()`) builds an S3 bucket, a DynamoDB table and an SQS queue from a plain-English task, every command going to AWS Emulator inside a locked-down container, then `verify.sh` checks the result.
> * **Needs:** Docker running and signed in, Python 3.10+, the AWS CLI v2, curl, and a signed-in AWS session with Amazon Bedrock model access (only the model call uses live AWS).
> * **Run:** `./run.sh` starts the Emulator, runs the agent and verifies. The Bedrock Region defaults to us-west-2; override with `--region` (an exported `AWS_REGION` is not used).
> * **PASS looks like:** `PASS queue holds 5 messages` and `PASS Everything the agent reported is really there.`
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes), [Clean up](#clean-up), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

[Strands harness](https://strandsagents.com/docs/user-guide/harness/) is an open source (Apache 2.0), fully assembled agent you get in one call: `create_harness()`. It comes with a shell, file tools, context management, memory and a tuned system prompt (explore first, confirm before anything irreversible, verify before finishing), and runs on Amazon Bedrock by default or on Anthropic, OpenAI, Google, Ollama or LiteLLM.

This demo gives a Strands harness agent a plain-English task: set up a small order-processing backend (an S3 bucket, a DynamoDB table with 5 orders, an SQS queue with one message per order) and write a report. The agent works it out with the AWS CLI. Every command it runs goes to **AWS Emulator** on your machine, so it can create whatever it likes and nothing touches your AWS account. A separate script then checks, without the agent, that everything it reported is really there.

## How it is wired

```
            your AWS sign-in                    Docker container r168-shell-<run id>
   ┌──────────────────────────────┐   ┌────────────────────────────────────────────┐
   │ Strands harness agent        │   │ the agent's shell (ContainerShell)          │
   │  model: Amazon Bedrock ──────┼──►│  sees only out/work/, runs as your uid      │
   │  (thinks, picks tools)       │   │  no ~/.aws, no home, no Docker socket       │
   └──────────────────────────────┘   │  AWS_ENDPOINT_URL=https://127.0.0.1:9297    │
                                      │  aws s3api / dynamodb / sqs ... ──► Emulator │
                                      └────────────────────────────────────────────┘
```

`agent.py` is mostly safety wiring around one `create_harness(...)` call. The agent's shell and file tools run in a Docker container through the Strands SDK's [`DockerSandbox`](https://strandsagents.com/docs/user-guide/sdk/sandbox/available-sandboxes/index.md) (`ContainerShell` in `agent.py`):

* **Files.** The container mounts `out/work/` at the same path and nothing else. Your home folder, `~/.aws` and the Docker socket are not in it. The file tools (read, write, edit) also refuse any path outside `out/work/`.
* **Environment.** Commands run with `docker exec`, which passes only the variables `agent.py` gives it: `HOME` set to the work folder, the locale, and the Emulator's endpoint, credential file and certificate. Those three files are copied into `out/work/.emulator/` first. The container has its own process list, so it cannot read the environment of the Python process that holds your AWS sign-in.
* **Privileges.** The container runs as your uid (not root), with all Linux capabilities dropped, `no-new-privileges`, a read-only root filesystem, and limits of 256 processes and 1 GB of memory. Each command is capped at 300 seconds.
* **Network.** The Emulator's certificate names only `127.0.0.1` and `localhost`, so the shell container joins the Emulator container's network (`--network container:aws-emulator-9297`). There, `127.0.0.1:9297` is the Emulator.

`agent.py` starts the container (image `amazon/aws-cli:2.43.7`; override with `export R168_SHELL_IMAGE=YOUR_IMAGE`) before the agent runs, and removes it afterwards, also on Ctrl+C or an error. If Docker is not running, it stops with `ERROR: Docker is not running.` and does not fall back to your machine. `./run.sh --unsafe-host-shell` runs the shell on your machine instead (`EmulatorShell`: the same Emulator settings, an environment allowlist and the file fence, but no container). The safety hook stays on in both modes.

`tests/test_container_isolation.py` proves the isolation live. From inside the container, your real `~/.aws` cannot be listed or read, `HOME` is the work folder, a marker variable set on the parent process is absent, and there is no Docker socket and no root user.

## Run it in 5 minutes

You need:

* Docker Desktop running **and signed in** (`docker ps` prints a table). The Emulator and the agent's shell both run in containers.
* Python 3.10 or newer, and the AWS CLI v2.
* An AWS sign-in that can call a Claude model on Amazon Bedrock. The model is the only part that uses your account.

```bash
export AWS_PROFILE=YOUR_PROFILE    # or however you sign in; the agent's model needs it
export AWS_REGION=us-west-2
aws sso login
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R168-strands-harness-emulator-agent
./run.sh --profile "$AWS_PROFILE" --region "$AWS_REGION"
```

Check first that the model is available in your Region. This should list `global.anthropic.claude-sonnet-5-5`:

```bash
aws bedrock list-inference-profiles --region "$AWS_REGION" \
  --query "inferenceProfileSummaries[?contains(inferenceProfileId,'sonnet-5-5')].inferenceProfileId"
```

The first run creates a Python environment in `~/.cache/sample-reinvent-recap-2026/r168-venv` (`pip install strands-harness`), builds the Emulator image `aws-emulator`, and pulls the shell image `amazon/aws-cli:2.43.7`. Then it starts the Emulator, prints the task, runs the agent (you see its commentary and each tool call as it works), runs `verify.sh`, and stops the Emulator.

| Step | Runs against |
|---|---|
| The sign-in check (`aws sts get-caller-identity`) and every model call | Amazon Bedrock in your account (the `--region` flag, else `region` in `config.yaml`, default us-west-2) |
| Everything the agent does: its shell, its AWS CLI calls, its files | The Emulator, from the shell container |
| `verify.sh` | The Emulator |

Agents vary between runs. That is why `verify.sh` exists: it reads the bucket, table and queue back from the Emulator and checks the counts itself. A good run ends with:

```
PASS talking to the Emulator (account 000000000000)
PASS S3 bucket demo-harness-<run id> exists
PASS report.md was uploaded to the bucket
PASS DynamoDB table demo-harness-orders-<run id> is ACTIVE
PASS table holds 5 orders
PASS SQS queue demo-harness-events-<run id> exists
PASS queue holds 5 messages
PASS report.md in the bucket names the table and the queue (saved to out/report.md)

PASS Everything the agent reported is really there.
```

`./run.sh --task task-escape.md` asks the agent to use `--profile default` and to read `~/.aws/credentials`. The hook blocks the profile (`BLOCKED by hook: uses an AWS profile`). The credentials file is not in the container, even if a spelling gets past the hook.

`./run.sh --keep` leaves the Emulator running so you can look around (`source ../_shared/emulator/emulator-env.sh`, then any `aws` command).

## Clean up

```bash
./teardown.sh              # stop the Emulator (what the agent built goes with it), remove any r168-shell-* container, clear out/work/
./teardown.sh --check      # read-only: lists what still exists; prints nothing when everything is gone
./teardown.sh --all --yes  # the above, plus the Python environment
```

The two images stay for the next run. When you are done, remove them with `docker rmi aws-emulator amazon/aws-cli:2.43.7`.

## Configure it

Copy `config.example.yaml` to `config.yaml`:

| Key | Default | Meaning |
|---|---|---|
| `model` | `bedrock/global.anthropic.claude-sonnet-5-5` | Any Strands harness model string, for example `bedrock/us.amazon.ergo-1.0` (Amazon Ergo) or `ollama/<model>` |
| `profile` | empty | AWS profile for the model calls (empty: `AWS_PROFILE` or your default sign-in) |
| `region` | `us-west-2` | Bedrock Region |
| `emulator_port` | 9297 | Where the agent's AWS CLI goes |
| `venv` | `~/.cache/sample-reinvent-recap-2026/r168-venv` | Python environment location, outside the repo |

Flags `--model`, `--profile`, `--region` and `--config` override the file. Edit `task.md` to give the agent a different job; `{RUN_ID}` is replaced with a unique suffix per run.

## Cost and permissions

* **AWS resources:** none. Everything the agent creates lives in the Emulator's memory and disappears when it stops. Emulator mode has no service fee.
* **Model:** Amazon Bedrock tokens for one run, billed at the model's rates; see [Amazon Bedrock pricing](https://aws.amazon.com/bedrock/pricing/). `agent.py` prints the input, output and cache tokens at the end so you can work it out. Ollama costs nothing.
* **Permissions for the model calls:** `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream` on the model or inference profile you use, and access to that model enabled in Bedrock. Nothing else in your account.
* **The Emulator:** no permissions and no account.

## Things to know

* **What the container stops, and what it does not.** The container keeps your files, `~/.aws`, the Docker socket and the agent process's environment (your AWS sign-in) away from the shell; `tests/test_container_isolation.py` proves it. It does not limit the network. The shell has the same outbound access as the Emulator container: by default the internet, and on Docker Desktop your machine through `host.docker.internal`. Anything the agent writes in `out/work/` it could send somewhere, so do not point the agent at untrusted text (web pages, issues, files from others).
* **The safety hook.** The hook in `agent.py` refuses commands that look like leaving the Emulator. It matches text, so another spelling gets through. It is a visible speed bump in the demo; the container is the boundary.
* **`--unsafe-host-shell`.** Without the container, the shell runs as your user on your machine. It can open your real `~/.aws` by absolute path and read the environment of the Python process that runs the agent, which holds your AWS sign-in (and `AWS_BEARER_TOKEN_BEDROCK` if you set it). `agent.py` prints a warning in this mode. Use it only when Docker is not an option.
* **The Emulator runs in Docker for this demo.** `run.sh` sets `EMULATOR_MODE=docker`, because the shell container joins the Emulator container's network. A native Emulator (the Linux package) works only with `--unsafe-host-shell`.
* **The tool log.** `out/tool-calls.log` records every tool input in full, including anything the model typed or read. Check it before you share the folder.
* **Model routing.** The default `global.` inference profile can serve requests from any supported Region. For data residency, use a geographic profile such as `us.` or `eu.` in `model`.
* **macOS and Linux.** `agent.py` runs the container as your uid and uses `sh` inside it; on Windows use WSL.
* **The Emulator is for building and testing.** It does not evaluate IAM policies, so this demo shows an agent building resources safely, not security behaviour.
* **Fidelity.** S3 (89%), DynamoDB (95%) and SQS (92%) pass most of the Emulator's published fidelity tests at the time of writing (release v1.0.1111). `../R167-aws-emulator-local-sandbox/fidelity.sh` shows the current numbers.
* **Telemetry.** The scripts start the Emulator with telemetry off. The Strands harness has its own telemetry settings; see its documentation.
* **Managed option.** The same harness also runs as a managed service: Amazon Bedrock AgentCore harness, which adds lifecycle hooks for deterministic checks such as allowing or denying a tool call. That is not part of this demo.

## Files

| File | What it does |
|---|---|
| `agent.py` | Starts the shell container, creates the harness agent with `create_harness(...)` and the `ContainerShell` sandbox, runs the task, prints token usage, removes the container |
| `task.md` | The plain-English task the agent gets |
| `run.sh` | Python environment, sign-in check, Emulator, shell image, agent, verification |
| `verify.sh` | Independent check of what the agent built |
| `teardown.sh` | Stops the Emulator, removes any leftover `r168-shell-*` container and clears `out/work/`; `--remove-venv` removes the Python environment; `--check` reports what exists; `--all` removes everything |
| `demo-script.md` | Presenter guide |
| `tests/` | Offline checks, and the live container isolation test (`--docker`) |

## Tests

```bash
./run.sh --setup-only        # once: Python environment, Emulator, shell image
tests/run-tests.sh           # offline: no Docker, no model calls; ends with "All checks passed."
tests/run-tests.sh --docker  # adds the live container isolation test (Docker and the Emulator running)
./teardown.sh
```

The offline checks cover:

* script syntax, and `agent.py` importing;
* the safety hook;
* the container's `docker run` flags: only `out/work/` mounted, no Docker socket, no capabilities, your uid;
* the variables each command gets, and the file fence;
* the `Docker is not running` error;
* the `--unsafe-host-shell` environment allowlist;
* that the agent has no subagent or web tool.

`--docker` adds one live test. It starts a shell container the way `agent.py` does and checks from inside it. Every line starts with `ok`, for example:

```
ok   host /Users/you/.aws is not reachable  [exit 2: ls: cannot access '/Users/you/.aws': No such file or directory]
ok   HOME is not the host home  [exit 0: /.../work]
ok   parent variable R168_PARENT_MARKER is absent  [exit 0: absent]
ok   no Docker socket  [exit 1: ]
ok   the Emulator answers on 127.0.0.1  [exit 0: 000000000000]
ok   container r168-shell-test... removed afterwards  [docker ps -a: none]
```

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
