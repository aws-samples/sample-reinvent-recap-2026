#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The pass/fail check: Agent B's answer matches the pandas value (within USD 1) and cites
# docs/metric_definitions.md. Agent A's answer is shown for comparison. Exits non-zero on failure.
# Does not create or delete anything; run ./teardown.sh after.
#   ./verify.sh [--yes]  (--yes skips the "run as this role?" question)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
YES=0
[[ "${1:-}" == "--yes" ]] && YES=1
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws uv
use_real_aws
confirm_runner "$YES"
py verify
