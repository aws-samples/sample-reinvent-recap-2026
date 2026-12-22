# R036 Amazon Redshift Serverless express configuration: first query in seconds, no setup

Amazon Redshift Serverless with express configuration is a service-managed regional endpoint named `express-default`. You activate it once per account and Region, then send SQL to it. There is no workgroup, namespace, VPC, subnet or security group to create, and you pay only while queries run. It reads data registered in the AWS Glue Data Catalog (and RMS data through federated permissions) in place.

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r036-redshift-express.mp4"><img src="video/r036-redshift-express-poster.jpg" alt="Play the R036 video: Amazon Redshift Serverless express configuration: first query in seconds, no setup (66 s, no sound)" width="480"></a></p>

**Video:** [r036-redshift-express.mp4](video/r036-redshift-express.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Amazon Redshift Serverless express configuration answers a Data API query over a Glue table with no workgroup, VPC or security group, timed next to a classic 4 RPU workgroup.
> * **Needs:** AWS CLI v2, uv, Node.js 22 or 24 with npm, a signed-in AWS session, a CDK-bootstrapped account and Region, and a default VPC for the classic path.
> * **Run:** `./setup.sh` once, then `./run.sh --express-only` (express path only) or `./run.sh` (express, then the classic workgroup). Live AWS only; Region defaults to us-west-2; override with `region` in `config.yaml` (there is no `--region` flag, and the scripts set `AWS_REGION` from the config).
> * **PASS looks like:** `./verify.sh` prints `PASS express: FINISHED, 100000 rows = Parquet 100000, ...`, plus a `PASS classic: ...` line after a full `./run.sh`.
> * **Teardown:** `./teardown.sh` removes what this demo created (this teardown has no `--check` flag); `./verify.sh --teardown` confirms no `r036-*` stack is left.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes), [Cost](#cost), [Permissions](#permissions-least-privilege).

## What the demo shows

A stopwatch script (`src/timed_query.py`) runs two paths against the same 100,000-row Parquet file of monster contracts in S3, registered as a Glue table:

1. **Express.** The account has no Redshift workgroup (`run.sh` prints the count: 0). The script submits `SELECT current_user` and then `SELECT count(*), avg(bounty_crowns) FROM "awsdatacatalog"."r036_express_db"."contracts"` through the Redshift Data API to `express-default`, and times each from submit to rows in hand.
2. **Classic.** `cdk deploy` creates a namespace and a 4 RPU workgroup in the default VPC (not publicly accessible), with a stopwatch on the deploy. The same two queries run, plus the step a new workgroup needs before an IAM user can read `awsdatacatalog`: an admin signs in with the Redshift-managed secret and runs `GRANT USAGE ON DATABASE awsdatacatalog TO "IAMR:<role>"`. Without it the Glue query fails with `permission denied for database awsdatacatalog` (seen on the first build run).
3. A summary table puts setup seconds, first-result seconds, Glue-query seconds, rows and the networking each path needed side by side.

The "so what": the first SQL result on express arrives in about 2 seconds with zero networking setup. The classic path needed about 80 seconds of infrastructure, three or four subnets, a security group, an admin secret and a GRANT before the same query ran.

"About 2 seconds" is the AWS claim (median time from first request to query-ready across 2,727 new express instances in November 2026, per the [express configuration doc](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-configuration.html)). The script prints what it measured on your run; first use in a Region can be slower.

Emulator: not used. This demo runs on real AWS only.

## Run it in 5 minutes

Prerequisites: AWS CLI v2 signed in, `uv` (Python 3.12+), Node.js 22 or 24 and npm (for the pinned CDK CLI; see [Supported Node.js versions](https://docs.aws.amazon.com/cdk/v2/guide/node-versions.html)), a CDK-bootstrapped account and Region (`cdk bootstrap`), and a default VPC if you want the classic comparison.

CDK deploys run through the bootstrap roles, and by default the CloudFormation execution role has `AdministratorAccess`. Your own permissions only need to let you assume those roles. To narrow what a deploy can do, bootstrap with `cdk bootstrap --cloudformation-execution-policies <policy ARN>`.

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R036-redshift-express
cp config.example.yaml config.yaml   # optional; every key has a default
export AWS_PROFILE=YOUR_PROFILE       # or put it in config.yaml
./setup.sh                            # about 1 minute: Parquet, bucket + Glue table, express activation
./run.sh                              # about 2 minutes, then about 4 minutes deleting the classic workgroup
./verify.sh                           # the Verification check
./teardown.sh                         # deletes everything and proves it
./verify.sh --teardown                # no r036-* stack left
```

`./run.sh --express-only` skips the classic workgroup. `./run.sh --keep-baseline` leaves it up after the run (`./teardown.sh` still removes it). Before it creates the classic workgroup, `./run.sh` prints the caller, Region and resources and asks; `./run.sh --yes` skips the question.

`./teardown.sh` ends with an account-wide sweep for names that start with `r036-`. It only reports. A LEFT line can be a resource someone else named that way, so check it before you remove it.

## Real output (8 Dec 2026, us-west-2, trimmed)

```text
==> Path 1: express configuration. No workgroup, no VPC, no subnet, no security group.
    workgroups in us-west-2 right now: 0
[express] target express-default, timer started
  SELECT current_user            FINISHED     1.81 s   id 22250999-...
  count/avg over Glue            FINISHED     1.79 s   id 9ccd56bb-...
[express] FINISHED: 100000 rows (Parquet file has 100000, MATCH), avg bounty 410.6 crowns, db user IAMR:Admin
==> Path 2: classic workgroup. cdk deploy r036-baseline (4 RPU, default VPC, not public). Stopwatch on.
PASS namespace + workgroup ready after 82 s
[classic] target r036-classic-wg, timer started
  SELECT current_user            FINISHED     2.43 s
  GRANT to IAMR:Admin (as admin) FINISHED     1.12 s
  count/avg over Glue            FINISHED     2.32 s
[classic] FINISHED: 100000 rows (Parquet file has 100000, MATCH), avg bounty 410.6 crowns, db user IAMR:Admin

path     setup s  first result s  Glue query s  rows    networking                          other setup
-------  -------  --------------  ------------  ------  ----------------------------------  --------------------
express  0.0      1.81            1.79          100000  none                                none
classic  82.0     2.43            2.32          100000  default VPC, 4 subnets, default SG  admin secret + GRANT

$ ./verify.sh
PASS express: FINISHED, 100000 rows = Parquet 100000, first result 1.81 s, Glue query 1.79 s
PASS classic: FINISHED, 100000 rows = Parquet 100000, first result 2.43 s, Glue query 2.32 s
```

The very first express query in the Region, right after activation, took 3.94 s; the run above was the second. Deleting the classic workgroup and namespace took about 3.5 minutes.

## Cost

* Express runs on a fixed **64 RPU base**, billed per RPU-second with a **60-second minimum**, and nothing while idle ([Capacity and billing](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-capacity-billing.html)). At USD 0.36 per RPU-hour in us-west-2 (AWS Price List API, `USW2-Redshift:ServerlessUsage`, read 8 Dec 2026), one 60-second minimum is 64 x 60 / 3600 x 0.36 = **about USD 0.38**, even for a 2-second query. Plan for USD 0.40 to 0.80 per run of the express path; how the 60-second minimum groups back-to-back statements is not documented in detail (UNVERIFIED).
* The classic 4 RPU workgroup costs about USD 0.02 per run (4 RPU, 60-second minimum per active period) and nothing while idle. `run.sh` deletes it right after its query anyway.
* S3 and Glue: a fraction of a cent. Activation is free.
* Without a maximum, express scales up to 512 RPU. This demo never calls `UpdateExpressConfiguration`, so it leaves that setting as it found it.
* Accounts new to Redshift Serverless get a USD 300 credit (90 days); the express configuration supports the free tier.

## Permissions (least privilege)

To query express through the Data API (from [Data access and permissions](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-permissions.html)):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    { "Effect": "Allow",
      "Action": ["redshift-data:ExecuteStatement", "redshift-serverless:GetCredentials"],
      "Resource": "arn:aws:redshift-serverless:YOUR_AWS_REGION:YOUR_ACCOUNT_ID:workgroup/express/express-default" },
    { "Effect": "Allow",
      "Action": ["redshift-data:DescribeStatement", "redshift-data:GetStatementResult", "redshift-data:CancelStatement"],
      "Resource": "*" },
    { "Effect": "Allow",
      "Action": ["glue:GetDatabases", "glue:GetDatabase", "glue:GetTables", "glue:GetTable"],
      "Resource": [
        "arn:aws:glue:YOUR_AWS_REGION:YOUR_ACCOUNT_ID:catalog",
        "arn:aws:glue:YOUR_AWS_REGION:YOUR_ACCOUNT_ID:database/r036_express_db",
        "arn:aws:glue:YOUR_AWS_REGION:YOUR_ACCOUNT_ID:table/r036_express_db/contracts"] },
    { "Effect": "Allow", "Action": ["s3:GetObject", "s3:ListBucket"],
      "Resource": ["arn:aws:s3:::YOUR_DATA_BUCKET", "arn:aws:s3:::YOUR_DATA_BUCKET/*"] }
  ]
}
```

If the S3 location is registered with Lake Formation, replace the S3 actions with `lakeformation:GetDataAccess` plus Lake Formation `DESCRIBE` and `SELECT` on the database and table. `YOUR_DATA_BUCKET` is the `BucketName` output of stack `r036-data` (`aws cloudformation describe-stacks --stack-name r036-data --query "Stacks[0].Outputs"`); a `r036-data-*` pattern would also match the access-log bucket, which the query does not need. This demo's account uses the default `IAM_ALLOWED_PRINCIPALS` Lake Formation settings, so IAM alone was enough. `redshift-data:CancelStatement` is only used when a statement passes the 300-second timeout (the doc does not list it for express: UNVERIFIED which resource it is checked against).

To activate express once: `redshift-serverless:GetExpressConfiguration`, and `iam:CreateServiceLinkedRole` if the account has no Amazon Redshift service-linked role.

For the classic path and setup/teardown: `cloudformation:*` on `r036-*` stacks through the CDK bootstrap roles, `cloudformation:DescribeStacks` on `r036-*` stacks, `redshift-serverless:GetNamespace/GetWorkgroup/ListWorkgroups/ListNamespaces/ListSnapshots`, `redshift-data:ExecuteStatement` and `redshift-serverless:GetCredentials` on the classic workgroup, `secretsmanager:GetSecretValue` on the Redshift-managed admin secret, `ec2:DescribeVpcs/DescribeSubnets/DescribeSecurityGroups`, `s3:PutObject/DeleteObject/ListBucket` on the demo bucket, `s3:PutBucketLogging` on the demo bucket and `s3:DeleteObject/ListBucket` on the access-log bucket (teardown), `glue:GetDatabase(s)/GetTable`, `sts:GetCallerIdentity`. The run used AdministratorAccess; the lists above were not tested on a narrower role.

The teardown sweep also needs `cloudformation:ListStacks`, `s3:ListAllMyBuckets`, `iam:ListRoles` and the Secrets Manager action `ListSecrets`; these list actions cannot be scoped to `r036-*` names, so they need the resource `*`.

## Hardening a copy

The classic workgroup lives for one query, so the demo keeps Redshift defaults: no audit log exports, the AWS managed key, and the default VPC's default security group (the workgroup is not publicly accessible and the admin password is Redshift-managed). For a copy that stays up, add `log_exports=["userlog", "connectionlog", "useractivitylog"]` to the `CfnNamespace` in `cdk/stacks.py` and delete the `/aws/redshift/...` log groups in teardown (Redshift creates them with no expiry, and they outlive the stack). Also give the workgroup its own security group with only the ingress it needs, and drop `--require-approval never` from the deploys once the stacks create IAM roles or security groups.

## How it is built

* `cdk/` is a CDK v2 app in Python, so the demo stays on one toolchain (`uv`) and the same `mypy --strict` gate. Two stacks:
  * `r036-data`: an S3 bucket with block public access on, SSE-S3, a bucket policy that requires TLS 1.2 or later, bucket-owner-enforced ownership and server access logging (prefix `data-bucket/`) to a second bucket with the same settings (its logs expire after 7 days), which accepts log writes from `logging.s3.amazonaws.com` for that one source bucket only; Glue database `r036_express_db` and table `contracts` (Parquet SerDe, location `s3://<bucket>/contracts/`). No custom resources, so no Lambda and no IAM role.
  * `r036-baseline` (only with the classic path): `AWS::RedshiftServerless::Namespace` with `ManageAdminPassword: true` (Redshift creates and owns the admin secret) and `AWS::RedshiftServerless::Workgroup` with base capacity 4, `PubliclyAccessible: false`, the default VPC's default subnets and its default security group. No security group or ingress rule is created.
* `setup.sh` generates the Parquet file with pyarrow (`src/make_parquet.py`, seeded, so every machine gets the same totals), deploys `r036-data`, uploads the file and calls `GetExpressConfiguration` once.
* `run.sh` runs `src/timed_query.py` for each path. The express call passes `WorkgroupName=express-default` and `Database=dev` and no `SecretArn` or `DbUser`, as the [Running queries](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-connecting.html) doc requires. Results go to `out/express.json` and `out/classic.json` (a frozen Pydantic model, `PathResult`, so a frontend can read them).
* `setup.sh`, `run.sh` and `teardown.sh` first check that a stack named `r036-data` or `r036-baseline` is either absent or tagged `demo=r036` (the CDK app tags every stack it creates). A stack of that name without the tag, or one they cannot read, stops the script before anything is deployed, emptied or deleted.
* `teardown.sh` destroys `r036-baseline`, empties and destroys `r036-data` (bucket names come from that stack's outputs), removes `out/`, then checks each resource by name and reports anything left under the `r036` prefix. The prefix sweep only reports; it deletes nothing.

## The express configuration after teardown

The express configuration is not a resource you create, so there is nothing to delete. `GetExpressConfiguration` activates it and has no counterpart: the boto3 1.44.20 model for `redshift-serverless` has `GetExpressConfiguration`, `UpdateExpressConfiguration` and the role-association calls, and no delete or deactivate operation. The billing doc says you pay only while queries run and nothing while the endpoint is idle, and the activation doc says activation itself is free. So after teardown it stays activated in the Region and costs nothing. This demo creates no role associations and changes no express setting.

## Things to know

* **IAM only.** Express rejects database user names and passwords. Every caller maps to `IAMR:<role-name>` or `IAM:<user-name>`. Session tags such as `RedshiftDbUser` are not supported.
* **Not activated?** The Data API returns a `ValidationException` telling you to call `GetExpressConfiguration`. `setup.sh` does that. Running a query does not activate it.
* **Express is read-only storage.** No persistent tables: use temporary tables, Iceberg writes or data sharing writes.
* **A new classic workgroup does not let an IAM user read `awsdatacatalog`** until an admin grants `USAGE` on it ([Querying the AWS Glue Data Catalog](https://docs.aws.amazon.com/redshift/latest/mgmt/query-editor-v2-glue.html)). That is why the classic namespace has an admin secret.
* **AWS CLI 2.33.6** (the version this demo was tested with) has no `get-express-configuration`, so the demo calls it through boto3 1.44.20. The CLI version that adds it was not checked (UNVERIFIED).

## UNVERIFIED

* How the 60-second minimum applies to several short statements in a row on express (one minimum per active period, or per statement). Source: [Capacity and billing](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-capacity-billing.html), fetched 8 Dec 2026, does not say.
* Which AWS CLI v2 version adds `aws redshift-serverless get-express-configuration`.
* The resource `redshift-data:CancelStatement` is authorized against for express.
* The narrower IAM lists above were not tested on a non-admin role.

## Files

| File | What it does |
|---|---|
| `setup.sh` | Parquet file, stack `r036-data`, upload, express activation |
| `run.sh` | Express path, then the classic path (deleted right after) and the summary |
| `verify.sh` | The Verification check; `--teardown` checks no stack is left |
| `teardown.sh` | Removes everything and prints GONE / NONE per resource |
| `lib.sh` | Config, CDK CLI, default-VPC lookup, state |
| `src/timed_query.py` | Data API stopwatch, summary, check |
| `src/make_parquet.py` | Seeded Parquet generator and footer row count |
| `cdk/app.py`, `cdk/stacks.py` | The two stacks |
| `tests/` | Offline tests with a stubbed Data API client and CDK template assertions |
| `config.example.yaml` | Defaults |
| `demo-script.md` | Presenter guide |

## Tests

```bash
uv run ruff check . && uv run ruff format --check . && uv run mypy && uv run pytest -q
```

## Sources (fetched 8 Dec 2026)

* [What's new: Redshift Serverless express configuration](https://aws.amazon.com/about-aws/whats-new/2026/12/redshift-serverless-express-configuration/)
* [Amazon Redshift Serverless with express configuration](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-configuration.html), [Activating](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-activating.html), [Running queries](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-connecting.html), [Data access and permissions](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-permissions.html), [Capacity and billing](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-capacity-billing.html), [How the express configuration differs](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-differences.html)
* [Querying the AWS Glue Data Catalog](https://docs.aws.amazon.com/redshift/latest/mgmt/query-editor-v2-glue.html)
* boto3 / botocore 1.44.20 service models for `redshift-serverless` and `redshift-data` (newest on PyPI, 8 Dec 2026)

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
