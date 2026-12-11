#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R045 teardown: removes everything the demo created. Safe to run twice.
#
#   ./teardown.sh [--yes] [--profile NAME] [--region NAME] [--config FILE]
#   ./teardown.sh --check            read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes        everything, no prompts (for scripted cleanup)
#
# Deletes the sessions and archives the agents this demo created (matched by their exact names; agents
# cannot be deleted, only archived), empties and deletes the S3 bucket, empties the ECR repository,
# deletes the stack (runtime, roles, policy, repository), deletes the Runtime log group of that
# stack's runtime, and the local image cache. The bucket and the stack are touched only when they carry
# the tag demo=r045-claude-managed-agents that setup.sh puts on them (or, on r045-* names only, the
# demo=reinvent-2026-recap tag older versions wrote); anything else is reported and left.
# Leaves AWS's service-linked role for AgentCore Runtime in place (shared by any runtime in the
# account; it costs nothing). --all also removes the local Docker images and the whole download cache.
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
    -h|--help) sed -n '4,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
PROFARG=""; [[ -n "${AWS_PROFILE:-}" ]] && PROFARG=" --profile $AWS_PROFILE"
REGION_ARG="--region $AWS_REGION$PROFARG"

# with_timeout SECONDS CMD... (macOS has no `timeout`)
with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
docker_ready() { command -v docker >/dev/null 2>&1 && with_timeout 10 docker info >/dev/null 2>&1; }
local_images() { with_timeout 15 docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -E '(^|/)cma-tool-runner:' || true; }
# Log groups of THIS stack's runtime only. RUNTIME_ID is read from the owned stack before it is deleted.
# Without it (stack gone, or not ours) the broader prefix match is reported and never deleted, so another
# deployment's logs stay untouched.
lg_names() { aws logs describe-log-groups --log-group-name-prefix "/aws/bedrock-agentcore/runtimes/${RUNTIME_ID:-cma_tool_runner-}" \
  --query 'logGroups[].logGroupName' --output text 2>/dev/null | tr '\t' '\n' | grep . || true; }
# agent_state -> "sessions=N active_agents=N archived_agents=id,id" (exit 1 if the API could not be read)
agent_state() { python3 "$HERE/src/cleanup.py" --region "$AWS_REGION" --prefix "$PREFIX" --check 2>/dev/null | tail -n 1; }

if ! aws sts get-caller-identity --query Account --output text >/dev/null 2>&1; then
  [[ "$REPORTING" == "1" ]] || die "Not signed in to AWS."
  td_left "could not check the AWS resources of R045 in $AWS_REGION (not signed in to AWS)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
  exit 0
fi
BUCKET="$(bucket_name)"
BUCKET_STATE="$(bucket_state "$BUCKET")"
STACK_STATE="$(stack_state)"
RUNTIME_ID=""
if [[ "$STACK_STATE" == "owned" ]]; then
  RUNTIME_ID="$(stack_output RuntimeArn)"; RUNTIME_ID="${RUNTIME_ID##*/}"; [[ "$RUNTIME_ID" == "None" ]] && RUNTIME_ID=""
fi
NOT_OURS="has no tag $OWNER_KEY=$OWNER_VALUE, so this sample did not create it; teardown leaves it alone"

# ---------------------------------------------------------------- --check
if [[ "$CHECK" == "1" ]]; then
  st="$(agent_state || true)"
  if [[ -z "$st" ]]; then
    td_left "could not read Claude Managed Agents sessions and agents in $AWS_REGION" "Sign in with an IAM role session (not a user or root), then: $(td_cmd --check)"
  else
    n="$(printf '%s' "$st" | sed -E 's/.*sessions=([0-9]+).*/\1/')"
    a="$(printf '%s' "$st" | sed -E 's/.*active_agents=([0-9]+).*/\1/')"
    z="$(printf '%s' "$st" | sed -E 's/.*archived_agents=//')"
    [[ "$n" != "0" ]] && td_found "$n Claude Managed Agents session(s) titled ${PREFIX}* in $AWS_REGION" || td_none "Claude Managed Agents sessions titled ${PREFIX}*"
    [[ "$a" != "0" ]] && td_found "$a active Claude Managed Agents agent(s) named ${PREFIX}* in $AWS_REGION (teardown archives them)" || td_none "active Claude Managed Agents agents named ${PREFIX}*"
    [[ -n "$z" ]] && td_kept "archived Claude Managed Agents agent(s) $z in $AWS_REGION" "agents cannot be deleted, only archived; an archived agent costs nothing"
  fi
  case "$BUCKET_STATE" in
    owned) td_found "S3 bucket $BUCKET" ;;
    foreign) td_kept "S3 bucket $BUCKET" "$NOT_OURS" ;;
    *) td_none "S3 bucket $BUCKET" ;;
  esac
  s="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true)"
  if [[ "$STACK_STATE" == "foreign" ]]; then td_kept "CloudFormation stack $STACK in $AWS_REGION" "$NOT_OURS"
  elif [[ -n "$s" && "$s" != "None" ]]; then td_found "CloudFormation stack $STACK in $AWS_REGION ($s): AgentCore Runtime, roles, policy, ECR repository"; else td_none "CloudFormation stack $STACK in $AWS_REGION"; fi
  lg="$(lg_names)"
  if [[ -n "$lg" && -z "$RUNTIME_ID" ]]; then while IFS= read -r g; do td_kept "AgentCore Runtime log group $g in $AWS_REGION" "not proven to be this stack's runtime; teardown never deletes it"; done <<<"$lg"
  elif [[ -n "$lg" ]]; then while IFS= read -r g; do td_found "AgentCore Runtime log group $g in $AWS_REGION"; done <<<"$lg"
  else td_none "AgentCore Runtime log group /aws/bedrock-agentcore/runtimes/cma_tool_runner-* in $AWS_REGION"; fi
  if aws iam get-role --role-name AWSServiceRoleForBedrockAgentCoreRuntimeIdentity >/dev/null 2>&1; then
    td_kept "service-linked role AWSServiceRoleForBedrockAgentCoreRuntimeIdentity" "shared by every AgentCore Runtime in the account and free; AWS manages it"
  else td_none "service-linked role AWSServiceRoleForBedrockAgentCoreRuntimeIdentity"; fi
  if docker_ready; then
    imgs="$(local_images)"
    if [[ -n "$imgs" ]]; then td_found "local Docker image(s) cma-tool-runner: $(printf '%s' "$imgs" | tr '\n' ' ')"; else td_none "local Docker images cma-tool-runner"; fi
  else
    td_left "could not check local Docker images for R045 (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
  fi
  if [[ -d "$CACHE" ]]; then td_found "local cache $CACHE ($(du -sh "$CACHE" 2>/dev/null | awk '{print $1}'): AWS bundle and image build)"; else td_none "local cache $CACHE"; fi
  if [[ -e "$HERE/out" ]]; then td_found "run output $HERE/out"; else td_none "run output $HERE/out"; fi
  exit 0
fi

# ---------------------------------------------------------------- teardown (default and --all)
if [[ "$YES" != "1" ]]; then
  read -r -p "Delete stack $STACK, bucket $BUCKET and the $PREFIX agents in $AWS_REGION? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || { echo "Cancelled."; exit 1; }
fi

info "Sessions and agents"
before="$(agent_state || true)"
python3 "$HERE/src/cleanup.py" --region "$AWS_REGION" --prefix "$PREFIX" || warn "some agents or sessions remain; see output above"
if [[ "$ALL" == "1" ]]; then
  after="$(agent_state || true)"
  if [[ -z "$after" ]]; then
    td_left "could not read Claude Managed Agents sessions and agents in $AWS_REGION" "Sign in with an IAM role session (not a user or root), then: python3 \"$HERE/src/cleanup.py\" --region $AWS_REGION --prefix $PREFIX"
  else
    sed_n() { printf '%s' "$1" | sed -E "s/.*$2=([^ ]*).*/\\1/"; }
    bn="$(sed_n "${before:-sessions=0 active_agents=0}" sessions)"; ba="$(sed_n "${before:-sessions=0 active_agents=0}" active_agents)"
    an="$(sed_n "$after" sessions)"; aa="$(sed_n "$after" active_agents)"; az="$(printf '%s' "$after" | sed -E 's/.*archived_agents=//')"
    if [[ "$an" != "0" ]]; then td_left "$an Claude Managed Agents session(s) still there in $AWS_REGION" "$(td_cmd --all --yes)"
    elif [[ "$bn" != "0" ]]; then td_removed "Claude Managed Agents sessions titled ${PREFIX}* in $AWS_REGION"
    else td_none "Claude Managed Agents sessions titled ${PREFIX}*"; fi
    if [[ "$aa" != "0" ]]; then td_left "$aa active Claude Managed Agents agent(s) still there in $AWS_REGION" "$(td_cmd --all --yes)"
    elif [[ "$ba" != "0" ]]; then td_removed "active Claude Managed Agents agents named ${PREFIX}* in $AWS_REGION (archived)"
    else td_none "active Claude Managed Agents agents named ${PREFIX}*"; fi
    [[ -n "$az" ]] && td_kept "archived Claude Managed Agents agent(s) $az in $AWS_REGION" "agents cannot be deleted, only archived; an archived agent costs nothing"
  fi
fi

info "Bucket $BUCKET"
case "$BUCKET_STATE" in
  owned)
    aws s3 rm "s3://$BUCKET" --recursive --only-show-errors
    aws s3api delete-bucket --bucket "$BUCKET"
    ok "bucket deleted"
    td_removed "S3 bucket $BUCKET" ;;
  foreign)
    warn "Bucket $BUCKET $NOT_OURS."
    td_kept "S3 bucket $BUCKET" "$NOT_OURS" ;;
  *)
    echo "  (already gone)"
    td_none "S3 bucket $BUCKET" ;;
esac

info "Stack $STACK"
if [[ "$STACK_STATE" == "foreign" ]]; then
  warn "Stack $STACK $NOT_OURS."
  td_kept "CloudFormation stack $STACK in $AWS_REGION" "$NOT_OURS"
elif [[ "$STACK_STATE" == "owned" ]]; then
  REPO_NAME="$(aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='RepositoryUri'].OutputValue" --output text | sed 's#.*/##')"
  if [[ -n "$REPO_NAME" && "$REPO_NAME" != "None" ]]; then
    IDS="$(aws ecr list-images --repository-name "$REPO_NAME" --query 'imageIds[*].imageDigest' --output text 2>/dev/null || true)"
    for d in $IDS; do
      aws ecr batch-delete-image --repository-name "$REPO_NAME" --image-ids imageDigest="$d" >/dev/null || true
    done
  fi
  aws cloudformation delete-stack --stack-name "$STACK" || true
  aws cloudformation wait stack-delete-complete --stack-name "$STACK" && ok "stack deleted" || warn "the stack did not finish deleting"
  if aws cloudformation describe-stacks --stack-name "$STACK" >/dev/null 2>&1; then
    td_left "CloudFormation stack $STACK in $AWS_REGION is still there" "$(td_cmd --all --yes)"
  else td_removed "CloudFormation stack $STACK in $AWS_REGION"; fi
else
  echo "  (already gone)"
  td_none "CloudFormation stack $STACK in $AWS_REGION"
fi

info "Runtime log group (AgentCore creates it outside the stack)"
LG="$(lg_names)"
if [[ -n "$LG" && -z "$RUNTIME_ID" ]]; then
  while IFS= read -r g; do
    td_left "AgentCore Runtime log group $g in $AWS_REGION (not proven to be this stack's runtime)" "aws logs delete-log-group $REGION_ARG --log-group-name $g"
  done <<<"$LG"
elif [[ -n "$LG" ]]; then
  while IFS= read -r g; do
    aws logs delete-log-group --log-group-name "$g" 2>/dev/null || warn "could not delete log group $g"
  done <<<"$LG"
  while IFS= read -r g; do
    if aws logs describe-log-groups --log-group-name-prefix "$g" --query "logGroups[?logGroupName=='$g'].logGroupName" --output text 2>/dev/null | grep -q .; then
      td_left "AgentCore Runtime log group $g in $AWS_REGION" "aws logs delete-log-group $REGION_ARG --log-group-name $g"
    else td_removed "AgentCore Runtime log group $g in $AWS_REGION"; fi
  done <<<"$LG"
else
  td_none "AgentCore Runtime log group /aws/bedrock-agentcore/runtimes/cma_tool_runner-* in $AWS_REGION"
fi
if aws iam get-role --role-name AWSServiceRoleForBedrockAgentCoreRuntimeIdentity >/dev/null 2>&1; then
  td_kept "service-linked role AWSServiceRoleForBedrockAgentCoreRuntimeIdentity" "shared by every AgentCore Runtime in the account and free; AWS manages it"
else td_none "service-linked role AWSServiceRoleForBedrockAgentCoreRuntimeIdentity"; fi

# ---------------------------------------------------------------- local
had_out=0; [[ -e "$HERE/out" ]] && had_out=1
had_cache=0; [[ -d "$CACHE" ]] && had_cache=1
if [[ "$ALL" == "1" ]]; then
  if docker_ready; then
    imgs="$(local_images)"
    if [[ -n "$imgs" ]]; then
      for i in $imgs; do with_timeout 30 docker rmi "$i" >/dev/null 2>&1 || true; done
      imgs="$(local_images)"
      if [[ -n "$imgs" ]]; then td_left "local Docker image(s) cma-tool-runner: $(printf '%s' "$imgs" | tr '\n' ' ')" "docker rmi $(printf '%s' "$imgs" | tr '\n' ' ')"
      else td_removed "local Docker images cma-tool-runner"; fi
    else td_none "local Docker images cma-tool-runner"; fi
  else
    td_left "could not check local Docker images for R045 (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
  fi
  [[ -d "$CACHE" ]] && { find "$CACHE" -depth -delete 2>/dev/null || true; }
else
  rm -rf "$CACHE/build"
fi
rm -rf "$HERE/out"
if [[ "$ALL" == "1" ]]; then
  if [[ -d "$CACHE" ]]; then td_left "local cache $CACHE" "find \"$CACHE\" -depth -delete"
  elif [[ "$had_cache" == "1" ]]; then td_removed "local cache $CACHE"
  else td_none "local cache $CACHE"; fi
  if [[ "$had_out" == "1" ]]; then td_removed "run output $HERE/out"; else td_none "run output $HERE/out"; fi
  ok "teardown finished"
  exit 0
fi
echo
info "Check: nothing with prefix $PREFIX should be listed below"
aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE ROLLBACK_COMPLETE DELETE_FAILED \
  --query "StackSummaries[?StackName=='$STACK'].StackName" --output text
aws s3api head-bucket --bucket "$BUCKET" 2>&1 | grep -q '404\|Not Found' && ok "bucket gone" || true
ok "teardown finished"
