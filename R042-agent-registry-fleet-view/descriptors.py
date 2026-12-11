#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Print the --descriptors JSON for an AGENT record: an A2A agent card wrapped as the API expects.

    descriptors.py NAME "DESCRIPTION" SKILL_NAME

The card is passed to the API as a JSON *string* in descriptors.a2aAgentCard.data, which is why this
lives in Python instead of shell quoting. Standard library only.
"""
import json
import sys


def descriptors(name, description, skill):
    card = {
        "name": name,
        "description": description,
        "version": "1.0.0",
        "protocolVersion": "0.3.0",
        "url": "https://agents.example.com/" + name,
        "capabilities": {},
        "defaultInputModes": ["text"],
        "defaultOutputModes": ["text"],
        "skills": [{"id": skill, "name": skill, "description": description, "tags": [skill]}],
    }
    return {"a2aAgentCard": {"data": json.dumps(card), "dataSchemaVersion": "0.3"}}


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("usage: descriptors.py NAME DESCRIPTION SKILL")
    print(json.dumps(descriptors(*sys.argv[1:])))
