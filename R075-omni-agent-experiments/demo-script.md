# R075 CloudWatch Omni agent experiments: demo script

**Length:** 8 minutes live (30 minutes setup beforehand)   **Audience:** app developers building agents, platform and DevOps teams   **Format:** live demo, workshop, booth

## The point (say this first)

CloudWatch Omni agent experiments run your agent over a fixed dataset, score each answer with AgentCore evaluators, and end with a verdict and an exit code. A prompt change that quietly breaks answers fails the build with a list of the cases it broke, before it reaches users.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` (with `AWS_PROFILE=YOUR_PROFILE`) | Your account ID |
| Transaction Search on in the Region | `aws xray get-trace-segment-destination --region us-west-2` | `CloudWatchLogs`, `ACTIVE` |
| Bedrock model access | `aws bedrock get-inference-profile --inference-profile-identifier us.anthropic.claude-haiku-4-5-20251001-v1:0 --region us-west-2` | A profile with `ACTIVE` status |
| Tools | `uv --version`, `aws --version`, `curl --version` | uv 0.9+, AWS CLI v2 |
| Docker | not needed | |

### Setup (do this 30 minutes before, not on stage)

1. `cd R075-omni-agent-experiments && export AWS_PROFILE=YOUR_PROFILE`
2. `./setup.sh --yes`. It should finish with `Setup complete. Next: ./run_gate.sh good`.
3. `./run_gate.sh good`. This makes the first passing run, then the controlled good run (about 8 minutes). It should end with `Verdict: Passed  (exit code 0)` and `Exit code: 0`. Because a passing run now exists, the on-stage `good` run takes only one pass (about 4 minutes).
4. Optional: run `./run_gate.sh bad` once to see the timing, then `./run_gate.sh good` again so the latest passing run is a good one.
5. Open the Omni web UI on Experiments, `r075-support-gate`, so the Runs table is ready.

### Screen layout

Left: a terminal at font size 18 or larger, in `R075-omni-agent-experiments/`. Right: an editor with `versions/good_prompt.txt` and `versions/bad_prompt.txt` side by side. A browser tab on the Omni Runs table.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Someone trimmed our support bot's prompt to save tokens. The bot still sounds friendly. Every test that checks it returns 200 still passes. Did we break anything?" | | |
| 0:45 | The pieces | "10 real questions with the answers we expect. A rule: 90% must pass, and nothing that passed last time may break." | `head -3 datasets/cases.jsonl`, `cat rules/release-gates.json` | The cases and the gates |
| 1:30 | Good run | "Gate the current prompt against the last passing run." | `./run_gate.sh good` | Cases answered, then a 3-minute span countdown |
| 2:00 | While it waits | "The agent sends OpenTelemetry spans to CloudWatch with a session ID per case. Omni scores the spans, not a copy of the answer. That's why we wait for them." | | `[agentcore] ... waiting for the agent's spans` |
| 4:30 | Verdict | "Passed, exit code 0. In CI, that is a green step." | | `Verdict: Passed  (exit code 0)`, `regressedCases 0` |
| 5:00 | The change | "Here is the token-saving edit. The facts moved to the website." | show `versions/bad_prompt.txt` | |
| 5:15 | Bad run | "Same dataset, same rule, compared with the run we just saw." | `./run_gate.sh bad` | The same progress lines |
| 7:30 | The click | "Failed, exit code 1, and here are the cases it broke, by name. Every answer sounded fine." | | `Verdict: Failed  (exit code 1)`, `Regressed cases (10)` and the list |
| 7:50 | Land small | "Bonus: the Runs table shows both runs side by side with tokens and estimated cost. The cheaper prompt was cheaper. It was also wrong." | browser: Runs table | Both runs, Passed and Failed |

## Talking points

* The exit code is the whole integration: 0 passed, 1 failed a check, 2 did not finish, 3 setup error. Any CI system can gate on it.
* The control run is the point. Pass rate alone misses a change that fixes one case and breaks another; regressed cases catches it.
* A run with no rule exits 0. If you forget `--rule`, every build passes.
* Judge models are noisy. Keep a pass-rate floor plus a small allowed drop, and do not require zero score regressions.
* Agent cost is a preview feature and shows list-price estimates, not your bill.

## Reset between runs

Nothing to reset. Each run uses new session IDs. To make `good` the latest passing run again after a `bad` run, you do not need to do anything, because failed runs are never chosen as the control. To start completely fresh: `./teardown.sh --yes && ./setup.sh --yes`.

## Teardown (after the event)

`./teardown.sh --yes`. It deletes the experiment and its runs, `/aws/cloudwatch/experiments/r075-support-gate`, the AgentCore results log group if one exists, and the `r075-experiments-role` role. It ends with `Teardown complete, nothing left.` Nothing bills while idle if you skip teardown, but the role and experiment stay.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| Every case `NOT_SCORED (SPANS_MISSING)` | Transaction Search is off, or spans are late | Check `aws xray get-trace-segment-destination`. Raise `evaluation_delay` in `config.yaml` |
| Exit 3, `CONTROL_RUN_NOT_FOUND` | No passing run in the experiment yet | `./run_gate.sh first` |
| Exit 3 naming `cloudwatch:...` or `bedrock-agentcore:Evaluate` | Missing permission | The `hint:` line names it; see README, Cost and permissions |
| `Something already listens on 127.0.0.1:8075` | A previous agent is still running | `lsof -i :8075`, then stop that process |
| `good` fails on one case | Judge noise | Rerun. If it repeats, loosen `minDelta` or `regressedCases` in `rules/release-gates.json` |
| Experiments calls go to us-east-1 | The CLI ignores `AWS_REGION` | Use the scripts; they pass `--region`. By hand, add `--region us-west-2` |

## Questions you may get

* Does my agent have to run on AgentCore? No. This one is a local HTTP server; the SDK calls any HTTPS endpoint, or `http://localhost`. See [Experiments](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-agents-experiments.html).
* Can I use my own scoring code? Yes: report your own scores from a script, and the service applies the rule the same way.
* What does a run cost? With 10 cases and one built-in evaluator, about 10 evaluation jobs plus judge tokens, which comes to cents. See [AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/).
* Is there CloudFormation support? None was found; the SDK creates the experiment on first use.
