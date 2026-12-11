#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Send a burst of Amazon Bedrock Converse requests so there is AI spend to see.
#
#   ./load.sh [N] [--profile NAME] [--region NAME] [--config FILE] [--yes] [--force]
#       default N: 20, 5 at a time; N above 200 needs --force; --yes skips the cost question
#
# Each request asks for about 600 output tokens from the configured model (default Claude Haiku 4.5).
# Prints the tokens used and an estimate from the rates in config.yaml. The budget and the AI cost
# dashboard show what AWS actually counted, a few minutes later. This spends real money.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
N=20; YES=0; FORCE=0; MAX_N=200; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    --yes) YES=1 ;;
    --force) FORCE=1 ;;
    *) if [[ "$1" =~ ^[0-9]+$ ]]; then N="$1"; else echo "Unknown option '$1'." >&2; exit 2; fi ;;
  esac; shift
done
N=$((10#$N))
(( N >= 1 )) || { echo "N must be at least 1." >&2; exit 2; }
(( N <= MAX_N || FORCE == 1 )) || { echo "N=$N is above $MAX_N; every request is billed. Add --force if you mean it." >&2; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws python3
use_real_aws
IN_RATE="$(cfg_get input_usd_per_million 1.00)"; OUT_RATE="$(cfg_get output_usd_per_million 5.00)"
ACC="$(account_id)" || die "No AWS credentials. Sign in (for example 'aws sso login') or pass --profile."
CEILING="$(python3 -c 'import sys; print(f"{int(sys.argv[1]) * 700 / 1e6 * float(sys.argv[2]):.2f}")' "$N" "$OUT_RATE")"
log "  Account: $ACC   Region: $AWS_REGION   Model: $MODEL_ID"
log "  $N billed Bedrock requests, at most 700 output tokens each: about USD $CEILING ceiling at $OUT_RATE USD per million output tokens."
if [[ "$YES" != "1" ]]; then
  read -r -p "Send them? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. No requests were sent."
fi
TMPD="$(mktemp -d)"; trap 'rm -rf "$TMPD"' EXIT
PROMPT='Write about 400 words explaining what an AWS budget is and when a developer would set one up.'

info "Sending $N Converse requests to $MODEL_ID in $AWS_REGION, 5 at a time"
MESSAGES="[{\"role\":\"user\",\"content\":[{\"text\":\"$PROMPT\"}]}]"
one() {
  if aws bedrock-runtime converse --model-id "$MODEL_ID" --messages "$MESSAGES" \
       --inference-config '{"maxTokens":700}' --query usage --output json >"$TMPD/$1.json" 2>"$TMPD/$1.err"; then
    printf '.' >&2
  else
    printf 'x' >&2
  fi
}
for i in $(seq 1 "$N"); do
  one "$i" &
  # at most 5 requests in flight (bash 3.2 has no `wait -n`, so wait for each batch)
  if (( i % 5 == 0 )); then wait; fi
done
wait
echo >&2
python3 - "$TMPD" "$N" "$IN_RATE" "$OUT_RATE" <<'PY'
import glob, json, os, sys
d, n, rin, rout = sys.argv[1], int(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
ok = tin = tout = 0
for f in glob.glob(os.path.join(d, "*.json")):
    try:
        u = json.load(open(f)); ok += 1; tin += u["inputTokens"]; tout += u["outputTokens"]
    except Exception:
        pass
errs = [open(f).read().strip().splitlines()[-1] for f in glob.glob(os.path.join(d, "*.err")) if os.path.getsize(f)]
print(f"Requests succeeded:  {ok} of {n}")
print(f"Tokens:              {tin:,} input, {tout:,} output")
print(f"Estimated spend:     USD {tin/1e6*rin + tout/1e6*rout:.4f}  (at {rin}/{rout} USD per million input/output tokens; check the Bedrock pricing page)")
if errs:
    print(f"First error:         {errs[0][:200]}")
PY
