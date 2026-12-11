#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline unit tests for tools/journal.py and tools/chat.py. Standard library only, no AWS calls."""
import io
import json
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(HERE, "tools"))
import chat  # noqa: E402
import journal  # noqa: E402

FIX = os.path.join(HERE, "tests", "fixtures")


class JournalTests(unittest.TestCase):
    def setUp(self):
        self.recs = journal.records(os.path.join(FIX, "journal.json"))

    def test_finds_plan_with_three_stages(self):
        plan = journal.latest_plan(self.recs)
        self.assertIsNotNone(plan)
        self.assertEqual(len(plan["staged_plan"]["stages"]), 3)

    def test_stage_one_is_a_manual_lambda_change(self):
        act = journal.latest_plan(self.recs)["staged_plan"]["stages"][0]["actions"][0]
        self.assertIn("lambda:update_function_configuration is denied", act["cannot_execute"])
        self.assertIn("PAYMENT_MODE=live", act["manual_command"])

    def test_print_plan_marks_manual_and_agent_changes(self):
        buf = io.StringIO()
        with redirect_stdout(buf):
            n = journal.print_plan(journal.latest_plan(self.recs))
        out = buf.getvalue()
        self.assertEqual(n, 3)
        self.assertIn("change MANUAL", out)
        self.assertIn("change agent ", out)

    def test_findings_and_last_text(self):
        self.assertTrue(any("PAYMENT_MODE" in t for t in journal.findings(self.recs)))
        self.assertTrue(journal.last_text(self.recs))

    def test_has_plan_exit_codes(self):
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump({"records": [{"createdAt": "x", "content": "not json"}]}, f)
        sys.argv = ["journal.py", "has-plan", f.name]
        self.assertEqual(journal.main(), 1)
        sys.argv = ["journal.py", "has-plan", os.path.join(FIX, "journal.json")]
        self.assertEqual(journal.main(), 0)
        os.unlink(f.name)


class ChatStreamTests(unittest.TestCase):
    def test_extracts_the_approval_request(self):
        events = [json.loads(l) for l in open(os.path.join(FIX, "chat-approval.jsonl"))]
        old = chat.OUT
        chat.OUT = tempfile.mkdtemp()
        try:
            buf = io.StringIO()
            with redirect_stdout(buf):
                ap = chat.stream({"events": events}, "test")
        finally:
            chat.OUT = old
        self.assertIsNotNone(ap)
        d = ap["data"]
        self.assertEqual(d["tool"], "use_aws")
        pins = d["options"][0]["argument_pins"]
        self.assertEqual(pins["operation"], "sqs:start_message_move_task")
        self.assertTrue(pins["SourceArn"].endswith(":r080-orders-dlq"))
        self.assertTrue(d["role_arn"].endswith(":role/r080-DevOpsAgent-ElevatedAction"))
        self.assertTrue(ap["interrupt_id"].startswith("v1:before_tool_call:"))
        self.assertIn("[tool] use_aws", buf.getvalue())


class ApprovalCheckTests(unittest.TestCase):
    DLQ = "arn:aws:sqs:us-east-1:123456789012:r080-orders-dlq"
    QUEUE = "arn:aws:sqs:us-east-1:123456789012:r080-orders"
    ROLE = "r080-DevOpsAgent-ElevatedAction"

    def setUp(self):
        events = [json.loads(l) for l in open(os.path.join(FIX, "chat-approval.jsonl"))]
        old = chat.OUT
        chat.OUT = tempfile.mkdtemp()
        try:
            with redirect_stdout(io.StringIO()):
                self.p = chat.stream({"events": events}, "test")["data"]
        finally:
            chat.OUT = old

    def test_fixture_redrive_is_accepted(self):
        self.assertEqual(chat.approval_problems(self.p, self.DLQ, self.QUEUE, self.ROLE), [])

    def test_other_source_queue_is_refused(self):
        p = json.loads(json.dumps(self.p))
        p["options"][0]["argument_pins"]["SourceArn"] = "arn:aws:sqs:us-east-1:123456789012:someone-elses-queue"
        self.assertTrue(any("SourceArn" in m for m in chat.approval_problems(p, self.DLQ, self.QUEUE, self.ROLE)))

    def test_other_operation_is_refused(self):
        p = json.loads(json.dumps(self.p))
        p["options"][0]["argument_pins"]["operation"] = "lambda:update_function_configuration"
        self.assertTrue(any("operation" in m for m in chat.approval_problems(p, self.DLQ, self.QUEUE, self.ROLE)))

    def test_non_plain_option_and_other_role_are_refused(self):
        p = json.loads(json.dumps(self.p))
        p["options"][0]["display_text"] = "Always allow"
        p["role_arn"] = "arn:aws:iam::123456789012:role/Admin"
        problems = chat.approval_problems(p, self.DLQ, self.QUEUE, self.ROLE)
        self.assertTrue(any("Approve" in m for m in problems))
        self.assertTrue(any("role" in m for m in problems))


if __name__ == "__main__":
    unittest.main(verbosity=1)
