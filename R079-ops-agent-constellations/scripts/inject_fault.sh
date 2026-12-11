#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Breaks the payments consumer, so checkout starts failing and the checkout alarm fires.
#
#   scripts/inject_fault.sh [--messages N] [--no-wait] [--profile NAME] [--region NAME] [--config FILE]
#
# 1) PAYMENT_MODE on the payments consumer goes live -> offline (a bad config change, recorded in CloudTrail).
# 2) N orders go through the checkout API into the payments queue; the consumer rejects each one twice, then
#    SQS moves it to the dead-letter queue.
# 3) Checkout refuses new orders while the DLQ holds payments, so more checkout calls fail until the alarm
#    r079-checkout-errors is in ALARM (CloudWatch can take a few minutes). Costs nothing (no agent time).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; N=6; WAIT=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --messages) N="${2:?}"; shift ;;
    --no-wait) WAIT=0 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
[[ "$N" =~ ^[0-9]+$ && "$N" -ge 1 && "$N" -le 50 ]] || die "--messages must be 1-50"
use_real_aws; mkdir -p "$OUT"; load_stack

# checkout ORDER_ID -> prints OK or the function error
checkout() {
  local err
  err="$(aws lambda invoke --function-name "$CHECKOUT_FN" --cli-binary-format raw-in-base64-out \
    --payload "{\"orderId\":\"$1\"}" --query FunctionError --output text "$OUT/invoke.json" 2>&1)" || { echo "invoke failed: $err"; return 1; }
  if [[ "$err" == "None" ]]; then echo OK; else echo "$err"; fi
}

info "Before: alarm $(alarm_state), payments DLQ holds $(queue_total "$DLQ_URL")"
info "Changing $CONSUMER_FN: PAYMENT_MODE live -> offline"
aws lambda update-function-configuration --function-name "$CONSUMER_FN" \
  --environment 'Variables={PAYMENT_MODE=offline}' --query 'LastUpdateStatus' --output text >/dev/null
aws lambda wait function-updated --function-name "$CONSUMER_FN"
ok "payments consumer now rejects every payment"

info "Placing $N orders through the checkout API"
i=1
while [[ "$i" -le "$N" ]]; do echo "  order B-$(printf '%04d' "$i"): $(checkout "B-$(printf '%04d' "$i")")"; i=$((i + 1)); done

info "Waiting for the payments dead-letter queue to fill"
t=0
for _ in $(seq 1 30); do
  t="$(queue_total "$DLQ_URL")"
  echo "  $(date +%H:%M:%S) DLQ holds $t of $N"
  [[ "$t" -ge "$N" ]] && break
  sleep 10
done
[[ "$t" -ge 1 ]] || die "Nothing reached the DLQ after 5 minutes. Check the consumer's logs."

if [[ "$WAIT" == "1" ]]; then
  info "Checkout now refuses orders; calling it every 20 s until alarm $ALARM_NAME is in ALARM"
  k=1
  for _ in $(seq 1 30); do
    echo "  $(date +%H:%M:%S) checkout: $(checkout "C-$(printf '%04d' "$k")" | cut -c1-90)   alarm: $(alarm_state)"
    [[ "$(alarm_state)" == "ALARM" ]] && break
    k=$((k + 1)); sleep 20
  done
fi
info "After: alarm $(alarm_state), payments DLQ holds $(queue_total "$DLQ_URL")"
