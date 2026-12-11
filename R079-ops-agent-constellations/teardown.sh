#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R079 teardown: removes everything the demo created. Safe to run twice.
#
#   ./teardown.sh [--yes] [--profile NAME] [--region NAME] [--config FILE]
#   ./teardown.sh --check            read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes        everything, no prompts (for scripted cleanup)
#
# Deletes the CloudFormation stack (3 Agent Spaces with their investigations, connections and chats, 6 IAM roles,
# queue, DLQ, both Lambdas, log groups, alarm), then deregisters the 4 constellation roles registered as services
# (r079-<side>), then removes the local run output. Leaves the service-linked role AWSServiceRoleForAIDevOps that the
# first Agent Space in an account creates (shared by every Agent Space, free).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; YES=0; CHECK=0; ALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1; YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
td_init "$HERE"
REPORTING=0; [[ "$CHECK" == "1" || "$ALL" == "1" ]] && REPORTING=1
use_real_aws
require_cmd aws python3

if ! ACCT="$(account_id 2>/dev/null)"; then
  [[ "$REPORTING" == "1" ]] || die "Not signed in to AWS."
  td_left "could not check the AWS resources of R079 in $AWS_REGION (not signed in to AWS)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
  exit 0
fi
# Scratch JSON lives outside out/, so --check never reports its own files as run output.
TD_TMP="$(mktemp -d)"
trap 'rm -rf "$TD_TMP"' EXIT

stack_status() { aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true; }
stack_present() { local s; s="$(stack_status)"; [[ -n "$s" && "$s" != "None" ]]; }
# Agent Spaces named like the demo's, in or out of the stack. Prints "id<TAB>name". Only IDs read from the
# demo stack's outputs are ever deleted; a space that merely has the same name is reported, not deleted.
spaces() {
  aws devops-agent list-agent-spaces --output json > "$TD_TMP/td-spaces.json" 2>/dev/null || echo '{"agentSpaces":[]}' > "$TD_TMP/td-spaces.json"
  python3 -c "
import json,sys
want=set(sys.argv[2:])
for s in json.load(open(sys.argv[1])).get('agentSpaces',[]):
    if s.get('name') in want: print(s['agentSpaceId']+'\t'+s['name'])" "$TD_TMP/td-spaces.json" "$LEAD_NAME" "$CHECKOUT_NAME" "$PAYMENTS_NAME"
}
# Registered constellation services (account level) with exactly the 4 names this demo registers. Prints "id<TAB>name".
services() {
  aws devops-agent list-services --filter-service-type agentspace --output json > "$TD_TMP/td-services.json" 2>/dev/null || echo '{"services":[]}' > "$TD_TMP/td-services.json"
  # shellcheck disable=SC2086 # SERVICE_NAMES is a space-separated list of names without spaces
  python3 -c "
import json,sys
want=set(sys.argv[2:])
for s in json.load(open(sys.argv[1])).get('services',[]):
    n=s.get('name','')
    if n in want: print(s['serviceId']+'\t'+n)" "$TD_TMP/td-services.json" $SERVICE_NAMES
}
role_exists() { aws iam get-role --role-name "$1" >/dev/null 2>&1; }
ROLES="$PREFIX-DevOpsAgentRole-AgentSpace $PREFIX-DevOpsAgentRole-WebappAdmin $PREFIX-DevOpsAgentRole-Constellation-lead $PREFIX-DevOpsAgentRole-Constellation-checkout $PREFIX-DevOpsAgentRole-Constellation-payments $PREFIX-payments-consumer-role $PREFIX-checkout-api-role"
LOG_GROUPS="/aws/lambda/$PREFIX-payments-consumer /aws/lambda/$PREFIX-checkout-api"
log_group_exists() { aws logs describe-log-groups --log-group-name-prefix "$1" --query 'logGroups[].logGroupName' --output text 2>/dev/null | tr '\t' '\n' | grep -qx "$1"; }
slr_report() {
  if role_exists AWSServiceRoleForAIDevOps; then
    td_kept "service-linked role AWSServiceRoleForAIDevOps" "shared by every Ops Agent Agent Space in the account and free; AWS manages it"
  else td_none "service-linked role AWSServiceRoleForAIDevOps"; fi
}

# ---------------------------------------------------------------- --check
if [[ "$CHECK" == "1" ]]; then
  info "Checking R079 in account $ACCT, Region $AWS_REGION (read-only)"
  if stack_present; then
    if [[ "$(stack_demo_tag)" == "$DEMO_TAG" ]]; then td_found "CloudFormation stack $STACK in $AWS_REGION ($(stack_status)): 3 Agent Spaces, roles, queues, Lambdas, alarm"
    else td_found "CloudFormation stack $STACK in $AWS_REGION without the tag demo=$DEMO_TAG (teardown leaves it alone)"; fi
  else td_none "CloudFormation stack $STACK in $AWS_REGION"; fi
  sp="$(spaces)"
  if [[ -n "$sp" ]]; then
    while IFS=$'\t' read -r id nm; do
      td_found "Ops Agent Agent Space $nm ($id) in $AWS_REGION, with its constellation connections, investigations and chats"
      aws devops-agent list-associations --agent-space-id "$id" --output json > "$TD_TMP/td-assoc.json" 2>/dev/null || echo '{"associations":[]}' > "$TD_TMP/td-assoc.json"
      c="$(python3 "$HERE/tools/connections.py" show "x=$TD_TMP/td-assoc.json" | wc -l | tr -d ' ')"
      if [[ "$c" -gt 0 ]]; then td_found "constellation connection side(s) of $nm: $c"; else td_none "constellation connections of $nm"; fi
    done <<< "$sp"
  else
    td_none "Ops Agent Agent Spaces $LEAD_NAME, $CHECKOUT_NAME, $PAYMENTS_NAME in $AWS_REGION"
    td_none "constellation connections of the r079 Agent Spaces"
  fi
  sv="$(services)"
  if [[ -n "$sv" ]]; then while IFS=$'\t' read -r id nm; do td_found "registered constellation role (service) $nm ($id)"; done <<< "$sv"
  else td_none "registered constellation roles (services $SERVICE_NAMES)"; fi
  for r in $ROLES; do if role_exists "$r"; then td_found "IAM role $r"; else td_none "IAM role $r"; fi; done
  for g in $LOG_GROUPS; do if log_group_exists "$g"; then td_found "log group $g"; else td_none "log group $g"; fi; done
  slr_report
  if [[ -e "$HERE/out" && -n "$(ls -A "$HERE/out" 2>/dev/null)" ]]; then td_found "run output $HERE/out"; else td_none "run output $HERE/out"; fi
  exit 0
fi

# ---------------------------------------------------------------- teardown (default and --all)
info "Teardown of R079 in account $ACCT, Region $AWS_REGION"
if [[ "$YES" != "1" ]]; then
  read -r -p "Delete stack $STACK (3 Agent Spaces with their connections and investigations, queues, Lambdas, roles) in account $ACCT, $AWS_REGION? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || { echo "Cancelled."; exit 1; }
fi

# OWNED_IDS: the Agent Space IDs from the demo stack's outputs, read before the stack is deleted.
OWNED_IDS=""; STACK_DELETED=0; FOREIGN_STACK=0
info "Stack $STACK"
if stack_present; then
  if [[ "$(stack_demo_tag)" == "$DEMO_TAG" ]]; then
    OWNED_IDS=" $(stack_output LeadSpaceId) $(stack_output CheckoutSpaceId) $(stack_output PaymentsSpaceId) "
    aws cloudformation delete-stack --stack-name "$STACK" || true
    aws cloudformation wait stack-delete-complete --stack-name "$STACK" && ok "stack deleted" || warn "the stack did not finish deleting"
    if stack_present; then td_left "CloudFormation stack $STACK in $AWS_REGION ($(stack_status))" "$(td_cmd --all --yes)"
    else td_removed "CloudFormation stack $STACK in $AWS_REGION"; STACK_DELETED=1; fi
  else
    FOREIGN_STACK=1
    td_kept "CloudFormation stack $STACK in $AWS_REGION" "it has no tag demo=$DEMO_TAG, so this demo did not create it; set stack_name in config.yaml to the demo's stack"
  fi
else
  echo "  (already gone)"; td_none "CloudFormation stack $STACK in $AWS_REGION"
fi

# Agent Spaces of the demo stack that a failed stack delete left behind (deleting a space ends its connections).
sp="$(spaces)"
if [[ -n "$sp" ]]; then
  tried=0
  while IFS=$'\t' read -r id nm; do
    [[ "$OWNED_IDS" == *" $id "* ]] || continue
    tried=1
    aws devops-agent delete-agent-space --agent-space-id "$id" >/dev/null 2>&1 || warn "could not delete Agent Space $id"
  done <<< "$sp"
  sp="$(spaces)"; left=0
  while IFS=$'\t' read -r id nm; do
    [[ -n "$id" ]] || continue
    if [[ "$OWNED_IDS" == *" $id "* ]]; then
      left=1; td_left "Ops Agent Agent Space $nm ($id) in $AWS_REGION" "aws devops-agent delete-agent-space --region $AWS_REGION --agent-space-id $id"
    else
      td_kept "Ops Agent Agent Space $nm ($id) in $AWS_REGION" "same name as the demo's, but not an output of the demo stack; if it is yours to remove: aws devops-agent delete-agent-space --region $AWS_REGION --agent-space-id $id"
    fi
  done <<< "$sp"
  if [[ "$tried" == "1" && "$left" == "0" ]]; then td_removed "Ops Agent Agent Spaces of stack $STACK left outside the stack"; fi
else td_none "Ops Agent Agent Spaces $LEAD_NAME, $CHECKOUT_NAME, $PAYMENTS_NAME in $AWS_REGION"; fi

# Registered constellation roles: only possible once no Agent Space uses them.
sv="$(services)"
if [[ -n "$sv" ]]; then
  while IFS=$'\t' read -r id nm; do aws devops-agent deregister-service --service-id "$id" >/dev/null 2>&1 || warn "could not deregister service $nm ($id)"; done <<< "$sv"
  sv="$(services)"
  if [[ -n "$sv" ]]; then
    while IFS=$'\t' read -r id nm; do td_left "registered constellation role (service) $nm ($id)" "aws devops-agent deregister-service --region $AWS_REGION --service-id $id"; done <<< "$sv"
  else td_removed "registered constellation roles (services $SERVICE_NAMES)"; fi
else td_none "registered constellation roles (services $SERVICE_NAMES)"; fi

for r in $ROLES; do
  if ! role_exists "$r"; then td_none "IAM role $r"
  elif [[ "$FOREIGN_STACK" == "1" ]]; then td_kept "IAM role $r" "stack $STACK is not this demo's, so its roles are left alone"
  else td_left "IAM role $r" "the stack owns it; run $(td_cmd --all --yes) again, or delete it in the IAM console"; fi
done
for g in $LOG_GROUPS; do
  if ! log_group_exists "$g"; then td_none "log group $g"
  elif [[ "$STACK_DELETED" == "1" ]]; then
    aws logs delete-log-group --log-group-name "$g" 2>/dev/null || true
    if log_group_exists "$g"; then td_left "log group $g" "aws logs delete-log-group --region $AWS_REGION --log-group-name $g"
    else td_removed "log group $g (recreated by Lambda after the stack)"; fi
  else
    td_kept "log group $g" "this run did not delete the demo stack, so it is not proven to be the demo's; if it is: aws logs delete-log-group --region $AWS_REGION --log-group-name $g"
  fi
done
slr_report

had_out=0; [[ -e "$HERE/out" && -n "$(ls -A "$HERE/out" 2>/dev/null)" ]] && had_out=1
[[ -d "$HERE/out" ]] && find "$HERE/out" -depth -mindepth 1 -delete 2>/dev/null || true
if [[ "$had_out" == "1" ]]; then td_removed "run output $HERE/out"; else td_none "run output $HERE/out"; fi
ok "teardown finished"
