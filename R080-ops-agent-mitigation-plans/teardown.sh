#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# One command to tear down what ./setup.sh created, and only that. Idempotent; safe to run when nothing exists.
#   ./teardown.sh [--profile NAME] [--region NAME] [--config FILE] [--yes]
#   ./teardown.sh --check            read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes        no prompts (for scripted cleanup)
#
# Ownership: the stack is deleted only when it carries the tag demo=<prefix> that setup.sh sets, and an
# agent space only when it carries demo=r080. A stack or agent space with the name from config.yaml but
# without the tag was not created by this demo: it is reported and left alone.
# An unknown option exits 2 before any AWS call. --check never deletes, whatever else is on the line.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; YES=0; CHECK=0; ALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1; YES=1 ;;
    --profile) PROFILE_FLAG="${2:?--profile needs a name}"; shift ;;
    --region) REGION_FLAG="${2:?--region needs a name}"; shift ;;
    --config) CONFIG_FILE="${2:?--config needs a file}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Nothing was deleted. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
td_init "$HERE"
require_cmd aws uv
load_config
use_real_aws

LEFT=0
left() { LEFT=1; td_left "$@"; }

# present DESC STEPS CMD... -> report one resource by whether CMD finds it (exit 0 = it exists).
# --check reports found or none. After a delete, only a leftover is reported: a resource that is gone
# was already reported as removed, or never existed.
present() {
  local desc="$1" steps="$2"; shift 2
  if "$@" >/dev/null 2>&1; then
    if [[ "$CHECK" == "1" ]]; then td_found "$desc"; else left "$desc" "$steps"; fi
  elif [[ "$CHECK" == "1" ]]; then td_none "$desc"; fi
}

alarm_exists() {
  [[ "$(aws cloudwatch describe-alarms --alarm-names "$ALARM_NAME" --query 'length(MetricAlarms)' --output text 2>/dev/null)" == "1" ]]
}
log_group_exists() {
  aws logs describe-log-groups --log-group-name-prefix "$LOG_GROUP" --query 'logGroups[].logGroupName' --output text 2>/dev/null \
    | tr '\t' '\n' | grep -x "$LOG_GROUP" >/dev/null
}
# stack_state -> none | owned | foreign
stack_state() {
  if ! stack_exists; then echo none
  elif [[ "$(stack_owner)" == "$PREFIX" ]]; then echo owned
  else echo foreign; fi
}
# space_lines -> one "owned ID" or "foreign ID" line per agent space named $SPACE (read-only)
space_lines() { py space inspect --name "$SPACE" --region "$REGION" || die "Could not list the agent spaces (see above)."; }
ids_of() { printf '%s\n' "$2" | awk -v k="$1" '$1==k {print $2}' | tr '\n' ' ' | sed 's/ $//'; }

STACK_FOREIGN="CloudFormation stack $STACK in $REGION has no demo=$PREFIX tag, so this demo did not create it and will not delete it"
STACK_FOREIGN_STEPS="set stack_name in config.yaml to this demo's own stack. If the stack is yours to delete: aws cloudformation delete-stack --region $REGION --stack-name $STACK"
space_foreign() { # IDS
  echo "agent space $SPACE ($1) in $REGION has no demo=r080 tag, so this demo did not create it and will not delete it"
}
space_foreign_steps() { # IDS
  echo "set agent_space_name in config.yaml to this demo's own space. If the space is yours to delete: aws devops-agent delete-agent-space --region $REGION --agent-space-id $1"
}
# The agentspace role may create this service-linked role. It can predate the demo and is free, so it is only reported.
slr_report() {
  if aws iam get-role --role-name AWSServiceRoleForResourceExplorer >/dev/null 2>&1; then
    td_kept "service-linked role AWSServiceRoleForResourceExplorer" "free, may predate the demo. To remove it: aws iam delete-service-linked-role --role-name AWSServiceRoleForResourceExplorer"
  else td_none "service-linked role AWSServiceRoleForResourceExplorer"; fi
}
report_remaining() {
  present "SQS queue $QUEUE_NAME in $REGION" "run $(td_cmd --all --yes) again, or delete it in the SQS console" aws sqs get-queue-url --queue-name "$QUEUE_NAME"
  present "SQS queue $DLQ_NAME in $REGION" "run $(td_cmd --all --yes) again, or delete it in the SQS console" aws sqs get-queue-url --queue-name "$DLQ_NAME"
  present "Lambda function $FUNCTION_NAME in $REGION" "run $(td_cmd --all --yes) again, or delete it in the Lambda console" aws lambda get-function --function-name "$FUNCTION_NAME"
  for r in $ROLE_NAMES; do
    present "IAM role $r" "the stack owns it; run $(td_cmd --all --yes) again, or delete it in the IAM console" aws iam get-role --role-name "$r"
  done
  present "CloudWatch alarm $ALARM_NAME in $REGION" "run $(td_cmd --all --yes) again, or delete it in the CloudWatch console" alarm_exists
  present "log group $LOG_GROUP in $REGION" "aws logs delete-log-group --region $REGION --log-group-name $LOG_GROUP" log_group_exists
}

# ---------------------------------------------------------------- --check: read-only
if [[ "$CHECK" == "1" ]]; then
  sp="$(space_lines)"
  if [[ -n "$(ids_of owned "$sp")" ]]; then td_found "agent space $SPACE ($(ids_of owned "$sp")) in $REGION, with its investigations"
  elif [[ -z "$(ids_of foreign "$sp")" ]]; then td_none "agent space $SPACE in $REGION"; fi
  [[ -z "$(ids_of foreign "$sp")" ]] || td_left "$(space_foreign "$(ids_of foreign "$sp")")" "$(space_foreign_steps "$(ids_of foreign "$sp")")"
  case "$(stack_state)" in
    owned) td_found "CloudFormation stack $STACK in $REGION: queues, Lambda, alarm, log group, 4 IAM roles" ;;
    foreign) td_left "$STACK_FOREIGN" "$STACK_FOREIGN_STEPS" ;;
    none) td_none "CloudFormation stack $STACK in $REGION" ;;
  esac
  report_remaining
  slr_report
  if [[ -d "$STATE_DIR" ]]; then td_found "local run state $STATE_DIR"; else td_none "local run state $STATE_DIR"; fi
  exit 0
fi

# ---------------------------------------------------------------- teardown
log "Deletes agent space $SPACE (and its investigations) and stack $STACK in $REGION, only if this demo created them."
confirm "Delete them?" || die "Cancelled."

info "1/3 Agent space (only one tagged demo=r080)"
sp="$(space_lines)"
if [[ -n "$(ids_of owned "$sp")" ]]; then
  # down also refuses a foreign space of the same name (exit 1), which is reported below.
  py space down --name "$SPACE" --region "$REGION" || true
  sp_after="$(space_lines)"
  if [[ -n "$(ids_of owned "$sp_after")" ]]; then left "agent space $SPACE ($(ids_of owned "$sp_after")) in $REGION" "$(td_cmd --all --yes)"
  else td_removed "agent space $SPACE ($(ids_of owned "$sp")) in $REGION"; fi
  sp="$sp_after"
elif [[ -z "$(ids_of foreign "$sp")" ]]; then
  log "agent space $SPACE: not found"; td_none "agent space $SPACE in $REGION"
fi
[[ -z "$(ids_of foreign "$sp")" ]] || left "$(space_foreign "$(ids_of foreign "$sp")")" "$(space_foreign_steps "$(ids_of foreign "$sp")")"

info "2/3 Workload stack (only one tagged demo=$PREFIX)"
state="$(stack_state)"
case "$state" in
  owned)
    if aws cloudformation delete-stack --stack-name "$STACK" && aws cloudformation wait stack-delete-complete --stack-name "$STACK"; then
      td_removed "CloudFormation stack $STACK in $REGION"; log "deleted stack $STACK"
    else
      left "CloudFormation stack $STACK in $REGION did not finish deleting" "$(td_cmd --all --yes)"
    fi ;;
  foreign) left "$STACK_FOREIGN" "$STACK_FOREIGN_STEPS" ;;
  none) log "stack $STACK: not found"; td_none "CloudFormation stack $STACK in $REGION" ;;
esac
# Lambda can recreate its log group after the stack removed it. Delete by full name, and not at all
# when the stack of that name is somebody else's.
if [[ "$state" != "foreign" ]] && log_group_exists; then
  aws logs delete-log-group --log-group-name "$LOG_GROUP" 2>/dev/null || true
  if log_group_exists; then : # reported by the proof step below
  else td_removed "log group $LOG_GROUP (Lambda recreated it after the stack)"; log "deleted log group $LOG_GROUP"; fi
fi

info "3/3 Proof that nothing is left"
report_remaining
slr_report
if [[ -d "$STATE_DIR" ]]; then rm -rf -- "$STATE_DIR"; td_removed "local run state $STATE_DIR"; else td_none "local run state $STATE_DIR"; fi

info "Other resources whose names start with '$PREFIX' (informational: teardown does not delete these)"
P="$PREFIX"
sweep() { printf '%-11s %s\n' "$1" "$2" >&2; }
sweep stacks "$(aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE ROLLBACK_COMPLETE DELETE_FAILED \
  --query "StackSummaries[?starts_with(StackName,'$P')].StackName" --output text)"
sweep 'iam roles' "$(aws iam list-roles --query "Roles[?starts_with(RoleName,'$P')].RoleName" --output text)"
sweep 'sqs queues' "$(aws sqs list-queues --queue-name-prefix "$P" --query 'QueueUrls || `[]`' --output text)"
sweep lambda "$(aws lambda list-functions --query "Functions[?starts_with(FunctionName,'$P')].FunctionName" --output text)"
sweep alarms "$(aws cloudwatch describe-alarms --alarm-name-prefix "$P" --query 'MetricAlarms[].AlarmName' --output text)"
sweep 'log groups' "$(aws logs describe-log-groups --log-group-name-prefix "/aws/lambda/$P" --query 'logGroups[].logGroupName' --output text)"

# --all reports through the td_* lines and exits 0; a person at the prompt gets an exit code.
if [[ "$LEFT" == "0" ]]; then ok "Teardown complete. Nothing this demo created is left in $REGION."
elif [[ "$ALL" == "1" ]]; then exit 0
else die "Something is left (see above)."; fi
