# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Apply the R043 changes to a project made by `agentcore create --template agent-python-strands-box-container`.

    python3 apply.py <project-dir> tool          add the fetch_site tool to app/agent/main.py
    python3 apply.py <project-dir> settings      tag resources demo=reinvent-2026-recap, gateway app logs off
    python3 apply.py <project-dir> allow-github  add [egress.github] to the Box profile
    python3 apply.py <project-dir> deny-github   take [egress.github] out again (reset)
    python3 apply.py <project-dir> status        print which changes are in place

Every change is idempotent. Standard library only (system python3 3.9 is fine).
"""

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ANCHOR = "tools.append(add_numbers)\n"
TOOL_MARK = "def fetch_site("
EGRESS_MARK = "[egress.github]"
TAG = ("demo", "reinvent-2026-recap")


def _read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def _write(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def add_tool(main_py: str, snippet: str) -> str:
    """Return main.py with the fetch_site snippet inserted after the template's add_numbers line."""
    if TOOL_MARK in main_py:
        return main_py
    if ANCHOR not in main_py:
        raise ValueError("main.py has no line 'tools.append(add_numbers)'; was it made by the Box template?")
    return main_py.replace(ANCHOR, ANCHOR + snippet, 1)


def set_settings(spec: dict) -> dict:
    """Tag the runtimes, gateways and memories, and turn the Box gateway's application logs off."""
    for key in ("runtimes", "agentCoreGateways", "memories"):
        for res in spec.get(key) or []:
            res.setdefault("tags", {})[TAG[0]] = TAG[1]
    for gw in spec.get("agentCoreGateways") or []:
        gw["enableApplicationLogs"] = False
    return spec


def allow_github(profile: str, snippet: str) -> str:
    if EGRESS_MARK in profile:
        return profile
    return profile.rstrip("\n") + "\n" + snippet


def deny_github(profile: str) -> str:
    """Drop the [egress.github] table and its lines, up to the next table or the end."""
    out, skipping = [], False
    for line in profile.splitlines(keepends=True):
        stripped = line.strip()
        if stripped == EGRESS_MARK:
            skipping = True
            continue
        if skipping and stripped.startswith("["):
            skipping = False
        if not skipping:
            out.append(line)
    return "".join(out).rstrip("\n") + "\n"


def main(argv) -> int:
    if len(argv) != 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    proj, what = argv
    main_py = os.path.join(proj, "app", "agent", "main.py")
    spec_path = os.path.join(proj, "agentcore", "agentcore.json")
    profile_path = os.path.join(proj, ".box", "agent", "local", "profile.toml")
    if what == "tool":
        _write(main_py, add_tool(_read(main_py), _read(os.path.join(HERE, "fetch_site_tool.py"))))
    elif what == "settings":
        spec = set_settings(json.loads(_read(spec_path)))
        _write(spec_path, json.dumps(spec, indent=2) + "\n")
    elif what == "allow-github":
        _write(profile_path, allow_github(_read(profile_path), _read(os.path.join(HERE, "profile_allow_github.toml"))))
    elif what == "deny-github":
        _write(profile_path, deny_github(_read(profile_path)))
    elif what == "status":
        print("fetch_site tool: " + ("yes" if TOOL_MARK in _read(main_py) else "no"))
        print("egress github:   " + ("allowed" if EGRESS_MARK in _read(profile_path) else "not allowed"))
    else:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
