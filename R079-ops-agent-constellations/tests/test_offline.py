#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline unit tests for tools/connections.py and tools/journal.py. Standard library only, no AWS calls."""
import io
import os
import sys
import unittest
from contextlib import redirect_stdout

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(HERE, "tools"))
import connections  # noqa: E402
import journal  # noqa: E402

T = os.path.join(HERE, "tests")
ASSOC = os.path.join(T, "associations-fixture.json")


class ConnectionTests(unittest.TestCase):
    def test_only_agentspace_associations_are_sides(self):
        s = connections.sides(ASSOC)
        self.assertEqual(len(s), 2)
        self.assertEqual({x["relationship"] for x in s}, {"lead"})

    def test_count_counts_valid_sides_only(self):
        sys.argv = ["connections.py", "count", "lead=" + ASSOC]
        buf = io.StringIO()
        with redirect_stdout(buf):
            connections.main()
        self.assertEqual(buf.getvalue().strip(), "1")

    def test_show_names_target_and_status(self):
        sys.argv = ["connections.py", "show", "lead=" + ASSOC]
        buf = io.StringIO()
        with redirect_stdout(buf):
            connections.main()
        self.assertIn("is the lead", buf.getvalue())
        self.assertIn("checkout-1", buf.getvalue())
        self.assertIn("status=pending-confirmation", buf.getvalue())


class JournalTests(unittest.TestCase):
    def test_summary_reads_findings(self):
        recs = journal.records(os.path.join(T, "journal-fixture.json"))
        self.assertTrue(len(journal.findings(recs)) >= 1)


if __name__ == "__main__":
    unittest.main()
