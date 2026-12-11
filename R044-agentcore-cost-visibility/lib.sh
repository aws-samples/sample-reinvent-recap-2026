#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Helpers shared by setup.sh, run.sh, verify.sh and teardown.sh. Source it; do not execute it.
# Expects HERE to be set to this folder.

log()  { printf '%s\n' "$*" >&2; }
info() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[1;32mPASS\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mNOTE\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR\033[0m %s\n' "$*" >&2; exit 1; }
require_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "'$c' is required but was not found on your PATH."
  done
}

# Ownership tag. setup.sh, the CDK app and src/harness_admin.py put it on everything they create.
# Teardown (and setup, before it updates anything) touches a resource only when it carries it.
OWNER_TAG_KEY="project"
OWNER_TAG_VALUE="r044-agentcore-cost-visibility"

COST_NAMESPACE="AgentCore/CostGovernance"
SPANS_LOG_GROUP="aws/spans"

# load_config: defaults < config.yaml < env vars (resolved by src/demo_config.py), then exports
# AWS_PROFILE / AWS_REGION so the AWS CLI, boto3 and CDK agree on one account and Region.
load_config() {
  require_cmd uv aws
  local exports
  exports="$(cd "$HERE" && uv run --quiet python src/demo_config.py)" || die "Fix the config error above."
  eval "$exports"
  if [[ -n "$R044_PROFILE" ]]; then export AWS_PROFILE="$R044_PROFILE"; fi
  export AWS_REGION="$R044_REGION" AWS_DEFAULT_REGION="$R044_REGION" AWS_PAGER=""
  export R044_STACK_NAME R044_ALARM_NAME R044_ALARM_THRESHOLD_USD
}

py() { (cd "$HERE" && uv run --quiet python "$@"); }
admin() { py src/harness_admin.py "$@"; }

# account_id: read at runtime, never written to a file.
account_id() {
  aws sts get-caller-identity --query Account --output text 2>/dev/null \
    || die "No AWS credentials. Sign in, or set AWS_PROFILE / 'profile' in config.yaml."
}

# role_owned ROLE: exit 0 when the IAM role carries the ownership tag.
role_owned() {
  [[ "$(aws iam get-role --role-name "$1" \
    --query "Role.Tags[?Key=='${OWNER_TAG_KEY}'].Value | [0]" --output text 2>/dev/null)" == "$OWNER_TAG_VALUE" ]]
}

# stack_exists STACK / stack_owned STACK: CloudFormation stack present / carrying the ownership tag.
stack_exists() { aws cloudformation describe-stacks --stack-name "$1" >/dev/null 2>&1; }
stack_owned() {
  [[ "$(aws cloudformation describe-stacks --stack-name "$1" \
    --query "Stacks[0].Tags[?Key=='${OWNER_TAG_KEY}'].Value | [0]" --output text 2>/dev/null)" == "$OWNER_TAG_VALUE" ]]
}

masked() { printf '********%s' "${1: -4}"; }

confirm() {
  [[ "${YES:-0}" == "1" ]] && return 0
  local ans
  read -r -p "$1 [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was changed."
}

# The CDK CLI must read aws-cdk-lib 2.278.0's cloud assembly schema (55), so 2.1149.0 or later.
CDK_CLI_VERSION="2.1149.0"
cdk_app() {
  require_cmd npx
  (cd "$HERE/cdk" && CDK_DEFAULT_ACCOUNT="$ACCOUNT" CDK_DEFAULT_REGION="$R044_REGION" \
    npx --yes "aws-cdk@$CDK_CLI_VERSION" "$@")
}

# transaction_search_check: cost needs spans delivered to CloudWatch Logs. Read-only; this demo
# never changes the account-level setting.
transaction_search_check() {
  local dest
  dest="$(aws xray get-trace-segment-destination --query '[Destination,Status]' --output text 2>/dev/null || true)"
  if [[ "$dest" == "CloudWatchLogs"*"ACTIVE" ]]; then
    ok "CloudWatch Transaction Search is on (X-Ray trace segment destination: $dest)"
    return 0
  fi
  warn "CloudWatch Transaction Search is not ACTIVE in $R044_REGION (got: ${dest:-nothing})."
  warn "Cost needs it. It is an account-level setting, so this demo does not change it for you."
  warn "Turn it on: CloudWatch console > Application Signals (APM) > Transaction search > Enable."
  return 1
}

# model_check MODEL_ID: the inference profile must exist and be ACTIVE in this Region.
model_check() {
  local status
  status="$(aws bedrock get-inference-profile --inference-profile-identifier "$1" \
    --query status --output text 2>/dev/null || true)"
  [[ "$status" == "ACTIVE" ]] || die "Inference profile $1 is not ACTIVE in $R044_REGION (got: ${status:-not found}). Set default_model_id in config.yaml."
  ok "Inference profile $1 is ACTIVE in $R044_REGION"
}

# ergo_available: exit 0 when Amazon Bedrock lists the Amazon Ergo foundation model for the account
# (the inference profile list does not show model access; see R041).
ergo_available() {
  local base="${R044_ERGO_MODEL_ID#*.}" found
  found="$(aws bedrock list-foundation-models \
    --query "modelSummaries[?modelId=='${base}'].modelId" --output text 2>/dev/null || true)"
  [[ "$found" == "$base" ]]
}

# cost_metric_filters: the filters the console's "Agent metrics > Enable" creates on aws/spans.
cost_metric_filters() {
  aws logs describe-metric-filters --log-group-name "$SPANS_LOG_GROUP" \
    --query "metricFilters[?metricTransformations[?metricNamespace=='${COST_NAMESPACE}']].filterName" \
    --output text 2>/dev/null || true
}
