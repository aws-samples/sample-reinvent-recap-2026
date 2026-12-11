#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove what this demo created.
#
#   ./teardown.sh                  stop the local server and any Emulator this demo started
#   ./teardown.sh --real-aws       also delete the Web Function (with all its revisions and endpoints)
#                                  and the execution role the CLI created (awscli-lambdaweb-<name>)
#                                  Options: --profile NAME --region NAME --config FILE --yes
#   ./teardown.sh --check          read-only: report what exists (local server, Emulator, AWS), delete nothing
#   ./teardown.sh --all [--yes]    tear down every mode: local server, Emulator, and in AWS the Web Function,
#                                  the role and the function's log groups (the shared deploy bucket is kept)
#
# Not deleted: the versioned S3 deploy bucket (awscli-lambdaweb-<account>-<region>-an). Every Web
# Function deployed with the CLI in that Region shares it. Plain --real-aws also keeps the log group
# /aws/lambda/web/<name> (--all deletes it).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

REAL=0; YES=0; MODE_CHECK=0; MODE_ALL=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --real-aws) REAL=1 ;;
    --check) MODE_CHECK=1 ;;
    --all) MODE_ALL=1; REAL=1 ;;
    --yes) YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'." ;;
  esac; shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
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

# Names and Region, resolved the same way for every path below.
NAME="$(cfg_get function_name r166-web-dashboard)"
PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"; REGION="${REGION_FLAG:-$(cfg_get region us-east-1)}"
# Same checks as deploy.sh: these values reach the AWS CLI and name what gets deleted.
[[ "$NAME" =~ ^[A-Za-z0-9]([A-Za-z0-9_-]{0,62}[A-Za-z0-9])$ ]] || die "function_name '$NAME' must be 2-64 letters, digits, - or _, and not start or end with - or _."
[[ "$REGION" =~ ^[a-z]{2}-[a-z]+-[0-9]$ ]] || die "region '$REGION' does not look like an AWS Region."
ROLE="awscli-lambdaweb-$NAME"
PORT="$(cfg_get emulator_port 9297)"

# demo_pid: print the pid in out/local.pid only when it is alive and is this demo's node process.
# After a reboot or crash the number can belong to an unrelated process, which must not be killed.
demo_pid() {
  local pid cmd
  [[ -f "$HERE/out/local.pid" ]] || return 1
  pid="$(cat "$HERE/out/local.pid")"
  [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null || return 1
  cmd="$(ps -p "$pid" -o command= 2>/dev/null || true)"
  case "$cmd" in *node*index.js*) printf '%s\n' "$pid" ;; *) return 1 ;; esac
}

# The local server started by run.sh (out/local.pid).
td_local_server() {
  local d="local demo server (pid file $HERE/out/local.pid)" pid=""
  pid="$(demo_pid || true)"
  if [[ -n "$pid" ]]; then
    if [[ "$MODE_CHECK" == 1 ]]; then td_found "$d, running as pid $pid"; return 0; fi
    kill "$pid" 2>/dev/null || true
    sleep 1
    if kill -0 "$pid" 2>/dev/null; then td_left "$d, pid $pid" "kill -9 $pid"; return 0; fi
    rm -f "$HERE/out/local.pid"
    td_removed "$d, was pid $pid"
  else
    [[ "$MODE_CHECK" == 1 ]] || rm -f "$HERE/out/local.pid"
    td_none "$d"
  fi
}

# aws_exists KIND CMD...: 0 exists, 1 does not exist, 2 could not tell. Error text is left in $AWS_ERR.
AWS_ERR=""
aws_exists() {
  local out rc=0; shift
  out="$("$@" 2>&1)" || rc=$?
  if [[ "$rc" == 0 ]]; then return 0; fi
  AWS_ERR="$(printf '%s' "$out" | head -n 1)"
  case "$out" in *NotFound*|*NoSuchEntity*|*"does not exist"*|*"cannot be found"*) return 1 ;; esac
  return 2
}

td_aws() {
  local a_desc rc ARNS p arn steps wl_desc bucket groups g
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""
  local signin="Sign in to AWS (aws login), then: $(td_cmd --all --yes)"
  local ACCOUNT
  if ! ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>&1)"; then
    td_left "could not check AWS resources for $TD_DEMO (not signed in: $(printf '%s' "$ACCOUNT" | head -n 1))" "$signin"
    return 0
  fi
  if [[ "$MODE_CHECK" != 1 && "$YES" != "1" ]]; then
    log "Account $ACCOUNT, Region $REGION. This deletes Web Function '$NAME' (all revisions and endpoints), IAM role '$ROLE' and the function's log groups."
    read -r -p "Delete them? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."
  fi

  # 1. Web Function
  a_desc="Lambda Web Function $NAME ($REGION)"
  rc=0; aws_exists x aws lambda-web get-web-function --region "$REGION" --function-name "$NAME" || rc=$?
  if [[ "$rc" == 1 ]]; then td_none "$a_desc"
  elif [[ "$rc" == 2 ]]; then td_left "could not check $a_desc ($AWS_ERR)" "$signin"
  elif [[ "$MODE_CHECK" == 1 ]]; then td_found "$a_desc"
  else
    aws lambda-web delete-web-function --region "$REGION" --function-name "$NAME" >/dev/null 2>&1 || true
    rc=0; aws_exists x aws lambda-web get-web-function --region "$REGION" --function-name "$NAME" || rc=$?
    if [[ "$rc" == 1 ]]; then td_removed "$a_desc"
    else td_left "$a_desc" "aws lambda-web delete-web-function --region $REGION --function-name $NAME"; fi
  fi

  # 2. Execution role created by the CLI
  a_desc="IAM role $ROLE"
  rc=0; aws_exists x aws iam get-role --role-name "$ROLE" || rc=$?
  if [[ "$rc" == 1 ]]; then td_none "$a_desc"
  elif [[ "$rc" == 2 ]]; then td_left "could not check $a_desc ($AWS_ERR)" "$signin"
  elif [[ "$MODE_CHECK" == 1 ]]; then td_found "$a_desc"
  else
    ARNS="$(aws iam list-attached-role-policies --role-name "$ROLE" --query 'AttachedPolicies[].PolicyArn' --output text 2>/dev/null || true)"
    steps=""
    for arn in $ARNS; do
      aws iam detach-role-policy --role-name "$ROLE" --policy-arn "$arn" >/dev/null 2>&1 || true
      steps="$steps aws iam detach-role-policy --role-name $ROLE --policy-arn $arn;"
    done
    for p in $(aws iam list-role-policies --role-name "$ROLE" --query 'PolicyNames[]' --output text 2>/dev/null || true); do
      aws iam delete-role-policy --role-name "$ROLE" --policy-name "$p" >/dev/null 2>&1 || true
      steps="$steps aws iam delete-role-policy --role-name $ROLE --policy-name $p;"
    done
    aws iam delete-role --role-name "$ROLE" >/dev/null 2>&1 || true
    rc=0; aws_exists x aws iam get-role --role-name "$ROLE" || rc=$?
    if [[ "$rc" == 1 ]]; then td_removed "$a_desc"
    else td_left "$a_desc" "${steps# } aws iam delete-role --role-name $ROLE   # delete the Web Function first if it still exists"; fi
  fi

  # 3. Log groups /aws/lambda/web/<name> (and /aws/lambda/web/<name>.<suffix>), kept by the old teardown
  groups="$(aws logs describe-log-groups --region "$REGION" --log-group-name-prefix "/aws/lambda/web/$NAME" \
    --query 'logGroups[].logGroupName' --output text 2>/dev/null | tr '\t' '\n' | awk -v n="/aws/lambda/web/$NAME" '$0==n || index($0, n".")==1')" || groups=""
  if [[ -z "$groups" ]]; then td_none "CloudWatch log groups /aws/lambda/web/$NAME* ($REGION)"
  else
    for g in $groups; do
      a_desc="CloudWatch log group $g ($REGION)"
      if [[ "$MODE_CHECK" == 1 ]]; then td_found "$a_desc"; continue; fi
      aws logs delete-log-group --region "$REGION" --log-group-name "$g" >/dev/null 2>&1 || true
      if [[ -z "$(aws logs describe-log-groups --region "$REGION" --log-group-name-prefix "$g" --query "logGroups[?logGroupName=='$g'].logGroupName" --output text 2>/dev/null)" ]]; then
        td_removed "$a_desc"
      else td_left "$a_desc" "aws logs delete-log-group --region $REGION --log-group-name $g"; fi
    done
  fi

  # 4. Shared deploy bucket: used by every Web Function the CLI deployed in this Region
  bucket="awscli-lambdaweb-$ACCOUNT-$REGION-an"
  if aws s3api head-bucket --bucket "$bucket" >/dev/null 2>&1; then
    td_kept "S3 deploy bucket $bucket" "shared by every CLI-deployed Web Function in $REGION, costs almost nothing; empty and delete it only if you no longer deploy Web Functions here"
  else td_none "S3 deploy bucket $bucket"; fi
}

if [[ "$MODE_CHECK" == 1 || "$MODE_ALL" == 1 ]]; then
  require_cmd aws
  td_local_server
  td_emulator "$PORT"
  td_aws
  [[ "$MODE_CHECK" == 1 ]] || rm -f "$HERE/out/url.txt" "$HERE/out/dashboard-url.txt"
  exit 0
fi

if [[ -f "$HERE/out/local.pid" ]]; then
  pid="$(demo_pid || true)"
  if [[ -n "$pid" ]]; then info "Stopping the local server (pid $pid)"; kill "$pid" || true
  else log "  out/local.pid does not point at this demo's running server; nothing stopped"; fi
  rm -f "$HERE/out/local.pid"
fi
"$SHARED/emulator/stop-emulator.sh" "$PORT" || true

if [[ "$REAL" == "1" ]]; then
  require_cmd aws
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""
  ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>&1)" \
    || die "Could not check AWS (not signed in?): $(printf '%s' "$ACCOUNT" | head -n 1). Nothing was deleted. Sign in, then rerun ./teardown.sh --real-aws."
  log "Account $ACCOUNT, Region $REGION. This deletes Web Function '$NAME' (all revisions and endpoints) and IAM role '$ROLE' if the CLI created it."
  if [[ "$YES" != "1" ]]; then read -r -p "Delete them? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled."; fi

  # Say "no X" only on a NotFound answer. Any other error (expired login, AccessDenied) stops here,
  # so a public endpoint is never reported as gone while it still exists.
  rc=0; aws_exists x aws lambda-web get-web-function --function-name "$NAME" || rc=$?
  case "$rc" in
    0) aws lambda-web delete-web-function --function-name "$NAME"; log "  deleted Web Function $NAME" ;;
    1) log "  no Web Function named $NAME" ;;
    *) die "Could not check Web Function $NAME: $AWS_ERR. It may still be live. Fix access, then rerun ./teardown.sh --real-aws." ;;
  esac
  rc=0; aws_exists x aws iam get-role --role-name "$ROLE" || rc=$?
  case "$rc" in
    0)
      for arn in $(aws iam list-attached-role-policies --role-name "$ROLE" --query 'AttachedPolicies[].PolicyArn' --output text); do
        aws iam detach-role-policy --role-name "$ROLE" --policy-arn "$arn"
      done
      for p in $(aws iam list-role-policies --role-name "$ROLE" --query 'PolicyNames[]' --output text); do
        aws iam delete-role-policy --role-name "$ROLE" --policy-name "$p"
      done
      aws iam delete-role --role-name "$ROLE"
      log "  deleted IAM role $ROLE" ;;
    1) log "  no IAM role named $ROLE" ;;
    *) die "Could not check IAM role $ROLE: $AWS_ERR. Fix access, then rerun ./teardown.sh --real-aws." ;;
  esac
  rm -f "$HERE/out/url.txt" "$HERE/out/dashboard-url.txt"
fi
ok "Teardown complete."
