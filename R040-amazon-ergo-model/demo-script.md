# R040 Amazon Ergo on Amazon Bedrock: demo script

**Length:** 5 minutes live (5 minutes setup beforehand)   **Audience:** application developers, ML engineers   **Format:** live demo / booth / self-serve

## The point (say this first)

Amazon Ergo is an open-weight model for software engineering and agentic work, and it is generally available on Amazon Bedrock. You call it through the same Converse API as any other model. The audience watches it read a repository, fix a failing test with tools, and sees the exact seconds, tokens and dollars the task took.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID and role |
| Ergo profile accepted for Converse (do this first) | `aws bedrock-runtime converse --region us-east-1 --model-id us.amazon.ergo-1.0 --messages '[{"role":"user","content":[{"text":"hi"}]}]' --query usage` | A `usage` object with token counts. For a `ValidationException`, see "If something goes wrong" below |
| Profile listed | `aws bedrock list-inference-profiles --region us-east-1 --query "inferenceProfileSummaries[?contains(inferenceProfileId,'ergo')].inferenceProfileId"` | `us.amazon.ergo-1.0` and `global.amazon.ergo-1.0` |
| Python 3.10+ (or `uv`) | `python3 --version` | 3.10 or newer |
| Docker (Emulator mode only) | `docker info` | Server section prints |

### Setup (10 minutes before)

1. `cd R040-amazon-ergo-model && cp config.example.yaml config.yaml`
2. Dry run, offline: `./run.sh --local`. It creates the Python environment (first run only) and ends with `After: pytest exit code 0 (3 passed ...)`.
3. Run the Converse check in the table, then do one full `./run.sh --real-aws` so the first call is warm.

### Screen layout

One terminal, large font, with `sample_repo/shop/pricing.py` and `sample_repo/tests/test_pricing.py` open in an editor beside it.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Show the bug | "Ten items should get 10% off. The test says so, the code says more than ten." | `./verify.sh` | `1 failed, 2 passed` then `PASS sample_repo has the expected failing test.` |
| 0:45 | Show the request | "Three tools, passed in the Converse toolConfig. Nothing Ergo-specific except the model ID." | `sed -n 1,40p src/tools.py` | `toolSpec` entries for `read_file`, `write_file`, `run_tests` |
| 1:30 | Run it | "Same API, different model ID. Watch the tool calls." | `./run.sh --real-aws --yes` (account checked in prep) | `[turn 1] tool read_file(...) -> ok` lines, a `run_tests`, a `write_file`, a final `run_tests` |
| 2:30 | Read the result | "The diff is one character. pytest was re-run by the script, not the model's word." | (same output) | A diff turning `quantity > 10` into `quantity >= 10`, `After: pytest exit code 0`, `tests edited: no` |
| 3:15 | Cost and speed | "This is what the task cost: seconds, tokens, dollars." | (same output) | `Elapsed ... s`, `input tokens ... output tokens ...`, `Cost at $1.10 in / $3.30 out ...` |
| 4:00 | Close | Use cases below | | |

**Offline fallback** (no network at the venue): run `./run.sh --local` for the scripted version and say so.

## Talking points

* **So what:** a model you can also download, fine-tune on Amazon SageMaker AI, and run elsewhere is available on Bedrock behind the same Converse API, with Bedrock's data protections (zero data retention, zero operator access, subject to automated abuse detection). Swapping models is one string.
* **Pricing:** the Ergo-1.0 model card lists $1.10 per million input tokens and $3.30 per million output tokens on the US profile this demo uses ($1.00 / $3.00 on the Global profile). Read the printed cost line against that: agent tasks are many small calls that re-send the conversation, so input tokens dominate.
* **For example:** a bot that opens a pull request with a fix when CI goes red; a migration agent that updates a framework version across fifty services and runs each service's tests; an on-call helper that reads logs and a repository and proposes a patch for a person to review; a coding agent in your IDE or CI pipeline that you can later tune on your own codebase.
* **Things to plan for:** output varies between runs, so keep a turn cap and verify with your own tests (this demo does). Use the cross-Region profile ID. Turbo mode is in limited preview.

## Reset between runs

Nothing to reset: each run works on a fresh temporary copy of `sample_repo/` that is deleted afterwards. To clear everything: `./teardown.sh`.

## Teardown (after the event)

```bash
./teardown.sh            # stops this demo's Emulator, deletes out/
./teardown.sh --venv     # also deletes the Python environment
./teardown.sh --check    # read-only: lists what exists, deletes nothing
./teardown.sh --all --yes  # everything, venv included, no prompts
```

The demo creates no AWS resources, so nothing in the account needs deleting or costs money when idle.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `ValidationException: The provided model identifier is invalid` | Region or model ID not enabled for your account, or a typo in `model_id` | Check `aws bedrock list-inference-profiles` and model access; use a US Region listed in the README |
| `AccessDeniedException` | Missing `bedrock:InvokeModel` on the profile and foundation model | Add the policy from the README |
| `ThrottlingException` | Account quota for the model | The client already retries with backoff; wait and rerun, or request a quota increase |
| `ExpiredToken` / no credentials | SSO session ended | `aws sso login` |
| Stops at 12 turns without passing | The model wandered | Rerun; output is non-deterministic. Raise `max_turns` if needed |
| `--emulator` hangs | Docker not running | Start Docker Desktop, rerun |

## Questions you may get

* **Is the Ergo output deterministic?** No. Run it twice and compare the tool calls.
* **Where do the weights live?** On Hugging Face under the Amazon Ergo Open-Weights License; on Bedrock you use the managed endpoint.
* **Can I run it in Europe?** Through the Global inference profile (`global.amazon.ergo-1.0`), which can route to EU and Asia Pacific Regions. The US profile keeps requests in US Regions.
* **How is this different from R041?** R041 runs the same task through the managed AgentCore harness instead of your own loop.
