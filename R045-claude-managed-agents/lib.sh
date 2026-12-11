#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings for the R045 scripts. Source it; do not execute it. Expects HERE to be set.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r045-cma)"
STACK="$(cfg_get stack_name r045-claude-managed-agents)"
MODEL_ID="$(cfg_get model_id us.anthropic.claude-haiku-5-5)"
BUNDLE_URL="$(cfg_get bundle_url https://docs.aws.amazon.com/bedrock/latest/userguide/samples/claude-managed-agents-tool-runner.zip)"
[[ "$BUNDLE_URL" == https://* ]] || die "bundle_url must start with https://"
# SHA-256 of the AWS tool runner bundle this sample was reviewed against (downloaded 2026-12-09). setup.sh
# extracts and deploys nothing that does not match it: the bundle holds an IAM template deployed with
# CAPABILITY_NAMED_IAM and binaries that run in your account. To move to a newer bundle, read its
# tool-runner/cma-account.yaml first, then set bundle_sha256 in config.yaml (and bundle_url if it moved).
BUNDLE_SHA256="$(cfg_get bundle_sha256 d39a0b0e131fbfd42c5bcba853f7bbe4e66d6f488a2b18774ae4f4e6ab2fcb97)"
[[ "$BUNDLE_SHA256" =~ ^[0-9a-f]{64}$ ]] || die "bundle_sha256 must be 64 lowercase hex characters"
CACHE="$HOME/.cache/sample-reinvent-recap-2026/R045"   # bundle + image build: outside the repo
SESSION_ROLE="ClaudeManagedAgentsSessionRole"          # fixed by the bundle's template
# Ownership tag: setup puts it on the bucket and the stack it creates. Setup and teardown touch only
# a bucket or stack that carries it, so a name collision or a copied config can never reach a resource
# this sample did not create. The value is unique to this demo, so another demo's tagged resource never
# passes the gate. OWNER_LEGACY_VALUE is the value older versions of setup.sh wrote; it is read, never
# written, and only on r045-* names, so an earlier deployment can still be torn down.
OWNER_KEY="demo"; OWNER_VALUE="r045-claude-managed-agents"; OWNER_LEGACY_VALUE="reinvent-2026-recap"
export AWS_PAGER=""

# Preview Regions from the docs (14). The script refuses anything else.
PREVIEW_REGIONS="us-east-1 us-east-2 us-west-2 ca-central-1 sa-east-1 eu-central-1 eu-west-1 eu-west-2 eu-north-1 ap-south-1 ap-northeast-2 ap-southeast-1 ap-southeast-2 ap-northeast-1"

use_real_aws() {
  leave_emulator_env
  local profile region
  profile="${PROFILE_FLAG:-$(cfg_get profile "")}"
  region="${REGION_FLAG:-$(cfg_get region us-east-1)}"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  export AWS_REGION="$region" AWS_DEFAULT_REGION="$region"
  case " $PREVIEW_REGIONS " in *" $region "*) ;; *) die "Region $region is not one of the preview Regions: $PREVIEW_REGIONS" ;; esac
  # Docker Desktop's CLI is not always on PATH.
  command -v docker >/dev/null 2>&1 || PATH="$PATH:/Applications/Docker.app/Contents/Resources/bin"
  export PATH
}

account_id() { aws sts get-caller-identity --query Account --output text; }

# The API refuses IAM users and root. An SSO or assumed-role session is a role session.
require_role_session() {
  local arn
  arn="$(aws sts get-caller-identity --query Arn --output text)"
  case "$arn" in
    *:assumed-role/*) ;;
    *) die "Claude Managed Agents only accepts IAM ROLE credentials (IAM Identity Center / assumed role). You are signed in as a user or root." ;;
  esac
}

bucket_name() {
  local b
  b="$(cfg_get bucket_name "")"
  if [[ -n "$b" ]]; then printf '%s' "$b"; else printf '%s-%s-%s' "$PREFIX" "$(account_id)" "${AWS_REGION}"; fi
}

stack_output() { # stack_output KEY
  aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text 2>/dev/null || true
}

# bundle_matches FILE: exit 0 only when FILE exists and its SHA-256 is the pinned BUNDLE_SHA256.
bundle_matches() {
  [[ -f "$1" ]] || return 1
  [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$BUNDLE_SHA256" ]]
}

# owner_filter NAME -> JMESPath filter for the ownership tag values accepted on a resource named NAME
owner_filter() {
  local f="Key=='$OWNER_KEY' && (Value=='$OWNER_VALUE'"
  [[ "$1" == r045-* ]] && f+=" || Value=='$OWNER_LEGACY_VALUE'"
  printf '%s)' "$f"
}

# bucket_state BUCKET -> none | owned | foreign   (owned = it carries the ownership tag)
bucket_state() {
  aws s3api head-bucket --bucket "$1" >/dev/null 2>&1 || { echo none; return 0; }
  local n
  n="$(aws s3api get-bucket-tagging --bucket "$1" \
    --query "length(TagSet[?$(owner_filter "$1")])" --output text 2>/dev/null || echo 0)"
  if [[ "$n" == "1" ]]; then echo owned; else echo foreign; fi
}

# stack_state -> none | owned | foreign   (owned = the stack carries the ownership tag)
stack_state() {
  local n
  n="$(aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "length(Stacks[0].Tags[?$(owner_filter "$STACK")])" --output text 2>/dev/null)" \
    || { echo none; return 0; }
  if [[ "$n" == "1" ]]; then echo owned; else echo foreign; fi
}

session_role_arn() { printf 'arn:aws:iam::%s:role/%s' "$(account_id)" "$SESSION_ROLE"; }
