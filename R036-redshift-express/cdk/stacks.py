# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Two CDK stacks: the data express reads, and the classic workgroup to compare."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from typing import Final, cast

from aws_cdk import CfnOutput, Duration, RemovalPolicy, Stack
from aws_cdk import aws_glue as glue
from aws_cdk import aws_iam as iam
from aws_cdk import aws_redshiftserverless as rs
from aws_cdk import aws_s3 as s3
from constructs import Construct

PARQUET_INPUT = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat"
PARQUET_OUTPUT = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat"
PARQUET_SERDE = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
ACCESS_LOG_PREFIX: Final[str] = "data-bucket/"
ACCESS_LOG_DAYS: Final[int] = 7
MIN_TLS_VERSION: Final[float] = 1.2
MIN_BASE_RPU: Final[int] = 4
MAX_BASE_RPU: Final[int] = 1024
COLUMNS: tuple[tuple[str, str], ...] = (
    ("contract_id", "bigint"),
    ("monster", "string"),
    ("region", "string"),
    ("bounty_crowns", "double"),
)


@dataclass(frozen=True, slots=True)
class DataProps:
    glue_database: str
    glue_table: str
    data_prefix: str


@dataclass(frozen=True, slots=True)
class BaselineProps:
    namespace: str
    workgroup: str
    base_rpu: int
    admin_username: str
    subnet_ids: tuple[str, ...]
    security_group_ids: tuple[str, ...]


class DataStack(Stack):
    """Private S3 bucket for the Parquet file, plus the Glue database and table that describe it."""

    def __init__(self, scope: Construct, stack_id: str, props: DataProps) -> None:
        super().__init__(scope, stack_id)
        # No autoDeleteObjects: it would add a Lambda and a role. teardown.sh empties both buckets.
        access_logs = s3.Bucket(
            self,
            "AccessLogs",
            block_public_access=s3.BlockPublicAccess.BLOCK_ALL,
            encryption=s3.BucketEncryption.S3_MANAGED,
            enforce_ssl=True,
            minimum_tls_version=MIN_TLS_VERSION,
            object_ownership=s3.ObjectOwnership.BUCKET_OWNER_ENFORCED,
            lifecycle_rules=[s3.LifecycleRule(expiration=Duration.days(ACCESS_LOG_DAYS))],
            removal_policy=RemovalPolicy.DESTROY,
        )
        bucket = s3.Bucket(
            self,
            "Bucket",
            block_public_access=s3.BlockPublicAccess.BLOCK_ALL,
            encryption=s3.BucketEncryption.S3_MANAGED,
            enforce_ssl=True,
            minimum_tls_version=MIN_TLS_VERSION,
            object_ownership=s3.ObjectOwnership.BUCKET_OWNER_ENFORCED,
            removal_policy=RemovalPolicy.DESTROY,
        )
        # Server access logging through a bucket policy (no ACLs), from this one bucket only.
        cast(
            s3.CfnBucket, bucket.node.default_child
        ).logging_configuration = s3.CfnBucket.LoggingConfigurationProperty(
            destination_bucket_name=access_logs.bucket_name, log_file_prefix=ACCESS_LOG_PREFIX
        )
        access_logs.add_to_resource_policy(
            iam.PolicyStatement(
                sid="S3ServerAccessLogs",
                principals=[iam.ServicePrincipal("logging.s3.amazonaws.com")],
                actions=["s3:PutObject"],
                resources=[access_logs.arn_for_objects(f"{ACCESS_LOG_PREFIX}*")],
                conditions={
                    "ArnLike": {"aws:SourceArn": bucket.bucket_arn},
                    "StringEquals": {"aws:SourceAccount": self.account},
                },
            )
        )
        database = glue.CfnDatabase(
            self,
            "Database",
            catalog_id=self.account,
            database_input=glue.CfnDatabase.DatabaseInputProperty(
                name=props.glue_database, description="R036 demo: monster contracts"
            ),
        )
        table = glue.CfnTable(
            self,
            "Table",
            catalog_id=self.account,
            database_name=props.glue_database,
            table_input=glue.CfnTable.TableInputProperty(
                name=props.glue_table,
                table_type="EXTERNAL_TABLE",
                parameters={"classification": "parquet", "EXTERNAL": "TRUE"},
                storage_descriptor=glue.CfnTable.StorageDescriptorProperty(
                    location=f"s3://{bucket.bucket_name}/{props.data_prefix}/",
                    input_format=PARQUET_INPUT,
                    output_format=PARQUET_OUTPUT,
                    serde_info=glue.CfnTable.SerdeInfoProperty(serialization_library=PARQUET_SERDE),
                    columns=[glue.CfnTable.ColumnProperty(name=n, type=t) for n, t in COLUMNS],
                ),
            ),
        )
        table.add_resource_dependency(database)
        CfnOutput(self, "BucketName", value=bucket.bucket_name)
        CfnOutput(self, "AccessLogBucketName", value=access_logs.bucket_name)


class BaselineStack(Stack):
    """The classic path: namespace + 4 RPU workgroup in the default VPC, not publicly accessible."""

    def __init__(self, scope: Construct, stack_id: str, props: BaselineProps) -> None:
        super().__init__(scope, stack_id)
        # Redshift creates and owns a Secrets Manager secret for the admin password and deletes
        # it with the namespace. The demo needs the admin once: to GRANT the IAM user access to
        # awsdatacatalog, which a workgroup does not give a new IAM user by default.
        namespace = rs.CfnNamespace(
            self,
            "Namespace",
            namespace_name=props.namespace,
            db_name="dev",
            admin_username=props.admin_username,
            manage_admin_password=True,
        )
        workgroup = rs.CfnWorkgroup(
            self,
            "Workgroup",
            workgroup_name=props.workgroup,
            namespace_name=props.namespace,
            base_capacity=props.base_rpu,
            publicly_accessible=False,
            subnet_ids=list(props.subnet_ids),
            security_group_ids=list(props.security_group_ids),
        )
        workgroup.add_resource_dependency(namespace)


def base_rpu(raw: str) -> int:
    """The base_rpu context value as an int in MIN_BASE_RPU..MAX_BASE_RPU, or ValueError."""
    if not raw.isdecimal():
        raise ValueError(f"base_rpu must be a whole number, got {raw!r}")
    value = int(raw)
    if not MIN_BASE_RPU <= value <= MAX_BASE_RPU:
        raise ValueError(f"base_rpu must be from {MIN_BASE_RPU} to {MAX_BASE_RPU}, got {value}")
    return value


def split_ids(raw: str) -> tuple[str, ...]:
    """'a,b c' -> ('a', 'b', 'c'). Context values arrive as one string."""
    return tuple(part for part in raw.replace(",", " ").split() if part)


def require(values: Sequence[str], what: str) -> None:
    if not values:
        raise ValueError(f"{what} is empty: pass it with -c (setup.sh and run.sh do)")
