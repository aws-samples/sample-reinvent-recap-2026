# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Stopwatch for the Redshift Data API: time from first request to first result.

Subcommands:
  activate                       GetExpressConfiguration (activates express in this Region; free)
  query  --path express|classic  run two statements, print timings, write out/<path>.json
  summary                        print the side-by-side table from out/*.json
  check  --parquet FILE          the Verification check: FINISHED, rows = Parquet rows, a time
"""

from __future__ import annotations

import argparse
import sys
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from enum import StrEnum
from pathlib import Path
from typing import TYPE_CHECKING, Final, Literal

import boto3
from botocore.exceptions import ClientError
from pydantic import BaseModel, ConfigDict

from make_parquet import parquet_rows

if TYPE_CHECKING:
    from mypy_boto3_redshift_data.client import RedshiftDataAPIServiceClient
    from mypy_boto3_redshift_data.type_defs import FieldTypeDef

EXPRESS_ENDPOINT: Final[str] = "express-default"
DATABASE: Final[str] = "dev"
POLL_SECONDS: Final[float] = 0.2
TIMEOUT_SECONDS: Final[float] = 300.0
HELLO_SQL: Final[str] = "SELECT current_user"

Clock = Callable[[], float]
Sleep = Callable[[float], None]
Scalar = int | float | str | bool | None
PathName = Literal["express", "classic"]


class Status(StrEnum):
    SUBMITTED = "SUBMITTED"
    PICKED = "PICKED"
    STARTED = "STARTED"
    FINISHED = "FINISHED"
    FAILED = "FAILED"
    ABORTED = "ABORTED"

    @property
    def terminal(self) -> bool:
        return self in (Status.FINISHED, Status.FAILED, Status.ABORTED)


@dataclass(frozen=True, slots=True)
class Outcome:
    """One statement, start to finish. `seconds` covers submit, wait and result fetch."""

    statement_id: str
    status: Status
    seconds: float
    records: tuple[tuple[Scalar, ...], ...]
    error: str


class PathResult(BaseModel):
    """What one path measured. The JSON contract a frontend can read from out/<path>.json."""

    model_config = ConfigDict(frozen=True, extra="forbid")

    path: PathName
    target: str
    setup_seconds: float | None
    first_result_seconds: float
    glue_query_seconds: float
    status: Status
    db_user: str
    rows_counted: int
    expected_rows: int
    avg_bounty_crowns: float
    networking: str
    extra_setup: str


def quote_ident(name: str) -> str:
    """A SQL delimited identifier: wrap in double quotes and double any quote inside."""
    escaped = name.replace('"', '""')
    return f'"{escaped}"'


def grant_sql(db_user: str) -> str:
    """The one GRANT a classic workgroup needs before an IAM user can read awsdatacatalog."""
    return f"GRANT USAGE ON DATABASE awsdatacatalog TO {quote_ident(db_user)}"


def glue_sql(database: str, table: str) -> str:
    return (
        "SELECT count(*) AS contracts, avg(bounty_crowns) AS avg_bounty "
        f"FROM {quote_ident('awsdatacatalog')}.{quote_ident(database)}.{quote_ident(table)}"
    )


def scalar(field: FieldTypeDef) -> Scalar:
    """One Data API field to a Python value. The service sets exactly one key per field."""
    if field.get("isNull"):
        return None
    if "longValue" in field:
        return field["longValue"]
    if "doubleValue" in field:
        return field["doubleValue"]
    if "stringValue" in field:
        return field["stringValue"]
    if "booleanValue" in field:
        return field["booleanValue"]
    raise ValueError(f"unsupported Data API field: {sorted(field)}")


def as_float(value: Scalar) -> float:
    match value:
        case bool() | None:
            raise ValueError(f"expected a number, got {value!r}")
        case int() | float():
            return float(value)
        case str():
            return float(value)


def run_statement(
    client: RedshiftDataAPIServiceClient,
    sql: str,
    workgroup: str,
    clock: Clock = time.perf_counter,
    sleep: Sleep = time.sleep,
    timeout: float = TIMEOUT_SECONDS,
    secret_arn: str = "",
) -> Outcome:
    """Submit `sql`, poll to a terminal status, fetch rows.

    Without `secret_arn` the call signs in with your IAM identity: no secret, no database user.
    That is the only way express accepts. `secret_arn` is for the classic path's admin GRANT.
    """
    start = clock()
    if secret_arn:
        submitted = client.execute_statement(
            Sql=sql, WorkgroupName=workgroup, Database=DATABASE, SecretArn=secret_arn
        )
    else:
        submitted = client.execute_statement(Sql=sql, WorkgroupName=workgroup, Database=DATABASE)
    statement_id = submitted["Id"]
    while True:
        described = client.describe_statement(Id=statement_id)
        status = Status(described["Status"])
        if status.terminal:
            break
        if clock() - start > timeout:
            client.cancel_statement(Id=statement_id)
            return Outcome(statement_id, status, clock() - start, (), f"timed out after {timeout}s")
        sleep(POLL_SECONDS)
    if status is not Status.FINISHED:
        return Outcome(statement_id, status, clock() - start, (), described.get("Error", ""))
    if not described.get("HasResultSet", False):
        return Outcome(statement_id, status, clock() - start, (), "")
    result = client.get_statement_result(Id=statement_id)
    records = tuple(tuple(scalar(f) for f in row) for row in result["Records"])
    return Outcome(statement_id, status, clock() - start, records, "")


def show(label: str, outcome: Outcome) -> None:
    print(
        f"  {label:<30} {outcome.status.value:<9} {outcome.seconds:7.2f} s"
        f"   id {outcome.statement_id}"
    )
    if outcome.error:
        print(f"  error: {outcome.error}")


def cmd_activate(region: str) -> int:
    client = boto3.client("redshift-serverless", region_name=region)
    start = time.perf_counter()
    config = client.get_express_configuration()["expressConfiguration"]
    seconds = time.perf_counter() - start
    endpoint = config.get("endpoint", {})
    print(f"express configuration: {config.get('workgroupName', '?')} in {region}")
    print(f"  endpoint     {endpoint.get('address', '?')}:{endpoint.get('port', '?')}")
    print(f"  maxCapacity  {config.get('maxCapacity', 'not set (scales to 512 RPU)')}")
    print(f"  call took    {seconds:.2f} s")
    return 0


def build_result(
    path: PathName,
    target: str,
    setup_seconds: float | None,
    hello: Outcome,
    glue: Outcome,
    expected_rows: int,
    networking: str,
    extra_setup: str,
) -> PathResult:
    """Combine the two statements. Raises ValueError when the rows have the wrong shape."""
    if len(hello.records) != 1 or len(glue.records) != 1 or len(glue.records[0]) != 2:
        raise ValueError(f"unexpected result shape: hello={hello.records!r} glue={glue.records!r}")
    count, avg = glue.records[0]
    return PathResult(
        path=path,
        target=target,
        setup_seconds=setup_seconds,
        first_result_seconds=round(hello.seconds, 2),
        glue_query_seconds=round(glue.seconds, 2),
        status=glue.status,
        db_user=str(hello.records[0][0]),
        rows_counted=int(as_float(count)),
        expected_rows=expected_rows,
        avg_bounty_crowns=round(as_float(avg), 2),
        networking=networking,
        extra_setup=extra_setup,
    )


def cmd_query(args: argparse.Namespace) -> int:
    path: PathName = args.path
    target = EXPRESS_ENDPOINT if path == "express" else args.workgroup
    client = boto3.client("redshift-data", region_name=args.region)
    print(f"[{path}] target {target}, timer started")
    try:
        hello = run_statement(client, HELLO_SQL, target)
        show(HELLO_SQL, hello)
        if hello.status is not Status.FINISHED:
            return 1
        if args.admin_secret_arn:
            db_user = str(hello.records[0][0])
            grant = run_statement(
                client, grant_sql(db_user), target, secret_arn=args.admin_secret_arn
            )
            show(f"GRANT to {db_user} (as admin)", grant)
            if grant.status is not Status.FINISHED:
                return 1
        glue = run_statement(client, glue_sql(args.glue_database, args.glue_table), target)
        show("count/avg over Glue", glue)
    except ClientError as err:
        message = err.response.get("Error", {}).get("Message", str(err))
        print(f"[{path}] Data API refused the call: {message}", file=sys.stderr)
        if "not activated" in message:
            print("  run ./setup.sh first: it activates express in this Region.", file=sys.stderr)
        return 1
    if glue.status is not Status.FINISHED:
        return 1
    result = build_result(
        path,
        target,
        args.setup_seconds,
        hello,
        glue,
        args.expected_rows,
        args.networking,
        args.extra_setup,
    )
    match_word = "MATCH" if result.rows_counted == result.expected_rows else "MISMATCH"
    print(
        f"[{path}] {result.status.value}: {result.rows_counted} rows "
        f"(Parquet file has {result.expected_rows}, {match_word}), "
        f"avg bounty {result.avg_bounty_crowns} crowns, db user {result.db_user}"
    )
    out = Path(args.out_dir) / f"{path}.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(result.model_dump_json(indent=2) + "\n")
    return 0 if match_word == "MATCH" else 1


def load_results(out_dir: Path) -> tuple[PathResult, ...]:
    order = ("express", "classic")
    files = (out_dir / f"{name}.json" for name in order)
    return tuple(PathResult.model_validate_json(f.read_text()) for f in files if f.exists())


def render_summary(results: Sequence[PathResult]) -> str:
    header = (
        "path",
        "setup s",
        "first result s",
        "Glue query s",
        "rows",
        "networking",
        "other setup",
    )
    rows = [header]
    for r in results:
        setup = "-" if r.setup_seconds is None else f"{r.setup_seconds:.1f}"
        rows.append(
            (
                r.path,
                setup,
                f"{r.first_result_seconds:.2f}",
                f"{r.glue_query_seconds:.2f}",
                str(r.rows_counted),
                r.networking,
                r.extra_setup,
            )
        )
    widths = [max(len(row[i]) for row in rows) for i in range(len(header))]
    lines = ["  ".join(cell.ljust(w) for cell, w in zip(row, widths, strict=True)) for row in rows]
    lines.insert(1, "  ".join("-" * w for w in widths))
    return "\n".join(line.rstrip() for line in lines)


def problems(result: PathResult, parquet_rows: int) -> tuple[str, ...]:
    """Everything the Verification check would fail on. Empty tuple means PASS."""
    found: list[str] = []
    if result.status is not Status.FINISHED:
        found.append(f"{result.path}: status {result.status.value}, expected FINISHED")
    if result.rows_counted != parquet_rows:
        found.append(
            f"{result.path}: counted {result.rows_counted} rows, Parquet has {parquet_rows}"
        )
    if result.first_result_seconds <= 0 or result.glue_query_seconds <= 0:
        found.append(f"{result.path}: missing elapsed time")
    return tuple(found)


def cmd_check(out_dir: Path, parquet: Path) -> int:
    results = load_results(out_dir)
    if not any(r.path == "express" for r in results):
        print(f"FAIL no {out_dir / 'express.json'}: run ./run.sh first")
        return 1
    rows = parquet_rows(parquet)
    failed = False
    for r in results:
        found = problems(r, rows)
        failed = failed or bool(found)
        for line in found:
            print(f"FAIL {line}")
        if not found:
            print(
                f"PASS {r.path}: {r.status.value}, {r.rows_counted} rows = Parquet {rows}, "
                f"first result {r.first_result_seconds:.2f} s, "
                f"Glue query {r.glue_query_seconds:.2f} s"
            )
    return 1 if failed else 0


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0] if __doc__ else None)
    sub = parser.add_subparsers(dest="command", required=True)
    activate = sub.add_parser("activate")
    activate.add_argument("--region", required=True)
    query = sub.add_parser("query")
    query.add_argument("--path", choices=("express", "classic"), required=True)
    query.add_argument("--region", required=True)
    query.add_argument("--workgroup", default="")
    query.add_argument("--glue-database", required=True)
    query.add_argument("--glue-table", required=True)
    query.add_argument("--expected-rows", type=int, required=True)
    query.add_argument("--setup-seconds", type=float, default=None)
    query.add_argument("--networking", default="none")
    query.add_argument("--extra-setup", default="none")
    query.add_argument("--admin-secret-arn", default="")
    query.add_argument("--out-dir", default="out")
    summary = sub.add_parser("summary")
    summary.add_argument("--out-dir", default="out")
    check = sub.add_parser("check")
    check.add_argument("--out-dir", default="out")
    check.add_argument("--parquet", required=True)
    args = parser.parse_args(argv)
    if args.command == "query" and args.path == "classic" and not args.workgroup:
        parser.error("--path classic needs --workgroup")
    return args


def main(argv: Sequence[str]) -> int:
    args = parse_args(argv)
    match args.command:
        case "activate":
            return cmd_activate(args.region)
        case "query":
            return cmd_query(args)
        case "summary":
            results = load_results(Path(args.out_dir))
            if not results:
                print("no results yet: run ./run.sh", file=sys.stderr)
                return 1
            print(render_summary(results))
            return 0
        case "check":
            return cmd_check(Path(args.out_dir), Path(args.parquet))
        case _:
            raise AssertionError(args.command)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
