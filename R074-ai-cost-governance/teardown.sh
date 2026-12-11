#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Delete what deploy.sh created: the AI cost budget, the SQS inbox and the SNS topic.
#   ./teardown.sh [--emulator] [--profile NAME] [--region NAME] [--config FILE] [--yes]
#   ./teardown.sh --check      read-only: list what exists (real AWS, Emulator, local files), delete nothing
#   ./teardown.sh --all --yes  remove everything in every mode: real AWS, Emulator (and stop it), local files
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=real; YES=0; CHECK=0; ALL=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --yes) YES=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
td_init "$HERE"
require_cmd aws

# td_limited SECONDS CMD... -> runs CMD, prints its stdout, gives up (exit 124) after SECONDS. macOS has no `timeout`.
td_limited() {
  local secs="$1" f p i=0 rc; shift
  f="$(mktemp "${TMPDIR:-/tmp}/r074-td.XXXXXX")"
  "$@" >"$f" 2>/dev/null & p=$!
  while kill -0 "$p" 2>/dev/null; do
    if [[ "$i" -ge $((secs * 10)) ]]; then
      kill "$p" 2>/dev/null || true; sleep 0.2; kill -9 "$p" 2>/dev/null || true
      wait "$p" 2>/dev/null || true; rm -f "$f"; return 124
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$p" && rc=0 || rc=$?
  cat "$f"; rm -f "$f"; return "$rc"
}
docker_usable() { command -v docker >/dev/null 2>&1 && td_limited 10 docker info >/dev/null; }
EMU_NAME="aws-emulator-${EMULATOR_PORT}"
DOCKER_LEFT_DESC="could not check local Docker containers for R074-ai-cost-governance (Docker not running)"

# --- real AWS: budget, queue, topic (the same identifiers are used to check and to delete) -------
# Each lookup returns 0 (exists), 1 (not there) or 2 (could not tell).
budget_exists() {
  local out
  out="$(aws budgets describe-budget --account-id "$ACC" --budget-name "$BUDGET_NAME" 2>&1)" && return 0
  printf '%s' "$out" | grep -q NotFoundException && return 1
  return 2
}
queue_url() {
  local out
  out="$(aws sqs get-queue-url --queue-name "$QUEUE_NAME" --query QueueUrl --output text 2>&1)" && { QURL="$out"; return 0; }
  printf '%s' "$out" | grep -qE 'NonExistentQueue|does not exist' && return 1
  return 2
}
topic_arn() {
  TARN="$(aws sns list-topics --query "Topics[?ends_with(TopicArn, ':$TOPIC_NAME')].TopicArn | [0]" --output text 2>/dev/null)" || return 2
  [[ -n "$TARN" && "$TARN" != "None" ]]
}

# resources WHERE ACTION   (WHERE: "real AWS" or "Emulator"; ACTION: check or delete). Needs AWS env set.
resources() {
  local where="$1" action="$2" rc region="${AWS_REGION:-}" prof=""
  [[ -n "${AWS_PROFILE:-}" && "$where" == "real AWS" ]] && prof=" --profile $AWS_PROFILE"
  local ctx="$where, $region"
  budget_exists && rc=0 || rc=$?
  # A resource with our name but not our ownership tag is never deleted (deploy.sh refuses to create over one too).
  if [[ "$rc" == 0 ]] && ! owned budget "$BUDGET_NAME" "$ACC"; then rc=3; fi
  case "$rc:$action" in
    3:*)      td_kept "AWS Budget $BUDGET_NAME ($ctx)" "not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}, so not ours; if it is yours: aws budgets delete-budget --account-id $ACC --budget-name $BUDGET_NAME$prof" ;;
    0:check)  td_found "AWS Budget $BUDGET_NAME ($ctx)" ;;
    0:delete) if aws budgets delete-budget --account-id "$ACC" --budget-name "$BUDGET_NAME"; then td_removed "AWS Budget $BUDGET_NAME ($ctx)"
              else td_left "AWS Budget $BUDGET_NAME ($ctx)" "aws budgets delete-budget --account-id $ACC --budget-name $BUDGET_NAME$prof"; fi ;;
    1:*)      td_none "AWS Budget $BUDGET_NAME ($ctx)" ;;
    *)        if [[ "$where" == Emulator ]]; then td_none "AWS Budget $BUDGET_NAME ($ctx)"; else td_left "could not check AWS Budget $BUDGET_NAME ($ctx)" "Check your AWS sign-in, then: $(td_cmd --all --yes)"; fi ;;
  esac
  queue_url && rc=0 || rc=$?
  if [[ "$rc" == 0 ]] && ! owned queue "$QURL"; then rc=3; fi
  case "$rc:$action" in
    3:*)      td_kept "SQS queue $QUEUE_NAME ($ctx)" "not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}, so not ours; if it is yours: aws sqs delete-queue --queue-url $QURL --region $region$prof" ;;
    0:check)  td_found "SQS queue $QUEUE_NAME ($ctx)" ;;
    0:delete) if aws sqs delete-queue --queue-url "$QURL"; then td_removed "SQS queue $QUEUE_NAME ($ctx)"
              else td_left "SQS queue $QUEUE_NAME ($ctx)" "aws sqs delete-queue --queue-url $QURL --region $region$prof"; fi ;;
    1:*)      td_none "SQS queue $QUEUE_NAME ($ctx)" ;;
    *)        if [[ "$where" == Emulator ]]; then td_none "SQS queue $QUEUE_NAME ($ctx)"; else td_left "could not check SQS queue $QUEUE_NAME ($ctx)" "Check your AWS sign-in, then: $(td_cmd --all --yes)"; fi ;;
  esac
  topic_arn && rc=0 || rc=$?
  if [[ "$rc" == 0 ]] && ! owned topic "$TARN"; then rc=3; fi
  case "$rc:$action" in
    3:*)      td_kept "SNS topic $TOPIC_NAME ($ctx)" "not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}, so not ours; if it is yours: aws sns delete-topic --topic-arn $TARN --region $region$prof" ;;
    0:check)  td_found "SNS topic $TOPIC_NAME ($ctx)" ;;
    0:delete) if aws sns delete-topic --topic-arn "$TARN"; then td_removed "SNS topic $TOPIC_NAME ($ctx)"
              else td_left "SNS topic $TOPIC_NAME ($ctx)" "aws sns delete-topic --topic-arn $TARN --region $region$prof"; fi ;;
    1:*)      td_none "SNS topic $TOPIC_NAME ($ctx)" ;;
    *)        if [[ "$where" == Emulator ]]; then td_none "SNS topic $TOPIC_NAME ($ctx)"; else td_left "could not check SNS topic $TOPIC_NAME ($ctx)" "Check your AWS sign-in, then: $(td_cmd --all --yes)"; fi ;;
  esac
}

real_pass() { # ACTION
  use_real_aws
  if ! ACC="$(account_id 2>/dev/null)" || [[ -z "$ACC" ]]; then
    td_left "could not check real AWS for R074-ai-cost-governance (not signed in)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
    return 0
  fi
  log "Account $ACC (real AWS, ${AWS_REGION}). Budget $BUDGET_NAME, queue $QUEUE_NAME, topic $TOPIC_NAME."
  resources "real AWS" "$1"
}

# --- Emulator: resources inside it, then the container itself ------------------------------------
emulator_pass() { # ACTION   (never starts an Emulator)
  local action="$1"
  if emulator_healthy "$EMULATOR_PORT"; then
    ( source "$HERE/emulator/emulator-env.sh" "$EMULATOR_PORT"
      ACC="$(account_id 2>/dev/null || true)"
      if [[ -n "$ACC" ]]; then resources "Emulator" "$action"
      else td_left "could not check the Emulator on port $EMULATOR_PORT for R074-ai-cost-governance" "$(td_cmd --all --yes)"; fi )
  else
    log "No Emulator answering on port $EMULATOR_PORT."
  fi
  [[ "$action" == delete && "$ALL" != 1 ]] && return 0
  emulator_container "$action"
}

emulator_container() { # ACTION: check | delete (stops the container and any native process)
  local action="$1" names pidf pid
  pidf="${EMULATOR_RUN_DIR:-$HOME/.aws/emulator/.demo-run}/emulator-$EMULATOR_PORT.pid"
  if ! docker_usable; then
    if emulator_healthy "$EMULATOR_PORT"; then
      if [[ "$action" == check ]]; then td_found "Emulator on port $EMULATOR_PORT (answering; Docker not reachable from here)"
      else td_left "Emulator on port $EMULATOR_PORT (Docker not reachable from here)" "docker stop $EMU_NAME"; fi
    else
      td_left "$DOCKER_LEFT_DESC" "Start Docker Desktop, then: $(td_cmd --all --yes)"
    fi
    return 0
  fi
  names="$(td_limited 10 docker ps -a --filter "name=^${EMU_NAME}\$" --format '{{.Names}}' || true)"
  if [[ "$names" == *"$EMU_NAME"* ]]; then
    if [[ "$action" == check ]]; then td_found "Emulator container $EMU_NAME (port $EMULATOR_PORT)"; return 0; fi
    td_limited 60 docker stop "$EMU_NAME" >/dev/null || true
    names="$(td_limited 10 docker ps -a --filter "name=^${EMU_NAME}\$" --format '{{.Names}}' || true)"
    if [[ "$names" == *"$EMU_NAME"* ]]; then td_left "Emulator container $EMU_NAME (port $EMULATOR_PORT)" "docker stop $EMU_NAME"
    else td_removed "Emulator container $EMU_NAME (port $EMULATOR_PORT)"; fi
  else
    td_none "Emulator container $EMU_NAME (port $EMULATOR_PORT)"
  fi
  if [[ -f "$pidf" ]] && is_emulator_pid "$(cat "$pidf")"; then
    pid="$(cat "$pidf")"
    if [[ "$action" == check ]]; then td_found "Emulator process $pid (port $EMULATOR_PORT)"
    else
      kill -TERM "$pid" 2>/dev/null || true; rm -f "$pidf"
      if kill -0 "$pid" 2>/dev/null; then td_left "Emulator process $pid (port $EMULATOR_PORT)" "kill $pid"; else td_removed "Emulator process $pid (port $EMULATOR_PORT)"; fi
    fi
  fi
}

# --- local files -----------------------------------------------------------------------------------
local_pass() { # ACTION
  if [[ -e "$HERE/out" ]]; then
    if [[ "$1" == check ]]; then td_found "local scratch folder $HERE/out"
    elif rm -rf "$HERE/out"; then td_removed "local scratch folder $HERE/out"
    else td_left "local scratch folder $HERE/out" "rm -rf \"$HERE/out\""; fi
  else
    td_none "local scratch folder $HERE/out"
  fi
}

# --- run -----------------------------------------------------------------------------------------
if [[ "$CHECK" == 1 ]]; then
  real_pass check
  emulator_pass check
  local_pass check
  exit 0
fi

# real_target -> "account N, Region R" for the confirmation prompt, so you see where deletes go.
real_target() {
  local acc
  ( use_real_aws
    acc="$(account_id 2>/dev/null || true)"
    printf 'account %s, Region %s' "${acc:-unknown (not signed in)}" "$AWS_REGION" )
}

if [[ "$ALL" == 1 ]]; then
  if [[ "$YES" != "1" ]]; then read -r -p "Delete the budget, queue, topic ($(real_target)), Emulator and local files? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."; fi
  real_pass delete
  emulator_pass delete
  local_pass delete
  ok "Teardown complete."
  exit 0
fi

if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || { log "No Emulator running; nothing to delete."; rm -rf "$HERE/out"; exit 0; }
  emulator_pass delete
else
  if [[ "$YES" != "1" ]]; then read -r -p "Delete budget $BUDGET_NAME, queue $QUEUE_NAME and topic $TOPIC_NAME in $(real_target)? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."; fi
  real_pass delete
fi
rm -rf "$HERE/out"
ok "Teardown complete."
