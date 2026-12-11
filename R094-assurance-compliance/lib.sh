#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Settings shared by setup.sh, run.sh, verify.sh and teardown.sh. Source this file; do not execute it.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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

# cfg_get KEY [DEFAULT]: one flat "key: value" line from $CONFIG_FILE, quotes and "# comments" removed.
cfg_get() {
  local key="$1" def="${2:-}" val=""
  if [[ -n "${CONFIG_FILE:-}" && -f "${CONFIG_FILE}" ]]; then
    val="$(sed -n -E "s/^[[:space:]]*${key}[[:space:]]*:[[:space:]]*(.*)$/\1/p" "${CONFIG_FILE}" | head -n 1)"
    val="$(printf '%s' "$val" | sed -E "s/[[:space:]]+#.*$//; s/[[:space:]]+$//; s/^\"(.*)\"$/\1/; s/^'(.*)'$/\1/")"
  fi
  if [[ -n "$val" ]]; then printf '%s' "$val"; else printf '%s' "$def"; fi
}

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE AWS_PAGER=""

PROFILE="$(cfg_get profile "")"
REGION="$(cfg_get region us-west-2)"
PREFIX="$(cfg_get stack_prefix r094)"
STACK="$(cfg_get stack_name r094-assurance-gaps)"
# shellcheck disable=SC2034  # ENV_NAME and SETTLE_MINUTES are read by the scripts that source this file
ENV_NAME="$(cfg_get environment_name r094-env)"
# shellcheck disable=SC2034
SETTLE_MINUTES="$(cfg_get settle_minutes 5)"
STATE_DIR="$HERE/.r094-state"
OUTPUTS="$STATE_DIR/outputs.json"
# aws-cdk-lib 2.278.0 writes cloud assembly schema 55, which needs CDK CLI 2.1149.0 or later.
CDK_CLI_VERSION="2.1149.0"
CDK_CLI_DIR="$HOME/.cache/sample-reinvent-recap-2026/r094-cdk-cli"

# Names reach AWS CLI arguments and JMESPath queries: reject anything but the documented shape.
[[ "$PREFIX" =~ ^r094[a-z0-9-]*$ ]] || die "stack_prefix must match ^r094[a-z0-9-]*$ (got '$PREFIX')."
for v in "$STACK" "$ENV_NAME"; do
  [[ "$v" =~ ^[A-Za-z][A-Za-z0-9-]{0,63}$ ]] || die "stack_name and environment_name must match ^[A-Za-z][A-Za-z0-9-]{0,63}$ (got '$v')."
done
[[ "$SETTLE_MINUTES" =~ ^[0-9]+$ ]] || die "settle_minutes must be a whole number (got '$SETTLE_MINUTES')."

case "$REGION" in
  us-east-1|us-west-2|ap-southeast-2|ap-northeast-1|eu-west-1) ;;
  *) die "AWS Assurance runs in us-east-1, us-west-2, ap-southeast-2, ap-northeast-1 and eu-west-1 (got '$REGION')." ;;
esac

aws_env() {
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" CDK_DEFAULT_REGION="$REGION"
  export R094_STACK_NAME="$STACK" R094_PREFIX="$PREFIX"
}

# r094 ARGS... -> the demo's Python helper (boto3 1.44.20 has the AWS Assurance API; CLI 2.33.6 does not)
r094() {
  mkdir -p "$STATE_DIR"
  local cfg=()
  [[ -n "${CONFIG_FILE:-}" ]] && cfg=(--config "$CONFIG_FILE")
  (cd "$HERE" && PYTHONPATH="$HERE/src" uv run --quiet python -m r094.cli \
    ${cfg[@]+"${cfg[@]}"} --state-dir "$STATE_DIR" "$@")
}

# The demo's own pinned CDK CLI, installed outside the repo (no global npm install).
cdk() { "$CDK_CLI_DIR/node_modules/.bin/cdk" "$@"; }
ensure_cdk() {
  if [[ "$(cdk --version 2>/dev/null | cut -d' ' -f1)" != "$CDK_CLI_VERSION" ]]; then
    info "Installing the AWS CDK CLI $CDK_CLI_VERSION into $CDK_CLI_DIR"
    npm install --silent --no-fund --no-audit --prefix "$CDK_CLI_DIR" "aws-cdk@$CDK_CLI_VERSION" >&2
  fi
}

# deploy_stack true|false -> cdk deploy with the fix flag, outputs written to $OUTPUTS
# --require-approval never is intentional: the stack has no IAM principals and no internet-facing
# rule, so there is no security change to approve. Copy it elsewhere only after checking that.
deploy_stack() {
  require_stack_owned_or_absent
  mkdir -p "$STATE_DIR"
  (cd "$HERE/cdk" && cdk deploy "$STACK" -c "fix=$1" --require-approval never \
    --outputs-file "$OUTPUTS" >&2)
}

stack_status() {
  aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' \
    --output text 2>/dev/null || true
}

# The stack carries r094-demo=assurance (gaps_stack.py). Deploy, emptying the bucket and destroy
# touch a stack of that name only if it has the tag, so a stack_name that points at someone else's
# stack stops here instead of being updated or emptied.
require_stack_owned_or_absent() {
  [[ -z "$(stack_status)" ]] && return 0
  local tag
  tag="$(aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Tags[?Key=='r094-demo'].Value | [0]" --output text 2>/dev/null || true)"
  [[ "$tag" == "assurance" ]] \
    || die "Stack $STACK exists without the tag r094-demo=assurance, so this demo did not create it. Set a different stack_name in config.yaml."
}
