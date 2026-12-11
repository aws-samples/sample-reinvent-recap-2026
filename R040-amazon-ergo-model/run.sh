#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R040 Amazon Ergo on Amazon Bedrock: fix a failing test with the Converse API and tools.
#
#   ./run.sh --real-aws     the demo: Ergo (us.amazon.ergo-1.0) fixes a failing test through Converse tool use
#   ./run.sh --local        offline rehearsal: a scripted client plays the fix, no AWS and no model
#   ./run.sh --emulator     wiring check on AWS Emulator: Converse + toolConfig + toolResult round trip
#                           (the Emulator has no Ergo and returns canned output, so the fix is not expected)
#
# Options: --profile NAME, --region NAME, --model ID, --config FILE, --keep (Emulator: leave it running),
#          --allow-unsandboxed (non-macOS: run model-written code with no OS sandbox; disposable machines only),
#          --yes (real AWS: do not ask before calling the model)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; UNSANDBOXED=0; KEEP=0; YES=0; CONFIG_FILE=""; PROFILE_FLAG=""; REGION_FLAG=""; MODEL_FLAG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --real-aws) MODE=real ;;
    --local) MODE=local ;;
    --emulator) MODE=emulator ;;
    --keep) KEEP=1 ;;
    --allow-unsandboxed) UNSANDBOXED=1 ;;
    --yes) YES=1 ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --model) MODEL_FLAG="${2:?}"; shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"

REGION="${REGION_FLAG:-$(cfg_get region us-east-1)}"
MODEL_ID="${MODEL_FLAG:-$(cfg_get model_id us.amazon.ergo-1.0)}"
PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"
ARGS=()
while IFS= read -r line; do ARGS+=("$line"); done < <(agent_args)
if [[ "$UNSANDBOXED" == "1" ]]; then ARGS+=(--allow-unsandboxed); fi

ensure_venv
PY="$VENV/bin/python"

if [[ "$MODE" == "local" ]]; then
  info "Offline rehearsal: a scripted client plays a correct fix (no AWS, no model, no cost)"
  exec "$PY" "$HERE/src/agent.py" --stub
fi

if [[ "$MODE" == "emulator" ]]; then
  require_cmd docker curl
  STARTED=0
  emulator_healthy "$EMULATOR_PORT" || STARTED=1
  cleanup() {
    [[ "$KEEP" == "1" ]] && return 0
    [[ "$STARTED" == "1" ]] && "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true
  }
  trap cleanup EXIT
  if [[ "$STARTED" == "1" ]]; then
    "$HERE/../_shared/emulator/start-emulator.sh" "$EMULATOR_PORT"
    # --keep leaves it running: record that this demo started it, so teardown.sh may stop it later.
    if [[ "$KEEP" == "1" ]]; then mkdir -p "$OWNER_DIR"; : > "$EMULATOR_MARKER"; fi
  fi
  # shellcheck disable=SC1091
  source "$HERE/../_shared/emulator/emulator-env.sh" "$EMULATOR_PORT"
  EMU_MODEL="${MODEL_FLAG:-$(cfg_get emulator_model_id us.amazon.nova-2-lite-v1:0)}"
  info "Emulator on port $EMULATOR_PORT. Converse with the same toolConfig the real run uses, model $EMU_MODEL"
  WIRING_EXTRA=(); if [[ "$UNSANDBOXED" == "1" ]]; then WIRING_EXTRA=(--allow-unsandboxed); fi
  "$PY" "$HERE/src/agent.py" --wiring --model-id "$EMU_MODEL" --max-turns 4 ${WIRING_EXTRA[@]+"${WIRING_EXTRA[@]}"}
  ok "Wiring verified. Run ./run.sh --real-aws for the real model."
  exit 0
fi

# ---- real AWS
require_cmd aws
leave_emulator_env
if [[ -n "$PROFILE" ]]; then export AWS_PROFILE="$PROFILE"; fi
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
info "Checking your AWS sign-in"
IDENTITY="$(aws sts get-caller-identity --query Arn --output text 2>&1)" \
  || die "No usable AWS sign-in. Run 'aws sso login' (or set a profile) and retry.
$IDENTITY"
log "  Signed in as: $IDENTITY"
if ! aws bedrock list-inference-profiles --region "$REGION" --query "inferenceProfileSummaries[].inferenceProfileId" --output text 2>/dev/null | tr '\t' '\n' | grep -qx "$MODEL_ID"; then
  warn "'$MODEL_ID' is not in your inference profile list for $REGION. The run will show the Converse error."
fi
if [[ "$YES" != 1 ]]; then
  log "  This calls $MODEL_ID in $REGION (up to $(cfg_get max_turns 12) model calls); it creates no AWS resources."
  read -r -p "Continue? [y/N] " a || a=""
  [[ "$a" == y || "$a" == Y ]] || die "Stopped. No model was called. Pass --yes to skip this question."
fi
exec "$PY" "$HERE/src/agent.py" ${ARGS[@]+"${ARGS[@]}"}
