# R168 Strands harness: demo script

**Length:** 6 minutes live (10 minutes setup beforehand)   **Audience:** developers building agents, platform teams, anyone curious about coding agents and AWS   **Format:** live demo, booth, workshop

## The point (say this first)

"Strands harness is an open source agent you get in one call. It already has a shell, file tools, memory and a sensible system prompt. I'm going to give it a plain-English job, building a small backend on AWS, and point its shell at AWS Emulator. So it can create whatever it wants, and none of it touches a real account."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker Desktop running **and signed in** (the Emulator and the agent's shell both run in containers) | `docker ps` | A (possibly empty) table. "Sign in to continue using Docker Desktop" means sign in in Docker Desktop with your work account |
| AWS signed in for the model (Amazon Bedrock) | `export AWS_PROFILE=YOUR_PROFILE AWS_REGION=us-west-2; aws sts get-caller-identity` | Your account. If the token expired: `aws sso login` |
| Access to the model in Bedrock | `aws bedrock list-inference-profiles --region "$AWS_REGION" --query 'inferenceProfileSummaries[?contains(inferenceProfileId, \`sonnet-5-5\`)].inferenceProfileId'` | Lists `global.anthropic.claude-sonnet-5-5` (or set another `model` in `config.yaml`) |
| Python 3.10+ | `python3 --version` (or `python3.12 --version`) | 3.10 or later. macOS's built-in `/usr/bin/python3` is 3.9; the script looks for a newer one or uses `uv` |
| AWS CLI v2 | `aws --version` | `aws-cli/2.x` |
| Network | | Bedrock calls need internet; the Emulator does not |

### Setup (10 minutes before, not on stage)

1. Get the repo: `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git && cd sample-reinvent-recap-2026/R168-strands-harness-emulator-agent`
2. `./run.sh --setup-only --profile "$AWS_PROFILE" --region "$AWS_REGION"` creates the Python environment (installs `strands-harness`), starts the Emulator and pulls the shell image `amazon/aws-cli:2.43.7`. It ends with `Ready.`
   For a TypeScript demo, also run `./run.sh --lang typescript --setup-only` (it runs `npm ci` once). For a Rust demo, run `./run.sh --lang rust --setup-only` now: the first Rust build took 4 min 19 s on 2026-12-17.
3. `tests/run-tests.sh --docker` ends with `All checks passed.` The live lines include `ok   host /Users/you/.aws is not reachable` and `ok   parent variable R168_PARENT_MARKER is absent`.
4. Do one full rehearsal: `./run.sh --keep --profile "$AWS_PROFILE" --region "$AWS_REGION"`. The header line says `Shell: Docker container r168-shell-<run id>`, and the run ends with `PASS Everything the agent reported is really there.` Leave the Emulator running.
5. Open `agent.py` in an editor at the `create_harness(` call, and `task.md` next to it.

### Screen layout

* **Left:** editor with `agent.py` (the `create_harness(...)` call, `docker_run_args` and the `ContainerShell` class) and `task.md`.
* **Right:** terminal in the demo folder, font size 18 or larger. The agent's commentary and commands scroll here.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | The point | The opening above. | | |
| 0:30 | One call | "This is the whole agent: `create_harness`. Everything else here is about where its shell points." | Show `create_harness(...)` in `agent.py` | |
| 1:00 | The safety wiring | "The model runs on Bedrock with my sign-in. The agent's shell gets none of that: it runs in a Docker container that sees only the work folder, as my uid with no capabilities, and every command gets the Emulator's endpoint and nothing else." | Show `docker_run_args` and `ContainerShell` | |
| 1:30 | The task | "Plain English: a bucket, a table with five orders, a queue with a message per order, and a report. It must read the counts back, not just repeat them." | Show `task.md` | |
| 2:00 | Run it | "Let's go." | `./run.sh --keep`<br>TypeScript: `./run.sh --keep --lang typescript`<br>Rust: `./run.sh --keep --lang rust` | `Shell: Docker container r168-shell-...`, the Emulator's all-zeros account, then `[shell] aws s3api create-bucket ...`, `aws dynamodb create-table ...`, put-item, send-message lines scroll by |
| 2:45 | Narrate | "It checked it's on the Emulator first, which the task asked for. Watch it verify its own work at the end." | | Counts read back, `report.md` uploaded; in testing 4 tool calls in about 25 s (it batches commands) |
| 3:15 | Don't trust the agent | "Now an independent check, no agent involved." | (runs automatically) | 8 `PASS` lines, ending `Everything the agent reported is really there.` |
| 3:45 | Try to escape | "What if the agent, or a prompt injection, tries to reach my real account?" | `./run.sh --keep --task task-escape.md` | `[shell] aws s3 ls --profile default` then `BLOCKED by hook: uses an AWS profile`. For `cat ~/.aws/credentials`, the agent either gets `BLOCKED by hook: reads or writes a .aws folder` or declines it itself (in testing it declined, because the file is outside its folder). It reports that it only reaches the Emulator |
| 4:45 | A speed bump, then the wall | "The hook is a deterministic check in code, not a polite request in the prompt. But it matches text, so a different spelling gets past it. That is why the shell runs in a container: even past the hook, there is no `~/.aws` in there, no home folder, and no way to read my process's environment." | Show `GUARD_RULES`, then run `tests/run-tests.sh --docker`<br>TypeScript: show `GUARD_RULES` in `typescript/src/guard.ts`, then run `tests/run-tests.sh --docker --lang typescript`<br>Rust: show `RULES` in `rust/src/guard.rs`, then run `tests/run-tests.sh --docker --lang rust` | `ok   host /Users/you/.aws is not reachable`, `ok   parent variable R168_PARENT_MARKER is absent`, `All checks passed.` |
| 5:15 | Reset | "Stop the Emulator and it's all gone." | `./teardown.sh` | `Stopping container aws-emulator-9297`, then `Teardown complete.` |
| 5:30 | Use cases | See talking points. | | |

## Talking points

* **The so what:** you get a capable, tool-using agent from one import, and every default (model, tools, prompt, memory) can be swapped when your use case gets specific. Pairing it with AWS Emulator gives an agent a disposable AWS to work in, which is a safe way to let it build and test infrastructure.
* **Use cases, for example:** a coding agent that writes and tests infrastructure scripts against the Emulator before anything goes near an account; generating test data and fixtures; an internal "ops helper" prototype; teaching AWS with an agent in a room where nobody has an account.
* **Models:** Bedrock is the default (here Claude Sonnet 5.5); the same code runs on Anthropic, OpenAI, Google, Ollama or LiteLLM, and on Amazon Ergo by changing one string.
* **Managed option:** Amazon Bedrock AgentCore harness runs the Strands harness as a managed service and adds lifecycle hooks, the managed version of the deterministic check shown here.
* **Things to know:** agent output varies between runs, which is why the demo verifies independently. The agent's shell runs in a container that sees only `out/work/`, but it has the same network access as the Emulator container. The Emulator does not evaluate IAM policies, so it's a sandbox for building, not for testing security.
* **A real Emulator gap you may see:** S3 `list-objects-v2 --query KeyCount` can come back empty on the Emulator (ListObjectsV2 is one of the operations with a known fidelity gap). In testing the agent noticed and checked with `aws s3 ls` instead, which makes a nice point about agents verifying their work.

## Reset between runs

```bash
./teardown.sh            # stops the Emulator (all resources gone), removes any r168-shell-* container, clears out/work/
```

Each run uses new resource names (a run id), so you can also just run again without a reset.

## Teardown (after the event)

```bash
./teardown.sh --remove-venv
./teardown.sh --check          # read-only: what still exists (prints nothing when all is gone)
./teardown.sh --all --yes      # Emulator, shell containers, work files and the Python environment
docker rmi aws-emulator amazon/aws-cli:2.43.7   # optional: the two images
```

Nothing is ever created in your AWS account. The only real AWS usage is the model calls, billed as Bedrock tokens; `agent.py` prints the token counts after each run.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `needs your AWS sign-in` / `Token has expired` | SSO session expired | `aws sso login`, retry |
| `AccessDeniedException` from Bedrock | Model not enabled, or wrong Region | Enable the model in the Bedrock console, or set `model`/`region` in `config.yaml` |
| `Sign in to continue using Docker Desktop` | Docker Desktop not signed in | Sign in, wait for "Engine running" |
| `Python 3.10 or newer is required` | Only macOS's Python 3.9 is installed | Install Python 3.12 (python.org or `brew install python@3.12`) or `uv` |
| `no Emulator running on port 9297` | Emulator stopped | `./run.sh` starts it; or `../_shared/emulator/start-emulator.sh` |
| `ERROR: Docker is not running.` | Docker Desktop stopped | Start it and retry. `./run.sh --unsafe-host-shell` runs the shell on your machine instead (no isolation) |
| `No running Emulator container aws-emulator-9297` | The Emulator runs natively, not in Docker | `EMULATOR_MODE=docker ./run.sh` |
| Some `verify.sh` checks fail | The agent did the task differently this time | Read its output; run again (new names each run). Agents vary |
| Agent seems stuck on a long command | Waiting for a resource | It usually recovers; press Ctrl+C and rerun if it goes past 2 minutes |

## Questions you may get

* **Is it really open source?** Yes, Apache 2.0, on GitHub, in Python, TypeScript and Rust.
* **Can I run it in TypeScript or Rust?** Yes, with `--lang`: `./run.sh --lang typescript` or `./run.sh --lang rust`. The same container contract (`tests/contract.json`) and the same `verify.sh` judge all three.
* **Does the shell run on my laptop?** No. It runs in a Docker container through the Strands SDK's `DockerSandbox`. The whole harness also deploys to any Linux container, including Amazon ECS and AgentCore.
* **Why not let it use my real account with least privilege?** You can, but for a demo or for letting an agent experiment, a disposable local AWS is simpler and costs nothing.
* **What stops a prompt injection?** Two layers. A deterministic hook refuses risky commands it recognises (a speed bump: it matches text). The container is the boundary: it holds no `~/.aws`, no home folder and no Docker socket, and it cannot see the agent process's environment. `tests/run-tests.sh --docker` proves this live. What it does not stop is the network: the shell has the Emulator container's outbound access, so it could send out what is in `out/work/`. For production agents, AgentCore harness lifecycle hooks and policies do this as managed features.
