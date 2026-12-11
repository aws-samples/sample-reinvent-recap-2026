#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared helpers for every demo. Source this file; do not execute it.
# Written for bash 3.2+ (the macOS default), so no associative arrays or ${var,,}.

SHARED_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log()  { printf '%s\n' "$*" >&2; }
info() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[1;32mPASS\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mNOTE\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR\033[0m %s\n' "$*" >&2; exit 1; }

# valid_port VALUE -> exit 0 when VALUE is a whole number from 1 to 65535
valid_port() {
  [[ "${1:-}" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

require_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "'$c' is required but was not found on your PATH."
  done
}

# cfg_get KEY [DEFAULT]
# Reads a flat "key: value" line from $CONFIG_FILE (a simple config.yaml).
# Supports quoted values and trailing "# comments". Falls back to DEFAULT.
# Limits: flat top-level keys only (no nesting, no lists, no multi-line values), and anything after
# " #" is treated as a comment, so a value that contains " #" is cut off there. KEY must be a literal
# from the calling script; it is used inside a sed pattern.
cfg_get() {
  local key="$1" def="${2:-}" val=""
  if [[ -n "${CONFIG_FILE:-}" && -f "${CONFIG_FILE}" ]]; then
    val="$(sed -n -E "s/^[[:space:]]*${key}[[:space:]]*:[[:space:]]*(.*)$/\1/p" "${CONFIG_FILE}" | head -n 1)"
    val="$(printf '%s' "$val" | sed -E "s/[[:space:]]+#.*$//; s/[[:space:]]+$//; s/^\"(.*)\"$/\1/; s/^'(.*)'$/\1/")"
  fi
  if [[ -n "$val" ]]; then printf '%s' "$val"; else printf '%s' "$def"; fi
}

# docker_arch -> x86_64 | aarch64 (the package names the Emulator publishes)
docker_arch() {
  case "$(uname -m)" in
    arm64|aarch64) echo aarch64 ;;
    *) echo x86_64 ;;
  esac
}

# emulator_state_dir PORT -> where the Emulator writes its credentials, config and certificate
emulator_state_dir() { printf '%s/.aws/emulator/%s' "$HOME" "$1"; }

# leave_emulator_env -> before talking to REAL AWS, drop settings left over from
# `source _shared/emulator/emulator-env.sh` in this shell (endpoint, CA bundle, and any AWS config or
# credentials file that points into ~/.aws/emulator/). Settings that point elsewhere are kept.
leave_emulator_env() {
  local v
  for v in AWS_CONFIG_FILE AWS_SHARED_CREDENTIALS_FILE AWS_CA_BUNDLE NODE_EXTRA_CA_CERTS; do
    case "${!v:-}" in "$HOME/.aws/emulator/"*) unset "$v" ;; esac
  done
  case "${AWS_ENDPOINT_URL:-}" in https://127.0.0.1:*|http://127.0.0.1:*) unset AWS_ENDPOINT_URL ;; esac
  unset EMULATOR_ACTIVE_PORT
}

# emulator_files_present PORT -> exit 0 while the Emulator's credentials, config or certificate exist
emulator_files_present() {
  local d f
  d="$(emulator_state_dir "$1")"
  for f in emulator_credentials config ca.pem truststore.p12; do
    [[ -e "$d/$f" ]] && return 0
  done
  return 1
}

# ---------------------------------------------------------------------------------------------
# Teardown report helpers. Contract for every demo's teardown.sh:
#   ./teardown.sh --all --yes   tear down EVERY mode (real AWS, local containers, Emulator), no prompts
#   ./teardown.sh --check       read-only: report what exists, delete nothing
# Call td_init "$HERE" once, then one td_* line per thing the demo can create:
#   td_none    "DESC"           nothing of this kind exists (never run, or already gone)
#   td_found   "DESC"           --check only: it exists and teardown would remove it
#   td_removed "DESC"           it existed and was removed
#   td_left    "DESC" "STEPS"   it still exists; STEPS is the exact command(s) a person runs
#   td_kept    "DESC" "WHY"     deliberately left (free, auto-expires, or can't be deleted)
# When RECAP_TEARDOWN_REPORT names a file, each call appends KIND<TAB>DEMO<TAB>DESC<TAB>EXTRA to it.
# td_cmd ARGS... prints 'cd "<this demo's absolute path>" && ./teardown.sh ARGS', for use in STEPS.
td_init() { TD_DIR="$(cd "$1" && pwd)"; TD_DEMO="$(basename "$TD_DIR")"; }
td_cmd()  { printf 'cd "%s" && ./teardown.sh %s' "${TD_DIR:?td_init first}" "$*"; }
_td() {
  local kind="$1" desc="$2" extra="${3:-}"
  [[ -n "${RECAP_TEARDOWN_REPORT:-}" ]] &&
    printf '%s\t%s\t%s\t%s\n' "$kind" "${TD_DEMO:-?}" "$desc" "$extra" >> "$RECAP_TEARDOWN_REPORT"
  return 0
}
td_none()    { _td NONE "$1"; }
td_found()   { _td FOUND "$1"; log "  found: $1"; }
td_removed() { _td REMOVED "$1"; }
td_left()    { _td LEFT "$1" "$2"; warn "Still there: $1. To remove it: $2"; }
td_kept()    { _td KEPT "$1" "$2"; log "  kept: $1 ($2)"; }

# emulator_healthy PORT -> exit 0 when the health route answers "ok"
emulator_healthy() {
  local port="$1" ca
  ca="$(emulator_state_dir "$port")/ca.pem"
  [[ -f "$ca" ]] || return 1
  curl -sf --max-time 3 --cacert "$ca" "https://127.0.0.1:${port}/__admin/health" >/dev/null 2>&1
}
