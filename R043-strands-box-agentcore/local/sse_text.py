# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Join the streamed text of an `agentcore invoke` reply, and list the tool calls and results.

    agentcore invoke ... | python3 sse_text.py

`agentcore invoke` prints the Strands agent's stream as server-sent events, one `data: {...}` line
per event. This keeps the model's text (contentBlockDelta.delta.text), the tool names it called
(contentBlockStart.start.toolUse.name), and the token usage line. Standard library only.
"""

import json
import sys


def parse(lines):
    """Return (text, tool_names, usage) from SSE lines."""
    text, tools, usage = [], [], None
    for line in lines:
        line = line.strip()
        if not line.startswith("data:"):
            continue
        try:
            ev = json.loads(line[5:].strip())
        except ValueError:
            continue
        ev = ev.get("event", ev) if isinstance(ev, dict) else {}
        if not isinstance(ev, dict):
            continue
        delta = (ev.get("contentBlockDelta") or {}).get("delta") or {}
        if isinstance(delta.get("text"), str):
            text.append(delta["text"])
        start = (ev.get("contentBlockStart") or {}).get("start") or {}
        name = (start.get("toolUse") or {}).get("name")
        if name:
            tools.append(name)
        meta = ev.get("metadata") or {}
        if meta.get("usage"):
            usage = meta["usage"]
    return "".join(text), tools, usage


def main() -> int:
    text, tools, usage = parse(sys.stdin)
    if tools:
        print("tool calls: " + ", ".join(tools))
    print(text.strip() or "(no text in the reply)")
    if usage:
        print("tokens: {} in, {} out".format(usage.get("inputTokens"), usage.get("outputTokens")))
    return 0 if text.strip() else 1


if __name__ == "__main__":
    sys.exit(main())
