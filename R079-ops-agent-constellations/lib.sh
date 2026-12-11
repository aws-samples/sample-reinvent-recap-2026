#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings for the R079 scripts. Source it; do not execute it. Expects HERE to be set.
# The variables set here are read by the scripts that source this file.
# shellcheck disable=SC2034
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r079)"
STACK="$(cfg_get stack_name r079-ops-agent-constellations)"
LEAD_NAME="$(cfg_get lead_space_name r079-lead-incident-commander)"
CHECKOUT_NAME="$(cfg_get checkout_space_name r079-checkout-team)"
PAYMENTS_NAME="$(cfg_get payments_space_name r079-payments-team)"
AGENT_SECONDS_CAP="$(cfg_get agent_seconds_cap 900)"
OUT="$HERE/out"
export AWS_PAGER=""
DEMO_TAG="reinvent-2026-recap"

# Teardown deletes by these names, so they must stay inside the demo's own r079 namespace.
[[ "$PREFIX" =~ ^r079[a-z0-9-]{0,15}$ ]] || die "name_prefix '$PREFIX' in config.yaml must match ^r079[a-z0-9-]{0,15}\$."
[[ "$STACK" =~ ^r079[a-z0-9-]{0,60}$ ]] || die "stack_name '$STACK' in config.yaml must match ^r079[a-z0-9-]{0,60}\$."
for _n in "$LEAD_NAME" "$CHECKOUT_NAME" "$PAYMENTS_NAME"; do
  [[ "$_n" =~ ^r079-[a-z0-9-]{1,40}$ ]] || die "Agent Space name '$_n' in config.yaml must match ^r079-[a-z0-9-]{1,40}\$."
done
unset _n
[[ "$AGENT_SECONDS_CAP" =~ ^[0-9]{1,6}$ ]] || die "agent_seconds_cap '$AGENT_SECONDS_CAP' in config.yaml must be a whole number of seconds."
# The four constellation sides that scripts/connect_constellation.sh registers as services.
SERVICE_NAMES="$PREFIX-lead-to-checkout $PREFIX-checkout-to-lead $PREFIX-lead-to-payments $PREFIX-payments-to-lead"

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

stack_output() { # stack_output KEY
  aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text 2>/dev/null || true
}

# Prints the stack's demo tag value (empty or None when the stack is missing or not the demo's).
stack_demo_tag() {
  aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Tags[?Key=='demo'].Value | [0]" --output text 2>/dev/null || true
}

# Loads the stack outputs into variables.
load_stack() {
  local s
  s="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true)"
  case "$s" in CREATE_COMPLETE|UPDATE_COMPLETE) ;; *) die "Stack $STACK is not deployed (status: ${s:-none}). Run ./setup.sh first." ;; esac
  LEAD_ID="$(stack_output LeadSpaceId)";         LEAD_ARN="$(stack_output LeadSpaceArn)";         LEAD_ROLE="$(stack_output LeadConstellationRoleArn)"
  CHECKOUT_ID="$(stack_output CheckoutSpaceId)"; CHECKOUT_ARN="$(stack_output CheckoutSpaceArn)"; CHECKOUT_ROLE="$(stack_output CheckoutConstellationRoleArn)"
  PAYMENTS_ID="$(stack_output PaymentsSpaceId)"; PAYMENTS_ARN="$(stack_output PaymentsSpaceArn)"; PAYMENTS_ROLE="$(stack_output PaymentsConstellationRoleArn)"
  QUEUE_URL="$(stack_output PaymentsQueueUrl)"; QUEUE_ARN="$(stack_output PaymentsQueueArn)"
  DLQ_URL="$(stack_output PaymentsDlqUrl)"; DLQ_ARN="$(stack_output PaymentsDlqArn)"
  CONSUMER_FN="$(stack_output ConsumerFunctionName)"; CHECKOUT_FN="$(stack_output CheckoutFunctionName)"
  ALARM_NAME="$(stack_output CheckoutAlarmName)"
}

queue_total() { aws sqs get-queue-attributes --queue-url "$1" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible \
  --query 'Attributes.[ApproximateNumberOfMessages,ApproximateNumberOfMessagesNotVisible]' --output text | awk '{print $1+$2}'; }
alarm_state() { aws cloudwatch describe-alarms --alarm-names "$ALARM_NAME" --query 'MetricAlarms[0].StateValue' --output text 2>/dev/null || echo unknown; }
