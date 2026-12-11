#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R041 run: three turns in one session. Turn 2 alone overrides the model ID.
#
#   ./run.sh                  the three turns (needs ./setup.sh first)
#   ./run.sh --ergo-default   afterwards, also make the turn-2 model ID the harness default, show it, and revert
#
# Exit code is the three-turn result: 0 only if every turn answered and turn 3 said MANGO.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

ERGO_DEFAULT=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ergo-default) ERGO_DEFAULT=1 ;;
    -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac
  shift
done
load_config

ergo_access_check
info "Before: $(admin show)"
set +e
(cd "$HERE" && uv run --quiet python src/switch_model.py)
RESULT=$?
set -e
info "After:  $(admin show)   (the per-call override left the default alone)"

if [[ "$ERGO_DEFAULT" == "1" ]]; then
  # Registered before the switch: a failure or Ctrl-C after it must not leave the turn-2 model ID as the default.
  trap 'admin set-default "$R041_DEFAULT_MODEL_ID" || warn "Revert failed: run ./run.sh --ergo-default again, or set the default model to $R041_DEFAULT_MODEL_ID by hand"' EXIT
  info "Making $R041_ERGO_MODEL_ID the harness default (UpdateHarness model.bedrockModelConfig.modelId)"
  admin set-default "$R041_ERGO_MODEL_ID"
  info "Reverting to $R041_DEFAULT_MODEL_ID"
  admin set-default "$R041_DEFAULT_MODEL_ID"
  trap - EXIT
  info "Now:    $(admin show)"
fi
exit "$RESULT"
