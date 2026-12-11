# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Run teardown.sh against stub aws, gh and uv commands: no AWS, no GitHub, no network.

The scripts are copied into a temp tree (with _shared/lib/common.sh) and HOME points into it,
so the real work dir, CDK CLI cache and .cdk.out are never touched.
"""

from __future__ import annotations

import os
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Final

DEMO: Final[Path] = Path(__file__).resolve().parent.parent
COMMON: Final[Path] = DEMO.parent / "_shared" / "lib" / "common.sh"
REPO: Final[str] = "tester/sample-r076-ops-agent-code-risk"
TAG: Final[str] = "r076-ops-agent-code-risk"

FAKE_AWS: Final[str] = r"""#!/usr/bin/env bash
echo "aws $*" >> "$FAKE/calls.log"
get() {
  local k="$1"; shift
  while [[ $# -gt 0 ]]; do [[ "$1" == "$k" ]] && { echo "$2"; return; }; shift; done
}
case "$1 $2" in
  "sts get-caller-identity") echo test-account ;;
  "cloudformation describe-stacks")
    n="$(get --stack-name "$@")"; [[ -f "$FAKE/stacks/$n" ]] || exit 254; cat "$FAKE/stacks/$n" ;;
  "cloudformation delete-stack") rm -f "$FAKE/stacks/$(get --stack-name "$@")" ;;
  "cloudformation wait") ;;
  "iam get-role") [[ -f "$FAKE/roles/$(get --role-name "$@")" ]] ;;
  "lambda get-function"|"dynamodb describe-table") exit 254 ;;
  "cloudwatch describe-alarms") echo 0 ;;
  "logs describe-log-groups") [[ -f "$FAKE/loggroup" ]] && cat "$FAKE/loggroup"; exit 0 ;;
  "logs delete-log-group") rm -f "$FAKE/loggroup" ;;
  *) echo "unexpected: aws $*" >&2; exit 99 ;;
esac
"""

FAKE_GH: Final[str] = r"""#!/usr/bin/env bash
echo "gh $*" >> "$FAKE/calls.log"
case "$1 $2" in
  "auth status") ;;
  "api user") echo tester ;;
  "repo view") [[ -f "$FAKE/repo" ]] ;;
  "repo delete") [[ -f "$FAKE/repo_delete_fails" ]] && exit 1; rm -f "$FAKE/repo" ;;
  *) echo "unexpected: gh $*" >&2; exit 99 ;;
esac
"""

FAKE_UV: Final[str] = """#!/usr/bin/env bash
echo 0
"""


@dataclass(frozen=True, slots=True)
class Sandbox:
    demo: Path
    fake: Path
    home: Path
    config: Path

    @property
    def work(self) -> Path:
        return self.home / ".cache" / "sample-reinvent-recap-2026" / "r076"

    @property
    def calls(self) -> str:
        log = self.fake / "calls.log"
        return log.read_text() if log.exists() else ""


@dataclass(frozen=True, slots=True)
class Result:
    code: int
    out: str
    report: tuple[str, ...]


def _sandbox(tmp: Path, *, config: str = "github_org: tester\n") -> Sandbox:
    demo = tmp / "repo" / "R076-ops-agent-code-risk"
    demo.mkdir(parents=True)
    for name in ("lib.sh", "teardown.sh"):
        shutil.copy2(DEMO / name, demo / name)
    (tmp / "repo" / "_shared" / "lib").mkdir(parents=True)
    shutil.copy2(COMMON, tmp / "repo" / "_shared" / "lib" / "common.sh")
    fake = tmp / "fake"
    (fake / "bin").mkdir(parents=True)
    (fake / "stacks").mkdir()
    (fake / "roles").mkdir()
    for name, body in (("aws", FAKE_AWS), ("gh", FAKE_GH), ("uv", FAKE_UV)):
        p = fake / "bin" / name
        p.write_text(body)
        p.chmod(0o755)
    home = tmp / "home"
    home.mkdir()
    cfg = tmp / "config.yaml"
    cfg.write_text(config)
    return Sandbox(demo, fake, home, cfg)


def _deployed(sb: Sandbox, *, recorded: bool = True, tag: str = TAG) -> None:
    for stack in ("r076-sample-app", "r076-ops-agent-space"):
        (sb.fake / "stacks" / stack).write_text(tag + "\n")
    (sb.fake / "repo").touch()
    (sb.fake / "loggroup").write_text("/aws/lambda/r076-get-potion\n")
    (sb.work / "repo").mkdir(parents=True)
    if recorded:
        (sb.work / "state.env").write_text(f"REPO_CREATED_BY_DEMO={REPO}\n")


def _run(sb: Sandbox, *args: str) -> Result:
    report = sb.fake / "report.tsv"
    env = {
        **os.environ,
        "PATH": f"{sb.fake / 'bin'}{os.pathsep}{os.environ['PATH']}",
        "HOME": str(sb.home),
        "FAKE": str(sb.fake),
        "CONFIG_FILE": str(sb.config),
        "RECAP_TEARDOWN_REPORT": str(report),
    }
    env.pop("AWS_PROFILE", None)
    p = subprocess.run(
        ["bash", str(sb.demo / "teardown.sh"), *args],
        env=env,
        capture_output=True,
        text=True,
        stdin=subprocess.DEVNULL,
        check=False,
        timeout=60,
    )
    lines = tuple(report.read_text().splitlines()) if report.exists() else ()
    return Result(p.returncode, p.stdout + p.stderr, lines)


def _kinds(r: Result, kind: str) -> list[str]:
    return [line.split("\t")[2] for line in r.report if line.startswith(kind + "\t")]


def test_check_is_read_only(tmp_path: Path) -> None:
    sb = _sandbox(tmp_path)
    _deployed(sb)
    r = _run(sb, "--check")
    assert r.code == 0, r.out
    assert "delete" not in sb.calls
    assert (sb.fake / "stacks" / "r076-sample-app").exists()
    assert (sb.work / "state.env").exists()
    found = _kinds(r, "FOUND")
    assert f"PRIVATE GitHub repo {REPO}" in found
    assert "CloudFormation stack r076-ops-agent-space in us-west-2" in found


def test_all_removes_tagged_stacks_repo_and_work_dir(tmp_path: Path) -> None:
    sb = _sandbox(tmp_path)
    _deployed(sb)
    r = _run(sb, "--all", "--yes")
    assert r.code == 0, r.out
    assert "cloudformation delete-stack --stack-name r076-sample-app" in sb.calls
    assert "cloudformation delete-stack --stack-name r076-ops-agent-space" in sb.calls
    assert f"gh repo delete {REPO} --yes" in sb.calls
    assert not sb.work.exists()
    assert not _kinds(r, "LEFT")
    assert "log group /aws/lambda/r076-get-potion" in _kinds(r, "REMOVED")


def test_untagged_stack_and_its_log_group_are_kept(tmp_path: Path) -> None:
    sb = _sandbox(tmp_path)
    _deployed(sb, tag="None")
    r = _run(sb, "--all", "--yes")
    assert r.code == 0, r.out
    assert "delete-stack" not in sb.calls
    assert "delete-log-group" not in sb.calls
    kept = _kinds(r, "KEPT")
    assert "CloudFormation stack r076-sample-app in us-west-2" in kept
    assert "log group /aws/lambda/r076-get-potion" in kept


def test_unrecorded_repo_is_kept(tmp_path: Path) -> None:
    sb = _sandbox(tmp_path)
    _deployed(sb, recorded=False)
    r = _run(sb, "--all", "--yes")
    assert r.code == 0, r.out
    assert "repo delete" not in sb.calls
    assert f"GitHub repo {REPO}" in _kinds(r, "KEPT")


def test_failed_repo_delete_keeps_the_state_file(tmp_path: Path) -> None:
    sb = _sandbox(tmp_path)
    _deployed(sb)
    (sb.fake / "repo_delete_fails").touch()
    r = _run(sb, "--all", "--yes")
    assert r.code == 0, r.out  # report mode records LEFT and exits 0
    assert f"GitHub repo {REPO}" in _kinds(r, "LEFT")
    assert (sb.work / "state.env").read_text() == f"REPO_CREATED_BY_DEMO={REPO}\n"
    assert not (sb.work / "repo").exists()
    assert _run(sb, "--yes").code == 1  # interactive mode fails loudly


def test_unsafe_config_stops_before_any_call(tmp_path: Path) -> None:
    bad = ("name_prefix: prod", "agent_space_name: prod", "work_dir: ~", "work_dir: /tmp")
    for i, line in enumerate(bad):
        sb = _sandbox(tmp_path / str(i), config=line)
        r = _run(sb, "--all", "--yes")
        assert r.code == 1, (line, r.out)
        assert sb.calls == "", line
