#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Settings shared by setup.sh, run.sh, verify.sh, teardown.sh and scripts/open_pr.sh.
# Source this file; do not execute it.
# shellcheck disable=SC2034  # the variables below are read by the scripts that source this file
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PROFILE="$(cfg_get profile "")"
REGION="$(cfg_get region us-west-2)"
SPACE_NAME="$(cfg_get agent_space_name r076-ops-agent-space)"
PREFIX="$(cfg_get name_prefix r076)"
GH_OWNER="$(cfg_get github_org "")"
GH_REPO="$(cfg_get github_repo sample-r076-ops-agent-code-risk)"
REVIEW_DEPTH="$(cfg_get branch_review_depth static-analysis)"
WAIT_MINUTES="$(cfg_get review_wait_minutes 20)"
LOGIN_PATTERN="$(cfg_get agent_login_pattern '(?i)(devops-agent|ops-agent)')"
WORK="$(cfg_get work_dir "$HOME/.cache/sample-reinvent-recap-2026/r076")"; WORK="${WORK/#\~/$HOME}"
# aws-cdk-lib 2.278.0 writes cloud assembly schema 55, which needs CDK CLI 2.1149.0 or later.
CDK_CLI_VERSION="$(cfg_get cdk_cli_version 2.1149.0)"
CDK_CLI_DIR="$HOME/.cache/sample-reinvent-recap-2026/r076-cdk-cli"

APP_STACK="$PREFIX-sample-app"
STATE_FILE="$WORK/state.env"   # AGENT_SPACE_ID, PR_NUMBER, written by run.sh
CLONE="$WORK/repo"             # working copy of the sample GitHub repo
CDK_OUT="$HERE/.cdk.out"
PR_BRANCH="restock-feature"

# The sample repo name must start with sample-, so a real project is never named here by mistake.
[[ "$GH_REPO" =~ ^sample-[A-Za-z0-9._-]{1,80}$ ]] \
  || die "github_repo must start with 'sample-' and use letters, digits, '.', '_' or '-' (got '$GH_REPO')."

case "$REVIEW_DEPTH" in
  static-analysis|verification-testing) ;;
  *) die "branch_review_depth must be static-analysis or verification-testing (got '$REVIEW_DEPTH')." ;;
esac

# Stack, role, table and log group names are built from these two, and teardown deletes by them.
[[ "$SPACE_NAME" =~ ^r076[0-9a-z-]{0,30}$ ]] \
  || die "agent_space_name must start with 'r076' and use lowercase letters, digits or '-' (got '$SPACE_NAME')."
[[ "$PREFIX" =~ ^r076[0-9a-z-]{0,20}$ ]] \
  || die "name_prefix must start with 'r076' and use lowercase letters, digits or '-' (got '$PREFIX')."

# teardown.sh runs rm -rf on WORK, so it must stay inside the demo's own cache folder.
case "$WORK" in
  *..*) die "work_dir must not contain '..' (got '$WORK')." ;;
  "$HOME"/.cache/sample-reinvent-recap-2026/?*) ;;
  *) die "work_dir must be under ~/.cache/sample-reinvent-recap-2026/ (got '$WORK')." ;;
esac

# stack_state NAME -> none | ours | foreign. "ours" only when the stack carries this demo's tag,
# which both CDK apps set (cdk.Tags.of(app).add("demo", DEMO_TAG)).
DEMO_TAG="r076-ops-agent-code-risk"
stack_state() {
  local tag
  tag="$(aws cloudformation describe-stacks --stack-name "$1" \
    --query "Stacks[0].Tags[?Key=='demo'].Value | [0]" --output text 2>/dev/null)" || { echo none; return 0; }
  if [[ "$tag" == "$DEMO_TAG" ]]; then echo ours; else echo foreign; fi
}

aws_env() {
  # Real AWS: drop any Emulator settings, then pick the profile and Region.
  leave_emulator_env
  [[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
  export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" CDK_DEFAULT_REGION="$REGION"
  export R076_AGENT_SPACE_NAME="$SPACE_NAME" NAME_PREFIX="$PREFIX"
}

gh_env() {
  [[ -n "$GH_OWNER" ]] || GH_OWNER="$(gh api user --jq .login)"
  FULL_REPO="$GH_OWNER/$GH_REPO"
}

r076() { (cd "$HERE" && PYTHONPATH="$HERE/src" uv run --quiet python -m r076.cli "$@"); }

# The demo's own pinned CDK CLI, installed outside the repo (no global npm install).
cdk() { "$CDK_CLI_DIR/node_modules/.bin/cdk" "$@"; }
ensure_cdk() {
  if [[ "$(cdk --version 2>/dev/null | cut -d' ' -f1)" != "$CDK_CLI_VERSION" ]]; then
    info "Installing the AWS CDK CLI $CDK_CLI_VERSION into $CDK_CLI_DIR"
    npm install --silent --no-fund --no-audit --prefix "$CDK_CLI_DIR" "aws-cdk@$CDK_CLI_VERSION" >&2
  fi
}

# cdk_agent_space ARGS... / cdk_app ARGS... -> run the CDK CLI on one of the two apps
cdk_agent_space() { (cd "$HERE/cdk" && cdk "$@"); }
cdk_app() {
  # CDK runs --app through a shell, so quote the checkout path (it may contain spaces).
  (cd "$HERE/sample-app" && cdk --app "uv run --quiet --project $(printf %q "$HERE") python app.py" \
    -o "$CDK_OUT/sample-app" "$@")
}

load_state() {
  AGENT_SPACE_ID=""; PR_NUMBER=""; REPO_CREATED_BY_DEMO=""
  # shellcheck disable=SC1090
  [[ -f "$STATE_FILE" ]] && source "$STATE_FILE"
  return 0
}

save_state() { # save_state KEY VALUE
  mkdir -p "$WORK"; touch "$STATE_FILE"
  grep -v "^$1=" "$STATE_FILE" > "$STATE_FILE.tmp" || true
  printf '%s=%q\n' "$1" "$2" >> "$STATE_FILE.tmp"
  mv "$STATE_FILE.tmp" "$STATE_FILE"
}
