#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
#
# Settings shared by setup.sh, run.sh, verify.sh and teardown.sh. Source this file; do not execute it.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PROFILE="$(cfg_get profile "")"
REGION="$(cfg_get region "${AWS_REGION:-us-west-2}")"   # config.yaml wins, then AWS_REGION
PREFIX="$(cfg_get name_prefix r048)"
MODEL="$(cfg_get model_id "")"
STUB_PORT="$(cfg_get stub_port 8048)"
WORK="$(cfg_get work_dir "$HOME/.cache/sample-reinvent-recap-2026/r048")"; WORK="${WORK/#\~/$HOME}"
CDK_CLI_VERSION="$(cfg_get cdk_cli_version 2.1149.0)"
CDK_CLI_DIR="$HOME/.cache/sample-reinvent-recap-2026/r048-cdk-cli"

# Reject, never sanitise: these values reach resource names, JMESPath filters, a port and `rm -rf`.
[[ "$PREFIX" =~ ^[a-z][a-z0-9]{1,15}$ ]] || die "name_prefix must match ^[a-z][a-z0-9]{1,15}\$ (got '$PREFIX')."
case "$REGION" in
  us-east-1|us-east-2|us-west-2|eu-central-1|eu-west-1|eu-north-1|ap-southeast-2) ;;
  *) die "region '$REGION' is not a Greenlight Region (see the README)." ;;
esac
[[ "$STUB_PORT" =~ ^[0-9]{4,5}$ ]] && (( STUB_PORT >= 1024 && STUB_PORT <= 65535 )) \
  || die "stub_port must be a number from 1024 to 65535 (got '$STUB_PORT')."
[[ "$CDK_CLI_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "cdk_cli_version must look like 2.1149.0 (got '$CDK_CLI_VERSION')."
# teardown.sh runs `rm -rf` on this folder, so it must sit strictly under ~/.cache and contain no '..'.
case "$WORK" in
  "$HOME/.cache/"[!/]*) ;;
  *) die "work_dir must be a folder under ~/.cache (got '$WORK')." ;;
esac
[[ "$WORK" != *..* ]] || die "work_dir must not contain '..' (got '$WORK')."

STACK="$PREFIX-refund-gateway"
GATEWAY_NAME="$PREFIX-refund-gateway"
ENGINE_NAME="${PREFIX}_refund_engine"
PROJECT="$WORK/greenlight-project"     # where you start the Kiro CLI; Greenlight writes .greenlight/ here
DECISIONS_LOG="${DECISIONS_LOG:-$WORK/decisions.log}"   # verify.sh points it at its own file
AGENT_BIN="$HERE/agent/target/release/r048-greenlight-agent"
CDK_OUT="$HERE/.cdk.out"
GL_HOME="$HOME/aws-greenlight-for-agents"
GL_SKILL="$GL_HOME/plugins/greenlight-for-agents/skills/agent-policies"
DOGWOOD="$HOME/policy-builder-deps/bin/dogwood"

aws_env() {
  # Real AWS: drop any Emulator settings, then pick the profile and Region.
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" CDK_DEFAULT_REGION="$REGION" NAME_PREFIX="$PREFIX"
}

r048() { (cd "$HERE" && PYTHONPATH="$HERE/src" uv run --quiet python -m r048.cli "$@"); }

# The demo's own pinned CDK CLI, installed outside the repo (no global npm install).
cdk() { "$CDK_CLI_DIR/node_modules/.bin/cdk" "$@"; }
ensure_cdk() {
  if [[ "$(cdk --version 2>/dev/null | cut -d' ' -f1)" != "$CDK_CLI_VERSION" ]]; then
    info "Installing the AWS CDK CLI $CDK_CLI_VERSION into $CDK_CLI_DIR"
    npm install --silent --no-fund --no-audit --prefix "$CDK_CLI_DIR" "aws-cdk@$CDK_CLI_VERSION" >&2
  fi
}
cdk_run() { (cd "$HERE/cdk" && cdk "$@"); }

build_agent() {
  require_cmd cargo
  info "Building the Strands Rust agent (first build takes a few minutes)"
  # Cargo.lock is committed, so builds are --locked to it. If it is missing, the build writes one.
  if [[ -f "$HERE/agent/Cargo.lock" ]]; then LOCKED=(--locked); else LOCKED=(); fi
  (cd "$HERE/agent" && cargo build --release "${LOCKED[@]+"${LOCKED[@]}"}" --quiet) >&2
}

# stack_output KEY -> one CloudFormation output of the stack, empty if the stack is missing
stack_output() {
  aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text 2>/dev/null || true
}

# gateway_env -> exports what the Rust agent reads, from the stack outputs
gateway_env() {
  GATEWAY_ID="$(stack_output GatewayId)"
  [[ -n "$GATEWAY_ID" && "$GATEWAY_ID" != "None" ]] || die "Stack $STACK not found in $REGION. Run ./setup.sh first."
  GATEWAY_URL="$(stack_output GatewayUrl)"
  # The docs call the gateway at <url>/mcp; add the path if the output does not carry it.
  [[ "$GATEWAY_URL" == */mcp ]] || GATEWAY_URL="${GATEWAY_URL%/}/mcp"
  ENGINE_ID="$(stack_output PolicyEngineId)"
  ROLE_ARN="$(stack_output GatewayRoleArn)"
  LOG_GROUP="$(stack_output GatewayLogGroup)"
  export GATEWAY_URL TOOL_NAME="$(stack_output ToolName)"
  [[ -n "$MODEL" ]] && export MODEL_ID="$MODEL"
  return 0
}

# agent ARGS... -> runs the agent, shows its lines, and appends the decisions to the log
agent() {
  mkdir -p "$WORK"
  "$AGENT_BIN" "$@" | tee -a "$DECISIONS_LOG"
}
