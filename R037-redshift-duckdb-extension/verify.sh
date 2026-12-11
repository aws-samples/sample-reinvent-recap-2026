#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R037 verify: the row counts and totals in out.parquet match a pure-Redshift query (Data API, no DuckDB).
#
#   ./verify.sh --real-aws | --emulator
#
# Options: --profile NAME, --region NAME, --config FILE
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --profile) R037_PROFILE="${2:?}"; shift ;;
    --region) R037_REGION="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
load_config
require_cmd aws
[[ -f "$OUT_DIR/out.parquet" ]] || die "No $OUT_DIR/out.parquet yet. Run ./run.sh first."
ensure_venv
if [[ "$MODE" == "emulator" ]]; then use_emulator; else use_real; fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
rs_sql "SELECT COUNT(DISTINCT region_code), COUNT(*), SUM(amount) FROM r037_sales"
aws_cmd redshift-data get-statement-result --id "$LAST_STATEMENT_ID" >"$TMP/result.json"
"$VENV_DIR/bin/python" "$HERE/verify_compare.py" "$OUT_DIR/out.parquet" "$TMP/result.json"
