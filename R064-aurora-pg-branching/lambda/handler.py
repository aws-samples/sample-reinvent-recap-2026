# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""SQL runner that lives inside the cluster's VPC so the demo needs no VPC networking from the laptop.

Event:   {"target": "parent" | "<branch name>", "statements": ["sql", ...]}
Returns: {"results": [{"rows": [[...]], "rowcount": n} ...]} with every value as a string.

The caller chooses a target name and the SQL, nothing else. The host comes from the DB_HOSTS table in this
function's own configuration (written by setup.sh and run.sh), and the user and password come from the cluster's
managed Secrets Manager secret (SECRET_ARN). An event that carries host, port, user or password is refused.
The server certificate is verified against the RDS CA bundle packaged next to this file.
"""

from __future__ import annotations

import json
import os
import re
import ssl
from collections.abc import Mapping
from pathlib import Path
from typing import Final

import boto3
import pg8000.native
from botocore.config import Config

CA_BUNDLE: Final = Path(__file__).resolve().parent / "global-bundle.pem"
PORT: Final = 5432
MAX_STATEMENTS: Final = 50
ALLOWED_KEYS: Final = frozenset({"target", "statements"})
RDS_HOST: Final = re.compile(r"[a-z0-9][a-z0-9.-]{0,200}\.rds\.amazonaws\.com")
DB_NAME: Final = re.compile(r"[a-z][a-z0-9_]{0,30}")


class RunnerError(ValueError):
    """The request is not one this runner serves."""


def host_for(target: object, hosts: Mapping[str, object]) -> str:
    """Return the configured host for a target name, or refuse."""
    if not isinstance(target, str) or target not in hosts:
        raise RunnerError("unknown target")
    host = hosts[target]
    if not isinstance(host, str) or RDS_HOST.fullmatch(host) is None:
        raise RunnerError("the configured host is not an RDS endpoint")
    return host


def statements_from(raw: object) -> list[str]:
    """Return the statements to run, or refuse."""
    if not isinstance(raw, list) or not raw or len(raw) > MAX_STATEMENTS:
        raise RunnerError(f"statements must be a list of 1 to {MAX_STATEMENTS} strings")
    if not all(isinstance(s, str) and s.strip() for s in raw):
        raise RunnerError("every statement must be a non-empty string")
    return [str(s) for s in raw]


def credentials(secret_arn: str) -> tuple[str, str]:
    """Read the master user and password from the cluster's managed secret (never logged)."""
    client = boto3.client(
        "secretsmanager",
        config=Config(connect_timeout=5, read_timeout=10, retries={"max_attempts": 2}),
    )
    secret = json.loads(client.get_secret_value(SecretId=secret_arn)["SecretString"])
    return str(secret["username"]), str(secret["password"])


def handler(event: Mapping[str, object], _context: object) -> dict[str, list[dict[str, object]]]:
    extra = set(event) - ALLOWED_KEYS
    if extra:
        raise RunnerError("only target and statements are accepted")
    hosts = json.loads(os.environ.get("DB_HOSTS", "{}"))
    host = host_for(event.get("target"), hosts)
    statements = statements_from(event.get("statements"))
    database = os.environ["DB_NAME"]
    if DB_NAME.fullmatch(database) is None:
        raise RunnerError("DB_NAME is not a valid database name")
    user, password = credentials(os.environ["SECRET_ARN"])

    ctx = ssl.create_default_context(cafile=str(CA_BUNDLE))  # verifies the chain and the host name
    conn = pg8000.native.Connection(
        user=user, password=password, host=host, port=PORT, database=database,
        ssl_context=ctx, timeout=120,
    )
    results: list[dict[str, object]] = []
    try:
        for stmt in statements:
            rows = conn.run(stmt)
            results.append({
                "rows": [[None if v is None else str(v) for v in r] for r in (rows or [])],
                "rowcount": conn.row_count,
            })
    finally:
        conn.close()
    return {"results": results}
