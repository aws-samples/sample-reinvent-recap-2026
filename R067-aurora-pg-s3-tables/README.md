# R067 Aurora PostgreSQL to S3 Tables integration (public preview)

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r067-aurora-pg-s3-tables.mp4"><img src="video/r067-aurora-pg-s3-tables-poster.jpg" alt="Play the R067 video: Aurora PostgreSQL to S3 Tables integration (public preview) (64 s, no sound)" width="480"></a></p>

**Video:** [r067-aurora-pg-s3-tables.mp4](video/r067-aurora-pg-s3-tables.mp4), 64 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Aurora PostgreSQL to Amazon S3 Tables integration (preview); the audience sees a row inserted in PostgreSQL appear in an Athena query on the Iceberg table, with the `ssn` column left out.
> * **Needs:** AWS CLI v2, python3, a signed-in AWS session in a demo account, and the account-wide [analytics integration setting](#before-you-run-it-one-account-wide-setting) on for Athena (it applies to every table bucket in the Region). No Emulator mode.
> * **Run:** live AWS only: `./setup.sh` (about 20 minutes, run it the day before) then `./run.sh --real-aws` (about 6 minutes); `./run.sh --reset` between runs. Region defaults to us-east-1 (`region` in `config.yaml`); override with `--region`.
> * **PASS looks like:** `PASS Integration r067-s3tables is active after 433 s` from setup; the run ends with `PASS Row 1001 reached the Iceberg table ... s after the insert` and `PASS Demo done.` (the Athena steps have not been run live yet, see [What a run looks like](#what-a-run-looks-like)).
> * **Teardown:** `./teardown.sh` removes what this demo created (no final snapshot of the cluster); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it](#run-it), [Things to know](#things-to-know), [Cost](#cost)

Aurora PostgreSQL can replicate a table into an Amazon S3 Tables Apache Iceberg table by itself: you create one integration, and inserts, updates, deletes and schema changes land in the table bucket within minutes. There is no pipeline, no ETL job and no Debezium to run. It is in public preview for Aurora PostgreSQL 16.4+, 17.4+ and 18.3+, so it's for learning and testing, not production.

This demo creates a private Aurora PostgreSQL cluster with a `demo_customers` table (three rows, one `ssn` column), creates an integration whose data rules leave `ssn` out, and waits for it to become active. Live, you insert row 1001 in PostgreSQL and watch it show up in an Athena query on the Iceberg table, then read the per-table status (`SYNCED`).

| Mode | Command | Needs | What you see |
|---|---|---|---|
| AWS Emulator | none | | The Emulator fit for this release is None (continuous replication into Iceberg is not modelled), so there is no Emulator mode. `./run.sh --emulator` says so. A control-plane dry run is not yet verified with Docker |
| Real AWS | `./setup.sh` then `./run.sh --real-aws` | AWS sign-in, `us-east-1`, the account setting below | An active integration after about 7 minutes, the Athena count (3), no `ssn` column, row 1001 arriving, the status table |

## Before you run it: one account-wide setting

Athena can read the replicated tables only after **integration of S3 table buckets with AWS analytics services** is turned on for the Region. It is a one-time setting for every table bucket in the account and Region (it creates the AWS Glue catalog `s3tablescatalog`). The demo only checks it (`aws glue get-catalog --catalog-id s3tablescatalog`) and never changes it. If it is off, `setup.sh` still builds everything, and `run.sh` stops before the Athena steps and prints the two ways to turn it on:

* Amazon S3 console, Table buckets, "Integration with AWS analytics services", Enable integration (preferred); or
* `aws glue create-catalog --region us-east-1 --cli-input-json file://catalog.json`, where `athena/s3tablescatalog.json` is the template from the S3 User Guide without its optional `AllowFullTableExternalDataAccess` flag (replace `123456789012` with your account ID; `run.sh` prints the commands).

**The setting applies to all table buckets in this Region, now and later. Use a demo account.** The CLI template gives `IAM_ALLOWED_PRINCIPALS` all permissions on new databases and tables (IAM-only access, no Lake Formation grants). It leaves out the guide's `AllowFullTableExternalDataAccess: "True"`, which lets third-party engines read data in Lake Formation registered locations; this demo queries with Athena only. Anyone whose IAM policy allows the Glue, Athena and S3 Tables read actions can then query every table bucket in the Region.

## Run it

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R067-aurora-pg-s3-tables
aws sso login                  # or however you sign in
cp config.example.yaml config.yaml   # optional: every key has a default
./setup.sh                     # asks first; about 20 minutes: cluster, reboot, table bucket, Athena, integration, wait for active
./run.sh --real-aws            # about 6 minutes
./run.sh --reset               # between runs: removes row 1001 (the delete replicates too)
./teardown.sh --check          # read-only: what exists
./teardown.sh --all --yes      # remove everything
```

`setup.sh` and `teardown.sh` show the last four digits of the account, the Region and the profile, and ask before they change anything; `--yes` skips the question. Check the account before you answer: teardown deletes the cluster **without a final snapshot**, and the cluster has no deletion protection. Teardown exits non-zero with "Teardown incomplete" when something is still there.

**Pre-provisioned option for events:** run `./setup.sh` the day before. The cluster, the integration and the tables stay in place, and the live part is only `./run.sh --real-aws`. To save money between sessions, stop the cluster (`aws rds stop-db-cluster --db-cluster-identifier r067-cluster`); `run.sh` and `setup.sh` start it again if it is stopped (Aurora also restarts a stopped cluster by itself after 7 days, and bills it again). Put a calendar reminder for `./teardown.sh --all` right after the event: a forgotten cluster costs about USD 1.5 to 6 per day and keeps its Data API endpoint open.

## What a run looks like

Built and run on 8 December 2026 in `us-east-1`, with the account setting off. `setup.sh` and the steps of `run.sh` that don't need Athena (trimmed):

```
PASS SHOW rds.logical_replication = on; SHOW aurora.enhanced_logical_replication = on
PASS Table bucket r067-tables with the integration policy
PASS public.demo_customers has 3 rows
|  Name  |  r067-s3tables  |
|  Status|  creating       |
PASS Integration r067-s3tables is active after 433 s

[1] Source: Aurora PostgreSQL cluster r067-cluster (private, no pipeline, no ETL job)
  rows in public.demo_customers:     3
  columns:                           id, name, ssn, created_at
[2] Integration r067-s3tables
  Status: active
  Namespaces in the table bucket: demo_testdb integrations_metadata
  Tables in demo_testdb:           public_demo_customers
```

The Athena count, the `ssn`-free select, row 1001 and the status table are the steps that need the account setting. They are written to the tutorial's queries (`athena/queries.sql`) but are **not yet verified**.

## How it works

| Piece | Created by | Why |
|---|---|---|
| Parameter group `r067-params` (`aurora-postgresql18`) | `setup.sh` | `rds.logical_replication=1`, `aurora.enhanced_logical_replication=1`, `aurora.logical_replication_backup=0`, `aurora.logical_replication_globaldb=0`, applied by a reboot |
| Aurora PostgreSQL 18.4 cluster `r067-cluster` + `db.serverless` writer `r067-writer` | `setup.sh` | Serverless v2, 0.5 to 2 ACU, in the default VPC's subnets. Not publicly accessible, storage encrypted (`--storage-encrypted`, the account's `aws/rds` key). Master password managed by RDS in Secrets Manager (removed with the cluster) |
| Security group `r067-db-sg` | `setup.sh` | The cluster's own group in the default VPC, with no inbound rule (setup refuses a group that has one). The default security group is not used. Removed by `teardown.sh` |
| SQL over the RDS Data API | `setup.sh`, `run.sh` | The cluster was created with the Data API enabled and the integration accepted it, so the demo runs SQL with `aws rds-data execute-statement` and needs no `psql`, no public endpoint, no security group rule for your IP and no Lambda |
| Table bucket `r067-tables` + resource policy | `setup.sh` | Target. The policy lets the service principal `export.rds.amazonaws.com` create namespaces and tables and read and write table data, for the source cluster only (`aws:SourceArn`, `aws:SourceAccount`) |
| S3 bucket `r067-athena-results-<account>` + workgroup `r067-wg` | `setup.sh` | Athena query results. The bucket blocks public access, uses SSE-S3, denies requests without TLS and expires objects after 7 days. The workgroup encrypts results with SSE-S3 and stops any query that scans more than 1 GiB |
| Integration `r067-s3tables` | `setup.sh` | Target prefix `demo`; namespace `demo_testdb`, table `public_demo_customers`, plus `integrations_metadata` for the status table |

The integration call, with the tutorial's data rules (they apply in order: the prefix and exclude-all, then include `testdb`, then exclude `ssn` everywhere):

```bash
aws rds create-integration --region us-east-1 --integration-name r067-s3tables \
  --source-arn arn:aws:rds:us-east-1:<account>:cluster:r067-cluster \
  --target-arn arn:aws:s3tables:us-east-1:<account>:bucket/r067-tables \
  --data-rules '[{"Database":"*","Schema":"*","Table":"*","Properties":{"TargetPrefix":"demo","ExcludeColumns":["*"]}},{"Database":"testdb","Schema":"*","Table":"*","Properties":{"IncludeColumns":["*"]}},{"Database":"*","Schema":"*","Table":"*","Properties":{"ExcludeColumns":["ssn"]}}]'
aws rds describe-integrations --region us-east-1 --query "Integrations[?IntegrationName=='r067-s3tables'].[IntegrationName,IntegrationArn,Status]" --output table
```

## Things to know

* **Preview.** Behaviour, defaults and limits can change before general availability. The tutorial uses `us-east-1`; the current Region list is on the "Aurora PostgreSQL zero-ETL integrations" page of the Aurora User Guide. The Aurora and table bucket must be in the same Region.
* **Plan for the account setting.** Athena queries need the account-wide analytics integration (above). It is a one-time step per Region, and it applies to every table bucket in the account.
* **The Data API works with the integration.** The cluster has the Data API enabled and Serverless v2, and the integration became active, so the demo keeps the database private and needs no VPC networking.
* **Data API plus the master secret is full database access.** Every demo statement runs as the master user. Anyone with `rds-data:ExecuteStatement` on the cluster and `secretsmanager:GetSecretValue` on its secret can run any SQL as that user from anywhere with AWS credentials. Grant the secret permission on the one secret ARN, not `rds!cluster-*`, and for anything beyond a demo create a limited database user with its own secret.
* **Data rules exclude by name.** Rule 2 includes every column and rule 3 drops `ssn`, so a sensitive column added later replicates by default. Listing the columns you want in `IncludeColumns` is the safer pattern.
* **Serverless v2 works as a source.** The tutorial uses `db.r6g.large`. Replication keeps the writer busy, so the demo uses a 0.5 ACU minimum and does not rely on auto-pause to 0.
* **The bucket policy's actions are not in the published page.** The setup page describes the two statements (bucket and tables) and says "Grant only the actions shown", but the policy JSON itself was missing from the published HTML on 8 December. `policy/table-bucket-policy.json.tmpl` uses the actions the page describes, and the integration reached `active` with it. It also grants `s3tables:ListNamespaces` and `s3tables:DeleteNamespace` on the bucket: without them, `delete-integration` stays in `deleting` because the service is denied `ListNamespaces` while it cleans up, and the table bucket cannot be removed. Check the page for the official list before you reuse it.
* **First sync took 433 s** for a three-row table (the tutorial says 8 to 11 minutes). Create the integration before a session and show only the insert and the Athena query live.
* **The source table needs a primary key.** Partitioned and unlogged tables are not replicated. A major version upgrade of the source cluster ends the integration; delete it first.
* **Equality deletes.** Updates and deletes are written as Iceberg v2 equality deletes. Athena, EMR and Redshift read them; check other engines before you point them at the tables.
* **Stopping the cluster** pauses replication (the last few transactions arrive after you start it again).

## Cost

Estimate, not a bill (it lags by a day): Aurora Serverless v2 in `us-east-1` is about USD 0.12 per ACU-hour, so the 0.5 to 2 ACU writer costs about USD 0.06 to 0.24 per hour while it runs. During the preview the ongoing replication is free; you pay standard rates for the initial export, Aurora I/O and storage for the enhanced binlog, and S3 Tables storage and compaction (a few KB here). Athena scans a few KB per query (the minimum charge applies). Building this demo (about 25 minutes of compute) came to roughly **USD 0.10 to 0.25**. Idle cost with the cluster stopped: Aurora storage (a few cents a month, well under 1 GB) and the S3 Tables objects. Left running: about USD 1.5 to 6 per day.

## Permissions

The demo needs, for setup and run: `rds:CreateDBClusterParameterGroup`, `ModifyDBClusterParameterGroup`, `CreateDBSubnetGroup`, `CreateDBCluster`, `CreateDBInstance`, `RebootDBInstance`, `Describe*`, `StartDBCluster`, `StopDBCluster`, `CreateIntegration`, `DescribeIntegrations`, `AddTagsToResource`, `rds-data:ExecuteStatement`, `secretsmanager:GetSecretValue` on the ARN of the cluster's one managed secret (used by the Data API), `kms:DescribeKey`; `s3tables:ListTableBuckets`, `CreateTableBucket`, `TagResource`, `PutTableBucketPolicy`, `GetTableBucketPolicy`, `GetTableBucket`, `CreateNamespace`, `DeleteNamespace`, `ListNamespaces`, `ListTables`; `s3:CreateBucket`, `ListBucket` (`head-bucket`, `s3 rm --recursive`), `PutBucketTagging`, `PutBucketPublicAccessBlock`, `PutEncryptionConfiguration`, `PutBucketPolicy`, `PutLifecycleConfiguration`, `GetObject`/`PutObject` on the results bucket; `athena:CreateWorkGroup`, `GetWorkGroup`, `TagResource`, `StartQueryExecution`, `GetQueryExecution`, `GetQueryResults`; `glue:GetCatalog` and the Glue read actions plus `s3tables:GetNamespace`, `GetTable`, `GetTableMetadataLocation`, `GetTableData` to query; `ec2:DescribeVpcs`, `DescribeSubnets`, `DescribeSecurityGroups`, `CreateSecurityGroup`, `CreateTags`. The ownership checks add `rds:ListTagsForResource`, `athena:ListTagsForResource`, `s3tables:ListTagsForResource` and `s3:GetBucketTagging`. Teardown adds `ec2:DeleteSecurityGroup`, `rds:DeleteIntegration`, `DeleteDBInstance`, `DeleteDBCluster`, `DeleteDBClusterParameterGroup`, `DeleteDBSubnetGroup`, `s3tables:DeleteTable`, `DeleteTableBucket`, `athena:DeleteWorkGroup`, `s3:DeleteObject`, `DeleteBucket`. Turning on the analytics integration additionally needs `glue:CreateCatalog` and `glue:PassConnection`.

**UNVERIFIED:** this list was assembled from the tutorial and the commands the demo runs. It was not tested with a least-privilege role (the build used an administrator profile).

## Files

| File | What it does |
|---|---|
| `setup.sh` | One-command setup on real AWS (idempotent), ending with the active integration |
| `run.sh` | `--real-aws` live flow, `--reset`, `--emulator` (explains there is none) |
| `teardown.sh` | `--check`, default, `--all --yes`; tutorial cleanup order. Deletes only resources that carry the tag `demo=reinvent-2026-recap`; a same-named resource without the tag is reported as kept. `setup.sh` stops instead of reusing one. UNVERIFIED: `--check` was run; the delete path is written to the documented calls and was not run (agents can't delete in this setup) |
| `lib.sh` | Config, Data API `sqlx`/`sqlf`, Athena helper, integration helpers |
| `sql/`, `athena/queries.sql` | The source table and live insert; the Athena queries |
| `policy/table-bucket-policy.json.tmpl`, `athena/s3tablescatalog.json` | Bucket policy template; template for the account-wide catalog |
| `config.example.yaml` | Every setting, defaults shown |
| `tests/run-tests.sh` | Offline checks (syntax, data-rule order, policy shape, tags, teardown order, ownership checks, security group, no account ID) |

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
