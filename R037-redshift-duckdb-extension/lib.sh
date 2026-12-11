#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared helpers for the R037 scripts. Source this file; do not execute it.
# Expects HERE to be set to this folder before sourcing. Written for bash 3.2 (macOS default).

# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"

CONFIG_FILE="${CONFIG_FILE:-$HERE/config.yaml}"
CACHE_ROOT="${R037_CACHE_ROOT:-$HOME/.cache/sample-reinvent-recap-2026}"
VENV_DIR="${R037_VENV:-$CACHE_ROOT/r037-venv}"
STATE_DIR="${R037_STATE_DIR:-$CACHE_ROOT/r037-state}"
DEMO_TAG="reinvent-2026-recap"

LOG_TYPES="userlog connectionlog useractivitylog"
LOG_DAYS=7

# --profile/--region set R037_PROFILE/R037_REGION. The generic PROFILE and REGION variables that a shell
# may already export are ignored, so they cannot silently retarget the demo.
load_config() {
  PROFILE="${R037_PROFILE:-$(cfg_get profile "")}"
  REGION="${R037_REGION:-$(cfg_get region us-east-1)}"
  PREFIX="$(cfg_get name_prefix r037)"
  DATABASE="$(cfg_get database dev)"
  BASE_RPU="$(cfg_get base_rpu 4)"
  ALLOWED_CIDR="$(cfg_get allowed_cidr "")"
  EMULATOR_PORT="${EMULATOR_PORT:-$(cfg_get emulator_port 9297)}"
  OUT_DIR="$(cfg_get out_dir "$HERE/out")"
  NS="${PREFIX}-ns"
  WG="${PREFIX}-wg"
  SG_NAME="${PREFIX}-duckdb-sg"
  # These values reach JMESPath filters, SQL and CLI arguments: refuse anything outside a plain shape.
  [[ "$PROFILE" =~ ^[A-Za-z0-9_.+@-]*$ ]] || die "profile '$PROFILE' has characters a profile name does not use."
  [[ "$REGION" =~ ^[a-z]{2}(-[a-z]+)+-[0-9]$ ]] || die "region '$REGION' is not an AWS Region name."
  [[ "$PREFIX" =~ ^[a-z][a-z0-9-]{1,20}$ ]] || die "name_prefix must be 2-21 lowercase letters, digits or -, starting with a letter."
  [[ "$DATABASE" =~ ^[a-z][a-z0-9_]{0,62}$ ]] || die "database must be lowercase letters, digits or _, starting with a letter."
  [[ "$BASE_RPU" =~ ^[0-9]{1,4}$ ]] && (( 10#$BASE_RPU >= 4 && 10#$BASE_RPU <= 1024 )) || die "base_rpu must be from 4 to 1024."
  export EMULATOR_PORT
}

# confirm_real LINE... -> prints account, Region and the lines, then asks. YES=1 skips the question.
confirm_real() {
  local acct l a=""
  acct="$(aws_cmd sts get-caller-identity --query Account --output text 2>/dev/null || echo unknown)"
  log "AWS account $acct, Region $REGION${PROFILE:+, profile $PROFILE}"
  for l in "$@"; do log "  $l"; done
  [[ "${YES:-0}" == 1 ]] && return 0
  read -r -p "Continue? [y/N] " a || a=""
  [[ "$a" == y || "$a" == Y ]] || die "Stopped. Nothing was changed. Pass --yes to skip this question."
}

# rm_owned PATH -> rm -rf only $HERE/out or a path under $CACHE_ROOT whose name contains r037.
# R037_VENV and R037_STATE_DIR come from the environment, so a mistyped value must not delete someone's folder.
rm_owned() {
  local p="$1"
  [[ -n "$p" && "$p" != *..* ]] || { warn "Not deleting '$p': not a demo path."; return 1; }
  if [[ "$p" == "$HERE/out" ]] || [[ "$p" == "$CACHE_ROOT"/* && "$(basename "$p")" == *r037* ]]; then
    rm -rf "$p"
  else
    warn "Not deleting $p: it is not this demo's folder (expected $HERE/out or $CACHE_ROOT/*r037*). Remove it yourself."
    return 1
  fi
}

# sg_rules_ok SG_ID CIDR -> 0 only when the group's ingress is exactly one rule: TCP 5439 from CIDR
sg_rules_ok() {
  local got
  got="$(aws_cmd ec2 describe-security-groups --group-ids "$1" --output text \
    --query 'SecurityGroups[0].[length(IpPermissions), IpPermissions[0].IpProtocol, IpPermissions[0].FromPort, IpPermissions[0].ToPort, length(IpPermissions[0].IpRanges), IpPermissions[0].IpRanges[0].CidrIp, length(IpPermissions[0].Ipv6Ranges), length(IpPermissions[0].UserIdGroupPairs)]' 2>/dev/null)" || return 1
  [[ "$(printf '%s' "$got" | tr -s '\t ' ' ')" == "1 tcp 5439 5439 1 $2 0 0" ]]
}

# aws_cmd ARGS... -> the AWS CLI with the chosen profile and Region
aws_cmd() {
  if [[ -n "${PROFILE:-}" ]]; then aws --profile "$PROFILE" --region "$REGION" "$@"; else aws --region "$REGION" "$@"; fi
}

# has_demo_tag ARN -> exit 0 only when the Redshift Serverless resource carries demo=$DEMO_TAG.
# A name is not proof of ownership (name_prefix is operator-chosen), so setup reuses and teardown deletes
# only what this demo tagged. Fails closed: an unreadable tag, an empty ARN or an AWS error all return 1.
has_demo_tag() {
  local v
  [[ -n "${1:-}" && "$1" != None ]] || return 1
  v="$(aws_cmd redshift-serverless list-tags-for-resource --resource-arn "$1" --query "tags[?key=='demo'].value | [0]" --output text 2>/dev/null)" || return 1
  [[ "$v" == "$DEMO_TAG" ]]
}

use_emulator() {
  # shellcheck disable=SC1091
  source "$HERE/../_shared/emulator/emulator-env.sh" "$EMULATOR_PORT"
  PROFILE=""
}

use_real() {
  leave_emulator_env
  require_cmd aws
  aws_cmd sts get-caller-identity --query Account --output text >/dev/null 2>&1 \
    || die "No usable AWS sign-in. Sign in first (for example 'aws login' or 'aws sso login'), or pass --profile NAME."
}

# each_statement FILE CALLBACK -> calls CALLBACK once per ';'-terminated statement (comments skipped)
each_statement() {
  local f="$1" cb="$2" line buf=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in --*|"") continue ;; esac
    buf="${buf:+$buf }$line"
    case "$line" in *\;) "$cb" "${buf%;}"; buf="" ;; esac
  done < "$f"
}

# cidr_ok CIDR -> exit 0 for an IPv4 /24 to /32 with valid octets, not in 0.0.0.0/8; refuses anything wider
cidr_ok() {
  [[ "$1" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})/(2[4-9]|3[0-2])$ ]] || return 1
  local i
  for i in 1 2 3 4; do (( 10#${BASH_REMATCH[$i]} <= 255 )) || return 1; done
  (( 10#${BASH_REMATCH[1]} != 0 ))
}

# Data API helpers (work on the Emulator and on real AWS)
LAST_STATEMENT_ID=""
rs_sql() {
  local sql="$1" id s i
  id="$(aws_cmd redshift-data execute-statement --workgroup-name "$WG" --database "$DATABASE" --sql "$sql" --query Id --output text)"
  for i in $(seq 1 90); do
    s="$(aws_cmd redshift-data describe-statement --id "$id" --query Status --output text)"
    case "$s" in
      FINISHED) LAST_STATEMENT_ID="$id"; return 0 ;;
      FAILED|ABORTED) die "Data API statement $s: $(aws_cmd redshift-data describe-statement --id "$id" --query Error --output text)" ;;
    esac
    sleep 1
  done
  die "Data API statement did not finish in 90 seconds."
}

seed_warehouse() {
  info "Seeding r037_sales through the Data API"
  each_statement "$HERE/sql/seed.sql" rs_sql
}

ensure_venv() {
  if [[ ! -x "$VENV_DIR/bin/python" ]]; then
    info "Creating the Python environment at $VENV_DIR (first run only)"
    mkdir -p "$CACHE_ROOT"
    if command -v uv >/dev/null 2>&1; then uv venv --python 3.12 "$VENV_DIR" >/dev/null 2>&1 || python3 -m venv "$VENV_DIR"; else python3 -m venv "$VENV_DIR"; fi
  fi
  if ! "$VENV_DIR/bin/python" -c 'import duckdb' >/dev/null 2>&1; then
    info "Installing the pinned DuckDB package"
    if command -v uv >/dev/null 2>&1; then uv pip install --python "$VENV_DIR/bin/python" -r "$HERE/requirements.txt" >/dev/null
    else "$VENV_DIR/bin/pip" install -q -r "$HERE/requirements.txt"; fi
  fi
}
