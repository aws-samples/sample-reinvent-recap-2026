# R104 Amazon EBS multi-AZ volumes: fail over with one API call

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r104-ebs-multi-az-volumes.mp4"><img src="video/r104-ebs-multi-az-volumes-poster.jpg" alt="Play the R104 video: Amazon EBS multi-AZ volumes: fail over with one API call (64 s, no sound)" width="480"></a></p>

**Video:** [r104-ebs-multi-az-volumes.mp4](video/r104-ebs-multi-az-volumes.mp4), 64 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Amazon EBS multi-AZ volumes: one `FailoverVolumes` call swaps the active and standby Availability Zones of a 1 GiB gp3 volume, same volume ID, with each step timed.
> * **Needs:** the AWS CLI v2 and Python 3; Docker running and signed in for the Emulator; a signed-in AWS session in a Region with multi-AZ volumes for live AWS.
> * **Run:** `./run.sh --emulator` runs the calls on a local Emulator with no account. Live AWS: `./run.sh --real-aws` (asks first, deletes the volume at the end; Region defaults to us-east-1 with AZ IDs `use1-az1` and `use1-az2`; for another Region pass `--region` and set `active_az_id` and `standby_az_id` in `config.yaml`). `./run.sh` with no mode prints the usage and exits.
> * **PASS looks like:** `PASS Same volume ID vol-..., AZs swapped: use1-az1/use1-az2 -> use1-az2/use1-az1`.
> * **Teardown:** `./teardown.sh` removes what this demo created in AWS (`./teardown.sh --emulator` for the Emulator, `./teardown.sh --all --yes` for both); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it](#run-it), [Cost](#cost), [Least-privilege permissions](#least-privilege-permissions), [Things to know](#things-to-know)

A multi-AZ volume is an EBS volume (gp3 or io2) that synchronously replicates every write to a standby replica in a second Availability Zone of the same Region, so the recovery point objective is zero. One volume ID, an active AZ and a standby AZ. Failover is never automatic: you call `FailoverVolumes`, EBS promotes the standby, and the two AZs swap. Failover is designed to finish in under 10 seconds 99% of the time.

This demo creates a 1 GiB multi-AZ gp3 volume, reads its active and standby AZ, reads its replication status, calls `FailoverVolumes`, reads the AZs again (they have swapped, same volume ID), and times each step. It needs no EC2 instance.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| AWS Emulator | `./run.sh --emulator` | Docker (signed in) | The same calls on a local Emulator. No account, $0 |
| Real AWS | `./run.sh --real-aws` | AWS sign-in, a Region with multi-AZ volumes | The real swap and real timings. About $0.00 for a few minutes (see Cost) |

## Run it

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R104-ebs-multi-az-volumes
./run.sh --emulator           # rehearse, no account
./run.sh --real-aws           # asks before creating anything, deletes the volume at the end
./teardown.sh                 # removes any leftover volume tagged Name=r104-maz
./teardown.sh --check         # read-only: list what exists (volumes, Emulator)
./teardown.sh --all --yes     # remove everything: real volumes (Name=r104-*) and the Emulator
```

Emulator output (7 December 2026, Emulator v1.0.1111, trimmed):

```
==> 1. CreateVolume with a multi-AZ configuration (active use1-az1, standby use1-az2)
   volume vol-00000000000000084 created in 648 ms
==> 2. DescribeVolumes: which AZ is active, which is standby
   active  use1-az1 (us-east-1a)
   standby use1-az2 (us-east-1b)
==> 3. DescribeVolumeStatus: replication and failover readiness
{ "ReplicationDataState": "in-sync", "FailoverReadiness": "ready" }
==> 4. FailoverVolumes (this performs a real failover)
   FailoverVolumes call returned in 604 ms
==> 5. DescribeVolumes again: the AZs should have swapped
   active  use1-az2 (us-east-1b)
   standby use1-az1 (us-east-1a)
PASS Same volume ID vol-00000000000000084, AZs swapped: use1-az1/use1-az2 -> use1-az2/use1-az1
```

What the same calls did on real AWS (us-east-1, 7 December 2026, run by hand step by step with the AWS CLI 2.43.3; the exact `./run.sh --real-aws` wrapper was not run, see Things to know):

| Step | Result |
|---|---|
| `create-volume` (1 GiB gp3, `use1-az1` active, `use1-az2` standby) | returned in 2.1 s, state `creating`, `available` within 5 s |
| `describe-volume-status` with no instance attached | `ReplicationDataState` and `FailoverReadiness` both `insufficient-data`, unchanged for over 2 minutes |
| `failover-volumes --dry-run` | `DryRunOperation` (authorised only, no failover) |
| `failover-volumes` (no instance attached) | call took 1.0 to 1.1 s; the next `describe-volumes` already showed the swap (about 2 s after the call started) |
| second `failover-volumes` the other way | same: 1.1 s call, swap visible at 2.0 s |
| `failover-volumes` naming the wrong source AZ | `IncorrectState: ... does not have use1-az1 configured as the active availability zone` |

## How it works

| Call | Parameters that matter |
|---|---|
| `CreateVolume` | `--multi-availability-zone-configuration '{"ConfigurationType":"multi-az-1","StandbyAvailabilityZones":[{"AvailabilityZoneId":"use1-az2"}]}'` plus the active AZ (`--availability-zone-id`). Exactly one standby, by name or ID, not both. Multi-AZ can only be set at creation (or in a `RunInstances` block device mapping) |
| `DescribeVolumes` | `AvailabilityZone` / `AvailabilityZoneId` is the active AZ. `MultiAvailabilityZoneConfiguration.StandbyAvailabilityZones[0]` is the standby |
| `DescribeVolumeStatus` | `MultiAvailabilityZoneStatusDetails`: `ReplicationDataState` (`in-sync`, `catching-up`, `out-of-sync`, `insufficient-data`), `FailoverReadiness` (`ready`, `not-ready`, `insufficient-data`), `CatchupProgress`, `CatchupTotalBytes` |
| `FailoverVolumes` | `--volume-id` plus `--source-active-availability-zone-id` (or the name), or `--instance-id` to fail over all of an instance's multi-AZ volumes atomically. `--dry-run` checks permissions only, not readiness |

Encryption: `run.sh` passes `--encrypted`, so the volume is encrypted at rest with the account's default EBS KMS key whether or not the account turns on EBS encryption by default. `run.sh` has no option for your own KMS key. To use one, add `--kms-key-id <key ARN>` next to `--encrypted` in the `create-volume` call; the operator then needs `kms:CreateGrant`, `kms:Decrypt`, `kms:DescribeKey`, `kms:GenerateDataKeyWithoutPlaintext` and `kms:ReEncrypt*` on that key, with `kms:CreateGrant` limited by the condition `kms:GrantIsForAWSResource = true` ([EBS encryption requirements](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-encryption-requirements.html)). The `--encrypted` call was checked offline only (`tests/run-tests.sh`); confirm once on real AWS that multi-AZ accepts it.

Tags: `demo=reinvent-2026-recap` and `Name=r104-maz`.

## Cost

Multi-AZ gp3 is priced per provisioned GB-month, IOPS and throughput, and the price includes cross-AZ replication. The EBS pricing page's example uses $0.16 per GB-month (twice the single-AZ gp3 rate of $0.08 in its example Region), $0.010 per IOPS-month above 3,000 and $0.080 per MB/s-month above 125. Billing is per second with a 60-second minimum. A 1 GiB volume for 10 minutes is well under one cent. Check the pricing page for your Region.

## Least-privilege permissions

`ec2:CreateVolume`, `ec2:CreateTags`, `ec2:DescribeVolumes`, `ec2:DescribeVolumeStatus`, `ec2:FailoverVolumes`, `ec2:DeleteVolume`. Add `ec2:DescribeAvailabilityZones` to look up zone IDs. The Emulator does not evaluate IAM.

Multi-AZ rules ([Control access with IAM](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-multi-az-volumes.html)): `CreateVolume` must be allowed in both the active and the standby AZ, and `FailoverVolumes` needs permission on the volume (and on instances in both AZs when you fail over by instance). If you scope a policy with `ec2:AvailabilityZone`, list both AZs. The condition key `ec2:MultiAzConfigurationType` limits creation to multi-AZ volumes. Example statement (replace the Region and use your account):

```json
{
  "Effect": "Allow",
  "Action": "ec2:CreateVolume",
  "Resource": "arn:aws:ec2:us-east-1:123456789012:volume/*",
  "Condition": {
    "StringEquals": {
      "ec2:MultiAzConfigurationType": "multi-az-1",
      "aws:RequestTag/demo": "reinvent-2026-recap"
    }
  }
}
```

`ec2:CreateTags` on the same resource is needed for the tags passed at creation.

## Things to know

* Real-AWS data demo not included. Proving that a file written in one AZ reads back from an instance in the other AZ needs two instances and a mount, which this folder does not do. The control plane (create, status, failover, swap) is complete.
* Without an attached instance a new volume reports `insufficient-data` for replication and readiness (the docs say this is expected for new or recently attached volumes). `FailoverVolumes` still worked. With an instance attached, expect the values to move to `in-sync` and `ready`, and `FailoverNotReady` if you fail over too early. That path was not tested.
* Volume types: gp3 and io2, boot and data volumes, Nitro instances (not `p6e-gb300`). No Multi-Attach, Fast Snapshot Restore, copy volume, Spot or Auto Scaling groups. You can't convert in place: snapshot, then create a multi-AZ volume from it.
* Regions: not available in US West (N. California), Middle East (Bahrain), Middle East (UAE), GovCloud or China. Elsewhere, check that both AZs exist in your account.
* Standby catch-up after a problem takes up to about 6 hours for the first TiB. Changing the standby AZ with `ModifyVolume` is billed per GB replicated.
* After a failover the standby attachment is the one in the new active AZ: mount and restart your application there, and redirect traffic (for example DNS).
* The Emulator accepted a multi-AZ gp2 volume, which AWS documents as unsupported. It also reports `in-sync` / `ready` immediately.
* The millisecond timings include a Python 3 start-up per timestamp (`now_ms` in `lib.sh`, because macOS `date` has no `%N`), so each interval reads tens of milliseconds above the API time.
* `lib.sh` rejects a `name_prefix` outside `[A-Za-z0-9._-]` (1 to 40 characters), AZ IDs that are not lowercase letters, digits and dashes, a `volume_type` other than gp3 or io2, and a `volume_size_gib` outside 1 to 100.
* The Emulator sends no telemetry here: scripts set `EMULATOR_TELEMETRY=off`.

## Emulator fit

Partial to good for the control plane. Probed on v1.0.1111: `CreateVolume` with a multi-AZ configuration (names and AZ IDs), `DescribeVolumes` (`MultiAvailabilityZoneConfiguration`), `DescribeVolumeStatus` (`MultiAvailabilityZoneStatusDetails`), `FailoverVolumes` (swap, `IncorrectState`-style error for a wrong source AZ) and `ModifyVolume` all returned 200 with realistic shapes. No 501s. Data replication, readiness transitions and instance attachment are not modelled.

## Files

| File | Purpose |
|---|---|
| `run.sh` | The demo: `--emulator` or `--real-aws` |
| `lib.sh` | Config, helpers, request shape |
| `teardown.sh` | Deletes volumes tagged `demo=reinvent-2026-recap` and `Name=<name_prefix>`; idempotent; `--emulator` for the Emulator |
| `config.example.yaml` | Every key optional |
| `demo-script.md` | Presenter guide |
| `tests/run-tests.sh` | Offline checks (ends with `All checks passed.`) |

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
