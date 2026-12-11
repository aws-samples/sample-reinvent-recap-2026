#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings for the R080 scripts. Source it; do not execute it.
# Expects HERE (the demo folder) set by the caller. Usage in a script:
#   source "$HERE/lib.sh"; parse_common_flags "$@"; load_config; use_real_aws
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
export AWS_PAGER=""

# valid_name KEY VALUE -> die unless VALUE starts with r080 and holds only a-z, 0-9 and '-'
valid_name() {
  [[ "$2" =~ ^r080[a-z0-9-]{0,40}$ ]] || die "$1 must match ^r080[a-z0-9-]{0,40}\$ (got '$2')."
}

# reject_extra_args -> die on any option parse_common_flags did not recognise, before any AWS call
reject_extra_args() {
  [[ ${#REST[@]} -eq 0 ]] || die "Unknown option '${REST[0]}'. Nothing was changed."
}

load_config() {
  if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
  export CONFIG_FILE
  PREFIX="$(cfg_get prefix r080)"
  STACK="$(cfg_get stack_name r080-ops-agent-demo)"
  SPACE="$(cfg_get agent_space_name r080-potion-space)"
  ORDERS="$(cfg_get fault_orders 5)"
  # Reject rather than sanitise: these values reach AWS CLI arguments, JMESPath queries and
  # teardown.sh, which deletes the stack and agent space with these names.
  valid_name prefix "$PREFIX"
  valid_name stack_name "$STACK"
  valid_name agent_space_name "$SPACE"
  if ! [[ "$ORDERS" =~ ^[0-9]{1,2}$ ]] || (( ORDERS < 1 || ORDERS > 20 )); then
    die "fault_orders must be a number from 1 to 20 (got '$ORDERS')."
  fi
  QUEUE_NAME="${PREFIX}-potion-orders"
  DLQ_NAME="${PREFIX}-potion-orders-dlq"
  FUNCTION_NAME="${PREFIX}-potion-brewer"
  ALARM_NAME="${PREFIX}-potion-orders-dlq-not-empty"
  LOG_GROUP="/aws/lambda/${PREFIX}-potion-brewer"
  ROLE_NAMES="${PREFIX}-consumer-role ${PREFIX}-agentspace-role ${PREFIX}-webapp-role ${PREFIX}-elevated-role"
  STATE_DIR="$HERE/.state"
  DEPTH_LOG="$STATE_DIR/depth.log"
  # Ops Agent Regions per the CLI onboarding guide (fetched 2026-12-08).
  OPS_AGENT_REGIONS="us-east-1 us-west-2 ap-southeast-2 ap-northeast-1 eu-central-1 eu-west-1"
}

use_real_aws() {
  leave_emulator_env
  local profile
  profile="${PROFILE_FLAG:-$(cfg_get profile "")}"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  # R080_REGION carries a --region flag into the scripts this one calls.
  REGION="${REGION_FLAG:-${R080_REGION:-$(cfg_get region us-west-2)}}"
  export R080_REGION="$REGION" AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
  case " $OPS_AGENT_REGIONS " in *" $REGION "*) ;; *) die "AWS Ops Agent is not offered in $REGION. Use one of: $OPS_AGENT_REGIONS" ;; esac
  aws sts get-caller-identity --query Arn --output text >/dev/null 2>&1 \
    || die "No working AWS sign-in. Set AWS_PROFILE (or profile: in config.yaml) and sign in."
}

# py MODULE ARGS... -> run a module from src/ with the demo's pinned dependencies
py() { (cd "$HERE" && PYTHONPATH="$HERE/src" uv run --quiet python -B -m "r080.$1" "${@:2}"); }

# stack_owner -> the value of the stack's demo tag, or empty when the stack is absent or untagged.
# setup.sh tags the stack demo=$PREFIX; a stack without that tag was not created by this demo.
stack_owner() {
  local v
  v="$(aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Tags[?Key=='demo'].Value | [0]" --output text 2>/dev/null)" || return 0
  [[ "$v" == "None" ]] || printf '%s' "$v"
}

# stack_exists -> exit 0 when a stack named $STACK exists (any owner)
stack_exists() { aws cloudformation describe-stacks --stack-name "$STACK" >/dev/null 2>&1; }

# stack_output KEY -> a CloudFormation output value of the workload stack
stack_output() {
  aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue | [0]" --output text
}

# queue_depth QUEUE_URL -> visible + in-flight messages
queue_depth() {
  aws sqs get-queue-attributes --queue-url "$1" \
    --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible \
    --query 'sum([to_number(Attributes.ApproximateNumberOfMessages), to_number(Attributes.ApproximateNumberOfMessagesNotVisible)])' \
    --output text
}

alarm_state() {
  aws cloudwatch describe-alarms --alarm-names "$ALARM_NAME" --query 'MetricAlarms[0].StateValue' --output text
}

confirm() {
  [[ "${YES:-0}" == "1" ]] && return 0
  local ans; read -r -p "$1 [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]]
}

# parse_common_flags "$@" -> sets PROFILE_FLAG, REGION_FLAG, CONFIG_FILE, YES; leaves the rest in REST
parse_common_flags() {
  PROFILE_FLAG=""; REGION_FLAG=""; YES=0; REST=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --profile) PROFILE_FLAG="${2:?--profile needs a name}"; shift ;;
      --region) REGION_FLAG="${2:?--region needs a name}"; shift ;;
      --config) CONFIG_FILE="${2:?--config needs a file}"; shift ;;
      --yes) YES=1 ;;
      *) REST+=("$1") ;;
    esac; shift
  done
}

queue_url() { aws sqs get-queue-url --queue-name "$1" --query QueueUrl --output text; }

# set_recipe VERSION -> point the consumer at a recipe version and wait for the update to land
set_recipe() {
  aws lambda update-function-configuration --function-name "$FUNCTION_NAME" \
    --environment "Variables={RECIPE_VERSION=$1}" --query 'Environment.Variables.RECIPE_VERSION' --output text >/dev/null
  aws lambda wait function-updated-v2 --function-name "$FUNCTION_NAME"
}
