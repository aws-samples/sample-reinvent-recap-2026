# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Demo settings: config.yaml (optional) over defaults, plus names derived from the account."""

from __future__ import annotations

import datetime as dt
import os
from pathlib import Path
from typing import Final

import yaml
from pydantic import BaseModel, ConfigDict, Field

# Verified with `aws bedrock list-inference-profiles` in us-west-2 on 2026-12-08 (status ACTIVE).
DEFAULT_MODEL_ID: Final[str] = "us.anthropic.claude-haiku-5-5"
DEFAULT_REGION: Final[str] = "us-west-2"
SUPPORTED_REGIONS: Final[frozenset[str]] = frozenset({"us-east-1", "us-west-2", "eu-west-1"})
HERE: Final[Path] = Path(__file__).resolve().parents[2]
STATE_FILE: Final[Path] = HERE / ".r049-state" / "state.json"


class Settings(BaseModel):
    """Everything the scripts need. Frozen: one owner builds it, everyone else reads it."""

    model_config = ConfigDict(frozen=True, extra="forbid")

    profile: str = ""
    region: str = DEFAULT_REGION
    model_id: str = DEFAULT_MODEL_ID
    as_of_date: str = ""
    # Both flow into resource names and teardown's name matching, so keep them short and plain.
    prefix: str = Field(default="r049", pattern=r"^[a-z][a-z0-9-]{1,15}$")
    glue_database: str = Field(default="r049_shop", pattern=r"^[a-z][a-z0-9_]{1,63}$")
    wait_minutes: int = Field(default=40, ge=1, le=180)

    def reporting_date(self) -> dt.date:
        """The date both agents are told it is today (config pin, else the real today)."""
        return dt.date.fromisoformat(self.as_of_date) if self.as_of_date else dt.date.today()

    @property
    def workgroup(self) -> str:
        return f"{self.prefix}-wg"

    @property
    def context_name(self) -> str:
        return f"{self.prefix}-ctx"

    @property
    def kb_name(self) -> str:
        return f"{self.prefix}-kb"

    @property
    def glue_connection_name(self) -> str:
        return f"{self.prefix}-glue"

    @property
    def kb_connection_name(self) -> str:
        return f"{self.prefix}-docs"

    @property
    def glue_ingest_role(self) -> str:
        return f"{self.prefix}-glue-ingest"

    @property
    def kb_service_role(self) -> str:
        return f"{self.prefix}-kb-service"

    @property
    def kb_ingest_role(self) -> str:
        return f"{self.prefix}-kb-ingest"

    def bucket(self, account: str) -> str:
        return f"{self.prefix}-ctx-{account}-{self.region}"

    def mcp_endpoint(self) -> str:
        return f"https://context-mcp.{self.region}.api.aws/mcp"


def load_settings(path: Path | None) -> Settings:
    """Read config.yaml if given; AWS_PROFILE / AWS_REGION / MODEL_ID env vars fill empty keys."""
    raw: dict[str, object] = {}
    if path is not None and path.is_file():
        loaded: object = yaml.safe_load(path.read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            raw = {str(k): v for k, v in loaded.items() if v not in (None, "")}
    env = {"profile": "AWS_PROFILE", "region": "AWS_REGION", "model_id": "MODEL_ID"}
    for key, var in env.items():
        if key not in raw and os.environ.get(var):
            raw[key] = os.environ[var]
    return Settings.model_validate(raw)
