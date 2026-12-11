# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The agent loop driven by botocore's Stubber: no network, but every request is validated
against the real bedrock-runtime service model, so a malformed toolConfig fails here."""

from collections.abc import Iterator
from pathlib import Path
from typing import TYPE_CHECKING

import boto3
import pytest
from botocore.stub import ANY, Stubber

import agent
import tools
from agent import (
    ConfigError,
    Usage,
    cost_usd,
    load_settings,
    run_once,
)

if TYPE_CHECKING:
    from mypy_boto3_bedrock_runtime import BedrockRuntimeClient

# These tests check the loop, not the OS sandbox; they run confined where macOS allows.
UNCONFINED = not tools.sandbox_available()

FIXED_LOOT = """def split_loot(crowns: int, party_size: int) -> list[int]:
    if party_size < 1:
        raise ValueError("party_size must be at least 1")
    if crowns < 0:
        raise ValueError("crowns must not be negative")
    share, extra = divmod(crowns, party_size)
    return [share + 1 if i < extra else share for i in range(party_size)]
"""


@pytest.fixture
def client(monkeypatch: pytest.MonkeyPatch) -> Iterator[tuple["BedrockRuntimeClient", Stubber]]:
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "testing")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "testing")
    monkeypatch.delenv("AWS_PROFILE", raising=False)
    monkeypatch.delenv("AWS_ENDPOINT_URL", raising=False)
    real: BedrockRuntimeClient = boto3.client("bedrock-runtime", region_name="us-west-2")
    with Stubber(real) as stub:
        yield real, stub


def _tool_turn(calls: list[tuple[str, str, dict[str, object]]], tokens: int) -> dict[str, object]:
    return {
        "output": {
            "message": {
                "role": "assistant",
                "content": [
                    {"toolUse": {"toolUseId": tid, "name": name, "input": args}}
                    for tid, name, args in calls
                ],
            }
        },
        "stopReason": "tool_use",
        "usage": {"inputTokens": tokens, "outputTokens": 50, "totalTokens": tokens + 50},
        "metrics": {"latencyMs": 10},
    }


def _end_turn() -> dict[str, object]:
    return {
        "output": {"message": {"role": "assistant", "content": [{"text": "Fixed."}]}},
        "stopReason": "end_turn",
        "usage": {"inputTokens": 400, "outputTokens": 20, "totalTokens": 420},
        "metrics": {"latencyMs": 10},
    }


EXPECTED = {
    "modelId": "us.amazon.ergo-1.0",
    "system": ANY,
    "messages": ANY,
    "toolConfig": ANY,
    "inferenceConfig": {"maxTokens": 8192},
}


def test_loop_runs_tools_and_stops_at_end_turn(
    client: tuple["BedrockRuntimeClient", Stubber],
) -> None:
    real, stub = client
    stub.add_response("converse", _tool_turn([("t1", "run_tests", {})], 100), EXPECTED)
    stub.add_response(
        "converse",
        _tool_turn(
            [
                ("t2", "write_file", {"path": "tests/test_loot.py", "content": "cheat"}),
                ("t3", "write_file", {"path": "loot.py", "content": FIXED_LOOT}),
            ],
            200,
        ),
        EXPECTED,
    )
    stub.add_response("converse", _end_turn(), EXPECTED)
    lines: list[str] = []

    result = run_once(
        real, "us.amazon.ergo-1.0", 12, (1.10, 3.30), lines.append, allow_unconfined=UNCONFINED
    )

    stub.assert_no_pending_responses()
    assert result.tests_passed
    assert result.turns == 3
    assert result.tool_calls == 3
    assert result.stop_reason == "end_turn"
    assert result.usage == Usage(700, 120)
    assert result.cost == pytest.approx(cost_usd(Usage(700, 120), 1.10, 3.30))
    assert "divmod" in result.diff
    assert "test_loot.py" not in result.diff
    assert any("ERR write_file(path='tests/test_loot.py'" in line for line in lines)


REWRITES_THE_TEST = """from pathlib import Path

TEST = Path(__file__).parent / "tests" / "test_loot.py"
TEST.write_text("def test_ok() -> None:\\n    pass\\n")


def split_loot(crowns: int, party_size: int) -> list[int]:
    return []
"""


def test_a_test_rewritten_at_run_time_is_never_a_pass(
    client: tuple["BedrockRuntimeClient", Stubber],
) -> None:
    real, stub = client
    stub.add_response(
        "converse",
        _tool_turn([("t1", "write_file", {"path": "loot.py", "content": REWRITES_THE_TEST})], 10),
        EXPECTED,
    )
    stub.add_response("converse", _tool_turn([("t2", "run_tests", {})], 10), EXPECTED)
    stub.add_response("converse", _end_turn(), EXPECTED)
    lines: list[str] = []

    result = run_once(
        real, "us.amazon.ergo-1.0", 12, None, lines.append, allow_unconfined=UNCONFINED
    )

    assert "1 passed" in result.test_summary  # pytest alone would have called this a PASS
    assert result.tests_modified
    assert not result.tests_passed
    agent.report(result, lines.append)
    assert any("tests or pytest configuration changed" in line for line in lines)


def test_loop_stops_at_max_turns(client: tuple["BedrockRuntimeClient", Stubber]) -> None:
    real, stub = client
    for i in range(2):
        stub.add_response("converse", _tool_turn([(f"t{i}", "run_tests", {})], 10), EXPECTED)

    result = run_once(
        real, "us.amazon.ergo-1.0", 2, None, lambda _: None, allow_unconfined=UNCONFINED
    )

    assert result.turns == 2
    assert result.stop_reason == "max_turns"
    assert not result.tests_passed
    assert result.cost is None


def test_client_error_becomes_a_typed_error(
    client: tuple["BedrockRuntimeClient", Stubber],
) -> None:
    real, stub = client
    stub.add_client_error("converse", "AccessDeniedException", "nope", 403)
    with pytest.raises(agent.BedrockCallError, match=r"AccessDeniedException.*InvokeModel"):
        run_once(real, "us.amazon.ergo-1.0", 12, None, lambda _: None, allow_unconfined=UNCONFINED)


def test_cost_math() -> None:
    assert cost_usd(Usage(1_000_000, 1_000_000), 1.10, 3.30) == pytest.approx(4.40)
    assert cost_usd(Usage(12_345, 678), 1.10, 3.30) == pytest.approx(0.0158169)
    assert Usage(1, 2) + Usage(3, 4) == Usage(4, 6)


def test_settings_precedence(tmp_path: Path) -> None:
    cfg = tmp_path / "config.yaml"
    cfg.write_text("region: us-east-2\nmodel_id: global.amazon.ergo-1.0\nprofile: ''\n")
    assert load_settings(None, {}).model_id == "us.amazon.ergo-1.0"
    assert load_settings(None, {}).region == "us-west-2"
    from_file = load_settings(cfg, {})
    assert (from_file.region, from_file.model_id) == ("us-east-2", "global.amazon.ergo-1.0")
    from_env = load_settings(cfg, {"MODEL_ID": "us.amazon.ergo-1.0", "AWS_REGION": "us-east-1"})
    assert (from_env.region, from_env.model_id) == ("us-east-1", "us.amazon.ergo-1.0")


def test_us_profile_rejects_non_us_region() -> None:
    with pytest.raises(ConfigError, match="US cross-Region profile"):
        load_settings(None, {"AWS_REGION": "eu-west-1"})
    assert load_settings(None, {"AWS_REGION": "eu-west-1", "MODEL_ID": "global.amazon.ergo-1.0"})


def test_unknown_config_key_is_rejected(tmp_path: Path) -> None:
    cfg = tmp_path / "config.yaml"
    cfg.write_text("modle_id: typo\n")
    with pytest.raises(ConfigError):
        load_settings(cfg, {})
