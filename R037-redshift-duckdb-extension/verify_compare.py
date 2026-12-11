#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Compare out.parquet with a pure-Redshift aggregate read through the Data API.

  verify_compare.py OUT.parquet STATEMENT_RESULT.json

STATEMENT_RESULT.json is the output of `aws redshift-data get-statement-result` for
  SELECT COUNT(DISTINCT region_code), COUNT(*), SUM(amount) FROM r037_sales
"""
import json
import sys


def cell(c):
    for key in ("longValue", "doubleValue", "stringValue"):
        if key in c:
            return float(c[key])
    raise ValueError("unexpected Data API cell: %r" % (c,))


def expected_from_result(doc):
    row = doc["Records"][0]
    return int(cell(row[0])), int(cell(row[1])), round(cell(row[2]), 2)


def main():
    import duckdb

    parquet, result = sys.argv[1], sys.argv[2]
    with open(result) as f:
        regions, orders, revenue = expected_from_result(json.load(f))
    got = duckdb.connect().execute(
        "SELECT count(*), sum(orders), round(sum(revenue)::DOUBLE, 2) FROM read_parquet(?)", [parquet]
    ).fetchone()
    print("Redshift (Data API): regions=%d orders=%d revenue=%.2f" % (regions, orders, revenue))
    print("out.parquet        : regions=%d orders=%d revenue=%.2f" % (got[0], got[1], got[2]))
    if (got[0], int(got[1]), float(got[2])) != (regions, orders, revenue):
        print("MISMATCH")
        sys.exit(1)
    print("MATCH")


if __name__ == "__main__":
    main()
