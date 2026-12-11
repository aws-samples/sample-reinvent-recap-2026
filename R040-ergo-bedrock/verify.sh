#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no AWS account, no Docker, no network after the first uv sync.
#
#   ./verify.sh
#
# Runs ruff, mypy --strict and the demo's tests, checks shell syntax, and confirms that
# sample_repo's test really fails before any agent touches it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
require_cmd uv
cd "$HERE"

info "uv sync"
uv sync --locked --quiet
info "ruff check";          uv run ruff check
info "ruff format --check"; uv run ruff format --check
info "mypy --strict";       uv run mypy --strict src tests
info "pytest";              uv run pytest -q
info "bash -n"
for f in run.sh verify.sh teardown.sh; do bash -n "$f"; done
ok "bash -n run.sh verify.sh teardown.sh"

info "sample_repo must fail before the fix"
if (cd sample_repo && uv run --project .. pytest -q >/dev/null 2>&1); then
  die "sample_repo's tests pass already; the demo has nothing to fix."
fi
ok "sample_repo has a failing test, as intended"
ok "All offline checks passed."
