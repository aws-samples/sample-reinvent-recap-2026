# R106 Amazon EBS TRIM: deleted data stays out of the next snapshot

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r106-ebs-trim.mp4"><img src="video/r106-ebs-trim-poster.jpg" alt="Play the R106 video: Amazon EBS TRIM: deleted data stays out of the next snapshot (63 s, no sound)" width="480"></a></p>

**Video:** [r106-ebs-trim.mp4](video/r106-ebs-trim.mp4), 63 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Amazon EBS TRIM: two gp3 volumes that differ only in `TrimOnAttach`; after a delete and `fstrim`, the next snapshot of the TRIM volume leaves the deleted 2 GiB out, counted block by block with the EBS direct APIs.
> * **Needs:** uv, the AWS CLI v2, a signed-in AWS session, and a Region whose default VPC is unused. Live AWS only (no Emulator mode); `./run.sh` builds an instance, VPC endpoints and volumes, so allow about 15 minutes of waiting.
> * **Run:** `./setup.sh` (creates nothing), then `./run.sh` (same as `./run.sh --real-aws`; asks first). For a live session, pre-stage with `./run.sh --stage` and run `./run.sh --finish` on stage. The Region comes from `region` in `config.yaml` (default us-west-2, with `availabilityZone` us-west-2a); there is no `--region` flag and an exported `AWS_REGION` is not used.
> * **PASS looks like:** `PASS TrimState enabled on r106-trim only; its snapshot 2 has 136 blocks vs 4232 (2.00 GiB of deleted data left out)`.
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing. Resources left running cost about USD 28 per month.
> * **More:** [Run it](#run-it-5-minutes-of-commands-about-15-minutes-of-waiting), [Cost](#cost), [Least-privilege permissions](#least-privilege-permissions), [Teardown](#teardown)

You delete 2 GiB of files, take a snapshot, and the snapshot still holds 2 GiB. The block device never heard about the delete. The file system only marked those blocks free in its own metadata. TRIM is how the operating system tells the storage "these blocks are garbage now". Amazon EBS now accepts TRIM on every volume type, and snapshots taken after a TRIM leave those blocks out.

This demo builds two identical 8 GiB gp3 volumes. The only difference is `TrimOnAttach` (`disabled` on one, `enabled` on the other). Both go on one `t4g.micro` instance. It writes 2 GiB of random data to each volume and takes snapshot 1. Then it deletes the files, runs `fstrim` and takes snapshot 2. Finally it counts the blocks in every snapshot with the EBS direct APIs.

Status: **Verified in AWS** (us-west-2, 8 December 2026). The demo targets real AWS only. The Emulator is not used.

Hardening changes came after that run: encrypted volumes, a narrowed security group egress rule, a refusal to run in a default VPC that has other network interfaces, tag-and-prefix scoped teardown with a confirmation, tag checks before reusing a same-name role, profile or security group, an Amazon-owner check on the AMI, and a finish script that stops on any failure except the expected no-TRIM `fstrim`. Offline tests cover them. Run the demo once in a sandbox account to confirm the output above before you rely on it.

## Run it (5 minutes of commands, about 15 minutes of waiting)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R106-ebs-trim-snapshots
export AWS_PROFILE=YOUR_PROFILE   # or set profile in config.yaml
./setup.sh                 # config.yaml, uv sync, offline checks, sign-in and Nitro check. Creates nothing
# The Region is region in config.yaml (default us-west-2); an exported AWS_REGION is not used.
# To change it, edit region and availabilityZone in config.yaml after ./setup.sh writes it.
./run.sh                   # same as ./run.sh --real-aws: asks, then stage + finish
./verify.sh                # re-reads TrimState and the block table; exit 0 = pass
./teardown.sh --check      # read-only: lists what exists (one line per resource), deletes nothing
./teardown.sh              # asks, then deletes what is tagged demo=R106 and named r106-*, then sweeps; exit 0 = nothing left
```

For a live session, run `./run.sh --stage` before you go on (instance, volumes, data, snapshot 1). Then run `./run.sh --finish` on stage (delete, fstrim, snapshot 2, table), which takes about 2 minutes.

Real output (us-west-2, 8 December 2026, trimmed, IDs shortened):

```
==> 3. AttachVolume both to i-..., then DescribeVolumes for TrimState
   name          volume                  type  TrimOnAttach  TrimState
   r106-notrim   vol-026c...             gp3   disabled      disabled
   r106-trim     vol-06f1...             gp3   enabled       enabled
==> 3. Format, mount and write 2 GiB of random data to each (SSM)
   | nvme1n1       vol026c...                0B       0B /mnt/notrim
   | nvme2n1       vol06f1...              512B       2T /mnt/trim
==> 3. Snapshot 1 of each volume
   snapshot 1 of both volumes completed in 152 s
==> 4. Delete the files, run fstrim on both mounts (SSM)
   | fstrim: /mnt/notrim: the discard operation is not supported
   | /mnt/trim: 8 GiB (8589934592 bytes) trimmed
==> 4. Snapshot 2 of each volume
   snapshot 2 of both volumes completed in 46 s
==> 5. EBS direct APIs: ListSnapshotBlocks on every snapshot (512 KiB blocks)
   | volume        TrimOnAttach  TrimState      snapshot 1    snapshot 2
   | r106-notrim   disabled      disabled         2.07 GiB      2.07 GiB
   | r106-trim     enabled       enabled          2.07 GiB      0.07 GiB
PASS TrimState enabled on r106-trim only; its snapshot 2 has 136 blocks vs 4232 (2.00 GiB of deleted data left out)
```

The `lsblk --discard` line shows the attach-time effect. The guest sees `DISC-MAX 0B` (no TRIM) on the disabled volume and `2T` on the enabled one. That is why `fstrim` fails on one volume and works on the other.

## How it works

| Step | Call | What matters |
|---|---|---|
| 2 | `ec2.CreateVolume(VolumeType="gp3", TrimOnAttach="enabled" \| "disabled")` | gp2, gp3, io1, io2, st1 and sc1 default to `disabled`. The new adaptive volume types gp3a and io2a default to `enabled` |
| 3 | `ec2.AttachVolume`, then `ec2.DescribeVolumes` | `Attachments[].TrimState` is read-only. It is fixed when the volume attaches and does not exist while the volume is detached |
| 3, 4 | `ssm.SendCommand` (`AWS-RunShellScript`), `ssm.GetCommandInvocation` | `mkfs.xfs -K`, `dd` from `/dev/urandom`, `rm`, remount, `fstrim -v` |
| 3, 4 | `ec2.CreateSnapshot` + the `snapshot_completed` waiter | Snapshot 2 is incremental, but the EBS direct APIs list every block it holds |
| 5 | `ebs.ListSnapshotBlocks(SnapshotId, MaxResults=10000, NextToken)` | One entry per 512 KiB block. No paginator in botocore, so the code loops on `NextToken` |
| 6 | printed: `ec2.ModifyVolume(TrimOnAttach="enabled")`, then detach and reattach | `TrimOnAttach` changes right away. `TrimState` changes only at the next attach |

Things the docs say that shape the demo:

* EBS processes TRIM in **512 KiB blocks**. A TRIM that does not cover a whole 512 KiB block leaves the partly trimmed block counted as changed, and it goes into the next snapshot.
* **TRIM commands use the volume's provisioned IOPS and throughput**, like writes. Continuous TRIM (`mount -o discard`) can compete with your application during heavy deletes. AWS recommends periodic TRIM: `fstrim.timer` is enabled by default on Amazon Linux 2023.
* Nitro instances only (not `trn2`, `trn2u`, `p6e-gb300`). Not available for multi-AZ volumes, Local Zones, Wavelength, Outposts, Middle East (UAE), Middle East (Bahrain), the AWS European Sovereign Cloud and the China Regions.
* TRIM has no extra charge. On gp3 it lowers snapshot storage. The volume bill is still provisioned size.

### What happened on the first try

The first real run called `fstrim` right after `rm` and `sync`. `fstrim` printed `8 GiB trimmed`, yet snapshot 2 of the TRIM volume still had 4,231 blocks. Snapshot 1 had 4,232. `ListChangedBlocks` between the two showed one block removed. A second `fstrim` about 4 minutes later, then a new snapshot, gave 136 blocks. The finish step now unmounts and remounts each file system before `fstrim`, and the full run above passed on the first attempt. The likely cause is that XFS skips extents freed so recently that its log has not committed them yet. That cause is UNVERIFIED. The behaviour is what was observed.

## Infrastructure (created by `run.sh`, deleted by `teardown.sh`)

Everything is tagged `demo=R106` and named with the prefix `r106-`.

| Resource | Why |
|---|---|
| IAM role `r106-ssm-role` + instance profile `r106-ssm-profile` | `AmazonSSMManagedInstanceCore` only, so SSM Agent can take Run Command |
| Security group `r106-sg` | Inbound and outbound: tcp 443 **within the group only** (instance to endpoints). No SSH, no 0.0.0.0/0 in either direction. The default allow-all egress rule is replaced. Security groups do not filter DNS or instance metadata, which are link-local AWS services |
| Interface VPC endpoints `com.amazonaws.<region>.ssm`, `ssmmessages`, `ec2messages` (private DNS, one subnet) | The instance has **no public IP** and there is no NAT gateway |
| `t4g.micro`, Amazon Linux 2023 arm64 (latest AMI from the public SSM parameter), IMDSv2 required, encrypted root volume | Smallest Nitro type the plan names. No key pair. The run refuses an AMI whose owner alias is not `amazon`, and prints the AMI name and the kernel (`uname -r`): the parameter follows the latest default kernel, so both change over time |
| Two 8 GiB gp3 volumes (encrypted with the AWS managed key `aws/ebs`), four snapshots (encrypted because their volumes are) | The experiment |

It uses the default VPC and its default subnet in `availabilityZone`. **The default VPC must be empty.** The SSM endpoints use private DNS, which applies to the whole VPC: while they exist, any other instance, Lambda function or container in that VPC that calls Systems Manager is sent to the endpoints and refused by `r106-sg`. So `run.sh` lists the network interfaces in the VPC and stops, before it creates anything, if any of them is not in `r106-sg`. Use an account or Region where the default VPC is unused. If a resource with the same name as the role, instance profile or security group already exists without the tag `demo=R106`, the run stops instead of changing it. No S3 gateway endpoint is created, so the instance cannot reach the package repositories or update SSM Agent. The demo needs neither. Deployment is boto3 calls only (no CloudFormation or CDK stack), because the AWS CLI 2.33.6 installed at build time does not know `TrimOnAttach`. The CLI added TRIM support in 2.43.0 ([CHANGELOG](https://github.com/aws/aws-cli/blob/v2/CHANGELOG.rst), fetched 8 December 2026).

## Config

`config.yaml` (copy of `config.example.yaml`; every key optional): `profile`, `region` (us-west-2), `availabilityZone` (us-west-2a), `volumeSizeGiB` (8), `dataGiB` (2), `instanceType` (t4g.micro), `namePrefix` (r106), `snapshotWaitMinutes` (30). Order: `AWS_PROFILE` or the default credential chain for sign-in, then `config.yaml`, then the defaults.

## Cost

Measured run: about 45 minutes of resources across two runs. Estimate for one 45-minute run in us-west-2 is about USD 0.05 to 0.10:

* `t4g.micro` USD 0.0084 per hour, each interface endpoint USD 0.01 per hour (AWS Price List API, us-west-2, read 8 December 2026). Together about USD 0.04 per hour.
* Three 8 GiB gp3 volumes (two data, one root), per second: well under one cent.
* Snapshots: about 4.3 GiB stored for under an hour: under one cent.
* EBS direct APIs: `ListSnapshotBlocks` is billed per request, USD 0.0006 per thousand in the [pricing page](https://aws.amazon.com/ebs/pricing/) example. The demo makes about 8 requests.

If left running: about USD 28 per month (endpoints about USD 22, instance about USD 6, volumes about USD 2), plus snapshot storage. Nothing expires on its own, and `run.sh` reminds you on exit. Run `./teardown.sh`.

## Least-privilege permissions

For the person running it (no `iam:*` wildcard needed):

* `ec2:CreateVolume`, `ec2:DescribeVolumes`, `ec2:AttachVolume`, `ec2:DeleteVolume`, `ec2:CreateSnapshot`, `ec2:DescribeSnapshots`, `ec2:DeleteSnapshot`, `ec2:CreateTags`
* `ec2:RunInstances`, `ec2:DescribeInstances`, `ec2:TerminateInstances`, `ec2:DescribeInstanceTypes`, `ec2:DescribeVpcs`, `ec2:DescribeSubnets`, `ec2:DescribeNetworkInterfaces`, `ec2:DescribeKeyPairs`, `ec2:DescribeImages`
* `ec2:CreateSecurityGroup`, `ec2:AuthorizeSecurityGroupIngress`, `ec2:AuthorizeSecurityGroupEgress`, `ec2:RevokeSecurityGroupEgress`, `ec2:DescribeSecurityGroups`, `ec2:DeleteSecurityGroup`, `ec2:CreateVpcEndpoint`, `ec2:DescribeVpcEndpoints`, `ec2:DeleteVpcEndpoints`
* `ebs:ListSnapshotBlocks` (resource: `arn:aws:ec2:<region>::snapshot/*`)
* `kms:GenerateDataKeyWithoutPlaintext`, `kms:Decrypt`, `kms:DescribeKey` and `kms:CreateGrant` on the `aws/ebs` key, for encrypted volumes and snapshots (the key policy of `aws/ebs` admits principals in the account; your own IAM policy must allow these calls). Put `kms:CreateGrant` in its own statement with the condition `"Bool": {"kms:GrantIsForAWSResource": "true"}`, so grants can only be made through EBS ([EBS encryption requirements](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-encryption-requirements.html))
* `ssm:GetParameter` (the public AMI parameter), `ssm:SendCommand`, `ssm:GetCommandInvocation`, `ssm:DescribeInstanceInformation`
* `iam:CreateRole`, `iam:GetRole`, `iam:AttachRolePolicy`, `iam:DetachRolePolicy`, `iam:DeleteRole`, `iam:TagRole`, `iam:CreateInstanceProfile`, `iam:GetInstanceProfile`, `iam:AddRoleToInstanceProfile`, `iam:RemoveRoleFromInstanceProfile`, `iam:DeleteInstanceProfile`, `iam:TagInstanceProfile`, `iam:ListAttachedRolePolicies`, `iam:ListRolePolicies`, `iam:DeleteRolePolicy` (teardown removes every policy from the tagged role before deleting it), and `iam:PassRole` on `arn:aws:iam::<ACCOUNT_ID>:role/r106-ssm-role` only, with the condition `"StringEquals": {"iam:PassedToService": "ec2.amazonaws.com"}`
* `ModifyVolume` and `DetachVolume` are needed only if you follow the printed step 6 yourself.

These were run as an admin role. The list was not tested as a standalone policy (UNVERIFIED as a minimal set).

## Teardown

`./teardown.sh --check` only reads: it prints a `found:` line for each resource teardown would remove, prints nothing for a resource type that is absent, and makes no write or delete call. Teardown deletes only resources that carry the tag `demo=R106` **and** a `Name` starting with `namePrefix-` (`r106-*` by default), so a run with another prefix, or anything else that copied the tag, is left alone. `./teardown.sh` prints the account and Region, lists how many resources it found and asks `Delete them? [y/N]`; `--yes` or `--all` skips the question (`--all --yes` runs with no prompts, for scripted cleanup). It terminates the instance and deletes the snapshots, the data volumes, the endpoints and the security group (after the endpoint network interfaces release it, 2 to 6 minutes). Then it removes the instance profile and the role, after detaching every managed policy and deleting every inline policy on the role. A role or profile with that name but without the tag `demo=R106` is kept and the sweep reports it. It finishes with a sweep that prints `none` for each resource type: live instances, volumes, snapshots, VPC endpoints, security groups, network interfaces, key pairs and IAM. It exits 1 if anything is left. Run it again if it stops part way. Right after teardown, the Resource Groups Tagging API (`aws resourcegroupstaggingapi get-resources --tag-filters Key=demo,Values=R106`) still listed the deleted snapshots, volumes and endpoints. `describe-*` on each ID returned `NotFound`. Trust the per-type `describe` calls.

## Verified facts (sources fetched 8 December 2026)

* `TrimOnAttach` on `CreateVolume` / `ModifyVolume` / `Volume`, `TrimState` on `VolumeAttachment` and `EbsInstanceBlockDevice`, values `enabled` / `disabled`: botocore 1.44.20 EC2 model (boto3 1.44.20 is the newest on PyPI) and the [EBS TRIM guide](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-trim.html).
* `ListSnapshotBlocks` / `ListChangedBlocks` request and response shapes, `MaxResults` 100 to 10000: botocore 1.44.20 EBS model, [API reference](https://docs.aws.amazon.com/ebs/latest/APIReference/API_ListSnapshotBlocks.html).
* Snapshots after TRIM exclude the trimmed blocks: [How EBS snapshots work, TRIM and snapshot size](https://docs.aws.amazon.com/ebs/latest/userguide/how_snapshots_work.html), [What's New](https://aws.amazon.com/about-aws/whats-new/2026/11/ebs-trim-command-all-volume-types/).
* SSM endpoints for instances without internet access: [Systems Manager VPC endpoints](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html).

## UNVERIFIED

* Why the first `fstrim` right after the delete did not reach EBS (see "What happened on the first try"). The remount fixed it in testing.
* CloudFormation and CDK support for `TrimOnAttach`: not checked, not used. The What's New post says TRIM settings in the launch-instance and create-image APIs are coming later.
* The IAM list above as a minimal standalone policy.
* The `VolumeConsumedBytes` CloudWatch metric returned no datapoints for the gp3 TRIM volume during the run. It may apply only to adaptive volumes. Not investigated.

## Files

| File | Purpose |
|---|---|
| `setup.sh` | Prerequisites, `config.yaml`, `uv sync`, offline checks. Creates nothing |
| `run.sh` | `--real-aws` (default), `--stage`, `--finish`, `--yes` |
| `verify.sh` | The pass/fail check, read-only |
| `teardown.sh` | `--check` lists what exists; the default asks, then deletes by tag and prefix and sweeps; `--all` / `--yes` skip the question |
| `lib.sh` | Config reading, shared helpers |
| `src/r106/` | `aws.py` (all boto3 calls), `blocks.py` (table, decision), `scripts.py` (SSM shell), `config.py`, `cli.py` |
| `tests/test_logic.py` | pytest with stubbed clients: paging, decision, scripts, config, ownership checks |
| `tests/test_teardown.py` | `teardown.sh` with a stub `aws` and `uv`: `--check` is read-only, the question, the tag and prefix filters |
| `demo-script.md` | Presenter guide |

Offline checks: `uv run ruff check src tests && uv run mypy && uv run pytest -q`.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
