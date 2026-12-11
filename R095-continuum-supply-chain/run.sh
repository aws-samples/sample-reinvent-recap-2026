#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R095 AWS Continuum for software supply chain: stop a package before it installs.
#
#   ./run.sh --real-aws     the live demo: cscf checks an install package by package, a custom policy
#                           denies one package, an exception lets it through, then fail open / closed
#   ./run.sh --emulator     rehearse with no account: shows which Continuum calls the Emulator has, and
#                           the fail open / fail closed behaviour of cscf when no verdict is available
#
# Options: --profile NAME, --region NAME, --config FILE, --yes (no prompt), --cleanup (real AWS: run
#          teardown.sh at the end), --keep (Emulator: leave it running)
# Real AWS creates one policy and one exception (tagged demo=reinvent-2026-recap). Remove them with
# ./teardown.sh. Package checks cost USD 0.0004 each (about USD 0.03 for the express install).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; YES=0; CLEANUP=0; KEEP=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --real-aws) MODE=real ;;
    --emulator) MODE=emulator ;;
    --yes) YES=1 ;;
    --cleanup) CLEANUP=1 ;;
    --keep) KEEP=1 ;;
    --profile) export AWS_PROFILE_OVERRIDE="${2:?}"; shift ;;
    --region) export AWS_REGION_OVERRIDE="${2:?}"; shift ;;
    --config) export CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
[[ -z "${AWS_PROFILE_OVERRIDE:-}" ]] || PROFILE="$AWS_PROFILE_OVERRIDE"
[[ -z "${AWS_REGION_OVERRIDE:-}" ]] || REGION="$AWS_REGION_OVERRIDE"

check() { # DESCRIPTION CONDITION-EXIT-CODE
  if [[ "$2" == "0" ]]; then ok "$1"; else die "CHECK FAILED: $1"; fi
}
step() { printf '\n\033[1m%s\033[0m\n' "$*" >&2; }
shown() { printf '$ %s\n' "$*" >&2; }

# Dummy credentials and an address nothing listens on: a verdict service cscf cannot reach.
# The key pair is fake (not a real credential); it only gets cscf past the credential lookup.
unreachable_env() { echo AWS_ENDPOINT_URL=http://127.0.0.1:9 AWS_ACCESS_KEY_ID=AKIDEXAMPLE000000000 AWS_SECRET_ACCESS_KEY=dummydummydummy AWS_EC2_METADATA_DISABLED=true AWS_MAX_ATTEMPTS=1 AWS_REGION="$REGION"; }  # pragma: allowlist secret

fail_open_and_closed() {
  local envs; envs="$(unreachable_env)"
  # shellcheck disable=SC2086
  set -- $envs
  step "Fail open: the verdict service can't be reached, so the install goes ahead and is reported"
  shown "cscf npm install is-number     # no verdict available"
  cscf_install "$@" -- is-number
  check "exit code 3 (installed, not fully verified)" "$([[ "$LAST_EXIT" == 3 ]]; echo $?)"
  installed is-number || die "expected is-number to be installed (fail open)"
  rm -rf "$WORK"

  step "Fail closed: CSCF_FAIL_CLOSED=1 stops the same install"
  shown "CSCF_FAIL_CLOSED=1 cscf npm install is-number"
  cscf_install "$@" CSCF_FAIL_CLOSED=1 -- is-number
  check "exit code 1 (blocked)" "$([[ "$LAST_EXIT" == 1 ]]; echo $?)"
  check "is-number is not in node_modules" "$(installed is-number; [[ $? -ne 0 ]]; echo $?)"
  rm -rf "$WORK"
}

# ---------------------------------------------------------------------------------- Emulator
if [[ "$MODE" == "emulator" ]]; then
  require_cmd node npm aws
  STARTED=0
  emulator_healthy "$EMULATOR_PORT" || STARTED=1
  cleanup() { if [[ "$KEEP" != "1" && "$STARTED" == "1" ]]; then "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true; fi; }
  trap cleanup EXIT
  "$HERE/../_shared/emulator/start-emulator.sh" "$EMULATOR_PORT"
  ensure_cscf
  step "1. The Continuum calls on the Emulator"
  (
    use_emulator
    for op in list-supply-chain-policies create-package-decision; do
      shown "aws continuum $op"
      if [[ "$op" == create-package-decision ]]; then
        aws continuum "$op" --purl "pkg:npm/$PKG@3.0.1" --client-token r095-probe 2>&1 | sed -n 's/^aws: \[ERROR\]: //p' || true
      else
        aws continuum "$op" 2>&1 | sed -n 's/^aws: \[ERROR\]: //p' || true
      fi
    done
  )
  warn "The Emulator has the Continuum API surface but no implementation yet (NotImplemented), so it can't give package verdicts. Policies, exceptions and blocking need real AWS."
  step "2. cscf with the Emulator as its endpoint: no verdict is available, which shows the fail open / closed choice"
  (
    use_emulator
    unset AWS_CA_BUNDLE
    export AWS_REGION="$REGION"
    shown "cscf npm install is-number     # AWS_ENDPOINT_URL points at the Emulator"
    cscf_install -- is-number
    check "exit code 3 (installed, not fully verified)" "$([[ "$LAST_EXIT" == 3 ]]; echo $?)"; rm -rf "$WORK"
    shown "CSCF_FAIL_CLOSED=1 cscf npm install is-number"
    cscf_install CSCF_FAIL_CLOSED=1 -- is-number
    check "exit code 1 (blocked)" "$([[ "$LAST_EXIT" == 1 ]]; echo $?)"
    check "is-number is not in node_modules" "$(installed is-number; [[ $? -ne 0 ]]; echo $?)"; rm -rf "$WORK"
  )
  ok "Rehearsal done. Run ./run.sh --real-aws for the real verdicts."
  exit 0
fi

# ---------------------------------------------------------------------------------- Real AWS
require_cmd node npm aws
use_real
other="$(other_custom_policies)"
[[ -z "$other" ]] || die "This account already has a customer managed policy in $REGION ($other). The service allows one per Region, and the demo does not change it. Use another Region or account."
if [[ "$YES" != "1" ]]; then
  printf 'This creates one supply chain policy and one exception in account %s (%s) and runs about 75 package checks (about USD 0.03).\nThe policy denies npm package %s for EVERY cscf user in this account and Region until ./teardown.sh removes it.\nAn existing policy %s or exception %s is deleted first. Continue? [y/N] ' \
    "$(aws sts get-caller-identity --query Account --output text)" "$REGION" "$PKG" "$POLICY_NAME" "$EXCEPTION_NAME" >&2
  read -r reply; [[ "$reply" == "y" || "$reply" == "Y" ]] || die "Cancelled."
fi

# From here on the run creates resources. If it stops early, remove them (--cleanup) or say how.
REAL_DONE=0
on_real_exit() {
  local rc=$?
  [[ "$REAL_DONE" == "1" || "$rc" == "0" ]] && return 0
  if [[ "$CLEANUP" == "1" ]]; then
    warn "The run failed (exit $rc). Running ./teardown.sh --yes --keep-cscf."
    "$HERE/teardown.sh" --yes --keep-cscf --region "$REGION" ${PROFILE:+--profile "$PROFILE"} || true
  else
    warn "The run failed (exit $rc). The policy and exception may still be active. Remove them with: ./teardown.sh --region $(q "$REGION")${PROFILE:+ --profile $(q "$PROFILE")}"
  fi
}
trap on_real_exit EXIT
ensure_cscf
"$HERE/policy.sh" delete-exception >/dev/null 2>&1 || true   # start from a clean state
"$HERE/policy.sh" delete-policy >/dev/null 2>&1 || true

step "1. The client and who it runs as"
shown "cscf --version"; "$CSCF" --version
shown "aws sts get-caller-identity --query Account"; aws sts get-caller-identity --query Account --output text

step "2. A normal install: every package is checked as npm downloads it"
shown "cscf npm install express"
cscf_install -- express
check "exit code 0" "$([[ "$LAST_EXIT" == 0 ]]; echo $?)"
n="$(ls "$WORK/node_modules" | wc -l | tr -d ' ')"
info "express installed with $((n - 1)) dependencies, each one checked"
rm -rf "$WORK"
shown "aws continuum list-package-decisions   # the verdicts it got, newest first"
aws continuum list-package-decisions --max-items 3 \
  --query 'decisions[].[canonicalPurl,evaluatedAction,reason]' --output text | grep -v '^None$' | sed 's/^/  /'

step "3. A custom policy that denies '$PKG', then the same install"
shown "./policy.sh create-policy"; "$HERE/policy.sh" create-policy
shown "cscf npm install $PKG"
cscf_install -- "$PKG"
check "exit code 1 (blocked)" "$([[ "$LAST_EXIT" == 1 ]]; echo $?)"
check "$PKG is not in node_modules" "$(installed "$PKG"; [[ $? -ne 0 ]]; echo $?)"
check "package.json has no dependencies" "$(grep -q dependencies "$WORK/package.json"; [[ $? -ne 0 ]]; echo $?)"
rm -rf "$WORK"

step "4. An exception for '$PKG', then the same install"
shown "./policy.sh create-exception"; "$HERE/policy.sh" create-exception
shown "cscf npm install $PKG"
cscf_install -- "$PKG"
check "exit code 0" "$([[ "$LAST_EXIT" == 0 ]]; echo $?)"
check "$PKG is in node_modules" "$(installed "$PKG"; echo $?)"
rm -rf "$WORK"

fail_open_and_closed

REAL_DONE=1
if [[ "$CLEANUP" == "1" ]]; then "$HERE/teardown.sh" --yes --keep-cscf; else
  warn "The policy and exception are still in your account so you can show them. The policy blocks '$PKG' for every cscf user here until you run ./teardown.sh."
fi
