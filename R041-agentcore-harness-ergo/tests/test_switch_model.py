# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from __future__ import annotations

from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, cast

import pytest
from botocore.exceptions import ClientError

import harness_admin
from demo_config import ConfigError, load_config
from switch_model import (
    ERGO_MAX_TOKENS,
    MIN_SESSION_ID_LENGTH,
    StreamSummary,
    TurnResult,
    build_turns,
    invoke_turn,
    new_session_id,
    parse_stream,
    printable,
    recalled_secret,
    summarize,
)

if TYPE_CHECKING:
    from mypy_boto3_bedrock_agentcore import BedrockAgentCoreClient
    from mypy_boto3_bedrock_agentcore.type_defs import InvokeHarnessStreamOutputTypeDef
    from mypy_boto3_bedrock_agentcore_control import BedrockAgentCoreControlClient

EVENTS: list[InvokeHarnessStreamOutputTypeDef] = [
    {"messageStart": {"role": "assistant"}},
    {"contentBlockStart": {"contentBlockIndex": 0, "start": {}}},
    {"contentBlockDelta": {"contentBlockIndex": 0, "delta": {"text": "The word "}}},
    {"contentBlockDelta": {"contentBlockIndex": 0, "delta": {"text": "was Mango."}}},
    {"contentBlockStop": {"contentBlockIndex": 0}},
    {"messageStop": {"stopReason": "end_turn"}},
    {
        "metadata": {
            "usage": {"inputTokens": 120, "outputTokens": 8, "totalTokens": 128},
            "metrics": {"latencyMs": 900},
        }
    },
]


def _result(text: str, error: str | None = None, number: int = 3) -> TurnResult:
    return TurnResult(number, "m", StreamSummary(text, "end_turn", 1, 1, 1, error), 0.1)


def test_parse_stream_joins_text_and_reads_metadata() -> None:
    seen: list[str] = []
    summary = parse_stream(EVENTS, seen.append)
    assert summary == StreamSummary("The word was Mango.", "end_turn", 900, 120, 8, None)
    assert seen == ["The word ", "was Mango."]


def test_parse_stream_reports_runtime_error() -> None:
    events: list[InvokeHarnessStreamOutputTypeDef] = [
        {"runtimeClientError": {"message": "model identifier is invalid"}}
    ]
    summary = parse_stream(events, lambda _t: None)
    assert summary.error == "runtimeClientError: model identifier is invalid"
    assert summary.text == ""


def test_mango_assertion_is_case_insensitive_and_strict() -> None:
    assert recalled_secret(_result("It was mango."))
    assert not recalled_secret(_result("I do not remember."))


def test_summarize_exit_codes() -> None:
    good = [_result("hi", number=1), _result("def f(): ...", number=2), _result("MANGO")]
    assert summarize(good) == 0
    forgot = [*good[:2], _result("no idea")]
    assert summarize(forgot) == 1
    ergo_failed = [good[0], _result("", "ValidationException: x", 2), good[2]]
    assert summarize(ergo_failed) == 1


def test_turns_override_only_turn_two() -> None:
    turns = build_turns("us.amazon.ergo-1.0")
    assert [t.model_id for t in turns] == [None, "us.amazon.ergo-1.0", None]
    assert "MANGO" in turns[0].prompt


def test_session_id_meets_minimum_length() -> None:
    a, b = new_session_id(), new_session_id()
    assert len(a) >= MIN_SESSION_ID_LENGTH
    assert a != b


@dataclass
class StubClient:
    events: Sequence[InvokeHarnessStreamOutputTypeDef] = ()
    fail: ClientError | None = None
    calls: list[Mapping[str, object]] = field(default_factory=list)

    def invoke_harness(self, **kwargs: object) -> dict[str, object]:
        self.calls.append(kwargs)
        if self.fail:
            raise self.fail
        return {"stream": iter(self.events)}


def _data(stub: StubClient) -> BedrockAgentCoreClient:
    return cast("BedrockAgentCoreClient", stub)


def test_invoke_turn_sends_model_only_for_override() -> None:
    stub = StubClient(events=EVENTS)
    turns = build_turns("us.amazon.ergo-1.0")
    invoke_turn(_data(stub), "arn", "s" * 40, 1, turns[0], "default-model", lambda _t: None)
    result = invoke_turn(
        _data(stub), "arn", "s" * 40, 2, turns[1], "default-model", lambda _t: None
    )
    assert "model" not in stub.calls[0]
    assert stub.calls[1]["model"] == {
        "bedrockModelConfig": {"modelId": "us.amazon.ergo-1.0", "maxTokens": ERGO_MAX_TOKENS}
    }
    assert {c["runtimeSessionId"] for c in stub.calls} == {"s" * 40}
    assert result.ok


def test_invoke_turn_turns_client_error_into_failed_result() -> None:
    err = ClientError({"Error": {"Code": "ValidationException", "Message": "bad"}}, "InvokeHarness")
    stub = StubClient(fail=err)
    result = invoke_turn(_data(stub), "arn", "s" * 40, 2, build_turns("x")[1], "d", lambda _t: None)
    assert not result.ok
    assert result.summary.error is not None
    assert "ValidationException" in result.summary.error


def test_config_precedence(tmp_path: Path) -> None:
    cfg_file = tmp_path / "config.yaml"
    cfg_file.write_text("region: us-east-2\nharness_name: r041_from_file\n", encoding="utf-8")
    assert load_config({}, None).region == "us-west-2"
    from_file = load_config({}, cfg_file)
    assert (from_file.region, from_file.harness_name) == ("us-east-2", "r041_from_file")
    env = {"AWS_REGION": "us-east-1", "R041_ERGO_MODEL_ID": "global.amazon.ergo-1.0"}
    from_env = load_config(env, cfg_file)
    assert from_env.region == "us-east-1"
    assert from_env.harness_name == "r041_from_file"
    assert from_env.ergo_model_id == "global.amazon.ergo-1.0"


def test_config_rejects_bad_harness_name(tmp_path: Path) -> None:
    cfg_file = tmp_path / "config.yaml"
    cfg_file.write_text("harness_name: has-hyphens\n", encoding="utf-8")
    with pytest.raises(ConfigError):
        load_config({}, cfg_file)


@dataclass
class StubControl:
    statuses: list[str]

    def get_harness(self, **_kwargs: object) -> dict[str, object]:
        status = self.statuses.pop(0)
        if status == "GONE":
            raise ClientError({"Error": {"Code": "ResourceNotFoundException"}}, "GetHarness")
        return {
            "harness": {
                "harnessId": "r041_x-abcdefghij",
                "arn": "arn",
                "status": status,
                "model": {"bedrockModelConfig": {"modelId": "m"}},
            }
        }


def _ctl(stub: StubControl) -> BedrockAgentCoreControlClient:
    return cast("BedrockAgentCoreControlClient", stub)


def test_wait_ready_polls_then_returns() -> None:
    stub = StubControl(["CREATING", "CREATING", "READY"])
    info = harness_admin.wait_ready(_ctl(stub), "id", sleep=lambda _s: None)
    assert info.status == "READY"
    assert info.model_id == "m"


def test_wait_ready_times_out_and_fails_fast() -> None:
    with pytest.raises(harness_admin.AdminError, match="still CREATING"):
        harness_admin.wait_ready(
            _ctl(StubControl(["CREATING"] * 5)), "id", timeout=10, sleep=lambda _s: None
        )
    with pytest.raises(harness_admin.AdminError, match="CREATE_FAILED"):
        harness_admin.wait_ready(_ctl(StubControl(["CREATE_FAILED"])), "id", sleep=lambda _s: None)


def test_wait_deleted_stops_on_not_found() -> None:
    stub = StubControl(["DELETING", "GONE"])
    harness_admin.wait_deleted(_ctl(stub), "id", sleep=lambda _s: None)
    assert stub.statuses == []


@pytest.mark.parametrize("field", ["R041_DEFAULT_MODEL_ID", "R041_ERGO_MODEL_ID"])
@pytest.mark.parametrize(
    "bad",
    [
        'x"],"Action":"*',
        "us.amazon.ergo-1.0/../*",
        "us.amazon.*",
        "us.amazon.ergo-1.0\n",
        "us.amazon.ergo-1.0 ",
        "US.AMAZON.ERGO-1.0",
        "nodots",
        "us.amazon.ergo-1.0'] | [?x",
        "a." + "b" * 130,
    ],
)
def test_config_rejects_model_ids_that_could_reach_iam_json(field: str, bad: str) -> None:
    with pytest.raises(ConfigError):
        load_config({field: bad}, None)


def test_config_accepts_real_model_id_shapes() -> None:
    for good in (
        "global.amazon.ergo-1.0",
        "us.amazon.ergo-1.0",
        "us.amazon.nova-2-lite-v1:0",
        "eu.amazon.nova-lite-v1:0",
    ):
        assert load_config({"R041_ERGO_MODEL_ID": good}, None).ergo_model_id == good


@pytest.mark.parametrize(
    "plain", ["amazon.ergo-1.0", "amazon.nova-lite-v1:0", "xx.amazon.ergo-1.0"]
)
def test_config_rejects_model_ids_without_a_geo_prefix(plain: str) -> None:
    # setup.sh strips the first segment to build the foundation-model ARN.
    with pytest.raises(ConfigError):
        load_config({"R041_ERGO_MODEL_ID": plain}, None)


def test_printable_strips_terminal_control_characters() -> None:
    assert printable("ok\x1b[2Jdone\x07\n\tnext") == "ok[2Jdone\n\tnext"


def test_invoke_path_refuses_a_same_named_harness_with_another_role() -> None:
    cfg = load_config({}, None)
    theirs = StubFleet([(cfg.harness_name, "h-2", "someone-elses-role")])
    with pytest.raises(harness_admin.AdminError, match="left alone"):
        harness_admin.owned_harness_id(_fleet(theirs), cfg)


ROLE = "r041-harness-execution-role"


@dataclass
class StubFleet:
    """list_harnesses and get_harness over a fixed set of (name, id, role name) harnesses."""

    harnesses: Sequence[tuple[str, str, str]]
    deleted: list[str] = field(default_factory=list)

    def list_harnesses(self, **_kwargs: object) -> dict[str, object]:
        return {
            "harnesses": [
                {"harnessName": n, "harnessId": i, "status": "READY"} for n, i, _r in self.harnesses
            ]
        }

    def get_harness(self, *, harnessId: str) -> dict[str, object]:
        for _n, i, role in self.harnesses:
            if i == harnessId:
                return {
                    "harness": {
                        "harnessId": i,
                        "arn": "arn",
                        "status": "READY",
                        "executionRoleArn": f"arn:aws:iam::123456789012:role/{role}",
                    }
                }
        raise ClientError({"Error": {"Code": "ResourceNotFoundException"}}, "GetHarness")

    def delete_harness(self, *, harnessId: str, **_kwargs: object) -> dict[str, object]:
        self.deleted.append(harnessId)
        self.harnesses = [h for h in self.harnesses if h[1] != harnessId]
        return {}


def _fleet(stub: StubFleet) -> BedrockAgentCoreControlClient:
    return cast("BedrockAgentCoreControlClient", stub)


def test_check_reports_none_owned_and_foreign() -> None:
    cfg = load_config({}, None)
    assert harness_admin.check(_fleet(StubFleet([])), cfg) == "none"
    mine = StubFleet([(cfg.harness_name, "h-1", ROLE)])
    assert harness_admin.check(_fleet(mine), cfg) == "owned h-1 READY"
    theirs = StubFleet([(cfg.harness_name, "h-2", "someone-elses-role")])
    assert harness_admin.check(_fleet(theirs), cfg) == "foreign h-2 someone-elses-role"


def test_delete_refuses_a_same_named_harness_with_another_role() -> None:
    cfg = load_config({}, None)
    theirs = StubFleet([(cfg.harness_name, "h-2", "someone-elses-role")])
    with pytest.raises(harness_admin.AdminError, match="left alone"):
        harness_admin.delete(_fleet(theirs), cfg)
    assert theirs.deleted == []


def test_delete_removes_the_demos_own_harness() -> None:
    cfg = load_config({}, None)
    mine = StubFleet([(cfg.harness_name, "h-1", ROLE), ("other_harness", "h-9", "other-role")])
    # get_harness raises ResourceNotFound once the harness is gone, which ends wait_deleted.
    assert harness_admin.delete(_fleet(mine), cfg) == "h-1"
    assert mine.deleted == ["h-1"]
    assert [h[1] for h in mine.harnesses] == ["h-9"]
