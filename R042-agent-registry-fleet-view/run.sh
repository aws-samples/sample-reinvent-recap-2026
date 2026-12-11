#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R042 AWS Agent Registry: fleet view of agents, approval and taking an agent offline.
#
#   ./run.sh --emulator     everything on AWS Emulator, no account needed (deletes its resources at the end)
#   ./run.sh --real-aws     the same calls on your account (registry + 3 records; no org setup, no auto-detection)
#
# Options: --profile NAME, --region NAME, --config FILE, --keep (leave the registry and records in place
#          so you can show them in the console; remove them with ./teardown.sh), --yes (skip the
#          real-AWS confirmation)
# Steps: create registry, register 3 agents, fleet listing, approve, discovery search, try quarantine,
#        take the rogue agent offline (DEPRECATED), listing and search again.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; KEEP=0; YES=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; PASS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator; PASS+=(--emulator) ;;
    --real-aws) MODE=real ;;
    --keep) KEEP=1 ;;
    --yes) YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; PASS+=(--profile "$2"); shift ;;
    --region) REGION_FLAG="${2:?}"; PASS+=(--region "$2"); shift ;;
    --config) CONFIG_FILE="${2:?}"; PASS+=(--config "$2"); shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws python3

STARTED=0
if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || STARTED=1
  use_emulator
else
  use_real_aws
  ACC="$(aws sts get-caller-identity --query Account --output text)" || die "No AWS credentials. Sign in first (see README)."
  info "Real AWS account ending ${ACC: -4}, Region $AWS_REGION"   # full ID stays off screen recordings
  log "  Creates registry $REGISTRY_NAME and 3 records (deleted again at the end unless --keep)."
  if [[ "$YES" != "1" ]]; then
    read -r -p "Create them in account ...${ACC: -4}, $AWS_REGION? [y/N] " ans
    [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was created."
  fi
fi

cleanup() {
  [[ "$KEEP" == "1" ]] && { warn "Kept. Remove with ./teardown.sh $( [[ $MODE == emulator ]] && echo --emulator )"; return 0; }
  info "Cleaning up"
  local out
  if ! out="$("$HERE/teardown.sh" --yes ${PASS[@]+"${PASS[@]}"} 2>&1 >/dev/null)"; then
    warn "Teardown reported a problem; run ./teardown.sh. Its last lines:"
    printf '%s\n' "$out" | tail -n 5 >&2
  fi
  if [[ "$STARTED" == "1" ]]; then "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

make_state_dir; : >"$STATE_FILE"

info "1. Create the registry"
AUTO=()
# The Emulator only accepts a quarantine call on a registry with auto-detection, so turn it on there.
# Real AWS: auto-detection needs a service-linked role and an AgentCore Runtime; see README.
# shellcheck disable=SC2054  # the comma is CLI shorthand syntax, not an array separator
[[ "$MODE" == "emulator" ]] && AUTO=(--auto-detection-configuration scope=ACCOUNT,enabled=true)
RARN="$(ctl create-registry --name "$REGISTRY_NAME" --description "R042 fleet view demo" \
  --tags demo=reinvent-2026-recap ${AUTO[@]+"${AUTO[@]}"} --query registryArn --output text)"
REG="${RARN##*/}"
echo "REG=$REG" >>"$STATE_FILE"
log "    registry $REG"
ST=""
for _ in $(seq 1 30); do
  ST="$(ctl get-registry --registry-id "$REG" --query status --output text)"   # a failed call stops the run
  [[ "$ST" == "READY" ]] && break; sleep 2
done
[[ "$ST" == "READY" ]] || die "Registry $REG is not READY after 60s (last status: ${ST:-none})."

info "2. Register the fleet (records of type AGENT, each with an A2A agent card)"
IDS=""
while IFS='|' read -r name desc skill; do
  [[ -n "$name" ]] || continue
  DESC_JSON="$(python3 "$HERE/descriptors.py" "$PREFIX-$name" "$desc" "$skill")"
  rid="$(ctl create-registry-record --registry-id "$REG" --name "$PREFIX-$name" --description "$desc" \
    --record-type AGENT --descriptors "$DESC_JSON" --tags demo=reinvent-2026-recap --query recordArn --output text)"
  rid="${rid##*/}"
  echo "REC_$(echo "$name" | tr '-' '_')=$rid" >>"$STATE_FILE"
  IDS="$IDS $name=$rid"
  log "    $name -> $rid"
done <<<"$FLEET_AGENTS"
for p in $IDS; do wait_record_status "$REG" "${p#*=}" DRAFT 120; done
ROGUE="$(echo "$IDS" | tr ' ' '\n' | sed -n 's/^rogue-agent=//p')"

info "3. Fleet view: every record in the registry (ListRegistryRecords)"
fleet_table "$REG"
log "  Discoverable by builders right now (nothing is approved yet):"
discoverable_names "$REG"

info "4. Approval workflow: submit each record, then approve it"
for p in $IDS; do
  rec="${p#*=}"
  ctl submit-registry-record-for-approval --registry-id "$REG" --record-id "$rec" --query status --output text >/dev/null
  ctl update-registry-record-status --registry-id "$REG" --record-id "$rec" --status APPROVED \
    --status-reason "Reviewed by platform team" --query status --output text >/dev/null
  log "    ${p%%=*}: PENDING_APPROVAL -> APPROVED"
done
fleet_table "$REG"
wait_discoverable "$REG" 3
log "  Discoverable by builders (SearchDiscoverableRegistryRecords):"
discoverable_names "$REG"
log "  Search for 'invoices':"
disc search-discoverable-registry-records --registry-ids "$REG" --search-query "invoices" \
  --query 'registryRecords[0].name' --output text | sed 's/^/    top hit: /'

info "5. Quarantine the misbehaving agent"
log "    reason: $REASON"
if QOUT="$(ctl quarantine-registered-workload --registry-id "$REG" --record-id "$ROGUE" --reason "$REASON" --query quarantineStatus --output text 2>&1)"; then
  log "    quarantineStatus=$QOUT (asynchronous; real AWS enforcement can take over 5 minutes)"
  wait_quarantine "$REG" "$ROGUE" QUARANTINED 600; echo >&2
  fleet_table "$REG"
  warn "Emulator caveat: it reports QUARANTINED but still lists the record in discovery (real AWS hides it):"
  discoverable_names "$REG"
  ctl unquarantine-registered-workload --registry-id "$REG" --record-id "$ROGUE" --query quarantineStatus --output text | sed 's/^/    unquarantine: /'
  wait_quarantine "$REG" "$ROGUE" none 600; echo >&2
  log "    quarantineStatus cleared"
else
  warn "Real AWS only quarantines records that auto-detection created from an AgentCore Runtime. Response for this manual record:"
  printf '%s\n' "$QOUT" | sed 's/^/    /'
fi

info "6. Take the rogue agent offline: status DEPRECATED removes it from discovery"
ctl update-registry-record-status --registry-id "$REG" --record-id "$ROGUE" --status DEPRECATED \
  --status-reason "Posting documents to an external site" --query status --output text | sed 's/^/    rogue-agent -> /'
fleet_table "$REG"
wait_discoverable "$REG" 2
log "  Discoverable by builders now:"
discoverable_names "$REG"
ok "Fleet view demo finished on $MODE."
