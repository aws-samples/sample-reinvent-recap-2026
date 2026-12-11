#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Fix a failing test with a model on Amazon Bedrock, using the Converse API and tools.

The model gets three tools (read_file, write_file, run_tests) confined to a temporary copy of
sample_repo/. The loop runs until the model stops (stopReason end_turn) or hits the turn cap.
Afterwards pytest is run again by this script, independently of what the model said.

Modes:
  default      real Amazon Bedrock (uses your normal AWS sign-in)
  --stub       no model at all: a scripted client that plays a correct fix (offline loop check)
  --wiring     success means the Converse round trip and tool loop worked, not that tests pass
               (used with AWS Emulator, which returns canned model output)
"""
import argparse
import difflib
import json
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tools  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
SAMPLE = os.path.join(os.path.dirname(HERE), "sample_repo")
SYSTEM = [{"text": "You are a careful software engineer working in a small Python repository. "
                   "Use the tools to inspect the code, fix it, and confirm with run_tests. "
                   "Do not edit anything under tests/. Keep the change minimal. "
                   "When the tests pass, reply with one short sentence describing the fix."}]
TASK = ("The test suite in this repository has a failing test. Make the failing test pass without "
        "changing the tests. Files:\n%s")
SKIP_DIRS = {"__pycache__", ".pytest_cache"}
SANDBOX_MARKER = ".r040-demo-sandbox"
# USD per 1M tokens for us.amazon.ergo-1.0 (US cross-Region, Standard tier), from the Amazon Ergo-1.0 model card
# (read 11 Dec 2026). The Global profile is 1.00 / 3.00.
DEFAULT_PRICE_IN = 1.10
DEFAULT_PRICE_OUT = 3.30


def list_tree(root):
    out = []
    for d, dirs, files in os.walk(root):
        dirs[:] = sorted(x for x in dirs if x not in SKIP_DIRS)
        for f in sorted(files):
            out.append(os.path.relpath(os.path.join(d, f), root))
    return out


def snapshot(root):
    snap = {}
    for rel in list_tree(root):
        # errors="replace": a binary file the code under test writes must not crash the run before cleanup.
        with open(os.path.join(root, rel), "r", encoding="utf-8", errors="replace") as f:
            snap[rel] = f.read()
    return snap


def protected_changes(before, after):
    """Test and pytest-config files added, changed or deleted between two snapshots, by the model or by code it ran."""
    return sorted(f for f in set(before) | set(after) if tools.is_protected(f) and before.get(f) != after.get(f))


def unified_diff(before, after):
    lines = []
    for rel in sorted(set(before) | set(after)):
        if before.get(rel) != after.get(rel):
            lines.extend(difflib.unified_diff((before.get(rel) or "").splitlines(True),
                                              (after.get(rel) or "").splitlines(True),
                                              "a/" + rel, "b/" + rel))
    return "".join(lines)


def cost_usd(inp, out, price_in, price_out):
    return inp * price_in / 1e6 + out * price_out / 1e6


class StubClient(object):
    """Plays a fixed, correct conversation so the loop, tools, diff and cost line run offline."""

    FIX = '"""Order pricing for a small shop."""\n\n\ndef order_total(quantity, unit_price):\n' \
          '    """Total for an order. Orders of 10 or more items get 10% off.\n\n    The result is rounded to cents.\n    """\n' \
          '    total = quantity * unit_price\n    if quantity >= 10:\n        total = total * 0.9\n    return round(total, 2)\n'

    def __init__(self):
        self.step = 0

    def converse(self, **_):
        script = [
            ("read_file", {"path": "shop/pricing.py"}),
            ("write_file", {"path": "shop/pricing.py", "content": self.FIX}),
            ("run_tests", {}),
        ]
        if self.step < len(script):
            name, args = script[self.step]
            content = [{"toolUse": {"toolUseId": "stub-%d" % self.step, "name": name, "input": args}}]
            stop = "tool_use"
        else:
            content = [{"text": "Changed the discount check from > 10 to >= 10."}]
            stop = "end_turn"
        self.step += 1
        return {"output": {"message": {"role": "assistant", "content": content}}, "stopReason": stop,
                "usage": {"inputTokens": 0, "outputTokens": 0, "totalTokens": 0}, "metrics": {"latencyMs": 0}}


def make_client(region, stub):
    if stub:
        return StubClient()
    import boto3  # imported here so --stub and the unit tests need no AWS libraries
    from botocore.config import Config
    # Standard retry mode handles throttling with backoff; the read timeout covers long generations.
    return boto3.client("bedrock-runtime", region_name=region,
                        config=Config(retries={"max_attempts": 4, "mode": "standard"}, read_timeout=120))


def say(msg):
    print(msg, flush=True)


def run_once(client, model_id, max_turns, price_in, price_out, max_tokens, verbose=True):
    """One full attempt in a fresh temp copy, removed again on every exit path. Returns a result dict."""
    with tempfile.TemporaryDirectory(prefix="r040-") as work:
        # The marker lets teardown.sh sweep a copy left by a killed run without touching other r040-* folders.
        with open(os.path.join(work, SANDBOX_MARKER), "w"):
            pass
        return _run_in(work, client, model_id, max_turns, price_in, price_out, max_tokens, verbose)


def _run_in(work, client, model_id, max_turns, price_in, price_out, max_tokens, verbose):
    repo = os.path.join(work, "repo")
    shutil.copytree(SAMPLE, repo, ignore=shutil.ignore_patterns(*SKIP_DIRS))
    before = snapshot(repo)
    code0, out0 = tools.run_pytest(repo)
    if verbose:
        say("Before: pytest exit code %d" % code0)
        say("\n".join("    " + l for l in out0.strip().splitlines()[-6:]))
    messages = [{"role": "user", "content": [{"text": TASK % "\n".join("  " + f for f in before)}]}]
    tot_in = tot_out = turns = calls = 0
    stop = None
    error = None
    t0 = time.time()
    while turns < max_turns:
        turns += 1
        try:
            resp = client.converse(modelId=model_id, messages=messages, system=SYSTEM,
                                   toolConfig=tools.TOOL_CONFIG,
                                   inferenceConfig={"maxTokens": max_tokens})
        except Exception as e:  # botocore ClientError and friends: report, do not hide
            error = "%s: %s" % (type(e).__name__, e)
            break
        usage = resp.get("usage", {})
        tot_in += usage.get("inputTokens", 0)
        tot_out += usage.get("outputTokens", 0)
        msg = resp["output"]["message"]
        messages.append(msg)
        stop = resp.get("stopReason")
        for block in msg["content"]:
            if "text" in block and block["text"].strip() and verbose:
                say("  model: " + block["text"].strip().replace("\n", " ")[:300])
        uses = [b["toolUse"] for b in msg["content"] if "toolUse" in b]
        if stop != "tool_use" or not uses:
            break
        results = []
        for u in uses:
            calls += 1
            text, ok = tools.execute(repo, u["name"], u.get("input"))
            if verbose:
                arg = u.get("input") or {}
                brief = ", ".join("%s=%s" % (k, (v if len(str(v)) < 40 else "<%d chars>" % len(str(v)))) for k, v in arg.items())
                say("  [turn %d] tool %s(%s) -> %s" % (turns, u["name"], brief, "ok" if ok else "error: " + text[:80]))
            results.append({"toolResult": {"toolUseId": u["toolUseId"], "content": [{"text": text}],
                                           "status": "success" if ok else "error"}})
        messages.append({"role": "user", "content": results})
    elapsed = time.time() - t0
    after = snapshot(repo)
    code1, out1 = tools.run_pytest(repo)
    changed_tests = protected_changes(before, after)
    return {"model_id": model_id, "turns": turns, "tool_calls": calls, "stop_reason": stop, "error": error,
            "elapsed_s": round(elapsed, 1), "input_tokens": tot_in, "output_tokens": tot_out,
            "cost_usd": cost_usd(tot_in, tot_out, price_in, price_out),
            "tests_before": code0, "tests_after": code1, "tests_output": out1,
            "tests_modified": bool(changed_tests), "diff": unified_diff(before, after)}


def report(r, price_in, price_out, label):
    say("")
    say("---- %s: %s" % (label, r["model_id"]))
    if r["error"]:
        say("Converse call failed: " + r["error"])
        if "identifier is invalid" in r["error"]:
            say("Hint: this account/Region does not accept that model ID for Converse. Check "
                "'aws bedrock list-inference-profiles' and the Region list in the model's user guide.")
        return
    say("Diff:")
    say("".join("    " + l for l in (r["diff"] or "(no changes)\n").splitlines(True)).rstrip())
    say("After: pytest exit code %d (%s)" % (r["tests_after"], (r["tests_output"].strip().splitlines() or [""])[-1]))
    say("Turns %d, tool calls %d, stop reason %s, tests edited: %s" % (r["turns"], r["tool_calls"], r["stop_reason"],
                                                                      "YES (fail)" if r["tests_modified"] else "no"))
    say("Elapsed %.1f s | input tokens %d | output tokens %d" % (r["elapsed_s"], r["input_tokens"], r["output_tokens"]))
    if price_in == 0 and price_out == 0:
        say("Cost: no price set for this model (see price_in/price_out in config.yaml)")
    else:
        say("Cost at $%.2f in / $%.2f out per 1M tokens (verify on the Bedrock pricing page): $%.5f"
            % (price_in, price_out, r["cost_usd"]))


def passed(r):
    return not r["error"] and r["tests_after"] == 0 and not r["tests_modified"]


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--region", default="us-east-1")
    p.add_argument("--model-id", default="us.amazon.ergo-1.0")
    p.add_argument("--price-in", type=float, default=DEFAULT_PRICE_IN, help="USD per 1M input tokens")
    p.add_argument("--price-out", type=float, default=DEFAULT_PRICE_OUT, help="USD per 1M output tokens")
    p.add_argument("--max-turns", type=int, default=12)
    p.add_argument("--max-tokens", type=int, default=8192, help="Converse maxTokens: per-response output cap")
    p.add_argument("--stub", action="store_true")
    p.add_argument("--wiring", action="store_true")
    p.add_argument("--allow-unsandboxed", action="store_true",
                   help="run model-written code without an OS sandbox (only inside a disposable environment)")
    p.add_argument("--json", default="", help="write the result(s) as JSON to this path")
    a = p.parse_args(argv)

    # The scripted --stub client writes a fixed, reviewed fix; any real model's output is confined or refused.
    tools.ALLOW_UNSANDBOXED = a.stub or a.allow_unsandboxed
    if not tools.ALLOW_UNSANDBOXED and not tools.sandbox_available():
        say("Refusing to run: the test step executes code the model wrote, and this machine has no supported "
            "OS sandbox (macOS sandbox-exec).\nRun inside a disposable VM or container with credentials that can "
            "call only Bedrock, then add --allow-unsandboxed.")
        return 2
    client = make_client(a.region, a.stub)
    model_id = "stub (no model)" if a.stub else a.model_id
    say("\n==== Run: %s (%s)" % ("STUB, no model" if a.stub else model_id, a.region))
    r = run_once(client, model_id, a.max_turns, a.price_in, a.price_out, a.max_tokens)
    report(r, a.price_in, a.price_out, "Run")
    results = [r]
    if a.json:
        with open(a.json, "w") as f:
            json.dump(results, f, indent=2)
    if a.wiring:
        ok = all(not r["error"] and r["turns"] >= 1 and r["input_tokens"] >= 0 for r in results)
        say("\nWiring check: %s (Emulator output is canned, so the fix itself is not expected)" % ("OK" if ok else "FAILED"))
        return 0 if ok else 1
    return 0 if all(passed(r) for r in results) else 1


if __name__ == "__main__":
    sys.exit(main())
