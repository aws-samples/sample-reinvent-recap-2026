#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Reads the output of `aws devops-agent list-journal-records --output json` (a file) and prints what matters.

  journal.py summary FILE      root cause findings and the agent's last message
  journal.py plan FILE [OUT]   the mitigation plan: stages, checks, changes, manual steps (OUT: save the plan JSON)
  journal.py has-plan FILE     exit 0 when the journal holds a mitigation plan

Standard library only. Record contents are JSON strings; ones that do not parse are skipped.
"""
import json
import sys


def records(path):
    recs = json.load(open(path)).get("records", [])
    recs.sort(key=lambda r: r.get("createdAt", ""))
    out = []
    for r in recs:
        try:
            out.append((r.get("createdAt", ""), json.loads(r.get("content") or "")))
        except ValueError:
            continue
    return out


def latest_plan(recs):
    plan = None
    for _, c in recs:
        if isinstance(c, dict) and c.get("type") == "mitigation_summary":
            plan = c
    return plan


def last_text(recs):
    text = ""
    for _, c in recs:
        if isinstance(c, dict) and c.get("role") == "assistant" and isinstance(c.get("content"), list):
            for b in c["content"]:
                if isinstance(b, dict) and b.get("text"):
                    text = b["text"]
    return text


def findings(recs):
    seen, out = set(), []
    for _, c in recs:
        if isinstance(c, dict) and c.get("type") == "finding" and c.get("id") not in seen:
            seen.add(c.get("id"))
            out.append(c.get("title", ""))
    return out


def print_plan(plan):
    ms = plan.get("mitigation_summary", {})
    print("PLAN  " + ms.get("action", ""))
    stages = plan.get("staged_plan", {}).get("stages", [])
    for n, st in enumerate(stages, 1):
        print("\nStage %d: %s" % (n, st.get("description", "")))
        for chk in st.get("pre_validation", {}).get("checks", []):
            print("  pre-check   %s" % chk.get("name", ""))
        for act in st.get("actions", []):
            tag = "MANUAL" if act.get("cannot_execute") else "agent "
            print("  change %s %s" % (tag, act.get("name", "")))
            if act.get("cannot_execute"):
                print("      why manual: %s" % act["cannot_execute"])
                print("      you run:    %s" % act.get("manual_command", ""))
                print("      read it first: the agent wrote it. Run it only if it sets PAYMENT_MODE=live on"
                      " r080-orders-consumer in this Region and nothing else.")
        for chk in st.get("post_validation", {}).get("checks", []):
            print("  verify      %s" % chk.get("name", ""))
    return len(stages)


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("summary", "plan", "has-plan"):
        print(__doc__)
        return 2
    recs = records(sys.argv[2])
    if sys.argv[1] == "has-plan":
        return 0 if latest_plan(recs) else 1
    if sys.argv[1] == "summary":
        for t in findings(recs):
            print("FINDING  " + t)
        print("\nAGENT  " + last_text(recs))
        return 0
    plan = latest_plan(recs)
    if not plan:
        print("No mitigation plan in the journal yet.")
        return 1
    print_plan(plan)
    if len(sys.argv) > 3:
        json.dump(plan, open(sys.argv[3], "w"), indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
