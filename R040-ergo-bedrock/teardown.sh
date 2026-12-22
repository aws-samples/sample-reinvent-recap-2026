#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove what this demo can leave on your machine. It creates no AWS resources, so there is
# nothing to delete in your account.
#
#   ./teardown.sh            stop an Emulator left running by './run.sh --emulator --keep' (only
#                            that one) and delete leftover sandbox copies (r040-* folders it marked)
#   ./teardown.sh --venv     also delete the demo's .venv
#   ./teardown.sh --all      same as --venv (--yes is accepted; this script never prompts)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

VENV=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --venv|--all) VENV=1 ;;
    --yes) ;;
    --check) die "This teardown has no read-only --check mode. Nothing was deleted." ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'." ;;
  esac
  shift
done

PORT="${EMULATOR_PORT:-9297}"
# Other demos share the Emulator, and stopping it drops its state: stop it only if
# './run.sh --emulator --keep' started it and left this marker.
KEPT_MARKER="$HERE/.emulator-kept-$PORT"
if [[ -f "$KEPT_MARKER" ]]; then
  info "Stopping the Emulator on port $PORT (left running by './run.sh --emulator --keep')"
  "$SHARED/emulator/stop-emulator.sh" "$PORT"
  rm -f -- "$KEPT_MARKER"
else
  log "  Emulator on port $PORT: not started by this demo, left alone"
fi

TMP_ROOT="${TMPDIR:-/tmp}"
info "Removing leftover sandbox copies in $TMP_ROOT"
found=0
# Ownership check: delete a folder only if this demo created it. src/tools.py puts a marker file
# in every sandbox folder it makes; a folder without the marker, a symlink, or a folder owned by
# another user is left alone.
for d in "${TMP_ROOT%/}"/r040-*; do
  [[ -d "$d" ]] || continue
  if [[ -L "$d" || ! -O "$d" || ! -f "$d/.ergo-demo-sandbox" ]]; then
    log "  skipped $d (not marked as created by this demo)"; continue
  fi
  rm -rf -- "$d"; log "  removed $d"; found=1
done
[[ "$found" == "1" ]] || log "  none"

if [[ "$VENV" == "1" ]]; then
  rm -rf -- "$HERE/.venv"; log "  removed $HERE/.venv"
fi
ok "Teardown complete. No AWS resources were created, so none needed deleting."
