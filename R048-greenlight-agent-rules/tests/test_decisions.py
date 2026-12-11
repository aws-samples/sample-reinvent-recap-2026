# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Decision-line parsing, the stub gateway's rule, and the Lambda tool."""

from __future__ import annotations

import uuid

from handler import handler

from r048 import decisions, stub_gateway

SIGNED = {
    "authorization": "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20261208/us-west-2/"
    "bedrock-agentcore/aws4_request, SignedHeaders=host, Signature=abc",
    stub_gateway.SESSION_HEADER: str(uuid.uuid4()),
}


def _call(amount: float, approved_by: str | None = None) -> stub_gateway.StubAnswer:
    args: dict[str, stub_gateway.Json] = {"amount": amount, "order_id": "A-1"}
    if approved_by is not None:
        args["approved_by"] = approved_by
    body: dict[str, stub_gateway.Json] = {
        "jsonrpc": "2.0",
        "id": "1",
        "method": "tools/call",
        "params": {"name": stub_gateway.TOOL_NAME, "arguments": args},
    }
    return stub_gateway.decide(SIGNED, body)


def _is_error(answer: stub_gateway.StubAnswer) -> bool:
    result = answer.body["result"]
    assert isinstance(result, dict)
    return result["isError"] is True


def test_stub_applies_the_sop_rule() -> None:
    assert not _is_error(_call(50))
    assert _is_error(_call(500))
    assert not _is_error(_call(500, "Mara"))
    assert not _is_error(_call(100))


def test_stub_rejects_unsigned_or_sessionless_calls() -> None:
    body: dict[str, stub_gateway.Json] = {"id": "1", "method": "tools/call"}
    assert stub_gateway.decide({}, body).status == 403
    no_session = {"authorization": SIGNED["authorization"]}
    assert "error" in stub_gateway.decide(no_session, body).body


def test_parse_and_check() -> None:
    lines = [
        "TASK session=s model=m | hi",
        "DECISION ALLOWED amount=50 order_id=A-1 approved_by=- session=s | {}",
        "DECISION DENIED amount=500 order_id=A-2 approved_by=- session=t | AuthorizeAction...",
    ]
    found = decisions.parse(lines)
    assert [d.label for d in found] == [decisions.Label.ALLOWED, decisions.Label.DENIED]
    assert found[0].approved_by is None
    ok = decisions.check(
        found, [decisions.Expectation.parse(x) for x in ("50:ALLOWED", "500:DENIED")]
    )
    assert all(line.startswith("PASS") for line in ok)
    bad = decisions.check(found, [decisions.Expectation.parse("500:ALLOWED")])
    assert bad[0].startswith("FAIL")
    missing = decisions.check(found, [decisions.Expectation.parse("7:ALLOWED")])
    assert "no decision" in missing[0]


def test_lambda_tool() -> None:
    receipt = handler({"amount": 50, "order_id": "A-1"}, None)
    assert receipt["status"] == "REFUNDED"
    assert receipt["approved_by"] is None
    assert handler({"amount": True, "order_id": "A-1"}, None)["status"] == "REJECTED"
    assert handler({"amount": 5}, None)["status"] == "REJECTED"
