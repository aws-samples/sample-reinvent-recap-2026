# R036 Amazon Redshift Serverless express configuration: demo script

**Length:** 5 minutes live (2 minutes setup beforehand, plus about 4 minutes of cleanup you can talk over)   **Audience:** data engineers, developers new to Redshift   **Format:** live demo / booth

## The point (say this first)

Redshift Serverless now has an express configuration: one regional endpoint you send SQL to, with no workgroup, VPC or security group to create. You will see a stopwatch: the first result from express arrives in about 2 seconds, and the classic path needs about 80 seconds of infrastructure plus a GRANT before the same query runs.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` (with `AWS_PROFILE=YOUR_PROFILE`) | Your account ID |
| Region | `config.yaml` `region:` or the default `us-west-2` | A commercial Region with Redshift Serverless |
| CDK bootstrap | `aws cloudformation describe-stacks --stack-name CDKToolkit --query 'Stacks[0].StackStatus'` | `CREATE_COMPLETE` or `UPDATE_COMPLETE` |
| Default VPC (classic path only) | `aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId'` | `vpc-...` |
| Tools | `uv --version`, `node --version`, `aws --version` | uv any, Node 20+, AWS CLI v2 |

Docker is not needed. The Emulator is not used.

### Setup (do this 10 minutes before, not on stage)

1. `cd R036-redshift-express && export AWS_PROFILE=YOUR_PROFILE`
2. `./setup.sh --yes`. It ends with `PASS setup done. Next: ./run.sh` after printing the express endpoint `express-default.express.<region>.redshift-serverless.amazonaws.com:5439`.
3. Optional warm-up: `./run.sh --express-only`. The very first query after activation can take about 4 seconds; later ones took under 2 on the build run. It costs about USD 0.40 (60-second minimum on 64 RPU).
4. Make the terminal font large; the summary table is about 110 characters wide.

### Screen layout

One terminal, full screen. Optionally a browser tab on the Redshift console's **Serverless with express configuration** view to show there is nothing to configure.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Ever waited for a database to exist before you could ask it one question?" | | |
| 0:20 | Express | "This account has zero Redshift workgroups. Watch the stopwatch." | `./run.sh --yes` (account checked in prep) | `workgroups in us-west-2 right now: 0`, then `SELECT current_user FINISHED ~1.8 s` |
| 0:50 | The data | "That second query read 100,000 rows of Parquet in S3 through the Glue catalog." | | `[express] FINISHED: 100000 rows (Parquet file has 100000, MATCH)` |
| 1:10 | Classic | "Now the classic way: CDK creates a namespace and a 4 RPU workgroup. Stopwatch on." | (same run continues) | CloudFormation events, then `namespace + workgroup ready after ~80 s` |
| 2:40 | The click | "Same query, but first an admin has to GRANT my IAM role access to the Glue catalog. Express never asked." | | `GRANT to IAMR:<role> (as admin) FINISHED`, then the Glue query |
| 3:10 | Summary | "Setup seconds, first result, and what networking each path needed." | | The two-row table: express `0.0 / none / none`, classic `~82 / default VPC, N subnets, default SG / admin secret + GRANT` |
| 3:40 | Proof | "And the check: FINISHED, row count equals the Parquet file, elapsed time." | `./verify.sh` | Two `PASS` lines |
| 4:10 | Land small | "The fastest database setup is the one you never write. The bill still has a 60-second minimum, though." | | The classic stack deleting in the background |

## Talking points

* The so-what: an agent, a Lambda function or a notebook can run Redshift SQL against your lake with only IAM permissions. No capacity, no VPC, no driver config.
* Use case: an AI agent that answers "how many open contracts in Velen?" by calling the Data API with `WorkgroupName=express-default`.
* Plan for: a fixed 64 RPU base billed per second with a 60-second minimum, so a 2-second query bills like a 60-second one (about USD 0.38 in us-west-2). IAM authentication only. No persistent tables on express: read the lake, write through Iceberg or data sharing.
* "About 2 seconds" is the AWS median; the script prints the time measured on your run.

## Reset between runs

`./run.sh` deletes the classic workgroup when it finishes and clears `out/express.json` and `out/classic.json` at the start, so running it again is the reset. The bucket and Glue table stay until teardown.

## Teardown (after the event)

```bash
./teardown.sh --yes
./verify.sh --teardown
```

Expect `GONE` for both stacks, the workgroup, the namespace, the Glue table and database and the bucket, `NONE` for every prefix sweep, and `PASS nothing left`. Left running, the bucket and Glue table cost a fraction of a cent per month; an idle classic workgroup costs nothing for compute. The express activation has no delete call and no idle cost.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Data API refused the call: ... is not activated` | Express not activated in this Region | `./setup.sh` (it calls `GetExpressConfiguration`) |
| Glue query `FAILED ... permission denied for database awsdatacatalog` on classic | GRANT step skipped | Run the full `./run.sh`; it passes the admin secret |
| Glue query fails on express with an S3 or Lake Formation error | Data location registered with Lake Formation | Grant Lake Formation `DESCRIBE` and `SELECT` on the table, and `lakeformation:GetDataAccess` |
| `No default VPC` | Account has no default VPC | `./run.sh --express-only` |
| `cdk deploy` says the environment is not bootstrapped | No CDKToolkit stack | `cdk bootstrap` once in that account and Region |
| `No AWS credentials` | Session expired | Sign in again and rerun |

## Questions you may get

* **Is express a setting on my existing workgroup?** No. It is a separate service-managed endpoint ([How it differs](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-differences.html)).
* **Can I connect with JDBC or psql?** Yes, on `express-default.express.<region>.redshift-serverless.amazonaws.com:5439` with IAM auth; that also needs `redshift-serverless:DbConnect` ([Running queries](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-connecting.html)).
* **Can I cap the cost?** You can set a maximum capacity from 64 to 1024 RPU with `UpdateExpressConfiguration`; the base stays 64 ([Capacity and billing](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-capacity-billing.html)).
* **Does DuckDB work with it?** Yes, through the Redshift extension for DuckDB. See R037.
