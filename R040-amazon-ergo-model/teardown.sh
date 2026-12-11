#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything the demo leaves behind. Idempotent.
#   ./teardown.sh [--venv] [--config FILE]
# The demo creates no AWS resources (it only calls the Converse API). This stops this demo's Emulator
# (if one is running on its port), deletes out/ and, with --venv, the Python environment.
#   ./teardown.sh --check        read-only: list what exists (local files, venv, Emulator), delete nothing
#   ./teardown.sh --all          remove everything, including the Python environment, and stop the Emulator.
#                                --all never asks: it deletes only local files and items with this demo's
#                                ownership marker. --yes is accepted for scripted cleanup.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_TOO=0; CONFIG_FILE=""; CHECK=0; ALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --venv) VENV_TOO=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --yes) ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"

# ---- teardown report helpers (--check / --all) -------------------------------------------------------------
TD_WAIT=60      # seconds td_item waits for an asynchronous delete to finish
TD_LEFT_N=0     # how many things td_item left behind

# td_guard SECS OUTFILE CMD... -> runs CMD with stdout to OUTFILE; returns its status, or 124 after SECS seconds.
td_guard() {
  local secs="$1" out="$2" p i=0 max; shift 2
  max=$((secs * 10))
  "$@" >"$out" 2>/dev/null </dev/null &
  p=$!
  while kill -0 "$p" 2>/dev/null; do
    if [[ $i -ge $max ]]; then
      kill "$p" 2>/dev/null; sleep 0.3; kill -9 "$p" 2>/dev/null; wait "$p" 2>/dev/null || true
      return 124
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$p"
}

# td_docker_has NAME -> 0 container exists (any state), 1 it does not, 2 Docker missing or not answering in 10 s
td_docker_has() {
  local tmp rc=0; tmp="$(mktemp "${TMPDIR:-/tmp}/td-docker.XXXXXX")"
  if ! command -v docker >/dev/null 2>&1; then rm -f "$tmp"; return 2; fi
  td_guard 10 "$tmp" docker ps -a --format '{{.Names}}' || rc=$?
  if [[ $rc != 0 ]]; then rm -f "$tmp"; return 2; fi
  rc=0; grep -qx "$1" "$tmp" || rc=1
  rm -f "$tmp"; return $rc
}

# td_item MODE DESC EXISTS DEL STEPS
#   MODE check|all. EXISTS and DEL are shell snippets run with eval. EXISTS returns 0 = there, 1 = not there,
#   2 = could not tell. In --all mode DEL runs when it exists, then EXISTS is polled for up to $TD_WAIT seconds.
td_item() {
  local mode="$1" desc="$2" exists="$3" del="$4" steps="$5" rc=0 waited=0
  eval "$exists" || rc=$?
  if [[ $rc == 2 ]]; then TD_LEFT_N=$((TD_LEFT_N + 1)); td_left "could not check $desc" "$steps"; return 0; fi
  if [[ $rc == 1 ]]; then td_none "$desc"; return 0; fi
  if [[ "$mode" == check ]]; then td_found "$desc"; return 0; fi
  info "Removing $desc"
  eval "$del" >/dev/null || true
  while :; do
    rc=0; eval "$exists" || rc=$?
    if [[ $rc == 1 ]]; then td_removed "$desc"; return 0; fi
    [[ $waited -ge $TD_WAIT ]] && break
    sleep 5; waited=$((waited + 5))
  done
  TD_LEFT_N=$((TD_LEFT_N + 1))
  td_left "$desc" "$steps"
}

# td_emulator MODE -> the Emulator container or process on $EMULATOR_PORT (shared by the demos; stopping it
# also deletes everything emulated in it). check: report only. all: stop it.
td_emulator() {
  local mode="$1" name="aws-emulator-${EMULATOR_PORT}" pidf live=0 rc=0 i desc steps
  pidf="${EMULATOR_RUN_DIR:-$HOME/.aws/emulator/.demo-run}/emulator-${EMULATOR_PORT}.pid"
  desc="Emulator on port $EMULATOR_PORT (container $name, shared by the demos)"
  steps="docker stop $name"
  if [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf" 2>/dev/null)" 2>/dev/null; then live=1; fi
  td_docker_has "$name" || rc=$?
  if [[ $rc == 2 && $live == 0 ]]; then
    TD_LEFT_N=$((TD_LEFT_N + 1))
    td_left "could not check local Docker containers for $TD_DEMO (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
    return 0
  fi
  if [[ $rc != 0 && $live == 0 ]]; then rm -f "$EMULATOR_MARKER"; td_none "$desc"; return 0; fi
  if [[ ! -f "$EMULATOR_MARKER" ]]; then
    td_kept "$desc" "not started by R040 (no ownership marker), left running; stop it from the demo that started it, or: $steps"
    return 0
  fi
  if [[ "$mode" == check ]]; then td_found "$desc"; return 0; fi
  if [[ $rc == 2 ]]; then
    TD_LEFT_N=$((TD_LEFT_N + 1))
    td_left "$desc" "Start Docker Desktop, then: $(td_cmd --all --yes)   (or stop the process: kill $(cat "$pidf"))"
    return 0
  fi
  info "Stopping the Emulator on port $EMULATOR_PORT"
  td_guard 60 /dev/null "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true
  for i in 1 2 3 4 5; do
    rc=0; live=0
    td_docker_has "$name" || rc=$?
    if [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf" 2>/dev/null)" 2>/dev/null; then live=1; fi
    [[ $rc == 1 && $live == 0 ]] && break
    sleep 2
  done
  if [[ $rc != 1 || $live == 1 ]]; then
    TD_LEFT_N=$((TD_LEFT_N + 1)); td_left "$desc" "$steps"
  else
    rm -f "$EMULATOR_MARKER"
    td_removed "$desc"
  fi
}
# ---- end teardown report helpers ----------------------------------------------------------------------------

# Temp copies a killed run left behind: r040-* folders directly in the temp dir, owned by you, not a symlink,
# and holding agent.py's .r040-demo-sandbox marker. Any other r040-* folder is not this demo's and is left alone.
SANDBOX_TMP="${TMPDIR:-/tmp}"
stale_sandboxes() {
  local d
  for d in "${SANDBOX_TMP%/}"/r040-*; do
    [[ -d "$d" && ! -L "$d" && -O "$d" && -f "$d/.r040-demo-sandbox" ]] && printf '%s\n' "$d"
  done
  return 0
}
remove_stale_sandboxes() {
  local d
  while IFS= read -r d; do [[ -n "$d" ]] && rm -rf "$d"; done < <(stale_sandboxes)
  return 0
}

# --check / --all: one report line per thing the demo can create.
if [[ "$CHECK" == 1 || "$ALL" == 1 ]]; then
  td_init "$HERE"
  RMODE=all; [[ "$CHECK" == 1 ]] && RMODE=check
  td_none "no AWS resources (this demo only calls the Bedrock Converse API)"
  td_item "$RMODE" "local results folder $HERE/out" '[[ -e "$HERE/out" ]]' 'rm -rf "$HERE/out"' "rm -rf \"$HERE/out\""
  td_item "$RMODE" "temporary repo copies left by an interrupted run ($SANDBOX_TMP/r040-*)" \
    '[[ -n "$(stale_sandboxes)" ]]' remove_stale_sandboxes \
    "rm -rf the $SANDBOX_TMP/r040-* folders that contain .r040-demo-sandbox"
  td_item "$RMODE" "Python __pycache__ folders under $HERE" \
    '[[ -n "$(find "$HERE" -name __pycache__ -type d -print -quit 2>/dev/null)" ]]' \
    'find "$HERE" -name __pycache__ -type d -prune -exec rm -rf {} +' \
    "find \"$HERE\" -name __pycache__ -type d -prune -exec rm -rf {} +"
  if [[ -d "$VENV" ]] && ! venv_is_ours; then
    td_kept "Python venv $VENV" "not created by R040 (no ownership marker), not touched"
  else
    td_item "$RMODE" "local Python venv $VENV" 'venv_is_ours' 'rm -rf "$VENV"' "rm -rf \"$VENV\""
  fi
  td_emulator "$RMODE"
  exit 0
fi

if emulator_healthy "$EMULATOR_PORT" && [[ -f "$EMULATOR_MARKER" ]]; then
  "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT"
  rm -f "$EMULATOR_MARKER"
elif emulator_healthy "$EMULATOR_PORT"; then
  log "An Emulator runs on port $EMULATOR_PORT but R040 did not start it (no ownership marker): left running."
else
  rm -f "$EMULATOR_MARKER"
  log "No Emulator running on port $EMULATOR_PORT."
fi
find "$HERE" -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null || true
[[ -d "$HERE/out" ]] && rm -rf "$HERE/out"
remove_stale_sandboxes
if [[ "$VENV_TOO" == "1" && -d "$VENV" ]]; then
  if venv_is_ours; then rm -rf "$VENV"; log "Removed $VENV"
  else warn "Not removing $VENV: this demo did not create it (no $VENV_MARKER marker file)."; fi
fi
ok "Nothing from this demo is left running. No AWS resources were created."
