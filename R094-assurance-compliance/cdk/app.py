# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""CDK app for the R094 sample resources. `cdk deploy -c fix=true` applies the one fix."""

import os
from typing import Final

from aws_cdk import App, Environment
from gaps_stack import GapsStack

DEFAULT_STACK_NAME: Final[str] = "r094-assurance-gaps"
DEFAULT_PREFIX: Final[str] = "r094"
STACK_NAME: Final[str] = os.environ.get("R094_STACK_NAME", DEFAULT_STACK_NAME)
PREFIX: Final[str] = os.environ.get("R094_PREFIX", DEFAULT_PREFIX)

app = App()
fix = str(app.node.try_get_context("fix") or "false").lower() == "true"
GapsStack(
    app,
    STACK_NAME,
    prefix=PREFIX,
    fix=fix,
    env=Environment(region=os.environ.get("CDK_DEFAULT_REGION")),
)
app.synth()
