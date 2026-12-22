# R035 Amazon Athena powered by DuckDB: demo script

**Length:** 7 minutes live (5 minutes setup beforehand)   **Audience:** data engineers, analytics developers   **Format:** live demo

## The point (say this first)

Athena now has a second SQL engine, DuckDB, in public preview. You choose it per workgroup or per query, and in the next few minutes you will see the same query run on both engines, with the engine, time and data scanned reported by the service.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Region in the preview | `aws athena list-engine-versions --region us-east-1` | `DuckDB` in the list |
| AWS CLI new enough | `aws athena start-query-execution help \| grep engine-version` | A match (CLI from 1 Dec 2026 or later) |
| Docker (only for `--emulator`) | `docker info` | Server section prints |

### Setup (do this 5 minutes before)

1. `cp config.example.yaml config.yaml` (optional).
2. `./run.sh --real-aws`. The first run builds the dataset and takes about 1 minute longer. It should end with `PASS Both engines returned identical rows`.
3. Open one terminal in this folder (large font) and the Athena console query editor on workgroup `r035-v3`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Frame | "Same SQL, two engines, one account." | | |
| 0:30 | Engines | "Athena lists DuckDB next to engine version 3." | `aws athena list-engine-versions --region us-east-1 --query 'EngineVersions[].SelectedEngineVersion'` | `Athena engine version 3`, `DuckDB`, ... |
| 1:30 | Workgroup | "A DuckDB workgroup is one setting." | `aws athena get-work-group --region us-east-1 --work-group r035-duckdb --query WorkGroup.Configuration.EngineVersion` | `EffectiveEngineVersion: DuckDB` |
| 2:30 | Override | "Or one flag on one query." | `aws athena start-query-execution --region us-east-1 --work-group r035-v3 --engine-version DuckDB --query-string "SELECT 1"` | A query execution ID |
| 3:00 | Compare | "Now the real comparison on 20 million rows." | `./run.sh --real-aws --yes` (you confirmed the account in prep) | The table below |
| 5:00 | Read it | Point at `EffectiveEngineVersion` rows, times, bytes scanned, equal checksums | | Both engines scan 330496011 bytes; DuckDB 2.2 s, v3 3.3 to 4.3 s in the verified run; identical checksums |
| 6:00 | Close | Use cases below | | |

Expected table (your times will differ):

```
run  engine                       total_ms  engine_ms  bytes_scanned   checksum
1    Athena engine version 3          4336       3843      330496011  436632105
1    DuckDB                           2161       1970      330496011  436632105
2    Athena engine version 3          3335       3153      330496011  436632105
2    DuckDB                           2158       1909      330496011  436632105
```

## Talking points

* Same Parquet in S3, same Glue table, no data movement. You change the engine, not the data.
* Billing differs: engine version 3 per TB scanned, DuckDB per millisecond of compute. Check the pricing page for your workload.
* Use cases, for example: a dashboard that runs the same summary query a thousand times a day, an analyst joining a local CSV with S3 data from a laptop DuckDB session (the Athena extension), or a team trying DuckDB on one slow query before moving a workgroup.
* Things to plan for: public preview (not for production), five Regions, SQL is not translated between engines, and the override needs a workgroup that does not enforce its settings.

## Reset between runs

Nothing to reset: `./run.sh --real-aws` reuses the table. For a clean start run `./teardown.sh`.

## Teardown (after the event)

`./teardown.sh`. It deletes both workgroups, the Glue table and database, and the bucket, then prints what is left. Leaving it costs cents per month in S3. `./teardown.sh --check` only lists what exists; `./teardown.sh --all --yes` removes every mode (real AWS, local files, Emulator) without prompts.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Unknown options: --engine-version` | AWS CLI older than 1 Dec 2026 | Update the AWS CLI v2 |
| `EngineVersion is not supported for StartQueryExecution` | Region not in the preview | Use us-east-1, us-east-2, us-west-2, eu-west-1 or ap-northeast-1 |
| `not supported for workgroups that enforce workgroup configuration` | Override with enforced settings | Create the workgroup with `EnforceWorkGroupConfiguration=false` |
| `SLR_CREATION_ACCESS_DENIED` | No permission for the service-linked role | `aws iam create-service-linked-role --aws-service-name ops.athena.amazonaws.com` |
| DuckDB query fails on a syntax error | Dialect difference | Keep the query portable |

## Questions you may get

* Does Athena translate my SQL? No. Use portable SQL or the migration agent (docs: duckdb-migration-agent).
* Can I use DuckDB locally against Athena? Yes, with the Athena extension (`duckdb_attach.sql`); it needs DuckDB v2.x and is not yet verified.
* Is it production ready? It is a public preview.
