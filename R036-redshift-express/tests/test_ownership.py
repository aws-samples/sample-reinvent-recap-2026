# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Ownership guard: the scripts never change a stack that this sample did not tag demo=<prefix>.

A fake `aws`, `cdk`, `npm` and `uv` on PATH record every call, so the tests run offline and prove
what was (not) called. The scripts run from a copy in a temporary folder.
"""

from __future__ import annotations

import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Final

import pytest

DEMO_DIR: Final[Path] = Path(__file__).resolve().parent.parent
SCRIPTS: Final[tuple[str, ...]] = ("lib.sh", "run.sh", "setup.sh", "teardown.sh")
STACK_TAG_CHECK: Final[str] = "set -euo pipefail; source lib.sh; assert_stack_ours r036-data"

FAKE_AWS: Final[str] = """#!/usr/bin/env bash
echo "$*" >> "$FAKE_AWS_LOG"
case "$1 $2" in
  "sts get-caller-identity") echo "arn:aws:iam::123456789012:role/example" ;;
  "cloudformation describe-stacks")
    case "$FAKE_STACK" in
      absent) echo "ValidationError: Stack with id x does not exist" >&2; exit 254 ;;
      denied) echo "An error occurred (AccessDenied): not allowed" >&2; exit 254 ;;
      *) echo "$FAKE_STACK" ;;
    esac ;;
  "ec2 describe-vpcs") echo "vpc-1" ;;
  "ec2 describe-subnets") echo "subnet-a subnet-b" ;;
  "ec2 describe-security-groups") echo "sg-1" ;;
  *) ;;
esac
"""

FAKE_CDK: Final[str] = """#!/usr/bin/env bash
echo "$*" >> "$FAKE_CDK_LOG"
[[ "$1" == "--version" ]] && echo "2.1149.0 (build 0)"
exit 0
"""


@dataclass(frozen=True, slots=True)
class Sandbox:
    demo: Path
    env: dict[str, str]
    aws_log: Path
    cdk_log: Path


def write_script(path: Path, body: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(body)
    path.chmod(0o755)


@pytest.fixture
def sandbox(tmp_path: Path) -> Sandbox:
    demo = tmp_path / "R036-redshift-express"
    (demo / "cdk").mkdir(parents=True)  # the scripts cd here before calling the fake cdk
    for name in SCRIPTS:
        shutil.copy(DEMO_DIR / name, demo / name)
    shared = tmp_path / "_shared/lib"
    shared.mkdir(parents=True)
    shutil.copy(DEMO_DIR.parent / "_shared/lib/common.sh", shared / "common.sh")
    fakebin = tmp_path / "bin"
    write_script(fakebin / "aws", FAKE_AWS)
    write_script(fakebin / "npm", "#!/usr/bin/env bash\n")
    write_script(fakebin / "uv", "#!/usr/bin/env bash\n")
    cdk = tmp_path / ".cache/sample-reinvent-recap-2026/r036-cdk-cli/node_modules/.bin/cdk"
    write_script(cdk, FAKE_CDK)
    aws_log, cdk_log = tmp_path / "aws.log", tmp_path / "cdk.log"
    env = {
        "PATH": f"{fakebin}:/usr/bin:/bin",
        "HOME": str(tmp_path),
        "FAKE_AWS_LOG": str(aws_log),
        "FAKE_CDK_LOG": str(cdk_log),
    }
    return Sandbox(demo, env, aws_log, cdk_log)


def bash(sandbox: Sandbox, script: str, stack: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["/bin/bash", "-c", script],
        env={**sandbox.env, "FAKE_STACK": stack},
        cwd=sandbox.demo,
        capture_output=True,
        text=True,
        check=False,
    )


def calls(log: Path) -> str:
    return log.read_text() if log.exists() else ""


@pytest.mark.parametrize("stack", ["absent", "r036"])
def test_absent_or_tagged_stack_is_ours(sandbox: Sandbox, stack: str) -> None:
    done = bash(sandbox, STACK_TAG_CHECK, stack)
    assert done.returncode == 0, done.stderr


@pytest.mark.parametrize(
    ("stack", "message"),
    [
        ("None", "not tagged demo=r036"),
        ("someone-else", "not tagged demo=r036"),
        ("denied", "ownership is unknown"),
    ],
)
def test_foreign_or_unreadable_stack_is_refused(sandbox: Sandbox, stack: str, message: str) -> None:
    done = bash(sandbox, STACK_TAG_CHECK, stack)
    assert done.returncode != 0
    assert message in done.stderr


def test_teardown_changes_nothing_when_a_stack_is_foreign(sandbox: Sandbox) -> None:
    done = bash(sandbox, "./teardown.sh --yes", "someone-else")
    assert done.returncode != 0
    assert "not tagged demo=r036" in done.stderr
    assert "destroy" not in calls(sandbox.cdk_log)
    seen = calls(sandbox.aws_log)
    for forbidden in ("s3", "put-bucket-logging", "delete"):
        assert forbidden not in seen


def test_setup_does_not_deploy_over_a_foreign_stack(sandbox: Sandbox) -> None:
    done = bash(sandbox, "./setup.sh --yes", "someone-else")
    assert done.returncode != 0
    assert "deploy" not in calls(sandbox.cdk_log)


def test_run_does_not_deploy_over_a_foreign_baseline_stack(sandbox: Sandbox) -> None:
    out = sandbox.demo / "out"
    out.mkdir()
    (out / "contracts.parquet").touch()
    (out / "state.env").write_text("BUCKET=bucket-1\nEXPECTED_ROWS=1\n")
    done = bash(sandbox, "./run.sh", "someone-else")
    assert done.returncode != 0
    assert "not tagged demo=r036" in done.stderr
    assert "deploy" not in calls(sandbox.cdk_log)
    assert "destroy" not in calls(sandbox.cdk_log)


def test_load_state_reads_values_and_never_runs_the_file(sandbox: Sandbox, tmp_path: Path) -> None:
    out = sandbox.demo / "out"
    out.mkdir()
    marker = tmp_path / "pwned"
    (out / "state.env").write_text(
        f"BUCKET=r036-data-bucket-1\nEXPECTED_ROWS=42\ntouch {marker}\nBUCKET2=$(touch {marker})\n"
    )
    done = bash(sandbox, 'source lib.sh; load_state; echo "$BUCKET $EXPECTED_ROWS"', "absent")
    assert done.returncode == 0, done.stderr
    assert done.stdout.strip() == "r036-data-bucket-1 42"
    assert not marker.exists()


def test_load_state_ignores_a_value_with_a_command(sandbox: Sandbox, tmp_path: Path) -> None:
    out = sandbox.demo / "out"
    out.mkdir()
    marker = tmp_path / "pwned"
    (out / "state.env").write_text(f"EXPECTED_ROWS=$(touch {marker})\n")
    done = bash(sandbox, 'source lib.sh; load_state; echo "[$EXPECTED_ROWS]"', "absent")
    assert done.stdout.strip() == "[]"
    assert not marker.exists()


@pytest.mark.parametrize(
    ("line", "message"),
    [
        ("prefix: r036-x", "prefix must be"),
        ("glue_table: 't\"; DROP'", "glue_table must be"),
        ("glue_database: a.b", "glue_database must be"),
        ("rows: a[$(id)]", "rows must be"),
        ("rows: 10000001", "rows must be"),
        ("base_rpu: 2", "base_rpu must be"),
        ("base_rpu: 10000", "base_rpu must be"),
        ("run_baseline: yes", "run_baseline must be"),
        ("cdk_cli_version: latest", "cdk_cli_version must be"),
    ],
)
def test_bad_config_value_is_refused(
    sandbox: Sandbox, tmp_path: Path, line: str, message: str
) -> None:
    config = tmp_path / "config.yaml"
    config.write_text(line + "\n")
    done = subprocess.run(
        ["/bin/bash", "-c", "source lib.sh"],
        env={**sandbox.env, "FAKE_STACK": "absent", "CONFIG_FILE": str(config)},
        cwd=sandbox.demo,
        capture_output=True,
        text=True,
        check=False,
    )
    assert done.returncode != 0
    assert message in done.stderr


def test_teardown_without_baseline_stack_skips_vpc_lookup(sandbox: Sandbox) -> None:
    done = bash(sandbox, "./teardown.sh --yes", "absent")
    assert "describe-vpcs" not in calls(sandbox.aws_log)
    destroys = [c for c in calls(sandbox.cdk_log).splitlines() if c.startswith("destroy")]
    assert len(destroys) == 1, done.stderr
    assert destroys[0].startswith("destroy r036-data")


def test_run_asks_before_the_classic_workgroup(sandbox: Sandbox) -> None:
    out = sandbox.demo / "out"
    out.mkdir()
    (out / "contracts.parquet").touch()
    (out / "state.env").write_text("BUCKET=bucket-1\nEXPECTED_ROWS=1\n")
    done = subprocess.run(
        ["/bin/bash", "-c", "./run.sh </dev/null"],
        env={**sandbox.env, "FAKE_STACK": "absent"},
        cwd=sandbox.demo,
        capture_output=True,
        text=True,
        check=False,
    )
    assert done.returncode != 0
    assert "Stopped, nothing changed" in done.stderr
    assert "deploy" not in calls(sandbox.cdk_log)
