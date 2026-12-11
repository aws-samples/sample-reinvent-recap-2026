# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from __future__ import annotations

from collections.abc import Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, cast

import pyarrow.parquet as pq
import pytest

from make_parquet import generate, parquet_rows, to_table
from timed_query import (
    EXPRESS_ENDPOINT,
    Outcome,
    PathResult,
    Status,
    build_result,
    glue_sql,
    grant_sql,
    load_results,
    parse_args,
    problems,
    render_summary,
    run_statement,
    scalar,
)

if TYPE_CHECKING:
    from mypy_boto3_redshift_data.client import RedshiftDataAPIServiceClient
    from mypy_boto3_redshift_data.type_defs import FieldTypeDef


@dataclass
class FakeDataApi:
    """Stub Data API: replays statuses, records every call."""

    statuses: Iterator[str]
    records: list[list[FieldTypeDef]]
    error: str = ""
    has_rows: bool = True
    calls: list[tuple[str, dict[str, str]]] = field(default_factory=list)

    def execute_statement(self, **kwargs: str) -> dict[str, str]:
        self.calls.append(("execute_statement", kwargs))
        return {"Id": "stmt-1"}

    def describe_statement(self, Id: str) -> dict[str, str | bool]:
        self.calls.append(("describe_statement", {"Id": Id}))
        return {"Status": next(self.statuses), "Error": self.error, "HasResultSet": self.has_rows}

    def get_statement_result(self, Id: str) -> dict[str, list[list[FieldTypeDef]]]:
        self.calls.append(("get_statement_result", {"Id": Id}))
        return {"Records": self.records}

    def cancel_statement(self, Id: str) -> dict[str, bool]:
        self.calls.append(("cancel_statement", {"Id": Id}))
        return {"Status": True}


class Ticker:
    def __init__(self, step: float) -> None:
        self.now = 0.0
        self.step = step

    def __call__(self) -> float:
        self.now += self.step
        return self.now


def client(fake: FakeDataApi) -> RedshiftDataAPIServiceClient:
    return cast("RedshiftDataAPIServiceClient", fake)


def test_express_call_passes_no_secret_and_no_db_user() -> None:
    fake = FakeDataApi(iter(["SUBMITTED", "STARTED", "FINISHED"]), [[{"longValue": 100000}]])
    out = run_statement(client(fake), "SELECT 1", EXPRESS_ENDPOINT, Ticker(0.5), lambda _: None)
    assert out.status is Status.FINISHED
    assert out.records == ((100000,),)
    name, kwargs = fake.calls[0]
    assert name == "execute_statement"
    assert kwargs == {"Sql": "SELECT 1", "WorkgroupName": "express-default", "Database": "dev"}
    assert out.seconds > 0


def test_failed_statement_returns_error_and_skips_result() -> None:
    fake = FakeDataApi(iter(["FAILED"]), [], error="table not found")
    out = run_statement(client(fake), "SELECT 1", EXPRESS_ENDPOINT, Ticker(0.1), lambda _: None)
    assert out.status is Status.FAILED
    assert out.error == "table not found"
    assert all(name != "get_statement_result" for name, _ in fake.calls)


def test_timeout_cancels_statement() -> None:
    fake = FakeDataApi(iter(["STARTED"] * 100), [])
    out = run_statement(client(fake), "SELECT 1", "wg", Ticker(10.0), lambda _: None, timeout=25.0)
    assert out.status is Status.STARTED
    assert ("cancel_statement", {"Id": "stmt-1"}) in fake.calls


@pytest.mark.parametrize(
    ("field_", "expected"),
    [
        ({"longValue": 7}, 7),
        ({"doubleValue": 1.5}, 1.5),
        ({"stringValue": "410.12"}, "410.12"),
        ({"isNull": True}, None),
    ],
)
def test_scalar(field_: FieldTypeDef, expected: int | float | str | None) -> None:
    assert scalar(field_) == expected


def test_scalar_rejects_unknown_field() -> None:
    with pytest.raises(ValueError, match="unsupported"):
        scalar({"blobValue": b"x"})


def outcome(records: tuple[tuple[int | float | str, ...], ...], seconds: float) -> Outcome:
    return Outcome("id", Status.FINISHED, seconds, records, "")


def test_build_result_and_check_pass() -> None:
    result = build_result(
        "express",
        EXPRESS_ENDPOINT,
        0,
        outcome((("IAMR:Admin",),), 2.345),
        outcome(((100000, "410.123"),), 3.2),
        100000,
        "none",
        "none",
    )
    assert result.rows_counted == 100000
    assert result.avg_bounty_crowns == 410.12
    assert result.first_result_seconds == 2.35
    assert problems(result, 100000) == ()
    assert problems(result, 99999) == ("express: counted 100000 rows, Parquet has 99999",)


def test_build_result_rejects_wrong_shape() -> None:
    with pytest.raises(ValueError, match="unexpected result shape"):
        build_result("express", "x", 0, outcome((), 1), outcome(((1,),), 1), 1, "none", "none")


def test_grant_with_secret_skips_result_fetch() -> None:
    fake = FakeDataApi(iter(["FINISHED"]), [], has_rows=False)
    sql = grant_sql('IAMR:Ad"min')
    assert sql == 'GRANT USAGE ON DATABASE awsdatacatalog TO "IAMR:Ad""min"'
    out = run_statement(client(fake), sql, "wg", Ticker(0.1), lambda _: None, secret_arn="arn:s")
    assert out.status is Status.FINISHED and out.records == ()
    assert fake.calls[0][1]["SecretArn"] == "arn:s"
    assert all(name != "get_statement_result" for name, _ in fake.calls)


def test_glue_sql_uses_three_part_name() -> None:
    assert '"awsdatacatalog"."db"."t"' in glue_sql("db", "t")


def test_glue_sql_escapes_quotes_in_identifiers() -> None:
    sql = glue_sql('d"b', 't"; DROP TABLE x; --')
    assert sql.endswith('"awsdatacatalog"."d""b"."t""; DROP TABLE x; --"')


def test_summary_round_trip(tmp_path: Path) -> None:
    express = PathResult(
        path="express",
        target="express-default",
        setup_seconds=0,
        first_result_seconds=2.1,
        glue_query_seconds=3.0,
        status=Status.FINISHED,
        db_user="IAMR:Admin",
        rows_counted=10,
        expected_rows=10,
        avg_bounty_crowns=1.0,
        networking="none",
        extra_setup="none",
    )
    classic = express.model_copy(
        update={"path": "classic", "setup_seconds": 180.0, "networking": "default VPC"}
    )
    (tmp_path / "express.json").write_text(express.model_dump_json())
    (tmp_path / "classic.json").write_text(classic.model_dump_json())
    loaded = load_results(tmp_path)
    assert [r.path for r in loaded] == ["express", "classic"]
    table = render_summary(loaded)
    assert "180.0" in table
    assert table.splitlines()[0].startswith("path")


def test_classic_needs_workgroup() -> None:
    base = [
        "query",
        "--region",
        "us-west-2",
        "--glue-database",
        "d",
        "--glue-table",
        "t",
        "--expected-rows",
        "1",
    ]
    with pytest.raises(SystemExit):
        parse_args([*base, "--path", "classic"])
    assert parse_args([*base, "--path", "express"]).workgroup == ""


def test_parquet_is_deterministic(tmp_path: Path) -> None:
    first = generate(500)
    assert first == generate(500)
    assert first.rows == 500
    out = tmp_path / "c.parquet"
    pq.write_table(to_table(first), out)
    assert parquet_rows(out) == 500


def test_generate_rejects_zero_rows() -> None:
    with pytest.raises(ValueError, match="positive"):
        generate(0)
