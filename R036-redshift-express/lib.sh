#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Settings shared by setup.sh, run.sh, verify.sh and teardown.sh. Source this file; do not execute it.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PROFILE="$(cfg_get profile "")"
REGION="$(cfg_get region us-west-2)"
PREFIX="$(cfg_get prefix r036)"
GLUE_DB="$(cfg_get glue_database "${PREFIX}_express_db")"
GLUE_TABLE="$(cfg_get glue_table contracts)"
ROWS="$(cfg_get rows 100000)"
RUN_BASELINE="$(cfg_get run_baseline true)"
BASE_RPU="$(cfg_get base_rpu 4)"
CDK_CLI_VERSION="$(cfg_get cdk_cli_version 2.1149.0)"
# Config values reach SQL, JMESPath, bash arithmetic, CDK context and an npm install: check them first.
# The prefix also builds the Redshift admin user name <prefix>admin, so letters and digits only.
[[ "$PREFIX" =~ ^[a-z][a-z0-9]{1,15}$ ]] || die "prefix must be 2-16 lowercase letters or digits, starting with a letter (got '$PREFIX')."
[[ "$GLUE_DB" =~ ^[a-z0-9_]{1,64}$ ]] || die "glue_database must be lowercase letters, digits or _ (got '$GLUE_DB')."
[[ "$GLUE_TABLE" =~ ^[a-z0-9_]{1,64}$ ]] || die "glue_table must be lowercase letters, digits or _ (got '$GLUE_TABLE')."
[[ "$ROWS" =~ ^[1-9][0-9]{0,7}$ ]] && (( ROWS <= 10000000 )) || die "rows must be a whole number from 1 to 10000000 (got '$ROWS')."
[[ "$RUN_BASELINE" == true || "$RUN_BASELINE" == false ]] || die "run_baseline must be true or false (got '$RUN_BASELINE')."
[[ "$BASE_RPU" =~ ^[1-9][0-9]{0,3}$ ]] && (( BASE_RPU >= 4 && BASE_RPU <= 1024 )) || die "base_rpu must be from 4 to 1024 (got '$BASE_RPU')."
# An exact release only: a dist-tag such as 'latest' would install whatever npm serves that day.
[[ "$CDK_CLI_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "cdk_cli_version must be an exact version such as 2.1149.0 (got '$CDK_CLI_VERSION')."
CDK_CLI_DIR="$HOME/.cache/sample-reinvent-recap-2026/r036-cdk-cli"

DATA_STACK="$PREFIX-data"
BASELINE_STACK="$PREFIX-baseline"
WORKGROUP="$PREFIX-classic-wg"
NAMESPACE="$PREFIX-classic-ns"
OUT="$HERE/out"
PARQUET="$OUT/contracts.parquet"
STATE_FILE="$OUT/state.env"

aws_env() {
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" CDK_DEFAULT_REGION="$REGION"
  aws sts get-caller-identity --query Arn --output text >/dev/null 2>&1 \
    || die "No AWS credentials. Sign in (aws sso login, or set AWS_PROFILE) and retry."
}

py() { (cd "$HERE" && uv run --quiet python "$@"); }
tq() { py src/timed_query.py "$@"; }

cdk() { "$CDK_CLI_DIR/node_modules/.bin/cdk" "$@"; }
ensure_cdk() {
  require_cmd npm
  if [[ "$(cdk --version 2>/dev/null | cut -d' ' -f1)" != "$CDK_CLI_VERSION" ]]; then
    info "Installing the AWS CDK CLI $CDK_CLI_VERSION into $CDK_CLI_DIR"
    npm install --silent --no-fund --no-audit --prefix "$CDK_CLI_DIR" "aws-cdk@$CDK_CLI_VERSION" >&2
  fi
}

# Default VPC subnets and its default security group: the classic workgroup's networking.
# Nothing new is created; the workgroup is not publicly accessible, so no ingress rule is needed.
lookup_network() {
  VPC_ID="$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)"
  [[ "$VPC_ID" == vpc-* ]] || die "No default VPC in $REGION; the classic workgroup needs subnets in 3 AZs."
  SUBNET_IDS="$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" Name=default-for-az,Values=true \
    --query 'Subnets[].SubnetId' --output text)"
  SG_ID="$(aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC_ID" Name=group-name,Values=default \
    --query 'SecurityGroups[0].GroupId' --output text)"
  SUBNET_COUNT="$(printf '%s\n' $SUBNET_IDS | grep -c .)"
}

# cdk_run ARGS... -> the CDK CLI on cdk/, with every context value the app reads
cdk_run() {
  local ctx=(-c "prefix=$PREFIX" -c "glue_database=$GLUE_DB" -c "glue_table=$GLUE_TABLE")
  if [[ -n "${SUBNET_IDS:-}" ]]; then
    ctx+=(-c with_baseline=true -c "subnet_ids=$(printf '%s' "$SUBNET_IDS" | tr '\t' ',')"
          -c "security_group_ids=$SG_ID" -c "base_rpu=$BASE_RPU")
  fi
  (cd "$HERE/cdk" && cdk "$@" "${ctx[@]}")
}

stack_exists() { # stack_exists STACK: 0 when CloudFormation describes it
  aws cloudformation describe-stacks --stack-name "$1" >/dev/null 2>&1
}

# confirm LINE...: prints the lines and asks; YES=1 skips the question
confirm() {
  local l a=""
  for l in "$@"; do log "$l"; done
  [[ "${YES:-0}" == 1 ]] && return 0
  read -r -p "Continue? [y/N] " a || a=""
  [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing changed. Pass --yes to skip this question."
}

stack_output() { # stack_output STACK KEY
  aws cloudformation describe-stacks --stack-name "$1" \
    --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text
}

# assert_stack_ours STACK: returns 0 when the stack does not exist or carries the tag demo=$PREFIX
# (the CDK app puts that tag on every stack it creates). Dies when a stack of that name exists
# without the tag, or when the stack cannot be read: nothing here deploys over, empties or deletes
# a stack this sample did not create.
assert_stack_ours() {
  local out rc=0
  out="$(aws cloudformation describe-stacks --stack-name "$1" \
    --query "Stacks[0].Tags[?Key=='demo'].Value | [0]" --output text 2>&1)" || rc=$?
  if [[ "$rc" != 0 ]]; then
    [[ "$out" == *"does not exist"* ]] && return 0
    die "Could not read stack $1 in $REGION, so ownership is unknown. Nothing was changed: $out"
  fi
  [[ "$out" == "$PREFIX" ]] \
    || die "Stack $1 exists in $REGION but is not tagged demo=$PREFIX, so this sample did not create it. Nothing was changed."
}

save_state() { # save_state KEY VALUE
  mkdir -p "$OUT"; touch "$STATE_FILE"
  grep -v "^$1=" "$STATE_FILE" > "$STATE_FILE.tmp" || true
  printf '%s=%q\n' "$1" "$2" >> "$STATE_FILE.tmp"
  mv "$STATE_FILE.tmp" "$STATE_FILE"
}

# load_state: reads BUCKET and EXPECTED_ROWS as data. The file is never sourced, so a line in it can
# never run as a command; a value that does not match its pattern is ignored.
load_state() {
  BUCKET=""; EXPECTED_ROWS=""
  [[ -f "$STATE_FILE" ]] || return 0
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^BUCKET=([a-z0-9][a-z0-9.-]{1,61}[a-z0-9])$ ]]; then BUCKET="${BASH_REMATCH[1]}"
    elif [[ "$line" =~ ^EXPECTED_ROWS=([0-9]{1,9})$ ]]; then EXPECTED_ROWS="${BASH_REMATCH[1]}"; fi
  done < "$STATE_FILE"
  return 0
}
