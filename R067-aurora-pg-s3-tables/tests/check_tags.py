# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Every AWS create call in setup.sh carries the demo tag (within its continued command)."""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CREATE = re.compile(r"aws (rds|s3tables|athena|s3api) (create-db-cluster|create-db-instance|create-db-subnet-group|"
                    r"create-db-cluster-parameter-group|create-integration|create-table-bucket|create-work-group|"
                    r"put-bucket-tagging)\b|aws ec2 create-security-group\b")
bad = []
lines = open(os.path.join(ROOT, "setup.sh")).read().splitlines()
for i, line in enumerate(lines):
    if line.lstrip().startswith("#") or not CREATE.search(line):
        continue
    cmd, j = line, i
    while cmd.rstrip().endswith("\\") and j + 1 < len(lines):
        j += 1
        cmd += lines[j]
    if '"$TAG"' not in cmd and "TAG_KEY" not in cmd:  # TAG="Key=$TAG_KEY,Value=$TAG_VALUE"
        bad.append(f"setup.sh:{i + 1}")
if "TAG_VALUE=reinvent-2026-recap" not in open(os.path.join(ROOT, "lib.sh")).read():
    bad.append("lib.sh: TAG_VALUE")
if bad:
    sys.exit("untagged create calls: " + ", ".join(bad))
