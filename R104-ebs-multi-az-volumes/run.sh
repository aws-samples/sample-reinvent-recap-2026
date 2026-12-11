#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R104 Amazon EBS multi-AZ volumes: create, read the active and standby AZ, fail over, read again.
#
#   ./run.sh --emulator     rehearse on AWS Emulator, no account
#   ./run.sh --real-aws     the live version: a 1 GiB multi-AZ gp3 volume in your account, timed steps
#
# Options: --profile NAME, --region NAME, --config FILE, --yes (skip the confirmation), --keep (keep
#          the volume, or leave the Emulator running). Real AWS deletes the volume at the end unless
#          --keep; ./teardown.sh removes anything left. FailoverVolumes performs a REAL failover.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; KEEP=0; YES=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --keep) KEEP=1 ;;
    --yes) YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws python3

STARTED=0
if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || STARTED=1
  use_emulator
else
  use_real_aws
  info "Account $(aws sts get-caller-identity --query Account --output text), Region $AWS_REGION"
  if [[ "$YES" != "1" ]]; then
    read -r -p "Create a ${SIZE_GIB} GiB multi-AZ $VOLUME_TYPE volume ($ACTIVE_AZ_ID -> $STANDBY_AZ_ID), fail it over once, then delete it? [y/N] " ans
    [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."
  fi
fi

VOL=""
cleanup() {
  if [[ "$MODE" == "real" && -n "$VOL" && "$KEEP" != "1" ]]; then
    info "Deleting $VOL"; aws ec2 delete-volume --volume-id "$VOL" || warn "Delete failed. Run ./teardown.sh"
  fi
  if [[ "$MODE" == "emulator" && "$KEEP" != "1" && "$STARTED" == "1" ]]; then
    "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true
  fi
}
trap cleanup EXIT

TAGS="ResourceType=volume,Tags=[{Key=demo,Value=reinvent-2026-recap},{Key=Name,Value=$PREFIX}]"

info "1. CreateVolume with a multi-AZ configuration (active $ACTIVE_AZ_ID, standby $STANDBY_AZ_ID)"
T0="$(now_ms)"
VOL="$(aws ec2 create-volume --availability-zone-id "$ACTIVE_AZ_ID" --size "$SIZE_GIB" --volume-type "$VOLUME_TYPE" \
  --encrypted \
  --multi-availability-zone-configuration "$(multi_az_json "$STANDBY_AZ_ID")" \
  --tag-specifications "$TAGS" --query VolumeId --output text)"
T1="$(now_ms)"
log "   volume $VOL created in $((T1 - T0)) ms"
STATE=""
for _ in $(seq 1 30); do
  STATE="$(aws ec2 describe-volumes --volume-ids "$VOL" --query 'Volumes[0].State' --output text)"
  [[ "$STATE" == "available" ]] && break
  sleep 2
done
[[ "$STATE" == "available" ]] || die "Volume $VOL not available after 60 s (last state '$STATE')."
T2="$(now_ms)"
log "   state 'available' after $((T2 - T0)) ms"

info "2. DescribeVolumes: which AZ is active, which is standby"
read -r A0 S0 <<<"$(az_pair "$VOL")"; read -r AN0 SN0 <<<"$(az_pair_names "$VOL")"
log "   active  $A0 ($AN0)"; log "   standby $S0 ($SN0)"

info "3. DescribeVolumeStatus: replication and failover readiness"
aws ec2 describe-volume-status --volume-ids "$VOL" --query 'VolumeStatuses[0].MultiAvailabilityZoneStatusDetails' --output json
if [[ "$MODE" == "real" ]]; then
  warn "With no instance attached, a new volume reports 'insufficient-data' for both fields (checked for 2+ minutes). Attach an instance to see in-sync and ready. FailoverVolumes still accepted the request."
fi

info "4. FailoverVolumes (this performs a real failover)"
T3="$(now_ms)"
aws ec2 failover-volumes --volume-id "$VOL" --source-active-availability-zone-id "$A0" --output json
T4="$(now_ms)"
log "   FailoverVolumes call returned in $((T4 - T3)) ms"

info "5. DescribeVolumes again: the AZs should have swapped"
read -r A1 S1 <<<"$(az_pair "$VOL")"
T5="$(now_ms)"
read -r AN1 SN1 <<<"$(az_pair_names "$VOL")"
log "   active  $A1 ($AN1)"; log "   standby $S1 ($SN1)"
log "   swap visible $((T5 - T3)) ms after the failover call started"
if swapped "$A0" "$S0" "$A1" "$S1"; then ok "Same volume ID $VOL, AZs swapped: $A0/$S0 -> $A1/$S1"; else die "The AZs did not swap."; fi

if [[ "$MODE" == "emulator" ]]; then
  warn "Emulator mode covers the control plane only. Replication, readiness changes, attaching an instance and reading data from the other AZ need real AWS."
fi
