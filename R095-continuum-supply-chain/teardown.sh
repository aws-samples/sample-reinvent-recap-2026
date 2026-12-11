#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything R095 created: the exception, the policy (real AWS), the Emulator container on your
# port and any leftover scratch copies of the sample app. Safe to run twice.
#
#   ./teardown.sh [--yes] [--profile NAME] [--region NAME] [--config FILE] [--keep-cscf]
#   ./teardown.sh --check        read-only: list what exists, delete nothing
#   ./teardown.sh --all --yes    same removal, reported line by line (for scripted cleanup)
#
# The cscf client cache (~/.cache/sample-reinvent-recap-2026/r095-cscf) is removed unless --keep-cscf.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
YES=0; KEEP_CSCF=0; CHECK=0; PROFILE_ARG=""; REGION_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --keep-cscf) KEEP_CSCF=1 ;;
    --check) CHECK=1 ;;
    --all) ;;   # teardown already removes every mode; the flag is accepted for scripted cleanup
    --profile) PROFILE_ARG="${2:?}"; shift ;;
    --region) REGION_ARG="${2:?}"; shift ;;
    --config) export CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
[[ -z "$PROFILE_ARG" ]] || PROFILE="$PROFILE_ARG"
[[ -z "$REGION_ARG" ]] || REGION="$REGION_ARG"
td_init "$HERE"
ACTION=delete; [[ "$CHECK" == 1 ]] && ACTION=check

# td_limited SECONDS CMD... -> runs CMD, prints its stdout, gives up (exit 124) after SECONDS. macOS has no `timeout`.
td_limited() {
  local secs="$1" f p i=0 rc; shift
  f="$(mktemp "${TMPDIR:-/tmp}/r095-td.XXXXXX")"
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

if [[ "$ACTION" == delete && "$YES" != "1" ]]; then
  printf 'Delete policy %s and exception %s in %s, and stop the Emulator on port %s? [y/N] ' "$POLICY_NAME" "$EXCEPTION_NAME" "$REGION" "$EMULATOR_PORT" >&2
  read -r reply; [[ "$reply" == "y" || "$reply" == "Y" ]] || die "Cancelled."
fi

# --- real AWS: exception first, then the policy it points at -------------------------------------
real_pass() {
  local eid pid prof=""
  if ! command -v aws >/dev/null 2>&1; then
    td_left "could not check real AWS for R095-continuum-supply-chain (aws CLI not found)" "Install the AWS CLI, then: $(td_cmd --all --yes)"; return 0
  fi
  [[ -n "$PROFILE" ]] && prof=" --profile $(q "$PROFILE")"
  ( use_real
    if ! aws sts get-caller-identity >/dev/null 2>&1; then
      td_left "could not check real AWS for R095-continuum-supply-chain (not signed in)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
      exit 0
    fi
    eid="$(find_exception_id)"
    if [[ -z "$eid" ]]; then td_none "Continuum exception $EXCEPTION_NAME ($REGION)"
    elif [[ "$ACTION" == check ]]; then td_found "Continuum exception $EXCEPTION_NAME ($eid, $REGION)"
    else
      aws continuum delete-supply-chain-policy-exception --id "$eid" >/dev/null 2>&1 || true
      if [[ -z "$(find_exception_id)" ]]; then td_removed "Continuum exception $EXCEPTION_NAME ($eid, $REGION)"
      else td_left "Continuum exception $EXCEPTION_NAME ($eid, $REGION)" "aws continuum delete-supply-chain-policy-exception --id $(q "$eid") --region $(q "$REGION")$prof"; fi
    fi
    pid="$(find_policy_id)"
    if [[ -z "$pid" ]]; then td_none "Continuum policy $POLICY_NAME ($REGION)"
    elif [[ "$ACTION" == check ]]; then td_found "Continuum policy $POLICY_NAME ($pid, $REGION)"
    else
      aws continuum delete-supply-chain-policy --id "$pid" >/dev/null 2>&1 || true
      if [[ -z "$(find_policy_id)" ]]; then td_removed "Continuum policy $POLICY_NAME ($pid, $REGION)"
      else td_left "Continuum policy $POLICY_NAME ($pid, $REGION)" "aws continuum delete-supply-chain-policy --id $(q "$pid") --region $(q "$REGION")$prof"; fi
    fi )
}

# --- Emulator container --------------------------------------------------------------------------
emulator_pass() {
  local names pidf pid
  pidf="${EMULATOR_RUN_DIR:-$HOME/.aws/emulator/.demo-run}/emulator-$EMULATOR_PORT.pid"
  if ! docker_usable; then
    if emulator_healthy "$EMULATOR_PORT"; then
      if [[ "$ACTION" == check ]]; then td_found "Emulator on port $EMULATOR_PORT (answering; Docker not reachable from here)"
      else td_left "Emulator on port $EMULATOR_PORT (Docker not reachable from here)" "docker stop $EMU_NAME"; fi
    else
      td_left "could not check local Docker containers for R095-continuum-supply-chain (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
    fi
    return 0
  fi
  names="$(td_limited 10 docker ps -a --filter "name=^${EMU_NAME}\$" --format '{{.Names}}' || true)"
  if [[ "$names" == *"$EMU_NAME"* ]]; then
    if [[ "$ACTION" == check ]]; then td_found "Emulator container $EMU_NAME (port $EMULATOR_PORT)"
    else
      td_limited 60 docker stop "$EMU_NAME" >/dev/null || true
      names="$(td_limited 10 docker ps -a --filter "name=^${EMU_NAME}\$" --format '{{.Names}}' || true)"
      if [[ "$names" == *"$EMU_NAME"* ]]; then td_left "Emulator container $EMU_NAME (port $EMULATOR_PORT)" "docker stop $EMU_NAME"
      else td_removed "Emulator container $EMU_NAME (port $EMULATOR_PORT)"; fi
    fi
  else
    td_none "Emulator container $EMU_NAME (port $EMULATOR_PORT)"
  fi
  pid=""; [[ -f "$pidf" ]] && pid="$(cat "$pidf")"
  # Only a live process that is still the Emulator: a stale pid file may point at a reused PID.
  if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && [[ "$(ps -p "$pid" -o comm= 2>/dev/null)" == *aws-emulator* ]]; then
    if [[ "$ACTION" == check ]]; then td_found "Emulator process $pid (port $EMULATOR_PORT)"
    else
      kill -TERM "$pid" 2>/dev/null || true; rm -f "$pidf"
      if kill -0 "$pid" 2>/dev/null; then td_left "Emulator process $pid (port $EMULATOR_PORT)" "kill $pid"; else td_removed "Emulator process $pid (port $EMULATOR_PORT)"; fi
    fi
  fi
}

# --- local files: scratch copies and the cscf client cache ---------------------------------------
local_pass() {
  local d n=0 bad=0
  for d in "${TMPDIR:-/tmp}"/r095-app.* "${TMPDIR:-/tmp}"/r095-pol.*; do
    [[ -d "$d" ]] || continue
    n=$((n + 1))
    if [[ "$ACTION" == check ]]; then td_found "scratch folder $d"
    elif rm -rf "$d" && [[ ! -e "$d" ]]; then td_removed "scratch folder $d"
    else td_left "scratch folder $d" "rm -rf \"$d\""; bad=1; fi
  done
  [[ "$n" == 0 ]] && td_none "scratch copies of the sample app (${TMPDIR:-/tmp}/r095-app.*, r095-pol.*)"
  if [[ ! -d "$CSCF_HOME" ]]; then td_none "cscf client install $CSCF_HOME"
  elif [[ "$ACTION" == check ]]; then td_found "cscf client install $CSCF_HOME"
  elif [[ "$KEEP_CSCF" == 1 ]]; then td_kept "cscf client install $CSCF_HOME" "kept because of --keep-cscf; remove with: rm -rf \"$CSCF_HOME\""
  elif rm -rf "$CSCF_HOME" && [[ ! -e "$CSCF_HOME" ]]; then td_removed "cscf client install $CSCF_HOME"
  else td_left "cscf client install $CSCF_HOME" "rm -rf \"$CSCF_HOME\""; fi
  return 0
}

real_pass
emulator_pass
local_pass
[[ "$ACTION" == check ]] || ok "Teardown done."
exit 0
