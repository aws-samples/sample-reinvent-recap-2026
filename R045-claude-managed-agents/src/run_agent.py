#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Create an agent, run one session on your AgentCore Runtime, print the event timeline.

Flow: create agent -> create session (S3 input folder read-only, S3 output folder read-write)
-> open the event stream -> send the task -> print each step -> list and download the outputs.

  python3 src/run_agent.py --region us-east-1 --bucket B --runtime-arn ARN [--model ID] ...
  python3 src/run_agent.py --dry-run ...        # print the request bodies, call nothing
"""
import argparse
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cma  # noqa: E402

SYSTEM = (
    "You are a careful data analyst. Use bash and python3 (pandas is not installed; use the csv "
    "module and matplotlib). Check your results before you answer. Keep the final answer short."
)
TASK = (
    "Read /mnt/inputs/sales.csv (columns: order_id, date, product, units, unit_price). Revenue is "
    "units * unit_price. Find the top 3 products by total revenue. Write top3.png (a bar chart of "
    "those three) and summary.md (a short table of the three products with their total revenue, "
    "plus one sentence of insight) to /mnt/outputs/. Then tell me the three products in order."
)


def agent_name(prefix):
    # cleanup.py matches these two names exactly, so it only ever touches what this demo created.
    return f"{prefix}-sales-analyst"


def session_title(prefix):
    return f"{prefix} top-3 products"


def agent_body(role_arn, model, prefix):
    return {
        "name": agent_name(prefix),
        "description": "Demo agent: analyses a CSV in S3 and writes a chart and summary back.",
        "model": model,
        "system": SYSTEM,
        "execution_identity": {"type": "aws_role", "role_arn": role_arn},
        "tools": [{"type": "agent_toolset_20260401",
                   "default_config": {"permission_policy": {"type": "always_allow"}}}],
        "metadata": {"demo": "r045-claude-managed-agents"},
        "tags": {"demo": "r045-claude-managed-agents"},
    }


def session_body(agent_id, runtime_arn, bucket, region, prefix):
    return {
        "agent": agent_id,
        "environment_id": runtime_arn,
        "title": session_title(prefix),
        "metadata": {"demo": "r045-claude-managed-agents"},
        "tags": {"demo": "r045-claude-managed-agents"},
        "resources": [
            {"type": "s3_mount", "s3_uri": f"s3://{bucket}/inputs/", "region": region,
             "mount_path": "/mnt/inputs", "mount_as": "read_only",
             "description": "Sales orders. sales.csv is the file to analyse."},
            {"type": "s3_mount", "s3_uri": f"s3://{bucket}/outputs/{{session_id}}/", "region": region,
             "mount_path": "/mnt/outputs", "mount_as": "read_write", "is_output": True,
             "description": "Put finished files here."},
        ],
    }


def message_body(text):
    return {"events": [{"type": "user.message", "content": [{"type": "text", "text": text}]}]}


def aws(*args):
    return subprocess.run(["aws", *args], capture_output=True, text=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--region", required=True)
    p.add_argument("--bucket", required=True)
    p.add_argument("--runtime-arn", required=True)
    p.add_argument("--role-arn", required=True)
    p.add_argument("--model", default="us.anthropic.claude-haiku-5-5")
    p.add_argument("--prefix", default="r045")
    p.add_argument("--out", default="out")
    p.add_argument("--timeout", type=int, default=600, help="seconds to wait for the turn to end")
    p.add_argument("--keep-session", action="store_true", help="do not delete the session at the end")
    p.add_argument("--dry-run", action="store_true")
    a = p.parse_args()

    if a.dry_run:
        print(json.dumps({"POST /agents": agent_body(a.role_arn, a.model, a.prefix),
                          "POST /sessions": session_body("agent_<id>", a.runtime_arn, a.bucket, a.region, a.prefix),
                          "POST /sessions/<id>/events": message_body(TASK)}, indent=2))
        return 0

    api = cma.Api(a.region)
    agent = api.call("POST", "agents", agent_body(a.role_arn, a.model, a.prefix))
    print(f"agent    {agent['id']} v{agent.get('version')} model={a.model}")
    sess = api.call("POST", "sessions", session_body(agent["id"], a.runtime_arn, a.bucket, a.region, a.prefix))
    sid = sess["id"]
    print(f"session  {sid} role={sess.get('role_arn')}")

    # Open the stream BEFORE sending, so no event is missed.
    stream = api.stream(f"sessions/{sid}/events/stream")
    t0 = time.time()
    api.call("POST", f"sessions/{sid}/events", message_body(TASK))
    print("sent task; streaming events (first message starts the container, give it a moment)\n")
    stop = None
    for ev in stream:
        if ev is None:
            if time.time() - t0 > a.timeout:
                print("timed out waiting for the turn to end")
                break
            continue
        line = cma.format_event(ev)
        if line:
            print(f"[{time.time() - t0:5.0f}s] {line}", flush=True)
        if ev.get("type") == "session.status_idle":
            stop = (ev.get("stop_reason") or {}).get("type")
            break
        if time.time() - t0 > a.timeout:
            print("timed out waiting for the turn to end")
            break

    final = api.call("GET", f"sessions/{sid}")
    print(f"\nusage    {json.dumps(final.get('usage'))}")

    prefix = f"s3://{a.bucket}/outputs/{sid}/"
    print(f"\noutputs  {prefix}")
    ls = aws("s3", "ls", prefix)
    print(ls.stdout.rstrip() or "(none)")
    os.makedirs(a.out, exist_ok=True)
    cp = aws("s3", "cp", prefix, a.out + "/", "--recursive", "--only-show-errors")
    if cp.returncode:
        print("download failed:", cp.stderr.strip())
    else:
        print(f"downloaded to {a.out}/")

    with open(os.path.join(a.out, "session.json"), "w") as f:
        json.dump({"session_id": sid, "agent_id": agent["id"], "stop_reason": stop,
                   "region": a.region, "role_arn": a.role_arn}, f)

    if not a.keep_session:
        try:
            api.call("DELETE", f"sessions/{sid}")
            print(f"deleted session {sid} (agent {agent['id']} stays until teardown.sh archives it)")
        except cma.ApiError as e:
            print("could not delete session:", e)
    return 0 if stop == "end_turn" else 1


if __name__ == "__main__":
    sys.exit(main())
