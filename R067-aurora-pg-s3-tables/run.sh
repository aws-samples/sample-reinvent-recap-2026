#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R067 Aurora PostgreSQL to S3 Tables (preview): a row inserted in PostgreSQL shows up in an Iceberg table in Athena.
#
#   ./run.sh --real-aws      the live demo (run ./setup.sh first): source rows, integration status, the Athena
#                            count (3) and a select with no ssn column, the live insert of id 1001 and the wait
#                            until Athena returns it, then the per-table status table
#   ./run.sh --reset         delete id 1001 from the source (the delete replicates too), so the demo can run again
#   ./run.sh --emulator      explains why there is no Emulator mode and exits
#
# Options: --profile NAME, --region NAME, --config FILE, --max-wait SECONDS (default 900)
# Needs the account-wide setting "integration with AWS analytics services" on for Athena; this script only checks it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; PROFILE_FLAG=""; REGION_FLAG=""; MAX_WAIT=900
usage() { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --real-aws) MODE=real ;;
    --reset) MODE=reset ;;
    --emulator) MODE=emulator ;;
    --max-wait) MAX_WAIT="${2:?}"; shift ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { usage; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
[[ "$MAX_WAIT" =~ ^[0-9]{1,5}$ ]] || die "--max-wait takes a number of seconds, for example 900."
step() { printf '\n\033[1;35m[%s]\033[0m %s\n' "$1" "$2"; }

if [[ "$MODE" == "emulator" ]]; then
  cat <<'EOF'
No Emulator mode for R067. Its fit is "None": the release is continuous replication from Aurora into Iceberg
tables, which the Emulator does not model. A control-plane dry run (table bucket, policy, create-integration)
is not offered either. Use ./run.sh --real-aws.
EOF
  exit 0
fi

use_real_aws
require_cmd aws python3
load_arns
ensure_running
SECRET_ARN="$(secret_arn)"

if [[ "$MODE" == "reset" ]]; then
  sqlx "DELETE FROM public.demo_customers WHERE id = 1001" >/dev/null
  ok "Row 1001 removed from the source (rows left: $(sqlx "select count(*) from public.demo_customers"))"
  exit 0
fi

CAT="s3tablescatalog/$TABLE_BUCKET"
step 1 "Source: Aurora PostgreSQL cluster $CLUSTER (private, no pipeline, no ETL job)"
echo "  rds.logical_replication:           $(sqlx "SHOW rds.logical_replication")"
echo "  aurora.enhanced_logical_replication: $(sqlx "SHOW aurora.enhanced_logical_replication")"
echo "  rows in public.demo_customers:     $(sqlx "select count(*) from public.demo_customers")"
echo "  columns:                           $(sqlx "select string_agg(column_name, ', ' order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='demo_customers'")"

step 2 "Integration $INTEGRATION"
IARN="$(integration_field IntegrationArn)"
[[ -n "$IARN" ]] || die "No integration named $INTEGRATION in $AWS_REGION. Run ./setup.sh first."
IID="${IARN##*:integration:}"
echo "  ARN:    ${IARN//$ACCOUNT/<account-id>}"
echo "  Status: $(integration_field Status)"
[[ "$(integration_field Status)" == "active" ]] || die "The integration is not active yet. Wait for ./setup.sh to finish."
echo "  Namespaces in the table bucket: $(aws s3tables list-namespaces --table-bucket-arn "$BUCKET_ARN" --query 'namespaces[].namespace[0]' --output text | tr '\t' ' ')"
echo "  Tables in $NAMESPACE:           $(aws s3tables list-tables --table-bucket-arn "$BUCKET_ARN" --namespace "$NAMESPACE" --query 'tables[].name' --output text | tr '\t' ' ')"

if ! analytics_integration_on; then
  echo
  print_enable_steps
  echo "The Athena steps (3 to 5) were skipped. Turn the setting on, then run ./run.sh --real-aws again."
  exit 3
fi

TBL="\"$CAT\".\"$NAMESPACE\".\"$TABLE\""
step 3 "Athena: the initial sync (expect 3 rows) and no ssn column"
athena_query "SELECT count(*) AS row_count FROM $TBL" | sed 's/^/  /'
athena_query "SELECT * FROM $TBL ORDER BY id LIMIT 10" | sed 's/^/  /'
if athena_query "SELECT * FROM $TBL LIMIT 1" | head -n 1 | grep -qw ssn; then die "ssn is in the Iceberg table."; fi
ok "No ssn column in the Iceberg table"

step 4 "Insert id 1001 in PostgreSQL, then wait for it in Athena"
sqlx "$(cat "$HERE/sql/02-live-insert.sql")" >/dev/null
T0="$(date +%s)"
echo "  inserted at $(date +%H:%M:%S): $(sqlx "select id || ' ' || name from public.demo_customers where id = 1001")"
while :; do
  GOT="$(athena_query "SELECT id, name FROM $TBL WHERE id = 1001" | tail -n +2)"
  [[ -n "$GOT" ]] && break
  EL=$(( $(date +%s) - T0 ))
  [[ $EL -gt $MAX_WAIT ]] && die "Row 1001 not in Athena after ${EL}s. Check the per-table status (step 5)."
  printf '  %3ss: not there yet\n' "$EL"; sleep 20
done
echo "  $(date +%H:%M:%S): $GOT"
ok "Row 1001 reached the Iceberg table $(( $(date +%s) - T0 )) s after the insert"

step 5 "Per-table status (integrations_metadata)"
athena_query "SELECT source_table_name, target_table_name, target_table_current_state, status_reason FROM \"$CAT\".\"integrations_metadata\".\"integration_table_status_$(printf '%s' "$IID" | tr - _)\"" | sed 's/^/  /'
ok "Demo done. ./run.sh --reset removes row 1001 so you can run it again."
