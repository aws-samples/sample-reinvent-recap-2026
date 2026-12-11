# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The governed agent's backend: a Lambda refund tool behind an AgentCore gateway with a policy
engine and CloudWatch Logs application-log delivery, the three things Greenlight's setup page needs.
"""

from __future__ import annotations

from pathlib import Path
from typing import Final

import aws_cdk as cdk
from aws_cdk import aws_bedrockagentcore as agentcore
from aws_cdk import aws_iam as iam
from aws_cdk import aws_lambda as lambda_
from aws_cdk import aws_logs as logs
from cdk_nag import NagPackSuppression, NagSuppressions, RegexAppliesTo
from constructs import Construct

HANDLER_FILE: Final[Path] = Path(__file__).resolve().parent.parent / "lambda" / "handler.py"
TARGET_NAME: Final[str] = "r048-refunds"
TOOL_NAME: Final[str] = "issue_refund"

REFUND_TOOL = agentcore.CfnGatewayTarget.ToolDefinitionProperty(
    name=TOOL_NAME,
    description="Issue a refund in USD for an order. approved_by names the approving manager.",
    input_schema=agentcore.CfnGatewayTarget.SchemaDefinitionProperty(
        type="object",
        properties={
            "amount": agentcore.CfnGatewayTarget.SchemaDefinitionProperty(
                type="number", description="Refund amount in USD"
            ),
            "order_id": agentcore.CfnGatewayTarget.SchemaDefinitionProperty(
                type="string", description="The order to refund"
            ),
            "approved_by": agentcore.CfnGatewayTarget.SchemaDefinitionProperty(
                type="string", description="The manager who approved the refund, if any"
            ),
        },
        required=["amount", "order_id"],
    ),
)


class RefundGatewayStack(cdk.Stack):
    def __init__(
        self, scope: Construct, cid: str, *, prefix: str, env: cdk.Environment | None = None
    ) -> None:
        super().__init__(scope, cid, env=env)
        gateway_name = f"{prefix}-refund-gateway"
        engine_name = f"{prefix}_refund_engine"  # engine names allow letters, digits and _
        function_name = f"{prefix}-issue-refund"

        fn_logs = logs.LogGroup(
            self,
            "ToolLogs",
            log_group_name=f"/aws/lambda/{function_name}",
            retention=logs.RetentionDays.ONE_DAY,
            removal_policy=cdk.RemovalPolicy.DESTROY,
        )
        # Explicit role instead of AWSLambdaBasicExecutionRole: write to this one log group only.
        fn_role = iam.Role(
            self, "IssueRefundRole", assumed_by=iam.ServicePrincipal("lambda.amazonaws.com")
        )
        fn_logs.grant_write(fn_role)
        fn = lambda_.Function(
            self,
            "IssueRefund",
            function_name=function_name,
            role=fn_role,
            runtime=lambda_.Runtime.PYTHON_3_15,
            architecture=lambda_.Architecture.ARM_64,
            handler="index.handler",
            code=lambda_.Code.from_inline(HANDLER_FILE.read_text()),
            timeout=cdk.Duration.seconds(10),
            memory_size=128,
            log_group=fn_logs,
        )

        engine = agentcore.CfnPolicyEngine(
            self,
            "PolicyEngine",
            name=engine_name,
            description="Holds the refund policies that AWS Greenlight writes and you approve",
        )

        def arn(resource: str, name: str) -> str:
            return self.format_arn(
                service="bedrock-agentcore",
                resource=resource,
                resource_name=name,
                arn_format=cdk.ArnFormat.SLASH_RESOURCE_NAME,
            )

        # Gateway IDs are "<name>-<suffix>", so "<name>-*" scopes to this gateway before it exists.
        gateway_arns = arn("gateway", f"{gateway_name}-*")
        role = iam.Role(
            self,
            "GatewayRole",
            role_name=f"{prefix}-gateway-role",
            assumed_by=iam.ServicePrincipal(
                "bedrock-agentcore.amazonaws.com",
                conditions={
                    "StringEquals": {"aws:SourceAccount": self.account},
                    "ArnLike": {
                        "aws:SourceArn": f"arn:{self.partition}:bedrock-agentcore:"
                        f"{self.region}:{self.account}:gateway/{gateway_name}-*"
                    },
                },
            ),
        )
        # A customer managed policy, not an inline one (cfn-guard IAM_NO_INLINE_POLICY_CHECK).
        # The gateway depends on it below, so the permissions exist before the engine attaches.
        gateway_policy = iam.ManagedPolicy(
            self,
            "GatewayPolicy",
            managed_policy_name=f"{prefix}-gateway-policy",
            roles=[role],
            statements=[
                iam.PolicyStatement(
                    sid="InvokeRefundTool",
                    actions=["lambda:InvokeFunction"],
                    resources=[fn.function_arn],
                ),
                iam.PolicyStatement(
                    sid="PolicyEngineConfiguration",
                    actions=["bedrock-agentcore:GetPolicyEngine"],
                    resources=[engine.attr_policy_engine_arn],
                ),
                iam.PolicyStatement(
                    sid="PolicyEngineAuthorization",
                    actions=[
                        "bedrock-agentcore:AuthorizeAction",
                        "bedrock-agentcore:PartiallyAuthorizeActions",
                    ],
                    resources=[engine.attr_policy_engine_arn, gateway_arns],
                ),
                iam.PolicyStatement(
                    sid="PolicySessionWorkloadIdentity",
                    actions=["bedrock-agentcore:GetWorkloadAccessToken"],
                    resources=[
                        arn("workload-identity-directory", "default"),
                        arn(
                            "workload-identity-directory",
                            f"default/workload-identity/{gateway_name}-*",
                        ),
                    ],
                ),
            ],
        )

        gateway = agentcore.CfnGateway(
            self,
            "Gateway",
            name=gateway_name,
            description="R048 refund desk gateway governed by AWS Greenlight",
            role_arn=role.role_arn,
            protocol_type="MCP",
            authorizer_type="AWS_IAM",
            # LOG_ONLY: calls are recorded but nothing is denied until Greenlight switches it.
            policy_engine_configuration=agentcore.CfnGateway.GatewayPolicyEngineConfigurationProperty(
                arn=engine.attr_policy_engine_arn, mode="LOG_ONLY"
            ),
            tags={"demo": "r048-greenlight-agent-rules"},
        )
        gateway.node.add_dependency(role)
        gateway.node.add_dependency(gateway_policy)
        NagSuppressions.add_resource_suppressions(
            gateway_policy,
            [
                NagPackSuppression(
                    id="AwsSolutions-IAM5",
                    reason=(
                        "AgentCore appends a generated suffix to the gateway ID, so the ARN is "
                        f"only known as {gateway_name}-*. The wildcard is limited to this account, "
                        "Region and gateway name."
                    ),
                    applies_to=[
                        RegexAppliesTo(
                            regex=(
                                # Region and account may be tokens such as <AWS::AccountId>.
                                r"/^Resource::arn:<AWS::Partition>:bedrock-agentcore:.+:"
                                r"(gateway|workload-identity-directory\/default\/workload-identity)"
                                rf"\/{gateway_name}-\*$/"
                            )
                        )
                    ],
                )
            ],
        )

        target = agentcore.CfnGatewayTarget(
            self,
            "RefundTarget",
            gateway_identifier=gateway.attr_gateway_identifier,
            name=TARGET_NAME,
            description="Refund desk tools",
            target_configuration=agentcore.CfnGatewayTarget.TargetConfigurationProperty(
                mcp=agentcore.CfnGatewayTarget.McpTargetConfigurationProperty(
                    lambda_=agentcore.CfnGatewayTarget.McpLambdaTargetConfigurationProperty(
                        lambda_arn=fn.function_arn,
                        tool_schema=agentcore.CfnGatewayTarget.ToolSchemaProperty(
                            inline_payload=[REFUND_TOOL]
                        ),
                    )
                )
            ),
            credential_provider_configurations=[
                agentcore.CfnGatewayTarget.CredentialProviderConfigurationProperty(
                    credential_provider_type="GATEWAY_IAM_ROLE"
                )
            ],
        )

        # Application logs: Greenlight learns from these recorded calls.
        log_group_name = (
            f"/aws/vendedlogs/bedrock-agentcore/gateway/APPLICATION_LOGS/{gateway_name}"
        )
        gw_logs = logs.LogGroup(
            self,
            "GatewayLogs",
            log_group_name=log_group_name,
            retention=logs.RetentionDays.ONE_WEEK,
            removal_policy=cdk.RemovalPolicy.DESTROY,
        )
        source = logs.CfnDeliverySource(
            self,
            "GatewayLogSource",
            name=f"{prefix}-gateway-logs-source",
            log_type="APPLICATION_LOGS",
            resource_arn=gateway.attr_gateway_arn,
        )
        destination = logs.CfnDeliveryDestination(
            self,
            "GatewayLogDestination",
            name=f"{prefix}-gateway-logs-destination",
            # The plain log group ARN; LogGroup.log_group_arn ends in ":*".
            destination_resource_arn=self.format_arn(
                service="logs",
                resource="log-group",
                resource_name=gw_logs.log_group_name,
                arn_format=cdk.ArnFormat.COLON_RESOURCE_NAME,
            ),
        )
        delivery = logs.CfnDelivery(
            self,
            "GatewayLogDelivery",
            delivery_source_name=source.name,
            delivery_destination_arn=destination.attr_arn,
        )
        delivery.node.add_dependency(source)

        outputs = {
            "GatewayId": gateway.attr_gateway_identifier,
            "GatewayUrl": gateway.attr_gateway_url,
            "GatewayRoleArn": role.role_arn,
            "PolicyEngineId": engine.attr_policy_engine_id,
            "GatewayLogGroup": log_group_name,
            "ToolName": f"{TARGET_NAME}___{TOOL_NAME}",
            "ToolFunction": fn.function_name,
        }
        for key, value in outputs.items():
            cdk.CfnOutput(self, key, value=value)
        target.node.add_dependency(fn)
