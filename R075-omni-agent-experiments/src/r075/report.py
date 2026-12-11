# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Turn `experiments run --output json` records into a verdict you can read from the back row.

The service decides the verdict; this module only reads it. The one thing it adds is the list of
regressed cases by name (failed on this run, not failed on the control run), because the SDK's
output names failed cases and the service's check names only how many regressed.

    python -m r075.report show out/runs/<runId>.json     # verdict, checks, regressed cases
    python -m r075.report ids out/runs/<runId>.json      # "<experimentId> <runId>" for the shell
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Mapping, Sequence
from enum import StrEnum
from pathlib import Path
from typing import Final, assert_never

from pydantic import BaseModel, ConfigDict, Field, JsonValue, ValidationError

RUNS_DIR_NAME: Final[str] = "runs"
COUNT_METRICS: Final[frozenset[str]] = frozenset({"regressedCases", "fixedCases"})


class _Frozen(BaseModel):
    model_config = ConfigDict(frozen=True, extra="ignore")


class FailedCase(_Frozen):
    """A case the service did not mark as passing."""

    case_id: str
    status: str
    status_reason: str | None = None


class Check(_Frozen):
    """One gate of the rule, as the service checked it when the run ended."""

    metric: Mapping[str, JsonValue]
    bound: Mapping[str, JsonValue] | None = None
    observed: float | None = None
    controlObserved: float | None = None
    delta: float | None = None
    passed: bool
    decisive: bool = False


class RunRecord(_Frozen):
    """The fields of the SDK's RunResult this demo reads."""

    experiment_id: str
    run_id: str
    status: str
    exit_code: int
    verdict: str | None = None
    verdict_reason: str | None = None
    verdict_reason_code: str | None = None
    control_run_id: str | None = None
    checks: tuple[Check, ...] = ()
    failed_cases: tuple[FailedCase, ...] = ()
    summary: Mapping[str, JsonValue] = Field(default_factory=dict)


class Verdict(StrEnum):
    PASSED = "Passed"
    FAILED = "Failed"
    DID_NOT_FINISH = "Did not finish"
    NO_VERDICT = "No verdict (no rule)"


class ReportError(Exception):
    """A run record is missing or is not the shape `experiments run --output json` writes."""


def load_run(path: Path) -> RunRecord:
    """Read one run record.

    Raises:
        ReportError: the file is missing or does not parse as a run record.
    """
    try:
        return RunRecord.model_validate_json(path.read_bytes())
    except FileNotFoundError as exc:
        raise ReportError(f"no run record at {path}") from exc
    except ValidationError as exc:
        raise ReportError(
            f"{path} is not an `experiments run --output json` record: {exc}"
        ) from exc


def verdict_of(run: RunRecord) -> Verdict:
    if run.status != "COMPLETED":
        return Verdict.DID_NOT_FINISH
    match run.verdict:
        case None:
            return Verdict.NO_VERDICT
        case "PASSED":
            return Verdict.PASSED
        case "FAILED":
            return Verdict.FAILED
        case _:
            return Verdict.DID_NOT_FINISH


def regressed_cases(run: RunRecord, control: RunRecord) -> tuple[str, ...]:
    """Cases that failed on this run and did not fail on the control run, in run order."""
    failed_on_control = frozenset(c.case_id for c in control.failed_cases)
    return tuple(
        c.case_id
        for c in run.failed_cases
        if c.status == "FAILED" and c.case_id not in failed_on_control
    )


def metric_name(check: Check) -> str:
    return next(iter(check.metric), "?")


def check_line(check: Check) -> str:
    """One gate as a short line, for example `passRate 0.40 (min 0.9) FAIL`."""
    name = metric_name(check)
    inner = check.metric.get(name)
    if isinstance(inner, Mapping) and isinstance(inner.get("evaluatorId"), str):
        name = f"{name}({inner['evaluatorId']})"
    if check.observed is None:
        observed = "n/a"
    elif name in COUNT_METRICS:
        observed = str(int(check.observed))
    else:
        observed = f"{check.observed:.2f}"
    bound = check.bound or {}
    vs = bound.get("vsControl")
    if isinstance(vs, Mapping):
        limit = f"vs control {check.controlObserved}, allowed change {vs.get('minDelta')}"
    elif "min" in bound:
        limit = f"min {bound['min']}"
    elif "max" in bound:
        limit = f"max {bound['max']}"
    else:
        limit = "no bound"
    return f"{name} {observed} ({limit}) {'ok' if check.passed else 'FAIL'}"


def regressed_count(run: RunRecord) -> int | None:
    for check in run.checks:
        if metric_name(check) == "regressedCases" and check.observed is not None:
            return int(check.observed)
    return None


def render(run: RunRecord, control: RunRecord | None) -> tuple[str, ...]:
    """The lines run_gate.sh prints after the SDK finishes."""
    verdict = verdict_of(run)
    lines = [f"Verdict: {verdict.value}  (exit code {run.exit_code})"]
    match verdict:
        case Verdict.PASSED | Verdict.FAILED:
            lines.append(f"Reason: {run.verdict_reason or run.verdict_reason_code}")
        case Verdict.DID_NOT_FINISH:
            lines.append(f"Reason: {run.status} {run.verdict_reason or ''}".rstrip())
        case Verdict.NO_VERDICT:
            lines.append("Reason: the run had no rule, so it exits 0 whatever the scores were")
        case _:
            assert_never(verdict)
    lines.append(f"Experiment {run.experiment_id}  run {run.run_id}")
    if run.control_run_id:
        lines.append(f"Control run: {run.control_run_id}")
    if run.checks:
        lines.append("Checks:")
        lines += [f"  {check_line(c)}" for c in run.checks]
    regressed = regressed_cases(run, control) if control is not None else ()
    if run.control_run_id:
        if control is not None:
            lines.append(f"Regressed cases ({len(regressed)}): passed on the control run, fail now")
            lines += [f"  - {n}" for n in regressed]
        else:
            count = regressed_count(run)
            lines.append(
                f"Regressed cases: {count if count is not None else 'unknown'} "
                f"(the control run's record is not in out/{RUNS_DIR_NAME}, so no names)"
            )
    others = [c for c in run.failed_cases if c.case_id not in regressed]
    if others:
        lines.append("Other cases that did not pass:")
        lines += [f"  - {c.case_id}: {c.status}" for c in others]
    return tuple(lines)


def _control_for(run: RunRecord, runs_dir: Path) -> RunRecord | None:
    if not run.control_run_id:
        return None
    path = runs_dir / f"{run.control_run_id}.json"
    return load_run(path) if path.is_file() else None


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="r075.report")
    sub = parser.add_subparsers(dest="command", required=True)
    show = sub.add_parser("show", help="print the verdict, checks and regressed cases")
    show.add_argument("record", type=Path)
    ids = sub.add_parser("ids", help="print '<experimentId> <runId>'")
    ids.add_argument("record", type=Path)
    args = parser.parse_args(argv)
    try:
        run = load_run(args.record)
        if args.command == "ids":
            print(f"{run.experiment_id} {run.run_id}")
        else:
            print("\n".join(render(run, _control_for(run, args.record.parent))))
    except ReportError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
