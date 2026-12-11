# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The custom framework the demo publishes: one control group, three automated-scan controls.

A custom framework keeps the bill small and the output readable. Pricing is per control assessed
(1 APU = 1 control x 1 assessment x 100 resources), so three controls over three resources is the
smallest scope that still covers the three sample gaps. A managed framework such as NIST 800-53 has
hundreds of controls. Control intent names come from the AWS Assurance control intents reference.
"""

from dataclasses import dataclass
from typing import Final


@dataclass(frozen=True, slots=True)
class Control:
    """One leaf control with one requirement and the control intent that makes it scannable."""

    control_id: str
    title: str
    description: str
    requirement: str
    intent: str
    order: int

    @property
    def requirement_id(self) -> str:
        """The ID AWS Assurance stores: `<controlId>-R<n>`."""
        return f"{self.control_id}-R1"


GROUP_ID: Final[str] = "R094"
GROUP_TITLE: Final[str] = "R094 sample guardrails"

CONTROLS: Final[tuple[Control, ...]] = (
    Control(
        control_id="NET-1",
        title="No security group allows SSH",
        description="Security groups allow only the protocols and ports a workload needs.",
        requirement=(
            "Security groups have no inbound rule that allows SSH (TCP port 22), "
            "from any source range."
        ),
        intent="networkIngressConfiguration",
        order=1,
    ),
    Control(
        control_id="LOG-1",
        title="S3 buckets record who accessed them",
        description="Every S3 bucket keeps an access trail for audits.",
        requirement="S3 buckets have server access logging enabled.",
        intent="auditLoggingConfiguration",
        order=2,
    ),
    Control(
        control_id="ENC-1",
        title="SNS topics are encrypted at rest",
        description="Messages stored by SNS are encrypted with an AWS KMS key.",
        requirement="SNS topics have server-side encryption enabled with an AWS KMS key.",
        intent="storageEncryptionConfiguration",
        order=3,
    ),
)

FIXED_CONTROL_ID: Final[str] = "NET-1"
