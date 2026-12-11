#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Breaks the consumer and sends orders, so they pile up in the dead-letter queue and the alarm fires.
#
#   scripts/inject_fault.sh [--messages N] [--no-wait] [--profile NAME] [--region NAME] [--config FILE]
#
# The fault: the consumer Lambda's PAYMENT_MODE setting changes from 'live' to 'offline' (a bad config
# change, recorded in CloudTrail), so every order raises an error. Each order is received twice, then
# SQS moves it to the dead-letter queue. Waits until the DLQ holds all N orders (about 1-2 minutes) and,
# unless --no-wait, until the alarm is in ALARM (CloudWatch can take a few more minutes).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; N=12; WAIT=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --messages) N="${2:?}"; shift ;;
    --no-wait) WAIT=0 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
[[ "$N" =~ ^[0-9]+$ && "$N" -ge 1 && "$N" -le 100 ]] || die "--messages must be 1-100"
use_real_aws; load_stack

info "Before"
"$HERE/scripts/show_queue_depth.sh" ${PROFILE_FLAG:+--profile "$PROFILE_FLAG"} ${REGION_FLAG:+--region "$REGION_FLAG"} ${CONFIG_FILE:+--config "$CONFIG_FILE"}

info "Changing $FUNCTION_NAME: PAYMENT_MODE live -> offline"
aws lambda update-function-configuration --function-name "$FUNCTION_NAME" \
  --environment 'Variables={PAYMENT_MODE=offline}' --query 'LastUpdateStatus' --output text >/dev/null
aws lambda wait function-updated --function-name "$FUNCTION_NAME"
ok "consumer now fails every order"

info "Sending $N orders"
i=1
while [[ "$i" -le "$N" ]]; do
  aws sqs send-message --queue-url "$QUEUE_URL" --message-body "{\"orderId\":\"A-$(printf '%04d' "$i")\",\"amount\":$((i * 7 + 20))}" --query MessageId --output text >/dev/null
  i=$((i + 1))
done
ok "$N orders sent to $(basename "$QUEUE_URL")"

info "Waiting for the dead-letter queue to fill"
for _ in $(seq 1 30); do
  t="$(queue_total "$DLQ_URL")"
  echo "  $(date +%H:%M:%S) DLQ holds $t of $N"
  [[ "$t" -ge "$N" ]] && break
  sleep 10
done
[[ "$t" -ge 1 ]] || die "Nothing reached the DLQ after 5 minutes. Check the function's logs."
if [[ "$WAIT" == "1" ]]; then
  info "Waiting for alarm $ALARM_NAME (CloudWatch SQS metrics can lag several minutes)"
  for _ in $(seq 1 40); do
    s="$(aws cloudwatch describe-alarms --alarm-names "$ALARM_NAME" --query 'MetricAlarms[0].StateValue' --output text)"
    echo "  $(date +%H:%M:%S) alarm: $s"
    [[ "$s" == "ALARM" ]] && break
    sleep 15
  done
fi
info "After"
"$HERE/scripts/show_queue_depth.sh" ${PROFILE_FLAG:+--profile "$PROFILE_FLAG"} ${REGION_FLAG:+--region "$REGION_FLAG"} ${CONFIG_FILE:+--config "$CONFIG_FILE"}
