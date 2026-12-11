#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything this demo can leave behind.
#
#   ./teardown.sh                   stop both Emulators (their in-memory resources vanish with them)
#   ./teardown.sh --remove-image    also remove the local 'aws-emulator' Docker image
#   ./teardown.sh --real-aws        also delete leftover S3/DynamoDB/SQS resources this demo created
#                                   (<name_prefix>-bucket|table|queue-<run id>) in your account
#                                   (asks first; use --profile/--region/--yes as in run.sh)
#   ./teardown.sh --check           read-only: report what exists (Emulators, image, real AWS), delete nothing
#   ./teardown.sh --all [--yes]     every mode: both Emulators, the image and real AWS leftovers (asks before deleting in AWS)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

REAL=0; IMG=0; YES=0; MODE_CHECK=0; MODE_ALL=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --real-aws) REAL=1 ;;
    --remove-image) IMG=1 ;;
    --check) MODE_CHECK=1 ;;
    --all) MODE_ALL=1; REAL=1; IMG=1 ;;
    --yes) YES=1 ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'." ;;
  esac
  shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
PORT1="$(cfg_port port 9297)"; PORT2="$(cfg_port second_port 9298)"; PREFIX="$(cfg_prefix)"
td_init "$HERE"

# --- teardown report helpers (used by --check and --all) -----------------------------------------
# td_guard SECS CMD... runs CMD with a time limit (macOS has no `timeout`); prints its stdout, returns 124 on timeout.
td_guard() {
  local secs="$1" out p i=0 rc=0; shift
  out="$(mktemp)"; "$@" >"$out" 2>/dev/null </dev/null & p=$!
  while kill -0 "$p" 2>/dev/null; do
    i=$((i + 1))
    if [[ $i -gt $((secs * 10)) ]]; then kill "$p" 2>/dev/null; sleep 0.2; kill -9 "$p" 2>/dev/null; wait "$p" 2>/dev/null || true; rm -f "$out"; return 124; fi
    sleep 0.1
  done
  wait "$p" || rc=$?; cat "$out"; rm -f "$out"; return "$rc"
}
DOCKER_STATE=""
# docker_up: exit 0 when the Docker engine answers within 10 s (result cached)
docker_up() {
  if [[ -z "$DOCKER_STATE" ]]; then
    if command -v docker >/dev/null 2>&1 && td_guard 10 docker info >/dev/null; then DOCKER_STATE=up; else DOCKER_STATE=down; fi
  fi
  [[ "$DOCKER_STATE" == up ]]
}
# emu_exists PORT: 0 = Emulator container or process exists, 1 = none, 2 = could not check (Docker not answering)
emu_exists() {
  local port="$1" pidf="$HOME/.aws/emulator/.demo-run/emulator-$1.pid" out
  if [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf")" 2>/dev/null; then return 0; fi
  command -v docker >/dev/null 2>&1 || return 1
  docker_up || return 2
  out="$(td_guard 10 docker ps -a --filter "name=^aws-emulator-${port}\$" --format '{{.Names}}')" || return 2
  [[ -n "$out" ]]
}
DOCKER_REPORTED=0
td_docker_unreachable() {
  [[ "$DOCKER_REPORTED" == 1 ]] && return 0
  DOCKER_REPORTED=1
  td_left "could not check local Docker containers for $TD_DEMO (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
}
# td_emulator PORT: --check reports it; --all stops it (a clean stop wipes all emulated resources)
td_emulator() {
  local port="$1" d rc=0
  d="AWS Emulator on port $port (Docker container aws-emulator-$port or local process)"
  emu_exists "$port" || rc=$?
  if [[ "$rc" == 1 ]]; then td_none "$d"; return 0; fi
  if [[ "$rc" == 2 ]]; then td_docker_unreachable; return 0; fi
  if [[ "$MODE_CHECK" == 1 ]]; then td_found "$d"; return 0; fi
  td_guard 60 "$SHARED/emulator/stop-emulator.sh" "$port" >/dev/null || true
  rc=0; emu_exists "$port" || rc=$?
  if [[ "$rc" == 1 ]]; then td_removed "$d"
  else td_left "$d" "docker rm -f aws-emulator-$port   # or, for a local process: kill \$(cat \"\$HOME/.aws/emulator/.demo-run/emulator-$port.pid\"); then rerun: $(td_cmd --all --yes)"; fi
}
# -------------------------------------------------------------------------------------------------

# td_image: the local Docker image the Emulator runs from (--all removes it; the next run rebuilds it)
td_image() {
  local img="${EMULATOR_IMAGE:-aws-emulator}" d out
  d="Docker image '$img'"
  if ! command -v docker >/dev/null 2>&1; then td_none "$d"; return 0; fi
  if ! docker_up; then td_docker_unreachable; return 0; fi
  out="$(td_guard 10 docker image ls -q "$img")" || { td_docker_unreachable; return 0; }
  if [[ -z "$out" ]]; then td_none "$d"; return 0; fi
  if [[ "$MODE_CHECK" == 1 ]]; then td_found "$d"; return 0; fi
  td_guard 60 docker image rm "$img" >/dev/null || true
  out="$(td_guard 10 docker image ls -q "$img")" || out="x"
  if [[ -z "$out" ]]; then td_removed "$d"; else td_left "$d" "docker rm -f aws-emulator-$PORT1 aws-emulator-$PORT2; docker image rm $img"; fi
}

# td_real_aws: leftover S3 buckets, DynamoDB tables and SQS queues this demo created. Names are listed by
# the "<prefix>-" prefix, then only the exact generated shape <prefix>-(bucket|table|queue)-<run id> is
# deleted (see generated_names in lib.sh). Lookalikes such as "<prefix>-bucket-prod" are reported and kept.
td_real_aws() {
  local PROFILE REGION EXPECTED IDENT ACCOUNT ARN LIST_B LIST_T LIST_Q BUCKETS TABLES QUEUES b t q n err ans confirmed=1
  PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"; REGION="${REGION_FLAG:-$(cfg_get region us-east-1)}"
  EXPECTED="$(cfg_expected_account)"
  r167_leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""
  local signin
  signin="Sign in to AWS (aws login), then: $(td_cmd --all --yes)"
  if [[ -n "$(endpoint_overrides)" ]]; then
    td_left "could not check AWS leftovers named ${PREFIX}-* (endpoint override set: $(endpoint_overrides | tr '\n' ' '))" "unset $(endpoint_overrides | tr '\n' ' '); then: $(td_cmd --all --yes)"
    return 0
  fi
  if ! IDENT="$(aws sts get-caller-identity --query '[Account,Arn]' --output text 2>&1)"; then
    td_left "could not check AWS leftovers named ${PREFIX}-* (not signed in: $(printf '%s' "$IDENT" | head -n 1))" "$signin"
    return 0
  fi
  read -r ACCOUNT ARN <<<"$IDENT" || true
  # Always say where this runs, also with --yes (as in scripted cleanup).
  log "AWS account $ACCOUNT (${ARN:-unknown identity}), Region $REGION"
  if [[ -n "$EXPECTED" && "$ACCOUNT" != "$EXPECTED" ]]; then
    td_left "AWS leftovers named ${PREFIX}-* not checked: signed in to account $ACCOUNT, but config expected_account is $EXPECTED" "Sign in to account $EXPECTED, then: $(td_cmd --all --yes)"
    return 0
  fi
  err=0
  LIST_B="$(aws s3api list-buckets --query "Buckets[?starts_with(Name, '${PREFIX}-')].Name" --output text 2>/dev/null)" || err=1
  LIST_T="$(aws dynamodb list-tables --region "$REGION" --query "TableNames[?starts_with(@, '${PREFIX}-')]" --output text 2>/dev/null)" || err=1
  LIST_Q="$(aws sqs list-queues --region "$REGION" --queue-name-prefix "${PREFIX}-" --query 'QueueUrls' --output text 2>/dev/null)" || err=1
  if [[ "$err" == 1 ]]; then
    td_left "could not list S3/DynamoDB/SQS resources named ${PREFIX}-* in $REGION (a list call failed)" "$signin"
    return 0
  fi
  [[ "$LIST_B" == "None" ]] && LIST_B=""; [[ "$LIST_T" == "None" ]] && LIST_T=""; [[ "$LIST_Q" == "None" ]] && LIST_Q=""
  # shellcheck disable=SC2086 # word splitting is wanted: the CLI text output is whitespace-separated names
  {
    BUCKETS="$(generated_names "$PREFIX" bucket $LIST_B)"
    TABLES="$(generated_names "$PREFIX" table $LIST_T)"
    QUEUES="$(generated_names "$PREFIX" queue $LIST_Q)"
    for n in $LIST_B $LIST_T $LIST_Q; do
      grep -qxF -- "$n" <<<"$BUCKETS"$'\n'"$TABLES"$'\n'"$QUEUES" ||
        td_kept "$n" "name does not match ${PREFIX}-(bucket|table|queue)-<run id>, so this demo did not create it"
    done
  }
  if [[ -z "$BUCKETS" ]]; then td_none "S3 buckets created by this demo (${PREFIX}-bucket-<run id>)"; fi
  if [[ -z "$TABLES" ]]; then td_none "DynamoDB tables created by this demo (${PREFIX}-table-<run id>) in $REGION"; fi
  if [[ -z "$QUEUES" ]]; then td_none "SQS queues created by this demo (${PREFIX}-queue-<run id>) in $REGION"; fi
  # Deleting in a real account needs a yes: --yes, or an answer here. Without one, report and delete nothing.
  if [[ "$MODE_CHECK" != 1 && -n "$BUCKETS$TABLES$QUEUES" ]]; then
    log "These will be deleted:"
    b="${BUCKETS//$'\n'/ }"; t="${TABLES//$'\n'/ }"; q="${QUEUES//$'\n'/ }"
    log "  buckets (with their objects): ${b:-none}"; log "  tables: ${t:-none}"; log "  queues: ${q:-none}"
    if [[ "$YES" != 1 ]]; then
      read -r -p "Delete these? [y/N] " ans || ans=""
      [[ "$ans" == "y" || "$ans" == "Y" ]] || confirmed=0
    fi
  fi
  for b in $BUCKETS; do
    n="S3 bucket $b"
    if [[ "$MODE_CHECK" == 1 ]]; then td_found "$n"; continue; fi
    if [[ "$confirmed" != 1 ]]; then td_left "$n" "$(td_cmd --all --yes)"; continue; fi
    aws s3 rm "s3://$b" --recursive >/dev/null 2>&1 || true
    aws s3api delete-bucket --bucket "$b" >/dev/null 2>&1 || true
    if aws s3api head-bucket --bucket "$b" >/dev/null 2>&1; then
      td_left "$n" "aws s3 rm s3://$b --recursive; aws s3api delete-bucket --bucket $b   # a versioned bucket also needs its versions deleted first"
    else td_removed "$n"; fi
  done
  for t in $TABLES; do
    n="DynamoDB table $t ($REGION)"
    if [[ "$MODE_CHECK" == 1 ]]; then td_found "$n"; continue; fi
    if [[ "$confirmed" != 1 ]]; then td_left "$n" "$(td_cmd --all --yes)"; continue; fi
    aws dynamodb delete-table --region "$REGION" --table-name "$t" >/dev/null 2>&1 || true
    if aws dynamodb describe-table --region "$REGION" --table-name "$t" --query 'Table.TableStatus' --output text 2>/dev/null | grep -q .; then
      td_left "$n (delete requested, still shutting down or failed)" "aws dynamodb delete-table --region $REGION --table-name $t"
    else td_removed "$n"; fi
  done
  for q in $QUEUES; do
    n="SQS queue $q"
    if [[ "$MODE_CHECK" == 1 ]]; then td_found "$n"; continue; fi
    if [[ "$confirmed" != 1 ]]; then td_left "$n" "$(td_cmd --all --yes)"; continue; fi
    if aws sqs delete-queue --region "$REGION" --queue-url "$q" >/dev/null 2>&1; then td_removed "$n"
    else td_left "$n" "aws sqs delete-queue --region $REGION --queue-url $q"; fi
  done
}

if [[ "$MODE_CHECK" == 1 || "$MODE_ALL" == 1 ]]; then
  require_cmd aws
  td_emulator "$PORT1"
  td_emulator "$PORT2"
  td_image
  td_real_aws
  exit 0
fi

info "Stopping Emulators on ports $PORT1 and $PORT2"
"$SHARED/emulator/stop-emulator.sh" "$PORT1"
"$SHARED/emulator/stop-emulator.sh" "$PORT2"

if [[ "$IMG" == "1" ]]; then
  info "Removing the Docker image"
  docker image rm "${EMULATOR_IMAGE:-aws-emulator}" >/dev/null 2>&1 && log "  removed" || log "  no image to remove"
fi

if [[ "$REAL" == "1" ]]; then
  require_cmd aws
  info "Looking for leftovers in your AWS account"
  td_real_aws
fi
ok "Teardown complete."
