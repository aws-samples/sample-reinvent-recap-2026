# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The three tools the model may call, locked inside a temporary copy of sample_repo.

The sandbox is the guardrail, not the prompt: whatever the model asks for, a path that resolves
outside the copy is refused, and test files and test configuration cannot be written.

run_tests imports and runs the Python the model wrote, as you. Two layers keep your credentials
away from it: the test process gets no AWS_* variable and a HOME inside the copy, and on macOS it
runs under sandbox-exec with no network (so no metadata or container-credential endpoint), no reads
under your real home (so no ~/.aws by absolute path) and writes only inside the temporary folder.
Without sandbox-exec the step is refused unless the caller opts in (--allow-unsandboxed). Treat it
as a guard, not a security boundary: sandbox-exec is deprecated by Apple and the code still runs as
you. Run the demo in a disposable environment with a least-privilege profile.
"""

from __future__ import annotations

import difflib
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Iterator, Mapping
from contextlib import contextmanager
from dataclasses import dataclass
from enum import StrEnum
from pathlib import Path
from typing import TYPE_CHECKING, Final

if TYPE_CHECKING:
    from mypy_boto3_bedrock_runtime.type_defs import ToolConfigurationTypeDef

MAX_READ_BYTES: Final[int] = 100_000
MAX_WRITE_BYTES: Final[int] = 100_000
TEST_TIMEOUT_SECONDS: Final[int] = 60
OUTPUT_TAIL_CHARS: Final[int] = 4_000
# Editing pytest configuration is another way to "change the test" (deselect it, add -k ...).
PROTECTED_NAMES: Final[frozenset[str]] = frozenset(
    {"conftest.py", "pyproject.toml", "pytest.ini", "setup.cfg", "tox.ini"}
)
IGNORED_PARTS: Final[frozenset[str]] = frozenset({"__pycache__", ".pytest_cache"})
# The test subprocess gets these variables and nothing else: no AWS_* session for the model's code.
PASSED_ENV: Final[tuple[str, ...]] = ("PATH", "LANG", "LC_ALL", "SYSTEMROOT")
# teardown.sh deletes only temp folders that hold this file, so it never touches anyone else's.
SANDBOX_MARKER: Final[str] = ".ergo-demo-sandbox"


class SandboxError(Exception):
    """The model asked for a path outside the sandbox, or one that does not exist."""


class ProtectedFileError(SandboxError):
    """The model tried to write a test file or test configuration."""


class SandboxUnavailableError(Exception):
    """No OS sandbox on this machine, and the caller did not opt in to running without one."""


class ToolStatus(StrEnum):
    SUCCESS = "success"
    ERROR = "error"


@dataclass(frozen=True, slots=True)
class ToolOutcome:
    status: ToolStatus
    text: str


@dataclass(frozen=True, slots=True)
class TestRun:
    passed: bool
    exit_code: int
    timed_out: bool
    output: str

    @property
    def summary(self) -> str:
        if self.timed_out:
            return f"timed out after {TEST_TIMEOUT_SECONDS}s"
        lines = [line for line in self.output.strip().splitlines() if line.strip()]
        return lines[-1].strip("= ") if lines else f"exit code {self.exit_code}"


def is_protected(relative: Path) -> bool:
    """True for test files and test configuration, which the agent must not change.

    Case-insensitive: on macOS and Windows `Conftest.py` opens `conftest.py`.
    """
    parts = [part.casefold() for part in relative.parts]
    name = parts[-1] if parts else ""
    return (
        "tests" in parts[:-1]
        or name.startswith("test_")
        or name.endswith("_test.py")
        or name in PROTECTED_NAMES
    )


def protected_digest(root: Path) -> frozenset[tuple[str, str]]:
    """(path, sha256) of every test file and test config under `root`, to detect any change."""
    entries: set[tuple[str, str]] = set()
    for path in root.rglob("*"):
        relative = path.relative_to(root)
        if path.is_file() and is_protected(relative):
            entries.add((str(relative), hashlib.sha256(path.read_bytes()).hexdigest()))
    return frozenset(entries)


def subprocess_env(root: Path) -> dict[str, str]:
    """The environment for the test subprocess: an allowlist, HOME and TMPDIR inside the sandbox."""
    env = {key: value for key in PASSED_ENV if (value := os.environ.get(key)) is not None}
    env["HOME"] = str(root)
    env["TMPDIR"] = str(root.parent)  # the only place sandbox-exec lets the tests write
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def _sbpl(path: str) -> str:
    """Quote a path as an SBPL string literal."""
    return '"' + path.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _real_homes() -> frozenset[str]:
    import pwd  # Unix only, so imported here: this is reached on macOS only

    homes = {pwd.getpwuid(os.getuid()).pw_dir, str(Path.home())}
    return frozenset(os.path.realpath(home) for home in homes)


def sandbox_profile(work: Path) -> str:
    """sandbox-exec profile: no network, no reads under the real home, writes only in `work`."""
    reads = sorted({os.path.realpath(p) for p in (sys.prefix, sys.base_prefix, work)})
    allowed_reads = " ".join(f"(subpath {_sbpl(r)})" for r in reads)
    denied_reads = " ".join(f"(subpath {_sbpl(h)})" for h in sorted(_real_homes()))
    return "\n".join(
        (
            "(version 1)",
            "(allow default)",
            "(deny network*)",
            f"(deny file-read-data {denied_reads})",
            f"(allow file-read-data {allowed_reads})",
            "(deny file-write*)",
            f'(allow file-write* (subpath {_sbpl(os.path.realpath(work))}) (literal "/dev/null"))',
        )
    )


def sandbox_available() -> bool:
    return sys.platform == "darwin" and shutil.which("sandbox-exec") is not None


def sandbox_prefix(work: Path) -> tuple[str, ...] | None:
    """Command prefix that confines the test step, or None without a supported OS sandbox."""
    exe = shutil.which("sandbox-exec") if sys.platform == "darwin" else None
    return None if exe is None else (exe, "-p", sandbox_profile(work))


@dataclass(frozen=True, slots=True)
class Sandbox:
    """A directory the tools may touch. Everything outside `root` is out of reach."""

    root: Path
    allow_unconfined: bool = False  # run tests without an OS sandbox (disposable machines only)

    def resolve(self, path: str) -> Path:
        """Map a model-supplied relative path to a real path inside the sandbox.

        Raises:
            SandboxError: if the path is empty, absolute, or resolves outside the sandbox
                (including through `..` or a symlink).
        """
        if not path.strip():
            raise SandboxError("path is empty")
        candidate = Path(path)
        if candidate.is_absolute():
            raise SandboxError(f"absolute paths are not allowed: {path}")
        resolved = (self.root / candidate).resolve()
        if not resolved.is_relative_to(self.root):
            raise SandboxError(f"path escapes the sandbox: {path}")
        return resolved

    def read_file(self, path: str) -> str:
        target = self.resolve(path)
        if not target.is_file():
            raise SandboxError(f"no such file: {path}. Files: {', '.join(self.list_files())}")
        data = target.read_bytes()[:MAX_READ_BYTES]
        return data.decode("utf-8", errors="replace")

    def write_file(self, path: str, content: str) -> str:
        target = self.resolve(path)
        relative = target.relative_to(self.root)
        if is_protected(relative):
            raise ProtectedFileError(
                f"{relative} is a test file or test configuration. Fix the code, not the test."
            )
        encoded = content.encode("utf-8")
        if len(encoded) > MAX_WRITE_BYTES:
            raise SandboxError(f"content is larger than {MAX_WRITE_BYTES} bytes")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(encoded)
        return f"wrote {len(encoded)} bytes to {relative}"

    def run_tests(self) -> TestRun:
        """Run pytest on the copy, confined by the OS sandbox.

        Raises:
            SandboxUnavailableError: if there is no OS sandbox and `allow_unconfined` is False.
        """
        prefix = sandbox_prefix(self.root.parent)
        if prefix is None:
            if not self.allow_unconfined:
                raise SandboxUnavailableError(
                    "no supported OS sandbox (macOS sandbox-exec) on this machine; pass "
                    "--allow-unsandboxed only inside a disposable VM or container"
                )
            prefix = ()
        # -P: the model-writable copy is not put on sys.path, so a planted pytest.py cannot run.
        argv = [*prefix, sys.executable, "-P", "-m", "pytest", "-q", "--no-header"]
        try:
            done = subprocess.run(  # fixed argv, no shell: nothing from the model reaches it
                [*argv, "-p", "no:cacheprovider"],
                cwd=self.root,
                env=subprocess_env(self.root),
                capture_output=True,
                text=True,
                timeout=TEST_TIMEOUT_SECONDS,
                check=False,
            )
        except subprocess.TimeoutExpired:
            return TestRun(passed=False, exit_code=-1, timed_out=True, output="")
        output = (done.stdout + done.stderr)[-OUTPUT_TAIL_CHARS:]
        return TestRun(
            passed=done.returncode == 0, exit_code=done.returncode, timed_out=False, output=output
        )

    def list_files(self) -> tuple[str, ...]:
        return tuple(
            str(p.relative_to(self.root))
            for p in sorted(self.root.rglob("*"))
            if p.is_file() and not IGNORED_PARTS.intersection(p.relative_to(self.root).parts)
        )

    def dispatch(self, name: str, tool_input: Mapping[str, object]) -> ToolOutcome:
        """Run one tool call. Tool failures go back to the model as an error result."""
        try:
            match name:
                case "read_file":
                    return ToolOutcome(ToolStatus.SUCCESS, self.read_file(_str(tool_input, "path")))
                case "write_file":
                    message = self.write_file(_str(tool_input, "path"), _str(tool_input, "content"))
                    return ToolOutcome(ToolStatus.SUCCESS, message)
                case "run_tests":
                    run = self.run_tests()
                    return ToolOutcome(ToolStatus.SUCCESS, run.output or run.summary)
                case _:
                    return ToolOutcome(ToolStatus.ERROR, f"unknown tool: {name}")
        except SandboxError as err:
            return ToolOutcome(ToolStatus.ERROR, str(err))
        except (OSError, ValueError) as err:  # ValueError: a NUL byte in a path
            return ToolOutcome(ToolStatus.ERROR, f"{type(err).__name__}: {err}")


def _str(tool_input: Mapping[str, object], key: str) -> str:
    value = tool_input.get(key)
    if not isinstance(value, str):
        raise SandboxError(f"'{key}' must be a string")
    return value


@contextmanager
def sandbox_copy(source: Path, *, allow_unconfined: bool = False) -> Iterator[Sandbox]:
    """Copy `source` to a temporary directory for the length of the `with` block."""
    with tempfile.TemporaryDirectory(prefix="r040-") as tmp:
        (Path(tmp) / SANDBOX_MARKER).touch()
        root = Path(tmp).resolve() / source.name
        shutil.copytree(source, root, ignore=shutil.ignore_patterns(*IGNORED_PARTS))
        yield Sandbox(root, allow_unconfined)


def unified_diff(before: Path, after: Path) -> str:
    """Diff every text file between two copies of the repo, as `git diff` would show it."""
    names = sorted(
        {
            str(p.relative_to(base))
            for base in (before, after)
            for p in base.rglob("*")
            if p.is_file() and not IGNORED_PARTS.intersection(p.relative_to(base).parts)
        }
    )
    chunks: list[str] = []
    for name in names:
        old = _lines(before / name)
        new = _lines(after / name)
        chunks.extend(difflib.unified_diff(old, new, f"a/{name}", f"b/{name}"))
    return "".join(chunks)


def _lines(path: Path) -> list[str]:
    if not path.is_file():
        return []
    return path.read_text(encoding="utf-8", errors="replace").splitlines(keepends=True)


def _schema(properties: Mapping[str, str]) -> dict[str, object]:
    return {
        "type": "object",
        "properties": {k: {"type": "string", "description": v} for k, v in properties.items()},
        "required": list(properties),
    }


def tool_config() -> ToolConfigurationTypeDef:
    """The `toolConfig` for Converse: three client-side tools the agent loop executes."""
    return {
        "tools": [
            {
                "toolSpec": {
                    "name": "read_file",
                    "description": "Read a UTF-8 text file from the repository.",
                    "inputSchema": {"json": _schema({"path": "Path relative to the repo root."})},
                }
            },
            {
                "toolSpec": {
                    "name": "write_file",
                    "description": (
                        "Replace a file's full contents. Test files and pytest configuration "
                        "are read-only."
                    ),
                    "inputSchema": {
                        "json": _schema(
                            {
                                "path": "Path relative to the repo root.",
                                "content": "The complete new file contents.",
                            }
                        )
                    },
                }
            },
            {
                "toolSpec": {
                    "name": "run_tests",
                    "description": "Run pytest in the repository and return its output.",
                    "inputSchema": {"json": _schema({})},
                }
            },
        ]
    }
