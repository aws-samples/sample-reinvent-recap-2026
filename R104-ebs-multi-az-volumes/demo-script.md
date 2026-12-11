# R104 Amazon EBS multi-AZ volumes: demo script

**Length:** 4 minutes live (5 minutes setup beforehand)   **Audience:** architects, platform and SRE teams, database teams   **Format:** live demo or booth

## The point (say this first)

A multi-AZ EBS volume keeps a synchronous copy in a second Availability Zone. One API call swaps which zone is active, on the same volume ID, in about a second.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker running (Emulator mode) | `docker info` | Server section prints |
| AWS signed in (real mode) | `aws sts get-caller-identity` | Your account ID |
| Region supports multi-AZ volumes | `aws ec2 describe-availability-zones --query 'AvailabilityZones[].[ZoneName,ZoneId]' --output text` | Zones `use1-az1` and `use1-az2` listed (us-east-1) |
| AWS CLI v2 with `failover-volumes` | `aws ec2 failover-volumes help \| head -3` | Help text, no "invalid choice" |

### Setup

1. `cd R104-ebs-multi-az-volumes`, `tests/run-tests.sh` ends with `All checks passed.`
2. Rehearse: `./run.sh --emulator` ends with `PASS Same volume ID ... AZs swapped`.
3. Terminal with a large font. Nothing else needed.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Create | "One create call, with the standby zone in the request." | `./run.sh --real-aws` (answer `y`) | `volume vol-... created in ~2000 ms` |
| 0:40 | Read zones | "Active is the volume's zone. Standby is in the multi-AZ configuration." | (same run) | `active use1-az1`, `standby use1-az2` |
| 1:10 | Status | "Replication state and failover readiness show up here. A fresh volume with nothing attached says insufficient-data." | (same run) | `ReplicationDataState` / `FailoverReadiness` |
| 1:40 | Fail over | "Failover is never automatic. You decide." | (same run) | `FailoverVolumes call returned in ~1100 ms` |
| 2:10 | Read again | "Same volume ID, zones swapped." | (same run) | `PASS Same volume ID ..., AZs swapped` |
| 3:00 | Cleanup | "The script deletes the volume." | (same run) | `Deleting vol-...` |

## Talking points

* Same volume ID, no snapshot, no restore. Zero data loss target, because writes are acknowledged only after both zones store them.
* For example: a self-managed database on EC2 that you want to move to another zone for maintenance, a shared build server, or a stateful app you can't easily rebuild.
* Plan for: write latency includes the cross-AZ round trip; you need EC2 capacity in the standby zone; after failover you mount and restart the app on an instance there and redirect traffic; gp3 and io2 only; a few Regions excluded.

## Reset between runs

`./teardown.sh --yes` (real) or `./teardown.sh --emulator --yes`. Emulator: `../_shared/emulator/stop-emulator.sh 9297`.

## Teardown (after the event)

`./teardown.sh --yes`, then `aws ec2 describe-volumes --filters Name=tag:demo,Values=reinvent-2026-recap --query 'Volumes[].VolumeId'` returns `[]`. A 1 GiB volume left running costs cents per month.

`./teardown.sh --check` lists what exists without deleting. `./teardown.sh --all --yes` removes every mode: real volumes tagged `Name=r104-*` and the Emulator.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `InvalidParameterValue` on create | Region without multi-AZ volumes, or same AZ for both | Use us-east-1 and two different zone IDs |
| `IncorrectState` on failover | Source AZ is not the current active AZ (already failed over) | Read the active AZ first; run.sh does |
| `FailoverNotReady` | Standby behind the active replica (instance attached) | Wait for `FailoverReadiness: ready` |
| Status shows `insufficient-data` | No instance attached to a new volume | Expected; failover still worked in testing |
| `aws: invalid choice 'failover-volumes'` | Old CLI | Update AWS CLI v2 |

## Questions you may get

* Does it fail over automatically? No. You call `FailoverVolumes`, or react to an AZ signal (for example ARC zonal autoshift).
* How do I know it finished? `DescribeVolumes` shows the swap; EventBridge sends an `EBS Failover Notification`.
* Can I convert an existing volume? Not in place: snapshot, then create a multi-AZ volume from the snapshot.
* Docs: https://docs.aws.amazon.com/ebs/latest/userguide/ebs-multi-az-volumes.html
