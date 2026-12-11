#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything the demo created, then prove it is gone.
#
#   ./teardown.sh              asks before deleting
#   ./teardown.sh --yes        no question (for scripts)
#   ./teardown.sh --check      read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes  everything, no prompts (for scripted cleanup)
#
# Deletes: the PRIVATE GitHub repo this demo created (recorded in the state file; any other repo is kept), the potion shop stack, the agent space stack (agent space, its
# associations, both IAM roles), the Lambda log group, and the work dir. A stack is deleted only when it
# carries the tag demo=r076-ops-agent-code-risk. The GitHub registration and the GitHub App installation
# are account-level console settings and are left alone (see README).
set -euo pipefail
YES=0; CHECK=0; ALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1; YES=1 ;;
    -h|--help) sed -n '4,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
td_init "$HERE"
REPORTING=0; [[ "$CHECK" == "1" || "$ALL" == "1" ]] && REPORTING=1
require_cmd aws gh
aws_env

not_signed_in() { # not_signed_in WHAT
  [[ "$REPORTING" == "1" ]] || die "Not signed in to $1."
  td_left "could not check the R076 resources in $REGION (not signed in to $1)" "Sign in to $1, then: $(td_cmd --all --yes)"
  exit 0
}
ACCT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" || not_signed_in AWS
gh auth status >/dev/null 2>&1 || not_signed_in GitHub
gh_env; load_state

LEFT_ANY=0
r_gone()  { printf 'GONE  %s\n' "$1"; if [[ "${2:-}" == "removed" ]]; then td_removed "$1"; else td_none "$1"; fi; }
r_left()  { printf 'LEFT  %s\n' "$1"; td_left "$1" "$2"; LEFT_ANY=1; }
r_kept()  { printf 'KEPT  %s (%s)\n' "$1" "$2"; td_kept "$1" "$2"; }
r_found() { td_found "$1"; }

repo_exists() { gh repo view "$FULL_REPO" >/dev/null 2>&1; }
role_exists() { aws iam get-role --role-name "$1" >/dev/null 2>&1; }
fn_exists() { aws lambda get-function --function-name "$1" >/dev/null 2>&1; }
table_exists() { aws dynamodb describe-table --table-name "$1" >/dev/null 2>&1; }
alarm_exists() {
  [[ "$(aws cloudwatch describe-alarms --alarm-names "$1" --query 'length(MetricAlarms)' --output text 2>/dev/null)" != "0" ]]
}
log_group_exists() {
  aws logs describe-log-groups --log-group-name-prefix "$1" --query 'logGroups[].logGroupName' --output text 2>/dev/null \
    | tr '\t' '\n' | grep -qx -- "$1"
}
# The AWS CLI has no devops-agent command yet, so boto3 counts the agent spaces with the demo's name.
space_count() {
  PYTHONPATH="$HERE/src" uv run --quiet --project "$HERE" python -c '
import sys, boto3
c = boto3.Session(region_name=sys.argv[1]).client("devops-agent")
print(sum(1 for s in c.list_agent_spaces()["agentSpaces"] if s.get("name") == sys.argv[2]))' "$REGION" "$SPACE_NAME" 2>/dev/null \
    || echo "?"
}

LOG_GROUP="/aws/lambda/$PREFIX-get-potion"   # deleted by full name, never by prefix
APP_STATE="$(stack_state "$APP_STACK")"
SPACE_STATE="$(stack_state "$SPACE_NAME")"
FOREIGN_WHY="no demo=$DEMO_TAG tag, so this demo did not create it"

# ---------------------------------------------------------------- --check
if [[ "$CHECK" == "1" ]]; then
  if ! repo_exists; then td_none "GitHub repo $FULL_REPO"
  elif [[ "$REPO_CREATED_BY_DEMO" == "$FULL_REPO" ]]; then r_found "PRIVATE GitHub repo $FULL_REPO"
  else r_kept "GitHub repo $FULL_REPO" "this demo has no record of creating it"; fi
  for s in "$APP_STACK" "$SPACE_NAME"; do
    case "$(stack_state "$s")" in
      ours) r_found "CloudFormation stack $s in $REGION" ;;
      foreign) r_kept "CloudFormation stack $s in $REGION" "$FOREIGN_WHY" ;;
      *) td_none "CloudFormation stack $s in $REGION" ;;
    esac
  done
  if log_group_exists "$LOG_GROUP"; then r_found "log group $LOG_GROUP"; else td_none "log group $LOG_GROUP"; fi
  n="$(space_count)"
  case "$n" in
    0) td_none "Ops Agent agent space $SPACE_NAME in $REGION" ;;
    "?") r_left "could not list Ops Agent agent spaces in $REGION" "$(td_cmd --check)" ;;
    *) r_found "Ops Agent agent space $SPACE_NAME in $REGION ($n)" ;;
  esac
  if [[ -d "$WORK" ]]; then r_found "work dir $WORK"; else td_none "work dir $WORK"; fi
  exit 0
fi

# ---------------------------------------------------------------- teardown (default, --yes, --all)
if [[ "$YES" != "1" ]]; then
  read -r -p "Delete $FULL_REPO, stacks $APP_STACK and $SPACE_NAME in account $ACCT, $REGION? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing deleted."
fi

REPO_FAILED=0
if ! repo_exists; then
  r_gone "GitHub repo $FULL_REPO"
elif [[ "$REPO_CREATED_BY_DEMO" != "$FULL_REPO" ]]; then
  r_kept "GitHub repo $FULL_REPO" "this demo has no record of creating it; if it is the sample repo, run: gh repo delete $FULL_REPO"
elif gh repo delete "$FULL_REPO" --yes; then
  r_gone "GitHub repo $FULL_REPO" removed
else
  REPO_FAILED=1
  r_left "GitHub repo $FULL_REPO" "gh auth refresh -s delete_repo && gh repo delete $FULL_REPO --yes"
fi

destroy_stack() { # destroy_stack NAME STATE [HINT]
  case "$2" in
    none) r_gone "CloudFormation stack $1 in $REGION"; return 0 ;;
    foreign) r_kept "CloudFormation stack $1 in $REGION" "$FOREIGN_WHY"; return 0 ;;
  esac
  info "Destroying $1"
  aws cloudformation delete-stack --stack-name "$1" || true
  aws cloudformation wait stack-delete-complete --stack-name "$1" || warn "$1 did not finish deleting."
  if [[ "$(stack_state "$1")" == "none" ]]; then r_gone "CloudFormation stack $1 in $REGION" removed
  else r_left "CloudFormation stack $1 in $REGION" "${3:-}aws cloudformation delete-stack --region $REGION --stack-name $1"; fi
}
destroy_stack "$APP_STACK" "$APP_STATE"
destroy_stack "$SPACE_NAME" "$SPACE_STATE" \
  "If the delete fails on the GitHub association added in the console, remove it there (agent space, Capabilities, Pipeline), then: "

# Lambda recreates its log group after the stack is gone. A foreign stack's function keeps its own.
if [[ "$APP_STATE" == "foreign" ]]; then
  if log_group_exists "$LOG_GROUP"; then r_kept "log group $LOG_GROUP" "belongs to stack $APP_STACK, $FOREIGN_WHY"; fi
elif log_group_exists "$LOG_GROUP"; then
  aws logs delete-log-group --log-group-name "$LOG_GROUP" || true
  if log_group_exists "$LOG_GROUP"; then r_left "log group $LOG_GROUP" "aws logs delete-log-group --region $REGION --log-group-name $LOG_GROUP"
  else r_gone "log group $LOG_GROUP" removed; fi
else
  r_gone "log group $LOG_GROUP"
fi

info "Leftover check"
check_left() { # check_left OWNER_STATE DESC PROBE ARGS...
  local owner="$1" desc="$2"; shift 2
  if ! "$@"; then r_gone "$desc"
  elif [[ "$owner" == "foreign" ]]; then r_kept "$desc" "part of a stack with $FOREIGN_WHY"
  else r_left "$desc" "$(td_cmd --all --yes)"; fi
}
check_left "$SPACE_STATE" "IAM role $SPACE_NAME-agent-role" role_exists "$SPACE_NAME-agent-role"
check_left "$SPACE_STATE" "IAM role $SPACE_NAME-operator-role" role_exists "$SPACE_NAME-operator-role"
check_left "$APP_STATE" "Lambda $PREFIX-get-potion" fn_exists "$PREFIX-get-potion"
check_left "$APP_STATE" "DynamoDB table $PREFIX-potions" table_exists "$PREFIX-potions"
check_left "$APP_STATE" "alarm $PREFIX-get-potion-errors" alarm_exists "$PREFIX-get-potion-errors"
n="$(space_count)"
case "$n" in
  0) r_gone "Ops Agent agent space $SPACE_NAME in $REGION" ;;
  "?") r_left "could not list Ops Agent agent spaces in $REGION" "$(td_cmd --check)" ;;
  *) if [[ "$SPACE_STATE" == "foreign" ]]; then r_kept "Ops Agent agent space $SPACE_NAME in $REGION ($n)" "part of a stack with $FOREIGN_WHY"
     else r_left "Ops Agent agent space $SPACE_NAME in $REGION ($n)" "remove it in the Ops Agent console, then: $(td_cmd --all --yes)"; fi ;;
esac

# Keep the state file while the repo is still there: it is the record that this demo created it.
if [[ "$REPO_FAILED" == "1" ]]; then
  rm -rf "$CLONE"
  r_kept "state file $STATE_FILE" "it records that this demo created $FULL_REPO, so the next teardown can delete it"
else
  rm -rf "$WORK"
  r_gone "work dir $WORK" removed
fi
rm -rf "$CDK_OUT" "$CDK_CLI_DIR"

if [[ "$LEFT_ANY" == "0" ]]; then ok "Teardown complete, nothing left."
elif [[ "$REPORTING" == "1" ]]; then warn "Something is left; see LEFT lines above."
else die "Something is left; see LEFT lines above."; fi
