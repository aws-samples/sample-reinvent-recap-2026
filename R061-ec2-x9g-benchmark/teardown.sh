#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Delete everything the demo created (tag demo=R061), then sweep. Safe to run again.
#   ./teardown.sh            delete, then sweep; exit 0 only when nothing is left
#   ./teardown.sh --check    read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes   same as the plain run, no prompts (the demo has one mode)
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

CHECK=0
for a in "$@"; do
  case "$a" in
    --check) CHECK=1 ;;
    --all|--yes) ;;
    -h|--help) sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$a'. Try --help." >&2; exit 2 ;;
  esac
done

td_init "$HERE"
aws_env
WHO="$(whoami_aws)"
DESC="R061 resources tagged demo=R061 and named $PREFIX-* in $REGION"

BEFORE="$(r061 check)"
if [[ "$CHECK" == 1 ]]; then
  if [[ -z "$BEFORE" ]]; then td_none "$DESC"; exit 0; fi
  while IFS= read -r line; do td_found "$line ($REGION)"; done <<< "$BEFORE"
  exit 0
fi
if [[ -z "$BEFORE" ]]; then
  td_none "$DESC"
  ok "Nothing tagged demo=R061 and named $PREFIX-* is left in $REGION"
  exit 0
fi

info "Tearing down R061 in $REGION as $WHO"
RC=0
r061 teardown || RC=$?
AFTER="$(r061 check)"

while IFS= read -r line; do
  if [[ -z "$AFTER" ]] || ! grep -qxF -- "$line" <<< "$AFTER"; then td_removed "$line ($REGION)"; fi
done <<< "$BEFORE"
if [[ -n "$AFTER" ]]; then
  while IFS= read -r line; do td_left "$line ($REGION)" "$(td_cmd --all --yes)"; done <<< "$AFTER"
  exit 1
fi
[[ "$RC" == 0 ]] || exit "$RC"
ok "Nothing tagged demo=R061 and named $PREFIX-* is left in $REGION"
