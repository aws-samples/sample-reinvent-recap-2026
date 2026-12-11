# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The data rules in setup.sh follow the tutorial's order: (1) TargetPrefix + exclude every column, (2) include the
database's columns, (3) exclude ssn everywhere. Later rules override earlier ones."""
import json
import os
import re

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
src = open(os.path.join(root, "setup.sh")).read()
m = re.search(r'RULES="(\[.*\])"\n', src)
assert m, "RULES not found in setup.sh"
text = m.group(1).replace('\\"', '"').replace("$TARGET_PREFIX", "demo").replace("$DB_NAME", "testdb")
rules = json.loads(text)
assert len(rules) == 3
assert rules[0]["Properties"] == {"TargetPrefix": "demo", "ExcludeColumns": ["*"]}
assert rules[1]["Database"] == "testdb" and rules[1]["Properties"] == {"IncludeColumns": ["*"]}
assert rules[2]["Properties"] == {"ExcludeColumns": ["ssn"]}
