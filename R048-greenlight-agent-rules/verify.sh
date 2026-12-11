#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
#
# The demo's pass/fail check. Exits non-zero on any failure.
#
#   ./verify.sh --local   offline: ruff, mypy --strict, pytest, bash -n, cargo fmt/clippy/test/build,
#                         cdk synth, and the Rust agent against the stand-in gateway (50 allowed, 500 denied)
#   ./verify.sh           the above, then real AWS after you approved and applied in Greenlight:
#                         engine in ENFORCE, Greenlight's pb_ policies on it, 50 USD ALLOWED, 500 USD DENIED
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

info "Offline gates"
(cd "$HERE" && uv run --quiet ruff format --check . && uv run --quiet ruff check . && uv run --quiet mypy \
  && uv run --quiet pytest -q) >&2
for f in "$HERE"/*.sh; do bash -n "$f"; done
ok "ruff, mypy --strict, pytest, bash -n"
build_agent   # writes Cargo.lock on a fresh clone, so the --locked gates below have one
(cd "$HERE/agent" && cargo fmt --check && cargo clippy --locked --quiet --all-targets -- -D warnings \
  && cargo test --locked --quiet && cargo build --release --locked --quiet) >&2
ok "cargo fmt --check, clippy -D warnings, cargo test, cargo build --release --locked"

ensure_cdk
(export NAME_PREFIX="$PREFIX" CDK_DEFAULT_REGION="$REGION"; cdk_run synth --quiet >/dev/null)
ok "cdk synth: $STACK"

LOCAL_LOG="$(mktemp)"
trap 'rm -f "$LOCAL_LOG"' EXIT
DECISIONS_LOG="$LOCAL_LOG" "$HERE/run.sh" --local >/dev/null
r048 check "$LOCAL_LOG" 50:ALLOWED 500:DENIED 300:ALLOWED
ok "Rust agent against the stand-in gateway"
[[ "${1:-}" == "--local" ]] && { ok "Local verification passed."; exit 0; }

info "Real AWS"
aws_env; gateway_env
MODE="$(aws bedrock-agentcore-control get-gateway --gateway-identifier "$GATEWAY_ID" \
  --query policyEngineConfiguration.mode --output text)"
echo "policy engine mode on $GATEWAY_ID: $MODE"
[[ "$MODE" == "ENFORCE" ]] || die "The engine is not enforcing yet. In Kiro: 'promote', choose Enforce, and accept the switch of the engine to enforce (prompts.md step 6)."
aws bedrock-agentcore-control list-policies --policy-engine-id "$ENGINE_ID" \
  --query "policies[].[name,status,enforcementMode]" --output text
PB="$(aws bedrock-agentcore-control list-policies --policy-engine-id "$ENGINE_ID" \
  --query "length(policies[?starts_with(name, 'pb_') && status=='ACTIVE'])" --output text)"
[[ "$PB" -ge 1 ]] || die "No active Greenlight (pb_) policies on engine $ENGINE_ID. Approve and apply first (prompts.md)."
ok "$PB active Greenlight policies on the engine"
if [[ -d "$PROJECT/.greenlight" ]]; then ok "Greenlight's approved versions and report: $PROJECT/.greenlight"
else warn "No $PROJECT/.greenlight folder (did you run Greenlight in another folder?)"; fi

LIVE_LOG="$WORK/verify.log"; : > "$LIVE_LOG"
DECISIONS_LOG="$LIVE_LOG" "$HERE/run.sh" --direct >/dev/null
r048 check "$LIVE_LOG" 50:ALLOWED 500:DENIED
ok "Verification passed."
