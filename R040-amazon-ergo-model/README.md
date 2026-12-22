# R040 Amazon Ergo on Amazon Bedrock: fix a failing test with an open-weight model

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

> [!CAUTION]
> **The test sandbox works on macOS only.** It uses macOS `sandbox-exec`. On Linux and Windows there is no sandbox: with `--allow-unsandboxed`, the code and tests the model writes run with access to your home directory, `~/.aws`, the network and any instance credentials. Use `--allow-unsandboxed` only on a disposable host that has no credentials except a role that can call Bedrock and nothing else.

<p align="center"><a href="video/r040-amazon-ergo-model.mp4"><img src="video/r040-amazon-ergo-model-poster.jpg" alt="Play the R040 video: Amazon Ergo on Amazon Bedrock: fix a failing test with an open-weight model (66 s, no sound)" width="480"></a></p>

**Video:** [r040-amazon-ergo-model.mp4](video/r040-amazon-ergo-model.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** a Converse API tool-use loop on Amazon Bedrock where Amazon Ergo reads a small repo, fixes a failing test, and prints the diff, the pytest result, tokens and cost.
> * **Needs:** Python 3.10+ (or uv). Live AWS: AWS CLI v2, a signed-in AWS session, Bedrock model access, macOS for the test sandbox (see the caution above). Emulator: Docker.
> * **Run:** `./run.sh --local` (offline rehearsal, a scripted client plays the fix, no model). Live AWS: `./run.sh --real-aws`; Region defaults to us-east-1; override with `--region`.
> * **PASS looks like:** `After: pytest exit code 0 (3 passed ...)`.
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing. The demo creates no AWS resources.
> * **More:** [Modes](#modes), [Run it in 5 minutes](#run-it-in-5-minutes), [Cost](#cost), [Things to know](#things-to-know).

Amazon Ergo is an open-weight foundation model for software engineering and agentic work, generally available on Amazon Bedrock. You call it like any other Bedrock model, through the Converse API, using a cross-Region inference profile: `us.amazon.ergo-1.0` (US Regions) or `global.amazon.ergo-1.0`. Because the weights are open, you can also fine-tune them on Amazon SageMaker AI.

**What the demo shows.** A short Python agent hands the model a small repository with one failing test and three tools (`read_file`, `write_file`, `run_tests`) defined in the Converse `toolConfig`. The loop runs until the model stops. The terminal then prints every tool call, the diff, an independent pytest result, elapsed seconds, input and output tokens from `usage`, and the cost at the configured per-token prices.

## Modes

| Mode | Command | What it proves | Needs |
|---|---|---|---|
| Real AWS | `./run.sh --real-aws` | Ergo (or any model ID) fixes the test through Converse tool use, with real timing, tokens and cost | AWS sign-in, Bedrock access to the model, macOS (elsewhere only `--allow-unsandboxed` on a disposable host, see the caution above) |
| Local | `./run.sh --local` | The loop, tools, diff and cost line, using a scripted client (no model) | Python 3.10+ |
| Emulator | `./run.sh --emulator` | The Converse request (`toolConfig`, `toolResult` follow-up) is accepted and answered. Wiring only | Docker |

AWS Emulator fit: **Partial, wiring only.** The Emulator has no language model: Converse returns canned text, and when you pass a `toolConfig` it returns a placeholder `toolUse` (empty-valued arguments), then a canned text answer once you send a `toolResult`. Token counts and latency are not meaningful. Any model ID in its catalog proves the wiring, so Emulator mode uses `us.amazon.nova-2-lite-v1:0`. Probed against Emulator v1.0.1111: `Converse` (plain, with `toolConfig`, with `toolResult`) OK; `list-inference-profiles` OK (94 profiles); no 501 responses seen. The agent never expects a fix from the Emulator.

## Run it in 5 minutes

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R040-amazon-ergo-model
cp config.example.yaml config.yaml        # optional: every key has a default
./run.sh --local                           # 10 s: offline rehearsal, creates the Python environment on first run
aws sts get-caller-identity                # signed in?
./run.sh --real-aws                        # the demo
```

## Sample output

A real run prints every tool call (`[turn N] tool read_file(...) -> ok`), the model's last message, the diff, `After: pytest exit code 0 (3 passed ...)`, the turn and tool-call counts, the elapsed seconds, the input and output tokens, and the cost line. The model's choices vary between runs, so the turns, tokens and cost vary too.

Emulator wiring check:

```
  [turn 1] tool read_file(path=path) -> error: error: no such file: path
  model: No language model runs in this emulator. amazon.nova-2-lite-v1:0 generated no text for this request. ...
Turns 2, tool calls 1, stop reason end_turn, tests edited: no
Wiring check: OK (Emulator output is canned, so the fix itself is not expected)
```

## Request and response shapes (verified)

Request (`boto3` `bedrock-runtime` `converse`): `modelId`, `messages`, `system`, `toolConfig.tools[].toolSpec{name, description, inputSchema.json}`, `inferenceConfig.maxTokens`. Response: `output.message.content[]` containing `text` or `toolUse{toolUseId, name, input}`, `stopReason` (`tool_use` or `end_turn`), `usage{inputTokens, outputTokens, totalTokens}`. The agent returns each result as a `user` message with `toolResult{toolUseId, content[{text}], status}`. The assistant message is appended exactly as received. The agent sets no `temperature`, so the model's defaults apply.

## Cost

* Idle: $0. The demo creates no AWS resources.
* Pricing: the [Ergo-1.0 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html) (read 11 Dec 2026) lists **$1.10 per million input tokens and $3.30 per million output tokens** for the US profile `us.amazon.ergo-1.0` that this demo uses, and $1.00 / $3.00 for the Global profile. The defaults in `config.yaml` are the US prices; set 1.00 / 3.00 if you switch to `global.amazon.ergo-1.0`. Check the Bedrock pricing page before you quote them. The prices drive only the printed cost line.
* A run is a few thousand tokens per turn, so well under $0.10.

## Least-privilege permissions

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Action": "bedrock:InvokeModel",
    "Resource": [
      "arn:aws:bedrock:us-east-1:123456789012:inference-profile/us.amazon.ergo-1.0",
      "arn:aws:bedrock:us-east-1::foundation-model/amazon.ergo-1.0",
      "arn:aws:bedrock:us-east-2::foundation-model/amazon.ergo-1.0",
      "arn:aws:bedrock:us-west-1::foundation-model/amazon.ergo-1.0",
      "arn:aws:bedrock:us-west-2::foundation-model/amazon.ergo-1.0"
    ]
  }]
}
```

Replace `123456789012` with your account and `us-east-1` in the profile ARN with the Region you call from. The foundation-model ARNs are the four Regions the US profile can route to ([Ergo-1.0 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html)). This policy is US-only: `global.amazon.ergo-1.0` needs its own statement for the Global profile ARN and the foundation model in every Region that profile can route to. Converse is authorised by `bedrock:InvokeModel`; the demo never streams, so `InvokeModelWithResponseStream` is not needed. `run.sh` also calls `bedrock:ListInferenceProfiles` and `sts:GetCallerIdentity` for its pre-check; both are optional.

## Things to know

* Use the cross-Region profile ID, not `amazon.ergo-1.0`. US profile Regions: us-east-1, us-east-2, us-west-1 (routing), us-west-2. The AgentCore harness announcement lists us-east-1, us-east-2 and us-west-2 as harness Regions for US Geo. The Global profile can route to EU and Asia Pacific, not China.
* Output is non-deterministic and the loop is capped (`max_turns`, default 12). Benchmark claims in AWS posts are not demo results.
* **The agent runs code the model writes.** `run_tests` starts pytest on the model's edits. On macOS it runs inside `sandbox-exec` with a minimal environment and a throwaway `HOME`: no `AWS_*` variables, no network, no reads of your real home directory (so no `~/.aws`), writes only inside the temporary copy. Without `sandbox-exec` (Linux, Windows) the agent refuses to run a real model; add `--allow-unsandboxed` only inside a disposable VM or container whose credentials can call Bedrock and nothing else. Treat it as a guard, not a security boundary: `sandbox-exec` is deprecated by Apple, and the model's code still runs as you.
  * The macOS profile starts from `(allow default)` and then denies network, reads of your home directory, and writes outside the temporary copy. Everything else stays allowed: reads elsewhere on disk (for example `/etc`, `/Users/Shared`, `/Volumes`), starting other programs, and local IPC (mach lookups). Whether `(deny network*)` also blocks local Unix sockets was not checked.
  * With `--allow-unsandboxed` there is no confinement at all: the model's code can read `~/.aws` and any other file you can read, use the network, and reach the instance metadata endpoint (`169.254.169.254`) or a container credentials endpoint. The environment allowlist removes `AWS_*` variables, nothing more. Use it only on a throwaway host with no `~/.aws`, a role that can call only Bedrock, and either no instance role or IMDSv2 with a hop limit of 1.
* Teardown removes only what the demo created: the Python environment (marked with `.r040-demo-venv`) and an Emulator that `run.sh --emulator --keep` started (marked in `~/.cache/sample-reinvent-recap-2026/`). Anything else is left alone.
* The agent restricts the model to a temporary copy of `sample_repo/`, refuses paths outside it, and makes `tests/` and the pytest config files (`pytest.ini`, `conftest.py`, `setup.cfg`, `tox.ini`, `pyproject.toml`, at any depth, compared case-insensitively) read-only. It re-runs pytest itself, starting it so a model-written `pytest.py` or `sitecustomize.py` in the copy cannot stand in for pytest, and fails the run if any test or config file was added, changed or deleted. The copy is removed on every exit path; `./teardown.sh` also sweeps copies from a killed run (only `r040-*` temp folders that you own and that carry the demo's marker file).
* `./run.sh --real-aws` shows the caller and asks before it calls the model; `--yes` skips the question.
* To keep the weights and fine-tune them: Amazon SageMaker AI supports fine-tuning Ergo.
* R041 reuses the same task through the AgentCore harness, which calls Ergo through Converse with the same profile IDs.

## Files

| File | Purpose |
|---|---|
| `run.sh` | `--real-aws`, `--local`, `--emulator`; `-h` for options |
| `src/agent.py` | Converse tool-use loop, diff, tokens, cost |
| `src/tools.py` | `read_file`, `write_file`, `run_tests` (sandboxed pytest) and their `toolSpec` definitions |
| `sample_repo/` | `shop/pricing.py` with a deliberate off-by-one, and `tests/test_pricing.py` |
| `config.example.yaml` | Every setting, defaults shown |
| `verify.sh` | Runs the sample's pytest (expects the shipped bug). It takes no directory argument, so it never runs other code with your environment |
| `teardown.sh` | Stops this demo's Emulator, deletes `out/`; `--venv` also deletes the Python environment; `--check` lists what exists and deletes nothing; `--all --yes` removes everything, venv included |
| `lib.sh`, `requirements.txt` | Shared setup, pinned `boto3` and `pytest` (environment lives in `~/.cache/sample-reinvent-recap-2026/r040-venv`) |
| `tests/run-tests.sh` | Offline checks; ends with `All checks passed.` |
| `demo-script.md` | Presenter guide |

## Tests

```bash
tests/run-tests.sh
```

Checks shell syntax, tool sandboxing (path escapes, symlinks, read-only tests), the Converse `toolSpec` shape, cost math, the loop with a scripted client (fixes the test, turn cap, error reporting), and `run.sh --local` end to end.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
