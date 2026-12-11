#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R074 AWS Billing and Cost Management: AI cost governance.
#
#   ./run.sh --emulator     rehearse with no account: the same AI cost budget request, SNS topic and
#                           SQS inbox on AWS Emulator, plus a SIMULATED alert sent through them
#   ./run.sh --real-aws     the live demo: AI cost budget set just above today's AI spend, a burst of
#                           Bedrock requests, and the budget's spend and alerts as they arrive
#
# Options: --profile NAME, --region NAME, --config FILE, --yes, --keep (Emulator: leave it running),
#          --watch-minutes N (real AWS, default 15)
# Real AWS leaves the budget, topic and queue in place so you can show them in the console;
# remove them with ./teardown.sh.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# PASS goes to deploy.sh, load.sh and teardown.sh. WPASS (the same, without --yes) goes to watch.sh,
# so all four talk to the same profile, Region and config.
MODE=""; KEEP=0; YES=0; WATCH=15; PASS=(); WPASS=(); CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --keep) KEEP=1 ;;
    --yes) YES=1; PASS+=(--yes) ;;
    --watch-minutes) WATCH="${2:?}"; shift ;;
    --profile|--region) PASS+=("$1" "${2:?}"); WPASS+=("$1" "$2"); shift ;;
    --config) CONFIG_FILE="${2:?}"; PASS+=(--config "$2"); WPASS+=(--config "$2"); shift ;;
    -h|--help) sed -n '4,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"

if [[ "$MODE" == "emulator" ]]; then
  STARTED=0
  emulator_healthy "$EMULATOR_PORT" || STARTED=1
  cleanup() {
    [[ "$KEEP" == "1" ]] && return 0
    "$HERE/teardown.sh" --emulator --yes ${PASS[@]+"${PASS[@]}"} >/dev/null 2>&1 || true
    [[ "$STARTED" == "1" ]] && "$HERE/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true
  }
  trap cleanup EXIT
  "$HERE/deploy.sh" --emulator --yes ${PASS[@]+"${PASS[@]}"}
  load_state
  use_emulator
  info "Sending a SIMULATED 100% alert through the topic (the Emulator has no real spend to measure)"
  BODY="SIMULATED for rehearsal. You requested that we alert you when the AI Cost associated with your $BUDGET_NAME budget is greater than \$$AMOUNT for the current day. The AI Cost associated with this budget is \$$AMOUNT."
  aws sns publish --topic-arn "$TOPIC_ARN" --subject "AWS Budgets: SIMULATED alert" --message "$BODY" >/dev/null
  "$HERE/watch.sh" 1
  ok "Rehearsal done: the budget request, topic, queue, subscription and alert path all work. Run ./run.sh --real-aws for the live version."
  exit 0
fi

# ---- real AWS
"$HERE/deploy.sh" --above-current ${PASS[@]+"${PASS[@]}"}
"$HERE/load.sh" 20 ${PASS[@]+"${PASS[@]}"}
log ""
log "Now open the AI cost dashboard: Billing and Cost Management console > AI cost dashboard."
log "The burst shows up by model and IAM principal within minutes."
"$HERE/watch.sh" "$WATCH" ${WPASS[@]+"${WPASS[@]}"}
log ""
warn "The budget, topic and queue are still there so you can show them. Remove them with ./teardown.sh."
