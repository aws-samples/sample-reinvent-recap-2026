#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Wait until the Emulator on PORT answers its health route.
#   wait-health.sh [PORT] [SECONDS]     (defaults: 9297, 30)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$HERE/../lib/common.sh"

PORT="${1:-${EMULATOR_PORT:-9297}}"
SECS="${2:-30}"
i=0
while [[ $i -lt $SECS ]]; do
  if emulator_healthy "$PORT"; then
    printf 'healthy on port %s after %ss\n' "$PORT" "$i" >&2
    exit 0
  fi
  sleep 1
  i=$((i + 1))
done
echo "Emulator on port $PORT was not healthy after ${SECS}s" >&2
exit 1
