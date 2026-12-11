# R041 AgentCore harness with Amazon Ergo: demo script

**Length:** 5 minutes live (10 minutes setup beforehand)   **Audience:** developers building agents, platform teams   **Format:** live demo or booth

## The point (say this first)

"The AgentCore harness is an agent loop you configure instead of code. Now it runs Amazon Ergo, and you can override the model ID for one call in the middle of a conversation. The default is Ergo on the US profile. I'll tell the agent a secret word, switch to the Global profile for one turn, switch back, and ask for the word."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity --profile YOUR_PROFILE` | Your account |
| **Amazon Ergo enabled in the account** | `aws bedrock list-foundation-models --region us-west-2 --query "modelSummaries[?modelId=='amazon.ergo-1.0'].modelId" --output text` | `amazon.ergo-1.0`. If it prints nothing, confirm the model is enabled in your account before you present. The inference profile list does not show model access. See [the troubleshooting table](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0-coding-tools.html). |
| Region | `echo $AWS_REGION` | `us-west-2` (or us-east-1 / us-east-2) |
| Tools | `uv --version`, `aws --version` | uv installed; AWS CLI v2 (harness commands need 2.34.35+, the scripts do not) |

### Setup (10 minutes before, not on stage)

1. `cd sample-reinvent-recap-2026/R041-agentcore-harness-ergo`
2. `export AWS_PROFILE=YOUR_PROFILE AWS_REGION=us-west-2`
3. `./setup.sh --yes`. It ends with `PASS Setup complete` after about 4 minutes. It prints a warning if the Ergo model is not listed for the account.
4. Dry run: `./run.sh`. It should end with `PASS Two profiles, one session, one secret.`
5. `./verify.sh` should end with `PASS Verify complete.`

### Screen layout

One terminal, font size 18 or larger. Optionally a browser tab on [Models and instructions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-models.html).

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | The point | The opening above. | | |
| 0:30 | The harness exists | "One harness, a default model, no orchestration code." | `uv run python src/harness_admin.py show` | `READY version 1 model us.amazon.ergo-1.0` |
| 1:00 | Three turns | "Same session id for all three. Only turn 2 passes a model." | `./run.sh` | Turn 1 notes MANGO; turn 2 answers with a Python function on `global.amazon.ergo-1.0`; turn 3 says MANGO |
| 2:30 | The code | "This is the whole switch: one `model=` argument on one call." | open `src/switch_model.py`, `invoke_turn` | the `model=override` branch |
| 3:00 | Default untouched | "The override didn't change the harness." | (printed by run.sh) `After: ... model us.amazon.ergo-1.0` | same version and model as before |
| 3:30 | Change the default (optional, pre-recorded) | "To switch for good, update the harness. It takes about three minutes." | `./run.sh --ergo-default` | `version 2 default model global.amazon.ergo-1.0`, then reverted in version 3 |
| 4:30 | Wrap | "Any model ID, switch per call, context carries over. Now you try: swap turn 2 back to `us.amazon.ergo-1.0` and watch nothing change." | `R041_ERGO_MODEL_ID=us.amazon.ergo-1.0 ./run.sh` | the same three turns |

## Talking points

* **So what:** you can try a cheaper or more specialised model on one step of a live conversation without redeploying or losing context.
* **Use case:** an agent runs on Ergo, which is built for software engineering, on the US profile ($1.10 / $3.30 per million tokens) and routes one step through the Global profile ($1.00 / $3.00) without losing context.
* **Things to plan for:** Ergo is available only through cross-Region inference profiles (`us.` or `global.`). The execution role must allow every model you might switch to. The response stream does not name the model that answered. Create, update and delete each take a few minutes, so do them before going on stage.

## Reset between runs

Nothing to reset. Each `./run.sh` uses a fresh session id. If you ran `--ergo-default`, it has already reverted the default.

## Teardown (after the event)

```bash
./teardown.sh --yes
```

It deletes the harness (and waits), the IAM role and the harness's log groups, then sweeps; `./teardown.sh --check` shows what exists without deleting anything. It leaves a role or harness alone if setup did not create it. Cost if left running: the idle harness costs nothing by itself; sessions and tokens bill only when invoked.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| Turn 2 `ValidationException: The provided model identifier is invalid` | Region or model ID not enabled for your account | Check `aws bedrock list-inference-profiles` and model access (the check above). Turns 1 and 3 still prove the session |
| Turn 2 `AccessDeniedException` | The execution role lacks the turn-2 profile | Re-run `./setup.sh` with the same `ergo_model_id` |
| `no harness named r041_harness_ergo` | Setup not run, or torn down | `./setup.sh` |
| `CREATE_FAILED` mentioning the role | IAM still propagating | `./setup.sh` again (it retries 3 times) |
| Turn 3 does not say MANGO | Model non-determinism, or a different session id | Re-run once; all three turns share one session id |

## Questions you may get

* **Does it remember across sessions?** Only with Memory enabled. This demo disables it; context here comes from reusing the session. See [Memory](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-memory.html).
* **Can I switch to non-Bedrock models?** Yes: OpenAI, Gemini and LiteLLM configs, with keys in AgentCore Identity.
* **Is there a CDK construct?** The AgentCore CLI generates CDK on `agentcore deploy`; this demo uses scripts.
