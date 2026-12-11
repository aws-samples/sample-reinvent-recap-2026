# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Configuration for R044: defaults, then config.yaml, then environment variables.

Run as a script to print the resolved values as shell exports for the bash scripts:

    eval "$(uv run --quiet python src/demo_config.py)"
"""

from __future__ import annotations

import os
import shlex
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Final

import yaml
from pydantic import BaseModel, ConfigDict, Field, ValidationError

DEFAULT_REGION: Final[str] = "us-west-2"
DEFAULT_HARNESS_NAME: Final[str] = "r044_cost_harness"
DEFAULT_ROLE_NAME: Final[str] = "r044-harness-execution-role"
DEFAULT_STACK_NAME: Final[str] = "r044-cost-alarm"
DEFAULT_ALARM_NAME: Final[str] = "r044-estimated-agent-cost"
# setup.sh checks this id against `list-inference-profiles` before creating anything.
DEFAULT_MODEL_ID: Final[str] = "global.anthropic.claude-sonnet-5-5"
DEFAULT_ERGO_MODEL_ID: Final[str] = "us.amazon.ergo-1.0"
MODEL_ID_PATTERN: Final[str] = r"^[A-Za-z0-9][A-Za-z0-9.:_-]{0,127}$"
DEFAULT_ALARM_THRESHOLD_USD: Final[float] = 0.01
DEFAULT_SESSION_COUNT: Final[int] = 3
DEFAULT_CONFIG_PATH: Final[Path] = Path(__file__).resolve().parent.parent / "config.yaml"

ENV_OVERRIDES: Final[Mapping[str, str]] = {
    "AWS_PROFILE": "profile",
    "AWS_REGION": "region",
    "R044_HARNESS_NAME": "harness_name",
    "R044_ROLE_NAME": "role_name",
    "R044_STACK_NAME": "stack_name",
    "R044_ALARM_NAME": "alarm_name",
    "R044_DEFAULT_MODEL_ID": "default_model_id",
    "R044_ERGO_MODEL_ID": "ergo_model_id",
    "R044_ALARM_THRESHOLD_USD": "alarm_threshold_usd",
    "R044_SESSION_COUNT": "session_count",
}


class ConfigError(Exception):
    """The config file or an environment override is invalid."""


class DemoConfig(BaseModel):
    """Resolved settings. Frozen: nothing downstream may change them."""

    model_config = ConfigDict(frozen=True, extra="forbid")

    profile: str = ""
    # The cost-visibility preview Regions (What's New, 2026-12-01).
    region: str = Field(default=DEFAULT_REGION, pattern=r"^us-(east-1|east-2|west-2)$")
    harness_name: str = Field(default=DEFAULT_HARNESS_NAME, pattern=r"^r044[a-zA-Z0-9_]{0,36}$")
    role_name: str = Field(default=DEFAULT_ROLE_NAME, pattern=r"^r044[\w+=,.@-]{0,60}$")
    stack_name: str = Field(default=DEFAULT_STACK_NAME, pattern=r"^r044[a-zA-Z0-9-]{0,60}$")
    alarm_name: str = Field(default=DEFAULT_ALARM_NAME, pattern=r"^r044[a-zA-Z0-9_.-]{0,60}$")
    # No '*', quote or space: the id goes into the role's policy JSON and a JMESPath filter.
    default_model_id: str = Field(default=DEFAULT_MODEL_ID, pattern=MODEL_ID_PATTERN)
    ergo_model_id: str = Field(default=DEFAULT_ERGO_MODEL_ID, pattern=MODEL_ID_PATTERN)
    alarm_threshold_usd: float = Field(default=DEFAULT_ALARM_THRESHOLD_USD, gt=0, le=100)
    session_count: int = Field(default=DEFAULT_SESSION_COUNT, ge=1, le=3)


def _read_file(path: Path | None) -> dict[str, str]:
    if path is None or not path.is_file():
        return {}
    try:
        loaded: object = yaml.safe_load(path.read_text(encoding="utf-8"))
    except yaml.YAMLError as exc:
        raise ConfigError(f"{path}: not valid YAML ({exc})") from exc
    if loaded is None:
        return {}
    if not isinstance(loaded, dict):
        raise ConfigError(f"{path}: expected 'key: value' lines")
    return {str(k): "" if v is None else str(v) for k, v in loaded.items()}


def load_config(env: Mapping[str, str], path: Path | None = DEFAULT_CONFIG_PATH) -> DemoConfig:
    """Merge defaults, the config file and env vars (in that order of increasing priority).

    Raises:
        ConfigError: the file is unreadable or a value fails validation.
    """
    merged = _read_file(path)  # a new dict: env and the file are read-only borrows
    for var, field in ENV_OVERRIDES.items():
        value = env.get(var, "")
        if value:
            merged[field] = value
    try:
        return DemoConfig.model_validate(merged)
    except ValidationError as exc:
        raise ConfigError(str(exc)) from exc


def as_shell_exports(cfg: DemoConfig) -> str:
    return "\n".join(
        f"export R044_{name.upper()}={shlex.quote(str(value))}"
        for name, value in cfg.model_dump().items()
    )


def main() -> int:
    try:
        cfg = load_config(os.environ, Path(os.environ.get("R044_CONFIG", str(DEFAULT_CONFIG_PATH))))
    except ConfigError as exc:
        print(f"ERROR config: {exc}", file=sys.stderr)
        return 2
    print(as_shell_exports(cfg))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
