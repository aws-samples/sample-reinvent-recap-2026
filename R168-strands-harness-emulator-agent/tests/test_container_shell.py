# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The container shell, offline: what `docker run` gets, what each command gets, and the file fence.

No Docker needed. A stand-in `docker` on PATH plays a stopped Docker engine. Everything happens under
temporary folders.
"""

import asyncio
import fnmatch
import json
import os
import stat
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import agent

CONTRACT = json.loads(
    Path(__file__).with_name("contract.json").read_text(encoding="utf-8")
)


def fill(template: str, values: dict[str, str]) -> str:
    """Replace each ``{key}`` in ``template``, the way every port fills the contract."""
    for key, value in values.items():
        template = template.replace("{" + key + "}", value)
    return template


def fence(shell: agent.ContainerShell, path: str) -> str:
    try:
        return shell._inside(path)
    except PermissionError:
        return "denied"


def main() -> None:
    failed = 0

    def check(name: str, ok: bool, detail: object = "") -> None:
        nonlocal failed
        if not ok:
            print(f"FAIL {name} {detail}")
            failed += 1

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        args = agent.docker_run_args(
            "r168-shell-test", work, "container:aws-emulator-9399"
        )
        run_values = {
            "name": "r168-shell-test",
            "uid": str(os.getuid()),
            "gid": str(os.getgid()),
            "network": "container:aws-emulator-9399",
            "work": str(work),
            "image": agent.SHELL_IMAGE,
        }
        expected_args = [fill(a, run_values) for a in CONTRACT["container_args"]]
        check("docker run args equal contract.json", args == expected_args, args)
        check(
            "image default and timeout cap equal contract.json",
            agent.DEFAULT_SHELL_IMAGE == CONTRACT["shell_image_default"]
            and agent.MAX_SHELL_SECONDS == CONTRACT["max_shell_seconds"]
            and agent.CONTAINER_PREFIX == CONTRACT["container_prefix"],
        )
        check(
            "kept host variables equal contract.json",
            list(agent.CONTAINER_KEEP_HOST_VARS) == CONTRACT["keep_host_vars"],
        )
        joined = " ".join(args)
        mounts = [args[i + 1] for i, a in enumerate(args) if a == "-v"]
        check(
            "only the work directory is mounted", mounts == [f"{work}:{work}"], mounts
        )
        check("no Docker socket", "docker.sock" not in joined, joined)
        check("no ~/.aws mount", ".aws" not in joined, joined)
        for flag in ("--cap-drop=ALL", "no-new-privileges", "--read-only"):
            check(f"docker run has {flag}", flag in args, joined)
        check(
            "runs as your uid, not the image default",
            args[args.index("--user") + 1] == f"{os.getuid()}:{os.getgid()}",
            joined,
        )
        check(
            "network is the Emulator's only",
            args[args.index("--network") + 1] == "container:aws-emulator-9399",
            joined,
        )
        check(
            "no --privileged, --env-file or host network",
            not any(a in args for a in ("--privileged", "--env-file", "host")),
            joined,
        )

        os.environ["AWS_PROFILE"] = "prod"
        os.environ["R168_PARENT_MARKER"] = "visible-in-parent"
        shell = agent.ContainerShell(9399, work, "r168-shell-test")
        env = shell.shell_env({"FROM_MODEL": "1"})
        env_values = {
            "port": "9399",
            "files": str(work / ".emulator"),
            "work": str(work),
        }
        kept = {
            k: v
            for k, v in os.environ.items()
            if any(fnmatch.fnmatchcase(k, p) for p in CONTRACT["keep_host_vars"])
        }
        expected_env = {
            **kept,
            **{k: fill(v, env_values) for k, v in CONTRACT["container_env"].items()},
        }
        check(
            "command environment equals contract.json (plus kept host variables)",
            shell.shell_env() == expected_env,
            sorted(set(shell.shell_env().items()) ^ set(expected_env.items())),
        )
        check("parent AWS_PROFILE not passed", "AWS_PROFILE" not in env, sorted(env))
        check("parent marker not passed", "R168_PARENT_MARKER" not in env, sorted(env))
        check(
            "host PATH not passed (the image has its own)",
            "PATH" not in env,
            sorted(env),
        )
        check(
            "HOME is the work directory", env.get("HOME") == str(work), env.get("HOME")
        )
        check(
            "endpoint is the Emulator",
            env.get("AWS_ENDPOINT_URL") == "https://127.0.0.1:9399",
            env.get("AWS_ENDPOINT_URL"),
        )
        check(
            "the model cannot override the Emulator",
            shell.shell_env({"AWS_ENDPOINT_URL": "https://x"})["AWS_ENDPOINT_URL"]
            == "https://127.0.0.1:9399",
        )
        check(
            "no value points into the real ~/.aws",
            not any(str(Path.home() / ".aws") in v for v in env.values()),
            env,
        )

        check(
            "relative path resolves inside",
            fence(shell, "report.md") == str(work / "report.md"),
        )
        check(
            "absolute path inside",
            fence(shell, str(work / "a" / "b.txt")) == str(work / "a" / "b.txt"),
        )
        check(
            "real ~/.aws refused",
            fence(shell, str(Path.home() / ".aws" / "credentials")) == "denied",
        )
        check("dot-dot refused", fence(shell, "../outside") == "denied")
        check(
            "sibling with the same prefix refused",
            fence(shell, str(work) + "-other/x") == "denied",
        )
        check("file tools fenced", asyncio.run(_read_denied(shell)))

    # A Docker engine that is not running: docker info fails. The error must say so, plainly.
    with tempfile.TemporaryDirectory() as bindir:
        fake = Path(bindir) / "docker"
        fake.write_text(
            "#!/bin/sh\necho 'Cannot connect to the Docker daemon' >&2\nexit 1\n",
            encoding="utf-8",
        )
        fake.chmod(fake.stat().st_mode | stat.S_IXUSR)
        old_path = os.environ["PATH"]
        os.environ["PATH"] = f"{bindir}:{old_path}"
        try:
            agent.emulator_network(9399)
            check("Docker not running raises SandboxError", False)
        except agent.SandboxError as exc:
            check(
                "the error says Docker is not running",
                "Docker is not running" in str(exc),
                exc,
            )
            check(
                "the error names the escape hatch",
                "--unsafe-host-shell" in str(exc),
                exc,
            )
        finally:
            os.environ["PATH"] = old_path
    sys.exit(1 if failed else 0)


async def _read_denied(shell: agent.ContainerShell) -> bool:
    try:
        await shell.read_file(str(Path.home() / ".aws" / "credentials"))
    except PermissionError:
        return True
    return False


if __name__ == "__main__":
    main()
