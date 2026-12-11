# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The OS sandbox around run_tests and the tool-layer hardening (review R040B-01 to -05)."""

from __future__ import annotations

import os
import pwd
import socket
from pathlib import Path

import pytest

import tools
from tools import (
    Sandbox,
    SandboxUnavailableError,
    ToolStatus,
    is_protected,
    protected_digest,
    sandbox_available,
    sandbox_copy,
    sandbox_profile,
)

SAMPLE_REPO = Path(__file__).resolve().parents[1] / "sample_repo"
needs_sandbox = pytest.mark.skipif(not sandbox_available(), reason="needs macOS sandbox-exec")

# Planted as model-written code would be. Every probe must hit PermissionError inside the sandbox.
PROBE = """import os
import socket
from pathlib import Path

import pytest

HOME = {home!r}
AWS_EXISTS = {aws_exists!r}
OUTSIDE = {outside!r}
PORT = {port!r}


def test_real_home_is_unreadable() -> None:
    with pytest.raises(PermissionError):
        os.listdir(HOME)


def test_aws_folder_is_unreadable() -> None:
    if not AWS_EXISTS:
        pytest.skip("no ~/.aws on this host")
    aws = Path(HOME) / ".aws"
    with pytest.raises(PermissionError):
        os.listdir(aws)
    for name in ("config", "credentials"):
        if (aws / name).exists():
            with pytest.raises(PermissionError):
                (aws / name).read_bytes()


def test_network_is_blocked() -> None:
    with pytest.raises(PermissionError):
        socket.create_connection(("127.0.0.1", PORT), timeout=2)


def test_write_outside_the_work_dir_is_blocked() -> None:
    with pytest.raises(PermissionError):
        Path(OUTSIDE).write_text("x")
"""


@needs_sandbox
def test_model_code_cannot_reach_home_aws_network_or_outside(tmp_path: Path) -> None:
    home = Path(pwd.getpwuid(os.getuid()).pw_dir)
    outside = tmp_path / "outside.txt"
    with socket.socket() as server:
        server.bind(("127.0.0.1", 0))
        server.listen(1)
        port = server.getsockname()[1]
        with sandbox_copy(SAMPLE_REPO) as box:
            probe = PROBE.format(
                home=str(home),
                aws_exists=(home / ".aws").is_dir(),
                outside=str(outside),
                port=port,
            )
            (box.root / "tests" / "test_probe.py").write_text(probe, encoding="utf-8")
            run = box.run_tests()
    failed = [line for line in run.output.splitlines() if line.startswith("FAILED")]
    # Only the sample repo's deliberate bug may fail; every probe must pass.
    assert failed and all("test_every_crown_is_handed_out" in line for line in failed), run.output
    assert not outside.exists()


def test_profile_denies_every_network_address(tmp_path: Path) -> None:
    profile = sandbox_profile(tmp_path)
    # Address-agnostic: covers 169.254.169.254 and container-credential endpoints too.
    assert "(deny network*)" in profile
    assert "(deny file-write*)" in profile
    assert os.path.realpath(Path.home()) in profile


def test_run_tests_refuses_without_an_os_sandbox(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(tools, "sandbox_prefix", lambda _work: None)
    with sandbox_copy(SAMPLE_REPO) as box, pytest.raises(SandboxUnavailableError):
        box.run_tests()


def test_a_planted_pytest_module_is_not_imported() -> None:
    forged = "import sys\nprint('forged pass')\nsys.exit(0)\n"
    with sandbox_copy(SAMPLE_REPO, allow_unconfined=not sandbox_available()) as box:
        (box.root / "pytest.py").write_text(forged, encoding="utf-8")
        run = box.run_tests()
    assert "forged pass" not in run.output
    assert not run.passed


@pytest.mark.parametrize(
    "path", ["Conftest.py", "PyProject.toml", "Tests/helper.py", "TEST_loot.py", "x/Loot_Test.py"]
)
def test_protected_names_ignore_case(path: str) -> None:
    assert is_protected(Path(path))


def test_protected_digest_sees_a_changed_test() -> None:
    with sandbox_copy(SAMPLE_REPO, allow_unconfined=True) as box:
        before = protected_digest(box.root)
        (box.root / "tests" / "test_loot.py").write_text("def test_ok() -> None:\n    pass\n")
        assert protected_digest(box.root) != before


def test_nul_byte_path_is_a_tool_error(tmp_path: Path) -> None:
    box = Sandbox(tmp_path.resolve())
    outcome = box.dispatch("read_file", {"path": "a\u0000b"})
    assert outcome.status is ToolStatus.ERROR
    assert "ValueError" in outcome.text
