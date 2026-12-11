#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The demo's pass/fail check. Exits non-zero on any failure.
#
#   ./verify.sh --local   offline gates only: ruff, mypy --strict, pytest, bash -n (no account)
#   ./verify.sh           the gates, then real AWS: `./run_gate.sh good` must exit 0 and print Passed,
#                         and `./run_gate.sh bad` must exit 1 and name at least one regressed case.
#                         Asks first: the runs cost about USD 0.10 to 0.60.
#   ./verify.sh --yes     the same, no question (for scripts)
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

MODE="${1:-}"
case "$MODE" in
  ""|--local|--yes) ;;
  *) die "Unknown option '$MODE'. Use --local, --yes or nothing." ;;
esac

info "Offline gates"
(cd "$HERE" && uv run --quiet ruff format --check . && uv run --quiet ruff check . && uv run --quiet mypy \
  && uv run --quiet pytest -q) >&2
for f in "$HERE"/*.sh; do bash -n "$f"; done
ok "ruff, mypy --strict, pytest, bash -n"
if [[ "$MODE" == "--local" ]]; then ok "Local verification passed."; exit 0; fi

aws_env
ACCOUNT="$(account_id)" || die "No AWS credentials. Sign in and export AWS_PROFILE."
info "Next: two real runs of experiment $EXPERIMENT in account $ACCOUNT, $REGION (about 8 minutes, USD 0.10 to 0.60)"
if [[ "$MODE" != "--yes" ]]; then
  read -r -p "Continue? [y/N] " a; [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, no runs started."
fi

mkdir -p "$OUT"
FAIL=0

info "./run_gate.sh good (expect exit 0 and Passed)"
set +e; "$HERE/run_gate.sh" good | tee "$OUT/verify-good.log"; GOOD_RC=${PIPESTATUS[0]}; set -e
if [[ "$GOOD_RC" == "0" ]] && grep -q '^Verdict: Passed' "$OUT/verify-good.log"; then
  ok "good: exit 0, Passed"
else
  printf 'FAIL good: exit %s, verdict line: %s\n' "$GOOD_RC" "$(grep '^Verdict:' "$OUT/verify-good.log" | tail -n 1)"; FAIL=1
fi

info "./run_gate.sh bad (expect exit 1 and at least one regressed case)"
set +e; "$HERE/run_gate.sh" bad | tee "$OUT/verify-bad.log"; BAD_RC=${PIPESTATUS[0]}; set -e
REGRESSED="$(sed -n -E 's/^Regressed cases \(([0-9]+)\).*/\1/p' "$OUT/verify-bad.log" | tail -n 1)"
if [[ "$BAD_RC" == "1" ]] && grep -q '^Verdict: Failed' "$OUT/verify-bad.log" && [[ "${REGRESSED:-0}" -ge 1 ]]; then
  ok "bad: exit 1, Failed, $REGRESSED regressed cases listed"
else
  printf 'FAIL bad: exit %s, regressed cases listed: %s\n' "$BAD_RC" "${REGRESSED:-none}"; FAIL=1
fi

if [[ "$FAIL" == "0" ]]; then echo "PASS"; else echo "FAIL"; exit 1; fi
