# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
import json

import pytest
from aws_cdk import App, Aspects
from aws_cdk.assertions import Annotations, Match, Template
from cdk_nag import AwsSolutionsChecks
from gaps_stack import BROAD_CIDR, SSH_PORT, GapsStack


def synth(fix: bool) -> Template:
    return Template.from_stack(GapsStack(App(), "r094-assurance-gaps", prefix="r094", fix=fix))


@pytest.fixture(scope="module")
def gaps() -> Template:
    return synth(False)


@pytest.fixture(scope="module")
def fixed() -> Template:
    return synth(True)


def test_bucket_has_the_gaps_and_stays_private(gaps: Template) -> None:
    gaps.has_resource_properties(
        "AWS::S3::Bucket",
        {
            "LoggingConfiguration": Match.absent(),
            "VersioningConfiguration": Match.absent(),
            "PublicAccessBlockConfiguration": {
                "BlockPublicAcls": True,
                "BlockPublicPolicy": True,
                "IgnorePublicAcls": True,
                "RestrictPublicBuckets": True,
            },
        },
    )


def test_topic_has_no_kms_key(gaps: Template) -> None:
    gaps.has_resource_properties("AWS::SNS::Topic", {"KmsMasterKeyId": Match.absent()})


def test_group_allows_ssh_from_a_private_range(gaps: Template) -> None:
    gaps.has_resource_properties(
        "AWS::EC2::SecurityGroup",
        {
            "SecurityGroupIngress": [
                Match.object_like(
                    {
                        "IpProtocol": "tcp",
                        "FromPort": SSH_PORT,
                        "ToPort": SSH_PORT,
                        "CidrIp": BROAD_CIDR,
                    }
                )
            ]
        },
    )


@pytest.mark.parametrize("fix", [False, True])
def test_no_rule_opens_every_port(fix: bool) -> None:
    text = json.dumps(synth(fix).to_json())
    assert '"IpProtocol": "-1"' not in text


@pytest.mark.parametrize("fix", [False, True])
def test_egress_is_https_to_the_vpc_only(fix: bool) -> None:
    synth(fix).has_resource_properties(
        "AWS::EC2::SecurityGroup",
        {
            "SecurityGroupEgress": [
                {
                    "IpProtocol": "tcp",
                    "FromPort": 443,
                    "ToPort": 443,
                    "CidrIp": "10.94.0.0/16",
                    "Description": Match.any_value(),
                }
            ]
        },
    )


def test_vpc_flow_log_goes_to_the_sample_bucket(gaps: Template) -> None:
    gaps.has_resource_properties(
        "AWS::EC2::FlowLog",
        {"ResourceType": "VPC", "TrafficType": "ALL", "LogDestinationType": "s3"},
    )
    gaps.has_resource_properties(
        "AWS::S3::BucketPolicy",
        {
            "PolicyDocument": {
                "Statement": Match.array_with(
                    [
                        Match.object_like(
                            {
                                "Sid": "AWSLogDeliveryWrite",
                                "Principal": {"Service": "delivery.logs.amazonaws.com"},
                            }
                        )
                    ]
                )
            }
        },
    )


def test_topic_denies_publishes_without_tls(gaps: Template) -> None:
    gaps.has_resource_properties(
        "AWS::SNS::TopicPolicy",
        {
            "PolicyDocument": {
                "Statement": Match.array_with(
                    [
                        Match.object_like(
                            {
                                "Effect": "Deny",
                                "Condition": {"Bool": {"aws:SecureTransport": "false"}},
                            }
                        )
                    ]
                )
            }
        },
    )


def test_fix_leaves_only_https_from_the_vpc(fixed: Template) -> None:
    fixed.has_resource_properties(
        "AWS::EC2::SecurityGroup",
        {
            "SecurityGroupIngress": [
                Match.object_like(
                    {"IpProtocol": "tcp", "FromPort": 443, "ToPort": 443, "CidrIp": "10.94.0.0/16"}
                )
            ]
        },
    )


@pytest.mark.parametrize("fix", [False, True])
def test_nothing_is_open_to_the_internet(fix: bool) -> None:
    text = json.dumps(synth(fix).to_json())
    assert "0.0.0.0/0" not in text
    assert "::/0" not in text
    assert "AWS::EC2::InternetGateway" not in text
    assert "AWS::EC2::Subnet" not in text


def test_no_roles_functions_or_log_groups(gaps: Template) -> None:
    for kind in ("AWS::IAM::Role", "AWS::Lambda::Function", "AWS::Logs::LogGroup"):
        gaps.resource_count_is(kind, 0)


@pytest.mark.parametrize("fix", [False, True])
def test_cdk_nag_aws_solutions_has_no_unsuppressed_findings(fix: bool) -> None:
    stack = GapsStack(App(), "r094-assurance-gaps", prefix="r094", fix=fix)
    Aspects.of(stack).add(AwsSolutionsChecks())
    annotations = Annotations.from_stack(stack)
    pattern = Match.string_like_regexp("AwsSolutions-.*")
    assert annotations.find_error("*", pattern) == []
    assert annotations.find_warning("*", pattern) == []
