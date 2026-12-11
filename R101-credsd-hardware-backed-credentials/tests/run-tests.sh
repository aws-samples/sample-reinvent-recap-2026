#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no sign-in and no changes to credsd.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
check "policy is valid JSON with one Allow statement" python3 -c "import json; d=json.load(open('$HERE/policies/list-buckets-only.json')); assert d['Statement'][0]['Effect']=='Allow'"
if command -v creds >/dev/null 2>&1; then
  check "creds is installed" creds --version
  check "credsd is installed and running" bash -c "credsd status 2>/dev/null | grep -q 'running: *true'"
  for c in bootstrap get list remove; do check "creds $c exists" creds "$c" --help; done
  check "creds get supports --policy and --agentic" bash -c "creds get --help | grep -q -- '--policy' && creds get --help | grep -q -- '--agentic'"
else
  printf 'skip  credsd checks (creds not installed: see README)\n'
fi
check "step 1 runs on its own (writes only a fake example key)" bash -c "cd '$HERE' && ./run.sh --no-pause --only 1 | grep -q AKIAIOSFODNN7EXAMPLE"  # pragma: allowlist secret

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
