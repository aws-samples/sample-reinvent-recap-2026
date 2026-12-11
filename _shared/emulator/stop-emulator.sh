#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Stop the Emulator on PORT (a clean stop deletes its files and all emulated resources).
#   stop-emulator.sh [PORT]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$HERE/../lib/common.sh"

PORT="${1:-${EMULATOR_PORT:-9297}}"
valid_port "$PORT" || die "Port must be a number from 1 to 65535, got '$PORT'."
NAME="aws-emulator-${PORT}"
RUN_DIR="${EMULATOR_RUN_DIR:-$HOME/.aws/emulator/.demo-run}"
DRY="${EMULATOR_DRY_RUN:-0}"

if [[ "$DRY" == "1" ]]; then
  printf 'DRY-RUN: docker stop %s\n' "$NAME"
  exit 0
fi

stopped=0
if command -v docker >/dev/null 2>&1 && docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$NAME"; then
  info "Stopping container $NAME"
  docker stop "$NAME" >/dev/null
  stopped=1
fi
if [[ -f "$RUN_DIR/emulator-$PORT.pid" ]]; then
  pid="$(cat "$RUN_DIR/emulator-$PORT.pid")"
  # After a reboot or crash the pid can belong to another process: only signal it if it is still
  # an aws-emulator process.
  if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
    if ps -p "$pid" -o command= 2>/dev/null | grep -q 'aws-emulator'; then
      info "Stopping Emulator process $pid"
      kill -TERM "$pid" 2>/dev/null || true
      stopped=1
    else
      warn "Process $pid from the pid file is not aws-emulator. Leaving it alone."
    fi
  fi
  rm -f "$RUN_DIR/emulator-$PORT.pid"
fi
if [[ "$stopped" == "0" ]]; then
  log "No Emulator started by these scripts was found on port $PORT."
fi

# A clean stop deletes the Emulator's files in ~/.aws/emulator/<port>/ (credentials, config,
# certificate). With Docker the now-empty folder itself can remain. Give it a moment.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  emulator_files_present "$PORT" || break
  sleep 1
done
