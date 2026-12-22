# R064 Aurora PostgreSQL: database branching (preview)

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r064-aurora-pg-branching.mp4"><img src="video/r064-aurora-pg-branching-poster.jpg" alt="Play the R064 video: Aurora PostgreSQL: database branching (preview) (67 s, no sound)" width="480"></a></p>

**Video:** [r064-aurora-pg-branching.mp4](video/r064-aurora-pg-branching.mp4), 67 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Aurora PostgreSQL database branching (preview); the audience sees a copy-on-write branch take a destructive migration while the parent's rows and schema stay unchanged, then a branch of the branch.
> * **Needs:** AWS CLI v2. Emulator: Docker running. Live AWS: a signed-in AWS session in a branching preview Region (us-east-2, eu-central-1 or ap-south-1), and Python 3.11 or later with pip3 for `setup.sh` (check with `python3 --version`).
> * **Run:** `./run.sh --emulator` rehearses the parent cluster locally (the branch calls answer `501 NotImplemented`). Live AWS: `./setup.sh` (about 12 minutes) then `./run.sh --real-aws` (about 6 minutes). Region defaults to us-east-2 (`region` in `config.yaml`); override with `--region`.
> * **PASS looks like:** Emulator: `PASS Rehearsal done: cluster lifecycle runs on the Emulator; branching needs real AWS (preview Regions).` Live AWS: `PASS Parent unchanged: same row count and schema`, then `PASS Demo done.`
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing. `./teardown.sh --branches` resets between runs; `./teardown.sh --emulator` stops the Emulator.
> * **More:** [Run it](#run-it), [Things to know](#things-to-know), [Cost](#cost), [AWS Emulator fit](#aws-emulator-fit-partial)

A database branch is an isolated, writable, copy-on-write copy of an Aurora PostgreSQL cluster's data with its own serverless compute and its own endpoint. You create one with `aws rds create-branch`, test whatever you like against production-derived data, and delete it (or let its required time to live delete it for you). It's in public preview for Aurora PostgreSQL 17 and higher in US East (Ohio), Europe (Frankfurt) and Asia Pacific (Mumbai), so it's for development and testing, not production.

This demo seeds a parent cluster with 200,000 orders, branches it as `pr-123`, runs a deliberately destructive migration on the branch (drop a column, rewrite every row), and shows the parent's row count, schema and data untouched. Then it branches the broken branch to show one level of nesting.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| AWS Emulator | `./run.sh --emulator` | Docker (signed in) | The parent cluster and Serverless v2 writer created locally, then the branch calls answering `501 NotImplemented`, and the commands the real run uses. No account, $0 |
| Real AWS | `./setup.sh` then `./run.sh --real-aws` | AWS sign-in, a preview Region (default `us-east-2`), Python 3.11+ | A real branch in about 100 s, the migration breaking the branch, the parent unchanged, and a branch of the branch |

## Run it

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R064-aurora-pg-branching
./run.sh --emulator            # rehearse, no account
aws sso login                  # or however you sign in
./setup.sh                     # about 12 minutes: cluster, writer, SQL runner Lambda, 200k rows
./run.sh --real-aws            # about 6 minutes
./teardown.sh --branches       # reset between runs
./teardown.sh                  # remove everything
./teardown.sh --check          # read-only: list every r064-* set in the Region, local files and the Emulator
./teardown.sh --all --yes      # remove every r064-* set (starts a stopped cluster first), local files and the Emulator
```

**Python 3.11 or later** must be on the machine that runs `setup.sh`. It bundles `pg8000` 1.31.8 into the SQL runner with your local `pip3`, and pg8000 1.31.7 and later require Python 3.11, so an older `python3` makes the install fail. Check with `python3 --version`.

`setup.sh`, `teardown.sh` and `teardown.sh --all` print the account and Region, then ask `[y/N]` before they create or delete anything. Pass `--yes` to skip the question (for scripts).

What a real run looked like on 7-8 December 2026 (us-east-2, trimmed):

```
[1] Parent (r064-brx-parent) before
  rows:    200000
  columns: id, customer_id, status, amount, legacy_code, created_at
  status:  new=33410 paid=66615 returned=33371 shipped=66604

[2] Create branch pr-125 (copy-on-write, its own serverless compute and endpoint)
pr-125	creating	7200
==> available after 102s
|  Branch  |  pr-125                                                  |
|  Endpoint|  1a1a44775e8765d0e7.branch.us-east-2.rds.amazonaws.com   |
|  Expires |  2026-12-08T02:01:10+00:00                               |
|  Status  |  available                                               |
|  TTL     |  7200                                                    |

[3] Run the destructive migration on the branch
  sql> ALTER TABLE orders DROP COLUMN legacy_code
  sql> UPDATE orders SET status = 'cancelled', amount = 0
  branch rows:    200000
  branch columns: id, customer_id, status, amount, created_at
  branch status:  cancelled=200000

[4] Parent after
  rows:    200000
  columns: id, customer_id, status, amount, legacy_code, created_at
  status:  new=33410 paid=66615 returned=33371 shipped=66604
PASS Parent unchanged: same row count and schema

[5] Branch of the branch: pr-125-fix from pr-125 (one child level; it expires with its source)
pr-125-fix	creating	7081
  pr-125-fix columns: id, customer_id, status, amount, created_at (it starts from the broken branch, not the parent)
|  pr-125-fix|  arn:aws:rds:us-east-2:...:branch:cluster-REAIHHAHYZBSGPHWSH6SDV35NM/br-7e0d5678e57744a1a  |  available |  7081  |
|  pr-125    |  arn:aws:rds:us-east-2:...:cluster:r064-brx-parent                                         |  available |  7200  |
PASS Demo done.
```

Branches took 97-102 s to become available in three runs. The child branch's TTL (7081 s) is the source branch's remaining time.

## How it works

| Piece | Created by | Why |
|---|---|---|
| DB subnet group `r064-brn-subnets` | `setup.sh` | The default VPC's subnets |
| Security groups `r064-brn-db-sg`, `r064-brn-sql-sg`, `r064-brn-vpce-sg` | `setup.sh` | The database accepts TCP 5432 from the runner only. The runner accepts nothing in and sends only to the database (5432) and the endpoint (443). The default group is not used |
| Secrets Manager interface endpoint `r064-brn-secrets-vpce` | `setup.sh` | Lets the runner read the cluster's master secret, because the default VPC has no NAT gateway. Its endpoint policy allows only `secretsmanager:GetSecretValue` on that one secret. It has private DNS on, so other workloads in the default VPC also reach Secrets Manager through it while it exists. About USD 0.01 per hour |
| Aurora PostgreSQL 17.11 cluster `r064-brn-parent` + `db.serverless` writer `r064-brn-writer` | `setup.sh` | Serverless v2, 0 to 2 ACU, pauses after 5 idle minutes, encrypted at rest (see "Things to know"). Master password managed by RDS in Secrets Manager (removed with the cluster) |
| Lambda `r064-brn-sql` + role `r064-brn-sql-role` | `setup.sh` | Runs SQL from inside the VPC with `pg8000`, so the laptop needs no VPC networking, no public endpoint and no `psql`. The caller sends a target name (`parent` or a branch name) and SQL, nothing else: the host comes from the function's own settings, the user and password from the cluster's master secret, and the server certificate is checked against the RDS CA bundle. The role can read that one secret and nothing else. Branches inherit the parent's security group, so it reaches them too (`run.sh` checks) |
| Log group `/aws/lambda/r064-brn-sql` | `setup.sh` | Created before the first invoke, tagged, with 7-day retention, because a database error can carry SQL text into it. `teardown.sh` deletes it |

**Invoke rights on the runner equal database master.** Whoever can call `lambda:InvokeFunction` on `r064-brn-sql` can run any SQL (up to 50 statements per call) as the master user `demoadmin` on the parent and on every registered branch. That is the point of the demo, so keep this function to yourself: in your own policy, scope `lambda:InvokeFunction` to `arn:aws:lambda:<region>:<account>:function:r064-brn-sql`, never `*`. For anything beyond synthetic data, give the runner a non-master database role instead.
| Branches `pr-123`, `pr-123-fix` | `run.sh --real-aws` | `create-branch` with `--ttl-seconds 7200` and `--scaling-configuration MaxCapacity=2,SecondsUntilAutoPause=300`; the child with `--source-branch-name` |

The branch API calls, as the preview accepted them:

```bash
aws rds create-branch --branch-name pr-123 --source-db-cluster-identifier r064-brn-parent \
  --ttl-seconds 7200 --scaling-configuration MaxCapacity=2,SecondsUntilAutoPause=300 \
  --tags Key=demo,Value=reinvent-2026-recap
aws rds describe-branches --db-cluster-identifier r064-brn-parent --branch-name pr-123
aws rds create-branch --branch-name pr-123-fix --source-db-cluster-identifier r064-brn-parent \
  --source-branch-name pr-123 --scaling-configuration MaxCapacity=2,SecondsUntilAutoPause=300
aws rds delete-branch --branch-arn <BranchArn>
```

A branch inherits the parent's database users, so the demo connects to the branch endpoint with the same master credentials. IAM database authentication is also supported (database user names starting with `br-`); see the policy below.

## Things to know

* **Preview.** Behaviour, defaults and limits can change before general availability. Regions: `us-east-2`, `eu-central-1`, `ap-south-1`. Engine: Aurora PostgreSQL 17 or higher.
* **What a parent needs today** (not yet on the limitations page): on 2026-12-07 `create-branch` returned `InvalidBranchSource` for a cluster with the RDS Data API enabled ("can't be branched because it has the RDS Data API enabled") and for one encrypted with the AWS managed key `aws/rds` ("storage is encrypted with a customer managed key or the AWS managed key aws/rds"), although the [how-it-works page](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-branching-how-it-works.html) says branches inherit the parent's encryption. So `setup.sh` creates the parent without the Data API (the Lambda does the SQL) and **encrypted at rest by default**. If your account still gets `InvalidBranchSource` for the encrypted parent, `run.sh` says so and you can set `storage_encrypted: false` in `config.yaml`, run `./teardown.sh` and `./setup.sh` again. That parent and its snapshots are not encrypted: keep it to this synthetic data and never share its snapshots.
* **Child branches expire with their source.** The API rejects `--ttl-seconds` together with `--source-branch-name` ("a branch created from a branch expires with its source branch. Omit TtlSeconds"), though the getting-started page shows both in one example.
* **TTL** is required, 1 hour to 90 days; this demo uses 2 hours, and branches still delete themselves if you forget.
* **Limits:** one level of child branches, 50 branches per cluster (10 on the Free Tier), 2,000 per account; branch compute 0 to 64 ACU (default max 16); settings can't change after creation in preview.
* **CloudFormation/CDK:** branches are created by script here; the plan's CDK stack was replaced by plain AWS CLI (`setup.sh`).

## Cost

Branching itself has no extra charge: you pay for each branch's serverless compute while it runs and for the data it changes. Aurora Serverless v2 in us-east-2 is about USD 0.12 per ACU-hour, and every piece here pauses to 0 ACU after 5 idle minutes. Building and running this demo (two parents, five branches, all at 2 ACU max, about 90 minutes) came to roughly **USD 0.50** (estimate from ACU-hours; the bill lags by a day). The Secrets Manager endpoint added by the security fixes costs about USD 0.01 per hour while it exists (check the VPC pricing page for your Region), so run `./teardown.sh` when you finish. Left idle, a paused parent costs only its storage (well under 1 GB, cents per month).

## Permissions

What the operator running `setup.sh`, `run.sh` and `teardown.sh` calls (from the scripts; action names checked against the Service Authorization Reference and the [RDS Secrets Manager page](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/rds-secrets-manager.html) on 2026-12-11):

| Service | Actions |
|---|---|
| RDS | `CreateDBSubnetGroup`, `CreateDBCluster`, `CreateDBInstance`, `AddTagsToResource` (tags on create), `DescribeDBClusters`, `DescribeDBInstances`, `DescribeDBSubnetGroups`, `ListTagsForResource`, `StartDBCluster` (`--all` on a stopped cluster), `CreateBranch`, `DescribeBranches`, `DeleteBranch`, `DeleteDBInstance`, `DeleteDBCluster`, `DeleteDBSubnetGroup` |
| Secrets Manager, KMS | `secretsmanager:CreateSecret`, `secretsmanager:TagResource` and `kms:DescribeKey`, which RDS requires from whoever creates a cluster with `--manage-master-user-password` |
| Lambda | `CreateFunction`, `TagResource`, `GetFunction`, `GetFunctionConfiguration`, `UpdateFunctionConfiguration`, `InvokeFunction` (scope it to the one function, see above), `DeleteFunction`, `ListFunctions` (`--check`, `--all`) |
| IAM | `CreateRole`, `TagRole`, `GetRole`, `AttachRolePolicy`, `PutRolePolicy`, `DetachRolePolicy`, `DeleteRolePolicy`, `DeleteRole`, `ListRoles` (`--check`, `--all`), and `iam:PassRole` on `arn:aws:iam::<account>:role/r064-*-sql-role` only, with the condition `"StringEquals": {"iam:PassedToService": "lambda.amazonaws.com"}`. Never grant `iam:PassRole` on `*` |
| EC2 | `DescribeVpcs`, `DescribeSubnets`, `DescribeVpcAttribute`, `DescribeSecurityGroups`, `CreateSecurityGroup`, `CreateTags` (tags on create), `AuthorizeSecurityGroupIngress`, `AuthorizeSecurityGroupEgress`, `RevokeSecurityGroupEgress`, `DeleteSecurityGroup`, `CreateVpcEndpoint`, `DescribeVpcEndpoints`, `ModifyVpcEndpoint` (endpoint policy on reuse), `DeleteVpcEndpoints` |
| CloudWatch Logs | `DescribeLogGroups`, `CreateLogGroup`, `TagResource` and `TagLogGroup` (tags on create), `PutRetentionPolicy`, `ListTagsForResource`, `DeleteLogGroup` |
| STS | `GetCallerIdentity` (needs no permission) |

The operator does not need `secretsmanager:GetSecretValue`: only the runner's role reads the secret.

For developers and agents who only branch, the docs' owner-tag policy limits each identity to its own branches. Copy all of it: the three `Deny` statements stop someone setting, taking over or removing a `branch-owner` tag, and without them the owner scoping can be bypassed. From the [IAM page](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-branching-iam.html), read 2026-12-11:

```json
{"Version": "2012-10-17", "Statement": [
  {"Effect": "Allow", "Action": ["rds:CreateBranch", "rds:DeleteBranch", "rds:DescribeBranches"],
   "Resource": "arn:aws:rds:*:123456789012:cluster:*"},
  {"Effect": "Allow", "Action": "rds:CreateBranch", "Resource": "arn:aws:rds:*:123456789012:branch:*",
   "Condition": {"StringEquals": {"aws:RequestTag/branch-owner": "${aws:userid}",
                                  "aws:ResourceTag/branch-owner": "${aws:userid}"}}},
  {"Effect": "Allow", "Action": "rds:DescribeBranches", "Resource": "arn:aws:rds:*:123456789012:branch:*"},
  {"Effect": "Allow", "Action": ["rds:DeleteBranch", "rds:AddTagsToResource", "rds:RemoveTagsFromResource", "rds:ListTagsForResource"],
   "Resource": "arn:aws:rds:*:123456789012:branch:*",
   "Condition": {"StringEquals": {"aws:ResourceTag/branch-owner": "${aws:userid}"}}},
  {"Effect": "Allow", "Action": "rds:AddTagsToResource", "Resource": "arn:aws:rds:*:123456789012:branch:*",
   "Condition": {"StringEquals": {"aws:RequestTag/branch-owner": "${aws:userid}"}}},
  {"Effect": "Deny", "Action": "rds:AddTagsToResource", "Resource": "arn:aws:rds:*:123456789012:branch:*",
   "Condition": {"ForAnyValue:StringEquals": {"aws:TagKeys": "branch-owner"},
                 "StringNotEquals": {"aws:RequestTag/branch-owner": "${aws:userid}"}}},
  {"Effect": "Deny", "Action": "rds:AddTagsToResource", "Resource": "arn:aws:rds:*:123456789012:branch:*",
   "Condition": {"ForAnyValue:StringEquals": {"aws:TagKeys": "branch-owner"},
                 "StringNotEquals": {"aws:ResourceTag/branch-owner": "${aws:userid}"},
                 "Null": {"aws:ResourceTag/branch-owner": "false"}}},
  {"Effect": "Deny", "Action": "rds:RemoveTagsFromResource", "Resource": "arn:aws:rds:*:123456789012:branch:*",
   "Condition": {"ForAnyValue:StringEquals": {"aws:TagKeys": "branch-owner"}}},
  {"Effect": "Allow", "Action": "rds-db:connect", "Resource": "arn:aws:rds-db:*:123456789012:dbuser:br-*/*",
   "Condition": {"StringEquals": {"aws:ResourceTag/branch-owner": "${aws:userid}"}}}]}
```

## AWS Emulator fit: partial

Probed on the Emulator (image built from v1.0.1111) on port 9580:

| Operation | Result |
|---|---|
| `CreateDBCluster` (aurora-postgresql 17.9, Serverless v2 0-2 ACU), `CreateDBInstance` (db.serverless), `DescribeDBClusters` | Work. The cluster reports `available`, endpoint `127.0.0.1`, port 9581, and that port answers the PostgreSQL protocol (SSL request accepted) |
| `DescribeDBEngineVersions` | Lists 17.4 and 17.9 (no 17.11), hence `emulator_engine_version: 17.9` |
| `CreateBranch`, `DescribeBranches`, `DeleteBranch` | `501 NotImplemented`: "operation CreateBranch is scaffolded but not implemented in this emulator" |

So Emulator mode rehearses the parent's lifecycle and prints the branch commands; the branching itself needs real AWS.

## Files

| File | What it does |
|---|---|
| `setup.sh` | One-command setup on real AWS (idempotent). Refuses to reuse a cluster or runner made by an older version: run `./teardown.sh` first |
| `run.sh` | `--emulator` and `--real-aws` demo flows |
| `teardown.sh` | Removes branches (`--branches`), or everything; `--emulator` stops the container. Deletes only resources tagged `demo=reinvent-2026-recap` and reports the rest as left alone. UNVERIFIED: written to the documented delete calls, not yet run end to end |
| `lib.sh` | Config, the SQL runner helper `sqlx`, runner settings, branch wait |
| `lambda/handler.py`, `lambda/payload.py` | The in-VPC SQL runner (target name and SQL in; host, user and password from its own settings and secret) and its request/response helper |
| `seed/seed.sql`, `migrations/destructive.sql` | 200,000 orders; the migration that breaks the branch |
| `config.example.yaml` | Every setting, defaults shown |
| `tests/run-tests.sh` | Offline checks (syntax, statement splitter, runner refusals and TLS settings, verified request shapes, tags, teardown ownership) |

## Tests

```
$ tests/run-tests.sh
ok    bash -n lib.sh
...
ok    child branch is created WITHOUT --ttl-seconds (API rejects TtlSeconds with SourceBranchName)
ok    parent cluster is created without the Data API (CreateBranch rejects clusters with it)
...
All checks passed.
```

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
