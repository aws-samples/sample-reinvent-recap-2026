# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Agent space setup against a stubbed client: the order of the opt-in layers matters."""

from __future__ import annotations

from collections.abc import Iterator
from datetime import UTC, datetime
from typing import TYPE_CHECKING, Final

import boto3
import pytest
from botocore import UNSIGNED
from botocore.config import Config
from botocore.stub import ANY, Stubber

from r080 import space

if TYPE_CHECKING:
    from mypy_boto3_devops_agent import DevOpsAgentServiceClient

ACCOUNT: Final = "123456789012"  # the documentation placeholder, not a real account
ROLES: Final = space.Roles(
    agentspace=f"arn:aws:iam::{ACCOUNT}:role/r080-agentspace-role",
    webapp=f"arn:aws:iam::{ACCOUNT}:role/r080-webapp-role",
    elevated=f"arn:aws:iam::{ACCOUNT}:role/r080-elevated-role",
)
NOW: Final = datetime(2026, 12, 8, tzinfo=UTC)
SPACE_ID: Final = "as-0123456789abcdef"
URL: Final = "https://example.aidevops.us-west-2.on.aws"
OURS: Final = {"demo": "r080"}


@pytest.fixture
def stubbed() -> Iterator[tuple[DevOpsAgentServiceClient, Stubber]]:
    client: DevOpsAgentServiceClient = boto3.client(
        "devops-agent",
        region_name="us-west-2",
        config=Config(signature_version=UNSIGNED),
    )
    with Stubber(client) as stub:
        yield client, stub
        stub.assert_no_pending_responses()


def _space(prefs: dict[str, bool]) -> dict[str, object]:
    return {
        "name": "r080-space",
        "agentSpaceId": SPACE_ID,
        "createdAt": NOW,
        "updatedAt": NOW,
        "preferences": prefs,
    }


def _assoc(status: str) -> dict[str, object]:
    return {
        "agentSpaceId": SPACE_ID,
        "associationId": "assoc-1",
        "serviceId": "aws",
        "createdAt": NOW,
        "updatedAt": NOW,
        "configuration": {
            "aws": {
                "assumableRoleArn": ROLES.agentspace,
                "accountId": ACCOUNT,
                "accountType": "monitor",
                "agentElevatedRoleArn": ROLES.elevated,
                "agentElevatedRoleArnStatus": status,
            }
        },
    }


def test_up_enables_directed_actions_before_registering_the_elevated_role(
    stubbed: tuple[DevOpsAgentServiceClient, Stubber],
) -> None:
    client, stub = stubbed
    stub.add_response("list_agent_spaces", {"agentSpaces": []})
    stub.add_response(
        "create_agent_space",
        {"agentSpace": _space({"elevatedActionsEnabled": True})},
        {
            "name": "r080-space",
            "description": ANY,
            "preferences": {"elevatedActionsEnabled": True},
            "tags": {"demo": "r080"},
        },
    )
    stub.add_response("list_associations", {"associations": []}, {"agentSpaceId": SPACE_ID})
    stub.add_response(
        "associate_service",
        {"association": _assoc("valid")},
        {
            "agentSpaceId": SPACE_ID,
            "serviceId": "aws",
            "configuration": {
                "aws": {
                    "assumableRoleArn": ROLES.agentspace,
                    "accountId": ACCOUNT,
                    "accountType": "monitor",
                    "agentElevatedRoleArn": ROLES.elevated,
                }
            },
        },
    )
    stub.add_client_error("get_operator_app", "ResourceNotFoundException", http_status_code=404)
    stub.add_response(
        "enable_operator_app",
        {"agentSpaceId": SPACE_ID, "operatorAppUrl": URL},
        {"agentSpaceId": SPACE_ID, "authFlow": "iam", "operatorAppRoleArn": ROLES.webapp},
    )
    stub.add_response("get_agent_space", {"agentSpace": _space({"elevatedActionsEnabled": True})})
    stub.add_response("list_associations", {"associations": [_assoc("valid")]})
    stub.add_response("get_operator_app", {"operatorAppUrl": URL})

    state = space.up(client, "r080-space", ACCOUNT, ROLES)

    assert state == space.SpaceState(SPACE_ID, True, "valid", URL)
    assert space.check_ready(state) == ()


def test_up_reuses_an_existing_space_and_turns_directed_actions_back_on(
    stubbed: tuple[DevOpsAgentServiceClient, Stubber],
) -> None:
    client, stub = stubbed
    stub.add_response(
        "list_agent_spaces",
        {
            "agentSpaces": [
                {"name": "other", "agentSpaceId": "as-x", "createdAt": NOW, "updatedAt": NOW}
            ],
            "nextToken": "t",
        },
    )
    stub.add_response("list_agent_spaces", {"agentSpaces": [_space({})]}, {"nextToken": "t"})
    stub.add_response("get_agent_space", {"agentSpace": _space({}), "tags": OURS})
    stub.add_response(
        "update_agent_space",
        {"agentSpace": _space({"elevatedActionsEnabled": True})},
        {"agentSpaceId": SPACE_ID, "preferences": {"elevatedActionsEnabled": True}},
    )
    stub.add_response("list_associations", {"associations": [_assoc("valid")]})
    stub.add_response("get_operator_app", {"operatorAppUrl": URL})
    stub.add_response("get_agent_space", {"agentSpace": _space({"elevatedActionsEnabled": True})})
    stub.add_response("list_associations", {"associations": [_assoc("valid")]})
    stub.add_response("get_operator_app", {"operatorAppUrl": URL})

    assert space.up(client, "r080-space", ACCOUNT, ROLES).agent_space_id == SPACE_ID


def test_check_ready_names_every_missing_layer() -> None:
    state = space.SpaceState(SPACE_ID, False, "invalid", "")
    problems = space.check_ready(state)
    assert len(problems) == 3
    assert "elevatedActionsEnabled" in problems[0]
    assert "'invalid'" in problems[1]


def test_elevated_status_without_association() -> None:
    assert space.elevated_status(None) == "no-association"


def test_down_is_a_no_op_when_the_space_is_gone(
    stubbed: tuple[DevOpsAgentServiceClient, Stubber],
) -> None:
    client, stub = stubbed
    stub.add_response("list_agent_spaces", {"agentSpaces": []})
    assert space.down(client, "r080-space") == space.DownResult((), ())


def test_down_deletes_by_id_when_the_demo_tag_is_present(
    stubbed: tuple[DevOpsAgentServiceClient, Stubber],
) -> None:
    client, stub = stubbed
    stub.add_response("list_agent_spaces", {"agentSpaces": [_space({})]})
    stub.add_response("get_agent_space", {"agentSpace": _space({}), "tags": OURS})
    stub.add_response("delete_agent_space", {}, {"agentSpaceId": SPACE_ID})
    assert space.down(client, "r080-space") == space.DownResult((SPACE_ID,), ())


@pytest.mark.parametrize("tags", [{}, {"demo": "someone-else"}, {"team": "r080"}])
def test_down_refuses_a_space_without_the_demo_tag(
    stubbed: tuple[DevOpsAgentServiceClient, Stubber], tags: dict[str, str]
) -> None:
    client, stub = stubbed
    stub.add_response("list_agent_spaces", {"agentSpaces": [_space({})]})
    stub.add_response("get_agent_space", {"agentSpace": _space({}), "tags": tags})
    # No delete_agent_space response is queued: a delete call would fail the stub.
    assert space.down(client, "r080-space") == space.DownResult((), (SPACE_ID,))


def test_down_deletes_only_the_owned_space_when_two_share_a_name(
    stubbed: tuple[DevOpsAgentServiceClient, Stubber],
) -> None:
    client, stub = stubbed
    mine = {**_space({}), "agentSpaceId": "as-mine"}
    stub.add_response("list_agent_spaces", {"agentSpaces": [_space({}), mine]})
    stub.add_response("get_agent_space", {"agentSpace": _space({}), "tags": {}})
    stub.add_response("get_agent_space", {"agentSpace": mine, "tags": OURS})
    stub.add_response("delete_agent_space", {}, {"agentSpaceId": "as-mine"})
    assert space.down(client, "r080-space") == space.DownResult(("as-mine",), (SPACE_ID,))


def test_up_refuses_to_change_a_space_it_did_not_create(
    stubbed: tuple[DevOpsAgentServiceClient, Stubber],
) -> None:
    client, stub = stubbed
    stub.add_response("list_agent_spaces", {"agentSpaces": [_space({})]})
    stub.add_response("get_agent_space", {"agentSpace": _space({}), "tags": {}})
    # No update_agent_space or create_agent_space response is queued.
    with pytest.raises(space.SetupError, match="did not create it"):
        space.up(client, "r080-space", ACCOUNT, ROLES)


def test_is_owned_needs_the_exact_demo_tag() -> None:
    assert space.is_owned({"demo": "r080"})
    assert not space.is_owned({})
    assert not space.is_owned({"demo": "r080x"})
