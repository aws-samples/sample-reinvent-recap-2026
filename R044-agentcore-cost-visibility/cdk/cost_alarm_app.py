# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""CDK app for the R044 cost alarm. Settings come from the environment that lib.sh exports."""

from __future__ import annotations

import os

import aws_cdk as cdk
from cost_alarm import CostAlarmStack

app = cdk.App()
CostAlarmStack(
    app,
    os.environ.get("R044_STACK_NAME", "r044-cost-alarm"),
    alarm_name=os.environ.get("R044_ALARM_NAME", "r044-estimated-agent-cost"),
    threshold_usd=float(os.environ.get("R044_ALARM_THRESHOLD_USD", "0.01")),
    env=cdk.Environment(
        # The CLI sets CDK_DEFAULT_REGION from the profile, so the demo's own Region wins.
        account=os.environ.get("CDK_DEFAULT_ACCOUNT"),
        region=os.environ.get("R044_REGION") or os.environ.get("CDK_DEFAULT_REGION"),
    ),
)
cdk.Tags.of(app).add("project", "r044-agentcore-cost-visibility")
app.synth()
