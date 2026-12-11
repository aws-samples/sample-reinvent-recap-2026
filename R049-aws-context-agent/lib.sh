#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings for the R049 scripts. Source it; do not execute it. Expects HERE set by the caller.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
export AWS_PAGER=""

use_real_aws() {
  leave_emulator_env
  local profile region
  profile="$(cfg_get profile "")"
  region="$(cfg_get region "${AWS_REGION:-us-west-2}")"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  export AWS_REGION="$region" AWS_DEFAULT_REGION="$region"
}

# confirm_runner YES -> show who will run the model-written SQL and ask first (YES=1 skips the question).
# The agents run with these credentials, so an administrator profile here lets a query reach any table.
confirm_runner() {
  local arn
  arn="$(aws sts get-caller-identity --query Arn --output text)" || die "No AWS credentials. Sign in first."
  info "The agents run model-written SQL as: $(printf '%s' "$arn" | sed -E 's/:[0-9]+:/:<ACCOUNT_ID>:/')"
  warn "Use a read-only role for this (README: Run the agents with a read-only role), not an administrator."
  [[ "${1:-0}" == "1" ]] && return 0
  local ans
  read -r -p "Run the agents with these credentials? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."
}

# py COMMAND -> the demo's Python CLI (boto3 1.44.20 has the AWS Context client; CLI 2.33.6 does not)
py() {
  local cfg=()
  [[ -n "${CONFIG_FILE:-}" ]] && cfg=(--config "$CONFIG_FILE")
  PYTHONPATH="$HERE/src" uv run --quiet --project "$HERE" python -m r049.cli ${cfg[@]+"${cfg[@]}"} "$@"
}
