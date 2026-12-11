# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The agent's HTTP contract, with the model call stubbed out (no AWS)."""

from __future__ import annotations

import http.client
import json
import threading
import urllib.error
import urllib.request
from collections.abc import Iterator, Mapping
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

import pytest

import support_agent
from support_agent import AgentSettings, BadRequestError, InvokeRequest, make_handler, parse_request

SPEC = Path(__file__).resolve().parents[1] / "agent" / "agent-spec.json"


def test_parse_request() -> None:
    req = parse_request(b'{"prompt": "When are you open?", "sessionId": "s-1"}')
    assert req == InvokeRequest(prompt="When are you open?", session_id="s-1")
    for body in (b"not json", b"[]", b'{"prompt": "hi"}', b'{"prompt": "", "sessionId": "s"}'):
        with pytest.raises(BadRequestError):
            parse_request(body)


def test_spec_file_matches_the_agent_contract() -> None:
    spec = json.loads(SPEC.read_text())
    assert spec["url"] == f"http://127.0.0.1:{support_agent.DEFAULT_PORT}/invoke"
    assert spec["request"]["template"] == {"prompt": "{{input}}", "sessionId": "{{sessionId}}"}
    assert spec["response"]["outputPath"] == "result"


@pytest.fixture
def server(monkeypatch: pytest.MonkeyPatch) -> Iterator[str]:
    seen: list[InvokeRequest] = []

    def fake_answer(settings: AgentSettings, request: InvokeRequest) -> str:
        seen.append(request)
        return f"[{settings.prompt_name}] 12 crowns"

    monkeypatch.setattr(support_agent, "answer", fake_answer)
    settings = AgentSettings(
        model_id="test-model", region="us-west-2", port=0, system_prompt="x", prompt_name="good"
    )
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(settings))
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    with httpd:
        yield f"http://127.0.0.1:{httpd.server_address[1]}"
        httpd.shutdown()
    assert [r.session_id for r in seen] == ["case-session-1"]


def post(url: str, body: bytes) -> tuple[int, dict[str, str]]:
    request = urllib.request.Request(
        url, data=body, headers={"Content-Type": "application/json"}, method="POST"
    )
    try:
        with urllib.request.urlopen(request, timeout=5) as reply:
            return reply.status, json.loads(reply.read())
    except urllib.error.HTTPError as err:
        return err.code, json.loads(err.read())


def test_invoke_returns_result_and_rejects_bad_bodies(server: str) -> None:
    status, payload = post(
        f"{server}/invoke", b'{"prompt": "Swallow?", "sessionId": "case-session-1"}'
    )
    assert (status, payload) == (200, {"result": "[good] 12 crowns"})
    status, payload = post(f"{server}/invoke", b'{"prompt": "no session"}')
    assert status == 400
    assert "sessionId" in payload["error"]
    status, _ = post(f"{server}/other", b"{}")
    assert status == 404


def raw(url: str, method: str, headers: Mapping[str, str], body: bytes = b"") -> int:
    """Send a request with exactly these headers (urllib would add Host and Content-Length)."""
    parts = urlsplit(url)
    conn = http.client.HTTPConnection(parts.hostname or "", parts.port, timeout=5)
    try:
        conn.putrequest(method, "/invoke", skip_host=True, skip_accept_encoding=True)
        for name, value in headers.items():
            conn.putheader(name, value)
        conn.endheaders(body or None)
        return conn.getresponse().status
    finally:
        conn.close()


def test_cross_site_and_rebinding_requests_are_refused(server: str) -> None:
    host = server.removeprefix("http://")
    body = b'{"prompt": "x", "sessionId": "s"}'
    length = str(len(body))
    assert raw(server, "POST", {"Host": "evil.example:80", "Content-Length": length}, body) == 403
    assert raw(server, "GET", {"Host": "evil.example:80"}) == 403
    origin = {"Host": host, "Origin": "https://evil.example", "Content-Length": length}
    assert raw(server, "POST", origin, body) == 403
    assert raw(server, "GET", {"Host": host}) == 200
    # The fixture's session check still sees only the one good POST from the contract test.
    post(f"{server}/invoke", b'{"prompt": "Swallow?", "sessionId": "case-session-1"}')


@pytest.mark.parametrize("length", ["abc", "-1", "1.5"])
def test_bad_content_length_is_a_400(server: str, length: str) -> None:
    host = server.removeprefix("http://")
    assert raw(server, "POST", {"Host": host, "Content-Length": length}) == 400
    post(f"{server}/invoke", b'{"prompt": "Swallow?", "sessionId": "case-session-1"}')


def test_a_model_error_is_a_500_with_a_generic_message(
    server: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    post(f"{server}/invoke", b'{"prompt": "Swallow?", "sessionId": "case-session-1"}')

    def failing_answer(settings: AgentSettings, request: InvokeRequest) -> str:
        raise RuntimeError("secret detail from the model")

    monkeypatch.setattr(support_agent, "answer", failing_answer)
    status, payload = post(f"{server}/invoke", b'{"prompt": "x", "sessionId": "s-2"}')
    assert (status, payload) == (500, {"error": "model call failed"})
