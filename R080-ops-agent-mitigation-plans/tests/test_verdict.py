# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The Verification column as code: DLQ > 0 after the fault, 0 after the approved plan."""

from __future__ import annotations

from pathlib import Path

import pytest

from r080 import verdict


def test_parse_line() -> None:
    assert verdict.parse_line("100 after-fault 0 5") == verdict.Reading(100, "after-fault", 0, 5)


@pytest.mark.parametrize("bad", ["100 after-fault 0", "x after-fault 0 5", "100 l 0 five"])
def test_parse_line_rejects_malformed(bad: str) -> None:
    with pytest.raises(verdict.BadReading):
        verdict.parse_line(bad)


def test_pass_when_dlq_filled_then_drained() -> None:
    history = verdict.parse_log(["100 before 0 0", "200 after-fault 0 5", ""])
    result = verdict.decide(history, verdict.Reading(300, "now", 0, 0))
    assert result.passed
    assert result.lines[0].startswith("PASS") and "5" in result.lines[0]


def test_fail_when_dlq_still_has_messages() -> None:
    history = verdict.parse_log(["200 after-fault 0 5"])
    result = verdict.decide(history, verdict.Reading(300, "now", 0, 2))
    assert not result.passed
    assert result.lines[-1].startswith("FAIL")


def test_fail_when_fault_never_filled_the_dlq() -> None:
    history = verdict.parse_log(["200 after-fault 5 0"])
    assert not verdict.decide(history, verdict.Reading(300, "now", 0, 0)).passed


def test_fail_without_a_fault_reading() -> None:
    assert not verdict.decide((), verdict.Reading(300, "now", 0, 0)).passed


def test_uses_latest_fault_reading() -> None:
    history = verdict.parse_log(["100 after-fault 0 0", "200 after-fault 0 3"])
    assert verdict.decide(history, verdict.Reading(300, "now", 0, 0)).passed


def test_main_exit_codes(tmp_path: Path) -> None:
    log = tmp_path / "depth.log"
    log.write_text("200 after-fault 0 4\n")
    assert verdict.main([str(log), "300 now 0 0"]) == 0
    assert verdict.main([str(log), "300 now 0 1"]) == 1
    assert verdict.main([str(tmp_path / "missing.log"), "300 now 0 0"]) == 1
    assert verdict.main([]) == 2
