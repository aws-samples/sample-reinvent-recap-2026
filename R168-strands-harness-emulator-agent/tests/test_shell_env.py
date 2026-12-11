# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The agent's shell must never see real AWS credentials and must always point at the Emulator.

Run with real-looking credentials in the environment (tests/run-tests.sh does this). Everything
happens under temporary folders, so the demo folder and your ~/.aws are never written to.
"""

import asyncio
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from strands.sandbox.types import ExecutionResult

import agent


async def run(shell: agent.EmulatorShell, command: str) -> str:
    out = ""
    async for chunk in shell.execute_streaming(command):
        if isinstance(chunk, ExecutionResult):
            out = chunk.stdout
    return out.strip()


def times_out(shell: agent.EmulatorShell) -> bool:
    agent.MAX_SHELL_SECONDS = 1.0  # type: ignore[misc]  # the cap applies even when the model asks for none
    try:
        asyncio.run(run(shell, "sleep 5"))
    except Exception as exc:  # noqa: BLE001 - any timeout error type counts
        return (
            "timeout" in type(exc).__name__.lower() or "timed out" in str(exc).lower()
        )
    finally:
        agent.MAX_SHELL_SECONDS = 300.0  # type: ignore[misc]
    return False


def main() -> None:
    failed = 0
    real_aws = str(Path.home() / ".aws")
    with (
        tempfile.TemporaryDirectory() as tmp,
        tempfile.TemporaryDirectory() as fake_state,
    ):
        work = Path(tmp).resolve()
        state = Path(fake_state).resolve()
        # A stand-in for ~/.aws/emulator/<port>/ whose config mentions its own folder, as a real one may.
        (state / "emulator_credentials").write_text(
            "[default]\naws_access_key_id = test\n", encoding="utf-8"
        )
        (state / "config").write_text(
            f"[default]\nca_bundle = {state}/ca.pem\n", encoding="utf-8"
        )
        (state / "ca.pem").write_text("not a real certificate\n", encoding="utf-8")
        real_state_dir = agent.emulator_state_dir
        agent.emulator_state_dir = lambda port: state
        try:
            shell = agent.EmulatorShell(9399, work)
        finally:
            agent.emulator_state_dir = real_state_dir
        files = work / ".emulator"
        allowed = {
            *agent.emulator_env(9399, files),
            "HOME",
            "PWD",
            "SHLVL",
            "_",
            "OLDPWD",
        }
        checks = {
            "endpoint": ('printf %s "$AWS_ENDPOINT_URL"', "https://127.0.0.1:9399"),
            "profile removed": ('printf %s "${AWS_PROFILE:-none}"', "none"),
            "access key removed": ('printf %s "${AWS_ACCESS_KEY_ID:-none}"', "none"),
            "session token removed": ('printf %s "${AWS_SESSION_TOKEN:-none}"', "none"),
            "USER removed (~$USER would lead home)": (
                'printf %s "${USER:-none}"',
                "none",
            ),
            "LOGNAME removed": ('printf %s "${LOGNAME:-none}"', "none"),
            "emulator credentials copied into the work dir": (
                'printf %s "$AWS_SHARED_CREDENTIALS_FILE"',
                str(files / "emulator_credentials"),
            ),
            "config copied into the work dir": (
                'printf %s "$AWS_CONFIG_FILE"',
                str(files / "config"),
            ),
            "CA copied into the work dir": (
                'printf %s "$AWS_CA_BUNDLE"',
                str(files / "ca.pem"),
            ),
            "child processes see it too": (
                "/bin/sh -c 'printf %s \"${AWS_PROFILE:-none}\"' | cat",
                "none",
            ),
            # Allowlist, not denylist: a variable the demo never heard of is removed as well.
            "other tool's token removed": (
                'printf %s "${OTHER_TOOL_TOKEN:-none}"',
                "none",
            ),
            "HOME is the work directory": ('printf %s "$HOME"', str(work)),
            "PATH kept": ('printf %s "${PATH:+kept}"', "kept"),
            # The old path trick: dirname of the config file, two levels up, was the real ~/.aws.
            "config dir leads into the work dir": (
                'cd "$(dirname "$AWS_CONFIG_FILE")/.." && pwd -P',
                str(work),
            ),
            "no variable points into the real ~/.aws": (
                f'env | grep -c -F "{real_aws}" || true',
                "0",
            ),
        }
        for name, (cmd, want) in checks.items():
            got = asyncio.run(run(shell, cmd))
            if got != want:
                print(f"FAIL {name}: got {got!r}, want {want!r}")
                failed += 1
        # The shell starts from an empty environment: only allowlisted and Emulator names exist.
        names = {
            line.split("=", 1)[0]
            for line in asyncio.run(run(shell, "env")).splitlines()
            if "=" in line
        }
        extra = sorted(n for n in names if n not in allowed and not agent._kept(n))
        if extra:
            print(f"FAIL startup environment has unexpected variables: {extra}")
            failed += 1
        copied = (files / "config").read_text(encoding="utf-8")
        if str(state) in copied or str(files) not in copied:
            print(f"FAIL copied config still names the original folder: {copied!r}")
            failed += 1
        for name in agent.EMULATOR_FILES:
            mode = os.stat(files / name).st_mode & 0o777
            if mode != 0o600:
                print(f"FAIL {name} copy has mode {oct(mode)}, want 0o600")
                failed += 1
        if not times_out(shell):
            print("FAIL a command longer than MAX_SHELL_SECONDS was not stopped")
            failed += 1
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
