#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker and no AWS account needed.
#   tests/run-tests.sh
# Script syntax, the app's own tests (dashboard, 50 concurrent streams, CPU burn, token check,
# malformed requests), deploy.sh against a stand-in aws, the CLI having
# the lambda-web commands this demo uses, and a short local load test.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
check "app unit tests (node --test)" bash -c "cd '$HERE/app' && npm test"
check "deploy.sh limits, demo token and input checks (stand-in aws, no AWS call)" bash "$HERE/tests/deploy-stub-test.sh"
check "app has no dependencies to install" bash -c "! grep -q '\"dependencies\"' '$HERE/app/package.json'"

if command -v aws >/dev/null 2>&1; then
  for c in deploy get-web-function get-web-function-endpoint delete-web-function list-web-functions create-web-function; do
    check "aws lambda-web $c exists in this CLI" aws lambda-web "$c" help
  done
else
  printf 'skip  AWS CLI checks (aws not found)\n'
fi

TMPCFG="$(mktemp)"; printf 'load_total: 60\nload_parallel: 40\nload_seconds: 3\nlocal_port: 3967\n' >"$TMPCFG"
OUT="$(bash "$HERE/run.sh" --config "$TMPCFG" 2>&1)"
rm -f "$TMPCFG"
check "local run opens all 60 streams" grep -q 'Streams opened (200): 60' <<<"$OUT"
check "local run reports one environment with peak 40" grep -qE 'peak +40' <<<"$OUT"
check "local run labels the machine correctly" grep -q '(your machine)' <<<"$OUT"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; printf '%s\n' "$OUT" | tail -n 15; exit 1; fi
