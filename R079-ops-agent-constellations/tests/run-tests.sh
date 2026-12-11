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
check "python files compile" python3 -B -c "import glob,sys;[compile(open(f).read(),f,'exec') for f in glob.glob(sys.argv[1]+'/tools/*.py')+glob.glob(sys.argv[1]+'/tests/*.py')]" "$HERE"
check "unit tests (connection parsing, journal parsing)" python3 -B "$HERE/tests/test_offline.py"
T="$HERE/cfn/stack.yaml"
check "template has three Agent Spaces" bash -c "[ \"\$(grep -c 'Type: AWS::DevOpsAgent::AgentSpace' '$T')\" = 3 ]"
check "template has three monitor associations" bash -c "[ \"\$(grep -c 'Type: AWS::DevOpsAgent::Association' '$T')\" = 3 ]"
check "constellation roles use the managed constellation policy" bash -c "[ \"\$(grep -c 'service-role/AIDevOpsConstellationAccessPolicy' '$T')\" = 3 ]"
check "constellation roles trust one exact Agent Space ARN" bash -c "[ \"\$(grep -c \"'aws:SourceArn': !GetAtt\" '$T')\" = 3 ]"
# Wildcard resource in any YAML spelling: Resource: '*' / "*" / * / ['*'], or a "- '*'" list item.
has_wildcard() { grep -qE "Resource:[[:space:]]*(\\[[[:space:]]*)?['\"]?\\*['\"]?([[:space:]]*[],]|[[:space:]]*\$)|^[[:space:]]*-[[:space:]]*['\"]?\\*['\"]?[[:space:]]*\$" "$1"; }
check "no wildcard resource on workload roles" bash -c "$(declare -f has_wildcard); ! has_wildcard '$T'"
WT="$(mktemp -d)"; trap 'rm -rf "$WT"' EXIT
for w in "Resource: '*'" 'Resource: "*"' "Resource: ['*']" 'Resource: ["*", x]' "  - '*'"; do
  printf 'Statement:\n  %s\n' "$w" > "$WT/w.yaml"
  check "wildcard check catches: $w" has_wildcard "$WT/w.yaml"
done
printf "Resource: !GetAtt PaymentsQueue.Arn\n" > "$WT/w.yaml"
check "wildcard check passes an exact ARN" bash -c "$(declare -f has_wildcard); ! has_wildcard '$WT/w.yaml'"
if command -v cfn-lint >/dev/null 2>&1; then check "cfn-lint cfn/stack.yaml is clean" cfn-lint "$T"
else echo "skip  cfn-lint cfn/stack.yaml (cfn-lint not installed; run: uvx cfn-lint cfn/stack.yaml)"; fi
check "template restricts Prefix and the space names" bash -c "[ \"\$(grep -c 'AllowedPattern:' '$T')\" = 4 ]"
check "both Lambdas restrict the order ID they log" bash -c "[ \"\$(grep -c 'def safe_id' '$T')\" = 2 ]"
check "no directed actions or elevated role (investigation only)" bash -c "! grep -qE 'ElevatedActionsEnabled|AgentElevatedRoleArn|AIDevOpsAgentActionsPolicy' '$T'"
check "everything is tagged demo=reinvent-2026-recap" bash -c "grep -q 'demo=reinvent-2026-recap' '$HERE/setup.sh' && grep -q 'Value: reinvent-2026-recap' '$T' && grep -q 'demo=reinvent-2026-recap' '$HERE/scripts/connect_constellation.sh'"
check "every resource name uses the r079 prefix" bash -c "! grep -E 'r080' '$T' '$HERE'/*.sh '$HERE'/scripts/*.sh"
check "config.yaml is git-ignored (repo .gitignore)" grep -qx 'config.yaml' "$HERE/../.gitignore"
check "config.yaml and out/ are git-ignored (demo .gitignore, for copies outside this repo)" bash -c "grep -qx 'config.yaml' '$HERE/.gitignore' && grep -qx 'out/' '$HERE/.gitignore'"
# lib.sh refuses names outside the r079 namespace and a non-numeric cap (it makes no AWS call while sourced).
for bad in "name_prefix: prod" "name_prefix: r" "stack_name: other-stack" "lead_space_name: prod-space" "agent_seconds_cap: 9e9" "agent_seconds_cap: 100; rm"; do
  printf '%s\n' "$bad" > "$WT/config.yaml"
  check "lib.sh rejects config '$bad'" bash -c "! (HERE='$HERE'; CONFIG_FILE='$WT/config.yaml'; source '$HERE/lib.sh') 2>/dev/null"
done
check "lib.sh accepts config.example.yaml" bash -c "HERE='$HERE'; CONFIG_FILE='$HERE/config.example.yaml'; source '$HERE/lib.sh'"
check "run_agent.sh never sources lead-task.env" bash -c "! grep -qE '(source|\\.) \"?\\\$OUT/lead-task.env' '$HERE/scripts/run_agent.sh'"
check "run_agent.sh cancels open investigations on any exit" grep -q 'trap on_exit EXIT' "$HERE/scripts/run_agent.sh"
# shellcheck disable=SC2016 # a literal code pattern, not an expansion
check "teardown deletes only Agent Spaces from the stack outputs" grep -q 'OWNED_IDS" == \*" \$id "\*' "$HERE/teardown.sh"
check "teardown matches services by exact name" bash -c "grep -q 'if n in want' '$HERE/teardown.sh' && ! grep -q 'startswith' '$HERE/teardown.sh'"
check "investigate refuses without --yes-spend" bash -c "grep -q 'yes-spend' '$HERE/scripts/run_agent.sh' && grep -q 'Run again with --yes-spend' '$HERE/scripts/run_agent.sh'"
check "only run_agent.sh starts agent work" bash -c "! grep -lE 'create-backlog-task|create-chat|send-message' '$HERE'/*.sh '$HERE'/scripts/*.sh | grep -v run_agent.sh"
for s in setup.sh verify.sh teardown.sh scripts/inject_fault.sh scripts/restore.sh scripts/run_agent.sh scripts/connect_constellation.sh scripts/show_connections.sh; do
  check "$s -h prints help" bash -c "'$HERE/$s' -h | grep -q ."
  check "$s rejects unknown options" bash -c "! '$HERE/$s' --nope 2>/dev/null"
done
check "teardown.sh refuses --check with --all" bash -c "! '$HERE/teardown.sh' --check --all 2>/dev/null"
check "no aws and grep in one pipeline in scripts" bash -c "! grep -nE 'aws [^|]*\\| *grep' '$HERE'/*.sh '$HERE'/scripts/*.sh"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
