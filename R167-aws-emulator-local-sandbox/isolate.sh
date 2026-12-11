#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Start a second Emulator and show that it does not see the first one's resources.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws

CONFIG_FILE="${CONFIG_FILE:-}"
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
PORT1="$(cfg_port port 9297)"
PORT2="$(cfg_port second_port 9298)"
BUCKET="$(cfg_prefix)-isolation-$$"
[[ "$PORT1" != "$PORT2" ]] || die "Config 'port' and 'second_port' are both $PORT1. Isolation needs two different ports."

STARTED1=0; STARTED2=0; MADE_BUCKET=0
cleanup() {
  # Remove the bucket from Emulator A even when A keeps running (--keep, or it was already up).
  if [[ "$MADE_BUCKET" == "1" ]]; then
    ( source "$SHARED/emulator/emulator-env.sh" "$PORT1" >/dev/null 2>&1
      aws s3api delete-bucket --bucket "$BUCKET" >/dev/null 2>&1 ) || true
  fi
  # Stop only the Emulators this script started.
  ( [[ "$STARTED2" == "1" ]] && "$SHARED/emulator/stop-emulator.sh" "$PORT2" ) || true
  ( [[ "$STARTED1" == "1" ]] && "$SHARED/emulator/stop-emulator.sh" "$PORT1" ) || true
}
trap cleanup EXIT

if ! emulator_healthy "$PORT1"; then "$SHARED/emulator/start-emulator.sh" "$PORT1"; STARTED1=1; fi
if emulator_healthy "$PORT2"; then
  log "  An Emulator is already running on port $PORT2; using it and leaving it running afterwards."
else
  "$SHARED/emulator/start-emulator.sh" "$PORT2"; STARTED2=1
fi

# Each subshell sources the env for one Emulator, so the two never mix.
MADE_BUCKET=1
( source "$SHARED/emulator/emulator-env.sh" "$PORT1"
  aws s3api create-bucket --bucket "$BUCKET" >/dev/null
  log "  Emulator A (port $PORT1): created bucket $BUCKET"
  log "  Emulator A buckets: $(aws s3api list-buckets --query 'Buckets[].Name' --output text)" )

( source "$SHARED/emulator/emulator-env.sh" "$PORT2"
  ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
  NAMES="$(aws s3api list-buckets --query 'Buckets[].Name' --output text)"
  log "  Emulator B (port $PORT2): account $ACCOUNT, buckets: ${NAMES:-<none>}"
  case " $NAMES " in
    *" $BUCKET "*) die "Emulator B can see Emulator A's bucket. State is not isolated." ;;
    *) ok "Emulator B does not see $BUCKET: each Emulator keeps its own state, even though both report account $ACCOUNT." ;;
  esac )
