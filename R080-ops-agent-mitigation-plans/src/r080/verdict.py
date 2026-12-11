# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Pass/fail logic for verify.sh: the DLQ filled after the fault and is empty after the plan.

show_queue_depth.sh appends one line per reading to .state/depth.log:
    <epoch-seconds> <label> <orders-depth> <dlq-depth>
"""

from __future__ import annotations

import sys
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Final

FAULT_LABEL: Final[str] = "after-fault"


@dataclass(frozen=True, slots=True)
class Reading:
    at: int
    label: str
    orders: int
    dlq: int


@dataclass(frozen=True, slots=True)
class Verdict:
    passed: bool
    lines: tuple[str, ...]


class BadReading(ValueError):
    """A depth.log line is not '<epoch> <label> <orders> <dlq>'."""


def parse_line(line: str) -> Reading:
    parts = line.split()
    if len(parts) != 4:
        raise BadReading(f"expected 4 fields, got {len(parts)}: {line!r}")
    try:
        at, orders, dlq = int(parts[0]), int(parts[2]), int(parts[3])
    except ValueError as exc:
        raise BadReading(f"non-numeric field in {line!r}") from exc
    return Reading(at=at, label=parts[1], orders=orders, dlq=dlq)


def parse_log(lines: Iterable[str]) -> tuple[Reading, ...]:
    return tuple(parse_line(x) for x in lines if x.strip())


def decide(history: Sequence[Reading], now: Reading) -> Verdict:
    """The Verification column: DLQ above 0 after the fault, and 0 now (after the plan)."""
    faults = [r for r in history if r.label == FAULT_LABEL]
    if not faults:
        return Verdict(False, ("FAIL no 'after-fault' reading: run scripts/inject_fault.sh first",))
    last = faults[-1]
    lines: list[str] = []
    ok_fault = last.dlq > 0
    lines.append(
        f"{'PASS' if ok_fault else 'FAIL'} DLQ depth after the fault: {last.dlq} (want > 0)"
    )
    if now.at < last.at:
        return Verdict(False, (*lines, "FAIL the current reading is older than the fault"))
    ok_now = now.dlq == 0
    lines.append(f"{'PASS' if ok_now else 'FAIL'} DLQ depth now: {now.dlq} (want 0)")
    return Verdict(ok_fault and ok_now, tuple(lines))


def main(argv: Sequence[str]) -> int:
    """Usage: python -m r080.verdict LOG_FILE '<epoch> now <orders> <dlq>'."""
    if len(argv) != 2:
        print(main.__doc__, file=sys.stderr)
        return 2
    log = Path(argv[0])
    history = parse_log(log.read_text().splitlines()) if log.exists() else ()
    verdict = decide(history, parse_line(argv[1]))
    print("\n".join(verdict.lines))
    return 0 if verdict.passed else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
