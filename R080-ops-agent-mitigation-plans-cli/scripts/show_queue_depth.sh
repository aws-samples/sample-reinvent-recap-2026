#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Prints the depth of the work queue and the dead-letter queue, and the alarm state.
#
#   scripts/show_queue_depth.sh [--watch] [--profile NAME] [--region NAME] [--config FILE]
#   scripts/show_queue_depth.sh --total       prints only the DLQ message count (visible + in flight), for scripts
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; WATCH=0; TOTAL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --watch) WATCH=1 ;;
    --total) TOTAL=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
use_real_aws; load_stack
show() {
  local alarm
  alarm="$(aws cloudwatch describe-alarms --alarm-names "$ALARM_NAME" --query 'MetricAlarms[0].StateValue' --output text 2>/dev/null || echo unknown)"
  printf '%s  orders: %-28s  orders-dlq: %-28s  alarm: %s\n' "$(date +%H:%M:%S)" "$(queue_depth "$QUEUE_URL")" "$(queue_depth "$DLQ_URL")" "$alarm"
}
if [[ "$TOTAL" == "1" ]]; then queue_total "$DLQ_URL"; exit 0; fi
if [[ "$WATCH" == "1" ]]; then while true; do show; sleep 10; done; else show; fi
