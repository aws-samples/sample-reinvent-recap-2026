#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything R049 created, in reverse order, then prove it is gone. Idempotent.
#   ./teardown.sh [--yes]
# Agent Context -> connections -> knowledge base + data source -> IAM roles -> Athena workgroup ->
# Glue tables + database -> S3 objects + bucket -> Glue auto-discovery back to its old mode -> sweep.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
YES=0
[[ "${1:-}" == "--yes" ]] && YES=1
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd uv
use_real_aws
if [[ "$YES" != "1" ]]; then
  read -r -p "Delete the r049 Agent Context, connections, knowledge base, roles, Glue tables and bucket in $AWS_REGION? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."
fi
info "Delete"
py down
info "Sweep: not-found proof per resource type"
if py leftovers; then ok "Nothing left."; else die "Something is left; see LEFT lines above."; fi
