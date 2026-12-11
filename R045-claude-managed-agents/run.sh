#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R045 Claude Managed Agents for Amazon Bedrock: a long-running agent in your account.
#
#   ./run.sh                run the demo on real AWS (default; ./setup.sh first)
#   ./run.sh --real-aws     same as above
#   ./run.sh --dry-run      print the three API request bodies; no AWS calls, no account needed
#   ./run.sh --emulator     not available: AWS Emulator has no model of this service (explains and exits)
#
# Options: --profile NAME, --region NAME, --config FILE, --model ID, --keep-session, --timeout SECONDS
# One run: creates an agent and a session, streams the agent's steps, downloads chart and summary
# into ./out/, prints a CloudTrail lookup, deletes the session. The agent stays (agents can only be
# archived) until ./teardown.sh archives it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=real; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; MODEL=""; EXTRA=(); TIMEOUT=600
while [[ $# -gt 0 ]]; do
  case "$1" in
    --real-aws) MODE=real ;;
    --dry-run) MODE=dry ;;
    --emulator) MODE=emulator ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    --model) MODEL="${2:?}"; shift ;;
    --timeout) TIMEOUT="${2:?}"; shift ;;
    --keep-session) EXTRA+=(--keep-session) ;;
    -h|--help) sed -n '4,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"

if [[ "$MODE" == "emulator" ]]; then
  warn "AWS Emulator has no API model for Claude Managed Agents (the agent loop runs in the service)."
  warn "Use --dry-run to rehearse the request shapes offline, or --real-aws for the live demo."
  exit 0
fi

MODEL="${MODEL:-$MODEL_ID}"
require_cmd python3
if [[ "$MODE" == "dry" ]]; then
  exec python3 "$HERE/src/run_agent.py" --dry-run --region "${REGION_FLAG:-$(cfg_get region us-east-1)}" \
    --bucket demo-bucket --runtime-arn "arn:aws:bedrock-agentcore:us-east-1:123456789012:runtime/cma_tool_runner-EXAMPLE" \
    --role-arn "arn:aws:iam::123456789012:role/$SESSION_ROLE" --model "$MODEL" --prefix "$PREFIX"
fi

use_real_aws
require_cmd aws
require_role_session
BUCKET="$(bucket_name)"
RUNTIME_ARN="$(stack_output RuntimeArn)"
[[ -n "$RUNTIME_ARN" && "$RUNTIME_ARN" != "None" ]] || die "Stack $STACK not found or has no runtime. Run ./setup.sh first."

info "Region $AWS_REGION, model $MODEL, runtime ${RUNTIME_ARN##*/}"
rm -rf "$HERE/out"
set +e
python3 "$HERE/src/run_agent.py" --region "$AWS_REGION" --bucket "$BUCKET" --runtime-arn "$RUNTIME_ARN" \
  --role-arn "$(session_role_arn)" --model "$MODEL" --prefix "$PREFIX" --out "$HERE/out" --timeout "$TIMEOUT" ${EXTRA[@]+"${EXTRA[@]}"}
RC=$?
set -e

echo
info "Next: ./verify.sh checks the outputs; ./verify.sh --cloudtrail shows the audit trail (events can lag a few minutes)"
exit "$RC"
