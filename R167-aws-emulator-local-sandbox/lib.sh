#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
#
# Config checks for this demo. Source it after _shared/lib/common.sh; do not execute it.
# Values come from config.yaml, which the operator edits, and they end up in Docker port mappings,
# in JMESPath queries and as the selector teardown.sh uses to delete resources in a real account.
# So they are checked before use, and a bad value stops the script with a clear message.

# cfg_port KEY DEFAULT -> a TCP port from config, refused unless it is an integer from 1024 to 65535
cfg_port() {
  local v
  v="$(cfg_get "$1" "$2")"
  if [[ ! "$v" =~ ^[0-9]{4,5}$ ]] || (( 10#$v < 1024 || 10#$v > 65535 )); then
    die "Config '$1' must be a port from 1024 to 65535, got '$v'."
  fi
  printf '%s' "$((10#$v))"
}

# cfg_prefix -> name_prefix from config. teardown.sh lists resources whose name starts with "<prefix>-" and
# deletes only the ones that match generated_names, so the prefix must be 3 to 31 lowercase letters, digits
# or hyphens. That also keeps quotes and other characters out of the JMESPath queries it is placed in.
cfg_prefix() {
  local v
  v="$(cfg_get name_prefix r167-demo)"
  if [[ ! "$v" =~ ^[a-z0-9][a-z0-9-]{2,30}$ ]]; then
    die "Config 'name_prefix' must be 3 to 31 lowercase letters, digits or hyphens (for example r167-demo), got '$v'."
  fi
  printf '%s' "$v"
}

# cfg_expected_account -> expected_account from config: empty (no check) or a 12-digit AWS account ID.
# When set, run.sh --real-aws and teardown.sh refuse to work in any other account.
cfg_expected_account() {
  local v
  v="$(cfg_get expected_account "")"
  if [[ -n "$v" && ! "$v" =~ ^[0-9]{12}$ ]]; then
    die "Config 'expected_account' must be empty or a 12-digit AWS account ID, got '$v'."
  fi
  printf '%s' "$v"
}

# generated_names PREFIX KIND WORDS... -> prints the words that have the exact shape smoke.ts creates:
# <prefix>-<kind>-<yymmddHHMM><4 base36>. For SQS queue URLs the last path segment is checked and the
# whole URL is printed. Anything else (for example "<prefix>-bucket-prod") is not printed, so teardown
# never deletes a resource this demo did not name.
generated_names() {
  local prefix="$1" kind="$2" w; shift 2
  for w in "$@"; do
    [[ "${w##*/}" =~ ^${prefix}-${kind}-[0-9]{10}[0-9a-z]{4}$ ]] && printf '%s\n' "$w"
  done
  return 0
}

# r167_leave_emulator_env -> leave_emulator_env (from common.sh), then also drop service-specific
# endpoint overrides (AWS_ENDPOINT_URL_S3 and so on) that point at a local Emulator. Overrides that point
# elsewhere are kept, so the app and teardown refuse them visibly instead of silently ignoring them.
r167_leave_emulator_env() {
  local v
  leave_emulator_env
  while IFS= read -r v; do
    case "${!v:-}" in https://127.0.0.1:*|http://127.0.0.1:*) unset "$v" ;; esac
  done < <(compgen -e | grep '^AWS_ENDPOINT_URL_' || true)
}

# endpoint_overrides -> prints the names of any AWS_ENDPOINT_URL or AWS_ENDPOINT_URL_* variable that is set
endpoint_overrides() {
  local v
  while IFS= read -r v; do
    [[ -n "${!v:-}" ]] && printf '%s\n' "$v"
  done < <(compgen -e | grep -E '^AWS_ENDPOINT_URL(_|$)' || true)
  return 0
}
