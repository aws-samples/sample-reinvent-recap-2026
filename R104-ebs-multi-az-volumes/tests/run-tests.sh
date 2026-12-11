#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS account.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done

shape_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    multi_az_json use1-az2 | python3 -c '
import json, sys
c = json.load(sys.stdin)
assert c["ConfigurationType"] == "multi-az-1"
assert c["StandbyAvailabilityZones"] == [{"AvailabilityZoneId": "use1-az2"}]' )
}
check "multi-AZ configuration has the shape CreateVolume accepts" shape_check

swap_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    swapped use1-az1 use1-az2 use1-az2 use1-az1 && ! swapped use1-az1 use1-az2 use1-az1 use1-az2 )
}
check "swapped() detects a swap and rejects no change" swap_check

defaults_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    [[ "$VOLUME_TYPE" == gp3 && "$SIZE_GIB" == 1 && "$ACTIVE_AZ_ID" == use1-az1 && "$STANDBY_AZ_ID" == use1-az2 ]] )
}
check "defaults: gp3, 1 GiB, use1-az1 -> use1-az2" defaults_check
encrypted_check() {
  # The create-volume call (joined across its continuation lines) must request encryption at rest.
  python3 - "$HERE/run.sh" <<'PY'
import re, sys
text = open(sys.argv[1]).read().replace("\\\n", " ")
calls = [l for l in text.splitlines() if "aws ec2 create-volume" in l]
assert calls, "no create-volume call found"
assert all(re.search(r"\s--encrypted(\s|$)", c) for c in calls), calls
PY
}
check "create-volume requests --encrypted (encryption at rest)" encrypted_check
validation_check() {
  local tmp bad rc=0
  tmp="$(mktemp -d)"
  for bad in 'name_prefix: "a,b}]"' 'standby_az_id: use1"az2' 'active_az_id: USE1 AZ1' 'volume_type: gp2' \
             'volume_size_gib: 10000' 'volume_size_gib: 0' 'volume_size_gib: 1x'; do
    printf '%s\n' "$bad" >"$tmp/config.yaml"
    if ( HERE="$HERE"; CONFIG_FILE="$tmp/config.yaml"; source "$HERE/lib.sh" ) 2>/dev/null; then rc=1; fi
  done
  printf 'name_prefix: r104-x\nvolume_type: io2\nvolume_size_gib: 100\n' >"$tmp/config.yaml"
  ( HERE="$HERE"; CONFIG_FILE="$tmp/config.yaml"; source "$HERE/lib.sh" ) 2>/dev/null || rc=1
  rm -rf "$tmp"; return "$rc"
}
check "lib.sh rejects bad name_prefix, AZ IDs, volume_type and volume_size_gib" validation_check

# teardown.sh --all against a stub aws CLI (no AWS call): it must ask, and delete only after yes or --yes.
teardown_all_check() {
  local tmp rc=0
  tmp="$(mktemp -d)"; mkdir -p "$tmp/bin" "$tmp/home"
  cat >"$tmp/bin/aws" <<'STUB'
#!/bin/bash
case "$*" in
  *get-caller-identity*) echo 123456789012 ;;
  *describe-volumes*) echo vol-0stub ;;
  *delete-volume*) echo "$*" >>"$STUB_LOG" ;;
esac
STUB
  chmod +x "$tmp/bin/aws"
  run_td() { HOME="$tmp/home" STUB_LOG="$tmp/deleted" PATH="$tmp/bin:/usr/bin:/bin" \
    bash "$HERE/teardown.sh" --config /dev/null --region us-east-1 --all "$@" 2>"$tmp/err"; }
  echo n | run_td >/dev/null || rc=1
  [[ ! -s "$tmp/deleted" ]] || rc=1
  grep -q 'Account 123456789012, Region us-east-1' "$tmp/err" || rc=1
  run_td </dev/null >/dev/null || rc=1
  [[ ! -s "$tmp/deleted" ]] || rc=1
  echo y | run_td >/dev/null || rc=1
  grep -q 'vol-0stub' "$tmp/deleted" || rc=1
  : >"$tmp/deleted"
  run_td --yes </dev/null >/dev/null || rc=1
  grep -q 'vol-0stub' "$tmp/deleted" || rc=1
  : >"$tmp/deleted"
  HOME="$tmp/home" STUB_LOG="$tmp/deleted" PATH="$tmp/bin:/usr/bin:/bin" \
    bash "$HERE/teardown.sh" --config /dev/null --check </dev/null >/dev/null 2>&1 || rc=1
  [[ ! -s "$tmp/deleted" ]] || rc=1
  rm -rf "$tmp"; return "$rc"
}
check "teardown.sh --all shows account and Region, asks unless --yes; --check deletes nothing" teardown_all_check

wait_check() { grep -q 'not available after 60 s' "$HERE/run.sh"; }
check "run.sh stops when the volume never reaches available" wait_check
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
check "run.sh -h exits 0" bash "$HERE/run.sh" -h

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
