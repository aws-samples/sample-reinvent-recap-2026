#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Reads a JSON list of CloudTrail event documents (strings) on stdin and prints one line for each
that names one of the given needles (session role name, session id) anywhere in the event.
Credentials are never printed: only time, event name, event source and the acting identity."""
import json
import sys


def lines(events, needles):
    out = []
    for raw in events:
        doc = json.loads(raw) if isinstance(raw, str) else raw
        text = json.dumps(doc)
        if not any(n and n in text for n in needles):
            continue
        who = doc.get("userIdentity", {})
        actor = who.get("arn") or who.get("invokedBy") or who.get("type", "?")
        out.append(f"{doc.get('eventTime', '?')}  {doc.get('eventName', '?'):<34} {doc.get('eventSource', '?'):<28} {actor}")
    return sorted(out)


if __name__ == "__main__":
    for line in lines(json.load(sys.stdin), sys.argv[1:]):
        print(line)
