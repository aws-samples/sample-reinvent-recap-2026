# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Unit tests for lambda/payload.py (standard library only)."""
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lambda"))
import payload  # noqa: E402

PAYLOAD = os.path.join(HERE, "..", "lambda", "payload.py")

# the repo's own files split into the expected statements
seed = payload.split_statements(open(os.path.join(HERE, "..", "seed", "seed.sql")).read())
assert len(seed) == 2 and "CREATE TABLE IF NOT EXISTS orders" in seed[0]
assert "generate_series(1, 200000)" in seed[1]
mig = payload.split_statements(open(os.path.join(HERE, "..", "migrations", "destructive.sql")).read())
assert len(mig) == 2 and "DROP COLUMN legacy_code" in mig[0] and mig[1].startswith("UPDATE orders")

# comment-only chunks are dropped, trailing separator is fine
assert payload.split_statements("-- c\n;;\nselect 1\n;;\n") == ["select 1"]

# response parsing
assert payload.first_cell({"results": [{"rows": [], "rowcount": 1}, {"rows": [["200000"]], "rowcount": 1}]}) == "200000"
assert payload.first_cell({"results": [{"rows": [], "rowcount": 0}]}) == ""
try:
    payload.first_cell({"errorMessage": "boom"})
    raise AssertionError("expected SystemExit")
except SystemExit as e:
    assert "boom" in str(e)

# build carries a target and SQL only: no host, user or password, whatever is in the environment
env = dict(os.environ, PGPASSWORD="not-used-by-build")
with tempfile.NamedTemporaryFile("w", suffix=".sql", delete=False) as f:
    f.write("select 1\n;;\nselect 2\n")
out = subprocess.run([sys.executable, PAYLOAD, "build", "pr-123", "-f", f.name],
                     check=True, capture_output=True, text=True, env=env).stdout
assert json.loads(out) == {"target": "pr-123", "statements": ["select 1", "select 2"]}
assert "not-used-by-build" not in out
os.unlink(f.name)
assert payload.build_request("parent", "-c", "select 1") == {"target": "parent", "statements": ["select 1"]}
for bad in ("a.b", "x;y", "1abc", ""):
    try:
        payload.build_request(bad, "-c", "select 1")
        raise AssertionError(f"expected SystemExit for target {bad!r}")
    except SystemExit:
        pass

# environment merge: sets the two allowed keys, keeps the host table, refuses everything else
HOST = "r064-brn-parent.cluster-abc123.us-east-2.rds.amazonaws.com"
first = payload.build_env(None, ["SECRET_ARN=arn:aws:secretsmanager:us-east-2:ACCOUNT:secret:x", "DB_NAME=demo", f"host:parent={HOST}"])
v = first["Variables"]
assert v["DB_NAME"] == "demo" and json.loads(v["DB_HOSTS"]) == {"parent": HOST}
second = payload.build_env(v, ["host:pr-123=abc.branch.us-east-2.rds.amazonaws.com"])
assert set(json.loads(second["Variables"]["DB_HOSTS"])) == {"parent", "pr-123"} and second["Variables"]["SECRET_ARN"] == v["SECRET_ARN"]
assert "pr-123" not in json.loads(v["DB_HOSTS"])  # the input mapping is not mutated
for bad in (["PGPASSWORD=x"], ["host:parent=evil.example.com"], ["host:bad name=a.rds.amazonaws.com"], ["DB_NAME="], ["AWS_REGION=x"]):
    try:
        payload.build_env(None, bad)
        raise AssertionError(f"expected SystemExit for {bad!r}")
    except SystemExit:
        pass
print("payload tests ok")
