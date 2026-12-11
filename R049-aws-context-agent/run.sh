#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R049 demo: ask both agents "What was net revenue from active customers last quarter?"
#   ./run.sh [--yes]     (after ./setup.sh; --yes skips the "run as this role?" question)
# Prints both answers side by side, Agent B's sources, and the pandas value.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
YES=0
[[ "${1:-}" == "--yes" ]] && YES=1
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws uv
use_real_aws
confirm_runner "$YES"
py ask
