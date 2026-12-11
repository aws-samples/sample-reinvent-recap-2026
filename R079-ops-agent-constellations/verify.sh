#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R079 verify: exits non-zero when a check fails.
#
#   ./verify.sh              healthy state: consumer PAYMENT_MODE=live, payments queues empty, 4 valid connection
#                            sides (2 connections), checkout alarm OK
#   ./verify.sh --faulted    after scripts/inject_fault.sh: consumer broken, DLQ holds payments, alarm in ALARM
#   ./verify.sh --linked     after an investigation: the lead has an investigation and each member space has at
#                            least one linked investigation
#   options: [--profile NAME] [--region NAME] [--config FILE]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; FAULTED=0; LINKED=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --faulted) FAULTED=1 ;;
    --linked) LINKED=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
use_real_aws; mkdir -p "$OUT"; load_stack
FAILS=0
check() { if [[ "$2" == "$3" ]]; then ok "$1 ($2)"; else printf '\033[1;31mFAIL\033[0m %s (got %s, want %s)\n' "$1" "$2" "$3"; FAILS=$((FAILS + 1)); fi; }
mode="$(aws lambda get-function-configuration --function-name "$CONSUMER_FN" --query 'Environment.Variables.PAYMENT_MODE' --output text)"
dlq="$(queue_total "$DLQ_URL")"

check "constellation connection sides with status valid" "$("$HERE/scripts/show_connections.sh" --count ${PROFILE_FLAG:+--profile "$PROFILE_FLAG"} ${REGION_FLAG:+--region "$REGION_FLAG"} ${CONFIG_FILE:+--config "$CONFIG_FILE"})" 4
if [[ "$FAULTED" == "1" ]]; then
  check "payments consumer PAYMENT_MODE is broken" "$mode" offline
  if [[ "$dlq" -gt 0 ]]; then ok "payments DLQ holds $dlq message(s)"; else check "payments DLQ holds messages" "$dlq" ">0"; fi
  check "checkout alarm" "$(alarm_state)" ALARM
elif [[ "$LINKED" == "1" ]]; then
  for pair in "lead:$LEAD_ID" "checkout:$CHECKOUT_ID" "payments:$PAYMENTS_ID"; do
    label="${pair%%:*}"; id="${pair#*:}"
    n="$(aws devops-agent list-backlog-tasks --agent-space-id "$id" --query 'length(tasks)' --output text)"
    if [[ "$n" -ge 1 ]]; then ok "$label space has $n investigation(s)"; else check "$label space has an investigation" "$n" ">=1"; fi
  done
else
  check "payments consumer PAYMENT_MODE" "$mode" live
  check "payments DLQ messages" "$dlq" 0
  check "payments queue messages" "$(queue_total "$QUEUE_URL")" 0
  check "checkout alarm" "$(alarm_state)" OK
fi
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
