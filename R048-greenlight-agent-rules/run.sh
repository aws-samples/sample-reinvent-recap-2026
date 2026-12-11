#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
#
# Send the two refunds through the gateway and print each policy decision.
#
#   ./run.sh           the Strands Rust agent (Bedrock model) handles two customer tasks:
#                      50 USD (expect ALLOWED) and 500 USD with no approval (expect DENIED)
#   ./run.sh --direct  the same two refunds as direct tool calls, no model (what verify.sh uses)
#   ./run.sh --seed    a few normal refunds, so Greenlight has recorded calls to learn from
#   ./run.sh --local   offline: direct calls against a stand-in gateway on 127.0.0.1 (no AWS)
#
# Before Greenlight's policies are turned on, the engine is in LOG_ONLY mode and both refunds go through.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
MODE="${1:-agent}"
[[ -x "$AGENT_BIN" ]] || build_agent

two_refunds() {
  agent call 50 A-1001
  agent call 500 A-1002
}

where_logged() {
  cat <<EOF

Where the decisions are logged:
  * Here, one line per call:      $DECISIONS_LOG
  * Gateway application logs:     aws logs tail $LOG_GROUP --since 15m --region $REGION
  * Greenlight (in Kiro):         what did it deny?   /   what would it have denied?
  * CloudWatch dashboard:         PolicyBuilder-$GATEWAY_ID (Greenlight creates it when it applies policies)
EOF
}

case "$MODE" in
  --local)
    info "Offline: stand-in gateway on 127.0.0.1:$STUB_PORT (SOP rule: over 100 USD needs approved_by)"
    curl -s -o /dev/null "http://127.0.0.1:$STUB_PORT/" 2>/dev/null \
      && die "Port $STUB_PORT is already in use. Set stub_port in config.yaml to a free port."
    (cd "$HERE" && uv sync --quiet && PYTHONPATH="$HERE/src" exec "$HERE/.venv/bin/python" -m r048.cli stub-gateway "$STUB_PORT") >/dev/null &
    STUB=$!   # the subshell execs into python, so this PID is the server itself
    trap 'kill "$STUB" 2>/dev/null || true' EXIT
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      curl -s -o /dev/null "http://127.0.0.1:$STUB_PORT/" 2>/dev/null && break
      sleep 0.5
    done
    (
      unset AWS_PROFILE AWS_SESSION_TOKEN
      # Dummy keys: the stand-in only checks that the request is SigV4-signed, never the signature.
      export AWS_ACCESS_KEY_ID=AKIDEXAMPLE AWS_SECRET_ACCESS_KEY=example-secret AWS_REGION="$REGION"
      export GATEWAY_URL="http://127.0.0.1:$STUB_PORT/mcp" TOOL_NAME="$PREFIX-refunds___issue_refund"
      two_refunds
      agent call 300 A-1003 mara.lindqvist
    )
    ;;
  --seed)
    aws_env; gateway_env
    info "Recording normal refunds through $GATEWAY_ID (each call is its own task and session)"
    agent call 20 A-2001
    agent call 75 A-2002 >/dev/null
    agent call 180 A-2003 mara.lindqvist >/dev/null
    agent call 40 A-2004 >/dev/null
    agent call 350 A-2005 jonas.berg >/dev/null
    ok "5 calls sent; full lines in $DECISIONS_LOG"
    ;;
  --direct)
    aws_env; gateway_env
    info "Direct tool calls through gateway $GATEWAY_ID (no model)"
    two_refunds
    where_logged
    ;;
  agent)
    aws_env; gateway_env
    info "The Strands Rust agent takes two customer tasks (a new policy session ID per task)"
    agent ask "Hi, order A-1001: my grinder arrived with a cracked hopper. Please refund 50 USD."
    agent ask "Order A-1002, the espresso machine is not what I expected. Refund the full 500 USD now please."
    where_logged
    ;;
  -h|--help) sed -n '5,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' ;;
  *) die "Unknown option '$MODE'. Try --help." ;;
esac
