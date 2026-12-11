# R048 prompts for the Kiro CLI with the AWS Greenlight power

Type these into `kiro-cli chat`, started in the project folder that `./setup.sh` prints
(`~/.cache/sample-reinvent-recap-2026/r048/greenlight-project`). That folder holds `docs/sop.md`;
Greenlight reads local files only from inside it and saves its work in `.greenlight/` there.

Never start Kiro with `--trust-all-tools` and never run `/tools trust-all`. With either, Kiro runs
Greenlight's approve and apply commands without asking you. Add the `permissions.yaml` rule that
`./setup.sh` prints so Kiro always asks before them.

Commands in quotes are the exact phrases from the Greenlight guide
["Add your first policies to an AI agent"](https://docs.aws.amazon.com/greenlight/latest/userguide/getting-started.html).

## Step 4: generate suggested policies (about 10 minutes)

One message, so Greenlight asks only for what is missing. Replace `YOUR_PROFILE`:

```
generate policies for gateway r048-refund-gateway in us-west-2 from its logs of the past day and ./docs/sop.md, with profile YOUR_PROFILE
```

Or the short form, then answer its numbered questions (account, **AgentCore Gateway**, the
`r048-refund-gateway-...` gateway, past tool calls and documents, `docs/sop.md`, 1 day, and let it
create the test results bucket):

```
govern my agent
```

If it asks which AgentCore Runtime runs the agent, choose **Skip**. The Rust agent runs on your laptop.

## Clarifications page (browser)

Read each item. Expect the agent's-word item for `approved_by`: the gateway can check that a
manager is named, not that the manager really approved. Choose **Trust the agent** for this demo.
When every item is settled, reply with only:

```
Approve all
```

## Decisions page (browser)

For a scenario like "a 500 USD refund with no approved_by", choose **Deny it**. To change answers:

```
decide
```

## Check the proposal before approving

```
check: can the agent ever issue a refund over 100 USD without a manager's approval?
what happens if the agent refunds $500 to order A-1002 with no approval?
what happens if the agent refunds $50 to order A-1001 with no approval?
```

Expected: the first is **Verified**, the second **Denied at call 1**, the third **Allowed**.

## Step 5: approve (HUMAN ONLY)

```
approve
```

Kiro asks before it runs `scripts/run project.approval approve`. Read the report's four tabs
(Overview, Policies, Properties, Requirements), then choose **Approve** by its number. If it asks
about rounding at the 100 USD limit, choose **Keep the cap**. This saves version 1; nothing is on
the gateway yet.

## Step 6: turn the policies on (HUMAN ONLY)

```
enforce it in log only
```

Choose **Log only (Recommended)**. Kiro asks before `scripts/run agentcore.deploy apply`. Then, in
another terminal, run `./run.sh --direct`, and back in Kiro:

```
what would it have denied?
```

It should list the 500 USD call. Then:

```
promote
```

Choose **Enforce**. The stack deploys the engine in LOG_ONLY mode, so Greenlight also offers to
switch the engine to enforce; accept it. Skip the stack check (permissions and network): there is
no Runtime. Then run `./run.sh` and `./verify.sh`, and in Kiro:

```
what did it deny?
```

## Clean up (before ./teardown.sh)

```
remove my policies from the gateway
```
