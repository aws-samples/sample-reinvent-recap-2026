#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R041 verify: offline gates, then (if the harness exists) read-only checks against AWS.
#
#   ./verify.sh             lint, format, types, tests, script syntax, then the AWS checks
#   ./verify.sh --offline   skip the AWS checks
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

OFFLINE=0
[[ "${1:-}" == "--offline" ]] && OFFLINE=1

info "Offline gates"
( cd "$HERE"
  for f in lib.sh setup.sh run.sh verify.sh teardown.sh; do bash -n "$f"; done
  ok "bash -n on every script"
  # One gate per line: set -e ignores a failure on the left of &&, which printed PASS after a failure.
  uv run --quiet ruff check src tests
  uv run --quiet ruff format --check src tests >/dev/null
  ok "ruff check and ruff format --check"
  uv run --quiet mypy --strict src tests >/dev/null
  ok "mypy --strict src tests"
  uv run --quiet pytest -q >/dev/null
  ok "pytest" )

[[ "$OFFLINE" == "1" ]] && exit 0
load_config
info "AWS checks (read-only) in $R041_REGION"
SHOW="$(admin show)" || die "No harness yet. Run ./setup.sh first."
log "  $SHOW"
[[ "$SHOW" == *" READY "* ]] || die "Harness is not READY."
ok "harness is READY"
[[ "$SHOW" == *"model $R041_DEFAULT_MODEL_ID"* ]] || die "Default model drifted: $SHOW"
ok "harness default is still $R041_DEFAULT_MODEL_ID (turn 2's override did not stick)"
TRUST="$(aws iam get-role --role-name "$R041_ROLE_NAME" --query Role.AssumeRolePolicyDocument --output json)"
[[ "$TRUST" == *"aws:SourceAccount"* && "$TRUST" == *"aws:SourceArn"* ]] || die "Trust policy lacks the SourceAccount/SourceArn conditions."
ok "execution role trust policy has aws:SourceAccount and aws:SourceArn conditions"
ok "Verify complete."
