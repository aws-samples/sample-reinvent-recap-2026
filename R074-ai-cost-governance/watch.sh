#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Watch the AI cost budget: its spend so far, and any alert that reaches the SQS inbox.
#
#   ./watch.sh [MINUTES] [--profile NAME] [--region NAME] [--config FILE]
#       default 10 minutes; stops early when the 100% alert arrives
#
# AI cost budgets count spend within minutes of usage (AWS says about 5 minutes), and send each alert
# to the SNS topic as it fires. This script reads the budget with DescribeBudget and the alert from the
# queue that deploy.sh subscribed to the topic.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MINUTES=10; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE="${CONFIG_FILE:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    *) if [[ "$1" =~ ^[0-9]+$ ]]; then MINUTES="$1"; else echo "Unknown option '$1'." >&2; exit 2; fi ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws python3
load_state
if [[ "$MODE" == "emulator" ]]; then use_emulator; else use_real_aws; fi

info "Watching $BUDGET_NAME for up to $MINUTES minutes (spend refreshes every few minutes)"
END=$(( $(date +%s) + MINUTES * 60 )); LAST=""
while [[ $(date +%s) -lt $END ]]; do
  LIMIT="$(aws budgets describe-budget --account-id "$ACC" --budget-name "$BUDGET_NAME" --query 'Budget.BudgetLimit.Amount' --output text 2>/dev/null || echo "$AMOUNT")"
  SPEND="$(aws budgets describe-budget --account-id "$ACC" --budget-name "$BUDGET_NAME" \
    --query 'Budget.CalculatedSpend.ActualSpend.Amount' --output text 2>/dev/null || echo "?")"
  [[ "$SPEND" == "None" ]] && SPEND="0"
  LINE="spend today: USD $SPEND of ${LIMIT:-$AMOUNT}"
  if [[ "$LINE" != "$LAST" ]]; then printf '  %s  %s\n' "$(date +%H:%M:%S)" "$LINE"; LAST="$LINE"; fi
  MSGS="$(aws sqs receive-message --queue-url "$QUEUE_URL" --wait-time-seconds 20 --max-number-of-messages 10 --output json 2>/dev/null || echo '{}')"
  FOUND="$(printf '%s' "$MSGS" | python3 "$HERE/parse_alerts.py" "$LIMIT")"
  if [[ -n "$FOUND" ]]; then
    printf '%s\n' "$FOUND" | grep '^ALERT ' | sed "s/^ALERT /  $(date +%H:%M:%S)  \x1b[1;33mBUDGET ALERT\x1b[0m /"
    # Delete what we read so it is not shown twice.
    printf '%s' "$MSGS" | python3 -c 'import json,sys; [print(m["ReceiptHandle"]) for m in json.loads(sys.stdin.read() or "{}").get("Messages",[])]' \
      | while read -r h; do aws sqs delete-message --queue-url "$QUEUE_URL" --receipt-handle "$h"; done
    if printf '%s\n' "$FOUND" | grep -qx DONE; then ok "The 100% alert arrived."; exit 0; fi
  fi
done
log "Stopped watching. Spend and alerts can take a few more minutes; run ./watch.sh again."
