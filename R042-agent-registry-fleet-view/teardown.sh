#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Delete everything run.sh created: all records in the demo registry, then the registry. Idempotent.
#   ./teardown.sh [--emulator] [--profile NAME] [--region NAME] [--config FILE] [--yes] [--stop]
# --stop also stops the Emulator container on your port.
#   ./teardown.sh --check        read-only: list what exists (real AWS, local state, Emulator), delete nothing
#   ./teardown.sh --all --yes    remove everything in every mode: real AWS registry and records, state, the Emulator
#                                (--all without --yes asks first)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=real; YES=0; STOP=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; CHECK=0; ALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --yes) YES=1 ;;
    --stop) STOP=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws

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
  if [[ $rc != 0 && $live == 0 ]]; then td_none "$desc"; return 0; fi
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
    td_removed "$desc"
  fi
}
# ---- end teardown report helpers ----------------------------------------------------------------------------

# delete_registry REG -> delete every record in the registry, wait for that, then delete the registry
delete_registry() {
  local reg="$1" rec n
  for rec in $(ctl list-registry-records --registry-id "$reg" --query 'registryRecords[].recordId' --output text 2>/dev/null | tr '\t' ' '); do
    [[ "$rec" == "None" ]] && continue
    # A quarantined record cannot be deleted: lift the quarantine first (no-op on a normal record).
    ctl unquarantine-registered-workload --registry-id "$reg" --record-id "$rec" >/dev/null 2>&1 || true
    ctl delete-registry-record --registry-id "$reg" --record-id "$rec" >/dev/null 2>&1 && log "  deleted record $rec" || warn "  could not delete record $rec"
  done
  # Record deletion is asynchronous; delete-registry is refused while records exist.
  for _ in $(seq 1 30); do
    n="$(ctl list-registry-records --registry-id "$reg" --no-paginate --query 'length(registryRecords)' --output text 2>/dev/null || echo 0)"
    [[ "$n" == "0" ]] && break; sleep 2
  done
  ctl delete-registry --registry-id "$reg" >/dev/null 2>&1 && log "  deleted registry $reg" || log "  registry $reg already gone"
}

# is_demo_registry REG -> 0 only when the registry carries the demo=reinvent-2026-recap tag that run.sh sets.
# A registry with the same name that this demo did not create (or whose tag cannot be read) is left alone.
is_demo_registry() {
  local arn tag
  arn="$(ctl get-registry --registry-id "$1" --query registryArn --output text 2>/dev/null)" || return 1
  if ! tag="$(ctl list-tags-for-resource --resource-arn "$arn" --query tags.demo --output text 2>&1)"; then
    warn "  could not read the tags of registry $1: $(printf '%s' "$tag" | tail -n 1)"
    return 1
  fi
  [[ "$tag" == "reinvent-2026-recap" ]]
}

SKIPPED=" "   # IDs of registries this script refused to touch (not tagged as the demo's)

# --check / --all: one report line per thing the demo can create, in every mode.
if [[ "$ALL" == 1 && "$CHECK" != 1 && "$YES" != 1 ]]; then
  read -r -p "Delete the demo registry and records (real AWS), local state and the Emulator? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was deleted."
fi
if [[ "$CHECK" == 1 || "$ALL" == 1 ]]; then
  td_init "$HERE"
  RMODE=all; [[ "$CHECK" == 1 ]] && RMODE=check
  use_real_aws
  AWSX="aws${AWS_PROFILE:+ --profile $AWS_PROFILE} --region $AWS_REGION"
  r042_reg_exists() { local o; o="$(ctl list-registries --query "registries[?registryId=='$reg'].registryId" --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }
  if ! aws sts get-caller-identity --query Account --output text >/dev/null 2>&1; then
    TD_LEFT_N=$((TD_LEFT_N + 1))
    td_left "could not check real AWS resources for $TD_DEMO (no usable AWS sign-in)" "Sign in (for example: aws login), then: $(td_cmd --all --yes)"
  elif ! LISTING="$(ctl list-registries --query 'registries[].[registryId,name]' --output text 2>/dev/null)"; then
    TD_LEFT_N=$((TD_LEFT_N + 1))
    td_left "could not list Agent Registry registries for $TD_DEMO ($AWS_REGION)" "$(td_cmd --all --yes)"
  else
    # Registries to remove: any named $REGISTRY_NAME, plus any the state file recorded that still exist.
    STATE_IDS=""; [[ -f "$STATE_FILE" ]] && STATE_IDS="$(sed -n 's/^REG=//p' "$STATE_FILE")"
    REGS="$(printf '%s\n' "$LISTING" | awk -F'\t' -v n="$REGISTRY_NAME" -v s=" $(echo $STATE_IDS) " '$1 != "" && ($2 == n || index(s, " " $1 " ")) {print $1}' | sort -u)"
    if [[ -z "$REGS" ]]; then
      td_none "Agent Registry registry $REGISTRY_NAME and its records ($AWS_REGION)"
    else
      for reg in $REGS; do
        if ! is_demo_registry "$reg"; then warn "Skipping registry $reg: cannot confirm the demo=reinvent-2026-recap tag."; continue; fi
        NREC="$(ctl list-registry-records --registry-id "$reg" --no-paginate --query 'length(registryRecords)' --output text 2>/dev/null || echo '?')"
        TD_WAIT=90
        td_item "$RMODE" "Agent Registry registry $REGISTRY_NAME $reg with $NREC record(s) ($AWS_REGION)" r042_reg_exists 'delete_registry "$reg"' \
          "$(td_cmd --all --yes)   (or by hand: for r in \$($AWSX agent-registry-control list-registry-records --registry-id $reg --query 'registryRecords[].recordId' --output text); do $AWSX agent-registry-control unquarantine-registered-workload --registry-id $reg --record-id \$r; $AWSX agent-registry-control delete-registry-record --registry-id $reg --record-id \$r; done; wait for the records to disappear; $AWSX agent-registry-control delete-registry --registry-id $reg)"
      done
    fi
  fi
  if [[ "$TD_LEFT_N" == 0 ]]; then
    td_item "$RMODE" "local state files $STATE_DIR" '[[ -e "$STATE_DIR" ]]' 'remove_state_dir' "rm -rf \"$STATE_DIR\""
  elif [[ -e "$STATE_DIR" ]]; then
    td_kept "local state files $STATE_DIR" "kept until the registry is gone, because they record its ID"
  else
    td_none "local state files $STATE_DIR"
  fi
  td_emulator "$RMODE"
  exit 0
fi

if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || { log "No Emulator running; nothing to delete."; remove_state_dir; exit 0; }
  use_emulator
else
  use_real_aws
fi

# Registry IDs to remove: the state file, plus (real AWS) any registry with our name.
IDS=""
[[ -f "$STATE_FILE" ]] && IDS="$(sed -n 's/^REG=//p' "$STATE_FILE")"
if [[ "$MODE" == "real" ]]; then
  IDS="$IDS $(ctl list-registries --query "registries[?name=='$REGISTRY_NAME'].registryId" --output text)"
fi
IDS="$(echo "$IDS" | tr -s ' \t' '\n\n' | sed '/^$/d;/^None$/d' | sort -u)"
if [[ -z "$IDS" ]]; then log "No registry to delete."; else
  log "Deleting registry/registries: $(echo $IDS) ($MODE)"
  if [[ "$MODE" == "real" && "$YES" != "1" ]]; then read -r -p "Delete them and their records? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."; fi
  for reg in $IDS; do
    if [[ "$MODE" == "real" ]] && ! is_demo_registry "$reg"; then
      warn "Skipping registry $reg: cannot confirm the demo=reinvent-2026-recap tag."; SKIPPED="$SKIPPED$reg "; continue
    fi
    delete_registry "$reg"
  done
fi
if [[ "$MODE" == "real" ]]; then
  for _ in $(seq 1 30); do
    left=""
    for id in $(ctl list-registries --query "registries[?name=='$REGISTRY_NAME'].registryId" --output text); do
      [[ "$id" == "None" || "$SKIPPED" == *" $id "* ]] || left="$left $id"
    done
    [[ -z "$left" ]] && break; sleep 3
  done
  [[ -z "$left" ]] || die "Registry $REGISTRY_NAME still listed (it may still be DELETING; rerun in a minute)."
  log "Verified: list-registries shows no demo registry named $REGISTRY_NAME."
fi
remove_state_dir
if [[ "$STOP" == "1" && "$MODE" == "emulator" ]]; then "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true; fi
ok "Teardown complete."
