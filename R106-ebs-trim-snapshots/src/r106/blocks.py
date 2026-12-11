# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Pure logic: block counts, the result table and the pass/fail decision. No AWS calls here."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from typing import Final

from r106.config import Trim

GIB: Final[int] = 1024**3
# TRIM volume's snapshot 2 must hold at most this share of the other volume's snapshot 2.
MAX_TRIM_RATIO: Final[float] = 0.25
# The no-TRIM volume's snapshot 2 must still carry at least this share of the data written.
MIN_KEPT_RATIO: Final[float] = 0.8


@dataclass(frozen=True, slots=True)
class SnapshotSize:
    """What ListSnapshotBlocks reported for one snapshot."""

    snapshot_id: str
    blocks: int
    block_size: int

    @property
    def gib(self) -> float:
        return self.blocks * self.block_size / GIB


@dataclass(frozen=True, slots=True)
class VolumeRow:
    """One line of the result table."""

    name: str
    volume_id: str
    trim_on_attach: str
    trim_state: str
    snap1: SnapshotSize
    snap2: SnapshotSize


@dataclass(frozen=True, slots=True)
class Verdict:
    passed: bool
    reasons: tuple[str, ...]


def render_table(rows: Sequence[VolumeRow]) -> str:
    """Fixed-width table: one row per volume, sizes from the EBS direct APIs."""
    head = (
        f"{'volume':<14}{'TrimOnAttach':<14}{'TrimState':<11}{'snapshot 1':>14}{'snapshot 2':>14}"
    )
    lines = [head, "-" * len(head)]
    for r in rows:
        lines.append(
            f"{r.name:<14}{r.trim_on_attach:<14}{r.trim_state:<11}"
            f"{_cell(r.snap1):>14}{_cell(r.snap2):>14}"
        )
    return "\n".join(lines)


def _cell(s: SnapshotSize) -> str:
    return f"{s.gib:6.2f} GiB"


def decide(rows: Sequence[VolumeRow], data_gib: int) -> Verdict:
    """The Verification check: TrimState enabled on exactly one volume, and its snapshot 2
    has far fewer blocks than the other volume's snapshot 2, which still carries the data."""
    on = [r for r in rows if r.trim_state == Trim.ENABLED]
    off = [r for r in rows if r.trim_state == Trim.DISABLED]
    if len(on) != 1 or len(off) != 1:
        states = ", ".join(f"{r.name}={r.trim_state}" for r in rows) or "no volumes"
        return Verdict(False, (f"expected one enabled and one disabled TrimState, got {states}",))
    trim, plain = on[0], off[0]
    reasons: list[str] = []
    if plain.snap2.gib < MIN_KEPT_RATIO * data_gib:
        reasons.append(
            f"{plain.name} snapshot 2 holds {plain.snap2.gib:.2f} GiB, "
            f"expected about {data_gib} GiB"
        )
    if trim.snap2.blocks > MAX_TRIM_RATIO * plain.snap2.blocks:
        reasons.append(
            f"{trim.name} snapshot 2 has {trim.snap2.blocks} blocks, not far fewer than "
            f"{plain.snap2.blocks}"
        )
    if reasons:
        return Verdict(False, tuple(reasons))
    saved = plain.snap2.gib - trim.snap2.gib
    return Verdict(
        True,
        (
            f"TrimState enabled on {trim.name} only; its snapshot 2 has {trim.snap2.blocks} "
            f"blocks vs {plain.snap2.blocks} ({saved:.2f} GiB of deleted data left out)",
        ),
    )
