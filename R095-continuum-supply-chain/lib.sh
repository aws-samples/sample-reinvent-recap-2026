#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R095 shared helpers. Source this file; do not execute it.
# Bash 3.2 compatible (macOS default).
R095_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$R095_DIR/../_shared/lib/common.sh"

CONFIG_FILE="${CONFIG_FILE:-$R095_DIR/config.yaml}"

load_config() {
  # --profile / --region given to run.sh or verify.sh are exported as *_OVERRIDE, so every script
  # they start (policy.sh, teardown.sh) talks to the same account and Region.
  PROFILE="${AWS_PROFILE_OVERRIDE:-$(cfg_get profile '')}"
  REGION="${AWS_REGION_OVERRIDE:-$(cfg_get region us-east-1)}"
  PREFIX="$(cfg_get name_prefix r095)"
  PKG="$(cfg_get package_to_block is-odd)"
  CSCF_VERSION="$(cfg_get cscf_version 1.0.1)"
  EMULATOR_PORT="${EMULATOR_PORT:-$(cfg_get emulator_port 9297)}"
  # These values go into JSON bodies and JMESPath queries, so only plain names are accepted.
  [[ "$REGION" =~ ^[a-z]{2}(-[a-z]+)+-[0-9]+$ ]] || die "region '$REGION' is not a Region name (for example us-east-1)."
  [[ "$PREFIX" =~ ^[a-z0-9-]{1,32}$ ]] || die "name_prefix '$PREFIX' must match ^[a-z0-9-]{1,32}\$."
  [[ "$PKG" =~ ^[a-z0-9][a-z0-9@/._-]*$ ]] || die "package_to_block '$PKG' must be an npm package name (^[a-z0-9][a-z0-9@/._-]*\$)."
  [[ "$CSCF_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "cscf_version '$CSCF_VERSION' must be a version like 1.0.1."
  POLICY_NAME="${PREFIX}-deny-package"
  EXCEPTION_NAME="${PREFIX}-allow-package"
  RULE_ID="deny-named-package"
  TAG_KEY=demo; TAG_VALUE=reinvent-2026-recap
  CSCF_HOME="$HOME/.cache/sample-reinvent-recap-2026/r095-cscf"
}
load_config

# q VALUE -> VALUE quoted for a command line the user copies
q() { printf '%q' "$1"; }

# client_token KIND -> a token unique per call (two calls in the same second must not share one)
client_token() { printf '%s-%s-%s-%s%s' "$PREFIX" "$1" "$(date +%s)" "$$" "$RANDOM"; }

# Talk to REAL AWS: drop anything left over from the Emulator, apply profile and Region.
use_real() {
  leave_emulator_env
  unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
  if [[ -n "$PROFILE" ]]; then export AWS_PROFILE="$PROFILE"; fi
}

use_emulator() {
  # shellcheck source=../_shared/emulator/emulator-env.sh
  source "$R095_DIR/../_shared/emulator/emulator-env.sh" "$EMULATOR_PORT"
}

CSCF_PKG="@aws-continuum/continuum-supply-chain-firewall"

# cscf_installed_version -> the version in the cache, or nothing
cscf_installed_version() {
  local pj="$CSCF_HOME/node_modules/$CSCF_PKG/package.json"
  [[ -f "$pj" ]] && node -e 'process.stdout.write(String(require(process.argv[1]).version || ""))' "$pj" 2>/dev/null || true
}

# Install the open-source cscf client into a cache folder outside the repo (pinned version), then
# check its registry signature and provenance attestation. A failed check stops the demo.
ensure_cscf() {
  require_cmd node npm perl
  if [[ ! -x "$CSCF_HOME/node_modules/.bin/cscf" || "$(cscf_installed_version)" != "$CSCF_VERSION" ]]; then
    info "Installing cscf $CSCF_VERSION into $CSCF_HOME"
    mkdir -p "$CSCF_HOME"
    # --ignore-scripts: the client (1.0.1) has no dependencies and no install scripts, so nothing it
    # ships needs to run at install time.
    npm install --silent --ignore-scripts --no-fund --prefix "$CSCF_HOME" "$CSCF_PKG@$CSCF_VERSION" >&2
  fi
  npm audit signatures --prefix "$CSCF_HOME" >&2 || die "npm audit signatures failed for $CSCF_PKG@$CSCF_VERSION in $CSCF_HOME"
  CSCF="$CSCF_HOME/node_modules/.bin/cscf"
}

# --- request bodies (shapes verified against AWS in a real run on 7 December 2026)

# A policy with one ENFORCE rule that denies every version of one npm package.
policy_json() {
  cat <<EOF
{"name":"$POLICY_NAME","description":"R095 demo: deny one harmless package","rules":[{"ruleId":"$RULE_ID","enforcementMode":"ENFORCE","denyWhen":{"allOf":[{"signal":"PACKAGE_IDENTITY","operator":"MATCHES","value":{"packageIdentity":{"ecosystem":"npm","name":"$PKG"}}}]}}]}
EOF
}

# expires_at -> an RFC 3339 time one day from now (the API requires a future expiry, at most 365 days out)
expires_at() {
  date -u -v+1d '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u -d '+1 day' '+%Y-%m-%dT%H:%M:%SZ'
}

exception_json() { # POLICY_ARN
  cat <<EOF
{"name":"$EXCEPTION_NAME","policyArn":"$1","ruleIds":["$RULE_ID"],"package":{"ecosystem":"npm","name":"$PKG"},"justification":"R095 demo exception","expiresAt":"$(expires_at)"}
EOF
}

# --- lookups by name, so teardown works without any state file
find_policy_id() {
  aws continuum list-supply-chain-policies --query "policies[?policy.name=='$POLICY_NAME'].policy.id | [0]" --output text 2>/dev/null | sed 's/^None$//'
}
find_exception_id() {
  aws continuum list-supply-chain-policy-exceptions --query "exceptions[?name=='$EXCEPTION_NAME'].id | [0]" --output text 2>/dev/null | sed 's/^None$//'
}
# other_custom_policies -> names of customer managed policies that are not the demo's. An account can
# have one customer managed policy per Region, so the demo must not run while another one exists.
# Errors are not hidden: a failed call stops the caller.
other_custom_policies() {
  aws continuum list-supply-chain-policies --query "policies[?policy && policy.name!='$POLICY_NAME'].policy.name" --output text | sed 's/^None$//'
}

# --- running cscf the way the demo shows it
#
# cscf only sees packages npm DOWNLOADS. A package already in npm's cache is installed unchecked, so
# every run here uses a brand-new npm cache and a fresh copy of the sample app.
#   cscf_install [cscf-env VAR=value ...] -- PACKAGE...
# Sets LAST_EXIT, WORK (the app copy) and LAST_LOG.
cscf_install() {
  local envs=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
  shift
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/r095-app.XXXXXX")"
  cp "$R095_DIR/sample-app/package.json" "$WORK/package.json"
  LAST_LOG="$WORK/cscf.log"
  set +e
  ( cd "$WORK" && env npm_config_cache="$WORK/.npm-cache" ${envs[@]+"${envs[@]}"} \
      perl -e 'alarm 180; exec @ARGV' "$CSCF" npm install --no-audit --no-fund "$@" ) >"$LAST_LOG" 2>&1
  LAST_EXIT=$?
  set -e
  # long Rust error chains make the output unreadable on stage: cut each line
  grep -v '^npm error [0-9]\{3\} \|^npm error A complete log\|^npm error code\|^$' "$LAST_LOG" | cut -c1-170 >&2 || true
  # 0 allowed, 1 blocked, 3 not fully verified. Anything else (network, auth, timeout) is a real
  # failure the filter above may have hidden, so show the unfiltered end of the log.
  case "$LAST_EXIT" in
    0|1|3) ;;
    *) warn "cscf exited $LAST_EXIT. Last lines of the full log ($LAST_LOG):"; tail -n 20 "$LAST_LOG" >&2 || true ;;
  esac
}

installed() { [[ -d "$WORK/node_modules/$1" ]]; }
