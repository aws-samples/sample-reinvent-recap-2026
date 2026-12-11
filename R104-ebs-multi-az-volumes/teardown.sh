#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Delete every volume tagged demo=reinvent-2026-recap and Name=<name_prefix>. Idempotent.
#   ./teardown.sh [--emulator] [--profile NAME] [--region NAME] [--config FILE] [--yes]
#   ./teardown.sh --check          read-only: report the volumes and the Emulator that exist
#   ./teardown.sh --all [--yes]    remove every mode: the real AWS volumes (prints account, Region and
#                                  volume IDs, asks unless --yes) and the Emulator
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=real; MODE_CHECK=0; MODE_ALL=0; YES=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --yes) YES=1 ;;
    --check) MODE_CHECK=1 ;;
    --all) MODE_ALL=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    *) echo "Unknown option '$1'." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws
SHARED="$HERE/../_shared"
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
# -------------------------------------------------------------------------------------------------

# Real AWS volumes: --check lists them, --all deletes them (same filter as the plain run).
td_real_volumes() {
  local region d ids v
  use_real_aws
  region="$AWS_REGION"
  # Name=r104-* also catches volumes from earlier probes (for example Name=r104-probe), not only the current prefix.
  d="EBS volumes tagged demo=reinvent-2026-recap, Name=$PREFIX or r104-* in $region"
  if ! ids="$(aws ec2 describe-volumes --filters "Name=tag:demo,Values=reinvent-2026-recap" "Name=tag:Name,Values=$PREFIX,r104-*" \
      --query 'Volumes[].VolumeId' --output text 2>&1)"; then
    td_left "could not check $d (AWS call failed: $(printf '%s' "$ids" | head -n 1))" "Sign in to AWS (aws login), then: $(td_cmd --all --yes)"
    return 0
  fi
  if [[ -z "$ids" ]]; then td_none "$d"; return 0; fi
  if [[ "$MODE_CHECK" != 1 ]]; then
    log "Account $(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo unknown), Region $region"
    log "Volumes to delete ($d): $ids"
    if [[ "$YES" != "1" ]]; then
      local ans=""
      read -r -p "Delete them? [y/N] " ans || ans=""
      if [[ "$ans" != "y" && "$ans" != "Y" ]]; then
        for v in $ids; do td_kept "EBS volume $v ($region)" "deletion not confirmed"; done
        return 0
      fi
    fi
  fi
  for v in $ids; do
    if [[ "$MODE_CHECK" == 1 ]]; then td_found "EBS volume $v ($d)"; continue; fi
    if aws ec2 delete-volume --region "$region" --volume-id "$v" >/dev/null 2>&1; then td_removed "EBS volume $v ($region)"
    else td_left "EBS volume $v ($region)" "aws ec2 detach-volume --region $region --volume-id $v   # only if it is attached; then: aws ec2 delete-volume --region $region --volume-id $v"; fi
  done
}

if [[ "$MODE_CHECK" == 1 || "$MODE_ALL" == 1 ]]; then
  td_real_volumes
  td_emulator "$EMULATOR_PORT"
  exit 0
fi

if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || { log "No Emulator running; nothing to delete."; exit 0; }
  use_emulator
else
  use_real_aws
fi
IDS="$(aws ec2 describe-volumes --filters "Name=tag:demo,Values=reinvent-2026-recap" "Name=tag:Name,Values=$PREFIX" \
  --query 'Volumes[].VolumeId' --output text)"
if [[ -z "$IDS" ]]; then log "No volumes tagged demo=reinvent-2026-recap, Name=$PREFIX. Nothing to delete."; exit 0; fi
if [[ "$MODE" == "real" ]]; then log "Account $(aws sts get-caller-identity --query Account --output text), Region $AWS_REGION"; fi
log "Volumes to delete: $IDS"
if [[ "$MODE" == "real" && "$YES" != "1" ]]; then read -r -p "Delete them? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."; fi
for v in $IDS; do aws ec2 delete-volume --volume-id "$v" && log "  deleted $v"; done
