# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Two Strands agents, one question. A has SQL only. B also has the AWS Context MCP tools."""

from __future__ import annotations

import textwrap
import time
from collections.abc import Sequence
from itertools import zip_longest
from typing import cast

from mcp_proxy_for_aws.client import aws_iam_streamablehttp_client
from strands import Agent, tool
from strands.models.bedrock import BedrockModel
from strands.tools.decorator import DecoratedFunctionTool
from strands.tools.mcp import MCPClient, MCPTransport
from strands.types.content import Message

from r049.awsapi import Aws, Caller, items, text
from r049.config import HERE, Settings
from r049.infra import load_state
from r049.metrics import expected, load_frames
from r049.sqlguard import SqlRefusedError, require_read_only
from r049.verdict import DOC_NAME, AgentRun, RunRecord, cites_doc, parse_answer

QUESTION = "What was net revenue from active customers last quarter?"
# Least privilege: Agent B sees only these two read tools from the AWS Context MCP server. Keep the
# filter when you copy this; the server offers more (for example ExecuteSql).
CONTEXT_TOOLS = ["context___AgenticRetrieve", "context___SearchAgentContext"]
MAX_ROWS = 60
QUERY_TIMEOUT_S = 120  # the demo queries finish in seconds; stop anything that does not
MAX_TURNS = 15  # model calls per agent; a looping agent stops here instead of billing on

COMMON = """You are a data analyst at Kaer Morhen Potion Supply. Today is {today}.
Data lives in Amazon Athena, database r049_shop:
  orders(order_id, customer_id, order_date date, status, gross_amount double,
         tax_amount double, refund_amount double)
  customers(customer_id, customer_name, city, is_test_account boolean)
Use the athena_sql tool to run SQL. Keep the explanation short (under 120 words).
End with one line exactly like: ANSWER: 12345.67 (US dollars, two decimals, no other text)."""

WITH_CONTEXT = """
Before you write any SQL, call context___AgenticRetrieve with agentContextId "{ctx}" and ask how
the company defines every business term in the question (for example "active customer",
"net revenue" and "last quarter"). Follow those definitions exactly, even where they differ from
common usage. Just before the ANSWER line, add one line starting with "SOURCES:" that names the
document file and the tables your answer relies on."""


def make_athena_tool(aws: Caller, s: Settings) -> DecoratedFunctionTool[[str], str]:
    """The SQL tool both agents share. `require_read_only` refuses anything but one SELECT/WITH query."""

    @tool
    def athena_sql(sql: str) -> str:
        """Run one Athena SQL query on database r049_shop and return up to 60 rows as CSV.

        Args:
            sql: A single SELECT or WITH statement (Presto/Trino SQL), no comments.
        """
        try:
            query = require_read_only(sql)
        except SqlRefusedError as exc:
            return str(exc)
        qid = text(
            aws.call(
                "athena",
                "start_query_execution",
                QueryString=query,
                WorkGroup=s.workgroup,
                QueryExecutionContext={"Database": s.glue_database},
            ),
            "QueryExecutionId",
        )
        deadline = time.monotonic() + QUERY_TIMEOUT_S
        while True:
            q = aws.call("athena", "get_query_execution", QueryExecutionId=qid)
            state = text(q, "QueryExecution", "Status", "State")
            if state in ("SUCCEEDED", "FAILED", "CANCELLED"):
                break
            if time.monotonic() > deadline:
                aws.call("athena", "stop_query_execution", QueryExecutionId=qid)
                return f"Query stopped: still {state or 'unknown'} after {QUERY_TIMEOUT_S} s"
            time.sleep(1)
        if state != "SUCCEEDED":
            return f"Query {state}: {text(q, 'QueryExecution', 'Status', 'StateChangeReason')}"
        result = aws.call("athena", "get_query_results", QueryExecutionId=qid, MaxResults=MAX_ROWS)
        rows = items(result.get("ResultSet"), "Rows")
        lines = [",".join(text(c, "VarCharValue") for c in items(r, "Data")) for r in rows]
        return "\n".join(lines) or "(no rows)"

    return athena_sql


def tool_activity(messages: Sequence[Message]) -> tuple[int, bool]:
    """How many AWS Context tool calls the agent made, and whether any result named the doc."""
    calls = 0
    cited = False
    for msg in messages:
        for block in msg["content"]:
            use = block.get("toolUse")
            if use is not None and use["name"].startswith("context___"):
                calls += 1
            result = block.get("toolResult")
            if result is not None:
                for part in result["content"]:
                    if cites_doc(part.get("text", "")):
                        cited = True
    return calls, cited


def run_agent(name: str, prompt: str, tools: list[object], s: Settings, aws: Aws) -> AgentRun:
    model = BedrockModel(model_id=s.model_id, boto_session=aws.session)
    agent = Agent(model=model, system_prompt=prompt, tools=tools, callback_handler=None)
    print(f"   {name}: thinking...", flush=True)
    reply = str(agent(QUESTION, limits={"turns": MAX_TURNS})).strip()
    calls, cited = tool_activity(agent.messages)
    return AgentRun(
        name=name, text=reply, answer=parse_answer(reply), context_tool_calls=calls, cited_in_tools=cited
    )


def context_transport(s: Settings) -> MCPTransport:
    """SigV4-signed Streamable HTTP to the AWS Context MCP server (signing service context-mcp).

    The cast bridges two stream type names for the same objects: mcp 2.3 declares ReadStream /
    WriteStream, Strands 1.69 declares the older memory-stream names. The runtime values match.
    """
    client = aws_iam_streamablehttp_client(
        endpoint=s.mcp_endpoint(),
        aws_service="context-mcp",
        aws_region=s.region,
        aws_profile=s.profile or None,
        timeout=360,
    )
    return cast(MCPTransport, client)


def ask(aws: Aws, s: Settings) -> RunRecord:
    ctx = load_state().agent_context_id
    if not ctx:
        raise RuntimeError("No Agent Context in .r049-state/state.json. Run ./setup.sh first.")
    today = s.reporting_date()
    customers, orders = load_frames(HERE / "data")
    truth = expected(customers, orders, today)
    athena = make_athena_tool(aws, s)
    print(f"==> Question: {QUESTION}  (today is {today.isoformat()})", flush=True)
    a = run_agent("Agent A (SQL only)", COMMON.format(today=today.isoformat()), [athena], s, aws)
    mcp = MCPClient(
        lambda: context_transport(s),
        startup_timeout=60,
        tool_filters={"allowed": list(CONTEXT_TOOLS)},
    )
    b_prompt = COMMON.format(today=today.isoformat()) + WITH_CONTEXT.format(ctx=ctx)
    b = run_agent("Agent B (SQL + AWS Context)", b_prompt, [athena, mcp], s, aws)
    return RunRecord(
        reporting_date=today.isoformat(),
        quarter=truth.quarter.label,
        expected_net_revenue=truth.net_revenue,
        agent_a=a,
        agent_b=b,
    )


def side_by_side(left: str, right: str, width: int = 60) -> str:
    def wrap(t: str) -> list[str]:
        out: list[str] = []
        for line in t.splitlines() or [""]:
            out.extend(textwrap.wrap(line, width) or [""])
        return out

    rows = zip_longest(wrap(left), wrap(right), fillvalue="")
    return "\n".join(f"{a:<{width}} | {b}" for a, b in rows)


def fmt(value: float | None) -> str:
    return "none" if value is None else f"{value:,.2f}"


def report(rec: RunRecord) -> str:
    a, b = rec.agent_a, rec.agent_b
    head = f"{a.name:<60} | {b.name}\n{'-' * 60}-+-{'-' * 60}"
    lines = [head, side_by_side(a.text, b.text), ""]
    lines.append(
        f"   pandas check (docs/{DOC_NAME}, fiscal quarter {rec.quarter}): {rec.expected_net_revenue:,.2f}"
    )
    lines.append(f"   Agent A answered {fmt(a.answer)}; Agent B answered {fmt(b.answer)}")
    lines.append(
        f"   Agent B: {b.context_tool_calls} AWS Context tool call(s); "
        f"doc named in a tool result: {'yes' if b.cited_in_tools else 'no'}; "
        f"doc cited in the answer: {'yes' if cites_doc(b.text) else 'no'}"
    )
    return "\n".join(lines)
