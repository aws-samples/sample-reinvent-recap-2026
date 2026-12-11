#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The Verification check.
#
#   ./verify.sh              after ./run.sh: FINISHED, row count = Parquet file rows, elapsed time
#   ./verify.sh --teardown   after ./teardown.sh: no r036 stack left
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
require_cmd aws uv

if [[ "${1:-}" == "--teardown" ]]; then
  aws_env
  LEFT="$(aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE \
    CREATE_IN_PROGRESS DELETE_IN_PROGRESS DELETE_FAILED ROLLBACK_COMPLETE UPDATE_ROLLBACK_COMPLETE \
    --query "StackSummaries[?starts_with(StackName, '$PREFIX-')].StackName" --output text)"
  if [[ -z "$LEFT" ]]; then ok "no $PREFIX-* stack in $REGION"; else die "stacks left: $LEFT"; fi
  exit 0
fi

[[ -f "$PARQUET" ]] || die "No $PARQUET: run ./setup.sh and ./run.sh first."
tq check --out-dir "$OUT" --parquet "$PARQUET"
