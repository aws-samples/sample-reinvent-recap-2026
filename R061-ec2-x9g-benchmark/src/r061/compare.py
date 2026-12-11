# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Parse bench/stream.sh output, take medians and print the side-by-side table. No AWS calls."""

from __future__ import annotations

import json
import statistics
from collections.abc import Mapping, Sequence
from dataclasses import asdict, dataclass
from enum import StrEnum
from typing import Final

RUNS: Final[int] = 3


class Kernel(StrEnum):
    """The four STREAM kernels, in the order STREAM prints them."""

    COPY = "Copy"
    SCALE = "Scale"
    ADD = "Add"
    TRIAD = "Triad"


_NAMES: Final[frozenset[str]] = frozenset(k.value for k in Kernel)


class ParseError(ValueError):
    """The benchmark output is not what bench/stream.sh prints."""


@dataclass(frozen=True, slots=True)
class Result:
    """One instance: what it is and the median MB/s per kernel over RUNS runs."""

    instance_type: str
    instance_id: str
    vcpus: int
    cpu: str
    mbps: tuple[float, float, float, float]  # Kernel order
    gcc: str = "unknown"  # the AMI and gcc float day to day, so each result records both
    ami: str = "unknown"

    def rate(self, k: Kernel) -> float:
        return self.mbps[list(Kernel).index(k)]


def parse(output: str, instance_type: str, instance_id: str, vcpus: int) -> Result:
    """Read `INFO cpu|gcc ...` and `<Kernel> <MB/s>` lines; require RUNS values per kernel."""
    runs: dict[Kernel, list[float]] = {k: [] for k in Kernel}
    cpu = "unknown"
    gcc = "unknown"
    for raw in output.splitlines():
        parts = raw.split()
        if len(parts) >= 3 and parts[:2] == ["INFO", "cpu"]:
            cpu = " ".join(parts[2:])
        elif len(parts) == 3 and parts[:2] == ["INFO", "gcc"]:
            gcc = parts[2]
        elif len(parts) == 2 and parts[0] in _NAMES:
            try:
                runs[Kernel(parts[0])].append(float(parts[1]))
            except ValueError as e:
                raise ParseError(f"bad rate in line {raw!r}") from e
    for k, values in runs.items():
        if len(values) != RUNS:
            raise ParseError(f"{instance_type}: expected {RUNS} {k} values, got {len(values)}")
    med = tuple(statistics.median(runs[k]) for k in Kernel)
    return Result(instance_type, instance_id, vcpus, cpu, (med[0], med[1], med[2], med[3]), gcc)


def pct(new: float, old: float) -> float:
    """Percent difference of new over old (positive = new is faster)."""
    if old <= 0:
        raise ParseError("old rate must be positive")
    return (new - old) / old * 100.0


def render_table(new: Result, old: Result, region: str) -> str:
    head = (
        f"{region}   {new.instance_type} ({new.vcpus} vCPU, {new.cpu})"
        f"   vs   {old.instance_type} ({old.vcpus} vCPU, {old.cpu})"
    )
    lines = [
        head,
        f"{'kernel':<8}{new.instance_type + ' MB/s':>18}{old.instance_type + ' MB/s':>18}"
        f"{'difference':>12}",
    ]
    for k in Kernel:
        a, b = new.rate(k), old.rate(k)
        lines.append(f"{k.value:<8}{a:>18,.0f}{b:>18,.0f}{pct(a, b):>+11.1f}%")
    lines.append(f"median of {RUNS} runs each; single thread on {new.vcpus} vCPU")
    lines.append(f"gcc {new.gcc} / {old.gcc}; AMI {new.ami} / {old.ami}")
    return "\n".join(lines)


def to_json(new: Result, old: Result, region: str) -> str:
    return json.dumps({"region": region, "new": asdict(new), "old": asdict(old)}, indent=2)


def _result(d: Mapping[str, object]) -> Result:
    mbps = d["mbps"]
    if not isinstance(mbps, Sequence) or len(mbps) != len(Kernel):
        raise ParseError("results file: mbps must list 4 rates")
    rates = tuple(float(str(x)) for x in mbps)
    return Result(
        instance_type=str(d["instance_type"]),
        instance_id=str(d["instance_id"]),
        vcpus=int(str(d["vcpus"])),
        cpu=str(d["cpu"]),
        mbps=(rates[0], rates[1], rates[2], rates[3]),
        gcc=str(d.get("gcc", "unknown")),
        ami=str(d.get("ami", "unknown")),
    )


def from_json(text: str) -> tuple[Result, Result, str]:
    """(new, old, region) from a file written by to_json."""
    d = json.loads(text)
    if not isinstance(d, dict):
        raise ParseError("results file is not a JSON object")
    try:
        return _result(d["new"]), _result(d["old"]), str(d["region"])
    except (KeyError, TypeError, ValueError) as e:
        raise ParseError(f"results file is malformed: {e}") from e
