# R043 Amazon Bedrock AgentCore: Strands Box support: demo script

**Length:** 6 minutes live with `--local` and `--dev`, 10 minutes with the deployed part (20 minutes setup beforehand)   **Audience:** application developers, security engineers   **Format:** live demo, booth, workshop

## The point (say this first)

Strands Box runs your agent in a sandbox that denies every network request you haven't allowed, and AgentCore Runtime can now run your agent inside it. You'll see the same request blocked, then allowed by a one-line change, and every decision written down as a log record.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Apple silicon Mac or Linux ARM64 | `uname -sm` | `Darwin arm64` or `Linux aarch64` |
| Docker running and signed in | `docker info` | Server section prints, no error |
| AWS signed in (`--dev`, `--real-aws`) | `aws sts get-caller-identity` | Your account ID |
| Region supports Runtime V2 | `grep region config.yaml` (default us-west-2) | A Region marked V2 (ARM64) on the [Supported Regions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/agentcore-regions.html) page |
| Model access | `aws bedrock-runtime converse --region us-west-2 --model-id global.anthropic.claude-sonnet-5-5 --messages '[{"role":"user","content":[{"text":"hi"}]}]' --query output.message.content[0].text` | A short reply |
| Node 20.12+, uv, Python 3 | `node --version`, `uv --version`, `python3 --version` | Versions print |
| Preview status | [Box on AgentCore guide](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-get-started-box.html) | Note says Strands Box is in preview |

### Setup (do this 20 minutes before, not on stage)

1. `./setup.sh` installs the AgentCore CLI and Box into `~/.cache/sample-reinvent-recap-2026/r043` and creates the project there. It ends with `PASS Setup complete.`
2. Dry run: `./run.sh --local`. It should finish with `PASS Same program, same request: example.com was refused by default-deny, then allowed by one added permit.`
3. Dry run: `./run.sh --dev` (about 3 minutes, image builds included). It should finish with `PASS Denied with 'Tunnel connection failed: 403 Forbidden', then allowed after one profile entry.` The second run is quicker because the image layers are cached.
4. If you'll show the deployed part, run `./run.sh --real-aws --yes` now (about 7 minutes) and leave it up. Run `./teardown.sh` after the session.

### Screen layout

One terminal at 18 pt or larger in the demo folder, and an editor beside it with `local/policy.dw`, `local/allow-example.dw` and `patches/profile_allow_github.toml` open. Optionally, a browser tab on the CloudWatch log group `/aws/bedrock-agentcore/runtimes/<runtime-id>-DEFAULT`, stream `otel-rt-logs`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "Agents call tools, and tools reach the network. Box decides each request outside the model, so nothing the agent reads can talk it into more." | | |
| 0:30 | The policy | "Here's the whole policy: two permits for api.github.com. Anything else is denied by default." | show `local/policy.dw` | Two `permit` rules |
| 1:00 | Round 1 | "Same tiny program, asking for GitHub and example.com." | `./run.sh --local` | `github ALLOWED HTTP 200`, `example BLOCKED ... Tunnel connection failed: 403 Forbidden`, then `deny net:connect example.com:443 <default-deny>` |
| 2:00 | Round 2 | "Add one permit and run the same thing again." (Round 2 runs straight after round 1.) | show `local/allow-example.dw` | `example ALLOWED HTTP 200` and `permit net:connect example.com:443 example_connect` |
| 2:45 | Proof | "The script doesn't grade itself. This reads the box's own records." | `./verify.sh --local` | Four `PASS` lines and `PASS All checks passed.` |
| 3:15 | Real agent | "Now a real Strands agent from the AgentCore CLI template, with a fetch_site tool, running in Box under agentcore dev." | `./run.sh --dev` | Step 1: `FETCH FAILED: URLError: <urlopen error Tunnel connection failed: 403 Forbidden>` |
| 4:30 | One line | "The fix is three lines in the Box profile, and nowhere else." | show `patches/profile_allow_github.toml` | Step 2: the agent returns the GitHub zen line, such as `Accessible for all.` |
| 5:30 | Deployed (optional) | "On AgentCore Runtime, build turns that entry into a gateway target, and every decision goes to CloudWatch." | `./run.sh --logs` | `deny net:connect example.com:443 <default-deny> no_match` |
| 6:30 | Close | Use cases below | | |

## Talking points

* The "so what": the agent's network reach is declared in one file you can review, and it's deny by default. The same entry drives local testing (`agentcore dev`) and the deployed gateway (`agentcore build` prints `adding gateway target 'egress-github'`), so what you tested is what ships.
* Every decision is a structured record (`strands.box.policy.verdict`, `action`, `resource`, `rule`, `cause`), so you can alarm on denies or audit exactly what an agent reached.
* Credentials stay outside the box: the agent sees a placeholder, and Box adds the real key (or SigV4 signature, with `secret.ref = "aws://"`) as the request leaves.
* For example:
  * A support agent that may call your ticketing API and nothing else, so a prompt injection in a customer email can't send data to some other host.
  * A coding agent that can reach your package registry and GitHub, but not your internal admin endpoints or the instance metadata service.
  * A research agent you let browse a fixed list of documentation sites, with a log of every site it tried to reach outside that list.
* Things to know: Strands Box is in preview, so plan on it for experiments rather than production for now. Box projects use Runtime platform version V2, so pick a Region that supports it. A few log groups outlive the stack, which `teardown.sh` handles.

## Reset between runs

```bash
./teardown.sh --local      # local run files; the AgentCore project stays
```

`./run.sh --dev` puts the profile back to "GitHub not allowed" at the start of every run, so it's ready to rerun as is. `./run.sh --local` uses a fresh folder each time.

## Teardown (after the event)

```bash
./teardown.sh              # local parts, then the AgentCore stack and the log groups it leaves
./teardown.sh --purge      # also delete the CLI, Box downloads and project in the work dir
./teardown.sh --check      # read-only: list what exists, delete nothing
./teardown.sh --all --yes  # everything above plus --purge, no prompts
```

It ends with `PASS Nothing left from AgentCore-R043Box-default` and `PASS Teardown complete.` Left running, the deployment costs little while idle (Runtime microVM billing stops when sessions end), but ECR storage, the gateway and the logs keep accruing, so always tear it down. The ECR repository's KMS key stays in *Pending deletion* for 30 days, then AWS KMS deletes it.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Docker is not running` | Docker Desktop stopped, or still starting | Start it, wait for `docker info`, retry |
| `unsafe box directory ... is not one private record inode` | A hand-made `docker run` put the box state directory on a bind mount | Use `run.sh` as shipped; it keeps `/state` inside the container |
| `docker create failed`, or containers stuck in `Created` | Docker Desktop is overloaded | Restart Docker Desktop, then retry |
| `sandbox_apply: Operation not permitted` when running `box` on the Mac | Launched from an already sandboxed process | Run it from an ordinary terminal, or use `--local` |
| `agentcore dev did not start` | Image build failed, or Docker is busy | Read `~/.cache/sample-reinvent-recap-2026/r043/agentcore-dev.log`; rerun |
| `Error: --local only applies to project resources` | `agentcore invoke --local` was run outside the project folder | Run it from `~/.cache/sample-reinvent-recap-2026/r043/project/R043Box` |
| Step 2 still says 403 | The profile entry is missing | `python3 patches/apply.py ~/.cache/sample-reinvent-recap-2026/r043/project/R043Box status` |
| `No deny records yet` | Records take a little while to reach CloudWatch | `./run.sh --logs` a minute later |
| Deploy fails on CDK bootstrap or permissions | Missing AgentCore CLI permissions | Apply the documented CLI policy; see README |

## Questions you may get

* **Is this the same as an IAM policy?** No. IAM decides which AWS APIs the agent's role may call. Box decides each request the agent's process makes, to any host, plus shell commands and MCP calls, before it leaves. They work together. [How Box works](https://strandsagents.com/docs/user-guide/box/how-box-works/)
* **Can the agent turn it off?** The policy is enforced outside the model and outside the agent's process, so nothing the agent reads changes it. Read [Limitations](https://strandsagents.com/docs/user-guide/box/limitations/) for what a box doesn't cover.
* **Do I need a VPC?** No. The default `contained` mode needs none. `--containment private-vpc` adds a VPC with no internet path.
* **Which agents can run in Box?** Any process: the AgentCore template uses a Strands agent, and the Box CLI has profiles for Claude Code, Codex, Kiro CLI and others. [strands-agents/box](https://github.com/strands-agents/box)
* **What does it cost?** Box itself is open source. On AgentCore you pay for the Runtime, gateway, memory, image builds, logs and model calls. [AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/)
