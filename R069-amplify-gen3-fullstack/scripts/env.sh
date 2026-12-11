#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared setup for R069 scripts. Source it; do not execute it.
# Sets HERE, WORK_ROOT, WORK (the staged copy the local stack runs from) and CONFIG_FILE.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE="${CONFIG_FILE:-}"
# The local stack runs from a copy outside this repo: it writes .secrets/ and amplify.local.json there,
# and Docker bind mounts of a cloud-synced folder (OneDrive, Google Drive) can hang.
WORK_ROOT="$(cfg_get workdir "$HOME/.cache/sample-reinvent-recap-2026/R069-work")"
WORK_ROOT="${WORK_ROOT/#\~/$HOME}"
# Each fresh start stages into a new run-<timestamp> folder. Docker Desktop can refuse to bind-mount a host
# path that was deleted and created again ("error while creating mount source path ... no such file").
WORK=""
[[ -f "$WORK_ROOT/current" ]] && WORK="$(cat "$WORK_ROOT/current")"
# Telemetry off for the demo; remove this line if you want the CLI's default.
export AWS_AMPLIFY_TELEMETRY="${AWS_AMPLIFY_TELEMETRY:-0}"

# stage_project: copy the demo's project files into $WORK (a new run folder unless one is in use)
# and scaffold the local backend there. Re-running keeps the same folder, so a running stack is reused.
stage_project() {
  if [[ -z "$WORK" || ! -d "$WORK" ]]; then
    WORK="$WORK_ROOT/run-$(date +%Y%m%d%H%M%S)"
    mkdir -p "$WORK"
    printf '%s\n' "$WORK" >"$WORK_ROOT/current"
  fi
  rsync -a --exclude node_modules --exclude dist \
    "$HERE/amplify.jsonc" "$HERE/package.json" "$HERE/app" "$HERE/migrations" "$WORK/"
  ( cd "$WORK" && aws amplifygen3 local init --type fullstack --app r069-notes --skip-install >/dev/null )
}

# Ownership ledger: "KIND NAME" lines (KIND c, v or n) for the Docker objects that appeared while run.sh started
# the stack. teardown.sh --all removes a leftover by name only when it is listed here, so an unrelated object
# that happens to match the name prefix is reported and left alone. Sits next to the workdir, not inside it.
OWNED_FILE="$WORK_ROOT.owned"

# docker_snapshot -> sorted "KIND NAME" lines for every Docker object whose name starts with amplify_r069- (or amplify-r069-)
docker_snapshot() {
  {
    docker ps -a --format 'c {{.Names}}'
    docker volume ls --format 'v {{.Name}}'
    docker network ls --format 'n {{.Name}}'
  } 2>/dev/null | grep -E '^[cvn] amplify[_-]r069-' | LC_ALL=C sort -u || true
}

# record_owned BEFORE_FILE -> append the objects that exist now but were not in BEFORE_FILE to the ledger
record_owned() {
  local now; now="$(mktemp)"
  docker_snapshot >"$now"
  LC_ALL=C comm -13 "$1" "$now" >>"$OWNED_FILE"
  LC_ALL=C sort -u -o "$OWNED_FILE" "$OWNED_FILE" 2>/dev/null || true
  rm -f "$now"
}

# state KEY -> a value from $WORK/amplify.local.json's "local" section (endpoint, gui_url, mail_url, frontend_port)
state() { [[ -n "$WORK" ]] && jq -r ".local.$1 // empty" "$WORK/amplify.local.json" 2>/dev/null; }
