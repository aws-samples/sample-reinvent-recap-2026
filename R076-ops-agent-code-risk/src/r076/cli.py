# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""R076 helper CLI, called by run.sh and verify.sh.

  uv run python src/r076/cli.py linked --space-id ID --owner O --repo R
  uv run python src/r076/cli.py wait   --repo O/R --pr N [--minutes 20]
  uv run python src/r076/cli.py verify --space-id ID --repo O/R --pr N

Credentials come from the standard AWS chain (AWS_PROFILE, env vars, SSO); the Region from
AWS_REGION. Exit codes: 0 pass, 1 check failed, 2 GitHub repo not connected to the agent space.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from collections.abc import Mapping, Sequence
from typing import TYPE_CHECKING, Final

import boto3
from botocore.exceptions import BotoCoreError, ClientError

from r076.checks import (
    DEFAULT_AGENT_LOGIN_PATTERN,
    ReviewState,
    Verdict,
    agent_comments,
    agent_space_matches,
    find_github_link,
    review_state,
)

if TYPE_CHECKING:
    from mypy_boto3_devops_agent import DevOpsAgentServiceClient

DEFAULT_REGION: Final[str] = "us-west-2"
REGION: Final[str] = os.environ.get("AWS_REGION", DEFAULT_REGION)


def _gh_json(args: Sequence[str]) -> object:
    out = subprocess.run(["gh", *args], check=True, capture_output=True, text=True).stdout
    return json.loads(out) if out.strip() else {}


def _as_map(v: object) -> Mapping[str, object]:
    return v if isinstance(v, Mapping) else {}


def _client() -> DevOpsAgentServiceClient:
    return boto3.Session(region_name=REGION).client("devops-agent")


def cmd_linked(space_id: str, owner: str, repo: str) -> int:
    resp = _client().list_associations(agentSpaceId=space_id, filterServiceTypes="github")
    link = find_github_link(resp.get("associations", []), owner, repo)
    if link is None:
        print(f"NOT LINKED {owner}/{repo} is not connected to agent space {space_id}")
        return 2
    print(f"LINKED {owner}/{repo} association {link.association_id} status {link.status}")
    return 0


def cmd_wait(repo: str, pr: int, minutes: int) -> int:
    deadline = time.monotonic() + minutes * 60
    state = ReviewState.NOT_STARTED
    while time.monotonic() < deadline:
        sha = _as_map(_gh_json(["pr", "view", str(pr), "--repo", repo, "--json", "headRefOid"]))
        status = _as_map(_gh_json(["api", f"repos/{repo}/commits/{sha.get('headRefOid')}/status"]))
        state = review_state(status)
        print(f"  review status: {state.value} (still cooking...)", flush=True)
        if state in (ReviewState.PASSED, ReviewState.FAILED):
            return 0
        time.sleep(30)
    print(f"Timed out after {minutes} min, last status: {state.value}")
    return 1


def cmd_verify(space_id: str, repo: str, pr: int, login_pattern: str) -> int:
    try:
        space = _client().get_agent_space(agentSpaceId=space_id)
        space_ok = agent_space_matches(_as_map(space), space_id)
    except (ClientError, BotoCoreError) as e:
        print(f"FAIL get-agent-space {space_id}: {e}")
        space_ok = False
    print(f"{'PASS' if space_ok else 'FAIL'} agent space {space_id} exists")
    if pr <= 0:
        print(f"FAIL no pull request on {repo} yet (is the repo connected to the agent space?)")
        return 1
    pr_view = _as_map(
        _gh_json(["pr", "view", str(pr), "--repo", repo, "--json", "comments,reviews"])
    )
    inline = _gh_json(["api", f"repos/{repo}/pulls/{pr}/comments"])
    verdict = Verdict(space_ok, agent_comments(pr_view, inline, login_pattern))
    for c in verdict.comments:
        where = f" {c.path}" if c.path else ""
        print(f"  {c.kind}{where} by {c.author}: {c.body.splitlines()[0][:100]}")
    n = len(verdict.comments)
    print(f"{'PASS' if n else 'FAIL'} {n} Ops Agent comment(s) on {repo}#{pr}")
    return 0 if verdict.passed else 1


def main(argv: Sequence[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="r076")
    sub = p.add_subparsers(dest="cmd", required=True)
    lk = sub.add_parser("linked")
    lk.add_argument("--space-id", required=True)
    lk.add_argument("--owner", required=True)
    lk.add_argument("--repo", required=True)
    wt = sub.add_parser("wait")
    wt.add_argument("--repo", required=True)
    wt.add_argument("--pr", type=int, required=True)
    wt.add_argument("--minutes", type=int, default=20)
    vf = sub.add_parser("verify")
    vf.add_argument("--space-id", required=True)
    vf.add_argument("--repo", required=True)
    vf.add_argument(
        "--pr", type=int, default=0, help="0 means no PR yet: check the agent space only"
    )
    vf.add_argument("--login-pattern", default=DEFAULT_AGENT_LOGIN_PATTERN)
    a = p.parse_args(argv)
    match a.cmd:
        case "linked":
            return cmd_linked(a.space_id, a.owner, a.repo)
        case "wait":
            return cmd_wait(a.repo, a.pr, a.minutes)
        case _:
            return cmd_verify(a.space_id, a.repo, a.pr, a.login_pattern)


if __name__ == "__main__":
    sys.exit(main())
