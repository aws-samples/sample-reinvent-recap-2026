# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Demo settings: config.yaml, validated once at the boundary into a frozen model."""

from pathlib import Path
from typing import Final, Literal

import yaml
from pydantic import BaseModel, ConfigDict, Field

ASSURANCE_REGIONS: Final[tuple[str, ...]] = (
    "us-east-1",
    "us-west-2",
    "ap-southeast-2",
    "ap-northeast-1",
    "eu-west-1",
)

NAME_PATTERN: Final[str] = r"^[A-Za-z][A-Za-z0-9-]{0,63}$"

Region = Literal["us-east-1", "us-west-2", "ap-southeast-2", "ap-northeast-1", "eu-west-1"]


class DemoConfig(BaseModel):
    """Every key of config.yaml. Unknown keys are ignored (shell-only keys)."""

    model_config = ConfigDict(frozen=True, extra="ignore")

    profile: str = ""
    region: Region = "us-west-2"
    stack_prefix: str = Field(default="r094", pattern=r"^r094[a-z0-9-]*$")
    # Same shape lib.sh enforces: a space in stack_name would add tokens to project_filter.
    stack_name: str = Field(default="r094-assurance-gaps", pattern=NAME_PATTERN)
    environment_name: str = Field(default="r094-env", pattern=NAME_PATTERN)
    project: str = Field(default="r094-gaps", pattern=r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
    framework: str = "r094-sample-guardrails"
    framework_version: str = "1.0"
    discovery_wait_minutes: int = Field(default=60, ge=1, le=180)
    assessment_wait_minutes: int = Field(default=30, ge=1, le=180)
    settle_minutes: int = Field(default=5, ge=0, le=60)

    @property
    def project_filter(self) -> str:
        """Resource filter: only this stack's resources, only this Region, no global resources."""
        return (
            f"tag:aws:cloudformation:stack-name={self.stack_name} "
            f"region:{self.region} -region:global"
        )


def load_config(path: Path | None) -> DemoConfig:
    """Read config.yaml if it exists; otherwise use the defaults."""
    if path is None or not path.is_file():
        return DemoConfig()
    raw: object = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
    if not isinstance(raw, dict):
        raise ValueError(f"{path} must be a mapping of key: value lines")
    return DemoConfig.model_validate(raw)
