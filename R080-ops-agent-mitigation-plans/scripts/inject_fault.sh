#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The fault: a "deploy" points the brewer at recipe v3-untested, which it does not know.
# Every order fails once and lands in the DLQ (maxReceiveCount 1). Waits for the DLQ and the alarm.
#   scripts/inject_fault.sh [--yes]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
parse_common_flags "$@"
reject_extra_args
load_config
use_real_aws

info "Deploying the bad config: RECIPE_VERSION=v3-untested on $FUNCTION_NAME"
set_recipe v3-untested

ORDERS_URL="$(queue_url "$QUEUE_NAME")"
DLQ_URL="$(queue_url "$DLQ_NAME")"
POTIONS=(swallow thunderbolt cat tawny-owl white-honey golden-oriole blizzard full-moon)
info "Sending $ORDERS potion orders"
for i in $(seq 1 "$ORDERS"); do
  potion="${POTIONS[$(( (i - 1) % ${#POTIONS[@]} ))]}"
  aws sqs send-message --queue-url "$ORDERS_URL" \
    --message-body "{\"order\": $i, \"potion\": \"$potion\"}" --query MessageId --output text >/dev/null
  log "  order $i: $potion"
done

info "Waiting for the orders to fail into the DLQ (up to 3 minutes)"
for _ in $(seq 1 36); do
  d="$(queue_depth "$DLQ_URL")"
  log "  DLQ depth $d (still cooking...)"
  [[ "$d" -ge "$ORDERS" ]] && break
  sleep 5
done
"$HERE/scripts/show_queue_depth.sh" after-fault

info "Waiting for alarm $ALARM_NAME to fire (SQS metrics arrive every minute; up to 6 minutes)"
for _ in $(seq 1 36); do
  s="$(alarm_state)"
  [[ "$s" == "ALARM" ]] && { ok "Alarm $ALARM_NAME is in ALARM. Open the Ops Agent web app and investigate."; exit 0; }
  log "  alarm state $s (still cooking...)"
  sleep 10
done
warn "Alarm not in ALARM yet. The DLQ has messages; you can still start the investigation."
