# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""R040: an open-weight coding model fixes a failing test through the Bedrock Converse API.

    uv run python src/agent.py                 real AWS (default credential chain or AWS_PROFILE)
    uv run python src/agent.py --emulator      wiring-only dry run against a local AWS Emulator
    uv run python src/agent.py --config my.yaml
    uv run python src/agent.py --allow-unsandboxed   no OS sandbox: disposable VM or container only

Precedence: environment (MODEL_ID, AWS_REGION) > config.yaml > defaults.
"""

from __future__ import annotations

import argparse
import os
import sys
import time
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Final, Self

import boto3
import yaml
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError
from pydantic import BaseModel, ConfigDict, Field, ValidationError, model_validator

from tools import (
    Sandbox,
    SandboxUnavailableError,
    ToolStatus,
    protected_digest,
    sandbox_available,
    sandbox_copy,
    tool_config,
    unified_diff,
)

if TYPE_CHECKING:
    from mypy_boto3_bedrock_runtime import BedrockRuntimeClient
    from mypy_boto3_bedrock_runtime.type_defs import (
        ContentBlockOutputTypeDef,
        ContentBlockUnionTypeDef,
        MessageUnionTypeDef,
    )

HERE: Final[Path] = Path(__file__).resolve().parent
SAMPLE_REPO: Final[Path] = HERE.parent / "sample_repo"

# Verified on the Amazon Ergo-1.0 model card, 2026-12-07. Re-check before relying on them.
DEFAULT_MODEL_ID: Final[str] = "us.amazon.ergo-1.0"
DEFAULT_REGION: Final[str] = "us-west-2"
US_PROFILE_SOURCE_REGIONS: Final[frozenset[str]] = frozenset(
    {"us-east-1", "us-east-2", "us-west-1", "us-west-2"}
)
DEFAULT_PRICE_PER_1M_INPUT: Final[float] = 1.10  # US cross-Region profile, Standard tier
DEFAULT_PRICE_PER_1M_OUTPUT: Final[float] = 3.30
# The local Emulator has no language model; any model ID in its catalog proves the wiring.
EMULATOR_STAND_IN_MODEL_ID: Final[str] = "us.amazon.nova-lite-v1:0"

MAX_TURNS: Final[int] = 12
# The model card asks for at least 8,192: Ergo always reasons and spends part of it thinking.
MAX_OUTPUT_TOKENS: Final[int] = 8192

TASK: Final[str] = (
    "The repository has a failing pytest test. Make the failing test pass without changing "
    "the test. Start by running the tests, read the code, fix it with write_file, then run "
    "the tests again. Stop when they pass."
)
SYSTEM_PROMPT: Final[str] = (
    "You are a careful software engineer working in a small Python repository. Use only the "
    "tools provided. Paths are relative to the repository root. Test files and pytest "
    "configuration are read-only. Write complete file contents. Be brief."
)


class ConfigError(Exception):
    """config.yaml or the environment holds a value the demo cannot use."""


class Settings(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid")

    region: str = DEFAULT_REGION
    model_id: str = DEFAULT_MODEL_ID
    price_per_1m_input: float = Field(default=DEFAULT_PRICE_PER_1M_INPUT, ge=0)
    price_per_1m_output: float = Field(default=DEFAULT_PRICE_PER_1M_OUTPUT, ge=0)
    max_turns: int = Field(default=MAX_TURNS, ge=1, le=MAX_TURNS)
    profile: str = ""  # read by run.sh, which exports AWS_PROFILE

    @model_validator(mode="after")
    def _us_profile_needs_us_region(self) -> Self:
        if self.model_id.startswith("us.") and self.region not in US_PROFILE_SOURCE_REGIONS:
            allowed = ", ".join(sorted(US_PROFILE_SOURCE_REGIONS))
            raise ValueError(
                f"{self.model_id} is a US cross-Region profile; call it from one of: {allowed}"
            )
        return self


def load_settings(path: Path | None, env: Mapping[str, str]) -> Settings:
    """Defaults, then config.yaml, then MODEL_ID / AWS_REGION from the environment.

    Raises:
        ConfigError: if the file is not a mapping or a value fails validation.
    """
    values: dict[str, object] = {}
    if path is not None and path.is_file():
        loaded: object = yaml.safe_load(path.read_text(encoding="utf-8"))
        if loaded is not None and not isinstance(loaded, dict):
            raise ConfigError(f"{path} must contain 'key: value' lines")
        values.update({str(k): v for k, v in (loaded or {}).items() if v not in (None, "")})
    if model_id := env.get("MODEL_ID"):
        values["model_id"] = model_id
    if region := env.get("AWS_REGION"):
        values["region"] = region
    try:
        return Settings.model_validate(values)
    except ValidationError as err:
        raise ConfigError(str(err)) from err


@dataclass(frozen=True, slots=True)
class Usage:
    input_tokens: int = 0
    output_tokens: int = 0

    def __add__(self, other: Usage) -> Usage:
        return Usage(
            self.input_tokens + other.input_tokens, self.output_tokens + other.output_tokens
        )


def cost_usd(usage: Usage, price_per_1m_input: float, price_per_1m_output: float) -> float:
    return (
        usage.input_tokens * price_per_1m_input + usage.output_tokens * price_per_1m_output
    ) / 1_000_000


@dataclass(frozen=True, slots=True)
class RunResult:
    model_id: str
    turns: int
    tool_calls: int
    stop_reason: str
    tests_passed: bool
    test_summary: str
    diff: str
    elapsed_seconds: float
    usage: Usage
    cost: float | None
    tests_modified: bool = False


class BedrockCallError(Exception):
    """Converse failed. The message carries the error code and a hint."""


type _Say = Callable[[str], None]


def _print(line: str) -> None:
    print(line, flush=True)


HINTS: Final[Mapping[str, str]] = {
    "AccessDeniedException": "add bedrock:InvokeModel for the profile and model ARNs (README)",
    "ValidationException": (
        "use a profile ID from a supported Region, and check that the account has access to "
        "the model: 'aws bedrock list-foundation-models' must list it (README)"
    ),
    "ThrottlingException": "quota used up; wait and retry, or request a quota increase",
    "UnrecognizedClientException": "credentials are missing or expired; sign in again",
}


def make_client(region: str) -> BedrockRuntimeClient:
    """A bedrock-runtime client. AWS_ENDPOINT_URL and AWS_CA_BUNDLE (Emulator) apply as usual."""
    config = Config(retries={"max_attempts": 3, "mode": "standard"}, read_timeout=300)
    return boto3.client("bedrock-runtime", region_name=region, config=config)


def describe_input(tool_input: Mapping[str, object]) -> str:
    parts: list[str] = []
    for key, value in tool_input.items():
        text = str(value)
        parts.append(f"{key}=<{len(text)} chars>" if len(text) > 40 else f"{key}={text!r}")
    return ", ".join(parts)


def run_agent(
    client: BedrockRuntimeClient,
    sandbox: Sandbox,
    model_id: str,
    max_turns: int,
    say: _Say,
) -> tuple[int, int, str, Usage]:
    """Converse until the model stops asking for tools, or `max_turns` is reached.

    Returns (turns, tool_calls, stop_reason, usage summed over turns).

    Raises:
        BedrockCallError: if a Converse call fails.
    """
    messages: list[MessageUnionTypeDef] = [{"role": "user", "content": [{"text": TASK}]}]
    usage = Usage()
    tool_calls = 0
    for turn in range(1, max_turns + 1):
        try:
            response = client.converse(
                modelId=model_id,
                system=[{"text": SYSTEM_PROMPT}],
                messages=messages,
                toolConfig=tool_config(),
                inferenceConfig={"maxTokens": MAX_OUTPUT_TOKENS},
            )
        except ClientError as err:
            code = err.response.get("Error", {}).get("Code", "ClientError")
            raise BedrockCallError(
                f"{code}: {err} (hint: {HINTS.get(code, 'see README')})"
            ) from err
        except BotoCoreError as err:
            raise BedrockCallError(f"{type(err).__name__}: {err}") from err

        usage = usage + Usage(response["usage"]["inputTokens"], response["usage"]["outputTokens"])
        message = response["output"]["message"]
        messages.append(message)
        stop_reason = response["stopReason"]
        say_text(message["content"], say)
        if stop_reason != "tool_use":
            return turn, tool_calls, stop_reason, usage

        results: list[ContentBlockUnionTypeDef] = []
        for block in message["content"]:
            if "toolUse" not in block:
                continue
            call = block["toolUse"]
            tool_input: Mapping[str, object] = (
                call["input"] if isinstance(call["input"], Mapping) else {}
            )
            outcome = sandbox.dispatch(call["name"], tool_input)
            tool_calls += 1
            flag = "ok " if outcome.status is ToolStatus.SUCCESS else "ERR"
            say(f"  turn {turn:>2}  {flag} {call['name']}({describe_input(tool_input)})")
            if outcome.status is ToolStatus.ERROR:
                say(f"             {outcome.text[:160]}")
            results.append(
                {
                    "toolResult": {
                        "toolUseId": call["toolUseId"],
                        "content": [{"text": outcome.text}],
                        "status": outcome.status.value,
                    }
                }
            )
        messages.append({"role": "user", "content": results})
    return max_turns, tool_calls, "max_turns", usage


def say_text(blocks: Sequence[ContentBlockOutputTypeDef], say: _Say) -> None:
    for block in blocks:
        if text := block.get("text", "").strip():
            first = text.splitlines()[0]
            say(f"  model: {first[:140]}")


def run_once(
    client: BedrockRuntimeClient,
    model_id: str,
    max_turns: int,
    prices: tuple[float, float] | None,
    say: _Say,
    *,
    allow_unconfined: bool = False,
) -> RunResult:
    """One full attempt on a fresh copy of sample_repo.

    Raises:
        BedrockCallError: if a Converse call fails.
        SandboxUnavailableError: if there is no OS sandbox and `allow_unconfined` is False.
    """
    with sandbox_copy(SAMPLE_REPO, allow_unconfined=allow_unconfined) as sandbox:
        before = protected_digest(sandbox.root)
        started = time.perf_counter()
        turns, calls, stop, usage = run_agent(client, sandbox, model_id, max_turns, say)
        elapsed = time.perf_counter() - started
        final = sandbox.run_tests()  # our own check: never trust the model's word for it
        # Code under test can rewrite tests at import time; a changed test is never a PASS.
        modified = protected_digest(sandbox.root) != before
        diff = unified_diff(SAMPLE_REPO, sandbox.root)
    return RunResult(
        model_id=model_id,
        turns=turns,
        tool_calls=calls,
        stop_reason=stop,
        tests_passed=final.passed and not modified,
        test_summary=final.summary,
        diff=diff,
        elapsed_seconds=elapsed,
        usage=usage,
        cost=cost_usd(usage, *prices) if prices else None,
        tests_modified=modified,
    )


def report(result: RunResult, say: _Say) -> None:
    say("")
    say("--- diff " + "-" * 60)
    say(result.diff.rstrip() or "(no changes)")
    say("-" * 69)
    verdict = "PASS" if result.tests_passed else "FAIL"
    say(f"{verdict}  pytest: {result.test_summary}")
    if result.tests_modified:
        say("      tests or pytest configuration changed during the run, so this is a FAIL")
    say(
        f"      {result.turns} turns, {result.tool_calls} tool calls, stop: {result.stop_reason}, "
        f"{result.elapsed_seconds:.1f}s"
    )
    cost = f"US${result.cost:.4f} (verify on pricing page)" if result.cost is not None else "n/a"
    say(
        f"      tokens in {result.usage.input_tokens:,} / out {result.usage.output_tokens:,}"
        f"   cost {cost}"
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0] if __doc__ else None)
    parser.add_argument("--config", type=Path, default=HERE.parent / "config.yaml")
    parser.add_argument("--emulator", action="store_true", help="wiring-only dry run")
    parser.add_argument(
        "--allow-unsandboxed",
        action="store_true",
        help="run model-written code without an OS sandbox (disposable VM or container only)",
    )
    args = parser.parse_args(argv)
    say: _Say = _print

    try:
        settings = load_settings(args.config, os.environ)
    except ConfigError as err:
        print(f"ERROR config: {err}", file=sys.stderr)
        return 2

    # The Emulator runs no model, so no model-written code reaches run_tests in that mode.
    allow_unconfined = args.allow_unsandboxed or args.emulator
    if not (allow_unconfined or sandbox_available()):
        print(
            "ERROR the agent runs code the model writes, and this machine has no supported OS "
            "sandbox (macOS sandbox-exec).\nRun inside a disposable VM or container whose "
            "credentials can call Bedrock and nothing else, and add --allow-unsandboxed.",
            file=sys.stderr,
        )
        return 2

    model_id = EMULATOR_STAND_IN_MODEL_ID if args.emulator else settings.model_id
    mode = "emulator (wiring only, no real model)" if args.emulator else "real AWS"
    say(f"Mode: {mode}   Region: {settings.region}   Model: {model_id}")
    say("The contract: make the failing test pass without changing the test.")
    say(f"Sandbox: a temporary copy of {SAMPLE_REPO.name}/  (max {settings.max_turns} turns)")
    say("")

    client = make_client(settings.region)
    prices = None if args.emulator else (settings.price_per_1m_input, settings.price_per_1m_output)
    say(f"==> {model_id}")
    try:
        result = run_once(
            client,
            model_id,
            settings.max_turns,
            prices,
            say,
            allow_unconfined=allow_unconfined,
        )
    except (BedrockCallError, SandboxUnavailableError) as err:
        print(f"ERROR {model_id}: {err}", file=sys.stderr)
        return 1
    report(result, say)
    say("")

    if args.emulator:
        say("Wiring OK: Converse accepted the toolConfig, tools ran, the loop ended cleanly.")
        say("The Emulator runs no model, so the bug is still there. That part needs real AWS.")
        return 0
    return 0 if result.tests_passed else 1


if __name__ == "__main__":
    sys.exit(main())
