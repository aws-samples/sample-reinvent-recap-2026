# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Every AWS create call in setup.sh and run.sh carries the demo tag (within its continued command).
Text inside heredocs (printed help) is not a call and is skipped."""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CREATE = re.compile(r"aws (rds|lambda|iam|ec2) (create-branch|create-db-cluster|create-db-instance|"
                    r"create-db-subnet-group|create-function|create-role|create-security-group|create-vpc-endpoint)\b")
bad = []
for name in ("setup.sh", "run.sh"):
    lines = open(os.path.join(ROOT, name)).read().splitlines()
    in_doc = False
    for i, line in enumerate(lines):
        if in_doc:
            in_doc = line.strip() != "EOF"
            continue
        if "<<EOF" in line:
            in_doc = True
            continue
        if line.lstrip().startswith("#") or not CREATE.search(line):
            continue
        cmd, j = line, i
        while cmd.rstrip().endswith("\\") and j + 1 < len(lines):
            j += 1
            cmd += lines[j]
        # setup.sh sets TAG (rds, lambda, iam) and TAGSPEC (ec2); both carry demo=$OWNER_VALUE
        if "reinvent-2026-recap" not in cmd and not any(t in cmd for t in ('"$TAG"', '"$TAGSPEC"', "$OWNER_VALUE")):
            bad.append(f"{name}:{i + 1}")
if bad:
    sys.exit("untagged create calls: " + ", ".join(bad))
