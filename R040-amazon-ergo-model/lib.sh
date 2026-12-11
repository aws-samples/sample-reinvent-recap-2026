#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared setup for run.sh, verify.sh and teardown.sh. Source it; do not execute it.
# Expects HERE and (optionally) CONFIG_FILE to be set by the caller.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

EMULATOR_PORT="$(cfg_get emulator_port 9297)"
VENV="$(cfg_get venv "$HOME/.cache/sample-reinvent-recap-2026/r040-venv")"; VENV="${VENV/#\~/$HOME}"
export EMULATOR_PORT

# Ownership markers: teardown deletes or stops only what this demo created (a configured venv path can point
# anywhere, and the Emulator port is shared with other demos).
OWNER_DIR="$HOME/.cache/sample-reinvent-recap-2026"
VENV_MARKER=".r040-demo-venv"
export EMULATOR_MARKER="$OWNER_DIR/r040-emulator-$EMULATOR_PORT.started"

# venv_is_ours -> 0 when $VENV exists and ensure_venv created it
venv_is_ours() { [[ -n "$VENV" && -f "$VENV/$VENV_MARKER" && -f "$VENV/pyvenv.cfg" ]]; }

# find_python -> a Python 3.10+ on PATH, or fail
find_python() {
  local c
  for c in python3.13 python3.12 python3.11 python3.10 python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
      command -v "$c"; return 0
    fi
  done
  return 1
}

# ensure_venv -> creates $VENV with boto3 and pytest, and reinstalls when requirements.txt changed.
# The marker holds a copy of the requirements it was installed from, so a re-pin reaches existing venvs.
ensure_venv() {
  if [[ -x "$VENV/bin/python" ]] && cmp -s "$HERE/requirements.txt" "$VENV/$VENV_MARKER" \
    && "$VENV/bin/python" -c 'import boto3, pytest' 2>/dev/null; then return 0; fi
  if [[ -e "$VENV" && -n "$(ls -A "$VENV" 2>/dev/null)" ]] && ! venv_is_ours; then
    die "$VENV exists, is not empty and was not created by this demo. Point 'venv:' in config.yaml at a new path."
  fi
  info "Creating or updating the Python environment in $VENV (first run, or requirements.txt changed)"
  mkdir -p "$(dirname "$VENV")"
  if [[ -x "$VENV/bin/python" ]]; then
    :   # our venv, older requirements: reinstall into it below
  elif PY="$(find_python)"; then
    "$PY" -m venv "$VENV"
  elif command -v uv >/dev/null 2>&1; then
    uv venv --python 3.12 "$VENV" >/dev/null
  else
    die "Python 3.10 or newer is required. Install it, or install uv."
  fi
  if "$VENV/bin/python" -m pip --version >/dev/null 2>&1; then
    "$VENV/bin/python" -m pip install -q -r "$HERE/requirements.txt"
  else
    uv pip install -q --python "$VENV/bin/python" -r "$HERE/requirements.txt"
  fi
  cp "$HERE/requirements.txt" "$VENV/$VENV_MARKER"
}

# agent_args -> prints the agent.py arguments taken from the config (one per line)
agent_args() {
  printf '%s\n' --region "$REGION" --model-id "$MODEL_ID" --price-in "$(cfg_get price_in 1.10)" \
    --price-out "$(cfg_get price_out 3.30)" --max-turns "$(cfg_get max_turns 12)"
}
