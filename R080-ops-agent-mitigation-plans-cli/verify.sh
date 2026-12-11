#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R080 verify: exits non-zero when a check fails.
#
#   ./verify.sh              after the fix: consumer has PAYMENT_MODE=live, both queues are empty, the last
#                            DLQ move task COMPLETED, and the Agent Space still has directed actions on and a
#                            valid elevated role
#   ./verify.sh --faulted    after scripts/inject_fault.sh: the DLQ holds messages and the consumer is broken
#   ./verify.sh --cloudtrail also show who ran StartMessageMoveTask in the last 3 hours (the elevated role
#                            session names the approval; Event history can lag a few minutes)
#   options: [--profile NAME] [--region NAME] [--config FILE]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; FAULTED=0; TRAIL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --faulted) FAULTED=1 ;;
    --cloudtrail) TRAIL=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
use_real_aws; load_stack
FAILS=0
check() { if [[ "$2" == "$3" ]]; then ok "$1 ($2)"; else printf '\033[1;31mFAIL\033[0m %s (got %s, want %s)\n' "$1" "$2" "$3"; FAILS=$((FAILS + 1)); fi; }

"$HERE/scripts/show_queue_depth.sh" ${PROFILE_FLAG:+--profile "$PROFILE_FLAG"} ${REGION_FLAG:+--region "$REGION_FLAG"} ${CONFIG_FILE:+--config "$CONFIG_FILE"}
mode="$(aws lambda get-function-configuration --function-name "$FUNCTION_NAME" --query 'Environment.Variables.PAYMENT_MODE' --output text)"
dlq="$(queue_total "$DLQ_URL")"

if [[ "$FAULTED" == "1" ]]; then
  check "consumer PAYMENT_MODE is broken" "$mode" offline
  if [[ "$dlq" -gt 0 ]]; then ok "DLQ holds $dlq message(s)"; else check "DLQ holds messages" "$dlq" ">0"; fi
else
  check "consumer PAYMENT_MODE" "$mode" live
  check "DLQ messages" "$dlq" 0
  check "work queue messages" "$(queue_total "$QUEUE_URL")" 0
  mt="$(aws sqs list-message-move-tasks --source-arn "$DLQ_ARN" --max-results 1 --query 'Results[0].[Status,ApproximateNumberOfMessagesMoved]' --output text 2>/dev/null || true)"
  check "last DLQ move task" "$(printf '%s' "$mt" | awk '{print $1}')" COMPLETED
  [[ -n "$mt" ]] && echo "     messages moved: $(printf '%s' "$mt" | awk '{print $2}')"
fi
check "Agent Space directed actions (elevatedActionsEnabled)" \
  "$(aws devops-agent get-agent-space --agent-space-id "$AGENT_SPACE_ID" --query 'agentSpace.preferences.elevatedActionsEnabled' --output text)" True
check "elevated role registration" \
  "$(aws devops-agent get-association --agent-space-id "$AGENT_SPACE_ID" --association-id "$ASSOCIATION_ID" --query 'association.configuration.aws.agentElevatedRoleArnStatus' --output text)" valid

if [[ "$TRAIL" == "1" ]]; then
  info "CloudTrail: StartMessageMoveTask in the last 3 hours"
  START="$(python3 -c 'import datetime;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(hours=3)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
  aws cloudtrail lookup-events --start-time "$START" --lookup-attributes AttributeKey=EventName,AttributeValue=StartMessageMoveTask \
    --query 'Events[].CloudTrailEvent' --output json > "$OUT/trail.json"
  python3 - "$OUT/trail.json" <<'PY'
import json, sys
for raw in json.load(open(sys.argv[1])):
    e = json.loads(raw)
    u = e.get("userIdentity", {})
    print("  %s  %s  by %s  sourceIdentity=%s" % (e["eventTime"], e["eventName"], u.get("arn", "?").split(":")[-1],
          u.get("sessionContext", {}).get("sourceIdentity", "-")))
PY
fi

if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
