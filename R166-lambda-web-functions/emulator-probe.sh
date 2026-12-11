#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Run the Lambda Web Functions control plane against AWS Emulator, with no AWS account.
#
#   ./emulator-probe.sh [--keep]
#
# What it does, in order (each step reports OK, NOT IMPLEMENTED (501), or the error it got):
#   1. starts an Emulator (reusing _shared/emulator) and points the AWS CLI at it
#   2. tries the one-command deploy: aws lambda-web deploy --name ... --code app
#   3. if that did not finish, builds the same resources step by step with the API calls
#      (IAM role, versioned S3 bucket, code zip, create-web-function with a revision and endpoint)
#   4. reads them back (get, list, endpoint domain)
#   5. calls the endpoint the Emulator publishes: it runs app/ for each request and answers
#   6. deletes the Web Function (unless --keep, which leaves it running for the browser)
# It writes the results to out/emulator-support.md.
#
# The Emulator runs your code in an embedded JavaScript engine, a fresh one per request, with the
# core modules http, events, path, url, querystring, util, os and buffer. So the dashboard and the
# JSON API answer, but streams are not held open and counters reset per request. Run ./run.sh (local)
# for the streaming dashboard and ./run.sh --real-aws to see one environment serve many requests.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"
require_cmd aws node curl zip

KEEP=0; [[ "${1:-}" == "--keep" ]] && KEEP=1
CONFIG_FILE="${CONFIG_FILE:-}"; if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
PORT="$(cfg_get emulator_port 9297)"
NAME="r166-emulator-demo"
mkdir -p "$HERE/out"; REPORT="$HERE/out/emulator-support.md"
TMP="$(mktemp -d)"; STARTED=0
cleanup() { rm -rf "$TMP"; if [[ "$STARTED" == "1" && "$KEEP" != "1" ]]; then "$SHARED/emulator/stop-emulator.sh" "$PORT" >/dev/null 2>&1 || true; fi; }
trap cleanup EXIT

# with_timeout SECONDS cmd... (portable: macOS has no GNU timeout)
with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$s" "$@"; }

# Publish a range of resource endpoint ports so the Web Function endpoint is reachable from this machine.
export EMULATOR_ENDPOINT_PORTS=20
if emulator_healthy "$PORT"; then
  info "Using the Emulator already running on port $PORT"
  warn "If it was started without resource endpoint ports, the endpoint URL will not be reachable. Run ./teardown.sh first for a clean start."
else
  "$SHARED/emulator/start-emulator.sh" "$PORT" || die "Could not start the Emulator."; STARTED=1
fi
# shellcheck source=../_shared/emulator/emulator-env.sh
source "$SHARED/emulator/emulator-env.sh" "$PORT"
export AWS_PAGER="" AWS_MAX_ATTEMPTS=1
EMU_VERSION="$(curl -s --cacert "$AWS_CA_BUNDLE" "https://127.0.0.1:$PORT/__admin/health" || true)"

ROWS=()
# step LABEL cmd... -> runs, prints a result line, records a table row, returns the command's status
step() {
  local label="$1"; shift
  local out rc verdict
  out="$("$@" 2>&1)"; rc=$?
  if [[ $rc -eq 0 ]]; then verdict="OK"
  elif printf '%s' "$out" | grep -qE 'NotImplemented|not implemented'; then verdict="NOT IMPLEMENTED (501)"
  elif [[ $rc -eq 142 ]]; then verdict="TIMED OUT"
  else verdict="ERROR: $(printf '%s' "$out" | grep -E 'error|Error' | tail -n 1 | cut -c1-160)"; fi
  printf '  %-58s %s\n' "$label" "$verdict"
  ROWS+=("| \`$label\` | $verdict |")
  LAST_OUT="$out"
  return $rc
}

info "1. One-command deploy against the Emulator"
DEPLOY_OK=0
if step "aws lambda-web deploy --name $NAME --code app" with_timeout 90 aws lambda-web deploy --name "$NAME" --code "$HERE/app" --create --no-wait; then
  DEPLOY_OK=1
fi
printf '%s\n' "$LAST_OUT" | tail -n 8 | sed 's/^/      /'

if [[ "$DEPLOY_OK" != "1" ]]; then
  info "2. The same resources, step by step with the API"
  NAME="r166-emulator-api"
  BUCKET="r166-emulator-code-$$"
  cat >"$TMP/trust.json" <<'JSON'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}
JSON
  step "iam create-role" aws iam create-role --role-name "awscli-lambdaweb-$NAME" --assume-role-policy-document "file://$TMP/trust.json" --query Role.Arn --output text
  ROLE_ARN="$(printf '%s' "$LAST_OUT" | tail -n 1)"
  step "s3api create-bucket" aws s3api create-bucket --bucket "$BUCKET"
  step "s3api put-bucket-versioning" aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
  ( cd "$HERE/app" && zip -qr "$TMP/code.zip" . -x 'node_modules/*' )
  step "s3api put-object (code.zip)" aws s3api put-object --bucket "$BUCKET" --key code.zip --body "$TMP/code.zip" --query VersionId --output text
  VERSION_ID="$(printf '%s' "$LAST_OUT" | tail -n 1)"
  node -e '
    const [bucket, versionId, role, ep] = process.argv.slice(1);
    const s3Object = { bucket, key: "code.zip" }; if (versionId && versionId !== "None" && versionId !== "null") s3Object.versionId = versionId;
    console.log(JSON.stringify({
      revisionConfig: { buildConfig: { codeConfig: { s3Object }, runtimeConfig: { runtime: "nodejs24.x" } },
                        serviceConfig: { executionRoleArn: role, maxConcurrencyPerEnvironment: 64 } },
      endpointConfig: { endpointName: ep, endpointType: "HomeRegion", authType: "ApplicationManaged", autoDeploymentMode: "LatestRevision" },
      tags: { demo: "reinvent-2026-recap" } }));' "$BUCKET" "$VERSION_ID" "$ROLE_ARN" dev >"$TMP/create.json"
  step "lambda-web create-web-function" aws lambda-web create-web-function --function-name "$NAME" --cli-input-json "file://$TMP/create.json"
fi

info "3. Read it back"
step "lambda-web get-web-function" aws lambda-web get-web-function --function-name "$NAME" --query '[functionName,state]' --output text
step "lambda-web list-web-functions" aws lambda-web list-web-functions --query 'length(functions)' --output text
step "lambda-web list-web-function-revisions" aws lambda-web list-web-function-revisions --function-name "$NAME" --query 'length(revisions)' --output text
step "lambda-web get-web-function-endpoint (dev)" aws lambda-web get-web-function-endpoint --function-name "$NAME" --endpoint-name dev --query '[domainName,state,authType]' --output text
[[ -n "${LAST_OUT:-}" ]] && log "      endpoint: $(printf '%s' "$LAST_OUT" | tail -n 1)"
DOMAIN="$(printf '%s' "${LAST_OUT:-}" | tail -n 1 | cut -f1)"
step "lambda-web list-web-function-endpoints" aws lambda-web list-web-function-endpoints --function-name "$NAME" --query 'length(endpoints)' --output text
step "lambda-web get-web-account-settings" aws lambda-web get-web-account-settings

info "4. Does the Emulator serve the endpoint?"
SERVED=""
if [[ -n "$DOMAIN" && "$DOMAIN" != "None" ]]; then
  for scheme in http https; do
    for _ in $(seq 15); do
      if curl -s --max-time 3 --cacert "$AWS_CA_BUNDLE" "$scheme://$DOMAIN/healthz" 2>/dev/null | grep -qx ok; then SERVED="$scheme://$DOMAIN"; break 2; fi
      sleep 1
    done
  done
fi
if [[ -n "$SERVED" ]]; then
  step "GET $SERVED/api/stats (your code, run by the Emulator)" curl -s --max-time 5 --cacert "$AWS_CA_BUNDLE" "$SERVED/api/stats"
  log "      $(printf '%s' "$LAST_OUT" | tail -n 1)"
  printf '%s\n' "$SERVED" >"$HERE/out/emulator-url.txt"
  # shellcheck disable=SC2016 # positional args expand inside the child shell
  step "GET $SERVED/ (dashboard HTML)" bash -c 'curl -s --max-time 5 --cacert "$1" "$2/" | grep -q "Lambda Web Functions"' _ "$AWS_CA_BUNDLE" "$SERVED"
  info "20 requests, 10 at a time, to the Emulator-served endpoint"
  CODES="$(curl -s --parallel --parallel-max 10 --max-time 15 --cacert "$AWS_CA_BUNDLE" -o /dev/null -w '%{http_code}\n' "$SERVED/api/stats?[1-20]" || true)"
  SUMMARY="$(printf '%s\n' "$CODES" | grep -E '^[0-9]{3}$' | sort | uniq -c | awk '{printf "%s%s x %s", sep, $1, $2; sep=", "}')"
  printf '  %-58s %s\n' "20 GET /api/stats, 10 at a time" "${SUMMARY:-no responses}"
  ROWS+=("| Endpoint served by the Emulator | OK: \`$SERVED\`; 20 GET /api/stats, 10 at a time: ${SUMMARY:-no responses} |")
  log "  The Emulator runs each request in a fresh JavaScript engine and runs a limited number at once,"
  log "  so counters reset per request and streams are not held open. Live streaming and many requests"
  log "  per environment need real Lambda (./run.sh --real-aws)."
else
  printf '  %-58s %s\n' "serve the endpoint URL" "not reachable from this machine"
  ROWS+=("| Endpoint served by the Emulator | not reachable (domain: \`${DOMAIN:-none}\`) |")
fi

if [[ "$KEEP" == "1" && -n "$SERVED" ]]; then
  ok "Leaving the Web Function and the Emulator running. Dashboard: $SERVED  (stop with ./teardown.sh)"
else
  step "lambda-web delete-web-function" aws lambda-web delete-web-function --function-name "$NAME"
fi
if [[ ! ( "$KEEP" == "1" && -n "$SERVED" ) ]]; then
  # shellcheck disable=SC2016 # positional args expand inside the child shell
  step "lambda-web get-web-function (after delete, expect not found)" bash -c '! aws lambda-web get-web-function --function-name "$1" >/dev/null 2>&1' _ "$NAME"
fi

# Write to a temp file first and move it into place: synced folders (OneDrive, Dropbox) can time
# out on many small writes to a file they are watching.
{
  echo "# Lambda Web Functions on AWS Emulator"
  echo
  echo "Generated by \`emulator-probe.sh\` on $(date -u +%Y-%m-%dT%H:%MZ) against the Emulator on port $PORT ($(aws --version 2>&1 | cut -d' ' -f1))."
  echo
  echo "| Call | Result |"
  echo "|---|---|"
  printf '%s\n' "${ROWS[@]}"
  echo
  echo "The Emulator serves the Web Functions API and runs the revision's code for each request to the endpoint, in an embedded JavaScript engine that provides the core modules http, events, path, url, querystring, util, os and buffer (no fs, crypto or net). Each request gets a fresh engine, so in-memory state does not carry between requests and streaming responses are not held open. Use local mode to see the streaming dashboard and \`--real-aws\` to see one environment serve many requests."
} >"$TMP/report.md"
mv -f "$TMP/report.md" "$REPORT" 2>/dev/null || cp "$TMP/report.md" "$REPORT"
info "Wrote $REPORT"
