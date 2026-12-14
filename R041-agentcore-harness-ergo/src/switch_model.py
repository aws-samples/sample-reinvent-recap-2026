# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""R041: three turns in one harness session. Turn 2 alone runs on Amazon Ergo.

    uv run python src/switch_model.py

Exit codes: 0 all turns answered and turn 3 recalled the secret word, 1 otherwise, 2 config.
"""

from __future__ import annotations

import os
import re
import sys
import time
import uuid
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from demo_config import ConfigError, DemoConfig, load_config
from harness_admin import AdminError, bedrock_model, control_client, get_info, owned_harness_id

if TYPE_CHECKING:
    from mypy_boto3_bedrock_agentcore import BedrockAgentCoreClient
    from mypy_boto3_bedrock_agentcore.type_defs import (
        HarnessModelConfigurationTypeDef,
        InvokeHarnessStreamOutputTypeDef,
    )

# A word the model must carry across turns, shown on screen; it is not a credential.
RECALL_WORD: Final[str] = "MANGO"
# Ergo spends output tokens on reasoning; the model card asks for at least 8,192.
ERGO_MAX_TOKENS: Final[int] = 8192
SESSION_PREFIX: Final[str] = "r041-session-"
MIN_SESSION_ID_LENGTH: Final[int] = 33  # InvokeHarness runtimeSessionId minimum (service model)
# C0/C1 control characters except tab and newline: model text cannot drive the terminal (ANSI).
_CONTROL_CHARS: Final[re.Pattern[str]] = re.compile(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]")


@dataclass(frozen=True, slots=True)
class Turn:
    prompt: str
    model_id: str | None  # None means: use the harness default, send no override


@dataclass(frozen=True, slots=True)
class StreamSummary:
    text: str
    stop_reason: str | None
    server_latency_ms: int | None
    input_tokens: int | None
    output_tokens: int | None
    error: str | None


@dataclass(frozen=True, slots=True)
class TurnResult:
    number: int
    model_label: str
    summary: StreamSummary
    latency_s: float

    @property
    def ok(self) -> bool:
        return self.summary.error is None and bool(self.summary.text.strip())


def build_turns(ergo_model_id: str) -> tuple[Turn, ...]:
    return (
        Turn(
            f"Remember the secret word {RECALL_WORD} and name one benefit of open-weight models.",
            None,
        ),
        Turn("Write a 10-line Python function.", ergo_model_id),
        Turn("What was the secret word?", None),
    )


def new_session_id() -> str:
    session_id = f"{SESSION_PREFIX}{uuid.uuid4().hex}"
    if len(session_id) < MIN_SESSION_ID_LENGTH:
        raise ValueError(f"session id shorter than {MIN_SESSION_ID_LENGTH} characters")
    return session_id


def printable(text: str) -> str:
    """Model text with control characters removed, safe to echo to a terminal."""
    return _CONTROL_CHARS.sub("", text)


def parse_stream(
    events: Iterable[InvokeHarnessStreamOutputTypeDef], on_text: Callable[[str], None]
) -> StreamSummary:
    """Fold InvokeHarness stream events into one summary, echoing text deltas as they arrive."""
    parts: list[str] = []  # single owner: this function; callers get an immutable str
    stop: str | None = None
    latency: int | None = None
    tokens_in: int | None = None
    tokens_out: int | None = None
    error: str | None = None
    for event in events:
        if "contentBlockDelta" in event:
            text = event["contentBlockDelta"]["delta"].get("text")
            if text:
                parts.append(text)
                on_text(text)
        elif "messageStop" in event:
            stop = event["messageStop"]["stopReason"]
        elif "metadata" in event:
            meta = event["metadata"]
            latency = meta["metrics"]["latencyMs"]
            tokens_in = meta["usage"]["inputTokens"]
            tokens_out = meta["usage"]["outputTokens"]
        elif "runtimeClientError" in event:
            error = f"runtimeClientError: {event['runtimeClientError'].get('message', '')}"
        elif "validationException" in event:
            error = f"validationException: {event['validationException']['message']}"
        elif "internalServerException" in event:
            error = (
                f"internalServerException: {event['internalServerException'].get('message', '')}"
            )
    return StreamSummary("".join(parts), stop, latency, tokens_in, tokens_out, error)


def recalled_word(result: TurnResult) -> bool:
    return RECALL_WORD in result.summary.text.upper()


def invoke_turn(
    client: BedrockAgentCoreClient,
    harness_arn: str,
    session_id: str,
    number: int,
    turn: Turn,
    default_label: str,
    on_text: Callable[[str], None],
) -> TurnResult:
    label = (
        f"{turn.model_id} (override, this call only)"
        if turn.model_id
        else f"{default_label} (harness default)"
    )
    print(f"\n--- Turn {number}/3   model: {label}\n> {turn.prompt}\n", flush=True)
    started = time.perf_counter()
    try:
        if turn.model_id is None:
            response = client.invoke_harness(
                harnessArn=harness_arn,
                runtimeSessionId=session_id,
                messages=[{"role": "user", "content": [{"text": turn.prompt}]}],
            )
        else:
            override: HarnessModelConfigurationTypeDef = bedrock_model(
                turn.model_id, ERGO_MAX_TOKENS
            )
            response = client.invoke_harness(
                harnessArn=harness_arn,
                runtimeSessionId=session_id,
                messages=[{"role": "user", "content": [{"text": turn.prompt}]}],
                model=override,
            )
        summary = parse_stream(response["stream"], on_text)
    except (ClientError, BotoCoreError) as exc:  # EventStreamError (mid-stream) is a ClientError
        summary = StreamSummary("", None, None, None, None, f"{type(exc).__name__}: {exc}")
    return TurnResult(number, label, summary, time.perf_counter() - started)


def report(result: TurnResult) -> None:
    s = result.summary
    server = f" (server {s.server_latency_ms} ms)" if s.server_latency_ms is not None else ""
    tokens = (
        f"  tokens in/out {s.input_tokens}/{s.output_tokens}" if s.input_tokens is not None else ""
    )
    print(f"\n    stop={s.stop_reason}  latency {result.latency_s:.2f} s{server}{tokens}")
    if s.error:
        print(f"    FAILED {s.error}")


def summarize(results: Sequence[TurnResult]) -> int:
    print("\n=== Summary")
    for r in results:
        status = "ok  " if r.ok else "FAIL"
        print(f"  turn {r.number}  {status}  {r.latency_s:6.2f} s  {r.model_label}")
    remembered = recalled_word(results[-1])
    print(f"  turn 3 recalled {RECALL_WORD}: {'yes' if remembered else 'NO'}")
    if all(r.ok for r in results) and remembered:
        print("PASS Two profiles, one session, one secret. Toss a coin to your harness.")
        return 0
    print("FAIL see the turns above")
    return 1


def main() -> int:
    try:
        cfg: DemoConfig = load_config(os.environ)
    except ConfigError as exc:
        print(f"ERROR config: {exc}", file=sys.stderr)
        return 2
    session = boto3.Session(profile_name=cfg.profile or None, region_name=cfg.region)
    data = session.client(
        "bedrock-agentcore",
        config=Config(retries={"max_attempts": 3, "mode": "standard"}, read_timeout=300),
    )
    try:
        control = control_client(cfg)
        # Same ownership rule as create/set-default/delete: never send turns to a foreign harness.
        harness_id = owned_harness_id(control, cfg)
        info = get_info(control, harness_id) if harness_id else None
        if info is None:
            raise AdminError(f"no harness named {cfg.harness_name}. Run ./setup.sh first.")
    except (AdminError, ClientError, BotoCoreError) as exc:
        print(f"ERROR {exc}", file=sys.stderr)
        return 1

    session_id = new_session_id()
    print(f"Harness {info.harness_id}  status {info.status}  Region {cfg.region}")
    print(f"Session {session_id}  (one session id for all three turns)")
    print("Model per turn is the one requested: the InvokeHarness stream does not name the model.")

    def echo(text: str) -> None:
        print(printable(text), end="", flush=True)

    results: list[TurnResult] = []
    for number, turn in enumerate(build_turns(cfg.ergo_model_id), start=1):
        result = invoke_turn(data, info.arn, session_id, number, turn, info.model_id, echo)
        report(result)
        results.append(result)
    return summarize(results)


if __name__ == "__main__":
    raise SystemExit(main())
