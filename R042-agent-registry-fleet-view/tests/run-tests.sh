#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS account.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done

card_check() {
  python3 "$HERE/descriptors.py" r042-x "Does things" things | python3 -c '
import json, sys
d = json.load(sys.stdin)
a = d["a2aAgentCard"]
card = json.loads(a["data"])          # data must be a JSON *string* holding the card
assert a["dataSchemaVersion"] == "0.3"
assert card["name"] == "r042-x" and card["skills"][0]["id"] == "things" and card["url"].startswith("https://")'
}
check "agent card descriptor is a valid A2A card inside a JSON string" card_check

# Request shapes: the CLI validates arguments locally before it connects, so we point it at a closed port
# and fail only on validation / usage errors (a connection error means the arguments were accepted).
shape_check() {
  export AWS_DEFAULT_REGION=us-east-1 AWS_MAX_ATTEMPTS=1
  local c out d
  c='aws agent-registry-control --no-cli-pager --endpoint-url http://127.0.0.1:1 --cli-connect-timeout 1'
  d="$(python3 "$HERE/descriptors.py" n d s)"
  out="$(
    $c create-registry-record --registry-id aaaaaaaaaaaa --name r042-n --record-type AGENT --descriptors "$d" 2>&1
    $c quarantine-registered-workload --registry-id aaaaaaaaaaaa --record-id bbbbbbbbbbbb --reason r 2>&1
    $c update-registry-record-status --registry-id aaaaaaaaaaaa --record-id bbbbbbbbbbbb --status DEPRECATED --status-reason r 2>&1
    $c create-registry --name r042 --auto-detection-configuration scope=ACCOUNT,enabled=true 2>&1
  )"
  ! printf '%s' "$out" | grep -Eqi 'ParamValidation|Unknown options|invalid choice|usage:'
}
check "CLI accepts the arguments run.sh uses (installed aws CLI has agent-registry-control)" shape_check
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
check "run.sh -h exits 0" bash "$HERE/run.sh" -h
check "config.example.yaml keeps the Emulator default port 9297" grep -q '^emulator_port: 9297' "$HERE/config.example.yaml"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
