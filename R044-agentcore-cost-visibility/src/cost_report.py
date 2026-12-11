# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""R044: read each session's estimated cost from the priced spans, by API.

    uv run python src/cost_report.py [--wait-minutes N]

The console figures are sums of `aws.cost.total` on each span (doc: "Investigate an agent
session's cost"). With Transaction Search on, spans land in the `aws/spans` log group, so a
CloudWatch Logs Insights query can read the same numbers. This is a cross-check, not the
feature's own API: the feature has none (boto3 1.44.20).

Exit codes: 0 every session in .last_run.json has a cost figure, 1 not yet, 2 setup problem.
"""

from __future__ import annotations

import os
import re
import sys
import time
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, Final

import boto3
from botocore.exceptions import BotoCoreError, ClientError
from pydantic import ValidationError

from demo_config import ConfigError, load_config
from generate_sessions import RUN_FILE, RunRecord

if TYPE_CHECKING:
    from mypy_boto3_logs import CloudWatchLogsClient

SPANS_LOG_GROUP: Final[str] = "aws/spans"
SESSION_ID_PATTERN: Final[re.Pattern[str]] = re.compile(r"^r044-[a-z-]+-[0-9a-f]{32}$")
QUERY_POLL_SECONDS: Final[float] = 2.0
LOOKBACK: Final[timedelta] = timedelta(hours=3)


@dataclass(frozen=True, slots=True)
class PricedSpan:
    session_id: str
    name: str
    resource_type: str
    cost_usd: float


@dataclass(frozen=True, slots=True)
class SessionCost:
    session_id: str
    total_usd: float | None  # None is "a dash": no priced span seen yet, never $0
    spans: int
    top_span: PricedSpan | None
    by_resource: tuple[tuple[str, float], ...]


def build_query(session_ids: Sequence[str]) -> str:
    """Logs Insights query for the priced spans of these sessions.

    Raises:
        ValueError: a session id does not look like one generate_sessions.py made. The ids are
            interpolated into the query, so anything else is refused, not escaped.
    """
    for sid in session_ids:
        if not SESSION_ID_PATTERN.fullmatch(sid):
            raise ValueError(f"refusing unexpected session id {sid!r}")
    quoted = ", ".join(f'"{sid}"' for sid in session_ids)
    return (
        "fields attributes.session.id as sid, name, "
        "attributes.aws.resource.type as rtype, attributes.aws.cost.total as cost\n"
        f"| filter ispresent(attributes.aws.cost.total) and attributes.session.id in [{quoted}]\n"
        "| limit 1000"
    )


def parse_rows(rows: Sequence[Mapping[str, str]]) -> tuple[PricedSpan, ...]:
    """Turn Logs Insights rows (one field -> value mapping per row) into priced spans."""
    spans: list[PricedSpan] = []
    for cells in rows:
        try:
            cost = float(cells.get("cost", ""))
        except ValueError:
            continue
        spans.append(
            PricedSpan(
                session_id=cells.get("sid", ""),
                name=cells.get("name", "?"),
                resource_type=cells.get("rtype", "") or "model / agent",
                cost_usd=cost,
            )
        )
    return tuple(spans)


def aggregate(session_ids: Sequence[str], spans: Sequence[PricedSpan]) -> tuple[SessionCost, ...]:
    out: list[SessionCost] = []
    for sid in session_ids:
        mine = [s for s in spans if s.session_id == sid]
        if not mine:
            out.append(SessionCost(sid, None, 0, None, ()))
            continue
        by_resource: dict[str, float] = {}
        for s in mine:
            by_resource[s.resource_type] = by_resource.get(s.resource_type, 0.0) + s.cost_usd
        out.append(
            SessionCost(
                session_id=sid,
                total_usd=sum(s.cost_usd for s in mine),
                spans=len(mine),
                top_span=max(mine, key=lambda s: s.cost_usd),
                by_resource=tuple(sorted(by_resource.items(), key=lambda kv: -kv[1])),
            )
        )
    return tuple(out)


def run_query(
    logs: CloudWatchLogsClient,
    query: str,
    now: datetime,
    sleep: Callable[[float], None] = time.sleep,
) -> tuple[PricedSpan, ...]:
    started = logs.start_query(
        logGroupName=SPANS_LOG_GROUP,
        startTime=int((now - LOOKBACK).timestamp()),
        endTime=int(now.timestamp()),
        queryString=query,
    )
    while True:
        result = logs.get_query_results(queryId=started["queryId"])
        if result["status"] in ("Complete", "Failed", "Cancelled", "Timeout"):
            break
        sleep(QUERY_POLL_SECONDS)
    if result["status"] != "Complete":
        raise RuntimeError(f"Logs Insights query ended {result['status']}")
    rows = [{c.get("field", ""): c.get("value", "") for c in row} for row in result["results"]]
    return parse_rows(rows)


def render(run: RunRecord, costs: Sequence[SessionCost]) -> str:
    labels = {s.session_id: s for s in run.sessions}
    lines = [f"  {'label':<14} {'estimated cost':>15}  {'spans':>5}  costliest span"]
    for c in costs:
        rec = labels[c.session_id]
        total = "-" if c.total_usd is None else f"${c.total_usd:.6f}"
        top = f"{c.top_span.name} (${c.top_span.cost_usd:.6f})" if c.top_span else "-"
        lines.append(f"  {rec.label:<14} {total:>15}  {c.spans:>5}  {top}")
        for rtype, usd in c.by_resource:
            lines.append(f"  {'':<14} {'':>15}         {rtype}: ${usd:.6f}")
    return "\n".join(lines)


def main(argv: Sequence[str]) -> int:
    wait_minutes = int(argv[argv.index("--wait-minutes") + 1]) if "--wait-minutes" in argv else 0
    try:
        cfg = load_config(os.environ)
        run = RunRecord.model_validate_json(RUN_FILE.read_text(encoding="utf-8"))
    except (ConfigError, OSError, ValidationError) as exc:
        print(f"ERROR {exc}. Run ./run.sh first.", file=sys.stderr)
        return 2
    session_ids = tuple(s.session_id for s in run.sessions)
    logs = boto3.Session(profile_name=cfg.profile or None, region_name=cfg.region).client("logs")
    deadline = time.monotonic() + wait_minutes * 60
    while True:
        try:
            costs = aggregate(
                session_ids, run_query(logs, build_query(session_ids), datetime.now(UTC))
            )
        except (ClientError, BotoCoreError, RuntimeError, ValueError) as exc:
            print(f"ERROR {exc}", file=sys.stderr)
            return 2
        missing = [c for c in costs if c.total_usd is None]
        if not missing or time.monotonic() >= deadline:
            break
        print(f"  {len(missing)} session(s) not priced yet, checking again in 60 s ...")
        time.sleep(60)
    print(f"Estimated cost per session from priced spans in {SPANS_LOG_GROUP} ({cfg.region})")
    print(render(run, costs))
    print("  Estimates at public list prices, not an invoice. A dash means no priced span yet.")
    return 0 if not missing else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
