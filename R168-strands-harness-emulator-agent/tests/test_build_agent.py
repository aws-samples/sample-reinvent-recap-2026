# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The agent gets exactly the shell and file tools: no subagent, web or programmatic tool caller.

A subagent would run its own tool calls, which the guard hook on this agent never sees. Builds the
agent offline (no model call) in a temporary folder.
"""

import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import agent

FORBIDDEN = ("subagent", "web_fetch", "web_search", "programmatic_tool_caller")
MODEL = "bedrock/global.anthropic.claude-sonnet-5-5"
# The TypeScript and Rust tests pin the same list, read from the same file.
CONTRACT = json.loads(
    Path(__file__).with_name("contract.json").read_text(encoding="utf-8")
)
BUILTIN_TOOLS = CONTRACT["builtin_tools"]
EXPECTED_TOOLS = {*BUILTIN_TOOLS, *CONTRACT["harness_added_tools"]["python"]}


def main() -> None:
    os.environ.setdefault("AWS_REGION", "us-east-1")
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        # Building the agent starts nothing: the container is only named here, no Docker call is made.
        shells = {
            "container": agent.ContainerShell(9399, work, "r168-shell-test"),
            "host": agent.EmulatorShell(9399, work),
        }
        for label, shell in shells.items():
            built = agent.build_agent(MODEL, shell)
            names = set(built.tool_names)
            if list(agent.BUILTIN_TOOLS) != BUILTIN_TOOLS or names != EXPECTED_TOOLS:
                print(
                    f"FAIL {label}: tools {sorted(names)} differ from contract.json {sorted(EXPECTED_TOOLS)}"
                )
                failed += 1
            for name in FORBIDDEN:
                if name in names:
                    print(
                        f"FAIL {label}: built-in tool {name!r} is enabled: {sorted(names)}"
                    )
                    failed += 1
            if "shell" not in names:
                print(f"FAIL {label}: the shell tool is missing: {sorted(names)}")
                failed += 1
            if any(n.startswith("sandbox_") for n in names):
                print(
                    f"FAIL {label}: the sandbox's own tools were added next to the built-ins: {sorted(names)}"
                )
                failed += 1
            if built.sandbox is not shell:
                print(f"FAIL {label}: the agent does not use the given sandbox")
                failed += 1
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
