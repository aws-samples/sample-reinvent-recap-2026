#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The demo's pass/fail check. Exits non-zero on any failure.
#
#   ./verify.sh --local   offline gates (ruff, mypy --strict, pytest, bash -n) and `cdk synth` of both apps
#   ./verify.sh           the above, then real AWS: the agent space exists (GetAgentSpace) and the PR
#                         recorded by ./run.sh --real-aws has at least one comment from the Ops Agent app
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

info "Offline gates"
(cd "$HERE" && uv run --quiet ruff format --check . && uv run --quiet ruff check . && uv run --quiet mypy \
  && uv run --quiet pytest -q) >&2
for f in "$HERE"/*.sh "$HERE"/scripts/*.sh; do bash -n "$f"; done
ok "ruff, mypy --strict, pytest, bash -n"

info "cdk synth (no account needed)"
ensure_cdk
cdk_agent_space synth --quiet >/dev/null
ok "cdk synth: agent space app"
cdk_app synth --quiet >/dev/null
ok "cdk synth: potion shop app"
[[ "${1:-}" == "--local" ]] && { ok "Local verification passed."; exit 0; }

info "Real AWS + GitHub"
aws_env; gh_env; load_state
[[ -n "$AGENT_SPACE_ID" ]] || die "No agent space recorded in $STATE_FILE. Run ./run.sh --real-aws first."
r076 verify --space-id "$AGENT_SPACE_ID" --repo "$FULL_REPO" --pr "${PR_NUMBER:-0}" --login-pattern "$LOGIN_PATTERN"
ok "Verification passed."
