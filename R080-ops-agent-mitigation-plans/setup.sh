#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# One command to set up: check prerequisites, write config.yaml, deploy the workload stack,
# and create the agent space with all three directed-action layers (preference, elevated role, web app).
#   ./setup.sh [--profile NAME] [--region NAME] [--config FILE] [--yes]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
parse_common_flags "$@"
reject_extra_args

require_cmd aws uv
if [[ -z "${CONFIG_FILE:-}" && ! -f "$HERE/config.yaml" ]]; then
  cp "$HERE/config.example.yaml" "$HERE/config.yaml"
  info "Wrote config.yaml from config.example.yaml (edit it to change names or the Region)."
fi
load_config
use_real_aws
# A deploy onto an existing stack of the same name would update it, so check who made it first.
if stack_exists && [[ "$(stack_owner)" != "$PREFIX" ]]; then
  die "Stack $STACK exists but is not tagged demo=$PREFIX, so this demo did not create it. Set another stack_name in config.yaml."
fi
info "Signed in as $(aws sts get-caller-identity --query Arn --output text | sed -E 's/[0-9]{12}/<ACCOUNT_ID>/'), Region $REGION"

info "Installing the pinned Python dependencies (boto3 for the devops-agent API)"
(cd "$HERE" && uv sync --quiet)

log "This creates, in account $(aws sts get-caller-identity --query Account --output text), Region $REGION: stack $STACK (2 SQS queues, 1 Lambda, 1 alarm, 4 IAM roles named ${PREFIX}-*)"
log "and agent space $SPACE with directed actions on. Cost: see README (agent time is the main cost)."
confirm "Create them?" || die "Cancelled. Nothing was created."

info "1/2 Deploying the workload stack $STACK"
aws cloudformation deploy --stack-name "$STACK" --template-file "$HERE/infra/workload.yaml" \
  --parameter-overrides "Prefix=$PREFIX" --capabilities CAPABILITY_NAMED_IAM --tags "demo=$PREFIX"

info "2/2 Agent space: directed actions on, elevated role registered, web app enabled"
py space up --name "$SPACE" --region "$REGION" \
  --agentspace-role "$(stack_output AgentSpaceRoleArn)" \
  --webapp-role "$(stack_output WebAppRoleArn)" \
  --elevated-role "$(stack_output ElevatedRoleArn)"

mkdir -p "$STATE_DIR"
"$HERE/scripts/show_queue_depth.sh" before
ok "Setup done. Next: ./run.sh (or scripts/inject_fault.sh)."
