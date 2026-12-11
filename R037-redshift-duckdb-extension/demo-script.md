# R037 Amazon Redshift extension for DuckDB: demo script

**Length:** 5 minutes live (about 5 minutes setup beforehand)   **Audience:** data engineers, developers, data scientists   **Format:** live demo, booth, workshop

## The point (say this first)

DuckDB on your laptop can now hand a query to Amazon Redshift and get the answer back as a local table. You'll see one SQL statement join a warehouse table with a CSV that only exists on this laptop, then write the result to Parquet, with no export or reload step.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Region | `grep region config.yaml` (or the default) | `us-east-1` (any `aws`-partition Region works) |
| Redshift Serverless quota | `aws redshift-serverless list-workgroups --region us-east-1` | Runs without error |
| Python 3 and AWS CLI v2 | `python3 --version`, `aws --version` | 3.9+ and `aws-cli/2.x` |
| Internet on port 5439 to AWS | venue Wi-Fi may block it; test with the dry run | The dry run finishes |
| Docker (only for `--emulator` rehearsal) | `docker info` | Server section prints, and you are signed in |

### Setup (do this 10 minutes before, not on stage)

1. `cd R037-redshift-duckdb-extension && cp config.example.yaml config.yaml`
2. `./setup.sh --real-aws`. It ends with `PASS Workgroup r037-wg is ready at r037-wg.<account>.us-east-1.redshift-serverless.amazonaws.com and r037_sales is seeded.`
3. Dry run: `./run.sh --real-aws`. The first `ATTACH` takes about 90 seconds on a brand-new workgroup; it ends with `MATCH`. This also downloads the extension and warms the workgroup.
4. If the venue network changes your public IP, run `./teardown.sh` then `./setup.sh --real-aws` again (the security group allows only the IP you had at setup).

### Screen layout

One terminal, large font (at least 18 pt), about 160 columns wide so the joined table does not wrap. Optionally `data/local_regions.csv` open in an editor next to it.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "This CSV is only on my laptop: regions, managers, targets. The sales are in Redshift." | `cat data/local_regions.csv` | 5 regions with managers and targets |
| 0:30 | Run | "One DuckDB session. Watch each statement." | `./run.sh --real-aws --yes` (account checked in prep) | `DuckDB 2.0.1`, the repository with its two signing-key fingerprints, `redshift v1.1.0 True True` |
| 1:00 | Attach | "Attach the workgroup with my normal AWS sign-in. No database password anywhere." | (same run) | `ATTACH ... CREDENTIAL_PROVIDER aws_default_chain` then `IAMR:AWSReservedSSO_...  dev` |
| 1:45 | Query | "Redshift does the GROUP BY, so 4 rows cross the network, not the whole table." | (same run) | APAC 3218.75, EU 3232.89, LATAM 2797.75, NA 3425.74, about 0.7 s |
| 2:30 | The join | "Here's the point: one statement, warehouse on the left, my CSV on the right." | (same run) | LATAM 93.3 % of target at the top, NA 57.1 % at the bottom |
| 3:15 | Keep it | "Write it to Parquet, or keep it as a local table I can query offline." | (same run) | `rows_in_parquet 4, orders 24, revenue 12675.13`, then the local `regional_revenue` table |
| 4:00 | Params | "Values go in as bound parameters, never pasted into the SQL." | (same run) | `EU 3 1472.39` |
| 4:30 | Proof | "And the numbers match Redshift asked directly." | (same run) | `Redshift (Data API): regions=4 orders=24 revenue=12675.13`, `MATCH` |

## Talking points

* Your laptop is great until a scan or join outgrows it. Instead of moving to another engine, send that one query to Redshift from the same DuckDB session and keep working locally with the result.
* For example: a data scientist joins last quarter's warehouse revenue with a spreadsheet of sales targets from finance, in a notebook, without asking anyone for an export.
* For example: an analyst pulls an aggregate from Redshift, joins it with a local lookup file of region names, and writes Parquet for a dashboard, all in one script.
* For example: a developer checks a few rows of production warehouse data against a local test fixture before shipping a change.
* It signs in with IAM: your role becomes a database user like `IAMR:<role>`, so Redshift grants decide what you can see.
* Things to plan for: DuckDB v2.0.1 exactly; macOS, Linux and Windows Server 2022 (Windows 10/11 coming later); the endpoint must be reachable from the laptop, or use the express configuration, which needs no VPC at all.

## Reset between runs

Nothing to reset. `./run.sh --real-aws` overwrites `out/out.parquet` and replaces the local table each time. The workgroup costs nothing while idle.

## Teardown (after the event)

```bash
./teardown.sh
aws redshift-serverless list-workgroups --region us-east-1   # no r037-wg
```

`teardown.sh` deletes the workgroup, the namespace (no final snapshot), the security group and `out/`. Left up, the workgroup costs nothing for compute while idle, but its endpoint is publicly addressable from your IP, so remove it.

`./teardown.sh --check` only lists what exists. `./teardown.sh --all --yes` removes every mode (real AWS, the local venv and state, the Emulator) without prompts.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `ATTACH` hangs about 90 s, then fails | Your public IP changed, or the network blocks 5439 | `./teardown.sh && ./setup.sh --real-aws` on the current network, or use a hotspot |
| `Cannot attach rs: ... AWS_ENDPOINT_URL` | Emulator settings still in the shell | Open a new terminal, or `unset AWS_ENDPOINT_URL` |
| `no usable AWS credentials` | Signed out, or a role-assuming profile used through the default chain | `aws sso login` / `aws login`, or set `profile:` in `config.yaml` (uses `CREDENTIAL_PROVIDER profile`) |
| `Extension ... not found` or version mismatch | Wrong DuckDB version | The venv pins `duckdb==2.0.1`; delete `~/.cache/sample-reinvent-recap-2026/r037-venv` and rerun |
| Certificate error on macOS | No CA bundle found | `export SSL_CERT_FILE=/etc/ssl/cert.pem` |
| `Workgroup r037-wg is CREATING` | Setup still running | Wait a minute and rerun |

## Questions you may get

* **Does it copy my warehouse to the laptop?** No. Redshift runs the SQL and returns only the result rows, streamed in batches. Put filters and aggregation in the Redshift SQL. ([Querying](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-querying.html))
* **Do I need a driver?** No, the Amazon Redshift ODBC driver is built into the extension.
* **Passwords?** None. IAM only, through the default credential chain, a named profile or a DuckDB `aws` secret. ([Authentication](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-authentication.html))
* **Can I make it read-only?** Use a role whose Redshift database user has only `SELECT` grants; the handle itself can't be read-only.
* **Can I cancel a long query with Ctrl-C?** It keeps running on Redshift; cancel it with `pg_cancel_backend` from another session.
* **Is it open source?** Yes, Apache 2.0: [aws/duckdb-redshift](https://github.com/aws/duckdb-redshift).
