# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Pure logic: rank findings, diff two assessments, decide the verdict. No AWS calls here."""

from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from enum import StrEnum
from typing import Final

from pydantic import BaseModel, ConfigDict


class Priority(StrEnum):
    HIGH = "HIGH"
    MEDIUM = "MEDIUM"
    LOW = "LOW"
    NONE = "NONE"


PRIORITY_RANK: Final[dict[Priority, int]] = {
    Priority.HIGH: 0,
    Priority.MEDIUM: 1,
    Priority.LOW: 2,
    Priority.NONE: 3,
}
OPEN_TASK_STATUSES: Final[frozenset[str]] = frozenset({"OPEN", "PENDING"})
MET: Final[str] = "met"


class Finding(BaseModel):
    """One remediation task: a requirement that an assessment found not met."""

    model_config = ConfigDict(frozen=True)

    task_id: str
    control_id: str
    title: str
    status: str
    priority: Priority = Priority.NONE
    description: str = ""

    @property
    def is_open(self) -> bool:
        return self.status in OPEN_TASK_STATUSES


class RequirementResult(BaseModel):
    """How the latest assessment scored one requirement, with the evaluator's reason."""

    model_config = ConfigDict(frozen=True)

    control_id: str
    requirement_id: str
    status: str
    control_status: str
    rationale: str = ""


class Snapshot(BaseModel):
    """What one assessment produced. Written to disk so `report` can compare before and after."""

    model_config = ConfigDict(frozen=True)

    label: str
    assessment_id: str
    findings: tuple[Finding, ...]
    requirements: tuple[RequirementResult, ...]


@dataclass(frozen=True, slots=True)
class SampleResources:
    """Identifiers from the CDK stack outputs, used to tie a finding to a sample resource."""

    bucket_name: str
    security_group_id: str
    topic_arn: str

    def ids(self) -> tuple[str, ...]:
        return (self.bucket_name, self.security_group_id, self.topic_arn)


def rank(findings: Iterable[Finding]) -> tuple[Finding, ...]:
    """Open findings first by priority (HIGH first), then by control ID for a stable order."""
    return tuple(
        sorted(
            (f for f in findings if f.is_open),
            key=lambda f: (PRIORITY_RANK[f.priority], f.control_id, f.task_id),
        )
    )


def mentioned_resources(text: str, sample: SampleResources) -> tuple[str, ...]:
    """The sample resource identifiers that appear in a finding's text."""
    return tuple(i for i in sample.ids() if i and i in text)


def finding_resources(
    finding: Finding, requirements: Sequence[RequirementResult], sample: SampleResources
) -> tuple[str, ...]:
    """Sample resources named by the task or by the rationale of its control's requirement."""
    texts = [finding.title, finding.description]
    texts += [r.rationale for r in requirements if r.control_id == finding.control_id]
    return tuple(dict.fromkeys(i for t in texts for i in mentioned_resources(t, sample)))


@dataclass(frozen=True, slots=True)
class Diff:
    closed: tuple[Finding, ...]
    still_open: tuple[Finding, ...]
    new: tuple[Finding, ...]
    now_met: tuple[str, ...]  # requirement IDs that went from not met to met


def diff(before: Snapshot, after: Snapshot) -> Diff:
    """Compare two snapshots by task ID and by requirement status."""
    after_open = {f.task_id: f for f in after.findings if f.is_open}
    before_open = {f.task_id: f for f in before.findings if f.is_open}
    before_req = {r.requirement_id: r.status for r in before.requirements}
    now_met = tuple(
        r.requirement_id
        for r in after.requirements
        if r.status == MET and before_req.get(r.requirement_id, MET) != MET
    )
    return Diff(
        closed=tuple(f for k, f in before_open.items() if k not in after_open),
        still_open=tuple(f for k, f in after_open.items() if k in before_open),
        new=tuple(f for k, f in after_open.items() if k not in before_open),
        now_met=now_met,
    )


@dataclass(frozen=True, slots=True)
class Verdict:
    passed: bool
    lines: tuple[str, ...]


def verdict(before: Snapshot, after: Snapshot, sample: SampleResources) -> Verdict:
    """WORKING when a finding tied to the sample bucket or security group closes after the fix.

    "Tied" means the task text or its requirement's rationale names the bucket or the group ID.
    "Closed" means the task is no longer open, or its requirement went from not met to met.
    """
    d = diff(before, after)
    closed_controls = {f.control_id for f in d.closed}
    closed_controls |= {r.rsplit("-R", 1)[0] for r in d.now_met}
    targets = (sample.bucket_name, sample.security_group_id)
    lines: list[str] = []
    tied_before = [
        (f, ids)
        for f in rank(before.findings)
        if (
            ids := tuple(
                i for i in finding_resources(f, before.requirements, sample) if i in targets
            )
        )
    ]
    if not tied_before:
        lines.append("FAIL: no finding in the first assessment names the sample bucket or group")
        return Verdict(False, tuple(lines))
    for f, ids in tied_before:
        lines.append(f"finding {f.control_id} ({f.priority}) names {', '.join(ids)}")
    resolved = [f for f, _ in tied_before if f.control_id in closed_controls]
    if not resolved:
        lines.append("FAIL: none of those findings closed in the second assessment")
        return Verdict(False, tuple(lines))
    for f in resolved:
        lines.append(f"resolved after the fix: {f.control_id} {f.title}")
    return Verdict(True, tuple(lines))
