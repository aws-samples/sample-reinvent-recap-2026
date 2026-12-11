# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from __future__ import annotations

import pytest
from aws_cdk import App
from aws_cdk.assertions import Match, Template
from stacks import BaselineProps, BaselineStack, DataProps, DataStack, base_rpu, split_ids


def test_bucket_is_private_and_table_points_at_it() -> None:
    template = Template.from_stack(
        DataStack(App(), "r036-data", DataProps("r036_db", "contracts", "contracts"))
    )
    template.has_resource_properties(
        "AWS::S3::Bucket",
        {
            "PublicAccessBlockConfiguration": {
                "BlockPublicAcls": True,
                "BlockPublicPolicy": True,
                "IgnorePublicAcls": True,
                "RestrictPublicBuckets": True,
            }
        },
    )
    template.has_resource_properties(
        "AWS::Glue::Table",
        {"TableInput": Match.object_like({"Name": "contracts", "TableType": "EXTERNAL_TABLE"})},
    )
    template.resource_count_is("AWS::S3::Bucket", 2)
    template.has_resource_properties(
        "AWS::S3::Bucket",
        {
            "LoggingConfiguration": {
                "DestinationBucketName": Match.any_value(),
                "LogFilePrefix": "data-bucket/",
            }
        },
    )
    # No custom resources, so no Lambda and no IAM role in the stack.
    template.resource_count_is("AWS::Lambda::Function", 0)
    template.resource_count_is("AWS::IAM::Role", 0)


def test_workgroup_is_not_public() -> None:
    props = BaselineProps(
        "r036-classic-ns", "r036-classic-wg", 4, "r036admin", ("subnet-a", "subnet-b"), ("sg-1",)
    )
    template = Template.from_stack(BaselineStack(App(), "r036-baseline", props))
    template.has_resource_properties(
        "AWS::RedshiftServerless::Workgroup",
        {"WorkgroupName": "r036-classic-wg", "BaseCapacity": 4, "PubliclyAccessible": False},
    )
    template.resource_count_is("AWS::EC2::SecurityGroup", 0)
    template.has_resource_properties(
        "AWS::RedshiftServerless::Namespace",
        {"ManageAdminPassword": True, "AdminUsername": "r036admin"},
    )


def test_buckets_require_tls_12_and_access_logs_expire() -> None:
    template = Template.from_stack(
        DataStack(App(), "r036-data", DataProps("r036_db", "contracts", "contracts"))
    )
    tls = Match.object_like(
        {"Condition": {"NumericLessThan": {"s3:TlsVersion": 1.2}}, "Effect": "Deny"}
    )
    policies = template.find_resources(
        "AWS::S3::BucketPolicy",
        {"Properties": {"PolicyDocument": {"Statement": Match.array_with([tls])}}},
    )
    assert len(policies) == 2
    template.has_resource_properties(
        "AWS::S3::Bucket",
        {
            "LifecycleConfiguration": {
                "Rules": [Match.object_like({"ExpirationInDays": 7, "Status": "Enabled"})]
            }
        },
    )


@pytest.mark.parametrize("raw", ["4", "8", "1024"])
def test_base_rpu_accepts_range(raw: str) -> None:
    assert base_rpu(raw) == int(raw)


@pytest.mark.parametrize("raw", ["0", "3", "1025", "10000", "-4", "4.5", "", "a"])
def test_base_rpu_rejects_out_of_range(raw: str) -> None:
    with pytest.raises(ValueError, match="base_rpu"):
        base_rpu(raw)


def test_split_ids() -> None:
    assert split_ids("subnet-a,subnet-b subnet-c") == ("subnet-a", "subnet-b", "subnet-c")
    assert split_ids("") == ()
