#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R035 Amazon Athena powered by DuckDB: the same query on two engines.
#
#   ./run.sh --real-aws    set up (bucket, workgroups, 20 million-row Parquet table built by Athena),
#                          run one query on Athena engine version 3 and on DuckDB, print a comparison
#   ./run.sh --emulator    rehearse the control flow on AWS Emulator (workgroup engine setting and the
#                          per-query override); the Emulator does not run DuckDB, see README
#
# Options: --profile NAME, --region NAME, --config FILE, --runs N (timed runs per engine, 1-99, default 2),
#          --yes (skip the question before real resources are created)
# Resources stay in place after a run so you can repeat it; remove everything with ./teardown.sh.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; RUNS=2; YES=0; ARG_PROFILE=""; ARG_REGION=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --runs) RUNS="${2:?}"; shift ;;
    --yes) YES=1 ;;
    --profile) ARG_PROFILE="${2:?}"; shift ;;
    --region) ARG_REGION="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# Checked before bash arithmetic sees it: arithmetic evaluates a[$(cmd)] subscripts.
[[ "$RUNS" =~ ^[0-9]{1,2}$ ]] && (( 10#$RUNS >= 1 )) || { echo "--runs must be a whole number from 1 to 99." >&2; exit 2; }
RUNS=$(( 10#$RUNS ))
# shellcheck source=lib.sh
source "$HERE/lib.sh"
[[ -n "$ARG_PROFILE" ]] && PROFILE="$ARG_PROFILE"
[[ -n "$ARG_REGION" ]] && REGION="$ARG_REGION"
require_cmd aws

if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || die "No Emulator on port $EMULATOR_PORT. Start one: ../_shared/emulator/start-emulator.sh $EMULATOR_PORT"
  use_emulator
  info "Create a DuckDB workgroup (EngineVersion.SelectedEngineVersion = DuckDB)"
  aws athena create-work-group --name "$WG_DUCK" --configuration '{"EngineVersion":{"SelectedEngineVersion":"DuckDB"}}' >/dev/null 2>&1 || true
  aws athena get-work-group --work-group "$WG_DUCK" --query 'WorkGroup.Configuration.EngineVersion' --output json
  info "Create an engine version 3 workgroup and override the engine for one query"
  aws athena create-work-group --name "$WG_V3" --configuration '{"EngineVersion":{"SelectedEngineVersion":"Athena engine version 3"},"ResultConfiguration":{"OutputLocation":"s3://r035-rehearsal/results/"}}' >/dev/null 2>&1 || true
  r="$(run_query "$WG_V3" "SELECT 1" DuckDB || true)"; echo "start/finish: ${r:-none}"
  id="${r%% *}"
  [[ -n "$id" ]] && aws athena get-query-execution --query-execution-id "$id" --query 'QueryExecution.[Status.State,EngineVersion]' --output json
  warn "Rehearsal only: the Emulator accepts the calls, but timings, data scanned and results are not real."
  exit 0
fi

# ---- real AWS
use_aws
require_cmd cksum
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="$(bucket_name)"
aws athena start-query-execution help 2>/dev/null | grep -q -- '--engine-version' || die "This AWS CLI has no --engine-version. Update to a release from 1 Dec 2026 or later."
mkdir -p "$OUT_DIR"

# Resources are tagged ${OWNER_KEY}=${OWNER_VALUE}. A name that already exists without the tag is somebody else's:
# stop here instead of reusing it, because teardown.sh would later refuse to touch it anyway.
NOT_OURS="exists but was not created by this demo (no ${OWNER_KEY}=${OWNER_VALUE} tag). Pick another name in config.yaml."
for wg in "$WG_V3" "$WG_DUCK"; do
  if aws athena get-work-group --work-group "$wg" >/dev/null 2>&1; then
    owned_workgroup "$wg" "$ACCOUNT" || die "Workgroup $wg $NOT_OURS"
  fi
done
if aws glue get-database --name "$DB" >/dev/null 2>&1; then
  owned_database "$DB" || die "Glue database $DB $NOT_OURS"
fi
confirm_aws "$ACCOUNT" "creates or reuses (tagged ${OWNER_KEY}=${OWNER_VALUE}):" \
  "S3 bucket $BUCKET" "Athena workgroups $WG_V3 and $WG_DUCK" \
  "Glue database $DB with table $TABLE (${ROWS_MILLIONS} million rows, built by Athena)" \
  "then runs the comparison query $RUNS time(s) per engine. Remove everything with ./teardown.sh."

info "Bucket $BUCKET and workgroups ($REGION)"
if aws s3api head-bucket --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT" >/dev/null 2>&1; then
  owned_bucket "$BUCKET" "$ACCOUNT" || die "Bucket $BUCKET $NOT_OURS If it is yours and holds only demo data: aws s3api put-bucket-tagging --bucket $BUCKET --tagging 'TagSet=[{Key=${OWNER_KEY},Value=${OWNER_VALUE}}]'"
else
  if [[ "$REGION" == "us-east-1" ]]; then aws s3api create-bucket --bucket "$BUCKET" >/dev/null
  else aws s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration "LocationConstraint=$REGION" >/dev/null; fi
  if ! aws s3api put-bucket-tagging --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT" --tagging "TagSet=[{Key=${OWNER_KEY},Value=${OWNER_VALUE}}]"; then
    aws s3api delete-bucket --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT" || true   # empty, created a moment ago
    die "Could not tag the new bucket, so it was removed again. Tagging is how teardown.sh knows the bucket is the demo's."
  fi
  # New buckets already block public access and use SSE-S3; set it explicitly, require TLS, and expire query results.
  aws s3api put-public-access-block --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT" \
    --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
  aws s3api put-bucket-policy --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT" --policy "$(tls_only_policy "$BUCKET")"
  aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT" \
    --lifecycle-configuration '{"Rules":[{"ID":"expire-query-results","Status":"Enabled","Filter":{"Prefix":"results/"},"Expiration":{"Days":1},"AbortIncompleteMultipartUpload":{"DaysAfterInitiation":1}}]}'
fi
aws athena get-work-group --work-group "$WG_V3" >/dev/null 2>&1 || aws athena create-work-group --name "$WG_V3" \
  --configuration "ResultConfiguration={OutputLocation=s3://$BUCKET/results/,EncryptionConfiguration={EncryptionOption=SSE_S3}},EnforceWorkGroupConfiguration=false,BytesScannedCutoffPerQuery=10737418240,PublishCloudWatchMetricsEnabled=false,EngineVersion={SelectedEngineVersion=Athena engine version 3}" \
  --tags "Key=$OWNER_KEY,Value=$OWNER_VALUE"
aws athena get-work-group --work-group "$WG_DUCK" >/dev/null 2>&1 || aws athena create-work-group --name "$WG_DUCK" \
  --configuration '{"EngineVersion":{"SelectedEngineVersion":"DuckDB"},"PublishCloudWatchMetricsEnabled":false}' \
  --tags "Key=$OWNER_KEY,Value=$OWNER_VALUE"

if ! aws glue get-table --database-name "$DB" --name "$TABLE" >/dev/null 2>&1; then
  info "Build the dataset inside Athena (CTAS, ${ROWS_MILLIONS} million rows of Parquet); nothing is uploaded from this machine"
  run_query "$WG_V3" "CREATE DATABASE IF NOT EXISTS $DB WITH DBPROPERTIES ('${OWNER_KEY}'='${OWNER_VALUE}')" >/dev/null
  r="$(run_query "$WG_V3" "$(ctas_sql "$BUCKET")")"; [[ "${r##* }" == "SUCCEEDED" ]] || die "CTAS failed: $r"
fi

info "Same query, two engines ($RUNS runs each)"
SQL="$(compare_sql)"
log "$SQL"; log ""
RESULT="$OUT_DIR/results.tsv"; : > "$RESULT"
i=1
while [[ $i -le $RUNS ]]; do
  for eng in "" "DuckDB"; do
    r="$(run_query "$WG_V3" "$SQL" "$eng")"; id="${r%% *}"
    [[ "${r##* }" == "SUCCEEDED" ]] || die "Query failed on ${eng:-engine v3}: $(aws athena get-query-execution --query-execution-id "$id" --query QueryExecution.Status.StateChangeReason --output text)"
    printf '%s\t%s\t%s\n' "$i" "$(query_stats "$id")" "$(query_checksum "$id")" >> "$RESULT"   # run, 4 stats, checksum = 6 columns
  done
  i=$((i + 1))
done

printf '\n%-4s %-26s %10s %10s %14s %10s\n' run engine total_ms engine_ms bytes_scanned checksum
while IFS=$'\t' read -r run eng total engms bytes sum; do
  printf '%-4s %-26s %10s %10s %14s %10s\n' "$run" "$eng" "$total" "$engms" "$bytes" "$sum"
done < "$RESULT"
n="$(cut -f6 "$RESULT" | sort -u | wc -l | tr -d ' ')"
[[ "$n" == "1" ]] && ok "Both engines returned identical rows" || warn "Result checksums differ between engines"
log ""
log "Athena prices engine version 3 per TB scanned; check the Athena pricing page for DuckDB (preview)."
log "Resources stay in place. Remove them with ./teardown.sh."
