# R045 Claude Managed Agents for Amazon Bedrock: demo script

**Length:** 7 minutes live (15 minutes setup beforehand)   **Audience:** application developers   **Format:** live demo / booth

## The point (say this first)

Claude Managed Agents for Amazon Bedrock runs the agent loop for you, and the agent's code runs in a container in your own account under your own IAM roles. You will see a multi-step task finish, and then see in CloudTrail that it ran as your roles.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker running (setup only) | `docker info` | Server section prints, no error |
| AWS signed in with a ROLE session | `aws sts get-caller-identity --query Arn --output text` | `...:assumed-role/...` (not a user, not root) |
| Preview Region | `grep '^region' config.yaml` (no file means us-east-1; the scripts ignore the profile's Region) | one of the 14 preview Regions, e.g. `us-east-1` |
| Claude model access | `aws bedrock list-inference-profiles --region us-east-1 --query "inferenceProfileSummaries[?contains(inferenceProfileId,'haiku-5-5')].inferenceProfileId"` | `us.anthropic.claude-haiku-5-5` |
| Access to the preview API | `./run.sh` (or one signed `GET /anthropic/v1/agents`) | HTTP 200 with `{"data":[]}` |
| Tools | `aws --version`, `python3 --version` | AWS CLI v2, Python 3.9+ |

### Setup (do this 15 minutes before, not on stage)

1. `cd R045-claude-managed-agents && ./setup.sh`. It ends with `PASS Runtime ready: arn:aws:bedrock-agentcore:...:runtime/cma_tool_runner-...`.
2. Dry run: `./run.sh && ./verify.sh`. It ends with `PASS summary.md matches the top 3 products...`.
3. Wait 5 minutes so CloudTrail has the dry run's events, then `./verify.sh --cloudtrail` to confirm they show (the live run's events arrive a few minutes after the demo).

### Screen layout

Terminal at large font on the left, the Bedrock console (Agent solutions, Claude Managed Agents) in a tab on the right, `out/top3.png` ready to open.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Frame | "An agent that runs for minutes, with the tools in my account." | `./run.sh --dry-run \| head -40` | The agent definition: model, system prompt, `agent_toolset_20260401`, the role its sessions run as |
| 1:00 | Run | "One command: create the agent, a session, send the task." | `./run.sh` | `agent agent_...`, `session sesn_...`, then the timeline |
| 1:30 | Narrate | "Plan, bash, result. It checks its own data before it draws anything." | (same output) | `TOOL bash:` / `RESULT` / `PLAN` lines over about 40 seconds, ending `STATUS idle (end_turn)` |
| 3:00 | Outputs | "Files went straight back to my bucket." | `ls out/ && open out/top3.png` | `summary.md`, `top3.png` (Aurora Laptop, Nimbus Phone, Orbit Watch) |
| 3:45 | Check | "I recomputed the answer without the agent." | `./verify.sh` | `OK summary matches` |
| 4:30 | Audit | "Who did this? My roles." | `./verify.sh --cloudtrail` | `CreateAnthropicSession` by your role session, `AssumeRole` of `ClaudeManagedAgentsSessionRole` by `bedrock.amazonaws.com`, `CreateAnthropicSessionConnection` by `CmaToolRunnerRuntimeRole` |
| 6:00 | Console | "Same thing in the console." | Bedrock console, Agent solutions | The agent created by the script |

## Talking points

* The service runs the loop and keeps the conversation; the commands run in your account, so files and credentials stay under your IAM roles and network.
* For example: a nightly job that reads the day's exports in S3 and writes a report back, an agent that investigates a failing build in a repo it can see, or an on-call helper that reads two hours of logs and drafts a postmortem.
* Things to plan for: it is a public preview, so API and IAM action names can change; the model runs real `bash` as the tool runner role, so give that role only what the task needs; agents are archived rather than deleted.
* No extra charge for the service in preview; you pay for model tokens and the resources it uses.

## Reset between runs

`rm -rf out`. Each run creates its own agent and session and deletes the session at the end. To clear leftover agents and sessions: `python3 src/cleanup.py --region us-east-1 --prefix r045-cma`.

## Teardown (after the event)

`./teardown.sh --yes` deletes sessions, archives the agents, empties and deletes the bucket, empties the ECR repository and deletes the stack (runtime, roles, repository). Left deployed, costs are cents per day (ECR and log storage). `./teardown.sh --check` lists what exists without deleting; `./teardown.sh --all --yes` removes everything with no prompts.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| HTTP 403 on every call | Signed in as an IAM user or root | Use an SSO or assumed-role session |
| `docker buildx is missing` | Docker plugin not found | Use Docker Desktop, or put its `cli-plugins` folder on the Docker config path |
| `session.error` event mentioning `s3_mount_error` | Runtime not on platform version V2, or bucket policy | Re-run `./setup.sh` (template creates V2) |
| `model_request_failed_error` | Model not available in the Region or role lacks it | Set `model_id` to a profile your Region offers (`us.`, `eu.`, `global.`) |
| 400 naming the role | Session role missing the `ManagedAgentsExecutionRole=enabled` tag | Re-run `./setup.sh` |
| `./verify.sh --cloudtrail` prints nothing | CloudTrail delivery lag | Wait 5 to 15 minutes and rerun |
| Agent's summary fails the check | Model varied its wording or numbers | Run again; the checker looks for names in order and totals within 0.5 percent |

## Questions you may get

* **Does my data leave my account?** The conversation, tool calls and tool results (including contents of files a tool reads) go to the service. Other files stay in the container or S3.
* **Can I run the tools on my own machine?** Yes, self-hosted tool runner; see the user guide.
* **Can it call my APIs?** Yes, through AgentCore Gateway MCP servers.
* **Is the emulator supported?** No, there is no Emulator model of this service; use `--dry-run` to rehearse the request shapes.
