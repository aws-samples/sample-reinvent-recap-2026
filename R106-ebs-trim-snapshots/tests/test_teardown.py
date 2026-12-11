# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline tests for teardown.sh: a stub `aws` and `uv` on PATH record every call.

No AWS call is made. The point: `--check` must never write or delete.
"""

from __future__ import annotations

import re
import subprocess
import tempfile
from collections.abc import Iterator, Mapping
from pathlib import Path

import pytest

DEMO = Path(__file__).resolve().parent.parent
TEARDOWN = DEMO / "teardown.sh"

# One call per line is appended to $STUB_LOG.
# $STUB_STATE/deleted flips the canned answers to "nothing left".
AWS_STUB = """#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$STUB_LOG"
[[ -n "${STUB_AWS_FAIL:-}" ]] && { echo "Unable to locate credentials" >&2; exit 255; }
[[ "$1 $2" == "sts get-caller-identity" ]] && { echo "arn:aws:iam::example:role/Demo"; exit 0; }
[[ -f "$STUB_STATE/deleted" ]] && gone=1 || gone=""
case "$1 $2" in
  "ec2 describe-instances") [[ -z "$gone" ]] && echo "i-0aaa1111" ;;
  "ec2 describe-snapshots") [[ -z "$gone" ]] && printf 'snap-0aaa\\tsnap-0bbb\\n' ;;
  "ec2 describe-volumes") [[ -z "$gone" ]] && echo "vol-0aaa1111" ;;
  "ec2 describe-vpc-endpoints") [[ -z "$gone" ]] && echo "vpce-0aaa" ;;
  "ec2 describe-security-groups") [[ -z "$gone" ]] && echo "sg-0aaa" ;;
  "iam get-role") [[ -n "$gone" ]] && { echo NoSuchEntity >&2; exit 254; }; echo "r106-ssm-role" ;;
  "iam get-instance-profile")
    [[ -n "$gone" ]] && { echo NoSuchEntity >&2; exit 254; }; echo "r106-ssm-profile" ;;
  *) echo "stub aws: unexpected call: $*" >&2; exit 99 ;;
esac
exit 0
"""

UV_STUB = """#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$STUB_UV_LOG"
if [[ "$*" == *" teardown "* && -z "${STUB_UV_KEEP:-}" ]]; then touch "$STUB_STATE/deleted"; fi
exit "${STUB_UV_RC:-0}"
"""

READ_ONLY = re.compile(r"^(sts get-caller-identity|\S+ (describe|get|list)-\S+)( |$)")
MUTATING = re.compile(
    r"delete|terminate|detach|remove|create|modify|attach|revoke|authorize|put-|run-"
)


class Run:
    def __init__(
        self, code: int, out: str, err: str, report: list[list[str]], aws: list[str], uv: list[str]
    ) -> None:
        self.code = code
        self.out = out
        self.err = err
        self.report = report
        self.aws = aws
        self.uv = uv

    def kinds(self) -> list[str]:
        return [row[0] for row in self.report]


@pytest.fixture
def scratch() -> Iterator[Path]:
    with tempfile.TemporaryDirectory(prefix="r106-teardown-test-") as d:
        yield Path(d)


def _lines(p: Path) -> list[str]:
    return p.read_text(encoding="utf-8").splitlines() if p.exists() else []


def run_teardown(
    scratch: Path,
    args: list[str],
    extra_env: Mapping[str, str] | None = None,
    answer: str = "",
) -> Run:
    bin_dir = scratch / "bin"
    bin_dir.mkdir(exist_ok=True)
    for name, body in (("aws", AWS_STUB), ("uv", UV_STUB)):
        stub = bin_dir / name
        stub.write_text(body, encoding="utf-8")
        stub.chmod(0o755)
    (scratch / "state").mkdir(exist_ok=True)
    report, aws_log, uv_log = scratch / "report.tsv", scratch / "aws.log", scratch / "uv.log"
    env = {
        "PATH": f"{bin_dir}:/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": str(scratch),
        "STUB_LOG": str(aws_log),
        "STUB_UV_LOG": str(uv_log),
        "STUB_STATE": str(scratch / "state"),
        "RECAP_TEARDOWN_REPORT": str(report),
        **(extra_env or {}),
    }
    done = subprocess.run(
        ["/bin/bash", str(TEARDOWN), *args],
        env=env,
        cwd=scratch,
        input=answer,
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
    )
    rows = [line.split("\t") for line in _lines(report)]
    return Run(done.returncode, done.stdout, done.stderr, rows, _lines(aws_log), _lines(uv_log))


def test_check_makes_no_write_or_delete_call(scratch: Path) -> None:
    r = run_teardown(scratch, ["--check"])
    assert r.code == 0, r.err
    assert r.aws, "the check should read from AWS"
    for call in r.aws:
        assert READ_ONLY.match(call), f"not a read-only call: {call}"
        assert not MUTATING.search(call.split()[1]), f"mutating verb in: {call}"
    assert r.uv == [], "--check must not start the Python teardown"


def test_check_reports_one_found_line_per_resource(scratch: Path) -> None:
    r = run_teardown(scratch, ["--check"])
    found = [row[2] for row in r.report if row[0] == "FOUND"]
    assert len(found) == 8, found  # 1 instance, 2 snapshots, volume, endpoint, group, role, profile
    assert {row[0] for row in r.report} == {"FOUND"}
    assert all(row[1] == "R106-ebs-trim-snapshots" for row in r.report)
    assert any("snap-0aaa" in d for d in found)
    assert any("snap-0bbb" in d for d in found)


def test_check_on_a_clean_account_reports_none(scratch: Path) -> None:
    (scratch / "state").mkdir(exist_ok=True)
    (scratch / "state" / "deleted").touch()
    r = run_teardown(scratch, ["--check"])
    assert r.code == 0, r.err
    assert r.kinds() == ["NONE"] * 7
    assert all(READ_ONLY.match(c) for c in r.aws)


def test_check_without_a_sign_in_reports_left_and_still_writes_nothing(scratch: Path) -> None:
    r = run_teardown(scratch, ["--check"], {"STUB_AWS_FAIL": "1"})
    assert r.code == 0
    assert r.kinds() == ["LEFT"] * 7
    assert all("Sign in" in row[3] for row in r.report)
    assert r.uv == []
    assert all(READ_ONLY.match(c) for c in r.aws)


def test_all_deletes_and_reports_removed(scratch: Path) -> None:
    r = run_teardown(scratch, ["--all", "--yes"])
    assert r.code == 0, r.err
    assert len(r.uv) == 1
    assert " teardown " in f" {r.uv[0]} "
    assert r.kinds().count("REMOVED") == 8
    assert "LEFT" not in r.kinds()


def test_no_flag_asks_then_deletes_on_yes(scratch: Path) -> None:
    r = run_teardown(scratch, [], answer="y\n")
    assert r.code == 0, r.err
    assert "Found 8 resource(s)" in r.err  # read -p shows the question only on a terminal
    assert "in account example" in r.err
    assert len(r.uv) == 1
    assert r.kinds().count("REMOVED") == 8


@pytest.mark.parametrize("answer", ["", "n\n", "yes please\n"])
def test_no_flag_without_a_yes_deletes_nothing(scratch: Path, answer: str) -> None:
    r = run_teardown(scratch, [], answer=answer)
    assert r.code == 1
    assert "nothing deleted" in r.err
    assert r.uv == []
    assert r.report == []
    assert all(READ_ONLY.match(c) for c in r.aws)


def test_yes_skips_the_question(scratch: Path) -> None:
    r = run_teardown(scratch, ["--yes"])
    assert r.code == 0, r.err
    assert "Found 8 resource(s)" not in r.err
    assert len(r.uv) == 1


def test_inventory_filters_on_tag_and_name_prefix(scratch: Path) -> None:
    r = run_teardown(scratch, ["--check"])
    for verb in (
        "describe-instances",
        "describe-snapshots",
        "describe-volumes",
        "describe-vpc-endpoints",
    ):
        calls = [c for c in r.aws if f" {verb} " in f" {c} "]
        assert calls, verb
        assert all("Name=tag:demo,Values=R106" in c for c in calls), calls
        assert all("Name=tag:Name,Values=r106-*" in c for c in calls), calls


def test_all_reports_left_with_the_rerun_command(scratch: Path) -> None:
    r = run_teardown(scratch, ["--all", "--yes"], {"STUB_UV_KEEP": "1", "STUB_UV_RC": "1"})
    assert r.code == 0, "--all reports LEFT lines instead of failing"
    left = [row for row in r.report if row[0] == "LEFT"]
    assert len(left) == 8
    assert all("teardown.sh --all --yes" in row[3] for row in left)


def test_no_flag_exits_1_when_something_is_left(scratch: Path) -> None:
    r = run_teardown(scratch, [], {"STUB_UV_KEEP": "1", "STUB_UV_RC": "1"}, answer="y\n")
    assert r.code == 1
    assert "LEFT" in r.kinds()


@pytest.mark.parametrize("args", [["--bogus"], ["--check", "--all"], ["--delete"], ["check"]])
def test_unknown_or_conflicting_flags_exit_non_zero_before_any_call(
    scratch: Path, args: list[str]
) -> None:
    r = run_teardown(scratch, args)
    assert r.code != 0
    assert r.aws == []
    assert r.uv == []
    assert r.report == []
