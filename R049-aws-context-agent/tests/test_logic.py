# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline tests: fiscal calendar, the pandas ground truth, answer parsing, verdict, infra helpers."""

from __future__ import annotations

import datetime as dt
import json
from collections.abc import Mapping

import pandas as pd
import pytest
from botocore.exceptions import ClientError
from strands.types.content import Message

from r049 import infra
from r049.ask import make_athena_tool, side_by_side, tool_activity
from r049.awsapi import items, text
from r049.config import HERE, Settings, load_settings
from r049.metrics import expected, last_calendar_quarter, last_fiscal_quarter, load_frames
from r049.sqlguard import SqlRefusedError, require_read_only
from r049.verdict import AgentRun, RunRecord, judge, parse_answer

FAKE_ACCOUNT = "1234" * 3  # built, not written as a 12-digit literal


@pytest.mark.parametrize(
    ("today", "start", "end"),
    [
        ("2026-12-08", "2026-08-01", "2026-10-31"),
        ("2026-11-01", "2026-08-01", "2026-10-31"),
        ("2027-01-15", "2026-08-01", "2026-10-31"),
        ("2027-02-01", "2026-11-01", "2027-01-31"),
        ("2026-05-31", "2026-02-01", "2026-04-30"),
    ],
)
def test_last_fiscal_quarter(today: str, start: str, end: str) -> None:
    q = last_fiscal_quarter(dt.date.fromisoformat(today))
    assert (q.start.isoformat(), q.end.isoformat()) == (start, end)


def test_last_calendar_quarter() -> None:
    q = last_calendar_quarter(dt.date(2026, 12, 8))
    assert (q.start, q.end) == (dt.date(2026, 7, 1), dt.date(2026, 9, 30))


def frames() -> tuple[pd.DataFrame, pd.DataFrame]:
    customers = pd.DataFrame(
        {
            "customer_id": ["C1", "C2", "C3", "T1"],
            "is_test_account": ["false", "false", "false", "true"],
        }
    )
    orders = pd.DataFrame(
        {
            "order_id": ["o1", "o2", "o3", "o4", "o5", "o6", "o7"],
            "customer_id": ["C1", "C1", "C2", "C3", "T1", "T1", "C1"],
            "order_date": pd.to_datetime(
                [
                    "2026-09-10",
                    "2026-12-01",
                    "2026-08-05",
                    "2026-10-01",
                    "2026-09-01",
                    "2026-12-01",
                    "2026-10-20",
                ]
            ),
            "status": [
                "completed",
                "completed",
                "completed",
                "cancelled",
                "completed",
                "completed",
                "refunded",
            ],
            "gross_amount": [120.0, 60.0, 240.0, 100.0, 999.0, 10.0, 50.0],
            "tax_amount": [20.0, 10.0, 40.0, 0.0, 0.0, 0.0, 10.0],
            "refund_amount": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 50.0],
        }
    )
    return customers, orders


def test_expected_applies_all_three_definitions() -> None:
    customers, orders = frames()
    e = expected(customers, orders, dt.date(2026, 12, 8))
    # Active: C1 (completed 2026-12-01). C2 last bought in August (churned), C3 only cancelled,
    # T1 is a test account. Q3 orders of C1: o1 (120-0-20=100) and o7 refunded (50-50-10=-10).
    assert e.active_customers == 1
    assert e.net_revenue == 90.0


def test_original_frames_are_not_mutated() -> None:
    customers, orders = frames()
    before = orders.copy(deep=True)
    expected(customers, orders, dt.date(2026, 12, 8))
    pd.testing.assert_frame_equal(orders, before)


def test_shipped_data_gives_a_number_that_differs_from_the_naive_guess() -> None:
    customers, orders = load_frames(HERE / "data")
    e = expected(customers, orders, dt.date(2026, 12, 8))
    assert e.net_revenue > 0
    assert abs(e.net_revenue - e.naive_gross_calendar) > 100


@pytest.mark.parametrize(
    ("reply", "value"),
    [
        ("blah\nANSWER: 12345.67", 12345.67),
        ("ANSWER: $1,234.50", 1234.5),
        ("**ANSWER:** 99", 99.0),  # models like to bold the label; still the agreed line
        ("ANSWER: **4,321.00**", 4321.0),
        ("first ANSWER: 1\nfinal ANSWER: 2.50", 2.5),
        ("no number here", None),
    ],
)
def test_parse_answer(reply: str, value: float | None) -> None:
    assert parse_answer(reply) == value


def run(name: str, reply: str, calls: int) -> AgentRun:
    return AgentRun(
        name=name, text=reply, answer=parse_answer(reply), context_tool_calls=calls, cited_in_tools=False
    )


def test_judge_pass_and_fail_reasons() -> None:
    a = run("A", "ANSWER: 50000.00", 0)
    good = run("B", "SOURCES: docs/metric_definitions.md, r049_shop.orders\nANSWER: 1000.40", 2)
    ok = judge(
        RunRecord(
            reporting_date="2026-12-08", quarter="q", expected_net_revenue=1000.0, agent_a=a, agent_b=good
        )
    )
    assert ok.passed
    bad = run("B", "ANSWER: 1200", 0)
    v = judge(
        RunRecord(
            reporting_date="2026-12-08", quarter="q", expected_net_revenue=1000.0, agent_a=a, agent_b=bad
        )
    )
    assert not v.passed
    assert len(v.reasons) == 3


def test_tool_activity_counts_context_calls_and_citations() -> None:
    messages: list[Message] = [
        {
            "role": "assistant",
            "content": [
                {"toolUse": {"toolUseId": "1", "name": "context___AgenticRetrieve", "input": {}}},
                {"toolUse": {"toolUseId": "2", "name": "athena_sql", "input": {}}},
            ],
        },
        {
            "role": "user",
            "content": [
                {
                    "toolResult": {
                        "toolUseId": "1",
                        "status": "success",
                        "content": [{"text": "s3://b/docs/metric_definitions.md"}],
                    }
                }
            ],
        },
    ]
    assert tool_activity(messages) == (1, True)


def test_side_by_side_aligns_columns() -> None:
    out = side_by_side("left", "right\nmore", width=10).splitlines()
    assert out == ["left       | right", "           | more"]


def test_json_helpers_tolerate_missing_fields() -> None:
    data: Mapping[str, object] = {"a": {"b": "x"}, "l": [{"k": 1}, "skip"]}
    assert text(data, "a", "b") == "x"
    assert text(data, "a", "missing") == ""
    assert items(data, "l") == [{"k": 1}]
    assert items(data, "nope") == []


def test_policies_are_scoped_and_valid_json() -> None:
    trust, perms = infra.glue_ingest_policies("us-west-2", FAKE_ACCOUNT)
    t = json.loads(trust)["Statement"][0]
    assert t["Principal"] == {"Service": "glue.amazonaws.com"}
    assert t["Condition"]["StringEquals"]["aws:SourceAccount"] == FAKE_ACCOUNT
    actions = {s["Action"] for s in json.loads(perms)["Statement"]}
    assert actions == {"context:IngestAgentContext", "glue:SendMetadata"}
    _, kb = infra.kb_service_policies("us-west-2", FAKE_ACCOUNT, "r049-bucket")
    get = next(s for s in json.loads(kb)["Statement"] if s["Action"] == "s3:GetObject")
    assert get["Resource"] == "arn:aws:s3:::r049-bucket/docs/*"


class FakeAws:
    """Answers `call` from a script; records every call in order."""

    def __init__(self, replies: Mapping[str, object]) -> None:
        self.replies = replies
        self.calls: list[str] = []

    def call(self, service: str, operation: str, **params: object) -> Mapping[str, object]:
        self.calls.append(f"{service}.{operation}")
        reply = self.replies.get(operation, {})
        if isinstance(reply, ClientError):
            raise reply
        assert isinstance(reply, Mapping)
        return reply


def not_found(op: str) -> ClientError:
    return ClientError({"Error": {"Code": "ResourceNotFoundException", "Message": "gone"}}, op)


def test_gone_maps_not_found_to_true() -> None:
    fake = FakeAws({"get_agent_context": not_found("GetAgentContext")})
    assert infra.gone(fake, "context", "get_agent_context", agentContextId="ac-1")
    fake2 = FakeAws({"get_agent_context": {"status": "ACTIVE"}})
    assert not infra.gone(fake2, "context", "get_agent_context", agentContextId="ac-1")


def test_turn_on_discovery_records_previous_mode() -> None:
    fake = FakeAws({"get_catalog_discovery": {"Mode": "OPTED_OUT"}})
    state = infra.turn_on_discovery(fake, infra.State())
    assert state.discovery_was == "OPTED_OUT"
    assert fake.calls == ["glue.get_catalog_discovery", "glue.put_catalog_discovery"]


def test_settings_defaults_and_names() -> None:
    s = load_settings(None)
    assert s.mcp_endpoint() == f"https://context-mcp.{s.region}.api.aws/mcp"
    assert s.bucket(FAKE_ACCOUNT).startswith("r049-ctx-")
    assert s.reporting_date() <= dt.date.today()


# The athena_sql tool and its guard. Each string below is test data: the guard must refuse it
# before any AWS call is made. Nothing here is ever sent to a database.
BYPASS_ATTEMPTS = [
    "DROP TABLE r049_shop.orders",
    "drop table r049_shop.orders",
    "CREATE TABLE x AS SELECT * FROM r049_shop.orders",
    "INSERT INTO r049_shop.orders SELECT * FROM r049_shop.orders",
    "UNLOAD (SELECT * FROM r049_shop.orders) TO 's3://elsewhere/' WITH (format = 'CSV')",
    "MSCK REPAIR TABLE r049_shop.orders",
    "ALTER TABLE r049_shop.orders ADD COLUMNS (x int)",
    "SELECT 1; DROP TABLE r049_shop.orders",
    "SELECT 1;DROP TABLE r049_shop.orders;",
    "SELECT 1;;",
    "; SELECT 1",
    "SELECT 1; -- harmless\nDROP TABLE x",
    "SELECT 1 /* hide */",
    "SELECT 1 -- DROP TABLE x",
    "/* SELECT */ DROP TABLE x",
    "-- SELECT\nDROP TABLE x",
    "/**/DROP TABLE x",
    "WITH t AS (SELECT 1) INSERT INTO r049_shop.orders SELECT * FROM t",
    "SELECT 1\n;\nDROP TABLE x",
    "SELECT 'x\\'; DROP TABLE x; --'",
    "SELECT 'unterminated",
    'SELECT "unterminated',
    "SELECT 1; SELECT 'a;b'",
    "SELECT 1;'",
    "\u00a0DROP TABLE x",
    "SELECT\u2028 1",
    "SELECT 1\x00; DROP TABLE x",
    "SELECT 1\x0b",
    "SELECT `a` FROM t",
    "EXPLAIN SELECT 1",
    "SHOW TABLES",
    "(SELECT 1)",
    "",
    "   \n\t ",
    "SELECT " + "1," * 5_000 + "1",
]


@pytest.mark.parametrize("sql", BYPASS_ATTEMPTS)
def test_guard_refuses_bypass_attempts(sql: str) -> None:
    with pytest.raises(SqlRefusedError, match=r"^Refused"):
        require_read_only(sql)


@pytest.mark.parametrize(
    ("sql", "expected_sql"),
    [
        ("SELECT 1", "SELECT 1"),
        ("  select count(*) from r049_shop.orders ;  \n", "select count(*) from r049_shop.orders"),
        ("WITH t AS (SELECT 1 AS a) SELECT a FROM t", "WITH t AS (SELECT 1 AS a) SELECT a FROM t"),
        ("SELECT 'a;b -- c /* d */ DROP' AS s", "SELECT 'a;b -- c /* d */ DROP' AS s"),
        ("SELECT 'it''s; fine' AS s", "SELECT 'it''s; fine' AS s"),
        ('SELECT "drop", "update" FROM t', 'SELECT "drop", "update" FROM t'),
        ("SELECT 'caf\u00e9' AS s", "SELECT 'caf\u00e9' AS s"),
        ("SELECT truncate(1.5), replace('a', 'b', 'c'), merge(x) FROM t", None),
        ("SELECT 1\n  FROM\tt", None),
    ],
)
def test_guard_allows_plain_queries(sql: str, expected_sql: str | None) -> None:
    assert require_read_only(sql) == (expected_sql if expected_sql is not None else sql.strip())


class AthenaFake:
    """Records every AWS call; answers the three Athena calls the tool makes."""

    def __init__(self) -> None:
        self.calls: list[tuple[str, Mapping[str, object]]] = []

    def call(self, service: str, operation: str, **params: object) -> Mapping[str, object]:
        self.calls.append((operation, params))
        if operation == "start_query_execution":
            return {"QueryExecutionId": "q-1"}
        if operation == "get_query_execution":
            return {"QueryExecution": {"Status": {"State": "SUCCEEDED"}}}
        return {
            "ResultSet": {
                "Rows": [{"Data": [{"VarCharValue": "n"}]}, {"Data": [{"VarCharValue": "7"}]}],
            }
        }


@pytest.mark.parametrize("sql", BYPASS_ATTEMPTS)
def test_tool_never_calls_athena_for_a_refused_query(sql: str) -> None:
    fake = AthenaFake()
    out = make_athena_tool(fake, load_settings(None))(sql)
    assert out.startswith("Refused")
    assert fake.calls == []


def test_tool_runs_a_clean_query_in_the_demo_workgroup() -> None:
    fake = AthenaFake()
    s = load_settings(None)
    out = make_athena_tool(fake, s)("SELECT count(*) AS n FROM orders; ")
    assert out == "n\n7"
    op, params = fake.calls[0]
    assert op == "start_query_execution"
    assert params["QueryString"] == "SELECT count(*) AS n FROM orders"
    assert params["WorkGroup"] == s.workgroup


class RecordingAws:
    def __init__(self, raises: ClientError | None = None) -> None:
        self.raises = raises
        self.calls: list[tuple[str, Mapping[str, object]]] = []

    def call(self, service: str, operation: str, **params: object) -> Mapping[str, object]:
        self.calls.append((operation, params))
        if operation == "create_work_group" and self.raises is not None:
            raise self.raises
        return {}

    def params_of(self, operation: str) -> Mapping[str, object]:
        return next(p for op, p in self.calls if op == operation)


def test_workgroup_has_scan_cutoff_on_create_and_on_rerun() -> None:
    created = RecordingAws()
    infra.create_workgroup(created, load_settings(None), "bucket")
    config = created.params_of("create_work_group")["Configuration"]
    assert isinstance(config, Mapping)
    assert config["BytesScannedCutoffPerQuery"] == infra.BYTES_SCANNED_CUTOFF
    assert infra.BYTES_SCANNED_CUTOFF >= 10 * 1024 * 1024  # Athena's minimum

    already = ClientError(
        {"Error": {"Code": "InvalidRequestException", "Message": "WorkGroup is already created"}},
        "CreateWorkGroup",
    )
    exists = RecordingAws(raises=already)
    infra.create_workgroup(exists, load_settings(None), "bucket")
    updates = exists.params_of("update_work_group")["ConfigurationUpdates"]
    assert isinstance(updates, Mapping)
    assert updates["BytesScannedCutoffPerQuery"] == infra.BYTES_SCANNED_CUTOFF


# Teardown deletes by name, so it must prove the demo created each resource (tag demo=r049) first.
OWNED = {"demo": "r049"}
STRANGER = {"demo": "someone-else"}


class OwnershipAws:
    """Every demo-named resource exists. `tags` is what the tag-listing calls return for all of them."""

    def __init__(self, tags: Mapping[str, str] | None, missing_tagset: bool = False) -> None:
        self.tags = tags
        self.missing_tagset = missing_tagset
        self.calls: list[str] = []

    def call(self, service: str, operation: str, **params: object) -> Mapping[str, object]:
        self.calls.append(f"{service}.{operation}")
        pairs = [{"Key": k, "Value": v} for k, v in (self.tags or {}).items()]
        match (service, operation):
            case ("sts", "get_caller_identity"):
                return {"Account": FAKE_ACCOUNT}
            case ("iam", "get_role"):
                return {"Role": {"RoleName": params["RoleName"], "Tags": pairs}}
            case ("s3", "get_bucket_tagging"):
                if self.missing_tagset:
                    raise ClientError({"Error": {"Code": "NoSuchTagSet", "Message": "none"}}, operation)
                return {"TagSet": pairs}
            case ("athena", "list_tags_for_resource"):
                return {"Tags": pairs}
            case ("glue", "get_tags"):
                return {"Tags": dict(self.tags or {})}
            case ("context", "list_connections"):
                return {"items": [{"name": "r049-glue", "arn": "arn:c1"}, {"name": "other", "arn": "arn:c2"}]}
            case ("context", "list_agent_contexts"):
                return {"items": [{"name": "r049-ctx", "arn": "arn:a1"}]}
            case ("context", "list_tags_for_resource"):
                return {"tags": dict(self.tags or {})}
            case ("bedrock-agent", "list_knowledge_bases"):
                return {"knowledgeBaseSummaries": [{"name": "r049-kb", "knowledgeBaseId": "KB1"}]}
            case ("bedrock-agent", "list_tags_for_resource"):
                return {"tags": dict(self.tags or {})}
            case _:
                return {}


def test_teardown_ownership_passes_when_everything_is_tagged() -> None:
    assert infra.missing_owner_tag(OwnershipAws(OWNED), load_settings(None), FAKE_ACCOUNT) == []


@pytest.mark.parametrize("tags", [STRANGER, {}, None])
def test_teardown_ownership_flags_resources_the_demo_did_not_tag(tags: Mapping[str, str] | None) -> None:
    bad = infra.missing_owner_tag(OwnershipAws(tags), load_settings(None), FAKE_ACCOUNT)
    assert "Athena workgroup r049-wg" in bad
    assert "Glue database r049_shop" in bad
    assert "IAM role r049-glue-ingest" in bad
    assert "knowledge base r049-kb" in bad
    assert "connection r049-glue" in bad
    assert not any("other" in label for label in bad)


def test_teardown_ownership_flags_a_bucket_with_no_tags_at_all() -> None:
    bad = infra.missing_owner_tag(OwnershipAws(OWNED, missing_tagset=True), load_settings(None), FAKE_ACCOUNT)
    assert bad == [f"S3 bucket r049-ctx-{FAKE_ACCOUNT}-us-west-2"]


def test_down_refuses_before_any_delete_when_a_resource_is_not_ours() -> None:
    fake = OwnershipAws(STRANGER)
    with pytest.raises(RuntimeError, match="Refusing to delete"):
        infra.down(fake, load_settings(None))
    assert not any(c.split(".")[1].startswith(("delete", "put", "update")) for c in fake.calls)


def test_up_refuses_before_any_write_when_a_resource_is_not_ours() -> None:
    fake = OwnershipAws(STRANGER)
    with pytest.raises(RuntimeError, match="Refusing to set up"):
        infra.up(fake, load_settings(None))
    writes = ("create", "put", "update", "delete", "start", "tag")
    assert not any(c.split(".")[1].startswith(writes) for c in fake.calls)


def invalid_request(op: str) -> ClientError:
    return ClientError({"Error": {"Code": "InvalidRequestException", "Message": "bad"}}, op)


def test_athena_and_head_not_found_codes_apply_only_where_passed() -> None:
    fake = FakeAws({"get_agent_context": invalid_request("GetAgentContext")})
    with pytest.raises(ClientError):
        infra.gone(fake, "context", "get_agent_context", agentContextId="ac-1")
    with pytest.raises(ClientError):
        infra.delete_quietly(fake, "context", "get_agent_context", agentContextId="ac-1")
    athena = FakeAws({"get_work_group": invalid_request("GetWorkGroup")})
    assert infra.gone(athena, "athena", "get_work_group", infra.ATHENA_NOT_FOUND, WorkGroup="r049-wg")
    head = ClientError({"Error": {"Code": "404", "Message": "Not Found"}}, "HeadBucket")
    with pytest.raises(ClientError):
        infra.gone(FakeAws({"head_bucket": head}), "s3", "head_bucket", Bucket="b")
    assert infra.gone(FakeAws({"head_bucket": head}), "s3", "head_bucket", infra.HEAD_NOT_FOUND, Bucket="b")


@pytest.mark.parametrize(
    "raw",
    [
        {"prefix": "r"},
        {"prefix": "R049"},
        {"prefix": "r049_x"},
        {"prefix": "a" * 17},
        {"prefix": "-r049"},
        {"glue_database": "r049-shop"},
        {"glue_database": "x"},
        {"glue_database": "shop.orders"},
    ],
)
def test_settings_refuse_unsafe_names(raw: Mapping[str, object]) -> None:
    with pytest.raises(ValueError, match="pattern"):
        Settings.model_validate(raw)


def test_bucket_policy_denies_non_tls() -> None:
    stmt = json.loads(infra.tls_only_policy("r049-bucket"))["Statement"][0]
    assert stmt["Effect"] == "Deny"
    assert stmt["Condition"] == {"Bool": {"aws:SecureTransport": "false"}}
    assert stmt["Resource"] == ["arn:aws:s3:::r049-bucket", "arn:aws:s3:::r049-bucket/*"]


def test_workgroup_results_are_encrypted_on_create_and_on_rerun() -> None:
    created = RecordingAws()
    infra.create_workgroup(created, load_settings(None), "bucket")
    config = created.params_of("create_work_group")["Configuration"]
    assert isinstance(config, Mapping)
    result = config["ResultConfiguration"]
    assert isinstance(result, Mapping)
    assert result["EncryptionConfiguration"] == {"EncryptionOption": "SSE_S3"}
    already = ClientError(
        {"Error": {"Code": "InvalidRequestException", "Message": "WorkGroup is already created"}},
        "CreateWorkGroup",
    )
    exists = RecordingAws(raises=already)
    infra.create_workgroup(exists, load_settings(None), "bucket")
    updates = exists.params_of("update_work_group")["ConfigurationUpdates"]
    assert isinstance(updates, Mapping)
    result_updates = updates["ResultConfigurationUpdates"]
    assert isinstance(result_updates, Mapping)
    assert result_updates["EncryptionConfiguration"] == {"EncryptionOption": "SSE_S3"}


class StuckAthena(AthenaFake):
    """A query that never leaves RUNNING."""

    def call(self, service: str, operation: str, **params: object) -> Mapping[str, object]:
        if operation == "get_query_execution":
            self.calls.append((operation, params))
            return {"QueryExecution": {"Status": {"State": "RUNNING"}}}
        return super().call(service, operation, **params)


def test_tool_stops_a_query_that_runs_past_the_deadline(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr("r049.ask.QUERY_TIMEOUT_S", 0)
    fake = StuckAthena()
    out = make_athena_tool(fake, load_settings(None))("SELECT 1")
    assert out.startswith("Query stopped")
    assert ("stop_query_execution", {"QueryExecutionId": "q-1"}) in fake.calls


def test_discovery_mode_reads_without_writing() -> None:
    fake = FakeAws({"get_catalog_discovery": {}})
    assert infra.discovery_mode(fake) == "OPTED_OUT"
    assert fake.calls == ["glue.get_catalog_discovery"]
