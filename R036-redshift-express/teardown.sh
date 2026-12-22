#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything the demo created, then prove it is gone.
#
#   ./teardown.sh          asks before deleting
#   ./teardown.sh --yes    no question (--all --yes does the same, for scripts)
#
# Deletes: stack r036-baseline (namespace + workgroup), the objects in both buckets, stack r036-data
# (data bucket, access-log bucket, Glue database and table), and out/. The express activation has no delete call and no
# idle cost, so it stays (see README).
set -euo pipefail
YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|--all) YES=1 ;;   # --all --yes: full cleanup with no prompt, for scripts
    --check) echo "This teardown has no read-only --check mode. Nothing was deleted." >&2; exit 2 ;;
    -h|--help) sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Nothing was deleted. Try --help." >&2; exit 2 ;;
  esac; shift
done
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
require_cmd aws uv
aws_env
# Ownership first, before any prompt or delete: a stack of the same name that is not tagged
# demo=$PREFIX is not this sample's, and neither are its buckets.
assert_stack_ours "$BASELINE_STACK"; assert_stack_ours "$DATA_STACK"

if [[ "$YES" != "1" ]]; then
  read -r -p "Delete stacks $BASELINE_STACK and $DATA_STACK and their data in $REGION? (may install the CDK CLI $CDK_CLI_VERSION into $CDK_CLI_DIR) [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing deleted."
fi
ensure_cdk

# The baseline stack exists only after a classic run. Without it there is nothing to destroy and no
# need for the default VPC lookup, which fails in an account that has no default VPC.
if stack_exists "$BASELINE_STACK"; then
  lookup_network
  info "Destroying $BASELINE_STACK"; cdk_run destroy "$BASELINE_STACK" --force >&2
else
  log "    no stack $BASELINE_STACK in $REGION, skipping it"
fi
# Bucket names come from the owned stack's outputs, never from out/state.env, so a stale or edited
# state file cannot point the emptying at a bucket this sample does not own.
BUCKET="$(stack_output "$DATA_STACK" BucketName 2>/dev/null || true)"
LOG_BUCKET="$(stack_output "$DATA_STACK" AccessLogBucketName 2>/dev/null || true)"
empty_bucket() { # empty_bucket NAME: no-op when the name is empty or the bucket is gone
  if [[ -n "$1" && "$1" != "None" ]] && aws s3api head-bucket --bucket "$1" >/dev/null 2>&1; then
    info "Emptying s3://$1"; aws s3 rm --only-show-errors --recursive "s3://$1"
  fi
}
# Stop access logging first, so no new log objects are written while the buckets are emptied.
if [[ -n "$BUCKET" && "$BUCKET" != "None" ]] && aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
  aws s3api put-bucket-logging --bucket "$BUCKET" --bucket-logging-status '{}'
fi
empty_bucket "$BUCKET"; empty_bucket "$LOG_BUCKET"
info "Destroying $DATA_STACK"
if ! cdk_run destroy "$DATA_STACK" --force >&2; then
  # A late access-log delivery can land after the empty; empty again and retry once.
  empty_bucket "$LOG_BUCKET"; cdk_run destroy "$DATA_STACK" --force >&2
fi
rm -rf "$OUT" "$HERE/.cdk.out"

info "Leftover check"
FAIL=0
gone() { if "$@" >/dev/null 2>&1; then printf 'LEFT  %s\n' "$*"; FAIL=1; else printf 'GONE  %s\n' "$*"; fi; }
gone aws cloudformation describe-stacks --stack-name "$BASELINE_STACK"
gone aws cloudformation describe-stacks --stack-name "$DATA_STACK"
gone aws redshift-serverless get-workgroup --workgroup-name "$WORKGROUP"
gone aws redshift-serverless get-namespace --namespace-name "$NAMESPACE"
gone aws glue get-table --database-name "$GLUE_DB" --name "$GLUE_TABLE"
gone aws glue get-database --name "$GLUE_DB"
[[ -n "$BUCKET" && "$BUCKET" != "None" ]] && gone aws s3api head-bucket --bucket "$BUCKET"
[[ -n "$LOG_BUCKET" && "$LOG_BUCKET" != "None" ]] && gone aws s3api head-bucket --bucket "$LOG_BUCKET"

# The sweep is account-wide and report-only: it deletes nothing, and a LEFT line can be a resource
# with an $PREFIX- name that someone else made. Check such a line before you remove anything by hand.
sweep() { # sweep LABEL OUTPUT
  if [[ -z "$2" || "$2" == "None" ]]; then printf 'NONE  %s\n' "$1"; else printf 'LEFT  %s: %s\n' "$1" "$2"; FAIL=1; fi
}
sweep "redshift-serverless workgroups named $PREFIX-*" "$(aws redshift-serverless list-workgroups \
  --query "workgroups[?starts_with(workgroupName, '$PREFIX-')].workgroupName" --output text)"
sweep "redshift-serverless namespaces named $PREFIX-*" "$(aws redshift-serverless list-namespaces \
  --query "namespaces[?starts_with(namespaceName, '$PREFIX-')].namespaceName" --output text)"
sweep "redshift-serverless snapshots of $NAMESPACE" "$(aws redshift-serverless list-snapshots \
  --namespace-name "$NAMESPACE" --query 'snapshots[].snapshotName' --output text 2>/dev/null || true)"
sweep "S3 buckets named $PREFIX-*" "$(aws s3api list-buckets \
  --query "Buckets[?starts_with(Name, '$PREFIX-')].Name" --output text)"
sweep "Glue databases named ${PREFIX}_*" "$(aws glue get-databases \
  --query "DatabaseList[?starts_with(Name, '${PREFIX}_')].Name" --output text)"
sweep "Secrets Manager secrets containing $NAMESPACE (the admin secret Redshift managed)" "$(aws secretsmanager \
  list-secrets --include-planned-deletion --query "SecretList[?contains(Name, '$NAMESPACE')].Name" --output text)"
sweep "IAM roles named $PREFIX-*" "$(aws iam list-roles \
  --query "Roles[?starts_with(RoleName, '$PREFIX-')].RoleName" --output text)"
sweep "CloudFormation stacks named $PREFIX-*" "$(aws cloudformation list-stacks \
  --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE CREATE_IN_PROGRESS DELETE_IN_PROGRESS DELETE_FAILED ROLLBACK_COMPLETE \
  --query "StackSummaries[?starts_with(StackName, '$PREFIX-')].StackName" --output text)"
[[ "$FAIL" == 0 ]] && ok "nothing left" || die "something is left; see LEFT lines above"
