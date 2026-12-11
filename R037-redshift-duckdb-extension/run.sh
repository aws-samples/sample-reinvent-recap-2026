#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R037 Amazon Redshift extension for DuckDB: join a warehouse table with a CSV on your laptop.
#
#   ./run.sh --local       no AWS, no Docker: the same join with a local DuckDB table standing in for Redshift
#   ./run.sh --emulator    rehearse the setup on AWS Emulator (namespace, workgroup, Data API seed and
#                          aggregate). The extension itself needs a real Redshift endpoint, so the join reads
#                          the Data API result instead of redshift_query.
#   ./run.sh --real-aws    the live demo: install the extension, attach a Redshift Serverless workgroup,
#                          redshift_query, join with the CSV, write Parquet, keep a local copy, then verify
#
# Options: --profile NAME, --region NAME, --config FILE, --keep (leave the Emulator workgroup up),
#          --then-teardown (real AWS: delete the workgroup right after the run), --yes (do not ask)
# Real AWS creates a workgroup (setup.sh, a few minutes) if there is none. Remove it with ./teardown.sh.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; KEEP=0; THEN_TD=0; YES=0; PASS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --local) MODE=local ;;
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --keep) KEEP=1 ;;
    --then-teardown) THEN_TD=1 ;;
    --yes) YES=1 ;;
    --profile) R037_PROFILE="${2:?}"; PASS+=("$1" "$2"); shift ;;
    --region) R037_REGION="${2:?}"; PASS+=("$1" "$2"); shift ;;
    --config) CONFIG_FILE="${2:?}"; PASS+=("$1" "$2"); shift ;;
    -h|--help) sed -n '4,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
SETUP_YES=(); [[ "$YES" == 1 ]] && SETUP_YES=(--yes)
# shellcheck source=lib.sh
source "$HERE/lib.sh"
load_config
ensure_venv
mkdir -p "$OUT_DIR"
SQLRUN=("$VENV_DIR/bin/python" "$HERE/run_sql.py" --var "DATA_DIR=$HERE/data" --var "OUT_DIR=$OUT_DIR")

if [[ "$MODE" == "local" ]]; then
  rm -f "$OUT_DIR/out.parquet"
  "${SQLRUN[@]}" "$HERE/sql/seed.sql" "$HERE/sql/local/stand_in.sql"
  ok "Local run done: $OUT_DIR/out.parquet written (a local table stood in for Redshift)."
  exit 0
fi

if [[ "$MODE" == "emulator" ]]; then
  "$HERE/setup.sh" --emulator ${PASS[@]+"${PASS[@]}"}
  use_emulator
  rs_sql "SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales GROUP BY region_code ORDER BY region_code"
  aws_cmd redshift-data get-statement-result --id "$LAST_STATEMENT_ID" \
    --query 'Records[*].{region_code: [0].stringValue, orders: [1].longValue, revenue: [2].doubleValue}' --output json >"$OUT_DIR/warehouse_revenue.json"
  rm -f "$OUT_DIR/out.parquet"
  "${SQLRUN[@]}" "$HERE/sql/emulator/join.sql"
  "$HERE/verify.sh" --emulator ${PASS[@]+"${PASS[@]}"}
  if [[ "$KEEP" != "1" ]]; then "$HERE/teardown.sh" --emulator --stop-emulator ${PASS[@]+"${PASS[@]}"}; fi
  exit 0
fi

# ---- real AWS
use_real
ACCOUNT_ID="$(aws_cmd sts get-caller-identity --query Account --output text)"
info "Real AWS: account $ACCOUNT_ID, Region $REGION${PROFILE:+, profile $PROFILE}"
if [[ -z "$(aws_cmd redshift-serverless list-workgroups --query "workgroups[?workgroupName=='$WG'].workgroupName" --output text)" ]]; then
  "$HERE/setup.sh" --real-aws ${SETUP_YES[@]+"${SETUP_YES[@]}"} ${PASS[@]+"${PASS[@]}"}
fi
# A name is not proof of ownership: attach only to a workgroup this demo tagged.
has_demo_tag "$(aws_cmd redshift-serverless get-workgroup --workgroup-name "$WG" --query workgroup.workgroupArn --output text)" \
  || die "Workgroup $WG is not tagged demo=$DEMO_TAG, so it is not this demo's. Set another name_prefix in config.yaml."
STATUS="$(aws_cmd redshift-serverless get-workgroup --workgroup-name "$WG" --query workgroup.status --output text)"
[[ "$STATUS" == "AVAILABLE" ]] || die "Workgroup $WG is $STATUS, not AVAILABLE yet. Try again in a minute."
if [[ -n "${PROFILE:-}" ]]; then CRED="CREDENTIAL_PROVIDER profile, PROFILE '$PROFILE'"; else CRED="CREDENTIAL_PROVIDER aws_default_chain"; fi
rm -f "$OUT_DIR/out.parquet"
"${SQLRUN[@]}" --db "$OUT_DIR/demo.duckdb" --var "WORKGROUP=$WG" --var "ACCOUNT_ID=$ACCOUNT_ID" --var "REGION=$REGION" \
  --var "DATABASE=$DATABASE" --var "CREDENTIAL=$CRED" \
  "$HERE/sql/01_install.sql" "$HERE/sql/02_attach.sql" "$HERE/sql/03_join_local.sql" "$HERE/sql/04_params.sql"
"$HERE/verify.sh" --real-aws ${PASS[@]+"${PASS[@]}"}
if [[ "$THEN_TD" == "1" ]]; then
  "$HERE/teardown.sh" --real-aws --yes ${PASS[@]+"${PASS[@]}"}
else
  warn "The workgroup is still up (idle cost is zero, but the endpoint is public to your IP). Remove it with ./teardown.sh."
fi
