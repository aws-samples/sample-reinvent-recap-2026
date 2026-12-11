# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""CDK app for the agent space. Settings come from the environment that run.sh exports."""

from __future__ import annotations

import os
from typing import Final

import aws_cdk as cdk
from agent_space import AgentSpaceStack

DEFAULT_SPACE_NAME: Final[str] = "r076-ops-agent-space"
SPACE_NAME: Final[str] = os.environ.get("R076_AGENT_SPACE_NAME", DEFAULT_SPACE_NAME)

app = cdk.App()
AgentSpaceStack(
    app,
    SPACE_NAME,
    space_name=SPACE_NAME,
    env=cdk.Environment(
        account=os.environ.get("CDK_DEFAULT_ACCOUNT"), region=os.environ.get("CDK_DEFAULT_REGION")
    ),
)
cdk.Tags.of(app).add("demo", "r076-ops-agent-code-risk")
app.synth()
