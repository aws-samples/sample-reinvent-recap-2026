# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Entry point for the shell scripts: python -m r049.cli [--config FILE] COMMAND."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from botocore.exceptions import ClientError, NoCredentialsError, ProfileNotFound

from r049 import ask, infra
from r049.awsapi import Aws
from r049.config import HERE, STATE_FILE, SUPPORTED_REGIONS, Settings, load_settings
from r049.metrics import expected, load_frames
from r049.verdict import RunRecord, judge

LAST_RUN = STATE_FILE.parent / "last_run.json"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="r049")
    parser.add_argument("--config", type=Path, default=None)
    parser.add_argument(
        "command", choices=["expected", "discovery", "up", "down", "leftovers", "ask", "verify"]
    )
    args = parser.parse_args(argv)
    s = load_settings(args.config)
    if args.command == "expected":
        customers, orders = load_frames(HERE / "data")
        e = expected(customers, orders, s.reporting_date())
        print(
            f"reporting date {s.reporting_date()}, fiscal quarter {e.quarter.label}, "
            f"{e.active_customers} active customers, net revenue {e.net_revenue:,.2f} "
            f"(a calendar-quarter gross guess would say {e.naive_gross_calendar:,.2f})"
        )
        return 0
    if s.region not in SUPPORTED_REGIONS:
        print(f"AWS Context is in {', '.join(sorted(SUPPORTED_REGIONS))}, not {s.region}.", file=sys.stderr)
        return 2
    try:
        aws = Aws(s.profile, s.region)
        return run(args.command, aws, s)
    except (NoCredentialsError, ProfileNotFound) as exc:
        print(f"No AWS credentials: {exc}. Sign in first.", file=sys.stderr)
        return 2
    except ClientError as exc:
        print(f"AWS error: {exc}", file=sys.stderr)
        return 1
    except (RuntimeError, TimeoutError) as exc:
        print(f"FAIL {exc}", file=sys.stderr)
        return 1


def run(command: str, aws: Aws, s: Settings) -> int:
    if command == "discovery":
        print(infra.discovery_mode(aws))
        return 0
    if command == "up":
        state = infra.up(aws, s)
        print(f"Agent Context ID: {state.agent_context_id}")
        print(f"MCP endpoint: {s.mcp_endpoint()} (SigV4 signing service context-mcp)")
        return 0
    if command == "down":
        infra.down(aws, s)
        return 0
    if command == "leftovers":
        return 1 if infra.leftovers(aws, s) else 0
    record = ask.ask(aws, s)
    LAST_RUN.parent.mkdir(parents=True, exist_ok=True)
    LAST_RUN.write_text(record.model_dump_json(indent=2), encoding="utf-8")
    print(ask.report(record))
    if command == "verify":
        return verdict_exit(record)
    return 0


def verdict_exit(record: RunRecord) -> int:
    v = judge(record)
    if v.passed:
        print(
            f"PASS Agent B matched pandas ({record.expected_net_revenue:,.2f}) and cited "
            "docs/metric_definitions.md; Agent A shown for comparison."
        )
        return 0
    for reason in v.reasons:
        print(f"FAIL {reason}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
