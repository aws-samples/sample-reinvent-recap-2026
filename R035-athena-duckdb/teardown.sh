#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything R035 created: workgroups, Glue table and database, bucket and its objects. Idempotent.
#   ./teardown.sh [--emulator] [--yes] [--profile NAME] [--region NAME] [--config FILE]  (real AWS asks first)
#   ./teardown.sh --check        read-only: list what exists (real AWS, local files, Emulator), delete nothing
#   ./teardown.sh --all [--yes]  remove everything in every mode: real AWS, local files and the Emulator
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMU=0; CHECK=0; ALL=0; YES=0; ARG_PROFILE=""; ARG_REGION=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) EMU=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --yes) YES=1 ;;
    --profile) ARG_PROFILE="${2:?}"; shift ;;
    --region) ARG_REGION="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
[[ -n "$ARG_PROFILE" ]] && PROFILE="$ARG_PROFILE"
[[ -n "$ARG_REGION" ]] && REGION="$ARG_REGION"

# ---- teardown report helpers (--check / --all) -------------------------------------------------------------
TD_WAIT="${TD_WAIT:-60}"   # seconds td_item waits for an asynchronous delete to finish
TD_LEFT_N=0     # how many things td_item left behind

# td_guard SECS OUTFILE CMD... -> runs CMD with stdout to OUTFILE; returns its status, or 124 after SECS seconds.
td_guard() {
  local secs="$1" out="$2" p i=0 max; shift 2
  max=$((secs * 10))
  "$@" >"$out" 2>/dev/null </dev/null &
  p=$!
  while kill -0 "$p" 2>/dev/null; do
    if [[ $i -ge $max ]]; then
      kill "$p" 2>/dev/null; sleep 0.3; kill -9 "$p" 2>/dev/null; wait "$p" 2>/dev/null || true
      return 124
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$p"
}

# td_docker_has NAME -> 0 container exists (any state), 1 it does not, 2 Docker missing or not answering in 10 s
td_docker_has() {
  local tmp rc=0; tmp="$(mktemp "${TMPDIR:-/tmp}/td-docker.XXXXXX")"
  if ! command -v docker >/dev/null 2>&1; then rm -f "$tmp"; return 2; fi
  td_guard 10 "$tmp" docker ps -a --format '{{.Names}}' || rc=$?
  if [[ $rc != 0 ]]; then rm -f "$tmp"; return 2; fi
  rc=0; grep -qx "$1" "$tmp" || rc=1
  rm -f "$tmp"; return $rc
}

# td_item MODE DESC EXISTS DEL STEPS
#   MODE check|all. EXISTS and DEL are shell snippets run with eval. EXISTS returns 0 = there, 1 = not there,
#   2 = could not tell. In --all mode DEL runs when it exists, then EXISTS is polled for up to $TD_WAIT seconds.
td_item() {
  local mode="$1" desc="$2" exists="$3" del="$4" steps="$5" rc=0 waited=0
  eval "$exists" || rc=$?
  if [[ $rc == 2 ]]; then TD_LEFT_N=$((TD_LEFT_N + 1)); td_left "could not check $desc" "$steps"; return 0; fi
  if [[ $rc == 1 ]]; then td_none "$desc"; return 0; fi
  if [[ "$mode" == check ]]; then td_found "$desc"; return 0; fi
  info "Removing $desc"
  eval "$del" >/dev/null || true
  while :; do
    rc=0; eval "$exists" || rc=$?
    if [[ $rc == 1 ]]; then td_removed "$desc"; return 0; fi
    [[ $waited -ge $TD_WAIT ]] && break
    sleep 5; waited=$((waited + 5))
  done
  TD_LEFT_N=$((TD_LEFT_N + 1))
  td_left "$desc" "$steps"
}

# td_emulator MODE -> the Emulator container or process on $EMULATOR_PORT (shared by the demos; stopping it
# also deletes everything emulated in it). check: report only. all: stop it.
td_emulator() {
  local mode="$1" name="aws-emulator-${EMULATOR_PORT}" pidf live=0 rc=0 i desc steps
  pidf="${EMULATOR_RUN_DIR:-$HOME/.aws/emulator/.demo-run}/emulator-${EMULATOR_PORT}.pid"
  desc="Emulator on port $EMULATOR_PORT (container $name, shared by the demos)"
  steps="docker stop $name"
  if [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf" 2>/dev/null)" 2>/dev/null; then live=1; fi
  td_docker_has "$name" || rc=$?
  if [[ $rc == 2 && $live == 0 ]]; then
    TD_LEFT_N=$((TD_LEFT_N + 1))
    td_left "could not check local Docker containers for $TD_DEMO (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
    return 0
  fi
  if [[ $rc != 0 && $live == 0 ]]; then td_none "$desc"; return 0; fi
  if [[ "$mode" == check ]]; then td_found "$desc"; return 0; fi
  if [[ $rc == 2 ]]; then
    TD_LEFT_N=$((TD_LEFT_N + 1))
    td_left "$desc" "Start Docker Desktop, then: $(td_cmd --all --yes)   (or stop the process: kill $(cat "$pidf"))"
    return 0
  fi
  info "Stopping the Emulator on port $EMULATOR_PORT"
  td_guard 60 /dev/null "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true
  for i in 1 2 3 4 5; do
    rc=0; live=0
    td_docker_has "$name" || rc=$?
    if [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf" 2>/dev/null)" 2>/dev/null; then live=1; fi
    [[ $rc == 1 && $live == 0 ]] && break
    sleep 2
  done
  if [[ $rc != 1 || $live == 1 ]]; then
    TD_LEFT_N=$((TD_LEFT_N + 1)); td_left "$desc" "$steps"
  else
    td_removed "$desc"
  fi
}
# ---- end teardown report helpers ----------------------------------------------------------------------------

# ---- guarded deletes: each one removes only a resource that carries this demo's ownership tag -------------------
# A missing resource is skipped silently. An existing one without the tag is left alone and reported, so a name
# collision (a workgroup, database or bucket that someone else made) can never be emptied by this script.
skip_not_ours() { warn "Not deleting $1: it has no ${OWNER_KEY}=${OWNER_VALUE} tag, so this demo did not create it. Remove it yourself if it is yours."; }
wg_exists() { aws athena get-work-group --work-group "$1" >/dev/null 2>&1; }
del_wg() {
  wg_exists "$1" || return 0
  if [[ "$EMU" == 1 ]] || owned_workgroup "$1" "$ACCOUNT"; then   # the Emulator is a throwaway local sandbox
    aws athena delete-work-group --work-group "$1" --recursive-delete-option >/dev/null && info "Deleted workgroup $1"
  else skip_not_ours "workgroup $1"; fi
}
del_table() {
  aws glue get-table --database-name "$DB" --name "$TABLE" >/dev/null 2>&1 || return 0
  if owned_table "$BUCKET"; then aws glue delete-table --database-name "$DB" --name "$TABLE" && info "Deleted table $DB.$TABLE"
  else skip_not_ours "table $DB.$TABLE"; fi
}
del_db() {
  aws glue get-database --name "$DB" >/dev/null 2>&1 || return 0
  local left
  left="$(aws glue get-tables --database-name "$DB" --query 'length(TableList)' --output text 2>/dev/null || echo unknown)"
  if owned_database "$DB" && [[ "$left" == "0" ]]; then aws glue delete-database --name "$DB" && info "Deleted database $DB"
  else skip_not_ours "database $DB (or it still holds tables)"; fi
}
del_bucket() {
  aws s3api head-bucket --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT" >/dev/null 2>&1 || return 0
  if owned_bucket "$BUCKET" "$ACCOUNT"; then aws s3 rb "s3://$BUCKET" --force >/dev/null && info "Deleted bucket $BUCKET"
  else skip_not_ours "bucket $BUCKET"; fi
}

# --check / --all: one report line per thing the demo can create, in every mode.
if [[ "$CHECK" == 1 || "$ALL" == 1 ]]; then
  td_init "$HERE"
  MODE=all; [[ "$CHECK" == 1 ]] && MODE=check
  use_aws
  AWSX="aws${PROFILE:+ --profile $PROFILE} --region $REGION"
  r035_wg_exists() { local o; o="$(aws athena list-work-groups --query "WorkGroups[?Name=='$1'].Name" --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }
  r035_db_exists() { local o; o="$(aws glue get-databases --query "DatabaseList[?Name=='$DB'].Name" --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }
  r035_table_exists() {
    local o rc=0; r035_db_exists || rc=$?
    [[ $rc == 0 ]] || return "$rc"
    o="$(aws glue get-tables --database-name "$DB" --query "TableList[?Name=='$TABLE'].Name" --output text 2>/dev/null)" || return 2
    [[ -n "$o" && "$o" != None ]]
  }
  r035_bucket_exists() { local o; o="$(aws s3api list-buckets --query "Buckets[?Name=='$BUCKET'].Name" --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }

  ID_OK=0; ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" && [[ -n "$ACCOUNT" ]] && ID_OK=1
  BUCKET=""; [[ "$ID_OK" == 1 ]] && BUCKET="$(bucket_name 2>/dev/null)" || true
  if [[ "$ID_OK" != 1 || -z "$BUCKET" ]]; then
    td_left "could not check real AWS resources for $TD_DEMO (no usable AWS sign-in)" "Sign in (for example: aws login), then: $(td_cmd --all --yes)"
    TD_LEFT_N=$((TD_LEFT_N + 1))
  else
    [[ "$MODE" == all ]] && confirm_aws "$ACCOUNT" "deletes the demo-tagged workgroups $WG_V3 and $WG_DUCK, Glue $DB.$TABLE, bucket $BUCKET"
    for wg in "$WG_V3" "$WG_DUCK"; do
      td_item "$MODE" "Athena workgroup $wg ($REGION)" 'r035_wg_exists "$wg"' \
        'del_wg "$wg"' \
        "$AWSX athena delete-work-group --work-group $wg --recursive-delete-option"
    done
    td_item "$MODE" "Glue table $DB.$TABLE ($REGION)" r035_table_exists \
      del_table \
      "$AWSX glue delete-table --database-name $DB --name $TABLE"
    td_item "$MODE" "Glue database $DB ($REGION)" r035_db_exists \
      del_db \
      "$AWSX glue delete-database --name $DB"
    td_item "$MODE" "S3 bucket $BUCKET and its objects" r035_bucket_exists \
      del_bucket \
      "$AWSX s3 rb s3://$BUCKET --force"
  fi
  td_item "$MODE" "local results folder $OUT_DIR" '[[ -e "$OUT_DIR" ]]' 'rm -rf "$OUT_DIR"' "rm -rf \"$OUT_DIR\""
  td_emulator "$MODE"
  exit 0
fi

if [[ "$EMU" == "1" ]]; then use_emulator; else use_aws; fi

ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="$(bucket_name)"
if [[ "$EMU" == "0" ]]; then
  confirm_aws "$ACCOUNT" "deletes the demo-tagged workgroups $WG_V3 and $WG_DUCK, Glue $DB.$TABLE, bucket $BUCKET"
fi
for wg in "$WG_V3" "$WG_DUCK"; do del_wg "$wg"; done
if [[ "$EMU" == "0" ]]; then
  del_table
  del_db
  del_bucket
fi
rm -rf "$OUT_DIR"
info "Verify:"
aws athena list-work-groups --query "WorkGroups[?starts_with(Name, \`${PREFIX}-\`)].Name" --output text
if [[ "$EMU" == "0" ]]; then
  aws glue get-database --name "$DB" >/dev/null 2>&1 && warn "Database $DB still exists" || log "database gone"
  aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1 && warn "Bucket $BUCKET still exists" || log "bucket gone"
fi
ok "Teardown finished"
