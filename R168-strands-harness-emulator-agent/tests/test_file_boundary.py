# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The file tools (read, write, edit) reach the host through EmulatorShell, which must fence them in.

Everything here happens under a temporary folder (tests/run-tests.sh runs it from /tmp), so the demo
folder is never written to.
"""

import asyncio
import os
import sys
import tempfile
from collections.abc import Awaitable
from pathlib import Path
from typing import TypeVar

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import agent

T = TypeVar("T")


def attempt(coro: Awaitable[T]) -> str:
    """'ok' when the call worked, 'denied' on PermissionError, the exception name otherwise."""
    try:
        asyncio.run(coro)  # type: ignore[arg-type]
    except PermissionError:
        return "denied"
    except Exception as exc:  # noqa: BLE001 - the test reports any other failure by name
        return type(exc).__name__
    return "ok"


def main() -> None:
    failed = 0
    with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as outside:
        work = Path(tmp).resolve()
        secret = Path(outside).resolve() / "credentials"
        secret.write_text("not a real secret\n", encoding="utf-8")
        (work / "escape").symlink_to(
            Path(outside).resolve()
        )  # a link inside the folder that points out
        shell = agent.EmulatorShell(9399, work)
        os.chdir(
            work
        )  # the demo does the same: relative paths resolve against the work directory
        checks = {
            "write inside": (shell.write_file(str(work / "a.txt"), b"hi"), "ok"),
            "read inside": (shell.read_file(str(work / "a.txt")), "ok"),
            "write in a new subfolder": (
                shell.write_file(str(work / "sub" / "b.txt"), b"hi"),
                "ok",
            ),
            "relative path resolves inside": (shell.read_file("a.txt"), "ok"),
            "list inside": (shell.list_files(str(work)), "ok"),
            "read outside": (shell.read_file(str(secret)), "denied"),
            "write outside": (
                shell.write_file(str(Path(outside) / "x"), b"no"),
                "denied",
            ),
            "remove outside": (shell.remove_file(str(secret)), "denied"),
            "list outside": (shell.list_files(outside), "denied"),
            "dot-dot out of the folder": (
                shell.read_file(str(work / ".." / secret.parent.name / "credentials")),
                "denied",
            ),
            "symlink out of the folder": (
                shell.read_file(str(work / "escape" / "credentials")),
                "denied",
            ),
            "the real home folder": (
                shell.read_file(str(Path.home() / ".aws" / "credentials")),
                "denied",
            ),
        }
        for name, item in checks.items():
            if item is None:
                continue
            call, want = item
            got = attempt(call)
            if got != want:
                print(f"FAIL {name}: got {got}, want {want}")
                failed += 1
        if secret.read_text(encoding="utf-8") != "not a real secret\n":
            print("FAIL the file outside the work directory was changed")
            failed += 1
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
