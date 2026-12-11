# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Write the demo's Parquet file: 100,000 monster contracts from a notice board.

Usage:
  uv run python src/make_parquet.py write OUT_FILE [ROWS]
  uv run python src/make_parquet.py count FILE      row count from the Parquet footer
"""

from __future__ import annotations

import random
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Final

import pyarrow as pa
import pyarrow.parquet as pq

DEFAULT_ROWS: Final[int] = 100_000
SEED: Final[int] = 36
MONSTERS: Final[tuple[str, ...]] = (
    "drowner",
    "ghoul",
    "nekker",
    "griffin",
    "noonwraith",
    "striga",
    "leshen",
    "wyvern",
)
REGIONS: Final[tuple[str, ...]] = ("Velen", "Novigrad", "Skellige", "Toussaint", "Kaer Morhen")

FIELD_TYPES: Final[dict[str, pa.DataType]] = {
    "contract_id": pa.int64(),
    "monster": pa.string(),
    "region": pa.string(),
    "bounty_crowns": pa.float64(),
}
SCHEMA: Final[pa.Schema] = pa.schema(FIELD_TYPES)


@dataclass(frozen=True, slots=True)
class Contracts:
    """Column-oriented contracts, ready for a Parquet write. Tuples: nobody mutates them later."""

    contract_id: tuple[int, ...]
    monster: tuple[str, ...]
    region: tuple[str, ...]
    bounty_crowns: tuple[float, ...]

    @property
    def rows(self) -> int:
        return len(self.contract_id)


def generate(rows: int, seed: int = SEED) -> Contracts:
    """Build `rows` deterministic contracts. Same seed, same file, same totals on every machine."""
    if rows <= 0:
        raise ValueError(f"rows must be positive, got {rows}")
    rng = random.Random(seed)
    monsters = tuple(rng.choice(MONSTERS) for _ in range(rows))
    return Contracts(
        contract_id=tuple(range(1, rows + 1)),
        monster=monsters,
        region=tuple(rng.choice(REGIONS) for _ in range(rows)),
        bounty_crowns=tuple(round(rng.uniform(20.0, 800.0), 2) for _ in range(rows)),
    )


def to_table(contracts: Contracts) -> pa.Table:
    return pa.table(
        {
            "contract_id": list(contracts.contract_id),
            "monster": list(contracts.monster),
            "region": list(contracts.region),
            "bounty_crowns": list(contracts.bounty_crowns),
        },
        schema=SCHEMA,
    )


def parquet_rows(path: Path) -> int:
    """Row count from the Parquet footer, without reading the data."""
    return pq.ParquetFile(path).metadata.num_rows


def main(argv: list[str]) -> int:
    match argv[1:]:
        case ["count", path]:
            print(parquet_rows(Path(path)))
            return 0
        case ["write", path, *rest] if len(rest) <= 1:
            out = Path(path)
            rows = int(rest[0]) if rest else DEFAULT_ROWS
            out.parent.mkdir(parents=True, exist_ok=True)
            pq.write_table(to_table(generate(rows)), out)
            print(f"wrote {parquet_rows(out)} rows to {out} ({out.stat().st_size // 1024} KiB)")
            return 0
        case _:
            print(__doc__, file=sys.stderr)
            return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
