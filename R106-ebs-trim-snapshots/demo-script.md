# R106 Amazon EBS TRIM for all volume types: demo script

**Length:** 5 minutes live (about 12 minutes of pre-staging beforehand)   **Audience:** ops, FinOps, database teams   **Format:** live demo (pre-staged) or workshop

## The point (say this first)

When you delete a file, the disk is not told. EBS used to keep those blocks in every snapshot after that. With TRIM on, the OS tells EBS which blocks are garbage, and the next snapshot leaves them out. Two identical volumes, same 2 GiB written and deleted: one snapshot holds 2 GiB, the other 0.07 GiB.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Region with TRIM (not Middle East UAE or Bahrain, the European Sovereign Cloud or China) and a default VPC | `aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[].VpcId'` | One VPC ID |
| The default VPC is empty (the SSM endpoints' private DNS would cut SSM for anything else in it; `run.sh` refuses otherwise) | `aws ec2 describe-network-interfaces --filters Name=vpc-id,Values=VPC_ID --query 'length(NetworkInterfaces)'` | `0` |
| Nitro instance type | `aws ec2 describe-instance-types --instance-types t4g.micro --query 'InstanceTypes[0].Hypervisor'` | `"nitro"` |
| Tools | `uv --version`, `aws --version` | uv installed, AWS CLI v2 (the demo uses boto3 for TRIM calls; the CLI needs 2.43.0+ only if you type `--trim-on-attach` yourself) |
| No Docker or Emulator | | Not used |

### Setup (do this about 15 minutes before, not on stage)

1. `cd R106-ebs-trim-snapshots && ./setup.sh`. The last line should be `PASS Setup complete. Next: ./run.sh`.
2. `./run.sh --stage` (answer `y`). It takes about 8 to 10 minutes, and SSM Agent registration is most of that. It ends with `snapshot 1 of both volumes completed in ~150 s`.
3. Keep that terminal's output on screen. It holds the TrimState table and the `lsblk --discard` lines you will point at.

### Screen layout

One terminal, large font, scrolled to the step 3 output of `--stage`. A second tab is ready for `./run.sh --finish`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Ever deleted a pile of logs and watched your backup bill stay the same? Let's see why." | | |
| 0:30 | Two volumes | "Same size, same type, gp3. One flag differs: TrimOnAttach." | (scroll up in the staged output) | `r106-notrim ... disabled disabled`, `r106-trim ... enabled enabled` |
| 1:00 | The guest sees it | "TrimState is decided at attach time. The OS reads it as a device capability." | (staged output) | `DISC-MAX 0B` on `nvme1n1`, `2T` on `nvme2n1` |
| 1:30 | Snapshot 1 | "2 GiB of random data on each, then a snapshot. Both are 2 GiB." | (staged output) | `snapshot 1 of both volumes completed` |
| 2:00 | Delete + fstrim | "Now delete the files and run fstrim, the same thing fstrim.timer does weekly on Amazon Linux 2023." | `./run.sh --finish` | `fstrim: /mnt/notrim: the discard operation is not supported`, `/mnt/trim: 8 GiB ... trimmed` |
| 3:00 | Snapshot 2 | "Second snapshot of each. Incremental, so it is quick." | (same run) | `snapshot 2 of both volumes completed in ~45 s` |
| 3:45 | The click | "The EBS direct APIs list every 512 KiB block a snapshot holds. Same workload, same deletes." | (same run) | `r106-notrim ... 2.07 GiB 2.07 GiB`, `r106-trim ... 2.07 GiB 0.07 GiB`, `PASS ... 2.00 GiB of deleted data left out` |
| 4:30 | Existing volumes | "Already have volumes? ModifyVolume, then detach and reattach. The flag changes now, the attachment changes at the next attach." | (same run) | Step 6 text |

## Talking points

* The "so what": the snapshot of the TRIM volume left out the 2 GiB that was deleted. Snapshots after TRIM store less, so snapshot storage costs can go down over time. Existing snapshots do not change.
* Picture a database that compacts pages, or a log volume that rotates every day, with nightly snapshots.
* TRIM uses the volume's provisioned IOPS. Schedule it (fstrim.timer) before your snapshot window. Avoid `mount -o discard` on busy volumes.
* EBS works in 512 KiB blocks. A trim that is not aligned to 512 KiB leaves the partial block in the next snapshot. That is why the TRIM volume still shows 0.07 GiB: file system metadata.
* No extra charge. gp3a and io2a have TRIM on by default. Other types are off by default. Nitro only; not for multi-AZ volumes.

## Reset between runs

`./teardown.sh --yes` (6 to 8 minutes, mostly the security group waiting for endpoint network interfaces), then `./run.sh --stage` again. For a quicker reset that keeps the instance, there is no shortcut in this version: tear down and re-stage.

## Teardown (after the event)

`./teardown.sh` (it shows the account and Region and asks first). It ends with a sweep that prints `none` for instances, volumes, snapshots, VPC endpoints, security groups, network interfaces, key pairs and IAM, then `PASS Nothing tagged demo=R106 ... is left`. Left running, it costs about USD 28 per month plus snapshots.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `waiting for SSM Agent` for several minutes | The agent started before the endpoints were available and is backing off | Wait. It came Online in about 5 minutes in testing. The limit is 10 minutes |
| `demo volumes already exist` | A previous run was not torn down | `./run.sh --finish` to continue, or `./teardown.sh` |
| TRIM volume's snapshot 2 still about 2 GiB | fstrim did not reach EBS, or the snapshot was taken before TRIM | Check the `fstrim` lines. The finish step remounts before fstrim because an immediate fstrim did not work in testing |
| `fstrim ... not supported` on the TRIM volume | TrimState is `disabled` (changed TrimOnAttach without reattaching) | Detach and reattach, then check TrimState |
| `security group ... still in use` | Endpoint network interfaces not yet released | Run `./teardown.sh` again |
| `the default VPC ... has N network interface(s) that are not this demo's` | Something else runs in the default VPC | Use an account or Region with an unused default VPC. Nothing was created |
| `... exists without tag demo=R106` | A same-name role, profile or security group belongs to someone else | Set another `namePrefix` in `config.yaml` |

## Questions you may get

* Does it shrink my existing snapshots? No. Only snapshots taken after the TRIM. [EBS TRIM guide](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-trim.html)
* Does my gp3 bill go down? The volume bill stays at provisioned size. Snapshot storage goes down. Adaptive volumes (gp3a, io2a) also bill less for the volume.
* Windows? Windows Server 2016 and later send TRIM by default. Check with `fsutil behavior query DisableDeleteNotify`.
