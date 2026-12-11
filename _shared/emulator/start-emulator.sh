#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Start an AWS Emulator on a port and wait until it is healthy.
#
#   start-emulator.sh [PORT]        (default 9297, or $EMULATOR_PORT)
#
# Environment:
#   EMULATOR_MODE=auto|docker|native   auto = native package on Linux if installed, otherwise Docker
#   EMULATOR_IMAGE=aws-emulator        Docker image name
#   EMULATOR_TELEMETRY=off|on          default off in these demos (see README)
#   EMULATOR_DRY_RUN=1                 print the commands instead of running them (used by the tests)
#   EMULATOR_ENDPOINT_PORTS=N          also publish N resource endpoint ports (PORT+1..PORT+N); needed
#                                      to reach resources that have their own endpoint, e.g. a Web
#                                      Function endpoint or a database
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$HERE/../lib/common.sh"

PORT="${1:-${EMULATOR_PORT:-9297}}"
MODE="${EMULATOR_MODE:-auto}"
IMAGE="${EMULATOR_IMAGE:-aws-emulator}"
TELEMETRY="${EMULATOR_TELEMETRY:-off}"
DRY="${EMULATOR_DRY_RUN:-0}"
valid_port "$PORT" || die "Port must be a number from 1 to 65535, got '$PORT'."
ENDPOINT_PORTS="${EMULATOR_ENDPOINT_PORTS:-0}"
[[ "$ENDPOINT_PORTS" =~ ^[0-9]{1,3}$ ]] || die "EMULATOR_ENDPOINT_PORTS must be a number from 0 to 999, got '$ENDPOINT_PORTS'."
if (( 10#$ENDPOINT_PORTS > 0 )); then
  valid_port "$((PORT + 10#$ENDPOINT_PORTS))" || die "PORT + EMULATOR_ENDPOINT_PORTS goes past 65535."
fi
NAME="aws-emulator-${PORT}"
STATE_DIR="$(emulator_state_dir "$PORT")"
RUN_DIR="${EMULATOR_RUN_DIR:-$HOME/.aws/emulator/.demo-run}"

run() { if [[ "$DRY" == "1" ]]; then printf 'DRY-RUN: %s\n' "$*"; else "$@"; fi; }

if [[ "$MODE" == "auto" ]]; then
  if [[ "$(uname -s)" == "Linux" ]] && command -v aws-emulator >/dev/null 2>&1; then MODE=native; else MODE=docker; fi
fi

if [[ "$DRY" != "1" ]] && emulator_healthy "$PORT"; then
  info "An Emulator is already healthy on port $PORT. Reusing it."
  exit 0
fi

mkdir -p "$HOME/.aws/emulator" "$RUN_DIR"

if [[ "$MODE" == "native" ]]; then
  [[ "$DRY" == "1" ]] || require_cmd aws-emulator curl
  info "Starting the Emulator as a local process on port $PORT"
  if [[ "$DRY" == "1" ]]; then
    printf 'DRY-RUN: aws-emulator -p %s --telemetry %s\n' "$PORT" "$TELEMETRY"
  else
    if (( 10#$ENDPOINT_PORTS > 0 )); then export EMULATOR_LISTENER_PORT_RANGE="$((PORT + 1))-$((PORT + 10#$ENDPOINT_PORTS))"; fi
    nohup aws-emulator -p "$PORT" --telemetry "$TELEMETRY" >"$RUN_DIR/emulator-$PORT.log" 2>&1 &
    echo $! >"$RUN_DIR/emulator-$PORT.pid"
  fi
else
  [[ "$DRY" == "1" ]] || require_cmd docker curl
  if [[ "$DRY" != "1" ]]; then
    docker info >/dev/null 2>&1 || die "Docker is installed but not running. Start Docker Desktop (or your Docker daemon) and try again."
  fi
  if [[ "$DRY" == "1" ]] || ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    info "Building the Emulator image '$IMAGE' for $(docker_arch) (first run only)"
    # --load puts the image into the local Docker image store even when the default builder uses the
    # docker-container driver (which otherwise keeps the result only in the build cache).
    run docker build --load -t "$IMAGE" --build-arg "EMULATOR_ARCH=$(docker_arch)" "$HERE"
  fi
  info "Starting the Emulator container on 127.0.0.1:$PORT"
  USER_ARGS=()
  if [[ "$(uname -s)" == "Linux" ]]; then USER_ARGS=(--user "$(id -u):$(id -g)"); fi
  # The port is published on 127.0.0.1 only, so other machines on your network cannot reach it.
  # Resources with their own endpoint (databases, web endpoints, WebSocket APIs) listen on extra ports.
  # EMULATOR_ENDPOINT_PORTS=N publishes PORT+1..PORT+N and tells the Emulator to use only that range,
  # as documented in "To reach resource endpoints in a container".
  RANGE_ARGS=()
  if (( 10#$ENDPOINT_PORTS > 0 )); then
    RANGE="$((PORT + 1))-$((PORT + 10#$ENDPOINT_PORTS))"
    RANGE_ARGS=(-p "127.0.0.1:${RANGE}:${RANGE}" -e "EMULATOR_LISTENER_PORT_RANGE=${RANGE}")
    info "Publishing resource endpoint ports $RANGE on 127.0.0.1"
  fi
  # Hardening beyond the documented command: the Emulator runs as a non-root user, so it needs no
  # Linux capabilities and no privilege escalation.
  run docker run -d --rm --name "$NAME" \
    --memory=2g --memory-swap=2g \
    --cap-drop=ALL --security-opt no-new-privileges \
    ${USER_ARGS[@]+"${USER_ARGS[@]}"} \
    -p "127.0.0.1:${PORT}:${PORT}" \
    ${RANGE_ARGS[@]+"${RANGE_ARGS[@]}"} \
    -e HOME="$HOME" \
    -v "$HOME/.aws/emulator:$HOME/.aws/emulator" \
    "$IMAGE" -p "$PORT" --telemetry "$TELEMETRY"
fi

if [[ "$DRY" == "1" ]]; then exit 0; fi
"$HERE/wait-health.sh" "$PORT" 60 || {
  warn "The Emulator did not become healthy. Last log lines:"
  if [[ "$MODE" == "docker" ]]; then docker logs --tail 20 "$NAME" >&2 || true; else tail -n 20 "$RUN_DIR/emulator-$PORT.log" >&2 || true; fi
  exit 1
}
info "Emulator ready: https://127.0.0.1:${PORT}  (state: $STATE_DIR)"
