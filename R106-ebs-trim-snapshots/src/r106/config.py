# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Demo settings and the names of every resource the demo creates."""

from __future__ import annotations

import re
from dataclasses import dataclass
from enum import StrEnum
from typing import Final

DEMO_TAG_KEY: Final[str] = "demo"
DEMO_TAG_VALUE: Final[str] = "R106"
SSM_POLICY_ARN: Final[str] = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
AMI_PARAMETER: Final[str] = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
ENDPOINT_SERVICES: Final[tuple[str, ...]] = ("ssm", "ssmmessages", "ec2messages")

_PREFIX_RE: Final = re.compile(r"^r1\d\d[a-z0-9-]*$")


class Trim(StrEnum):
    """The two values EC2 accepts for TrimOnAttach and returns for TrimState."""

    DISABLED = "disabled"
    ENABLED = "enabled"


class ConfigError(ValueError):
    """A config value is out of range."""


@dataclass(frozen=True, slots=True)
class Config:
    """Resolved settings: config.yaml values passed in by lib.sh, else these defaults."""

    region: str = "us-west-2"
    availability_zone: str = "us-west-2a"
    volume_size_gib: int = 8
    data_gib: int = 2
    instance_type: str = "t4g.micro"
    name_prefix: str = "r106"
    snapshot_wait_minutes: int = 30

    def __post_init__(self) -> None:
        if not _PREFIX_RE.match(self.name_prefix):
            raise ConfigError(
                f"name_prefix must start with r106-style lowercase (got {self.name_prefix!r})"
            )
        if not 1 <= self.volume_size_gib <= 64:
            raise ConfigError("volume_size_gib must be 1..64 (the demo needs a small volume)")
        if not 1 <= self.data_gib <= self.volume_size_gib - 1:
            raise ConfigError("data_gib must be at least 1 and leave 1 GiB free on the volume")
        if not self.availability_zone.startswith(self.region):
            raise ConfigError("availability_zone must be in region")

    @property
    def name_pattern(self) -> str:
        """EC2 filter wildcard that matches every Name tag the demo writes."""
        return f"{self.name_prefix}-*"

    @property
    def role_name(self) -> str:
        return f"{self.name_prefix}-ssm-role"

    @property
    def profile_name(self) -> str:
        return f"{self.name_prefix}-ssm-profile"

    @property
    def sg_name(self) -> str:
        return f"{self.name_prefix}-sg"

    @property
    def instance_name(self) -> str:
        return f"{self.name_prefix}-instance"

    def volume_name(self, trim: Trim) -> str:
        """Name tag of the data volume with this TrimOnAttach value."""
        return f"{self.name_prefix}-{'trim' if trim is Trim.ENABLED else 'notrim'}"

    def snapshot_name(self, trim: Trim, number: int) -> str:
        """Name tag of snapshot 1 (after the write) or 2 (after delete and fstrim)."""
        return f"{self.volume_name(trim)}-snap{number}"

    def endpoint_name(self, service: str) -> str:
        return f"{self.name_prefix}-{service}"
