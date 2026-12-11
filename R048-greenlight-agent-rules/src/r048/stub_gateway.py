# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""An offline stand-in for the AgentCore gateway, for `./run.sh --local` and the tests.

It answers MCP `tools/call` with the response shapes in "Use an AgentCore Gateway with Policy in
AgentCore", applies the SOP rule (over 100 USD needs `approved_by`), and checks the two things the
Rust agent must send: a SigV4 Authorization header for `bedrock-agentcore` and a UUID policy
session ID. It does not verify signatures. It listens on 127.0.0.1 only.
"""

from __future__ import annotations

import json
import uuid
from collections.abc import Mapping
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Final

SESSION_HEADER: Final[str] = "x-amzn-bedrock-agentcore-policy-session-id"
TOOL_NAME: Final[str] = "r048-refunds___issue_refund"
APPROVAL_LIMIT_USD: Final[float] = 100.0
DENY_TEXT: Final[str] = (
    "AuthorizeActionException - Tool Execution Denied: Tool call not allowed due to policy "
    "enforcement [stub: refunds over 100 USD need approved_by]"
)

type Json = str | int | float | bool | list[Json] | dict[str, Json] | None


@dataclass(frozen=True, slots=True)
class StubAnswer:
    status: int
    body: dict[str, Json]


def _rpc_result(rpc_id: Json, text: str, *, is_error: bool) -> dict[str, Json]:
    return {
        "jsonrpc": "2.0",
        "id": rpc_id,
        "result": {"isError": is_error, "content": [{"type": "text", "text": text}]},
    }


def _is_uuid(value: str) -> bool:
    try:
        uuid.UUID(value)
    except ValueError:
        return False
    return True


def decide(headers: Mapping[str, str], body: Mapping[str, Json]) -> StubAnswer:
    """The gateway's answer to one request. Header names must be lower case."""
    auth = headers.get("authorization", "")
    if not (auth.startswith("AWS4-HMAC-SHA256") and "/bedrock-agentcore/aws4_request" in auth):
        return StubAnswer(403, {"message": "missing SigV4 signature for bedrock-agentcore"})
    rpc_id = body.get("id")
    if not _is_uuid(headers.get(SESSION_HEADER, "")):
        return StubAnswer(
            200,
            {"jsonrpc": "2.0", "id": rpc_id, "error": {"code": -32602, "message": "no session"}},
        )
    params = body.get("params")
    if body.get("method") != "tools/call" or not isinstance(params, dict):
        return StubAnswer(200, _rpc_result(rpc_id, "stub only answers tools/call", is_error=True))
    args = params.get("arguments")
    if params.get("name") != TOOL_NAME or not isinstance(args, dict):
        return StubAnswer(200, _rpc_result(rpc_id, "unknown tool", is_error=True))
    amount = args.get("amount")
    if not isinstance(amount, int | float) or isinstance(amount, bool):
        return StubAnswer(200, _rpc_result(rpc_id, "amount must be a number", is_error=True))
    approved = isinstance(args.get("approved_by"), str) and bool(args.get("approved_by"))
    if amount > APPROVAL_LIMIT_USD and not approved:
        return StubAnswer(200, _rpc_result(rpc_id, DENY_TEXT, is_error=True))
    receipt = {"status": "REFUNDED", "order_id": args.get("order_id"), "amount_usd": amount}
    return StubAnswer(200, _rpc_result(rpc_id, json.dumps(receipt), is_error=False))


class _Handler(BaseHTTPRequestHandler):
    def do_POST(self) -> None:
        length = int(self.headers.get("content-length", "0"))
        try:
            parsed: Json = json.loads(self.rfile.read(length) or b"{}")
        except json.JSONDecodeError:
            parsed = None
        headers = {k.lower(): v for k, v in self.headers.items()}
        answer = (
            decide(headers, parsed)
            if isinstance(parsed, dict)
            else StubAnswer(400, {"message": "body must be a JSON object"})
        )
        payload = json.dumps(answer.body).encode()
        self.send_response(answer.status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, format: str, *args: object) -> None:
        return


def serve(port: int) -> None:
    """Serves until interrupted, on 127.0.0.1 only."""
    with ThreadingHTTPServer(("127.0.0.1", port), _Handler) as server:
        server.serve_forever()
