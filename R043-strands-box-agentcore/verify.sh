#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Check a run independently of the agent's own words, from the box's decision records.
#
#   ./verify.sh --local        the latest ./run.sh --local: round 1 denied example.com, round 2 permitted it
#   ./verify.sh --real-aws     the deployment from ./run.sh --real-aws: stack, gateway targets, and the
#                              Runtime's Box decisions in CloudWatch (last 30 minutes). Read-only, no model calls.
set -euo pipefail
MODE="${1:---local}"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
FAILS=0
pass() { ok "$1"; }
fail() { printf '\033[1;31mFAIL\033[0m %s\n' "$1"; FAILS=$((FAILS + 1)); }
has() { printf '%s\n' "$1" | grep -Eq "$2"; }

case "$MODE" in
  --local)
    r1="$(ls -d "$WORK"/local-run/*-1-github-only 2>/dev/null | tail -n 1)"
    r2="$(ls -d "$WORK"/local-run/*-2-plus-example 2>/dev/null | tail -n 1)"
    [[ -n "$r1" && -n "$r2" ]] || die "No local run found. Run ./run.sh --local first."
    d1="$(python3 "$HERE/local/decisions.py" "$r1/state/records.jsonl" --net --cause 2>/dev/null || true)"
    d2="$(python3 "$HERE/local/decisions.py" "$r2/state/records.jsonl" --net --cause 2>/dev/null || true)"
    has "$d1" '^permit +net:connect +api\.github\.com:443 +github_connect' && pass "Round 1: api.github.com permitted by github_connect" || fail "Round 1: no permit for api.github.com"
    has "$d1" '^deny +net:connect +example\.com:443 +<default-deny> +no_match' && pass "Round 1: example.com denied by <default-deny> (no_match)" || fail "Round 1: no default-deny for example.com"
    has "$d2" '^permit +net:connect +example\.com:443 +example_connect' && pass "Round 2: example.com permitted by example_connect" || fail "Round 2: example.com not permitted"
    has "$d2" '^deny ' && fail "Round 2: unexpected deny" || pass "Round 2: no denies"
    ;;
  --real-aws)
    aws_env
    st="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo NONE)"
    case "$st" in CREATE_COMPLETE|UPDATE_COMPLETE) pass "Stack $STACK is $st" ;; *) fail "Stack $STACK is $st (deploy with ./run.sh --real-aws)"; exit 1 ;; esac
    gw="$(aws cloudformation describe-stacks --stack-name "$STACK" --query "Stacks[0].Outputs[?ExportName=='$STACK-Gateway-agent-box-egress-Id'].OutputValue" --output text)"
    targets="$(aws bedrock-agentcore-control list-gateway-targets --gateway-identifier "$gw" --query 'items[].name' --output text 2>/dev/null || true)"
    case " $targets " in *egress-github*) pass "Box gateway $gw targets: $targets" ;; *) fail "Box gateway $gw has no egress-github target (${targets:-none})" ;; esac
    out="$WORK/verify-logs.txt"
    (cd "$PROJ_DIR" && with_timeout 120 agentcore logs runtime --since 30m --query '"strands.box.policy.verdict"' >"$out" 2>&1) || true
    lines="$(python3 "$HERE/local/decisions.py" - --net --cause <"$out" 2>/dev/null || true)"
    rm -f "$out"
    has "$lines" '^deny +net:connect +example\.com:443 +<default-deny> +no_match' && pass "Runtime logs: example.com:443 denied by <default-deny>" || fail "No deny for example.com in the last 30m (invoke first)"
    has "$lines" '^permit +net:connect +api\.github\.com:443' && pass "Runtime logs: api.github.com:443 permitted" || fail "No permit for api.github.com in the last 30m"
    ;;
  -h|--help) sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) die "Unknown option '$MODE'. Try --help." ;;
esac
[[ "$FAILS" == "0" ]] && ok "All checks passed." || exit 1
