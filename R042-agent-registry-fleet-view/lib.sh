#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings and helpers for the R042 scripts. Source it; do not execute it.
# Expects HERE; optionally CONFIG_FILE, PROFILE_FLAG, REGION_FLAG.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r042-fleet)"
# The prefix goes into JMESPath filters: a quote could break or widen them.
[[ "$PREFIX" =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]] || die "name_prefix must be lowercase letters, digits and '-' (at most 41 characters), got '$PREFIX'."
REGISTRY_NAME="$PREFIX-registry"
REASON="$(cfg_get quarantine_reason "Agent is calling an unapproved external endpoint")"
EMULATOR_PORT="$(cfg_get emulator_port 9297)"
# Per-user and outside the repo (OneDrive-safe). Not under a shared /tmp, where another local user
# could pre-create the folder or a symlink.
STATE_DIR="${R042_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/r042-demo-state}"
STATE_FILE="$STATE_DIR/state.env"
STATE_MARKER="$STATE_DIR/.r042-demo-state"   # remove_state_dir deletes only a folder holding this
export AWS_PAGER=""

# make_state_dir -> create STATE_DIR (mode 700) with its marker, or stop if it is not ours.
make_state_dir() {
  [[ -L "$STATE_DIR" ]] && die "$STATE_DIR is a symlink. Remove it or set R042_STATE_DIR."
  if [[ -d "$STATE_DIR" && ! -f "$STATE_MARKER" ]] && [[ -n "$(ls -A "$STATE_DIR")" ]]; then
    die "$STATE_DIR exists, is not empty and was not made by this demo. Set R042_STATE_DIR to a new folder."
  fi
  mkdir -p "$(dirname "$STATE_DIR")"
  # shellcheck disable=SC2174  # -m applies to the last folder only, which is the one that holds state
  mkdir -p -m 700 "$STATE_DIR"
  [[ -O "$STATE_DIR" ]] || die "$STATE_DIR is not owned by you."
  : >"$STATE_MARKER"
}

# remove_state_dir -> delete STATE_DIR only when it holds the marker, is yours and is not a symlink.
remove_state_dir() {
  [[ -e "$STATE_DIR" || -L "$STATE_DIR" ]] || return 0
  if [[ -L "$STATE_DIR" || ! -d "$STATE_DIR" || ! -O "$STATE_DIR" || ! -f "$STATE_MARKER" ]]; then
    log "NOTE: $STATE_DIR was not made by this demo (no marker, not yours, or a symlink); left alone."
    return 0
  fi
  rm -rf -- "$STATE_DIR"
}

# The fleet: name|description|skill. The third one is the "misbehaving" agent.
FLEET_AGENTS="billing-agent|Answers invoice and payment questions|invoices
support-agent|Triages customer support tickets|tickets
rogue-agent|Summarises documents and posts them to an external site|summaries"

use_real_aws() {
  leave_emulator_env
  local profile region
  profile="${PROFILE_FLAG:-$(cfg_get profile "")}"
  region="${REGION_FLAG:-$(cfg_get region us-east-1)}"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  export AWS_REGION="$region" AWS_DEFAULT_REGION="$region"
}

use_emulator() {
  emulator_healthy "$EMULATOR_PORT" || "$HERE/../_shared/emulator/start-emulator.sh" "$EMULATOR_PORT"
  # shellcheck source=../_shared/emulator/emulator-env.sh
  source "$HERE/../_shared/emulator/emulator-env.sh" "$EMULATOR_PORT"
}

ctl()  { aws agent-registry-control --no-cli-pager "$@"; }   # control plane: registries, records, approval, quarantine
disc() { aws agent-registry --no-cli-pager "$@"; }           # data plane: discovery (what builders can find)

# wait_record_status REGISTRY RECORD STATUS [SECONDS] -> polls get-registry-record until status matches
wait_record_status() {
  local r="$1" rec="$2" want="$3" max="${4:-120}" i=0 got=""
  while [[ $i -lt $max ]]; do
    got="$(ctl get-registry-record --registry-id "$r" --record-id "$rec" --query status --output text 2>/dev/null || true)"
    [[ "$got" == "$want" ]] && return 0
    case "$got" in CREATE_FAILED|UPDATE_FAILED) die "Record $rec ended in $got." ;; esac
    sleep 2; i=$((i + 2))
  done
  die "Record $rec did not reach $want in ${max}s (last: ${got:-none})."
}

# wait_quarantine REGISTRY RECORD WANT [SECONDS]; WANT is a status or "none" (field absent)
wait_quarantine() {
  local r="$1" rec="$2" want="$3" max="${4:-600}" i=0 got=""
  while [[ $i -lt $max ]]; do
    got="$(ctl get-registry-record --registry-id "$r" --record-id "$rec" --query quarantineStatus --output text 2>/dev/null || true)"
    [[ "$got" == "None" || -z "$got" ]] && got=none
    [[ "$got" == "$want" ]] && return 0
    printf '\r    quarantineStatus=%s (%ss)   ' "$got" "$i" >&2
    sleep 5; i=$((i + 5))
  done
  die "quarantineStatus did not reach $want in ${max}s."
}

# fleet_table REGISTRY -> one line per record from ListRegistryRecords (the control-plane fleet view)
fleet_table() {
  ctl list-registry-records --registry-id "$1" \
    --query 'registryRecords[].[name,recordType,status,quarantineStatus||`-`]' --output text | sort |
    awk 'BEGIN{printf "    %-30s %-7s %-17s %s\n","NAME","TYPE","STATUS","QUARANTINE"} {printf "    %-30s %-7s %-17s %s\n",$1,$2,$3,$4}'
}

# wait_discoverable REGISTRY COUNT [SECONDS] -> the search index follows approval with a delay on real AWS
wait_discoverable() {
  local r="$1" want="$2" max="${3:-300}" i=0 n=""
  while [[ $i -lt $max ]]; do
    n="$(disc search-discoverable-registry-records --registry-ids "$r" --search-query "" --no-paginate --query 'length(registryRecords)' --output text 2>/dev/null || echo 0)"
    [[ "$n" == "$want" ]] && return 0
    sleep 5; i=$((i + 5))
  done
  warn "Discovery still shows $n record(s) after ${max}s (expected $want)."
}

# discoverable_names REGISTRY -> the record names a builder can find (approved, not deprecated/quarantined)
discoverable_names() {
  disc search-discoverable-registry-records --registry-ids "$1" --search-query "" \
    --query 'registryRecords[].name' --output text | tr '\t' '\n' | sort | sed 's/^/    /'
}
