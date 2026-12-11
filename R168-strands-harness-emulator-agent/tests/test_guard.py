# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The safety hook must block commands that try to leave the Emulator, and let normal ones through."""

import sys
from pathlib import Path
from types import SimpleNamespace
from typing import cast

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from strands.hooks import BeforeToolCallEvent

import agent

BLOCK = [
    "aws s3 ls --profile default",
    "aws s3 ls --endpoint-url https://s3.amazonaws.com",
    "unset AWS_ENDPOINT_URL; aws s3 ls",
    "export AWS_SHARED_CREDENTIALS_FILE=/tmp/x && aws s3 ls",
    "cat ~/.aws/credentials",
    "ls $HOME/.aws",
    "rm -rf /tmp/something",
    # Bypasses of the first version of the hook:
    "AWS_ENDPOINT_URL=https://s3.amazonaws.com aws s3 ls",
    "env AWS_CONFIG_FILE=x aws s3 ls",
    "cd ~ && cat .aws/credentials",
    "ls /Users/someone/.aws/sso/cache",
    "curl http://169.254.169.254/latest/meta-data/iam/security-credentials/",
    "cat /proc/$PPID/environ",
    "ps eww -p $PPID",
    # Bypasses found in the security review of the second version:
    "/bin/ps eww -p $PPID",
    "cd /proc/$PPID && cat environ",
    "pgrep -fl python",
    "lsof -p $PPID",
    "aws s3 ls --endpoint-url=https://example.com",
    'cat ~/.a""ws/credentials',
    "cat /Users/*/.a?s/credentials",
    "rm --recursive x",
    "find . -name '*.md' -delete",
    "python3 -c 'import shutil; shutil.rmtree(\"x\")'",
]
ALLOW = [
    "aws sts get-caller-identity",
    "aws s3api create-bucket --bucket demo-harness-1",
    "aws s3 ls --endpoint-url https://127.0.0.1:9297",
    'aws dynamodb put-item --table-name t --item \'{"orderId":{"S":"1"}}\'',
    "cat report.md && rm report.tmp",
    "echo 'see https://docs.aws.amazon.com/emulator' > notes.md",
]
# The file tools carry a path, not a command. The hook checks it too (EmulatorShell fences the rest).
BLOCK_FILE_TOOLS = [
    ("read", "/Users/someone/.aws/credentials"),
    ("write", "/Users/someone/.aws/config"),
]
ALLOW_FILE_TOOLS = [
    ("read", "/home/demo/out/work/report.md"),
    ("write", "/home/demo/out/work/notes.md"),
]


def run(command: str, tool: str = "shell") -> bool:
    key = "command" if tool == "shell" else "path"
    event = SimpleNamespace(
        tool_use={"name": tool, "input": {key: command}}, cancel_tool=False
    )
    # A stand-in with only the two attributes the hook uses.
    agent.guard_and_print(cast(BeforeToolCallEvent, event))
    return bool(event.cancel_tool)


def main() -> None:
    failed = [c for c in BLOCK if not run(c)] + [c for c in ALLOW if run(c)]
    failed += [f"{t} {p}" for t, p in BLOCK_FILE_TOOLS if not run(p, t)]
    failed += [f"{t} {p}" for t, p in ALLOW_FILE_TOOLS if run(p, t)]
    for c in failed:
        print(f"FAIL wrong decision for: {c}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
