# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Control-plane helper for R041: create, inspect, update and delete the demo harness.

The installed AWS CLI v2 may predate the harness commands (they arrived in 2.34.35), so the
scripts call boto3 through this module instead. README.md lists the equivalent CLI commands.

    uv run python src/harness_admin.py create ROLE_ARN
    uv run python src/harness_admin.py arn | show | list | check | delete

check prints "none", "owned ID STATUS" or "foreign ID ROLE_NAME" and changes nothing. create,
set-default and delete act only on a harness whose execution role is the demo's role.
    uv run python src/harness_admin.py set-default MODEL_ID
"""

from __future__ import annotations

import os
import sys
import time
import uuid
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from demo_config import ConfigError, DemoConfig, load_config

if TYPE_CHECKING:
    from mypy_boto3_bedrock_agentcore_control import BedrockAgentCoreControlClient
    from mypy_boto3_bedrock_agentcore_control.type_defs import (
        HarnessModelConfigurationTypeDef,
        HarnessTypeDef,
    )

POLL_SECONDS: Final[float] = 5.0
WAIT_TIMEOUT_SECONDS: Final[float] = 600.0
# Ergo spends output tokens on reasoning; the model card asks for at least 8,192.
DEFAULT_MAX_TOKENS: Final[int] = 8192
SYSTEM_PROMPT: Final[str] = (
    "You are a concise assistant in a live demo. Reply in plain chat text, in at most "
    "12 lines. Do not call tools and do not write files."
)
TAGS: Final[dict[str, str]] = {"project": "r041-agentcore-harness-ergo"}
FAILED_STATES: Final[frozenset[str]] = frozenset(
    {"CREATE_FAILED", "UPDATE_FAILED", "DELETE_FAILED"}
)


class AdminError(Exception):
    """A control-plane call failed or the harness reached a failed state."""


@dataclass(frozen=True, slots=True)
class HarnessInfo:
    harness_id: str
    arn: str
    status: str
    version: str
    model_id: str
    failure_reason: str
    role_name: str


def control_client(cfg: DemoConfig) -> BedrockAgentCoreControlClient:
    session = boto3.Session(profile_name=cfg.profile or None, region_name=cfg.region)
    return session.client(
        "bedrock-agentcore-control",
        config=Config(retries={"max_attempts": 3, "mode": "standard"}),
    )


def bedrock_model(
    model_id: str, max_tokens: int = DEFAULT_MAX_TOKENS
) -> HarnessModelConfigurationTypeDef:
    return {"bedrockModelConfig": {"modelId": model_id, "maxTokens": max_tokens}}


def _info(h: HarnessTypeDef) -> HarnessInfo:
    model = h.get("model", {}).get("bedrockModelConfig", {})
    return HarnessInfo(
        harness_id=h["harnessId"],
        arn=h["arn"],
        status=h["status"],
        version=h.get("harnessVersion", "?"),
        model_id=model.get("modelId", "(service default)"),
        failure_reason=h.get("failureReason", ""),
        role_name=h.get("executionRoleArn", "").rsplit("/", 1)[-1],
    )


def _error_code(exc: ClientError) -> str:
    return str(exc.response.get("Error", {}).get("Code", ""))


def find_harness_id(client: BedrockAgentCoreControlClient, name: str) -> str | None:
    token: str | None = None
    while True:
        page = client.list_harnesses(nextToken=token) if token else client.list_harnesses()
        for summary in page["harnesses"]:
            if summary["harnessName"] == name and summary["status"] != "DELETING":
                return summary["harnessId"]
        token = page.get("nextToken")
        if not token:
            return None


def get_info(client: BedrockAgentCoreControlClient, harness_id: str) -> HarnessInfo | None:
    try:
        return _info(client.get_harness(harnessId=harness_id)["harness"])
    except ClientError as exc:
        if _error_code(exc) == "ResourceNotFoundException":
            return None
        raise


def is_owned(info: HarnessInfo, cfg: DemoConfig) -> bool:
    """True when the harness runs under this demo's execution role.

    setup.sh creates that role (tag-checked) and then the harness, so a same-named harness with a
    different role was made by someone else. Create, set-default and delete refuse it.
    """
    return info.role_name == cfg.role_name


def owned_harness_id(client: BedrockAgentCoreControlClient, cfg: DemoConfig) -> str | None:
    """Return the id of the demo's own harness, None if there is none.

    Raises:
        AdminError: a harness with the configured name exists but is not the demo's.
    """
    harness_id = find_harness_id(client, cfg.harness_name)
    if harness_id is None:
        return None
    info = get_info(client, harness_id)
    if info is None:
        return None
    if not is_owned(info, cfg):
        raise AdminError(
            f"harness {cfg.harness_name} exists but its execution role is '{info.role_name}', "
            f"not '{cfg.role_name}'. It was not created by this demo, so it is left alone. "
            "Pick another harness_name."
        )
    return harness_id


def wait_ready(
    client: BedrockAgentCoreControlClient,
    harness_id: str,
    *,
    timeout: float = WAIT_TIMEOUT_SECONDS,
    sleep: Callable[[float], None] = time.sleep,
) -> HarnessInfo:
    """Poll get-harness until READY.

    Raises:
        AdminError: a failed state, the harness vanished, or the timeout passed.
    """
    waited = 0.0
    while True:
        info = get_info(client, harness_id)
        if info is None:
            raise AdminError(f"harness {harness_id} disappeared while waiting for READY")
        if info.status == "READY":
            return info
        if info.status in FAILED_STATES:
            raise AdminError(f"harness {harness_id} is {info.status}: {info.failure_reason}")
        if waited >= timeout:
            raise AdminError(f"harness {harness_id} still {info.status} after {timeout:.0f}s")
        if waited % 30 == 0:
            print(f"  status {info.status}, waited {waited:.0f}s ...", file=sys.stderr)
        sleep(POLL_SECONDS)
        waited += POLL_SECONDS


def wait_deleted(
    client: BedrockAgentCoreControlClient,
    harness_id: str,
    *,
    timeout: float = WAIT_TIMEOUT_SECONDS,
    sleep: Callable[[float], None] = time.sleep,
) -> None:
    waited = 0.0
    while (info := get_info(client, harness_id)) is not None:
        if info.status == "DELETE_FAILED":
            raise AdminError(f"harness {harness_id} DELETE_FAILED: {info.failure_reason}")
        if waited >= timeout:
            raise AdminError(f"harness {harness_id} still {info.status} after {timeout:.0f}s")
        if waited % 30 == 0:
            print(f"  status {info.status}, waited {waited:.0f}s ...", file=sys.stderr)
        sleep(POLL_SECONDS)
        waited += POLL_SECONDS


def create(client: BedrockAgentCoreControlClient, cfg: DemoConfig, role_arn: str) -> HarnessInfo:
    existing = owned_harness_id(client, cfg)
    if existing:
        print(f"  harness {cfg.harness_name} already exists, reusing it", file=sys.stderr)
        return wait_ready(client, existing)
    resp = client.create_harness(
        harnessName=cfg.harness_name,
        clientToken=str(uuid.uuid4()),
        executionRoleArn=role_arn,
        model=bedrock_model(cfg.default_model_id),
        systemPrompt=[{"text": SYSTEM_PROMPT}],
        # Session context lives in the session's microVM; no Memory resource to create or pay for.
        memory={"disabled": {}},
        # [] is not documented as "no tools" (UpdateHarness API reference). The service accepted it
        # on 2026-12-07; re-test on each service release. The narrow execution role is the control.
        allowedTools=[],
        maxIterations=4,
        timeoutSeconds=180,
        tags=TAGS,
    )
    return wait_ready(client, resp["harness"]["harnessId"])


def set_default(
    client: BedrockAgentCoreControlClient, harness_id: str, model_id: str
) -> HarnessInfo:
    client.update_harness(
        harnessId=harness_id, clientToken=str(uuid.uuid4()), model=bedrock_model(model_id)
    )
    return wait_ready(client, harness_id)


def delete(client: BedrockAgentCoreControlClient, cfg: DemoConfig) -> str | None:
    harness_id = owned_harness_id(client, cfg)
    if harness_id is None:
        return None
    client.delete_harness(harnessId=harness_id, clientToken=str(uuid.uuid4()))
    wait_deleted(client, harness_id)
    return harness_id


def _require(client: BedrockAgentCoreControlClient, cfg: DemoConfig) -> str:
    harness_id = owned_harness_id(client, cfg)
    if harness_id is None:
        raise AdminError(f"no harness named {cfg.harness_name}. Run ./setup.sh first.")
    return harness_id


def check(client: BedrockAgentCoreControlClient, cfg: DemoConfig) -> str:
    """Read-only report: "none", "owned ID STATUS" or "foreign ID ROLE_NAME"."""
    harness_id = find_harness_id(client, cfg.harness_name)
    info = get_info(client, harness_id) if harness_id else None
    if info is None:
        return "none"
    if is_owned(info, cfg):
        return f"owned {info.harness_id} {info.status}"
    return f"foreign {info.harness_id} {info.role_name or '(none)'}"


def list_all(client: BedrockAgentCoreControlClient) -> list[str]:
    lines: list[str] = []
    token: str | None = None
    while True:
        page = client.list_harnesses(nextToken=token) if token else client.list_harnesses()
        lines += [f"{s['harnessName']} {s['harnessId']} {s['status']}" for s in page["harnesses"]]
        token = page.get("nextToken")
        if not token:
            return lines


def run(argv: Sequence[str], cfg: DemoConfig) -> int:
    client = control_client(cfg)
    cmd, args = (argv[0], argv[1:]) if argv else ("show", [])
    match cmd:
        case "create" if len(args) == 1:
            info = create(client, cfg, args[0])
            print(f"READY {info.harness_id} version {info.version} default model {info.model_id}")
        case "arn":
            info_or_none = get_info(client, _require(client, cfg))
            if info_or_none is None:
                raise AdminError("harness vanished")
            print(info_or_none.arn)
        case "show":
            shown = get_info(client, _require(client, cfg))
            if shown is None:
                raise AdminError("harness vanished")
            print(
                f"{shown.harness_id} {shown.status} version {shown.version} model {shown.model_id}"
            )
        case "set-default" if len(args) == 1:
            info = set_default(client, _require(client, cfg), args[0])
            print(f"READY {info.harness_id} version {info.version} default model {info.model_id}")
        case "delete":
            removed = delete(client, cfg)
            print(f"deleted {removed}" if removed else f"no harness named {cfg.harness_name}")
        case "check":
            print(check(client, cfg))
        case "list":
            print("\n".join(list_all(client)))
        case _:
            print(__doc__, file=sys.stderr)
            return 2
    return 0


def main() -> int:
    try:
        return run(sys.argv[1:], load_config(os.environ))
    except (ConfigError, AdminError) as exc:
        print(f"ERROR {exc}", file=sys.stderr)
        return 1
    except (ClientError, BotoCoreError) as exc:
        print(f"ERROR AWS: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
