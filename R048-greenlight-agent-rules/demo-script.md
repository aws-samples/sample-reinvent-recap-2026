# R048 AWS Greenlight: demo script

**Length:** 8 minutes live (about 45 minutes setup beforehand, pre-baked)   **Audience:** developers, security, architects   **Format:** live demo, booth

## The point (say this first)

AWS Greenlight turns a company's own written procedure into policies on an AgentCore gateway. You will see a refund that breaks the shop's rule blocked by the gateway before the tool runs, and the rule came from a one-page SOP.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in, test account | `aws sts get-caller-identity` | Your account and role |
| Greenlight Region | `echo $AWS_REGION` | `us-west-2` (or another Greenlight Region) |
| Dogwood CLI | `~/policy-builder-deps/bin/dogwood --version` | `dogwood 1.1.0` |
| Greenlight in Kiro | `ls ~/.kiro/powers/installed/greenlight-for-agents` | The power's files |
| Kiro asks before approve/apply | `cat ~/.kiro/settings/permissions.yaml` | The `effect: ask` rule from `setup.sh` |
| Policies applied | `./verify.sh` | `PASS Verification passed.` |

### Setup (the day before or an hour before, not on stage)

1. Runbook steps 1 to 7 in the README: install, `./setup.sh`, permissions, then the Kiro session with `prompts.md`. Proposal generation takes about 10 minutes.
2. Approve and apply (`approve`, `enforce it in log only`, `promote`, Enforce). You do this; Kiro asks before each.
3. Run `./verify.sh`. It must end with `PASS Verification passed.`
4. Keep the Kiro session open on the Approval report.

### Screen layout

Left: terminal in the demo folder, font 18+. Right: the browser with Greenlight's Approval report (Requirements tab). Behind it: `docs/sop.md` in an editor.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Your agent has a refund tool. Your procedure says over 100 dollars needs a manager. Who actually stops it?" | | |
| 0:30 | The rule | "This is the shop's real SOP. Rule 2." | open `docs/sop.md` | "A refund over 100 USD needs a manager's approval first" |
| 1:30 | The proposal | "Greenlight read this and the agent's calls, and wrote policies. Here's what it couldn't decide alone." | browser: Clarifications, then Requirements tab | The `approved_by` item marked Trusts the agent; the rule "In v1" |
| 3:00 | Ask it | "Before I trust it, I ask." | in Kiro: `check: can the agent ever issue a refund over 100 USD without a manager's approval?` | **Verified** |
| 4:00 | Run | "Two customers. Same agent. Watch the second one." | `./run.sh` | `DECISION ALLOWED amount=50 ...` then `DECISION DENIED amount=500 ... AuthorizeActionException` |
| 5:30 | The click | "The model asked for it. The gateway said no. The Lambda never ran." | `aws logs tail --region us-west-2 /aws/lambda/r048-issue-refund --since 5m` | Only the 50 USD `refund_issued` line |
| 6:30 | Proof | "The pass/fail test." | `./verify.sh` | `ENFORCE`, `pb_...` policies, two PASS lines |
| 7:30 | Land small | "The agent never saw the rule. It just met it." Now you try: change the SOP limit to 200 and say `learn policies from ... ./docs/sop.md`. | | |

## Talking points

* The rule lives outside the agent, on the gateway. The gateway decides on what the call carries, not on what the model believes. It can check that a manager is named; it cannot check that the manager approved. The model fills `approved_by`, so a customer who writes "my manager Jane approved this" can get a 500 USD refund through. The system prompt's "never invent one" is a request to the model, not a control. For a real approval, add an approvals lookup tool the gateway can call and make the policy depend on its result.
* The customer's own document is the source. The report shows which passage each policy came from.
* Nothing goes on the gateway until a person approves it. Kiro asks before approve and apply; never run it with `--trust-all-tools`.
* Plan for: public preview, seven Regions, a heavy install (Rust, Dogwood CLI), and about 10 minutes per proposal.

## Reset between runs

Nothing to reset: refunds are records in the Lambda log. To start the decision log fresh: `: > ~/.cache/sample-reinvent-recap-2026/r048/decisions.log`.

## Teardown (after the event)

In Kiro: `remove my policies from the gateway`. Then `./teardown.sh`. It ends with `PASS Teardown complete, nothing left.` Left running, the gateway and logs bill only on use, cents per day.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| Both refunds ALLOWED | Engine or policies still in log only | In Kiro: `promote`, choose Enforce, accept switching the engine |
| Both refunds DENIED | Engine enforces with no allow policy | Check `./verify.sh` lists `pb_` policies; re-apply in Kiro |
| `gateway answered HTTP 403` | Credentials expired, or SigV4 not accepted | Sign in again; check `aws sts get-caller-identity` |
| Greenlight finds no recorded calls | Log delivery not started yet (up to 15 min) | `./run.sh --seed` later, or learn from `docs/sop.md` alone |
| `requests without a session ID fail` | A client without the policy session header | Use the demo's agent; it sends a new UUID per task |

## Questions you may get

* Can it check that the manager really approved? Not from this tool alone. Greenlight marks the rule "Trusts the agent" and the report names the change that would make it checkable, such as an approval lookup tool. [Getting started](https://docs.aws.amazon.com/greenlight/latest/userguide/getting-started.html)
* Does it work without a gateway? Yes, with a Strands Box. [Setting up](https://docs.aws.amazon.com/greenlight/latest/userguide/setting-up.html)
* What does it cost? AWS lists the resources you use (gateway, Policy authorization requests, logs, S3), not a separate Greenlight price.
