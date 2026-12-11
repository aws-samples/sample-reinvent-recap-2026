#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Real-AWS check of the whole story, then clean up. Fails (non-zero) if any step differs:
#   cscf npm install express            exits 0
#   deny policy + cscf install <pkg>    exits 1, <pkg> absent from node_modules
#   exception + cscf install <pkg>      exits 0, <pkg> present
#   unreachable verdict service         exits 3 (fail open), exits 1 with CSCF_FAIL_CLOSED=1
#   after teardown                      no policy or exception from the demo is left
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Apply --profile / --region / --config here too, so the leftover check below looks at the same
# account and Region that run.sh cleaned (lib.sh reads the *_OVERRIDE variables).
args=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) export AWS_PROFILE_OVERRIDE="${2:?}"; shift ;;
    --region) export AWS_REGION_OVERRIDE="${2:?}"; shift ;;
    --config) export CONFIG_FILE="${2:?}"; shift ;;
  esac; shift
done
"$HERE/run.sh" --real-aws --yes --cleanup ${args[@]+"${args[@]}"}
# shellcheck source=lib.sh
source "$HERE/lib.sh"
use_real
left="$(aws continuum list-supply-chain-policies --query "policies[?policy.name=='$POLICY_NAME'] | length(@)" --output text)"
left_e="$(aws continuum list-supply-chain-policy-exceptions --query "exceptions[?name=='$EXCEPTION_NAME'] | length(@)" --output text)"
[[ "$left" == "0" && "$left_e" == "0" ]] || die "Leftovers after teardown: $left policy, $left_e exception"
ok "verify.sh: all checks passed and nothing is left behind."
