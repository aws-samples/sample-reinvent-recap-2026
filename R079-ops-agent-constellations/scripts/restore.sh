#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Puts the demo back to a healthy state with YOUR credentials (no agent involved). Use it to reset between
# runs, or right after a demo.
#
#   scripts/restore.sh [--no-wait] [--profile NAME] [--region NAME] [--config FILE]
#
# 1) PAYMENT_MODE offline -> live  2) redrive the payments DLQ back to the queue  3) wait until both queues are
# empty  4) call checkout until it succeeds, then wait for the alarm r079-checkout-errors to be OK.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; WAIT=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-wait) WAIT=0 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
use_real_aws; mkdir -p "$OUT"; load_stack

info "Payments consumer config: PAYMENT_MODE -> live"
aws lambda update-function-configuration --function-name "$CONSUMER_FN" \
  --environment 'Variables={PAYMENT_MODE=live}' --query 'LastUpdateStatus' --output text >/dev/null
aws lambda wait function-updated --function-name "$CONSUMER_FN"
ok "payments consumer healthy"

n="$(queue_total "$DLQ_URL")"
if [[ "$n" -gt 0 ]]; then
  info "Redriving $n message(s) from the DLQ"
  aws sqs start-message-move-task --source-arn "$DLQ_ARN" --destination-arn "$QUEUE_ARN" --query TaskHandle --output text >/dev/null
fi
for _ in $(seq 1 30); do
  a="$(queue_total "$QUEUE_URL")"; b="$(queue_total "$DLQ_URL")"
  echo "  $(date +%H:%M:%S) payments=$a payments-dlq=$b"
  [[ "$a" == "0" && "$b" == "0" ]] && break
  sleep 10
done
[[ "$(queue_total "$DLQ_URL")" == "0" ]] || die "The DLQ did not drain in 5 minutes."
ok "both queues are empty"

[[ "$WAIT" == "1" ]] || exit 0
info "Calling checkout until the alarm is OK (CloudWatch can take a few minutes)"
k=1
for _ in $(seq 1 30); do
  e="$(aws lambda invoke --function-name "$CHECKOUT_FN" --cli-binary-format raw-in-base64-out --payload "{\"orderId\":\"R-$(printf '%04d' "$k")\"}" \
    --query FunctionError --output text "$OUT/invoke.json")"
  s="$(alarm_state)"
  echo "  $(date +%H:%M:%S) checkout error: $e   alarm: $s"
  [[ "$s" == "OK" && "$e" == "None" ]] && { ok "alarm is OK"; exit 0; }
  k=$((k + 1)); sleep 20
done
die "The alarm is not OK after 10 minutes (state: $(alarm_state))."
