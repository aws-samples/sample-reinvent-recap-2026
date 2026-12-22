# R049 AWS Context: an agent that knows what "active customer" means

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

**Status: Verified in us-west-2 (8 December 2026).** `./verify.sh` printed `PASS`: Agent B answered 10,976.03, the same as the pandas check, and cited `docs/metric_definitions.md`. Agent A, without AWS Context, answered 16,887.05. `./teardown.sh` then deleted the Agent Context and everything else, and its sweep printed `Nothing left.` The AWS Emulator isn't used.

<p align="center"><a href="video/r049-aws-context-agent.mp4"><img src="video/r049-aws-context-agent-poster.jpg" alt="Play the R049 video: AWS Context: an agent that knows what &quot;active customer&quot; means (67 s, no sound)" width="480"></a></p>

**Video:** [r049-aws-context-agent.mp4](video/r049-aws-context-agent.mp4), 67 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Context: two Strands agents answer "What was net revenue from active customers last quarter?" over the same Athena tables; the one with the AWS Context MCP tools uses the company's own definitions, matches the pandas check and cites the definitions file.
> * **Needs:** uv, AWS CLI v2, a signed-in AWS session in us-east-1, us-west-2 or eu-west-1, Bedrock model access through an inference profile, and a read-only role to run the agents with.
> * **Run:** `./setup.sh` once (15 to 40 minutes, asks first), then `./run.sh` (live AWS, about 1 to 2 minutes, asks before the agents run). Region defaults to us-west-2; override with `export AWS_REGION=eu-west-1` or `region` in `config.yaml` (config wins; there is no `--region` flag). No Emulator mode; `tests/run-tests.sh` is the offline check.
> * **PASS looks like:** `./verify.sh` ends with `PASS Agent B matched pandas (10,976.03) and cited docs/metric_definitions.md; Agent A shown for comparison.` (the number depends on the date you run it).
> * **Teardown:** `./teardown.sh` removes what this demo created (this teardown has no `--check` flag); it ends with `PASS Nothing left.`
> * **More:** [Run it](#run-it-about-5-minutes-once-setup-is-done), [Cost](#cost), [Run the agents with a read-only role](#run-the-agents-with-a-read-only-role), [Teardown](#teardown)

Ask an agent "What was net revenue from active customers last quarter?" and it has to guess three things: which quarter, who counts as active, and what "net" takes out. Every company answers those differently. AWS Context (GA, 1 December 2026) builds an Agent Context, a graph of your business terms, tables and documents, and agents read it through a hosted MCP (Model Context Protocol, the standard way agents discover and call tools) server.

This demo asks two Strands agents the same question over the same Athena tables. Agent A has SQL only. Agent B also has the AWS Context MCP tools. The company's definitions live in one Markdown file, `docs/metric_definitions.md`. It sets a fiscal year starting 1 February, defines an active customer as one with a completed order in the 90 days up to today, excluding test accounts, and defines net revenue as gross minus refunds minus tax. Those choices differ from the common defaults on purpose, so a guess lands on a different number.

## Run it (about 5 minutes once setup is done)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R049-aws-context-agent
tests/run-tests.sh            # offline: bash -n, ruff, mypy --strict, pytest. Ends "All checks passed."
export AWS_PROFILE=YOUR_PROFILE AWS_REGION=YOUR_AWS_REGION   # us-east-1, us-west-2 or eu-west-1
export MODEL_ID=YOUR_MODEL    # optional; default us.anthropic.claude-haiku-5-5
./setup.sh                    # about 15 to 40 minutes; asks first; prints the Agent Context ID
./run.sh                      # shows the role the agents run as, asks, then both answers side by side
./verify.sh                   # the pass/fail check (add --yes to either to skip the question)
./teardown.sh                 # deletes everything and proves nothing is left
```

What `./verify.sh` printed on 8 December 2026 (trimmed):

```
==> Question: What was net revenue from active customers last quarter?  (today is 2026-12-08)
Agent A (SQL only)                                           | Agent B (SQL + AWS Context)
Last quarter is Q3 2026 (July 1 to September 30). I excluded | Net revenue from active customers in fiscal Q3 2026 (1
test accounts and cancelled orders, and I left out tax.      | August to 31 October 2026) was $10,976.03.
...                                                          | SOURCES: docs/metric_definitions.md (Finance analytics
ANSWER: 16887.05                                             | metric definitions); r049_shop.orders, r049_shop.customers
                                                             | ANSWER: 10976.03
   pandas check (docs/metric_definitions.md, fiscal quarter 2026-08-01 to 2026-10-31): 10,976.03
   Agent A answered 16,887.05; Agent B answered 10,976.03
   Agent B: 1 AWS Context tool call(s); doc named in a tool result: yes; doc cited in the answer: yes
PASS Agent B matched pandas (10,976.03) and cited docs/metric_definitions.md; Agent A shown for comparison.
```

Agent A picked the calendar quarter, so it was off before it wrote any SQL. The numbers depend on the date you run it: set `as_of_date` in `config.yaml` to pin "today" (the data covers January to early December 2026).

## How it works

| Step | Call | What matters |
|---|---|---|
| Data | `s3:PutObject`, `glue:CreateDatabase`, `glue:CreateTable`, `athena:CreateWorkGroup` | Two CSV tables in `r049_shop` (LazySimpleSerDe, header skipped) and the definitions doc under `docs/`. Bucket has Block Public Access on and a bucket policy that denies non-TLS requests. Query results are encrypted with SSE-S3 |
| Glue metadata | `glue:PutCatalogDiscovery Mode=OPTED_IN` | AWS Glue only sends catalog metadata to AWS Context when auto-discovery is on. This is an account-wide setting for the Region, not just for `r049_shop`. The setup prompt prints the current mode and names the change; setup records the old mode in `.r049-state/state.json` and teardown restores it (if that file is lost, set it back yourself) |
| Documents | `bedrock-agent:CreateKnowledgeBase` (`type MANAGED`, managed embeddings), `CreateDataSource` (`MANAGED_KNOWLEDGE_BASE_CONNECTOR`, S3, prefix `docs/`) | AWS Context reads documents only through a Bedrock managed knowledge base |
| Connections | `context:CreateConnection` twice | `GLUE_DATA_CATALOG` (catalog ARN, ingestion role assumed by Glue) and `BEDROCK_KNOWLEDGE_BASE` (KB ARN, ingestion role assumed by Bedrock). No `accessConfig`, so queries run with the caller's own credentials |
| Agent Context | `context:CreateAgentContext` | Glue mapping: Data ontology, path `database=r049_shop`. KB mapping: Business Process and Enterprise ontologies |
| Build | `bedrock-agent:StartIngestionJob`, then `context:ListChangeSets status=PUBLISHED` and `context:AgenticRetrieve` | The KB sync sends the doc to AWS Context. Setup waits for published change sets from both `DATA_SOURCE_INGESTION` and `DATA_SOURCE_EXTRACTION`, then until AgenticRetrieve explains net revenue. This took under 10 minutes after the sync |
| Ask | Strands `Agent` + `MCPClient` over `mcp-proxy-for-aws` | Endpoint `https://context-mcp.<region>.api.aws/mcp`, Streamable HTTP, SigV4 signing service `context-mcp`. B's prompt carries the `agentContextId`. B gets only `context___AgenticRetrieve` and `context___SearchAgentContext` |
| Check | pandas over the same CSVs | `src/r049/metrics.py` applies the doc's three definitions. PASS needs B within USD 1 of it, the doc named in B's answer, and at least one AWS Context tool call |

AWS Context leaves your data in the source systems. It indexes metadata and documents, and when an answer needs data it queries the source directly. It is identity-aware: every request is scoped to the caller's permissions. This demo uses caller credentials, so an agent signed in with a narrower role sees less.

There are no CloudFormation types for AWS Context (`describe-type` for `AWS::Context::AgentContext` and `AWS::Context::Connection` returned `TypeNotFoundException` in us-west-2 on 8 December 2026). So `src/r049/infra.py` creates everything with boto3 1.44.20, which has the `context` client. AWS CLI 2.33.6 has no `context` commands. A CDK app for the bucket and Glue tables alone would add a second toolchain and a second teardown for two resources, so the plan's `cdk/` folder was dropped.

Things learned at build time (us-west-2, 8 December 2026):

* Pass the built-in ontologies by ARN, `arn:aws:context:<region>::ontology/data`. The bare ID `data` on a Glue mapping returned `ValidationException: Custom ontologies are supported only on Bedrock Knowledge Base connections`. `GetOntology` with `data`, `enterprise` and `business-process` returns those ARNs, all `PUBLISHED`.
* `DeleteAgentContext` returns `ConflictException` while the context is `CREATING` or `UPDATING`. Teardown waits for `ACTIVE` first.
* The very first AWS Context call in this account returned `AccessDeniedException: AWS Context is not enabled for this account.` The same call worked a minute later with no change on our side.

## Prerequisites

* `uv` (Python 3.12+ is fetched for you), AWS CLI v2 for the credential check.
* A signed-in profile with the permissions below, in us-east-1, us-west-2 or eu-west-1 ([Supported Regions](https://docs.aws.amazon.com/context/latest/userguide/what-is-supported-regions.html)).
* Access to a Bedrock model through an inference profile. Check yours with `aws bedrock list-inference-profiles`. The default was verified live in us-west-2 on 8 December 2026. Never copy a model ID from a page; set `MODEL_ID`.
* Fewer than 20 Agent Contexts in the account (the per-account quota).

## Cost

* AWS Context: building and storing a graph from AWS Glue tables is free. Agentic operations cost USD 0.04 per agent unit, after a trial of 3,750 agent units in the first 30 days. Graph storage for documents costs USD 5 per GB-month; one small Markdown file is a fraction of a cent. ([AWS Context pricing](https://aws.amazon.com/data/context/pricing/), fetched 8 December 2026.)
* Bedrock: about 10 model calls per run with a small model, a few cents.
* Managed knowledge base, Athena (a few KB scanned), S3, Glue: cents or less.
* One full setup, verify and teardown is about USD 0.25 to 1. Nothing bills while idle except the graph storage and S3 cents, and teardown removes both.

## Least-privilege permissions

For the person running setup and teardown:

* AWS Context: `context:CreateConnection`, `GetConnection`, `ListConnections`, `DeleteConnection`, `CreateAgentContext`, `GetAgentContext`, `ListAgentContexts`, `DeleteAgentContext`, `ListChangeSets`, `GetOntology`, `TagResource`, `AgenticRetrieve`.
* `iam:CreateRole`, `GetRole`, `UpdateAssumeRolePolicy`, `PutRolePolicy`, `ListRolePolicies`, `DeleteRolePolicy`, `DeleteRole`, `TagRole` on `r049-*`, and `iam:PassRole` on `r049-*` (the Glue ingestion role is passed to `glue.amazonaws.com`, the KB roles to `bedrock.amazonaws.com`).
* `glue:GetCatalog`, `GetDatabase`, `GetDatabases`, `CreateDatabase`, `DeleteDatabase`, `CreateTable`, `UpdateTable`, `GetTable`, `DeleteTable`, `TagResource`; `aws-catalog:GetCatalogDiscovery`, `PutCatalogDiscovery`.
* `bedrock:CreateKnowledgeBase`, `GetKnowledgeBase`, `ListKnowledgeBases`, `DeleteKnowledgeBase`, `CreateDataSource`, `GetDataSource`, `ListDataSources`, `DeleteDataSource`, `StartIngestionJob`, `GetIngestionJob`, `TagResource`.
* `s3:CreateBucket`, `PutBucketPublicAccessBlock`, `PutBucketTagging`, `PutBucketPolicy`, `PutObject`, `ListBucket`, `ListBucketVersions`, `DeleteObject`, `DeleteObjectVersion`, `DeleteBucket` on `r049-ctx-*`; `s3:ListAllMyBuckets`.
* Setup and teardown read tags before they write or delete anything: `s3:GetBucketTagging`, `athena:ListTagsForResource`, `glue:GetTags`, `context:ListTagsForResource`, `bedrock:ListTagsForResource`.
* `athena:CreateWorkGroup`, `GetWorkGroup`, `UpdateWorkGroup` (re-applies the scan cutoff when the workgroup already exists), `DeleteWorkGroup`, `TagResource`.

For whoever runs the agents (caller credentials; use the read-only policy below, not an administrator profile): `context:AgenticRetrieve`, `context:SearchAgentContext` (and `context:ExecuteSql` if you add that tool) on the Agent Context ARN; `context-mcp:InvokeMcp` on `*` (allowed unless explicitly denied); `bedrock:InvokeModel` and `InvokeModelWithResponseStream` on the model; `athena:StartQueryExecution`, `GetQueryExecution`, `GetQueryResults`, `StopQueryExecution`, `GetWorkGroup` on `r049-wg`; `glue:GetDatabase`, `GetTable`, `GetPartitions` on `r049_shop`; `s3:GetObject`, `ListBucket` on the bucket, and `s3:PutObject` on `athena-results/`; `bedrock:Retrieve`, `GetDocumentContent`, `GetKnowledgeBase` on the knowledge base (AWS Context reads the document with the caller's identity; see [How access controls apply](https://docs.aws.amazon.com/context/latest/userguide/how-access-controls-apply-when-aws-context-queries-data.html)).

### Run the agents with a read-only role

The `athena_sql` tool runs SQL that a model writes, and it runs it with whichever credentials `run.sh` and `verify.sh` use. Both scripts print that role (account masked) and ask before they start; `--yes` skips the question. The guard does not check database names, so with an administrator profile a query such as `SELECT * FROM other_db.t` can read any table the profile can. Three layers limit the damage:

1. `src/r049/sqlguard.py` refuses anything that is not exactly one `SELECT` or `WITH` statement: DDL and DML words, a second statement after `;`, any `--` or `/* */` comment, backslashes, backticks, control characters, non-ASCII outside quotes and queries over 8,000 characters. It is a guard rail, not a sandbox, and `tests/test_logic.py` tries to get past it.
2. The `r049-wg` workgroup cancels any query that scans more than 100 MB (`BytesScannedCutoffPerQuery`, set by `setup.sh`; Athena's minimum is 10 MB). The demo tables are a few KB.
3. The role you run the agents with can only read. Use a separate profile for `./run.sh` and `./verify.sh` (leave `profile:` empty in `config.yaml`, then run `AWS_PROFILE=YOUR_RUNNER_PROFILE ./run.sh`) and attach this policy to it, with your Region, account, model ID, the Agent Context ID and the knowledge base ID (setup prints both) in place of the placeholders. It has no `glue:Create*`, `Update*` or `Delete*`, no `s3:DeleteObject`, no `iam:*`, and `s3:PutObject` only under `athena-results/`, so a statement that slips past layer 1 cannot create, drop or overwrite a table or write outside the results prefix.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["athena:StartQueryExecution", "athena:GetQueryExecution", "athena:GetQueryResults", "athena:StopQueryExecution", "athena:GetWorkGroup"],
      "Resource": "arn:aws:athena:REGION:ACCOUNT_ID:workgroup/r049-wg"
    },
    {
      "Effect": "Allow",
      "Action": ["glue:GetDatabase", "glue:GetTable", "glue:GetPartitions"],
      "Resource": [
        "arn:aws:glue:REGION:ACCOUNT_ID:catalog",
        "arn:aws:glue:REGION:ACCOUNT_ID:database/r049_shop",
        "arn:aws:glue:REGION:ACCOUNT_ID:table/r049_shop/*"
      ]
    },
    {
      "Effect": "Allow",
      "Action": ["s3:GetBucketLocation", "s3:ListBucket"],
      "Resource": "arn:aws:s3:::r049-ctx-ACCOUNT_ID-REGION"
    },
    {
      "Effect": "Allow",
      "Action": "s3:GetObject",
      "Resource": "arn:aws:s3:::r049-ctx-ACCOUNT_ID-REGION/*"
    },
    {
      "Effect": "Allow",
      "Action": "s3:PutObject",
      "Resource": "arn:aws:s3:::r049-ctx-ACCOUNT_ID-REGION/athena-results/*"
    },
    {
      "Effect": "Allow",
      "Action": ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"],
      "Resource": ["arn:aws:bedrock:*:ACCOUNT_ID:inference-profile/MODEL_ID", "arn:aws:bedrock:*::foundation-model/*"]
    },
    {
      "Effect": "Allow",
      "Action": ["context:AgenticRetrieve", "context:SearchAgentContext"],
      "Resource": "arn:aws:context:REGION:ACCOUNT_ID:agent-context/AGENT_CONTEXT_ID"
    },
    {
      "Effect": "Allow",
      "Action": "context-mcp:InvokeMcp",
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": ["bedrock:Retrieve", "bedrock:GetDocumentContent", "bedrock:GetKnowledgeBase"],
      "Resource": "arn:aws:bedrock:REGION:ACCOUNT_ID:knowledge-base/KB_ID"
    }
  ]
}
```

Residual risk: the role can still read every table in `r049_shop` and any object in the demo bucket, and it can write a result file under `athena-results/` (for example with `UNLOAD`, which layer 1 also refuses). Run the demo in a sandbox account. Validate the policy with `aws accessanalyzer validate-policy` before you rely on it.

The three service roles, built at runtime with your account and Region so no account ID is stored in a file:

* `r049-glue-ingest` (trusted by `glue.amazonaws.com`, conditions `aws:SourceAccount` and the catalog `aws:SourceArn`): `context:IngestAgentContext` limited by `context:SourceArn` to your catalog, and `glue:SendMetadata` on the catalog.
* `r049-kb-service` (trusted by `bedrock.amazonaws.com` for `knowledge-base/*` in your account): `s3:ListBucket` on the bucket and `s3:GetObject` on `docs/*` only.
* `r049-kb-ingest` (trusted by `bedrock.amazonaws.com` for this one knowledge base ARN): `context:IngestAgentContext` limited to that KB, and `bedrock:SendKnowledgeBaseEntities` on it.

## Teardown

Before it deletes anything, `./teardown.sh` checks that every resource it found by name carries the tag `demo=r049`, which setup puts on all of them. If one does not (for example you set `prefix` to a name another project uses), it stops with the list and deletes nothing. `./setup.sh` runs the same check before it writes anything, so it never adopts, retags or overwrites a same-named resource that it did not create.

`./teardown.sh` deletes, in order: the Agent Context (waits for not-found), both connections (`deletionMode=DELETE`), the knowledge base data source and the knowledge base (waits for not-found), the three IAM roles, the Athena workgroup, the Glue tables and database, every object version and the bucket. It then sets Glue auto-discovery back to the mode setup found. The knowledge base delete is the slow step: about 11 minutes on 8 December 2026. The sweep prints a `none:` line per resource type, by name or prefix, and fails if anything is left. The demo creates no log groups (no knowledge base log delivery is configured), no CloudFormation stacks and no compute.

## Sources (fetched 8 December 2026)

* [What is AWS Context](https://docs.aws.amazon.com/context/latest/userguide/what-is-service.html), [Key resources](https://docs.aws.amazon.com/context/latest/userguide/what-is-key-resources.html), [Built-in ontologies](https://docs.aws.amazon.com/context/latest/userguide/ontology-built-in.html), [What a data mapping is](https://docs.aws.amazon.com/context/latest/userguide/what-a-data-mapping-is.html)
* [AWS Glue tables and S3 tables](https://docs.aws.amazon.com/context/latest/userguide/glue-data-catalog-source.html) (ingestion role, caller credentials), [Connect a managed knowledge base](https://docs.aws.amazon.com/context/latest/userguide/unstructured-connect-kb.html)
* [The AWS Context MCP server](https://docs.aws.amazon.com/context/latest/userguide/mcp-server.html), [Authentication and identity for MCP](https://docs.aws.amazon.com/context/latest/userguide/authentication-and-identity-for-mcp.html), [Connect an MCP client](https://docs.aws.amazon.com/context/latest/userguide/connect-an-mcp-client.html)
* [Enabling auto-discovery in AWS Glue Data Catalog](https://docs.aws.amazon.com/glue/latest/dg/catalog-auto-discovery.html), [Create a managed knowledge base](https://docs.aws.amazon.com/bedrock/latest/userguide/kb-managed-create.html), [Amazon S3 data source](https://docs.aws.amazon.com/bedrock/latest/userguide/kb-managed-ds-s3.html), [Managed KB service role](https://docs.aws.amazon.com/bedrock/latest/userguide/kb-managed-permissions.html)
* API names and shapes: the botocore model in boto3 1.44.20 (newest on PyPI on 8 December 2026).

## UNVERIFIED

* `pathSegments` level name `database` for a Glue mapping: accepted by `CreateAgentContext` and the run worked, but no doc page lists the exact level strings. Source: [Create a data mapping](https://docs.aws.amazon.com/context/latest/userguide/create-a-data-mapping.html), fetched 8 December 2026.
* The managed knowledge base service role keeps `bedrock:ListFoundationModels` and `ListCustomModels` from the doc example. Whether managed embeddings need them is not stated. Source: [Managed KB service role](https://docs.aws.amazon.com/bedrock/latest/userguide/kb-managed-permissions.html), fetched 8 December 2026.
* Agent units used per run: not measured; the cost range above is an estimate from the pricing page.
* The Glue ingestion role's trust (`aws:SourceArn`) and its `context:IngestAgentContext` condition cover the whole Glue catalog (`catalog` and `catalog/*`), and the Glue connection's scope selector is the whole Glue service; only the Agent Context mapping narrows to `r049_shop`. A database-scoped ARN or selector has not been tested, so it is not used here.
* Graph build time: under 10 minutes here for 2 tables and 1 document (not timed precisely); larger sources take longer.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
