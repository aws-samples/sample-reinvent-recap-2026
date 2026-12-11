# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Pure checks on the agents' text: the ANSWER line, the citation, and the pass/fail verdict."""

from __future__ import annotations

import re
from dataclasses import dataclass

from pydantic import BaseModel, ConfigDict

DOC_NAME = "metric_definitions.md"
TOLERANCE_USD = 1.00  # "within rounding": a whole-dollar answer still passes

_ANSWER = re.compile(r"ANSWER:\s*\**\s*(?:USD|US\$|\$)?\s*(-?[\d,]+(?:\.\d+)?)", re.IGNORECASE)


class AgentRun(BaseModel):
    """One agent's result, as written to .r049-state/last_run.json (the contract for verify)."""

    model_config = ConfigDict(frozen=True)

    name: str
    text: str
    answer: float | None
    context_tool_calls: int
    cited_in_tools: bool


class RunRecord(BaseModel):
    model_config = ConfigDict(frozen=True)

    reporting_date: str
    quarter: str
    expected_net_revenue: float
    agent_a: AgentRun
    agent_b: AgentRun


@dataclass(frozen=True, slots=True)
class Verdict:
    passed: bool
    reasons: tuple[str, ...]


def parse_answer(text: str) -> float | None:
    """The last `ANSWER: <number>` line, or None when the agent did not give one."""
    found = _ANSWER.findall(text)
    if not found:
        return None
    return float(found[-1].replace(",", ""))


def cites_doc(text: str) -> bool:
    return DOC_NAME in text.lower()


def judge(record: RunRecord) -> Verdict:
    """PASS when B's number matches pandas and B's answer names the definitions document."""
    b = record.agent_b
    reasons: list[str] = []
    if b.answer is None:
        reasons.append("Agent B gave no ANSWER line")
    elif abs(b.answer - record.expected_net_revenue) > TOLERANCE_USD:
        reasons.append(f"Agent B said {b.answer:,.2f}, pandas says {record.expected_net_revenue:,.2f}")
    if not cites_doc(b.text):
        reasons.append(f"Agent B's answer does not cite {DOC_NAME}")
    if b.context_tool_calls == 0:
        reasons.append("Agent B never called an AWS Context tool")
    return Verdict(passed=not reasons, reasons=tuple(reasons))
