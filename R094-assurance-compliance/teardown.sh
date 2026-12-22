#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything R094 created, in reverse order. Idempotent; safe to run twice.
#   ./teardown.sh [--yes]   (--all --yes does the same, for scripts)
# Assurance framework -> project -> environment -> CDK stack -> service-linked role (only if the demo
# created it and no environment is left) -> sweep that proves nothing is left.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|--all) YES=1 ;;   # --all --yes: full cleanup with no prompt, for scripts
    --check) echo "This teardown has no read-only --check mode. Nothing was deleted." >&2; exit 2 ;;
    -h|--help) sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Nothing was deleted. Try --help." >&2; exit 2 ;;
  esac; shift
done
require_cmd aws uv node
aws_env
if [[ "$YES" != "1" ]]; then
  read -r -p "Delete Assurance environment $ENV_NAME (with its project, framework, assessments, evidence) and stack $STACK? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."
fi

info "1. AWS Assurance: disable + delete framework, delete project, delete environment"
r094 down

info "2. CDK stack $STACK"
if [[ -n "$(stack_status)" ]]; then
  require_stack_owned_or_absent
  # The bucket is the VPC flow log destination; empty it so the stack can delete it.
  BUCKET="$(aws cloudformation describe-stacks --stack-name "$STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='BucketName'].OutputValue" --output text 2>/dev/null || true)"
  if [[ -n "$BUCKET" && "$BUCKET" != "None" ]]; then
    aws s3 rm --only-show-errors --recursive "s3://$BUCKET"
  fi
  ensure_cdk
  (cd "$HERE/cdk" && cdk destroy "$STACK" --force >&2)
fi

info "3. Service-linked role AWSServiceRoleForAssurance"
r094 slr-down || warn "Service-linked role kept; see the line above."

info "4. Sweep for anything left"
FAIL=0
check_empty() { if [[ -z "$2" || "$2" == "None" ]]; then log "   none: $1"; else warn "LEFT: $1: $2"; FAIL=1; fi; }
check_empty "CloudFormation stack $STACK" "$(stack_status)"
check_empty "S3 buckets $STACK-*" "$(aws s3api list-buckets --prefix "$STACK" --query 'Buckets[].Name' --output text)"
check_empty "security group $PREFIX-open-sg" "$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$PREFIX-open-sg" --query 'SecurityGroups[].GroupId' --output text)"
check_empty "VPC Name=$PREFIX-vpc" "$(aws ec2 describe-vpcs --filters "Name=tag:Name,Values=$PREFIX-vpc" --query 'Vpcs[].VpcId' --output text)"
check_empty "SNS topics $PREFIX-alerts" "$(aws sns list-topics --query "Topics[?ends_with(TopicArn, ':$PREFIX-alerts')].TopicArn" --output text)"
check_empty "IAM roles $PREFIX-*" "$(aws iam list-roles --query "Roles[?starts_with(RoleName,'$PREFIX-')].RoleName" --output text)"
log "   none created: log groups (the stack has no Lambda or custom resource; Assurance writes none)"
if r094 leftovers; then :; else FAIL=1; fi
rm -f "$OUTPUTS"
if [[ "$FAIL" == "0" ]]; then
  # A stale slr_existed_before=false would let a later run delete a role someone else created.
  rm -f "$STATE_DIR/state.json"
  ok "Nothing left."
else
  die "Something is left; see LEFT lines above. Run ./teardown.sh again in a few minutes."
fi
