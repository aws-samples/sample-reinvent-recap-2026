#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything this demo creates. Safe to run more than once.
#   ./teardown.sh              Emulator: delete the demo CAs, then stop the Emulator on emulator_port
#   ./teardown.sh --real-aws   Real AWS: remove associations, disable and delete every CA named <name_prefix>-*
#   ./teardown.sh --check      Read-only: list what exists (Emulator, real AWS), delete nothing
#   ./teardown.sh --all --yes  Everything: real AWS CAs, Emulator CAs and the Emulator itself (--all alone asks first)
#
# Real AWS note: a deleted CA is not removed at once. It stays in the DELETED state and can be
# restored with `aws acm-pca restore-certificate-authority` for deletion_days days (7 to 30; this
# demo uses 7). It is not billed while deleted. If you restore it, you pay for the time it was deleted.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
td_init "$HERE"

MODE=emulator; CHECK=0; ALL=0; YES=0
for a in "$@"; do
  case "$a" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --yes) YES=1 ;;   # confirms --all without a prompt (for scripted cleanup)
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'" ;;
  esac
done
require_cmd aws

# real_account -> the account the real-AWS pass would act in, or "unknown (not signed in)"
real_account() {
  ( leave_emulator_env
    [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
    aws sts get-caller-identity --query Account --output text 2>/dev/null ) || echo "unknown (not signed in)"
}

# --all reaches real AWS, so it needs a yes: --yes, or a typed answer on a terminal. --check never deletes.
if [[ "$ALL" == 1 && "$CHECK" == 0 && "$YES" == 0 ]]; then
  [[ -t 0 ]] || die "--all deletes the demo CAs in real AWS ($REGION) and in the Emulator, then stops the Emulator. Re-run with --yes to confirm."
  printf 'Delete the demo CAs named %s-* (tag %s=%s) in real AWS (account %s, %s) and the Emulator? Type "yes": ' "$NAME_PREFIX" "$TAG_KEY" "$TAG_VALUE" "$(real_account)" "$REGION" >&2
  read -r answer
  [[ "$answer" == "yes" ]] || die "Cancelled. Nothing was deleted."
fi

# td_limited SECONDS CMD... -> runs CMD, prints its stdout, gives up (exit 124) after SECONDS. macOS has no `timeout`.
td_limited() {
  local secs="$1" f p i=0 rc; shift
  f="$(mktemp "${TMPDIR:-/tmp}/r093-td.XXXXXX")"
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

# cas WHERE ACTION -> checks or deletes every CA named ${NAME_PREFIX}* outside DELETED, in the AWS env set by the caller.
cas() {
  local where="$1" action="$2" arns arn cn status ctx="$1, $REGION" cmds
  if ! arns="$(live_cas_with_prefix 2>/dev/null)"; then
    if [[ "$where" == "Emulator" ]]; then arns=""
    else td_left "could not check Private CAs named ${NAME_PREFIX}-* ($ctx)" "Check your AWS sign-in, then: $(td_cmd --all --yes)"; return 0; fi
  fi
  [[ "$arns" == "None" ]] && arns=""
  if [[ -z "$arns" ]]; then td_none "Private CA named ${NAME_PREFIX}-* ($ctx)"; fi
  for arn in $arns; do
    cn="$(ca_field "$arn" CertificateAuthorityConfiguration.Subject.CommonName 2>/dev/null || echo '?')"
    status="$(ca_field "$arn" Status 2>/dev/null || echo '?')"
    if [[ "$action" == check ]]; then td_found "Private CA $cn $arn, status $status ($ctx)"; continue; fi
    delete_ca "$arn" >/dev/null 2>&1 || true
    status="$(ca_field "$arn" Status 2>/dev/null || echo '?')"
    if [[ "$status" == "DELETED" ]]; then
      td_removed "Private CA $cn $arn ($ctx)"
    else
      cmds="aws acm-pca update-certificate-authority --certificate-authority-arn $arn --status DISABLED --region $REGION; aws acm-pca delete-certificate-authority --certificate-authority-arn $arn --permanent-deletion-time-in-days $DELETE_DAYS --region $REGION"
      [[ -n "${AWS_PROFILE:-}" && "$where" == "real AWS" ]] && cmds="export AWS_PROFILE=$AWS_PROFILE; $cmds"
      td_left "Private CA $cn $arn, status $status ($ctx)" "If it has an association, delete it first: aws acm-pca list-certificate-authority-associations --certificate-authority-arn $arn --region $REGION. Then: $cmds"
    fi
  done
  if [[ "$where" == "real AWS" ]]; then
    for arn in $(pca list-certificate-authorities --output text \
        --query "CertificateAuthorities[?starts_with(CertificateAuthorityConfiguration.Subject.CommonName, '${NAME_PREFIX}-') && Status=='DELETED'].Arn" 2>/dev/null || true); do
      [[ "$arn" == "None" ]] && continue
      td_kept "Private CA $arn in DELETED state ($ctx)" "restorable for up to $DELETE_DAYS days, then removed by AWS; not billed while deleted"
    done
  fi
}

real_pass() { # ACTION
  (
    leave_emulator_env
    [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
    local account
    if ! account="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)"; then
      td_left "could not check real AWS Private CAs for R093-private-ca-service-affiliated (not signed in)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
      exit 0
    fi
    info "Real AWS: account $account, Region $REGION"
    cas "real AWS" "$1"
  )
}

emulator_container() { # ACTION: check | delete
  local action="$1" names pidf pid
  pidf="${EMULATOR_RUN_DIR:-$HOME/.aws/emulator/.demo-run}/emulator-$EMULATOR_PORT.pid"
  if ! docker_usable; then
    if emulator_healthy "$EMULATOR_PORT"; then
      if [[ "$action" == check ]]; then td_found "Emulator on port $EMULATOR_PORT (answering; Docker not reachable from here)"
      else td_left "Emulator on port $EMULATOR_PORT (Docker not reachable from here)" "docker stop $EMU_NAME"; fi
    else
      td_left "could not check local Docker containers for R093-private-ca-service-affiliated (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
    fi
    return 0
  fi
  names="$(td_limited 10 docker ps -a --filter "name=^${EMU_NAME}\$" --format '{{.Names}}' || true)"
  if [[ "$names" == *"$EMU_NAME"* ]]; then
    if [[ "$action" == check ]]; then td_found "Emulator container $EMU_NAME (port $EMULATOR_PORT)"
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
  if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
    # After a reboot or crash the PID can belong to another process: signal it only if it is aws-emulator.
    if ! ps -p "$pid" -o command= 2>/dev/null | grep -q 'aws-emulator'; then
      td_left "stale Emulator pid file $pidf (process $pid is not aws-emulator, left alone)" "rm -f $pidf"
    elif [[ "$action" == check ]]; then td_found "Emulator process $pid (port $EMULATOR_PORT)"
    else
      kill -TERM "$pid" 2>/dev/null || true; rm -f "$pidf"
      if kill -0 "$pid" 2>/dev/null; then td_left "Emulator process $pid (port $EMULATOR_PORT)" "kill $pid"; else td_removed "Emulator process $pid (port $EMULATOR_PORT)"; fi
    fi
  fi
}

emulator_pass() { # ACTION (never starts an Emulator)
  local action="$1"
  if emulator_healthy "$EMULATOR_PORT"; then
    ( enter_emulator_env "$EMULATOR_PORT"
      REGION="${AWS_REGION:-us-east-1}"
      cas "Emulator" "$action" )
  else
    log "No Emulator answering on port $EMULATOR_PORT."
  fi
  emulator_container "$action"
}

if [[ "$CHECK" == 1 ]]; then
  real_pass check
  emulator_pass check
  exit 0
fi

if [[ "$ALL" == 1 ]]; then
  real_pass delete
  emulator_pass delete
  ok "teardown complete"
  exit 0
fi

if [[ "$MODE" == "real" ]]; then
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  account="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" \
    || die "No usable AWS credentials. Sign in first (for example 'aws login'), then run ./teardown.sh --real-aws again."
  info "Real AWS: account $account, Region $REGION"
  delete_all_prefixed
  left="$(live_cas_with_prefix || true)"
  [[ -z "$left" || "$left" == "None" ]] || die "Still not deleted: $left"
  ok "No CA named ${NAME_PREFIX}-* is left outside the DELETED state (restorable for $DELETE_DAYS days)."
  exit 0
fi

if emulator_healthy "$EMULATOR_PORT"; then
  enter_emulator_env "$EMULATOR_PORT"
  REGION="${AWS_REGION:-us-east-1}"
  delete_all_prefixed
  left="$(live_cas_with_prefix || true)"
  [[ -z "$left" || "$left" == "None" ]] || die "Still not deleted: $left"
  ok "No live CA named ${NAME_PREFIX}-* in the Emulator."
else
  info "No Emulator is running on port $EMULATOR_PORT, so nothing to delete there."
fi
"$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" >/dev/null 2>&1 || true
ok "teardown complete"
