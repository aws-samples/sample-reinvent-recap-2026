#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R040 Amazon Ergo on Amazon Bedrock: an open-weight coding model fixes a failing test.
#
#   ./run.sh                 real AWS (default). Calls Converse; creates no AWS resources.
#   ./run.sh --emulator      wiring-only dry run against a local AWS Emulator. No account, no cost,
#                            no real model: it proves the request/tool loop, not the fix.
#
# Options:
#   --config FILE   use a config file (default: ./config.yaml if it exists)
#   --profile NAME  AWS profile (real AWS only)
#   --region NAME   Region (real AWS only; default us-west-2)
#   --yes           skip the confirmation prompt
#   --keep          --emulator: leave the Emulator running afterwards
#   --allow-unsandboxed  run model-written code without macOS sandbox-exec. Only inside a
#                   disposable VM or container whose credentials can call Bedrock and nothing else
#   -h, --help
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

EMU=0; YES=0; KEEP=0; UNSANDBOXED=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) EMU=1 ;;
    --yes) YES=1 ;;
    --keep) KEEP=1 ;;
    --allow-unsandboxed) UNSANDBOXED=1 ;;
    --config) CONFIG_FILE="${2:?--config needs a file}"; shift ;;
    --profile) PROFILE_FLAG="${2:?--profile needs a name}"; shift ;;
    --region) REGION_FLAG="${2:?--region needs a name}"; shift ;;
    -h|--help) sed -n '4,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac
  shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
require_cmd uv

AGENT_ARGS=()
[[ -n "$CONFIG_FILE" ]] && AGENT_ARGS+=(--config "$CONFIG_FILE")
[[ "$UNSANDBOXED" == "1" ]] && AGENT_ARGS+=(--allow-unsandboxed)

info "Syncing the Python environment (uv)"
( cd "$HERE" && uv sync --locked --quiet )

# ------------------------------------------------------------------ Emulator mode
if [[ "$EMU" == "1" ]]; then
  PORT="${EMULATOR_PORT:-9297}"
  export EMULATOR_PORT="$PORT"
  STARTED=0
  KEPT_MARKER="$HERE/.emulator-kept-$PORT"   # teardown.sh stops only an Emulator this demo kept
  cleanup() {
    if [[ "$STARTED" == "1" && "$KEEP" != "1" ]]; then
      info "Stopping the Emulator"
      "$SHARED/emulator/stop-emulator.sh" "$PORT" || true
    elif [[ "$STARTED" == "1" ]]; then
      : > "$KEPT_MARKER"
    fi
  }
  trap cleanup EXIT
  if emulator_healthy "$PORT"; then
    info "Using the Emulator that is already running on port $PORT"
  else
    "$SHARED/emulator/start-emulator.sh" "$PORT"
    STARTED=1
  fi
  # shellcheck source=../_shared/emulator/emulator-env.sh
  source "$SHARED/emulator/emulator-env.sh" "$PORT"   # endpoint, CA bundle, Emulator creds; real creds unset
  unset MODEL_ID
  ( cd "$HERE" && uv run --quiet python src/agent.py --emulator ${AGENT_ARGS[@]+"${AGENT_ARGS[@]}"} )
  exit $?
fi

# ------------------------------------------------------------------ real AWS mode
require_cmd aws
PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"
if [[ -n "$REGION_FLAG" ]]; then export AWS_REGION="$REGION_FLAG"; fi
REGION="${AWS_REGION:-$(cfg_get region us-west-2)}"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
leave_emulator_env
unset AWS_ENDPOINT_URL AWS_CA_BUNDLE
[[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
MODEL="${MODEL_ID:-$(cfg_get model_id us.amazon.ergo-1.0)}"
MODEL_SOURCE="config or default"
[[ -n "${MODEL_ID:-}" ]] && MODEL_SOURCE="MODEL_ID in your environment, overrides config.yaml"

info "Checking which AWS account these credentials belong to"
ARN="$(aws sts get-caller-identity --query Arn --output text 2>&1)" \
  || die "Could not get credentials. Sign in first (for example 'aws sso login --profile YOUR_PROFILE'), or pass --profile.
$ARN"
log "  Identity: $(printf '%s' "$ARN" | sed -E 's/[0-9]{8}([0-9]{4})/********\1/g')"
log "  Region:   $REGION"
log "  Model:    $MODEL  ($MODEL_SOURCE)"
log "  This calls bedrock-runtime Converse up to 12 times per model. It creates no AWS resources."
log "  Typical cost: a few US cents. Ceiling: about US\$0.50 per model (12 turns x 8,192 output tokens)."
if [[ "$YES" != "1" ]]; then
  read -r -p "Continue? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was called."
fi

( cd "$HERE" && uv run --quiet python src/agent.py ${AGENT_ARGS[@]+"${AGENT_ARGS[@]}"} )
