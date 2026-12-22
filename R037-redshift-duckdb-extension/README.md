# R037 Amazon Redshift extension for DuckDB: join a warehouse table with a CSV on your laptop

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r037-redshift-duckdb-extension.mp4"><img src="video/r037-redshift-duckdb-extension-poster.jpg" alt="Play the R037 video: Amazon Redshift extension for DuckDB: join a warehouse table with a CSV on your laptop (66 s, no sound)" width="480"></a></p>

**Video:** [r037-redshift-duckdb-extension.mp4](video/r037-redshift-duckdb-extension.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** the Amazon Redshift extension for DuckDB joins a Redshift Serverless query result with a CSV on the laptop in one SQL statement and writes the result to Parquet.
> * **Needs:** local mode: Python 3 (uv optional). Live AWS: AWS CLI v2, a signed-in AWS session, a default VPC, `curl` and `openssl`, macOS 11.7+ or Linux with glibc 2.34+. Emulator: Docker.
> * **Run:** `./run.sh --local` (no AWS; a local DuckDB table stands in for Redshift). Live AWS: `./run.sh --real-aws` (runs `./setup.sh --real-aws` first when no workgroup exists); Region defaults to us-east-1; override with `--region`.
> * **PASS looks like:** local: `PASS Local run done: .../out/out.parquet written (a local table stood in for Redshift).`; live: the run ends with `MATCH`.
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Modes](#modes), [Run it in 5 minutes](#run-it-in-5-minutes), [Cost](#cost), [Things to know](#things-to-know).

The Redshift extension for DuckDB runs Redshift SQL from a local DuckDB session and brings the result back as a DuckDB table. You install it from the AWS DuckDB extension repository, attach a Redshift Serverless workgroup, a provisioned cluster or the Redshift Serverless express configuration, and call `redshift_query('rs', '<Redshift SQL>')`. It signs in with IAM only (no database passwords) and ships with the Amazon Redshift ODBC driver built in, so there is nothing else to install. It is open source (Apache 2.0, [aws/duckdb-redshift](https://github.com/aws/duckdb-redshift)) and needs DuckDB v2.0.1.

## What the demo shows

In one DuckDB session on the laptop:

1. Register the AWS extension repository, `INSTALL` and `LOAD` the extension, and print its version (`v1.1.0` on 7 Dec 2026).
2. `ATTACH` a 4 RPU Redshift Serverless workgroup with the default AWS credential chain, then `SELECT current_user`: Redshift maps your IAM role to a database user.
3. `redshift_query` an aggregation that runs on Redshift, so only 4 rows cross the network.
4. **One statement** joins that warehouse result with `data/local_regions.csv`, a file that exists only on the laptop.
5. `COPY` the same join straight to `out/out.parquet`, and keep a local copy with `CREATE TABLE ... AS`.
6. Pass values safely with `params := [...]` (`$1`, `$2`) instead of pasting them into the SQL.
7. `verify.sh` compares the Parquet file with a pure-Redshift query through the Data API.

The "so what": one SQL statement joins a Redshift table with a file on your laptop. No export, no download and no reload.

## Modes

| Mode | Needs | What runs | Verified |
|---|---|---|---|
| `./run.sh --real-aws` | AWS sign-in, Docker not needed | Everything above, on a real workgroup that `setup.sh` creates (4 RPU, endpoint reachable only from your IP) | Yes, 7 Dec 2026, us-east-1 |
| `./run.sh --emulator` | Docker | Rehearses the setup: Redshift Serverless namespace and workgroup, Data API seed and aggregate. The join reads the Data API result instead of `redshift_query` | Partly: every Emulator call it makes was probed by hand and `setup.sh --emulator` created the namespace and workgroup; the full script run is not yet verified with Docker. Run it once before relying on it |
| `./run.sh --local` | Nothing (Python 3) | The same join and Parquet write, with a local DuckDB table standing in for the Redshift result | Yes |

Add `--then-teardown` to `--real-aws` to delete the workgroup as soon as the run finishes.

## Run it in 5 minutes

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R037-redshift-duckdb-extension
cp config.example.yaml config.yaml   # optional; every key has a default
aws sts get-caller-identity          # make sure you are signed in
./setup.sh --real-aws                # shows account, Region, CIDR and what it creates, asks, then about 2-4 minutes
./run.sh --real-aws                  # the demo (the first ATTACH waits while the workgroup resumes)
./teardown.sh                        # shows account and Region, asks, then deletes workgroup, namespace, SG, log groups
./teardown.sh --check                # read-only: lists what exists, deletes nothing
./teardown.sh --all --yes            # real AWS, plus the local venv and state, plus the Emulator
```

The first run creates a Python venv at `~/.cache/sample-reinvent-recap-2026/r037-venv` with the pinned `duckdb==2.0.1` from `requirements.txt`, and downloads the signed extension once.

## Real output (7 Dec 2026, us-east-1, trimmed)

```text
duckdb> CREATE OR REPLACE EXTENSION REPOSITORY aws.amazon.com;
repository_name  prefix                                       key_fingerprints
aws.amazon.com   https://downloads.aws.com/duckdb-extensions  ['sha256:57c7b512...', 'sha256:da32c168...']

duckdb> SELECT extension_name, extension_version, installed, loaded FROM duckdb_extensions() WHERE extension_name = 'redshift';
redshift        v1.1.0             True       True

duckdb> ATTACH '' AS rs (TYPE redshift, WORKGROUP 'r037-wg', ACCOUNT_ID '<account>', REGION 'us-east-1', DATABASE 'dev', CREDENTIAL_PROVIDER aws_default_chain);
[97137 ms]          <- the first connect waits while the new workgroup resumes; later calls take well under a second

duckdb> SELECT * FROM redshift_query('rs', 'SELECT current_user, current_database()');
IAMR:AWSReservedSSO_AdministratorAccess_<id>  dev

duckdb> SELECT w.region_code, r.region_name, r.manager, w.orders, w.revenue, r.target_usd, round(100 * w.revenue / r.target_usd, 1) AS pct_of_target
FROM redshift_query('rs', $$SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales GROUP BY region_code$$) AS w
JOIN read_csv('data/local_regions.csv') AS r USING (region_code)
ORDER BY pct_of_target DESC;
region_code  region_name    manager         orders  revenue  target_usd  pct_of_target
LATAM        Latin America  Sofia Mendes    6       2797.75  3000        93.3
APAC         Asia Pacific   Mei Tanaka      6       3218.75  4500        71.5
EU           Europe         Luca Ferrante   6       3232.89  5500        58.8
NA           North America  Dana Whitfield  6       3425.74  6000        57.1
[518 ms]

duckdb> SELECT count(*) AS rows_in_parquet, sum(orders) AS orders, sum(revenue) AS revenue FROM read_parquet('out/out.parquet');
4                24      12675.13

duckdb> SELECT * FROM redshift_query('rs', $$... WHERE sold_on >= $1::date AND region_code = $2 GROUP BY region_code$$, params := ['2026-11-01', 'EU']);
EU           3       1472.39
[757 ms]

Redshift (Data API): regions=4 orders=24 revenue=12675.13
out.parquet        : regions=4 orders=24 revenue=12675.13
MATCH
```

The whole real-AWS run (setup, demo, verify, teardown) took about 8 minutes. The workgroup existed for about 6 minutes.

## Cost

* Redshift Serverless bills compute per RPU-hour, per second, with a 60-second minimum, and nothing while idle. At 4 base RPU the [pricing page](https://aws.amazon.com/redshift/pricing/) says "as low as $1.50 per hour". One demo run keeps the workgroup busy for a few minutes: **well under $0.25**. Storage for 24 rows is a fraction of a cent.
* Accounts that have never used Redshift Serverless get a $300 credit (90 days) toward compute and storage.
* The express configuration (no workgroup at all) bills the same way, per RPU-second with a 60-second minimum, on a fixed 64 RPU base. See "Things to know".
* Idle cost of a workgroup left up is zero for compute, but delete it anyway: its endpoint is publicly addressable (locked to your IP).

## Permissions (least privilege)

To query (what the extension itself needs, from the [authentication docs](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-authentication.html)):

```json
{ "Effect": "Allow", "Action": "redshift-serverless:GetCredentials",
  "Resource": "arn:aws:redshift-serverless:us-east-1:<account>:workgroup/<workgroup-id>" }
```

To seed and verify through the Data API: `redshift-data:ExecuteStatement` and `redshift-serverless:GetCredentials` on the workgroup, plus `redshift-data:DescribeStatement` and `redshift-data:GetStatementResult` on `*`. To run `setup.sh` and `teardown.sh`: `redshift-serverless:CreateNamespace/CreateWorkgroup/GetNamespace/GetWorkgroup/ListWorkgroups/ListNamespaces/ListTagsForResource/DeleteWorkgroup/DeleteNamespace/TagResource`, `ec2:DescribeVpcs/DescribeSubnets/DescribeSecurityGroups/CreateSecurityGroup/AuthorizeSecurityGroupIngress/DeleteSecurityGroup/CreateTags`, `logs:CreateLogGroup/TagResource/PutRetentionPolicy/DescribeLogGroups/ListTagsLogGroup/DeleteLogGroup` on `/aws/redshift/r037-ns/*`, `sts:GetCallerIdentity`, and `iam:CreateServiceLinkedRole` the first time Redshift Serverless is used in the account. This was run with AdministratorAccess; the list above was not tested on a narrower role.

The Redshift Serverless `workgroup` and `namespace` resources support `aws:ResourceTag/${TagKey}`, so the delete and reuse actions can be limited to what this demo tagged:

```json
{ "Effect": "Allow",
  "Action": ["redshift-serverless:DeleteWorkgroup", "redshift-serverless:DeleteNamespace", "redshift-serverless:GetCredentials"],
  "Resource": ["arn:aws:redshift-serverless:us-east-1:123456789012:workgroup/*", "arn:aws:redshift-serverless:us-east-1:123456789012:namespace/*"],
  "Condition": { "StringEquals": { "aws:ResourceTag/demo": "reinvent-2026-recap" } } }
```

Data API statement results stay readable for 24 hours. The demo data is synthetic; a copy that queries real data should treat those results as sensitive.

Inside Redshift, the SQL runs with **every privilege of the mapped database user** (`IAMR:<role-name>`). A handle cannot be made read-only, so for shared or untrusted use, sign in as a role whose database user has only `SELECT` grants.

## How it is built

* `setup.sh` (shell + AWS CLI; there is no CDK or CloudFormation needed): a security group in the default VPC that allows TCP 5439 from **this machine's public IP /32 only** (`allowed_cidr` overrides it, and anything wider than a /24 is refused), a namespace with a random admin password that is never stored (the demo signs in with IAM), audit log exports (`userlog`, `connectionlog`, `useractivitylog`) to CloudWatch log groups `/aws/redshift/r037-ns/*` that setup creates first, tagged and kept 7 days (otherwise Redshift creates them with no expiry; this step was added after the 7 Dec run and has not been run against AWS yet), a 4 RPU publicly accessible workgroup, and the seed table `r037_sales` (24 rows) through the Data API. Everything is named `r037-*` and tagged `demo=reinvent-2026-recap`.
* `run.sh` drives `run_sql.py`, which runs the `sql/*.sql` files in one DuckDB session and prints every statement with its result and timing.
* `verify.sh` asks Redshift directly (Data API, no DuckDB) for region count, row count and revenue, and compares them with `out/out.parquet`.
* `teardown.sh` deletes the workgroup, then the namespace (no final snapshot), then the security group and the tagged audit log groups, and removes `out/` and the cached state. It is idempotent. It asks first unless you pass `--yes`, and it deletes only folders under `~/.cache/sample-reinvent-recap-2026` whose name contains `r037`, or `out/`.
* Setup reuses a security group from an earlier run only when its one ingress rule is TCP 5439 from your current CIDR; otherwise it stops and points you to `./teardown.sh`. Use `--profile`/`--region` or `config.yaml`; exported `PROFILE` or `REGION` variables are ignored.

## Emulator fit

**Partial: the setup rehearses on the Emulator, the extension does not.** Probed on AWS Emulator (port 9550) on 7 Dec 2026:

| Call | Result on the Emulator |
|---|---|
| `redshift-serverless create-namespace`, `create-workgroup --publicly-accessible`, `get-workgroup`, `list-*`, `delete-*` | OK (workgroup goes CREATING to AVAILABLE in seconds; endpoint address `0.0.0.0:5439`) |
| `redshift-serverless get-credentials` | OK (issues temporary credentials for `IAM:emulator`) |
| `redshift-data execute-statement`, `describe-statement`, `get-statement-result` | OK, with real SQL results (`CREATE TABLE`, `INSERT`, `GROUP BY` aggregate returned the right sums) |
| The extension's `ATTACH` | Not possible: the extension refuses `AWS_ENDPOINT_URL` and other endpoint overrides, accepts no `HOST`/`PORT`/IP options, and connects only to real `*.redshift-serverless.amazonaws.com` endpoints over verified TLS |

So `--emulator` runs the same `setup.sh` and seed through the Data API, then feeds the Data API result into the same DuckDB join. It proves the setup scripts and SQL; the extension step itself is real-AWS only.

## Things to know

* **DuckDB v2.0.1 exactly.** Each extension build targets one DuckDB version. After upgrading DuckDB, run `INSTALL redshift FROM aws.amazon.com` again.
* **Platforms:** macOS 11.7+ (Apple silicon or Intel), Linux with glibc 2.34+ and `libkeyutils.so.1`, and Windows Server 2022. Windows 10 and 11, musl Linux and DuckDB-WASM are not supported yet. On macOS the extension reads CA certificates from `SSL_CERT_FILE` or `/etc/ssl/cert.pem` (`run_sql.py` sets `SSL_CERT_FILE` to that file when it is unset).
* **VPC Block Public Access:** if it is turned on in the account, creating a publicly accessible workgroup is blocked, so `setup.sh` fails at `create-workgroup`. Run `./teardown.sh` to remove the namespace and security group it already made.
* **Network path:** the endpoint must be reachable from the laptop. A default-VPC workgroup needs `--publicly-accessible` and a security group rule for your IP; a private workgroup fails only after the resume wait. The **express configuration** avoids all of that: no VPC, no workgroup, attach with `ATTACH '' AS rs (TYPE redshift, CREDENTIAL_PROVIDER aws_default_chain, REGION 'us-east-1')`. It needs a one-time activation per account and Region, which this demo does not do because that is an account-level opt-in, and it reads data registered in the Glue Data Catalog or through federated permissions, not tables in a workgroup. See [R036] for the express configuration.
* **First connect after create or idle** waits while the workgroup resumes (97 s on a brand-new workgroup in this run). Warm calls took 0.3-0.8 s.
* **Statements cannot be cancelled from DuckDB** and there is no statement timeout; keep live queries small. Put filters and aggregation in the Redshift SQL, because a DuckDB-side `LIMIT` or `WHERE` applies after the rows arrive.
* **One `redshift_query` per handle per DuckDB statement**, no catalog browsing (`rs.schema.table` is refused), and no `?` in the SQL text (use `$1`, `$2` and `params`).
* The extension refuses to connect while `AWS_ENDPOINT_URL` is set, so `leave_emulator_env` runs before every real-AWS step.

## Files

| File | What it does |
|---|---|
| `run.sh` | `--local`, `--emulator`, `--real-aws` (with `--then-teardown`) |
| `setup.sh` | Namespace, workgroup, IP-locked security group, seed data |
| `teardown.sh` | Removes everything; idempotent; `--emulator --stop-emulator` for the rehearsal |
| `verify.sh`, `verify_compare.py` | Parquet vs pure-Redshift totals |
| `run_sql.py` | Runs the SQL files in one DuckDB session and prints each step |
| `lib.sh` | Config, AWS CLI wrapper, Data API helper, venv bootstrap |
| `sql/01_install.sql` ... `sql/04_params.sql` | The demo steps, in order |
| `sql/seed.sql` | The warehouse table (24 rows) |
| `sql/local/stand_in.sql`, `sql/emulator/join.sql` | The join for `--local` and `--emulator` |
| `data/local_regions.csv` | The laptop-only file |
| `config.example.yaml`, `requirements.txt` | Defaults; pinned `duckdb==2.0.1` |
| `demo-script.md` | Presenter guide |
| `tests/run-tests.sh` | Offline checks |

## Tests

```bash
tests/run-tests.sh
```

Offline: `bash -n` on every script, unit tests for the SQL splitter, placeholder rendering, the exact `ATTACH` statement shape and Data API result parsing, the security-group CIDR guard, and the config defaults. Ends with `All checks passed.`

## Sources

* [Redshift extension for DuckDB](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-extension.html), [Installing](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-install.html), [Authentication](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-authentication.html), [Attaching](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-attaching.html), [Querying](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-querying.html), [Security and limitations](https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-security.html)
* [Redshift Serverless compute capacity](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-capacity.html), [How the express configuration differs](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-differences.html), [Amazon Redshift pricing](https://aws.amazon.com/redshift/pricing/)

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
