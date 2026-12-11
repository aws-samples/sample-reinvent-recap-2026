# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from pathlib import Path

import pytest

from tools import (
    ProtectedFileError,
    Sandbox,
    SandboxError,
    ToolStatus,
    sandbox_available,
    sandbox_copy,
    unified_diff,
)

SAMPLE_REPO = Path(__file__).resolve().parents[1] / "sample_repo"


@pytest.fixture
def sandbox(tmp_path: Path) -> Sandbox:
    root = (tmp_path / "repo").resolve()
    (root / "tests").mkdir(parents=True)
    (root / "code.py").write_text("x = 1\n")
    (root / "tests" / "test_code.py").write_text("def test_x() -> None:\n    assert True\n")
    (tmp_path / "secret.txt").write_text("outside")
    return Sandbox(root)


@pytest.mark.parametrize("path", ["../secret.txt", "tests/../../secret.txt", "/etc/passwd", ""])
def test_paths_outside_the_sandbox_are_rejected(sandbox: Sandbox, path: str) -> None:
    with pytest.raises(SandboxError):
        sandbox.read_file(path)
    with pytest.raises(SandboxError):
        sandbox.write_file(path, "pwned")


def test_symlink_out_of_the_sandbox_is_rejected(sandbox: Sandbox) -> None:
    (sandbox.root / "link.txt").symlink_to(sandbox.root.parent / "secret.txt")
    with pytest.raises(SandboxError, match="escapes"):
        sandbox.read_file("link.txt")


@pytest.mark.parametrize(
    "path",
    ["tests/test_code.py", "tests/new_helper.py", "test_x.py", "conftest.py", "pyproject.toml"],
)
def test_test_files_and_test_config_are_read_only(sandbox: Sandbox, path: str) -> None:
    with pytest.raises(ProtectedFileError):
        sandbox.write_file(path, "def test_x() -> None:\n    pass\n")


def test_write_then_read_inside_the_sandbox(sandbox: Sandbox) -> None:
    sandbox.write_file("code.py", "x = 2\n")
    assert sandbox.read_file("code.py") == "x = 2\n"


def test_dispatch_turns_errors_into_tool_results(sandbox: Sandbox) -> None:
    refused = sandbox.dispatch("write_file", {"path": "tests/test_code.py", "content": ""})
    assert refused.status is ToolStatus.ERROR
    assert "Fix the code, not the test" in refused.text
    assert sandbox.dispatch("rm_rf", {}).status is ToolStatus.ERROR
    assert sandbox.dispatch("read_file", {"path": 3}).status is ToolStatus.ERROR


def test_sample_repo_fails_before_the_fix() -> None:
    with sandbox_copy(SAMPLE_REPO, allow_unconfined=not sandbox_available()) as box:
        run = box.run_tests()
    assert not run.passed
    assert "test_every_crown_is_handed_out" in run.output
    assert "1 failed, 2 passed" in run.summary


def test_sandbox_copy_leaves_the_original_alone_and_diffs_changes() -> None:
    original = (SAMPLE_REPO / "loot.py").read_text()
    with sandbox_copy(SAMPLE_REPO) as box:
        box.write_file("loot.py", original.replace("share = ", "share: int = "))
        diff = unified_diff(SAMPLE_REPO, box.root)
        root = box.root
    assert not root.exists()
    assert (SAMPLE_REPO / "loot.py").read_text() == original
    assert diff.startswith("--- a/loot.py\n+++ b/loot.py\n")
    assert "+    share: int = crowns // party_size" in diff
