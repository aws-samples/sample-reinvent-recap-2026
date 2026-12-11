#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings for the R104 scripts. Source it; do not execute it.
# Expects HERE, and optionally CONFIG_FILE, PROFILE_FLAG, REGION_FLAG set by the caller.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r104-maz)"
ACTIVE_AZ_ID="$(cfg_get active_az_id use1-az1)"
STANDBY_AZ_ID="$(cfg_get standby_az_id use1-az2)"
VOLUME_TYPE="$(cfg_get volume_type gp3)"
SIZE_GIB="$(cfg_get volume_size_gib 1)"
EMULATOR_PORT="$(cfg_get emulator_port 9297)"
export AWS_PAGER="" EMULATOR_TELEMETRY=off

# These values reach a CLI tag shorthand, a JSON string and a tag filter, and the size is billed.
[[ "$PREFIX" =~ ^[A-Za-z0-9._-]{1,40}$ ]] || die "name_prefix '$PREFIX' must match ^[A-Za-z0-9._-]{1,40}\$"
[[ "$ACTIVE_AZ_ID" =~ ^[a-z0-9-]+$ ]] || die "active_az_id '$ACTIVE_AZ_ID' must be an AZ ID such as use1-az1"
[[ "$STANDBY_AZ_ID" =~ ^[a-z0-9-]+$ ]] || die "standby_az_id '$STANDBY_AZ_ID' must be an AZ ID such as use1-az2"
[[ "$VOLUME_TYPE" =~ ^(gp3|io2)$ ]] || die "volume_type '$VOLUME_TYPE' must be gp3 or io2 (the types multi-AZ supports)"
if ! [[ "$SIZE_GIB" =~ ^[1-9][0-9]{0,2}$ ]] || (( SIZE_GIB > 100 )); then
  die "volume_size_gib '$SIZE_GIB' must be a whole number from 1 to 100"
fi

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

# now_ms -> milliseconds since the epoch (macOS date has no %N)
now_ms() { python3 -c 'import time; print(int(time.time()*1000))'; }

# multi_az_json STANDBY_AZ_ID -> the --multi-availability-zone-configuration value
multi_az_json() {
  printf '{"ConfigurationType":"multi-az-1","StandbyAvailabilityZones":[{"AvailabilityZoneId":"%s"}]}' "$1"
}

# az_pair VOLUME_ID -> "<active AZ id> <standby AZ id>" from DescribeVolumes
az_pair() {
  aws ec2 describe-volumes --volume-ids "$1" --output text \
    --query 'Volumes[0].[AvailabilityZoneId,MultiAvailabilityZoneConfiguration.StandbyAvailabilityZones[0].AvailabilityZoneId]'
}

# az_pair_names VOLUME_ID -> "<active AZ name> <standby AZ name>"
az_pair_names() {
  aws ec2 describe-volumes --volume-ids "$1" --output text \
    --query 'Volumes[0].[AvailabilityZone,MultiAvailabilityZoneConfiguration.StandbyAvailabilityZones[0].AvailabilityZone]'
}

# swapped A B C D -> exit 0 when (C D) is (A B) swapped
swapped() { [[ "$1" == "$4" && "$2" == "$3" ]]; }
