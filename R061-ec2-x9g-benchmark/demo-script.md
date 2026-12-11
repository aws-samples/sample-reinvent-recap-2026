# R061 Amazon EC2 X9g and X9gd instances: demo script

**Length:** 5 minutes live (about 20 minutes of pre-run beforehand)   **Audience:** architects, platform teams, in-memory and database workload owners   **Format:** live demo (pre-run) or booth

## The point (say this first)

X9g is the Graviton5 memory-optimized instance: DDR5 at 8800 MT/s and a 5x larger L3 cache than X8g. We run the same memory-bound test on the smallest X9g and the smallest X8g, side by side, and read the Triad number. The numbers hold for this size only (1 vCPU), not for the whole family.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Region us-west-2 or us-east-1, both types offered | `aws ec2 describe-instance-type-offerings --location-type availability-zone --filters Name=instance-type,Values=x9g.medium,x8g.medium --query 'InstanceTypeOfferings[].[InstanceType,Location]' --output text` | At least one AZ listed for each type, with one AZ in common |
| Room for one more VPC (the demo builds its own; no default VPC needed) | `aws ec2 describe-vpcs --query 'length(Vpcs)'` | Fewer than your "VPCs per Region" quota (5 by default) |
| Tools | `uv --version`, `aws --version` | uv installed, AWS CLI v2 |
| No Docker or Emulator | | Not used |

### Setup (do this about 25 minutes before, not on stage)

1. `cd R061-ec2-x9g-benchmark && ./setup.sh`. The last line should be `PASS Setup complete. Next: ./run.sh --dry-run, then ./run.sh`.
2. `./run.sh --keep` (answer `y`). It takes about 10 to 15 minutes, mostly SSM Agent registration and `dnf install gcc`. It ends with the table and `saved .demo-run/results.json`.
3. Keep that output on screen. You now have pre-run results and two instances ready for a live second pass. They shut themselves down 60 minutes after launch, so do this less than an hour before you go on.

### Screen layout

One terminal, large font, scrolled to the table. A second tab is ready for `./run.sh --bench --yes`. A slide with "DDR5 8800 MT/s, 5x L3" next to it.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Ever watched a cache-heavy service slow down as data grew, with the CPU graph flat? The core is waiting on memory." | | |
| 0:30 | The plan | "Two instances, same size, 1 vCPU and 16 GiB each. One Graviton5, one Graviton4. No SSH, no public IP. Everything goes through SSM." | `./run.sh --dry-run` | The 8-step plan and `PASS config valid; dry run created nothing` |
| 1:30 | Live pass | "One Run Command, both instances at once. 2.4 GB of arrays, far past any cache, so we measure DRAM." | `./run.sh --bench --yes` | `Run Command ... sent to i-..., i-...`, then `still cooking` lines |
| 3:00 | The click | "Triad is the row to watch: two reads and a write per element, the shape of most streaming code." | (same run) | The table: X9g and X8g MB/s per kernel and the percent difference |
| 4:00 | Honest scope | "This is one size and one thread. The 25% headline is AWS's measurement on its workloads. Run the size you would buy." | | |
| 4:30 | Cleanup | "And the run cleans up after itself." | (same run) | `PASS Nothing tagged demo=R061 or named r061-* is left` |

## Talking points

* The "so what": same test, same size, two generations, and the X9g number printed next to the X8g number.
* Picture an in-memory cache, a vector index or an EDA job that streams through large arrays.
* Things to plan for: X9g is in N. Virginia and Oregon at launch. Check your vCPU quota for the family. Results at 1 vCPU do not predict a 48xlarge.
* The STREAM-style kernels are written for this demo, so call them "STREAM-style", not official STREAM results.

## Reset between runs

With `--keep`, run `./run.sh --bench --yes --keep` for another pass. Without it, `./run.sh` launches fresh instances (10 to 15 minutes).

## Teardown (after the event)

`./teardown.sh`. It ends with a sweep that prints `none` for live instances, volumes, VPC endpoints, security groups, network interfaces, route tables, subnets, VPCs, key pairs and IAM, then `PASS Nothing tagged demo=R061 ...`. Then `./verify.sh` shows both instances `terminated`. Left running, the instances stop themselves after 60 minutes, but the endpoints cost about USD 0.03 per hour until teardown.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `no AZ in us-west-2 offers both ...` | One type is not offered in a shared AZ | Set `region: us-east-1` in `config.yaml` |
| `did not launch ...: InsufficientInstanceCapacity` | No capacity in that AZ right now | Set `availabilityZone` to another AZ once. If it fails again, stop and show the pre-run results |
| `VcpuLimitExceeded` | Account quota for the family | Request a quota increase in Service Quotas; show pre-run results |
| `waiting ... registered with SSM` for several minutes | SSM Agent backing off until the endpoints are ready | Wait. The limit is 12 minutes |
| Run Command `Failed` at `dnf install` | The S3 gateway endpoint or the repo bucket name | Check the S3 endpoint route on `r061-rt`, that `r061-sg` still allows outbound tcp 443 to the S3 prefix list, and the bucket name in `config.py` |
| `instances missing; run ./run.sh first` on `--bench` | The 60-minute shutdown timer ended them | `./run.sh --keep` again |

## Questions you may get

* Is this official STREAM? No. Same four kernels, written for this demo.
* Why 1 vCPU? Cost and speed for a live demo. Larger sizes have more memory channels per instance and will show different numbers.
* Where can I run X9g? US East (N. Virginia) and US West (Oregon) at launch. [What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/memory-optimized-ec2-x9g-x9gd-instances/)
