#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R049 setup: one command, about 15 to 40 minutes (the graph build dominates). Asks before creating anything.
#   ./setup.sh [--yes]
# Creates: S3 bucket (CSVs + docs/metric_definitions.md), Glue database r049_shop with 2 tables, Athena
# workgroup, 3 IAM roles, a Bedrock managed knowledge base over docs/, 2 AWS Context connections and
# the Agent Context r049-ctx. Turns on Glue auto-discovery if it is off (teardown turns it back off).
# Prints the Agent Context ID when the graph can answer "how is net revenue defined".
# Auto-discovery is an account-wide, per-Region setting; the prompt shows its current mode.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
YES=0
[[ "${1:-}" == "--yes" ]] && YES=1
[[ -f "$HERE/config.yaml" ]] || { cp "$HERE/config.example.yaml" "$HERE/config.yaml"; echo "Wrote config.yaml from config.example.yaml"; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws uv
use_real_aws

info "Prerequisites"
aws sts get-caller-identity --query Arn --output text >/dev/null || die "No AWS credentials. Sign in first."
uv sync --quiet --project "$HERE"
py expected

discovery="$(py discovery)"
warn "Glue auto-discovery for the whole account in $AWS_REGION is now $discovery. Setup sets it to OPTED_IN"
warn "and teardown restores $discovery (it reads the old mode from .r049-state/state.json; keep that file)."
if [[ "$YES" != "1" ]]; then
  read -r -p "Create the r049 resources in $AWS_REGION and set account-wide Glue auto-discovery to OPTED_IN (about USD 0.25 to 1 per run; teardown removes them)? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."
fi
py up
ok "Setup done. Next: ./run.sh"
