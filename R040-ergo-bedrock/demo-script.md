# R040 Amazon Ergo on Amazon Bedrock: demo script

**Length:** 5 minutes live (10 minutes setup beforehand)   **Audience:** developers, teams building coding agents, anyone weighing open-weight models   **Format:** booth or live demo

## The point (say this first)

"Amazon Ergo is an open-weight model for coding and agent work, and you can call it on Amazon Bedrock. I'll give it a small repo with a failing test and three tools, and ask it to make the test pass without touching the test. You'll see every tool call, the diff it writes, the test result, and what it cost."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| uv | `uv --version` | A version prints. Install from docs.astral.sh/uv if not |
| AWS CLI v2 | `aws --version` | `aws-cli/2.x` |
| AWS signed in | `aws sts get-caller-identity --profile YOUR_PROFILE` | Your identity ARN |
| Ergo is enabled in the account | `aws bedrock list-foundation-models --region us-east-2 --profile YOUR_PROFILE --query "modelSummaries[?modelId=='amazon.ergo-1.0'].modelId" --output text` | `amazon.ergo-1.0`. If empty, enable model access before you present live |
| The US profile is active | `aws bedrock list-inference-profiles --region us-west-2 --profile YOUR_PROFILE --query "inferenceProfileSummaries[?inferenceProfileId=='us.amazon.ergo-1.0'].status" --output text` | `ACTIVE` |
| Permissions | See the README's IAM section | `bedrock:InvokeModel` on the profile and the four US model ARNs |
| Docker (only for the Emulator fallback) | `docker info` | A "Server" section prints |

### Setup (10 minutes before, not on stage)

1. Get the repo and go to the demo folder:
   ```bash
   git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
   cd sample-reinvent-recap-2026/R040-ergo-bedrock
   ```
2. Offline checks: `./verify.sh`. It should end with `All offline checks passed.`
3. Full rehearsal: `AWS_PROFILE=YOUR_PROFILE AWS_REGION=us-west-2 ./run.sh --yes`. It should end with `PASS  pytest: 3 passed`. The model's choices vary between runs, so note the turns and the cost you got to quote them.
4. Fallback rehearsal: `./run.sh --emulator`. It should end with `Wiring OK`.
5. Open `sample_repo/loot.py` and `sample_repo/tests/test_loot.py` in an editor.

### Screen layout

Editor on the left with `loot.py` and `test_loot.py`. Terminal on the right, font size 18 or larger, in `R040-ergo-bedrock/`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | The point | The opening above. | | |
| 0:30 | The patient | "We have a loot splitter. It's supposed to hand out every crown, and one test says it doesn't." | `cd sample_repo && uv run --project .. pytest -q; cd ..` | `1 failed, 2 passed`, failing `test_every_crown_is_handed_out` |
| 1:00 | The rules | "The model gets three tools. They work on a temporary copy. It can't leave that folder, and it can't edit tests or pytest config. The code it writes runs under macOS `sandbox-exec`: no network, no reads of my home folder, so no `~/.aws`. That is a guard, not a security boundary, so I run this in a disposable account with a least-privilege profile." | Show `src/tools.py`, `is_protected`, `Sandbox.resolve` and `sandbox_profile` | |
| 1:45 | Run it | "Now it's Ergo's turn." | `AWS_PROFILE=YOUR_PROFILE AWS_REGION=us-west-2 ./run.sh --yes` | One line per tool call: `run_tests`, `read_file`, `write_file`, `run_tests` (the order varies) |
| 3:00 | The diff | "This is what it changed. The original folder is untouched." | (in the output) | A unified diff of `loot.py` only |
| 3:30 | The proof | "We don't trust its word that the tests pass. The script runs pytest itself at the end." | (in the output) | `PASS  pytest: 3 passed`, the turns, seconds, tokens and cost |
| 4:15 | Talking points | See below. | | |
| 4:45 | Optional fallback | "No account? This runs the same loop against a local AWS Emulator. It proves the wiring only, because no model runs there." | `./run.sh --emulator` | `Wiring OK` and an unfixed test |

## Talking points

* **The so what:** an open-weight coding model you can call through the same Bedrock API as other models, with tool use. You can also download the weights and fine-tune them on your own code.
* **Use case:** a CI bot that picks up a red test, proposes a fix in a sandbox, and opens a pull request for a human to review.
* **Guardrails live in code:** path checks and read-only test files are enforced by the tool layer, whatever the model asks for.
* **Things to know:** Ergo is available through US and Global cross-Region inference only, with no in-Region option. It always reasons, so give it at least 8,192 output tokens. Output differs between runs. Benchmark numbers are AWS's published claims and not results from this demo.

## Reset between runs

Nothing to reset: each run works on a fresh temporary copy, and `sample_repo/` never changes. To clear anything left behind by a crash: `./teardown.sh`.

## Teardown (after the event)

```bash
./teardown.sh --venv
```

No AWS resources are created. Cost is per run only: typically a few US cents, at most about US$0.50 per model.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `ValidationException: The provided model identifier is invalid` | Region or model ID not enabled for your account | Run the "Ergo is enabled" check above and `aws bedrock list-inference-profiles`. Use us-east-1, us-east-2, us-west-1 or us-west-2 with the US profile |
| `AccessDeniedException` | Missing `bedrock:InvokeModel` on the profile or a routed model ARN | Apply the README's IAM policy |
| `ThrottlingException` | Quota used up | Wait a minute, or switch to `MODEL_ID=global.amazon.ergo-1.0` |
| `Could not get credentials` | Not signed in | `aws sso login --profile YOUR_PROFILE` |
| `FAIL  pytest` after 12 turns | The model did not finish the fix this time | Say so; it is a real result. Run it once more |
| `US cross-Region profile; call it from one of ...` | `AWS_REGION` is set to a non-US Region | `export AWS_REGION=us-west-2` |
| `--emulator`: Docker not running | Docker Desktop is stopped | Start it and retry |

## Questions you may get

* **Can I run Ergo myself?** Yes. The weights are on Hugging Face (`Amazon-FMR/Ergo`), linked from the model card.
* **Why Converse and not the OpenAI-compatible API?** Both are supported for Ergo. Converse uses the same request shape for every Bedrock model, so switching models needs no code changes.
* **Does Bedrock keep my code?** The model card says Ergo on Bedrock runs with zero data retention and zero operator access.
* **Could the model cheat by editing the test?** It can try; the tool refuses, returns an error, and the final pytest run is done by the script.
