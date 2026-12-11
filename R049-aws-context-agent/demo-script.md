# R049 AWS Context: demo script

**Length:** 7 minutes live (about 15 minutes setup beforehand)   **Audience:** data engineers, architects, agent developers   **Format:** live demo or booth

## The point (say this first)

AWS Context gives agents your company's own meaning for business terms, through an MCP server AWS hosts. Two agents get the same question and the same tables. The one with AWS Context uses the finance team's definitions, gets the number pandas gets, and names the document it used. The other one guesses, and its number is off by thousands.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Region with AWS Context | `echo $AWS_REGION` | `us-east-1`, `us-west-2` or `eu-west-1` |
| Bedrock model access | `aws bedrock list-inference-profiles --query "inferenceProfileSummaries[].inferenceProfileId" --output text \| tr '\t' '\n' \| grep haiku` | The ID you set in `MODEL_ID` is listed |
| Tools | `uv --version`, `aws --version` | uv 0.9+, AWS CLI v2 |

No Docker. The AWS Emulator isn't used.

### Setup (do this 15 minutes before, not on stage)

1. `cd R049-aws-context-agent && export AWS_PROFILE=YOUR_PROFILE AWS_REGION=YOUR_AWS_REGION`
2. `tests/run-tests.sh` ends with `All checks passed.`
3. `./setup.sh --yes`. It ends with `Agent Context ID: ac-...` and `PASS Setup done.` The graph build is the slow part; setup prints a "still cooking" line every 30 to 60 seconds.
4. Dry run: `./run.sh`. It prints the role the agents run as and asks first (answer `y`; use a read-only role). It takes about 1 to 2 minutes and ends with the pandas line and both answers.
5. To get the same numbers every time, set `as_of_date: 2026-12-08` in `config.yaml`.

### Screen layout

One terminal at 16 pt or larger, at least 125 columns wide (the answers print side by side). A second tab with `docs/metric_definitions.md` open.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Ask three people what 'active customer' means and you get four answers. Ask an agent and it picks one silently." | | |
| 0:45 | The definitions | "This is what finance wrote down. Fiscal year starts in February. Active means bought in the last 90 days. Net takes out refunds and tax." | open `docs/metric_definitions.md` | The three sections |
| 1:45 | The setup | "This doc is in S3 behind a Bedrock knowledge base. The tables are in Glue. AWS Context built one graph from both." | `cat .r049-state/state.json` | The Agent Context ID |
| 2:30 | Ask both | "Same question, same tables. A has SQL. B has SQL plus the AWS Context MCP tools." | `./run.sh --yes` | `Agent A ... thinking...`, then B |
| 4:30 | The click | "A chose July to September and kept the tax. B chose August to October, because the doc says so, and it tells you where it read that." | | Left column ANSWER differs; right column has `SOURCES: docs/metric_definitions.md` |
| 5:30 | The proof | "pandas, same CSVs, same three rules. B matches to the cent." | `./verify.sh --yes` | `PASS Agent B matched pandas ...` |
| 6:30 | Land small | "The data never left S3. Context indexed the meaning and queried the table where it lives. Next time finance changes a definition, they edit one file." | | |

## Talking points

* The definition lives in one document, not in every agent's prompt. Change the doc, sync the knowledge base, and every agent on that Agent Context picks it up.
* AWS Context doesn't copy your data. It indexes metadata and documents and queries the source when it needs rows.
* It is identity-aware: each call runs with the signer's permissions. This demo uses caller credentials, so a narrower role sees less.
* GA in N. Virginia, Oregon and Ireland. Building graphs from Glue tables is free; agent work is billed in agent units.
* Now you try: change the fiscal year start in the doc to 1 March, rerun `./setup.sh` (it re-syncs the knowledge base), and see whether B follows.

## Reset between runs

Nothing to reset. `./run.sh` only reads. Each run asks the model again, so A's wording and number change between runs; B's number should stay put.

## Teardown (after the event)

`./teardown.sh --yes`. It ends with `Nothing left.` The knowledge base delete takes the longest (about 10 to 15 minutes). If you leave it running, the cost is S3 cents and a fraction of a cent of graph storage per month, plus agent units when you ask.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `AccessDeniedException: AWS Context is not enabled for this account` on the first call | First use in the account | Wait a minute and run `./setup.sh` again. It resumes |
| `ValidationException ... Custom ontologies are supported only on Bedrock Knowledge Base connections` | Built-in ontology passed by bare ID | The code passes ARNs; if you edited it, use `arn:aws:context:<region>::ontology/data` |
| Setup times out waiting for the graph | Build still running | Raise `wait_minutes` in `config.yaml` and rerun `./setup.sh` |
| B says ANSWER but no SOURCES line | The model skipped the instruction | Rerun `./run.sh`; try a larger model with `MODEL_ID` |
| `ConflictException` on teardown | Agent Context still updating | Teardown waits for it; just rerun `./teardown.sh` |
| MCP connection timeout | Credentials expired | Sign in again; the MCP client signs with the same profile |

## Questions you may get

* Does it work with Kiro, Claude Code or AWS Quick? Yes, any MCP client. See [Connect an MCP client](https://docs.aws.amazon.com/context/latest/userguide/connect-an-mcp-client.html).
* Where do the tool names come from? The server names them `context___Operation`. B is limited to `AgenticRetrieve` and `SearchAgentContext`. See [The AWS Context MCP server](https://docs.aws.amazon.com/context/latest/userguide/mcp-server.html).
* What does it cost? See the Cost section in the README and the [pricing page](https://aws.amazon.com/data/context/pricing/).
