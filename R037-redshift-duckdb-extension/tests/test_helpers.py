#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Unit tests for run_sql.py and verify_compare.py (standard library only; no DuckDB needed)."""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)

import run_sql  # noqa: E402
import verify_compare  # noqa: E402


class SplitTests(unittest.TestCase):
    def test_comments_and_statements(self):
        items = run_sql.split_statements("-- hello\nSELECT 1;\n\n-- two\nSELECT\n  2;\n")
        self.assertEqual(items, [("comment", "hello"), ("sql", "SELECT 1"), ("comment", "two"), ("sql", "SELECT\n  2")])

    def test_semicolon_inside_dollar_quotes_does_not_split(self):
        sql = "SELECT * FROM redshift_query('rs', $$SELECT 1;\nSELECT 2$$);\n"
        items = run_sql.split_statements(sql)
        self.assertEqual(len(items), 1)
        self.assertTrue(items[0][1].endswith("$$)"))

    def test_every_shipped_sql_file_splits_cleanly(self):
        for root, _, files in os.walk(os.path.join(HERE, "sql")):
            for f in files:
                text = open(os.path.join(root, f)).read()
                for kind, body in run_sql.split_statements(text):
                    if kind == "sql":
                        self.assertEqual(body.count("$$") % 2, 0, f)
                        self.assertNotIn("?", body, "%s: the driver rewrites ? into a parameter marker" % f)


class RenderTests(unittest.TestCase):
    def test_placeholders(self):
        self.assertEqual(run_sql.render("A ${REGION} B", {"REGION": "us-east-1"}), "A us-east-1 B")

    def test_dollar_params_are_left_alone(self):
        self.assertEqual(run_sql.render("WHERE a = $1 AND b = $2::date", {}), "WHERE a = $1 AND b = $2::date")

    def test_missing_placeholder_fails(self):
        with self.assertRaises(KeyError):
            run_sql.render("${WORKGROUP}", {})


class ValueTests(unittest.TestCase):
    def test_quote_in_a_name_is_refused(self):
        with self.assertRaises(ValueError):
            run_sql.render("WORKGROUP '${WORKGROUP}'", {"WORKGROUP": "wg', SECRET 'x"})

    def test_quote_in_a_path_is_doubled(self):
        self.assertEqual(run_sql.render("'${OUT_DIR}/a'", {"OUT_DIR": "/data/it's"}), "'/data/it''s/a'")

    def test_credential_must_be_a_known_clause(self):
        ok = "CREDENTIAL_PROVIDER profile, PROFILE 'demo-1'"
        self.assertEqual(run_sql.render("${CREDENTIAL}", {"CREDENTIAL": ok}), ok)
        with self.assertRaises(ValueError):
            run_sql.render("${CREDENTIAL}", {"CREDENTIAL": "CREDENTIAL_PROVIDER profile, PROFILE 'x'); COPY t TO '/tmp/y"})


class AttachShapeTests(unittest.TestCase):
    def test_attach_uses_documented_options(self):
        text = open(os.path.join(HERE, "sql", "02_attach.sql")).read()
        stmt = [b for k, b in run_sql.split_statements(text) if k == "sql" and b.startswith("ATTACH")][0]
        out = run_sql.render(stmt, {"WORKGROUP": "wg", "ACCOUNT_ID": "123456789012", "REGION": "us-east-1",
                                    "DATABASE": "dev", "CREDENTIAL": "CREDENTIAL_PROVIDER aws_default_chain"})
        self.assertEqual(out, "ATTACH '' AS rs (TYPE redshift, WORKGROUP 'wg', ACCOUNT_ID '123456789012', "
                              "REGION 'us-east-1', DATABASE 'dev', CREDENTIAL_PROVIDER aws_default_chain)")


class CompareTests(unittest.TestCase):
    def test_data_api_record_parsing(self):
        doc = {"Records": [[{"longValue": 4}, {"longValue": 24}, {"stringValue": "12675.13"}]]}
        self.assertEqual(verify_compare.expected_from_result(doc), (4, 24, 12675.13))

    def test_double_value(self):
        doc = {"Records": [[{"longValue": 2}, {"longValue": 3}, {"doubleValue": 35.75}]]}
        self.assertEqual(verify_compare.expected_from_result(doc), (2, 3, 35.75))

    def test_unknown_cell_type(self):
        with self.assertRaises(ValueError):
            verify_compare.cell({"isNull": True})


class TableFormatTests(unittest.TestCase):
    def test_format(self):
        self.assertEqual(run_sql.format_table(["a", "bb"], [(1, None)]), "a  bb  \n-  ----\n1  NULL")


if __name__ == "__main__":
    unittest.main(verbosity=0)
