# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""CDK app for the potion shop sample. NAME_PREFIX picks the resource names (default r076)."""

from __future__ import annotations

import os
from typing import Final

import aws_cdk as cdk
from sample_app.stack import PotionShopStack

DEFAULT_PREFIX: Final[str] = "r076"
PREFIX: Final[str] = os.environ.get("NAME_PREFIX", DEFAULT_PREFIX)

app = cdk.App()
PotionShopStack(
    app,
    f"{PREFIX}-sample-app",
    prefix=PREFIX,
    env=cdk.Environment(
        account=os.environ.get("CDK_DEFAULT_ACCOUNT"), region=os.environ.get("CDK_DEFAULT_REGION")
    ),
)
cdk.Tags.of(app).add("demo", "r076-ops-agent-code-risk")
app.synth()
