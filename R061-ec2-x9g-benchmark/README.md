# R061 Amazon EC2 X9g vs X8g: memory bandwidth in 5 minutes

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r061-ec2-x9g-benchmark.mp4"><img src="video/r061-ec2-x9g-benchmark-poster.jpg" alt="Play the R061 video: Amazon EC2 X9g vs X8g: memory bandwidth in 5 minutes (69 s, no sound)" width="480"></a></p>

**Video:** [r061-ec2-x9g-benchmark.mp4](video/r061-ec2-x9g-benchmark.mp4), 69 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Amazon EC2 X9g (Graviton5) and X8g (Graviton4) side by side; the audience sees a STREAM-style table of Copy, Scale, Add and Triad MB/s with the percent difference.
> * **Needs:** AWS CLI v2, uv, a signed-in AWS session, and one rehearsal run first (the dedicated-VPC version has not been re-run on AWS yet, see Status below). No Docker, no Emulator.
> * **Run:** `./setup.sh`, `./run.sh --dry-run` (plan only, no AWS calls), then `./run.sh` (live AWS, asks first, about 15 to 20 minutes of waiting, tears down at the end unless `--keep`). Region is `region` in `config.yaml`, else `AWS_REGION`, else us-west-2.
> * **PASS looks like:** the results table, then `./verify.sh` prints `PASS Triad x9g.medium ... MB/s vs x8g.medium ... MB/s (+..%)`.
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it](#run-it-5-minutes-of-commands-about-15-to-20-minutes-of-waiting), [Config](#config), [Cost](#cost), [Teardown](#teardown)

Your in-memory database got slower when the dataset grew past a few hundred megabytes, and the CPU graph never moved. Past the cache, the core spends its time waiting on DRAM. X9g (AWS Graviton5) claims DDR5 at 8800 MT/s and a 5x larger L3 cache than X8g (Graviton4). This demo puts both generations side by side and measures it.

It launches the smallest size of each, `x9g.medium` and `x8g.medium` (both 1 vCPU, 16 GiB), in the same Availability Zone. It sends one SSM Run Command to both, which compiles a STREAM-style C benchmark (`bench/stream.c`) and runs it three times. Then it prints the median Copy, Scale, Add and Triad MB/s with the percent difference, and tears everything down.

Status: **The benchmark was verified on real AWS (us-west-2, 8 December 2026), before the demo moved into its own VPC.** The dedicated-VPC version (own VPC, narrowed security groups, encrypted root volume) passes the offline checks (ruff, mypy --strict, pytest) and has **not been re-run on AWS yet**: run it once and check `./verify.sh` before presenting. The 8 December run's `./verify.sh` passed: Triad x9g.medium 29,178 MB/s vs x8g.medium 23,321 MB/s (+25.1%, median of 3 single-thread runs), and both instances showed `terminated` after teardown. This is one small run of a STREAM-style program written for the demo, not the official STREAM benchmark or an AWS performance claim. The demo targets real AWS only. The Emulator is not used (it cannot show hardware performance).

**Results apply to the chosen size only.** A medium has 1 vCPU, so this is single-thread bandwidth. It does not reproduce the "up to 25% better compute" headline, which AWS measured on its own workloads and sizes.

## Run it (5 minutes of commands, about 15 to 20 minutes of waiting)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R061-ec2-x9g-benchmark
export AWS_PROFILE=YOUR_PROFILE AWS_REGION=YOUR_AWS_REGION   # config.yaml region, if set, wins over AWS_REGION
./setup.sh                 # config.yaml, uv sync, offline checks, sign-in, both types offered. Creates nothing
./run.sh --dry-run         # validate config and print the plan; no AWS calls
./run.sh                   # asks, launches both, benchmarks, prints the table, ALWAYS runs ./teardown.sh
./verify.sh                # re-prints the saved table and shows both instances terminated
```

`./run.sh --keep` leaves the instances running for a second live pass (`./run.sh --bench`). Each instance still shuts itself down after `maxLifetimeMinutes` (60), and a shutdown terminates it.

The table looks like this (layout from the unit test, **not measured numbers**):

```
us-west-2   x9g.medium (1 vCPU, <cpu model>)   vs   x8g.medium (1 vCPU, <cpu model>)
kernel     x9g.medium MB/s   x8g.medium MB/s  difference
Copy                ...               ...       +..%
Triad               ...               ...       +..%
median of 3 runs each; single thread on 1 vCPU
gcc <version> / <version>; AMI ami-... / ami-...
```

## How it works

| Step | Call | What matters |
|---|---|---|
| 0 | `ec2.DescribeInstanceTypeOfferings(LocationType="availability-zone")`, `ec2.DescribeInstanceTypes` | Picks the first AZ offering both types; prints vCPU and memory |
| 1-3 | IAM role + instance profile, a dedicated VPC with one subnet and route table, two security groups, 3 interface endpoints, 1 S3 gateway endpoint | No internet gateway, no NAT, no public IP, no SSH. Your default VPC is not touched. dnf reaches the Amazon Linux repo bucket through the S3 gateway endpoint |
| 4 | `ec2.RunInstances` x2 (`InstanceInitiatedShutdownBehavior="terminate"`, user data `shutdown -h +60`) | AMI from `/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64` |
| 5 | `ssm.DescribeInstanceInformation` until both `PingStatus=Online` | SSM Agent registers through the interface endpoints |
| 6 | one `ssm.SendCommand` (`AWS-RunShellScript`) with both instance IDs, `ssm.GetCommandInvocation` per instance | Runs in parallel. `bench/stream.sh`: `dnf install gcc`, `gcc -O3`, 3 runs of 10 passes over 3 x 100 M doubles (2.4 GB) |
| 7 | `src/r061/compare.py` | Median per kernel, percent difference of X9g over X8g |
| 8 | `teardown.sh` | Called by the `run.sh` EXIT trap on success, error or Ctrl-C, unless `--keep` |

`bench/stream.c` implements the four STREAM kernels from scratch. It is not the official STREAM program, so the numbers are for this side-by-side comparison, not for publishing as STREAM results. The arrays (2.4 GB) are far larger than either L3 cache, so the test measures DRAM bandwidth rather than cache. Both instances compile the same source with the same flags (`-O3`, no `-mcpu`).

## Infrastructure (created by `run.sh`, deleted by `teardown.sh`)

Everything is tagged `demo=R061` and named with the prefix `r061-`. Reuse, teardown and the sweep match both the tag and the exact names for the configured `namePrefix`, so another prefix's run (or anything else tagged `demo=R061`) is not touched.

| Resource | Why |
|---|---|
| IAM role `r061-ssm-role` + instance profile `r061-ssm-profile` | `AmazonSSMManagedInstanceCore` only. Reused or deleted only when it carries the tag `demo=R061` |
| VPC `r061-vpc` (10.61.0.0/24), subnet `r061-subnet` (10.61.0.0/26, one AZ), route table `r061-rt` | A VPC of its own: no internet gateway, no NAT, no peering. Its default security group is emptied. It counts against your "VPCs per Region" quota (5 by default) |
| Security group `r061-sg` (instances) | **No inbound rule.** Outbound tcp 443 only, to the endpoint group and to the S3 managed prefix list. The allow-all outbound rule every new group starts with is revoked. The run refuses to launch into a group that has any inbound rule |
| Security group `r061-endpoints-sg` (endpoints) | Inbound tcp 443 from `r061-sg` only. No outbound rule |
| Interface VPC endpoints `ssm`, `ssmmessages`, `ec2messages` (private DNS, one subnet) | SSM without a public IP. Private DNS applies to `r061-vpc` only. They keep the default endpoint policy: only the demo's two instances reach them (tcp 443 from `r061-sg` only), and the instance role allows `AmazonSSMManagedInstanceCore` only |
| S3 gateway endpoint on `r061-rt` | Policy allows only `s3:GetObject` on `arn:aws:s3:::al2023-repos-<region>-de612dc2/*`, so `dnf install gcc` works and nothing else in S3 is reachable from this VPC |
| `x9g.medium` + `x8g.medium`, Amazon Linux 2023 arm64, IMDSv2 required, no key pair | The experiment. Encrypted gp3 root volume (account default EBS key), deleted on termination |

## What this changes in your account

Nothing that exists already. The demo builds its own VPC, so the default VPC, its route tables, its S3 routing and its DNS resolution for Systems Manager are not modified. Other instances keep working as before. The endpoint policy has `"Principal": "*"` because dnf fetches packages without signing requests. It grants read of one AWS-owned bucket from inside `r061-vpc` only, and it is not a policy on any resource of yours.

Security groups do not filter DNS (Route 53 Resolver), NTP (Amazon Time Sync) or instance metadata. Those are link-local AWS services, so the outbound rule above does not cover them.

## Config

`config.yaml` (copy of `config.example.yaml`; every key optional): `profile`, `region` (us-west-2; us-east-1 is the other launch Region), `availabilityZone` (auto), `newType` (x9g.medium), `oldType` (x8g.medium), `namePrefix` (r061), `streamElements` (100000000), `maxLifetimeMinutes` (60). Order: `AWS_PROFILE` or the default credential chain for sign-in, then `config.yaml`, then the defaults. Region: `region` in `config.yaml` if set, else `AWS_REGION`, else us-west-2.

## Cost

On-demand Linux in us-west-2, from the public EC2 pricing data behind the [EC2 On-Demand pricing page](https://aws.amazon.com/ec2/pricing/on-demand/) (read 8 December 2026): `x9g.medium` USD 0.12212 per hour, `x8g.medium` USD 0.0977 per hour. Interface endpoints USD 0.01 per hour each (R106, AWS Price List API, read 8 December 2026). The S3 gateway endpoint is free.

* Running: about USD 0.25 per hour, billed per second. One 30-minute run is about USD 0.13, plus under one cent of gp3 root volume.
* Left running with `--keep`: the instances stop themselves after 60 minutes. The endpoints do not: about USD 0.03 per hour (USD 22 per month) until `./teardown.sh`.

## Least-privilege permissions

For the person running it:

* `ec2:DescribeInstanceTypeOfferings`, `ec2:DescribeInstanceTypes`, `ec2:DescribeImages`, `ec2:DescribeVpcs`, `ec2:DescribeSubnets`, `ec2:DescribeRouteTables`, `ec2:DescribeManagedPrefixLists`
* `ec2:CreateVpc`, `ec2:ModifyVpcAttribute`, `ec2:DeleteVpc`, `ec2:CreateSubnet`, `ec2:DeleteSubnet`, `ec2:CreateRouteTable`, `ec2:AssociateRouteTable`, `ec2:DisassociateRouteTable`, `ec2:DeleteRouteTable`
* `ec2:RunInstances`, `ec2:DescribeInstances`, `ec2:TerminateInstances`, `ec2:CreateTags`, `ec2:DescribeVolumes`, `ec2:DeleteVolume`, `ec2:DescribeNetworkInterfaces`, `ec2:DescribeKeyPairs`
* `ec2:CreateSecurityGroup`, `ec2:AuthorizeSecurityGroupIngress`, `ec2:AuthorizeSecurityGroupEgress`, `ec2:RevokeSecurityGroupIngress`, `ec2:RevokeSecurityGroupEgress`, `ec2:DescribeSecurityGroups`, `ec2:DescribeSecurityGroupRules`, `ec2:DeleteSecurityGroup`
* `ec2:CreateVpcEndpoint`, `ec2:DescribeVpcEndpoints`, `ec2:DeleteVpcEndpoints`. The gateway endpoint adds a route to the demo's route table; whether EC2 checks an extra route-table action for that is UNVERIFIED
* `ssm:GetParameter` (the public AMI parameter), `ssm:SendCommand`, `ssm:GetCommandInvocation`, `ssm:DescribeInstanceInformation`
* `iam:CreateRole`, `iam:GetRole`, `iam:AttachRolePolicy`, `iam:DetachRolePolicy`, `iam:DeleteRole`, `iam:TagRole`, `iam:CreateInstanceProfile`, `iam:GetInstanceProfile`, `iam:AddRoleToInstanceProfile`, `iam:RemoveRoleFromInstanceProfile`, `iam:DeleteInstanceProfile`, `iam:TagInstanceProfile`, and `iam:PassRole` on `arn:aws:iam::<ACCOUNT_ID>:role/r061-ssm-role` only

The list was not tested as a standalone policy (UNVERIFIED as a minimal set).

## Teardown

`./run.sh` always ends with `./teardown.sh` unless you pass `--keep`. It terminates both instances and waits for `terminated`, waits for the root volumes to be deleted, deletes the four endpoints and waits until they are gone (a few minutes), empties and deletes both security groups, then deletes the route table, the subnet and the VPC. Last it deletes the role and the instance profile, and only if each carries the tag `demo=R061`. It finishes with a sweep that prints `none` for live instances, volumes, VPC endpoints, security groups, network interfaces, route tables, subnets, VPCs, key pairs and IAM, and exits 1 if anything is left. Run it again if it stops part way.

`./teardown.sh --check` only reports what exists and deletes nothing. `./teardown.sh --all --yes` is the same as the plain run, without prompts.

The shutdown timer runs inside the guest OS, so it does not fire if the OS hangs, and a killed terminal skips the `run.sh` teardown. After any failed or interrupted run, run `./teardown.sh` and confirm with `./verify.sh` that both instances show `terminated`. The endpoints bill until they are deleted. For a backstop that does not depend on the guest OS or the script, set an AWS Budgets alert on the account before the first run.

## Verified facts (sources fetched 8 December 2026)

* X9g/X9gd: Graviton5, DDR5 8800 MT/s, 5x larger L3 than X8g, 1 to 192 vCPUs plus `metal-48xl`, N. Virginia and Oregon: [What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/memory-optimized-ec2-x9g-x9gd-instances/).
* Smallest sizes: `x9g.medium` 1 vCPU / 16 GiB ([X9g page](https://aws.amazon.com/ec2/instance-types/x9g/)), `x8g.medium` 1 vCPU / 16 GiB ([X8g page](https://aws.amazon.com/ec2/instance-types/x8g/)).
* Every boto3 call, parameter and enum value above type-checks against `boto3-stubs` 1.44.20 under `mypy --strict` (boto3 1.44.20 is the newest on PyPI, read 8 December 2026), including the `describe_instance_type_offerings` paginator, `InstanceInitiatedShutdownBehavior`, the `network-interface` tag resource type and `create_vpc_endpoint(RouteTableIds, PolicyDocument)`.
* AL2023 without internet: S3 gateway endpoint with `s3:GetObject` on `al2023-repos-<region>-de612dc2/*`: [re:Post knowledge center](https://repost.aws/knowledge-center/ec2-al1-al2-update-yum-without-internet).
* SSM endpoints for instances without internet access: [Systems Manager VPC endpoints](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html).

## UNVERIFIED

* Other Regions. The live run worked in us-west-2, where both sizes are offered in 3 AZs and the `de612dc2` repo bucket suffix let `dnf install gcc` succeed. Other Regions are checked at run time.
* The CPU model string. `lscpu` printed no model name on either instance, so the results header shows `unknown`.
* The IAM list above as a minimal standalone policy.
* The dedicated-VPC build on real AWS: SSM registration and `dnf install gcc` through the endpoints in `r061-vpc`, with outbound tcp 443 only (to the endpoint group and the S3 prefix list), have not been run since the change from the default VPC.

## Files

| File | Purpose |
|---|---|
| `setup.sh` | Prerequisites, `config.yaml`, `uv sync`, offline checks, offering check. Creates nothing |
| `run.sh` | Default full run, `--dry-run`, `--keep`, `--bench`, `--yes` |
| `verify.sh` | Saved table + instance states, read-only |
| `teardown.sh` | Delete by tag, then sweep. `--check` reports only, `--all --yes` for scripts |
| `lib.sh` | Config reading, shared helpers |
| `bench/stream.c`, `bench/stream.sh` | The benchmark and its on-instance runner |
| `src/r061/` | `aws.py` (all boto3 calls), `compare.py` (parse, median, table), `config.py`, `cli.py` |
| `tests/test_logic.py` | pytest with stubbed clients: parsing, medians, table, AZ choice, capacity error, config, security group rules (no inbound, egress tcp 443 only), launch parameters (encrypted root, IMDSv2), teardown order and ownership checks, rejected inputs |
| `demo-script.md` | Presenter guide |

Offline checks: `uv run ruff check src tests && uv run mypy && uv run pytest -q`.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
