# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Configuration for R041: defaults, then config.yaml, then environment variables.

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
DEFAULT_HARNESS_NAME: Final[str] = "r041_harness_ergo"
DEFAULT_ROLE_NAME: Final[str] = "r041-harness-execution-role"
# Harness default: the US Geo cross-Region inference profile (What's New, 2026-12-01).
DEFAULT_MODEL_ID: Final[str] = "us.amazon.ergo-1.0"
# Turn 2 override: the Global cross-Region inference profile of the same model.
DEFAULT_ERGO_MODEL_ID: Final[str] = "global.amazon.ergo-1.0"
DEFAULT_CONFIG_PATH: Final[Path] = Path(__file__).resolve().parent.parent / "config.yaml"
# Model IDs are interpolated into the execution role's IAM policy JSON and into a JMESPath query.
# Accept only dotted lowercase segments with an optional ":version" suffix. No quote, slash,
# asterisk, space or newline can pass, so a value cannot add statements or widen Resource.
# The geo prefix is required: setup.sh strips it to build the foundation-model ARN, so a plain
# "amazon.x" would become the wrong ARN "x" and the harness would get AccessDenied.
MODEL_ID_PATTERN: Final[str] = (
    r"^(us|us-gov|eu|apac|jp|au|ca|global)\.[a-z0-9-]+(\.[a-z0-9-]+)+(:[0-9]+)?$"
)

# Environment variable -> config field. AWS_* use the conventional SDK names.
ENV_OVERRIDES: Final[Mapping[str, str]] = {
    "AWS_PROFILE": "profile",
    "AWS_REGION": "region",
    "R041_HARNESS_NAME": "harness_name",
    "R041_ROLE_NAME": "role_name",
    "R041_DEFAULT_MODEL_ID": "default_model_id",
    "R041_ERGO_MODEL_ID": "ergo_model_id",
}


class ConfigError(Exception):
    """The config file or an environment override is invalid."""


class DemoConfig(BaseModel):
    """Resolved settings. Frozen: nothing downstream may change them."""

    model_config = ConfigDict(frozen=True, extra="forbid")

    profile: str = ""
    region: str = Field(default=DEFAULT_REGION, pattern=r"^[a-z]{2}(-[a-z]+)+-\d+$")
    harness_name: str = Field(default=DEFAULT_HARNESS_NAME, pattern=r"^[a-zA-Z][a-zA-Z0-9_]{0,39}$")
    role_name: str = Field(default=DEFAULT_ROLE_NAME, pattern=r"^[\w+=,.@-]{1,64}$")
    default_model_id: str = Field(
        default=DEFAULT_MODEL_ID, pattern=MODEL_ID_PATTERN, max_length=128
    )
    ergo_model_id: str = Field(
        default=DEFAULT_ERGO_MODEL_ID, pattern=MODEL_ID_PATTERN, max_length=128
    )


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
    # New dict, never the caller's: env and the file are read-only borrows.
    merged = _read_file(path)
    for var, field in ENV_OVERRIDES.items():
        value = env.get(var, "")
        if value:
            merged[field] = value
    try:
        return DemoConfig.model_validate(merged)
    except ValidationError as exc:
        raise ConfigError(str(exc)) from exc


def as_shell_exports(cfg: DemoConfig) -> str:
    lines = [
        f"export R041_{name.upper()}={shlex.quote(str(value))}"
        for name, value in cfg.model_dump().items()
    ]
    return "\n".join(lines)


def main() -> int:
    try:
        cfg = load_config(os.environ, Path(os.environ.get("R041_CONFIG", str(DEFAULT_CONFIG_PATH))))
    except ConfigError as exc:
        print(f"ERROR config: {exc}", file=sys.stderr)
        return 2
    print(as_shell_exports(cfg))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
