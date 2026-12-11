# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from __future__ import annotations

from r076.checks import (
    REVIEW_STATUS_CONTEXT,
    ReviewState,
    Verdict,
    agent_comments,
    agent_space_matches,
    find_github_link,
    review_state,
)

BOT = {"login": "aws-devops-agent[bot]"}
HUMAN = {"login": "Example-Human"}


def test_find_github_link_matches_owner_case_insensitively() -> None:
    assocs = [
        {"associationId": "a-aws", "serviceId": "aws", "configuration": {"aws": {}}},
        {
            "associationId": "a-gh",
            "status": "ACTIVE",
            "configuration": {"github": {"owner": "example-owner", "repoName": "sample-r076"}},
        },
    ]
    link = find_github_link(assocs, "Example-Owner", "sample-r076")
    assert link is not None
    assert link.association_id == "a-gh"
    assert find_github_link(assocs, "Example-Owner", "other") is None


def test_find_github_link_tolerates_junk() -> None:
    assert find_github_link(None, "o", "r") is None
    assert find_github_link(["x", 3, {"configuration": "nope"}], "o", "r") is None


def test_agent_space_matches() -> None:
    assert agent_space_matches({"agentSpace": {"agentSpaceId": "s-1"}}, "s-1")
    assert not agent_space_matches({"agentSpace": {"agentSpaceId": "s-2"}}, "s-1")
    assert not agent_space_matches({}, "")


def test_agent_comments_picks_bot_from_all_three_places() -> None:
    pr_view = {
        "comments": [{"author": HUMAN, "body": "lgtm"}, {"author": BOT, "body": "Manual review"}],
        "reviews": [{"author": BOT, "body": ""}, {"author": HUMAN, "body": "ok"}],
    }
    inline = [
        {"user": BOT, "path": "sample_app/stack.py", "body": "dynamodb:* on * is over-broad"},
        {"user": HUMAN, "path": "app.py", "body": "nit"},
    ]
    found = agent_comments(pr_view, inline)
    assert [(c.kind, c.path) for c in found] == [("comment", ""), ("inline", "sample_app/stack.py")]


def test_agent_comments_custom_pattern_and_empty() -> None:
    assert agent_comments({}, []) == ()
    found = agent_comments({"comments": [{"author": HUMAN, "body": "x"}]}, [], r"Human")
    assert len(found) == 1


def test_review_state() -> None:
    def status(state: str) -> dict[str, object]:
        return {
            "statuses": [
                {"context": "ci", "state": "failure"},
                {"context": REVIEW_STATUS_CONTEXT, "state": state},
            ]
        }

    assert review_state({}) is ReviewState.NOT_STARTED
    assert review_state(status("pending")) is ReviewState.PENDING
    assert review_state(status("success")) is ReviewState.PASSED
    assert review_state(status("failure")) is ReviewState.FAILED


def test_verdict_needs_both() -> None:
    assert not Verdict(True, ()).passed
    assert not Verdict(
        False, agent_comments({"comments": [{"author": BOT, "body": "x"}]}, [])
    ).passed
