#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Stop the Emulator (everything the agent created disappears with it), remove any leftover agent
# shell container (r168-shell-*), and clear the agent's work dir.
#   ./teardown.sh [--remove-venv]
#   ./teardown.sh --check          read-only: report the Emulator, the work dir and the Python environment
#   ./teardown.sh --all [--yes]    stop the Emulator, clear the work dir and remove the Python environment
# Nothing is ever created in your AWS account by this demo; the only real AWS usage is the model calls.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"
CONFIG_FILE="${CONFIG_FILE:-}"; if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
MODE_CHECK=0; MODE_ALL=0; RM_VENV=0
for a in "$@"; do
  case "$a" in
    --check) MODE_CHECK=1 ;;
    --all) MODE_ALL=1; RM_VENV=1 ;;
    --remove-venv) RM_VENV=1 ;;
    --yes) ;;
    -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  esac
done
PORT="$(cfg_get emulator_port 9297)"
DEFAULT_VENV="$HOME/.cache/sample-reinvent-recap-2026/r168-venv"
VENV="$(cfg_get venv "$DEFAULT_VENV")"; VENV="${VENV/#\~/$HOME}"
td_init "$HERE"

# --- teardown report helpers (used by --check and --all) -----------------------------------------
# td_guard SECS CMD... runs CMD with a time limit (macOS has no `timeout`); prints its stdout, returns 124 on timeout.
td_guard() {
  local secs="$1" out p i=0 rc=0; shift
  out="$(mktemp)"; "$@" >"$out" 2>/dev/null </dev/null & p=$!
  while kill -0 "$p" 2>/dev/null; do
    i=$((i + 1))
    if [[ $i -gt $((secs * 10)) ]]; then kill "$p" 2>/dev/null; sleep 0.2; kill -9 "$p" 2>/dev/null; wait "$p" 2>/dev/null || true; rm -f "$out"; return 124; fi
    sleep 0.1
  done
  wait "$p" || rc=$?; cat "$out"; rm -f "$out"; return "$rc"
}
DOCKER_STATE=""
# docker_up: exit 0 when the Docker engine answers within 10 s (result cached)
docker_up() {
  if [[ -z "$DOCKER_STATE" ]]; then
    if command -v docker >/dev/null 2>&1 && td_guard 10 docker info >/dev/null; then DOCKER_STATE=up; else DOCKER_STATE=down; fi
  fi
  [[ "$DOCKER_STATE" == up ]]
}
# emu_exists PORT: 0 = Emulator container or process exists, 1 = none, 2 = could not check (Docker not answering)
emu_exists() {
  local port="$1" pidf="$HOME/.aws/emulator/.demo-run/emulator-$1.pid" out
  if [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf")" 2>/dev/null; then return 0; fi
  command -v docker >/dev/null 2>&1 || return 1
  docker_up || return 2
  out="$(td_guard 10 docker ps -a --filter "name=^aws-emulator-${port}\$" --format '{{.Names}}')" || return 2
  [[ -n "$out" ]]
}
DOCKER_REPORTED=0
td_docker_unreachable() {
  [[ "$DOCKER_REPORTED" == 1 ]] && return 0
  DOCKER_REPORTED=1
  td_left "could not check local Docker containers for $TD_DEMO (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
}
# td_emulator PORT: --check reports it; --all stops it (a clean stop wipes all emulated resources)
td_emulator() {
  local port="$1" d rc=0
  d="AWS Emulator on port $port (Docker container aws-emulator-$port or local process)"
  emu_exists "$port" || rc=$?
  if [[ "$rc" == 1 ]]; then td_none "$d"; return 0; fi
  if [[ "$rc" == 2 ]]; then td_docker_unreachable; return 0; fi
  if [[ "$MODE_CHECK" == 1 ]]; then td_found "$d"; return 0; fi
  td_guard 60 "$SHARED/emulator/stop-emulator.sh" "$port" >/dev/null || true
  rc=0; emu_exists "$port" || rc=$?
  if [[ "$rc" == 1 ]]; then td_removed "$d"
  else td_left "$d" "docker rm -f aws-emulator-$port   # or, for a local process: kill \$(cat \"\$HOME/.aws/emulator/.demo-run/emulator-$port.pid\"); then rerun: $(td_cmd --all --yes)"; fi
}
# shell_containers: names of the agent's shell containers (agent.py removes its own; a killed run may leave one)
shell_containers() { td_guard 10 docker ps -a --filter "name=^r168-shell-" --format '{{.Names}}'; }
# td_shell_containers: --check reports them; --all removes them
td_shell_containers() {
  local d="agent shell containers (r168-shell-*)" names
  command -v docker >/dev/null 2>&1 || { td_none "$d"; return 0; }
  docker_up || { td_docker_unreachable; return 0; }
  names="$(shell_containers)" || { td_docker_unreachable; return 0; }
  if [[ -z "$names" ]]; then td_none "$d"; return 0; fi
  if [[ "$MODE_CHECK" == 1 ]]; then td_found "$d: $(echo "$names" | tr '\n' ' ')"; return 0; fi
  # shellcheck disable=SC2086  # one container name per word; names match ^r168-shell-[a-z0-9-]+
  td_guard 30 docker rm -f $names >/dev/null || true
  if [[ -z "$(shell_containers)" ]]; then td_removed "$d"; else td_left "$d" "docker rm -f \$(docker ps -aq --filter name=^r168-shell-)"; fi
}
# -------------------------------------------------------------------------------------------------

if [[ "$MODE_CHECK" == 1 || "$MODE_ALL" == 1 ]]; then
  td_none "no AWS resources (this demo only calls the model API; nothing is created in your account)"
  td_shell_containers
  td_emulator "$PORT"
  d="agent work files ($HERE/out/work, $HERE/out/run-id.txt)"
  if [[ -e "$HERE/out/work" || -e "$HERE/out/run-id.txt" ]]; then
    if [[ "$MODE_CHECK" == 1 ]]; then td_found "$d"
    else
      rm -rf "$HERE/out/work" "$HERE/out/run-id.txt"
      if [[ -e "$HERE/out/work" || -e "$HERE/out/run-id.txt" ]]; then td_left "$d" "rm -rf \"$HERE/out/work\" \"$HERE/out/run-id.txt\""; else td_removed "$d"; fi
    fi
  else td_none "$d"; fi
  d="Python environment $VENV"
  if [[ -d "$VENV" ]]; then
    # Only the default location is deleted automatically; any other path in config.yaml is yours.
    case "$VENV" in
      "$DEFAULT_VENV")
        if [[ "$MODE_CHECK" == 1 ]]; then td_found "$d"
        else
          rm -rf "$VENV"
          if [[ -d "$VENV" ]]; then td_left "$d" "rm -rf \"$VENV\""; else td_removed "$d"; fi
        fi ;;
      *) if [[ "$MODE_CHECK" == 1 ]]; then td_kept "$d" "custom venv path in config.yaml; not deleted automatically"
         else td_left "$d" "rm -rf \"$VENV\"   # custom venv path from config.yaml, not removed automatically"; fi ;;
    esac
  else td_none "$d"; fi
  exit 0
fi

if command -v docker >/dev/null 2>&1 && docker_up; then
  NAMES="$(shell_containers || true)"
  # shellcheck disable=SC2086  # one container name per word; names match ^r168-shell-[a-z0-9-]+
  if [[ -n "$NAMES" ]]; then docker rm -f $NAMES >/dev/null && log "  removed shell container(s): $(echo "$NAMES" | tr '\n' ' ')"; fi
fi
"$SHARED/emulator/stop-emulator.sh" "$PORT" || true
rm -rf "$HERE/out/work" "$HERE/out/run-id.txt"
if [[ "$RM_VENV" == 1 ]]; then
  case "$VENV" in "$DEFAULT_VENV") rm -rf "$VENV"; log "  removed $VENV" ;; *) warn "Not removing $VENV automatically; delete it yourself." ;; esac
fi
ok "Teardown complete."
