#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings for the R080 scripts. Source it; do not execute it. Expects HERE to be set.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r080)"
STACK="$(cfg_get stack_name r080-ops-agent-mitigation-plans)"
SPACE_NAME="$(cfg_get agent_space_name r080-ops-agent-space)"
ELEVATED_ROLE="$(cfg_get elevated_role_name r080-DevOpsAgent-ElevatedAction)"
AGENT_SECONDS_CAP="$(cfg_get agent_seconds_cap 600)"
# These values reach AWS arguments, a JMESPath query and teardown, so only plain r080 names are accepted.
# Upper case is allowed because the default elevated role name has it.
valid_name() { [[ "$2" =~ ^r080[A-Za-z0-9-]{0,40}$ ]] || die "$1 must match ^r080[A-Za-z0-9-]{0,40}\$ (got '$2')."; }
valid_name name_prefix "$PREFIX"; valid_name stack_name "$STACK"
valid_name agent_space_name "$SPACE_NAME"; valid_name elevated_role_name "$ELEVATED_ROLE"
# Digits only: [[ -gt ]] evaluates its operands as arithmetic, which would run a $(...) in the value.
[[ "$AGENT_SECONDS_CAP" =~ ^[0-9]{1,6}$ ]] || die "agent_seconds_cap must be a whole number of seconds (got '$AGENT_SECONDS_CAP')."
DEMO_TAG="reinvent-2026-recap"   # setup tags the stack and the Agent Space demo=$DEMO_TAG; teardown acts only on those
OUT="$HERE/out"
CACHE="$HOME/.cache/sample-reinvent-recap-2026/R080"   # chat helper venv: outside the repo (OneDrive)
VENV="$CACHE/venv"
export AWS_PAGER=""

# Regions where the Ops Agent is available (docs: Supported Regions, checked 2026-12-08).
OPS_AGENT_REGIONS="us-east-1 us-east-2 us-west-2 ca-central-1 sa-east-1 ap-south-1 ap-southeast-1 ap-southeast-2 ap-northeast-1 ap-northeast-2 eu-central-1 eu-west-1 eu-west-2 eu-west-3 eu-north-1"

use_real_aws() {
  leave_emulator_env
  local profile region
  profile="${PROFILE_FLAG:-$(cfg_get profile "")}"
  region="${REGION_FLAG:-$(cfg_get region us-east-1)}"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  export AWS_REGION="$region" AWS_DEFAULT_REGION="$region"
  case " $OPS_AGENT_REGIONS " in *" $region "*) ;; *) die "Region $region is not an AWS Ops Agent Region: $OPS_AGENT_REGIONS" ;; esac
}

account_id() { aws sts get-caller-identity --query Account --output text; }

# Value of the demo tag on the stack and on an Agent Space ("" or "None" when untagged or absent).
stack_owner() { aws cloudformation describe-stacks --stack-name "$STACK" --query "Stacks[0].Tags[?Key=='demo'].Value|[0]" --output text 2>/dev/null || true; }
space_owner() { aws devops-agent get-agent-space --agent-space-id "$1" --query 'tags.demo' --output text 2>/dev/null || true; }

stack_output() { # stack_output KEY
  aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text 2>/dev/null || true
}

# Loads the stack outputs into variables (AGENT_SPACE_ID, QUEUE_URL, DLQ_URL, FUNCTION_NAME, ...).
load_stack() {
  local s
  s="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true)"
  case "$s" in CREATE_COMPLETE|UPDATE_COMPLETE) ;; *) die "Stack $STACK is not deployed (status: ${s:-none}). Run ./setup.sh first." ;; esac
  AGENT_SPACE_ID="$(stack_output AgentSpaceId)"
  ASSOCIATION_ID="$(stack_output AssociationId)"
  QUEUE_URL="$(stack_output QueueUrl)"; QUEUE_ARN="$(stack_output QueueArn)"
  DLQ_URL="$(stack_output DlqUrl)"; DLQ_ARN="$(stack_output DlqArn)"
  FUNCTION_NAME="$(stack_output FunctionName)"; ALARM_NAME="$(stack_output AlarmName)"
}

# depth URL -> "visible=N in_flight=N"
queue_depth() {
  aws sqs get-queue-attributes --queue-url "$1" \
    --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible \
    --query 'Attributes.[ApproximateNumberOfMessages,ApproximateNumberOfMessagesNotVisible]' --output text |
    awk '{printf "visible=%s in_flight=%s", $1, $2}'
}
queue_total() { aws sqs get-queue-attributes --queue-url "$1" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible \
  --query 'Attributes.[ApproximateNumberOfMessages,ApproximateNumberOfMessagesNotVisible]' --output text | awk '{print $1+$2}'; }

# Python with boto3, for the one thing the AWS CLI cannot do: the chat stream (SendMessage).
PY="$VENV/bin/python"
