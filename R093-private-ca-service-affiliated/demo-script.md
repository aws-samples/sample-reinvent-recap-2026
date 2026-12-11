# R093 AWS Private CA service-affiliated mode: demo script

**Length:** 5 minutes live (5 minutes setup beforehand)   **Audience:** security engineers, platform teams, developers building on AWS IAM for agents   **Format:** booth / live demo / self-serve

## The point (say this first)

A service-affiliated Private CA is a CA in your account that only one AWS service can request certificates from, and only for the resources you associate with it. You will see the CA record carry that affiliation and the association workflow. The Emulator also shows which controls it checks and which it leaves to real AWS, so you can say plainly what is local rehearsal and what needs the service.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker running | `docker info` | Server section prints, no error |
| AWS CLI with the service-affiliated commands | `aws --version` and `aws acm-pca create-certificate-authority-association help` | 2.43 or later; help text prints |
| `openssl` | `openssl version` | Any version |
| AWS sign-in | Not needed for the Emulator mode | Real-AWS mode is not part of this script |

### Setup (10 minutes before)

1. `cd R093-private-ca-service-affiliated` and `cp config.example.yaml config.yaml` (optional).
2. Dry run: `./run.sh`. It ends with `teardown complete` after about 15 seconds. The first run builds the Emulator image, which takes longer.
3. To make the live run faster, start the Emulator once: `../_shared/emulator/start-emulator.sh 9297`. `run.sh` then reuses it and leaves it running.

### Screen layout

One terminal, large font, wide enough for the side-by-side table. A second tab with the user guide page "Service-affiliated certificate authorities" for the questions.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "A service-affiliated CA is secure by construction: the service sets the controls, and the CA records who it is for." | `./run.sh` | Step 1 prints two CA ARNs |
| 0:45 | Compare | "Same CA type, two usage modes. The affiliated one names the service." | (already running) | Table: `UsageMode` GENERAL_PURPOSE vs SERVICE_AFFILIATED; `ServiceAffiliation` `-` vs `IAM_WORKLOAD_IDENTITY` |
| 1:30 | Validation | "The API insists the two fields go together." | | Two refused creates (`ValidationException`, `InvalidArgsException`) |
| 2:15 | Associate | "You attach a resource to the CA. A general-purpose CA refuses, and one resource belongs to one CA." | | `InvalidStateException` for the general-purpose CA, an association listed for the affiliated CA, `ConflictException` for a second CA |
| 3:00 | Issue as caller | "Real AWS only lets the affiliated service issue. Watch the Emulator." | | Both CAs print `ISSUED`; this is the first gap |
| 3:45 | Delete while in use | "Real AWS blocks deletion while the CA is associated, always in the console." | | `ACCEPTED: status is now DELETED...`, the second gap, then the restore |
| 4:15 | Clean up | "Remove the association first, then the CA." | | `Associations left: 0`, status `DELETED` with a restore date |
| 4:40 | Summary | "This is what the Emulator checks and what it leaves to the real service." | | The ENFORCED / ACCEPTED list and `teardown complete` |

## Talking points

* The control lives in the CA, not in a hand-written permission policy. The service sets validity, revocation and key settings, and the CA issues only what that service needs (for example, no code-signing certificates for the IAM for agents affiliation).
* Use cases: giving each AI agent in a fleet its own short-lived X.509 identity from a CA you own; workloads that call other services with mutual TLS using certificates from your own root of trust; a platform team that runs one subordinate CA under an existing corporate root for all of its workloads.
* The Emulator is the right place to rehearse the data model and the association calls. It accepts an unknown affiliation code, an end-entity certificate from the affiliated CA, and deletion while associated, so those three are shown as accepted, and are confirmed on real AWS.
* AWS IAM for agents is in preview. The user guide is the reference for what the affiliation presets.
* Cost on real AWS: $20 per service-affiliated CA per month, pro-rated, about $0.03 per hour.

## Reset between runs

`./run.sh` deletes its own CAs on exit. If a run was interrupted: `./teardown.sh`.

## Teardown (after the event)

* Emulator: `./teardown.sh` (deletes the demo CAs and stops the Emulator on `emulator_port`).
* Check only: `./teardown.sh --check` (read-only). Everything in every mode: `./teardown.sh --all --yes`.
* Real AWS, only if `real-aws.sh` was ever run: `./teardown.sh --real-aws`. A deleted CA stays restorable for `deletion_days` (default 7) and is not billed while deleted. Cost if a service-affiliated CA is left running: $20 per month.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Docker is installed but not running` | Docker Desktop is closed or signed out | Start it and sign in, then re-run |
| `Conflict. The container name "/aws-emulator-<port>" is already in use` | A container from an earlier run is stuck | `docker rm -f aws-emulator-<port>`, or choose another `emulator_port` |
| `argument command: Invalid choice` for `create-certificate-authority-association` | AWS CLI is older than 2.43 | Update the AWS CLI |
| `CAs still not deleted` at the end | Teardown was interrupted | `./teardown.sh` |

## Questions you may get

* **Which services can use it?** At launch, AWS IAM for agents and workloads (`IAM_WORKLOAD_IDENTITY`), in preview. See the "Available service affiliations" table in the user guide.
* **Can I change the mode or the affiliation later?** No. Both are fixed when you create the CA.
* **Does it cost more or less than a general-purpose CA?** $20 per month against $400 per month, pro-rated.
* **Can I still revoke certificates or attach a policy?** Revocation depends on the affiliation; `PutPolicy` and audit reports are not available. See "CA operations" in the user guide.
