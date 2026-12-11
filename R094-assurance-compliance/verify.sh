#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The demo's pass/fail check. Exits non-zero on any failure.
#
#   ./verify.sh --local   offline gates (ruff, mypy --strict, pytest, bash -n) and cdk synth (both flags)
#   ./verify.sh           the above, then the real-AWS check on what ./run.sh saved: a finding that names
#                         the sample bucket or security group, resolved after the fix
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

info "Offline gates"
(cd "$HERE" && uv run --quiet ruff format --check . && uv run --quiet ruff check . \
  && uv run --quiet mypy && uv run --quiet pytest -q) >&2
for f in "$HERE"/*.sh; do bash -n "$f"; done
ok "ruff, mypy --strict, pytest, bash -n"

info "cdk synth (no account needed)"
ensure_cdk
export R094_STACK_NAME="$STACK" R094_PREFIX="$PREFIX"
(cd "$HERE/cdk" && cdk synth -c fix=false --quiet >/dev/null && cdk synth -c fix=true --quiet >/dev/null)
ok "cdk synth: fix=false and fix=true"
[[ "${1:-}" == "--local" ]] && { ok "Local verification passed."; exit 0; }

info "Real AWS"
[[ -f "$STATE_DIR/before.json" && -f "$STATE_DIR/after.json" ]] \
  || die "No saved assessments in $STATE_DIR. Run ./run.sh first."
r094 report --outputs "$OUTPUTS"
ok "Verification passed."
