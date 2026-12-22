# R035 Amazon Athena powered by DuckDB: one query, two engines

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r035-athena-duckdb.mp4"><img src="video/r035-athena-duckdb-poster.jpg" alt="Play the R035 video: Amazon Athena powered by DuckDB: one query, two engines (55 s, no sound)" width="480"></a></p>

**Video:** [r035-athena-duckdb.mp4](video/r035-athena-duckdb.mp4), 55 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** Amazon Athena runs the same aggregation over a 20 million row Parquet table on engine version 3 and on DuckDB, and a table prints each engine's time, bytes scanned and a matching result checksum.
> * **Needs:** AWS CLI v2 from a release dated 1 Dec 2026 or later (has `--engine-version`), a signed-in AWS session; Docker and a started Emulator only for the `--emulator` rehearsal.
> * **Get it:** `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git`, then `cd sample-reinvent-recap-2026/R035-athena-duckdb`. Every command below runs from that folder.
> * **Run:** `./run.sh --real-aws` (about 1 minute of setup, then the comparison). Region defaults to us-east-1; override with `--region` or `region` in `config.yaml` (the script does not read `AWS_REGION`). Wiring rehearsal only: `./run.sh --emulator`.
> * **PASS looks like:** `PASS Both engines returned identical rows`.
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Modes](#modes), [Run it in 5 minutes](#run-it-in-5-minutes), [Cost](#cost), [Emulator](#emulator).

Amazon Athena can now run SQL on DuckDB (public preview) as well as on Athena engine version 3 (Trino). You pick the engine for a whole workgroup (`EngineVersion.SelectedEngineVersion = DuckDB`) or for one query (`--engine-version DuckDB`). DuckDB queries are billed for the compute they use (per millisecond, per DPU-hour); engine version 3 is billed per TB scanned.

**What the demo shows:** Athena builds a 20 million row Parquet table in S3 (about 330 MB), then the same aggregation runs on both engines from one engine version 3 workgroup. A table prints the engine that ran each query (`EffectiveEngineVersion`), the time the service reports, the bytes scanned and a checksum of the result rows, so you see the same answer from two engines.

## Modes

| Mode | Command | What it does | Verified |
|---|---|---|---|
| Real AWS | `./run.sh --real-aws` | Creates bucket, two workgroups, Glue table, runs the comparison | Yes, on AWS |
| Emulator | `./run.sh --emulator` | Control-flow rehearsal of the workgroup engine setting and the per-query override | Not run: see "Emulator" |
| Local DuckDB attach | `duckdb -init duckdb_attach.sql` | Attaches the DuckDB workgroup from a local DuckDB v2.x and joins local data | Not run against AWS yet (DuckDB 2.0.1 is on PyPI) |

## Run it in 5 minutes

```bash
aws --version                      # must be a release from 1 Dec 2026 or later (has --engine-version)
cp config.example.yaml config.yaml # optional; defaults work in us-east-1
./run.sh --real-aws                # shows account, Region and what it creates, asks, then about 1 minute of setup
./teardown.sh                      # shows account and Region, asks, then removes everything (--yes skips the question)
./teardown.sh --check              # read-only: lists what exists, deletes nothing
./teardown.sh --all --yes          # real AWS, local files and the Emulator, no prompts
```

## Real output (us-east-1, 20 million rows, 330 MB Parquet)

```
run  engine                       total_ms  engine_ms  bytes_scanned   checksum
1    Athena engine version 3          4336       3843      330496011  436632105
1    DuckDB                           2161       1970      330496011  436632105
2    Athena engine version 3          3335       3153      330496011  436632105
2    DuckDB                           2158       1909      330496011  436632105
PASS Both engines returned identical rows
```

These are the numbers from one run on this dataset and query. Speed depends on the data shape and the query, so run it on data like yours. The query uses only portable SQL (`COUNT`, `SUM`, `AVG`, `COUNT(DISTINCT)`, `ORDER BY ... LIMIT`) because Athena does not translate SQL between engines; for example `approx_percentile` is Trino and `approx_quantile` is DuckDB.

## How it works

* `lib.sh`: names, the query, the dataset SQL, and helpers that poll `GetQueryExecution`.
* The table is created by Athena itself with `CREATE TABLE ... AS SELECT` over `sequence()` (`rand()` for the values), so nothing is uploaded from your machine.
* Engine v3 workgroup `r035-v3` is created with `EngineVersion.SelectedEngineVersion = "Athena engine version 3"`; the DuckDB run is `aws athena start-query-execution --work-group r035-v3 --engine-version DuckDB`. Use the strings `ListEngineVersions` returns (case-sensitive; `AUTO` is not accepted for a query override).
* Workgroup `r035-duckdb` is a DuckDB workgroup (`create-work-group --configuration '{"EngineVersion":{"SelectedEngineVersion":"DuckDB"}}'`); `GetWorkGroup` shows `EffectiveEngineVersion: DuckDB`. A workgroup without an engine setting uses automatic selection, which runs engine version 3 and never picks DuckDB.
* The override requires a workgroup that does not enforce its settings (`EnforceWorkGroupConfiguration=false`), no result reuse, and (first use only) permission to create the service-linked role `AWSServiceRoleForAmazonAthena`.

## Cost

Measured: about 7 query runs on 330 MB, so about 2.3 GB scanned on engine version 3 at USD 5 per TB, plus a few DuckDB queries billed per millisecond at USD 0.35 per DPU-hour (pricing page, preview). Total well under USD 0.05 per full run. Idle cost is S3 storage for 330 MB (cents per month) until you run `./teardown.sh`.

Limits that cap a mistake: `rows_millions` must be 1 to 40, the engine version 3 workgroup cancels any query that scans more than 10 GB (`BytesScannedCutoffPerQuery`; Athena does not enforce that cutoff for DuckDB queries), and the script stops a query after 600 seconds or on Ctrl-C.

The bucket the demo creates gets Block Public Access, a policy that denies requests without TLS, and a lifecycle rule that deletes `results/` after 1 day. Query results are written with SSE-S3. If you point `bucket_name` at an existing bucket, it keeps that bucket's own settings.

## Least-privilege permissions

`athena:CreateWorkGroup, DeleteWorkGroup, GetWorkGroup, ListWorkGroups, ListEngineVersions, StartQueryExecution, StopQueryExecution, GetQueryExecution, GetQueryResults, TagResource, ListTagsForResource`; `glue:CreateDatabase, GetDatabase, GetDatabases, GetTables, CreateTable, GetTable, DeleteTable, DeleteDatabase, GetPartitions`; `s3:CreateBucket, ListBucket, GetBucketLocation, GetBucketTagging, PutBucketTagging, PutBucketPublicAccessBlock, PutBucketPolicy, PutLifecycleConfiguration, GetObject, PutObject, DeleteObject, DeleteBucket, AbortMultipartUpload, ListBucketMultipartUploads, ListMultipartUploadParts, ListAllMyBuckets` (`ListAllMyBuckets` is for `teardown.sh --check`/`--all`); `iam:CreateServiceLinkedRole` (first DuckDB use in the account; or an admin runs `aws iam create-service-linked-role --aws-service-name ops.athena.amazonaws.com`).

Example scoping for the default names (replace `123456789012` and the Region):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": ["athena:*WorkGroup", "athena:*QueryExecution", "athena:GetQueryResults", "athena:TagResource", "athena:ListTagsForResource"],
     "Resource": "arn:aws:athena:us-east-1:123456789012:workgroup/r035-*"},
    {"Effect": "Allow", "Action": ["athena:ListWorkGroups", "athena:ListEngineVersions", "s3:ListAllMyBuckets", "glue:GetDatabases"], "Resource": "*"},
    {"Effect": "Allow", "Action": ["glue:CreateDatabase", "glue:GetDatabase", "glue:DeleteDatabase", "glue:GetTables", "glue:CreateTable", "glue:GetTable", "glue:DeleteTable", "glue:GetPartitions"],
     "Resource": ["arn:aws:glue:us-east-1:123456789012:catalog", "arn:aws:glue:us-east-1:123456789012:database/r035_demo", "arn:aws:glue:us-east-1:123456789012:table/r035_demo/*"]},
    {"Effect": "Allow", "Action": ["s3:CreateBucket", "s3:DeleteBucket", "s3:ListBucket", "s3:GetBucketLocation", "s3:GetBucketTagging", "s3:PutBucketTagging", "s3:PutBucketPublicAccessBlock", "s3:PutBucketPolicy", "s3:PutLifecycleConfiguration", "s3:ListBucketMultipartUploads",
                "s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"],
     "Resource": ["arn:aws:s3:::r035-athena-duckdb-*", "arn:aws:s3:::r035-athena-duckdb-*/*"]}
  ]
}
```

`StartQueryExecution` with DuckDB also needs `iam:CreateServiceLinkedRole` once per account, as above.

## Things to know

* DuckDB on Athena is a public preview in us-east-1, us-east-2, us-west-2, eu-west-1 and ap-northeast-1. Preview means not ready for production workloads.
* Access: account 123456789012 could use it with no sign-up (`list-engine-versions` returned `DuckDB`, and a `SELECT 1` override ran with `EffectiveEngineVersion: DuckDB`).
* Dialects differ, and Athena does not translate SQL, so keep demo queries portable (a migration agent exists for real workloads).
* Everything the demo creates is marked `demo=reinvent-2026-recap`: a tag on the bucket and both workgroups, a database property on the Glue database. `./teardown.sh` deletes only what carries the mark (and a table whose data folder is this demo's bucket), and `./run.sh` stops if a workgroup, database or bucket of the same name exists without it. Resources made by an earlier version of this demo have no mark on the bucket and database: tag them yourself (`aws s3api put-bucket-tagging`) or remove them by hand.
* The local attach step (`duckdb_attach.sql`) uses the documented statements and needs DuckDB v2.x (2.0.1 is on PyPI); it is not yet verified against AWS. Its Region, workgroup and database names are the `config.yaml` defaults: if you change `region` or `name_prefix`, edit the file to match.
* `name_prefix` is lowercase letters and digits only (no hyphen), because it is also part of the Glue database name `<prefix>_demo`.

## Emulator

Fidelity data: athena 518/534, CreateWorkGroup 33/33, StartQueryExecution 14/14. `./run.sh --emulator` is written to probe those calls (DuckDB workgroup creation, `GetWorkGroup`, per-query override) and print what comes back. It is not yet verified with Docker. Even when the calls are accepted, DuckDB and Glue-backed results are not real in an Emulator, so treat it as a wiring rehearsal only.

## Files

| File | Purpose |
|---|---|
| `run.sh` | `--real-aws` and `--emulator` modes |
| `lib.sh` | Config, SQL, polling helpers |
| `teardown.sh` | Deletes workgroups, Glue table and database, bucket; verifies |
| `duckdb_attach.sql` | Local DuckDB attach and join (not run against AWS yet) |
| `config.example.yaml` | Optional settings |
| `tests/run-tests.sh` | Offline checks |
| `demo-script.md` | Presenter guide |

## Tests

```bash
tests/run-tests.sh   # ends with "All checks passed."
```

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
