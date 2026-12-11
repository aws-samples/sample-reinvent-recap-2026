# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline safety checks: teardown deletes only tagged resources, the cluster gets a dedicated security group and
encrypted storage, and no real account ID is in the demo folder."""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLACEHOLDERS = {"123456789012"}
failures: list[str] = []


def read(name: str) -> str:
    return (ROOT / name).read_text(encoding="utf-8")


setup, teardown, lib = read("setup.sh"), read("teardown.sh"), read("lib.sh")

# 1. every x_* existence check that teardown acts on requires the demo tag
for m in re.finditer(r"^(x_\w+)\(\)\s*\{(.*?)\}\s*$", teardown, re.M):
    name, body = m.group(1), m.group(2)
    if "owned_" not in body:
        failures.append(f"teardown.sh {name} does not check the demo tag")
if not re.search(r"^x_sg\(\)", teardown, re.M):
    failures.append("teardown.sh has no x_sg check")

# 2. teardown_all never decides to delete from a raw existence check (e_*), except the 'cluster is gone' test
body = teardown[teardown.index("teardown_all() {"):teardown.index("  # report")]
raw = sorted(set(re.findall(r"\be_\w+", body)) - {"e_cluster"})
if raw:
    failures.append("teardown_all uses raw existence checks: " + ", ".join(raw))

# 3. lib.sh defines an owned_* check for each resource teardown deletes
for res in ("integration", "cluster", "writer", "params", "subnets", "workgroup", "results", "bucket", "sg"):
    if not re.search(rf"^owned_{res}\(\)", lib, re.M):
        failures.append(f"lib.sh has no owned_{res}")

# 4. the cluster has its own security group and encrypted storage; setup refuses an ingress rule
create = setup[setup.index("aws rds create-db-cluster"):]
create = create[:create.index("create-db-instance")]
if '--vpc-security-group-ids "$SG"' not in create:
    failures.append("create-db-cluster does not pass --vpc-security-group-ids")
if "--storage-encrypted" not in create:
    failures.append("create-db-cluster does not pass --storage-encrypted")
if "IpPermissions" not in setup:
    failures.append("setup.sh does not check the security group for ingress rules")

# 5. setup refuses to reuse a resource it did not create
if "FOREIGN" not in setup or "die" not in setup[setup.index("FOREIGN"):]:
    failures.append("setup.sh does not stop on resources without the demo tag")

# 6. no account ID in any text file of the demo (the documentation placeholder is fine)
for path in ROOT.rglob("*"):
    if not path.is_file() or path.suffix in {".pyc"} or "__pycache__" in path.parts:
        continue
    text = path.read_text(encoding="utf-8", errors="ignore")
    for n, line in enumerate(text.splitlines(), 1):
        for num in re.findall(r"(?<![0-9A-Za-z])[0-9]{12}(?![0-9A-Za-z])", line):
            if num not in PLACEHOLDERS:
                failures.append(f"{path.relative_to(ROOT)}:{n} holds a 12-digit number")

if failures:
    sys.exit("\n".join(failures))
