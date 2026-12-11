# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Create and delete everything the demo needs, with boto3 (no CloudFormation types exist yet).

Order up:   S3 bucket + files -> Glue database + 2 tables -> Athena workgroup -> IAM roles ->
            Glue auto-discovery on -> managed knowledge base + S3 data source ->
            2 AWS Context connections -> Agent Context -> knowledge base sync -> wait for the graph.
Order down: the reverse, then a sweep that proves each resource is gone.
"""

from __future__ import annotations

import json
import time
from collections.abc import Callable, Mapping, Sequence
from functools import partial

from botocore.exceptions import ClientError
from pydantic import BaseModel, ConfigDict

from r049.awsapi import Caller, error_code, items, strings, text
from r049.config import HERE, STATE_FILE, Settings

TAGS = {"demo": "r049"}
# Athena cancels any query in the r049-wg workgroup that scans more than this (its minimum is 10 MB).
# The demo tables are a few KB, so 100 MB leaves room and stops a runaway model-written query.
BYTES_SCANNED_CUTOFF = 100 * 1024 * 1024
NOT_FOUND = frozenset(
    {
        "ResourceNotFoundException",
        "NoSuchEntity",
        "EntityNotFoundException",
        "NoSuchBucket",
        "NotFoundException",
    }
)
# These codes mean "not found" only for the calls that pass them; elsewhere they are real errors.
# Athena answers a missing workgroup with InvalidRequestException; S3 HeadBucket has no body, just 404.
ATHENA_NOT_FOUND = frozenset({"InvalidRequestException"})
HEAD_NOT_FOUND = frozenset({"404"})
NO_EXTRA: frozenset[str] = frozenset()

COLUMNS: dict[str, tuple[tuple[str, str, str], ...]] = {
    "customers": (
        ("customer_id", "string", "Customer key, joins to orders.customer_id"),
        ("customer_name", "string", "Display name"),
        ("city", "string", "Shipping city"),
        ("is_test_account", "boolean", "True for internal test accounts"),
    ),
    "orders": (
        ("order_id", "string", "Order key"),
        ("customer_id", "string", "Customer who placed the order"),
        ("order_date", "date", "Date the order was placed"),
        ("status", "string", "completed, refunded or cancelled"),
        ("gross_amount", "double", "Order total in USD, tax included"),
        ("tax_amount", "double", "Tax part of gross_amount, USD"),
        ("refund_amount", "double", "Amount paid back to the customer, USD"),
    ),
}
TABLE_DESCRIPTIONS = {
    "customers": "One row per customer of Kaer Morhen Potion Supply",
    "orders": "One row per order placed at Kaer Morhen Potion Supply",
}


class State(BaseModel):
    """IDs setup created. Teardown also finds resources by name, so a lost file is not fatal."""

    model_config = ConfigDict(frozen=True)

    agent_context_id: str = ""
    glue_connection_id: str = ""
    kb_connection_id: str = ""
    kb_id: str = ""
    data_source_id: str = ""
    discovery_was: str = ""


def load_state() -> State:
    if STATE_FILE.is_file():
        return State.model_validate_json(STATE_FILE.read_text(encoding="utf-8"))
    return State()


def save_state(state: State) -> None:
    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(state.model_dump_json(indent=2), encoding="utf-8")


def say(msg: str) -> None:
    print(f"   {msg}", flush=True)


def wait_for(
    what: str,
    poll: Callable[[], str],
    done: Sequence[str],
    failed: Sequence[str],
    timeout_s: int,
    every_s: int = 10,
) -> str:
    """Poll until the status is in `done`; raise on `failed` or timeout. Prints a beat every 30 s."""
    start = time.monotonic()
    last_beat = start
    while True:
        status = poll()
        if status in done:
            return status
        if status in failed:
            raise RuntimeError(f"{what} is {status}")
        now = time.monotonic()
        if now - start > timeout_s:
            raise TimeoutError(f"{what} still {status or 'unknown'} after {timeout_s} s")
        if now - last_beat >= 30:
            say(f"still cooking: {what} is {status or 'not visible yet'} ({int(now - start)} s)")
            last_beat = now
        time.sleep(every_s)


def gone(
    aws: Caller, service: str, operation: str, also_not_found: frozenset[str] = NO_EXTRA, **params: object
) -> bool:
    """True when the describe/get call says not found (NOT_FOUND, plus this call's own codes)."""
    try:
        aws.call(service, operation, **params)
    except ClientError as exc:
        if error_code(exc) in NOT_FOUND | also_not_found:
            return True
        raise
    return False


def context_status(aws: Caller, ctx: str) -> str:
    try:
        return text(aws.call("context", "get_agent_context", agentContextId=ctx), "status")
    except ClientError as exc:
        if error_code(exc) in NOT_FOUND:
            return "GONE"
        raise


def wait_gone(aws: Caller, what: str, service: str, operation: str, timeout_s: int, **params: object) -> None:
    def poll() -> str:
        return "GONE" if gone(aws, service, operation, NO_EXTRA, **params) else "DELETING"

    wait_for(f"{what} delete", poll, ("GONE",), (), timeout_s)


def account_of(aws: Caller) -> str:
    return text(aws.call("sts", "get_caller_identity"), "Account")


# ---------- policies (built at runtime so no account ID is ever written to a file) ----------


def _doc(statements: list[dict[str, object]]) -> str:
    return json.dumps({"Version": "2012-10-17", "Statement": statements})


def glue_ingest_policies(region: str, account: str) -> tuple[str, str]:
    catalog = f"arn:aws:glue:{region}:{account}:catalog"
    trust = _doc(
        [
            {
                "Effect": "Allow",
                "Principal": {"Service": "glue.amazonaws.com"},
                "Action": "sts:AssumeRole",
                "Condition": {
                    "StringEquals": {"aws:SourceAccount": account},
                    "ArnLike": {"aws:SourceArn": [catalog, f"{catalog}/*"]},
                },
            }
        ]
    )
    perms = _doc(
        [
            {
                "Sid": "IngestFromGlueDataCatalog",
                "Effect": "Allow",
                "Action": "context:IngestAgentContext",
                "Resource": "*",
                "Condition": {
                    "ArnLike": {
                        "context:SourceArn": [
                            catalog,
                            f"{catalog}/*",
                            f"arn:aws:glue:{region}:{account}:connection/*",
                        ]
                    },
                    "StringEquals": {"aws:ResourceAccount": "${aws:PrincipalAccount}"},
                },
            },
            {
                "Sid": "SendGlueMetadata",
                "Effect": "Allow",
                "Action": "glue:SendMetadata",
                "Resource": catalog,
            },
        ]
    )
    return trust, perms


def kb_service_policies(region: str, account: str, bucket: str) -> tuple[str, str]:
    trust = _doc(
        [
            {
                "Effect": "Allow",
                "Principal": {"Service": "bedrock.amazonaws.com"},
                "Action": "sts:AssumeRole",
                "Condition": {
                    "StringEquals": {"aws:SourceAccount": account},
                    "ArnLike": {"aws:SourceArn": f"arn:aws:bedrock:{region}:{account}:knowledge-base/*"},
                },
            }
        ]
    )
    perms = _doc(
        [
            {
                "Sid": "ListModels",
                "Effect": "Allow",
                "Action": ["bedrock:ListFoundationModels", "bedrock:ListCustomModels"],
                "Resource": "*",
            },
            {
                "Sid": "S3ListBucket",
                "Effect": "Allow",
                "Action": "s3:ListBucket",
                "Resource": f"arn:aws:s3:::{bucket}",
                "Condition": {"StringEquals": {"aws:ResourceAccount": account}},
            },
            {
                "Sid": "S3GetDocs",
                "Effect": "Allow",
                "Action": "s3:GetObject",
                "Resource": f"arn:aws:s3:::{bucket}/docs/*",
                "Condition": {"StringEquals": {"aws:ResourceAccount": account}},
            },
        ]
    )
    return trust, perms


def kb_ingest_policies(account: str, kb_arn: str) -> tuple[str, str]:
    trust = _doc(
        [
            {
                "Effect": "Allow",
                "Principal": {"Service": "bedrock.amazonaws.com"},
                "Action": "sts:AssumeRole",
                "Condition": {
                    "StringEquals": {"aws:SourceAccount": account},
                    "ArnLike": {"aws:SourceArn": kb_arn},
                },
            }
        ]
    )
    perms = _doc(
        [
            {
                "Sid": "IngestFromKnowledgeBase",
                "Effect": "Allow",
                "Action": "context:IngestAgentContext",
                "Resource": "*",
                "Condition": {"ArnEquals": {"context:SourceArn": kb_arn}},
            },
            {
                "Sid": "SendKnowledgeBaseEntities",
                "Effect": "Allow",
                "Action": "bedrock:SendKnowledgeBaseEntities",
                "Resource": kb_arn,
            },
        ]
    )
    return trust, perms


def tls_only_policy(bucket: str) -> str:
    """Bucket policy that denies every request not sent over TLS."""
    return _doc(
        [
            {
                "Sid": "DenyInsecureTransport",
                "Effect": "Deny",
                "Principal": "*",
                "Action": "s3:*",
                "Resource": [f"arn:aws:s3:::{bucket}", f"arn:aws:s3:::{bucket}/*"],
                "Condition": {"Bool": {"aws:SecureTransport": "false"}},
            }
        ]
    )


# ---------- up ----------


def ensure_role(aws: Caller, name: str, trust: str, perms: str) -> str:
    try:
        arn = text(aws.call("iam", "get_role", RoleName=name), "Role", "Arn")
        aws.call("iam", "update_assume_role_policy", RoleName=name, PolicyDocument=trust)
    except ClientError as exc:
        if error_code(exc) != "NoSuchEntity":
            raise
        arn = text(
            aws.call(
                "iam",
                "create_role",
                RoleName=name,
                AssumeRolePolicyDocument=trust,
                Description="R049 AWS Context demo",
                Tags=[{"Key": k, "Value": v} for k, v in TAGS.items()],
            ),
            "Role",
            "Arn",
        )
    aws.call("iam", "put_role_policy", RoleName=name, PolicyName=f"{name}-policy", PolicyDocument=perms)
    say(f"IAM role {name}")
    return arn


def create_bucket(aws: Caller, s: Settings, bucket: str) -> None:
    try:
        params: dict[str, object] = {"Bucket": bucket}
        if s.region != "us-east-1":
            params["CreateBucketConfiguration"] = {"LocationConstraint": s.region}
        aws.call("s3", "create_bucket", **params)
    except ClientError as exc:
        if error_code(exc) != "BucketAlreadyOwnedByYou":
            raise
    aws.call(
        "s3",
        "put_public_access_block",
        Bucket=bucket,
        PublicAccessBlockConfiguration={
            "BlockPublicAcls": True,
            "IgnorePublicAcls": True,
            "BlockPublicPolicy": True,
            "RestrictPublicBuckets": True,
        },
    )
    aws.call(
        "s3",
        "put_bucket_tagging",
        Bucket=bucket,
        Tagging={"TagSet": [{"Key": k, "Value": v} for k, v in TAGS.items()]},
    )
    aws.call("s3", "put_bucket_policy", Bucket=bucket, Policy=tls_only_policy(bucket))
    uploads = {
        "tables/customers/customers.csv": HERE / "data" / "customers.csv",
        "tables/orders/orders.csv": HERE / "data" / "orders.csv",
        "docs/metric_definitions.md": HERE / "docs" / "metric_definitions.md",
    }
    for key, path in uploads.items():
        aws.call("s3", "put_object", Bucket=bucket, Key=key, Body=path.read_bytes())
    say(f"S3 bucket {bucket} (Block Public Access on, TLS only) with {len(uploads)} files")


def table_input(name: str, bucket: str) -> dict[str, object]:
    return {
        "Name": name,
        "Description": TABLE_DESCRIPTIONS[name],
        "TableType": "EXTERNAL_TABLE",
        "Parameters": {"classification": "csv", "skip.header.line.count": "1"},
        "StorageDescriptor": {
            "Columns": [{"Name": c, "Type": t, "Comment": d} for c, t, d in COLUMNS[name]],
            "Location": f"s3://{bucket}/tables/{name}/",
            "InputFormat": "org.apache.hadoop.mapred.TextInputFormat",
            "OutputFormat": "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat",
            "SerdeInfo": {
                "SerializationLibrary": "org.apache.hadoop.hive.serde2.lazy.LazySimpleSerDe",
                "Parameters": {"field.delim": ","},
            },
        },
    }


def create_glue(aws: Caller, s: Settings, bucket: str) -> None:
    try:
        aws.call(
            "glue",
            "create_database",
            DatabaseInput={"Name": s.glue_database, "Description": "R049 demo shop data"},
            Tags=TAGS,
        )
    except ClientError as exc:
        if error_code(exc) != "AlreadyExistsException":
            raise
    for name in COLUMNS:
        try:
            aws.call(
                "glue", "create_table", DatabaseName=s.glue_database, TableInput=table_input(name, bucket)
            )
        except ClientError as exc:
            if error_code(exc) != "AlreadyExistsException":
                raise
            aws.call(
                "glue", "update_table", DatabaseName=s.glue_database, TableInput=table_input(name, bucket)
            )
    say(f"Glue database {s.glue_database} with tables {', '.join(COLUMNS)}")


def create_workgroup(aws: Caller, s: Settings, bucket: str) -> None:
    output = {
        "OutputLocation": f"s3://{bucket}/athena-results/",
        "EncryptionConfiguration": {"EncryptionOption": "SSE_S3"},
    }
    try:
        aws.call(
            "athena",
            "create_work_group",
            Name=s.workgroup,
            Configuration={
                "ResultConfiguration": output,
                "EnforceWorkGroupConfiguration": True,
                "BytesScannedCutoffPerQuery": BYTES_SCANNED_CUTOFF,
            },
            Tags=[{"Key": k, "Value": v} for k, v in TAGS.items()],
        )
    except ClientError as exc:
        if "already" not in str(exc).lower():
            raise
        # A workgroup from an earlier setup run gets the cutoff too.
        aws.call(
            "athena",
            "update_work_group",
            WorkGroup=s.workgroup,
            ConfigurationUpdates={
                "ResultConfigurationUpdates": output,
                "EnforceWorkGroupConfiguration": True,
                "BytesScannedCutoffPerQuery": BYTES_SCANNED_CUTOFF,
            },
        )
    say(f"Athena workgroup {s.workgroup} (scan cutoff {BYTES_SCANNED_CUTOFF // 1024 // 1024} MB per query)")


def discovery_mode(aws: Caller) -> str:
    """The account-wide Glue auto-discovery mode in this Region (read only)."""
    return text(aws.call("glue", "get_catalog_discovery"), "Mode") or "OPTED_OUT"


def turn_on_discovery(aws: Caller, state: State) -> State:
    mode = discovery_mode(aws)
    if mode != "OPTED_IN":
        aws.call("glue", "put_catalog_discovery", Mode="OPTED_IN")
        say(
            f"Glue auto-discovery turned on for the account in this Region (was {mode}; teardown restores it)"
        )
        return state.model_copy(update={"discovery_was": mode})
    say("Glue auto-discovery already on")
    return state


def create_kb(aws: Caller, s: Settings, account: str, bucket: str, role_arn: str, state: State) -> State:
    kb_id = state.kb_id or next(
        (
            text(k, "knowledgeBaseId")
            for k in items(
                aws.call("bedrock-agent", "list_knowledge_bases", maxResults=100), "knowledgeBaseSummaries"
            )
            if text(k, "name") == s.kb_name
        ),
        "",
    )
    if not kb_id:
        kb_id = text(
            aws.call(
                "bedrock-agent",
                "create_knowledge_base",
                name=s.kb_name,
                roleArn=role_arn,
                description="R049 metric definitions",
                knowledgeBaseConfiguration={
                    "type": "MANAGED",
                    "managedKnowledgeBaseConfiguration": {"embeddingModelType": "MANAGED"},
                },
                tags=TAGS,
            ),
            "knowledgeBase",
            "knowledgeBaseId",
        )
    wait_for(
        "knowledge base",
        lambda: text(
            aws.call("bedrock-agent", "get_knowledge_base", knowledgeBaseId=kb_id), "knowledgeBase", "status"
        ),
        ("ACTIVE",),
        ("FAILED", "DELETE_UNSUCCESSFUL"),
        600,
    )
    ds_id = state.data_source_id or next(
        (
            text(d, "dataSourceId")
            for d in items(
                aws.call("bedrock-agent", "list_data_sources", knowledgeBaseId=kb_id), "dataSourceSummaries"
            )
        ),
        "",
    )
    if not ds_id:
        ds_id = text(
            aws.call(
                "bedrock-agent",
                "create_data_source",
                knowledgeBaseId=kb_id,
                name=f"{s.prefix}-docs-s3",
                dataDeletionPolicy="DELETE",
                dataSourceConfiguration={
                    "type": "MANAGED_KNOWLEDGE_BASE_CONNECTOR",
                    "managedKnowledgeBaseConnectorConfiguration": {
                        "connectorParameters": {
                            "type": "S3",
                            "version": "1",
                            "connectionConfiguration": {
                                "bucketName": bucket,
                                "bucketOwnerAccountId": account,
                            },
                            "filterConfiguration": {"inclusionPrefixes": ["docs/"]},
                        }
                    },
                },
            ),
            "dataSource",
            "dataSourceId",
        )
    wait_for(
        "knowledge base data source",
        lambda: text(
            aws.call("bedrock-agent", "get_data_source", knowledgeBaseId=kb_id, dataSourceId=ds_id),
            "dataSource",
            "status",
        ),
        ("AVAILABLE",),
        ("FAILED", "DELETE_UNSUCCESSFUL"),
        600,
    )
    say(f"managed knowledge base {s.kb_name} ({kb_id}), S3 data source docs/ ({ds_id})")
    return state.model_copy(update={"kb_id": kb_id, "data_source_id": ds_id})


def find_connection(aws: Caller, name: str) -> str:
    for c in items(aws.call("context", "list_connections"), "items"):
        if text(c, "name") == name:
            return text(c, "id")
    return ""


def create_connection(aws: Caller, name: str, params: dict[str, object]) -> str:
    conn_id = find_connection(aws, name) or text(
        aws.call("context", "create_connection", name=name, tags=TAGS, **params), "id"
    )
    wait_for(
        f"connection {name}",
        lambda: text(aws.call("context", "get_connection", connectionId=conn_id), "status"),
        ("ACTIVE",),
        ("FAILED",),
        600,
    )
    say(f"AWS Context connection {name} ({conn_id}) ACTIVE")
    return conn_id


def ontology_arn(region: str, name: str) -> str:
    """Built-in ontologies by ARN. The bare ID `data` is rejected on a Glue mapping as a custom
    ontology (ValidationException, us-west-2, 2026-12-08); the ARN form is accepted."""
    return f"arn:aws:context:{region}::ontology/{name}"


def create_context(aws: Caller, s: Settings, glue_conn: str, kb_conn: str, state: State) -> State:
    ctx_id = state.agent_context_id or next(
        (
            text(c, "id")
            for c in items(aws.call("context", "list_agent_contexts"), "items")
            if text(c, "name") == s.context_name
        ),
        "",
    )
    if not ctx_id:
        ctx_id = text(
            aws.call(
                "context",
                "create_agent_context",
                name=s.context_name,
                description="R049: what 'active customer' and 'net revenue' mean at Kaer Morhen",
                connectionMappings=[
                    {
                        "connectionId": glue_conn,
                        "ontologyMappings": [{"ontologyId": ontology_arn(s.region, "data")}],
                        "pathSegments": [{"level": "database", "id": s.glue_database}],
                    },
                    {
                        "connectionId": kb_conn,
                        "ontologyMappings": [
                            {"ontologyId": ontology_arn(s.region, "business-process")},
                            {"ontologyId": ontology_arn(s.region, "enterprise")},
                        ],
                    },
                ],
                tags=TAGS,
            ),
            "id",
        )
    state = state.model_copy(update={"agent_context_id": ctx_id})
    save_state(state)
    wait_for(
        "Agent Context",
        lambda: text(aws.call("context", "get_agent_context", agentContextId=ctx_id), "status"),
        ("ACTIVE",),
        ("FAILED",),
        900,
    )
    say(f"Agent Context {s.context_name} ({ctx_id}) ACTIVE")
    return state


def sync_kb(aws: Caller, state: State) -> None:
    job = text(
        aws.call(
            "bedrock-agent",
            "start_ingestion_job",
            knowledgeBaseId=state.kb_id,
            dataSourceId=state.data_source_id,
        ),
        "ingestionJob",
        "ingestionJobId",
    )
    wait_for(
        "knowledge base sync",
        lambda: text(
            aws.call(
                "bedrock-agent",
                "get_ingestion_job",
                knowledgeBaseId=state.kb_id,
                dataSourceId=state.data_source_id,
                ingestionJobId=job,
            ),
            "ingestionJob",
            "status",
        ),
        ("COMPLETE",),
        ("FAILED", "STOPPED"),
        900,
    )
    say(f"knowledge base sync {job} COMPLETE")


def published_sources(aws: Caller, ctx_id: str) -> set[str]:
    sets = items(
        aws.call("context", "list_change_sets", agentContextId=ctx_id, status="PUBLISHED", maxResults=100),
        "items",
    )
    return {text(c, "generatedBy") for c in sets}


def graph_knows_definitions(aws: Caller, ctx_id: str) -> bool:
    answer = text(
        aws.call(
            "context",
            "agentic_retrieve",
            agentContextId=ctx_id,
            messages=[
                {"role": "USER", "content": "How is net revenue defined, and what is an active customer?"}
            ],
        ),
        "answer",
    )
    return "refund" in answer.lower() and "90" in answer


def wait_for_graph(aws: Caller, s: Settings, ctx_id: str) -> None:
    deadline = time.monotonic() + s.wait_minutes * 60
    last: set[str] = set()
    while time.monotonic() < deadline:
        seen = published_sources(aws, ctx_id)
        if seen != last:
            say(f"published change sets from: {', '.join(sorted(seen)) or 'none yet'}")
            last = seen
        if {"DATA_SOURCE_INGESTION", "DATA_SOURCE_EXTRACTION"} <= seen and graph_knows_definitions(
            aws, ctx_id
        ):
            say("the graph answers 'how is net revenue defined' from the document")
            return
        say("still cooking: the graph is being built (checks every 60 s)")
        time.sleep(60)
    raise TimeoutError(f"graph not ready after {s.wait_minutes} minutes (seen: {sorted(last)})")


def up(aws: Caller, s: Settings) -> State:
    account = account_of(aws)
    bucket = s.bucket(account)
    refuse_unowned(aws, s, account, "set up")
    state = load_state()
    print("==> 1. Data: S3, Glue, Athena", flush=True)
    create_bucket(aws, s, bucket)
    create_glue(aws, s, bucket)
    create_workgroup(aws, s, bucket)
    print("==> 2. IAM roles and Glue auto-discovery", flush=True)
    glue_role = ensure_role(aws, s.glue_ingest_role, *glue_ingest_policies(s.region, account))
    kb_role = ensure_role(aws, s.kb_service_role, *kb_service_policies(s.region, account, bucket))
    state = turn_on_discovery(aws, state)
    save_state(state)
    time.sleep(10)  # IAM is eventually consistent; a fresh role can fail its first AssumeRole
    print("==> 3. Managed knowledge base over s3://.../docs/", flush=True)
    state = create_kb(aws, s, account, bucket, kb_role, state)
    save_state(state)
    kb_arn = f"arn:aws:bedrock:{s.region}:{account}:knowledge-base/{state.kb_id}"
    kb_ingest = ensure_role(aws, s.kb_ingest_role, *kb_ingest_policies(account, kb_arn))
    time.sleep(10)
    print("==> 4. AWS Context connections (caller credentials for queries)", flush=True)
    glue_conn = create_connection(
        aws,
        s.glue_connection_name,
        {
            "dataSource": {
                "type": "GLUE_DATA_CATALOG",
                "location": {"arn": f"arn:aws:glue:{s.region}:{account}:catalog"},
            },
            "scope": {"selectors": [{"path": [{"level": "glueService", "id": "GLUE"}]}]},
            "ingestionConfig": {"roleArn": glue_role},
        },
    )
    kb_conn = create_connection(
        aws,
        s.kb_connection_name,
        {
            "dataSource": {"type": "BEDROCK_KNOWLEDGE_BASE", "location": {"arn": kb_arn}},
            "ingestionConfig": {"roleArn": kb_ingest},
        },
    )
    state = state.model_copy(update={"glue_connection_id": glue_conn, "kb_connection_id": kb_conn})
    save_state(state)
    print("==> 5. Agent Context", flush=True)
    state = create_context(aws, s, glue_conn, kb_conn, state)
    print("==> 6. Sync the knowledge base so it sends the document to AWS Context", flush=True)
    sync_kb(aws, state)
    print(f"==> 7. Wait for the graph (up to {s.wait_minutes} minutes)", flush=True)
    wait_for_graph(aws, s, state.agent_context_id)
    return state


# ---------- down ----------


def delete_quietly(
    aws: Caller, service: str, operation: str, also_not_found: frozenset[str] = NO_EXTRA, **params: object
) -> None:
    try:
        aws.call(service, operation, **params)
    except ClientError as exc:
        if error_code(exc) not in NOT_FOUND | also_not_found:
            raise


def delete_role(aws: Caller, name: str) -> None:
    try:
        for pol in strings(aws.call("iam", "list_role_policies", RoleName=name), "PolicyNames"):
            aws.call("iam", "delete_role_policy", RoleName=name, PolicyName=pol)
        aws.call("iam", "delete_role", RoleName=name)
    except ClientError as exc:
        if error_code(exc) != "NoSuchEntity":
            raise


def empty_bucket(aws: Caller, bucket: str) -> None:
    while True:
        try:
            listed = aws.call("s3", "list_object_versions", Bucket=bucket)
        except ClientError as exc:
            if error_code(exc) in NOT_FOUND:
                return
            raise
        objs = [
            {"Key": text(v, "Key"), "VersionId": text(v, "VersionId")}
            for v in items(listed, "Versions") + items(listed, "DeleteMarkers")
        ]
        if not objs:
            return
        aws.call("s3", "delete_objects", Bucket=bucket, Delete={"Objects": objs, "Quiet": True})


def tags_of(raw: object) -> dict[str, str]:
    """Tags as a plain dict, from either shape AWS returns: {k: v} or [{Key|key: k, Value|value: v}]."""
    if isinstance(raw, Mapping):
        return {str(k): str(v) for k, v in raw.items()}
    out: dict[str, str] = {}
    for entry in items({"x": raw}, "x"):
        key = text(entry, "Key") or text(entry, "key")
        if key:
            out[key] = text(entry, "Value") or text(entry, "value")
    return out


def tags_for(aws: Caller, service: str, operation: str, key: str, **params: object) -> object:
    """The `key` field of a tag-listing call (its name and shape differ per service)."""
    return aws.call(service, operation, **params).get(key)


def missing_owner_tag(aws: Caller, s: Settings, account: str) -> list[str]:
    """Names of demo-named resources that exist but do not carry the tag setup puts on them.

    Teardown finds resources by name, and `prefix` / `glue_database` are free strings, so a name can
    match something this demo did not create. Delete only what carries demo=r049.
    """
    base = f"{s.region}:{account}"
    bad: list[str] = []

    def check(label: str, tags: object) -> None:
        if tags_of(tags).get("demo") != TAGS["demo"]:
            bad.append(label)

    for role in (s.kb_ingest_role, s.kb_service_role, s.glue_ingest_role):
        try:
            found = aws.call("iam", "get_role", RoleName=role).get("Role")
        except ClientError as exc:
            if error_code(exc) == "NoSuchEntity":
                continue
            raise
        check(f"IAM role {role}", found.get("Tags") if isinstance(found, Mapping) else None)
    bucket = s.bucket(account)
    try:
        check(f"S3 bucket {bucket}", tags_for(aws, "s3", "get_bucket_tagging", "TagSet", Bucket=bucket))
    except ClientError as exc:
        if error_code(exc) == "NoSuchTagSet":
            check(f"S3 bucket {bucket}", None)
        elif error_code(exc) not in NOT_FOUND:
            raise
    if not gone(aws, "athena", "get_work_group", ATHENA_NOT_FOUND, WorkGroup=s.workgroup):
        arn = f"arn:aws:athena:{base}:workgroup/{s.workgroup}"
        check(
            f"Athena workgroup {s.workgroup}",
            tags_for(aws, "athena", "list_tags_for_resource", "Tags", ResourceARN=arn),
        )
    if not gone(aws, "glue", "get_database", Name=s.glue_database):
        arn = f"arn:aws:glue:{base}:database/{s.glue_database}"
        check(f"Glue database {s.glue_database}", tags_for(aws, "glue", "get_tags", "Tags", ResourceArn=arn))
    named = (
        ("connection", "list_connections", {s.glue_connection_name, s.kb_connection_name}),
        ("Agent Context", "list_agent_contexts", {s.context_name}),
    )
    for kind, operation, names in named:
        for entry in items(aws.call("context", operation), "items"):
            if text(entry, "name") in names:
                arn = text(entry, "arn")
                tags = tags_for(aws, "context", "list_tags_for_resource", "tags", resourceArn=arn)
                check(f"{kind} {text(entry, 'name')}", tags)
    summaries = aws.call("bedrock-agent", "list_knowledge_bases", maxResults=100)
    for kb in items(summaries, "knowledgeBaseSummaries"):
        if text(kb, "name") == s.kb_name:
            arn = f"arn:aws:bedrock:{base}:knowledge-base/{text(kb, 'knowledgeBaseId')}"
            tags = tags_for(aws, "bedrock-agent", "list_tags_for_resource", "tags", resourceArn=arn)
            check(f"knowledge base {s.kb_name}", tags)
    return bad


def refuse_unowned(aws: Caller, s: Settings, account: str, doing: str) -> None:
    """Raise before any write when a demo-named resource exists without demo=r049.

    `up` would otherwise adopt it (overwrite a role's policies, tag and fill a bucket) and `down`
    would then pass the tag check and delete it.
    """
    unowned = missing_owner_tag(aws, s, account)
    if unowned:
        raise RuntimeError(
            f"Refusing to {doing}: these exist under the demo's names but lack the tag demo=r049, so "
            f"setup did not create them: {'; '.join(unowned)}. Change `prefix` in config.yaml or tag them."
        )


def down(aws: Caller, s: Settings) -> None:
    account = account_of(aws)
    bucket = s.bucket(account)
    refuse_unowned(aws, s, account, "delete")
    state = load_state()
    ctx_ids = {state.agent_context_id} | {
        text(c, "id")
        for c in items(aws.call("context", "list_agent_contexts"), "items")
        if text(c, "name") == s.context_name
    }
    for ctx in sorted(i for i in ctx_ids if i):
        say(f"deleting Agent Context {ctx}")
        # DeleteAgentContext returns ConflictException while the context is CREATING or UPDATING.
        wait_for(
            f"Agent Context {ctx}", partial(context_status, aws, ctx), ("ACTIVE", "FAILED", "GONE"), (), 900
        )
        delete_quietly(aws, "context", "delete_agent_context", agentContextId=ctx)
        wait_gone(aws, f"Agent Context {ctx}", "context", "get_agent_context", 900, agentContextId=ctx)
    for name in (s.glue_connection_name, s.kb_connection_name):
        conn = find_connection(aws, name)
        if conn:
            say(f"deleting connection {name} ({conn})")
            delete_quietly(aws, "context", "delete_connection", connectionId=conn, deletionMode="DELETE")
            wait_gone(aws, f"connection {name}", "context", "get_connection", 600, connectionId=conn)
    kb_ids = {state.kb_id} | {
        text(k, "knowledgeBaseId")
        for k in items(
            aws.call("bedrock-agent", "list_knowledge_bases", maxResults=100), "knowledgeBaseSummaries"
        )
        if text(k, "name") == s.kb_name
    }
    for kb in sorted(i for i in kb_ids if i):
        say(f"deleting knowledge base {kb} and its data source")
        try:
            sources = items(
                aws.call("bedrock-agent", "list_data_sources", knowledgeBaseId=kb), "dataSourceSummaries"
            )
        except ClientError as exc:
            if error_code(exc) not in NOT_FOUND:
                raise
            sources = []
        for ds in sources:
            delete_quietly(
                aws,
                "bedrock-agent",
                "delete_data_source",
                knowledgeBaseId=kb,
                dataSourceId=text(ds, "dataSourceId"),
            )
        delete_quietly(aws, "bedrock-agent", "delete_knowledge_base", knowledgeBaseId=kb)
        wait_gone(aws, f"knowledge base {kb}", "bedrock-agent", "get_knowledge_base", 900, knowledgeBaseId=kb)
    for role in (s.kb_ingest_role, s.kb_service_role, s.glue_ingest_role):
        delete_role(aws, role)
        say(f"deleted IAM role {role}")
    delete_quietly(
        aws,
        "athena",
        "delete_work_group",
        ATHENA_NOT_FOUND,
        WorkGroup=s.workgroup,
        RecursiveDeleteOption=True,
    )
    say(f"deleted Athena workgroup {s.workgroup}")
    for table in COLUMNS:
        delete_quietly(aws, "glue", "delete_table", DatabaseName=s.glue_database, Name=table)
    delete_quietly(aws, "glue", "delete_database", Name=s.glue_database)
    say(f"deleted Glue database {s.glue_database} and its tables")
    empty_bucket(aws, bucket)
    delete_quietly(aws, "s3", "delete_bucket", Bucket=bucket)
    say(f"deleted S3 bucket {bucket}")
    if state.discovery_was and state.discovery_was != "OPTED_IN":
        aws.call("glue", "put_catalog_discovery", Mode=state.discovery_was)
        say(f"Glue auto-discovery restored to {state.discovery_was}")
    if STATE_FILE.is_file():
        STATE_FILE.unlink()


def leftovers(aws: Caller, s: Settings) -> list[str]:
    """Not-found proof per resource type. Returns what is still there (empty list = clean)."""
    account = account_of(aws)
    bucket = s.bucket(account)
    left: list[str] = []

    def check(label: str, is_gone: bool) -> None:
        print(f"   {'none' if is_gone else 'LEFT'}: {label}", flush=True)
        if not is_gone:
            left.append(label)

    contexts = [text(c, "name") for c in items(aws.call("context", "list_agent_contexts"), "items")]
    check(
        f"Agent Contexts named {s.prefix}-* (list_agent_contexts: {len(contexts)} total)",
        not any(n.startswith(f"{s.prefix}-") for n in contexts),
    )
    conns = [text(c, "name") for c in items(aws.call("context", "list_connections"), "items")]
    check(f"AWS Context connections named {s.prefix}-*", not any(n.startswith(f"{s.prefix}-") for n in conns))
    kbs = [
        text(k, "name")
        for k in items(
            aws.call("bedrock-agent", "list_knowledge_bases", maxResults=100), "knowledgeBaseSummaries"
        )
    ]
    check(f"Bedrock knowledge bases named {s.prefix}-*", not any(n.startswith(f"{s.prefix}-") for n in kbs))
    for role in (s.glue_ingest_role, s.kb_service_role, s.kb_ingest_role):
        check(f"IAM role {role}", gone(aws, "iam", "get_role", RoleName=role))
    check(f"Glue database {s.glue_database}", gone(aws, "glue", "get_database", Name=s.glue_database))
    check(
        f"Athena workgroup {s.workgroup}",
        gone(aws, "athena", "get_work_group", ATHENA_NOT_FOUND, WorkGroup=s.workgroup),
    )
    check(
        f"S3 bucket {s.prefix}-ctx-<ACCOUNT_ID>-{s.region}",
        gone(aws, "s3", "head_bucket", HEAD_NOT_FOUND, Bucket=bucket),
    )
    buckets = [
        text(b, "Name") for b in items(aws.call("s3", "list_buckets", Prefix=f"{s.prefix}-"), "Buckets")
    ]
    check(f"S3 buckets with prefix {s.prefix}-", not buckets)
    return left
