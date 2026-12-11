# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Demo settings and the names of every resource the demo creates."""

from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Final

DEMO_TAG_KEY: Final[str] = "demo"
DEMO_TAG_VALUE: Final[str] = "R061"
SSM_POLICY_ARN: Final[str] = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
AMI_PARAMETER: Final[str] = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
INTERFACE_ENDPOINTS: Final[tuple[str, ...]] = ("ssm", "ssmmessages", "ec2messages")
# Amazon Linux 2023 package repositories live in this S3 bucket; dnf reaches it through
# the S3 gateway endpoint (repost.aws knowledge-center/ec2-al1-al2-update-yum-without-internet).
AL2023_REPO_BUCKET: Final[str] = "al2023-repos-{region}-de612dc2"
REGIONS: Final[tuple[str, ...]] = ("us-west-2", "us-east-1")  # X9g launch Regions
# The demo builds its own VPC: no internet gateway, no NAT, nothing shared with the reader's VPCs.
VPC_CIDR: Final[str] = "10.61.0.0/24"
SUBNET_CIDR: Final[str] = "10.61.0.0/26"

_PREFIX_RE: Final = re.compile(r"^r061[a-z0-9-]*$")
_TYPE_RE: Final = re.compile(r"^[a-z][a-z0-9]*\.[a-z0-9-]+$")


class ConfigError(ValueError):
    """A config value is out of range."""


@dataclass(frozen=True, slots=True)
class Config:
    """Resolved settings: config.yaml values passed in by lib.sh, else these defaults."""

    region: str = "us-west-2"
    availability_zone: str = "auto"
    new_type: str = "x9g.medium"
    old_type: str = "x8g.medium"
    name_prefix: str = "r061"
    stream_elements: int = 100_000_000
    max_lifetime_minutes: int = 60

    def __post_init__(self) -> None:
        if self.region not in REGIONS:
            raise ConfigError(f"region must be one of {', '.join(REGIONS)} (X9g launch Regions)")
        if self.availability_zone != "auto" and not self.availability_zone.startswith(self.region):
            raise ConfigError("availability_zone must be 'auto' or an AZ in region")
        for t in (self.new_type, self.old_type):
            if not _TYPE_RE.match(t):
                raise ConfigError(f"not an instance type: {t!r}")
        if self.new_type == self.old_type:
            raise ConfigError("new_type and old_type must differ")
        if not _PREFIX_RE.match(self.name_prefix):
            raise ConfigError(f"name_prefix must start with r061 (got {self.name_prefix!r})")
        # 3 arrays of 8-byte doubles; at 100 M that is 2.4 GB, far past any L3 cache and
        # well inside the 16 GiB of a medium size.
        if not 10_000_000 <= self.stream_elements <= 400_000_000:
            raise ConfigError("stream_elements must be 10 M..400 M (3 arrays of doubles)")
        if not 20 <= self.max_lifetime_minutes <= 180:
            raise ConfigError("max_lifetime_minutes must be 20..180")

    @property
    def role_name(self) -> str:
        return f"{self.name_prefix}-ssm-role"

    @property
    def profile_name(self) -> str:
        return f"{self.name_prefix}-ssm-profile"

    @property
    def sg_name(self) -> str:
        """Instance group: no inbound rule at all."""
        return f"{self.name_prefix}-sg"

    @property
    def endpoint_sg_name(self) -> str:
        """Endpoint group: tcp 443 in, from the instance group only."""
        return f"{self.name_prefix}-endpoints-sg"

    @property
    def vpc_name(self) -> str:
        return f"{self.name_prefix}-vpc"

    @property
    def subnet_name(self) -> str:
        return f"{self.name_prefix}-subnet"

    @property
    def route_table_name(self) -> str:
        return f"{self.name_prefix}-rt"

    @property
    def repo_bucket(self) -> str:
        return AL2023_REPO_BUCKET.format(region=self.region)

    def instance_name(self, instance_type: str) -> str:
        """Name tag, for example r061-x9g-medium."""
        return f"{self.name_prefix}-{instance_type.replace('.', '-')}"

    def endpoint_name(self, service: str) -> str:
        return f"{self.name_prefix}-{service}"
