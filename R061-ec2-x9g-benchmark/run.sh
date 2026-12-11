#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R061 Amazon EC2 X9g vs X8g: memory bandwidth in 5 minutes.
#
#   ./run.sh             the whole demo: launch both, benchmark, table, then ./teardown.sh
#   ./run.sh --dry-run   validate config and print the plan; no AWS calls, creates nothing
#   ./run.sh --keep      same as the default, but leave the instances for a second pass
#   ./run.sh --bench     benchmark again on instances kept with --keep (then tears down)
#   add --yes to skip the question before anything is created
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

DRY=""; KEEP=""; YES=""; BENCH_ONLY=""
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --keep) KEEP=1 ;;
    --bench) BENCH_ONLY=1 ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'. Try --help." ;;
  esac
done

if [[ -n "$DRY" ]]; then r061 plan; exit $?; fi

aws_env
WHO="$(whoami_aws)"
r061 plan
if [[ -z "$YES" ]]; then
  warn "$NEW_TYPE and $OLD_TYPE bill per second while running. As $WHO in $REGION."
  read -r -p "Create the resources above? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Stopped, nothing created."
fi

# Hard stop: whatever happens below (error, Ctrl-C), the instances go away unless --keep.
cleanup() {
  local rc=$?
  if [[ -n "$KEEP" ]]; then
    warn "--keep: instances left running (each shuts itself down after $LIFETIME min). Remove with ./teardown.sh"
  else
    info "Teardown (run.sh always tears down; pass --keep to skip)"
    "$HERE/teardown.sh" || rc=1
  fi
  exit "$rc"
}
trap cleanup EXIT

[[ -n "$BENCH_ONLY" ]] || r061 up
r061 bench
