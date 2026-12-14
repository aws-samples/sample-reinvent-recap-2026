#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R044 verify: offline gates, then the Verification checks that an API can answer.
#
#   ./verify.sh                    gates, then: cost per session, alarm exists, alarm metric has data
#   ./verify.sh --offline          gates only
#   R044_WAIT_MINUTES=15 ./verify.sh   wait up to 15 minutes for every session to be priced
#
# The console view itself needs a person: see docs/console_walkthrough.md.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

OFFLINE=0
[[ "${1:-}" == "--offline" ]] && OFFLINE=1

info "Offline gates"
( cd "$HERE"
  for f in lib.sh setup.sh run.sh verify.sh teardown.sh; do bash -n "$f"; done
  ok "bash -n on every script"
  # One command per line: set -e ignores a failure on the left of &&, so a chain would print PASS.
  uv run --quiet ruff check src cdk tests
  uv run --quiet ruff format --check src cdk tests >/dev/null
  ok "ruff check and ruff format --check"
  uv run --quiet mypy --strict >/dev/null
  ok "mypy --strict (src, cdk, tests)"
  uv run --quiet pytest -q >/dev/null
  ok "pytest" )

[[ "$OFFLINE" == "1" ]] && exit 0
load_config
FAIL=0
info "1/3 Estimated cost for each session (priced spans in $SPANS_LOG_GROUP, by API)"
if py src/cost_report.py --wait-minutes "${R044_WAIT_MINUTES:-0}"; then
  ok "every session has a non-blank estimated cost"
else
  warn "some session has no priced span yet. Cost appears with a delay: rerun with R044_WAIT_MINUTES=15."
  FAIL=1
fi

info "2/3 Alarm $R044_ALARM_NAME exists"
ALARM="$(aws cloudwatch describe-alarms --alarm-names "$R044_ALARM_NAME" \
  --query 'MetricAlarms[0].[Namespace,MetricName,Threshold,StateValue]' --output text)"
if [[ "$ALARM" == "$COST_NAMESPACE"* ]]; then ok "alarm: $ALARM"; else warn "no alarm (got: $ALARM)"; FAIL=1; fi

info "3/3 The alarm's metric has datapoints ($COST_NAMESPACE EstimatedCostTotal, Currency=USD, last 3 h)"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
START="$(date -u -v-3H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '-3 hours' +%Y-%m-%dT%H:%M:%SZ)"
POINTS="$(aws cloudwatch get-metric-statistics --namespace "$COST_NAMESPACE" \
  --metric-name EstimatedCostTotal --dimensions Name=Currency,Value=USD \
  --start-time "$START" --end-time "$NOW" --period 300 --statistics Sum \
  --query 'length(Datapoints)' --output text)"
if [[ "$POINTS" =~ ^[0-9]+$ && "$POINTS" -gt 0 ]]; then
  ok "$POINTS datapoints"
else
  FILTERS="$(cost_metric_filters)"
  warn "no datapoints yet. Cost metric filters on $SPANS_LOG_GROUP: ${FILTERS:-none}"
  [[ -z "$FILTERS" ]] && warn "Cost metrics are off. Turn them on in the console (README.md, 'The one console step'), then ./run.sh again."
  FAIL=1
fi

log ""
log "Needs a person: open the AgentCore console > Observability > Sessions, Agent = $R044_HARNESS_NAME,"
log "and check that the three session ids from ./run.sh show a figure in Total cost (not a dash)."
[[ "$FAIL" == "0" ]] || die "Verify: an API check above did not pass."
ok "Verify complete (API part). Console part: docs/console_walkthrough.md."
