# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Stubbed AWS Assurance client: Stubber checks every request against the botocore model."""

from collections.abc import Iterator
from datetime import UTC, datetime
from pathlib import Path

import boto3
import pytest
from botocore.stub import Stubber
from mypy_boto3_assurance import AssuranceClient
from pydantic import ValidationError

from r094.assurance import Assurance, DemoError, same_resource
from r094.cli import read_outputs
from r094.config import DemoConfig
from r094.findings import Priority
from r094.framework import CONTROLS, GROUP_ID, Control

OWNED = {"tags": [{"key": "r094-demo", "value": "assurance"}]}
ENV = f"arn:aws:assurance:us-west-2:{'1' * 12}:environment/env-1"
CFG = DemoConfig()
NOW = datetime(2026, 12, 8, tzinfo=UTC)


@pytest.fixture
def client() -> AssuranceClient:
    return boto3.client(
        "assurance",
        region_name="us-west-2",
        aws_access_key_id="test",
        aws_secret_access_key="test",  # pragma: allowlist secret
    )


@pytest.fixture
def stub(client: AssuranceClient) -> Iterator[Stubber]:
    with Stubber(client) as s:
        yield s
        s.assert_no_pending_responses()


def demo(client: AssuranceClient, lines: list[str]) -> Assurance:
    return Assurance(
        client=client, cfg=CFG, say=lines.append, sleep=lambda _s: None, poll_seconds=0
    )


def test_creates_single_account_environment_in_one_region(
    client: AssuranceClient, stub: Stubber
) -> None:
    stub.add_response("list_environments", {"environments": []}, {})
    stub.add_response(
        "create_environment",
        {"environmentArn": ENV},
        {
            "environmentName": "r094-env",
            "description": "R094 demo: sample resources with compliance gaps",
            "environmentScope": "SINGLE_ACCOUNT",
            "regions": ["us-west-2"],
            "tags": [{"key": "r094-demo", "value": "assurance"}],
        },
    )
    assert demo(client, []).ensure_environment() == ENV


def test_publishes_custom_framework_with_three_controls(
    client: AssuranceClient, stub: Stubber
) -> None:
    key = {
        "environmentArn": ENV,
        "framework": CFG.framework,
        "frameworkVersion": CFG.framework_version,
    }
    stub.add_response(
        "list_frameworks", {"frameworks": []}, {"environmentArn": ENV, "type": "CUSTOM"}
    )
    fw = {"type": "CUSTOM", "frameworkName": CFG.framework, "status": "PENDING"}
    stub.add_response("create_framework", {"framework": fw}, None)
    stub.add_response(
        "create_control_group",
        {},
        {**key, "controlId": GROUP_ID, "title": "R094 sample guardrails", "displayOrder": 1},
    )
    for c in CONTROLS:
        stub.add_response(
            "create_control",
            {},
            {
                **key,
                "controlId": c.control_id,
                "parentControlId": GROUP_ID,
                "title": c.title,
                "description": c.description,
                "requirements": [{"id": f"{c.control_id}-R1", "description": c.requirement}],
                "controlIntents": [c.intent],
                "workflowType": "automated-scan",
                "displayOrder": c.order,
            },
        )
    stub.add_response("publish_framework", {"framework": {**fw, "status": "ACTIVE"}}, key)
    lines: list[str] = []
    demo(client, lines).ensure_framework(ENV)
    assert "3 automated-scan controls" in lines[-1]


def test_rerun_skips_published_framework(client: AssuranceClient, stub: Stubber) -> None:
    stub.add_response(
        "list_frameworks",
        {
            "frameworks": [
                {
                    "type": "CUSTOM",
                    "framework": CFG.framework,
                    "frameworkVersion": CFG.framework_version,
                    "status": "ACTIVE",
                }
            ]
        },
        None,
    )
    lines: list[str] = []
    demo(client, lines).ensure_framework(ENV)
    assert "already published" in lines[0]


def test_project_is_scoped_to_the_stack_tag(client: AssuranceClient, stub: Stubber) -> None:
    stub.add_response(
        "create_project",
        {},
        {
            "environmentArn": ENV,
            "project": "r094-gaps",
            "resourceFilters": [
                "tag:aws:cloudformation:stack-name=r094-assurance-gaps"
                " region:us-west-2 -region:global"
            ],
        },
    )
    demo(client, []).ensure_project(ENV)


def test_discovery_waits_for_all_samples(client: AssuranceClient, stub: Stubber) -> None:
    sg = f"arn:aws:ec2:us-west-2:{'1' * 12}:security-group/sg-1"
    stub.add_response(
        "list_discovered_resources", {"resourceIdentifiers": [], "coverage": "PARTIAL"}
    )
    stub.add_response(
        "list_discovered_resources",
        {
            "resourceIdentifiers": [
                {"resourceIdentifier": "arn:aws:s3:::bkt", "resourceType": "s3:bucket"},
                {"resourceIdentifier": sg, "resourceType": "ec2:security-group"},
            ],
            "coverage": "COMPLETE",
        },
    )
    ids = demo(client, []).wait_discovery(ENV, ["bkt", "sg-1"])
    assert len(ids) == 2


def test_discovery_timeout_is_a_demo_error(client: AssuranceClient, stub: Stubber) -> None:
    stub.add_response("list_discovered_resources", {"resourceIdentifiers": []})
    a = Assurance(client=client, cfg=CFG, say=lambda _s: None, clock=iter([0.0, 1e9]).__next__)
    with pytest.raises(DemoError, match="up to an hour"):
        a.wait_discovery(ENV, ["bkt"])


def row(status: str) -> dict[str, object]:
    return {
        "assessmentId": "as-1",
        "framework": CFG.framework,
        "frameworkVersion": "1.0",
        "controlId": "NET-1",
        "project": "r094-gaps",
        "status": status,
        "createdAt": NOW,
    }


def test_assessment_starts_and_polls_to_done(client: AssuranceClient, stub: Stubber) -> None:
    stub.add_response("list_assessments", {"assessments": []})
    stub.add_response(
        "start_assessment",
        {"assessmentId": "as-1"},
        {
            "environmentArn": ENV,
            "framework": CFG.framework,
            "frameworkVersion": "1.0",
            "project": "r094-gaps",
        },
    )
    stub.add_response("list_assessments", {"assessments": [row("IN_PROGRESS")]})
    stub.add_response("list_assessments", {"assessments": [row("NEEDS_ATTENTION")]})
    assert demo(client, []).run_assessment(ENV) == "as-1"


def test_assessment_joins_a_running_one(client: AssuranceClient, stub: Stubber) -> None:
    stub.add_response("list_assessments", {"assessments": [row("IN_PROGRESS")]})
    stub.add_response("list_assessments", {"assessments": [row("FINISHED")]})
    lines: list[str] = []
    assert demo(client, lines).run_assessment(ENV) == "as-1"
    assert lines[0].startswith("joining")


def test_snapshot_reads_tasks_and_requirements(client: AssuranceClient, stub: Stubber) -> None:
    base = {
        "environment": "env-1",
        "project": "r094-gaps",
        "framework": CFG.framework,
        "frameworkVersion": "1.0",
        "controlId": "NET-1",
        "taskId": "t-1",
        "title": "Restrict sg-1",
        "status": "OPEN",
    }
    stub.add_response("list_tasks", {"tasks": [base]})
    stub.add_response(
        "get_task",
        {"task": {**base, "priority": "HIGH", "description": "Remove the -1 rule from sg-1"}},
    )
    for c in CONTROLS:
        stub.add_response(
            "get_control_status",
            {
                "controlId": c.control_id,
                "status": "NEEDS_ATTENTION",
                "applicableRequirementCount": 1,
                "excludedRequirementCount": 0,
                "requirementStatuses": [
                    {
                        "requirementId": c.requirement_id,
                        "description": c.requirement,
                        "status": "not_met",
                        "rationale": "why",
                    }
                ],
            },
        )
    snap = demo(client, []).snapshot(ENV, "as-1", "before")
    assert snap.findings[0].priority is Priority.HIGH
    assert len(snap.requirements) == 3


def test_teardown_deletes_in_order(client: AssuranceClient, stub: Stubber) -> None:
    stub.add_response(
        "list_environments",
        {
            "environments": [
                {
                    "environmentId": "env-1",
                    "environmentName": "r094-env",
                    "environmentArn": ENV,
                    "status": "CREATED",
                }
            ]
        },
    )
    stub.add_response("list_tags_for_resource", OWNED, {"resourceArn": ENV})
    key = {"environmentArn": ENV, "framework": CFG.framework, "frameworkVersion": "1.0"}
    stub.add_response(
        "disable_framework",
        {"environment": "env-1", "framework": CFG.framework, "project": "r094-gaps"},
        {**key, "project": "r094-gaps"},
    )
    stub.add_client_error("delete_framework", "ConflictException")
    stub.add_response("delete_framework", {}, key)
    stub.add_response("delete_project", {}, {"environmentArn": ENV, "project": "r094-gaps"})
    stub.add_client_error("delete_environment", "ResourceNotFoundException")
    lines: list[str] = []
    demo(client, lines).teardown()
    assert lines[-1].startswith("environment r094-env deleted")


ENV_LISTING = {
    "environments": [
        {
            "environmentId": "env-1",
            "environmentName": "r094-env",
            "environmentArn": ENV,
            "status": "CREATED",
        }
    ]
}


def test_teardown_refuses_an_environment_without_the_demo_tag(
    client: AssuranceClient, stub: Stubber
) -> None:
    stub.add_response("list_environments", ENV_LISTING)
    stub.add_response("list_tags_for_resource", {"tags": []}, {"resourceArn": ENV})
    with pytest.raises(DemoError, match="did not create it"):
        demo(client, []).teardown()  # no delete call is stubbed: any delete would fail the test


def test_setup_refuses_to_adopt_an_environment_without_the_demo_tag(
    client: AssuranceClient, stub: Stubber
) -> None:
    stub.add_response("list_environments", ENV_LISTING)
    stub.add_response(
        "list_tags_for_resource",
        {"tags": [{"key": "team", "value": "other"}]},
        {"resourceArn": ENV},
    )
    with pytest.raises(DemoError, match="did not create it"):
        demo(client, []).ensure_environment()


def test_setup_reuses_an_environment_the_demo_created(
    client: AssuranceClient, stub: Stubber
) -> None:
    stub.add_response("list_environments", ENV_LISTING)
    stub.add_response("list_tags_for_resource", OWNED, {"resourceArn": ENV})
    assert demo(client, []).ensure_environment() == ENV


def test_start_without_id_finds_the_run_it_started(client: AssuranceClient, stub: Stubber) -> None:
    stub.add_response("list_assessments", {"assessments": []})
    stub.add_response(
        "start_assessment",
        {},
        {
            "environmentArn": ENV,
            "framework": CFG.framework,
            "frameworkVersion": "1.0",
            "project": "r094-gaps",
        },
    )
    stub.add_response("list_assessments", {"assessments": []})
    stub.add_response("list_assessments", {"assessments": [row("IN_PROGRESS")]})
    stub.add_response("list_assessments", {"assessments": [row("FINISHED")]})
    assert demo(client, []).run_assessment(ENV) == "as-1"


def control_key(c: Control) -> dict[str, str]:
    return {
        "environmentArn": ENV,
        "framework": CFG.framework,
        "frameworkVersion": CFG.framework_version,
        "controlId": c.control_id,
    }


def stub_rerun_until_controls(stub: Stubber) -> None:
    stub.add_response("list_frameworks", {"frameworks": []}, None)
    stub.add_response("create_framework", {"framework": {"type": "CUSTOM"}}, None)
    stub.add_client_error("create_control_group", "ConflictException")


def existing(c: Control, title: str | None = None) -> dict[str, object]:
    return {
        "control": {
            "type": "CUSTOM",
            "controlId": c.control_id,
            "title": c.title if title is None else title,
            "description": c.description,
            "requirements": [{"id": c.requirement_id, "description": c.requirement}],
            "controlIntents": [c.intent],
        }
    }


def test_rerun_accepts_existing_controls_that_match(client: AssuranceClient, stub: Stubber) -> None:
    stub_rerun_until_controls(stub)
    for c in CONTROLS:
        stub.add_client_error("create_control", "ConflictException")
        stub.add_response("get_control", existing(c), control_key(c))
    stub.add_response("publish_framework", {"framework": {"type": "CUSTOM"}}, None)
    demo(client, []).ensure_framework(ENV)


def test_rerun_refuses_a_stale_control_definition(client: AssuranceClient, stub: Stubber) -> None:
    stub_rerun_until_controls(stub)
    first = CONTROLS[0]
    stub.add_client_error("create_control", "ConflictException")
    stub.add_response("get_control", existing(first, title="old text"), control_key(first))
    with pytest.raises(DemoError, match="different text"):
        demo(client, []).ensure_framework(ENV)  # no publish is stubbed: publishing would fail


def test_discovery_keeps_the_worst_coverage_across_pages(
    client: AssuranceClient, stub: Stubber
) -> None:
    stub.add_response(
        "list_discovered_resources",
        {"resourceIdentifiers": [], "coverage": "PARTIAL", "nextToken": "n"},
    )
    stub.add_response(
        "list_discovered_resources", {"resourceIdentifiers": [], "coverage": "COMPLETE"}
    )
    assert demo(client, []).discovered(ENV) == ((), "PARTIAL")


@pytest.mark.parametrize(
    ("expected", "identifier", "match"),
    [
        ("bkt", "arn:aws:s3:::bkt", True),
        ("sg-1", f"arn:aws:ec2:us-west-2:{'1' * 12}:security-group/sg-1", True),
        ("sg-1", f"arn:aws:ec2:us-west-2:{'1' * 12}:security-group/sg-12", False),
        ("bkt", "arn:aws:s3:::other-bkt", False),
        ("arn:aws:sns:us-west-2:x:t", "arn:aws:sns:us-west-2:x:t", True),
    ],
)
def test_same_resource_matches_whole_names_only(
    expected: str, identifier: str, match: bool
) -> None:
    assert same_resource(expected, identifier) is match


@pytest.mark.parametrize("field", ["stack_name", "environment_name"])
@pytest.mark.parametrize("value", ["has space", "x region:us-east-1", "-lead", "1abc", "a" * 65])
def test_config_rejects_names_that_could_widen_the_filter(field: str, value: str) -> None:
    with pytest.raises(ValidationError):
        DemoConfig.model_validate({field: value})


def test_missing_stack_outputs_are_a_demo_error(tmp_path: Path) -> None:
    outputs = tmp_path / "outputs.json"
    with pytest.raises(DemoError, match="not found"):
        read_outputs(outputs, CFG.stack_name)
    outputs.write_text('{"other-stack": {}}', encoding="utf-8")
    with pytest.raises(DemoError, match="no complete outputs"):
        read_outputs(outputs, CFG.stack_name)
