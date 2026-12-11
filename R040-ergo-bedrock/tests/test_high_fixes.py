# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The three High findings from the security review stay closed."""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

import pytest

from tools import SANDBOX_MARKER, sandbox_available, sandbox_copy, subprocess_env

DEMO = Path(__file__).resolve().parents[1]
SAMPLE_REPO = DEMO / "sample_repo"
SHARED_EMULATOR = DEMO.parent / "_shared" / "emulator"
needs_shared = pytest.mark.skipif(not SHARED_EMULATOR.is_dir(), reason="_shared/ not present")


def test_subprocess_env_has_no_aws_variable_and_a_sandbox_home(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("AWS_PROFILE", "example")
    monkeypatch.setenv("AWS_SESSION_TOKEN", "example")
    env = subprocess_env(Path(sys.prefix))
    assert not [key for key in env if key.startswith("AWS_")]
    assert env["HOME"] == sys.prefix


def test_code_run_by_run_tests_cannot_see_aws_variables(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("AWS_SESSION_TOKEN", "example-token")
    probe = (
        "import os\n\n\n"
        "def test_probe() -> None:\n"
        "    assert not [k for k in os.environ if k.startswith('AWS_')]\n"
    )
    with sandbox_copy(SAMPLE_REPO, allow_unconfined=not sandbox_available()) as box:
        # Planted behind the tool layer's back, as model-written code would run.
        (box.root / "tests" / "test_probe.py").write_text(probe, encoding="utf-8")
        run = box.run_tests()
    assert "1 failed" in run.output  # only the intended failing test; the probe passed
    assert "test_probe" not in run.output


def _teardown(tmp_root: Path) -> subprocess.CompletedProcess[str]:
    env = {
        "PATH": os.environ["PATH"],
        "HOME": str(tmp_root),
        "TMPDIR": str(tmp_root),
        "EMULATOR_DRY_RUN": "1",
    }
    return subprocess.run(
        ["bash", str(DEMO / "teardown.sh")],
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


@needs_shared
def test_teardown_removes_only_folders_this_demo_marked(tmp_path: Path) -> None:
    mine = tmp_path / "r040-mine"
    mine.mkdir()
    (mine / SANDBOX_MARKER).touch()
    (mine / "sample_repo").mkdir()
    theirs = tmp_path / "r040-someone-elses-notes"
    theirs.mkdir()
    (theirs / "important.txt").write_text("keep", encoding="utf-8")
    link_target = tmp_path / "elsewhere"
    link_target.mkdir()
    (link_target / SANDBOX_MARKER).touch()
    (tmp_path / "r040-link").symlink_to(link_target, target_is_directory=True)

    done = _teardown(tmp_path)

    assert done.returncode == 0, done.stderr
    assert not mine.exists()
    assert (theirs / "important.txt").read_text(encoding="utf-8") == "keep"
    assert link_target.is_dir()
    assert "skipped" in done.stderr


@needs_shared
def test_dockerfile_verifies_the_package_signature_before_installing_it() -> None:
    """The shared Emulator image checks the AWS key fingerprint and the RPM signature first."""
    text = (SHARED_EMULATOR / "Dockerfile").read_text(encoding="utf-8")
    # The public fingerprint of the AWS signing key, not a secret.
    assert "98BCF336A3BE53B734E967C52E5BF49BD940F624" in text  # pragma: allowlist secret
    assert text.index("rpm --checksig") < text.index("rpm -i")
