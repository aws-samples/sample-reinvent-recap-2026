# R067 Aurora PostgreSQL to S3 Tables integration (preview): demo script

**Length:** 8 minutes live (about 20 minutes setup beforehand; do it the day before)   **Audience:** data engineers, app developers, analytics platform teams   **Format:** live demo / hands-on workshop

## The point (say this first)

Aurora PostgreSQL can now keep an Apache Iceberg table in S3 Tables in sync with one of its tables, with one integration and no pipeline. You will insert a row in PostgreSQL and, a few minutes later, query it in Athena, with the `ssn` column never leaving the database.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Region | `aws configure get region` or `config.yaml` | `us-east-1` (the tutorial's Region; the script sets it itself) |
| Preview access | `aws rds describe-integrations --region us-east-1` | `{"Integrations": [...]}` and no error |
| Account setting on | `aws glue get-catalog --catalog-id s3tablescatalog --region us-east-1` | A catalog is returned. If it says `Catalog not found`, turn on "Integration with AWS analytics services" (README, "Before you run it") |
| Tools | `aws --version`, `python3 --version` | AWS CLI v2 recent enough to have `rds create-integration` and `s3tables` |

No Docker and no `psql` are needed, and there is no Emulator mode for this release.

### Setup (do this the day before, not on stage)

1. `cd R067-aurora-pg-s3-tables && ./setup.sh`. It takes about 20 minutes and ends with `PASS Integration r067-s3tables is active`.
2. Dry run: `./run.sh --real-aws`. It should end with `PASS Demo done.` Then `./run.sh --reset` so row 1001 is not there yet.
3. To save money overnight: `aws rds stop-db-cluster --region us-east-1 --db-cluster-identifier r067-cluster`. Start it again an hour before (`aws rds start-db-cluster --region us-east-1 ...`, or just run `./run.sh --reset`, which starts it).

### Screen layout

One terminal in the demo folder (large font) and one browser tab on the Athena console with the workgroup `r067-wg` selected. Optional: the RDS console, Integrations page, open on `r067-s3tables`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "This is a normal Aurora PostgreSQL cluster, private. Nothing else sits between it and the lake." | | |
| 0:30 | The source | "Three customers, and an `ssn` column." | `./run.sh --real-aws` (steps 1 and 2 print first) | The parameters `on`, 3 rows, columns `id, name, ssn, created_at` |
| 1:15 | The integration | "One integration, created with one command. It's already active." | (same run) | Integration ARN, `Status: active`, namespaces `demo_testdb integrations_metadata`, table `public_demo_customers` |
| 2:00 | Data rules | "The rules exclude `ssn` on every table." | `grep -n ExcludeColumns setup.sh` (or show the rules in the README) | The three rules, `ExcludeColumns: ["ssn"]` last |
| 2:45 | Athena | "Same three rows, in Iceberg, and no `ssn`." | (same run, step 3) | `row_count 3`, then rows with `id, name, created_at` |
| 3:30 | Live insert | "Now I insert a row in PostgreSQL." | (same run, step 4) | `inserted at HH:MM:SS: 1001 cdc_probe`, then `N s: not there yet` lines |
| 4:00 to 7:00 | Wait | Talk about the points below while it polls. | | `HH:MM:SS: 1001 cdc_probe` and `PASS Row 1001 reached the Iceberg table N s after the insert` |
| 7:00 | Status | "Per-table status says SYNCED." | (same run, step 5) | `public.demo_customers`, `SYNCED` |
| 7:45 | Close | "Use it for reports and dashboards on live app data, feeding a data lake, or handing analysts a copy without the sensitive columns." | | |

Everything above is one command, `./run.sh --real-aws`. If you prefer to drive it by hand, the queries are in `athena/queries.sql` and the insert is `sql/02-live-insert.sql`.

## Talking points

* The "so what": a row inserted in PostgreSQL appears in an Iceberg table queried by Athena minutes later, with `ssn` excluded, and nobody built a pipeline.
* Use cases: dashboards on live order data without querying the production database; a customer table for the analytics team minus phone numbers and ID numbers; keeping a data lake current without a nightly export job.
* Things to know: it is in public preview, so it is for learning and testing, not production. Source tables need a primary key. Updates and deletes are written as Iceberg equality deletes, which Athena, EMR and Redshift read. The first sync takes several minutes, so create the integration before the session. Athena needs the one-time account setting for analytics integration.

## Reset between runs

```bash
./run.sh --reset        # deletes id 1001 in PostgreSQL; the delete replicates to the Iceberg table
```

## Teardown (after the event)

```bash
./teardown.sh --check          # read-only: lists everything
./teardown.sh --all --yes      # integration, tables, namespaces, table bucket, Athena, instance, cluster, parameter group
```

Cost if left running: about USD 0.06 to 0.24 per hour for the cluster (about USD 1.5 to 6 per day). Stopped: storage only, cents a month; Aurora restarts a stopped cluster after 7 days. The account-wide analytics setting is free and is not removed by teardown.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `run.sh` stops after step 2 and prints "Integration of S3 table buckets with AWS analytics services is OFF" | The account-wide setting is off | Turn it on (S3 console, or the printed `aws glue create-catalog` command), then rerun |
| Athena says the catalog or table is not found | Setting just turned on, or wrong bucket name in the query | Wait a minute; the name is `"s3tablescatalog/r067-tables"."demo_testdb"."public_demo_customers"` |
| Row 1001 is not there after 5 minutes | Replication lag, or the cluster was stopped | `aws rds describe-integrations --region us-east-1` should say `active`; the status table (step 5) gives the reason. Keep waiting; the script waits up to 15 minutes |
| `SHOW rds.logical_replication` returns `off` | The reboot did not happen | `aws rds reboot-db-instance --region us-east-1 --db-instance-identifier r067-writer`, wait, rerun |
| `create-integration` fails | Parameters not on, table bucket policy missing, or an unsupported engine version | Troubleshooting page "I cannot create an integration with Amazon S3 Tables" |

## Questions you may get

* **Does it cost extra?** During the preview, ongoing replication is not charged; you pay for the initial export, Aurora I/O and storage, and S3 Tables storage and compaction. See the Aurora and S3 pricing pages.
* **Can I choose columns and tables?** Yes: data rules work at database, schema, table and column level, not row level.
* **Which engine versions?** Aurora PostgreSQL 16.4+, 17.4+ and 18.3+.
* **Where is the documentation?** Aurora User Guide, "Integration with Amazon S3 Tables" and the tutorial.
