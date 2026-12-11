#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared helpers for R035. Source this file; do not execute it. Bash 3.2 compatible.
HERE="${HERE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
CONFIG_FILE="${CONFIG_FILE:-$HERE/config.yaml}"

PROFILE="$(cfg_get profile "")"
REGION="$(cfg_get region us-east-1)"
PREFIX="$(cfg_get name_prefix r035)"
DB="$(printf '%s_demo' "$PREFIX")"
TABLE="events"
WG_V3="${PREFIX}-v3"
WG_DUCK="${PREFIX}-duckdb"
ROWS_MILLIONS="$(cfg_get rows_millions 20)"   # multiple of 1; built as 4000 x (rows/4000) rows
# Validate before any value reaches bash arithmetic (which evaluates a[$(cmd)]), SQL, an S3 URL or JMESPath.
# No hyphen in the prefix: it becomes part of the database name <prefix>_demo, which Athena DDL takes unquoted.
[[ "$PREFIX" =~ ^[a-z][a-z0-9]{1,20}$ ]] || die "name_prefix must be 2-21 lowercase letters or digits, starting with a letter (got '$PREFIX')."
[[ "$ROWS_MILLIONS" =~ ^[0-9]{1,2}$ ]] && (( 10#$ROWS_MILLIONS >= 1 && 10#$ROWS_MILLIONS <= 40 )) \
  || die "rows_millions must be a whole number from 1 to 40 (got '$ROWS_MILLIONS')."
ROWS_MILLIONS=$(( 10#$ROWS_MILLIONS ))
EMULATOR_PORT="${EMULATOR_PORT:-$(cfg_get emulator_port 9297)}"
OUT_DIR="$HERE/out"   # fixed path: teardown.sh deletes this folder, so it cannot be redirected by an environment variable

# Ownership tag. run.sh puts it on everything it creates; teardown.sh deletes only what carries it.
OWNER_KEY="demo"
OWNER_VALUE="reinvent-2026-recap"

use_aws() {
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_DEFAULT_REGION="$REGION"
  return 0
}

use_emulator() {
  # shellcheck disable=SC1091
  source "$HERE/../_shared/emulator/emulator-env.sh" "$EMULATOR_PORT"
}

# bucket name: <prefix>-athena-duckdb-<account id>, unique per account
bucket_name() {
  local b; b="$(cfg_get bucket_name "")"
  if [[ -n "$b" ]]; then
    [[ "$b" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || die "bucket_name '$b' is not a valid S3 bucket name."
    printf '%s' "$b"; return
  fi
  printf '%s-athena-duckdb-%s' "$PREFIX" "$(aws sts get-caller-identity --query Account --output text)"
}

# ---- ownership checks. Each returns 0 only when the resource carries this demo's tag (or, for the table,
# points at this demo's data folder). A resource that is missing, unreadable or not ours returns 1.
# Arguments: NAME and, where the API needs it, the account id (read at run time, never stored).
owned_workgroup() {
  local n
  n="$(aws athena list-tags-for-resource --resource-arn "arn:aws:athena:${REGION}:${2}:workgroup/${1}" \
    --query "length(Tags[?Key=='${OWNER_KEY}' && Value=='${OWNER_VALUE}'])" --output text 2>/dev/null)" || return 1
  [[ "$n" == "1" ]]
}
owned_bucket() {
  local n
  n="$(aws s3api get-bucket-tagging --bucket "$1" --expected-bucket-owner "$2" \
    --query "length(TagSet[?Key=='${OWNER_KEY}' && Value=='${OWNER_VALUE}'])" --output text 2>/dev/null)" || return 1
  [[ "$n" == "1" ]]
}
owned_database() {
  local v
  v="$(aws glue get-database --name "$1" --query "Database.Parameters.${OWNER_KEY}" --output text 2>/dev/null)" || return 1
  [[ "$v" == "$OWNER_VALUE" ]]
}
owned_table() {   # $1 = bucket; the CTAS in ctas_sql writes the table's data to s3://<bucket>/data/<table>/
  local l
  l="$(aws glue get-table --database-name "$DB" --name "$TABLE" --query Table.StorageDescriptor.Location --output text 2>/dev/null)" || return 1
  [[ "${l%/}" == "s3://$1/data/$TABLE" ]]
}

# The one query both engines run. Only portable SQL (no percentile functions, whose names differ).
# CAST to DECIMAL so both engines print the sums the same way.
compare_sql() {
  printf "SELECT country, COUNT(*) AS orders, CAST(SUM(amount) AS DECIMAL(18,2)) AS revenue, CAST(AVG(amount) AS DECIMAL(18,4)) AS avg_amount, COUNT(DISTINCT user_id) AS users FROM %s.%s WHERE ts >= TIMESTAMP '2026-03-01 00:00:00' GROUP BY country ORDER BY revenue DESC, country LIMIT 5" "$DB" "$TABLE"
}

# CTAS that writes the dataset inside Athena (nothing is uploaded from this machine).
ctas_sql() {
  local bucket="$1" inner=$(( ROWS_MILLIONS * 250 ))   # 4000 x (rows_millions * 250) = rows_millions million rows
  printf "CREATE TABLE %s.%s WITH (format='PARQUET', write_compression='SNAPPY', external_location='s3://%s/data/%s/') AS SELECT from_unixtime(1767225600 + CAST(floor(rand() * 31536000) AS bigint)) AS ts, CAST(floor(rand() * 2000000) AS bigint) AS user_id, element_at(ARRAY['US','GB','DE','FR','JP','BR','IN','AU','CA','ES','IT','NL','SE','MX','KR','ZA'], 1 + CAST(floor(rand() * 16) AS integer)) AS country, round(rand() * rand() * 500, 2) AS amount FROM UNNEST(sequence(1, 4000)) AS a(x) CROSS JOIN UNNEST(sequence(1, %d)) AS b(y)" "$DB" "$TABLE" "$bucket" "$TABLE" "$inner"
}

# confirm_aws ACCOUNT LINE... -> prints account, Region and the lines, then asks. YES=1 skips the question.
confirm_aws() {
  local account="$1" ans=""; shift
  log "AWS account $account, Region $REGION"
  local l; for l in "$@"; do log "  $l"; done
  [[ "${YES:-0}" == 1 ]] && return 0
  read -r -p "Continue? [y/N] " ans || ans=""
  [[ "$ans" == y || "$ans" == Y ]] || die "Stopped. Nothing was changed. Pass --yes to skip this question."
}

# tls_only_policy BUCKET -> bucket policy JSON that denies every request not sent over TLS
tls_only_policy() {
  printf '{"Version":"2012-10-17","Statement":[{"Sid":"DenyInsecureTransport","Effect":"Deny","Principal":"*","Action":"s3:*","Resource":["arn:aws:s3:::%s","arn:aws:s3:::%s/*"],"Condition":{"Bool":{"aws:SecureTransport":"false"}}}]}' "$1" "$1"
}

QUERY_TIMEOUT="${QUERY_TIMEOUT:-600}"   # seconds run_query waits before it stops the query
RUNNING_QUERY=""
stop_running_query() {
  [[ -n "$RUNNING_QUERY" ]] && aws athena stop-query-execution --query-execution-id "$RUNNING_QUERY" >/dev/null 2>&1
  RUNNING_QUERY=""
}

# run_query WORKGROUP SQL [ENGINE] -> prints "<id> <state>"; waits until the query finishes.
# Ctrl-C, or no result after $QUERY_TIMEOUT seconds, stops the query so it does not keep running and billing.
run_query() {
  local wg="$1" sql="$2" eng="${3:-}" id state waited=0
  local args=(athena start-query-execution --work-group "$wg" --query-string "$sql" --query QueryExecutionId --output text)
  [[ -n "$eng" ]] && args+=(--engine-version "$eng")
  id="$(aws "${args[@]}")" || return 1
  RUNNING_QUERY="$id"
  trap 'stop_running_query; exit 130' INT TERM
  while :; do
    state="$(aws athena get-query-execution --query-execution-id "$id" --query QueryExecution.Status.State --output text)"
    case "$state" in SUCCEEDED|FAILED|CANCELLED) break ;; esac
    if [[ $waited -ge $QUERY_TIMEOUT ]]; then
      stop_running_query; trap - INT TERM
      warn "Query $id ran longer than ${QUERY_TIMEOUT}s and was stopped."
      printf '%s %s\n' "$id" TIMEOUT; return 0
    fi
    sleep 1; waited=$((waited + 1))
  done
  RUNNING_QUERY=""; trap - INT TERM
  printf '%s %s\n' "$id" "$state"
}

# query_stats ID -> "effective_engine<TAB>total_ms<TAB>engine_ms<TAB>bytes_scanned"
query_stats() {
  aws athena get-query-execution --query-execution-id "$1" --output text \
    --query 'QueryExecution.[EngineVersion.EffectiveEngineVersion,Statistics.TotalExecutionTimeInMillis,Statistics.EngineExecutionTimeInMillis,Statistics.DataScannedInBytes]'
}

# query_checksum ID -> cksum of the result rows (header row skipped)
query_checksum() {
  aws athena get-query-results --query-execution-id "$1" --output text \
    --query 'ResultSet.Rows[1:].Data[*].VarCharValue' | cksum | cut -d' ' -f1
}
