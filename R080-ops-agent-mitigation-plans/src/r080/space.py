# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Create, inspect and delete the R080 agent space with the Ops Agent API (boto3 devops-agent).

The installed AWS CLI may predate the 'devops-agent' commands, so this uses boto3 pinned in
pyproject.toml. Credentials come from the standard chain (AWS_PROFILE, env vars, SSO).

    uv run python -m r080.space up     --name N --region R --agentspace-role ARN \
                                       --webapp-role ARN --elevated-role ARN
    uv run python -m r080.space status --name N --region R
    uv run python -m r080.space inspect --name N --region R    (read-only)
    uv run python -m r080.space down   --name N --region R

Ownership: every agent space this demo creates carries the tag demo=r080. `up` and `down` only
touch a space that has it. A space with the same name and no tag was made by someone else: it is
reported as "foreign" and left alone.
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

import boto3

if TYPE_CHECKING:
    from mypy_boto3_devops_agent import DevOpsAgentServiceClient
    from mypy_boto3_devops_agent.type_defs import AssociationTypeDef

ELEVATED_PREF: Final = "elevatedActionsEnabled"
OWNER_KEY: Final = "demo"
OWNER_VALUE: Final = "r080"


@dataclass(frozen=True, slots=True)
class Roles:
    agentspace: str
    webapp: str
    elevated: str


@dataclass(frozen=True, slots=True)
class SpaceState:
    agent_space_id: str
    elevated_actions_enabled: bool
    elevated_role_status: str
    operator_app_url: str


@dataclass(frozen=True, slots=True)
class NamedSpace:
    agent_space_id: str
    owned: bool


@dataclass(frozen=True, slots=True)
class DownResult:
    deleted: tuple[str, ...]
    refused: tuple[str, ...]


class SetupError(RuntimeError):
    """A layer of the directed-actions opt-in did not end up in the expected state."""


def is_owned(tags: Mapping[str, str]) -> bool:
    return tags.get(OWNER_KEY) == OWNER_VALUE


def find_spaces(client: DevOpsAgentServiceClient, name: str) -> tuple[NamedSpace, ...]:
    """Every agent space called `name`, each marked owned or foreign by its demo tag."""
    ids: list[str] = []
    cursor = ""
    while True:
        page = client.list_agent_spaces(nextToken=cursor) if cursor else client.list_agent_spaces()
        ids.extend(s["agentSpaceId"] for s in page["agentSpaces"] if s["name"] == name)
        cursor = page.get("nextToken", "")
        if not cursor:
            break
    return tuple(
        NamedSpace(i, is_owned(client.get_agent_space(agentSpaceId=i).get("tags", {}))) for i in ids
    )


def find_owned_id(client: DevOpsAgentServiceClient, name: str) -> str | None:
    return next((s.agent_space_id for s in find_spaces(client, name) if s.owned), None)


def monitor_association(
    client: DevOpsAgentServiceClient, space_id: str
) -> AssociationTypeDef | None:
    for assoc in client.list_associations(agentSpaceId=space_id)["associations"]:
        if assoc["serviceId"] == "aws" and "aws" in assoc["configuration"]:
            return assoc
    return None


def elevated_status(assoc: AssociationTypeDef | None) -> str:
    if assoc is None:
        return "no-association"
    return assoc["configuration"].get("aws", {}).get("agentElevatedRoleArnStatus", "not-registered")


def operator_url(client: DevOpsAgentServiceClient, space_id: str) -> str:
    """Empty when the web app is not enabled (not-found error or no URL in the response)."""
    try:
        return client.get_operator_app(agentSpaceId=space_id).get("operatorAppUrl", "")
    except client.exceptions.ResourceNotFoundException:
        return ""


def read_state(client: DevOpsAgentServiceClient, space_id: str) -> SpaceState:
    space = client.get_agent_space(agentSpaceId=space_id)["agentSpace"]
    return SpaceState(
        agent_space_id=space_id,
        elevated_actions_enabled=space.get("preferences", {}).get(ELEVATED_PREF, False),
        elevated_role_status=elevated_status(monitor_association(client, space_id)),
        operator_app_url=operator_url(client, space_id),
    )


def check_ready(state: SpaceState) -> tuple[str, ...]:
    """Every layer the docs require before a mitigation plan stage can run. Empty means ready."""
    problems: list[str] = []
    if not state.elevated_actions_enabled:
        problems.append(f"preference {ELEVATED_PREF} is not true on the agent space")
    if state.elevated_role_status != "valid":
        problems.append(f"elevated role status is {state.elevated_role_status!r}, want 'valid'")
    if not state.operator_app_url:
        problems.append("operator web app is not enabled")
    return tuple(problems)


def up(client: DevOpsAgentServiceClient, name: str, account_id: str, roles: Roles) -> SpaceState:
    """Idempotent: reuses this demo's agent space, then fills in any missing layer.

    An existing monitor association is kept as it is, even one without the elevated role
    (for example made in the console); check_ready then reports it and you fix it by hand.

    Raises SetupError when the name belongs to a space this demo did not create.
    """
    spaces = find_spaces(client, name)
    space_id = next((s.agent_space_id for s in spaces if s.owned), None)
    if space_id is None and spaces:
        raise SetupError(
            f"agent space {name!r} exists but has no {OWNER_KEY}={OWNER_VALUE} tag, so this demo "
            "did not create it and will not change it. Set another agent_space_name."
        )
    if space_id is None:
        # Layer 1: directed actions must be on before an elevated role can be registered.
        space_id = client.create_agent_space(
            name=name,
            description="R080 demo: directed mitigation plans (delete after use)",
            preferences={ELEVATED_PREF: True},
            tags={OWNER_KEY: OWNER_VALUE},
        )["agentSpace"]["agentSpaceId"]
        print(f"created agent space {name} ({space_id}) with {ELEVATED_PREF}=true")
    else:
        # Supplying preferences replaces the whole map; this demo uses only one key.
        client.update_agent_space(agentSpaceId=space_id, preferences={ELEVATED_PREF: True})
        print(f"reusing agent space {name} ({space_id}); set {ELEVATED_PREF}=true")

    if monitor_association(client, space_id) is None:
        # Layer 2: the per-account elevated role, the ceiling for every directed action.
        client.associate_service(
            agentSpaceId=space_id,
            serviceId="aws",
            configuration={
                "aws": {
                    "assumableRoleArn": roles.agentspace,
                    "accountId": account_id,
                    "accountType": "monitor",
                    "agentElevatedRoleArn": roles.elevated,
                }
            },
        )
        print("associated this account (monitor) with the elevated role")

    if not operator_url(client, space_id):
        client.enable_operator_app(
            agentSpaceId=space_id, authFlow="iam", operatorAppRoleArn=roles.webapp
        )
        print("enabled the Ops Agent web app (IAM sign-in)")
    return read_state(client, space_id)


def down(client: DevOpsAgentServiceClient, name: str) -> DownResult:
    """Delete this demo's agent space(s) called `name`. A foreign space of that name is refused."""
    deleted: list[str] = []
    refused: list[str] = []
    for found in find_spaces(client, name):
        if found.owned:
            client.delete_agent_space(agentSpaceId=found.agent_space_id)
            print(f"deleted agent space {name} ({found.agent_space_id})")
            deleted.append(found.agent_space_id)
        else:
            refused.append(found.agent_space_id)
    return DownResult(tuple(deleted), tuple(refused))


def print_state(state: SpaceState) -> None:
    print(f"agent space id         {state.agent_space_id}")
    print(f"{ELEVATED_PREF:<22} {state.elevated_actions_enabled}")
    print(f"elevated role status   {state.elevated_role_status}")
    print(f"web app                {state.operator_app_url or '(not enabled)'}")


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(prog="r080.space")
    parser.add_argument("command", choices=("up", "status", "inspect", "down"))
    parser.add_argument("--name", required=True)
    parser.add_argument("--region", required=True)
    parser.add_argument("--agentspace-role", default="")
    parser.add_argument("--webapp-role", default="")
    parser.add_argument("--elevated-role", default="")
    args = parser.parse_args(argv)
    session = boto3.session.Session(region_name=args.region)
    client: DevOpsAgentServiceClient = session.client("devops-agent")

    if args.command == "inspect":
        for found in find_spaces(client, args.name):
            print(f"{'owned' if found.owned else 'foreign'} {found.agent_space_id}")
        return 0
    if args.command == "down":
        result = down(client, args.name)
        for refused_id in result.refused:
            print(
                f"NOT DELETED agent space {args.name} ({refused_id}): no {OWNER_KEY}={OWNER_VALUE} "
                "tag, so this demo did not create it",
                file=sys.stderr,
            )
        if not result.deleted and not result.refused:
            print(f"agent space {args.name}: not found")
        return 1 if result.refused else 0
    if args.command == "status":
        space_id = find_owned_id(client, args.name)
        if space_id is None:
            print(f"agent space {args.name}: not found")
            return 1
        state = read_state(client, space_id)
    else:
        roles = Roles(args.agentspace_role, args.webapp_role, args.elevated_role)
        if not all((roles.agentspace, roles.webapp, roles.elevated)):
            parser.error("up needs --agentspace-role, --webapp-role and --elevated-role")
        account_id = session.client("sts").get_caller_identity()["Account"]
        try:
            state = up(client, args.name, account_id, roles)
        except SetupError as exc:
            print(f"ERROR {exc}", file=sys.stderr)
            return 1
    print_state(state)
    problems = check_ready(state)
    for p in problems:
        print(f"NOT READY {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
