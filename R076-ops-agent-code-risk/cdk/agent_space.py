# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Agent space stack: agent space, its two IAM roles, the operator app and the AWS association.

Follows Part 1 of "Getting started with AWS Ops Agent using AWS CDK" and
github.com/aws-samples/sample-aws-devops-agent-cdk (lib/devops-agent-stack.ts), with r076- names.
"""

from __future__ import annotations

from aws_cdk import CfnOutput, Environment, Stack
from aws_cdk import aws_devopsagent as devopsagent
from aws_cdk import aws_iam as iam
from cdk_nag import NagPackSuppression, NagSuppressions
from constructs import Construct

SERVICE_PRINCIPAL = "aidevops.amazonaws.com"


class AgentSpaceStack(Stack):
    def __init__(
        self, scope: Construct, cid: str, *, space_name: str, env: Environment | None = None
    ) -> None:
        super().__init__(scope, cid, env=env)
        # Confused-deputy guard: only agent spaces in this account and Region may assume the roles.
        # agentspace/* because the roles exist before the space, so its exact ARN is not known yet.
        # If the association rejects the wildcard, deploy the space first and narrow this after.
        conditions = {
            "StringEquals": {"aws:SourceAccount": self.account},
            "ArnLike": {
                "aws:SourceArn": f"arn:aws:aidevops:{self.region}:{self.account}:agentspace/*"
            },
        }
        agent_role = iam.Role(
            self,
            "AgentSpaceRole",
            role_name=f"{space_name}-agent-role",
            assumed_by=iam.ServicePrincipal(SERVICE_PRINCIPAL, conditions=conditions),
            managed_policies=[
                iam.ManagedPolicy.from_aws_managed_policy_name("AIDevOpsAgentAccessPolicy")
            ],
            inline_policies={
                "AllowCreateResourceExplorerSlr": iam.PolicyDocument(
                    statements=[
                        iam.PolicyStatement(
                            actions=["iam:CreateServiceLinkedRole"],
                            resources=[
                                f"arn:aws:iam::{self.account}:role/aws-service-role/"
                                "resource-explorer-2.amazonaws.com/AWSServiceRoleForResourceExplorer"
                            ],
                        )
                    ]
                )
            },
        )
        operator_role = iam.Role(
            self,
            "OperatorRole",
            role_name=f"{space_name}-operator-role",
            assumed_by=iam.ServicePrincipal(SERVICE_PRINCIPAL, conditions=conditions),
            managed_policies=[
                iam.ManagedPolicy.from_aws_managed_policy_name("AIDevOpsOperatorAppAccessPolicy")
            ],
        )
        # The operator app also tags its session, so the trust statement needs sts:TagSession.
        trust = operator_role.assume_role_policy
        if trust is None:
            raise RuntimeError("iam.Role always has a trust policy")
        trust.add_statements(
            iam.PolicyStatement(
                actions=["sts:TagSession"],
                principals=[iam.ServicePrincipal(SERVICE_PRINCIPAL)],
                conditions=conditions,
            )
        )
        space = devopsagent.CfnAgentSpace(
            self,
            "AgentSpace",
            name=space_name,
            description="R076 demo: code change risk analysis on a sample pull request",
            operator_app=devopsagent.CfnAgentSpace.OperatorAppProperty(
                iam=devopsagent.CfnAgentSpace.IamAuthConfigurationProperty(
                    operator_app_role_arn=operator_role.role_arn
                )
            ),
        )
        assoc = devopsagent.CfnAssociation(
            self,
            "AwsAssociation",
            agent_space_id=space.attr_agent_space_id,
            service_id="aws",
            configuration=devopsagent.CfnAssociation.ServiceConfigurationProperty(
                aws=devopsagent.CfnAssociation.AWSConfigurationProperty(
                    account_id=self.account,
                    account_type="monitor",
                    assumable_role_arn=agent_role.role_arn,
                )
            ),
        )
        assoc.node.add_dependency(agent_role)
        for role, policy in (
            (agent_role, "AIDevOpsAgentAccessPolicy"),
            (operator_role, "AIDevOpsOperatorAppAccessPolicy"),
        ):
            NagSuppressions.add_resource_suppressions(
                role,
                [
                    NagPackSuppression(
                        id="AwsSolutions-IAM4",
                        reason=(
                            f"{policy} is the AWS managed policy the Ops Agent CDK guide attaches "
                            "to this role; AWS maintains it as the service adds capabilities. The "
                            "role trusts only aidevops.amazonaws.com from this account and Region."
                        ),
                        applies_to=[f"Policy::arn:<AWS::Partition>:iam::aws:policy/{policy}"],
                    )
                ],
            )
        CfnOutput(self, "AgentSpaceId", value=space.attr_agent_space_id)
        CfnOutput(self, "AgentSpaceArn", value=space.attr_arn)
        CfnOutput(self, "AssociationId", value=assoc.attr_association_id)
