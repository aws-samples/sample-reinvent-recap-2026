# R094 AWS Assurance: demo script

**Length:** 8 minutes live (20 minutes setup, plus up to an hour of discovery beforehand)   **Audience:** security and compliance teams, platform teams, DevOps engineers   **Format:** live demo / workshop

## The point (say this first)

AWS Assurance finds the compliance gaps in resources you just deployed, ranks them with steps to fix, and confirms the fix with the next assessment. Nobody collects screenshots for an auditor.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity --profile YOUR_PROFILE` | Your account ID |
| Region is an Assurance Region | `grep region config.yaml` | us-east-1, us-west-2, ap-southeast-2, ap-northeast-1 or eu-west-1 |
| CDK bootstrapped | `./setup.sh` | `CDK bootstrap stack found` |
| Tools | `uv --version`, `node --version` | uv present, Node 20+ |

Docker is not needed: the AWS Emulator isn't used.

### Setup (an hour before, not on stage)

1. `./setup.sh` and set `profile: YOUR_PROFILE` in `config.yaml`.
2. `./run.sh --prepare --yes`. It deploys the stack, creates the environment, publishes the framework, creates the project and waits for discovery. It ends with `ready: framework r094-sample-guardrails 1.0 enabled in project r094-gaps`. Enabling the framework schedules a daily assessment, so this step can use about 3 APUs.
3. Open a terminal at 16 pt or larger in `R094-assurance-compliance/`, and a browser tab on `cdk/gaps_stack.py`.

### Screen layout

Left: the terminal. Right: `cdk/gaps_stack.py`, scrolled to `ingress_rules`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Ever had an auditor ask for proof, and spent a week collecting screenshots?" | | |
| 0:30 | The gaps | "Three resources, three gaps you have probably shipped: no access logs, a group that allows SSH from a whole /8, a topic with no key." | show `gaps_stack.py` | the bucket, `from_port=SSH_PORT`, the topic |
| 1:30 | Run | "Assurance already discovered these. Now we assess them against three controls." | `./run.sh --yes` | `assessment <id> started`, then `still cooking` lines |
| 3:00 | Ranked findings | "Each gap is a task, ranked, with steps to fix and the resource named." | | `Findings, ranked (3 open)`, `#1 [..] NET-1`, `resource: sg-...`, `remediation: ...` |
| 4:30 | The fix | "One line of CDK: the group keeps HTTPS from its own VPC." | | `4. Fixing one gap in CDK`, the deploy, `still cooking: N min` |
| 6:30 | The click | "Same assessment, same three controls. The task closed on its own: Assurance checked the fix." | | `CLOSED ... NET-1`, `NOW MET NET-1-R1`, `VERDICT: WORKING` |
| 7:30 | Land small | "Two gaps are still open. They will still be open tomorrow morning too. That's the daily assessment." | | `STILL OPEN` lines |

## Talking points

* The customer value: evidence comes from the resources, not from people, and a fix is confirmed by the next assessment.
* Use case: a platform team scopes a project to one CloudFormation stack by its `aws:cloudformation:stack-name` tag and gets a readiness score per application.
* Plan for: five launch Regions, discovery that can take up to an hour on a new environment, and per-control billing (APUs), so start with the controls you need.
* Custom frameworks: your own controls, in plain language, mapped to control intents such as `networkIngressConfiguration`.

## Reset between runs

`./run.sh --yes` starts from the gap state again: it redeploys `fix=false`, then assesses twice. Each full run is about 6 APUs (USD 0.60 at USD 0.10 per APU). To start completely fresh, run `./teardown.sh --yes` and then `./run.sh --prepare --yes`.

## Teardown (after the event)

`./teardown.sh --yes`. It deletes the framework, the project, the environment, the stack and (if the demo created it) the service-linked role, then prints `none:` for each resource type and `Nothing left.` If you leave the environment, the framework is assessed daily and each run is about 3 APUs.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `the project still misses ...` | First discovery not finished, or tags not recorded yet | Wait and rerun `./run.sh --prepare` |
| `assessment ... still IN_PROGRESS` | Slow assessment | Rerun `./run.sh`; it joins the running assessment |
| `VERDICT: NOT WORKING`, NET-1 still open | Assessment ran before the change was recorded | Raise `settle_minutes` in `config.yaml`, rerun |
| `No AWS credentials` | Sign-in expired | Sign in again, rerun |
| `LEFT: AWS Config service-linked recorder` | Background cleanup after DeleteEnvironment | Run `./teardown.sh --yes` again in a few minutes |

## Questions you may get

* How often does it reassess? Daily by default, or continuously when a change is detected, per framework. See [Getting started](https://docs.aws.amazon.com/assurance/latest/userguide/getting-started.html).
* Can I use SOC 2 or NIST? Yes, as managed frameworks. This demo uses three custom controls to keep the cost to cents.
* Can an AI assistant ask about the findings? Yes, through the hosted Assurance MCP server; see the README.
