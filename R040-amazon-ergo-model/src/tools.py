# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The three tools the model may call, confined to one working directory.

Tool definitions use the Converse API `toolSpec` shape (name, description, inputSchema.json).
"""
import os
import shutil
import subprocess  # nosec B404: used only for the sandboxed pytest step
import sys

MAX_OUTPUT = 4000  # characters returned to the model per tool call

TOOL_CONFIG = {
    "tools": [
        {"toolSpec": {
            "name": "read_file",
            "description": "Read a text file from the repository. Path is relative to the repository root.",
            "inputSchema": {"json": {
                "type": "object",
                "properties": {"path": {"type": "string", "description": "e.g. shop/pricing.py"}},
                "required": ["path"]}}}},
        {"toolSpec": {
            "name": "write_file",
            "description": "Replace the whole content of a source file. Files under tests/ and pytest "
                           "config files (pytest.ini, conftest.py, setup.cfg, tox.ini, pyproject.toml) are read-only.",
            "inputSchema": {"json": {
                "type": "object",
                "properties": {"path": {"type": "string"}, "content": {"type": "string"}},
                "required": ["path", "content"]}}}},
        {"toolSpec": {
            "name": "run_tests",
            "description": "Run the repository's pytest suite and return its output.",
            "inputSchema": {"json": {"type": "object", "properties": {}}}}},
    ]
}


class ToolError(Exception):
    pass


class SandboxUnavailable(Exception):
    """No OS sandbox for the test step. Not a ToolError: the model never sees it, the operator does."""


# The test step runs code the model wrote. Set by agent.py: True only for the scripted --stub client or
# when the operator passes --allow-unsandboxed (disposable machine). Tool input can never change it.
ALLOW_UNSANDBOXED = False


def safe_path(root, rel):
    """Resolve rel inside root, or raise ToolError. Blocks absolute paths and '..' escapes."""
    if not isinstance(rel, str) or not rel or os.path.isabs(rel):
        raise ToolError("path must be a relative path inside the repository")
    root = os.path.realpath(root)
    full = os.path.realpath(os.path.join(root, rel))
    if full != root and not full.startswith(root + os.sep):
        raise ToolError("path is outside the repository")
    return full


def read_file(root, path=None, **_):
    full = safe_path(root, path)
    if not os.path.isfile(full):
        raise ToolError("no such file: %s" % path)
    with open(full, "r", encoding="utf-8") as f:
        return f.read()[:MAX_OUTPUT]


# Files that decide what pytest runs and how it reports. Matched case-insensitively at any depth, because the
# macOS default volume is case-insensitive: "Tests/x.py" or "PYTEST.INI" opens the same file.
PROTECTED_NAMES = frozenset({"pytest.ini", "conftest.py", "setup.cfg", "tox.ini", "pyproject.toml"})


def is_protected(rel):
    """True for tests/ (and anything in it) and for pytest config files, compared with casefold()."""
    parts = [p for p in rel.replace("\\", "/").casefold().split("/") if p not in ("", ".")]
    return bool(parts) and (parts[0] == "tests" or parts[-1] in PROTECTED_NAMES)


def write_file(root, path=None, content=None, **_):
    full = safe_path(root, path)
    rel = os.path.relpath(full, os.path.realpath(root))
    if is_protected(rel):
        raise ToolError("tests and pytest config files are read-only: fix the code, not the test")
    if not isinstance(content, str):
        raise ToolError("content must be a string")
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w", encoding="utf-8") as f:
        f.write(content)
    return "wrote %d bytes to %s" % (len(content.encode("utf-8")), rel)


# Model-written code runs inside pytest. Two layers keep the operator's credentials away from it:
# 1. a minimal environment and a throwaway HOME: no AWS_* variables, no real ~/.aws as the default lookup;
# 2. on macOS, sandbox-exec: no network (blocks metadata and container-credential endpoints), no reads of
#    the real home directory (blocks ~/.aws by absolute path), writes only inside the temporary copy.
# Elsewhere the step is refused unless the operator opts in with --allow-unsandboxed.
SAFE_ENV_KEYS = ("PATH", "LANG", "LC_ALL")


def _sbpl(path):
    """Quote a path as an SBPL string literal."""
    return '"%s"' % path.replace("\\", "\\\\").replace('"', '\\"')


def sandbox_profile(work):
    """SBPL profile for one temporary copy. `work` is the folder that holds repo/ and home/."""
    home = os.path.realpath(os.path.expanduser("~"))
    reads = {os.path.realpath(sys.prefix), os.path.realpath(sys.base_prefix), os.path.realpath(work)}
    return "\n".join([
        "(version 1)",
        "(allow default)",
        "(deny network*)",
        "(deny file-read-data (subpath %s))" % _sbpl(home),
        "(allow file-read-data %s)" % " ".join("(subpath %s)" % _sbpl(r) for r in sorted(reads)),
        "(deny file-write*)",
        "(allow file-write* (subpath %s) (literal \"/dev/null\"))" % _sbpl(os.path.realpath(work)),
    ])


def sandbox_prefix(work):
    """Command prefix that confines the test step, or None when this machine has no supported sandbox."""
    exe = shutil.which("sandbox-exec") if sys.platform == "darwin" else None
    if exe is None:
        return None
    return [exe, "-p", sandbox_profile(work)]


def sandbox_available():
    return sys.platform == "darwin" and shutil.which("sandbox-exec") is not None


def pytest_env(root):
    work = os.path.dirname(os.path.realpath(root))
    home = os.path.join(work, "home")
    tmp = os.path.join(home, "tmp")
    os.makedirs(tmp, exist_ok=True)
    env = {k: os.environ[k] for k in SAFE_ENV_KEYS if k in os.environ}
    env.update(HOME=home, TMPDIR=tmp, PYTHONDONTWRITEBYTECODE="1", PYTEST_DISABLE_PLUGIN_AUTOLOAD="1",
               PYTHONNOUSERSITE="1", PYTHONSAFEPATH="1")
    return env


# `python -m pytest` puts the working directory (the model-writable copy) first on sys.path, so a model-written
# pytest.py could stand in for pytest and exit 0. This bootstrap drops the working directory before it imports
# pytest; PYTHONSAFEPATH=1 does the same on Python 3.11+. pytest.ini's `pythonpath = .` adds the repo back
# for the tests, after pytest itself is loaded.
PYTEST_BOOT = ("import sys; sys.path[:] = [p for p in sys.path if p not in ('', '.')]; "
               "import pytest; sys.exit(pytest.main(sys.argv[1:]))")


def run_pytest(root):
    """Run pytest in root. Returns (exit_code, output). Raises SandboxUnavailable instead of running unconfined."""
    work = os.path.dirname(os.path.realpath(root))
    prefix = sandbox_prefix(work)
    if prefix is None:
        if not ALLOW_UNSANDBOXED:
            raise SandboxUnavailable("no supported OS sandbox (macOS sandbox-exec) on this machine; "
                                     "pass --allow-unsandboxed only inside a disposable environment")
        prefix = []
    cmd = prefix + [sys.executable, "-c", PYTEST_BOOT, "-q", "-p", "no:cacheprovider"]
    try:
        p = subprocess.run(cmd, cwd=root, env=pytest_env(root),  # nosec B603: fixed argument list, no shell
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, timeout=60)
    except subprocess.TimeoutExpired:
        return 124, "pytest timed out after 60 seconds"
    return p.returncode, p.stdout


def run_tests(root, **_):
    code, out = run_pytest(root)
    return ("exit code %d\n" % code + out)[-MAX_OUTPUT:]


HANDLERS = {"read_file": read_file, "write_file": write_file, "run_tests": run_tests}


def execute(root, name, tool_input):
    """Run one tool call. Returns (text, ok). Never raises: errors go back to the model as text."""
    handler = HANDLERS.get(name)
    if handler is None:
        return "unknown tool: %s" % name, False
    try:
        if not isinstance(tool_input, dict):
            raise ToolError("tool input must be an object")
        return handler(root, **tool_input), True
    except ToolError as e:
        return "error: %s" % e, False
    except TypeError as e:
        return "error: bad arguments (%s)" % e, False
