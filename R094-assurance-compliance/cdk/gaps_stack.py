# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Sample resources with three common compliance gaps, and a context flag that fixes one of them.

Gaps (fix=false):
  * S3 bucket with no server access logging and versioning off
  * security group, attached to nothing, that allows SSH (TCP 22) from 10.0.0.0/8
  * SNS topic with no KMS key (no encryption at rest)

fix=true replaces the SSH rule with one HTTPS rule from the VPC's own range. The other two gaps
stay, so the second assessment still has findings: only one closes.
Nothing here is reachable from the internet: the bucket blocks public access and denies non-TLS
requests, the topic denies non-TLS publishes, the VPC has no subnets and no internet gateway, and no
rule uses 0.0.0.0/0 or opens more than one port.
"""

from typing import Final

from aws_cdk import CfnOutput, Environment, RemovalPolicy, Stack, Tags
from aws_cdk import aws_ec2 as ec2
from aws_cdk import aws_iam as iam
from aws_cdk import aws_s3 as s3
from aws_cdk import aws_sns as sns
from cdk_nag import NagPackSuppression, NagSuppressions
from constructs import Construct

VPC_CIDR: Final[str] = "10.94.0.0/16"
BROAD_CIDR: Final[str] = "10.0.0.0/8"
SSH_PORT: Final[int] = 22
FLOW_LOG_PREFIX: Final[str] = "vpc-flow-logs/"


def ingress_rules(fix: bool) -> list[ec2.CfnSecurityGroup.IngressProperty]:
    """The security group's ingress: SSH from a /8 (the gap), or HTTPS from the VPC."""
    if fix:
        return [
            ec2.CfnSecurityGroup.IngressProperty(
                ip_protocol="tcp",
                from_port=443,
                to_port=443,
                cidr_ip=VPC_CIDR,
                description="HTTPS from inside the VPC only",
            )
        ]
    return [
        ec2.CfnSecurityGroup.IngressProperty(
            ip_protocol="tcp",
            from_port=SSH_PORT,
            to_port=SSH_PORT,
            cidr_ip=BROAD_CIDR,
            description="SSH from a /8 (the gap)",
        )
    ]


class GapsStack(Stack):
    """S3 bucket, security group and SNS topic, each with a gap that AWS Assurance can find."""

    def __init__(
        self,
        scope: Construct,
        construct_id: str,
        *,
        prefix: str,
        fix: bool,
        env: Environment | None = None,
    ) -> None:
        super().__init__(
            scope, construct_id, env=env, description="R094 AWS Assurance sample resources"
        )
        Tags.of(self).add("r094-demo", "assurance")

        bucket = s3.Bucket(
            self,
            "Bucket",
            versioned=False,
            block_public_access=s3.BlockPublicAccess.BLOCK_ALL,
            encryption=s3.BucketEncryption.S3_MANAGED,
            enforce_ssl=True,
            removal_policy=RemovalPolicy.DESTROY,
        )

        NagSuppressions.add_resource_suppressions(
            bucket,
            [
                NagPackSuppression(
                    id="AwsSolutions-S1",
                    reason=(
                        "Intentional sample gap: AWS Assurance control LOG-1 must find this bucket "
                        "without server access logging. It blocks public access and denies "
                        "non-TLS requests."
                    ),
                )
            ],
        )

        # EC2 gives the VPC a default security group (all traffic between members, all egress).
        # Nothing here uses it; in a real VPC, empty its rules (restrict_default_security_group).
        vpc = ec2.CfnVPC(self, "Vpc", cidr_block=VPC_CIDR)
        Tags.of(vpc).add("Name", f"{prefix}-vpc")
        sg = ec2.CfnSecurityGroup(
            self,
            "OpenGroup",
            group_description="R094 sample security group, attached to nothing",
            group_name=f"{prefix}-open-sg",
            vpc_id=vpc.ref,
            security_group_ingress=ingress_rules(fix),
            # Without an explicit egress rule, EC2 adds allow-all outbound.
            security_group_egress=[
                ec2.CfnSecurityGroup.EgressProperty(
                    ip_protocol="tcp",
                    from_port=443,
                    to_port=443,
                    cidr_ip=VPC_CIDR,
                    description="HTTPS to inside the VPC only",
                )
            ],
        )

        # VPC flow log to the sample bucket: no extra bucket, role or log group. The VPC has no
        # network interfaces, so nothing is written. Policy from the flow logs S3 permissions doc.
        flow_log_objects = bucket.arn_for_objects(f"{FLOW_LOG_PREFIX}AWSLogs/{self.account}/*")
        source_arn = {"aws:SourceArn": f"arn:{self.partition}:logs:{self.region}:{self.account}:*"}
        bucket.add_to_resource_policy(
            iam.PolicyStatement(
                sid="AWSLogDeliveryWrite",
                principals=[iam.ServicePrincipal("delivery.logs.amazonaws.com")],
                actions=["s3:PutObject"],
                resources=[flow_log_objects],
                conditions={
                    "StringEquals": {
                        "aws:SourceAccount": self.account,
                        "s3:x-amz-acl": "bucket-owner-full-control",
                    },
                    "ArnLike": source_arn,
                },
            )
        )
        bucket.add_to_resource_policy(
            iam.PolicyStatement(
                sid="AWSLogDeliveryAclCheck",
                principals=[iam.ServicePrincipal("delivery.logs.amazonaws.com")],
                actions=["s3:GetBucketAcl"],
                resources=[bucket.bucket_arn],
                conditions={
                    "StringEquals": {"aws:SourceAccount": self.account},
                    "ArnLike": source_arn,
                },
            )
        )
        flow_log = ec2.CfnFlowLog(
            self,
            "VpcFlowLog",
            resource_id=vpc.ref,
            resource_type="VPC",
            traffic_type="ALL",
            log_destination_type="s3",
            log_destination=f"{bucket.bucket_arn}/{FLOW_LOG_PREFIX}",
        )
        # The bucket policy must exist before EC2 validates the destination.
        if bucket.policy is not None:
            flow_log.node.add_dependency(bucket.policy)

        topic = sns.Topic(self, "Topic", topic_name=f"{prefix}-alerts", enforce_ssl=True)

        CfnOutput(self, "BucketName", value=bucket.bucket_name)
        CfnOutput(self, "SecurityGroupId", value=sg.attr_group_id)
        CfnOutput(self, "TopicArn", value=topic.topic_arn)
        CfnOutput(self, "Fixed", value=str(fix).lower())
