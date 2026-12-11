#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Check the prerequisites, write config.yaml, install the Python environment, and create the two
# AWS resources the experiment needs: the execution role and the results log group.
#
#   ./setup.sh          asks before creating anything in AWS
#   ./setup.sh --yes    no question (for scripts)
#
# The Omni experiment itself is created by the first ./run_gate.sh run (the SDK creates it on first use).
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

YES="${1:-}"
if [[ ! -f "$HERE/config.yaml" ]]; then
  cp "$HERE/config.example.yaml" "$HERE/config.yaml"
  CONFIG_FILE="$HERE/config.yaml"
  ok "Wrote config.yaml from config.example.yaml (edit it to change the Region, model or names)"
else
  ok "config.yaml exists"
fi

require_cmd uv aws curl
(cd "$HERE" && uv sync --quiet)
ok "Python environment ready: $(cd "$HERE" && uv run --quiet experiments --version), Strands Agents, AWS Distro for OpenTelemetry"

aws_env
ARN="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null)" \
  || die "No AWS credentials. Sign in (for example aws sso login --profile YOUR_PROFILE) and export AWS_PROFILE."
ACCOUNT="$(account_id)"
ok "AWS sign-in: ${ARN##*/} in account $ACCOUNT, $REGION"

DEST="$(aws xray get-trace-segment-destination --query '[Destination,Status]' --output text 2>/dev/null || true)"
[[ "$DEST" == $'CloudWatchLogs\tACTIVE' ]] || die "Transaction Search is not on in $REGION (got '$DEST'), so spans never reach aws/spans.
Turn it on once per account and Region (CloudWatch console, Application Signals, Transaction Search), then rerun."
ok "Transaction Search is on: spans land in the aws/spans log group"

aws bedrock get-inference-profile --inference-profile-identifier "$MODEL_ID" >/dev/null 2>&1 \
  || aws bedrock get-foundation-model --model-identifier "$MODEL_ID" >/dev/null 2>&1 \
  || die "Model $MODEL_ID is not available in $REGION. Pick one from: aws bedrock list-inference-profiles"
ok "Model $MODEL_ID is available"

experiments list >/dev/null || die "The CloudWatch Omni Experiments API did not answer in $REGION."
ok "CloudWatch Omni Experiments API answers in $REGION"

# Never change what this demo did not create: put-role-policy would overwrite a role's inline policy and
# a 1-day retention policy would delete a log group's older logs. Check the tag before any write.
if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  role_is_ours || die "IAM role $ROLE_NAME already exists and has no tag demo=$PREFIX, so this demo did not create it.
Nothing was changed. Set another execution_role in config.yaml."
fi
if [[ -n "$(aws logs describe-log-groups --log-group-name-prefix "$RESULTS_LOG_GROUP" \
      --query "logGroups[?logGroupName=='$RESULTS_LOG_GROUP'].logGroupName" --output text)" ]]; then
  group_is_ours "$RESULTS_LOG_GROUP" || die "Log group $RESULTS_LOG_GROUP already exists and has no tag demo=$PREFIX, so this demo did not create it.
Nothing was changed. Set another results_log_group in config.yaml."
fi

info "This creates, in account $ACCOUNT, $REGION:"
log "    IAM role $ROLE_NAME (trusted by cloudwatch.amazonaws.com for experiments in this account only)"
log "    log group $RESULTS_LOG_GROUP (1-day retention)"
if [[ "$YES" != "--yes" ]]; then
  read -r -p "Continue? [y/N] " a; [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing created."
fi

render() { sed -e "s|ACCOUNT_ID|$ACCOUNT|g" -e "s|REGION|$REGION|g" -e "s|RESULTS_LOG_GROUP|$RESULTS_LOG_GROUP|g" "$1"; }
mkdir -p "$OUT"
render "$HERE/iam/trust-policy.json" > "$OUT/trust-policy.json"
render "$HERE/iam/permissions-policy.json" > "$OUT/permissions-policy.json"

if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  ok "Role $ROLE_NAME exists"
else
  aws iam create-role --role-name "$ROLE_NAME" \
    --assume-role-policy-document "file://$OUT/trust-policy.json" \
    --tags "Key=demo,Value=$PREFIX" >/dev/null
  ok "Created role $ROLE_NAME"
fi
aws iam put-role-policy --role-name "$ROLE_NAME" --policy-name "$PREFIX-experiment-results" \
  --policy-document "file://$OUT/permissions-policy.json"
ok "Role policy $PREFIX-experiment-results: write run records to $RESULTS_LOG_GROUP only"

if [[ -z "$(aws logs describe-log-groups --log-group-name-prefix "$RESULTS_LOG_GROUP" \
      --query "logGroups[?logGroupName=='$RESULTS_LOG_GROUP'].logGroupName" --output text)" ]]; then
  aws logs create-log-group --log-group-name "$RESULTS_LOG_GROUP" --log-group-class STANDARD --tags "demo=$PREFIX"
  ok "Created log group $RESULTS_LOG_GROUP"
else
  ok "Log group $RESULTS_LOG_GROUP exists"
fi
aws logs put-retention-policy --log-group-name "$RESULTS_LOG_GROUP" --retention-in-days 1

info "Waiting 10 s for the new role to be usable by CloudWatch (IAM is eventually consistent)"
sleep 10
ok "Setup complete. Next: ./run_gate.sh good"
