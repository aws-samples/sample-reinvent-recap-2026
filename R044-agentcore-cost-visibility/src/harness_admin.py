# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Control-plane helper for R044: create, inspect and delete the demo harness.

The harness API arrived in AWS CLI 2.34.35, so the scripts call boto3 through this module.

    uv run python src/harness_admin.py create ROLE_ARN
    uv run python src/harness_admin.py show | agent-id | runtime-id | list | delete

`create` reuses, and `delete` removes, only a harness that carries the ownership tag in `TAGS`.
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
DEFAULT_MAX_TOKENS: Final[int] = 2048
# A session's Runtime compute cost is written after its microVM stops. The minimum idle timeout
# (60 s, service model) makes that happen soon after the last turn instead of after the default.
IDLE_TIMEOUT_SECONDS: Final[int] = 60
CODE_INTERPRETER_TOOL: Final[str] = "code_interpreter"
SYSTEM_PROMPT: Final[str] = (
    "You are the quartermaster of a monster-hunters' guild in a live demo. Answer in plain "
    "text. Keep answers short unless asked for detail. Use the code interpreter only when a "
    "question asks you to compute or simulate something."
)
TAGS: Final[dict[str, str]] = {"project": "r044-agentcore-cost-visibility"}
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
    model_id: str
    runtime_arn: str
    failure_reason: str

    @property
    def agent_id(self) -> str:
        """The `AgentId` dimension of `EstimatedCostByAgent`, in the doc's example form.

        UNVERIFIED for a harness: the doc's example is a runtime endpoint ARN.
        """
        if not self.runtime_arn:
            return ""
        return f"{self.runtime_arn}/runtime-endpoint/DEFAULT:DEFAULT"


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


def to_info(h: HarnessTypeDef) -> HarnessInfo:
    model = h.get("model", {}).get("bedrockModelConfig", {})
    runtime = h.get("environment", {}).get("agentCoreRuntimeEnvironment", {})
    return HarnessInfo(
        harness_id=h["harnessId"],
        arn=h["arn"],
        status=h["status"],
        model_id=model.get("modelId", "(service default)"),
        runtime_arn=runtime.get("agentRuntimeArn", ""),
        failure_reason=h.get("failureReason", ""),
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


def is_owned(client: BedrockAgentCoreControlClient, harness_arn: str) -> bool:
    """True when the harness carries every ownership tag in `TAGS`."""
    tags = client.list_tags_for_resource(resourceArn=harness_arn).get("tags", {})
    return all(tags.get(key) == value for key, value in TAGS.items())


def require_owned(client: BedrockAgentCoreControlClient, harness_id: str, name: str) -> None:
    """Refuse to act on a harness this demo did not create.

    Raises:
        AdminError: the harness exists but lacks the ownership tag.
    """
    info = get_info(client, harness_id)
    if info is not None and not is_owned(client, info.arn):
        raise AdminError(
            f"harness {name} exists but is not tagged {TAGS}. It was not created by this demo, "
            "so nothing was changed. Pick another harness_name or remove it yourself."
        )


def get_info(client: BedrockAgentCoreControlClient, harness_id: str) -> HarnessInfo | None:
    try:
        return to_info(client.get_harness(harnessId=harness_id)["harness"])
    except ClientError as exc:
        if _error_code(exc) == "ResourceNotFoundException":
            return None
        raise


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
            print(
                f"  status {info.status}, waited {waited:.0f}s ... still cooking", file=sys.stderr
            )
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
    existing = find_harness_id(client, cfg.harness_name)
    if existing:
        require_owned(client, existing, cfg.harness_name)
        print(f"  harness {cfg.harness_name} already exists, reusing it", file=sys.stderr)
        return wait_ready(client, existing)
    resp = client.create_harness(
        harnessName=cfg.harness_name,
        clientToken=str(uuid.uuid4()),
        executionRoleArn=role_arn,
        model=bedrock_model(cfg.default_model_id),
        systemPrompt=[{"text": SYSTEM_PROMPT}],
        tools=[{"type": "agentcore_code_interpreter", "name": CODE_INTERPRETER_TOOL}],
        # Least privilege: the AWS-managed Code Interpreter only, no shell or file tools.
        allowedTools=[f"@{CODE_INTERPRETER_TOOL}"],
        memory={"disabled": {}},
        environment={
            "agentCoreRuntimeEnvironment": {
                "lifecycleConfiguration": {"idleRuntimeSessionTimeout": IDLE_TIMEOUT_SECONDS}
            }
        },
        maxIterations=6,
        timeoutSeconds=300,
        tags=TAGS,
    )
    return wait_ready(client, resp["harness"]["harnessId"])


def delete(client: BedrockAgentCoreControlClient, name: str) -> str | None:
    harness_id = find_harness_id(client, name)
    if harness_id is None:
        return None
    require_owned(client, harness_id, name)
    client.delete_harness(harnessId=harness_id, clientToken=str(uuid.uuid4()))
    wait_deleted(client, harness_id)
    return harness_id


def runtime_id(info: HarnessInfo) -> str:
    """The Runtime id (last ARN segment) behind the harness: the prefix of its log groups."""
    return info.runtime_arn.rsplit("/", 1)[-1] if info.runtime_arn else ""


def require_info(client: BedrockAgentCoreControlClient, name: str) -> HarnessInfo:
    harness_id = find_harness_id(client, name)
    info = get_info(client, harness_id) if harness_id else None
    if info is None:
        raise AdminError(f"no harness named {name}. Run ./setup.sh first.")
    return info


def run(argv: Sequence[str], cfg: DemoConfig) -> int:
    client = control_client(cfg)
    cmd, args = (argv[0], argv[1:]) if argv else ("show", [])
    match cmd:
        case "create" if len(args) == 1:
            info = create(client, cfg, args[0])
            print(f"READY {info.harness_id} model {info.model_id}")
        case "show":
            info = require_info(client, cfg.harness_name)
            print(f"{info.harness_id} {info.status} model {info.model_id}")
        case "agent-id":
            print(require_info(client, cfg.harness_name).agent_id)
        case "delete":
            removed = delete(client, cfg.harness_name)
            print(f"deleted {removed}" if removed else f"no harness named {cfg.harness_name}")
        case "runtime-id":
            # Empty output means there is no owned harness, so teardown has no log group to claim.
            harness_id = find_harness_id(client, cfg.harness_name)
            if harness_id is not None:
                require_owned(client, harness_id, cfg.harness_name)
                owned = get_info(client, harness_id)
                print(runtime_id(owned) if owned else "")
        case "list":
            token: str | None = None
            while True:
                page = client.list_harnesses(nextToken=token) if token else client.list_harnesses()
                for s in page["harnesses"]:
                    print(f"{s['harnessName']} {s['harnessId']} {s['status']}")
                token = page.get("nextToken")
                if not token:
                    break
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
