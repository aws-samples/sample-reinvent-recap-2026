#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R045 verify: checks the last run's outputs against a calculation of our own.
#
#   ./verify.sh                 summary.md names the top 3 products by revenue with the right totals;
#                               top3.png is a PNG
#   ./verify.sh --cloudtrail    also look up what CloudTrail Event history recorded for the session
#                               (management events only; can lag by a few minutes)
# Reads ./out/ (written by ./run.sh).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; TRAIL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cloudtrail) TRAIL=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
OUT="$HERE/out"
[[ -f "$OUT/summary.md" && -f "$OUT/top3.png" ]] || die "No outputs in $OUT. Run ./run.sh first."

[[ "$(head -c 8 "$OUT/top3.png" | od -An -tx1 | tr -d ' \n')" == "89504e470d0a1a0a" ]] || die "top3.png is not a PNG"  # PNG signature  # pragma: allowlist secret
ok "top3.png is a PNG ($(wc -c < "$OUT/top3.png" | tr -d ' ') bytes)"
python3 "$HERE/src/check_summary.py" "$HERE/data/sales.csv" "$OUT/summary.md"
ok "summary.md matches the top 3 products computed from data/sales.csv"

if [[ "$TRAIL" == "1" ]]; then
  use_real_aws
  SID="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["session_id"])' "$OUT/session.json")"
  AID="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["agent_id"])' "$OUT/session.json")"
  info "CloudTrail Event history, last 60 minutes, events naming $SESSION_ROLE, CmaToolRunnerRuntimeRole, $AID or $SID"
  START="$(python3 -c 'import datetime;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(minutes=60)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
  for ev in CreateAnthropicAgent CreateAnthropicSession CreateAnthropicSessionConnection AssumeRole DeleteAnthropicSession; do
    aws cloudtrail lookup-events --start-time "$START" \
      --lookup-attributes AttributeKey=EventName,AttributeValue="$ev" --max-results 50 \
      --query "Events[].CloudTrailEvent" --output json 2>/dev/null |
      python3 "$HERE/src/trail_filter.py" "$SESSION_ROLE" CmaToolRunnerRuntimeRole "$AID" "$SID" || true
  done | sort
  echo "(management events only; model calls and session events are data events and are not in Event history.)"
fi
