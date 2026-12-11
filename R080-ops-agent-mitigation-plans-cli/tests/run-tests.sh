#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no AWS account, no network.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/scripts/*.sh "$HERE"/tests/*.sh; do check "bash -n ${f#$HERE/}" bash -n "$f"; done
check "python files compile" python3 -m py_compile "$HERE"/tools/*.py "$HERE"/tests/*.py
check "unit tests (journal parsing, plan stages, approval extraction)" python3 "$HERE/tests/test_offline.py"
check "template parses as YAML-ish CloudFormation (resources present)" bash -c "grep -q 'AWS::DevOpsAgent::AgentSpace' '$HERE/cfn/stack.yaml' && grep -q 'AWS::DevOpsAgent::Association' '$HERE/cfn/stack.yaml'"
check "directed actions turned on in the template" grep -q 'ElevatedActionsEnabled: true' "$HERE/cfn/stack.yaml"
check "elevated role trusts all three STS actions" grep -q 'sts:AssumeRole, sts:SetSourceIdentity, sts:TagSession' "$HERE/cfn/stack.yaml"
check "elevated role has no wildcard resource" bash -c "! sed -n '/ElevatedRole:/,/AgentSpace:/p' '$HERE/cfn/stack.yaml' | grep -q \"Resource: '\\*'\""
check "elevated role does not use the broad managed policy" bash -c "! grep -q AIDevOpsAgentActionsPolicy '$HERE/cfn/stack.yaml'"
check "everything is tagged demo=reinvent-2026-recap" bash -c "grep -q 'demo=reinvent-2026-recap' '$HERE/setup.sh' && grep -q 'Value: reinvent-2026-recap' '$HERE/cfn/stack.yaml'"
check "config.yaml is git-ignored (repo .gitignore)" grep -qx 'config.yaml' "$HERE/../.gitignore"
for s in setup.sh verify.sh teardown.sh scripts/inject_fault.sh scripts/show_queue_depth.sh scripts/restore.sh scripts/run_agent.sh; do
  check "$s -h prints help" bash -c "'$HERE/$s' -h | grep -q ."
  check "$s rejects unknown options" bash -c "! '$HERE/$s' --nope 2>/dev/null"
done
check "teardown.sh refuses --check with --all" bash -c "! '$HERE/teardown.sh' --check --all 2>/dev/null"
check "no aws and grep in one pipeline in scripts" bash -c "! grep -nE 'aws [^|]*\\| *grep' '$HERE'/*.sh '$HERE'/scripts/*.sh"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
