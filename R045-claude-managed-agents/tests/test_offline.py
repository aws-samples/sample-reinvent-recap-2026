#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline unit tests (standard library only): SSE parsing, event formatting, SigV4 shape,
request bodies against the documented rules, and the summary checker."""
import datetime
import json
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "src"))
sys.path.insert(0, os.path.join(ROOT, "data"))
import check_summary  # noqa: E402
import cma  # noqa: E402
import make_sales  # noqa: E402
import run_agent  # noqa: E402


class SseTests(unittest.TestCase):
    def test_parse(self):
        lines = [b": connected\n", b"\n", b"event: message\n",
                 b'data: {"id":"sevt_1","type":"session.status_running"}\n', b"\n", b":keepalive\n"]
        out = list(cma.parse_sse(lines))
        self.assertEqual([None, {"id": "sevt_1", "type": "session.status_running"}, None], out)


class FormatTests(unittest.TestCase):
    def test_lines(self):
        self.assertEqual("STATUS  idle (end_turn)",
                         cma.format_event({"type": "session.status_idle", "stop_reason": {"type": "end_turn"}}))
        self.assertTrue(cma.format_event({"type": "agent.tool_use", "name": "bash",
                                          "input": {"command": "ls /mnt/inputs"}}).startswith("TOOL    bash: ls"))
        self.assertIn("(error)", cma.format_event({"type": "user.tool_result", "is_error": True, "content": "x"}))
        self.assertIsNone(cma.format_event({"type": "span.model_request_end"}))


class SignTests(unittest.TestCase):
    creds = {"key": "AKIDEXAMPLE", "secret": "secret", "token": "tok"}  # nosec B105  # pragma: allowlist secret
    now = datetime.datetime(2026, 12, 1, 12, 0, 0)

    def test_headers_and_determinism(self):
        url = "https://bedrock.us-east-1.amazonaws.com/anthropic/v1/agents?limit=5"
        a = cma.sign("GET", url, None, self.creds, "us-east-1", self.now)
        b = cma.sign("GET", url, None, self.creds, "us-east-1", self.now)
        self.assertEqual(a, b)
        self.assertIn("Credential=AKIDEXAMPLE/20261201/us-east-1/bedrock/aws4_request", a["Authorization"])  # pragma: allowlist secret
        self.assertIn("SignedHeaders=host;x-amz-date;x-amz-security-token", a["Authorization"])
        self.assertEqual("managed-agents-2026-04-01", a["anthropic-beta"])
        self.assertEqual("2023-06-01", a["anthropic-version"])

    def test_default_clock_is_utc_and_warning_free(self):
        import warnings
        url = "https://bedrock.us-east-1.amazonaws.com/anthropic/v1/agents"
        with warnings.catch_warnings():
            warnings.simplefilter("error", DeprecationWarning)
            h = cma.sign("GET", url, None, self.creds, "us-east-1")
        self.assertRegex(h["x-amz-date"], r"^\d{8}T\d{6}Z$")

    def test_body_changes_signature(self):
        url = "https://bedrock.us-east-1.amazonaws.com/anthropic/v1/agents"
        s1 = cma.sign("POST", url, b"{}", self.creds, "us-east-1", self.now)["Authorization"]
        s2 = cma.sign("POST", url, b'{"a":1}', self.creds, "us-east-1", self.now)["Authorization"]
        self.assertNotEqual(s1, s2)


class BodyTests(unittest.TestCase):
    def test_agent(self):
        b = run_agent.agent_body("arn:aws:iam::1:role/ClaudeManagedAgentsSessionRole", "us.anthropic.claude-haiku-5-5", "r045-cma")
        self.assertEqual("aws_role", b["execution_identity"]["type"])
        self.assertNotIn("role_arn", b)  # the docs: a body can't name both forms
        self.assertRegex(b["model"], r"^(us|eu|global|jp|au|in)\.anthropic\.")  # geography prefix required
        self.assertEqual("agent_toolset_20260401", b["tools"][0]["type"])

    def test_session_resources_follow_the_documented_rules(self):
        b = run_agent.session_body("agent_x", "arn:aws:bedrock-agentcore:us-east-1:1:runtime/r", "bkt", "us-east-1", "r045-cma")
        paths = [r["mount_path"] for r in b["resources"]]
        for r in b["resources"]:
            self.assertEqual("s3_mount", r["type"])
            self.assertTrue(r["mount_path"].startswith("/mnt/") and not r["mount_path"].startswith("/mnt/workspace"))
            self.assertTrue(r["s3_uri"].endswith("/"))
        self.assertEqual(2, len(set(paths)))
        out = [r for r in b["resources"] if r.get("is_output")][0]
        self.assertEqual("read_write", out["mount_as"])
        self.assertIn("{session_id}", out["s3_uri"])
        self.assertTrue(b["title"].startswith("r045-cma"))  # cleanup.py matches on this prefix


class CleanupOwnershipTests(unittest.TestCase):
    """cleanup.py touches only the exact agent name and session title this demo creates."""

    def test_matches_exact_names_only(self):
        import cleanup
        p = "r045-cma"
        self.assertTrue(cleanup.owned_agent({"name": run_agent.agent_name(p)}, p))
        self.assertTrue(cleanup.owned_session({"title": run_agent.session_title(p)}, p))
        # Same prefix, different thing: not ours.
        self.assertFalse(cleanup.owned_agent({"name": "r045-cma-billing-bot"}, p))
        self.assertFalse(cleanup.owned_agent({"name": "r045-cma"}, p))
        self.assertFalse(cleanup.owned_session({"title": "r045-cma customer escalation"}, p))
        self.assertFalse(cleanup.owned_session({"title": None}, p))
        self.assertFalse(cleanup.owned_agent({}, p))

    def test_bodies_use_the_names_cleanup_matches(self):
        p = "r045-cma"
        self.assertEqual(run_agent.agent_name(p), run_agent.agent_body("arn", "m", p)["name"])
        self.assertEqual(run_agent.session_title(p), run_agent.session_body("a", "r", "b", "us-east-1", p)["title"])


class SummaryTests(unittest.TestCase):
    def test_top3_and_check(self):
        top = check_summary.top3(os.path.join(ROOT, "data", "sales.csv"))
        self.assertEqual(3, len(top))
        good = "\n".join(f"| {n} | ${t:,.2f} |" for n, t in top)
        self.assertEqual([], check_summary.check(top, good))
        self.assertTrue(check_summary.check(top, good.replace(top[0][0], "Nothing")))
        swapped = "\n".join(f"| {n} | ${t:,.2f} |" for n, t in reversed(top))
        self.assertTrue(check_summary.check(top, swapped))

    def test_data_is_deterministic(self):
        self.assertEqual(list(make_sales.rows()), list(make_sales.rows()))
        self.assertEqual(600, len(list(make_sales.rows())))


if __name__ == "__main__":
    unittest.main(verbosity=1)
