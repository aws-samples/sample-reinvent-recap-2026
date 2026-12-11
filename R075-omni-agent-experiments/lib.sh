#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Settings shared by setup.sh, run_gate.sh, verify.sh and teardown.sh. Source this file; do not execute it.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PROFILE="$(cfg_get profile "")"
REGION="$(cfg_get region us-west-2)"
PREFIX="$(cfg_get name_prefix r075)"
EXPERIMENT="$(cfg_get experiment r075-support-gate)"
SERVICE_NAME="$(cfg_get service_name r075-support-agent)"
ENVIRONMENT="$(cfg_get environment demo)"
MODEL_ID="$(cfg_get model_id us.anthropic.claude-haiku-4-5-20251001-v1:0)"
DATASET="$(cfg_get dataset datasets/cases.jsonl)"
AGENT_ENDPOINT="$(cfg_get agent_endpoint agent/agent-spec.json)"
AGENT_PORT="$(cfg_get agent_port 8075)"
ROLE_NAME="$(cfg_get execution_role r075-experiments-role)"
RESULTS_LOG_GROUP="$(cfg_get results_log_group /aws/cloudwatch/experiments/r075-support-gate)"
EVAL_DELAY="$(cfg_get evaluation_delay 180)"

OUT="$HERE/out"                 # run records (JSON) and agent logs, git-ignored
STATE_FILE="$OUT/state.env"     # EXPERIMENT_ID, written by run_gate.sh

# Every name this demo creates, changes or deletes must sit under name_prefix and use plain characters
# (they reach sed, IAM policy JSON and CLI arguments). Reject a bad value, never sanitise it.
valid() { [[ "$2" =~ $3 ]] || die "config.yaml: $1 '$2' is not valid (must match $3)."; }
valid region "$REGION" '^[a-z]{2}(-[a-z]+)+-[0-9]+$'
valid agent_port "$AGENT_PORT" '^[1-9][0-9]{0,4}$'
valid name_prefix "$PREFIX" '^r[01][0-9a-z-]{0,20}$'
valid experiment "$EXPERIMENT" "^${PREFIX}-[A-Za-z0-9-]{1,50}\$"
valid service_name "$SERVICE_NAME" "^${PREFIX}-[A-Za-z0-9-]{1,50}\$"
valid execution_role "$ROLE_NAME" "^${PREFIX}-[A-Za-z0-9-]{1,50}\$"
valid results_log_group "$RESULTS_LOG_GROUP" "^/aws/cloudwatch/experiments/${PREFIX}-[A-Za-z0-9-]{1,50}\$"

# Ownership: setup.sh tags the role and the results log group demo=<name_prefix>. A resource without
# that tag was not created by this demo, so setup.sh and teardown.sh leave it alone.
role_is_ours() { # role_is_ours [ROLE_NAME]
  [[ "$(aws iam list-role-tags --role-name "${1:-$ROLE_NAME}" \
    --query "length(Tags[?Key=='demo' && Value=='$PREFIX'])" --output text 2>/dev/null)" == "1" ]]
}
group_is_ours() { # group_is_ours LOG_GROUP_NAME
  [[ "$(aws logs list-tags-for-resource \
    --resource-arn "arn:aws:logs:$REGION:$(account_id):log-group:$1" \
    --query 'tags.demo' --output text 2>/dev/null)" == "$PREFIX" ]]
}

aws_env() {
  # Real AWS only: drop any Emulator settings, then pick the profile and Region.
  leave_emulator_env
  if [[ -n "$PROFILE" ]]; then export AWS_PROFILE="$PROFILE"; fi
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
  # The experiments CLI ignores AWS_REGION and defaults to us-east-1; this variable is the one it reads.
  export OMNI_EXPERIMENTS_REGION="$REGION"
}

account_id() { aws sts get-caller-identity --query Account --output text; }
role_arn() { printf 'arn:aws:iam::%s:role/%s' "$(account_id)" "$ROLE_NAME"; }

# experiments ARGS... -> the Experiments SDK CLI from this demo's pinned environment
experiments() { (cd "$HERE" && uv run --quiet experiments "$@" --region "$REGION"); }

r075() { (cd "$HERE" && PYTHONPATH="$HERE/src" uv run --quiet python -m r075.report "$@"); }

load_state() {
  EXPERIMENT_ID=""
  # shellcheck disable=SC1090
  if [[ -f "$STATE_FILE" ]]; then source "$STATE_FILE"; fi
  return 0
}

save_state() { # save_state KEY VALUE
  mkdir -p "$OUT"; touch "$STATE_FILE"
  grep -v "^$1=" "$STATE_FILE" > "$STATE_FILE.tmp" || true
  printf '%s=%q\n' "$1" "$2" >> "$STATE_FILE.tmp"
  mv "$STATE_FILE.tmp" "$STATE_FILE"
}
