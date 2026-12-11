#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Helpers shared by setup.sh, run.sh, verify.sh and teardown.sh. Source it; do not execute it.
# Expects HERE to be set to this folder.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"

# load_config: defaults < config.yaml < env vars (resolved by src/demo_config.py), then exports
# AWS_PROFILE / AWS_REGION so the AWS CLI and boto3 agree on one account and Region.
load_config() {
  require_cmd uv aws
  local exports
  exports="$(cd "$HERE" && uv run --quiet python src/demo_config.py)" || die "Fix the config error above."
  eval "$exports"
  if [[ -n "$R041_PROFILE" ]]; then export AWS_PROFILE="$R041_PROFILE"; fi
  export AWS_REGION="$R041_REGION" AWS_DEFAULT_REGION="$R041_REGION" AWS_PAGER=""
  unset AWS_ENDPOINT_URL AWS_CA_BUNDLE
}

admin() { (cd "$HERE" && uv run --quiet python src/harness_admin.py "$@"); }

# The tag setup.sh puts on the role it creates. setup.sh and teardown.sh touch an existing role only
# when it carries this tag, so a mistyped role_name cannot rewrite or delete someone else's role.
PROJECT_TAG="r041-agentcore-harness-ergo"

# role_state NAME -> sets ROLE_STATE to none (no such role), ours (tagged project=$PROJECT_TAG) or
# foreign (exists without the tag, or iam:ListRoleTags is denied: refuse either way).
ROLE_STATE=""
# shellcheck disable=SC2034  # ROLE_STATE is read by setup.sh and teardown.sh, which source this file
role_state() {
  local name="$1" out tag
  if out="$(aws iam get-role --role-name "$name" 2>&1)"; then
    tag="$(aws iam list-role-tags --role-name "$name" \
      --query "Tags[?Key=='project'].Value | [0]" --output text 2>/dev/null || true)"
    if [[ "$tag" == "$PROJECT_TAG" ]]; then ROLE_STATE=ours; else ROLE_STATE=foreign; fi
  elif [[ "$out" == *NoSuchEntity* ]]; then
    ROLE_STATE=none
  else
    die "Could not read IAM role $name: $out"
  fi
}

# refuse_foreign_role NAME -> stop with the reason and the fix.
refuse_foreign_role() {
  die "IAM role $1 exists but is not tagged project=$PROJECT_TAG (or iam:ListRoleTags is denied), so this demo did not create it and will not change or delete it. Set another role_name in config.yaml (or R041_ROLE_NAME)."
}

# account_id: read at runtime, never written to a file.
account_id() {
  aws sts get-caller-identity --query Account --output text 2>/dev/null \
    || die "No AWS credentials. Sign in, or set AWS_PROFILE / 'profile' in config.yaml."
}

masked() { printf '********%s' "${1: -4}"; }

# show_identity ACCOUNT: which profile and principal will act, account masked to its last 4 digits,
# so a user with several profiles can tell the identities apart before confirming.
show_identity() {
  local arn
  arn="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null || true)"
  log "  Profile ${AWS_PROFILE:-(default credential chain)}"
  log "  Caller  ${arn//$1/$(masked "$1")}"
}

confirm() {
  [[ "${YES:-0}" == "1" ]] && return 0
  local ans
  read -r -p "$1 [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was changed."
}

# ergo_access_check: the inference profile list does not show model access, so check the
# foundation model itself. Warns only; turns 1 and 3 run either way.
ergo_access_check() {
  local base="${R041_ERGO_MODEL_ID#*.}" found
  found="$(aws bedrock list-foundation-models --region "$R041_REGION" \
    --query "modelSummaries[?modelId=='${base}'].modelId" --output text 2>/dev/null || true)"
  if [[ "$found" == "$base" ]]; then
    ok "Amazon Bedrock lists $base for this account in $R041_REGION"
  else
    warn "Amazon Bedrock does not list $base for this account in $R041_REGION."
    warn "Confirm the model is enabled in your account before turn 2. See README.md, 'Before you start'."
  fi
}
