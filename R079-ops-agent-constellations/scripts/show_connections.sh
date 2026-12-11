#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Prints the three Agent Space IDs and every constellation connection side with its role and status.
#
#   scripts/show_connections.sh [--count] [--profile NAME] [--region NAME] [--config FILE]
#   --count   print only how many connection sides have status valid (4 are expected: 2 connections x 2 sides)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; COUNT=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --count) COUNT=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
use_real_aws; mkdir -p "$OUT"; load_stack
aws devops-agent list-associations --agent-space-id "$LEAD_ID" --output json > "$OUT/assoc-lead.json"
aws devops-agent list-associations --agent-space-id "$CHECKOUT_ID" --output json > "$OUT/assoc-checkout.json"
aws devops-agent list-associations --agent-space-id "$PAYMENTS_ID" --output json > "$OUT/assoc-payments.json"
ARGS=(lead="$OUT/assoc-lead.json" checkout="$OUT/assoc-checkout.json" payments="$OUT/assoc-payments.json")
if [[ "$COUNT" == "1" ]]; then python3 "$HERE/tools/connections.py" count "${ARGS[@]}"; exit 0; fi
echo "Agent Spaces (region $AWS_REGION)"
printf '  lead      %s  %s\n  checkout  %s  %s\n  payments  %s  %s\n' "$LEAD_ID" "$LEAD_NAME" "$CHECKOUT_ID" "$CHECKOUT_NAME" "$PAYMENTS_ID" "$PAYMENTS_NAME"
echo "Constellation connections (each side listed from its own space)"
python3 "$HERE/tools/connections.py" show "${ARGS[@]}"
