#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Puts the demo back to a healthy state with YOUR credentials (no agent involved): the manual version of
# the fix. Use it to reset between runs, or as the fallback when you skip the agent.
#
#   scripts/restore.sh [--profile NAME] [--region NAME] [--config FILE]
#
# 1) PAYMENT_MODE offline -> live on the consumer  2) redrive the DLQ back to the work queue
# 3) wait until both queues are empty.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
use_real_aws; load_stack

info "Consumer config: PAYMENT_MODE -> live"
aws lambda update-function-configuration --function-name "$FUNCTION_NAME" \
  --environment 'Variables={PAYMENT_MODE=live}' --query 'LastUpdateStatus' --output text >/dev/null
aws lambda wait function-updated --function-name "$FUNCTION_NAME"
ok "consumer healthy"

n="$(queue_total "$DLQ_URL")"
if [[ "$n" -gt 0 ]]; then
  info "Redriving $n message(s) from the DLQ"
  aws sqs start-message-move-task --source-arn "$DLQ_ARN" --destination-arn "$QUEUE_ARN" --query TaskHandle --output text >/dev/null
fi
for _ in $(seq 1 30); do
  a="$(queue_total "$QUEUE_URL")"; b="$(queue_total "$DLQ_URL")"
  echo "  $(date +%H:%M:%S) orders=$a orders-dlq=$b"
  [[ "$a" == "0" && "$b" == "0" ]] && { ok "both queues are empty"; exit 0; }
  sleep 10
done
die "Queues did not drain in 5 minutes."
