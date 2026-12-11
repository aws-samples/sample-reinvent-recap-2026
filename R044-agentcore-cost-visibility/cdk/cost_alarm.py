# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""One SNS topic and one CloudWatch alarm on AgentCore's published estimated cost."""

from __future__ import annotations

from typing import Final

import aws_cdk as cdk
from aws_cdk import aws_cloudwatch as cloudwatch
from aws_cdk import aws_cloudwatch_actions as actions
from aws_cdk import aws_iam as iam
from aws_cdk import aws_sns as sns
from constructs import Construct

# Doc "Publish cost as CloudWatch metrics" (fetched 2026-12-08).
COST_NAMESPACE: Final[str] = "AgentCore/CostGovernance"
COST_TOTAL_METRIC: Final[str] = "EstimatedCostTotal"
CURRENCY: Final[str] = "USD"


class CostAlarmStack(cdk.Stack):
    def __init__(
        self,
        scope: Construct,
        construct_id: str,
        *,
        alarm_name: str,
        threshold_usd: float,
        env: cdk.Environment,
    ) -> None:
        super().__init__(scope, construct_id, env=env)

        # No SSE on purpose: CloudWatch alarms cannot publish to a topic encrypted with
        # alias/aws/sns. A production copy needs a customer managed key whose key policy lets
        # cloudwatch.amazonaws.com call kms:Decrypt and kms:GenerateDataKey*.
        topic = sns.Topic(self, "CostTopic", topic_name=f"{alarm_name}-topic", enforce_ssl=True)
        # An explicit policy replaces SNS's default one, whose principal is "*". Only CloudWatch,
        # only for alarms named like ours in this account and Region, may publish.
        topic.add_to_resource_policy(
            iam.PolicyStatement(
                sid="CloudWatchAlarmsOnly",
                principals=[iam.ServicePrincipal("cloudwatch.amazonaws.com")],
                actions=["sns:Publish"],
                resources=[topic.topic_arn],
                conditions={
                    "StringEquals": {"aws:SourceAccount": self.account},
                    "ArnLike": {
                        "aws:SourceArn": f"arn:aws:cloudwatch:{self.region}:{self.account}"
                        f":alarm:{alarm_name}*"
                    },
                },
            )
        )

        metric = cloudwatch.Metric(
            namespace=COST_NAMESPACE,
            metric_name=COST_TOTAL_METRIC,
            dimensions_map={"Currency": CURRENCY},
            statistic="Sum",
            period=cdk.Duration.minutes(5),
        )
        alarm = cloudwatch.Alarm(
            self,
            "CostAlarm",
            alarm_name=alarm_name,
            alarm_description=(
                "R044 demo: estimated AgentCore cost in this account and Region over 5 minutes. "
                "An estimate at public list prices, not an invoice."
            ),
            metric=metric,
            threshold=threshold_usd,
            evaluation_periods=1,
            comparison_operator=cloudwatch.ComparisonOperator.GREATER_THAN_THRESHOLD,
            # MISSING: with the console cost toggle off the alarm shows INSUFFICIENT_DATA, not OK.
            treat_missing_data=cloudwatch.TreatMissingData.MISSING,
        )
        alarm.add_alarm_action(actions.SnsAction(topic))

        cdk.CfnOutput(self, "AlarmName", value=alarm.alarm_name)
        cdk.CfnOutput(self, "TopicArn", value=topic.topic_arn)
