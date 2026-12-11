#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R045 setup: everything the demo needs in your account, in one command.
#
#   ./setup.sh [--profile NAME] [--region NAME] [--config FILE]
#
# Creates (all tagged demo=r045-claude-managed-agents where the service supports tags):
#   * S3 bucket <name_prefix>-<account>-<region> (TLS-only bucket policy) with data/sales.csv under inputs/
#   * CloudFormation stack r045-claude-managed-agents from the AWS tool runner bundle: session role,
#     tool runner role, ECR repository, caller policy, AgentCore Runtime (platform version V2)
#   * the tool runner image (bundle + python3 + matplotlib), built for linux/arm64 and pushed to ECR
# Needs: AWS CLI v2 signed in with an IAM ROLE session, Docker running, python3, unzip.
# Takes about 10 to 15 minutes the first time. Safe to run again.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die_msg="Unknown option '$1'. Try --help."; echo "$die_msg" >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
use_real_aws
require_cmd aws docker python3 unzip
docker info >/dev/null 2>&1 || die "Docker is not running (or not signed in). Start Docker Desktop and retry."
require_role_session

ACCT="$(account_id)"; BUCKET="$(bucket_name)"
info "Account $ACCT, Region $AWS_REGION, bucket $BUCKET, stack $STACK"

# 1. Bucket + input data
case "$(bucket_state "$BUCKET")" in
  none)
    info "Creating bucket"
    if [[ "$AWS_REGION" == "us-east-1" ]]; then aws s3api create-bucket --bucket "$BUCKET" >/dev/null
    else aws s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration "LocationConstraint=$AWS_REGION" >/dev/null; fi
    aws s3api put-bucket-tagging --bucket "$BUCKET" --tagging "TagSet=[{Key=$OWNER_KEY,Value=$OWNER_VALUE}]"
    aws s3api put-public-access-block --bucket "$BUCKET" \
      --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
    aws s3api put-bucket-policy --bucket "$BUCKET" --policy "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"DenyInsecureTransport\",\"Effect\":\"Deny\",\"Principal\":\"*\",\"Action\":\"s3:*\",\"Resource\":[\"arn:aws:s3:::$BUCKET\",\"arn:aws:s3:::$BUCKET/*\"],\"Condition\":{\"Bool\":{\"aws:SecureTransport\":\"false\"}}}]}" ;;
  owned) ;;
  foreign) die "Bucket $BUCKET exists but has no tag $OWNER_KEY=$OWNER_VALUE, so this sample did not create it and will not write to it. Set another bucket_name in config.yaml. If an interrupted setup created it, tag it: aws s3api put-bucket-tagging --bucket $BUCKET --tagging 'TagSet=[{Key=$OWNER_KEY,Value=$OWNER_VALUE}]'" ;;
esac
aws s3 cp "$HERE/data/sales.csv" "s3://$BUCKET/inputs/sales.csv" --only-show-errors
ok "bucket ready, inputs/sales.csv uploaded"

# 2. The AWS bundle (roles, repository, runtime template, Dockerfile pieces)
mkdir -p "$CACHE"
# Verify the zip on every run, the cached copy included, and extract only a zip that matches the pin.
if ! bundle_matches "$CACHE/bundle.zip"; then
  info "Downloading the tool runner bundle"
  python3 -c "import sys,urllib.request as u; u.urlretrieve(sys.argv[1], sys.argv[2])" "$BUNDLE_URL" "$CACHE/bundle.zip.part"
  if ! bundle_matches "$CACHE/bundle.zip.part"; then
    rm -f "$CACHE/bundle.zip.part"
    die "The downloaded bundle does not match bundle_sha256 ($BUNDLE_SHA256). Nothing was extracted or deployed. AWS may have published a new bundle: read its tool-runner/cma-account.yaml, then set bundle_sha256 in config.yaml."
  fi
  mv "$CACHE/bundle.zip.part" "$CACHE/bundle.zip"
fi
rm -rf "$CACHE/bundle"; mkdir -p "$CACHE/bundle"; unzip -oq "$CACHE/bundle.zip" -d "$CACHE/bundle"
B="$CACHE/bundle/tool-runner"
[[ -f "$B/cma-account.yaml" ]] || B="$(dirname "$(find "$CACHE/bundle" -name cma-account.yaml | head -n 1)")"

deploy_stack() { # deploy_stack [ImageUri]
  local over=(S3Bucket="$BUCKET" S3SkillsFolder=inputs)
  [[ -n "${1:-}" ]] && over+=(ImageUri="$1")
  aws cloudformation deploy --stack-name "$STACK" --template-file "$B/cma-account.yaml" \
    --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset \
    --tags "$OWNER_KEY=$OWNER_VALUE" --parameter-overrides "${over[@]}"
}

# 3. Stack, first pass: roles + repository (no runtime yet)
[[ "$(stack_state)" != "foreign" ]] \
  || die "Stack $STACK exists but has no tag $OWNER_KEY=$OWNER_VALUE, so this sample did not create it and will not change it. Set another stack_name in config.yaml."
info "Deploying stack (first pass: roles and repository)"
deploy_stack
REPO="$(stack_output RepositoryUri)"
[[ -n "$REPO" && "$REPO" != "None" ]] || die "Stack has no RepositoryUri output"

# 4. Image: tag is a hash of what goes in, so a rerun with no change pushes nothing
TAG="$(shasum -a 256 "$B/bin/cma-tool-runner-linux-arm64" "$HERE/image/Dockerfile" | shasum -a 256 | cut -c1-12)"
IMAGE="$REPO:$TAG"
if aws ecr describe-images --repository-name "${REPO#*/}" --image-ids imageTag="$TAG" >/dev/null 2>&1; then
  ok "image $TAG already in ECR"
else
  info "Building the tool runner image (linux/arm64)"
  BUILD="$CACHE/build"; rm -rf "$BUILD"; mkdir -p "$BUILD/workspace"
  cp "$HERE/image/Dockerfile" "$BUILD/Dockerfile"
  cp "$B/LICENSE" "$B/NOTICE" "$B/THIRD-PARTY-NOTICES" "$BUILD/"
  cp "$B/bin/cma-tool-runner-linux-arm64" "$BUILD/cma-tool-runner"; chmod 755 "$BUILD/cma-tool-runner"
  python3 -I "$B/image/stage-mountpoint.py" "$BUILD"
  docker buildx version >/dev/null 2>&1 || die "docker buildx is missing (Docker Desktop includes it). Install it and retry."
  docker buildx build --pull --platform linux/arm64 --load -t "cma-tool-runner:$TAG" "$BUILD"
  aws ecr get-login-password | docker login --username AWS --password-stdin "${REPO%%/*}" >/dev/null
  docker tag "cma-tool-runner:$TAG" "$IMAGE"
  docker push "$IMAGE"
  docker logout "${REPO%%/*}" >/dev/null   # do not leave the 12-hour ECR token in the credential store
fi

# 5. Stack, second pass: the AgentCore Runtime on that image
info "Deploying stack (second pass: AgentCore Runtime, a few minutes)"
deploy_stack "$IMAGE"
RUNTIME_ARN="$(stack_output RuntimeArn)"
[[ -n "$RUNTIME_ARN" && "$RUNTIME_ARN" != "None" ]] || die "Stack has no RuntimeArn output"
ok "Runtime ready: $RUNTIME_ARN"
echo "Next: ./run.sh"
