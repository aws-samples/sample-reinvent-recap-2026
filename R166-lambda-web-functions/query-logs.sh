#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Ask CloudWatch Logs Insights what the Web Function did in the last few minutes:
# how many execution environments it used, requests served, peak concurrency on one environment,
# and total CPU seconds. Uses the per-environment summary records the runtime writes every minute.
#
#   ./query-logs.sh [--minutes 10] [--profile NAME] [--region NAME] [--config FILE]
#
# The summaries arrive about once a minute, so run this a minute or two after the load test.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
require_cmd aws

MINUTES=10; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --minutes) MINUTES="${2:?}"; shift ;;
    --yes) ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    *) die "Unknown option '$1'." ;;
  esac; shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
# Bash evaluates arithmetic operands as expressions, so only plain digits may reach $((...)).
[[ "$MINUTES" =~ ^[0-9]{1,4}$ ]] || die "--minutes must be a whole number up to 9999, not '$MINUTES'."
NAME="$(cfg_get function_name r166-web-dashboard)"
PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"; REGION="${REGION_FLAG:-$(cfg_get region us-east-1)}"
leave_emulator_env
[[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""

GROUP="/aws/lambda/web/$NAME"
QUERY='filter type="platform.invokeSummary" | stats count_distinct(record.instanceId) as environments, sum(record.metrics.requests) as totalRequests, max(record.metrics.concurrentRequests) as peakConcurrency, sum(record.metrics.cpuTimeMs)/1000 as totalCpuSeconds'
NOW=$(date +%s)
info "Logs Insights on $GROUP, last $MINUTES minutes"
QID="$(aws logs start-query --log-group-name "$GROUP" --start-time $((NOW - MINUTES * 60)) --end-time "$NOW" \
  --query-string "$QUERY" --query queryId --output text)" || die "Could not start the query. Has the function served traffic yet, and does $GROUP exist?"

for _ in $(seq 30); do
  OUT="$(aws logs get-query-results --query-id "$QID" --output json)"
  STATUS="$(printf '%s' "$OUT" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>console.log(JSON.parse(d).status))')"
  [[ "$STATUS" == "Complete" || "$STATUS" == "Failed" || "$STATUS" == "Cancelled" ]] && break
  sleep 2
done
printf '%s' "$OUT" | node -e '
let d=""; process.stdin.on("data",c=>d+=c).on("end",()=>{
  const r = JSON.parse(d);
  if (r.status !== "Complete") { console.log("Query status:", r.status); process.exit(1); }
  if (!r.results.length) { console.log("No summary records yet. They are written about once a minute: wait a minute and run this again."); return; }
  const row = Object.fromEntries(r.results[0].map(f => [f.field, f.value]));
  const n = (v) => v === undefined ? "-" : (+v).toLocaleString(undefined, { maximumFractionDigits: 2 });
  console.log("");
  console.log("Execution environments that reported: " + n(row.environments) + "  (every environment that existed in the window, busy or idle)");
  console.log("Requests completed:                 " + n(row.totalRequests) + "  (a stream counts when it ends)");
  console.log("Peak concurrent requests on one environment: " + n(row.peakConcurrency));
  console.log("Total CPU across all environments: " + n(row.totalCpuSeconds) + " s");
});'
