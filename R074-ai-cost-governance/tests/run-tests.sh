#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS account.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/lib/*.sh "$HERE"/emulator/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
check "alert parser recognises the real alert wording" python3 "$HERE/tests/test_parse_alerts.py"
budget_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    budget_json | python3 -c '
import json, sys
b = json.load(sys.stdin)
assert b["BudgetType"] == "COST" and b["Metrics"] == ["PublicOnDemandCost"] and b["TimeUnit"] == "DAILY"
clauses = b["FilterExpression"]["And"]
rt = [c for c in clauses if c["Dimensions"]["Key"] == "RECORD_TYPE"]
assert len(rt) == 1 and rt[0]["Dimensions"]["Values"] == ["Usage"] and rt[0]["Dimensions"]["MatchOptions"] == ["CONTAINS"]
assert any(c["Dimensions"]["Key"] == "USAGE_TYPE_GROUP" for c in clauses)'
    notifications_json arn:aws:sns:us-east-1:123456789012:t | python3 -c 'import json,sys; n=json.load(sys.stdin); assert [x["Notification"]["Threshold"] for x in n]==[50,100]' )
}
check "budget request has the shape AWS accepts for an AI cost budget" budget_check
check "bundled Emulator starter finds its helpers (dry run, no Docker)" \
  env EMULATOR_DRY_RUN=1 EMULATOR_MODE=docker bash "$HERE/emulator/start-emulator.sh" 9297
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"

# Teardown must delete a resource only when it carries the ownership tag. A throwaway copy of the demo
# runs against a fake `aws`, so nothing real is touched and your own out/ folder is not removed.
ownership_check() { # untagged|tagged
  local t fake_bin log want
  t="$(mktemp -d)"; fake_bin="$t/bin"; log="$t/calls.log"; mkdir "$fake_bin"
  cp -R "$HERE" "$t/demo"; cp "$HERE/tests/fake-aws.sh" "$fake_bin/aws"; chmod +x "$fake_bin/aws"
  : >"$log"
  if [[ "$1" == tagged ]]; then want=ai-cost-budget-alerts; else want=None; fi
  ( cd "$t/demo" && PATH="$fake_bin:$PATH" FAKE_LOG="$log" FAKE_TAG="$want" CONFIG_FILE=/dev/null \
      bash ./teardown.sh --yes >/dev/null 2>&1 )
  local deletes; deletes="$(grep -cE '^(budgets delete-budget|sqs delete-queue|sns delete-topic)' "$log" || true)"
  rm -rf "$t"
  if [[ "$1" == tagged ]]; then [[ "$deletes" == 3 ]]; else [[ "$deletes" == 0 ]]; fi
}
check "teardown deletes nothing that lacks the ownership tag" ownership_check untagged
check "teardown deletes the budget, queue and topic that carry it" ownership_check tagged

# run.sh --real-aws --yes must get through deploy, load and watch (all against the fake aws), and
# every call must use the --profile that was passed.
real_yes_check() {
  local t fake_bin log rc
  t="$(mktemp -d)"; fake_bin="$t/bin"; log="$t/calls.log"; mkdir "$fake_bin"
  cp -R "$HERE" "$t/demo"; rm -rf "$t/demo/out"; cp "$HERE/tests/fake-aws.sh" "$fake_bin/aws"; chmod +x "$fake_bin/aws"
  : >"$log"
  ( cd "$t/demo" && PATH="$fake_bin:$PATH" FAKE_LOG="$log" FAKE_TAG=ai-cost-budget-alerts CONFIG_FILE=/dev/null \
      bash ./run.sh --real-aws --yes --profile r074-test --watch-minutes 0 >/dev/null 2>&1 ) && rc=0 || rc=$?
  local converse other
  converse="$(grep -c '^bedrock-runtime converse' "$log" || true)"
  other="$(grep -vc 'profile=r074-test$' "$log" || true)"
  rm -rf "$t"
  [[ "$rc" == 0 && "$converse" == 20 && "$other" == 0 ]]
}
check "run.sh --real-aws --yes runs deploy, load and watch with the given profile" real_yes_check
check "a name_prefix with a quote is refused" bash -c "cfg=\$(mktemp); echo \"name_prefix: x'\" >\"\$cfg\"; ! ( HERE='$HERE'; CONFIG_FILE=\"\$cfg\"; source '$HERE/lib.sh' ) 2>/dev/null; rc=\$?; rm -f \"\$cfg\"; exit \$rc"
check "load.sh refuses a burst above 200 without --force" bash -c "bash '$HERE/load.sh' 201 --yes 2>&1 | grep -q 'above 200'"
check "load.sh refuses a count that is not a number" bash -c "! bash '$HERE/load.sh' 5abc --yes >/dev/null 2>&1"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
