#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R044 run: three harness sessions of different sizes, then the session ids to look up.
#
#   ./run.sh            the three sessions (plus an Amazon Ergo session if the account has access)
#   ./run.sh --report   only print each session's estimated cost from the priced spans
#
# Cost shows in the AgentCore Observability console within minutes; see docs/console_walkthrough.md.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

MODE=sessions
while [[ $# -gt 0 ]]; do
  case "$1" in
    --report) MODE=report ;;
    -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac
  shift
done
load_config

if [[ "$MODE" == "report" ]]; then py src/cost_report.py; exit $?; fi

FILTERS="$(cost_metric_filters)"
if [[ -z "$FILTERS" ]]; then
  warn "Cost metrics look off (no $COST_NAMESPACE metric filter on $SPANS_LOG_GROUP)."
  warn "The console still shows cost; the alarm gets no data. See the console step in README.md."
else
  ok "Cost metrics are on (metric filters: $FILTERS)"
fi

ERGO=()
if ergo_available; then
  ok "Amazon Ergo is listed for this account: adding session 4 (research on $R044_ERGO_MODEL_ID)"
  ERGO=(--ergo)
else
  warn "Amazon Ergo is not listed for this account, so the model-price comparison session is skipped."
fi

py src/generate_sessions.py "${ERGO[@]+"${ERGO[@]}"}"
log ""
log "Next: open the AgentCore Observability console (docs/console_walkthrough.md), or wait"
log "5 to 15 minutes and run ./verify.sh, which reads the same figures by API."
