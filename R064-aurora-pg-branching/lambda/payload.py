#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Build the runner's invoke payload, read its response, or build its environment.

  payload.py build TARGET (-c SQL | -f FILE)   JSON for the runner to stdout; TARGET is "parent" or a branch name
  payload.py cell RESPONSE_FILE                first cell of the last statement's first row
  payload.py split FILE                        the statements in FILE, one JSON list
  payload.py env [KEY=VALUE | host:NAME=HOST]...
                                               reads the runner's current variables (JSON, or null) from stdin and
                                               prints {"Variables": {...}} with the changes applied

The request never carries a host, user or password: the runner reads those from its own configuration and secret.
A statement file separates statements with a line holding only ";;".
"""

from __future__ import annotations

import json
import re
import sys
from typing import Final

SETTABLE: Final = frozenset({"SECRET_ARN", "DB_NAME"})
NAME: Final = re.compile(r"[A-Za-z][A-Za-z0-9-]{0,62}")
HOST: Final = re.compile(r"[a-z0-9][a-z0-9.-]{0,200}\.rds\.amazonaws\.com")


def split_statements(text: str) -> list[str]:
    parts: list[str] = []
    cur: list[str] = []
    for line in text.splitlines():
        if line.strip() == ";;":
            parts.append("\n".join(cur))
            cur = []
        else:
            cur.append(line)
    parts.append("\n".join(cur))
    return [p.strip() for p in parts if p.strip() and not all(
        ln.strip().startswith("--") or not ln.strip() for ln in p.splitlines())]


def first_cell(resp: dict[str, object]) -> str:
    if "errorMessage" in resp:
        raise SystemExit("runner error: " + str(resp["errorMessage"]))
    results = resp.get("results")
    if not isinstance(results, list) or not results or not isinstance(results[-1], dict):
        raise SystemExit("runner error: unexpected response")
    rows = results[-1].get("rows")
    return str(rows[0][0]) if rows else ""


def build_request(target: str, flag: str, arg: str) -> dict[str, object]:
    if NAME.fullmatch(target) is None:
        raise SystemExit(f"target '{target}' is not a branch name or 'parent'")
    if flag == "-f":
        with open(arg, encoding="utf-8") as f:
            stmts = split_statements(f.read())
    elif flag == "-c":
        stmts = [arg]
    else:
        raise SystemExit(__doc__)
    return {"target": target, "statements": stmts}


def build_env(current: dict[str, str] | None, changes: list[str]) -> dict[str, dict[str, str]]:
    """Apply KEY=VALUE and host:NAME=HOST changes to the runner's variables; return a new mapping."""
    variables = dict(current or {})
    hosts: dict[str, str] = json.loads(variables.get("DB_HOSTS", "{}"))
    for change in changes:
        key, _, value = change.partition("=")
        if key.startswith("host:"):
            name = key[len("host:"):]
            if NAME.fullmatch(name) is None or HOST.fullmatch(value) is None:
                raise SystemExit(f"refusing host entry '{name}': need a name and an RDS endpoint")
            hosts[name] = value
        elif key in SETTABLE and value:
            variables[key] = value
        else:
            raise SystemExit(f"refusing to set '{key}'")
    variables["DB_HOSTS"] = json.dumps(hosts, sort_keys=True)
    return {"Variables": variables}


def main(argv: list[str]) -> None:
    cmd = argv[1] if len(argv) > 1 else ""
    if cmd == "build" and len(argv) == 5:
        print(json.dumps(build_request(argv[2], argv[3], argv[4])))
    elif cmd == "cell" and len(argv) == 3:
        with open(argv[2], encoding="utf-8") as f:
            print(first_cell(json.load(f)))
    elif cmd == "split" and len(argv) == 3:
        with open(argv[2], encoding="utf-8") as f:
            print(json.dumps(split_statements(f.read())))
    elif cmd == "env":
        print(json.dumps(build_env(json.load(sys.stdin), argv[2:])))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
