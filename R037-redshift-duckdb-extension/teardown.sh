#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R037 teardown: remove EVERYTHING the demo created. Safe to run twice.
#
#   ./teardown.sh               real AWS (default): workgroup, namespace, security group, local files
#   ./teardown.sh --emulator    the Emulator's namespace and workgroup (add --stop-emulator to stop it)
#   ./teardown.sh --check       read-only: list what exists (real AWS, local files, Emulator), delete nothing
#   ./teardown.sh --all --yes   remove everything in every mode: real AWS, local venv and state, the Emulator
#
# Options: --profile NAME, --region NAME, --config FILE, --yes (real AWS and --all: do not ask), --stop-emulator
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=real; STOP=0; CHECK=0; ALL=0; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --stop-emulator) STOP=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --yes) YES=1 ;;
    --profile) R037_PROFILE="${2:?}"; shift ;;
    --region) R037_REGION="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
load_config
require_cmd aws

# ---- teardown report helpers (--check / --all) -------------------------------------------------------------
TD_WAIT=60      # seconds td_item waits for an asynchronous delete to finish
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

# demo_owns KIND NAME ARN -> 0 when the resource carries demo=$DEMO_TAG, else 1 with the reason. A name alone is not
# proof of ownership (name_prefix is operator-chosen), and namespace deletion takes no final snapshot.
demo_owns() {
  has_demo_tag "$3" && return 0
  warn "Not deleting $1 $2: it is not tagged demo=$DEMO_TAG, or its tags could not be read. If it is yours, delete it by hand."
  return 1
}
lg_owned() {
  [[ "$(aws_cmd logs list-tags-log-group --log-group-name "$1" --query 'tags.demo' --output text 2>/dev/null)" == "$DEMO_TAG" ]] && return 0
  warn "Not deleting log group $1: it is not tagged demo=$DEMO_TAG, or its tags could not be read."
  return 1
}

# --check / --all: one report line per thing the demo can create, in every mode.
if [[ "$CHECK" == 1 || "$ALL" == 1 ]]; then
  td_init "$HERE"
  RMODE=all; [[ "$CHECK" == 1 ]] && RMODE=check
  leave_emulator_env
  AWSX="aws${PROFILE:+ --profile $PROFILE} --region $REGION"
  r037_wg_exists() { local o; o="$(aws_cmd redshift-serverless list-workgroups --query "workgroups[?workgroupName=='$WG'].workgroupName" --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }
  r037_ns_exists() { local o; o="$(aws_cmd redshift-serverless list-namespaces --query "namespaces[?namespaceName=='$NS'].namespaceName" --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }
  # On a refusal TD_WAIT=0 stops td_item from polling for a delete that was never sent.
  r037_wg_delete() {
    demo_owns workgroup "$WG" "$(aws_cmd redshift-serverless get-workgroup --workgroup-name "$WG" --query workgroup.workgroupArn --output text)" || { TD_WAIT=0; return 1; }
    aws_cmd redshift-serverless delete-workgroup --workgroup-name "$WG"
  }
  r037_ns_delete() {
    demo_owns namespace "$NS" "$(aws_cmd redshift-serverless get-namespace --namespace-name "$NS" --query namespace.namespaceArn --output text)" || { TD_WAIT=0; return 1; }
    aws_cmd redshift-serverless delete-namespace --namespace-name "$NS"
  }
  # Audit log groups setup.sh created: deleted only when tagged demo=$DEMO_TAG.
  r037_lg_exists() { local o; o="$(aws_cmd logs describe-log-groups --log-group-name-prefix "$lg" --query "logGroups[?logGroupName=='$lg'].logGroupName" --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }
  r037_lg_delete() { lg_owned "$lg" || { TD_WAIT=0; return 1; }; aws_cmd logs delete-log-group --log-group-name "$lg"; }
  r037_sg_exists() { local o; o="$(aws_cmd ec2 describe-security-groups --filters "Name=group-id,Values=$sg" --query 'SecurityGroups[].GroupId' --output text 2>/dev/null)" || return 2; [[ -n "$o" && "$o" != None ]]; }
  # The security group is released a little after the workgroup's network interfaces go: retry for up to 5 minutes.
  r037_sg_delete() { local i; for i in $(seq 1 30); do aws_cmd ec2 delete-security-group --group-id "$sg" >/dev/null 2>&1 && return 0; sleep 10; done; return 1; }

  if ! aws_cmd sts get-caller-identity --query Account --output text >/dev/null 2>&1; then
    TD_LEFT_N=$((TD_LEFT_N + 1))
    td_left "could not check real AWS resources for $TD_DEMO (no usable AWS sign-in)" "Sign in (for example: aws login), then: $(td_cmd --all --yes)"
  else
    [[ "$RMODE" == all ]] && confirm_real "deletes, when tagged demo=$DEMO_TAG: workgroup $WG, namespace $NS (no final snapshot), security group $SG_NAME, audit log groups /aws/redshift/$NS/*"
    SG_IDS="$(aws_cmd ec2 describe-security-groups --filters "Name=group-name,Values=$SG_NAME" "Name=tag:demo,Values=$DEMO_TAG" --query 'SecurityGroups[].GroupId' --output text 2>/dev/null)" || SG_IDS="?"
    TD_WAIT=600
    td_item "$RMODE" "Redshift Serverless workgroup $WG ($REGION)" r037_wg_exists \
      r037_wg_delete \
      "If $WG is yours (tag demo=$DEMO_TAG): $AWSX redshift-serverless delete-workgroup --workgroup-name $WG   (wait until it is gone: $AWSX redshift-serverless list-workgroups; then delete the namespace and security group below)"
    td_item "$RMODE" "Redshift Serverless namespace $NS ($REGION)" r037_ns_exists \
      r037_ns_delete \
      "If $NS is yours (tag demo=$DEMO_TAG), first delete workgroup $WG and wait until it is gone, then: $AWSX redshift-serverless delete-namespace --namespace-name $NS"
    TD_WAIT=60
    for t in $LOG_TYPES; do
      lg="/aws/redshift/$NS/$t"; TD_WAIT=60
      td_item "$RMODE" "CloudWatch log group $lg ($REGION)" r037_lg_exists r037_lg_delete \
        "If $lg is yours (tag demo=$DEMO_TAG): $AWSX logs delete-log-group --log-group-name $lg"
    done
    TD_WAIT=60
    if [[ "$SG_IDS" == "?" ]]; then
      TD_LEFT_N=$((TD_LEFT_N + 1))
      td_left "could not check security group $SG_NAME ($REGION)" "$(td_cmd --all --yes)"
    elif [[ -z "$SG_IDS" || "$SG_IDS" == None ]]; then
      td_none "EC2 security group $SG_NAME ($REGION)"
    else
      for sg in $SG_IDS; do
        td_item "$RMODE" "EC2 security group $SG_NAME $sg ($REGION)" r037_sg_exists r037_sg_delete \
          "Delete the workgroup first (its network interfaces keep the group in use), then: $AWSX ec2 delete-security-group --group-id $sg"
      done
    fi
  fi

  # Local files: this demo's venv and state live in $CACHE_ROOT; out/ lives in the demo folder.
  # rm_owned refuses a path outside $CACHE_ROOT/*r037* or $HERE/out (R037_VENV and R037_STATE_DIR come from the environment).
  td_item "$RMODE" "local Python venv $VENV_DIR" '[[ -d "$VENV_DIR" ]]' 'rm_owned "$VENV_DIR"' "rm -rf \"$VENV_DIR\""
  td_item "$RMODE" "local state files $STATE_DIR" '[[ -d "$STATE_DIR" ]]' 'rm_owned "$STATE_DIR"' "rm -rf \"$STATE_DIR\""
  td_item "$RMODE" "local results folder $HERE/out" '[[ -e "$HERE/out" ]]' 'rm_owned "$HERE/out"' "rm -rf \"$HERE/out\""
  if [[ "$OUT_DIR" != "$HERE/out" && -e "$OUT_DIR" ]]; then
    td_kept "custom results folder $OUT_DIR" "outside this demo folder, so teardown does not delete it"
  fi
  td_emulator "$RMODE"
  exit 0
fi

if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || { info "No Emulator on port $EMULATOR_PORT; nothing to remove there."; rm_owned "$STATE_DIR" || true; exit 0; }
  use_emulator
else
  use_real
  confirm_real "deletes, when tagged demo=$DEMO_TAG: workgroup $WG, namespace $NS (no final snapshot), security group $SG_NAME, audit log groups /aws/redshift/$NS/*"
fi

exists_wg() { [[ -n "$(aws_cmd redshift-serverless list-workgroups --query "workgroups[?workgroupName=='$WG'].workgroupName" --output text)" ]]; }
exists_ns() { [[ -n "$(aws_cmd redshift-serverless list-namespaces --query "namespaces[?namespaceName=='$NS'].namespaceName" --output text)" ]]; }

if exists_wg; then
  if [[ "$MODE" != "emulator" ]]; then
    demo_owns workgroup "$WG" "$(aws_cmd redshift-serverless get-workgroup --workgroup-name "$WG" --query workgroup.workgroupArn --output text)" || exit 1
  fi
  info "Deleting workgroup $WG"
  aws_cmd redshift-serverless delete-workgroup --workgroup-name "$WG" >/dev/null
fi
for i in $(seq 1 120); do exists_wg || break; sleep 5; done
exists_wg && die "Workgroup $WG is still deleting. Run ./teardown.sh again in a minute."

if exists_ns; then
  if [[ "$MODE" != "emulator" ]]; then
    demo_owns namespace "$NS" "$(aws_cmd redshift-serverless get-namespace --namespace-name "$NS" --query namespace.namespaceArn --output text)" || exit 1
  fi
  info "Deleting namespace $NS (no final snapshot)"
  aws_cmd redshift-serverless delete-namespace --namespace-name "$NS" >/dev/null
fi
for i in $(seq 1 120); do exists_ns || break; sleep 5; done
exists_ns && die "Namespace $NS is still deleting. Run ./teardown.sh again in a minute."

if [[ "$MODE" == "real" ]]; then
  SGS="$(aws_cmd ec2 describe-security-groups --filters "Name=group-name,Values=$SG_NAME" "Name=tag:demo,Values=$DEMO_TAG" --query 'SecurityGroups[].GroupId' --output text)"
  for sg in $SGS; do
    info "Deleting security group $sg"
    ok_del=0
    for i in $(seq 1 30); do
      if aws_cmd ec2 delete-security-group --group-id "$sg" >/dev/null 2>&1; then ok_del=1; break; fi
      sleep 10  # the workgroup's network interfaces release a little after it is gone
    done
    [[ "$ok_del" == "1" ]] || die "Could not delete security group $sg yet. Run ./teardown.sh again in a few minutes."
  done
  for t in $LOG_TYPES; do
    lg="/aws/redshift/$NS/$t"
    if [[ -n "$(aws_cmd logs describe-log-groups --log-group-name-prefix "$lg" --query "logGroups[?logGroupName=='$lg'].logGroupName" --output text)" ]]; then
      lg_owned "$lg" || continue
      info "Deleting log group $lg"; aws_cmd logs delete-log-group --log-group-name "$lg"
    fi
  done
fi

rm_owned "$STATE_DIR" || true
[[ "$OUT_DIR" == "$HERE/out" && -e "$OUT_DIR" ]] && rm_owned "$OUT_DIR"
if [[ "$MODE" == "emulator" && "$STOP" == "1" ]]; then "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT"; fi
ok "Teardown complete: no workgroup, namespace or security group named $PREFIX-* remains."
