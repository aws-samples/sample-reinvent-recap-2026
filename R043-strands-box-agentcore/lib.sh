#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Settings shared by setup.sh, run.sh, verify.sh and teardown.sh. Source this file; do not execute it.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PROJECT="$(cfg_get project_name R043Box)"
# The same rule `agentcore create --name` applies. The name builds a path that teardown deletes and
# goes into JMESPath filters, so '..', '/', quotes and spaces must not pass.
[[ "$PROJECT" =~ ^[A-Za-z][A-Za-z0-9]{0,35}$ ]] || die "project_name must be a letter followed by up to 35 letters or digits, got '$PROJECT'."
REGION="$(cfg_get region us-west-2)"
PROFILE="$(cfg_get profile "")"
WORK="$(cfg_get work_dir "$HOME/.cache/sample-reinvent-recap-2026/r043")"; WORK="${WORK/#\~/$HOME}"
CLI_VERSION="$(cfg_get agentcore_cli_version 1.6.0)"
BOX_VERSION="$(cfg_get box_version v0.4.0)"
DEV_PORT="$(cfg_get dev_port 8080)"
LOCAL_IMAGE="$(cfg_get local_image public.ecr.aws/docker/library/python:3.12-slim-trixie)"
TELEMETRY_OFF="$(cfg_get telemetry_off true)"

PROJ_DIR="$WORK/project/$PROJECT"         # the AgentCore project
STACK="AgentCore-$PROJECT-default"         # the stack `agentcore deploy` creates
STATE_FILE="$WORK/deployed-$PROJECT.env"   # IDs recorded at deploy time, for teardown
BOX_LINUX="$WORK/box-linux-$BOX_VERSION"   # Box Core for Linux ARM64, for --local

# Ownership: teardown deletes only what this demo made. The work dir counts as ours when it has the default
# layout or carries the marker setup.sh writes; local containers carry the label below.
WORK_MARKER="$WORK/.r043-demo-work-dir"
CONTAINER_LABEL="demo=reinvent-2026-recap-r043"
work_is_ours() {
  case "$WORK" in */sample-reinvent-recap-2026/r043) return 0 ;; esac
  [[ -f "$WORK_MARKER" ]]
}
# can_delete_in_work -> true when the work dir does not exist yet or is ours
can_delete_in_work() { [[ ! -e "$WORK" ]] || work_is_ours; }

# proj_dir_is_safe -> true when PROJ_DIR is a real folder (not a symlink) that resolves to exactly
# $WORK/project/$PROJECT, so a recursive delete of it cannot land anywhere else.
proj_dir_is_safe() {
  [[ -d "$PROJ_DIR" && ! -L "$PROJ_DIR" ]] || return 1
  local real base
  real="$(cd "$PROJ_DIR" && pwd -P)" || return 1
  base="$(cd "$WORK/project" && pwd -P)" || return 1
  [[ "$real" == "$base/$PROJECT" ]]
}

# is_dev_process PID -> true only when PID is an agentcore process, so a stale pid file never kills something else
is_dev_process() { ps -p "$1" -o command= 2>/dev/null | grep -q 'agentcore'; }

# The AgentCore CLI is installed into the work dir (no global npm install).
export PATH="$WORK/agentcore-cli/node_modules/.bin:$HOME/.local/bin:$PATH"

# Docker Desktop's CLI, when it is not on PATH yet.
[[ -d /Applications/Docker.app/Contents/Resources/bin ]] && export PATH="$PATH:/Applications/Docker.app/Contents/Resources/bin"

aws_env() {
  # Real AWS only: drop any Emulator settings, then pick the profile and Region.
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
}

# with_timeout SECONDS CMD... -> run CMD, killed after SECONDS (macOS has no `timeout`)
with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }

# load_state -> read STACK_ID, RUNTIME_ID, CODEBUILD_PROJECT recorded by run.sh --real-aws
load_state() {
  STACK_ID=""; RUNTIME_ID=""; CODEBUILD_PROJECT=""
  # shellcheck disable=SC1090
  [[ -f "$STATE_FILE" ]] && source "$STATE_FILE"
  return 0
}
