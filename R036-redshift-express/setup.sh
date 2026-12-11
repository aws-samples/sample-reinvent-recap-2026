#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# One-time setup (about 2 minutes): Parquet file, private bucket + Glue table (stack r036-data),
# and the one-time express activation for this Region.
#
#   ./setup.sh          asks before creating anything
#   ./setup.sh --yes    no question
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
require_cmd aws uv
aws_env
assert_stack_ours "$DATA_STACK"

ARN="$(aws sts get-caller-identity --query Arn --output text)"
if [[ "${1:-}" != "--yes" ]]; then
  log "This creates, in $REGION as ${ARN##*/}:"
  log "    stack $DATA_STACK: a private S3 bucket (block public access on) and Glue table $GLUE_DB.$GLUE_TABLE"
  log "    and activates Redshift Serverless express configuration in $REGION (free, one time, no resource)"
  log "    and, on this machine, installs the AWS CDK CLI $CDK_CLI_VERSION into $CDK_CLI_DIR if it is not there"
  read -r -p "Continue? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing created."
fi
ensure_cdk

info "Generating $ROWS monster contracts as Parquet"
py src/make_parquet.py write "$PARQUET" "$ROWS"
save_state EXPECTED_ROWS "$(py src/make_parquet.py count "$PARQUET")"

info "Deploying $DATA_STACK (bucket + Glue database and table)"
# --require-approval never is safe only while the stacks create no IAM role or security group
# (tests/test_stacks.py checks this). A copy that adds either should drop the flag.
cdk_run deploy "$DATA_STACK" --exclusively --require-approval never >&2
BUCKET="$(stack_output "$DATA_STACK" BucketName)"
save_state BUCKET "$BUCKET"
aws s3 cp --only-show-errors "$PARQUET" "s3://$BUCKET/contracts/contracts.parquet"
ok "uploaded to s3://$BUCKET/contracts/"

info "Activating express in $REGION (GetExpressConfiguration; the first call activates it)"
tq activate --region "$REGION"
ok "setup done. Next: ./run.sh"
