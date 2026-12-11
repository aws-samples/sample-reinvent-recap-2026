# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""setup.sh and teardown.sh touch only what this demo created.

Both scripts run for real, in a temp copy of the demo, against stub `aws`, `uv`, `sleep` and `pkill`
commands that keep their state in files and log every call. Nothing reaches AWS.
"""

from __future__ import annotations

import os
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Final

import pytest

DEMO: Final[Path] = Path(__file__).resolve().parent.parent
ROLE: Final[str] = "r075-experiments-role"
GROUP: Final[str] = "/aws/cloudwatch/experiments/r075-support-gate"
GROUP_KEY: Final[str] = "_aws_cloudwatch_experiments_r075-support-gate"
EVAL_KEY: Final[str] = "_aws_cloudwatch_evaluations_results_r075-support-agent"
ROLE_ARN: Final[str] = f"arn:aws:iam::123456789012:role/{ROLE}"
MUTATING: Final[tuple[str, ...]] = (
    "iam create-role",
    "iam put-role-policy",
    "iam delete-role",
    "iam delete-role-policy",
    "logs create-log-group",
    "logs put-retention-policy",
    "logs delete-log-group",
)

AWS_STUB = r"""#!/usr/bin/env bash
S="$STUB_DIR"
echo "$*" >> "$S/calls.log"
arg_after() {
  while [[ $# -gt 1 ]]; do [[ "$1" == "$A" ]] && { echo "$2"; return; }; shift; done
}
key() { echo "${1//\//_}"; }
case "$1 $2" in
  "sts get-caller-identity")
    if [[ "$*" == *Account* ]]; then echo 123456789012
    else echo arn:aws:sts::123456789012:assumed-role/Demo/x; fi ;;
  "xray get-trace-segment-destination") printf 'CloudWatchLogs\tACTIVE\n' ;;
  "bedrock get-inference-profile") ;;
  "iam get-role") [[ -f "$S/role" ]] || exit 255 ;;
  "iam list-role-tags") if [[ -f "$S/role_tag" ]]; then echo 1; else echo 0; fi ;;
  "iam list-roles") if [[ -f "$S/role" ]]; then echo r075-experiments-role; fi ;;
  "iam create-role") touch "$S/role" "$S/role_tag" ;;
  "iam delete-role") rm -f "$S/role" "$S/role_tag" ;;
  "logs describe-log-groups")
    A=--log-group-name-prefix; n="$(arg_after "$@")"
    if [[ -f "$S/lg_$(key "$n")" ]]; then
      if [[ "$*" == *"length("* ]]; then echo 1; else echo "$n"; fi
    elif [[ "$*" == *"length("* ]]; then echo 0; fi ;;
  "logs list-tags-for-resource")
    A=--resource-arn; arn="$(arg_after "$@")"; n="/${arn#*log-group:/}"
    if [[ -f "$S/lgtag_$(key "$n")" ]]; then echo r075; else echo None; fi ;;
  "logs create-log-group")
    A=--log-group-name; n="$(arg_after "$@")"; touch "$S/lg_$(key "$n")" "$S/lgtag_$(key "$n")" ;;
  "logs delete-log-group")
    A=--log-group-name; n="$(arg_after "$@")"; rm -f "$S/lg_$(key "$n")" "$S/lgtag_$(key "$n")" ;;
esac
exit 0
"""

# `uv run --quiet experiments ...` answers from canned JSON files.
# `uv run --quiet python ...` runs python3.
UV_STUB = r"""#!/usr/bin/env bash
S="$STUB_DIR"
echo "uv $*" >> "$S/calls.log"
[[ "$1" == "sync" ]] && exit 0
shift 2
if [[ "$1" == "python" ]]; then shift; exec python3 -B "$@"; fi
shift
case "$1" in
  --version) echo experiments-stub ;;
  list) cat "$S/exp_list.json" ;;
  get) [[ -f "$S/exp_deleted_$2" ]] && exit 1; cat "$S/exp_get_$2.json" ;;
  delete) touch "$S/exp_deleted_$2" ;;
esac
exit 0
"""


@dataclass(frozen=True, slots=True)
class Result:
    code: int
    out: str
    calls: tuple[str, ...]

    def mutated(self) -> tuple[str, ...]:
        return tuple(c for c in self.calls if c.startswith(MUTATING))


class Sandbox:
    """A temp copy of the demo scripts plus stub commands. The real demo folder is never touched."""

    def __init__(self, root: Path) -> None:
        self.state = root / "state"
        self.state.mkdir()
        self.demo = root / "demo"
        self.demo.mkdir()
        for name in ("lib.sh", "setup.sh", "teardown.sh", "config.example.yaml"):
            shutil.copy(DEMO / name, self.demo / name)
        shutil.copytree(DEMO / "iam", self.demo / "iam")
        shutil.copytree(DEMO.parent / "_shared", root / "_shared")
        (self.state / "exp_list.json").write_text("[]", encoding="utf-8")
        self.bin = root / "bin"
        self.bin.mkdir()
        for name, body in (
            ("aws", AWS_STUB),
            ("uv", UV_STUB),
            ("sleep", "#!/bin/sh\n"),
            ("pkill", "#!/bin/sh\n"),
        ):
            path = self.bin / name
            path.write_text(body, encoding="utf-8")
            path.chmod(0o755)

    def put(self, *names: str) -> None:
        for name in names:
            (self.state / name).touch()

    def write_json(self, name: str, text: str) -> None:
        (self.state / name).write_text(text, encoding="utf-8")

    def run(self, script: str, *args: str) -> Result:
        env = {
            **os.environ,
            "PATH": f"{self.bin}{os.pathsep}{os.environ['PATH']}",
            "STUB_DIR": str(self.state),
            "AWS_PROFILE": "",
        }
        done = subprocess.run(
            ["bash", str(self.demo / script), *args],
            cwd=self.demo,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        log = self.state / "calls.log"
        calls = tuple(log.read_text(encoding="utf-8").splitlines()) if log.exists() else ()
        return Result(done.returncode, done.stdout + done.stderr, calls)


def experiment(service: str, role_arn: str) -> str:
    return (
        '{"experimentId": "exp-1", "name": "r075-support-gate", '
        f'"target": {{"serviceName": "{service}", "environment": "demo"}}, '
        f'"experimentConfig": {{"dataset": {{"executionRoleArn": "{role_arn}"}}}}}}'
    )


@pytest.fixture
def box(tmp_path: Path) -> Sandbox:
    if not (DEMO.parent / "_shared" / "lib" / "common.sh").is_file():
        pytest.skip("lib.sh sources ../_shared/lib/common.sh, which is not in this checkout")
    return Sandbox(tmp_path)


def test_setup_refuses_a_role_it_did_not_create(box: Sandbox) -> None:
    box.put("role")  # exists, no demo tag
    result = box.run("setup.sh", "--yes")
    assert result.code != 0
    assert "did not create it" in result.out
    assert result.mutated() == ()


def test_setup_refuses_a_log_group_it_did_not_create(box: Sandbox) -> None:
    box.put(f"lg_{GROUP_KEY}")  # exists, no demo tag
    result = box.run("setup.sh", "--yes")
    assert result.code != 0
    assert "did not create it" in result.out
    assert result.mutated() == ()


def test_setup_creates_then_reuses_its_own_resources(box: Sandbox) -> None:
    first = box.run("setup.sh", "--yes")
    assert first.code == 0, first.out
    assert "in account 123456789012" in first.out
    assert any(c.startswith("iam create-role") for c in first.calls)
    assert any(c.startswith("logs put-retention-policy") for c in first.calls)
    assert (box.state / f"lgtag_{GROUP_KEY}").exists()
    again = box.run("setup.sh", "--yes")
    assert again.code == 0, again.out


def test_teardown_leaves_a_role_and_log_group_without_the_tag(box: Sandbox) -> None:
    box.put("role", f"lg_{GROUP_KEY}")
    result = box.run("teardown.sh", "--yes")
    assert result.code == 0, result.out
    assert f"SKIP  role {ROLE}" in result.out
    assert f"SKIP  log group {GROUP}" in result.out
    assert "2 resource(s) were not touched" in result.out
    assert result.mutated() == ()
    assert (box.state / "role").exists()


def test_teardown_deletes_what_it_owns(box: Sandbox) -> None:
    box.put("role", "role_tag", f"lg_{GROUP_KEY}", f"lgtag_{GROUP_KEY}", f"lg_{EVAL_KEY}")
    box.write_json("exp_list.json", f"[{experiment('r075-support-agent', ROLE_ARN)}]")
    box.write_json("exp_get_exp-1.json", experiment("r075-support-agent", ROLE_ARN))
    result = box.run("teardown.sh", "--yes")
    assert result.code == 0, result.out
    assert "Teardown complete" in result.out
    assert (box.state / "exp_deleted_exp-1").exists()
    assert not (box.state / "role").exists()
    assert not (box.state / f"lg_{GROUP_KEY}").exists()
    assert not (box.state / f"lg_{EVAL_KEY}").exists()


def test_teardown_leaves_the_evaluation_log_group_without_our_experiment(box: Sandbox) -> None:
    box.put(f"lg_{EVAL_KEY}")  # same service name, but no experiment of this demo to delete
    result = box.run("teardown.sh", "--yes")
    assert result.code == 0, result.out
    assert "SKIP  log group /aws/cloudwatch/evaluations/results/r075-support-agent" in result.out
    assert "1 resource(s) were not touched" in result.out
    assert result.mutated() == ()
    assert (box.state / f"lg_{EVAL_KEY}").exists()


def test_teardown_shows_the_account_before_deleting(box: Sandbox) -> None:
    result = box.run("teardown.sh", "--yes")
    assert result.code == 0, result.out
    assert "account 123456789012" in result.out


def test_teardown_skips_an_experiment_with_the_same_name_but_another_role(box: Sandbox) -> None:
    foreign = "arn:aws:iam::123456789012:role/someone-elses-role"
    box.write_json("exp_list.json", f"[{experiment('r075-support-agent', foreign)}]")
    box.write_json("exp_get_exp-1.json", experiment("r075-support-agent", foreign))
    result = box.run("teardown.sh", "--yes")
    assert result.code == 0, result.out
    assert "SKIP  experiment exp-1" in result.out
    assert "1 resource(s) were not touched" in result.out
    assert not (box.state / "exp_deleted_exp-1").exists()


@pytest.mark.parametrize(
    ("key", "value"),
    [
        ("results_log_group", "/aws/cloudwatch/*"),
        ("results_log_group", "/aws/cloudwatch/experiments/other-name"),
        ("execution_role", "admin-role"),
        ("experiment", "someone-elses-experiment"),
        ("service_name", "r075-agent;id"),
        ("region", "us-west-2|g;s|x"),
        ("agent_port", "8075/../x"),
    ],
)
def test_config_values_outside_the_prefix_are_rejected_before_any_aws_call(
    box: Sandbox, key: str, value: str
) -> None:
    (box.demo / "config.yaml").write_text(f"{key}: {value}\n", encoding="utf-8")
    result = box.run("teardown.sh", "--yes")
    assert result.code != 0
    assert key in result.out
    assert result.calls == ()
