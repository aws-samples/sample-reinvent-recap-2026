#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Print the orders queue and DLQ depth, and record the reading in .state/depth.log.
#   scripts/show_queue_depth.sh [LABEL]    LABEL defaults to 'reading' (inject_fault.sh uses 'after-fault')
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
parse_common_flags "$@"
LABEL="${REST[0]:-reading}"
load_config
use_real_aws

orders_url="$(queue_url "$QUEUE_NAME")" || die "Queue $QUEUE_NAME not found. Run ./setup.sh first."
dlq_url="$(queue_url "$DLQ_NAME")" || die "Queue $DLQ_NAME not found. Run ./setup.sh first."
orders="$(queue_depth "$orders_url")"
dlq="$(queue_depth "$dlq_url")"
mkdir -p "$STATE_DIR"
printf '%s %s %s %s\n' "$(date +%s)" "$LABEL" "$orders" "$dlq" >> "$DEPTH_LOG"
printf '%-12s orders queue %-4s DLQ %-4s alarm %s\n' "[$LABEL]" "$orders" "$dlq" "$(alarm_state)"
