#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Drives the AWS Ops Agent for the demo. Each step is its own command, so nothing is approved by accident.
#
#   scripts/run_agent.sh investigate      start an investigation from the alarm, wait for the root cause
#                                          and the mitigation plan, print the plan's stages
#   scripts/run_agent.sh plan             print the plan again (from the saved journal)
#   scripts/run_agent.sh chat "MESSAGE"   send a chat message (new chat on first use); shows any approval request
#   scripts/run_agent.sh approve          approve the saved approval request, then let the agent continue
#   scripts/run_agent.sh reject           reject it
#   scripts/run_agent.sh webapp           print the Ops Agent web app URL and where to approve plan stages
#   scripts/run_agent.sh usage            agent time used this month and its list price
#   options: [--profile NAME] [--region NAME] [--config FILE]
#
# Plan stages are approved in the Ops Agent web app chat (the API refuses plan approvals from other
# clients). Single directed actions the agent proposes in chat (for example the DLQ redrive) are approved
# here with `approve`.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; CMD=""; MSG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    investigate|plan|approve|reject|webapp|usage) CMD="$1" ;;
    chat) CMD=chat; MSG="${2:?chat needs a message}"; shift ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$CMD" ]] || { sed -n '4,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
use_real_aws; load_stack
mkdir -p "$OUT"
with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }

usage_hours() { aws devops-agent get-account-usage --query '[monthlyAccountInvestigationHours.usage, monthlyAccountOnDemandHours.usage]' --output text; }
print_usage() {
  local h
  h="$(usage_hours)"
  printf '%s' "$h" | awk '{s=($1+$2)*3600; printf "agent time this month: investigations %.0f s, chats %.0f s, total %.0f s = USD %.2f at list price (USD 0.0083/s, before any free trial or Support credits)\n", $1*3600, $2*3600, s, s*0.0083}'
}
agent_seconds() { usage_hours | awk '{printf "%d", ($1+$2)*3600}'; }
# Reads CHAT_ID from out/chat.env without sourcing it (the value comes from an API response).
load_chat_id() {
  [[ -s "$OUT/chat.env" ]] || die "No chat yet. Run: scripts/run_agent.sh chat \"MESSAGE\""
  CHAT_ID="$(sed -n 's/^CHAT_ID=//p' "$OUT/chat.env" | head -n 1)"
  [[ "$CHAT_ID" =~ ^[A-Za-z0-9-]+$ ]] || die "out/chat.env holds an unexpected chat id. Delete out/chat.env and start a new chat."
}
chat_py() { [[ -x "$PY" ]] || die "Chat helper missing. Run ./setup.sh first."; "$PY" "$HERE/tools/chat.py" "$@" --space "$AGENT_SPACE_ID" --region "$AWS_REGION"; }

case "$CMD" in
  usage) print_usage ;;

  webapp)
    url="$(aws devops-agent get-operator-app --agent-space-id "$AGENT_SPACE_ID" --query operatorAppUrl --output text)"
    cat <<EOF
Ops Agent web app: $url
Open it from the console (signs you in as the operator):
  AWS console > AWS Ops Agent > Agent Spaces > $SPACE_NAME > Operator access  (Region $AWS_REGION)
Then: Investigations > the r080 investigation > Mitigation plan tab > Start mitigation in chat.
Approve each stage on its card (Allow). A manual step shows the command; run it, then choose Mark as done.
EOF
    ;;

  investigate)
    if [[ -f "$OUT/task.env" ]]; then warn "An earlier investigation is recorded in $OUT/task.env; starting a new one."; fi
    st="$(aws cloudwatch describe-alarms --alarm-names "$ALARM_NAME" --query 'MetricAlarms[0].StateValue' --output text)"
    [[ "$st" == "ALARM" ]] || warn "Alarm $ALARM_NAME is $st, not ALARM. Run scripts/inject_fault.sh first for the full story."
    base="$(agent_seconds)"
    info "Starting an investigation (backlog task, type INVESTIGATION)"
    aws devops-agent create-backlog-task --agent-space-id "$AGENT_SPACE_ID" --task-type INVESTIGATION --priority HIGH \
      --title "$ALARM_NAME: orders are landing in the dead-letter queue" \
      --description "CloudWatch alarm $ALARM_NAME is in $st in $AWS_REGION. Orders sent to the SQS queue $(basename "$QUEUE_URL") end up in its dead-letter queue $(basename "$DLQ_URL"). The consumer is the Lambda function $FUNCTION_NAME. Find the root cause and propose a mitigation plan." \
      --output json > "$OUT/task.json"
    TASK_ID="$("$PY" -c "import json,sys;print(json.load(open(sys.argv[1]))['task']['taskId'])" "$OUT/task.json")"
    EXEC_ID="$("$PY" -c "import json,sys;print(json.load(open(sys.argv[1]))['task']['executionId'])" "$OUT/task.json")"
    printf 'TASK_ID=%s\nEXEC_ID=%s\n' "$TASK_ID" "$EXEC_ID" > "$OUT/task.env"
    ok "investigation $TASK_ID (execution $EXEC_ID)"
    info "Waiting for the root cause and the mitigation plan (usually 5-8 minutes; cap ${AGENT_SECONDS_CAP} agent-seconds)"
    t0="$(date +%s)"
    while true; do
      sleep 20
      ts="$(aws devops-agent get-backlog-task --agent-space-id "$AGENT_SPACE_ID" --task-id "$TASK_ID" --query task.status --output text)"
      aws devops-agent list-journal-records --agent-space-id "$AGENT_SPACE_ID" --execution-id "$EXEC_ID" --output json > "$OUT/journal.json"
      n="$("$PY" -c "import json,sys;print(len(json.load(open(sys.argv[1]))['records']))" "$OUT/journal.json")"
      echo "  $(( $(date +%s) - t0 ))s  task=$ts  journal records=$n"
      if python3 "$HERE/tools/journal.py" has-plan "$OUT/journal.json"; then break; fi
      case "$ts" in COMPLETED|FAILED|TIMED_OUT|CANCELED) [[ "$ts" == "COMPLETED" ]] || die "Investigation ended: $ts"; ;; esac
      used=$(( $(agent_seconds) - base ))
      if [[ "$used" -gt "$AGENT_SECONDS_CAP" ]]; then
        aws devops-agent update-backlog-task --agent-space-id "$AGENT_SPACE_ID" --task-id "$TASK_ID" --task-status CANCELED >/dev/null || true
        die "Stopped the investigation: it used $used agent-seconds, over agent_seconds_cap=$AGENT_SECONDS_CAP."
      fi
      [[ $(( $(date +%s) - t0 )) -lt 1200 ]] || die "No plan after 20 minutes. Look in the web app (scripts/run_agent.sh webapp)."
    done
    echo
    python3 "$HERE/tools/journal.py" summary "$OUT/journal.json"
    echo
    python3 "$HERE/tools/journal.py" plan "$OUT/journal.json" "$OUT/plan.json"
    echo
    print_usage
    ;;

  plan)
    [[ -f "$OUT/journal.json" ]] || die "No saved investigation. Run: scripts/run_agent.sh investigate"
    python3 "$HERE/tools/journal.py" plan "$OUT/journal.json"
    ;;

  chat)
    if [[ ! -s "$OUT/chat.env" ]]; then
      cid="$(chat_py new)"; printf 'CHAT_ID=%s\n' "$cid" > "$OUT/chat.env"; info "new chat $cid"
    fi
    load_chat_id
    with_timeout 240 "$PY" "$HERE/tools/chat.py" send --space "$AGENT_SPACE_ID" --region "$AWS_REGION" --exec "$CHAT_ID" --message "$MSG"
    ;;

  approve|reject)
    [[ -f "$OUT/pending-approval.json" ]] || die "Nothing is waiting for approval (out/pending-approval.json is missing)."
    load_chat_id
    flag=""; [[ "$CMD" == "reject" ]] && flag="--reject"
    # The expected ARNs and role let chat.py refuse an approval that is not the demo's DLQ redrive.
    with_timeout 240 "$PY" "$HERE/tools/chat.py" approve --space "$AGENT_SPACE_ID" --region "$AWS_REGION" --exec "$CHAT_ID" \
      --dlq-arn "$DLQ_ARN" --queue-arn "$QUEUE_ARN" --role-name "$ELEVATED_ROLE" $flag
    ;;
esac
