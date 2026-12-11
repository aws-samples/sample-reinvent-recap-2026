# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Unit tests for lambda/handler.py with boto3 and pg8000 replaced by fakes (no AWS account, no database).

What they pin down: the runner takes its host from its own configuration and its user and password from the
secret, refuses any request that tries to choose them, and connects with certificate and host-name checks on.
"""
import json
import os
import ssl
import sys
import types

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lambda"))

FAKE_VALUE = "fake-value-for-test"
calls = {"connect": [], "secret_ids": [], "statements": []}


class FakeConnection:
    row_count = 1

    def __init__(self, **kwargs):
        calls["connect"].append(kwargs)

    def run(self, stmt):
        calls["statements"].append(stmt)
        return [[1, None]]

    def close(self):
        pass


class FakeSecrets:
    def get_secret_value(self, SecretId):
        calls["secret_ids"].append(SecretId)
        return {"SecretString": json.dumps({"username": "demoadmin", "password": FAKE_VALUE})}


boto3 = types.ModuleType("boto3")
boto3.client = lambda *_a, **_k: FakeSecrets()
botocore = types.ModuleType("botocore")
botocore_config = types.ModuleType("botocore.config")
botocore_config.Config = lambda **_k: None
pg8000 = types.ModuleType("pg8000")
pg8000_native = types.ModuleType("pg8000.native")
pg8000_native.Connection = FakeConnection
pg8000.native = pg8000_native
sys.modules.update({"boto3": boto3, "botocore": botocore, "botocore.config": botocore_config,
                    "pg8000": pg8000, "pg8000.native": pg8000_native})

import handler  # noqa: E402

PARENT = "r064-brn-parent.cluster-abc123.us-east-2.rds.amazonaws.com"
BRANCH = "abc123.branch.us-east-2.rds.amazonaws.com"
ARN_FROM_CONFIG = "arn-from-config"
os.environ.update(DB_NAME="demo", SECRET_ARN=ARN_FROM_CONFIG,
                  DB_HOSTS=json.dumps({"parent": PARENT, "pr-123": BRANCH}))

seen_ctx = {}
real_create = ssl.create_default_context


def fake_create(*args, **kwargs):
    seen_ctx["cafile"] = kwargs.get("cafile")
    return real_create()


handler.ssl.create_default_context = fake_create


def refused(event):
    try:
        handler.handler(event, None)
    except handler.RunnerError:
        return True
    return False


# a normal request: host from the table, credentials from the secret, TLS verified
out = handler.handler({"target": "pr-123", "statements": ["select 1", "select 2"]}, None)
conn = calls["connect"][0]
assert conn["host"] == BRANCH and conn["port"] == 5432 and conn["database"] == "demo"
assert conn["user"] == "demoadmin" and conn["password"] == FAKE_VALUE
assert calls["secret_ids"] == [ARN_FROM_CONFIG]
assert out == {"results": [{"rows": [["1", None]], "rowcount": 1}] * 2}
assert str(seen_ctx["cafile"]).endswith("global-bundle.pem")
ctx = conn["ssl_context"]
assert ctx.verify_mode == ssl.CERT_REQUIRED and ctx.check_hostname is True

# a caller cannot choose the host, port, user, password or database
n_connects = len(calls["connect"])
for extra in ("host", "port", "user", "password", "database", "arn"):
    assert refused({"target": "parent", "statements": ["select 1"], extra: "x"}), extra
# an unknown target, a missing target and bad statement lists are refused
for bad in ({"statements": ["select 1"]}, {"target": "nope", "statements": ["select 1"]},
            {"target": ["parent"], "statements": ["select 1"]}, {"target": "parent", "statements": []},
            {"target": "parent", "statements": [1]}, {"target": "parent", "statements": "select 1"},
            {"target": "parent", "statements": ["select 1"] * 51}):
    assert refused(bad), bad
assert len(calls["connect"]) == n_connects, "a refused request must not open a connection"

# a configured host that is not an RDS endpoint is refused even for a known target
os.environ["DB_HOSTS"] = json.dumps({"parent": "evil.example.com"})
assert refused({"target": "parent", "statements": ["select 1"]})
print("handler tests ok")
