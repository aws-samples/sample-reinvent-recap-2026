# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Synthesize the stack offline and check what Greenlight's setup page requires of the gateway."""

from __future__ import annotations

import aws_cdk as cdk
from aws_cdk.assertions import Annotations, Match, Template
from cdk_nag import AwsSolutionsChecks
from refund_gateway import RefundGatewayStack

ENV = cdk.Environment(region="us-west-2")  # account stays a token, so no account ID appears


def _template() -> Template:
    return Template.from_stack(RefundGatewayStack(cdk.App(), "t", prefix="r048", env=ENV))


def test_gateway_has_policy_engine_iam_auth_and_mcp() -> None:
    t = _template()
    t.has_resource_properties(
        "AWS::BedrockAgentCore::Gateway",
        {
            "Name": "r048-refund-gateway",
            "AuthorizerType": "AWS_IAM",
            "ProtocolType": "MCP",
            "PolicyEngineConfiguration": {"Mode": "LOG_ONLY", "Arn": Match.any_value()},
        },
    )
    t.has_resource_properties("AWS::BedrockAgentCore::PolicyEngine", {"Name": "r048_refund_engine"})


def test_refund_tool_schema() -> None:
    target = next(iter(_template().find_resources("AWS::BedrockAgentCore::GatewayTarget").values()))
    props = target["Properties"]
    assert props["Name"] == "r048-refunds"
    tool = props["TargetConfiguration"]["Mcp"]["Lambda"]["ToolSchema"]["InlinePayload"][0]
    assert tool["Name"] == "issue_refund"
    assert set(tool["InputSchema"]["Properties"]) == {"amount", "order_id", "approved_by"}
    assert tool["InputSchema"]["Required"] == ["amount", "order_id"]
    creds = props["CredentialProviderConfigurations"]
    assert creds == [{"CredentialProviderType": "GATEWAY_IAM_ROLE"}]


def test_application_logs_go_to_cloudwatch() -> None:
    t = _template()
    t.has_resource_properties(
        "AWS::Logs::DeliverySource",
        {"LogType": "APPLICATION_LOGS", "ResourceArn": Match.any_value()},
    )
    t.resource_count_is("AWS::Logs::Delivery", 1)
    # CloudWatch log group path, not a secret (detect-secrets flags it as high entropy).
    # pragma: allowlist nextline secret
    name = "/aws/vendedlogs/bedrock-agentcore/gateway/APPLICATION_LOGS/r048-refund-gateway"
    t.has_resource_properties("AWS::Logs::LogGroup", {"LogGroupName": name})


def test_gateway_role_has_the_documented_policy_actions_and_no_wildcard_resource() -> None:
    t = _template()
    gw_roles = [
        r
        for r in t.find_resources("AWS::IAM::Role").values()
        if r["Properties"].get("RoleName") == "r048-gateway-role"
    ]
    assert len(gw_roles) == 1
    props = gw_roles[0]["Properties"]
    trust = props["AssumeRolePolicyDocument"]["Statement"][0]
    assert trust["Principal"] == {"Service": "bedrock-agentcore.amazonaws.com"}
    assert set(trust["Condition"]) == {"StringEquals", "ArnLike"}
    # The permissions live in a customer managed policy, not inline on the role.
    assert "Policies" not in props
    policies = [
        p
        for p in t.find_resources("AWS::IAM::ManagedPolicy").values()
        if p["Properties"].get("ManagedPolicyName") == "r048-gateway-policy"
    ]
    assert len(policies) == 1
    assert len(policies[0]["Properties"]["Roles"]) == 1
    statements = policies[0]["Properties"]["PolicyDocument"]["Statement"]
    actions = {
        a
        for s in statements
        for a in ([s["Action"]] if isinstance(s["Action"], str) else s["Action"])
    }
    assert {
        "bedrock-agentcore:GetPolicyEngine",
        "bedrock-agentcore:AuthorizeAction",
        "bedrock-agentcore:PartiallyAuthorizeActions",
        "bedrock-agentcore:GetWorkloadAccessToken",
        "lambda:InvokeFunction",
    } == actions
    assert all(s.get("Resource") != "*" for s in statements)


def test_gateway_waits_for_its_policy() -> None:
    gateway = next(iter(_template().find_resources("AWS::BedrockAgentCore::Gateway").values()))
    assert any("GatewayPolicy" in dep for dep in gateway["DependsOn"])


def test_no_public_function_url() -> None:
    _template().resource_count_is("AWS::Lambda::Url", 0)


def test_cdk_nag_aws_solutions_has_no_unsuppressed_findings() -> None:
    stack = RefundGatewayStack(cdk.App(), "t", prefix="r048", env=ENV)
    cdk.Aspects.of(stack).add(AwsSolutionsChecks())
    annotations = Annotations.from_stack(stack)
    pattern = Match.string_like_regexp("AwsSolutions-.*")
    assert annotations.find_error("*", pattern) == []
    assert annotations.find_warning("*", pattern) == []
