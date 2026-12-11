#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R167 AWS Emulator: a local AWS you can reset, isolate and run in CI.
#
#   ./run.sh                 Emulator mode (default). No AWS account needed.
#   ./run.sh --real-aws      Run the same code against your own AWS account (asks first).
#
# Options:
#   --config FILE   use a config file (default: ./config.yaml if it exists)
#   --profile NAME  AWS profile for --real-aws
#   --region NAME   Region for --real-aws
#   --yes           skip the confirmation prompt in --real-aws mode
#   --quick         Emulator mode: only run the smoke test (skip isolation and the 501 probe)
#   --keep          leave the Emulator running afterwards
#   -h, --help
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

REAL=0; YES=0; QUICK=0; KEEP=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --real-aws) REAL=1 ;;
    --yes) YES=1 ;;
    --quick) QUICK=1 ;;
    --keep) KEEP=1 ;;
    --config) CONFIG_FILE="${2:?--config needs a file}"; shift ;;
    --profile) PROFILE_FLAG="${2:?--profile needs a name}"; shift ;;
    --region) REGION_FLAG="${2:?--region needs a name}"; shift ;;
    -h|--help) sed -n '4,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac
  shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PORT="$(cfg_port port 9297)"
PREFIX="$(cfg_prefix)"
require_cmd node npm

build_app() {
  info "Building the smoke test app"
  ( cd "$HERE/app"
    # Install exactly what package-lock.json pins, without install scripts. If the lockfile does not
    # match package.json, stop here instead of resolving fresh versions.
    if [[ ! -d node_modules ]]; then
      npm ci --ignore-scripts --no-audit --no-fund >/dev/null || die "npm ci failed (see the npm error above). package-lock.json may not match package.json."
    fi
    npm run build --silent )
}

# ------------------------------------------------------------------ real AWS mode
if [[ "$REAL" == "1" ]]; then
  require_cmd aws
  PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"
  REGION="${REGION_FLAG:-$(cfg_get region us-east-1)}"
  EXPECTED="$(cfg_expected_account)"
  r167_leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
  info "Checking which AWS account these credentials belong to"
  IDENTITY="$(aws sts get-caller-identity --query '[Account,Arn]' --output text 2>&1)" \
    || die "Could not get credentials. Sign in first (for example 'aws sso login --profile <name>'), or pass --profile."$'\n'"$IDENTITY"
  log "  Account / identity: $IDENTITY"
  log "  Region:             $REGION"
  if [[ -n "$EXPECTED" && "${IDENTITY%%[[:space:]]*}" != "$EXPECTED" ]]; then
    die "These credentials are for account ${IDENTITY%%[[:space:]]*}, but config expected_account is $EXPECTED. Nothing was created."
  fi
  log "  This creates and then deletes one S3 bucket, one DynamoDB table and one SQS queue named ${PREFIX}-*."
  log "  Expected cost for one run: well under US\$0.01. See README for the permissions it needs."
  if [[ "$YES" != "1" ]]; then
    read -r -p "Continue in this account? [y/N] " ans
    [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was created."
  fi
  build_app
  ( cd "$HERE/app" && node dist/smoke.js --mode real --prefix "$PREFIX" )
  exit $?
fi

# ------------------------------------------------------------------ Emulator mode
export EMULATOR_PORT="$PORT"
STARTED=0
cleanup() {
  if [[ "$STARTED" == "1" && "$KEEP" != "1" ]]; then
    info "Stopping the Emulator (this deletes everything it held)"
    "$SHARED/emulator/stop-emulator.sh" "$PORT" || true
  fi
}
trap cleanup EXIT

build_app

if emulator_healthy "$PORT"; then
  info "Using the Emulator that is already running on port $PORT"
else
  "$SHARED/emulator/start-emulator.sh" "$PORT"
  STARTED=1
fi

info "Pointing this shell at the Emulator"
# shellcheck source=../_shared/emulator/emulator-env.sh
source "$SHARED/emulator/emulator-env.sh" "$PORT"
if command -v aws >/dev/null 2>&1; then
  log "  aws sts get-caller-identity -> $(aws sts get-caller-identity --query Arn --output text 2>&1 || true)"
fi

info "Running the S3, DynamoDB, SQS and STS smoke test"
( cd "$HERE/app" && node dist/smoke.js --mode emulator --prefix "$PREFIX" )

if [[ "$QUICK" != "1" ]]; then
  info "Showing that two Emulators keep separate state"
  "$HERE/isolate.sh"
  info "Looking for an operation the Emulator does not implement yet"
  "$HERE/unsupported.sh" || true
fi

if [[ "$STARTED" == "1" && "$KEEP" != "1" ]]; then
  info "Stopping the Emulator and checking that its state is gone"
  "$SHARED/emulator/stop-emulator.sh" "$PORT"
  STARTED=0
  if emulator_healthy "$PORT"; then die "The Emulator is still answering on port $PORT."; fi
  if emulator_files_present "$PORT"; then
    warn "The Emulator's files are still in $(emulator_state_dir "$PORT"). The next start on this port replaces them."
  else
    ok "Emulator stopped, port closed, its credentials and certificate deleted. Everything it held is gone."
  fi
fi
