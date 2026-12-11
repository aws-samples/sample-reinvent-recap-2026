# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Pure decision logic for R076: no network, no AWS, no gh. Everything here is unit tested.

The inputs are the JSON shapes returned by `gh` and by the devops-agent API, read as untyped
mappings and narrowed field by field, so a missing or renamed field fails a check instead of
raising deep inside the demo.
"""

from __future__ import annotations

import re
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from enum import Enum

# Docs: "Each review posts a commit status named aws-devops-agent/code-change-risk-analysis".
REVIEW_STATUS_CONTEXT: str = "aws-devops-agent/code-change-risk-analysis"
DEFAULT_AGENT_LOGIN_PATTERN: str = r"(?i)(devops-agent|ops-agent)"


class ReviewState(Enum):
    NOT_STARTED = "not started"
    PENDING = "pending"
    PASSED = "passed"
    FAILED = "failed (recommended action BLOCK)"


@dataclass(frozen=True, slots=True)
class GitHubLink:
    association_id: str
    owner: str
    repo: str
    status: str


@dataclass(frozen=True, slots=True)
class AgentComment:
    author: str
    kind: str  # "inline", "review" or "comment"
    path: str
    body: str


@dataclass(frozen=True, slots=True)
class Verdict:
    agent_space_ok: bool
    comments: tuple[AgentComment, ...]

    @property
    def passed(self) -> bool:
        return self.agent_space_ok and len(self.comments) > 0


def _str(m: Mapping[str, object], key: str) -> str:
    v = m.get(key)
    return v if isinstance(v, str) else ""


def _map(m: Mapping[str, object], key: str) -> Mapping[str, object]:
    v = m.get(key)
    return v if isinstance(v, Mapping) else {}


def _maps(v: object) -> tuple[Mapping[str, object], ...]:
    if not isinstance(v, Sequence) or isinstance(v, str):
        return ()
    return tuple(x for x in v if isinstance(x, Mapping))


def find_github_link(associations: object, owner: str, repo: str) -> GitHubLink | None:
    """Return the agent space's association for owner/repo, from ListAssociations' list."""
    for a in _maps(associations):
        gh = _map(_map(a, "configuration"), "github")
        if _str(gh, "owner").lower() == owner.lower() and _str(gh, "repoName") == repo:
            return GitHubLink(_str(a, "associationId"), _str(gh, "owner"), repo, _str(a, "status"))
    return None


def agent_space_matches(response: Mapping[str, object], expected_id: str) -> bool:
    """True when a GetAgentSpace response describes the expected agent space."""
    return _str(_map(response, "agentSpace"), "agentSpaceId") == expected_id != ""


def _login(m: Mapping[str, object]) -> str:
    # `gh pr view --json` uses author.login; the REST API uses user.login.
    return _str(_map(m, "author"), "login") or _str(_map(m, "user"), "login")


def agent_comments(
    pr_view: Mapping[str, object],
    inline: object,
    login_pattern: str = DEFAULT_AGENT_LOGIN_PATTERN,
) -> tuple[AgentComment, ...]:
    """Collect everything the Ops Agent app wrote on a PR.

    Args:
        pr_view: output of `gh pr view N --json comments,reviews`.
        inline: output of `gh api repos/O/R/pulls/N/comments` (the inline review comments).
        login_pattern: regex the agent's GitHub login must match.
    """
    rx = re.compile(login_pattern)
    found: list[AgentComment] = []
    for kind, items in (("comment", pr_view.get("comments")), ("review", pr_view.get("reviews"))):
        for c in _maps(items):
            if rx.search(_login(c)) and _str(c, "body").strip():
                found.append(AgentComment(_login(c), kind, "", _str(c, "body")))
    for c in _maps(inline):
        if rx.search(_login(c)):
            found.append(AgentComment(_login(c), "inline", _str(c, "path"), _str(c, "body")))
    return tuple(found)


def review_state(combined_status: Mapping[str, object]) -> ReviewState:
    """Read the review's commit status from `gh api repos/O/R/commits/SHA/status`."""
    for s in _maps(combined_status.get("statuses")):
        if _str(s, "context") == REVIEW_STATUS_CONTEXT:
            match _str(s, "state"):
                case "success":
                    return ReviewState.PASSED
                case "failure" | "error":
                    return ReviewState.FAILED
                case _:
                    return ReviewState.PENDING
    return ReviewState.NOT_STARTED
