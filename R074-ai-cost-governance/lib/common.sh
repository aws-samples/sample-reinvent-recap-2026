#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Helpers for the demo scripts. Source this file; do not execute it.
# Written for bash 3.2+ (the macOS default), so no associative arrays or ${var,,}.

log()  { printf '%s\n' "$*" >&2; }
info() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[1;32mPASS\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mNOTE\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR\033[0m %s\n' "$*" >&2; exit 1; }

require_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "'$c' is required but was not found on your PATH."
  done
}

# cfg_get KEY [DEFAULT]
# Reads a flat "key: value" line from $CONFIG_FILE (a simple config.yaml).
# Supports quoted values and trailing "# comments". Falls back to DEFAULT.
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
# `source emulator/emulator-env.sh` in this shell (endpoint, CA bundle, and any AWS config or
# credentials file that points into ~/.aws/emulator/). Settings that point elsewhere are kept.
leave_emulator_env() {
  local v
  for v in AWS_CONFIG_FILE AWS_SHARED_CREDENTIALS_FILE AWS_CA_BUNDLE NODE_EXTRA_CA_CERTS; do
    case "${!v:-}" in "$HOME/.aws/emulator/"*) unset "$v" ;; esac
  done
  case "${AWS_ENDPOINT_URL:-}" in https://127.0.0.1:*|http://127.0.0.1:*) unset AWS_ENDPOINT_URL ;; esac
  unset EMULATOR_ACTIVE_PORT
}

# is_emulator_pid PID -> exit 0 only when PID is a running aws-emulator process. A PID file can
# outlive a reboot and then name an unrelated process, which must never be killed.
is_emulator_pid() {
  local comm
  [[ "$1" =~ ^[0-9]+$ ]] || return 1
  comm="$(ps -p "$1" -o comm= 2>/dev/null || true)"
  [[ "$comm" == *aws-emulator* ]]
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
# Teardown messages used by teardown.sh. Call td_init "$HERE" once, then one td_* line per thing the
# demo can create:
#   td_none    "DESC"           nothing of this kind exists (never run, or already gone)
#   td_found   "DESC"           --check only: it exists and teardown would remove it
#   td_removed "DESC"           it existed and was removed
#   td_left    "DESC" "STEPS"   it still exists; STEPS is the exact command(s) a person runs
#   td_kept    "DESC" "WHY"     deliberately left (free, auto-expires, or can't be deleted)
# td_cmd ARGS... prints 'cd "<this demo's absolute path>" && ./teardown.sh ARGS', for use in STEPS.
td_init() { TD_DIR="$(cd "$1" && pwd)"; }
td_cmd()  { printf 'cd "%s" && ./teardown.sh %s' "${TD_DIR:?td_init first}" "$*"; }
td_none()    { log "  none: $1"; }
td_found()   { log "  found: $1"; }
td_removed() { log "  removed: $1"; }
td_left()    { warn "Still there: $1. To remove it: $2"; }
td_kept()    { log "  kept: $1 ($2)"; }

# emulator_healthy PORT -> exit 0 when the health route answers "ok"
emulator_healthy() {
  local port="$1" ca
  ca="$(emulator_state_dir "$port")/ca.pem"
  [[ -f "$ca" ]] || return 1
  curl -sf --max-time 3 --cacert "$ca" "https://127.0.0.1:${port}/__admin/health" >/dev/null 2>&1
}
