#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Settings shared by setup.sh, run.sh, verify.sh and teardown.sh. Source this file; do not execute it.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PROFILE="$(cfg_get profile "")"
REGION="$(cfg_get region us-west-2)"
AZ="$(cfg_get availabilityZone "${REGION}a")"
VOLUME_GIB="$(cfg_get volumeSizeGiB 8)"
DATA_GIB="$(cfg_get dataGiB 2)"
INSTANCE_TYPE="$(cfg_get instanceType t4g.micro)"
PREFIX="$(cfg_get namePrefix r106)"
SNAP_WAIT="$(cfg_get snapshotWaitMinutes 30)"
export EMULATOR_TELEMETRY=off   # this demo does not use the Emulator; set for consistency

aws_env() {
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
}

# r106 COMMAND -> the Python CLI with the resolved config
r106() {
  (cd "$HERE" && PYTHONPATH="$HERE/src" uv run --quiet python -m r106.cli "$1" \
    --region "$REGION" --az "$AZ" --volume-size "$VOLUME_GIB" --data-gib "$DATA_GIB" \
    --instance-type "$INSTANCE_TYPE" --prefix "$PREFIX" --snapshot-wait "$SNAP_WAIT")
}

# whoami_aws -> "<role or user name> in account <account>", so a wrong profile is easy to spot.
whoami_aws() {
  local arn account
  arn="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null)" \
    || die "No AWS credentials. Sign in (for example aws sso login --profile YOUR_PROFILE) and export AWS_PROFILE."
  account="$(cut -d: -f5 <<<"$arn")"
  printf '%s in account %s' "${arn##*/}" "$account"
}
