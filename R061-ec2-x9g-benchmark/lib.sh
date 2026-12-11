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
REGION="$(cfg_get region "${AWS_REGION:-us-west-2}")"   # config.yaml, then AWS_REGION, then us-west-2
AZ="$(cfg_get availabilityZone auto)"
NEW_TYPE="$(cfg_get newType x9g.medium)"
OLD_TYPE="$(cfg_get oldType x8g.medium)"
PREFIX="$(cfg_get namePrefix r061)"
ELEMENTS="$(cfg_get streamElements 100000000)"
LIFETIME="$(cfg_get maxLifetimeMinutes 60)"
export EMULATOR_TELEMETRY=off   # this demo does not use the Emulator; set for consistency

aws_env() {
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
}

# r061 COMMAND -> the Python CLI with the resolved config
r061() {
  (cd "$HERE" && PYTHONPATH="$HERE/src" uv run --quiet python -m r061.cli "$1" \
    --region "$REGION" --az "$AZ" --new-type "$NEW_TYPE" --old-type "$OLD_TYPE" \
    --prefix "$PREFIX" --elements "$ELEMENTS" --max-lifetime "$LIFETIME")
}

whoami_aws() {
  local arn
  arn="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null)" \
    || die "No AWS credentials. Sign in (for example aws sso login --profile YOUR_PROFILE) and export AWS_PROFILE."
  printf '%s' "${arn##*/}"
}
