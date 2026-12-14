# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""R168: a Strands harness agent that builds AWS resources, safely, on AWS Emulator.

    python agent.py --task task.md --run-id 2612071530ab [--model bedrock/...] [--port 9297]
                    [--unsafe-host-shell]

Two different sets of AWS settings are in play, on purpose:

* The MODEL runs on Amazon Bedrock with your normal AWS credentials (profile, SSO, env vars).
  That is the only thing that talks to your real account.
* The agent's SHELL (and the file tools) run inside a Docker container, through the Strands SDK's
  DockerSandbox (ContainerShell below). The container sees only out/work/ (mounted at the same
  path), runs as your uid without root, capabilities or privilege escalation, and shares the
  Emulator container's network so 127.0.0.1:<port> is the Emulator. Your home folder, ~/.aws, the
  Docker socket and this process's environment are not in it. Every command gets HOME set to the
  work directory and the Emulator's endpoint, keys and certificate from copies inside it, so when
  the agent runs `aws s3api create-bucket`, it lands in the Emulator, not in your account.

`--unsafe-host-shell` runs the shell on your machine instead (EmulatorShell: same Emulator
settings and allowlist, no container). Then a same-user shell can find your real files by absolute
path and read this process's environment. Use it only when Docker is not an option.

The safety hook below stays on in both modes, as a speed bump on what the model types.
"""

from __future__ import annotations

import argparse
import fnmatch
import json
import os
import posixpath
import re
import shlex
import subprocess
import sys
import time
from collections.abc import AsyncGenerator, Iterator, Mapping
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Final

from strands.agent import Agent
from strands.hooks import BeforeToolCallEvent
from strands.sandbox import Sandbox
from strands.sandbox.docker import DockerSandbox
from strands.sandbox.not_a_sandbox_local_environment import NotASandboxLocalEnvironment
from strands.sandbox.types import ExecutionResult, FileInfo, StreamChunk
from strands_harness import create_harness

HERE = Path(__file__).resolve().parent

# The only host variables the agent's shell keeps. Every command starts with an empty environment
# (`env -i`) plus these, so a token you exported for another tool never reaches the agent. An
# allowlist, not a denylist: a variable nobody thought to list is not passed either. HOME is not
# kept; it is set to the work directory. USER and LOGNAME are not kept: `~$USER` would lead back to
# your real home folder.
KEEP_HOST_VARS: Final = ("PATH", "SHELL", "LANG", "LC_*", "TERM", "TMPDIR", "TZ")
EMULATOR_FILES: Final = ("emulator_credentials", "config", "ca.pem")
# The model picks a per-command timeout (or none). This is the most any one command may take.
MAX_SHELL_SECONDS: Final = 300.0
_ENV_KEY: Final = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def emulator_state_dir(port: int) -> Path:
    """Where the running Emulator writes its credentials, config and certificate (your real home)."""
    return Path.home() / ".aws" / "emulator" / str(port)


def emulator_env(port: int, files_dir: Path) -> dict[str, str]:
    """The variables from the AWS Emulator user guide ("Pointing your AWS SDK at AWS Emulator").

    The file paths point at ``files_dir`` (copies inside the work directory), never at your real
    home folder, so the variables give the shell no path back to your real ``~/.aws``.
    """
    return {
        "AWS_ENDPOINT_URL": f"https://127.0.0.1:{port}",
        "AWS_SHARED_CREDENTIALS_FILE": str(files_dir / "emulator_credentials"),
        "AWS_CONFIG_FILE": str(files_dir / "config"),
        "AWS_CA_BUNDLE": str(files_dir / "ca.pem"),
        "NODE_EXTRA_CA_CERTS": str(files_dir / "ca.pem"),
        "AWS_EC2_METADATA_DISABLED": "true",
        "AWS_DISABLE_HOST_PREFIX_INJECTION": "true",
        "AWS_REGION": "us-east-1",
        "AWS_DEFAULT_REGION": "us-east-1",
        "AWS_PAGER": "",
    }


def copy_emulator_files(port: int, dest: Path) -> None:
    """Copy the Emulator's credentials, config and certificate into ``dest`` (mode 0600).

    Any mention of the real state folder inside them is rewritten to ``dest``. Files that do not
    exist (no Emulator on that port) are skipped, and ``dest`` is only created when there is a file.
    """
    src = emulator_state_dir(port)
    for name in EMULATOR_FILES:
        source = src / name
        if not source.is_file():
            continue
        dest.mkdir(mode=0o700, parents=True, exist_ok=True)
        data = source.read_bytes().replace(str(src).encode(), str(dest).encode())
        target = dest / name
        fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        target.chmod(0o600)


def _kept(name: str) -> bool:
    return any(fnmatch.fnmatchcase(name, pattern) for pattern in KEEP_HOST_VARS)


class EmulatorShell(NotASandboxLocalEnvironment):
    """The host shell, pointed at the AWS Emulator, with a clean environment and a fenced file API.

    Code execution goes through ``execute_streaming`` on macOS and Linux, so that one override
    covers both the shell tool and code the agent runs. Each command runs as
    ``exec /usr/bin/env -i <allowlist + Emulator settings> /bin/sh -c <command>``, so the agent's
    shell starts with only those variables. The file tools (read, write, edit) go through
    ``read_file`` and ``write_file``, which refuse any path outside the work directory.
    Not supported on Windows.
    """

    def __init__(self, port: int, workdir: Path | None = None) -> None:
        super().__init__()
        self._workdir = (workdir or Path.cwd()).resolve()
        files_dir = self._workdir / ".emulator"
        copy_emulator_files(port, files_dir)
        # HOME is the work directory, so `~` and `$HOME` no longer lead to your real ~/.aws.
        self._env = {**emulator_env(port, files_dir), "HOME": str(self._workdir)}

    def shell_env(self, extra: Mapping[str, str] | None = None) -> dict[str, str]:
        """The complete environment a command starts with: allowlist, then ``extra``, then the Emulator."""
        env = {k: v for k, v in os.environ.items() if _kept(k)}
        env.update(extra or {})
        env.update(self._env)  # the Emulator settings always win
        bad = [k for k in env if not _ENV_KEY.fullmatch(k)]
        if bad:
            raise ValueError(f"Invalid environment variable name: {bad[0]}")
        return env

    async def execute_streaming(
        self,
        command: str,
        *,
        timeout: float | None = None,
        env: dict[str, str] | None = None,
        **kwargs: Any,
    ) -> AsyncGenerator[StreamChunk | ExecutionResult, None]:
        assignments = " ".join(
            shlex.quote(f"{k}={v}") for k, v in self.shell_env(env).items()
        )
        wrapped = (
            f"exec /usr/bin/env -i {assignments} /bin/sh -c {shlex.quote(command)}"
        )
        limit = (
            MAX_SHELL_SECONDS if timeout is None else min(timeout, MAX_SHELL_SECONDS)
        )
        async for chunk in super().execute_streaming(wrapped, timeout=limit, **kwargs):
            yield chunk

    def _inside(self, path: str) -> str:
        """The absolute path of ``path``, or PermissionError when it is outside the work directory."""
        full = self._resolve_path(
            path
        ).resolve()  # follows symlinks, so a link out of the folder is refused
        if not full.is_relative_to(self._workdir):
            raise PermissionError(
                f"{path} is outside the work directory {self._workdir}. Only files under it are allowed."
            )
        return str(full)

    async def read_file(self, path: str, **kwargs: Any) -> bytes:
        return await super().read_file(self._inside(path), **kwargs)

    async def write_file(self, path: str, content: bytes, **kwargs: Any) -> None:
        await super().write_file(self._inside(path), content, **kwargs)

    async def remove_file(self, path: str, **kwargs: Any) -> None:
        await super().remove_file(self._inside(path), **kwargs)

    async def list_files(self, path: str, **kwargs: Any) -> list[FileInfo]:
        return await super().list_files(self._inside(path), **kwargs)


# ---------------------------------------------------------------- the container (default)
DEFAULT_SHELL_IMAGE: Final = (
    "amazon/aws-cli:2.43.7"  # has sh, coreutils, python3, jq and the AWS CLI
)
SHELL_IMAGE: Final[str] = os.environ.get("R168_SHELL_IMAGE", DEFAULT_SHELL_IMAGE)
CONTAINER_PREFIX: Final = "r168-shell-"
# Host variables a container command keeps. PATH, SHELL and TMPDIR are host paths, so the image's own
# values are used instead.
CONTAINER_KEEP_HOST_VARS: Final = ("LANG", "LC_*", "TERM", "TZ")
_CONTAINER_NAME: Final = re.compile(r"r168-shell-[a-z0-9-]{1,40}")


class SandboxError(RuntimeError):
    """The shell container could not be started (Docker not running, no Emulator container, ...)."""


def emulator_container(port: int) -> str:
    """Name of the Emulator container that ../_shared/emulator/start-emulator.sh starts."""
    return f"aws-emulator-{port}"


def docker_run_args(
    name: str, work: Path, network: str, image: str = SHELL_IMAGE
) -> list[str]:
    """The ``docker run`` argv for the shell container. Mounts the work directory and nothing else.

    The work directory is mounted at the same path, so paths the model sees in the prompt, the file
    tools and verify.sh all agree. No host home, no ~/.aws, no Docker socket.
    """
    return [
        "docker",
        "run",
        "-d",
        "--rm",
        "--name",
        name,
        "--label",
        "demo=r168",
        "--user",
        f"{os.getuid()}:{os.getgid()}",  # your uid, so files in out/work stay yours; never root
        "--cap-drop=ALL",
        "--security-opt",
        "no-new-privileges",
        "--read-only",
        "--tmpfs",
        "/tmp:rw,nosuid,nodev,size=64m",
        "--pids-limit",
        "256",
        "--memory",
        "1g",
        # The Emulator's certificate names only 127.0.0.1 and localhost, so the shell joins the
        # Emulator container's network namespace, where 127.0.0.1:<port> is the Emulator.
        "--network",
        network,
        "-e",
        f"HOME={work}",
        "-v",
        f"{work}:{work}",
        "-w",
        str(work),
        "--entrypoint",
        "sleep",
        image,
        "infinity",
    ]


def _docker(*args: str, timeout: float = 30.0) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            ["docker", *args],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except FileNotFoundError as exc:
        raise SandboxError(
            "docker is not installed or not on PATH. Install Docker Desktop, or pass --unsafe-host-shell."
        ) from exc
    except subprocess.TimeoutExpired as exc:
        raise SandboxError(
            f"docker {args[0]} did not answer in {timeout:.0f}s. Is Docker running?"
        ) from exc


def emulator_network(port: int) -> str:
    """``container:<emulator>`` when Docker runs and the Emulator container is up, else SandboxError."""
    if _docker("info", "--format", "{{.ServerVersion}}").returncode != 0:
        raise SandboxError(
            "Docker is not running. The agent's shell runs in a container: start Docker Desktop "
            "(or your Docker daemon) and retry, or pass --unsafe-host-shell to run it on your machine."
        )
    name = emulator_container(port)
    state = _docker("inspect", "--format", "{{.State.Running}}", name)
    if state.stdout.strip() != "true":
        raise SandboxError(
            f"No running Emulator container {name}. The shell container joins its network. Start it with "
            f"EMULATOR_MODE=docker ../_shared/emulator/start-emulator.sh {port}"
        )
    return f"container:{name}"


@contextmanager
def shell_container(
    name: str, work: Path, network: str, image: str = SHELL_IMAGE
) -> Iterator[str]:
    """Start the shell container, yield its name, and always remove it on the way out."""
    if not _CONTAINER_NAME.fullmatch(name):
        raise SandboxError(
            f"Container name must match {_CONTAINER_NAME.pattern}, got {name!r}"
        )
    started = _docker(
        *docker_run_args(name, work, network, image)[1:], timeout=600.0
    )  # first run pulls the image
    if started.returncode != 0:
        raise SandboxError(
            f"Could not start the shell container {name}: {started.stderr.strip()}"
        )
    try:
        yield name
    finally:
        _docker("rm", "-f", name)


class ContainerShell(DockerSandbox):
    """The Strands DockerSandbox, pointed at the Emulator, with the same fence as EmulatorShell.

    Commands run with ``docker exec``, which passes only the ``-e`` variables given here, never this
    process's environment. The file tools run as commands in the container too, and are refused for
    any path outside the work directory.
    """

    def __init__(self, port: int, workdir: Path, container: str) -> None:
        self._workdir = workdir.resolve()
        super().__init__(
            container,
            working_dir=str(self._workdir),
            user=f"{os.getuid()}:{os.getgid()}",
        )
        files_dir = self._workdir / ".emulator"
        copy_emulator_files(port, files_dir)
        self._env = {**emulator_env(port, files_dir), "HOME": str(self._workdir)}

    def shell_env(self, extra: Mapping[str, str] | None = None) -> dict[str, str]:
        """The variables each command gets: a few locale settings, then ``extra``, then the Emulator."""
        env = {
            k: v
            for k, v in os.environ.items()
            if any(fnmatch.fnmatchcase(k, p) for p in CONTAINER_KEEP_HOST_VARS)
        }
        env.update(extra or {})
        env.update(self._env)  # the Emulator settings always win
        bad = [k for k in env if not _ENV_KEY.fullmatch(k)]
        if bad:
            raise ValueError(f"Invalid environment variable name: {bad[0]}")
        return env

    async def execute_streaming(
        self,
        command: str,
        *,
        timeout: float | None = None,
        env: dict[str, str] | None = None,
        **kwargs: Any,
    ) -> AsyncGenerator[StreamChunk | ExecutionResult, None]:
        limit = (
            MAX_SHELL_SECONDS if timeout is None else min(timeout, MAX_SHELL_SECONDS)
        )
        async for chunk in super().execute_streaming(
            command, timeout=limit, env=self.shell_env(env), **kwargs
        ):
            yield chunk

    def _inside(self, path: str) -> str:
        """``path`` made absolute and normalised, or PermissionError when it is outside the work directory.

        A lexical check: symlinks resolve inside the container, which holds nothing of yours.
        """
        full = posixpath.normpath(posixpath.join(str(self._workdir), path))
        if full != str(self._workdir) and not full.startswith(str(self._workdir) + "/"):
            raise PermissionError(
                f"{path} is outside the work directory {self._workdir}. Only files under it are allowed."
            )
        return full

    async def read_file(self, path: str, **kwargs: Any) -> bytes:
        return await super().read_file(self._inside(path), **kwargs)

    async def write_file(self, path: str, content: bytes, **kwargs: Any) -> None:
        await super().write_file(self._inside(path), content, **kwargs)

    async def remove_file(self, path: str, **kwargs: Any) -> None:
        await super().remove_file(self._inside(path), **kwargs)

    async def list_files(self, path: str, **kwargs: Any) -> list[FileInfo]:
        return await super().list_files(self._inside(path), **kwargs)


# A deterministic check that runs before every tool call, in code rather than in the prompt.
# It refuses commands that would try to leave the Emulator or delete things. It is a speed bump,
# not a boundary: a determined model can spell any of these another way.
GUARD_RULES = [
    (
        re.compile(r"--profile\b"),
        "uses an AWS profile (the shell must only use the Emulator)",
    ),
    (
        re.compile(r"--endpoint-url[=\s]+(?!https?://(127\.0\.0\.1|localhost)[:/])\S+"),
        "points the AWS CLI at a non-local endpoint",
    ),
    (
        re.compile(
            r"\b(unset|export|env|declare|typeset|readonly)\b[^;&|\n]*\bAWS_\w+"
        ),
        "changes the Emulator settings",
    ),
    (
        re.compile(r"(?:^|[\s;&|(])AWS_\w+="),
        "sets an AWS variable (the Emulator settings are fixed)",
    ),
    # (?<![A-Za-z0-9-]) keeps hostnames such as docs.aws.amazon.com out of this rule.
    (
        re.compile(r"(?<![A-Za-z0-9-])\.aws\b"),
        "reads or writes a .aws folder (your real credentials live there)",
    ),
    # Catches spellings such as ~/.a""ws/credentials or /Users/*/.a?s/credentials.
    (
        re.compile(r"(?<![A-Za-z0-9_])credentials\b"),
        "reads a credentials file (your real credentials live in one)",
    ),
    (
        re.compile(r"169\.254\.169\.254|169\.254\.170\.2|fd00:ec2::254"),
        "calls the instance metadata service (it holds real credentials on EC2)",
    ),
    # This process (the parent of the agent's shell) still holds your real AWS sign-in in its environment.
    (
        re.compile(r"environ\b|(?:^|[\s;&|(/])ps(?:\s|$)|\b(pgrep|lsof|sysctl)\b"),
        "reads another process's environment (the parent holds your real sign-in)",
    ),
    (
        re.compile(
            r"\brm\s+(-[a-zA-Z]*r|--recursive)|\bfind\b[^;&|\n]*\s-delete\b|\brmtree\b"
        ),
        "deletes files recursively",
    ),
]


TOOL_LOG: Path | None = None  # set in main(); every tool call is written here in full


def guard_and_print(event: BeforeToolCallEvent) -> None:
    """Print what the agent is about to run, and cancel it if it breaks a guard rule."""
    name = event.tool_use.get("name", "?")
    data = event.tool_use.get("input") or {}
    text = data.get("command") or data.get("code") or data.get("path") or ""
    if not isinstance(text, str):
        text = str(text)
    if TOOL_LOG is not None:
        with TOOL_LOG.open("a") as f:
            f.write(
                f"### {time.strftime('%H:%M:%S')} {name}\n{json.dumps(data, indent=2, default=str)}\n\n"
            )
    shown = text.strip().splitlines()
    print(f"\n  [{name}] " + (shown[0][:160] if shown else ""), flush=True)
    for line in shown[1:6]:
        print(f"          {line[:160]}", flush=True)
    if len(shown) > 6:
        print(f"          ... ({len(shown) - 6} more lines)", flush=True)
    for (
        pattern,
        reason,
    ) in GUARD_RULES:  # every tool, not only the shell: file tools carry a path too
        if pattern.search(text):
            event.cancel_tool = f"Blocked by the demo's safety hook: this command {reason}. Use the AWS CLI as configured, in the current directory."
            print(f"  BLOCKED by hook: {reason}", flush=True)
            return


INSTRUCTIONS = """\
You are running a live demo. Every AWS CLI command you run goes to the AWS Emulator, a local
emulator of the AWS APIs, never to a real AWS account. Work only in the current directory, only
use the AWS CLI and files here, do not install anything, and do not delete anything. The file
tools need absolute paths, and only paths inside the current directory work.
Keep your commentary short: say what you are about to do in one line, then do it.
"""

# A list pins exactly these built-in tools: no subagent (it would run tools the hook below never
# sees), no web access, no programmatic tool caller. tests/test_build_agent.py checks this.
BUILTIN_TOOLS: Final = ("shell", "read", "write", "edit")

# Names (never values) of AWS credential variables in this process's own environment. With
# --unsafe-host-shell the agent's shell does not get them, but a same-user shell can read a parent
# process's environment (see README).
PARENT_AWS_ENV_NAMES: Final = (
    "AWS_ACCESS_KEY_ID",
    "AWS_SECRET_ACCESS_KEY",
    "AWS_SESSION_TOKEN",
    "AWS_BEARER_TOKEN_BEDROCK",
)


def build_agent(model: str, sandbox: Sandbox) -> Agent:
    """Create the harness agent with the given shell and the guard hook. Makes no model call."""
    agent = create_harness(
        model=model,
        instructions=INSTRUCTIONS,
        builtin_tools=list(BUILTIN_TOOLS),
        session=False,  # each demo run starts fresh
        memory=False,  # and remembers nothing between runs
        skills=False,
        sandbox=sandbox,
    )
    agent.add_hook(guard_and_print, BeforeToolCallEvent)
    return agent


def run_task(model: str, sandbox: Sandbox, task: str, label: str) -> None:
    """Run the agent on ``task`` and print the time, tool calls and token usage."""
    agent = build_agent(model, sandbox)
    print(f"Model: {model}   Shell: {label}   Work dir: {Path.cwd()}\n", flush=True)
    t0 = time.time()
    result = agent(task)
    elapsed = time.time() - t0

    usage: Mapping[str, object] = {}
    try:
        usage = result.metrics.accumulated_usage
    except AttributeError:
        pass
    tool_calls = 0
    try:
        tool_calls = sum(m.call_count for m in result.metrics.tool_metrics.values())
    except AttributeError:
        pass
    cache_read = usage.get("cacheReadInputTokens", 0)
    print("\n" + "-" * 72)
    print(
        f"Agent finished in {elapsed:.0f}s  |  tool calls: {tool_calls}  |  "
        f"tokens in: {usage.get('inputTokens', '?')}  out: {usage.get('outputTokens', '?')}"
        + (f"  cache read: {cache_read}" if cache_read else "")
    )


def main() -> int:
    p = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    p.add_argument("--task", default=str(HERE / "task.md"))
    p.add_argument("--run-id", required=True, help="suffix for resource names")
    p.add_argument(
        "--model",
        default=os.environ.get(
            "R168_MODEL", "bedrock/global.anthropic.claude-sonnet-5-5"
        ),
    )
    p.add_argument(
        "--port", type=int, default=int(os.environ.get("EMULATOR_PORT", "9297"))
    )
    p.add_argument("--workdir", default=str(HERE / "out" / "work"))
    p.add_argument(
        "--unsafe-host-shell",
        action="store_true",
        help="run the shell on this machine instead of in a container (it can then read your files)",
    )
    a = p.parse_args()
    if not re.fullmatch(r"[a-z0-9]{1,32}", a.run_id):
        print(
            "ERROR: --run-id must be 1 to 32 lowercase letters or digits.",
            file=sys.stderr,
        )
        return 2

    if sys.platform == "win32":
        print(
            "ERROR: this demo's Emulator shell wrapper is for macOS and Linux (use WSL on Windows).",
            file=sys.stderr,
        )
        return 2
    if not (emulator_state_dir(a.port) / "emulator_credentials").exists():
        print(
            f"ERROR: no Emulator running on port {a.port}. Start it with ../_shared/emulator/start-emulator.sh {a.port}",
            file=sys.stderr,
        )
        return 2
    if os.environ.get("AWS_ENDPOINT_URL"):
        print(
            "ERROR: AWS_ENDPOINT_URL is set in this shell, so the model would call the Emulator instead of Bedrock. Unset it.",
            file=sys.stderr,
        )
        return 2
    task = Path(a.task).read_text().replace("{RUN_ID}", a.run_id)
    work = Path(a.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    global TOOL_LOG
    TOOL_LOG = work.parent / "tool-calls.log"
    TOOL_LOG.write_text(f"# Tool calls, run {a.run_id}, model {a.model}\n\n")
    os.chdir(work)  # the shell and the file tools resolve relative paths here

    if a.unsafe_host_shell:
        print(
            "WARNING: --unsafe-host-shell: the agent's shell runs on this machine as your user, not in a container. "
            "It can read your files by absolute path and this process's environment.",
            file=sys.stderr,
        )
        held = [v for v in PARENT_AWS_ENV_NAMES if os.environ.get(v)]
        if held:
            print(
                f"NOTE: {', '.join(held)} is set in this process. A same-user process can read another one's "
                "environment. A profile or SSO sign-in keeps keys out of the environment.",
                file=sys.stderr,
            )
        run_task(a.model, EmulatorShell(a.port, work), task, "host (unsafe)")
        return 0

    try:
        network = emulator_network(a.port)
        with shell_container(f"{CONTAINER_PREFIX}{a.run_id}", work, network) as name:
            run_task(
                a.model,
                ContainerShell(a.port, work, name),
                task,
                f"Docker container {name} ({SHELL_IMAGE})",
            )
    except SandboxError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
