#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Drives the AWS Ops Agent for the demo. THIS IS THE ONLY SCRIPT THAT SPENDS AGENT TIME.
#
#   scripts/run_agent.sh investigate --yes-spend   open one investigation in the LEAD space from the checkout alarm,
#                                                   then watch all three spaces until the lead finishes
#   scripts/run_agent.sh tasks                      list the investigations in the three spaces (linked ones show up
#                                                   in the member spaces); free
#   scripts/run_agent.sh summary                    the lead's findings from its journal; free
#   scripts/run_agent.sh stop                       cancel every open investigation in the three spaces
#   scripts/run_agent.sh usage                      agent time used this month and its list price; free
#   options: [--profile NAME] [--region NAME] [--config FILE]
#
# investigate refuses to run without --yes-spend. It stops (cancels every open task in the three spaces) once the
# agent time used since it started passes agent_seconds_cap in config.yaml (default 900 s, USD 7.47 at list price).
# Estimate for one incident across 3 spaces: see README.md, Cost.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; CMD=""; SPEND=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    --yes-spend) SPEND=1 ;;
    -h|--help) sed -n '4,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    investigate|tasks|summary|stop|usage) CMD="$1" ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$CMD" ]] || { sed -n '4,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
use_real_aws; mkdir -p "$OUT"; load_stack

usage_hours() { aws devops-agent get-account-usage --query '[monthlyAccountInvestigationHours.usage, monthlyAccountOnDemandHours.usage]' --output text; }
# Fails (status 1, no output) when the usage cannot be read, so a failed read never looks like zero usage.
agent_seconds() {
  local h
  h="$(usage_hours 2>/dev/null)" || return 1
  [[ "$h" =~ ^[0-9.]+[[:space:]]+[0-9.]+$ ]] || return 1
  awk '{printf "%d", ($1+$2)*3600}' <<< "$h"
}
# task_field KEY -> value from out/lead-task.env (read as data; the file is never sourced)
task_field() { sed -n "s/^$1=//p" "$OUT/lead-task.env" | head -n 1; }
print_usage() {
  usage_hours | awk '{s=($1+$2)*3600; printf "agent time this month: investigations %.0f s, chats %.0f s, total %.0f s = USD %.2f at list price (USD 0.0083/s, before any free trial or Support credits)\n", $1*3600, $2*3600, s, s*0.0083}'
}
# list_tasks LABEL SPACE_ID -> one line per task: label, id, status, title
list_tasks() {
  aws devops-agent list-backlog-tasks --agent-space-id "$2" --query 'tasks[].[taskId,status,title]' --output text > "$OUT/tasks-$1.txt" 2>/dev/null || true
  awk -v l="$1" -F'\t' 'NF>=3 {printf "  %-9s %s  %-22s %s\n", l, $1, $2, substr($3,1,80)}' "$OUT/tasks-$1.txt"
}
all_tasks() { list_tasks lead "$LEAD_ID"; list_tasks checkout "$CHECKOUT_ID"; list_tasks payments "$PAYMENTS_ID"; }
cancel_open() { # cancels every task that is not finished, in all three spaces
  local pair label id t st
  for pair in "lead:$LEAD_ID" "checkout:$CHECKOUT_ID" "payments:$PAYMENTS_ID"; do
    label="${pair%%:*}"; id="${pair#*:}"
    list_tasks "$label" "$id" >/dev/null
    while IFS=$'\t' read -r t st _; do
      case "$st" in COMPLETED|FAILED|TIMED_OUT|CANCELED|SKIPPED|"") ;; *)
        aws devops-agent update-backlog-task --agent-space-id "$id" --task-id "$t" --task-status CANCELED >/dev/null 2>&1 && echo "  canceled $label $t" || true ;; esac
    done < "$OUT/tasks-$label.txt"
  done
}

case "$CMD" in
  usage) print_usage ;;
  tasks) all_tasks ;;
  stop) cancel_open; print_usage ;;

  summary)
    [[ -f "$OUT/lead-task.env" ]] || die "No investigation recorded. Run: scripts/run_agent.sh investigate --yes-spend"
    EXEC_ID="$(task_field EXEC_ID)"
    aws devops-agent list-journal-records --agent-space-id "$LEAD_ID" --execution-id "$EXEC_ID" --output json > "$OUT/journal-lead.json"
    python3 "$HERE/tools/journal.py" summary "$OUT/journal-lead.json"
    ;;

  investigate)
    [[ "$SPEND" == "1" ]] || die "This starts agent work in up to three spaces (about USD 12 at list price for one incident, see README.md Cost). Run again with --yes-spend to approve."
    st="$(alarm_state)"
    [[ "$st" == "ALARM" ]] || warn "Alarm $ALARM_NAME is $st, not ALARM. Run scripts/inject_fault.sh first for the full story."
    base="$(agent_seconds)" || die "Could not read the agent usage (get-account-usage), so the cap cannot work. Nothing was started."
    # From here on, any exit (Ctrl-C, an error under set -e, expired credentials) cancels the open investigations.
    TASK_OPEN=0
    stop_and_die() { TASK_OPEN=0; cancel_open || true; die "$1"; }
    on_exit() { local rc=$?; if [[ "$TASK_OPEN" == "1" ]]; then TASK_OPEN=0; warn "Exiting early: cancelling the open investigations"; cancel_open || true; fi; exit "$rc"; }
    trap on_exit EXIT
    trap 'exit 130' INT TERM
    TASK_OPEN=1
    info "Opening an investigation in the lead space $LEAD_NAME (cap ${AGENT_SECONDS_CAP} agent-seconds across all spaces)"
    aws devops-agent create-backlog-task --agent-space-id "$LEAD_ID" --task-type INVESTIGATION --priority HIGH \
      --title "$ALARM_NAME: checkout is returning errors" \
      --description "CloudWatch alarm $ALARM_NAME is in $st in $AWS_REGION. The checkout API (Lambda $CHECKOUT_FN) is failing. You are the incident commander. The checkout team space ($CHECKOUT_NAME) owns the checkout API. The payments team space ($PAYMENTS_NAME) owns the payments queue $(basename "$QUEUE_URL") and its consumer $CONSUMER_FN. Engage the owning team's space for what it owns, and report the root cause and which team owns the fix." \
      --output json > "$OUT/lead-task.json"
    python3 - "$OUT/lead-task.json" "$OUT/lead-task.env" <<'PY'
import json, sys
t = json.load(open(sys.argv[1]))["task"]
open(sys.argv[2], "w").write("TASK_ID=%s\nEXEC_ID=%s\n" % (t["taskId"], t.get("executionId", "")))
PY
    TASK_ID="$(task_field TASK_ID)"; EXEC_ID="$(task_field EXEC_ID)"
    ok "investigation $TASK_ID (execution $EXEC_ID)"
    t0="$(date +%s)"
    while true; do
      sleep 30
      ts="$(aws devops-agent get-backlog-task --agent-space-id "$LEAD_ID" --task-id "$TASK_ID" --query task.status --output text)"
      now="$(agent_seconds)" || stop_and_die "Stopped: could not read the agent usage, so the cap cannot be checked."
      used=$(( now - base ))
      echo "  $(( $(date +%s) - t0 ))s  lead task=$ts  agent seconds used=$used (USD $(awk -v u="$used" 'BEGIN{printf "%.2f", u*0.0083}'))"
      case "$ts" in COMPLETED|FAILED|TIMED_OUT|CANCELED) TASK_OPEN=0; break ;; esac
      if [[ "$used" -gt "$AGENT_SECONDS_CAP" ]]; then
        stop_and_die "Stopped: $used agent-seconds used, over agent_seconds_cap=$AGENT_SECONDS_CAP."
      fi
      [[ $(( $(date +%s) - t0 )) -lt 1800 ]] || stop_and_die "Stopped after 30 minutes."
    done
    echo; info "Investigations per space (linked investigations appear in the member spaces)"; all_tasks
    echo; aws devops-agent list-journal-records --agent-space-id "$LEAD_ID" --execution-id "$EXEC_ID" --output json > "$OUT/journal-lead.json"
    python3 "$HERE/tools/journal.py" summary "$OUT/journal-lead.json"
    echo; print_usage
    ;;
esac
