#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Read the published fidelity scores for the services this demo uses, from the latest AWS Emulator
# release (asset scores.json.gz on https://github.com/aws/aws-emulator/releases). Writes fidelity.md.
#
#   ./fidelity.sh                  scores for S3, DynamoDB, SQS and STS
#   ./fidelity.sh Name1 Name2      other services, by Smithy service name (for example AmazonSQS)
#
# A "unit" is one fidelity test. The score is units passed out of units total. Scores change with
# every release and only compare when they use the same version of the fidelity tests.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
require_cmd curl jq gunzip

if [[ $# -gt 0 ]]; then NAMES=("$@"); else NAMES=(AmazonS3 DynamoDB_20120810 AmazonSQS AWSSecurityTokenServiceV20110615); fi
NAMES_JSON="$(printf '%s\n' "${NAMES[@]}" | jq -R . | jq -s .)"

info "Finding the latest AWS Emulator release"
REL="$(curl -fsSL https://api.github.com/repos/aws/aws-emulator/releases/latest)" || die "Could not reach the GitHub API (rate limit or no network)."
TAG="$(printf '%s' "$REL" | jq -r .tag_name)"
URL="$(printf '%s' "$REL" | jq -r '.assets[] | select(.name=="scores.json.gz") | .browser_download_url')"
[[ -n "$URL" && "$URL" != "null" ]] || die "Release $TAG has no scores.json.gz asset."

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
info "Downloading scores for $TAG"
curl -fsSL -o "$TMP/scores.json.gz" "$URL"
gunzip -c "$TMP/scores.json.gz" >"$TMP/scores.json"

OUT="$HERE/fidelity.md"
{
  echo "# AWS Emulator fidelity for this demo"
  echo
  echo "Release: \`$TAG\`   Scored at: $(jq -r .scoredAt "$TMP/scores.json")   Commit: \`$(jq -r .commit "$TMP/scores.json" | cut -c1-10)\`"
  echo
  echo "| Service | Passed | Total | Score |"
  echo "|---|---:|---:|---:|"
  jq -r --argjson names "$NAMES_JSON" '
    [ .units[] | . as $u | $u.services[]
      | select(. as $s | $names | any(. as $n | $s | endswith("#" + $n)))
      | {svc: (split("#")[1]), pass: ($u.outcome == "pass")} ]
    | group_by(.svc)
    | map({svc: .[0].svc, pass: (map(select(.pass)) | length), total: length})
    | .[] | "| \(.svc) | \(.pass) | \(.total) | \((.pass * 1000 / .total | round) / 10)% |"' "$TMP/scores.json"
  echo
  echo "## Operations the fidelity tests saw return HTTP 501 (not implemented yet)"
  echo
  jq -r --argjson names "$NAMES_JSON" '
    [ .units[] | select(.detail.actual.status == 501) | . as $u | $u.services[]
      | select(. as $s | $names | any(. as $n | $s | endswith("#" + $n)))
      | "\(split("#")[1]): \($u.detail.operation)" ] | unique | .[] | "- \(.)"' "$TMP/scores.json"
} >"$OUT"
cat "$OUT"
info "Wrote $OUT"
