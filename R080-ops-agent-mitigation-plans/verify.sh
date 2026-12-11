#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Pass/fail: the DLQ was above 0 after the fault (recorded by inject_fault.sh) and is 0 now,
# after the approved mitigation plan. Exits non-zero on failure.
#   ./verify.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
parse_common_flags "$@"
reject_extra_args
load_config
use_real_aws

info "Agent space layers"
py space status --name "$SPACE" --region "$REGION" || warn "Agent space is not fully set up (see NOT READY above)."
info "Queue depth now"
"$HERE/scripts/show_queue_depth.sh" verify
now="$(tail -n 1 "$DEPTH_LOG")"
info "Verdict"
if py verdict "$DEPTH_LOG" "$now"; then
  ok "R080 verified: the DLQ filled after the fault and is empty after the approved plan."
else
  die "R080 not verified."
fi
