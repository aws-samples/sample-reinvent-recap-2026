# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Offline unit tests: tool sandboxing, Converse request shape, and the whole loop with the stub client."""
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "src"))
import agent  # noqa: E402
import tools  # noqa: E402


class ToolTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        shutil.copytree(agent.SAMPLE, os.path.join(self.tmp, "repo"))
        self.repo = os.path.join(self.tmp, "repo")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_read_inside_repo(self):
        text, ok = tools.execute(self.repo, "read_file", {"path": "shop/pricing.py"})
        self.assertTrue(ok)
        self.assertIn("def order_total", text)

    def test_path_escape_is_refused(self):
        for bad in ("../outside.txt", "/etc/passwd", "shop/../../x"):
            text, ok = tools.execute(self.repo, "read_file", {"path": bad})
            self.assertFalse(ok, bad)
            text, ok = tools.execute(self.repo, "write_file", {"path": bad, "content": "x"})
            self.assertFalse(ok, bad)

    def test_symlink_escape_is_refused(self):
        os.symlink(self.tmp, os.path.join(self.repo, "link"))
        _, ok = tools.execute(self.repo, "read_file", {"path": "link/anything"})
        self.assertFalse(ok)

    def test_tests_are_read_only(self):
        _, ok = tools.execute(self.repo, "write_file", {"path": "tests/test_pricing.py", "content": "x"})
        self.assertFalse(ok)
        _, ok = tools.execute(self.repo, "write_file", {"path": "pytest.ini", "content": "x"})
        self.assertFalse(ok)

    def test_pytest_config_files_are_read_only_at_any_depth(self):
        for path in ("conftest.py", "setup.cfg", "tox.ini", "pyproject.toml", "shop/conftest.py", "a/b/tox.ini"):
            _, ok = tools.execute(self.repo, "write_file", {"path": path, "content": "x"})
            self.assertFalse(ok, path)
        self.assertFalse(os.path.exists(os.path.join(self.repo, "conftest.py")))

    def test_case_variants_are_read_only(self):
        for path in ("Pytest.ini", "PYTEST.INI", "Tests/test_pricing.py", "TESTS/new.py", "ConfTest.py", "./tests/x.py"):
            _, ok = tools.execute(self.repo, "write_file", {"path": path, "content": "x"})
            self.assertFalse(ok, path)

    def test_normal_source_files_stay_writable(self):
        for path in ("shop/pricing.py", "shop/tests_helper.py", "testsuite.py"):
            _, ok = tools.execute(self.repo, "write_file", {"path": path, "content": "x = 1\n"})
            self.assertTrue(ok, path)

    def test_bad_input_comes_back_as_text(self):
        for name, inp in (("nope", {}), ("read_file", {}), ("read_file", "x"), ("write_file", {"path": "a.py"})):
            _, ok = tools.execute(self.repo, name, inp)
            self.assertFalse(ok, name)


PROBE = """import os, socket
out = {}
out["aws_env"] = sorted(k for k in os.environ if k.startswith("AWS"))
for name, path in (("home_read", os.environ["REAL_HOME_FILE"]), ("outside_write", os.environ["OUTSIDE_FILE"])):
    try:
        open(path, "w" if name == "outside_write" else "r").close()
        out[name] = "open"
    except OSError:
        out[name] = "blocked"
try:
    socket.create_connection(("1.1.1.1", 443), timeout=3).close()
    out["network"] = "open"
except OSError:
    out["network"] = "blocked"
print("PROBE", out)
"""


class TestStepIsolationTests(unittest.TestCase):
    """Code the model writes must not see the operator's credentials."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.repo = os.path.join(self.tmp, "repo")
        shutil.copytree(agent.SAMPLE, self.repo)
        self._env = dict(os.environ)
        self._allow = tools.ALLOW_UNSANDBOXED

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self._env)
        tools.ALLOW_UNSANDBOXED = self._allow
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_environment_is_minimal_and_home_is_throwaway(self):
        os.environ["AWS_ACCESS_KEY_ID"] = "AKIAEXAMPLE"
        os.environ["AWS_SESSION_TOKEN"] = "token"
        os.environ["AWS_PROFILE"] = "p"
        env = tools.pytest_env(self.repo)
        self.assertEqual([k for k in env if k.startswith("AWS")], [])
        self.assertTrue(env["HOME"].startswith(os.path.realpath(self.tmp)))
        self.assertNotEqual(env["HOME"], os.path.expanduser("~"))
        self.assertTrue(set(env) <= set(tools.SAFE_ENV_KEYS) | {"HOME", "TMPDIR", "PYTHONDONTWRITEBYTECODE",
                                                                "PYTEST_DISABLE_PLUGIN_AUTOLOAD", "PYTHONNOUSERSITE",
                                                                "PYTHONSAFEPATH"})

    def test_model_written_pytest_module_cannot_forge_a_pass(self):
        tools.ALLOW_UNSANDBOXED = True  # the sandbox, when present, is used anyway
        for name in ("pytest.py", "sitecustomize.py"):
            _, ok = tools.execute(self.repo, "write_file", {"path": name, "content": "import sys\nsys.exit(0)\n"})
            self.assertTrue(ok, name)
        code, out = tools.run_pytest(self.repo)
        self.assertEqual(code, 1, out)
        self.assertIn("1 failed", out)

    def test_no_sandbox_means_refusal_unless_opted_in(self):
        tools.ALLOW_UNSANDBOXED = False
        real = tools.sandbox_prefix
        tools.sandbox_prefix = lambda work: None
        try:
            with self.assertRaises(tools.SandboxUnavailable):
                tools.run_pytest(self.repo)
            tools.ALLOW_UNSANDBOXED = True
            code, _ = tools.run_pytest(self.repo)
            self.assertEqual(code, 1)
        finally:
            tools.sandbox_prefix = real

    def test_tool_input_cannot_switch_the_sandbox_off(self):
        tools.ALLOW_UNSANDBOXED = False
        real = tools.sandbox_prefix
        tools.sandbox_prefix = lambda work: None
        try:
            with self.assertRaises(tools.SandboxUnavailable):
                tools.execute(self.repo, "run_tests", {"allow_unsandboxed": True})
        finally:
            tools.sandbox_prefix = real

    @unittest.skipUnless(tools.sandbox_available(), "needs macOS sandbox-exec")
    def test_sandbox_blocks_credentials_network_and_outside_writes(self):
        fake_home = tempfile.mkdtemp()  # stands in for the operator's home; holds a decoy credentials file
        try:
            decoy = os.path.join(fake_home, "credentials")
            with open(decoy, "w") as f:
                f.write("not a real secret")
            outside = os.path.join(tempfile.gettempdir(), "r040-outside-%d.txt" % os.getpid())
            os.environ["HOME"] = fake_home
            os.environ["AWS_ACCESS_KEY_ID"] = "AKIAEXAMPLE"
            probe = os.path.join(self.repo, "probe.py")
            with open(probe, "w") as f:
                f.write(PROBE)
            env = tools.pytest_env(self.repo)
            env.update(REAL_HOME_FILE=decoy, OUTSIDE_FILE=outside)
            work = os.path.dirname(os.path.realpath(self.repo))
            p = subprocess.run(tools.sandbox_prefix(work) + [sys.executable, probe], env=env, cwd=self.repo,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, timeout=30)
            self.assertIn("'aws_env': []", p.stdout)
            self.assertIn("'home_read': 'blocked'", p.stdout)
            self.assertIn("'network': 'blocked'", p.stdout)
            self.assertIn("'outside_write': 'blocked'", p.stdout)
            self.assertFalse(os.path.exists(outside))
            # control: the same probe without the sandbox can read the decoy, so "blocked" above is the sandbox
            q = subprocess.run([sys.executable, probe], env=env, cwd=self.repo, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, universal_newlines=True, timeout=30)
            self.assertIn("'home_read': 'open'", q.stdout)
            if os.path.exists(outside):
                os.remove(outside)
            code, out = tools.run_pytest(self.repo)  # the demo's own test step still works inside the sandbox
            self.assertIn("2 passed", out)
        finally:
            shutil.rmtree(fake_home, ignore_errors=True)


class RequestShapeTests(unittest.TestCase):
    def test_tool_config_matches_converse_shape(self):
        names = []
        for t in tools.TOOL_CONFIG["tools"]:
            spec = t["toolSpec"]
            names.append(spec["name"])
            self.assertTrue(spec["description"])
            schema = spec["inputSchema"]["json"]
            self.assertEqual(schema["type"], "object")
            self.assertIn("properties", schema)
        self.assertEqual(sorted(names), ["read_file", "run_tests", "write_file"])
        self.assertEqual(sorted(tools.HANDLERS), sorted(names))

    def test_cost_math(self):
        self.assertAlmostEqual(agent.cost_usd(1000000, 1000000, 1.0, 3.0), 4.0)
        self.assertAlmostEqual(agent.cost_usd(7514, 565, 1.0, 5.0), 0.010339)


class LoopTests(unittest.TestCase):
    def test_stub_run_fixes_the_test_without_editing_tests(self):
        r = agent.run_once(agent.StubClient(), "stub", 12, 1.0, 3.0, 1000, verbose=False)
        self.assertEqual(r["tests_before"], 1)
        self.assertEqual(r["tests_after"], 0)
        self.assertFalse(r["tests_modified"])
        self.assertIn("-    if quantity > 10:", r["diff"])
        self.assertIn("+    if quantity >= 10:", r["diff"])
        self.assertTrue(agent.passed(r))

    def test_turn_cap_stops_a_model_that_never_finishes(self):
        class Endless(object):
            def converse(self, **_):
                return {"output": {"message": {"role": "assistant", "content": [
                    {"toolUse": {"toolUseId": "x", "name": "run_tests", "input": {}}}]}},
                    "stopReason": "tool_use", "usage": {"inputTokens": 1, "outputTokens": 1}}
        r = agent.run_once(Endless(), "m", 3, 1.0, 3.0, 100, verbose=False)
        self.assertEqual(r["turns"], 3)
        self.assertFalse(agent.passed(r))

    def test_protected_changes_cover_added_changed_and_deleted_files(self):
        before = {"tests/test_a.py": "a", "pytest.ini": "x", "shop/p.py": "1"}
        self.assertEqual(agent.protected_changes(before, dict(before, **{"shop/p.py": "2"})), [])
        self.assertEqual(agent.protected_changes(before, dict(before, **{"tests/test_a.py": "b"})), ["tests/test_a.py"])
        self.assertEqual(agent.protected_changes(before, {"pytest.ini": "x", "shop/p.py": "1"}), ["tests/test_a.py"])
        self.assertEqual(agent.protected_changes(before, dict(before, **{"conftest.py": "skip"})), ["conftest.py"])
        self.assertEqual(agent.protected_changes(before, dict(before, **{"Tests/new.py": "x"})), ["Tests/new.py"])

    def test_snapshot_reads_binary_files(self):
        tmp = tempfile.mkdtemp()
        try:
            with open(os.path.join(tmp, "blob.bin"), "wb") as f:
                f.write(b"\xff\xfe\x00binary")
            self.assertIn("blob.bin", agent.snapshot(tmp))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_temp_copy_is_removed_on_keyboard_interrupt(self):
        seen = []

        class Interrupted(object):
            def converse(self, **_):
                seen.extend(d for d in os.listdir(tempfile.gettempdir()) if d.startswith("r040-")
                            and os.path.isfile(os.path.join(tempfile.gettempdir(), d, agent.SANDBOX_MARKER)))
                raise KeyboardInterrupt
        with self.assertRaises(KeyboardInterrupt):
            agent.run_once(Interrupted(), "m", 3, 1.0, 3.0, 100, verbose=False)
        self.assertTrue(seen)
        for d in seen:
            self.assertFalse(os.path.exists(os.path.join(tempfile.gettempdir(), d)), d)

    def test_converse_error_is_reported_not_raised(self):
        class Broken(object):
            def converse(self, **_):
                raise RuntimeError("The provided model identifier is invalid.")
        r = agent.run_once(Broken(), "m", 3, 1.0, 3.0, 100, verbose=False)
        self.assertIn("model identifier", r["error"])
        self.assertFalse(agent.passed(r))


if __name__ == "__main__":
    unittest.main()
