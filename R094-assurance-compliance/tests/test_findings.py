# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from r094.findings import (
    Finding,
    Priority,
    RequirementResult,
    SampleResources,
    Snapshot,
    diff,
    rank,
    verdict,
)

SAMPLE = SampleResources(
    bucket_name="r094-assurance-gaps-bucket-abc",
    security_group_id="sg-0123abcd",
    topic_arn=f"arn:aws:sns:us-west-2:{'0' * 12}:r094-alerts",
)


def task(control: str, prio: Priority, status: str = "OPEN", text: str = "") -> Finding:
    return Finding(
        task_id=f"{control}-R1-task",
        control_id=control,
        title=f"Fix {control}",
        status=status,
        priority=prio,
        description=text,
    )


def req(control: str, status: str, rationale: str = "") -> RequirementResult:
    return RequirementResult(
        control_id=control,
        requirement_id=f"{control}-R1",
        status=status,
        control_status="NEEDS_ATTENTION" if status != "met" else "COMPLIANT",
        rationale=rationale,
    )


BEFORE = Snapshot(
    label="before",
    assessment_id="a1",
    findings=(
        task("ENC-1", Priority.LOW, text=f"Encrypt {SAMPLE.topic_arn}"),
        task(
            "NET-1",
            Priority.HIGH,
            text=f"Remove the SSH rule from {SAMPLE.security_group_id}",
        ),
        task("LOG-1", Priority.MEDIUM),
    ),
    requirements=(
        req("NET-1", "not_met"),
        req("LOG-1", "not_met", f"Bucket {SAMPLE.bucket_name} has no access logging"),
        req("ENC-1", "not_met"),
    ),
)


def test_rank_orders_by_priority_and_drops_closed() -> None:
    closed = task("ZZZ-1", Priority.HIGH, status="COMPLETED")
    ranked = rank((*BEFORE.findings, closed))
    assert [f.control_id for f in ranked] == ["NET-1", "LOG-1", "ENC-1"]


def test_verdict_passes_when_group_finding_closes() -> None:
    after = Snapshot(
        label="after",
        assessment_id="a2",
        findings=(
            BEFORE.findings[0],
            task("NET-1", Priority.HIGH, status="COMPLETED"),
            BEFORE.findings[2],
        ),
        requirements=(req("NET-1", "met"), *BEFORE.requirements[1:]),
    )
    d = diff(BEFORE, after)
    assert [f.control_id for f in d.closed] == ["NET-1"]
    assert d.now_met == ("NET-1-R1",)
    v = verdict(BEFORE, after, SAMPLE)
    assert v.passed, v.lines


def test_verdict_fails_when_nothing_closes() -> None:
    v = verdict(BEFORE, BEFORE.model_copy(update={"label": "after"}), SAMPLE)
    assert not v.passed
    assert "none of those findings closed" in v.lines[-1]


def test_verdict_fails_without_a_tied_finding() -> None:
    untied = BEFORE.model_copy(
        update={
            "findings": (task("NET-1", Priority.HIGH),),
            "requirements": (req("NET-1", "not_met"),),
        }
    )
    v = verdict(untied, untied, SAMPLE)
    assert not v.passed
    assert v.lines[0].startswith("FAIL: no finding")


def test_topic_alone_does_not_count() -> None:
    only_topic = BEFORE.model_copy(update={"findings": (BEFORE.findings[0],)})
    v = verdict(only_topic, only_topic.model_copy(update={"findings": ()}), SAMPLE)
    assert not v.passed
