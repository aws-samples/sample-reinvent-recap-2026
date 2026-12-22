# R040 Amazon Ergo on Amazon Bedrock: an open-weight model fixes a failing test

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

> [!CAUTION]
> **The test sandbox works on macOS only.** It uses macOS `sandbox-exec`. On Linux and Windows there is no sandbox: with `--allow-unsandboxed`, the code and tests the model writes run with access to your home directory, `~/.aws`, the network and any instance credentials. Use `--allow-unsandboxed` only on a disposable host that has no credentials except a role that can call Bedrock and nothing else.

<p align="center"><a href="video/r040-ergo-bedrock.mp4"><img src="video/r040-ergo-bedrock-poster.jpg" alt="Play the R040 video: Amazon Ergo on Amazon Bedrock: an open-weight model fixes a failing test (66 s, no sound)" width="480"></a></p>

**Video:** [r040-ergo-bedrock.mp4](video/r040-ergo-bedrock.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Amazon Ergo on Amazon Bedrock gets three tools through the Converse API, fixes a failing test in a copy of a small repo, and prints each tool call, the diff, the pytest result, tokens and estimated cost.
> * **Needs:** uv, AWS CLI v2, a signed-in AWS session, Bedrock model access, macOS for the test sandbox (see the caution above). Emulator dry run: Docker.
> * **Run:** `./run.sh --emulator` (wiring-only dry run, no model). Live AWS: `./run.sh` (the default mode); Region defaults to us-west-2; override with `--region` or an exported `AWS_REGION`.
> * **PASS looks like:** Emulator: `Wiring OK: Converse accepted the toolConfig, tools ran, the loop ended cleanly.`; live: `PASS  pytest: ... passed ...`.
> * **Teardown:** `./teardown.sh` removes what this demo created (this teardown has no `--check` flag). The demo creates no AWS resources.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes), [Configure it](#configure-it), [Cost](#cost), [Dry run on AWS Emulator](#dry-run-on-aws-emulator-wiring-only), [Clean up](#clean-up).

Amazon Ergo is an open-weight model built for software engineering and agentic work, and it is available on Amazon Bedrock. In this demo Ergo gets three tools (`read_file`, `write_file`, `run_tests`) and a small Python repo with one failing test. Its task is to make the test pass without changing the test. You watch every tool call, then the diff, the pytest result, the time taken, the tokens used and an estimated cost.

Ergo was announced on 1 December 2026 ([What's New](https://aws.amazon.com/about-aws/whats-new/2026/11/amazon-ergo-open-weight-foundation-model-amazon-bedrock/), [model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html)).

## Run it in 5 minutes

You need [uv](https://docs.astral.sh/uv/getting-started/installation/) (it installs Python 3.12+ for you), the AWS CLI v2, and AWS credentials for an account that can call Ergo (see [Permissions](#permissions-least-privilege)). The real-model run needs macOS for its test sandbox; on Linux or Windows read the caution above first.

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R040-ergo-bedrock
./verify.sh                                            # offline checks, about 10 seconds
AWS_PROFILE=YOUR_PROFILE AWS_REGION=us-west-2 ./run.sh
```

`./run.sh` prints the identity and Region it will use, asks before calling the model, then:

1. copies `sample_repo/` to a temporary folder (the agent never touches the original),
2. calls the Bedrock Runtime `Converse` API with a `toolConfig` for the three tools,
3. runs each tool call the model asks for inside the copy and sends back a `toolResult`,
4. stops at `end_turn` or after 12 turns,
5. runs pytest itself, prints the diff, the result, the elapsed seconds, the summed `inputTokens` and `outputTokens`, and the cost.

The output has this shape. The model's choices change between runs, so the number of turns, the tokens and the fix will vary:

```
==> us.amazon.ergo-1.0
  turn  1  ok  run_tests()
  turn  2  ok  read_file(path='loot.py')
  turn  3  ok  write_file(path='loot.py', content=<512 chars>)
  turn  4  ok  run_tests()
--- diff -------------------------------------------------------------
--- a/loot.py
+++ b/loot.py
...
PASS  pytest: 3 passed in 0.02s
      5 turns, 4 tool calls, stop: end_turn, 14.2s
      tokens in 9,812 / out 1,904   cost US$0.0171 (verify on pricing page)
```

The block above shows the format and is not a recorded result.

## What keeps the model in its lane

The tool layer and the OS sandbox enforce the rules. The prompt only describes them.

* **The model's code runs confined.** `run_tests` runs the Python the model wrote. On macOS it runs inside `sandbox-exec` with no `AWS_*` variables and a `HOME` inside the copy. It also has no network, so it cannot reach the instance metadata or container-credential endpoints, and it cannot read anything under your real home directory, so `~/.aws` is out of reach even by absolute path. It can write only inside the temporary folder. Without `sandbox-exec` (Linux, Windows) the agent refuses to call a real model. Add `--allow-unsandboxed` only inside a disposable VM or container whose credentials can call Bedrock and nothing else.
* Every path is resolved and must stay inside the temporary copy. `..`, absolute paths and symlinks that point outside are refused.
* Test files (`tests/`, `test_*.py`, `*_test.py`) and test configuration (`conftest.py`, `pyproject.toml`, `pytest.ini`, `setup.cfg`, `tox.ini`) cannot be written. Changing pytest's configuration would be another way to change the test.
* Protected names are matched without regard to case, because `Conftest.py` opens `conftest.py` on macOS and Windows.
* `run_tests` runs a fixed `python -P -m pytest` command with no shell and a 60-second timeout. `-P` keeps the copy off `sys.path`, so a `pytest.py` the model writes is never the pytest that runs.
* A refused call goes back to the model as a `toolResult` with `status: error`, so the model can try something else.
* At the end the script runs pytest itself and does not rely on what the model reports. It also hashes every test file and test configuration before the run and calls the run a FAIL if any of them changed.

## Configure it

Everything has a default. To change something, copy `config.example.yaml` to `config.yaml`:

| Key | Default | Meaning |
|---|---|---|
| `profile` | empty | AWS profile. Empty means `AWS_PROFILE` or your default credential chain |
| `region` | `us-west-2` | Source Region. The US profile can be called from us-east-1, us-east-2, us-west-1, us-west-2 |
| `model_id` | `us.amazon.ergo-1.0` | Inference profile ID. `global.amazon.ergo-1.0` routes worldwide |
| `price_per_1m_input`, `price_per_1m_output` | 1.10, 3.30 | US$ per million tokens, used only for the estimate |
| `max_turns` | 12 | Cap on Converse calls per run (1 to 12) |

Order of precedence: the `--region` and `--profile` flags first, then environment variables (`MODEL_ID`, `AWS_REGION`), then `config.yaml`, then the defaults. For the profile, a non-empty `profile` in `config.yaml` wins over an exported `AWS_PROFILE`. `MODEL_ID` is a common name, so a value left over from another tool also wins. `run.sh` prints the model and where it came from before it asks to continue.

```bash
export MODEL_ID=YOUR_MODEL
export AWS_REGION=YOUR_AWS_REGION
```

## Cost

The model card lists these on-demand prices (Standard tier, per million tokens, fetched 2026-12-07):

| Profile | Input | Output |
|---|---|---|
| `us.amazon.ergo-1.0` (US cross-Region) | US$1.10 | US$3.30 |
| `global.amazon.ergo-1.0` (Global cross-Region) | US$1.00 | US$3.00 |

A typical run should cost a few US cents. The ceiling is about US$0.50 per model: 12 turns at up to 8,192 output tokens each, plus the input. The printed cost is an estimate from the prices in your config. Verify the prices on the [Amazon Bedrock pricing page](https://aws.amazon.com/bedrock/pricing/).

The demo creates **no AWS resources**, so there is nothing that keeps billing after it stops.

## Permissions (least privilege)

`Converse` is authorized by `bedrock:InvokeModel`. A cross-Region profile needs permission on the profile in your source Region and on the foundation model in every Region the profile can route to. In the account we checked, `aws bedrock list-inference-profiles` in us-west-2 showed `us.amazon.ergo-1.0` routing to all four US Regions:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "InvokeErgoThroughTheUsProfile",
      "Effect": "Allow",
      "Action": "bedrock:InvokeModel",
      "Resource": [
        "arn:aws:bedrock:us-west-2:<ACCOUNT_ID>:inference-profile/us.amazon.ergo-1.0",
        "arn:aws:bedrock:us-east-1::foundation-model/amazon.ergo-1.0",
        "arn:aws:bedrock:us-east-2::foundation-model/amazon.ergo-1.0",
        "arn:aws:bedrock:us-west-1::foundation-model/amazon.ergo-1.0",
        "arn:aws:bedrock:us-west-2::foundation-model/amazon.ergo-1.0"
      ]
    }
  ]
}
```

This policy covers the US profile only. With `global.amazon.ergo-1.0` it returns `AccessDeniedException`; use the Global policy on the coding tools page linked below instead.

Replace `us-west-2` in the profile ARN with your source Region. `run.sh` also calls `sts:GetCallerIdentity`, which needs no permission. The [Ergo coding tools page](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0-coding-tools.html) shows a broader policy with `*` Regions and accounts, if you prefer that.

**Model access.** Per [Access Amazon Bedrock foundation models](https://docs.aws.amazon.com/bedrock/latest/userguide/model-access.html), most models are enabled on first use. Some models also need account-level access. Before you present, check that the model is listed for your account:

```bash
aws bedrock list-foundation-models --region us-east-2 --query "modelSummaries[?modelId=='amazon.ergo-1.0'].modelId" --output text
```

It prints `amazon.ergo-1.0` when the model is enabled for your account. If it prints nothing, enable model access before you present.

## Dry run on AWS Emulator (wiring only)

```bash
./run.sh --emulator
```

This starts [AWS Emulator](https://github.com/aws/aws-emulator) on `127.0.0.1:9297` with telemetry off, points boto3 at it and runs the same loop. **It proves the wiring only.** The request shape, the `toolConfig`, the tool dispatch, the `toolResult` round trip and the usage summing all work. It does not prove the fix, because the Emulator runs no model.

What we checked on release v1.0.1111 (2026-12-07):

* Published fidelity for `bedrockruntime`: 148 of 214 units pass. `Converse`: 3 of 3.
* The local Emulator has no language model; any model ID in its catalog proves the wiring. The dry run uses `us.amazon.nova-lite-v1:0` as a stand-in and prints no cost.
* With a `toolConfig`, the Emulator answers turn 1 with a `toolUse` for the first tool (placeholder input `path='path'`). After the `toolResult` it answers `end_turn` with a note that no language model runs. The bug stays unfixed, and the script says so.

## Files

| File | What it does |
|---|---|
| `run.sh` | The demo: real AWS by default, `--emulator` for the wiring-only dry run |
| `src/agent.py` | Config, the Converse tool loop and the report |
| `src/tools.py` | The sandbox: `read_file`, `write_file`, `run_tests`, the diff |
| `sample_repo/` | A small module with a deliberate bug (`split_loot` drops the remainder) and its test |
| `tests/` | The demo's own tests: sandbox escapes, test-file writes, the OS sandbox probe (no real home, no `~/.aws`, no network), cost math, a stubbed loop |
| `verify.sh` | Offline checks: ruff, mypy --strict, pytest, `bash -n`, and that `sample_repo` fails |
| `teardown.sh` | Stops an Emulator this demo left running with `--keep` and deletes leftover sandbox copies |
| `demo-script.md` | Presenter guide |

## Tests

```bash
./verify.sh
```

The agent loop tests use botocore's `Stubber` on a real `bedrock-runtime` client. No request leaves the machine, but every request is validated against the service model. A malformed `toolConfig` fails there before it can fail on stage.

## Things to know

* **The agent runs code the model writes.** The `sandbox-exec` confinement described above is a guard, not a security boundary: Apple has deprecated `sandbox-exec`, and the code still runs as you. Code under test also runs in the same process as pytest, so it could fake an exit code. Read the printed diff before you trust a PASS. Run the demo in a disposable environment with a least-privilege profile.
* **The output varies between runs.** The demo caps the run at 12 turns and botocore retries at 3 attempts. If a run fails to fix the bug, that is a result too; run it again.
* **Ergo always reasons**, and the model card asks for an output limit of at least 8,192 tokens. The demo sends exactly that.
* **In-Region inference is not supported.** Call the profile ID, not `amazon.ergo-1.0`.
* **Benchmarks are AWS's claims, not results from this demo.** The [Ergo product page](https://aws.amazon.com/products/ergo/) says that among US open-weight models, Ergo ranks first on all seven coding benchmarks AWS compared.

## Status of the facts in this README

Checked on 2026-12-07:

| Fact | Status | Source |
|---|---|---|
| Model ID `amazon.ergo-1.0`, profiles `us.amazon.ergo-1.0` and `global.amazon.ergo-1.0`, base ID not callable | Verified in the docs and live: both profiles are `ACTIVE` in `list-inference-profiles` (us-west-2) | [Model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html), [coding tools page](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0-coding-tools.html) |
| US profile source Regions: us-east-1, us-east-2, us-west-1, us-west-2 | Verified in the docs | Model card |
| US profile destination Regions | Conflicting sources. The model card table lists us-east-2 only. The live profile and the What's New post list all four US Regions. The IAM policy above covers all four | Model card, What's New, `list-inference-profiles` |
| Prices US$1.10 / US$3.30 (US), US$1.00 / US$3.00 (Global) | From the model card. Check the [pricing page](https://aws.amazon.com/bedrock/pricing/) for current prices | Model card |
| Model access step | Documented: check that `list-foundation-models` lists `amazon.ergo-1.0` for your account before you present | [Model access](https://docs.aws.amazon.com/bedrock/latest/userguide/model-access.html) |

## Go further

The weights are open, so you can fine-tune Ergo on your own data with [Amazon SageMaker AI model customization](https://aws.amazon.com/sagemaker/ai/model-customization/).

## Clean up

```bash
./teardown.sh            # add --venv to delete the local .venv too
```

No AWS resources are created, so there is nothing to delete in your account.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
