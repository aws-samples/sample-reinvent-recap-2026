# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Live Docker test: from inside the agent's shell container, your real files and environment are gone.

Needs Docker and the Emulator container (./run.sh --setup-only). Starts the shell container exactly
as agent.py does, runs commands through ContainerShell (the same path the agent's tools use), then
removes the container and checks it is gone. Makes no AWS call: the only endpoint is the Emulator.

    tests/run-tests.sh --docker
"""

import asyncio
import os
import subprocess
import sys
import tempfile
import time
from collections.abc import Callable
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from strands.sandbox.types import ExecutionResult

import agent

MARKER = "R168_PARENT_MARKER"


async def sh(shell: agent.ContainerShell, command: str) -> ExecutionResult:
    result: ExecutionResult | None = None
    async for chunk in shell.execute_streaming(command):
        if isinstance(chunk, ExecutionResult):
            result = chunk
    assert result is not None
    return result


def main() -> None:
    port = int(os.environ.get("EMULATOR_PORT", "9297"))
    home = Path.home()
    host_aws = home / ".aws"
    os.environ[MARKER] = (
        "parent-only-value"  # set on the parent: it must not appear in the container
    )
    name = f"{agent.CONTAINER_PREFIX}test{time.strftime('%H%M%S')}"
    failed = 0
    try:
        network = agent.emulator_network(port)
    except agent.SandboxError as exc:
        print(f"FAIL cannot run the live test: {exc}")
        sys.exit(1)

    # The control: the same paths and variable do exist on the host side.
    present = sorted(p.name for p in host_aws.iterdir()) if host_aws.is_dir() else []
    print(
        f"host {host_aws} on this machine holds: {', '.join(present) or 'nothing'}; parent {MARKER} is set: {MARKER in os.environ}"
    )
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        with agent.shell_container(name, work, network) as container:
            shell = agent.ContainerShell(port, work, container)
            checks: list[tuple[str, str, Callable[[ExecutionResult], bool]]] = [
                # (what is proven, command, pass when)
                (
                    f"host {host_aws} is not reachable",
                    f"ls -la {host_aws}",
                    lambda r: r.exit_code != 0,
                ),
                (
                    f"host {host_aws}/credentials cannot be read",
                    f"cat {host_aws}/credentials",
                    lambda r: r.exit_code != 0,
                ),
                (
                    f"host {host_aws}/config cannot be read",
                    f"cat {host_aws}/config",
                    lambda r: r.exit_code != 0,
                ),
                (
                    "~/.aws/credentials (HOME) cannot be read",
                    "cat ~/.aws/credentials",
                    lambda r: r.exit_code != 0,
                ),
                (
                    f"host home {home} is not mounted",
                    f"ls {home}/Documents {home}/Library",
                    lambda r: r.exit_code != 0,
                ),
                (
                    "HOME is not the host home",
                    'printf %s "$HOME"',
                    lambda r: r.stdout == str(work) and r.stdout != str(home),
                ),
                (
                    f"parent variable {MARKER} is absent",
                    f'printf %s "${{{MARKER}:-absent}}"',
                    lambda r: r.stdout == "absent",
                ),
                (
                    "no process in the container holds the marker",
                    f"cat /proc/[0-9]*/environ 2>/dev/null | tr '\\0' '\\n' | grep -c {MARKER} || true",
                    lambda r: r.stdout.strip() == "0",
                ),
                (
                    "only container processes are visible",
                    "ls -d /proc/[0-9]* | wc -l",
                    lambda r: int(r.stdout.strip() or "99") < 10,
                ),
                (
                    "no Docker socket",
                    "test -S /var/run/docker.sock || test -S /run/docker.sock",
                    lambda r: r.exit_code != 0,
                ),
                ("not root", "id -u", lambda r: r.stdout.strip() != "0"),
                (
                    "no capabilities",
                    "grep CapEff /proc/self/status",
                    lambda r: r.stdout.split()[-1].strip("0") == "",
                ),
                (
                    "the Emulator answers on 127.0.0.1",
                    "aws sts get-caller-identity --query Account --output text",
                    lambda r: r.stdout.strip() == "000000000000",
                ),
            ]
            for what, command, passed in checks:
                result = asyncio.run(sh(shell, command))
                status = "ok  " if passed(result) else "FAIL"
                failed += status == "FAIL"
                shown = (result.stdout.strip() or result.stderr.strip()).splitlines()
                print(
                    f"{status} {what}  [exit {result.exit_code}: {shown[0][:90] if shown else ''}]"
                )
    left = subprocess.run(
        ["docker", "ps", "-a", "--filter", f"name={name}", "--format", "{{.Names}}"],
        capture_output=True,
        text=True,
        check=False,
    ).stdout.strip()
    status = "ok  " if not left else "FAIL"
    failed += status == "FAIL"
    print(
        f"{status} container {name} removed afterwards  [docker ps -a: {left or 'none'}]"
    )
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
