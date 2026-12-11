# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The Salty Griffin potion shop support agent, served on http://127.0.0.1:<port>/invoke.

Start it under the AWS Distro for OpenTelemetry (run_gate.sh does this) so that its Strands spans
reach CloudWatch (`aws/spans`). Each request carries the session ID that the experiments SDK
gives the case; the agent writes it to `session.id` on its spans, which is how Omni finds the
case's spans to score.

Request:  POST /invoke  {"prompt": "...", "sessionId": "..."}  (plus a W3C traceparent header)
Reply:    {"result": "..."}
"""

from __future__ import annotations

import json
import os
import sys
from dataclasses import dataclass
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Final

from opentelemetry import context, propagate
from strands import Agent
from strands.models import BedrockModel

DEFAULT_MODEL_ID: Final[str] = "us.anthropic.claude-haiku-4-5-20251001-v1:0"
DEFAULT_REGION: Final[str] = "us-west-2"
DEFAULT_PORT: Final[int] = 8075
MAX_BODY_BYTES: Final[int] = 64 * 1024


@dataclass(frozen=True, slots=True)
class AgentSettings:
    """Everything the agent reads from its environment, read once at startup."""

    model_id: str
    region: str
    port: int
    system_prompt: str
    prompt_name: str


@dataclass(frozen=True, slots=True)
class InvokeRequest:
    """One turn from the experiments SDK."""

    prompt: str
    session_id: str


class BadRequestError(ValueError):
    """The request body is not the shape the agent spec file promises."""


def load_settings() -> AgentSettings:
    """Read the settings from the environment.

    Raises:
        FileNotFoundError: R075_PROMPT_FILE does not exist.
        KeyError: R075_PROMPT_FILE is not set.
    """
    prompt_file = Path(os.environ["R075_PROMPT_FILE"])
    return AgentSettings(
        model_id=os.environ.get("MODEL_ID", DEFAULT_MODEL_ID),
        region=os.environ.get("AWS_REGION", DEFAULT_REGION),
        port=int(os.environ.get("R075_AGENT_PORT", str(DEFAULT_PORT))),
        system_prompt=prompt_file.read_text(encoding="utf-8"),
        prompt_name=prompt_file.stem,
    )


def parse_request(body: bytes) -> InvokeRequest:
    """Parse the JSON body the agent spec file's request template produces.

    Raises:
        BadRequestError: the body is not JSON, or `prompt` or `sessionId` is missing or empty.
    """
    try:
        data: object = json.loads(body)
    except json.JSONDecodeError as exc:
        raise BadRequestError(f"body is not JSON: {exc}") from exc
    if not isinstance(data, dict):
        raise BadRequestError("body must be a JSON object")
    prompt = data.get("prompt")
    session_id = data.get("sessionId")
    if not isinstance(prompt, str) or not prompt:
        raise BadRequestError("prompt must be a non-empty string")
    if not isinstance(session_id, str) or not session_id:
        raise BadRequestError("sessionId must be a non-empty string")
    return InvokeRequest(prompt=prompt, session_id=session_id)


def answer(settings: AgentSettings, request: InvokeRequest) -> str:
    """Run one turn. A fresh Agent per request: no state is shared between cases."""
    agent = Agent(
        model=BedrockModel(model_id=settings.model_id, region_name=settings.region),
        system_prompt=settings.system_prompt,
        callback_handler=None,
        name="salty-griffin-support",
        trace_attributes={"session.id": request.session_id, "r075.prompt": settings.prompt_name},
    )
    return str(agent(request.prompt)).strip()


def make_handler(settings: AgentSettings) -> type[BaseHTTPRequestHandler]:
    """Bind the settings into a request handler class (http.server wants a class)."""

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if not self._local_caller():
                return
            self._reply(HTTPStatus.OK, {"status": "ok", "prompt": settings.prompt_name})

        def do_POST(self) -> None:
            if not self._local_caller():
                return
            if self.path != "/invoke":
                self._reply(HTTPStatus.NOT_FOUND, {"error": "POST /invoke"})
                return
            raw_length = self.headers.get("Content-Length", "0")
            if not raw_length.isdigit():
                self._reply(HTTPStatus.BAD_REQUEST, {"error": "bad Content-Length"})
                return
            length = int(raw_length)
            if length > MAX_BODY_BYTES:
                self._reply(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "body too large"})
                return
            try:
                request = parse_request(self.rfile.read(length))
            except BadRequestError as exc:
                self._reply(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
                return
            # Join the trace the SDK started for this turn (it sends traceparent).
            token = context.attach(propagate.extract(dict(self.headers.items())))
            try:
                text = answer(settings, request)
            except Exception as exc:  # noqa: BLE001 - request boundary: any model error becomes a 500
                self.log_message("model call failed: %s", type(exc).__name__)
                self._reply(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": "model call failed"})
                return
            finally:
                context.detach(token)
            self._reply(HTTPStatus.OK, {"result": text})

        def _local_caller(self) -> bool:
            # Loopback alone does not stop a browser tab: a cross-site page sends an Origin
            # header, and DNS rebinding sends a foreign Host. The SDK sends neither.
            address = self.server.server_address
            port = address[1] if isinstance(address, tuple) and len(address) > 1 else None
            allowed = (f"127.0.0.1:{port}", f"localhost:{port}") if isinstance(port, int) else ()
            if self.headers.get("Host", "") in allowed and "Origin" not in self.headers:
                return True
            self._reply(HTTPStatus.FORBIDDEN, {"error": "local callers only"})
            return False

        def log_message(self, format: str, *args: object) -> None:
            sys.stderr.write(f"[agent:{settings.prompt_name}] {format % args}\n")

        def _reply(self, status: HTTPStatus, payload: dict[str, str]) -> None:
            body = json.dumps(payload).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    return Handler


def main() -> None:
    settings = load_settings()
    # 127.0.0.1 only: the SDK calls the agent from this machine; nothing else can reach it.
    server = ThreadingHTTPServer(("127.0.0.1", settings.port), make_handler(settings))
    sys.stderr.write(
        f"[agent:{settings.prompt_name}] listening on http://127.0.0.1:{settings.port}/invoke "
        f"(model {settings.model_id}, {settings.region})\n"
    )
    with server:
        server.serve_forever()


if __name__ == "__main__":
    main()
