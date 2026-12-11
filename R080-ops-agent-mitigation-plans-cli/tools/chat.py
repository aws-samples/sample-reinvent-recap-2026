#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Chat with the AWS Ops Agent from a script (the AWS CLI has no send-message command).

  chat.py new     --space ID                         create a chat, print its execution id
  chat.py send    --space ID --exec EID --message M  send a message, stream the reply, save approval requests
  chat.py approve --space ID --exec EID --dlq-arn A --queue-arn A --role-name R
                                                     approve the saved request (only the demo's DLQ redrive) and resume
  chat.py approve --space ID --exec EID --reject     reject it and resume

Uses boto3 (client 'devops-agent': create_chat, send_message, update_approval_action). Every event of a
reply is appended to out/chat-<exec>.jsonl, and any approval request found in the stream is written to
out/pending-approval.json so that `approve` can answer it. Nothing is approved unless you run `approve`.
`approve` pins exactly the operation and resources the agent asked for, single use. A mitigation plan
stage card cannot be approved here (the service answers ConflictException ... PLAN); use the web app.
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(HERE, "out")
PENDING = os.path.join(OUT, "pending-approval.json")
def client(region):
    import boto3  # imported here so the offline tests need only the standard library
    return boto3.client("devops-agent", region_name=region)


def stream(resp, execution_id):
    """Print the reply as it arrives (text, tool calls, results); return the approval request, if any."""
    os.makedirs(OUT, exist_ok=True)
    log = open(os.path.join(OUT, "chat-%s.jsonl" % execution_id), "a")
    types, blocks, approval = {}, {}, None
    for ev in resp["events"]:
        log.write(json.dumps(ev, default=str) + "\n")
        kind = next(iter(ev))
        body = ev[kind]
        if kind == "contentBlockStart":
            types[body["index"]] = body.get("type")
        elif kind == "contentBlockDelta":
            d = body.get("delta", {})
            if "textDelta" in d and types.get(body["index"]) == "text":
                sys.stdout.write(d["textDelta"].get("text", ""))
                sys.stdout.flush()
            if "jsonDelta" in d:
                blocks[body["index"]] = blocks.get(body["index"], "") + d["jsonDelta"].get("partialJson", "")
        elif kind == "contentBlockStop":
            raw = blocks.pop(int(body["index"]), "")
            try:
                j = json.loads(raw) if raw else {}
            except ValueError:
                j = {}
            t = types.get(int(body["index"]))
            if t == "action_approval":
                approval = j
            elif t == "tool_summary" or t == "load_skill":
                if j.get("type") == "tool_call":
                    print("\n  [tool] %s %s" % (j.get("name"), json.dumps(j.get("input"))[:160]))
            elif t == "text" and body.get("text"):
                sys.stdout.write(body["text"])
        elif kind == "responseFailed":
            print("\n[responseFailed] %s %s" % (body.get("errorCode"), body.get("errorMessage")), file=sys.stderr)
        elif kind == "responseCompleted":
            print("\n[done] usage=%s" % body.get("usage"))
    log.close()
    return approval


def approval_problems(p: dict, dlq_arn: str, queue_arn: str, role_name: str) -> list:
    """Reasons to refuse approving option 0 of approval request data `p`; empty when it is the demo's DLQ redrive."""
    problems = []
    opts = p.get("options") or [{}]
    opt = opts[0]
    pins = opt.get("argument_pins") or {}
    if opt.get("display_text") != "Approve":
        problems.append("option 0 is %r, not the plain 'Approve'" % opt.get("display_text"))
    if pins.get("operation") != "sqs:start_message_move_task":
        problems.append("operation is %r, not sqs:start_message_move_task" % pins.get("operation"))
    if pins.get("SourceArn") != dlq_arn:
        problems.append("SourceArn is %r, not the demo DLQ %s" % (pins.get("SourceArn"), dlq_arn))
    if pins.get("DestinationArn") != queue_arn:
        problems.append("DestinationArn is %r, not the demo queue %s" % (pins.get("DestinationArn"), queue_arn))
    if not str(p.get("role_arn", "")).endswith(":role/" + role_name):
        problems.append("role is %r, not the elevated role %s" % (p.get("role_arn"), role_name))
    return problems


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["new", "send", "approve"])
    ap.add_argument("--space", required=True)
    ap.add_argument("--exec")
    ap.add_argument("--message")
    ap.add_argument("--reject", action="store_true")
    ap.add_argument("--dlq-arn", help="approve: the only SourceArn accepted")
    ap.add_argument("--queue-arn", help="approve: the only DestinationArn accepted")
    ap.add_argument("--role-name", help="approve: the only elevated role accepted")
    ap.add_argument("--region", default=os.environ.get("AWS_REGION") or "us-east-1")
    a = ap.parse_args()
    c = client(a.region)

    if a.cmd == "new":
        print(c.create_chat(agentSpaceId=a.space)["executionId"])
        return

    if not a.exec:
        ap.error("--exec is required")
    if a.cmd == "send":
        if not a.message:
            ap.error("--message is required")
        approval = stream(c.send_message(agentSpaceId=a.space, executionId=a.exec, content=a.message), a.exec)
    else:
        data = json.load(open(PENDING))
        p = data["data"]
        decision = "REJECTED" if a.reject else "APPROVED"
        kw = {"action": decision}
        if not a.reject:
            if not (a.dlq_arn and a.queue_arn and a.role_name):
                ap.error("approve needs --dlq-arn, --queue-arn and --role-name")
            pins = (p.get("options") or [{}])[0].get("argument_pins")
            print("approving %s with pins %s as role %s" % (p.get("tool"), json.dumps(pins), p.get("role_arn")))
            problems = approval_problems(p, a.dlq_arn, a.queue_arn, a.role_name)
            if problems:
                print("Not approving: this is not the demo's DLQ redrive.\n  " + "\n  ".join(problems)
                      + "\nRun scripts/run_agent.sh reject, or answer it in the web app.", file=sys.stderr)
                sys.exit(4)
            # Approve exactly what the agent asked for: the pins of its own option, single use.
            kw["finalPattern"] = {"tool": p["tool"], "argumentPins": pins}
            kw["singleUse"] = True
        try:
            c.update_approval_action(agentSpaceId=a.space, approvalId=p["approval_id"], **kw)
        except c.exceptions.ConflictException as e:
            if "PLAN" in str(e):
                # Mitigation plan cards (approval target PLAN) are answered in the Ops Agent web app chat only.
                print("This is a mitigation plan card (%s). Approve it in the Ops Agent web app chat: "
                      "scripts/run_agent.sh webapp" % p.get("title", p["tool"]), file=sys.stderr)
                sys.exit(3)
            raise
        print("recorded %s for approval %s (%s)" % (decision, p["approval_id"], p["tool"]))
        ctx = {"userActionResponse": "APPROVAL_ACTION",
               "approvalAction": {"toolUseId": p["tool_use_id"], "interruptId": data["interrupt_id"],
                                  "approvalId": p["approval_id"], "action": decision}}
        os.remove(PENDING)
        approval = stream(c.send_message(agentSpaceId=a.space, executionId=a.exec,
                                         content=a.message or ("Approved." if not a.reject else "Rejected."), context=ctx), a.exec)
    if approval:
        json.dump(approval, open(PENDING, "w"), indent=1)
        d = approval["data"]
        print("\n[approval requested] %s %s\n%s\nSaved to out/pending-approval.json. Answer with: chat.py approve (or --reject)."
              % (d["tool"], json.dumps(d["argument_pins"]), d.get("structured_summary", {}).get("human_readable_summary", "")))


if __name__ == "__main__":
    main()
