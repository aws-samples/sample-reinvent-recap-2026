# R064 Aurora PostgreSQL database branching: demo script

**Length:** 7 minutes live (15 minutes setup beforehand)   **Audience:** app developers, AI coding agent builders, platform and DBA teams   **Format:** live demo / workshop

## The point (say this first)

Aurora PostgreSQL can now give you a branch of your database: a writable copy-on-write copy with its own serverless compute and endpoint, ready in under two minutes. You'll see a migration wreck the branch while the parent keeps every row and column.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker running and signed in (Emulator rehearsal only) | `docker info` | Server section prints, no error |
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| A branching preview Region | `aws rds describe-branches --region us-east-2` | `{"Branches": [...]}` (no error) |
| Default VPC in that Region | `aws ec2 describe-vpcs --filters Name=isDefault,Values=true --region us-east-2 --query 'Vpcs[0].VpcId'` | A `vpc-...` ID |
| Tools | `aws --version`, `python3 --version`, `pip3 --version` | AWS CLI v2 with `create-branch` (`aws rds create-branch help`), Python 3.9+ |

### Setup (do this 15 minutes before, not on stage)

1. `cp config.example.yaml config.yaml` and set `region` if you are not using `us-east-2`.
2. `./setup.sh`. It ends with `PASS Parent ready: 200000 orders in r064-brn-parent` (about 12 minutes the first time).
3. Optional dry run: `./run.sh --real-aws`, then `./teardown.sh --branches` (about 2 minutes) so the names are free again.
4. Within 5 minutes of going on stage, run `./run.sh --real-aws` up to step 1 once, or expect the first query to take about 15 s while the paused parent resumes.

### Screen layout

One terminal at 18 pt or larger, full screen. Optionally the RDS console on the cluster's **Branches** tab in a browser tab.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "Here's a 'production' Aurora PostgreSQL 17 cluster with 200,000 orders. I want to test a risky migration against real data." | `./run.sh --real-aws` | `[1] Parent ... rows: 200000`, the six columns including `legacy_code`, the status mix |
| 0:45 | Branch | "One API call: create-branch. No dump, no restore, no data copied up front." | (running) | `pr-123 creating 7200`, then `available after ~100s` and a table with the branch endpoint and expiry |
| 2:30 | Break it | "Now the migration from my pull request. It drops a column and rewrites every row. Oops." | (running) | `branch columns: id, customer_id, status, amount, created_at` and `branch status: cancelled=200000` |
| 3:00 | Parent | "And the parent?" | (running) | Same 200,000 rows, `legacy_code` still there, the same status mix, `PASS Parent unchanged` |
| 3:30 | Nest | "I can branch my branch, to try a fix on top of the broken state. It expires with its source." | (running) | `pr-123-fix creating ~7000`, its columns without `legacy_code`, a table of the branches |
| 5:30 | Clean up | "When the PR closes, delete the branch, or the TTL does it for you." | `./teardown.sh --branches` | `Deleting branch ...` lines, then `PASS No branches left on r064-brn-parent` (expected output; teardown was not run during the build) |

## Talking points

* A branch is copy-on-write: it shares the parent's pages and stores only what changes, so it's quick to create and you pay for the compute it uses and the data it changes.
* Each branch has its own serverless compute that scales to zero, its own endpoint, and the parent's users, security groups and masking policies.
* For example:
  * A CI pipeline creates a branch when a pull request opens, runs the Flyway or Liquibase migration and the integration tests against it, and deletes it when the PR closes.
  * A coding agent gets its own branch per task, so it can try schema changes and check the data without touching anyone else's work.
  * A support engineer reproduces a customer's bug on a branch of last night's data, with dynamic data masking hiding personal fields.
* Things to plan for: it's in preview (not for production) in Ohio, Frankfurt and Mumbai, for Aurora PostgreSQL 17+. In this preview a parent can't have the RDS Data API on or use KMS-key encryption (`aws/rds` or a customer key), and a branch of a branch takes its source's expiry.

## Reset between runs

```bash
./teardown.sh --branches     # deletes the child, then the branch; about 1-2 minutes
```

Or change `branch_name` in `config.yaml` to run again straight away.

## Teardown (after the event)

```bash
./teardown.sh                # branches, Lambda, role, writer, cluster (no final snapshot), subnet group
./teardown.sh --check        # read-only: list every r064-* set, whatever its name prefix
./teardown.sh --all --yes    # remove them all; a stopped cluster is started first (Aurora cannot delete a stopped one)
```

It ends by listing anything left with the prefix (expect empty lines) and `PASS Teardown finished`. If you skip it, the paused parent costs only its storage (cents per month) and branches delete themselves at their TTL, but a stopped cluster restarts by itself after 7 days.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `InvalidBranchSource ... has the RDS Data API enabled` | Parent created with the Data API | `aws rds disable-http-endpoint --resource-arn <cluster-arn>`, wait for `available`, retry |
| `InvalidBranchSource ... encrypted with a customer managed key or the AWS managed key aws/rds` | The preview still rejects an encrypted parent (`setup.sh` encrypts by default) | Set `storage_encrypted: false` in `config.yaml`, then `./teardown.sh` and `./setup.sh` (synthetic data only) |
| `TtlSeconds can't be used with SourceBranchName` | TTL passed for a child branch | Omit `--ttl-seconds` for a branch of a branch |
| `Branch pr-123 already exists` | Last run's branches still there | `./teardown.sh --branches` or a new `branch_name` |
| First query takes 15-20 s | Parent or branch resuming from 0 ACU | Expected; warm it up before you go on stage |
| `runner error: ... timeout` | Lambda can't reach the endpoint | Check the runner's security group `r064-brn-sql-sg` allows 5432 to `r064-brn-db-sg` and 443 to the endpoint group, and that the endpoint `r064-brn-secrets-vpce` is `available` (`setup.sh` sets all of it) |
| `aws: error: argument operation: Invalid choice ... create-branch` | Old AWS CLI | Update AWS CLI v2 |
| Emulator: `501 NotImplemented` on branch calls | Not implemented in the Emulator yet | Expected; use `--real-aws` for branching |

## Questions you may get

* **How is this different from an Aurora clone?** Both are copy-on-write. A branch also brings its own serverless compute and endpoint, a required TTL and branch-of-branch, built for short-lived dev and test copies. See [Choosing between clones, Blue/Green and branches](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-branching-choosing.html).
* **Can I merge a branch back?** No. You test the migration on the branch, then apply it to production with your usual tooling.
* **Does the parent need to be Serverless?** No, the parent can be provisioned or serverless; every branch runs on Aurora Serverless.
* **Who can create branches?** Anyone with `rds:CreateBranch`; the docs' `branch-owner` tag policy limits each identity to its own branches ([IAM page](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-branching-iam.html)).
