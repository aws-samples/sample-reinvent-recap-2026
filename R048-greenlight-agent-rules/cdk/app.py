# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""CDK app for the refund gateway. Settings come from the environment that lib.sh exports."""

from __future__ import annotations

import os
from typing import Final

import aws_cdk as cdk
from refund_gateway import RefundGatewayStack

DEFAULT_PREFIX: Final[str] = "r048"
PREFIX: Final[str] = os.environ.get("NAME_PREFIX", DEFAULT_PREFIX)

app = cdk.App()
RefundGatewayStack(
    app,
    f"{PREFIX}-refund-gateway",
    prefix=PREFIX,
    env=cdk.Environment(
        account=os.environ.get("CDK_DEFAULT_ACCOUNT"), region=os.environ.get("CDK_DEFAULT_REGION")
    ),
)
cdk.Tags.of(app).add("demo", "r048-greenlight-agent-rules")
app.synth()
