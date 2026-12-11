# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""One typed way to call any boto3 operation.

boto3 has the AWS Context client (`context`, boto3 1.44.20) but no published type stubs for it, so
every call goes through `call()`: the operation name in, a plain JSON-like mapping out. The
helpers below read fields out of that mapping without trusting its shape.
"""

from __future__ import annotations

from collections.abc import Callable, Mapping
from typing import Protocol

import boto3
from botocore.client import BaseClient
from botocore.config import Config
from botocore.exceptions import ClientError

Json = Mapping[str, object]


class Caller(Protocol):
    """Anything that can run an operation by name. `Aws` in real runs, a fake in tests."""

    def call(self, service: str, operation: str, **params: object) -> Json: ...


class Aws:
    """Owns one boto3 session; hands out cached clients. Tests pass a fake with the same shape."""

    def __init__(self, profile: str, region: str) -> None:
        self.region = region
        self.session = boto3.Session(profile_name=profile or None, region_name=region)
        self._clients: dict[str, BaseClient] = {}

    def client(self, service: str) -> BaseClient:
        if service not in self._clients:
            cfg = Config(retries={"mode": "standard", "max_attempts": 5}, read_timeout=330)
            make: Callable[..., BaseClient] = self.session.client
            self._clients[service] = make(service, config=cfg)
        return self._clients[service]

    def call(self, service: str, operation: str, **params: object) -> Json:
        fn: Callable[..., object] = getattr(self.client(service), operation)
        result = fn(**params)
        if not isinstance(result, Mapping):
            raise TypeError(f"{service}.{operation} returned {type(result).__name__}")
        return {str(k): v for k, v in result.items() if k != "ResponseMetadata"}


def error_code(exc: ClientError) -> str:
    err = exc.response.get("Error", {})
    return str(err.get("Code", ""))


def text(data: object, *path: str) -> str:
    """data[path[0]][path[1]]... as a string; empty string when any step is missing."""
    cur = data
    for key in path:
        if not isinstance(cur, Mapping):
            return ""
        cur = cur.get(key)
    return cur if isinstance(cur, str) else ""


def strings(data: object, key: str) -> list[str]:
    seq = data.get(key) if isinstance(data, Mapping) else None
    return [x for x in seq if isinstance(x, str)] if isinstance(seq, list) else []


def items(data: object, key: str) -> list[Json]:
    """data[key] as a list of mappings (skips anything that is not a mapping)."""
    seq = data.get(key) if isinstance(data, Mapping) else None
    if not isinstance(seq, list):
        return []
    return [{str(k): v for k, v in x.items()} for x in seq if isinstance(x, Mapping)]
