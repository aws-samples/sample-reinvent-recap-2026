# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""R044: run three harness sessions of different sizes and record their session ids.

    uv run python src/generate_sessions.py [--ergo]

Session 1 is a one-line answer, session 2 a two-turn research plan, session 3 makes the agent
use the Code Interpreter. With --ergo, session 4 repeats session 2's first turn on Amazon Ergo so
the console shows a model-price difference. Writes .last_run.json for cost_report.py.

Exit codes: 0 every session answered, 1 a session failed, 2 config.
"""

from __future__ import annotations

import os
import sys
import time
import uuid
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import TYPE_CHECKING, Final

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError
from pydantic import BaseModel, ConfigDict

from demo_config import ConfigError, DemoConfig, load_config
from harness_admin import AdminError, bedrock_model, control_client, require_info

if TYPE_CHECKING:
    from mypy_boto3_bedrock_agentcore import BedrockAgentCoreClient
    from mypy_boto3_bedrock_agentcore.type_defs import (
        HarnessMessageTypeDef,
        InvokeHarnessStreamOutputTypeDef,
    )

MIN_SESSION_ID_LENGTH: Final[int] = 33  # InvokeHarness runtimeSessionId minimum (service model)
ERGO_MAX_TOKENS: Final[int] = 8192  # Ergo spends output tokens on reasoning (model card)
RUN_FILE: Final[Path] = Path(__file__).resolve().parent.parent / ".last_run.json"


@dataclass(frozen=True, slots=True)
class SessionPlan:
    label: str
    prompts: tuple[str, ...]
    model_id: str | None = None  # None: the harness default, no per-call override


SMALL: Final[SessionPlan] = SessionPlan(
    "small", ("In one sentence: silver or steel against a wraith, and why?",)
)
RESEARCH: Final[SessionPlan] = SessionPlan(
    "research",
    (
        "The guild's potion stock keeps vanishing overnight. Plan a three-step investigation. "
        "For each step, list the evidence to collect and what would rule a suspect out. "
        "About 300 words.",
        "Turn that plan into a checklist of eight items, each with an owner from: "
        "quartermaster, night watch, alchemist.",
    ),
)
TOOL: Final[SessionPlan] = SessionPlan(
    "tool",
    (
        "Use the code interpreter. Simulate 100,000 rounds of a tavern dice game: a hunter "
        "rolls 2d6 and wins on 8 or more. Report the win rate to three decimals and show the "
        "code you ran.",
    ),
)
SESSION_PLANS: Final[tuple[SessionPlan, ...]] = (SMALL, RESEARCH, TOOL)


@dataclass(frozen=True, slots=True)
class StreamSummary:
    text: str
    stop_reason: str | None
    input_tokens: int
    output_tokens: int
    tool_calls: tuple[str, ...]
    error: str | None


class SessionRecord(BaseModel):
    """One finished session, as written to .last_run.json."""

    model_config = ConfigDict(frozen=True, extra="forbid")

    label: str
    session_id: str
    model: str
    started_utc: str
    ended_utc: str
    turns: int
    input_tokens: int
    output_tokens: int
    tool_calls: tuple[str, ...]
    ok: bool


class RunRecord(BaseModel):
    """The contract cost_report.py and verify.sh read. Stable field names, frozen."""

    model_config = ConfigDict(frozen=True, extra="forbid")

    region: str
    harness_arn: str
    agent_id: str
    sessions: tuple[SessionRecord, ...]


def build_plans(session_count: int, ergo_model_id: str | None) -> tuple[SessionPlan, ...]:
    plans = SESSION_PLANS[:session_count]
    if ergo_model_id:
        plans = (*plans, SessionPlan("research-ergo", RESEARCH.prompts[:1], ergo_model_id))
    return plans


def new_session_id(label: str) -> str:
    session_id = f"r044-{label}-{uuid.uuid4().hex}"
    if len(session_id) < MIN_SESSION_ID_LENGTH:
        raise ValueError(f"session id {session_id} is shorter than {MIN_SESSION_ID_LENGTH}")
    return session_id


def utc_now() -> str:
    return datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_stream(
    events: Iterable[InvokeHarnessStreamOutputTypeDef], on_text: Callable[[str], None]
) -> StreamSummary:
    """Fold InvokeHarness stream events into one summary, echoing text deltas.

    A turn that uses a tool makes several model calls, so token usage is summed over every
    metadata event rather than taken from the last one.
    """
    parts: list[str] = []  # single owner: this function; callers get an immutable str
    tools: list[str] = []
    stop: str | None = None
    tokens_in = 0
    tokens_out = 0
    error: str | None = None
    for event in events:
        if "contentBlockStart" in event:
            tool = event["contentBlockStart"].get("start", {}).get("toolUse")
            if tool:
                tools.append(tool.get("name", "?"))
        elif "contentBlockDelta" in event:
            text = event["contentBlockDelta"]["delta"].get("text")
            if text:
                parts.append(text)
                on_text(text)
        elif "messageStop" in event:
            stop = event["messageStop"]["stopReason"]
        elif "metadata" in event:
            usage = event["metadata"]["usage"]
            tokens_in += usage["inputTokens"]
            tokens_out += usage["outputTokens"]
        elif "runtimeClientError" in event:
            error = f"runtimeClientError: {event['runtimeClientError'].get('message', '')}"
        elif "validationException" in event:
            error = f"validationException: {event['validationException']['message']}"
        elif "internalServerException" in event:
            error = (
                f"internalServerException: {event['internalServerException'].get('message', '')}"
            )
    return StreamSummary("".join(parts), stop, tokens_in, tokens_out, tuple(tools), error)


def run_session(
    client: BedrockAgentCoreClient,
    harness_arn: str,
    plan: SessionPlan,
    default_model: str,
    on_text: Callable[[str], None],
) -> SessionRecord:
    session_id = new_session_id(plan.label)
    model = plan.model_id or default_model
    print(f"\n=== Session {plan.label}   {session_id}\n    model {model}", flush=True)
    started = utc_now()
    tokens_in = tokens_out = 0
    tools: list[str] = []
    ok = True
    for number, prompt in enumerate(plan.prompts, start=1):
        print(f"\n--- turn {number}/{len(plan.prompts)}\n> {prompt}\n", flush=True)
        t0 = time.perf_counter()
        try:
            messages: list[HarnessMessageTypeDef] = [
                {"role": "user", "content": [{"text": prompt}]}
            ]
            if plan.model_id is None:
                response = client.invoke_harness(
                    harnessArn=harness_arn, runtimeSessionId=session_id, messages=messages
                )
            else:
                response = client.invoke_harness(
                    harnessArn=harness_arn,
                    runtimeSessionId=session_id,
                    messages=messages,
                    model=bedrock_model(plan.model_id, ERGO_MAX_TOKENS),
                )
            summary = parse_stream(response["stream"], on_text)
        except (ClientError, BotoCoreError) as exc:  # EventStreamError is a ClientError
            summary = StreamSummary("", None, 0, 0, (), f"{type(exc).__name__}: {exc}")
        tokens_in += summary.input_tokens
        tokens_out += summary.output_tokens
        tools.extend(summary.tool_calls)
        tool_note = f"  tools {', '.join(summary.tool_calls)}" if summary.tool_calls else ""
        print(
            f"\n    stop={summary.stop_reason}  {time.perf_counter() - t0:.1f} s  "
            f"tokens in/out {summary.input_tokens}/{summary.output_tokens}{tool_note}"
        )
        if summary.error or not summary.text.strip():
            print(f"    FAILED {summary.error or 'empty answer'}")
            ok = False
            break
    return SessionRecord(
        label=plan.label,
        session_id=session_id,
        model=model,
        started_utc=started,
        ended_utc=utc_now(),
        turns=len(plan.prompts),
        input_tokens=tokens_in,
        output_tokens=tokens_out,
        tool_calls=tuple(tools),
        ok=ok,
    )


def summarize(records: Sequence[SessionRecord]) -> int:
    print("\n=== Sessions to look up in the AgentCore Observability console")
    print(f"  {'label':<14} {'session id':<52} {'tokens in/out':>14}  tools")
    for r in records:
        flag = "" if r.ok else "  FAILED"
        tools = ", ".join(sorted(set(r.tool_calls))) or "-"
        print(
            f"  {r.label:<14} {r.session_id:<52} {r.input_tokens:>6}/{r.output_tokens:<7}  "
            f"{tools}{flag}"
        )
    if all(r.ok for r in records):
        print(
            "PASS Sessions done. Model cost shows within minutes; Runtime and Code "
            "Interpreter cost 15 to 35 minutes after each session ends."
        )
        return 0
    print("FAIL a session did not answer, see above")
    return 1


def main(argv: Sequence[str]) -> int:
    try:
        cfg: DemoConfig = load_config(os.environ)
    except ConfigError as exc:
        print(f"ERROR config: {exc}", file=sys.stderr)
        return 2
    session = boto3.Session(profile_name=cfg.profile or None, region_name=cfg.region)
    data = session.client(
        "bedrock-agentcore",
        config=Config(retries={"max_attempts": 3, "mode": "standard"}, read_timeout=300),
    )
    try:
        info = require_info(control_client(cfg), cfg.harness_name)
    except (AdminError, ClientError, BotoCoreError) as exc:
        print(f"ERROR {exc}", file=sys.stderr)
        return 1

    print(f"Harness {info.harness_id}  {info.status}  Region {cfg.region}")

    def echo(text: str) -> None:
        print(text, end="", flush=True)

    plans = build_plans(cfg.session_count, cfg.ergo_model_id if "--ergo" in argv else None)
    records = tuple(run_session(data, info.arn, p, info.model_id, echo) for p in plans)
    run = RunRecord(
        region=cfg.region, harness_arn=info.arn, agent_id=info.agent_id, sessions=records
    )
    RUN_FILE.write_text(run.model_dump_json(indent=2), encoding="utf-8")
    print(f"\nWrote {RUN_FILE.name}")
    return summarize(records)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
