#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R080 teardown: removes everything the demo created. Safe to run twice.
#
#   ./teardown.sh [--yes] [--profile NAME] [--region NAME] [--config FILE]
#   ./teardown.sh --check            read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes        everything, no prompts (for scripted cleanup)
#
# Deletes the CloudFormation stack (Agent Space with its investigations and chats, the AWS association,
# 3 IAM roles, queue, DLQ, consumer Lambda, its log group, alarm), then the local run output and the chat
# helper's Python environment. Leaves the service-linked role AWSServiceRoleForAIDevOps that the first Agent
# Space in an account creates (shared by every Agent Space, free).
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
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
td_init "$HERE"
REPORTING=0; [[ "$CHECK" == "1" || "$ALL" == "1" ]] && REPORTING=1
use_real_aws
require_cmd aws

if ! aws sts get-caller-identity --query Account --output text >/dev/null 2>&1; then
  [[ "$REPORTING" == "1" ]] || die "Not signed in to AWS."
  td_left "could not check the AWS resources of R080 in $AWS_REGION (not signed in to AWS)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
  exit 0
fi

stack_status() { aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true; }
# Agent Spaces named like the demo's, in or out of the stack (a failed stack delete can leave one).
spaces() { aws devops-agent list-agent-spaces --query "agentSpaces[?name=='$SPACE_NAME'].agentSpaceId" --output text 2>/dev/null | tr '\t' '\n' | grep . || true; }
# Only resources tagged demo=$DEMO_TAG are deleted. Anything else with the same name is reported and kept.
my_spaces() { local id; for id in $(spaces); do [[ "$(space_owner "$id")" == "$DEMO_TAG" ]] && echo "$id"; done; return 0; }
foreign_spaces() { local id; for id in $(spaces); do [[ "$(space_owner "$id")" == "$DEMO_TAG" ]] || echo "$id"; done; return 0; }
stack_present() { local s; s="$(stack_status)"; [[ -n "$s" && "$s" != "None" ]]; }
STACK_FOREIGN=0
if stack_present && [[ "$(stack_owner)" != "$DEMO_TAG" ]]; then STACK_FOREIGN=1; fi
role_exists() { aws iam get-role --role-name "$1" >/dev/null 2>&1; }
ROLES="$ELEVATED_ROLE $PREFIX-DevOpsAgentRole-AgentSpace $PREFIX-DevOpsAgentRole-WebappAdmin $PREFIX-orders-consumer-role"
LOG_GROUP="/aws/lambda/$PREFIX-orders-consumer"
log_group_exists() { aws logs describe-log-groups --log-group-name-prefix "$LOG_GROUP" --query 'logGroups[].logGroupName' --output text 2>/dev/null | tr '\t' '\n' | grep -qx "$LOG_GROUP"; }
slr_report() {
  if role_exists AWSServiceRoleForAIDevOps; then
    td_kept "service-linked role AWSServiceRoleForAIDevOps" "shared by every Ops Agent Agent Space in the account and free; AWS manages it"
  else td_none "service-linked role AWSServiceRoleForAIDevOps"; fi
}

# ---------------------------------------------------------------- --check
if [[ "$CHECK" == "1" ]]; then
  s="$(stack_status)"
  if [[ "$STACK_FOREIGN" == "1" ]]; then td_kept "CloudFormation stack $STACK in $AWS_REGION ($s)" "not tagged demo=$DEMO_TAG, so not this demo's; teardown leaves it alone"
  elif [[ -n "$s" && "$s" != "None" ]]; then td_found "CloudFormation stack $STACK in $AWS_REGION ($s): Agent Space, roles, queues, Lambda, alarm"
  else td_none "CloudFormation stack $STACK in $AWS_REGION"; fi
  sp="$(my_spaces)"
  if [[ -n "$sp" ]]; then td_found "Ops Agent Agent Space $SPACE_NAME ($(printf '%s' "$sp" | tr '\n' ' '| sed 's/ $//')) in $AWS_REGION, with its investigations and chats"
  else td_none "Ops Agent Agent Space $SPACE_NAME in $AWS_REGION"; fi
  for id in $(foreign_spaces); do td_kept "Ops Agent Agent Space $SPACE_NAME ($id) in $AWS_REGION" "not tagged demo=$DEMO_TAG; teardown leaves it alone"; done
  for r in $ROLES; do if role_exists "$r"; then td_found "IAM role $r"; else td_none "IAM role $r"; fi; done
  if log_group_exists; then td_found "log group $LOG_GROUP"; else td_none "log group $LOG_GROUP"; fi
  slr_report
  if [[ -e "$HERE/out" ]]; then td_found "run output $HERE/out"; else td_none "run output $HERE/out"; fi
  if [[ -d "$CACHE" ]]; then td_found "chat helper environment $CACHE"; else td_none "chat helper environment $CACHE"; fi
  exit 0
fi

# ---------------------------------------------------------------- teardown (default and --all)
if [[ "$YES" != "1" ]]; then
  read -r -p "Delete stack $STACK (Agent Space $SPACE_NAME with its investigations, queues, Lambda, roles) in $AWS_REGION? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || { echo "Cancelled."; exit 1; }
fi

info "Stack $STACK"
if [[ "$STACK_FOREIGN" == "1" ]]; then
  warn "Stack $STACK is not tagged demo=$DEMO_TAG, so it is not this demo's. Not deleting it, its roles or its log group."
  td_kept "CloudFormation stack $STACK in $AWS_REGION ($(stack_status))" "not tagged demo=$DEMO_TAG; teardown leaves it alone"
elif stack_present; then
  aws cloudformation delete-stack --stack-name "$STACK" || true
  if aws cloudformation wait stack-delete-complete --stack-name "$STACK"; then ok "stack deleted"; else warn "the stack did not finish deleting"; fi
  if stack_present; then td_left "CloudFormation stack $STACK in $AWS_REGION ($(stack_status))" "$(td_cmd --all --yes)"
  else td_removed "CloudFormation stack $STACK in $AWS_REGION"; fi
else
  echo "  (already gone)"; td_none "CloudFormation stack $STACK in $AWS_REGION"
fi

# Anything a failed stack delete left behind.
sp="$(my_spaces)"
if [[ -n "$sp" ]]; then
  for id in $sp; do aws devops-agent delete-agent-space --agent-space-id "$id" >/dev/null 2>&1 || warn "could not delete Agent Space $id"; done
  sp="$(my_spaces)"
  if [[ -n "$sp" ]]; then td_left "Ops Agent Agent Space $SPACE_NAME ($sp) in $AWS_REGION" "aws devops-agent delete-agent-space --region $AWS_REGION --agent-space-id $sp"
  else td_removed "Ops Agent Agent Space $SPACE_NAME left outside the stack"; fi
else td_none "Ops Agent Agent Space $SPACE_NAME in $AWS_REGION"; fi
for id in $(foreign_spaces); do td_kept "Ops Agent Agent Space $SPACE_NAME ($id) in $AWS_REGION" "not tagged demo=$DEMO_TAG; teardown leaves it alone"; done
for r in $ROLES; do
  if ! role_exists "$r"; then td_none "IAM role $r"
  elif [[ "$STACK_FOREIGN" == "1" ]]; then td_kept "IAM role $r" "belongs to the stack $STACK, which is not this demo's"
  else td_left "IAM role $r" "the stack owns it; run $(td_cmd --all --yes) again, or delete it in the IAM console"; fi
done
if log_group_exists && [[ "$STACK_FOREIGN" == "1" ]]; then
  td_kept "log group $LOG_GROUP" "belongs to the stack $STACK, which is not this demo's"
elif log_group_exists; then
  aws logs delete-log-group --log-group-name "$LOG_GROUP" 2>/dev/null || true
  if log_group_exists; then td_left "log group $LOG_GROUP" "aws logs delete-log-group --region $AWS_REGION --log-group-name $LOG_GROUP"
  else td_removed "log group $LOG_GROUP (recreated by Lambda after the stack)"; fi
else td_none "log group $LOG_GROUP"; fi
slr_report

# ---------------------------------------------------------------- local
had_out=0; [[ -e "$HERE/out" ]] && had_out=1
had_cache=0; [[ -d "$CACHE" ]] && had_cache=1
[[ -d "$HERE/out" ]] && find "$HERE/out" -depth -delete 2>/dev/null || true
[[ -d "$CACHE" ]] && find "$CACHE" -depth -delete 2>/dev/null || true
if [[ "$had_out" == "1" ]]; then td_removed "run output $HERE/out"; else td_none "run output $HERE/out"; fi
if [[ -d "$CACHE" ]]; then td_left "chat helper environment $CACHE" "find \"$CACHE\" -depth -delete"
elif [[ "$had_cache" == "1" ]]; then td_removed "chat helper environment $CACHE"
else td_none "chat helper environment $CACHE"; fi
ok "teardown finished"
