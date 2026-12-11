#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Reads `aws devops-agent list-associations --output json` files and prints the constellation connections.

  connections.py show NAME=FILE [NAME=FILE ...]    one line per connection side
  connections.py count NAME=FILE [NAME=FILE ...]   print how many connection sides have status valid

A constellation side is an association whose configuration holds an `agentspace` block. Standard library only.
"""
import json
import sys


def sides(path):
    out = []
    for a in json.load(open(path)).get("associations", []):
        cfg = (a.get("configuration") or {}).get("agentspace")
        if cfg:
            out.append({"status": a.get("status", "?"), "relationship": cfg.get("relationshipType", "?"),
                        "target": cfg.get("targetAgentSpaceArn", "?"), "name": cfg.get("targetAgentSpaceName", "")})
    return out


def parse(args):
    pairs = [x.split("=", 1) for x in args if "=" in x]
    return [(n, sides(f)) for n, f in pairs]


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("show", "count"):
        print(__doc__)
        return 2
    data = parse(sys.argv[2:])
    if sys.argv[1] == "count":
        print(sum(1 for _, ss in data for s in ss if s["status"] == "valid"))
        return 0
    for space, ss in data:
        for s in ss:
            print("%-10s is the %-7s of %s  status=%s" % (space, s["relationship"], s["target"].split("/")[-1], s["status"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
