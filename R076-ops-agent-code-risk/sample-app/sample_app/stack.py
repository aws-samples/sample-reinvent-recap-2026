# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The potion shop: one Lambda that reads one DynamoDB table, with an error alarm."""

from __future__ import annotations

from pathlib import Path

from aws_cdk import Duration, Environment, RemovalPolicy, Stack
from aws_cdk import aws_cloudwatch as cloudwatch
from aws_cdk import aws_dynamodb as dynamodb
from aws_cdk import aws_iam as iam
from aws_cdk import aws_lambda as lambda_
from aws_cdk import aws_logs as logs
from constructs import Construct

LAMBDA_DIR = Path(__file__).resolve().parent.parent / "lambda"


class PotionShopStack(Stack):
    def __init__(
        self, scope: Construct, cid: str, *, prefix: str, env: Environment | None = None
    ) -> None:
        super().__init__(scope, cid, env=env)

        table = dynamodb.Table(
            self,
            "Potions",
            table_name=f"{prefix}-potions",
            partition_key=dynamodb.Attribute(name="id", type=dynamodb.AttributeType.STRING),
            billing_mode=dynamodb.BillingMode.PAY_PER_REQUEST,
            point_in_time_recovery_specification=dynamodb.PointInTimeRecoverySpecification(
                point_in_time_recovery_enabled=True
            ),
            removal_policy=RemovalPolicy.DESTROY,
        )

        fn_logs = logs.LogGroup(
            self,
            "GetPotionLogs",
            log_group_name=f"/aws/lambda/{prefix}-get-potion",
            retention=logs.RetentionDays.ONE_DAY,
            removal_policy=RemovalPolicy.DESTROY,
        )
        # Explicit role instead of AWSLambdaBasicExecutionRole: write to this one log group only.
        fn_role = iam.Role(
            self, "GetPotionRole", assumed_by=iam.ServicePrincipal("lambda.amazonaws.com")
        )
        fn_logs.grant_write(fn_role)

        fn = lambda_.Function(
            self,
            "GetPotion",
            function_name=f"{prefix}-get-potion",
            role=fn_role,
            runtime=lambda_.Runtime.PYTHON_3_15,
            handler="handler.handler",
            code=lambda_.Code.from_asset(str(LAMBDA_DIR)),
            timeout=Duration.seconds(5),
            environment={"TABLE_NAME": table.table_name},
            log_group=fn_logs,
        )

        # Least privilege: GetItem and friends on this one table, nothing else.
        table.grant_read_data(fn)

        cloudwatch.Alarm(
            self,
            "GetPotionErrors",
            alarm_name=f"{prefix}-get-potion-errors",
            metric=fn.metric_errors(period=Duration.minutes(1)),
            threshold=1,
            evaluation_periods=1,
            treat_missing_data=cloudwatch.TreatMissingData.NOT_BREACHING,
        )
