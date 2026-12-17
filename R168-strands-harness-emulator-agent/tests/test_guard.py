# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The safety hook must block commands that try to leave the Emulator, and let normal ones through.

The cases and the rule reasons come from tests/contract.json, which the TypeScript and Rust tests
read too, so all three agents are held to the same decisions.
"""

import json
import sys
from pathlib import Path
from types import SimpleNamespace
from typing import cast

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from strands.hooks import BeforeToolCallEvent

import agent

GUARD = json.loads(
    (Path(__file__).with_name("contract.json")).read_text(encoding="utf-8")
)["guard"]


def run(command: str, tool: str = "shell") -> bool:
    key = "command" if tool == "shell" else "path"
    event = SimpleNamespace(
        tool_use={"name": tool, "input": {key: command}}, cancel_tool=False
    )
    # A stand-in with only the two attributes the hook uses.
    agent.guard_and_print(cast(BeforeToolCallEvent, event))
    return bool(event.cancel_tool)


def main() -> None:
    reasons = [reason for _, reason in agent.GUARD_RULES]
    same_rules = reasons == GUARD["reasons"]
    if not same_rules:
        print(
            f"FAIL GUARD_RULES reasons differ from contract.json, in order: {reasons}"
        )
    failed = [c for c in GUARD["block"] if not run(c)]
    failed += [c for c in GUARD["allow"] if run(c)]
    failed += [
        f"{c['tool']} {c['path']}"
        for c in GUARD["block_file_tools"]
        if not run(c["path"], c["tool"])
    ]
    failed += [
        f"{c['tool']} {c['path']}"
        for c in GUARD["allow_file_tools"]
        if run(c["path"], c["tool"])
    ]
    for c in failed:
        print(f"FAIL wrong decision for: {c}")
    sys.exit(1 if failed or not same_rules else 0)


if __name__ == "__main__":
    main()
