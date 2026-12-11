# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline unit tests for the demo's parsers and the project patcher. Standard library only."""

import io
import json
import os
import sys
import unittest
from contextlib import redirect_stdout

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "local"))
sys.path.insert(0, os.path.join(ROOT, "patches"))

import apply  # noqa: E402
import decisions  # noqa: E402
import fetch_release  # noqa: E402
import sse_text  # noqa: E402

# A local box's records.jsonl line (OTLP, attributes as key/value lists), trimmed.
LOCAL_LINE = json.dumps({"resourceLogs": [{"scopeLogs": [{"logRecords": [
    {"attributes": [
        {"key": "strands.box.policy.verdict", "value": {"stringValue": "deny"}},
        {"key": "strands.box.policy.action", "value": {"stringValue": "net:connect"}},
        {"key": "strands.box.policy.resource", "value": {"stringValue": "example.com:443"}},
        {"key": "strands.box.policy.rule", "value": {"stringValue": "<default-deny>"}},
        {"key": "strands.box.policy.cause", "value": {"stringValue": "no_match"}},
        {"key": "server.port", "value": {"intValue": "443"}}]},
    {"attributes": [{"key": "strands.box.policy.verdict", "value": {"stringValue": "permit"}},
                    {"key": "strands.box.policy.action", "value": {"stringValue": "fs:read"}},
                    {"key": "file.path", "value": {"stringValue": "/demo/x"}}]},
]}]}]})

# Two lines of `agentcore logs runtime` output from the real run on 7 December 2026 (trimmed):
# the same decision as a log record and as a span, with one request ID.
CW_ATTRS = {"strands.box.request.id": "egress-1-1796686797132814282-11",
            "strands.box.policy.action": "net:connect", "strands.box.policy.resource": "example.com:443",
            "strands.box.policy.verdict": "deny", "strands.box.policy.cause": "no_match",
            "strands.box.policy.rule": "<default-deny>", "server.address": "example.com"}
CW_LINES = [
    "2026-12-07T23:39:57.133Z  " + json.dumps({"eventName": "strands.box.policy.decision", "attributes": CW_ATTRS}),
    "2026-12-07T23:39:57.133Z  " + json.dumps({"name": "policy net:connect", "attributes": CW_ATTRS}),
    "not json at all",
]

SSE = [
    'data: {"event": {"contentBlockStart": {"start": {"toolUse": {"name": "fetch_site", "toolUseId": "1"}}, "contentBlockIndex": 1}}}',
    'data: {"event": {"contentBlockDelta": {"delta": {"text": "FETCH FAILED: Tunnel connection "}, "contentBlockIndex": 0}}}',
    'data: {"event": {"contentBlockDelta": {"delta": {"text": "failed: 403 Forbidden"}, "contentBlockIndex": 0}}}',
    'data: {"event": {"contentBlockDelta": {"delta": {"toolUse": {"input": "{}"}}, "contentBlockIndex": 1}}}',
    'data: {"event": {"metadata": {"usage": {"inputTokens": 813, "outputTokens": 151}}}}',
    "status=200 content-type=text/event-stream",
]

TEMPLATE_MAIN = "tools = []\n\n@tool\ndef add_numbers(a, b):\n    return a + b\n\ntools.append(add_numbers)\n\nrest()\n"
PROFILE = '[profile]\nname = "x"\n\n[egress.bedrock]\nsecret.ref = "aws://"\n'


class Decisions(unittest.TestCase):
    def test_local_records(self):
        got = list(decisions.decisions([LOCAL_LINE]))
        self.assertEqual(len(got), 2)
        self.assertEqual(decisions.describe(got[0], cause=True).split(),
                         ["deny", "net:connect", "example.com:443", "<default-deny>", "no_match"])
        self.assertEqual(got[0]["server.port"], "443")

    def test_cloudwatch_lines_dedup_by_request_id(self):
        got = list(decisions.decisions(CW_LINES))
        self.assertEqual(len(got), 1)
        self.assertEqual(got[0]["strands.box.policy.rule"], "<default-deny>")

    def test_same_request_id_keeps_connect_and_request(self):
        http = dict(CW_ATTRS, **{"strands.box.policy.action": "http:request"})
        lines = CW_LINES + ["t  " + json.dumps({"attributes": http})]
        actions = [a["strands.box.policy.action"] for a in decisions.decisions(lines)]
        self.assertEqual(actions, ["net:connect", "http:request"])

    def test_net_filter_and_exit_code(self):
        buf = io.StringIO()
        with redirect_stdout(buf):
            n = decisions.run(io.StringIO(LOCAL_LINE + "\n"), net_only=True, cause=False)
        self.assertEqual(n, 1)
        self.assertIn("example.com:443", buf.getvalue())
        self.assertNotIn("fs:read", buf.getvalue())


class Sse(unittest.TestCase):
    def test_joins_text_tools_usage(self):
        text, tools, usage = sse_text.parse(SSE)
        self.assertEqual(text, "FETCH FAILED: Tunnel connection failed: 403 Forbidden")
        self.assertEqual(tools, ["fetch_site"])
        self.assertEqual(usage["outputTokens"], 151)


class Patcher(unittest.TestCase):
    def test_add_tool_once(self):
        snippet = open(os.path.join(ROOT, "patches", "fetch_site_tool.py")).read()
        once = apply.add_tool(TEMPLATE_MAIN, snippet)
        self.assertIn("def fetch_site(", once)
        self.assertLess(once.index("tools.append(add_numbers)"), once.index("def fetch_site("))
        self.assertLess(once.index("tools.append(fetch_site)"), once.index("rest()"))
        self.assertEqual(apply.add_tool(once, snippet), once)

    def test_add_tool_refuses_unknown_template(self):
        with self.assertRaises(ValueError):
            apply.add_tool("print('hi')\n", "x")

    def test_allow_then_deny_round_trip(self):
        snippet = open(os.path.join(ROOT, "patches", "profile_allow_github.toml")).read()
        allowed = apply.allow_github(PROFILE, snippet)
        self.assertIn('[egress.github]\ndestinations = ["api.github.com"]', allowed)
        self.assertEqual(apply.allow_github(allowed, snippet), allowed)
        self.assertEqual(apply.deny_github(allowed), PROFILE)

    def test_deny_keeps_following_tables(self):
        p = PROFILE + '\n[egress.github]\ndestinations = ["api.github.com"]\n\n[agent.env]\nA = "1"\n'
        out = apply.deny_github(p)
        self.assertNotIn("api.github.com", out)
        self.assertIn('[agent.env]\nA = "1"', out)

    def test_settings(self):
        spec = {"runtimes": [{"name": "agent", "tags": {"agentcore:template": "t"}}],
                "memories": [{"name": "m"}],
                "agentCoreGateways": [{"name": "g", "enableApplicationLogs": True}]}
        out = apply.set_settings(spec)
        self.assertEqual(out["runtimes"][0]["tags"], {"agentcore:template": "t", "demo": "reinvent-2026-recap"})
        self.assertEqual(out["memories"][0]["tags"]["demo"], "reinvent-2026-recap")
        self.assertFalse(out["agentCoreGateways"][0]["enableApplicationLogs"])


class Release(unittest.TestCase):
    def _tar(self, root, members):
        import tarfile
        path = os.path.join(root, "a.tar.gz")
        with tarfile.open(path, "w:gz") as t:
            for name, kind in members:
                info = tarfile.TarInfo(name)
                if kind == "file":
                    data = b"x"
                    info.size = len(data)
                    t.addfile(info, io.BytesIO(data))
                else:
                    info.type = tarfile.SYMTYPE if kind == "symlink" else tarfile.LNKTYPE
                    info.linkname = "/etc/passwd"
                    t.addfile(info)
        return path

    def test_pinned_value_for_v0_4_0_linux_arm64(self):
        self.assertEqual(fetch_release.pinned_sha("box-v0.4.0-linux-arm64.tar.gz"),
                         "24638fcd01a071d4c9d68593a0217c3f4479937245ebbca185f710ed343cd390")  # pragma: allowlist secret

    def test_unpinned_asset_is_refused(self):
        with self.assertRaises(ValueError):
            fetch_release.pinned_sha("box-v9.9.9-linux-arm64.tar.gz")

    def test_unpack_regular_files(self):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            dest = os.path.join(d, "out")
            self.assertEqual(fetch_release.unpack(self._tar(d, [("./box", "file")]), dest), "")
            self.assertTrue(os.path.isfile(os.path.join(dest, "box")))

    def test_unpack_refuses_links_and_escaping_names(self):
        import tempfile
        for members in ([("box", "symlink")], [("box", "hardlink")], [("../evil", "file")], [("/abs", "file")]):
            with tempfile.TemporaryDirectory() as d:
                dest = os.path.join(d, "out")
                self.assertNotEqual(fetch_release.unpack(self._tar(d, members), dest), "", members)
                self.assertFalse(os.path.exists(os.path.join(d, "evil")))

    def test_link_or_device_members_without_data_filter(self):
        import tarfile
        info = tarfile.TarInfo("l")
        info.type = tarfile.SYMTYPE
        self.assertEqual(fetch_release.link_or_device_members([info]), ["l"])

    def test_expected_sha(self):
        sums = "aa11  box-v0.4.0-linux-arm64.tar.gz\nbb22  box-v0.4.0-linux-x86_64.tar.gz\n"
        self.assertEqual(fetch_release.expected_sha(sums, "box-v0.4.0-linux-arm64.tar.gz"), "aa11")
        with self.assertRaises(ValueError):
            fetch_release.expected_sha(sums, "box-v0.4.0-linux-arm64.tar")


if __name__ == "__main__":
    unittest.main(verbosity=0)
