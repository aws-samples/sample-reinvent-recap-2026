# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Reads the `DECISION ...` lines the Rust agent prints and checks them against expectations."""

from __future__ import annotations

import re
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from enum import StrEnum
from typing import Final

_LINE: Final[re.Pattern[str]] = re.compile(
    r"^DECISION (?P<label>[A-Z_]+) amount=(?P<amount>[0-9.]+) order_id=(?P<order>\S+) "
    r"approved_by=(?P<approved>\S+) session=(?P<session>\S+) \| (?P<detail>.*)$"
)


class Label(StrEnum):
    ALLOWED = "ALLOWED"
    DENIED = "DENIED"
    TOOL_ERROR = "TOOL_ERROR"


@dataclass(frozen=True, slots=True)
class Decision:
    label: Label
    amount: float
    order_id: str
    approved_by: str | None
    session: str
    detail: str


@dataclass(frozen=True, slots=True)
class Expectation:
    amount: float
    label: Label

    @classmethod
    def parse(cls, text: str) -> Expectation:
        """Parses `AMOUNT:LABEL`, for example `500:DENIED`."""
        amount, _, label = text.partition(":")
        return cls(float(amount), Label(label))


def parse(lines: Iterable[str]) -> tuple[Decision, ...]:
    """Every decision line, in order; other lines are skipped."""
    found: list[Decision] = []
    for line in lines:
        m = _LINE.match(line.strip())
        if m is None:
            continue
        approved = m["approved"]
        found.append(
            Decision(
                label=Label(m["label"]),
                amount=float(m["amount"]),
                order_id=m["order"],
                approved_by=None if approved == "-" else approved,
                session=m["session"],
                detail=m["detail"],
            )
        )
    return tuple(found)


def check(decisions: Sequence[Decision], expected: Sequence[Expectation]) -> tuple[str, ...]:
    """One PASS or FAIL line per expectation, judged on the last decision for that amount."""
    report: list[str] = []
    for want in expected:
        seen = [d for d in decisions if d.amount == want.amount]
        if not seen:
            report.append(f"FAIL {want.amount:g} USD: no decision recorded")
            continue
        got = seen[-1]
        verdict = "PASS" if got.label is want.label else "FAIL"
        report.append(
            f"{verdict} {want.amount:g} USD approved_by={got.approved_by or '-'}: "
            f"expected {want.label}, got {got.label} ({got.detail[:120]})"
        )
    return tuple(report)
