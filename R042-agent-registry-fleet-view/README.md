# R042 AWS Agent Registry: fleet view

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r042-agent-registry-fleet-view.mp4"><img src="video/r042-agent-registry-fleet-view-poster.jpg" alt="Play the R042 video: AWS Agent Registry: fleet view (66 s, no sound)" width="480"></a></p>

**Video:** [r042-agent-registry-fleet-view.mp4](video/r042-agent-registry-fleet-view.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Agent Registry as a fleet view: three agents registered, approved and found through discovery search, then one taken offline so it drops out of search.
> * **Needs:** AWS CLI v2 recent enough to have the `agent-registry-control` commands, python3, Docker running for the Emulator; a signed-in AWS session for live AWS.
> * **Get it:** `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git`, then `cd sample-reinvent-recap-2026/R042-agent-registry-fleet-view`. Every command below runs from that folder.
> * **Run:** `./run.sh --emulator` runs everything on AWS Emulator, no account, about 25 seconds. Live AWS: `./run.sh --real-aws` (asks first, about 2 minutes; Region defaults to us-east-1, override with `--region`). With no flag, `./run.sh` prints usage and exits.
> * **PASS looks like:** `rogue-agent -> DEPRECATED`, then only `r042-fleet-billing-agent` and `r042-fleet-support-agent` under `Discoverable by builders now:`, then `PASS Fleet view demo finished on emulator.`
> * **Teardown:** `./run.sh` deletes what it created at the end unless you pass `--keep`. `./teardown.sh` removes what this demo created (add `--emulator` for the Emulator); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Modes](#modes), [Run it in 5 minutes](#run-it-in-5-minutes), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

AWS Agent Registry is a managed catalog of the agents, MCP servers and skills in your organization. Each one is a registry record with an approval status (draft, pending, approved, deprecated), and builders find approved records through a discovery search. With auto-detection on, the registry fills itself from your AgentCore Runtimes, and you can quarantine a misbehaving agent from its record (new invocations are denied and the record disappears from discovery).

This demo builds the fleet view from the API: register three agents, list them, take them through approval, search what builders can discover, then take one offline. It runs on **AWS Emulator** with no account, and on **real AWS** with the same calls and no Organizations setup.

## Modes

| Mode | Command | What runs | Verified |
|---|---|---|---|
| Emulator (default for rehearsal) | `./run.sh --emulator` | Whole flow incl. quarantine call on AWS Emulator, ~25 s | Yes |
| Real AWS | `./run.sh --real-aws` | Same flow in your account: registry, 3 records, approval, search, DEPRECATED, then deletes everything (~2 min) | Yes (account-level setup free) |
| Real AWS quarantine of a running agent | not scripted | Needs an AgentCore Runtime agent auto-detected into the registry | **No**, see "Things to know" |

## Run it in 5 minutes

```bash
cp config.example.yaml config.yaml        # optional
./run.sh --emulator                       # Docker running; no AWS account
./run.sh --real-aws                       # signed-in AWS CLI v2 (recent enough to have agent-registry-control)
./run.sh --real-aws --keep                # leave it up to show the console; then ./teardown.sh
./teardown.sh --check                   # read-only: lists what exists, deletes nothing
./teardown.sh --all --yes               # real AWS registry, local state and the Emulator, no prompts
```

Steps in order: create registry, register 3 `AGENT` records (A2A agent cards), fleet listing (`list-registry-records`), submit and approve each (`submit-registry-record-for-approval`, `update-registry-record-status`), discovery search (`search-discoverable-registry-records`), quarantine attempt, take `rogue-agent` offline with status `DEPRECATED`, list and search again.

## Real output

Emulator (trimmed; real run on AWS Emulator 1.0.1111):

```
==> 3. Fleet view: every record in the registry (ListRegistryRecords)
    NAME                           TYPE    STATUS            QUARANTINE
    r042-fleet-billing-agent       AGENT   DRAFT             -
    r042-fleet-rogue-agent         AGENT   DRAFT             -
    r042-fleet-support-agent       AGENT   DRAFT             -
==> 4. Approval workflow: submit each record, then approve it
    billing-agent: PENDING_APPROVAL -> APPROVED
  Search for 'invoices':
    top hit: r042-fleet-billing-agent
==> 5. Quarantine the misbehaving agent
    quarantineStatus=QUARANTINING (asynchronous; real AWS enforcement can take over 5 minutes)
    r042-fleet-rogue-agent         AGENT   APPROVED          QUARANTINED
==> 6. Take the rogue agent offline: status DEPRECATED removes it from discovery
    rogue-agent -> DEPRECATED
  Discoverable by builders now:
    r042-fleet-billing-agent
    r042-fleet-support-agent
```

Real AWS (account 123456789012, us-east-1; whole run plus teardown about 2 minutes). The same fleet and approval output appears, then the quarantine response and the final state:

```
==> 5. Quarantine the misbehaving agent
    aws: [ERROR]: An error occurred (ValidationException) when calling the QuarantineRegisteredWorkload operation: Only an agent record that auto-detection created from an AgentCore Runtime can be quarantined or unquarantined.
==> 6. Take the rogue agent offline: status DEPRECATED removes it from discovery
    r042-fleet-rogue-agent         AGENT   DEPRECATED        -
  Discoverable by builders now:
    r042-fleet-billing-agent
    r042-fleet-support-agent
```

On real AWS the discovery search lags approval by a few seconds to a minute, so `run.sh` polls until the search shows the expected count.

## Emulator fit

Probed against Emulator 1.0.1111. Published fidelity: `agent-registry` 18/18, `agent-registry-control` 27/30 (the three misses are CloudFormation-deployed registry resources).

| Operation | Emulator |
|---|---|
| CreateRegistry, GetRegistry, DeleteRegistry | OK |
| ListRegistries | **501** (scaffolded, not implemented); `teardown.sh` uses its state file |
| CreateRegistryRecord, GetRegistryRecord, ListRegistryRecords (+filters), DeleteRegistryRecord | OK |
| SubmitRegistryRecordForApproval, UpdateRegistryRecordStatus (APPROVED, DEPRECATED) | OK, with workflow transitions enforced |
| SearchDiscoverableRegistryRecords, ListDiscoverableRegistryRecords | OK; approved only, deprecated records drop out |
| Quarantine / UnquarantineRegisteredWorkload | Accepted, reaches QUARANTINED in about 5 s, but the Emulator **does not hide the record from discovery** and accepts a manually created record (real AWS rejects it). Treat it as an API-shape rehearsal only. |

## Cost and permissions

Real AWS run: no billable resources were created beyond registry API calls (pricing page for Agent Registry not confirmed, expected negligible); the run takes about 2 minutes and deletes everything. No auto-detection, no service-linked role, no AgentCore Runtime, no Organizations.

Least-privilege `agent-registry` actions used: `CreateRegistry`, `GetRegistry`, `ListRegistries`, `DeleteRegistry`, `CreateRegistryRecord`, `GetRegistryRecord`, `ListRegistryRecords`, `DeleteRegistryRecord`, `SubmitRegistryRecordForApproval`, `UpdateRegistryRecordStatus`, `QuarantineRegisteredWorkload` (step 5), `UnquarantineRegisteredWorkload` (teardown, no-op on normal records), `SearchDiscoverableRegistryRecords`, `TagResource`, plus the action behind `ListTagsForResource`, which teardown uses to check the demo tag (its IAM action name is not on the [IAM permissions page](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/registry-iam-permissions.html), so it is UNVERIFIED). Scope the registry actions to `arn:aws:agent-registry:REGION:123456789012:registry/*`. Per the same page, `CreateRegistry` also needs:

* `iam:CreateServiceLinkedRole` with the condition `"StringEquals": {"iam:AWSServiceName": "agent-registry.amazonaws.com"}`.
* `bedrock-agentcore:CreateWorkloadIdentity`, `GetWorkloadIdentity` and `DeleteWorkloadIdentity` on `arn:aws:bedrock-agentcore:*:*:workload-identity-directory/*`.

`AgentRegistryFullAccess` covers all of them. Treat the list as UNVERIFIED: this was run with an administrator role, so test it with a non-admin role before you rely on it.

## Things to know

* **Quarantine is for auto-detected AgentCore Runtime agents.** The docs say the registry needs auto-detection on and the record must have been created by auto-detection from an AgentCore Runtime. Real AWS returned the `ValidationException` above for a manual record. This demo therefore uses `DEPRECATED` to take an agent out of discovery on real AWS. The runtime flow (invoke, quarantine, invocations denied, unquarantine) is documented but not run here: it needs the service-linked role and a deployed AgentCore Runtime agent, so it is left for a session with that set up.
* Quarantine is asynchronous; enforcement can take over 5 minutes. It does not revoke the agent's execution role or undo calls it already made. Restrict `agent-registry:UnquarantineRegisteredWorkload` with SCPs. When a record reaches `QUARANTINED`, EventBridge gets `Registry Record Quarantine Status changed to Quarantined`.
* Auto-detection `scope=ACCOUNT` needs no Organization; `ORGANIZATION` scope gives the cross-account fleet view.
* The registry's default discovery authorizer is AWS IAM, so the search calls here are SigV4-signed.

## Files

| File | Purpose |
|---|---|
| `run.sh` | The demo (`--emulator`, `--real-aws`, `--keep`) |
| `teardown.sh` | Deletes records and registry, verifies on real AWS; `--emulator`, `--stop`, `--check` (read-only), `--all --yes` |
| `lib.sh`, `descriptors.py` | Helpers; builds the A2A agent card descriptor |
| `config.example.yaml` | Optional settings |
| `tests/run-tests.sh` | Offline checks |
| `demo-script.md` | Presenter guide |

Resources are named `r042-fleet-*` and tagged `demo=reinvent-2026-recap`. State (registry ID) is kept in `${XDG_STATE_HOME:-~/.local/state}/r042-demo-state` (mode 700, with a marker file), outside the repo. Teardown deletes that folder only when it holds the marker. `--real-aws` asks before it creates anything; `--yes` skips the question.

## Tests

```bash
tests/run-tests.sh      # ends with "All checks passed."
```

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
