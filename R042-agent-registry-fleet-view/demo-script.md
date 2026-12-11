# R042 AWS Agent Registry fleet view: demo script

**Length:** 6 minutes live (5 minutes setup beforehand)   **Audience:** platform teams, security   **Format:** live demo

## The point (say this first)

Every agent in your company can be one record in one registry, with an approval status and a discovery search that only shows what you approved. Taking an agent out of circulation is one status change, and for agents running on AgentCore Runtime it is one quarantine command.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker running (Emulator mode) | `docker info` | Server section prints |
| AWS signed in (real mode) | `aws sts get-caller-identity` | Your account ID |
| CLI has the service | `aws agent-registry-control help` | Lists `quarantine-registered-workload` |
| Region | `us-east-1` | Registry console loads |

### Setup

1. `cd R042-agent-registry-fleet-view && tests/run-tests.sh` ends with `All checks passed.`
2. Rehearse: `./run.sh --emulator` finishes with `PASS Fleet view demo finished on emulator.` (about 25 s).
3. For the console view, run `./run.sh --real-aws --keep` just before and open the AWS Agent Registry console on the registry `r042-fleet-registry`. Remember `./teardown.sh` afterwards.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "One view of every agent." | `./run.sh --real-aws` | Registry created, three agents registered |
| 1:00 | Fleet listing | "Name, type, status, quarantine state in one list." | (step 3 output) | Three `AGENT` records in `DRAFT` |
| 2:00 | Approval | "Nothing is discoverable until someone approves it." | (step 4 output) | `PENDING_APPROVAL -> APPROVED`, then the search lists all three |
| 3:30 | Quarantine | "For auto-detected AgentCore agents this denies invocations and hides the record. Mine are manual records, so real AWS tells me so." | (step 5 output) | `ValidationException ... auto-detection created from an AgentCore Runtime` |
| 4:30 | Take offline | "Deprecating pulls it from discovery immediately." | (step 6 output) | Only billing and support remain discoverable |
| 5:30 | Clean up | "Everything is deleted and verified." | (automatic) | `Verified: list-registries shows no registry named r042-fleet-registry.` |

## Talking points

* Platform teams: one place to see which agents exist and who approved them, for example a support agent built by one team and a billing agent built by another.
* Security: an agent that starts posting documents to an unknown site can be pulled from discovery with one call, and (auto-detected AgentCore agents) quarantined so new invocations are refused.
* To plan for: quarantine enforcement is asynchronous and can take over 5 minutes, so start it before the session. It does not revoke the execution role; remove permissions too. Restrict `UnquarantineRegisteredWorkload` with SCPs.
* Emulator rehearsal is faithful for records, approval and search. Its quarantine only rehearses the API shape.

## Reset between runs

`./teardown.sh --yes` (real) and `./teardown.sh --emulator --yes --stop` (Emulator). `run.sh` without `--keep` already does this.

## Teardown (after the event)

`./teardown.sh --yes`. It lists registries by name `r042-fleet-registry`, deletes the records, deletes the registry and checks it is gone. Nothing here bills while idle. `./teardown.sh --check` only lists what exists; `./teardown.sh --all --yes` removes every mode (real AWS, local state, Emulator) without prompts.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `No AWS credentials` | Not signed in | `aws login` or your SSO sign-in |
| `Could not find command agent-registry-control` | Old CLI | Update AWS CLI v2 |
| Search empty right after approval | Discovery index lags | `run.sh` waits; re-run the search |
| `ListRegistries ... NotImplemented` | Emulator gap | Teardown uses the state file; ignore |
| Teardown says registry still listed | Deletion in progress | Rerun `./teardown.sh --yes` after a minute |

## Questions you may get

* *Can I quarantine any agent?* Only agents auto-detected from AgentCore Runtime; see the quarantine docs: https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/registry-quarantining-records.html
* *Does this need AWS Organizations?* Not with auto-detection `scope=ACCOUNT`; `ORGANIZATION` scope is the cross-account fleet view.
* *What tells security a quarantine happened?* EventBridge event `Registry Record Quarantine Status changed to Quarantined`, plus CloudTrail management events.
