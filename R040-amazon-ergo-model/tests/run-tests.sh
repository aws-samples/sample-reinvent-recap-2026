#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS account. The first run creates the Python environment.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
source "$HERE/lib.sh"
ensure_venv >/dev/null 2>&1
PY="$VENV/bin/python"
check "unit tests: tool sandbox, Converse request shape, loop with stub client" env PYTHONDONTWRITEBYTECODE=1 "$PY" "$HERE/tests/test_agent.py"
check "sample_repo has exactly one failing test (verify.sh)" "$HERE/verify.sh"
check "run.sh --local fixes the test end to end" bash -c "'$HERE/run.sh' --local | grep -q 'pytest exit code 0'"
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
check "config.example.yaml keys are all read by the scripts" bash -c "
  for k in \$(sed -n -E 's/^([a-z_]+):.*/\1/p' '$HERE/config.example.yaml'); do
    grep -q \"\$k\" '$HERE'/run.sh '$HERE'/lib.sh || exit 1
  done"
# Teardown deletes only what this demo created: a configured venv path with no ownership marker is left alone.
check "teardown.sh --venv leaves a directory this demo did not create" bash -c "
  d=\$(mktemp -d); trap 'rm -rf \"\$d\" \"\$d.yaml\"' EXIT
  touch \"\$d/keep.txt\"; printf 'venv: %s\nemulator_port: 9\n' \"\$d\" > \"\$d.yaml\"
  '$HERE/teardown.sh' --venv --config \"\$d.yaml\" && [[ -f \"\$d/keep.txt\" ]]"
check "teardown.sh --venv removes a venv this demo created (marker present)" bash -c "
  d=\$(mktemp -d); trap 'rm -rf \"\$d\" \"\$d.yaml\"' EXIT
  printf 'home = x\n' > \"\$d/pyvenv.cfg\"; : > \"\$d/.r040-demo-venv\"; printf 'venv: %s\nemulator_port: 9\n' \"\$d\" > \"\$d.yaml\"
  '$HERE/teardown.sh' --venv --config \"\$d.yaml\" && [[ ! -e \"\$d\" ]]"
find "$HERE" -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
