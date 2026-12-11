#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline gates: bash -n, ruff, mypy --strict, pytest. No AWS calls.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$HERE"
for f in lib.sh setup.sh run.sh verify.sh teardown.sh tests/run-tests.sh; do bash -n "$f"; done
echo "bash -n: ok"
uv sync --quiet
uv run --quiet ruff check src tests
uv run --quiet ruff format --check src tests
uv run --quiet mypy src tests
uv run --quiet pytest -q
echo "All checks passed."
