#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R166 AWS Lambda Web Functions: a plain Node.js web server, unchanged, on Lambda.
#
#   ./run.sh                 Local mode (default). No AWS account. Runs the app on your machine and
#                            opens 300 streaming requests against it.
#   ./run.sh --emulator      Deploys the same app/ to AWS Emulator (no account) and calls the endpoint
#                            it serves. Add --keep to leave it running and open it in a browser.
#   ./run.sh --real-aws      Deploys the same app/ folder to your AWS account, load tests the live URL
#                            and reads the CloudWatch summary. Asks before creating anything.
#
# Options: --config FILE, --profile NAME, --region NAME (real AWS), --yes (skip prompts),
#          --keep (leave the local server or Emulator running), -h/--help
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

MODE=local; YES=0; KEEP=0; PASS=(); CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --yes) YES=1; PASS+=(--yes) ;;
    --keep) KEEP=1 ;;
    --config) CONFIG_FILE="${2:?}"; PASS+=(--config "$2"); shift ;;
    --profile) PASS+=(--profile "${2:?}"); shift ;;
    --region) PASS+=(--region "${2:?}"); shift ;;
    -h|--help) sed -n '4,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac; shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
require_cmd node curl
TOTAL="$(cfg_get load_total 300)"; PARALLEL="$(cfg_get load_parallel 200)"; SECS="$(cfg_get load_seconds 30)"
# A typo here would aim a very large load at a public endpoint, so keep the values bounded.
[[ "$TOTAL" =~ ^[0-9]{1,4}$ && "$PARALLEL" =~ ^[0-9]{1,4}$ && "$SECS" =~ ^[0-9]{1,3}$ ]] \
  || die "load_total and load_parallel must be whole numbers up to 9999, load_seconds up to 999."
mkdir -p "$HERE/out"

case "$MODE" in
  local)
    PORT="$(cfg_get local_port 3000)"
    curl -s --max-time 1 "http://127.0.0.1:$PORT/healthz" >/dev/null 2>&1 && die "Something is already listening on port $PORT. Stop it, or set local_port in config.yaml."
    info "Starting the app on your machine: AWS_LAMBDA_HTTP_ENDPOINT=127.0.0.1:$PORT node app/index.js"
    ( cd "$HERE/app" && R166_LOCAL=1 AWS_LAMBDA_HTTP_ENDPOINT="127.0.0.1:$PORT" exec node index.js ) >"$HERE/out/local.log" 2>&1 &
    APP_PID=$!
    echo "$APP_PID" >"$HERE/out/local.pid"
    stop_local() {
      if [[ "$KEEP" != "1" && -f "$HERE/out/local.pid" ]]; then
        kill "$APP_PID" 2>/dev/null || true; wait "$APP_PID" 2>/dev/null || true; rm -f "$HERE/out/local.pid"
      fi
    }
    trap stop_local EXIT
    for _ in $(seq 20); do curl -s --max-time 1 "http://127.0.0.1:$PORT/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
    curl -s --max-time 2 "http://127.0.0.1:$PORT/healthz" >/dev/null || die "The app did not start. See out/local.log."
    ok "Dashboard: http://127.0.0.1:$PORT  (open it in a browser to watch the counters)"
    "$HERE/load.sh" "http://127.0.0.1:$PORT" "$TOTAL" "$PARALLEL" "$SECS"
    log ""
    log "One Node.js process held all of those streams. On Lambda, each execution environment is that same"
    log "process, serving up to 128 requests at once (64 by default). Run ./run.sh --real-aws to see it live."
    [[ "$KEEP" == "1" ]] && log "The app is still running (--keep). Stop it with ./teardown.sh."
    ;;
  emulator)
    if [[ "$KEEP" == "1" ]]; then "$HERE/emulator-probe.sh" --keep; else "$HERE/emulator-probe.sh"; fi
    ;;
  real)
    "$HERE/deploy.sh" ${PASS[@]+"${PASS[@]}"}
    # From here the public endpoint exists. If a later step fails, still say how to remove it.
    endpoint_reminder() {
      local rc=$?
      [[ "$rc" == 0 ]] || warn "Stopped early, but the public endpoint is still up. Remove it with: ./teardown.sh --real-aws"
    }
    trap endpoint_reminder EXIT
    URL="$(cat "$HERE/out/url.txt")"
    "$HERE/load.sh" "$URL" "$TOTAL" "$PARALLEL" "$SECS"
    info "Waiting 2 minutes: each environment writes a summary for every minute, and they take a moment to arrive"
    sleep 120
    "$HERE/query-logs.sh" ${PASS[@]+"${PASS[@]}"} --minutes 5 || warn "Run ./query-logs.sh again in a minute."
    log ""
    log "Dashboard: $URL"
    warn "The endpoint is public. When you are done: ./teardown.sh --real-aws"
    ;;
esac
