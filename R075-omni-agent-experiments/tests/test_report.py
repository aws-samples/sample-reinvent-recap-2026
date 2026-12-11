# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The verdict printer, against records shaped like `experiments run --output json` writes."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from r075.report import (
    ReportError,
    RunRecord,
    Verdict,
    load_run,
    main,
    regressed_cases,
    render,
    verdict_of,
)

CASES = ("opening-hours", "sunday", "swallow-price")


def record(
    run_id: str,
    *,
    verdict: str | None,
    failed: tuple[str, ...] = (),
    control: str | None = None,
    regressed: int | None = None,
) -> dict[str, object]:
    checks: list[dict[str, object]] = [
        {"metric": {"passRate": {}}, "bound": {"min": 0.9}, "observed": 1.0, "passed": not failed},
    ]
    if regressed is not None:
        checks.append(
            {
                "metric": {"regressedCases": {}},
                "bound": {"max": 1.0},
                "observed": float(regressed),
                "passed": regressed <= 1,
            }
        )
    return {
        "experiment_id": "exp-TEST",
        "run_id": run_id,
        "status": "COMPLETED",
        "exit_code": 0 if verdict in (None, "PASSED") else 1,
        "verdict": verdict,
        "verdict_reason": "all checks passed" if verdict == "PASSED" else "pass rate 0%",
        "control_run_id": control,
        "checks": checks,
        "failed_cases": [{"case_id": c, "status": "FAILED", "status_reason": None} for c in failed],
        "summary": {"casesTotal": len(CASES)},
        "role": "TARGET",
    }


def model(data: dict[str, object]) -> RunRecord:
    return RunRecord.model_validate(data)


def test_verdicts() -> None:
    assert verdict_of(model(record("a", verdict="PASSED"))) is Verdict.PASSED
    assert verdict_of(model(record("a", verdict="FAILED"))) is Verdict.FAILED
    assert verdict_of(model(record("a", verdict=None))) is Verdict.NO_VERDICT
    stopped = model({**record("a", verdict=None), "status": "DID_NOT_FINISH"})
    assert verdict_of(stopped) is Verdict.DID_NOT_FINISH


def test_regressed_excludes_cases_that_already_failed_on_the_control() -> None:
    control = model(record("ctl", verdict="PASSED", failed=("sunday",)))
    run = model(record("bad", verdict="FAILED", failed=CASES, control="ctl"))
    assert regressed_cases(run, control) == ("opening-hours", "swallow-price")


def test_render_names_regressed_cases_and_keeps_the_rest_separate() -> None:
    control = model(record("ctl", verdict="PASSED", failed=("sunday",)))
    run = model(record("bad", verdict="FAILED", failed=CASES, control="ctl", regressed=2))
    text = "\n".join(render(run, control))
    assert "Verdict: Failed  (exit code 1)" in text
    assert "Regressed cases (2)" in text
    assert "  - opening-hours" in text
    assert "regressedCases 2 (max 1.0) FAIL" in text
    assert "Other cases that did not pass:\n  - sunday: FAILED" in text


def test_render_without_the_control_record_falls_back_to_the_service_count() -> None:
    run = model(record("bad", verdict="FAILED", failed=CASES, control="gone", regressed=3))
    assert any(line.startswith("Regressed cases: 3 (") for line in render(run, None))


def test_render_warns_that_no_rule_means_exit_zero() -> None:
    lines = render(model(record("a", verdict=None)), None)
    assert lines[0] == "Verdict: No verdict (no rule)  (exit code 0)"
    assert "exits 0 whatever" in lines[1]


def test_show_reads_the_control_record_from_the_same_folder(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    (tmp_path / "ctl.json").write_text(json.dumps(record("ctl", verdict="PASSED")))
    (tmp_path / "bad.json").write_text(
        json.dumps(record("bad", verdict="FAILED", failed=("sunday",), control="ctl"))
    )
    assert main(["show", str(tmp_path / "bad.json")]) == 0
    out = capsys.readouterr().out
    assert "Regressed cases (1)" in out
    assert "  - sunday" in out


def test_ids_and_bad_input(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    path = tmp_path / "run.json"
    path.write_text(json.dumps(record("sdk-1", verdict="PASSED")))
    assert main(["ids", str(path)]) == 0
    assert capsys.readouterr().out.strip() == "exp-TEST sdk-1"
    path.write_text("{}")
    with pytest.raises(ReportError):
        load_run(path)
    assert main(["ids", str(tmp_path / "missing.json")]) == 3
