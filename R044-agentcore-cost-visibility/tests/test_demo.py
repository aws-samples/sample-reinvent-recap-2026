# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from __future__ import annotations

from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from datetime import UTC, datetime
from pathlib import Path
from typing import TYPE_CHECKING, cast

import aws_cdk as cdk
import pytest
from aws_cdk.assertions import Template
from botocore.exceptions import ClientError
from cost_alarm import COST_NAMESPACE, COST_TOTAL_METRIC, CostAlarmStack

import harness_admin
from cost_report import (
    SESSION_ID_PATTERN,
    PricedSpan,
    aggregate,
    build_query,
    parse_rows,
    run_query,
)
from demo_config import ConfigError, load_config
from generate_sessions import (
    MIN_SESSION_ID_LENGTH,
    SESSION_PLANS,
    build_plans,
    new_session_id,
    parse_stream,
)

if TYPE_CHECKING:
    from mypy_boto3_bedrock_agentcore.type_defs import InvokeHarnessStreamOutputTypeDef
    from mypy_boto3_bedrock_agentcore_control import BedrockAgentCoreControlClient
    from mypy_boto3_logs import CloudWatchLogsClient

TOOL_TURN: list[InvokeHarnessStreamOutputTypeDef] = [
    {
        "contentBlockStart": {
            "contentBlockIndex": 0,
            "start": {"toolUse": {"name": "code_interpreter", "toolUseId": "t1"}},
        }
    },
    {
        "metadata": {
            "usage": {"inputTokens": 900, "outputTokens": 120, "totalTokens": 1020},
            "metrics": {"latencyMs": 1},
        }
    },
    {"contentBlockDelta": {"contentBlockIndex": 1, "delta": {"text": "Win rate "}}},
    {"contentBlockDelta": {"contentBlockIndex": 1, "delta": {"text": "0.417"}}},
    {"messageStop": {"stopReason": "end_turn"}},
    {
        "metadata": {
            "usage": {"inputTokens": 1100, "outputTokens": 40, "totalTokens": 1140},
            "metrics": {"latencyMs": 2},
        }
    },
]


# --- config


def test_defaults_and_env_beat_file(tmp_path: Path) -> None:
    f = tmp_path / "config.yaml"
    f.write_text("region: us-east-1\nalarm_threshold_usd: 0.5\n", encoding="utf-8")
    cfg = load_config({"AWS_REGION": "us-east-2"}, f)
    assert cfg.region == "us-east-2"
    assert cfg.alarm_threshold_usd == 0.5
    assert cfg.harness_name == "r044_cost_harness"


@pytest.mark.parametrize(
    ("key", "value"),
    [
        ("region", "eu-west-1"),  # not a preview Region
        ("harness_name", "other_name"),  # must carry the r044 prefix
        ("session_count", "4"),
        ("alarm_threshold_usd", "0"),
        ("default_model_id", "global.anthropic.*"),  # a wildcard would widen InvokeModel
        ("ergo_model_id", 'us.amazon.ergo-1.0","*'),  # a quote would break the policy JSON
    ],
)
def test_config_rejects(tmp_path: Path, key: str, value: str) -> None:
    f = tmp_path / "config.yaml"
    f.write_text(f"{key}: {value}\n", encoding="utf-8")
    with pytest.raises(ConfigError):
        load_config({}, f)


# --- sessions


def test_parse_stream_sums_usage_over_model_calls_and_names_tools() -> None:
    seen: list[str] = []
    s = parse_stream(TOOL_TURN, seen.append)
    assert (s.text, s.stop_reason, s.input_tokens, s.output_tokens) == (
        "Win rate 0.417",
        "end_turn",
        2000,
        160,
    )
    assert s.tool_calls == ("code_interpreter",)
    assert s.error is None
    assert seen == ["Win rate ", "0.417"]


def test_parse_stream_reports_runtime_error() -> None:
    events: list[InvokeHarnessStreamOutputTypeDef] = [
        {"runtimeClientError": {"message": "model identifier is invalid"}}
    ]
    assert parse_stream(events, lambda _t: None).error == (
        "runtimeClientError: model identifier is invalid"
    )


def test_build_plans_sizes_and_ergo() -> None:
    assert [p.label for p in build_plans(3, None)] == ["small", "research", "tool"]
    assert len(build_plans(1, None)) == 1
    with_ergo = build_plans(3, "us.amazon.ergo-1.0")
    assert with_ergo[-1].model_id == "us.amazon.ergo-1.0"
    assert with_ergo[-1].prompts == SESSION_PLANS[1].prompts[:1]


@pytest.mark.parametrize("label", ["small", "research", "tool", "research-ergo"])
def test_session_ids_are_long_enough_and_accepted_by_the_report(label: str) -> None:
    sid = new_session_id(label)
    assert len(sid) >= MIN_SESSION_ID_LENGTH
    assert SESSION_ID_PATTERN.fullmatch(sid)


# --- cost report

FAKE_ACCOUNT = "0" * 12  # built, not written: no 12-digit literal in the repo
SID_A = "r044-small-" + "a" * 32
SID_B = "r044-tool-" + "b" * 32


def _cells(sid: str, name: str, cost: str, rtype: str = "") -> list[dict[str, str]]:
    cells = [
        {"field": "sid", "value": sid},
        {"field": "name", "value": name},
        {"field": "cost", "value": cost},
    ]
    if rtype:
        cells.append({"field": "rtype", "value": rtype})
    return cells


def _row(sid: str, name: str, cost: str, rtype: str = "") -> dict[str, str]:
    return {c["field"]: c["value"] for c in _cells(sid, name, cost, rtype)}


def test_build_query_refuses_unexpected_ids() -> None:
    assert f'"{SID_A}"' in build_query([SID_A])
    with pytest.raises(ValueError, match="refusing"):
        build_query(['x"] | delete'])


def test_parse_rows_skips_unpriced_rows() -> None:
    spans = parse_rows([_row(SID_A, "chat", "0.0001"), _row(SID_A, "chat", "")])
    assert spans == (PricedSpan(SID_A, "chat", "model / agent", 0.0001),)


def test_aggregate_sums_ranks_and_keeps_a_dash_for_missing() -> None:
    spans = parse_rows(
        [
            _row(SID_B, "chat", "0.002"),
            _row(
                SID_B, "InvokeCodeInterpreter", "0.0005", "AWS::BedrockAgentCore::CodeInterpreter"
            ),
            _row(SID_B, "chat", "0.004"),
        ]
    )
    small, tool = aggregate([SID_A, SID_B], spans)
    assert small.total_usd is None  # absent is not zero
    assert tool.total_usd == pytest.approx(0.0065)
    assert tool.top_span == PricedSpan(SID_B, "chat", "model / agent", 0.004)
    assert tool.by_resource[0][0] == "model / agent"


@dataclass
class FakeLogs:
    statuses: list[str]
    rows: list[list[dict[str, str]]]
    started: list[Mapping[str, object]] = field(default_factory=list)

    def start_query(self, **kw: object) -> dict[str, str]:
        self.started.append(kw)
        return {"queryId": "q1"}

    def get_query_results(self, queryId: str) -> dict[str, object]:
        return {"status": self.statuses.pop(0), "results": self.rows}


def test_run_query_polls_until_complete() -> None:
    fake = FakeLogs(["Running", "Complete"], [_cells(SID_A, "chat", "0.01")])
    spans = run_query(
        cast("CloudWatchLogsClient", fake), "q", datetime(2026, 12, 8, tzinfo=UTC), lambda _s: None
    )
    assert spans[0].cost_usd == 0.01
    assert fake.started[0]["logGroupName"] == "aws/spans"


def test_run_query_raises_on_failed_query() -> None:
    fake = FakeLogs(["Failed"], [])
    with pytest.raises(RuntimeError, match="Failed"):
        run_query(cast("CloudWatchLogsClient", fake), "q", datetime.now(UTC), lambda _s: None)


# --- harness admin


@dataclass
class FakeControl:
    statuses: list[str]
    calls: int = 0

    def get_harness(self, harnessId: str) -> dict[str, object]:
        self.calls += 1
        status = self.statuses.pop(0) if self.statuses else "GONE"
        if status == "GONE":
            raise ClientError(
                {"Error": {"Code": "ResourceNotFoundException", "Message": "x"}}, "GetHarness"
            )
        return {
            "harness": {
                "harnessId": harnessId,
                "arn": f"arn:aws:bedrock-agentcore:us-west-2:{FAKE_ACCOUNT}:harness/{harnessId}",
                "status": status,
                "environment": {
                    "agentCoreRuntimeEnvironment": {"agentRuntimeArn": "arn:rt/harness_r044-x"}
                },
            }
        }


def _ctl(statuses: Sequence[str]) -> BedrockAgentCoreControlClient:
    return cast("BedrockAgentCoreControlClient", FakeControl(list(statuses)))


def test_wait_ready_and_agent_id() -> None:
    info = harness_admin.wait_ready(_ctl(["CREATING", "READY"]), "h1", sleep=lambda _s: None)
    assert info.status == "READY"
    assert info.agent_id == "arn:rt/harness_r044-x/runtime-endpoint/DEFAULT:DEFAULT"


def test_wait_ready_raises_on_failed_state() -> None:
    with pytest.raises(harness_admin.AdminError, match="CREATE_FAILED"):
        harness_admin.wait_ready(_ctl(["CREATE_FAILED"]), "h1", sleep=lambda _s: None)


def test_wait_deleted_returns_when_not_found() -> None:
    harness_admin.wait_deleted(_ctl(["DELETING"]), "h1", sleep=lambda _s: None)


# --- CDK


def test_stack_alarms_on_the_documented_metric_and_grants_no_wildcard_principal() -> None:
    app = cdk.App()
    stack = CostAlarmStack(
        app,
        "r044-test",
        alarm_name="r044-estimated-agent-cost",
        threshold_usd=0.01,
        env=cdk.Environment(account=FAKE_ACCOUNT, region="us-west-2"),
    )
    t = Template.from_stack(stack)
    t.has_resource_properties(
        "AWS::CloudWatch::Alarm",
        {
            "Namespace": COST_NAMESPACE,
            "MetricName": COST_TOTAL_METRIC,
            "Dimensions": [{"Name": "Currency", "Value": "USD"}],
            "Threshold": 0.01,
            "Statistic": "Sum",
            "Period": 300,
            "TreatMissingData": "missing",
        },
    )
    policies = t.find_resources("AWS::SNS::TopicPolicy")
    assert len(policies) == 1
    (policy,) = policies.values()
    statements = policy["Properties"]["PolicyDocument"]["Statement"]
    # "*" appears only in the TLS-only Deny; no Allow names everyone.
    assert all(s["Principal"] != {"AWS": "*"} for s in statements if s["Effect"] == "Allow")
    assert any(
        s["Effect"] == "Deny" and s["Condition"] == {"Bool": {"aws:SecureTransport": "false"}}
        for s in statements
    )
    # Exact match: a substring check also passes for "evil.example/cloudwatch.amazonaws.com".
    assert any(
        s["Effect"] == "Allow" and s["Principal"] == {"Service": "cloudwatch.amazonaws.com"}
        for s in statements
    )


# --- ownership: teardown touches only what this demo tagged


@dataclass
class FakeOwnedControl:
    """A control plane holding one harness with the given tags."""

    tags: dict[str, str]
    deleted: list[str] = field(default_factory=list)

    def list_harnesses(self, **_kw: str) -> dict[str, object]:
        return {
            "harnesses": [
                {"harnessName": "r044_cost_harness", "harnessId": "h1", "status": "READY"}
            ]
        }

    def get_harness(self, harnessId: str) -> dict[str, object]:
        status = "GONE" if harnessId in self.deleted else "READY"
        if status == "GONE":
            raise ClientError(
                {"Error": {"Code": "ResourceNotFoundException", "Message": "x"}}, "GetHarness"
            )
        return {
            "harness": {
                "harnessId": harnessId,
                "arn": f"arn:aws:bedrock-agentcore:us-west-2:{FAKE_ACCOUNT}:harness/{harnessId}",
                "status": status,
                "environment": {
                    "agentCoreRuntimeEnvironment": {
                        "agentRuntimeArn": f"arn:aws:bedrock-agentcore:us-west-2:{FAKE_ACCOUNT}"
                        ":runtime/harness_r044_cost_harness-AbC123"
                    }
                },
            }
        }

    def list_tags_for_resource(self, resourceArn: str) -> dict[str, dict[str, str]]:
        return {"tags": self.tags}

    def delete_harness(self, harnessId: str, clientToken: str) -> None:
        self.deleted.append(harnessId)


def test_delete_refuses_a_harness_without_the_ownership_tag() -> None:
    fake = FakeOwnedControl(tags={"project": "someone-elses-project"})
    with pytest.raises(harness_admin.AdminError, match="not created by this demo"):
        harness_admin.delete(cast("BedrockAgentCoreControlClient", fake), "r044_cost_harness")
    assert fake.deleted == []


def test_delete_removes_a_harness_that_carries_the_ownership_tag() -> None:
    fake = FakeOwnedControl(tags=dict(harness_admin.TAGS))
    removed = harness_admin.delete(cast("BedrockAgentCoreControlClient", fake), "r044_cost_harness")
    assert removed == "h1"
    assert fake.deleted == ["h1"]


def test_runtime_id_is_the_last_arn_segment() -> None:
    client = cast("BedrockAgentCoreControlClient", FakeOwnedControl(tags=dict(harness_admin.TAGS)))
    info = harness_admin.get_info(client, "h1")
    assert info is not None
    assert harness_admin.runtime_id(info) == "harness_r044_cost_harness-AbC123"
