#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Deletes this demo's sessions and archives its agents (agents cannot be deleted).

  python3 src/cleanup.py --region us-east-1 --prefix r045-cma [--check]
Matches the EXACT agent name and session title that run_agent.py gives what it creates (not a prefix),
so it never touches another agent or session in the project, even one that starts with the same
prefix. Idempotent.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cma  # noqa: E402
import run_agent  # noqa: E402


def owned_session(session, prefix):
    return (session.get("title") or "") == run_agent.session_title(prefix)


def owned_agent(agent, prefix):
    return (agent.get("name") or "") == run_agent.agent_name(prefix)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--region", required=True)
    p.add_argument("--prefix", required=True)
    p.add_argument("--check", action="store_true", help="read-only: print the counts and delete nothing")
    a = p.parse_args()
    api = cma.Api(a.region)
    if a.check:
        n_s = sum(1 for s in api.list_all("sessions?limit=100") if owned_session(s, a.prefix))
        agents = [g for g in api.list_all("agents?limit=100&include_archived=true") if owned_agent(g, a.prefix)]
        archived = sorted(g["id"] for g in agents if g.get("archived_at"))
        print(f"sessions={n_s} active_agents={len(agents) - len(archived)} archived_agents={','.join(archived)}")
        return 0
    for s in api.list_all("sessions?limit=100"):
        if not owned_session(s, a.prefix):
            continue
        sid = s["id"]
        try:
            if s.get("status") == "running":
                api.call("POST", f"sessions/{sid}/events", {"events": [{"type": "user.interrupt"}]})
            api.call("DELETE", f"sessions/{sid}")
            print(f"deleted session {sid}")
        except cma.ApiError as e:
            print(f"could not delete session {sid}: {e}")
    for ag in api.list_all("agents?limit=100"):
        if owned_agent(ag, a.prefix) and not ag.get("archived_at"):
            api.call("POST", f"agents/{ag['id']}/archive")
            print(f"archived agent {ag['id']} ({ag['name']})")
    left_s = [s["id"] for s in api.list_all("sessions?limit=100") if owned_session(s, a.prefix)]
    left_a = [g["id"] for g in api.list_all("agents?limit=100")
              if owned_agent(g, a.prefix) and not g.get("archived_at")]
    print(f"remaining: sessions={left_s} active agents={left_a}")
    return 1 if left_s or left_a else 0


if __name__ == "__main__":
    sys.exit(main())
